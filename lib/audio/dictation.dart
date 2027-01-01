import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/platform.dart';
import '../data/voice_prefs.dart';
import '../speech/local_model_store.dart';
import '../speech/local_models.dart';
import '../speech/live_translation.dart';
import '../speech/transcriber.dart';
import 'adts.dart';
import 'in_app_sound.dart';
import 'live_voice_recorder.dart';
import 'voice_recorder.dart';

/// Where dictation stands.
enum DictationPhase {
  idle,

  /// Asking for the microphone and choosing how the words are heard.
  starting,
  listening,

  /// Stopped, and the words are being written out.
  working,
}

/// Why dictation could not start, or what came of it. Each is one line the
/// mic's callout says, and some carry the way to fix them.
enum DictationProblem {
  /// A voice note is recording, and has the microphone.
  recordingOn,
  noMicrophone,
  microphoneDenied,

  /// The older Apple recogniser's own permission, refused.
  speechDenied,

  /// Nothing here can hear yet: speech to text is one download away.
  needsDownload,

  /// The device is still fetching its language.
  preparing,
  unavailable,
  nothingHeard,
  failed,
}

/// How this dictation's words are being heard.
enum DictationRoute {
  /// The device's recogniser, as the words are spoken.
  live,

  /// This device, from the recording, once it stops.
  device,

  /// The cloud, from the recording, once it stops: only where cloud
  /// transcription is already on.
  cloud,
}

/// The words heard so far, for [DictationController.start]'s composer:
/// [done] once they are final.
typedef DictationWords = void Function(String words, {required bool done});

/// Dictation into a Kapy AI composer: the voice-note recorder and speech to
/// text, for a question rather than a note.
///
/// One for the app, because there is one microphone: it listens for one
/// composer at a time, which [owner] names. It drives the recorder itself
/// rather than through a voice note's controller, because a voice note is
/// kept: a marker for the next launch to deliver it into its note, a Live
/// Activity, thirty minutes. Dictation keeps nothing. Its audio is a
/// temporary file, deleted once the words are written, whatever happened,
/// and [sweep] clears any a killed app left behind.
///
/// It never sends anything: the words go into the composer, and Send is the
/// only way they leave it.
class DictationController extends ChangeNotifier {
  DictationController({
    required VoiceRecorderBackend Function() recorder,
    this.live,
    String Function()? language,
    this.device,
    this.cloud,
    Future<bool> Function()? cloudAllowed,
    bool Function()? recordingOn,
    String? Function()? cloudLanguage,
    Directory? tempDirectory,
    this.models,
    this.prefs,
    this.maxDuration = const Duration(minutes: 5),
  }) : _recorder = recorder,
       _language = language ?? (() => 'en'),
       _cloudAllowed = cloudAllowed ?? (() async => false),
       _recordingOn = recordingOn ?? (() => false),
       _cloudLanguage = cloudLanguage ?? (() => null),
       _tempDirectory = tempDirectory;

  /// The device's live recogniser, or null where there is none.
  final LiveTranslationEngine? live;

  /// Apple's on-device speech, then Parakeet: what reads the recording when
  /// nothing heard it live.
  final Transcriber? device;

  /// The cloud's transcriber, used only when [_cloudAllowed] says so.
  final Transcriber? cloud;

  /// Where the speech model's one-time download is, for the mic's Download,
  /// and whose licence agreement [prefs] keeps.
  final LocalModelStore? models;
  final VoicePrefs? prefs;

  /// The model a download would fetch, or null where none is offered.
  LocalSpeechModel? get speechModel =>
      models?.catalogue.whereType<LocalSpeechModel>().firstOrNull;

  /// A dictation stops itself here and writes what it heard.
  final Duration maxDuration;

  final VoiceRecorderBackend Function() _recorder;
  final String Function() _language;
  final Future<bool> Function() _cloudAllowed;
  final bool Function() _recordingOn;
  final String? Function() _cloudLanguage;
  final Directory? _tempDirectory;

  static const String filePrefix = 'dictation-';

  DictationPhase _phase = DictationPhase.idle;
  DictationPhase get phase => _phase;

  Object? _owner;

  /// The composer listening, or the one whose words are being written.
  Object? get owner => _owner;

  DictationProblem? _problem;
  Object? _problemOwner;

  /// What the mic of [composer] has to say, or null.
  DictationProblem? problemFor(Object composer) =>
      identical(_problemOwner, composer) ? _problem : null;

  DictationRoute? _route;
  DictationRoute? get route => _route;

