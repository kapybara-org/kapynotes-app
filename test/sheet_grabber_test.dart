import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/editor/phone_format_bar.dart';
import 'package:kapy_notes/ui/sheet_grabber.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _open(
  WidgetTester tester,
  Brightness side,
  void Function(BuildContext) show,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: side == Brightness.dark ? KapyTheme.dark() : KapyTheme.light(),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => show(context),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  for (final side in Brightness.values) {
    testWidgets('the attach sheet and the day picker carry the app grabber, '
        '8 down, 36 by 5, in a 48 high target, in ${side.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final show in <void Function(BuildContext)>[
        (c) => chooseAttachment(c, voice: true),
        (c) => showDayPicker(
          c,
          today: DateTime(2026, 11, 28),
          filled: DateTime(2026, 11, 28),
          firstWeekday: DateTime.monday,
          sheet: true,
        ),
      ]) {
        await _open(tester, side, show);
        final strip = find.byType(SheetGrabber);
        expect(strip, findsOneWidget);
        expect(tester.getSize(strip).height, 48);
        final pill = find.descendant(
          of: strip,
          matching: find.byWidgetPredicate(
            (w) => w is SizedBox && w.width == 36 && w.height == 5,
          ),
        );
        expect(tester.getTopLeft(pill).dy - tester.getTopLeft(strip).dy, 8);
        expect(
          tester.getCenter(pill).dx,
          tester.getCenter(find.byType(BottomSheet)).dx,
        );
        final box = tester.widget<DecoratedBox>(
          find.ancestor(of: pill, matching: find.byType(DecoratedBox)).first,
        );
        expect(
          (box.decoration as BoxDecoration).color,
          tester.element(strip).palette.textPrimary.withValues(alpha: 0.2),
        );
        final top = tester.getTopLeft(strip);
        await tester.tapAt(top + const Offset(20, 10));
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsOneWidget);
        await tester.tapAt(top + Offset(tester.getSize(strip).width / 2, 10));
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing);
      }
    });
  }
}
