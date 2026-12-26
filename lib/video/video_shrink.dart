import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/blob_store.dart';
import '../data/note_attachment.dart';
import '../files/file_ingest.dart' show displayNameOf, rejectionSubject;
import '../sync/aead.dart';
import '../sync/device_name.dart' show thisPhoneWord;
import 'video_ingest.dart';

/// The smaller copy a phone makes of a video over the plan's limit: about
/// 720p, at most 30 frames a second, with sound.
const int shrinkShortSide = 720;
const int shrinkFrameRate = 30;
const int shrinkAudioBitrate = 128000;

/// The picture's bitrate: [shrinkVideoBitrate] when the video is short
/// enough, lowered for a longer one down to [shrinkMinVideoBitrate], below
/// which 720p no longer looks right.
const int shrinkVideoBitrate = 2200000;
const int shrinkMinVideoBitrate = 1200000;

/// The share of the limit the copy aims for. Encoders overshoot their
/// average a little, and the container adds its own bytes.
const double shrinkTargetShare = 0.95;

/// A copy over the limit is made once more, aiming this far under it, and
/// never below [shrinkRetryMinVideoBitrate].
const double shrinkRetryShare = 0.9;
const int shrinkRetryMinVideoBitrate = 500000;

/// How a video over the limit will be made smaller.
class ShrinkPlan {
  const ShrinkPlan({required this.videoBitrate, required this.estimatedBytes});

  final int videoBitrate;

  /// What the copy is expected to weigh, for the question that offers it.
  final int estimatedBytes;
}

int _targetBytes(int attachmentMaxBytes) =>
    (maxVideoSourceBytesFor(attachmentMaxBytes) * shrinkTargetShare).floor();

/// The longest video whose smaller copy still fits [attachmentMaxBytes].
Duration maxShrinkDuration(int attachmentMaxBytes) => Duration(
  milliseconds:
      _targetBytes(attachmentMaxBytes) *
      8 *
      1000 ~/
      (shrinkMinVideoBitrate + shrinkAudioBitrate),
);

/// Null when even the lowest bitrate would not fit, which is known from the
/// length alone, before any work.
ShrinkPlan? planShrink({
  required int durationMs,
  required int attachmentMaxBytes,
}) {
  if (durationMs <= 0) return null;
  final seconds = durationMs / 1000;
  final fits =
      (_targetBytes(attachmentMaxBytes) * 8 / seconds - shrinkAudioBitrate)
          .floor();
  if (fits < shrinkMinVideoBitrate) return null;
  final videoBitrate = math.min(fits, shrinkVideoBitrate);
  return ShrinkPlan(
    videoBitrate: videoBitrate,
    estimatedBytes: ((videoBitrate + shrinkAudioBitrate) * seconds / 8).round(),
  );
}

/// A copy that came out over [limitBytes], because the encoder spent more
/// than it was asked to: the plan for one more try, asking for less in the
/// same proportion and a little under it. Null when that would be too little
/// for the picture to look right.
ShrinkPlan? replanShrink(
  ShrinkPlan plan, {
  required int copyBytes,
  required int limitBytes,
}) {
  final videoBitrate =
      (plan.videoBitrate * limitBytes * shrinkRetryShare / copyBytes).floor();
  if (videoBitrate < shrinkRetryMinVideoBitrate) return null;
  return ShrinkPlan(
    videoBitrate: videoBitrate,
    estimatedBytes:
        (plan.estimatedBytes *
                (videoBitrate + shrinkAudioBitrate) /
                (plan.videoBitrate + shrinkAudioBitrate))
            .round(),
  );
}

/// "about 85 MB": to the nearest 5 MB, which is as close as an encoder's
/// estimate gets.
String describeShrinkEstimate(int bytes) {
  const mb = 1024 * 1024;
  final rounded = math.max(5, (bytes / mb / 5).round() * 5);
  return 'about $rounded MB';
}

/// "38 minutes", for the refusal of a video too long to fit.
String describeVideoLength(int durationMs) {
  String count(int n, String unit) => '$n $unit${n == 1 ? '' : 's'}';
  final minutes = durationMs ~/ 60000;
  if (minutes < 60) return count(minutes, 'minute');
  final hours = count(minutes ~/ 60, 'hour');
  final rest = minutes % 60;
  return rest == 0 ? hours : '$hours ${count(rest, 'minute')}';
}

/// Why a smaller copy could not be made.
enum ShrinkFailure {
  /// The phone was locked or the app closed while it worked.
  interrupted,

  /// Not enough room on the phone for the copy.
  noSpace,

