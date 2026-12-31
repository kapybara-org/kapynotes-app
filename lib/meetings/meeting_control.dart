import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../calendar/calendar_model.dart';
import 'meeting_audio.dart';
import 'meeting_language.dart';
import 'meeting_prefs.dart';
import 'meeting_recorder.dart';
import 'meeting_rules.dart' show macBrowsers;

/// What the live control shows: one control, at the top edge or in the top
/// right corner, the same faces in both.
sealed class ControlFace {
  const ControlFace();
}

/// Nothing: no call asked about, nothing recording.
class ControlHidden extends ControlFace {
  const ControlHidden();
}

/// The question, once per call: Not now or Record. A call in a browser has
/// one more choice, behind More: not to be asked about that browser again.
class ControlAsking extends ControlFace {
  const ControlAsking(
    this.call,
    this.meeting, {
    this.inBrowser = false,
    this.menu = false,
    this.unwritten,
    this.recordedOnly = false,
  });
  final CallApp call;
  final CalendarEvent? meeting;
  final bool inBrowser;
  final bool menu;

  /// See [MeetingControl.unwritten].
  final String? unwritten;

  /// See [MeetingControl.recordedOnly].
  final bool recordedOnly;
}

/// A recording just started: open for [MeetingControl.startedFor], longer while
/// pointed at, then it shrinks to [ControlLive].
class ControlStarted extends ControlFace {
  const ControlStarted({
    required this.byItself,
    required this.line,
    required this.meeting,
    required this.recorded,
    this.unwritten,
  });

  /// Started on its own, the meeting being set to record: says so, with
  /// Don't record.
  final bool byItself;

  /// See [MeetingControl.unwritten].
  final String? unwritten;

  /// The chat line, already copied; null when the person doesn't offer one.
  final String? line;
  final CalendarEvent? meeting;
  final Duration recorded;
}

/// A recording under way, small, or open while pointed at.
class ControlLive extends ControlFace {
  const ControlLive({
    required this.offTheRecord,
    required this.time,
    required this.open,
    required this.menu,
    required this.lineCopied,
    required this.meeting,
    required this.roomOnly,
    required this.callSilent,
    this.nothingHeard = false,
    this.unwritten,
  });

  final bool offTheRecord;

  /// See [MeetingControl.unwritten].
  final String? unwritten;

  /// On the record: the time recorded so far. Off it: the time off it.
  final Duration time;

  /// Opened by pointing at it, a click or the keyboard.
  final bool open;

  /// More: Split here, Copy a line for the chat, Stop and delete.
  final bool menu;

  /// The line was just copied from More.
  final bool lineCopied;
  final CalendarEvent? meeting;

  /// Only the room is heard.
  final bool roomOnly;

  /// The call's track hears only silence while others play.
  final bool callSilent;

  /// Neither the microphone nor the computer's sound has been heard yet.
  final bool nothingHeard;
}

/// Nobody has been heard for a while: "Still in the call?", with Keep
/// recording and Stop. The recording stops by itself at [stopsAt], keeping
/// what it has, if nobody answers or speaks.
class ControlStillThere extends ControlFace {
  const ControlStillThere({
    required this.recorded,
    required this.stopsAt,
    required this.inCall,
  });
  final Duration recorded;
  final DateTime stopsAt;

  /// A call app is part of the recording; otherwise it is a meeting in a
  /// room.
  final bool inCall;
}

/// A recording couldn't start, for [error]: nothing was recorded. After
/// Split here, [splitKept]: the part before the split is kept. Shown for
/// [MeetingControl.failedFor], or until closed.
class ControlFailed extends ControlFace {
  const ControlFailed(this.error, {required this.splitKept});
  final MeetingAudioError error;
  final bool splitKept;
}

/// The recording was stopped and deleted: nothing is kept. Shown for
/// [MeetingControl.deletedFor]. When [nothingHeard], it was thrown away
/// for having heard no sound from start to end, and shows for
/// [MeetingControl.nothingHeardShownFor]; [onlyMicrophone] when the
/// computer's sound wasn't recorded.
class ControlDeleted extends ControlFace {
  const ControlDeleted({
    this.nothingHeard = false,
    this.onlyMicrophone = false,
  });
  final bool nothingHeard;
  final bool onlyMicrophone;
}

