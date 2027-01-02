import 'dart:convert';
import 'dart:math';

/// A crash report's words, and nothing else.
///
/// Mirrors `packages/contract/src/crashes.ts`. The body is these fields and
/// no others, so a note, a title, a search, a token or a full address cannot
/// ride along. An exception's own message is never a field: it often carries
/// the text it failed on. Stack lines are a module basename and an offset.
const crashFrameMax = 32;
const crashQuietMax = 20;
const crashTop = 8;
const crashBodyMax = 48 * 1024;

const crashBuildUnknown = '00000000';

const crashKinds = ['closed', 'native', 'unresponsive', 'start', 'bug'];
const crashSystems = ['mac', 'windows', 'linux', 'iphone', 'ipad', 'android'];

const crashKindLabels = {
  'closed': 'The app closed',
  'native': 'A native part closed',
  'unresponsive': 'The app stopped answering',
  'start': 'The app closed as it opened',
  'bug': 'Sent with a bug report',
};

const crashSystemLabels = {
  'mac': 'Mac',
  'windows': 'Windows',
  'linux': 'Linux',
  'iphone': 'iPhone',
  'ipad': 'iPad',
  'android': 'Android',
};

final crashModulePattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$');
final crashOffsetPattern = RegExp(r'^[0-9a-f]{1,16}$');
final crashBuildPattern = RegExp(r'^[0-9a-f]{8,64}$');
final crashTypePattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._]{0,79}$');
final crashCodePattern = RegExp(r'^[a-z][a-z0-9-]{0,31}$');
final crashSignalPattern = RegExp(r'^(SIG[A-Z]{3,8}|[0-9a-f]{8})$');
final crashOsPattern = RegExp(r'^[0-9A-Za-z][0-9A-Za-z.+-]{0,31}$');
final crashVersionPattern = RegExp(r'^[0-9A-Za-z][0-9A-Za-z.+-]{0,31}$');
final crashIdPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);
final _emailShape = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

const _codes = {
  'FormatException': 'format',
  'StateError': 'state',
  'ArgumentError': 'argument',
  'RangeError': 'range',
  'TypeError': 'type',
  'CastError': 'cast',
  'UnimplementedError': 'unimplemented',
  'UnsupportedError': 'unsupported',
  'AssertionError': 'assertion',
  'StackOverflowError': 'overflow',
  'OutOfMemoryError': 'out-of-memory',
  'ConcurrentModificationError': 'concurrent',
  'TimeoutException': 'timeout',
  'NoSuchMethodError': 'missing',
  'LateError': 'late',
  'LateInitializationError': 'late',
  'FileSystemException': 'io',
  'PathNotFoundException': 'io',
  'PathAccessException': 'io',
  'SocketException': 'io',
  'HttpException': 'io',
  'HandshakeException': 'io',
  'TlsException': 'io',
  'CertificateException': 'io',
  'OSError': 'os',
  'FlutterError': 'render',
  'PlatformException': 'platform',
  'MissingPluginException': 'plugin',
  'JsonUnsupportedObjectError': 'json',
  'JsonCyclicError': 'json',
  'IntegerDivisionByZeroException': 'zero',
};

/// A new id. The server treats a retry of the same id as the same report.
String crashId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

bool crashIdOk(String id) => crashIdPattern.hasMatch(id.toLowerCase());

String crashVersion(String raw) {
  final value = raw.trim();
  return crashVersionPattern.hasMatch(value) ? value : 'unknown';
}

/// One token from an OS version string. The rest of the string can be a
/// sentence, and a sentence cannot be a field.
String crashOsToken(String raw) {
  final numbered = RegExp(r'[0-9]+(?:\.[0-9]+){0,3}').firstMatch(raw);
  final token = numbered?.group(0);
  if (token != null && crashOsPattern.hasMatch(token)) return token;
  return 'unknown';
}

String crashBuild(String? raw) {
  if (raw == null) return crashBuildUnknown;
  final value = raw.trim().toLowerCase();
  return crashBuildPattern.hasMatch(value) ? value : crashBuildUnknown;
}

bool crashEmailOk(String email) {
  final value = email.trim();
  return value.length <= 320 && _emailShape.hasMatch(value);
}

String crashTypeOf(Object error) {
  final name = error.runtimeType.toString();
  return crashTypePattern.hasMatch(name) ? name : 'Error';
}

/// A fixed code of ours. Never the exception's own words.
String crashCodeOf(Object error) {
  return _codes[error.runtimeType.toString()] ?? 'unknown';
}

class CrashFrame {
  const CrashFrame({required this.module, required this.offset, this.build});

