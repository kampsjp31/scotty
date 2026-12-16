import 'package:flutter_test/flutter_test.dart';
import 'package:scotty/performance_display.dart';

void main(){
 test('Synchronized mode selects only the explicitly shared full score',(){
  final score={'id':'director-score','instrument':'Score'};
  final shared={'id':'shared-score','instrument':'All'};
  final part={'id':'player-part','instrument':'Handbells'};
  expect(sharedScore([score,part]),isNull);
  expect(sharedScore([score,part,shared]),shared);
  expect(sharedScore([score,shared,{'id':'duplicate','instrument':'All'}]),isNull);
 });
}
