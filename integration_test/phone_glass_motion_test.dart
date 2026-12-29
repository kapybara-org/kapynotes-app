// The phone bar's Liquid Glass motion (KAP-881), for KAPY-35 and Sanjay to
// judge against iOS 26: scrolling and flinging the page under the bar, the
// bar shrinking and coming back, a tap from tab to tab, a swipe from tab to
// tab, and a press on the bar and on its +. Each runs in light and dark and
// is recorded off the device's own screen as
// build/screenshots/glass-<motion>-<appearance>.mp4 when the run's host
// reads screens. The frames each motion takes are counted from the engine's
// own frame timings and printed, as GLASS-MOTION-FRAMES. Stills of Notes and
// of Tasks, at its top and at its end, follow as glass-<page>-<appearance>.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_glass_motion_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// The Phones workflow runs it through tool/ci/phone_screenshots.sh, in a
// debug build, whose frame times are slower than a release build's. Pass
// --profile to flutter drive for the times that count.
import 'dart:convert';

import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:kapy_notes/ui/tasks/tasks_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../test/fake_kapy_ai.dart';
import '../test/support/store_updates.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-glass-motion-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// Wed 19 Nov 2025, 9:41.
final _now = DateTime(2025, 11, 19, 9, 41);

const _bodies = [
  'Call with Arjun\nPricing page by Friday.\n☐ Send the deck',
  'Groceries\nOat milk, eggs, lemons, coffee beans',
  'Lisbon trip\nFour days in May\n☐ Book the train',
  'Standup notes\nShip the export fix',
  'Budget\nRent 1,850\nGroceries 420\nTotal 2,270',
  'Reading list\nThe Overstory, Piranesi',
  'Offsite agenda\n☐ Book the room for Thursday',
  'Gym plan\nLegs, then 20 minutes of rowing',
  'Recipe: dal\nRed lentils, cumin, garlic',
  'Ideas\nA calmer onboarding',
];

Map<String, Object?> _note(int i) {
  final edited = _now.subtract(Duration(hours: 5 * i + 1));
  return {
    'id': 'note-$i',
    'body': _bodies[i % _bodies.length],
    'createdAt': edited.millisecondsSinceEpoch,
    'updatedAt': edited.millisecondsSinceEpoch,
  };
}

