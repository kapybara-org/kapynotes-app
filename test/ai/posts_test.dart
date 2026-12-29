import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/posts.dart';
import 'package:kapy_notes/data/note_attachment.dart' show VoiceTakeKind;

/// Posts from a day (KAP-1079): the check that marks a sentence "Not in
/// your note", the "Another post" line, the one re-ask, and the addresses
/// Share opens.

const _good =
    'Finally shipped the new onboarding today. It took three weeks. The team '
    'stayed late on Monday to fix the last bugs and I was really proud of '
    'them.\nWent for a run after work, first one in a while. Felt good.';

const _client =
    'Spent the morning with Mehta Textiles, our biggest client, walking them '
    'through the new dashboard. Rakesh Mehta loved the export feature and '
    'asked for a Hindi version.\nThey signed the renewal for another year.\n'
    'Afternoon was planning the Pune launch with Ananya.';

const _hinglish =
    'Aaj ka din accha tha. Subah gym gaya, phir office mein client '
    'presentation thi, sab ko pasand aayi.\nShaam ko Mom ke saath chai pi, '
    'bahut time baad.\nThoda thak gaya hoon but khush hoon.';

const _hindi =
    'आज का दिन अच्छा था। सुबह जिम गया, फिर ऑफिस में क्लाइंट प्रेज़ेंटेशन थी, सबको '
    'पसंद आई। शाम को माँ के साथ चाय पी।';

List<String> _flagged(String post, String note) => [
  for (final sentence in notInNote(post, note))
    post.substring(sentence.start, sentence.end),
];

