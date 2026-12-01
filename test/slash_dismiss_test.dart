import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart'
    show
        MemoryStore,
        notes,
        openNoteField,
        prefs,
        pumpApp,
        rates,
        shortcuts,
        showNotesList,
        store;
import 'support/desk.dart';
import 'support/note_driver.dart';
import 'test_fonts.dart';

/// KAP-565: a "/" typed to open the slash menu is gone again when the menu is
/// dismissed, never reaches the notes list while the menu is open, and stays
/// as written when the person writes on into something that is not a
/// command.
void main() {
  setUpAll(loadTestFonts);

  final desktop = TargetPlatformVariant({
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  });
  final phones = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.android,
  });
  final menu = find.byKey(const ValueKey('slash-command-menu'));

  /// Opens a note that reads [body] with the caret at [caret], its end by
  /// default.
  Future<Desk> open(WidgetTester tester, String body, {int? caret}) async {
    final desk = Desk(tester);
    await desk.open(body, results: true);
    desk.note.controller.selection = TextSelection.collapsed(
      offset: caret ?? body.length,
    );
    await desk.settle();
    return desk;
  }

  /// Types "/" and a search for Checklist under a note's first line.
  Future<Desk> search(WidgetTester tester) async {
    final desk = await open(tester, 'Groceries\n');
    await desk.type('/chec');
    expect(menu, findsOneWidget);
    expect(desk.text, 'Groceries\n/chec');
    return desk;
  }

  /// A press that takes real time between down and up, by mouse or finger.
  Future<void> press(
    WidgetTester tester,
    Offset where,
    PointerDeviceKind kind,
  ) async {
    final gesture = await tester.startGesture(where, kind: kind);
    await tester.pump(const Duration(milliseconds: 60));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  void leaveNote(WidgetTester tester) =>
      tester.widget<NoteField>(noteField).focusNode.unfocus();

  for (final (platforms, name, kind) in [
    (desktop, 'on a Mac or PC', PointerDeviceKind.mouse),
    (phones, 'on a phone', PointerDeviceKind.touch),
  ]) {
    group('dismissing the menu $name', () {
      testWidgets('Esc takes out the "/" and the search after it', (
        tester,
      ) async {
        final desk = await search(tester);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await desk.settle();

        expect(menu, findsNothing);
        expect(desk.text, 'Groceries\n');
        expect(desk.stored, 'Groceries\n');
      }, variant: platforms);

      testWidgets('a press elsewhere in the note takes them out', (
        tester,
      ) async {
        final desk = await search(tester);

        await press(tester, desk.on('Groceries', 3), kind);

        expect(menu, findsNothing);
        expect(desk.text, 'Groceries\n');
        expect(desk.stored, 'Groceries\n');
      }, variant: platforms);

      testWidgets('a press outside the note takes them out', (tester) async {
        final desk = await search(tester);

        await press(tester, const Offset(700, 20), kind);

        expect(menu, findsNothing);
        expect(desk.text, 'Groceries\n');
        expect(desk.stored, 'Groceries\n');
      }, variant: platforms);

      testWidgets('leaving the note takes them out', (tester) async {
        final desk = await search(tester);

        leaveNote(tester);
        await desk.settle();

        expect(menu, findsNothing);
        expect(desk.text, 'Groceries\n');
        expect(desk.stored, 'Groceries\n');
      }, variant: platforms);

      testWidgets('the list never sees the "/" while the menu is open', (
        tester,
      ) async {
        final desk = await open(tester, 'Groceries\n');

        await desk.type('/');
        expect(menu, findsOneWidget);
        expect(desk.stored, 'Groceries\n');
        await desk.type('chec');
        expect(menu, findsOneWidget);
        expect(desk.stored, 'Groceries\n');
      }, variant: platforms);

      testWidgets('a "/" line that was already in the note stays', (
        tester,
      ) async {
        final desk = await open(tester, 'Groceries\n/usr\n', caret: 14);
        await desk.type('x');
        expect(menu, findsOneWidget);

        leaveNote(tester);
        await desk.settle();

        expect(menu, findsNothing);
        expect(desk.text, 'Groceries\n/usrx\n');
        expect(desk.stored, 'Groceries\n/usrx\n');
      }, variant: platforms);
    });

    group('writing on $name', () {
      for (final written in [
        '1/2',
        '100 / 4',
        'and/or',
        '1/12/2026',
        '/usr/bin',
      ]) {
        testWidgets('"$written" keeps every character', (tester) async {
          final desk = await open(tester, 'Sums\n');

          await desk.type(written);
          expect(menu, findsNothing);
          expect(desk.text, 'Sums\n$written');
          expect(desk.stored, 'Sums\n$written');

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          leaveNote(tester);
          await desk.settle();
          expect(desk.text, 'Sums\n$written');
          expect(desk.stored, 'Sums\n$written');
        }, variant: platforms);
      }

      testWidgets('a sentence after "/" stays when the note is left', (
        tester,
      ) async {
        final desk = await open(tester, 'Groceries\n');

        await desk.type('/remember the milk at 5');
        expect(desk.stored, 'Groceries\n/remember the milk at 5');

        leaveNote(tester);
        await desk.settle();
        expect(desk.text, 'Groceries\n/remember the milk at 5');
        expect(desk.stored, 'Groceries\n/remember the milk at 5');
      }, variant: platforms);

      testWidgets('a calculation with "/" still works it out', (tester) async {
        final desk = await open(tester, 'Sums\n');

        await desk.type('100 / 4');

        expect(find.textContaining('25'), findsWidgets);
        expect(desk.text, 'Sums\n100 / 4');
      }, variant: platforms);
    });
  }

  group('picking a command', () {
    testWidgets('Enter on a Mac or PC puts it in place of the "/" and its '
        'search', (tester) async {
      final desk = await search(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await desk.settle();

      expect(menu, findsNothing);
      expect(desk.text, 'Groceries\n- [ ] ');
      expect(desk.stored, 'Groceries\n- [ ] ');
    }, variant: desktop);

    testWidgets('a tap on a phone does too', (tester) async {
      final desk = await search(tester);

      await tester.tap(find.byKey(const ValueKey('slash-command-checklist')));
      await desk.settle();

      expect(menu, findsNothing);
      expect(desk.text, 'Groceries\n- [ ] ');
      expect(desk.stored, 'Groceries\n- [ ] ');
    }, variant: phones);
  });

  testWidgets('one Undo after Esc brings the "/" and its search back, and '
      'they are kept from then on', (tester) async {
    final desk = await search(tester);
    await tester.pump(const Duration(seconds: 1));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await desk.settle();
    await tester.pump(const Duration(seconds: 1));
    expect(desk.text, 'Groceries\n');

    await desk.key(LogicalKeyboardKey.keyZ, primary: true);
    await desk.settle();
    expect(desk.text, 'Groceries\n/chec');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await desk.settle();
    expect(menu, findsNothing);
    expect(desk.text, 'Groceries\n/chec');
    expect(desk.stored, 'Groceries\n/chec');
    await tester.pump(const Duration(seconds: 1));
  }, variant: desktop);

  group('in the app', () {
    setUp(() {
      store = MemoryStore();
      notes = NotesStore(store);
      prefs = LayoutPrefs(store);
      rates = RatesRepository(store);
      shortcuts = ShortcutPrefs(store);
    });
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    Finder listed(String text) => find.descendant(
      of: find.byType(NoteRow),
      matching: find.textContaining(text, findRichText: true),
    );

    /// Types a "/" on a new line at the end of the open note.
    Future<String> typeSlash(WidgetTester tester) async {
      final field = openNoteField(tester);
      field.focusNode.requestFocus();
      await tester.pump();
      final before = field.controller.text;
      field.controller.selection = TextSelection.collapsed(
        offset: before.length,
      );
      await tester.pump();
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: '$before/',
          selection: TextSelection.collapsed(offset: before.length + 1),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(menu, findsOneWidget);
      return before;
    }

    testWidgets('the notes list shows the note without the "/", and Esc '
        'leaves it as it was', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      final note = notes.create(body: 'Groceries\nOat milk\n');
      await pumpApp(tester);
      await showNotesList(tester);
      expect(listed('Oat milk'), findsOneWidget);

      final before = await typeSlash(tester);
      await tester.pumpAndSettle();
      expect(menu, findsOneWidget);
      expect(notes.byId(note.id)!.body, isNot(contains('/')));
      expect(listed('/'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(openNoteField(tester).controller.text, before);
      expect(notes.byId(note.id)!.body, isNot(contains('/')));
      expect(listed('/'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a sentence after "/" is kept when another note is opened '
        'while the menu finds no command', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      final groceries = notes.create(body: 'Groceries\nOat milk\n');
      notes.create(body: 'Reading list\nDune\n');
      await pumpApp(tester);
      await showNotesList(tester);
      await tester.tap(find.widgetWithText(NoteRow, 'Groceries'));
      await tester.pumpAndSettle();

      final before = await typeSlash(tester);
      const sentence = '/remember the milk at 5';
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: '$before$sentence',
          selection: TextSelection.collapsed(
            offset: before.length + sentence.length,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('No matching commands'), findsOneWidget);

      await tester.tap(find.widgetWithText(NoteRow, 'Reading list'));
      await tester.pumpAndSettle();
      expect(notes.byId(groceries.id)!.body, '$before$sentence');
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets("Android's Back takes the \"/\" out with the menu", (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      final note = notes.create(body: 'Phone budget\n6 * 7\n');
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);
      await tester.tap(find.widgetWithText(NoteRow, 'Phone budget'));
      await tester.pumpAndSettle();

      final before = await typeSlash(tester);
      expect(notes.byId(note.id)!.body, isNot(contains('/')));

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(openNoteField(tester).controller.text, before);
      expect(notes.byId(note.id)!.body, isNot(contains('/')));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });
}
