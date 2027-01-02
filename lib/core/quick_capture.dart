import 'dart:async';
import 'dart:io' show Platform;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/daily_separator.dart';
import '../data/note.dart';
import '../data/notes_store.dart';
import '../data/onboarding.dart';
import 'platform.dart';

/// How the app was opened, as far as it changes what the user meets.
enum LaunchIntent {
  /// The icon, a recent-apps card, anything ordinary. A draft typed on the
  /// way in becomes a note of its own.
  open,

  /// **Write**, from a widget on the Home Screen, its Lock Screen twin, or a
  /// control. A draft continues the note last written in instead of starting
  /// another, and there is nothing to do on arrival but be in it.
  continueWriting,

  /// **Dictate**. The same note, with a recording started in it.
  dictate,

  /// **Capture**. The same note, with its camera open over it.
  capture,

  /// A tap on a recording's notification on Android, or its Live Activity on
  /// the iPhone: back to the note being recorded into. With no recording
  /// left to go back to, an ordinary launch.
  recording,

  /// A tap on the notification that says noise was removed, on Android: the
  /// note that holds the recording, which the tap names
  /// ([QuickCapture.takeNoiseNote]).
  noiseRemoved,

  /// Photos, videos or audio shared from another app, passed on by Android
  /// or waiting from the Share extension on an iPhone or iPad. They open
  /// Kapy AI, so the app starts with no note in front of it, no caret
  /// and no keyboard until Kapy AI's field takes them.
  share,

  /// **Call Kapy**, from its widget, a control, a shortcut or a tile. A talk,
  /// or what the Call button shows when a talk cannot start. Never the last
  /// note carried on.
  call,

  /// **New note**. A note of its own, not the one last written in.
  newNote,

  /// **New voice note**. A note of its own, with a recording started in it.
  newVoiceNote,

  /// **New task**. Tasks, on the row a task is added to.
  newTask,

  /// **Take a photo**. A note of its own, with its camera open over it.
  takePhoto;

  /// Whether this arrival belongs in the note last written in.
  ///
  /// Write, Dictate and Capture do. The widget is a way back into the
  /// notebook, not a way to add to the pile: a note per tap would shred a
  /// notebook into one-line fragments, and on a plan that caps how many notes
  /// an account may hold it would spend that allowance on them. Call Kapy and
  /// the shortcuts that make their own note do not. A recording knows its own
  /// note.
  bool get continuesLastNote => switch (this) {
    LaunchIntent.continueWriting ||
    LaunchIntent.dictate ||
    LaunchIntent.capture => true,
    LaunchIntent.open ||
    LaunchIntent.recording ||
    LaunchIntent.noiseRemoved ||
    LaunchIntent.share ||
    LaunchIntent.call ||
    LaunchIntent.newNote ||
    LaunchIntent.newVoiceNote ||
    LaunchIntent.newTask ||
    LaunchIntent.takePhoto => false,
  };

  /// An empty library stays empty. These arrivals make their own note, a
  /// task, or a talk, and a blank note filed beside that would be a second
  /// one the tap did not ask for.
  bool get skipsBlankNote => switch (this) {
    LaunchIntent.call ||
    LaunchIntent.newNote ||
    LaunchIntent.newVoiceNote ||
    LaunchIntent.newTask ||
    LaunchIntent.takePhoto => true,
    LaunchIntent.open ||
    LaunchIntent.continueWriting ||
    LaunchIntent.dictate ||
    LaunchIntent.capture ||
    LaunchIntent.recording ||
    LaunchIntent.noiseRemoved ||
    LaunchIntent.share => false,
  };

  /// A new note, not the last one carried on and not a blank filed for an
  /// empty library. New voice note and Take a photo start in that note.
  bool get makesOwnNote => switch (this) {
    LaunchIntent.newNote ||
    LaunchIntent.newVoiceNote ||
    LaunchIntent.takePhoto => true,
    LaunchIntent.open ||
    LaunchIntent.continueWriting ||
    LaunchIntent.dictate ||
    LaunchIntent.capture ||
    LaunchIntent.recording ||
    LaunchIntent.noiseRemoved ||
    LaunchIntent.share ||
    LaunchIntent.call ||
    LaunchIntent.newTask => false,
  };

  /// What a tap says to try again, once what is over the page is done.
  /// Null when the arrival has nothing to run out of sight.
  String? get againName => switch (this) {
    LaunchIntent.dictate => 'Dictate',
    LaunchIntent.capture => 'Capture',
    LaunchIntent.call => 'Call Kapy',
    LaunchIntent.newNote => 'New note',
    LaunchIntent.newVoiceNote => 'New voice note',
    LaunchIntent.newTask => 'New task',
    LaunchIntent.takePhoto => 'Take a photo',
    LaunchIntent.open ||
    LaunchIntent.continueWriting ||
    LaunchIntent.recording ||
    LaunchIntent.noiseRemoved ||
    LaunchIntent.share => null,
  };
}

