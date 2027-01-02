import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/period_scope.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/audio/in_app_sound.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/system_transparency.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_call_strip.dart';
import 'package:kapy_notes/core/share_inbox.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:kapy_notes/ui/floating_glass.dart';
import 'package:kapy_notes/ui/touch_sheet.dart';
import 'package:kapy_notes/ui/meetings/meeting_transcript.dart';
import 'package:kapy_notes/ui/page_row_chip.dart';
import 'package:kapy_notes/ui/voice_note_dialog.dart';
import 'package:material_ui/material_ui.dart';

import '../../fake_kapy_ai.dart';
import '../../support/ask_bar.dart';
import '../../support/note_driver.dart';
import '../../support/onboarding_account.dart';
import '../../support/store_updates.dart';
import '../../test_fonts.dart';
import '../../ui/calendar_harness.dart' show boardSource;
import '../ai_fakes.dart';
import 'talk_fakes.dart';

/// A call with Kapy that goes on while its own view is off screen: the strip
/// at the top of the page, or of a phone's app, with the call's time, Mute
/// and End. Putting Kapy AI away never ends the call.

/// Home assigns [periods] while the page is built. The real setter tells
/// its listeners; the plain fake does not, which is why the other tests
/// never meet the build error.
class _PeriodsThatNotify extends FakeKapyAi {
  @override
  set periods(KapyPeriodReader? reader) {
    super.periods = reader;
    notifyListeners();
  }
}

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

typedef _Layout = ({
  String name,
  Size size,
  TargetPlatform platform,
  FakeViewPadding padding,
});

const _layouts = <_Layout>[
  (
    name: 'a computer',
    size: Size(1500, 800),
    platform: TargetPlatform.macOS,
    padding: FakeViewPadding.zero,
  ),
  (
    name: 'a tablet',
    size: Size(1180, 820),
    platform: TargetPlatform.iOS,
    padding: FakeViewPadding(top: 24, bottom: 20),
  ),
  (
    name: 'an unfolded phone',
    size: Size(669, 951),
    platform: TargetPlatform.iOS,
    padding: FakeViewPadding(top: 82, bottom: 34),
  ),
  (
    name: 'a phone',
    size: Size(390, 844),
    platform: TargetPlatform.iOS,
    padding: FakeViewPadding(top: 59, bottom: 34),
  ),
];

const String _gap = NoteAttachmentRef.placeholder;

