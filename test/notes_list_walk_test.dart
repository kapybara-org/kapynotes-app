import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/sidebar.dart';

import 'recaps/timeline_app_fixtures.dart';
import 'test_fonts.dart';

/// A desktop's list as one surface (KAP-1008): the arrows and a Shift-click
/// follow the rows as they are drawn, a pinned note's day row as much as its
/// tile, and never a note folded away under "Earlier this week".
void main() {
  setUpAll(loadTestFonts);

  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  Future<TimelineApp> home(
    WidgetTester tester, {
    DateTime? now,
    List<String> pinned = const ['arjun', 'standup', 'keys', 'week-8'],
    void Function(TimelineApp app)? more,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final app = TimelineApp(now: now)..sample();
    more?.call(app);
    app.store.data['pinnedNoteIds.v1'] = pinned;
    await app.pump(tester, phone: false);
    return app;
  }

  /// The notes' rows in their days, top to bottom, tiles aside.
  List<String> rows(WidgetTester tester) => [
    for (final row in tester.widgetList<NoteRow>(find.byType(NoteRow)))
      if (row.style == NoteRowStyle.row) row.note.id,
  ];

  Finder dayRow(String id) => find.byWidgetPredicate(
    (widget) =>
        widget is NoteRow &&
        widget.style == NoteRowStyle.row &&
        widget.note.id == id,
  );

  String? selected(WidgetTester tester) =>
      tester.widget<Sidebar>(find.byType(Sidebar)).selectedId;

  Future<void> click(
    WidgetTester tester,
    String id, {
    LogicalKeyboardKey? holding,
  }) async {
    if (holding == null) {
      await tester.ensureVisible(dayRow(id));
      await tester.pumpAndSettle();
    }
    if (holding != null) await tester.sendKeyDownEvent(holding);
    await tester.tap(dayRow(id));
    if (holding != null) await tester.sendKeyUpEvent(holding);
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets('from a pinned note opened at its row in its day, the arrows '
      'go to the rows over and under that row, not to its tile', (
    tester,
  ) async {
    await home(tester);
    final order = rows(tester);
    final at = order.indexOf('keys');
    await click(tester, 'keys');
    expect(selected(tester), 'keys');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(selected(tester), order[at + 1]);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(selected(tester), 'keys');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(selected(tester), order[at - 1]);
  }, variant: macOS);

  testWidgets('a Shift-click across a pinned note in its day picks it with '
      'the rows round it', (tester) async {
    await home(tester);
    final order = rows(tester);
    final at = order.indexOf('keys');
    final from = order[at - 1];
    final to = order[at + 1];
    await click(tester, from);
    await click(tester, to, holding: LogicalKeyboardKey.shiftLeft);
    expect(
      [
        for (final row in tester.widgetList<NoteRow>(find.byType(NoteRow)))
          if (row.style == NoteRowStyle.row && row.checked) row.note.id,
      ],
      [from, 'keys', to],
    );
  }, variant: macOS);

  testWidgets('the arrows step over "Earlier this week" while it is folded, '
      'and never open a note it hides', (tester) async {
    await home(
      tester,
      now: DateTime(2026, 12, 3, 9, 41),
      pinned: const [],
      more: (app) {
        app.note('today', DateTime(2026, 12, 3, 9), 'Today');
        for (var i = 0; i < 13; i++) {
          app.note('monday-$i', DateTime(2026, 11, 30, 8 + i % 10, i), '$i');
        }
      },
    );
    expect(find.byKey(const ValueKey('recap-week-fold')), findsOneWidget);
    final order = rows(tester);
    expect(order.where((id) => id.startsWith('monday-')), isEmpty);
    await click(tester, 'today');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(selected(tester), order[order.indexOf('today') + 1]);
  }, variant: macOS);
}
