import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/ui/draw/drawing_canvas.dart';
import 'package:kapy_notes/ui/draw/drawing_painter.dart';
import 'package:kapy_notes/ui/pill_scroller.dart';
import 'package:kapy_notes/ui/editor/editor_formatting.dart';
import 'package:material_ui/material_ui.dart';

import '../kapy_icon_finder.dart';

class _Host extends StatefulWidget {
  const _Host({required this.initial, this.writingFont});

  final NoteDrawing initial;
  final WritingFont? writingFont;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late NoteDrawing drawing = widget.initial;
  String title = '';
  int reports = 0;

  void arrive(NoteDrawing next) => setState(() => drawing = next);

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: KapyTheme.light(),
    home: Scaffold(
      body: DrawingCanvas(
        drawing: drawing,
        title: title,
        edited: 'Edited today, 9:41',
        writingFont: widget.writingFont ?? WritingFont.clean,
        onChanged: (next) => setState(() {
          drawing = next;
          reports++;
        }),
        onTitleChanged: (next) => setState(() => title = next),
      ),
    ),
  );
}

Future<_HostState> _pump(
  WidgetTester tester, {
  NoteDrawing? initial,
  WritingFont? writingFont,
  Size size = const Size(1000, 700),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    _Host(initial: initial ?? NoteDrawing.empty, writingFont: writingFont),
  );
  await tester.pumpAndSettle();
  return tester.state<_HostState>(find.byType(_Host));
}

Future<void> _drag(
  WidgetTester tester,
  List<Offset> path, {
  PointerDeviceKind kind = PointerDeviceKind.mouse,
}) async {
  final gesture = await tester.startGesture(path.first, kind: kind);
  for (final point in path.skip(1)) {
    await gesture.moveTo(point);
    await tester.pump();
  }
  await gesture.up();
  await tester.pump();
}

Future<void> _tool(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(ValueKey('draw-tool-$name')));
  await tester.pump();
}

