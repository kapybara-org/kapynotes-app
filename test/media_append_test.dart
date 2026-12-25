import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/ui/editor/media_append.dart';

/// Files put at the end of a note that isn't open, as Kapy AI's Add to a
/// note puts them (KAP-980).

final _key = Uint8List(32);

NoteImageRef _picture(String fill) => NoteImageRef(
  offset: 0,
  hash: fill * 64,
  key: _key,
  mime: 'image/jpeg',
  bytes: 10,
  width: 40,
  height: 30,
);

NoteVideoRef _video(String fill) => NoteVideoRef(
  offset: 0,
  hash: fill * 64,
  key: _key,
  mime: 'video/mp4',
  bytes: 10,
  width: 40,
  height: 30,
  durationMs: 1000,
);

NoteVoiceRef _voice(String fill) => NoteVoiceRef(
  offset: 0,
  hash: fill * 64,
  key: _key,
  bytes: 10,
  durationMs: 1000,
);

NoteFileRef _file(String fill) => NoteFileRef(
  offset: 0,
  hash: fill * 64,
  key: _key,
  mime: 'application/pdf',
  bytes: 10,
  name: 'Lease.pdf',
);

const _p = NoteAttachmentRef.placeholder;

void main() {
  test('pictures side by side, then videos side by side, then each '
      'recording and each file on a line of its own, whatever order they '
      'came in', () {
    final placed = appendMediaToBody(
      body: 'Trip\nnotes',
      existing: const [],
      media: [
        _file('f'),
        _voice('v'),
        _video('m'),
        _picture('a'),
        _picture('b'),
        _video('n'),
      ],
    );
    expect(placed.body, 'Trip\nnotes\n$_p$_p\n$_p$_p\n$_p\n$_p\n');
    expect(
      [for (final ref in placed.attachments) ref.hash[0]],
      ['a', 'b', 'm', 'n', 'v', 'f'],
    );
    for (final ref in placed.attachments) {
      expect(placed.body[ref.offset], _p);
    }
  });

  test('what the note held stays where it was', () {
    final kept = _picture('k').copyWith(offset: 5);
    final placed = appendMediaToBody(
      body: 'Trip\n$_p\n',
      existing: [kept],
      media: [_file('f')],
    );
    expect(placed.body, 'Trip\n$_p\n$_p\n');
    expect(placed.attachments.first.offset, 5);
    expect(placed.attachments.last.offset, 7);
  });
}
