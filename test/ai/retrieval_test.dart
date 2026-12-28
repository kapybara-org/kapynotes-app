import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/asked_span.dart';
import 'package:kapy_notes/ai/retrieval.dart';
import 'package:kapy_notes/data/notes_store.dart';

import 'ai_fakes.dart';

void main() {
  const budget = RetrievalBudget.cloud;

  test('reads matching notes, best first, and counts them', () async {
    final store = await notesWith([
      noteJson('body', 'Groceries\nLisbon tram tickets'),
      noteJson('title', 'Lisbon trip\nflights and hotel'),
      noteJson('other', 'Berlin'),
      noteJson(
        'old',
        'Lisbon',
        updated: testNow.subtract(const Duration(days: 9)),
      ),
    ]);
    final result = retrieve(
      store: store,
      question: 'What did I plan for Lisbon?',
      budget: budget,
    );
    expect(result.notes.map((note) => note.id), ['title', 'old', 'body']);
    expect(result.matching, 3);
  });

  test('the results beside each line are read, and worked out only for the '
      'notes that are sent', () async {
    final store = await notesWith([
      for (var i = 0; i < 5; i++)
        noteJson('n$i', 'Lisbon $i\nhotel 100\nfood 50\ntotal'),
    ]);
    final worked = <String>[];
    final result = retrieve(
      store: store,
      question: 'Lisbon total?',
      budget: const RetrievalBudget(
        notes: 2,
        chars: 24000,
        charsPerNote: 12000,
      ),
      results: (note) {
        worked.add(note.id);
        return {1: '100', 3: '150'};
      },
    );
    expect(result.notes, hasLength(2));
    expect(result.matching, 5);
    expect(worked, [for (final note in result.notes) note.id]);
    expect(
      result.notes.first.text,
      endsWith('\nhotel 100 → 100\nfood 50\ntotal → 150'),
    );
  });

  test('a mentioned note is read with its results too', () async {
    final store = await notesWith([
      noteJson('trip', 'Trip\nhotel 100\nfood 50\ntotal'),
    ]);
    final result = retrieve(
      store: store,
      question: 'what is the total?',
      budget: budget,
      mentioned: ['trip'],
      results: (note) => {1: '100', 3: '150'},
    );
    expect(result.notes.single.text, endsWith('\ntotal → 150'));
  });

  test('drops stop words and punctuation', () {
    expect(questionTerms('What did I plan for the trip to Lisbon?'), [
      'plan',
      'trip',
      'lisbon',
    ]);
    expect(questionTerms("Find my notes about Sam's party"), ['sam', 'party']);
  });

  test('a question of only stop words matches nothing', () async {
    final store = await notesWith([noteJson('a', 'What is this')]);
    final result = retrieve(
      store: store,
      question: 'what is it?',
      budget: budget,
    );
    expect(result.notes, isEmpty);
    expect(result.matching, 0);
  });

  test('reads yesterday\'s notes for "yesterday"', () async {
    final store = await notesWith([
      noteJson(
        'y',
        'Standup',
        updated: testNow.subtract(const Duration(days: 1)),
      ),
      noteJson('t', 'Standup two'),
    ]);
    final result = retrieve(
      store: store,
      question: 'Summarise what I wrote yesterday',
      budget: budget,
    );
    expect(result.notes.map((note) => note.id), ['y']);
  });

  test('reads archived notes and never hidden ones', () async {
    final store = await notesWith([
      noteJson('archived', 'Lisbon archive', archived: true),
      noteJson('hidden', 'Lisbon secret', hidden: true),
      noteJson('both', 'Lisbon both', hidden: true, archived: true),
    ]);
    final result = retrieve(store: store, question: 'Lisbon', budget: budget);
    expect(result.notes.map((note) => note.id), ['archived']);
    expect(result.matching, 1);
  });

  test('a question that points at the open note reads it alone, and one '
      'that does not reads the notes that match', () async {
    final store = await notesWith([
      noteJson('lisbon', 'Lisbon'),
      noteJson('archived', 'Lisbon archive', archived: true),
      noteJson('open', 'Groceries'),
    ]);
    for (final question in [
      'what do you think about these',
      'summarise this',
      'Sum it up',
      'make it shorter',
      'kya yeh theek hai?',
      'इसका सार बताओ',
    ]) {
      final result = retrieve(
        store: store,
        question: question,
        budget: budget,
        onScreen: 'open',
      );
      expect(result.notes.map((note) => note.id), ['open'], reason: question);
      expect(result.about, 'open', reason: question);
      expect(result.matching, 0, reason: 'nothing was searched');
    }
    final lisbon = retrieve(
      store: store,
      question: 'Lisbon',
      budget: budget,
      onScreen: 'open',
    );
    expect(lisbon.notes.map((note) => note.id), ['lisbon', 'archived']);
    expect(lisbon.about, isNull);
  });

  test('never reads a deleted note, nor anything for a question about a '
      'deleted open note', () async {
    final store = await notesWith([
      noteJson('open', 'Lisbon'),
      noteJson('deleted', 'Lisbon bin', trashed: true),
      noteJson('both', 'Lisbon old', archived: true, trashed: true),
    ]);
    final search = retrieve(store: store, question: 'Lisbon', budget: budget);
    expect(search.notes.map((note) => note.id), ['open']);
    final gone = retrieve(
      store: store,
      question: 'summarise this',
      budget: budget,
      onScreen: 'deleted',
      everything: true,
    );
    expect(gone.notes, isEmpty);
  });

  test('a hidden open note is never read, nor anything in its place', () async {
    final store = await notesWith([
      noteJson('open', 'Lisbon', hidden: true),
      noteJson('other', 'Groceries'),
    ]);
    final result = retrieve(
      store: store,
      question: 'Summarise this note',
      budget: budget,
      onScreen: 'open',
      everything: true,
    );
    expect(result.notes, isEmpty);
    expect(result.matching, 0);
  });

  test('keeps to the budget', () async {
    final long = 'Lisbon ${'x' * 20000}';
    final store = await notesWith([
      for (var i = 0; i < 15; i++) noteJson('n$i', long),
    ]);
    final cloud = retrieve(store: store, question: 'Lisbon', budget: budget);
    expect(cloud.notes, hasLength(4));
    expect(cloud.notes.every((note) => note.text.length <= 12000), isTrue);
    expect(
      cloud.notes.fold<int>(0, (sum, note) => sum + note.text.length),
      lessThanOrEqualTo(48000),
    );
    expect(cloud.matching, 15);

    final short = await notesWith([
      for (var i = 0; i < 15; i++) noteJson('n$i', 'Lisbon'),
    ]);
    expect(
      retrieve(store: short, question: 'Lisbon', budget: budget).notes,
      hasLength(12),
    );

    final device = retrieve(
      store: store,
      question: 'Lisbon',
      budget: RetrievalBudget.device(5000),
    );
    expect(device.notes, hasLength(1));
    expect(device.notes.single.text.length, 5000);
  });

  test('readableNotes drops a note hidden after it was read', () async {
    final store = await notesWith([
      noteJson('a', 'Lisbon'),
      noteJson('b', 'Lisbon two'),
    ]);
    final read = retrieve(
      store: store,
      question: 'Lisbon',
      budget: budget,
    ).notes;
    store.hide('a');
    expect(readableNotes(store, read).map((note) => note.id), ['b']);
  });

  group('a period', () {
    ReadNote read(String id, String title, String text, {int daysAgo = 0}) =>
        ReadNote(
          id: id,
          title: title,
          text: '$title\n$text',
          edited: testNow.subtract(Duration(days: daysAgo)),
        );

    test('reads only what the period holds, never a hidden note', () async {
      final store = await notesWith([
        noteJson('acme', 'Acme call\npricing'),
        noteJson('outside', 'Acme pricing from October'),
        noteJson('hidden', 'Acme secret', hidden: true),
      ]);
      final result = retrieve(
        store: store,
        question: 'What about Acme pricing?',
        budget: budget,
        scope: RetrievalScope(
          notes: [
            read('acme', 'Acme call', 'pricing'),
            read('hidden', 'Acme secret', 'pricing'),
          ],
          total: 1,
        ),
      );
      expect(result.notes.map((note) => note.id), ['acme']);
      expect(result.matching, 1);
    });

    test('ranks against the question, then reads the latest first', () async {
      final store = await notesWith([
        noteJson('a', 'Gym'),
        noteJson('b', 'Acme'),
        noteJson('c', 'Acme kickoff'),
      ]);
      final scope = RetrievalScope(
        notes: [
          read('a', 'Gym', 'legs', daysAgo: 0),
          read('b', 'Standup', 'Acme deck', daysAgo: 1),
          read('c', 'Acme kickoff', 'slides', daysAgo: 3),
          read('', 'Tasks', 'Done:\n- Send the Acme deck'),
        ],
        total: 3,
      );
      final matched = retrieve(
        store: store,
        question: 'Acme',
        budget: budget,
        scope: scope,
      );
      expect(matched.notes.map((note) => note.title), [
        'Acme kickoff',
        'Tasks',
        'Standup',
      ]);
      expect(matched.matching, 2, reason: 'the notes, not the tasks note');

      final any = retrieve(
        store: store,
        question: 'What did I get done this week?',
        budget: budget,
        scope: scope,
      );
      expect(any.notes.map((note) => note.title), [
        'Gym',
        'Tasks',
        'Standup',
        'Acme kickoff',
      ], reason: 'no word in it is in the period, so every note is read');
      expect(any.matching, 3, reason: 'all the notes the period holds');
    });

    test('a time word does not reach outside the period', () async {
      final store = await notesWith([noteJson('old', 'Old')]);
      final result = retrieve(
        store: store,
        question: 'What did I write yesterday?',
        budget: budget,
        scope: RetrievalScope(
          notes: [read('old', 'Old', 'words', daysAgo: 30)],
          total: 1,
        ),
      );
      expect(result.notes.single.id, 'old');
    });

    test('its recap is read first, as one of the twelve', () async {
      final store = await notesWith([
        for (var i = 0; i < 14; i++) noteJson('n$i', 'Note $i'),
      ]);
      final result = retrieve(
        store: store,
        question: 'Anything',
        budget: budget,
        scope: RetrievalScope(
          notes: [for (var i = 0; i < 14; i++) read('n$i', 'Note $i', 'x')],
          total: 14,
          overview: read('', 'Recap · 17–23 Nov', 'TITLE: A calm week'),
        ),
      );
      expect(result.notes, hasLength(budget.notes));
      expect(result.notes.first.title, 'Recap · 17–23 Nov');
      expect(result.matching, 14);
    });

    test('stays within the characters a model reads', () async {
      final store = await notesWith([
        for (var i = 0; i < 6; i++) noteJson('n$i', 'Note $i'),
      ]);
      final result = retrieve(
        store: store,
        question: 'Anything',
        budget: budget,
        scope: RetrievalScope(
          notes: [
            for (var i = 0; i < 6; i++) read('n$i', 'Note $i', 'x' * 20000),
          ],
          total: 6,
        ),
      );
      final chars = result.notes.fold(0, (sum, note) => sum + note.text.length);
      expect(chars, lessThanOrEqualTo(budget.chars));
      expect(
        result.notes.every((note) => note.text.length <= budget.charsPerNote),
        isTrue,
      );
    });
  });

  group('notes picked with @', () {
    const small = RetrievalBudget(notes: 3, chars: 300, charsPerNote: 200);

    test('read with the open note first when the question points at it, in '
        'full when they fit', () async {
      final store = await notesWith([
        noteJson('trip', 'Trip budget\nFlights 420'),
        noteJson('est', 'Estimates\nKitchen 1200'),
        noteJson('menu', 'Dinner menu\nPasta'),
      ]);
      final result = retrieve(
        store: store,
        question: 'Compare these',
        budget: small,
        onScreen: 'trip',
        mentioned: ['est', 'trip'],
      );
      expect(result.notes.map((note) => note.id), ['trip', 'est']);
      expect(result.notes.last.text, 'Estimates\nKitchen 1200');
      expect(result.partly, isEmpty);
      expect(result.leftOver, 0);
    });

    test('a long one gets an even share of the room and is named as read '
        'in part', () async {
      final long = 'Estimates\n${'kitchen ' * 60}';
      final store = await notesWith([
        noteJson('trip', 'Trip budget\nFlights 420'),
        noteJson('est', long),
        noteJson('req', 'Requirements\n${'login ' * 60}'),
      ]);
      final result = retrieve(
        store: store,
        question: 'Compare',
        budget: small,
        mentioned: ['trip', 'est', 'req'],
      );
      expect(result.notes.first.text, 'Trip budget\nFlights 420');
      expect(result.notes[1].text, long.substring(0, 138));
      expect(result.notes[2].text.length, 138);
      expect(
        result.notes.fold<int>(0, (sum, note) => sum + note.text.length),
        lessThanOrEqualTo(small.chars),
      );
      expect(result.partly, ['Estimates', 'Requirements']);
    });

    test('past the most one answer reads, the rest are counted, and hidden '
        'or deleted ones are never read', () async {
      final store = await notesWith([
        for (var i = 0; i < 5; i++) noteJson('n$i', 'Note $i'),
        noteJson('secret', 'Secret', hidden: true),
      ]);
      final result = retrieve(
        store: store,
        question: 'Sum up',
        budget: small,
        mentioned: ['secret', 'gone', 'n0', 'n1', 'n2', 'n3', 'n4'],
      );
      expect(result.notes.map((note) => note.id), ['n0', 'n1', 'n2']);
      expect(result.leftOver, 2);
    });
  });

  group('finding notes by meaning', () {
    Future<NotesStore> trip() => notesWith([
      noteJson(
        'spring',
        'Spring break\nFlights ₹42,000\nHotel in Alfama ₹30,000\nFood ₹12,000',
        updated: testNow.subtract(const Duration(days: 10)),
      ),
      noteJson(
        'groceries',
        'Groceries\nMilk ₹60',
        updated: testNow.subtract(const Duration(days: 10)),
      ),
      noteJson('standup', 'Standup\nShip the beta'),
    ]);

    test('"How much is my Lisbon trip so far?" finds the trip by its place, '
        'its topic and its amounts', () async {
      final result = retrieve(
        store: await trip(),
        question: 'How much is my Lisbon trip so far?',
        budget: budget,
      );
      expect(result.notes.map((note) => note.id).first, 'spring');
      expect(result.notes.map((note) => note.id), isNot(contains('standup')));
      expect(result.lookedFor, isNull);
    });

    test('a word finds its other forms', () async {
      final store = await notesWith([
        noteJson('hotel', 'Booking\nTwo hotels near the station'),
        noteJson('other', 'Groceries\nMilk'),
      ]);
      for (final question in [
        'Which hotel did I book?',
        'Have I booked the hotels?',
      ]) {
        final result = retrieve(
          store: store,
          question: question,
          budget: budget,
        );
        expect(result.notes.map((note) => note.id), [
          'hotel',
        ], reason: question);
      }
    });

    test('the note on screen is not read only for being open', () async {
      final result = retrieve(
        store: await trip(),
        question: 'Is anything still missing?',
        budget: budget,
        onScreen: 'standup',
      );
      expect(result.notes, isEmpty);
      expect(result.lookedFor, ['missing']);
    });

    test(
      'the note on screen ranks first among notes that match as well',
      () async {
        final store = await notesWith([
          noteJson('a', 'Plumber\nCall on Monday'),
          noteJson('b', 'House\nPlumber on Friday'),
        ]);
        final result = retrieve(
          store: store,
          question: 'When is the plumber coming?',
          budget: budget,
          onScreen: 'b',
        );
        expect(result.notes.map((note) => note.id), ['b', 'a']);
      },
    );

    test('with nothing that matches, it says what it looked for', () async {
      final result = retrieve(
        store: await trip(),
        question: 'What did the dentist say?',
        budget: budget,
      );
      expect(result.notes, isEmpty);
      expect(result.lookedFor, ['dentist']);
    });

    test('a hidden note on screen is never read', () async {
      final store = await notesWith([
        noteJson('secret', 'Secret\nAlfama', hidden: true),
      ]);
      final result = retrieve(
        store: store,
        question: 'Lisbon?',
        budget: budget,
        onScreen: 'secret',
      );
      expect(result.notes, isEmpty);
    });
  });

  group('with nothing tagged, all the notes', () {
    Future<NotesStore> notebook() => notesWith([
      noteJson('today', 'Standup\nShip the beta, then the release notes'),
      noteJson(
        'monday',
        'Plumber\nCall about the leak',
        updated: testNow.subtract(const Duration(days: 2)),
      ),
      noteJson(
        'secret',
        'Diary\nNothing to see',
        updated: testNow.subtract(const Duration(hours: 1)),
        hidden: true,
      ),
      noteJson(
        'archived',
        'Recipes\nDal tadka',
        updated: testNow.subtract(const Duration(days: 4)),
        archived: true,
      ),
      noteJson(
        'march',
        'Lisbon\nTram 28',
        updated: testNow.subtract(const Duration(days: 40)),
      ),
      noteJson(
        'gone',
        'Deleted\nGone',
        updated: testNow.subtract(const Duration(minutes: 5)),
        trashed: true,
      ),
    ]);

    Retrieval ask(NotesStore store, String question, {bool hidden = false}) =>
        retrieve(
          store: store,
          question: question,
          budget: budget,
          everything: true,
          hidden: hidden,
        );

    test('"what am i upto?" reads the last week\'s notes, latest first, and '
        'none from before it', () async {
      final result = ask(await notebook(), 'what am i upto?');
      expect(result.notes.map((note) => note.id), [
        'today',
        'monday',
        'archived',
      ]);
      expect(result.recent, isTrue);
      expect(result.latest, 3);
      expect(result.matching, 0);
    });

    test('so does "kya chal raha hai?", with no Hinglish word left to look '
        'for', () async {
      final result = ask(await notebook(), 'kya chal raha hai?');
      expect(result.notes.map((note) => note.id), [
        'today',
        'monday',
        'archived',
      ]);
      expect(result.lookedFor, isEmpty);
    });

    test('a note the question names is read before the recent notes, '
        'however long they are', () async {
      final long = List.filled(700, 'standup notes and more words').join(' ');
      final store = await notesWith([
        for (var i = 0; i < 8; i++)
          noteJson(
            'day$i',
            'Daily $i\n$long',
            updated: testNow.subtract(Duration(hours: i + 1)),
          ),
        noteJson(
          'board',
          'Board meeting\nBudget, hiring, Q1 plan',
          updated: testNow.subtract(const Duration(days: 20)),
        ),
      ]);
      for (final question in [
        'board agenda',
        'What is the board working on?',
      ]) {
        final result = ask(store, question);
        expect(result.notes.first.id, 'board', reason: question);
        expect(result.matching, 1, reason: question);
      }
    });

    test('so does an activity question that names a note, the one it names '
        'first and then the recent notes', () async {
      final result = ask(
        await notebook(),
        'What am I up to, and what about Lisbon?',
      );
      expect(result.notes.map((note) => note.id), [
        'march',
        'today',
        'monday',
        'archived',
      ]);
      expect(result.latest, 3);
      expect(result.matching, 1);
    });

    test(
      'a question whose words no note holds reads the recent notes, still '
      'saying what it looked for, and never a hidden or deleted one',
      () async {
        final result = ask(await notebook(), 'What did the dentist say?');
        expect(result.notes.map((note) => note.id), [
          'today',
          'monday',
          'archived',
        ]);
        expect(result.recent, isTrue);
        expect(result.lookedFor, ['dentist']);
      },
    );

    test('with no note in the last week, the latest notes, so it is never '
        'empty', () async {
      final store = await notesWith([
        noteJson(
          'old',
          'Lisbon\nTram 28',
          updated: testNow.subtract(const Duration(days: 40)),
        ),
        noteJson(
          'older',
          'Berlin\nU-Bahn',
          updated: testNow.subtract(const Duration(days: 90)),
        ),
      ]);
      expect(ask(store, 'what am i upto?').notes.map((note) => note.id), [
        'old',
        'older',
      ]);
    });

    test('a weak match, holding less than half the question\'s words, adds '
        'the recent notes after it', () async {
      final result = ask(
        await notebook(),
        'What did the dentist say about the leak and the bill?',
      );
      expect(result.notes.map((note) => note.id), [
        'monday',
        'today',
        'archived',
      ]);
      expect(result.matching, 1);
      expect(result.latest, 2);
    });

    test('matches that answer it are read alone', () async {
      final result = ask(await notebook(), 'When does the plumber come?');
      expect(result.notes.map((note) => note.id), ['monday']);
      expect(result.recent, isFalse);
      expect(result.latest, 0);
      expect(result.matching, 1);
    });

    test('Hidden Notes, while open, is read too', () async {
      final result = ask(
        await notebook(),
        'What did the dentist say?',
        hidden: true,
      );
      expect(result.notes.map((note) => note.id).take(2), ['today', 'secret']);
    });

    test('the recent notes stop at eight, and at the budget', () async {
      final store = await notesWith([
        for (var i = 0; i < 12; i++)
          noteJson(
            'n$i',
            'Day $i\nWork',
            updated: testNow.subtract(Duration(hours: i)),
          ),
      ]);
      expect(ask(store, 'what am i upto?').notes, hasLength(8));
      expect(
        retrieve(
          store: store,
          question: 'what am i upto?',
          budget: const RetrievalBudget(
            notes: 2,
            chars: 4000,
            charsPerNote: 2000,
          ),
          everything: true,
        ).notes.map((note) => note.id),
        ['n0', 'n1'],
      );
    });

    test(
      'without it, as for the coding apps, nothing matching reads nothing',
      () async {
        for (final question in [
          'What did the dentist say?',
          'what am i upto?',
        ]) {
          final result = retrieve(
            store: await notebook(),
            question: question,
            budget: budget,
          );
          expect(result.notes, isEmpty, reason: question);
          expect(result.recent, isFalse, reason: question);
        }
      },
    );
  });

  test('what asks about lately, and what does not', () {
    for (final question in [
      'what am i upto?',
      'What am I up to?',
      'What have I been doing?',
      'catch me up',
      "What's on my plate?",
      "what's going on",
      'What am I working on lately?',
      'kya chal raha hai',
      'aajkal kya kar raha hoon',
    ]) {
      expect(asksAboutLately(question), isTrue, reason: question);
    }
    for (final question in [
      'What did I decide about the lease?',
      'When does the plumber come?',
      'How much is the Lisbon trip so far?',
      'Setup notes',
    ]) {
      expect(asksAboutLately(question), isFalse, reason: question);
    }
  });

  group('the open note, with nothing tagged', () {
    Future<NotesStore> library() => notesWith([
      noteJson('grocery', 'Grocery list\nMilk\nEggs'),
      noteJson('repairs', 'Home repairs\nGeyser leaks\nPlumber: Ramesh'),
      noteJson('plan', 'Q3 plan\nHire two designers'),
      noteJson('dentist', 'Dentist\nNext check-up on 8 Jan'),
    ]);

    test('is never sent for a question about another note', () async {
      final result = retrieve(
        store: await library(),
        question: 'When is my next dentist appointment?',
        budget: budget,
        onScreen: 'grocery',
        everything: true,
      );
      expect(result.notes.map((note) => note.id), ['dentist']);
      expect(result.about, isNull);
    });

    test('is read alone when it holds every word of the question', () async {
      final result = retrieve(
        store: await library(),
        question: 'Who is the plumber?',
        budget: budget,
        onScreen: 'repairs',
        everything: true,
      );
      expect(result.notes.map((note) => note.id), ['repairs']);
      expect(result.about, 'repairs');
    });

    test('a question that points at it and names another note reads both, '
        'the open one first', () async {
      final result = retrieve(
        store: await library(),
        question: 'Compare this with the Q3 plan',
        budget: budget,
        onScreen: 'repairs',
        everything: true,
      );
      expect(result.notes.map((note) => note.id), ['repairs', 'plan']);
      expect(result.about, 'repairs');
    });

    test('words that only say what to do reach no other note', () async {
      final store = await notesWith([
        noteJson('open', 'Retro\nOne owner per bug'),
        noteJson('tasks', 'Tasks\nMake a list of tasks'),
      ]);
      for (final question in [
        'make tasks from this',
        'turn this into a checklist',
        'translate this into Hindi',
      ]) {
        final result = retrieve(
          store: store,
          question: question,
          budget: budget,
          onScreen: 'open',
          everything: true,
        );
        expect(result.notes.map((note) => note.id), ['open'], reason: question);
      }
    });
  });

  group('a change, with nothing tagged', () {
    Future<NotesStore> library() => notesWith([
      noteJson('grocery', 'Grocery list\nMilk\nEggs'),
      noteJson('repairs', 'Home repairs\nGeyser leaks'),
      noteJson('home', 'Home\nKeys under the mat'),
      noteJson('ideas', 'Ideas\nA widget for tasks'),
      noteJson(
        'log1',
        'Daily log\nRan 5 km',
        updated: testNow.subtract(const Duration(days: 2)),
      ),
      noteJson('log2', 'Daily log\nRead a book'),
    ]);

    Retrieval change(NotesStore store, String question, {String? open}) =>
        retrieve(
          store: store,
          question: question,
          budget: budget,
          onScreen: open,
          change: true,
          everything: true,
        );

    test('goes to the open note when the words name no other', () async {
      final store = await library();
      for (final question in [
        'add oat milk',
        'fix the spelling',
        'turn this into a list',
        'make it shorter',
        "isme 'bread' jod do",
        'add "home repairs" as a heading',
      ]) {
        final result = change(store, question, open: 'grocery');
        expect(result.about, 'grocery', reason: question);
        expect(result.notes.first.id, 'grocery', reason: question);
      }
    });

    test(
      'goes to the note the words name, without sending the open one',
      () async {
        final store = await library();
        final result = change(
          store,
          "add 'call the electrician' to my home repairs note",
          open: 'grocery',
        );
        expect(result.about, 'repairs');
        expect(result.notes.map((note) => note.id), ['repairs']);
      },
    );

    test(
      'of two titles named, the longer one; of the same title, the latest',
      () async {
        final store = await library();
        expect(
          change(store, 'add a plumber to home repairs', open: 'grocery').about,
          'repairs',
        );
        expect(
          change(store, 'add a run to my daily log', open: 'grocery').about,
          'log2',
        );
        expect(
          namedNotes(
            'add milk to the grocery list',
            store.notes,
          ).map((n) => n.id),
          ['grocery'],
        );
      },
    );

    test(
      '"this note" keeps it in the open note whatever else is named',
      () async {
        final store = await library();
        final result = change(
          store,
          'add these ideas to this note',
          open: 'grocery',
        );
        expect(result.about, 'grocery');
      },
    );

    test('a change that points at the open note and names another goes to the '
        'named one, reading the open one too', () async {
      final store = await library();
      final result = change(
        store,
        'add this to the ideas note',
        open: 'grocery',
      );
      expect(result.about, 'ideas');
      expect(result.notes.map((note) => note.id), ['ideas', 'grocery']);
    });

    test('with no note open, one named is changed, and with none named it is '
        'about no note, so a new one is made', () async {
      final store = await library();
      expect(change(store, 'add bread to the grocery list').about, 'grocery');
      expect(change(store, 'write a packing list').about, isNull);
    });

    test('a picked note is changed when it is the only pick', () async {
      final store = await library();
      final result = retrieve(
        store: store,
        question: 'add bread',
        budget: budget,
        onScreen: 'repairs',
        change: true,
        mentioned: ['grocery'],
      );
      expect(result.about, 'grocery');
      expect(result.notes.map((note) => note.id), ['grocery']);
    });

    test('a hidden note is never the one changed', () async {
      final store = await notesWith([
        noteJson('open', 'Grocery list\nMilk'),
        noteJson('secret', 'Secret plans\nLeave in March', hidden: true),
      ]);
      final result = change(store, 'add a line to secret plans', open: 'open');
      expect(result.about, 'open');
      expect(result.notes.map((note) => note.id), ['open']);
    });
  });

  group('a question about a stretch of days', () {
    // testNow is Tuesday 17 Nov 2026, 12:00.
    DateTime ago(int days) => testNow.subtract(Duration(days: days));
    AskedSpan? spanOf(String question) => askedSpan(question, testNow);

    test('reads the notes of those days, by the day each is on and by when it '
        'was written or changed', () async {
      final store = await notesWith([
        noteJson('mon', 'Daily log\nKicked off the move', updated: ago(1)),
        noteJson('tue', 'Daily log\nDemo went well', updated: ago(0)),
        noteJson('old', 'Daily log\nCoorg trip', updated: ago(30)),
        noteJson('given', 'Offsite agenda\nNandi Hills', updated: ago(40)),
        noteJson(
          'secret',
          'Diary\nLeave in March',
          updated: ago(0),
          hidden: true,
        ),
      ]);
      final result = retrieve(
        store: store,
        question: 'What did I do this week?',
        budget: budget,
        span: spanOf('What did I do this week?'),
        dayOf: (note) => note.id == 'given' ? ago(1) : note.updatedAt,
        onScreen: 'old',
        everything: true,
      );
      // The offsite agenda is on Monday's page though it was changed weeks
      // ago, so a note of no note of its own says which day each is on.
      expect(result.notes.map((note) => note.id), ['', 'given', 'mon', 'tue']);
      expect(
        result.notes.first.text,
        contains('Mon 16 Nov 2026\n- “Offsite agenda”'),
      );
      expect(result.notes.first.listed, ['given', 'mon', 'tue']);
      expect(result.matching, 3);
      expect(result.byTitle, 0);
      expect(result.span!.label, 'this week');
      expect(result.about, isNull);
    });

    test('more notes than one answer reads go several to one, each with its '
        'day and title, and every one is still read', () async {
      final store = await notesWith([
        for (var i = 0; i < 30; i++)
          noteJson('n$i', 'Note $i\nLine $i', updated: ago(i % 15)),
      ]);
      final result = retrieve(
        store: store,
        question: 'What did I write this month?',
        budget: budget,
        span: spanOf('What did I write this month?'),
      );
      expect(result.notes.length, lessThanOrEqualTo(budget.notes));
      final read = {
        for (final note in result.notes)
          for (final one in note.parts.isEmpty ? [note] : note.parts)
            if (one.id.isNotEmpty) one.id,
      };
      expect(read, hasLength(30));
      final together = result.notes.firstWhere((note) => note.parts.isNotEmpty);
      expect(together.id, isEmpty);
      expect(together.text, contains('“Note 0”, Tue 17 Nov 2026'));
      expect(result.byTitle, 0);
    });

    test('more than fits: every note by day and title, the fullest whole, and '
        'how many went by title alone', () async {
      final store = await notesWith([
        for (var i = 0; i < 40; i++)
          noteJson(
            'n$i',
            'Note $i\n${'word ' * (i == 7 ? 3000 : 400)}',
            updated: ago(i % 200),
          ),
      ]);
      final result = retrieve(
        store: store,
        question: 'What did I do this year?',
        budget: budget,
        span: spanOf('What did I do this year?'),
      );
      final total = result.notes.fold<int>(0, (sum, n) => sum + n.text.length);
      expect(total, lessThanOrEqualTo(budget.chars));
      expect(result.notes.length, lessThanOrEqualTo(budget.notes));
      final list = result.notes.firstWhere((note) => note.listed.isNotEmpty);
      expect(list.listed, hasLength(40));
      expect(list.text, contains('“Note 7” (read in full)'));
      final read = {
        for (final note in result.notes)
          for (final one in note.parts.isEmpty ? [note] : note.parts)
            if (one.id.isNotEmpty) one.id,
      };
      expect(read, contains('n7'), reason: 'the fullest goes whole');
      expect(result.byTitle, 40 - read.length);
      expect(result.byTitle, greaterThan(0));
    });

    test('a note hidden after it was read in with others takes them all out on '
        'the way', () async {
      final store = await notesWith([
        for (var i = 0; i < 20; i++)
          noteJson('n$i', 'Note $i\nLine', updated: ago(i % 5)),
      ]);
      final result = retrieve(
        store: store,
        question: 'this week?',
        budget: const RetrievalBudget(
          notes: 3,
          chars: 48000,
          charsPerNote: 12000,
        ),
        span: spanOf('this week?'),
      );
      final together = result.notes.firstWhere((note) => note.parts.isNotEmpty);
      expect(readableNotes(store, result.notes), contains(together));
      store.hide(together.parts.first.id);
      expect(readableNotes(store, result.notes), isNot(contains(together)));
    });

    test('pointing at the open note reads it first, then the days', () async {
      final store = await notesWith([
        noteJson('open', 'Running plan\nTempo on Thursday', updated: ago(60)),
        noteJson('mon', 'Daily log\nRan 10 km', updated: ago(1)),
      ]);
      final result = retrieve(
        store: store,
        question: 'did I follow this since Monday?',
        budget: budget,
        span: spanOf('did I follow this since Monday?'),
        onScreen: 'open',
      );
      expect(result.notes.map((note) => note.id), ['open', '', 'mon']);
      expect(
        result.notes[1].text,
        startsWith('This is the only note from since 16 Nov, made in it.'),
      );
      expect(result.about, 'open');
    });

    test(
      'the words that name the days are not looked for in the notes',
      () async {
        final store = await notesWith([
          noteJson('open', 'Car service\n10 Dec: brake pads', updated: ago(60)),
          noteJson(
            'day',
            'Daily log\nDentist',
            updated: DateTime(2026, 11, 3, 18),
          ),
        ]);
        final result = retrieve(
          store: store,
          question: 'What did I do on 3 Nov?',
          budget: budget,
          span: spanOf('What did I do on 3 Nov?'),
          onScreen: 'open',
        );
        expect(result.notes.map((note) => note.id), ['', 'day']);
      },
    );

    test('a stretch read whole says these are all its notes, how many were '
        'made in it, and how to answer what was written then; they go '
        'strictly by day, a long one not set apart', () async {
      final store = await notesWith([
        for (var i = 0; i < 15; i++)
          noteJson(
            'log$i',
            'Daily log\nDay $i, the usual walk',
            updated: ago(14 - i),
          ),
        noteJson(
          'long',
          'Offsite agenda\n${'Roadmap and hackathon. ' * 200}',
          updated: ago(10),
        ),
        {
          ...noteJson('older', 'Hiring plan\nTwo designers', updated: ago(3)),
          'createdAt': ago(90).millisecondsSinceEpoch,
        },
      ]);
      final result = retrieve(
        store: store,
        question: 'What did I write this month?',
        budget: const RetrievalBudget(
          notes: 4,
          chars: 48000,
          charsPerNote: 12000,
        ),
        span: spanOf('What did I write this month?'),
      );
      final period = result.notes.first;
      expect(period.id, isEmpty);
      expect(
        period.text,
        startsWith(
          'These are all 17 notes from this month: 16 made in it and 1 older '
          'one changed or dated in it. Each is among the notes in full, in '
          'the order of their days. Asked what the person wrote, did or what '
          'happened then, start with the one-off events in the daily notes',
        ),
      );
      final parts = [
        for (final note in result.notes.skip(1))
          for (final one in note.parts.isEmpty ? [note] : note.parts) one.id,
      ];
      expect(parts, hasLength(17));
      expect(
        parts.indexOf('long'),
        allOf(
          greaterThan(parts.indexOf('log3')),
          lessThan(parts.indexOf('log5')),
        ),
        reason: 'by day, not set apart for being long',
      );
      expect(
        result.notes.any((note) => note.parts.any((part) => part.id == 'long')),
        isTrue,
        reason: 'among the others of its days, not on its own for being long',
      );
      expect(result.byTitle, 0);
    });

    test('an open note of the stretch cut to its share means no claim that '
        'all are in full', () async {
      final store = await notesWith([
        noteJson(
          'open',
          'Today\n${'Long day of notes. ' * 1000}',
          updated: ago(0),
        ),
        noteJson('mon', 'Daily log\nRan 10 km', updated: ago(1)),
      ]);
      final result = retrieve(
        store: store,
        question: 'did I follow this since Monday?',
        budget: const RetrievalBudget(
          notes: 4,
          chars: 48000,
          charsPerNote: 12000,
        ),
        span: spanOf('did I follow this since Monday?'),
        onScreen: 'open',
      );
      final open = result.notes.firstWhere((note) => note.id == 'open');
      expect(open.text.length, lessThan(store.byId('open')!.body.length));
      expect(
        result.notes.map((note) => note.text).join(),
        isNot(contains('in full')),
      );
    });

    test(
      'a stretch not read whole says nothing of being all its notes',
      () async {
        final store = await notesWith([
          for (var i = 0; i < 14; i++)
            noteJson('n$i', 'Note $i\n${'words ' * 1000}', updated: ago(i)),
        ]);
        final result = retrieve(
          store: store,
          question: 'What did I write this month?',
          budget: const RetrievalBudget(
            notes: 4,
            chars: 20000,
            charsPerNote: 12000,
          ),
          span: spanOf('What did I write this month?'),
        );
        expect(
          result.notes.map((note) => note.text).join(),
          isNot(contains('These are all')),
        );
      },
    );
  });

  test('a change names another note only when it means that note, not when '
      'a word of what it asks for is that note\'s title', () async {
    final store = await notesWith([
      noteJson('open', 'Goa trip\nflights\nhotel'),
      noteJson('tasks', 'Tasks\nRenew passport'),
      noteJson('shopping', 'Shopping list\nOat milk'),
      noteJson('reminders', 'Reminders\nDentist'),
      noteJson('links', 'Links\nexample.com'),
    ]);
    for (final question in [
      'add a task to call Priya on Friday',
      'add a shopping list for the trip',
      'add a reminder to pay rent',
      'put the links at the end',
      'add my ideas about pricing',
      'make a plan for the week',
      'add the books Arjun suggested',
      'write up the meeting notes',
      'add work items for Monday',
    ]) {
      final result = retrieve(
        store: store,
        question: question,
        budget: budget,
        onScreen: 'open',
        change: true,
        everything: true,
      );
      expect(result.about, 'open', reason: question);
    }
    for (final (question, named) in [
      ('add oat milk to the shopping list', 'shopping'),
      ("add 'Renew licence' to my Tasks note", 'tasks'),
      ('put this in Links', 'links'),
      ('update the reminders list', 'reminders'),
      ('shopping list mein eggs jod do', 'shopping'),
    ]) {
      final result = retrieve(
        store: store,
        question: question,
        budget: budget,
        onScreen: 'open',
        change: true,
        everything: true,
      );
      expect(result.about, named, reason: question);
    }
  });

  test('"to" before a verb that is also a note\'s title names no note: '
      'the change stays in the open note', () async {
    final store = await notesWith([
      noteJson('open', 'Goa trip\nflights\nhotel'),
      noteJson('plan', 'Plan\nQ1'),
      noteJson('books', 'Books\nDune'),
      noteJson('work', 'Work\nDeck'),
      noteJson('travel', 'Travel\nVisa'),
      noteJson('call', 'Call\nArjun'),
      noteJson('gym', 'Gym\nLeg day'),
      noteJson('read', 'Read\nDune'),
    ]);
    for (final question in [
      'add a task to plan the offsite',
      'add a task to book the hotel',
      'add a task to work on the deck',
      'add a reminder to travel light',
      'add a task to call Priya on Friday',
      'add a note to go to the gym',
      'add a step to read the contract',
      'add buying milk on the way home',
    ]) {
      final result = retrieve(
        store: store,
        question: question,
        budget: budget,
        onScreen: 'open',
        change: true,
        everything: true,
      );
      expect(result.about, 'open', reason: question);
    }
    for (final (question, named) in [
      ('add the offsite to Plan', 'plan'),
      ('put Dune in Books, and tick it off', 'books'),
      ('add leg day to my gym note', 'gym'),
      ('add squats to the gym list', 'gym'),
    ]) {
      final result = retrieve(
        store: store,
        question: question,
        budget: budget,
        onScreen: 'open',
        change: true,
        everything: true,
      );
      expect(result.about, named, reason: question);
    }
  });
}
