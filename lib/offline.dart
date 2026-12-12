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
Future<Directory> _root() async=>Directory('${(await getApplicationDocumentsDirectory()).path}/scotty-offline').create(recursive:true);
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
class OfflinePack{
 final Directory directory;
 final Map<String,dynamic> data;
 OfflinePack(this.directory,this.data);
 String get ensembleId=>data['ensemble_id'] as String;
 String get name=>data['name'] as String;
 bool get director=>data['director']==true;
 String? get defaultPart=>data['default_part'] as String?;
 List<Map<String,dynamic>> get parts=>List<Map<String,dynamic>>.from(data['parts'] as List);
 bool get valid=>DateTime.tryParse(data['expires_at'] as String? ?? '')?.isAfter(DateTime.now())==true;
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
 final oldIds=(prior?['parts'] as List? ?? []).map((p)=>p['id']).toSet();
 try{
  for(int i=0;i<rows.length;i++){
   final p=rows[i];
   if(db.auth.currentUser?.id!=user.id)throw StateError('Account changed.');
   if(!_validId(p['id'])||!_validId(p['song_id']))throw StateError('Invalid music record.');
   progress('Downloading ${i+1} / ${rows.length}: ${p['title']} · ${p['instrument']}');
   final old=File('${target.path}/${p['id']}.pdf'),dest=File('${stage.path}/${p['id']}.pdf');
   if(oldIds.contains(p['id'])&&await old.exists()){total+=await old.length();if(total>_maxPackBytes)throw StateError('Offline pack exceeds 750 MB.');await old.copy(dest.path);}
   else{final bytes=await db.storage.from('scotty-music').download(p['object_path'] as String).timeout(const Duration(seconds:60));total+=bytes.length;if(total>_maxPackBytes)throw StateError('Offline pack exceeds 750 MB.');await dest.writeAsBytes(bytes,flush:true);}
   p.remove('object_path');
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
  if(director){try{await registerDirectorDevice(db,ensembleId,user.id);}catch(_){}}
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
  if(m!=null){try{await db.from('player_readiness').upsert({'ensemble_id':ensembleId,'user_id':user.id,'downloaded_count':rows.length,'downloaded_at':DateTime.now().toUtc().toIso8601String(),'expires_at':DateTime.now().toUtc().add(const Duration(days:7)).toIso8601String()},onConflict:'ensemble_id,user_id');}catch(_){}}
  progress('Offline pack ready: ${rows.length} PDFs · ${(total/1048576).toStringAsFixed(1)} MB · valid for 7 days.');
 }finally{if(await stage.exists())await stage.delete(recursive:true);}
}

Future<void> _allowLocalNetwork() async{
 if(!Platform.isAndroid)return;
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
 const OfflineScreen({super.key,this.signedInUser});
 @override State<OfflineScreen> createState()=>_OfflineScreenState();
}
class _OfflineScreenState extends State<OfflineScreen>{
 List<OfflinePack> packs=[];
 String message='Loading downloaded music…';
 @override void initState(){super.initState();unawaited(load());}
 Future<void> load() async{
  try{final p=await readOfflinePacks(signedInUser:widget.signedInUser);if(mounted)setState((){packs=p;message=p.isEmpty?'No valid offline packs. Prepare your ensemble while connected to the internet.':'';});}
  catch(_){if(mounted)setState(()=>message='Could not open offline music.');}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Offline performances'),actions:[IconButton(onPressed:load,icon:const Icon(Icons.refresh))]),body:ListView(padding:const EdgeInsets.all(16),children:[
  const Text('No internet required after preparation. Connect everyone to the same private Wi-Fi or hotspot. Download each device’s authorized music before leaving internet coverage. Packs expire after 7 days. No cloud updates or new invitations are available offline.'),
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
 OfflinePack get pack=>widget.pack;
 void open(Map<String,dynamic> p){
  if(!pack.valid){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Offline pack expired. Refresh online.')));return;}
  Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>Scaffold(appBar:AppBar(title:Text('${p['title']} · ${p['instrument']}')),body:PdfViewer.file(pack.file(p['id'] as String).path,params:musicViewerParams))));
 }
 @override Widget build(BuildContext context){
  final initial=pack.parts.where((p)=>p['id']==widget.initialPartId).firstOrNull;
  if(initial!=null&&pack.valid)return Scaffold(appBar:AppBar(title:Text('${initial['title']} · ${initial['instrument']}')),body:PdfViewer.file(pack.file(initial['id'] as String).path,params:musicViewerParams));
  return Scaffold(appBar:AppBar(title:Text(pack.name)),body:ListView(padding:const EdgeInsets.all(12),children:[
   TextField(onChanged:(v)=>setState(()=>query=v),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),labelText:'Find downloaded music')),
   for(final p in pack.parts.where((p)=>('${p['title']} ${p['instrument']} ${p['category']}').toLowerCase().contains(query.toLowerCase())).toList()..sort((a,b)=>(a['title'] as String).compareTo(b['title'] as String)))ListTile(title:Text(p['title'] as String),subtitle:Text('${p['category']} · ${p['instrument']}'),onTap:()=>open(p)),
  ]));
 }
}
class OfflineLive extends StatefulWidget{
 final OfflinePack pack;
 const OfflineLive({required this.pack});
 @override State<OfflineLive> createState()=>_OfflineLiveState();
}
class _OfflineLiveState extends State<_OfflineLive>{
 OfflineHost? host;
 final code=TextEditingController(),search=TextEditingController();
 Timer? timer;
 bool busy=false,connected=false,polling=false,following=false;
 List<String> codes=[];
 String message='Connect to the director’s local network.',query='';
 String? song,part;
 int? command;
 OfflinePack get pack=>widget.pack;
 List<Map<String,dynamic>> get options=>pack.parts.where((p)=>p['song_id']==song).toList();
 List<Map<String,dynamic>> get songs{
  final seen=<String>{};
  return pack.parts.where((p)=>seen.add(p['song_id'] as String)).toList()..sort((a,b)=>(a['title'] as String).compareTo(b['title'] as String));
 }
 void selectSong(String? id){
  song=id;final opts=options;
  final preferred=pack.director?'Score':pack.defaultPart;
  final labels=List<String>.from(pack.data['assigned_parts'] as List? ?? []);
  opts.sort((a,b){final ai=labels.indexOf(a['instrument'] as String),bi=labels.indexOf(b['instrument'] as String);if(ai>=0||bi>=0){if(ai<0)return 1;if(bi<0)return -1;return ai.compareTo(bi);}return (a['instrument'] as String).compareTo(b['instrument'] as String);});
  part=opts.isEmpty?null:opts.firstWhere((p)=>p['instrument']==preferred,orElse:()=>opts.firstWhere((p)=>p['instrument']!='All',orElse:()=>opts.first))['id'] as String;
 }
 Future<void> start() async{
  setState(()=>busy=true);
  final h=OfflineHost(pack);
  try{await _allowLocalNetwork();final c=await h.start();if(!mounted){await h.close();return;}setState((){host=h;codes=c;message='Hosting on the local network. Share a session code privately.';});}
  catch(e){await h.close();if(mounted)setState(()=>message='Could not start local host: $e');}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> poll() async{
  if(polling||!following||!mounted)return;
  if(!pack.valid){timer?.cancel();setState((){following=false;connected=false;part=null;message='Offline pack expired. Refresh online.';});return;}
  polling=true;
  try{
   final r=await pollOfflineSession(code.text,pack.ensembleId);
   if(!mounted||!following)return;
   final c=r['command'] as int;
   setState((){connected=true;if(c!=command){command=c;selectSong(r['song'] as String?);}message=song==null?'Waiting for the director.':options.isEmpty?'This song is not in your offline pack.':'Following local director';});
  }catch(_){if(mounted&&following)setState((){connected=false;message='Local connection interrupted. Last music may be out of date. Check Wi-Fi and session code.';});}
  finally{polling=false;}
 }
 Future<void> join() async{try{await _allowLocalNetwork();}catch(e){if(mounted)setState(()=>message=e.toString());return;}if(!mounted)return;timer?.cancel();setState((){following=true;command=null;connected=false;});unawaited(poll());timer=Timer.periodic(const Duration(seconds:1),(_)=>unawaited(poll()));}
 @override void dispose(){timer?.cancel();if(host!=null)unawaited(host!.close());code.dispose();search.dispose();super.dispose();}
 @override Widget build(BuildContext context){
  final selected=pack.valid?options.where((p)=>p['id']==part).firstOrNull:null;
  return PerformanceAwake(child:Scaffold(appBar:AppBar(title:Text(selected?['title'] as String? ?? pack.name)),body:Column(children:[
   Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(message),
    if(pack.director)...[
     if(host==null)FilledButton(onPressed:busy?null:start,child:const Text('Start local host')),
     if(host!=null)...[
      for(final c in codes)Row(children:[Expanded(child:SelectableText(c)),IconButton(tooltip:'Copy private session code',onPressed:()=>Clipboard.setData(ClipboardData(text:c)),icon:const Icon(Icons.copy))]),
      TextField(controller:search,onChanged:(v)=>setState(()=>query=v),decoration:const InputDecoration(labelText:'Find a song')),
      DropdownButton<String>(isExpanded:true,value:song!=null&&songs.any((p)=>p['song_id']==song&&('${p['title']} ${p['category']}').toLowerCase().contains(query.toLowerCase()))?song:null,hint:const Text('Call song'),items:[for(final p in songs.where((p)=>('${p['title']} ${p['category']}').toLowerCase().contains(query.toLowerCase())))DropdownMenuItem(value:p['song_id'] as String,child:Text(p['title'] as String,overflow:TextOverflow.ellipsis))],onChanged:(id){if(!pack.valid)return;host!.call(id);setState(()=>selectSong(id));}),
      OutlinedButton(onPressed:(){host!.call(null);setState(()=>selectSong(null));},child:const Text('Clear current song')),
     ],
    ]else...[
     if(!following)...[TextField(controller:code,decoration:const InputDecoration(labelText:'Director’s local session code'),autocorrect:false,enableSuggestions:false),FilledButton(onPressed:join,child:const Text('Join local performance'))],
     if(following)Row(children:[Icon(connected?Icons.wifi:Icons.wifi_off),const SizedBox(width:8),Expanded(child:Text(connected?'Local network connected':'Reconnecting')),TextButton(onPressed:(){timer?.cancel();setState((){following=false;connected=false;part=null;song=null;});},child:const Text('Leave'))]),
    ],
    if(options.length>1)DropdownButton<String>(isExpanded:true,value:part,items:options.map((p)=>DropdownMenuItem(value:p['id'] as String,child:Text(p['instrument'] as String))).toList(),onChanged:(v)=>setState(()=>part=v)),
   ])),
   Expanded(child:selected==null?const Center(child:Text('Waiting for a piece.')):PdfViewer.file(pack.file(selected['id'] as String).path,key:ValueKey('$command-$part'),params:musicViewerParams)),
  ])));
 }
}
