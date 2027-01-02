import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/ai/talk/talk_socket.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_chats.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_conversation.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_talk.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_call_face.dart';
import 'package:material_ui/material_ui.dart';

import '../../fake_kapy_ai.dart';
import '../../support/back_forward.dart';
import '../../test_fonts.dart';
import 'talk_fakes.dart';

/// A talk on screen (V2–V7): the words both ways, what Kapy changed with
/// its card, where the talk is, Type, the mic and End, what stops a talk,
/// and Talk in Ask's slot.

final _now = DateTime(2026, 12, 26, 10, 15);

class _Host implements TalkHost {
  @override
  String? get lang => 'en';

  @override
  Map<String, Object?> context(String heard) => const {'notes': []};

  @override
  Future<String?> answered(String question, TalkDone done) async => 'answer-1';

  @override
  Future<void> heardOnly(String answerId, String heard) async {}
}

const _usage = {
  'usedSeconds': 0,
  'quotaSeconds': 0,
  'creditSeconds': 1740,
  'proSeconds': 0,
  'period': 'balance',
};

KapyChat _talkChat({List<KapyMessage> messages = const []}) => KapyChat(
  id: 'talk',
  title: 'What did I promise Arjun?',
  createdAt: _now,
  updatedAt: _now,
  model: KapyModel.cloud,
  messages: messages,
  talk: _now,
);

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

  Future<KapyTalk> started({bool ready = true}) async {
    final talk = KapyTalk(
      connect: () async => connection,
      audio: audio,
      host: _Host(),
      now: () => _now,
    );
    await talk.start();
    if (ready) connection.say({'t': 'ready', 'usage': _usage});
    return talk;
  }

  Future<void> pump(
    WidgetTester tester,
    FakeKapyAi ai,
    KapyAiPanelController controller, {
    ValueChanged<String?>? onTalk,
    Future<bool> Function()? onAddTalkTime,
    void Function({required bool saved})? onTalkEnded,
    VoidCallback? onUpgrade,
    bool inSheet = false,
    bool reduceMotion = true,
    double textScale = 1,
    double width = 380,
    double height = 720,
    double keyboard = 0,
    bool dark = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? KapyTheme.dark() : KapyTheme.light(),
        debugShowCheckedModeBanner: false,
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(400, 800),
            disableAnimations: reduceMotion,
            viewInsets: EdgeInsets.only(bottom: keyboard),
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                height: height,
                child: KapyAiPanel(
                  kapyAi: ai,
                  controller: controller,
                  inSheet: inSheet,
                  noteOf: (id) => id == 'arjun'
                      ? (title: 'Call with Arjun', archived: false)
                      : null,
                  onOpenNote: (_) {},
                  onManageAccounts: () {},
                  onUpgrade: onUpgrade == null ? null : () async => onUpgrade(),
                  onClose: controller.close,
                  now: () => _now,
                  onTalk: onTalk,
                  addTalkTime: () => onAddTalkTime,
                  onTalkEnded: onTalkEnded,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  KapyAiPanelController panel() {
    final controller = KapyAiPanelController()..open();
    addTearDown(controller.dispose);
    return controller;
  }

  final photo = find.byKey(const ValueKey('kapy-talk-photo'));
  CallFace face(WidgetTester tester) =>
      (tester.widget<CustomPaint>(photo).painter! as KapyCallFace).face;
  final end = find.byKey(const ValueKey('kapy-talk-end'));
  final title = find.byKey(const ValueKey('kapy-talk-title'));
  final subtitle = find.byKey(const ValueKey('kapy-talk-reads'));

  void landed(WidgetTester tester, {required bool sheet}) {
    expect(photo, findsOneWidget);
    final portrait = tester.getRect(photo);
    expect(portrait.size, Size.square(sheet ? 36 : 24));
    final words = tester.getRect(subtitle);
    expect(portrait.right, lessThan(words.left));
    final top = sheet ? tester.getTopLeft(title).dy : words.top;
    if (sheet) expect(portrait.right, lessThan(tester.getTopLeft(title).dx));
    expect(portrait.center.dy, closeTo((top + words.bottom) / 2, 1));
    expect(find.text('Ringing Kapy…'), findsNothing);
  }

  for (final dark in [false, true]) {
    final shade = dark ? 'dark' : 'light';
    testWidgets('the last ripple clears the landscape caption: $shade', (
      tester,
    ) async {
      asDesktop();
      final talk = await started(ready: false);
      final ai = FakeKapyAi(pro: true)..talkShown = talk;
      await pump(
        tester,
        ai,
        panel(),
        inSheet: true,
        width: 568,
        height: 320,
        reduceMotion: false,
        dark: dark,
      );
      await tester.pump(const Duration(milliseconds: 1800));
      final ring = find
          .descendant(
            of: find.byType(RepeatingAnimationBuilder<double>),
            matching: find.byType(DecoratedBox),
          )
          .last;
      final circle = tester.getRect(photo);
      final wave = tester.getRect(ring);
      expect(wave.width / circle.width, closeTo(1.6, 0.05));
      expect(wave.top, greaterThan(tester.getBottomLeft(subtitle).dy));
      expect(
        wave.bottom,
        lessThan(tester.getTopLeft(find.text('Ringing Kapy…')).dy),
      );
      final paint = tester.widget<CustomPaint>(photo).painter! as KapyCallFace;
      expect(paint.dark, dark);
      await talk.end();
    });

    testWidgets('ringing portrait golden: $shade', (tester) async {
      asDesktop();
      final talk = await started(ready: false);
      final ai = FakeKapyAi(pro: true)..talkShown = talk;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 720);
      addTearDown(tester.view.reset);
      await pump(tester, ai, panel(), inSheet: true, width: 390, dark: dark);
      await tester.pumpAndSettle();
      expect(face(tester), CallFace.ringing);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/ringing_$shade.png'),
      );
      connection.say({'t': 'ready', 'usage': _usage});
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(face(tester), CallFace.listening);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/picked_up_$shade.png'),
      );
      await talk.end();
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }

  testWidgets('ripples wait for the trill and stop when it falls silent', (
    tester,
  ) async {
    asDesktop();
    final talk = KapyTalk(
      connect: () async => connection,
      audio: audio,
      host: _Host(),
      now: () => _now,
    );
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel(), reduceMotion: false);
    bool still() => tester
        .widget<RepeatingAnimationBuilder<double>>(
          find.byType(RepeatingAnimationBuilder<double>),
        )
        .paused;
    expect(still(), isTrue);
    await talk.start();
    await tester.pump();
    expect(audio.ringing, isNotNull);
    expect(still(), isFalse);
    talk.giveWay(true);
    await tester.pump();
    expect(audio.ringing, isNull);
    expect(still(), isTrue);
    await talk.end();
  });

  testWidgets(
    'two ripples grow and fade behind a still face, then stop on pickup',
    (tester) async {
      asDesktop();
      final talk = await started(ready: false);
      final ai = FakeKapyAi(pro: true)..talkShown = talk;
      await pump(tester, ai, panel(), reduceMotion: false);
      final ripples = find.descendant(
        of: find.byType(RepeatingAnimationBuilder<double>),
        matching: find.byType(Transform),
      );
      double scale() =>
          tester.widget<Transform>(ripples.first).transform.entry(0, 0);
      double alpha() {
        final box = tester.widget<DecoratedBox>(
          find.descendant(
            of: ripples.first,
            matching: find.byType(DecoratedBox),
          ),
        );
        return (box.decoration as BoxDecoration).color!.a;
      }

      expect(face(tester), CallFace.ringing);
      final circle = tester.getRect(photo);
      await tester.pump(const Duration(milliseconds: 350));
      expect(ripples, findsOneWidget);
      final first = scale();
      final bright = alpha();
      expect(bright, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 550));
      expect(ripples, findsNWidgets(2));
      expect(scale(), greaterThan(first));
      expect(alpha(), inExclusiveRange(0, bright));
      expect(tester.getRect(photo), circle);
      final last = alpha();
      connection.say({'t': 'ready', 'usage': _usage});
      await tester.pump();
      expect(face(tester), CallFace.hello);
      await tester.pump(const Duration(milliseconds: 140));
      expect(alpha(), inExclusiveRange(0, last));
      await tester.pump(const Duration(milliseconds: 350));
      landed(tester, sheet: false);
      expect(ripples, findsNothing);
      expect(face(tester), CallFace.hello);
      await tester.pump(const Duration(milliseconds: 650));
      expect(face(tester), CallFace.listening);
      await talk.end();
    },
  );

  testWidgets(
    'one face follows the call, including an interruption and goodbye',
    (tester) async {
      asDesktop();
      final talk = await started(ready: false);
      final ai = FakeKapyAi(pro: true)..talkShown = talk;
      await pump(tester, ai, panel(), inSheet: true);
      connection.say({'t': 'ready', 'usage': _usage});
      await tester.pump();
      landed(tester, sheet: true);
      expect(face(tester), CallFace.hello);
      talk.mute(true);
      await tester.pump();
      expect(face(tester), CallFace.muted);
      talk.mute(false);
      await tester.pump();
      expect(face(tester), CallFace.listening);
      for (final state in [
        CallFace.thinking,
        CallFace.speaking,
        CallFace.paused,
        CallFace.listening,
      ]) {
        connection.say({'t': 'state', 'state': state.name});
        await tester.pump();
        expect(face(tester), state);
        landed(tester, sheet: true);
      }
      connection.say({'t': 'end', 'reason': 'ended', 'usage': _usage});
      await tester.pump();
      expect(face(tester), CallFace.bye);
      expect(end, findsNothing);
      expect(talk.stopped, TalkStop.ended);
      await tester.pump(const Duration(seconds: 2));
      expect(face(tester), CallFace.bye);
    },
  );

  testWidgets('a failed call does not wink goodbye', (tester) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel());
    expect(face(tester), CallFace.listening);
    connection.say({'t': 'end', 'reason': 'lost', 'usage': _usage});
    await tester.pump();
    expect(talk.stopped, TalkStop.lost);
    expect(photo, findsNothing);
  });

  testWidgets('the portrait travels beside the subtitle without moving End', (
    tester,
  ) async {
    asDesktop();
    final talk = await started(ready: false);
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel(), reduceMotion: false);
    final before = tester.getRect(end);
    final initialLeft = tester.getTopLeft(subtitle).dx;
    final circle = tester.getRect(photo);
    expect(circle.size, const Size.square(144));
    expect(circle.center.dx, tester.getCenter(find.text('Ringing Kapy…')).dx);
    expect(
      circle.bottom,
      lessThan(tester.getTopLeft(find.text('Ringing Kapy…')).dy),
    );
    final ring = find.descendant(
      of: find.byType(RepeatingAnimationBuilder<double>),
      matching: find.byType(Transform),
    );
    final start = tester.widget<Transform>(ring).transform;
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.widget<Transform>(ring).transform, isNot(start));
    expect(tester.getRect(photo), circle);
    connection.say({'t': 'ready', 'usage': _usage});
    await tester.pump();
    expect(find.text('Listening'), findsOneWidget);
    expect(tester.getRect(photo), circle);
    await tester.pump(const Duration(milliseconds: 220));
    final halfway = tester.getRect(photo);
    expect(halfway.width, inExclusiveRange(24, circle.width));
    expect(halfway.center.dy, lessThan(circle.center.dy));
    expect(halfway.center.dx, lessThan(circle.center.dx));
    final movingLeft = tester.getTopLeft(subtitle).dx;
    expect(movingLeft, greaterThan(initialLeft));
    final mute = find.byKey(const ValueKey('kapy-talk-mute'));
    expect(end.hitTestable(), findsOneWidget);
    await tester.tap(mute);
    expect(talk.muted, isTrue);
    expect(tester.getRect(end), before);
    await tester.pump(const Duration(milliseconds: 240));
    landed(tester, sheet: false);
    expect(tester.getTopLeft(subtitle).dx, greaterThan(movingLeft));
    expect(tester.getCenter(photo).dy, lessThan(halfway.center.dy));
    expect(tester.getRect(end), before);
    await talk.end();
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('the sheet title and subtitle make room together on pickup', (
    tester,
  ) async {
    asDesktop();
    final talk = await started(ready: false);
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel(), inSheet: true, reduceMotion: false);
    final left = tester.getTopLeft(title).dx;
    connection.say({'t': 'ready', 'usage': _usage});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    final middle = tester.getTopLeft(title).dx;
    expect(middle, greaterThan(left));
    expect(tester.getTopLeft(subtitle).dx - middle, 16);
    await tester.pump(const Duration(milliseconds: 240));
    landed(tester, sheet: true);
    expect(tester.getTopLeft(title).dx, greaterThan(middle));
    await talk.end();
  });

  testWidgets(
    'reopening an active call starts with the portrait already in place',
    (tester) async {
      asDesktop();
      final talk = await started();
      final ai = FakeKapyAi(pro: true)..talkShown = talk;
      await pump(tester, ai, panel(), inSheet: true, reduceMotion: false);
      landed(tester, sheet: true);
      final start = tester.getRect(photo);
      connection.say({'t': 'state', 'state': 'thinking'});
      await tester.pump(const Duration(milliseconds: 220));
      expect(tester.getRect(photo), start);
      await talk.end();
    },
  );

  for (final lost in [false, true]) {
    testWidgets('no pickup when the ringing call ${lost ? 'fails' : 'ends'}', (
      tester,
    ) async {
      asDesktop();
      final talk = await started(ready: false);
      final ai = FakeKapyAi(pro: true)..talkShown = talk;
      await pump(tester, ai, panel(), reduceMotion: false);
      expect(photo, findsOneWidget);
      final left = tester.getTopLeft(subtitle).dx;
      if (lost) {
        connection.drop();
      } else {
        await talk.end();
      }
      await tester.pump();
      expect(photo, findsNothing);
      await tester.pump(const Duration(milliseconds: 220));
      expect(photo, findsNothing);
      expect(tester.getTopLeft(subtitle).dx, left);
      await talk.end();
    });
  }

  for (final (size, scale, keyboard) in [
    (const Size(320, 568), 2.0, 0.0),
    (const Size(568, 320), 1.0, 0.0),
    (const Size(320, 568), 2.0, 290.0),
  ]) {
    testWidgets(
      'reduced motion pickup at $size, text $scale, keyboard $keyboard',
      (tester) async {
        asDesktop();
        final talk = await started(ready: false);
        final ai = FakeKapyAi(pro: true)..talkShown = talk;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        await pump(
          tester,
          ai,
          panel(),
          inSheet: true,
          width: size.width,
          height: size.height,
          textScale: scale,
          keyboard: keyboard,
        );
        await tester.pumpAndSettle();
        expect(find.text('Ringing Kapy…').hitTestable(), findsOneWidget);
        expect(end.hitTestable(), findsOneWidget);
        expect(
          tester.getBottomLeft(end).dy,
          lessThanOrEqualTo(size.height - keyboard),
        );
        if (keyboard > 0) {
          expect(tester.getSize(photo).isEmpty, isTrue);
        } else {
          expect(tester.getSize(photo).width, lessThan(144));
        }
        final before = tester.getRect(end);
        connection.say({'t': 'ready', 'usage': _usage});
        await tester.pump();
        landed(tester, sheet: true);
        expect(tester.getRect(end), before);
        await talk.end();
      },
    );
  }

  testWidgets('earlier words take the portrait’s place while connecting', (
    tester,
  ) async {
    asDesktop();
    final talk = await started(ready: false);
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    connection.say({'t': 'final', 'turn': 1, 'text': 'When is my train?'});
    await pump(tester, ai, panel(), reduceMotion: false);
    expect(photo, findsNothing);
    expect(find.text('When is my train?'), findsOneWidget);
    expect(find.text('Ringing Kapy…'), findsOneWidget);
    connection.say({'t': 'ready', 'usage': _usage});
    await tester.pump();
    landed(tester, sheet: false);
    expect(find.text('When is my train?'), findsOneWidget);
    await talk.end();
  });

  testWidgets('connecting says Ringing Kapy, not Starting', (tester) async {
    asDesktop();
    final talk = await started(ready: false);
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel());
    await tester.pumpAndSettle();
    expect(photo, findsOneWidget);
    expect(
      tester
          .widget<RepeatingAnimationBuilder<double>>(
            find.byType(RepeatingAnimationBuilder<double>),
          )
          .paused,
      isTrue,
    );
    expect(find.text('Ringing Kapy…'), findsOneWidget);
    expect(find.textContaining('Starting'), findsNothing);
    await talk.end();
  });

  testWidgets('the words both ways as they are said, a cut-in trailing off, '
      'and where the talk is', (tester) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel());

    expect(find.byKey(const ValueKey('kapy-talk-view')), findsOneWidget);
    expect(find.text('Talking · All notes'), findsOneWidget);
    expect(find.text('Listening'), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-talk-wave')), findsOneWidget);

    connection.say({'t': 'partial', 'text': 'What did I'});
    await tester.pump();
    expect(find.byKey(const ValueKey('kapy-talk-hearing')), findsOneWidget);
    expect(find.text('What did I'), findsOneWidget);

    connection
      ..say({'t': 'final', 'turn': 1, 'text': 'What did I promise Arjun?'})
      ..say({'t': 'state', 'state': 'thinking'});
    await tester.pump();
    expect(find.byKey(const ValueKey('kapy-talk-hearing')), findsNothing);
    expect(find.text('What did I promise Arjun?'), findsOneWidget);
    expect(find.text('Thinking'), findsOneWidget);

    connection
      ..say({'t': 'state', 'state': 'speaking'})
      ..say({'t': 'say', 'turn': 1, 'text': 'You told Arjun the pricing'});
    await tester.pump();
    expect(find.text('Speak any time to cut in'), findsOneWidget);
    expect(find.text('You told Arjun the pricing'), findsOneWidget);

    connection
      ..say({'t': 'stop', 'turn': 1})
      ..say({'t': 'state', 'state': 'listening'});
    await tester.pump();
    expect(find.text('You told Arjun the pricing…'), findsOneWidget);
    expect(find.text('Listening'), findsOneWidget);

    // Kept in the chat as far as it was heard, its mark and all: one mark.
    ai.chatList = [
      _talkChat(
        messages: [
          KapyMessage(
            id: 'answer-1',
            role: KapyRole.assistant,
            text: 'You told Arjun the pricing…',
            at: _now,
          ),
        ],
      ),
    ];
    connection.say({
      't': 'done',
      'turn': 1,
      'reply': 'You told Arjun the pricing',
      'changes': [],
      'newNote': null,
      'actions': [],
      'cut': true,
    });
    await tester.pump();
    expect(talk.lines.last.answerId, 'answer-1');
    expect(find.text('You told Arjun the pricing…'), findsOneWidget);
    expect(find.textContaining('……'), findsNothing);
    await talk.end();
  });

  testWidgets('a talk about a note says so', (tester) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)
      ..talkShown = talk
      ..talkAbout = 'arjun';
    await pump(tester, ai, panel(), inSheet: true);
    expect(find.text('Call with Arjun'), findsOneWidget);
    expect(find.text('Talking · This note'), findsOneWidget);
    await talk.end();
  });

  testWidgets('what Kapy changed shows as the card a typed answer has', (
    tester,
  ) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(
      pro: true,
      chatList: [
        _talkChat(
          messages: [
            KapyMessage(
              id: 'answer-1',
              role: KapyRole.assistant,
              text: 'Done. It’s on your list for tomorrow at nine.',
              at: _now,
              act: const KapyAct(
                status: KapyActStatus.applied,
                noteId: 'arjun',
                tasks: 1,
                added: 1,
              ),
            ),
          ],
        ),
      ],
    )..talkShown = talk;
    await pump(tester, ai, panel());
    connection.say({
      't': 'done',
      'turn': 1,
      'reply': 'Done. It’s on your list for tomorrow at nine.',
      'actions': [
        {'do': 'add_task', 'input': '{}'},
      ],
    });
    await tester.pump();
    await tester.pump();
    expect(
      find.text('Done. It’s on your list for tomorrow at nine.'),
      findsOneWidget,
    );
    expect(find.text('Added a task'), findsOneWidget);
    await talk.end();
  });

  testWidgets('the mic mutes and unmutes', (tester) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel());
    await tester.tap(find.byKey(const ValueKey('kapy-talk-mute')));
    await tester.pump();
    expect(talk.muted, isTrue);
    expect(find.text('Muted'), findsOneWidget);
    expect(connection.sent.last, {'t': 'mute', 'muted': true});
    expect(
      tester.getSemantics(find.byKey(const ValueKey('kapy-talk-mute'))),
      matchesSemantics(
        label: 'Mute',
        isButton: true,
        hasTapAction: true,
        hasToggledState: true,
        isToggled: true,
      ),
    );
    expect(find.text('Mute'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-mute')));
    await tester.pump();
    expect(talk.muted, isFalse);
    await talk.end();
  });

  testWidgets('while the app records, the talk says Muted and the mic waits '
      'for it', (tester) async {
    asDesktop();
    final talk = await started();
    connection.say({'t': 'state', 'state': 'speaking'});
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel());
    expect(find.text('Muted'), findsNothing);
    talk.giveWay(true);
    await tester.pump();
    expect(find.text('Muted'), findsOneWidget);
    final sent = connection.sent.length;
    await tester.tap(find.byKey(const ValueKey('kapy-talk-mute')));
    await tester.pump();
    expect(talk.muted, isFalse);
    expect(talk.silent, isTrue);
    expect(connection.sent, hasLength(sent));
    talk.giveWay(false);
    await tester.pump();
    expect(find.text('Muted'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-mute')));
    expect(talk.muted, isTrue);
    await talk.end();
  });

  testWidgets('the row is a call: Type, Mute, Speed and a red hang-up that '
      'keeps End as its name, with the call icon on the talk', (tester) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel());
    for (final caption in ['Type', 'Mute', 'Speed', 'End']) {
      expect(find.text(caption), findsOneWidget);
    }
    expect(find.text('1×'), findsOneWidget);
    Finder icon(KapyIconData data) => find.byWidgetPredicate(
      (widget) => widget is KapyIcon && widget.icon == data,
    );
    expect(icon(KapyIcons.callOutlined), findsOneWidget);
    expect(icon(KapyIcons.callEndOutlined), findsOneWidget);
    expect(icon(KapyIcons.audioWaveOutlined), findsNothing);
    final end = find.descendant(
      of: find.byKey(const ValueKey('kapy-talk-end')),
      matching: find.byType(Material),
    );
    final context = tester.element(end);
    expect(
      tester.widget<Material>(end).color,
      Theme.of(context).colorScheme.error,
    );
    expect(find.byTooltip('End'), findsOneWidget);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('kapy-talk-end'))),
      matchesSemantics(label: 'End', isButton: true, hasTapAction: true),
    );
    await talk.end();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Speed opens a short choice above it, the words under the wave '
      'making way, and the speed picked goes to the talk', (tester) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel());
    double where() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(
            of: find.byKey(const ValueKey('kapy-talk-where')),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;
    expect(where(), 1);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-speed')));
    await tester.pumpAndSettle();
    final choice = find.byKey(const ValueKey('kapy-talk-speeds'));
    expect(choice, findsOneWidget);
    for (final label in ['0.75×', '1.25×', '1.5×', '2×']) {
      expect(
        find.descendant(of: choice, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(
      tester.getBottomLeft(choice).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('kapy-talk-speed'))).dy,
      ),
    );
    expect(where(), 0);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-speed-1.5')));
    await tester.pumpAndSettle();
    expect(choice, findsNothing);
    expect(where(), 1);
    expect(talk.speed, 1.5);
    expect(connection.sent.last, {'t': 'speed', 'speed': 1.5});
    expect(find.text('1.5×'), findsOneWidget);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('kapy-talk-speed'))),
      matchesSemantics(
        label: 'Speed',
        value: '1.5×',
        isButton: true,
        hasTapAction: true,
      ),
    );
    await talk.end();
  });

  testWidgets('paused, a tap carries on', (tester) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel());
    connection.say({'t': 'state', 'state': 'paused'});
    await tester.pump();
    // It carries on when the person speaks; the tap stays too.
    expect(find.text('Paused. Speak to carry on'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-resume')));
    expect(connection.sent.last, {'t': 'resume'});
    await talk.end();
  });

  testWidgets('a lost connection says Reconnecting while the talk rejoins', (
    tester,
  ) async {
    asDesktop();
    final never = Completer<TalkConnection>();
    var opened = 0;
    final talk = KapyTalk(
      connect: () => opened++ == 0 ? Future.value(connection) : never.future,
      audio: audio,
      host: _Host(),
      now: () => _now,
    );
    await talk.start();
    connection.say({
      't': 'ready',
      'usage': _usage,
      'talk': '0b7f5f2e-6a43-4d2c-9a3e-6f0d2c1a9b11',
    });
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel());
    connection.drop();
    await tester.pump();
    expect(find.text('Reconnecting'), findsOneWidget);
    expect(face(tester), CallFace.paused);
    expect(talk.stopped, isNull);
    await talk.end();
  });

  testWidgets('a microphone that sends nothing says Kapy can’t hear it', (
    tester,
  ) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel());
    connection.say({'t': 'state', 'state': 'listening'});
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('Kapy can’t hear your microphone'), findsOneWidget);
    expect(face(tester), CallFace.muted);
    audio.mic.add(Uint8List(640));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Listening'), findsOneWidget);
    await talk.end();
  });

  testWidgets('paused for a call, it says so, and a tap carries on', (
    tester,
  ) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel());
    talk.pauseForCall();
    await tester.pump();
    expect(find.text('Paused for your call'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-resume')));
    await tester.pump();
    expect(connection.sent.last, {'t': 'resume'});
    expect(find.text('Paused for your call'), findsNothing);
    await talk.end();
  });

  testWidgets('Type mutes the call and leaves the chat its place, the call '
      'going on over it; End says whether its words were kept', (tester) async {
    asDesktop();
    var talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    final ended = <bool>[];
    await pump(
      tester,
      ai,
      panel(),
      onTalkEnded: ({required saved}) => ended.add(saved),
    );
    await tester.tap(find.byKey(const ValueKey('kapy-talk-type')));
    await tester.pump();
    expect(ai.calls, contains('openTalkChat'));
    expect(talk.stopped, isNull);
    expect(talk.muted, isTrue);
    expect(connection.sent.last, {'t': 'mute', 'muted': true});
    expect(find.byKey(const ValueKey('kapy-talk-view')), findsNothing);
    expect(find.byKey(const ValueKey('kapy-ai-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-call-strip')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('kapy-call-show')));
    await tester.pump();
    expect(find.byKey(const ValueKey('kapy-talk-view')), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-call-strip')), findsNothing);
    await talk.end();

    connection = FakeConnection();
    talk = await started();
    ai
      ..talkShown = talk
      ..notifyListeners();
    await tester.pump();
    connection
      ..say({'t': 'final', 'turn': 1, 'text': 'Add milk'})
      ..say({'t': 'done', 'turn': 1, 'reply': 'Added.'});
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('kapy-talk-end')));
    await tester.pump();
    expect(ended, [true]);
    expect(connection.kinds, contains('end'));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('Pro’s talk time used up names no date, with no way to buy', (
    tester,
  ) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel());
    connection.say({
      't': 'end',
      'reason': 'used-up',
      // An old server's answer still carries the date: it goes unsaid.
      'usage': {
        ..._usage,
        'creditSeconds': 0,
        'resetsAt': '2027-01-01T00:00:00.000Z',
      },
    });
    await tester.pump();
    expect(find.text('Your talk time is used up'), findsOneWidget);
    expect(
      find.text('You can still type to Kapy, and your notes are all here.'),
      findsOneWidget,
    );
    expect(find.textContaining('More comes'), findsNothing);
    expect(find.textContaining('January'), findsNothing);
    expect(find.textContaining('month'), findsNothing);
    expect(find.byKey(const ValueKey('kapy-talk-end')), findsNothing);
    expect(find.text('Type instead'), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-talk-way-pro')), findsNothing);
    expect(find.byKey(const ValueKey('kapy-talk-way-addTime')), findsNothing);
    await talk.end();
  });

  Future<void> usedUp(WidgetTester tester) async {
    connection.say({
      't': 'end',
      'reason': 'used-up',
      'usage': {..._usage, 'creditSeconds': 0},
    });
    await tester.pump();
  }

  testWidgets('Pro used up where talk time is sold: Add talk time opens the '
      'sheet, and once bought time arrives a new talk starts', (tester) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)
      ..talkShown = talk
      ..talkAbout = 'arjun';
    final again = <String?>[];
    var sheets = 0;
    Future<bool> addTime() async {
      sheets++;
      return true;
    }

    await pump(tester, ai, panel(), onTalk: again.add, onAddTalkTime: addTime);
    await usedUp(tester);
    expect(find.text('Your talk time is used up'), findsOneWidget);
    expect(
      find.text(
        'Add talk time to keep talking. You can still type to Kapy, and your '
        'notes are all here.',
      ),
      findsOneWidget,
    );
    final add = find.byKey(const ValueKey('kapy-talk-way-addTime'));
    expect(
      find.descendant(of: add, matching: find.text('Add talk time')),
      findsOneWidget,
    );

    await tester.tap(add);
    await tester.pump();
    expect(sheets, 1);
    expect(again, ['arjun']);

    final nextConnection = FakeConnection();
    final next = KapyTalk(
      connect: () async => nextConnection,
      audio: FakeAudio(),
      host: _Host(),
      now: () => _now,
    );
    await next.start();
    nextConnection.say({'t': 'ready', 'usage': _usage});
    ai.talkShown = next;
    await pump(tester, ai, panel(), onTalk: again.add, onAddTalkTime: addTime);
    expect(find.text('Your talk time is used up'), findsNothing);
    expect(find.byKey(const ValueKey('kapy-talk-end')), findsOneWidget);
    await talk.end();
    await next.end();
  });

  testWidgets('at the largest text, Add talk time stays in view and what '
      'stopped the talk scrolls above it', (tester) async {
    tester.view.physicalSize = const Size(430, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    final controller = panel();
    var sheets = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(3.1),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: KapyAiPanel(
            kapyAi: ai,
            controller: controller,
            inSheet: true,
            noteOf: (_) => null,
            onOpenNote: (_) {},
            onManageAccounts: () {},
            onClose: controller.close,
            now: () => _now,
            onTalk: (_) {},
            addTalkTime: () => () async {
              sheets++;
              return false;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await usedUp(tester);
    expect(tester.takeException(), isNull);
    final add = find.byKey(const ValueKey('kapy-talk-way-addTime'));
    expect(add.hitTestable(), findsOneWidget);
    final button = tester.getRect(add);
    expect(button.top, greaterThanOrEqualTo(0));
    expect(button.bottom, lessThanOrEqualTo(700));
    expect(
      button.top,
      greaterThan(tester.getRect(find.text('Your talk time is used up')).top),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('kapy-talk-title'))).top,
      greaterThanOrEqualTo(0),
    );
    expect(
      find.descendant(
        of: find.byType(SingleChildScrollView),
        matching: find.text('Your talk time is used up'),
      ),
      findsOneWidget,
    );
    await tester.tap(add);
    await tester.pump();
    expect(sheets, 1);
    await talk.end();
  });

  testWidgets('Add talk time shows on an open panel as soon as talk time '
      'comes on sale, with no rebuild from outside', (tester) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    final offers = ValueNotifier<Future<bool> Function()?>(null);
    addTearDown(offers.dispose);
    var sheets = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(400, 800),
            disableAnimations: true,
          ),
          child: Scaffold(
            body: KapyAiPanel(
              kapyAi: ai,
              controller: panel(),
              noteOf: (_) => null,
              onOpenNote: (_) {},
              onManageAccounts: () {},
              onClose: () {},
              now: () => _now,
              onTalk: (_) {},
              addTalkTime: () => offers.value,
              talkTimeChanges: offers,
            ),
          ),
        ),
      ),
    );
    await usedUp(tester);
    final add = find.byKey(const ValueKey('kapy-talk-way-addTime'));
    expect(add, findsNothing);
    expect(
      find.text('You can still type to Kapy, and your notes are all here.'),
      findsOneWidget,
    );

    offers.value = () async {
      sheets++;
      return false;
    };
    await tester.pump();
    expect(add, findsOneWidget);
    expect(
      find.text(
        'Add talk time to keep talking. You can still type to Kapy, and your '
        'notes are all here.',
      ),
      findsOneWidget,
    );
    await tester.tap(add);
    await tester.pump();
    expect(sheets, 1);

    offers.value = null;
    await tester.pump();
    expect(add, findsNothing);
    await talk.end();
  });

  testWidgets('Add talk time closed without a purchase stays used up', (
    tester,
  ) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    final again = <String?>[];
    await pump(
      tester,
      ai,
      panel(),
      onTalk: again.add,
      onAddTalkTime: () async => false,
    );
    await usedUp(tester);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-way-addTime')));
    await tester.pump();
    expect(again, isEmpty);
    expect(find.text('Your talk time is used up'), findsOneWidget);
    await talk.end();
  });

  testWidgets('at the largest text on a phone, the call row and every '
      'stopped one fit', (tester) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel(), textScale: 3.1, width: 393, inSheet: true);
    expect(tester.takeException(), isNull, reason: 'the call row');
    await talk.end();
    for (final way in ['used-up', 'too-long', 'signed-out', 'busy', 'failed']) {
      connection = FakeConnection();
      final stopped = await started();
      await pump(
        tester,
        FakeKapyAi(pro: true)..talkShown = stopped,
        panel(),
        textScale: 3.1,
        width: 393,
        inSheet: true,
      );
      connection.say({'t': 'end', 'reason': way, 'usage': _usage});
      await tester.pump();
      expect(tester.takeException(), isNull, reason: way);
      expect(find.text('Type instead'), findsOneWidget, reason: way);
      // The way on stays in sight; only what stopped the talk scrolls.
      if (way != 'used-up') {
        final wayOn = find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'kapy-talk-way-',
              ),
        );
        expect(wayOn.hitTestable(), findsOneWidget, reason: way);
      }
    }
  });

  testWidgets('a microphone that is off says where to turn it on', (
    tester,
  ) async {
    asDesktop();
    audio.allow = false;
    final talk = await started(ready: false);
    final ai = FakeKapyAi(pro: true)..talkShown = talk;
    await pump(tester, ai, panel());
    expect(find.text('Kapy can’t hear you'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('kapy-talk-way-settings')),
      findsOneWidget,
    );
    await talk.end();
  });

  testWidgets('too long, Start a new talk starts one about the same note', (
    tester,
  ) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)
      ..talkShown = talk
      ..talkAbout = 'arjun';
    final again = <String?>[];
    await pump(tester, ai, panel(), onTalk: again.add);
    connection.say({'t': 'end', 'reason': 'too-long', 'usage': _usage});
    await tester.pump();
    expect(find.text('That talk ran as long as a talk can'), findsOneWidget);
    expect(find.text('Start a new talk'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-way-newTalk')));
    expect(again, ['arjun']);
    await talk.end();
  });

  testWidgets('lost, Try again starts a new talk about the same note', (
    tester,
  ) async {
    asDesktop();
    final talk = await started();
    final ai = FakeKapyAi(pro: true)
      ..talkShown = talk
      ..talkAbout = 'arjun';
    final again = <String?>[];
    await pump(tester, ai, panel(), onTalk: again.add);
    await connection.server.close();
    await tester.pump();
    expect(find.text('The talk was cut off'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-way-again')));
    expect(again, ['arjun']);
    await talk.end();
  });

  testWidgets('Talk sits in Ask’s slot while nothing is typed', (tester) async {
    asDesktop();
    final ai = FakeKapyAi(pro: true);
    final controller = KapyAiPanelController()..open(noteId: 'arjun');
    addTearDown(controller.dispose);
    final asked = <String?>[];
    await pump(tester, ai, controller, onTalk: asked.add);
    final talk = find.byKey(const ValueKey('kapy-talk'));
    expect(talk, findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-ai-send')), findsNothing);
    await tester.tap(talk);
    expect(asked, ['arjun']);

    await tester.enterText(find.byKey(const ValueKey('kapy-ai-field')), 'hi');
    await tester.pump();
    expect(talk, findsNothing);
    expect(find.byKey(const ValueKey('kapy-ai-send')), findsOneWidget);
  });

  testWidgets('without a way to talk, Ask keeps its slot', (tester) async {
    asDesktop();
    await pump(tester, FakeKapyAi(pro: true), panel());
    expect(find.byKey(const ValueKey('kapy-talk')), findsNothing);
    expect(find.byKey(const ValueKey('kapy-ai-send')), findsOneWidget);
  });

  testWidgets('a talk is a chat with a voice mark and its length', (
    tester,
  ) async {
    asDesktop();
    final chat = _talkChat(
      messages: [
        KapyMessage(
          id: 'q',
          role: KapyRole.user,
          text: 'What did I promise Arjun?',
          at: _now,
        ),
        KapyMessage(
          id: 'a',
          role: KapyRole.assistant,
          text: 'The pricing page by Friday.',
          at: _now.add(const Duration(minutes: 3, seconds: 20)),
          model: KapyModel.cloud,
          credits: 0,
        ),
      ],
    );
    final ai = FakeKapyAi(pro: true, chatList: [chat]);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: SizedBox(
            width: 380,
            height: 700,
            child: Column(
              children: [
                Expanded(
                  child: KapyAiChats(kapyAi: ai, now: _now, onOpened: () {}),
                ),
                Expanded(
                  child: KapyAiConversation(
                    kapyAi: ai,
                    chat: chat,
                    noteOf: (_) => null,
                    onOpenNote: (_) {},
                    onPickAnother: () {},
                    onManageAccounts: () {},
                    now: _now,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Talk · 3 min'), findsOneWidget);
    expect(find.text('Talked · 3 min'), findsOneWidget);
    // Talk time pays for a talk's answers, not credits.
    expect(find.textContaining('credit'), findsNothing);
    expect(find.text('Kapy AI Cloud'), findsOneWidget);
  });

  test('what stops a talk says what still works, with at most one way on', () {
    for (final stop in TalkStop.values) {
      final problem = kapyTalkProblem(stop, null);
      if (stop == TalkStop.ended || stop == TalkStop.replaced) {
        expect(problem, isNull);
        continue;
      }
      expect(problem!.title, isNotEmpty);
      expect(problem.line, isNotEmpty);
    }
  });

  test('Pro used up offers more only where talk time is sold', () {
    const usage = TalkUsage(usedSeconds: 0, quotaSeconds: 0, creditSeconds: 0);
    final sold = kapyTalkProblem(TalkStop.usedUp, usage, canAddTime: true)!;
    expect(sold.title, 'Your talk time is used up');
    expect(
      sold.line,
      'Add talk time to keep talking. You can still type to Kapy, and your '
      'notes are all here.',
    );
    expect(sold.way, KapyTalkWayOn.addTime);
    expect(kapyTalkWayLabel(KapyTalkWayOn.addTime), 'Add talk time');
    final notSold = kapyTalkProblem(TalkStop.usedUp, usage)!;
    expect(
      notSold.line,
      'You can still type to Kapy, and your notes are all here.',
    );
    expect(notSold.way, isNull);
    final trial = kapyTalkProblem(
      TalkStop.usedUp,
      const TalkUsage(
        usedSeconds: 600,
        quotaSeconds: 600,
        creditSeconds: 0,
        period: TalkPeriod.trial,
      ),
      canAddTime: true,
    )!;
    expect(trial.way, KapyTalkWayOn.pro);
  });

  test('a trial used up says what Pro brings only once the server sets it', () {
    TalkUsage trial(int proSeconds) => TalkUsage(
      usedSeconds: 600,
      quotaSeconds: 600,
      creditSeconds: 0,
      proSeconds: proSeconds,
      period: TalkPeriod.trial,
    );
    final set = kapyTalkProblem(TalkStop.usedUp, trial(10800))!;
    expect(set.title, 'Your trial’s talk time is used up');
    expect(
      set.line,
      'Pro comes with 3 h of talk time. You can still type to Kapy.',
    );
    expect(set.way, KapyTalkWayOn.pro);
    final unset = kapyTalkProblem(TalkStop.usedUp, trial(0))!;
    expect(unset.line, 'You can still type to Kapy.');
    expect(unset.way, KapyTalkWayOn.pro);
    for (final problem in [set, unset]) {
      expect('${problem.title} ${problem.line}', isNot(contains('month')));
    }
  });

  test(
    'on Free, talking says what Pro brings only once the server sets it',
    () {
      const ask =
          'Ask out loud, hear the answer and talk things through, with Kapy '
          'adding tasks as you go.';
      expect(kapyTalkProblem(TalkStop.proNeeded, null)!.line, ask);
      expect(
        kapyTalkProblem(TalkStop.proNeeded, null, proSeconds: 5400)!.line,
        '$ask Pro comes with 1 h 30 min of talk time.',
      );
      expect(
        kapyTalkProblem(
          TalkStop.proNeeded,
          const TalkUsage(
            usedSeconds: 0,
            quotaSeconds: 0,
            creditSeconds: 0,
            proSeconds: 1800,
          ),
        )!.line,
        '$ask Pro comes with 30 min of talk time.',
      );
    },
  );

  for (final (pro, said) in [
    (10800, 'Pro comes with 3 h of talk time.'),
    (0, null),
  ]) {
    testWidgets('talking on Free says what Pro brings: $pro seconds', (
      tester,
    ) async {
      asDesktop();
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showKapyTalkPro(context, proSeconds: pro),
              child: const Text('Talk'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Talk'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kapy-talk-pro')), findsOneWidget);
      expect(find.text('Talking with Kapy comes with Pro'), findsOneWidget);
      expect(
        find.textContaining('Pro comes with'),
        said == null ? findsNothing : findsOneWidget,
      );
      if (said != null) expect(find.textContaining(said), findsOneWidget);
      expect(find.textContaining('month'), findsNothing);
    });
  }
}
