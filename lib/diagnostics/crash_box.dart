import 'dart:convert';
import 'dart:io';

import 'crash_text.dart';

/// Where a crash file is written, on every system, the same place the native
/// handler writes. A start crash has to be on disk before the next line, so
/// this is a path, not a plugin call.
///
/// Linux: `$XDG_DATA_HOME/kapynotes/crashes`, or `~/.local/share/kapynotes/crashes`.
/// Mac and iPhone: `~/Library/Application Support/KapyNotes/crashes`.
/// Windows: `%LOCALAPPDATA%\KapyNotes\crashes`.
/// Android: the app's files directory, which `/data/data/<id>/files` names.
Directory? crashDirectory() {
  if (Platform.isLinux) {
    final home = Platform.environment['HOME'];
    final xdg = Platform.environment['XDG_DATA_HOME'];
    final base = xdg != null && xdg.startsWith('/') && !xdg.contains('\n')
        ? xdg
        : (home == null || home.isEmpty ? null : '$home/.local/share');
    if (base == null) return null;
    return Directory('$base/kapynotes/crashes');
  }
  if (Platform.isMacOS || Platform.isIOS) {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return null;
    return Directory('$home/Library/Application Support/KapyNotes/crashes');
  }
  if (Platform.isWindows) {
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null || local.isEmpty) return null;
    return Directory('$local\\KapyNotes\\crashes');
  }
  if (Platform.isAndroid) {
    return Directory('/data/data/com.kapybara.kapynotes/files/crashes');
  }
  return null;
}

/// The crashes waiting to be offered, the ones waiting to be sent, and the
/// Dart errors that did not close the app. Nothing here is an exception's
/// own message.
class CrashBox {
  CrashBox({
    required this.directory,
    required this.system,
    required this.version,
    required this.os,
    this.build = crashBuildUnknown,
  });

  final Directory? directory;
  String system;
  String version;
  String os;
  String build;

  final pending = <CrashReport>[];
  final queued = <CrashReport>[];
  final seen = <String>[];
  final quiet = <CrashQuiet>[];

  static const seenMax = 200;

  File? get _state {
    final dir = directory;
    if (dir == null) return null;
    return File('${dir.path}${Platform.pathSeparator}state.json');
  }

  Directory? get _inbox {
    final dir = directory;
    if (dir == null) return null;
    return Directory('${dir.path}${Platform.pathSeparator}inbox');
  }

  File? get _starting {
    final dir = directory;
    if (dir == null) return null;
    return File('${dir.path}${Platform.pathSeparator}starting.json');
  }

  File? get _closing {
    final dir = directory;
    if (dir == null) return null;
    return File('${dir.path}${Platform.pathSeparator}closing.json');
  }

  Future<void> load() async {
    final file = _state;
    if (file == null || !file.existsSync()) return;
    Object? decoded;
    try {
      decoded = jsonDecode(await file.readAsString());
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final seenRaw = decoded['seen'];
    if (seenRaw is List) {
      for (final id in seenRaw) {
        if (id is String && crashIdOk(id)) seen.add(id.toLowerCase());
      }
    }
    quiet.addAll(crashQuietListFrom(decoded['quiet']));
    for (final report in _reports(decoded['pending'])) {
      add(report);
    }
    for (final report in _reports(decoded['queued'])) {
      if (seen.contains(report.id) || queued.any((item) => item.id == report.id)) {
        continue;
      }
      queued.add(report);
    }
  }

  /// A previous launch died before the first frame. Its file becomes a
  /// report. A launch that did open deletes the file instead.
  void promoteStart() => _promote(_starting);

  /// A Dart error after the first frame, kept only if that error closed the
  /// app. The next frame deletes it when the app is still open.
  void promoteClosing() => _promote(_closing);

  void _promote(File? file) {
    final inbox = _inbox;
    if (file == null || inbox == null || !file.existsSync()) return;
    try {
      inbox.createSync(recursive: true);
      final decoded = jsonDecode(file.readAsStringSync());
      final report = crashReportFromJson(
        decoded,
        system: system,
        version: version,
        os: os,
      );
      file.deleteSync();
      if (report == null) return;
      final kept = File('${inbox.path}${Platform.pathSeparator}${report.id}.json');
      kept.writeAsStringSync(jsonEncode(report.toJson()), flush: true);
    } catch (_) {
      try {
        file.deleteSync();
      } catch (_) {}
    }
  }

  /// Reads handler files. Invalid ones are deleted so they are not offered
  /// and not retried. Accepted ones stay until [dropInbox], after a save.
  List<String> takeInbox() {
    final accepted = <String>[];
    final inbox = _inbox;
    if (inbox == null || !inbox.existsSync()) return accepted;
    for (final entity in inbox.listSync()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      Object? decoded;
      try {
        decoded = jsonDecode(entity.readAsStringSync());
      } catch (_) {
        _delete(entity);
        continue;
      }
      final report = crashReportFromJson(
        decoded,
        system: system,
        version: version,
        os: os,
      );
      if (report == null) {
        _delete(entity);
        continue;
      }
      add(report);
      accepted.add(report.id);
    }
    return accepted;
  }

  void dropInbox(Iterable<String> ids) {
    final inbox = _inbox;
    if (inbox == null) return;
    for (final id in ids) {
      if (!crashIdOk(id)) continue;
      _delete(File('${inbox.path}${Platform.pathSeparator}$id.json'));
    }
  }

  /// Writes a start crash now, flushed, so a death on the next line still
  /// leaves it. The app opening deletes it: the error did not close the app.
  void writeStart(Object error, StackTrace? stack) {
    _writeNow(
      _starting,
      crashFromError(
        kind: 'start',
        error: error,
        stack: stack,
        system: system,
        version: version,
        os: os,
        build: build,
      ),
    );
  }

  void writeClosing(Object error, StackTrace? stack) {
    _writeNow(
      _closing,
      crashFromError(
        kind: 'closed',
        error: error,
        stack: stack,
        system: system,
        version: version,
        os: os,
        build: build,
      ),
    );
  }

  void _writeNow(File? file, CrashReport report) {
    if (file == null) return;
    try {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(report.toJson()), flush: true);
    } catch (_) {}
  }

