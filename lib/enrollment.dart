import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

bool possibleDuplicate(Map row, Iterable<Map> members){
 String norm(Object? v)=>(v??'').toString().trim().toLowerCase().replaceAll(RegExp(r'\s+'),' ');
 return row['device_mode']==null && members.any((m)=>m['user_id']!=row['user_id']&&m['device_mode']==null&&['display_name','email'].any((key)=>norm(row[key]).isNotEmpty&&norm(m[key])==norm(row[key])));
}
Future<String?> joinByCode(BuildContext context,SupabaseClient db,String code)async{
 Future<Map> request([String? choice,String? name])async{
  final r=await db.rpc('join_ensemble',params:{'token':code,'choice':choice,'player':name}) as Map;
  if(r['error']!=null)throw StateError(r['error']);
  return r;
 }
 final preview=await request();
 if(!context.mounted)return null;
 String? part;
 String name=db.auth.currentUser?.userMetadata?['full_name']??'';
 final accepted=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
 title:Text(preview['name']),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
 TextFormField(initialValue:name,maxLength:200,decoration:const InputDecoration(labelText:'Your name'),onChanged:(v)=>update(()=>name=v)),
 DropdownButtonFormField<String>(isExpanded:true,decoration:const InputDecoration(labelText:'Instrument'),items:[for(final v in preview['choices'])DropdownMenuItem<String>(value:v,child:Text(v))],onChanged:(v)=>update(()=>part=v)),
 ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:name.trim().isEmpty||part==null?null:()=>Navigator.pop(ctx,true),child:const Text('Join'))])));
 if(accepted!=true)return null;
 return (await request(part,name))['id'] as String;
}
Future<void> enrollmentSettings(BuildContext context,SupabaseClient db,String id)async{
 Future<Map> rpc(String action,[String? value,String? uid])async=>await db.rpc('manage_enrollment',params:{'e':id,'action':action,'restore_id':uid,'options':value?.split('\n').map((v)=>v.trim()).where((v)=>v.isNotEmpty).toSet().toList()}) as Map;
 var data=await rpc('read');
 while(context.mounted){
  var choices=(data['choices'] as List).join('\n');
  final action=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Ensemble code'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
   if(data['enabled'])ListTile(title:SelectableText(data['code']),trailing:IconButton(tooltip:'Copy code',icon:const Icon(Icons.copy),onPressed:()=>Clipboard.setData(ClipboardData(text:data['code']))))else const Text('Enrollment closed'),
   TextFormField(initialValue:choices,minLines:3,maxLines:8,onChanged:(v)=>choices=v,decoration:const InputDecoration(labelText:'One instrument per line')),
   for(final p in data['removed'])TextButton(onPressed:()=>Navigator.pop(ctx,p['id']),child:Text('Allow ${p["name"]} to rejoin')),
  ])),actions:[
   TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Done')),
   if(data['enabled'])TextButton(onPressed:()=>Navigator.pop(ctx,'close'),child:const Text('Close enrollment')),
   if(data['code']!=null)TextButton(onPressed:()=>Navigator.pop(ctx,'rotate'),child:const Text('Replace code and open')),
   FilledButton(onPressed:()=>Navigator.pop(ctx,'save'),child:const Text('Save and open'))]));
  if(action==null)return;
  data=action.length==36?await rpc('restore',null,action):await rpc(action,choices);
 }
}
