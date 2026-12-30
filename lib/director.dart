import 'enrollment.dart';
import 'director_status.dart';
import 'fast_cues.dart';
import 'action_feedback.dart';
import 'director_tools.dart';
import 'ensemble_picker.dart';
import 'help.dart';
import 'edit_fields.dart';
import 'hybrid.dart';
import 'dart:math';
import 'performance_display.dart';
import 'performance_status.dart';
import 'dart:async';
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'offline.dart';

class DirectorScreen extends StatefulWidget{
 final String? scope;
 const DirectorScreen({this.scope,super.key});
 @override State<DirectorScreen> createState()=>_DirectorScreenState();
}
class _DirectorScreenState extends State<DirectorScreen>{
 final db=Supabase.instance.client;
 StreamSubscription<AuthState>? auth;
 List<Map<String,dynamic>> ensembles=[],songs=[],parts=[],members=[],invites=[];
 Map<String,dynamic>? performance;
 String? ensemble;
 Map<String,String> logos={};
 bool ensembleGrid=true;
 String message='',query='';
 bool sharedLaunch=false;
 bool busy=false,approved=false,accountDirector=false,administrator=false,grid=false,owner=false;
 List<Map<String,dynamic>> setlists=[];
 List<Map<String,dynamic>> get upcoming=>List<Map<String,dynamic>>.from(performance?['upcoming'] as List? ?? []);
 final thumbnails=<String,Future<PdfDocumentRef>>{};
 String? pendingQueue,launchPart;
 final scoreCache=DirectorScoreCache();
 final partsBySong=<String,List<Map<String,dynamic>>>{};
 void indexParts(){
  partsBySong.clear();
  for(final p in parts){(partsBySong[p['song_id'] as String]??=[]).add(p);}
  for(final ps in partsBySong.values){ps.sort((a,b)=>(a['instrument'] as String).compareTo(b['instrument'] as String));}
 }
 void warmNext(){
  final next=upcoming.firstOrNull;
  if(next==null)return;
  final part=directorScorePart(songParts(next['song_id'] as String),shared:next['shared']==true);
  if(part!=null)scoreCache.warm(db,part);
 }
 void applyPerformance(Map<String,dynamic>? state){
  if(!mounted)return;
  if(state!=null&&performance!=null&&stateRevision(state)<stateRevision(performance))return;
  setState((){performance=state;statusConnected=true;});
  warmNext();
 }
 Future<void> reloadPerformance() async{
  final e=selected,uid=db.auth.currentUser?.id;
  final state=await db.from('performance_state').select(performanceFields).eq('ensemble_id',e).maybeSingle();
  if(mounted&&ensemble==e&&db.auth.currentUser?.id==uid)applyPerformance(state);
 }
 bool get canCall=>ensembles.any((e)=>e['id']==ensemble&&e['manage_role']=='director');
 int tab=0,gridPage=0;
 Timer? statusTimer;
 bool statusChecking=false,statusConnected=false;
 @override void initState(){
  super.initState();
  auth=db.auth.onAuthStateChange.listen((event){if(!mounted)return;if(event.event==AuthChangeEvent.signedOut){thumbnails.clear();scoreCache.clear();partsBySong.clear();setState((){ensembles=[];logos={};songs=[];parts=[];members=[];invites=[];ensemble=null;performance=null;approved=false;administrator=false;owner=false;setlists=[];});}else if(event.event==AuthChangeEvent.signedIn&&!busy){unawaited(run(load));}});
  unawaited(run(load));
  statusTimer=Timer.periodic(const Duration(seconds:4),(_)=>unawaited(refreshPerformanceStatus()));
 }
 @override void dispose(){scoreCache.clear();statusTimer?.cancel();auth?.cancel();super.dispose();}
 Future<void> run(Future<void> Function() fn) async{
  if(busy||!mounted)return;
  setState((){busy=true;message='';});
  try{await fn();}catch(e){if(mounted)await showActionError(context,e);}
  finally{if(mounted)setState(()=>busy=false);}
 }
 void status(String s){if(mounted){setState(()=>message=s);ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}}
 String get selected=>ensemble??(throw StateError('Select an ensemble first.'));
 Future<void> load() async{
  final uid=db.auth.currentUser?.id;
  if(uid==null){status('Sign in from Ensembles first.');return;}
  final data=await Future.wait<dynamic>([
   db.from('director_roles').select('role,is_owner').eq('user_id',uid).maybeSingle(),
   db.from('ensembles').select('id,name,owner_id').order('name'),
   db.from('memberships').select('ensemble_id,member_type').eq('user_id',uid),
   readThumbnailPreference('director',uid),readSelectedEnsemble(uid),readEnsembleLogos(db),readEnsembleGrid(uid),
  ]);
  if(!mounted||db.auth.currentUser?.id!=uid)return;
  final role=data[0] as Map<String,dynamic>?;
  final available=List<Map<String,dynamic>>.from(data[1] as List);
  final co=List<Map<String,dynamic>>.from(data[2] as List);
  final rows=<Map<String,dynamic>>[];
  for(final e in available){final type=co.where((m)=>m['ensemble_id']==e['id']).firstOrNull?['member_type'];if(role!=null&&(e['owner_id']==uid||type=='director'))rows.add({...e,'manage_role':'director'});else if(type=='staff')rows.add({...e,'manage_role':'staff'});}
  if(!mounted||db.auth.currentUser?.id!=uid)return;
  final view=data[3] as bool;
  if(widget.scope!=null)rows.removeWhere((r)=>r["id"]!=widget.scope);
  final selectedBefore=data[4] as String?;
  final images=data[5] as Map<String,String>;
  final ensembleView=data[6] as bool;
  if(!mounted||db.auth.currentUser?.id!=uid)return;
  setState((){grid=view;owner=role?['is_owner']==true;accountDirector=role!=null;administrator=role?['role']=='administrator';approved=role!=null||rows.isNotEmpty;});
  if(!approved){status('Director or staff authorization required.');return;}
  if(!mounted||db.auth.currentUser?.id!=uid)return;
  setState((){ensembles=List<Map<String,dynamic>>.from(rows);logos=images;ensembleGrid=ensembleView;ensemble=chooseEnsemble(ensembles,ensemble??selectedBefore);if(!canCall&&tab==0)tab=1;});
  await detail();
 }
 Future<List<Map<String,dynamic>>> fetchParts(String e) async{
  final p=<Map<String,dynamic>>[];
  for(int offset=0;;offset+=200){
   final page=await db.from('parts').select('id,song_id,title,category,instrument,object_path,source_filename').eq('ensemble_id',e).order('id').range(offset,offset+199);
   p.addAll(List<Map<String,dynamic>>.from(page));if(page.length<200)break;
  }
  return p;
 }
 Future<void> detail() async{
  final e=ensemble,uid=db.auth.currentUser?.id;
  if(e==null||uid==null)return;
  final data=await Future.wait<dynamic>([
   db.from('songs').select('id,title,category').eq('ensemble_id',e).order('title'),
   fetchParts(e),
   db.from('memberships').select('user_id,display_name,email,instruments,member_type,device_mode').eq('ensemble_id',e),
   db.from('player_readiness').select('*').eq('ensemble_id',e),
   db.from('player_preferences').select('user_id,default_part').eq('ensemble_id',e),
   db.from('invites').select('code,display_name,email,instruments,expires_at,member_type').eq('ensemble_id',e),
   db.from('performance_state').select(performanceFields).eq('ensemble_id',e).maybeSingle(),
   if(canCall)db.from('setlists').select().eq('ensemble_id',e).order('name') else Future.value(<Map<String,dynamic>>[]),
  ]);
  if(!mounted||ensemble!=e||db.auth.currentUser?.id!=uid)return;
  final m=List<Map<String,dynamic>>.from(data[2] as List);
  final readiness={for(final r in data[3] as List)r['user_id']:r};
  final prefs={for(final r in data[4] as List)r['user_id']:r['default_part']};
  for(final p in m){p['readiness']=readiness[p['user_id']];p['default_part']=prefs[p['user_id']];}
  final state=data[6] as Map<String,dynamic>?;
  setState((){gridPage=0;thumbnails.clear();scoreCache.bind(db,e,uid,canCall);setlists=List<Map<String,dynamic>>.from(data[7] as List);songs=List<Map<String,dynamic>>.from(data[0] as List);parts=data[1] as List<Map<String,dynamic>>;indexParts();members=m;invites=List<Map<String,dynamic>>.from(data[5] as List);if(state==null||performance==null||stateRevision(state)>=stateRevision(performance))performance=state;statusConnected=true;});
  warmNext();
 }
 Future<void> refreshPerformanceStatus() async{
  final e=ensemble,uid=db.auth.currentUser?.id;
  if(!mounted||busy||statusChecking||e==null||uid==null||tab!=0||!canCall||ModalRoute.of(context)?.isCurrent!=true)return;
  statusChecking=true;
  try{
   final data=await Future.wait([
    db.from('performance_state').select(performanceFields).eq('ensemble_id',e).maybeSingle().timeout(const Duration(seconds:4)),
    db.from('player_readiness').select('*').eq('ensemble_id',e).timeout(const Duration(seconds:4)),
   ]);
   if(!mounted||busy||ensemble!=e||db.auth.currentUser?.id!=uid)return;
   final state=data[0] as Map<String,dynamic>?;
   final readiness={for(final r in data[1] as List)r['user_id']:r};
   setState((){
    statusConnected=true;
    if(state==null||isNewerPerformance(state,performance))performance=state;
    for(final m in members)m['readiness']=readiness[m['user_id']];
   });
   warmNext();
  }catch(_){if(mounted&&ensemble==e&&db.auth.currentUser?.id==uid)setState(()=>statusConnected=false);}
  finally{statusChecking=false;}
 }
 Future<List<String>?> fields(String title,List<String> labels,List<String> values,{List<int>? limits}) async{
  if(!mounted)return null;
  final result=await editFields(context,title,labels,values,limits:limits);
  return mounted?result:null;
 }
 Future<bool> confirm(String title,String text) async=>await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(title),content:Text(text),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Continue'))]))??false;
 List<String> instruments(String text){
  final p=text.split(';').map((s)=>s.trim()).where((s)=>s.isNotEmpty).toSet().toList();
  if(p.isEmpty||p.length>20||p.any((s)=>s.length>100))throw StateError('Enter 1–20 instrument labels separated by semicolons.');
  return p;
 }
 Future<void> approveDirector(bool approve) async{
  if(!administrator)return;
  final f=await fields(approve?'Approve director':'Revoke director',['Verified account email'],[''],limits:[320]);if(f==null||f.first.isEmpty)return;
  if(!await confirm('Confirm director access',f.first))return;
  final result=await db.rpc('set_scotty_director',params:{'p_email':f.first,'p_approve':approve});status(result.toString());
 }
 Future<void> create() async{
  final f=await fields('Create ensemble',['Ensemble name'],[''],limits:[120]);if(f==null||f.first.isEmpty)return;
  final e=await db.from('ensembles').insert({'name':f.first}).select('id').single();ensemble=e['id'] as String;final uid=db.auth.currentUser?.id;if(uid!=null)await saveSelectedEnsemble(uid,ensemble!);await load();
 }
 Future<void> chooseDirectorEnsemble(String id) async{
  final uid=db.auth.currentUser?.id;
  if(uid==null)return;
  setState((){ensemble=id;songs=[];parts=[];partsBySong.clear();scoreCache.clear();members=[];invites=[];performance=null;setlists=[];query='';gridPage=0;thumbnails.clear();if(!canCall&&tab==0)tab=1;});
  await saveSelectedEnsemble(uid,id);
  await detail();
 }
 Future<void> uploadLogo() async{
  if(!canCall)return;
  final id=selected,uid=db.auth.currentUser?.id;
  const types=XTypeGroup(label:'PNG or JPEG',extensions:['png','jpg','jpeg'],mimeTypes:['image/png','image/jpeg'],uniformTypeIdentifiers:['public.png','public.jpeg']);
  final file=await openFile(acceptedTypeGroups:[types]);if(file==null)return;
  if(await file.length()>maxLogoFileBytes)throw StateError('Choose a PNG or JPEG under 8 MB.');
  final encoded=await normalizeEnsembleLogo(await file.readAsBytes());
  if(!mounted||uid!=db.auth.currentUser?.id||ensemble!=id)return;
  await db.from('ensemble_logos').upsert({'ensemble_id':id,'png_base64':encoded},onConflict:'ensemble_id').select('ensemble_id').single();
  if(mounted){setState(()=>logos[id]=encoded);status('Ensemble logo updated.');}
 }
 Future<void> removeLogo() async{
  if(!canCall||!await confirm('Remove ensemble logo?','The ensemble will display its initials instead.'))return;
  final id=selected;
  await db.from('ensemble_logos').delete().eq('ensemble_id',id).select('ensemble_id').single();
  if(mounted){setState(()=>logos.remove(id));status('Ensemble logo removed.');}
 }
 Future<void> activeGuard(String id) async{
  final p=await db.from('performance_state').select('active,song_id,next_song_id,upcoming').eq('ensemble_id',selected).maybeSingle();
  if(p?['active']==true&&(p?['song_id']==id||p?['next_song_id']==id||(p?['upcoming'] as List? ?? []).any((e)=>e['song_id']==id)))throw StateError('Call another song or end the performance before editing this song.');
 }
 List<Map<String,dynamic>> songParts(String id)=>partsBySong[id]??const [];
 Future<void> viewPart(Map<String,dynamic> p) async{
  final bytes=await scoreCache.get(db,p);if(db.auth.currentUser==null)return;
  if(!mounted)return;
  await Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>MusicReaderScreen(title:'${p['title']} · ${p['instrument']}',documentRef:PdfDocumentRefData(bytes,sourceName:p['id'] as String))));
 }
 Future<void> call(Map<String,dynamic>? song,{bool active=true,bool preview=false,String? name,bool shared=false}) async{
  if(!canCall)throw StateError('Only directors can call songs.');
  if(shared&&(song==null||sharedScore(songParts(song['id'] as String))==null))throw StateError('Upload the common full score as instrument All before launching synchronized score mode.');
  final fresh=await db.from('performance_state').select('sync_version,performance_name,next_song_id,active').eq('ensemble_id',selected).maybeSingle();
  if(song==null&&(fresh?['active']==true)==active){await reloadPerformance();throw StateError('Performance status changed. Check the current performance.');}
  final command=newCommandId();
  final state=HybridState(ensemble:selected,command:command,name:name??fresh?['performance_name'] as String? ?? 'Performance',active:active,version:max(DateTime.now().millisecondsSinceEpoch,((fresh?['sync_version'] as num?)?.toInt()??0)+1),song:song?['id'] as String?,next:(active&&song!=null)?(fresh?['next_song_id'] as String?):null,page:shared?1:null);
  final result=await db.rpc('publish_scotty_state_v2',params:state.rpcArgs());
  final row=result is List?result.first:result;
  if(row is! Map||row['command_id']!=command)throw StateError('Another director changed the performance. Refresh and retry.');
  applyPerformance(Map<String,dynamic>.from(row));status(song==null?(active?'Waiting for a piece':'Performance ended'):'Called ${song['title']}');
  if(preview&&song!=null)await currentScore();
 }
 bool readyPack(Map<String,dynamic> p){
  final r=p['readiness'];if(r is! Map)return false;
  return (r['downloaded_count'] as num? ?? 0)>0&&(DateTime.tryParse(r['expires_at'] as String? ?? '')?.isAfter(DateTime.now())??false);
 }
 bool followingNow(Map<String,dynamic> p){
  return recentlyFollowing(p['readiness'],DateTime.now());
 }
 Future<void> hybridPerformance() async{
  if(upcoming.length>1)throw StateError('Use the online conductor for a multi-piece setlist. The offline/hybrid conductor supports one queued tune.');
  final uid=db.auth.currentUser?.id;
  if(uid==null)return;
  final packs=await readOfflinePacks(signedInUser:uid);
  if(!mounted||db.auth.currentUser?.id!=uid)return;
  final pack=packs.where((p)=>p.ensembleId==selected&&p.director).firstOrNull;
  if(pack==null)throw StateError('Prepare offline director music first, then launch hybrid performance.');
  await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>OfflineLive(pack:pack,sender:scoreCache.cues)));
  if(mounted)await detail();
 }
 Future<void> startNamed() async{
  final f=await fields('Name performance',['Performance name'],[performance?['performance_name'] as String? ?? ''],limits:[120]);
  if(f==null||f[0].isEmpty)return;
  await call(null,name:f[0]);
 }
 bool canShare(String id)=>sharedScore(songParts(id))!=null;
 Future<void> setQueue(List<Map<String,dynamic>> order) async{
  if(!canCall||performance?['active']!=true)throw StateError('Start a performance first.');
  final row=await db.from('performance_state').update({'upcoming':order}).eq('ensemble_id',selected).eq('sync_version',performance!['sync_version']).select(performanceFields).maybeSingle();
  if(row==null){await reloadPerformance();throw StateError('Performance changed. Try again.');}
  applyPerformance(row);
 }
 Future<void> queueSong(Map<String,dynamic>? song) async{
  if(performance?['active']!=true||pendingQueue!=null||(song!=null&&song['id']==performance?['next_song_id']))return;
  if(song!=null&&sharedLaunch&&!canShare(song['id'] as String))throw StateError('Upload the shared score as All first.');
  if(song!=null){
   final id=song['id'] as String;
   setState(()=>pendingQueue=id);
   final part=directorScorePart(songParts(id),shared:sharedLaunch);
   if(part!=null)scoreCache.warm(db,part);
  }
  try{await setQueue(song==null?[]:[{'song_id':song['id'],'shared':sharedLaunch},...upcoming]);}catch(_){await reloadPerformance();rethrow;}finally{if(mounted)setState(()=>pendingQueue=null);}
 }
 Future<void> editSetlist({Map<String,dynamic>? saved,bool live=false}) async{
  final result=await Navigator.push<Map<String,dynamic>>(context,MaterialPageRoute(builder:(_)=>SetlistEditor(songs:songs.where((s)=>songParts(s['id'] as String).isNotEmpty).toList(),entries:live?upcoming:List<Map<String,dynamic>>.from(saved?['entries'] as List? ?? []),name:saved?['name'] as String? ?? '',named:!live,canShare:canShare)));
  if(result==null)return;
  if(live){await setQueue(List<Map<String,dynamic>>.from(result['entries'] as List));return;}
  if(saved==null){await db.from('setlists').insert({...result,'ensemble_id':selected});}
  else{await db.from('setlists').update(result).eq('id',saved['id']).eq('ensemble_id',selected);}
  await detail();status('Setlist saved.');
 }
 Future<void> launchNext({bool preview=true}) async{
  final state=performance;
  if(state==null||state['active']!=true||upcoming.isEmpty)throw StateError('Queue a song first.');
  try{
   final command=newCommandId();
   final part=directorScorePart(songParts(state['next_song_id'] as String),shared:nextIsShared(state));
   if(preview&&part!=null)setState(()=>launchPart=part['id'] as String);

   final result=await db.rpc('scotty_launch_next',params:{'p_ensemble':selected,'p_expected':state['sync_version'],'p_command':command}).timeout(const Duration(seconds:6));
   final row=result is List?result.first:result;
   if(row is! Map||row['command_id']!=command)throw StateError('Performance changed. Try again.');
   if(mounted&&performance==state)scoreCache.preview(state);
   applyPerformance(Map<String,dynamic>.from(row));
  }catch(_){unawaited(reloadPerformance());rethrow;}
  finally{if(mounted)setState(()=>launchPart=null);}
  if(preview&&mounted)await currentScore();
 }
 Future<void> currentScore() async{
  if(!mounted)return;
  await Navigator.push(context,PageRouteBuilder<void>(transitionDuration:Duration.zero,pageBuilder:(_,animation,secondary)=>OnlineConductor(end:()=>call(null,active:false),db:db,ensemble:selected,parts:parts,initialState:performance,scoreCache:scoreCache)));
  if(mounted)await reloadPerformance();
 }
 Future<void> editSong(Map<String,dynamic> s) async{
  await activeGuard(s['id'] as String);
  final f=await fields('Edit song',['Title','Category'],[s['title'] as String,s['category'] as String],limits:[200,100]);if(f==null)return;
  if(f.any((x)=>x.isEmpty))throw StateError('Title and category are required.');
  await db.from('songs').update({'title':f[0],'category':f[1]}).eq('ensemble_id',selected).eq('id',s['id']).select('id').single();await detail();status('Song updated.');
 }
 Future<void> removePart(Map<String,dynamic> p) async{
  await db.storage.from('scotty-music').remove([p['object_path'] as String]);
  await db.from('parts').delete().eq('ensemble_id',selected).eq('id',p['id']).select('id').single();
 }
 Future<void> removeSong(Map<String,dynamic> s) async{
  await activeGuard(s['id'] as String);
  if(!await confirm('Remove song?','Permanently delete ${s['title']} and every PDF in the song?'))return;
  try{for(final p in songParts(s['id'] as String))await removePart(p);await db.from('songs').delete().eq('ensemble_id',selected).eq('id',s['id']).select('id').single();}finally{await detail();}
 }
 Future<void> editPart(Map<String,dynamic> p) async{
  await activeGuard(p['song_id'] as String);
  final f=await fields('Edit part',['Instrument label'],[p['instrument'] as String],limits:[100]);if(f==null||f[0].isEmpty)return;
  if(songParts(p['song_id'] as String).any((x)=>x['id']!=p['id']&&(x['instrument'] as String).toLowerCase()==f[0].toLowerCase()))throw StateError('This song already has that instrument.');
  if(f[0]=='All'&&p['instrument']!='All'&&!await confirm('Share with all?','Every ensemble member will have access to this PDF.'))return;
  await db.from('parts').update({'instrument':f[0]}).eq('ensemble_id',selected).eq('id',p['id']).select('id').single();await detail();
 }
 Future<void> upload(Map<String,dynamic>? song) async{
  if(song!=null)await activeGuard(song['id'] as String);
  // Use the native document picker only; no photo library or camera picker.
  const pdfType=XTypeGroup(label:'PDF sheet music',extensions:['pdf'],mimeTypes:['application/pdf'],uniformTypeIdentifiers:['com.adobe.pdf']);
  final file=await openFile(acceptedTypeGroups:[pdfType]);if(file==null)return;
  if(await file.length()>26214400)throw StateError('Choose a PDF under 25 MB.');
  final f=await fields('Upload authorized PDF',song==null?['Title','Category','Instrument']:['Instrument'],song==null?[file.name.replaceFirst(RegExp(r'\.pdf$',caseSensitive:false),''),'Repertoire','']:[''],limits:song==null?[200,100,100]:[100]);
  if(f==null||f.any((x)=>x.isEmpty))return;
  if(!await confirm('Distribution permission','I have permission to distribute this PDF digitally.'))return;
  final bytes=await file.readAsBytes();
  if(bytes.length<5||bytes.length>26214400||String.fromCharCodes(bytes.take(5))!='%PDF-')throw StateError('Invalid PDF.');
  final instrument=f.last;
  if(song==null){final matching=await db.from('songs').select('id,title,category').eq('ensemble_id',selected).eq('title',f[0]).eq('category',f[1]).maybeSingle();song=matching;}
  if(song!=null){await activeGuard(song['id'] as String);if(songParts(song['id'] as String).any((p)=>(p['instrument'] as String).toLowerCase()==instrument.toLowerCase()))throw StateError('This song already has that instrument.');}
  final p=await db.from('parts').insert({'ensemble_id':selected,'song_id':song?['id'],'title':song?['title']??f[0],'category':song?['category']??f[1],'instrument':instrument,'source_filename':file.name.length>500?file.name.substring(0,500):file.name}).select('id,object_path').single();
  try{await db.storage.from('scotty-music').uploadBinary(p['object_path'] as String,bytes,fileOptions:const FileOptions(contentType:'application/pdf'));}
  catch(e){await db.storage.from('scotty-music').remove([p['object_path'] as String]);await db.from('parts').delete().eq('id',p['id']);rethrow;}
  await detail();status('Part uploaded.');
 }
 Future<void> editPlayer(Map<String,dynamic>? p,{bool pending=true}) async{
  final f=await fields(p==null?'Invite player':'Edit player',pending?['Name','Email (optional)','Parts separated by semicolons']:['Name','Parts separated by semicolons'],pending?[p?['display_name'] as String? ?? '',p?['email'] as String? ?? '',(p?['instruments'] as List? ?? []).join('; ')]:[p?['display_name'] as String? ?? '',(p?['instruments'] as List? ?? []).join('; ')],limits:pending?[200,320,2000]:[200,2000]);
  if(f==null)return;final labels=instruments(f.last);
  final values=<String,dynamic>{'display_name':f[0].isEmpty?null:f[0],'instruments':labels};
  if(pending){final email=f[1].toLowerCase();if(email.isNotEmpty&&!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email))throw StateError('Invalid email.');values['email']=email.isEmpty?null:email;}
  if(p==null){
   if(values['email']!=null&&[...members,...invites].any((p)=>(p['email'] as String?)?.toLowerCase()==values['email']))throw StateError('This email is already on the roster.');
   await db.from('invites').insert({...values,'ensemble_id':selected,'instrument':labels.first});
  }else if(pending){await db.from('invites').update(values).eq('ensemble_id',selected).eq('code',p['code']).select('code').single();}
  else{await db.from('memberships').update(values).eq('ensemble_id',selected).eq('user_id',p['user_id']).select('user_id').single();}
  await detail();
 }
 Future<void> memberDetails(Map<String,dynamic> p) async{
  await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:Text((p['display_name']??'Member') as String),content:Text("Email: ${p['email']??'—'}\nMember type: ${p['member_type']}\nAssignments: ${(p['instruments'] as List).join(', ')}\nDefault: ${p['default_part']??'—'}\nDownloaded: ${readyPack(p)?'Reported ready':'Not reported'}\nFollowing online: ${followingNow(p)?'Recently active':'Not reported'}"),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
 }
 Future<void> changeMemberType(Map<String,dynamic> p,bool pending) async{
  if(!canCall)throw StateError('Only directors can change member types.');
  final type=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(title:const Text('Member type'),children:[for(final t in ['director','staff','section leader','member'])SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,t),child:Text(t))]));
  if(type==null)return;
  await db.from(pending?'invites':'memberships').update({'member_type':type}).eq('ensemble_id',selected).eq(pending?'code':'user_id',p[pending?'code':'user_id']).select(pending?'code':'user_id').single();
  await detail();
 }
 Future<void> removePlayer(Map<String,dynamic> p,bool pending) async{
  if(!await confirm('Remove player?','Remove the player or pending invitation from this ensemble?'))return;
  if(pending)await db.from('invites').delete().eq('ensemble_id',selected).eq('code',p['code']);
  else await db.from('memberships').delete().eq('ensemble_id',selected).eq('user_id',p['user_id']);
  await detail();
 }
 Future<void> openWebsite() async{
  if(!await launchUrl(Uri.parse('https://scottyup.com/'),mode:LaunchMode.inAppBrowserView))throw StateError('Could not open the director website.');
 }
 Future<void> showParts(Map<String,dynamic> s) async{
  if(!mounted)return;
  final items=songParts(s['id'] as String);
  ModalRoute<dynamic>? sheetRoute;
  final choice=await showModalBottomSheet<Map<String,dynamic>>(context:context,isScrollControlled:true,builder:(ctx){sheetRoute=ModalRoute.of(ctx);return SafeArea(child:SizedBox(height:MediaQuery.of(ctx).size.height*0.65,child:ListView(children:[ListTile(title:Text(s['title'] as String),subtitle:const Text('Choose a PDF or manage a part')),for(final p in items)ListTile(title:Text(p['instrument'] as String),subtitle:Text(p['source_filename'] as String? ?? ''),onTap:()=>Navigator.pop(ctx,{'action':'view','part':p}),trailing:PopupMenuButton<String>(onSelected:(a)=>Navigator.pop(ctx,{'action':a,'part':p}),itemBuilder:(_)=>const [PopupMenuItem(value:'edit',child:Text('Edit assignment')),PopupMenuItem(value:'remove',child:Text('Remove PDF'))])),ListTile(leading:const Icon(Icons.add),title:const Text('Add part'),onTap:()=>Navigator.pop(ctx,{'action':'add'}))])));});
  await sheetRoute?.completed;
  if(choice==null||!mounted)return;
  final p=choice['part'] as Map<String,dynamic>?;
  switch(choice['action']){
   case 'view':await viewPart(p!);break;
   case 'edit':await editPart(p!);break;
   case 'remove':await activeGuard(s['id'] as String);if(await confirm('Delete PDF?','Permanently remove this instrumental part?')){await removePart(p!);await detail();}break;
   case 'add':await upload(s);break;
  }
 }
 @override Widget build(BuildContext context){
  if(launchPart!=null&&scoreCache.openings.ready(launchPart))return PerformanceAwake(child:Scaffold(body:SafeArea(child:Stack(children:[
   Positioned.fill(child:OpeningFrame(scoreCache.openings,launchPart)),const LinearProgressIndicator()
  ]))));
  final filtered=songs.where((s)=>('${s['title']} ${s['category']}').toLowerCase().contains(query.toLowerCase())).toList();
  final visibleGrid=filtered.skip(gridPage*24).take(24).toList();
  return PerformanceAwake(enabled:approved&&tab==0&&performance?['active']==true,child:Scaffold(appBar:AppBar(title:Text(ensembles.where((e)=>e['id']==ensemble).firstOrNull?['name']??'Director portal',overflow:TextOverflow.ellipsis),actions:[if(administrator)IconButton(tooltip:'Administration',onPressed:busy?null:()=>run(()async{await Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>AdministrationScreen(db:db,owner:owner)));await load();}),icon:const Icon(Icons.admin_panel_settings)),IconButton(tooltip:'Help',onPressed:()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>const HelpScreen())),icon:const Icon(Icons.help_outline)),IconButton(onPressed:busy?null:()=>run(load),icon:const Icon(Icons.refresh))]),body:ListView(padding:const EdgeInsets.all(16),children:[
   if(busy)const LinearProgressIndicator(),
   if(message.isNotEmpty)Padding(padding:const EdgeInsets.all(10),child:Text(message)),
   if(db.auth.currentUser==null)const Text('Sign in under Ensembles first.'),
   if(db.auth.currentUser!=null&&approved)...[
    if(widget.scope==null)EnsemblePicker(ensembles:ensembles,logos:logos,selected:ensemble,grid:ensembleGrid,
      onSelect:busy?null:(id)=>unawaited(run(()=>chooseDirectorEnsemble(id))),
      onLayout:(v){setState(()=>ensembleGrid=v);unawaited(saveEnsembleGrid(db.auth.currentUser!.id,v));}),
    Wrap(spacing:8,runSpacing:4,children:[
      if(widget.scope==null&&accountDirector)OutlinedButton.icon(onPressed:busy?null:()=>run(create),icon:const Icon(Icons.add),label:const Text('Create ensemble')),
      if(tab==2&&canCall)OutlinedButton.icon(onPressed:busy?null:()=>run(uploadLogo),icon:const Icon(Icons.image_outlined),label:Text(logos.containsKey(ensemble)?'Change logo':'Upload logo')),
      if(tab==2&&canCall&&logos.containsKey(ensemble))TextButton(onPressed:busy?null:()=>run(removeLogo),child:const Text('Remove logo')),
    ]),
    if(ensemble!=null)...[
     SegmentedButton<int>(segments:[if(canCall)const ButtonSegment(value:0,label:Text('Performance')),const ButtonSegment(value:1,label:Text('Library')),const ButtonSegment(value:2,label:Text('Players'))],selected:{tab},onSelectionChanged:busy?null:(v)=>setState(()=>tab=v.first)),
     if(tab==0)...[
      if(performance?['active']==true)DirectorStatus(performance!),
      PerformanceButton(active:performance?['active']==true,enabled:!busy,start:()=>run(startNamed),end:(){
       if(mounted&&!busy&&performance?['active']==true)unawaited(run(()=>call(null,active:false)));
      }),
      SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Synchronized score'),subtitle:const Text('Launch the shared All PDF and turn every player’s page.'),value:sharedLaunch,onChanged:busy?null:(v)=>setState(()=>sharedLaunch=v)),
      Card(child:ListTile(title:const Text('UP NEXT'),subtitle:Text(performance?['next_title'] as String? ?? '—',style:Theme.of(context).textTheme.titleLarge))),
      OutlinedButton.icon(onPressed:busy?null:()=>run(hybridPerformance),icon:const Icon(Icons.sensors),label:const Text('Hybrid performance · Wi-Fi + Bluetooth')),
      ExpansionTile(title:Text(statusConnected?'${members.where(followingNow).length} recently following online':'Connection interrupted · last status retained'),subtitle:const Text('Connection options and readiness'),children:[Text('${members.where(readyPack).length}/${members.length} report downloaded music. Offline-only followers cannot be counted here.'),for(final m in members)ListTile(dense:true,leading:Icon(followingNow(m)?Icons.sensors:Icons.sensors_off,color:followingNow(m)?Colors.green:null),title:Text((m['display_name']??m['email']??'Player') as String),subtitle:Text(followingNow(m)?'Recently following online':'Not reporting live status'))]),
      Wrap(spacing:8,children:[FilledButton.icon(onPressed:busy||performance?['active']!=true||performance?['next_song_id']==null?null:()=>run(launchNext),icon:const Icon(Icons.play_arrow),label:const Text('Launch next tune')),OutlinedButton(onPressed:busy||performance?['song_id']==null?null:()=>run(currentScore),child:const Text('Current score')),TextButton(onPressed:busy||performance?['active']!=true||performance?['next_song_id']==null?null:()=>run(()async{if(await confirm('Clear upcoming queue?','Remove all upcoming pieces from this performance?'))await queueSong(null);}),child:const Text('Clear queue'))]),
      OutlinedButton(onPressed:busy||performance?['active']!=true?null:()=>run(()=>editSetlist(live:true)),child:Text('Edit upcoming queue (${upcoming.length})')),
      ExpansionTile(title:const Text('Saved setlists'),children:[TextButton.icon(onPressed:busy?null:()=>run(()=>editSetlist()),icon:const Icon(Icons.add),label:const Text('New setlist')),for(final list in setlists)ListTile(title:Text(list['name'] as String),subtitle:Text('${(list['entries'] as List).length} pieces'),onTap:busy?null:()=>run(()=>editSetlist(saved:list)),trailing:Wrap(children:[IconButton(tooltip:'Load setlist',onPressed:busy||performance?['active']!=true?null:()=>run(()async{if(await confirm('Load setlist?','Replace the upcoming queue with ${list['name']}?'))await setQueue(List<Map<String,dynamic>>.from(list['entries'] as List));}),icon:const Icon(Icons.playlist_add)),IconButton(tooltip:'Delete setlist',onPressed:busy?null:()=>run(()async{if(await confirm('Delete setlist?',list['name'] as String)){await db.from('setlists').delete().eq('id',list['id']).eq('ensemble_id',selected);await detail();}}),icon:const Icon(Icons.delete_outline))]))]),
     ],
     if(tab==0||tab==1)...[
      TextField(onChanged:(v)=>setState((){query=v;gridPage=0;thumbnails.clear();}),decoration:const InputDecoration(labelText:'Search repertoire')),
      if(tab==1)IconButton(tooltip:grid?'List view':'Thumbnail view',onPressed:(){setState((){grid=!grid;gridPage=0;thumbnails.clear();});unawaited(saveThumbnailPreference('director',db.auth.currentUser?.id,grid));},icon:Icon(grid?Icons.view_list:Icons.grid_view)),
      if(tab==1)FilledButton.icon(onPressed:busy?null:()=>run(()=>upload(null)),icon:const Icon(Icons.upload_file),label:const Text('Upload PDF')),
      if(tab==1&&grid)GridView.builder(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),gridDelegate:const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent:190,childAspectRatio:.68,crossAxisSpacing:8,mainAxisSpacing:8),itemCount:visibleGrid.length,itemBuilder:(context,i){final s=visibleGrid[i];final ps=songParts(s['id'] as String);final p=ps.where((p)=>['score','director','full score','all'].contains((p['instrument'] as String).toLowerCase())).firstOrNull??ps.firstOrNull;return Card(key:ValueKey(s['id']),child:InkWell(onTap:busy?null:()=>run(()=>showParts(s)),child:Column(children:[Expanded(child:p==null?const Icon(Icons.picture_as_pdf):FutureBuilder<PdfDocumentRef>(future:thumbnails.putIfAbsent(p['id'] as String,()=>scoreCache.thumbnail(db,p)),builder:(context,snapshot)=>snapshot.hasData?MusicThumbnail(documentRef:snapshot.data!):const Center(child:Icon(Icons.picture_as_pdf)))),Padding(padding:const EdgeInsets.all(6),child:Text(s['title'] as String,maxLines:2,overflow:TextOverflow.ellipsis))])));})
      else for(final s in filtered)Card(key:ValueKey(s['id']),child:ListTile(selected:tab==0&&(pendingQueue??performance?['next_song_id'])==s['id'],selectedTileColor:Theme.of(context).colorScheme.secondaryContainer,splashColor:tab==0?Colors.transparent:null,title:Text(s['title'] as String),subtitle:Text('${s['category']} · ${songParts(s['id'] as String).length} parts'),onTap:busy||tab==0&&(performance?['active']!=true||s['id']==performance?['next_song_id'])?null:()=>run(()=>tab==0?queueSong(s):showParts(s)),trailing:tab==0?TextButton(onPressed:busy||(performance?['active']!=true||s['id']==performance?['next_song_id'])?null:()=>run(()=>queueSong(s)),child:Text(pendingQueue==s['id']?'Queuing…':(pendingQueue??performance?['next_song_id'])==s['id']?'Queued next':'Queue next')):PopupMenuButton<String>(enabled:!busy,onSelected:(a)=>run(()async{switch(a){case 'edit':await editSong(s);break;case 'parts':await showParts(s);break;case 'add':await upload(s);break;case 'remove':await removeSong(s);break;}}),itemBuilder:(_)=>const [PopupMenuItem(value:'edit',child:Text('Edit song details')),PopupMenuItem(value:'parts',child:Text('Edit parts')),PopupMenuItem(value:'add',child:Text('Add a part')),PopupMenuItem(value:'remove',child:Text('Remove song'))]))),
      if(tab==1&&grid&&filtered.length>24)Row(mainAxisAlignment:MainAxisAlignment.center,children:[IconButton(tooltip:'Previous thumbnails',onPressed:gridPage==0?null:()=>setState((){gridPage--;thumbnails.clear();}),icon:const Icon(Icons.chevron_left)),Text('Page ${gridPage+1} / ${(filtered.length/24).ceil()}'),IconButton(tooltip:'Next thumbnails',onPressed:(gridPage+1)*24>=filtered.length?null:()=>setState((){gridPage++;thumbnails.clear();}),icon:const Icon(Icons.chevron_right))]),
     ],
     if(tab==2)...[
      if(canCall)OutlinedButton.icon(onPressed:busy?null:()=>run(()async{await Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>DevicePairingsScreen(db:db,ensemble:selected)));await detail();}),icon:const Icon(Icons.tablet),label:const Text('Ensemble devices')),
      FilledButton.icon(onPressed:busy?null:()=>run(()=>editPlayer(null)),icon:const Icon(Icons.person_add),label:const Text('Invite player')),
      const Text('Joined players'),
      if(canCall)FilledButton.icon(onPressed:busy?null:()=>run(()=>enrollmentSettings(context,db,selected)),icon:const Icon(Icons.key),label:const Text('Ensemble code')),
      for(final p in members)ListTile(leading:possibleDuplicate(p,members)?const Tooltip(message:'Possible duplicate · verify before removing',child:Icon(Icons.person_search)):null,title:Text((p['display_name']??p['email']??'Player') as String),subtitle:Text('${p['member_type']} · ${(p['instruments'] as List).join(', ')} · ${readyPack(p)?'Downloaded':'Not reported'}'),trailing:PopupMenuButton<String>(enabled:!busy,onSelected:(v)=>run(()=>v=='type'?changeMemberType(p,false):v=='remove'?removePlayer(p,false):v=='info'?memberDetails(p):editPlayer(p,pending:false)),itemBuilder:(_)=>[const PopupMenuItem(value:'info',child:Text('View details')),if(canCall||!['director','staff'].contains(p['member_type']))... [const PopupMenuItem(value:'details',child:Text('Edit assignments')),if(canCall&&p['device_mode']==null)const PopupMenuItem(value:'type',child:Text('Change member type')),const PopupMenuItem(value:'remove',child:Text('Remove member'))]])),
      const Text('Pending invitations'),
      for(final p in invites)Card(child:Column(children:[ListTile(title:Text((p['display_name']??p['email']??'Pending player') as String),subtitle:Text('${p['member_type']} · ${(p['instruments'] as List).join(', ')}'),onTap:busy?null:()=>run(()=>editPlayer(p)),trailing:canCall?IconButton(onPressed:busy?null:()=>run(()=>changeMemberType(p,true)),icon:const Icon(Icons.more_vert)):null),Wrap(spacing:8,children:[TextButton(onPressed:busy?null:()=>Clipboard.setData(ClipboardData(text:'Join Scotty: https://scottyup.com/download/ — code: ${p['code']}')),child:const Text('Copy invitation')),TextButton(onPressed:busy?null:()=>run(()async{await db.from('invites').update({'expires_at':DateTime.now().toUtc().add(const Duration(days:6,hours:23)).toIso8601String()}).eq('ensemble_id',selected).eq('code',p['code']);await detail();}),child:const Text('Renew')),TextButton(onPressed:busy?null:()=>run(()=>removePlayer(p,true)),child:const Text('Revoke'))])])),
     ],
     const Divider(),
     if(canCall)OutlinedButton.icon(onPressed:busy?null:()=>run(()=>prepareOfflinePack(db,selected,status)),icon:const Icon(Icons.download),label:const Text('Prepare offline director music')),
    ],
    OutlinedButton(onPressed:busy?null:()=>run(openWebsite),child:const Text('Full dashboard · CSV and smart bulk import')),
   ],
  ])));
 }
}

