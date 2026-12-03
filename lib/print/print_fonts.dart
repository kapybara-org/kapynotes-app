import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/theme.dart';

/// The writing fonts at the two weights a note uses, for a PDF to embed.
///
/// A PDF can't set a variable font's weight, so these are fixed-weight copies
/// of the app's own variable fonts, gzipped in the bundle (see
/// assets/fonts/README.md), and only ever read when something is printed.
class PrintFonts {
  PrintFonts._(this._faces);

  final Map<String, PrintFace> _faces;

  static PrintFonts? _loaded;

  /// Read once per run of the app, the first time a note is printed.
  static Future<PrintFonts> load([AssetBundle? bundle]) async =>
      _loaded ??= await _load(bundle ?? rootBundle);

  static const _files = [
    'Geist-400',
    'Geist-600',
    'Geist-Italic-400',
    'Geist-Italic-600',
    'GeistMono-400',
    'GeistMono-600',
    'ShantellSans-400',
    'ShantellSans-600',
    'ShantellSans-Italic-400',
    'ShantellSans-Italic-600',
  ];

  static Future<PrintFonts> _load(AssetBundle bundle) async {
    final faces = <String, PrintFace>{};
    for (final name in _files) {
      final packed = await bundle.load('assets/fonts/print/$name.ttf.gz');
      faces[name] = PrintFace._(
        ByteData.sublistView(
          Uint8List.fromList(
            const GZipDecoder().decodeBytes(
              packed.buffer.asUint8List(
                packed.offsetInBytes,
                packed.lengthInBytes,
              ),
            ),
          ),
        ),
      );
    }
    faces['GeistPixel'] = PrintFace._(
      await bundle.load('assets/fonts/GeistPixel-Square.ttf'),
    );
    return PrintFonts._(faces);
  }

  /// The face [family] is set in, at semibold when [bold]. Geist Pixel has
  /// one weight and Geist Mono no italic, so those stay as they are.
  PrintFace face(String? family, {bool bold = false, bool italic = false}) {
    final weight = bold ? 600 : 400;
    final name = switch (family) {
      AppFonts.hand => italic ? 'ShantellSans-Italic' : 'ShantellSans',
      AppFonts.mono => 'GeistMono',
      AppFonts.pixel => null,
      _ => italic ? 'Geist-Italic' : 'Geist',
    };
    return _faces[name == null ? 'GeistPixel' : '$name-$weight']!;
  }
}

/// One font file: the font a PDF embeds, and the characters it can draw.
class PrintFace {
  PrintFace._(ByteData data)
    : font = pw.Font.ttf(data),
      _covers = TtfParser(data).charToGlyphIndexMap.keys.toSet();

  final pw.Font font;
  final Set<int> _covers;

  bool covers(int rune) => _covers.contains(rune);
}
