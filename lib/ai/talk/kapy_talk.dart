import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../../audio/in_app_sound.dart';
import 'talk_audio.dart';
import 'talk_hearing.dart';
import 'talk_ring.dart';
import 'talk_voice.dart';
import 'talk_protocol.dart';
import 'talk_socket.dart';
import 'talk_wake.dart';

/// What a talk needs from the rest of Kapy AI: what Kapy may read, and what
/// to do with an answer.
abstract class TalkHost {
  /// What the person speaks, when the app knows; the listener works it out
  /// otherwise.
  String? get lang;

  /// What Kapy reads for the next turn, as `/voice/ws` takes it
  /// (`VoiceContext`), the notes picked for [heard]: what the person has
  /// said of the turn so far, empty before they speak.
  Map<String, Object?> context(String heard);

  /// Makes what [done] asks for [question], and keeps both in the talk's
  /// chat. Returns the id of the answer kept, whose card and Undo the talk
  /// shows.
  Future<String?> answered(String question, TalkDone done);

  /// The person cut in on the answer kept as [answerId] after it was whole:
  /// it keeps only [heard] of its words, and what it made stays made.
  Future<void> heardOnly(String answerId, String heard);
}

/// How a talk opens. [ask]: the person speaks first, about their notes.
/// [day]: the call from the evening question, where Kapy asks how their
/// day was and then mostly listens; it reads no notes and changes nothing.
enum TalkOpening { ask, day }

/// Where a talk is.
enum TalkPhase { opening, listening, thinking, speaking, paused, ended }

/// One thing said in a talk.
class TalkLine {
  TalkLine({required this.kapy, required this.turn, this.text = ''});

  final bool kapy;
  final int turn;
  String text;

  /// Kapy's line the person cut in on: [text] is what they heard of it.
  bool cut = false;

  /// Kapy couldn't answer this turn.
  bool failed = false;

  /// The answer kept in the chat, once made, for its card and Undo.
  String? answerId;
}

/// What was heard of an answer the person cut in on, trailing off: "…to
/// skip…", the sentence's own stop or comma given up for the ellipsis. One
/// heard up to a question or an exclamation keeps it as it is.
String trailedOff(String heard) {
  final text = heard.trimRight();
  if (text.endsWith('?') || text.endsWith('!')) return text;
  return '${text.replaceFirst(RegExp(r'[.,;:]+$'), '')}…';
}

/// Why a talk couldn't start, or ended, in the person's terms.
enum TalkStop {
  ended,
  noMicrophone,
  microphoneDenied,
  offline,
  signedOut,
  proNeeded,
  notOffered,
  notNow,
  elsewhere,
  usedUp,
  tooLong,
  quiet,
  replaced,
  lost,
}

/// A talk with Kapy AI, from opening the socket to its end: the phase, what
/// was said, the talk time left, and the sound both ways.
///
/// Kapy's answer to a turn comes as words and voice while it is written, and
/// once whole as what to make, which goes to [TalkHost.answered] like a typed
/// answer's changes. The person cutting in stops the voice at once, and the
/// server is told how much of it was heard.
class KapyTalk extends ChangeNotifier {
  KapyTalk({
    required TalkConnector connect,
    required TalkAudio audio,
    required TalkHost host,
    Duration contextWait = const Duration(milliseconds: 100),
    DateTime Function()? now,
    double speed = 1,
    ValueChanged<double>? onSpeed,
    Stream<void>? networkChanges,
    this.opening = TalkOpening.ask,
    this.voice,
    TalkSensitivity sensitivity = TalkSensitivity.normal,
  }) : _connect = connect,
       _listen = TalkHearing(sensitivity),
       _networkChanges = networkChanges,
       _audio = audio,
       _voice = TalkVoice(audio, speed: speed),
       _host = host,
       _contextWait = contextWait,
       _now = now ?? clock.now,
       _onSpeed = onSpeed;

  final TalkConnector _connect;
  final Stream<void>? _networkChanges;

  /// How the talk opens, told to the server as it starts.
  final TalkOpening opening;

