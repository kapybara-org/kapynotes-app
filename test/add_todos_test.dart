import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/add_link.dart';
import 'package:kapy_notes/core/deep_links.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_index.dart' show wordsDigest;
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/add_todos_ask.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart'
    show MemoryStore, notes, prefs, pumpApp, rates, shortcuts, store;
import 'test_fonts.dart';

String fragmentOf(Object? value) =>
    base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

Map<String, Object?> list(
  List<Object?> items, {
  Object? from = 'Call with Arjun',
}) => {'v': 1, 'from': from, 'items': items};

Uri addUri(Object? value, {String base = 'kapynotes://add'}) =>
    Uri.parse('$base#${fragmentOf(value)}');

AddTodos? todosOf(Uri uri) => switch (readAddLink(uri)) {
  AddLinkTodos(:final todos) => todos,
  _ => null,
};

void main() {
  group('reading a link', () {
    test("a computer's kapynotes://add and a phone's go.kapynotes.com", () {
      final value = list([
        {'t': 'Send the deck', 'due': '2027-01-12'},
        {'t': 'Book the room'},
      ]);
      for (final base in [
        'kapynotes://add',
        'https://go.kapynotes.com/add',
        'https://GO.kapynotes.com/add/',
      ]) {
        final todos = todosOf(addUri(value, base: base))!;
        expect(todos.from, 'Call with Arjun');
        expect(
          [for (final item in todos.items) item.text],
          ['Send the deck', 'Book the room'],
        );
        expect(todos.items.first.due, DateTime(2027, 1, 12));
        expect(todos.items.last.due, isNull);
      }
    });

    test('links that are something else are left alone', () {
      final fragment = fragmentOf(
        list([
          {'t': 'x'},
        ]),
      );
      for (final link in [
        'kapynotes://join/abc#$fragment',
        'kapynotes://add/more#$fragment',
        'https://kapynotes.com/add#$fragment',
        'http://go.kapynotes.com/add#$fragment',
        'https://go.kapynotes.com/added#$fragment',
        'https://evil.example/add#$fragment',
      ]) {
        expect(readAddLink(Uri.parse(link)), isNull, reason: link);
      }
    });

    test('anything not exactly the shape is refused whole', () {
      Map<String, Object?> one(Object? due) => list([
        {'t': 'a', 'due': due},
      ]);
      final refused = <Object?>[
        {
          'v': 2,
          'from': 'x',
          'items': [
            {'t': 'a'},
          ],
        },
        {
          'from': 'x',
          'items': [
            {'t': 'a'},
          ],
        },
        list([]),
        list([
          {'t': 'a'},
        ], from: ''),
        list([
          {'t': 'a'},
        ], from: '   '),
        list([
          {'t': 'a'},
        ], from: 7),
        list([
          {'t': ''},
        ]),
        list([
          {'t': 'a'},
          'b',
        ]),
        one(null),
        one(20270112),
        one('2027-02-30'),
        one('2027-1-12'),
        one('2027-01-12T09:00'),
        one(' 2027-01-12'),
        list([
          for (var i = 0; i < 25; i++) {'t': 'to-do $i'},
        ]),
        list([
          {'t': 'x' * 301},
        ]),
        [
          list([
            {'t': 'a'},
          ]),
        ],
      ];
      for (final value in refused) {
        expect(
          readAddLink(addUri(value)),
          isA<AddLinkEmpty>(),
          reason: '$value',
        );
      }
    });

    test('the most a link holds is still read', () {
      final todos = todosOf(
        addUri(
          list([
            for (var i = 0; i < 24; i++) {'t': '😀' * 300},
          ]),
        ),
      )!;
      expect(todos.items, hasLength(24));
    });

    test("nothing that isn't base64url, or is too long, is decoded", () {
      for (final fragment in [
        '',
        'not base64!',
        'YWJj=',
        'A' * (addLinkMaxFragment + 1),
        fragmentOf('a string'),
        base64Url.encode([0xff, 0xfe, 0xfd]),
      ]) {
        expect(
          readAddLink(Uri.parse('kapynotes://add#$fragment')),
          isA<AddLinkEmpty>(),
          reason: fragment,
        );
      }
    });

    test('words stay on their own line and read the way they are written', () {
      final todos = todosOf(
        addUri(
          list([
            {'t': 'Line one\nLine two\tthree'},
            {'t': 'Pay \u202Eyrros\u202C back'},
            {'t': 'Picture\uFFFChere'},
          ], from: 'Call\r\nwith Arjun'),
        ),
      )!;
      expect(todos.from, 'Call with Arjun');
      expect(
        [for (final item in todos.items) item.text],
        ['Line one Line two three', 'Pay yrros back', 'Picture here'],
      );
    });

    test('a long title is cut short for the heading', () {
      expect(addLinkHeading('Call with Arjun'), 'Call with Arjun');
      final cut = addLinkHeading('a' * 80);
      expect(cut.runes.length, addLinkHeadingMax);
      expect(cut, endsWith('…'));
    });
  });

  group('links that open the app', () {
    test('to-dos wait until taken, and are taken once', () {
      final links = DeepLinks(const Stream.empty());
      addTearDown(links.dispose);
      var told = 0;
      links.addListener(() => told++);
      links.offer(
        addUri(
          list([
            {'t': 'a'},
          ]),
        ),
      );
      expect(told, 1);
      expect(links.pending, isNull);
      expect(links.pendingAdd, isA<AddLinkTodos>());
      expect(links.takeAdd(), isA<AddLinkTodos>());
      expect(links.takeAdd(), isNull);
    });

    test('the same link handed over twice at launch is one link', () {
      final links = DeepLinks(const Stream.empty());
      addTearDown(links.dispose);
      var told = 0;
      links.addListener(() => told++);
      final uri = addUri(
        list([
          {'t': 'a'},
        ]),
      );
      links.offer(uri);
      links.takeAdd();
      links.offer(uri);
      expect(told, 1);
      expect(links.pendingAdd, isNull);
    });

    test('a link with nothing readable still says so', () {
      final links = DeepLinks(const Stream.empty());
      addTearDown(links.dispose);
      links.offer(Uri.parse('kapynotes://add'));
      expect(links.takeAdd(), isA<AddLinkEmpty>());
    });
  });

  group('the note Add writes', () {
    const todos = AddTodos(
      from: '# Call with Arjun',
      items: [
        AddTodo('Send [the deck](https://evil.example)'),
        AddTodo('- [ ] nested box'),
        AddTodo('> quoted **loud**'),
        AddTodo('1. numbered'),
      ],
    );

    test('in markdown, the words are only words', () {
      expect(
        addTodosNoteBody(todos, markdown: true),
        [
          r'\# Call with Arjun',
          r'- [ ] Send \[the deck](https://evil.example)',
          r'- [ ] \- \[ ] nested box',
          r'- [ ] \> quoted \*\*loud\*\*',
          r'- [ ] 1\. numbered',
        ].join('\n'),
      );
    });

    test('in either way of writing, a title is never a task', () {
      String titleOf(String from, {required bool markdown}) => addTodosNoteBody(
        AddTodos(from: from, items: const [AddTodo('Send the deck')]),
        markdown: markdown,
      ).split('\n').first;
      for (final markdown in [false, true]) {
        expect(titleOf('☐ Call', markdown: markdown), 'Call');
        expect(titleOf('☐ ☐ Call', markdown: markdown), 'Call');
        expect(titleOf('☑ - [ ] ☐ Call', markdown: markdown), 'Call');
        expect(
          titleOf('☐ ☐', markdown: markdown),
          'Your to-dos from Kapy Notes',
        );
      }
      expect(
        addTodosNoteBody(
          const AddTodos(from: '☐ Call', items: [AddTodo('Send the deck')]),
          markdown: false,
        ),
        'Call\n☐ Send the deck',
      );
    });
  });

  group('Add these to your to-dos?', () {
    setUpAll(loadTestFonts);

    late TaskLibrary library;
    late DeepLinks links;

    setUp(() {
      store = MemoryStore();
      notes = NotesStore(store);
      prefs = LayoutPrefs(store);
      rates = RatesRepository(store);
      shortcuts = ShortcutPrefs(store);
    });

    Future<void> open(
      WidgetTester tester, {
      Size size = const Size(1100, 760),
    }) async {
      await notes.load();
      library = TaskLibrary(
        notes: notes,
        store: store,
        storage: MemoryDocStorage(),
      );
      await library.load();
      links = DeepLinks(const Stream.empty());
      addTearDown(links.dispose);
      await pumpApp(tester, size: size, tasks: library, deepLinks: links);
    }

    final two = list([
      {
        't': 'Ask billing about splitting the first invoice',
        'due': '2027-01-12',
      },
      {'t': 'Send Arjun the deck'},
    ]);

    testWidgets('shows the to-dos and where they came from first', (
      tester,
    ) async {
      await open(tester);
      final before = notes.notes.length;
      links.offer(addUri(two));
      await tester.pumpAndSettle();

      expect(find.text('Add these to your to-dos?'), findsOneWidget);
      expect(find.text('From a link: Call with Arjun'), findsOneWidget);
      expect(
        find.text('Ask billing about splitting the first invoice'),
        findsOneWidget,
      );
      expect(find.textContaining('Tue 12 Jan'), findsOneWidget);
      expect(find.text('Send Arjun the deck'), findsOneWidget);
      expect(find.text('Add 2 to-dos'), findsOneWidget);
      expect(notes.notes.length, before, reason: 'nothing before Add');

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('add-todos')), findsNothing);
      expect(notes.notes.length, before);
    });

    testWidgets("Add writes them as a note's checklist, with their days", (
      tester,
    ) async {
      await open(tester);
      links.offer(addUri(two));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add 2 to-dos'));
      await tester.pumpAndSettle();

      final note = notes.notes.singleWhere(
        (note) => note.body.startsWith('Call with Arjun'),
      );
      expect(
        note.body,
        'Call with Arjun\n'
        '- [ ] Ask billing about splitting the first invoice\n'
        '- [ ] Send Arjun the deck',
      );
      await library.reconcileNow();
      final entries = {
        for (final entry in library.index.entries)
          if (entry.noteId == note.id) entry.words.v: entry,
      };
      DateTime? dayOf(String words) => entries[wordsDigest(words)]!.day.v;
      expect(
        dayOf('Ask billing about splitting the first invoice'),
        DateTime(2027, 1, 12),
      );
      expect(dayOf('Send Arjun the deck'), isNull);
      expect(find.text('Added to Tasks'), findsOneWidget);
    });

    testWidgets('without markdown, a title of boxes keeps every day on its '
        'to-do', (tester) async {
      prefs.markdownEnabled = false;
      await open(tester);
      links.offer(
        addUri(
          list([
            {'t': 'Send the deck', 'due': '2027-01-12'},
            {'t': 'Book the room', 'due': '2027-01-13'},
          ], from: '☐ ☐ Call'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add 2 to-dos'));
      await tester.pumpAndSettle();
      final note = notes.notes.singleWhere(
        (n) => n.body.contains('Book the room'),
      );
      expect(note.body, 'Call\n☐ Send the deck\n☐ Book the room');
      await library.reconcileNow();
      final entries = {
        for (final entry in library.index.entries)
          if (entry.noteId == note.id) entry.words.v: entry,
      };
      expect(entries, hasLength(2));
      expect(
        entries[wordsDigest('Send the deck')]!.day.v,
        DateTime(2027, 1, 12),
      );
      expect(
        entries[wordsDigest('Book the room')]!.day.v,
        DateTime(2027, 1, 13),
      );
    });

    testWidgets('one to-do is asked about as one', (tester) async {
      await open(tester);
      links.offer(
        addUri(
          list([
            {'t': 'Send Arjun the deck'},
          ]),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Add this to your to-dos?'), findsOneWidget);
      expect(find.text('Add 1 to-do'), findsOneWidget);
    });

    testWidgets('a link without to-dos says so, and adds nothing', (
      tester,
    ) async {
      await open(tester);
      final before = notes.notes.length;
      links.offer(Uri.parse('kapynotes://add#bm90IGEgbGlzdA'));
      await tester.pumpAndSettle();
      expect(find.text('This link doesn’t hold any to-dos.'), findsOneWidget);
      expect(find.byKey(const ValueKey('add-todos')), findsNothing);
      expect(notes.notes.length, before);
    });

    testWidgets('on a phone it is a sheet, with every to-do in reach', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await open(tester, size: const Size(393, 852));
      links.offer(
        addUri(
          list([
            for (var i = 0; i < 24; i++) {'t': 'To-do number $i'},
          ]),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Add these to your to-dos?'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Add 24 to-dos'),
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('sharing-ask')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('Add 24 to-dos'));
      await tester.pumpAndSettle();
      expect(
        notes.notes.where((note) => note.body.startsWith('Call with Arjun')),
        hasLength(1),
      );
    });
  });
}
