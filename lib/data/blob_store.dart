import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Every attachment byte this device holds, addressed by the sha256 of its
/// content — pictures, recordings, and whatever comes next.
///
/// Notes themselves live in one JSON file that is rewritten whenever anything
/// changes (see [LocalStore]); attachment bytes obviously cannot live there.
/// They get their own directory, and content addressing falls out of that
/// decision with three properties worth having:
///
///   * The same picture dropped into five notes is stored once.
///   * A file is either complete and correct or absent, because its name *is*
///     its checksum. There is no half-written state to detect.
///   * Nothing is ever keyed by a presigned URL. Those are re-minted on every
///     fetch, so a URL-keyed cache re-downloads the same bytes forever and
///     turns a free read into a billed one.
///
/// A blob may carry a file extension, because some things will not play
/// without one: iOS picks its audio decoder from the extension, so a recording
/// stored as a bare hash is silent there. The hash is still the whole identity
/// — the extension is a suffix the store keeps track of, never something a
/// caller has to know to read a blob back.
///
/// This layer knows nothing about accounts. Attachments work in full on a
/// device that has never signed in; sync is a thing that happens to them
/// afterwards.
class BlobStore {
  BlobStore({
    Directory? directory,
    this.folder = 'images',
    this.sweepGrace = const Duration(minutes: 10),
    DateTime Function()? now,
  }) : _directory = directory,
       _now = now ?? DateTime.now;

  /// The folder under the app's support folder that holds the blobs, when no
  /// [Directory] is given. The notes' is `images`; Kapy AI keeps what is
  /// attached to a question apart, in `ai-attachments`.
  final String folder;

  /// How new a blob has to be for a sweep to leave it alone even though no
  /// note refers to it.
  ///
  /// Adding an attachment is two steps — the bytes land here, then a ref is
  /// put into a note — and a sweep can run between them, because deleting
  /// notes starts one. Without this a file still being attached would be
  /// deleted from under the note it was about to join. Anything genuinely
  /// unreferenced is caught by the next sweep instead.
  final Duration sweepGrace;
  final DateTime Function() _now;

  Directory? _directory;
  Future<Directory>? _resolving;

  /// hash -> file name, including any extension. Filled by listing the
  /// directory once, then kept current by every write and delete.
  ///
  /// The index exists because a hash alone no longer names a file. It doubles
  /// as the "known to exist" set it replaced, so a hit still costs no syscall.
  Map<String, String>? _names;
  Future<Map<String, String>>? _indexing;

  Future<Directory> _dir() async {
    final existing = _directory;
    if (existing != null) return existing;
    return _resolving ??= () async {
      final support = await getApplicationSupportDirectory();
      // Still `images`, though it holds more than images now. Version 1.13.0
      // shipped this path, so renaming it would strand every picture already
      // on a user's disk behind a migration that has to be perfect. The name
      // is a little wrong; losing somebody's photos would be worse.
      final dir = Directory('${support.path}/$folder');
      await dir.create(recursive: true);
      _directory = dir;
      return dir;
    }();
  }

  /// The hash part of a stored file's name — everything before the first dot.
  ///
  /// Split on the *first* dot rather than the last so that `.tmp` debris and
  /// any future double extension both reduce to the hash they claim to be.
  static String hashFromFileName(String name) {
    final dot = name.indexOf('.');
    return dot < 0 ? name : name.substring(0, dot);
  }

  /// Blobs are sharded by the first byte of the hash. A note-taking app can
  /// accumulate thousands of attachments, and some filesystems get measurably
  /// slower listing a single directory that large.
  Future<Directory> _shardFor(String hash) async {
    final dir = await _dir();
    return Directory('${dir.path}/${hash.substring(0, 2)}');
  }

  /// Lists the store once and remembers what is in it.
  Future<Map<String, String>> _index() async {
    final ready = _names;
    if (ready != null) return ready;
    return _indexing ??= () async {
      final names = <String, String>{};
      try {
        final dir = await _dir();
        if (await dir.exists()) {
          await for (final entity in dir.list(recursive: true)) {
            if (entity is! File) continue;
            final name = entity.uri.pathSegments.last;
            if (name.endsWith('.tmp')) continue;
            names[hashFromFileName(name)] = name;
          }
        }
      } catch (error) {
        debugPrint('KapyNotes: could not index the attachment store: $error');
      }
      _names = names;
      return names;
    }();
  }

  /// Lets go of what the store knew was on disk, for when its files were
  /// deleted from under it; the next read lists the folder again.
  void forgetIndex() {
    _names = null;
    _indexing = null;
  }

  static String hashOf(Uint8List bytes) => sha256.convert(bytes).toString();

