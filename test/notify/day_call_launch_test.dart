import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart' show kapyAiAvailable;
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/talk_audio.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/ai/talk/talk_socket.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/audio/in_app_sound.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/check_in_prefs.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/notify/day_check_in.dart';
import 'package:kapy_notes/notify/reminder.dart';
import 'package:kapy_notes/notify/reminder_scheduler.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/talk/talk_fakes.dart';
import '../app_test.dart' show MemoryStore;
import '../billing/billing_fakes.dart';
import '../fake_kapy_ai.dart';
import '../sync/fake_server.dart';
import 'fakes.dart' as fakes;

/// Kapy AI whose Pro is the account's, as the app's own is: unknown, so
/// false, until the account has been read. With [talks], each call is a
/// real talk over its own connection in [connections], and a new one ends
/// the one before, as the app's own does.
class _CallingAi extends FakeKapyAi {
  _CallingAi(this.account, {this.talks = false});

  final Account account;
  final bool talks;
  final List<TalkOpening> openings = [];
  final List<FakeConnection> connections = [];

  @override
  bool get isPro => account.billing?.hasPro ?? false;

  @override
  KapyTalk? startTalk(
    TalkAudio audio, {
    String? noteId,
    TalkConnector? connect,
    TalkOpening opening = TalkOpening.ask,
  }) {
    openings.add(opening);
    if (!talks) return null;
    unawaited(talkShown?.end());
    final connection = FakeConnection();
    connections.add(connection);
    final talk = talkShown = KapyTalk(
      connect: () async => connection,
      audio: FakeAudio(),
      host: _DayHost(),
      opening: opening,
    );
    unawaited(talk.start());
    notifyListeners();
    return talk;
  }
}

class _DayHost implements TalkHost {
  @override
  String? get lang => 'en';

  @override
  Map<String, Object?> context(String heard) => const {'notes': []};

  @override
  Future<String?> answered(String question, TalkDone done) async => null;

  @override
  Future<void> heardOnly(String answerId, String heard) async {}
}

const _usage = {
  'usedSeconds': 0,
  'quotaSeconds': 3600,
  'creditSeconds': 0,
  'proSeconds': 3600,
  'period': 'balance',
};

/// The app opened by Call Kapy on the day's question, on an iPhone, for an
/// account that signed in on Pro the run before.
Future<
  ({
    _CallingAi ai,
    Account account,
    fakes.FakeHost host,
    String payload,
    DayCheckIn checkIn,
  })
>
_launchedByCall(WidgetTester tester, {bool talks = false}) async {
  AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  final wasAvailable = kapyAiAvailable;
  kapyAiAvailable = true;
  addTearDown(() => kapyAiAvailable = wasAvailable);
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final store = MemoryStore();
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  store.data[Onboarding.setupKey] = true;
  store.data[CheckInPrefs.storeKey] = {
    'on': true,
    'offer': 'done',
    'call': true,
    'callIntro': true,
  };
  final secure = InMemorySecureStore();
  final api = FakeBillingApi()..answer = proWithTalk;
  final server = FakeServer();
  Account accountOver(NotesStore notes) {
    final state = SyncState(store);
    final account = Account(
      auth: FakeAuth(),
      syncApi: (_) => FakeApi(server),
      keys: KeyStore(secure),
      notes: notes,
      state: state,
      store: store,
      tags: TagStore(store),
      tasks: TaskLibrary(
        notes: notes,
        store: store,
        state: state,
        storage: MemoryDocStorage(),
      ),
    );
    account.billing = Billing(
      session: account,
      userId: () => account.user?.id,
      token: () => account.token,
      api: (_) => api,
      store: FakePurchaseStore(),
      cache: store,
    );
    return account;
  }

  // The last open: signed in, on Pro.
  await tester.runAsync(() async {
    final notes = NotesStore(store);
    await notes.load();
    final before = accountOver(notes);
    await before.restore();
    await before.signIn(email: 'a@b.co', password: 'x');
    await before.billing!.refresh();
    expect(before.billing!.hasPro, isTrue);
    before.dispose();
  });

  final notes = NotesStore(store);
  final days = NoteDayStore(store);
  final prefs = LayoutPrefs(store);
  final shortcuts = ShortcutPrefs(store);
  prefs.load();
  shortcuts.load();
  final account = accountOver(notes);
  addTearDown(account.dispose);
  final ai = _CallingAi(account, talks: talks);
  final question = checkInReminders(
    today: DateTime.now(),
    minute: 21 * 60,
    answered: false,
    call: true,
  ).first;
  final payload = question.tap.payload(
    at: DateTime.now(),
    exact: true,
    actions: question.actions,
  );
  final host = fakes.FakeHost()
    ..launch = payload
    ..launchedBy = ReminderAction.call.name;
  final checkIn = DayCheckIn(prefs: prefs.checkIn, notes: notes, days: days);
  final reminders = ReminderScheduler(
    host: host,
    store: fakes.MemoryStore(),
    read: () => checkIn.reminders,
    stale: () => checkIn.stale,
  );
  addTearDown(reminders.dispose);

  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: prefs,
      shortcuts: shortcuts,
      days: days,
      account: account,
      kapyAi: ai,
      reminders: reminders,
    ),
  );
  return (
    ai: ai,
    account: account,
    host: host,
    payload: payload,
    checkIn: checkIn,
  );
}

