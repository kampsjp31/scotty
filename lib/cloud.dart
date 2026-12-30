import 'edit_fields.dart';
import 'enrollment.dart';
import 'action_feedback.dart';
import 'dart:async';
import 'live_performance.dart';
import 'performance_status.dart';
import 'offline.dart';
import 'ensemble_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const scottyUrl='https://juxbjkgyitqimwqswbxj.supabase.co';
const scottyKey='sb_publishable_dq1qXfDOnRhhdC7icUGoqw_3eDLd8yt';
const scottyCallback='com.scottyapp.scotty://login-callback';
bool scottyCloudReady=false;

String? eligibleGroup(List<Map<String,dynamic>> rows,String? wanted,{required bool paired}){
 if(paired)return rows.length==1 ? rows.single['id'] as String : null;
 return rows.any((r)=>r['id']==wanted) ? wanted : null;
}
bool currentContext(String? account,String? expected,int ticket,int generation)=>account!=null&&account==expected&&generation==ticket;

class CloudScreen extends StatefulWidget {
  final bool active;
  final Widget? settings;
  final VoidCallback? changed;
  const CloudScreen({this.settings,this.changed,super.key,this.active=true});
  @override
  CloudScreenState createState()=>CloudScreenState();
}
class CloudScreenState extends State<CloudScreen> {
  final email=TextEditingController(), password=TextEditingController(), invite=TextEditingController();
  SupabaseClient get db=>Supabase.instance.client;
  StreamSubscription<AuthState>? authSubscription;
  bool busy=false, pendingRefresh=false, joiningPerformance=false;
  String status='';
  String? selectedEnsemble;
  bool choosing=false,canCreate=false;
  String? recent;
  int epoch=0;
  void switchGroup(){
    epoch++;
    setState((){choosing=true;selectedEnsemble=null;parts=[];preferences=[];status='';});
    widget.changed?.call();
  }
  bool get manages=>ensembles.any((e)=>e['id']==selectedEnsemble&&e['owner_id']==db.auth.currentUser?.id)||memberships.any((m)=>m['ensemble_id']==selectedEnsemble&&['staff','director'].contains(m['member_type']));
  Map<String,String> logos={};
  bool ensembleGrid=true;
  String? selectionAccount;
  List<Map<String,dynamic>> ensembles=[], parts=[], memberships=[], preferences=[];
  @override
  void initState(){
    super.initState();
    if(!scottyCloudReady)return;
    authSubscription=db.auth.onAuthStateChange.listen((state){
      if(!mounted)return;
      if(state.event==AuthChangeEvent.signedOut){
        switchGroup();
        setState((){ensembles=[];parts=[];memberships=[];preferences=[];logos={};selectedEnsemble=null;selectionAccount=null;status='';});
      } else if(state.event==AuthChangeEvent.signedIn){
        if(selectionAccount!=db.auth.currentUser?.id){
          epoch++;choosing=true;
          setState((){ensembles=[];parts=[];memberships=[];preferences=[];logos={};selectedEnsemble=null;selectionAccount=null;status='';});
          widget.changed?.call();
        }
        if(busy){pendingRefresh=true;}else{refresh();}
      }
    },onError:(Object error){if(mounted)setState(()=>status='Sign-in could not finish. Please try again.');});
    if(db.auth.currentUser!=null){selectionAccount=db.auth.currentUser!.id;refresh();}
  }
  @override
  void dispose(){authSubscription?.cancel();email.dispose();password.dispose();invite.dispose();super.dispose();}
  Future<void> run(Future<void> Function() fn) async {
    if(busy || !mounted)return;
    setState((){busy=true;status='';});
    try{await fn();}
    on AuthException catch(e){if(mounted)await showActionError(context,e.code=='over_email_send_rate_limit'?'Email limit reached. Try Google sign-in or an existing confirmed account.':e);}
    catch(e){if(mounted)await showActionError(context,e);}
    finally{
      if(mounted){
        setState(()=>busy=false);
        if(pendingRefresh){pendingRefresh=false;if(db.auth.currentUser!=null)unawaited(refresh());}
      }
    }
  }
  Future<void> load({bool download=true}) async {
    final id=db.auth.currentUser?.id;
    if(id==null)return;
    final ticket=++epoch;
    bool current()=>mounted&&currentContext(db.auth.currentUser?.id,id,ticket,epoch);
    List<Map<String,dynamic>> e;
    try{
     e=await db.from('ensembles').select('id,name,owner_id').order('name').timeout(const Duration(seconds:8));
    }catch(_){
     final packs=await readOfflinePacks(signedInUser:id);
     if(!current())return;
     setState((){ensembles=[for(final p in packs)if(p.valid){'id':p.ensembleId,'name':p.name}];selectionAccount=id;selectedEnsemble=db.auth.currentUser!.isAnonymous&&ensembles.isNotEmpty ? ensembles.first['id'] : (ensembles.any((r)=>r['id']==selectedEnsemble) ? selectedEnsemble : null);status='Offline · Open downloaded music or offline performances';});
     widget.changed?.call();return;
    }
    if(!current())return;
    await bindOfflineAccount(id);
    final saved=await readSelectedEnsemble(id);
    final creator=!db.auth.currentUser!.isAnonymous&&await db.from('director_roles').select('role').eq('user_id',id).maybeSingle()!=null;
    final wanted=selectedEnsemble??(choosing?null:saved);
    final group=eligibleGroup(e,wanted,paired:db.auth.currentUser!.isAnonymous);
    final p=group==null?<Map<String,dynamic>>[]:await db.from('parts').select('id,ensemble_id,title,instrument,category,object_path').eq('ensemble_id',group).order('title');
    final m=await db.from('memberships').select('ensemble_id,instrument,instruments,member_type,device_mode,display_name').eq('user_id',id);
    final prefs=group==null?<Map<String,dynamic>>[]:await db.from('player_preferences').select('ensemble_id,default_part').eq('user_id',id).eq('ensemble_id',group);
    if(!current())return;
    final images=await readEnsembleLogos(db);
    final layout=await readEnsembleGrid(id);
    if(!current())return;setState((){ensembles=List<Map<String,dynamic>>.from(e);parts=List<Map<String,dynamic>>.from(p);memberships=List<Map<String,dynamic>>.from(m);preferences=List<Map<String,dynamic>>.from(prefs);logos=images;selectedEnsemble=group;recent=saved;canCreate=creator;ensembleGrid=layout;selectionAccount=id;});widget.changed?.call();
    if(db.auth.currentUser?.isAnonymous==true&&e.isEmpty){await clearOfflinePacks();if(mounted)setState(()=>status='Device pairing revoked or incomplete. Sign out and pair with a new code.');return;}
    if(!download)return;
    // Refresh downloaded repertoire on sign-in or explicit refresh; existing PDFs are reused.
    for(final ensemble in e.where((r)=>r["id"]==group)){if(!mounted||db.auth.currentUser?.id!=id)return;try{await prepareOfflinePack(db,ensemble['id'] as String,(s){if(current())setState(()=>status=s);});}catch(_){if(current())setState(()=>status='Some music could not be downloaded. Retry offline preparation before performance.');}}
  }
  List<String> defaultChoices(Map<String,dynamic> m){
    final assigned=List<String>.from(m['instruments'] as List);
    if(m['device_mode']!=null)return assigned.where((i)=>i!='All'&&i!='Score').toList();
    return {...assigned,...parts.where((p)=>p['ensemble_id']==m['ensemble_id']).map((p)=>p['instrument'] as String)}.where((i)=>i!='All'&&i!='Score').toList();
  }
  String? defaultPart(Map<String,dynamic> m){
    final choices=defaultChoices(m);
    for(final p in preferences.where((p)=>p['ensemble_id']==m['ensemble_id'])){
      final saved=p['default_part'] as String;
      if(choices.contains(saved))return saved;
    }
    return choices.isEmpty?null:choices.first;
  }
  Future<void> saveDefault(Map<String,dynamic> m,String? part)=>run(()async{
    if(part==null||!defaultChoices(m).contains(part))return;
    final user=db.auth.currentUser?.id;
    if(user==null)return;
    final existing=await db.from('player_preferences').select('default_part').eq('ensemble_id',m['ensemble_id']).eq('user_id',user).maybeSingle();
    if(existing==null){
      await db.from('player_preferences').insert({'ensemble_id':m['ensemble_id'],'user_id':user,'default_part':part});
    }else{
      await db.from('player_preferences').update({'default_part':part}).eq('ensemble_id',m['ensemble_id']).eq('user_id',user).select('default_part').single();
    }
    await load();
    if(mounted)setState(()=>status='Default performance part saved: $part');
  });
  Future<void> refresh()=>run(()=>load());
  Future<void> refreshEnsembles()=>run(()=>load(download:false));
  void selectEnsemble(String id){
    final user=db.auth.currentUser?.id;
    if(user==null||!ensembles.any((e)=>e['id']==id))return;
    setState((){selectedEnsemble=id;choosing=false;});widget.changed?.call();unawaited(saveSelectedEnsemble(user,id));unawaited(refresh());
  }
  Future<void> google()=>run(()async{
    final launched=await db.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo:scottyCallback,
      authScreenLaunchMode:LaunchMode.externalApplication,
      queryParams:{'prompt':'select_account'},
    );
    if(mounted && db.auth.currentUser==null)setState(()=>status=launched?'Finish signing in with Google in your browser, then return to Scotty.':'Could not open the browser. Try again.');
  });
  Future<void> auth(bool signup)=>run(()async{
    final address=email.text.trim();
    if(!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(address)){
      if(mounted)await showActionError(context,'Enter a valid email address first.');
      return;
    }
    if(password.text.isEmpty || (signup && password.text.length<6)){
      if(mounted)await showActionError(context,signup?'Create a password of at least six characters.':'Enter your password first.');
      return;
    }
    if(signup){
      final r=await db.auth.signUp(email:address,password:password.text);
      if(r.session==null){if(mounted)setState(()=>status='Check your email, confirm the account, then sign in.');return;}
    }else{await db.auth.signInWithPassword(email:address,password:password.text);}
    password.clear();
    await load();
  });
  Future<void> pairDevice()=>run(()async{
    final code=invite.text.trim();
    if(!RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(code))throw StateError('Paste the complete device pairing code.');
    try{await db.auth.signInAnonymously();}on AuthException catch(e){if(e.code=='anonymous_provider_disabled')throw StateError('Device pairing is not yet enabled by the Scotty administrator.');rethrow;}
    try{await db.rpc('scotty_pair_device',params:{'p_code':code});}
    catch(e){await db.auth.signOut(scope:SignOutScope.local);rethrow;}
    invite.clear();await load();
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Device paired.')));
  });
  Future<void> join()=>run(()async{
    final code=invite.text.trim();
    if(code.replaceAll(RegExp(r'[\s-]'),'').length==8){
      final group=await joinByCode(context,db,code);
      if(group==null||!mounted)return;
      choosing=false;selectedEnsemble=group;invite.clear();
      await saveSelectedEnsemble(db.auth.currentUser!.id,group);await load();return;
    }
    choosing=false;
    if(!RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(code)){
      if(mounted)await showActionError(context,'Paste the complete invitation code from your director.');
      return;
    }
    try {
      final joined=await db.rpc('redeem_scotty_invite',params:{'p_code':code});
      final user=db.auth.currentUser?.id;
      if(joined is String&&user!=null)await saveSelectedEnsemble(user,joined);
    } on PostgrestException catch(e) {
      if(e.code=='23505'){
        await load();
        if(mounted)setState(()=>status='You are already a member of this ensemble. Ask your director to change your instrument assignment if needed. The new invitation was not used.');
        return;
      }
      if(mounted)await showActionError(context,e);
      return;
    }
    invite.clear();
    await load();
    if(mounted){setState(()=>status='Ensemble joined.');ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Ensemble joined.')));}
  });
  Future<void> sectionReadiness(Map<String,dynamic> e) async{
    final id=db.auth.currentUser?.id;if(id==null)return;
    try{final rows=await db.from('player_readiness').select('downloaded_count,expires_at,following,last_seen').eq('ensemble_id',e['id']);
    if(!mounted||db.auth.currentUser?.id!=id)return;
    final ready=rows.where((r)=>(r['downloaded_count'] as num? ?? 0)>0&&(DateTime.tryParse(r['expires_at'] as String? ?? '')?.isAfter(DateTime.now())??false)).length;
    final following=rows.where((r)=>r['following']==true&&(DateTime.tryParse(r['last_seen'] as String? ?? '')?.isAfter(DateTime.now().subtract(const Duration(seconds:40)))??false)).length;
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Section readiness'),content:Text('$ready players report current downloads. $following following online recently. Only reported readiness is counted; offline-only players may not be visible.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));}catch(e){if(mounted)setState(()=>status=e.toString());}
  }
  Future<void> follow(Map<String,dynamic> e) async{
    final id=db.auth.currentUser?.id;
    if(id==null||joiningPerformance||!memberships.any((m)=>m['ensemble_id']==e['id']))return;
    joiningPerformance=true;
    try{
      selectEnsemble(e['id'] as String);
      final packs=await readOfflinePacks(signedInUser:id);
      if(!mounted||db.auth.currentUser?.id!=id)return;
      final pack=packs.where((p)=>p.ensembleId==e['id']&&!p.director).firstOrNull;
      if(pack==null){await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>LivePerformance(ensembleId:e['id'] as String,ensembleName:e['name'] as String)));return;}
      await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>OfflineLive(pack:pack)));
    }finally{joiningPerformance=false;}
  }
  @override
  Widget build(BuildContext context){
    if(!scottyCloudReady)return const Center(child:Padding(padding:EdgeInsets.all(24),child:Text('Cloud unavailable. Open offline performances to use downloaded music.')));
    final user=db.auth.currentUser;
    final theme=Theme.of(context);
    final e=ensembles.where((row)=>row['id']==selectedEnsemble).firstOrNull;
    return Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:840),
      child:ListView(padding:const EdgeInsets.fromLTRB(20,16,20,32),children:[
      if(user==null)...[
        const SizedBox(height:16),
        Text('Scotty',style:theme.textTheme.displayMedium?.copyWith(fontWeight:FontWeight.w900,color:theme.colorScheme.primary)),
        const SizedBox(height:12),
        Text('Every musician.\nOn the same page.',style:theme.textTheme.headlineLarge?.copyWith(fontWeight:FontWeight.w800)),
        const SizedBox(height:12),
        Text('Digital sheet music for ensembles, from the first rehearsal to the final performance.',style:theme.textTheme.bodyLarge),
        const SizedBox(height:28),
        if(busy)const LinearProgressIndicator(),
        if(status.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:12),child:Text(status)),
        FilledButton.icon(style:FilledButton.styleFrom(minimumSize:const Size.fromHeight(54)),
          onPressed:busy?null:google,icon:const Icon(Icons.login),label:const Text('Continue with Google')),
        const SizedBox(height:8),
        ExpansionTile(title:const Text('Sign in with email'),children:[
          TextField(controller:email,keyboardType:TextInputType.emailAddress,autocorrect:false,decoration:const InputDecoration(labelText:'Email')),
          TextField(controller:password,obscureText:true,enableSuggestions:false,autocorrect:false,decoration:const InputDecoration(labelText:'Password')),
          const SizedBox(height:12),
          FilledButton(onPressed:busy?null:()=>auth(false),child:const Text('Sign in')),
          TextButton(onPressed:busy?null:()=>auth(true),child:const Text('Create test account')),
        ]),
        const Divider(),
        ExpansionTile(leading:const Icon(Icons.tablet),title:const Text('Pair ensemble device'),subtitle:const Text('For shared tablets and loaners'),children:[
          TextField(controller:invite,autocorrect:false,enableSuggestions:false,decoration:const InputDecoration(labelText:'Device pairing code')),
          const SizedBox(height:12),
          FilledButton.tonal(onPressed:busy?null:pairDevice,child:const Text('Pair device')),
        ]),
      ]else...[
        Row(children:[Expanded(child:Text(e==null?'Choose ensemble':widget.settings!=null?'Settings':'Performance',style:theme.textTheme.headlineMedium?.copyWith(fontWeight:FontWeight.bold))),
          IconButton(tooltip:'Refresh assigned music',onPressed:busy?null:refresh,icon:const Icon(Icons.refresh))]),
        if(busy)const LinearProgressIndicator(),
        if(widget.settings==null&&e!=null)ActivePerformanceNotices(key:ValueKey((user.id,selectedEnsemble)),db:db,account:user.id,visible:widget.active,ensembles:ensembles.where((e)=>e["id"]==selectedEnsemble&&memberships.any((m)=>m['ensemble_id']==e['id'])).toList(),onJoin:(e)=>unawaited(follow(e))),
        if(status.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:12),child:Text(status)),
        if(e!=null)...[
          ListTile(title:Text(e['name']),trailing:user.isAnonymous?null:TextButton(onPressed:busy?null:switchGroup,child:const Text('Switch'))),
          for(final m in memberships.where((m)=>m['ensemble_id']==e['id']))...[
            Text('${m['member_type']} · '+(m['instruments'] as List).join(', '),style:theme.textTheme.titleMedium),
            if(widget.settings!=null&&m['device_mode']!='fixed'&&defaultChoices(m).isNotEmpty)
              Padding(padding:const EdgeInsets.symmetric(vertical:8),child:DropdownButtonFormField<String>(
                key:ValueKey("${e['id']}-${defaultPart(m)}-${defaultChoices(m).join('|')}"),
                initialValue:defaultPart(m),isExpanded:true,decoration:const InputDecoration(labelText:'Default performance part'),
                items:defaultChoices(m).map((i)=>DropdownMenuItem(value:i,child:Text(i))).toList(),
                onChanged:busy?null:(i)=>saveDefault(m,i))),
            if(m['member_type']=='section leader')OutlinedButton(onPressed:busy?null:()=>sectionReadiness(e),child:const Text('Section readiness')),
          ],
          if(widget.settings==null&&memberships.any((m)=>m['ensemble_id']==e['id']))
            FilledButton.icon(style:FilledButton.styleFrom(minimumSize:const Size.fromHeight(52)),
              onPressed:busy?null:()=>follow(e),icon:const Icon(Icons.sensors),label:const Text('Follow live performance')),
          if(widget.settings!=null)OutlinedButton.icon(onPressed:busy?null:()=>run(()=>prepareOfflinePack(db,e['id'] as String,(s){if(mounted)setState(()=>status=s);})),icon:const Icon(Icons.download),label:const Text('Prepare offline music')),
        ]else if(ensembles.isNotEmpty)...[
          for(final row in ensembles)Card(child:ListTile(leading:EnsembleLogo(name:row['name'],data:logos[row['id']],size:44),title:Text(row['name']),subtitle:recent==row['id']?const Text('Recent'):null,trailing:const Icon(Icons.chevron_right),onTap:busy?null:()=>selectEnsemble(row['id']))),
        ]else if(!busy)Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(children:[
          const Icon(Icons.groups_outlined,size:44),const SizedBox(height:8),Text('No ensembles yet',style:theme.textTheme.titleLarge),
          Text(user.isAnonymous?'Ask your director for a new pairing code if this device was revoked.':'Use an invitation code from your director to join an ensemble.',textAlign:TextAlign.center),
        ]))),
        if(e==null&&canCreate&&!user.isAnonymous)TextButton.icon(icon:const Icon(Icons.add),label:const Text('Create ensemble'),onPressed:busy?null:()=>run(()async{
          final fields=await editFields(context,'Create ensemble',['Ensemble name'],[''],limits:[120]);
          if(fields==null||fields.first.isEmpty||!mounted||user.id!=db.auth.currentUser?.id)return;
          final result=await db.from('ensembles').insert({'name':fields.first}).select('id').single();
          if(!mounted||user.id!=db.auth.currentUser?.id)return;
          selectedEnsemble=result['id'];choosing=false;
          await saveSelectedEnsemble(user.id,selectedEnsemble!);await load(download:false);
        })),
        if(e==null&&!user.isAnonymous)ExpansionTile(initiallyExpanded:ensembles.isEmpty,leading:const Icon(Icons.add_circle_outline),title:Text(ensembles.isEmpty?'Join ensemble':'Join another ensemble'),children:[
          TextField(controller:invite,autocorrect:false,enableSuggestions:false,decoration:const InputDecoration(labelText:'Ensemble or invitation code')),
          FilledButton(onPressed:busy?null:join,child:const Text('Join ensemble')),
        ]),
        if(widget.settings!=null)widget.settings!,
        if(e==null||widget.settings!=null)ExpansionTile(leading:const Icon(Icons.person_outline),title:Text(user.isAnonymous?'Paired device':'Account'),
          subtitle:Text(user.email??(user.isAnonymous?'Ensemble-owned device':'Signed in')),children:[
          TextButton(onPressed:busy?null:()=>run(()async{await clearOfflinePacks();await db.auth.signOut(scope:SignOutScope.local);if(mounted)setState((){ensembles=[];parts=[];memberships=[];preferences=[];logos={};selectedEnsemble=null;selectionAccount=null;});}),child:Text(user.isAnonymous?'Unpair on this device':'Sign out')),
        ]),
      ],
    ])));
  }
}
