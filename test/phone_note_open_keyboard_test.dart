import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'support/note_driver.dart';
import 'test_fonts.dart';

/// A long note opened on a phone with the keyboard coming up (KAPY-108),
/// which it does with the cursor put back on; by default it opens with the
/// keyboard down (KAPY-192).
/// The page lays the note out for the room the keyboard took last time, so
/// the caret is above it from the page's first frame and the note doesn't
/// move while it slides in, however few of those frames a busy phone draws.

const _phone = Size(390, 844);
const _keyboard = 336.0;
const _title = 'Deploying the booking site';
const _bar = ValueKey('phone-format-bar');

final _body = [
  _title,
  for (var i = 1; i <= 60; i++)
    'Paragraph $i weighs up another way to host a booking site cheaply.',
  'If you prefer the easiest deployment workflow and do not mind a small '
      'monthly cost later, use Netlify.',
  'Last line.',
].join('\n');

final _lowCaret = _body.indexOf('cost later');

late MemoryStore store;
late LayoutPrefs prefs;

Future<void> _pump(
  WidgetTester tester, {
  int? caret,
  bool putBack = true,
}) async {
  AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final now = DateTime.now();
  Map<String, Object?> note(String id, String body, DateTime at) => {
    'id': id,
    'body': body,
    'createdAt': at.millisecondsSinceEpoch,
    'updatedAt': at.millisecondsSinceEpoch,
  };
  store.data['notes.v1'] = [
    note('long', _body, now.subtract(const Duration(hours: 1))),
    note('other', 'Groceries\nMilk', now),
  ];
  final notes = NotesStore(store);
  await notes.load();
  if (putBack) store.data['readyToTypeOnOpen.v1'] = true;
  prefs = LayoutPrefs(store)..load();
  if (caret != null) prefs.rememberCaret('long', caret);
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
  await _home(tester);
}

Future<void> _home(WidgetTester tester) async {
  tester.view.viewInsets = FakeViewPadding.zero;
  await tester.pumpAndSettle();
  final home = find.byKey(const ValueKey('note-back'));
  if (home.evaluate().isEmpty) return;
  await tester.tap(home);
  await tester.pumpAndSettle();
}

/// The open note's caret on screen and how far its note is scrolled.
({Rect caret, double offset}) _seen(WidgetTester tester) {
  final driver = NoteDriver(tester);
  return (
    caret: driver
        .caretRect(driver.value.selection.extent)
        .shift(driver.toGlobal(Offset.zero)),
    offset: tester.widget<NoteField>(noteField).scrollController.offset,
  );
}

/// Opens the long note from the list and brings the keyboard up as a phone
/// does: asked for once the page has focused the note, then, [late] frames
/// later, sliding in over 18 frames while the page turns. A phone too busy
/// to move it stops it a third of the way up for [stall] frames. With
/// [spike], the first frame the keyboard moves reports it taller than the
/// window, as a busy iOS simulator did once. Returns
/// what each painted frame showed, from the first one with the note in it.
Future<List<({Rect caret, double offset})>> _open(
  WidgetTester tester, {
  double keyboard = _keyboard,
  int late = 0,
  int stall = 0,
  bool spike = false,
}) async {
  await tester.tap(find.widgetWithText(NoteRow, _title));
  final frames = <({Rect caret, double offset})>[];
  int? asked;
  for (var frame = 0; frame < 30 + late + stall; frame++) {
    if (asked == null && tester.testTextInput.isVisible) asked = frame;
    if (asked != null) {
      var moved = frame - asked - late;
      if (moved > 6) moved = math.max(6, moved - stall);
      final t = (moved / 18).clamp(0.0, 1.0);
      final inset = spike && moved == 1
          ? 1791928.0
          : keyboard * Curves.easeOutCubic.transform(t);
      // Only a keyboard that moves tells the app so.
      if (inset != tester.view.viewInsets.bottom) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
      }
    }
    await tester.pump(const Duration(milliseconds: 16));
    if (noteField.evaluate().isNotEmpty) frames.add(_seen(tester));
  }
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
  return frames;
}

/// The room the open note holds after its end beyond the room every note
/// has there, half of what shows less a row: none once no keyboard is
/// awaited.
double _held(WidgetTester tester) {
  final field = NoteDriver(tester).state;
  final position = field.widget.scrollController.position;
  final view = position.viewportDimension;
  final room = math.max(0.0, view / 2 - field.layout.rowHeight);
  return position.maxScrollExtent + view - field.layout.heights!.total - room;
}