  /// Whether words appear as they are spoken.
  bool get isLive => _route == DictationRoute.live && !_liveFailed;

  /// The microphone's level, 0 to 1, while listening.
  double _level = 0;
  double get level => _level;

  bool isActive(Object composer) =>
      _phase != DictationPhase.idle && identical(_owner, composer);

  /// The microphone's own recorder, made the first time anybody dictates.
  VoiceRecorderBackend? _made;

  /// What this dictation records with: [_made], or on Android the live
  /// session while the phone hears the words.
  VoiceRecorderBackend? _backend;
  String? _path;
  Transcriber? _fallback;
  bool _liveFailed = false;
  final Map<int, String> _phrases = {};
  DictationWords? _onWords;
  StreamSubscription<LivePhrase>? _phraseEvents;
  StreamSubscription<LiveTranslationStop>? _stopEvents;
  StreamSubscription<double>? _levels;
  Timer? _cap;
  Future<void>? _starting;
  bool _disposed = false;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Clears what the mic of [composer] said.
  void dismiss(Object composer) {
    if (!identical(_problemOwner, composer) || _problem == null) return;
    _problem = null;
    _problemOwner = null;
    _notify();
  }

  void _say(Object composer, DictationProblem problem) {
    _problem = problem;
    _problemOwner = composer;
    _notify();
  }

  /// Tap on the mic: listens for [composer], or stops if it already is.
  /// Another composer's dictation is finished first.
  Future<void> toggle(Object composer, DictationWords onWords) async {
    if (isActive(composer)) {
      if (_phase == DictationPhase.listening) await stop();
      return;
    }
    await start(composer, onWords);
  }

  /// Starts listening for [composer]. [onWords] is given the words heard so
  /// far each time they change, and the final words once listening stops.
  Future<void> start(Object composer, DictationWords onWords) async {
    if (_phase == DictationPhase.listening) await stop();
    if (_phase != DictationPhase.idle) return;
    final starting = _start(composer, onWords);
    _starting = starting;
    try {
      await starting;
    } finally {
      if (identical(_starting, starting)) _starting = null;
      if (_phase == DictationPhase.idle) inAppSound.records(this, false);
    }
  }

  Future<void> _start(Object composer, DictationWords onWords) async {
    _problem = null;
    _problemOwner = null;
    if (_recordingOn()) return _say(composer, DictationProblem.recordingOn);
    _owner = composer;
    _phase = DictationPhase.starting;
    _notify();

    final recorder = _made ??= _recorder();
    _backend = recorder;
    final DictationProblem? refused = await _microphone(recorder);
    if (_cancelledWhileStarting(composer)) return;
    if (refused != null) return _abandon(composer, refused);

    final from = _language();
    final hearsLive = await _hearsLive(from);
    final readiness = await _readiness(device);
    Transcriber? fallback;
    if (readiness == TranscriberReadiness.ready) {
      fallback = device;
    } else if (cloud != null && await _safely(_cloudAllowed, false)) {
      fallback = cloud;
    }
    if (_cancelledWhileStarting(composer)) return;
    if (!hearsLive && fallback == null) {
      return _abandon(composer, switch (readiness) {
        TranscriberReadiness.needsDownload => DictationProblem.needsDownload,
        TranscriberReadiness.needsSystemFeature =>
          DictationProblem.speechDenied,
        TranscriberReadiness.preparing => DictationProblem.preparing,
        _ => DictationProblem.unavailable,
      });
    }
    _route = hearsLive
        ? DictationRoute.live
        : identical(fallback, cloud)
        ? DictationRoute.cloud
        : DictationRoute.device;
    _fallback = fallback;
    _liveFailed = false;
    _phrases.clear();
    _onWords = onWords;

    final directory = _tempDirectory ?? Directory.systemTemp;
    final path =
        '${directory.path}/$filePrefix${DateTime.now().microsecondsSinceEpoch}-'
        '${Random().nextInt(1 << 32)}.m4a';
    _path = path;
    // On Android only one capture of the microphone runs safely, so there
    // the live session records the file itself, as it does for a voice note
    // heard live.
    final engine = live;
    final recordsItself = hearsLive && engine != null && AppPlatform.isAndroid;
    if (recordsItself) _backend = LiveVoiceRecorder(engine, from: from);
    inAppSound.records(this, true);
    await inAppSound.untilFree();
    if (_cancelledWhileStarting(composer)) return;
    // After the wait: cancelling there calls [_reset], which does not cancel
    // these, so listening first would leave the next dictation hearing twice.
    if (hearsLive && engine != null) {
      _phraseEvents = engine.phrases.listen(_onPhrase);
      _stopEvents = engine.stops.listen((_) => _liveFailed = true);
    }
    try {
      await _backend!.start(path);
    } catch (error) {
      debugPrint('KapyNotes: dictation could not start: ${error.runtimeType}');
      await _clear(path);
      // A microphone that won't open is, to the person, one that isn't there:
      // unplugged, taken, or a computer with no sound input at all.
      return _abandon(composer, DictationProblem.noMicrophone);
    }
    if (hearsLive && engine != null && !recordsItself) {
      try {
        await engine.start(from: from);
      } catch (error) {
        debugPrint(
          'KapyNotes: live hearing did not start: ${error.runtimeType}',
        );
        _liveFailed = true;
      }
    }
    if (!identical(_owner, composer)) {
      // Cancelled while it was starting: [cancel] had nothing to end yet.
      await _end();
      return;
    }
    if (_liveFailed && _fallback == null) {
      await _end();
      return _say(composer, DictationProblem.failed);
    }
    _levels = _backend!.amplitude.listen(_onLevel);
    _cap = Timer(maxDuration, () => unawaited(stop()));
    _phase = DictationPhase.listening;
    _notify();
  }

