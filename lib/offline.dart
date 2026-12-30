import 'nearby.dart';
import 'nearby_ble.dart';
import 'director_status.dart';
import 'fast_cues.dart';
import 'performance_status.dart';
import 'hybrid.dart';
import 'dart:typed_data';
import 'performance_display.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _maxPackBytes=750*1024*1024;
final _uuid=RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
bool _validId(Object? s)=>s is String&&_uuid.hasMatch(s);
String _randomHex(int bytes)=>List.generate(bytes,(_)=>Random.secure().nextInt(256).toRadixString(16).padLeft(2,'0')).join();
Future<Directory> _root() async{
 final dir=await Directory('${(await getApplicationDocumentsDirectory()).path}/scotty-offline').create(recursive:true);
 if(Platform.isIOS)await const MethodChannel('scotty/storage').invokeMethod<void>('excludeOfflineBackup');
 return dir;
}
Future<void> clearOfflinePacks() async{
 final root=await _root();
 if(await root.exists())await root.delete(recursive:true);
}
Future<void> bindOfflineAccount(String user) async{
 if(!_validId(user))throw StateError('Invalid account.');
 final root=await _root(),marker=File('${root.path}/account');
 if(await marker.exists()&&(await marker.readAsString())!=user){await clearOfflinePacks();}
 final dir=await _root();
 await File('${dir.path}/account').writeAsString(user,flush:true);
}
String sourceTag(Map part)=>sha256.convert(utf8.encode(part['object_path'] as String)).toString();
bool matchesSource(Map stored,Map current)=>stored['id']==current['id']&&
 (stored['source_tag']==null||stored['source_tag']==sourceTag(current));
class OfflinePack{
 final Directory directory;
 final Map<String,dynamic> data;
 OfflinePack(this.directory,this.data);
 String get ensembleId=>data['ensemble_id'] as String;
 String get name=>data['name'] as String;
 bool get director=>data['director']==true;
 String? get defaultPart=>data['default_part'] as String?;
 late final List<Map<String,dynamic>> parts=List<Map<String,dynamic>>.from(data['parts'] as List);
 late final byId={for(final p in parts)p['id']:p};
 late final bySong=groupSongs();
 Map<String,List<Map<String,dynamic>>> groupSongs(){
  final index=<String,List<Map<String,dynamic>>>{};
  for(final p in parts){(index[p['song_id'] as String]??=[]).add(p);}
  return index;
 }
 bool get valid=>DateTime.tryParse(data['expires_at'] as String? ?? '')?.isAfter(DateTime.now())==true;
 String scope(Map p)=>"${data['user_id']}/$ensembleId/${p['id']}/${p['source_tag']}";
 File file(String id){if(!_validId(id))throw StateError('Invalid file ID');return File('${directory.path}/$id.pdf');}
}
Future<List<OfflinePack>> readOfflinePacks({String? signedInUser}) async{
 final root=await _root(),marker=File('${root.path}/account');
 if(!await marker.exists())return [];
 final account=await marker.readAsString();
 if(!_validId(account)||(signedInUser!=null&&signedInUser!=account))return [];
 final dir=Directory('${root.path}/$account');
 if(!await dir.exists())return [];
 final packs=<OfflinePack>[];
 await for(final entity in dir.list(followLinks:false)){
  if(entity is! Directory||!_validId(entity.path.split(Platform.pathSeparator).last))continue;
  try{
   final data=jsonDecode(await File('${entity.path}/manifest.json').readAsString()) as Map<String,dynamic>;
   final p=OfflinePack(entity,data);
   if(data['user_id']==account&&p.ensembleId==entity.path.split(Platform.pathSeparator).last&&p.valid)packs.add(p);
  }catch(_){}
 }
 return packs;
}
Future<void> prepareOfflinePack(SupabaseClient db,String ensembleId,void Function(String) progress) async{
 if(!_validId(ensembleId))throw StateError('Invalid ensemble.');
 final user=(await db.auth.getUser()).user;
 if(user==null)throw StateError('Sign in online before preparing music.');
 final e=await db.from('ensembles').select('id,name,owner_id').eq('id',ensembleId).single();
 final role=await db.from('director_roles').select('role').eq('user_id',user.id).maybeSingle();
 final m=await db.from('memberships').select('instruments,member_type').eq('ensemble_id',ensembleId).eq('user_id',user.id).maybeSingle();
 final director=role!=null&&(e['owner_id']==user.id||m?['member_type']=='director');
 if(!director&&m==null)throw StateError('You are not a member of this ensemble.');
 final pref=await db.from('player_preferences').select('default_part').eq('ensemble_id',ensembleId).eq('user_id',user.id).maybeSingle();
 final instruments=List<String>.from(m?['instruments'] as List? ?? []);
 final rows=<Map<String,dynamic>>[];
 // Page results instead of silently losing music at the default REST row limit.
 for(int offset=0;;offset+=200){
  final page=await db.from('parts').select('id,song_id,title,category,instrument,object_path').eq('ensemble_id',ensembleId).order('id').range(offset,offset+199);
  rows.addAll(List<Map<String,dynamic>>.from(page));
  if(page.length<200)break;
  if(rows.length>3000)throw StateError('Offline pilot supports up to 3,000 PDFs per ensemble.');
 }
 if(rows.isEmpty)throw StateError('No authorized PDFs available to download.');
 if(rows.length>3000)throw StateError('Offline pilot supports up to 3,000 PDFs per ensemble.');
 await bindOfflineAccount(user.id);
 final root=await _root(),parent=await Directory('${root.path}/${user.id}').create(recursive:true);
 final target=Directory('${parent.path}/$ensembleId'),stage=await Directory('${parent.path}/stage-${_randomHex(8)}').create();
 final backup=Directory('${parent.path}/backup-$ensembleId');
 int total=0;
 Map<String,dynamic>? prior;
 try{prior=jsonDecode(await File('${target.path}/manifest.json').readAsString()) as Map<String,dynamic>;}catch(_){}
 final oldIds={for(final p in prior?['parts'] as List? ?? [])p['id']:p};
 try{
  for(int i=0;i<rows.length;i++){
   final p=rows[i];
   if(db.auth.currentUser?.id!=user.id)throw StateError('Account changed.');
   if(!_validId(p['id'])||!_validId(p['song_id']))throw StateError('Invalid music record.');
   progress('Downloading ${i+1} / ${rows.length}: ${p['title']} · ${p['instrument']}');
   final old=File('${target.path}/${p['id']}.pdf'),dest=File('${stage.path}/${p['id']}.pdf');
   if(oldIds[p['id']]!=null&&matchesSource(oldIds[p['id']],p)&&await old.exists()){total+=await old.length();if(total>_maxPackBytes)throw StateError('Offline pack exceeds 750 MB.');await old.copy(dest.path);}
   else{final bytes=await db.storage.from('scotty-music').download(p['object_path'] as String).timeout(const Duration(seconds:60));total+=bytes.length;if(total>_maxPackBytes)throw StateError('Offline pack exceeds 750 MB.');await dest.writeAsBytes(bytes,flush:true);}
   p['source_tag']=sourceTag(p);p.remove('object_path');
  }
  // Recheck membership and account before publishing the snapshot.
  final current=await db.from('ensembles').select('owner_id').eq('id',ensembleId).maybeSingle();
  if(current==null||db.auth.currentUser?.id!=user.id)throw StateError('Ensemble access changed.');
  final currentRows=await db.from('memberships').select('instruments,member_type').eq('ensemble_id',ensembleId).eq('user_id',user.id).maybeSingle();
  final currentRole=await db.from('director_roles').select('role').eq('user_id',user.id).maybeSingle();
  if(director&&(currentRole==null||(current['owner_id']!=user.id&&currentRows?['member_type']!='director')))throw StateError('Director permission changed.');
  if(!director&&(currentRows==null||jsonEncode(currentRows['instruments'])!=jsonEncode(instruments)))throw StateError('Assignments changed; prepare again.');
  final authorizedIds=<String>[];
  for(int offset=0;;offset+=200){
   final page=await db.from('parts').select('id').eq('ensemble_id',ensembleId).order('id').range(offset,offset+199);
   authorizedIds.addAll(page.map((p)=>p['id'] as String));
   if(page.length<200)break;
  }
  if(jsonEncode(authorizedIds)!=jsonEncode(rows.map((p)=>p['id']).toList()))throw StateError('Music changed during download; prepare again.');
  if(director){
   try{await registerDirectorDevice(db,ensembleId,user.id);}
   catch(_){throw StateError('Could not register this director device. Check internet access and prepare again.');}
  }
  final keys=await trustedDirectorKeys(db,ensembleId);
  await File('${stage.path}/manifest.json').writeAsString(jsonEncode({
   'user_id':user.id,'ensemble_id':ensembleId,'name':e['name'],'director':director,
   'default_part':pref?['default_part']??(instruments.isEmpty?null:instruments.first),'assigned_parts':instruments,
   'parts':rows,'director_keys':keys,'expires_at':DateTime.now().add(const Duration(days:7)).toIso8601String()
  }),flush:true);
  if(await backup.exists())await backup.delete(recursive:true);
  if(await target.exists())await target.rename(backup.path);
  try{await stage.rename(target.path);}catch(_){if(await backup.exists())await backup.rename(target.path);rethrow;}
  if(await backup.exists())await backup.delete(recursive:true);
  if(m!=null){try{await db.from('player_readiness').upsert({'ensemble_id':ensembleId,'user_id':user.id,'downloaded_count':rows.length,'downloaded_at':DateTime.now().toUtc().toIso8601String(),'following':false,'expires_at':DateTime.now().toUtc().add(const Duration(days:7)).toIso8601String()},onConflict:'ensemble_id,user_id');}catch(_){}}
  progress('Offline pack ready: ${rows.length} PDFs · ${(total/1048576).toStringAsFixed(1)} MB · valid for 7 days.');
 }finally{if(await stage.exists())await stage.delete(recursive:true);}
}

