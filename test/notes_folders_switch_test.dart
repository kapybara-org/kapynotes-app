import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/folders_ui.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  for (final scale in [1.0, 1.4, 2.0, 3.1]) {
    testWidgets('Notes | Folders fits from 150 to 344 wide at ${scale}x text', (
      tester,
    ) async {
      for (final width in [150.0, 200.0, 240.0, 344.0]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.light(),
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: width,
                    child: NotesFoldersSwitch(
                      folders: false,
                      onChanged: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: 'at $width wide');
        expect(find.text('Notes'), findsOneWidget);
        expect(find.text('Notebooks'), findsOneWidget);
      }
    });
  }

  testWidgets('at the default width and 1x, each segment keeps its icon', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 344,
              child: NotesFoldersSwitch(folders: false, onChanged: (_) {}),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(KapyIcon), findsNWidgets(2));
  });
}