/// A recording that just ended being written up: small, with how long it
/// should take [left] when this computer can tell, open while pointed at.
class ControlWriting extends ControlFace {
  const ControlWriting({
    required this.title,
    required this.left,
    required this.done,
    required this.open,
    this.notes = true,
  });

  /// A summary is written too; otherwise only the words.
  final bool notes;

  /// The meeting's, or the call's.
  final String title;
  final Duration? left;

  /// How much of the time it should take has gone, 0 to 1; null when that
  /// can't be told.
  final double? done;
  final bool open;
}

/// What a note that is ready holds.
enum NotesHold {
  /// The words, and the summary, decisions and to-dos.
  notes,

  /// The words, with no summary: no Kapy AI, or none that could write.
  words,

  /// The recording only: nothing was written down on this computer.
  recording,
}

/// A note as complete as it gets on this computer.
@immutable
class NotesReady {
  const NotesReady({
    required this.noteId,
    required this.title,
    required this.length,
    required this.todos,
    required this.holds,
  });

  final String noteId;
  final String title;
  final Duration length;
  final int todos;
  final NotesHold holds;
}

/// A recording's note is ready: once, for [MeetingControl.readyFor], longer
/// while pointed at.
class ControlReady extends ControlFace {
  const ControlReady(this.notes);
  final NotesReady notes;
}

/// The live control's rules over a [MeetingRecorder]: what it shows, for how
/// long, and what each button does. The same on every platform; drawing it
/// and placing it are someone else's.
class MeetingControl extends ChangeNotifier {
  MeetingControl({
    required this.recorder,
    required this.prefs,
    required this.copy,
    this.meetingNow,
    this.microphoneSettings = false,
    this.microphoneRefused,
    this.languageGap,
    this.writesNothing,
  }) {
    recorder.addListener(_onRecorder);
    prefs.addListener(notifyListeners);
    _onRecorder();
  }

  final MeetingRecorder recorder;
  final MeetingPrefs prefs;

  /// Puts text on the clipboard.
  final Future<void> Function(String text) copy;

  /// The meeting on the person's calendar that is on now, if any.
  final Future<CalendarEvent?> Function()? meetingNow;

  /// Whether this computer has a place to let Kapy Notes use the
  /// microphone, which a refused microphone then offers and stays for.
  final bool microphoneSettings;

  /// Whether the person has said no to the microphone, looked up afresh
  /// and asking nothing. A new call checks it again, and a refused
  /// microphone allowed meanwhile lets the call's question through.
  final Future<bool> Function()? microphoneRefused;

  /// Whether this computer can write meetings down in the language chosen
  /// for them, looked up afresh: see [unwritten].
  final Future<MeetingLanguageGap?> Function()? languageGap;

  /// The language chosen in Settings › Voice, ISO-639-1, while this
  /// computer can't write a meeting down in it: the question and the
  /// recording say so, and offer the setting, before the words are lost.
  /// Looked up for each call and when the setting changes; it never stops
  /// a recording.
  String? get unwritten => _unwritten;
  String? _unwritten;
  int _languageLookup = 0;

  /// Whether this computer can write down nothing of a meeting at all,
  /// looked up afresh: see [recordedOnly].
  final Future<bool> Function()? writesNothing;

  /// While this computer can write down nothing of a meeting, whatever the
  /// language: the question says the meeting is recorded on it, not
  /// written down. Looked up with [unwritten].
  bool get recordedOnly => _recordedOnly;
  bool _recordedOnly = false;

  /// Whether something as large as the page covers it, and with it the
  /// recording there and its Stop: Settings, or Kapy AI made large. The
  /// live control then stays on screen while Kapy Notes is in front. Small
  /// dialogs and menus don't count.
  final pageCovered = ValueNotifier<bool>(false);

  /// How long a started recording stays open before it shrinks.
  static const Duration startedFor = Duration(seconds: 8);

  /// How long Deleted stays.
  static const Duration deletedFor = Duration(seconds: 3);

  /// How long Nothing was heard stays: long enough to read why.
  static const Duration nothingHeardShownFor = Duration(seconds: 10);

