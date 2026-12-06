import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/data/tombstone.dart';
import 'package:kapy_notes/recaps/recap_maker.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/recaps/recap_record.dart';

import 'recap_fixtures.dart';
import 'recap_maker_fixtures.dart';

void main() {
  late MakerWorld w;

  setUp(() => w = MakerWorld());
  tearDown(() => w.maker.dispose());

  String answer(RecapPeriod period) => recapAnswer(w.maker.chatOf(period)!)!;

  group('making', () {
    test('a month costs what it quoted, 2, and is kept as a recap', () async {
      final ai = ScriptedEngine([monthDigest, monthAnswer]);
      await w.start(engine: ai);
      final quote = w.maker.quote(w.month);
      expect(quote.credits, 2);
      expect(quote.digest.counts.notes, 10);

      expect(await w.maker.make(quote), isTrue);

      expect(ai.paid, quote.credits);
      expect(w.maker.hasRecap(w.month), isTrue);
      expect(w.maker.runOf(w.month), isNull);
      expect(w.maker.recordOf(w.month)!.numbers.counts.notes, 10);
    });

    test('a year costs what it quoted, a digest and the recap', () async {
      final ai = ScriptedEngine(['A digest.', 'TITLE: Your year']);
      await w.start(
        engine: ai,
        more: (world) {
          for (var day = 1; day <= 25; day++) {
            world.note(
              'y$day',
              '2026-03-${day.toString().padLeft(2, '0')}T09:00:00Z',
            );
          }
        },
      );
      final year = periodOf(DateTime(2026, 11, 16), RecapKind.year);
      final quote = w.maker.quote(year);
      expect(quote.tooLittle, isFalse);
      expect(quote.credits, 3);
      await w.maker.make(quote);
      expect(ai.paid, 3);
      expect(w.maker.hasRecap(year), isTrue);
    });

    test('spends nothing when it would now cost more than it quoted', () async {
      final ai = ScriptedEngine();
      await w.start(
        engine: ai,
        more: (world) {
          world.notes.clear();
          for (final day in [2, 3, 4, 5, 6, 9, 10, 11, 12, 13]) {
            final date = DateTime.utc(2026, 11, day, 9);
            world.note('m$day', date.toIso8601String());
          }
          world.note('late', '2026-11-25T09:00:00Z', hidden: true);
        },
      );
      final month = periodOf(DateTime(2026, 11, 16), RecapKind.month);
      final quoted = w.maker.quote(month);
      expect(quoted.credits, 3);
      var heard = 0;
      w.maker.addListener(() => heard++);
      w.world.store.unhide('late');
      expect(w.maker.quote(month).credits, 4);

      expect(await w.maker.make(quoted), isFalse);

      expect(ai.asked, isEmpty);
      expect(w.maker.runOf(month), isNull);
      expect(heard, greaterThan(0));
    });

    test('spends nothing when the model changed since the quote', () async {
      final ai = ScriptedEngine([monthDigest, monthAnswer]);
      await w.start(engine: ai);
      w.ai.defaultModel = const KapyModel(
        kind: KapyModelKind.codex,
        id: 'gpt',
        label: 'GPT',
      );
      final own = w.maker.quote(w.month);
      expect(own.credits, 0);
      w.ai.defaultModel = KapyModel.cloud;
      expect(await w.maker.make(own), isFalse);
      expect(ai.asked, isEmpty);
    });

    test('shows its progress while it keeps going without a drawer', () async {
      final ai = GatedEngine();
      await w.start(engine: ai);
      final made = w.make(w.month);
      await pumpEventQueue();
      expect(w.maker.progressOf(w.month), (made: 0, parts: 2));
      expect(w.maker.making!.period, w.month);

      ai.reply('A digest.');
      await pumpEventQueue();
      expect(w.maker.progressOf(w.month), (made: 1, parts: 2));

      ai.reply('TITLE: Your month');
      expect(await made, isTrue);
      expect(w.maker.progressOf(w.month), isNull);
      expect(w.maker.making, isNull);
      expect(w.maker.hasRecap(w.month), isTrue);
    });

    test('makes one recap at a time', () async {
      final ai = GatedEngine();
      await w.start(
        engine: ai,
        more: (world) {
          for (var day = 1; day <= 10; day++) {
            world.note(
              'o$day',
              '2026-10-${day.toString().padLeft(2, '0')}T09:00:00Z',
            );
          }
        },
      );
      final october = periodOf(DateTime(2026, 10, 16), RecapKind.month);
      final made = w.make(w.month);
      await pumpEventQueue();
      expect(await w.make(october), isFalse);
      ai.reply('A digest.');
      await pumpEventQueue();
      ai.reply('TITLE: Your month');
      await made;
    });

    test('counts the numbers once the calls are back', () async {
      final ai = GatedEngine();
      await w.start(engine: ai);
      final made = w.make(w.month);
      await pumpEventQueue();
      ai.reply(monthDigest);
      await pumpEventQueue();
      w.world.store.hide('c');
      ai.reply(monthAnswer);
      await made;
      expect(w.maker.recordOf(w.month)!.numbers.counts.notes, 9);
    });
  });

  group('stopping and failing', () {
    test(
      'Stop keeps the parts made, so again costs only what is left',
      () async {
        final ai = GatedEngine();
        await w.start(engine: ai);
        final made = w.make(w.month);
        await pumpEventQueue();
        w.maker.stop(w.month);
        expect(w.maker.runOf(w.month)!.stopping, isTrue);
        ai.reply('A digest.');
        await made;

        expect(ai.waiting, isEmpty);
        expect(ai.paid, 1);
        expect(w.maker.runOf(w.month), isNull);
        expect(w.maker.hasRecap(w.month), isFalse);
        expect(w.maker.quote(w.month).credits, 1);

        final again = ScriptedEngine(['TITLE: Your month']);
        w.ai.engine = again;
        await w.make(w.month);
        expect(again.paid, 1);
        expect(w.maker.hasRecap(w.month), isTrue);
      },
    );

    test(
      'an error keeps the parts made, and Try again makes the rest',
      () async {
        final ai = GatedEngine();
        await w.start(engine: ai);
        final made = w.make(w.month);
        await pumpEventQueue();
        ai.reply('A digest.');
        await pumpEventQueue();
        ai.fail(const AnswerFailed('Kapy AI is busy.'));
        await made;

        final run = w.maker.runOf(w.month)!;
        expect(run.end, RecapEnd.failed);
        expect((run.failedPart, run.parts), (2, 2));
        expect(w.maker.quote(w.month).credits, 1);

        final again = ScriptedEngine(['TITLE: Your month']);
        w.ai.engine = again;
        await w.make(w.month);
        expect(ai.paid + again.paid, 2);
        expect(w.maker.runOf(w.month), isNull);
        expect(w.maker.hasRecap(w.month), isTrue);
      },
    );

    test('offline before anything came back used nothing', () async {
      final ai = GatedEngine();
      await w.start(engine: ai);
      final made = w.make(w.month);
      await pumpEventQueue();
      ai.fail(const AnswerOffline());
      await made;
      expect(w.maker.runOf(w.month)!.end, RecapEnd.offline);
      expect(ai.paid, 0);
    });

    test('offline after a part came back is an error that resumes', () async {
      final ai = GatedEngine();
      await w.start(engine: ai);
      final made = w.make(w.month);
      await pumpEventQueue();
      ai.reply('A digest.');
      await pumpEventQueue();
      ai.fail(const AnswerOffline());
      await made;
      expect(w.maker.runOf(w.month)!.end, RecapEnd.failed);
    });

    test('anything else that goes wrong is an error, not a crash', () async {
      final ai = GatedEngine();
      await w.start(engine: ai);
      final made = w.make(w.month);
      await pumpEventQueue();
      ai.fail(StateError('boom'));
      await made;
      expect(w.maker.runOf(w.month)!.end, RecapEnd.failed);
      expect(w.maker.making, isNull);
    });
  });

  group('credits', () {
    test('too few left asks nothing', () async {
      final ai = ScriptedEngine();
      await w.start(engine: ai, left: 1);
      expect(await w.make(w.month), isFalse);
      expect(ai.asked, isEmpty);
      final run = w.maker.runOf(w.month)!;
      expect(run.end, RecapEnd.noCredits);
      expect(run.usage!.remaining, 1);
    });

    test('running out partway keeps the parts and says so', () async {
      final ai = GatedEngine();
      await w.start(engine: ai);
      final made = w.make(w.month);
      await pumpEventQueue();
      ai.reply('A digest.');
      await pumpEventQueue();
      ai.fail(
        AnswerLimitReached(
          CloudUsage(remaining: 0, limit: 50, resetsAt: DateTime.utc(2026, 12)),
        ),
      );
      await made;
      final run = w.maker.runOf(w.month)!;
      expect(run.end, RecapEnd.noCredits);
      expect(run.usage!.limit, 50);
      expect(w.maker.quote(w.month).credits, 1);
    });

    test('Kapy AI Cloud locked asks to sign in or to upgrade', () async {
      final ai = ScriptedEngine();
      await w.start(engine: ai);
      w.ai.held = const KapyCloudLocked(signIn: true, upgrade: true);
      await w.make(w.month);
      expect(w.maker.runOf(w.month)!.end, RecapEnd.signIn);
      w.ai.held = const KapyCloudLocked(signIn: false, upgrade: true);
      await w.make(w.month);
      expect(w.maker.runOf(w.month)!.end, RecapEnd.upgrade);
      expect(ai.asked, isEmpty);
    });

    test('a session that ended partway asks to sign in', () async {
      final ai = ScriptedEngine([const AnswerSignInNeeded()]);
      await w.start(engine: ai);
      await w.make(w.month);
      expect(w.maker.runOf(w.month)!.end, RecapEnd.signIn);
    });

    test('an account of their own costs nothing and needs no usage', () async {
      final ai = ScriptedEngine([monthDigest, monthAnswer]);
      await w.start(engine: ai, left: null, pro: false);
      w.ai.set(
        accounts: [
          const KapyAccountState(
            kind: KapyAccountKind.claudeCode,
            status: KapyAccountStatus.connected,
            models: [
              KapyModel(kind: KapyModelKind.claudeCode, id: 's', label: 'S'),
            ],
          ),
        ],
      );
      expect(w.maker.model.kind, KapyModelKind.claudeCode);
      expect(w.maker.quote(w.month).credits, 0);
      expect(await w.make(w.month), isTrue);
      expect(w.maker.hasRecap(w.month), isTrue);
    });
  });

  group('takes words out', () {
    setUp(() async {
      await w.start(
        engine: ScriptedEngine([monthDigest, monthAnswer]),
        more: (world) =>
            world.note('z', '2026-10-30T09:00:00Z', body: 'Zulu\nOctober'),
      );
      await w.make(w.month);
      expect(answer(w.month), contains('Alpha plan'));
    });

    void expectPruned(String id) {
      expect(answer(w.month), isNot(contains('Alpha plan')));
      expect(w.maker.handled, contains(id));
      expect(w.local.data[RecapMaker.handledKey], contains(id));
    }

    test('when a note is hidden here', () {
      w.world.store.hide('a');
      expectPruned('a');
    });

    test('when a hide arrives by sync', () {
      final at = DateTime.utc(2026, 11, 17, 13);
      final note = w.world.store.allNotes.firstWhere((note) => note.id == 'a');
      w.world.store.applyRemote(
        notes: [note.copyWith(hiddenAt: at, updatedAt: at)],
      );
      expectPruned('a');
    });

    test('when a note is deleted here', () {
      w.world.store.delete('a');
      expectPruned('a');
    });

    test('when notes are deleted together', () {
      w.world.store.deleteAll(['a']);
      expectPruned('a');
    });

    test('a delete held for Undo takes nothing out until it is final', () {
      w.world.store.holdDelete(['a']);
      expect(answer(w.month), contains('Alpha plan'));
      expect(w.maker.handled, isEmpty);
      w.world.store.undoDelete(['a']);
      expect(answer(w.month), contains('Alpha plan'));
      w.world.store.holdDelete(['a']);
      w.world.store.deleteAll(['a']);
      expectPruned('a');
    });

    test('a note in Recently deleted is left out where it is read, and taken '
        'out for good only once it is deleted for good', () {
      String read() => w.maker.story(w.month)!.lines.text;
      final before = w.world.store.trashAll(['a']);
      expect(read(), isNot(contains('Beta call')));
      expect(answer(w.month), contains('Alpha plan'));
      expect(w.maker.handled, isEmpty);
      w.world.store.undoTrash(before);
      expect(read(), contains('Alpha plan'));

      w.world.store.trashAll(['a']);
      w.world.store.putBackAll(['a']);
      expect(read(), contains('Beta call'));
      expect(read(), contains('Alpha plan'), reason: 'still in the month');
      expect(w.maker.handled, isEmpty);

      w.world.store.trashAll(['a']);
      w.world.store.deleteAll(['a']);
      expectPruned('a');
    });

    test('when a delete arrives by sync', () {
      w.world.store.applyRemote(
        tombstones: [
          Tombstone(id: 'a', deletedAt: DateTime.utc(2026, 11, 17, 13)),
        ],
      );
      expectPruned('a');
    });

    test('a note the recap never read is left alone', () {
      w.world.store.hide('z');
      expect(answer(w.month), contains('Alpha plan'));
      expect(w.maker.handled, isEmpty);
    });

    test('reopening passes what was handled, and keeps it', () {
      w.world.store.hide('a');
      final pruned = w.maker.chatOf(w.month)!;
      w.maker.dispose();
      w.maker = w.build();
      expect(w.maker.handled, {'a'});
      expect(w.maker.chatOf(w.month), same(pruned));
      expect(w.maker.story(w.month)!.dropped, isFalse);
    });

    test('reopening takes out a hide no path saw', () {
      w.maker.dispose();
      w.world.store.hide('b');
      final story = w.maker.story(w.month)!;
      expect(story.dropped, isTrue);
      expect(story.lines.text, isNot(contains('Beta call')));
      w.maker = w.build();
      expect(answer(w.month), isNot(contains('Beta call')));
      expect(w.maker.handled, {'b'});
    });

    test('unhiding forgets the hide, so a later one is looked at again', () {
      w.world.store.hide('a');
      w.world.store.unhide('a');
      expect(w.maker.handled, isEmpty);
      expect(w.local.data[RecapMaker.handledKey], isEmpty);
    });
  });
}
