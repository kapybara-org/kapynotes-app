// How smoothly does the notes list scroll with thousands of notes?
//
// Four thousand notes over this month's days, in the desktop's list beside
// the rail at 1280 by 860, flung eight times down and eight times back up,
// each fling a 700 pixel drag over fourteen frames and then let go at 3,000
// pixels a second. Once to warm up, then again for the figures: how long
// those frames took to build and to draw. Then it quits. The semantics tree
// is on, as it always is in the macOS app (see benchmark/markdown_rendering).
// Other counts come from a define, several in one run:
//
//   --dart-define=NOTES_BENCHMARK_COUNTS=4000,25000
//
// A plain app rather than an integration test, because only profile mode
// says anything about frame times, and the app's `main` stays reachable
// without being called, so it compiles the way the app does. Run it under a
// bundle id of its own, never the real app's:
//
//   FLUTTER_XCODE_PRODUCT_BUNDLE_IDENTIFIER=com.kapybara.kapynotes.listperf \
//     flutter run --profile -d macos -t benchmark/notes_list_scroll.dart \
//     --dart-define=KAPYNOTES_SYNC=false
//
// The figures are the line starting NOTES_LIST_SCROLL_PERF in the log.
// Machines differ and a shared one is noisy, so compare two builds on one
// machine, several runs each, by their medians. On capy-dock (Linux under
// xvfb, -d linux), the list before KAP-1008 and its one-line list after
// built their frames in, at p99, the median of the runs:
//
//   4,000 notes, 7 runs each:   before 4.05 ms, after 4.09 ms
//   25,000 notes, 5 runs each:  before 4.63 ms, after 3.98 ms
//
// with one frame over 16.7 ms to build in all of them, after, at 25,000.
// xvfb draws in software, so its raster times say nothing. Nothing runs it
// in CI.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/main.dart' as app;
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'editor_typing.dart' show summary;

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'notes-list-benchmark.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(_runAll());
}

Future<void> _runAll() async {
  // The app's window waits hidden for the app's main to show it, and a
  // hidden window draws no frames.
  await windowManager.ensureInitialized();
  await windowManager.setBounds(Offset.zero & const Size(1280, 860));
  await windowManager.show();
  final semantics = SemanticsBinding.instance.ensureSemantics();
  const counts = String.fromEnvironment(
    'NOTES_BENCHMARK_COUNTS',
    defaultValue: '4000',
  );
  final reports = [
    for (final count in counts.split(',')) await _run(int.parse(count)),
  ];
  semantics.dispose();
  // ignore: avoid_print
  print('NOTES_LIST_SCROLL_PERF ${jsonEncode(reports)}');
  if (reports.isEmpty) await app.main();
  exit(0);
}

Future<Map<String, Object>> _run(int count) async {
  final today = DateTime.now();
  var clock = today;
  final store = _MemoryStore();
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  store.data[Onboarding.setupKey] = true;
  final notes = NotesStore(store, now: () => clock);
  final tags = TagStore(store);
  final folders = FolderStore(store);
  final prefs = LayoutPrefs(store)..load();
  await notes.load();
  await tags.load();
  await folders.load();
  final days = today.day;
  for (var i = 0; i < count; i++) {
    final day = today.subtract(Duration(days: days - 1 - (i * days ~/ count)));
    clock = DateTime(day.year, day.month, day.day, 6 + (i % 14), i % 60);
    notes.create(
      body:
          'Note $i about the launch\nThree things: deck, room, walk ☐ one ☑ two',
    );
  }
  clock = today;
  if (!prefs.sidebarVisible) prefs.toggleSidebar();
  runApp(
    KapyNotesApp(
      key: UniqueKey(),
      store: store,
      notes: notes,
      rates: RatesRepository(
        store,
        client: MockClient((_) async => http.Response('', 503)),
      ),
      prefs: prefs,
      shortcuts: ShortcutPrefs(store)..load(),
      tags: tags,
      folders: folders,
    ),
  );
  await Future<void>.delayed(const Duration(seconds: 3));
  final list = _list();

  Future<void> fling(double direction) async {
    for (var i = 0; i < 14; i++) {
      list.jumpTo(list.pixels + direction * 50);
      await WidgetsBinding.instance.endOfFrame;
    }
    list.goBallistic(direction * 3000);
    while (list.isScrollingNotifier.value) {
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  Future<Map<String, Object>> scroll() async {
    final timings = <FrameTiming>[];
    void record(List<FrameTiming> batch) => timings.addAll(batch);
    SchedulerBinding.instance.addTimingsCallback(record);
    for (final direction in [1.0, -1.0]) {
      for (var i = 0; i < 8; i++) {
        await fling(direction);
      }
    }
    await Future<void>.delayed(const Duration(seconds: 2));
    SchedulerBinding.instance.removeTimingsCallback(record);
    return summary(timings);
  }

  await scroll();
  return {'notes': count, 'scroll': await scroll()};
}

/// The scroll position of the notes list beside the rail: the longest of
/// the sidebar's vertical scrollables.
ScrollPositionWithSingleContext _list() {
  final found = <ScrollPositionWithSingleContext>[];
  void visit(Element element, {required bool inSidebar}) {
    final inside = inSidebar || element.widget is Sidebar;
    if (inside && element is StatefulElement) {
      if (element.state case ScrollableState(
        position: final ScrollPositionWithSingleContext position,
      ) when position.axis == Axis.vertical) {
        found.add(position);
      }
    }
    element.visitChildElements((child) => visit(child, inSidebar: inside));
  }

  WidgetsBinding.instance.rootElement!.visitChildElements(
    (child) => visit(child, inSidebar: false),
  );
  return found.reduce((a, b) => a.maxScrollExtent >= b.maxScrollExtent ? a : b);
}
