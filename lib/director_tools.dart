import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'edit_fields.dart';

import 'action_feedback.dart';

class SetlistEditor extends StatefulWidget{
 final List<Map<String,dynamic>> songs,entries;
 final bool Function(String) canShare;
 final String name;
 final bool named;
 const SetlistEditor({super.key,required this.songs,required this.entries,required this.canShare,this.name='',this.named=true});
 @override State<SetlistEditor> createState()=>_SetlistEditorState();
}
class _SetlistEditorState extends State<SetlistEditor>{
 late final entries=widget.entries.map((e)=>Map<String,dynamic>.from(e)).toList();
 late final name=TextEditingController(text:widget.name);
 String? song;
 bool shared=false;
 @override void dispose(){name.dispose();super.dispose();}
 String title(String id)=>widget.songs.where((s)=>s['id']==id).firstOrNull?['title'] as String? ?? 'Missing piece';
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.named?'Edit setlist':'Upcoming queue'),actions:[TextButton(onPressed:(!widget.named||name.text.trim().isNotEmpty)?()=>Navigator.pop(context,{'name':name.text.trim(),'entries':entries}):null,child:const Text('Save'))]),body:Column(children:[
 if(widget.named)Padding(padding:const EdgeInsets.all(12),child:TextField(controller:name,maxLength:120,onChanged:(_)=>setState((){}),decoration:const InputDecoration(labelText:'Setlist name'))),
 Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:DropdownButtonFormField<String>(isExpanded:true,initialValue:song,decoration:const InputDecoration(labelText:'Add a piece'),items:widget.songs.map((s)=>DropdownMenuItem(value:s['id'] as String,child:Text(s['title'] as String,overflow:TextOverflow.ellipsis))).toList(),onChanged:(v)=>setState((){song=v;shared=false;}))),
 SwitchListTile(title:const Text('Synchronized score'),value:shared,onChanged:song!=null&&widget.canShare(song!)?(v)=>setState(()=>shared=v):null),
 FilledButton.icon(onPressed:song==null||entries.length>=300?null:()=>setState(()=>entries.add({'song_id':song,'shared':shared})),icon:const Icon(Icons.add),label:const Text('Add to end')),
 Expanded(child:ReorderableListView.builder(itemCount:entries.length,onReorder:(oldIndex,newIndex)=>setState((){if(newIndex>oldIndex)newIndex--;entries.insert(newIndex,entries.removeAt(oldIndex));}),itemBuilder:(context,i){final e=entries[i];final id=e['song_id'] as String;return ListTile(key:ObjectKey(e),title:Text(title(id)),subtitle:TextButton(onPressed:widget.canShare(id)?()=>setState(()=>e['shared']=e['shared']!=true):null,child:Text(e['shared']==true?'Synchronized score':'Individual parts')),leading:IconButton(tooltip:'Remove piece',onPressed:()=>setState(()=>entries.removeAt(i)),icon:const Icon(Icons.close)));})),
 ]));
}

