import 'dart:async';

import 'package:clock/clock.dart';

import 'meeting_audio.dart';

/// Apps people call in, by bundle id, that count on the microphone alone:
/// a call in one may play nothing until someone speaks.
const Set<String> knownCallApps = {
  'us.zoom.xos',
  'com.microsoft.teams2',
  'com.microsoft.teams',
  'com.tinyspeck.slackmacgap',
  'com.apple.FaceTime',
  'Cisco-Systems.Spark',
  'com.cisco.webexmeetingsapp',
  'com.webex.meetingmanager',
  'com.hnc.Discord',
  'com.skype.skype',
  'net.whatsapp.WhatsApp',
  'desktop.WhatsApp',
  'ru.keepcoder.Telegram',
  'org.telegram.desktop',
  'org.whispersystems.signal-desktop',
  'com.logmein.GoToMeeting',
};

/// Apple's own apps a call can be in: every other app of Apple's that
/// listens, as Siri's listener and dictation do, is never a call.
const Set<String> _appleCallApps = {
  'com.apple.FaceTime',
  'com.apple.Safari',
  'com.apple.SafariTechnologyPreview',
};

/// Whether [bundleId] is the system listening, never a call: Siri's
/// listener, dictation and the like. They don't show in Settings either.
bool isSystemListener(String bundleId) =>
    bundleId.startsWith('com.apple.') && !_appleCallApps.contains(bundleId);

/// [app]'s name as a person knows it, or null when the system gave none
/// but an id such as com.apple.CoreSpeech.
String? callAppName(CallApp app) => personName(app.name, app.bundleId);

/// [name] when it is one a person would know, not empty, [bundleId], or
/// something shaped like one.
String? personName(String name, String bundleId) {
  final trimmed = name.trim();
  if (trimmed.isEmpty || trimmed == bundleId) return null;
  if (RegExp(r'^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+){2,}$').hasMatch(trimmed)) {
    return null;
  }
  return trimmed;
}

/// Tells calls from everything else that uses the microphone, from what
/// the platform reports: which apps listen, which play, and since when.
///
/// An app is in a call once it has listened for [hold] and played sound
/// for as long: a call does both, while dictation, Siri's listener and
/// voice recorders only listen. An app in [knownCallApps] needs only the
/// listening. The system listening never counts, nor does Kapy Notes.
/// The call lasts until the app has let go of the microphone.
class CallSense {
  CallSense({this.hold = const Duration(seconds: 3), this.ownBundleId = ''});

  /// How long an app must listen, and play, before it counts.
  final Duration hold;

  /// Kapy Notes', whose own listening is never a call.
  final String ownBundleId;

  final _calls = StreamController<CallChange>.broadcast(sync: true);
  final _apps = <String, _App>{};
  bool _disposed = false;

  /// The calls: started once an app counts, ended as it lets go of the
  /// microphone.
  Stream<CallChange> get calls => _calls.stream;

  /// What the platform reported.
  void add(CallChange change) {
    if (_disposed) return;
    final app = change.app;
    if (isSystemListener(app.bundleId) ||
        (ownBundleId.isNotEmpty && app.bundleId == ownBundleId)) {
      return;
    }
    final key = app.bundleId.isEmpty ? 'pid:${app.pid}' : app.bundleId;
    final state = _apps.putIfAbsent(key, _App.new);
    final now = clock.now();
    switch (change) {
      case CallStarted():
        state.listening[app.pid] = app;
        state.listeningSince ??= now;
      case CallEnded():
        state.listening.remove(app.pid);
        if (state.listening.isEmpty) {
          state.listeningSince = null;
          state.timer?.cancel();
          if (state.shown case final shown? when state.call) {
            state
              ..call = false
              ..shown = null;
            _calls.add(CallEnded(shown));
          }
        } else if (state.call && state.shown == app) {
          // Another process of the same app goes on with the call.
          final next = state.listening.values.first;
          state.shown = next;
          _calls
            ..add(CallStarted(next))
            ..add(CallEnded(app));
        }
      case CallPlaying(:final playing):
        if (playing) {
          state.playing.add(app.pid);
          state.playingSince ??= now;
        } else {
          state.playing.remove(app.pid);
          if (state.playing.isEmpty) state.playingSince = null;
        }
    }
    _judge(key, state);
    if (state.listening.isEmpty && state.playing.isEmpty) _apps.remove(key);
  }

  void _judge(String key, _App state) {
    state.timer?.cancel();
    final listening = state.listeningSince;
    if (state.call || listening == null || _disposed) return;
    var due = listening.add(hold);
    if (!knownCallApps.contains(key)) {
      final playing = state.playingSince;
      if (playing == null) return;
      final played = playing.add(hold);
      if (played.isAfter(due)) due = played;
    }
    final wait = due.difference(clock.now());
    if (wait > Duration.zero) {
      state.timer = Timer(wait, () => _judge(key, state));
      return;
    }
    final shown = state.listening.values.first;
    state
      ..call = true
      ..shown = shown;
    _calls.add(CallStarted(shown));
  }

  void dispose() {
    _disposed = true;
    for (final state in _apps.values) {
      state.timer?.cancel();
    }
    _apps.clear();
    unawaited(_calls.close());
  }
}

class _App {
  final listening = <int, CallApp>{};
  DateTime? listeningSince;
  final playing = <int>{};
  DateTime? playingSince;
  bool call = false;
  CallApp? shown;
  Timer? timer;
}
