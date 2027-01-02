import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../sync/contact.dart';
import 'crash_box.dart';
import 'crash_send.dart';
import 'crash_text.dart';

const crashChannelName = 'kapynotes/crashes';

/// One line in main, after the binding. Handlers first, so a crash while
/// opening still leaves a file.
void installCrashHooks() {
  CrashHooks.install();
}

class CrashHooks {
  CrashHooks({CrashBox? box, CrashChannel? channel})
    : box = box ?? _box(),
      channel = channel ?? const MethodCrashChannel();

  static CrashHooks? instance;

  final CrashBox box;
  final CrashChannel channel;
  bool opened = false;
  String version = 'unknown';
  String system = 'linux';
  String os = 'unknown';
  String build = crashBuildUnknown;

  static void install() {
    final hooks = instance ??= CrashHooks();
    hooks._listen();
    unawaited(hooks._readVersion());
  }

  static CrashBox _box() {
    return CrashBox(
      directory: crashDirectory(),
      system: _system(),
      version: 'unknown',
      os: crashOsToken(Platform.operatingSystemVersion),
    );
  }

  void _listen() {
    system = _system();
    os = crashOsToken(Platform.operatingSystemVersion);
    box.system = system;
    box.os = os;
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      _note(details.exception, details.stack);
      previous?.call(details);
    };
    final platform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      _note(error, stack);
      return platform?.call(error, stack) ?? true;
    };
  }

  void _note(Object error, StackTrace? stack) {
    if (!opened) {
      box.writeStart(error, stack);
      return;
    }
    box.note(error, stack);
    box.writeClosing(error, stack);
    unawaited(box.save());
    SchedulerBinding.instance.addPostFrameCallback((_) => box.clearClosing());
  }

  /// Reads what the last launch left, then marks this launch open. A start
  /// file written after this is a crash that did not close the app, and the
  /// next line deletes it.
  Future<void> open() async {
    await box.load();
    box.promoteStart();
    box.promoteClosing();
    final accepted = box.takeInbox();
    final taken = await channel.take();
    final channelIds = <String>[];
    for (final raw in taken) {
      final id = raw['id'];
      if (id is String && crashIdOk(id)) channelIds.add(id.toLowerCase());
      final report = crashFromNative(
        raw,
        system: system,
        version: version,
        os: os,
        build: build,
      );
      if (report == null) continue;
      box.add(report);
      accepted.add(report.id);
    }
    await box.save();
    box.dropInbox(accepted);
    if (channelIds.isNotEmpty) await channel.ack(channelIds);
    opened = true;
    box.clearStart();
    box.clearClosing();
    await _flush();
  }

  Future<void> _readVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final read = info.version.trim();
      if (crashVersionPattern.hasMatch(read)) {
        version = read;
        box.version = read;
      }
      final number = info.buildNumber.trim().toLowerCase();
      if (crashBuildPattern.hasMatch(number)) {
        build = number;
        box.build = number;
      }
    } catch (_) {}
  }

  List<String> bugLines({String? reply}) => crashLines(_bug(reply: reply));

  Future<void> sendBug({String? reply, String? token}) async {
    final report = _bug(reply: reply);
    if (box.pending.isNotEmpty) {
      await box.dismiss(box.pending.first.id);
    }
    await box.queue(report);
    await _flush(token: token);
  }

  CrashReport _bug({String? reply}) {
    return crashBug(
      system: system,
      version: version,
      os: os,
      build: build,
      quiet: box.quiet,
      frames: box.pending.isEmpty ? const [] : box.pending.first.frames,
      reply: reply,
    );
  }

  Future<void> sendReport(CrashReport report, {String? token}) async {
    await box.queue(report);
    await _flush(token: token);
  }

  Future<void> _flush({String? token}) {
    return flushCrashes(box.queued, (id, result) async {
      if (result == CrashSend.sent || result == CrashSend.dropped) {
        await box.dropQueued(id);
      }
    }, token: token);
  }
}

abstract class CrashChannel {
  Future<List<Map<String, Object?>>> take();
  Future<void> ack(List<String> ids);
}

class MethodCrashChannel implements CrashChannel {
  const MethodCrashChannel();

  static const _channel = MethodChannel(crashChannelName);

  @override
  Future<List<Map<String, Object?>>> take() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('take');
      if (raw == null) return const [];
      return [
        for (final item in raw)
          if (item is Map)
            Map<String, Object?>.from(
              item.map((key, value) => MapEntry(key.toString(), value)),
            )
          else if (item is String)
            ..._mapFromJson(item),
      ];
    } on MissingPluginException {
      return const [];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> ack(List<String> ids) async {
    try {
      await _channel.invokeMethod<void>('ack', ids);
    } catch (_) {}
  }
}

List<Map<String, Object?>> _mapFromJson(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const [];
    return [
      Map<String, Object?>.from(
        decoded.map((key, value) => MapEntry(key.toString(), value)),
      ),
    ];
  } catch (_) {
    return const [];
  }
}

String _system() {
  try {
    return contactSystem();
  } catch (_) {
    return 'linux';
  }
}
