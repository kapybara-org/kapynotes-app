import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/export/note_export.dart';

/// A note that holds every block an export has to carry: the title and its
/// date, headings, bold, italic, strikethrough, inline code and a link, a
/// quote, a divider, a code block, nested bulleted and numbered lists, tasks
/// in both states, a table with a header row and a width set on one column,
/// a calculation, a picture, a voice note with its words, and a file.
const exportFixtureBody =
    'Field trip\n'
    'Bring **boots**, a *warm* coat, ~~sandals~~ and `snacks`. Map at the '
    '[park site](https://parks.example.org/map).\n'
    '# Plan\n'
    '## Morning\n'
    '### Gear\n'
    '> Leave by eight.\n'
    '---\n'
    '```\n'
    'meet: gate 2\n'
    '  bus: 7:40\n'
    '```\n'
    '- Trail\n'
    '  - Lake loop\n'
    '1. Pack\n'
    '2. Walk\n'
    '- [ ] Book the bus\n'
    '- [x] Pay the deposit\n'
    '\n'
    '| Stop | Time |\n'
    '|------------|--:|\n'
    '| Lake | 10:00 |\n'
    '| Café Ñandú | 12:30 |\n'
    '\n'
    'tickets = 4 * 12\n'
    '\uFFFC\n'
    '\uFFFC\n'
    '\uFFFC';

final exportFixtureWritten = DateTime(2026, 12, 1, 15, 38);

final exportFixturePicture = img.encodePng(
  img.Image(width: 400, height: 200)..clear(img.ColorRgb8(176, 190, 197)),
);

final exportFixtureFile = Uint8List.fromList('Ticket 0042'.codeUnits);

Note exportFixtureNote() {
  final places = [
    for (var at = 0; at < exportFixtureBody.length; at++)
      if (exportFixtureBody.codeUnitAt(at) == 0xFFFC) at,
  ];
  final key = Uint8List(32);
  return Note(
    id: 'field-trip',
    body: exportFixtureBody,
    createdAt: exportFixtureWritten,
    updatedAt: exportFixtureWritten,
    attachments: [
      NoteImageRef(
        offset: places[0],
        hash: 'picture',
        key: key,
        mime: 'image/png',
        bytes: exportFixturePicture.length,
        width: 400,
        height: 200,
        widthFactor: 0.5,
      ),
      NoteVoiceRef(
        offset: places[1],
        hash: 'voice',
        key: key,
        bytes: 3,
        durationMs: 74000,
        transcript: VoiceTranscript(
          lang: 'en',
          engine: 'test',
          at: 1,
          segments: const [
            TranscriptSegment(s: 0, e: 2000, t: 'Meet at the gate.'),
            TranscriptSegment(s: 2000, e: 4000, t: 'Bring water.'),
          ],
        ),
      ),
      NoteFileRef(
        offset: places[2],
        hash: 'ticket',
        key: key,
        mime: 'application/pdf',
        bytes: exportFixtureFile.length,
        name: 'Bus ticket.pdf',
      ),
    ],
  );
}

Map<String, Uint8List> exportFixtureBytes() => {
  'picture': exportFixturePicture,
  'voice': Uint8List.fromList([1, 2, 3]),
  'ticket': exportFixtureFile,
};

NoteExportRequest exportFixtureRequest({Note? note}) {
  final bytes = exportFixtureBytes();
  return NoteExportRequest(
    note: note ?? exportFixtureNote(),
    markdown: true,
    showResults: true,
    calculationsHidden: false,
    engine: CalcEngine(),
    writingFont: WritingFont.mixed,
    bytesOf: (hash) async => bytes[hash],
  );
}
