import 'package:scotty/cloud.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scotty/performance_display.dart';
import 'package:scotty/enrollment.dart';

void main(){
 test('Selection uses stable IDs, rejects stale sessions and respects pairing',(){
  final rows=[{'id':'a','name':'Band','role':'director'},{'id':'b','name':'Band','role':'member'}];
  expect(eligibleGroup(rows,null,paired:false),isNull);
  expect(eligibleGroup(rows,'b',paired:false),'b');
  expect(eligibleGroup([rows.first],'b',paired:false),isNull);
  expect(eligibleGroup([rows.last],null,paired:true),'b');
  expect(currentContext('A','B',2,2),isFalse);
  expect(currentContext('B','B',1,2),isFalse);
  expect(currentContext(null,'A',1,1),isFalse);
 });
 const size=Size(800,600);
 test('Framing is isolated and bounded',(){
  final k=framingKey('a/b/c/v1',size,1.2);
  for(final s in ['b/b/c/v1','a/c/c/v1','a/b/d/v1','a/b/c/v2']){
   expect(framingKey(s,size,1.2),isNot(k));
  }
  expect(framingKey('a/b/c/v1',size.flipped,1.2),isNot(k));
  expect(framingKey('a/b/c/v1',size,1.3),isNot(k));
  expect(framing([double.nan,0,0],size).isIdentity(),isTrue);
  expect(framing([2,-.2,-.3],size).storage[12],-160);
  expect(framing([2,-.2,-.3],size,newPage:true).storage[13],0);
 });
 test('Only other ordinary accounts with matching labels are flagged',(){
  final a={'user_id':'A','display_name':'Sam Lee'};
  expect(possibleDuplicate(a,[a]),isFalse);
  expect(possibleDuplicate(a,[{'user_id':'B','display_name':' SAM   lee '}]),isTrue);
  expect(possibleDuplicate(a,[{'user_id':'B','display_name':'Sam Lee','device_mode':'fixed'}]),isFalse);
 });
 testWidgets('Overlay never resizes score, one page hides counter, gestures do not turn', (t)async{
  final turns=<int>[];
  const key=Key('sheet');
  Widget view(int n,{bool follow=false})=>MaterialApp(home:Scaffold(body:ScoreSurface(size:size,page:1,count:n,turn:follow?null:turns.add,title:'Solo',child:const SizedBox.expand(key:key))));
  await t.pumpWidget(view(1));
  final rect=t.getRect(find.byKey(key));
  await t.tapAt(const Offset(400,300));await t.pump(const Duration(milliseconds:400));await t.pump();
  expect(find.text('Solo'),findsOneWidget);
  expect(find.text('1 / 1'),findsNothing);
  expect(t.getRect(find.byKey(key)),rect);
  await t.pump(const Duration(seconds:4));expect(find.text('Solo'),findsNothing);
  await t.pumpWidget(view(3));
  const edge=Offset(750,300);
  await t.tapAt(edge);await t.pump(const Duration(milliseconds:400));
  expect(turns,[2]);
  await t.tapAt(edge);await t.pump(const Duration(milliseconds:80));await t.tapAt(edge);await t.pump(const Duration(milliseconds:400));
  await t.dragFrom(edge,const Offset(-100,0));await t.pumpAndSettle();
  await t.pumpWidget(view(3,follow:true));await t.tapAt(edge);await t.pump(const Duration(milliseconds:400));
  expect(turns,[2]);await t.pumpWidget(const SizedBox());
 });
}