/// Scope the cache to the director screen; never persist another account's PDFs.
Map<String,dynamic>? directorScorePart(List<Map<String,dynamic>> parts,{required bool shared})=>
 shared?sharedScore(parts):parts.where((p)=>['score','director','full score'].contains((p['instrument'] as String).toLowerCase())).firstOrNull??parts.where((p)=>p['instrument']=='All').firstOrNull??parts.firstOrNull;
class DirectorScoreCache{
 final _files=<String,Future<Uint8List>>{};
 final sizes=<String,int>{};
 void evict(String key){sizes.remove(key);_files.remove(key);}
 final openings=OpeningPages();
 FastCues? cues;
 String? uid,ensemble;
 Future<OfflinePack?>? pack;
 void bind(SupabaseClient db,String e,String user,bool director){
  if(uid!=user||ensemble!=e||director!=(cues!=null)){
   clear();uid=user;ensemble=e;
   if(director)cues=FastCues(db,e);
  }
  pack=readOfflinePacks(signedInUser:user).then<OfflinePack?>((packs)=>packs.where((p)=>p.ensembleId==e&&p.director).firstOrNull,onError:(Object _)=>null);
 }
 void preview(Map<String,dynamic> row,{int? page}){
  if(cues==null||row['command_id']==null)return;
  final base=HybridState.fromCloud(ensemble!,row);
  unawaited(cues!.send(base,page:page,song:page==null?base.next:null));
 }
 void clear(){sizes.clear();_files.clear();openings.clear();cues?.dispose();cues=null;pack=null;uid=null;ensemble=null;}
 Future<File?> local(Map<String,dynamic> part)async{
  final saved=await pack;
  if(saved==null||!saved.valid||saved.data['user_id']!=uid||saved.ensembleId!=ensemble)return null;
  final record=saved.byId[part['id']];
  if(record==null||record['song_id']!=part['song_id']||!matchesSource(record,part))return null;
  final file=saved.file(part['id'] as String);
  try{if(await file.length()>0)return file;}catch(_){}
  return null;
 }
 Future<Uint8List> read(SupabaseClient db,Map<String,dynamic> part)async{
  final user=uid,e=ensemble;
  final file=await local(part);
  if(file!=null){try{return await file.readAsBytes();}catch(_){}}
  if(user==null||user!=db.auth.currentUser?.id||ensemble!=e)throw StateError('Session changed.');
  return db.storage.from('scotty-music').download(part['object_path'] as String).timeout(const Duration(seconds:15));
 }
 final lanes=List.generate(3,(_)=>Future<void>.value());
 int lane=0;
 Future<PdfDocumentRef> thumbnail(SupabaseClient db,Map<String,dynamic> part){
  final n=lane++%lanes.length,user=uid,e=ensemble;
  final result=lanes[n].then<PdfDocumentRef>((_)async{
   if(uid!=user||ensemble!=e)throw StateError('Ensemble changed.');
   final file=await local(part);
   if(file!=null)return PdfDocumentRefFile(file.path);
   return PdfDocumentRefData(await get(db,part),sourceName:'thumb-${part['id']}');
  });
  lanes[n]=result.then<void>((_) {},onError:(Object _){});
  return result;
 }
 Future<Uint8List> get(SupabaseClient db,Map<String,dynamic> part){
  final path=part['object_path'] as String;
  final key='${db.auth.currentUser?.id}:${part['id']}:$path';
  final existing=_files.remove(key);
  if(existing!=null){_files[key]=existing;return existing;}
  final future=read(db,part);
  _files[key]=future;
  while(_files.length>3){evict(_files.keys.first);}
  unawaited(future.then<void>((data){
   if(!identical(_files[key],future))return;
   sizes[key]=data.lengthInBytes;
   while(sizes.values.fold<int>(0,(a,b)=>a+b)>48*1024*1024){evict(_files.keys.first);}
  },onError:(Object e){if(identical(_files[key],future))evict(key);}));
  return future;
 }
 void warm(SupabaseClient db,Map<String,dynamic> part){final id=part['id'] as String;
  if(!openings.contains(id))openings.warm(id,bytes:get(db,part));}
}

