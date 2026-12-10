import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:denoise/denoise.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/clean_copies.dart';
import 'audio_decode.dart';

/// Why a cleaning stopped short.
enum NoiseRemovalFailure {
  /// The person stopped it.
  cancelled,

  /// The app is going away mid-run: [NoiseRemovalRun.halt]. The pieces
  /// already cleaned are kept for the next run of the same recording.
  halted,

  /// The downloaded model is damaged or the wrong file; fetching it again is
  /// the remedy.
  model,

  /// The recording itself could not be read.
  recording,

  /// The copy could not be written, usually for want of space.
  storage,

  /// Anything else.
  other,
}

class NoiseRemovalException implements Exception {
  const NoiseRemovalException(this.failure, this.detail);

  final NoiseRemovalFailure failure;

  /// For the log. The words a person sees are the caller's to choose.
  final String detail;

  @override
  String toString() => 'NoiseRemovalException(${failure.name}): $detail';
}

/// Turns PCM into the app's recording format, leaving nothing at
/// [destination] if it fails. [AacEncoder.encode] in the app; a stand-in in
/// tests.
typedef EncodeRecording = Future<void> Function(File pcm, File destination);

/// Starts the cleaner on two PCM files. [DenoiseRun.start] in the app.
typedef StartDenoise =
    DenoiseRun Function({
      required String model,
      required String input,
      required String output,
    });

/// Cleans a recording into its copy: decoded with the platform's own decoder,
/// cleaned by DPDFNet-2, and encoded back into the original's format, so the
/// copy plays, saves and shares exactly as the original does.
///
/// The original is only ever read. The PCM in between, about 4 MB per minute
/// of recording, lives in the temporary directory and is deleted however the
/// run ends. The cleaned pieces live beside the copies
/// ([CleanCopies.piecesFor]) and are deleted with it, except when the run is
/// halted, which keeps them for the run that picks it up.
class NoiseRemover {
  NoiseRemover({
    required this.copies,
    AudioDecoder decoder = const AudioDecoder(),
    EncodeRecording? encode,
    StartDenoise start = DenoiseRun.start,
    @visibleForTesting this.piece = 60 * 16000,
  }) : _decoder = decoder,
       _encode = encode ?? const AacEncoder().encode,
       _start = start;

  final CleanCopies copies;

  /// How many 16 kHz samples are cleaned at a time, a minute in the app, in
  /// whole 10 ms frames. Each finished piece is kept on disk until the copy
  /// is written, so a run the system cut short carries on from its last whole
  /// piece rather than from the start.
  final int piece;
  final AudioDecoder _decoder;
  final EncodeRecording _encode;
  final StartDenoise _start;

  /// Whether this build can clean at all.
  static bool get isPossibleHere => denoiseAvailable;

  /// Starts cleaning [recording], whose blob hash is [hash], with the model
  /// file at [model].
  NoiseRemovalRun clean({
    required File recording,
    required String hash,
    required File model,
  }) {
    final run = NoiseRemovalRun._();
    run.done = _clean(run, recording, hash, model);
    return run;
  }

  Future<File> _clean(
    NoiseRemovalRun run,
    File recording,
    String hash,
    File model,
  ) async {
    DecodedAudio? decoded;
    File? cleaned;
    final pieces = await copies.piecesFor(hash);
    try {
      final destination = await copies.fileFor(hash);
      decoded = await _decoder.decode(recording);
      run._check();
      final total = decoded.frames;
      final count = max(1, (total + piece - 1) ~/ piece);
      await pieces.create(recursive: true);
      final source = await decoded.file.open();
      try {
        for (var i = 0; i < count; i++) {
          final start = i * piece;
          final end = min(total, start + piece);
          final done = File('${pieces.path}/$i.pcm');
          if (!await done.exists()) {
            await _cleanPiece(
              run,
              source: source,
              piece: done,
              start: start,
              end: end,
              total: total,
              model: model,
              scratch: decoded.file.path,
            );
          }
          run._progress.value = end / max(total, 1) * _cleaningShare;
        }
      } finally {
        await source.close();
      }
      run._check();
      cleaned = File('${decoded.file.path}.clean');
      final sink = cleaned.openWrite();
      try {
        for (var i = 0; i < count; i++) {
          await sink.addStream(File('${pieces.path}/$i.pcm').openRead());
        }
      } finally {
        await sink.close();
      }
      await destination.parent.create(recursive: true);
      await _encode(cleaned, destination);
      if (run._cancelled) {
        try {
          if (await destination.exists()) await destination.delete();
        } on FileSystemException {
          // Cancel said nothing would be left; a file that will not delete
          // still must not be reported as a finished copy.
        }
        run._check();
      }
      run._progress.value = 1;
      return destination;
    } on NoiseRemovalException {
      rethrow;
    } on DenoiseException catch (error) {
      throw NoiseRemovalException(switch (error.failure) {
        DenoiseFailure.cancelled when run._halted => NoiseRemovalFailure.halted,
        DenoiseFailure.cancelled => NoiseRemovalFailure.cancelled,
        DenoiseFailure.badModel => NoiseRemovalFailure.model,
        DenoiseFailure.badInput => NoiseRemovalFailure.recording,
        DenoiseFailure.writeFailed => NoiseRemovalFailure.storage,
        DenoiseFailure.failed => NoiseRemovalFailure.other,
      }, error.detail);
    } on AudioDecodeException catch (error) {
      throw NoiseRemovalException(NoiseRemovalFailure.recording, error.message);
    } on FileSystemException catch (error) {
      throw NoiseRemovalException(NoiseRemovalFailure.storage, '$error');
    } catch (error) {
      throw NoiseRemovalException(NoiseRemovalFailure.other, '$error');
    } finally {
      await decoded?.dispose();
      try {
        if (cleaned != null && await cleaned.exists()) await cleaned.delete();
        // A halted run keeps its finished minutes for the next launch.
        if (!run._halted && await pieces.exists()) {
          await pieces.delete(recursive: true);
        }
      } on FileSystemException {
        // Temporary debris the OS takes later, or the sweep does.
      }
    }
  }

