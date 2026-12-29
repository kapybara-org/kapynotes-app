import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/pages/page_builder.dart';
import 'package:kapy_notes/pages/page_document.dart';
import 'package:kapy_notes/print/note_print.dart';

void main() {
  group('the line under the link names only what stays out', () {
    String? line({
      int out = 0,
      int kept = 0,
      bool videos = false,
      bool files = false,
      bool recordings = false,
    }) => PageLeftOut(
      pictures: out,
      picturesIn: kept,
      videos: videos,
      files: files,
      recordings: recordings,
    ).line;

    test('nothing out says nothing', () {
      expect(line(kept: 3), isNull);
      expect(PageLeftOut.none.line, isNull);
    });

    test('pictures: the only one, one of several, some, or all', () {
      expect(line(out: 1), 'The picture stays in the note.');
      expect(line(out: 1, kept: 4), 'One picture stays in the note.');
      expect(line(out: 3, kept: 20), 'Some pictures stay in the note.');
      expect(line(out: 2), 'Pictures stay in the note.');
    });

    test('in the order pictures, videos, files, recordings, with no comma '
        'before and', () {
      expect(
        line(out: 1, kept: 2, videos: true),
        'One picture and videos stay in the note.',
      );
      expect(
        line(out: 2, videos: true),
        'Pictures and videos stay in the note.',
      );
      expect(
        line(out: 2, kept: 1, files: true, recordings: true),
        'Some pictures, files and recordings stay in the note.',
      );
      expect(
        line(videos: true, files: true, recordings: true),
        'Videos, files and recordings stay in the note.',
      );
      expect(line(files: true), 'Files stay in the note.');
    });
  });

  group('a draft counts what stays out', () {
    final png = Uint8List.fromList(
      img.encodePng(img.Image(width: 4, height: 4)),
    );

    PrintImage image(String hash) => PrintImage(
      NoteImageRef(
        offset: 0,
        hash: hash,
        key: Uint8List(32),
        mime: 'image/png',
        bytes: 64,
        width: 4,
        height: 4,
      ),
    );

    Future<PageDraft> draft(List<PrintBlock> blocks) => buildPageDraft(
      print: NotePrint(
        title: const [PrintRun('Lisbon trip')],
        dateLine: '',
        blocks: blocks,
      ),
      id: 'page',
      update: 0,
      sender: 'Alice',
      now: DateTime.utc(2026, 12, 29),
      bytesOf: (hash) async => switch (hash) {
        'good' => png,
        'broken' => Uint8List.fromList([1, 2, 3]),
        _ => null,
      },
    );

    test('a picture this device lacks or can\'t read stays out', () async {
      final made = await draft([image('good'), image('broken'), image('gone')]);
      expect(made.pictures, hasLength(1));
      expect(made.leftOut.line, 'Some pictures stay in the note.');
    });

    test('pictures past the limit stay out', () async {
      final made = await draft([
        for (var n = 0; n < PageLimits.pictures + 1; n++) image('good'),
      ]);
      expect(made.pictures, hasLength(PageLimits.pictures));
      expect(made.leftOut.line, 'One picture stays in the note.');
      expect(
        PageLeftOut.of(
          NotePrint(
            title: const [],
            dateLine: '',
            blocks: [
              for (var n = 0; n < PageLimits.pictures + 2; n++) image('good'),
            ],
          ),
        ).line,
        'Some pictures stay in the note.',
      );
    });

    test('videos, files and recordings stay out, each by its kind', () async {
      final made = await draft([
        image('good'),
        const PrintAttachment('Video · 0:12', kind: PrintAttachmentKind.video),
        const PrintAttachment(
          'Voice note · 0:30',
          kind: PrintAttachmentKind.recording,
        ),
      ]);
      expect(made.leftOut.line, 'Videos and recordings stay in the note.');
    });
  });
}
