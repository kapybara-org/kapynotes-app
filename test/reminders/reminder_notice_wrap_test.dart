import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/reminders/reminder_notices.dart';
import 'package:kapy_notes/ui/reminders/when_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';

/// The notice in a desktop popover never ends on a lone "will.": in M4's
/// popover "still will." goes down together, with 12 px between the words
/// and the box's edge, on Linux's own sentence too. Real fonts, since the wrap is the
/// point.
void main() {
  setUpAll(loadTestFonts);

  for (final device in ReminderDevice.values.where(
    (device) => device != ReminderDevice.phone,
  )) {
    testWidgets('${device.name}: the last line is never a lone word', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Center(
              child: WhenPicker(
                kind: WhenFor.note,
                now: () => DateTime(2025, 11, 19, 8),
                noteDay: DateTime(2025, 11, 21),
                phone: false,
                notice: CantRemindLine(
                  device: device,
                  hasAsked: true,
                  syncOn: true,
                  onAskPermission: () {},
                  onOpenSettings: () {},
                ),
                onSave: (_) {},
                askPermission: () {},
              ),
            ),
          ),
        ),
      );
      final finder = find.textContaining('Your other devices');
      final paragraph = tester.renderObject<RenderParagraph>(finder);
      final text = tester.widget<Text>(finder).data!;
      double top(String word) {
        final start = text.indexOf(word);
        return paragraph
            .getBoxesForSelection(
              TextSelection(
                baseOffset: start,
                extentOffset: start + word.length,
              ),
            )
            .first
            .top;
      }

      // M4's popover holds 320 inside its 18 sides, so the sentence breaks
      // again, and "still will." goes down together.
      expect(top('still'), top('will.'));
      final notice = tester.getRect(find.byType(ReminderNotice));
      expect(notice.right - tester.getRect(finder).right, 12);
    });
  }
}
