import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const performanceFields='ensemble_id,active,title,category,command_id,song_id,performance_name,next_song_id,next_title,shared_page,sync_version,upcoming';

int stateRevision(Map<String,dynamic>? row)=>(row?['sync_version'] as num?)?.toInt()??0;
bool isNewerPerformance(Map<String,dynamic> incoming, Map<String,dynamic>? current)=>
 current==null||stateRevision(incoming)>stateRevision(current);
/// Only accept a page update for the currently displayed, synchronized command.
bool newerSharedPage(Map<String,dynamic> row,{required String ensemble,required String? command,required int revision}){
 final page=row['shared_page'],version=row['sync_version'];
 return row['ensemble_id']==ensemble&&row['active']==true&&command!=null&&row['command_id']==command&&page is int&&page>=1&&page<=65535&&version is int&&version>revision;
}
RealtimeChannel pageBroadcast(SupabaseClient db,String ensemble,void Function(Map<String,dynamic>) onPage)=>
 db.channel('scotty-page:$ensemble',opts:const RealtimeChannelConfig(private:true))
  .onBroadcast(event:'page',callback:(payload){final data=payload['payload'];onPage(Map<String,dynamic>.from(data is Map?data:payload));}).subscribe();

bool recentlyFollowing(dynamic row,DateTime now){
 if(row is! Map||row['following']!=true)return false;
 final seen=DateTime.tryParse(row['last_seen']?.toString()??'');
 if(seen==null)return false;
 final age=now.difference(seen).inSeconds;
 return age>=-5&&age<40;
}

/// Membership-scoped foreground notices. Never sends a push notification.
/// The database remains authoritative; the revision check prevents a delayed
/// poll from replacing a more recent Realtime update.
class ActivePerformanceNotices extends StatefulWidget {
 final SupabaseClient db;
 final String account;
 final List<Map<String,dynamic>> ensembles;
 final bool visible;
 final ValueChanged<Map<String,dynamic>> onJoin;
 const ActivePerformanceNotices({super.key,required this.db,required this.account,required this.ensembles,required this.visible,required this.onJoin});
 @override State<ActivePerformanceNotices> createState()=>_ActivePerformanceNoticesState();
}
class _ActivePerformanceNoticesState extends State<ActivePerformanceNotices> with WidgetsBindingObserver{
 final rows=<String,Map<String,dynamic>>{};
 RealtimeChannel? channel;
 Timer? timer;
 bool foreground=true,checking=false;
 int epoch=0;
 bool get allowed=>mounted&&foreground&&widget.visible&&widget.db.auth.currentUser?.id==widget.account&&ModalRoute.of(context)?.isCurrent!=false;
 Set<String> get ids=>widget.ensembles.map((e)=>e['id'] as String).toSet();
 @override void initState(){
  super.initState();WidgetsBinding.instance.addObserver(this);
  timer=Timer.periodic(const Duration(seconds:6),(_)=>unawaited(refresh()));
  WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)restart();});
 }
 @override void didUpdateWidget(covariant ActivePerformanceNotices old){
  super.didUpdateWidget(old);
  final previous=old.ensembles.map((e)=>e['id'] as String).toSet();
  if(old.account!=widget.account||old.visible!=widget.visible||previous.length!=ids.length||!previous.containsAll(ids)){
   rows.clear();epoch++;WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)restart();});
  }
 }
 void restart(){
  final old=channel;channel=null;if(old!=null)unawaited(widget.db.removeChannel(old));
  if(!allowed||ids.isEmpty)return;
  final token=epoch;
  channel=widget.db.channel('scotty-notices-${widget.account}-${DateTime.now().microsecondsSinceEpoch}')
   .onPostgresChanges(event:PostgresChangeEvent.all,schema:'public',table:'performance_state',callback:(event){
    if(!allowed||epoch!=token)return;
    final row=event.newRecord,id=row['ensemble_id'];
    if(id is! String||!ids.contains(id)||row['sync_version'] is! num){unawaited(refresh());return;}
    if(isNewerPerformance(row,rows[id]))setState(()=>rows[id]=row);
   }).subscribe((status,error){if(status==RealtimeSubscribeStatus.subscribed&&allowed&&epoch==token)unawaited(refresh());});
  unawaited(refresh());
 }
 Future<void> refresh() async{
  if(!allowed||ids.isEmpty||checking)return;
  checking=true;final token=epoch;final before=Map<String,Map<String,dynamic>>.from(rows);
  try{
   final data=await widget.db.from('performance_state').select(performanceFields).inFilter('ensemble_id',ids.toList()).timeout(const Duration(seconds:5));
   if(!allowed||token!=epoch)return;
   setState((){
    final seen=<String>{};
    for(final row in data){final id=row['ensemble_id'] as String;seen.add(id);if(isNewerPerformance(row,rows[id]))rows[id]=row;}
    // If access is revoked or the state deleted, never retain a stale notice.
    rows.removeWhere((id,row)=>!seen.contains(id)&&identical(before[id],row));
   });
  }catch(_){if(allowed&&token==epoch)setState(()=>rows.clear());}
  finally{checking=false;}
 }
 @override void didChangeAppLifecycleState(AppLifecycleState state){
  foreground=state==AppLifecycleState.resumed;epoch++;rows.clear();
  if(mounted)setState((){});
  if(foreground)restart();else{final old=channel;channel=null;if(old!=null)unawaited(widget.db.removeChannel(old));}
 }
 @override void dispose(){epoch++;timer?.cancel();final old=channel;if(old!=null)unawaited(widget.db.removeChannel(old));WidgetsBinding.instance.removeObserver(this);super.dispose();}
 @override Widget build(BuildContext context){
  if(!widget.visible||!foreground)return const SizedBox.shrink();
  final colors=Theme.of(context).colorScheme;
  return Column(children:[for(final e in widget.ensembles)
   if(rows[e['id']]?['active']==true) Card(color:colors.primaryContainer,child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[Icon(Icons.sensors,color:colors.onPrimaryContainer),const SizedBox(width:8),Expanded(child:Text('Performance in progress',style:Theme.of(context).textTheme.titleMedium?.copyWith(color:colors.onPrimaryContainer,fontWeight:FontWeight.bold)))]),
    const SizedBox(height:4),Text('${e['name']} · ${rows[e['id']]?['performance_name']??'Performance'}',style:TextStyle(color:colors.onPrimaryContainer)),
    if(rows[e['id']]?['title']!=null)Text('Now playing: ${rows[e['id']]!['title']}',style:TextStyle(color:colors.onPrimaryContainer)),
    const SizedBox(height:8),FilledButton.icon(onPressed:()=>widget.onJoin(e),icon:const Icon(Icons.play_arrow),label:const Text('Join performance')),
   ])))]);
 }
}
