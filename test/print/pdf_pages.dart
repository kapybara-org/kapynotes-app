import 'dart:convert';
import 'dart:typed_data';

/// An uncompressed PDF that buildNotePdf wrote, read back page by page: the
/// words each page shows, through each font's ToUnicode map, and the
/// pictures it draws with the height each is drawn at.
class PdfPages {
  PdfPages(Uint8List bytes) {
    final text = latin1.decode(bytes);
    final objects = <int, String>{
      for (final match in RegExp(
        r'(\d+) 0 obj\s*(.*?)endobj',
        dotAll: true,
      ).allMatches(text))
        int.parse(match[1]!): match[2]!,
    };
    String ref(String body, String key) =>
        RegExp('/$key (\\d+) 0 R').firstMatch(body)![1]!;
    String stream(String body) => RegExp(
      r'stream\r?\n(.*?)\r?\nendstream',
      dotAll: true,
    ).firstMatch(body)![1]!;

    final tree = objects.values.firstWhere((o) => o.contains('/Type/Pages'));
    final kids = RegExp(r'(\d+) 0 R')
        .allMatches(RegExp(r'/Kids\[(.*?)\]').firstMatch(tree)![1]!)
        .map((m) => int.parse(m[1]!));
    for (final id in kids) {
      final page = objects[id]!;
      final fonts = <String, Map<int, String>>{};
      final fontList = RegExp(r'/Font<<(.*?)>>').firstMatch(page)?[1] ?? '';
      for (final font in RegExp(r'/(F\d+) (\d+) 0 R').allMatches(fontList)) {
        final body = objects[int.parse(font[2]!)]!;
        if (!body.contains('/ToUnicode')) continue;
        final cmap = stream(objects[int.parse(ref(body, 'ToUnicode'))]!);
        fonts[font[1]!] = {
          for (final pair in RegExp(
            r'<([0-9a-fA-F]{4})>\s*<([0-9a-fA-F]+)>',
          ).allMatches(cmap))
            int.parse(pair[1]!, radix: 16): String.fromCharCodes([
              for (var i = 0; i < pair[2]!.length; i += 4)
                int.parse(pair[2]!.substring(i, i + 4), radix: 16),
            ]),
        };
      }
      final content = stream(objects[int.parse(ref(page, 'Contents'))]!);
      final words = <String>[];
      final heights = <double>[];
      Map<int, String>? current;
      for (final op in RegExp(
        r'/(F\d+) [-\d.]+ Tf|\[([^\]]*)\]\s*TJ|[\d.]+ 0 0 ([\d.]+) [-\d.]+ [-\d.]+ cm /I\d+ Do',
      ).allMatches(content)) {
        if (op[1] != null) {
          current = fonts[op[1]!];
        } else if (op[2] != null) {
          final glyphs = StringBuffer();
          for (final run in RegExp(r'<([0-9a-fA-F]+)>').allMatches(op[2]!)) {
            final hex = run[1]!;
            for (var i = 0; i < hex.length; i += 4) {
              glyphs.write(
                current?[int.parse(hex.substring(i, i + 4), radix: 16)] ?? '',
              );
            }
          }
          words.add(glyphs.toString());
        } else {
          heights.add(double.parse(op[3]!));
        }
      }
      this.words.add(words);
      pictures.add(heights);
    }
  }

  /// Each page's words, in the order they are drawn.
  final List<List<String>> words = [];

  /// The height each picture on a page is drawn at, in points.
  final List<List<double>> pictures = [];

  int get length => words.length;

  /// Every word on page [index], joined by spaces.
  String text(int index) => words[index].join(' ');

  /// The index of the first page showing [word], or -1.
  int pageOf(String word) => words.indexWhere((page) => page.contains(word));
}

/// [bytes] with what changes from run to run taken out: the random document
/// id and the moment it was made.
Uint8List steady(Uint8List bytes) => Uint8List.fromList(
  latin1.encode(
    latin1
        .decode(bytes)
        .replaceAll(RegExp(r'/ID\[<[0-9a-f]+><[0-9a-f]+>\]'), '/ID[]')
        .replaceAll(RegExp(r'/CreationDate\(D:\d+Z\)'), '/CreationDate()'),
  ),
);
