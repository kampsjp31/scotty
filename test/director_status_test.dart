import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scotty/director_status.dart';

void main(){
 testWidgets('live indicator persists between tunes and stopping requires confirmation',(tester)async{
  var starts=0,stops=0;
  Widget panel(bool active)=>MaterialApp(home:Scaffold(body:ListView(children:[
   if(active)const DirectorStatus({'performance_name':'Concert','active':true}),
   PerformanceButton(active:active,start:(){starts++;},end:(){stops++;}),
  ])));
  await tester.pumpWidget(panel(false));
  await tester.tap(find.text('Start Performance'));
  expect(starts,1);
  await tester.pumpWidget(panel(true));
  expect(find.text('● LIVE'),findsOneWidget);
  expect(find.text('Waiting for a piece'),findsOneWidget);
  expect(find.text('Start Performance'),findsNothing);
  await tester.tap(find.text('End Performance'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Cancel'));
  await tester.pumpAndSettle();
  expect(stops,0);
  await tester.tap(find.text('End Performance'));
  await tester.pumpAndSettle();
  await tester.tap(find.descendant(of:find.byType(AlertDialog),matching:find.text('End Performance')));
  await tester.pumpAndSettle();
  expect(stops,1);
 });
}
