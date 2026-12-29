import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/post_text.dart';

/// The app's copy of the server's post checks (KAP-1079), with the server's
/// own cases (kapynotes server/src/post-text.test.ts): what one says, the
/// other must.

List<String> _claims(String post, String source) => [
  for (final found in claimsNotInNote(post, source))
    for (final claim in found.claims) '${claim.kind.name}:${claim.word}',
];

void main() {
  group('withoutDashes', () {
    test('a dash used as a pause becomes a comma, in any language', () {
      expect(
        withoutDashes('We shipped it — finally.'),
        'We shipped it, finally.',
      );
      expect(
        withoutDashes('We shipped it—finally.'),
        'We shipped it, finally.',
      );
      expect(
        withoutDashes('We shipped it – finally.'),
        'We shipped it, finally.',
      );
      expect(
        withoutDashes('Three weeks -- that is how long.'),
        'Three weeks, that is how long.',
      );
      expect(
        withoutDashes('Three weeks - that is how long.'),
        'Three weeks, that is how long.',
      );
      expect(
        withoutDashes('Thank you, Rakesh Mehta — good to have your trust.'),
        'Thank you, Rakesh Mehta, good to have your trust.',
      );
      expect(
        withoutDashes('थकान थी — पर मन खुश था।'),
        'थकान थी, पर मन खुश था।',
      );
      expect(
        withoutDashes('Client ne pause kiya — budget cut.'),
        'Client ne pause kiya, budget cut.',
      );
    });

    test('a range between numbers becomes a hyphen, and a list mark stays a '
        'list mark', () {
      expect(
        withoutDashes('Users aged 25–35, pages 3 — 5.'),
        'Users aged 25-35, pages 3-5.',
      );
      expect(
        withoutDashes('Two things:\n— sources\n– owners'),
        'Two things:\n- sources\n- owners',
      );
    });

    test('a hyphen inside a word, a list mark and a minus sign in front of a '
        'number stay', () {
      expect(
        withoutDashes('A well-paid job.\n- first\n- second'),
        'A well-paid job.\n- first\n- second',
      );
      expect(withoutDashes('It went to -3 degrees.'), 'It went to -3 degrees.');
    });

    test('after punctuation, at the end of a line or before closing '
        'punctuation, the dash just goes', () {
      expect(withoutDashes('It worked. — Mostly.'), 'It worked. Mostly.');
      expect(
        withoutDashes('Nobody caught it —\nnot me.'),
        'Nobody caught it\nnot me.',
      );
      expect(withoutDashes('"Is this working —"'), '"Is this working"');
      expect(withoutDashes('It was done —'), 'It was done');
    });

    test('text without a dash is left exactly as it was', () {
      const post = 'hit \$5k mrr today.\n\n19 months after launch.';
      expect(withoutDashes(post), post);
    });
  });

  group('DashFilter', () {
    const whole =
        'We shipped it — finally.\nUsers aged 25–35 — all salaried.\n— a '
        'list mark\nA well-paid job -- done —\nend';

    test('pieces split anywhere come out as withoutDashes of the whole', () {
      for (var size = 1; size <= 7; size++) {
        final filter = DashFilter();
        final shown = StringBuffer();
        for (var at = 0; at < whole.length; at += size) {
          final end = at + size > whole.length ? whole.length : at + size;
          shown.write(filter.push(whole.substring(at, end)));
        }
        shown.write(filter.end());
        expect(shown.toString(), withoutDashes(whole), reason: 'size $size');
      }
    });

    test('holds only what the next piece could change', () {
      final filter = DashFilter();
      expect(filter.push('Shipped it '), 'Shipped it');
      expect(filter.push('—'), '');
      expect(filter.push(' finally.'), ', finally.');
      expect(filter.end(), '');
    });

    test('an answer streamed through it reads as withoutDashes of the whole, '
        'and an error still comes through', () async {
      final pieces = [
        for (var at = 0; at < whole.length; at += 3)
          whole.substring(at, at + 3 > whole.length ? whole.length : at + 3),
      ];
      expect(
        (await streamWithoutDashes(
          Stream.fromIterable(pieces),
        ).toList()).join(),
        withoutDashes(whole),
      );
      Stream<String> cut() async* {
        yield 'Half —';
        throw StateError('cut');
      }

      final failing = streamWithoutDashes(cut());
      await expectLater(
        failing,
        emitsInOrder(['Half', emitsError(isStateError)]),
      );
    });
  });

  group('claimsNotInNote', () {
    const note =
        'Usability test for the app, 5 users, all salaried 25-35.\n4 out of 5 '
        'could not find the Save button. The PM was defensive, then agreed to '
        'move it. Will test auto-save next sprint.';

    test('a new first line, a new order and new joining words claim '
        'nothing', () {
      const post =
          '4 out of 5 users could not find the Save button.\n\nWe ran a '
          'usability test with five salaried users, 25 to 35. The PM was '
          'defensive at first. After the recordings he agreed to move it.\n\n'
          'Auto-save is next sprint.';
      expect(claimsNotInNote(post, note), isEmpty);
    });

    test('a number, a name, a feeling, a result, a lesson or a time the note '
        'lacks is flagged, by its sentence', () {
      const cases = [
        ('7 of 10 users could not find it.', 'number:7'),
        ('Karthik was defensive.', 'name:Karthik'),
        ('The team at FinNest agreed.', 'name:FinNest'),
        ('I was so proud of the team.', 'feeling:proud'),
        ('We signed the renewal the same day.', 'result:signed'),
        ('The lesson: watch real users.', 'lesson:lesson'),
        ('On Monday the PM agreed.', 'time:Monday'),
      ];
      for (final (post, claim) in cases) {
        expect(_claims(post, note), contains(claim), reason: post);
      }
    });

    test('gives where each flagged sentence starts and ends, for the draft '
        'to mark', () {
      const post = 'The PM agreed.\n\nI was thrilled.';
      final found = claimsNotInNote(post, note).single;
      expect(post.substring(found.start, found.end), 'I was thrilled.');
    });

    test('a word for the same feeling, a form of the same result or a number '
        'written another way passes', () {
      const source =
          'Felt good after the run. Lost two clients, then a publisher paid '
          'R\$2.800 for 40 pages. Dad learnt voice notes.';
      expect(claimsNotInNote('I was happy after the run.', source), isEmpty);
      expect(
        claimsNotInNote(
          'I lose two clients, but a publisher pays R\$2,800 for forty pages.',
          source,
        ),
        isEmpty,
      );
      expect(claimsNotInNote('Dad learned voice notes.', source), isEmpty);
    });

    test('reads Devanagari, Hindi mixed with English, and the time of day', () {
      const hindi =
          'आज GST की आख़िरी तारीख़ थी। हमने 42 रिटर्न फ़ाइल किए। थकान थी, पर मन '
          'खुश था।';
      expect(
        claimsNotInNote('42 रिटर्न फ़ाइल किए। थकान थी, पर मन खुश था।', hindi),
        isEmpty,
      );
      expect(_claims('शाम को 45 रिटर्न फ़ाइल किए।', hindi), [
        'number:45',
        'time:शाम',
      ]);
      expect(
        _claims(
          'Team ke saath chai pe baithe, sab khush the.',
          'Team ke saath chai pe baithe, sab chup the.',
        ),
        ['feeling:khush'],
      );
    });

    test('a hashtag is not a claim', () {
      expect(
        claimsNotInNote(
          'Kept the handwriting.\n\n#branding #Bakery',
          'kept the handwriting for the logo',
        ),
        isEmpty,
      );
    });
  });

  group('numbersIn and sentenceRanges', () {
    test('numbers in every way a note writes them', () {
      expect(numbersIn('€6,000 and R\$1.500, 18k, 3x, 25-35, ३ लाख, eleven'), [
        6000,
        1500,
        18000,
        3,
        25,
        35,
        3,
        100000,
        11,
      ]);
    });

    test('sentences end at . ! ? । and at a line break', () {
      const post = 'One. Two!\nतीन। "Four?" five';
      expect(
        [for (final r in sentenceRanges(post)) post.substring(r.start, r.end)],
        ['One.', 'Two!', 'तीन।', '"Four?"', 'five'],
      );
    });
  });
}