  /// The copy came out over the limit twice, so trying again would too.
  tooBig,

  /// This phone cannot convert this video, so trying again would fail too.
  unsupported,
}

class ShrinkCancelled implements Exception {
  const ShrinkCancelled();
}

class ShrinkFailed implements Exception {
  const ShrinkFailed(this.reason);

  final ShrinkFailure reason;
}

/// Makes the smaller copy on the phone, through the phone's own encoder
/// (ios/Runner/VideoShrink.swift, android/.../VideoShrink.kt).
abstract class VideoShrinker {
  /// The first frame, to stand behind the progress while the copy is made.
  Future<Uint8List?> thumbnail(String path);

  /// Writes the copy of [source] to [output]. Throws [ShrinkCancelled] after
  /// [cancel], and [ShrinkFailed] when it could not be finished.
  Future<void> shrink({
    required String id,
    required String source,
    required String output,
    required ShrinkPlan plan,
    required ValueChanged<double> onProgress,
  });

  Future<void> cancel(String id);

  /// Whether this phone can make a copy of [path]: false for an HDR video on
  /// a phone that cannot bring its colours down to standard range.
  Future<bool> canShrink(String path);

  /// Free bytes where the copy is written. Null when the phone cannot say.
  Future<int?> freeBytes();
}

class PlatformVideoShrinker implements VideoShrinker {
  PlatformVideoShrinker() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'progress') return;
      final args = call.arguments as Map<Object?, Object?>;
      final fraction = args['fraction'];
      if (fraction is num) {
        _progress[args['id']]?.call(fraction.toDouble().clamp(0, 1));
      }
    });
  }

  static const _channel = MethodChannel('kapynotes/video_shrink');
  static const _camera = MethodChannel('kapynotes/camera');
  final _progress = <Object?, ValueChanged<double>>{};

  @override
  Future<Uint8List?> thumbnail(String path) async {
    try {
      return await _channel.invokeMethod<Uint8List>('thumbnail', {
        'path': path,
      });
    } on PlatformException catch (error) {
      debugPrint('KapyNotes: no first frame for a video: ${error.code}');
      return null;
    }
  }

  @override
  Future<void> shrink({
    required String id,
    required String source,
    required String output,
    required ShrinkPlan plan,
    required ValueChanged<double> onProgress,
  }) async {
    _progress[id] = onProgress;
    try {
      await _channel.invokeMethod<void>('shrink', {
        'id': id,
        'source': source,
        'output': output,
        'videoBitrate': plan.videoBitrate,
        'audioBitrate': shrinkAudioBitrate,
        'shortSide': shrinkShortSide,
        'frameRate': shrinkFrameRate,
      });
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'cancelled' => const ShrinkCancelled(),
        'no-space' => const ShrinkFailed(ShrinkFailure.noSpace),
        'unsupported' => const ShrinkFailed(ShrinkFailure.unsupported),
        _ => const ShrinkFailed(ShrinkFailure.interrupted),
      };
    } finally {
      _progress.remove(id);
    }
  }

  @override
  Future<void> cancel(String id) =>
      _channel.invokeMethod<void>('cancel', {'id': id});

  @override
  Future<bool> canShrink(String path) async {
    try {
      return await _channel.invokeMethod<bool>('canShrink', {'path': path}) ??
          true;
    } on PlatformException {
      return true;
    }
  }

  @override
  Future<int?> freeBytes() async {
    try {
      return await _camera.invokeMethod<int>('freeBytes');
    } on PlatformException {
      return null;
    }
  }
}

/// A picked video over the plan's limit, with what the limit allows of it.
class LongVideo {
  const LongVideo({
    required this.file,
    required this.name,
    required this.bytes,
    required this.metadata,
    required this.plan,
    this.phoneCanShrink = true,
  });

  final XFile file;
  final String name;
  final int bytes;
  final VideoMetadata metadata;

  /// Null when it is too long to fit even made smaller.
  final ShrinkPlan? plan;

  /// False when this phone cannot convert it, whatever its length.
  final bool phoneCanShrink;

  /// Whether a smaller copy can be offered for it.
  bool get canOffer => plan != null && phoneCanShrink;
}

