import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String actionErrorText(Object error){
 if(error is PostgrestException)return error.message;
 if(error is AuthException)return error.message;
 if(error is StateError)return error.message;
 return error.toString();
}
Future<void> showActionError(BuildContext context,Object error) async{
 if(!context.mounted)return;
 await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
  title:const Text('Could not complete action'),
  content:SingleChildScrollView(child:Text(actionErrorText(error))),
  actions:[FilledButton(onPressed:()=>Navigator.pop(ctx),child:const Text('OK'))],
 ));
}