/// Cloud conductor display; next tune replaces the music within the screen.
class OnlineConductor extends StatefulWidget{
 final SupabaseClient db;
 final String ensemble;
 final List<Map<String,dynamic>> parts;
 final Map<String,dynamic>? initialState;
 final DirectorScoreCache scoreCache;
 final Future<void> Function() end;
 const OnlineConductor({required this.end,super.key,required this.db,required this.ensemble,required this.parts,required this.initialState,required this.scoreCache});
 @override State<OnlineConductor> createState()=>_OnlineConductorState();
}
class _OnlineConductorState extends State<OnlineConductor>{
 late final account=widget.db.auth.currentUser?.id;
 Map<String,dynamic>? row;
 PdfDocumentRef? document;
 String? loadedCommand,loadingCommand,partId,launchPart;
 int documentGeneration=0;
 int page=1;
 bool busy=false,loading=false,immersive=false,turning=false,connected=false;
 int followers=0;
 bool checkingFollowers=false;
 String error='';
 Timer? timer;
 RealtimeChannel? channel;
 bool get allowed=>mounted&&account!=null&&widget.db.auth.currentUser?.id==account;
 @override void initState(){super.initState();final initial=widget.initialState;if(initial!=null){row=initial;page=(initial['shared_page'] as num?)?.toInt()??1;connected=true;unawaited(display(initial));}channel=widget.db.channel('scotty-conductor-${widget.ensemble}').onPostgresChanges(schema:'public',table:'performance_state',event:PostgresChangeEvent.all,filter:PostgresChangeFilter(type:PostgresChangeFilterType.eq,column:'ensemble_id',value:widget.ensemble),callback:(event){final next=event.newRecord;if(allowed&&!busy&&!turning&&next['sync_version'] is num)applyRow(next);else if(next.isEmpty)unawaited(refresh());}).subscribe();timer=Timer.periodic(const Duration(seconds:2),(_){unawaited(refresh());unawaited(refreshFollowers());});unawaited(refresh());unawaited(refreshFollowers());}
 Future<void> refreshFollowers() async{
  if(!allowed||checkingFollowers)return;
  checkingFollowers=true;
  try{
   final members=await widget.db.from('player_readiness').select('following,last_seen').eq('ensemble_id',widget.ensemble).timeout(const Duration(seconds:4));
   final count=members.where((m)=>recentlyFollowing(m,DateTime.now())).length;if(allowed&&count!=followers)setState(()=>followers=count);
  }catch(_){}finally{checkingFollowers=false;}
 }
 void warmNext(Map<String,dynamic> next){
  final queued=(next['upcoming'] as List?)?.firstOrNull;
  if(queued is! Map)return;
  final part=directorScorePart(widget.parts.where((p)=>p['song_id']==queued['song_id']).toList(),shared:queued['shared']==true);
  if(part!=null)widget.scoreCache.warm(widget.db,part);
 }
 Future<void> display(Map<String,dynamic> next) async{
  if(!allowed)return;
  final command=next['command_id'] as String?;
  if(command==loadedCommand||command==loadingCommand)return;
  final token=++documentGeneration;
  loadingCommand=command;
  final ps=widget.parts.where((p)=>p['song_id']==next['song_id']).toList();
  final part=directorScorePart(ps,shared:next['shared_page']!=null);
  setState((){document=null;loadedCommand=null;partId=part?['id'] as String?;});
  try{
   final data=part==null?null:await widget.scoreCache.get(widget.db,part);
   if(!allowed||token!=documentGeneration||row?['command_id']!=command)return;
   setState((){document=data==null?null:PdfDocumentRefData(data,sourceName:'conductor-${part!['id']}');loadedCommand=command;});
  }catch(_){if(allowed&&token==documentGeneration)setState(()=>error='Score could not load. Retrying automatically.');}
  finally{if(token==documentGeneration)loadingCommand=null;}
 }
 void applyRow(Map<String,dynamic> next){
  if(!allowed||stateRevision(next)<stateRevision(row))return;
  if(connected&&error.isEmpty&&row!=null&&stateRevision(next)==stateRevision(row)&&loadedCommand==next['command_id'])return;
  final changed=next['command_id']!=row?['command_id'];
  setState((){row=next;page=(next['shared_page'] as num?)?.toInt()??(changed?1:page);error='';connected=true;});
  unawaited(display(next));warmNext(next);
 }
 Future<void> refresh() async{
  if(!allowed||busy||turning||loading)return;
  loading=true;
  try{
   final next=await widget.db.from('performance_state').select(performanceFields).eq('ensemble_id',widget.ensemble).maybeSingle().timeout(const Duration(seconds:5));
   if(!allowed||busy||turning)return;
   if(next!=null)applyRow(next);
   else setState((){row=null;document=null;connected=true;});
  }catch(e){if(mounted)setState((){connected=false;error='Connection interrupted. Retrying automatically.';});}finally{loading=false;}
 }
 Future<void> turn(int target) async{
  if(!allowed||busy||row?['active']!=true)return;
  if(row?['shared_page']==null){setState(()=>page=target);return;}
  setState(()=>page=target);
  if(turning)return;
  turning=true;
  try{
   // Absolute page numbers, one conditional write at a time. Further taps
   // update the display immediately and coalesce to the newest desired page.
   final command=row!['command_id'];
   while(allowed&&row?['command_id']==command&&page!=row?['shared_page']){
    final desired=page,confirmed=row!['shared_page'];
    widget.scoreCache.preview(row!,page:desired);
    final result=await widget.db.from('performance_state').update({'shared_page':desired}).eq('ensemble_id',widget.ensemble).eq('command_id',command).eq('active',true).eq('shared_page',confirmed).select().maybeSingle().timeout(const Duration(seconds:5));
    if(result==null)throw StateError('Performance changed. Refresh the score.');
    if(!allowed)return;
    if(result['shared_page']!=desired)throw StateError('Page turn not confirmed.');
    setState(()=>row=result);
   }
  }catch(e){if(mounted){setState(()=>page=(row?['shared_page'] as num?)?.toInt()??1);await showActionError(context,e);}turning=false;unawaited(refresh());}
  finally{turning=false;}
 }
 Future<void> editOrder({bool skip=false}) async{
  if(!allowed||busy||turning||row?['active']!=true)return;
  setState(()=>busy=true);
  try{
   final version=row!['sync_version'];
   final entries=List<Map<String,dynamic>>.from(row?['upcoming'] as List? ?? []);
   List<Map<String,dynamic>> order;
   if(skip){if(entries.isEmpty)return;order=entries.skip(1).toList();}
   else{
    final items=<String,Map<String,dynamic>>{};
    for(final p in widget.parts){items[p['song_id'] as String]={'id':p['song_id'],'title':p['title']};}
    final result=await Navigator.push<Map<String,dynamic>>(context,MaterialPageRoute(builder:(_)=>SetlistEditor(songs:items.values.toList(),entries:entries,named:false,canShare:(id)=>sharedScore(widget.parts.where((p)=>p['song_id']==id))!=null)));
    if(result==null||!allowed)return;order=List<Map<String,dynamic>>.from(result['entries'] as List);
   }
   final updated=await widget.db.from('performance_state').update({'upcoming':order}).eq('ensemble_id',widget.ensemble).eq('active',true).eq('sync_version',version).select().maybeSingle();
   if(updated==null)throw StateError('The queue changed. Refresh and try again.');
   if(mounted)applyRow(updated);
  }catch(e){if(mounted)await showActionError(context,e);}
  finally{if(mounted){setState((){busy=false;launchPart=null;});unawaited(refresh());}}
 }
 Future<void> pickNext(String id,bool shared,{BuildContext? sheet})async{
  final state=row;
  if(!allowed||busy||turning||state==null||state['active']!=true||state['next_song_id']==id)return;
  setState(()=>busy=true);
  try{
   final order=[{'song_id':id,'shared':shared},...List.from(state['upcoming']??[])];
   final result=await widget.db.from('performance_state').update({'upcoming':order}).eq('ensemble_id',widget.ensemble).eq('active',true).eq('sync_version',state['sync_version']).select().maybeSingle();
   if(result==null)throw StateError('Queue changed. Check the current order and retry.');
   if(!allowed)return;
   applyRow(result);
   if(sheet!=null&&sheet.mounted)Navigator.pop(sheet);
  }catch(e){if(allowed)await showActionError(context,e);}
  finally{if(allowed){setState(()=>busy=false);unawaited(refresh());}}
 }
 Widget catalog({BuildContext? sheet}){
  final songs={for(final p in widget.parts)p['song_id'] as String:p['title'] as String};
  return _CueCatalog(songs:songs,head:row?['next_song_id'],enabled:!busy&&!turning&&row?['active']==true,
   canShare:(id)=>sharedScore(widget.parts.where((p)=>p['song_id']==id))!=null,
   queue:(id,shared)=>pickNext(id,shared,sheet:sheet));
 }
 Future<void> launch() async{
  if(!allowed||busy||turning||row?['active']!=true||row?['next_song_id']==null)return;setState(()=>busy=true);
  try{
   final command=newCommandId();
   final part=directorScorePart(widget.parts.where((p)=>p['song_id']==row!['next_song_id']).toList(),shared:nextIsShared(row!));
   setState(()=>launchPart=part?['id'] as String?);

   final result=await widget.db.rpc('scotty_launch_next',params:{'p_ensemble':widget.ensemble,'p_expected':row!['sync_version'],'p_command':command}).timeout(const Duration(seconds:6));
   final next=result is List?result.first:result;
   if(next is! Map||next['command_id']!=command)throw StateError('Performance changed. Try again.');
   if(allowed&&row!=null)widget.scoreCache.preview(row!);
   applyRow(Map<String,dynamic>.from(next));
  }catch(e){if(mounted)await showActionError(context,e);}
  finally{if(mounted){setState((){busy=false;launchPart=null;});unawaited(refresh());}}
 }
 @override void dispose(){timer?.cancel();final c=channel;if(c!=null)unawaited(widget.db.removeChannel(c));super.dispose();}
 @override Widget build(BuildContext context)=>PerformanceAwake(child:Scaffold(appBar:immersive?null:AppBar(title:Row(children:[if(row?['active']==true)const Padding(padding:EdgeInsets.only(right:8),child:LiveBadge()),Expanded(child:Text(row?['title'] as String? ?? 'Performance',overflow:TextOverflow.ellipsis))]),actions:[IconButton(tooltip:'Full screen',onPressed:()=>setState(()=>immersive=true),icon:const Icon(Icons.fullscreen))]),body:SafeArea(child:Column(children:[
 if(!immersive)Padding(padding:const EdgeInsets.symmetric(horizontal:8),child:Text(connected?'$followers recently following online':'Reconnecting · last music retained',style:Theme.of(context).textTheme.bodySmall)),
 if(!immersive)ListTile(title:Text('Up next: ${row?['next_title']??'—'}'),subtitle:Text(row?['shared_page']!=null?'Synchronized score':'Individual parts'),trailing:FilledButton(onPressed:busy||turning||row?['next_song_id']==null?null:launch,child:const Text('Launch next'))),
 if(!immersive)SizedBox(height:48,child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
 if(MediaQuery.sizeOf(context).width<900)TextButton(onPressed:busy||turning||row?['active']!=true?null:()=>showModalBottomSheet<void>(context:context,useSafeArea:true,isScrollControlled:true,builder:(ctx)=>Padding(padding:EdgeInsets.only(bottom:MediaQuery.viewInsetsOf(ctx).bottom),child:FractionallySizedBox(heightFactor:.78,child:catalog(sheet:ctx)))),child:const Text('Find next tune')),
 TextButton(onPressed:busy||turning||row?['active']!=true?null:()=>editOrder(),child:const Text('Edit queue')),TextButton(onPressed:busy||turning||row?['next_song_id']==null?null:()=>editOrder(skip:true),child:const Text('Skip next')),
 if(row?['active']==true)PerformanceButton(compact:true,enabled:!busy&&!turning,active:true,start:(){},end:()async{
  if(!allowed||busy||turning)return;
  setState(()=>busy=true);
  try{await widget.end();if(mounted)Navigator.pop(context);}catch(e){if(mounted)await showActionError(context,e);}finally{if(mounted)setState(()=>busy=false);}
 }),
 ]))),
 if(error.isNotEmpty)Text(error),
 if(busy||turning)const LinearProgressIndicator(minHeight:2),
 Expanded(child:Row(children:[Expanded(child:Stack(children:[Positioned.fill(child:document==null||row?['active']!=true?OpeningFrame(widget.scoreCache.openings,row?['active']==true?partId:null,page:page,fallback:const Center(child:Text('Waiting for music or score unavailable.'))):SharedScoreViewer(openings:widget.scoreCache.openings,partId:partId,key:ValueKey(loadedCommand),documentRef:document!,page:page,onTurn:turn)),if(launchPart!=null)Positioned.fill(child:OpeningFrame(widget.scoreCache.openings,launchPart)),if(immersive)Positioned(top:4,right:4,child:IconButton.filledTonal(tooltip:'Show controls',onPressed:()=>setState(()=>immersive=false),icon:const Icon(Icons.fullscreen_exit)))])),if(!immersive&&MediaQuery.sizeOf(context).width>=900)SizedBox(width:310,child:catalog())]))
 ]))));
}