Future<void> _allowLocalNetwork() async{
 if(!Platform.isAndroid&&!Platform.isIOS)return;
 final allowed=await const MethodChannel('scotty/local_network').invokeMethod<bool>('request');
 if(allowed!=true)throw StateError('Allow local network access in Android settings to use offline live mode.');
}
bool _privateIPv4(String address){
 final a=InternetAddress.tryParse(address);
 if(a==null||a.type!=InternetAddressType.IPv4)return false;
 final n=a.rawAddress;
 return n[0]==10||(n[0]==172&&n[1]>=16&&n[1]<=31)||(n[0]==192&&n[1]==168)||(n[0]==169&&n[1]==254);
}
String _mac(String key,String text)=>Hmac(sha256,utf8.encode(key)).convert(utf8.encode(text)).toString();
bool _equal(String a,String b){if(a.length!=b.length)return false;int diff=0;for(int i=0;i<a.length;i++){diff|=a.codeUnitAt(i)^b.codeUnitAt(i);}return diff==0;}
Future<String> _readLine(Socket socket) async{
 final buf=<int>[],done=Completer<String>();
 final timer=Timer(const Duration(seconds:4),(){if(!done.isCompleted)done.completeError(TimeoutException('Local connection timed out.'));});
 // Keep the read subscription until the caller closes the socket, so the
 // server can still write its authenticated reply after receiving a request.
 socket.listen((chunk){
  if(done.isCompleted)return;
  try{for(final b in chunk){
   if(b==10){done.complete(utf8.decode(buf));return;}
   if(buf.length>=8192)throw StateError('Message too large.');
   buf.add(b);
  }}catch(e){if(!done.isCompleted)done.completeError(e);}
 },onError:(Object e){if(!done.isCompleted)done.completeError(e);},onDone:(){if(!done.isCompleted)done.completeError(StateError('Connection closed.'));});
 try{return await done.future;}finally{timer.cancel();}
}
class OfflineHost{
 final OfflinePack pack;
 final String secret=_randomHex(16);
 ServerSocket? server;
 String? song;
 int command=0;
 Uint8List? signedState;
 final Set<Socket> _clients={};
 OfflineHost(this.pack);
 Future<List<String>> start() async{
  if(!pack.director||!pack.valid)throw StateError('Prepare a valid director pack first.');
  final interfaces=await NetworkInterface.list(type:InternetAddressType.IPv4,includeLoopback:false);
  final ips=interfaces.expand((i)=>i.addresses).map((a)=>a.address).where(_privateIPv4).toSet().toList();
  if(ips.isEmpty)throw StateError('Connect to private Wi-Fi or enable a hotspot first.');
  server=await ServerSocket.bind(InternetAddress.anyIPv4,0);
  server!.listen((s){
   if(!_privateIPv4(s.remoteAddress.address)||_clients.length>=100){s.destroy();return;}
   _clients.add(s);
   unawaited(_respond(s));
  },onError:(Object _){});
  return ips.map((ip)=>'$ip:${server!.port}:$secret').toList();
 }
 Future<void> _respond(Socket s) async{
  try{
   final req=jsonDecode(await _readLine(s)) as Map<String,dynamic>;
   final nonce=req['nonce'];
   if(!pack.valid||nonce is! String||!RegExp(r'^[0-9a-f]{32}$').hasMatch(nonce)||req['ensemble']!=pack.ensembleId||req['mac'] is! String||!_equal(req['mac'] as String,_mac(secret,'request|$nonce|${pack.ensembleId}')))return;
   final payload=jsonEncode({'nonce':nonce,'ensemble':pack.ensembleId,'command':command,'song':song,'signed_state':signedState==null?null:base64Encode(signedState!)});
   s.writeln(jsonEncode({'payload':payload,'mac':_mac(secret,'response|$payload')}));
   await s.flush();await s.close().timeout(const Duration(seconds:2));
  }catch(_){}finally{_clients.remove(s);s.destroy();}
 }
 void call(String? id){song=id;command++;}
 void broadcastSigned(HybridState state,Uint8List bytes){song=state.song;command++;signedState=bytes;}
 Future<void> close() async{for(final s in _clients.toList())s.destroy();_clients.clear();await server?.close();server=null;}
}
Future<Map<String,dynamic>> pollOfflineSession(String code,String ensemble) async{
 final bits=code.trim().split(':');
 if(bits.length!=3||!_privateIPv4(bits[0])||!RegExp(r'^[0-9a-f]{32}$').hasMatch(bits[2]))throw StateError('Invalid local session code.');
 final port=int.tryParse(bits[1]);if(port==null||port<1024||port>65535)throw StateError('Invalid port.');
 final nonce=_randomHex(16),key=bits[2];
 final socket=await Socket.connect(bits[0],port,timeout:const Duration(seconds:3));
 try{
  socket.writeln(jsonEncode({'nonce':nonce,'ensemble':ensemble,'mac':_mac(key,'request|$nonce|$ensemble')}));
  await socket.flush();
  final response=jsonDecode(await _readLine(socket)) as Map<String,dynamic>,payload=response['payload'];
  if(payload is! String||response['mac'] is! String||!_equal(response['mac'] as String,_mac(key,'response|$payload')))throw StateError('Session authentication failed.');
  final data=jsonDecode(payload) as Map<String,dynamic>;
  if(data['nonce']!=nonce||data['ensemble']!=ensemble||data['command'] is! int||(data['song']!=null&&!_validId(data['song'])))throw StateError('Invalid session response.');
  return data;
 }finally{socket.destroy();}
}

