import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/app_logo.dart';
import 'package:material_ui/material_ui.dart';

/// The approved marks (KAP-1099) are the icon masters' own vectors, read
/// once before the app's first frame and drawn at the size they are placed.
void main() {
  setUp(BrandMark.debugForget);

  Widget page(Widget mark) => MaterialApp(
    theme: KapyTheme.light(),
    home: Center(child: mark),
  );

  CustomPaint? painted(WidgetTester tester, Finder mark) => tester
      .widgetList<CustomPaint>(
        find.descendant(of: mark, matching: find.byType(CustomPaint)),
      )
      .where((paint) => paint.painter != null)
      .firstOrNull;

  test('the tile draws its own small crop under 48 points, the full drawing '
      'from 48 up', () {
    for (final size in const <double>[16, 30, 32, 33, 47.9]) {
      expect(AppLogo(size: size).mark, BrandMark.tile32, reason: '$size');
    }
    for (final size in const <double>[48, 54, 56, 60]) {
      expect(AppLogo(size: size).mark, BrandMark.tile, reason: '$size');
    }
  });

  test('Kapy without a tile wears the pale edge on a dark surface only', () {
    expect(const KapyMark(size: 24, onDark: false).mark, BrandMark.rail);
    expect(const KapyMark(size: 36, onDark: true).mark, BrandMark.onBlack);
  });

  test('every mark is one of the masters the app bundles', () {
    final listed = File('pubspec.yaml').readAsStringSync();
    for (final mark in BrandMark.values) {
      expect(File(mark.asset).existsSync(), isTrue, reason: mark.asset);
      expect(listed, contains('- ${mark.asset}'), reason: mark.asset);
    }
  });

  testWidgets('a mark read before the first frame draws on it, at its size', (
    tester,
  ) async {
    await tester.runAsync(BrandMark.ready);
    await tester.pumpWidget(page(const AppLogo(size: AppLogo.aboutSize)));
    final mark = find.byType(AppLogo);
    expect(painted(tester, mark), isNotNull);
    expect(tester.getSize(mark), const Size.square(AppLogo.aboutSize));
    expect(find.bySemanticsLabel('Kapy Notes'), findsOneWidget);
  });

  testWidgets('a mark placed before it is read keeps its room and draws once '
      'it is', (tester) async {
    await tester.pumpWidget(
      page(const KapyMark(size: 36, onDark: true, excludeFromSemantics: true)),
    );
    final mark = find.byType(KapyMark);
    expect(tester.getSize(mark), const Size.square(36));
    await tester.runAsync(BrandMark.ready);
    await tester.pump();
    expect(painted(tester, mark), isNotNull);
    expect(find.bySemanticsLabel('Kapy Notes'), findsNothing);
  });

  testWidgets('a read that fails is reported, and the next mark reads again', (
    tester,
  ) async {
    final folder = Platform.environment['UNIT_TEST_ASSETS']!;
    var failing = true;
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/assets',
      (message) {
        final key = utf8.decode(message!.buffer.asUint8List());
        if (failing && key == BrandMark.tile.asset) return null;
        final file = File('$folder/$key');
        if (!file.existsSync()) return null;
        return SynchronousFuture(
          Uint8List.fromList(file.readAsBytesSync()).buffer.asByteData(),
        );
      },
    );
    addTearDown(() => failing = false);

    await tester.runAsync(BrandMark.ready);
    expect(tester.takeException(), isFlutterError);

    failing = false;
    await tester.pumpWidget(page(const AppLogo(size: 60)));
    await tester.runAsync(BrandMark.ready);
    await tester.pump();
    expect(painted(tester, find.byType(AppLogo)), isNotNull);
  });
}
