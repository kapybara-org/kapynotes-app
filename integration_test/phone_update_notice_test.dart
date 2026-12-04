// Home's update notice on a real phone, through the store's own way in
// (KAP-656). Only the store's answer is faked, as an update out for days, so
// the notice shows whatever either store sells today; its Update goes to the
// phone's real store. On an iPhone simulator, which has no App Store, the
// page comes up over the app and can't load, so it goes away again and the
// store's page opens instead; on an emulator, which never installed the app
// from Google Play, Play has no update for it and its page opens instead.
// That page is caught here rather than opened, so the app stays on screen.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_update_notice_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/store_updates.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/store_updates.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-update-notice-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets("Home's update notice opens the store's own way in", (
    tester,
  ) async {
    final play = AppPlatform.isAndroid;
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data[Onboarding.setupKey] = true;
    final notes = NotesStore(store);
    await notes.load();
    notes.create(body: 'Groceries\nOat milk, lemons');
    final launched = <Uri>[];
    final updates = fakeStoreUpdates(
      store,
      answer: () async => play
          ? const StoreOffer(build: 999999, staleDays: 4)
          : const StoreOffer(
              version: '99.0.0',
              released: '2026-11-25T12:00:00Z',
            ),
      launch: (listing) async {
        launched.add(listing);
        return true;
      },
    );
    await updates.check();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: LayoutPrefs(store)..load(),
        shortcuts: ShortcutPrefs(store)..load(),
        storeUpdates: updates,
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    final home = find.byKey(const ValueKey('note-back'));
    if (home.evaluate().isNotEmpty) {
      await tester.tap(home);
      await tester.pumpAndSettle();
    }

    final row = find.byKey(const ValueKey('store-update-row'));
    expect(row, findsOneWidget);
    await screenshot('update-notice-1-home', device: true);

    await tester.tap(find.byKey(const ValueKey('store-update-action')));
    for (var i = 2; i <= 4; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      await tester.pump();
      await deviceShot('update-notice-$i-store');
    }
    for (var i = 0; i < 40 && launched.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await tester.pump();
    }
    await deviceShot('update-notice-5-after');
    expect(
      launched,
      [play ? StoreUpdates.playApp : StoreUpdates.appStoreApp],
      reason: play
          ? 'Play has no update for a copy it did not install, so the Play '
                "Store's page opens instead"
          : 'A simulator cannot load the App Store page, so it goes away and '
                "the App Store's page opens instead",
    );

    await tester.pumpAndSettle();
    expect(row, findsOneWidget, reason: 'until it is updated or closed');
    await tester.tap(find.byKey(const ValueKey('store-update-close')));
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    expect(updates.noticeShown, isFalse);
    expect(tester.takeException(), isNull);
    await screenshot('update-notice-6-closed', device: true);
  });
}
