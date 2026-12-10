import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/note_image_view.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:material_ui/material_ui.dart';

import 'support/desk.dart';
import 'test_fonts.dart';

const anchor = NoteAttachmentRef.placeholder;

String _table({int rows = 14, int columns = 3, String word = 'Thing'}) => [
  '| ${[for (var c = 1; c <= columns; c++) 'Head $c'].join(' | ')} |',
  '| ${List.filled(columns, '---').join(' | ')} |',
  for (var r = 1; r <= rows; r++)
    '| ${[for (var c = 1; c <= columns; c++) '$word $r.$c'].join(' | ')} |',
].join('\n');

final _body = [
  'Lisbon packing',
  for (var i = 1; i <= 20; i++) 'line before $i',
  '',
  _table(),
  '',
  for (var i = 1; i <= 30; i++) 'line after $i',
].join('\n');

void main() {
  late Directory folder;
  late BlobStore store;

  setUpAll(() async {
    await loadTestFonts();
    folder = await Directory.systemTemp.createTemp('kapy_table_leave_');
    store = BlobStore(directory: folder);
  });

  tearDownAll(() => folder.delete(recursive: true));

  ScrollController scrollOf(WidgetTester tester) =>
      tester.widget<NoteField>(find.byType(NoteField)).scrollController;

  Offset cell(Desk desk, int row, int column) {
    final frame = desk.editor.debugTableFrames.single;
    return Offset(
      (frame.columnEdges[column] + frame.columnEdges[column + 1]) / 2,
      (frame.rowEdges[row] + frame.rowEdges[row + 1]) / 2,
    );
  }

  bool editing(WidgetTester tester) =>
      find.byKey(const ValueKey('table-cell-editor')).evaluate().isNotEmpty;

  /// Opens [body] with the table's header [headerAt] down the window, and a
  /// cell in its second row open: the rest of the table runs on below the
  /// window.
  Future<Desk> openInCell(
    WidgetTester tester, {
    String? body,
    double headerAt = 450,
    Size window = const Size(1200, 700),
    BlobStore? images,
    List<NoteAttachmentRef> attachments = const [],
  }) async {
    final desk = Desk(tester);
    await desk.open(
      body ?? _body,
      window: window,
      images: images,
      initialAttachments: attachments,
    );
    final scroll = scrollOf(tester);
    scroll.jumpTo(scroll.offset + desk.on('| Head 1').dy - headerAt);
    await desk.settle();
    await desk.click(cell(desk, 2, 1));
    expect(editing(tester), isTrue);
    return desk;
  }

  String caretLine(Desk desk) {
    final text = desk.text;
    final at = desk.selection.baseOffset;
    final start = text.lastIndexOf('\n', at - 1) + 1;
    final end = text.indexOf('\n', at);
    return text.substring(start, end < 0 ? text.length : end);
  }

  group('leaving a cell keeps the note where it is', () {
    testWidgets('by a click on a line above the table', (tester) async {
      final desk = await openInCell(tester);
      final before = scrollOf(tester).offset;
      await desk.click(desk.on('line before 15', 4));
      expect(scrollOf(tester).offset, before);
      expect(
        desk.selection.baseOffset,
        desk.text.indexOf('line before 15') + 4,
      );
      expect(editing(tester), isFalse);
    }, variant: desktopPlatforms);

    testWidgets('by a click in the margin beside a line', (tester) async {
      final desk = await openInCell(tester);
      final before = scrollOf(tester).offset;
      final line = desk.on('line before 15');
      await desk.click(Offset(line.dx - 60, line.dy));
      expect(scrollOf(tester).offset, before);
      expect(caretLine(desk), 'line before 15');
      expect(editing(tester), isFalse);
    }, variant: desktopPlatforms);

    testWidgets('by a click in the margin on the right', (tester) async {
      final desk = await openInCell(tester);
      final before = scrollOf(tester).offset;
      final line = desk.on('line before 15');
      final frame = desk.editor.debugTableFrames.single;
      await desk.click(Offset(frame.grid.right + 40, line.dy));
      expect(scrollOf(tester).offset, before);
      expect(caretLine(desk), 'line before 15');
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('by a click in the margin beside the table', (tester) async {
      final desk = await openInCell(tester);
      final before = scrollOf(tester).offset;
      final frame = desk.editor.debugTableFrames.single;
      await desk.click(Offset(frame.grid.left - 80, cell(desk, 1, 0).dy));
      expect(scrollOf(tester).offset, before);
      expect(editing(tester), isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('by Escape', (tester) async {
      final desk = await openInCell(tester);
      final before = scrollOf(tester).offset;
      await desk.key(LogicalKeyboardKey.escape);
      await desk.settle();
      expect(scrollOf(tester).offset, before);
      expect(editing(tester), isFalse);
    }, variant: desktopPlatforms);

    testWidgets('by a click in another cell', (tester) async {
      final desk = await openInCell(tester);
      final before = scrollOf(tester).offset;
      await desk.click(cell(desk, 3, 2));
      expect(scrollOf(tester).offset, before);
      expect(editing(tester), isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('by a click below the note\'s end', (tester) async {
      final body = [
        'Lisbon packing',
        for (var i = 1; i <= 3; i++) 'line before $i',
        '',
        _table(rows: 6),
        '',
        'the end',
      ].join('\n');
      final desk = await openInCell(tester, body: body, headerAt: 200);
      final before = scrollOf(tester).offset;
      final end = desk.on('the end');
      await desk.click(Offset(end.dx + 200, end.dy + 30));
      expect(scrollOf(tester).offset, before);
      expect(desk.selection.baseOffset, body.length);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a grid scrolled sideways stays scrolled', (tester) async {
      final body = [
        'Lisbon packing',
        for (var i = 1; i <= 20; i++) 'line before $i',
        '',
        _table(columns: 9, word: 'a longer cell'),
        '',
        for (var i = 1; i <= 30; i++) 'line after $i',
      ].join('\n');
      final desk = await openInCell(tester, body: body);
      await desk.key(LogicalKeyboardKey.escape);
      await desk.settle();
      final frame = desk.editor.debugTableFrames.single;
      expect(frame.view, isNotNull);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      final pointer = TestPointer(7, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(
        pointer.hover(Offset(frame.grid.center.dx, frame.grid.top + 60)),
      );
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 200)));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      final scrolled = desk.editor.debugTableFrames.single.columnEdges.first;
      expect(scrolled, lessThan(frame.columnEdges.first - 100));
      await desk.click(cell(desk, 2, 3));
      expect(editing(tester), isTrue);
      final before = scrollOf(tester).offset;
      final line = desk.on('line before 15');
      await desk.click(Offset(line.dx - 60, line.dy));
      expect(scrollOf(tester).offset, before);
      expect(desk.editor.debugTableFrames.single.columnEdges.first, scrolled);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets(
      'by a click on a code block, a picture or a voice chip',
      (tester) async {
        final photo = img.Image(width: 320, height: 120, numChannels: 3);
        img.fill(photo, color: img.ColorRgb8(20, 120, 200));
        final bytes = Uint8List.fromList(img.encodePng(photo, level: 1));
        final lead = [
          'Lisbon packing',
          '```dart',
          'foo()',
          '```',
          '',
        ].join('\n');
        final picture = lead.length;
        final body =
            '$lead$anchor\n$anchor\n'
            '${[for (var i = 1; i <= 6; i++) 'line before $i'].join('\n')}\n\n'
            '${_table()}\n\n'
            '${[for (var i = 1; i <= 30; i++) 'line after $i'].join('\n')}';
        final attachments = <NoteAttachmentRef>[
          NoteImageRef(
            offset: picture,
            hash: (await tester.runAsync(() => store.put(bytes)))!,
            key: Uint8List(32),
            mime: 'image/png',
            width: 320,
            height: 120,
            bytes: bytes.length,
          ),
          NoteVoiceRef(
            offset: picture + 2,
            hash: 'voice-that-is-not-local',
            key: Uint8List(32),
            bytes: 2048,
            durationMs: 134000,
          ),
        ];
        for (final target in ['code', 'picture', 'voice']) {
          final desk = await openInCell(
            tester,
            body: body,
            headerAt: 900,
            window: const Size(1200, 1100),
            images: store,
            attachments: attachments,
          );
          final scroll = scrollOf(tester);
          final before = scroll.offset;
          final at = switch (target) {
            'code' => desk.on('foo()', 1),
            'picture' => tester.getCenter(find.byType(NoteImageView)),
            _ =>
              tester.getTopLeft(find.byType(NoteVoiceChip)) +
                  const Offset(4, 4),
          };
          await desk.click(at);
          expect(scroll.offset, before, reason: target);
          expect(editing(tester), isFalse, reason: target);
          await desk.key(LogicalKeyboardKey.escape);
          await desk.settle();
        }
      },
      timeout: const Timeout(Duration(seconds: 40)),
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  });

  group(
    'the keyboard out of a cell moves the note only as far as it takes',
    () {
      testWidgets('Up out of the header, with the line above out of sight', (
        tester,
      ) async {
        final desk = await openInCell(tester);
        final scroll = scrollOf(tester);
        final top = tester.getRect(find.byType(NoteField)).top;
        final frame = desk.editor.debugTableFrames.single;
        scroll.jumpTo(scroll.offset + frame.grid.top - top - 4);
        await desk.settle();
        await desk.click(cell(desk, 0, 0));
        expect(editing(tester), isTrue);
        final before = scroll.offset;
        await desk.key(LogicalKeyboardKey.arrowUp);
        await desk.settle();
        expect(editing(tester), isFalse);
        expect(caretLine(desk), '');
        final caret = desk.at(desk.selection.baseOffset);
        expect(tester.getRect(find.byType(NoteField)).contains(caret), isTrue);
        // Back just far enough to show the caret's line.
        expect(scroll.offset, lessThan(before));
        expect(scroll.offset, greaterThan(before - 80));
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('Down out of the last row', (tester) async {
        final desk = await openInCell(tester, headerAt: 140);
        final frame = desk.editor.debugTableFrames.single;
        await desk.click(cell(desk, frame.rows - 1, 0));
        expect(editing(tester), isTrue);
        final before = scrollOf(tester).offset;
        await desk.key(LogicalKeyboardKey.arrowDown);
        await desk.settle();
        expect(editing(tester), isFalse);
        final caret = desk.at(desk.selection.baseOffset);
        final view = tester.getRect(find.byType(NoteField));
        expect(view.contains(caret), isTrue);
        expect(scrollOf(tester).offset - before, lessThan(80));
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    },
  );

  testWidgets('on a phone, a tap on a line above the table keeps the note '
      'where it is', (tester) async {
    final desk = await openInCell(
      tester,
      window: const Size(390, 760),
      headerAt: 450,
    );
    final before = scrollOf(tester).offset;
    await tester.tapAt(desk.on('line before 18', 3));
    await desk.settle();
    expect(scrollOf(tester).offset, before);
    expect(editing(tester), isFalse);
    expect(caretLine(desk), 'line before 18');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