class OfflineScreen extends StatefulWidget{
 final String? signedInUser;
 final String? scope;
 const OfflineScreen({this.scope,super.key,this.signedInUser});
 @override State<OfflineScreen> createState()=>_OfflineScreenState();
}
class _OfflineScreenState extends State<OfflineScreen>{
 List<OfflinePack> packs=[];
 String message='Loading downloaded music…';
 @override void initState(){super.initState();unawaited(load());}
 Future<void> load() async{
  try{final p=await readOfflinePacks(signedInUser:widget.signedInUser);if(mounted)setState((){packs=p.where((v)=>v.valid&&(widget.scope==null||v.ensembleId==widget.scope)).toList();message=packs.isEmpty?'No valid offline packs. Prepare your ensemble while connected to the internet.':'';});}
  catch(_){if(mounted)setState(()=>message='Could not open offline music.');}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Offline performances'),actions:[IconButton(onPressed:load,icon:const Icon(Icons.refresh))]),body:ListView(padding:const EdgeInsets.all(16),children:[
  const Text('No internet required after preparation. Use private Wi-Fi for groups. Nearby Bluetooth is also available on supported devices. Download each device’s authorized music before leaving internet coverage. Packs expire after 7 days. No cloud updates or new invitations are available offline.'),
  if(message.isNotEmpty)Padding(padding:const EdgeInsets.all(12),child:Text(message)),
  for(final p in packs)Card(child:Column(children:[
   ListTile(title:Text(p.name),subtitle:Text('${p.parts.length} PDFs · ${p.director?'Director':'Player'} · expires ${DateTime.parse(p.data['expires_at'] as String).toLocal().toString().split(' ').first}')),
   Wrap(spacing:8,children:[
    OutlinedButton(onPressed:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>OfflineMusic(pack:p))),child:const Text('Browse downloaded music')),
    FilledButton(onPressed:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>OfflineLive(pack:p))),child:Text(p.director?'Host offline performance':'Join offline performance')),
   ]),
  ])),
 ]));
}
class OfflineMusic extends StatefulWidget{
 final OfflinePack pack;
 final String? initialPartId;
 const OfflineMusic({super.key,required this.pack,this.initialPartId});
 @override State<OfflineMusic> createState()=>_OfflineMusicState();
}
class _OfflineMusicState extends State<OfflineMusic>{
 String query='';
 bool grid=false;
 int gridPage=0;
 @override void initState(){super.initState();readThumbnailPreference('player',pack.data['user_id'] as String?).then((v){if(mounted)setState(()=>grid=v);});}
 OfflinePack get pack=>widget.pack;
 void open(Map<String,dynamic> p){
  if(!pack.valid){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Offline pack expired. Refresh online.')));return;}
  Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>MusicReaderScreen(scope:pack.scope(p),title:'${p['title']} · ${p['instrument']}',documentRef:PdfDocumentRefFile(pack.file(p['id'] as String).path))));
 }
 @override Widget build(BuildContext context){
  final visible=pack.parts.where((p)=>('${p['title']} ${p['instrument']} ${p['category']}').toLowerCase().contains(query.toLowerCase())).toList()..sort((a,b)=>(a['title'] as String).compareTo(b['title'] as String));
  final gridParts=visible.skip(gridPage*24).take(24).toList();
  final initial=pack.parts.where((p)=>p['id']==widget.initialPartId).firstOrNull;
  if(initial!=null&&pack.valid)return MusicReaderScreen(scope:pack.scope(initial),title:'${initial['title']} · ${initial['instrument']}',documentRef:PdfDocumentRefFile(pack.file(initial['id'] as String).path));
  return Scaffold(appBar:AppBar(title:Text(pack.name),actions:[IconButton(tooltip:grid?'List view':'Thumbnail view',onPressed:(){setState((){grid=!grid;gridPage=0;});unawaited(saveThumbnailPreference('player',pack.data['user_id'] as String?,grid));},icon:Icon(grid?Icons.view_list:Icons.grid_view))]),body:ListView(padding:const EdgeInsets.all(12),children:[
   TextField(onChanged:(v)=>setState((){query=v;gridPage=0;}),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),labelText:'Find downloaded music')),
   if(grid)GridView.builder(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),gridDelegate:const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent:190,childAspectRatio:.68,crossAxisSpacing:8,mainAxisSpacing:8),itemCount:gridParts.length,itemBuilder:(context,i){final p=gridParts[i];return Card(child:InkWell(onTap:()=>open(p),child:Column(children:[Expanded(child:MusicThumbnail(documentRef:PdfDocumentRefFile(pack.file(p['id'] as String).path))),Padding(padding:const EdgeInsets.all(6),child:Text('${p['title']} · ${p['instrument']}',maxLines:2,overflow:TextOverflow.ellipsis))])));})
   else for(final p in visible)ListTile(title:Text(p['title'] as String),subtitle:Text('${p['category']} · ${p['instrument']}'),onTap:()=>open(p)),
   if(grid&&visible.length>24)Row(mainAxisAlignment:MainAxisAlignment.center,children:[IconButton(tooltip:'Previous thumbnails',onPressed:gridPage==0?null:()=>setState(()=>gridPage--),icon:const Icon(Icons.chevron_left)),Text('Page ${gridPage+1} / ${(visible.length/24).ceil()}'),IconButton(tooltip:'Next thumbnails',onPressed:(gridPage+1)*24>=visible.length?null:()=>setState(()=>gridPage++),icon:const Icon(Icons.chevron_right))]),
  ]));
 }
}
/// One local-first view accepts cloud, signed Bluetooth and signed LAN state.
class OfflineLive extends StatefulWidget{
 final OfflinePack pack;
 final FastCues? sender;
 const OfflineLive({super.key,required this.pack,this.sender});
 @override State<OfflineLive> createState()=>_OfflineLiveState();
}
class _OfflineLiveState extends State<OfflineLive> with WidgetsBindingObserver{
 NearbyLan? wifi;
 NearbyBle? bluetooth;
 bool requesting=false,lanDenied=false;
 DateTime? lanAttempt;
 DateTime lastLink=DateTime.now();
 String? route;
 int? cloudMs;
 int get wifiPeers=>wifi?.server?.count??0;
 int get blePeers=>bluetooth?.listeners.length??0;
 bool get broadcasting=>ble||host!=null||wifi?.server!=null||bluetooth!=null;
 void refreshLinks(){if(valid&&foreground)setState((){});}
 Future<void> startNearby()async{
  if(!valid||!foreground||requesting||keys.isEmpty)return;
  requesting=true;
  try{
   if(wifi==null&&!lanDenied){
    lanAttempt=DateTime.now();
    try{await _allowLocalNetwork();}catch(_){lanDenied=true;}
    if(!lanDenied&&valid&&foreground){
     final link=wifi=NearbyLan(pack.ensembleId,_privateIPv4,(bytes){
      if(valid&&foreground)unawaited(receive(bytes,'Wi-Fi'));
     },refreshLinks);
     unawaited(link.start(pack.director).then((_){
      if(valid&&foreground&&wifi==link&&pack.director)unawaited(sendLocal());
     }).catchError((Object _){
      if(wifi==link)wifi=null;
      link.close().ignore();
     }));
    }
   }
   if(valid&&foreground&&bluetooth==null)await enableBluetooth();
  }finally{requesting=false;}
 }
 OfflineHost? host;
 final code=TextEditingController(),name=TextEditingController();
 Timer? clock,fastLan;
 SupabaseClient? db;
 HybridState? latest,pending;
 Map<String,String> keys={};
 String? publicKey,shownSong,shownPart,shownCommand,queued;
 bool sharedLaunch=false,shownShared=false;
 bool cloud=false,ble=false,lan=false,cloudBusy=false,radioBusy=false,lanBusy=false,manual=false,immersive=true,blocked=false,foreground=true;
 DateTime? lastBle,lastLan,lastSent,lastCloud,lastPresence,lastAuthorization;
 RealtimeChannel? cloudChannel,fastPages;
 PdfDocumentRef? scoreRef;
 String? scoreRefPart;
 List<String> codes=[];
 String message='Waiting for director.';
 OfflinePack get pack=>widget.pack;
 String get account=>pack.data['user_id'] as String;
 bool get valid=>mounted&&!blocked&&pack.valid;
 bool get onlineAccount=>db?.auth.currentUser?.id==account;
 final openings=OpeningPages();
 FastCues? cues;
 String? nextPart;
 bool queuedShared=false;
 List<Map<String,dynamic>> get options=>pack.bySong[shownSong]??[];
 late final songs=pack.bySong.values.map((ps)=>ps.first).toList()..sort((a,b)=>(a['title'] as String).compareTo(b['title'] as String));
 String? songTitle(String? id)=>pack.bySong[id]?.first['title'] as String?;
 void warm(){
  final id=latest?.next;
  nextPart=id==null?null:preferredPart(id,pack.director?sharedLaunch:queuedShared);
  if(nextPart!=null)openings.warm(nextPart!,file:pack.file(nextPart!));
 }
 @override void initState(){
  super.initState();WidgetsBinding.instance.addObserver(this);
  try{db=Supabase.instance.client;}catch(_){}
  keys=Map<String,String>.from(pack.data['director_keys'] as Map? ?? {});
  name.text='Performance';
  radio.setMethodCallHandler((call) async{
   if(call.method=='packet'&&call.arguments is Uint8List&&!pack.director&&valid){
    await receive(call.arguments as Uint8List,'Bluetooth');
   }else if(call.method=='scanError'&&mounted)setState((){ble=false;});
  });
  clock=Timer.periodic(const Duration(seconds:1),(_)=>tick());
  fastLan=Timer.periodic(const Duration(milliseconds:400),(_){if(foreground&&valid&&lan&&!pack.director&&latest?.page!=null)unawaited(pollLan());});
  if(onlineAccount){
   if(!pack.director)cues=FastCues(db!,pack.ensembleId,current:(){
    if(!foreground||!valid||!onlineAccount||manual||lastAuthorization==null||DateTime.now().difference(lastAuthorization!).inSeconds>=20)return null;
    return latest;
   },changed:(){if(mounted)setState((){});});
   cloudChannel=db!.channel('scotty-hybrid-'+pack.ensembleId+'-'+DateTime.now().microsecondsSinceEpoch.toString()).onPostgresChanges(schema:'public',table:'performance_state',event:PostgresChangeEvent.all,filter:PostgresChangeFilter(type:PostgresChangeFilterType.eq,column:'ensemble_id',value:pack.ensembleId),callback:(event){
   if(!foreground||!valid||!onlineAccount)return;
   // Apply authorized full state immediately, including song changes and end.
   // Recheck membership and reconcile with the database on the normal timer.
   final row=event.newRecord;
   if(!pack.director&&lastAuthorization!=null&&DateTime.now().difference(lastAuthorization!).inSeconds<25&&row['sync_version'] is num&&row['command_id'] is String){
    final state=HybridState.fromCloud(pack.ensembleId,row);
    if(state.newerThan(latest)){queuedShared=nextIsShared(row);accept(state);if(!cloud&&mounted)setState(()=>cloud=true);}return;
   }
   unawaited(syncCloud());
  }).subscribe((status,error){if(status==RealtimeSubscribeStatus.subscribed&&foreground)unawaited(syncCloud());});
   if(!pack.director)fastPages=pageBroadcast(db!,pack.ensembleId,(row){
    if(!foreground||!valid||!onlineAccount||manual||latest?.page==null||lastAuthorization==null||DateTime.now().difference(lastAuthorization!).inSeconds>=20)return;
    if(!newerSharedPage(row,ensemble:pack.ensembleId,command:latest?.command,revision:latest!.version))return;
    accept(HybridState.fromCloud(pack.ensembleId,row));
    if(!cloud&&mounted)setState(()=>cloud=true);
   });
  }
  WidgetsBinding.instance.addPostFrameCallback((_){unawaited(startNearby());});
  unawaited(syncCloud());
 }
 @override void didChangeAppLifecycleState(AppLifecycleState state){
  foreground=state==AppLifecycleState.resumed;if(!foreground)cues?.clear();
  if(foreground){lastCloud=null;lastPresence=null;lastAuthorization=null;lanAttempt=null;unawaited(startNearby());tick();}
  else if(state==AppLifecycleState.paused||state==AppLifecycleState.detached){
   stopRadios();if(!pack.director)unawaited(presence(false));
  }
 }
 void tick(){
  if(!mounted||!foreground)return;
  if(!pack.valid||blocked){if(!blocked)setState((){blocked=true;message='Offline pack expired. Refresh online.';shownPart=null;});stopRadios();return;}
  final now=DateTime.now();
  if(wifi==null&&!lanDenied&&(lanAttempt==null||now.difference(lanAttempt!).inSeconds>=20))unawaited(startNearby());
  if(cloud||lan||lastBle!=null||wifiPeers+blePeers>0){lastLink=now;}
  else if(now.difference(lastLink).inSeconds>=15&&now.difference(lastLink).inSeconds<17){refreshLinks();}
  if(lastCloud==null||now.difference(lastCloud!).inSeconds>=(latest?.active==true?3:5)){lastCloud=now;unawaited(syncCloud());}
  if(pack.director&&broadcasting&&latest!=null&&(lastSent==null||now.difference(lastSent!).inSeconds>=4))unawaited(sendLocal());
  if(!pack.director&&code.text.trim().isNotEmpty)unawaited(pollLan());
  if(!pack.director&&((ble&&lastBle!=null&&now.difference(lastBle!).inSeconds>12)||(lan&&lastLan!=null&&now.difference(lastLan!).inSeconds>12))){
   setState((){if(lastBle!=null&&now.difference(lastBle!).inSeconds>12)lastBle=null;if(lastLan!=null&&now.difference(lastLan!).inSeconds>12)lan=false;});
  }
 }
 void stopRadios(){
  final w=wifi,b=bluetooth;wifi=null;bluetooth=null;ble=false;lan=false;lastBle=null;lastLan=null;codes=[];
  w?.close().ignore();b?.close().ignore();
  unawaited(radio.invokeMethod<void>('stopScan').catchError((Object _){}));
  unawaited(radio.invokeMethod<void>('stopBroadcast').catchError((Object _){}));
  final h=host;host=null;if(h!=null)unawaited(h.close());
 }
 Future<void> presenceTail=Future<void>.value();
 Future<void> presence(bool following){
  presenceTail=presenceTail.then((_)async{
   if(!onlineAccount||(following&&(!valid||!foreground||manual)))return;
   try{await db!.from('player_readiness').upsert({'ensemble_id':pack.ensembleId,'user_id':account,'following':following},onConflict:'ensemble_id,user_id').timeout(const Duration(seconds:3));}catch(_){}
  });return presenceTail;
 }
 Future<void> syncCloud() async{
  if(cloudBusy||!valid||!onlineAccount||!foreground)return;
  cloudBusy=true;
  final atStart=pending?.version;
  final watch=Stopwatch()..start();
  try{
   final client=db!;
   if(lastAuthorization==null||DateTime.now().difference(lastAuthorization!).inSeconds>=20){
   final ensemble=await client.from('ensembles').select('owner_id').eq('id',pack.ensembleId).maybeSingle().timeout(const Duration(seconds:4));
   final membership=await client.from('memberships').select('member_type,instruments').eq('ensemble_id',pack.ensembleId).eq('user_id',account).maybeSingle().timeout(const Duration(seconds:4));
   if(!valid)return;
   final approved=pack.director?await client.from('director_roles').select('role').eq('user_id',account).maybeSingle().timeout(const Duration(seconds:4)):null;
   if(ensemble==null||(pack.director?(approved==null||(ensemble['owner_id']!=account&&membership?['member_type']!='director')):membership==null)){
    setState((){blocked=true;shownPart=null;message='Ensemble access changed. Refresh your downloads online.';});stopRadios();return;
   }
   if(!pack.director&&jsonEncode(membership?['instruments'])!=jsonEncode(pack.data['assigned_parts'])){
    setState((){blocked=true;shownPart=null;message='Assignments changed. Refresh downloaded music.';});stopRadios();return;
   }
   keys=await trustedDirectorKeys(client,pack.ensembleId).timeout(const Duration(seconds:4));
   if(!valid)return;lastAuthorization=DateTime.now();if(lanAttempt==null&&keys.isNotEmpty)unawaited(startNearby());}
   if(!valid)return;
   if(pack.director&&pending!=null){
    final attempted=pending!;
    final response=await client.rpc('publish_scotty_state_v2',params:attempted.rpcArgs()).timeout(const Duration(seconds:5));
    if(!valid)return;
    final data=response is List?response.first:response;
    if(data is Map){
     final actual=HybridState.fromCloud(pack.ensembleId,Map<String,dynamic>.from(data));
     if(actual.newerThan(latest))accept(actual);
     if(pending?.version==attempted.version)pending=null;
    }
   }else{
    final row=await client.from('performance_state').select('active,song_id,next_song_id,command_id,performance_name,sync_version,shared_page,upcoming').eq('ensemble_id',pack.ensembleId).maybeSingle().timeout(const Duration(seconds:4));
    if(!valid)return;
    final state=row==null?null:HybridState.fromCloud(pack.ensembleId,row);
    if(state!=null&&state.newerThan(latest)){pending=null;queuedShared=nextIsShared(row!);accept(state);}
   }
   if(!valid)return;
   final previous=cloudMs;cloudMs=watch.elapsedMilliseconds;
   if(!cloud||(previous??0)~/500!=cloudMs!~/500)setState(()=>cloud=true);
   if(foreground&&!pack.director&&(lastPresence==null||DateTime.now().difference(lastPresence!).inSeconds>=12)){lastPresence=DateTime.now();unawaited(presence(!manual));}
   if(pack.director&&broadcasting&&latest!=null&&lastSent==null)unawaited(sendLocal());
  }catch(_){if(mounted)setState(()=>cloud=false);}
  finally{cloudBusy=false;if(valid&&cloud&&pending!=null&&pending!.version!=atStart)unawaited(syncCloud());}
 }
 void accept(HybridState state,[String source='Internet']){
  if(!valid||!state.newerThan(latest))return;
  setState((){
   cues?.clear();latest=state;route=source;
   if(pack.director){name.text=state.name;queued=state.next;}
   message=state.active?'Following performance':'Performance ended';
   if(!manual&&(shownCommand!=state.command||shownShared!=(state.page!=null)||(state.page!=null&&shownSong!=state.song))){showSong(state.active?state.song:null,state.command,shared:state.page!=null);}
  });
  warm();
  if(pack.director){lastSent=null;unawaited(sendLocal());}
 }
 void showSong(String? id,String? command,{bool shared=false}){
  shownShared=shared;
  if(id!=null&&!pack.bySong.containsKey(id)){message='Called song is not downloaded.';shownSong=id;shownPart=null;shownCommand=command;return;}
  shownSong=id;shownCommand=command;
  shownPart=id==null?null:preferredPart(id,shared);
  if(shared&&shownPart==null)message='Shared score not downloaded. Refresh your music.';
 }
 String? preferredPart(String id,bool shared){
  final opts=[...?pack.bySong[id]];
  if(shared)return sharedScore(opts)?['id'] as String?;
  final labels=List<String>.from(pack.data['assigned_parts'] as List? ?? []);
  opts.sort((a,b){final ai=labels.indexOf(a['instrument'] as String),bi=labels.indexOf(b['instrument'] as String);if(ai>=0||bi>=0){if(ai<0)return 1;if(bi<0)return -1;return ai.compareTo(bi);}return (a['instrument'] as String).compareTo(b['instrument'] as String);});
  final preferred=pack.director?'Score':pack.defaultPart;
  return opts.isEmpty?null:opts.firstWhere((p)=>pack.director?['score','director','full score'].contains((p['instrument'] as String).toLowerCase()):p['instrument']==preferred,orElse:()=>opts.firstWhere((p)=>p['instrument']!='All',orElse:()=>opts.first))['id'] as String;
 }
 Future<void> receive(Uint8List bytes,String source) async{
  final state=await verifyState(bytes,pack.ensembleId,keys);
  if(state==null||!valid||!foreground||pack.director)return;
  setState((){if(source=='Bluetooth'){lastBle=DateTime.now();}else{lan=true;lastLan=DateTime.now();}});
  accept(state,source);
 }
 Future<void> enableBluetooth() async{
  if(bluetooth!=null||!valid)return;
  try{
   if(Platform.isAndroid&&!await allowBluetooth(pack.director))throw StateError('Allow nearby devices in Settings.');
   if(!valid||!foreground)return;
   if(keys.isEmpty)throw StateError('Refresh music after the director prepares this device.');
   final link=bluetooth=NearbyBle(pack.ensembleId,(bytes){
    if(valid&&foreground)unawaited(receive(bytes,'Bluetooth'));
   },refreshLinks);
   link.start(pack.director);
   // Keep the existing Android connectionless broadcast where supported.
   if(Platform.isAndroid){
    if(pack.director){ble=true;}else{
     try{ble=await radio.invokeMethod<bool>('scan')==true;}catch(_){ble=false;}
    }
   }
   if(!valid)return;
   refreshLinks();
   if(pack.director)await sendLocal();
  }catch(e){bluetooth?.close().ignore();bluetooth=null;if(mounted)setState((){ble=false;message='Bluetooth unavailable: $e';});}
 }
 Future<void> startLan() async{
  try{
   if(!valid)return;
   await _allowLocalNetwork();
   if(pack.director){
    publicKey??=await radio.invokeMethod<String>('publicKey',account);
    if(publicKey==null||keys[deviceKeyId(publicKey!)]!=publicKey)throw StateError('Prepare director music online to register this device.');
    final h=OfflineHost(pack),c=await h.start();if(!valid){await h.close();return;}
    setState((){host=h;codes=c;});await sendLocal();
   }else{
    final c=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Local network code'),content:TextField(controller:code,decoration:const InputDecoration(labelText:'Director’s private session code')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,code.text.trim()),child:const Text('Join'))]));
    if(c!=null&&valid){code.text=c;unawaited(pollLan());}
   }
  }catch(e){if(mounted)setState(()=>message='Local network unavailable: $e');}
 }
 Future<void> pollLan() async{
  if(lanBusy||!valid||code.text.trim().isEmpty)return;
  lanBusy=true;
  try{final row=await pollOfflineSession(code.text,pack.ensembleId);final signed=row['signed_state'];if(signed is String)await receive(base64Decode(signed),'LAN');}
  catch(_){if(mounted&&lan)setState(()=>lan=false);}
  finally{lanBusy=false;}
 }
 Uint8List? extended;
 bool advertising=false;
 Future<void> sendExtended(Uint8List bytes)async{
  extended=bytes;
  if(advertising)return;
  advertising=true;
  try{
   while(ble&&valid&&foreground&&extended!=null){
    final packet=extended;extended=null;
    await radio.invokeMethod<bool>('broadcast',packet).timeout(const Duration(seconds:5));
   }
  }catch(_){ble=false;}finally{advertising=false;}
 }
 Future<void> sendLocal() async{
  if(radioBusy||!valid||!foreground||!pack.director||latest==null||!broadcasting)return;
  radioBusy=true;
  final state=latest!;
  try{
   publicKey??=await radio.invokeMethod<String>('publicKey',account);
   if(publicKey==null||keys[deviceKeyId(publicKey!)]!=publicKey)throw StateError('Director key not trusted. Prepare online.');
   final bytes=await signState(state,account,publicKey!);
   if(!valid||!foreground||latest!=state)return;
   wifi?.server?.send(bytes);
   bluetooth?.send(bytes);
   host?.broadcastSigned(state,bytes);
   if(ble)unawaited(sendExtended(bytes));
   lastSent=DateTime.now();
  }catch(e){if(mounted)setState((){ble=false;message='Bluetooth/local broadcast error: $e';});}
  finally{radioBusy=false;if(valid&&state.version!=latest?.version)unawaited(sendLocal());}
 }
 void launchQueued(){
  final id=latest?.next;if(id==null)return;
  if(sharedLaunch&&sharedScore(pack.parts.where((p)=>p['song_id']==id))==null){setState(()=>message='Upload an All PDF for shared score mode, then refresh downloads.');return;}
  updateState(active:true,song:id,launch:true,page:sharedLaunch?1:null);
 }
 void updateState({required bool active,String? song,String? next,bool launch=false,String? performanceName,int? page}){
  if(!valid||!pack.director)return;
  final now=DateTime.now().millisecondsSinceEpoch;
  final version=max(now,(latest?.version??0)+1);
  final state=HybridState(ensemble:pack.ensembleId,command:launch||latest==null?newCommandId():latest!.command,name:(performanceName??latest?.name??name.text).trim().isEmpty?'Performance':(performanceName??latest?.name??name.text).trim(),active:active,version:version,song:active?song:null,next:active?next:null,page:active&&song!=null?(launch?page:page??latest?.page):null);
  final base=latest;
  if(base!=null&&active&&widget.sender!=null){
   if(!launch&&page!=null){unawaited(widget.sender!.send(base,page:page));}
   if(launch&&song!=null&&!sharedLaunch){unawaited(widget.sender!.send(base,song:song));}
  }
  pending=state;accept(state,'Director');unawaited(syncCloud());
 }
 Future<void> namePerformance() async{
  final n=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Name performance'),content:TextField(controller:name,maxLength:120,decoration:const InputDecoration(labelText:'Performance name')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,name.text),child:const Text('Start'))]));
  if(n!=null&&valid)updateState(active:true,launch:true,performanceName:n);
 }
 Future<void> selectSong({required bool director}) async{
  if(!valid)return;
  final id=await showModalBottomSheet<String>(context:context,isScrollControlled:true,builder:(ctx)=>_SongPicker(songs:songs,title:director?'Queue next tune':'Choose music manually'));
  if(id==null||!valid)return;
  if(director){if(latest?.active!=true){setState(()=>message='Start a named performance first.');return;}updateState(active:true,song:latest?.song,next:id);}
  else{setState((){cues?.clear();manual=true;showSong(id,'manual-$id');});unawaited(presence(false));}
 }
 @override void dispose(){openings.clear();cues?.dispose();clock?.cancel();fastLan?.cancel();final c=cloudChannel;if(c!=null&&db!=null)unawaited(db!.removeChannel(c));final fast=fastPages;if(fast!=null&&db!=null)unawaited(db!.removeChannel(fast));WidgetsBinding.instance.removeObserver(this);radio.setMethodCallHandler(null);stopRadios();if(!pack.director)unawaited(presence(false));code.dispose();name.dispose();super.dispose();}
 ({String label,Color color}) get quality{
  final local=pack.director?wifiPeers>0||blePeers>0:lan||lastBle!=null;
  if(!blocked&&(local||cloud)){
   if((!pack.director&&lan)||(pack.director&&wifiPeers>0)||(cloud&&(cloudMs??999)<500))return (label:local?'Wi-Fi':'Internet',color:Colors.green);
   return (label:local?'Bluetooth':'Internet',color:Colors.amber);
  }
  if(!blocked&&DateTime.now().difference(lastLink).inSeconds<15)return (label:'Reconnecting',color:Colors.orange);
  return (label:'Disconnected',color:Colors.red);
 }
 void details(){
  showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Performance connections'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
   Text('Internet · ${cloud?'connected':'retrying'}'),
   Text('Wi-Fi · ${pack.director?'$wifiPeers local connections':lan?'receiving':wifi==null?'unavailable':'searching'}'),
   Text('Bluetooth · ${pack.director?'$blePeers subscriptions':lastBle!=null?'receiving':bluetooth?.ready==true?'searching':'unavailable'}'),
   if(pack.director&&bluetooth?.ready!=true)const Text('Bluetooth subscriptions unavailable. Check permissions and Bluetooth settings.'),
   if(keys.isEmpty)const Text('Prepare director music, then refresh player downloads to trust nearby calls.'),
   if(!pack.director&&route!=null)Text('Last change via $route'),
   const SizedBox(height:12),
   Text(pack.director?'A device may use both routes. Counts exclude one-way broadcasts. See the dashboard for recent online followers.':'Scotty uses the first verified update. If Wi-Fi discovery is blocked, use a session code.'),
  ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Done'))]));
 }
 @override Widget build(BuildContext context){
  final p=pack.byId[shownPart];
  final shared=!manual&&latest?.page!=null&&shownCommand==latest?.command;
  if(p!=null&&shownPart!=scoreRefPart){scoreRefPart=shownPart;scoreRef=PdfDocumentRefFile(pack.file(p['id'] as String).path);}
  final full=immersive&&p!=null&&valid&&!pack.director;
  final linked=lastBle!=null||lan||cloud;
  final next=songTitle(latest?.next);
  return PerformanceAwake(child:Scaffold(
   appBar:full?null:AppBar(toolbarHeight:42,title:Text(p?['title'] as String? ?? pack.name,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:16)),actions:[
    TextButton(onPressed:details,child:Row(mainAxisSize:MainAxisSize.min,children:[
     Icon(Icons.circle,size:10,color:quality.color),const SizedBox(width:5),
     Text(quality.label),if(pack.director)Text(' · $wifiPeers Wi-Fi · $blePeers BLE',style:const TextStyle(fontSize:11)),
    ])),
    PopupMenuButton<String>(onSelected:(v){
     switch(v){case 'retry':lastCloud=null;lastAuthorization=null;lanDenied=false;lanAttempt=null;unawaited(startNearby());tick();break;case 'ble':unawaited(enableBluetooth());break;case 'lan':unawaited(startLan());break;case 'manual':unawaited(selectSong(director:false));break;case 'follow':setState((){manual=false;if(latest!=null)showSong(latest!.active?latest!.song:null,latest!.command,shared:latest!.page!=null);});unawaited(presence(true));break;case 'full':setState(()=>immersive=true);break;}
    },itemBuilder:(_)=>[
     if(bluetooth==null)const PopupMenuItem(value:'ble',child:Text('Retry Bluetooth')),
     const PopupMenuItem(value:'lan',child:Text('Use Wi-Fi session code')),
     if(!pack.director)const PopupMenuItem(value:'manual',child:Text('Choose music manually')),
     if(manual)const PopupMenuItem(value:'follow',child:Text('Resume following director')),
     const PopupMenuItem(value:'retry',child:Text('Retry connection')),
     const PopupMenuItem(value:'full',child:Text('Full screen')),
    ]),
   ]),
   body:SafeArea(child:Column(children:[
    if(!full)...[
     Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:2),child:Row(children:[
      if(pack.director&&valid&&latest?.active==true)const Padding(padding:EdgeInsets.only(right:8),child:LiveBadge()),
      Expanded(child:Text(blocked?message:manual?'Manual mode':pack.director?(latest?.active==true?latest!.name:'No performance started'):!linked?'Reconnecting · last music retained':latest?.active!=true?'Waiting for director':next!=null?'Up next: $next':shared?'Following director’s page':'Following director',maxLines:1,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.bodySmall)),
      if(!shared&&options.length>1)PopupMenuButton<String>(onSelected:(id)=>setState(()=>shownPart=id),itemBuilder:(_)=>options.map((p)=>PopupMenuItem(value:p['id'] as String,child:Text(p['instrument'] as String))).toList(),child:Text('${p?['instrument']??'Part'} ▾',style:Theme.of(context).textTheme.bodySmall)),
     ])),
     if(message.startsWith('Upload an All')||message.startsWith('Shared score')||message.startsWith('Called song')||message.startsWith('Bluetooth unavailable')||message.startsWith('Bluetooth/local broadcast error'))Text(message,maxLines:1,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.bodySmall),
     if(pack.director&&shared)const Text('Tap left or right edge to turn everyone’s page.'),
     if(pack.director)Wrap(spacing:6,children:[
      PerformanceButton(compact:true,enabled:valid,active:latest?.active==true,start:namePerformance,end:(){if(valid&&latest?.active==true)updateState(active:false,launch:true);}),
      if(latest?.active==true)...[OutlinedButton(onPressed:()=>selectSong(director:true),child:Text(next==null?'Find next tune':'Next: $next',overflow:TextOverflow.ellipsis)),FilledButton(onPressed:latest?.next==null?null:launchQueued,child:const Text('Launch')),FilterChip(label:const Text('Synchronized score'),selected:sharedLaunch,onSelected:(v)=>setState((){sharedLaunch=v;warm();}))],
     ]),
     if(pack.director&&codes.isNotEmpty)ExpansionTile(title:const Text('Local Wi-Fi session codes'),children:[for(final c in codes)ListTile(title:SelectableText(c),trailing:IconButton(onPressed:()=>Clipboard.setData(ClipboardData(text:c)),icon:const Icon(Icons.copy)))]),
    ],
    Expanded(child:LayoutBuilder(builder:(context,box)=>Stack(children:[
     Positioned.fill(child:!valid||p==null?Center(child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[Text(message,textAlign:TextAlign.center),if(!pack.director&&!blocked)TextButton(onPressed:()=>selectSong(director:false),child:const Text('Choose downloaded music')),if(bluetooth==null&&!blocked)TextButton(onPressed:enableBluetooth,child:const Text('Enable Bluetooth'))]))):shared?SharedScoreViewer(scope:pack.director?null:pack.scope(p),heading:p['title'],menu:()=>setState(()=>immersive=!immersive),key:ValueKey('$shownCommand-$shownPart'),openings:openings,partId:shownPart,documentRef:scoreRef!,page:cues?.page??latest!.page!,onTurn:pack.director?(page)=>updateState(active:true,song:latest!.song,next:latest!.next,page:page):null):MusicReader(scope:pack.director?null:pack.scope(p),heading:p['title'],menu:()=>setState(()=>immersive=!immersive),key:ValueKey('$shownCommand-$shownPart'),openings:openings,partId:shownPart,documentRef:scoreRef!)),
     if(valid&&!manual&&cues?.song!=null&&cues?.song==latest?.next)Positioned.fill(child:OpeningFrame(openings,nextPart)),
       if(immersive&&(manual?'Manual selection':!linked?'Reconnecting · last music retained':'').isNotEmpty)Positioned(left:0,bottom:0,child:IgnorePointer(child:Material(child:Text(manual?'Manual selection':!linked?'Reconnecting · last music retained':'')))),
    ]))),
   ])),
  ));
 }
}
class _SongPicker extends StatefulWidget{
 final List<Map<String,dynamic>> songs;
 final String title;
 const _SongPicker({required this.songs,required this.title});
 @override State<_SongPicker> createState()=>_SongPickerState();
}
class _SongPickerState extends State<_SongPicker>{
 String query='';
 @override Widget build(BuildContext context)=>SafeArea(child:SizedBox(height:MediaQuery.of(context).size.height*.75,child:Column(children:[
  ListTile(title:Text(widget.title)),
  Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:TextField(onChanged:(v)=>setState(()=>query=v),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),labelText:'Search repertoire'))),
  Expanded(child:ListView(children:[for(final p in widget.songs.where((p)=>('${p['title']} ${p['category']}').toLowerCase().contains(query.toLowerCase())))ListTile(title:Text(p['title'] as String),subtitle:Text(p['category'] as String),onTap:()=>Navigator.pop(context,p['song_id'] as String))])),
 ])));
}
