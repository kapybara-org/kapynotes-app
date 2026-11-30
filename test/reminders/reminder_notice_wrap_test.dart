import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/reminders/reminder_notices.dart';
import 'package:kapy_notes/ui/reminders/reminder_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';

/// The notice in a desktop popover never ends on a lone "will.": the board
/// sets "reminder. Your other devices still will." on one line, with 12 px
/// between the words and the box's edge, and Linux's longer "this computer"
/// carries "still will." down together. Real fonts, since the wrap is the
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
              child: ReminderPicker(
                kind: ReminderFor.note,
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
                onSet: (_, _) {},
                askPermission: () {},
              ),
            ),
          ),
        ),
      );
      final finder = find.textContaining('Notifications are off');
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

      expect(top('still'), top('will.'));
      if (device != ReminderDevice.linux) {
        expect(top('reminder.'), top('will.'));
      }
      final notice = tester.getRect(find.byType(ReminderNotice));
      expect(notice.right - tester.getRect(finder).right, 12);
    });
  }
}