class _CueCatalog extends StatefulWidget{
 final Map<String,String> songs;
 final String? head;
 final bool enabled;
 final bool Function(String) canShare;
 final Future<void> Function(String,bool) queue;
 const _CueCatalog({required this.songs,required this.head,required this.enabled,required this.canShare,required this.queue});
 @override State<_CueCatalog> createState()=>_CueCatalogState();
}
class _CueCatalogState extends State<_CueCatalog>{
 String query='';
 bool shared=false,waiting=false;
 @override Widget build(BuildContext context){
  final songs=widget.songs.entries.where((e)=>e.value.toLowerCase().contains(query)).toList();
  return Column(children:[
   TextField(decoration:const InputDecoration(labelText:'Find next tune',prefixIcon:Icon(Icons.search)),onChanged:(s)=>setState(()=>query=s.trim().toLowerCase())),
   SwitchListTile(title:const Text('Synchronized score'),value:shared,onChanged:(v)=>setState(()=>shared=v)),
   Expanded(child:ListView.builder(itemCount:songs.length,itemBuilder:(_,i){
    final item=songs[i],id=item.key,queued=id==widget.head,missing=shared&&!widget.canShare(id);
    return ListTile(key:ValueKey(id),selected:queued,title:Text(item.value),subtitle:Text(queued?'Queued next':missing?'Needs All PDF':'Queue next'),
    onTap:queued||missing||waiting||!widget.enabled?null:()async{
     setState(()=>waiting=true);
     try{await widget.queue(id,shared);}finally{if(mounted)setState(()=>waiting=false);}
    });
   })),
  ]);
 }
}