void main() {
  testWidgets(
    'Call Kapy pressed on the question with the app closed calls a Pro '
    'account, and never offers it Pro while the account is still being read',
    (tester) async {
      final (:ai, :account, host: _, payload: _, checkIn: _) =
          await _launchedByCall(tester);
      final pro = find.byKey(const ValueKey('kapy-talk-pro'));
      for (var i = 0; i < 20; i++) {
        expect(pro, findsNothing, reason: 'frame $i');
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(account.billing!.hasPro, isTrue);
      expect(pro, findsNothing);
      expect(ai.openings, [TalkOpening.day]);
    },
  );
  testWidgets('Call Kapy pressed on the question while the app records calls '
      'nobody and says why, and calls once it stopped', (tester) async {
    final one = Object();
    addTearDown(() => inAppSound.records(one, false));
    inAppSound.records(one, true);
    final (:ai, account: _, :host, :payload, checkIn: _) =
        await _launchedByCall(tester);
    final why = find.text('Stop the recording first');
    var said = false;
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      said |= why.evaluate().isNotEmpty;
    }
    expect(said, isTrue);
    expect(ai.openings, isEmpty);
    inAppSound.records(one, false);
    await tester.runAsync(pumpEventQueue);
    host.onTap!(payload, ReminderAction.call.name);
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(pumpEventQueue);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(ai.openings, [TalkOpening.day]);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('Call Kapy pressed again during a call shows that call, whose '
      'words are in My day once it ends', (tester) async {
    final (:ai, account: _, :host, :payload, :checkIn) = await _launchedByCall(
      tester,
      talks: true,
    );
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(ai.openings, [TalkOpening.day]);
    ai.connections.single
      ..say({'t': 'ready', 'usage': _usage})
      ..say({'t': 'say', 'turn': 1, 'text': 'How was your day?'})
      ..say({'t': 'final', 'turn': 2, 'text': 'Long, but the walk was good.'});
    await tester.runAsync(pumpEventQueue);
    await tester.pump();
    final first = ai.talkShown!;
    expect(
      checkIn.entryOf(DateTime.now())?.body ?? '',
      isNot(contains('the walk')),
    );

    host.onTap!(payload, ReminderAction.call.name);
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(pumpEventQueue);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(ai.openings, [TalkOpening.day]);
    expect(first.stopped, isNull);
    expect(find.byKey(const ValueKey('kapy-talk-view')), findsOneWidget);
    ai.connections.single.say({'t': 'end', 'reason': 'ended', 'usage': _usage});
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(pumpEventQueue);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      checkIn.entryOf(DateTime.now())?.body,
      'My day\nLong, but the walk was good.',
    );
    ai.closeTalk();
    await tester.runAsync(pumpEventQueue);
    await tester.pump(const Duration(seconds: 10));
  });
}