  final String module;
  final String offset;
  final String? build;

  Map<String, Object?> toJson() => {
    'module': module,
    'offset': offset,
    if (build != null) 'build': build,
  };
}

class CrashQuiet {
  const CrashQuiet({
    required this.type,
    required this.code,
    required this.count,
    required this.frames,
  });

  final String type;
  final String code;
  final int count;
  final List<CrashFrame> frames;

  Map<String, Object?> toJson() => {
    'type': type,
    'code': code,
    'count': count,
    'frames': [for (final frame in frames) frame.toJson()],
  };
}

class CrashReport {
  const CrashReport({
    required this.id,
    required this.kind,
    required this.system,
    required this.version,
    required this.os,
    required this.build,
    required this.frames,
    required this.quiet,
    this.signal,
    this.type,
    this.code,
    this.reply,
  });

  final String id;
  final String kind;
  final String system;
  final String version;
  final String os;
  final String? signal;
  final String? type;
  final String? code;
  final String build;
  final List<CrashFrame> frames;
  final List<CrashQuiet> quiet;
  final String? reply;

  /// Kind, system, signal or type and code, and the top frames. The same
  /// inputs the server groups on, so two collectors of one crash collapse.
  String get fingerprint {
    final top = frames
        .take(crashTop)
        .map((frame) => '${frame.module}+${frame.offset}')
        .join(',');
    return '$kind|$system|${signal ?? ''}|${type ?? ''}|${code ?? ''}|$top';
  }

  bool get sendable {
    if (!crashIdOk(id) || !crashKinds.contains(kind)) return false;
    if (!crashSystems.contains(system)) return false;
    if (!crashVersionPattern.hasMatch(version)) return false;
    if (!crashOsPattern.hasMatch(os) || !crashBuildPattern.hasMatch(build)) {
      return false;
    }
    if (kind == 'native' && (signal == null || !crashSignalPattern.hasMatch(signal!))) {
      return false;
    }
    if (signal != null && !crashSignalPattern.hasMatch(signal!)) return false;
    if (kind != 'native' && kind != 'unresponsive' && type == null) return false;
    if (type != null && !crashTypePattern.hasMatch(type!)) return false;
    if (code != null && !crashCodePattern.hasMatch(code!)) return false;
    if (frames.length > crashFrameMax || quiet.length > crashQuietMax) return false;
    if (reply != null && !crashEmailOk(reply!)) return false;
    return true;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'system': system,
    'version': version,
    'os': os,
    if (signal != null) 'signal': signal,
    if (type != null) 'type': type,
    if (code != null) 'code': code,
    'build': build,
    'frames': [for (final frame in frames) frame.toJson()],
    'quiet': [for (final item in quiet) item.toJson()],
    if (reply != null) 'reply': reply,
  };

  CrashReport copyWith({
    String? version,
    String? system,
    String? os,
    String? build,
    List<CrashQuiet>? quiet,
    String? reply,
    bool clearReply = false,
  }) {
    return CrashReport(
      id: id,
      kind: kind,
      system: system ?? this.system,
      version: version ?? this.version,
      os: os ?? this.os,
      signal: signal,
      type: type,
      code: code,
      build: build ?? this.build,
      frames: frames,
      quiet: quiet ?? this.quiet,
      reply: clearReply ? null : (reply ?? this.reply),
    );
  }
}

/// The bytes that would be posted. Trimmed under the server's size cap by
/// dropping earlier errors first, never by cutting a field in half.
String crashBytes(CrashReport report) {
  var current = report;
  var body = jsonEncode(current.toJson());
  if (body.length <= crashBodyMax) return body;
  final quiet = [...current.quiet];
  while (body.length > crashBodyMax && quiet.isNotEmpty) {
    final last = quiet.removeLast();
    if (last.frames.isNotEmpty) {
      quiet.add(
        CrashQuiet(
          type: last.type,
          code: last.code,
          count: last.count,
          frames: const [],
        ),
      );
    }
    current = current.copyWith(quiet: quiet);
    body = jsonEncode(current.toJson());
    if (last.frames.isEmpty) continue;
  }
  while (body.length > crashBodyMax && current.frames.length > crashTop) {
    current = CrashReport(
      id: current.id,
      kind: current.kind,
      system: current.system,
      version: current.version,
      os: current.os,
      signal: current.signal,
      type: current.type,
      code: current.code,
      build: current.build,
      frames: current.frames.take(crashTop).toList(),
      quiet: current.quiet,
      reply: current.reply,
    );
    body = jsonEncode(current.toJson());
  }
  return body;
}

