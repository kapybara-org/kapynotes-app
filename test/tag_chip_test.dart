import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/ui/tag_ui.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets('a phone tag chip holds its name at ${scale}x text', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final tags = TagStore(MemoryStore());
      final travel = tags.create('Travel')!;
      tags.addTag('n', travel.id);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: Center(
                child: TagShelf(
                  store: tags,
                  listed: () => [(tag: travel, count: 1)],
                  untagged: () => 0,
                  isShared: (_) => false,
                  onFilter: (_) {},
                  child: const NoteTagChips(noteId: 'n'),
                ),
              ),
            ),
          ),
        ),
      );
      final chip = find.byKey(ValueKey('tag-chip-${travel.id}'));
      final face = tester.getSize(
        find.descendant(of: chip, matching: find.byType(Container)).first,
      );
      final name = tester.getSize(
        find.descendant(of: chip, matching: find.text('Travel')),
      );
      expect(face.height, greaterThanOrEqualTo(16));
      expect(face.height, greaterThanOrEqualTo(name.height));
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }

  group('on a desktop', () {
    Future<TagStore> show(WidgetTester tester, List<String> names) async {
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final store = TagStore(MemoryStore());
      final made = [for (final name in names) store.create(name)!];
      for (final tag in made) {
        store.addTag('n', tag.id);
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: TagShelf(
                store: store,
                listed: () => [for (final tag in made) (tag: tag, count: 1)],
                untagged: () => 0,
                isShared: (_) => false,
                onFilter: (_) {},
                child: const NoteTagChips(noteId: 'n'),
              ),
            ),
          ),
        ),
      );
      return store;
    }

    List<String> order(TagStore store) => [
      for (final tag in store.tagsOf('n')) tag.name.v,
    ];

    final chips = find.byType(NoteTagChips);

    double scrolled(WidgetTester tester) => tester
        .state<ScrollableState>(
          find.descendant(of: chips, matching: find.byType(Scrollable)),
        )
        .position
        .pixels;

    final long = [for (var i = 0; i < 12; i++) 'Tag number $i'];

    testWidgets('a mouse drag on a chip still moves it', (tester) async {
      final store = await show(tester, ['Travel', 'Work']);
      final travel = find.byKey(
        ValueKey('tag-chip-${store.tagsOf('n').first.id}'),
      );
      final work = find.byKey(
        ValueKey('tag-chip-${store.tagsOf('n').last.id}'),
      );
      final from = tester.getCenter(travel);
      final to = tester.getCenter(work);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: from);
      addTearDown(mouse.removePointer);
      await mouse.down(from);
      for (var i = 1; i <= 6; i++) {
        await mouse.moveTo(Offset.lerp(from, to, i / 6)!);
        await tester.pump();
      }
      await mouse.up();
      await tester.pumpAndSettle();
      expect(order(store), ['Work', 'Travel']);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('a row of chips is painted as it always was, under no mask', (
      tester,
    ) async {
      await show(tester, ['Travel', 'Work']);
      expect(
        find.descendant(of: chips, matching: find.byType(ShaderMask)),
        findsNothing,
      );
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('a mouse drag on a row of chips leaves it where it is, and '
        'the wheel and a trackpad scroll it', (tester) async {
      final store = await show(tester, long);
      final first = find.byKey(
        ValueKey('tag-chip-${store.tagsOf('n').first.id}'),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(first));
      addTearDown(mouse.removePointer);
      await mouse.down(tester.getCenter(first));
      await mouse.moveBy(const Offset(-8, 0));
      await mouse.moveBy(const Offset(-60, 0));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(scrolled(tester), 0);

      final wheel = TestPointer(7, PointerDeviceKind.mouse, 7);
      await tester.sendEventToBinding(wheel.hover(tester.getCenter(chips)));
      await tester.sendEventToBinding(wheel.scroll(const Offset(0, 50)));
      await tester.pump();
      expect(scrolled(tester), 50);

      final swipe = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      final at = tester.getCenter(chips);
      await swipe.panZoomStart(at);
      for (var i = 1; i <= 4; i++) {
        await swipe.panZoomUpdate(
          at,
          pan: Offset(-25.0 * i, 0),
          timeStamp: Duration(milliseconds: 10 * i),
        );
      }
      await swipe.panZoomEnd(timeStamp: const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(scrolled(tester), greaterThan(100));
    }, variant: TargetPlatformVariant.desktop());
  });
}
