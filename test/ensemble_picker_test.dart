import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scotty/ensemble_picker.dart';

void main() {
  final rows=<Map<String,dynamic>>[
    {'id':'a','name':'Handbell choir'},
    {'id':'b','name':'Pep band'},
  ];
  test('Selection stays valid after an ensemble is revoked',(){
    expect(chooseEnsemble(rows,'b'),'b');
    expect(chooseEnsemble(rows,'missing'),'a');
    expect(chooseEnsemble([],'b'),isNull);
  });
  test('Logo data requires a bounded PNG prefix',(){
    expect(validLogo(null),isFalse);
    expect(validLogo('data:image/svg+xml;base64,xxx'),isFalse);
    expect(validLogo('iVBORw0KGgo'+List.filled(maxLogoText,'A').join()),isFalse);
  });
  testWidgets('Selected ensemble is prominent, switcher supports both layouts',(tester) async {
    await tester.binding.setSurfaceSize(const Size(360,800));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    String selected='a';
    bool grid=true;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:StatefulBuilder(
      builder:(context,setState)=>ListView(children:[
        EnsemblePicker(ensembles:rows,logos:const {},selected:selected,grid:grid,
          onSelect:(id)=>setState(()=>selected=id),onLayout:(value)=>setState(()=>grid=value)),
      ])))));
    expect(find.text('Selected ensemble'),findsOneWidget);
    expect(find.text('Handbell choir'),findsOneWidget);
    await tester.tap(find.text('Switch ensemble (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Pep band'),findsOneWidget);
    await tester.tap(find.byTooltip('Ensemble list'));
    await tester.pumpAndSettle();
    expect(grid,isFalse);
    await tester.tap(find.text('Pep band'));
    await tester.pumpAndSettle();
    expect(selected,'b');
    expect(find.text('Selected ensemble'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
}
