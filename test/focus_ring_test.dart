import 'dart:ui' show ImageByteFormat;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/draw/drawing_canvas.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/focus_ring.dart';
import 'package:kapy_notes/ui/note_tabs.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:kapy_notes/ui/empty_state.dart' show showListWords;
import 'package:material_ui/material_ui.dart';

import 'kapy_icon_finder.dart';
import 'test_fonts.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'focus-ring-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

const _wide = Size(1500, 800);
final _ring = find.byKey(const ValueKey('focus-ring'));

Future<void> _pump(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.linux,
  Size size = _wide,
  bool listShown = true,
  bool increaseContrast = false,
  bool tasks = false,
  bool notebooks = false,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('kapynotes/window_material'),
        (call) async => false,
      );
  final store = _Store();
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  if (increaseContrast) store.data['increaseContrast.v1'] = true;
  final notes = NotesStore(store, now: () => DateTime(2026, 11, 26, 10));
  TaskLibrary? library;
  await tester.runAsync(() async {
    await notes.load();
    notes.create(body: 'Groceries\nMilk');
    notes.create(body: 'Lisbon trip\n☐ Book flights');
    if (!tasks) return;
    notes.create(body: 'Kitchen\n☐ Call the installer\n☐ Pick the tiles');
    library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
    );
    await library!.load();
    await library!.reconcileNow();
  });
  final folders = notebooks ? FolderStore(store) : null;
  folders?.create('Work');
  folders?.create('Home');
  final prefs = LayoutPrefs(store)..load();
  if (prefs.sidebarVisible != listShown) prefs.toggleSidebar();
  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: prefs,
      shortcuts: ShortcutPrefs(store)..load(),
      tasks: library,
      folders: folders,
    ),
  );
  await tester.pumpAndSettle();
}

/// What keeps [node] out of sight, or null when it can be seen where it is.
String? _unseen(WidgetTester tester, FocusNode node) {
  final box = node.context?.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return 'not laid out';
  var visible = node.rect;
  if (visible.width < 1 || visible.height < 1) return 'no size';
  final window = Offset.zero & tester.view.physicalSize;
  if (!visible.overlaps(window)) return 'off the window';
  RenderObject child = box;
  for (var parent = box.parent; parent != null; parent = parent.parent) {
    if (parent is RenderOffstage && parent.offstage) return 'offstage';
    if (parent is RenderOpacity && parent.opacity == 0) return 'faded out';
    if (parent is RenderAnimatedOpacity && parent.opacity.value == 0) {
      return 'faded out';
    }
    final clip = parent.describeApproximatePaintClip(child);
    if (clip != null) {
      visible = visible.intersect(
        MatrixUtils.transformRect(parent.getTransformTo(null), clip),
      );
      if (visible.width < 1 || visible.height < 1) return 'clipped away';
    }
    child = parent;
  }
  final hit = HitTestResult();
  RendererBinding.instance.hitTestInView(
    hit,
    visible.center,
    tester.view.viewId,
  );
  if (!hit.path.any((entry) => entry.target == box)) return 'under something';
  return null;
}

