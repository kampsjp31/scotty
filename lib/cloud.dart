import 'action_feedback.dart';
import 'dart:async';
import 'live_performance.dart';
import 'offline.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const scottyUrl='https://juxbjkgyitqimwqswbxj.supabase.co';
const scottyKey='sb_publishable_dq1qXfDOnRhhdC7icUGoqw_3eDLd8yt';
const scottyCallback='com.scottyapp.scotty://login-callback';
bool scottyCloudReady=false;

class CloudScreen extends StatefulWidget {
  const CloudScreen({super.key});
  @override
  State<CloudScreen> createState()=>_CloudScreenState();
}
class _CloudScreenState extends State<CloudScreen> {
  final email=TextEditingController(), password=TextEditingController(), invite=TextEditingController();
  SupabaseClient get db=>Supabase.instance.client;
  StreamSubscription<AuthState>? authSubscription;
  bool busy=false, pendingRefresh=false;
  String status='';
  List<Map<String,dynamic>> ensembles=[], parts=[], memberships=[], preferences=[];
  @override
  void initState(){
    super.initState();
    if(!scottyCloudReady)return;
    authSubscription=db.auth.onAuthStateChange.listen((state){
      if(!mounted)return;
      if(state.event==AuthChangeEvent.signedOut){
        setState((){ensembles=[];parts=[];memberships=[];preferences=[];status='';});
      } else if(state.event==AuthChangeEvent.signedIn){
        if(busy){pendingRefresh=true;}else{refresh();}
      }
    },onError:(Object error){if(mounted)setState(()=>status='Sign-in could not finish. Please try again.');});
    if(db.auth.currentUser!=null)refresh();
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
  Future<void> load() async {
    final id=db.auth.currentUser?.id;
    if(id==null)return;
    final e=await db.from('ensembles').select('id,name,owner_id').order('name');
    if(db.auth.currentUser?.id==id)await bindOfflineAccount(id);
    final p=await db.from('parts').select('id,ensemble_id,title,instrument,category,object_path').order('title');
    final m=await db.from('memberships').select('ensemble_id,instrument,instruments,member_type,device_mode,display_name').eq('user_id',id);
    final prefs=await db.from('player_preferences').select('ensemble_id,default_part').eq('user_id',id);
    if(mounted && db.auth.currentUser?.id==id)setState((){ensembles=List<Map<String,dynamic>>.from(e);parts=List<Map<String,dynamic>>.from(p);memberships=List<Map<String,dynamic>>.from(m);preferences=List<Map<String,dynamic>>.from(prefs);});
    if(db.auth.currentUser?.isAnonymous==true&&e.isEmpty){await clearOfflinePacks();if(mounted)setState(()=>status='Device pairing revoked or incomplete. Sign out and pair with a new code.');return;}
    // Refresh downloaded repertoire on sign-in or explicit refresh; existing PDFs are reused.
    for(final ensemble in e){if(!mounted||db.auth.currentUser?.id!=id)return;try{await prepareOfflinePack(db,ensemble['id'] as String,(s){if(mounted)setState(()=>status=s);});}catch(_){if(mounted)setState(()=>status='Some music could not be downloaded. Retry offline preparation before performance.');}}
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
  Future<void> refresh()=>run(load);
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
    if(!RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(code)){
      if(mounted)await showActionError(context,'Paste the complete invitation code from your director.');
      return;
    }
    try {
      await db.rpc('redeem_scotty_invite',params:{'p_code':code});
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
    if(id==null)return;
    final packs=await readOfflinePacks(signedInUser:id);
    if(!mounted||db.auth.currentUser?.id!=id)return;
    final pack=packs.where((p)=>p.ensembleId==e['id']&&!p.director).firstOrNull;
    if(pack==null){await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>LivePerformance(ensembleId:e['id'] as String,ensembleName:e['name'] as String)));return;}
    await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>OfflineLive(pack:pack)));
  }
  @override
  Widget build(BuildContext context){
    if(!scottyCloudReady)return const Center(child:Padding(padding:EdgeInsets.all(24),child:Text('Cloud initialization unavailable. Your local music still works. Reopen Scotty to retry.')));
    final user=db.auth.currentUser;
    return ListView(padding:const EdgeInsets.all(16),children:[
      Text('Ensembles',style:Theme.of(context).textTheme.headlineMedium),
      const Text('Cloud pilot • Test accounts and original music only'),
      if(busy)const LinearProgressIndicator(),
      if(status.isNotEmpty)Padding(padding:const EdgeInsets.all(12),child:Text(status)),
      if(user==null)...[
        const Text('Sign in with your own account. Your director gives you an invitation code after sign-in.'),
        const SizedBox(height:12),
        FilledButton(onPressed:busy?null:google,child:const Text('Continue with Google')),
        const SizedBox(height:12),
        const Text('Or use an existing email and password'),
        TextField(controller:email,keyboardType:TextInputType.emailAddress,autocorrect:false,decoration:const InputDecoration(labelText:'Email')),
        TextField(controller:password,obscureText:true,enableSuggestions:false,autocorrect:false,decoration:const InputDecoration(labelText:'Password')),
        const SizedBox(height:16),
        OutlinedButton(onPressed:busy?null:()=>auth(false),child:const Text('Sign in')),
        TextButton(onPressed:busy?null:()=>auth(true),child:const Text('Create test account by email')),
        const Divider(),
        const Text('Ensemble-owned tablet or loaner'),
        TextField(controller:invite,autocorrect:false,enableSuggestions:false,decoration:const InputDecoration(labelText:'Device pairing code')),
        FilledButton.tonal(onPressed:busy?null:pairDevice,child:const Text('Pair ensemble device')),
      ]else...[
        Text(user.email??(user.isAnonymous?'Paired ensemble device':'Signed in')),
        TextButton(onPressed:busy?null:()=>run(()async{await clearOfflinePacks();await db.auth.signOut(scope:SignOutScope.local);if(mounted)setState((){ensembles=[];parts=[];memberships=[];preferences=[];});}),child:Text(user.isAnonymous?'Unpair on this device':'Sign out')),
        if(!user.isAnonymous)...[TextField(controller:invite,autocorrect:false,enableSuggestions:false,decoration:const InputDecoration(labelText:'Invitation code')),
        FilledButton(onPressed:busy?null:join,child:const Text('Join ensemble'))],
        OutlinedButton.icon(onPressed:busy?null:refresh,icon:const Icon(Icons.refresh),label:const Text('Refresh assigned music')),
        const Text('Authorized music downloads automatically on refresh. Find downloaded parts in My Music. Packs are valid for seven days; refresh before a performance.'),
        if(ensembles.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('No ensembles yet. Ask your director for an invitation.')),
        for(final e in ensembles)...[
          const SizedBox(height:20),
          Text(e['name'] as String,style:Theme.of(context).textTheme.titleLarge),
          OutlinedButton.icon(onPressed:busy?null:()=>run(()=>prepareOfflinePack(db,e['id'] as String,(s){if(mounted)setState(()=>status=s);})),icon:const Icon(Icons.download),label:const Text('Prepare offline music')),
          for(final m in memberships.where((m)=>m['ensemble_id']==e['id']))...[
            Text('${m['member_type']} · Assigned: '+(m['instruments'] as List).join(', ')),
            if(m['member_type']=='section leader')OutlinedButton(onPressed:busy?null:()=>sectionReadiness(e),child:const Text('Section readiness')),
            if(defaultChoices(m).isNotEmpty&&m['device_mode']!='fixed') DropdownButtonFormField<String>(
              key:ValueKey("${e['id']}-${defaultPart(m)}-${defaultChoices(m).join('|')}"),
              initialValue:defaultPart(m),isExpanded:true,
              decoration:const InputDecoration(labelText:'Default performance part'),
              items:defaultChoices(m).map((i)=>DropdownMenuItem<String>(value:i,child:Text(i))).toList(),
              onChanged:busy?null:(i)=>saveDefault(m,i),
            ),
            if(m['device_mode']!='fixed')const Text('Choose your usual part. You can switch to another authorized part during a live song.'),
          ],
          if(memberships.any((m)=>m['ensemble_id']==e['id']))
            FilledButton.icon(onPressed:busy?null:()=>follow(e),icon:const Icon(Icons.sensors),label:const Text('Follow live performance')),

        ],
      ],
    ]);
  }
}