  /// How long a recording that couldn't start says so, unless it offers
  /// Settings, which stays until closed. Paused while pointed at.
  static const Duration failedFor = Duration(seconds: 10);

  /// How long "Line copied" shows after More › Copy a line for the chat.
  static const Duration copiedFor = Duration(seconds: 2);

  /// How long Writing stays when it would take longer than that, or when
  /// nobody can say how long, and how long it waits past a shorter
  /// estimate: Notes are ready comes anyway.
  static const Duration writingFor = Duration(seconds: 30);

  /// How long Notes are ready stays, unless pointed at.
  static const Duration readyFor = Duration(seconds: 10);

  /// When an unanswered "Still in the call?" stops the recording.
  DateTime? _stopsAt;

  ControlFace _face = const ControlHidden();
  ControlFace get face => _face;

  CalendarEvent? _meeting;
  int _lookup = 0;

  /// The meeting on the calendar being recorded, or asked about; null for
  /// a call no meeting is on, and until it has been looked up.
  CalendarEvent? get meeting => _meeting;

  bool _started = false;
  bool _byItself = false;
  String? _line;
  bool _hovered = false;
  bool _open = false;
  bool _menu = false;
  bool _deleted = false;
  ({bool onlyMicrophone})? _nothingHeard;
  bool _copied = false;
  bool _splitting = false;
  ({MeetingAudioError error, bool splitKept})? _failure;
  int _failures = 0;
  Timer? _failedTimer;
  Timer? _startedTimer;
  Timer? _deletedTimer;
  Timer? _copiedTimer;
  Timer? _ticker;

  ({String title, Duration? left, bool notes, DateTime since})? _writing;
  Timer? _writingTimer;
  Timer? _writingTicker;

  /// Writing has stayed its time, and goes once nobody points at it.
  bool _writingDue = false;
  NotesReady? _ready;
  Timer? _readyTimer;

  /// Time on the record before the current stretch, and when the current
  /// stretch, on or off the record, began.
  Duration _recordedBefore = Duration.zero;
  DateTime? _since;
  MeetingRecorderState? _last;

  bool _disposed = false;

  // ---------------------------------------------------------------------------
  // Buttons

  /// Whether what would be recorded now can have a note; see
  /// [MeetingRecorder.hasRoom].
  Future<bool> Function()? hasRoom;

  /// Says why there's no room, as New note does at the limit.
  VoidCallback? noRoom;

  /// Record, from the question: it starts at once. With "Offer a line for
  /// the chat" on in Settings, the line is copied as it starts. Where the
  /// recording could have no note, nothing is recorded and [noRoom] says
  /// why. From a meeting's note, [meeting] is that note's meeting, which
  /// the recording is then of and goes into.
  Future<void> record({CalendarEvent? meeting}) async {
    if (!_canRecord) return;
    if (hasRoom case final room? when !await room()) {
      noRoom?.call();
      return;
    }
    if (!_canRecord) return;
    final before = _meeting;
    if (meeting != null) {
      _lookup++;
      _meeting = meeting;
    }
    final state = recorder.value;
    try {
      await _record(state is Asked ? state.call : null);
    } on MeetingAudioException {
      // Nothing records, so a later call isn't filed under this meeting.
      if (meeting != null) _meeting = before;
      rethrow;
    }
  }

  /// Not now: quiet until the next call.
  void notNow() {
    _menu = false;
    recorder.decline();
  }

  /// More › Don't ask in this browser: its calls aren't asked about again
  /// until it's turned back on in Settings › Meetings.
  void neverInThisBrowser() {
    final state = recorder.value;
    if (state is! Asked || !macBrowsers.contains(state.call.bundleId)) return;
    final call = state.call;
    prefs
      ..sawApp(call.bundleId, call.name, clock.now())
      ..setAppOn(call.bundleId, false);
    notNow();
  }

  bool get _canRecord => switch (recorder.value) {
    Asked() || NotRecording() || Ended() => true,
    _ => false,
  };

  Future<void> _record(CallApp? call) async {
    try {
      await recorder.record(call: call);
    } on MeetingAudioException catch (error) {
      _failed(error, splitKept: false);
      rethrow;
    }
  }