/// The widgets' half of the app: one tap, and the user is back in the note
/// they were writing, below where they stopped, with the keyboard up — and,
/// for two of the three actions, with the camera or the recorder already
/// going.
///
/// Which action was tapped is the only thing the platform has to say. It says
/// it once, on the way in, and the app spends it: what to write, and where,
/// is the app's own business and always was.
class QuickCapture {
  const QuickCapture._();

  @visibleForTesting
  static const MethodChannel channel = MethodChannel('kapynotes/quick_capture');

  /// How long the platform gets to say why the app was opened.
  ///
  /// The deadline is here so that a host which somehow never replies costs a
  /// fraction of a second rather than stranding the app on its launch
  /// surface — and even that fraction is spent on a surface the user can
  /// already type into. A busy main thread can miss it, which is why Android
  /// hands a cold start's action over with Dart's arguments instead.
  static const Duration _answerDeadline = Duration(milliseconds: 400);

  /// How long after the ask a late answer may still run its action. A slow
  /// cold start answers within a few seconds; later than this, the person is
  /// already using the app, and the action would interrupt them.
  static const Duration _lateLimit = Duration(seconds: 10);

  /// The action the platform named as it started Dart, until it is collected.
  static LaunchIntent? _startedWith;

  /// Takes the action from `main`'s arguments, where Android puts a cold
  /// start's widget action.
  ///
  /// Asking over the channel instead means asking a main thread that is, at
  /// that moment, bringing up the window and the keyboard. On an emulator its
  /// answer missed [_answerDeadline] in two cold launches out of three, which
  /// dropped Dictate and Capture and held Write back by the whole deadline.
  /// The activity takes the action off its intent as it hands it over, so the
  /// channel never answers it a second time.
  ///
  /// On an iPhone or iPad, where the launch has no arguments, the app names
  /// a share waiting in the Share extension's inbox in [launchVariable].
  static void startedWith(
    List<String> args, {
    Map<String, String>? environment,
  }) {
    final name = args.isNotEmpty
        ? args.first
        : AppPlatform.isIOS
        ? (environment ?? Platform.environment)[launchVariable]
        : null;
    if (name != null) _startedWith = _named(name);
  }

  /// Where ios/Runner/ShareInbox.swift names a launch with shares waiting.
  @visibleForTesting
  static const launchVariable = 'KAPYNOTES_LAUNCH';

  /// Whether the platform started Dart for a share, asked before
  /// [launchIntent] collects it: the first frame is drawn before then.
  static bool get startedForShare => _startedWith == LaunchIntent.share;

  /// Why the app was opened, according to the platform.
  ///
  /// Safe to start before storage is read and to await once it has been:
  /// nothing here touches a note. Answering [LaunchIntent.open] is the
  /// fallback for every failure, because opening normally is what an app that
  /// cannot tell should do.
  ///
  /// The platform answers once and then forgets, so this is also how a tap
  /// that arrives while the app is already running is collected: whoever asks
  /// next gets it, and nobody gets it twice.
  ///
  /// [token] is a tap pushed while the app was already up. It collects only
  /// that tap, and leaves a cold start's action for the ask that has none.
  static Future<LaunchIntent> launchIntent({String? token}) async {
    if (!AppPlatform.isMobile) return LaunchIntent.open;
    if (token == null) {
      final started = _startedWith;
      if (started != null) {
        _startedWith = null;
        return started;
      }
    }
    final asked = clock.now();
    final answer = channel
        .invokeMethod<String>('launchIntent', token)
        .then(_named, onError: (_) => LaunchIntent.open);
    try {
      return await answer.timeout(_answerDeadline);
    } on TimeoutException {
      // A busy cold start can answer after the deadline, and the host gives
      // the action up as it answers, so it is kept for [lateIntent] rather
      // than lost.
      final late = answer.then(
        (intent) => clock.now().difference(asked) > _lateLimit
            ? LaunchIntent.open
            : intent,
      );
      final earlier = _late;
      _late = earlier == null
          ? late
          : earlier.then(
              (intent) => intent == LaunchIntent.open ? late : intent,
            );
      return LaunchIntent.open;
    }
  }

  /// An answer that missed [_answerDeadline], until it is collected.
  static Future<LaunchIntent>? _late;

