import 'help.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'cloud.dart';
import 'director.dart';
import 'offline.dart';

final appearance=ValueNotifier<ThemeMode>(ThemeMode.system);
Future<File> _themeFile() async=>File('${(await getApplicationDocumentsDirectory()).path}/scotty-theme.txt');
Future<void> changeTheme(ThemeMode mode) async{
 appearance.value=mode;
 try{await (await _themeFile()).writeAsString(mode.name,flush:true);}catch(_){}
}
Future<void> main() async {
 WidgetsFlutterBinding.ensureInitialized();
 try{final saved=await (await _themeFile()).readAsString();appearance.value=ThemeMode.values.firstWhere((m)=>m.name==saved,orElse:()=>ThemeMode.system);}catch(_){}
 try{await Supabase.initialize(url:scottyUrl,publishableKey:scottyKey);scottyCloudReady=true;}catch(_){scottyCloudReady=false;}
 runApp(const Scotty());
}
class Scotty extends StatelessWidget{
 const Scotty({super.key});
 @override Widget build(BuildContext context)=>ValueListenableBuilder<ThemeMode>(
 valueListenable:appearance,builder:(_,mode,child)=>MaterialApp(title:'Scotty',debugShowCheckedModeBanner:false,
 theme:ThemeData(useMaterial3:true,colorScheme:ColorScheme.fromSeed(seedColor:const Color(0xff386dcb),brightness:Brightness.light)),
 darkTheme:ThemeData(useMaterial3:true,colorScheme:ColorScheme.fromSeed(seedColor:const Color(0xff386dcb),brightness:Brightness.dark)),
 themeMode:mode,home:child),child:const LibraryScreen());
}
class LibraryScreen extends StatefulWidget{
 const LibraryScreen({super.key});
 @override State<LibraryScreen> createState()=>_LibraryScreenState();
}
class _LibraryScreenState extends State<LibraryScreen> with WidgetsBindingObserver{
 StreamSubscription<AuthState>? roleSubscription;
 bool directorAllowed=false;
 int roleEpoch=0,tab=0;
 String? lastUid;
 final cloudKey=GlobalKey<CloudScreenState>();
 String? get uid=>scottyCloudReady?Supabase.instance.client.auth.currentUser?.id:null;
 Future<void> refreshRole() async{
  final token=++roleEpoch,user=uid;
  if(mounted&&user!=lastUid)setState((){lastUid=user;tab=0;directorAllowed=false;});
  if(user==null)return;
  try{final row=await Supabase.instance.client.from('director_roles').select('role').eq('user_id',user).maybeSingle();
   final staff=await Supabase.instance.client.from('memberships').select('ensemble_id').eq('user_id',user).eq('member_type','staff').limit(1);
   if(mounted&&token==roleEpoch&&uid==user)setState(()=>directorAllowed=row!=null||staff.isNotEmpty);
  }catch(_){if(mounted&&token==roleEpoch&&uid==user)setState(()=>directorAllowed=false);}
 }
 @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);if(scottyCloudReady){roleSubscription=Supabase.instance.client.auth.onAuthStateChange.listen((_)=>unawaited(refreshRole()),onError:(Object _){});unawaited(refreshRole());}}
 @override void didChangeAppLifecycleState(AppLifecycleState state){if(state==AppLifecycleState.resumed)unawaited(refreshRole());}
 @override void dispose(){roleSubscription?.cancel();WidgetsBinding.instance.removeObserver(this);super.dispose();}
 String? get group=>uid!=null&&cloudKey.currentState?.selectionAccount==uid?cloudKey.currentState?.selectedEnsemble:null;
 Future<void> openDirector() async {
  await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>DirectorScreen(scope:group)));
  if(mounted)unawaited(cloudKey.currentState?.refreshEnsembles()??Future<void>.value());
 }
 @override Widget build(BuildContext context)=>Scaffold(
 appBar:AppBar(title:const Text('Scotty',style:TextStyle(fontWeight:FontWeight.w800)),actions:[
 IconButton(tooltip:'Help',onPressed:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>const HelpScreen())),icon:const Icon(Icons.help_outline)),
 IconButton(tooltip:'Offline performances',onPressed:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>OfflineScreen(signedInUser:uid,scope:group))),icon:const Icon(Icons.wifi_off)),
 if(directorAllowed&&uid!=null&&(group==null||cloudKey.currentState?.manages==true))TextButton.icon(onPressed:openDirector,icon:const Icon(Icons.admin_panel_settings_outlined),label:const Text('Director'))]),
 body:IndexedStack(index:uid==null?0:tab,children:[CloudScreen(changed:(){if(mounted)setState(()=>tab=0);},key:cloudKey,active:tab==0),if(group!=null)DownloadedMusic(key:ValueKey((uid,group)),scope:group,active:tab==1,user:uid) else const SizedBox.shrink(),ValueListenableBuilder<ThemeMode>(valueListenable:appearance,builder:(_,mode,child)=>ListView(padding:const EdgeInsets.all(16),children:[
 Text('Appearance',style:Theme.of(context).textTheme.titleLarge),
 SegmentedButton<ThemeMode>(segments:const [ButtonSegment(value:ThemeMode.system,label:Text('System')),ButtonSegment(value:ThemeMode.light,label:Text('Light')),ButtonSegment(value:ThemeMode.dark,label:Text('Dark'))],selected:{mode},onSelectionChanged:(v)=>unawaited(changeTheme(v.first))),
 const SizedBox(height:24),const Text('Scotty 0.6.4 · Ensemble music pilot'),const Text('Music is downloaded from your ensembles. For offline performance, refresh while online before leaving internet coverage. Offline packs expire after seven days. Previously imported personal PDFs have been preserved on disk, but are no longer shown here.'),
 ]))]),
 bottomNavigationBar:group==null?null:NavigationBar(selectedIndex:tab,onDestinationSelected:(v){setState(()=>tab=v);if(v==0)unawaited(refreshRole());},destinations:const [NavigationDestination(icon:Icon(Icons.groups),label:'Performance'),NavigationDestination(icon:Icon(Icons.library_music),label:'My Music'),NavigationDestination(icon:Icon(Icons.settings),label:'Settings')]));
}
class DownloadedMusic extends StatefulWidget{
 final bool active;
 final String? user;
 final String? scope;
 const DownloadedMusic({this.scope,super.key,required this.active,this.user});
 @override State<DownloadedMusic> createState()=>_DownloadedMusicState();
}
class _DownloadedMusicState extends State<DownloadedMusic>{
 List<OfflinePack> packs=[];
 String query='',message='Loading music…';
 int epoch=0;
 Timer? timer;
 @override void initState(){super.initState();unawaited(load());timer=Timer.periodic(const Duration(seconds:5),(_){if(widget.active)unawaited(load());});}
 @override void didUpdateWidget(covariant DownloadedMusic oldWidget){super.didUpdateWidget(oldWidget);if(widget.user!=oldWidget.user){setState(()=>packs=[]);unawaited(load());}else if(widget.active&&!oldWidget.active)unawaited(load());}
 @override void dispose(){timer?.cancel();super.dispose();}
 Future<void> load() async{
  final token=++epoch;
  try{final p=await readOfflinePacks(signedInUser:widget.user);if(mounted&&token==epoch)setState((){packs=p.where((v)=>v.ensembleId==widget.scope&&v.valid).toList();message=p.isEmpty?'No downloaded music yet. Join an ensemble and refresh while online.':'';});}
  catch(_){if(mounted&&token==epoch)setState(()=>message='Could not read downloaded music.');}
 }
 @override Widget build(BuildContext context)=>ListView(padding:const EdgeInsets.all(16),children:[
 Text('My Music',style:Theme.of(context).textTheme.headlineMedium),
 const Text('Downloaded ensemble repertoire · available offline'),
 TextField(onChanged:(v)=>setState(()=>query=v),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),labelText:'Search downloaded music')),
 if(message.isNotEmpty)Padding(padding:const EdgeInsets.all(12),child:Text(message)),
 for(final pack in packs)...[
  ListTile(leading:const Icon(Icons.folder),title:Text(pack.name),subtitle:Text('${pack.parts.length} PDFs · Available offline'),trailing:const Icon(Icons.check_circle),onTap:()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>OfflineMusic(pack:pack)))),
  if(query.isNotEmpty)for(final p in pack.parts.where((p)=>('${p['title']} ${p['instrument']} ${p['category']}').toLowerCase().contains(query.toLowerCase())))ListTile(leading:const Icon(Icons.picture_as_pdf),title:Text(p['title'] as String),subtitle:Text('${p['category']} · ${p['instrument']}'),onTap:()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>OfflineMusic(pack:pack,initialPartId:p['id'] as String)))),
 ],
 OutlinedButton.icon(onPressed:load,icon:const Icon(Icons.refresh),label:const Text('Refresh downloads')),
 ]);
}
