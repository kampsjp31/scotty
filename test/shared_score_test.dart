import 'package:scotty/director.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scotty/performance_display.dart';

void main(){
 test('director preview and prefetch choose the same score',(){
  final all=<String,dynamic>{'instrument':'All'};
  final score=<String,dynamic>{'instrument':'Score'};
  final individual=<String,dynamic>{'instrument':'Trumpet'};
  expect(directorScorePart([individual,all,score],shared:true),all);
  expect(directorScorePart([individual,all,score],shared:false),score);
  expect(directorScorePart([individual],shared:false),individual);
  expect(directorScorePart([individual],shared:true),isNull);
 });

 test('Synchronized mode selects only the explicitly shared full score',(){
  final score={'id':'director-score','instrument':'Score'};
  final shared={'id':'shared-score','instrument':'All'};
  final part={'id':'player-part','instrument':'Handbells'};
  expect(sharedScore([score,part]),isNull);
  expect(sharedScore([score,part,shared]),shared);
  expect(sharedScore([score,shared,{'id':'duplicate','instrument':'All'}]),isNull);
 });
}
