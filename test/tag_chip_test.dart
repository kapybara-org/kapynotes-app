import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/ui/tag_ui.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets('a phone tag chip holds its name at ${scale}x text', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final tags = TagStore(MemoryStore());
      final travel = tags.create('Travel')!;
      tags.addTag('n', travel.id);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: Center(
                child: TagShelf(
                  store: tags,
                  listed: () => [(tag: travel, count: 1)],
                  untagged: () => 0,
                  isShared: (_) => false,
                  onFilter: (_) {},
                  child: const NoteTagChips(noteId: 'n'),
                ),
              ),
            ),
          ),
        ),
      );
      final chip = find.byKey(ValueKey('tag-chip-${travel.id}'));
      final face = tester.getSize(
        find.descendant(of: chip, matching: find.byType(Container)).first,
      );
      final name = tester.getSize(
        find.descendant(of: chip, matching: find.text('Travel')),
      );
      expect(face.height, greaterThanOrEqualTo(16));
      expect(face.height, greaterThanOrEqualTo(name.height));
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }
}
