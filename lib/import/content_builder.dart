import '../data/note_attachment.dart';
import '../data/note_format.dart';
import '../paste/paste_tree.dart';
import '../ui/editor/editor_formatting.dart' show listIndentUnit;
import 'import_model.dart';

/// Builds a note's text the way the editor writes it: the title on the first
/// line, "• " bullets, "1. " numbers, "☐ " and "☑ " tasks, [listIndentUnit] for nesting,
/// and a U+FFFC for each picture or file.
class ContentBuilder {
  ContentBuilder([String title = '']) {
    final clean = title.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.isNotEmpty) {
      _text.write(clean);
      _titled = true;
    }
  }

  final StringBuffer _text = StringBuffer();
  final List<NoteFormatRange> _formats = [];
  final List<ImportedFilePlace> _files = [];
  bool _titled = false;
  int _tasks = 0;
  int _indentEnd = -1;

  int get tasks => _tasks;

  int get _length => _text.length;

  bool get _atLineStart {
    if (_length == 0) return true;
    final s = _text.toString();
    return s.endsWith('\n') || _length == _indentEnd;
  }

  /// Starts a new line unless one is already started.
  void line() {
    if (_length == 0) return;
    final s = _text.toString();
    if (!s.endsWith('\n')) _text.write('\n');
  }

  /// Leaves one empty line, as a paragraph break.
  void gap() {
    if (_length == 0) return;
    line();
    if (!_text.toString().endsWith('\n\n')) _text.write('\n');
  }

  /// Writes [text] where the line is, bold or italic if asked. The first
  /// words of a note with no title become its title.
  void write(String text, {bool bold = false, bool italic = false}) {
    if (text.isEmpty) return;
    if (_atLineStart) text = text.trimLeft();
    if (text.isEmpty) return;
    _titled = true;
    final start = _length;
    _text.write(text);
    if (bold) _format(start, NoteFormat.bold);
    if (italic) _format(start, NoteFormat.italic);
  }

  /// A heading: level 1 a heading, 2 a subtitle, smaller ones bold. One that
  /// repeats the title as the note's first line is left out, and one at the
  /// very start of an untitled note is its title.
  void heading(String text, int level) {
    final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.isEmpty) return;
    final s = _text.toString();
    if (!_titled) {
      _text.write(clean);
      _titled = true;
      return;
    }
    if (!s.contains('\n') && s == clean) return;
    line();
    final start = _length;
    _text.write(clean);
    _format(start, switch (level) {
      1 => NoteFormat.heading,
      2 => NoteFormat.subtitle,
      _ => NoteFormat.bold,
    });
    _text.write('\n');
  }

  void bullet([int depth = 0]) => _mark('• ', depth);

  void numbered(int number, [int depth = 0]) => _mark('$number. ', depth);

  void task({required bool done, int depth = 0}) {
    _tasks++;
    _mark(done ? '☑ ' : '☐ ', depth);
  }

  /// Starts a line indented under a list item or task.
  void indent(int depth) {
    _ensureTitle();
    line();
    _text.write(listIndentUnit * depth);
    _indentEnd = _length;
  }

  void _mark(String mark, int depth) {
    _ensureTitle();
    line();
    _text.write('${listIndentUnit * depth}$mark');
  }

  void _ensureTitle() {
    if (_titled) return;
    _titled = true;
  }

  /// Puts [file] on a line of its own, indented [depth] under a list item
  /// or task.
  void file(ImportedFile file, {int depth = 0}) {
    _ensureTitle();
    if (depth > 0) {
      indent(depth);
    } else {
      line();
    }
    _files.add(ImportedFilePlace(_length, file));
    _text.write('${NoteAttachmentRef.placeholder}\n');
  }

  void _format(int start, NoteFormat format) {
    if (_length > start) {
      _formats.add(NoteFormatRange(start: start, end: _length, format: format));
    }
  }

  /// True when nothing but a title, or nothing at all, was written.
  bool get isEmpty {
    final s = _text.toString();
    final end = s.indexOf('\n');
    final rest = end < 0 ? '' : s.substring(end + 1);
    return rest.trim().isEmpty && _files.isEmpty;
  }

  /// The note's content. Runs of blank lines close up to one, and trailing
  /// space goes; formats and files move with the text they belong to.
  ImportedContent build() {
    final source = _text.toString();
    final out = StringBuffer();
    final map = List<int>.filled(source.length + 1, 0);
    var newlines = 0;
    for (var i = 0; i < source.length; i++) {
      map[i] = out.length;
      final c = source[i];
      if (c == '\n') {
        newlines++;
        if (newlines > 2) continue;
      } else {
        newlines = 0;
      }
      out.write(c);
    }
    map[source.length] = out.length;
    final text = out.toString().trimRight();
    final length = text.length;
    return ImportedContent(
      text: text,
      formats: normalizeNoteFormats([
        for (final f in _formats)
          NoteFormatRange(
            start: map[f.start],
            end: map[f.end],
            format: f.format,
          ),
      ], length),
      files: [
        for (final place in _files)
          if (map[place.offset] < length)
            ImportedFilePlace(map[place.offset], place.file),
      ],
    );
  }
}