/// The ring's stroke as painted now, or null when there is none.
(RRect, Paint)? _painted(WidgetTester tester) {
  final canvas = TestRecordingCanvas();
  tester
      .renderObject(_ring)
      .paint(TestRecordingPaintingContext(canvas), Offset.zero);
  final strokes = [
    for (final call in canvas.invocations)
      if (call.invocation.memberName == #drawRRect)
        (
          call.invocation.positionalArguments[0] as RRect,
          call.invocation.positionalArguments[1] as Paint,
        ),
  ];
  expect(strokes.length, lessThan(2), reason: 'one ring at a time');
  return strokes.firstOrNull;
}

/// Whether [node] is a text field's, which the ring leaves to its own edge.
bool _inField(FocusNode node) =>
    node.context?.findAncestorStateOfType<EditableTextState>() != null;

/// Checks the ring is drawn around [node], or the part of it a
/// [FocusRingTarget] picks out, and only just around it, in the theme's focus
/// ring colour.
void _expectRinged(WidgetTester tester, FocusNode node, {double width = 2}) {
  final ring = _painted(tester);
  expect(ring, isNotNull, reason: 'no ring around ${_name(node)}');
  final (rrect, paint) = ring!;
  final colour = Theme.of(
    tester.element(_ring),
  ).extension<CalcPalette>()!.focusRing;
  expect(paint.color, isSameColorAs(colour));
  expect(paint.style, PaintingStyle.stroke);
  expect(paint.strokeWidth, width);
  final part = find.descendant(
    of: find.byElementPredicate((element) => element == node.context),
    matching: find.byType(FocusRingTarget),
  );
  final marked = part.evaluate().isEmpty
      ? node.rect
      : tester.getRect(part.first);
  final window = Offset.zero & tester.view.physicalSize;
  final shown = marked.intersect(window);
  final outside = rrect.outerRect.inflate(width / 2);
  expect(
    outside.contains(shown.topLeft) &&
        outside.contains(shown.bottomRight - const Offset(0.5, 0.5)),
    isTrue,
    reason: 'the ring ${rrect.outerRect} leaves out ${_name(node)} at $shown',
  );
  expect(
    marked.inflate(6).contains(rrect.outerRect.topLeft) &&
        marked.inflate(6).contains(rrect.outerRect.bottomRight),
    isTrue,
    reason: 'the ring ${rrect.outerRect} stands off ${_name(node)} at $marked',
  );
}

Future<void> _bare(
  WidgetTester tester,
  Widget body, {
  TargetPlatform platform = TargetPlatform.linux,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(800, 800);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      builder: (context, child) => FocusRing(child: child!),
      home: Scaffold(body: body),
    ),
  );
}

Future<void> _awayAndBack(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  await tester.pump();
  expect(_painted(tester), isNull, reason: 'a ring while the app is away');
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pump();
}

String _name(FocusNode node) {
  final context = node.context;
  if (context == null) return '$node';
  final words = <String>[];
  void read(Element element) {
    final widget = element.widget;
    if (widget is Semantics && (widget.properties.label ?? '').isNotEmpty) {
      words.add(widget.properties.label!);
    } else if (widget is Text && (widget.data ?? '').isNotEmpty) {
      words.add(widget.data!);
    }
    if (words.isEmpty) element.visitChildElements(read);
  }

  (context as Element).visitChildElements(read);
  return words.isEmpty ? '${context.widget.runtimeType}' : words.first;
}

