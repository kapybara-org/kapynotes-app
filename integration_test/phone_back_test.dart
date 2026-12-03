// Back on a phone (KAP-488), for KAPY-35 to hold the note's top bar and its
// week against Sanjay's ask: ← Back where ⌂ Home was, no ‹ or › at the ends
// of the week, and a note always one level over the list it was opened from.
// The whole app over notes kept in memory, with the top bar also read off the
// device's own screen, dark and light.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_back_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// The Phones workflow runs it through tool/ci/phone_screenshots.sh, and the
// device shots land as build/screenshots/back-top-bar-dark-device.png and
// back-top-bar-light-device.png.
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart' show NoteEditor;
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:material_ui/material_ui.dart';

import 'keyboard_support.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-back-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// Wed 19 Nov 2025, 9:41: the week the boards draw.
final _now = DateTime(2025, 11, 19, 9, 41);

Map<String, Object?> _note(String id, String body, DateTime edited) => {
  'id': id,
  'body': body,
  'createdAt': edited.millisecondsSinceEpoch,
  'updatedAt': edited.millisecondsSinceEpoch,
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a note is one level over its list: Back, the edge swipe and '
      "Android's back go to that list, never to another note; the week turns "
      "by swipe and by a screen reader's actions; and back at Home leaves "
      'the app, which then opens on Home', (tester) async {
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data['notes.v1'] = [
      _note('standup', 'Standup\nShip it', DateTime(2025, 11, 18, 9, 5)),
      _note('brief', 'Acme brief\nScope and dates', DateTime(2025, 11, 17, 8)),
      _note(
        'arjun',
        'Call with Arjun\nPricing page by Friday',
        DateTime(2025, 11, 19, 8, 55),
      ),
    ];
    final prefs = LayoutPrefs(store)..load();
    prefs.appearance = AppearanceMode.dark;
    final notes = NotesStore(store, now: () => _now);
    final folders = FolderStore(store, now: () => _now);
    final days = NoteDayStore(store, now: () => _now);
    await notes.load();
    await folders.load();
    await days.load();
    final work = folders.create('Work')!;
    folders.file(['brief'], work.id);

    // Back at Home on Android asks the system to leave the app; here that
    // ask is only recorded, so the test carries on.
    final left = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') left.add(call.method);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        folders: folders,
        days: days,
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    FocusManager.instance.primaryFocus?.unfocus();
    await settleKeyboard(tester, up: false);

    final header = find.byKey(const ValueKey('phone-note-header'));
    final back = find.byKey(const ValueKey('note-back'));
    final home = find.byKey(const ValueKey('home-title-notes'));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    /// Every open asks for the keyboard (test/phone_back_keyboard_test.dart).
    /// Putting it away before it has come up leaves a show in flight, which
    /// the emulator can replay on the way back (KAP-613), so it comes up
    /// first.
    Future<void> keyboardAway() async {
      await settleKeyboard(tester, up: true);
      FocusManager.instance.primaryFocus?.unfocus();
      await settleKeyboard(tester, up: false);
    }

    Future<void> openArjun() async {
      await tap(find.widgetWithText(NoteRow, 'Call with Arjun'));
      expect(header, findsOneWidget);
      await keyboardAway();
    }

    /// The phone's own back: iOS's swipe in from the left edge, or Android's
    /// back button or gesture.
    Future<void> phoneBack() async {
      if (AppPlatform.isAndroid) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.timedDragFrom(
          const Offset(2, 420),
          const Offset(300, 0),
          const Duration(milliseconds: 300),
        );
      }
      await tester.pumpAndSettle();
      await settleKeyboard(tester, up: false);
    }

    void atHome(String reason) {
      expect(header, findsNothing, reason: reason);
      expect(home, findsOneWidget, reason: reason);
    }

    // The top bar says ← Back, and the week has no ‹ or ›.
    expect(header, findsOneWidget);
    expect(find.descendant(of: back, matching: find.text('Back')), findsOne);
    expect(find.text('Home'), findsNothing);
    expect(find.byKey(const ValueKey('day-strip-back')), findsNothing);
    expect(find.byKey(const ValueKey('day-strip-forward')), findsNothing);
    expect(tester.takeException(), isNull);
    await screenshot('back-top-bar-dark', device: true);

    // (a) Back to Home by the page's button, then by the phone's own back.
    await tap(back);
    atHome("the page's Back");
    await openArjun();
    await phoneBack();
    atHome("the phone's back");

    // (b) A note opened from inside another, here from its week's sheet,
    // opens in a tab beside it, so Back, either way, still goes to Home.
    for (final byButton in [true, false]) {
      await openArjun();
      await tap(find.byKey(const ValueKey('day-strip-2025-11-18')));
      await tap(find.byKey(const ValueKey('notes-sheet-standup')));
      expect(find.byKey(const ValueKey('notes-sheet')), findsNothing);
      expect(header, findsOneWidget);
      expect(
        find.byType(NoteEditor, skipOffstage: false),
        findsOneWidget,
        reason: 'no note stacked under it',
      );
      await keyboardAway();
      byButton ? await tap(back) : await phoneBack();
      atHome(byButton ? 'Back from a note opened from a note' : 'phone back');
    }

    // A note opened in Folders goes back to its folder.
    await tap(find.byKey(const ValueKey('bar-folders')));
    await tap(find.byKey(ValueKey('folder-${work.id}')));
    await tap(find.widgetWithText(NoteRow, 'Acme brief'));
    expect(header, findsOneWidget);
    await keyboardAway();
    await phoneBack();
    expect(header, findsNothing);
    expect(find.byKey(ValueKey('phone-folder-${work.id}')), findsOneWidget);
    await tap(find.byKey(const ValueKey('bar-notes')));
    atHome('the Notes tab');

    // (d) The week turns by a swipe, and by Previous week and Next week.
    await openArjun();
    final semantics = tester.ensureSemantics();
    Finder day(int date) => find.byKey(ValueKey('day-strip-2025-11-$date'));
    await tester.drag(day(19), const Offset(-220, 0));
    await tester.pumpAndSettle();
    expect(day(26), findsOneWidget);
    expect(day(19), findsNothing);
    final strip = tester.getSemantics(
      find.byKey(const ValueKey('day-strip-weeks')),
    );
    final weeks = find.semantics.byPredicate((node) => node.id == strip.id);
    tester.semantics.customAction(
      weeks,
      const CustomSemanticsAction(label: 'Previous week'),
    );
    await tester.pumpAndSettle();
    expect(day(19), findsOneWidget);
    tester.semantics.customAction(
      weeks,
      const CustomSemanticsAction(label: 'Next week'),
    );
    await tester.pumpAndSettle();
    expect(day(26), findsOneWidget);
    semantics.dispose();
    await tester.drag(day(26), const Offset(220, 0));
    await tester.pumpAndSettle();
    expect(day(19), findsOneWidget);

    prefs.appearance = AppearanceMode.light;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await screenshot('back-top-bar-light', device: true);
    prefs.appearance = AppearanceMode.dark;
    await tester.pumpAndSettle();

    // (c) On Android, back at Home leaves the app rather than opening the
    // last note, and the next launch opens on Home. An iPhone has no back
    // at Home.
    await tap(back);
    atHome('Back before leaving');
    if (AppPlatform.isAndroid) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(left, ['SystemNavigator.pop']);
      atHome('back at Home reopens no note');
    }
    expect(prefs.phoneNoteOpen, isFalse);
    expect(find.byType(NoteEditor), findsNothing);
  });
}
