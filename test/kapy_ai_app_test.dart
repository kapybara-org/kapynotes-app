import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_memory.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_drawing.dart';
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
import 'package:kapy_notes/ui/compact_icon_button.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/floating_glass.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_conversation.dart'
    show KapyAiEmpty, KapySuggestion;
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_parts.dart' show kapyDeviceWord;
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_picker.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/window_pane.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_settings.dart';
import 'package:kapy_notes/ui/page_pane.dart';
import 'package:kapy_notes/ui/phone_home_header.dart' show PhoneTitleBar;
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:kapy_notes/ui/sidebar.dart' show SidebarSearchField;
import 'package:material_ui/material_ui.dart';

import 'billing/billing_fakes.dart';
import 'fake_kapy_ai.dart';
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
    ),
  );
  await tester.pumpAndSettle();
}

Finder get _button => find.byKey(const ValueKey('page-kapy-ai'));
Finder get _panel => find.byKey(const ValueKey('kapy-ai-panel'));
Finder get _ask => find.byKey(const ValueKey('sidebar-ask-kapy'));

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

    // KAP-902: an untitled note's chip said "This note · New Note" while its
    // header, tab and the list named it by its first line of words.
    testWidgets("This note's chip names an untitled note as its header "
        'does', (tester) async {
      notes.create(body: 'New Note\n5 lakh rupees');
      await _pump(tester);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(find.text('This note · 5 lakh rupees'), findsOneWidget);
      expect(find.text('This note · New Note'), findsNothing);
    });

    testWidgets("an empty untitled note's chip says New Note, as its header "
        'does', (tester) async {
      notes.create(body: 'New Note');
      await _pump(tester);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(find.text('This note · New Note'), findsOneWidget);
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
      expect(find.text('This note · Trip budget'), findsOneWidget);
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

    testWidgets('Ask Kapy, left of New note in the list, opens the panel', (
      tester,
    ) async {
      await _pump(tester, sidebar: true);

      expect(_ask, findsOneWidget);
      expect(_button, findsNothing, reason: 'no second one beside it');
      final newNote = find.byKey(const ValueKey('sidebar-new-note'));
      expect(tester.getRect(_ask).right, tester.getRect(newNote).left);
      expect(
        tester.getCenter(_ask).dy,
        closeTo(tester.getCenter(newNote).dy, 0.5),
      );
      final tip = tester.widget<Tooltip>(
        find.descendant(of: _ask, matching: find.byType(Tooltip)),
      );
      expect(
        tip.message,
        'Ask Kapy  ${AppPlatform.isMacOS ? '⌘J' : 'Ctrl+J'}',
        reason: 'KAP-547: a Mac reads ⌘J, not Cmd + J',
      );

      await tester.tap(_ask);
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);

      // Asking again keeps the panel open, where the page's button would
      // close it.
      await tester.tap(_ask);
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);
    });

    testWidgets('with a note open, the list and the page both ask, as the '
        'board draws them', (tester) async {
      notes.create(body: 'Trip budget');
      await _pump(tester, sidebar: true);

      expect(_ask, findsOneWidget);
      expect(_button, findsOneWidget);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(find.text('This note · Trip budget'), findsOneWidget);
    });

    group('"This note" follows the note on screen', () {
      final field = find.byKey(const ValueKey('kapy-ai-field'));

      Future<void> openNote(WidgetTester tester, String title) async {
        await tester.tap(find.text(title).first);
        await tester.pumpAndSettle();
      }

      testWidgets('switching notes moves the chip, and the question reads '
          'the note on screen', (tester) async {
        final todos = notes.create(body: 'Todos\nReach out to support');
        final requirements = notes.create(
          body: 'Requirements\n5 kW rooftop system',
        );
        await _pump(tester, sidebar: true);
        await openNote(tester, 'Todos');
        await tester.tap(_button);
        await tester.pumpAndSettle();
        expect(find.text('This note · Todos'), findsOneWidget);

        await openNote(tester, 'Requirements');
        expect(find.text('This note · Requirements'), findsOneWidget);
        expect(find.text('This note · Todos'), findsNothing);

        await tester.enterText(field, 'Is this set right?');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('kapy-ai-send')));
        await tester.pumpAndSettle();
        expect(ai.calls.last, 'ask:Is this set right?:${requirements.id}');

        ai.set(answering: false);
        await openNote(tester, 'Todos');
        expect(find.text('This note · Todos'), findsOneWidget);
        await tester.enterText(field, 'What is open?');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('kapy-ai-send')));
        await tester.pumpAndSettle();
        expect(ai.calls.last, 'ask:What is open?:${todos.id}');
      });

      testWidgets('✕ asks across all notes until another note is opened', (
        tester,
      ) async {
        notes
          ..create(body: 'Todos')
          ..create(body: 'Requirements');
        await _pump(tester, sidebar: true);
        await openNote(tester, 'Todos');
        await tester.tap(_button);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('kapy-ai-chip-remove')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);

        await tester.enterText(field, 'Anything due?');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('kapy-ai-send')));
        await tester.pumpAndSettle();
        expect(ai.calls.last, 'ask:Anything due?:');

        await openNote(tester, 'Requirements');
        expect(find.text('This note · Requirements'), findsOneWidget);
      });

      testWidgets('an old chat opened beside a note carries that note’s '
          'chip, even after ✕', (tester) async {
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
        await tester.tap(find.byKey(const ValueKey('kapy-ai-chip-remove')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('kapy-ai-chats')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('kapy-ai-chat-old')));
        await tester.pumpAndSettle();

        expect(find.text('Which inverter?'), findsOneWidget);
        expect(find.text('This note · Requirements'), findsOneWidget);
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

      expect(
        _ask.hitTestable(),
        findsNothing,
        reason: 'the list is out of sight',
      );
      expect(_button, findsOneWidget);
    });

    testWidgets('Ask Kapy stays in the Notes views, out of Drawings', (
      tester,
    ) async {
      await _pump(tester, sidebar: true);
      expect(_ask, findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('rail-drawings')));
      await tester.pumpAndSettle();
      expect(_ask, findsNothing);

      await tester.tap(find.byKey(const ValueKey('rail-notes')));
      await tester.pumpAndSettle();
      expect(_ask, findsOneWidget);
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
          expect(
            overlay.left - dock.left,
            dock.right - overlay.right,
            reason: 'over the whole page at $width',
          );
          expect(overlay.left - dock.left, lessThan(16), reason: 'at $width');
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
      expect(
        tester.widget(find.byKey(const ValueKey('kapy-ai-composer-card'))),
        isA<FloatingGlass>(),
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

      expect(
        tester.getCenter(notice).dx,
        tester.getCenter(find.byType(PagePane)).dx,
      );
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

      expect(
        tester.getCenter(notice).dx,
        tester.getCenter(find.byType(PagePane)).dx,
      );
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
        expect(find.text('This note · Trip budget'), findsOneWidget);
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
      expect(_ask, findsNothing);
      await _toggleWithKeys(tester);
      expect(_panel, findsNothing);
    });

    testWidgets('a build without Kapy AI shows nothing of it', (tester) async {
      kapyAiAvailable = false;
      notes.create(body: 'Trip budget');
      await _pump(tester);

      expect(_button, findsNothing);
      expect(_ask, findsNothing);
      await _toggleWithKeys(tester);
      expect(_panel, findsNothing);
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
    Border? hairline(WidgetTester tester) {
      final box = tester.widget<DecoratedBox>(
        find
            .descendant(of: header(), matching: find.byType(DecoratedBox))
            .first,
      );
      return (box.decoration as BoxDecoration).border as Border?;
    }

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
        expect(
          hairline(tester),
          Border(
            bottom: BorderSide(
              color: tester.element(chats).palette.separator,
              width: 1 / tester.view.devicePixelRatio,
            ),
          ),
        );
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
        await tester.tap(_button);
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
        expect(hairline(tester), isNull);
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
      ai.set(
        current: KapyChat(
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
        ),
      );
      await _pump(tester, size: size, platform: platform);
      await tester.tap(_button);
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
      expect(find.text('This note · Final Requirements'), findsOneWidget);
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
      await tester.tap(_button);
      await tester.pumpAndSettle();
      return note.id;
    }

    testWidgets('a half-typed question is still there when the sheet opens '
        'again after Back', (tester) async {
      await open(tester);
      await tester.enterText(field, 'What did Arjun');
      await tester.pump();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);

      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: field, matching: find.byType(EditableText)),
            )
            .controller
            .text,
        'What did Arjun',
      );
    });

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

    testWidgets('from the note’s button it rests over the note, compact', (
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
      expect(find.text('About Call with Arjun'), findsOneWidget);
      expect(find.text('Ask, or ask for a change'), findsOneWidget);
      for (final gone in [chip, picker, chats, newChat]) {
        expect(gone, findsNothing);
      }
      expect(
        tester
            .widget<CompactIconButton>(
              find.descendant(
                of: _button,
                matching: find.byType(CompactIconButton),
              ),
            )
            .selected,
        isFalse,
        reason: 'M10 keeps Kapy AI a bare icon while its sheet is up',
      );
      for (final above in [
        find.byKey(const ValueKey('note-back')),
        _button,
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
      for (final shown in [chats, newChat, picker]) {
        expect(shown, findsOneWidget);
      }
      expect(find.text('This note · Call with Arjun'), findsOneWidget);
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

      await tester.tap(_button);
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

    testWidgets('from Quick find’s Ask row it opens at full height', (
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
      await tester.tap(find.byKey(const ValueKey('sidebar-search-field')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'sintra',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('command-menu-row-Ask Kapy AI: sintra')),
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
      expect(find.text('About Call with Arjun'), findsOneWidget);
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
      await tester.tap(_button);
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
    Finder sidebarField(String words) => find.descendant(
      of: find.byKey(const ValueKey('sidebar-search-field')),
      matching: find.text(words),
    );
    final menuField = find.byKey(const ValueKey('command-menu-field'));
    final menu = find.byKey(const ValueKey('command-menu'));
    final askRow = find.byKey(
      const ValueKey('command-menu-row-Ask Kapy AI: sintra'),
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

    testWidgets("the list's field says just Search, in Drawings too, even "
        'with Kapy AI on', (tester) async {
      await _pump(tester, sidebar: true);
      await tester.tap(find.byKey(const ValueKey('rail-drawings')));
      await tester.pumpAndSettle();
      expect(sidebarField('Search'), findsOneWidget);
      expect(sidebarField('Search or ask Kapy AI'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('rail-notes')));
      await tester.pumpAndSettle();
      expect(sidebarField('Search'), findsOneWidget);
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

    void findsEverything() {
      expect(noteRow, findsOneWidget);
      expect(drawingRow, findsOneWidget);
      expect(askRow, findsOneWidget);
    }

    void findsDrawingsAlone() {
      expect(drawingRow, findsOneWidget);
      expect(noteRow, findsNothing);
      expect(askRow, findsNothing);
    }

    testWidgets('Drawings\' field searches drawings alone, where Notes\' '
        'searches everything', (tester) async {
      tripAndMap();
      await _pump(tester, sidebar: true);
      await tester.tap(find.byKey(const ValueKey('rail-drawings')));
      await tester.pumpAndSettle();
      await searchFromField(tester);
      expect(find.text('Search or Ask Kapy AI…'), findsNothing);
      expect(find.text('Search drawings…'), findsOneWidget);
      await type(tester, 'sintra');
      findsDrawingsAlone();
      expect(
        find.descendant(of: menu, matching: find.text('Ask Kapy AI')),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(ai.calls.where((call) => call.startsWith('ask:')), isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('rail-notes')));
      await tester.pumpAndSettle();
      await searchFromField(tester);
      await type(tester, 'sintra');
      findsEverything();
    });

    testWidgets('on a phone, Drawings\' field opens on the Drawings pill, '
        'where Notes\' opens on All', (tester) async {
      tripAndMap();
      await _pump(
        tester,
        size: const Size(402, 874),
        platform: TargetPlatform.iOS,
      );
      final back = find.byKey(const ValueKey('note-back'));
      if (back.evaluate().isNotEmpty) {
        await tester.tap(back);
        await tester.pumpAndSettle();
      }
      await searchFromField(tester);
      await type(tester, 'sintra');
      findsEverything();
      await tester.tap(find.byKey(const ValueKey('command-menu-cancel')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('home-title-folders')));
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

    testWidgets('⌘K offers to ask, the list’s field reads as D01 draws it, '
        'and Tab asks with the note’s chip', (tester) async {
      final id = await openMenuOverNote(tester);
      expect(sidebarField('Search'), findsOneWidget);
      expect(sidebarField('Search or ask Kapy AI'), findsNothing);
      expect(find.text('Search or Ask Kapy AI…'), findsOneWidget);

      await type(tester, 'sintra');
      expect(askRow, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();

      expect(menu, findsNothing);
      expect(_panel, findsOneWidget);
      expect(ai.calls, ['newChat', 'ask:sintra:$id']);
      expect(find.text('This note · Trip budget'), findsOneWidget);
    });

    testWidgets('Return on the Ask row asks the same way', (tester) async {
      final id = await openMenuOverNote(tester);

      await type(tester, 'sintra');
      for (var step = 0; step < 3; step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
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
      expect(sidebarField('Search'), findsOneWidget);
      expect(sidebarField('Search or ask Kapy AI'), findsNothing);
      expect(find.text('Search…'), findsOneWidget);

      await type(tester, 'sintra');
      expect(askRow, findsNothing);
      expect(find.text('Ask Kapy AI'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(ai.calls, ['enabled:false']);
      expect(_panel, findsNothing);
    });

    testWidgets('the list’s field reads the same as the switch flips, and '
        '⌘K follows it', (tester) async {
      notes.create(body: 'Trip budget');
      await _pump(tester, sidebar: true);
      expect(sidebarField('Search'), findsOneWidget);

      ai.enabled = false;
      await tester.pumpAndSettle();
      expect(sidebarField('Search'), findsOneWidget);
      await _search(tester);
      expect(find.text('Search…'), findsOneWidget);
      expect(find.text('Search or Ask Kapy AI…'), findsNothing);
    });

    testWidgets('in a build without Kapy AI, ⌘K is exactly as it was', (
      tester,
    ) async {
      kapyAiAvailable = false;
      await openMenuOverNote(tester);
      expect(sidebarField('Search'), findsOneWidget);
      expect(find.text('Search…'), findsOneWidget);

      await type(tester, 'sintra');
      expect(askRow, findsNothing);
      expect(find.text('Ask Kapy AI'), findsNothing);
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

    testWidgets('the Search shortcut says Ask Kapy AI while it is on', (
      tester,
    ) async {
      await _openSettings(
        tester,
        kapyAi: ai,
        section: SettingsSection.shortcuts,
      );
      expect(shortcutLabel('Search or Ask Kapy AI'), findsOneWidget);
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
      expect(shortcutLabel('Search or Ask Kapy AI'), findsNothing);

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
      expect(shortcutLabel('Search or Ask Kapy AI'), findsNothing);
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
      expect(shortcutLabel('Search or Ask Kapy AI'), findsNothing);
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
      expect(find.text('Kapy AI online comes with Pro'), findsNothing);
      expect(
        find.text(
          'Kapy AI online is quickest, and your chats aren’t kept there.',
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

      expect(find.text('Kapy AI online comes with Pro'), findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ai-see-plans')), findsOneWidget);
      expect(find.text('See plans'), findsOneWidget);
      expect(find.text('Kapy AI online'), findsNothing);
      expect(
        find.text(
          'This Mac answers offline. Kapy AI online is quicker for bigger '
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
        find.text('Kept only on this $kapyDeviceWord, never synced'),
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
      await tester.tap(_button);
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

  group("a phone's Kapy AI tab", () {
    final tab = find.byKey(const ValueKey('bar-kapyAi'));
    final page = find.byKey(const ValueKey('kapy-ai-page'));
    final home = find.byKey(const ValueKey('home-title-notes'));

    Future<void> pumpPhone(WidgetTester tester, {FolderStore? folders}) async {
      await _pump(
        tester,
        size: const Size(390, 844),
        platform: TargetPlatform.iOS,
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

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets('on ${platform.name}, its page, the sheet and its picker '
          'over a note name no desktop keys or clicks (KAP-115)', (
        tester,
      ) async {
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

        notes.create(body: 'Call with Arjun\nPricing page');
        await _pump(tester, size: const Size(390, 844), platform: platform);
        await tester.tap(_button);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('kapy-ai-sheet')), findsOneWidget);
        expectNoKeys('the sheet');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        final back = find.byKey(const ValueKey('note-back'));
        if (back.evaluate().isNotEmpty) await tap(tester, back);
        await tap(tester, tab);
        expect(page, findsOneWidget);
        expectNoKeys('the page');
        await tap(tester, find.byKey(const ValueKey('kapy-ai-page-new-chat')));
        await tap(tester, find.byType(KapyAiModelButton));
        expect(find.byType(KapyAiPicker), findsOneWidget);
        expectNoKeys('the picker');
        semantics.dispose();
      });
    }

    testWidgets("mounts Kapy AI's page, lit in the bar; Notes and "
        'Back both go Home', (tester) async {
      await pumpPhone(tester);
      expect(page, findsNothing);

      await tap(tester, tab);
      expect(page, findsOneWidget);
      expect(home, findsNothing);
      expect(
        tester.widget<PhoneSpaces>(find.byType(PhoneSpaces)).tab,
        PhoneTab.kapyAi,
      );
      await tap(tester, find.byKey(const ValueKey('bar-notes')));
      expect(page, findsNothing);
      expect(home, findsOneWidget);

      await tap(tester, tab);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(page, findsNothing);
      expect(home, findsOneWidget);
    });

    testWidgets("on Android over three buttons, its last chat scrolls clear "
        'of the pill', (tester) async {
      tester.view.viewPadding = const FakeViewPadding(bottom: 48);
      tester.view.padding = const FakeViewPadding(bottom: 48);
      ai.chatList = [
        for (var i = 0; i < 20; i++)
          KapyChat(
            id: 'c$i',
            title: 'Chat $i',
            createdAt: DateTime(2026, 11, 19, 8, i),
            updatedAt: DateTime(2026, 11, 19, 8, i),
            model: KapyModel.cloud,
          ),
      ];
      await _pump(
        tester,
        size: const Size(412, 915),
        platform: TargetPlatform.android,
      );
      final back = find.byKey(const ValueKey('note-back'));
      if (back.evaluate().isNotEmpty) await tap(tester, back);
      await tap(tester, tab);

      await tester.drag(
        find.byKey(const ValueKey('kapy-ai-page-chats')),
        const Offset(0, -3000),
      );
      await tester.pumpAndSettle();
      final pill = tester.getRect(find.byKey(const ValueKey('phone-bar')));
      final last = tester.getRect(
        find.byKey(const ValueKey('kapy-ai-page-chat-c0')),
      );
      expect(pill.bottom, lessThanOrEqualTo(915 - 48));
      expect(last.bottom, lessThanOrEqualTo(pill.top));
    });

    testWidgets('its tab tapped again goes back to the chats from an empty '
        'new chat, and keeps one with words in it', (tester) async {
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
      await tap(tester, tab);
      final chats = find.byKey(const ValueKey('kapy-ai-page-chats'));
      final fresh = find.byKey(const ValueKey('kapy-ai-page-new'));
      expect(chats, findsOneWidget);

      await tap(tester, find.byKey(const ValueKey('kapy-ai-page-new-chat')));
      expect(fresh, findsOneWidget);
      await tap(tester, tab);
      expect(chats, findsOneWidget);
      expect(page, findsOneWidget);

      await tap(tester, find.byKey(const ValueKey('kapy-ai-page-new-chat')));
      await tester.enterText(
        find.byKey(const ValueKey('kapy-ai-page-field')),
        'What is due',
      );
      await tap(tester, tab);
      expect(fresh, findsOneWidget);
      expect(find.text('What is due'), findsOneWidget);
    });

    testWidgets('its New chat clears the page to a new chat, ready to type '
        'in, with no sheet; the + is the same menu as everywhere, held or '
        'tapped', (tester) async {
      notes.create(body: 'Trip budget');
      ai.chatList = [
        KapyChat(
          id: 'a',
          title: 'Find my notes about Lisbon',
          createdAt: DateTime(2026, 11, 19, 8),
          updatedAt: DateTime(2026, 11, 19, 8),
          model: KapyModel.cloud,
        ),
      ];
      ai.openChat('a');
      await pumpPhone(tester);
      final plus = find.byKey(const ValueKey('phone-new'));
      expect(find.bySemanticsLabel('New'), findsOneWidget);
      await tap(tester, tab);
      expect(
        tester
            .widget<Semantics>(
              find.descendant(of: plus, matching: find.byType(Semantics)).first,
            )
            .properties
            .label,
        'New',
      );
      expect(
        tester
            .widget<FloatingGlass>(
              find.descendant(of: plus, matching: find.byType(FloatingGlass)),
            )
            .role,
        GlassRole.accent,
      );

      ai.calls.clear();
      await tap(tester, find.byKey(const ValueKey('kapy-ai-page-new-chat')));
      expect(ai.calls, isEmpty, reason: 'nothing is made until it is asked');
      expect(find.byKey(const ValueKey('kapy-ai-sheet')), findsNothing);
      expect(find.byKey(const ValueKey('kapy-ai-page-new')), findsOneWidget);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('kapy-ai-page-field')),
      );
      expect(field.focusNode!.hasFocus, isTrue);

      await tester.enterText(
        find.byKey(const ValueKey('kapy-ai-page-field')),
        'What is due Friday?',
      );
      await tester.pump();
      await tap(tester, find.byKey(const ValueKey('kapy-ai-page-send')));
      expect(ai.calls, ['newChat', 'ask:What is due Friday?:']);
      expect(find.byKey(const ValueKey('kapy-ai-sheet')), findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      for (final hold in [false, true]) {
        if (hold) {
          await tester.longPress(plus);
          await tester.pumpAndSettle();
        } else {
          await tap(tester, plus);
        }
        for (final made in ['note', 'drawing']) {
          expect(
            find.byKey(ValueKey('phone-new-$made')),
            findsOneWidget,
            reason: '$made, hold: $hold',
          );
        }
        await tap(tester, find.byKey(const ValueKey('phone-new-close')));
      }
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
      await tap(tester, tab);
      await tap(tester, find.byKey(const ValueKey('kapy-ai-page-new-chat')));

      await tap(tester, find.byKey(const ValueKey('kapy-ai-model-button')));
      // With no account yet, the picker's way to one is its Add row.
      await tap(
        tester,
        find.byKey(const ValueKey('kapy-ai-connect-openRouter')),
      );
      final settings = tester.widget<SettingsDialog>(
        find.byType(SettingsDialog),
      );
      expect(settings.section, SettingsSection.kapyAi);
      expect(settings.reveal, kapyAccountRowId(KapyAccountKind.openRouter));
      expect(
        find.byKey(ValueKey(kapyAccountRowId(KapyAccountKind.openRouter))),
        findsOneWidget,
        reason: 'the row is in the section it opens (KAP-859)',
      );
    });

    testWidgets('S on it opens Settings', (tester) async {
      await pumpPhone(tester);
      await tap(tester, tab);

      final account = find.descendant(
        of: page,
        matching: find.byKey(const ValueKey('phone-account')),
      );
      expect(tester.getSize(account), const Size(44, 44));
      await tap(tester, account);
      expect(find.byType(SettingsDialog), findsOneWidget);
    });

    testWidgets('switched off, the tab goes, and the bar is back on Notes', (
      tester,
    ) async {
      await pumpPhone(tester);
      await tap(tester, tab);
      expect(page, findsOneWidget);

      ai.enabled = false;
      await tester.pumpAndSettle();
      expect(tab, findsNothing);
      expect(page, findsNothing);
      expect(home, findsOneWidget);

      ai.enabled = true;
      await tester.pumpAndSettle();
      expect(tab, findsOneWidget);
      expect(page, findsNothing);
    });

    testWidgets('Back from it lands on Notes with the picks made there kept, '
        'as the bar does', (tester) async {
      notes.create(body: 'Groceries\nOat milk, lemons');
      await pumpPhone(tester);
      await tester.longPress(find.text('Groceries'));
      await tester.pumpAndSettle();
      await tap(tester, find.text('Select'));
      final picked = find.text('1 selected');
      expect(picked, findsOneWidget);

      await tap(tester, tab);
      expect(page, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(page, findsNothing);
      expect(
        tester.widget<PhoneSpaces>(find.byType(PhoneSpaces)).tab,
        PhoneTab.notes,
      );
      expect(picked, findsOneWidget);
    });

    testWidgets("with Kapy AI on, Folders' and Drawings' fields still name "
        'what they search', (tester) async {
      Finder field(String words) => find.descendant(
        of: find.byKey(const ValueKey('sidebar-search-field')),
        matching: find.text(words),
      );
      await pumpPhone(tester, folders: FolderStore(store));
      expect(field('Search or ask Kapy AI'), findsOneWidget);

      await tap(tester, find.byKey(const ValueKey('home-title-folders')));
      expect(field('Search folders'), findsOneWidget);

      await tap(tester, find.byKey(const ValueKey('folders-drawings-tile')));
      expect(field('Search drawings'), findsOneWidget);
      expect(field('Search or ask Kapy AI'), findsNothing);
    });

    testWidgets("after a visit to Drawings, + on it starts a chat, and Folders "
        'is back on its tree', (tester) async {
      await pumpPhone(tester);
      await tap(tester, find.byKey(const ValueKey('home-title-folders')));
      await tap(tester, find.byKey(const ValueKey('folders-drawings-tile')));
      await tap(tester, tab);

      // Here New chat starts a chat, never a drawing.
      await tap(tester, find.byKey(const ValueKey('kapy-ai-page-new-chat')));
      expect(find.byKey(const ValueKey('kapy-ai-page-new')), findsOneWidget);
      expect(notes.notes.where((note) => note.isDrawing), isEmpty);

      // The bar's Notes comes back on the Folders heading, on its tree.
      await tap(tester, find.byKey(const ValueKey('bar-notes')));
      expect(find.byKey(const ValueKey('phone-list-title')), findsNothing);
      expect(
        find.byKey(const ValueKey('folders-drawings-tile')),
        findsOneWidget,
      );
    });

    testWidgets('a build without Kapy AI has no tab for it', (tester) async {
      kapyAiAvailable = false;
      await pumpPhone(tester);
      expect(tab, findsNothing);
      expect(find.byKey(const ValueKey('home-title-folders')), findsOneWidget);
    });

    // KAP-462: Notes, Folders and Kapy AI share one header frame, so a switch
    // between them moves nothing they share: the title's face, size and
    // line, S, the search field and the button that ends it, and the bar.
    group('switching tabs moves nothing they share (KAP-462)', () {
      Future<void> pumpTabs(
        WidgetTester tester, {
        required Size size,
        required TargetPlatform platform,
      }) async {
        // With a chat to list, Kapy AI's page has its search well; a new
        // chat is one line and the field (29QX-0).
        ai.chatList = [
          KapyChat(
            id: 'a',
            title: 'Find my notes about Lisbon',
            createdAt: DateTime(2026, 11, 19, 8),
            updatedAt: DateTime(2026, 11, 19, 8),
            model: KapyModel.cloud,
          ),
        ];
        await _pump(
          tester,
          size: size,
          platform: platform,
          folders: FolderStore(store),
        );
        final back = find.byKey(const ValueKey('note-back'));
        if (back.evaluate().isNotEmpty) await tap(tester, back);
      }

      Map<String, Object?> shared(WidgetTester tester, String tab) {
        final title = switch (tab) {
          'notes' => find.descendant(of: home, matching: find.text('Notes')),
          'folders' => find.descendant(
            of: find.byKey(const ValueKey('home-title-folders')),
            matching: find.text('Folders'),
          ),
          _ => find.byKey(const ValueKey('phone-list-title')),
        };
        final paragraph = tester.renderObject<RenderParagraph>(title);
        final style = paragraph.text.style!;
        final line = TextPainter(
          text: paragraph.text,
          textDirection: TextDirection.ltr,
          textScaler: paragraph.textScaler,
          strutStyle: paragraph.strutStyle,
        )..layout();
        Rect? rect(String key) {
          final found = find.byKey(ValueKey(key));
          return found.evaluate().isEmpty ? null : tester.getRect(found);
        }

        return {
          'title x': tester.getTopLeft(title).dx,
          // Its middle: on the narrowest phone at the largest text Notes and
          // Folders shrink together about it.
          'title': (
            tester.getCenter(title).dy,
            line.computeDistanceToActualBaseline(TextBaseline.alphabetic),
            paragraph.textScaler.scale(style.fontSize!),
            style.fontFamily,
            style.fontWeight,
          ),
          'avatar': rect('phone-account'),
          'search': tester.getRect(find.byType(SidebarSearchField)),
          'search button': rect('phone-filters') ?? rect('phone-new-folder'),
          'bar': rect('phone-bar'),
        };
      }

      for (final (phone, size, platform) in const [
        ('an iPhone', Size(390, 844), TargetPlatform.iOS),
        ('an SE', Size(320, 568), TargetPlatform.iOS),
        ('a Pixel', Size(412, 915), TargetPlatform.android),
      ]) {
        for (final scale in const [1.0, 2.0]) {
          testWidgets('on $phone at ${scale}x text', (tester) async {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            await pumpTabs(tester, size: size, platform: platform);
            final notes = shared(tester, 'notes');
            // The fade cuts at this line, under the header and the well.
            final search = notes['search']! as Rect;
            expect(
              search.bottom,
              MediaQuery.paddingOf(
                    tester.element(find.byType(PhoneSpaces)),
                  ).top +
                  PhoneTitleBar.height +
                  SidebarSearchField.phoneExtent(
                    MediaQuery.textScalerOf(
                      tester.element(find.byType(SidebarSearchField)),
                    ),
                  ),
            );
            for (final other in ['kapyAi', 'notes', 'folders']) {
              await tap(
                tester,
                find.byKey(
                  ValueKey(
                    other == 'folders' ? 'home-title-folders' : 'bar-$other',
                  ),
                ),
              );
              final now = shared(tester, other);
              for (final part in notes.keys) {
                // 2MVR-0 puts Kapy AI's sparkle before its name, and Folders
                // is the heading beside Notes.
                if ((other == 'kapyAi' &&
                        (part == 'search button' || part == 'title x')) ||
                    (other == 'folders' && part == 'title x')) {
                  continue;
                }
                expect(now[part], notes[part], reason: '$other: $part');
              }
            }
          });
        }
      }

      testWidgets('the tab left fades out over the one chosen in 150 ms, '
          'below the header and search well and under the bar', (tester) async {
        await pumpTabs(
          tester,
          size: const Size(390, 844),
          platform: TargetPlatform.iOS,
        );
        final bar = tester.getRect(find.byKey(const ValueKey('phone-bar')));
        final leaving = find.descendant(
          of: find.byType(PhoneSpaces),
          matching: find.byType(RawImage),
        );
        await tester.tap(find.byKey(const ValueKey('bar-kapyAi')));
        await tester.pump();
        expect(leaving, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 75));
        final fade = tester.widget<FadeTransition>(
          find
              .ancestor(of: leaving, matching: find.byType(FadeTransition))
              .first,
        );
        expect(fade.opacity.value, closeTo(0.5, 0.01));
        final clip = tester.widget<ClipRect>(
          find.ancestor(of: leaving, matching: find.byType(ClipRect)).first,
        );
        expect(
          clip.clipper!.getClip(const Size(390, 844)).top,
          tester.getRect(find.byType(SidebarSearchField)).bottom,
          reason: "the header's and the well's words change at once",
        );
        expect(find.byKey(const ValueKey('phone-list-title')), findsOneWidget);
        expect(tester.getRect(find.byKey(const ValueKey('phone-bar'))), bar);
        await tester.pump(const Duration(milliseconds: 80));
        expect(leaving, findsNothing);
      });

      testWidgets('with Reduce Motion the tab changes at once', (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await pumpTabs(
          tester,
          size: const Size(390, 844),
          platform: TargetPlatform.iOS,
        );
        await tester.tap(find.byKey(const ValueKey('bar-kapyAi')));
        await tester.pump();
        expect(
          find.descendant(
            of: find.byType(PhoneSpaces),
            matching: find.byType(RawImage),
          ),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('phone-list-title')), findsOneWidget);
      });
    });
  });
}
