import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/value.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/checklist_pie.dart';
import 'package:kapy_notes/ui/note_hover_preview.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'test_fonts.dart';

final _now = DateTime(2026, 12, 5, 15);

LineResult _result(int line, {bool total = false}) => LineResult(
  line: line,
  value: const NumberValue(12.4, 2, 2),
  text: '12.40',
  copyText: '12.40',
  isTotal: total,
);

Note _note(
  String id,
  String body, {
  int minutesAgo = 0,
  DateTime? hiddenAt,
  List<NoteAttachmentRef> attachments = const [],
}) => Note(
  id: id,
  body: body,
  attachments: attachments,
  createdAt: DateTime(2026, 11, 1),
  updatedAt: _now.subtract(Duration(minutes: 10 + minutesAgo)),
  hiddenAt: hiddenAt,
);

final _notes = [
  _note('a', 'Groceries\nOat milk\nCoffee beans', minutesAgo: 0),
  _note('b', 'Trip plan\n# Day one\n☐ Book the ferry', minutesAgo: 1),
  _note('c', 'Reading list\n- Piranesi\n- The Overstory', minutesAgo: 2),
  _note('d', 'Standup\nShipped the export', minutesAgo: 3),
];

Finder _row(String id) => find.byWidgetPredicate(
  (widget) => widget is NoteRow && widget.note.id == id,
);

final _card = find.byKey(NotePreview.cardKey);

Finder _inCard(String text) =>
    find.descendant(of: _card, matching: find.text(text, findRichText: true));

double _opacity(WidgetTester tester) => tester
    .widget<FadeTransition>(
      find.ancestor(of: _card, matching: find.byType(FadeTransition)).first,
    )
    .opacity
    .value;

Finder get _listScroll => find
    .descendant(of: find.byType(Sidebar), matching: find.byType(Scrollable))
    .first;

/// The page beside the list: a field holding a selection, over a surface
/// that counts the taps it gets.
class _Page {
  final controller = TextEditingController(text: 'Hello there');
  final focus = FocusNode();
  final other = FocusNode();
  final pageKey = GlobalKey();
  var taps = 0;
  final selected = <String>[];

  void dispose() {
    controller.dispose();
    focus.dispose();
    other.dispose();
  }
}

