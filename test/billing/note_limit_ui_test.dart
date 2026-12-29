import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/audio/voice_recording_controller.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/note_limit.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/billing/pro_sheet.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:kapy_notes/ui/import/import_notes.dart';
import 'package:kapy_notes/import/import_model.dart';

import '../app_test.dart' show pickDay;
import 'billing_fakes.dart';
import '../app_test.dart' show pressShortcut;
import '../audio/voice_recording_controller_test.dart' show FakeVoiceRecorder;
import '../sync/fake_server.dart';
import '../kapy_icon_finder.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'note-limit-ui-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
  @override
  void putNow(String key, Object? value) => data[key] = value;
}

class _TermsApi implements PlanTermsApi {
  @override
  Future<PlanTermsAnswer> fetch() async =>
      const PlanTermsAnswer(enforced: true, trialDays: 14, freeNoteLimit: 5);
}

void main() {
  late _MemoryStore store;
  late NotesStore notes;
  late Account account;
  late List<Note> written;

  // Every test runs on a Mac, Flutter's platform and the app's both (set in
  // pumpOverTheLimit), whatever runs it, as the limit's screens were drawn:
  // on Linux the account first asks the window's runner about the keyring,
  // which nothing answers in a widget test, so it would stay restoring and
  // the limit would never apply.
  final onMac = TargetPlatformVariant.only(TargetPlatform.macOS);

  /// A signed-out device whose own fourteen days ran out a week ago, with
  /// seven notes: the two oldest are past the limit.
  Future<void> pumpOverTheLimit(
    WidgetTester tester, {
    Size size = const Size(1100, 760),
    NoteDayStore? days,
    VoiceRecordingController? recording,
    AppTextSize? textSize,
  }) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final now = DateTime.now();
    store.data['plans.v1'] = {
      'enforced': true,
      'enforcedSince': now
          .subtract(const Duration(days: 21))
          .millisecondsSinceEpoch,
      'checkedAt': now.millisecondsSinceEpoch,
      'trialDays': 14,
      'freeNoteLimit': 5,
    };
    var tick = 0;
    notes = NotesStore(
      store,
      now: () =>
          now.subtract(const Duration(days: 1)).add(Duration(minutes: tick++)),
    );
    await notes.load();
    written = [for (var i = 0; i < 7; i++) notes.create(body: 'Note $i')];

    final syncState = SyncState(store);
    account = Account(
      auth: FakeAuth(),
      syncApi: (_) => FakeApi(FakeServer()),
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
    );
    final terms = PlanTerms(store: store, api: _TermsApi());
    account.planTerms = terms;
    account.noteLimit = NoteLimit(notes: notes, account: account, terms: terms);
    addTearDown(account.dispose);

    final prefs = LayoutPrefs(store)..load();
    if (!prefs.sidebarVisible) prefs.toggleSidebar();
    if (textSize != null) prefs.appTextSize = textSize;
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        account: account,
        days: days,
        recording: recording,
      ),
    );
    await tester.pumpAndSettle();
  }

  NoteEditor editor(WidgetTester tester) =>
      tester.widget<NoteEditor>(find.byType(NoteEditor));

  testWidgets('an import past the limit says what stays read-only', (
    tester,
  ) async {
    await pumpOverTheLimit(tester);
    account.billing = billingFor(FakeSession(), FakeBillingApi());

    unawaited(
      showImportNotes(
        tester.element(find.byType(NoteEditor)),
        notes: notes,
        account: account,
        dropped: const [
          ImportInput('test/fixtures/import/evernote/Travel.enex'),
          ImportInput('test/fixtures/import/evernote/Recipes.enex'),
        ],
      ),
    );
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(
      find.text(
        'You can edit 5 notes on Free. The other 2 you import can be read, '
        'copied and exported.',
      ),
      findsOneWidget,
    );
    expect(find.text('Upgrade to edit them all'), findsOneWidget);
  }, variant: onMac);

  testWidgets('Import’s upgrade signs in the way the Pro sheet asks to', (
    tester,
  ) async {
    await pumpOverTheLimit(tester);
    final session = FakeSession();
    account.billing = Billing(
      session: session,
      userId: () => session.userId,
      token: () => session.userId == null ? null : 'token',
      api: (_) => FakeBillingApi(),
      store: FakePurchaseStore(supported: false),
    );
    var signIns = 0;

    unawaited(
      showImportNotes(
        tester.element(find.byType(NoteEditor)),
        notes: notes,
        account: account,
        signIn: () async {
          signIns++;
          session.signIn('user-1');
        },
        dropped: const [
          ImportInput('test/fixtures/import/evernote/Travel.enex'),
        ],
      ),
    );
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.tap(find.byKey(const ValueKey('import-upgrade')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in to buy on the web'));
    await tester.pumpAndSettle();

    expect(signIns, 1);
    expect(find.byType(ProSheet), findsOneWidget);
    expect(find.text('Get Pro Lifetime'), findsOneWidget);
    // Import is still there underneath, where the person left it.
    expect(find.text('Upgrade to edit them all'), findsOneWidget);
  }, variant: onMac);

  testWidgets('a note past the limit opens read-only, and says why', (
    tester,
  ) async {
    await pumpOverTheLimit(tester);
    expect(account.state, AccountState.signedOut);
    expect(account.noteLimit!.lockedIds, {written[0].id, written[1].id});

    await tester.tap(find.byKey(ValueKey(written[0].id)));
    await tester.pumpAndSettle();

    expect(editor(tester).readOnly, isTrue);
    expect(find.text('Read-only on Free'), findsOneWidget);
    // Not the sharing role's words: nobody else owns this note.
    expect(find.text('View only'), findsNothing);
    // Marked in the list before it is ever opened.
    expect(
      find.descendant(
        of: find.byType(Sidebar),
        matching: findKapyIcon(KapyIcons.lockRounded),
      ),
      findsNWidgets(2),
    );

    await tester.tap(find.text('Read-only on Free'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('note-limit-dialog')), findsOneWidget);
    expect(find.text('This note is read-only on Free'), findsOneWidget);
    expect(find.textContaining('Pin this note'), findsOneWidget);
    // This build sells nothing, so there is nothing to press but OK.
    expect(find.byKey(const ValueKey('note-limit-get-pro')), findsNothing);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  }, variant: onMac);

  testWidgets('a note at the top of the list stays editable', (tester) async {
    await pumpOverTheLimit(tester);
    await tester.tap(find.byKey(ValueKey(written[6].id)));
    await tester.pumpAndSettle();

    expect(editor(tester).readOnly, isFalse);
    expect(find.text('Read-only on Free'), findsNothing);
  }, variant: onMac);

  testWidgets('no new note starts over the limit, and it says what to do', (
    tester,
  ) async {
    await pumpOverTheLimit(tester);
    final before = notes.allNotes.length;

    await tester.tap(find.byKey(const ValueKey('page-new')));
    await tester.pumpAndSettle();

    expect(notes.allNotes, hasLength(before));
    expect(find.text('Free keeps up to five notes'), findsOneWidget);
    expect(
      find.textContaining('delete a note you no longer need'),
      findsOneWidget,
    );
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  }, variant: onMac);

  testWidgets('in a 400 by 520 window at twice the text and Large, what the '
      'limit says scrolls under a fade, and both its buttons show', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpOverTheLimit(
      tester,
      size: const Size(400, 520),
      textSize: AppTextSize.large,
    );
    account.billing = Billing(
      session: account,
      userId: () => account.user?.id,
      token: () => account.token,
      api: (_) => FakeBillingApi(),
      store: FakePurchaseStore(supported: false),
      launchWebCheckout: (_) async => true,
    );
    await tester.tap(find.byKey(const ValueKey('page-new')));
    await tester.pumpAndSettle();

    final dialog = tester.getRect(
      find.byKey(const ValueKey('note-limit-dialog')),
    );
    final window = Offset.zero & const Size(400, 520);
    expect(window.intersect(dialog), dialog);
    final scroll = find.descendant(
      of: find.byKey(const ValueKey('note-limit-dialog')),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scroll).position;
    // More lies below than shows, and the cut fades rather than slicing a
    // line in half.
    expect(position.extentAfter, greaterThan(0));
    expect(find.byKey(const ValueKey('note-limit-fade')), findsOneWidget);
    final viewport = tester.getRect(scroll);
    for (final button in [
      find.text('OK'),
      find.byKey(const ValueKey('note-limit-get-pro')),
    ]) {
      expect(button.hitTestable(), findsOneWidget);
      final rect = tester.getRect(button);
      expect(dialog.intersect(rect), rect);
      expect(rect.top, greaterThanOrEqualTo(viewport.bottom));
    }

    // Scrolled, the rest reads to its last word.
    await tester.drag(scroll, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(position.extentAfter, 0);
    final last = tester.getRect(
      find.textContaining('get Pro Lifetime for as many as you like'),
    );
    expect(last.bottom, lessThanOrEqualTo(viewport.bottom));

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('note-limit-dialog')), findsNothing);
  }, variant: onMac);

  group('Get Pro, signed out on a computer (KAP-955)', () {
    late FakeBillingApi api;

    /// Over the limit, with billing following the account as `main` wires
    /// it, on a build that sells Pro through web checkout, at the Pro sheet
    /// the note limit opens.
    Future<void> pumpAtProSheet(WidgetTester tester) async {
      await pumpOverTheLimit(tester);
      api = FakeBillingApi();
      account.billing = Billing(
        session: account,
        userId: () => account.user?.id,
        token: () => account.token,
        api: (_) => api,
        store: FakePurchaseStore(supported: false),
        launchWebCheckout: (_) async => true,
      );
      await tester.tap(find.byKey(const ValueKey('page-new')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('note-limit-get-pro')));
      await tester.pumpAndSettle();
      expect(find.byType(ProSheet), findsOneWidget);
      await tester.tap(find.text('Sign in to buy on the web'));
      await tester.pumpAndSettle();
    }

    testWidgets('the offer opens sign-in, and signing in comes back to it', (
      tester,
    ) async {
      await pumpAtProSheet(tester);

      expect(find.byType(ProSheet), findsNothing);
      expect(find.byType(SettingsDialog), findsOneWidget);
      expect(account.state, AccountState.signedOut);

      await tester.runAsync(
        () => account.signIn(email: 'someone@example.com', password: 'x'),
      );
      await tester.pumpAndSettle();
      // Signed in but not done: the passphrase is part of signing in.
      expect(find.byType(SettingsDialog), findsOneWidget);
      expect(find.byType(ProSheet), findsNothing);

      await tester.runAsync(() => account.createPassphrase('a passphrase'));
      await tester.pumpAndSettle();

      expect(find.byType(SettingsDialog), findsNothing);
      expect(find.byType(ProSheet), findsOneWidget);
      expect(find.text('Sign in to buy on the web'), findsNothing);
      await tester.tap(find.text('Get Pro Lifetime'));
      await tester.pumpAndSettle();
      expect(api.checkoutCalls, 1);
    }, variant: onMac);

    testWidgets('closing sign-in leaves the notes as they were', (
      tester,
    ) async {
      await pumpAtProSheet(tester);
      expect(find.byType(SettingsDialog), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(SettingsDialog), findsNothing);
      expect(find.byType(ProSheet), findsNothing);
      expect(find.byType(NoteEditor), findsOneWidget);
    }, variant: onMac);

    testWidgets('what signing in shows on top is seen to the end first', (
      tester,
    ) async {
      await pumpAtProSheet(tester);
      await tester.runAsync(
        () => account.signIn(email: 'someone@example.com', password: 'x'),
      );
      await tester.pumpAndSettle();

      // As the new recovery key is: pushed over Settings as it gets ready.
      final settings = tester.element(find.byType(SettingsDialog));
      await tester.runAsync(() async {
        await account.createPassphrase('a passphrase');
        unawaited(
          showDialog<void>(
            context: settings,
            builder: (_) => const AlertDialog(content: Text('Recovery key')),
          ),
        );
      });
      await tester.pumpAndSettle();
      expect(find.text('Recovery key'), findsOneWidget);
      expect(find.byType(ProSheet), findsNothing);

      Navigator.of(tester.element(find.text('Recovery key'))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsDialog), findsNothing);
      expect(find.byType(ProSheet), findsOneWidget);
    }, variant: onMac);
  });

  testWidgets('Record a voice note with no note open says what New note '
      'says over the limit, and records nothing (KAP-941)', (tester) async {
    // No microphone either: the limit is said before the microphone is
    // looked for, so it is the limit that is said.
    final recorder = FakeVoiceRecorder(writesFile: false, microphone: false);
    final recording = VoiceRecordingController(recorder: recorder);
    addTearDown(recording.dispose);
    await pumpOverTheLimit(tester, recording: recording);
    for (var tab = 0; tab < 10; tab++) {
      if (find.byType(NoteEditor).evaluate().isEmpty) break;
      await pressShortcut(
        tester,
        ShortcutPrefs.defaultFor(ShortcutAction.closeTab)!,
      );
    }
    expect(find.byType(NoteEditor), findsNothing, reason: 'no note is open');
    final before = notes.allNotes.length;

    await pressShortcut(
      tester,
      ShortcutPrefs.defaultFor(ShortcutAction.recordVoiceNote)!,
    );

    expect(find.text('Free keeps up to five notes'), findsOneWidget);
    expect(find.text('No microphone found'), findsNothing);
    expect(notes.allNotes, hasLength(before));
    expect(recorder.startedAt, isNull, reason: 'nothing may record');
    expect(recording.isRecording, isFalse);
    expect(find.text('Starting recording…'), findsNothing);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  }, variant: onMac);

  testWidgets("a day tapped over the limit shows its own page, whose New "
      "note says why it can't and gives no note the day", (tester) async {
    final days = NoteDayStore(_MemoryStore());
    await pumpOverTheLimit(tester, size: const Size(1600, 900), days: days);
    final before = notes.allNotes.length;
    final now = DateTime.now();
    await pickDay(tester, DateTime(now.year, now.month, now.day + 1));
    final newNote = find.byKey(const ValueKey('empty-new-note'));
    expect(newNote, findsOneWidget, reason: 'the day shows its own page');
    expect(find.text('Free keeps up to five notes'), findsNothing);

    await tester.tap(newNote);
    await tester.pumpAndSettle();

    expect(notes.allNotes, hasLength(before));
    expect(days.noteIds, isEmpty, reason: 'no note was made to give it to');
    expect(find.text('Free keeps up to five notes'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  }, variant: onMac);

  testWidgets('pinning a note past the limit makes it the editable one', (
    tester,
  ) async {
    await pumpOverTheLimit(tester);
    notes.togglePinned(written[0].id);
    await tester.pumpAndSettle();

    expect(account.noteLimit!.isLocked(written[0]), isFalse);
    expect(account.noteLimit!.lockedIds, {written[1].id, written[2].id});
    // Pinned, it is a tile over the days and a row in its own day; either
    // opens it to write in.
    for (final place in [0, 1]) {
      await tester.tap(find.byKey(ValueKey(written[0].id)).at(place));
      await tester.pumpAndSettle();
      expect(editor(tester).readOnly, isFalse);
    }
  }, variant: onMac);
}
