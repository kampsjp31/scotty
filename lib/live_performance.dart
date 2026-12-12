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
  RealtimeChannel? channel;
  StreamSubscription<AuthState>? authSubscription;
  bool checking=false, checkAgain=false, foreground=true, online=false;
  int generation=0;
  String? commandId, title, partLabel, currentPartId;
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
        callback:(_){if(foreground)unawaited(sync());})
      .subscribe();
    timer=Timer.periodic(const Duration(seconds:4),(_){if(foreground)unawaited(sync());});
    unawaited(sync());
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    foreground=state==AppLifecycleState.resumed;
    if(foreground)unawaited(sync());
  }
  void reset(String text){
    generation++;
    cache.clear();cacheBytes=0;
    if(mounted)setState((){pdf=null;title=null;partLabel=null;currentPartId=null;commandId=null;message=text;online=false;});
  }
  @override
  void dispose(){
    generation++;timer?.cancel();authSubscription?.cancel();
    final c=channel;if(c!=null)unawaited(db.removeChannel(c));
    WidgetsBinding.instance.removeObserver(this);
    cache.clear();super.dispose();
  }
  Future<void> sync() async {
    if(!allowed){if(mounted)reset('Sign in again to follow a performance.');return;}
    if(checking){checkAgain=true;return;}
    checking=true;
    try{
      final membership=await db.from('memberships').select('instrument')
        .eq('ensemble_id',widget.ensembleId).eq('user_id',accountId!).maybeSingle();
      if(!allowed)return;
      if(membership==null){reset('You no longer have access to this ensemble.');return;}
      final state=await db.from('performance_state').select('active,title,category,command_id,song_id')
        .eq('ensemble_id',widget.ensembleId).maybeSingle();
      if(!allowed)return;
      if(!online)setState(()=>online=true);
      if(state==null || state['active']!=true || state['title']==null){
        if(commandId!=state?['command_id'] || title!=null || message.startsWith('Connecting')){
          generation++;
          setState((){commandId=state?['command_id'] as String?;title=null;partLabel=null;currentPartId=null;pdf=null;
            message=state?['active']==true?'Waiting for the director to select a piece.':'Waiting for the director to start a performance.';});
        }
        return;
      }
      final id=state['command_id'] as String;
      if(id==commandId)return;
      final token=++generation;
      final selected=state['title'] as String;
      final songId=state['song_id'] as String?;
      if(songId==null){setState(()=>message='The director needs to call a song again.');return;}
      setState((){commandId=id;title=selected;partLabel=null;currentPartId=null;pdf=null;message='Loading your part…';});
      unawaited(loadPart(token,songId,membership['instrument'] as String));
    }catch(_){
      if(mounted)setState((){online=false;if(pdf==null)message='Connection interrupted. Scotty will retry automatically.';});
    }finally{
      checking=false;
      if(checkAgain && mounted && foreground){checkAgain=false;unawaited(sync());}
    }
  }
  Future<void> loadPart(int token,String songId,String instrument) async {
    try{
      final rows=await db.from('parts').select('id,title,instrument,object_path')
        .eq('ensemble_id',widget.ensembleId).eq('song_id',songId).order('id');
      if(!allowed || token!=generation)return;
      final exact=rows.where((p)=>p['instrument']==instrument).toList();
      final shared=rows.where((p)=>p['instrument']=='All').toList();
      final options=exact.isNotEmpty?exact:shared;
      if(options.isEmpty){setState(()=>message='No part assigned to $instrument for this piece.');return;}
      if(options.length>1){setState(()=>message='Multiple matching parts. Ask your director to resolve the duplicate assignments.');return;}
      final part=options.first;
      final id=part['id'] as String;
      var bytes=cache.remove(id);
      if(bytes!=null){cacheBytes-=bytes.lengthInBytes;}
      bytes??=await db.storage.from('scotty-music').download(part['object_path'] as String);
      if(!allowed || token!=generation)return;
      if(bytes.lengthInBytes<=maxCacheBytes){
        while(cacheBytes+bytes.lengthInBytes>maxCacheBytes && cache.isNotEmpty){
          cacheBytes-=cache.remove(cache.keys.first)!.lengthInBytes;
        }
        cache[id]=bytes;cacheBytes+=bytes.lengthInBytes;
      }
      setState((){pdf=bytes;currentPartId=id;partLabel=part['instrument'] as String;message='';});
    }catch(_){if(allowed && token==generation)setState(()=>message='Could not load this part. Tap Retry or wait for the next selection.');}
  }
  void retry(){if(!allowed)return;generation++;setState((){commandId=null;message='Connecting to director…';});unawaited(sync());}
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:Text(title??widget.ensembleName),actions:[
      IconButton(onPressed:retry,tooltip:'Retry connection or part',icon:const Icon(Icons.refresh)),
    ]),
    body:SafeArea(child:Column(children:[
      Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:5),child:Row(children:[
        Icon(online?Icons.sensors:Icons.sensors_off,color:online?Colors.greenAccent:Colors.orange,size:18),
        const SizedBox(width:8),
        Expanded(child:Text(online?'Following director'+(partLabel==null?'':' · '+partLabel!):'Connection interrupted · music may be out of date',style:Theme.of(context).textTheme.bodySmall)),
      ])),
      Expanded(child:pdf==null?Center(child:Padding(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Icon(Icons.music_note,size:48),
        const SizedBox(height:16),
        if(title!=null)Text(title!,style:Theme.of(context).textTheme.headlineMedium,textAlign:TextAlign.center),
        const SizedBox(height:12),
        Text(message,textAlign:TextAlign.center),
        const SizedBox(height:16),
        OutlinedButton(onPressed:retry,child:const Text('Retry')),
      ]))):PdfViewer.data(pdf!,key:ValueKey(commandId),sourceName:currentPartId!)),
    ])),
  );
}
