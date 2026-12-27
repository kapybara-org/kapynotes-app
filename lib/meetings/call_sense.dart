import 'dart:async';

import 'package:clock/clock.dart';

import 'meeting_audio.dart';

/// Apps people call in, that count on the microphone alone: a call in one
/// may play nothing until someone speaks. By bundle id on the Mac, by
/// lower-case exe name on Windows and by process binary name on Linux.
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
  'zoom.exe',
  'ms-teams.exe',
  'teams.exe',
  'slack.exe',
  'discord.exe',
  'ciscocollabhost.exe',
  'webexmta.exe',
  'atmgr.exe',
  'skype.exe',
  'whatsapp.exe',
  'whatsapp.root.exe',
  'telegram.exe',
  'signal.exe',
  'g2mcomm.exe',
  'goto.exe',
  'zoom',
  'teams-for-linux',
  'slack',
  'Discord',
  'discord',
  'skypeforlinux',
  'telegram-desktop',
  'Telegram',
  'signal-desktop',
  'CiscoCollabHost',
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
/// voice recorders only listen. Sound counts only on a device it doesn't
/// listen on: on a headset's own speaker it may be no more than the
/// microphone running ([CallPlaying.onItsMicrophoneOnly]), so an app that
/// isn't known heard through a headset alone isn't asked about. An app in
/// [knownCallApps] needs only the listening. The system listening never counts, nor does Kapy Notes.
/// The call lasts until the app has let go of the microphone; one that
/// listens again within [comeBack] is the same call, counted at once.
class CallSense {
  CallSense({
    this.hold = const Duration(seconds: 3),
    this.comeBack = const Duration(seconds: 5),
    this.ownBundleId = '',
  });

  /// How long an app must listen, and play, before it counts.
  final Duration hold;

  /// How soon after its call ended an app back on the microphone is still
  /// in that call, as after a rejoin or a change of microphone.
  final Duration comeBack;

  /// Kapy Notes', whose own listening is never a call.
  final String ownBundleId;

  final _calls = StreamController<CallChange>.broadcast(sync: true);
  final _apps = <String, _App>{};

  /// When each app's last call ended, for [comeBack].
  final _endedAt = <String, DateTime>{};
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
            _endedAt[key] = now;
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
      case CallPlaying(:final playing, :final onItsMicrophoneOnly):
        if (playing && !onItsMicrophoneOnly) {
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
    final now = clock.now();
    _endedAt.removeWhere((_, at) => now.difference(at) > comeBack);
    if (_endedAt.remove(key) != null) return _count(state);
    var due = listening.add(hold);
    if (!knownCallApps.contains(key)) {
      final playing = state.playingSince;
      if (playing == null) return;
      final played = playing.add(hold);
      if (played.isAfter(due)) due = played;
    }
    final wait = due.difference(now);
    if (wait > Duration.zero) {
      state.timer = Timer(wait, () => _judge(key, state));
      return;
    }
    _count(state);
  }

  void _count(_App state) {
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
    _endedAt.clear();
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
