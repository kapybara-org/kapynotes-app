import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/pages/page_document.dart' show PageKind;
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/spaces.dart';
import 'package:kapy_notes/sync/sync_api.dart' show SyncTransientException;
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:kapy_notes/ui/settings/sharing_section.dart';
import 'package:material_ui/material_ui.dart';

import '../billing/billing_fakes.dart';
import '../support/sharing_devices.dart' show Device, sharePageOf;
import 'fake_server.dart';

class MemoryStore extends LocalStore {
  MemoryStore() : super(fileName: 'sharing-section-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
  @override
  void putNow(String key, Object? value) => data[key] = value;
}

({Account account, NotesStore notes}) build(
  FakeServer server, {
  String userId = 'user-1',
}) {
  final store = MemoryStore();
  final notes = NotesStore(store);
  final state = SyncState(store);
  return (
    account: Account(
      auth: FakeAuth(
        id: userId,
        email: server.user(userId).email,
        name: server.user(userId).name,
        image: server.user(userId).image,
      ),
      syncApi: (_) => FakeApi(server, device: 'device-$userId', userId: userId),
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
  );
}

Widget harness(Widget child) => MaterialApp(
  theme: KapyTheme.dark(),
  debugShowCheckedModeBanner: false,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

/// Sharing as Settings shows it: the list, the page one level in a row
/// opens, and Back, which the toolbar holds in Settings.
class Pages extends StatefulWidget {
  const Pages({super.key, required this.builder});

  final Widget Function(
    String? page,
    ValueChanged<String> open,
    VoidCallback back,
  )
  builder;

  @override
  State<Pages> createState() => _PagesState();
}

class _PagesState extends State<Pages> {
  String? _page;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextButton(
        key: const ValueKey('pages-back'),
        onPressed: () => setState(() => _page = null),
        child: const Text('‹'),
      ),
      widget.builder(
        _page,
        (page) => setState(() => _page = page),
        () => setState(() => _page = null),
      ),
    ],
  );
}

/// Sharing for [account], one level in where a row goes.
Widget section(Account account, NotesStore notes) => Pages(
  builder: (page, open, back) => SharingSection(
    account: account,
    notes: notes,
    page: page,
    onOpen: open,
    onBack: back,
  ),
);

/// The fake people every sharing test and render uses: Sam reads, Priya
/// shares.
void namePeople(FakeServer server) {
  server.user('user-1')
    ..name = 'Sam Rivera'
    ..email = 'sam.rivera@example.com';
  server.user('user-2')
    ..name = 'Priya Nair'
    ..email = 'priya.nair@example.com';
}

void main() {
  late FakeServer server;
  late Device sam;
  late Device priya;

  setUp(() {
    server = FakeServer();
    namePeople(server);
    sam = Device(server, userId: 'user-1', device: 'sam');
    priya = Device(server, userId: 'user-2', device: 'priya');
  });

  tearDown(() {
    sam.dispose();
    priya.dispose();
  });

  Future<void> pump(
    WidgetTester tester,
    Device device, {
    ValueChanged<String>? onOpenNote,
    ValueChanged<String>? onShareNote,
    SharingStart? start,
    Billing? billing,
    NotesStore? notes,
  }) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      harness(
        Pages(
          builder: (page, open, back) => SharingSectionBody(
            sharing: device.sharing,
            notes: notes ?? device.notes,
            pages: device.pages,
            billing: billing,
            page: page,
            start: start,
            onOpen: open,
            onBack: back,
            onOpenNote: onOpenNote,
            onShareNote: onShareNote,
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  }

  /// Taps something that talks to the server, and lets it answer.
  Future<void> act(WidgetTester tester, Finder target) async {
    await tester.runAsync(() async {
      await tester.tap(target);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  /// Lets the sync an action asked for go by, so no timer outlives the test.
  Future<void> quiet(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 6));
    sam.dispose();
  }

  /// Says yes to the question asked: Settings' sheet by its button's [key],
  /// or the sharing sheet's own.
  Future<void> confirm(WidgetTester tester, [String key = 'sharing-ask-ok']) =>
      act(tester, find.byKey(ValueKey(key)));

  Finder byKey(String key) => find.byKey(ValueKey(key));

  ValueKey<String> person(Device device) => ValueKey('person-${device.email}');

  /// Priya shares [body] with Sam, and Sam is in, holding the key.
  Future<Note> shareWithSam(WidgetTester tester, String body) async {
    late Note note;
    await tester.runAsync(() async {
      note = priya.notes.create(body: body);
      await priya.sync.syncNow();
      await priya.sharing.shareNoteWith(note.id, email: sam.email);
      await sam.sharing.acceptInvite(server.outbox.last.token);
      await priya.sync.syncNow();
      await sam.sync.syncNow();
    });
    return note;
  }

  testWidgets('a signed-out account is told what sharing needs', (
    tester,
  ) async {
    final app = build(server);
    await app.notes.load();
    await app.account.restore();
    await tester.pumpWidget(harness(section(app.account, app.notes)));
    await tester.pumpAndSettle();

    expect(
      find.text('Sign in, and unlock your notes, to share them with people.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('join-row')), findsNothing);
    expect(find.byKey(const ValueKey('share-with-someone')), findsNothing);
    app.account.dispose();
  });

  testWidgets(
    'an invitation is accepted from the section, and a pasted link that is '
    'not for this account says so',
    (tester) async {
      final owner = build(server, userId: 'user-2');
      late String token;
      await tester.runAsync(() async {
        await owner.notes.load();
        await owner.account.restore();
        await owner.account.signIn(email: 'a@b.co', password: 'x');
        await owner.account.createPassphrase('a good passphrase');
        final note = owner.notes.create(body: 'For Sam');
        await owner.account.sync!.syncNow();
        await owner.account.sharing!.shareNoteWith(
          note.id,
          email: server.user('user-1').email,
          role: SpaceRole.viewer,
        );
        token = server.outbox.single.token;
      });

      final reader = build(server, userId: 'user-1');
      await tester.runAsync(() async {
        await reader.notes.load();
        await reader.account.restore();
        await reader.account.signIn(email: 'b@b.co', password: 'x');
        await reader.account.createPassphrase('another good passphrase');
      });
      await tester.pumpWidget(harness(section(reader.account, reader.notes)));
      await tester.pumpAndSettle();

      // The honest sentence about what private means here, in plain words,
      // and the invitation: who it is from by name, with the address that
      // was verified, and never the space's placeholder, which names Sam.
      expect(find.textContaining('can read it, not even Kapy'), findsOneWidget);
      expect(find.textContaining('compare safety codes'), findsNothing);
      expect(find.text('Waiting for you'), findsOneWidget);
      expect(find.text('Shared notes'), findsOneWidget);
      expect(find.textContaining('With sam.rivera'), findsNothing);
      expect(
        find.text('from Priya Nair · priya.nair@example.com · Can view'),
        findsOneWidget,
      );
      expect(find.text('No one yet'), findsOneWidget);

      // The owner's device is open beside him: her socket hears the
      // acceptance, she grants the key at once, and his socket brings the
      // note. Nobody presses anything else.
      await tester.runAsync(() async {
        await tester.tap(find.byKey(ValueKey('accept-$token')));
        await settle(server);
        await until(
          () => reader.notes.notes.isNotEmpty,
          reason: 'the note never arrived',
        );
      });
      await tester.pumpAndSettle();

      expect(find.text('Waiting for you'), findsNothing);
      expect(find.text('Priya Nair'), findsOneWidget);
      expect(find.text('1 note'), findsOneWidget);
      expect(reader.notes.notes.single.body, 'For Sam');

      // A pasted link that is not for this account says so, once, inline.
      await tester.tap(find.byKey(const ValueKey('join-row')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('join-code')),
        'https://kapynotes.com/join/not-a-real-token',
      );
      await act(tester, find.byKey(const ValueKey('join-submit')));
      expect(find.textContaining('not for this account'), findsOneWidget);

      owner.account.dispose();
      reader.account.dispose();
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets('an invitation is declined, and goes', (tester) async {
    await tester.runAsync(() async {
      await sam.boot();
      await priya.boot();
      final note = priya.notes.create(body: 'Flat 4B bills');
      await priya.sync.syncNow();
      await priya.sharing.shareNoteWith(note.id, email: sam.email);
      await sam.sharing.refresh();
    });
    await pump(tester, sam);

    final token = server.outbox.single.token;
    expect(find.byKey(ValueKey('invite-$token')), findsOneWidget);
    await act(tester, find.byKey(ValueKey('decline-$token')));

    expect(sam.sharing.invites, isEmpty);
    expect(find.text('Waiting for you'), findsNothing);
    expect(sam.notes.notes, isEmpty);
  });

  testWidgets("an invitation wears the dot Sharing's count points to, which "
      'Free, with no count, leaves off', (tester) async {
    await tester.runAsync(() async {
      await sam.boot();
      await priya.boot();
      final note = priya.notes.create(body: 'Flat 4B bills');
      await priya.sync.syncNow();
      await priya.sharing.shareNoteWith(note.id, email: sam.email);
      await sam.sharing.refresh();
    });
    final dot = find.descendant(
      of: find.byKey(ValueKey('invite-${server.outbox.single.token}')),
      matching: find.byKey(const ValueKey('settings-attention-dot')),
    );
    await pump(tester, sam);
    expect(dot, findsOneWidget);

    final session = FakeSession();
    late Billing free;
    await tester.runAsync(() async {
      free = billingFor(session, FakeBillingApi());
      session.signIn('sam');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    });
    addTearDown(free.dispose);
    expect(free.entitlements?.isPro, isFalse);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, sam, billing: free);
    expect(dot, findsNothing);
  });

  testWidgets("during Pro's trial an invitation wears the dot, as on Pro", (
    tester,
  ) async {
    await tester.runAsync(() async {
      await sam.boot();
      await priya.boot();
      final note = priya.notes.create(body: 'Flat 4B bills');
      await priya.sync.syncNow();
      await priya.sharing.shareNoteWith(note.id, email: sam.email);
      await sam.sharing.refresh();
    });
    final session = FakeSession();
    final api = FakeBillingApi()
      ..answer = () => entitlementsFor(
        trialEndsAt: DateTime.now().add(const Duration(days: 9)),
      );
    late Billing trial;
    await tester.runAsync(() async {
      trial = billingFor(session, api);
      session.signIn('sam');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    });
    addTearDown(trial.dispose);
    expect(trial.entitlements?.isPro, isFalse);
    expect(trial.trialRunning, isTrue);

    await pump(tester, sam, billing: trial);
    expect(
      find.descendant(
        of: find.byKey(ValueKey('invite-${server.outbox.single.token}')),
        matching: find.byKey(const ValueKey('settings-attention-dot')),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a person row counts both ways, and opens their page', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await sam.boot();
      await priya.boot();
    });
    await shareWithSam(tester, 'Goa trip budget');
    await tester.runAsync(() async {
      final mine = sam.notes.create(body: 'Groceries this week');
      final also = sam.notes.create(body: "Dad's 60th: plan");
      await sam.sync.syncNow();
      await sam.sharing.shareNoteWith(mine.id, email: priya.email);
      await sam.sharing.shareNoteWith(
        also.id,
        email: priya.email,
        role: SpaceRole.viewer,
      );
    });
    await pump(tester, sam);

    final row = find.byKey(person(priya));
    expect(row, findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.text('3 notes')),
      findsOneWidget,
    );

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('Notes you share with Priya'), findsOneWidget);
    expect(find.text('Notes Priya shares with you'), findsOneWidget);
    expect(find.text('Groceries this week'), findsOneWidget);
    expect(find.text('Goa trip budget'), findsOneWidget);
    expect(find.text('Invited'), findsNWidgets(2));
    expect(find.text('Can view'), findsOneWidget);
    expect(find.text('Report Priya…'), findsOneWidget);
    expect(find.text('Block Priya…'), findsOneWidget);
    expect(find.text('Stop sharing with Priya…'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pages-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(person(priya)), findsOneWidget);
    expect(find.text('Notes you share with Priya'), findsNothing);
  });

  testWidgets('it opens on a person, or on Share with someone, when asked', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await sam.boot();
      await priya.boot();
    });
    await shareWithSam(tester, 'Goa trip budget');

    await pump(tester, sam, start: SharingStart.person(priya.email));
    expect(find.text('Notes Priya shares with you'), findsOneWidget);
    expect(find.byKey(person(priya)), findsNothing);

    // A new mount, as Settings opening again is.
    await tester.pumpWidget(const SizedBox());
    await pump(tester, sam, start: const SharingStart.picking());
    expect(find.byKey(const ValueKey('share-picker')), findsOneWidget);
  });

  testWidgets('on the person page, access changes and one note stops', (
    tester,
  ) async {
    late Note mine;
    late Note other;
    await tester.runAsync(() async {
      await sam.boot();
      await priya.boot();
      mine = sam.notes.create(body: 'Rent split, November');
      other = sam.notes.create(body: 'Standup notes');
      await sam.sync.syncNow();
      await sam.sharing.shareNoteWith(mine.id, email: priya.email);
      await sam.sharing.shareNoteWith(
        other.id,
        email: priya.email,
        role: SpaceRole.viewer,
      );
      for (final invite in [...server.outbox]) {
        await priya.sharing.acceptInvite(invite.token);
      }
      await sam.sync.syncNow();
      await sam.sharing.refresh();
    });
    await pump(tester, sam);
    await tester.tap(find.byKey(person(priya)));
    await tester.pumpAndSettle();

    // Can edit becomes Can view. One note in its space, so nothing is asked.
    await tester.tap(find.byKey(ValueKey('access-${mine.id}')));
    await tester.pumpAndSettle();
    await act(tester, find.text('Can view').last);
    final space = sam.sharing.spaceOf(sam.notes.byId(mine.id)!)!;
    expect(space.othersThan(sam.userId).single.role, SpaceRole.viewer);

    // Stop sharing this note asks first, and takes only that one away.
    await tester.tap(find.byKey(ValueKey('access-${other.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop sharing this note'));
    await tester.pumpAndSettle();
    expect(
      find.text('Stop sharing “Standup notes” with Priya?'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Priya stops seeing this note. It stays in your notes, with '
        'everything Priya wrote.',
      ),
      findsOneWidget,
    );
    await confirm(tester, 'stop-sharing-confirm');

    expect(sam.notes.byId(other.id)!.isShared, isFalse);
    expect(sam.notes.byId(mine.id)!.isShared, isTrue);
    expect(find.byKey(ValueKey('mine-${other.id}')), findsNothing);
    expect(find.byKey(ValueKey('mine-${mine.id}')), findsOneWidget);
    await quiet(tester);
  });

  for (final together in [true, false]) {
    testWidgets('Undo after one note stops says what is true: back in when '
        'another note keeps them in the share, invited again when not '
        '(together=$together)', (tester) async {
      late Note note;
      await tester.runAsync(() async {
        await sam.boot();
        await priya.boot();
        note = sam.notes.create(body: 'Car service checklist');
        await sam.sync.syncNow();
        await sam.sharing.shareNoteWith(note.id, email: priya.email);
        if (together) {
          final other = sam.notes.create(body: 'Standup notes');
          await sam.sync.syncNow();
          await sam.sharing.shareNoteWith(other.id, email: priya.email);
        }
        for (final invite in [...server.outbox]) {
          await priya.sharing.acceptInvite(invite.token);
        }
        await sam.sync.syncNow();
        await sam.sharing.refresh();
      });
      expect(
        sam.sharing.notesIn(sam.notes.byId(note.id)!.spaceId!),
        hasLength(together ? 2 : 1),
      );
      await pump(tester, sam);
      await tester.tap(find.byKey(person(priya)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('access-${note.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop sharing this note'));
      await tester.pumpAndSettle();
      await confirm(tester, 'stop-sharing-confirm');
      expect(sam.notes.byId(note.id)!.isShared, isFalse);

      await act(tester, find.text('Undo'));
      final back = find.text('Priya can see “Car service checklist” again');
      final invited = find.text('Invitation sent to ${priya.email}');
      expect(back, together ? findsOneWidget : findsNothing);
      expect(invited, together ? findsNothing : findsOneWidget);
      expect(
        sam.sharing.memberOn(note.id, priya.email),
        together ? isNotNull : isNull,
      );
      await quiet(tester);
    });
  }

  testWidgets('Block on a person asks by the whole name, and the menus keep '
      'the warning colour for the rows at the foot', (tester) async {
    late Note mine;
    await tester.runAsync(() async {
      await sam.boot();
      await priya.boot();
    });
    await shareWithSam(tester, 'From Priya');
    await tester.runAsync(() async {
      mine = sam.notes.create(body: 'Car service checklist');
      await sam.sync.syncNow();
      await sam.sharing.shareNoteWith(mine.id, email: priya.email);
      await priya.sharing.acceptInvite(server.outbox.last.token);
      await sam.sync.syncNow();
      await sam.sharing.refresh();
    });
    await pump(tester, sam);
    await tester.tap(find.byKey(person(priya)));
    await tester.pumpAndSettle();
    final warning = tester
        .element(find.byKey(const ValueKey('stop-sharing-with')))
        .palette
        .dangerText;
    Future<void> menuSays(Finder button, String item) async {
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.text(item)).style?.color, isNot(warning));
    }

    await menuSays(
      find.byKey(ValueKey('access-${mine.id}')),
      'Stop sharing this note',
    );
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    final theirs = sam.sharing.notesSharedFrom(priya.email).single;
    await menuSays(
      find.byKey(ValueKey('received-${theirs.id}')),
      'Leave this note',
    );
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();

    // Block and Stop sharing are last on the page, in red, each behind a
    // sheet; Report is not red.
    expect(
      tester.widget<SettingsRow>(byKey('block-person')).destructive,
      isTrue,
    );
    expect(
      tester.widget<SettingsRow>(byKey('stop-sharing-with')).destructive,
      isTrue,
    );
    expect(
      tester.widget<SettingsRow>(byKey('report-person')).destructive,
      isFalse,
    );
    await tester.tap(byKey('block-person'));
    await tester.pumpAndSettle();
    expect(find.text('Block Priya Nair?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(sam.sharing.hasBlocked(priya.email), isFalse);

    await tester.tap(byKey('block-person'));
    await tester.pumpAndSettle();
    await confirm(tester, 'block-confirm');
    expect(sam.sharing.hasBlocked(priya.email), isTrue);
    // Their page goes with them.
    expect(byKey('block-person'), findsNothing);
    await quiet(tester);
  });

  testWidgets('stopping sharing with a person keeps the notes, with Undo', (
    tester,
  ) async {
    late Note note;
    await tester.runAsync(() async {
      await sam.boot();
      await priya.boot();
      note = sam.notes.create(body: 'Car service checklist');
      await sam.sync.syncNow();
      await sam.sharing.shareNoteWith(note.id, email: priya.email);
      await priya.sharing.acceptInvite(server.outbox.single.token);
      await sam.sync.syncNow();
      await sam.sharing.refresh();
    });
    await pump(tester, sam);
    await tester.tap(find.byKey(person(priya)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('stop-sharing-with')));
    await tester.pumpAndSettle();
    expect(find.text('Stop sharing with Priya?'), findsOneWidget);
    expect(
      find.text(
        'Priya loses access to the 1 note you share. They stay in your '
        "notes, with every change. Notes Priya shares with you aren't "
        'affected.',
      ),
      findsOneWidget,
    );
    await confirm(tester, 'stop-sharing-confirm');

    expect(sam.notes.byId(note.id)!.isShared, isFalse);
    expect(sam.notes.byId(note.id)!.body, 'Car service checklist');
    expect(sam.sharing.people, isEmpty);
    // Nobody is left to show, so the page is everyone again.
    expect(find.text('No one yet'), findsOneWidget);
    expect(find.text('Stopped sharing with Priya'), findsOneWidget);

    // Undo shares the same note with her again, at the same access.
    await act(tester, find.text('Undo'));
    expect(sam.notes.byId(note.id)!.isShared, isTrue);
    expect(sam.sharing.notesSharedWith(priya.email).single.id, note.id);
  });

  testWidgets('Undo after Settings has closed still shares the notes again, '
      'and says so', (tester) async {
    late Note note;
    await tester.runAsync(() async {
      await sam.boot();
      await priya.boot();
      note = sam.notes.create(body: 'Car service checklist');
      await sam.sync.syncNow();
      await sam.sharing.shareNoteWith(note.id, email: priya.email);
      await priya.sharing.acceptInvite(server.outbox.single.token);
      await sam.sync.syncNow();
      await sam.sharing.refresh();
    });
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final shown = ValueNotifier(true);
    await tester.pumpWidget(
      harness(
        ValueListenableBuilder<bool>(
          valueListenable: shown,
          builder: (context, shown, _) => shown
              ? Pages(
                  builder: (page, open, back) => SharingSectionBody(
                    sharing: sam.sharing,
                    notes: sam.notes,
                    page: page,
                    onOpen: open,
                    onBack: back,
                  ),
                )
              : const SizedBox(),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(person(priya)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('stop-sharing-with')));
    await tester.pumpAndSettle();
    await confirm(tester, 'stop-sharing-confirm');
    expect(sam.notes.byId(note.id)!.isShared, isFalse);

    shown.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(SharingSectionBody), findsNothing);

    await act(tester, find.text('Undo'));
    expect(tester.takeException(), isNull);
    expect(sam.notes.byId(note.id)!.isShared, isTrue);
    expect(find.text('Invitation sent to Priya'), findsOneWidget);
    expect(find.textContaining('Shared again'), findsNothing);
    expect(sam.sharing.memberOn(note.id, priya.email), isNull);
    await quiet(tester);
  });

  testWidgets('an error under a group is announced', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.runAsync(() async {
      await sam.boot();
      final note = sam.notes.create(body: 'Notes from the call');
      await sam.sync.syncNow();
      await sam.sharing.shareNoteWith(note.id, email: 'tomas.lind@example.org');
    });
    await pump(tester, sam);
    await tester.tap(byKey('sharing-sent'));
    await tester.pumpAndSettle();
    server.failNext = const SyncTransientException('offline');
    await tester.tap(
      find.byKey(ValueKey('cancel-${server.outbox.single.token}')),
    );
    await tester.pumpAndSettle();
    await confirm(tester, 'cancel-invitation-confirm');
    expect(
      tester.getSemantics(find.byKey(const ValueKey('sharing-error'))),
      isSemantics(isLiveRegion: true),
    );
    semantics.dispose();
    await quiet(tester);
  });

  testWidgets('a note shared with you opens, is copied, and is left with a '
      'copy by default', (tester) async {
    String? opened;
    await tester.runAsync(() async {
      await sam.boot();
      await priya.boot();
    });
    final note = await shareWithSam(tester, 'Q4 reading list');
    await pump(tester, sam, onOpenNote: (id) => opened = id);
    await tester.tap(find.byKey(person(priya)));
    await tester.pumpAndSettle();

    final more = find.byKey(ValueKey('received-${note.id}'));
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(opened, note.id);

    await tester.tap(more);
    await tester.pumpAndSettle();
    await act(tester, find.text('Make a private copy'));
    expect(sam.notes.notes.where((n) => !n.isShared), hasLength(1));

    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave this note'));
    await tester.pumpAndSettle();
    final keep = tester.widget<Checkbox>(
      find.descendant(
        of: find.byKey(const ValueKey('sharing-ask-option')),
        matching: find.byType(Checkbox),
      ),
    );
    expect(keep.value, isTrue);
    await confirm(tester);

    // Out of the space, holding the copy that leaving kept beside the one
    // made before; Priya keeps hers.
    expect(sam.sharing.notesSharedFrom(priya.email), isEmpty);
    expect(find.byKey(person(priya)), findsNothing);
    final copies = sam.notes.notes.where((n) => !n.isShared).toList();
    expect(copies, hasLength(2));
    expect(copies.every((n) => n.body == 'Q4 reading list'), isTrue);
    expect(priya.notes.byId(note.id)!.isShared, isTrue);
    await quiet(tester);
  });

  testWidgets('a sent invitation shows its expiry, and is cancelled', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await sam.boot();
      final note = sam.notes.create(body: 'Notes from the call');
      await sam.sync.syncNow();
      await sam.sharing.shareNoteWith(note.id, email: 'tomas.lind@example.org');
    });
    await pump(tester, sam);

    final token = server.outbox.single.token;
    expect(
      find.descendant(of: byKey('sharing-sent'), matching: find.text('1')),
      findsOneWidget,
    );
    await tester.tap(byKey('sharing-sent'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        RegExp(r'^Notes from the call · expires (in \d+ days|tomorrow|today)$'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(ValueKey('copy-$token')), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('cancel-$token')));
    await tester.pumpAndSettle();
    expect(
      find.text('Cancel the invitation to tomas.lind@example.org?'),
      findsOneWidget,
    );
    await confirm(tester, 'cancel-invitation-confirm');

    expect(find.text('None waiting'), findsOneWidget);
    expect(sam.sharing.teams.expand((space) => space.invites), isEmpty);
  });

  testWidgets('a blocked person is unblocked from the list', (tester) async {
    const wen = 'wen.li@example.com';
    await tester.runAsync(() async {
      await sam.boot();
      await sam.sharing.blockPerson(wen);
    });
    await pump(tester, sam);

    expect(find.byKey(const ValueKey('unblock-$wen')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('blocked-people')));
    await tester.pumpAndSettle();
    expect(find.text(wen), findsOneWidget);
    await act(tester, find.byKey(const ValueKey('unblock-$wen')));

    expect(sam.sharing.hasBlocked(wen), isFalse);
    expect(find.text('No one'), findsOneWidget);
  });

  testWidgets('the picker never lists a Hidden note, and says so', (
    tester,
  ) async {
    late Note open;
    late Note hidden;
    await tester.runAsync(() async {
      await sam.boot();
      await priya.boot();
    });
    final theirs = await shareWithSam(tester, 'Marathon training log');
    await tester.runAsync(() async {
      open = sam.notes.create(body: 'Ideas for the blog');
      hidden = sam.notes.create(body: 'Bank details');
      sam.notes.hide(hidden.id);
      await sam.sync.syncNow();
    });
    await pump(tester, sam);

    await tester.tap(find.byKey(const ValueKey('share-with-someone')));
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('pick-${open.id}')), findsOneWidget);
    expect(find.byKey(ValueKey('pick-${hidden.id}')), findsNothing);
    expect(find.text('Bank details'), findsNothing);
    // Someone else's note is not this account's to pass on.
    expect(find.byKey(ValueKey('pick-${theirs.id}')), findsNothing);
    expect(
      find.text("Hidden notes can't be shared, so they aren't listed."),
      findsOneWidget,
    );

    // An address is asked for before anything is sent.
    final sent = server.outbox.length;
    await tester.tap(find.byKey(ValueKey('pick-${open.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('picker-share')));
    await tester.pumpAndSettle();
    expect(find.text('Add their email first'), findsOneWidget);
    expect(server.outbox, hasLength(sent));

    await tester.enterText(
      find.byKey(const ValueKey('picker-email')),
      'aoife.byrne@example.com',
    );
    await act(tester, find.byKey(const ValueKey('picker-share')));

    expect(find.byKey(const ValueKey('share-picker')), findsNothing);
    expect(
      find.text('Shared 1 note with aoife.byrne@example.com'),
      findsOneWidget,
    );
    expect(server.outbox.last.to, 'aoife.byrne@example.com');
    expect(sam.notes.byId(open.id)!.isShared, isTrue);
    expect(sam.notes.byId(hidden.id)!.isShared, isFalse);
  });

  testWidgets('offline disables actions and keeps the list, and an error is '
      'said once, inline', (tester) async {
    await tester.runAsync(() async {
      await sam.boot();
      final note = sam.notes.create(body: 'Notes from the call');
      await sam.sync.syncNow();
      await sam.sharing.shareNoteWith(note.id, email: 'tomas.lind@example.org');
    });
    await pump(tester, sam);
    final token = server.outbox.single.token;
    await tester.tap(byKey('sharing-sent'));
    await tester.pumpAndSettle();

    // The server goes away while the section is open: the action fails, and
    // says so once, under its group, with no toast besides.
    server.failNext = const SyncTransientException('offline');
    await tester.tap(find.byKey(ValueKey('cancel-$token')));
    await tester.pumpAndSettle();
    await confirm(tester, 'cancel-invitation-confirm');
    expect(find.byKey(const ValueKey('sharing-error')), findsOneWidget);
    expect(
      find.text('Couldn’t reach Kapy cloud. Try again in a moment.'),
      findsOneWidget,
    );
    expect(find.text('Sharing failed'), findsNothing);
    expect(find.text('tomas.lind@example.org'), findsOneWidget);

    // Once sync has found it offline, everything that asks the server waits,
    // and what was on screen stays.
    await tester.runAsync(() async {
      server.failNext = const SyncTransientException('offline');
      await sam.sync.syncNow();
    });
    await tester.pumpAndSettle();
    expect(sam.sharing.isOffline, isTrue);
    expect(find.byKey(const ValueKey('sharing-offline')), findsOneWidget);
    expect(find.text('tomas.lind@example.org'), findsOneWidget);
    expect(
      tester.widget<SettingsRowButton>(byKey('cancel-$token')).onPressed,
      isNull,
    );
    await tester.tap(byKey('pages-back'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SettingsLabelAction>(byKey('share-with-someone')).onPressed,
      isNull,
    );
  });

  testWidgets('the pane is Settings cards: Decline quiet, Accept in the '
      'accent, and Share with someone… at the People heading', (tester) async {
    await tester.runAsync(() async {
      await sam.boot();
      await priya.boot();
      final note = priya.notes.create(body: 'Goa trip budget');
      await priya.sync.syncNow();
      await priya.sharing.shareNoteWith(note.id, email: sam.email);
      await sam.sharing.refresh();
    });
    await pump(tester, sam);
    final token = server.outbox.single.token;

    expect(find.byType(SettingsGroup), findsWidgets);
    expect(
      tester.widget<SettingsRowButton>(byKey('decline-$token')).prominent,
      isFalse,
    );
    expect(
      tester.widget<SettingsRowButton>(byKey('accept-$token')).prominent,
      isTrue,
    );
    expect(byKey('invite-menu-$token'), findsOneWidget);
    expect(
      find.descendant(
        of: byKey('sharing-people'),
        matching: byKey('share-with-someone'),
      ),
      findsOneWidget,
    );
    expect(find.text('Share with someone…'), findsOneWidget);
  });

  testWidgets('a person page is titled by name, and says their address and '
      'since when', (tester) async {
    await tester.runAsync(() async {
      await sam.boot();
      await priya.boot();
    });
    await shareWithSam(tester, 'Goa trip budget');
    await tester.runAsync(() async {
      final mine = sam.notes.create(body: 'Groceries this week');
      await sam.sync.syncNow();
      await sam.sharing.shareNoteWith(mine.id, email: priya.email);
      await priya.sharing.acceptInvite(server.outbox.last.token);
      await sam.sharing.refresh();
    });
    await pump(tester, sam, start: SharingStart.person(priya.email));

    expect(
      SharingPages.title(sam.sharing, SharingPages.person(priya.email)),
      'Priya Nair',
    );
    final header = find.descendant(
      of: byKey('person-header'),
      matching: find.textContaining('priya.nair@example.com · sharing since '),
    );
    expect(header, findsOneWidget);
    expect(find.textContaining('Today'), findsNothing);
    expect(find.textContaining('Edited'), findsNothing);
  });

  testWidgets('the picker lists the newest note first, with its time and no '
      '"Today", and ticks in circles', (tester) async {
    await tester.runAsync(() async {
      await sam.boot();
      sam.notes.create(body: 'Older note');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      sam.notes.create(body: 'Newer note');
    });
    await pump(tester, sam, start: const SharingStart.picking());

    expect(
      tester.getTopLeft(find.text('Newer note')).dy,
      lessThan(tester.getTopLeft(find.text('Older note')).dy),
    );
    expect(find.textContaining('Private · edited '), findsNWidgets(2));
    expect(find.textContaining('Today'), findsNothing);

    final row = find.byKey(ValueKey('pick-${sam.notes.notes.first.id}'));
    final tick = find.descendant(
      of: row,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration! as BoxDecoration).shape == BoxShape.circle,
      ),
    );
    expect(tick, findsOneWidget);
    expect(tester.getSize(tick), const Size(16, 16));
  });

  testWidgets('the picker draws its fields as filled wells with an icon, and '
      'has a close button', (tester) async {
    await tester.runAsync(() => sam.boot());
    await pump(tester, sam, start: const SharingStart.picking());

    for (final key in ['picker-email', 'picker-find']) {
      final field = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(TextField),
        ),
      );
      final decoration = field.decoration!;
      expect(decoration.filled, isTrue, reason: key);
      expect(decoration.prefixIcon, isNotNull, reason: key);
      final border = (decoration.border! as WidgetStateInputBorder)
          .resolve({})
          .borderSide;
      expect(border, BorderSide.none, reason: key);
    }
    final glyph = tester.widget<KapyIcon>(
      find.descendant(
        of: find.byKey(const ValueKey('picker-close')),
        matching: find.byType(KapyIcon),
      ),
    );
    expect(glyph.size, 16);
    await tester.tap(find.byKey(const ValueKey('picker-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('share-picker')), findsNothing);
  });

  group('Pages you share', () {
    /// Sam makes a page of a note of his own.
    Future<(Note, String)> aPage(WidgetTester tester) async {
      late Note note;
      late String id;
      await tester.runAsync(() async {
        await sam.boot();
        note = sam.notes.create(body: 'Lisbon trip\nPack light.');
        await sam.sync.syncNow();
        final link = await sam.pages.make(
          note,
          kind: PageKind.note,
          draft: sharePageOf(note).draft(null),
        );
        id = link.pathSegments.last;
      });
      return (note, id);
    }

    String subtitle(WidgetTester tester, String id) =>
        tester.widget<SettingsRow>(byKey('page-$id')).subtitle!;

    testWidgets('without a page there is no such group', (tester) async {
      await tester.runAsync(sam.boot);
      await pump(tester, sam);
      expect(byKey('sharing-pages'), findsNothing);
      await quiet(tester);
    });

    testWidgets('each page is its note, who can view it, and Switch off; '
        'pressing it opens the note with its Share', (tester) async {
      final (note, id) = await aPage(tester);
      final shared = <String>[];
      await pump(tester, sam, onShareNote: shared.add);
      expect(
        find.descendant(
          of: byKey('sharing-pages'),
          matching: find.text('Pages you share'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: byKey('page-$id'),
          matching: find.text('Lisbon trip'),
        ),
        findsOneWidget,
      );
      expect(subtitle(tester, id), 'Anyone with the link can view');
      await tester.tap(byKey('page-$id'));
      await tester.pumpAndSettle();
      expect(shared, [note.id]);
      await quiet(tester);
    });

    testWidgets('once the note changed, the row says when the page was put', (
      tester,
    ) async {
      final (note, id) = await aPage(tester);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        sam.notes.updateBody(note.id, 'Lisbon trip\nPack lighter.');
      });
      await pump(tester, sam);
      expect(
        subtitle(tester, id),
        startsWith('Anyone with the link can view · As it was at '),
      );
      await quiet(tester);
    });

    testWidgets('Switch off asks first, then the page and its row go', (
      tester,
    ) async {
      final (note, id) = await aPage(tester);
      await pump(tester, sam);
      await tester.tap(byKey('page-off-$id'));
      await tester.pumpAndSettle();
      expect(find.text('Switch off the link?'), findsOneWidget);
      await confirm(tester);
      expect(find.text('The link is off'), findsOneWidget);
      expect(sam.pages.pageOf(note.id), isNull);
      expect(server.pages[id]!.off, isTrue);
      expect(byKey('sharing-pages'), findsNothing);
      await quiet(tester);
    });

    testWidgets("a page whose note isn't on this device says so, can be "
        "switched off, and doesn't open", (tester) async {
      final (_, id) = await aPage(tester);
      final shared = <String>[];
      await pump(
        tester,
        sam,
        notes: NotesStore(MemoryStore()),
        onShareNote: shared.add,
      );
      final row = tester.widget<SettingsRow>(byKey('page-$id'));
      expect(row.title, 'A note that isn’t on this device');
      expect(row.subtitle, 'Anyone with the link can view');
      expect(row.onTap, isNull);
      expect(byKey('page-off-$id'), findsOneWidget);
      await quiet(tester);
    });
  });
}
