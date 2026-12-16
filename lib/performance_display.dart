import 'dart:async';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';

/// The full score is explicitly shared through the existing All part.
Map<String,dynamic>? sharedScore(Iterable<Map<String,dynamic>> parts){
 final matches=parts.where((p)=>p['instrument']=='All').toList();
 return matches.length==1?matches.single:null;
}

/// Resolve page-edge taps in both orientations. Middle taps keep the page.
int pageForTap({required int page,required int count,required double x,required double width}){
 if(width<=0)return page;
 if(x<width*.25&&page>1)return page-1;
 if(x>width*.75&&page<count&&page<65535)return page+1;
 return page;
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
    Expanded(child:LayoutBuilder(builder:(context,box)=>GestureDetector(
     behavior:HitTestBehavior.translucent,
     onTapUp:onTurn==null?null:(event){
      final target=pageForTap(page:page,count:count,x:event.localPosition.dx,width:box.maxWidth);
      if(target!=page)onTurn!(target);
     },
     child:Stack(fit:StackFit.expand,children:[
      // Keep adjacent page widgets mounted without reopening the PDF.
      for(final n in pages)Offstage(key:ValueKey(n),offstage:n!=page,child:InteractiveViewer(
       minScale:1,maxScale:5,
       child:PdfPageView(document:document,pageNumber:n,decoration:const BoxDecoration(color:Colors.white)))),
     ]),
    ))),
    Row(mainAxisAlignment:MainAxisAlignment.center,children:[
     if(onTurn!=null)IconButton(visualDensity:VisualDensity.compact,tooltip:'Previous page',onPressed:page>1?()=>onTurn!(page-1):null,icon:const Icon(Icons.chevron_left)),
     Text('Page $page / $count',style:Theme.of(context).textTheme.bodySmall),
     if(onTurn!=null)IconButton(visualDensity:VisualDensity.compact,tooltip:'Next page',onPressed:page<count&&page<65535?()=>onTurn!(page+1):null,icon:const Icon(Icons.chevron_right)),
    ]),
   ]);
  },
  errorBuilder:(context,error,stack)=>const Center(child:Text('Could not open this PDF. Refresh your music.')),
 );
}
/// Same single-page viewer for practice and individually assigned live parts.
class MusicReader extends StatefulWidget {
 final PdfDocumentRef documentRef;
 const MusicReader({super.key,required this.documentRef});
 @override State<MusicReader> createState()=>_MusicReaderState();
}
class _MusicReaderState extends State<MusicReader>{
 int page=1;
 @override Widget build(BuildContext context)=>SharedScoreViewer(documentRef:widget.documentRef,page:page,onTurn:(n)=>setState(()=>page=n));
}
class MusicReaderScreen extends StatefulWidget {
 final String title;
 final PdfDocumentRef documentRef;
 const MusicReaderScreen({super.key,required this.title,required this.documentRef});
 @override State<MusicReaderScreen> createState()=>_MusicReaderScreenState();
}
class _MusicReaderScreenState extends State<MusicReaderScreen>{
 bool immersive=false;
 @override Widget build(BuildContext context)=>PerformanceAwake(child:Scaffold(
  appBar:immersive?null:AppBar(title:Text(widget.title),actions:[IconButton(tooltip:'Full screen',onPressed:()=>setState(()=>immersive=true),icon:const Icon(Icons.fullscreen))]),
  body:SafeArea(child:Stack(children:[Positioned.fill(child:MusicReader(documentRef:widget.documentRef)),if(immersive)Positioned(top:4,right:4,child:IconButton.filledTonal(tooltip:'Show controls',onPressed:()=>setState(()=>immersive=false),icon:const Icon(Icons.fullscreen_exit)))])),
 ));
}
class MusicThumbnail extends StatelessWidget{
 final PdfDocumentRef documentRef;
 const MusicThumbnail({super.key,required this.documentRef});
 @override Widget build(BuildContext context)=>IgnorePointer(child:PdfDocumentViewBuilder(documentRef:documentRef,builder:(context,doc)=>doc==null?const Center(child:CircularProgressIndicator()):PdfPageView(document:doc,pageNumber:1,decoration:const BoxDecoration(color:Colors.white)),errorBuilder:(context,error,stack)=>const Center(child:Icon(Icons.picture_as_pdf))));
}
Future<File> _viewFile(String scope,String? account) async=>File('${(await getApplicationDocumentsDirectory()).path}/scotty-view-$scope-${account??"local"}.txt');
Future<bool> readThumbnailPreference(String scope,String? account) async{try{return await (await _viewFile(scope,account)).readAsString()=='grid';}catch(_){return false;}}
Future<void> saveThumbnailPreference(String scope,String? account,bool grid) async{try{await (await _viewFile(scope,account)).writeAsString(grid?'grid':'list');}catch(_){}}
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

