import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const scottyUrl='https://juxbjkgyitqimwqswbxj.supabase.co';
const scottyKey='sb_publishable_dq1qXfDOnRhhdC7icUGoqw_3eDLd8yt';
bool scottyCloudReady=false;

class CloudScreen extends StatefulWidget {
  const CloudScreen({super.key});
  @override
  State<CloudScreen> createState()=>_CloudScreenState();
}
class _CloudScreenState extends State<CloudScreen> {
  final email=TextEditingController(), password=TextEditingController(), invite=TextEditingController();
  SupabaseClient get db=>Supabase.instance.client;
  bool busy=false;
  String status='';
  List<Map<String,dynamic>> ensembles=[], parts=[];
  @override
  void initState(){super.initState(); if(scottyCloudReady && db.auth.currentUser!=null){refresh();}}
  @override
  void dispose(){email.dispose();password.dispose();invite.dispose();super.dispose();}
  Future<void> run(Future<void> Function() fn) async {
    if(busy)return;
    setState((){busy=true;status='';});
    try{await fn();}on AuthException catch(e){if(mounted)setState(()=>status=e.code=='over_email_send_rate_limit'?'Email limit reached. Try again later or sign in with an existing confirmed account.':e.message);}catch(e){if(mounted)setState(()=>status=e.toString());}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> load() async {
    ensembles=[];parts=[];
    if(db.auth.currentUser==null)return;
    final e=await db.from('ensembles').select('id,name').order('name');
    final p=await db.from('parts').select('id,ensemble_id,title,instrument,category,object_path').order('title');
    if(mounted)setState((){ensembles=List<Map<String,dynamic>>.from(e);parts=List<Map<String,dynamic>>.from(p);});
  }
  Future<void> refresh()=>run(load);
  Future<void> auth(bool signup)=>run(()async{
    final address=email.text.trim();
    if(!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+
      if(r.session==null){if(mounted)setState(()=>status='Check your email, confirm the account, then sign in.');return;}
    }else{await db.auth.signInWithPassword(email:address,password:password.text);}
    password.clear();
    await load();
  });
  Future<void> open(Map<String,dynamic> p)=>run(()async{
    final bytes=await db.storage.from('scotty-music').download(p['object_path'] as String);
    if(!mounted)return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>Scaffold(
      appBar:AppBar(title:Text(p['title'] as String)),
      body:PdfViewer.data(bytes,sourceName:p['id'] as String),
    )));
  });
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
        const Text('Sign in or create a separate student test account first. The invitation code field appears after sign-in.'),
        TextField(controller:email,keyboardType:TextInputType.emailAddress,autocorrect:false,decoration:const InputDecoration(labelText:'Email')),
        TextField(controller:password,obscureText:true,enableSuggestions:false,autocorrect:false,decoration:const InputDecoration(labelText:'Password')),
        const SizedBox(height:16),
        FilledButton(onPressed:busy?null:()=>auth(false),child:const Text('Sign in')),
        OutlinedButton(onPressed:busy?null:()=>auth(true),child:const Text('Create test account')),
      ]else...[
        Text(user.email??'Signed in'),
        TextButton(onPressed:busy?null:()=>run(()async{await db.auth.signOut();if(mounted)setState((){ensembles=[];parts=[];});}),child:const Text('Sign out')),
        TextField(controller:invite,autocorrect:false,decoration:const InputDecoration(labelText:'Invitation code')),
        FilledButton(onPressed:busy?null:()=>run(()async{await db.rpc('redeem_scotty_invite',params:{'p_code':invite.text.trim()});invite.clear();await load();}),child:const Text('Join ensemble')),
        OutlinedButton.icon(onPressed:busy?null:refresh,icon:const Icon(Icons.refresh),label:const Text('Refresh assigned music')),
        const Text('Cloud music requires an internet connection in this version.'),
        if(ensembles.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('No ensembles yet. Ask your director for an invitation.')),
        for(final e in ensembles)...[
          const SizedBox(height:20),
          Text(e['name'] as String,style:Theme.of(context).textTheme.titleLarge),
          for(final p in parts.where((p)=>p['ensemble_id']==e['id']))
            Card(child:ListTile(leading:const Icon(Icons.picture_as_pdf),title:Text(p['title'] as String),subtitle:Text("${p['instrument']} • ${p['category']}"),onTap:busy?null:()=>open(p))),
        ],
      ],
    ]);
  }
}
).hasMatch(address)){
      if(mounted)setState(()=>status='Enter a valid email address first.');
      return;
    }
    if(password.text.isEmpty || (signup && password.text.length<6)){
      if(mounted)setState(()=>status=signup?'Create a password of at least six characters.':'Enter your password first.');
      return;
    }
    if(signup){
      final r=await db.auth.signUp(email:address,password:password.text);
      if(r.session==null){if(mounted)setState(()=>status='Check your email, confirm the account, then sign in.');return;}
    }else{await db.auth.signInWithPassword(email:email.text.trim(),password:password.text);}
    password.clear();
    await load();
  });
  Future<void> open(Map<String,dynamic> p)=>run(()async{
    final bytes=await db.storage.from('scotty-music').download(p['object_path'] as String);
    if(!mounted)return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>Scaffold(
      appBar:AppBar(title:Text(p['title'] as String)),
      body:PdfViewer.data(bytes,sourceName:p['id'] as String),
    )));
  });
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
        TextField(controller:email,keyboardType:TextInputType.emailAddress,autocorrect:false,decoration:const InputDecoration(labelText:'Email')),
        TextField(controller:password,obscureText:true,decoration:const InputDecoration(labelText:'Password')),
        const SizedBox(height:16),
        FilledButton(onPressed:busy?null:()=>auth(false),child:const Text('Sign in')),
        OutlinedButton(onPressed:busy?null:()=>auth(true),child:const Text('Create test account')),
      ]else...[
        Text(user.email??'Signed in'),
        TextButton(onPressed:busy?null:()=>run(()async{await db.auth.signOut();if(mounted)setState((){ensembles=[];parts=[];});}),child:const Text('Sign out')),
        TextField(controller:invite,autocorrect:false,decoration:const InputDecoration(labelText:'Invitation code')),
        FilledButton(onPressed:busy?null:()=>run(()async{await db.rpc('redeem_scotty_invite',params:{'p_code':invite.text.trim()});invite.clear();await load();}),child:const Text('Join ensemble')),
        OutlinedButton.icon(onPressed:busy?null:refresh,icon:const Icon(Icons.refresh),label:const Text('Refresh assigned music')),
        const Text('Cloud music requires an internet connection in this version.'),
        if(ensembles.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('No ensembles yet. Ask your director for an invitation.')),
        for(final e in ensembles)...[
          const SizedBox(height:20),
          Text(e['name'] as String,style:Theme.of(context).textTheme.titleLarge),
          for(final p in parts.where((p)=>p['ensemble_id']==e['id']))
            Card(child:ListTile(leading:const Icon(Icons.picture_as_pdf),title:Text(p['title'] as String),subtitle:Text("${p['instrument']} • ${p['category']}"),onTap:busy?null:()=>open(p))),
        ],
      ],
    ]);
  }
}
