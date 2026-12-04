import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/store_updates.dart';
import 'package:kapy_notes/ui/store_update_notice.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'support/store_updates.dart';
import 'test_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final row = find.byKey(const ValueKey('store-update-row'));
  final pill = find.byKey(const ValueKey('store-update-pill'));
  final action = find.byKey(const ValueKey('store-update-action'));
  final close = find.byKey(const ValueKey('store-update-close'));
  final calls = <MethodCall>[];
  late List<Uri> launched;

  setUp(() {
    calls.clear();
    launched = [];
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
  });
  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    storeUpdateLook = StoreUpdateLook.row;
    messenger.setMockMethodCallHandler(StoreUpdates.channel, null);
  });

  void store(Object? Function(MethodCall call) reply) =>
      messenger.setMockMethodCallHandler(StoreUpdates.channel, (call) async {
        calls.add(call);
        return reply(call);
      });

  /// A phone's Home, offered [offer], with the store's page outside the app
  /// opening when [launches].
  Future<StoreUpdates> pumpHome(
    WidgetTester tester,
    StoreOffer offer, {
    bool launches = true,
  }) async {
    final data = MemoryStore();
    data.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    data.data[Onboarding.setupKey] = true;
    final notes = NotesStore(data);
    await notes.load();
    notes.create(body: 'Groceries\nOat milk, lemons');
    final updates = fakeStoreUpdates(
      data,
      answer: () async => offer,
      launch: (listing) async {
        launched.add(listing);
        return launches;
      },
    );
    await updates.check();
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      KapyNotesApp(
        store: data,
        notes: notes,
        rates: RatesRepository(data),
        prefs: LayoutPrefs(data)..load(),
        shortcuts: ShortcutPrefs(data)..load(),
        storeUpdates: updates,
      ),
    );
    await tester.pumpAndSettle();
    final back = find.byKey(const ValueKey('note-back'));
    if (back.evaluate().isNotEmpty) {
      await tester.tap(back);
      await tester.pumpAndSettle();
    }
    return updates;
  }

  String releasedAgo(Duration age) =>
      clock.now().subtract(age).toUtc().toIso8601String();
  final outAWhile = StoreOffer(
    version: '1.35.5',
    released: releasedAgo(const Duration(days: 4)),
  );

  testWidgets("Home's row says an update is ready, opens the App Store's page "
      'over the app, and closes for a week', (tester) async {
    store((_) => 'closed');
    final updates = await pumpHome(tester, outAWhile);
    expect(row, findsOneWidget);
    expect(find.text('A new version is ready'), findsOneWidget);
    expect(pill, findsNothing);
    final search = tester.getRect(
      find.byKey(const ValueKey('sidebar-search-box')).first,
    );
    expect(tester.getRect(row).top, greaterThanOrEqualTo(search.bottom - 1));

    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(calls.single.method, 'open');
    expect(calls.single.arguments, {'id': StoreUpdates.appStoreId});
    expect(launched, isEmpty);
    expect(row, findsOneWidget, reason: 'until it is updated or closed');

    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    expect(updates.noticeShown, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('nothing on Home for an update out under three days', (
    tester,
  ) async {
    await pumpHome(
      tester,
      StoreOffer(version: '1.35.5', released: releasedAgo(Duration.zero)),
    );
    expect(row, findsNothing);
    expect(find.textContaining('new version'), findsNothing);
  });

  testWidgets("never on a note's page", (tester) async {
    await pumpHome(tester, outAWhile);
    expect(row, findsOneWidget);
    await tester.tap(find.text('Groceries').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('note-back')), findsOneWidget);
    expect(row, findsNothing);
    expect(find.textContaining('new version'), findsNothing);
  });

  testWidgets("when the App Store's page won't open, the store's own app "
      'does, and when nothing opens it says so', (tester) async {
    store((_) => 'failed');
    await pumpHome(tester, outAWhile, launches: false);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(launched, [StoreUpdates.appStoreApp, StoreUpdates.appStorePage]);
    expect(find.text('Could not open the App Store'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets("on Android, Play's download turns the row into Restart, which "
      'installs it', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    store((call) => call.method == 'open' ? 'downloading' : null);
    await pumpHome(tester, const StoreOffer(build: 47, staleDays: 5));
    expect(find.text('Update'), findsOneWidget);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(calls.single.method, 'open');
    expect(launched, isEmpty);

    await messenger.handlePlatformMessage(
      StoreUpdates.channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('installState', 'downloaded'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.text('Update downloaded'), findsOneWidget);
    await tester.tap(find.text('Restart'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'restart');
  });

  testWidgets('the pill sits just above the bar, and goes while the keyboard '
      'is up', (tester) async {
    storeUpdateLook = StoreUpdateLook.pill;
    await pumpHome(tester, outAWhile);
    expect(row, findsNothing);
    expect(pill, findsOneWidget);
    expect(find.text('A new version is ready'), findsOneWidget);
    final bar = tester.getRect(find.byKey(const ValueKey('phone-bar')));
    final shown = tester.getRect(pill);
    expect(shown.bottom, lessThanOrEqualTo(bar.top));
    expect(shown.bottom, greaterThan(bar.top - 24));
    expect(shown.center.dx, moreOrLessEquals(393 / 2, epsilon: 1));

    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(pill, findsNothing);

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
  });
}
