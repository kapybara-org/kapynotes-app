// The Mac's own close, minimise and zoom buttons against the window's row
// (KAP-1008, direction A): where macOS draws them, nothing of ours within 8
// of them in dark and light with the list open and hidden, and still so after
// a resize, the smallest window, full screen and Just the note, and the
// window back at its own size and place after full screen (KAP-1024). The
// page's date leading the row opens over the tabs and its month drops down
// inside the window, while the row's empty stretches still drag it. Each
// state is read off the screen, the real buttons in it, as
// build/screenshots/window-buttons-*-device.png when the run's host reads
// the window (tool/ci/mac_tests.sh), and the window's own corner radius is
// printed for the cards' corners.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/window_buttons_test.dart -d macos \
//     --dart-define=KAPYNOTES_SYNC=false \
//     --dart-define=KAPYNOTES_DEVICE_SHOTS=macos
import 'dart:io' show Platform;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart' show HugeIcon;
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/chrome_capsule.dart' show ChromeCapsule;
import 'package:kapy_notes/ui/window_drag_area.dart';
import 'package:kapy_notes/ui/window_pane.dart';
import 'package:window_manager/window_manager.dart';

import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'window-buttons-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const _buttons = MethodChannel('kapynotes/window_buttons');

/// Every word, icon, button and card edge on screen.
final _ours = find.byWidgetPredicate(
  (widget) =>
      widget is RichText ||
      widget is HugeIcon ||
      widget is RawImage ||
      widget is WindowPane ||
      widget is ChromeCapsule,
);

/// Where [box] shows on screen, inside every clip above it; null where none
/// of it shows.
Rect? _shown(RenderBox box) {
  var rect = MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
  RenderObject child = box;
  for (var parent = box.parent; parent != null; parent = parent.parent) {
    final clip = parent.describeApproximatePaintClip(child);
    if (clip != null) {
      rect = rect.intersect(
        MatrixUtils.transformRect(parent.getTransformTo(null), clip),
      );
      if (rect.isEmpty) return null;
    }
    child = parent;
  }
  return rect;
}