Future<_Page> _pump(
  WidgetTester tester, {
  List<Note>? notes,
  String? selectedId,
  Set<String> openElsewhere = const {},
  Set<String> locked = const {},
  bool disableAnimations = false,
  _Page? page,
}) async {
  AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view
    ..physicalSize = const Size(1000, 700)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final shown = page ?? _Page();
  if (page == null) addTearDown(shown.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.light(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: disableAnimations),
          child: Scaffold(
            body: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 280,
                  child: NotePreview(
                    child: Sidebar(
                      notes: notes ?? _notes,
                      selectedId: selectedId,
                      openElsewhereIds: openElsewhere,
                      lockedNoteIds: locked,
                      query: '',
                      displayTime: (time) => time,
                      now: () => _now,
                      onSearch: () {},
                      onSelect: shown.selected.add,
                      onTogglePin: (_) {},
                      windowBar: const SizedBox(height: 40),
                    ),
                  ),
                ),
                Expanded(
                  child: GestureDetector(
                    key: shown.pageKey,
                    behavior: HitTestBehavior.opaque,
                    onTap: () => shown.taps++,
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: SizedBox(
                          width: 300,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextField(
                                key: const ValueKey('page-field'),
                                controller: shown.controller,
                                focusNode: shown.focus,
                              ),
                              Focus(
                                focusNode: shown.other,
                                child: const SizedBox(height: 8),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return shown;
}

Future<TestGesture> _mouse(WidgetTester tester) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(900, 20));
  addTearDown(mouse.removePointer);
  return mouse;
}

/// A spot on [id]'s row clear of its actions button and checklist.
Offset _spot(WidgetTester tester, String id) {
  final rect = tester.getRect(_row(id));
  return Offset(rect.left + 40, rect.center.dy);
}

Future<void> _rest(WidgetTester tester, TestGesture mouse, String id) async {
  await mouse.moveTo(_spot(tester, id));
  await tester.pump(NotePreview.rest + const Duration(milliseconds: 10));
  await tester.pump(NotePreview.fade);
}

/// On a Mac, where Flutter's platform agrees with the app's.
void _desktop(String description, WidgetTesterCallback callback) => testWidgets(
  description,
  callback,
  variant: TargetPlatformVariant.only(TargetPlatform.macOS),
);

void main() {
  group('the card', () {
    _desktop('shows about 700 ms after the pointer comes to rest on a row, '
        'not for a pointer passing on its way, fading in within 120 ms '
        '(KAP-1049)', (tester) async {
      await _pump(tester);
      final mouse = await _mouse(tester);
      await mouse.moveTo(_spot(tester, 'b'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(_card, findsNothing, reason: 'a quarter second is passing');
      await tester.pump(const Duration(milliseconds: 440));
      expect(_card, findsNothing);
      await tester.pump(const Duration(milliseconds: 15));
      expect(_card, findsOneWidget);
      expect(_inCard('Trip plan'), findsOneWidget);
      expect(_opacity(tester), lessThan(1));
      await tester.pump(NotePreview.fade);
      expect(_opacity(tester), 1);
    });

    _desktop('a sweep down the list shows nothing', (tester) async {
      await _pump(tester);
      final mouse = await _mouse(tester);
      for (final id in ['a', 'b', 'c', 'd', 'c', 'b', 'a']) {
        await mouse.moveTo(_spot(tester, id));
        await tester.pump(const Duration(milliseconds: 40));
        await mouse.moveBy(const Offset(0, 2));
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(_card, findsNothing);
      await mouse.moveTo(const Offset(900, 20));
      await tester.pump(const Duration(seconds: 1));
      expect(_card, findsNothing);
    });

    _desktop('moving to another row swaps it at once, with no fade', (
      tester,
    ) async {
      await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      expect(_inCard('Groceries'), findsOneWidget);
      await mouse.moveTo(_spot(tester, 'c'));
      await tester.pump();
      expect(_inCard('Reading list'), findsOneWidget);
      expect(_inCard('Groceries'), findsNothing);
      expect(_opacity(tester), 1);
    });

    _desktop('within 300 ms of closing on a row, the next row shows at '
        'once; once the pointer leaves the list, the next waits to rest '
        'again (KAP-1049)', (tester) async {
      await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      await mouse.moveTo(_spot(tester, 'd'));
      await tester.pump();
      expect(_inCard('Standup'), findsOneWidget);
      expect(_opacity(tester), 1);

      await mouse.moveTo(const Offset(600, 300));
      await tester.pump();
      expect(_card, findsNothing, reason: 'gone as the pointer leaves');
      await tester.pump(const Duration(milliseconds: 100));
      await mouse.moveTo(_spot(tester, 'b'));
      await tester.pump();
      expect(_card, findsNothing);
      await tester.pump(NotePreview.rest);
      expect(_inCard('Trip plan'), findsOneWidget);
    });

    _desktop('with Reduce Motion it appears without a fade', (tester) async {
      await _pump(tester, disableAnimations: true);
      final mouse = await _mouse(tester);
      await mouse.moveTo(_spot(tester, 'a'));
      await tester.pump(NotePreview.rest + const Duration(milliseconds: 5));
      expect(_opacity(tester), 1);
    });

    _desktop('sits beside the list, level with the row, over the page', (
      tester,
    ) async {
      await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'c');
      final card = tester.getRect(_card);
      final row = tester.getRect(_row('c'));
      expect(card.left, 288);
      expect(card.width, NotePreview.width);
      expect(card.height, lessThanOrEqualTo(NotePreview.maxHeight));
      expect(card.top, row.top);
      expect(card.overlaps(row), isFalse);
    });

    _desktop('stays inside the window and off the row near its foot', (
      tester,
    ) async {
      final many = [
        for (var i = 0; i < 12; i++)
          _note(
            'n$i',
            'Note $i\n# Heading\n${'A line of words\n' * 12}',
            minutesAgo: i,
          ),
      ];
      await _pump(tester, notes: many);
      final mouse = await _mouse(tester);
      final rows = tester.widgetList<NoteRow>(find.byType(NoteRow)).toList();
      final last = rows.lastWhere(
        (row) => tester.getRect(_row(row.note.id)).bottom < 690,
      );
      await _rest(tester, mouse, last.note.id);
      final card = tester.getRect(_card);
      expect(card.bottom, lessThanOrEqualTo(700 - 8));
      expect(card.top, greaterThanOrEqualTo(8));
      expect(card.overlaps(tester.getRect(_row(last.note.id))), isFalse);
    });
  });

  group('the card goes at once', () {
    _desktop('when the pointer leaves the row', (tester) async {
      await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      // Onto the card's own spot: it takes no hover, so this is leaving.
      await mouse.moveTo(tester.getCenter(_card));
      await tester.pump();
      expect(_card, findsNothing);
    });

    _desktop('on a click, and stays away while the pointer is on that row', (
      tester,
    ) async {
      final page = await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'b');
      await mouse.down(_spot(tester, 'b'));
      await tester.pump();
      expect(_card, findsNothing);
      await mouse.up();
      await tester.pump();
      expect(page.selected, ['b']);
      await mouse.moveBy(const Offset(4, 0));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_card, findsNothing);
    });

    _desktop('on a right click, as the menu opens', (tester) async {
      await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'c');
      await tester.tapAt(
        _spot(tester, 'c'),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(_card, findsNothing);
    });

    _desktop('as a drag starts', (tester) async {
      await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      await mouse.down(_spot(tester, 'a'));
      await mouse.moveBy(const Offset(30, 30));
      await tester.pump();
      expect(_card, findsNothing);
      await mouse.up();
    });

    _desktop('on a scroll, and stays away until the pointer moves', (
      tester,
    ) async {
      await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: _spot(tester, 'a'),
          scrollDelta: const Offset(0, 30),
          kind: PointerDeviceKind.mouse,
        ),
      );
      await tester.pump();
      expect(_card, findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(_card, findsNothing);
      await mouse.moveBy(const Offset(1, 0));
      await tester.pump(NotePreview.rest + const Duration(milliseconds: 5));
      expect(_inCard('Groceries'), findsOneWidget);
    });

    _desktop('when the list scrolls under a still pointer', (tester) async {
      final many = [
        for (var i = 0; i < 30; i++)
          _note('n$i', 'Note $i\nLine', minutesAgo: i),
      ];
      await _pump(tester, notes: many);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'n2');
      expect(_card, findsOneWidget);
      tester.state<ScrollableState>(_listScroll).position.jumpTo(120);
      await tester.pump();
      expect(_card, findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(_card, findsNothing, reason: 'the row under it came by itself');
    });

    _desktop('on any key, and stays away until the pointer moves', (
      tester,
    ) async {
      await _pump(tester);
      final mouse = await _mouse(tester);
      for (final key in [
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.keyK,
        LogicalKeyboardKey.arrowDown,
      ]) {
        await _rest(tester, mouse, 'a');
        expect(_card, findsOneWidget);
        await tester.sendKeyEvent(key);
        await tester.pump();
        expect(_card, findsNothing, reason: '$key');
        await tester.pump(const Duration(milliseconds: 500));
        expect(_card, findsNothing, reason: '$key');
        await mouse.moveBy(const Offset(1, 0));
        await tester.pump(NotePreview.rest + const Duration(milliseconds: 5));
        expect(_card, findsOneWidget, reason: '$key');
        await mouse.moveTo(const Offset(900, 20));
        await tester.pump(const Duration(seconds: 1));
      }
    });

    _desktop('when the focus moves, as it does to rename in place', (
      tester,
    ) async {
      final page = await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      page.other.requestFocus();
      await tester.pump();
      expect(_card, findsNothing);
    });

    _desktop('when the window goes to the back', (tester) async {
      await _pump(tester);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(_card, findsNothing);
    });

    _desktop('when the window is resized', (tester) async {
      await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      tester.view.physicalSize = const Size(1000, 640);
      await tester.pump();
      expect(_card, findsNothing);
    });

    _desktop('when the list changes to another view', (tester) async {
      final page = await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      await _pump(tester, notes: [_notes[3]], page: page);
      expect(_card, findsNothing);
    });

    _desktop('when a dialog opens over the window', (tester) async {
      final page = await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      showDialog<void>(
        context: page.pageKey.currentContext!,
        builder: (_) => const AlertDialog(content: Text('Over it')),
      );
      await tester.pumpAndSettle();
      expect(_card, findsNothing);
    });

    _desktop('and a row moving under a still pointer never opens one', (
      tester,
    ) async {
      final page = await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      expect(_inCard('Groceries'), findsOneWidget);
      // The list reorders as somebody types: another note now sits under
      // the pointer, which has not moved.
      final reordered = [
        _note('d', 'Standup\nShipped the export', minutesAgo: -5),
        ..._notes.take(3),
      ];
      await _pump(tester, notes: reordered, page: page);
      expect(tester.getRect(_row('d')).contains(_spot(tester, 'd')), isTrue);
      await tester.pump(const Duration(seconds: 1));
      expect(_card, findsNothing);
    });
  });

  group('the card never disturbs', () {
    _desktop('the focus, the selection or the open note', (tester) async {
      final page = await _pump(tester);
      page.focus.requestFocus();
      await tester.pump();
      page.controller.selection = const TextSelection(
        baseOffset: 2,
        extentOffset: 7,
      );
      await tester.pump();
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'b');
      expect(_card, findsOneWidget);
      expect(page.focus.hasPrimaryFocus, isTrue);
      expect(
        page.controller.selection,
        const TextSelection(baseOffset: 2, extentOffset: 7),
      );
      await mouse.moveTo(_spot(tester, 'c'));
      await tester.pump();
      await mouse.moveTo(const Offset(900, 20));
      await tester.pump();
      expect(page.focus.hasPrimaryFocus, isTrue);
      expect(page.selected, isEmpty);
    });

    _desktop('the size or place of anything, or the scroll', (tester) async {
      final page = await _pump(tester);
      Map<String, Rect> geometry() => {
        'sidebar': tester.getRect(find.byType(Sidebar)),
        'page': tester.getRect(find.byKey(page.pageKey)),
        'field': tester.getRect(find.byKey(const ValueKey('page-field'))),
        for (final note in _notes) note.id: tester.getRect(_row(note.id)),
      };
      final before = geometry();
      final offset = tester.state<ScrollableState>(_listScroll).position.pixels;
      final mouse = await _mouse(tester);
      await mouse.moveTo(_spot(tester, 'a'));
      await tester.pump();
      final lit = geometry();
      await tester.pump(NotePreview.rest + NotePreview.fade);
      expect(_card, findsOneWidget);
      expect(geometry(), lit);
      expect(lit, before);
      expect(
        tester.state<ScrollableState>(_listScroll).position.pixels,
        offset,
      );
    });

    _desktop('a tap where the card sits reaches what is under it', (
      tester,
    ) async {
      final page = await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      final spot = tester.getCenter(_card);
      await tester.tapAt(spot, kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(page.taps, 1);
      expect(_card, findsNothing);
    });

    _desktop('a screen reader: it is left out of the semantics', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'c');
      expect(_card, findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('The Overstory')), findsNothing);
      semantics.dispose();
    });

    _desktop("a row's own tooltip: the two never show together", (
      tester,
    ) async {
      final page = await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'b');
      expect(_card, findsOneWidget);
      final pie = find.descendant(
        of: _row('b'),
        matching: find.byType(ChecklistPie),
      );
      await mouse.moveTo(tester.getCenter(pie));
      await tester.pump();
      expect(_card, findsNothing);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('0 of 1 done'), findsOneWidget);
      expect(_card, findsNothing);
      await mouse.moveTo(tester.getCenter(find.byKey(page.pageKey)));
      await tester.pumpAndSettle();
    });
  });

  group('no card', () {
    _desktop('for the note open in a pane', (tester) async {
      await _pump(tester, selectedId: 'a', openElsewhere: {'b'});
      final mouse = await _mouse(tester);
      for (final id in ['a', 'b']) {
        await _rest(tester, mouse, id);
        await tester.pump(const Duration(milliseconds: 300));
        expect(_card, findsNothing, reason: id);
      }
      await _rest(tester, mouse, 'c');
      expect(_inCard('Reading list'), findsOneWidget);
    });

    _desktop("on a row's actions button", (tester) async {
      await _pump(tester);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('note-actions-a'))),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(_card, findsNothing);
    });

    _desktop('only while the pointer is on an actions button, even one '
        'that goes from under it', (tester) async {
      final page = _Page();
      addTearDown(page.dispose);
      await _pump(tester, page: page);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'a');
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('note-actions-a'))),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(_card, findsNothing);

      await _pump(
        tester,
        page: page,
        notes: [
          for (final note in _notes)
            if (note.id != 'a') note,
        ],
      );
      await tester.pump(const Duration(milliseconds: 400));
      await _rest(tester, mouse, 'c');
      expect(_inCard('Reading list'), findsOneWidget);
    });

    _desktop('for touch, which has no hover', (tester) async {
      await _pump(tester);
      final finger = await tester.startGesture(_spot(tester, 'c'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(_card, findsNothing);
      await finger.moveBy(const Offset(0, 3));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_card, findsNothing);
      await finger.up();
      await tester.pumpAndSettle();
      expect(_card, findsNothing);
    });

    testWidgets("on a phone's rows", (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view
        ..physicalSize = const Size(393, 852)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: NotePreview(
              child: Sidebar(
                phone: true,
                notes: _notes,
                selectedId: null,
                query: '',
                displayTime: (time) => time,
                now: () => _now,
                onSearch: () {},
                onSelect: (_) {},
                windowBar: const SizedBox(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final mouse = await _mouse(tester);
      await mouse.moveTo(tester.getCenter(_row('b')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_card, findsNothing);
    });
  });

  group('privacy', () {
    _desktop('a Hidden note shows its title, where and when, and none of '
        'its words', (tester) async {
      await _pump(
        tester,
        notes: [
          _note('h', 'Bank\nPIN is 4321', hiddenAt: DateTime(2026, 11, 2)),
          ..._notes,
        ],
      );
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'h');
      expect(_inCard('Bank'), findsOneWidget);
      expect(_inCard('Edited today, 14:50'), findsOneWidget);
      expect(_inCard('PIN is 4321'), findsNothing);
      expect(
        find.descendant(of: _card, matching: find.byType(Image)),
        findsNothing,
      );
    });

    _desktop('a note the note limit holds shows none of its words', (
      tester,
    ) async {
      await _pump(tester, locked: {'c'});
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, 'c');
      expect(_inCard('Reading list'), findsOneWidget);
      expect(_inCard('Piranesi'), findsNothing);
      expect(_inCard('The Overstory'), findsNothing);
    });
  });

  group('what it reads', () {
    test(
      'headings, lists, tasks, quotes, tables and code, under the title',
      () {
        final content = NotePreviewContent.of(
          _note(
            'x',
            'Plan\n'
                '## This week\n'
                '- Call **Ana**\n'
                '  - about [the deck](https://example.com)\n'
                '1. Draft\n'
                '☑ Sent invoice\n'
                '- [ ] Book flights\n'
                '> Keep it short\n'
                '| Day | Place |\n|---|---|\n| Mon | Lisbon |\n'
                '```\nlet x = 1\n```',
          ),
        );
        expect(content.title, 'Plan');
        final blocks = content.blocks;
        expect(blocks.length, 9);
        expect((blocks[0] as PreviewText).heading, 2);
        expect((blocks[1] as PreviewText).marker, '•');
        expect((blocks[1] as PreviewText).text, 'Call Ana');
        expect((blocks[1] as PreviewText).runs[1].strong, isTrue);
        expect((blocks[2] as PreviewText).depth, 1);
        expect((blocks[2] as PreviewText).text, 'about the deck');
        expect((blocks[3] as PreviewText).marker, '1.');
        expect((blocks[4] as PreviewText).task, isTrue);
        expect((blocks[5] as PreviewText).task, isFalse);
        expect((blocks[5] as PreviewText).text, 'Book flights');
        expect((blocks[6] as PreviewText).quote, isTrue);
        expect((blocks[7] as PreviewTable).rows.length, 2);
        expect((blocks[8] as PreviewCode).text, 'let x = 1');
        expect(content.more, isFalse);
        expect(content.empty, isFalse);
      },
    );

    test('a task line drawn as code is shown as code, never as a task', () {
      final blocks = NotePreviewContent.of(
        _note(
          'x',
          'Trip\n'
              '- Packing\n'
              '  ```\n'
              '  - [ ] Book tickets\n'
              '  ```\n'
              '~~~\n'
              '- [ ] Pack bags\n'
              '```\n'
              '☐ still code, the tildes never closed',
        ),
      ).blocks;
      expect(blocks.whereType<PreviewText>().map((line) => line.text), [
        'Packing',
      ]);
      expect(blocks.whereType<PreviewCode>().map((code) => code.text), [
        '  - [ ] Book tickets',
        '- [ ] Pack bags\n```\n☐ still code, the tildes never closed',
      ]);
    });

    test('a pasted code block under a fence for a title shows as code', () {
      final blocks = NotePreviewContent.of(
        _note('x', '```\n- [ ] Book tickets\n- [ ] Pack bags\n```'),
      ).blocks;
      expect(blocks.whereType<PreviewText>(), isEmpty);
      expect(
        (blocks.single as PreviewCode).text,
        '- [ ] Book tickets\n- [ ] Pack bags',
      );
    });

    test('words indented as code show as code, a smaller task as a task', () {
      final blocks = NotePreviewContent.of(
        _note(
          'x',
          'Plan\nWords\n\n    - [ ] indented code\n\n- [ ] Parent\n'
              '    - [ ] Child',
        ),
      ).blocks;
      expect((blocks[1] as PreviewCode).text, '    - [ ] indented code');
      final tasks = blocks.whereType<PreviewText>().where(
        (b) => b.task != null,
      );
      expect(tasks.map((task) => task.text), ['Parent', 'Child']);
    });

    test("a table's cells read as words, without a <br> or an escape", () {
      final blocks = NotePreviewContent.of(
        _note('x', 'Plan\n| line one<br>line two | a \\| b |\n| --- | --- |'),
      ).blocks;
      final rows = (blocks.single as PreviewTable).rows;
      String words(List<PreviewRun> runs) => runs.map((run) => run.text).join();
      expect(rows.single.map(words), ['line one line two', 'a | b']);
    });

    test('a rule, and slanted words', () {
      final blocks = NotePreviewContent.of(
        _note('x', 'Rule\n---\nPlain *words*'),
      ).blocks;
      expect(blocks[0], isA<PreviewRule>());
      expect((blocks[1] as PreviewText).runs.last.slanted, isTrue);
      expect((blocks[1] as PreviewText).text, 'Plain words');
    });

    test('pictures and recordings where they sit, by what was heard', () {
      const p = NoteAttachmentRef.placeholder;
      final note = _note(
        'x',
        'Walk\n$p\nAfter\n$p',
        attachments: [
          NoteImageRef(
            offset: 5,
            hash: 'h1',
            key: Uint8List(32),
            mime: 'image/png',
            width: 40,
            height: 30,
            bytes: 10,
          ),
          NoteVoiceRef(
            offset: 13,
            hash: 'h2',
            key: Uint8List(32),
            mime: 'audio/m4a',
            bytes: 10,
            durationMs: 1000,
            transcript: VoiceTranscript(
              lang: 'en',
              engine: 'test',
              at: 0,
              segments: const [
                TranscriptSegment(s: 0, e: 1, t: 'We walked along the river'),
              ],
            ),
          ),
        ],
      );
      final blocks = NotePreviewContent.of(note).blocks;
      expect(blocks[0], isA<PreviewImage>());
      expect((blocks[1] as PreviewText).text, 'After');
      expect((blocks[2] as PreviewVoice).heard, 'We walked along the river');
    });

    test('reads a couple of kilobytes at most, once a version', () {
      final long = _note('x', 'Long\n${'word ' * 2000}');
      final content = NotePreviewContent.of(long);
      expect(content.more, isTrue);
      expect(
        (content.blocks.single as PreviewText).text.length,
        lessThanOrEqualTo(NotePreviewContent.maxChars),
      );
      expect(identical(NotePreviewContent.of(long), content), isTrue);
      final many = _note(
        'y',
        'Many\n${List.generate(40, (i) => 'Line $i').join('\n')}',
      );
      expect(
        NotePreviewContent.of(many).blocks.length,
        NotePreviewContent.maxBlocks,
      );
      expect(NotePreviewContent.of(many).more, isTrue);
    });

    test('a line that works out an answer carries it, as the note shows it '
        'beside the line (KAP-744)', () {
      final note = _note(
        'x',
        'Budget\nCoffee: 12.40\n```\n2 + 2\n```\n- 3 + 4\ntotal',
      );
      final content = NotePreviewContent.of(
        note,
        results: {1: _result(1), 6: _result(6, total: true)},
      );
      final lines = content.blocks.whereType<PreviewText>().toList();
      expect(lines.map((line) => line.text), [
        'Coffee: 12.40',
        '3 + 4',
        'total',
      ]);
      expect(lines.map((line) => line.result), ['12.40', null, '12.40']);
      expect(lines.map((line) => line.total), [false, false, true]);
      expect((content.blocks[1] as PreviewCode).text, '2 + 2');
      expect(
        NotePreviewContent.of(
          note,
        ).blocks.whereType<PreviewText>().map((line) => line.result),
        everyElement(isNull),
      );
    });

    test('an empty note says so, as the list does', () {
      final blank = NotePreviewContent.of(_note('x', 'New Note\n'));
      expect(blank.empty, isTrue);
      expect(blank.title, Note.untitled);
    });
  });

  group('in the app', () {
    late MemoryStore store;
    late NotesStore notes;
    late LayoutPrefs prefs;

    setUp(() {
      store = MemoryStore();
      notes = NotesStore(store);
      prefs = LayoutPrefs(store);
    });

    _desktop('a row of the desktop list shows its card, and the open '
        "note's row none", (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
      store.data[Onboarding.setupKey] = true;
      tester.view
        ..physicalSize = const Size(1100, 760)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await notes.load();
      for (final body in ['First\nOne', 'Second\nTwo', 'Third\nThree']) {
        notes.create();
        notes.updateBody(notes.notes.first.id, body);
      }
      prefs.load();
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
      final rows = tester.widgetList<NoteRow>(find.byType(NoteRow)).toList();
      final open = rows.firstWhere((row) => row.selected);
      final other = rows.firstWhere((row) => !row.selected);
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, open.note.id);
      await tester.pump(const Duration(milliseconds: 300));
      expect(_card, findsNothing);
      await mouse.moveTo(const Offset(1000, 400));
      await tester.pump(const Duration(milliseconds: 500));
      await _rest(tester, mouse, other.note.id);
      expect(_inCard(other.note.title), findsOneWidget);
      expect(
        tester.getRect(_card).left,
        greaterThan(tester.getRect(find.byType(Sidebar)).right),
      );
      await mouse.moveTo(const Offset(1000, 400));
      await tester.pumpAndSettle();
    });
  });

  group('results in the app', () {
    late MemoryStore store;
    late NotesStore notes;
    late LayoutPrefs prefs;

    setUp(() {
      store = MemoryStore();
      notes = NotesStore(store);
      prefs = LayoutPrefs(store);
    });

    Future<void> hoverBudget(WidgetTester tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
      store.data[Onboarding.setupKey] = true;
      tester.view
        ..physicalSize = const Size(1100, 760)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await notes.load();
      for (final body in ['Budget\nRent: 180 + 232\nNotes on it', 'Other']) {
        notes.create();
        notes.updateBody(notes.notes.first.id, body);
      }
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
      final budget = notes.notes.firstWhere((note) => note.title == 'Budget');
      final mouse = await _mouse(tester);
      await _rest(tester, mouse, budget.id);
      addTearDown(() async {
        await mouse.moveTo(const Offset(1000, 400));
        await tester.pumpAndSettle();
      });
    }

    _desktop("a calculation's line shows its answer beside it, as the note "
        'does (KAP-744)', (tester) async {
      prefs.load();
      await hoverBudget(tester);

      expect(_inCard('Rent: 180 + 232'), findsOneWidget);
      final result = find.descendant(
        of: _card,
        matching: find.byKey(const ValueKey('note-preview-result')),
      );
      expect(result, findsOneWidget);
      expect(
        find.descendant(of: result, matching: find.text('412')),
        findsOneWidget,
      );
      expect(
        tester.getCenter(result).dy,
        closeTo(tester.getCenter(_inCard('Rent: 180 + 232')).dy, 2),
      );
    });

    _desktop('with results turned off, the card shows none either', (
      tester,
    ) async {
      prefs.load();
      prefs.resultsVisible = false;
      await hoverBudget(tester);

      expect(_inCard('Rent: 180 + 232'), findsOneWidget);
      expect(find.byKey(const ValueKey('note-preview-result')), findsNothing);
    });
  });

  group('goldens', () {
    setUpAll(loadTestFonts);

    Uint8List picture() {
      final image = img.Image(width: 160, height: 100);
      for (var y = 0; y < 100; y++) {
        for (var x = 0; x < 160; x++) {
          final sky = y < 62;
          image.setPixelRgb(
            x,
            y,
            sky ? 150 + y : 70 + (x % 40),
            sky ? 190 + y ~/ 2 : 120 + y ~/ 3,
            sky ? 230 : 80,
          );
        }
      }
      return img.encodePng(image);
    }

    Future<void> card(
      WidgetTester tester,
      Brightness brightness,
      Note note, {
      bool private = false,
      String meta = 'Trips · Edited today, 9:41',
    }) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view
        ..physicalSize = const Size(800, 720)
        ..devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: brightness == Brightness.dark
              ? KapyTheme.dark()
              : KapyTheme.light(),
          home: Builder(
            builder: (context) => Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: const ValueKey('golden'),
                child: ColoredBox(
                  color: context.palette.paperColor,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxHeight: NotePreview.maxHeight,
                      ),
                      child: NotePreviewCard(
                        content: NotePreviewContent.of(note),
                        meta: meta,
                        private: private,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final images = find.byType(Image);
      for (final image in tester.widgetList<Image>(images)) {
        await tester.runAsync(
          () => precacheImage(image.image, tester.element(images.first)),
        );
      }
      await tester.pumpAndSettle();
    }

    for (final brightness in Brightness.values) {
      _desktop(
        'a note with a heading, tasks and a picture, ${brightness.name}',
        (tester) async {
          const p = NoteAttachmentRef.placeholder;
          const body =
              'Lisbon weekend\n'
              '## Saturday\n'
              '☑ Book the 9:10 train\n'
              '☐ Pastéis at Manteigaria\n'
              '☐ Walk up to the **Graça** viewpoint\n'
              '$p\n'
              'Sunday is open, maybe Sintra if the weather holds.';
          await card(
            tester,
            brightness,
            _note(
              'g',
              body,
              attachments: [
                NoteImageRef(
                  offset: body.indexOf(p),
                  hash: 'golden',
                  key: Uint8List(32),
                  mime: 'image/png',
                  width: 160,
                  height: 100,
                  bytes: 1,
                  previewBytes: picture(),
                ),
              ],
            ),
          );
          await expectLater(
            find.byKey(const ValueKey('golden')),
            matchesGoldenFile('goldens/note_preview_${brightness.name}.png'),
          );
        },
      );
    }

    for (final brightness in Brightness.values) {
      _desktop('a picture not yet drawn keeps its frame apart from the card, '
          '${brightness.name}', (tester) async {
        const p = NoteAttachmentRef.placeholder;
        const body = 'Lisbon weekend\n$p';
        await card(
          tester,
          brightness,
          _note(
            'f',
            body,
            attachments: [
              NoteImageRef(
                offset: body.indexOf(p),
                hash: 'not-here',
                key: Uint8List(32),
                mime: 'image/png',
                width: 160,
                height: 100,
                bytes: 1,
              ),
            ],
          ),
        );
        final card_ = find.byType(NotePreviewCard);
        final surface = tester.widget<DecoratedBox>(
          find.descendant(of: card_, matching: find.byType(DecoratedBox)).first,
        );
        final fill = (surface.decoration as BoxDecoration).color;
        final frame = tester.widget<Container>(
          find
              .ancestor(
                of: find.byType(KapyIcon),
                matching: find.byWidgetPredicate(
                  (widget) => widget is Container && widget.color != null,
                ),
              )
              .first,
        );
        expect(fill, isNotNull);
        expect(frame.color, isNot(fill));
      });
    }

    _desktop('a Hidden note, light', (tester) async {
      await card(
        tester,
        Brightness.light,
        _note('h', 'Bank\nPIN is 4321', hiddenAt: DateTime(2026, 11, 2)),
        private: true,
        meta: 'Edited yesterday, 18:20',
      );
      await expectLater(
        find.byKey(const ValueKey('golden')),
        matchesGoldenFile('goldens/note_preview_hidden_light.png'),
      );
    });
  });
}
