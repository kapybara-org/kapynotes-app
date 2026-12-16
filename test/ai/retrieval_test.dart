import 'package:flutter_test/flutter_test.dart';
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

  test(
    'the chip note is read on its own, whatever the question says',
    () async {
      final store = await notesWith([
        noteJson('lisbon', 'Lisbon'),
        noteJson('archived', 'Lisbon archive', archived: true),
        noteJson('chip', 'Groceries'),
      ]);
      for (final question in ['Lisbon', 'what do you think about these']) {
        final result = retrieve(
          store: store,
          question: question,
          budget: budget,
          noteId: 'chip',
        );
        expect(result.notes.map((note) => note.id), ['chip'], reason: question);
        expect(result.matching, 0, reason: 'nothing was searched');
      }
    },
  );

  test(
    'never reads a deleted note, nor searches past a deleted chip',
    () async {
      final store = await notesWith([
        noteJson('open', 'Lisbon'),
        noteJson('deleted', 'Lisbon bin', trashed: true),
        noteJson('both', 'Lisbon old', archived: true, trashed: true),
      ]);
      final search = retrieve(store: store, question: 'Lisbon', budget: budget);
      expect(search.notes.map((note) => note.id), ['open']);
      final chip = retrieve(
        store: store,
        question: 'Lisbon',
        budget: budget,
        noteId: 'deleted',
      );
      expect(chip.notes, isEmpty);
    },
  );

  test('a hidden chip note is never read', () async {
    final store = await notesWith([noteJson('chip', 'Lisbon', hidden: true)]);
    final result = retrieve(
      store: store,
      question: 'Lisbon',
      budget: budget,
      noteId: 'chip',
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

    test('read with This note first, in full when they fit, whatever the '
        'question says', () async {
      final store = await notesWith([
        noteJson('trip', 'Trip budget\nFlights 420'),
        noteJson('est', 'Estimates\nKitchen 1200'),
        noteJson('menu', 'Dinner menu\nPasta'),
      ]);
      final result = retrieve(
        store: store,
        question: 'Compare these',
        budget: small,
        noteId: 'trip',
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

    test('the note on screen is not read only for being on screen: its chip '
        'was taken off to ask across all notes', () async {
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
}