  void clearStart() => _deleteIfThere(_starting);

  void clearClosing() => _deleteIfThere(_closing);

  void _deleteIfThere(File? file) {
    if (file == null || !file.existsSync()) return;
    _delete(file);
  }

  /// A Dart error that did not close the app. Newest 20, counted, never a
  /// card of its own.
  void note(Object error, StackTrace? stack) {
    final item = crashQuietFrom(error, stack);
    if (item == null) return;
    final key = _quietKey(item);
    final index = quiet.indexWhere((have) => _quietKey(have) == key);
    if (index >= 0) {
      final have = quiet.removeAt(index);
      quiet.add(
        CrashQuiet(
          type: have.type,
          code: have.code,
          count: have.count >= 10000 ? 10000 : have.count + 1,
          frames: have.frames,
        ),
      );
    } else {
      quiet.add(item);
      while (quiet.length > crashQuietMax) {
        quiet.removeAt(0);
      }
    }
  }

  void add(CrashReport report) {
    if (!report.sendable) return;
    if (seen.contains(report.id)) return;
    if (pending.any((item) => item.id == report.id)) return;
    if (queued.any((item) => item.id == report.id)) return;
    if (pending.any((item) => item.fingerprint == report.fingerprint)) return;
    pending.add(report);
  }

  CrashReport preview(CrashReport report, {String? reply}) {
    final address = reply != null && crashEmailOk(reply) ? reply.trim() : null;
    return report.copyWith(
      version: crashVersion(version),
      system: crashSystems.contains(system) ? system : report.system,
      os: crashOsToken(os),
      build: report.build == crashBuildUnknown ? crashBuild(build) : report.build,
      quiet: quiet.take(crashQuietMax).toList(),
      reply: address,
      clearReply: address == null,
    );
  }

  Future<void> dismiss(String id) async {
    pending.removeWhere((item) => item.id == id);
    _remember(id);
    await save();
  }

  Future<void> queue(CrashReport report) async {
    pending.removeWhere((item) => item.id == report.id);
    if (!queued.any((item) => item.id == report.id)) queued.add(report);
    _remember(report.id);
    await save();
  }

  Future<void> dropQueued(String id) async {
    queued.removeWhere((item) => item.id == id);
    await save();
  }

  Future<void>? _saving;
  bool _dirty = false;

  Future<void> save() {
    _dirty = true;
    return _saving ??= _write().whenComplete(() {
      _saving = null;
      if (_dirty) return save();
    });
  }

  Future<void> _write() async {
    _dirty = false;
    final file = _state;
    if (file == null) return;
    try {
      file.parent.createSync(recursive: true);
      final body = jsonEncode({
        'v': 1,
        'seen': seen.take(seenMax).toList(),
        'quiet': [for (final item in quiet) item.toJson()],
        'pending': [for (final report in pending) report.toJson()],
        'queued': [for (final report in queued) report.toJson()],
      });
      file.writeAsStringSync(body, flush: true);
    } catch (_) {}
  }

  void _remember(String id) {
    if (!seen.contains(id)) seen.add(id);
    while (seen.length > seenMax) {
      seen.removeAt(0);
    }
  }

  List<CrashReport> _reports(Object? decoded) {
    if (decoded is! List) return const [];
    final reports = <CrashReport>[];
    for (final item in decoded) {
      final report = crashReportFromJson(
        item,
        system: system,
        version: version,
        os: os,
      );
      if (report != null) reports.add(report);
    }
    return reports;
  }
}

String _quietKey(CrashQuiet item) {
  final frame = item.frames.isEmpty
      ? ''
      : '${item.frames.first.module}+${item.frames.first.offset}';
  return '${item.type}|${item.code}|$frame';
}

void _delete(File file) {
  try {
    if (file.existsSync()) file.deleteSync();
  } catch (_) {}
}
