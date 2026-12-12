import 'dart:convert';
import 'dart:async';
import 'performance_display.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'cloud.dart';
import 'director.dart';
import 'offline.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:pdf/widgets.dart' as pw;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Supabase.initialize(url: scottyUrl, publishableKey: scottyKey);
    scottyCloudReady=true;
  } catch (_) { scottyCloudReady=false; }
  runApp(const Scotty());
}

class Scotty extends StatelessWidget {
  const Scotty({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Scotty',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff386dcb), brightness: Brightness.dark),
    ),
    home: const LibraryScreen(),
  );
}

class Piece {
  final String id, title, part, category;
  const Piece(this.id, this.title, this.part, this.category);
  Map<String, String> toJson() => {'id':id,'title':title,'part':part,'category':category};
  factory Piece.fromJson(Map<String,dynamic> j) => Piece(j['id'] as String,j['title'] as String,j['part'] as String,j['category'] as String);
}

const demos = [
  Piece('demo-1','Alternating Strokes','Practice pad','Warm-ups'),
  Piece('demo-2','Accent Study','Practice pad','Warm-ups'),
  Piece('demo-3','Pulse and Space','Practice pad','Repertoire'),
];

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});
  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> with WidgetsBindingObserver {
  StreamSubscription<AuthState>? roleSubscription;
  bool directorAllowed=false;
  int roleEpoch=0;
  Future<void> refreshRole() async {
    final token=++roleEpoch;
    if(!scottyCloudReady)return;
    final db=Supabase.instance.client,uid=db.auth.currentUser?.id;
    if(mounted)setState(()=>directorAllowed=false);
    if(uid==null)return;
    try{final row=await db.from('director_roles').select('role').eq('user_id',uid).maybeSingle();if(mounted&&token==roleEpoch&&db.auth.currentUser?.id==uid)setState(()=>directorAllowed=row!=null);}catch(_){}
  }
  @override void didChangeAppLifecycleState(AppLifecycleState state){if(state==AppLifecycleState.resumed)unawaited(refreshRole());}
  @override void dispose(){roleSubscription?.cancel();WidgetsBinding.instance.removeObserver(this);super.dispose();}
  final List<Piece> imported = [];
  final List<String> setIds = [];
  Directory? root;
  String query = '', category = 'All';
  int tab = 0;
  bool busy = true;
  String? error;
  List<Piece> get all => [...demos,...imported];
  List<Piece> get setPieces => [for(final id in setIds) ...all.where((p)=>p.id==id)];
  @override
  void initState() { super.initState(); load(); WidgetsBinding.instance.addObserver(this); if(scottyCloudReady){roleSubscription=Supabase.instance.client.auth.onAuthStateChange.listen((_)=>unawaited(refreshRole()),onError:(Object _){});unawaited(refreshRole());} }
  Future<void> load() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      root = await Directory('${dir.path}/scotty').create(recursive:true);
      final f = File('${root!.path}/library.json');
      if(await f.exists()){
        final j = jsonDecode(await f.readAsString()) as Map<String,dynamic>;
        imported.addAll((j['pieces'] as List).map((p)=>Piece.fromJson(Map<String,dynamic>.from(p as Map))));
        setIds.addAll((j['set'] as List).cast<String>());
      }
    } catch(e) { error = 'Could not load local library: $e'; }
    if(mounted) setState(()=>busy=false);
  }
  Future<void> save() async {
    final f=File('${root!.path}/library.json');
    final tmp=File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode({'pieces':imported.map((p)=>p.toJson()).toList(),'set':setIds}),flush:true);
    await tmp.rename(f.path);
  }
  void message(String s) {
    if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));
  }
  Future<void> importPdfs() async {
    if(busy || root==null) return;
    setState(()=>busy=true);
    try {
      final result=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['pdf'],allowMultiple:true,withData:false);
      if(result==null) return;
      int count=0;
      for(final item in result.files){
        if(item.path==null) continue;
        final id='local-${DateTime.now().microsecondsSinceEpoch}-$count';
        final target=File('${root!.path}/$id.pdf');
        await File(item.path!).copy(target.path);
        imported.add(Piece(id,item.name.replaceFirst(RegExp(r'\.pdf$',caseSensitive:false),''),'Local PDF','Imported'));
        count++;
        await save();
      }
      message('Imported $count PDF(s). Available offline.');
    } catch(e) { message('Import failed: $e'); }
    finally { if(mounted) setState(()=>busy=false); }
  }
  Future<void> toggleSet(Piece p) async {
    if(busy || root==null) return;
    setState(() { busy=true; if(setIds.contains(p.id)) {setIds.remove(p.id);} else {setIds.add(p.id);} });
    try { await save(); } catch(e){message('Could not save set list: $e');}
    finally {if(mounted) setState(()=>busy=false);}
  }
  Future<void> move(int oldIndex,int newIndex) async {
    if(busy || root==null) return;
    setState(() { busy=true; if(newIndex>oldIndex) newIndex--; final id=setPieces[oldIndex].id; setIds.remove(id); setIds.insert(newIndex,id); });
    try{await save();}catch(e){message('Could not save order: $e');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> openPiece(Piece p) async {
    try {
      final bytes=p.id.startsWith('demo-') ? await demoPdf(p) : await File('${root!.path}/${p.id}.pdf').readAsBytes();
      if(!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>Reader(piece:p,bytes:bytes)));
    } catch(e) {message('Cannot open PDF: $e');}
  }
  Widget pieceTile(Piece p,{Key? key}) => Card(
    key:key,
    child:ListTile(
      leading:const Icon(Icons.picture_as_pdf_outlined),
      title:Text(p.title),
      subtitle:Text('${p.part}  •  ${p.category}'),
      onTap:()=>openPiece(p),
      trailing:IconButton(
        tooltip:setIds.contains(p.id)?'Remove from set list':'Add to set list',
        icon:Icon(setIds.contains(p.id)?Icons.playlist_add_check:Icons.playlist_add),
        onPressed:busy?null:()=>toggleSet(p),
      ),
    ),
  );
  Widget library() {
    final filtered=all.where((p)=>(category=='All'||p.category==category)&&'${p.title} ${p.part}'.toLowerCase().contains(query.toLowerCase())).toList();
    return ListView(padding:const EdgeInsets.all(16),children:[
      Text('Demo Drumline',style:Theme.of(context).textTheme.headlineMedium),
      const Text('LOCAL LIBRARY  •  DEMO MODE'),
      const SizedBox(height:20),
      TextField(onChanged:(v)=>setState(()=>query=v),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),labelText:'Search music',border:OutlineInputBorder())),
      const SizedBox(height:12),
      Wrap(spacing:8,children:[for(final c in ['All','Warm-ups','Repertoire','Imported']) ChoiceChip(label:Text(c),selected:category==c,onSelected:(_)=>setState(()=>category=c))]),
      const SizedBox(height:12),
      Text('${filtered.length} pieces'),
      if(filtered.isEmpty) const Padding(padding:EdgeInsets.all(24),child:Text('No matching music. Import a PDF or change the filter.')),
      ...filtered.map((p)=>pieceTile(p)),
      const SizedBox(height:80),
    ]);
  }
  Widget setList() => setPieces.isEmpty
    ? const Center(child:Padding(padding:EdgeInsets.all(24),child:Text('Add pieces using the playlist button in the library.',textAlign:TextAlign.center)))
    : ReorderableListView.builder(padding:const EdgeInsets.all(16),header:const Padding(padding:EdgeInsets.only(bottom:16),child:Text('Rehearsal set • Drag to reorder')),itemCount:setPieces.length,onReorder:move,itemBuilder:(context,i)=>pieceTile(setPieces[i],key:ValueKey(setPieces[i].id)));
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar:AppBar(title:const Text('Scotty',style:TextStyle(fontWeight:FontWeight.w800)),actions:[IconButton(tooltip:'Offline performances',onPressed:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>OfflineScreen(signedInUser:scottyCloudReady?Supabase.instance.client.auth.currentUser?.id:null))),icon:const Icon(Icons.wifi_off)),if(directorAllowed)IconButton(tooltip:'Director portal',onPressed:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>const DirectorScreen())),icon:const Icon(Icons.admin_panel_settings_outlined)),if(tab==0)IconButton(tooltip:'Import PDFs',onPressed:busy||root==null?null:importPdfs,icon:const Icon(Icons.upload_file))]),
    body:Column(children:[
      if(busy) const LinearProgressIndicator(),
      if(error!=null) Padding(padding:const EdgeInsets.all(12),child:Text(error!)),
      Expanded(child:IndexedStack(index:tab,children:[
        library(),setList(),const CloudScreen(),
        const Padding(padding:EdgeInsets.all(20),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('Scotty 0.4.0',style:TextStyle(fontSize:24,fontWeight:FontWeight.bold)),
          SizedBox(height:12),
          Text('Local library plus an optional cloud pilot. Imported PDFs are copied into private app storage. Use only authorized music.'),
          SizedBox(height:16),
          Text('Scotty Live supports online performance. Prepare offline music while online, then open Offline performances from the top bar to host or join over private local Wi-Fi. Director tools are also in the top bar. Offline packs expire after seven days.'),
        ])),
      ])),
    ]),
    floatingActionButton:tab==0?FloatingActionButton.extended(onPressed:busy||root==null?null:importPdfs,icon:const Icon(Icons.add),label:const Text('Import PDF')):null,
    bottomNavigationBar:NavigationBar(selectedIndex:tab,onDestinationSelected:(i)=>setState(()=>tab=i),destinations:const [
      NavigationDestination(icon:Icon(Icons.library_music_outlined),label:'Library'),
      NavigationDestination(icon:Icon(Icons.queue_music),label:'Set list'),
      NavigationDestination(icon:Icon(Icons.groups_outlined),label:'Ensembles'),
      NavigationDestination(icon:Icon(Icons.info_outline),label:'About'),
    ]),
  );
}

