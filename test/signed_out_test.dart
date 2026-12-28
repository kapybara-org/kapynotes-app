import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/ui/editor/note_header.dart' show DateLineSaved;
import 'package:kapy_notes/ui/spaces_rail.dart'
    show AccountAvatar, SignedOutFace;
import 'package:material_ui/material_ui.dart';

import 'golden_test.dart' show pumpForGolden;
import 'kapy_icon_finder.dart';
import 'support/onboarding_account.dart';

void main() {
  const iphone = Size(393, 852);
  const notOnline = 'Not signed in. Notes are only on this device.';
  const hint = 'Your notes are only on this\u00A0device.';
  final phoneAccount = find.byKey(const ValueKey('phone-account'));
  final railAccount = find.byKey(const ValueKey('rail-account'));

  /// Signing in starts with an address and a password, and Sign in.
  Finder signInForm() => find.descendant(
    of: find.byKey(const ValueKey('sign-in-continue')),
    matching: find.text('Sign in'),
  );
  Finder mark(Finder spot) => find.descendant(
    of: spot,
    matching: find.byKey(const ValueKey('account-signed-out')),
  );

  Future<KapyNotesApp> pumpPhone(
    WidgetTester tester, {
    bool signedOut = true,
    bool signedIn = false,
    bool withNote = true,
  }) async {
    await pumpForGolden(
      tester,
      size: iphone,
      brightness: Brightness.dark,
      platform: TargetPlatform.iOS,
      withNote: withNote,
      signedIn: signedIn,
      accountFor: signedOut
          ? (store, notes) => signedOutAccount(store, notes)
          : null,
    );
    if (withNote) {
      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
    }
    return tester.widget<KapyNotesApp>(find.byType(KapyNotesApp));
  }

  group('the account spot', () {
    testWidgets('signed out on a phone, S is a person with a cloud struck '
        'through, says so to a screen reader, and opens Settings in 44 pt', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpPhone(tester);

      expect(mark(phoneAccount), findsOneWidget);
      for (final icon in [
        KapyIcons.personOutlined,
        KapyIcons.cloudOffRounded,
      ]) {
        expect(
          find.descendant(of: phoneAccount, matching: findKapyIcon(icon)),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(of: phoneAccount, matching: find.byType(Text)),
        findsNothing,
      );
      expect(tester.getSize(phoneAccount), const Size(44, 44));
      expect(find.byTooltip(notOnline), findsOneWidget);
      expect(find.bySemanticsLabel('Settings. $notOnline'), findsOneWidget);

      await tester.tap(phoneAccount);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-section-account')),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('signed in on a phone, S is the initial and "Settings", as '
        'before', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpPhone(tester, signedOut: false, signedIn: true);

      expect(mark(phoneAccount), findsNothing);
      expect(
        find.descendant(of: phoneAccount, matching: find.text('S')),
        findsOneWidget,
      );
      expect(find.byTooltip(notOnline), findsNothing);
      expect(find.bySemanticsLabel('Settings'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Not signed in')), findsNothing);
      semantics.dispose();
    });

    testWidgets('a build with no accounts keeps its plain account mark', (
      tester,
    ) async {
      await pumpPhone(tester, signedOut: false);
      expect(mark(phoneAccount), findsNothing);
      expect(
        find.descendant(
          of: phoneAccount,
          matching: findKapyIcon(KapyIcons.accountCircleOutlined),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip(notOnline), findsNothing);
    });

    testWidgets('signed out on a desktop, the rail says so and opens a sign-in '
        'that leads with it', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpForGolden(
        tester,
        size: const Size(1280, 800),
        brightness: Brightness.light,
        accountFor: (store, notes) => signedOutAccount(store, notes),
      );
      final app = tester.widget<KapyNotesApp>(find.byType(KapyNotesApp));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(app.account?.state, AccountState.signedOut);

      expect(mark(railAccount), findsOneWidget);
      expect(find.byTooltip(notOnline), findsOneWidget);
      expect(
        tester.widget<DateLineSaved>(find.byType(DateLineSaved)).save?.onlyHere,
        isTrue,
      );
      expect(
        find.bySemanticsLabel('Account & sync. $notOnline'),
        findsOneWidget,
      );

      await tester.tap(railAccount);
      await tester.pumpAndSettle();
      expect(find.text("You're not signed in"), findsWidgets);
      expect(
        find.text(
          'Notes are only on this device. Sign in to keep them on your '
          'other devices, encrypted.',
        ),
        findsOneWidget,
      );
      expect(signInForm(), findsOneWidget);
      semantics.dispose();
    });
    testWidgets('signed in on a desktop, the rail and the save status are as '
        'before', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(1280, 800),
        brightness: Brightness.light,
        signedIn: true,
      );
      expect(mark(railAccount), findsNothing);
      expect(
        find.descendant(of: railAccount, matching: find.text('S')),
        findsOneWidget,
      );
      expect(find.byTooltip(notOnline), findsNothing);
      expect(
        tester.widget<DateLineSaved>(find.byType(DateLineSaved)).save?.onlyHere,
        isFalse,
      );
    });

    testWidgets(
      'signed out on an iPad in half of Split View, the touch rail says so too',
      (tester) async {
        await pumpForGolden(
          tester,
          size: const Size(678, 1024),
          brightness: Brightness.light,
          platform: TargetPlatform.iOS,
          accountFor: (store, notes) => signedOutAccount(store, notes),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(
          mark(find.byKey(const ValueKey('touch-rail-account'))),
          findsOneWidget,
        );
      },
    );

    testWidgets("signed out on a phone's Drawings, the title row's S says "
        'so too', (tester) async {
      await pumpPhone(tester);
      await tester.tap(find.byKey(const ValueKey('sidebar-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sidebar-place-drawings')));
      await tester.pumpAndSettle();
      expect(mark(phoneAccount), findsOneWidget);
    });
  });

  group('after a sign-out', () {
    const again = 'Not signed in. New changes are only on this device.';

    testWidgets('on a phone, S and Settings ask to sign in again rather than '
        'say the notes are only here', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpPhone(tester, signedOut: false, signedIn: true);
      await tester.runAsync(() => app.account!.signOut());
      await tester.pumpAndSettle();
      expect(app.account!.state, AccountState.signedOut);

      expect(mark(phoneAccount), findsOneWidget);
      expect(find.byTooltip(again), findsOneWidget);
      expect(find.byTooltip(notOnline), findsNothing);
      expect(find.bySemanticsLabel('Settings. $again'), findsOneWidget);

      await tester.tap(phoneAccount);
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('settings-section-account'));
      expect(
        find.descendant(
          of: row,
          matching: find.text('New changes are only on this phone'),
        ),
        findsOneWidget,
      );
      expect(find.text('Notes are only on this phone'), findsNothing);
      semantics.dispose();
    });

    testWidgets('on a desktop, the sign-in asks to sign in again', (
      tester,
    ) async {
      await pumpForGolden(
        tester,
        size: const Size(1280, 800),
        brightness: Brightness.light,
        signedIn: true,
      );
      final app = tester.widget<KapyNotesApp>(find.byType(KapyNotesApp));
      await tester.runAsync(() => app.account!.signOut());
      await tester.pumpAndSettle();

      expect(find.byTooltip(again), findsOneWidget);
      await tester.tap(railAccount);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'New changes are only on this device. Sign in again to keep them '
          'on your other devices.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Notes are only'), findsNothing);
    });
  });

  group("the phone's Settings", () {
    testWidgets("lead with you're not signed in, notes only on this device "
        'and Sign in, which signs in', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpPhone(tester);
      await tester.tap(phoneAccount);
      await tester.pumpAndSettle();

      final row = find.byKey(const ValueKey('settings-section-account'));
      final rows = find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith(
              'settings-section-',
            ),
      );
      final tops = [
        for (final element in rows.evaluate())
          tester.getTopLeft(find.byWidget(element.widget)).dy,
      ];
      expect(tester.getTopLeft(row).dy, tops.reduce((a, b) => a < b ? a : b));
      for (final text in [
        "You're not signed in",
        'Notes are only on this phone',
      ]) {
        expect(find.descendant(of: row, matching: find.text(text)), findsOne);
      }
      expect(
        find.descendant(of: row, matching: find.byType(SignedOutFace)),
        findsOneWidget,
      );
      final signIn = find.descendant(
        of: row,
        matching: find.byKey(const ValueKey('account-row-sign-in')),
      );
      expect(
        find.descendant(of: signIn, matching: find.text('Sign in')),
        findsOne,
      );
      expect(
        tester.getSemantics(row),
        matchesSemantics(
          label: "You're not signed in. Notes are only on this phone. Sign in",
          isButton: true,
          hasTapAction: true,
        ),
      );
      expect(tester.getSize(row).height, greaterThanOrEqualTo(44));

      await tester.tap(signIn);
      await tester.pumpAndSettle();
      expect(signInForm(), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('the account card is the one Sign in: Suggestions under it '
        'offer none (KAP-1049)', (tester) async {
      await pumpPhone(tester);
      await tester.tap(phoneAccount);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('account-row-sign-in')), findsOneWidget);
      expect(find.text('Sign in to sync your notes'), findsNothing);
      expect(
        find.byKey(const ValueKey('suggestion-sign-in-action')),
        findsNothing,
      );
      expect(find.text('Sign in'), findsOneWidget);
    });

    testWidgets('off an iPhone, the card also says what signing in keeps, '
        'as Account & sync does (KAP-1049)', (tester) async {
      await pumpForGolden(
        tester,
        size: iphone,
        brightness: Brightness.dark,
        platform: TargetPlatform.android,
        accountFor: (store, notes) => signedOutAccount(store, notes),
      );
      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      await tester.tap(phoneAccount);
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('settings-section-account'));
      expect(
        find.descendant(
          of: row,
          matching: find.text(
            'Notes are only on this phone. Sign in to keep them on your '
            'other devices, encrypted.',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('Sign in to sync your notes'), findsNothing);
    });

    testWidgets('signed in, there is no sign-in suggestion', (tester) async {
      await pumpPhone(tester, signedOut: false, signedIn: true);
      await tester.tap(phoneAccount);
      await tester.pumpAndSettle();
      expect(find.text('Sign in to sync your notes'), findsNothing);
    });

    testWidgets('signed in, the row is still who and their plan', (
      tester,
    ) async {
      await pumpPhone(tester, signedOut: false, signedIn: true);
      await tester.tap(phoneAccount);
      await tester.pumpAndSettle();
      expect(find.text('Sam'), findsOneWidget);
      expect(find.text('Account & sync · Pro · Synced'), findsOneWidget);
      expect(find.text("You're not signed in"), findsNothing);
      expect(find.byKey(const ValueKey('account-row-sign-in')), findsNothing);
      expect(find.byType(SignedOutFace), findsNothing);
    });

    testWidgets('at large text, Sign in goes under the words, in line with '
        'them, and grows with its word', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpPhone(tester);
      await tester.tap(phoneAccount);
      await tester.pumpAndSettle();

      final row = find.byKey(const ValueKey('settings-section-account'));
      final subtitle = find.descendant(
        of: row,
        matching: find.text('Notes are only on this phone'),
      );
      final signIn = find.byKey(const ValueKey('account-row-sign-in'));
      final word = find.descendant(of: signIn, matching: find.text('Sign in'));
      expect(
        tester.getTopLeft(signIn).dy,
        greaterThan(tester.getBottomLeft(subtitle).dy),
      );
      expect(tester.getTopLeft(signIn).dx, tester.getTopLeft(subtitle).dx);
      expect(
        tester.getSize(signIn).height,
        greaterThanOrEqualTo(tester.getSize(word).height + 12),
      );
      expect(
        tester.getRect(signIn).right,
        lessThanOrEqualTo(tester.getRect(row).right),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('the hint', () {
    final newNote = find.byKey(const ValueKey('phone-new'));

    Future<void> backHome(WidgetTester tester) async {
      final back = find.byKey(const ValueKey('note-back'));
      if (back.evaluate().isEmpty) return;
      await tester.tap(back);
      await tester.pumpAndSettle();
    }

    Future<void> makeNote(WidgetTester tester) async {
      await backHome(tester);
      await tester.tap(newNote);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone-new-note')));
      await tester.pumpAndSettle();
    }

    /// Notes made outside the bar's +, up to [count] in all, each written
    /// in, so the + makes a new one rather than going back to a blank.
    void fill(KapyNotesApp app, int count) {
      for (final note in [...app.notes.notes]) {
        app.notes.updateBody(note.id, 'Written ${note.id}\nwords');
      }
      while (app.notes.notes.length < count) {
        app.notes.create(body: 'Note ${app.notes.notes.length}\nwords');
      }
      expect(app.notes.notes, hasLength(count));
    }

    testWidgets('shows once, on the third note made signed out, back on the '
        'list, with Sign in, and never again, even after a relaunch', (
      tester,
    ) async {
      final app = await pumpPhone(tester, withNote: false);
      fill(app, 1);
      await makeNote(tester);
      expect(app.notes.notes, hasLength(2));
      expect(find.text(hint), findsNothing);
      fill(app, 2);

      await makeNote(tester);
      expect(app.notes.notes, hasLength(3));
      expect(
        find.text(hint),
        findsNothing,
        reason: 'never over the page of the note being written',
      );
      expect(app.prefs.signedOutHintShown, isFalse);
      fill(app, 3);
      await backHome(tester);
      expect(find.byKey(const ValueKey('note-back')), findsNothing);
      expect(find.text(hint), findsOneWidget);
      expect(find.text('Sign in'), findsOneWidget);
      expect(app.prefs.signedOutHintShown, isTrue);
      expect((LayoutPrefs(app.store)..load()).signedOutHintShown, isTrue);

      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(signInForm(), findsOneWidget);
    });

    testWidgets('once it has gone it stays gone', (tester) async {
      final app = await pumpPhone(tester, withNote: false);
      fill(app, 2);
      await makeNote(tester);
      fill(app, 3);
      await backHome(tester);
      expect(find.text(hint), findsOneWidget);
      Toast.debugTimeUp();
      await tester.pumpAndSettle();
      expect(find.text(hint), findsNothing);

      for (var made = 0; made < 3; made++) {
        fill(app, app.notes.notes.length);
        await makeNote(tester);
        fill(app, app.notes.notes.length);
        await backHome(tester);
        expect(find.text(hint), findsNothing);
      }
    });

    testWidgets('is an action toast with its bar and ×: it stays its five '
        'seconds, and closing it is for good', (tester) async {
      final app = await pumpPhone(tester, withNote: false);
      fill(app, 2);
      Toast.debugAnimateLifetimeInTests = true;
      addTearDown(() => Toast.debugAnimateLifetimeInTests = false);
      await backHome(tester);
      await tester.tap(find.byKey(const ValueKey('phone-new')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone-new-note')));
      await tester.pump(const Duration(milliseconds: 400));
      fill(app, 3);
      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(hint), findsOneWidget);
      expect(find.byKey(const ValueKey('toast-countdown')), findsOneWidget);
      expect(find.byKey(const ValueKey('toast-close')), findsOneWidget);
      expect(find.byKey(const ValueKey('toast-action')), findsOneWidget);

      await tester.pump(Toast.plainLifetime);
      expect(find.text(hint), findsOneWidget, reason: 'longer than plain');

      await tester.tap(find.byKey(const ValueKey('toast-close')));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(hint), findsNothing);
      Toast.debugAnimateLifetimeInTests = false;

      for (var made = 0; made < 2; made++) {
        fill(app, app.notes.notes.length);
        await makeNote(tester);
        expect(find.text(hint), findsNothing);
      }
    });

    testWidgets('never shows signed in, or on a build with no accounts', (
      tester,
    ) async {
      for (final signedIn in [true, false]) {
        final app = await pumpPhone(
          tester,
          signedOut: false,
          signedIn: signedIn,
          withNote: false,
        );
        fill(app, 2);
        await makeNote(tester);
        expect(app.notes.notes, hasLength(3));
        expect(find.text(hint), findsNothing);
        expect(app.prefs.signedOutHintShown, isFalse);
        expect(
          app.prefs.wasSignedIn,
          signedIn,
          reason:
              'a device once signed in is never told its notes are only here',
        );
      }
    });

    testWidgets('never shows after a sign-out: the notes were in the account '
        'too', (tester) async {
      final app = await pumpPhone(
        tester,
        signedOut: false,
        signedIn: true,
        withNote: false,
      );
      await tester.runAsync(() => app.account!.signOut());
      await tester.pumpAndSettle();
      expect(app.account!.state, AccountState.signedOut);

      fill(app, 2);
      await makeNote(tester);
      expect(app.notes.notes, hasLength(3));
      expect(find.text(hint), findsNothing);
      expect(app.prefs.wasSignedIn, isTrue);
      expect((LayoutPrefs(app.store)..load()).wasSignedIn, isTrue);
    });

    testWidgets('a new note that goes back to the blank one on screen makes '
        'no note, so it brings no hint', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(1280, 800),
        brightness: Brightness.light,
        withNote: false,
        accountFor: (store, notes) => signedOutAccount(store, notes),
      );
      final app = tester.widget<KapyNotesApp>(find.byType(KapyNotesApp));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      final newNote = find.byKey(const ValueKey('page-new'));
      fill(app, 1);
      await tester.tap(newNote);
      await tester.pumpAndSettle();
      expect(app.notes.notes, hasLength(2));
      app.notes.create(body: 'Written elsewhere\nwords');
      await tester.pumpAndSettle();

      await tester.tap(newNote);
      await tester.pumpAndSettle();
      expect(app.notes.notes, hasLength(3), reason: 'the blank is the new one');
      expect(find.text(hint), findsNothing);
      expect(app.prefs.signedOutHintShown, isFalse);
    });
  });

  test('the label is the one plain line', () {
    expect(AccountAvatar.signedOutLabel, notOnline);
  });
}