/// Splits a pick into the videos that are added as they are and the ones
/// over [attachmentMaxBytes]. A long one whose length cannot be read stays
/// with the rest, to be refused the way it was before.
Future<({List<XFile> rest, List<LongVideo> long})> sortLongVideos(
  List<XFile> files, {
  required int attachmentMaxBytes,
  VideoMetadataReader metadataReader = readVideoMetadata,
  Future<bool> Function(String path)? canShrink,
}) async {
  final rest = <XFile>[];
  final long = <LongVideo>[];
  for (final file in files) {
    final name = displayNameOf(file);
    final bytes = extensionForVideoFilename(name) == null
        ? 0
        : await file.length().catchError((Object _) => 0);
    if (bytes <= maxVideoSourceBytesFor(attachmentMaxBytes)) {
      rest.add(file);
      continue;
    }
    final metadata = await metadataReader(File(file.path));
    if (metadata == null) {
      rest.add(file);
      continue;
    }
    long.add(
      LongVideo(
        file: file,
        name: name,
        bytes: bytes,
        metadata: metadata,
        plan: planShrink(
          durationMs: metadata.durationMs,
          attachmentMaxBytes: attachmentMaxBytes,
        ),
        phoneCanShrink: await canShrink?.call(file.path) ?? true,
      ),
    );
  }
  return (rest: rest, long: long);
}

/// "IMG_0043.MOV is 38 minutes, which is too long to fit in 100 MB, even
/// made smaller. Try a shorter video." [others] more were too long too.
String tooLongToShrinkMessage(
  LongVideo video, {
  required int attachmentMaxBytes,
  int others = 0,
}) {
  final subject = rejectionSubject(video.name, 'This video');
  final limit = '${attachmentMaxBytes ~/ (1024 * 1024)} MB';
  final more = others > 0 ? ' $others more could not be added.' : '';
  return '$subject is ${describeVideoLength(video.metadata.durationMs)}, '
      'which is too long to fit in $limit, even made smaller. '
      'Try a shorter video.$more';
}

/// "IMG_0042.MOV is too big to add, and this phone can't make a smaller copy
/// of it. Try a shorter clip, under 100 MB." [others] more were refused too.
String cannotShrinkMessage(
  LongVideo video, {
  required int attachmentMaxBytes,
  int others = 0,
}) {
  final subject = rejectionSubject(video.name, 'This video');
  final limit = '${attachmentMaxBytes ~/ (1024 * 1024)} MB';
  final more = others > 0 ? ' $others more could not be added.' : '';
  return '$subject is too big to add, and this $thisPhoneWord can\'t make a '
      'smaller copy of it. Try a shorter clip, under $limit.$more';
}

/// The size of the copy: the video's own shape, its short side brought down
/// to [shrinkShortSide] and never up.
({int width, int height}) shrunkSize(VideoMetadata source) {
  final short = math.min(source.width, source.height);
  final scale = short <= shrinkShortSide ? 1.0 : shrinkShortSide / short;
  int even(int side) => math.max(2, (side * scale / 2).round() * 2);
  return (width: even(source.width), height: even(source.height));
}

/// One smaller copy, from the question to the note.
class ShrinkJob {
  ShrinkJob({
    required this.noteId,
    required this.placeholder,
    required this.video,
    required this.store,
    required this.attachmentMaxBytes,
    this.thumbnail,
  });

  final String noteId;
  final NoteVideoRef placeholder;
  final LongVideo video;
  final BlobStore store;
  final int attachmentMaxBytes;
  final Uint8List? thumbnail;

  /// Null while it waits its turn.
  final ValueNotifier<double?> progress = ValueNotifier(null);
  final ValueNotifier<ShrinkFailure?> failure = ValueNotifier(null);
  bool _cancelled = false;

  String get hash => placeholder.hash;
}

/// Makes the smaller copies one after the other, for every note, and puts
/// each in its note when it is done, through [publish], so a copy finished
/// after the note was closed still lands. It outlives the editor, which only
/// shows a job and passes on Cancel, Try again and Remove.
class VideoShrinkQueue {
  VideoShrinkQueue({
    required this.shrinker,
    required this.publish,
    VideoBatchIngest? ingest,
    Future<Directory> Function()? workDirectory,
    this.metadataReader = readVideoMetadata,
  }) : _ingest = ingest ?? _ingestCopy,
       _workDirectory = workDirectory ?? Directory.systemTemp.createTemp;

  final VideoShrinker shrinker;

  /// Reads a picked video's length, to plan its copy before asking.
  final VideoMetadataReader metadataReader;

  /// Swaps the placeholder in its note for the finished video.
  final void Function(
    String noteId,
    NoteVideoRef placeholder,
    NoteVideoRef ready,
  )
  publish;
  final VideoBatchIngest _ingest;
  final Future<Directory> Function() _workDirectory;

  final _jobs = <String, ShrinkJob>{};
  final _waiting = <ShrinkJob>[];
  bool _running = false;

  ShrinkJob? jobFor(String hash) => _jobs[hash];