void main() {
  group('Not in your note', () {
    test('a post made of what was said passes, joined and reordered', () {
      expect(
        _flagged(
          'It took three weeks, but we finally shipped the new onboarding '
          'today.\n\nThe team stayed late on Monday to fix the last bugs, and '
          'I was really proud of them.',
          _good,
        ),
        isEmpty,
      );
    });

    test('a lesson the person never said is flagged', () {
      expect(
        _flagged(
          'Finally shipped the new onboarding today. Good days are the ones '
          'where the work you shipped actually gets used.',
          _good,
        ),
        [
          'Good days are the ones where the work you shipped actually gets used.',
        ],
      );
    });

    test('the words in place of a name, and the thanks, are no addition', () {
      expect(
        _flagged(
          'They signed the renewal for another year. A client loved the '
          'export feature.\n\nThank you, Rakesh Mehta.',
          _client,
        ),
        isEmpty,
      );
      expect(
        _flagged('Thank you, Rakesh Mehta — good to have your trust.', _client),
        hasLength(1),
      );
    });

    test('one new word alone is not enough to flag', () {
      expect(
        _flagged('Thank you, Rakesh Mehta, for the support.', _client),
        isEmpty,
      );
    });

    test('hashtags are no sentence, and a light stem traces words', () {
      expect(
        _flagged(
          'Shipping the new onboarding took three weeks.\n\n#onboarding #team',
          _good,
        ),
        isEmpty,
      );
    });

    test('Hinglish, in Latin script', () {
      expect(
        _flagged(
          'Shaam ko Mom ke saath chai pi, bahut time baad. Thoda thak gaya '
          'hoon but khush hoon.',
          _hinglish,
        ),
        isEmpty,
      );
      expect(
        _flagged(
          'Shaam ko Mom ke saath chai pi. Zindagi ki sabse yaadgaar shaam thi.',
          _hinglish,
        ),
        ['Zindagi ki sabse yaadgaar shaam thi.'],
      );
    });

    test('Devanagari, split into words by Unicode', () {
      expect(postWords('शाम को माँ के साथ चाय पी।'), [
        'शाम',
        'को',
        'माँ',
        'के',
        'साथ',
        'चाय',
        'पी',
      ]);
      expect(_flagged('शाम को माँ के साथ चाय पी।', _hindi), isEmpty);
      expect(
        _flagged(
          'शाम को माँ के साथ चाय पी। यह मेरी ज़िंदगी का सबसे यादगार पल था।',
          _hindi,
        ),
        ['यह मेरी ज़िंदगी का सबसे यादगार पल था।'],
      );
    });

    test('sentences keep where they stand in the post', () {
      const post = 'One two.\nThree four five. Six — seven';
      expect(
        [for (final s in postSentences(post)) post.substring(s.start, s.end)],
        ['One two.', 'Three four five.', 'Six', 'seven'],
      );
    });
  });

  group('the one re-ask', () {
    const post =
        'Finally shipped the new onboarding today. Good days are the ones '
        'where the work you shipped actually gets used.';

    test('asks for each flagged sentence, a line each', () {
      final flagged = notInNote(post, _good);
      final question = reaskQuestion('My day', [
        for (final s in flagged) post.substring(s.start, s.end),
      ]);
      expect(question, contains('"My day"'));
      expect(
        question.split('\n').last,
        'Good days are the ones where the work you shipped actually gets used.',
      );
    });

    test('a rewrite the note holds takes the sentence\'s place', () {
      final flagged = notInNote(post, _good);
      expect(
        withRewrites(post, flagged, 'It took three weeks.', _good),
        'Finally shipped the new onboarding today. It took three weeks.',
      );
    });

    test('a rewrite that still adds is left out, and the sentence stays', () {
      final flagged = notInNote(post, _good);
      expect(
        withRewrites(
          post,
          flagged,
          'Shipping matters more than anything.',
          _good,
        ),
        post,
      );
      expect(withRewrites(post, flagged, 'one\ntwo', _good), post);
      expect(withRewrites(post, flagged, ':::page Hi', _good), post);
    });

    test('a list\'s mark comes off a rewrite, and a number it opens with '
        'stays', () {
      final flagged = notInNote(post, _good);
      for (final mark in ['- ', '* ', '• ', '1. ', '1) ']) {
        expect(
          withRewrites(post, flagged, '${mark}It took three weeks.', _good),
          'Finally shipped the new onboarding today. It took three weeks.',
        );
      }
      const note = '3 weeks of work, and today I shipped the release.';
      const grind =
          'After endless grinding nights, I finally shipped the release.';
      final added = notInNote(grind, note);
      expect(added, hasLength(1));
      expect(
        withRewrites(
          grind,
          added,
          '3 weeks of work, then I shipped the release.',
          note,
        ),
        '3 weeks of work, then I shipped the release.',
      );
    });
  });

  group('Another post', () {
    String answer(String after) =>
        'Here it is.\n\n:::page Post for LinkedIn {#k7f2 post=linkedin}\n'
        'It took three weeks.\n:::\n$after';

    test('the line after the page is read, untrusted, on one line', () {
      expect(
        anotherPostIn(answer('Another post: the run after work')),
        'the run after work',
      );
      expect(
        anotherPostIn(answer('Another post: **the run** after work.')),
        'the run after work',
      );
      expect(
        anotherPostIn(answer('Another post: "the run after work"')),
        'the run after work',
      );
      expect(
        anotherPostIn(answer('Another post: the run\u202e after work')),
        'the run after work',
      );
    });

    test('nothing else counts: before the page, or not the last line', () {
      expect(anotherPostIn(answer('')), isNull);
      expect(anotherPostIn(answer('Something else entirely')), isNull);
      expect(
        anotherPostIn(answer('Another post: the run\nAnd one more line')),
        isNull,
      );
      expect(anotherPostIn('Another post: the run'), isNull);
      expect(anotherPostIn(answer('Another post:   ')), isNull);
    });

    test('a long label ends in "…", never reworded', () {
      final long = List.filled(20, 'walked').join(' ');
      final label = anotherPostIn(answer('Another post: $long'))!;
      expect(label.runes.length, lessThanOrEqualTo(anotherLabelMost));
      expect(label, endsWith('…'));
      expect(long.startsWith(label.substring(0, label.length - 1)), isTrue);
    });

    test('it shows only when every word of it traces to the note', () {
      expect(tracesTo('the run after work', _good), isTrue);
      expect(tracesTo('Went for a run after work', _good), isTrue);
      expect(tracesTo('the marathon after work', _good), isFalse);
      expect(tracesTo('the', _good), isFalse);
      expect(tracesTo('Shaam ko Mom ke saath chai', _hinglish), isTrue);
      expect(tracesTo('माँ के साथ चाय', _hindi), isTrue);
      expect(tracesTo('माँ के साथ कॉफ़ी', _hindi), isFalse);
      expect(tracesTo('Went for a run after wo…', _good), isTrue);
    });

    test('the chat shows a post without the line', () {
      expect(
        withoutAnotherPost(answer('Another post: the run after work')),
        answer('').trimRight(),
      );
    });
  });

  group('asked in words', () {
    test('"make a post from my day" is Make a post', () {
      expect(askedForPost('make a post from my day'), isNotNull);
      expect(askedForPost('Make a post from my day')!.network, isNull);
      expect(
        askedForPost('Turn my day into a LinkedIn post')!.network,
        PostNetwork.linkedin,
      );
      expect(
        askedForPost('write an instagram caption from today')!.network,
        PostNetwork.instagram,
      );
      expect(askedForPost('What did I post about last week?'), isNull);
      expect(askedForPost('Plan my day'), isNull);
    });

    test('a post asked for from any note, in any words, with its network', () {
      for (final (question, network) in [
        ('Turn this into a LinkedIn post', PostNetwork.linkedin),
        ('write a tweet about the Lisbon trip', PostNetwork.x),
        ('what could I post about this week?', null),
        ('is par LinkedIn post banao', PostNetwork.linkedin),
        ('Make a post from this note.', null),
        (
          'Can you write a post for Threads about the launch?',
          PostNetwork.threads,
        ),
        ('Make an Instagram caption from the trip', PostNetwork.instagram),
        ('Draft two posts about the offsite', null),
        ('What should we post on LinkedIn?', PostNetwork.linkedin),
        ('Write a post on X about the release', PostNetwork.x),
        ('what to post on Threads', PostNetwork.threads),
        ('What should I post for LinkedIn?', PostNetwork.linkedin),
        ('Is this worth posting on LinkedIn?', PostNetwork.linkedin),
        ('Should I post this on X?', PostNetwork.x),
        ('LinkedIn pe kya post karu?', PostNetwork.linkedin),
      ]) {
        expect(askedForPost(question), isNotNull, reason: question);
        expect(askedForPost(question)!.network, network, reason: question);
      }
    });

    test('a post office, posting a letter, a parcel, a job, a comment, bail '
        'or a guard, a question about a post, or one that could mean either, '
        'asks for none: it is answered', () {
      for (final question in [
        'Post the letter to Ravi',
        'Add the post office to my errands',
        'Where is the nearest post office?',
        'Remind me to post the parcel tomorrow',
        'What did the LinkedIn post say?',
        'Did my tweet about the launch do well?',
        'Find my notes about Instagram',
        'Make tasks from this',
        'Write the follow-up to Ravi',
        'Summarise my email threads',
        "What's the cheapest way to post a letter to Delhi?",
        'What time should I post the parcel by?',
        'What should I post to Ravi?',
        'Should I post the job on LinkedIn?',
        'What should I post as a comment on the design doc?',
        'What do I need to post bail?',
        'Where should we post a guard tonight?',
        'letter kaise post karu',
        'parcel kab post karna hai?',
        'What should I post today?',
      ]) {
        expect(askedForPost(question), isNull, reason: question);
      }
    });

    test('a note is titled by its name', () {
      expect(postNoteTitle('Lisbon trip'), 'Post from Lisbon trip');
      expect(postNoteQuestion, 'Make a post from this note.');
      expect(
        postStoryQuestion('the tram ride', day: false),
        'Make a post from this note about “the tram ride”.',
      );
    });
  });

  group('the networks', () {
    test('each has its contract name, its title and its version label', () {
      expect(
        [for (final n in PostNetwork.values) n.wire],
        ['linkedin', 'x', 'instagram', 'threads'],
      );
      expect(PostNetwork.instagram.title, 'Instagram caption');
      expect(PostNetwork.ofTitle('post for x'), PostNetwork.x);
      expect(PostNetwork.parse('threads'), PostNetwork.threads);
      expect(PostNetwork.parse('facebook'), isNull);
    });

    test('the rules name the network, as the server says it', () {
      expect(
        postRulesFor(PostNetwork.instagram),
        endsWith(
          'The post asked for is for Instagram, even when the question '
          'doesn\'t name a network: follow the Instagram rule above and title '
          'its page "Instagram caption".',
        ),
      );
      expect(postRulesFor(PostNetwork.x), startsWith(postRules));
    });

    test('a draft is titled by its day', () {
      expect(postDraftTitle(DateTime(2027, 1, 8)), 'Post from Fri 8 Jan');
    });
  });

  group('Share', () {
    test('X and Threads open with the text in, a line break as %0A', () {
      const text = 'Shipped it.\nThree weeks & a bit: 100% done?';
      final x = postIntentUri(PostNetwork.x, text)!;
      expect(
        x.toString(),
        'https://x.com/intent/post?text=${Uri.encodeQueryComponent(text)}',
      );
      expect(x.toString(), contains('%0A'));
      expect(x.queryParameters['text'], text);
      final threads = postIntentUri(PostNetwork.threads, text)!;
      expect(threads.host, 'www.threads.com');
      expect(threads.path, '/intent/post');
      expect(threads.queryParameters['text'], text);
    });

    test('LinkedIn and Instagram have no address that writes a post', () {
      expect(postIntentUri(PostNetwork.linkedin, 'Hi'), isNull);
      expect(postIntentUri(PostNetwork.instagram, 'Hi'), isNull);
    });

    test('the main button opens the composer with the post in, or where '
        'it is pasted; Instagram has none, so Copy is its main', () {
      expect(
        postOpenUri(PostNetwork.linkedin, 'Hi').toString(),
        'https://www.linkedin.com/feed/',
      );
      expect(postOpenUri(PostNetwork.instagram, 'Hi'), isNull);
      expect(postOpenUri(PostNetwork.x, 'a' * 280)!.path, '/intent/post');
      expect(postIntentUri(PostNetwork.x, 'a' * 281), isNull);
      expect(
        postOpenUri(PostNetwork.x, 'a' * 281).toString(),
        'https://x.com/compose/post',
      );
      expect(postOpenUri(PostNetwork.threads, 'a' * 500)!.path, '/intent/post');
      expect(
        postOpenUri(PostNetwork.threads, 'a' * 501).toString(),
        'https://www.threads.com/',
      );
    });

    test('the line under the buttons says Open also copies, and that '
        'nothing is posted for you', () {
      expect(
        postOpenLine(PostNetwork.linkedin),
        'Open LinkedIn also copies the post, so you only paste it there. '
        'Kapy\u00A0Notes never posts for you.',
      );
      expect(
        postOpenLine(PostNetwork.x),
        'Open X also copies the post, in case X asks you to sign in first. '
        'Kapy\u00A0Notes never posts for you.',
      );
      expect(postOpenLine(PostNetwork.threads), startsWith('Open Threads '));
      expect(postOpenLine(PostNetwork.instagram), isNull);
    });
  });

  group("a recording's posts", () {
    test('each network is kept as its own kind of take, and back', () {
      for (final network in PostNetwork.values) {
        expect(takeNetwork(takeKindFor(network)), network);
      }
      expect(takeNetwork(VoiceTakeKind.custom), isNull);
    });
  });
}
