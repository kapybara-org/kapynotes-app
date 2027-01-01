import 'dart:async';
import 'dart:math' show max;

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/page_suggestions.dart';
import 'package:kapy_notes/audio/dictation.dart';
import 'package:kapy_notes/core/phone_keyboard.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_attach.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_mentions.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_parts.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ask_bar.dart';
import 'package:material_ui/material_ui.dart';

import 'audio/dictation_test.dart' show FakeMicrophone, FakeTranscriber;
import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// The ask bar over a phone's tabs and the box it opens (KAP-1000, B): what
/// the bar says, what the box offers before and while typing, and what it
/// closes with for the page to carry out.

final _yesterday = RecapPeriod.containing(
  DateTime(2026, 11, 18),
  RecapKind.day,
  firstWeekday: DateTime.monday,
);

const _suggestions = [
  KapyPageSuggestion(
    'What’s still open from yesterday?',
    KapySuggestionMark.tasks,
  ),
  KapyPageSuggestion(
    'Sum up “Call with Arjun”',
    KapySuggestionMark.note,
    noteId: 'arjun',
  ),
  KapyPageSuggestion('Catch me up on this week', KapySuggestionMark.catchUp),
];

FakeKapyAi _ai({bool pro = true}) =>
    FakeKapyAi(pro: pro)..set(model: KapyModel.cloud);

/// What the matches builder was handed, for the box's typing to reach.
class _Matches {
  TextEditingController? field;
  KapyAskMatches? matches;
  ValueChanged<Object>? pick;
  var firstPicked = 0;
}

Future<Future<KapyAskOutcome?>> _open(
  WidgetTester tester, {
  KapyAi? ai,
  List<KapyPageSuggestion> suggestions = _suggestions,
  bool taskFilter = false,
  KapyNamedNote? note,
  KapyAskPeriod? period,
  String words = '',
  bool offline = false,
  _Matches? seen,
  Future<void> Function()? onUpgrade,
  bool still = false,
  bool talks = false,
  double textScale = 1,
  double keyboard = 0,
  Size size = const Size(393, 852),
  DictationController? dictation,
  KapyMentionPlace Function()? mentionPlace,
  ValueChanged<String>? onWordsLeft,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  // The box is a route on the root navigator, so it reads the view's own
  // keyboard and text size, not the page's MediaQuery.
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.view.reset);
  late BuildContext host;
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.light(),
      debugShowCheckedModeBanner: false,
      actions: {...WidgetsApp.defaultActions, ...touchUnfocusActions},
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          padding: const EdgeInsets.only(top: 62, bottom: 34),
          disableAnimations: still,
        ),
        child: Scaffold(
          body: Builder(
            builder: (context) {
              host = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    ),
  );
  final outcome = showKapyAskBox(
    host,
    kapyAi: ai,
    suggestions: suggestions,
    taskFilter: taskFilter,
    dictation: dictation,
    mentionPlace: mentionPlace,
    note: note,
    period: period,
    words: words,
    isOffline: () async => offline,
    onUpgrade: onUpgrade,
    onWordsLeft: onWordsLeft,
    talks: talks,
    matches: (context, field, matches, pick) {
      seen?.field = field;
      seen?.matches = matches;
      seen?.pick = pick;
      matches.pickFirst = () => seen?.firstPicked++;
      return ListenableBuilder(
        listenable: field,
        builder: (context, _) =>
            Text('Matches for ${field.text}', key: const ValueKey('matches')),
      );
    },
  );
  await tester.pumpAndSettle();
  return outcome;
}

Finder get _field => find.byKey(const ValueKey('kapy-ask-field'));

