import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../audio/linux_ffmpeg.dart';
import '../core/platform.dart';
import '../video/mp4_video_metadata.dart';

/// What Kapy AI asks of the platform to read a note's video or PDF.
abstract interface class MediaNative {
  /// JPEG stills (quality about 80) at [fractions] (0..1) of the video's length,
  /// longest side at most [maxSide] px, in order. Empty when the platform can't.
  Future<List<Uint8List>> videoFrames(
    String path,
    List<double> fractions,
    int maxSide,
  );

  /// Copies the video's audio track, without re-encoding where possible, to an
  /// AAC .m4a at [outPath]. False when there's no audio track or it can't.
  Future<bool> videoAudio(String path, String outPath);

  /// The text of the PDF's pages, in order, cut at [maxChars], or null when the
  /// platform can't read PDF text or the PDF holds none (a scan).
  Future<String?> pdfText(String path, int maxChars);
}

/// The `kapynotes/ai_media` channel (ios/Runner/AiMedia.swift and its macOS
/// twin, android/.../AiMedia.kt, windows/runner/ai_media.cpp), and ffmpeg on
/// Linux.
class PlatformMediaNative implements MediaNative {
  const PlatformMediaNative({
    MethodChannel channel = const MethodChannel(channelName),
  }) : _channel = channel;

  static const String channelName = 'kapynotes/ai_media';

  final MethodChannel _channel;

  @override
  Future<List<Uint8List>> videoFrames(
    String path,
    List<double> fractions,
    int maxSide,
  ) async {
    if (fractions.isEmpty || maxSide <= 0) return const [];
    final at = [for (final f in fractions) f.clamp(0.0, 1.0).toDouble()];
    if (AppPlatform.isLinux) return _ffmpegFrames(path, at, maxSide);
    final frames = await _invoke('videoFrames', {
      'path': path,
      'fractions': at,
      'maxSide': maxSide,
    });
    return frames is List ? frames.whereType<Uint8List>().toList() : const [];
  }

  @override
  Future<bool> videoAudio(String path, String outPath) async {
    if (AppPlatform.isLinux) return _ffmpegAudio(path, outPath);
    return await _invoke('videoAudio', {'path': path, 'outPath': outPath}) ==
        true;
  }

  @override
  Future<String?> pdfText(String path, int maxChars) async {
    if (AppPlatform.isLinux || maxChars <= 0) return null;
    final text = await _invoke('pdfText', {'path': path, 'maxChars': maxChars});
    if (text is! String || text.trim().isEmpty) return null;
    return text.length > maxChars ? text.substring(0, maxChars) : text;
  }

  Future<Object?> _invoke(String method, Map<String, Object> arguments) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('KapyNotes: ai media $method failed: ${error.code}');
      return null;
    }
  }

  Future<List<Uint8List>> _ffmpegFrames(
    String path,
    List<double> fractions,
    int maxSide,
  ) async {
    final seconds = await _durationSeconds(path);
    if (seconds == null) return const [];
    final frames = <Uint8List>[];
    for (final fraction in fractions) {
      final (:code, :output) = await _ffmpeg([
        '-ss',
        (fraction * seconds).clamp(0, math.max(0, seconds - 0.05)).toString(),
        '-i',
        path,
        '-frames:v',
        '1',
        '-vf',
        "scale='min(iw,$maxSide)':'min(ih,$maxSide)'"
            ':force_original_aspect_ratio=decrease',
        '-pix_fmt',
        'yuvj420p',
        '-c:v',
        'mjpeg',
        '-q:v',
        '4',
        '-f',
        'image2pipe',
        'pipe:1',
      ]);
      if (code != 0 || output.isEmpty) {
        debugPrint('KapyNotes: ffmpeg could not read a video frame: $code');
        continue;
      }
      frames.add(output);
    }
    return frames;
  }

  /// A straight copy when the track is already AAC, and an encode to AAC when
  /// it isn't.
  Future<bool> _ffmpegAudio(String path, String outPath) async {
    for (final codec in ['copy', 'aac']) {
      final (:code, output: _) = await _ffmpeg([
        '-i',
        path,
        '-map',
        '0:a:0',
        '-vn',
        '-c:a',
        codec,
        '-f',
        'ipod',
        '-y',
        outPath,
      ]);
      if (code == 0) return true;
      debugPrint('KapyNotes: ffmpeg could not copy a video\'s sound: $code');
    }
    await File(outPath).delete().catchError((Object _) => File(outPath));
    return false;
  }

  Future<double?> _durationSeconds(String path) async {
    final seconds =
        await Process.run('ffprobe', [
              '-v',
              'error',
              '-show_entries',
              'format=duration',
              '-of',
              'default=noprint_wrappers=1:nokey=1',
              path,
            ])
            .then(
              (probe) => probe.exitCode == 0
                  ? double.tryParse('${probe.stdout}'.trim())
                  : null,
            )
            .catchError((Object _) => null);
    if (seconds != null && seconds > 0) return seconds;
    final metadata = await readMp4VideoMetadata(
      File(path),
    ).catchError((Object _) => null);
    return metadata == null ? null : metadata.durationMs / 1000;
  }

  /// ffmpeg's exit code and what it wrote to stdout; -1 when it couldn't start.
  Future<({int code, Uint8List output})> _ffmpeg(List<String> arguments) async {
    final Process process;
    try {
      process = await startFfmpeg(arguments);
    } on IOException {
      return (code: -1, output: Uint8List(0));
    }
    final errors = ffmpegErrors(process);
    final output = process.stdout.fold(
      BytesBuilder(copy: false),
      (bytes, chunk) => bytes..add(chunk),
    );
    final code = await process.exitCode;
    await errors;
    return (code: code, output: (await output).takeBytes());
  }
}