final _strip = find.byKey(const ValueKey('kapy-call-strip'));
final _show = find.byKey(const ValueKey('kapy-call-show'));
final _mute = find.byKey(const ValueKey('kapy-call-mute'));
final _end = find.byKey(const ValueKey('kapy-call-end'));
final _view = find.byKey(const ValueKey('kapy-talk-view'));

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  late MemoryStore store;
  late NotesStore notes;
  late FakeKapyAi ai;
  late FakeConnection connection;

  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
    store = MemoryStore();
    notes = NotesStore(store, now: () => DateTime(2026, 12, 30, 9, 41));
    ai = FakeKapyAi();
    connection = FakeConnection();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('kapynotes/window_material'),
          (call) async => false,
        );
    notes.create(body: 'Trip budget\n900 flights');
  });
  tearDown(() {
    kapyAiAvailable = wasAvailable;
    ai.dispose();
  });

  Future<void> pump(
    WidgetTester tester,
    _Layout layout, {
    CalendarSource? calendars,
    bool tasks = false,
    bool signedIn = false,
  }) async {
    AppPlatform.debugTargetPlatformOverride = layout.platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    tester.view.physicalSize = layout.size;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = layout.padding;
    tester.view.viewPadding = layout.padding;
    addTearDown(tester.view.reset);
    await notes.load();
    final account = signedIn ? signedOutAccount(store, notes) : null;
    if (account != null) {
      await tester.runAsync(() async {
        await account.restore();
        await account.signIn(email: 'caller@example.com', password: 'x');
      });
    }
    final prefs = LayoutPrefs(store)..load();
    TaskLibrary? library;
    if (tasks) {
      library = TaskLibrary(
        notes: notes,
        store: store,
        storage: MemoryDocStorage(),
      );
      await library.load();
    }
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        kapyAi: ai,
        account: account,
        storeUpdates: signedIn
            ? fakeStoreUpdates(store, launch: (_) async => false)
            : null,
        calendars: calendars,
        tasks: library,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<KapyTalk> call(WidgetTester tester, {bool ready = true}) async {
    final talk = KapyTalk(
      connect: () async => connection,
      audio: FakeAudio(),
      host: _Host(),
    );
    await talk.start();
    if (ready) connection.say({'t': 'ready', 'usage': _usage});
    // The controller tells the app of each change in the talk.
    talk.addListener(ai.set);
    ai
      ..talkShown = talk
      ..set();
    await tester.pumpAndSettle();
    return talk;
  }

  /// Ends what is left, so that no timer outlives the test.
  Future<void> finish(WidgetTester tester, KapyTalk talk) async {
    talk.removeListener(ai.set);
    await talk.end();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  /// Kapy AI put away the way each layout does it.
  Future<void> putAway(WidgetTester tester, _Layout layout) async {
    if (layout.name == 'a phone') {
      Navigator.of(tester.element(_view)).pop();
    } else {
      await tester.tap(find.byKey(const ValueKey('kapy-ai-close')).last);
    }
    await tester.pumpAndSettle();
  }

  for (final layout in [
    (
      name: 'small Android',
      size: const Size(320, 640),
      platform: TargetPlatform.android,
      padding: const FakeViewPadding(top: 24),
    ),
    (
      name: 'wide iPhone',
      size: const Size(430, 932),
      platform: TargetPlatform.iOS,
      padding: const FakeViewPadding(top: 59, bottom: 34),
    ),
    (
      name: 'sideways',
      size: const Size(844, 390),
      platform: TargetPlatform.iOS,
      padding: const FakeViewPadding(left: 59, right: 59, bottom: 21),
    ),
    _layouts[1],
  ]) {
    testWidgets(
      '${layout.name}: the pill clears the cutout and gives each action its own target',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 3.2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pump(tester, layout);
        final talk = await call(tester);
        final pill = tester.getRect(_strip);
        expect(pill.top, layout.padding.top + 6);
        expect(
          pill.width,
          (layout.size.width - layout.padding.left - layout.padding.right - 24)
              .clamp(0, 440),
        );
        expect(pill.center.dx, layout.size.width / 2);
        expect(tester.getSize(_show).width, greaterThan(pill.width / 2));
        for (final button in [_mute, _end]) {
          expect(tester.getSize(button), const Size.square(44));
          expect(button.hitTestable(), findsOneWidget);
        }
        expect(
          tester.getRect(_end).left - tester.getRect(_mute).right,
          greaterThanOrEqualTo(12),
        );
        for (final record in [false, true]) {
          final hold = record ? talk.giveWay : talk.holdOff;
          hold(true);
          await tester.pump();
          expect(
            find.text(
              record ? 'Muted while you record' : 'Muted while this plays',
            ),
            findsOneWidget,
          );
          await tester.tap(_mute);
          await tester.pump();
          expect(talk.muted, isFalse);
          hold(false);
          await tester.pump();
        }
        await finish(tester, talk);
      },
      variant: TargetPlatformVariant.only(layout.platform),
    );
  }

  testWidgets(
    'sideways with the keyboard up, the rail fits beside the pill and the note below',
    (tester) async {
      await pump(tester, _layouts.last, signedIn: true);
      final talk = await call(tester);
      tester.view.physicalSize = const Size(844, 390);
      tester.view.viewPadding = const FakeViewPadding(
        left: 47,
        right: 47,
        bottom: 21,
      );
      tester.view.padding = const FakeViewPadding(left: 47, right: 47);
      await tester.pumpAndSettle();
      await tester.showNoteKeyboard();
      tester.view.viewInsets = const FakeViewPadding(bottom: 194);
      await tester.pumpAndSettle();
      final editor = tester.getRect(noteField);
      final pill = tester.getRect(_strip);
      final rail = find.byKey(const ValueKey('rail-notes'));
      expect(tester.getRect(rail).right, lessThan(pill.left));
      expect(
        find.byKey(const ValueKey('rail-account')).hitTestable(),
        findsOneWidget,
      );
      expect(editor.top, greaterThanOrEqualTo(pill.bottom));
      expect(
        editor.height,
        greaterThanOrEqualTo(2 * NoteDriver(tester).rowHeight),
      );
      expect(_end.hitTestable(), findsOneWidget);
      await finish(tester, talk);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'a ringing call ends in one tap with motion and transparency reduced',
    (tester) async {
      AppPlatform.debugAppleVersionOverride = 26;
      addTearDown(() => AppPlatform.debugAppleVersionOverride = null);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemTransparency.channel,
        (_) async => true,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemTransparency.channel,
          null,
        ),
      );
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(
            disableAnimations: true,
            highContrast: true,
          );
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pump(tester, _layouts.last);
      final talk = await call(tester, ready: false);
      expect(find.text('Ringing Kapy…'), findsOneWidget);
      expect(tester.widget<FloatingGlass>(_strip).look, GlassLook.outlined);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pumpAndSettle();
      expect(tester.widget<FloatingGlass>(_strip).look, GlassLook.solid);
      await tester.tap(_end);
      await tester.pump();
      expect(_strip, findsNothing);
      expect(connection.kinds.where((kind) => kind == 'end'), hasLength(1));
      await finish(tester, talk);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'one pill stays over the keyboard, filters, tabs, Settings and a tall sheet',
    (tester) async {
      await pump(
        tester,
        _layouts.last,
        tasks: true,
        calendars: await boardSource(tester),
        signedIn: true,
      );
      final back = find.text('Back').first;
      final before = tester.getRect(back);
      final talk = await call(tester);
      final pill = tester.getRect(_strip);
      void clear(Finder header) {
        expect(tester.getRect(_strip), pill);
        expect(_show.hitTestable(), findsOneWidget);
        expect(_end.hitTestable(), findsOneWidget);
        expect(tester.getRect(header).top, greaterThanOrEqualTo(pill.bottom));
      }

      expect(tester.getRect(back).top, before.top + 72);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      clear(back);
      Toast.show(tester.element(back), 'Note saved');
      await tester.pumpAndSettle();
      clear(find.text('Note saved'));
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      await tester.tap(back);
      await tester.pumpAndSettle();
      Finder key(String name) => find.byKey(ValueKey(name));
      await tester.dragFrom(const Offset(176, 380), const Offset(0, 122));
      await tester.pumpAndSettle();
      clear(key('phone-filter-row'));
      for (final tab in ['calendar', 'tasks', 'notes']) {
        await tester.tap(key('bar-$tab'));
        await tester.pumpAndSettle();
        clear(key('phone-account').last);
      }
      await tester.tap(key('phone-account').last);
      await tester.pumpAndSettle();
      clear(find.text('Settings').last);
      final context = tester.element(find.text('Settings').last);
      showTouchSheet<void>(
        context,
        builder: (_) => const SizedBox.expand(key: ValueKey('tall')),
      );
      await tester.pumpAndSettle();
      clear(key('tall'));
      await tester.tap(_show);
      await tester.pumpAndSettle();
      expect(_view, findsOneWidget);
      expect(_strip, findsNothing);
      await putAway(tester, _layouts.last);
      clear(key('tall'));
      await tester.tap(_end);
      await tester.pumpAndSettle();
      expect(_strip, findsNothing);
      expect(key('tall'), findsOneWidget);
      await finish(tester, talk);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'the pill over a chat returns to the same sheet and shows live call state',
    (tester) async {
      await pump(tester, _layouts.last);
      final talk = await call(tester);
      await tester.pump(const Duration(seconds: 2));
      expect(
        find.descendant(of: _strip, matching: find.text('0:02')),
        findsOneWidget,
      );
      connection.say({'t': 'state', 'state': 'paused'});
      await tester.pump();
      expect(find.text('Paused'), findsOneWidget);
      connection.say({'t': 'state', 'state': 'listening'});
      await tester.tap(_show);
      await tester.pumpAndSettle();
      final sheet = find.byKey(const ValueKey('kapy-ai-sheet'));
      final original = tester.element(sheet);
      await tester.tap(find.byKey(const ValueKey('kapy-talk-type')));
      await tester.pumpAndSettle();
      expect(_end.hitTestable(), findsOneWidget);
      await tester.tap(_show);
      await tester.pumpAndSettle();
      expect(tester.element(sheet), same(original));
      expect(_view, findsOneWidget);
      expect(_strip, findsNothing);
      await finish(tester, talk);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'notes scroll below the header and keep their place as the call ends',
    (tester) async {
      AppPlatform.debugAppleVersionOverride = 26;
      addTearDown(() => AppPlatform.debugAppleVersionOverride = null);
      for (var i = 0; i < 24; i++) {
        notes.create(body: 'Stop $i\nDirections for tomorrow');
      }
      await pump(tester, _layouts.last);
      await tester.tap(find.text('Back').first);
      await tester.pumpAndSettle();
      final talk = await call(tester);
      expect(tester.widget<FloatingGlass>(_strip).look, GlassLook.glass);
      final title = find.byKey(const ValueKey('phone-account'));
      final first = find.text('Stop 23');
      final list = find.descendant(
        of: find.byKey(const ValueKey('sidebar-note-list')),
        matching: find.byType(ListView),
      );
      final scroll = Scrollable.of(tester.element(first)).position;
      final top = tester.getRect(title).top;
      expect(top, greaterThanOrEqualTo(tester.getRect(_strip).bottom));
      expect(
        tester.getRect(list).top,
        greaterThanOrEqualTo(tester.getRect(title).bottom),
      );
      scroll.jumpTo(160);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(list).top,
        greaterThanOrEqualTo(tester.getRect(title).bottom),
      );
      expect(first.hitTestable(), findsNothing);
      expect(tester.getRect(title).top, top);
      final at = scroll.pixels;
      await tester.tap(_end);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getRect(title).top, inExclusiveRange(top - 72, top));
      await tester.pumpAndSettle();
      expect(tester.getRect(title).top, top - 72);
      expect(scroll.pixels, at);
      await finish(tester, talk);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('a call that loses the connection keeps its time and End', (
    tester,
  ) async {
    await pump(tester, _layouts.last);
    final retry = Completer<FakeConnection>();
    var first = true;
    final talk = KapyTalk(
      connect: () {
        if (!first) return retry.future;
        first = false;
        return Future.value(connection);
      },
      audio: FakeAudio(),
      host: _Host(),
    );
    await talk.start();
    connection.say({
      't': 'ready',
      'usage': _usage,
      'talk': '0b7f5f2e-6a43-4d2c-9a3e-6f0d2c1a9b11',
      'n': 1,
    });
    talk.addListener(ai.set);
    ai
      ..talkShown = talk
      ..set();
    await tester.pumpAndSettle();
    connection.drop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Reconnecting'), findsOneWidget);
    expect(find.text('0:01'), findsOneWidget);
    expect(_end.hitTestable(), findsOneWidget);
    retry.complete(FakeConnection());
    await tester.pumpAndSettle();
    expect(find.text('Reconnecting'), findsNothing);
    await finish(tester, talk);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
    'on a computer a lost connection keeps the time in the chip and End',
    (tester) async {
      await pump(tester, _layouts.first);
      final retry = Completer<FakeConnection>();
      var first = true;
      final talk = KapyTalk(
        connect: () {
          if (!first) return retry.future;
          first = false;
          return Future.value(connection);
        },
        audio: FakeAudio(),
        host: _Host(),
      );
      await talk.start();
      connection.say({
        't': 'ready',
        'usage': _usage,
        'talk': '0b7f5f2e-6a43-4d2c-9a3e-6f0d2c1a9b11',
        'n': 1,
      });
      talk.addListener(ai.set);
      ai
        ..talkShown = talk
        ..set();
      await tester.pumpAndSettle();
      connection.drop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Kapy · 0:01 · Reconnecting'), findsOneWidget);
      expect(_end.hitTestable(), findsOneWidget);
      retry.complete(FakeConnection());
      await tester.pumpAndSettle();
      expect(find.textContaining('Reconnecting'), findsNothing);
      expect(find.textContaining('Kapy · 0:'), findsOneWidget);
      expect(_end.hitTestable(), findsOneWidget);
      await finish(tester, talk);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final fromStrip in [true, false]) {
    testWidgets(
      'ending from the ${fromStrip ? 'strip' : 'call'} gives the saved chat its full time after rating',
      (tester) async {
        await pump(tester, _layouts.last, signedIn: true);
        final talk = await call(tester);
        ai.talkChat = 'chat-1';
        if (!fromStrip) {
          await tester.tap(_show);
          await tester.pumpAndSettle();
          connection
            ..say({'t': 'final', 'turn': 1, 'text': 'What was my budget?'})
            ..say({'t': 'say', 'turn': 1, 'text': '900 for flights.'})
            ..say({
              't': 'done',
              'turn': 1,
              'reply': '900 for flights.',
              'changes': [],
              'actions': [],
              'cut': false,
            });
          await tester.pump();
        }
        Toast.debugAnimateLifetimeInTests = true;
        addTearDown(() => Toast.debugAnimateLifetimeInTests = false);
        await tester.tap(
          fromStrip ? _end : find.byKey(const ValueKey('kapy-talk-end')),
        );
        await tester.pump();
        final saved = find.text('Talk saved in Chats');
        expect(saved, findsNothing);
        await tester.pumpAndSettle();
        expect(find.text('How was your call?'), findsOneWidget);
        await tester.tap(
          find.byKey(ValueKey('call-star-${fromStrip ? 2 : 5}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Rate Kapy Notes'));
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(Dialog, 'Could not open the App Store'),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 12));
        expect(saved, findsNothing);
        await tester.tap(find.text(fromStrip ? 'Cancel' : 'Not now'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(saved, findsNothing);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        await tester.pump();
        expect(saved, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 7900));
        expect(find.text('Open').hitTestable(), findsOneWidget);
        if (fromStrip) {
          await tester.pump(const Duration(milliseconds: 200));
          expect(saved, findsNothing);
        } else {
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();
          expect(saved, findsNothing);
          expect(find.byKey(const ValueKey('kapy-ai-sheet')), findsOneWidget);
        }
        await finish(tester, talk);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  testWidgets('ending a signed-in call on a computer shows the rating card', (
    tester,
  ) async {
    await pump(tester, _layouts.first, signedIn: true);
    final talk = await call(tester);
    ai.talkChat = 'chat-1';
    Toast.debugAnimateLifetimeInTests = true;
    addTearDown(() => Toast.debugAnimateLifetimeInTests = false);
    await tester.tap(_end);
    await tester.pump();
    expect(find.text('Talk saved in Chats'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('How was your call?'), findsOneWidget);
    expect(find.textContaining('Rate Kapy Notes'), findsNothing);
    expect(find.textContaining('Would you rate us'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('call-star-5')));
    await tester.pump();
    expect(find.text('Thank you.'), findsOneWidget);
    expect(find.text('Done'), findsNothing);
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump();
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('How was your call?'), findsNothing);
    expect(find.text('Talk saved in Chats'), findsOneWidget);
    await finish(tester, talk);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'a server goodbye on a computer ends the call and shows the rating card',
    (tester) async {
      await pump(tester, _layouts.first, signedIn: true);
      final talk = await call(tester);
      ai.talkChat = 'chat-1';
      connection.say({'t': 'end', 'reason': 'ended', 'usage': _usage});
      connection.drop();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(talk.stopped, TalkStop.ended);
      expect(find.text('How was your call?'), findsOneWidget);
      expect(find.textContaining('Rate Kapy Notes'), findsNothing);
      expect(_strip, findsNothing);
      await tester.tap(find.byKey(const ValueKey('call-dismiss')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('How was your call?'), findsNothing);
      expect(find.text('Talk saved in Chats'), findsOneWidget);
      await finish(tester, talk);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final layout in _layouts) {
    testWidgets('on ${layout.name} the call goes on in its strip while its '
        'view is off screen, and only then', (tester) async {
      await pump(tester, layout);
      expect(_strip, findsNothing);
      final talk = await call(tester);
      expect(_strip, findsOneWidget);
      expect(_view, findsNothing);
      final strip = tester.getRect(_strip);
      expect(strip.top, greaterThanOrEqualTo(layout.padding.top));
      expect(strip.bottom, lessThan(layout.size.height / 3));
      for (final chip in [_show, _mute, _end]) {
        expect(chip.hitTestable(), findsOneWidget);
      }

      await tester.tap(_show);
      await tester.pumpAndSettle();
      expect(_view, findsOneWidget);
      expect(_strip, findsNothing);
      final shown = tester.getRect(_view);
      for (final button in ['type', 'end']) {
        final circle = tester.getRect(
          find.byKey(ValueKey('kapy-talk-$button')),
        );
        expect(shown.intersect(circle), circle);
      }

      await putAway(tester, layout);
      expect(_view, findsNothing);
      expect(_strip, findsOneWidget);
      expect(talk.stopped, isNull);
      expect(ai.calls, isNot(contains('closeTalk')));
      expect(ai.calls, isNot(contains('hangUp')));
      expect(tester.takeException(), isNull);
      await finish(tester, talk);
    });

    testWidgets('on ${layout.name} the strip mutes and ends the call, and the '
        'page keeps its place', (tester) async {
      await pump(tester, layout);
      final talk = await call(tester);
      await tester.tap(_mute);
      await tester.pump();
      expect(talk.muted, isTrue);
      expect(connection.sent.last, {'t': 'mute', 'muted': true});
      expect(
        find.descendant(
          of: AppPlatform.hasPointer ? _mute : _show,
          matching: find.text('Muted'),
        ),
        findsOneWidget,
      );
      await tester.tap(_mute);
      await tester.pump();
      expect(talk.muted, isFalse);

      ai.talkChat = 'chat-1';
      await tester.tap(_end);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(talk.stopped, TalkStop.ended);
      expect(_strip, findsNothing);
      expect(_view, findsNothing);
      expect(find.text('Talk saved in Chats'), findsOneWidget);
      await finish(tester, talk);
    });
  }

  for (final layout in _layouts) {
    testWidgets('on ${layout.name} a screen reader finds the strip\'s three '
        'controls and presses them', (tester) async {
      final semantics = tester.ensureSemantics();
      await pump(tester, layout);
      final talk = await call(tester);
      final show = find.semantics.byLabel(
        RegExp(r'^Talking with Kapy, .*Show the call$'),
      );
      final mute = find.semantics.byLabel('Mute');
      final end = find.semantics.byLabel('End the call');
      for (final control in [show, mute, end]) {
        expect(control, findsOne);
      }
      tester.semantics.tap(mute);
      await tester.pump();
      expect(talk.muted, isTrue);
      tester.semantics.tap(show);
      await tester.pumpAndSettle();
      expect(_view, findsOneWidget);
      await putAway(tester, layout);
      tester.semantics.tap(end);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(talk.stopped, TalkStop.ended);
      await finish(tester, talk);
      semantics.dispose();
    });
  }

  testWidgets('with no call on an unfolded phone, Pick a day is a button of '
      'its own for a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, _layouts[2]);
    final day = find.semantics.byLabel('Pick a day');
    expect(day, findsOne);
    final node = day.evaluate().single;
    expect(node, isSemantics(isButton: true, hasTapAction: true));
    expect(node.rect.width, lessThan(100));
    expect(find.semantics.byLabel('9:41'), findsOne);
    semantics.dispose();
  });

  testWidgets('while a recording plays, the strip says the microphone is off '
      'and Mute waits for it', (tester) async {
    await pump(tester, _layouts.first);
    final talk = await call(tester);
    talk.holdOff(true);
    await tester.pump();
    expect(
      find.descendant(of: _mute, matching: find.text('Muted')),
      findsOneWidget,
    );
    expect(tester.widget<PageRowChip>(_mute).onTap, isNull);
    talk.holdOff(false);
    await tester.pump();
    expect(
      find.descendant(of: _mute, matching: find.text('Mute')),
      findsOneWidget,
    );
    await finish(tester, talk);
  });

  testWidgets('while the app records, the strip says Muted, and Mute waits '
      'for it', (tester) async {
    await pump(tester, _layouts.first);
    final talk = await call(tester);
    connection.say({'t': 'state', 'state': 'speaking'});
    talk.giveWay(true);
    await tester.pump();
    expect(
      find.descendant(of: _mute, matching: find.text('Muted')),
      findsOneWidget,
    );
    expect(tester.widget<PageRowChip>(_mute).onTap, isNull);
    expect(find.byTooltip('Muted while you record'), findsOneWidget);
    expect(_end.hitTestable(), findsOneWidget);
    talk.giveWay(false);
    await tester.pump();
    expect(
      find.descendant(of: _mute, matching: find.text('Mute')),
      findsOneWidget,
    );
    expect(tester.widget<PageRowChip>(_mute).onTap, isNotNull);
    await finish(tester, talk);
  });

  for (final layout in [_layouts.first, _layouts.last]) {
    testWidgets('on ${layout.name} Talk stays where it is while the app '
        'records, and says why', (tester) async {
      final one = Object();
      addTearDown(() => inAppSound.records(one, false));
      await pump(tester, layout);
      if (layout.name == 'a phone') {
        await tester.tap(find.byKey(const ValueKey('note-back')));
        await tester.pumpAndSettle();
        await openAskBox(tester);
      } else {
        await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
        await tester.pumpAndSettle();
      }
      final button = find.byKey(const ValueKey('kapy-talk'));
      final pro = find.byKey(const ValueKey('kapy-talk-pro'));
      inAppSound.records(one, true);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Stop the recording first'), findsOneWidget);
      expect(button.hitTestable(), findsOneWidget);
      expect(pro, findsNothing);

      Toast.debugTimeUp();
      inAppSound.records(one, false);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(pro, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a limit that ends the call in its strip takes the strip away '
      'and says why', (tester) async {
    await pump(tester, _layouts.first);
    final talk = await call(tester);
    connection.say({
      't': 'end',
      'reason': 'used-up',
      'usage': {..._usage, 'creditSeconds': 0},
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(talk.stopped, isNotNull);
    expect(ai.talk, isNull);
    expect(_strip, findsNothing);
    expect(find.textContaining('talk time'), findsWidgets);
    await finish(tester, talk);
  });

  testWidgets('a computer opens a recording, a meeting\'s Transcript, '
      'Calendar, Tasks and another note, and the call goes on in its strip', (
    tester,
  ) async {
    final heard = VoiceTranscript(
      lang: 'en',
      engine: 'test',
      at: 1,
      segments: const [
        TranscriptSegment(s: 0, e: 2000, t: 'We ship the export fix today.'),
      ],
    );
    final note = notes.create();
    notes.updateDocument(note.id, 'Launch\n$_gap\n$_gap\nAfter', const [], [
      NoteVoiceRef(
        offset: 7,
        hash: 'ab' * 32,
        key: Uint8List(32),
        bytes: 3,
        durationMs: 60000,
        transcript: heard,
        summary: VoiceSummary(
          engine: 'test',
          at: 1,
          title: 'Standup',
          points: const ['Book the train for Friday.'],
        ),
      ),
      NoteMeetingRef(
        offset: 9,
        hash: 'meeting-20270108T101500-a9ee088e',
        key: Uint8List(32),
        startedAt: DateTime(2026, 12, 29, 10, 15).millisecondsSinceEpoch,
        durationMs: 42 * 60000,
        stage: MeetingNoteStage.done,
        transcript: heard,
        outline: MeetingOutline(
          engine: 'test',
          at: 1,
          summary: 'The launch moves a week.',
          decisions: const [MeetingMoment(30000, 'Launch on Friday')],
        ),
      ),
    ]);
    await pump(
      tester,
      _layouts.first,
      calendars: await boardSource(tester),
      tasks: true,
    );
    final talk = await call(tester);
    await tester.tap(_show);
    await tester.pumpAndSettle();
    expect(_view, findsOneWidget);

    Future<void> goesOn(String opened, Finder open, Finder shown) async {
      await tester.tap(open.first);
      await tester.pumpAndSettle();
      expect(shown, findsWidgets, reason: opened);
      expect(_view, findsNothing, reason: opened);
      expect(_strip.hitTestable(), findsOneWidget, reason: opened);
      expect(talk.stopped, isNull, reason: opened);
      expect(tester.takeException(), isNull, reason: opened);
    }

    Finder key(String name) => find.byKey(ValueKey(name));
    await goesOn(
      'a recording',
      find.descendant(
        of: find.byType(NoteVoiceChip),
        matching: find.text('Standup'),
      ),
      find.byType(VoiceNoteView),
    );
    await goesOn(
      'a meeting\'s Transcript',
      find.text('Launch on Friday'),
      find.byType(MeetingTranscript),
    );
    await goesOn('Calendar', key('page-calendar'), key('calendar-panel-close'));
    await goesOn('Tasks', key('rail-tasks'), key('rail-tasks'));
    await goesOn('Notes', key('rail-notes'), key('rail-notes'));
    await goesOn(
      'another note',
      find.text('Trip budget'),
      find.byWidgetPredicate(
        (widget) =>
            widget is NoteField &&
            widget.controller.text.contains('900 flights'),
      ),
    );
    expect(ai.talk, talk);
    expect(ai.calls, isNot(contains('hangUp')));

    await tester.tap(_show);
    await tester.pumpAndSettle();
    expect(_view, findsOneWidget);
    await finish(tester, talk);
  });

  testWidgets('back from a recording opened over the call\'s chat, the chat '
      'is there again with the strip above it', (tester) async {
    final note = notes.create();
    notes.updateDocument(note.id, 'Launch\n$_gap\nAfter', const [], [
      NoteVoiceRef(
        offset: 7,
        hash: 'ab' * 32,
        key: Uint8List(32),
        bytes: 3,
        durationMs: 60000,
        summary: VoiceSummary(
          engine: 'test',
          at: 1,
          title: 'Standup',
          points: const ['Book the train for Friday.'],
        ),
      ),
    ]);
    await pump(tester, _layouts.first);
    final talk = await call(tester);
    await tester.tap(_show);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kapy-talk-type')));
    await tester.pumpAndSettle();
    expect(talk.muted, isTrue);
    expect(_strip, findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(NoteVoiceChip),
        matching: find.text('Standup'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kapy-ai-panel')), findsNothing);
    expect(_strip, findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kapy-ai-panel')), findsOneWidget);
    expect(_view, findsNothing);
    expect(_strip, findsOneWidget);
    expect(talk.stopped, isNull);
    await finish(tester, talk);
  });

  for (final layout in _layouts) {
    testWidgets('on ${layout.name} Talk pressed in a chat during a call shows '
        'the call going on', (tester) async {
      await pump(tester, layout);
      final talk = await call(tester);
      await tester.tap(_show);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kapy-talk-type')));
      await tester.pumpAndSettle();
      expect(_view, findsNothing);
      expect(_end.hitTestable(), findsOneWidget);
      final button = find.byKey(const ValueKey('kapy-talk'));
      await tester.tap(button.last);
      await tester.pumpAndSettle();
      expect(_view, findsOneWidget);
      expect(_strip, findsNothing);
      expect(ai.talk, talk);
      expect(talk.stopped, isNull);
      expect(tester.takeException(), isNull);
      await finish(tester, talk);
    });
  }

  testWidgets('a question from a phone\'s ask bar during a call shows its '
      'answer, with the strip above it', (tester) async {
    await pump(tester, _layouts.last);
    final talk = await call(tester);
    await tester.tap(find.byKey(const ValueKey('note-back')));
    await tester.pumpAndSettle();
    await openAskBox(tester);
    await tester.enterText(askField, 'What is next week like?');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('kapy-ask-send')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kapy-ai-sheet')), findsOneWidget);
    expect(_view, findsNothing);
    expect(_strip.hitTestable(), findsOneWidget);
    expect(talk.stopped, isNull);
    await finish(tester, talk);
  });

  testWidgets('an answer put away unread opens again during a call, with the '
      'strip above it', (tester) async {
    await pump(tester, _layouts.last);
    final talk = await call(tester);
    await tester.tap(find.byKey(const ValueKey('note-back')));
    await tester.pumpAndSettle();
    await openAskBox(tester);
    await tester.enterText(askField, 'What is next week like?');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('kapy-ask-send')));
    await tester.pumpAndSettle();
    final sheet = find.byKey(const ValueKey('kapy-ai-sheet'));
    ai.set(answering: true);
    await tester.pump();
    Navigator.of(tester.element(sheet)).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    ai.set(answering: false);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    await tester.tap(find.byKey(const ValueKey('kapy-ask-bar-words')));
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
    expect(_view, findsNothing);
    expect(_strip.hitTestable(), findsOneWidget);
    expect(talk.stopped, isNull);
    await finish(tester, talk);
  });

  // Only phones and tablets are shared to.
  for (final layout in [_layouts[1], _layouts.last]) {
    testWidgets('on ${layout.name} something shared during a call shows its '
        'question, with the strip above it', (tester) async {
      final root = Directory.systemTemp.createTempSync('kapy-call-share');
      addTearDown(() => root.deleteSync(recursive: true));
      final inbox = ShareInbox.debugInstance = ShareInbox(
        root: () async => root,
      );
      addTearDown(() => ShareInbox.debugInstance = null);
      await pump(tester, layout);
      final talk = await call(tester);
      await tester.tap(_show);
      await tester.pumpAndSettle();
      expect(_view, findsOneWidget);
      final share = Directory('${root.path}/a')..createSync();
      File('${share.path}/plan.jpg').writeAsBytesSync([1, 2, 3]);
      File('${share.path}/share.json').writeAsStringSync(
        '{"version":1,"files":[{"file":"plan.jpg","mime":"image/jpeg"}],'
        '"over":0,"unread":0,"tooBig":[]}',
      );
      inbox.debugArrived();
      bool attached() => ai.calls.any((c) => c.startsWith('attachFiles:'));
      for (var i = 0; i < 200 && !attached(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect(attached(), isTrue);
      expect(find.byKey(const ValueKey('kapy-ai-field')), findsOneWidget);
      expect(_view, findsNothing);
      expect(_strip.hitTestable(), findsOneWidget);
      expect(talk.stopped, isNull);
      await finish(tester, talk);
    });
  }

  testWidgets(
    'a periods notice while the page builds leaves the pill to the call',
    (tester) async {
      final plain = ai;
      ai = _PeriodsThatNotify();
      plain.dispose();
      final phone = _layouts.last;
      await pump(tester, phone);
      expect(tester.takeException(), isNull);

      final first = await call(tester);
      await tester.tap(_show);
      await tester.pumpAndSettle();
      expect(_view, findsOneWidget);
      expect(_strip, findsNothing);
      await putAway(tester, phone);
      expect(_strip, findsOneWidget);
      expect(
        tester.widget<KapyCallStrip>(find.byType(KapyCallStrip)).talk,
        first,
      );
      ai.periods = ai.periods;
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        tester.widget<KapyCallStrip>(find.byType(KapyCallStrip)).talk,
        first,
      );

      await tester.tap(_end);
      await tester.pumpAndSettle();
      expect(_strip, findsNothing);

      final second = await call(tester);
      expect(_strip, findsOneWidget);
      expect(
        tester.widget<KapyCallStrip>(find.byType(KapyCallStrip)).talk,
        second,
      );
      expect(tester.takeException(), isNull);
      first.removeListener(ai.set);
      await first.end();
      await finish(tester, second);
    },
  );

  testWidgets('no call, no strip, and the page starts where it always has', (
    tester,
  ) async {
    final phone = _layouts.last;
    await pump(tester, phone);
    expect(_strip, findsNothing);
    final before = tester.getRect(find.byType(Navigator).last);
    final talk = await call(tester);
    ai
      ..talkShown = null
      ..set();
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(Navigator).last), before);
    await finish(tester, talk);
  });

  testWidgets(
    'while the call is still connecting the strip says Ringing Kapy',
    (tester) async {
      final talk = KapyTalk(
        connect: () async => connection,
        audio: FakeAudio(),
        host: _Host(),
      );
      await talk.start();
      expect(talk.began, isNull);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: KapyCallStrip(talk: talk, onShow: () {}, onEnd: () {}),
          ),
        ),
      );
      expect(find.text('Kapy · Ringing Kapy…'), findsOneWidget);
      expect(find.textContaining('Starting'), findsNothing);
      await talk.end();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
