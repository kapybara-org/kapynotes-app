import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/popup_keyboard.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/command_menu.dart';
import 'package:kapy_notes/ui/keycap.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ask_bar.dart' show KapyPageBar;
import 'package:kapy_notes/ui/reminders/reminder_notices.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:kapy_notes/ui/tag_colours.dart';
import 'package:kapy_notes/ui/tag_ui.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:material_ui/material_ui.dart';

import 'kapy_icon_finder.dart';
import 'test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'command-menu-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  late NotesStore notes;
  late ShortcutPrefs shortcuts;
  late TaskBoard board;
  late _MemoryStore memory;
  CommandChoice? chosen;

  /// Notes about a trip to Sintra in every place a note can be: two notes,
  /// a task in one of them, a drawing, one archived and one hidden.
  Future<void> setUpNotes(WidgetTester tester) async {
    final store = memory = _MemoryStore();
    notes = NotesStore(store, now: () => DateTime(2026, 11, 17, 16, 40));
    shortcuts = ShortcutPrefs(store)..load();
    final library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
    );
    await notes.load();
    await library.load();
    notes.create(
      body: 'Goals - Oct 2026\nSee Sintra and Cascais before December',
    );
    notes.create(
      body:
          'Trip budget\nGo to Sintra on a weekday. The weekend queues are '
          'brutal.\n☐ Book the Sintra train tickets',
    );
    final drawing = notes.create(drawing: true);
    notes.updateDrawing(
      drawing.id,
      NoteDrawing.empty,
      title: 'Sintra day route',
    );
    notes.archive(notes.create(body: 'Old Sintra plan').id);
    notes.hide(notes.create(body: 'Secret Sintra gift').id);
    final tasks = TasksController(
      notes: notes,
      library: library,
      canEdit: (_) => true,
    );
    await tasks.reconcileNow();
    board = tasks.read();
    chosen = null;
    addTearDown(() {
      tasks.dispose();
      library.dispose();
    });
  }

  Future<void> pumpMenu(
    WidgetTester tester, {
    LibrarySpace space = LibrarySpace.notes,
    bool hiddenUnlocked = false,
    bool withSettings = false,
    List<String> recentIds = const [],
    bool askKapyAi = false,
    TagShelf? tags,
    Note? tagNote,
    Note? fileNote,
    ({Note note, String action})? timeNote,
    FolderTree? folders,
    bool phone = false,
    bool drawings = false,
    Future<void> Function(TaskItem item, {required bool done})? onSetTaskDone,
    List<FoundMeeting>? meetings,
    Rect? from,
    bool? focusMode,
    ValueListenable<MeetingRecorderState>? recording,
    Size? size,
    double textScale = 1,
    bool Function(String name)? canMakeNotebook,
  }) async {
    await tester.binding.setSurfaceSize(
      size ?? (phone ? const Size(393, 852) : const Size(1000, 900)),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: CommandMenu(
            notes: notes,
            shortcuts: shortcuts,
            space: space,
            destinations: const [
              LibrarySpace.notes,
              LibrarySpace.tasks,
              LibrarySpace.drawings,
            ],
            showHidden: true,
            recentIds: recentIds,
            displayTime: (instant) => instant,
            taskLabel: (note) => note.title,
            tasks: board,
            meetings: meetings,
            folders: folders,
            hiddenUnlocked: hiddenUnlocked,
            askKapyAi: askKapyAi,
            tags: tags,
            tagNote: tagNote,
            fileNote: fileNote,
            timeNote: timeNote,
            phone: phone,
            drawings: drawings,
            onSetTaskDone: onSetTaskDone,
            from: from,
            focusMode: focusMode,
            recording: recording,
            canMakeNotebook: canMakeNotebook,
            settingsIndex: withSettings
                ? (lend) => SettingsDialog(
                    onIndex: lend,
                    layoutPrefs: LayoutPrefs(memory)..load(),
                    shortcuts: shortcuts,
                    rates: RatesRepository(memory),
                    notes: notes,
                  )
                : null,
            onChosen: (choice) => chosen = choice,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder row(String title) => find.byKey(ValueKey('command-menu-row-$title'));

  /// A group's heading among the results, never the scope pill of the same
  /// name over them.
  Finder groupHeading(String words) => find.byElementPredicate((element) {
    if (element.widget case Text(:final data) when data == words) {
      var pill = false;
      element.visitAncestorElements((above) {
        final key = above.widget.key;
        pill =
            key is ValueKey<String> && key.value.startsWith('command-scope-');
        return !pill;
      });
      return !pill;
    }
    return false;
  });

  /// The words [title]'s row lights in the accent, with their weights.
  List<(String, FontWeight?)> marked(WidgetTester tester, String title) {
    final accent = tester.element(row(title)).palette.accentText;
    return [
      for (final paragraph in tester.widgetList<RichText>(
        find.descendant(of: row(title), matching: find.byType(RichText)),
      ))
        ...() {
          final words = <(String, FontWeight?)>[];
          paragraph.text.visitChildren((span) {
            if (span is TextSpan &&
                span.text != null &&
                span.style?.color == accent) {
              words.add((span.text!, span.style?.fontWeight));
            }
            return true;
          });
          return words;
        }(),
    ];
  }

  /// The keys printed at the field's end, in order.
  List<String> fieldEndKeys(WidgetTester tester) => [
    for (final cap in tester.widgetList<Keycap>(
      find.descendant(
        of: find.byKey(const ValueKey('command-menu-keys')),
        matching: find.byType(Keycap),
      ),
    ))
      cap.label,
  ];

  String? keycapOn(WidgetTester tester, String title) {
    final caps = find.descendant(of: row(title), matching: find.byType(Keycap));
    return caps.evaluate().isEmpty ? null : tester.widget<Keycap>(caps).label;
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(
      find.byKey(const ValueKey('command-menu-field')),
      text,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('before typing: recent notes, then Create and Go to with the '
      'keys that work from here', (tester) async {
    await setUpNotes(tester);
    final recent = notes.notes.firstWhere(
      (note) => note.title == 'Trip budget',
    );
    await pumpMenu(tester, recentIds: [recent.id]);

    for (final heading in ['Recent', 'Create', 'Go to']) {
      expect(find.text(heading), findsOneWidget);
    }
    expect(row('Trip budget'), findsOneWidget);
    expect(keycapOn(tester, 'New note'), '⌘N');
    expect(keycapOn(tester, 'New task'), '⇧⌘N');
    expect(keycapOn(tester, 'New drawing'), '⇧⌘D');
    expect(keycapOn(tester, 'Notes'), '⌥⌘1');
    expect(keycapOn(tester, 'Tasks'), '⌥⌘2');
    expect(keycapOn(tester, 'Drawings'), '⌥⌘3');
    expect(keycapOn(tester, 'Archive'), '⌥⌘5');
    expect(keycapOn(tester, 'Settings'), '⌘,');
    expect(row('Hidden'), findsOneWidget);
    expect(row('Recently deleted'), findsOneWidget);
    expect(find.text('Search…'), findsOneWidget);
    expect(find.text('Ask AI'), findsNothing);
  });

  // KAP-1092: a meeting recorded by hand, on every computer, two steps away.
  group('the meeting recording, while meeting notes are on', () {
    final recording = Recording(
      call: null,
      startedAt: DateTime(2026, 12, 30, 10),
      hearing: MeetingHearing.callAndRoom,
    );

    testWidgets('Record meeting is among Create before typing', (tester) async {
      await setUpNotes(tester);
      final recorder = ValueNotifier<MeetingRecorderState>(
        const NotRecording(),
      );
      addTearDown(recorder.dispose);
      await pumpMenu(tester, recording: recorder);
      expect(row('Record meeting'), findsOneWidget);
      expect(row('Stop recording'), findsNothing);
      expect(row('Off the record'), findsNothing);
      await tester.tap(row('Record meeting'));
      expect(chosen, isA<RecordMeetingChoice>());
    });

    testWidgets('with meeting notes off there is none', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester);
      expect(row('Record meeting'), findsNothing);
      await type(tester, 'record');
      expect(row('Record meeting'), findsNothing);
    });

    testWidgets('after Not now, or with a call nobody noticed, it is there '
        'just the same', (tester) async {
      await setUpNotes(tester);
      final recorder = ValueNotifier<MeetingRecorderState>(
        const Ended(EndReason.stopped, null),
      );
      addTearDown(recorder.dispose);
      await pumpMenu(tester, recording: recorder);
      expect(row('Record meeting'), findsOneWidget);
    });

    testWidgets('while it records, Off the record and Stop recording take '
        'its place, and follow the recording while the menu is open', (
      tester,
    ) async {
      await setUpNotes(tester);
      final recorder = ValueNotifier<MeetingRecorderState>(recording);
      addTearDown(recorder.dispose);
      await pumpMenu(tester, recording: recorder);
      expect(groupHeading('Recording'), findsOneWidget);
      expect(row('Record meeting'), findsNothing);
      expect(row('Off the record'), findsOneWidget);
      expect(row('Stop recording'), findsOneWidget);

      recorder.value = recording.offTheRecord;
      await tester.pumpAndSettle();
      expect(row('Off the record'), findsNothing);
      expect(row('Resume recording'), findsOneWidget);
      await tester.tap(row('Resume recording'));
      expect(chosen, isA<OffTheRecordChoice>());

      await tester.tap(row('Stop recording'));
      expect(chosen, isA<StopRecordingChoice>());

      recorder.value = const Ended(EndReason.stopped, null);
      await tester.pumpAndSettle();
      expect(groupHeading('Recording'), findsNothing);
      expect(row('Stop recording'), findsNothing);
      expect(row('Record meeting'), findsOneWidget);
    });

    testWidgets('the commands are found by what they are called', (
      tester,
    ) async {
      await setUpNotes(tester);
      final recorder = ValueNotifier<MeetingRecorderState>(
        const NotRecording(),
      );
      addTearDown(recorder.dispose);
      await pumpMenu(tester, recording: recorder);
      await type(tester, 'record');
      expect(row('Record meeting'), findsOneWidget);
      // By how its names start, as every action is: not by a word inside.
      await type(tester, 'meeting');
      expect(row('Record meeting'), findsNothing);
      await type(tester, 'stop');
      expect(row('Stop recording'), findsNothing);

      recorder.value = recording;
      await type(tester, 'stop');
      expect(row('Stop recording'), findsOneWidget);
      await type(tester, 'off the');
      expect(row('Off the record'), findsOneWidget);
      await type(tester, 'record');
      expect(row('Record meeting'), findsNothing);
    });
  });

  // KAP-1101: "Rent" is inside "current", so commands about the current note
  // stood with the notes that have the word.
  group('a setting that has the words only inside one', () {
    const inside = ['Bulleted list', 'Archive current note'];

    void threeAboutRent() {
      notes.create(body: 'Rent 2026\nPaid on the first');
      notes.create(body: 'Flat hunting\nAsk about the rent');
      notes.create(body: 'Rent receipts\nScan them');
    }

    for (final phone in [false, true]) {
      testWidgets('is left out where notes have them at the start of one '
          '(phone: $phone)', (tester) async {
        await setUpNotes(tester);
        threeAboutRent();
        await pumpMenu(tester, phone: phone, withSettings: true);
        await type(tester, 'Rent');

        expect(groupHeading('Settings'), findsNothing);
        for (final title in inside) {
          expect(row(title), findsNothing);
        }
        for (final title in ['Rent 2026', 'Flat hunting', 'Rent receipts']) {
          expect(row(title), findsOneWidget);
        }
        expect(
          row(phone ? 'New note “Rent”' : 'New note: Rent'),
          findsOneWidget,
        );
      });
    }

    testWidgets('is left out for a note that has them only in its text, or a '
        'drawing', (tester) async {
      await setUpNotes(tester);
      final flat = notes.create(body: 'Flat hunting\nAsk about the rent');
      await pumpMenu(tester, withSettings: true);
      await type(tester, 'rent');
      expect(row('Flat hunting'), findsOneWidget);
      expect(groupHeading('Settings'), findsNothing);

      notes.archive(flat.id);
      final drawing = notes.create(drawing: true);
      notes.updateDrawing(drawing.id, NoteDrawing.empty, title: 'Rent split');
      await type(tester, 'rent split');
      await type(tester, 'rent');
      expect(row('Rent split'), findsOneWidget);
      expect(groupHeading('Settings'), findsNothing);
    });

    testWidgets('stays where nothing of theirs has them at the start of a '
        'word', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, withSettings: true);
      await type(tester, 'rent');
      for (final title in inside) {
        expect(row(title), findsOneWidget);
      }

      notes.create(body: 'Exchange\nThe current rate');
      await tester.pumpAndSettle();
      await type(tester, 'rent ');
      expect(row('Exchange'), findsOneWidget);
      for (final title in inside) {
        expect(row(title), findsOneWidget);
      }
    });

    testWidgets('a setting found by another of its words stays, past the note '
        'named so', (tester) async {
      await setUpNotes(tester);
      notes.create(body: 'Night train\nBook a berth');
      await pumpMenu(tester, withSettings: true);
      await type(tester, 'night');
      expect(row('Light or dark'), findsOneWidget);
      // Nearest the field first: the rows rise from it.
      expect(
        tester.getTopLeft(row('Night train')).dy,
        greaterThan(tester.getTopLeft(row('Light or dark')).dy),
      );
    });

    testWidgets("part of a command's other words ranks after a title that has "
        'them', (tester) async {
      await setUpNotes(tester);
      notes.create(body: 'Things to hide\nBefore the party');
      await pumpMenu(tester, focusMode: false);
      await type(tester, 'hide');
      expect(row('Focus mode'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect((chosen! as OpenNoteChoice).note.name, 'Things to hide');
    });

    testWidgets('the start of a command still puts it first', (tester) async {
      await setUpNotes(tester);
      threeAboutRent();
      final recorder = ValueNotifier<MeetingRecorderState>(
        const NotRecording(),
      );
      addTearDown(recorder.dispose);
      for (final (typed, title) in [
        ('bull', 'Bulleted list'),
        ('arch', 'Archive current note'),
        ('rec', 'Record meeting'),
      ]) {
        chosen = null;
        await pumpMenu(tester, withSettings: true, recording: recorder);
        await type(tester, typed);
        expect(row(title), findsOneWidget, reason: typed);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        if (typed == 'rec') {
          expect(chosen, isA<RecordMeetingChoice>(), reason: typed);
        } else {
          expect(chosen, isA<RevealSettingChoice>(), reason: typed);
        }
      }
    });
  });

  // KAP-893: a note nobody named is called by its first line, so two of them
  // never make two rows that read alike.
  group('notes nobody named', () {
    var clock = DateTime(2026, 12, 16, 9, 40);

    Future<void> setUpUntitled(WidgetTester tester) async {
      await setUpNotes(tester);
      notes = NotesStore(_MemoryStore(), now: () => clock);
      await notes.load();
    }

    Note untitled(String below, {required DateTime at}) {
      clock = at;
      return notes.create(body: '${Note.untitled}\n$below');
    }

    Finder under(String title, String words) => find.descendant(
      of: row(title),
      matching: find.textContaining(words, findRichText: true),
    );

    testWidgets('a note is named by its first line of words, and an empty '
        'one is New Note', (tester) async {
      await setUpUntitled(tester);
      final groceries = untitled(
        '## Groceries for Sunday\nmilk',
        at: DateTime(2026, 12, 16, 9, 1),
      );
      final blank = untitled('', at: DateTime(2026, 12, 16, 9, 2));
      await pumpMenu(tester, recentIds: [groceries.id, blank.id]);

      expect(row('Groceries for Sunday'), findsOneWidget);
      expect(row(Note.untitled), findsOneWidget);
      expect(under('Groceries for Sunday', 'milk'), findsNothing);
    });

    testWidgets('notes with one name say what is under it', (tester) async {
      await setUpUntitled(tester);
      final lease = untitled(
        'Call Arjun\nabout the lease',
        at: DateTime(2026, 12, 16, 9, 1),
      );
      final van = untitled(
        'Call Arjun\nabout the van',
        at: DateTime(2026, 12, 16, 9, 1),
      );
      final other = untitled('Pay rent', at: DateTime(2026, 12, 16, 9, 1));
      await pumpMenu(tester, recentIds: [lease.id, van.id, other.id]);

      expect(row('Call Arjun'), findsNWidgets(2));
      expect(under('Call Arjun', 'about the lease'), findsOneWidget);
      expect(under('Call Arjun', 'about the van'), findsOneWidget);
      expect(under('Pay rent', 'Edited'), findsNothing);
    });

    testWidgets('notes alike under their name too say when each was '
        'edited', (tester) async {
      await setUpUntitled(tester);
      final first = untitled('Call Arjun', at: DateTime(2026, 12, 16, 9, 1));
      final second = untitled('Call Arjun', at: DateTime(2026, 12, 16, 9, 7));
      final third = untitled(
        'Call Arjun\nabout the van',
        at: DateTime(2026, 12, 16, 9, 7),
      );
      clock = DateTime(2026, 12, 16, 9, 40);
      await pumpMenu(tester, recentIds: [first.id, second.id, third.id]);

      expect(row('Call Arjun'), findsNWidgets(3));
      expect(under('Call Arjun', 'Edited today, 9:01'), findsOneWidget);
      expect(under('Call Arjun', 'Edited today, 9:07'), findsNWidgets(2));
    });

    testWidgets('notes with one name found by typing are told apart', (
      tester,
    ) async {
      await setUpUntitled(tester);
      untitled('Call Arjun\nabout the lease', at: DateTime(2026, 12, 16, 9, 1));
      untitled('Call Arjun\nabout the van', at: DateTime(2026, 12, 16, 9, 1));
      await pumpMenu(tester);
      await type(tester, 'arjun');

      expect(row('Call Arjun'), findsNWidgets(2));
      expect(under('Call Arjun', 'about the lease'), findsOneWidget);
      expect(under('Call Arjun', 'about the van'), findsOneWidget);
    });

    testWidgets("the open note's time calls it by its name", (tester) async {
      await setUpUntitled(tester);
      final note = untitled(
        'Dentist on Friday',
        at: DateTime(2026, 12, 16, 9, 1),
      );
      await pumpMenu(tester, timeNote: (note: note, action: 'Remind me…'));
      await type(tester, 'remind');

      expect(under('Remind me…', 'Dentist on Friday'), findsOneWidget);
      expect(under('Remind me…', Note.untitled), findsNothing);
    });
  });

  // KAP-897: a one-line note said its name twice, as the row's name and
  // again under it.
  testWidgets('a found note never says its name again under it', (
    tester,
  ) async {
    await setUpNotes(tester);
    notes.create(body: '5 lakh rupees');
    notes.create(body: 'Rent\nrent is due friday');
    await pumpMenu(tester);
    await type(tester, 'lakh');

    final lakh = row('5 lakh rupees');
    expect(lakh, findsOneWidget);
    expect(
      find.descendant(
        of: lakh,
        matching: find.textContaining('lakh', findRichText: true),
      ),
      findsOneWidget,
      reason: 'the name, and nothing under it',
    );

    await type(tester, 'rent');
    expect(
      find.descendant(
        of: row('Rent'),
        matching: find.textContaining('rent is due', findRichText: true),
      ),
      findsOneWidget,
    );
  });

  testWidgets('in Tasks, New note has no key, because there the key adds a '
      'task', (tester) async {
    await setUpNotes(tester);
    await pumpMenu(tester, space: LibrarySpace.tasks);

    expect(keycapOn(tester, 'New note'), isNull);
    expect(keycapOn(tester, 'New task'), '⇧⌘N');
  });

  testWidgets('words that match nothing say Nothing matches above what they '
      'can become, and only then (KAP-728)', (tester) async {
    await setUpNotes(tester);
    await pumpMenu(tester);
    await type(tester, 'zebracrossing');

    final none = find.text('Nothing matches');
    final use = find.text('Use “zebracrossing”');
    expect(none, findsOneWidget);
    expect(use, findsOneWidget);
    expect(row('New note: zebracrossing'), findsOneWidget);
    // Over the bar the first line sits nearest the field, at the bottom.
    expect(
      tester.getTopLeft(none).dy,
      greaterThan(tester.getTopLeft(use).dy),
      reason: 'it reads first, then what the words can become, above it',
    );
    expect(
      tester.getTopLeft(none).dx,
      tester.getTopLeft(use).dx,
      reason: 'in the headings\' own place and style',
    );

    await type(tester, 'sintra');
    expect(none, findsNothing);
  });

  group('a notebook when nothing matches (KAP-1115)', () {
    const typed = 'zebracrossing';

    testWidgets('offers to make one, and choosing it says so', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, canMakeNotebook: (_) => true);
      await type(tester, typed);
      expect(row('New notebook: $typed'), findsOneWidget);
      expect(
        find.descendant(
          of: row('New notebook: $typed'),
          matching: findKapyIcon(KapyIcons.folderAddOutlined),
        ),
        findsOneWidget,
      );
      await tester.tap(row('New notebook: $typed'));
      expect(chosen, isA<NewNotebookChoice>());
      expect((chosen! as NewNotebookChoice).name, typed);
    });

    testWidgets('offers nothing when the name cannot be made', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, canMakeNotebook: (_) => false);
      await type(tester, typed);
      expect(find.textContaining('New notebook'), findsNothing);
    });

    testWidgets('offers nothing when a note matches', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, canMakeNotebook: (_) => true);
      await type(tester, 'sintra');
      expect(find.textContaining('New notebook'), findsNothing);
    });

    testWidgets('offers nothing when a setting matches', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(
        tester,
        withSettings: true,
        canMakeNotebook: (_) => true,
      );
      await type(tester, 'text size');
      expect(find.text('Settings'), findsOneWidget);
      expect(row('New note: text size'), findsOneWidget);
      expect(find.textContaining('New notebook'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('command-scope-notes')));
      await tester.pumpAndSettle();
      expect(find.textContaining('New notebook'), findsNothing);
    });

    testWidgets('offers nothing in Tasks', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, canMakeNotebook: (_) => true);
      await type(tester, typed);
      expect(row('New notebook: $typed'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('command-scope-tasks')));
      await tester.pumpAndSettle();
      expect(find.textContaining('New notebook'), findsNothing);
    });

    testWidgets('offers nothing without the check Move uses', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester);
      await type(tester, typed);
      expect(find.textContaining('New notebook'), findsNothing);
    });

    testWidgets('on a phone the offer names the notebook in quotes', (
      tester,
    ) async {
      await setUpNotes(tester);
      await pumpMenu(tester, phone: true, canMakeNotebook: (_) => true);
      await type(tester, '  Garden notes  ');
      expect(row('New notebook “Garden notes”'), findsOneWidget);
      await tester.tap(row('New notebook “Garden notes”'));
      expect(chosen, isA<NewNotebookChoice>());
      expect((chosen! as NewNotebookChoice).name, 'Garden notes');
    });
  });

  testWidgets('on a phone, a scope that matches nothing names its own kind '
      '(KAP-728)', (tester) async {
    await setUpNotes(tester);
    await pumpMenu(tester, phone: true);
    await type(tester, 'zebracrossing');
    expect(find.text('Nothing matches'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('command-scope-notes')));
    await tester.pumpAndSettle();
    expect(find.text('No notes match'), findsOneWidget);
    expect(find.text('Nothing matches'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('command-scope-tasks')));
    await tester.pumpAndSettle();
    expect(find.text('No tasks match'), findsOneWidget);
    expect(find.text('No notes match'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('command-scope-drawings')));
    await tester.pumpAndSettle();
    expect(find.text('No drawings match'), findsOneWidget);
  });

  // KAP-295: the Drawings scope makes a drawing on a desktop and an iPad, as
  // it does on a phone, rather than offering the words as a note or a task.
  for (final (device, platform) in const [
    ('a desktop', TargetPlatform.macOS),
    ('an iPad', TargetPlatform.iOS),
  ]) {
    testWidgets('on $device, the Drawings scope offers a new drawing', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        AppPlatform.debugTargetPlatformOverride = null;
      });
      await setUpNotes(tester);
      await pumpMenu(tester);
      await type(tester, 'sintra');
      expect(row('New note: sintra'), findsOneWidget);
      expect(row('New drawing'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await pumpMenu(tester, space: LibrarySpace.drawings, drawings: true);
      await type(tester, 'sintra');
      expect(row('Sintra day route'), findsOneWidget);
      expect(row('Trip budget'), findsNothing);
      expect(find.text('Make'), findsOneWidget);
      expect(find.text('Use “sintra”'), findsNothing);
      expect(row('New drawing'), findsOneWidget);
      expect(row('New note: sintra'), findsNothing);
      expect(row('New task: sintra'), findsNothing);
      expect(
        keycapOn(tester, 'New drawing'),
        platform == TargetPlatform.macOS ? '⇧⌘D' : null,
      );

      await tester.tap(row('New drawing'));
      await tester.pumpAndSettle();
      expect(chosen, isA<NewDrawingChoice>());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a scope that matches nothing says so even when a setting '
      'matches, as Settings shows only across everything (KAP-728)', (
    tester,
  ) async {
    await setUpNotes(tester);
    await pumpMenu(tester, phone: true, withSettings: true);
    await type(tester, 'text size');
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Nothing matches'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('command-scope-tasks')));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsNothing);
    expect(find.text('No tasks match'), findsOneWidget);
  });

  testWidgets('typing searches notes, tasks and drawings, offers the words '
      'as a task or a note, and counts what Archive holds', (tester) async {
    await setUpNotes(tester);
    await pumpMenu(tester);
    await type(tester, 'sintra');

    for (final heading in ['Notes', 'Tasks', 'Drawings', 'Use “sintra”']) {
      expect(groupHeading(heading), findsOneWidget, reason: heading);
    }
    expect(row('Trip budget'), findsOneWidget);
    expect(
      find.descendant(
        of: row('Trip budget'),
        matching: find.textContaining('on a weekday', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(row('Goals - Oct 2026'), findsOneWidget);
    expect(row('Book the Sintra train tickets'), findsOneWidget);
    expect(row('Sintra day route'), findsOneWidget);
    expect(row('New task: sintra'), findsOneWidget);
    expect(row('New note: sintra'), findsOneWidget);
    expect(row('1 more in Archive'), findsOneWidget);
    // Hidden stays out of a search while it is locked.
    expect(row('Secret Sintra gift'), findsNothing);

    await tester.tap(row('1 more in Archive'));
    expect(chosen, isA<SearchArchiveChoice>());
    expect((chosen! as SearchArchiveChoice).query, 'sintra');
  });

  testWidgets('folders are found by name after the notes, each with where '
      'it sits, and only where a folder can open', (tester) async {
    await setUpNotes(tester);
    final folders = FolderStore(memory);
    final work = folders.create('Work')!;
    final clients = folders.create('Sintra clients', parentId: work.id)!;
    folders.create('Sintra');
    folders.create('Lisbon');
    await pumpMenu(tester, folders: folders.tree);
    await type(tester, 'sintra');

    expect(row('Sintra'), findsOneWidget);
    expect(row('Lisbon'), findsNothing);
    expect(
      find.descendant(of: row('Sintra clients'), matching: find.text('Work')),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.text('Notebooks')).dy,
      lessThan(tester.getTopLeft(groupHeading('Notes')).dy),
      reason: 'after the notes, so further from the field',
    );

    await tester.tap(row('Sintra clients'));
    expect(chosen, isA<OpenFolderChoice>());
    expect((chosen! as OpenFolderChoice).folderId, clients.id);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpMenu(tester);
    await type(tester, 'sintra');
    expect(find.text('Notebooks'), findsNothing);
  });

  testWidgets('"folder", the old word, finds notebooks as "notebook" does, '
      'and the menu says only notebook', (tester) async {
    await setUpNotes(tester);
    final folders = FolderStore(memory);
    final work = folders.create('Work')!;
    folders.create('Clients', parentId: work.id);
    folders.create('Lisbon');
    final note = notes.create(body: 'Plan\nWords');
    await pumpMenu(tester, folders: folders.tree, fileNote: note);

    for (final typed in ['folder', 'Folders', 'notebook', 'noteb']) {
      await type(tester, typed);
      expect(find.text('Notebooks'), findsOneWidget, reason: typed);
      for (final name in ['Work', 'Clients', 'Lisbon']) {
        expect(row(name), findsOneWidget, reason: '$typed finds $name');
      }
      expect(
        find.byWidgetPredicate((w) => w is Text && w.data == 'Folders'),
        findsNothing,
        reason: typed,
      );
    }

    await type(tester, 'work folder');
    expect(row('Work'), findsOneWidget);
    expect(row('Lisbon'), findsNothing);

    await type(tester, 'note');
    expect(row('Lisbon'), findsNothing, reason: 'note asks for notes');
    expect(find.text('Notebooks'), findsNothing);

    for (final typed in ['move to f', 'move to n', 'move']) {
      await type(tester, typed);
      expect(row('Move to notebook…'), findsOneWidget, reason: typed);
    }
    expect(row('Move to folder…'), findsNothing);
    await tester.tap(row('Move to notebook…'));
    expect(chosen, isA<MoveToFolderChoice>());
  });

  testWidgets('every word in any order, as the list always matched', (
    tester,
  ) async {
    await setUpNotes(tester);
    await pumpMenu(tester);
    await type(tester, 'weekday sintra');

    expect(row('Trip budget'), findsOneWidget);
    expect(row('Goals - Oct 2026'), findsNothing);
  });

  testWidgets('unlocked, Hidden notes are found too, behind a lock', (
    tester,
  ) async {
    await setUpNotes(tester);
    await pumpMenu(tester, hiddenUnlocked: true);
    await type(tester, 'gift');

    expect(row('Secret Sintra gift'), findsOneWidget);
    expect(
      find.descendant(
        of: row('Secret Sintra gift'),
        matching: findKapyIcon(KapyIcons.lockRounded),
      ),
      findsOneWidget,
    );
  });

  testWidgets('tasks added today come first among the matches, newest '
      'first, and more than fit end with "Show all N in Tasks", which opens '
      'Find a task with the words (KAP-1090)', (tester) async {
    final store = memory = _MemoryStore();
    var clock = DateTime(2026, 11, 16, 9);
    notes = NotesStore(store, now: () => clock);
    shortcuts = ShortcutPrefs(store)..load();
    final library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: () => clock,
    );
    await notes.load();
    await library.load();
    final tasks = TasksController(
      notes: notes,
      library: library,
      canEdit: (_) => true,
      now: () => clock,
    );
    addTearDown(() {
      tasks.dispose();
      library.dispose();
    });
    final trip = notes.create(
      body:
          'Trip\n☐ Pack the boots\n☐ Pack the maps\n☐ Pack the tent\n'
          '☐ Pack the stove',
    );
    await tester.runAsync(tasks.reconcileNow);
    clock = DateTime(2026, 11, 17, 9);
    await tester.runAsync(() => tasks.add('Pack the snacks', noteId: trip.id));
    board = tasks.read();
    chosen = null;
    await pumpMenu(tester);
    await type(tester, 'pack');

    expect(row('Pack the snacks'), findsOneWidget);
    expect(row('Pack the boots'), findsOneWidget);
    expect(row('Pack the maps'), findsOneWidget);
    expect(row('Pack the stove'), findsNothing);
    await tester.tap(find.text('Show all 5 in Tasks'));
    await tester.pump();
    expect((chosen! as FindTasksChoice).text, 'pack');
  });

  testWidgets('Return opens the first result, and the arrows move first', (
    tester,
  ) async {
    await setUpNotes(tester);
    await pumpMenu(tester);
    await type(tester, 'sintra');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect((chosen! as OpenNoteChoice).note.title, 'Trip budget');

    // The best result sits nearest the field, so ↑ goes on to the next.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(
      (chosen! as OpenTaskChoice).task.words,
      'Book the Sintra train tickets',
    );
  });

  group("over the bar at the page's foot (Liquid Glass check, item 2)", () {
    Rect glass(WidgetTester tester) =>
        tester.getRect(find.byKey(const ValueKey('command-menu')));
    Rect field(WidgetTester tester) =>
        tester.getRect(find.byKey(const ValueKey('command-menu-field')));

    testWidgets('the field takes the bar\'s place and width, with the '
        'results rising above it', (tester) async {
      await setUpNotes(tester);
      const bar = Rect.fromLTWH(300, 836, 560, 48);
      await pumpMenu(tester, from: bar);
      expect(glass(tester).left, bar.left);
      expect(glass(tester).width, bar.width);
      expect(glass(tester).bottom, bar.bottom);
      expect(field(tester).center.dy, moreOrLessEquals(bar.center.dy));

      await type(tester, 'sintra');
      expect(
        tester.getRect(row('Trip budget')).bottom,
        lessThanOrEqualTo(field(tester).top),
      );
      expect(glass(tester).bottom, bar.bottom);
    });

    testWidgets('a bar narrower than a result grows to 480, kept clear of '
        "the window's edges", (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, from: const Rect.fromLTWH(20, 836, 300, 48));
      expect(glass(tester).width, 480);
      expect(glass(tester).left, KapyPageBar.margin);
    });

    testWidgets('with an on-screen keyboard up, the field stays above it', (
      tester,
    ) async {
      await setUpNotes(tester);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      addTearDown(tester.view.resetViewInsets);
      await pumpMenu(tester, from: const Rect.fromLTWH(300, 836, 560, 48));
      expect(field(tester).bottom, lessThanOrEqualTo(900 - 320));
    });

    testWidgets('opened as a dialog over a keyboard and a home indicator, '
        'it keeps above both', (tester) async {
      await setUpNotes(tester);
      await tester.binding.setSurfaceSize(const Size(1000, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
      addTearDown(tester.view.resetPadding);
      const bar = Rect.fromLTWH(300, 900 - 20 - 16 - 48, 560, 48);
      late BuildContext host;
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Builder(
            builder: (context) {
              host = context;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      Future<void> open() async {
        unawaited(
          showCommandMenu(
            host,
            notes: notes,
            shortcuts: shortcuts,
            space: LibrarySpace.notes,
            destinations: const [LibrarySpace.notes],
            recentIds: const [],
            displayTime: (instant) => instant,
            taskLabel: (note) => note.title,
            from: bar,
          ),
        );
        await tester.pumpAndSettle();
      }

      await open();
      expect(glass(tester).bottom, bar.bottom);
      expect(field(tester).center.dy, moreOrLessEquals(bar.center.dy));

      Navigator.of(host).pop();
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      addTearDown(tester.view.resetViewInsets);
      await open();
      expect(glass(tester).bottom, 900 - 320 - 16);
      expect(field(tester).bottom, lessThanOrEqualTo(900 - 320));
    });

    testWidgets("with no bar it stands 620 wide at the window's foot", (
      tester,
    ) async {
      await setUpNotes(tester);
      await pumpMenu(tester);
      expect(glass(tester).width, 620);
      expect(glass(tester).center.dx, 500);
      expect(glass(tester).bottom, 900 - KapyPageBar.margin);
    });

    testWidgets('a screen reader meets the field first, then the results, '
        'best first, though they are drawn above it', (tester) async {
      final semantics = tester.ensureSemantics();
      await setUpNotes(tester);
      await pumpMenu(tester);
      await type(tester, 'sintra');
      final order = [
        for (final node in tester.semantics.simulatedAccessibilityTraversal())
          if (node.flagsCollection.isTextField)
            'field'
          else if (node.label.contains('Book the Sintra train tickets'))
            'task'
          else if (node.label.contains('Trip budget'))
            'Trip budget',
      ];
      expect(order.first, 'field');
      expect(order.indexOf('Trip budget'), lessThan(order.indexOf('task')));
      semantics.dispose();
    });
  });

  testWidgets('with nothing found, the words can still become a task or a '
      'note', (tester) async {
    await setUpNotes(tester);
    await pumpMenu(tester);
    await type(tester, 'buy stamps');

    expect(groupHeading('Notes'), findsNothing);
    expect(row('New note: buy stamps'), findsOneWidget);
    expect(row('New task: buy stamps'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect((chosen! as NewNoteChoice).text, 'buy stamps');
  });

  testWidgets('settings are found by what they are called, and Return opens '
      'Settings on the row', (tester) async {
    await setUpNotes(tester);
    await pumpMenu(tester, withSettings: true);
    await type(tester, 'text size');

    expect(find.text('Settings'), findsOneWidget);
    expect(find.textContaining('Appearance'), findsWidgets);
    expect(fieldEndKeys(tester), ['esc']);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    final choice = chosen! as RevealSettingChoice;
    expect(choice.section, SettingsSection.appearance);
    expect(choice.reveal, isNotNull);
  });

  testWidgets('a shortcut shows its key, and a setting a note can not match '
      'stays out of the way', (tester) async {
    await setUpNotes(tester);
    await pumpMenu(tester, withSettings: true);
    await type(tester, 'new task');
    expect(keycapOn(tester, 'New task'), '⇧⌘N');

    await type(tester, 'sintra');
    expect(find.text('Settings'), findsNothing);
  });

  testWidgets('settings that live elsewhere go nowhere, so they are not '
      'offered', (tester) async {
    await setUpNotes(tester);
    await pumpMenu(tester, withSettings: true);
    await type(tester, 'results column');
    expect(find.text('Calculation results'), findsNothing);
  });

  testWidgets('a search for text size still finds the zoom after the note '
      'text size, and the zoom keys as text size shortcuts (KAP-379)', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await setUpNotes(tester);
    await pumpMenu(tester, withSettings: true);
    await type(tester, 'text size');
    expect(row('Text size'), findsWidgets);
    expect(row('Zoom'), findsOneWidget);
    expect(
      tester.getTopLeft(row('Zoom')).dy,
      lessThan(tester.getTopLeft(row('Text size').first).dy),
      reason: 'after it, so further from the field',
    );

    await type(tester, 'text size shortcut');
    expect(keycapOn(tester, 'Zoom in'), '⌘=');
    expect(keycapOn(tester, 'Zoom out'), '⌘-');
    expect(keycapOn(tester, 'Reset zoom'), '⌘0');
  });

  testWidgets('without the settings index there is no Settings section', (
    tester,
  ) async {
    await setUpNotes(tester);
    await pumpMenu(tester);
    await type(tester, 'text size');
    expect(find.text('Settings'), findsNothing);
  });

  group('a name being typed comes first', () {
    testWidgets('"lis" opens the note called Lisbon, not a setting whose name '
        'only has a word starting so', (tester) async {
      await setUpNotes(tester);
      notes.create(body: 'Lisbon trip budget\nTrams and tiles');
      await pumpMenu(tester, withSettings: true);
      await type(tester, 'lis');
      expect(find.text('Settings'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect((chosen! as OpenNoteChoice).note.name, 'Lisbon trip budget');
    });

    testWidgets('an older note of that name comes before newer ones that only '
        'mention it, past how many of each kind show', (tester) async {
      await setUpNotes(tester);
      notes.create(body: 'Lisbon trip budget\nTrams and tiles');
      for (var day = 1; day <= CommandMenu.perKind + 1; day++) {
        notes.create(body: 'Packing day $day\nLisbon is warm in May');
      }
      expect(
        notes.search('lis').take(CommandMenu.perKind).map((note) => note.name),
        isNot(contains('Lisbon trip budget')),
        reason: "the list's own order leaves it out",
      );
      await pumpMenu(tester, withSettings: true);
      await type(tester, 'lis');
      expect(row('Lisbon trip budget'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect((chosen! as OpenNoteChoice).note.name, 'Lisbon trip budget');
    });

    testWidgets('a name that starts with the words comes before one where '
        'they only start its words, and pinned stays first among its like', (
      tester,
    ) async {
      await setUpNotes(tester);
      final pinned = notes.create(body: 'Lisbon flights\nTAP or easyJet');
      notes.create(body: 'Lisbon trip budget\nTrams and tiles');
      notes.create(body: 'Weekend in Lisbon\nFado');
      notes.pinAll([pinned.id], pinned: true);
      await pumpMenu(tester);
      await type(tester, 'lis');
      // Nearest the field first: the rows rise from it.
      final order = [
        for (final title in [
          'Lisbon flights',
          'Lisbon trip budget',
          'Weekend in Lisbon',
        ])
          tester.getTopLeft(row(title)).dy,
      ];
      expect(order[0], greaterThan(order[1]));
      expect(order[1], greaterThan(order[2]));
    });

    testWidgets("at a tie the person's own things win over a setting of the "
        'same name', (tester) async {
      await setUpNotes(tester);
      notes.create(body: 'Shortcuts\nThe ones I keep forgetting');
      await pumpMenu(tester, withSettings: true);
      await type(tester, 'shortcuts');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect((chosen! as OpenNoteChoice).note.name, 'Shortcuts');
    });

    testWidgets('an action found by another of its names fits by that name', (
      tester,
    ) async {
      await setUpNotes(tester);
      notes.create(body: 'Reading list\nI want just the note on screen');
      await pumpMenu(tester, focusMode: false);
      await type(tester, 'just the note');
      expect(row('Reading list'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(chosen, isA<FocusModeChoice>());
    });

    testWidgets('on a phone too', (tester) async {
      await setUpNotes(tester);
      notes.create(body: 'Lisbon trip budget\nTrams and tiles');
      for (var day = 1; day <= CommandMenu.perKind + 1; day++) {
        notes.create(body: 'Packing day $day\nLisbon is warm in May');
      }
      await pumpMenu(tester, phone: true, withSettings: true);
      await type(tester, 'lis');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      expect((chosen! as OpenNoteChoice).note.name, 'Lisbon trip budget');
    });
  });

  testWidgets('settings follow the notes, tasks and drawings unless the words '
      'are the name of a setting', (tester) async {
    await setUpNotes(tester);
    await pumpMenu(tester, withSettings: true);
    notes.create(body: 'Shortcuts for the trip');
    await tester.pumpAndSettle();
    await type(tester, 'shortcuts');
    final notesHeading = tester.getTopLeft(groupHeading('Notes'));
    final settingsHeading = tester.getTopLeft(find.text('Settings'));
    // First, so nearest the field at the bottom.
    expect(settingsHeading.dy > notesHeading.dy, isTrue);

    await type(tester, 'trip');
    expect(find.text('Settings'), findsNothing);
  });

  testWidgets("a task's note is named in the sans the Tasks list uses, not "
      'the handwriting face (KAP-250)', (tester) async {
    await setUpNotes(tester);
    await pumpMenu(tester);
    await type(tester, 'train');
    final task = board.open.single;
    final labels = tester.widgetList<Text>(find.text(task.note.title)).toList();

    expect(labels, isNotEmpty);
    for (final label in labels) {
      expect(label.style?.fontFamily, isNot('Shantell Sans'));
    }
    expect(
      labels.map((label) => label.style?.fontFamily),
      contains(AppFonts.ui),
    );
  });

  testWidgets("a result's date is its weekday and day within a week, then "
      'its day and month, with the year only when it is not this one '
      '(Paper 1V10-0)', (tester) async {
    await setUpNotes(tester);
    var clock = DateTime(2025, 12, 30, 9);
    notes = NotesStore(_MemoryStore(), now: () => clock);
    await notes.load();
    for (final (at, body) in [
      (DateTime(2025, 12, 30, 9), 'Alpha\nLast year'),
      (DateTime(2026, 9, 29, 9), 'Bravo\nSeptember'),
      (DateTime(2026, 11, 10, 9), 'Charlie\nA week ago'),
      (DateTime(2026, 11, 11, 9), 'Delta\nSix days ago'),
      (DateTime(2026, 11, 15, 9), 'Echo\nSunday'),
      (DateTime(2026, 11, 17, 9), 'Foxtrot\nToday'),
    ]) {
      clock = at;
      notes.create(body: body);
    }
    clock = DateTime(2026, 11, 17, 16, 40);
    await pumpMenu(tester);

    for (final (title, date) in [
      ('Alpha', '30 Dec 2025'),
      ('Bravo', '29 Sep'),
      ('Charlie', '10 Nov'),
      ('Delta', 'Wed 11'),
      ('Echo', 'Sun 15'),
      ('Foxtrot', 'Tue 17'),
    ]) {
      await type(tester, title);
      final shown = find.descendant(of: row(title), matching: find.text(date));
      expect(shown, findsOneWidget, reason: title);
      expect(
        tester.widget<Text>(shown).style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
        reason: title,
      );
    }
  });

  testWidgets('the words light up in note titles and previews, never in a '
      "task's or a drawing's title (Paper 1V10-0)", (tester) async {
    await setUpNotes(tester);
    await pumpMenu(tester);

    await type(tester, 'sintra');
    expect(marked(tester, 'Trip budget').map((word) => word.$1), ['Sintra']);
    expect(marked(tester, 'Book the Sintra train tickets'), isEmpty);
    expect(marked(tester, 'Sintra day route'), isEmpty);

    await type(tester, 'goals');
    expect(marked(tester, 'Goals - Oct 2026').first, (
      'Goals',
      AppWeight.font(AppWeight.regular),
    ));
  });

  group('Ask Kapy', () {
    testWidgets('is offered only where Kapy AI can be asked', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester);
      expect(find.text('Search…'), findsOneWidget);
      await type(tester, 'sintra');

      expect(row('Ask Kapy: sintra'), findsNothing);
      expect(find.text('Ask Kapy'), findsNothing);
      expect(row('New note: sintra'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await pumpMenu(tester, askKapyAi: true);
      expect(find.text('Search or ask Kapy…'), findsOneWidget);
      await type(tester, 'sintra');
      expect(row('Ask Kapy: sintra'), findsOneWidget);
      expect(keycapOn(tester, 'Ask Kapy: sintra'), 'tab');
      expect(
        find.descendant(
          of: row('Ask Kapy: sintra'),
          matching: findKapyIcon(KapyIcons.sparklesOutlined),
        ),
        findsOneWidget,
      );
      // D11: the row says tab asks, the field's end keeps only esc once
      // something is typed, and every key is plain text.
      expect(find.text('Ask Kapy'), findsNothing);
      expect(fieldEndKeys(tester), ['esc']);
      final caps = tester.widgetList<Keycap>(find.byType(Keycap));
      for (final cap in caps) {
        expect(cap.plain, isTrue, reason: cap.label);
      }
    });

    testWidgets('is not there before anything is typed', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, askKapyAi: true);

      expect(find.textContaining('Ask Kapy:'), findsNothing);
      expect(find.text('Ask Kapy'), findsNothing);
    });

    testWidgets('the row asks the typed words when it is chosen', (
      tester,
    ) async {
      await setUpNotes(tester);
      await pumpMenu(tester, askKapyAi: true);
      await type(tester, 'sintra');

      await tester.tap(row('Ask Kapy: sintra'));
      expect((chosen! as AskKapyAiChoice).text, 'sintra');
    });

    testWidgets('Return on the highlighted row asks', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, askKapyAi: true);
      await type(tester, 'buy stamps');

      // Nothing matched, so the rows are New note, New task, then Ask,
      // rising from the field.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect((chosen! as AskKapyAiChoice).text, 'buy stamps');
    });

    String? litTitle(WidgetTester tester) {
      final lit = find.byWidgetPredicate((widget) {
        final key = widget.key;
        return widget is Container &&
            key is ValueKey<String> &&
            key.value.startsWith('command-menu-row-') &&
            widget.decoration is BoxDecoration &&
            (widget.decoration! as BoxDecoration).color != null;
      });
      if (lit.evaluate().isEmpty) return null;
      final key = tester.widget(lit).key! as ValueKey<String>;
      return key.value.substring('command-menu-row-'.length);
    }

    testWidgets('an unmatched query lights New note first, then New task', (
      tester,
    ) async {
      await setUpNotes(tester);
      await pumpMenu(tester, askKapyAi: true);
      await type(tester, 'buy stamps');

      final note = tester.getCenter(row('New note: buy stamps'));
      final task = tester.getCenter(row('New task: buy stamps'));
      expect(note.dy, greaterThan(task.dy), reason: 'New note sits nearest the field');
      expect(litTitle(tester), 'New note: buy stamps');
    });

    testWidgets('in Tasks, New task stays first and lit', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, space: LibrarySpace.tasks);
      await tester.tap(find.byKey(const ValueKey('command-scope-tasks')));
      await tester.pumpAndSettle();
      await type(tester, 'buy stamps');

      expect(
        tester.getCenter(row('New task: buy stamps')).dy,
        greaterThan(tester.getCenter(row('New note: buy stamps')).dy),
      );
      expect(litTitle(tester), 'New task: buy stamps');
    });

    testWidgets('a pointer that has not moved does not light the row it '
        'rests on', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, askKapyAi: true);
      const query = 'buy stamps';
      await type(tester, query);
      final note = row('New note: $query');
      final task = row('New task: $query');
      final first = tester.getCenter(note).dy > tester.getCenter(task).dy
          ? 'New note: $query'
          : 'New task: $query';
      final second = first.startsWith('New note')
          ? 'New task: $query'
          : 'New note: $query';
      final resting = tester.getCenter(row(second));

      await type(tester, '');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: resting);
      addTearDown(mouse.removePointer);
      await tester.pump();
      await type(tester, query);

      expect(litTitle(tester), first, reason: 'a resting pointer picks nothing');
      await mouse.moveTo(tester.getCenter(row(second)) + const Offset(0, 8));
      await tester.pump();
      expect(litTitle(tester), second, reason: 'a pointer that moved does');
    });

    testWidgets('Tab asks from anywhere, and its row says so', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, askKapyAi: true);

      await type(tester, '  sintra  ');
      expect(keycapOn(tester, 'Ask Kapy: sintra'), 'tab');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);

      expect((chosen! as AskKapyAiChoice).text, 'sintra');
    });

    testWidgets('Tab with nothing typed, or without Kapy AI, does nothing', (
      tester,
    ) async {
      await setUpNotes(tester);
      await pumpMenu(tester, askKapyAi: true);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      expect(chosen, isNull);

      await tester.pumpWidget(const SizedBox());
      await pumpMenu(tester);
      await type(tester, 'sintra');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      expect(chosen, isNull);
    });

    testWidgets('typing with the Ask row, dark', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, askKapyAi: true);
      await type(tester, 'sintra');

      await expectLater(
        find.byKey(const ValueKey('command-menu')),
        matchesGoldenFile('goldens/command_menu_dark_ask.png'),
      );
    });

    testWidgets('with a setting found, Return opens it and Tab asks', (
      tester,
    ) async {
      await setUpNotes(tester);
      await pumpMenu(tester, askKapyAi: true, withSettings: true);
      await type(tester, 'text size');

      expect(fieldEndKeys(tester), ['esc']);
      expect(row('Ask Kapy: text size'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(chosen, isA<RevealSettingChoice>());

      chosen = null;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      expect((chosen! as AskKapyAiChoice).text, 'text size');
    });
  });

  group('typing comes first', () {
    const widths = [390.0, 400.0, 600.0, 1100.0];
    const scales = [1.0, 1.3, 2.0];
    const question = 'there is very less space to type here';
    final field = find.byKey(const ValueKey('command-menu-field'));

    Finder placeholderOf(String words) =>
        find.descendant(of: field, matching: find.text(words));

    /// Whether [words] in the field are laid out whole: on one line, with
    /// none of them cut or faded off.
    bool whole(WidgetTester tester, Finder text) {
      final paragraph = tester.renderObject<RenderParagraph>(text);
      return !paragraph.didExceedMaxLines &&
          paragraph.getMaxIntrinsicWidth(double.infinity) <=
              paragraph.size.width + 0.01;
    }

    for (final width in widths) {
      for (final scale in scales) {
        testWidgets('${width.toInt()} wide at ${(scale * 100).toInt()}% text: '
            'the typed words have the row, esc stays', (tester) async {
          await setUpNotes(tester);
          await pumpMenu(
            tester,
            askKapyAi: true,
            size: Size(width, 800),
            textScale: scale,
          );
          await type(tester, question);

          expect(fieldEndKeys(tester), ['esc']);
          expect(find.text('Move'), findsNothing);
          expect(find.text('Open'), findsNothing);
          final esc = tester.getRect(
            find.descendant(
              of: find.byKey(const ValueKey('command-menu-keys')),
              matching: find.byType(Keycap),
            ),
          );
          // The field reaches the row's one gap from esc: nothing else
          // takes its room.
          expect(esc.left - tester.getRect(field).right, closeTo(10, 0.01));
          expect(
            esc.right,
            closeTo(
              tester.getRect(find.byKey(const ValueKey('command-menu'))).right -
                  16,
              1,
            ),
          );
        });

        for (final ask in [false, true]) {
          final words = ask ? 'Search or ask Kapy…' : 'Search…';
          testWidgets('${width.toInt()} wide at ${(scale * 100).toInt()}% '
              'text: "$words" is never cut', (tester) async {
            await setUpNotes(tester);
            await pumpMenu(
              tester,
              askKapyAi: ask,
              size: Size(width, 800),
              textScale: scale,
            );

            final shown = placeholderOf(words).evaluate().isEmpty
                ? placeholderOf('Search…')
                : placeholderOf(words);
            expect(shown, findsOneWidget);
            expect(whole(tester, shown), isTrue);
            final keys = fieldEndKeys(tester);
            expect(keys, anyOf(equals(['esc']), equals(['↑↓', '↵', 'esc'])));
            // The hints stand beside the whole placeholder or not at all.
            if (keys.length > 1) expect(placeholderOf(words), findsOneWidget);
          });
        }
      }
    }

    testWidgets('the hints show beside an empty field with room for both', (
      tester,
    ) async {
      await setUpNotes(tester);
      await pumpMenu(tester, askKapyAi: true, size: const Size(1100, 800));
      expect(fieldEndKeys(tester), ['↑↓', '↵', 'esc']);
      expect(find.text('Move'), findsOneWidget);
      expect(find.text('Open'), findsOneWidget);
    });

    testWidgets('a window too narrow for both keeps only esc beside the '
        'whole placeholder', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(
        tester,
        askKapyAi: true,
        size: const Size(400, 800),
        textScale: 1.3,
      );
      expect(fieldEndKeys(tester), ['esc']);
      expect(whole(tester, placeholderOf('Search or ask Kapy…')), isTrue);
    });

    testWidgets('a placeholder too long even beside esc alone gives way to '
        'the shortest', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(
        tester,
        askKapyAi: true,
        size: const Size(400, 800),
        textScale: 2,
      );
      expect(placeholderOf('Search or ask Kapy…'), findsNothing);
      expect(whole(tester, placeholderOf('Search…')), isTrue);
      expect(fieldEndKeys(tester), ['esc']);
    });

    testWidgets('large text takes the hints away before it cuts the '
        'placeholder', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(
        tester,
        askKapyAi: true,
        size: const Size(600, 800),
        textScale: 2,
      );
      expect(fieldEndKeys(tester), ['esc']);
      expect(whole(tester, placeholderOf('Search or ask Kapy…')), isTrue);
    });

    testWidgets('the typed words and the caret stay put as the hints leave '
        'and come back', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, askKapyAi: true, size: const Size(1100, 800));
      expect(find.text('Move'), findsOneWidget);
      RenderEditable editable() => tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable;
      Offset caret() => editable().localToGlobal(
        editable()
            .getLocalRectForCaret(
              TextPosition(offset: editable().text!.toPlainText().length),
            )
            .topLeft,
      );
      final empty = caret();

      await tester.enterText(field, 's');
      await tester.pump();
      expect(find.text('Move'), findsNothing);
      final typed = caret();
      final start = editable().localToGlobal(
        editable().getLocalRectForCaret(const TextPosition(offset: 0)).topLeft,
      );
      expect(start, empty);
      expect(typed.dy, empty.dy);
      expect(typed.dx, greaterThan(empty.dx));

      await tester.enterText(field, '');
      await tester.pump();
      expect(find.text('Move'), findsOneWidget);
      expect(caret(), empty);
    });
  });

  group('on a touch screen', () {
    testWidgets('no row hints at a keyboard shortcut, as one on a desktop '
        'does', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await setUpNotes(tester);
      await pumpMenu(tester);
      expect(find.byType(Keycap), findsWidgets);

      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      await tester.pumpWidget(const SizedBox());
      await pumpMenu(tester);
      expect(row('New note'), findsOneWidget);
      expect(find.byType(Keycap), findsNothing);

      await type(tester, 'sintra');
      expect(find.byType(Keycap), findsNothing);
    });

    testWidgets('Go to lists Tasks on a phone as on a desktop', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await setUpNotes(tester);
      await pumpMenu(tester);
      expect(row('Tasks'), findsOneWidget);

      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      await tester.pumpWidget(const SizedBox());
      await pumpMenu(tester);
      expect(row('Notes'), findsOneWidget);
      expect(row('Drawings'), findsOneWidget);
      expect(row('Tasks'), findsOneWidget);
    });
  });

  group('tags', () {
    late TagStore store;
    late Tag work;
    late Tag secret;
    late Tag travel;
    late Note trip;

    /// Work on one note, Travel on none, and a Secret tag the lists leave
    /// out, as they do while Hidden is locked and only Hidden notes carry it.
    Future<TagShelf> shelf(WidgetTester tester) async {
      await setUpNotes(tester);
      store = TagStore(memory);
      await store.load();
      work = store.create('Work')!;
      travel = store.create('Travel')!;
      secret = store.create('Secret')!;
      trip = notes.notes.firstWhere((note) => note.title == 'Trip budget');
      store.addTag(trip.id, work.id);
      return TagShelf(
        store: store,
        listed: () => [(tag: work, count: 1), (tag: travel, count: 0)],
        untagged: () => 3,
        isShared: (_) => false,
        onFilter: (_) {},
        child: const SizedBox.shrink(),
      );
    }

    testWidgets('a result carries the dot of its first tag, in the dialog the '
        'app opens', (tester) async {
      await shelf(tester);
      await tester.binding.setSurfaceSize(const Size(1000, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (inner) {
                context = inner;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      unawaited(
        showCommandMenu(
          context,
          notes: notes,
          shortcuts: shortcuts,
          space: LibrarySpace.notes,
          destinations: const [LibrarySpace.notes],
          recentIds: [trip.id],
          displayTime: (instant) => instant,
          taskLabel: (note) => note.title,
          marksOf: (noteId) => [
            for (final tag in store.tagsOf(noteId)) tagMarkOf(tag),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: row('Trip budget'), matching: find.byType(TagDot)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row('Goals - Oct 2026'),
          matching: find.byType(TagDot),
        ),
        findsNothing,
      );
    });

    testWidgets("a task names its note after the note's tag dot, and with no "
        'dot when the note has no tag (Paper 1V10-0)', (tester) async {
      await shelf(tester);
      await tester.binding.setSurfaceSize(const Size(1000, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: TagMarks(
              marksOf: (noteId) => [
                for (final tag in store.tagsOf(noteId)) tagMarkOf(tag),
              ],
              child: CommandMenu(
                notes: notes,
                shortcuts: shortcuts,
                space: LibrarySpace.notes,
                destinations: const [LibrarySpace.notes],
                recentIds: const [],
                displayTime: (instant) => instant,
                taskLabel: (note) => note.title,
                tasks: board,
                onChosen: (choice) => chosen = choice,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder dots() => find.descendant(
        of: row('Book the Sintra train tickets'),
        matching: find.byType(TagDot),
      );

      await type(tester, 'train');
      final dot = tester.widget<TagDot>(dots());
      expect(dot.size, 6);
      expect(dot.colour, tagMarkOf(work).colour);
      expect(
        find.descendant(
          of: row('Book the Sintra train tickets'),
          matching: find.text('Trip budget'),
        ),
        findsOneWidget,
      );

      store.setTags(trip.id, []);
      await type(tester, 'tickets');
      expect(dots(), findsNothing);
      expect(
        find.descendant(
          of: row('Book the Sintra train tickets'),
          matching: find.text('Trip budget'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('# lists the tags with counts, letters narrow them, and ↵ '
        'chooses one to filter by', (tester) async {
      final tags = await shelf(tester);
      await pumpMenu(tester, tags: tags);

      await type(tester, '#');
      expect(find.text('Filter by tag'), findsOneWidget);
      expect(row('Work'), findsOneWidget);
      expect(row('Travel'), findsOneWidget);
      expect(row('Secret'), findsNothing);
      expect(fieldEndKeys(tester), ['esc']);

      await type(tester, '#tr');
      expect(row('Work'), findsNothing);
      expect(row('Travel'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect((chosen! as FilterTagChoice).tagId, travel.id);
    });

    testWidgets('# with no match says so and offers nothing, and a hidden-only '
        'tag is no match', (tester) async {
      final tags = await shelf(tester);
      await pumpMenu(tester, tags: tags);

      await type(tester, '#secret');
      expect(find.text('No tag named “secret”'), findsOneWidget);
      expect(find.textContaining('Hidden'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(chosen, isNull);
    });

    testWidgets('# is plain search where there are no tags', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester);
      await type(tester, '#sintra');
      expect(find.text('Filter by tag'), findsNothing);
      expect(find.text('New note: #sintra'), findsOneWidget);
    });

    testWidgets('Tag note… is offered for the open note, ↵ swaps the menu for '
        'its tags, and ticks follow ↵', (tester) async {
      final tags = await shelf(tester);
      await pumpMenu(tester, tags: tags, tagNote: trip);

      await type(tester, 'tag');
      expect(find.text('Actions'), findsOneWidget);
      expect(row('Tag note…'), findsOneWidget);
      expect(find.text('Trip budget'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('command-menu-tagging')),
        findsOneWidget,
      );
      expect(find.text('Tag note · Trip budget'), findsOneWidget);
      expect(find.byKey(ValueKey('tag-row-${work.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('tag-row-${secret.id}')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(ValueKey('tag-row-${work.id}')),
          matching: find.byType(KapyIcon),
        ),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        [for (final tag in store.tagsOf(trip.id)) tag.name.v],
        ['Work', 'Travel'],
      );
      expect(chosen, isNull);
    });

    testWidgets('in Tag note…, a hidden-only tag\'s name is refused neutrally '
        'and neither picked nor shown', (tester) async {
      final tags = await shelf(tester);
      await pumpMenu(tester, tags: tags, tagNote: trip);
      await type(tester, 'tag');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'secret',
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Create “secret”'), findsOneWidget);
      expect(find.text(chooseAnotherName), findsOneWidget);
      expect(find.textContaining('Hidden'), findsNothing);
      expect(store.tagsOf(trip.id).map((tag) => tag.id), [work.id]);
      expect(store.tags, hasLength(3));
    });

    testWidgets('Tag note… leads only while its name fits the words better '
        'than a note found by them', (tester) async {
      final tags = await shelf(tester);
      notes.create(body: 'Tag ideas\nColours for work');
      await pumpMenu(tester, tags: tags, tagNote: trip);
      await type(tester, 'tag');
      expect(row('Tag note…'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect((chosen! as OpenNoteChoice).note.name, 'Tag ideas');

      chosen = null;
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpMenu(tester, tags: tags, tagNote: trip);
      await type(tester, 'tag note');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Tag note · Trip budget'), findsOneWidget);
    });

    testWidgets('Tag note… is not offered with no open note', (tester) async {
      final tags = await shelf(tester);
      await pumpMenu(tester, tags: tags);
      await type(tester, 'tag');
      expect(row('Tag note…'), findsNothing);
    });

    testWidgets('# and Tag note… never ask Kapy AI', (tester) async {
      final tags = await shelf(tester);
      await pumpMenu(tester, tags: tags, tagNote: trip, askKapyAi: true);

      await type(tester, '#tr');
      expect(find.textContaining('Ask Kapy:'), findsNothing);
      expect(find.text('Ask Kapy'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      expect(chosen, isNull);

      await type(tester, 'tag');
      expect(row('Ask Kapy: tag'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('command-menu-tagging')),
        findsOneWidget,
      );
      expect(find.text('Ask Kapy'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      expect(chosen, isNull);
    });
  });

  group('on a phone', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);

    testWidgets('fills the screen with Cancel and the scope pills', (
      tester,
    ) async {
      await setUpNotes(tester);
      await pumpMenu(tester, phone: true);

      expect(
        tester.getSize(find.byKey(const ValueKey('command-menu'))),
        const Size(393, 852),
      );
      expect(find.byKey(const ValueKey('command-menu-cancel')), findsOneWidget);
      expect(find.byKey(const ValueKey('command-menu-back')), findsNothing);
      for (final scope in ['all', 'notes', 'tasks', 'drawings']) {
        final pill = find.byKey(ValueKey('command-scope-$scope'));
        expect(tester.getSize(pill).height, greaterThanOrEqualTo(44));
        expect(tester.getSize(pill).width, greaterThanOrEqualTo(44));
      }
      Rect chip(String scope) => tester.getRect(
        find.descendant(
          of: find.byKey(ValueKey('command-scope-$scope')),
          matching: find.byType(DecoratedBox),
        ),
      );
      expect(chip('all').width, lessThan(44));
      expect(chip('all').left, 16, reason: 'drawn where 1ZKN-0 puts it');
      expect(chip('notes').left - chip('all').right, 4);
      expect(chip('tasks').left - chip('notes').right, 4);
      await tester.tap(find.byKey(const ValueKey('command-scope-notes')));
      await tester.pumpAndSettle();
      await tester.tapAt(chip('all').centerRight + const Offset(1.5, 0));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.byKey(const ValueKey('command-scope-all'))),
        isSemantics(isSelected: true),
        reason: "All's target reaches past its pill",
      );
      expect(find.byType(Keycap), findsNothing);
    });

    testWidgets('the scope pills show their whole words at large text', (
      tester,
    ) async {
      await setUpNotes(tester);
      Rect chip(String scope) => tester.getRect(
        find.descendant(
          of: find.byKey(ValueKey('command-scope-$scope')),
          matching: find.byType(DecoratedBox),
        ),
      );
      RenderParagraph label(String scope) => tester.renderObject(
        find.descendant(
          of: find.byKey(ValueKey('command-scope-$scope')),
          matching: find.byType(RichText),
        ),
      );

      await pumpMenu(tester, phone: true);
      for (final scope in ['all', 'notes', 'tasks', 'drawings']) {
        expect(
          tester.getSize(find.byKey(ValueKey('command-scope-$scope'))).height,
          44,
        );
        expect(chip(scope).height, 30, reason: scope);
      }

      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      for (final scope in ['all', 'notes', 'tasks', 'drawings']) {
        final text = label(scope);
        expect(
          text.size.height,
          text.getMaxIntrinsicHeight(double.infinity),
          reason: '$scope shows its whole line',
        );
        final whole = tester.getRect(
          find.descendant(
            of: find.byKey(ValueKey('command-scope-$scope')),
            matching: find.byType(RichText),
          ),
        );
        expect(chip(scope).top, lessThanOrEqualTo(whole.top), reason: scope);
        expect(
          chip(scope).bottom,
          greaterThanOrEqualTo(whole.bottom),
          reason: scope,
        );
        expect(
          tester.getSize(find.byKey(ValueKey('command-scope-$scope'))).height,
          greaterThanOrEqualTo(chip(scope).height),
          reason: scope,
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('a scope narrows the results and what Make offers', (
      tester,
    ) async {
      await setUpNotes(tester);
      await pumpMenu(tester, phone: true);
      await type(tester, 'sintra');

      expect(find.text('Make'), findsOneWidget);
      expect(row('New note “sintra”'), findsOneWidget);
      expect(row('New task “sintra”'), findsNothing);
      expect(row('Trip budget'), findsOneWidget);
      expect(row('Sintra day route'), findsOneWidget);
      expect(row('Secret Sintra gift'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('command-scope-tasks')));
      await tester.pumpAndSettle();
      expect(row('Book the Sintra train tickets'), findsOneWidget);
      expect(row('Trip budget'), findsNothing);
      expect(row('Sintra day route'), findsNothing);
      expect(row('New task “sintra”'), findsOneWidget);
      expect(row('New note “sintra”'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('command-scope-drawings')));
      await tester.pumpAndSettle();
      expect(row('Sintra day route'), findsOneWidget);
      expect(row('Trip budget'), findsNothing);
    });

    testWidgets('Return opens the first result', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, phone: true);
      await type(tester, 'goals');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      expect(chosen, isA<OpenNoteChoice>());
      expect((chosen! as OpenNoteChoice).note.title, 'Goals - Oct 2026');
    });

    testWidgets('a task checks off in place and keeps its row', (tester) async {
      await setUpNotes(tester);
      final calls = <bool>[];
      await pumpMenu(
        tester,
        phone: true,
        onSetTaskDone: (item, {required done}) async => calls.add(done),
      );
      await type(tester, 'train');
      final task = board.open.single;
      final check = find.byKey(ValueKey('command-task-check-${task.id}'));
      expect(tester.getSize(check), const Size(44, 44));

      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(calls, [true]);
      expect(chosen, isNull);
      expect(row('Book the Sintra train tickets'), findsOneWidget);

      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(calls, [true, false]);
    });

    testWidgets("a task's title lights the words in semibold, and its note "
        'sits under it (Paper 1ZKN-0)', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, phone: true);
      await type(tester, 'train');

      expect(marked(tester, 'Book the Sintra train tickets'), [
        ('train', AppWeight.font(AppWeight.semibold)),
      ]);
      // The note's row under it shows the same words, without the box.
      final title = tester.getRect(
        find.descendant(
          of: row('Book the Sintra train tickets'),
          matching: find.text('Book the Sintra train tickets'),
        ),
      );
      final note = tester.getRect(
        find.descendant(
          of: row('Book the Sintra train tickets'),
          matching: find.text('Trip budget'),
        ),
      );
      expect(note.top, greaterThanOrEqualTo(title.bottom));
      expect(note.left, title.left);
    });

    testWidgets('Android has a back arrow in place of Cancel', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      await setUpNotes(tester);
      await pumpMenu(tester, phone: true);
      expect(find.byKey(const ValueKey('command-menu-back')), findsOneWidget);
      expect(find.byKey(const ValueKey('command-menu-cancel')), findsNothing);
    });
  });

  group("under the phones' popup keyboard rule", () {
    for (final (name, platform, phone) in [
      ("an iPhone's sheet", TargetPlatform.iOS, true),
      ("an Android phone's page", TargetPlatform.android, true),
      ("a wide screen's dialog", TargetPlatform.iOS, false),
    ]) {
      testWidgets('Quick find in $name opens ready to type', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        await setUpNotes(tester);
        await tester.binding.setSurfaceSize(
          phone ? const Size(393, 852) : const Size(1000, 900),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        late BuildContext context;
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            navigatorObservers: [MobilePopupKeyboardObserver()],
            home: Scaffold(
              body: Builder(
                builder: (inner) {
                  context = inner;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        unawaited(
          showCommandMenu(
            context,
            notes: notes,
            shortcuts: shortcuts,
            space: LibrarySpace.notes,
            destinations: const [LibrarySpace.notes],
            recentIds: const [],
            displayTime: (instant) => instant,
            taskLabel: (note) => note.title,
            phone: phone,
          ),
        );
        await tester.pumpAndSettle();

        final field = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const ValueKey('command-menu-field')),
            matching: find.byType(EditableText),
          ),
        );
        expect(field.focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
      });
    }
  });

  group("the open note's time (KAP-848)", () {
    for (final (action, typed) in [
      ('Remind me…', 'remind'),
      ('Change reminder…', 'change rem'),
      ('Change time…', 'change t'),
    ]) {
      testWidgets('$action is offered as the note menu words it, and ↵ asks '
          'for When on the open note', (tester) async {
        await setUpNotes(tester);
        final trip = notes.notes.firstWhere(
          (note) => note.title == 'Trip budget',
        );
        await pumpMenu(tester, timeNote: (note: trip, action: action));

        await type(tester, typed);
        expect(find.text('Actions'), findsOneWidget);
        expect(row(action), findsOneWidget);
        expect(
          find.descendant(of: row(action), matching: find.text('Trip budget')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: row(action),
            matching: findKapyIcon(ReminderIcons.bell),
          ),
          findsOneWidget,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(chosen, isA<NoteTimeChoice>());
        expect((chosen! as NoteTimeChoice).note.id, trip.id);
      });
    }

    testWidgets('only the words it starts with find it, and with no open note '
        'nothing is offered', (tester) async {
      await setUpNotes(tester);
      final trip = notes.notes.firstWhere(
        (note) => note.title == 'Trip budget',
      );
      await pumpMenu(tester, timeNote: (note: trip, action: 'Remind me…'));
      await type(tester, 'change');
      expect(row('Remind me…'), findsNothing);
      await type(tester, 'r');
      expect(row('Remind me…'), findsNothing, reason: 'two letters at least');

      await pumpMenu(tester);
      await type(tester, 'remind');
      expect(row('Remind me…'), findsNothing);
      expect(row('Change reminder…'), findsNothing);
      expect(row('Change time…'), findsNothing);
    });
  });

  group('the note new tasks go into (KAP-562)', () {
    late Note home;
    late Note trip;

    Future<void> setUpTasksNote(WidgetTester tester) async {
      await setUpNotes(tester);
      home = notes.create(body: 'Tasks\n☐ Call Arjun\n  Ring after lunch');
      trip = notes.notes.firstWhere((note) => note.title == 'Trip budget');
    }

    testWidgets('Recent leaves it out, though it was opened last', (
      tester,
    ) async {
      await setUpTasksNote(tester);
      await pumpMenu(tester, recentIds: [home.id, trip.id]);

      expect(find.text('Recent'), findsOneWidget);
      expect(row('Trip budget'), findsOneWidget);
      // Go to's Tasks alone.
      expect(row('Tasks'), findsOneWidget);
      expect(keycapOn(tester, 'Tasks'), '⌥⌘2');
    });

    testWidgets('a match for it opens Tasks, not the note', (tester) async {
      await setUpTasksNote(tester);
      await pumpMenu(tester);
      await type(tester, 'lunch');

      expect(row('Tasks'), findsOneWidget);
      expect(
        find.descendant(
          of: row('Tasks'),
          matching: findKapyIcon(KapyIcons.tasksOutlined),
        ),
        findsOneWidget,
      );
      await tester.tap(row('Tasks'));
      expect(chosen, isA<GoToChoice>());
      expect((chosen! as GoToChoice).space, LibrarySpace.tasks);
    });

    testWidgets('another note still opens as a note beside it', (tester) async {
      await setUpTasksNote(tester);
      notes.updateBody(trip.id, '${trip.body}\nRing after lunch');
      await pumpMenu(tester);
      await type(tester, 'lunch');

      await tester.tap(row('Trip budget'));
      expect(chosen, isA<OpenNoteChoice>());
      expect((chosen! as OpenNoteChoice).note.id, trip.id);
    });

    group('on a phone', () {
      setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);

      testWidgets("Notes' Recent leaves it out", (tester) async {
        await setUpTasksNote(tester);
        await pumpMenu(tester, phone: true, recentIds: [home.id, trip.id]);
        await tester.tap(find.byKey(const ValueKey('command-scope-notes')));
        await tester.pumpAndSettle();

        expect(row('Trip budget'), findsOneWidget);
        expect(row('Tasks'), findsNothing);
      });

      testWidgets('a match for it opens Tasks', (tester) async {
        await setUpTasksNote(tester);
        await pumpMenu(tester, phone: true);
        await type(tester, 'lunch');
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pump();

        expect(chosen, isA<GoToChoice>());
        expect((chosen! as GoToChoice).space, LibrarySpace.tasks);
      });
    });
  });

  group('meetings', () {
    CalendarEvent meeting(String id, String title, DateTime start) =>
        CalendarEvent(
          kind: CalendarKind.google,
          accountId: 'a',
          calendarId: 'work',
          eventId: id,
          title: title,
          start: start.toUtc(),
          end: start.add(const Duration(minutes: 45)).toUtc(),
          attendees: const [
            CalendarPerson(name: 'Arjun Mehta', email: 'arjun@example.com'),
          ],
        );
    final pricing = meeting(
      'pricing',
      'Pricing review',
      DateTime(2026, 11, 17, 17),
    );
    final call = meeting('call', 'Call with Asha', DateTime(2026, 11, 11, 9));
    const blue = Color(0xFF6D88BE);
    final found = <FoundMeeting>[
      (event: call, color: blue),
      (event: pricing, color: blue),
    ];

    testWidgets('typing finds meetings by title and by who is in them, '
        'soonest first, before notes', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, meetings: found);
      await type(tester, 'arjun');
      expect(groupHeading('Meetings'), findsOneWidget);
      expect(row('Pricing review'), findsOneWidget);
      expect(
        find.descendant(
          of: row('Pricing review'),
          matching: find.text('Today · 17:00'),
        ),
        findsOneWidget,
      );
      expect(row('Call with Asha'), findsOneWidget);
      expect(
        tester.getTopLeft(row('Pricing review')).dy,
        greaterThan(tester.getTopLeft(row('Call with Asha')).dy),
        reason: 'soonest nearest the field',
      );
      await tester.tap(row('Pricing review'));
      await tester.pump();
      expect((chosen! as OpenMeetingChoice).event.key, pricing.key);

      await type(tester, 'asha');
      expect(row('Call with Asha'), findsOneWidget);
      expect(
        find.descendant(
          of: row('Call with Asha'),
          matching: find.text('Wed 11'),
        ),
        findsOneWidget,
      );
      expect(row('Pricing review'), findsNothing);
    });

    testWidgets('typing finds meetings, dark', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, meetings: found);
      await type(tester, 'pricing');
      await expectLater(
        find.byKey(const ValueKey('command-menu')),
        matchesGoldenFile('goldens/command_menu_dark_meetings.png'),
      );
    });

    testWidgets("a phone's field names meetings only while there are some "
        'to find', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, phone: true, meetings: found);
      expect(find.text('Search notes, tasks and meetings'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pumpMenu(tester, phone: true);
      expect(find.text('Search notes and tasks'), findsOneWidget);
      expect(find.textContaining('meetings'), findsNothing);
    });

    testWidgets('with no calendar there is no Meetings group or pill', (
      tester,
    ) async {
      await setUpNotes(tester);
      await pumpMenu(tester, phone: true);
      expect(
        find.byKey(const ValueKey('command-scope-meetings')),
        findsNothing,
      );
      await type(tester, 'arjun');
      expect(find.text('Meetings'), findsNothing);
    });

    testWidgets('a phone narrows to Meetings, which lists those still to '
        'come before anything is typed', (tester) async {
      await setUpNotes(tester);
      await pumpMenu(tester, phone: true, meetings: found);
      await tester.tap(find.byKey(const ValueKey('command-scope-meetings')));
      await tester.pumpAndSettle();
      expect(row('Pricing review'), findsOneWidget);
      expect(row('Call with Asha'), findsNothing);
      await type(tester, 'sintra');
      expect(find.text('No meetings match'), findsOneWidget);
      expect(find.text('Trip budget'), findsNothing);
    });
  });
}
