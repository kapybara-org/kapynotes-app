// A phone turned on its side keeps the app upright (KAP-1049): Android
// decides while the app runs, by the display's smallest side.
//
//   adb shell wm user-rotation lock 1
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_upright_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// tool/ci/phone_screenshots.sh locks an emulator on its side for this run
// alone and puts it back afterwards. An iPhone's is fixed in Info.plist, which
// test/phone_upright_test.dart reads, and a simulator can't be turned from
// the job.
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/phone_upright.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/store_updates.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';
import 'sharing_support.dart' show pumpUntil;

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-upright-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  offlineBinding();

  testWidgets('a phone on its side keeps the app upright', (tester) async {
    final view = tester.view;
    bool sideways() => view.physicalSize.width > view.physicalSize.height;
    expect(
      sideways(),
      isTrue,
      reason: 'phone_screenshots.sh turns the emulator on its side first',
    );

    // As main does before the first frame.
    await PhoneUpright.instance.start();
    await pumpUntil(tester, () => !sideways());
    expect(sideways(), isFalse);

    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store)..load();
    await notes.load();
    notes.create(body: 'Groceries\nOat milk, lemons');
    notes.create(body: 'Call with Arjun\nSend the deck');

    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        storeUpdates: quietStoreUpdates(store),
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    final home = find.byKey(const ValueKey('note-back'));
    if (home.evaluate().isNotEmpty) {
      await tester.tap(home);
      await tester.pumpAndSettle();
    }

    expect(sideways(), isFalse);
    expect(find.byKey(const ValueKey('phone-bar')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await screenshot('phone-upright-on-its-side', device: true);
  });
}
