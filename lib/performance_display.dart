import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';

/// The full score is explicitly shared through the existing All part.
Map<String,dynamic>? sharedScore(Iterable<Map<String,dynamic>> parts){
 final matches=parts.where((p)=>p['instrument']=='All').toList();
 return matches.length==1?matches.single:null;
}

/// A full, fixed PDF page, with no independent scrolling in follow mode.
/// Keep the adjacent pages rendered locally for responsive page turns.
class SharedScoreViewer extends StatelessWidget {
 final PdfDocumentRef documentRef;
 final int page;
 final ValueChanged<int>? onTurn;
 const SharedScoreViewer({super.key,required this.documentRef,required this.page,this.onTurn});
 @override Widget build(BuildContext context)=>PdfDocumentViewBuilder(
  documentRef:documentRef,
  builder:(context,document){
   if(document==null)return const Center(child:CircularProgressIndicator());
   final count=document.pages.length;
   if(page<1||page>count)return const Center(child:Text('This score does not contain the requested page. Refresh your music.'));
   final pages=[if(page>1)page-1,page,if(page<count)page+1];
   return Column(children:[
    Expanded(child:Stack(fit:StackFit.expand,children:[
     for(final n in pages)Offstage(key:ValueKey(n),offstage:n!=page,child:PdfPageView(document:document,pageNumber:n,decoration:const BoxDecoration(color:Colors.white))),
     if(onTurn!=null)...[
      Align(alignment:Alignment.centerLeft,child:FractionallySizedBox(widthFactor:.22,heightFactor:1,child:Semantics(button:true,label:'Previous page',enabled:page>1,child:GestureDetector(behavior:HitTestBehavior.opaque,onTap:page>1?()=>onTurn!(page-1):null)))),
      Align(alignment:Alignment.centerRight,child:FractionallySizedBox(widthFactor:.22,heightFactor:1,child:Semantics(button:true,label:'Next page',enabled:page<count&&page<65535,child:GestureDetector(behavior:HitTestBehavior.opaque,onTap:page<count&&page<65535?()=>onTurn!(page+1):null)))),
     ],
    ])),
    Text('Page $page / $count',style:Theme.of(context).textTheme.bodySmall),
   ]);
  },
  errorBuilder:(context,error,stack)=>const Center(child:Text('Could not open the shared score. Refresh your music.')),
 );
}
const musicViewerParams=PdfViewerParams(
 layoutStrategy:SequentialPagesLayout(fitMode:PdfFitMode.fit,margin:4,spacing:8),
);
class PerformanceAwake extends StatefulWidget {
 final Widget child;
 final bool enabled;
 const PerformanceAwake({super.key,required this.child,this.enabled=true});
 @override State<PerformanceAwake> createState()=>_PerformanceAwakeState();
}
class _PerformanceAwakeState extends State<PerformanceAwake> with WidgetsBindingObserver {
 static int _holders=0;
 bool _held=false;
 static const _channel=MethodChannel('scotty/display');
 static Future<void> _apply() async{
  try{await _channel.invokeMethod<void>('keepAwake',_holders>0);}catch(_){}
 }
 void _sync(){
  if(widget.enabled!=_held){
   _held=widget.enabled;
   _holders+=_held?1:-1;
   unawaited(_apply());
  }
 }
 @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);_sync();}
 @override void didUpdateWidget(covariant PerformanceAwake oldWidget){super.didUpdateWidget(oldWidget);_sync();}
 @override void didChangeAppLifecycleState(AppLifecycleState state){if(state==AppLifecycleState.resumed&&_held)unawaited(_apply());}
 @override void dispose(){WidgetsBinding.instance.removeObserver(this);if(_held){_holders--;_held=false;unawaited(_apply());}super.dispose();}
 @override Widget build(BuildContext context)=>widget.child;
}
