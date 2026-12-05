import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'answer_engine.dart';

/// How a run through the helper ended. The names are the helper's own
/// (`ToolRunner.Outcome` in macos/KapyToolRunner/ToolRunner.swift), and
/// test/ai/tool_runner_swift_test.dart keeps the two the same.
enum HelperOutcome {
  ran,
  refused,
  notInstalled,
  versionChanged,
  timedOut,
  tooLong,
  failed,
}

/// One run, as the helper takes it: a tool by name, never a path, and the
/// arguments local_tools.dart built, which the helper checks against its own
/// copy of the lockdown before it runs anything.
class HelperRequest {
  const HelperRequest({
    required this.tool,
    required this.arguments,
    this.stdin,
    required this.timeout,
    required this.maxOutput,
    this.freshHome = false,
    this.expectedVersion,
    this.runId,
    this.stream = false,
  });

  /// `codex` or `claude`.
  final String tool;
  final List<String> arguments;
  final String? stdin;
  final Duration timeout;
  final int maxOutput;

  /// Run with a new, empty CODEX_HOME: Codex's feature listing.
  final bool freshHome;

  /// What `--version` said when the tool was vetted. The helper runs the
  /// answer only if the program still says exactly this.
  final String? expectedVersion;

  /// What a stop names the run by; a run that can be stopped needs one.
  final String? runId;

  /// Send the output as it is read, and none of it in the result.
  final bool stream;

  Map<String, Object?> toJson() => {
    'tool': tool,
    'arguments': arguments,
    'stdin': stdin,
    'timeoutMs': timeout.inMilliseconds,
    'maxOutput': maxOutput,
    'freshHome': freshHome,
    'expectedVersion': expectedVersion,
    'runId': runId,
    'stream': stream,
  };
}

typedef HelperResult = ({HelperOutcome outcome, int exitCode, String stdout});

/// What runs Codex and Claude Code for an app that is sandboxed and so
/// cannot run them itself.
abstract interface class ToolHelper {
  /// Whether the helper is there and answers: false in a build without one
  /// (the Mac App Store build) or when either side fails the other's
  /// code-signing check.
  Future<bool> available();

  /// Whether the helper that answered sends a run's output as it reads it.
  bool get streams;

  /// Runs [request]. A streamed request's output goes to [onOutput] as the
  /// helper reads it, and [stop] ends the run in the helper, everything it
  /// started included.
  Future<HelperResult> run(
    HelperRequest request, {
    void Function(List<int> chunk)? onOutput,
    AnswerStop? stop,
  });
}

/// KapyToolRunner.xpc, through the `kapynotes/tool_runner` channel
/// (macos/Runner/ToolRunnerClient.swift).
class MacToolHelper implements ToolHelper {
  MacToolHelper([this._channel = const MethodChannel(channelName)]);

  static const String channelName = 'kapynotes/tool_runner';
  final MethodChannel _channel;

  /// Where each streamed run's output goes, by its run id.
  final Map<String, void Function(List<int> chunk)> _outputs = {};

  @override
  bool get streams => _streams;
  bool _streams = false;

  static const HelperResult _failed = (
    outcome: HelperOutcome.failed,
    exitCode: -1,
    stdout: '',
  );

  @override
  Future<bool> available() async {
    try {
      final reply = await _channel.invokeMapMethod<String, Object?>('ping');
      _streams = reply?['streams'] == true;
      return reply?['pong'] == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> _output(MethodCall call) async {
    if (call case MethodCall(
      method: 'output',
      arguments: {'runId': final String id, 'chunk': final Uint8List chunk},
    )) {
      _outputs[id]?.call(chunk);
    }
  }

  @override
  Future<HelperResult> run(
    HelperRequest request, {
    void Function(List<int> chunk)? onOutput,
    AnswerStop? stop,
  }) async {
    final id = request.runId;
    if (id != null && onOutput != null && request.stream) {
      _channel.setMethodCallHandler(_output);
      _outputs[id] = onOutput;
    }
    var ended = false;
    if (id != null && stop != null) {
      unawaited(
        stop.future.then((_) async {
          if (ended) return;
          try {
            await _channel.invokeMethod<void>('stop', id);
          } on PlatformException {
            // The run is over, or the helper is gone with it.
          } on MissingPluginException {
            // No helper: nothing is running.
          }
        }),
      );
    }
    final String? reply;
    try {
      reply = await _channel.invokeMethod<String>(
        'run',
        jsonEncode(request.toJson()),
      );
    } on PlatformException {
      return _failed;
    } on MissingPluginException {
      return _failed;
    } finally {
      ended = true;
      if (id != null) _outputs.remove(id);
    }
    try {
      final body = jsonDecode(reply ?? '');
      if (body is! Map) return _failed;
      final outcome = HelperOutcome.values.asNameMap()[body['outcome']];
      if (outcome == null) return _failed;
      return (
        outcome: outcome,
        exitCode: body['exitCode'] is int ? body['exitCode'] as int : -1,
        stdout: body['stdout'] is String ? body['stdout'] as String : '',
      );
    } on FormatException {
      return _failed;
    }
  }
}
