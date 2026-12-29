import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/posts.dart';
import 'package:kapy_notes/ai/recording_translation.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/speech/languages.dart';
import 'package:kapy_notes/speech/summarizer.dart' show RewriteQuestion;
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_picker.dart';
import 'package:kapy_notes/ui/voice_note_ask.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart' show kapyAiPanelWidth;
import 'package:kapy_notes/ui/voice_note_dialog.dart';
import 'package:kapy_notes/ui/window_pane.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_fakes.dart' show MemoryStore;
import '../fake_kapy_ai.dart';
import '../kapy_icon_finder.dart';
import '../test_fonts.dart';

const _hash = 'pricing-call';
const _link = KapyRecordingRef(noteId: 'note-1', hash: _hash);

NoteVoiceRef _recording({
  bool transcribed = true,
  String lang = 'en',
}) => NoteVoiceRef(
  offset: 0,
  hash: _hash,
  key: Uint8List(32),
  bytes: 2048,
  durationMs: 123000,
  peaks: Uint8List.fromList(List.filled(100, 128)),
  transcript: transcribed
      ? VoiceTranscript(
          lang: lang,
          engine: 'test',
          at: 1,
          speakers: const {0: 'Me', 1: 'Arjun'},
          segments: const [
            TranscriptSegment(
              s: 0,
              e: 4000,
              t: 'Thanks for jumping on before Friday.',
              speaker: 0,
            ),
            TranscriptSegment(
              s: 8000,
              e: 14000,
              t: 'The annual plan goes first, with the monthly price underneath.',
              speaker: 1,
            ),
            TranscriptSegment(
              s: 38000,
              e: 44000,
              t: 'Can billing split the first invoice across two months?',
              speaker: 1,
            ),
          ],
        )
      : null,
  summary: VoiceSummary(
    engine: 'test',
    at: 1,
    title: 'Pricing page plan',
    points: const ['Show the annual plan first.'],
  ),
);

KapyChat _chat(
  String id,
  String question, {
  String? answer,
  KapyModel model = KapyModel.cloud,
  Duration? readTo,
  KapyRecordingRef? recording = _link,
  int minute = 42,
}) {
  final at = DateTime(2026, 11, 19, 10, minute);
  return KapyChat(
    id: id,
    title: question,
    createdAt: at,
    updatedAt: at,
    model: model,
    recording: recording,
    messages: [
      KapyMessage(id: '$id-q', role: KapyRole.user, text: question, at: at),
      if (answer != null)
        KapyMessage(
          id: '$id-a',
          role: KapyRole.assistant,
          text: answer,
          at: at,
          model: model,
          readTo: readTo,
        ),
    ],
  );
}

/// The window itself, so what it decides about Ask is under test too.
Widget _window(
  FakeKapyAi ai, {
  NoteVoiceRef? ref,
  bool hidden = false,
  bool asSheet = false,
  VoiceChipState state = VoiceChipState.done,
  void Function(String text)? onInsert,
  Future<String> Function(String instruction, {String? post})? onRewrite,
  void Function(NoteVoiceRef next)? onChanged,
  RecentLanguages? recents,
  Future<void> Function()? onUpgrade,
}) => MaterialApp(
  theme: KapyTheme.dark(),
  // As in the app, where the window is a route of its own, nothing around
  // it makes room for the keyboard.
  home: Scaffold(
    resizeToAvoidBottomInset: false,
    body: _inPanel(
      asSheet,
      VoiceNoteView(
        ref: ref ?? _recording(),
        state: state,
        asSheet: asSheet,
        actions: VoiceNoteActions(
          onInsert: onInsert,
          onRewrite: onRewrite,
          onChanged: onChanged,
          ask: VoiceAskActions(
            kapyAi: ai,
            noteId: _link.noteId,
            hidden: hidden,
            onManageAccounts: () => ai.calls.add('manageAccounts'),
            onSignIn: () => ai.calls.add('signIn'),
            onUpgrade: onUpgrade ?? () async => ai.calls.add('upgrade'),
            recents: recents,
          ),
        ),
      ),
    ),
  ),
);

/// On a computer the recording is in the panel beside the note, as wide as
/// its pane; a sheet takes the screen.
Widget _inPanel(bool asSheet, Widget view) => asSheet
    ? view
    : Center(
        child: SizedBox(
          width: kapyAiPanelWidth - WindowPane.inset,
          height: 640,
          child: view,
        ),
      );

/// A starter, scrolled into the panel's row first, as a person does.
Future<void> _tapStarter(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
}

/// The window at its own size, with room around it.
Future<void> _show(WidgetTester tester, Widget window) async {
  tester.view
    ..physicalSize = const Size(1000, 1000)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(window);
}

final _drawer = find.byKey(const ValueKey('voice-ask-drawer'));
final _earlier = find.byKey(const ValueKey('voice-ask-earlier'));

String _hint(WidgetTester tester) => tester
    .widget<TextField>(find.byKey(const ValueKey('voice-ask-field')))
    .decoration!
    .hintText!;

/// Hands the question just asked its answer.
void _answer(FakeKapyAi ai, String text, {Duration? readTo, KapyEnd? end}) {
  final asked = ai.current!;
  final answered = KapyChat(
    id: asked.id,
    title: asked.title,
    createdAt: asked.createdAt,
    updatedAt: asked.updatedAt,
    model: asked.model,
    recording: asked.recording,
    messages: [
      ...asked.messages,
      KapyMessage(
        id: '${asked.id}-a${asked.messages.length}',
        role: KapyRole.assistant,
        text: text,
        at: asked.updatedAt,
        model: KapyModel.cloud,
        readTo: readTo,
        end: end,
      ),
    ],
  );
  ai.set(
    current: answered,
    chats: [answered, ...ai.chats.where((c) => c.id != asked.id)],
    answering: false,
  );
}

const _cited =
    'Arjun wants the annual plan first with the monthly price underneath. '
    'He also asked billing to split the first invoice across two months.';

