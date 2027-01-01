/// Base class of every exception thrown by flutter_zxing 4.
///
/// "Nothing found" is never an exception: readers return `null` or an empty
/// list. Exceptions mean the input or the environment is wrong.
sealed class ZxingException implements Exception {
  const ZxingException(this.message);

  /// What went wrong, for logs. Not localized.
  final String message;

  // Not `runtimeType`: it is minified in release web builds.
  String get _name;

  @override
  String toString() => '$_name: $message';
}

/// The input is not an image the engine can decode (corrupt file, an
/// unsupported format, or not an image at all).
final class ImageDecodeException extends ZxingException {
  /// Creates the exception.
  const ImageDecodeException(super.message);

  @override
  String get _name => 'ImageDecodeException';
}

/// The data cannot be encoded in the requested format (e.g. letters in an
/// EAN-13, or too much data for the chosen symbol version).
final class BarcodeWriteException extends ZxingException {
  /// Creates the exception.
  const BarcodeWriteException(super.message);

  @override
  String get _name => 'BarcodeWriteException';
}

/// The barcode engine could not do a call: it failed to start, stopped
/// (shut down, or crashed), ran out of memory or failed inside. After it
/// failed to start or stopped, the next call starts it again; after an
/// error inside a call it keeps running, and the same input may fail the
/// same way.
final class EngineException extends ZxingException {
  /// Creates the exception.
  const EngineException(super.message);

  @override
  String get _name => 'EngineException';
}
