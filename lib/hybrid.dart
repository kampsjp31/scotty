import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const radio=MethodChannel('scotty/bluetooth');
final _uuidPattern=RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
String newCommandId(){
 final r=Random.secure(),b=List<int>.generate(16,(_)=>r.nextInt(256));b[6]=(b[6]&15)|64;b[8]=(b[8]&63)|128;
 return _uuidText(b);
}
String _uuidText(List<int> b){
 final h=b.map((x)=>x.toRadixString(16).padLeft(2,'0')).join();
 return '${h.substring(0,8)}-${h.substring(8,12)}-${h.substring(12,16)}-${h.substring(16,20)}-${h.substring(20)}';
}
List<int> _uuidBytes(String? id){
 if(id==null)return List.filled(16,0);
 if(!_uuidPattern.hasMatch(id))throw FormatException('Invalid command UUID');
 final h=id.replaceAll('-','');return List.generate(16,(i)=>int.parse(h.substring(i*2,i*2+2),radix:16));
}
String? _nullableUuid(List<int> b)=>b.every((x)=>x==0)?null:_uuidText(b);
String deviceKeyId(String key)=>sha256.convert(base64Decode(key)).toString().substring(0,16);
Future<String> registerDirectorDevice(SupabaseClient db,String ensemble,String account) async{
 final key=await radio.invokeMethod<String>('publicKey',account);
 if(key==null)throw StateError('Director device key unavailable.');
 final id=deviceKeyId(key);
 final found=await db.from('director_devices').select('key_id').eq('ensemble_id',ensemble).eq('key_id',id).maybeSingle();
 if(found==null)await db.from('director_devices').insert({'ensemble_id':ensemble,'user_id':account,'key_id':id,'public_key':key});
 return key;
}
class HybridState{
 final String ensemble,command,name;
 final String? song,next;
 final bool active;
 final int version;
 final int? page; // null = independent parts, 1-based = synchronized shared score
 const HybridState({required this.ensemble,required this.command,required this.name,required this.active,required this.version,this.song,this.next,this.page});
 factory HybridState.fromCloud(String ensemble,Map<String,dynamic> row)=>HybridState(ensemble:ensemble,command:row['command_id'] as String,name:row['performance_name'] as String? ?? 'Performance',active:row['active']==true,version:(row['sync_version'] as num).toInt(),song:row['song_id'] as String?,next:row['next_song_id'] as String?,page:(row['shared_page'] as num?)?.toInt());
 bool newerThan(HybridState? other)=>other==null||version>other.version;
 Map<String,dynamic> rpcArgs()=>{'p_ensemble':ensemble,'p_active':active,'p_song':song,'p_next':next,'p_name':name,'p_command':command,'p_version':version,'p_page':page};
}
/// Wire format v1: version byte, active byte, ensemble/current command/current
/// song/next song UUIDs, state revision, signed issue time, 8-byte key fingerprint,
/// bounded UTF-8 name, then ASN.1 ECDSA signature. No PII, credentials, or PDFs.
Future<Uint8List> signState(HybridState state,String account,String publicKey) async{
 final name=<int>[];
 for(final rune in state.name.runes){final c=utf8.encode(String.fromCharCode(rune));if(name.length+c.length>40)break;name.addAll(c);}
 final stamp=ByteData(16)..setInt64(0,state.version)..setInt64(8,DateTime.now().millisecondsSinceEpoch);
 final fingerprint=sha256.convert(base64Decode(publicKey)).bytes.take(8);
 if(state.page!=null&&(!state.active||state.song==null||state.page!<1||state.page!>65535))throw FormatException('Invalid shared score page');
 final page=state.page;
 final body=Uint8List.fromList([page==null?1:2,state.active?1:0,..._uuidBytes(state.ensemble),..._uuidBytes(state.command),..._uuidBytes(state.song),..._uuidBytes(state.next),...stamp.buffer.asUint8List(),...fingerprint,if(page!=null)...[page>>8,page&255],name.length,...name]);
 final sig=await radio.invokeMethod<Uint8List>('sign',{'account':account,'message':body});
 if(sig==null||sig.length<64||sig.length>80)throw StateError('Could not sign Bluetooth state.');
 return Uint8List.fromList([...body,...sig]);
}
Future<HybridState?> verifyState(Uint8List bytes,String ensemble,Map<String,String> keys) async{
 try{
  if(bytes.length<155||bytes.length>220||(bytes[0]!=1&&bytes[0]!=2)||bytes[1]>1)return null;
  if(_uuidText(bytes.sublist(2,18))!=ensemble)return null;
  final stamp=ByteData.sublistView(bytes,66,82),version=stamp.getInt64(0),issued=stamp.getInt64(8);
  final now=DateTime.now().millisecondsSinceEpoch;
  if(version<=0||(now-issued).abs()>90000||version>now+120000)return null;
  final id=bytes.sublist(82,90).map((b)=>b.toRadixString(16).padLeft(2,'0')).join(),key=keys[id];
  if(key==null||deviceKeyId(key)!=id)return null;
  final shared=bytes[0]==2;
  final page=shared?(bytes[90]<<8)|bytes[91]:null;
  final start=shared?93:91;
  final nameLen=bytes[start-1],end=start+nameLen;
  if(nameLen>40||bytes.length-end<64||bytes.length-end>80)return null;
  final body=Uint8List.sublistView(bytes,0,end),sig=Uint8List.sublistView(bytes,end);
  if(await radio.invokeMethod<bool>('verify',{'key':key,'message':body,'signature':sig})!=true)return null;
  final active=bytes[1]==1,song=_nullableUuid(bytes.sublist(34,50)),next=_nullableUuid(bytes.sublist(50,66));
  if(!active&&(song!=null||next!=null))return null;
  if(page!=null&&(page<1||!active||song==null))return null;
  return HybridState(ensemble:ensemble,command:_uuidText(bytes.sublist(18,34)),name:utf8.decode(bytes.sublist(start,end)),active:active,version:version,song:song,next:next,page:page);
 }catch(_){return null;}
}
Future<Map<String,String>> trustedDirectorKeys(SupabaseClient db,String ensemble) async{
 final rows=await db.from('director_devices').select('key_id,public_key').eq('ensemble_id',ensemble);
 return {for(final row in rows)row['key_id'] as String:row['public_key'] as String};
}
Future<bool> allowBluetooth(bool director) async=>await radio.invokeMethod<bool>('permission',director)==true;