  /// The places for [videos], each with its first frame, in the order they
  /// will be made. Nothing is started until [start].
  Future<List<ShrinkJob>> prepare(
    List<LongVideo> videos, {
    required String noteId,
    required BlobStore store,
    required int attachmentMaxBytes,
  }) async {
    final jobs = <ShrinkJob>[];
    for (final video in videos) {
      final plan = video.plan;
      if (plan == null || !video.phoneCanShrink) continue;
      final size = shrunkSize(video.metadata);
      final random = math.Random.secure();
      final id = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      jobs.add(
        ShrinkJob(
          noteId: noteId,
          placeholder: NoteVideoRef(
            offset: 0,
            hash: '$shrinkingHashPrefix$id',
            key: randomKey(),
            mime: 'video/mp4',
            bytes: plan.estimatedBytes,
            width: size.width,
            height: size.height,
            durationMs: video.metadata.durationMs,
          ),
          video: video,
          store: store,
          attachmentMaxBytes: attachmentMaxBytes,
          thumbnail: await shrinker.thumbnail(video.file.path),
        ),
      );
    }
    return jobs;
  }

  /// Makes [jobs] once their places are in the note.
  void start(List<ShrinkJob> jobs) {
    for (final job in jobs) {
      _jobs[job.hash] = job;
      _waiting.add(job);
    }
    unawaited(_drain());
  }

  /// Stops a copy, being made or waiting its turn. Its place is the editor's
  /// to remove.
  void cancel(String hash) {
    final job = _jobs.remove(hash);
    if (job == null) return;
    job._cancelled = true;
    _waiting.remove(job);
    unawaited(shrinker.cancel(hash));
  }

  /// Makes a failed copy again, from the start.
  void retry(String hash) {
    final job = _jobs[hash];
    if (job == null || job.failure.value == null) return;
    job.failure.value = null;
    job.progress.value = null;
    _waiting.add(job);
    unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    try {
      while (_waiting.isNotEmpty) {
        await _make(_waiting.removeAt(0));
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _make(ShrinkJob job) async {
    final plan = job.video.plan!;
    final free = await shrinker.freeBytes();
    if (job._cancelled) return;
    // The copy and the note's own stored copy of it are on the phone
    // together until the first is deleted, so both need the room.
    if (free != null && free < plan.estimatedBytes * 2.2) {
      job.failure.value = ShrinkFailure.noSpace;
      return;
    }
    job.progress.value = 0;
    final directory = await _workDirectory();
    final output = '${directory.path}/${_copyName(job.video.name)}';
    final limit = maxVideoSourceBytesFor(job.attachmentMaxBytes);
    try {
      ShrinkPlan? next = plan;
      for (var tries = 0; next != null && tries < 2; tries++) {
        if (tries > 0) job.progress.value = 0;
        await shrinker.shrink(
          id: job.hash,
          source: job.video.file.path,
          output: output,
          plan: next,
          onProgress: (value) => job.progress.value = value,
        );
        if (job._cancelled) return;
        final copyBytes = await File(output).length();
        if (copyBytes <= limit) break;
        await File(output).delete();
        next = tries == 0
            ? replanShrink(next, copyBytes: copyBytes, limitBytes: limit)
            : null;
      }
      if (next == null) {
        job.failure.value = ShrinkFailure.tooBig;
        return;
      }
      final batch = await _ingest(
        [XFile(output)],
        job.store,
        job.attachmentMaxBytes,
      );
      final ready = batch.videos.firstOrNull;
      if (ready == null) {
        job.failure.value = ShrinkFailure.interrupted;
        return;
      }
      _jobs.remove(job.hash);
      publish(job.noteId, job.placeholder, ready);
    } on ShrinkCancelled {
      return;
    } on ShrinkFailed catch (failed) {
      if (!job._cancelled) job.failure.value = failed.reason;
    } finally {
      await directory
          .delete(recursive: true)
          .catchError((Object _) => directory);
    }
  }

  static String _copyName(String name) {
    final dot = name.lastIndexOf('.');
    final base = dot <= 0 ? 'video' : name.substring(0, dot);
    return '$base.mp4';
  }

  static Future<VideoBatch> _ingestCopy(
    List<XFile> files,
    BlobStore store,
    int attachmentMaxBytes,
  ) => ingestVideoFiles(
    files,
    store: store,
    attachmentMaxBytes: attachmentMaxBytes,
  );
}

typedef VideoBatchIngest =
    Future<VideoBatch> Function(
      List<XFile> files,
      BlobStore store,
      int attachmentMaxBytes,
    );
