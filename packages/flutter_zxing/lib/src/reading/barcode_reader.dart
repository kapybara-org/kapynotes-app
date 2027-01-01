import 'package:flutter/foundation.dart';

import '../barcode/barcode.dart';
import '../barcode/barcode_format.dart';
import '../engine/engine.dart';
import '../engine/engine_protocol.dart';
import 'pixel_buffer.dart';
import 'reader_options.dart';

@immutable
final class BarcodeReader {
  /// Creates a reader.
  const BarcodeReader({this.formats, this.options = const ReaderOptions()});

  /// Formats to look for; `null` means all. Fewer formats read faster.
  /// A base symbology includes its variants, see [BarcodeFormat].
  ///
  /// Every read throws [ArgumentError] if the set is empty (pass `null` to
  /// read every format) or holds a format that cannot be read
  /// ([BarcodeFormat.canRead]: not [BarcodeFormat.isbn], which is read as
  /// [BarcodeFormat.ean13], nor the EAN-2/EAN-5 add-ons, which come with
  /// their EAN-13, EAN-8, UPC-A or UPC-E, see [ReaderOptions.eanAddOn]).
  /// The message
  /// names the formats as they are written in code (`BarcodeFormat.isbn`).
  final Set<BarcodeFormat>? formats;

  /// Search strategies.
  final ReaderOptions options;

  /// Finds the first barcode in raw pixels. Returns `null` if there is none.
  ///
  /// ```dart
  /// final ByteData? rgba = await image.toByteData(); // a dart:ui image
  /// final Barcode? barcode = await const BarcodeReader().readPixels(
  ///   PixelBuffer(rgba!.buffer.asUint8List(), width: image.width, height: image.height, layout: PixelLayout.rgba),
  /// );
  /// ```
  ///
  /// Throws [ArgumentError] if [image] holds fewer bytes than its size says.
  Future<Barcode?> readPixels(PixelBuffer image) async =>
      _first(await BarcodeEngine.shared.readPixels(image, _options(1)));

  EngineReadOptions _options(int maxSymbols) =>
      EngineReadOptions.from(formats, options, maxSymbols: maxSymbols);

  static Barcode? _first(EngineReadResult result) =>
      result.barcodes.isEmpty ? null : result.barcodes.first;
}
