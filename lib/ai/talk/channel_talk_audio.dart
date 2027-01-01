import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';

import '../../audio/in_app_sound.dart';
import '../../core/platform.dart';
import 'talk_audio.dart';

/// A talk's sound through the app's own code on Android, iOS, macOS and
/// Windows: the microphone and Kapy's voice as a
/// call has them, so the system takes the voice back out of what the
/// microphone hears.
class ChannelTalkAudio implements TalkAudio {
  ChannelTalkAudio({
    @visibleForTesting Future<bool> Function()? allowed,
    @visibleForTesting bool? showsOutside,
  }) : _allowed = allowed,
       _showsOutside = showsOutside;

  final bool? _showsOutside;

  static const MethodChannel _channel = MethodChannel('kapynotes/talk_audio');
  static const EventChannel _sound = EventChannel('kapynotes/talk_audio/sound');

  final Future<bool> Function()? _allowed;

  /// What [play] has queued and the native side has been told of, by turn,
  /// so [stop] can answer at once while the native side reports later.
  final Map<int, Duration> _queued = {};
  final Stopwatch _since = Stopwatch();
  int? _turn;

  @override
  Future<bool> allowed() async {
    final allowed = _allowed;
    if (allowed != null) return allowed();
    if (AppPlatform.isWindows) {
      return await _channel.invokeMethod<bool>('allowed') ?? false;
    }
    final recorder = AudioRecorder();
    try {
      return await recorder.hasPermission();
    } finally {
      unawaited(recorder.dispose());
    }
  }

  @override
  Future<Stream<Uint8List>> hear() async {
    _listenForPresses();
    try {
      if (await _channel.invokeMethod<bool>('hear') != true) {
        throw StateError('the microphone did not open');
      }
    } on PlatformException catch (error) {
      if (error.code == 'microphoneRefused') {
        throw const TalkMicrophoneRefused();
      }
      rethrow;
    }
    return _sound.receiveBroadcastStream().map(
      (frame) => frame is Uint8List ? frame : Uint8List(0),
    );
  }

  @override
  void play(int turn, Uint8List pcm) {
    if (_turn != turn) {
      _turn = turn;
      _since
        ..reset()
        ..start();
    }
    _queued[turn] = (_queued[turn] ?? Duration.zero) + _lengthOf(pcm);
    unawaited(_channel.invokeMethod<void>('play', {'turn': turn, 'pcm': pcm}));
  }

  /// The connecting ring, on its own player. Never a voice turn, so [play]
  /// and [stop] leave it alone, and it is never queued as one.
  @override
  void ring(Uint8List? pcm) {
    unawaited(_channel.invokeMethod<void>('ring', {'pcm': pcm}));
  }

  static Duration _lengthOf(Uint8List pcm) =>
      Duration(microseconds: pcm.length * 1000000 ~/ 48000);

  /// Stops [turn] at once; the native side says how much of it was heard.
  @override
  Future<Duration> stop(int turn) async {
    _queued.remove(turn);
    if (_turn == turn) _turn = null;
    _since.stop();
    final ms = await _channel.invokeMethod<int>('stop', {'turn': turn});
    return Duration(milliseconds: ms ?? 0);
  }

  @override
  bool get playing {
    final turn = _turn;
    if (turn == null) return false;
    return _since.elapsed < (_queued[turn] ?? Duration.zero);
  }

  /// Shown as an ongoing notification on Android (TalkService.kt) and a Live
  /// Activity on the iPhone (TalkActivity.swift). The Mac has no place for
  /// it, so it ignores it. The system may refuse either, and the talk goes
  /// on all the same: a refusal never reaches the talk.
  ///
  /// Android shows a talk from the moment its sound starts
  /// ([TalkOutside.starting]), so its microphone service comes to the front
  /// while the app is still in front. The iPhone shows the same wait on its
  /// Live Activity, and keeps a locked talk going by its sound alone.
  @override
  void showOutside(TalkOutside state, {required DateTime began}) {
    if (!_outside) return;
    if (state == TalkOutside.starting &&
        !AppPlatform.isAndroid &&
        !AppPlatform.isIOS) {
      return;
    }
    unawaited(
      _outsideSaid(
        _channel.invokeMethod<void>('showOutside', {
          'state': state.name,
          'began': began.millisecondsSinceEpoch,
        }),
      ),
    );
  }

  @override
  void hideOutside() {
    if (!_outside) return;
    unawaited(_outsideSaid(_channel.invokeMethod<void>('hideOutside')));
  }

  static Future<void> _outsideSaid(Future<void> asked) async {
    try {
      await asked;
    } on PlatformException catch (error) {
      debugPrint(
        'KapyNotes: talk: the system refused the talk outside the '
        'app (${error.code})',
      );
    }
  }

  @override
  Future<bool> carryOn() async =>
      await _channel.invokeMethod<bool>('carryOn') ?? false;

  @override
  Stream<TalkPress> get presses => _presses.stream;

  bool get _outside =>
      _showsOutside ?? (AppPlatform.isAndroid || AppPlatform.isIOS);

  final StreamController<TalkPress> _presses =
      StreamController<TalkPress>.broadcast();

  /// What the native side says was pressed, while this talk's sound is the
  /// channel's: the last talk to open it gets its presses.
  void _listenForPresses() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'pressed') return;
      final press = TalkPress.values.asNameMap()[call.arguments];
      if (press != null) _presses.add(press);
    });
  }

  @override
  Future<void> close({Uint8List? tone}) async {
    if (tone != null && !AppPlatform.isWindows) {
      final turn = _turn;
      if (turn != null) await stop(turn);
      play(talkToneTurn, tone);
      await Future<void>.delayed(_lengthOf(tone));
    }
    _queued.clear();
    _turn = null;
    // The iPhone's sound is given back with the talk, which would end a
    // recording made or played meanwhile.
    await _channel.invokeMethod<void>('close', {
      if (AppPlatform.isWindows && tone != null) 'tone': tone,
      'recording': inAppSound.recording.value || inAppSound.playing.value,
    });
  }
}