  /// Whether [cancel] came for [composer] while it was still starting, in
  /// which case nothing is listening and nothing is said.
  bool _cancelledWhileStarting(Object composer) {
    if (identical(_owner, composer)) return false;
    _reset();
    _notify();
    return true;
  }

  /// Null when the microphone is there and allowed.
  Future<DictationProblem?> _microphone(VoiceRecorderBackend recorder) async {
    try {
      if (!await recorder.hasMicrophone()) return DictationProblem.noMicrophone;
    } catch (error) {
      debugPrint(
        'KapyNotes: could not look for a microphone: ${error.runtimeType}',
      );
    }
    try {
      if (!await recorder.hasPermission()) {
        return DictationProblem.microphoneDenied;
      }
    } catch (error) {
      debugPrint(
        'KapyNotes: no microphone for dictation: ${error.runtimeType}',
      );
      return DictationProblem.unavailable;
    }
    return null;
  }

  Future<bool> _hearsLive(String from) async {
    final engine = live;
    if (engine == null) return false;
    try {
      if (!await engine.isAvailable()) return false;
      final status = await engine.pairStatus(from, null);
      return status.status == LivePairStatus.installed;
    } catch (error) {
      debugPrint('KapyNotes: live hearing unavailable: ${error.runtimeType}');
      return false;
    }
  }

  static Future<TranscriberReadiness> _readiness(
    Transcriber? transcriber,
  ) async {
    if (transcriber == null) return TranscriberReadiness.unsupported;
    try {
      return await transcriber.readiness();
    } catch (_) {
      return TranscriberReadiness.unsupported;
    }
  }

  static Future<T> _safely<T>(Future<T> Function() ask, T otherwise) async {
    try {
      return await ask();
    } catch (_) {
      return otherwise;
    }
  }

  void _abandon(Object composer, DictationProblem problem) {
    _backend = null;
    _route = null;
    if (identical(_owner, composer)) {
      _owner = null;
      _phase = DictationPhase.idle;
    }
    _say(composer, problem);
  }

  void _onPhrase(LivePhrase phrase) {
    if (_phase == DictationPhase.idle) return;
    final heard = phrase.heard.trim();
    if (heard.isEmpty) {
      _phrases.remove(phrase.id);
    } else {
      _phrases[phrase.id] = heard;
    }
    _onWords?.call(_spoken, done: false);
  }

  String get _spoken {
    final ids = _phrases.keys.toList()..sort();
    return ids.map((id) => _phrases[id]).join(' ').trim();
  }

  void _onLevel(double dbfs) {
    // A quiet room reads about -60, speech -30 to -10.
    final level = ((dbfs + 60) / 50).clamp(0.0, 1.0);
    if ((level - _level).abs() < 0.04) return;
    _level = level;
    _notify();
  }