  /// The voice this call uses, when the person has picked one. Absent, the
  /// server uses its own. Sent with the greeting too.
  final String? voice;

  /// Whether the connecting ring is playing. Its own player, never a turn.
  bool get ringing => _ringing;
  bool _ringing = false;
  final TalkAudio _audio;
  final TalkVoice _voice;
  final TalkHost _host;
  final ValueChanged<double>? _onSpeed;

  /// How long after the last new word the notes those words pick are sent,
  /// so the server has them when it asks ahead at the person's pause.
  final Duration _contextWait;
  final DateTime Function() _now;

  TalkConnection? _connection;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  /// What listens to the socket, apart: a rejoin replaces them.
  final List<StreamSubscription<Object?>> _connectionSubscriptions = [];

  /// What a rejoin names, from `ready`, and the last numbered frame got.
  String? _talkId;
  int _lastNumber = 0;

  /// The latest turn whose voice came, and how many bytes of it.
  ({int turn, int bytes})? _heard;

  /// When anything last came from the server.
  DateTime _lastHeard = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _deadCheck;

  /// Whether the connection was lost and the talk is rejoining it: the
  /// sound and the words stay, and nothing is sent meanwhile.
  bool get reconnecting => _reconnecting;
  bool _reconnecting = false;
  DateTime? _lostAt;

  /// Hidden Notes closed while the socket was gone. Said once, right after
  /// the next rejoin, and not at all if the talk is already over.
  bool _hiddenLeft = false;

  /// While paused after a quiet spell: what listens for the person's voice,
  /// on the phone alone, and whether it has carried the talk on.
  TalkWake? _wake;
  bool _waking = false;
  Timer? _alive;
  Timer? _contextTimer;
  Timer? _hearingCheck;
  DateTime _lastSent = DateTime.fromMillisecondsSinceEpoch(0);
  String? _contextSent;

  TalkPhase _phase = TalkPhase.opening;
  TalkPhase get phase => _phase;

  bool _muted = false;
  bool get muted => _muted;

  /// Whether the microphone is held off while the app plays a recording
  /// aloud, which Kapy would hear as the person, or makes one. It comes back
  /// by itself, to what the person's own Mute says.
  bool get heldOff => _heldOff || _recording;
  bool _heldOff = false;

  /// Whether the app records, which always goes before the talk: Kapy
  /// neither hears nor says anything until it stops.
  bool get recording => _recording;
  bool _recording = false;

  /// Whether nothing the microphone hears is sent: the person's own Mute, or
  /// a recording playing or being made.
  bool get silent => _muted || heldOff;

  DateTime? _micAt;

  ({bool kapy, double level}) get voiceLevel {
    if (_reconnecting || _phase == TalkPhase.paused || _stopped != null) {
      return (kapy: false, level: 0);
    }
    final mic = _micAt;
    final speech =
        !silent && mic != null && _now().difference(mic).inMilliseconds < 160
        ? _listen.speechLevel
        : 0.0;
    if (speech > 0) return (kapy: false, level: speech);
    final level = _recording ? 0.0 : _voice.level;
    return (kapy: level > 0, level: level);
  }

  /// Whether the talk says it is muted, in place of listening or speaking.
  bool get showsMuted => switch (_phase) {
    TalkPhase.listening => silent,
    TalkPhase.speaking => _recording,
    _ => false,
  };

  /// Whether the microphone, open and neither muted nor paused, has sent
  /// nothing at all for [unheardAfter]: Kapy can't hear the person, and the
  /// talk says so until sound comes.
  bool get cannotHear => _cannotHear;
  bool _cannotHear = false;

  /// How long a microphone may send nothing before the talk says so, and
  /// before the talk starts the phone's sound again.
  static const Duration unheardAfter = Duration(seconds: 5);
  static const Duration _restartAfter = Duration(seconds: 2);

  /// Seconds in a row the microphone sent nothing, and that it sent only
  /// silence, for the log.
  int _secondsUnheard = 0;
  int _secondsNoFrames = 0;
  int _secondsSilent = 0;
  int _frames = 0;
  bool _soundThisSecond = false;
  bool _framesThisSecond = false;

