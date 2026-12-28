// On a computer the page's day stands at the row's start, after the way to
// the list and New, whatever the list does (KAP-1058): while it slides open
// or shut the day keeps its place and the form it has once the list has
// settled, and the tabs go with the list without passing under the day.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/note_tabs.dart';
import 'package:kapy_notes/ui/split_view.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'date-stays-left-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

final _day = find.byType(DayNavigator);
final _tabs = find.byType(NoteTabRow);

Future<LayoutPrefs> _pump(
  WidgetTester tester, {
  required double width,
  required bool listShown,
  double? listWidth,
}) async {
  AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 760);
  addTearDown(tester.view.reset);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('kapynotes/window_material'),
        (call) async => false,
      );
  final store = _Store();
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  store.data[Onboarding.setupKey] = true;
  final notes = NotesStore(store, now: () => DateTime(2026, 12, 28, 10));
  await tester.runAsync(() async {
    await notes.load();
    notes.create(body: 'Solar Payment Split\nPanels = 4200 eur');
  });
  final prefs = LayoutPrefs(store)..load();
  if (prefs.sidebarVisible != listShown) prefs.toggleSidebar();
  if (listWidth != null) prefs.sidebarWidth = listWidth;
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
  return prefs;
}

/// The day's and the tabs' places and where the page starts, before
/// [prefs]' list is opened or shut and in each frame after until it has
/// settled, the settled one last.
Future<List<(Rect, Rect, double)>> _slide(
  WidgetTester tester,
  LayoutPrefs prefs,
) async {
  final frames = <(Rect, Rect, double)>[];
  final start = find.byType(PageStart);
  double pageStart() => tester.widget<PageStart>(start).start;
  void read(String when) {
    expect(_day, findsOneWidget, reason: 'no day $when');
    frames.add((
      tester.getRect(_day),
      tester.getRect(_tabs.first),
      pageStart(),
    ));
  }

  read('before');
  final from = pageStart();
  prefs.toggleSidebar();
  for (var i = 0; i < 90; i++) {
    await tester.pump(const Duration(milliseconds: 1000 ~/ 60));
    read('in frame $i');
  }
  await tester.pumpAndSettle();
  read('once settled');
  expect(pageStart(), isNot(from), reason: 'the list never slid');
  return frames;
}

void main() {
  setUpAll(loadTestFonts);

  for (final width in [1200.0, 900.0]) {
    for (final opening in [true, false]) {
      testWidgets('${width.toInt()} wide, the list sliding '
          '${opening ? 'open' : 'shut'} leaves the day where it is, whole '
          'in its settled form, and the tabs never start under it', (
        tester,
      ) async {
        final prefs = await _pump(tester, width: width, listShown: !opening);
        final frames = await _slide(tester, prefs);
        final (before, _, _) = frames.first;
        final (settled, _, _) = frames.last;
        for (final (i, (day, tabs, start)) in frames.indexed.skip(1)) {
          expect(day.left, before.left, reason: 'the day moved in frame $i');
          expect(
            day.width,
            settled.width,
            reason: 'the day changed its form in frame $i',
          );
          expect(
            tabs.left,
            greaterThanOrEqualTo(day.right),
            reason: 'the tabs started under the day in frame $i',
          );
          // They go with the list, never ahead of it.
          final (_, tabsBefore, startBefore) = frames[i - 1];
          expect(
            (tabs.left - tabsBefore.left).abs(),
            lessThanOrEqualTo((start - startBefore).abs() + 1),
            reason: 'the tabs jumped in frame $i',
          );
        }
      });
    }
  }

  testWidgets('with a list too narrow for the day beside the page, the day '
      'still leads the row, and the tabs make room for it', (tester) async {
    await _pump(
      tester,
      width: 1200,
      listShown: true,
      listWidth: LayoutPrefs.minSidebarWidth,
    );
    final day = tester.getRect(_day);
    final newNote = tester.getRect(find.byKey(const ValueKey('page-new')));
    expect(day.left, greaterThan(newNote.right));
    expect(day.left, lessThan(newNote.right + 16));
    expect(tester.getRect(_tabs.first).left, greaterThanOrEqualTo(day.right));
  });
}