void main() {
  setUpAll(() async {
    await loadTestFonts();
  });

  testWidgets('the row of starters sits in its fade, and scrolls to its last '
      'one', (tester) async {
    await _show(
      tester,
      _window(FakeKapyAi(pro: true), onRewrite: (_, {post}) async => ''),
    );
    // The fade comes in the frame after the row first measures itself.
    await tester.pump();
    final starters = find.byKey(const ValueKey('voice-ask-starters'));
    expect(
      find.ancestor(of: starters, matching: find.byType(ShaderMask)),
      findsOneWidget,
    );
    final shown = tester.getRect(starters);
    await tester.dragUntilVisible(
      find.text('Your own words…'),
      starters,
      const Offset(-120, 0),
    );
    await tester.drag(starters, const Offset(-3000, 0));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.text('Your own words…')).right,
      lessThanOrEqualTo(shown.right),
      reason: 'the last one is in view at the end of the row',
    );
  });

  group('with a mouse', () {
    final starters = find.byKey(const ValueKey('voice-ask-starters'));

    void onDesktop(WidgetTester tester) {
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    }

    Future<TestGesture> mouse(WidgetTester tester, Finder at) async {
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: tester.getCenter(at));
      addTearDown(gesture.removePointer);
      return gesture;
    }

    double left(WidgetTester tester, String label) =>
        tester.getTopLeft(find.text(label)).dx;

    testWidgets('the starters drag and wheel-scroll sideways', (tester) async {
      onDesktop(tester);
      await _show(
        tester,
        _window(FakeKapyAi(pro: true), onRewrite: (_, {post}) async => ''),
      );
      final first = left(tester, 'What did we decide?');
      final gesture = await mouse(tester, starters);
      await gesture.down(tester.getCenter(starters));
      await gesture.moveBy(const Offset(-90, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      final dragged = left(tester, 'What did we decide?');
      expect(dragged, lessThanOrEqualTo(first - 90));

      final wheel = TestPointer(7, PointerDeviceKind.mouse, 7);
      await tester.sendEventToBinding(wheel.hover(tester.getCenter(starters)));
      await tester.sendEventToBinding(wheel.scroll(const Offset(0, 60)));
      await tester.pumpAndSettle();
      expect(left(tester, 'What did we decide?'), dragged - 60);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('a drag asks nothing, and a click that wanders a few pixels '
        'asks', (tester) async {
      onDesktop(tester);
      final ai = FakeKapyAi(pro: true);
      await _show(tester, _window(ai));
      final question = find.text('What did we decide?');
      final gesture = await mouse(tester, question);
      await gesture.down(tester.getCenter(question));
      await gesture.moveBy(const Offset(-8, 0));
      await gesture.moveBy(const Offset(-30, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(ai.calls, isEmpty, reason: 'a drag is not a click');

      final next = find.text('What are the next steps?');
      await gesture.down(tester.getCenter(next));
      await gesture.moveBy(const Offset(3, -2));
      await gesture.up();
      await tester.pump();
      expect(ai.calls, [
        'newChat',
        startsWith('askRecording:What are the next steps?'),
      ]);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets("Translate's chevron still opens the languages", (
      tester,
    ) async {
      onDesktop(tester);
      final ai = FakeKapyAi(
        pro: true,
        chatList: [_chat('c1', 'What did we decide?', answer: 'Annual.')],
      );
      await _show(tester, _window(ai, ref: _recording(lang: 'hi')));
      final chevron = find.byKey(const ValueKey('voice-ask-translate-more'));
      await tester.ensureVisible(chevron);
      await tester.pumpAndSettle();
      final gesture = await mouse(tester, chevron);
      await gesture.down(tester.getCenter(chevron));
      await gesture.moveBy(const Offset(2, 1));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('voice-translate-picker')),
        findsOneWidget,
      );
      expect(ai.calls, isNot(contains(startsWith('askRecording'))));
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('tabbing on reaches the last starter, scrolling it into view', (
      tester,
    ) async {
      onDesktop(tester);
      await _show(
        tester,
        _window(FakeKapyAi(pro: true), onRewrite: (_, {post}) async => ''),
      );
      final row = tester.getRect(starters);
      final last = find.text('Your own words…');
      for (var i = 0; i < 12 && tester.getRect(last).right > row.right; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(tester.getRect(last).right, lessThanOrEqualTo(row.right));
    }, variant: TargetPlatformVariant.desktop());
  });

  testWidgets('a starter asks about this recording in a chat of its own', (
    tester,
  ) async {
    final ai = FakeKapyAi(pro: true);
    await _show(tester, _window(ai));
    expect(_hint(tester), 'Ask about this recording');
    expect(find.text('What did we decide?'), findsOneWidget);
    expect(find.text('What are the next steps?'), findsOneWidget);
    expect(find.text('What did Arjun ask for?'), findsOneWidget);
    expect(_earlier, findsNothing, reason: 'nothing asked yet');
    expect(_drawer, findsNothing);

    await _tapStarter(tester, 'What did Arjun ask for?');
    ai.set(answering: true);
    await tester.pump();
    expect(ai.calls, [
      'newChat',
      'askRecording:What did Arjun ask for?:$_hash',
    ]);
    expect(_drawer, findsOneWidget);
    expect(
      find.descendant(
        of: _drawer,
        matching: find.text('What did Arjun ask for?'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('voice-ask-thinking')), findsOneWidget);
    expect(_hint(tester), 'Ask a follow-up…');
    expect(find.text('What are the next steps?'), findsNothing);

    // A follow-up goes on the same chat.
    _answer(ai, 'The annual plan first.');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('voice-ask-field')),
      'And?',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('voice-ask-send')));
    await tester.pump();
    expect(ai.calls.last, 'askRecording:And?:$_hash');
    expect(ai.calls.where((call) => call == 'newChat'), hasLength(1));
    expect(ai.chats, hasLength(1));
  });

  testWidgets(
    'an answer plays its moments, edges and shows the lines it drew on, and inserts or copies',
    (tester) async {
      final ai = FakeKapyAi(pro: true);
      String? inserted;
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _show(tester, _window(ai, onInsert: (text) => inserted = text));
      expect(find.text('Show the annual plan first.'), findsOneWidget);

      await _tapStarter(tester, 'What did Arjun ask for?');
      _answer(ai, _cited);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('voice-ask-moment-8000')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('voice-ask-moment-38000')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('voice-ask-moment-0')), findsNothing);
      final moment = find.byKey(const ValueKey('voice-ask-moment-8000'));
      expect(
        tester
            .widget<Material>(
              find.ancestor(of: moment, matching: find.byType(Material)).first,
            )
            .color,
        tester
            .element(moment)
            .palette
            .accent
            .withValues(alpha: KapyTheme.tintChip),
        reason: "a moment's tint keeps its time at 4.5:1",
      );
      expect(
        find.descendant(of: _drawer, matching: find.text('Kapy AI Cloud')),
        findsOneWidget,
      );
      expect(find.text(' · Read the whole transcript'), findsOneWidget);
      // On a computer the window turns to the transcript, at the lines.
      expect(find.text('Show the annual plan first.'), findsNothing);
      expect(
        find.text('Can billing split the first invoice across two months?'),
        findsOneWidget,
      );
      final edged = tester
          .widgetList<Container>(find.byType(Container))
          .where(
            (box) =>
                box.decoration is BoxDecoration &&
                (box.decoration! as BoxDecoration).border is Border &&
                ((box.decoration! as BoxDecoration).border! as Border)
                        .left
                        .width ==
                    2,
          );
      expect(edged, hasLength(2));

      await tester.tap(find.byKey(const ValueKey('voice-ask-copy')));
      await tester.pump();
      expect(copied, [_cited]);

      await tester.tap(find.byKey(const ValueKey('voice-ask-insert')));
      await tester.pumpAndSettle();
      expect(inserted, _cited);
    },
  );

  testWidgets('an answer stopped part way shows and copies as finished', (
    tester,
  ) async {
    final ai = FakeKapyAi(pro: true);
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _show(tester, _window(ai));
    await _tapStarter(tester, 'What did Arjun ask for?');
    _answer(ai, 'Arjun asked for the **annual pl', end: KapyEnd.stopped);
    await tester.pumpAndSettle();

    expect(find.textContaining('**'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('voice-ask-copy')));
    await tester.pump();
    expect(copied, ['Arjun asked for the **annual pl**']);
  });

  testWidgets('an answer that read part of a long recording says how much', (
    tester,
  ) async {
    final ai = FakeKapyAi();
    await _show(tester, _window(ai));
    await tester.tap(find.text('What did we decide?'));
    _answer(
      ai,
      'Annual first.',
      readTo: const Duration(minutes: 1, seconds: 5),
    );
    await tester.pumpAndSettle();
    expect(find.text(' · Read the first 1 minute of 3'), findsOneWidget);
  });

  testWidgets('the model under an answer picks another, which answers again', (
    tester,
  ) async {
    final ai = FakeKapyAi(pro: true);
    await _show(tester, _window(ai));
    await tester.tap(find.text('What did we decide?'));
    _answer(ai, 'Annual first.');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('voice-ask-model')));
    await tester.pumpAndSettle();
    final picker = find.byType(KapyAiPicker);
    expect(picker, findsOneWidget);
    tester.widget<KapyAiPicker>(picker).onPick(FakeKapyAi.appleIntelligence);
    await tester.pumpAndSettle();
    expect(ai.calls.last, 'answerWith:apple');
    expect(picker, findsNothing);
  });

  testWidgets('on Free, Kapy AI Cloud under an answer opens the page that '
      'sells Pro, and answers again with Cloud once it is bought there '
      '(KAP-976)', (tester) async {
    final ai = FakeKapyAi();
    var opened = 0;
    await _show(
      tester,
      _window(
        ai,
        onUpgrade: () async {
          opened++;
          ai.pro = true;
        },
      ),
    );
    await tester.tap(find.text('What did we decide?'));
    _answer(ai, 'Annual first.');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('voice-ask-model')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kapy-ai-model-cloud-cloud')));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(find.byType(KapyAiPicker), findsNothing);
    expect(ai.calls.last, 'answerWith:cloud');
  });

  testWidgets(
    'on a sheet the answer\'s model has its own line, and Earlier its label',
    (tester) async {
      final ai = FakeKapyAi(pro: true);
      await _show(tester, _window(ai, asSheet: true, onInsert: (_) {}));
      await tester.tap(find.text('What did we decide?'));
      _answer(ai, 'Annual first.');
      await tester.pumpAndSettle();
      final model = tester.getRect(
        find.byKey(const ValueKey('voice-ask-model')),
      );
      final insert = tester.getRect(
        find.byKey(const ValueKey('voice-ask-insert')),
      );
      expect(model.top, greaterThanOrEqualTo(insert.bottom));
      expect(model.height, greaterThanOrEqualTo(44));
      expect(find.text(' · Read the whole transcript'), findsOneWidget);
      final earlier = find.descendant(of: _drawer, matching: _earlier);
      expect(
        find.descendant(of: earlier, matching: find.text('Earlier')),
        findsOneWidget,
      );
      expect(tester.getSize(earlier).height, greaterThanOrEqualTo(44));
    },
  );

  group('every hold is Kapy AI\'s own card', () {
    Future<FakeKapyAi> held(WidgetTester tester, KapyPending pending) async {
      final ai = FakeKapyAi(pro: true);
      await _show(tester, _window(ai));
      await tester.tap(find.text('What did we decide?'));
      ai.set(pending: pending);
      await tester.pumpAndSettle();
      return ai;
    }

    testWidgets('before the first answer', (tester) async {
      final ai = await held(tester, const KapyCloudConsent(recording: true));
      expect(find.text('Before the first answer'), findsOneWidget);
      expect(
        find.text(
          'Kapy AI sends your question and this transcript through Kapy '
          'cloud, where an AI service answers it. Kapy keeps nothing, and it '
          'is never used to train AI.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Hidden notes'), findsNothing);
      await tester.tap(find.text('Go ahead'));
      await tester.pump();
      expect(ai.calls.last, 'proceed');
    });

    testWidgets('no Pro', (tester) async {
      final ai = await held(
        tester,
        const KapyCloudLocked(signIn: false, upgrade: true),
      );
      expect(find.text('Kapy AI Cloud is part of Pro'), findsOneWidget);
      await tester.tap(find.text('Upgrade'));
      await tester.pump();
      expect(ai.calls.last, 'upgrade');
    });

    testWidgets('signed out', (tester) async {
      final ai = await held(
        tester,
        const KapyCloudLocked(signIn: true, upgrade: false),
      );
      expect(find.text('Sign in to use Kapy AI Cloud'), findsOneWidget);
      await tester.tap(find.text('Sign in'));
      await tester.pump();
      expect(ai.calls.last, 'signIn');
    });

    testWidgets('offline', (tester) async {
      final ai = await held(
        tester,
        const KapyOffline(fallback: FakeKapyAi.appleIntelligence),
      );
      expect(find.text('You’re offline'), findsOneWidget);
      await tester.tap(find.text('Use Apple Intelligence'));
      await tester.pump();
      expect(ai.calls.last, 'answerWith:apple');
    });

    testWidgets('out of answers', (tester) async {
      await held(tester, KapyLimitReached(resetsAt: DateTime(2026, 12, 1)));
      expect(
        find.textContaining('No credits left until 1 Dec'),
        findsOneWidget,
      );
    });

    testWidgets('a hidden note or a missing transcript', (tester) async {
      await held(
        tester,
        const KapyFailed(
          "Kapy AI doesn't read voice notes in Hidden Notes.",
          retry: false,
        ),
      );
      expect(
        find.text("Kapy AI doesn't read voice notes in Hidden Notes."),
        findsOneWidget,
      );
    });
  });

  group('the drawer at its tallest', () {
    // Nothing the call said, so the answer cites no moment and the window
    // stays on the tab it was on.
    final long = List.filled(
      150,
      'Nothing in this answer was said in the call.',
    ).join(' ');
    Finder private(String type) => find.byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == type,
    );
    final speakerBar = private('_SpeakerBar');
    final switchRow = private('_SwitchRow');

    /// Opens a long answer from Earlier, so the drawer is as tall as it goes.
    Future<void> openLong(WidgetTester tester) async {
      await tester.tap(_earlier);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('voice-ask-earlier-c1')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: _drawer, matching: find.text(long)),
        findsOneWidget,
      );
    }

    for (final asSheet in [false, true]) {
      testWidgets(
        'leaves the speakers row whole and tappable on the transcript${asSheet ? ', on a phone' : ''}',
        (tester) async {
          if (asSheet) {
            tester.view
              ..physicalSize = const Size(390, 844)
              ..devicePixelRatio = 1;
            addTearDown(tester.view.reset);
          }
          final ai = FakeKapyAi(
            chatList: [_chat('c1', 'What did we decide?', answer: long)],
          );
          final window = _window(ai, asSheet: asSheet, onChanged: (_) {});
          if (asSheet) {
            await tester.pumpWidget(window);
          } else {
            await _show(tester, window);
          }
          await tester.tap(find.text('Transcript'));
          await tester.pumpAndSettle();
          final before = tester.getRect(speakerBar);

          await openLong(tester);
          expect(tester.getRect(speakerBar), before, reason: 'nothing moves');
          expect(
            tester.getRect(_drawer).top,
            before.bottom + 8,
            reason: 'a solid band below the row, then the drawer',
          );
          expect(
            find
                .descendant(of: speakerBar, matching: find.text('Arjun'))
                .hitTestable(),
            findsOneWidget,
          );
          await tester.tap(
            find.descendant(of: speakerBar, matching: find.text('Arjun')),
          );
          await tester.pumpAndSettle();
          expect(find.byType(TextField), findsWidgets, reason: 'rename opens');
        },
      );
    }

    testWidgets('stops a solid band below the tabs on the summary', (
      tester,
    ) async {
      final ai = FakeKapyAi(
        chatList: [_chat('c1', 'What did we decide?', answer: long)],
      );
      await _show(tester, _window(ai));
      final tabs = tester.getRect(switchRow);
      await openLong(tester);
      expect(tester.getRect(switchRow), tabs, reason: 'nothing moves');
      expect(tester.getRect(_drawer).top, tabs.bottom + 8);
      expect(
        find.text('Show the annual plan first.').hitTestable(),
        findsNothing,
        reason: 'no point shows above the drawer',
      );
      final fade = find.byWidgetPredicate(
        (widget) => widget is OverflowBox && widget.maxHeight == 24,
      );
      final shown = tester.getRect(
        find.ancestor(of: fade, matching: find.byType(ClipRect)).first,
      );
      final band = find.descendant(
        of: fade,
        matching: find.byType(DecoratedBox),
      );
      expect(shown.height, 8);
      expect(tester.getRect(band).bottom, shown.bottom);
      final gradient =
          (tester.widget<DecoratedBox>(band).decoration as BoxDecoration)
                  .gradient!
              as LinearGradient;
      expect(gradient.stops!.last, lessThanOrEqualTo(2 / 3), reason: 'solid');
    });
  });

  group('Earlier', () {
    final past = [
      _chat('c2', 'When is the page due?', answer: 'Friday.', minute: 29),
      _chat(
        'other',
        'Lisbon?',
        answer: 'Flights.',
        recording: const KapyRecordingRef(noteId: 'note-1', hash: 'another'),
      ),
      _chat(
        'c1',
        'What did Arjun ask for?',
        answer: 'Three things.',
        minute: 42,
      ),
    ];

    testWidgets(
      'lists this recording\'s questions, and opens one in the drawer',
      (tester) async {
        final ai = FakeKapyAi(chatList: past);
        await _show(tester, _window(ai));
        expect(find.text('Earlier'), findsOneWidget);
        await tester.tap(_earlier);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('voice-ask-earlier-c2')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('voice-ask-earlier-c1')),
          findsOneWidget,
        );
        expect(find.text('Lisbon?'), findsNothing);
        expect(find.text('Friday.'), findsOneWidget);
        expect(_hint(tester), 'Ask about this recording');

        await tester.tap(find.text('When is the page due?'));
        await tester.pumpAndSettle();
        expect(ai.calls.last, 'openChat:c2');
        expect(
          find.descendant(of: _drawer, matching: find.text('Friday.')),
          findsOneWidget,
        );
        // The drawer's own Earlier goes back to the list; the chevron folds it.
        await tester.tap(find.descendant(of: _drawer, matching: _earlier));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('voice-ask-earlier-c1')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('voice-ask-fold')));
        await tester.pumpAndSettle();
        expect(_drawer, findsNothing);
        expect(find.text('What did we decide?'), findsOneWidget);
      },
    );

    testWidgets('on a sheet it is the clock alone, with a 44 pt target', (
      tester,
    ) async {
      final ai = FakeKapyAi(chatList: past);
      await _show(tester, _window(ai, asSheet: true));
      expect(find.text('Earlier'), findsNothing);
      expect(tester.getSize(_earlier), const Size(44, 44));
      expect(find.byTooltip('Earlier'), findsOneWidget);
      expect(find.bySemanticsLabel('Earlier'), findsOneWidget);
    });
  });

  testWidgets('on a sheet the keyboard lifts the bar above it', (tester) async {
    await _show(tester, _window(FakeKapyAi(), asSheet: true));
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    final bar = tester.getRect(find.byKey(const ValueKey('voice-ask-field')));
    expect(bar.bottom, lessThan(1000 - 320));
    expect(find.text('What did we decide?'), findsOneWidget);
  });

  testWidgets('closing the window gives the panel its chat back', (
    tester,
  ) async {
    final open = _chat(
      'panel',
      'Trip budget?',
      answer: 'Two.',
      recording: null,
    );
    final ai = FakeKapyAi(chatList: [open])..set(current: open);
    await _show(tester, _window(ai));
    await tester.tap(find.text('What did we decide?'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(ai.calls.last, 'openChat:panel');
  });

  group('posts', () {
    late List<({String instruction, String? post})> asked;
    late NoteVoiceRef? saved;
    var written = 0;

    Future<String> write(String instruction, {String? post}) async {
      asked.add((instruction: instruction, post: post));
      written++;
      // Words a post may hold from any recording: no name, number or
      // feeling the check would mark as not in it.
      return const [
        "Now it's done.",
        "Now it's said.",
        "Now it's over.",
      ][(written - 1) % 3];
    }

    setUp(() {
      asked = [];
      saved = null;
      written = 0;
    });

    double left(WidgetTester tester, String label) =>
        tester.getTopLeft(find.text(label)).dx;
    final networks = find.byKey(const ValueKey('post-networks'));
    Finder network(String wire) => find.byKey(ValueKey('post-network-$wire'));

    testWidgets('one Make a post sits among the questions, without a cost', (
      tester,
    ) async {
      await _show(tester, _window(FakeKapyAi(), onRewrite: write));
      final labels = [
        'What did we decide?',
        'Make a post',
        'What are the next steps?',
        'What did Arjun ask for?',
        'Your own words…',
      ];
      for (var i = 1; i < labels.length; i++) {
        await tester.dragUntilVisible(
          find.text(labels[i]),
          find.byKey(const ValueKey('voice-ask-starters')),
          const Offset(-120, 0),
        );
        expect(
          left(tester, labels[i]),
          greaterThan(left(tester, labels[i - 1])),
          reason: labels[i],
        );
      }
      expect(find.text('Make a post'), findsOneWidget);
      expect(find.textContaining('credit'), findsNothing);
      expect(find.text('Create X post'), findsNothing);
      expect(find.text('Create LinkedIn post'), findsNothing);
    });

    testWidgets(
      'Make a post writes one for the last network, by the post rules, and '
      'keeps it in the drawer, where it can be tried again or removed',
      (tester) async {
        final ai = FakeKapyAi()..network = PostNetwork.threads;
        await _show(
          tester,
          _window(
            ai,
            onRewrite: write,
            onChanged: (next) => saved = next,
            onInsert: (_) {},
          ),
        );
        await tester.tap(find.text('Make a post'));
        await tester.pumpAndSettle();
        expect(asked.single.post, 'threads');
        expect(
          find.descendant(of: _drawer, matching: find.text('Post for Threads')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _drawer,
            matching: find.byKey(const ValueKey('post-mark-threads')),
          ),
          findsWidgets,
        );
        expect(find.text("Now it's done."), findsOneWidget);
        expect(find.text('14 of 500 characters'), findsOneWidget);
        expect(saved!.takes.single.kind, VoiceTakeKind.threads);
        expect(networks, findsOneWidget);
        for (final key in [
          'post-open',
          'voice-ask-copy',
          'voice-ask-again',
          'voice-ask-post-more',
        ]) {
          expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
        }
        expect(find.text('Open Threads'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('post-open-line')),
          findsOneWidget,
          reason: 'the line under the buttons says what Open does',
        );
        expect(find.byKey(const ValueKey('voice-ask-insert')), findsNothing);
        expect(find.byKey(const ValueKey('voice-ask-remove')), findsNothing);
        Rect at(String key) => tester.getRect(find.byKey(ValueKey(key)));
        expect(
          at('voice-ask-copy').left - at('post-open').right,
          lessThan(16),
          reason: 'Copy stands beside the main button, quiet',
        );
        expect(
          at('voice-ask-again').left - at('voice-ask-copy').right,
          lessThan(16),
          reason: 'Try again sits with Copy',
        );
        expect(
          at('voice-ask-post-more').left - at('voice-ask-again').right,
          greaterThan(100),
          reason: 'More, with Insert into note and Remove, stands apart',
        );
        expect(_hint(tester), 'Ask about this recording');

        await tester.tap(find.byKey(const ValueKey('voice-ask-again')));
        await tester.pumpAndSettle();
        expect(asked, hasLength(2));
        expect(asked.last, asked.first, reason: 'the same network');
        expect(find.text("Now it's said."), findsOneWidget);
        expect(saved!.takes, hasLength(2));

        await tester.tap(find.byKey(const ValueKey('voice-ask-post-more')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('voice-ask-post-insert')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('voice-ask-post-remove')));
        await tester.pumpAndSettle();
        expect(saved!.takes.single.text, "Now it's done.");
        expect(_drawer, findsNothing);
      },
    );

    testWidgets(
      'another network writes a new post; one written already comes back '
      'without writing again',
      (tester) async {
        await _show(
          tester,
          _window(
            FakeKapyAi(),
            onRewrite: write,
            onChanged: (next) => saved = next,
          ),
        );
        await tester.tap(find.text('Make a post'));
        await tester.pumpAndSettle();
        expect(asked.single.post, 'linkedin');
        expect(saved!.takes.single.kind, VoiceTakeKind.linkedin);
        expect(find.byKey(const ValueKey('post-size')), findsNothing);

        await tester.tap(network('x'));
        await tester.pumpAndSettle();
        expect(asked.last.post, 'x');
        expect(find.text('Post for X'), findsOneWidget);
        expect(find.text("Now it's said."), findsOneWidget);
        expect(find.text('14 of 280 characters'), findsOneWidget);
        expect(saved!.takes.last.kind, VoiceTakeKind.x);

        await tester.tap(network('linkedin'));
        await tester.pumpAndSettle();
        expect(asked, hasLength(2), reason: 'LinkedIn was written already');
        expect(find.text("Now it's done."), findsOneWidget);

        await tester.tap(network('instagram'));
        await tester.pumpAndSettle();
        expect(asked.last.post, 'instagram');
        expect(find.text('Instagram caption'), findsWidgets);
        final instagram = saved!.takes.last;
        expect(instagram.kind, VoiceTakeKind.instagram);
        expect(instagram.toJson()['kind'], 'custom');
        expect(instagram.toJson()['instruction'], instagramTakeMarker);
        expect(saved!.takes, hasLength(3));
      },
    );

    testWidgets(
      'a recording too thin to post asks one question, kept nowhere',
      (tester) async {
        await _show(
          tester,
          _window(
            FakeKapyAi(),
            onRewrite: (instruction, {post}) async =>
                throw const RewriteQuestion('What were the calls about?'),
            onChanged: (next) => saved = next,
          ),
        );
        await tester.tap(find.text('Make a post'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('voice-ask-post-question')),
          findsOneWidget,
        );
        expect(find.text('What were the calls about?'), findsOneWidget);
        expect(find.byKey(const ValueKey('voice-ask-again')), findsNothing);
        expect(find.text('Try again'), findsNothing);
        expect(saved, isNull);
      },
    );

    testWidgets('a sentence the recording never said is marked, not dropped', (
      tester,
    ) async {
      const said = 'Thanks for jumping on before Friday.';
      const added = 'We raised a big funding round from investors today.';
      await _show(
        tester,
        _window(
          FakeKapyAi(),
          onRewrite: (instruction, {post}) async => '$said $added',
        ),
      );
      await tester.tap(find.text('Make a post'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('post-not-in-note')), findsOneWidget);
      expect(find.text('Not in your note'), findsOneWidget);
      final shown = tester
          .widget<Text>(find.byKey(const ValueKey('post-text')))
          .semanticsLabel!;
      expect(shown, contains(said));
      expect(shown, contains(added));
    });

    testWidgets('Your own words… takes the instruction from the bar', (
      tester,
    ) async {
      await _show(
        tester,
        _window(
          FakeKapyAi(),
          onRewrite: write,
          onChanged: (next) => saved = next,
        ),
      );
      await tester.dragUntilVisible(
        find.text('Your own words…'),
        find.byKey(const ValueKey('voice-ask-starters')),
        const Offset(-120, 0),
      );
      await tester.ensureVisible(find.text('Your own words…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Your own words…'));
      await tester.pumpAndSettle();
      expect(_hint(tester), 'What should it create?');
      final ownWords = find.byKey(const ValueKey('voice-ask-own-words'));
      expect(ownWords, findsOneWidget);
      expect(
        (tester.widget<Container>(ownWords).decoration! as BoxDecoration).color,
        tester
            .element(ownWords)
            .palette
            .accent
            .withValues(alpha: KapyTheme.tintChip),
        reason: 'its tint keeps Your own words at 4.5:1',
      );

      await tester.tap(find.byTooltip('Ask a question instead'));
      await tester.pumpAndSettle();
      expect(_hint(tester), 'Ask about this recording');
      expect(find.text('What did we decide?'), findsOneWidget);

      await tester.dragUntilVisible(
        find.text('Your own words…'),
        find.byKey(const ValueKey('voice-ask-starters')),
        const Offset(-120, 0),
      );
      await tester.ensureVisible(find.text('Your own words…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Your own words…'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('voice-ask-field')),
        'A two-line update for the team',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('voice-ask-send')));
      await tester.pumpAndSettle();
      expect(asked.single.instruction, 'A two-line update for the team');
      expect(asked.single.post, isNull, reason: 'an instruction, not a post');
      expect(saved!.takes.single.instruction, 'A two-line update for the team');
      expect(networks, findsNothing);
      expect(find.byKey(const ValueKey('post-text')), findsNothing);
      expect(
        find.descendant(
          of: _drawer,
          matching: find.text('A two-line update for the team'),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'Earlier lists old takes beside the questions, newest first, and '
      'posts written before still show',
      (tester) async {
        final ref = _recording();
        final withTakes = ref
            .withTake(
              VoiceTake(
                kind: VoiceTakeKind.x,
                text: 'Reworking our pricing page with Meera.',
                engine: 'test',
                at: DateTime(2026, 11, 19, 10, 50).millisecondsSinceEpoch,
              ),
            )
            .withTake(
              VoiceTake(
                kind: VoiceTakeKind.custom,
                instruction: 'A two-line update for the team',
                text: 'Pricing page: annual first.',
                engine: 'test',
                at: DateTime(2026, 11, 19, 10, 31).millisecondsSinceEpoch,
              ),
            );
        final ai = FakeKapyAi(
          chatList: [
            _chat('c1', 'What did Arjun ask for?', answer: 'Three things.'),
          ],
        );
        await _show(tester, _window(ai, ref: withTakes, onRewrite: write));
        expect(
          find.text('Reworking our pricing page with Meera.'),
          findsNothing,
        );
        await tester.tap(_earlier);
        await tester.pumpAndSettle();
        final rows = [
          'Post for X',
          'What did Arjun ask for?',
          'A two-line update for the team',
        ];
        for (var i = 1; i < rows.length; i++) {
          expect(
            tester.getTopLeft(find.text(rows[i])).dy,
            greaterThan(tester.getTopLeft(find.text(rows[i - 1])).dy),
            reason: rows[i],
          );
        }
        expect(find.byKey(const ValueKey('post-mark-x')), findsOneWidget);
        await tester.tap(find.text('Post for X'));
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                (widget.semanticsLabel ?? '').contains(
                  'Reworking our pricing page with Meera.',
                ),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('post-not-in-note')),
          findsOneWidget,
          reason: 'an old post is checked against the recording too',
        );
        expect(find.byKey(const ValueKey('voice-ask-again')), findsOneWidget);
        expect(networks, findsOneWidget);
      },
    );

    testWidgets('keep working in a hidden note, where questions are off', (
      tester,
    ) async {
      await _show(
        tester,
        _window(
          FakeKapyAi(),
          hidden: true,
          onRewrite: write,
          onChanged: (next) => saved = next,
        ),
      );
      expect(find.text('What did we decide?'), findsNothing);
      expect(find.text('Your own words…'), findsNothing);
      expect(find.text('Make a post'), findsOneWidget);
      expect(_hint(tester), 'What should it create?');
      await tester.tap(find.text('Make a post'));
      await tester.pumpAndSettle();
      expect(saved!.takes.single.kind, VoiceTakeKind.linkedin);
    });

    testWidgets('keep working when Kapy AI is out of answers', (tester) async {
      final ai = FakeKapyAi(pro: true)
        ..set(pending: KapyLimitReached(resetsAt: DateTime(2026, 12, 1)));
      await _show(
        tester,
        _window(ai, onRewrite: write, onChanged: (next) => saved = next),
      );
      await tester.tap(find.text('Make a post'));
      await tester.pumpAndSettle();
      expect(saved!.takes.single.text, "Now it's done.");
      expect(find.textContaining('No credits left'), findsNothing);
    });
  });

  group('questions are off', () {
    testWidgets('in a hidden note, and say why', (tester) async {
      final ai = FakeKapyAi();
      await _show(tester, _window(ai, hidden: true));
      expect(_hint(tester), "Kapy AI doesn't read voice notes in Hidden Notes");
      expect(find.text('What did we decide?'), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('voice-ask-field')))
            .enabled,
        isFalse,
      );
    });

    testWidgets('until the transcript is ready, or without one', (
      tester,
    ) async {
      final ai = FakeKapyAi();
      await _show(
        tester,
        _window(
          ai,
          ref: _recording(transcribed: false),
          state: VoiceChipState.transcribing,
        ),
      );
      expect(_hint(tester), 'Ask once the transcript is ready');
      await _show(
        tester,
        _window(
          ai,
          ref: _recording(transcribed: false),
          state: VoiceChipState.failed,
        ),
      );
      expect(_hint(tester), 'Ask needs a transcript');
      expect(find.text('What did we decide?'), findsNothing);
    });
  });

  group('Translate to…', () {
    final starters = find.byKey(const ValueKey('voice-ask-starters'));
    final chip = find.byKey(const ValueKey('voice-ask-translate'));
    final more = find.byKey(const ValueKey('voice-ask-translate-more'));
    final picker = find.byKey(const ValueKey('voice-translate-picker'));
    Future<String> write(String instruction, {String? post}) async => 'A post.';

    double left(WidgetTester tester, Finder finder) =>
        tester.getTopLeft(finder).dx;

    testWidgets(
      'in the person\'s language it waits before Your own words…, and opens the picker',
      (tester) async {
        final ai = FakeKapyAi(pro: true);
        await _show(tester, _window(ai, onRewrite: write));
        await tester.dragUntilVisible(
          find.text('Your own words…'),
          starters,
          const Offset(-120, 0),
        );
        expect(find.text('Translate to…'), findsOneWidget);
        expect(more, findsNothing);
        expect(
          left(tester, chip),
          greaterThan(left(tester, find.text('What did Arjun ask for?'))),
        );
        expect(
          left(tester, find.text('Your own words…')),
          greaterThan(left(tester, chip)),
        );
        expect(
          find.descendant(
            of: chip,
            matching: findKapyIcon(KapyIcons.translateRounded),
          ),
          findsOneWidget,
        );

        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(picker, findsOneWidget);
        expect(
          find.byType(Dialog),
          findsOneWidget,
          reason: 'a dialog over the panel',
        );
        expect(ai.calls, isNot(contains(startsWith('askRecording'))));
      },
    );

    testWidgets(
      'in another language it offers theirs after the first question, and a tap translates the page in view',
      (tester) async {
        final ai = FakeKapyAi(
          pro: true,
          chatList: [_chat('c1', 'What did we decide?', answer: 'Annual.')],
        );
        await _show(tester, _window(ai, ref: _recording(lang: 'hi')));
        expect(find.text('Translate to English'), findsOneWidget);
        expect(find.text('Translate to…'), findsNothing);
        expect(
          left(tester, chip),
          greaterThan(left(tester, find.text('What did we decide?'))),
          reason: 'after the first question',
        );
        expect(
          left(tester, find.text('What are the next steps?')),
          greaterThan(left(tester, more)),
          reason: 'before the second question',
        );

        await tester.tap(chip);
        ai.set(answering: true);
        await tester.pump();
        expect(ai.calls, [
          'newChat',
          'askRecording:Translate the summary to English:$_hash',
        ]);
        expect(
          find.descendant(
            of: _drawer,
            matching: find.text('Summary in English'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('voice-ask-translating')),
          findsOneWidget,
        );
        expect(find.text('Translating…'), findsOneWidget);
        ai.set(answering: false);
        await tester.tap(find.byKey(const ValueKey('voice-ask-fold')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('voice-transcript')));
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pump();
        expect(
          ai.calls.last,
          'askRecording:Translate the transcript to English:$_hash',
        );
      },
    );

    testWidgets(
      'on a phone the chip starts in view after a question, and its chevron has a 44 pt target',
      (tester) async {
        tester.view
          ..physicalSize = const Size(360, 780)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final ai = FakeKapyAi(
          pro: true,
          chatList: [_chat('c1', 'What did we decide?', answer: 'Annual.')],
        );
        await tester.pumpWidget(
          _window(ai, ref: _recording(lang: 'hi'), asSheet: true),
        );
        await tester.pumpAndSettle();
        expect(find.text('Earlier'), findsNothing, reason: 'clock only');
        expect(tester.getSize(_earlier), const Size(44, 44));
        expect(
          tester.getRect(find.text('What did we decide?')).right,
          lessThanOrEqualTo(360),
          reason: 'the first question is in view',
        );
        expect(
          left(tester, chip),
          lessThan(360),
          reason: 'the chip starts in view at rest',
        );

        await tester.dragUntilVisible(more, starters, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(tester.getRect(more).right, lessThanOrEqualTo(360));
        expect(tester.getSize(more).width, greaterThanOrEqualTo(44));
        expect(
          tester.getSize(find.byTooltip('Other languages')).height,
          greaterThanOrEqualTo(44),
        );

        await tester.tap(more);
        await tester.pumpAndSettle();
        expect(picker, findsOneWidget);
        expect(find.byType(BottomSheet), findsOneWidget);
        final row = tester.getSize(
          find.byKey(const ValueKey('voice-translate-yours-en')),
        );
        expect(row.height, greaterThanOrEqualTo(44));
        expect(
          tester
              .getTopLeft(find.byKey(const ValueKey('voice-translate-search')))
              .dy,
          lessThan(tester.getTopLeft(find.text('Your languages')).dy),
          reason: 'search first',
        );
        expect(ai.calls, isNot(contains(startsWith('askRecording'))));
      },
    );

    testWidgets('on an Android phone the picker keeps Summary and '
        'Transcript whole', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view
        ..physicalSize = const Size(360, 780)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ai = FakeKapyAi(
        pro: true,
        chatList: [_chat('c1', 'What did we decide?', answer: 'Annual.')],
      );
      await tester.pumpWidget(
        _window(ai, ref: _recording(lang: 'hi'), asSheet: true),
      );
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(more, starters, const Offset(-120, 0));
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      for (final label in ['Summary', 'Transcript']) {
        final words = find.descendant(of: picker, matching: find.text(label));
        expect(
          tester.renderObject<RenderParagraph>(words).didExceedMaxLines,
          isFalse,
          reason: label,
        );
        expect(tester.getRect(words).right, lessThanOrEqualTo(360));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'the picker: the page in view, the person\'s languages and recent picks, and search by either name',
      (tester) async {
        final store = MemoryStore();
        RecentLanguages(store).add(languageNamed('ja')!);
        final ai = FakeKapyAi(pro: true);
        await _show(tester, _window(ai, recents: RecentLanguages(store)));
        await tester.tap(find.byKey(const ValueKey('voice-transcript')));
        await tester.pumpAndSettle();
        await tester.dragUntilVisible(chip, starters, const Offset(-120, 0));
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();

        expect(find.text('Your languages'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('voice-translate-yours-en')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('voice-translate-yours-ja')),
          findsOneWidget,
        );
        expect(find.text('日本語 · Japanese'), findsWidgets);
        final search = find.byKey(const ValueKey('voice-translate-search'));
        await tester.enterText(search, 'हिन्');
        await tester.pump();
        expect(find.text('Your languages'), findsNothing);
        expect(find.text('हिन्दी · Hindi'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('voice-translate-all-en')),
          findsNothing,
        );
        await tester.enterText(search, 'hind');
        await tester.pump();
        expect(find.text('हिन्दी · Hindi'), findsOneWidget);
        await tester.enterText(search, 'elvish');
        await tester.pump();
        expect(find.text('No language by that name'), findsOneWidget);
        await tester.enterText(search, 'hindi');
        await tester.pump();

        // The transcript is in view, so it is what goes, unless switched.
        await tester.tap(
          find.byKey(const ValueKey('voice-translate-scope-summary')),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('voice-translate-scope-transcript')),
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('voice-translate-all-hi')));
        await tester.pumpAndSettle();
        expect(picker, findsNothing);
        expect(
          ai.calls.last,
          'askRecording:Translate the transcript to Hindi:$_hash',
        );
        expect(
          [for (final l in RecentLanguages(store).languages) l.code],
          ['hi', 'ja'],
        );

        // And the summary, when it is picked.
        ai.set(answering: false);
        await tester.tap(find.byKey(const ValueKey('voice-ask-fold')));
        await tester.pumpAndSettle();
        await tester.dragUntilVisible(chip, starters, const Offset(-120, 0));
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('voice-translate-scope-summary')),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('voice-translate-yours-hi')),
        );
        await tester.pumpAndSettle();
        expect(
          ai.calls.last,
          'askRecording:Translate the summary to Hindi:$_hash',
        );
      },
    );

    testWidgets(
      'a translation streams in, then offers Copy, Insert and its moments',
      (tester) async {
        final ai = FakeKapyAi(pro: true);
        final played = <Duration>[];
        final inserted = <String>[];
        final copied = <String>[];
        tester.view
          ..physicalSize = const Size(620, 900)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: Scaffold(
              body: VoiceAsk(
                actions: VoiceAskActions(
                  kapyAi: ai,
                  noteId: _link.noteId,
                  onManageAccounts: () {},
                ),
                ref: _recording(lang: 'hi'),
                page: const SizedBox.expand(),
                onPlay: played.add,
                onInsert: inserted.add,
                onCopy: copied.add,
              ),
            ),
          ),
        );
        await tester.tap(chip);
        ai.set(
          answering: true,
          draft: const KapyTranslationDraft(
            text: '[0:00] Me: Thanks for jumping on.',
            done: 1,
            parts: 3,
          ),
        );
        await tester.pump();
        expect(find.text('Translating part 2 of 3…'), findsOneWidget);
        expect(find.text('Me: Thanks for jumping on.'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('voice-ask-moment-0')),
          findsOneWidget,
        );
        for (final key in ['voice-ask-insert', 'voice-ask-copy']) {
          expect(find.byKey(ValueKey(key)), findsNothing, reason: key);
        }

        // A part that fails is the usual card, and the parts in so far go.
        ai.set(
          answering: false,
          clearDraft: true,
          pending: const KapyFailed("Couldn't answer just now. Try again."),
        );
        await tester.pump();
        expect(find.text('Try again'), findsOneWidget);
        expect(find.text('Me: Thanks for jumping on.'), findsNothing);
        await tester.tap(find.text('Try again'));
        await tester.pump();
        expect(ai.calls.last, 'proceed');

        final asked = ai.current!;
        final parts = [
          '[0:00] Me: Thanks for jumping on.',
          '[0:08] Arjun: The annual plan first.',
          '[0:38] Arjun: Can billing split the invoice?',
        ];
        final answered = KapyChat(
          id: asked.id,
          title: 'Transcript in English',
          createdAt: asked.createdAt,
          updatedAt: asked.updatedAt,
          model: KapyModel.cloud,
          recording: asked.recording,
          messages: [
            ...asked.messages,
            for (final (i, part) in parts.indexed)
              KapyMessage(
                id: 'part-$i',
                role: KapyRole.assistant,
                text: part,
                at: asked.updatedAt.add(Duration(milliseconds: i)),
                model: KapyModel.cloud,
              ),
          ],
        );
        ai.set(current: answered, chats: [answered]);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('voice-ask-translating')),
          findsNothing,
        );
        expect(
          find.text('Arjun: Can billing split the invoice?'),
          findsOneWidget,
        );
        expect(find.textContaining('Read the'), findsNothing);
        for (final ms in [0, 8000, 38000]) {
          expect(find.byKey(ValueKey('voice-ask-moment-$ms')), findsOneWidget);
        }
        await tester.tap(find.byKey(const ValueKey('voice-ask-moment-8000')));
        expect(played, [const Duration(seconds: 8)]);
        await tester.tap(find.byKey(const ValueKey('voice-ask-insert')));
        await tester.tap(find.byKey(const ValueKey('voice-ask-copy')));
        expect(inserted, [parts.join('\n')]);
        expect(copied, [parts.join('\n')]);
        expect(_hint(tester), 'Ask a follow-up…');
      },
    );

    testWidgets('Earlier lists a translation by its plain title', (
      tester,
    ) async {
      final at = DateTime(2026, 11, 19, 10, 50);
      final translated = KapyChat(
        id: 't1',
        title: 'Transcript in Hindi',
        createdAt: at,
        updatedAt: at,
        model: KapyModel.cloud,
        recording: _link,
        messages: [
          KapyMessage(
            id: 't1-q',
            role: KapyRole.user,
            text: 'Translate the transcript to Hindi',
            at: at,
          ),
          KapyMessage(
            id: 't1-a0',
            role: KapyRole.assistant,
            text: '[0:00] Me: आने के लिए धन्यवाद।',
            at: at,
            model: KapyModel.cloud,
          ),
          KapyMessage(
            id: 't1-a1',
            role: KapyRole.assistant,
            text: '[0:08] Arjun: पहले सालाना प्लान।',
            at: at.add(const Duration(milliseconds: 1)),
            model: KapyModel.cloud,
          ),
        ],
      );
      final ai = FakeKapyAi(
        pro: true,
        chatList: [
          translated,
          _chat('c1', 'What did we decide?', answer: 'Annual.'),
        ],
      );
      await _show(tester, _window(ai));
      await tester.tap(_earlier);
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('voice-ask-earlier-t1'));
      expect(
        find.descendant(of: row, matching: find.text('Transcript in Hindi')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row,
          matching: findKapyIcon(KapyIcons.translateRounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row,
          matching: find.text('[0:00] Me: आने के लिए धन्यवाद।'),
        ),
        findsOneWidget,
        reason: 'it starts where the translation does',
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: _drawer,
          matching: find.text('Transcript in Hindi'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('voice-ask-moment-8000')),
        findsOneWidget,
      );
      expect(find.text('Arjun: पहले सालाना प्लान।'), findsOneWidget);
    });

    testWidgets('one made on this device says so, and from what into what', (
      tester,
    ) async {
      final at = DateTime(2026, 11, 27, 10, 50);
      final translated = KapyChat(
        id: 't1',
        title: 'Transcript in English',
        createdAt: at,
        updatedAt: at,
        model: KapyModel.cloud,
        recording: _link,
        messages: [
          KapyMessage(
            id: 't1-q',
            role: KapyRole.user,
            text: 'Translate the transcript to English',
            at: at,
          ),
          KapyMessage(
            id: 't1-a0',
            role: KapyRole.assistant,
            text: '[0:00] Me: Thanks for coming.',
            at: at,
            model: KapyModel.translator,
          ),
        ],
      );
      final ai = FakeKapyAi(chatList: [translated]);
      await _show(tester, _window(ai, ref: _recording(lang: 'es')));
      await tester.tap(_earlier);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('voice-ask-earlier-t1')));
      await tester.pumpAndSettle();
      expect(find.text('Me: Thanks for coming.'), findsOneWidget);
      expect(
        find.text('Translated on this device · Spanish → English'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('voice-ask-model')),
        findsNothing,
        reason: 'the translator is not a model to pick',
      );
    });
  });
}