  /// Says why a recording couldn't start, for [failedFor].
  void _failed(MeetingAudioException error, {required bool splitKept}) {
    _failure = (error: error.error, splitKept: splitKept);
    _failures++;
    _failedTimer?.cancel();
    if (!_hovered) _timeFailure();
    _rebuild();
  }

  /// Whether what the control says about [_failure] offers Settings.
  bool get offersSettings =>
      microphoneSettings &&
      _failure?.error == MeetingAudioError.microphoneRefused;

  void _timeFailure() {
    if (_failure == null || offersSettings) return;
    _failedTimer?.cancel();
    _failedTimer = Timer(failedFor, dismiss);
  }

  Future<void> _recheckMicrophone() async {
    final failure = _failures;
    final refused = microphoneRefused;
    if (_failure?.error != MeetingAudioError.microphoneRefused ||
        refused == null) {
      return;
    }
    if (await refused()) return;
    if (_disposed || _failure == null || _failures != failure) return;
    dismiss();
  }

  /// Closes what the control says about a recording that couldn't start.
  void dismiss() {
    _failedTimer?.cancel();
    if (_failure == null) return;
    _failure = null;
    _rebuild();
  }

  /// Don't record, while a recording that started by itself says so:
  /// nothing is kept.
  Future<void> dontRecord() => recorder.stopAndDelete();

  Future<void> offTheRecord() => recorder.pause();

  /// Keep recording: the answer to "Still in the call?".
  void keepRecording() => recorder.keepRecording();

  Future<void> resume() => recorder.resume();
  Future<void> stop() async {
    _menu = false;
    await recorder.stop();
  }

  /// More › Stop and delete.
  Future<void> stopAndDelete() async {
    _menu = false;
    await recorder.stopAndDelete();
  }

  /// More › Split here: what was recorded so far is kept as its own
  /// recording, and recording goes on in a new one.
  Future<void> split() async {
    _menu = false;
    _splitting = true;
    try {
      await recorder.split();
    } on MeetingAudioException catch (error) {
      _splitting = false;
      _open = false;
      _started = false;
      _meeting = null;
      _failed(error, splitKept: true);
      rethrow;
    } finally {
      _splitting = false;
      _rebuild();
    }
  }

  /// More › Copy a line for the chat.
  Future<void> copyLine() async {
    _menu = false;
    await copy(prefs.chatLine);
    _copied = true;
    _copiedTimer?.cancel();
    _copiedTimer = Timer(copiedFor, () {
      _copied = false;
      _rebuild();
    });
    _rebuild();
  }

