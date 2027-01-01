// On a computer the page's day is at the row's start at every window width
// from 400 up and every text size, with the list open, hidden or lying over
// the page (KAP-1058): right after the way to the list and New, before the
// tabs and the actions. The window's edge dragged from 1200 to 400 and back
// never moves it to the other side.
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/note_tabs.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'date-left-sweep-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

enum _List { open, hidden, over }

void main() {
  setUpAll(loadTestFonts);

  final day = find.byType(DayNavigator);
  final tabs = find.byType(NoteTabRow);
  final more = find.byKey(const ValueKey('page-more'));
  final showList = find.byKey(const ValueKey('page-show-list'));
  final create = find.byKey(const ValueKey('page-new'));
  final actions = find.byKey(const ValueKey('page-actions'));

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    for (final size in AppTextSize.values) {
      for (final list in _List.values) {
        testWidgets('on ${platform.name} at ${size.name} text with the list '
            '${list.name}, the day '
            'stays at the row\'s start from 1200 wide to 400 and back', (
          tester,
        ) async {
          AppPlatform.debugTargetPlatformOverride = platform;
          addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1200, 760);
          addTearDown(tester.view.reset);
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
                const MethodChannel('kapynotes/window_material'),
                (call) async => false,
              );
          final store = _Store();
          store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
          store.data[Onboarding.setupKey] = true;
          store.data['appTextSize.v1'] = size.name;
          final notes = NotesStore(
            store,
            now: () => DateTime(2026, 12, 30, 10),
          );
          await tester.runAsync(() async {
            await notes.load();
            notes.create(body: 'Solar Payment Split\nPanels = 4200 eur');
          });
          final prefs = LayoutPrefs(store)..load();
          if (prefs.sidebarVisible != (list != _List.hidden)) {
            prefs.toggleSidebar();
          }
          if (list == _List.over) prefs.focusMode = true;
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

          final widths = [
            for (var w = 1200; w >= 400; w -= 10) w,
            for (var w = 410; w <= 1200; w += 10) w,
          ];
          for (final width in widths) {
            tester.view.physicalSize = Size(width.toDouble(), 760);
            await tester.pumpAndSettle();
            final at = '$width wide';
            expect(day, findsOneWidget, reason: 'no day $at');
            final place = tester.getRect(day);
            bool inRow(Rect other) =>
                (other.center.dy - place.center.dy).abs() <= 8;
            final ahead = [
              for (final lead in [showList, create])
                if (lead.evaluate().isNotEmpty) tester.getRect(lead.first),
            ].where(inRow).map((lead) => lead.right);
            if (ahead.isNotEmpty) {
              // Never so far from them that the day would fit between.
              expect(
                place.left - ahead.reduce(math.max),
                lessThan(
                  DayNavigator.restWidth(tester.element(day), DayRest.day) + 8,
                ),
                reason: 'the day stands off from the way to the list $at',
              );
            }
            final others = [
              for (final element in [
                ...tabs.evaluate(),
                ...more.evaluate(),
                ...actions.evaluate(),
              ])
                tester.getRect(find.byElementPredicate((e) => e == element)),
            ].where((other) => inRow(other) && !other.contains(place.center));
            for (final other in others) {
              expect(
                place.left,
                lessThan(other.left),
                reason: 'the day is past the tabs or the actions $at',
              );
            }
          }
        });
      }
    }
  }

  // A note with sums puts the calculator in the row, and six tabs take the
  // rest (the crowded row a Linux shot of one tab does not show). At 400
  // the day is inside the actions capsule on Mac and Windows, as on main:
  // arrows beside that date did not fit, so they stay out. At 480 the
  // arrows lead on every computer. On Windows there the calculator, the
  // calendar and Kapy AI are in More, which is what lets the arrows lead.
  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets(
      'on ${platform.name}, a sums note with six tabs keeps the day arrows '
      'where they fit at 400 and 480',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1400, 900);
        addTearDown(tester.view.reset);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('kapynotes/window_material'),
              (call) async => false,
            );
        final store = _Store();
        store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
        store.data[Onboarding.setupKey] = true;
        final notes = NotesStore(store, now: () => DateTime(2026, 12, 30, 10));
        await tester.runAsync(() async {
          await notes.load();
          for (var i = 1; i <= 5; i++) {
            notes.create(body: 'Tab note $i');
          }
          notes.create(body: 'Solar Payment Split\nPanels = 4200 eur');
        });
        final prefs = LayoutPrefs(store)..load();
        if (!prefs.sidebarVisible) prefs.toggleSidebar();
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
        Finder rowOf(String name) => find
            .ancestor(
              of: find.textContaining(name, findRichText: true),
              matching: find.byType(NoteRow),
            )
            .first;
        for (var i = 1; i <= 5; i++) {
          await tester.tap(
            rowOf('Tab note $i'),
            buttons: kMiddleMouseButton,
            kind: PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle();
        }
        final row = tester.widget<NoteTabRow>(find.byType(NoteTabRow));
        expect(row.tabs, hasLength(6));
        expect(
          row.tabs.firstWhere((tab) => tab.id == row.activeId).title,
          'Solar Payment Split',
        );

        final arrowsAt = switch (platform) {
          TargetPlatform.linux => const {400, 480},
          _ => const {480},
        };
        for (final width in [400, 480]) {
          tester.view.physicalSize = Size(width.toDouble(), 900);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$width overflowed');
          final at = '$width wide';
          final actions = find.byKey(const ValueKey('page-actions'));
          final back = find.byKey(const ValueKey('day-strip-back'));
          final date = find.byKey(const ValueKey('day-strip-date'));
          final calc = find.byKey(const ValueKey('note-calculations'));
          final inCapsule = find.descendant(of: actions, matching: date);
          if (arrowsAt.contains(width)) {
            expect(back, findsOneWidget, reason: 'no arrows $at');
            expect(
              find.descendant(of: actions, matching: back),
              findsNothing,
              reason: 'the arrows are inside the actions capsule $at',
            );
            expect(
              inCapsule,
              findsNothing,
              reason: 'the day is not leading $at',
            );
            final day = tester.getRect(date);
            final capsule = tester.getRect(actions);
            expect(
              day.right,
              lessThan(capsule.left),
              reason: 'the day is past the actions $at',
            );
            expect(
              (day.center.dy - capsule.center.dy).abs(),
              lessThanOrEqualTo(8),
              reason: 'the day is not on the actions\' row $at',
            );
          } else {
            expect(
              back,
              findsNothing,
              reason: 'arrows beside the capsule date $at',
            );
            expect(
              inCapsule,
              findsOneWidget,
              reason: 'the day left the capsule $at',
            );
          }
          // On Windows at 480 the calculator is in More with the calendar
          // and Kapy AI. Everywhere else in this pair it stays in the row.
          final calculatorInRow =
              platform != TargetPlatform.windows || width != 480;
          expect(
            calc,
            calculatorInRow ? findsOneWidget : findsNothing,
            reason: 'the sums note\'s calculator $at',
          );
        }
      },
    );
  }
}