  /// How fast Kapy speaks, at the same pitch: one of [talkSpeeds].
  double get speed => _voice.speed;

  /// What the person is saying, as heard so far.
  String _hearing = '';
  String get hearing => _hearing;

  final List<TalkLine> _lines = [];
  List<TalkLine> get lines => List.unmodifiable(_lines);

  TalkUsage? _usage;
  TalkUsage? get usage => _usage;

  TalkStop? _stopped;

  /// Why the talk ended or couldn't start; null while it goes on.
  TalkStop? get stopped => _stopped;

  /// When the talk began, for the time shown.
  DateTime? _began;
  DateTime? get began => _began;

  /// When the talk's sound started: the talk is shown outside the app from
  /// then, before the server is ready (see [_showOutside]).
  DateTime? _soundStarted;

  /// The questions not yet answered, by turn.
  final Map<int, String> _questions = {};

  /// Opens the talk: the microphone, then the socket.
  Future<void> start() async {
    if (_phase != TalkPhase.opening || _stopped != null) return;
    // The call that just ended holds the sound until its close has answered.
    // Opening this microphone first would let that close switch it off.
    await inAppSound.untilFree();
    if (_phase != TalkPhase.opening || _stopped != null) return;
    if (!await _audio.allowed()) return _finish(TalkStop.microphoneDenied);
    if (_stopped != null) return;
    // The sound first, the socket after: a phone locked the moment Call is
    // pressed keeps an app with its sound running awake, and puts one still
    // waiting on the network to sleep.
    final Stream<Uint8List> sound;
    try {
      sound = await _audio.hear();
    } on TalkMicrophoneRefused {
      return _finish(TalkStop.microphoneDenied);
    } on Object {
      return _finish(TalkStop.noMicrophone);
    }
    if (_stopped != null) return;
    _soundStarted = _now();
    _subscriptions
      ..add(
        sound.listen(
          _onSound,
          onDone: () {
            // The microphone is gone and could not be opened again. A phone
            // still holding the sound stays paused, so a false carryOn is
            // not an end.
            if (_stopped != null) return;
            _finish(TalkStop.noMicrophone);
          },
        ),
      )
      ..add(
        _audio.presses.listen(
          (press) => switch (press) {
            TalkPress.mute => mute(true),
            TalkPress.unmute => mute(false),
            TalkPress.end => unawaited(end()),
            TalkPress.call => pauseForCall(),
            TalkPress.carryOn => unawaited(resume()),
          },
        ),
      );
    // Shown outside the app from here, before the socket: Android keeps the
    // microphone of an app out of sight only for a service that came to the
    // front while the app was in front, so a phone locked before the server
    // is ready still hears.
    _showOutside();
    _startRing();
    final TalkConnection connection;
    try {
      connection = await _connect();
    } on TalkRefused catch (refused) {
      return _finish(_stopOf(refused));
    } on Object {
      _stopRing();
      rethrow;
    }
    if (_stopped != null) {
      _stopRing();
      unawaited(connection.close());
      return;
    }
    _attach(connection);
    final context = _host.context('');
    _contextSent = jsonEncode(context);
    final lang = _host.lang;
    _send({
      't': 'start',
      if (lang != null && lang.length >= 2 && lang.length <= talkLangMaxChars)
        'lang': lang,
      'context': context,
      if (opening == TalkOpening.day) 'opening': 'day',
      if (voice != null) 'voice': voice,
    });
    if (speed != 1) _send({'t': 'speed', 'speed': speed});
    if (silent) _send({'t': 'mute', 'muted': true});
    if (_pausedForCall) _send({'t': 'pause'});
    final networkChanges = _networkChanges;
    if (networkChanges != null) {
      // Another network: this socket is gone with the last one, so the talk
      // rejoins over the new one at once.
      _subscriptions.add(
        networkChanges.listen((_) {
          if (_talkId != null && !_reconnecting) _lose();
        }, onError: (Object _) {}),
      );
    }
    _showOutside();
    _hearingCheck = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _checkHearing(),
    );
    _alive = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_now().difference(_lastSent) >= talkAlive) _send({'t': 'alive'});
    });
    _deadCheck = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_talkId == null || _reconnecting || _connection == null) return;
      if (_now().difference(_lastHeard) >= talkDead) _lose();
    });
  }

  void _attach(TalkConnection connection) {
    _connection = connection;
    _lastHeard = _now();
    _connectionSubscriptions
      ..add(connection.messages.listen(_onMessage, onDone: _onClosed))
      ..add(connection.voice.listen(_onVoice));
  }

  void _onVoice(({int turn, Uint8List pcm}) frame) {
    _lastHeard = _now();
    final heard = _heard;
    if (heard?.turn != frame.turn) _unduck();
    _heard = (
      turn: frame.turn,
      bytes: (heard?.turn == frame.turn ? heard!.bytes : 0) + frame.pcm.length,
    );
    _voice.add(frame.turn, frame.pcm);
  }

  /// The socket is gone: keep the talk, its sound and what it shows, and
  /// rejoin it over a new one, for as long as the server keeps it.
  void _lose() {
    if (_reconnecting || _stopped != null) return;
    _reconnecting = true;
    _resetHearing();
    _lostAt = _now();
    _dropConnection();
    _hearing = '';
    _showOutside();
    notifyListeners();
    unawaited(_rejoin());
  }

  void _dropConnection() {
    for (final subscription in _connectionSubscriptions) {
      unawaited(subscription.cancel());
    }
    _connectionSubscriptions.clear();
    final connection = _connection;
    _connection = null;
    if (connection != null) {
      _lastNumber = math.max(_lastNumber, connection.lastNumber);
      unawaited(connection.close());
    }
  }

  /// Tries again at once, then a little later each time, until the server
  /// would no longer have the talk.
  Future<void> _rejoin() async {
    var wait = Duration.zero;
    while (_stopped == null && _reconnecting) {
      if (_now().difference(_lostAt!) >= talkRejoin) {
        return _finish(TalkStop.lost, byItself: true);
      }
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      if (_stopped != null) return;
      try {
        final connection = await _connect();
        if (_stopped != null) {
          unawaited(connection.close());
          return;
        }
        _attach(connection);
        final heard = _heard;
        _send({
          't': 'rejoin',
          'talk': _talkId,
          'n': _lastNumber,
          'heard': heard == null
              ? null
              : {'turn': heard.turn, 'bytes': heard.bytes},
        });
        // A close while the socket was gone, before anything else of the
        // talk, then what Kapy may read now.
        if (_hiddenLeft) _closedHidden();
        // Muted or not may have changed while the socket was gone.
        _send({'t': 'mute', 'muted': silent});
        _reconnecting = false;
        _showOutside();
        notifyListeners();
        return;
      } on TalkRefused catch (refused) {
        if (refused is! TalkOffline && refused is! TalkNotNow) {
          return _finish(_stopOf(refused), byItself: true);
        }
      }
      wait = wait == Duration.zero
          ? const Duration(milliseconds: 500)
          : Duration(milliseconds: math.min(wait.inMilliseconds * 2, 4000));
    }
  }

  TalkStop _stopOf(TalkRefused refused) => switch (refused) {
    TalkTimeUsedUp(:final usage) => () {
      _usage = usage ?? _usage;
      return TalkStop.usedUp;
    }(),
    TalkElsewhere() => TalkStop.elsewhere,
    TalkSignedOut() => TalkStop.signedOut,
    TalkProNeeded() => TalkStop.proNeeded,
    TalkNotOffered() => TalkStop.notOffered,
    TalkNotNow() => TalkStop.notNow,
    TalkOffline() => TalkStop.offline,
  };

  void _onSound(Uint8List pcm) {
    if (silent || _pausedForCall || _stopped != null) return;
    _frames++;
    _framesThisSecond = true;
    if (!_soundThisSecond && pcm.any((byte) => byte != 0)) {
      _soundThisSecond = true;
    }
    if (_reconnecting) return;
    if (_phase == TalkPhase.paused && !_waking) {
      // Paused after a quiet spell: the phone listens on its own and sends
      // nothing, until the person speaks. Then the talk carries on, with
      // the sound that began their words, all from after the pause began.
      final wake = _wake ??= TalkWake(sensitivity: _listen.sensitivity);
      if (!wake.hear(pcm)) return;
      _waking = true;
      _wake = null;
      _send({'t': 'resume'});
      for (final kept in wake.takeKept()) {
        _listen.hear(kept, send: _connection?.sendSound);
      }
      return;
    }
    _listen.hear(pcm, send: _connection?.sendSound);
    _micAt = _lastSent = _now();
    _checkOverlap();
  }

  /// The person's voice in what the microphone hears.
  TalkHearing _listen;

  void setSensitivity(TalkSensitivity value) {
    _listen = TalkHearing(value);
    _wake = null;
    _unduck();
  }

  void _resetHearing() => setSensitivity(_listen.sensitivity);

  DateTime? _overlapAt;
  Timer? _duckTimer;
  static final _word = RegExp(r'[\p{L}\p{N}]', unicode: true);

  @visibleForTesting
  bool get turnedDown => _duckTimer != null;

  void _checkOverlap() {
    if (!_voice.playing) return _unduck();
    if (_listen.speech >= _overlapAfter) _overlapAt = _now();
    if (_overlapAt != null &&
        _duckTimer == null &&
        _listen.quiet >= _waitForWords) {
      _listen.harder();
      _overlapAt = null;
    }
  }

  void _unduck() {
    _overlapAt = null;
    _duckTimer?.cancel();
    _duckTimer = null;
    _voice.duck(false);
  }

  static const Duration _overlapAfter = Duration(milliseconds: 60);
  static const Duration _waitForWords = Duration(milliseconds: 700);

  /// How long words that don't stop Kapy keep it down.
  static const Duration _wordsWait = Duration(milliseconds: 1500);

  void _send(Map<String, Object?> message) {
    _connection?.send(message);
    _lastSent = _now();
  }

  /// Stops sending sound, or carries on, and tells the server.
  void mute(bool muted) {
    if (_muted == muted || _stopped != null) return;
    final was = silent;
    _muted = muted;
    _silenced(was);
  }

  /// Holds the microphone off while a recording plays aloud, or lets it back.
  void holdOff(bool held) {
    if (_heldOff == held || _stopped != null) return;
    final was = silent;
    _heldOff = held;
    _silenced(was);
  }

  /// The app records from now on, so Kapy stops at once and hears nothing,
  /// or it stopped, and the talk hears again.
  void giveWay(bool recording) {
    if (_recording == recording || _stopped != null) return;
    final was = silent;
    _recording = recording;
    if (recording) _stopRing();
    _voice.withheld = recording;
    _silenced(was);
  }

  void _silenced(bool was) {
    if (silent != was) {
      // Nothing heard while muted is ever kept for carrying on.
      _resetHearing();
      _send({'t': 'mute', 'muted': silent});
      _showOutside();
    }
    notifyListeners();
  }

  /// Kapy speaks at [speed] from the next moment of its voice on, also in
  /// the middle of an answer.
  void setSpeed(double speed) {
    if (speed == _voice.speed || _stopped != null) return;
    _voice.speed = speed;
    _send({'t': 'speed', 'speed': speed});
    _onSpeed?.call(speed);
    notifyListeners();
  }

  /// Whether the talk paused for a phone call, until the person carries on.
  bool get pausedForCall => _pausedForCall;
  bool _pausedForCall = false;

  /// The phone took the sound for a call: Kapy stops at once, and the talk
  /// pauses, not hearing or counting, until the person carries on (V5).
  void pauseForCall() {
    if (_stopped != null || _pausedForCall) return;
    _pausedForCall = true;
    _resetHearing();
    _voice.hushed = true;
    _phase = TalkPhase.paused;
    _send({'t': 'pause'});
    _showOutside();
    notifyListeners();
  }

  /// Carries on a talk that paused after a quiet spell or for a call. After
  /// a call the sound is taken back first; while the phone still holds it,
  /// the talk stays paused for the call.
  Future<void> resume() async {
    if (_phase != TalkPhase.paused || _carryingOn || _reconnecting) return;
    if (_pausedForCall) {
      _carryingOn = true;
      final bool back;
      try {
        back = await _audio.carryOn();
      } on Object {
        return;
      } finally {
        _carryingOn = false;
      }
      if (!back || !_pausedForCall || _stopped != null) return;
      _pausedForCall = false;
      _voice.hushed = false;
      notifyListeners();
    }
    _waking = true;
    _wake = null;
    _send({'t': 'resume'});
  }

  bool _carryingOn = false;

  /// The app came back to the front: a talk paused for a call carries on,
  /// with no second tap, when the phone gives the sound back.
  void cameBack() {
    if (_pausedForCall) unawaited(resume());
  }

  /// What Kapy may read changed: the next turn reads it.
  void contextChanged() => _sendContext(_hearing);

  /// Hidden Notes closed: the server forgets every turn that read one.
  /// A close while the socket is gone is kept, and said once on rejoin.
  void hiddenClosed() {
    if (_stopped != null) return;
    if (_connection == null) {
      if (_talkId != null) _hiddenLeft = true;
      return;
    }
    _closedHidden();
  }

  void _closedHidden() {
    _hiddenLeft = false;
    _send({'t': 'scope', 'hidden': false});
    _sendContext(_hearing);
  }

  void _sendContext(String heard) {
    if (_connection == null || _stopped != null) return;
    final context = _host.context(heard);
    final encoded = jsonEncode(context);
    if (encoded == _contextSent) return;
    _contextSent = encoded;
    _send({'t': 'context', 'context': context});
  }

  void _onMessage(TalkMessage message) {
    if (_stopped != null) return;
    _lastHeard = _now();
    final connection = _connection;
    if (connection != null) {
      _lastNumber = math.max(_lastNumber, connection.lastNumber);
    }
    switch (message) {
      case TalkTick() || TalkAside():
        // Alive; an aside is only Kapy's voice, which comes on its own.
        return;
      case TalkReady(:final usage, :final talk):
        _stopRing();
        _talkId = talk;
        _usage = usage;
        _began ??= _now();
        _phase = _pausedForCall ? TalkPhase.paused : TalkPhase.listening;
      case TalkStateChanged(:final state):
        // Paused for a call until the person carries on, whatever the
        // server says in between.
        if (_pausedForCall) break;
        _phase = switch (state) {
          TalkState.listening => TalkPhase.listening,
          TalkState.thinking => TalkPhase.thinking,
          TalkState.speaking => TalkPhase.speaking,
          TalkState.paused => TalkPhase.paused,
        };
        // A quiet spell begins, or the talk went on: listening for the
        // person starts afresh either way.
        if (_phase == TalkPhase.paused) _resetHearing();
        _wake = null;
        _waking = false;
      case TalkPartial(:final text):
        _hearing = text;
        final overlap = _overlapAt;
        if (overlap != null &&
            _now().difference(overlap) < _waitForWords &&
            _voice.playing &&
            _word.hasMatch(text)) {
          _voice.duck(true);
          _duckTimer?.cancel();
          _duckTimer = Timer(_wordsWait, _unduck);
        }
        _contextTimer?.cancel();
        _contextTimer = Timer(_contextWait, () => _sendContext(_hearing));
      case TalkFinal(:final turn, :final text):
        _contextTimer?.cancel();
        _unduck();
        _hearing = '';
        _questions[turn] = text;
        _lines.add(TalkLine(kapy: false, turn: turn, text: text));
      case TalkSay(:final turn, :final text):
        final line = _kapyLine(turn);
        line.text = line.text.isEmpty ? text : '${line.text} $text';
      case TalkCutIn(:final turn):
        _kapyLineOrNull(turn)?.cut = true;
        _unduck();
        unawaited(
          _voice.stop(turn).then((heard) {
            _send({'t': 'played', 'turn': turn, 'ms': heard.inMilliseconds});
          }),
        );
      case TalkDone(:final turn, :final cut, :final reply):
        final line = _kapyLine(turn);
        line.cut = cut || line.cut;
        line.text = reply;
        final kept = _answers[turn];
        if (kept != null) {
          // Cut in on once whole: what was heard of the answer kept.
          if (cut) unawaited(_heardOnly(kept, reply));
        } else if (!cut || reply.trim().isNotEmpty) {
          _answers[turn] = _answer(
            line,
            _questions.remove(turn) ?? '',
            message,
          );
        } else {
          _questions.remove(turn);
        }
      case TalkTurnFailed(:final turn):
        _questions.remove(turn);
        _kapyLine(turn).failed = true;
      case TalkUsageChanged(:final usage):
        _usage = usage;
      case TalkEnded(:final reason, :final usage):
        _usage = usage ?? _usage;
        return _finish(switch (reason) {
          TalkEnd.ended => TalkStop.ended,
          TalkEnd.usedUp => TalkStop.usedUp,
          TalkEnd.tooLong => TalkStop.tooLong,
          TalkEnd.quiet => TalkStop.quiet,
          TalkEnd.replaced => TalkStop.replaced,
          TalkEnd.busy => TalkStop.elsewhere,
          TalkEnd.signedOut => TalkStop.signedOut,
          TalkEnd.failed || TalkEnd.server || TalkEnd.lost => TalkStop.lost,
        }, byItself: reason != TalkEnd.ended);
    }
    _showOutside();
    notifyListeners();
  }

  /// The last state shown outside the app, so it is shown again only when
  /// it changes.
  TalkOutside? _shownOutside;

  /// The connecting ring, after the words are up, and only while nothing is
  /// recording. A silenced phone plays nothing; the words stay.
  void _startRing() {
    if (_recording || _stopped != null || _ringing) return;
    _ringing = true;
    _audio.ring(talkRingPcm());
    notifyListeners();
  }

  void _stopRing() {
    if (!_ringing) return;
    _ringing = false;
    _audio.ring(null);
  }

  void _showOutside() {
    final began = _began ?? _soundStarted;
    if (_stopped != null || began == null) return;
    final state = switch (_phase) {
      _ when _reconnecting => TalkOutside.reconnecting,
      TalkPhase.opening => TalkOutside.starting,
      TalkPhase.ended => null,
      _ when showsMuted => TalkOutside.muted,
      TalkPhase.listening => TalkOutside.listening,
      TalkPhase.thinking => TalkOutside.thinking,
      TalkPhase.speaking => TalkOutside.speaking,
      TalkPhase.paused when _pausedForCall => TalkOutside.callPaused,
      TalkPhase.paused => TalkOutside.paused,
    };
    if (state == null || state == _shownOutside) return;
    _shownOutside = state;
    _audio.showOutside(state, began: began);
  }

  /// Each turn's answer as it is kept, by turn.
  final Map<int, Future<String?>> _answers = {};

  Future<String?> _answer(TalkLine line, String question, TalkDone done) async {
    final id = await _host.answered(question, done);
    line.answerId = id;
    notifyListeners();
    return id;
  }

  Future<void> _heardOnly(Future<String?> kept, String heard) async {
    final id = await kept;
    if (id != null) await _host.heardOnly(id, heard);
  }

  TalkLine? _kapyLineOrNull(int turn) {
    for (final line in _lines.reversed) {
      if (line.kapy && line.turn == turn) return line;
    }
    return null;
  }

  TalkLine _kapyLine(int turn) {
    final line = _kapyLineOrNull(turn);
    if (line != null) return line;
    final made = TalkLine(kapy: true, turn: turn);
    _lines.add(made);
    return made;
  }

  /// The socket closed without the server's `end`: rejoin the talk, or,
  /// before it had opened, it's lost.
  void _onClosed() {
    if (_stopped != null || _reconnecting) return;
    if (_talkId == null) return _finish(TalkStop.lost, byItself: true);
    _lose();
  }

  /// Ends the talk from this side.
  Future<void> end([TalkStop why = TalkStop.ended]) async {
    if (_stopped != null) return;
    if (_reconnecting && _talkId != null) {
      // No socket to say it on: one is opened to end the talk the server
      // still keeps, so another device needn't wait for it to give up.
      unawaited(_endKept(_talkId!));
    }
    _send({'t': 'end'});
    _finish(why);
  }

  Future<void> _endKept(String talkId) async {
    try {
      final connection = await _connect();
      connection
        ..send({'t': 'rejoin', 'talk': talkId, 'n': _lastNumber, 'heard': null})
        ..send({'t': 'end'});
      await connection.close();
    } on Object {
      // The server ends it on its own within a minute.
    }
  }

  /// Once a second: whether the microphone sent anything since the last.
  /// Nothing for [unheardAfter] shows in the talk and the log; only
  /// silence, which a quiet room never quite is, goes to the log alone.
  void _checkHearing() {
    final listening =
        !silent &&
        !_pausedForCall &&
        (_phase == TalkPhase.listening ||
            _phase == TalkPhase.thinking ||
            _phase == TalkPhase.speaking);
    final framesCame = _framesThisSecond;
    final soundCame = _soundThisSecond;
    _framesThisSecond = false;
    _soundThisSecond = false;
    // The microphone went silent: the phone's sound may have stopped under
    // the talk, which a locked phone then puts to sleep. It's started again
    // before anyone has to notice, while paused after a quiet spell too,
    // when the phone listens alone for the person to speak.
    final soundWanted =
        listening || (_phase == TalkPhase.paused && !silent && !_pausedForCall);
    _secondsNoFrames = soundWanted && !framesCame ? _secondsNoFrames + 1 : 0;
    if (_secondsNoFrames == _restartAfter.inSeconds) {
      debugPrint('KapyNotes: talk: no sound for 2 s; starting it again');
      unawaited(_audio.carryOn().catchError((Object _) => false));
    }
    if (!listening) {
      _secondsUnheard = 0;
      _secondsSilent = 0;
      if (_cannotHear) {
        _cannotHear = false;
        notifyListeners();
      }
      return;
    }
    _secondsUnheard = framesCame ? 0 : _secondsUnheard + 1;
    _secondsSilent = soundCame ? 0 : _secondsSilent + 1;
    final limit = unheardAfter.inSeconds;
    if (_secondsSilent == limit && framesCame) {
      debugPrint(
        'KapyNotes: talk: the microphone sent only silence for $limit s '
        '($_frames frames so far)',
      );
    }
    final cannotHear = _secondsUnheard >= limit;
    if (cannotHear == _cannotHear) return;
    _cannotHear = cannotHear;
    debugPrint(
      cannotHear
          ? 'KapyNotes: talk: the microphone sent nothing for $limit s '
                '($_frames frames so far)'
          : 'KapyNotes: talk: the microphone is sending again',
    );
    notifyListeners();
  }

  /// [byItself]: the talk ended without the person ending it, so a short
  /// tone says so to someone listening with the screen off, but never into
  /// a recording, nor while the phone has the sound for a call.
  void _finish(TalkStop why, {bool byItself = false}) {
    if (_stopped != null) return;
    _stopped = why;
    _phase = TalkPhase.ended;
    _reconnecting = false;
    _hiddenLeft = false;
    _wake = null;
    _alive?.cancel();
    _deadCheck?.cancel();
    _hearingCheck?.cancel();
    _contextTimer?.cancel();
    _unduck();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _dropConnection();
    if (_shownOutside != null) _audio.hideOutside();
    _stopRing();
    _voice.close();
    final close = _audio.close(
      tone: byItself && _began != null && !_recording && !_pausedForCall
          ? hangUpTone()
          : null,
    );
    inAppSound.holdsUntil(close);
    unawaited(close);
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(end());
    super.dispose();
  }
}
