import 'performance_display.dart';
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
    if(mounted)setState((){pdf=null;title=null;partLabel=null;currentPartId=null;commandId=null;assignmentKey=null;defaultInstrument=null;overrideInstrument=null;overrideCommand=null;availableParts=[];message=text;online=false;});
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
      final membership=await db.from('memberships').select('instruments')
        .eq('ensemble_id',widget.ensembleId).eq('user_id',accountId!).maybeSingle();
      if(!allowed)return;
      if(membership==null){reset('You no longer have access to this ensemble.');return;}
      final instruments=List<String>.from(membership['instruments'] as List);
      final preference=await db.from('player_preferences').select('default_part').eq('ensemble_id',widget.ensembleId).eq('user_id',accountId!).maybeSingle();
      if(!allowed)return;
      defaultInstrument=preference?['default_part'] as String? ?? instruments.first;
      final key=[...instruments,defaultInstrument!].join('\u001f');
      final changed=assignmentKey!=key;
      if(changed){assignmentKey=key;cache.clear();cacheBytes=0;}
      final state=await db.from('performance_state').select('active,title,category,command_id,song_id')
        .eq('ensemble_id',widget.ensembleId).maybeSingle();
      if(!allowed)return;
      if(!online)setState(()=>online=true);
      if(state==null || state['active']!=true || state['title']==null){
        if(commandId!=state?['command_id'] || title!=null || message.startsWith('Connecting')){
          generation++;
          setState((){commandId=state?['command_id'] as String?;title=null;partLabel=null;currentPartId=null;availableParts=[];pdf=null;
            message=state?['active']==true?'Waiting for the director to select a piece.':'Waiting for the director to start a performance.';});
        }
        return;
      }
      final id=state['command_id'] as String;
      if(id==commandId&&!changed)return;
      if(overrideCommand!=id||changed){overrideInstrument=null;overrideCommand=null;}
      final token=++generation;
      final selected=state['title'] as String;
      final songId=state['song_id'] as String?;
      if(songId==null){setState(()=>message='The director needs to call a song again.');return;}
      setState((){commandId=id;title=selected;partLabel=null;currentPartId=null;availableParts=[];pdf=null;message='Loading your part…';});
      unawaited(loadPart(token,songId,instruments));
    }catch(_){
      if(mounted)setState((){online=false;if(pdf==null)message='Connection interrupted. Scotty will retry automatically.';});
    }finally{
      checking=false;
      if(checkAgain && mounted && foreground){checkAgain=false;unawaited(sync());}
    }
  }
  Future<void> loadPart(int token,String songId,List<String> instruments) async {
    try{
      final rows=await db.from('parts').select('id,title,instrument,object_path')
        .eq('ensemble_id',widget.ensembleId).eq('song_id',songId).order('id');
      if(!allowed || token!=generation)return;
      // The server enforces section access; do not restrict the authorized rows to the director's exact chair assignments.
      final exact=[...rows.where((p)=>p['instrument']!='All'&&p['instrument']!='Score')];
      exact.sort((a,b){final ai=instruments.indexOf(a['instrument'] as String),bi=instruments.indexOf(b['instrument'] as String);if(ai>=0||bi>=0){if(ai<0)return 1;if(bi<0)return -1;return ai.compareTo(bi);}return (a['instrument'] as String).compareTo(b['instrument'] as String);});
      final shared=rows.where((p)=>p['instrument']=='All').toList();
      final options=[...exact,...shared];
      if(options.isEmpty){setState(()=>message='No matching part for ${instruments.join(', ')}.');return;}
      final labels=options.map((p)=>p['instrument']).toSet();
      if(labels.length!=options.length){setState(()=>message='Duplicate matching parts. Ask your director to review the assignments.');return;}
      setState(()=>availableParts=List<Map<String,dynamic>>.from(options));
      final preferred=overrideCommand==commandId?overrideInstrument:defaultInstrument;
      final part=options.firstWhere((p)=>p['instrument']==preferred,orElse:()=>options.first);
      await displayPart(token,part);
    }catch(_){if(allowed && token==generation)setState(()=>message='Could not find your part. Tap Retry.');}
  }
  Future<void> displayPart(int token,Map<String,dynamic> part) async {
    try{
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
  void choosePart(String? id){
    if(id==null||!allowed)return;
    final part=availableParts.firstWhere((p)=>p['id']==id);
    overrideInstrument=part['instrument'] as String;overrideCommand=commandId;
    final token=++generation;
    setState((){pdf=null;currentPartId=id;partLabel=overrideInstrument;message='Loading your part…';});
    unawaited(displayPart(token,part));
  }
  void retry(){if(!allowed)return;generation++;setState((){commandId=null;message='Connecting to director…';});unawaited(sync());}
  @override
  Widget build(BuildContext context)=>PerformanceAwake(child:Scaffold(
    appBar:AppBar(title:Text(title??widget.ensembleName),actions:[
      IconButton(onPressed:retry,tooltip:'Retry connection or part',icon:const Icon(Icons.refresh)),
    ]),
    body:SafeArea(child:Column(children:[
      Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:5),child:Row(children:[
        Icon(online?Icons.sensors:Icons.sensors_off,color:online?Colors.greenAccent:Colors.orange,size:18),
        const SizedBox(width:8),
        Expanded(child:Text(online?'Following director'+(partLabel==null?'':' · '+partLabel!):'Connection interrupted · music may be out of date',style:Theme.of(context).textTheme.bodySmall)),
      ])),
      if(defaultInstrument!=null) Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Align(alignment:Alignment.centerLeft,child:Text('Default: $defaultInstrument'+(partLabel!=null&&partLabel!=defaultInstrument?' · Temporary / alternate part':''),style:Theme.of(context).textTheme.bodySmall))),
      if(availableParts.length>1) Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:DropdownButton<String>(isExpanded:true,value:availableParts.any((p)=>p['id']==currentPartId)?currentPartId:null,hint:const Text('Switch part for this song'),items:availableParts.map((p)=>DropdownMenuItem<String>(value:p['id'] as String,child:Text((p['instrument'] as String)+(p['instrument']==defaultInstrument?' (default)':'')))).toList(),onChanged:choosePart)),
      Expanded(child:pdf==null?Center(child:Padding(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Icon(Icons.music_note,size:48),
        const SizedBox(height:16),
        if(title!=null)Text(title!,style:Theme.of(context).textTheme.headlineMedium,textAlign:TextAlign.center),
        const SizedBox(height:12),
        Text(message,textAlign:TextAlign.center),
        const SizedBox(height:16),
        OutlinedButton(onPressed:retry,child:const Text('Retry')),
      ]))):PdfViewer.data(pdf!,key:ValueKey('$commandId-$currentPartId'),sourceName:currentPartId!,params:musicViewerParams)),
    ])),
  ));
}
