import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The colour the screen shows at [point].
Future<Color> pixelAt(WidgetTester tester, Offset point) async {
  final (data, width) = (await tester.runAsync(() async {
    final image = await captureImage(
      find.byType(MaterialApp).evaluate().single,
    );
    final data = await image.toByteData();
    final width = image.width;
    image.dispose();
    return (data!, width);
  }))!;
  final at = (point.dy.round() * width + point.dx.round()) * 4;
  return Color.fromARGB(
    data.getUint8(at + 3),
    data.getUint8(at),
    data.getUint8(at + 1),
    data.getUint8(at + 2),
  );
}

final _mice = Expando<TestGesture>();

/// What a mouse resting on [row] does to its fill: the colour just inside
/// its leading edge, clear of any label, before and with the pointer there:
/// once the hover has faded in and before a tooltip would open over it.
Future<(Color, Color)> hoverOver(WidgetTester tester, Finder row) async {
  final rect = tester.getRect(row);
  final spot = Offset(rect.left + 3, rect.center.dy);
  var mouse = _mice[tester];
  if (mouse == null) {
    mouse = _mice[tester] = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
  }
  await mouse.moveTo(Offset.zero);
  await tester.pumpAndSettle();
  final before = await pixelAt(tester, spot);
  await mouse.moveTo(rect.center);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return (before, await pixelAt(tester, spot));
}

/// Whether [a] and [b] are told apart: a step of at least six levels in one
/// channel, about the least a hover on the menus' greys shows.
Matcher apartFrom(Color b) => predicate<Color>((a) {
  int level(double channel) => (channel * 255).round();
  return [
    (level(a.r) - level(b.r)).abs(),
    (level(a.g) - level(b.g)).abs(),
    (level(a.b) - level(b.b)).abs(),
  ].any((step) => step >= 6);
}, 'a colour at least six levels from $b');

/// Whether [a] shows as [b] does on screen, to the level.
Matcher sameAs(Color b) => predicate<Color>((a) {
  int level(double channel) => (channel * 255).round();
  return level(a.r) == level(b.r) &&
      level(a.g) == level(b.g) &&
      level(a.b) == level(b.b);
}, 'the colour $b shows');
