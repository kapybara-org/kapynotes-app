import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/ui/editor/note_image_view.dart';
import 'package:kapy_notes/ui/editor/slash_commands.dart';
import 'package:material_ui/material_ui.dart';

import 'support/desk.dart';
import 'test_fonts.dart';

void main() {
  late Directory folder;
  late BlobStore store;
  late NoteImageRef picture;

  setUpAll(() async {
    await loadTestFonts();
    folder = await Directory.systemTemp.createTemp('kapy_slash_click_');
    store = BlobStore(directory: folder);
    final photo = img.Image(width: 320, height: 240, numChannels: 3);
    img.fill(photo, color: img.ColorRgb8(20, 120, 200));
    final bytes = Uint8List.fromList(img.encodePng(photo, level: 1));
    picture = NoteImageRef(
      offset: 0,
      hash: await store.put(bytes),
      key: Uint8List(32),
      mime: 'image/png',
      width: 320,
      height: 240,
      bytes: bytes.length,
    );
  });

  tearDownAll(() => folder.delete(recursive: true));

  final desktop = TargetPlatformVariant({
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  });
  final phones = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.android,
  });
  final menu = find.byKey(const ValueKey('slash-command-menu'));

  Future<(Desk, List<SlashCommandType>)> openMenu(WidgetTester tester) async {
    final chosen = <SlashCommandType>[];
    final desk = Desk(tester);
    await desk.open('', images: store, onSlashCommandChosen: chosen.add);
    await desk.type('/');
    expect(menu, findsOneWidget);
    return (desk, chosen);
  }

  group('choosing from the slash menu with a mouse', () {
    testWidgets('Checklist and Bulleted list show what typing them takes', (
      tester,
    ) async {
      await openMenu(tester);
      Text keyOf(SlashCommandType command) => tester.widget<Text>(
        find.descendant(
          of: find.byKey(ValueKey('slash-command-${command.name}')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Text && widget.style?.fontFamily == AppFonts.mono,
          ),
        ),
      );
      expect(keyOf(SlashCommandType.checklist).data, '[ ]');
      expect(keyOf(SlashCommandType.bulletedList).data, '-');
      expect(find.textContaining('⌘⇧'), findsNothing);
      expect(find.textContaining('Ctrl'), findsNothing);
    }, variant: desktop);

    for (final (typed, made) in [('[ ] ', '- [ ] '), ('- ', '- ')]) {
      testWidgets('typing "$typed" at the start of a line makes what the menu '
          'says it does', (tester) async {
        final desk = Desk(tester);
        await desk.open('');
        await desk.type(typed);
        expect(desk.text, made);
        expect(menu, findsNothing);
      }, variant: desktop);
    }

    testWidgets('a click on a row runs it', (tester) async {
      final (desk, chosen) = await openMenu(tester);

      await desk.clickKey('slash-command-checklist');

      expect(chosen, [SlashCommandType.checklist]);
      expect(desk.text, '- [ ] ');
      expect(menu, findsNothing);
    }, variant: desktop);

    for (final command in [
      SlashCommandType.image,
      SlashCommandType.video,
      SlashCommandType.file,
    ]) {
      final name = command.name;
      testWidgets('a click on the $name icon runs it', (tester) async {
        final (desk, chosen) = await openMenu(tester);

        await desk.clickKey('slash-command-$name');

        expect(chosen, [command]);
        expect(menu, findsNothing);
      }, variant: desktop);
    }

    testWidgets('a click on Table opens the size grid and keeps the menu', (
      tester,
    ) async {
      final (desk, chosen) = await openMenu(tester);

      await desk.clickKey('slash-command-table');

      expect(find.byKey(const ValueKey('table-size-grid')), findsOneWidget);
      expect(menu, findsOneWidget);
      expect(chosen, isEmpty);
    }, variant: desktop);

    // KAPY-216: a "/" first in a list item opens the menu, as on a plain
    // line, and what is chosen takes the item's place.
    testWidgets('"/" in a checklist item opens the menu, and a choice takes '
        'the item\'s place', (tester) async {
      final desk = Desk(tester);
      await desk.open('', images: store);
      await desk.type('[ ] ');
      expect(desk.text, '- [ ] ');
      await desk.type('/');
      expect(menu, findsOneWidget);

      await desk.clickKey('slash-command-bulletedList');
      expect(desk.text, '- ');
      expect(menu, findsNothing);
    }, variant: desktop);

    testWidgets('a table chosen in a checklist item leaves no item behind', (
      tester,
    ) async {
      final desk = Desk(tester);
      await desk.open('', images: store);
      await desk.type('[ ] ');
      await desk.type('/table');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await desk.settle();
      await desk.click(
        tester.getCenter(
          find.descendant(
            of: find.byKey(const ValueKey('table-size-grid')),
            matching: find.bySemanticsLabel('2 columns, 2 rows'),
          ),
        ),
      );
      expect(desk.text, markdownTableTemplate(rows: 2, columns: 2));
      expect(desk.text, isNot(contains('[ ]')));
    }, variant: desktop);

    testWidgets('a click beside the menu still closes it', (tester) async {
      final (desk, chosen) = await openMenu(tester);

      await desk.click(const Offset(700, 600));

      expect(menu, findsNothing);
      expect(chosen, isEmpty);
    }, variant: desktop);
  });

  group('the table size grid (KAP-581)', () {
    Future<void> hoverTable(
      WidgetTester tester,
      Brightness brightness, {
      bool showDebugBanner = true,
    }) async {
      final desk = Desk(tester);
      await desk.open(
        '',
        images: store,
        window: const Size(560, 520),
        brightness: brightness,
        showDebugBanner: showDebugBanner,
        now: () => DateTime(2026, 11, 29, 12),
      );
      await desk.type('/table');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await desk.settle();
      final cell = find.descendant(
        of: find.byKey(const ValueKey('table-size-grid')),
        matching: find.bySemanticsLabel('3 columns, 2 rows'),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(cell));
      addTearDown(mouse.removePointer);
      await tester.pumpAndSettle();
    }

    for (final brightness in Brightness.values) {
      testWidgets('hovered cells fill with the neutral grey, never the '
          'accent, ${brightness.name}', (tester) async {
        await hoverTable(tester, brightness);

        final grid = find.byKey(const ValueKey('table-size-grid'));
        final context = tester.element(grid);
        final palette = context.palette;
        final fills = tester
            .widgetList<AnimatedContainer>(
              find.descendant(
                of: grid,
                matching: find.byType(AnimatedContainer),
              ),
            )
            .map((cell) => (cell.decoration! as BoxDecoration).color)
            .toList();
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('table-size-label')))
              .data,
          '3 columns, 2 rows',
        );
        expect(find.text('Plus a header row'), findsOneWidget);
        expect(
          fills.where((fill) => fill == palette.selectedBorder),
          hasLength(6),
        );
        expect(fills, isNot(contains(Theme.of(context).colorScheme.primary)));
      }, variant: desktop);

      testWidgets('hovered, ${brightness.name}', (tester) async {
        await hoverTable(tester, brightness, showDebugBanner: false);

        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/table_size_picker_${brightness.name}.png'),
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }
  });

  group('the camera on a Mac or PC', () {
    final cameras = TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    });

    testWidgets('a click on Media, then on Camera, opens the camera', (
      tester,
    ) async {
      var opened = 0;
      final chosen = <SlashCommandType>[];
      final desk = Desk(tester);
      await desk.open(
        '',
        images: store,
        onSlashCommandChosen: chosen.add,
        cameraAcquirer: (_) async {
          opened++;
          return const [];
        },
      );
      await desk.type('/');
      expect(find.byKey(const ValueKey('slash-command-camera')), findsNothing);

      await desk.clickKey('slash-command-media');
      expect(menu, findsOneWidget);
      expect(chosen, isEmpty);
      await desk.clickKey('slash-command-camera');

      expect(chosen, [SlashCommandType.camera]);
      expect(opened, 1);
      expect(menu, findsNothing);
      expect(desk.text, '');
    }, variant: cameras);

    for (final brightness in Brightness.values) {
      testWidgets('the open Media row, ${brightness.name}', (tester) async {
        final desk = Desk(tester);
        await desk.open(
          '',
          images: store,
          window: const Size(560, 520),
          brightness: brightness,
          showDebugBanner: false,
          cameraAcquirer: (_) async => const [],
          // The note's day shows beside the menu, so it is a fixed one: the
          // Sunday the image was made.
          now: () => DateTime(2026, 11, 29, 12),
        );
        await desk.type('/');
        await desk.clickKey('slash-command-media');

        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/slash_menu_media_${brightness.name}.png'),
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }

    for (final brightness in Brightness.values) {
      testWidgets(
        'the tile under the pointer keeps its highlight, ${brightness.name}',
        (tester) async {
          final desk = Desk(tester);
          await desk.open(
            '',
            images: store,
            brightness: brightness,
            cameraAcquirer: (_) async => const [],
          );
          await desk.type('/');
          await desk.clickKey('slash-command-media');

          final camera = find.byKey(const ValueKey('slash-command-camera'));
          final highlight = tester.element(camera).palette.menuHighlight;
          Color? fill(Finder of) => tester
              .widget<Material>(
                find.descendant(of: of, matching: find.byType(Material)),
              )
              .color;
          Color? hover(Finder of) => tester
              .widget<InkWell>(
                find.descendant(of: of, matching: find.byType(InkWell)),
              )
              .hoverColor;
          expect(fill(camera), highlight);
          expect(hover(camera), highlight);
          expect(
            hover(find.byKey(const ValueKey('slash-command-video'))),
            highlight,
          );
        },
        variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      );
    }

    testWidgets('/cam and Enter open the camera', (tester) async {
      var opened = 0;
      final desk = Desk(tester);
      await desk.open(
        '',
        images: store,
        cameraAcquirer: (_) async {
          opened++;
          return const [];
        },
      );
      await desk.type('/cam');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(desk.text, '');
    }, variant: cameras);

    testWidgets('its key opens the camera from the note', (tester) async {
      var opened = 0;
      final desk = Desk(tester);
      await desk.open(
        'a note',
        images: store,
        cameraAcquirer: (_) async {
          opened++;
          return const [];
        },
      );
      final binding = desk.shortcuts.bindingFor(ShortcutAction.openCamera)!;
      final mac = defaultTargetPlatform == TargetPlatform.macOS;
      expect(binding.logicalKey, LogicalKeyboardKey.keyP);
      expect(binding.shift, isTrue);
      expect(binding.meta, mac);
      expect(binding.control, !mac);
      await desk.chord(ShortcutAction.openCamera);
      expect(opened, 1);
    }, variant: cameras);

    testWidgets('without a camera there is no Media and the key does nothing', (
      tester,
    ) async {
      final desk = Desk(tester);
      await desk.open('', images: store);
      await desk.chord(ShortcutAction.openCamera);
      await desk.type('/');
      expect(find.byKey(const ValueKey('slash-command-media')), findsNothing);
      expect(find.byKey(const ValueKey('slash-command-camera')), findsNothing);
      expect(find.byKey(const ValueKey('slash-command-image')), findsOneWidget);
    }, variant: desktop);
  });

  group('the other editor popups take a mouse click', () {
    testWidgets('the link popover copies the address', (tester) async {
      final desk = Desk(tester);
      await desk.open('https://kapynotes.app/docs');
      await desk.click(desk.on('kapynotes'));
      expect(find.byKey(const ValueKey('link-popover')), findsOneWidget);

      await desk.clickKey('link-popover-copy');

      expect(desk.clipboard['text'], 'https://kapynotes.app/docs');
      expect(find.byKey(const ValueKey('link-popover')), findsNothing);
    }, variant: desktop);

    testWidgets('the picture menu removes it', (tester) async {
      final desk = Desk(tester);
      await desk.open('Title\nsome words', images: store);
      desk.editor.insertImages([picture]);
      await desk.settle();
      expect(desk.attachments, hasLength(1));

      final image = tester.getCenter(find.byType(NoteImageView));
      final gesture = await tester.startGesture(
        image,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await gesture.up();
      await desk.settle();
      await desk.click(tester.getCenter(find.text('Remove image')));

      expect(desk.attachments, isEmpty);
    }, variant: desktop);
  });

  group('choosing from the slash menu by touch', () {
    testWidgets('a tap on a row runs it', (tester) async {
      final (desk, chosen) = await openMenu(tester);

      await tester.tap(find.byKey(const ValueKey('slash-command-checklist')));
      await desk.settle();

      expect(chosen, [SlashCommandType.checklist]);
      expect(desk.text, '- [ ] ');
      expect(menu, findsNothing);
    }, variant: phones);
  });
}
