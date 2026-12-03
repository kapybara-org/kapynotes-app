import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// The words of a file a note holds, for Kapy AI to read: plain text as it
/// is, markup without its tags, and the text inside Word, Excel, PowerPoint
/// and OpenDocument files. Null for anything else, or a file that can't be
/// read. PDFs are read by the platform (lib/ai/media_native.dart).
///
/// Runs in an isolate: [bytes] is the whole file, and the work is a loop
/// over it.
String? fileWords(Uint8List bytes, String extension, int maxChars) {
  final String? text;
  try {
    text = switch (extension) {
      _ when plainFileExtensions.contains(extension) => _plain(bytes),
      'html' || 'htm' || 'xml' || 'svg' => _untagged(_plain(bytes)),
      'rtf' => _rtf(_plain(bytes)),
      'docx' => _zipped(bytes, (name) => name == 'word/document.xml', 'w:p'),
      'pptx' => _zipped(
        bytes,
        (name) => RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(name),
        'a:p',
      ),
      'xlsx' => _sheets(bytes),
      'odt' ||
      'ods' ||
      'odp' => _zipped(bytes, (name) => name == 'content.xml', 'text:p'),
      _ => null,
    };
  } catch (_) {
    return null;
  }
  if (text == null) return null;
  final tidy = text
      .replaceAll('\r\n', '\n')
      .replaceAll(RegExp(r' +'), ' ')
      .replaceAll(RegExp(r' ?\n ?'), '\n')
      .replaceAll(RegExp(r'\n\s*\n\s*\n+'), '\n\n')
      .trim();
  if (tidy.isEmpty) return null;
  return tidy.length <= maxChars ? tidy : tidy.substring(0, maxChars);
}

/// Files whose bytes are their words.
const Set<String> plainFileExtensions = {
  'txt', 'md', 'markdown', 'csv', 'tsv', 'json', 'log', 'yaml', 'yml', //
  'ini', 'toml', 'tex', 'srt', 'vtt', 'dart', 'js', 'ts', 'py', 'java', //
  'kt', 'swift', 'c', 'cc', 'cpp', 'h', 'cs', 'go', 'rs', 'rb', 'php', //
  'sh', 'sql', 'css',
};

/// Whether [fileWords] can read a file with [extension].
bool fileWordsReads(String extension) =>
    plainFileExtensions.contains(extension) ||
    const {
      'html', 'htm', 'xml', 'svg', 'rtf', 'docx', 'pptx', 'xlsx', //
      'odt', 'ods', 'odp',
    }.contains(extension);

String _plain(Uint8List bytes) {
  var start = 0;
  if (bytes.length >= 3 &&
      bytes[0] == 0xef &&
      bytes[1] == 0xbb &&
      bytes[2] == 0xbf) {
    start = 3;
  }
  return utf8.decode(bytes.sublist(start), allowMalformed: true);
}

final RegExp _tag = RegExp(r'<[^>]*>');

String _untagged(String markup) => _entities(
  markup
      .replaceAll(
        RegExp(r'<(script|style)\b[^>]*>[\s\S]*?</\1>', caseSensitive: false),
        ' ',
      )
      .replaceAll(
        RegExp(r'</(p|div|li|tr|h\d)>|<br\s*/?>', caseSensitive: false),
        '\n',
      )
      .replaceAll(_tag, ' '),
);

String _entities(String text) => text
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&');

String _rtf(String rtf) => rtf
    .replaceAll(RegExp(r'\\par[d]?\b'), '\n')
    .replaceAll(RegExp(r"\\'[0-9a-fA-F]{2}"), '')
    .replaceAll(RegExp(r'\\[a-zA-Z]+-?\d* ?'), '')
    .replaceAll(RegExp(r'[{}]'), '');

/// The text of the members [wanted] picks, in name order (slide2 before
/// slide10), each paragraph that ends at [paragraph] on its own line.
String? _zipped(
  Uint8List bytes,
  bool Function(String name) wanted,
  String paragraph,
) {
  final archive = ZipDecoder().decodeBytes(bytes);
  final members = [
    for (final file in archive.files)
      if (file.isFile && wanted(file.name)) file,
  ]..sort((a, b) => _natural(a.name).compareTo(_natural(b.name)));
  if (members.isEmpty) return null;
  return [
    for (final member in members)
      _untagged(
        utf8
            .decode(member.content, allowMalformed: true)
            .replaceAll('</$paragraph>', '\n'),
      ),
  ].join('\n\n');
}

String _natural(String name) =>
    name.replaceAllMapped(RegExp(r'\d+'), (m) => m[0]!.padLeft(6, '0'));

/// Each sheet's rows, a cell per tab: shared strings looked up, inline
/// strings and numbers as written.
String? _sheets(Uint8List bytes) {
  final archive = ZipDecoder().decodeBytes(bytes);
  String? member(String name) {
    final file = archive.findFile(name);
    return file == null
        ? null
        : utf8.decode(file.content, allowMalformed: true);
  }

  final shared = [
    for (final item in RegExp(
      r'<si>([\s\S]*?)</si>',
    ).allMatches(member('xl/sharedStrings.xml') ?? ''))
      _entities(item[1]!.replaceAll(_tag, '')),
  ];
  final sheets = [
    for (final file in archive.files)
      if (RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(file.name))
        file.name,
  ]..sort((a, b) => _natural(a).compareTo(_natural(b)));
  if (sheets.isEmpty) return null;
  final out = StringBuffer();
  for (final sheet in sheets) {
    for (final row in RegExp(
      r'<row\b[^>]*>([\s\S]*?)</row>',
    ).allMatches(member(sheet) ?? '')) {
      final cells = <String>[];
      for (final cell in RegExp(
        r'<c\b([^>]*?)(?:/>|>([\s\S]*?)</c>)',
      ).allMatches(row[1]!)) {
        final attributes = cell[1]!;
        final inner = cell[2] ?? '';
        final value = RegExp(r'<v>([\s\S]*?)</v>').firstMatch(inner)?[1];
        if (attributes.contains('t="s"')) {
          final index = int.tryParse(value ?? '');
          cells.add(
            index != null && index >= 0 && index < shared.length
                ? shared[index]
                : '',
          );
        } else if (attributes.contains('t="inlineStr"')) {
          cells.add(_entities(inner.replaceAll(_tag, '')));
        } else {
          cells.add(_entities(value ?? ''));
        }
      }
      if (cells.any((cell) => cell.trim().isNotEmpty)) {
        out.writeln(cells.join('\t'));
      }
    }
    out.writeln();
  }
  return out.toString();
}