void main() {
  testWidgets('the shape and text tools draw Hugeicons glyphs', (tester) async {
    await _pump(tester);
    for (final (tool, icon, paths) in [
      (
        DrawTool.rect,
        KapyIcons.rectangleRounded,
        HugeIcons.strokeRoundedSquare,
      ),
      (
        DrawTool.ellipse,
        KapyIcons.circleOutlined,
        HugeIcons.strokeRoundedCircle,
      ),
      (DrawTool.line, KapyIcons.lineRounded, HugeIcons.strokeRoundedLiner),
      (DrawTool.text, KapyIcons.textFormatRounded, HugeIcons.strokeRoundedText),
    ]) {
      expect(tool.icon, same(icon), reason: tool.name);
      expect(icon.paths, same(paths), reason: tool.name);
      expect(
        find.descendant(
          of: find.byKey(ValueKey('draw-tool-${tool.name}')),
          matching: findKapyIcon(icon),
        ),
        findsOneWidget,
        reason: tool.name,
      );
    }
  });

  testWidgets('a pen stroke is one element, reported once', (tester) async {
    final host = await _pump(tester);
    await _drag(tester, const [
      Offset(200, 200),
      Offset(240, 220),
      Offset(280, 260),
      Offset(320, 250),
    ]);
    expect(host.drawing.elements, hasLength(1));
    expect(host.drawing.elements.single.kind, DrawKind.pen);
    expect(host.drawing.elements.single.pointCount, 4);
    expect(host.reports, 1);
  });

  testWidgets('shapes, undo and redo', (tester) async {
    final host = await _pump(tester);
    await _tool(tester, 'rect');
    await _drag(tester, const [Offset(100, 150), Offset(300, 300)]);
    await _tool(tester, 'arrow');
    await _drag(tester, const [Offset(400, 150), Offset(500, 250)]);
    expect(host.drawing.elements.map((e) => e.kind), [
      DrawKind.rect,
      DrawKind.arrow,
    ]);
    expect(
      host.drawing.elements.first.bounds,
      const Rect.fromLTRB(100, 150, 300, 300),
    );

    await tester.tap(find.byKey(const ValueKey('draw-undo')));
    await tester.pump();
    expect(host.drawing.elements.map((e) => e.kind), [DrawKind.rect]);
    await tester.tap(find.byKey(const ValueKey('draw-redo')));
    await tester.pump();
    expect(host.drawing.elements, hasLength(2));
  });

  testWidgets('a click without a drag leaves no empty shape', (tester) async {
    final host = await _pump(tester);
    await _tool(tester, 'ellipse');
    await _drag(tester, const [Offset(300, 300)]);
    expect(host.drawing.isEmpty, isTrue);
  });

  testWidgets('select, move and delete', (tester) async {
    final host = await _pump(tester);
    await _tool(tester, 'line');
    await _drag(tester, const [Offset(100, 200), Offset(300, 200)]);
    final id = host.drawing.elements.single.id;

    await _tool(tester, 'select');
    await _drag(tester, const [Offset(200, 201), Offset(250, 251)]);
    expect(host.drawing.byId(id)!.pointAt(0), const Offset(150, 250));

    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(host.drawing.isEmpty, isTrue);
  });

  testWidgets('the eraser removes what it passes over', (tester) async {
    final host = await _pump(tester);
    await _drag(tester, const [Offset(100, 300), Offset(400, 300)]);
    await _drag(tester, const [Offset(100, 400), Offset(400, 400)]);
    await _tool(tester, 'eraser');
    await _drag(tester, const [Offset(250, 250), Offset(250, 350)]);
    expect(host.drawing.elements, hasLength(1));
    expect(host.drawing.elements.single.pointAt(0).dy, 400);
  });

  testWidgets('text is typed where the canvas was tapped', (tester) async {
    final host = await _pump(tester);
    await _tool(tester, 'text');
    await tester.tapAt(const Offset(300, 300));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('drawing-text-field')),
      'Kitchen',
    );
    // Tapping away finishes it.
    await tester.tapAt(const Offset(600, 500));
    await tester.pump();
    final text = host.drawing.elements.single;
    expect(text.kind, DrawKind.text);
    expect(text.text, 'Kitchen');
    expect(text.pointAt(0), const Offset(300, 300));
  });

  testWidgets('a change from elsewhere is adopted', (tester) async {
    final host = await _pump(tester);
    host.arrive(
      NoteDrawing([
        DrawElement(
          id: 'remote',
          kind: DrawKind.line,
          points: const [0, 0, 10, 10],
          z: 0,
        ),
      ]),
    );
    await tester.pump();
    await _drag(tester, const [Offset(500, 500), Offset(600, 600)]);
    expect(host.drawing.elements.map((e) => e.id), contains('remote'));
    expect(host.drawing.elements, hasLength(2));
  });

  testWidgets('two fingers pinch to zoom instead of drawing', (tester) async {
    final host = await _pump(tester);
    final a = await tester.startGesture(
      const Offset(400, 350),
      kind: PointerDeviceKind.touch,
      pointer: 1,
    );
    await tester.pump();
    final b = await tester.startGesture(
      const Offset(500, 350),
      kind: PointerDeviceKind.touch,
      pointer: 2,
    );
    await tester.pump();
    await a.moveTo(const Offset(350, 350));
    await b.moveTo(const Offset(550, 350));
    await tester.pump();
    await a.up();
    await b.up();
    await tester.pump();
    expect(host.drawing.isEmpty, isTrue);
    expect(find.text('200%'), findsOneWidget);
  });

  group('on a desktop', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    TextStyle titleStyle(WidgetTester tester) => tester
        .widget<TextField>(find.byKey(const ValueKey('drawing-title')))
        .style!;

    testWidgets(
      'the title is set in the interface face, as a note\'s is, with the '
      'default writing font',
      (tester) async {
        await _pump(tester);
        final style = titleStyle(tester);
        expect(style.fontFamily, AppFonts.ui);
        expect(style.fontSize, 30);
        expect(style.fontSize! * style.height!, 38);
        expect(style.fontWeight, FontWeight.w600);
        expect(style.color, KapyTheme.lightPalette.textPrimary);
      },
    );

    testWidgets('a writing font picked in Settings titles the drawing too', (
      tester,
    ) async {
      for (final (font, family) in [
        (WritingFont.handwritten, WritingFont.handwritten.fontFamily),
        (WritingFont.mixed, WritingFont.handwritten.fontFamily),
        (WritingFont.monospace, WritingFont.monospace.fontFamily),
      ]) {
        await _pump(tester, writingFont: font);
        final style = titleStyle(tester);
        final note = noteTitleStyle(
          EditorMetrics.textStyle(KapyTheme.lightPalette.textPrimary, font),
          writingFont: font,
        );
        expect(style.fontFamily, family, reason: font.name);
        expect(style.fontWeight, EditorMetrics.titleWeight, reason: font.name);
        expect(style.fontSize, 30, reason: font.name);
        expect(style.fontVariations, note.fontVariations, reason: font.name);
      }
    });
  });

  group('the page chrome', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    testWidgets('the edited line is 12 / 16 with the small-text tracking', (
      tester,
    ) async {
      await _pump(
        tester,
        initial: NoteDrawing([
          DrawElement(
            id: 'a',
            kind: DrawKind.line,
            points: const [0, 0, 10, 10],
            z: 0,
          ),
        ]),
      );
      final style = tester.widget<Text>(find.textContaining('1 shape')).style!;
      expect(style.fontSize, 12);
      expect(style.fontSize! * style.height!, 16);
      expect(style.letterSpacing, 0.15);
    });

    testWidgets('the zoom label is 12 / 16 semibold', (tester) async {
      await _pump(tester);
      final style = tester.widget<Text>(find.text('100%')).style;
      final resolved = DefaultTextStyle.of(
        tester.element(find.text('100%')),
      ).style;
      expect(style?.fontSize ?? resolved.fontSize, 12);
      expect(resolved.fontWeight, FontWeight.w600);
    });

    testWidgets("the dock is a card's radius surface with a faint ring, 19 "
        'above the bottom', (tester) async {
      await _pump(tester);
      final dock = find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration! as BoxDecoration).borderRadius ==
                BorderRadius.circular(AppRadii.card),
      );
      final decoration =
          tester.widget<Container>(dock.first).decoration! as BoxDecoration;
      expect(decoration.boxShadow, hasLength(1));
      expect(decoration.border!.top.width, lessThanOrEqualTo(1));
      expect(
        tester.getBottomLeft(find.byType(DrawingCanvas)).dy -
            tester.getBottomLeft(dock.first).dy,
        19,
      );
    });
  });

  group('the dot grid', () {
    final surface = find.byKey(const ValueKey('drawing-surface'));

    /// The grid's points and paint, from the one drawPoints call.
    PaintPattern grid(void Function(List<Offset> points, Paint paint) check) =>
        paints..something((method, arguments) {
          if (method != #drawPoints) return false;
          check(arguments[1] as List<Offset>, arguments[2] as Paint);
          return true;
        });

    testWidgets('is D08\'s: a 2 px dot every 22, in the ink at 8%', (
      tester,
    ) async {
      await _pump(tester);
      expect(
        surface,
        grid((points, paint) {
          expect(points.first, Offset.zero);
          expect(points[1], const Offset(0, 22));
          expect(points.where((p) => p.dy == 0).elementAt(1).dx, 22);
          expect(paint.strokeWidth, 2);
          expect(paint.strokeCap, StrokeCap.round);
          expect(
            paint.color,
            isSameColorAs(
              KapyTheme.lightPalette.textPrimary.withValues(alpha: 0.08),
            ),
          );
        }),
      );
    });

    testWidgets('follows the pan, and thins out zoomed far out rather than '
        'turning grey', (tester) async {
      Widget painted({required Offset pan, required double zoom}) =>
          CustomPaint(
            key: const ValueKey('grid'),
            size: const Size(200, 200),
            painter: DrawingPainter(
              elements: const [],
              hidden: const {},
              extra: const [],
              selection: const [],
              marquee: null,
              pan: pan,
              zoom: zoom,
              ink: const Color(0xFF000000),
              grid: const Color(0x14000000),
              edge: const Color(0xFF000000),
              textStyle: const TextStyle(),
            ),
          );
      final painter = find.byKey(const ValueKey('grid'));

      await tester.pumpWidget(painted(pan: const Offset(5, 30), zoom: 1));
      expect(
        painter,
        grid((points, _) {
          expect(points.first, const Offset(5, 8));
          expect(points[1], const Offset(5, 30));
        }),
      );

      await tester.pumpWidget(painted(pan: Offset.zero, zoom: 0.5));
      expect(
        painter,
        grid((points, _) => expect(points[1], const Offset(0, 44))),
      );
    });
  });

  group('in a window too narrow for the dock', () {
    final tools = find.ancestor(
      of: find.byKey(const ValueKey('draw-tool-rect')),
      matching: find.byType(PillScroller),
    );

    ScrollPosition position(WidgetTester tester) => tester
        .state<ScrollableState>(
          find.descendant(of: tools, matching: find.byType(Scrollable)),
        )
        .position;

    Future<_HostState> narrow(WidgetTester tester) async {
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final host = await _pump(tester, size: const Size(220, 700));
      expect(position(tester).maxScrollExtent, greaterThan(0));
      return host;
    }

    testWidgets('the tool bar drags by mouse, and a click still picks a '
        'tool', (tester) async {
      final host = await narrow(tester);
      final bar = tester.getCenter(tools);
      final gesture = await tester.startGesture(
        bar,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(-60, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(position(tester).pixels, greaterThan(40));
      position(tester).jumpTo(0);
      await tester.pump();

      final rect = find.byKey(const ValueKey('draw-tool-rect'));
      final click = await tester.startGesture(
        tester.getCenter(rect),
        kind: PointerDeviceKind.mouse,
      );
      await click.moveBy(const Offset(3, 1));
      await click.up();
      await tester.pump();
      await _drag(tester, const [Offset(30, 150), Offset(200, 300)]);
      expect(host.drawing.elements.single.kind, DrawKind.rect);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('the wheel and a trackpad swipe scroll it', (tester) async {
      await narrow(tester);
      final wheel = TestPointer(7, PointerDeviceKind.mouse, 7);
      await tester.sendEventToBinding(wheel.hover(tester.getCenter(tools)));
      await tester.sendEventToBinding(wheel.scroll(const Offset(0, 40)));
      await tester.pump();
      expect(position(tester).pixels, 40);

      final swipe = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      final at = tester.getCenter(tools);
      await swipe.panZoomStart(at);
      for (var i = 1; i <= 4; i++) {
        await swipe.panZoomUpdate(
          at,
          pan: Offset(-10.0 * i, 0),
          timeStamp: Duration(milliseconds: 10 * i),
        );
      }
      await swipe.panZoomEnd(timeStamp: const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(position(tester).pixels, greaterThan(70));
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('a finger scrolls it as it did, with no fade on a phone', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await _pump(tester, size: const Size(220, 700));
      expect(
        find.descendant(of: tools, matching: find.byType(ShaderMask)),
        findsNothing,
      );
      await tester.drag(tools, const Offset(-80, 0));
      await tester.pumpAndSettle();
      expect(position(tester).pixels, greaterThan(40));
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  group('the hint on an empty canvas', () {
    final hint = find.textContaining('Draw ');

    Future<void> shown(
      WidgetTester tester,
      TargetPlatform platform,
      double w,
    ) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await _pump(tester, size: Size(w, 700));
    }

    testWidgets('a desktop says it whole, then its first phrase, then nothing '
        'in a narrower window, and never wraps', (tester) async {
      await shown(tester, TargetPlatform.macOS, 1000);
      expect(
        tester.widget<Text>(hint).data,
        'Draw anywhere · scroll to pan · ⌘-scroll to zoom',
      );
      for (final (width, text) in [(230.0, 'Draw anywhere'), (80.0, null)]) {
        tester.view.physicalSize = Size(width, 700);
        await tester.pumpAndSettle();
        if (text == null) {
          expect(hint, findsNothing);
        } else {
          expect(tester.widget<Text>(hint).data, text);
          expect(tester.getSize(hint).height, lessThan(20));
        }
      }
    });

    testWidgets('a phone does the same with its own words', (tester) async {
      await shown(tester, TargetPlatform.iOS, 500);
      expect(
        tester.widget<Text>(hint).data,
        'Draw with a finger · pinch to zoom',
      );
      tester.view.physicalSize = const Size(300, 700);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(hint).data, 'Draw with a finger');
      tester.view.physicalSize = const Size(100, 700);
      await tester.pumpAndSettle();
      expect(hint, findsNothing);
    });
  });
}