/// What the person is shown before they send. Every value in [report] is
/// here, apart from the kind and the system, which are shown as plain words.
List<String> crashLines(CrashReport report) {
  final lines = <String>[
    'What happened: ${crashKindLabels[report.kind] ?? 'The app closed'}',
    'Device: ${crashSystemLabels[report.system] ?? report.system}',
    'Report: ${report.id}',
    'Version: ${report.version}',
    'Device version: ${report.os}',
    'Build: ${report.build}',
  ];
  if (report.signal != null) lines.add('Signal: ${report.signal}');
  if (report.type != null) lines.add('Type: ${report.type}');
  if (report.code != null) lines.add('Code: ${report.code}');
  if (report.frames.isEmpty) {
    lines.add('Where it stopped: nothing we could read');
  } else {
    lines.add('Where it stopped:');
    for (final frame in report.frames) {
      final build = frame.build == null ? '' : ' (${frame.build})';
      lines.add('  ${frame.module} + ${frame.offset}$build');
    }
  }
  for (final item in report.quiet) {
    final times = item.count == 1 ? 'time' : 'times';
    lines.add('Earlier: ${item.type}, ${item.code}, ${item.count} $times');
    for (final frame in item.frames) {
      lines.add('  ${frame.module} + ${frame.offset}');
    }
  }
  if (report.reply != null) lines.add('Write back: ${report.reply}');
  return lines;
}

CrashFrame? crashFrame({
  required String module,
  required String offset,
  String? build,
}) {
  if (!crashModulePattern.hasMatch(module)) return null;
  final cleaned = crashOffset(offset);
  if (cleaned == null) return null;
  final buildId = build == null ? null : _buildOrNull(build);
  return CrashFrame(module: module, offset: cleaned, build: buildId);
}

String? crashOffset(String raw) {
  var value = raw.trim().toLowerCase();
  if (value.startsWith('0x')) value = value.substring(2);
  if (!RegExp(r'^[0-9a-f]{1,16}$').hasMatch(value)) return null;
  value = value.replaceFirst(RegExp(r'^0+'), '');
  return value.isEmpty ? '0' : value;
}

String? crashSignal(String? raw) {
  if (raw == null) return null;
  final value = raw.trim();
  if (crashSignalPattern.hasMatch(value)) return value;
  final hex = value.toLowerCase().replaceFirst(RegExp(r'^0x'), '');
  if (RegExp(r'^[0-9a-f]{8}$').hasMatch(hex)) return hex;
  const names = {
    '4': 'SIGILL',
    '5': 'SIGTRAP',
    '6': 'SIGABRT',
    '7': 'SIGBUS',
    '8': 'SIGFPE',
    '11': 'SIGSEGV',
  };
  return names[value];
}

/// Frames from a Dart [stack]. A `file:` frame is dropped whole: its name
/// can be a note. A `package:` or `dart:` frame keeps the file's basename
/// and the line, never the function name.
List<CrashFrame> crashFramesFromStack(StackTrace? stack) {
  if (stack == null) return const [];
  return crashFramesFromTrace(stack.toString());
}

/// Frames from a Dart stack, a Java trace, an ANR dump or a tombstone.
/// Only stack lines. A message, a subject line or a view line cannot match.
List<CrashFrame> crashFramesFromTrace(String trace) {
  final frames = <CrashFrame>[];
  final seen = <String>{};
  void add(CrashFrame? frame) {
    if (frame == null || frames.length >= crashFrameMax) return;
    if (!seen.add('${frame.module}+${frame.offset}')) return;
    frames.add(frame);
  }

  for (final line in trace.split('\n')) {
    if (frames.length >= crashFrameMax) break;
    add(_dartFrame(line));
    add(_virtFrame(line));
    add(_javaFrame(line));
    add(_nativeFrame(line));
  }
  return frames;
}

CrashQuiet? crashQuietFrom(Object error, StackTrace? stack) {
  final type = crashTypeOf(error);
  final code = crashCodeOf(error);
  if (!crashTypePattern.hasMatch(type) || !crashCodePattern.hasMatch(code)) {
    return null;
  }
  return CrashQuiet(
    type: type,
    code: code,
    count: 1,
    frames: crashFramesFromStack(stack).take(crashTop).toList(),
  );
}