  /// A recording that just ended is being written up, [left] being how long
  /// that should take. Nothing while a question or another recording is up:
  /// the part before a Split here says nothing, and its note is in the list.
  void writing(String title, Duration? left, {bool notes = true}) {
    if (_busy) return;
    _clearReady();
    _open = false;
    _writing = (title: title, left: left, notes: notes, since: clock.now());
    _writingTimer?.cancel();
    _writingDue = false;
    final short = left != null && left <= writingFor;
    _writingTimer = Timer(short ? left + writingFor : writingFor, () {
      _writingDue = true;
      _letWritingGo();
      _rebuild();
    });
    _writingTicker?.cancel();
    if (left != null) {
      _writingTicker = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _rebuild(),
      );
    }
    _rebuild();
  }

  /// The note is as complete as it gets on this computer: says so, once,
  /// in place of Writing. Null only ends Writing, for a note the person
  /// already has in front of them.
  void ready(NotesReady? notes) {
    _clearWriting();
    if (notes == null || _busy) {
      _rebuild();
      return;
    }
    _open = false;
    _ready = notes;
    _readyTimer?.cancel();
    if (!_hovered) _timeReady();
    _rebuild();
  }

  /// Closes Notes are ready.
  void closeReady() {
    if (_ready == null) return;
    _clearReady();
    _rebuild();
  }

  bool get _busy => recorder.value is InProgress || recorder.value is Asked;

  void _timeReady() {
    _readyTimer?.cancel();
    if (_ready != null) _readyTimer = Timer(readyFor, closeReady);
  }

  void _letWritingGo() {
    if (_writingDue && !_hovered && !_open) _clearWriting();
  }

  void _clearWriting() {
    _writing = null;
    _writingDue = false;
    _writingTimer?.cancel();
    _writingTicker?.cancel();
  }

  void _clearReady() {
    _ready = null;
    _readyTimer?.cancel();
  }

  /// The control couldn't be put on screen, and nothing goes on unseen: a
  /// question is let be, and a recording that started by itself is thrown
  /// away.
  Future<void> unseen() async {
    final state = recorder.value;
    if (state is Asked) {
      notNow();
    } else if (state is InProgress && state.byItself) {
      await recorder.stopAndDelete();
    }
  }

  /// The pointer came over the control, or left it.
  void hover(bool over) {
    if (_hovered == over) return;
    _hovered = over;
    if (!over) _menu = false;
    if (over) {
      _failedTimer?.cancel();
      _readyTimer?.cancel();
    } else {
      _timeFailure();
      _timeReady();
      _letWritingGo();
    }
    if (!over && _started && !(_startedTimer?.isActive ?? false)) {
      _started = false;
    }
    _rebuild();
  }

  /// Forgets the pointer once the control it was over has gone, so a
  /// failure it held starts its timer again.
  void _unhover() {
    if (!_hovered) return;
    _hovered = false;
    _timeFailure();
  }

  /// A click on the small control, or VoiceOver's press: opens it, or
  /// closes it.
  void toggleOpen() {
    _open = !_open;
    if (!_open) {
      _menu = false;
      _letWritingGo();
    }
    _rebuild();
  }

  void toggleMenu() {
    _menu = !_menu;
    _rebuild();
  }

  // ---------------------------------------------------------------------------
  // Following the recorder

  void _onRecorder() {
    final state = recorder.value;
    final last = _last;
    _last = state;
    final now = clock.now();
    switch (state) {
      case NotRecording():
        _unhover();
        _stopTicking();
        _menu = false;
      case Asked():
        _clearWriting();
        _clearReady();
        if (last is! Asked || last.call != state.call) {
          _menu = false;
          unawaited(_lookUp());
          unawaited(_recheckMicrophone());
          recheckLanguage();
        }
      case Recording():
        if (state.nothingHeard && !(last is InProgress && last.nothingHeard)) {
          _open = true;
        }
        _stopsAt = state.stillThere
            ? (_stopsAt ?? now.add(recorder.stillThereFor))
            : null;
        if (last is Ended && _splitting) {
          _recordedBefore = Duration.zero;
          _since = now;
        } else if (last is! InProgress) {
          _beginRecording(state, now);
        } else if (last is OffTheRecord) {
          _since = now;
        }
      case OffTheRecord():
        if (last is Recording) {
          _recordedBefore += now.difference(_since ?? now);
          _since = now;
        }
      case Ended() when _splitting:
        break;
      case Ended(:final reason):
        _stopTicking();
        _started = false;
        _startedTimer?.cancel();
        _open = false;
        _unhover();
        _menu = false;
        _meeting = null;
        if (reason == EndReason.deleted || reason == EndReason.silent) {
          _deleted = true;
          _nothingHeard = reason == EndReason.silent
              ? (
                  onlyMicrophone:
                      last is InProgress &&
                      last.hearing == MeetingHearing.roomOnly,
                )
              : null;
          _deletedTimer?.cancel();
          _deletedTimer = Timer(
            _nothingHeard == null ? deletedFor : nothingHeardShownFor,
            () {
              _deleted = false;
              _nothingHeard = null;
              _rebuild();
            },
          );
        }
    }
    _rebuild();
  }

  void _beginRecording(Recording state, DateTime now) {
    _menu = false;
    _clearWriting();
    _clearReady();
    _recordedBefore = Duration.zero;
    _since = now;
    _deleted = false;
    _nothingHeard = null;
    _deletedTimer?.cancel();
    _failure = null;
    _failedTimer?.cancel();
    _byItself = state.byItself;
    _line = null;
    if (prefs.offerChatLine) {
      _line = prefs.chatLine;
      unawaited(copy(_line!));
    }
    _started = true;
    _startedTimer?.cancel();
    _startedTimer = Timer(startedFor, () {
      if (!_hovered) _started = false;
      _rebuild();
    });
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _rebuild());
    if (state.call != null && _meeting == null) unawaited(_lookUp());
    recheckLanguage();
  }

  /// Looks [unwritten] up again: for a new call, and when the language
  /// chosen in Settings › Voice changes.
  void recheckLanguage() {
    final find = languageGap;
    final nothing = writesNothing;
    if (find == null && nothing == null) return;
    final ask = ++_languageLookup;
    unawaited(() async {
      String? chosen;
      var recordedOnly = false;
      try {
        chosen = (await find?.call())?.chosen;
      } catch (_) {
        chosen = null;
      }
      try {
        recordedOnly = await nothing?.call() ?? false;
      } catch (_) {
        recordedOnly = false;
      }
      if (_disposed || ask != _languageLookup) return;
      if (chosen == _unwritten && recordedOnly == _recordedOnly) return;
      _unwritten = chosen;
      _recordedOnly = recordedOnly;
      _rebuild();
    }());
  }

  void _stopTicking() {
    _ticker?.cancel();
    _ticker = null;
  }

  Future<void> _lookUp() async {
    final find = meetingNow;
    if (find == null) return;
    final ask = ++_lookup;
    CalendarEvent? meeting;
    try {
      meeting = await find();
    } catch (_) {
      meeting = null;
    }
    if (_disposed || ask != _lookup) return;
    _meeting = meeting;
    _rebuild();
  }

  Duration get _recorded {
    final since = _since;
    if (since == null) return _recordedBefore;
    return _recordedBefore + clock.now().difference(since);
  }

  void _rebuild() {
    if (_disposed) return;
    final state = recorder.value;
    if (_splitting && state is! InProgress) return;
    final failure = _failure;
    _face = switch (state) {
      _ when failure != null && state is! InProgress => ControlFailed(
        failure.error,
        splitKept: failure.splitKept,
      ),
      _ when _deleted && state is! InProgress => ControlDeleted(
        nothingHeard: _nothingHeard != null,
        onlyMicrophone: _nothingHeard?.onlyMicrophone ?? false,
      ),
      Asked(:final call) => ControlAsking(
        call,
        _meeting,
        inBrowser: macBrowsers.contains(call.bundleId),
        menu: _menu,
        unwritten: _unwritten,
        recordedOnly: _recordedOnly,
      ),
      Recording(stillThere: true, :final call) => ControlStillThere(
        recorded: _recorded,
        stopsAt: _stopsAt ?? clock.now().add(recorder.stillThereFor),
        inCall: call != null,
      ),
      Recording() when _started => ControlStarted(
        byItself: _byItself,
        line: _line,
        meeting: _meeting,
        recorded: _recorded,
        unwritten: _unwritten,
      ),
      InProgress(:final roomOnly, :final callSilent, :final nothingHeard) =>
        ControlLive(
          offTheRecord: state is OffTheRecord,
          time: state is OffTheRecord
              ? clock.now().difference(_since ?? clock.now())
              : _recorded,
          open: _open || _hovered,
          menu: _menu,
          lineCopied: _copied,
          meeting: _meeting,
          roomOnly: roomOnly != null,
          callSilent: callSilent,
          nothingHeard: nothingHeard,
          unwritten: _unwritten,
        ),
      NotRecording() || Ended() when _ready != null => ControlReady(_ready!),
      NotRecording() ||
      Ended() when _writing != null => _writingFace(_writing!),
      _ => const ControlHidden(),
    };
    notifyListeners();
  }

  ControlWriting _writingFace(
    ({String title, Duration? left, bool notes, DateTime since}) writing,
  ) {
    final left = writing.left;
    final gone = clock.now().difference(writing.since);
    final done = left == null || left <= Duration.zero
        ? null
        : (gone.inMilliseconds / left.inMilliseconds).clamp(0.0, 1.0);
    return ControlWriting(
      title: writing.title,
      left: left == null || gone >= left ? null : left - gone,
      done: done,
      open: _open || _hovered,
      notes: writing.notes,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    recorder.removeListener(_onRecorder);
    prefs.removeListener(notifyListeners);
    pageCovered.dispose();
    _startedTimer?.cancel();
    _deletedTimer?.cancel();
    _failedTimer?.cancel();
    _copiedTimer?.cancel();
    _ticker?.cancel();
    _writingTimer?.cancel();
    _writingTicker?.cancel();
    _readyTimer?.cancel();
    super.dispose();
  }
}
