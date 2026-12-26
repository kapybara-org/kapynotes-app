// The Liquid Glass chrome's motion on a real desktop (KAP-882): the date
// opening into its navigator, tabs opened, the notes list and Kapy AI's
// pane opening and closing, hover and press, and a page scrolled under the
// row. A debug build records each one frame by frame, at a fifth of the
// speed and one pixel a point, as screenshots named
// motion-<look>-<what>-<frame>-<time in µs>, to be put together into a video
// at their own times. A profile build records nothing and prints what each
// costs a frame, with the glass and with Reduce Transparency's solid
// capsules.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/glass_motion_test.dart -d macos \
//     --dart-define=KAPYNOTES_SYNC=false [--profile]
import 'dart:io' show Platform;
import 'dart:ui' as ui show ImageByteFormat;
import 'dart:ui' show FrameTiming, Offset, Size;

import 'package:flutter/foundation.dart' show kProfileMode;
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, timeDilation;
import 'package:flutter/services.dart'
    show
        LogicalKeyboardKey,
        MethodCall,
        PhysicalKeyboardKey,
        StandardMethodCodec;
import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/system_transparency.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:window_manager/window_manager.dart';

import '../test/fake_kapy_ai.dart';
import 'offline_binding.dart';
import 'rates_support.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'glass-motion-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  final binding = offlineBinding();

  testWidgets('the glass chrome in motion', (tester) async {
    // ignore: avoid_print
    print(
      'MOTION ${Platform.operatingSystem} ${Platform.operatingSystemVersion}, '
      '${kProfileMode ? 'profile' : 'debug'}',
    );
    kapyAiAvailable = true;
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
    prefs.appearance = AppearanceMode.light;
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: shortcuts,
        kapyAi: FakeKapyAi(pro: true)..set(model: KapyModel.cloud),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    final page = find.byKey(const ValueKey('page-pane'));
    final useMeta = Platform.isMacOS;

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

    // A profile build keeps no table from logical to physical keys, so each
    // key names both.
    Future<void> chord(
      LogicalKeyboardKey key,
      PhysicalKeyboardKey physical,
    ) async {
      final (modifier, held) = useMeta
          ? (LogicalKeyboardKey.metaLeft, PhysicalKeyboardKey.metaLeft)
          : (LogicalKeyboardKey.controlLeft, PhysicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(modifier, physicalKey: held);
      await tester.sendKeyDownEvent(key, physicalKey: physical);
      await tester.sendKeyUpEvent(key, physicalKey: physical);
      await tester.sendKeyUpEvent(modifier, physicalKey: held);
    }

    Finder tabs() => find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> &&
          key.value.startsWith('note-tab-') &&
          key.value != 'note-tab-lens';
    });

    // Each motion: what starts it, and what it does on each frame after,
    // as the wheel turning.
    final steps = <String, Future<void> Function(int frame)>{
      'scroll': (frame) async {
        if (frame >= 24) return;
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(page),
            kind: PointerDeviceKind.mouse,
            scrollDelta: Offset(0, frame < 12 ? 70 : -70),
          ),
        );
      },
      // Up from the page onto the Kapy AI button, a press, and off it
      // before letting go, so the press clicks nothing. Sent as a mouse of
      // the device's, which the test binding draws no marker over.
      'hover-press': (frame) async {
        final button = tester.getCenter(
          find.byKey(const ValueKey('page-kapy-ai')),
        );
        void mouse(PointerEvent event) => binding.handlePointerEventForSource(
          event,
          source: TestBindingEventSource.device,
        );
        Offset at(int step) => button + Offset(0, 80 - step * 10.0);
        const kind = PointerDeviceKind.mouse;
        switch (frame) {
          case 0:
            binding.shouldPropagateDevicePointerEvents = true;
            mouse(PointerAddedEvent(kind: kind, device: 99, position: at(0)));
          case < 9:
            mouse(
              PointerHoverEvent(kind: kind, device: 99, position: at(frame)),
            );
          case 14:
            mouse(
              PointerDownEvent(
                kind: kind,
                device: 99,
                pointer: 99,
                position: button,
                buttons: kPrimaryButton,
              ),
            );
          case 22:
            mouse(
              PointerMoveEvent(
                kind: kind,
                device: 99,
                pointer: 99,
                position: button + const Offset(0, 60),
                buttons: kPrimaryButton,
              ),
            );
          case 23:
            mouse(
              PointerUpEvent(
                kind: kind,
                device: 99,
                pointer: 99,
                position: button + const Offset(0, 60),
              ),
            );
            mouse(
              PointerRemovedEvent(
                kind: kind,
                device: 99,
                position: button + const Offset(0, 60),
              ),
            );
            binding.shouldPropagateDevicePointerEvents = false;
        }
      },
    };
    final motions = <String, Future<void> Function()>{
      'navigator-open': () =>
          tester.tap(find.byKey(const ValueKey('day-strip-date'))),
      'navigator-close': () => tester.tapAt(tester.getCenter(page)),
      'tab-new': () => tester.tap(find.byKey(const ValueKey('note-tabs-new'))),
      'tab-first': () => tester.tap(tabs().first),
      'tab-last': () => tester.tap(tabs().last),
      'list-hide': () =>
          chord(LogicalKeyboardKey.keyS, PhysicalKeyboardKey.keyS),
      'list-show': () =>
          chord(LogicalKeyboardKey.keyS, PhysicalKeyboardKey.keyS),
      'kapy-open': () => tester.tap(find.byKey(const ValueKey('page-kapy-ai'))),
      'kapy-close': () =>
          chord(LogicalKeyboardKey.keyJ, PhysicalKeyboardKey.keyJ),
      'hover-press': () async {
        final button = find.byKey(const ValueKey('page-kapy-ai'));
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: tester.getCenter(page));
        await mouse.moveTo(tester.getCenter(button) - const Offset(30, 0));
        await tester.pump();
        await mouse.moveTo(tester.getCenter(button));
        await tester.pump();
        await mouse.down(tester.getCenter(button));
        await tester.pump(const Duration(milliseconds: 120));
        // Off the button before letting go, so the press clicks nothing.
        await mouse.moveTo(tester.getCenter(button) + const Offset(0, 60));
        await tester.pump();
        await mouse.up();
        await mouse.moveTo(tester.getCenter(page));
        await mouse.removePointer();
      },
      'scroll': () async {
        await wheel(60, steps: 10);
        await wheel(-60, steps: 10);
      },
    };

    // The app drawn at one pixel a point, kept as a screenshot.
    Future<void> capture(String name) async {
      final view = binding.renderViews.first;
      final layer = view.debugLayer! as OffsetLayer;
      final image = await layer.toImage(view.paintBounds, pixelRatio: 1);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final reportData = binding.reportData ??= <String, dynamic>{};
      ((reportData['screenshots'] ??= <dynamic>[]) as List<dynamic>).add(
        <String, dynamic>{
          'screenshotName': name,
          'bytes': png!.buffer.asUint8List(),
        },
      );
    }

    // Frame by frame, at a fifth of the speed, with each frame's time, for
    // a second of the motion's own time.
    Future<void> record(String look, String name) async {
      timeDilation = 5;
      // Each frame's time, as the springs see it.
      Future<Duration> frame() async {
        var at = Duration.zero;
        SchedulerBinding.instance.addPostFrameCallback((stamp) => at = stamp);
        await tester.pump();
        return at;
      }

      // The long note, to scroll.
      if (name == 'scroll') {
        await tester.tap(find.text('Lisbon trip budget').first);
        await tester.pumpAndSettle();
      }
      final from = await frame();
      final step = steps[name];
      if (step == null) await motions[name]!();
      for (var index = 0; index < 120; index++) {
        await step?.call(index);
        final at = await frame() - from;
        await capture(
          'motion-$look-$name-${index.toString().padLeft(3, '0')}-'
          '${at.inMicroseconds}',
        );
        if (at > const Duration(milliseconds: 1100)) break;
      }
      timeDilation = 1;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: name);
    }

    // What each motion costs a frame, there and back five times over.
    final rounds = {
      'navigator': ['navigator-open', 'navigator-close'],
      'tabs': ['tab-first', 'tab-last'],
      'list': ['list-hide', 'list-show'],
      'kapy': ['kapy-open', 'kapy-close'],
      'hover-press': ['hover-press'],
      'scroll': ['scroll'],
    };
    Future<void> cost(String look) async {
      for (final MapEntry(key: name, value: parts) in rounds.entries) {
        if (name == 'scroll') {
          await tester.tap(find.text('Lisbon trip budget').first);
          await tester.pumpAndSettle();
        }
        final frames = <FrameTiming>[];
        void count(List<FrameTiming> timings) => frames.addAll(timings);
        SchedulerBinding.instance.addTimingsCallback(count);
        for (var round = 0; round < 5; round++) {
          for (final part in parts) {
            await motions[part]!();
            await tester.pumpAndSettle();
            // The navigator shuts a moment after the click that shuts it.
            await Future<void>.delayed(const Duration(milliseconds: 600));
            await tester.pumpAndSettle();
          }
        }
        await Future<void>.delayed(const Duration(seconds: 1));
        SchedulerBinding.instance.removeTimingsCallback(count);
        expect(tester.takeException(), isNull, reason: name);
        if (frames.isEmpty) continue;
        String stats(Iterable<Duration> of) {
          final ms = [for (final d in of) d.inMicroseconds / 1000]..sort();
          String at(double p) =>
              ms[((ms.length - 1) * p).round()].toStringAsFixed(2);
          return 'p50 ${at(.5)} p90 ${at(.9)} p99 ${at(.99)} max ${at(1)} ms';
        }

        final over = frames
            .where((f) => f.totalSpan > const Duration(microseconds: 16667))
            .length;
        // ignore: avoid_print
        print(
          'MOTION $look $name: ${frames.length} frames; build '
          '${stats(frames.map((f) => f.buildDuration))}; raster '
          '${stats(frames.map((f) => f.rasterDuration))}; '
          '$over over 16.7 ms',
        );
      }
    }

    if (!kProfileMode) {
      // Every motion in light, and the main ones again in dark.
      for (final name in motions.keys) {
        await record('light', name);
      }
      prefs.appearance = AppearanceMode.dark;
      await tester.pumpAndSettle();
      for (final name in [
        'navigator-open',
        'navigator-close',
        'tab-first',
        'tab-last',
        'scroll',
      ]) {
        await record('dark', name);
      }
      return;
    }

    await motions['tab-new']!();
    await tester.pumpAndSettle();
    await cost('glass');
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemTransparency.channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('changed', true),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    await cost('solid');
  });
}
