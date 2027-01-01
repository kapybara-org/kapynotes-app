import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_mentions.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// @ and Add: what they offer, the keys that pick, the picks, what a
/// question sends with the note on screen, and the chips a sent question
/// keeps.

final _now = DateTime(2026, 12, 5, 12);
final _today = DateTime(2026, 12, 5);

Note _note(String id, String body, DateTime day) =>
    Note(id: id, body: body, createdAt: day, updatedAt: day);

final _notes = [
  _note('trip', 'Trip budget\nFlights 420', _today),
  _note(
    'est',
    'Estimates\nKitchen 1200',
    _today.subtract(const Duration(days: 1)),
  ),
  _note('req', 'Requirements\nLogin and estimates', DateTime(2026, 12, 3)),
  _note('todo', 'Todos\nCall Gunjan', DateTime(2026, 11, 20)),
  _note('menu', 'Dinner menu\nPasta', DateTime(2026, 11, 2)),
];

KapyMentionPlace _place({
  String? onScreen = 'trip',
  List<String> open = const ['req'],
  List<String> recent = const ['todo'],
}) => KapyMentionPlace(
  notes: _notes,
  today: _today,
  notesOnDay: (day) => [
    for (final note in _notes)
      if (note.createdAt == day) note,
  ],
  onScreen: onScreen,
  open: open,
  recent: recent,
);

List<String> _labels(List<KapyMentionOffer> offers) => [
  for (final offer in offers) offer.mention.label,
];

Widget _harness(Widget child, {Size size = const Size(360, 700)}) =>
    MaterialApp(
      theme: KapyTheme.light(),
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: SizedBox(width: size.width, height: size.height, child: child),
        ),
      ),
    );

KapyAiPanel _panel(
  FakeKapyAi ai,
  KapyAiPanelController controller, {
  bool inSheet = false,
  bool compact = false,
  ValueChanged<String>? onOpenNote,
}) => KapyAiPanel(
  kapyAi: ai,
  controller: controller,
  inSheet: inSheet,
  compact: compact,
  noteOf: (id) => switch (_notes.where((note) => note.id == id).firstOrNull) {
    final note? => (title: note.title, archived: false),
    null => null,
  },
  onOpenNote: onOpenNote ?? (_) {},
  onManageAccounts: () {},
  onClose: controller.close,
  now: () => _now,
  mentionPlace: _place,
);

final _field = find.byKey(const ValueKey('kapy-ai-field'));
final _offers = find.byKey(const ValueKey('kapy-ai-mentions'));

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_field, text);
  await tester.pump();
}

KapyMention _noteMention(String id, String label) =>
    KapyMention(kind: KapyMentionKind.note, id: id, label: label);

