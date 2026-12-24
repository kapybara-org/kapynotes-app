import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/images/image_picker.dart' show libraryFailedMessage;
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:kapy_notes/core/file_export.dart';
import 'package:kapy_notes/core/keyring.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/text_file_export.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_bundle.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_api.dart';
import 'package:kapy_notes/sync/spaces.dart' show Space;
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/account/password_row.dart';
import 'package:kapy_notes/ui/account/recovery_key_dialog.dart';
import 'package:kapy_notes/ui/account/sign_out_others_row.dart';
import 'package:kapy_notes/ui/account/sync_pane.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';
import '../test_fonts.dart';

/// A phone's photo library that cannot hand the chosen photo over.
class _FailingLibrary extends ImagePickerPlatform
    with MockPlatformInterfaceMixin {
  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async => throw StateError('the copy failed');
}

class MemoryStore extends LocalStore {
  MemoryStore() : super(fileName: 'sync-pane-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

({Account account, NotesStore notes, FakeServer server}) build({
  FakeAuth? auth,
  SyncApi Function(FakeServer server)? api,
}) {
  final server = FakeServer();
  final store = MemoryStore();
  final notes = NotesStore(store);
  final state = SyncState(store);
  return (
    account: Account(
      auth: auth ?? FakeAuth(),
      syncApi: (_) => api?.call(server) ?? FakeApi(server),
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
    ),
    notes: notes,
    server: server,
  );
}

/// A server whose space list waits at [gate] while it is set, as every sync
/// pass's first request does on a real network: long enough for the app to
/// draw frames.
class _SlowSync extends FakeApi {
  _SlowSync(super.server);

  Completer<void>? gate;

  @override
  Future<List<Space>> fetchSpaces() async {
    await gate?.future;
    return super.fetchSpaces();
  }
}

/// The pane, and once the account is ready, the rows Settings keeps one
/// level in under Sign-in and security.
Widget harness(Account account, {TextFileSaver? saveTextFile}) => MaterialApp(
  theme: KapyTheme.dark(),
  home: Scaffold(
    body: SingleChildScrollView(
      child: ListenableBuilder(
        listenable: account,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SyncPane(account: account, saveTextFile: saveTextFile),
            if (account.state == AccountState.ready) ...[
              KeyedSubtree(
                key: const ValueKey('password-row'),
                child: PasswordRow(account: account),
              ),
              SettingsNote(passwordNote(account.hasPassword)),
              SignOutOthersRow(account: account),
            ],
          ],
        ),
      ),
    ),
  ),
);

/// Signed in and unlocked as someone@example.com, the pane not yet shown.
Future<Account> signedIn(WidgetTester tester, FakeAuth auth) async {
  final app = build(auth: auth);
  await tester.runAsync(() async {
    await app.notes.load();
    await app.account.restore();
    await app.account.signIn(email: 'someone@example.com', password: 'x');
    app.account.firstRecoveryKeySaved(
      (await app.account.createPassphrase('a good passphrase'))!,
    );
  });
  return app.account;
}

/// A server that answers every reset the same way.
class _Answering extends FakeAuth {
  _Answering(this.answer);
  final AuthResult answer;

  @override
  Future<AuthResult> requestPasswordReset(String email) async => answer;

  @override
  Future<AuthResult> resetPassword({
    required String email,
    required String code,
    required String password,
    String? token,
  }) async => answer;
}