/// A Dart error that closed the app as it opened, or a native record Dart
/// re-checked. [kind] is `start` or `closed`. The message is not read.
CrashReport crashFromError({
  required String kind,
  required Object error,
  StackTrace? stack,
  required String system,
  required String version,
  required String os,
  String? build,
  String? id,
}) {
  return CrashReport(
    id: id != null && crashIdOk(id) ? id.toLowerCase() : crashId(),
    kind: crashKinds.contains(kind) ? kind : 'closed',
    system: crashSystems.contains(system) ? system : 'linux',
    version: crashVersion(version),
    os: crashOsToken(os),
    type: crashTypeOf(error),
    code: crashCodeOf(error),
    build: crashBuild(build),
    frames: crashFramesFromStack(stack),
    quiet: const [],
  );
}

/// A record a native handler wrote. Re-checked here. A path, a message, a
/// title or any other extra field is ignored, and a frame that is not a
/// basename and an offset is dropped.
CrashReport? crashFromNative(
  Map<Object?, Object?> raw, {
  required String system,
  required String version,
  required String os,
  String? build,
}) {
  final kind = raw['kind'];
  if (kind is! String || !crashKinds.contains(kind) || kind == 'bug') {
    return null;
  }
  final id = raw['id'];
  final signal = crashSignal(raw['signal'] is String ? raw['signal'] as String : null) ??
      _signalFromTrace(raw['trace']);
  if (kind == 'native' && signal == null) return null;
  final type = _typeField(raw['type']);
  final code = _codeField(raw['code']);
  final resolvedType = type ??
      (kind == 'native' || kind == 'unresponsive' ? null : 'Error');
  final resolvedCode = code ??
      (resolvedType == 'Error' && kind != 'native' ? 'unknown' : code);
  final frames = <CrashFrame>[];
  final listed = raw['frames'];
  if (listed is List) {
    for (final item in listed) {
      if (frames.length >= crashFrameMax) break;
      final frame = _frameFromMap(item);
      if (frame != null) frames.add(frame);
    }
  }
  final trace = raw['trace'];
  if (trace is String) {
    for (final frame in crashFramesFromTrace(trace)) {
      if (frames.length >= crashFrameMax) break;
      if (frames.any((have) => have.module == frame.module && have.offset == frame.offset)) {
        continue;
      }
      frames.add(frame);
    }
  }
  return CrashReport(
    id: id is String && crashIdOk(id) ? id.toLowerCase() : crashId(),
    kind: kind,
    system: crashSystems.contains(system) ? system : 'linux',
    version: crashVersion(version),
    os: crashOsToken(os),
    signal: signal,
    type: resolvedType,
    code: resolvedCode,
    build: crashBuild(raw['build'] is String ? raw['build'] as String : build),
    frames: frames,
    quiet: const [],
  );
}

/// What a bug report can attach. The same fields as a crash, kind `bug`,
/// which the server stores and does not mail.
CrashReport crashBug({
  required String system,
  required String version,
  required String os,
  String? build,
  List<CrashQuiet> quiet = const [],
  List<CrashFrame> frames = const [],
  String? reply,
  String? id,
}) {
  final latest = quiet.isEmpty ? null : quiet.last;
  return CrashReport(
    id: id != null && crashIdOk(id) ? id.toLowerCase() : crashId(),
    kind: 'bug',
    system: crashSystems.contains(system) ? system : 'linux',
    version: crashVersion(version),
    os: crashOsToken(os),
    type: latest?.type ?? 'Report',
    code: latest?.code ?? 'none',
    build: crashBuild(build),
    frames: frames.take(crashFrameMax).toList(),
    quiet: quiet.take(crashQuietMax).toList(),
    reply: reply != null && crashEmailOk(reply) ? reply.trim() : null,
  );
}

CrashReport? crashReportFromJson(
  Object? decoded, {
  required String system,
  required String version,
  required String os,
}) {
  if (decoded is! Map) return null;
  final raw = <Object?, Object?>{};
  decoded.forEach((key, value) {
    raw[key] = value;
  });
  final kind = raw['kind'];
  if (kind == 'bug') {
    final frames = <CrashFrame>[];
    final listed = raw['frames'];
    if (listed is List) {
      for (final item in listed) {
        final frame = _frameFromMap(item);
        if (frame != null) frames.add(frame);
      }
    }
    return crashBug(
      system: system,
      version: version,
      os: os,
      build: raw['build'] is String ? raw['build'] as String : null,
      frames: frames,
      quiet: _quietFrom(raw['quiet']),
      reply: raw['reply'] is String ? raw['reply'] as String : null,
      id: raw['id'] is String ? raw['id'] as String : null,
    );
  }
  return crashFromNative(raw, system: system, version: version, os: os);
}

List<CrashQuiet> crashQuietListFrom(Object? decoded) {
  if (decoded is! List) return const [];
  return _quietFrom(decoded);
}

