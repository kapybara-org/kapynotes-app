import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/iconography.dart' show KapyIcon;
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/ui/compact_icon_button.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'recaps/timeline_app_fixtures.dart';
import 'test_fonts.dart';

/// The Pinned row is put away until the pin beside the notes filter opens it.
void main() {
  setUpAll(loadTestFonts);

  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  final toggle = find.byKey(const ValueKey('notes-pinned-toggle'));
  final heading = find.byKey(const ValueKey('sidebar-pinned-heading'));
  final row = find.byKey(const ValueKey('desktop-pinned-row'));
  final filter = find.byKey(const ValueKey('notes-view'));
  final on = find.byWidgetPredicate(
    (widget) =>
        widget is CompactIconButton &&
        widget.selected &&
        widget.tooltip == 'Hide pinned',
  );

  const pins = ['arjun', 'morning', 'quote', 'keys'];

  Future<TimelineApp> home(
    WidgetTester tester, {
    List<String> pinned = pins,
    TimelineApp? again,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final app = again ?? (TimelineApp()..sample());
    if (again == null) app.store.data['pinnedNoteIds.v1'] = pinned;
    await app.pump(tester, phone: false);
    return app;
  }

  test('Pinned is put away on a fresh install, and kept once opened', () {
    final store = MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    expect(prefs.pinnedShown, isFalse);

    prefs.pinnedShown = true;
    expect((LayoutPrefs(store)..load()).pinnedShown, isTrue);

    prefs.pinnedShown = false;
    expect((LayoutPrefs(store)..load()).pinnedShown, isFalse);
  });

  testWidgets('Home starts with Pinned put away, whoever has pinned notes', (
    tester,
  ) async {
    await home(tester);
    expect(toggle, findsOneWidget);
    expect(heading, findsNothing);
    expect(row, findsNothing);
    expect(find.byType(NoteCardFace), findsNothing);
  }, variant: macOS);

  testWidgets('the pin sits right after the filter, the same size, and shows '
      'Pinned while it is on', (tester) async {
    await home(tester);
    final filterRect = tester.getRect(filter);
    final toggleRect = tester.getRect(toggle);
    expect(toggleRect.size, filterRect.size);
    expect(toggleRect.left - filterRect.right, lessThan(8));
    expect(toggleRect.left, greaterThan(filterRect.right - 1));
    expect(toggleRect.center.dy, filterRect.center.dy);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(heading, findsOneWidget);
    expect(row, findsOneWidget);
    expect(find.byType(NoteCardFace), findsWidgets);
    expect(on, findsOneWidget);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(heading, findsNothing);
    expect(row, findsNothing);
    expect(on, findsNothing);
  }, variant: macOS);

  testWidgets('its tooltip and its name say Show pinned, then Hide pinned', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await home(tester);
    expect(tester.widget<CompactIconButton>(toggle).tooltip, 'Show pinned');
    expect(find.bySemanticsLabel('Show pinned'), findsOneWidget);
    expect(find.bySemanticsLabel('Hide pinned'), findsNothing);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<CompactIconButton>(toggle).tooltip, 'Hide pinned');
    expect(find.bySemanticsLabel('Hide pinned'), findsOneWidget);
    expect(find.bySemanticsLabel('Show pinned'), findsNothing);
    semantics.dispose();
  }, variant: macOS);

  testWidgets('the count on the pin follows how many notes are pinned', (
    tester,
  ) async {
    final app = await home(tester, pinned: ['arjun', 'morning']);
    final count = find.descendant(
      of: find.byType(PinnedToggle),
      matching: find.byType(CountBadge),
    );
    expect(tester.widget<CountBadge>(count).count, 2);

    app.notes.pinAll(['quote', 'keys'], pinned: true);
    await tester.pumpAndSettle();
    expect(tester.widget<CountBadge>(count).count, 4);

    app.notes.pinAll(['quote'], pinned: false);
    await tester.pumpAndSettle();
    expect(tester.widget<CountBadge>(count).count, 3);
  }, variant: macOS);

  testWidgets('with no pinned note there is no pin, and the first pin brings '
      'it, with the row open', (tester) async {
    final app = await home(tester, pinned: const []);
    expect(toggle, findsNothing);
    expect(heading, findsNothing);

    app.notes.pinAll(['arjun'], pinned: true);
    await tester.pumpAndSettle();
    expect(toggle, findsOneWidget);
    expect(heading, findsOneWidget);
    expect(find.byType(NoteCardFace), findsOneWidget);

    app.notes.pinAll(['arjun'], pinned: false);
    await tester.pumpAndSettle();
    expect(toggle, findsNothing);
    expect(heading, findsNothing);
  }, variant: macOS);

  testWidgets('pinning a note opens the row once, and closing it keeps it '
      'closed until the next pin', (tester) async {
    final app = await home(tester);
    expect(row, findsNothing);

    app.notes.pinAll(['standup'], pinned: true);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(row, findsNothing);

    app.notes.pinAll(['standup'], pinned: false);
    await tester.pumpAndSettle();
    app.notes.create();
    await tester.pumpAndSettle();
    expect(row, findsNothing);

    app.notes.pinAll(['gym'], pinned: true);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
  }, variant: macOS);

  testWidgets('open stays open after a restart, and closed stays closed', (
    tester,
  ) async {
    final app = await home(tester);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await home(tester, again: app);
    expect(row, findsOneWidget);
    expect(on, findsOneWidget);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await home(tester, again: app);
    expect(row, findsNothing);
    expect(toggle, findsOneWidget);
  }, variant: macOS);

  testWidgets('the pin takes focus, and Enter and Space work it', (
    tester,
  ) async {
    await home(tester);
    final focus = Focus.of(
      tester.element(
        find.descendant(of: toggle, matching: find.byType(KapyIcon)),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(row, findsNothing);
  }, variant: macOS);

  testWidgets('View all, with the row open, still opens every pinned note', (
    tester,
  ) async {
    await home(tester);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sidebar-view-all-pinned')));
    await tester.pumpAndSettle();
    expect(find.byType(NoteListRowFace), findsNWidgets(4));
    expect(toggle, findsNothing);
  }, variant: macOS);
}
