import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:kapy_notes/core/talk_in_build.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_memory.dart';
import 'package:kapy_notes/ai/note_actions.dart' show kapyAiResearch;
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/escape_key.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/data/voice_prefs.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/billing/pro_sheet.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/results_gutter.dart' show ResultChip;
import 'package:kapy_notes/ui/floating_glass.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_conversation.dart'
    show KapyAiEmpty, KapySuggestion;
import 'package:kapy_notes/sync/device_name.dart' show thisDeviceWord;
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_picker.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ask_bar.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_parts.dart'
    show kapyAiHintBesideNote;
import 'package:kapy_notes/ui/window_pane.dart';

import 'app_test.dart' show pressShortcut;
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_settings.dart';
import 'package:kapy_notes/ui/page_pane.dart';
import 'package:kapy_notes/ui/split_view.dart' show PageStart;
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:kapy_notes/ui/sidebar.dart' show SidebarSearchField;
import 'package:material_ui/material_ui.dart';

import 'billing/billing_fakes.dart';
import 'fake_kapy_ai.dart';
import 'support/note_driver.dart';
import 'sync/fake_server.dart';
import 'test_fonts.dart';

/// Where Kapy AI sits in the app: the button, the shortcut, the panel beside
/// the page and over it, the phone's sheet, and Settings. Every one of them
/// is absent in a build that does not carry Kapy AI.

class KapyAiTestStore extends LocalStore {
  KapyAiTestStore() : super(fileName: 'kapy-ai-app-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

late KapyAiTestStore store;
late NotesStore notes;
late LayoutPrefs prefs;
late ShortcutPrefs shortcuts;
late FakeKapyAi ai;

const _windowMaterial = MethodChannel('kapynotes/window_material');

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(1500, 800),
  TargetPlatform platform = TargetPlatform.macOS,
  bool sidebar = false,
  FolderStore? folders,
  Account? account,
  HiddenNotesGate? hiddenNotesGate,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await notes.load();
  prefs.load();
  if (prefs.sidebarVisible != sidebar) prefs.toggleSidebar();
  shortcuts.load();
  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: prefs,
      shortcuts: shortcuts,
      kapyAi: ai,
      folders: folders,
      account: account,
      hiddenNotesGate: hiddenNotesGate,
    ),
  );
  await tester.pumpAndSettle();
}

/// Hidden Notes open at once, as after Touch ID.
class _OpenHiddenGate implements HiddenNotesGate {
  @override
  Future<bool> ensureConfigured(BuildContext context) async => true;

  @override
  Future<bool> isConfigured() async => true;

  @override
  Future<bool> unlock(BuildContext context) async => true;

  @override
  Future<bool> usesPin() async => false;

  @override
  Future<bool> changePin(BuildContext context) async => false;
}

Finder get _button => find.byKey(const ValueKey('page-kapy-ai'));
Finder get _panel => find.byKey(const ValueKey('kapy-ai-panel'));
Finder get _bar => find.byKey(const ValueKey('kapy-page-bar'));

/// On a phone, Kapy AI about the note on screen: its pill opens the ask box
/// (KAP-1000), and Sum it up asks there, the answer resting over the note.
Future<void> _askAboutNoteOnPhone(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('kapy-note-pill-ask')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Sum it up'));
}

Future<void> _chord(
  WidgetTester tester,
  LogicalKeyboardKey letter, {
  bool shift = false,
}) async {
  final key = AppPlatform.isMacOS
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(key);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyDownEvent(letter);
  await tester.sendKeyUpEvent(letter);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(key);
  await tester.pumpAndSettle();
}

Future<void> _toggleWithKeys(WidgetTester tester) =>
    _chord(tester, LogicalKeyboardKey.keyJ);

/// Search's chord, ⌘K or Ctrl+K.
Future<void> _search(WidgetTester tester) =>
    _chord(tester, LogicalKeyboardKey.keyK);

