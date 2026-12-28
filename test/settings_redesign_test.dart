import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/calc/format.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/auto_titles.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/voice_prefs.dart';
import 'package:kapy_notes/speech/cloud_access.dart';
import 'package:kapy_notes/speech/summarizer.dart';
import 'package:kapy_notes/speech/transcriber.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_settings.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:material_ui/material_ui.dart';

import 'billing/billing_fakes.dart';
import 'fake_kapy_ai.dart';

/// The rows the redesign added: Hidden Notes in Privacy & data, engines
/// chosen by plan, and Notes' live preview.

class _Store extends LocalStore {
  _Store() : super(fileName: 'settings-redesign-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
  @override
  void putNow(String key, Object? value) => data[key] = value;
}

class _Titles implements TitleModel {
  _Titles([this.reason]);

  final String? reason;

  @override
  Future<String?> unavailableReason() async => reason;

  @override
  Future<String> name({required String instructions, required String prompt}) =>
      Completer<String>().future;
}

class _Gate implements HiddenNotesGate {
  _Gate({required this.pin});

  final bool pin;
  int changes = 0;

  @override
  Future<bool> ensureConfigured(BuildContext context) async => true;

  @override
  Future<bool> unlock(BuildContext context) async => true;

  @override
  Future<bool> isConfigured() async => true;

  @override
  Future<bool> usesPin() async => pin;

  @override
  Future<bool> changePin(BuildContext context) async {
    changes++;
    return true;
  }
}

/// A device that transcribes everything but Hindi.
class _Device implements Transcriber {
  _Device(this.prefs);

  final VoicePrefs prefs;

  @override
  Future<TranscriberReadiness> readiness() async => prefs.language == 'hi'
      ? TranscriberReadiness.unsupported
      : TranscriberReadiness.ready;

