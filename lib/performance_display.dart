import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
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

/// Desired pages in priority order; at most four raster images per score.
List<int> preparedPageNumbers(int page,int count)=>[
 if(page>=1&&page<=count)page,
 if(page+1<=count)page+1,
 if(page>1)page-1,
 if(page+2<=count)page+2,
];

Future<ui.Image?> rasterPage(PdfPage p) async{
 final device=WidgetsBinding.instance.platformDispatcher.views.first.physicalSize.longestSide;
 final scale=device.clamp(1500,2400)/math.max(p.width,p.height);
 final w=math.max(1,(p.width*scale).round()),h=math.max(1,(p.height*scale).round());
 final raw=await p.render(width:w,height:h,fullWidth:w.toDouble(),fullHeight:h.toDouble());
 if(raw==null)return null;
 try{return await raw.createImage();}finally{raw.dispose();}
}

/// Two slots allow the next tune to warm while the launched one opens.
/// Readers take their own image handles, never duplicate pixel buffers.
class OpeningPages{
 final _slots=<String,Map<int,ui.Image>>{};

 void clear(){for(final key in _slots.keys.toList()){_drop(key);}}
 void _drop(String key){

  for(final image in _slots.remove(key)!.values){image.dispose();}
 }
 bool ready(String? id)=>_slots[id]?[1]!=null;
 bool contains(String id)=>_slots.containsKey(id);
 ui.Image? copy(String? key,int page)=>_slots[key]?[page]?.clone();
 void warm(String key,{File? file,Future<Uint8List>? bytes}){
  final old=_slots.remove(key);
  if(old!=null){_slots[key]=old;return;}
  if(_slots.length>=2)_drop(_slots.keys.first);
  final slot=_slots[key]=<int,ui.Image>{};

  unawaited(_prepare(key,slot,file,bytes));
 }
 Future<void> _prepare(String key,Map<int,ui.Image> slot,File? file,Future<Uint8List>? bytes)async{
  PdfDocument? doc;
  bool live()=>identical(slot,_slots[key]);
  final timing=dev.TimelineTask()..start('Scotty prepare opening pages');
  try{
   final data=await bytes;
   if(!live())return;
   await pdfrxFlutterInitialize();
   if(!live())return;
   doc=data==null?await PdfDocument.openFile(file!.path):await PdfDocument.openData(data);
   for(int i=0;i<math.min(2,doc.pages.length)&&live();i++){
    final image=await rasterPage(doc.pages[i]);
    if(image==null)break;
    if(!live()){image.dispose();break;}
    slot[i+1]=image;
   }
  }catch(_){/* Visible reader still has its normal loading and error path. */}
  finally{
   timing.finish(arguments:{'pages':slot.length});
   if(live()&&slot.isEmpty)_drop(key);
   try{await doc?.dispose();}catch(_){}
  }
 }
}

class OpeningFrame extends StatefulWidget{
 final OpeningPages pages;
 final String? id;
 final int page;
 final Widget fallback;
 const OpeningFrame(this.pages,this.id,{this.page=1,this.fallback=const SizedBox.shrink(),super.key});
 @override State<OpeningFrame> createState()=>_OpeningFrameState();
}
class _OpeningFrameState extends State<OpeningFrame>{
 ui.Image? image;
 void refresh(){image?.dispose();image=widget.pages.copy(widget.id,widget.page);}
 @override void initState(){super.initState();refresh();}
 @override void didUpdateWidget(OpeningFrame old){super.didUpdateWidget(old);refresh();}
 @override void dispose(){image?.dispose();super.dispose();}
 @override Widget build(BuildContext context)=>image==null?widget.fallback:ColoredBox(color:Colors.black,child:SizedBox.expand(child:RawImage(image:image,fit:BoxFit.contain)));
}