Future<void> _openSettings(
  WidgetTester tester, {
  KapyAi? kapyAi,
  SettingsSection section = SettingsSection.kapyAi,
  String? reveal,
  TargetPlatform platform = TargetPlatform.macOS,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view.physicalSize = const Size(1000, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: SettingsDialog(
          layoutPrefs: prefs,
          shortcuts: shortcuts..load(),
          rates: RatesRepository(store),
          notes: notes,
          voicePrefs: VoicePrefs(store)..load(),
          kapyAi: kapyAi,
          section: section,
          reveal: reveal,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The answer of a Settings confirm sheet is a red button, so that it cannot
/// be mistaken for the Cancel beside it.
void expectRedSheetAction(WidgetTester tester, Finder button) {
  expect(
    tester.widget<TextButton>(button).style?.backgroundColor?.resolve({}),
    const Color(0xFFC93B36),
  );
}

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
    store = KapyAiTestStore();
    notes = NotesStore(store, now: () => DateTime(2026, 11, 17, 16, 40));
    prefs = LayoutPrefs(store);
    shortcuts = ShortcutPrefs(store);
    ai = FakeKapyAi();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_windowMaterial, (call) async => false);
  });
  tearDown(() {
    kapyAiAvailable = wasAvailable;
    ai.dispose();
  });

  group('Kapy AI Cloud without Pro, in the app', () {
    /// A signed-out account with billing, and the panel open on a question
    /// Kapy AI Cloud won't answer.
    Future<Finder> lockedCard(WidgetTester tester) async {
      final state = SyncState(store);
      final account = Account(
        auth: FakeAuth(),
        syncApi: (_) => FakeApi(FakeServer()),
        keys: KeyStore(InMemorySecureStore()),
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
      )..billing = billingFor(FakeSession(), FakeBillingApi());
      addTearDown(account.dispose);
      final at = DateTime(2026, 11, 26, 9, 41);
      ai.set(
        current: KapyChat(
          id: 'c',
          title: 'Lisbon?',
          createdAt: at,
          updatedAt: at,
          model: KapyModel.cloud,
          messages: [
            KapyMessage(id: 'q', role: KapyRole.user, text: 'Lisbon?', at: at),
          ],
        ),
        pending: const KapyCloudLocked(signIn: true, upgrade: true),
      );
      notes.create(body: 'Trip budget\n900 flights');
      await _pump(tester, account: account);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      return find.byKey(const ValueKey('kapy-ai-notice'));
    }

    testWidgets('Sign in opens Settings at Account & sync', (tester) async {
      final notice = await lockedCard(tester);
      await tester.tap(
        find.descendant(of: notice, matching: find.text('Sign in')),
      );
      await tester.pumpAndSettle();
      final settings = tester.widget<SettingsDialog>(
        find.byType(SettingsDialog),
      );
      expect(settings.section, SettingsSection.account);
    });

    // KAP-859: the line naming the apps that answer without Pro has Connect,
    // and it and Use your own account land on the app's row in Kapy AI.
    testWidgets('Connect and Use your own account open Settings at Kapy AI, '
        'on the app to connect', (tester) async {
      ai.accountList = const [
        KapyAccountState(
          kind: KapyAccountKind.codex,
          status: KapyAccountStatus.notConnected,
        ),
        KapyAccountState(
          kind: KapyAccountKind.openRouter,
          status: KapyAccountStatus.notConnected,
        ),
      ];
      final notice = await lockedCard(tester);
      for (final button in [
        find.byKey(const ValueKey('kapy-ai-connect')),
        find.descendant(
          of: notice,
          matching: find.text('Use your own account'),
        ),
      ]) {
        await tester.tap(button);
        await tester.pumpAndSettle();
        final settings = tester.widget<SettingsDialog>(
          find.byType(SettingsDialog),
        );
        expect(settings.section, SettingsSection.kapyAi);
        expect(settings.reveal, kapyAccountRowId(KapyAccountKind.codex));
        expect(
          find.byKey(ValueKey(kapyAccountRowId(KapyAccountKind.codex))),
          findsOneWidget,
        );
        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();
        expect(find.byType(SettingsDialog), findsNothing);
      }
    });

    testWidgets('Upgrade opens the Pro sheet', (tester) async {
      final notice = await lockedCard(tester);
      await tester.tap(
        find.descendant(of: notice, matching: find.text('Upgrade')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ProSheet), findsOneWidget);
    });
  });

  group('on the page', () {
    testWidgets('Add to note follows the note on screen, '
        'right after another is opened', (tester) async {
      final at = DateTime(2026, 11, 17, 12);
      ai.set(
        model: KapyModel.cloud,
        current: KapyChat(
          id: 'c1',
          title: 'Words',
          createdAt: at,
          updatedAt: at,
          model: KapyModel.cloud,
          messages: [
            KapyMessage(id: 'q', role: KapyRole.user, text: 'Q?', at: at),
            KapyMessage(
              id: 'a',
              role: KapyRole.assistant,
              text: 'Answer words',
              at: at,
              model: KapyModel.cloud,
            ),
          ],
        ),
      );
      notes.create(body: 'Alpha note\none');
      notes.create(body: 'Bravo note\ntwo');
      await _pump(tester, sidebar: true);
      await tester.tap(_button);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Alpha note').last);
      await tester.pumpAndSettle();
      final panel = tester.widget<KapyAiPanel>(find.byType(KapyAiPanel));
      expect(panel.addToNoteTitle, 'Alpha note');
      expect(panel.onAddToNote, isNotNull);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-add-to-note')));
      await tester.pumpAndSettle();
      expect(
        notes.notes.firstWhere((note) => note.title == 'Alpha note').body,
        contains('Answer words'),
      );
      await tester.pump(const Duration(seconds: 5));
    });

    // KAP-1050: nothing is tagged by itself. Kapy AI reads every note, the
    // open one first when the question is about it.
    testWidgets('opened from a note, no chip comes by itself and the box '
        'says it can change this one', (tester) async {
      notes.create(body: 'New Note\n5 lakh rupees');
      await _pump(tester);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
      expect(find.textContaining('This note'), findsNothing);
      expect(find.text(kapyAiHintBesideNote), findsOneWidget);
    });

    testWidgets('the button opens and closes the panel beside the page, '
        'with no line under the composer about its keys', (tester) async {
      notes.create(body: 'Trip budget\n900 flights');
      await _pump(tester);

      expect(_button, findsOneWidget);
      expect(_panel, findsNothing);

      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ai-overlay')), findsNothing);
      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
      expect(find.textContaining('opens and closes Kapy AI'), findsNothing);
      expect(
        tester
            .widget<Tooltip>(
              find
                  .descendant(of: _button, matching: find.byType(Tooltip))
                  .first,
            )
            .message,
        contains('J'),
      );

      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
    });

    testWidgets('the list has no sparkle of its own: the page asks, with '
        'the list shown and no note open too', (tester) async {
      await _pump(tester, sidebar: true);

      expect(find.byKey(const ValueKey('sidebar-ask-kapy')), findsNothing);
      expect(_button, findsOneWidget);
      expect(_bar, findsOneWidget);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);
    });

    testWidgets('with a note open, the bar and the page both ask', (
      tester,
    ) async {
      notes.create(body: 'Trip budget');
      await _pump(tester, sidebar: true);

      expect(_bar, findsOneWidget);
      expect(_button, findsOneWidget);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
    });

    group('the note on screen goes with the question, untagged', () {
      final field = find.byKey(const ValueKey('kapy-ai-field'));

      Future<void> openNote(WidgetTester tester, String title) async {
        await tester.tap(find.text(title).first);
        await tester.pumpAndSettle();
      }

      testWidgets('switching notes moves it, and the question goes with the '
          'note on screen', (tester) async {
        final todos = notes.create(body: 'Todos\nReach out to support');
        final requirements = notes.create(
          body: 'Requirements\n5 kW rooftop system',
        );
        await _pump(tester, sidebar: true);
        await openNote(tester, 'Todos');
        await tester.tap(_button);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);

        await openNote(tester, 'Requirements');
        expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);

        await tester.enterText(field, 'Is this set right?');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('kapy-ai-send')));
        await tester.pumpAndSettle();
        expect(ai.calls.last, 'ask:Is this set right?:${requirements.id}');
        expect(ai.askedMentions.last, isEmpty);

        ai.set(answering: false);
        await openNote(tester, 'Todos');
        await tester.enterText(field, 'What is open?');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('kapy-ai-send')));
        await tester.pumpAndSettle();
        expect(ai.calls.last, 'ask:What is open?:${todos.id}');
      });

      testWidgets('an old chat opened beside a note asks with that note on '
          'screen', (tester) async {
        final at = DateTime(2026, 11, 19, 8);
        ai.chatList = [
          KapyChat(
            id: 'old',
            title: 'Inverter sizing',
            createdAt: at,
            updatedAt: at,
            model: KapyModel.cloud,
            messages: [
              KapyMessage(
                id: 'q',
                role: KapyRole.user,
                text: 'Which inverter?',
                at: at,
              ),
            ],
          ),
        ];
        final requirements = notes.create(body: 'Requirements');
        await _pump(tester, sidebar: true);
        await openNote(tester, 'Requirements');
        await tester.tap(_button);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('kapy-ai-chats')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('kapy-ai-chat-old')));
        await tester.pumpAndSettle();

        expect(find.text('Which inverter?'), findsOneWidget);
        expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
        await tester.enterText(field, 'And the cable?');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('kapy-ai-send')));
        await tester.pumpAndSettle();
        expect(ai.calls.last, 'ask:And the cable?:${requirements.id}');
      });
    });

    testWidgets('with the list hidden the page asks, note or no note', (
      tester,
    ) async {
      await _pump(tester);

      expect(_bar.hitTestable(), findsOneWidget);
      expect(_button, findsOneWidget);
    });

    testWidgets('the bar stays in the Notes views, out of Drawings, whose '
        'canvas keeps its foot free', (tester) async {
      await _pump(tester, sidebar: true);
      expect(_bar, findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('rail-drawings')));
      await tester.pumpAndSettle();
      expect(_bar, findsNothing);

      await tester.tap(find.byKey(const ValueKey('rail-notes')));
      await tester.pumpAndSettle();
      expect(_bar, findsOneWidget);
    });

    testWidgets('on a tablet the bar stands down while the keyboard leaves '
        'the page cramped, and comes back when it goes', (tester) async {
      await _pump(
        tester,
        size: const Size(1180, 820),
        platform: TargetPlatform.iOS,
        sidebar: true,
      );
      expect(_bar, findsOneWidget);

      tester.view.viewInsets = const FakeViewPadding(bottom: 620);
      await tester.pumpAndSettle();
      expect(_bar, findsNothing);

      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(_bar, findsOneWidget);
    });

    testWidgets("while the panel is open the bar is its composer, at the "
        "panel's foot, so there is one place to ask", (tester) async {
      notes.create(body: 'Trip budget');
      await _pump(tester, sidebar: true);
      expect(_bar, findsOneWidget);

      await _toggleWithKeys(tester);
      expect(_panel, findsOneWidget);
      expect(_bar, findsNothing);
      final composer = find.byKey(const ValueKey('kapy-ai-field'));
      expect(composer, findsOneWidget);
      expect(
        tester.getRect(composer).bottom,
        greaterThan(tester.getRect(_panel).bottom - 120),
      );

      await _toggleWithKeys(tester);
      expect(_panel, findsNothing);
      expect(_bar, findsOneWidget);
    });

    testWidgets("the bar names itself and its chord to a screen reader, and "
        'is a button', (tester) async {
      await _pump(tester, sidebar: true);
      expect(
        tester.getSemantics(find.byKey(const ValueKey('kapy-page-bar-open'))),
        isSemantics(
          label: 'Search or ask Kapy',
          hint: AppPlatform.isMacOS ? '⌘K' : 'Ctrl+K',
          isButton: true,
          hasTapAction: true,
        ),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a long note's last line scrolls clear of the bar, and "
        'typing at its end never moves the bar', (tester) async {
      notes.create(
        body: [
          'Trip budget',
          for (var line = 1; line <= 60; line++) 'line $line = $line',
          'total',
        ].join('\n'),
      );
      await _pump(tester, sidebar: true);
      await tester.tap(find.text('Trip budget').first);
      await tester.pumpAndSettle();
      final bar = tester.getRect(_bar);
      final field = find.byType(NoteField);
      expect(
        tester.getRect(field).bottom,
        lessThanOrEqualTo(bar.top),
        reason:
            'the lines scroll inside a page that ends above the bar, so '
            'the caret kept in sight is never under it',
      );
      final scroll = tester.widget<NoteField>(field).scrollController;
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final driver = NoteDriver(tester, field);
      final end = driver.toGlobal(
        driver
            .caretRect(TextPosition(offset: driver.controller.text.length))
            .bottomLeft,
      );
      expect(end.dy, lessThan(bar.top), reason: 'total sits above the bar');

      driver.controller.text = '${driver.controller.text}\neach = total / 2';
      await tester.pumpAndSettle();
      expect(tester.getRect(_bar), bar);
    });

    for (final scale in const [2.0, 3.1]) {
      testWidgets("at the largest text ($scale× and Large), a long note's last "
          'line and its total still scroll clear of the bar', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        notes.create(
          body: [
            'Trip budget',
            for (var line = 1; line <= 30; line++) 'cost$line = $line',
            'total',
          ].join('\n'),
        );
        for (final size in const [Size(1500, 800), Size(1000, 640)]) {
          await _pump(tester, sidebar: true, size: size);
          prefs.appTextSize = AppTextSize.large;
          await tester.pumpAndSettle();
          await tester.tap(find.text('Trip budget').first);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(_bar, findsOneWidget, reason: '$size');
          final bar = tester.getRect(_bar);
          final field = find.byType(NoteField);
          expect(tester.getRect(field).bottom, lessThanOrEqualTo(bar.top));
          final scroll = tester.widget<NoteField>(field).scrollController;
          scroll.jumpTo(scroll.position.maxScrollExtent);
          await tester.pumpAndSettle();
          final driver = NoteDriver(tester, field);
          final end = driver.toGlobal(
            driver
                .caretRect(TextPosition(offset: driver.controller.text.length))
                .bottomLeft,
          );
          expect(end.dy, lessThan(bar.top), reason: '$size: total');
          final chips = find.byType(ResultChip);
          expect(chips, findsWidgets, reason: '$size: results are drawn');
          final last = tester
              .widgetList(chips)
              .map((chip) => tester.getRect(find.byWidget(chip)))
              .reduce((a, b) => a.bottom > b.bottom ? a : b);
          expect(
            last.bottom,
            lessThan(bar.top),
            reason: "$size: the total's result sits above the bar",
          );
        }
      });
    }

    testWidgets('a toast rises above the bar rather than under it', (
      tester,
    ) async {
      notes.create(body: 'Trip budget');
      await _pump(tester, sidebar: true);
      Toast.show(tester.element(_bar), 'Archived “Trip budget”');
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.text('Archived “Trip budget”')).bottom,
        lessThan(tester.getRect(_bar).top),
      );
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets('⌘J opens it, Esc and ✕ close it', (tester) async {
      notes.create(body: 'Trip budget');
      await _pump(tester);

      await _toggleWithKeys(tester);
      expect(_panel, findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);

      await _toggleWithKeys(tester);
      expect(_panel, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-close')));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);

      await _toggleWithKeys(tester);
      await _toggleWithKeys(tester);
      expect(_panel, findsNothing);
    });

    testWidgets('with a tooltip showing in it, one Esc closes the panel', (
      tester,
    ) async {
      EscapeKey.install();
      notes.create(body: 'Trip budget');
      await _pump(tester);
      await _toggleWithKeys(tester);
      expect(_panel, findsOneWidget);

      final chats = find.descendant(
        of: _panel,
        matching: find.byTooltip('New chat'),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(chats.first));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(Overlay),
          matching: find.text('New chat'),
        ),
        findsWidgets,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets(
      'a click elsewhere in it leaves the panel focused, and Esc then '
      'closes it',
      (tester) async {
        notes.create(body: 'Trip budget');
        await _pump(tester);
        await _toggleWithKeys(tester);
        await tester.tap(find.byKey(const ValueKey('kapy-ai-field')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(of: _panel, matching: find.text('Kapy AI')).first,
        );
        await tester.pumpAndSettle();

        expect(FocusManager.instance.primaryFocus?.debugLabel, 'kapy-ai-panel');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(_panel, findsNothing);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'a press in its focused field leaves the field focused throughout',
      (tester) async {
        notes.create(body: 'Trip budget');
        await _pump(tester);
        await _toggleWithKeys(tester);
        final field = find.byKey(const ValueKey('kapy-ai-field'));
        await tester.tap(field);
        await tester.pumpAndSettle();

        final press = await tester.startGesture(tester.getCenter(field));
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'kapy-ai-composer',
        );
        await press.up();
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'kapy-ai-composer',
        );
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets('Esc closes it from the field and from anywhere in it, but '
        'not while an input method is composing', (tester) async {
      notes.create(body: 'Trip budget');
      await _pump(tester);
      final field = find.byKey(const ValueKey('kapy-ai-field'));

      await _toggleWithKeys(tester);
      await tester.tap(field);
      await tester.enterText(field, 'What did I budget?');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_panel, findsNothing, reason: 'Esc in the field');

      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_panel, findsNothing, reason: 'Esc after opening it with a click');

      await tester.tap(_button);
      await tester.pumpAndSettle();
      // Back to the note, then a click on the panel's header, which takes no
      // focus of its own.
      await tester.tap(find.byType(NoteField));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: _panel, matching: find.text('Kapy AI')).first,
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_panel, findsNothing, reason: 'Esc after a click on the header');

      await _toggleWithKeys(tester);
      await tester.tap(field);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'にほ',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 0, end: 2),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget, reason: 'Esc ends the composing first');
    });

    testWidgets('Esc stops an answer being written, then closes', (
      tester,
    ) async {
      notes.create(body: 'Trip budget');
      ai.set(answering: true);
      await _pump(tester);

      await _toggleWithKeys(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(ai.calls, ['stopAnswer']);
      expect(_panel, findsOneWidget);

      ai.set(answering: false);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(ai.calls, ['stopAnswer']);
      expect(_panel, findsNothing);
    });

    testWidgets('on a tablet, a tap in it leaves the keyboard up', (
      tester,
    ) async {
      notes.create(body: 'Trip budget');
      await _pump(
        tester,
        size: const Size(1366, 1024),
        platform: TargetPlatform.iOS,
      );
      await tester.tap(_button);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(NoteField));
      await tester.pumpAndSettle();
      tester.testTextInput.log.clear();

      await tester.tap(
        find.descendant(of: _panel, matching: find.text('Kapy AI')).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kapy-ai-field')));
      await tester.pumpAndSettle();

      expect([
        for (final call in tester.testTextInput.log) call.method,
      ], isNot(contains('TextInput.hide')));
    });

    for (final platform in [TargetPlatform.linux, TargetPlatform.macOS]) {
      for (final sidebar in [false, true]) {
        testWidgets('over a narrow page it fits, down to the smallest window '
            '(${platform.name}, ${sidebar ? 'with' : 'no'} notes list)', (
          tester,
        ) async {
          notes.create(body: 'Trip budget');
          for (final width in [1100.0, 800.0, 640.0, 520.0, 400.0]) {
            await _pump(
              tester,
              size: Size(width, 700),
              platform: platform,
              sidebar: sidebar,
            );
            if (_panel.evaluate().isEmpty) await _toggleWithKeys(tester);
            expect(_panel, findsOneWidget, reason: 'open at $width');
            expect(tester.takeException(), isNull, reason: 'at $width');
            final panel = tester.getRect(_panel);
            final dock = tester.getRect(find.byType(KapyAiDock));
            expect(
              panel.left >= dock.left && panel.right <= dock.right,
              isTrue,
              reason: 'the panel $panel inside $dock at $width',
            );
            expect(panel.left, greaterThanOrEqualTo(0), reason: 'at $width');
          }
        });
      }
    }

    for (final sidebar in [false, true]) {
      testWidgets('where it would leave the page a strip, it takes the whole '
          'page, leads with Back to note in place of ×, and Esc closes it '
          "too (${sidebar ? 'with' : 'no'} notes list)", (tester) async {
        notes.create(body: 'Trip budget');
        for (final width in [400.0, 520.0, 700.0]) {
          await _pump(tester, size: Size(width, 700), sidebar: sidebar);
          if (_panel.evaluate().isEmpty) await _toggleWithKeys(tester);
          final dock = tester.getRect(find.byType(KapyAiDock));
          final overlay = tester.getRect(
            find.byKey(const ValueKey('kapy-ai-overlay')),
          );
          if (dock.width >= kapyAiTakesPageBelow) continue;
          // On a Mac it starts under the row, clear of the window's buttons,
          // and beside the rail rather than under it.
          final start = tester
              .widget<PageStart>(
                find
                    .ancestor(
                      of: find.byType(KapyAiDock),
                      matching: find.byType(PageStart),
                    )
                    .first,
              )
              .start;
          expect(
            overlay.left,
            moreOrLessEquals(dock.left + start),
            reason: 'over the whole page at $width',
          );
          expect(
            dock.right - overlay.right,
            WindowPane.inset,
            reason: 'at $width',
          );
          expect(
            overlay.overlaps(
              Rect.fromLTWH(
                0,
                0,
                WindowChrome.trafficLightsWidth,
                WindowChrome.rowMiddle.value + WindowChrome.buttonSize / 2,
              ),
            ),
            isFalse,
            reason: "clear of the window's buttons at $width",
          );
          expect(find.byTooltip('Back to note'), findsOneWidget);
          expect(find.byTooltip('Close'), findsNothing, reason: 'at $width');
          expect(
            tester.getRect(find.byKey(const ValueKey('kapy-ai-close'))).right,
            lessThan(
              tester.getRect(find.byKey(const ValueKey('kapy-ai-mark'))).left,
            ),
            reason: 'it leads, at $width',
          );
          // What a new chat says reads as it does in the pane, centred.
          final suggestion = tester.getRect(find.byType(KapySuggestion).first);
          expect(
            suggestion.width,
            lessThanOrEqualTo(kapyAiPanelWidth - WindowPane.inset - 48),
            reason: 'at $width',
          );
          expect(
            suggestion.center.dx,
            closeTo(tester.getCenter(find.byType(KapyAiEmpty)).dx, 1),
            reason: 'at $width',
          );
        }
        await tester.tap(find.byKey(const ValueKey('kapy-ai-close')).first);
        await tester.pumpAndSettle();
        expect(_panel, findsNothing);

        await _toggleWithKeys(tester);
        expect(_panel, findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('kapy-ai-field')));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(_panel, findsNothing, reason: 'Esc closes it');
      });
    }

    testWidgets('where it leaves the page as wide as itself, it stands '
        "beside the page, which narrows for it, so the note's totals and "
        'the toolbar stay in sight, and keeps its × (KAPY-35 M1)', (
      tester,
    ) async {
      notes.create(body: 'Trip budget\n2 + 3');
      for (final width in [900.0, 1100.0]) {
        await _pump(tester, size: Size(width, 760));
        if (_panel.evaluate().isEmpty) {
          await tester.tap(_button);
          await tester.pumpAndSettle();
        }
        final dock = tester.getRect(find.byType(KapyAiDock));
        expect(dock.width, greaterThanOrEqualTo(kapyAiTakesPageBelow));
        expect(find.byKey(const ValueKey('kapy-ai-overlay')), findsNothing);
        final panel = tester.getRect(_panel);
        expect(
          tester.getRect(find.byType(PagePane)).right,
          lessThanOrEqualTo(panel.left),
          reason: 'the page beside it at $width',
        );
        expect(
          tester.getRect(_button).right,
          lessThanOrEqualTo(panel.left),
          reason: 'the toolbar in sight at $width',
        );
        expect(
          tester.getRect(find.text('5').last).right,
          lessThanOrEqualTo(panel.left),
          reason: "the note's total in sight at $width",
        );
        expect(find.byTooltip('Close'), findsOneWidget);
        expect(find.byTooltip('Back to note'), findsNothing);
      }
    });

    testWidgets("the pane's header leads with the toolbar button's mark, "
        'and its composer floats on glass', (tester) async {
      notes.create(body: 'Trip budget');
      await _pump(tester);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      final mark = tester.widget<KapyIcon>(
        find.descendant(
          of: _panel,
          matching: find.byKey(const ValueKey('kapy-ai-mark')),
        ),
      );
      final button = tester.widget<KapyIcon>(
        find.descendant(of: _button, matching: find.byType(KapyIcon)).first,
      );
      expect(mark.icon, button.icon);
      expect(
        tester.getRect(find.byKey(const ValueKey('kapy-ai-mark'))).right,
        lessThan(
          tester
              .getRect(
                find.descendant(of: _panel, matching: find.text('Kapy AI')),
              )
              .left,
        ),
      );
      // Its corners share the pane's centre: 18, less the 8 between them.
      expect(
        tester.widget(find.byKey(const ValueKey('kapy-ai-composer-card'))),
        isA<FloatingGlass>().having((glass) => glass.radius, 'radius', 10),
      );
      // No line under the header: the chat fades out under it instead.
      expect(
        find.descendant(
          of: _panel,
          matching: find.byKey(const ValueKey('kapy-ai-header-edge')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a window too narrow for it beside the page has it over the '
        'page', (tester) async {
      notes.create(body: 'Trip budget');
      await _pump(tester, size: const Size(700, 760));

      await tester.tap(_button);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('kapy-ai-overlay')), findsOneWidget);
      expect(_panel, findsOneWidget);
    });

    final notice = find.byKey(const ValueKey('toast-surface'));

    testWidgets('a notice centres on the page between the notes list and the '
        'panel beside it', (tester) async {
      notes.create(body: 'Trip budget');
      await _pump(tester, sidebar: true);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      Toast.show(tester.element(_panel), 'Copied');
      await tester.pumpAndSettle();

      expect(tester.getCenter(notice).dx, _pageCentre(tester));
      expect(
        tester.getRect(notice).right,
        lessThan(tester.getRect(_panel).left),
      );
    });

    testWidgets('a notice centres on the page the panel narrows', (
      tester,
    ) async {
      notes.create(body: 'Trip budget');
      await _pump(tester, size: const Size(1100, 760));
      await tester.tap(_button);
      await tester.pumpAndSettle();
      Toast.show(tester.element(_panel), 'Copied');
      await tester.pumpAndSettle();

      expect(tester.getCenter(notice).dx, _pageCentre(tester));
      expect(
        tester.getRect(notice).right,
        lessThan(tester.getRect(_panel).left),
      );
    });

    testWidgets('a hidden note never gets a chip', (tester) async {
      final note = notes.create(body: 'Private plans');
      notes.hide(note.id);
      await _pump(tester);

      await tester.tap(_button);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
      expect(find.textContaining('Private plans'), findsNothing);
    });

    testWidgets(
      '⇧⌘J starts a new chat from the note, panel open or not, ready to type',
      (tester) async {
        notes.create(body: 'Trip budget');
        await _pump(tester);

        await _chord(tester, LogicalKeyboardKey.keyJ, shift: true);
        expect(_panel, findsOneWidget);
        expect(ai.calls, ['newChat']);
        expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'kapy-ai-composer',
        );

        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await _chord(tester, LogicalKeyboardKey.keyJ, shift: true);
        expect(_panel, findsOneWidget);
        expect(ai.calls, ['newChat', 'newChat']);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'kapy-ai-composer',
        );

        ai.enabled = false;
        await tester.pumpAndSettle();
        await _chord(tester, LogicalKeyboardKey.keyJ, shift: true);
        expect(ai.calls.where((call) => call == 'newChat'), hasLength(2));
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets('turned off in Settings, the button and ⌘J do nothing', (
      tester,
    ) async {
      notes.create(body: 'Trip budget');
      ai.enabled = false;
      await _pump(tester);

      expect(_button, findsNothing);
      expect(_bar, findsOneWidget, reason: 'it still searches');
      await _toggleWithKeys(tester);
      expect(_panel, findsNothing);
    });

    testWidgets('a build without Kapy AI shows nothing of it', (tester) async {
      kapyAiAvailable = false;
      notes.create(body: 'Trip budget');
      await _pump(tester);

      expect(_button, findsNothing);
      expect(
        find.descendant(of: _bar, matching: find.text('Search or ask Kapy')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: _bar,
          matching: find.text('Search notes, tasks and events'),
        ),
        findsOneWidget,
      );
      await _toggleWithKeys(tester);
      expect(_panel, findsNothing);
    });
  });

  group('the large view (KAP-1068)', () {
    Finder large() => find.byKey(const ValueKey('kapy-ai-large'));
    Finder sheet() => find.byKey(const ValueKey('kapy-ai-large-sheet'));

    /// ⌥⌘J on a Mac, Alt+J elsewhere.
    Future<void> optionJ(WidgetTester tester) async {
      final mac = AppPlatform.isMacOS;
      if (mac) await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      if (mac) await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
    }

    bool typing(WidgetTester tester) =>
        tester
            .widget<TextField>(find.byKey(const ValueKey('kapy-ai-field')))
            .focusNode
            ?.hasFocus ??
        false;

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      testWidgets(
        '${platform == TargetPlatform.macOS ? '⌥⌘J' : 'Alt+J'} opens it over '
        'the window, ready to type, and again goes back to the panel',
        (tester) async {
          notes.create(body: 'Trip budget');
          await _pump(tester, platform: platform);

          await optionJ(tester);
          expect(large(), findsOneWidget);
          expect(tester.getRect(sheet()), const Rect.fromLTWH(0, 0, 1500, 800));
          expect(
            tester.getRect(large()),
            const Rect.fromLTWH(24, 24, 1452, 752),
          );
          expect(typing(tester), isTrue);

          await optionJ(tester);
          expect(large(), findsNothing);
          expect(_panel, findsOneWidget);

          // From the panel it is made large in place, the same chat.
          await optionJ(tester);
          expect(large(), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(large(), findsNothing);
          expect(_panel, findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(_panel, findsNothing);
        },
      );
    }

    testWidgets("the panel's Large view makes it large, and × closes Kapy AI", (
      tester,
    ) async {
      notes.create(body: 'Trip budget');
      await _pump(tester);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kapy-ai-large-view')));
      await tester.pumpAndSettle();
      expect(large(), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-close')));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(large(), findsNothing);
      // ⌘J opens the panel again, not the large view.
      await _toggleWithKeys(tester);
      expect(_panel, findsOneWidget);
      expect(large(), findsNothing);
    });

    testWidgets('a key set in Settings opens it in place of ⌥⌘J', (
      tester,
    ) async {
      notes.create(body: 'Trip budget');
      await _pump(tester);
      shortcuts.update(
        ShortcutAction.kapyAiLargeView,
        const ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyL,
          physicalKey: PhysicalKeyboardKey.keyL,
          meta: true,
          shift: true,
        ),
      );
      await tester.pumpAndSettle();
      await optionJ(tester);
      expect(large(), findsNothing);
      await _chord(tester, LogicalKeyboardKey.keyL, shift: true);
      expect(large(), findsOneWidget);
    });
  });

  group('the panel’s header follows where it sits', () {
    final chats = find.byKey(const ValueKey('kapy-ai-chats'));
    final sheet = find.byKey(const ValueKey('kapy-ai-sheet'));
    Finder header() =>
        find.ancestor(of: chats, matching: find.byType(SizedBox)).first;
    TextStyle? titleStyle(WidgetTester tester) => tester
        .widget<Text>(
          find.descendant(
            of: find.ancestor(of: chats, matching: find.byType(Row)).first,
            matching: find.text('Kapy AI'),
          ),
        )
        .style;
    KapyIconData icon(WidgetTester tester) => tester
        .widget<KapyIcon>(
          find.descendant(of: chats, matching: find.byType(KapyIcon)),
        )
        .icon;

    /// Any line drawn along the header's foot.
    Iterable<BorderSide> hairlines(WidgetTester tester) => tester
        .widgetList<DecoratedBox>(
          find.descendant(of: header(), matching: find.byType(DecoratedBox)),
        )
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((decoration) => decoration.border)
        .whereType<Border>()
        .map((border) => border.bottom)
        .where((side) => side != BorderSide.none);

    for (final (platform, size) in [
      (TargetPlatform.macOS, const Size(1500, 800)),
      (TargetPlatform.iOS, const Size(744, 1133)),
      (TargetPlatform.iOS, const Size(1366, 1024)),
      (TargetPlatform.android, const Size(1280, 800)),
    ]) {
      final name =
          '${platform.name} at ${size.width.toInt()}×${size.height.toInt()}';
      testWidgets('docked on $name, it is D10’s, its name handwritten', (
        tester,
      ) async {
        notes.create(body: 'Trip budget\n900 flights\n600 hotel');
        await _pump(tester, size: size, platform: platform);
        await tester.tap(_button);
        await tester.pumpAndSettle();

        expect(_panel, findsOneWidget);
        expect(sheet, findsNothing);
        final style = titleStyle(tester);
        expect(style?.fontFamily, AppFonts.hand);
        expect(style?.fontSize, 17);
        expect(style?.height, 22 / 17);
        expect(
          style?.fontVariations,
          contains(FontVariation('wght', AppWeight.drawn(500))),
        );
        expect(
          icon(tester).paths,
          same(HugeIcons.strokeRoundedTransactionHistory),
        );
        // No line under it: the chat fades out under it (Liquid Glass).
        expect(hairlines(tester), isEmpty);
        expect(tester.getSize(header()).height, 52);
      });
    }

    testWidgets(
      'on a phone’s sheet pulled up to full height, it is unchanged',
      (tester) async {
        notes.create(body: 'Trip budget\n900 flights\n600 hotel');
        await _pump(
          tester,
          size: const Size(390, 844),
          platform: TargetPlatform.iOS,
        );
        await _askAboutNoteOnPhone(tester);
        await tester.pumpAndSettle();
        await tester.drag(
          find.byKey(const ValueKey('kapy-ai-grabber')),
          const Offset(0, -500),
        );
        await tester.pumpAndSettle();

        expect(sheet, findsOneWidget);
        final style = titleStyle(tester);
        expect(style?.fontFamily, AppFonts.ui);
        expect(style?.fontSize, 17);
        expect(icon(tester), same(KapyIcons.scheduleRounded));
        expect(hairlines(tester), isEmpty);
        expect(tester.getSize(header()).height, 56);
      },
    );
  });

  group('a note an answer read opens where it lives', () {
    late String pricing;
    late String sketch;
    late String gone;

    /// Today's note open, and an answer that read Pricing from Archive, a
    /// drawing, and a note deleted since.
    Future<void> answered(
      WidgetTester tester, {
      Size size = const Size(1500, 800),
      TargetPlatform platform = TargetPlatform.macOS,
    }) async {
      pricing = notes.create(body: 'Pricing\nThree tiers, annual first').id;
      notes.archive(pricing);
      sketch = notes.create(drawing: true).id;
      gone = notes.create(body: 'dfgdfgdfgdf\nA stray post').id;
      notes.trashAll([gone]);
      notes.create(body: '3 phase requirements\n2 x 63amp TPN MCB');
      final at = DateTime(2026, 11, 17, 16, 41);
      final chat = KapyChat(
        id: 'c',
        title: 'Phases',
        createdAt: at,
        updatedAt: at,
        model: KapyModel.cloud,
        messages: [
          KapyMessage(id: 'q', role: KapyRole.user, text: 'Phases?', at: at),
          KapyMessage(
            id: 'a',
            role: KapyRole.assistant,
            text: 'Three tiers.',
            at: at,
            model: KapyModel.cloud,
            matching: 3,
            read: [
              for (final id in [pricing, sketch, gone])
                KapyNoteRef(noteId: id, title: 'Read', edited: at),
            ],
          ),
        ],
      );
      ai.set(current: chat);
      await _pump(tester, size: size, platform: platform);
      if (platform == TargetPlatform.iOS) {
        await _askAboutNoteOnPhone(tester);
        await tester.pumpAndSettle();
        ai.set(current: chat, answering: false);
      } else {
        await tester.tap(_button);
      }
      await tester.pumpAndSettle();
    }

    Finder row(String id) => find.byKey(ValueKey('kapy-ai-read-$id'));
    final pricingOnPage = find.byWidgetPredicate(
      (widget) =>
          widget is NoteField &&
          widget.controller.text.contains('Three tiers, annual first'),
    );

    testWidgets('an archived note says so, and a deleted one is gone', (
      tester,
    ) async {
      await answered(tester);
      expect(
        find.descendant(of: row(pricing), matching: find.text('Archived')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row(gone), matching: find.text('dfgdfgdfgdf')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: row(gone),
          matching: find.text('Note not available'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a hidden note an answer links to opens only while Hidden '
        'Notes is open', (tester) async {
      final diary = notes.create(body: 'Diary\nThe private plan').id;
      notes.hide(diary);
      notes.hide(notes.create(body: 'Another secret').id);
      notes.create(body: 'Groceries\nMilk');
      await _pump(tester, hiddenNotesGate: _OpenHiddenGate());
      final diaryOnPage = find.byWidgetPredicate(
        (widget) =>
            widget is NoteField &&
            widget.controller.text.contains('The private plan'),
      );

      ai.host!.openNote(diary);
      await tester.pumpAndSettle();
      expect(diaryOnPage, findsNothing);

      final hidden = shortcuts.bindingFor(ShortcutAction.toggleHiddenFolder)!;
      await pressShortcut(tester, hidden);
      expect(diaryOnPage, findsNothing);
      ai.host!.openNote(diary);
      await tester.pumpAndSettle();
      expect(diaryOnPage, findsOneWidget);

      await pressShortcut(tester, hidden);
      ai.host!.openNote(diary);
      await tester.pumpAndSettle();
      expect(diaryOnPage, findsNothing);
    });

    testWidgets('an open chat follows Hidden Notes as it locks: a link to a '
        "hidden note is the answer's own words, and opens nothing", (
      tester,
    ) async {
      final diary = notes.create(body: 'Diary\nThe private plan').id;
      notes.hide(diary);
      notes.create(body: 'Groceries\nMilk');
      ai.linkedNoteOf = (id) =>
          id == diary && (ai.host?.hiddenOpen ?? false) ? 'Diary' : null;
      final at = DateTime(2026, 11, 17, 16, 41);
      ai.set(
        current: KapyChat(
          id: 'c',
          title: 'Plans',
          createdAt: at,
          updatedAt: at,
          model: KapyModel.cloud,
          messages: [
            KapyMessage(id: 'q', role: KapyRole.user, text: 'Plans?', at: at),
            KapyMessage(
              id: 'a',
              role: KapyRole.assistant,
              text: 'It is in [the notebook](kapy:note/$diary).',
              at: at,
              model: KapyModel.cloud,
            ),
          ],
        ),
      );
      await _pump(tester, hiddenNotesGate: _OpenHiddenGate());
      final hidden = shortcuts.bindingFor(ShortcutAction.toggleHiddenFolder)!;
      await pressShortcut(tester, hidden);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('It is in Diary.', findRichText: true),
        findsOneWidget,
      );

      await pressShortcut(tester, hidden);
      expect(find.textContaining('Diary', findRichText: true), findsNothing);
      expect(
        find.textContaining('It is in the notebook.', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('on a Mac, Archive and Drawings open on the note', (
      tester,
    ) async {
      await answered(tester);
      await tester.tap(row(pricing));
      await tester.pumpAndSettle();
      expect(find.text('No note selected'), findsNothing);
      expect(pricingOnPage, findsOneWidget);

      await tester.tap(row(sketch));
      await tester.pumpAndSettle();
      expect(find.text('No note selected'), findsNothing);
      expect(find.byKey(const ValueKey('drawing-surface')), findsOneWidget);
    });

    testWidgets('over the whole page in a narrow Mac window, the panel goes '
        'and the note opens', (tester) async {
      await answered(tester, size: const Size(700, 800));
      expect(find.byKey(const ValueKey('kapy-ai-overlay')), findsOneWidget);
      await tester.tap(row(pricing), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kapy-ai-panel')), findsNothing);
      expect(pricingOnPage, findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('beside the page it narrows in a Mac window of 1000, the '
        'panel stays and the note opens beside it', (tester) async {
      await answered(tester, size: const Size(1000, 800));
      expect(find.byKey(const ValueKey('kapy-ai-overlay')), findsNothing);
      await tester.tap(row(pricing), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kapy-ai-panel')), findsOneWidget);
      expect(pricingOnPage, findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('beside the note on an unfolded phone, Archive opens on the '
        'note', (tester) async {
      ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
      await answered(
        tester,
        size: const Size(700, 700),
        platform: TargetPlatform.android,
      );
      await tester.tap(row(pricing));
      await tester.pumpAndSettle();
      expect(pricingOnPage, findsOneWidget);
    });

    testWidgets('on a Mac, the note already open takes the keyboard', (
      tester,
    ) async {
      final open = notes.create(body: 'Final Requirements\nKA DIN-rail SPD');
      final at = DateTime(2026, 12, 3, 9, 40);
      ai.set(
        current: KapyChat(
          id: 'c',
          title: 'Costing',
          createdAt: at,
          updatedAt: at,
          model: KapyModel.cloud,
          messages: [
            KapyMessage(
              id: 'q',
              role: KapyRole.user,
              text: 'Cost?',
              at: at,
              mentions: [
                KapyMention(
                  kind: KapyMentionKind.note,
                  id: open.id,
                  label: 'Final Requirements',
                ),
              ],
            ),
            KapyMessage(
              id: 'a',
              role: KapyRole.assistant,
              text: 'No costing is recorded yet.',
              at: at,
              model: KapyModel.cloud,
              read: [KapyNoteRef(noteId: open.id, title: 'Read', edited: at)],
            ),
          ],
        ),
      );
      await _pump(tester);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(find.text('Read the note you asked about'), findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
      final editor = find.byWidgetPredicate(
        (widget) =>
            widget is NoteField &&
            widget.controller.text.startsWith('Final Requirements'),
      );
      Future<void> opens(Finder link) async {
        await tester.tap(find.byKey(const ValueKey('kapy-ai-field')));
        await tester.pumpAndSettle();
        expect(tester.widget<NoteField>(editor).focusNode.hasFocus, isFalse);
        await tester.tap(link, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(tester.widget<NoteField>(editor).focusNode.hasFocus, isTrue);
        expect(find.byKey(const ValueKey('kapy-ai-panel')), findsOneWidget);
      }

      await opens(row(open.id));
      await opens(find.byKey(ValueKey('kapy-ai-asked-note-${open.id}')));

      // Over the whole page of a window too narrow for it beside the page.
      tester.view.physicalSize = const Size(700, 800);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kapy-ai-field')));
      await tester.pumpAndSettle();
      await tester.tap(row(open.id), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kapy-ai-panel')), findsNothing);
      expect(tester.widget<NoteField>(editor).focusNode.hasFocus, isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('on a phone, the sheet goes and the note opens', (
      tester,
    ) async {
      ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
      await answered(
        tester,
        size: const Size(402, 874),
        platform: TargetPlatform.iOS,
      );
      await tester.tap(row(pricing));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kapy-ai-sheet')), findsNothing);
      expect(find.text('No note selected'), findsNothing);
      expect(pricingOnPage, findsOneWidget);
    });
  });

  group('a phone’s sheet over the note (M10)', () {
    const question = 'What is left on this note?';
    const answer =
        'One task: send the deck this morning. The pricing page is due Friday.';
    final sheet = find.byKey(const ValueKey('kapy-ai-sheet'));
    final grabber = find.byKey(const ValueKey('kapy-ai-grabber'));
    final field = find.byKey(const ValueKey('kapy-ai-field'));
    final chip = find.byKey(const ValueKey('kapy-ai-chip'));
    final picker = find.byKey(const ValueKey('kapy-ai-model-button'));
    final chats = find.byKey(const ValueKey('kapy-ai-chats'));
    final newChat = find.byKey(const ValueKey('kapy-ai-new-chat'));
    final answerText = find.textContaining(answer, findRichText: true);
    const screen = Size(402, 874);

    Future<String> open(WidgetTester tester) async {
      final note = notes.create(
        body: 'Call with Arjun\n☐ Send the deck this morning\nPricing page',
      );
      ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
      await _pump(tester, size: screen, platform: TargetPlatform.iOS);
      await _askAboutNoteOnPhone(tester);
      await tester.pumpAndSettle();
      ai.set(answering: false);
      await tester.pumpAndSettle();
      return note.id;
    }

    Future<void> ask(WidgetTester tester, String noteId) async {
      await tester.enterText(field, question);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('kapy-ai-send')));
      await tester.pumpAndSettle();
      expect(ai.calls.last, 'ask:$question:$noteId');
      final asked = KapyMessage(
        id: 'q',
        role: KapyRole.user,
        text: question,
        at: DateTime(2026, 11, 17, 16, 41),
      );
      KapyChat chat(List<KapyMessage> messages) => KapyChat(
        id: 'm10',
        title: question,
        createdAt: asked.at,
        updatedAt: asked.at,
        model: KapyModel.cloud,
        messages: messages,
      );
      ai.set(current: chat([asked]));
      await tester.pumpAndSettle();
      expect(find.text('Reading your notes…'), findsOneWidget);
      ai.set(
        current: chat([
          asked,
          KapyMessage(
            id: 'a',
            role: KapyRole.assistant,
            text: answer,
            at: asked.at,
            model: KapyModel.cloud,
          ),
        ]),
        answering: false,
      );
      await tester.pumpAndSettle();
    }

    double sheetTop(WidgetTester tester) => tester.getRect(sheet).top;

    testWidgets('asked from the note’s pill, it rests over the note, compact', (
      tester,
    ) async {
      await open(tester);

      expect(_panel, findsOneWidget);
      expect(
        sheetTop(tester),
        moreOrLessEquals(screen.height * 0.423, epsilon: 1),
      );
      expect(grabber, findsOneWidget);
      expect(find.text('Kapy AI'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
      // Nothing tags the note: no chip and no line saying it is about it.
      expect(find.text('About Call with Arjun'), findsNothing);
      expect(find.text(kapyAiHintBesideNote), findsOneWidget);
      for (final gone in [chip, picker, chats, newChat]) {
        expect(gone, findsNothing);
      }
      for (final above in [
        find.byKey(const ValueKey('note-back')),
        find.byType(NoteField),
      ]) {
        expect(
          tester.getRect(above).top,
          lessThan(sheetTop(tester)),
          reason: '$above stays in view above the sheet',
        );
      }
      expect(
        tester.testTextInput.isVisible,
        isFalse,
        reason: 'the keyboard waits for a tap, so the note stays in view',
      );
    });

    testWidgets('asking about the note shows the question and the answer', (
      tester,
    ) async {
      final id = await open(tester);
      await ask(tester, id);

      expect(find.text(question), findsOneWidget);
      expect(answerText, findsOneWidget);
      expect(find.text('Reading your notes…'), findsNothing);
      expect(
        tester.getRect(answerText).bottom,
        lessThanOrEqualTo(tester.getRect(field).top),
      );
      expect(find.byKey(const ValueKey('kapy-ai-copy')), findsNothing);
    });

    testWidgets('pulled up, it is the full panel with the same chat', (
      tester,
    ) async {
      final id = await open(tester);
      await ask(tester, id);
      await tester.enterText(field, 'And the pricing page?');
      await tester.pump();

      await tester.drag(grabber, const Offset(0, -500));
      await tester.pumpAndSettle();

      expect(sheetTop(tester), moreOrLessEquals(0, epsilon: 1));
      expect(picker, findsNothing);
      for (final shown in [
        chats,
        newChat,
        find.byKey(const ValueKey('kapy-ai-add')),
      ]) {
        expect(shown, findsOneWidget);
      }
      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
      expect(find.text('About Call with Arjun'), findsNothing);
      expect(find.text(question), findsOneWidget);
      expect(answerText, findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ai-copy')), findsOneWidget);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'And the pricing page?',
        reason: 'what was typed in the compact sheet is still there',
      );
    });

    testWidgets('pulled down past its rest, it goes', (tester) async {
      await open(tester);
      await tester.drag(grabber, const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
    });

    testWidgets('Close and the scrim each put it away', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-close')));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);

      ai.set(answering: false);
      await _askAboutNoteOnPhone(tester);
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);
      await tester.tapAt(const Offset(200, 60));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
    });

    testWidgets('Pick another with the keyboard up opens the full panel '
        'with the picker', (tester) async {
      final id = await open(tester);
      await tester.tap(field);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      await tester.enterText(field, question);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('kapy-ai-send')));
      await tester.pumpAndSettle();
      expect(ai.calls.last, 'ask:$question:$id');
      ai.set(
        current: KapyChat(
          id: 'm10',
          title: question,
          createdAt: DateTime(2026, 11, 17, 16, 41),
          updatedAt: DateTime(2026, 11, 17, 16, 41),
          model: KapyModel.cloud,
          messages: [
            KapyMessage(
              id: 'q',
              role: KapyRole.user,
              text: question,
              at: DateTime(2026, 11, 17, 16, 41),
            ),
          ],
        ),
        pending: const KapyAccountConsent(KapyAccountKind.codex),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pick another'));
      await tester.pumpAndSettle();

      expect(sheetTop(tester), moreOrLessEquals(0, epsilon: 1));
      expect(chats, findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ai-picker')), findsOneWidget);
    });

    testWidgets('from the ask bar’s Ask row it opens at full height', (
      tester,
    ) async {
      notes.create(body: 'Call with Arjun');
      ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
      await _pump(tester, size: screen, platform: TargetPlatform.iOS);
      final back = find.byKey(const ValueKey('note-back'));
      if (back.evaluate().isNotEmpty) {
        await tester.tap(back);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('kapy-ask-bar')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('kapy-ask-field')),
        'sintra',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('command-menu-row-Ask Kapy about “sintra”')),
      );
      await tester.pumpAndSettle();

      expect(ai.calls, hasLength(2));
      expect(ai.calls.first, 'newChat');
      expect(ai.calls.last, startsWith('ask:sintra:'));
      expect(sheetTop(tester), moreOrLessEquals(0, epsilon: 1));
      expect(chats, findsOneWidget);
      expect(find.text('About Call with Arjun'), findsNothing);
    });

    double restTop(double keyboard) =>
        (screen.height - keyboard) * (1 - kapyAiSheetRest);

    Future<void> keyboardAt(WidgetTester tester, double inset) async {
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      await tester.pumpAndSettle();
    }

    void composerAbove(WidgetTester tester, double inset) {
      final bottom = tester.getRect(field).bottom;
      expect(
        bottom <= screen.height - inset && bottom >= screen.height - inset - 80,
        isTrue,
        reason: 'the field ends at $bottom, just above a $inset keyboard',
      );
    }

    Future<void> heldDrag(WidgetTester tester, double dy) async {
      final hold = await tester.startGesture(tester.getCenter(grabber));
      for (var step = 0; step < 10; step++) {
        await hold.moveBy(Offset(0, dy / 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 300));
      await hold.up();
      await tester.pumpAndSettle();
    }

    void atRest(WidgetTester tester, double inset) {
      expect(sheetTop(tester), moreOrLessEquals(restTop(inset), epsilon: 1));
      expect(grabber, findsOneWidget);
      expect(chats, findsNothing);
    }

    testWidgets('the keyboard keeps the field just above it, and going down '
        'in one frame or in steps leaves the sheet at rest', (tester) async {
      await open(tester);
      await tester.tap(field);
      await keyboardAt(tester, 300);
      composerAbove(tester, 300);
      atRest(tester, 300);

      tester.view.resetViewInsets();
      await tester.pump();
      atRest(tester, 0);

      await keyboardAt(tester, 300);
      for (final inset in [240.0, 180.0, 120.0, 60.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pump();
        composerAbove(tester, inset);
      }
      await tester.pumpAndSettle();
      atRest(tester, 0);
    });

    testWidgets('slow, short drags settle back at rest, keyboard up or down', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(field);
      await keyboardAt(tester, 300);
      for (final dy in [30.0, 60.0, 100.0]) {
        await heldDrag(tester, dy);
        atRest(tester, 300);
        composerAbove(tester, 300);
      }
      await keyboardAt(tester, 0);
      for (final dy in [-150.0, 150.0]) {
        await heldDrag(tester, dy);
        atRest(tester, 0);
      }
    });

    testWidgets('dragged to full or back to rest with the keyboard up, it '
        'stays there when the keyboard goes down', (tester) async {
      await open(tester);
      await tester.tap(field);
      await keyboardAt(tester, 300);
      await heldDrag(tester, -300);
      expect(sheetTop(tester), moreOrLessEquals(0, epsilon: 1));
      expect(chats, findsOneWidget);
      composerAbove(tester, 300);
      await keyboardAt(tester, 0);
      expect(sheetTop(tester), moreOrLessEquals(0, epsilon: 1));
      expect(chats, findsOneWidget);

      await tester.tap(field);
      await keyboardAt(tester, 300);
      await heldDrag(tester, 230);
      atRest(tester, 300);
      await keyboardAt(tester, 0);
      atRest(tester, 0);
    });

    testWidgets('the field tapped again while the keyboard is going down '
        'sits above it when it comes back up', (tester) async {
      await open(tester);
      await tester.tap(field);
      await keyboardAt(tester, 300);
      await heldDrag(tester, 150);
      tester.view.viewInsets = const FakeViewPadding(bottom: 150);
      await tester.pump();
      await tester.tap(field);
      await keyboardAt(tester, 300);
      composerAbove(tester, 300);
      atRest(tester, 300);
    });

    testWidgets('at 2× text a tall keyboard in one frame overflows nothing, '
        'and the chat scrolls in the sheet', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final id = await open(tester);
      await ask(tester, id);
      await tester.tap(field);
      tester.view.viewInsets = const FakeViewPadding(bottom: 360);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      composerAbove(tester, 360);
      expect(sheetTop(tester), moreOrLessEquals(restTop(360), epsilon: 1));
      final chat = tester.state<ScrollableState>(
        find
            .ancestor(
              of: find.text(question),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(chat.position.maxScrollExtent, greaterThan(0));
    });

    testWidgets('the field takes no keyboard at any frame of the entrance', (
      tester,
    ) async {
      notes.create(body: 'Call with Arjun');
      ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
      await _pump(tester, size: screen, platform: TargetPlatform.iOS);
      await _askAboutNoteOnPhone(tester);
      for (var frame = 0; frame < 40; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          tester.testTextInput.hasAnyClients,
          isFalse,
          reason: 'frame $frame',
        );
      }
      await tester.pumpAndSettle();
      expect(tester.testTextInput.hasAnyClients, isFalse);
    });

    testWidgets('scrolling the chat with the keyboard up puts the keyboard '
        'away and leaves the sheet at rest', (tester) async {
      final id = await open(tester);
      await ask(tester, id);
      await tester.tap(field);
      await keyboardAt(tester, 300);
      await tester.drag(find.text(question), const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
      expect(tester.testTextInput.hasAnyClients, isFalse);
      atRest(tester, 300);
      await keyboardAt(tester, 0);
      atRest(tester, 0);
    });
  });

  group('in ⌘K', () {
    Finder barWords(String words) =>
        find.descendant(of: _bar, matching: find.text(words));
    final menuField = find.byKey(const ValueKey('command-menu-field'));
    final menu = find.byKey(const ValueKey('command-menu'));
    final askRow = find.byKey(
      const ValueKey('command-menu-row-Ask Kapy: sintra'),
    );

    Future<String> openMenuOverNote(WidgetTester tester) async {
      final note = notes.create(body: 'Trip budget\n900 flights');
      await _pump(tester, sidebar: true);
      await _search(tester);
      expect(menu, findsOneWidget);
      return note.id;
    }

    Future<void> type(WidgetTester tester, String words) async {
      await tester.enterText(menuField, words);
      await tester.pumpAndSettle();
    }

    testWidgets('a click on the bar opens ⌘K, whose Tab asks Kapy with the '
        'words typed so far, about the note on screen', (tester) async {
      final note = notes.create(body: 'Trip budget\n900 flights');
      await _pump(tester, sidebar: true);
      expect(barWords('Search or ask Kapy'), findsOneWidget);
      expect(
        find.descendant(
          of: _bar,
          matching: find.text(AppPlatform.isMacOS ? '⌘K' : 'Ctrl+K'),
        ),
        findsOneWidget,
      );
      await tester.tap(_bar);
      await tester.pumpAndSettle();
      expect(menu, findsOneWidget);
      expect(find.text('Search or ask Kapy…'), findsOneWidget);

      await type(tester, 'sintra');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(_panel, findsOneWidget);
      expect(ai.calls, ['newChat', 'ask:sintra:${note.id}']);
    });

    testWidgets('Tab with nothing typed asks nothing, and Esc leaves the bar '
        'as it was', (tester) async {
      notes.create(body: 'Trip budget');
      await _pump(tester, sidebar: true);
      final before = tester.getRect(_bar);
      await tester.tap(_bar);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(ai.calls.where((call) => call.startsWith('ask:')), isEmpty);
      expect(_panel, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(tester.getRect(_bar), before);
    });

    testWidgets('K opens Search from inside the Kapy AI composer, and leaves '
        'what is typed there', (tester) async {
      notes.create(body: 'Trip budget');
      await _pump(tester, sidebar: true);
      await _toggleWithKeys(tester);
      final composer = find.byKey(const ValueKey('kapy-ai-field'));
      await tester.tap(composer);
      await tester.enterText(composer, 'my own words');
      await tester.pumpAndSettle();

      await _search(tester);
      expect(menu, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(
        tester.widget<TextField>(composer).controller!.text,
        'my own words',
      );

      await _chord(tester, LogicalKeyboardKey.keyF, shift: true);
      expect(menu, findsOneWidget);
    });

    final noteRow = find.byKey(const ValueKey('command-menu-row-Sintra trip'));
    final drawingRow = find.byKey(
      const ValueKey('command-menu-row-Sintra map'),
    );

    void tripAndMap() {
      final drawing = notes.create(drawing: true);
      notes.updateDrawing(drawing.id, NoteDrawing.empty, title: 'Sintra map');
      notes.create(body: 'Sintra trip\nTrain at nine');
    }

    Future<void> searchFromField(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('sidebar-search-field')));
      await tester.pumpAndSettle();
      expect(menu, findsOneWidget);
    }

    void findsDrawingsAlone() {
      expect(drawingRow, findsOneWidget);
      expect(noteRow, findsNothing);
      expect(askRow, findsNothing);
    }

    // A phone's Drawings finds through the ask bar's box; the regular
    // layout's Drawings keeps its well.
    testWidgets('on a touch screen\'s regular layout, Drawings\' field opens '
        'on the Drawings pill', (tester) async {
      tripAndMap();
      await _pump(
        tester,
        size: const Size(700, 1000),
        platform: TargetPlatform.iOS,
      );
      await tester.tap(find.byKey(const ValueKey('touch-rail-folders')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('folders-drawings-tile')));
      await tester.pumpAndSettle();
      await searchFromField(tester);
      expect(
        find.descendant(of: menu, matching: find.text('Search drawings')),
        findsOneWidget,
      );
      await type(tester, 'sintra');
      findsDrawingsAlone();
      expect(
        find.byKey(const ValueKey('command-menu-row-New drawing')),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(
          find.byKey(const ValueKey('command-scope-drawings')),
        ),
        isSemantics(isSelected: true),
      );
    });

    testWidgets('⌘K offers to ask, and Tab asks with the note on screen', (
      tester,
    ) async {
      final id = await openMenuOverNote(tester);
      expect(find.text('Search or ask Kapy…'), findsOneWidget);

      await type(tester, 'sintra');
      expect(askRow, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();

      expect(menu, findsNothing);
      expect(_panel, findsOneWidget);
      expect(ai.calls, ['newChat', 'ask:sintra:$id']);
      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
    });

    testWidgets('Return on the Ask row asks the same way', (tester) async {
      final id = await openMenuOverNote(tester);

      await type(tester, 'sintra');
      // Rising from the field, where the best result sits.
      for (var step = 0; step < 3; step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      }
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(_panel, findsOneWidget);
      expect(ai.calls, ['newChat', 'ask:sintra:$id']);
    });

    testWidgets('asked while Kapy AI is answering, the question waits in the '
        'composer', (tester) async {
      await openMenuOverNote(tester);
      ai.set(answering: true);

      await type(tester, 'sintra');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();

      expect(_panel, findsOneWidget);
      expect(ai.calls, isNot(contains('newChat')));
      expect(ai.calls.where((call) => call.startsWith('ask:')), isEmpty);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('kapy-ai-field')),
      );
      expect(field.controller!.text, 'sintra');
      expect(find.text('Kapy AI is still answering'), findsOneWidget);

      ai.set(answering: false);
      await tester.pumpAndSettle();
      expect(find.text('Kapy AI is still answering'), findsNothing);
      expect(
        ai.calls.where((call) => call.startsWith('ask:')),
        isEmpty,
        reason: 'it never sends by itself',
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ai-send')));
      await tester.pumpAndSettle();
      expect(ai.calls.last, startsWith('ask:sintra:'));
    });

    testWidgets('a question asked while answering goes after what is typed', (
      tester,
    ) async {
      await openMenuOverNote(tester);
      ai.set(answering: true);
      await type(tester, 'sintra');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();

      final composer = find.byKey(const ValueKey('kapy-ai-field'));
      await tester.enterText(composer, 'my own words');
      await tester.pumpAndSettle();
      await _search(tester);
      expect(menu, findsOneWidget);
      await type(tester, 'lisbon');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(composer).controller!;
      expect(field.text, 'my own words\nlisbon');
      expect(
        field.selection,
        TextSelection.collapsed(offset: field.text.length),
      );
      expect(ai.calls.where((call) => call.startsWith('ask:')), isEmpty);
    });

    testWidgets('the row asks with a click', (tester) async {
      final id = await openMenuOverNote(tester);

      await type(tester, 'sintra');
      await tester.tap(askRow);
      await tester.pumpAndSettle();

      expect(ai.calls, ['newChat', 'ask:sintra:$id']);
    });

    testWidgets('Search, Create and Go to still work with the limit reached', (
      tester,
    ) async {
      ai = FakeKapyAi(pro: true)
        ..set(
          cloudUsage: CloudUsage(
            remaining: 0,
            limit: 500,
            resetsAt: DateTime(2026, 12),
          ),
          pending: KapyLimitReached(resetsAt: DateTime(2026, 12)),
        );
      await openMenuOverNote(tester);

      await type(tester, 'sintra');
      expect(
        find.byKey(const ValueKey('command-menu-row-New note: sintra')),
        findsOneWidget,
      );
      expect(askRow, findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('command-menu-row-New note: sintra')),
      );
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(ai.calls, isEmpty);
    });

    testWidgets('turned off in Settings, it is only Search', (tester) async {
      ai.enabled = false;
      await openMenuOverNote(tester);
      expect(barWords('Search notes, tasks and events'), findsOneWidget);
      expect(barWords('Search or ask Kapy'), findsNothing);
      expect(find.text('Search…'), findsOneWidget);

      await type(tester, 'sintra');
      expect(askRow, findsNothing);
      expect(find.text('Ask Kapy'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(ai.calls, ['enabled:false']);
      expect(_panel, findsNothing);
    });

    testWidgets("turned off, nothing about the bar promises asking: not its "
        'words wide or narrow, its tooltip, nor its name to a screen reader', (
      tester,
    ) async {
      ai.enabled = false;
      notes.create(body: 'Trip budget');
      final askWord = RegExp(r'\bask', caseSensitive: false);
      for (final size in const [Size(1500, 800), Size(760, 600)]) {
        await _pump(tester, sidebar: size.width > 1000, size: size);
        expect(_bar, findsOneWidget, reason: '$size');
        for (final text
            in tester
                .widgetList<Text>(
                  find.descendant(of: _bar, matching: find.byType(Text)),
                )
                .map((text) => text.data ?? '')) {
          expect(text, isNot(contains(askWord)), reason: '$size');
        }
        final tip = tester
            .widget<Tooltip>(
              find.ancestor(of: _bar, matching: find.byType(Tooltip)).first,
            )
            .message!;
        expect(tip, startsWith('Search notes, tasks and events'));
        expect(tip, isNot(contains(askWord)));
        expect(
          tester.getSemantics(find.byKey(const ValueKey('kapy-page-bar-open'))),
          isSemantics(
            label: 'Search notes, tasks and events',
            isButton: true,
            hasTapAction: true,
          ),
        );
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('the bar says so as the switch flips, and ⌘K follows it', (
      tester,
    ) async {
      notes.create(body: 'Trip budget');
      await _pump(tester, sidebar: true);
      expect(barWords('Search or ask Kapy'), findsOneWidget);

      ai.enabled = false;
      await tester.pumpAndSettle();
      expect(barWords('Search notes, tasks and events'), findsOneWidget);
      await tester.tap(_bar);
      await tester.pumpAndSettle();
      expect(find.text('Search…'), findsOneWidget);
      expect(find.text('Search or ask Kapy…'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      ai.enabled = true;
      await tester.pumpAndSettle();
      expect(barWords('Search or ask Kapy'), findsOneWidget);
    });

    testWidgets('in a build without Kapy AI, ⌘K is exactly as it was', (
      tester,
    ) async {
      kapyAiAvailable = false;
      await openMenuOverNote(tester);
      expect(barWords('Search notes, tasks and events'), findsOneWidget);
      expect(find.text('Search…'), findsOneWidget);

      await type(tester, 'sintra');
      expect(askRow, findsNothing);
      expect(find.text('Ask Kapy'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(ai.calls, isEmpty);
      expect(_panel, findsNothing);
    });
  });

  group('in Settings', () {
    final searchField = find.byKey(const ValueKey('settings-search'));
    final searchRow = find.byKey(
      const ValueKey('settings-search-result-shortcut-row-findNotes'),
    );
    // The row's own label, not the settings search field's "Search" hint.
    Finder shortcutLabel(String text) => find.descendant(
      of: find.byKey(const ValueKey('shortcut-row-findNotes')),
      matching: find.text(text),
    );

    testWidgets('the Search shortcut says Ask Kapy while it is on', (
      tester,
    ) async {
      await _openSettings(
        tester,
        kapyAi: ai,
        section: SettingsSection.shortcuts,
      );
      expect(shortcutLabel('Search or ask Kapy'), findsOneWidget);
      expect(shortcutLabel('Search'), findsNothing);

      await tester.enterText(searchField, 'ask kapy');
      await tester.pumpAndSettle();
      expect(searchRow, findsOneWidget);
    });

    testWidgets('the Search shortcut is plain Search with the switch off', (
      tester,
    ) async {
      ai.enabled = false;
      await _openSettings(
        tester,
        kapyAi: ai,
        section: SettingsSection.shortcuts,
      );
      expect(shortcutLabel('Search'), findsOneWidget);
      expect(shortcutLabel('Search or ask Kapy'), findsNothing);

      await tester.enterText(searchField, 'ask kapy');
      await tester.pumpAndSettle();
      expect(searchRow, findsNothing);

      await tester.enterText(searchField, 'search');
      await tester.pumpAndSettle();
      expect(searchRow, findsOneWidget);
    });

    testWidgets('the Search shortcut follows the switch as it is flipped', (
      tester,
    ) async {
      await _openSettings(tester, kapyAi: ai);
      ai.enabled = false;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Shortcuts'));
      await tester.pumpAndSettle();
      expect(shortcutLabel('Search or ask Kapy'), findsNothing);
      expect(shortcutLabel('Search'), findsOneWidget);
    });

    testWidgets('the Search shortcut is plain Search without Kapy AI', (
      tester,
    ) async {
      kapyAiAvailable = false;
      await _openSettings(
        tester,
        kapyAi: ai,
        section: SettingsSection.shortcuts,
      );
      expect(shortcutLabel('Search'), findsOneWidget);
      expect(shortcutLabel('Search or ask Kapy'), findsNothing);
    });
    testWidgets('Kapy AI Cloud keeps its name, and every line naming it '
        'fits, at 400 wide and the largest text, as does the on-device row '
        'with its size under its button', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 3.1;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const ready = DeviceModelState(status: DeviceModelStatus.builtIn);
      const downloaded = DeviceModelState(
        status: DeviceModelStatus.ready,
        model: FakeKapyAi.gemma,
        totalBytes: 2600000000,
        receivedBytes: 2600000000,
      );
      const notDownloaded = DeviceModelState(
        status: DeviceModelStatus.notDownloaded,
        model: FakeKapyAi.gemma,
        totalBytes: 2600000000,
      );
      for (final (pro, device, lines) in [
        (
          true,
          ready,
          [
            'Kapy AI Cloud',
            'Kapy AI Cloud is quickest, and Kapy keeps nothing of what it '
                'sends to answer you.',
          ],
        ),
        (
          false,
          ready,
          [
            'Kapy AI Cloud comes with Pro',
            'This Mac answers offline. Kapy AI Cloud is quicker for bigger '
                'questions.',
          ],
        ),
        (
          false,
          const DeviceModelState(status: DeviceModelStatus.unavailable),
          [
            'No model on this Mac. Kapy AI Cloud on Pro still answers, and '
                'so does an account you add.',
          ],
        ),
        (false, downloaded, ['2.6 GB', 'Remove']),
        (false, notDownloaded, ['2.6 GB', 'Download']),
      ]) {
        final kapy = FakeKapyAi(pro: pro, deviceState: device);
        if (pro) kapy.set(model: KapyModel.cloud);
        prefs.appTextSize = AppTextSize.large;
        await _openSettings(tester, kapyAi: kapy);
        tester.view.physicalSize = const Size(400, 800);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final line in lines) {
          final text = find.text(line);
          await tester.scrollUntilVisible(
            text,
            120,
            scrollable: find.byType(Scrollable).last,
          );
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: text, matching: find.byType(RichText)),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: line);
          expect(
            tester.getRect(text).right,
            lessThanOrEqualTo(400),
            reason: line,
          );
        }
        if (device.model != null) {
          final button = tester.getRect(
            find.ancestor(
              of: find.text(lines.last),
              matching: find.byType(SettingsRowButton),
            ),
          );
          final size = tester.getRect(find.text('2.6 GB'));
          expect(size.top, greaterThanOrEqualTo(button.bottom));
        }
        expect(tester.takeException(), isNull);
        expect(find.textContaining('Kapy AI online'), findsNothing);
      }
    });

    testWidgets('Pro: both groups, and their rows', (tester) async {
      ai = FakeKapyAi(
        pro: true,
        deviceState: const DeviceModelState(
          status: DeviceModelStatus.ready,
          model: FakeKapyAi.gemma,
          totalBytes: 2600000000,
          receivedBytes: 2600000000,
        ),
        accountList: const [
          KapyAccountState(
            kind: KapyAccountKind.codex,
            status: KapyAccountStatus.connected,
            models: [FakeKapyAi.gpt],
          ),
          KapyAccountState(
            kind: KapyAccountKind.claudeCode,
            status: KapyAccountStatus.connected,
            models: [FakeKapyAi.sonnet],
          ),
          KapyAccountState(
            kind: KapyAccountKind.openRouter,
            status: KapyAccountStatus.connected,
            detail: '4f2a',
          ),
        ],
      );
      await _openSettings(
        tester,
        kapyAi: ai,
        reveal: 'kapy-account-openRouter',
      );

      expect(find.text('Answer with an app you already use'), findsOneWidget);
      expect(find.text('Answers come from'), findsOneWidget);
      expect(find.text(kapyDefaultModelLabel(ai.defaultModel)), findsOneWidget);
      expect(find.text('Kapy AI Cloud comes with Pro'), findsNothing);
      expect(
        find.text(
          'Kapy AI Cloud is quickest, and Kapy keeps nothing of what it sends to answer you.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Kapy AI can answer through apps on this Mac, or with an AI account '
          'you already pay for.',
        ),
        findsOneWidget,
      );
      expect(find.text('Clear chat history…'), findsOneWidget);
      expect(find.text('Each asks first and says what goes.'), findsOneWidget);
      expect(find.text('Use Kapy AI without the internet'), findsOneWidget);
      expect(find.text('2.6 GB'), findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-device-remove')), findsOneWidget);
      expect(find.text('Found'), findsNWidgets(2));
      expect(find.text('Your own AI account'), findsOneWidget);
      expect(find.text('Key ending 4f2a'), findsOneWidget);
      expect(find.textContaining('ChatGPT sign'), findsNothing);
    });

    testWidgets('Search the web: on by default under Answers come from on '
        'Pro, off with a tap, and not there on Free', (tester) async {
      ai = FakeKapyAi(pro: true);
      await _openSettings(tester, kapyAi: ai);
      expect(
        find.text('Search the web'),
        findsNothing,
        reason: 'searching the web is held',
      );

      kapyAiResearch = true;
      addTearDown(() => kapyAiResearch = false);
      ai = FakeKapyAi(pro: true);
      await _openSettings(tester, kapyAi: ai);
      final row = find.byWidgetPredicate(
        (w) => w is SettingsToggleRow && w.title == 'Search the web',
      );
      expect(row, findsOneWidget);
      expect(
        find.text(
          'When a question needs it. Only a few search words go to the web '
          'search; your notes never do.',
        ),
        findsOneWidget,
      );
      expect(tester.widget<SettingsToggleRow>(row).value, isTrue);
      expect(
        tester.getTopLeft(row).dy,
        greaterThan(tester.getTopLeft(find.text('Answers come from')).dy),
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(ai.calls, contains('webSearch:false'));
      expect(ai.webSearch, isFalse);

      ai = FakeKapyAi();
      await _openSettings(tester, kapyAi: ai);
      expect(find.text('Search the web'), findsNothing);
    });

    testWidgets('Free: Cloud is part of Pro, and the model downloads', (
      tester,
    ) async {
      ai = FakeKapyAi(
        deviceState: const DeviceModelState(
          status: DeviceModelStatus.notDownloaded,
          model: FakeKapyAi.gemma,
          totalBytes: 2600000000,
        ),
        accountList: const [
          KapyAccountState(
            kind: KapyAccountKind.codex,
            status: KapyAccountStatus.notConnected,
          ),
          KapyAccountState(
            kind: KapyAccountKind.claudeCode,
            status: KapyAccountStatus.notConnected,
          ),
          KapyAccountState(
            kind: KapyAccountKind.openRouter,
            status: KapyAccountStatus.notConnected,
          ),
        ],
      );
      await _openSettings(
        tester,
        kapyAi: ai,
        reveal: 'kapy-account-openRouter',
      );

      expect(find.text('Kapy AI Cloud comes with Pro'), findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ai-see-plans')), findsOneWidget);
      expect(find.text('See plans'), findsOneWidget);
      expect(find.text('Kapy AI Cloud'), findsNothing);
      expect(
        find.text(
          'This Mac answers offline. Kapy AI Cloud is quicker for bigger '
          'questions.',
        ),
        findsOneWidget,
      );
      expect(find.text('Not found'), findsNWidgets(2));
      expect(find.text('Check again'), findsNWidgets(2));
      expect(find.text('Add key…'), findsOneWidget);
      final codex = tester.getTopLeft(
        find.byKey(const ValueKey('kapy-account-codex')),
      );
      final claude = tester.getTopLeft(
        find.byKey(const ValueKey('kapy-account-claudeCode')),
      );
      expect(codex.dy, lessThan(claude.dy));

      await tester.tap(find.byKey(const ValueKey('kapy-device-download')));
      expect(ai.calls, ['downloadDeviceModel']);
    });

    testWidgets(
      'Get a key opens the page that makes one, or says it could not',
      (tester) async {
        ai = FakeKapyAi(
          accountList: const [
            KapyAccountState(
              kind: KapyAccountKind.openRouter,
              status: KapyAccountStatus.notConnected,
            ),
          ],
        );
        final launched = <String>[];
        var opens = true;
        const channel = MethodChannel('plugins.flutter.io/url_launcher');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            final url = (call.arguments as Map?)?['url'];
            if (url is String) launched.add(url);
            return opens;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        await _openSettings(
          tester,
          kapyAi: ai,
          reveal: 'kapy-account-openRouter',
        );

        await tester.tap(find.text('Add key…'));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('kapy-openrouter-get-key')));
        await tester.pump();
        expect(launched, ['https://openrouter.ai/keys']);
        expect(find.text('Could not open the page for a key'), findsNothing);

        opens = false;
        await tester.tap(find.byKey(const ValueKey('kapy-openrouter-get-key')));
        await tester.pump();
        expect(launched, hasLength(2));
        expect(find.text('Could not open the page for a key'), findsOneWidget);
        await tester.pump(const Duration(seconds: 10));
      },
    );

    testWidgets('a signed-out Codex says so, and Check again looks', (
      tester,
    ) async {
      ai = FakeKapyAi(
        accountList: const [
          KapyAccountState(
            kind: KapyAccountKind.codex,
            status: KapyAccountStatus.error,
          ),
        ],
      );
      await _openSettings(tester, kapyAi: ai, reveal: 'kapy-account-codex');

      expect(
        find.text('Signed out. Sign in there, then check again'),
        findsOneWidget,
      );
      await tester.tap(find.text('Check again'));
      expect(ai.calls, ['checkCodex']);
      await tester.pump(const Duration(milliseconds: 600));
    });

    test('a tool that cannot be used says why, in plain words', () {
      for (final (trouble, line) in [
        (null, 'Signed out. Sign in there, then check again'),
        (
          KapyToolTrouble.signedOut,
          'Signed out. Sign in there, then check again',
        ),
        (
          KapyToolTrouble.unsupportedVersion,
          'This version is newer than Kapy Notes knows. '
              'Update Kapy Notes, then check again',
        ),
        (
          KapyToolTrouble.couldNotRun,
          'Kapy Notes couldn’t start it. Check again',
        ),
        (KapyToolTrouble.tooSlow, 'It took too long to answer. Check again'),
      ]) {
        expect(
          kapyAccountLine(
            KapyAccountState(
              kind: KapyAccountKind.claudeCode,
              status: KapyAccountStatus.error,
              trouble: trouble,
            ),
          ),
          line,
          reason: '$trouble',
        );
      }
    });

    testWidgets('Check again shows it is looking, then what it found', (
      tester,
    ) async {
      const signedOut = 'Signed out. Sign in there, then check again';
      ai = FakeKapyAi(
        accountList: const [
          KapyAccountState(
            kind: KapyAccountKind.claudeCode,
            status: KapyAccountStatus.error,
            trouble: KapyToolTrouble.signedOut,
          ),
        ],
      );
      await _openSettings(
        tester,
        kapyAi: ai,
        reveal: 'kapy-account-claudeCode',
      );
      expect(find.text(signedOut), findsOneWidget);

      await tester.tap(find.text('Check again'));
      await tester.pump();
      expect(ai.calls, ['checkClaudeCode']);
      expect(find.text('Checking…'), findsOneWidget);
      expect(find.text(signedOut), findsNothing);
      await tester.tap(find.text('Check again'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(ai.calls, ['checkClaudeCode']);
      expect(find.text('Checking…'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Checking…'), findsNothing);
      expect(find.text(signedOut), findsOneWidget);
    });

    testWidgets('a found Codex has a switch for whether Kapy may use it', (
      tester,
    ) async {
      ai = FakeKapyAi(
        accountList: const [
          KapyAccountState(
            kind: KapyAccountKind.codex,
            status: KapyAccountStatus.connected,
            models: [FakeKapyAi.gpt],
          ),
        ],
      );
      await _openSettings(tester, kapyAi: ai, reveal: 'kapy-account-codex');

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('kapy-account-codex')),
          matching: find.byType(SettingsSwitch),
        ),
      );
      expect(ai.calls, ['allowCodex:false']);
    });

    testWidgets('a phone is offered only the OpenRouter key', (tester) async {
      ai = FakeKapyAi(
        accountList: const [
          KapyAccountState(
            kind: KapyAccountKind.openRouter,
            status: KapyAccountStatus.notConnected,
          ),
        ],
      );
      await _openSettings(
        tester,
        kapyAi: ai,
        reveal: 'kapy-account-openRouter',
      );

      expect(find.byKey(const ValueKey('kapy-account-codex')), findsNothing);
      expect(
        find.byKey(const ValueKey('kapy-account-claudeCode')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('kapy-account-openRouter')),
        findsOneWidget,
      );
    });

    testWidgets('a computer that runs no app offers only an account', (
      tester,
    ) async {
      ai = FakeKapyAi(
        accountList: const [
          KapyAccountState(
            kind: KapyAccountKind.openRouter,
            status: KapyAccountStatus.notConnected,
          ),
        ],
      );
      await _openSettings(
        tester,
        kapyAi: ai,
        platform: TargetPlatform.linux,
        reveal: 'kapy-account-openRouter',
      );

      expect(
        find.text('Answer with an account you already use'),
        findsOneWidget,
      );
      expect(
        find.text('Kapy AI can answer with an AI account you already pay for.'),
        findsOneWidget,
      );
      expect(find.text('Answer with an app you already use'), findsNothing);
      expect(find.textContaining('through apps on'), findsNothing);
    });

    testWidgets(
      'a phone says where Connected apps are, and has no page for it',
      (tester) async {
        ai = FakeKapyAi(
          accountList: const [
            KapyAccountState(
              kind: KapyAccountKind.openRouter,
              status: KapyAccountStatus.notConnected,
            ),
          ],
        );
        await _openSettings(tester, kapyAi: ai, platform: TargetPlatform.iOS);

        expect(find.text('Accounts and apps'), findsOneWidget);
        expect(find.text('Connected apps'), findsOneWidget);
        expect(find.text('On your computer'), findsOneWidget);
        expect(find.text('Answer with an app you already use'), findsNothing);
      },
    );

    testWidgets('the key is typed masked, validated, and never echoed', (
      tester,
    ) async {
      ai = FakeKapyAi(
        accountList: const [
          KapyAccountState(
            kind: KapyAccountKind.openRouter,
            status: KapyAccountStatus.notConnected,
          ),
        ],
      )..keyAccepted = false;
      await _openSettings(
        tester,
        kapyAi: ai,
        reveal: 'kapy-account-openRouter',
      );

      await tester.tap(find.text('Add key…'));
      await tester.pumpAndSettle();
      expect(
        find.text('Kept only on this $thisDeviceWord, never synced'),
        findsOneWidget,
      );
      final field = find.byKey(const ValueKey('kapy-openrouter-key-field'));
      expect(tester.widget<TextField>(field).obscureText, isTrue);

      await tester.enterText(field, 'sk-or-v1-secret-1234');
      await tester.tap(find.byKey(const ValueKey('kapy-openrouter-save')));
      await tester.pumpAndSettle();

      expect(ai.lastKey, 'sk-or-v1-secret-1234');
      expect(find.text('This key was rejected'), findsOneWidget);
      expect(find.text('Replace key'), findsOneWidget);
      expect(find.textContaining('secret'), findsNothing);
      expect(find.textContaining('sk-or'), findsNothing);
    });

    testWidgets('Clear history says this device only when chats do not sync', (
      tester,
    ) async {
      ai = FakeKapyAi(pro: true)..syncing = false;
      await _openSettings(tester, kapyAi: ai, reveal: 'kapy-ai-clear-history');

      await tester.tap(find.byKey(const ValueKey('kapy-ai-clear-history')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Every Kapy AI chat on this Mac is deleted. This can’t be undone.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('all your devices'), findsNothing);
    });

    testWidgets('Clear… asks once before it clears', (tester) async {
      ai = FakeKapyAi(pro: true);
      await _openSettings(tester, kapyAi: ai, reveal: 'kapy-ai-clear-history');

      await tester.tap(find.byKey(const ValueKey('kapy-ai-clear-history')));
      await tester.pumpAndSettle();
      expect(ai.calls, isNot(contains('clearHistory')));

      expect(find.text('Clear chat history?'), findsOneWidget);
      expect(
        find.text(
          'Every Kapy AI chat is deleted on all your devices. This can’t be '
          'undone.',
        ),
        findsOneWidget,
      );

      expectRedSheetAction(
        tester,
        find.byKey(const ValueKey('kapy-ai-clear-confirm')),
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ai-clear-confirm')));
      await tester.pumpAndSettle();
      expect(ai.calls, contains('clearHistory'));
    });

    group('Memory', () {
      Future<KapyMemories> memoriesWith(List<String> things) async {
        final memories = KapyMemories(store);
        await memories.load();
        for (final thing in things) {
          memories.remember(thing);
        }
        return memories;
      }

      testWidgets('is on by default, with nothing remembered yet', (
        tester,
      ) async {
        final memories = await memoriesWith([]);
        ai = FakeKapyAi(pro: true)..memoryStore = memories;
        await _openSettings(tester, kapyAi: ai, reveal: 'kapy-ai-forget-all');

        expect(find.text('Memory'), findsOneWidget);
        expect(
          find.text(
            'Short facts you tell it, used in later chats. Kept on this Mac.',
          ),
          findsOneWidget,
        );
        expect(find.text('None'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('kapy-ai-forget-all')));
        await tester.pumpAndSettle();
        expect(
          find.text('Forget what Kapy AI remembers?'),
          findsNothing,
          reason: 'nothing to forget',
        );

        await tester.tap(
          find.byWidgetPredicate(
            (w) => w is SettingsToggleRow && w.title == 'Remember what matters',
          ),
        );
        await tester.pumpAndSettle();
        expect(memories.on, isFalse);
      });

      testWidgets('lists everything, with Edit and Delete', (tester) async {
        final memories = await memoriesWith([
          'Gunjan is my colleague',
          'Keep answers short',
        ]);
        memories.syncing = true;
        ai = FakeKapyAi(pro: true)..memoryStore = memories;
        await _openSettings(tester, kapyAi: ai, reveal: 'kapy-ai-memories');
        expect(find.text('2'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('kapy-ai-memories-open')));
        await tester.pumpAndSettle();
        expect(find.text('What Kapy AI remembers'), findsWidgets);
        expect(find.text('Gunjan is my colleague'), findsOneWidget);
        expect(find.text('Keep answers short'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('kapy-ai-memory-edit')).last,
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('kapy-ai-memory-field')),
          'Gunjan is my manager',
        );
        await tester.tap(find.byKey(const ValueKey('kapy-ai-memory-save')));
        await tester.pumpAndSettle();
        expect(find.text('Gunjan is my manager'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('kapy-ai-memory-delete')).first,
        );
        await tester.pumpAndSettle();
        expect(memories.all.map((m) => m.text.v), ['Gunjan is my manager']);

        await tester.tap(find.byKey(const ValueKey('kapy-ai-memories-done')));
        await tester.pumpAndSettle();
        expect(find.text('1'), findsOneWidget);
      });

      testWidgets('Forget everything asks once, and says where', (
        tester,
      ) async {
        final memories = await memoriesWith(['Keep answers short']);
        ai = FakeKapyAi(pro: true)..memoryStore = memories;
        await _openSettings(tester, kapyAi: ai, reveal: 'kapy-ai-forget-all');
        expect(find.text('Forget what Kapy AI remembers…'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('kapy-ai-forget-all')));
        await tester.pumpAndSettle();
        expect(memories.all, hasLength(1));
        expect(find.text('Forget what Kapy AI remembers?'), findsOneWidget);
        expect(
          find.text(
            'Kapy AI forgets everything it remembers, on this Mac. This '
            'can’t be undone.',
          ),
          findsOneWidget,
        );
        expectRedSheetAction(
          tester,
          find.byKey(const ValueKey('kapy-ai-forget-all-confirm')),
        );
        await tester.tap(
          find.byKey(const ValueKey('kapy-ai-forget-all-confirm')),
        );
        await tester.pumpAndSettle();
        expect(memories.all, isEmpty);
        expect(find.text('None'), findsOneWidget);
      });

      testWidgets('search finds it', (tester) async {
        ai = FakeKapyAi(pro: true)..memoryStore = await memoriesWith([]);
        await _openSettings(tester, kapyAi: ai);
        await tester.enterText(find.byType(TextField).first, 'remember');
        await tester.pumpAndSettle();
        expect(find.text('What Kapy AI remembers'), findsOneWidget);
      });
    });

    testWidgets('Clear… says it deletes the recaps too', (tester) async {
      ai = FakeKapyAi(pro: true)..recaps = true;
      await _openSettings(tester, kapyAi: ai, reveal: 'kapy-ai-clear-history');

      await tester.tap(find.byKey(const ValueKey('kapy-ai-clear-history')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Every Kapy AI chat is deleted on all your devices. This also '
          'deletes your recaps. This can’t be undone.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the shortcut has a row, and search finds the groups', (
      tester,
    ) async {
      ai = FakeKapyAi(pro: true);
      await _openSettings(
        tester,
        kapyAi: ai,
        section: SettingsSection.shortcuts,
      );
      expect(find.text('Open or close Kapy AI'), findsOneWidget);
      expect(find.text('Kapy AI large view'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shortcut-kapyAiLargeView')),
        findsOneWidget,
      );

      await _openSettings(tester, kapyAi: ai);
      await tester.enterText(
        find.byKey(const ValueKey('settings-search')),
        'without the internet',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('settings-search-result-kapy-ai-device-model'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a build without Kapy AI has none of its settings', (
      tester,
    ) async {
      kapyAiAvailable = false;
      await _openSettings(tester, kapyAi: ai);

      expect(find.text('Answer with an app you already use'), findsNothing);
      expect(find.byKey(const ValueKey('kapy-ai-toggle')), findsNothing);

      await _openSettings(
        tester,
        kapyAi: ai,
        section: SettingsSection.shortcuts,
      );
      expect(find.text('Open or close Kapy AI'), findsNothing);
      expect(find.text('Kapy AI large view'), findsNothing);

      await _openSettings(tester, kapyAi: ai);
      await tester.enterText(
        find.byKey(const ValueKey('settings-search')),
        'kapy ai',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-search-result-kapy-ai-toggle')),
        findsNothing,
      );
    });

    testWidgets('Manage accounts… lands on the account it names', (
      tester,
    ) async {
      ai = FakeKapyAi(
        accountList: const [
          KapyAccountState(
            kind: KapyAccountKind.openRouter,
            status: KapyAccountStatus.notConnected,
          ),
        ],
      );
      await _openSettings(
        tester,
        kapyAi: ai,
        reveal: 'kapy-account-openRouter',
      );

      final row = tester.getRect(
        find.byKey(const ValueKey('kapy-account-openRouter')),
      );
      final dialog = tester.getRect(
        find.byKey(const ValueKey('settings-dialog-content')),
      );
      expect(row.top, greaterThanOrEqualTo(dialog.top));
      expect(row.bottom, lessThanOrEqualTo(dialog.bottom));
    });
  });

  group('goldens', () {
    void dark(WidgetTester tester) {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    }

    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a narrow window, the panel over the page', (tester) async {
      dark(tester);
      notes.create(body: 'Trip budget\n900 flights\n600 hotel');
      ai = FakeKapyAi(pro: true)
        ..set(
          current: KapyChat(
            id: 'c1',
            title: 'Trip budget',
            createdAt: DateTime(2026, 11, 17),
            updatedAt: DateTime(2026, 11, 17),
            model: KapyModel.cloud,
            messages: [
              KapyMessage(
                id: 'q',
                role: KapyRole.user,
                text: 'What’s still left to book for Lisbon?',
                at: DateTime(2026, 11, 17),
              ),
              KapyMessage(
                id: 'a',
                role: KapyRole.assistant,
                text:
                    'Two things are still open: travel insurance and the '
                    'offline maps.',
                at: DateTime(2026, 11, 17),
                model: KapyModel.cloud,
              ),
            ],
          ),
          model: KapyModel.cloud,
        );
      await _pump(tester, size: const Size(1100, 760));
      await tester.tap(_button);
      await settle(tester);

      expect(
        find.byKey(const ValueKey('day-strip-date')),
        findsOneWidget,
        reason: 'the day keeps its capsule beside the panel',
      );
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/kapy_ai_narrow_dark.png'),
      );
    });

    testWidgets('the phone’s sheet', (tester) async {
      dark(tester);
      notes.create(body: 'Trip budget\n900 flights\n600 hotel');
      await _pump(
        tester,
        size: const Size(390, 844),
        platform: TargetPlatform.iOS,
      );
      await _askAboutNoteOnPhone(tester);
      await settle(tester);
      ai.set(answering: false);
      await settle(tester);

      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/kapy_ai_phone_dark.png'),
      );
    });

    testWidgets('the panel beside the page', (tester) async {
      dark(tester);
      notes.create(body: 'Trip budget\n900 flights\n600 hotel');
      await _pump(tester, size: const Size(1500, 800));
      await tester.tap(_button);
      await settle(tester);

      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/kapy_ai_beside_dark.png'),
      );
    });

    testWidgets('Settings, Kapy AI on Pro', (tester) async {
      ai = FakeKapyAi(
        pro: true,
        deviceState: const DeviceModelState(
          status: DeviceModelStatus.ready,
          model: FakeKapyAi.gemma,
          totalBytes: 2600000000,
          receivedBytes: 2600000000,
        ),
        accountList: const [
          KapyAccountState(
            kind: KapyAccountKind.codex,
            status: KapyAccountStatus.connected,
            models: [FakeKapyAi.gpt],
          ),
          KapyAccountState(
            kind: KapyAccountKind.claudeCode,
            status: KapyAccountStatus.connected,
            models: [FakeKapyAi.sonnet],
          ),
          KapyAccountState(
            kind: KapyAccountKind.openRouter,
            status: KapyAccountStatus.connected,
            detail: '4f2a',
          ),
        ],
      )..defaultModel = KapyModel.cloud;
      await _openSettings(
        tester,
        kapyAi: ai,
        reveal: 'kapy-account-openRouter',
      );
      await settle(tester);

      await expectLater(
        find.byKey(const ValueKey('settings-dialog-content')),
        matchesGoldenFile('goldens/kapy_ai_settings_pro_dark.png'),
      );
    });

    testWidgets('Settings, Your accounts on Free', (tester) async {
      ai = FakeKapyAi(
        deviceState: const DeviceModelState(
          status: DeviceModelStatus.notDownloaded,
          model: FakeKapyAi.gemma,
          totalBytes: 2600000000,
        ),
        accountList: const [
          KapyAccountState(
            kind: KapyAccountKind.codex,
            status: KapyAccountStatus.notConnected,
          ),
          KapyAccountState(
            kind: KapyAccountKind.claudeCode,
            status: KapyAccountStatus.error,
          ),
          KapyAccountState(
            kind: KapyAccountKind.openRouter,
            status: KapyAccountStatus.notConnected,
          ),
        ],
      );
      await _openSettings(
        tester,
        kapyAi: ai,
        reveal: 'kapy-account-openRouter',
      );
      await settle(tester);
      // Claude Code was found but is signed out: its status says so, the
      // same as the line under it.
      final claude = find.byKey(const ValueKey('kapy-account-claudeCode'));
      expect(
        find.descendant(of: claude, matching: find.text('Signed out')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: claude, matching: find.text('Not found')),
        findsNothing,
      );

      await expectLater(
        find.byKey(const ValueKey('settings-dialog-content')),
        matchesGoldenFile('goldens/kapy_ai_settings_free_dark.png'),
      );
    });
  });

  group("a phone's ask bar (KAP-1000)", () {
    final bar = find.byKey(const ValueKey('kapy-ask-bar'));
    final box = find.byKey(const ValueKey('kapy-ask-box'));
    final field = find.byKey(const ValueKey('kapy-ask-field'));
    final sheet = find.byKey(const ValueKey('kapy-ai-sheet'));
    final home = find.byKey(const ValueKey('home-title-notes'));

    Future<void> pumpPhone(
      WidgetTester tester, {
      FolderStore? folders,
      TargetPlatform platform = TargetPlatform.iOS,
    }) async {
      await _pump(
        tester,
        size: const Size(390, 844),
        platform: platform,
        folders: folders,
      );
      final back = find.byKey(const ValueKey('note-back'));
      if (back.evaluate().isNotEmpty) {
        await tester.tap(back);
        await tester.pumpAndSettle();
      }
    }

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    String words(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const ValueKey('kapy-ask-bar-words')))
        .data!;

    for (final shows in [true, false]) {
      testWidgets('Talk is in the box only while the server lets the account '
          'talk (${shows ? 'it does' : 'it does not'})', (tester) async {
        ai.talkShows = shows;
        await pumpPhone(tester);
        await tap(tester, bar);
        expect(box, findsOneWidget);
        expect(
          find.byKey(const ValueKey('kapy-talk')),
          shows ? findsOneWidget : findsNothing,
        );
      });
    }

    testWidgets('a phone store build without talking has no Talk in the box, '
        'even with the server letting the account talk', (tester) async {
      talkInBuild = false;
      addTearDown(() => talkInBuild = true);
      ai.talkShows = true;
      await pumpPhone(tester);
      await tap(tester, bar);
      expect(box, findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-talk')), findsNothing);
    });

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets('on ${platform.name}, the bar, its box, the answer and its '
          'picker name no desktop keys or clicks (KAP-115)', (tester) async {
        final semantics = tester.ensureSemantics();
        final keys = RegExp(
          r'Ctrl|Cmd|Alt ?\+|Option ?\+|Shift ?\+|[⌘⌥⌃⇧↵]|\besc\b|[Cc]lick',
        );
        void expectNoKeys(String where) {
          final shown = [
            for (final tip in tester.widgetList<Tooltip>(find.byType(Tooltip)))
              tip.message ?? '',
            for (final text in tester.widgetList<Text>(find.byType(Text)))
              text.data ?? text.textSpan?.toPlainText() ?? '',
          ];
          expect(shown.where(keys.hasMatch), isEmpty, reason: where);
          expect(
            find.semantics.byPredicate(
              (node) =>
                  keys.hasMatch(node.label) ||
                  keys.hasMatch(node.tooltip) ||
                  keys.hasMatch(node.hint),
            ),
            findsNothing,
            reason: where,
          );
        }

        await pumpPhone(tester, platform: platform);
        expectNoKeys('the bar');
        await tap(tester, bar);
        expectNoKeys('the box');
        await tap(tester, find.byKey(const ValueKey('kapy-ai-add')));
        expectNoKeys('the add menu');
        await tap(tester, find.byKey(const ValueKey('kapy-ai-add-model')));
        expect(find.byType(KapyAiPicker), findsOneWidget);
        expectNoKeys('the picker');
        await tap(tester, find.byKey(const ValueKey('kapy-ai-add')));
        await tap(tester, find.byKey(const ValueKey('kapy-ai-add-model')));
        await tester.enterText(field, 'What is due Friday?');
        await tester.testTextInput.receiveAction(TextInputAction.send);
        await tester.pumpAndSettle();
        expect(sheet, findsOneWidget);
        expectNoKeys('the answer');
        semantics.dispose();
      });
    }

    testWidgets('the bar has no Kapy AI tab beside it, and stands over Notes, '
        'Tasks and Calendar alike', (tester) async {
      await pumpPhone(tester);
      expect(find.byKey(const ValueKey('bar-kapyAi')), findsNothing);
      expect(find.text('Kapy AI'), findsNothing);
      for (final tab in ['tasks', 'calendar', 'notes']) {
        final where = find.byKey(ValueKey('bar-$tab'));
        if (where.evaluate().isEmpty) continue;
        await tap(tester, where);
        expect(bar, findsOneWidget, reason: tab);
        expect(words(tester), 'Search or ask Kapy', reason: tab);
      }
    });

    testWidgets('Notes has no search well: the bar finds and asks', (
      tester,
    ) async {
      await pumpPhone(tester);
      expect(find.byType(SidebarSearchField), findsNothing);
      expect(home, findsOneWidget);
    });

    testWidgets('a question asks in a new chat, and its answer rises over '
        'the tab it was asked on, which Back leaves as it was', (tester) async {
      notes.create(body: 'Groceries\nOat milk, lemons');
      await pumpPhone(tester);
      await tester.longPress(find.text('Groceries'));
      await tester.pumpAndSettle();
      await tap(tester, find.text('Select'));
      final picked = find.text('1 selected');
      expect(picked, findsOneWidget);

      ai.calls.clear();
      await tap(tester, bar);
      expect(box, findsOneWidget);
      await tester.enterText(field, 'What is due Friday?');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(ai.calls, ['newChat', 'ask:What is due Friday?:']);
      expect(box, findsNothing);
      expect(sheet, findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(
        tester.widget<PhoneSpaces>(find.byType(PhoneSpaces)).tab,
        PhoneTab.notes,
      );
      expect(picked, findsOneWidget);
    });

    testWidgets('typing finds a note, and a tap opens it', (tester) async {
      notes.create(body: 'Sintra day plan\nTrain at nine');
      await pumpPhone(tester);
      await tap(tester, bar);
      await tester.enterText(field, 'sintra');
      await tester.pumpAndSettle();
      final row = find.byKey(
        const ValueKey('command-menu-row-Sintra day plan'),
      );
      expect(row, findsOneWidget);
      expect(
        find.byKey(const ValueKey('command-menu-row-Ask Kapy about “sintra”')),
        findsOneWidget,
      );
      // Ask is the last row, nearest the box.
      expect(
        tester
            .getRect(
              find.byKey(
                const ValueKey('command-menu-row-Ask Kapy about “sintra”'),
              ),
            )
            .top,
        greaterThan(tester.getRect(row).top),
      );
      ai.calls.clear();
      await tap(tester, row);
      expect(box, findsNothing);
      expect(ai.calls, isEmpty);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is NoteField &&
              widget.controller.text.contains('Train at nine'),
        ),
        findsOneWidget,
      );
    });

    for (final android in [false, true]) {
      testWidgets('Back from a note the box found opens the box again with '
          'what was typed${android ? ", on Android's back too" : ''} '
          '(KAP-488)', (tester) async {
        notes.create(body: 'Sintra day plan\nTrain at nine');
        await pumpPhone(
          tester,
          platform: android ? TargetPlatform.android : TargetPlatform.iOS,
        );
        await tap(tester, bar);
        await tester.enterText(field, 'sintra');
        await tester.pumpAndSettle();
        await tap(
          tester,
          find.byKey(const ValueKey('command-menu-row-Sintra day plan')),
        );
        expect(box, findsNothing);
        if (android) {
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(find.byKey(const ValueKey('note-back')));
        }
        await tester.pumpAndSettle();
        expect(box, findsOneWidget);
        expect(tester.widget<TextField>(field).controller!.text, 'sintra');
        expect(
          find.byKey(const ValueKey('command-menu-row-Sintra day plan')),
          findsOneWidget,
        );

        // Put away with nothing, the box stays put away on the next Back.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(box, findsNothing);
        expect(home, findsOneWidget);
      });
    }

    testWidgets('words put away unsent are there when the box opens again, '
        'until cleared (KAP-1049)', (tester) async {
      await pumpPhone(tester);
      String typed() => tester.widget<TextField>(field).controller!.text;

      await tap(tester, bar);
      await tester.enterText(field, 'What is due Fri');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(box, findsNothing);
      await tap(tester, bar);
      expect(typed(), 'What is due Fri');

      await tester.enterText(field, '');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, bar);
      expect(typed(), isEmpty, reason: 'cleared');
    });

    testWidgets('a note opened from the list does not open the box on Back', (
      tester,
    ) async {
      notes.create(body: 'Sintra day plan\nTrain at nine');
      await pumpPhone(tester);
      await tap(tester, find.text('Sintra day plan').first);
      await tap(tester, find.byKey(const ValueKey('note-back')));
      expect(box, findsNothing);
      expect(home, findsOneWidget);
    });

    testWidgets('with nobody to answer, the box suggests nothing but still '
        'finds', (tester) async {
      notes.create(body: 'Sintra day plan\nTrain at nine');
      await pumpPhone(tester);
      await tap(tester, bar);
      expect(
        find.byKey(const ValueKey('kapy-ask-suggestions')),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      ai.set(
        device: const DeviceModelState(status: DeviceModelStatus.notDownloaded),
      );
      await tester.pumpAndSettle();
      await tap(tester, bar);
      expect(box, findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ask-suggestions')), findsNothing);
      await tester.enterText(field, 'sintra');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('command-menu-row-Sintra day plan')),
        findsOneWidget,
      );
    });

    testWidgets('Chats above the open bar opens the chats in the sheet', (
      tester,
    ) async {
      ai.chatList = [
        KapyChat(
          id: 'a',
          title: 'Find my notes about Lisbon',
          createdAt: DateTime(2026, 11, 19, 8),
          updatedAt: DateTime(2026, 11, 19, 8),
          model: KapyModel.cloud,
        ),
      ];
      await pumpPhone(tester);
      await tap(tester, bar);
      await tap(tester, find.byKey(const ValueKey('kapy-ask-chats')));
      expect(box, findsNothing);
      expect(sheet, findsOneWidget);
      expect(find.text('Find my notes about Lisbon'), findsOneWidget);
      expect(find.text('Search chats'), findsOneWidget);
    });

    testWidgets("an account's Add row opens Settings at that account", (
      tester,
    ) async {
      ai.accountList = const [
        KapyAccountState(
          kind: KapyAccountKind.openRouter,
          status: KapyAccountStatus.notConnected,
        ),
      ];
      await pumpPhone(tester);
      await tap(tester, bar);
      await tap(tester, find.byKey(const ValueKey('kapy-ai-add')));
      await tap(tester, find.byKey(const ValueKey('kapy-ai-add-model')));
      await tap(
        tester,
        find.byKey(const ValueKey('kapy-ai-connect-openRouter')),
      );
      final settings = tester.widget<SettingsDialog>(
        find.byType(SettingsDialog),
      );
      expect(settings.section, SettingsSection.kapyAi);
      expect(settings.reveal, kapyAccountRowId(KapyAccountKind.openRouter));
    });

    testWidgets('switched off, the bar only searches, and back on it asks '
        'again', (tester) async {
      await pumpPhone(tester);
      expect(words(tester), 'Search or ask Kapy');
      ai.enabled = false;
      await tester.pumpAndSettle();
      expect(words(tester), 'Search notes, tasks and events');
      await tap(tester, bar);
      expect(find.byKey(const ValueKey('kapy-ask-chats')), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      ai.enabled = true;
      await tester.pumpAndSettle();
      expect(words(tester), 'Search or ask Kapy');
    });

    testWidgets('Drawings has no search well: the box finds a drawing by its '
        'name and opens it without filter controls', (tester) async {
      final drawing = notes.create(drawing: true);
      notes.updateDrawing(drawing.id, NoteDrawing.empty, title: 'Sintra map');
      await pumpPhone(tester, folders: FolderStore(store));
      await tap(tester, find.byKey(const ValueKey('sidebar-menu')));
      await tap(tester, find.byKey(const ValueKey('sidebar-place-drawings')));
      expect(find.byType(SidebarSearchField), findsNothing);
      expect(bar, findsOneWidget);
      await tester.drag(find.text('Sintra map').first, const Offset(0, 140));
      await tester.pumpAndSettle();
      await tap(tester, find.byKey(const ValueKey('sidebar-notes-filter')));
      expect(find.text('All drawings'), findsWidgets);
      expect(find.text('Media'), findsNothing);
      await tap(tester, find.byKey(const ValueKey('notes-filter-done')));

      await tap(tester, bar);
      expect(find.text('View'), findsNothing);
      expect(find.text('Filter'), findsNothing);
      await tester.enterText(field, 'sintra');
      await tester.pumpAndSettle();
      final row = find.descendant(
        of: box,
        matching: find.byKey(const ValueKey('command-menu-row-Sintra map')),
      );
      expect(row, findsOneWidget);
      await tap(tester, row);
      expect(box, findsNothing);
      expect(find.byKey(const ValueKey('note-back')), findsOneWidget);
    });

    testWidgets('a build without Kapy AI has a bar that only searches', (
      tester,
    ) async {
      kapyAiAvailable = false;
      await pumpPhone(tester);
      expect(words(tester), 'Search notes, tasks and events');
      expect(find.byKey(const ValueKey('sidebar-menu')), findsOneWidget);
    });

    testWidgets('an answer put away while it is written leaves a dot, and a '
        'tap on the bar brings it back', (tester) async {
      await pumpPhone(tester);
      await tap(tester, bar);
      await tester.enterText(field, 'What is due Friday?');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      ai.set(answering: true);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kapy-ask-bar-dot')), findsOneWidget);
      await tap(tester, bar);
      expect(box, findsNothing);
      expect(sheet, findsOneWidget);
      ai.set(answering: false);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kapy-ask-bar-dot')), findsNothing);
    });

    testWidgets("inside a note, the pill and the format bar's first button "
        'ask about it', (tester) async {
      notes.create(body: 'Call with Arjun\nPricing page by Friday');
      await _pump(
        tester,
        size: const Size(390, 844),
        platform: TargetPlatform.iOS,
      );
      final pill = find.byKey(const ValueKey('kapy-note-pill-ask'));
      if (pill.evaluate().isEmpty) {
        await tap(tester, find.text('Call with Arjun').first);
      }
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('page-kapy-ai')), findsNothing);
      await tap(tester, pill);
      expect(box, findsOneWidget);
      // No chip comes by itself; the box says what it can do beside a note.
      expect(find.byKey(const ValueKey('kapy-ask-note')), findsNothing);
      expect(
        find.descendant(of: box, matching: find.text(kapyAiHintBesideNote)),
        findsOneWidget,
      );
      ai.calls.clear();
      await tap(tester, find.text('Sum it up'));
      expect(ai.calls.first, 'newChat');
      expect(ai.calls[1], startsWith('ask:Sum it up:'));
      expect(sheet, findsOneWidget);
    });
  });

  group("a meeting's note asks about itself, above the bar (KAP-1009)", () {
    final chips = find.byKey(const ValueKey('kapy-bar-suggestions'));

    /// A note holding a meeting's recording, what was said written down or
    /// not.
    Note meetingNote({bool words = true, bool hidden = false}) {
      final note = notes.create(
        body: 'Weekly design sync\n${NoteAttachmentRef.placeholder}\nAgenda',
      );
      notes.updateDocument(note.id, note.body, note.formats, [
        NoteMeetingRef(
          offset: note.body.indexOf(NoteAttachmentRef.placeholder),
          hash: 'meeting-20261117T160000-a9ee088e',
          key: Uint8List(32),
          startedAt: DateTime(2026, 11, 17, 16).millisecondsSinceEpoch,
          durationMs: 30 * 60000,
          stage: words ? MeetingNoteStage.done : MeetingNoteStage.needsSpeech,
          device: 'Mac',
          transcript: words
              ? VoiceTranscript(
                  lang: 'en',
                  engine: 'e',
                  at: 1,
                  segments: const [
                    TranscriptSegment(
                      s: 0,
                      e: 2000,
                      t: 'Then the launch moves.',
                      speaker: 1,
                    ),
                  ],
                )
              : null,
        ),
      ]);
      if (hidden) notes.hide(note.id);
      return notes.byId(note.id)!;
    }

    testWidgets('three questions over the bar, and one pressed is asked '
        'about that note', (tester) async {
      final note = meetingNote();
      await _pump(tester);

      expect(chips, findsOneWidget);
      expect(_bar, findsOneWidget);
      expect(
        tester.getBottomLeft(chips).dy,
        lessThan(tester.getTopLeft(_bar).dy),
        reason: 'just above the bar',
      );
      for (final text in [
        'Write the follow-up',
        'What did we agree on?',
        'Anything I missed?',
      ]) {
        expect(
          find.descendant(of: chips, matching: find.text(text)),
          findsOneWidget,
        );
      }
      expect(ai.calls.where((call) => call.startsWith('ask')), isEmpty);

      await tester.tap(find.text('Anything I missed?'));
      await tester.pumpAndSettle();
      expect(ai.calls, contains('ask:Anything I missed?:${note.id}'));
      expect(_panel, findsOneWidget);
      expect(chips, findsNothing, reason: 'the panel is where to ask now');
    });

    testWidgets("the page's foot makes room for the chips too", (tester) async {
      meetingNote();
      await _pump(tester);
      final room = tester
          .widget<KapyBarRoom>(find.byType(KapyBarRoom).first)
          .room;
      final context = tester.element(_bar);
      expect(
        room,
        KapyPageBar.roomOf(context) + KapyBarSuggestions.roomOf(context),
      );
    });

    testWidgets('none on a plain note', (tester) async {
      notes.create(body: 'Trip budget');
      await _pump(tester);
      expect(_bar, findsOneWidget);
      expect(chips, findsNothing);
    });

    testWidgets('none before what was said is written down', (tester) async {
      meetingNote(words: false);
      await _pump(tester);
      expect(_bar, findsOneWidget);
      expect(chips, findsNothing);
    });

    testWidgets('none on a Hidden note', (tester) async {
      meetingNote(hidden: true);
      notes.create(body: 'Trip budget');
      await _pump(tester, hiddenNotesGate: _OpenHiddenGate());
      final toggle = shortcuts.bindingFor(ShortcutAction.toggleHiddenFolder)!;
      final keys = [
        if (toggle.meta) LogicalKeyboardKey.metaLeft,
        if (toggle.control) LogicalKeyboardKey.controlLeft,
        if (toggle.alt) LogicalKeyboardKey.altLeft,
        if (toggle.shift) LogicalKeyboardKey.shiftLeft,
      ];
      for (final key in keys) {
        await tester.sendKeyDownEvent(key);
      }
      await tester.sendKeyEvent(toggle.logicalKey);
      for (final key in keys.reversed) {
        await tester.sendKeyUpEvent(key);
      }
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Weekly design sync'),
        findsWidgets,
        reason: 'the meeting note open in Hidden Notes',
      );
      expect(_bar, findsOneWidget);
      expect(chips, findsNothing);
    });

    testWidgets("on a phone, the note's own ask box offers the same three", (
      tester,
    ) async {
      final note = meetingNote();
      await _pump(
        tester,
        size: const Size(390, 844),
        platform: TargetPlatform.iOS,
      );
      final pill = find.byKey(const ValueKey('kapy-note-pill-ask'));
      if (pill.evaluate().isEmpty) {
        await tester.tap(find.text('Weekly design sync').first);
        await tester.pumpAndSettle();
      }
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.tap(pill);
      await tester.pumpAndSettle();
      final box = find.byKey(const ValueKey('kapy-ask-box'));
      for (final text in [
        'Write the follow-up',
        'What did we agree on?',
        'Anything I missed?',
      ]) {
        expect(
          find.descendant(of: box, matching: find.text(text)),
          findsOneWidget,
        );
      }
      expect(find.text('Sum it up'), findsNothing);
      ai.calls.clear();
      await tester.tap(find.text('What did we agree on?'));
      await tester.pumpAndSettle();
      expect(ai.calls, contains('ask:What did we agree on?:${note.id}'));
    });

    testWidgets('nothing promised while Kapy AI is off, or while nothing can '
        'answer', (tester) async {
      meetingNote();
      ai.enabled = false;
      await _pump(tester);
      expect(_bar, findsOneWidget);
      expect(chips, findsNothing);

      ai.enabled = true;
      ai.set(
        device: const DeviceModelState(status: DeviceModelStatus.notDownloaded),
      );
      await _pump(tester);
      expect(chips, findsNothing);
    });
  });

  group('Make a post under My day (KAP-1079)', () {
    final chip = find.byKey(const ValueKey('make-post'));
    const day = 'My day\nRan 5k after work, first run in a while.';

    Note myDay({bool readable = true}) {
      final note = notes.create(body: day);
      if (readable) ai.postNotes = {...ai.postNotes, note.id};
      return note;
    }

    /// The notes the page's editors show.
    Iterable<String> open(WidgetTester tester) => tester
        .widgetList<NoteEditor>(find.byType(NoteEditor))
        .map((editor) => editor.noteId);

    testWidgets('sits under the words of a day\'s My day, says its cost the '
        'first time on Kapy AI Cloud, and makes the post', (tester) async {
      final note = myDay();
      ai.defaultModel = KapyModel.cloud;
      await _pump(tester);
      expect(open(tester), contains(note.id));
      expect(chip, findsOneWidget);
      expect(find.text('Make a post · 1 credit'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('note-under-words')),
          matching: chip,
        ),
        findsOneWidget,
        reason: 'under the note\'s last line',
      );
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(ai.calls, contains('makePost:${note.id}'));
    });

    testWidgets("My day's Share makes the same post, and closes for its "
        'draft', (tester) async {
      final note = myDay();
      ai.defaultModel = KapyModel.cloud;
      await _pump(tester);
      expect(open(tester), contains(note.id));
      await tester.tap(find.byKey(const ValueKey('page-more')).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('page-more-share')));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('share-post'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.textContaining('1 credit')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('share-post-button')));
      await tester.pumpAndSettle();
      expect(ai.calls, contains('makePost:${note.id}'));
      expect(row, findsNothing);
    });

    testWidgets('says no cost once a post was made', (tester) async {
      myDay();
      ai
        ..defaultModel = KapyModel.cloud
        ..madePosts = true;
      await _pump(tester);
      expect(find.text('Make a post'), findsOneWidget);
      expect(find.textContaining('credit'), findsNothing);
    });

    testWidgets("nor on a model of the person's own", (tester) async {
      myDay();
      await _pump(tester);
      expect(ai.defaultModel.kind, isNot(KapyModelKind.cloud));
      expect(find.text('Make a post'), findsOneWidget);
    });

    testWidgets('on a phone too', (tester) async {
      final note = myDay();
      await _pump(
        tester,
        size: const Size(390, 844),
        platform: TargetPlatform.iOS,
      );
      if (chip.evaluate().isEmpty) {
        await tester.tap(find.text('My day').first);
        await tester.pumpAndSettle();
      }
      expect(chip, findsOneWidget);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(ai.calls, contains('makePost:${note.id}'));
    });

    testWidgets('never on another note', (tester) async {
      final note = notes.create(body: 'Trip budget\nflights 420');
      ai.postNotes = {note.id};
      await _pump(tester);
      expect(open(tester), contains(note.id));
      expect(chip, findsNothing);
    });

    testWidgets("another note offers it in Share's More instead, and makes "
        'the post from that note', (tester) async {
      final note = notes.create(body: 'Trip budget\nflights 420');
      ai.postNotes = {note.id};
      await _pump(tester);
      expect(open(tester), contains(note.id));
      await tester.tap(find.byKey(const ValueKey('page-more')).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('page-more-share')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('share-post-button')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('share-out-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('share-post')));
      await tester.pumpAndSettle();
      expect(ai.calls, contains('makePost:${note.id}'));
    });

    testWidgets("never on a My day it can't start from", (tester) async {
      final note = myDay(readable: false);
      await _pump(tester);
      expect(open(tester), contains(note.id));
      expect(chip, findsNothing);
    });

    testWidgets('never while Kapy AI is off', (tester) async {
      final note = myDay();
      ai.enabled = false;
      await _pump(tester);
      expect(open(tester), contains(note.id));
      expect(chip, findsNothing);
    });

    testWidgets('never on a hidden My day, even with Hidden Notes open', (
      tester,
    ) async {
      final note = myDay();
      notes.hide(note.id);
      notes.create(body: 'Trip budget');
      await _pump(tester, hiddenNotesGate: _OpenHiddenGate());
      final toggle = shortcuts.bindingFor(ShortcutAction.toggleHiddenFolder)!;
      final keys = [
        if (toggle.meta) LogicalKeyboardKey.metaLeft,
        if (toggle.control) LogicalKeyboardKey.controlLeft,
        if (toggle.alt) LogicalKeyboardKey.altLeft,
        if (toggle.shift) LogicalKeyboardKey.shiftLeft,
      ];
      for (final key in keys) {
        await tester.sendKeyDownEvent(key);
      }
      await tester.sendKeyEvent(toggle.logicalKey);
      for (final key in keys.reversed) {
        await tester.sendKeyUpEvent(key);
      }
      await tester.pumpAndSettle();
      if (!open(tester).contains(note.id)) {
        await tester.tap(find.text('My day').first);
        await tester.pumpAndSettle();
      }
      expect(open(tester), contains(note.id));
      expect(chip, findsNothing);
    });
  });
}

/// The middle of the page, past the pane with the rail and the list, which
/// the page runs under along with the window's row on a Mac.
double _pageCentre(WidgetTester tester) {
  final page = tester.getRect(find.byType(PagePane));
  final start = find.byType(PageStart).evaluate().isEmpty
      ? page.left
      : tester.widget<PageStart>(find.byType(PageStart)).start;
  return (start + page.right) / 2;
}
