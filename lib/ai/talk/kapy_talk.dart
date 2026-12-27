import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'talk_audio.dart';
import 'talk_hearing.dart';
import 'talk_voice.dart';
import 'talk_protocol.dart';
import 'talk_socket.dart';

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
  }) : _connect = connect,
       _audio = audio,
       _voice = TalkVoice(audio, speed: speed),
       _host = host,
       _contextWait = contextWait,
       _now = now ?? clock.now,
       _onSpeed = onSpeed;

  final TalkConnector _connect;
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
  Timer? _alive;
  Timer? _contextTimer;
  Timer? _hearingCheck;
  DateTime _lastSent = DateTime.fromMillisecondsSinceEpoch(0);
  String? _contextSent;

  TalkPhase _phase = TalkPhase.opening;
  TalkPhase get phase => _phase;

  bool _muted = false;
  bool get muted => _muted;

  /// Whether the microphone, open and neither muted nor paused, has sent
  /// nothing at all for [unheardAfter]: Kapy can't hear the person, and the
  /// talk says so until sound comes.
  bool get cannotHear => _cannotHear;
  bool _cannotHear = false;

  /// How long a microphone may send nothing before the talk says so.
  static const Duration unheardAfter = Duration(seconds: 5);

  /// Seconds in a row the microphone sent nothing, and that it sent only
  /// silence, for the log.
  int _secondsUnheard = 0;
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

  /// The questions not yet answered, by turn.
  final Map<int, String> _questions = {};

  /// Opens the talk: the microphone, then the socket.
  Future<void> start() async {
    if (_phase != TalkPhase.opening || _stopped != null) return;
    if (!await _audio.allowed()) return _finish(TalkStop.microphoneDenied);
    final TalkConnection connection;
    try {
      connection = await _connect();
    } on TalkRefused catch (refused) {
      return _finish(switch (refused) {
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
      });
    }
    if (_stopped != null) {
      unawaited(connection.close());
      return;
    }
    _connection = connection;
    _subscriptions
      ..add(connection.messages.listen(_onMessage, onDone: _onClosed))
      ..add(
        connection.voice.listen((frame) => _voice.add(frame.turn, frame.pcm)),
      );
    final context = _host.context('');
    _contextSent = jsonEncode(context);
    final lang = _host.lang;
    _send({
      't': 'start',
      if (lang != null && lang.length >= 2 && lang.length <= talkLangMaxChars)
        'lang': lang,
      'context': context,
    });
    if (speed != 1) _send({'t': 'speed', 'speed': speed});
    final Stream<Uint8List> sound;
    try {
      sound = await _audio.hear();
    } on Object {
      return end(TalkStop.noMicrophone);
    }
    if (_stopped != null) return;
    _subscriptions
      ..add(sound.listen(_onSound))
      ..add(
        _audio.presses.listen(
          (press) => switch (press) {
            TalkPress.mute => mute(true),
            TalkPress.unmute => mute(false),
            TalkPress.end => unawaited(end()),
            TalkPress.call => pauseForCall(),
          },
        ),
      );
    _showOutside();
    _hearingCheck = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _checkHearing(),
    );
    _alive = Timer.periodic(talkAlive, (_) {
      if (_now().difference(_lastSent) >= talkAlive) _send({'t': 'alive'});
    });
  }

  void _onSound(Uint8List pcm) {
    if (_muted || _pausedForCall || _stopped != null) return;
    _frames++;
    _framesThisSecond = true;
    if (!_soundThisSecond && pcm.any((byte) => byte != 0)) {
      _soundThisSecond = true;
    }
    _connection?.sendSound(pcm);
    _lastSent = _now();
    _listen.hear(pcm);
    _duckOrNot();
  }

  /// The person's voice in what the microphone hears.
  final TalkHearing _listen = TalkHearing();

  /// Whether Kapy's voice is turned down for someone who may be cutting in,
  /// and whether words came since.
  bool _ducked = false;
  @visibleForTesting
  bool get turnedDown => _ducked;
  bool _wordsSinceDucked = false;
  DateTime? _wordsAt;

  /// Turns Kapy down the moment a voice is heard over it, so the person
  /// is heard and knows it; words then stop it, through the server. When no
  /// words come, as for a cough or a door, Kapy comes back up and the answer
  /// goes on.
  void _duckOrNot() {
    if (!_ducked) {
      if (_voice.playing && _listen.speech >= _duckAfter) {
        _ducked = true;
        _wordsSinceDucked = false;
        _voice.duck(true);
        notifyListeners();
      }
      return;
    }
    final words = _wordsAt;
    final settled = _wordsSinceDucked
        ? words != null && _now().difference(words) >= _wordsWait
        : _listen.quiet >= _upAfter;
    if (!settled) return;
    if (!_wordsSinceDucked) _listen.harder();
    _unduck();
  }

  void _unduck() {
    if (!_ducked) return;
    _ducked = false;
    _voice.duck(false);
    notifyListeners();
  }

  /// How long a voice over Kapy is heard before Kapy is turned down.
  static const Duration _duckAfter = Duration(milliseconds: 60);

  /// How long Kapy stays down once the voice stops with no words.
  static const Duration _upAfter = Duration(milliseconds: 700);

  /// How long words that don't stop Kapy keep it down.
  static const Duration _wordsWait = Duration(milliseconds: 1500);

  void _send(Map<String, Object?> message) {
    _connection?.send(message);
    _lastSent = _now();
  }

  /// Stops sending sound, or carries on, and tells the server.
  void mute(bool muted) {
    if (_muted == muted || _stopped != null) return;
    _muted = muted;
    if (muted) _unduck();
    _send({'t': 'mute', 'muted': muted});
    _showOutside();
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
    _voice.hushed = true;
    _unduck();
    _phase = TalkPhase.paused;
    _send({'t': 'pause'});
    _showOutside();
    notifyListeners();
  }

  /// Carries on a talk that paused after a quiet spell or for a call. After
  /// a call the sound is taken back first; while the phone still holds it,
  /// the talk stays paused for the call.
  Future<void> resume() async {
    if (_phase != TalkPhase.paused || _carryingOn) return;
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
    _send({'t': 'resume'});
  }

  bool _carryingOn = false;

  /// What Kapy may read changed: the next turn reads it.
  void contextChanged() => _sendContext(_hearing);

  /// Hidden Notes closed: the server forgets every turn that read one.
  void hiddenClosed() {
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
    switch (message) {
      case TalkReady(:final usage):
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
      case TalkPartial(:final text):
        _hearing = text;
        if (_ducked) {
          _wordsSinceDucked = true;
          _wordsAt = _now();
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
          TalkEnd.replaced => TalkStop.replaced,
          TalkEnd.busy => TalkStop.elsewhere,
          TalkEnd.signedOut => TalkStop.signedOut,
          TalkEnd.failed || TalkEnd.server || TalkEnd.lost => TalkStop.lost,
        });
    }
    _showOutside();
    notifyListeners();
  }

  /// The last state shown outside the app, so it is shown again only when
  /// it changes.
  TalkOutside? _shownOutside;

  void _showOutside() {
    final began = _began;
    if (_stopped != null || began == null) return;
    final state = switch (_phase) {
      TalkPhase.opening || TalkPhase.ended => null,
      TalkPhase.listening when _muted => TalkOutside.muted,
      TalkPhase.listening => TalkOutside.listening,
      TalkPhase.thinking => TalkOutside.thinking,
      TalkPhase.speaking => TalkOutside.speaking,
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

  void _onClosed() {
    if (_stopped == null) _finish(TalkStop.lost);
  }

  /// Ends the talk from this side.
  Future<void> end([TalkStop why = TalkStop.ended]) async {
    if (_stopped != null) return;
    _send({'t': 'end'});
    _finish(why);
  }

  /// Once a second: whether the microphone sent anything since the last.
  /// Nothing for [unheardAfter] shows in the talk and the log; only
  /// silence, which a quiet room never quite is, goes to the log alone.
  void _checkHearing() {
    final listening =
        !_muted &&
        !_pausedForCall &&
        (_phase == TalkPhase.listening ||
            _phase == TalkPhase.thinking ||
            _phase == TalkPhase.speaking);
    final framesCame = _framesThisSecond;
    final soundCame = _soundThisSecond;
    _framesThisSecond = false;
    _soundThisSecond = false;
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

  void _finish(TalkStop why) {
    if (_stopped != null) return;
    _stopped = why;
    _phase = TalkPhase.ended;
    _alive?.cancel();
    _hearingCheck?.cancel();
    _contextTimer?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    final connection = _connection;
    _connection = null;
    if (connection != null) unawaited(connection.close());
    if (_shownOutside != null) _audio.hideOutside();
    _voice.close();
    unawaited(_audio.close());
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(end());
    super.dispose();
  }
}