class AdministrationScreen extends StatefulWidget{
 final SupabaseClient db;
 final bool owner;
 const AdministrationScreen({super.key,required this.db,required this.owner});
 @override State<AdministrationScreen> createState()=>_AdministrationScreenState();
}
class _AdministrationScreenState extends State<AdministrationScreen>{
 List<Map<String,dynamic>> rows=[];
 bool busy=false;
 @override void initState(){super.initState();run(load);}
 Future<void> load() async{final result=await widget.db.rpc('scotty_account_directory');if(mounted)setState(()=>rows=List<Map<String,dynamic>>.from(result as List));}
 Future<void> run(Future<void> Function() fn) async{if(busy)return;setState(()=>busy=true);try{await fn();}catch(e){if(mounted)await showActionError(context,e);}finally{if(mounted)setState(()=>busy=false);}}
 Future<void> change(String action,[String? email]) async{
  final address=email??(await editFields(context,action,['Verified email'],[''],limits:[320]))?.first;
  if(address==null||address.trim().isEmpty||!mounted)return;
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(action),content:Text(address),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm'))]));
  if(ok!=true)return;
  await widget.db.rpc(action.contains('administrator')?'scotty_set_admin':'set_scotty_director',params:{'p_email':address,if(action.contains('administrator'))'p_promote':action=='Appoint administrator' else 'p_approve':action=='Approve director'});
  await load();
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Administration')),body:ListView(padding:const EdgeInsets.all(16),children:[
 if(busy)const LinearProgressIndicator(),
 Wrap(spacing:8,children:[FilledButton.icon(onPressed:busy?null:()=>run(()=>change('Approve director')),icon:const Icon(Icons.person_add),label:const Text('Approve director')),if(widget.owner)OutlinedButton(onPressed:busy?null:()=>run(()=>change('Appoint administrator')),child:const Text('Appoint administrator'))]),
 const SizedBox(height:12),const Text('Approved accounts'),
 for(final r in rows)Card(child:ListTile(title:Text((r['display_name']??r['email']??'Account') as String),subtitle:Text("${r['email']} · ${r['role']}"),trailing:r['role']=='owner'||r['role']=='administrator'&&!widget.owner?const Icon(Icons.lock):PopupMenuButton<String>(enabled:!busy,onSelected:(action)=>run(()=>change(action,r['email'] as String)),itemBuilder:(_)=>[
 if(r['role']=='director')const PopupMenuItem(value:'Revoke director',child:Text('Revoke director')),
 if(widget.owner&&r['role']=='director')const PopupMenuItem(value:'Appoint administrator',child:Text('Appoint administrator')),
 if(widget.owner&&r['role']=='administrator')const PopupMenuItem(value:'Remove administrator',child:Text('Remove administrator')),
 ]))),
 ]));
}
class DevicePairingsScreen extends StatefulWidget{
 final SupabaseClient db;
 final String ensemble;
 const DevicePairingsScreen({super.key,required this.db,required this.ensemble});
 @override State<DevicePairingsScreen> createState()=>_DevicePairingsScreenState();
}
class _DevicePairingsScreenState extends State<DevicePairingsScreen>{
 List<Map<String,dynamic>> devices=[],codes=[];
 bool busy=false, polling=false;
 int loadEpoch=0;
 Timer? timer;
 late final account=widget.db.auth.currentUser?.id;
 @override void initState(){super.initState();run(load);timer=Timer.periodic(const Duration(seconds:5),(_)=>unawaited(poll()));}
 @override void dispose(){timer?.cancel();super.dispose();}
 Future<void> poll() async{
  if(!mounted||busy||polling||ModalRoute.of(context)?.isCurrent!=true||
    WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed)return;
  polling=true;
  try{await load();}catch(_){}finally{polling=false;}
 }
 Future<void> load() async{
  if(account==null||widget.db.auth.currentUser?.id!=account)return;
  final token=++loadEpoch;
  final d=await widget.db.from('memberships').select('user_id,display_name,instruments,device_mode').eq('ensemble_id',widget.ensemble).not('device_mode','is',null);
  final c=await widget.db.from('device_pairings').select().eq('ensemble_id',widget.ensemble);
  if(mounted&&token==loadEpoch&&widget.db.auth.currentUser?.id==account)setState((){devices=List<Map<String,dynamic>>.from(d);codes=List<Map<String,dynamic>>.from(c);});
 }
 Future<void> run(Future<void> Function() fn) async{if(busy)return;setState(()=>busy=true);try{await fn();}catch(e){if(mounted)await showActionError(context,e);}finally{if(mounted)setState(()=>busy=false);}}
 Future<void> create(String mode) async{
  final f=await editFields(context,'Pair $mode device',['Device name','Authorized part labels (semicolon separated)'],['',''],limits:[120,2000]);if(f==null)return;
  final labels=f[1].split(';').map((v)=>v.trim()).where((v)=>v.isNotEmpty).toSet().toList();
  if(f[0].trim().isEmpty||labels.isEmpty||labels.length>20||labels.any((v)=>v.length>100)||mode=='fixed'&&labels.length!=1)throw StateError('Name the device. Fixed devices need one part; loaners need 1–20 authorized parts.');
  await widget.db.from('device_pairings').insert({'ensemble_id':widget.ensemble,'device_name':f[0],'device_mode':mode,'instruments':labels});
  await load();
 }
 Future<void> revoke(Map<String,dynamic> d,bool paired) async{
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Revoke device access?'),content:const Text('The device will need a new pairing code to rejoin. Offline copies may remain until their authorization expires.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Revoke'))]));
  if(ok!=true)return;
  await widget.db.from(paired?'memberships':'device_pairings').delete().eq('ensemble_id',widget.ensemble).eq(paired?'user_id':'code',d[paired?'user_id':'code']);
  await load();
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Ensemble devices'),actions:[IconButton(tooltip:'Refresh devices',onPressed:busy?null:()=>run(load),icon:const Icon(Icons.refresh))]),body:ListView(padding:const EdgeInsets.all(16),children:[
 if(busy)const LinearProgressIndicator(),
 Wrap(spacing:8,children:[FilledButton(onPressed:busy?null:()=>run(()=>create('fixed')),child:const Text('Pair fixed device')),OutlinedButton(onPressed:busy?null:()=>run(()=>create('loaner')),child:const Text('Pair loaner'))]),
 const Text('Paired devices'),
 for(final d in devices)ListTile(title:Text(d['display_name'] as String),subtitle:Text("${d['device_mode']} · ${(d['instruments'] as List).join(', ')}"),trailing:IconButton(tooltip:'Revoke device',onPressed:busy?null:()=>run(()=>revoke(d,true)),icon:const Icon(Icons.delete_outline))),
 const Text('One-time codes (expire in 1 hour)'),
 for(final c in codes.where((c)=>DateTime.tryParse(c['expires_at'] as String? ?? '')?.isAfter(DateTime.now())==true))ListTile(title:Text(c['device_name'] as String),subtitle:SelectableText(c['code'] as String),trailing:Wrap(children:[IconButton(tooltip:'Copy code',onPressed:()=>Clipboard.setData(ClipboardData(text:c['code'] as String)),icon:const Icon(Icons.copy)),IconButton(tooltip:'Revoke code',onPressed:busy?null:()=>run(()=>revoke(c,false)),icon:const Icon(Icons.delete_outline))])),
 ]));
}

