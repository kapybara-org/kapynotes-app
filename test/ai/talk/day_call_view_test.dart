import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/ai/talk/talk_socket.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/day_call_capsule.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_talk.dart';
import 'package:material_ui/material_ui.dart';

import '../../fake_kapy_ai.dart';
import '../../support/back_forward.dart';
import '../../test_fonts.dart';
import 'talk_fakes.dart';

/// A call from the day's question on screen: its own title and words, Write
/// in Type's place, and what it says when it can't go on.

final _now = DateTime(2026, 12, 26, 21);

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

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  late FakeConnection connection;
  late FakeAudio audio;
  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
    connection = FakeConnection();
    audio = FakeAudio();
  });
  tearDown(() => kapyAiAvailable = wasAvailable);

  Future<KapyTalk> dayCall({TalkConnector? connect}) async {
    final talk = KapyTalk(
      connect: connect ?? () async => connection,
      audio: audio,
      host: _DayHost(),
      now: () => _now,
      opening: TalkOpening.day,
    );
    await talk.start();
    if (connect == null) connection.say({'t': 'ready', 'usage': _usage});
    return talk;
  }

  final calls = <String>[];

  Future<void> pump(WidgetTester tester, FakeKapyAi ai) async {
    calls.clear();
    final controller = KapyAiPanelController()..open();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        debugShowCheckedModeBanner: false,
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(400, 800),
            disableAnimations: true,
          ),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 380,
                height: 720,
                child: KapyAiPanel(
                  kapyAi: ai,
                  controller: controller,
                  inSheet: true,
                  noteOf: (_) => null,
                  onOpenNote: (_) {},
                  onManageAccounts: () {},
                  onClose: controller.close,
                  now: () => _now,
                  onTalk: (_) => calls.add('talk'),
                  onTalkEnded: ({required saved}) => calls.add('ended'),
                  onDayCall: () => calls.add('day call'),
                  onDayWrite: () => calls.add('day write'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('it is the day’s question, about My day, with Write in Type’s '
      'place', (tester) async {
    asDesktop();
    final talk = await dayCall();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai);
    expect(find.text('How was your day?'), findsOneWidget);
    expect(find.text('Talking · My day'), findsOneWidget);
    expect(find.text('Talking · All notes'), findsNothing);
    expect(find.text('Write'), findsOneWidget);
    expect(find.text('Type'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('kapy-talk-type')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is KapyIcon && widget.icon == KapyIcons.pencilEditRounded,
        ),
      ),
      findsOneWidget,
    );

    connection.say({'t': 'final', 'turn': 2, 'text': 'Long day, but good.'});
    await tester.pump();
    expect(find.text('Long day, but good.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('kapy-talk-type')));
    await tester.pump();
    expect(calls, ['ended', 'day write']);
    expect(talk.stopped, TalkStop.ended);
  });

  testWidgets('no connection says so plainly: Write instead is the main way '
      'on, Try again the quiet one', (tester) async {
    asDesktop();
    final talk = await dayCall(connect: () async => throw const TalkOffline());
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai);
    expect(find.text('Kapy can’t be reached right now'), findsOneWidget);
    expect(find.textContaining('type to Kapy'), findsNothing);
    expect(find.text('Write instead'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-talk-type')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('kapy-talk-write-instead')),
        matching: find.text('Write instead'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('kapy-talk-way-again')));
    expect(calls, ['day call']);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-write-instead')));
    await tester.pump();
    expect(calls, ['day call', 'ended', 'day write']);
  });

  testWidgets('cut off after the person spoke, it says their words are in My '
      'day', (tester) async {
    asDesktop();
    final talk = await dayCall();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai);
    connection.say({'t': 'final', 'turn': 2, 'text': 'Long day.'});
    await connection.server.close();
    await tester.pump();
    expect(find.text('The call was cut off'), findsOneWidget);
    expect(find.text('What you said is in My day.'), findsOneWidget);
    await talk.end();
  });

  testWidgets('Call Kapy over an empty entry calls', (tester) async {
    var called = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: Center(child: DayCallCapsule(onCall: () => called++)),
        ),
      ),
    );
    expect(find.text('Call Kapy'), findsOneWidget);
    expect(find.bySemanticsLabel('Call Kapy'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('day-call-capsule')));
    expect(called, 1);
  });

  testWidgets('the first call says it reads no notes and keeps the words in '
      'My day, not in Chats', (tester) async {
    asDesktop();
    bool? start;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async =>
                  start = await showKapyTalkIntro(context, day: true),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Call Kapy'), findsWidgets);
    expect(
      find.textContaining('Kapy reads none of your notes.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('What you say goes into My day'),
      findsOneWidget,
    );
    expect(find.textContaining('Chats'), findsNothing);
    expect(find.textContaining('change notes'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-intro-start')));
    await tester.pumpAndSettle();
    expect(start, isTrue);
  });
}