  @override
  Future<TranscriptDraft> transcribe({
    required File audio,
    required String requestId,
    String? language,
  }) async => throw UnimplementedError();
}

late LocalStore store;
late NotesStore notes;
late LayoutPrefs prefs;

Future<void> _open(
  WidgetTester tester, {
  SettingsSection? section,
  HiddenNotesGate? hiddenNotes,
  VoicePrefs? voicePrefs,
  CloudAccess? cloudAccess,
  NoteNamer? namer,
  KapyAi? kapyAi,
  bool asSheet = false,
}) async {
  tester.view.physicalSize = asSheet
      ? const Size(390, 844)
      : const Size(1000, 820);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: SettingsDialog(
          layoutPrefs: prefs,
          shortcuts: ShortcutPrefs(store)..load(),
          rates: RatesRepository(store),
          notes: notes,
          voicePrefs: voicePrefs,
          cloudAccess: cloudAccess,
          hiddenNotes: hiddenNotes,
          namer: namer,
          kapyAi: kapyAi,
          section: section,
          asSheet: asSheet,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Voice settings for a free account, with [language] chosen.
Future<(VoicePrefs, CloudAccess)> _freeVoice(
  WidgetTester tester, {
  String? language,
}) async {
  final voice = VoicePrefs(store)..load();
  voice.language = language;
  final session = FakeSession();
  final api = FakeBillingApi()..answer = entitlementsFor;
  late Billing billing;
  late CloudAccess access;
  await tester.runAsync(() async {
    billing = billingFor(session, api);
    session.signIn('user-1');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    access = CloudAccess(
      prefs: voice,
      device: _Device(voice),
      billing: billing,
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
  });
  addTearDown(() {
    access.dispose();
    billing.dispose();
  });
  return (voice, access);
}

SemanticsProperties _segment(WidgetTester tester, String key) => tester
    .widget<Semantics>(
      find
          .ancestor(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(Semantics),
          )
          .first,
    )
    .properties;

void main() {
  setUp(() async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    store = _Store();
    notes = NotesStore(store);
    await notes.load();
    prefs = LayoutPrefs(store)..load();
  });

  group('the microphone suggestion', () {
    const channel = MethodChannel('kapynotes/permissions');

    Future<void> openWith(
      WidgetTester tester,
      String microphone, {
      KapyAi? kapyAi,
      bool asSheet = false,
    }) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (call) async => {
              'microphone': microphone,
              'speechRecognition': 'allowed',
              'camera': 'allowed',
              'reminders': 'allowed',
              'appleNotes': 'allowed',
            },
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      await _open(
        tester,
        section: asSheet ? null : SettingsSection.general,
        kapyAi: kapyAi,
        asSheet: asSheet,
      );
    }

    final action = find.byKey(const ValueKey('suggestion-microphone-action'));

    testWidgets('is left out before macOS has ever asked, since its Privacy '
        'pane lists no app that has not asked', (tester) async {
      await openWith(tester, 'notAsked');
      expect(action, findsNothing);
    });

    testWidgets("on Android, whose app page always has the switch, it shows "
        'before the first question too', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      await openWith(tester, 'notAsked');
      expect(action, findsOneWidget);
    });

    testWidgets('leads to System Settings once the microphone is refused', (
      tester,
    ) async {
      await openWith(tester, 'denied');
      expect(action, findsOneWidget);
    });

    for (final (scale, under) in [(2.0, true), (1.0, false)]) {
      testWidgets('at ${scale}x text the action sits '
          '${under ? 'under' : 'beside'} the words, which keep that size', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await openWith(tester, 'denied');
        final row = find.byKey(const ValueKey('suggestion-microphone'));
        final copy = find.descendant(
          of: row,
          matching: find.byType(SettingsRowCopy),
        );
        final words = tester.getRect(copy);
        final button = tester.getRect(action);
        if (under) {
          expect(button.top, greaterThanOrEqualTo(words.bottom));
          expect(button.right, closeTo(words.right, 40));
        } else {
          expect(button.left, greaterThanOrEqualTo(words.right));
          expect(button.top, lessThan(words.bottom));
        }
        final line = tester.widget<SettingsRowCopy>(copy).subtitle!;
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: copy, matching: find.text(line)),
        );
        expect(paragraph.textScaler.scale(10), closeTo(10 * scale, 0.01));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets("General's count points to the suggestion's row, and both go "
        'once the microphone is allowed', (tester) async {
      await openWith(tester, 'denied');
      final general = find.byKey(const ValueKey('settings-section-general'));
      final row = find.byKey(const ValueKey('suggestion-microphone'));
      final dot = find.byKey(const ValueKey('settings-attention-dot'));
      expect(
        find.descendant(of: general, matching: find.text('1')),
        findsOneWidget,
      );
      expect(find.descendant(of: row, matching: dot), findsOneWidget);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (call) async => {
              'microphone': 'allowed',
              'speechRecognition': 'allowed',
              'camera': 'allowed',
              'reminders': 'allowed',
              'appleNotes': 'allowed',
            },
          );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(row, findsNothing);
      expect(dot, findsNothing);
      expect(
        find.descendant(of: general, matching: find.text('1')),
        findsNothing,
      );
    });

    testWidgets("on a phone's list the suggestion carries the dot itself, and "
        'General, which no longer holds it, counts nothing', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      await openWith(tester, 'denied', asSheet: true);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('suggestion-microphone')),
          matching: find.byKey(const ValueKey('settings-attention-dot')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('settings-section-general')),
          matching: find.text('1'),
        ),
        findsNothing,
      );
    });

    testWidgets('× hides it for good, and General stops counting it', (
      tester,
    ) async {
      await openWith(tester, 'denied');
      Finder count(String n) => find.descendant(
        of: find.byKey(const ValueKey('settings-section-general')),
        matching: find.text(n),
      );
      expect(count('1'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('suggestion-microphone-dismiss')),
      );
      await tester.pumpAndSettle();
      expect(action, findsNothing);
      expect(count('1'), findsNothing);

      prefs = LayoutPrefs(store)..load();
      expect(prefs.settingsSuggestionsDismissed, contains('microphone'));
      await tester.pumpWidget(const SizedBox());
      await openWith(tester, 'denied');
      expect(action, findsNothing);
    });

    testWidgets('a phone has no ×: a suggestion goes once it is done', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      await openWith(tester, 'denied');
      expect(action, findsOneWidget);
      expect(
        find.byKey(const ValueKey('suggestion-microphone-dismiss')),
        findsNothing,
      );
      expect(
        find.text('Each suggestion goes away once it’s done.'),
        findsOneWidget,
      );
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      testWidgets('on ${platform.name}, its button takes a whole fingertip '
          'inside its row, around the same pill', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        await openWith(tester, 'denied');
        final target = tester.getSize(action);
        expect(target.width, greaterThanOrEqualTo(44));
        expect(target.height, greaterThanOrEqualTo(44));
        final pill = tester.getSize(
          find.descendant(of: action, matching: find.byType(Material)).first,
        );
        expect(
          pill.height,
          platform == TargetPlatform.android
              ? 40
              : SettingsMetrics.controlHeight,
        );
        final row = find.ancestor(
          of: action,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.constraints?.minHeight ==
                    SettingsMetrics.describedRowHeight + 4,
          ),
        );
        final rowRect = tester.getRect(row.first);
        final targetRect = tester.getRect(action);
        expect(rowRect.top + 8, lessThanOrEqualTo(targetRect.top));
        expect(targetRect.bottom, lessThanOrEqualTo(rowRect.bottom - 8));
      });
    }

    testWidgets('Kapy AI without the internet is offered until it is '
        'downloaded, and Download starts it', (tester) async {
      final wasAvailable = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = wasAvailable);
      final ai = FakeKapyAi(
        deviceState: const DeviceModelState(
          status: DeviceModelStatus.notDownloaded,
          model: FakeKapyAi.gemma,
          totalBytes: 2600000000,
        ),
      );
      await openWith(tester, 'allowed', kapyAi: ai);
      expect(find.text('Use Kapy AI without the internet'), findsOneWidget);
      expect(find.text('A one-time 2.6 GB download'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('suggestion-kapy-device-model-action')),
      );
      expect(ai.calls, contains('downloadDeviceModel'));

      await tester.pumpWidget(const SizedBox());
      await openWith(
        tester,
        'allowed',
        kapyAi: FakeKapyAi(
          deviceState: const DeviceModelState(
            status: DeviceModelStatus.ready,
            model: FakeKapyAi.gemma,
          ),
        ),
      );
      expect(find.text('Use Kapy AI without the internet'), findsNothing);
    });
  });

  group('a setting off its default', () {
    final reset = find.byKey(const ValueKey('settings-reset'));
    final dot = find.byKey(const ValueKey('settings-attention-dot'));
    Finder resetIn(String row) =>
        find.descendant(of: find.byKey(ValueKey(row)), matching: reset);

    testWidgets('shows its own ↺ on its row and no dot in the list, and ↺ '
        'puts the default back', (tester) async {
      prefs.theme = AppTheme.graphite;
      prefs.markdownEnabled = false;
      prefs.numberSystem = NumberSystem.indian;
      await _open(tester, section: SettingsSection.appearance);
      expect(dot, findsNothing);
      expect(resetIn('theme-setting'), findsOneWidget);
      expect(resetIn('mode-setting'), findsNothing);

      await tester.tap(resetIn('theme-setting'));
      await tester.pumpAndSettle();
      expect(prefs.theme, AppTheme.riverbank);
      expect(reset, findsNothing);

      // A switch off its default gets the same ↺, which flips it back.
      await tester.tap(find.byKey(const ValueKey('settings-section-notes')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(resetIn('markdown-toggle'));
      await tester.tap(resetIn('markdown-toggle'));
      await tester.pumpAndSettle();
      expect(prefs.markdownEnabled, isTrue);
      expect(resetIn('markdown-toggle'), findsNothing);

      // A choice put back from General leaves nothing marked anywhere.
      await tester.tap(find.byKey(const ValueKey('settings-section-general')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(resetIn('number-format-setting'));
      await tester.tap(resetIn('number-format-setting'));
      await tester.pumpAndSettle();
      expect(prefs.numberSystem, NumberSystem.auto);
      expect(reset, findsNothing);
      expect(dot, findsNothing);
    });

    testWidgets('is not marked in search results', (tester) async {
      prefs.theme = AppTheme.graphite;
      await _open(tester, section: SettingsSection.general);
      await tester.enterText(
        find.byKey(const ValueKey('settings-search')),
        'Theme',
      );
      await tester.pumpAndSettle();
      final result = find.byKey(
        const ValueKey('settings-search-result-theme-setting'),
      );
      expect(result, findsOneWidget);
      expect(find.descendant(of: result, matching: reset), findsNothing);
      expect(dot, findsNothing);
    });

    testWidgets('a choice about what leaves the device has no ↺, so turning '
        'sharing off never looks like something to undo', (tester) async {
      prefs.shareUsageCounts = false;
      await _open(tester, section: SettingsSection.privacy);
      final row = find.byKey(const ValueKey('share-usage-counts'));
      await tester.ensureVisible(row);
      expect(find.descendant(of: row, matching: reset), findsNothing);
    });

    testWidgets('a shortcut given other keys keeps its own reset, and its '
        'section no dot', (tester) async {
      ShortcutPrefs(store)
        ..load()
        ..clear(ShortcutAction.toggleResults);
      await _open(tester, section: SettingsSection.shortcuts);
      expect(resetIn('shortcut-row-toggleResults'), findsOneWidget);
      expect(dot, findsNothing);
    });
  });

  group('what needs you', () {
    final dot = find.byKey(const ValueKey('settings-attention-dot'));
    Finder dotIn(Finder of) => find.descendant(of: of, matching: dot);
    Finder section(String name) =>
        find.byKey(ValueKey('settings-section-$name'));
    final keyRow = find.byKey(
      ValueKey(kapyAccountRowId(KapyAccountKind.openRouter)),
    );

    KapyAccountState openRouter(KapyAccountStatus status) => KapyAccountState(
      kind: KapyAccountKind.openRouter,
      status: status,
      detail: 'sk-or-1234',
    );

    testWidgets('a key that stopped working puts a dot beside Kapy AI and on '
        'its row, and both go once it works again', (tester) async {
      final wasAvailable = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = wasAvailable);
      final ai = FakeKapyAi(accountList: [openRouter(KapyAccountStatus.error)]);
      await _open(tester, section: SettingsSection.general, kapyAi: ai);
      expect(dotIn(section('kapyAi')), findsOneWidget);
      expect(dot, findsOneWidget);

      await tester.tap(section('kapyAi'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(keyRow);
      expect(dotIn(keyRow), findsOneWidget);

      ai.set(accounts: [openRouter(KapyAccountStatus.connected)]);
      await tester.pumpAndSettle();
      expect(dot, findsNothing);
    });

    testWidgets('a key never added, or Codex signed out on this computer, '
        'needs nothing', (tester) async {
      final wasAvailable = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = wasAvailable);
      await _open(
        tester,
        section: SettingsSection.kapyAi,
        kapyAi: FakeKapyAi(
          accountList: [
            openRouter(KapyAccountStatus.notConnected),
            const KapyAccountState(
              kind: KapyAccountKind.codex,
              status: KapyAccountStatus.error,
              trouble: KapyToolTrouble.signedOut,
            ),
          ],
        ),
      );
      expect(dot, findsNothing);
    });
  });

  group('Name new notes automatically', () {
    final row = find.byKey(const ValueKey('auto-titles-toggle'));

    Future<NoteNamer> open(WidgetTester tester, TitleModel model) async {
      final namer = NoteNamer(
        notes: notes,
        prefs: prefs,
        model: model,
        mayName: (_) => true,
      );
      addTearDown(namer.dispose);
      await _open(tester, section: SettingsSection.notes, namer: namer);
      await tester.scrollUntilVisible(
        row,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      return namer;
    }

    SettingsSwitch switchIn(WidgetTester tester) =>
        tester.widget<SettingsSwitch>(
          find.descendant(of: row, matching: find.byType(SettingsSwitch)),
        );

    testWidgets('is off by default with a model on the device, and turns on', (
      tester,
    ) async {
      await open(tester, _Titles());
      expect(
        find.descendant(
          of: row,
          matching: find.text('Name new notes automatically'),
        ),
        findsOneWidget,
      );
      expect(switchIn(tester).value, isFalse);
      expect(switchIn(tester).enabled, isTrue);

      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(prefs.autoTitlesEnabled, isTrue);
      expect(switchIn(tester).value, isTrue);
    });

    testWidgets('without a model it is off and disabled, and says why', (
      tester,
    ) async {
      const why = 'Turn on Apple Intelligence in System Settings to use this';
      await open(tester, _Titles(why));
      expect(
        find.descendant(of: row, matching: find.text(why)),
        findsOneWidget,
      );
      expect(switchIn(tester).value, isFalse);
      expect(switchIn(tester).enabled, isFalse);

      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(prefs.autoTitlesEnabled, isFalse, reason: 'nothing to turn on');
    });

    testWidgets('is left out where nothing names notes', (tester) async {
      await _open(tester, section: SettingsSection.notes);
      expect(row, findsNothing);
    });
  });

  testWidgets('Notes asks before deleting again after "Don’t ask again"', (
    tester,
  ) async {
    prefs.askBeforeDeleting = false;
    await _open(tester, section: SettingsSection.notes);

    final toggle = find.byKey(const ValueKey('ask-before-deleting-toggle'));
    await tester.scrollUntilVisible(
      toggle,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(
      find.descendant(
        of: toggle,
        matching: find.text('Ask before deleting a note'),
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Deleted notes wait in Recently deleted for 30 days. A note shared '
        'with others always asks.',
      ),
      findsOneWidget,
      reason: 'what deleting keeps is said in the group footer',
    );
    expect(
      tester
          .widget<SettingsSwitch>(
            find.descendant(of: toggle, matching: find.byType(SettingsSwitch)),
          )
          .value,
      isFalse,
    );

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(prefs.askBeforeDeleting, isTrue);
    expect(store.data['askBeforeDeleting.v1'], isTrue);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('on a ${platform.name} phone, Ask before deleting is off by '
        'default and says what asks anyway, and turning it on brings the '
        'question back (KAP-1049)', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      prefs.load();
      await _open(tester, section: SettingsSection.notes, asSheet: true);

      final toggle = find.byKey(const ValueKey('ask-before-deleting-toggle'));
      await tester.scrollUntilVisible(
        toggle,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(
        find.text(
          'Deleted notes wait in Recently deleted for 30 days. Deleting '
          'several at once, or a note shared with others, always asks.',
        ),
        findsOneWidget,
      );
      SettingsSwitch toggleSwitch() => tester.widget<SettingsSwitch>(
        find.descendant(of: toggle, matching: find.byType(SettingsSwitch)),
      );
      expect(toggleSwitch().value, isFalse);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(prefs.askBeforeDeleting, isTrue);
      expect(store.data['askBeforeDeleting.v1'], isTrue);
      expect(toggleSwitch().value, isTrue);
    });
  }

  group('Hidden Notes', () {
    testWidgets('the switch lives in Privacy & data and still shows the '
        'folder', (tester) async {
      await _open(tester, section: SettingsSection.privacy);

      final toggle = find.byKey(const ValueKey('hidden-notes-sidebar-toggle'));
      await tester.scrollUntilVisible(
        toggle,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(prefs.hiddenFolderVisible, isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(prefs.hiddenFolderVisible, isFalse);

      await tester.tap(find.byKey(const ValueKey('settings-section-notes')));
      await tester.pumpAndSettle();
      expect(toggle, findsNothing, reason: 'Notes no longer carries it');
    });

    testWidgets('Change PIN shows only where a PIN unlocks them', (
      tester,
    ) async {
      await _open(
        tester,
        section: SettingsSection.privacy,
        hiddenNotes: _Gate(pin: false),
      );
      expect(
        find.byKey(const ValueKey('change-pin'), skipOffstage: false),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox());
      final gate = _Gate(pin: true);
      await _open(tester, section: SettingsSection.privacy, hiddenNotes: gate);
      final button = find.byKey(const ValueKey('change-pin-button'));
      await tester.scrollUntilVisible(
        button,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(gate.changes, 1);
    });
  });

  group('engines by plan', () {
    testWidgets('free runs voice on this device without forgetting the '
        'saved choice', (tester) async {
      final (voice, access) = await _freeVoice(tester);
      await _open(
        tester,
        section: SettingsSection.voice,
        voicePrefs: voice,
        cloudAccess: access,
      );

      expect(find.text('Online speech to text is on Pro'), findsOneWidget);
      expect(find.text('Online summaries are on Pro'), findsOneWidget);
      expect(_segment(tester, 'transcribe-with-cloud').enabled, isFalse);
      expect(_segment(tester, 'summarise-with-cloud').enabled, isFalse);
      // What the person chose stays saved for the day they have Pro.
      expect(voice.transcriptEngine, TranscriptEngine.cloud);
      expect(voice.summaryEngine, SummaryEngine.cloud);
    });

    testWidgets('a language this device cannot transcribe keeps the cloud', (
      tester,
    ) async {
      final (voice, access) = await _freeVoice(tester, language: 'hi');
      await _open(
        tester,
        section: SettingsSection.voice,
        voicePrefs: voice,
        cloudAccess: access,
      );

      expect(
        find.text(
          "Online is used for Hindi, which this device can't transcribe",
        ),
        findsOneWidget,
      );
      expect(find.text('Online summaries are on Pro'), findsOneWidget);
    });

    testWidgets('Linux summarises in the cloud, with nothing on the device', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      final (voice, access) = await _freeVoice(tester);
      await _open(
        tester,
        section: SettingsSection.voice,
        voicePrefs: voice,
        cloudAccess: access,
      );

      expect(find.byKey(const ValueKey('summarise-with-device')), findsNothing);
      expect(find.byKey(const ValueKey('local-summary-line')), findsNothing);
      expect(find.text('Online summaries are on Pro'), findsOneWidget);
    });
  });

  testWidgets('the preview writes numbers the way they are set', (
    tester,
  ) async {
    prefs.numberSystem = NumberSystem.indian;
    await _open(tester, section: SettingsSection.notes);

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('appearance-preview')),
        matching: find.text(ResultFormatter.sample(DigitGrouping.indian)),
      ),
      findsOneWidget,
    );
  });

  // A capsule 32 × 18, as p-J-0 draws it, with a white knob 14 across when
  // on and 12 when off. The knob stays white on both sides; it is read by
  // its position, not by its contrast on orange.
  for (final dark in const [true, false]) {
    for (final value in const [false, true]) {
      testWidgets('the switch on a ${dark ? 'dark' : 'light'} side, '
          '${value ? 'on' : 'off'}', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? KapyTheme.dark() : KapyTheme.light(),
            home: Center(child: SettingsSwitch(value: value)),
          ),
        );
        await tester.pumpAndSettle();

        final palette = tester.element(find.byType(SettingsSwitch)).palette;
        final indicator = find.byKey(
          const ValueKey('compact-switch-indicator'),
        );
        expect(tester.getSize(indicator), const Size(32, 18));
        final knob = find.descendant(
          of: indicator,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                (widget.decoration as BoxDecoration?)?.shape == BoxShape.circle,
          ),
        );
        expect(
          tester.getSize(knob),
          value ? const Size.square(14) : const Size.square(12),
        );
        expect(
          (tester.widget<Container>(knob).decoration! as BoxDecoration).color,
          palette.switchThumb,
        );
        final track =
            tester.widget<AnimatedContainer>(indicator).decoration!
                as BoxDecoration;
        expect(
          track.color,
          value ? palette.accentFill : palette.controlBackground,
        );
      });
    }
  }

  // A button with nothing to do has its words in the tertiary ink on the
  // quiet disabled fill, whatever its kind, so it differs from every live
  // button in both (KAP-833).
  group('a disabled row button', () {
    double ratio(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
    }

    Color label(WidgetTester tester, String text) => tester
        .renderObject<RenderParagraph>(find.text(text))
        .text
        .style!
        .color!;
    Color fill(WidgetTester tester, String text) => tester
        .widget<Material>(
          find
              .ancestor(of: find.text(text), matching: find.byType(Material))
              .first,
        )
        .color!;

    for (final platform in const [
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
    ]) {
      for (final theme in AppTheme.values) {
        for (final dark in const [false, true]) {
          for (final contrast in const [false, true]) {
            final side = dark ? 'dark' : 'light';
            testWidgets('on ${platform.name}, ${theme.name} $side'
                '${contrast ? ' with more contrast' : ''}', (tester) async {
              AppPlatform.debugTargetPlatformOverride = platform;
              addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
              await tester.pumpWidget(
                MaterialApp(
                  theme: dark
                      ? KapyTheme.dark(theme: theme, increaseContrast: contrast)
                      : KapyTheme.light(
                          theme: theme,
                          increaseContrast: contrast,
                        ),
                  home: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SettingsRowButton(
                          label: 'Download',
                          onPressed: null,
                          prominent: true,
                        ),
                        SettingsRowButton(
                          label: 'Get Pro',
                          onPressed: () {},
                          prominent: true,
                        ),
                        const SettingsRowButton(label: 'Sync', onPressed: null),
                        SettingsRowButton(label: 'Export', onPressed: () {}),
                        const SettingsRowButton(
                          label: 'Delete',
                          onPressed: null,
                          destructive: true,
                        ),
                        SettingsRowButton(
                          label: 'Remove',
                          onPressed: () {},
                          destructive: true,
                        ),
                      ],
                    ),
                  ),
                ),
              );
              await tester.pumpAndSettle();

              final context = tester.element(find.text('Download'));
              final palette = context.palette;
              final danger = Theme.of(context).colorScheme.error;

              for (final off in ['Download', 'Sync', 'Delete']) {
                expect(label(tester, off), palette.textTertiary, reason: off);
              }
              expect(
                fill(tester, 'Download'),
                palette.controlBackground.withValues(alpha: 0.55),
              );
              expect(
                fill(tester, 'Sync'),
                palette.controlBackground.withValues(alpha: 0.55),
              );
              expect(
                fill(tester, 'Delete'),
                palette.controlBackground.withValues(alpha: 0.55),
              );

              expect(label(tester, 'Get Pro'), palette.onAccent);
              expect(fill(tester, 'Get Pro'), palette.accentFill);
              expect(label(tester, 'Export'), palette.textPrimary);
              expect(fill(tester, 'Export'), palette.controlBackground);
              expect(fill(tester, 'Remove'), palette.controlBackground);
              // Live red words read at AA on the fill wherever a row sits,
              // further with more contrast, and stay red (KAP-921): the
              // palette's red words (KAP-923), under a wash of the danger
              // red itself, which themes_test pins them against.
              final red = label(tester, 'Remove');
              expect(red, palette.dangerText);
              final remove = tester.widget<TextButton>(
                find.ancestor(
                  of: find.text('Remove'),
                  matching: find.byType(TextButton),
                ),
              );
              expect(
                remove.style!.overlayColor!.resolve({WidgetState.pressed}),
                danger.withAlpha(0x1A),
              );
              for (final ground in [
                palette.cardBackground,
                palette.sidebarBackground,
                palette.editorBackground,
              ]) {
                expect(
                  ratio(
                    red,
                    Color.alphaBlend(palette.controlBackground, ground),
                  ),
                  greaterThanOrEqualTo(contrast ? 6.0 : 4.5),
                );
              }
              final hue = HSVColor.fromColor(red);
              expect(hue.hue, anyOf(lessThan(12), greaterThan(348)));
              expect(hue.saturation, greaterThan(0.3));
              expect(
                HSVColor.fromColor(danger).hue - hue.hue,
                closeTo(0, 2),
                reason: "the theme's own red, only lighter or darker",
              );

              expect(label(tester, 'Download'), isNot(palette.onAccent));
              expect(fill(tester, 'Download'), isNot(palette.accentFill));
              expect(fill(tester, 'Download'), isNot(fill(tester, 'Export')));
              expect(label(tester, 'Sync'), isNot(label(tester, 'Export')));
              expect(fill(tester, 'Sync'), isNot(fill(tester, 'Export')));
            });
          }
        }
      }
    }
  });
}