/// The account's password row, opened at its dialog's code step.
Future<void> openPasswordCodeStep(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const ValueKey('password')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('password')));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Send code'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTestFonts);

  testWidgets('a missing keyring is named before sign-in and before sync', (
    tester,
  ) async {
    KeyringStatus.debugReset(available: false);
    addTearDown(KeyringStatus.debugReset);
    final app = build();
    await app.notes.load();
    await app.account.restore();
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    expect(find.text(KeyringNotice.signIn), findsOneWidget);

    await tester.tap(find.text('Use a one-time code instead'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'someone@example.com');
    await tester.tap(find.byKey(const ValueKey('sign-in-continue')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.byKey(const ValueKey('sign-in-continue')));
    await tester.pumpAndSettle();

    expect(find.text('Save your passphrase'), findsOneWidget);
    expect(find.text(KeyringNotice.passphrase), findsOneWidget);
    expect(find.text(KeyringNotice.signIn), findsNothing);
    app.account.dispose();
  });

  testWidgets('a signed-out account is offered a way in', (tester) async {
    final app = build();
    await app.notes.load();
    await app.account.restore();
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('sign-in-continue')),
        matching: find.text('Sign in'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('sign-in-email')), findsOneWidget);
    expect(find.byKey(const ValueKey('sign-in-password')), findsOneWidget);
    expect(find.text('Use a one-time code instead'), findsOneWidget);
    expect(find.text('Forgot password?'), findsOneWidget);
    app.account.dispose();
  });

  testWidgets('a refused password is never offered to the password manager, '
      'even as the form goes', (tester) async {
    final auth = FakeAuth()
      ..nextResult = const AuthRejected('Wrong email or password.');
    final app = build(auth: auth);
    await app.notes.load();
    await app.account.restore();
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'someone@example.com');
    await tester.enterText(find.byType(TextField).last, 'a wrong password');
    tester.testTextInput.log.clear();
    await tester.tap(find.byKey(const ValueKey('sign-in-continue')));
    await tester.pumpAndSettle();
    expect(app.account.lastError, isNotNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    expect(
      tester.testTextInput.log.where(
        (call) =>
            call.method == 'TextInput.finishAutofillContext' &&
            call.arguments == true,
      ),
      isEmpty,
    );
    app.account.dispose();
  });

  testWidgets('email and password sign in, filled and saved by the password '
      'manager', (tester) async {
    final app = build();
    await app.notes.load();
    await app.account.restore();
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    final fields = tester
        .widgetList<TextField>(find.byType(TextField))
        .toList();
    expect(fields.first.autofillHints, [
      AutofillHints.email,
      AutofillHints.username,
    ]);
    expect(fields.last.autofillHints, [AutofillHints.password]);
    expect(find.byType(AutofillGroup), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'someone@example.com');
    await tester.enterText(find.byType(TextField).last, 'a password');
    tester.testTextInput.log.clear();
    await tester.tap(find.byKey(const ValueKey('sign-in-continue')));
    await tester.pumpAndSettle();

    expect(find.text('Save your passphrase'), findsOneWidget);
    expect(
      tester.testTextInput.log.map((call) => call.method),
      contains('TextInput.finishAutofillContext'),
    );
    app.account.dispose();
  });

  testWidgets('a code is asked for, then exchanged for a session', (
    tester,
  ) async {
    final app = build();
    await app.notes.load();
    await app.account.restore();
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Use a one-time code instead'));
    await tester.pumpAndSettle();
    expect(find.text('Email me a code'), findsOneWidget);
    expect(find.text('Sign in with your password'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'someone@example.com');
    await tester.tap(find.byKey(const ValueKey('sign-in-continue')));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Enter the 6-digit code sent to someone@example.com'),
      findsOneWidget,
    );
    expect(find.text('Send another code'), findsOneWidget);
    expect(find.text('Sign in with your password'), findsOneWidget);
    expect(find.text('Start over'), findsNothing);

    final signIn = find.byKey(const ValueKey('sign-in-continue'));

    // A wrong code is refused without losing the screen.
    await tester.enterText(find.byType(TextField), '000000');
    await tester.tap(signIn);
    await tester.pumpAndSettle();
    expect(find.textContaining('not right'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(signIn);
    await tester.pumpAndSettle();

    // Signed in, and the app has prepared the passphrase for them.
    expect(find.text('Save your passphrase'), findsOneWidget);
    app.account.dispose();
  });

  testWidgets('a forgotten password is reset with a code, not a link', (
    tester,
  ) async {
    final app = build();
    await app.notes.load();
    await app.account.restore();
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'someone@example.com');

    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(find.text('Reset your password'), findsOneWidget);
    // The one thing a reset must not be mistaken for.
    expect(
      find.textContaining('passphrase and notes will not change'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('sign-in-continue')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, '123456');
    await tester.enterText(find.byType(TextField).last, 'a new password');
    await tester.tap(find.byKey(const ValueKey('sign-in-continue')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Password changed'), findsOneWidget);
    app.account.dispose();
  });

  testWidgets('signing in with no key prepares a passphrase', (tester) async {
    final app = build();
    await app.notes.load();
    await app.account.restore();
    await app.account.signIn(email: 'a@b.co', password: 'x');
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    expect(find.text('Save your passphrase'), findsOneWidget);
    expect(find.byKey(const ValueKey('generated-passphrase')), findsOneWidget);
    app.account.dispose();
  });

  testWidgets('a profile photo the library cannot hand over says so and '
      'leaves the photo as it was (KAP-479)', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final platform = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = _FailingLibrary();
    addTearDown(() => ImagePickerPlatform.instance = platform);
    final app = build(auth: FakeAuth(name: ''));
    await app.notes.load();
    await app.account.restore();
    await app.account.signIn(email: 'a@b.co', password: 'x');
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('choose-profile-photo')));
    await tester.pumpAndSettle();

    expect(find.text(libraryFailedMessage('photo')), findsOneWidget);
    expect(find.text('Preparing profile photo…'), findsNothing);
    expect(find.text('Add photo…'), findsOneWidget);
    await tester.pump(Toast.actionLifetime);
    await tester.pumpAndSettle();
    app.account.dispose();
  });

  testWidgets('a new account must choose its name and can add a photo later', (
    tester,
  ) async {
    final app = build(auth: FakeAuth(name: ''));
    await app.notes.load();
    await app.account.restore();
    await app.account.signIn(email: 'a@b.co', password: 'x');
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    expect(find.text('What should people call you?'), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-avatar')), findsOneWidget);
    expect(find.byKey(const ValueKey('choose-profile-photo')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('profile-name')),
      List.filled(70, 'A').join(),
    );
    final field = tester.widget<TextField>(
      find.descendant(
        of: find.byKey(const ValueKey('profile-name')),
        matching: find.byType(TextField),
      ),
    );
    expect(field.controller!.text, hasLength(50));

    await tester.enterText(find.byKey(const ValueKey('profile-name')), 'Maya');
    await tester.tap(find.byKey(const ValueKey('save-profile')));
    await tester.pumpAndSettle();

    expect(app.account.user!.name, 'Maya');
    expect(find.text('Save your passphrase'), findsOneWidget);
    app.account.dispose();
  });

  testWidgets('a strong passphrase is ready to save without typing', (
    tester,
  ) async {
    final app = build();
    await app.notes.load();
    await app.account.restore();
    await app.account.signIn(email: 'a@b.co', password: 'x');
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNothing);
    final value = tester.widget<SelectableText>(
      find.byKey(const ValueKey('generated-passphrase')),
    );
    expect(value.data, isNotEmpty);
    expect(value.data!.length, greaterThan(20));
    expect(find.byKey(const ValueKey('copy-passphrase')), findsOneWidget);
    expect(find.byKey(const ValueKey('download-passphrase')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('confirm-passphrase-saved')),
      findsOneWidget,
    );
    expect(find.text('Set passphrase'), findsNothing);
    expect(find.text('Generate a strong one for me'), findsNothing);
    expect(find.textContaining('no reset link'), findsNothing);

    app.account.dispose();
  });

  testWidgets('generated passphrase desktop golden', (tester) async {
    final app = build();
    await app.notes.load();
    await app.account.restore();
    await app.account.signIn(email: 'a@b.co', password: 'x');
    tester.view.physicalSize = const Size(520, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: SingleChildScrollView(
              child: SyncPane(
                account: app.account,
                passphraseGenerator: () => 'HKX2-NSKH-RCRJ-9DMS-YF0Y-BT30-CG',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/passphrase_setup_dark.png'),
    );
    app.account.dispose();
  });

  testWidgets('generated passphrase actions fit a narrow phone', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final app = build();
    await app.notes.load();
    await app.account.restore();
    await app.account.signIn(email: 'a@b.co', password: 'x');
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              child: SyncPane(
                account: app.account,
                passphraseGenerator: () => 'HKX2-NSKH-RCRJ-9DMS-YF0Y-BT30-CG',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('confirm-passphrase-saved')).hitTestable(),
      findsOneWidget,
    );
    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/passphrase_setup_phone_dark.png'),
    );
    app.account.dispose();
  });

  testWidgets('recovery key dialog golden', (tester) async {
    tester.view.physicalSize = const Size(520, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = RecoveryKey(
      Uint8List.fromList(List.generate(32, (index) => index)),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showRecoveryKeyDialog(context, key),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(AlertDialog),
      matchesGoldenFile('goldens/recovery_key_dialog_dark.png'),
    );
  });

  testWidgets('the generated passphrase can be copied in one tap', (
    tester,
  ) async {
    final app = build();
    await app.notes.load();
    await app.account.restore();
    await app.account.signIn(email: 'a@b.co', password: 'x');
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard =
              (call.arguments as Map<Object?, Object?>)['text'] as String?;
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

    final passphrase = tester
        .widget<SelectableText>(
          find.byKey(const ValueKey('generated-passphrase')),
        )
        .data;
    await tester.tap(find.byKey(const ValueKey('copy-passphrase')));
    await tester.pumpAndSettle();

    expect(clipboard, passphrase);
    expect(find.text('Copied'), findsOneWidget);

    app.account.dispose();
  });

  testWidgets('the generated passphrase downloads as a simple text file', (
    tester,
  ) async {
    final app = build();
    await app.notes.load();
    await app.account.restore();
    await app.account.signIn(email: 'a@b.co', password: 'x');
    String? savedName;
    String? savedContents;
    await tester.pumpWidget(
      harness(
        app.account,
        saveTextFile:
            ({required String contents, required String suggestedName}) async {
              savedName = suggestedName;
              savedContents = contents;
              return FileExportOutcome.saved;
            },
      ),
    );
    await tester.pumpAndSettle();

    final passphrase = tester
        .widget<SelectableText>(
          find.byKey(const ValueKey('generated-passphrase')),
        )
        .data!;
    await tester.tap(find.byKey(const ValueKey('download-passphrase')));
    await tester.pumpAndSettle();

    expect(savedName, 'kapy-notes-passphrase.txt');
    expect(savedContents, '$passphrase\n');
    expect(find.text('Saved'), findsOneWidget);
    app.account.dispose();
  });

  testWidgets('the recovery key cannot be skipped past', (tester) async {
    final app = build();
    await app.notes.load();
    await app.account.restore();
    await app.account.signIn(email: 'a@b.co', password: 'x');
    String? savedName;
    String? savedContents;
    await tester.pumpWidget(
      harness(
        app.account,
        saveTextFile:
            ({required String contents, required String suggestedName}) async {
              savedName = suggestedName;
              savedContents = contents;
              return FileExportOutcome.saved;
            },
      ),
    );
    await tester.pumpAndSettle();

    // Argon2id runs in a real isolate, which the fake clock inside
    // testWidgets cannot advance. runAsync hands back the real one.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('confirm-passphrase-saved')));
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pumpAndSettle();

    expect(find.text('Save your recovery key'), findsOneWidget);

    final recoveryKey = tester
        .widget<SelectableText>(
          find.byKey(const ValueKey('recovery-key-value')),
        )
        .data!;
    await tester.tap(find.byKey(const ValueKey('download-recovery-key')));
    await tester.pumpAndSettle();
    expect(savedName, 'kapy-notes-recovery-key.txt');
    expect(savedContents, '$recoveryKey\n');
    expect(find.text('Saved'), findsOneWidget);

    // Tapping outside must not dismiss it.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Save your recovery key'), findsOneWidget);

    await tester.tap(find.text("I've saved my recovery key"));
    await tester.pumpAndSettle();

    expect(find.text('Save your recovery key'), findsNothing);
    // The pane hears the dialog close on the real clock it started on.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(app.account.recoveryKeyUnsaved, isFalse);
    app.account.dispose();
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets(
    'the recovery key still comes up when frames are drawn during the first sync',
    (tester) async {
      final gate = Completer<void>();
      _SlowSync? api;
      final app = build(api: (server) => api ??= _SlowSync(server));
      await tester.runAsync(() async {
        await app.notes.load();
        await app.account.restore();
        await app.account.signIn(email: 'a@b.co', password: 'x');
      });
      api!.gate = gate;
      await tester.pumpWidget(harness(app.account));
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await tester.tap(
          find.byKey(const ValueKey('confirm-passphrase-saved')),
        );
        for (var i = 0; i < 100; i++) {
          if (app.account.state == AccountState.ready) break;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      expect(app.account.state, AccountState.ready);
      // The first sync is still going, and the app draws what it has.
      await tester.pump();
      expect(find.byKey(const ValueKey('passphrase-setup')), findsNothing);
      expect(app.account.recoveryKeyUnsaved, isTrue);

      gate.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Save your recovery key'), findsOneWidget);
      await tester.tap(find.text("I've saved my recovery key"));
      await tester.pumpAndSettle();
      expect(find.text('Save your recovery key'), findsNothing);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(app.account.recoveryKeyUnsaved, isFalse);
      app.account.dispose();
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets('a locked device offers both ways back in', (tester) async {
    final first = build();
    late Account second;
    late NotesStore notes;

    await tester.runAsync(() async {
      await first.notes.load();
      await first.account.restore();
      await first.account.signIn(email: 'a@b.co', password: 'x');
      first.account.firstRecoveryKeySaved(
        (await first.account.createPassphrase('a good passphrase'))!,
      );
      first.account.dispose();

      // A second device against the same server: bundle published, key absent.
      final store = MemoryStore();
      notes = NotesStore(store);
      await notes.load();
      final syncState = SyncState(store);
      second = Account(
        auth: FakeAuth(),
        syncApi: (_) => FakeApi(first.server),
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
      await second.restore();
      await second.signIn(email: 'a@b.co', password: 'x');
    });

    await tester.pumpWidget(harness(second));
    await tester.pumpAndSettle();

    expect(find.text('Unlock your notes'), findsOneWidget);
    expect(find.text('Use my recovery key'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'wrong');
    await tester.runAsync(() async {
      await tester.tap(find.text('Unlock'));
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('does not open'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'a good passphrase');
    await tester.runAsync(() async {
      await tester.tap(find.text('Unlock'));
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pumpAndSettle();

    expect(find.text('Someone'), findsWidgets);
    expect(find.byKey(const ValueKey('sign-out')), findsOneWidget);
    second.dispose();
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('signing out other devices asks first, then does it', (
    tester,
  ) async {
    final auth = FakeAuth();
    final app = build(auth: auth);
    await tester.runAsync(() async {
      await app.notes.load();
      await app.account.restore();
      await app.account.signIn(email: 'a@b.co', password: 'x');
      app.account.firstRecoveryKeySaved(
        (await app.account.createPassphrase('a good passphrase'))!,
      );
    });
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    final button = find.byKey(const ValueKey('sign-out-others'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Sign out other devices?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(auth.revokeOthersCalls, 0);

    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('sign-out-others-confirm')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(auth.revokeOthersCalls, 1);
    expect(app.account.state, AccountState.ready);

    auth.sessionValid = false;
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('sign-out-others-confirm')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(
      find.text("This device's session has ended. Sign in again."),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    app.account.dispose();
  }, timeout: const Timeout(Duration(minutes: 2)));

  group('signing out one other device', () {
    Future<({Account account, FakeServer server})> ready(
      WidgetTester tester, {
      bool ids = true,
    }) async {
      final app = build();
      await tester.runAsync(() async {
        await app.notes.load();
        await app.account.restore();
        await app.account.signIn(email: 'a@b.co', password: 'x');
        app.account.firstRecoveryKeySaved(
          (await app.account.createPassphrase('a good passphrase'))!,
        );
      });
      final now = DateTime.now();
      app.server.deviceLists[app.account.user!.id] = [
        SyncDevice(
          id: ids ? 'mine' : null,
          name: 'Desk',
          lastSeenAt: now,
          current: true,
        ),
        SyncDevice(
          id: ids ? 'phone' : null,
          name: 'Sam’s iPhone',
          platform: 'ios',
          lastSeenAt: now.subtract(const Duration(minutes: 20)),
        ),
      ];
      await tester.pumpWidget(harness(app.account));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      return (account: app.account, server: app.server);
    }

    Future<void> confirm(WidgetTester tester) async {
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('device-sign-out-confirm')));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
    }

    testWidgets('asks, naming the device and what happens, then it is gone', (
      tester,
    ) async {
      final app = await ready(tester);
      expect(find.byKey(const ValueKey('device-sign-out-0')), findsNothing);
      final button = find.byKey(const ValueKey('device-sign-out-1'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Sign out Sam’s iPhone?'), findsOneWidget);
      expect(
        find.text(
          'It stops syncing until it’s signed in again. The notes already on '
          'it stay there.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(app.server.calls, isNot(contains('signOutDevice:phone')));
      expect(find.text('Sam’s iPhone'), findsOneWidget);

      await tester.tap(button);
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(find.text('Sam’s iPhone signed out'), findsOneWidget);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(app.server.calls, contains('signOutDevice:phone'));
      expect(find.text('Sam’s iPhone'), findsNothing);
      expect(find.text('Desk'), findsOneWidget);
      expect(app.account.state, AccountState.ready);
      app.account.dispose();
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('removing the notes is off until ticked, and then says what '
        'it means', (tester) async {
      final app = await ready(tester);
      await tester.tap(find.byKey(const ValueKey('device-sign-out-1')));
      await tester.pumpAndSettle();
      final option = find.byKey(const ValueKey('device-remove-notes'));
      expect(find.text('Also remove my notes from it'), findsOneWidget);
      expect(
        tester
            .widget<Checkbox>(
              find.descendant(of: option, matching: find.byType(Checkbox)),
            )
            .value,
        isFalse,
      );
      expect(
        find.byKey(const ValueKey('device-remove-notes-note')),
        findsNothing,
      );

      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Your notes leave it the next time it connects, and stay in your '
          'account and on your other devices. Anything on it that hasn’t '
          'synced yet is lost. If it has an older version of Kapy Notes, '
          'it’s only signed out and keeps its notes.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('It stops syncing until it’s signed in again.'),
        findsOneWidget,
        reason: 'the notes no longer stay there',
      );
      expect(find.textContaining('The notes already on it'), findsNothing);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('device-remove-notes-note')),
        findsNothing,
      );
      expect(
        find.text(
          'It stops syncing until it’s signed in again. The notes already on '
          'it stay there.',
        ),
        findsOneWidget,
      );
      await tester.tap(option);
      await tester.pumpAndSettle();

      await confirm(tester);
      expect(
        find.text(
          'Sam’s iPhone signed out. Your notes leave it when it next '
          'connects.',
        ),
        findsOneWidget,
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(app.server.calls, contains('signOutDevice:phone:removeNotes'));
      expect(app.server.calls, isNot(contains('signOutDevice:phone')));
      expect(find.text('Sam’s iPhone'), findsNothing);
      app.account.dispose();
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('ticked and then cancelled asks nothing', (tester) async {
      final app = await ready(tester);
      await tester.tap(find.byKey(const ValueKey('device-sign-out-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('device-remove-notes')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        app.server.calls.where((call) => call.startsWith('signOutDevice')),
        isEmpty,
      );

      await tester.tap(find.byKey(const ValueKey('device-sign-out-1')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('device-remove-notes-note')),
        findsNothing,
        reason: 'each confirm starts unticked',
      );
      app.account.dispose();
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('the row goes even when the list cannot be read again', (
      tester,
    ) async {
      final app = await ready(tester);
      await tester.tap(find.byKey(const ValueKey('device-sign-out-1')));
      await tester.pumpAndSettle();
      // Signing out answers; the read after it does not.
      app.server
        ..failAfter = 1
        ..failNext = const SyncTransientException('down', offline: true);
      await confirm(tester);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(app.server.calls, contains('signOutDevice:phone'));
      expect(find.text('Sam’s iPhone'), findsNothing);
      expect(find.text('Desk'), findsOneWidget);
      app.account.dispose();
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('offline, it says so and the device stays listed', (
      tester,
    ) async {
      final app = await ready(tester);
      app.server.failNext = const SyncTransientException('down', offline: true);
      await tester.tap(find.byKey(const ValueKey('device-sign-out-1')));
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(
        find.text('Couldn’t reach Kapy cloud. Try again.'),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      expect(find.text('Sam’s iPhone'), findsOneWidget);
      expect(app.server.deviceLists[app.account.user!.id], hasLength(2));
      app.account.dispose();
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('a server that cannot sign out one device offers no button '
        'and shows no error', (tester) async {
      final app = await ready(tester, ids: false);
      expect(find.text('Sam’s iPhone'), findsOneWidget);
      expect(find.text('20 min ago'), findsOneWidget);
      expect(find.text('Sign out…'), findsOneWidget);
      expect(find.byKey(const ValueKey('device-sign-out-1')), findsNothing);
      expect(find.byKey(const ValueKey('sign-out-others')), findsOneWidget);
      app.account.dispose();
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  testWidgets('a session the server ended says why on the sign-in form', (
    tester,
  ) async {
    final auth = FakeAuth();
    final app = build(auth: auth);
    await tester.runAsync(() async {
      await app.notes.load();
      await app.account.restore();
      await app.account.signIn(email: 'a@b.co', password: 'x');
      app.account.firstRecoveryKeySaved(
        (await app.account.createPassphrase('a good passphrase'))!,
      );
      auth.sessionValid = false;
      app.server.failNext = const SyncAuthException('session rejected');
      await app.account.sync!.syncNow();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    expect(find.text(Account.sessionEndedReason), findsOneWidget);
    expect(find.byKey(const ValueKey('sign-in-continue')), findsOneWidget);
    app.account.dispose();
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('notes removed from another device says so on the sign-in '
      'form', (tester) async {
    final auth = FakeAuth();
    final app = build(auth: auth);
    await tester.runAsync(() async {
      await app.notes.load();
      await app.account.restore();
      await app.account.signIn(email: 'a@b.co', password: 'x');
      app.account.firstRecoveryKeySaved(
        (await app.account.createPassphrase('a good passphrase'))!,
      );
      app.notes.create(body: 'Mine');
      auth
        ..sessionValid = false
        ..signedOutAnswer = SignedOutAnswer.removeNotes;
      app.server.failNext = const SyncAuthException('session rejected');
      await app.account.sync!.syncNow();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpWidget(harness(app.account));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'This device was signed out from another of your devices, and your '
        'notes were removed from it. Sign in to get them back.',
      ),
      findsOneWidget,
    );
    expect(app.notes.notes, isEmpty);
    expect(find.byKey(const ValueKey('sign-in-continue')), findsOneWidget);
    app.account.dispose();
  }, timeout: const Timeout(Duration(minutes: 2)));

  group('password', () {
    Finder inRow(String text) => find.descendant(
      of: find.byKey(const ValueKey('password-row')),
      matching: find.text(text),
    );

    test("each refusal reads in the app's own words", () async {
      for (final (answer, sentence) in [
        (
          const AuthRejected('Invalid OTP', status: 400, code: 'INVALID_OTP'),
          "That code doesn't match. Check the latest email from Kapy Notes.",
        ),
        (
          const AuthRejected('OTP expired', status: 400, code: 'OTP_EXPIRED'),
          'That code has expired. Send another to try again.',
        ),
        // A 403, which the sign-in screen reads as an unconfirmed address.
        (
          const AuthRejected(
            'Confirm your email address first. Check your inbox.',
            status: 403,
            code: 'TOO_MANY_ATTEMPTS',
          ),
          'Too many tries. Send another code.',
        ),
        (
          const AuthRejected(
            'Password too short',
            status: 400,
            code: 'PASSWORD_TOO_SHORT',
          ),
          'Use at least 8 characters.',
        ),
        (
          const AuthRejected('Too many requests.', status: 429),
          'Wait a moment before asking for another code.',
        ),
        (
          const AuthUnreachable('That took too long.'),
          "Couldn't reach Kapy Notes. Nothing has changed yet. Try again when "
              "you're online.",
        ),
        (
          const AuthRejected('Something else', status: 400),
          "Kapy Notes couldn't make that change. Try again.",
        ),
      ]) {
        final app = build(auth: _Answering(answer));
        await app.notes.load();
        await app.account.restore();
        await app.account.signIn(email: 'someone@example.com', password: 'x');
        for (final problem in [
          await app.account.sendPasswordCode(),
          await app.account.setPassword(code: '123456', password: 'pw'),
        ]) {
          expect(passwordProblemText(problem!), sentence, reason: '$answer');
        }
        expect(app.account.hasPassword, isNot(isTrue));
        app.account.dispose();
      }
    });

    testWidgets("a row that can't check says so, and checks again", (
      tester,
    ) async {
      final auth = FakeAuth();
      final account = await signedIn(tester, auth);
      auth.reachable = false;
      await tester.pumpWidget(harness(account));
      expect(inRow('Checking…'), findsOneWidget);
      expect(find.byKey(const ValueKey('password')), findsNothing);
      await tester.pumpAndSettle();

      expect(inRow("Couldn't check"), findsOneWidget);
      expect(inRow('Change…'), findsNothing);
      expect(find.byKey(const ValueKey('password')), findsNothing);

      auth.reachable = true;
      await tester.tap(find.byKey(const ValueKey('password-retry')));
      await tester.pumpAndSettle();
      expect(
        find.text('Not set. You sign in with an emailed code.'),
        findsOneWidget,
      );
      expect(inRow('Create…'), findsOneWidget);
      expect(find.byKey(const ValueKey('password-retry')), findsNothing);
      account.dispose();
    }, timeout: const Timeout(Duration(minutes: 2)));

    for (final (name, failure, says) in [
      (
        'the server not answering',
        const SyncTransientException('server returned 503', answered: true),
        'Can’t reach sync. Will retry',
      ),
      (
        'no network',
        const SyncTransientException(
          "Failed host lookup: 'sync.test'",
          offline: true,
        ),
        'Offline. Will retry',
      ),
    ]) {
      testWidgets('Sync now with $name says what the status line says, not '
          'what the connection said', (tester) async {
        final app = build();
        await tester.runAsync(() async {
          await app.notes.load();
          await app.account.restore();
          await app.account.signIn(email: 'someone@example.com', password: 'x');
          app.account.firstRecoveryKeySaved(
            (await app.account.createPassphrase('a good passphrase'))!,
          );
        });
        await tester.pumpWidget(harness(app.account));
        await tester.pumpAndSettle();
        app.server.failNext = failure;

        final syncNow = find.text('Sync now');
        await tester.ensureVisible(syncNow);
        await tester.pumpAndSettle();
        await tester.tap(syncNow);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pump();

        expect(find.text(says), findsWidgets);
        expect(find.textContaining(failure.message), findsNothing);
        await tester.pump(const Duration(seconds: 10));
        app.account.dispose();
      }, timeout: const Timeout(Duration(minutes: 2)));
    }

    testWidgets('an account without one is offered a password', (tester) async {
      final account = await signedIn(tester, FakeAuth());
      await tester.pumpWidget(harness(account));
      await tester.pumpAndSettle();

      expect(
        find.text('Not set. You sign in with an emailed code.'),
        findsOneWidget,
      );
      expect(inRow('Create…'), findsOneWidget);
      account.dispose();
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('an account with one can change it', (tester) async {
      final account = await signedIn(tester, FakeAuth()..passwordSet = true);
      await tester.pumpWidget(harness(account));
      await tester.pumpAndSettle();

      expect(
        find.text('For signing in without an emailed code.'),
        findsOneWidget,
      );
      expect(inRow('Change…'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('password')));
      await tester.pumpAndSettle();
      expect(find.text('Change your password'), findsOneWidget);
      expect(find.textContaining('old password stops working'), findsOneWidget);
      account.dispose();
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets("a code goes to the account's own address", (tester) async {
      final auth = FakeAuth();
      final account = await signedIn(tester, auth);
      await tester.pumpWidget(harness(account));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('password')));
      await tester.pumpAndSettle();
      expect(find.text('Create a password'), findsOneWidget);
      expect(find.textContaining('s•••@example.com'), findsOneWidget);
      expect(
        find.textContaining(
          'Your other devices will be signed out and will need your passphrase',
        ),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Send code'));
      await tester.pumpAndSettle();
      expect(auth.sentCodeTo, 'someone@example.com');
      expect(find.text('Enter the code'), findsOneWidget);
      expect(
        find.textContaining('We sent a 6-digit code to s•••@example.com'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('password-code')), findsOneWidget);
      expect(find.byKey(const ValueKey('new-password')), findsOneWidget);
      account.dispose();
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('a wrong code says so and changes nothing', (tester) async {
      final auth = FakeAuth();
      final account = await signedIn(tester, auth);
      await tester.pumpWidget(harness(account));
      await tester.pumpAndSettle();
      await openPasswordCodeStep(tester);

      await tester.enterText(
        find.byKey(const ValueKey('password-code')),
        '000000',
      );
      await tester.enterText(
        find.byKey(const ValueKey('new-password')),
        'a new password',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Create password'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          "That code doesn't match. Check the latest email from Kapy Notes.",
        ),
        findsOneWidget,
      );
      expect(find.text('Enter the code'), findsOneWidget);
      expect(auth.passwordSet, isFalse);
      expect(auth.password, 'original');
      account.dispose();
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('the right code sets it and this device stays signed in', (
      tester,
    ) async {
      final auth = FakeAuth();
      final account = await signedIn(tester, auth);
      final token = account.token;
      await tester.pumpWidget(harness(account));
      await tester.pumpAndSettle();
      await openPasswordCodeStep(tester);

      await tester.enterText(
        find.byKey(const ValueKey('password-code')),
        '123 456',
      );
      await tester.enterText(
        find.byKey(const ValueKey('new-password')),
        'a new password',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Create password'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Password created'), findsOneWidget);
      await tester.pumpAndSettle();

      expect(find.text('Enter the code'), findsNothing);
      expect(auth.password, 'a new password');
      expect(auth.resetToken, token);
      expect(auth.sessionValid, isTrue);
      expect(account.state, AccountState.ready);
      expect(account.token, token);
      expect(inRow('Change…'), findsOneWidget);
      account.dispose();
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('the code step fits a small phone with the keyboard up', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final account = await signedIn(tester, FakeAuth());
      await tester.pumpWidget(harness(account));
      await tester.pumpAndSettle();
      await openPasswordCodeStep(tester);

      tester.view.viewInsets = const FakeViewPadding(bottom: 253);
      await tester.enterText(
        find.byKey(const ValueKey('password-code')),
        '000000',
      );
      await tester.enterText(
        find.byKey(const ValueKey('new-password')),
        'a new password',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('password-continue')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('password-problem')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('password-continue')).hitTestable(),
        findsOneWidget,
      );
      account.dispose();
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
