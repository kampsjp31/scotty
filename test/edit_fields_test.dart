import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scotty/edit_fields.dart';

void main() {
  testWidgets('Repeated rename save/cancel with focused text fields and parent refresh', (tester) async {
    String title = 'Original';
    String category = 'Repertoire';
    int saves = 0;
    await tester.pumpWidget(MaterialApp(home: StatefulBuilder(builder: (context, setState) =>
      Scaffold(body: Column(children: [
        Text('$title | $category'),
        FilledButton(onPressed: () async {
          final values = await editFields(context, 'Edit song', ['Title', 'Category'], [title, category], limits: [200,100]);
          if (values != null && context.mounted) {
            setState(() { title = values[0]; category = values[1]; saves++; });
          }
        }, child: const Text('Rename')),
      ])),
    )));
    for (int i = 0; i < 3; i++) {
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Renamed $i');
      await tester.enterText(find.byType(TextField).last, 'New category');
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(saves, i); // no refresh until the dialog's exit transition is over
      await tester.pumpAndSettle();
      expect(saves, i+1);
      expect(find.text('Renamed $i | New category'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Discarded');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Renamed $i | New category'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