  /// Writes [bytes] and returns their address. A second call with the same
  /// bytes is free.
  Future<String> put(Uint8List bytes, {String extension = ''}) async {
    final hash = hashOf(bytes);
    final names = await _index();
    if (names.containsKey(hash)) return hash;

    final name = '$hash$extension';
    final shard = await _shardFor(hash);
    final file = File('${shard.path}/$name');
    if (await file.exists()) {
      names[hash] = name;
      return hash;
    }
    await shard.create(recursive: true);
    // Write-then-rename, so a crash cannot leave a truncated file sitting at
    // a name that claims to be the checksum of its contents.
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);
    names[hash] = name;
    return hash;
  }

  /// Hashes a file without its bytes ever crossing the UI isolate.
  ///
  /// A thirty-minute recording is 10 MB, and 20 MB from Windows. Reading that
  /// on the main isolate to checksum it drops frames on the note the user is
  /// still looking at, so the work goes somewhere else and is fed through the
  /// digest in chunks rather than held whole.
  static Future<String> hashFile(File file) {
    final path = file.path;
    return Isolate.run(() async {
      final sink = _DigestSink();
      final input = sha256.startChunkedConversion(sink);
      await for (final chunk in File(path).openRead()) {
        input.add(chunk);
      }
      input.close();
      return sink.value.toString();
    });
  }

  /// Takes ownership of a file already on disk, and returns its address.
  ///
  /// Moved rather than copied: a recording is already written, and copying it
  /// would mean holding two of it while the copy runs. `rename` fails across
  /// volumes — the temp directory and the support directory are not always on
  /// the same one — so that case falls back to a copy and a delete.
  Future<String> adoptFile(File source, {required String extension}) async {
    final hash = await hashFile(source);
    final names = await _index();
    if (names.containsKey(hash)) {
      await _quietlyDelete(source);
      return hash;
    }

    final name = '$hash$extension';
    final shard = await _shardFor(hash);
    await shard.create(recursive: true);
    final destination = File('${shard.path}/$name');
    try {
      await source.rename(destination.path);
    } on FileSystemException {
      await source.copy(destination.path);
      await _quietlyDelete(source);
    }
    names[hash] = name;
    return hash;
  }

  /// Copies bytes from somewhere else — a file the user picked, a download —
  /// into the store, and returns their address.
  ///
  /// Streamed, so a hundred-megabyte file never sits in memory whole, and
  /// copied rather than moved: the source is the user's own document, and
  /// [adoptFile] would take it away from them. The copy lands under a `.tmp`
  /// name first, so a crash or a full disk halfway through leaves debris the
  /// next sweep removes, never a truncated file under a checksum name. Any
  /// failure deletes the partial copy before it is reported.
  Future<String> importStream(
    Stream<List<int>> source, {
    required String extension,
  }) async {
    final dir = await _dir();
    await dir.create(recursive: true);
    final temp = File(
      '${dir.path}/incoming-${_now().microsecondsSinceEpoch}-'
      '${_importCounter++}.tmp',
    );
    try {
      final sink = temp.openWrite();
      try {
        await sink.addStream(source);
        await sink.flush();
      } finally {
        await sink.close();
      }
      return await adoptFile(temp, extension: extension);
    } catch (_) {
      await _quietlyDelete(temp);
      rethrow;
    }
  }

  static int _importCounter = 0;

  Future<void> _quietlyDelete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// The file holding [hash], or null when this device does not have it.
  ///
  /// Handed out so a player can stream from disk rather than being given the
  /// whole recording as bytes.
  Future<File?> fileFor(String hash) async {
    final names = await _index();
    final name = names[hash];
    if (name == null) return null;
    final shard = await _shardFor(hash);
    final file = File('${shard.path}/$name');
    if (await file.exists()) return file;
    names.remove(hash);
    return null;
  }

  Future<Uint8List?> read(String hash) async {
    try {
      final file = await fileFor(hash);
      if (file == null) return null;
      return await file.readAsBytes();
    } catch (error) {
      debugPrint('KapyNotes: could not read attachment $hash: $error');
      return null;
    }
  }

  Future<bool> has(String hash) async => await fileFor(hash) != null;

  /// The hash of every blob this store holds.
  Future<Set<String>> stored() async => (await _index()).keys.toSet();

  Future<void> delete(String hash) async {
    try {
      final file = await fileFor(hash);
      (await _index()).remove(hash);
      if (file != null) await file.delete();
    } catch (error) {
      debugPrint('KapyNotes: could not delete attachment $hash: $error');
    }
  }

  /// Deletes every blob no note refers to, and reports how many bytes came
  /// back.
  ///
  /// Deleting an attachment is deleting a character, and a character can be
  /// deleted by undo, by a sync arriving, or by a note being thrown away — so
  /// no edit path tries to work out whether it was the last user of some
  /// bytes. The sweep answers that question in one place, from the only source
  /// that can know: the whole set of live notes.
  ///
  /// [live] holds hashes, not file names. Passing a partial set deletes real
  /// attachments.
  Future<int> sweep(Set<String> live) async {
    var reclaimed = 0;
    try {
      final dir = await _dir();
      if (!await dir.exists()) return 0;
      await for (final entity in dir.list(recursive: true)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (name.endsWith('.tmp')) {
          // Debris from a crash mid-write. Nothing refers to it by definition
          // — unless it is a write still in progress, which is what the grace
          // is for.
          if (await _isFresh(entity)) continue;
          reclaimed += await _sizeThenDelete(entity);
          continue;
        }
        final hash = hashFromFileName(name);
        if (live.contains(hash)) continue;
        if (await _isFresh(entity)) continue;
        reclaimed += await _sizeThenDelete(entity);
        (await _index()).remove(hash);
      }
    } catch (error) {
      debugPrint('KapyNotes: attachment sweep failed: $error');
    }
    return reclaimed;
  }

  /// Written within [sweepGrace]. A file that cannot be read is not fresh:
  /// the sweep then treats it as it always did.
  Future<bool> _isFresh(File file) async {
    try {
      final modified = await file.lastModified();
      return _now().difference(modified) < sweepGrace;
    } catch (_) {
      return false;
    }
  }

  Future<int> _sizeThenDelete(File file) async {
    try {
      final size = await file.length();
      await file.delete();
      return size;
    } catch (_) {
      return 0;
    }
  }

  /// Total bytes held on disk. Shown in settings, and the honest answer to
  /// "why is this app taking up space".
  Future<int> totalBytes() async {
    var total = 0;
    try {
      final dir = await _dir();
      if (!await dir.exists()) return 0;
      await for (final entity in dir.list(recursive: true)) {
        if (entity is File) total += await entity.length();
      }
    } catch (error) {
      debugPrint('KapyNotes: could not size the attachment store: $error');
    }
    return total;
  }
}

/// Collects the one digest a chunked conversion produces.
class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