  /// Stops listening and writes the words: at once where they were heard
  /// live, otherwise once the recording is read.
  Future<void> stop() async {
    final starting = _starting;
    if (starting != null) await starting;
    if (_phase != DictationPhase.listening) return;
    final composer = _owner!;
    _phase = DictationPhase.working;
    _level = 0;
    _cap?.cancel();
    _notify();

    final path = _path;
    final backend = _backend;
    String? written;
    try {
      written = await backend?.stop();
    } catch (error) {
      debugPrint('KapyNotes: dictation could not stop: ${error.runtimeType}');
    }
    final engine = live;
    if (_route == DictationRoute.live &&
        engine != null &&
        backend is! LiveVoiceRecorder) {
      try {
        await engine.stop();
      } catch (_) {}
    }
    await _unlisten();
    inAppSound.records(this, false);

    // Live words that stopped part way are only a part: the recording is
    // read whole instead, and they stand only if that can't be done.
    final heard = _spoken;
    final fallback = _fallback;
    var words = _liveFailed && fallback != null ? '' : heard;
    var failed = false;
    final file = written ?? path;
    if (words.isEmpty && fallback != null && file != null) {
      try {
        final draft = await fallback.transcribe(
          audio: File(file),
          requestId: _requestId(),
          language: identical(fallback, cloud) ? _cloudLanguage() : null,
        );
        words = draft.segments.map((s) => s.t.trim()).join(' ').trim();
      } catch (error) {
        debugPrint(
          'KapyNotes: dictation could not be written: ${error.runtimeType}',
        );
        words = heard;
        failed = heard.isEmpty;
      }
    }
    await _clear(path);
    if (written != null && written != path) await _clear(written);
    _reset();
    if (words.isNotEmpty) {
      _onWords?.call(words, done: true);
    } else {
      _say(
        composer,
        failed ? DictationProblem.failed : DictationProblem.nothingHeard,
      );
    }
    _onWords = null;
    _notify();
  }

  /// Ends listening for [composer] and keeps nothing: its composer went.
  Future<void> cancel(Object composer) async {
    if (!identical(_owner, composer)) {
      if (identical(_problemOwner, composer)) {
        _problem = null;
        _problemOwner = null;
      }
      return;
    }
    if (_phase == DictationPhase.starting) {
      // [_start] sees it at its next step, and ends there.
      _owner = null;
      _onWords = null;
      return;
    }
    if (_phase != DictationPhase.listening) {
      _onWords = null;
      return;
    }
    await _end();
  }

  Future<void> _end() async {
    final path = _path;
    final backend = _backend;
    _cap?.cancel();
    try {
      await backend?.cancel();
    } catch (_) {}
    final engine = live;
    if (_route == DictationRoute.live &&
        engine != null &&
        backend is! LiveVoiceRecorder) {
      try {
        await engine.stop();
      } catch (_) {}
    }
    await _unlisten();
    inAppSound.records(this, false);
    await _clear(path);
    _onWords = null;
    _reset();
    _notify();
  }

  void _reset() {
    _backend = null;
    _path = null;
    _route = null;
    _fallback = null;
    _owner = null;
    _level = 0;
    _phrases.clear();
    _phase = DictationPhase.idle;
  }

  Future<void> _unlisten() async {
    await _phraseEvents?.cancel();
    await _stopEvents?.cancel();
    await _levels?.cancel();
    _phraseEvents = null;
    _stopEvents = null;
    _levels = null;
  }

  /// The file and, on a phone, the stream written beside it until it stops.
  static Future<void> _clear(String? path) async {
    if (path == null) return;
    for (final file in [File(path), File(adtsBeside(path))]) {
      try {
        if (await file.exists()) await file.delete();
      } catch (error) {
        debugPrint(
          'KapyNotes: could not delete dictation audio: ${error.runtimeType}',
        );
      }
    }
  }

  static String _requestId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  /// Deletes dictation audio a killed app left behind: an hour old, so a
  /// dictation still listening, whose file is written as it goes, keeps its
  /// own.
  static Future<void> sweep({Directory? directory}) async {
    try {
      final dir = directory ?? Directory.systemTemp;
      if (!await dir.exists()) return;
      final cutoff = DateTime.now().subtract(const Duration(hours: 1));
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        if (!entity.uri.pathSegments.last.startsWith(filePrefix)) continue;
        if ((await entity.stat()).modified.isAfter(cutoff)) continue;
        await entity.delete();
      }
    } catch (error) {
      debugPrint(
        'KapyNotes: could not sweep dictation audio: ${error.runtimeType}',
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (_phase == DictationPhase.listening ||
        _phase == DictationPhase.working) {
      unawaited(_end().whenComplete(() => _made?.dispose()));
    } else {
      unawaited(_made?.dispose());
    }
    super.dispose();
  }
}
