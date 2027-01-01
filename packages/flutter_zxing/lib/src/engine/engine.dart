import 'dart:async';

import 'package:flutter/painting.dart' show Rect;

import '../barcode/barcode.dart';

import '../errors.dart';
import '../reading/pixel_buffer.dart';
import 'engine_protocol.dart';
import 'engine_native.dart' as platform;

/// One running instance of the engine. Calls are processed in order.
abstract interface class EngineBackend {
  /// Reads the barcodes in raw pixels. With [mirrored], the pixels show a
  /// mirror image (the front camera on iOS) and are flipped back before
  /// decoding, which some symbologies need (Data Matrix); positions are
  /// still in the pixels as given.
  Future<EngineReadResult> readPixels(
    PixelBuffer image,
    EngineReadOptions options, {
    bool mirrored = false,
  });

  /// The zxing-cpp version inside the engine.
  Future<String> version();

  /// Completes when the backend stopped: disposed, crashed, or the isolate
  /// or worker exited. Pending calls fail with [EngineException].
  Future<void> get done;

  /// Stops the backend. Pending calls fail with [EngineException].
  void dispose();
}

/// Starts a backend for the current platform.
typedef BackendFactory = Future<EngineBackend> Function(String name);

/// A lazily started engine that restarts itself after a failure.
///
/// The backend starts on the first call. If it fails to start, or stops
/// unexpectedly, the failing calls throw [EngineException] and the next call
/// starts a new one.
final class BarcodeEngine {
  /// Creates an engine; [factory] is for tests.
  BarcodeEngine(this.name, {BackendFactory? factory})
    : _factory = factory ?? platform.spawnBackend;

  static final BarcodeEngine shared = BarcodeEngine('flutter_zxing');

  /// Name of the isolate or worker, for debugging.
  final String name;

  final BackendFactory _factory;
  Future<EngineBackend>? _backend;
  // Identifies the current start, so that a backend that stops after it
  // was replaced does not reset its successor.
  int _generation = 0;

  /// The running backend, started if necessary.
  Future<EngineBackend> get backend => _backend ??= _start(++_generation);

  Future<EngineBackend> _start(int generation) async {
    try {
      final EngineBackend backend = await _factory(name);
      unawaited(
        backend.done.whenComplete(() {
          if (_generation == generation) {
            _backend = null;
          }
        }),
      );
      return backend;
    } on Object catch (e) {
      if (_generation == generation) {
        _backend = null;
      }
      if (e is ZxingException) {
        rethrow;
      }
      throw EngineException('The barcode engine failed to start: $e');
    }
  }

  /// Whether a backend is running or starting.
  bool get isStarted => _backend != null;

  /// Starts the backend ahead of the first call.
  Future<void> warmUp() async {
    await backend;
  }

  /// Starts the backend ahead of the first call, never failing: if it
  /// cannot start, the first real call starts it again and reports why.
  Future<void> tryWarmUp() async {
    try {
      await backend;
    } on Object {
      // Left for the first real call to report.
    }
  }

  /// See [EngineBackend.readPixels]. Throws [ArgumentError] if the buffer
  /// is smaller than its geometry says. A crop is cut to the image; one
  /// outside it, or empty, finds nothing.
  Future<EngineReadResult> readPixels(
    PixelBuffer image,
    EngineReadOptions options, {
    bool mirrored = false,
  }) async {
    checkPixelBuffer(image);
    final Rect? crop = image.crop;
    if (crop != null) {
      final Rect inside = crop.intersect(
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      );
      if (inside.width <= 0 || inside.height <= 0) {
        return EngineReadResult(
          barcodes: const <Barcode>[],
          imageWidth: image.width,
          imageHeight: image.height,
        );
      }
      if (inside != crop) {
        image = PixelBuffer(
          image.bytes,
          width: image.width,
          height: image.height,
          layout: image.layout,
          rowStride: image.rowStride,
          crop: inside,
        );
      }
    }
    return (await backend).readPixels(image, options, mirrored: mirrored);
  }

  /// See [EngineBackend.version].
  Future<String> version() async => (await backend).version();

  /// Stops the backend; the next call starts a new one.
  Future<void> shutdown() async {
    final Future<EngineBackend>? backend = _backend;
    _backend = null;
    _generation++;
    if (backend != null) {
      try {
        (await backend).dispose();
      } on Object {
        // It never started: nothing to stop.
      }
    }
  }
}

/// Throws [ArgumentError] if [image] does not hold the pixels its geometry
/// describes.
void checkPixelBuffer(PixelBuffer image) {
  if (image.width <= 0 || image.height <= 0) {
    throw ArgumentError(
      'Invalid image size ${image.width} x ${image.height}',
      'image',
    );
  }
  final int rowBytes = image.width * image.layout.bytesPerPixel;
  final int stride = image.rowStride ?? rowBytes;
  if (stride < rowBytes) {
    throw ArgumentError.value(
      image.rowStride,
      'rowStride',
      'Smaller than width * bytesPerPixel ($rowBytes)',
    );
  }
  final int needed = stride * (image.height - 1) + rowBytes;
  if (image.bytes.length < needed) {
    throw ArgumentError(
      '${image.bytes.length} bytes for a ${image.width} x ${image.height} '
          '${image.layout.name} image, at least $needed expected',
      'image',
    );
  }
}