  /// The action whose answer missed the launch's deadline, once it arrives,
  /// or [LaunchIntent.open] when every answer was on time or the late one
  /// came after [_lateLimit]. Collected once.
  static Future<LaunchIntent> lateIntent() {
    final late = _late;
    _late = null;
    return late ?? Future.value(LaunchIntent.open);
  }

  /// A tap the platform pushed while the app was already up, until the page
  /// is listening. The push carries a token, and only the ask that names it
  /// collects that tap, so a resume that asks with none cannot spend it too.
  static String? _queuedToken;
  static void Function(String? token)? _onLate;
  static bool _handlerInstalled = false;

  /// Hears a tap pushed while the notes are still loading. Asked once, at the
  /// start of the load: a push that arrives before the page is up is kept,
  /// and [listen] spends it. A second call does nothing.
  static void ensureListening() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    channel.setMethodCallHandler((call) async {
      if (call.method != 'lateIntent') return null;
      final token = call.arguments as String?;
      final listener = _onLate;
      if (listener != null) {
        listener(token);
      } else if (token != null) {
        _queuedToken = token;
      }
      return null;
    });
  }

  /// Runs [onLate] for a tap pushed while the app is up, including one that
  /// arrived before the page was listening. One listener: the page that is
  /// on screen.
  static void listen(void Function(String? token) onLate) {
    ensureListening();
    _onLate = onLate;
    final queued = _queuedToken;
    if (queued == null) return;
    _queuedToken = null;
    onLate(queued);
  }

  /// The page is gone. A tap that arrives before the next one is kept.
  static void stopListening() {
    _onLate = null;
  }

  /// Drops the listener, so a test starts with none.
  @visibleForTesting
  static void resetListening() {
    _onLate = null;
    _queuedToken = null;
    _handlerInstalled = false;
    channel.setMethodCallHandler(null);
  }

  /// The note a tap on Remove noise's notification named, until it is
  /// collected.
  static String? _noiseNote;

  /// The note [LaunchIntent.noiseRemoved] opens. Collected once.
  static String? takeNoiseNote() {
    final id = _noiseNote;
    _noiseNote = null;
    return id;
  }

  /// The intent the platform named, or [LaunchIntent.open] for a name this
  /// version of the app does not know — an older app under a newer widget.
  /// Remove noise's notification names its note after the intent.
  static LaunchIntent _named(String? name) {
    final noise = '${LaunchIntent.noiseRemoved.name}:';
    if (name != null && name.startsWith(noise)) {
      _noiseNote = name.substring(noise.length);
      return LaunchIntent.noiseRemoved;
    }
    for (final intent in LaunchIntent.values) {
      if (intent.name == name) return intent;
    }
    return LaunchIntent.open;
  }

  /// The note a widget tap carries on: [target], the note the app opens on,
  /// while it is still in the list, or else the one edited last. Null when
  /// there is none to carry on and the tap starts a note of its own.
  ///
  /// A drawing's body is its title, and words added there would be too. A
  /// library that is only the welcome note is the same as an empty one: it
  /// is there to be read, so nothing is carried on in it.
  static Note? continuing(NotesStore notes, {Note? target}) {
    final last =
        target != null &&
            !target.isArchived &&
            !target.isTrashed &&
            !target.isHidden
        ? target
        : notes.lastEditedNote;
    if (Onboarding.holdsOnlyWelcome(notes) || last == null || last.isDrawing) {
      return null;
    }
    return last;
  }

  /// Files [draft] — whatever was typed on the launch surface before storage
  /// finished loading — and returns the note it belongs to.
  ///
  /// Continuing appends at the same position opening the note by hand would
  /// have prepared: one blank line below the last of it. With nothing to
  /// continue, because this is a first launch or the last note was deleted on
  /// another device, the most recently edited note is simply the one that
  /// gets created.
  static Note file(
    NotesStore notes,
    String draft,
    LaunchIntent intent, {
    Note? target,
  }) {
    final last = intent.continuesLastNote
        ? continuing(notes, target: target)
        : null;
    if (last == null) {
      return draft.isEmpty
          ? notes.create(body: Note.blankBody, authored: false)
          : notes.create(body: draft);
    }
    // Nothing was typed on the way in — the usual case, since storage loads
    // faster than a first keystroke. The note is already where it should be.
    if (draft.isEmpty) return last;

    // Formats are offsets into the text and the text only grows here, so they
    // survive the append untouched.
    notes.updateDocument(
      last.id,
      '${DailySeparator.prepareForAppend(last.body)}$draft',
      last.formats,
    );
    return notes.byId(last.id) ?? last;
  }
}
