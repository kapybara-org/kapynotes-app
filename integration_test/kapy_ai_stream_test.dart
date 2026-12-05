// Kapy AI writing an answer as it comes, in the whole app on the desktop:
// a real Kapy AI and Kapy AI Cloud's reader, over a server stubbed in the
// test that sends a long answer a few characters at a time.
//
//   flutter test integration_test/kapy_ai_stream_test.dart -d linux
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/kapy_ai_stream_test.dart -d macos \
//     --dart-define=KAPYNOTES_SYNC=false
//
// It asks, watches the words arrive with the view following them, presses
// Stop partway and checks that what was written stays, marked Stopped; then
// asks again and lets the answer finish, table and all. Screenshots go to
// build/screenshots for a person to look at.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:material_ui/material_ui.dart';

import '../test/ai/ai_fakes.dart';
import 'rates_support.dart';
import 'screenshot.dart';

const _answer = '''## Lisbon trip, what is left

You have set aside **€1,240** for the trip. The flights are booked and paid; the hotel and the trains are *not yet*.

| Item | Note | Cost | Paid |
| :--- | :--- | ---: | :---: |
| Flights | Lisbon flights | €620 | Yes |
| Hotel, 3 nights | Trip budget | €450 | No |
| Trains to Sintra | Trip budget | €38 | No |
| Food | Trip budget | €132 | No |

### Still to do
- [x] Book the flights
- [ ] Book the hotel by **Friday**, before the price goes up
- [ ] Buy a Viva Viagem card at the airport
- [ ] Share the budget sheet with Arjun

> Keep every receipt: the shared sheet splits costs at the end.

---

That leaves **€620** to pay, most of it the hotel.''';

final _usage = {
  'used': 88,
  'limit': 500,
  'remaining': 412,
  'resetsAt': DateTime.utc(2027).toIso8601String(),
};

/// The answer as Kapy AI Cloud streams it: a few characters every frame or
/// two, the way a model writes.
Stream<List<int>> _streamed() async* {
  yield utf8.encode(': ping\n\n');
  await Future<void>.delayed(const Duration(milliseconds: 600));
  for (var at = 0; at < _answer.length; at += 5) {
    final end = at + 5 > _answer.length ? _answer.length : at + 5;
    yield utf8.encode(
      'event: delta\ndata: ${jsonEncode({'text': _answer.substring(at, end)})}\n\n',
    );
    await Future<void>.delayed(const Duration(milliseconds: 28));
  }
  yield utf8.encode(
    'event: done\ndata: ${jsonEncode({'answer': _answer, 'credits': 1, 'usage': _usage})}\n\n',
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<void> wait(int milliseconds) =>
      Future<void>.delayed(Duration(milliseconds: milliseconds));

  testWidgets('an answer written as it comes, stopped, then finished', (
    tester,
  ) async {
    kapyAiAvailable = true;

    final store = MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    final tags = TagStore(store);
    final prefs = LayoutPrefs(store)..load();
    prefs.appearance = AppearanceMode.dark;
    await notes.load();
    await tags.load();
    notes.create(
      body:
          'Trip budget\n'
          'Flights 620, hotel 450 for 3 nights, trains 38, food 132\n'
          'Book the hotel by Friday',
    );
    final ai = KapyAiController(
      store: store,
      notes: notes,
      device: FakeDeviceModel(),
      billing: await billingOn(pro: true),
      token: () => 'session-token',
      client: MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('/ai/usage')) {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode(_usage))),
            200,
          );
        }
        return http.StreamedResponse(
          _streamed(),
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }),
      secrets: InMemorySecureStore(),
      codex: FakeLocalTool(KapyAccountKind.codex),
      claudeCode: FakeLocalTool(KapyAccountKind.claudeCode),
      apiBaseUrl: Uri.parse('https://api.test/'),
    );
    addTearDown(ai.dispose);

    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        tags: tags,
        kapyAi: ai,
      ),
    );
    await wait(1200);
    await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
    await wait(800);

    Future<void> ask(String question) async {
      await tester.tap(find.byKey(const ValueKey('kapy-ai-field')));
      await tester.enterText(
        find.byKey(const ValueKey('kapy-ai-field')),
        question,
      );
      await wait(400);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-send')));
      await wait(300);
      if (ai.pending is KapyCloudConsent) unawaited(ai.proceed());
    }

    await ask('What is left to pay for Lisbon?');
    await wait(2600);
    expect(ai.streamed?.text, isNotEmpty);
    expect(find.byKey(const ValueKey('kapy-ai-stop')), findsOneWidget);
    await screenshot('kapy-ai-stream-writing');
    await tester.tap(find.byKey(const ValueKey('kapy-ai-stop')));
    await wait(1500);
    final stopped = ai.current!.messages.last;
    expect(stopped.end, KapyEnd.stopped);
    expect(_answer.startsWith(stopped.text), isTrue);
    expect(stopped.text.length, lessThan(_answer.length));
    expect(find.textContaining('Stopped'), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-ai-send')), findsOneWidget);
    await screenshot('kapy-ai-stream-stopped');

    await ask('And all of it, please');
    await wait(4000);
    expect(find.textContaining('Stopped'), findsOneWidget);
    for (var i = 0; i < 40 && ai.answering; i++) {
      await wait(250);
    }
    await wait(1200);
    final finished = ai.current!.messages.last;
    expect(finished.text, _answer);
    expect(finished.end, isNull);
    expect(find.byType(Table), findsWidgets);
    expect(tester.takeException(), isNull);
    await screenshot('kapy-ai-stream-finished');
    await wait(1500);
  });
}
