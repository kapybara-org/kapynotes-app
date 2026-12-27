import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:material_ui/material_ui.dart';

import 'support/note_driver.dart';
import 'test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'task-time-in-editor-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// The times the tasks have, by their words, the days of those on a day
/// with no hour, and a tell when they change.
class _Times extends ChangeNotifier {
  _Times(this.byWords, {this.days = const {}});

  Map<String, TaskTime> byWords;
  Map<String, DateTime> days;
  int asked = 0;

  Map<String, TaskDue> of(String noteId) {
    asked++;
    return {
      for (final MapEntry(key: words, value: day) in days.entries)
        wordsDigest(words): (day: day, time: null),
      for (final MapEntry(key: words, value: time) in byWords.entries)
        wordsDigest(words): (day: time.day, time: time),
    };
  }

  void set(Map<String, TaskTime> next) {
    byWords = next;
    notifyListeners();
  }

  void tell() => notifyListeners();
}

/// Fri 21 Nov 2025, 9:00.
final _now = DateTime(2025, 11, 21, 9);
final _friday = DateTime(2025, 11, 21);
final _tuesday = DateTime(2025, 11, 25);

void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    RegionTime.current.value = const RegionTime();
  });

  late List<String> saved;

  Future<_Times> pumpNote(
    WidgetTester tester,
    String body,
    Map<String, TaskTime> times, {
    Map<String, DateTime> days = const {},
    bool dark = true,
    Set<String> repeating = const {},
    List<String>? ticked,
  }) async {
    final engine = CalcEngine(ratesPerUsd: const {'EUR': 0.86});
    final source = _Times(times, days: days);
    saved = [];
    await tester.binding.setSurfaceSize(const Size(900, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? KapyTheme.dark() : KapyTheme.light(),
        home: Scaffold(
          body: NoteEditor(
            noteId: 'timed',
            initialBody: body,
            initialFormats: const [],
            resultsVisible: true,
            writingFont: WritingFont.clean,
            engine: engine,
            highlighter: Highlighter(engine.registry),
            onDocumentChanged: (body, formats, attachments, edit) =>
                saved.add(body),
            onSettingsPressed: () {},
            shortcuts: ShortcutPrefs(_MemoryStore()),
            now: () => _now,
            taskTimes: (changes: source, of: source.of),
            taskRepeats: (
              of: (_) => {for (final words in repeating) wordsDigest(words)},
              tick: (context, noteId, digest) {
                ticked?.add(digest);
                return true;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return source;
  }

  Finder timeOn(int line) => find.byKey(ValueKey('task-time-$line'));

  String timeText(WidgetTester tester, int line) =>
      tester.widget<Text>(timeOn(line)).data!;

  /// Where [words] stop on their row, on the screen.
  Offset endOf(WidgetTester tester, String words) {
    final driver = NoteDriver(tester);
    final text = driver.value.text;
    final end = text.indexOf(words) + words.length;
    final caret = driver.caretRect(TextPosition(offset: end));
    return driver.toGlobal(caret.centerRight);
  }

  testWidgets("a task's time sits after its words, in the quiet ink, and "
      'only on tasks that have one', (tester) async {
    await pumpNote(
      tester,
      'Call with Arjun\n☐ Send the deck\n☐ Book a room\n',
      {'Send the deck': TaskTime(_friday, 15 * 60, alert: false)},
    );

    expect(timeOn(1), findsOneWidget);
    expect(timeText(tester, 1), '15:00');
    expect(timeOn(2), findsNothing);

    final words = endOf(tester, 'Send the deck');
    final time = tester.getRect(timeOn(1));
    expect(time.left, greaterThan(words.dx));
    expect(time.left - words.dx, lessThan(24));
    expect((time.center.dy - words.dy).abs(), lessThan(4));

    final context = tester.element(timeOn(1));
    expect(
      tester.widget<Text>(timeOn(1)).style?.color,
      context.palette.textSecondary,
    );
  });

  testWidgets("a task that wraps keeps its time after the words on its last "
      'row, and its writing the full width', (tester) async {
    const words =
        'Book the room for the offsite and ask Nadia which of the two dates '
        'in March suits the whole team better, then send everyone the '
        'agenda with the room booked';
    await pumpNote(tester, 'Plans\n☐ $words\n', {
      words: TaskTime(_friday, 10 * 60, alert: false),
    });
    final driver = NoteDriver(tester);
    final text = driver.value.text;
    final first = driver.caretRect(TextPosition(offset: text.indexOf('Book')));
    final last = endOf(tester, words);
    expect(driver.toGlobal(first.center).dy, lessThan(last.dy - 4));
    final time = tester.getRect(timeOn(1));
    expect(time.left, greaterThan(last.dx));
    expect(time.left - last.dx, lessThan(24));
    expect((time.center.dy - last.dy).abs(), lessThan(4));
  });

  testWidgets("it reads in the region's clock, and a later day by its "
      'weekday, as Tasks lists it', (tester) async {
    RegionTime.current.value = const RegionTime(use24Hour: false);
    await pumpNote(tester, 'Plans\n☐ Send the deck\n☐ Pay rent\n', {
      'Send the deck': TaskTime(_friday, 15 * 60, alert: true),
      'Pay rent': TaskTime(_tuesday, 9 * 60, alert: false),
    });
    expect(timeText(tester, 1), '3:00 PM');
    expect(timeText(tester, 2), 'Tue 9:00 AM');
  });

  testWidgets('a task on a day with no hour shows its day, with no bell, '
      'and none on a task with no date', (tester) async {
    await pumpNote(
      tester,
      'Plans\n☐ Send the deck\n☐ Pay rent\n☐ Book a room\n',
      const {},
      days: {'Send the deck': DateTime(2025, 11, 22), 'Pay rent': _tuesday},
    );
    expect(timeText(tester, 1), 'Tomorrow');
    expect(timeText(tester, 2), 'Tue 25');
    expect(timeOn(3), findsNothing);
    expect(find.byKey(const ValueKey('task-time-bell-1')), findsNothing);
  });

  testWidgets('a done task shows no time', (tester) async {
    await pumpNote(tester, 'Plans\n☑ Send the deck\n', {
      'Send the deck': TaskTime(_friday, 15 * 60, alert: false),
    });
    expect(timeOn(1), findsNothing);
  });

  testWidgets('the time is never in the text: typing in the task keeps it '
      'beside the words, and what is saved holds only the words', (
    tester,
  ) async {
    final times = await pumpNote(tester, 'Plans\n☐ Send the deck\n', {
      'Send the deck': TaskTime(_friday, 15 * 60, alert: false),
    });
    final driver = NoteDriver(tester);
    expect(driver.value.text, 'Plans\n☐ Send the deck\n');

    await tester.enterNote('Plans\n☐ Send the deck to Arjun\n');
    await tester.pumpAndSettle();
    expect(timeOn(1), findsOneWidget, reason: 'kept while the tasks catch up');
    expect(saved.last, 'Plans\n☐ Send the deck to Arjun\n');
    expect(saved.any((body) => body.contains('15:00')), isFalse);

    final words = endOf(tester, 'Send the deck to Arjun');
    expect(tester.getRect(timeOn(1)).left, greaterThan(words.dx));

    times.set({
      'Send the deck to Arjun': TaskTime(_friday, 16 * 60, alert: false),
    });
    await tester.pumpAndSettle();
    expect(timeText(tester, 1), '16:00');
    expect(driver.value.text, 'Plans\n☐ Send the deck to Arjun\n');
  });

  testWidgets('the time follows its task when a line goes in above it, and '
      'goes when the task loses it', (tester) async {
    final times = await pumpNote(tester, 'Plans\n☐ Send the deck\n', {
      'Send the deck': TaskTime(_friday, 15 * 60, alert: false),
    });
    await tester.enterNote('Plans\nBefore the call\n☐ Send the deck\n');
    await tester.pumpAndSettle();
    expect(timeOn(1), findsNothing);
    expect(timeText(tester, 2), '15:00');

    times.set({});
    await tester.pumpAndSettle();
    expect(timeOn(2), findsNothing);
  });

  testWidgets('a tell that changes no time draws nothing again', (
    tester,
  ) async {
    final times = await pumpNote(tester, 'Plans\n☐ Send the deck\n', {
      'Send the deck': TaskTime(_friday, 15 * 60, alert: false),
    });
    final before = tester.widget<Text>(timeOn(1));
    times.tell();
    await tester.pump();
    expect(times.asked, greaterThan(1));
    expect(identical(tester.widget<Text>(timeOn(1)), before), isTrue);
  });

  testWidgets('a task that loses its time loses it at once, while another '
      'task keeps its own', (tester) async {
    final times =
        await pumpNote(tester, 'Plans\n☐ Send the deck\n☐ Call Arjun\n', {
          'Send the deck': TaskTime(_friday, 15 * 60, alert: false),
          'Call Arjun': TaskTime(_friday, 16 * 60, alert: false),
        });
    expect(timeText(tester, 1), '15:00');
    expect(timeText(tester, 2), '16:00');

    times.set({'Call Arjun': TaskTime(_friday, 16 * 60, alert: false)});
    await tester.pumpAndSettle();
    expect(timeOn(1), findsNothing);
    expect(timeText(tester, 2), '16:00');
  });

  testWidgets("a task whose words fill their row shows its time on the row "
      'under them, lined up with the words, not the box', (tester) async {
    const words =
        'Book the room for the offsite and ask Nadia which of the two dates '
        'in March suits the whole team better';
    await pumpNote(tester, 'Plans\n☐ $words\n', {
      words: TaskTime(_friday, 10 * 60, alert: false),
    });
    final driver = NoteDriver(tester);
    final text = driver.value.text;
    final first = driver.toGlobal(
      driver.caretRect(TextPosition(offset: text.indexOf('Book'))).centerLeft,
    );
    final last = endOf(tester, words);
    expect((first.dy - last.dy).abs(), lessThan(4), reason: 'one row of words');
    final time = tester.getRect(timeOn(1));
    expect(time.center.dy - last.dy, greaterThan(8), reason: 'the row under');
    expect((time.left - first.dx).abs(), lessThan(1));
  });

  testWidgets('a time that reminds has the bell before it, in the same ink, '
      'and a time that does not stands bare', (tester) async {
    await pumpNote(tester, 'Plans\n☐ Send the deck\n☐ Book a room\n', {
      'Send the deck': TaskTime(_friday, 15 * 60, alert: true),
      'Book a room': TaskTime(_friday, 16 * 60, alert: false),
    });
    final bell = find.byKey(const ValueKey('task-time-bell-1'));
    expect(bell, findsOneWidget);
    expect(find.byKey(const ValueKey('task-time-bell-2')), findsNothing);

    final words = endOf(tester, 'Send the deck');
    final mark = tester.getRect(bell);
    final time = tester.getRect(timeOn(1));
    expect(mark.left, greaterThan(words.dx));
    expect(mark.left - words.dx, lessThan(24));
    expect(time.left, greaterThan(mark.right));
    expect((mark.center.dy - time.center.dy).abs(), lessThan(2));
    expect(
      tester.widget<KapyIcon>(bell).color,
      tester.widget<Text>(timeOn(1)).style?.color,
    );
    expect(timeText(tester, 1), '15:00');
    expect(saved, isEmpty);
  });

  testWidgets("a repeating task's mark follows its time in the same ink, "
      'and its box ticks it through the one tick, staying empty', (
    tester,
  ) async {
    final ticked = <String>[];
    await pumpNote(
      tester,
      'Team\n☐ Send the report\n☐ Book a room\n',
      {
        'Send the report': TaskTime(_friday, 16 * 60, alert: true),
        'Book a room': TaskTime(_friday, 10 * 60, alert: false),
      },
      repeating: {'Send the report'},
      ticked: ticked,
    );
    final mark = find.byKey(const ValueKey('task-time-repeat-1'));
    expect(mark, findsOneWidget);
    expect(find.byKey(const ValueKey('task-time-repeat-2')), findsNothing);
    expect(
      tester.getRect(mark).left,
      greaterThan(tester.getRect(timeOn(1)).right),
    );
    expect(
      tester.widget<KapyIcon>(mark).color,
      tester.widget<Text>(timeOn(1)).style?.color,
    );

    final driver = NoteDriver(tester);
    Future<void> tapBox(int offset) async {
      final box = driver
          .boxesFor(TextSelection(baseOffset: offset, extentOffset: offset + 1))
          .single;
      await tester.tapAt(driver.toGlobal(box.toRect().center));
      await tester.pumpAndSettle();
    }

    await tapBox(23);
    expect(driver.value.text.split('\n'), contains('☑ Book a room'));
    expect(ticked, isEmpty);

    await tester.pump(const Duration(seconds: 1));
    await tapBox(5);
    expect(ticked, [wordsDigest('Send the report')]);
    expect(driver.value.text.split('\n'), contains('☐ Send the report'));
  });

  for (final dark in [true, false]) {
    final shade = dark ? 'dark' : 'light';
    testWidgets('golden: a repeating task in the editor, $shade', (
      tester,
    ) async {
      RegionTime.current.value = RegionTime(use24Hour: !dark);
      await pumpNote(
        tester,
        'Team\n☐ Send the weekly report\n☐ Book a room\n',
        {
          'Send the weekly report': TaskTime(_friday, 16 * 60, alert: true),
          'Book a room': TaskTime(_tuesday, 10 * 60, alert: false),
        },
        repeating: {'Send the weekly report', 'Book a room'},
        dark: dark,
      );
      await expectLater(
        find.byType(NoteEditor),
        matchesGoldenFile('goldens/editor_task_repeat_$shade.png'),
      );
    });
  }

  for (final dark in [true, false]) {
    final shade = dark ? 'dark' : 'light';
    testWidgets('golden: task times in the editor, $shade', (tester) async {
      RegionTime.current.value = RegionTime(use24Hour: dark);
      await pumpNote(
        tester,
        'Call with Arjun\n'
        'Pricing page by Friday.\n'
        '☐ Send the deck\n'
        '☐ Book the room for the offsite and ask Nadia which of the two dates '
        'in March suits the whole team better\n'
        '☐ Ask about seats\n'
        '☑ Share the notes\n',
        {
          'Send the deck': TaskTime(_friday, 15 * 60, alert: true),
          'Book the room for the offsite and ask Nadia which of the two dates '
              'in March suits the whole team better': TaskTime(
            _tuesday,
            10 * 60,
            alert: false,
          ),
          'Share the notes': TaskTime(_friday, 9 * 60, alert: true),
        },
        dark: dark,
      );
      await expectLater(
        find.byType(NoteEditor),
        matchesGoldenFile('goldens/editor_task_time_$shade.png'),
      );
    });
  }
}
