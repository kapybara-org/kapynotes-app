import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/sync/spaces.dart';
import 'package:kapy_notes/sync/sync_service.dart' show SyncStatus;
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/editor/note_header.dart';
import 'package:kapy_notes/ui/page_pane.dart';
import 'package:kapy_notes/ui/page_toolbar.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/save_status.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'fake_kapy_ai.dart';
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

  testWidgets('Saving and Saved do not move the week or the avatars', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    final phases = <(SavePhase, SaveNotice?)>[
      (SavePhase.rest, null),
      (SavePhase.saving, null),
      (SavePhase.saved, null),
      (SavePhase.failed, null),
      (SavePhase.rest, syncProblem(SyncStatus.idle, paused: true)),
    ];
    for (final width in [1000.0, 1200.0]) {
      for (final members in [0, 3]) {
        tester.view.physicalSize = Size(width, 300);
        int? days;
        double? avatars;
        for (final (phase, problem) in phases) {
          await tester.pumpWidget(_bar(width, members, phase, problem));
          final dayCount = find
              .byWidgetPredicate(
                (widget) =>
                    widget.key is ValueKey<String> &&
                    (widget.key! as ValueKey<String>).value.startsWith(
                      'day-strip-2026',
                    ),
              )
              .evaluate()
              .length;
          final avatarFinder = find.byKey(const ValueKey('toolbar-members'));
          final avatarX = avatarFinder.evaluate().isEmpty
              ? -1.0
              : tester.getTopLeft(avatarFinder).dx;
          days ??= dayCount;
          avatars ??= avatarX;
          expect(dayCount, days, reason: 'w=$width n=$members $phase');
          expect(avatarX, avatars, reason: 'w=$width n=$members $phase');
          expect(tester.takeException(), isNull);
        }
      }
    }
  });

  testWidgets('every notice keeps 12 clear of Kapy AI, open or shut, down to '
      'the narrowest bar and at Large text, and nothing moves for it', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    final panel = KapyAiPanelController();
    addTearDown(panel.dispose);
    final notices = <(SavePhase, SaveNotice?, String)>[
      (SavePhase.saving, null, 'Saving…'),
      (SavePhase.saved, null, 'Saved'),
      (SavePhase.failed, null, "Couldn't save"),
      for (final status in SyncStatus.values)
        if (syncProblem(status) case final problem?)
          (SavePhase.rest, problem, problem.label),
      (
        SavePhase.rest,
        syncProblem(SyncStatus.idle, paused: true)!,
        'Sync paused',
      ),
    ];
    final saved = find.byKey(const ValueKey('page-saved'));
    final ai = find.byKey(const ValueKey('page-kapy-ai'));
    final avatars = find.byKey(const ValueKey('toolbar-members'));
    for (final scale in [1.0, 1.2, 1.5]) {
      for (final width in [560.0, 700.0, 1000.0]) {
        for (final members in [0, 3]) {
          for (final open in [false, true]) {
            if (open) {
              panel.open();
            } else {
              panel.close();
            }
            tester.view.physicalSize = Size(width, 300);
            Rect? aiAt;
            double? avatarsAt;
            double? slotAt;
            for (final (phase, problem, label) in notices) {
              final reason =
                  '§label, ${scale}x, ${width.round()} wide, §members members, '
                  'panel ${open ? 'open' : 'shut'}';
              await tester.pumpWidget(
                _bar(
                  width,
                  members,
                  phase,
                  problem,
                  scale: scale,
                  panel: panel,
                ),
              );
              expect(tester.takeException(), isNull, reason: reason);
              final words = tester.getRect(
                find.descendant(of: saved, matching: find.text(label)),
              );
              final button = tester.getRect(ai);
              expect(
                button.left - words.right,
                greaterThanOrEqualTo(12),
                reason: reason,
              );
              aiAt ??= button;
              expect(button, aiAt, reason: reason);
              final slot = tester.getRect(saved).left;
              slotAt ??= slot;
              expect(slot, slotAt, reason: reason);
              if (members == 0) continue;
              avatarsAt ??= tester.getTopLeft(avatars).dx;
              expect(tester.getTopLeft(avatars).dx, avatarsAt, reason: reason);
              expect(
                tester.getRect(saved).right + 12,
                lessThanOrEqualTo(tester.getTopLeft(avatars).dx + 0.01),
                reason: '$reason: the slot goes before the faces (KAP-606)',
              );
            }
          }
        }
      }
    }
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

Widget _bar(
  double width,
  int members,
  SavePhase phase,
  SaveNotice? problem, {
  double scale = 1,
  KapyAiPanelController? panel,
}) {
  return MediaQuery(
    data: MediaQueryData(
      size: Size(width, 300),
      textScaler: TextScaler.linear(scale),
    ),
    child: MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: SizedBox(
          width: width,
          height: 300,
          child: PagePane(
            divided: true,
            child: PageToolbar(
              path: const PagePath(
                icon: KapyIcons.noteOutlined,
                root: 'My notes',
                levels: [(name: 'Work', folderId: 'work')],
              ),
              days: (compact, place) => DayStrip(
                place: place,
                compact: compact,
                today: DateTime(2026, 11, 19),
                picked: null,
                onPick: (_, _) {},
                notes: const <Note>[],
                displayTime: (at) => at,
                firstWeekday: DateTime.monday,
              ),
              listVisible: true,
              onShowList: () {},
              onOpenFolder: (_, {required behind}) {},
              noteOpen: true,
              save: (status: _Saying(phase), problem: problem, onlyHere: false),
              members: [
                for (var i = 0; i < members; i++)
                  SpaceMember(
                    userId: i == 0 ? 'me' : 'u$i',
                    email: 'u$i@example.com',
                    name: 'User $i',
                    role: SpaceRole.member,
                    joinedAt: DateTime(2026),
                    hasKey: true,
                  ),
              ],
              currentUserId: 'me',
              onShare: () {},
              assistant: KapyAiToolbarButton(
                kapyAi: FakeKapyAi(),
                controller: panel ?? KapyAiPanelController(),
                onPressed: () {},
                extent: 32,
                radius: 8,
                iconSize: 16,
                trailingGap: 0,
              ),
              onMore: (_, _) {},
            ),
          ),
        ),
      ),
    ),
  );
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
