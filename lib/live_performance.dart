import 'fast_cues.dart';
import 'hybrid.dart';
import 'offline.dart';
import 'performance_display.dart';
import 'performance_status.dart';
import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// A foreground, explicitly joined, single-ensemble performance session.
class LivePerformance extends StatefulWidget {
  final String ensembleId, ensembleName;
  const LivePerformance({super.key,required this.ensembleId,required this.ensembleName});
  @override
  State<LivePerformance> createState()=>_LivePerformanceState();
}
class _LivePerformanceState extends State<LivePerformance> with WidgetsBindingObserver {
  final db=Supabase.instance.client;
  late final String? accountId;
  Timer? timer;
  FastCues? cues;
  HybridState? confirmed;
  final openings=OpeningPages();
  String? warmKey,warmId;
  final requests=<String,Future<Uint8List>>{};
  final partsBySong=<String,Future<List<Map<String,dynamic>>>>{};
  void invalidate(){
    openings.clear();requests.clear();partsBySong.clear();warmKey=null;warmId=null;
    cues?.clear();confirmed=null;
  }
  bool get recent=>allowed&&foreground&&!manual&&lastAuthorization!=null&&DateTime.now().difference(lastAuthorization!).inSeconds<20;
  void observe(Map<String,dynamic> row){
   if(row['command_id']==null||row['sync_version']==null)return;
   final state=HybridState.fromCloud(widget.ensembleId,row);
   if(!state.newerThan(confirmed))return;
   cues?.clear();confirmed=state;
   final song=state.next;
   final shared=nextIsShared(row);
   final key=state.active&&song!=null?'$song-$shared':null;
   partsBySong.removeWhere((id,_)=>id!=song&&id!=state.song);
   if(warmKey==key)return;
   warmKey=key;warmId=null;
   if(key!=null&&song!=null)unawaited(prepareNext(song,shared,key));
  }
  Future<List<Map<String,dynamic>>> rowsFor(String songId){
   return partsBySong.putIfAbsent(songId,()async{
    try{return List<Map<String,dynamic>>.from(await db.from('parts').select('id,title,instrument,object_path')
      .eq('ensemble_id',widget.ensembleId).eq('song_id',songId).order('id').timeout(const Duration(seconds:5)));}
    catch(_){partsBySong.remove(songId);if(pack?.valid!=true)rethrow;return pack!.bySong[songId]??[];}
   });
  }
  Future<Uint8List> readPart(Map<String,dynamic> part)async{
   final id=part['id'] as String;
   final hit=cache[id];if(hit!=null)return hit;
   final bytes=await requests.putIfAbsent(id,()async{
    final saved=pack;
    if(saved!=null&&saved.valid&&saved.byId.containsKey(id)){
     try{return await saved.file(id).readAsBytes();}catch(_){}
    }
    return db.storage.from('scotty-music').download(part['object_path'] as String).timeout(const Duration(seconds:15));
   }).whenComplete(()=>requests.remove(id));
   return bytes;
  }
  void remember(String id,Uint8List bytes){
   cacheBytes-=cache.remove(id)?.lengthInBytes??0;
   if(bytes.lengthInBytes>maxCacheBytes)return;
   while(cacheBytes+bytes.lengthInBytes>maxCacheBytes&&cache.isNotEmpty){
    cacheBytes-=cache.remove(cache.keys.first)!.lengthInBytes;
   }
   cache[id]=bytes;cacheBytes+=bytes.lengthInBytes;
  }
  Future<void> prepareNext(String song,bool shared,String key)async{
   final assignment=assignmentKey;
   bool valid()=>allowed&&warmKey==key&&assignmentKey==assignment&&!manual;
   try{
    final rows=await rowsFor(song);
    if(!valid())return;
    final options=ordered(rows,authorizedInstruments);
    final part=shared?sharedScore(rows):options.where((p)=>p['instrument']==defaultInstrument).firstOrNull??options.firstOrNull;
    if(part==null||(!shared&&options.map((p)=>p['instrument']).toSet().length!=options.length))return;
    final id=part['id'] as String;
    final data=await readPart(part);
    if(!valid())return;
    remember(id,data);warmId=id;
    openings.warm(id,bytes:Future.value(data));
   }catch(_){if(valid())warmKey=null;}
  }
  RealtimeChannel? channel,fastPages;
  StreamSubscription<AuthState>? authSubscription;
  bool checking=false, checkAgain=false, foreground=true, online=false, manual=false, immersive=true;
  String? readerScope;
  OfflinePack? pack;
  String? nextTitle,performanceName,manualSong;
  DateTime? lastPresence,lastAuthorization;
  List<String> authorizedInstruments=[];
  bool loadingPart=false;
  PdfDocumentRef? documentRef;
  Future<void> loadPack() async{try{final packs=await readOfflinePacks(signedInUser:accountId);if(!allowed)return;pack=packs.where((p)=>p.ensembleId==widget.ensembleId&&!p.director).firstOrNull;}catch(_){}}
  Future<void> presenceTail=Future<void>.value();
  Future<void> presence(bool following){
   presenceTail=presenceTail.then((_)async{
    if(accountId==null||db.auth.currentUser?.id!=accountId||(following&&(!mounted||!foreground||manual)))return;
    try{await db.from('player_readiness').upsert({'ensemble_id':widget.ensembleId,'user_id':accountId,'following':following},onConflict:'ensemble_id,user_id').timeout(const Duration(seconds:3));}catch(_){}
   });return presenceTail;
  }
  int generation=0;
  int? sharedPage;
  int pageRevision=0;
  String? commandId, title, partLabel, currentPartId, defaultInstrument, assignmentKey, overrideInstrument, overrideCommand;
  List<Map<String,dynamic>> availableParts=[];
  String message='Connecting to director…';
  Uint8List? pdf;
  final Map<String,Uint8List> cache={};
  int cacheBytes=0;
  static const maxCacheBytes=48*1024*1024;
  bool get allowed=>mounted && accountId!=null && db.auth.currentUser?.id==accountId;
  @override
  void initState(){
    super.initState();
    accountId=db.auth.currentUser?.id;
    WidgetsBinding.instance.addObserver(this);
    authSubscription=db.auth.onAuthStateChange.listen((event){
      if(!mounted)return;
      if(!allowed)reset('Sign in again to follow a performance.');
    },onError:(Object e){if(mounted)setState(()=>online=false);});
    channel=db.channel('scotty-live-'+widget.ensembleId+'-'+DateTime.now().microsecondsSinceEpoch.toString())
      .onPostgresChanges(schema:'public',table:'performance_state',event:PostgresChangeEvent.all,
        filter:PostgresChangeFilter(type:PostgresChangeFilterType.eq,column:'ensemble_id',value:widget.ensembleId),
        callback:(event){if(foreground){
          final row=event.newRecord;
          if(recent&&row['sync_version'] is int&&stateRevision(row)<= (confirmed?.version??-1))return;
          if(!applyPage(row)){
           if(recent&&row['command_id'] is String&&row['sync_version'] is int){applyState(row,false);}
           else{unawaited(sync());}
          }
        }})
      .subscribe((status,error){if(status==RealtimeSubscribeStatus.subscribed&&foreground)unawaited(sync());});
    cues=FastCues(db,widget.ensembleId,current:()=>recent?confirmed:null,changed:(){if(mounted)setState((){});});
    fastPages=pageBroadcast(db,widget.ensembleId,(row){if(foreground)applyPage(row);});
    timer=Timer.periodic(const Duration(seconds:3),(_){if(foreground)unawaited(sync());});
    unawaited(loadPack());unawaited(sync());
  }
  bool applyPage(Map<String,dynamic> row){
    if(!allowed||manual||sharedPage==null||lastAuthorization==null||DateTime.now().difference(lastAuthorization!).inSeconds>=20)return false;
    if(!newerSharedPage(row,ensemble:widget.ensembleId,command:commandId,revision:pageRevision))return false;
    if(row.containsKey('upcoming')){observe(row);}else{
     cues?.clear();confirmed=HybridState.fromCloud(widget.ensembleId,row);
    }
    setState((){sharedPage=row['shared_page'] as int;pageRevision=row['sync_version'] as int;online=true;nextTitle=row['next_title'] as String?;performanceName=row['performance_name'] as String?;});
    return true;
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    foreground=state==AppLifecycleState.resumed;if(!foreground)cues?.clear();
    if(foreground){lastPresence=null;lastAuthorization=null;unawaited(sync());}else{unawaited(presence(false));}
  }
  void reset(String text){
    generation++;loadingPart=false;lastAuthorization=null;
    invalidate();cache.clear();cacheBytes=0;
    if(mounted)setState((){pdf=null;documentRef=null;title=null;partLabel=null;currentPartId=null;commandId=null;sharedPage=null;pageRevision=0;assignmentKey=null;defaultInstrument=null;overrideInstrument=null;overrideCommand=null;availableParts=[];message=text;online=false;});
  }
  @override
  void dispose(){
    generation++;invalidate();cues?.dispose();timer?.cancel();authSubscription?.cancel();
    final c=channel;if(c!=null)unawaited(db.removeChannel(c));final fast=fastPages;if(fast!=null)unawaited(db.removeChannel(fast));
    WidgetsBinding.instance.removeObserver(this);
    unawaited(presence(false));cache.clear();super.dispose();
  }
  Future<void> sync() async {
    if(!foreground)return;
    if(!allowed){if(mounted)reset('Sign in again to follow a performance.');return;}
    if(checking){checkAgain=true;return;}
    checking=true;
    try{
      bool changed=false;
      if(lastAuthorization==null||DateTime.now().difference(lastAuthorization!).inSeconds>=20){
       final membership=await db.from('memberships').select('instruments')
        .eq('ensemble_id',widget.ensembleId).eq('user_id',accountId!).maybeSingle().timeout(const Duration(seconds:4));
       if(!allowed)return;
       if(membership==null){reset('You no longer have access to this ensemble.');return;}
       authorizedInstruments=List<String>.from(membership['instruments'] as List);
       final preference=await db.from('player_preferences').select('default_part').eq('ensemble_id',widget.ensembleId).eq('user_id',accountId!).maybeSingle().timeout(const Duration(seconds:4));
       if(!allowed)return;
       defaultInstrument=preference?['default_part'] as String? ?? authorizedInstruments.firstOrNull;
       final key=[...authorizedInstruments,defaultInstrument??''].join('\u001f');
       changed=assignmentKey!=key;
       if(changed){invalidate();assignmentKey=key;cache.clear();cacheBytes=0;}
       lastAuthorization=DateTime.now();
      }
      final state=await db.from('performance_state').select(performanceFields)
        .eq('ensemble_id',widget.ensembleId).maybeSingle().timeout(const Duration(seconds:4));
      if(!allowed)return;
      if(foreground)applyState(state,changed);
    }catch(_){
      if(mounted)setState((){online=false;if(pdf==null)message='Connection interrupted. Scotty will retry automatically.';});
    }finally{
      checking=false;
      if(checkAgain && mounted && foreground){checkAgain=false;unawaited(sync());}
    }
  }
  void applyState(Map<String,dynamic>? state,bool changed){
      if(state!=null&&stateRevision(state)<(confirmed?.version??0))return;
      final instruments=authorizedInstruments;
      if(!manual&&state!=null)observe(state);
      if(state==null)invalidate();
      if(!online||nextTitle!=state?['next_title']||performanceName!=state?['performance_name'])setState((){online=true;nextTitle=state?['next_title'] as String?;performanceName=state?['performance_name'] as String?;});
      if(foreground&&(lastPresence==null||DateTime.now().difference(lastPresence!).inSeconds>=12)){lastPresence=DateTime.now();unawaited(presence(!manual));}
      if(manual)return;
      if(state==null || state['active']!=true || state['title']==null){
        if(commandId!=state?['command_id'] || title!=null || message.startsWith('Connecting')){
          generation++;
          setState((){commandId=state?['command_id'] as String?;sharedPage=null;pageRevision=0;title=null;partLabel=null;currentPartId=null;availableParts=[];pdf=null;documentRef=null;
            message=state?['active']==true?'Waiting for the director to select a piece.':'Waiting for the director to start a performance.';});
        }
        return;
      }
      final id=state['command_id'] as String;
      final page=(state['shared_page'] as num?)?.toInt();
      final revision=(state['sync_version'] as num?)?.toInt()??0;
      if(id==commandId&&!changed&&(page==null)==(sharedPage==null)&&!(!loadingPart&&message.startsWith('Could not'))){
       if(revision>=pageRevision){pageRevision=revision;if(page!=sharedPage)setState(()=>sharedPage=page);}
       return;
      }
      if(overrideCommand!=id||changed){overrideInstrument=null;overrideCommand=null;}
      final token=++generation;
      final selected=state['title'] as String;
      final songId=state['song_id'] as String?;
      if(songId==null){setState(()=>message='The director needs to call a song again.');return;}
      setState((){if(page!=null||sharedPage!=null){pdf=null;documentRef=null;currentPartId=null;title=null;}commandId=id;sharedPage=page;pageRevision=revision;availableParts=[];message='Loading '+selected+'…';});
      loadingPart=true;
      unawaited(loadPart(token,songId,instruments,selected,synchronized:page!=null).whenComplete((){if(token==generation)loadingPart=false;}));
  }
  List<Map<String,dynamic>> ordered(List<Map<String,dynamic>> rows,List<String> instruments){
      // The server enforces section access; do not restrict the authorized rows to the director's exact chair assignments.
      final exact=[...rows.where((p)=>p['instrument']!='All'&&p['instrument']!='Score')];
      exact.sort((a,b){final ai=instruments.indexOf(a['instrument'] as String),bi=instruments.indexOf(b['instrument'] as String);if(ai>=0||bi>=0){if(ai<0)return 1;if(bi<0)return -1;return ai.compareTo(bi);}return (a['instrument'] as String).compareTo(b['instrument'] as String);});
      final shared=rows.where((p)=>p['instrument']=='All').toList();
      return [...exact,...shared];
  }
  Future<void> loadPart(int token,String songId,List<String> instruments,String selected,{bool synchronized=false}) async {
    try{
      final rows=await rowsFor(songId);
      if(!allowed || token!=generation)return;
      if(synchronized){
       final score=sharedScore(rows);
       if(score==null){setState(()=>message='Shared score not available. Ask your director to upload an All PDF and refresh your music.');return;}
       await displayPart(token,score,selectedTitle:selected);
       return;
      }
      final options=ordered(rows,instruments);
      if(options.isEmpty){setState(()=>message='No matching part for ${instruments.join(', ')}.');return;}
      final labels=options.map((p)=>p['instrument']).toSet();
      if(labels.length!=options.length){setState(()=>message='Duplicate matching parts. Ask your director to review the assignments.');return;}
      setState(()=>availableParts=List<Map<String,dynamic>>.from(options));
      final preferred=overrideCommand==commandId?overrideInstrument:defaultInstrument;
      final part=options.firstWhere((p)=>p['instrument']==preferred,orElse:()=>options.first);
      await displayPart(token,part,selectedTitle:selected);
    }catch(_){if(allowed && token==generation)setState(()=>message='Could not find your part. Tap Retry.');}
  }
  Future<void> displayPart(int token,Map<String,dynamic> part,{String? selectedTitle}) async {
    try{
      final id=part['id'] as String;
      final bytes=await readPart(part);
      if(!allowed||token!=generation)return;
      remember(id,bytes);
      final ready=bytes;
      setState((){readerScope="$accountId/${widget.ensembleId}/$id/${part['source_tag']??(part['object_path']==null?'legacy':sourceTag(part))}";pdf=ready;documentRef=PdfDocumentRefData(ready,sourceName:'part-$id');title=selectedTitle??part['title'] as String? ?? title;currentPartId=id;partLabel=part['instrument'] as String;message='';});
    }catch(_){if(allowed && token==generation)setState(()=>message='Could not load this part. Tap Retry or wait for the next selection.');}
  }
  void choosePart(String? id){
    if(id==null||!allowed||(!manual&&sharedPage!=null))return;
    final part=availableParts.firstWhere((p)=>p['id']==id);
    overrideInstrument=part['instrument'] as String;overrideCommand=commandId;
    final token=++generation;
    setState(()=>message='Loading your part…');
    unawaited(displayPart(token,part));
  }
  void retry(){if(!allowed)return;invalidate();generation++;loadingPart=false;setState((){commandId=null;message='Connecting to director…';});unawaited(sync());}
  Future<void> manualSelect() async{
    await loadPack();if(!allowed)return;
    if(pack?.valid!=true){setState(()=>message='No downloaded pack. Prepare music while online.');return;}
    final seen=<String>{};final choices=pack!.parts.where((p)=>seen.add(p['song_id'] as String)).toList()..sort((a,b)=>(a['title'] as String).compareTo(b['title'] as String));
    final picked=await showModalBottomSheet<Map<String,dynamic>>(context:context,isScrollControlled:true,builder:(ctx)=>SafeArea(child:SizedBox(height:MediaQuery.of(ctx).size.height*.75,child:ListView(children:[const ListTile(title:Text('Choose downloaded song · manual mode')),for(final p in choices)ListTile(title:Text(p['title'] as String),subtitle:Text(p['category'] as String),onTap:()=>Navigator.pop(ctx,p))]))));
    if(picked==null||!allowed)return;
    final opts=pack!.parts.where((p)=>p['song_id']==picked['song_id']&&p['instrument']!='Score').toList();
    if(opts.isEmpty)return;
    final selected=opts.firstWhere((p)=>p['instrument']==(defaultInstrument??pack!.defaultPart),orElse:()=>opts.first);
    final token=++generation;
    invalidate();setState((){manual=true;sharedPage=null;pageRevision=0;manualSong=picked['song_id'] as String;availableParts=opts;});
    unawaited(presence(false));await displayPart(token,selected);
  }
  void resumeFollowing(){generation++;setState((){manual=false;manualSong=null;commandId=null;});unawaited(sync());}
  @override
  Widget build(BuildContext context)=>PerformanceAwake(child:Scaffold(
    appBar:immersive&&pdf!=null?null:AppBar(toolbarHeight:42,title:Text(title??widget.ensembleName,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:16)),actions:[
      Tooltip(message:online?'Connected to internet performance':'Reconnecting · last music retained',child:Icon(online?Icons.cloud_done:Icons.cloud_off,size:18,color:online?Colors.green:Colors.orange)),
      PopupMenuButton<String>(onSelected:(v){if(v=='manual')unawaited(manualSelect());else if(v=='follow')resumeFollowing();else if(v=='full')setState(()=>immersive=true);else retry();},itemBuilder:(_)=>[
       const PopupMenuItem(value:'manual',child:Text('Choose music manually')),
       if(manual)const PopupMenuItem(value:'follow',child:Text('Resume following director')),
       const PopupMenuItem(value:'full',child:Text('Full screen')),
       const PopupMenuItem(value:'retry',child:Text('Retry connection')),
      ]),
    ]),
    body:SafeArea(child:Column(children:[
      if(!immersive||pdf==null)Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:2),child:Row(children:[
        Expanded(child:Text(manual?'Manual selection':online?(sharedPage!=null?'Following director’s page':nextTitle==null?'Following director':'Up next: $nextTitle'):'Reconnecting · last music retained',maxLines:1,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.bodySmall)),
        if(availableParts.isNotEmpty)PopupMenuButton<String>(tooltip:'Switch part',child:Padding(padding:const EdgeInsets.all(5),child:Text((partLabel??'Part')+' ▾',style:Theme.of(context).textTheme.bodySmall)),onSelected:choosePart,itemBuilder:(_)=>availableParts.map((p)=>PopupMenuItem(value:p['id'] as String,child:Text((p['instrument'] as String)+(p['instrument']==defaultInstrument?' (default)':'')))).toList()),
      ])),
      if(!immersive&&message.isNotEmpty&&pdf!=null)Text(message,maxLines:1,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.bodySmall),
      Expanded(child:LayoutBuilder(builder:(context,box)=>Stack(children:[
       Positioned.fill(child:pdf==null?Center(child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[Text(message.isEmpty?'Waiting for a piece':message,textAlign:TextAlign.center),TextButton(onPressed:manualSelect,child:const Text('Choose downloaded music')),TextButton(onPressed:retry,child:const Text('Retry'))]))):!manual&&sharedPage!=null?SharedScoreViewer(scope:readerScope,heading:title??widget.ensembleName,menu:()=>setState(()=>immersive=!immersive),key:ValueKey('$commandId-$currentPartId'),openings:openings,partId:currentPartId,documentRef:documentRef!,page:cues?.page??sharedPage!):MusicReader(scope:readerScope,heading:title??widget.ensembleName,menu:()=>setState(()=>immersive=!immersive),key:ValueKey('${manualSong??commandId}-$currentPartId'),openings:openings,partId:currentPartId,documentRef:documentRef!)),
       if(!manual&&allowed&&cues?.song!=null&&cues?.song==confirmed?.next)Positioned.fill(child:OpeningFrame(openings,warmId)),
       if(immersive&&(manual?'Manual selection':!online?'Reconnecting · last music retained':'').isNotEmpty)Positioned(left:0,bottom:0,child:IgnorePointer(child:Material(child:Text(manual?'Manual selection':!online?'Reconnecting · last music retained':'')))),
      ]))),
    ])),
  ));
}
