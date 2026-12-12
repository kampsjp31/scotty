import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:scotty/offline.dart';

void main(){
 test('Local host can call music and reject invalid sessions without cloud access',() async{
  final dir=await Directory.systemTemp.createTemp('scotty-offline-test');
  const ensemble='11111111-1111-4111-8111-111111111111',song='22222222-2222-4222-8222-222222222222';
  final pack=OfflinePack(dir,{'ensemble_id':ensemble,'name':'Test','director':true,'expires_at':DateTime.now().add(const Duration(days:1)).toIso8601String(),'parts':[]});
  final host=OfflineHost(pack);
  try{
   final codes=await host.start();
   expect(codes,isNotEmpty);
   final code=codes.first;
   final standby=await pollOfflineSession(code,ensemble);
   expect(standby['song'],isNull);
   host.call(song);
   final called=await pollOfflineSession(code,ensemble);
   expect(called['song'],song);expect(called['command'],1);
   host.call(song);
   expect((await pollOfflineSession(code,ensemble))['command'],2);
   final bits=code.split(':');bits[2]=List.filled(32,'0').join();
   await expectLater(pollOfflineSession(bits.join(':'),ensemble),throwsA(anything));
   await expectLater(pollOfflineSession(code,'33333333-3333-4333-8333-333333333333'),throwsA(anything));
   host.call(null);expect((await pollOfflineSession(code,ensemble))['song'],isNull);
  }finally{await host.close();await dir.delete(recursive:true);}
 });
 test('Offline file paths cannot escape their pack',(){
  final pack=OfflinePack(Directory('/tmp/pack'),{'expires_at':'2000-01-01T00:00:00Z'});
  expect(pack.valid,isFalse);expect(()=>pack.file('../secrets'),throwsStateError);
 });
}
