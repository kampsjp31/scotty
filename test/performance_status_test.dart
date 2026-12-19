import 'package:flutter_test/flutter_test.dart';
import 'package:scotty/performance_display.dart';
import 'package:scotty/performance_status.dart';

void main(){
 test('cache prioritizes current and next, then reverse and second next',(){
  expect(preparedPageNumbers(1,10),[1,2,3]);
  expect(preparedPageNumbers(5,10),[5,6,4,7]);
  expect(preparedPageNumbers(10,10),[10,9]);
  expect(preparedPageNumbers(1,1),[1]);
 });
 test('out-of-order cloud updates cannot undo the latest turn',(){
  final current={'sync_version':42,'shared_page':4};
  expect(isNewerPerformance({'sync_version':41,'shared_page':3},current),false);
  expect(isNewerPerformance({'sync_version':42,'shared_page':4},current),false);
  expect(isNewerPerformance({'sync_version':43,'shared_page':3},current),true);
 });
 test('following status must be recent and explicitly following',(){
  final now=DateTime.utc(2026,12,18,18);
  Map<String,dynamic> row(int seconds,bool following)=>{'last_seen':now.subtract(Duration(seconds:seconds)).toIso8601String(),'following':following};
  expect(recentlyFollowing(row(12,true),now),true);
  expect(recentlyFollowing(row(40,true),now),false);
  expect(recentlyFollowing(row(0,false),now),false);
  expect(recentlyFollowing(null,now),false);
 });
}