void main() {
  setUpAll(loadTestFonts);

  testWidgets('a tap on the box beside its field keeps the keyboard, with '
      'words selected or not (KAP-1106)', (tester) async {
    AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await _open(tester, ai: _ai());
    await tester.enterText(_field, 'What is due Friday');
    final field = tester.widget<TextField>(_field);
    for (final selection in const [
      TextSelection.collapsed(offset: 4),
      TextSelection(baseOffset: 0, extentOffset: 4),
    ]) {
      field.controller!.selection = selection;
      await tester.pumpAndSettle();
      final box = tester.getRect(
        find.byKey(const ValueKey('kapy-ask-composer')),
      );
      for (final spot in [
        box.topCenter + const Offset(0, 4),
        box.bottomCenter - const Offset(0, 14),
      ]) {
        await tester.tapAt(spot);
        await tester.pumpAndSettle();
        expect(field.focusNode!.hasFocus, isTrue, reason: '$selection $spot');
        expect(tester.testTextInput.isVisible, isTrue);
      }
    }
  }, variant: TargetPlatformVariant.mobile());

  testWidgets('hands back unsent words as it goes, and none once sent '
      '(KAP-1049)', (tester) async {
    final left = <String>[];
    await _open(tester, ai: _ai(), onWordsLeft: left.add);
    await tester.enterText(_field, 'What is due Fri');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kapy-ask-box')), findsNothing);
    expect(left, ['What is due Fri']);

    final outcome = await _open(
      tester,
      ai: _ai(),
      words: left.last,
      onWordsLeft: left.add,
    );
    expect(
      tester.widget<TextField>(_field).controller!.text,
      'What is due Fri',
    );
    await tester.enterText(_field, 'What is due Friday?');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect((await outcome as KapyAskQuestion).text, 'What is due Friday?');
    expect(left, ['What is due Fri', '']);
  });

  group('the bar', () {
    Future<void> pump(
      WidgetTester tester, {
      required bool asks,
      double width = 361,
      double textScale = 1,
      VoidCallback? onDictate,
      VoidCallback? onCall,
      bool unread = false,
      VoidCallback? onOpen,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: Center(
              child: SizedBox(
                width: width,
                height: KapyAskBar.height,
                child: KapyAskBar(
                  asks: asks,
                  onDictate: onDictate,
                  onCall: onCall,
                  unread: unread,
                  onOpen: onOpen ?? () {},
                ),
              ),
            ),
          ),
        ),
      );
    }

    String words(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const ValueKey('kapy-ask-bar-words')))
        .data!;

    testWidgets('its whole height opens it, to a finger and a screen reader', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      var opened = 0;
      await pump(tester, asks: false, onOpen: () => opened++);
      final node = tester.getSemantics(
        find.bySemanticsLabel('Search notes, tasks and events'),
      );
      expect(node.rect.height, KapyAskBar.height);
      final bar = tester.getRect(find.byKey(const ValueKey('kapy-ask-bar')));
      expect(bar.height, KapyAskBar.height);
      await tester.tapAt(Offset(bar.center.dx, bar.top + 4));
      expect(opened, 1);
      semantics.dispose();
    });

    testWidgets('finds and asks with Kapy AI, and only searches without it', (
      tester,
    ) async {
      await pump(tester, asks: true);
      expect(words(tester), 'Search or ask Kapy');
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is KapyIcon && widget.icon == KapyIcons.searchRounded,
        ),
        findsOneWidget,
      );
      await pump(tester, asks: false);
      expect(words(tester), 'Search notes, tasks and events');
      // The same magnifier: nothing swaps but the words.
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is KapyIcon && widget.icon == KapyIcons.searchRounded,
        ),
        findsOneWidget,
      );
    });

    testWidgets('keeps one line, its words shorter where the whole won’t fit', (
      tester,
    ) async {
      await pump(tester, asks: true, width: 200, textScale: 1.3);
      expect(words(tester), 'Search or ask');
      await pump(tester, asks: false, width: 200, textScale: 1.3);
      expect(words(tester), 'Search');
    });

    testWidgets(
      'the words separate dictation and Call, including at large text',
      (tester) async {
        var called = 0;
        var dictated = 0;
        var opened = 0;
        await pump(
          tester,
          asks: true,
          unread: true,
          width: 288,
          textScale: 2,
          onOpen: () => opened++,
          onDictate: () => dictated++,
          onCall: () => called++,
        );
        expect(find.byTooltip('Call Kapy'), findsOneWidget);
        expect(find.text('Starting'), findsNothing);
        final call = find.byKey(const ValueKey('kapy-ask-bar-call'));
        final mic = find.byKey(const ValueKey('kapy-ask-bar-mic'));
        final words = find.byKey(const ValueKey('kapy-ask-bar-words'));
        final dot = find.byKey(const ValueKey('kapy-ask-bar-dot'));
        expect(tester.getRect(mic).right, lessThan(tester.getRect(dot).left));
        expect(tester.getRect(dot).right, lessThan(tester.getRect(words).left));
        expect(
          tester.getRect(words).right,
          lessThan(tester.getRect(call).left),
        );
        await tester.tap(words);
        await tester.tapAt(
          tester.getRect(mic).centerRight + const Offset(1, 0),
        );
        await tester.tap(dot);
        expect((opened, dictated, called), (3, 0, 0));
        for (final button in [mic, call]) {
          expect(tester.getSize(button), const Size.square(44));
          await tester.tapAt(
            tester.getRect(button).topLeft + const Offset(1, 1),
          );
          await tester.tapAt(
            tester.getRect(button).bottomRight - const Offset(1, 1),
          );
        }
        expect((opened, dictated, called), (3, 2, 2));
        await pump(tester, asks: true, onDictate: () {});
        expect(call, findsNothing);
        expect(
          tester.getRect(mic).left,
          greaterThan(tester.getRect(words).right),
        );
        await pump(tester, asks: true, onCall: () {});
        expect(call, findsNothing);
        expect(mic, findsNothing);
      },
    );

    testWidgets('a tap opens the box; the mic is its own slot', (tester) async {
      var opened = 0;
      var spoke = 0;
      await pump(
        tester,
        asks: true,
        onOpen: () => opened++,
        onDictate: () => spoke++,
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ask-bar-words')));
      expect(opened, 1);
      await tester.tap(find.byKey(const ValueKey('kapy-ask-bar-mic')));
      expect((opened, spoke), (1, 1));
      expect(
        tester.getSize(find.byKey(const ValueKey('kapy-ask-bar-mic'))),
        const Size.square(44),
      );
    });

    testWidgets('an answer put away unread leaves a dot', (tester) async {
      await pump(tester, asks: true);
      expect(find.byKey(const ValueKey('kapy-ask-bar-dot')), findsNothing);
      await pump(tester, asks: true, unread: true);
      expect(find.byKey(const ValueKey('kapy-ask-bar-dot')), findsOneWidget);
    });
  });

  group('the box before typing', () {
    testWidgets('offers Chats and the page’s suggestions', (tester) async {
      await _open(tester, ai: _ai());
      expect(find.byKey(const ValueKey('kapy-ask-chats')), findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ask-task-filter')), findsNothing);
      for (final suggestion in _suggestions) {
        expect(find.text(suggestion.text), findsOneWidget);
      }
      expect(find.text('Search or ask Kapy'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isTrue);
    });

    testWidgets('a suggestion is asked with what it is about', (tester) async {
      final outcome = await _open(
        tester,
        ai: _ai(),
        suggestions: [
          KapyPageSuggestion(
            'What’s still open from yesterday?',
            KapySuggestionMark.tasks,
            period: _yesterday,
          ),
          ..._suggestions.skip(1),
        ],
      );
      await tester.tap(find.text('What’s still open from yesterday?'));
      await tester.pumpAndSettle();
      final asked = await outcome as KapyAskQuestion;
      expect(asked.text, 'What’s still open from yesterday?');
      expect(asked.period, _yesterday);
      expect(asked.pick, isNull);
      expect(find.byKey(const ValueKey('kapy-ask-box')), findsNothing);
    });

    testWidgets('a note’s suggestion picks the note', (tester) async {
      final outcome = await _open(tester, ai: _ai());
      await tester.tap(find.text('Sum up “Call with Arjun”'));
      await tester.pumpAndSettle();
      final asked = await outcome as KapyAskQuestion;
      expect((asked.pick, asked.onScreen), ('arjun', null));
    });

    testWidgets('Chats and Filter close the box, and the keyboard, first', (
      tester,
    ) async {
      var outcome = await _open(tester, ai: _ai());
      await tester.tap(find.byKey(const ValueKey('kapy-ask-chats')));
      await tester.pumpAndSettle();
      expect(await outcome, isA<KapyAskChats>());
      expect(tester.testTextInput.isVisible, isFalse);

      outcome = await _open(tester, ai: _ai(), taskFilter: true);
      await tester.tap(find.byKey(const ValueKey('kapy-ask-task-filter')));
      await tester.pump();
      // Closing: the field has let the keyboard go before anything opens.
      expect(
        FocusManager.instance.primaryFocus?.context?.widget,
        isNot(isA<EditableText>()),
      );
      await tester.pumpAndSettle();
      expect(await outcome, isA<KapyAskTaskFilter>());
    });

    testWidgets('Tasks alone offers Filter', (tester) async {
      await _open(tester, ai: _ai(), taskFilter: true);
      expect(find.text('Filter'), findsOneWidget);
    });

    testWidgets('a tap on the page behind puts it away with nothing', (
      tester,
    ) async {
      final outcome = await _open(tester, ai: _ai());
      await tester.tapAt(const Offset(200, 120));
      await tester.pumpAndSettle();
      expect(await outcome, isNull);
    });

    testWidgets('Android’s back closes it with nothing', (tester) async {
      final outcome = await _open(tester, ai: _ai());
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(await outcome, isNull);
      expect(find.byKey(const ValueKey('kapy-ask-box')), findsNothing);
    });
  });

  group('typing', () {
    testWidgets('shows what it finds at once, in place of the suggestions', (
      tester,
    ) async {
      final seen = _Matches();
      await _open(tester, ai: _ai(), seen: seen);
      await tester.enterText(_field, 'sintra');
      await tester.pump();
      expect(find.text('Matches for sintra'), findsOneWidget);
      expect(find.text('Catch me up on this week'), findsNothing);
      expect(find.byKey(const ValueKey('kapy-ask-chats')), findsNothing);
    });

    testWidgets('return always asks, even with matches', (tester) async {
      final seen = _Matches();
      final outcome = await _open(tester, ai: _ai(), seen: seen);
      await tester.enterText(_field, '  sintra  ');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect((await outcome as KapyAskQuestion).text, 'sintra');
      expect(seen.firstPicked, 0);
    });

    testWidgets('the Ask row asks what is typed, files and all', (
      tester,
    ) async {
      final seen = _Matches();
      final outcome = await _open(tester, ai: _ai(), seen: seen);
      await tester.enterText(_field, 'sintra');
      await tester.pump();
      seen.matches!.ask!();
      await tester.pumpAndSettle();
      expect((await outcome as KapyAskQuestion).text, 'sintra');
    });

    testWidgets('a match picked closes the box with it', (tester) async {
      final seen = _Matches();
      final outcome = await _open(tester, ai: _ai(), seen: seen);
      await tester.enterText(_field, 'sintra');
      await tester.pump();
      seen.pick!('the note');
      await tester.pumpAndSettle();
      expect((await outcome as KapyAskPicked).choice, 'the note');
    });

    testWidgets('sends nothing blank', (tester) async {
      final outcome = await _open(tester, ai: _ai());
      await tester.enterText(_field, '   ');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kapy-ask-box')), findsOneWidget);
      expect(
        tester
            .widget<InkWell>(find.byKey(const ValueKey('kapy-ask-send')))
            .onTap,
        isNull,
      );
      await tester.tapAt(const Offset(200, 120));
      await tester.pumpAndSettle();
      expect(await outcome, isNull);
    });

    testWidgets('send shows once there is something to ask, in ink', (
      tester,
    ) async {
      await _open(tester, ai: _ai());
      await tester.enterText(_field, 'What is due Friday?');
      await tester.pump();
      final send = find.byKey(const ValueKey('kapy-ask-send'));
      expect(send, findsOneWidget);
      final palette = KapyTheme.light().extension<CalcPalette>()!;
      final fill = tester
          .widget<Material>(
            find.ancestor(of: send, matching: find.byType(Material)).first,
          )
          .color;
      expect(fill, palette.textPrimary, reason: '+ is the only orange');
      expect(fill, isNot(palette.accentFill));
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kapy-ask-box')), findsNothing);
    });
  });

  group('with Kapy AI off', () {
    KapyAi off() => _ai()..enabled = false;

    testWidgets('it only searches: no suggestions, Chats, model or attach', (
      tester,
    ) async {
      await _open(tester, ai: off());
      expect(find.text('Search notes, tasks and events'), findsOneWidget);
      expect(find.text(_suggestions.first.text), findsNothing);
      expect(find.byKey(const ValueKey('kapy-ask-chats')), findsNothing);
      expect(find.byKey(const ValueKey('kapy-ai-model-button')), findsNothing);
      expect(find.byKey(const ValueKey('kapy-ai-attach')), findsNothing);
      expect(find.byKey(const ValueKey('kapy-ask-task-filter')), findsNothing);
    });

    testWidgets('return opens the first match, and nothing is asked', (
      tester,
    ) async {
      final seen = _Matches();
      final ai = off();
      await _open(tester, ai: ai, seen: seen);
      await tester.enterText(_field, 'sintra');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(seen.firstPicked, 1);
      expect(
        (ai as FakeKapyAi).calls.where((call) => call.startsWith('ask')),
        isEmpty,
      );
    });

    testWidgets('a build without Kapy AI is the same', (tester) async {
      await _open(tester);
      expect(find.text('Search notes, tasks and events'), findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ask-chats')), findsNothing);
    });
  });

  group('from a note', () {
    const note = (id: 'arjun', title: 'Call with Arjun');

    testWidgets('no chip comes with it: the box knows the note is open, '
        'searches every note, and asks beside it', (tester) async {
      final outcome = await _open(tester, ai: _ai(), note: note);
      expect(find.byKey(const ValueKey('kapy-ask-note')), findsNothing);
      expect(find.text(kapyAiHintBesideNote), findsOneWidget);
      await tester.enterText(_field, 'sintra');
      await tester.pump();
      expect(find.text('Matches for sintra'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      final asked = await outcome as KapyAskQuestion;
      expect(
        (asked.text, asked.onScreen, asked.pick),
        ('sintra', 'arjun', null),
      );
    });

    testWidgets('with Kapy AI off it only searches, and knows of no note', (
      tester,
    ) async {
      await _open(tester, ai: null, note: note);
      expect(find.text(kapyAiHintBesideNote), findsNothing);
    });

    testWidgets('a suggestion about the note carries it', (tester) async {
      final outcome = await _open(
        tester,
        ai: _ai(),
        note: note,
        suggestions: kapyNoteSuggestions(person: 'Arjun'),
      );
      expect(find.text('Write the follow-up to Arjun'), findsOneWidget);
      await tester.tap(find.text('Sum it up'));
      await tester.pumpAndSettle();
      final asked = await outcome as KapyAskQuestion;
      expect((asked.onScreen, asked.pick), ('arjun', null));
    });
  });

  group('from a recap', () {
    final period = (period: _yesterday, label: 'Today');

    testWidgets('it asks about the period, not a note, and finds nothing', (
      tester,
    ) async {
      final outcome = await _open(tester, ai: _ai(), period: period);
      expect(find.byKey(const ValueKey('kapy-ask-period')), findsOneWidget);
      expect(find.text('Ask about today'), findsOneWidget);
      await tester.enterText(_field, 'What did I finish?');
      await tester.pump();
      expect(find.byKey(const ValueKey('matches')), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      final asked = await outcome as KapyAskQuestion;
      expect(asked.text, 'What did I finish?');
      expect(asked.period, _yesterday);
      expect((asked.onScreen, asked.pick), (null, null));
    });

    testWidgets('its ✕ takes the period off, and the box searches again', (
      tester,
    ) async {
      final outcome = await _open(tester, ai: _ai(), period: period);
      await tester.tap(find.byKey(const ValueKey('kapy-ask-period-remove')));
      await tester.pump();
      expect(find.text('Search or ask Kapy'), findsOneWidget);
      await tester.enterText(_field, 'sintra');
      await tester.pump();
      expect(find.text('Matches for sintra'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect((await outcome as KapyAskQuestion).period, isNull);
    });
  });

  testWidgets('it opens with what was typed before, and what it finds', (
    tester,
  ) async {
    final outcome = await _open(tester, ai: _ai(), words: 'sintra');
    expect(tester.widget<TextField>(_field).controller!.text, 'sintra');
    expect(find.text('Matches for sintra'), findsOneWidget);
    expect(find.text('Catch me up on this week'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect((await outcome as KapyAskQuestion).text, 'sintra');
  });

  group('offline', () {
    final offlineLine = find.byKey(const ValueKey('kapy-ask-offline'));

    testWidgets('with Kapy AI Cloud, the box says so, offers this device, '
        'and keeps its suggestions', (tester) async {
      final ai = _ai();
      await _open(tester, ai: ai, offline: true);
      expect(offlineLine, findsOneWidget);
      expect(
        find.text('You’re offline. Kapy AI Cloud can answer when you’re back.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('kapy-ask-suggestions')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ask-offline-device')));
      await tester.pump();
      expect(ai.model.kind, KapyModelKind.device);
      expect(offlineLine, findsNothing);
    });

    testWidgets('with nothing on this device, no device and no suggestions, '
        'but finding still works', (tester) async {
      final ai = FakeKapyAi(
        pro: true,
        deviceState: const DeviceModelState(
          status: DeviceModelStatus.notDownloaded,
        ),
      )..set(model: KapyModel.cloud);
      await _open(tester, ai: ai, offline: true);
      expect(offlineLine, findsOneWidget);
      expect(
        find.byKey(const ValueKey('kapy-ask-offline-device')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('kapy-ask-suggestions')), findsNothing);
      await tester.enterText(_field, 'sintra');
      await tester.pump();
      expect(find.text('Matches for sintra'), findsOneWidget);
    });

    testWidgets('online, or with this device answering, it says nothing', (
      tester,
    ) async {
      await _open(tester, ai: _ai());
      expect(offlineLine, findsNothing);
      final device = FakeKapyAi(pro: true);
      await _open(tester, ai: device, offline: true);
      expect(device.model.kind, KapyModelKind.device);
      expect(offlineLine, findsNothing);
    });
  });

  group('the model and attaching', () {
    testWidgets('a note, a day and a notebook follow the question', (
      tester,
    ) async {
      final today = DateTime(2026, 12, 5);
      final note = Note(
        id: 'n',
        body: 'Sailing',
        createdAt: today,
        updatedAt: today,
      );
      final result = await _open(
        tester,
        ai: _ai(),
        mentionPlace: () => KapyMentionPlace(
          notes: [note],
          today: today,
          notesOnDay: (_) => [note],
          folders: [
            Folder(
              id: 'f',
              name: 'Trips',
              parentId: null,
              depth: 0,
              createdAt: 0,
            ),
          ],
          notesInFolder: (_) => [note],
        ),
      );
      for (final (item, label) in [
        ('Note', 'Sailing'),
        ('Day', 'Today'),
        ('Notebook', 'Trips'),
      ]) {
        await tester.tap(find.byKey(const ValueKey('kapy-ai-add')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(item));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
      }
      await tester.enterText(_field, 'What is left?');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kapy-ask-send')));
      await tester.pumpAndSettle();
      expect((await result as KapyAskQuestion).mentions.map((m) => m.label), [
        'Sailing',
        'Today',
        'Trips',
      ]);
    });

    testWidgets('a period keeps its chip and avoids unrelated picks', (
      tester,
    ) async {
      await _open(
        tester,
        ai: _ai(),
        period: (period: _yesterday, label: 'Yesterday'),
        mentionPlace: () => throw StateError('unexpected'),
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ai-add')));
      await tester.pumpAndSettle();
      expect(find.text('Yesterday'), findsOneWidget);
      for (final label in ['Note', 'Day', 'Notebook']) {
        expect(find.text(label), findsNothing);
      }
      expect(find.text('File'), findsOneWidget);
      expect(find.text('Kapy AI Cloud'), findsOneWidget);
    });

    testWidgets('the model chip names the model and opens the picker', (
      tester,
    ) async {
      final ai = FakeKapyAi(
        pro: true,
        deviceState: const DeviceModelState(
          status: DeviceModelStatus.ready,
          model: FakeKapyAi.gemma,
          totalBytes: 2600000000,
          receivedBytes: 2600000000,
        ),
      );
      await _open(tester, ai: ai);
      expect(find.text('On this device'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-button')));
      await tester.pumpAndSettle();
      final picker = find.byKey(const ValueKey('kapy-ai-picker'));
      expect(picker, findsOneWidget);
      await tester.tap(
        find.descendant(of: picker, matching: find.text('Kapy AI Cloud')),
      );
      await tester.pumpAndSettle();
      expect(ai.calls, ['pickModel:${KapyModel.cloud.id}']);
      expect(find.byKey(const ValueKey('kapy-ai-picker')), findsNothing);
    });

    testWidgets('on Free, Kapy AI Cloud opens the page that sells Pro', (
      tester,
    ) async {
      final ai = FakeKapyAi();
      final page = Completer<void>();
      var opened = 0;
      await _open(
        tester,
        ai: ai,
        onUpgrade: () {
          opened++;
          return page.future;
        },
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-cloud-cloud')));
      await tester.pump();
      expect(opened, 1);
      ai.pro = true;
      page.complete();
      await tester.pumpAndSettle();
      expect(ai.calls, ['pickModel:${KapyModel.cloud.id}']);
    });

    testWidgets('files attached go with the question', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() {
        AppPlatform.debugTargetPlatformOverride = null;
        debugKapyAttachPicker = null;
      });
      final ai = _ai();
      final outcome = await _open(tester, ai: ai);
      const card = KapyAttachment(
        kind: KapyAttachmentKind.picture,
        hash:
            'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
        name: 'Card.jpg',
        mime: 'image/jpeg',
        bytes: 10,
      );
      debugKapyAttachPicker = (context, source) async => [XFile('/tmp/a')];
      ai.attachBatches.add(const KapyAttachBatch(attached: [card]));
      await tester.tap(find.byKey(const ValueKey('kapy-ai-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Photos'));
      await tester.pumpAndSettle();
      expect(find.text('Card.jpg'), findsOneWidget);
      await tester.enterText(_field, 'What is this?');
      await tester.tap(find.byKey(const ValueKey('kapy-ask-send')));
      await tester.pumpAndSettle();
      expect((await outcome as KapyAskQuestion).attached, [card]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    for (final keyboard in [0.0, 336.0]) {
      testWidgets('a message sits above the box, never over it, with the '
          'keyboard at $keyboard', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() {
          AppPlatform.debugTargetPlatformOverride = null;
          debugKapyAttachPicker = null;
        });
        final ai = _ai();
        await _open(tester, ai: ai, keyboard: keyboard);
        debugKapyAttachPicker = (context, source) async => [XFile('/tmp/a')];
        ai.attachBatches.add(
          KapyAttachBatch(
            attached: [
              for (var i = 0; i < 9; i++)
                KapyAttachment(
                  kind: KapyAttachmentKind.picture,
                  hash: '$i' * 64,
                  name: 'p$i.jpg',
                  mime: 'image/jpeg',
                  bytes: 10,
                ),
            ],
          ),
        );
        await tester.tap(find.byKey(const ValueKey('kapy-ai-add')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Photos'));
        await tester.pumpAndSettle();
        final message = tester.getRect(
          find.byKey(const ValueKey('toast-surface')),
        );
        final box = tester.getRect(
          find.byKey(const ValueKey('kapy-ask-composer')),
        );
        expect(message.bottom, lessThanOrEqualTo(box.top));
        expect(message.top, greaterThan(0));
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    }

    for (final (size, scale, keyboard) in [
      (const Size(393, 852), 1.0, 0.0),
      (const Size(393, 852), 1.0, 336.0),
      (const Size(320, 568), 1.0, 253.0),
      (const Size(320, 568), 2.0, 0.0),
      (const Size(320, 693), 2.0, 253.0),
    ]) {
      testWidgets('a message leaves Chats, Call Kapy and the box in reach at '
          '${size.width} by ${size.height}, $scale× text and the keyboard at '
          '$keyboard', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final outcome = await _open(
          tester,
          ai: _ai(),
          talks: true,
          size: size,
          textScale: scale,
          keyboard: keyboard,
        );
        final chats = find.byKey(const ValueKey('kapy-ask-chats'));
        final call = find.byKey(const ValueKey('kapy-talk'));
        expect(find.byKey(const ValueKey('kapy-ask-view')), findsNothing);
        expect(
          find.byKey(const ValueKey('kapy-ask-task-filter')),
          findsNothing,
        );
        final before = tester.getRect(chats);
        void show() => Toast.show(
          tester.element(chats),
          'Moved to Hidden Notes. Choose Hidden in the notes filter to find '
          'it.',
        );
        show();
        await tester.pumpAndSettle();
        final message = tester.getRect(
          find.byKey(const ValueKey('toast-surface')),
        );
        for (final key in [
          'kapy-ask-chats',
          'kapy-talk',
          'kapy-ask-composer',
        ]) {
          expect(
            message.bottom,
            lessThanOrEqualTo(tester.getRect(find.byKey(ValueKey(key))).top),
            reason: key,
          );
        }
        expect(message.top, greaterThanOrEqualTo(0));
        expect(tester.takeException(), isNull);

        Toast.debugTimeUp();
        await tester.pumpAndSettle();
        expect(tester.getRect(chats), before, reason: 'the room is given back');

        show();
        await tester.pumpAndSettle();
        await tester.tap(call);
        await tester.pumpAndSettle();
        expect(await outcome, isA<KapyAskTalk>());
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    }
  });

  testWidgets('under reduce motion it opens with a quick fade', (tester) async {
    await _open(tester, ai: _ai(), still: true);
    expect(find.byKey(const ValueKey('kapy-ask-box')), findsOneWidget);
  });

  testWidgets('every target is at least 44 tall to a finger', (tester) async {
    await _open(tester, ai: _ai());
    for (final finder in [
      find.byKey(ValueKey('kapy-ask-suggestion-${_suggestions.first.text}')),
      find.byKey(const ValueKey('kapy-ask-composer')),
    ]) {
      expect(tester.getSize(finder).height, greaterThanOrEqualTo(44));
    }
  });

  group('talk', () {
    testWidgets('Talk takes Ask’s slot while nothing is typed, and closes '
        'the box with the note it is about', (tester) async {
      final outcome = await _open(
        tester,
        ai: _ai(),
        talks: true,
        note: (id: 'lisbon', title: 'Lisbon trip'),
      );
      final talk = find.byKey(const ValueKey('kapy-talk'));
      expect(talk, findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ask-send')), findsNothing);

      await tester.enterText(_field, 'flights');
      await tester.pump();
      expect(talk, findsNothing);
      expect(find.byKey(const ValueKey('kapy-ask-send')), findsOneWidget);

      await tester.enterText(_field, '');
      await tester.pump();
      await tester.tap(talk);
      await tester.pumpAndSettle();
      final closed = await outcome;
      expect(closed, isA<KapyAskTalk>());
      expect((closed! as KapyAskTalk).noteId, 'lisbon');
    });

    testWidgets('a device that can’t talk keeps Ask in the slot', (
      tester,
    ) async {
      await _open(tester, ai: _ai());
      expect(find.byKey(const ValueKey('kapy-talk')), findsNothing);
    });

    testWidgets('with Kapy AI off there is no Talk', (tester) async {
      await _open(tester, talks: true);
      expect(find.byKey(const ValueKey('kapy-talk')), findsNothing);
    });
  });

  // KAP-1000 on an iPhone SE at 2× text, with the keyboard up: the suggestions
  // scroll in the room left above the box rather than overflow it.
  testWidgets('at 2× text with the keyboard up, the suggestions scroll', (
    tester,
  ) async {
    await _open(
      tester,
      ai: _ai(),
      textScale: 2,
      keyboard: 260,
      size: const Size(375, 667),
    );
    expect(tester.takeException(), isNull);
    final card = tester.getRect(
      find.byKey(const ValueKey('kapy-ask-suggestions')),
    );
    final composer = tester.getRect(
      find.byKey(const ValueKey('kapy-ask-composer')),
    );
    expect(card.bottom, lessThanOrEqualTo(composer.top));
    final last = find.byKey(
      ValueKey('kapy-ask-suggestion-${_suggestions.last.text}'),
    );
    await tester.ensureVisible(last);
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget, reason: 'the end is reachable');
  });

  // KAP-1018: on an iPhone with 2× text and the keyboard up the card opened
  // scrolled to its end, the first suggestion cut through its first line.
  group('the suggestions', () {
    final fade = find.byKey(const ValueKey('kapy-ask-suggestions-fade'));
    final first = find.byKey(
      ValueKey('kapy-ask-suggestion-${_suggestions.first.text}'),
    );
    final last = find.byKey(
      ValueKey('kapy-ask-suggestion-${_suggestions.last.text}'),
    );

    Future<void> openCramped(WidgetTester tester) => _open(
      tester,
      ai: _ai(),
      textScale: 2,
      keyboard: 291,
      size: const Size(375, 667),
    );

    testWidgets('open at the first one, whole, where they do not all fit', (
      tester,
    ) async {
      await openCramped(tester);
      expect(tester.takeException(), isNull);
      final card = tester.getRect(
        find.byKey(const ValueKey('kapy-ask-suggestions')),
      );
      expect(tester.getRect(first).top, greaterThanOrEqualTo(card.top));
      expect(first.hitTestable(), findsOneWidget);
      expect(last.hitTestable(), findsNothing, reason: 'the card is cut');
    });

    testWidgets('fade where more follows, and only where they do not fit', (
      tester,
    ) async {
      await openCramped(tester);
      expect(fade, findsOneWidget);
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      expect(last.hitTestable(), findsOneWidget);
      expect(fade, findsOneWidget, reason: 'the first now follows above');

      await _open(tester, ai: _ai());
      expect(fade, findsNothing);
      expect(first.hitTestable(), findsOneWidget);
      expect(last.hitTestable(), findsOneWidget);
    });
  });

  // What a screen reader and phone_v2's check find: each button's own node,
  // which must be the whole target, not the words or the chip drawn in it.
  testWidgets("each button's node is the whole 44 pt target", (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester, ai: _ai(), taskFilter: true);
    for (final label in ['Chats', 'Filter']) {
      final size = tester.getSemantics(find.bySemanticsLabel(label)).rect.size;
      expect(size.height, greaterThanOrEqualTo(44), reason: label);
    }
    semantics.dispose();
  });

  group("the bar at a computer's page foot (KAP-1008)", () {
    Future<void> pumpPageBar(
      WidgetTester tester, {
      required double width,
      bool asks = true,
      String? shortcut = '⌘K',
      VoidCallback? onOpen,
      double scale = 1,
    }) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: width,
                  child: KapyPageBar(
                    asks: asks,
                    shortcut: shortcut,
                    onOpen: onOpen ?? () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final keycap = find.byKey(const ValueKey('kapy-page-bar-keycap'));

    testWidgets('it reads Search or ask Kapy with its chord, and a click '
        'anywhere on it opens', (tester) async {
      var opened = 0;
      await pumpPageBar(tester, width: 680, onOpen: () => opened++);
      expect(find.text('Search or ask Kapy'), findsOneWidget);
      expect(find.text('⌘K'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('kapy-page-bar'))).height,
        40,
      );
      await tester.tap(find.text('⌘K'));
      await tester.tapAt(
        tester.getTopLeft(find.byKey(const ValueKey('kapy-page-bar'))) +
            const Offset(6, 6),
      );
      expect(opened, 2);
    });

    testWidgets('with Kapy AI off it only searches, and says so', (
      tester,
    ) async {
      await pumpPageBar(tester, width: 680, asks: false);
      expect(find.text('Search notes, tasks and events'), findsOneWidget);
      expect(find.textContaining('Kapy'), findsNothing);
    });

    testWidgets('narrow, the chord gives way first, then the words grow '
        'shorter, and nothing overflows', (tester) async {
      await pumpPageBar(tester, width: 680);
      expect(keycap, findsOneWidget);
      await pumpPageBar(tester, width: 150);
      expect(keycap, findsNothing);
      expect(find.text('Search or ask'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await pumpPageBar(tester, width: 680, shortcut: null);
      expect(keycap, findsNothing, reason: 'a tablet without a keyboard');
    });

    testWidgets('at the largest text it grows rather than cutting its words, '
        'and stops growing at 1.3x', (tester) async {
      await pumpPageBar(tester, width: 680, scale: 3);
      final bar = tester.getSize(find.byKey(const ValueKey('kapy-page-bar')));
      expect(bar.height, greaterThanOrEqualTo(40));
      final words = tester.renderObject<RenderParagraph>(
        find.text('Search or ask Kapy'),
      );
      expect(words.didExceedMaxLines, isFalse);
      expect(words.textScaler.scale(14), closeTo(14 * 1.3, 0.01));
      expect(tester.takeException(), isNull);
    });

    testWidgets("a panel at the page's right says its width while it is "
        'there, and takes it back as it goes', (tester) async {
      final asides = KapyBarAsides();
      addTearDown(asides.dispose);
      Future<void> pumpAside(double? width) => tester.pumpWidget(
        KapyBarScope(
          asides: asides,
          child: width == null
              ? const SizedBox()
              : KapyBarAside(width: width, child: const SizedBox()),
        ),
      );
      await pumpAside(320);
      await tester.pump();
      expect(asides.width, 320);
      await pumpAside(332);
      await tester.pump();
      expect(asides.width, 332);
      await pumpAside(null);
      await tester.pump();
      expect(asides.width, 0);
    });
  });
  testWidgets('at 320 wide and 3× text, Chats and Filter wrap rather than '
      'run over the box', (tester) async {
    await _open(
      tester,
      ai: _ai(),
      taskFilter: true,
      textScale: 3,
      size: const Size(320, 852),
    );
    expect(tester.takeException(), isNull);
    final chats = tester.getRect(find.byKey(const ValueKey('kapy-ask-chats')));
    final filter = tester.getRect(
      find.byKey(const ValueKey('kapy-ask-task-filter')),
    );
    expect(filter.top, greaterThanOrEqualTo(chats.bottom));
    expect(chats.left, greaterThanOrEqualTo(12));
    expect(filter.right, lessThanOrEqualTo(320 - 12));
  });

  testWidgets('at the usual size, Chats and Filter share a line', (
    tester,
  ) async {
    await _open(tester, ai: _ai(), taskFilter: true);
    final chats = tester.getRect(find.byKey(const ValueKey('kapy-ask-chats')));
    final filter = tester.getRect(
      find.byKey(const ValueKey('kapy-ask-task-filter')),
    );
    expect(filter.top, chats.top);
    expect(filter.left, chats.right + 8);
  });

  // KAP-1010: the model's name is the one thing in the box's last row that
  // never gives way to the buttons beside it. Where it cannot fit with its
  // icon and arrow it drops them, and where even the bare name cannot fit it
  // takes a line of its own, wrapping before it cuts.
  group('the model button', () {
    const opus = KapyModel(
      kind: KapyModelKind.claudeCode,
      id: 'opus',
      label: 'Claude Opus 5.5',
    );
    final models = <(String, FakeKapyAi Function())>[
      (
        'Apple Intelligence',
        () => FakeKapyAi(pro: true)..set(model: FakeKapyAi.appleIntelligence),
      ),
      ('Claude Code, deeper', () => FakeKapyAi(pro: true)..set(model: opus)),
      (
        'Kapy AI Cloud · 0 left',
        () => FakeKapyAi(
          pro: true,
          usage: CloudUsage(
            remaining: 0,
            limit: 500,
            resetsAt: DateTime(2027, 1),
          ),
        )..set(model: KapyModel.cloud),
      ),
    ];

    for (final width in [320.0, 375.0, 390.0, 430.0]) {
      for (final scale in [1.0, 1.3, 2.0, 3.0]) {
        for (final (name, make) in models) {
          testWidgets(
            'shows ${name.split(' · ').first} whole at ${width.round()} wide, '
            '$scale× text',
            (tester) async {
              final dictation = DictationController(
                recorder: FakeMicrophone.new,
                device: FakeTranscriber('device'),
              );
              addTearDown(dictation.dispose);
              await _open(
                tester,
                ai: make(),
                dictation: dictation,
                textScale: scale,
                size: Size(width, 852),
              );
              await tester.enterText(_field, 'What is on my list?');
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);

              final button = find.byKey(const ValueKey('kapy-ai-model-button'));
              final words = find.descendant(
                of: button,
                matching: find.byType(Text),
              );
              expect(tester.widget<Text>(words).data, name);
              final paragraph = tester.renderObject<RenderParagraph>(words);
              expect(paragraph.didExceedMaxLines, isFalse);
              final lines = paragraph.getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: name.length),
              );
              expect(
                lines.map((line) => line.bottom).reduce(max),
                lessThanOrEqualTo(paragraph.size.height + scale),
                reason: 'every line of the name is inside its box',
              );

              final composer = tester.getRect(
                find.byKey(const ValueKey('kapy-ask-composer')),
              );
              final box = tester.getRect(button);
              expect(box.left, greaterThanOrEqualTo(composer.left));
              expect(box.right, lessThanOrEqualTo(composer.right));
              for (final other in [
                find.byKey(const ValueKey('dictation-mic')),
                find.byKey(const ValueKey('kapy-ask-send')),
              ]) {
                expect(
                  box.overlaps(tester.getRect(other)),
                  isFalse,
                  reason: 'the name keeps clear of the mic and Send',
                );
              }
            },
          );
        }
      }
    }

    // With nothing typed on a device that talks, the call button takes
    // Send's place beside the mic, and the name still fits whole.
    for (var width = 250.0; width <= 450; width += 10) {
      for (final scale in [1.0, 1.3, 1.6, 2.0]) {
        for (final (name, make) in models) {
          testWidgets(
            'shows ${name.split(' · ').first} whole beside the call button '
            'at ${width.round()} wide, $scale× text',
            (tester) async {
              final dictation = DictationController(
                recorder: FakeMicrophone.new,
                device: FakeTranscriber('device'),
              );
              addTearDown(dictation.dispose);
              await _open(
                tester,
                ai: make(),
                dictation: dictation,
                talks: true,
                textScale: scale,
                size: Size(width, 852),
              );
              expect(tester.takeException(), isNull);
              expect(find.byKey(const ValueKey('kapy-talk')), findsOneWidget);

              final button = find.byKey(const ValueKey('kapy-ai-model-button'));
              final words = find.descendant(
                of: button,
                matching: find.byType(Text),
              );
              expect(tester.widget<Text>(words).data, name);
              final paragraph = tester.renderObject<RenderParagraph>(words);
              expect(paragraph.didExceedMaxLines, isFalse);
              // Beside the mic and the call it keeps to one line; where it
              // can't, it takes a line of its own above them.
              final talk = tester.getRect(
                find.byKey(const ValueKey('kapy-talk')),
              );
              final shown = tester.getRect(button);
              final lines = paragraph
                  .getBoxesForSelection(
                    TextSelection(baseOffset: 0, extentOffset: name.length),
                  )
                  .map((line) => line.top.round())
                  .toSet();
              expect(
                lines.length == 1 || shown.bottom <= talk.top,
                isTrue,
                reason: 'the name wraps beside the call button: $shown, $talk',
              );
              final box = tester.getRect(button);
              for (final other in [
                find.byKey(const ValueKey('dictation-mic')),
                find.byKey(const ValueKey('kapy-talk')),
              ]) {
                expect(
                  box.overlaps(tester.getRect(other)),
                  isFalse,
                  reason: 'the name keeps clear of the mic and the call',
                );
              }
            },
          );
        }
      }
    }
  });
}