/// The caret's row is all in sight, just above the format bar.
void _expectAboveTheBar(WidgetTester tester) {
  final caret = _seen(tester).caret;
  final bar = tester.getRect(find.byKey(_bar));
  expect(bar.bottom, closeTo(_phone.height - _keyboard - 6, 0.01));
  expect(caret.bottom, lessThanOrEqualTo(bar.top));
  expect(caret.bottom, greaterThan(bar.top - 40));
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    store = MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  });

  final phones = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.android,
  });

  for (final (name, size) in [
    ('wide', Size(1280, 800)),
    ('tall', Size(800, 1280)),
  ]) {
    testWidgets('a tablet held $name opens with the keyboard down, as a phone '
        'does, unless Settings says ready to type (KAP-1049)', (tester) async {
      for (final putBack in [false, true]) {
        AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        store = MemoryStore();
        store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
        store.data['notes.v1'] = [
          {
            'id': 'groceries',
            'body': 'Groceries\nMilk',
            'createdAt': DateTime.now().millisecondsSinceEpoch,
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
          },
        ];
        if (putBack) store.data['readyToTypeOnOpen.v1'] = true;
        final notes = NotesStore(store);
        await notes.load();
        prefs = LayoutPrefs(store)..load();
        prefs.lastOpenedNoteId = 'groceries';
        await tester.pumpWidget(
          KapyNotesApp(
            key: ValueKey(putBack),
            store: store,
            notes: notes,
            rates: RatesRepository(store),
            prefs: prefs,
            shortcuts: ShortcutPrefs(store)..load(),
          ),
        );
        await tester.pumpAndSettle();
        expect(noteField, findsOneWidget);
        expect(
          tester.widget<NoteField>(noteField).focusNode.hasFocus,
          putBack,
          reason: 'ready to type: $putBack',
        );
        expect(
          tester.testTextInput.isVisible,
          putBack,
          reason: 'ready to type: $putBack',
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
    }, variant: phones);
  }

  testWidgets('by default a long note opened again, with a caret left low in '
      'it, opens at its top with the keyboard down', (tester) async {
    await _pump(tester, caret: _lowCaret, putBack: false);
    await tester.tap(find.widgetWithText(NoteRow, _title));
    await tester.pumpAndSettle();
    final field = tester.widget<NoteField>(noteField);
    expect(field.focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(field.scrollController.offset, 0);
    expect(find.byKey(_bar), findsNothing);
  }, variant: phones);

  for (final (name, caret) in [
    ('a caret left low in it earlier today', _lowCaret),
    ('a new session at its end', null),
  ]) {
    testWidgets('a long note opened again, with $name, is where it ends up '
        'from its first frame, and the keyboard sliding in moves nothing', (
      tester,
    ) async {
      await _pump(tester, caret: caret);
      await _open(tester);
      _expectAboveTheBar(tester);
      await _home(tester);

      final frames = await _open(tester);
      final settled = _seen(tester);
      for (final (index, frame) in frames.indexed) {
        expect(
          frame.offset,
          settled.offset,
          reason: 'frame ${index + 1} scrolled the note',
        );
        expect(frame.caret.top, settled.caret.top);
      }
      _expectAboveTheBar(tester);
    }, variant: phones);
  }

  testWidgets('a keyboard that takes most of a second to start, as an '
      "Android emulator's does, finds a note opened at its end already in "
      'place', (tester) async {
    await _pump(tester);
    await _open(tester);
    await _home(tester);

    // 50 frames of 16 ms: 800 ms before it moves.
    final frames = await _open(tester, late: 50);
    final settled = _seen(tester);
    for (final (index, frame) in frames.indexed) {
      expect(
        frame.offset,
        settled.offset,
        reason: 'frame ${index + 1} scrolled the note',
      );
    }
    _expectAboveTheBar(tester);
  }, variant: phones);

  testWidgets('the first time, with no keyboard seen yet, the note follows '
      'the keyboard up and remembers the room it took', (tester) async {
    await _pump(tester, caret: _lowCaret);
    expect(prefs.keyboardRoom(_phone.width), isNull);
    final frames = await _open(tester);
    expect(frames.last.offset, greaterThan(frames.first.offset));
    _expectAboveTheBar(tester);
    final room = prefs.keyboardRoom(_phone.width);
    expect(room, isNotNull);
    expect(room, greaterThan(_keyboard - 100));
    expect((LayoutPrefs(store)..load()).keyboardRoom(_phone.width), room);
    expect((LayoutPrefs(store)..load()).keyboardRoom(_phone.height), isNull);
  }, variant: phones);

  testWidgets('a keyboard that stops on its way up, on a phone too busy to '
      'move it, is measured once it is all the way up, and the note opened '
      'again stays still through the same stop', (tester) async {
    await _pump(tester);
    // 44 frames of 16 ms: the keyboard stands still for 700 ms.
    await _open(tester, stall: 44);
    final room = prefs.keyboardRoom(_phone.width)!;
    expect(room, greaterThan(_keyboard - 100));
    await _home(tester);

    final frames = await _open(tester, stall: 44);
    final settled = _seen(tester);
    for (final (index, frame) in frames.indexed) {
      expect(
        frame.offset,
        settled.offset,
        reason: 'frame ${index + 1} scrolled the note',
      );
    }
    _expectAboveTheBar(tester);
    expect(prefs.keyboardRoom(_phone.width), room);
  }, variant: phones);

  testWidgets('a keyboard reported taller than the window for a frame, as '
      'a busy iOS simulator once did, moves nothing', (tester) async {
    await _pump(tester, caret: _lowCaret);
    await _open(tester);
    await _home(tester);

    final frames = await _open(tester, spike: true);
    final settled = _seen(tester);
    for (final (index, frame) in frames.indexed) {
      expect(
        frame.offset,
        settled.offset,
        reason: 'frame ${index + 1} scrolled the note',
      );
    }
    _expectAboveTheBar(tester);
  }, variant: phones);

  testWidgets('a keyboard reported taller than the window for a frame, as '
      'iOS did in Phones 51840529037, is no keyboard for that frame: the page '
      'keeps its bar and its height, and the note stays where it is '
      '(KAP-994)', (tester) async {
    await _pump(tester, caret: _lowCaret);
    await _open(tester);
    final bar = tester.getRect(find.byKey(_bar));
    final before = _seen(tester);

    tester.view.viewInsets = const FakeViewPadding(bottom: 8301);
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byKey(_bar), findsOneWidget, reason: 'the bar stays');
    final page = tester.getSize(find.byType(NoteField));
    expect(page.height, greaterThan(0));
    tester.view.viewInsets = const FakeViewPadding(bottom: _keyboard - 2);
    await tester.pump(const Duration(milliseconds: 16));
    tester.view.viewInsets = const FakeViewPadding(bottom: _keyboard);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pumpAndSettle();

    expect(_seen(tester).offset, before.offset);
    expect(tester.getRect(find.byKey(_bar)), bar);
  }, variant: phones);

  testWidgets('a smaller keyboard than last time still ends with the caret '
      'in sight, holds no room past it after 5 s, and is remembered', (
    tester,
  ) async {
    await _pump(tester);
    await _open(tester);
    final room = prefs.keyboardRoom(_phone.width)!;
    await _home(tester);

    await _open(tester, keyboard: _keyboard - 60);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    final scroll = tester.widget<NoteField>(noteField).scrollController;
    final bar = tester.getRect(find.byKey(_bar));
    final caret = _seen(tester).caret;
    expect(caret.bottom, lessThanOrEqualTo(bar.top));
    expect(scroll.offset, lessThanOrEqualTo(scroll.position.maxScrollExtent));
    expect(_held(tester), moreOrLessEquals(0));
    expect(prefs.keyboardRoom(_phone.width), closeTo(room - 60, 0.01));
  }, variant: phones);

  testWidgets('a keyboard put away with the note still open gives back the '
      'room held for it at once', (tester) async {
    await _pump(tester);
    await _open(tester);
    await _home(tester);

    await _open(tester, keyboard: _keyboard - 60);
    final open = tester.widget<NoteField>(noteField).scrollController;
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump(const Duration(milliseconds: 16));
    final down = open.position.maxScrollExtent;
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(open.position.maxScrollExtent, down);
    expect(prefs.keyboardRoom(_phone.width), greaterThan(0));
  }, variant: phones);

  testWidgets('a keyboard that never comes, as with one plugged in, has its '
      'room held for 5 s and then none, and not held again', (tester) async {
    await _pump(tester);
    await _open(tester);
    await _home(tester);
    final room = prefs.keyboardRoom(_phone.width)!;

    await tester.tap(find.widgetWithText(NoteRow, _title));
    await tester.pumpAndSettle();
    double gap() =>
        tester.getRect(noteField).bottom - _seen(tester).caret.bottom;
    expect(gap(), greaterThan(room - 40));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(_held(tester), moreOrLessEquals(0));
    expect(gap(), greaterThanOrEqualTo(0));
    expect(
      gap(),
      lessThan(40),
      reason: 'the note comes down by the room it held, not left in the room',
    );
    expect(prefs.keyboardRoom(_phone.width), isNull);
    expect((LayoutPrefs(store)..load()).keyboardRoom(_phone.width), isNull);

    await _home(tester);
    await tester.tap(find.widgetWithText(NoteRow, _title));
    await tester.pumpAndSettle();
    expect(gap(), lessThan(40), reason: 'the plugged-in keyboard opens again');
  }, variant: phones);
}