String? _buildOrNull(String raw) {
  final value = raw.trim().toLowerCase();
  return crashBuildPattern.hasMatch(value) ? value : null;
}

String? _typeField(Object? raw) {
  if (raw is! String || !crashTypePattern.hasMatch(raw)) return null;
  return raw;
}

String? _codeField(Object? raw) {
  if (raw is! String || !crashCodePattern.hasMatch(raw)) return null;
  return raw;
}

String? _signalFromTrace(Object? trace) {
  if (trace is! String) return null;
  final named = RegExp(r'\bsignal\s+\d+\s+\((SIG[A-Z]{3,8})\)').firstMatch(trace);
  if (named != null) return named.group(1);
  return null;
}

CrashFrame? _frameFromMap(Object? item) {
  if (item is! Map) return null;
  final module = item['module'];
  final offset = item['offset'];
  if (module is! String || offset is! String) return null;
  final build = item['build'];
  return crashFrame(
    module: module,
    offset: offset,
    build: build is String ? build : null,
  );
}

List<CrashQuiet> _quietFrom(Object? decoded) {
  if (decoded is! List) return const [];
  final quiet = <CrashQuiet>[];
  for (final item in decoded) {
    if (quiet.length >= crashQuietMax) break;
    if (item is! Map) continue;
    final type = item['type'];
    final code = item['code'];
    final count = item['count'];
    if (type is! String || code is! String || count is! int) continue;
    if (!crashTypePattern.hasMatch(type) || !crashCodePattern.hasMatch(code)) {
      continue;
    }
    if (count < 1 || count > 10000) continue;
    final frames = <CrashFrame>[];
    final listed = item['frames'];
    if (listed is List) {
      for (final frame in listed) {
        if (frames.length >= crashTop) break;
        final parsed = _frameFromMap(frame);
        if (parsed != null) frames.add(parsed);
      }
    }
    quiet.add(CrashQuiet(type: type, code: code, count: count, frames: frames));
  }
  return quiet;
}

final _dartUri = RegExp(r'(package:|dart:)([^\s()]+)');
final _javaAt = RegExp(
  r'^\s*at\s+[\w.$<>]+\(([^():\s]+\.(?:kt|java|kts)):(\d+)\)',
);
final _nativePc = RegExp(r'\bpc\s+([0-9a-fA-F]{1,16})\s+(\S+)');
final _library = RegExp(r'\.(so|dylib|dll|exe)$', caseSensitive: false);
final _virt = RegExp(r'\bvirt\s+([0-9a-fA-F]{1,16})\b');

CrashFrame? _dartFrame(String line) {
  if (line.contains('file:')) return null;
  final match = _dartUri.firstMatch(line);
  if (match == null) return null;
  final body = match.group(2)!;
  final lineNo = RegExp(r':(\d+)(?::\d+)?$').firstMatch(body);
  if (lineNo == null) return null;
  final path = body.substring(0, lineNo.start);
  final name = path.split('/').last;
  if (!name.endsWith('.dart') || !crashModulePattern.hasMatch(name)) return null;
  final offset = crashOffset(int.parse(lineNo.group(1)!).toRadixString(16));
  if (offset == null) return null;
  return CrashFrame(module: name, offset: offset);
}

CrashFrame? _virtFrame(String line) {
  if (_dartUri.hasMatch(line) && !line.contains('file:')) return null;
  final match = _virt.firstMatch(line);
  if (match == null) return null;
  final offset = crashOffset(match.group(1)!);
  if (offset == null) return null;
  return CrashFrame(module: 'app', offset: offset);
}

CrashFrame? _javaFrame(String line) {
  final match = _javaAt.firstMatch(line);
  if (match == null) return null;
  final name = match.group(1)!;
  if (!crashModulePattern.hasMatch(name)) return null;
  final number = int.tryParse(match.group(2)!);
  if (number == null || number < 0) return null;
  final offset = crashOffset(number.toRadixString(16));
  if (offset == null) return null;
  return CrashFrame(module: name, offset: offset);
}

CrashFrame? _nativeFrame(String line) {
  final match = _nativePc.firstMatch(line);
  if (match == null) return null;
  final base = match.group(2)!.split(RegExp(r'[/\\]')).last;
  if (!_library.hasMatch(base) || !crashModulePattern.hasMatch(base)) return null;
  final offset = crashOffset(match.group(1)!);
  if (offset == null) return null;
  final build = RegExp(r'BuildId:\s*([0-9a-fA-F]{8,64})').firstMatch(line);
  return CrashFrame(
    module: base,
    offset: offset,
    build: build == null ? null : _buildOrNull(build.group(1)!),
  );
}
