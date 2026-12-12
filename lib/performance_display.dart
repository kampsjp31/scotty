import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';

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
