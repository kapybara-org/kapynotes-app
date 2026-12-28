import 'dart:io';

import 'package:flutter/rendering.dart' show RenderAnimatedOpacity;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/sync/sync_service.dart' show SyncStatus;
import 'package:kapy_notes/ui/save_status.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'store_written.dart';

class _FakePaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _FakePaths(this.root);

  final Directory root;

  @override
  Future<String?> getApplicationSupportPath() async => root.path;
}

void main() {
  // Saving is reported on phones and tablets; a computer says only what is
  // wrong, which its own test below holds it to.
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  final label = find.byType(SaveStatusLabel);
  Finder says(String text) =>
      find.descendant(of: label, matching: find.text(text));

  Widget harness(SaveState state) => MaterialApp(
    theme: KapyTheme.dark(),
    home: Scaffold(
      body: Center(
        child: SaveStatusLabel(state, style: const TextStyle(fontSize: 12)),
      ),
    ),
  );

  /// Builds the label over a real store's writes, as the page has it, and
  /// takes it down before the status goes.
  Future<(LocalStore, SaveStatus)> pumpStatus(
    WidgetTester tester, {
    SaveNotice? problem,
  }) async {
    final store = LocalStore(fileName: 'unused.json');
    final status = SaveStatus(store.writes);
    addTearDown(() {
      status.dispose();
      store.dispose();
    });
    await tester.pumpWidget(
      harness((status: status, problem: problem, onlyHere: false)),
    );
    addTearDown(() => tester.pumpWidget(const SizedBox()));
    return (store, status);
  }

  /// What the label says now, or null when it says nothing.
  String? shown(WidgetTester tester) {
    final texts = find.descendant(of: label, matching: find.byType(Text));
    return texts.evaluate().isEmpty ? null : tester.widget<Text>(texts).data;
  }

  double opacity(WidgetTester tester) => tester
      .renderObject<RenderAnimatedOpacity>(
        find.descendant(of: label, matching: find.byType(AnimatedOpacity)),
      )
      .opacity
      .value;

  testWidgets('at rest it says nothing, and a write nobody typed, such as '
      'a note from another device, says nothing either', (tester) async {
    final (store, _) = await pumpStatus(tester);
    expect(shown(tester), isNull);

    store.put('notes', 'from another device');
    await tester.pump();
    expect(store.writes.value, StoreWrite.pending);
    expect(shown(tester), isNull);
    await tester.pump(const Duration(seconds: 5));
    expect(store.writes.value, StoreWrite.written);
    expect(shown(tester), isNull);
  });

  testWidgets('an edit says "Saving…" at once, "Saved" once it settles, for '
      'two seconds, then fades over 300 ms and goes', (tester) async {
    final (store, status) = await pumpStatus(tester);
    store.put('notes', 'a');
    status.edited();
    await tester.pump();
    expect(shown(tester), 'Saving…');

    // Written after 250 ms, but "Saving…" holds until a second has passed
    // with no edit.
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.writes.value, StoreWrite.written);
    expect(shown(tester), 'Saving…');
    await tester.pump(const Duration(milliseconds: 700));
    expect(shown(tester), 'Saved');
    expect(opacity(tester), 1);

    await tester.pump(const Duration(milliseconds: 1990));
    expect(shown(tester), 'Saved');
    expect(opacity(tester), 1);

    await tester.pump(const Duration(milliseconds: 10));
    expect(status.phase, SavePhase.fading);
    await tester.pump(const Duration(milliseconds: 150));
    expect(shown(tester), 'Saved');
    expect(opacity(tester), inExclusiveRange(0, 1));

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    expect(status.phase, SavePhase.rest);
    expect(shown(tester), isNull);
  });

  testWidgets('steady typing reads as one save: "Saving…" the whole time, '
      'then "Saved" once, never flipping between words', (tester) async {
    final (store, status) = await pumpStatus(tester);
    final seen = <String?>[];
    void look() {
      final now = shown(tester);
      if (seen.isEmpty || seen.last != now) seen.add(now);
    }

    look();
    var written = 0;
    store.writes.addListener(() {
      if (store.writes.value == StoreWrite.written) written++;
    });
    // Eight words of five keystrokes 150 ms apart, with a 450 ms pause after
    // each word: long enough for the store to write between words.
    for (var word = 0; word < 8; word++) {
      for (var key = 0; key < 5; key++) {
        store.put('notes', 'word $word key $key');
        status.edited();
        for (var tick = 0; tick < 15; tick++) {
          await tester.pump(const Duration(milliseconds: 10));
          look();
        }
      }
      for (var tick = 0; tick < 30; tick++) {
        await tester.pump(const Duration(milliseconds: 10));
        look();
      }
    }
    expect(written, greaterThanOrEqualTo(8));
    expect(seen, [null, 'Saving…']);

    for (var tick = 0; tick < 400; tick++) {
      await tester.pump(const Duration(milliseconds: 10));
      look();
    }
    expect(seen, [null, 'Saving…', 'Saved', null]);
  });

  testWidgets('an edit while "Saved" shows goes straight back to '
      '"Saving…"', (tester) async {
    final (store, status) = await pumpStatus(tester);
    store.put('notes', 'a');
    status.edited();
    await tester.pump(const Duration(milliseconds: 1100));
    expect(shown(tester), 'Saved');

    store.put('notes', 'ab');
    status.edited();
    await tester.pump();
    expect(shown(tester), 'Saving…');
    expect(opacity(tester), 1);
    await tester.pump(const Duration(seconds: 4));
  });

  // The screen is a phone's, an iPad's or an Android tablet's, while the
  // window may be a slice of it, as Split View's is.
  const phone = Size(1179, 2556);
  const iPad = Size(2048, 2732);
  const androidTablet = Size(2560, 1600);
  for (final (onlyHere, platform, screen, glyph) in [
    (false, TargetPlatform.iOS, phone, KapyIcons.cloudRounded),
    (false, TargetPlatform.iOS, iPad, KapyIcons.cloudRounded),
    (true, TargetPlatform.iOS, phone, KapyIcons.smartPhoneOutlined),
    (true, TargetPlatform.android, phone, KapyIcons.smartPhoneOutlined),
    (true, TargetPlatform.iOS, iPad, KapyIcons.tabletOutlined),
    (true, TargetPlatform.android, androidTablet, KapyIcons.tabletOutlined),
  ]) {
    testWidgets(
      '${onlyHere ? 'signed out' : 'signed in'} on ${platform.name} with a '
      '${screen.shortestSide ~/ 2}-wide screen, saving '
      'shows ${onlyHere ? 'the device and says "Saved on this device"' : ''
                'the cloud and says "Saved", as before'}',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        tester.view.display.size = screen;
        tester.view.display.devicePixelRatio = 2;
        // A narrow window, as in Split View, whatever the screen.
        tester.view.physicalSize = const Size(640, 1600);
        addTearDown(tester.view.reset);
        addTearDown(tester.view.display.reset);
        final semantics = tester.ensureSemantics();
        final writes = ValueNotifier(StoreWrite.written);
        final status = SaveStatus(writes);
        addTearDown(status.dispose);
        await tester.pumpWidget(
          harness((status: status, problem: null, onlyHere: onlyHere)),
        );
        addTearDown(() => tester.pumpWidget(const SizedBox()));
        Finder icon(KapyIconData data) => find.descendant(
          of: label,
          matching: find.byWidgetPredicate(
            (widget) => widget is KapyIcon && widget.icon == data,
          ),
        );

        status.edited();
        writes.value = StoreWrite.pending;
        await tester.pump();
        expect(shown(tester), 'Saving…');
        expect(icon(glyph), findsOneWidget);

        writes.value = StoreWrite.written;
        await tester.pump(const Duration(seconds: 1));
        expect(shown(tester), 'Saved');
        expect(icon(glyph), findsOneWidget);
        if (onlyHere) {
          expect(icon(KapyIcons.cloudRounded), findsNothing);
          expect(find.byTooltip('Saved on this device'), findsOneWidget);
          expect(find.bySemanticsLabel('Saved on this device'), findsOneWidget);
        } else {
          expect(find.byType(Tooltip), findsNothing);
          expect(find.bySemanticsLabel('Saved'), findsOneWidget);
          expect(find.bySemanticsLabel(RegExp('this device')), findsNothing);
        }
        await tester.pump(const Duration(seconds: 4));
        semantics.dispose();
      },
    );
  }

  for (final onlyHere in [false, true]) {
    testWidgets(
      'on a computer, ${onlyHere ? 'signed out' : 'signed in'}, saving says '
      "nothing; only what is wrong shows: \"Couldn't save\", or what keeps "
      'the note from syncing',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
        final writes = ValueNotifier(StoreWrite.written);
        final status = SaveStatus(writes);
        addTearDown(status.dispose);
        Future<void> pumpWith(SaveNotice? problem) => tester.pumpWidget(
          harness((status: status, problem: problem, onlyHere: onlyHere)),
        );
        await pumpWith(null);
        addTearDown(() => tester.pumpWidget(const SizedBox()));

        status.edited();
        writes.value = StoreWrite.pending;
        await tester.pump();
        expect(status.phase, SavePhase.saving);
        expect(shown(tester), isNull);
        writes.value = StoreWrite.written;
        await tester.pump(const Duration(seconds: 1));
        expect(status.phase, SavePhase.saved);
        expect(shown(tester), isNull);

        writes.value = StoreWrite.failed;
        await tester.pump();
        expect(shown(tester), "Couldn't save");
        writes.value = StoreWrite.written;
        await tester.pump();
        expect(shown(tester), isNull);

        await pumpWith(syncPaused);
        expect(shown(tester), 'Sync paused');
        await tester.pump(const Duration(seconds: 4));
      },
    );
  }

  testWidgets("a write the disk refuses says \"Couldn't save\" until a retry "
      'lands, then "Saved"', (tester) async {
    final writes = ValueNotifier(StoreWrite.written);
    final status = SaveStatus(writes);
    addTearDown(status.dispose);
    await tester.pumpWidget(
      harness((status: status, problem: null, onlyHere: false)),
    );
    addTearDown(() => tester.pumpWidget(const SizedBox()));

    status.edited();
    writes.value = StoreWrite.pending;
    await tester.pump();
    writes.value = StoreWrite.failed;
    await tester.pump();
    expect(shown(tester), "Couldn't save");
    expect(
      find.byTooltip(
        "Couldn't save on this device. It tries again in a few seconds.",
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: label,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is KapyIcon && widget.icon == KapyIcons.cloudOffRounded,
        ),
      ),
      findsOneWidget,
    );
    final danger = KapyTheme.dark().extension<CalcPalette>()!.dangerText;
    expect(tester.widget<Text>(says("Couldn't save")).style?.color, danger);
    expect(
      tester
          .widget<KapyIcon>(
            find.descendant(of: label, matching: find.byType(KapyIcon)),
          )
          .color,
      danger,
    );

    await tester.pump(const Duration(minutes: 1));
    status.edited();
    await tester.pump(const Duration(seconds: 5));
    expect(shown(tester), "Couldn't save");

    writes.value = StoreWrite.written;
    await tester.pump();
    expect(shown(tester), 'Saved');
    await tester.pump(const Duration(milliseconds: 2400));
    expect(shown(tester), isNull);
  });

  testWidgets('"Saved" keeps the width of "Saving…", so the icon stays put, '
      'in the quiet colour', (tester) async {
    final (store, status) = await pumpStatus(tester);
    final icon = find.descendant(of: label, matching: find.byType(KapyIcon));
    store.put('notes', 'a');
    status.edited();
    await tester.pump();
    expect(shown(tester), 'Saving…');
    final at = tester.getTopLeft(icon);
    final size = tester.getSize(label);

    await tester.pump(const Duration(seconds: 1));
    expect(shown(tester), 'Saved');
    expect(tester.getTopLeft(icon), at);
    expect(tester.getSize(label), size);
    expect(tester.widget<Text>(says('Saved')).style?.color, isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  test("the bar keeps no more room than \"Couldn't save\" takes, so the "
      'week beside it keeps its days', () {
    const style = TextStyle(fontSize: 13);
    final painter = TextPainter(
      text: const TextSpan(text: "Couldn't save", style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    addTearDown(painter.dispose);
    expect(
      SaveStatusLabel.slotWidth(style, TextScaler.noScaling),
      painter.width + 20,
    );
  });

  group('a problem in the way of sync stays until it clears', () {
    final cases = <String, (SaveNotice?, String, String)>{
      'offline': (
        syncProblem(SyncStatus.offline),
        'Offline',
        'Saved on this device. It syncs once you are back online.',
      ),
      'a server that does not answer, with the network up': (
        syncProblem(SyncStatus.unreachable),
        'Can’t sync',
        'Saved on this device. Sync can’t be reached right now, and this '
            'note syncs on its own once it can.',
      ),
      'paused for want of Pro': (
        syncProblem(SyncStatus.idle, paused: true),
        'Sync paused',
        'Saved on this device. Upgrade to Pro to sync it again.',
      ),
      'signed out by the server': (
        syncProblem(null, signInAgain: true),
        'Signed out',
        'Saved on this device. Sign in again to keep syncing.',
      ),
      'a passphrase reset elsewhere': (
        syncProblem(SyncStatus.keysChanged),
        'Not syncing',
        'Saved on this device. It syncs once you enter your new passphrase.',
      ),
      'locked': (
        syncProblem(SyncStatus.locked),
        'Not syncing',
        'Saved on this device. It syncs once you unlock your notes in '
            'Account & sync.',
      ),
      'outdated': (
        syncProblem(SyncStatus.outdated),
        'Not syncing',
        'Saved on this device. It syncs once you update Kapy Notes.',
      ),
      'sync failed': (
        syncProblem(SyncStatus.failed),
        'Sync failed',
        'Saved on this device. Open Account & sync to see what went wrong.',
      ),
    };
    for (final MapEntry(key: name, value: (problem, words, tooltip))
        in cases.entries) {
      testWidgets(name, (tester) async {
        expect(problem, isNotNull);
        final (store, status) = await pumpStatus(tester, problem: problem);
        expect(shown(tester), words);
        expect(find.byTooltip(tooltip), findsOneWidget);
        expect(
          find.descendant(
            of: label,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is KapyIcon &&
                  widget.icon == KapyIcons.cloudOffRounded,
            ),
          ),
          findsOneWidget,
        );

        // Typing and the save after it never cover it, and it never fades.
        store.put('notes', 'a');
        status.edited();
        for (var second = 0; second < 10; second++) {
          await tester.pump(const Duration(seconds: 1));
          expect(shown(tester), words);
          expect(opacity(tester), 1);
        }
      });
    }

    test('nothing is in the way while sync is idle, syncing, or checking a '
        'sign-in it will retry', () {
      for (final status in [
        null,
        SyncStatus.idle,
        SyncStatus.syncing,
        SyncStatus.signedOut,
      ]) {
        expect(syncProblem(status), isNull, reason: '$status');
      }
    });

    test('offline outranks paused, and a session the server ended outranks '
        'both', () {
      expect(syncProblem(SyncStatus.offline, paused: true)?.label, 'Offline');
      expect(
        syncProblem(SyncStatus.offline, paused: true, signInAgain: true)?.label,
        'Signed out',
      );
    });
  });

  testWidgets('a screen reader hears each change', (tester) async {
    final semantics = tester.ensureSemantics();
    final (store, status) = await pumpStatus(tester);
    store.put('notes', 'a');
    status.edited();
    await tester.pump();
    expect(
      tester.getSemantics(says('Saving…')),
      isSemantics(label: 'Saving…', isLiveRegion: true),
    );
    await tester.pump(const Duration(milliseconds: 1100));
    expect(
      tester.getSemantics(says('Saved')),
      isSemantics(label: 'Saved', isLiveRegion: true),
    );
    // Fading, it is not said again.
    await tester.pump(const Duration(milliseconds: 2050));
    expect(find.bySemanticsLabel('Saved'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    semantics.dispose();
  });

  group('the store says where its writes are', () {
    late Directory root;
    setUp(() async {
      root = await Directory.systemTemp.createTemp('kapy-store-');
      PathProviderPlatform.instance = _FakePaths(root);
    });
    tearDown(() => root.delete(recursive: true));

    test('pending until written, failed while the disk refuses, and written '
        'again once a retry lands', () async {
      final store = LocalStore(
        fileName: 'notes.json',
        retry: const Duration(milliseconds: 50),
      );
      addTearDown(store.dispose);
      await store.load();
      expect(store.writes.value, StoreWrite.written);

      store.put('a', 1);
      expect(store.writes.value, StoreWrite.pending);
      await store.flush();
      expect(store.writes.value, StoreWrite.written);

      // A directory where the write's temporary file goes makes it fail.
      final blocker = await Directory('${root.path}/notes.json.tmp').create();
      store.put('a', 2);
      await store.flush();
      expect(store.writes.value, StoreWrite.failed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(store.writes.value, StoreWrite.failed);

      // Another change while it fails leaves it failed, not pending.
      store.put('a', 3);
      expect(store.writes.value, StoreWrite.failed);

      await blocker.delete();
      await storeWritten(store);
      expect(
        await File('${root.path}/notes.json').readAsString(),
        contains('"a":3'),
      );
    });
  });

  group('Sync paused leads to Pro', () {
    Future<void> pumpPaused(
      WidgetTester tester,
      VoidCallback? onPressed,
    ) async {
      final store = LocalStore(fileName: 'unused.json');
      final status = SaveStatus(store.writes);
      addTearDown(() {
        status.dispose();
        store.dispose();
      });
      final label = SaveStatusLabel((
        status: status,
        problem: syncProblem(SyncStatus.idle, paused: true),
        onlyHere: false,
      ), style: const TextStyle(fontSize: 12));
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Center(
              child: onPressed == null
                  ? label
                  : SyncPausedAction(onPressed: onPressed, child: label),
            ),
          ),
        ),
      );
      addTearDown(() => tester.pumpWidget(const SizedBox()));
    }

    testWidgets('a tap on it opens the page that sells Pro', (tester) async {
      var opened = 0;
      await pumpPaused(tester, () => opened++);
      await tester.tap(find.text('Sync paused'));
      expect(opened, 1);
      expect(
        tester.getSemantics(find.byKey(const ValueKey('save-sync-paused'))),
        isSemantics(isButton: true),
      );
    });

    testWidgets('where nothing leads to Pro, it stays words', (tester) async {
      await pumpPaused(tester, null);
      expect(find.text('Sync paused'), findsOneWidget);
      expect(find.byKey(const ValueKey('save-sync-paused')), findsNothing);
    });

    testWidgets('no other problem is made a button', (tester) async {
      var opened = 0;
      final store = LocalStore(fileName: 'unused.json');
      final status = SaveStatus(store.writes);
      addTearDown(() {
        status.dispose();
        store.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: SyncPausedAction(
              onPressed: () => opened++,
              child: SaveStatusLabel((
                status: status,
                problem: syncProblem(SyncStatus.offline),
                onlyHere: false,
              ), style: const TextStyle(fontSize: 12)),
            ),
          ),
        ),
      );
      addTearDown(() => tester.pumpWidget(const SizedBox()));
      expect(find.byKey(const ValueKey('save-sync-paused')), findsNothing);
      await tester.tap(find.text('Offline'));
      expect(opened, 0);
    });
  });
}
