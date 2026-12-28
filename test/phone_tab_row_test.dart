import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/context_menu.dart';
import 'package:kapy_notes/ui/phone_tab_row.dart';
import 'package:material_ui/material_ui.dart';

import 'support/haptics.dart';
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  final at = DateTime(2026, 12, 2);
  Note note(String id, String body) =>
      Note(id: id, body: body, createdAt: at, updatedAt: at);

  final calls = <String>[];
  setUp(calls.clear);

  Future<void> pumpRow(
    WidgetTester tester, {
    required List<Note> notes,
    int pinned = 0,
    Map<String, String> listedUnder = const {},
    String? open,
    ThemeData? theme,
  }) async {
    tester.view.physicalSize = const Size(430, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? KapyTheme.light(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: PhoneTabRow(
              notes: notes,
              pinned: pinned,
              listedUnder: listedUnder,
              open: open,
              onOpen: (id) => calls.add('open $id'),
              onClose: (id) => calls.add('close $id'),
              onNew: () => calls.add('new'),
              onList: () => calls.add('list'),
              onPin: (id, {required pin}) =>
                  calls.add(pin ? 'pin $id' : 'unpin $id'),
              onMove: (id, to) => calls.add('move $id $to'),
              onMenu: (context, note, at, own, ownKey) =>
                  showKapyContextMenu<String>(
                    context: context,
                    globalPosition: at,
                    items: kapyMenuItems(
                      (heading: null, groups: own),
                      key: ownKey,
                      height: 44,
                    ),
                  ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder tab(String id) => find.byKey(ValueKey('phone-tab-$id'));
  Finder close(String id) => find.byKey(ValueKey('close-phone-tab-$id'));
  Finder count(String text) => find.descendant(
    of: find.byKey(const ValueKey('phone-tabs-count')),
    matching: find.text(text),
  );

  testWidgets('one open note is a row of one tab, with its × and no count', (
    tester,
  ) async {
    await pumpRow(tester, notes: [note('a', 'Alpha')], open: 'a');

    expect(find.byKey(const ValueKey('phone-tabs')), findsOneWidget);
    expect(tab('a'), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(close('a'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone-tabs-count')), findsNothing);
    expect(tester.getSize(find.byType(PhoneTabRow)).height, PhoneTabRow.height);
  });

  testWidgets("a tab holding another day's note names that day after its "
      'title, muted, and says it', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpRow(
      tester,
      notes: [note('a', 'Refined Requirements'), note('b', 'SnowSEO Issues')],
      listedUnder: {'b': 'Fri 4'},
      open: 'b',
    );

    expect(find.byKey(const ValueKey('phone-day-of-tab-a')), findsNothing);
    final day = find.byKey(const ValueKey('phone-day-of-tab-b'));
    expect(tester.widget<Text>(day).data, ' · Fri 4');
    expect(
      tester.widget<Text>(day).style!.color,
      tester.element(day).palette.textTertiary,
    );
    expect(
      tester.getRect(day).left,
      greaterThanOrEqualTo(tester.getRect(find.text('SnowSEO Issues')).right),
    );
    expect(
      tester.getRect(day).right,
      lessThanOrEqualTo(tester.getRect(close('b')).left),
    );
    expect(
      tester.getSemantics(tab('b')),
      isSemantics(label: 'SnowSEO Issues, Fri 4'),
    );
    semantics.dispose();
  });

  testWidgets('only the open tab carries the ×, and a tab pressed opens it', (
    tester,
  ) async {
    await pumpRow(
      tester,
      notes: [note('a', 'Alpha'), note('b', 'Beta'), note('c', 'Gamma')],
      open: 'b',
    );

    expect(close('a'), findsNothing);
    expect(close('b'), findsOneWidget);
    expect(close('c'), findsNothing);

    await tester.tap(tab('c'));
    await tester.pumpAndSettle();
    await tester.tap(close('b'));
    await tester.pumpAndSettle();
    expect(calls, ['open c', 'close b']);
  });

  testWidgets('the + makes a new note, and a row too long to show every tab '
      'has a count that opens the list', (tester) async {
    await pumpRow(
      tester,
      notes: [for (var i = 0; i < 9; i++) note('n$i', 'Note number $i')],
      open: 'n0',
    );

    await tester.tap(find.byKey(const ValueKey('phone-tabs-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('phone-tabs-count')));
    await tester.pumpAndSettle();
    expect(calls, ['new', 'list']);
    expect(count('9'), findsOneWidget);
  });

  testWidgets('a hold on a tab offers Keep tab on every day and Close tab', (
    tester,
  ) async {
    await pumpRow(
      tester,
      notes: [note('a', 'Alpha'), note('b', 'Beta')],
      open: 'a',
    );

    await tester.longPress(tab('b'));
    await tester.pumpAndSettle();
    expect(find.text('Keep tab on every day'), findsOneWidget);
    expect(find.text('Keep tab on this day only'), findsNothing);
    expect(find.text('Close tab'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone-tab-menu-pin')));
    await tester.pumpAndSettle();
    expect(calls, ['pin b']);

    await tester.longPress(tab('b'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('phone-tab-menu-close')));
    await tester.pumpAndSettle();
    expect(calls, ['pin b', 'close b'], reason: 'any tab closes from its menu');
  });

  testWidgets('a hold is felt once, each new place a carried tab reaches '
      'as a selection tick, and the drop as a light tap', (tester) async {
    final felt = listenForHaptics();
    await pumpRow(
      tester,
      notes: [note('a', 'Alpha'), note('b', 'Beta'), note('c', 'Gamma')],
      open: 'a',
    );

    await tester.longPress(tab('b'));
    await tester.pumpAndSettle();
    expect(felt, [Felt.medium], reason: "only ours, not Flutter's own too");
    await tester.tapAt(const Offset(400, 700));
    await tester.pumpAndSettle();
    felt.clear();

    final from = tester.getCenter(tab('a'));
    final to = tester.getCenter(tab('c'));
    final gesture = await tester.startGesture(from);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    expect(felt, [Felt.medium]);
    for (var step = 1; step <= 10; step++) {
      await gesture.moveTo(
        Offset.lerp(from, to, step / 10)! + const Offset(20, 0),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(felt.skip(1), everyElement(Felt.selection));
    expect(felt.skip(1), hasLength(2), reason: 'past b, then past c');
    await gesture.up();
    await tester.pumpAndSettle();
    expect(calls, ['move a 2']);
    expect(felt.last, Felt.light);
    expect(felt, hasLength(4));
  });

  testWidgets('a pinned tab offers Keep tab on this day only, and a pin '
      'shows on it', (tester) async {
    await pumpRow(
      tester,
      notes: [note('a', 'Alpha'), note('b', 'Beta')],
      pinned: 1,
      open: 'b',
    );
    expect(
      find.descendant(
        of: tab('a'),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is KapyIcon && widget.icon == KapyIcons.pinOutlined,
        ),
      ),
      findsOneWidget,
    );

    await tester.longPress(tab('a'));
    await tester.pumpAndSettle();
    expect(find.text('Keep tab on this day only'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone-tab-menu-pin')));
    await tester.pumpAndSettle();
    expect(calls, ['unpin a']);
  });

  // The fades melt the tabs, and the open tab's underline, into the phone
  // page the row sits on, not into the white of the paper (KAP-813).
  for (final theme in AppTheme.values) {
    for (final dark in const [false, true]) {
      for (final contrast in const [false, true]) {
        testWidgets(
          'both edge fades end in the page, over a whole hairline, ${theme.name} '
          '${dark ? 'dark' : 'light'}${contrast ? ' with more contrast' : ''}',
          (tester) async {
            await pumpRow(
              tester,
              notes: [
                for (var i = 0; i < 9; i++) note('n$i', 'Note number $i'),
              ],
              open: 'n4',
              theme: dark
                  ? KapyTheme.dark(theme: theme, increaseContrast: contrast)
                  : KapyTheme.light(theme: theme, increaseContrast: contrast),
            );

            final palette = tester.element(find.byType(PhoneTabRow)).palette;
            final fades = [
              for (final box in tester.widgetList<DecoratedBox>(
                find.descendant(
                  of: find.byType(PhoneTabRow),
                  matching: find.byType(DecoratedBox),
                ),
              ))
                if (box.decoration case BoxDecoration(
                  gradient: final LinearGradient gradient,
                  border: Border(bottom: BorderSide(color: final line)),
                ))
                  (gradient, line),
            ];
            expect(fades, hasLength(2), reason: 'tabs past both ends');
            for (final (fade, line) in fades) {
              expect(fade.colors, [
                palette.sidebarColor.withValues(alpha: 0),
                palette.sidebarColor,
              ]);
              expect(
                line,
                Color.alphaBlend(palette.pageBorder, palette.sidebarColor),
              );
            }
            expect(palette.sidebarColor, isNot(palette.paperColor));
          },
        );
      }
    }
  }
}
