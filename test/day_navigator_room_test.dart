import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/chrome_capsule.dart' show FirstFit;
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

/// Somebody who has used the app before, with nothing on disk.
class _Store extends LocalStore {
  _Store() : super(fileName: 'day-navigator-room-test.json') {
    data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    data[Onboarding.setupKey] = true;
  }

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}
}

void main() {
  setUpAll(loadTestFonts);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  final date = find.byKey(const ValueKey('day-strip-date'));
  final navigator = find.byKey(const ValueKey('day-navigator'));
  final month = find.byKey(const ValueKey('day-strip-month'));
  final page = find.byKey(const ValueKey('page-toolbar'));

  /// A day as the navigator's keys name it: "2026-12-14".
  String ymd(DateTime day) => '${day.year}-${day.month}-${day.day}';

  Future<void> launch(
    WidgetTester tester,
    Size size, {
    bool list = false,
  }) async {
    // The desktop the variant names, its window chrome among it.
    AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // A new window: nothing of the last one's state carries over.
    await tester.pumpWidget(const SizedBox());
    final store = _Store();
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store);
    await notes.load();
    prefs.load();
    if (prefs.sidebarVisible != list) prefs.toggleSidebar();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
      ),
    );
    await tester.pumpAndSettle();
  }

  DateTime shown(WidgetTester tester) {
    final day = tester.widget<DayNavigator>(find.byType(DayNavigator));
    return day.picked ?? day.today;
  }

  /// The open navigator shows nothing left of the page, under the rail or
  /// the list, and each of its parts takes a click there.
  void expectOnThePage(WidgetTester tester, String reason) {
    final left = tester.getRect(page).left;
    // Short of room for its least form it is cut at the room's edge.
    final fit = find.ancestor(of: navigator, matching: find.byType(FirstFit));
    final shown = tester.getRect(
      fit.evaluate().isEmpty ? navigator : fit.first,
    );
    expect(shown.left, greaterThanOrEqualTo(left), reason: reason);
    final parts = find.descendant(
      of: navigator,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget.key == const ValueKey('day-strip-month') ||
            widget.key == const ValueKey('day-nav-back') ||
            widget.key == const ValueKey('day-nav-forward') ||
            '${widget.key}'.startsWith("[<'day-strip-2"),
      ),
    );
    expect(parts, findsAtLeastNWidgets(2), reason: reason);
    for (final part in parts.evaluate()) {
      final at = find.byWidget(part.widget);
      final why = '${part.widget.key} $reason';
      expect(tester.getCenter(at).dx, greaterThan(left), reason: why);
      expect(at.hitTestable(), findsOneWidget, reason: why);
    }
  }

  testWidgets(
    'in a narrow window the open day navigator stays on the page, clear of '
    'the rail and the list, and a click on the day before picks it, at '
    'every width the date shows (KAP-884)',
    (tester) async {
      var opened = 0;
      for (final list in [false, true]) {
        for (var width = 400.0; width <= 1000; width += 24) {
          final reason = 'at $width, list ${list ? 'shown' : 'away'}';
          await launch(tester, Size(width, 720), list: list);
          // Narrower, the row keeps the date out of sight.
          if (date.hitTestable().evaluate().isEmpty) continue;
          final before = shown(tester);
          await tester.tap(date.hitTestable(), kind: PointerDeviceKind.mouse);
          await tester.pumpAndSettle();
          expect(navigator, findsOneWidget, reason: reason);
          expectOnThePage(tester, reason);
          opened++;

          // The day before as it offers it: its own day, ‹, or the month.
          final yesterday = DateTime(before.year, before.month, before.day - 1);
          final cell = find.byKey(ValueKey('day-strip-${ymd(yesterday)}'));
          final back = find.byKey(const ValueKey('day-nav-back'));
          if (cell.evaluate().isNotEmpty) {
            await tester.tap(cell, kind: PointerDeviceKind.mouse);
          } else if (back.evaluate().isNotEmpty) {
            await tester.tap(back, kind: PointerDeviceKind.mouse);
          } else {
            await tester.tap(month, kind: PointerDeviceKind.mouse);
            await tester.pumpAndSettle();
            final inMonth = find.byKey(ValueKey('day-month-${ymd(yesterday)}'));
            if (inMonth.evaluate().isEmpty) {
              await tester.tap(find.byKey(const ValueKey('day-month-back')));
              await tester.pumpAndSettle();
            }
            await tester.tap(inMonth, kind: PointerDeviceKind.mouse);
          }
          await tester.pumpAndSettle();
          expect(shown(tester), yesterday, reason: reason);
        }
      }
      expect(opened, greaterThan(20));
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    "600 wide with the list away, as on Windows, the navigator offers the "
    'day before as a day to click',
    (tester) async {
      for (final width in [584.0, 600.0]) {
        await launch(tester, Size(width, 720));
        final before = shown(tester);
        await tester.tap(date, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expectOnThePage(tester, 'at $width');
        expect(month.hitTestable(), findsOneWidget);
        final yesterday = DateTime(before.year, before.month, before.day - 1);
        final cell = find.byKey(ValueKey('day-strip-${ymd(yesterday)}'));
        expect(cell.hitTestable(), findsOneWidget, reason: 'at $width');
        await tester.tap(cell, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(shown(tester), yesterday);
      }
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'the window narrowing while it is open, it takes a shorter form and '
    'stays on the page, and widening, it is whole again',
    (tester) async {
      await launch(tester, const Size(1000, 720));
      await tester.tap(date, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('day-nav-back')), findsOneWidget);
      final whole = tester.getSize(navigator).width;

      // The row across the window keeps the way to the list and New at its
      // start, and the caption buttons at its end.
      tester.view.physicalSize = const Size(520, 720);
      await tester.pumpAndSettle();
      expect(navigator, findsOneWidget);
      expectOnThePage(tester, 'narrowed');
      expect(tester.getSize(navigator).width, lessThan(whole));

      tester.view.physicalSize = const Size(1000, 720);
      await tester.pumpAndSettle();
      expect(tester.getSize(navigator).width, whole);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
