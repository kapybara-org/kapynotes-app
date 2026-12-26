import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/sync/sync_service.dart' show SyncStatus;
import 'package:kapy_notes/ui/editor/note_header.dart';
import 'package:kapy_notes/ui/save_status.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'store_written.dart';
import 'test_fonts.dart';

class _Saying extends SaveStatus {
  _Saying(this.fixed) : super(ValueNotifier(StoreWrite.written));

  final SavePhase fixed;

  @override
  SavePhase get phase => fixed;
}

class _FakePaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _FakePaths(this.root);

  final Directory root;

  @override
  Future<String?> getApplicationSupportPath() async => root.path;
}

void main() {
  setUpAll(loadTestFonts);

  test('dispose during a write does not throw', () async {
    final root = await Directory.systemTemp.createTemp('kapy-store-');
    addTearDown(() => root.delete(recursive: true));
    PathProviderPlatform.instance = _FakePaths(root);
    final store = LocalStore(
      fileName: 'notes.json',
      delay: const Duration(hours: 1),
    );
    await store.load();
    store.put('a', 1);
    final pending = store.flush();
    store.dispose();
    await expectLater(pending, completes);
  });

  test('a failed write retries on its own, with no further put', () async {
    final root = await Directory.systemTemp.createTemp('kapy-store-');
    addTearDown(() => root.delete(recursive: true));
    PathProviderPlatform.instance = _FakePaths(root);
    final store = LocalStore(
      fileName: 'notes.json',
      retry: const Duration(milliseconds: 80),
    );
    addTearDown(store.dispose);
    await store.load();
    final blocker = await Directory('${root.path}/notes.json.tmp').create();
    store.put('a', 1);
    await store.flush();
    expect(store.writes.value, StoreWrite.failed);
    await blocker.delete();
    await storeWritten(store);
  });

  test('a keystroke during a failed write cancels the retry and saves on '
      'the delay', () async {
    final root = await Directory.systemTemp.createTemp('kapy-store-');
    addTearDown(() => root.delete(recursive: true));
    PathProviderPlatform.instance = _FakePaths(root);
    final store = LocalStore(
      fileName: 'notes.json',
      delay: const Duration(milliseconds: 40),
      retry: const Duration(seconds: 30),
    );
    addTearDown(store.dispose);
    await store.load();
    final blocker = await Directory('${root.path}/notes.json.tmp').create();
    store.put('a', 1);
    await store.flush();
    expect(store.writes.value, StoreWrite.failed);
    await blocker.delete();

    store.put('a', 2);
    await storeWritten(store);
    expect(store.read<int>('a'), 2);
    expect(
      File('${root.path}/notes.json').readAsStringSync(),
      contains('"a":2'),
    );
  });

  testWidgets('the date line says it last: it takes no room at rest, moves '
      'nothing before it, and a problem keeps its place against the tags', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 240);
    addTearDown(tester.view.reset);
    final progress = find.text('1 of 3 done');
    final total = find.byKey(const ValueKey('note-total'));
    final tags = find.text('Work');
    final notice = find.byKey(const ValueKey('note-saved'));

    await tester.pumpWidget(_dateLine(SavePhase.rest, null, 640));
    expect(notice, findsNothing);
    final restProgress = tester.getTopLeft(progress).dx;
    final restTotal = tester.getTopLeft(total).dx;
    final tagsRight = tester.getRect(tags).right;
    expect(total.hitTestable(), findsOneWidget);
    expect(tags.hitTestable(), findsOneWidget);

    for (final (phase, problem) in [
      (SavePhase.saving, null),
      (SavePhase.saved, null),
      (SavePhase.failed, null),
      (SavePhase.rest, syncProblem(SyncStatus.idle, paused: true)),
    ]) {
      await tester.pumpWidget(_dateLine(phase, problem, 640));
      expect(tester.getTopLeft(progress).dx, restProgress, reason: '$phase');
      expect(tester.getTopLeft(total).dx, restTotal, reason: '$phase');
      expect(notice, findsOneWidget, reason: '$phase');
      expect(tester.getRect(notice).left, greaterThan(tagsRight));
    }

    await tester.pumpWidget(_dateLine(SavePhase.failed, null, 900));
    final noticeWidth = tester.getRect(notice).width + 12;

    // Room for everything but the notice with the tags: the tags give way to a
    // problem, and Saving, which is shorter, fits beside them.
    final column = tagsRight + noticeWidth - 5;
    await tester.pumpWidget(_dateLine(SavePhase.rest, null, column));
    expect(tags.hitTestable(), findsOneWidget);
    await tester.pumpWidget(_dateLine(SavePhase.saving, null, column));
    expect(tags.hitTestable(), findsOneWidget);
    expect(notice.hitTestable(), findsOneWidget);
    await tester.pumpWidget(_dateLine(SavePhase.failed, null, column));
    expect(notice.hitTestable(), findsOneWidget);
    expect(total.hitTestable(), findsOneWidget);
    expect(tags.hitTestable(), findsNothing);

    // Saving and Saved are only as good as the room: where there is none, they
    // step aside like any fact, and the total stays.
    await tester.pumpWidget(_dateLine(SavePhase.saving, null, tagsRight));
    expect(tags.hitTestable(), findsOneWidget);
    expect(notice.hitTestable(), findsNothing);
    expect(total.hitTestable(), findsOneWidget);
  });

  testWidgets('a Total with no room on the date line starts the line under '
      'it, with no dot before it, and a problem stays on the date line', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 240);
    addTearDown(tester.view.reset);
    final date = find.byKey(const ValueKey('note-edited'));
    final progress = find.text('1 of 3 done');
    final total = find.byKey(const ValueKey('note-total'));
    final notice = find.byKey(const ValueKey('note-saved'));
    final dots = find.text('·');

    await tester.pumpWidget(_dateLine(SavePhase.rest, null, 640));
    final room = tester.getRect(total).left - 1;
    await tester.pumpWidget(_dateLine(SavePhase.failed, null, room + 80));
    final noticeWidth = tester.getRect(notice).width;

    await tester.pumpWidget(
      _dateLine(SavePhase.failed, null, room + noticeWidth + 12),
    );
    final row = tester.getRect(date);
    expect(progress.hitTestable(), findsOneWidget);
    expect(tester.getRect(total).top, greaterThanOrEqualTo(row.bottom - 0.5));
    expect(tester.getRect(total).left, closeTo(row.left, 0.5));
    expect(
      tester.getRect(notice).center.dy,
      closeTo(row.center.dy, 1),
      reason: 'a problem keeps its place on the date line',
    );
    expect(
      tester.getRect(notice).left,
      greaterThan(tester.getRect(progress).right),
    );
    for (final dot in tester.widgetList(dots.hitTestable())) {
      expect(
        tester.getRect(find.byWidget(dot)).center.dy,
        closeTo(row.center.dy, 1),
        reason: 'no dot before the Total on its own line',
      );
    }
  });
}

Widget _dateLine(SavePhase phase, SaveNotice? problem, double width) {
  return MaterialApp(
    theme: KapyTheme.dark(),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: DateLineSaved(
            save: (status: _Saying(phase), problem: problem, onlyHere: false),
            child: NoteMetaRow(
              edited: DateTime(2026, 11, 19, 8, 55),
              today: DateTime(2026, 11, 19),
              width: width,
              tasks: 3,
              done: 1,
              total: '42',
              tags: const Text('Work'),
            ),
          ),
        ),
      ),
    ),
  );
}
