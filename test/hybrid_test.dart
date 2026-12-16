import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scotty/hybrid.dart';

void main(){
 TestWidgetsFlutterBinding.ensureInitialized();
 test('Versioned signed wire packet, wrong ensemble, altered payload and untrusted key',() async{
  const ensemble='11111111-1111-4111-8111-111111111111',song='22222222-2222-4222-8222-222222222222',next='33333333-3333-4333-8333-333333333333',command='44444444-4444-4444-8444-444444444444';
  final publicKey=base64Encode(List<int>.generate(90,(i)=>i)),keys={deviceKeyId(publicKey):publicKey};
  Uint8List mockSignature(Uint8List body)=>Uint8List.fromList([...sha256.convert(body).bytes,...sha256.convert(body).bytes]);
  final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(radio,(call) async{
   final args=call.arguments as Map;
   final body=args['message'] as Uint8List;
   if(call.method=='sign')return mockSignature(body);
   if(call.method=='verify')return base64Encode(mockSignature(body))==base64Encode(args['signature'] as Uint8List);
   return null;
  });
  try{
   final state=HybridState(ensemble:ensemble,command:command,name:'Spring Concert',active:true,version:DateTime.now().millisecondsSinceEpoch,song:song,next:next);
   final packet=await signState(state,ensemble,publicKey);
   expect(packet.length,lessThanOrEqualTo(220));
   final parsed=await verifyState(packet,ensemble,keys);
   expect(parsed?.song,song);expect(parsed?.next,next);expect(parsed?.command,command);expect(parsed?.name,'Spring Concert');
   expect(parsed?.newerThan(state),isFalse);
   expect(await verifyState(packet,next,keys),isNull);
   expect(await verifyState(packet,ensemble,{}),isNull);
   final damaged=Uint8List.fromList(packet);damaged[34]^=1;
   expect(await verifyState(damaged,ensemble,keys),isNull);
   expect(packet.first,1);expect(parsed?.page,isNull);
   final shared=HybridState(ensemble:ensemble,command:command,name:'Handbell concert',active:true,version:state.version+1,song:song,next:next,page:12);
   final sharedPacket=await signState(shared,ensemble,publicKey);
   expect(sharedPacket.first,2);expect(sharedPacket.length,lessThanOrEqualTo(220));
   final sharedParsed=await verifyState(sharedPacket,ensemble,keys);
   expect(sharedParsed?.page,12);expect(sharedParsed?.command,command);expect(sharedParsed?.newerThan(state),isTrue);
   expect(shared.rpcArgs()['p_page'],12);
   expect(HybridState.fromCloud(ensemble,{'command_id':command,'active':true,'sync_version':shared.version,'song_id':song,'shared_page':12}).page,12);
   final alteredPage=Uint8List.fromList(sharedPacket);alteredPage[91]^=1;
   expect(await verifyState(alteredPage,ensemble,keys),isNull);
   final invalid=HybridState(ensemble:ensemble,command:command,name:'Invalid',active:true,version:state.version,song:song,page:0);
   await expectLater(signState(invalid,ensemble,publicKey),throwsFormatException);
  }finally{messenger.setMockMethodCallHandler(radio,null);}
 });
 test('UUIDs and ordering',(){
  final id=newCommandId();expect(id.length,36);
  final s=HybridState(ensemble:id,command:id,name:'Test',active:true,version:5);
  final t=HybridState(ensemble:id,command:id,name:'Test',active:true,version:6);
  expect(s.newerThan(t),isFalse);expect(t.newerThan(s),isTrue);
 });
}