void main() {
  offlineBinding();

  testWidgets('the window buttons keep their place and 8 clear of the row, '
      'and the date opens over the tabs', (tester) async {
    // ignore: avoid_print
    print('BUTTONS macOS ${Platform.operatingSystemVersion}');
    await windowManager.ensureInitialized();
    // As lib/main.dart has it: no title bar, the content the whole window.
    await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store)..load();
    final shortcuts = ShortcutPrefs(store)..load();
    await notes.load();
    notes.create(body: 'Book ideas\nPiranesi, The Overstory');
    notes.create(
      body: 'Lisbon trip budget\nflights = 412 eur\nhotel = 896 eur',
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

    Future<void> settle() async {
      await tester.pumpAndSettle();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
    }

    Future<Map<String, Object?>> frames() async =>
        (await _buttons.invokeMapMethod<String, Object?>('debugFrames'))!;

    // Every check goes on past a failure, so one run shows every state;
    // the test fails at its end with all of them.
    final failures = <String>[];
    Future<void> soft(String where, Future<void> Function() body) async {
      try {
        await body();
      } on Object catch (failure) {
        failures.add('$where: $failure');
        // ignore: avoid_print
        print('BUTTONS FAILED $where: $failure');
      }
    }

    // Inside the runner's 1024 × 677 work area, so no shot is cut.
    Future<void> bounds(Size size, {Offset at = const Offset(8, 36)}) async {
      final asked = at & size;
      await windowManager.setBounds(asked);
      await settle();
      final got = await windowManager.getBounds();
      final content = (await frames())['size']! as List<Object?>;
      // ignore: avoid_print
      print('BUTTONS bounds asked $asked, got $got, content $content');
      await soft('bounds $size', () async {
        expect(got.size.width, moreOrLessEquals(size.width, epsilon: 1));
        expect(got.size.height, moreOrLessEquals(size.height, epsilon: 1));
        expect(
          (content[1]! as num).toDouble(),
          moreOrLessEquals(got.size.height, epsilon: 1),
          reason: 'a title bar above the content',
        );
      });
    }

    await bounds(const Size(1000, 660));

    Future<void> shot(String name) async {
      await settle();
      await screenshot('window-buttons-$name');
      if (!hostReadsScreens) return;
      try {
        await deviceShot('window-buttons-$name');
      } on StateError catch (error) {
        // ignore: avoid_print
        print('BUTTONS no window shot for $name: ${error.message}');
      }
    }

    /// The buttons at 25 in and on the row's middle line, 32 down at this
    /// text size, and nothing of ours within 8 of them.
    Future<void> checkNow(String where) async {
      await settle();
      final read = await frames();
      final buttons = [
        for (final frame in read['buttons']! as List<Object?>)
          (frame! as List<Object?>).cast<num>(),
      ];
      // ignore: avoid_print
      print(
        'BUTTONS $where: $buttons, corner ${read['corner']}, '
        'size ${read['size']}, toolbar ${read['toolbar']}, '
        'full screen ${read['fullScreen']}',
      );
      expect(buttons, hasLength(3), reason: where);
      if (read['fullScreen'] == true) return;
      for (final button in buttons) {
        expect(button[4], 1, reason: '$where: a button is hidden');
      }
      final close = buttons.first;
      expect(close[0], moreOrLessEquals(25, epsilon: 0.5), reason: where);
      expect(
        close[1] + close[3] / 2,
        moreOrLessEquals(WindowChrome.rowMiddle.value, epsilon: 0.5),
        reason: '$where: off the row\'s middle line',
      );
      // 32 down at this text size: 25 above the 14 pt light, whatever the
      // height of the frame AppKit gives the button round it.
      expect(
        close[1] + close[3] / 2,
        moreOrLessEquals(WindowChrome.buttonsMiddle, epsilon: 0.5),
        reason: where,
      );
      var clear = Rect.zero;
      for (final button in buttons) {
        final rect = Rect.fromLTWH(
          button[0].toDouble(),
          button[1].toDouble(),
          button[2].toDouble(),
          button[3].toDouble(),
        );
        clear = clear == Rect.zero ? rect : clear.expandToInclude(rect);
      }
      clear = clear.inflate(8);
      var looked = 0;
      for (final element in _ours.evaluate()) {
        final box = element.renderObject;
        if (box is! RenderBox || !box.attached || !box.hasSize) continue;
        if (box.size.isEmpty) continue;
        final rect = _shown(box);
        if (rect == null) continue;
        looked++;
        expect(
          rect.overlaps(clear),
          isFalse,
          reason:
              '$where: ${switch (element.widget) {
                final RichText words => words.text.toPlainText(),
                final other => other.toStringShort(),
              }} at $rect within 8 of the buttons at $clear',
        );
      }
      expect(looked, greaterThan(10), reason: where);
    }

    Future<void> check(String where) => soft(where, () => checkNow(where));

    Future<void> listShown(bool shown) async {
      if (prefs.sidebarVisible != shown) {
        prefs.toggleSidebar();
        await settle();
      }
    }

    for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
      prefs.appearance = mode;
      for (final shown in [true, false]) {
        await listShown(shown);
        await check('${mode.name}, list ${shown ? 'open' : 'hidden'}');
        await shot('${mode.name}-${shown ? 'open' : 'hidden'}');
      }
    }

    prefs.appearance = AppearanceMode.dark;
    await listShown(true);
    await check('dark again');

    // The date opens over the tabs, short of the right end, and its month
    // drops down from it inside the window.
    await soft('the date', () async {
      await tester.tap(find.byKey(const ValueKey('day-strip-date')));
      await settle();
      final navigator = tester.getRect(
        find.byKey(const ValueKey('day-navigator')),
      );
      final actions = tester.getRect(
        find.byKey(const ValueKey('page-actions')),
      );
      expect(navigator.right, lessThanOrEqualTo(actions.left));
      expect(navigator.left, greaterThan(WindowChrome.buttonsEnd + 8));
      await shot('date-open');
      await tester.tap(find.byKey(const ValueKey('day-strip-month')));
      await settle();
      final month = tester.getRect(find.byKey(const ValueKey('day-month')));
      final window = tester.getRect(find.byType(KapyNotesApp));
      expect(window.contains(month.topLeft), isTrue, reason: '$month');
      expect(window.contains(month.bottomRight - const Offset(1, 1)), isTrue);
      expect(month.top, greaterThan(navigator.bottom));
      await shot('date-month');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle();
      await tester.tapAt(
        tester.getCenter(find.byKey(const ValueKey('page-pane'))),
      );
      await settle();
      expect(find.byKey(const ValueKey('day-navigator')), findsNothing);
    });

    // The row's empty stretches drag the window: between the date and the
    // tabs, past the tabs, and over the list past the date.
    await soft('the row drags', () async {
      final actions = tester.getRect(
        find.byKey(const ValueKey('page-actions')),
      );
      final drags = {
        for (final element
            in find
                .descendant(
                  of: find.byType(WindowDragArea),
                  matching: find.byType(Listener),
                )
                .evaluate())
          element.renderObject,
      };
      expect(drags, isNotEmpty);
      final date = tester.getRect(
        find
            .ancestor(
              of: find.byKey(const ValueKey('day-strip-date')),
              matching: find.byType(ChromeCapsule),
            )
            .first,
      );
      final row = WindowChrome.rowMiddle.value;
      final tabs = tester.getRect(find.byKey(const ValueKey('note-tabs-new')));
      for (final point in [
        Offset(tabs.right + 40, row),
        Offset((tabs.right + actions.left) / 2, row),
        Offset(date.right + 4, row),
      ]) {
        final result = HitTestResult();
        WidgetsBinding.instance.hitTestInView(
          result,
          point,
          tester.view.viewId,
        );
        expect(
          result.path.any((entry) => drags.contains(entry.target)),
          isTrue,
          reason: 'the row does not drag the window at $point',
        );
      }
    });

    // A resize, the smallest window, and back.
    await bounds(const Size(900, 600));
    await check('after a resize');
    await bounds(LayoutPrefs.minimumWindowSize);
    await check('the smallest window');
    await shot('smallest');
    await listShown(false);
    await check('the smallest window, list hidden');
    await listShown(true);
    await bounds(const Size(1000, 660));
    await check('back from the smallest window');

    // Full screen, where macOS shows its buttons in the menu bar, and back
    // at the size and place the window had (KAP-1024): twice with the list
    // open, and once hidden in another frame. Each step of it and each frame
    // set meanwhile is printed, with who set it.
    var logged = 0;
    //
    // GitHub's Macs have one screen: a screen unplugged, rearranged or made
    // smaller under full screen is played by moving the kept frame off
    // every screen, or making it larger than the screen. The window then
    // comes back whole on the screen, at its own size where it fits.
    Future<void> fullScreenRound(
      String where, {
      Size? size,
      double movedBy = 0,
      Size? keptAs,
    }) async {
      if (size != null) await bounds(size, at: const Offset(120, 48));
      final before = await windowManager.getBounds();
      await windowManager.setFullScreen(true);
      await Future<void>.delayed(const Duration(seconds: 2));
      await check('full screen, $where');
      final moved = movedBy != 0 || keptAs != null;
      if (moved) {
        final ok = await _buttons.invokeMethod<bool>('debugMoveKeptFrame', [
          movedBy,
          if (keptAs != null) ...[keptAs.width, keptAs.height],
        ]);
        await soft('moving the kept frame, $where', () async {
          expect(ok, isTrue);
        });
      }
      await windowManager.setFullScreen(false);
      final leaving = await windowManager.getBounds();
      await Future<void>.delayed(const Duration(seconds: 2));
      await settle();
      final after = await windowManager.getBounds();
      final read = await frames();
      final log = read['fullScreenLog']! as List<Object?>;
      final visible = [
        for (final edge in read['visible']! as List<Object?>)
          (edge! as num).toDouble(),
      ];
      // ignore: avoid_print
      print(
        'BUTTONS full screen, $where: before $before, leaving $leaving, '
        'after $after, the screen\'s visible part $visible\n  '
        '${log.skip(logged).join('\n  ')}',
      );
      logged = log.length;
      await soft('back from full screen, $where', () async {
        if (!moved) {
          for (final (got, wanted) in [
            (after.left, before.left),
            (after.top, before.top),
            (after.width, before.width),
            (after.height, before.height),
          ]) {
            expect(got, moreOrLessEquals(wanted, epsilon: 1), reason: '$after');
          }
          return;
        }
        final area = Rect.fromLTWH(
          visible[0],
          visible[1],
          visible[2],
          visible[3],
        );
        final kept = keptAs ?? before.size;
        expect(
          after.width,
          moreOrLessEquals(
            kept.width < area.width ? kept.width : area.width,
            epsilon: 1,
          ),
          reason: '$after in $area',
        );
        expect(
          after.height,
          moreOrLessEquals(
            kept.height < area.height ? kept.height : area.height,
            epsilon: 1,
          ),
          reason: '$after in $area',
        );
        expect(
          area.inflate(1).contains(after.topLeft) &&
              area.inflate(1).contains(after.bottomRight),
          isTrue,
          reason: '$after whole in $area',
        );
      });
      await check('back from full screen, $where');
    }

    await fullScreenRound('list open');
    await fullScreenRound('list open, a second time');
    await listShown(false);
    await fullScreenRound('list hidden', size: const Size(860, 600));
    await listShown(true);
    await bounds(const Size(1000, 660));
    await fullScreenRound('its screen gone', movedBy: 5000);
    await fullScreenRound(
      'kept larger than the screen',
      keptAs: const Size(1400, 900),
    );
    await bounds(const Size(1000, 660));

    // Just the note, with its keys, and back.
    Future<void> keys() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    }

    await keys();
    await settle();
    await soft('Just the note', () async {
      expect(prefs.justTheNote, isTrue);
    });
    // ignore: avoid_print
    print('BUTTONS only the note: ${(await frames())['buttons']}');
    await shot('just-the-note');
    // Where the close button is, and how clear, as the row comes back:
    // [x, y, width, height, shown, alpha, alpha on screen].
    await keys();
    final clock = Stopwatch()..start();
    while (clock.elapsedMilliseconds < 400) {
      final close = ((await frames())['buttons']! as List<Object?>).first;
      // ignore: avoid_print
      print('BUTTONS row back +${clock.elapsedMilliseconds} ms: $close');
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    await settle();
    await soft('back from Just the note', () async {
      expect(prefs.justTheNote, isFalse);
    });
    await check('back from Just the note');
    await shot('back');
    expect(failures, isEmpty, reason: failures.join('\n'));
  });
}
