import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/data/editor_workspace.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/writing_streak.dart';
import 'package:kapy_notes/ui/context_menu.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:kapy_notes/ui/sidebar_timestamp.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'support/clock.dart';
import 'test_fonts.dart';

/// Delete in a note's right-click menu, and the question in front of it.

late MemoryStore store;
late NotesStore notes;
late LayoutPrefs prefs;

class _OpenGate implements HiddenNotesGate {
  @override
  Future<bool> ensureConfigured(BuildContext context) async => true;

  @override
  Future<bool> unlock(BuildContext context) async => true;

  @override
  Future<bool> isConfigured() async => true;

  @override
  Future<bool> usesPin() async => false;

  @override
  Future<bool> changePin(BuildContext context) async => false;
}

/// The desktop app on a Mac with the list beside the page, holding [bodies]
/// newest last: First, Second, Third reads Third, Second, First down the
/// list.
Future<void> _pump(
  WidgetTester tester, {
  List<String> bodies = const ['First', 'Second', 'Third'],
  TargetPlatform platform = TargetPlatform.macOS,
  TagStore? tags,
  FolderStore? folders,
  NoteDayStore? days,
  List<String>? open,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  tester.view.physicalSize = const Size(1100, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await notes.load();
  for (final body in bodies) {
    notes.create();
    notes.updateBody(notes.notes.first.id, body);
  }
  if (open != null) {
    store.data[EditorWorkspace.storeKey] = {
      'shown': WritingStreak.dayOf(notes.now()),
      'tabs': [
        for (final title in open)
          {
            'panes': [_note(title).id],
          },
      ],
      'tab': 0,
    };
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
      hiddenNotesGate: _OpenGate(),
      tags: tags,
      folders: folders,
      days: days,
    ),
  );
  await tester.pumpAndSettle();
}

Note _note(String title) => notes.allNotes.singleWhere((n) => n.title == title);

/// [title]'s row in its day, not its pinned tile over the days.
Finder _row(String title) => find.ancestor(
  of: find.text(title),
  matching: find.byWidgetPredicate(
    (widget) => widget is NoteRow && widget.style != NoteRowStyle.tile,
  ),
);

/// The list's rows, top to bottom.
List<String> _titles(WidgetTester tester) => [
  for (final row in tester.widgetList<NoteRow>(find.byType(NoteRow)))
    row.note.title,
];

Finder _item(String action, Note note) =>
    find.byKey(ValueKey('$action-note-${note.id}'));

Future<void> _rightClick(WidgetTester tester, String title) async {
  await tester.tap(_row(title), buttons: kSecondaryButton);
  await tester.pumpAndSettle();
}

/// Right-clicks [title] and chooses its delete.
Future<void> _delete(WidgetTester tester, String title) async {
  final note = _note(title);
  await _rightClick(tester, title);
  await tester.tap(_item('delete', note));
  await tester.pumpAndSettle();
}

Future<void> _show(WidgetTester tester, NotesShow show) async {
  await tester.tap(find.byKey(const ValueKey('notes-view')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('notes-filter-${show.name}')));
  await tester.pumpAndSettle();
}

KapyMenuAction _action(WidgetTester tester, Finder item) => tester
    .widget<KapyMenuActionRow>(
      find.descendant(of: item, matching: find.byType(KapyMenuActionRow)),
    )
    .action;

void main() {
  setUpAll(loadTestFonts);

  setUp(() {
    store = MemoryStore();
    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
  });

  testWidgets("a row's right-click menu ends with Delete note, in the "
      'warning colour, after Archive note, with no ellipsis: on a computer '
      'no question follows (KAP-1049)', (tester) async {
    await _pump(tester);
    final second = _note('Second');

    await _rightClick(tester, 'Second');

    final delete = _item('delete', second);
    final archive = _item('archive', second);
    expect(delete, findsOneWidget);
    expect(_action(tester, delete).label, 'Delete note');
    expect(_action(tester, delete).destructive, isTrue);
    // Only destruction takes the warning colour; archiving is its own
    // quiet action, in T1 with a T2 icon.
    expect(_action(tester, archive).destructive, isFalse);
    // The key archives in the list, so only Archive names it.
    expect(_action(tester, delete).hint, isNull);
    expect(_action(tester, archive).hint, '⌘⌫');
    expect(
      tester.getTopLeft(delete).dy,
      greaterThan(tester.getTopLeft(archive).dy),
    );
    final text = find.descendant(
      of: delete,
      matching: find.text('Delete note'),
    );
    expect(
      tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
      isFalse,
    );
  });

  testWidgets('a pinned row offers it too', (tester) async {
    await _pump(tester);
    final first = _note('First');
    notes.togglePinned(first.id);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: _row('First'),
        matching: find.byKey(const ValueKey('note-row-pin')),
      ),
      findsOneWidget,
    );

    await _rightClick(tester, 'First');

    expect(_action(tester, _item('delete', first)).label, 'Delete note');
  });

  testWidgets('on a computer Delete note moves the note to Recently deleted '
      'at once, with Undo, which puts it back (KAP-1049)', (tester) async {
    await _pump(tester);
    final second = _note('Second');

    await _delete(tester, 'Second');

    expect(find.byType(AlertDialog), findsNothing);
    expect(_row('Second'), findsNothing);
    expect(notes.byId(second.id)!.isTrashed, isTrue);
    expect(find.text('Moved to Recently deleted'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(notes.byId(second.id)!.isTrashed, isFalse);
    expect(_row('Second'), findsOneWidget);
  });

  testWidgets('asks first about a note nobody named by its first words', (
    tester,
  ) async {
    store.data['askBeforeDeleting.v1'] = true;
    await _pump(
      tester,
      bodies: ['First', '${Note.untitled}\nDentist on Friday'],
    );

    await tester.tap(_row('Dentist on Friday'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(
      _item(
        'delete',
        notes.allNotes.singleWhere((n) => n.name == 'Dentist on Friday'),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Moves "Dentist on Friday" to Recently deleted. You can put it back '
        'for 30 days.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('turned on in Settings, it asks first, and moves the note to '
      'Recently deleted once the answer is yes', (tester) async {
    store.data['askBeforeDeleting.v1'] = true;
    await _pump(tester);
    final second = _note('Second');

    await _delete(tester, 'Second');

    expect(find.text('Delete note?'), findsOneWidget);
    expect(
      find.text(
        'Moves "Second" to Recently deleted. You can put it back for 30 days.',
      ),
      findsOneWidget,
    );
    final box = find.byKey(const ValueKey('delete-stop-asking'));
    expect(
      find.descendant(of: box, matching: find.text('Don’t ask again')),
      findsOneWidget,
    );
    expect(tester.widget<CheckboxListTile>(box).value, isFalse);
    // Nothing has gone before the answer.
    expect(notes.byId(second.id), isNotNull);

    await tester.tap(find.byKey(const ValueKey('confirm-delete')));
    await tester.pumpAndSettle();

    expect(_row('Second'), findsNothing);
    expect(find.text('Moved to Recently deleted'), findsOneWidget);
    expect(prefs.askBeforeDeleting, isTrue);
    // Nothing more happens once its notice goes: it waits in Recently
    // deleted, and nothing says it is gone for good.
    Toast.debugTimeUp();
    await tester.pumpAndSettle();
    expect(notes.byId(second.id)!.isTrashed, isTrue);
    expect(notes.trashedNotes.map((note) => note.id), [second.id]);
    expect(notes.notes.map((note) => note.id), isNot(contains(second.id)));
    expect(notes.archivedNotes, isEmpty);
    expect(notes.tombstones, isEmpty);

    // Unticked, so the next one asks again.
    await _delete(tester, 'First');
    expect(find.text('Delete note?'), findsOneWidget);
  });

  testWidgets('Don’t ask again, ticked and answered yes, stops the question '
      'for single deletes', (tester) async {
    store.data['askBeforeDeleting.v1'] = true;
    await _pump(tester);
    final second = _note('Second');
    final first = _note('First');

    await _delete(tester, 'Second');
    await tester.tap(find.byKey(const ValueKey('delete-stop-asking')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const ValueKey('delete-stop-asking')),
          )
          .value,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('confirm-delete')));
    await tester.pumpAndSettle();

    expect(_row('Second'), findsNothing);
    expect(prefs.askBeforeDeleting, isFalse);
    expect(store.data['askBeforeDeleting.v1'], isFalse);

    // No question to follow, so no ellipsis either.
    await _rightClick(tester, 'First');
    expect(_action(tester, _item('delete', first)).label, 'Delete note');
    await tester.tap(_item('delete', first));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(_row('First'), findsNothing);
    expect(find.text('Moved to Recently deleted'), findsOneWidget);
    Toast.debugTimeUp();
    await tester.pumpAndSettle();
    expect(notes.trashedNotes.map((note) => note.id), [first.id, second.id]);
    expect(notes.tombstones, isEmpty);
  });

  testWidgets('Don’t ask again counts only with a yes', (tester) async {
    store.data['askBeforeDeleting.v1'] = true;
    await _pump(tester);
    final second = _note('Second');

    await _delete(tester, 'Second');
    await tester.tap(find.byKey(const ValueKey('delete-stop-asking')));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(notes.byId(second.id), isNotNull);
    expect(notes.tombstones, isEmpty);
    expect(prefs.askBeforeDeleting, isTrue);
    await _delete(tester, 'Second');
    expect(find.text('Delete note?'), findsOneWidget);
  });

  testWidgets('deleting the open note closes its tab, bringing the tab beside '
      'it forward, and opens nothing in its place', (tester) async {
    notes = NotesStore(store, now: noonClock());
    await _pump(tester, open: ['Third']);
    prefs.askBeforeDeleting = false;
    final tabs = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('close-tab-'),
    );
    expect(tester.widget<NoteRow>(_row('Third')).selected, isTrue);
    await tester.tap(_row('Second'));
    await tester.pumpAndSettle();
    expect(tester.widget<NoteRow>(_row('Second')).selected, isTrue);
    expect(tabs, findsNWidgets(2));

    await _delete(tester, 'Second');

    expect(_row('Second'), findsNothing);
    expect(tabs, findsOneWidget);
    expect(tester.widget<NoteRow>(_row('Third')).selected, isTrue);
    expect(tester.widget<NoteRow>(_row('First')).selected, isFalse);

    await _delete(tester, 'Third');

    expect(tabs, findsNothing);
    expect(tester.widget<NoteRow>(_row('First')).selected, isFalse);
    final now = notes.now();
    expect(
      find.text(
        SidebarTimestamp.fullDay(DateTime(now.year, now.month, now.day)),
      ),
      findsOneWidget,
    );
  });

  testWidgets('with the question off, several archived notes picked go at '
      'once with Undo, and Delete all still asks, never offering to stop '
      'asking (KAP-1049)', (tester) async {
    await _pump(tester);
    prefs.askBeforeDeleting = false;
    for (final note in [...notes.notes]) {
      notes.archive(note.id);
    }
    await tester.pumpAndSettle();
    await _show(tester, NotesShow.archive);

    await tester.tap(find.byKey(const ValueKey('archive-start-selecting')));
    await tester.pumpAndSettle();
    await tester.tap(_row('First'));
    await tester.tap(_row('Second'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('picked-delete')));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(notes.archivedNotes.map((note) => note.title), ['Third']);
    expect(find.text('Undo'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('archive-delete-all')));
    await tester.pumpAndSettle();
    expect(find.text('Delete all archived notes?'), findsOneWidget);
    expect(find.byKey(const ValueKey('delete-stop-asking')), findsNothing);
  });

  testWidgets('in the archive, with the question off, the key deletes at once '
      'and the list keeps the keyboard for the next press', (tester) async {
    store.data['readyToTypeOnOpen.v1'] = false;
    await _pump(tester);
    prefs.askBeforeDeleting = false;
    for (final note in [...notes.notes]) {
      notes.archive(note.id);
    }
    await tester.pumpAndSettle();
    await _show(tester, NotesShow.archive);
    await tester.tap(_row('Third'));
    await tester.pumpAndSettle();

    Future<void> press() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
    }

    await press();
    expect(find.byType(AlertDialog), findsNothing);
    expect(notes.archivedNotes, hasLength(2));
    await press();
    expect(notes.archivedNotes, hasLength(1));
  });

  for (final (platform, binding, label) in [
    (
      TargetPlatform.macOS,
      const ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyD,
        physicalKey: PhysicalKeyboardKey.keyD,
        meta: true,
        shift: true,
      ),
      '⇧⌘D',
    ),
    (
      TargetPlatform.windows,
      const ShortcutBinding(
        logicalKey: LogicalKeyboardKey.backspace,
        physicalKey: PhysicalKeyboardKey.backspace,
        control: true,
      ),
      'Ctrl+Backspace',
    ),
    (
      TargetPlatform.linux,
      const ShortcutBinding(
        logicalKey: LogicalKeyboardKey.backspace,
        physicalKey: PhysicalKeyboardKey.backspace,
        control: true,
      ),
      'Ctrl+Backspace',
    ),
  ]) {
    testWidgets('on ${platform.name}, Archive note names the chord the '
        'person bound, as the menu names Open in new tab', (tester) async {
      (ShortcutPrefs(store)..load()).update(ShortcutAction.deleteNote, binding);
      notes = NotesStore(store, now: noonClock());
      await _pump(tester, platform: platform, open: ['Third']);
      final second = _note('Second');

      await _rightClick(tester, 'Second');

      expect(_action(tester, _item('archive', second)).hint, label);
      expect(
        _action(tester, _item('open-tab', second)).hint,
        platform == TargetPlatform.macOS ? '⌘↵' : 'Ctrl+Enter',
      );
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      await tester.tap(_row('Second'));
      await tester.pumpAndSettle();
      final modifier = binding.meta
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      if (binding.shift) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      }
      await tester.sendKeyEvent(binding.logicalKey);
      if (binding.shift) {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      }
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
      expect(notes.archivedNotes.single.title, 'Second');
    });
  }

  testWidgets('the archive and Hidden Notes offer the same Delete note, '
      'which moves the note to Recently deleted', (tester) async {
    await _pump(tester);
    final third = _note('Third');
    notes.archive(third.id);
    await tester.pumpAndSettle();
    await _show(tester, NotesShow.archive);

    await _rightClick(tester, 'Third');
    final delete = _item('delete', third);
    expect(_action(tester, delete).label, 'Delete note');
    // There the key deletes, so the item names it, after Restore.
    expect(_action(tester, delete).hint, '⌘⌫');
    expect(
      tester.getTopLeft(delete).dy,
      greaterThan(tester.getTopLeft(_item('restore', third)).dy),
    );
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    await _show(tester, NotesShow.all);
    final second = _note('Second');
    await _rightClick(tester, 'Second');
    await tester.tap(_item('hide', second));
    await tester.pumpAndSettle();
    await _show(tester, NotesShow.hidden);

    await _rightClick(tester, 'Second');
    expect(_action(tester, _item('delete', second)).label, 'Delete note');
    await tester.tap(_item('delete', second));
    await tester.pumpAndSettle();
    expect(find.text('Moved to Recently deleted'), findsOneWidget);
    expect(notes.byId(second.id)!.isTrashed, isTrue);
    expect(notes.hiddenNotes, isEmpty);
    expect(notes.tombstones, isEmpty);
  });

  group('Moved to Archive, with Undo', () {
    Future<void> archive(WidgetTester tester, String title) async {
      final note = _note(title);
      await _rightClick(tester, title);
      await tester.tap(_item('archive', note));
      await tester.pumpAndSettle();
    }

    testWidgets('offers Undo, which puts the note back in its place and '
        'opens it again where it was open', (tester) async {
      await _pump(tester);
      await tester.tap(_row('Second'));
      await tester.pumpAndSettle();

      await archive(tester, 'Second');
      expect(find.text('Moved to Archive'), findsOneWidget);
      final undo = tester.getRect(find.text('Undo'));
      final view = tester.getRect(find.text('View'));
      expect(undo.right, lessThan(view.left), reason: 'Undo comes first');
      expect(_titles(tester), ['Third', 'First']);
      expect(_note('Second').isArchived, isTrue);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(_note('Second').isArchived, isFalse);
      expect(_titles(tester), ['Third', 'Second', 'First']);
      expect(tester.widget<NoteRow>(_row('Second')).selected, isTrue);
      expect(prefs.lastOpenedNoteId, _note('Second').id);
    });

    testWidgets('keeps View after Undo, which opens Archive on the note', (
      tester,
    ) async {
      await _pump(tester);
      await archive(tester, 'Second');

      await tester.tap(find.text('View'));
      await tester.pumpAndSettle();
      expect(find.text('Moved to Archive'), findsNothing);
      expect(_note('Second').isArchived, isTrue);
      expect(_titles(tester), ['Second']);
      expect(tester.widget<NoteRow>(_row('Second')).selected, isTrue);
    });

    testWidgets('stays eight seconds, as a delete’s Undo does', (tester) async {
      final animated = Toast.debugAnimateLifetimeInTests;
      Toast.debugAnimateLifetimeInTests = true;
      addTearDown(() => Toast.debugAnimateLifetimeInTests = animated);
      await _pump(tester);

      await _rightClick(tester, 'Second');
      await tester.tap(_item('archive', _note('Second')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 7800));
      expect(find.text('Undo'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Undo'), findsNothing);
    });
  });

  group('Note deleted, with Undo', () {
    testWidgets('a second delete leaves the first in Recently deleted, and its '
        'own Undo puts that note back, pinned, in its place', (tester) async {
      await _pump(tester, bodies: ['First', 'Second', 'Third', 'Fourth']);
      prefs.askBeforeDeleting = false;
      final second = _note('Second');
      final third = _note('Third');
      notes.togglePinned(third.id);
      await tester.pumpAndSettle();
      final listed = _titles(tester);
      expect(listed, containsAll(['First', 'Second', 'Third', 'Fourth']));

      await _delete(tester, 'Second');
      await _delete(tester, 'Third');
      // The second delete leaves the first where it is, in Recently deleted.
      expect(notes.byId(second.id)!.isTrashed, isTrue);
      expect(notes.byId(third.id)!.isTrashed, isTrue);
      expect(notes.tombstones, isEmpty);
      expect(_row('Third'), findsNothing);
      expect(find.text('Moved to Recently deleted'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(_titles(tester), [
        for (final title in listed)
          if (title != 'Second') title,
      ]);
      expect(notes.byId(third.id)!.isTrashed, isFalse);
      expect(notes.isPinned(third.id), isTrue);
      expect(find.text('Moved to Recently deleted'), findsNothing);
      // Undo was the end of it: nothing changes once a later notice goes.
      Toast.debugTimeUp();
      await tester.pumpAndSettle();
      expect(notes.byId(third.id)!.isTrashed, isFalse);
      expect(notes.trashedNotes.map((note) => note.id), [second.id]);
      expect(notes.tombstones, isEmpty);
    });

    testWidgets('Undo puts the note back as it was: its place, pin, folder, '
        'tags, day, words and dates', (tester) async {
      final tags = TagStore(store);
      await tags.load();
      final folders = FolderStore(store);
      await folders.load();
      final days = NoteDayStore(store);
      await days.load();
      await _pump(tester, tags: tags, folders: folders, days: days);
      prefs.askBeforeDeleting = false;
      final second = _note('Second');
      final work = folders.create('Work')!;
      folders.file([second.id], work.id);
      final travel = tags.create('Travel')!;
      tags.addTag(second.id, travel.id);
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1);
      days.setDay(second.id, yesterday);
      notes.togglePinned(second.id);
      await tester.pumpAndSettle();
      final listed = _titles(tester);

      await _delete(tester, 'Second');
      expect(_row('Second'), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(_titles(tester), listed);
      expect(notes.byId(second.id)!.isTrashed, isFalse);
      expect(notes.byId(second.id)!.archivedAt, isNull);
      expect(notes.isPinned(second.id), isTrue);
      expect(folders.tree.folderOf(second.id), work.id);
      expect(tags.tagsOf(second.id).map((tag) => tag.id), [travel.id]);
      expect(days.dayOf(second.id), yesterday);
      expect(notes.tombstones, isEmpty);
    });

    testWidgets('Undo opens the note again where it was open', (tester) async {
      await _pump(tester);
      prefs.askBeforeDeleting = false;
      await tester.tap(_row('Second'));
      await tester.pumpAndSettle();

      await _delete(tester, 'Second');
      expect(tester.widget<NoteRow>(_row('First')).selected, isFalse);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(tester.widget<NoteRow>(_row('Second')).selected, isTrue);
      expect(tester.widget<NoteRow>(_row('First')).selected, isFalse);
      expect(prefs.lastOpenedNoteId, _note('Second').id);
    });

    testWidgets(
      'Undo leaves the open note alone once the reader has moved on',
      (tester) async {
        await _pump(tester);
        prefs.askBeforeDeleting = false;
        await tester.tap(_row('Second'));
        await tester.pumpAndSettle();
        await _delete(tester, 'Second');
        await tester.tap(_row('First'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(_row('Second'), findsOneWidget);
        expect(tester.widget<NoteRow>(_row('First')).selected, isTrue);
        expect(tester.widget<NoteRow>(_row('Second')).selected, isFalse);
      },
    );

    testWidgets(
      'a note not taken back stays in Recently deleted once its notice has '
      'gone',
      (tester) async {
        Toast.debugAnimateLifetimeInTests = true;
        addTearDown(() => Toast.debugAnimateLifetimeInTests = false);
        await _pump(tester);
        prefs.askBeforeDeleting = false;
        final second = _note('Second');

        await _rightClick(tester, 'Second');
        await tester.tap(_item('delete', second));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(_row('Second'), findsNothing);
        expect(find.text('Undo'), findsOneWidget);
        expect(notes.byId(second.id)!.isTrashed, isTrue);
        expect(notes.tombstones, isEmpty);

        await tester.pump(Toast.actionLifetime);
        await tester.pumpAndSettle();
        expect(find.text('Moved to Recently deleted'), findsNothing);
        expect(notes.trashedNotes.map((note) => note.id), [second.id]);
        expect(notes.tombstones, isEmpty);
      },
    );

    testWidgets('leaving the app while Undo shows leaves the note in Recently '
        'deleted, before a phone can close the app unseen', (tester) async {
      await _pump(tester);
      prefs.askBeforeDeleting = false;
      final second = _note('Second');
      await _delete(tester, 'Second');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(notes.isDeleting(second.id), isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      final relaunched = NotesStore(store);
      await relaunched.load();

      expect(relaunched.byId(second.id)!.isTrashed, isTrue);
      expect(relaunched.trashedNotes.map((note) => note.id), [second.id]);
      expect(relaunched.tombstones, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsNothing);
      expect(notes.byId(second.id)!.isTrashed, isTrue);
      expect(notes.tombstones, isEmpty);
    });

    testWidgets('the app killed while Undo shows keeps the note in Recently '
        'deleted for the next launch', (tester) async {
      await _pump(tester);
      prefs.askBeforeDeleting = false;
      final second = _note('Second');
      await _delete(tester, 'Second');
      expect(find.text('Undo'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      final relaunched = NotesStore(store);
      await relaunched.load();

      expect(relaunched.byId(second.id)?.body, 'Second');
      expect(relaunched.trashedNotes.map((note) => note.id), [second.id]);
      expect(relaunched.tombstones, isEmpty);
      expect(notes.byId(second.id)!.isTrashed, isTrue);
    });

    testWidgets('emptying the archive offers Undo for every note, which puts '
        'them back in order', (tester) async {
      await _pump(tester);
      for (final note in [...notes.notes]) {
        notes.archive(note.id);
      }
      await tester.pumpAndSettle();
      await _show(tester, NotesShow.archive);
      final listed = _titles(tester);
      expect(listed, hasLength(3));

      await tester.tap(find.byKey(const ValueKey('archive-delete-all')));
      await tester.pumpAndSettle();
      expect(find.text('Delete all archived notes?'), findsOneWidget);
      expect(
        find.text(
          'Moves these 3 notes to Recently deleted. You can put them back '
          'for 30 days.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('confirm-delete')));
      await tester.pumpAndSettle();
      expect(notes.archivedNotes, isEmpty);
      expect(notes.trashedNotes, hasLength(3));
      expect(find.text('Moved 3 notes to Recently deleted'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(_titles(tester), listed);
      expect(notes.archivedNotes, hasLength(3));
      expect(notes.trashedNotes, isEmpty);
      expect(notes.tombstones, isEmpty);
    });
  });
}