/// A full, fixed PDF page, with a bounded, eagerly rendered local page cache.
class SharedScoreViewer extends StatelessWidget {
 final PdfDocumentRef documentRef;
 final int page;
 final ValueChanged<int>? onTurn;
 final OpeningPages? openings;
 final String? partId;
 const SharedScoreViewer({this.openings,this.partId,super.key,required this.documentRef,required this.page,this.onTurn});
 @override Widget build(BuildContext context)=>PdfDocumentViewBuilder(
  documentRef:documentRef,
  builder:(context,document){
   if(document==null){
    const spinner=Center(child:CircularProgressIndicator());
    return openings==null?spinner:OpeningFrame(openings!,partId,page:page,fallback:spinner);
   }
   final count=document.pages.length;
   if(page<1||page>count)return const Center(child:Text('This score does not contain the requested page. Refresh your music.'));
   return Column(children:[
    Expanded(child:LayoutBuilder(builder:(context,box)=>GestureDetector(
     behavior:HitTestBehavior.translucent,
     onTapUp:onTurn==null?null:(event){
      final target=pageForTap(page:page,count:count,x:event.localPosition.dx,width:box.maxWidth);
      if(target!=page)onTurn!(target);
     },
     child:_PreparedScore(document:document,page:page,openings:openings,partId:partId),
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
class _PreparedScore extends StatefulWidget{
 final PdfDocument document;
 final int page;
 final OpeningPages? openings;
 final String? partId;
 const _PreparedScore({this.openings,this.partId,required this.document,required this.page});
 @override State<_PreparedScore> createState()=>_PreparedScoreState();
}
class _PreparedScoreState extends State<_PreparedScore>{
 final images=<int,ui.Image>{};
 final failed=<int>{};
 int generation=0;
 bool rendering=false;
 List<int> get wanted=>preparedPageNumbers(widget.page,widget.document.pages.length);
 @override void initState(){super.initState();unawaited(prepare());}
 @override void didUpdateWidget(covariant _PreparedScore old){
  super.didUpdateWidget(old);
  if(!identical(old.document,widget.document)){
   generation++;for(final image in images.values)image.dispose();images.clear();failed.clear();
  }
  final keep=wanted.toSet();
  for(final n in images.keys.where((n)=>!keep.contains(n)).toList()){images.remove(n)?.dispose();}
  failed.removeWhere((n)=>!keep.contains(n));
  unawaited(prepare());
 }
 Future<void> prepare() async{
  if(rendering||!mounted)return;
  rendering=true;
  try{
   while(mounted){
    final n=wanted.where((n)=>!images.containsKey(n)&&!failed.contains(n)).firstOrNull;
    if(n==null)break;
    final doc=widget.document,token=generation;
    ui.Image? image;
    try{
     image=widget.openings?.copy(widget.partId,n)??await rasterPage(doc.pages[n-1]);
    }catch(_){}
    if(!mounted||token!=generation||!wanted.contains(n)){image?.dispose();continue;}
    if(image==null){setState(()=>failed.add(n));}else{final ready=image;setState(()=>images[n]=ready);}
   }
  }finally{rendering=false;}
 }
 @override void dispose(){generation++;for(final image in images.values)image.dispose();images.clear();super.dispose();}
 @override Widget build(BuildContext context){
  final image=images[widget.page];
  dev.Timeline.instantSync('Scotty score frame',arguments:{'ready':image!=null});
  return InteractiveViewer(key:ValueKey(widget.page),minScale:1,maxScale:5,child:
   image!=null?SizedBox.expand(child:RawImage(image:image,fit:BoxFit.contain,filterQuality:FilterQuality.medium)):
   failed.contains(widget.page)?PdfPageView(document:widget.document,pageNumber:widget.page,decoration:const BoxDecoration(color:Colors.white)):
   const Center(child:CircularProgressIndicator()));
 }
}
/// Same single-page viewer for practice and individually assigned live parts.
class MusicReader extends StatefulWidget {
 final PdfDocumentRef documentRef;
 final OpeningPages? openings;
 final String? partId;
 const MusicReader({this.openings,this.partId,super.key,required this.documentRef});
 @override State<MusicReader> createState()=>_MusicReaderState();
}
class _MusicReaderState extends State<MusicReader>{
 int page=1;
 @override Widget build(BuildContext context)=>SharedScoreViewer(openings:widget.openings,partId:widget.partId,documentRef:widget.documentRef,page:page,onTurn:(n)=>setState(()=>page=n));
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

