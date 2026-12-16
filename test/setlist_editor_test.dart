import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scotty/director_tools.dart';
void main(){
 testWidgets('Setlist can contain repeated pieces and remove one occurrence',(tester) async{
  final songs=<Map<String,dynamic>>[{'id':'a','title':'A Song'}];
  await tester.pumpWidget(MaterialApp(home:SetlistEditor(songs:songs,entries:[{'song_id':'a','shared':false},{'song_id':'a','shared':true}],name:'Concert',canShare:(_)=>true)));
  expect(find.text('A Song'),findsNWidgets(2));
  expect(find.text('Individual parts'),findsOneWidget);
  expect(find.text('Synchronized score'),findsNWidgets(2));
  await tester.tap(find.byTooltip('Remove piece').first);
  await tester.pumpAndSettle();
  expect(find.text('A Song'),findsOneWidget);
 });
}