/// Marks a file that isn't a picture inside text given to the paste reader:
/// U+E000, its index in the files list, then U+E001. The reader keeps
/// private-use characters as words, and [contentFromPaste] turns each mark
/// back into the file's U+FFFC.
String importFileMark(int index) => '\uE000$index\uE001';

final RegExp _fileMark = RegExp('\uE000(\\d+)\uE001');

/// A note from what the paste reader wrote ([writePlainPaste]), with [title]
/// as its first line unless the text already opens with it.
///
/// [picture] gives the file for each picture the reader kept, or null to
/// leave it out; [files] are the files [importFileMark] marked.
ImportedContent contentFromPaste(
  String title,
  PasteOutput out, {
  ImportedFile? Function(PasteImage image)? picture,
  List<ImportedFile> files = const [],
}) {
  final cleanTitle = title.replaceAll(RegExp(r'\s+'), ' ').trim();
  final source = out.text;
  final firstEnd = source.indexOf('\n');
  final firstLine = (firstEnd < 0 ? source : source.substring(0, firstEnd))
      .trim();
  final buffer = StringBuffer(
    cleanTitle.isEmpty || firstLine == cleanTitle
        ? ''
        : source.trim().isEmpty
        ? cleanTitle
        : '$cleanTitle\n',
  );
  final pictures = {for (final p in out.images) p.offset: p.image};
  final map = List<int>.filled(source.length + 1, 0);
  final places = <ImportedFilePlace>[];
  var i = 0;
  while (i < source.length) {
    map[i] = buffer.length;
    final unit = source.codeUnitAt(i);
    if (unit == 0xE000) {
      final match = _fileMark.matchAsPrefix(source, i);
      final index = match == null ? null : int.tryParse(match.group(1)!);
      if (match != null && index != null && index < files.length) {
        places.add(ImportedFilePlace(buffer.length, files[index]));
        buffer.write(NoteAttachmentRef.placeholder);
        for (var k = i + 1; k < match.end; k++) {
          map[k] = buffer.length;
        }
        i = match.end;
        continue;
      }
    }
    if (unit == 0xFFFC) {
      final image = pictures[i];
      final file = image == null ? null : picture?.call(image);
      if (file != null) {
        places.add(ImportedFilePlace(buffer.length, file));
        buffer.write(NoteAttachmentRef.placeholder);
      }
      i++;
      continue;
    }
    buffer.writeCharCode(unit);
    i++;
  }
  map[source.length] = buffer.length;
  final text = buffer.toString().trimRight();
  return ImportedContent(
    text: text,
    formats: normalizeNoteFormats([
      for (final f in out.formats)
        NoteFormatRange(start: map[f.start], end: map[f.end], format: f.format),
    ], text.length),
    files: [
      for (final place in places)
        if (place.offset < text.length) place,
    ],
  );
}