  /// Cleans samples [start] to [end] of the decoded recording into [piece],
  /// with [_before] and [_after] of the recording around them so the model
  /// has settled by the first frame kept and has heard past the last. Both,
  /// and [piece], are whole 10 ms frames, so each piece's windows line up
  /// with the ones one pass over the whole would use.
  Future<void> _cleanPiece(
    NoiseRemovalRun run, {
    required RandomAccessFile source,
    required File piece,
    required int start,
    required int end,
    required int total,
    required File model,
    required String scratch,
  }) async {
    run._check();
    final from = max(0, start - _before);
    final to = min(total, end + _after);
    final input = File('$scratch.in');
    final output = File('$scratch.out');
    try {
      await source.setPosition(from * 2);
      await input.writeAsBytes(await source.read((to - from) * 2));
      final denoise = _start(
        model: model.path,
        input: input.path,
        output: output.path,
      );
      run._denoise = denoise;
      if (run._cancelled) denoise.cancel();
      final ticker = Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => run._progress.value =
            (start + denoise.progress * (end - start)) /
            max(total, 1) *
            _cleaningShare,
      );
      try {
        await denoise.done;
      } finally {
        ticker.cancel();
        run._denoise = null;
      }
      run._check();
      final samples = await output.readAsBytes();
      final written = File('${piece.path}.part');
      await written.writeAsBytes(
        Uint8List.sublistView(samples, (start - from) * 2, (end - from) * 2),
        flush: true,
      );
      await written.rename(piece.path);
    } finally {
      for (final file in [input, output]) {
        try {
          if (await file.exists()) await file.delete();
        } on FileSystemException {
          // Temporary debris the OS takes later.
        }
      }
    }
  }

  /// The share of [NoiseRemovalRun.progress] the model's pass stands for.
  /// Decoding and encoding take seconds even for thirty minutes; the model
  /// takes the rest.
  static const double _cleaningShare = 0.95;

  /// Five seconds before each piece, for the model's state to settle, and a
  /// quarter of a second after it, for its look-ahead and the last window.
  /// Both are whole 10 ms frames. On the real model, pieces joined this way
  /// stay 46 dB below the speech from what one pass over the whole writes.
  static const int _before = 5 * 16000;
  static const int _after = 16000 ~/ 4;
}

/// A cleaning in progress.
class NoiseRemovalRun {
  NoiseRemovalRun._();

  final ValueNotifier<double> _progress = ValueNotifier(0);
  DenoiseRun? _denoise;
  bool _cancelled = false;
  bool _halted = false;

  /// The copy once it is written; fails with a [NoiseRemovalException].
  late final Future<File> done;

  /// From 0 to 1.
  ValueListenable<double> get progress => _progress;

  /// Stops the run as soon as it can; [done] then fails as
  /// [NoiseRemovalFailure.cancelled] and nothing is left behind.
  void cancel() {
    _cancelled = true;
    _denoise?.cancel();
  }

  /// Stops the run as soon as it can, as [cancel] does, but keeps the pieces
  /// already cleaned; [done] then fails as [NoiseRemovalFailure.halted].
  void halt() {
    _halted = true;
    cancel();
  }

  void _check() {
    if (_halted) {
      throw const NoiseRemovalException(NoiseRemovalFailure.halted, 'halted');
    }
    if (_cancelled) {
      throw const NoiseRemovalException(
        NoiseRemovalFailure.cancelled,
        'cancelled',
      );
    }
  }
}

/// Lists the noise removal model's licence on the licences page. The model is
/// downloaded rather than bundled, but it is still part of what the app runs.
void registerNoiseModelLicense() {
  if (!NoiseRemover.isPossibleHere) return;
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'DPDFNet-2 (Ceva)',
    ], await rootBundle.loadString('assets/audio/DPDFNet-LICENSE.txt'));
  });
}