Future<void> _press(WidgetTester tester, {bool back = false}) async {
  if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

/// Presses Tab, or Shift+Tab, until focus comes back round to the first stop,
/// checking on the way that each stop is in sight with the ring around it, or
/// with none when it is a surface for writing or drawing, and returns the
/// stops in the order they were reached.
Future<List<FocusNode>> _round(
  WidgetTester tester, {
  bool back = false,
  double width = 2,
}) async {
  final stops = <FocusNode>[];
  for (var i = 0; i < 80; i++) {
    await _press(tester, back: back);
    final node = FocusManager.instance.primaryFocus!;
    if (stops.contains(node)) {
      expect(
        node,
        stops.first,
        reason:
            'Tab went from ${_name(stops.last)} back to ${_name(node)}, '
            'never to ${_name(stops.first)}',
      );
      return stops;
    }
    expect(_unseen(tester, node), isNull, reason: _name(node));
    if (node is NoRingFocusNode || _inField(node)) {
      expect(_painted(tester), isNull, reason: 'a ring around ${_name(node)}');
    } else {
      _expectRinged(tester, node, width: width);
    }
    stops.add(node);
  }
  fail('Tab never came back round');
}

/// Whether [node] belongs to the notes list.
bool _inList(FocusNode node) {
  var inside = false;
  (node.context as Element?)?.visitAncestorElements((element) {
    inside = element.widget is Sidebar;
    return !inside;
  });
  return inside;
}

/// How many separate runs of stops [inside] picks out, going round.
int _runs(List<FocusNode> stops, bool Function(FocusNode) inside) {
  var runs = 0;
  for (var i = 0; i < stops.length; i++) {
    if (inside(stops[i]) && !inside(stops[(i - 1) % stops.length])) runs++;
  }
  return runs;
}

void main() {
  setUpAll(loadTestFonts);

  for (final platform in [
    TargetPlatform.linux,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    for (final listShown in [true, false]) {
      testWidgets(
        '${platform.name}, notes list ${listShown ? 'shown' : 'hidden'}: Tab '
        'takes the rail, then the row left to right, the tabs first, then the '
        "note, then the bar at the page's foot, each "
        'in sight with the ring around it but the note, which has its caret, '
        'and Shift+Tab goes back the same way',
        (tester) async {
          await _pump(tester, platform: platform, listShown: listShown);
          final stops = await _round(tester);

          final rail = tester.getRect(find.byType(SpacesRail));
          bool onRail(FocusNode node) => rail.contains(node.rect.center);
          final bar = tester.getRect(
            find.byKey(const ValueKey('kapy-page-bar')),
          );
          expect(
            bar.contains(stops.first.rect.center),
            isTrue,
            reason: "the bar at the page's foot comes after the note",
          );
          final railStops = stops.skip(1).takeWhile(onRail).toList();
          expect(railStops.length, greaterThanOrEqualTo(3));
          expect(_runs(stops, onRail), 1, reason: 'the rail in one go');
          for (var i = 1; i < railStops.length; i++) {
            expect(
              railStops[i].rect.top,
              greaterThan(railStops[i - 1].rect.top),
            );
          }

          final note = tester.getRect(find.byType(NoteEditor));
          expect(note.contains(stops.last.rect.center), isTrue);
          expect(stops.last, isA<NoRingFocusNode>());
          final listStops = stops
              .skip(1 + railStops.length)
              .takeWhile(_inList)
              .toList();
          expect(
            _runs(stops, _inList),
            listShown ? 1 : 0,
            reason: 'the list in one go, after the rail',
          );
          final row = tester.getRect(
            find.byKey(const ValueKey('page-toolbar')),
          );
          final tabRow = tester.getRect(find.byType(NoteTabRow));
          bool onTabs(FocusNode node) => tabRow.contains(node.rect.center);
          final inRow = stops.sublist(
            1 + railStops.length + listStops.length,
            stops.length - 1,
          );
          expect(inRow.where(onTabs), isNotEmpty, reason: 'the open tab');
          expect(
            find.byType(DayNavigator),
            findsOneWidget,
            reason: 'the date, one stop',
          );
          for (var i = 0; i < inRow.length; i++) {
            expect(
              row.contains(inRow[i].rect.center),
              isTrue,
              reason: '${_name(inRow[i])} in the row',
            );
            if (i > 0) {
              expect(
                inRow[i].rect.left,
                greaterThan(inRow[i - 1].rect.left),
                reason: '${_name(inRow[i])} after ${_name(inRow[i - 1])}',
              );
            }
          }

          final back = await _round(tester, back: true);
          expect(back, stops.reversed.toList());
        },
      );
    }
  }

  testWidgets('a click puts the ring away, typing leaves it away, and the next '
      'Tab brings it back', (tester) async {
    await _pump(tester);
    await _press(tester);
    expect(_painted(tester), isNotNull);

    final click = await tester.startGesture(
      tester.getCenter(find.byType(NoteEditor)),
      kind: PointerDeviceKind.mouse,
    );
    await click.up();
    await tester.pumpAndSettle();
    expect(_painted(tester), isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pumpAndSettle();
    expect(_painted(tester), isNull);

    await _press(tester);
    _expectRinged(tester, FocusManager.instance.primaryFocus!);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('on ${platform.name}, only Tab and Shift+Tab bring the ring, '
        'never a touch or the on-screen keyboard', (tester) async {
      final first = FocusNode();
      final second = FocusNode();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      await _bare(
        tester,
        platform: platform,
        Column(
          children: [
            TextField(focusNode: first, textInputAction: TextInputAction.next),
            TextField(focusNode: second),
            TextButton(onPressed: () {}, child: const Text('Done')),
          ],
        ),
      );
      await tester.tap(find.byType(TextField).first);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      expect(second.hasPrimaryFocus, isTrue);
      expect(
        _painted(tester),
        isNull,
        reason: 'a ring from the screen keyboard',
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(_name(FocusManager.instance.primaryFocus!), 'Done');
      _expectRinged(tester, FocusManager.instance.primaryFocus!);

      await _press(tester, back: true);
      expect(second.hasPrimaryFocus, isTrue);
      expect(_painted(tester), isNull, reason: 'a ring around a field');

      await tester.tap(find.byType(TextField).first);
      await tester.pump();
      expect(_painted(tester), isNull, reason: 'a ring after a touch');
    });
  }

  testWidgets('a press on nothing puts the ring away', (tester) async {
    await _bare(
      tester,
      Center(
        child: TextButton(onPressed: () {}, child: const Text('Only')),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final node = FocusManager.instance.primaryFocus;
    expect(_painted(tester), isNotNull);

    await tester.tapAt(const Offset(40, 40));
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, node);
    expect(_painted(tester), isNull);
  });

  testWidgets('a control its list scrolls out of sight takes its ring along, '
      'and one partly out is cut at the edge', (tester) async {
    final list = ScrollController();
    addTearDown(list.dispose);
    await _bare(
      tester,
      Column(
        children: [
          const SizedBox(height: 300),
          Expanded(
            child: ListView(
              controller: list,
              children: [
                for (var i = 0; i < 30; i++)
                  SizedBox(
                    height: 48,
                    child: TextButton(onPressed: () {}, child: Text('Row $i')),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_painted(tester), isNotNull);

    list.jumpTo(24);
    await tester.pump();
    expect(
      tester.renderObject(_ring),
      paints
        ..clipRect(rect: const Rect.fromLTRB(-4, 296, 804, 804))
        ..rrect(),
    );

    list.jumpTo(120);
    await tester.pump();
    expect(find.text('Row 0', skipOffstage: false), findsOneWidget);
    expect(_painted(tester), isNull);
  });

  for (final dark in [false, true]) {
    testWidgets(
      'a plain text field in the app theme shows its grey edge and no ring, '
      'whether a key or a tap focused it, in ${dark ? 'dark' : 'light'}',
      (tester) async {
        final theme = dark ? KapyTheme.dark() : KapyTheme.light();
        final shot = GlobalKey();
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(800, 800);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          RepaintBoundary(
            key: shot,
            child: MaterialApp(
              theme: theme,
              builder: (context, child) => FocusRing(child: child!),
              home: const Scaffold(
                body: Padding(
                  padding: EdgeInsets.all(40),
                  child: SizedBox(width: 300, child: TextField()),
                ),
              ),
            ),
          ),
        );
        final palette = theme.extension<CalcPalette>()!;
        final field = tester.getRect(find.byType(TextField));

        Future<(int, int)> marks() async {
          final image = (await tester.runAsync(
            () =>
                (shot.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage(),
          ))!;
          final bytes = (await tester.runAsync(
            () => image.toByteData(format: ImageByteFormat.rawRgba),
          ))!;
          int pixel(double x) {
            final at = (field.center.dy.floor() * image.width + x.floor()) * 4;
            return Color.fromARGB(
              bytes.getUint8(at + 3),
              bytes.getUint8(at),
              bytes.getUint8(at + 1),
              bytes.getUint8(at + 2),
            ).toARGB32();
          }

          return (
            pixel(field.left - FocusRing.gap - 1),
            pixel(field.left.ceilToDouble()),
          );
        }

        bool grey(int argb) {
          final colour = Color(argb);
          return (colour.r - colour.g).abs() < 0.01 &&
              (colour.g - colour.b).abs() < 0.01;
        }

        final (rest, _) = await marks();
        for (final (how, focus) in [
          (
            'a key',
            () async {
              await tester.sendKeyEvent(LogicalKeyboardKey.tab);
              await tester.pumpAndSettle();
            },
          ),
          (
            'a tap',
            () async {
              await tester.tapAt(const Offset(780, 780));
              await tester.pumpAndSettle();
              await tester.tap(find.byType(TextField));
              await tester.pumpAndSettle();
            },
          ),
        ]) {
          await focus();
          final (ring, edge) = await marks();
          expect(ring, rest, reason: '$how: no ring');
          expect(
            edge,
            isNot(palette.controlBackground.toARGB32()),
            reason: '$how: the field shows its edge',
          );
          expect(grey(edge), isTrue, reason: '$how: a grey edge, never orange');
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }

  testWidgets('leaving the app and coming back brings a ring back only where '
      'there was one', (tester) async {
    FocusManager.instance.listenToApplicationLifecycleChangesIfSupported();
    await _bare(
      tester,
      Column(
        children: [
          const SizedBox(width: 300, child: TextField()),
          TextButton(onPressed: () {}, child: const Text('Next')),
        ],
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.metaLeft);
    await _awayAndBack(tester);
    expect(_painted(tester), isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_painted(tester), isNotNull);
    await _awayAndBack(tester);
    expect(_painted(tester), isNotNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('on the rail the ring goes round the square of a space, its '
      'icon inside', (tester) async {
    await _pump(tester);
    final notes = find.byKey(const ValueKey('rail-notes'));
    final tile = tester.getRect(
      find.descendant(of: notes, matching: find.byType(AnimatedContainer)),
    );
    expect(tile.size, const Size.square(SpacesRail.itemExtent));
    for (var i = 0; i < 20; i++) {
      await _press(tester);
      if (FocusManager.instance.primaryFocus!.rect.contains(tile.center)) break;
    }
    final (ring, paint) = _painted(tester)!;
    expect(
      ring.outerRect,
      rectMoreOrLessEquals(tile.inflate(FocusRing.gap + paint.strokeWidth / 2)),
    );
    expect(ring.tlRadius, Radius.circular(AppRadii.control + FocusRing.gap));
    final icon = tester.getRect(
      find.descendant(
        of: notes,
        matching: findKapyIcon(KapyIcons.noteOutlined),
      ),
    );
    expect(ring.outerRect.contains(icon.topLeft), isTrue);
    expect(ring.outerRect.contains(icon.bottomRight), isTrue);
  });

  testWidgets('in a drawing, Tab takes the canvas with no ring around it, and '
      'each other stop in sight with the ring', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('rail-drawings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-new')));
    await tester.pumpAndSettle();
    final stops = await _round(tester);
    final canvas = tester.getRect(find.byType(DrawingCanvas));
    expect(
      stops.whereType<NoRingFocusNode>().where(
        (node) => canvas.contains(node.rect.center),
      ),
      isNotEmpty,
      reason: 'Tab never reached the canvas',
    );
  });

  testWidgets('with the notes list open over the note in a narrow window, Tab '
      'keeps to what is in sight', (tester) async {
    await _pump(tester, size: const Size(600, 640));
    await tester.tap(find.bySemanticsLabel(RegExp('^$showListWords')).first);
    await tester.pumpAndSettle();
    final stops = await _round(tester);
    final note = tester.getRect(find.byType(NoteEditor));
    expect(
      stops.where((node) => note.contains(node.rect.center) && !_inList(node)),
      isEmpty,
    );
  });

  testWidgets('Settings takes its categories in one go, then the pane, and '
      'comes back round to them', (tester) async {
    await _pump(tester);
    await tester.tap(find.bySemanticsLabel('Settings').first);
    await tester.pumpAndSettle();
    final stops = await _round(tester);
    final categories = tester.getRect(
      find
          .ancestor(
            of: find.byKey(const ValueKey('settings-section-voice')),
            matching: find.byType(FocusTraversalGroup),
          )
          .first,
    );
    expect(_runs(stops, (node) => categories.contains(node.rect.center)), 1);
  });

  for (final size in [_wide, const Size(400, 640)]) {
    testWidgets('${size.width.toInt()} wide, in Tasks the list takes the keys '
        'with no ring round it or over the open task, and Tab goes on with '
        'its ring', (tester) async {
      await _pump(tester, size: size, tasks: true);
      await tester.tap(find.byKey(const ValueKey('rail-tasks')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop choosing'));
      await tester.pumpAndSettle();
      // At 400 the open task takes the page (KAP-1076), and the keys go
      // with it.
      final taken = size.width < 500;
      final holds = taken ? 'task-page' : 'tasks-list';
      await tester.tap(find.text('Call the installer').last);
      await tester.pumpAndSettle();
      final list = FocusManager.instance.primaryFocus!;
      expect(list.debugLabel, holds);
      expect(find.bySemanticsLabel(RegExp('Call the installer')), findsWidgets);

      // The arrows choose the open task, ↵ changes its words in place and
      // esc gives the keys back to the list, then closes the task. Where
      // the task takes the page, the arrows choose it there and esc goes
      // back to the list.
      for (final (key, holder) in [
        if (taken) ...[
          (LogicalKeyboardKey.arrowDown, 'task-page'),
          (LogicalKeyboardKey.arrowUp, 'task-page'),
          (LogicalKeyboardKey.escape, 'tasks-list'),
        ] else ...[
          (LogicalKeyboardKey.arrowDown, 'tasks-list'),
          (LogicalKeyboardKey.enter, 'Task words'),
          (LogicalKeyboardKey.escape, 'tasks-list'),
          (LogicalKeyboardKey.arrowUp, 'tasks-list'),
          (LogicalKeyboardKey.escape, 'tasks-list'),
        ],
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          holder,
          reason: key.keyLabel,
        );
        expect(
          _painted(tester),
          isNull,
          reason: 'a ring after ${key.keyLabel}',
        );
      }

      // A click opens a task with no mark on its row; the arrows put one
      // on the row they move to, while the list holds the keys.
      Iterable<BoxDecoration> marks() => tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .where(
            (decoration) =>
                (decoration.border as Border?)?.top.color ==
                tester.element(_ring).palette.focusRing,
          );
      expect(
        find.byKey(const ValueKey('task-page-pane')),
        findsNothing,
        reason: 'esc closed the task',
      );
      await tester.tap(find.text('Pick the tiles').last);
      await tester.pumpAndSettle();
      expect(marks(), isEmpty, reason: 'a mark after a click');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      // Taking the page, the task the arrows chose shows, the list under it.
      expect(
        marks(),
        hasLength(taken ? 0 : 1),
        reason: 'no mark on the chosen row',
      );
      expect(_painted(tester), isNull);
      final holder = FocusManager.instance.primaryFocus!;
      expect(holder.debugLabel, holds);

      await _press(tester);
      expect(FocusManager.instance.primaryFocus, isNot(holder));
      final next = FocusManager.instance.primaryFocus!;
      expect(_unseen(tester, next), isNull, reason: _name(next));
      if (!_inField(next)) _expectRinged(tester, next);
    });
  }

  testWidgets('the Notebooks tree takes Tab with no ring round it, its chosen '
      'row marked instead, and a click on a row puts the mark away', (
    tester,
  ) async {
    await _pump(tester, notebooks: true);
    await tester.tap(find.byKey(const ValueKey('rail-notebooks')));
    await tester.pumpAndSettle();
    final tree = find.byKey(const ValueKey('notebooks-tree'));
    Iterable<Border> marks() => tester
        .widgetList<Container>(
          find.descendant(of: tree, matching: find.byType(Container)),
        )
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((decoration) => decoration.border)
        .whereType<Border>()
        .where(
          (border) =>
              border.top.color == tester.element(tree).palette.focusRing,
        );
    for (
      var i = 0;
      i < 60 && FocusManager.instance.primaryFocus?.debugLabel != 'Notebooks';
      i++
    ) {
      await _press(tester);
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Notebooks');
    expect(_painted(tester), isNull, reason: 'a ring round the tree');
    expect(marks(), hasLength(1), reason: 'the chosen row is marked');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_painted(tester), isNull);
    expect(marks(), hasLength(1));

    await tester.tap(find.text('Work'));
    await tester.pumpAndSettle();
    expect(marks(), isEmpty);
  });

  testWidgets('a control something lies over has no ring, which would cross '
      'it, and has it back once nothing does', (tester) async {
    final covered = ValueNotifier(true);
    addTearDown(covered.dispose);
    await _bare(
      tester,
      Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: 100,
            top: 100,
            width: 200,
            height: 48,
            child: TextButton(onPressed: () {}, child: const Text('Under')),
          ),
          ValueListenableBuilder(
            valueListenable: covered,
            builder: (context, on, _) => on
                ? const Positioned(
                    left: 220,
                    top: 60,
                    width: 300,
                    height: 300,
                    child: ColoredBox(color: Color(0xFF202020)),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_name(FocusManager.instance.primaryFocus!), 'Under');
    expect(_painted(tester), isNull);

    covered.value = false;
    await tester.pump();
    await tester.pump();
    _expectRinged(tester, FocusManager.instance.primaryFocus!);
  });

  testWidgets('under Increase contrast the ring is wider, on buttons and cards '
      'alike', (tester) async {
    await _pump(tester, increaseContrast: true);
    await _round(tester, width: 3);
    await tester.tap(find.bySemanticsLabel('Settings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-section-appearance')));
    await tester.pumpAndSettle();
    final stops = await _round(tester, width: 3);
    expect(stops.map(_name), containsAll(['Appearance', 'Increase contrast']));
    final swatch = find.byKey(const ValueKey('theme-riverbank'));
    expect(
      stops.where(
        (node) => find
            .descendant(
              of: swatch,
              matching: find.byElementPredicate((e) => e == node.context),
            )
            .evaluate()
            .isNotEmpty,
      ),
      hasLength(1),
      reason: 'the Riverbank swatch takes the wider ring too',
    );
  });

  test('the ring stands out from every surface it can sit on, in all six '
      'themes, light and dark, with and without Increase contrast', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    double contrast(Color a, Color b) {
      final (la, lb) = (a.computeLuminance(), b.computeLuminance());
      return ((la > lb ? la : lb) + 0.05) / ((la > lb ? lb : la) + 0.05);
    }

    for (final increaseContrast in [false, true]) {
      for (final theme in AppTheme.values) {
        for (final data in [
          KapyTheme.light(theme: theme, increaseContrast: increaseContrast),
          KapyTheme.dark(theme: theme, increaseContrast: increaseContrast),
        ]) {
          final palette = data.extension<CalcPalette>()!.opaque;
          final surfaces = {
            'rail': palette.railBackground,
            'list': palette.sidebarBackground,
            'page': palette.editorBackground,
            'dialog': palette.surfaceBackground,
            'control': palette.controlBackground,
            'card': palette.cardBackground,
            'well': palette.wellBackground,
            'selected': palette.selectedBackground,
            'tonal': palette.tonalBackground,
          };
          surfaces.forEach((surface, color) {
            expect(
              contrast(
                palette.focusRing,
                Color.alphaBlend(color, palette.editorBackground),
              ),
              greaterThanOrEqualTo(3),
              reason:
                  '${theme.name} ${data.brightness.name}'
                  '${increaseContrast ? ', Increase contrast' : ''}, on $surface',
            );
          });
        }
      }
    }
  });
}
