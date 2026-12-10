import 'dart:io';

/// Writes an .enex of [count] small notes to [path] and returns the file.
///
/// Made here rather than kept as a fixture: five thousand notes would be
/// megabytes in the repository for a test that only needs their shape.
File writeEnex(String path, int count) {
  final out = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<!DOCTYPE en-export SYSTEM "http://xml.evernote.com/pub/evernote-export4.dtd">\n'
    '<en-export export-date="20260101T000000Z" application="Evernote" version="10.0">\n',
  );
  for (var i = 0; i < count; i++) {
    final day = 1 + i % 28;
    final stamp =
        '2025${(1 + i % 12).toString().padLeft(2, '0')}'
        '${day.toString().padLeft(2, '0')}T1${i % 10}3000Z';
    out.write(
      '<note><title>Note $i</title><content><![CDATA['
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<!DOCTYPE en-note SYSTEM "http://xml.evernote.com/pub/enml2.dtd">'
      '<en-note><div>Meeting notes for item $i.</div>'
      '<div><b>Agenda</b></div>'
      '<ul><li>First point about topic $i</li><li>Second point</li></ul>'
      '<div><en-todo checked="${i.isEven}"/>Follow up on $i</div>'
      '<div>Some longer text so the note is a realistic size: the quick brown '
      'fox jumps over the lazy dog, again and again, until the paragraph is '
      'long enough to matter.</div></en-note>'
      ']]></content><created>$stamp</created><updated>$stamp</updated>'
      '<tag>tag${i % 20}</tag></note>\n',
    );
  }
  out.write('</en-export>\n');
  return File(path)..writeAsStringSync(out.toString());
}
