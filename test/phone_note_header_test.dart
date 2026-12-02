import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/phone_note_header.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  final today = DateTime(2026, 11, 19);

  /// The header as a phone draws it, or with [regular] as the regular
  /// layout does, in [width], above its end: the tasks line and the hairline.
  Future<void> pump(
    WidgetTester tester, {
    bool regular = false,
    bool listShown = true,
    bool weekOpen = false,
    double width = 491,
    required List<String> calls,
    double textScale = 1,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.light(),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PhoneNoteHeader(
                    onBack: () => calls.add('back'),
                    onList: regular ? () => calls.add('list') : null,
                    listShown: listShown,
                    onPickDay: regular ? () => calls.add('calendar') : null,
                    menu: (heading: null, groups: const []),
                    onMenu: (_, _) {},
                    day: today,
                    today: today,
                    weekOpen: weekOpen,
                    onWeekToggled: () => calls.add('week'),
                    week: DayStrip(
                      regular: regular,
                      phone: !regular,
                      place: (_, week) => week!,
                      today: today,
                      picked: today,
                      onPick: (_, _) {},
                      notes: const [],
                      displayTime: (at) => at,
                      firstWeekday: DateTime.monday,
                    ),
                    assistant: const SizedBox.square(
                      key: ValueKey('assistant'),
                      dimension: 44,
                    ),
                  ),
                  PhoneNoteHeaderEnd(
                    weekOpen: true,
                    tasksLine: '6 tasks today',
                    onTasks: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  final list = find.byKey(const ValueKey('note-list'));
  final back = find.byKey(const ValueKey('note-back'));
  final chip = find.byKey(const ValueKey('page-day'));
  final strip = find.byKey(const ValueKey('day-strip-2026-11-19'));

  group("a regular layout's note header", () {
    testWidgets('has a button for the list where the phone has Back, named '
        'for what it will do', (tester) async {
      final semantics = tester.ensureSemantics();
      final calls = <String>[];
      await pump(tester, regular: true, calls: calls);
      expect(back, findsNothing);
      expect(find.bySemanticsLabel('Hide list'), findsOneWidget);
      expect(find.bySemanticsLabel('Show list'), findsNothing);

      await tester.tap(list);
      expect(calls, ['list']);

      await pump(tester, regular: true, listShown: false, calls: calls);
      expect(find.bySemanticsLabel('Show list'), findsOneWidget);
      expect(find.bySemanticsLabel('Hide list'), findsNothing);
      semantics.dispose();
    });

    testWidgets('keeps the week open, and the day button opens the '
        'calendar', (tester) async {
      final semantics = tester.ensureSemantics();
      final calls = <String>[];
      await pump(tester, regular: true, weekOpen: false, calls: calls);
      expect(strip, findsOneWidget);
      expect(find.bySemanticsLabel('Pick a day'), findsOneWidget);
      expect(find.bySemanticsLabel('Hide the week'), findsNothing);
      expect(find.bySemanticsLabel('Show the week'), findsNothing);

      await tester.tap(chip);
      expect(calls, ['calendar']);
      semantics.dispose();
    });

    testWidgets('is a row of 52, a strip of 60 and a tasks line of 44, the '
        'hairline drawn on its foot', (tester) async {
      for (final width in [491.0, 333.0]) {
        await pump(tester, regular: true, width: width, calls: []);
        expect(tester.getSize(find.byType(PhoneNoteHeader)).height, 112);
        expect(tester.getSize(find.byType(PhoneNoteHeaderEnd)).height, 44);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('has every target at least 44 by 44, at either width and at '
        'larger text', (tester) async {
      for (final (width, scale) in const [
        (491.0, 1.0),
        (333.0, 1.0),
        (333.0, 1.3),
      ]) {
        await pump(
          tester,
          regular: true,
          width: width,
          textScale: scale,
          calls: [],
        );
        for (final target in [
          list,
          chip,
          find.byKey(const ValueKey('assistant')),
          find.byKey(const ValueKey('page-more')),
          find.byKey(const ValueKey('day-strip-back')),
          find.byKey(const ValueKey('day-strip-forward')),
          strip,
        ]) {
          final size = tester.getSize(target);
          expect(size.width, greaterThanOrEqualTo(44), reason: '$target');
          expect(size.height, greaterThanOrEqualTo(44), reason: '$target');
        }
        expect(tester.takeException(), isNull);
      }
    });
  });

  group("a phone's note header", () {
    testWidgets('keeps Back, and its day button turns the week', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final calls = <String>[];
      await pump(tester, weekOpen: true, width: 393, calls: calls);
      expect(list, findsNothing);
      expect(find.bySemanticsLabel('Back'), findsOneWidget);
      expect(find.bySemanticsLabel('Hide the week'), findsOneWidget);
      expect(find.bySemanticsLabel('Pick a day'), findsNothing);
      expect(strip, findsOneWidget);

      await tester.tap(back);
      await tester.tap(chip);
      expect(calls, ['back', 'week']);

      await pump(tester, weekOpen: false, width: 393, calls: calls);
      expect(find.bySemanticsLabel('Show the week'), findsOneWidget);
      expect(strip, findsNothing, reason: 'a closed week is not drawn');
      semantics.dispose();
    });

    test('has no calendar without the list button it comes with', () {
      expect(
        () => PhoneNoteHeader(
          onBack: () {},
          menu: (heading: null, groups: const []),
          onMenu: (_, _) {},
          onPickDay: () {},
        ),
        throwsAssertionError,
      );
    });
  });
}
