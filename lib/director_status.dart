import 'package:flutter/material.dart';

class LiveBadge extends StatelessWidget {
 const LiveBadge({super.key});
 @override Widget build(BuildContext context)=>Container(
  padding:const EdgeInsets.symmetric(horizontal:9,vertical:3),
  decoration:BoxDecoration(color:const Color(0xff86efbd),borderRadius:BorderRadius.circular(6)),
  child:const Text('● LIVE',style:TextStyle(color:Color(0xff082b21),fontSize:16,fontWeight:FontWeight.w800,letterSpacing:1)),
 );
}

class PerformanceButton extends StatelessWidget{
 final bool active,enabled,compact;
 final VoidCallback start,end;
 const PerformanceButton({super.key,required this.active,required this.start,required this.end,this.enabled=true,this.compact=false});
 @override Widget build(BuildContext context)=>FilledButton.icon(
  style:FilledButton.styleFrom(
   minimumSize:compact?const Size(0,44):const Size.fromHeight(56),
   backgroundColor:active?Theme.of(context).colorScheme.error:null,
   foregroundColor:active?Theme.of(context).colorScheme.onError:null),
  icon:Icon(active?Icons.stop_circle_outlined:Icons.play_circle_outline),
  label:Text(active?'End Performance':'Start Performance',style:TextStyle(fontSize:compact?14:18,fontWeight:FontWeight.bold)),
  onPressed:!enabled?null:!active?start:()async{
   final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
    title:const Text('End performance?'),
    content:const Text('This will end the performance for everyone.'),
    actions:[
     TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
     FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('End Performance')),
    ]));
   if(confirmed==true&&context.mounted)end();
  },
 );
}

class DirectorStatus extends StatelessWidget{
 final Map<String,dynamic> state;
 const DirectorStatus(this.state,{super.key});
 @override Widget build(BuildContext context){
  final detail=[if(state['category']!=null)state['category'],if(state['title']!=null)state['shared_page']==null?'Individual parts':'Synchronized score · Page ${state['shared_page']}'].join(' · ');
  return Semantics(liveRegion:true,child:Container(
   margin:const EdgeInsets.only(bottom:12),padding:const EdgeInsets.all(16),
   decoration:BoxDecoration(color:const Color(0xff11372f),border:Border.all(color:const Color(0xff429b7b)),borderRadius:BorderRadius.circular(10)),
   child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Wrap(spacing:10,runSpacing:6,crossAxisAlignment:WrapCrossAlignment.center,children:[
     const LiveBadge(),Text(state['performance_name'] as String? ?? 'Performance',style:const TextStyle(color:Color(0xffc1f7df),fontSize:18,fontWeight:FontWeight.w600)),
    ]),
    const SizedBox(height:8),
    Text(state['title'] as String? ?? 'Waiting for a piece',style:const TextStyle(color:Colors.white,fontSize:25,fontWeight:FontWeight.bold)),
    if(detail.isNotEmpty)Text(detail,style:const TextStyle(color:Color(0xffc1f7df),fontSize:16)),
   ])));
 }
}
