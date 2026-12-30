import 'dart:convert';
import 'package:crypto/crypto.dart';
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
 final String? scope; final String heading; final VoidCallback? menu;
 const SharedScoreViewer({this.scope,this.heading='',this.menu,this.openings,this.partId,super.key,required this.documentRef,required this.page,this.onTurn});
 @override Widget build(BuildContext context)=>PdfDocumentViewBuilder(
  documentRef:documentRef,
  builder:(context,document){
   if(document==null){
    const spinner=Center(child:CircularProgressIndicator());
    return openings==null?spinner:OpeningFrame(openings!,partId,page:page,fallback:spinner);
   }
   final count=document.pages.length;
   if(page<1||page>count)return const Center(child:Text('This score does not contain the requested page. Refresh your music.'));
   final sheet=document.pages[page-1];
   return LayoutBuilder(builder:(context,box){
    final key=scope==null?null:framingKey(scope!,box.biggest,sheet.width/sheet.height);
    return ScoreSurface(key:ValueKey((key,box.biggest)),size:box.biggest,scope:key,title:heading,menu:menu,page:page,count:count,turn:onTurn,
     child:_PreparedScore(document:document,page:page,openings:openings,partId:partId));
   });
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
  return
   image!=null?SizedBox.expand(child:RawImage(image:image,fit:BoxFit.contain,filterQuality:FilterQuality.medium)):
   failed.contains(widget.page)?PdfPageView(document:widget.document,pageNumber:widget.page,decoration:const BoxDecoration(color:Colors.white)):
   const Center(child:CircularProgressIndicator());
 }
}
/// Same single-page viewer for practice and individually assigned live parts.
class MusicReader extends StatefulWidget {
 final PdfDocumentRef documentRef;
 final OpeningPages? openings;
 final String? partId;
 final String? scope; final String heading; final VoidCallback? menu;
 const MusicReader({this.scope,this.heading='',this.menu,this.openings,this.partId,super.key,required this.documentRef});
 @override State<MusicReader> createState()=>_MusicReaderState();
}
class _MusicReaderState extends State<MusicReader>{
 int page=1;
 @override Widget build(BuildContext context)=>SharedScoreViewer(scope:widget.scope,heading:widget.heading,menu:widget.menu,openings:widget.openings,partId:widget.partId,documentRef:widget.documentRef,page:page,onTurn:(n)=>setState(()=>page=n));
}
class MusicReaderScreen extends StatefulWidget {
 final String title;
 final PdfDocumentRef documentRef;
 final String? scope;
 const MusicReaderScreen({this.scope,super.key,required this.title,required this.documentRef});
 @override State<MusicReaderScreen> createState()=>_MusicReaderScreenState();
}
class _MusicReaderScreenState extends State<MusicReaderScreen>{
 @override Widget build(BuildContext context)=>PerformanceAwake(child:Scaffold(backgroundColor:Colors.black,body:SafeArea(child:MusicReader(scope:widget.scope,heading:widget.title,documentRef:widget.documentRef))));
}
String framingKey(String scope,Size size,double aspect)=>sha256.convert(utf8.encode(jsonEncode([scope,size.width>size.height,aspect.toStringAsFixed(3)]))).toString();
Matrix4 framing(List values,Size size,{bool newPage=false}){
 if(values.length!=3||values.any((v)=>v is! num||!v.isFinite))return Matrix4.identity();
 final z=(values[0] as num).clamp(1,5).toDouble();
 final x=(values[1] as num).clamp(1-z,0).toDouble();
 final y=newPage?0.0:(values[2] as num).clamp(1-z,0).toDouble();
 return Matrix4.diagonal3Values(z,z,1)..setTranslationRaw(x*size.width,y*size.height,0);
}
class ScoreSurface extends StatefulWidget{
 final Widget child;
 final String? scope;
 final String title;
 final int page,count;
 final ValueChanged<int>? turn;
 final VoidCallback? menu;
 final Size size;
 const ScoreSurface({super.key,required this.size,required this.child,required this.page,required this.count,this.turn,this.scope,this.title='',this.menu});
 @override State<ScoreSurface> createState()=>_SurfaceState();
}
class _SurfaceState extends State<ScoreSurface> with WidgetsBindingObserver{
 final transform=TransformationController();
 Timer? hide,save;
 bool visible=false,interacted=false;
 static Future<void> writing=Future.value();
 static Future<File> file(String key)async=>File('${(await getApplicationDocumentsDirectory()).path}/score-$key.json');
 static int holders=0;
 static Future<void> systemBars(bool hide)async{
  try{
   if(Platform.isAndroid){
    try{await const MethodChannel('scotty/display').invokeMethod<void>('scoreBars',hide);return;}on MissingPluginException{}
   }
   await SystemChrome.setEnabledSystemUIMode(hide?SystemUiMode.immersiveSticky:SystemUiMode.edgeToEdge);
  }catch(_){}
 }
 void bars(bool active){if(widget.scope!=null)unawaited(systemBars(active));}
 @override void didChangeAppLifecycleState(AppLifecycleState state)=>bars(state==AppLifecycleState.resumed);
 @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);if(widget.scope!=null)holders++;bars(true);restore();}
 Future<void> restore()async{
  final key=widget.scope;if(key==null)return;
  try{await writing;final values=jsonDecode(await (await file(key)).readAsString()) as List;
   if(mounted&&!interacted)transform.value=framing(values,widget.size);
  }catch(_){}
 }
 List<double> get values=>[transform.value.getMaxScaleOnAxis(),transform.value.storage[12]/widget.size.width,transform.value.storage[13]/widget.size.height];
 void persist(){
  save?.cancel();save=null;
  final key=widget.scope;if(key==null)return;
  final data=jsonEncode(values);
  writing=writing.then((_)async{try{await (await file(key)).writeAsString(data);}catch(_){}});
 }
 @override void didUpdateWidget(ScoreSurface old){
  super.didUpdateWidget(old);
  if(old.page!=widget.page){if(save!=null)persist();transform.value=framing(values,widget.size,newPage:true);}
 }
 @override void dispose(){if(save!=null)persist();hide?.cancel();transform.dispose();WidgetsBinding.instance.removeObserver(this);if(widget.scope!=null&&--holders==0)bars(false);super.dispose();}
 void reveal(bool show){
  hide?.cancel();setState(()=>visible=show);
  if(show&&!MediaQuery.accessibleNavigationOf(context))hide=Timer(const Duration(seconds:3),(){if(mounted)reveal(false);});
 }
 @override Widget build(BuildContext context)=>Stack(fit:StackFit.expand,children:[
  GestureDetector(behavior:HitTestBehavior.opaque,onDoubleTap:(){},onLongPress:(){},onTapUp:(event){
   final n=pageForTap(page:widget.page,count:widget.count,x:event.localPosition.dx,width:widget.size.width);
   if(n!=widget.page&&widget.turn!=null){widget.turn!(n);}else{reveal(!visible);}
  },child:InteractiveViewer(transformationController:transform,minScale:1,maxScale:5,onInteractionStart:(_){interacted=true;},onInteractionEnd:(_){save?.cancel();save=Timer(const Duration(milliseconds:250),persist);},child:widget.child)),
  if(visible||MediaQuery.accessibleNavigationOf(context))Align(alignment:Alignment.topCenter,child:Material(color:Colors.black87,child:IconTheme(data:const IconThemeData(color:Colors.white),child:Row(children:[
   IconButton(tooltip:'Exit reader',onPressed:()=>Navigator.maybePop(context),icon:const Icon(Icons.close)),
   Expanded(child:Text(widget.title,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white))),
   if(widget.menu!=null)IconButton(tooltip:'Performance controls',onPressed:widget.menu,icon:const Icon(Icons.tune)),
   IconButton(tooltip:'Fit page',onPressed:(){interacted=true;transform.value=Matrix4.identity();persist();reveal(true);},icon:const Icon(Icons.fit_screen)),
  ])))),
  if(widget.count>1&&(visible||MediaQuery.accessibleNavigationOf(context)))Align(alignment:Alignment.bottomCenter,child:Material(child:Row(mainAxisSize:MainAxisSize.min,children:[
   if(widget.turn!=null)IconButton(tooltip:'Previous page',onPressed:widget.page>1?(){widget.turn!(widget.page-1);reveal(true);}:null,icon:const Icon(Icons.chevron_left)),
   Text('${widget.page} / ${widget.count}'),
   if(widget.turn!=null)IconButton(tooltip:'Next page',onPressed:widget.page<widget.count?(){widget.turn!(widget.page+1);reveal(true);}:null,icon:const Icon(Icons.chevron_right)),
  ]))),
 ]);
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
