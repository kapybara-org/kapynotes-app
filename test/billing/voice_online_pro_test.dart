import 'dart:io';

import 'package:flutter/semantics.dart' show SemanticsProperties;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/data/voice_prefs.dart';
import 'package:kapy_notes/speech/cloud_access.dart';
import 'package:kapy_notes/speech/speech_api.dart';
import 'package:kapy_notes/speech/summarizer.dart';
import 'package:kapy_notes/speech/transcriber.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/billing/pro_sheet.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';

import '../sync/fake_server.dart';
import 'billing_fakes.dart';

/// Settings › Voice on a Free account and Online without Pro (KAP-977).

class _Store extends LocalStore {
  _Store() : super(fileName: 'voice-online-pro-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
  @override
  void putNow(String key, Object? value) => data[key] = value;
}

/// The online voice service, agreed to already, so choosing Online asks
/// nothing more.
class _Speech implements SpeechApi {
  @override
  Future<SpeechConsentStatus> consent() async =>
      const SpeechConsentStatus(acceptedVersion: 2, currentVersion: 2);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Device implements Transcriber {
  @override
  Future<TranscriberReadiness> readiness() async => TranscriberReadiness.ready;

  @override
  Future<TranscriptDraft> transcribe({
    required File audio,
    required String requestId,
    String? language,
  }) async => throw UnimplementedError();
}

/// The online voice service, not agreed to yet: choosing Online asks first.
class _UnagreedSpeech implements SpeechApi {
  @override
  Future<SpeechConsentStatus> consent() async =>
      const SpeechConsentStatus(acceptedVersion: 0, currentVersion: 2);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

late FakeBillingApi api;
late FakePurchaseStore purchases;
late VoicePrefs voice;

/// Settings open on Voice for a signed-in Free account, as main wires it:
/// billing following the account, and Online saved as neither choice.
Future<void> pumpVoice(
  WidgetTester tester, {
  required bool phone,
  bool agreed = true,
}) async {
  AppPlatform.debugTargetPlatformOverride = phone
      ? TargetPlatform.android
      : TargetPlatform.macOS;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view.physicalSize = phone
      ? const Size(390, 844)
      : const Size(1000, 820);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final server = FakeServer();
  final store = _Store();
  final notes = NotesStore(store);
  api = FakeBillingApi();
  purchases = FakePurchaseStore();
  final syncState = SyncState(store);
  final account = Account(
    auth: FakeAuth(
      id: 'user-1',
      email: server.user('user-1').email,
      name: server.user('user-1').name,
      image: server.user('user-1').image,
    ),
    syncApi: (_) => FakeApi(server, device: 'device-1', userId: 'user-1'),
    keys: KeyStore(InMemorySecureStore()),
    notes: notes,
    state: syncState,
    store: store,
    tags: TagStore(store),
    tasks: TaskLibrary(
      notes: notes,
      store: store,
      state: syncState,
      storage: MemoryDocStorage(),
    ),
  )..speechApiFor = (_) => agreed ? _Speech() : _UnagreedSpeech();
  account.billing = Billing(
    session: account,
    userId: () => account.user?.id,
    token: () => account.token,
    api: (_) => api,
    store: purchases,
    cache: store,
  );
  voice = VoicePrefs(store)..load();
  voice
    ..transcriptEngine = TranscriptEngine.device
    ..summaryEngine = SummaryEngine.device;
  late CloudAccess access;
  await tester.runAsync(() async {
    await notes.load();
    await account.restore();
    await account.signIn(email: 'a@b.co', password: 'x');
    await account.createPassphrase('a good passphrase');
    access = CloudAccess(
      prefs: voice,
      device: _Device(),
      billing: account.billing,
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
  });
  addTearDown(() {
    access.dispose();
    account.dispose();
  });

  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: SettingsDialog(
          layoutPrefs: LayoutPrefs(store)..load(),
          shortcuts: ShortcutPrefs(store)..load(),
          rates: RatesRepository(store),
          notes: notes,
          account: account,
          voicePrefs: voice,
          cloudAccess: access,
          section: SettingsSection.voice,
          asSheet: phone,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

SemanticsProperties segment(WidgetTester tester, String key) => tester
    .widget<Semantics>(
      find
          .ancestor(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(Semantics),
          )
          .first,
    )
    .properties;

/// The keys of "Everything included", top to bottom.
List<String> benefits(WidgetTester tester) {
  final keys = [
    for (final key in const [
      'pro-benefit-voice',
      'pro-benefit-notes',
      'pro-benefit-kapy-ai',
      'pro-benefit-recaps',
    ])
      if (find.byKey(ValueKey(key)).evaluate().isNotEmpty) key,
  ];
  return keys..sort(
    (a, b) => tester
        .getTopLeft(find.byKey(ValueKey(a)))
        .dy
        .compareTo(tester.getTopLeft(find.byKey(ValueKey(b))).dy),
  );
}

Future<void> buyPro(WidgetTester tester) async {
  purchases.onBuy = () => api.answer = () => entitlementsFor(pro: true);
  await tester.tap(find.byKey(const ValueKey('pro-buy')));
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(seconds: 3));
}

Future<void> closePro(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(ProSheet))).pop();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('on a computer, Online speech to text without Pro opens the '
      'page that sells Pro with it first, and once Pro is bought there, '
      'Online is the choice back in Voice', (tester) async {
    await pumpVoice(tester, phone: false);
    expect(find.text('Online speech to text is on Pro'), findsOneWidget);
    expect(segment(tester, 'transcribe-with-cloud').enabled, isTrue);
    await expectLater(
      find.byType(SettingsDialog),
      matchesGoldenFile('goldens/voice_online_free_computer.png'),
    );

    await tester.tap(find.byKey(const ValueKey('transcribe-with-cloud')));
    await tester.pumpAndSettle();
    expect(find.byType(ProSheet), findsOneWidget);
    expect(benefits(tester), [
      'pro-benefit-voice',
      'pro-benefit-notes',
      'pro-benefit-kapy-ai',
      'pro-benefit-recaps',
    ]);
    expect(voice.transcriptEngine, TranscriptEngine.device);

    await buyPro(tester);
    await closePro(tester);
    expect(find.byType(ProSheet), findsNothing);
    expect(
      find.text('Speech to text'),
      findsOneWidget,
      reason: 'back in Voice',
    );
    expect(voice.transcriptEngine, TranscriptEngine.cloud);
    expect(segment(tester, 'transcribe-with-cloud').selected, isTrue);
  });

  testWidgets('on a phone, Online summaries without Pro open the same page, '
      'and closed without buying, the choice stays as it was', (tester) async {
    await pumpVoice(tester, phone: true);
    final online = find.byKey(const ValueKey('summarise-with-cloud'));
    await tester.scrollUntilVisible(
      online,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Online summaries are on Pro'), findsWidgets);
    expect(segment(tester, 'summarise-with-cloud').enabled, isTrue);
    await expectLater(
      find.byType(SettingsDialog),
      matchesGoldenFile('goldens/voice_online_free_phone.png'),
    );

    await tester.tap(online);
    await tester.pumpAndSettle();
    expect(find.byType(ProSheet), findsOneWidget);
    expect(benefits(tester).first, 'pro-benefit-voice');

    await closePro(tester);
    await tester.pump(const Duration(minutes: 1));
    expect(voice.summaryEngine, SummaryEngine.device);
  });

  testWidgets('on a phone, Pro bought from summaries makes Online the choice', (
    tester,
  ) async {
    await pumpVoice(tester, phone: true);
    final online = find.byKey(const ValueKey('summarise-with-cloud'));
    await tester.scrollUntilVisible(
      online,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(online);
    await tester.pumpAndSettle();

    await buyPro(tester);
    await closePro(tester);
    expect(voice.summaryEngine, SummaryEngine.cloud);
    expect(segment(tester, 'summarise-with-cloud').selected, isTrue);
  });

  testWidgets('on a computer, Online speech to text closed without buying '
      'stays on the device', (tester) async {
    await pumpVoice(tester, phone: false);
    await tester.tap(find.byKey(const ValueKey('transcribe-with-cloud')));
    await tester.pumpAndSettle();
    expect(find.byType(ProSheet), findsOneWidget);
    await closePro(tester);
    await tester.pump(const Duration(minutes: 1));
    expect(voice.transcriptEngine, TranscriptEngine.device);
  });

  testWidgets('Pro bought for Online speech to text still asks before any '
      'audio goes online, and "Not now" keeps the device', (tester) async {
    await pumpVoice(tester, phone: false, agreed: false);
    await tester.tap(find.byKey(const ValueKey('transcribe-with-cloud')));
    await tester.pumpAndSettle();
    await buyPro(tester);
    await closePro(tester);
    expect(find.text('Turn on transcription?'), findsOneWidget);
    expect(voice.transcriptEngine, TranscriptEngine.device);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(voice.transcriptEngine, TranscriptEngine.device);
  });
}