void main() {
  final binding = offlineBinding();

  for (final appearance in [AppearanceMode.light, AppearanceMode.dark]) {
    final name = appearance.name;
    testWidgets('the bar moves as liquid glass, $name', (tester) async {
      kapyAiAvailable = true;
      final store = _MemoryStore();
      store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
      store.data['notes.v1'] = [for (var i = 0; i < 40; i++) _note(i)];
      final prefs = LayoutPrefs(store)..load();
      prefs.appearance = appearance;
      final notes = NotesStore(store, now: () => _now);
      final days = NoteDayStore(store, now: () => _now);
      await days.load();
      final library = TaskLibrary(
        notes: notes,
        store: store,
        storage: MemoryDocStorage(),
        now: () => _now,
      );
      await notes.load();
      await library.reconcileNow();
      final ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
      await tester.pumpWidget(
        KapyNotesApp(
          store: store,
          storeUpdates: quietStoreUpdates(store),
          notes: notes,
          rates: offlineRates(store),
          prefs: prefs,
          shortcuts: ShortcutPrefs(store)..load(),
          days: days,
          tasks: library,
          kapyAi: ai,
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 1));
      FocusManager.instance.primaryFocus?.unfocus();
      // The app opens on today's note: Back to the list under the bar.
      final back = find.byKey(const ValueKey('note-back'));
      if (back.evaluate().isNotEmpty) {
        await tester.tap(back);
        await tester.pumpAndSettle();
      }
      await Future<void>.delayed(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byType(PhoneSpaces), findsWidgets);

      final size = tester.getSize(find.byType(MaterialApp));
      final middle = Offset(size.width / 2 + 40, size.height * 0.45);
      final lists = find.byType(Scrollable);
      PhoneTab tab() =>
          tester.widget<PhoneSpaces>(find.byType(PhoneSpaces).first).tab;

      Future<void> rest([int ms = 700]) async {
        await tester.pumpAndSettle();
        await Future<void>.delayed(Duration(milliseconds: ms));
        await tester.pumpAndSettle();
      }

      /// Keeps frames coming for [ms] of real time, for a press held still.
      Future<void> hold(int ms) async {
        final end = DateTime.now().add(Duration(milliseconds: ms));
        while (DateTime.now().isBefore(end)) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      double ms(Duration duration) => duration.inMicroseconds / 1000;
      double at(List<double> sorted, double share) =>
          sorted[((sorted.length - 1) * share).round()];
      final budget =
          1000 / binding.platformDispatcher.views.first.display.refreshRate;

      Future<void> motion(String what, Future<void> Function() moves) async {
        await logLine('GLASS-MOTION $what, $name');
        final frames = <FrameTiming>[];
        void count(List<FrameTiming> timings) => frames.addAll(timings);
        expect(
          await deviceAction('record:glass-$what-$name'),
          anyOf(isNull, startsWith('no host')),
        );
        SchedulerBinding.instance.addTimingsCallback(count);
        try {
          await moves();
          await rest(400);
        } finally {
          SchedulerBinding.instance.removeTimingsCallback(count);
          await deviceAction('record-stop');
        }
        expect(tester.takeException(), isNull);
        if (frames.isEmpty) return;
        final build = [for (final f in frames) ms(f.buildDuration)]..sort();
        final raster = [for (final f in frames) ms(f.rasterDuration)]..sort();
        await logLine(
          'GLASS-MOTION-FRAMES ${jsonEncode({'motion': what, 'appearance': name, 'frames': frames.length, 'budget_ms': budget, 'build_p50_ms': at(build, 0.5), 'build_p90_ms': at(build, 0.9), 'build_worst_ms': build.last, 'raster_p50_ms': at(raster, 0.5), 'raster_p90_ms': at(raster, 0.9), 'raster_worst_ms': raster.last, 'over_budget': frames.where((f) => ms(f.totalSpan) > budget).length})}',
        );
      }

      await motion('scroll', () async {
        await tester.timedDragFrom(
          middle,
          const Offset(0, -260),
          const Duration(milliseconds: 1400),
        );
        await rest();
        // Short of the top: a pull past it opens Quick Find.
        await tester.timedDragFrom(
          middle,
          const Offset(0, 200),
          const Duration(milliseconds: 1400),
        );
      });

      // Two flings down the list and one back, which never starts at the
      // top, where a pull opens Quick Find.
      await motion('fling', () async {
        await tester.flingFrom(middle, const Offset(0, -320), 3500);
        await rest(900);
        await tester.flingFrom(middle, const Offset(0, -320), 3500);
        await rest(900);
        await tester.flingFrom(middle, const Offset(0, 320), 3500);
      });

      await motion('shrink-and-return', () async {
        await tester.timedDragFrom(
          middle,
          const Offset(0, -200),
          const Duration(milliseconds: 500),
        );
        await rest(1200);
        await tester.timedDragFrom(
          middle,
          const Offset(0, 120),
          const Duration(milliseconds: 500),
        );
        await rest(1200);
        await tester.timedDragFrom(
          middle,
          const Offset(0, -200),
          const Duration(milliseconds: 500),
        );
        await rest(900);
        await tester.tap(find.byKey(const ValueKey('phone-bar-shrunk')));
      });

      await motion('tap-between-tabs', () async {
        for (final to in ['tasks', 'calendar', 'notes', 'calendar', 'notes']) {
          await tester.tap(find.byKey(ValueKey('bar-$to')));
          await rest(900);
        }
      });
      expect(tab(), PhoneTab.notes);

      await motion('swipe-between-tabs', () async {
        // Along the header, since a note's row keeps its own swipes: a slow
        // drag to Tasks, a quick flick on to Calendar, a drag let go short
        // that springs back, then back to Notes.
        final across = Offset(
          middle.dx,
          tester.getCenter(find.byKey(const ValueKey('home-title-notes'))).dy,
        );
        await tester.timedDragFrom(
          across,
          Offset(-size.width * 0.55, 0),
          const Duration(milliseconds: 900),
        );
        await rest();
        expect(tab(), PhoneTab.tasks);
        await tester.flingFrom(across, const Offset(-90, 0), 1400);
        await rest();
        expect(tab(), PhoneTab.calendar);
        await tester.timedDragFrom(
          across,
          Offset(size.width * 0.18, 0),
          const Duration(milliseconds: 700),
        );
        await rest();
        expect(tab(), PhoneTab.calendar);
        for (var i = 0; i < 2; i++) {
          await tester.timedDragFrom(
            across,
            Offset(size.width * 0.55, 0),
            const Duration(milliseconds: 600),
          );
          await rest();
        }
        expect(tab(), PhoneTab.notes);
      });

      await motion('press', () async {
        final tasks = find.byKey(const ValueKey('bar-tasks'));
        final press = await tester.startGesture(tester.getCenter(tasks));
        await hold(700);
        await press.up();
        await rest(900);
        final plus = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('phone-new'))),
        );
        // Held, it opens New's menu on any tab.
        await hold(700);
        await plus.up();
        await rest(900);
        await tester.tap(find.byKey(const ValueKey('phone-new-close')));
        await rest();
        await tester.tap(find.byKey(const ValueKey('bar-notes')));
      });
      expect(lists, findsWidgets);

      // KAP-904: the page under the bar at rest, for KAPY-35 and Sanjay:
      // Notes, then Tasks at its top, scrolled to its end under the shrunk
      // bar, and with the full bar back there. Its list stops at the bar's
      // top and fades out over it, as Notes' does.
      await rest();
      await screenshot('glass-notes-$name', device: true);
      await tester.tap(find.byKey(const ValueKey('bar-tasks')));
      await rest();
      await screenshot('glass-tasks-$name', device: true);
      final tasks = find
          .descendant(
            of: find.byType(TasksScreen),
            matching: find.byType(Scrollable),
          )
          .hitTestable()
          .first;
      final position = tester.state<ScrollableState>(tasks).position;
      for (var i = 0; i < 6 && position.extentAfter > 0; i++) {
        await tester.timedDragFrom(
          middle,
          const Offset(0, -400),
          const Duration(milliseconds: 500),
        );
        await rest(400);
      }
      expect(position.extentAfter, 0);
      await screenshot('glass-tasks-end-$name', device: true);
      await tester.timedDragFrom(
        middle,
        const Offset(0, 120),
        const Duration(milliseconds: 500),
      );
      await rest();
      expect(find.byKey(const ValueKey('phone-bar-shrunk')), findsNothing);
      await screenshot('glass-tasks-end-full-$name', device: true);
      await tester.tap(find.byKey(const ValueKey('bar-notes')));
      await rest();
    });
  }
}