void main() {
  setUpAll(loadTestFonts);

  group('what @ offers', () {
    test('with nothing typed: on screen, open tabs, recent, then days', () {
      final offers = kapyMentionOffers('', _place());
      expect(_labels(offers), [
        'Trip budget',
        'Requirements',
        'Todos',
        'Today',
        'Yesterday',
        'Estimates',
      ]);
      expect(
        [for (final offer in offers) offer.detail],
        ['On screen', 'Open', 'Recent', '1 note', '1 note', '4 Dec'],
      );
    });

    // KAP-902: an untitled note was offered as "New Note" while the rest of
    // the app named it by its first line of words.
    test('names an untitled note as the list does, and finds it by that '
        'name', () {
      final place = KapyMentionPlace(
        notes: [
          _note('lakh', 'New Note\n5 lakh rupees', _today),
          _note('empty', 'New Note', _today),
        ],
        today: _today,
        notesOnDay: (_) => const [],
        onScreen: null,
        open: const ['lakh', 'empty'],
        recent: const [],
      );
      expect(_labels(kapyMentionOffers('', place)), [
        '5 lakh rupees',
        'New Note',
        'Today',
        'Yesterday',
      ]);
      expect(
        _labels(kapyMentionOffers('5 lakh', place)).first,
        '5 lakh rupees',
      );
    });

    test('narrows by title first, then by the words in a note', () {
      expect(_labels(kapyMentionOffers('est', _place())), [
        'Estimates',
        'Requirements',
      ]);
      expect(_labels(kapyMentionOffers('gunjan', _place())), ['Todos']);
      expect(_labels(kapyMentionOffers('menu', _place())), ['Dinner menu']);
    });

    test('matches the start of the title or of a word, in any case, and '
        'ranks the start first', () {
      final welcome = _note('wel', 'Welcome to Kapy Notes\nHello', _today);
      final place = KapyMentionPlace(
        notes: [
          _note('b', 'Trip budget', _today),
          _note('c', 'budget plan', _today.subtract(const Duration(days: 1))),
          welcome,
        ],
        today: _today,
        notesOnDay: (_) => const [],
      );
      expect(_labels(kapyMentionOffers('Wel', place)), [
        'Welcome to Kapy Notes',
      ]);
      expect(_labels(kapyMentionOffers('WELCOME TO', place)), [
        'Welcome to Kapy Notes',
      ]);
      expect(_labels(kapyMentionOffers('kapy', place)), [
        'Welcome to Kapy Notes',
      ]);
      expect(_labels(kapyMentionOffers('BUD', place)), [
        'budget plan',
        'Trip budget',
      ]);
    });

    test('folders follow the same rule, the start of the name first', () {
      final place = KapyMentionPlace(
        notes: _notes,
        today: _today,
        notesOnDay: (_) => const [],
        folders: [
          for (final (id, name) in [
            ('f1', 'Old work'),
            ('f2', 'Work'),
            ('f3', 'Homework'),
            ('f4', 'Home'),
          ])
            Folder(id: id, name: name, parentId: null, depth: 0, createdAt: 0),
        ],
        notesInFolder: (_) => const [],
      );
      expect(
        [
          for (final offer in kapyMentionOffers('WOR', place))
            if (offer.mention.kind == KapyMentionKind.folder)
              offer.mention.label,
        ],
        ['Work', 'Old work', 'Homework'],
      );
    });

    test('folders that fit alike stay in their own order, however many', () {
      final place = KapyMentionPlace(
        notes: _notes,
        today: _today,
        notesOnDay: (_) => const [],
        folders: [
          for (var i = 0; i < 60; i++)
            Folder(
              id: 'f$i',
              name: 'Work ${59 - i}',
              parentId: null,
              depth: 0,
              createdAt: 0,
            ),
        ],
        notesInFolder: (_) => const [],
      );
      final found = kapyMentionOffers('work', place, max: 60);
      expect(
        [for (final offer in found) offer.mention.id],
        [for (var i = 0; i < 60; i++) 'f$i'],
      );
    });

    test('names days: Today, Yesterday, a weekday and a date', () {
      final yesterday = kapyMentionOffers('yest', _place()).single.mention;
      expect(yesterday.kind, KapyMentionKind.day);
      expect(yesterday.id, '2026-12-04');
      expect(yesterday.noteIds, ['est']);
      expect(kapyMentionOffers('3 dec', _place()).single.mention.noteIds, [
        'req',
      ]);
      expect(
        kapyMentionOffers('dec 3', _place()).single.mention.label,
        '3 Dec',
      );
      expect(kapyMentionOffers('2026-11-20', _place()).single.mention.noteIds, [
        'todo',
      ]);
      // 5 Dec 2026 is a Saturday, so Thursday is the 3rd.
      expect(
        kapyMentionOffers('thursday', _place()).single.mention.label,
        '3 Dec',
      );
      // A date later this year than today is last year's.
      expect(
        kapyMentionOffers('20 dec', _place()).single.mention.label,
        '20 Dec 2025',
      );
    });

    test('folders by name, with the notes in them', () {
      final place = KapyMentionPlace(
        notes: _notes,
        today: _today,
        notesOnDay: (_) => const [],
        folders: [
          for (final (id, name) in [('f1', 'Work'), ('f2', 'Home')])
            Folder(id: id, name: name, parentId: null, depth: 0, createdAt: 0),
        ],
        notesInFolder: (id) => id == 'f1' ? _notes.take(2).toList() : [],
      );
      final work = kapyMentionOffers('wor', place).single;
      expect(work.mention.kind, KapyMentionKind.folder);
      expect(work.mention.noteIds, ['trip', 'est']);
      expect(work.detail, 'Notebook · 2 notes');
      expect(work.mention.beyond, 0);

      final big = KapyMentionPlace(
        notes: _notes,
        today: _today,
        notesOnDay: (_) => const [],
        folders: place.folders,
        notesInFolder: (_) => [for (var i = 0; i < 55; i++) _notes[i % 5]],
      );
      final full = kapyMentionOffers('wor', big).single.mention;
      expect(full.noteIds, hasLength(KapyMention.notesMax));
      expect(full.beyond, 15);
      expect(KapyMention.fromJson(full.toJson())!.beyond, 15);
    });

    test('"folder", the old word, offers the notebooks as "notebook" does', () {
      final place = KapyMentionPlace(
        notes: _notes,
        today: _today,
        notesOnDay: (_) => const [],
        folders: [
          for (final (id, name) in [('f1', 'Work'), ('f2', 'Home')])
            Folder(id: id, name: name, parentId: null, depth: 0, createdAt: 0),
        ],
        notesInFolder: (id) => id == 'f1' ? _notes.take(2).toList() : [],
      );
      for (final typed in ['folder', 'Folders', 'notebook', 'Notebooks']) {
        final notebooks = [
          for (final offer in kapyMentionOffers(typed, place))
            if (offer.mention.kind == KapyMentionKind.folder) offer,
        ];
        expect(
          [for (final offer in notebooks) offer.mention.label],
          ['Work', 'Home'],
          reason: typed,
        );
        expect(notebooks.first.detail, 'Notebook · 2 notes', reason: typed);
      }
      expect(
        kapyMentionOffers(
          'note',
          place,
        ).where((offer) => offer.mention.kind == KapyMentionKind.folder),
        isEmpty,
        reason: 'note asks for notes',
      );
    });

    test('leaves out what is already picked, and stops at six rows', () {
      final offers = kapyMentionOffers(
        '',
        _place(),
        taken: {_noteMention('trip', ''), _noteMention('req', '')},
      );
      expect(_labels(offers), [
        'Todos',
        'Today',
        'Yesterday',
        'Estimates',
        'Dinner menu',
      ]);
      expect(
        kapyMentionOffers('', _place(onScreen: null, open: [], recent: [])),
        hasLength(kapyMentionRowsMax),
      );
    });
  });

  group('the composer', () {
    late FakeKapyAi ai;
    late KapyAiPanelController controller;
    setUp(() {
      ai = FakeKapyAi();
      controller = KapyAiPanelController()..open(noteId: 'trip');
    });
    tearDown(() => controller.dispose());

    testWidgets('@ opens at once; arrows and ↵ pick; no chip comes by '
        'itself', (tester) async {
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
      await _type(tester, '@');
      expect(_offers, findsOneWidget);
      // Nothing tags the note on screen, so it is offered first.
      expect(
        find.descendant(of: _offers, matching: find.text('Trip budget')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _offers, matching: find.text('On screen')),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(_offers, findsNothing);
      expect(controller.mentions, [_noteMention('todo', 'Todos')]);
      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
      expect(
        find.byKey(const ValueKey('kapy-ai-picked-note-todo')),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(_field).controller!.text, 'Todos ');
      expect(ai.calls, isEmpty);
    });

    testWidgets('typing finds the note on screen too, and picking it tags it '
        'as any other', (tester) async {
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      await _type(tester, '@TRIP');
      expect(
        find.descendant(of: _offers, matching: find.text('Trip budget')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(controller.mentions, [_noteMention('trip', 'Trip budget')]);
      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
      expect(
        find.byKey(const ValueKey('kapy-ai-picked-note-trip')),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(_field).controller!.text, 'Trip budget ');
    });

    testWidgets('mid-sentence, typing narrows it and Tab picks', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      await _type(tester, 'Compare @esti');
      expect(
        find.descendant(of: _offers, matching: find.text('Estimates')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();

      expect(
        tester.widget<TextField>(_field).controller!.text,
        'Compare Estimates ',
      );
      expect(controller.mentions.single.id, 'est');
    });

    testWidgets('an @ inside a word, like an address, opens nothing', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      await _type(tester, 'Mail sam@est');
      expect(_offers, findsNothing);
    });

    testWidgets('Esc closes it, and it stays closed for that @', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      await _type(tester, '@re');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(_offers, findsNothing);
      expect(controller.isOpen, isTrue);

      await _type(tester, '@req');
      expect(_offers, findsNothing);
      await _type(tester, '@req and @');
      expect(_offers, findsOneWidget);
    });

    testWidgets('a click picks, ✕ takes a pick off, and nothing that '
        'matches says so', (tester) async {
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      await _type(tester, '@dinner');
      await tester.tap(find.text('Dinner menu'));
      await tester.pump();
      expect(controller.mentions.single.id, 'menu');

      await tester.tap(
        find.byKey(const ValueKey('kapy-ai-picked-note-menu-remove')),
      );
      await tester.pump();
      expect(controller.mentions, isEmpty);

      await _type(tester, '@zzz');
      expect(find.text('No notes, days or notebooks match'), findsOneWidget);
    });

    testWidgets('a question sends its picks beside the note on screen, and '
        'the next starts without them', (tester) async {
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      await _type(tester, 'What about @yest');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(ai.calls, ['ask:What about Yesterday:trip']);
      final sent = ai.askedMentions.single.single;
      expect(sent.kind, KapyMentionKind.day);
      expect(sent.id, '2026-12-04');
      expect(sent.noteIds, ['est']);
      expect(controller.mentions, isEmpty);
      expect(
        find.byKey(const ValueKey('kapy-ai-picked-day-2026-12-04')),
        findsNothing,
      );
    });

    testWidgets('Add puts an @ at the caret, which opens the same offers', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      await _type(tester, 'Compare');
      await tester.tap(find.byKey(const ValueKey('kapy-ai-add')));
      await tester.pump();
      expect(tester.widget<TextField>(_field).controller!.text, 'Compare @');
      expect(_offers, findsOneWidget);
    });

    testWidgets('a chat about a period offers no @ and no Add', (tester) async {
      controller.mention(_noteMention('est', 'Estimates'));
      controller.scopeTo(
        RecapPeriod.containing(_today, RecapKind.week, firstWeekday: 1),
      );
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      expect(find.byKey(const ValueKey('kapy-ai-add')), findsNothing);
      await _type(tester, '@');
      expect(_offers, findsNothing);
      expect(
        find.byKey(const ValueKey('kapy-ai-picked-note-est')),
        findsNothing,
      );
    });

    testWidgets('up to twelve picks, and @ says so after that', (tester) async {
      for (var i = 0; i < KapyMention.perQuestion + 2; i++) {
        controller.mention(_noteMention('n$i', 'Note $i'));
      }
      expect(controller.mentions, hasLength(KapyMention.perQuestion));
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      await _type(tester, '@');
      expect(find.text('A question reads up to 12 picks'), findsOneWidget);
    });
  });

  group('on a phone', () {
    testWidgets('Add opens a sheet with a search over the same offers', (
      tester,
    ) async {
      final ai = FakeKapyAi()..set(model: KapyModel.cloud);
      final controller = KapyAiPanelController()..open(noteId: 'trip');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _harness(
          _panel(ai, controller, inSheet: true),
          size: const Size(390, 760),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ai-add')));
      await tester.pumpAndSettle();
      for (final item in [
        'Camera',
        'Photos',
        'File',
        'Note',
        'Day',
        'Notebook',
        'Kapy AI Cloud',
      ]) {
        expect(find.text(item), findsOneWidget);
      }
      await tester.tap(find.text('Note'));
      await tester.pumpAndSettle();
      expect(find.text('Add to your question'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('kapy-ai-mention-search')),
        'est',
      );
      await tester.pump();
      await tester.tap(find.text('Estimates').last);
      await tester.pumpAndSettle();

      expect(find.text('Add to your question'), findsNothing);
      expect(controller.mentions.single.id, 'est');
      expect(
        find.byKey(const ValueKey('kapy-ai-picked-note-est')),
        findsOneWidget,
      );
    });

    testWidgets('@ offers sit above the field, so above the keyboard', (
      tester,
    ) async {
      final ai = FakeKapyAi();
      final controller = KapyAiPanelController()..open(noteId: 'trip');
      addTearDown(controller.dispose);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(
        _harness(
          _panel(ai, controller, compact: true),
          size: const Size(390, 760),
        ),
      );
      await _type(tester, '@');
      expect(_offers, findsOneWidget);
      expect(
        tester.getBottomLeft(_offers).dy,
        lessThan(tester.getTopLeft(_field).dy),
      );
    });
  });

  testWidgets('a sent question shows its picks, and a note opens from one', (
    tester,
  ) async {
    final at = DateTime(2026, 12, 5, 11);
    final chat = KapyChat(
      id: 'c1',
      title: 'Compare',
      createdAt: at,
      updatedAt: at,
      model: FakeKapyAi.appleIntelligence,
      messages: [
        KapyMessage(
          id: 'q',
          role: KapyRole.user,
          text: 'Compare Estimates and Yesterday',
          at: at,
          mentions: const [
            KapyMention(kind: KapyMentionKind.note, id: 'est', label: ''),
            KapyMention(
              kind: KapyMentionKind.day,
              id: '2026-12-04',
              label: 'Yesterday',
              noteIds: ['est'],
            ),
            KapyMention(kind: KapyMentionKind.note, id: 'gone', label: ''),
          ],
        ),
        KapyMessage(
          id: 'a',
          role: KapyRole.assistant,
          text: 'Estimates is higher.',
          at: at,
          model: FakeKapyAi.appleIntelligence,
          read: [
            KapyNoteRef(noteId: 'trip', title: 'Trip budget', edited: at),
            KapyNoteRef(noteId: 'est', title: 'Estimates', edited: at),
          ],
        ),
      ],
    );
    final ai = FakeKapyAi(chatList: [chat])..openChat('c1');
    final controller = KapyAiPanelController()..open();
    addTearDown(controller.dispose);
    final opened = <String>[];
    await tester.pumpWidget(
      _harness(_panel(ai, controller, onOpenNote: opened.add)),
    );

    expect(
      find.byKey(const ValueKey('kapy-ai-asked-day-2026-12-04')),
      findsOneWidget,
    );
    expect(find.text('Note not available'), findsOneWidget);
    expect(find.text('Read the 2 notes you asked about'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('kapy-ai-asked-note-est')));
    expect(opened, ['est']);
  });

  testWidgets('Edit and ask again puts the question back with its picks', (
    tester,
  ) async {
    final at = DateTime(2026, 12, 5, 11);
    const yesterday = KapyMention(
      kind: KapyMentionKind.day,
      id: '2026-12-04',
      label: 'Yesterday',
      noteIds: ['est'],
    );
    final chat = KapyChat(
      id: 'c1',
      title: 'Compare',
      createdAt: at,
      updatedAt: at,
      model: FakeKapyAi.appleIntelligence,
      messages: [
        KapyMessage(
          id: 'q',
          role: KapyRole.user,
          text: 'Compare these',
          at: at,
          mentions: const [
            KapyMention(
              kind: KapyMentionKind.note,
              id: 'trip',
              label: 'Trip budget',
            ),
            KapyMention(
              kind: KapyMentionKind.note,
              id: 'est',
              label: 'Estimates',
            ),
            yesterday,
          ],
        ),
        KapyMessage(
          id: 'a',
          role: KapyRole.assistant,
          text: 'Estimates is higher.',
          at: at,
          model: FakeKapyAi.appleIntelligence,
        ),
      ],
    );
    final ai = FakeKapyAi(chatList: [chat])..openChat('c1');
    final controller = KapyAiPanelController()..open(noteId: 'trip');
    addTearDown(controller.dispose);
    await tester.pumpWidget(_harness(_panel(ai, controller)));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(location: Offset.zero);
    await gesture.moveTo(tester.getCenter(find.text('Compare these')));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('kapy-ai-question-edit')));
    await tester.pump();
    expect(controller.composer.text, 'Compare these');
    // Trip budget is the note on screen, and still comes back as a pick.
    expect(controller.mentions.map((mention) => mention.id), [
      'trip',
      'est',
      '2026-12-04',
    ]);
    expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
    expect(
      find.byKey(const ValueKey('kapy-ai-picked-note-trip')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('kapy-ai-picked-note-est')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('kapy-ai-picked-day-2026-12-04')),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 3));
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));
}
