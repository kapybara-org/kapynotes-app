// The Liquid Glass chrome on a real Mac (Final Mac set M1): the row at rest,
// with the day navigator open, and folded by scrolling, in both themes, as
// screenshots in build/screenshots. In a profile build it takes no
// screenshots and prints what scrolling a long note costs a frame, with the
// glass and with Reduce Transparency's solid capsules.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/glass_chrome_test.dart -d macos \
//     --dart-define=KAPYNOTES_SYNC=false [--profile]
import 'dart:io' show Platform;
import 'dart:ui' show FrameTiming, Offset, Size;

import 'package:flutter/foundation.dart' show kProfileMode;
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart' show MethodCall, StandardMethodCodec;
import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/system_transparency.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:window_manager/window_manager.dart';

import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'glass-chrome-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  final binding = offlineBinding();

  testWidgets('the glass row at rest, with the navigator open, and folded', (
    tester,
  ) async {
    // ignore: avoid_print
    print(
      'GLASS macOS ${Platform.operatingSystemVersion}, '
      'hasLiquidGlass ${AppPlatform.hasLiquidGlass}, '
      '${kProfileMode ? 'profile' : 'debug'}',
    );
    await windowManager.ensureInitialized();
    await windowManager.setBounds(Offset.zero & const Size(1280, 800));
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store)..load();
    final shortcuts = ShortcutPrefs(store)..load();
    await notes.load();
    notes.create(body: 'Book ideas\nPiranesi, The Overstory');
    notes.create(
      body: [
        'Lisbon trip budget',
        for (var day = 1; day <= 60; day++) ...[
          'Day $day',
          'tram = ${day * 3} eur',
          'lunch = 14 eur',
          'tram + lunch to usd',
        ],
      ].join('\n'),
    );
    if (!prefs.sidebarVisible) prefs.toggleSidebar();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: shortcuts,
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    final page = find.byKey(const ValueKey('page-pane'));
    final folded = find.byKey(const ValueKey('note-tabs-folded'));

    // A CI Mac may have Reduce Transparency on, which would draw the solid
    // look: say so, then turn it off so the pictures show the real glass.
    // ignore: avoid_print
    print(
      'GLASS Reduce Transparency '
      '${SystemTransparency.reducedOf(tester.element(page))}',
    );
    Future<void> reduceTransparency(bool on) async {
      await binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemTransparency.channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall('changed', on)),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    await reduceTransparency(false);

    Future<void> wheel(double by, {int steps = 1}) async {
      for (var step = 0; step < steps; step++) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(page),
            kind: PointerDeviceKind.mouse,
            scrollDelta: Offset(0, by),
          ),
        );
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
    }

    Future<void> shot(String name) async {
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: name);
      if (!kProfileMode) await screenshot('glass-chrome-$name');
    }

    for (final mode in [AppearanceMode.light, AppearanceMode.dark]) {
      prefs.appearance = mode;
      await wheel(-4000);
      await shot('${mode.name}-rest');
      expect(folded, findsNothing);

      await tester.tap(find.byKey(const ValueKey('day-strip-date')));
      await shot('${mode.name}-navigator');
      await tester.tapAt(tester.getCenter(page));
      await tester.pumpAndSettle();

      await wheel(80, steps: 6);
      await shot('${mode.name}-scrolled');
      expect(folded, findsOneWidget);
    }

    // What a frame costs while a long note scrolls under the row: down and
    // back up three times, with the glass and then with solid capsules.
    Future<String> scrollCost() async {
      await wheel(-4000);
      await tester.pumpAndSettle();
      final frames = <FrameTiming>[];
      void count(List<FrameTiming> timings) => frames.addAll(timings);
      SchedulerBinding.instance.addTimingsCallback(count);
      for (var round = 0; round < 3; round++) {
        await wheel(40, steps: 60);
        await wheel(-40, steps: 60);
      }
      await tester.pumpAndSettle();
      await Future<void>.delayed(const Duration(seconds: 1));
      SchedulerBinding.instance.removeTimingsCallback(count);
      String stats(Iterable<Duration> of) {
        final ms = [for (final d in of) d.inMicroseconds / 1000]..sort();
        String at(double p) =>
            ms[((ms.length - 1) * p).round()].toStringAsFixed(2);
        return 'p50 ${at(.5)} p90 ${at(.9)} p99 ${at(.99)} max ${at(1)} ms';
      }

      final over = frames
          .where((f) => f.totalSpan > const Duration(microseconds: 16667))
          .length;
      return '${frames.length} frames; build '
          '${stats(frames.map((f) => f.buildDuration))}; raster '
          '${stats(frames.map((f) => f.rasterDuration))}; '
          '$over over 16.7 ms';
    }

    prefs.appearance = AppearanceMode.light;
    // ignore: avoid_print
    print('GLASS scroll, glass: ${await scrollCost()}');
    await reduceTransparency(true);
    // ignore: avoid_print
    print('GLASS scroll, solid: ${await scrollCost()}');
  });
}