class Reader extends StatelessWidget {
  final Piece piece;
  final Uint8List bytes;
  const Reader({super.key,required this.piece,required this.bytes});
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:Text(piece.title),bottom:PreferredSize(preferredSize:const Size.fromHeight(24),child:Padding(padding:const EdgeInsets.only(bottom:8),child:Text(piece.part)))),
    body:PdfViewer.data(bytes,sourceName:piece.id,params:musicViewerParams),
  );
}

Future<Uint8List> demoPdf(Piece p) async {
  final doc=pw.Document();
  final patterns=p.id=='demo-1'
    ? ['R L R L   R L R L','R R L L   R R L L','R L L R   L R R L']
    : p.id=='demo-2' ? ['>R L R L   >R L R L','R >L R L   R >L R L','R L >R L   R L >R L']
    : ['R - L -   R L R -','R L - L   R - R L','R - - L   R L - -'];
  for(int page=1;page<=2;page++){
    doc.addPage(pw.Page(build:(context)=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
      pw.Text(p.title,style:pw.TextStyle(fontSize:28,fontWeight:pw.FontWeight.bold)),
      pw.SizedBox(height:8),
      pw.Text('Original Scotty practice exercise | Practice pad | Page $page of 2'),
      pw.SizedBox(height:32),
      pw.Text('4/4    Quarter note = ${page==1?80:100}'),
      pw.SizedBox(height:16),
      for(int i=0;i<8;i++) pw.Padding(padding:const pw.EdgeInsets.symmetric(vertical:13),child:pw.Text('${i+1}.   ${patterns[(i+page-1)%patterns.length]}',style:const pw.TextStyle(fontSize:18))),
      pw.SizedBox(height:20),
      pw.Text('R = right, L = left, - = rest, > = accent. All positions are eighth notes.'),
      pw.Text('Created for testing the app, not a published score.'),
    ])));
  }
  return doc.save();
}
