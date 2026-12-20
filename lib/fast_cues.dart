import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'hybrid.dart';

bool validPreview(HybridState state,Map data){
 if(!state.active||data['command']!=state.command||data['base']!=state.version)return false;
 final page=data['page'];
 if(page!=null)return state.page!=null&&page is int&&page>=1&&page<=65535&&data['song']==null;
 return state.next!=null&&data['song']==state.next;
}

bool nextIsShared(Map row){
 final first=(row['upcoming'] as List?)?.firstOrNull;
 return first is Map&&first['song_id']==row['next_song_id']&&first['shared']==true;
}

/// Only authorized directors can send. Previews never advance the durable
/// revision, change the selected part or enter the BLE/LAN relay.
class FastCues{
 final SupabaseClient db;
 final String ensemble;
 late final RealtimeChannel channel;
 bool ready=false,closed=false;
 Timer? timer;
 int? page;
 String? song;
 FastCues(this.db,this.ensemble,{HybridState? Function()? current,void Function()? changed}){
  channel=db.channel('scotty-fast:$ensemble',opts:const RealtimeChannelConfig(private:true));
  if(current!=null)channel.onBroadcast(event:'cue',callback:(payload){
   if(closed)return;
   final state=current(),data=payload['payload']??payload;
   if(state==null||data is! Map||!validPreview(state,data))return;
   clear();
   page=data['page'] as int?;
   song=data['song'] as String?;
   changed?.call();
   timer=Timer(const Duration(seconds:3),(){clear();if(!closed)changed?.call();});
  });
  channel.subscribe((status,error){ready=status==RealtimeSubscribeStatus.subscribed;});
 }
 void clear(){timer?.cancel();page=null;song=null;}
 Future<void> send(HybridState base,{int? page,String? song})async{
  if(!ready||closed||base.ensemble!=ensemble)return;
  final data=<String,dynamic>{'command':base.command,'base':base.version,'page':page,'song':song};
  if(!validPreview(base,data))return;
  try{await channel.sendBroadcastMessage(event:'cue',payload:data);}catch(_){/* Database events still deliver. */}
 }
 void dispose(){closed=true;clear();unawaited(db.removeChannel(channel));}
}
