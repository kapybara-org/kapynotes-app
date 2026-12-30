import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../audio/microphone_settings.dart';
import '../calendar/calendar_model.dart';
import '../core/meeting_control_panel.dart';
import '../core/platform.dart';
import '../core/region_time.dart';
import '../core/theme.dart';
import '../meetings/call_sense.dart';
import '../meetings/meeting_audio.dart';
import '../meetings/meeting_control.dart';
import '../meetings/meeting_language.dart';
import '../meetings/meeting_prefs.dart';
import '../meetings/meeting_timeline.dart' show meetingSpan;
import 'app_logo.dart';
import 'kapy_ai/kapy_ai_parts.dart';

/// Where this computer lets Kapy Notes use the microphone: System
/// Settings' Privacy on a Mac, Settings' privacy page on Windows. Null on
/// Linux, which has no such switch.
Uri? microphoneSettingsUrl() => AppPlatform.isMacOS
    ? Uri.parse(
        'x-apple.systempreferences:com.apple.preference.security'
        '?Privacy_Microphone',
      )
    : AppPlatform.isWindows
    ? Uri.parse('ms-settings:privacy-microphone')
    : null;

/// The red of recording, wherever a meeting is recorded or set to be.
const Color meetingRed = Color(0xFFE5484D);

/// The live control's colours: black whatever the theme, like the notch it
/// grows out of.
abstract final class _Ink {
  static const pill = Color(0xFF0B0B0C);
  static const text = Color(0xFFFAFAFA);
  static const mute = Color(0xFFA1A1A6);
  static const button = Color(0xFF2C2C2E);
  static const buttonText = Color(0xFFE5E5EA);
  static const red = meetingRed;
  static const amber = Color(0xFFF2C14E);
  static const danger = Color(0xFFFF8F92);
  static const rule = Color(0xFF3A3A3C);
  static const edge = Color(0x26FFFFFF);
}

const double _logoSize = 36;

/// Icons only the live control draws.
abstract final class MeetingIcons {
  static const message = KapyIconData(0xE2D0, HugeIcons.strokeRoundedMessage01);
}

TextStyle _style(
  double size, {
  double weight = AppWeight.regular,
  Color color = _Ink.text,
  bool mono = false,
  double? line,
}) => chromeStyle(
  size: size,
  line: line,
  weight: weight,
  color: color,
  family: mono ? AppFonts.mono : null,
  tabular: true,
);

/// h:mm:ss past an hour, m:ss before.
String controlTime(Duration time) {
  final seconds = time.inSeconds % 60;
  final minutes = time.inMinutes % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return time.inHours > 0
      ? '${time.inHours}:${two(minutes)}:${two(seconds)}'
      : '${time.inMinutes}:${two(seconds)}';
}

/// What the open Writing face says it writes: the notes only when a
/// summary comes too.
String writingTitle(ControlWriting writing) =>
    writing.notes ? 'Writing the notes' : 'Writing down what was said';

/// How long Writing should still take: "about 2 min".
String writingLeft(Duration left) =>
    'about ${math.max(1, (left.inSeconds / 60).ceil())} min';

/// What the control says once a recording was thrown away for having
/// heard nothing from start to end.
({String title, String sub}) nothingHeardWords({
  required bool onlyMicrophone,
}) => (
  title: 'Nothing was heard',
  sub: onlyMicrophone
      ? 'Your microphone was silent the whole time, so the recording '
            'isn’t kept.'
      : 'Your microphone and $kapyThisDevice’s sound were silent the whole '
            'time, so the recording isn’t kept.',
);

/// What a recording says while it hears nothing: see
/// [ControlLive.nothingHeard].
const String nothingHeardYet = 'Not hearing anything yet';

/// What Notes are ready says, for [notes]: what the note holds, then the
/// meeting, its length and, when there are some, its to-dos.
({String title, String sub}) readyWords(NotesReady notes) {
  final todos = notes.todos;
  return (
    title: switch (notes.holds) {
      NotesHold.notes => 'Notes are ready',
      NotesHold.words => 'What was said is written down',
      NotesHold.recording => 'The recording is kept in a note',
    },
    sub: [
      notes.title,
      meetingSpan(notes.length.inMilliseconds),
      if (notes.holds == NotesHold.notes && todos > 0)
        todos == 1 ? '1 to-do' : '$todos to-dos',
    ].join(' · '),
  );
}

/// Who is in [meeting] besides the person, longest first: "Arjun, Priya
/// and Li", or "Arjun, Priya and 3 more", then "5 people". Empty with
/// nobody else there. One whose first name the title already says, as
/// "Call with Arjun" does, isn't said again.
List<String> meetingPeople(CalendarEvent? meeting) {
  if (meeting == null) return const [];
  final title = _words(meeting.title);
  final others = [
    for (final person in meeting.attendees)
      if (!person.self && !_says(title, _words(_firstName(person)))) person,
  ];
  final names = <String>[
    for (final person in others)
      if (_firstName(person) case final first when first.isNotEmpty) first,
  ];
  final count = others.length;
  final named = switch (names.length) {
    _ when count == 0 => null,
    0 => null,
    1 when count == 1 => names[0],
    1 => '${names[0]} and ${count - 1} more',
    2 when count == 2 => '${names[0]} and ${names[1]}',
    3 when count == 3 => '${names[0]}, ${names[1]} and ${names[2]}',
    _ => '${names[0]}, ${names[1]} and ${count - 2} more',
  };
  return [?named, if (count > 1) '$count people'];
}

String _firstName(CalendarPerson person) =>
    (person.name ?? '').trim().split(RegExp(r'\s+')).first;

/// [text]'s words in lower case, whatever their script or accents.
List<String> _words(String text) => [
  for (final word in RegExp(
    r'[\p{L}\p{M}\p{N}]+',
    unicode: true,
  ).allMatches(text.toLowerCase()))
    word[0]!,
];

/// Whether [words] hold all of [name], word for word: "Ana" is in "Ana's
/// review" but not in "Analytics review".
bool _says(List<String> words, List<String> name) {
  if (name.isEmpty) return false;
  for (var at = 0; at + name.length <= words.length; at++) {
    var all = true;
    for (var i = 0; i < name.length && all; i++) {
      all = words[at + i] == name[i];
    }
    if (all) return true;
  }
  return false;
}

/// What the control asks after a long quiet: about the call, or about a
/// meeting in a room when no call app is part of the recording.
String stillThereTitle({required bool inCall}) =>
    inCall ? 'Still in the call?' : 'Still in the meeting?';

/// The line under it, the longest that fits: when the recording stops,
/// [stops] on the region's clock, and why when there's room.
List<String> stillThereLines(String stops) => [
  'Nobody has been heard for 10 minutes. Recording stops at $stops.',
  'Nobody heard for 10 minutes · stops at $stops',
  'Recording stops at $stops',
];

/// The question's title: the meeting on, or the app holding the
/// microphone. Linux's notification asks with the same words.
String askingTitle(String app, CalendarEvent? meeting) =>
    meeting?.title.trim().isNotEmpty ?? false
    ? meeting!.title.trim()
    : app.isEmpty
    ? 'A call'
    : 'A call in $app';

/// More › on the question about a call in a browser: never ask about [app].
String neverInBrowserTitle(String app) =>
    app.isEmpty ? 'Don’t ask in this browser' : 'Don’t ask in $app';

/// The question's lines under its title: who is in the meeting, and that
/// its words are written down on this computer, as a meeting's always are,
/// whatever voice notes are set to; only recorded on it while it can't
/// write down the meeting's language ([unwritten]), as the line under the
/// question then says, or can't write anything down at all.
List<String> askingLines(CalendarEvent? meeting, {bool unwritten = false}) {
  final where = '${unwritten ? 'recorded' : 'written down'} on $kapyThisDevice';
  final people = meetingPeople(meeting);
  return [
    for (final one in people) '$one · $where',
    if (people.isEmpty) '${where[0].toUpperCase()}${where.substring(1)}',
  ];
}

/// That this computer can't write down a meeting in [language],
/// ISO-639-1: the recording goes on, and its sound waits for another
/// language.
String unwrittenWords(String language) =>
    '${kapyThisDevice[0].toUpperCase()}${kapyThisDevice.substring(1)} '
    'can’t write down ${languageName(language)}';

/// Why a recording couldn't start, and what was kept.
String failureWords(MeetingAudioError error, {required bool splitKept}) {
  final why = switch (error) {
    MeetingAudioError.microphoneRefused when AppPlatform.isSnap =>
      '$snapMicrophoneOff.',
    MeetingAudioError.microphoneRefused when AppPlatform.isLinux =>
      'Kapy Notes couldn’t use the microphone.',
    MeetingAudioError.microphoneRefused =>
      'Kapy Notes isn’t allowed to use the microphone.',
    MeetingAudioError.noMicrophone =>
      'There’s no microphone on $kapyThisDevice to record from.',
    MeetingAudioError.noSpace =>
      'There isn’t enough space left on $kapyThisDevice.',
    MeetingAudioError.other => 'Something on $kapyThisDevice stopped it.',
  };
  final kept = splitKept
      ? 'What was recorded before the split is kept.'
      : 'Nothing was recorded.';
  return '$why $kept';
}

/// The live control in its view: the panel's size is whatever this
/// measures.
class MeetingControlView extends StatelessWidget {
  const MeetingControlView({
    super.key,
    required this.panel,
    required this.control,
    required this.level,
    required this.onEditLine,
    required this.onOpenNotes,
    required this.onMicrophoneSettings,
    required this.onOpenNote,
    required this.increaseContrast,
    required this.contrastChanges,
    required this.onShareNote,
    this.onLanguageSettings,
  });

  final MeetingControlPanel panel;
  final MeetingControl control;
  final ValueListenable<double> level;
  final VoidCallback onEditLine;
  final ValueChanged<CalendarEvent> onOpenNotes;

  /// Opens where the computer lets Kapy Notes use the microphone.
  final VoidCallback onMicrophoneSettings;

  /// Brings the window forward with a note in it.
  final ValueChanged<String> onOpenNote;

  /// Brings the window forward with a note in it and its Share open.
  final ValueChanged<String> onShareNote;

  /// Opens Settings › Voice at the language meetings are written down in.
  final VoidCallback? onLanguageSettings;

  /// Whether the app is set to more contrast: Increase Contrast's clear
  /// outline goes round the control too.
  final bool Function() increaseContrast;

  /// Whatever changes [increaseContrast].
  final Listenable contrastChanges;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([panel, contrastChanges]),
    builder: (context, _) {
      final view = panel.view;
      if (view == null) return const ViewCollection(views: []);
      return View(
        view: view,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: KapyTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(highContrast: increaseContrast()),
            child: child!,
          ),
          home: Material(
            type: MaterialType.transparency,
            child: _LogoReady(
              child: Align(
                alignment: panel.place == MeetingPlace.corner
                    ? Alignment.topRight
                    : Alignment.topCenter,
                child: _Measured(
                  child: _FaceFit(
                    onFit: panel.fit,
                    child: ListenableBuilder(
                      listenable: control,
                      builder: (context, _) => MeetingControlFace(
                        face: control.face,
                        control: control,
                        level: level,
                        screen: panel.screen,
                        aroundNotch: panel.aroundNotch,
                        onEditLine: onEditLine,
                        onOpenNotes: onOpenNotes,
                        onMicrophoneSettings: onMicrophoneSettings,
                        onLanguageSettings: onLanguageSettings,
                        onOpenNote: onOpenNote,
                        onShareNote: onShareNote,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Where a face says the size it is going to, and how long it flows there,
/// if it does: the panel, which sizes its window to hold it.
class _FaceFit extends InheritedWidget {
  const _FaceFit({required this.onFit, required super.child});

  final void Function(Size size, {Duration? flowing}) onFit;

  static void Function(Size size, {Duration? flowing})? of(
    BuildContext context,
  ) => context.getInheritedWidgetOfExactType<_FaceFit>()?.onFit;

  @override
  bool updateShouldNotify(_FaceFit oldWidget) => oldWidget.onFit != onFit;
}

/// Decodes the question's logo as soon as the view is there, so the
/// question never shows with an empty square where it goes.
class _LogoReady extends StatefulWidget {
  const _LogoReady({required this.child});

  final Widget child;

  @override
  State<_LogoReady> createState() => _LogoReadyState();
}

class _LogoReadyState extends State<_LogoReady> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pixels = (_logoSize * MediaQuery.devicePixelRatioOf(context)).ceil();
    unawaited(
      precacheImage(
        ResizeImage(
          const AssetImage(AppLogo.assetPath),
          width: pixels,
          height: pixels,
        ),
        context,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Lays [child] out at its own size, whatever the window's is: the face
/// says what size it goes to itself (_FaceFit).
class _Measured extends StatelessWidget {
  const _Measured({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => UnconstrainedBox(
    alignment: Alignment.topCenter,
    // Until a window that resizes on its own time (X11's) has taken a new
    // face's size, what doesn't fit yet is cut off rather than overflowing.
    clipBehavior: Clip.hardEdge,
    child: child,
  );
}

class _SizeReporter extends SingleChildRenderObjectWidget {
  const _SizeReporter({required this.onSize, super.child});

  final ValueChanged<Size> onSize;

  @override
  _RenderSizeReporter createRenderObject(BuildContext context) =>
      _RenderSizeReporter(onSize);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSizeReporter renderObject,
  ) => renderObject.onSize = onSize;
}

class _RenderSizeReporter extends RenderProxyBox {
  _RenderSizeReporter(this.onSize);

  ValueChanged<Size> onSize;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    final measured = Size(
      size.width.ceilToDouble(),
      size.height.ceilToDouble(),
    );
    if (measured == _last) return;
    _last = measured;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached && _last == measured) onSize(measured);
    });
  }
}

/// What the control shows for [face]: the same in both places, around the
/// notch when [aroundNotch].
class MeetingControlFace extends StatelessWidget {
  const MeetingControlFace({
    super.key,
    required this.face,
    required this.control,
    required this.level,
    required this.screen,
    required this.aroundNotch,
    required this.onEditLine,
    required this.onOpenNotes,
    required this.onMicrophoneSettings,
    this.onLanguageSettings,
    this.onOpenNote,
    this.onShareNote,
  });

  final ControlFace face;
  final MeetingControl control;
  final ValueListenable<double> level;
  final ControlScreen screen;
  final bool aroundNotch;
  final VoidCallback onEditLine;
  final ValueChanged<CalendarEvent> onOpenNotes;

  /// Opens where the computer lets Kapy Notes use the microphone.
  final VoidCallback onMicrophoneSettings;

  /// Opens Settings › Voice at the language meetings are written down in.
  final VoidCallback? onLanguageSettings;

  /// Brings the window forward with a note in it: Notes are ready's Open.
  final ValueChanged<String>? onOpenNote;

  /// Brings the window forward with a note in it and its Share open: Notes
  /// are ready's Share.
  final ValueChanged<String>? onShareNote;

  static const double width = 520;

  /// How long the control takes to flow from one face to the next.
  static const Duration flow = Duration(milliseconds: 320);

  @override
  Widget build(BuildContext context) {
    final face = this.face;
    if (face is ControlHidden) return const SizedBox.shrink();
    final small =
        face is ControlLive && !face.open && !face.menu ||
        face is ControlWriting && !face.open;
    final menu = switch (face) {
      ControlLive(:final menu) || ControlAsking(:final menu) => menu,
      _ => false,
    };
    return _Flowing(
      aroundNotch: aroundNotch,
      radius: switch ((small, aroundNotch)) {
        (true, true) => const BorderRadius.vertical(
          bottom: Radius.circular(14),
        ),
        (true, false) => BorderRadius.circular(15),
        (false, true) => const BorderRadius.vertical(
          bottom: Radius.circular(_Panel.notchRadius),
        ),
        (false, false) => BorderRadius.circular(_Panel.radius),
      },
      kind:
          '${face.runtimeType} ${small
              ? 'small'
              : menu
              ? 'menu'
              : 'open'}',
      child: _face(context),
    );
  }

  Widget _face(BuildContext context) => switch (face) {
    ControlLive(open: false, menu: false) && final ControlLive live => _small(
      live,
    ),
    ControlWriting(open: false) && final ControlWriting writing =>
      _smallWriting(writing),
    _ => _Panel(
      aroundNotch: aroundNotch,
      notchHeight: screen.notchHeight ?? 0,
      menu: switch (face) {
        ControlLive(:final menu) || ControlAsking(:final menu) => menu,
        _ => false,
      },
      child: _body(context),
    ),
  };

  Widget _small(ControlLive live) => Semantics(
    button: true,
    onTap: control.toggleOpen,
    label: live.offTheRecord
        ? 'Off the record, ${controlTime(live.time)}'
        : 'Recording, ${controlTime(live.time)}',
    child: GestureDetector(
      key: const ValueKey('meeting-control-small'),
      behavior: HitTestBehavior.opaque,
      onTap: control.toggleOpen,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: aroundNotch
              ? _NotchWings(live: live, level: level, screen: screen)
              : _SmallPill(live: live, level: level),
        ),
      ),
    ),
  );

  Widget _body(BuildContext context) => switch (face) {
    ControlAsking(menu: true, :final call) => _askingMenu(
      callAppName(call) ?? '',
    ),
    ControlAsking(
      :final call,
      :final meeting,
      :final inBrowser,
      :final unwritten,
      :final recordedOnly,
    ) =>
      _withUnwritten(
        unwritten,
        _asking(
          callAppName(call) ?? '',
          meeting,
          inBrowser: inBrowser,
          unwritten: unwritten != null || recordedOnly,
        ),
      ),
    ControlStarted(
      byItself: true,
      :final meeting,
      :final line,
      :final unwritten,
    ) =>
      _withUnwritten(unwritten, _byItself(meeting, line)),
    ControlStarted(:final recorded, :final line, :final unwritten) =>
      _withUnwritten(unwritten, _started(recorded, line)),
    ControlLive(menu: true) => _menu(),
    final ControlLive live => _open(live),
    final ControlStillThere still => _stillThere(still),
    final ControlDeleted deleted => _deleted(deleted),
    ControlFailed(:final error, :final splitKept) => _failed(error, splitKept),
    final ControlWriting writing => _writing(writing),
    ControlReady(:final notes) => _ready(notes),
    _ => const SizedBox.shrink(),
  };

  Widget _smallWriting(ControlWriting writing) {
    final left = writing.left;
    return Semantics(
      button: true,
      liveRegion: true,
      onTap: control.toggleOpen,
      label: left == null
          ? writingTitle(writing)
          : '${writingTitle(writing)}, ${writingLeft(left)}',
      child: GestureDetector(
        key: const ValueKey('meeting-writing-small'),
        behavior: HitTestBehavior.opaque,
        onTap: control.toggleOpen,
        child: ExcludeSemantics(
          child: Material(
            type: MaterialType.transparency,
            child: _SmallParts(
              aroundNotch: aroundNotch,
              screen: screen,
              wing: 104,
              lead: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Pie(done: writing.done, size: 13),
                  const SizedBox(width: 7),
                  Text(
                    'Writing',
                    style: _style(12.5, weight: AppWeight.medium),
                  ),
                ],
              ),
              trail: left == null
                  ? null
                  : Text(
                      writingLeft(left),
                      style: _style(12.5, color: _Ink.mute),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _writing(ControlWriting writing) {
    final left = writing.left;
    return Row(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: _Pie(done: writing.done, size: 18),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _Words(
            title: writingTitle(writing),
            sub: [
              writing.title,
              ?(left == null ? null : writingLeft(left)),
            ].join(' · '),
          ),
        ),
      ],
    );
  }

  Widget _ready(NotesReady notes) {
    final words = readyWords(notes);
    return Row(
      children: [
        const AppLogo(size: _logoSize),
        const SizedBox(width: 12),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: _Words(title: words.title, sub: words.sub),
          ),
        ),
        const SizedBox(width: 12),
        if (onShareNote case final share?) ...[
          _Button(
            'Share',
            key: const ValueKey('meeting-ready-share'),
            onPressed: () {
              control.closeReady();
              share(notes.noteId);
            },
          ),
          const SizedBox(width: 6),
        ],
        _Button(
          'Open',
          key: const ValueKey('meeting-ready-open'),
          primary: true,
          onPressed: () {
            control.closeReady();
            onOpenNote?.call(notes.noteId);
          },
        ),
        const SizedBox(width: 4),
        _Button(
          '',
          key: const ValueKey('meeting-ready-close'),
          icon: KapyIcons.closeRounded,
          semantics: 'Close',
          plain: true,
          onPressed: control.closeReady,
        ),
      ],
    );
  }

  Widget _asking(
    String app,
    CalendarEvent? meeting, {
    bool inBrowser = false,
    bool unwritten = false,
  }) {
    final subs = askingLines(meeting, unwritten: unwritten);
    final title = askingTitle(app, meeting);
    return Row(
      children: [
        const AppLogo(size: _logoSize),
        const SizedBox(width: 12),
        Expanded(
          child: _FittedWords(title: title, subs: subs),
        ),
        const SizedBox(width: 12),
        if (inBrowser) ...[
          _Button(
            '',
            key: const ValueKey('meeting-asking-more'),
            icon: KapyIcons.moreHorizontalRounded,
            semantics: 'More',
            onPressed: control.toggleMenu,
          ),
          const SizedBox(width: 8),
        ],
        _Button(
          'Not now',
          key: const ValueKey('meeting-not-now'),
          onPressed: control.notNow,
        ),
        const SizedBox(width: 8),
        _Button(
          'Record',
          key: const ValueKey('meeting-record'),
          dot: _Ink.red,
          primary: true,
          onPressed: () => unawaited(_quietly(control.record)),
        ),
      ],
    );
  }

  Widget _askingMenu(String app) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _MenuItem(
        key: const ValueKey('meeting-never-in-browser'),
        icon: KapyIcons.globeOffOutlined,
        title: neverInBrowserTitle(app),
        sub: 'Turn it back on in Settings › Meetings',
        onTap: control.neverInThisBrowser,
      ),
    ],
  );

  Widget _stillThere(ControlStillThere still) => Row(
    children: [
      const AppLogo(size: _logoSize),
      const SizedBox(width: 12),
      Expanded(
        child: Semantics(
          liveRegion: true,
          child: _FittedWords(
            title: stillThereTitle(inCall: still.inCall),
            subs: stillThereLines(clockTime(still.stopsAt)),
          ),
        ),
      ),
      const SizedBox(width: 12),
      _Button(
        'Stop',
        key: const ValueKey('meeting-quiet-stop'),
        onPressed: () => unawaited(control.stop()),
      ),
      const SizedBox(width: 8),
      _Button(
        'Keep recording',
        key: const ValueKey('meeting-keep-recording'),
        dot: _Ink.red,
        primary: true,
        onPressed: control.keepRecording,
      ),
    ],
  );

  Widget _byItself(CalendarEvent? meeting, String? line) {
    final title = meeting?.title.trim().isNotEmpty ?? false
        ? 'Recording ${meeting!.title.trim()}'
        : 'Recording';
    final sub = line == null
        ? 'Started by itself: this meeting is set to record'
        : 'Started by itself: this meeting is set to record · Line copied';
    return Row(
      children: [
        const _Dot(_Ink.red, 10),
        const SizedBox(width: 12),
        Expanded(
          child: _Words(title: title, sub: sub),
        ),
        const SizedBox(width: 12),
        _Button(
          'Don’t record',
          key: const ValueKey('meeting-dont-record'),
          onPressed: () => unawaited(control.dontRecord()),
        ),
      ],
    );
  }

  Widget _started(Duration recorded, String? line) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          const _Dot(_Ink.red, 9),
          const SizedBox(width: 10),
          Text('Recording', style: _style(15, weight: AppWeight.semibold)),
          const SizedBox(width: 10),
          Text(
            controlTime(recorded),
            style: _style(14, color: _Ink.mute, mono: true),
          ),
          const Spacer(),
          if (line != null)
            Text('Line copied', style: _style(12.5, color: _Ink.mute)),
        ],
      ),
      if (line != null) ...[
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const KapyIcon(MeetingIcons.message, size: 16, color: _Ink.mute),
            const SizedBox(width: 10),
            Expanded(child: Text(line, style: _style(13, line: 19))),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Text(
              'Paste it in the call’s chat',
              style: _style(12.5, color: _Ink.mute),
            ),
            const Spacer(),
            _Button(
              'Edit the line',
              key: const ValueKey('meeting-edit-line'),
              onPressed: onEditLine,
            ),
          ],
        ),
      ],
    ],
  );

  Widget _open(ControlLive live) {
    final off = live.offTheRecord;
    final meeting = live.meeting;
    final note = live.nothingHeard
        ? nothingHeardYet
        : live.roomOnly
        ? 'Only your microphone is recorded'
        : live.callSilent
        ? 'Not hearing the call yet'
        : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (off)
              const KapyIcon(
                KapyIcons.pauseRounded,
                size: 16,
                color: _Ink.amber,
              )
            else
              const _Dot(_Ink.red, 9),
            const SizedBox(width: 10),
            Text(
              off ? 'Off the record' : 'Recording',
              style: _style(
                15,
                weight: AppWeight.semibold,
                color: off ? _Ink.amber : _Ink.text,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              controlTime(live.time),
              style: _style(14, color: _Ink.mute, mono: true),
            ),
            const Spacer(),
            if (live.lineCopied)
              Text('Line copied', style: _style(12.5, color: _Ink.mute))
            else if (off)
              Text('Nothing is recorded', style: _style(12.5, color: _Ink.mute))
            else
              _Level(
                level: level,
                scale: 1,
                bars: const [4, 9, 6, 13, 8, 11, 5, 9, 4],
              ),
          ],
        ),
        if (note != null) ...[
          const SizedBox(height: 6),
          Text(note, style: _style(12.5, color: _Ink.mute)),
        ],
        if (live.unwritten case final language?) ...[
          const SizedBox(height: 12),
          _unwritten(language),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            if (off)
              _Button(
                'Resume',
                key: const ValueKey('meeting-resume'),
                icon: KapyIcons.playRounded,
                primary: true,
                onPressed: () => unawaited(control.resume()),
              )
            else
              _Button(
                'Off the record',
                key: const ValueKey('meeting-off-the-record'),
                icon: KapyIcons.pauseRounded,
                onPressed: () => unawaited(control.offTheRecord()),
              ),
            if (meeting != null) ...[
              const SizedBox(width: 8),
              _Button(
                'Your notes',
                key: const ValueKey('meeting-your-notes'),
                icon: KapyIcons.editNoteRounded,
                onPressed: () => onOpenNotes(meeting),
              ),
            ],
            const SizedBox(width: 8),
            _Button(
              '',
              key: const ValueKey('meeting-more'),
              icon: KapyIcons.moreHorizontalRounded,
              semantics: 'More',
              onPressed: control.toggleMenu,
            ),
            const Spacer(),
            _Button(
              'Stop',
              key: const ValueKey('meeting-stop'),
              icon: KapyIcons.stopRounded,
              onPressed: () => unawaited(control.stop()),
            ),
          ],
        ),
      ],
    );
  }

  /// [face] with, under it, that a meeting can't be written down here in
  /// [language], when it can't.
  Widget _withUnwritten(String? language, Widget face) => language == null
      ? face
      : Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [face, const SizedBox(height: 14), _unwritten(language)],
        );

  Widget _unwritten(String language) => Row(
    key: const ValueKey('meeting-unwritten'),
    children: [
      const KapyIcon(KapyIcons.translateRounded, size: 16, color: _Ink.amber),
      const SizedBox(width: 10),
      Expanded(
        child: Semantics(
          liveRegion: true,
          child: Text(
            unwrittenWords(language),
            style: _style(12.5, color: _Ink.mute),
          ),
        ),
      ),
      if (onLanguageSettings case final open?) ...[
        const SizedBox(width: 12),
        _Button(
          'Change language',
          key: const ValueKey('meeting-change-language'),
          onPressed: open,
        ),
      ],
    ],
  );

  Widget _menu() => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _MenuItem(
        key: const ValueKey('meeting-split'),
        icon: KapyIcons.cutRounded,
        title: 'Split here',
        sub: 'Start a new note, keep recording',
        onTap: () => unawaited(_quietly(control.split)),
      ),
      _MenuItem(
        key: const ValueKey('meeting-copy-line'),
        icon: KapyIcons.copyRounded,
        title: 'Copy a line for the chat',
        sub: 'Tell the others you’re recording',
        onTap: () => unawaited(control.copyLine()),
      ),
      _MenuItem(
        key: const ValueKey('meeting-stop-and-delete'),
        icon: KapyIcons.deleteOutlined,
        title: 'Stop and delete',
        sub: 'Deletes what was recorded so far. Your own notes stay',
        danger: true,
        onTap: () => unawaited(control.stopAndDelete()),
      ),
    ],
  );

  Widget _failed(MeetingAudioError error, bool splitKept) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: const BoxDecoration(
                color: _Ink.button,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: KapyIcon(
                error == MeetingAudioError.microphoneRefused ||
                        error == MeetingAudioError.noMicrophone
                    ? KapyIcons.micOffRounded
                    : KapyIcons.warningRounded,
                size: 18,
                color: _Ink.danger,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _Words(
                title: 'Couldn’t start recording',
                sub: failureWords(error, splitKept: splitKept),
                wraps: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            _Button(
              'Close',
              key: const ValueKey('meeting-failed-close'),
              onPressed: control.dismiss,
            ),
            if (error == MeetingAudioError.microphoneRefused &&
                control.microphoneSettings) ...[
              const SizedBox(width: 8),
              _Button(
                'Open Settings',
                key: const ValueKey('meeting-failed-settings'),
                primary: true,
                onPressed: () {
                  control.dismiss();
                  onMicrophoneSettings();
                },
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _deleted(ControlDeleted deleted) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 36,
        height: 36,
        decoration: const BoxDecoration(
          color: _Ink.button,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: deleted.nothingHeard
            ? const KapyIcon(
                KapyIcons.micOffRounded,
                size: 18,
                color: _Ink.amber,
              )
            : const KapyIcon(
                KapyIcons.deleteOutlined,
                size: 18,
                color: _Ink.danger,
              ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: deleted.nothingHeard
            ? _Words(
                title: nothingHeardWords(
                  onlyMicrophone: deleted.onlyMicrophone,
                ).title,
                sub: nothingHeardWords(
                  onlyMicrophone: deleted.onlyMicrophone,
                ).sub,
                wraps: true,
              )
            : const _Words(
                title: 'Deleted',
                sub:
                    'Nothing from this call is kept: no sound, no words, no '
                    'notes.',
                wraps: true,
              ),
      ),
    ],
  );

  /// Runs [action], leaving a recorder that can't start to say so through
  /// its state rather than an error nobody sees.
  static Future<void> _quietly(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {}
  }
}

/// The control's black shape, [radius] round. Away from the notch a faint
/// edge parts it from what is behind; with Increase Contrast, a clear
/// outline, which around the notch leaves the screen's top edge open.
BoxDecoration _shell(
  BuildContext context, {
  required BorderRadius radius,
  required bool aroundNotch,
}) {
  final outline = MediaQuery.highContrastOf(context)
      ? const BorderSide(color: _Ink.text, width: 1.5)
      : null;
  return BoxDecoration(
    color: _Ink.pill,
    borderRadius: radius,
    border: switch ((outline, aroundNotch)) {
      (final side?, true) => Border(left: side, right: side, bottom: side),
      (final side?, false) => Border.fromBorderSide(side),
      (null, true) => null,
      (null, false) => Border.all(color: _Ink.edge, width: 0.5),
    },
  );
}

/// The control's shape, flowing from one face's to the next: its size and
/// corners move together while the faces cross-fade inside it, the one
/// coming in reaching full strength only once the shape nearly fits it, so
/// no word is cut at full strength. With Reduce Motion, the faces only
/// fade.
class _Flowing extends StatelessWidget {
  const _Flowing({
    required this.aroundNotch,
    required this.radius,
    required this.kind,
    required this.child,
  });

  final bool aroundNotch;
  final BorderRadius radius;

  /// Which face [child] is: a new kind fades in, the same kind changes in
  /// place.
  final String kind;
  final Widget child;

  static const Duration morph = MeetingControlFace.flow;
  static const Duration fade = Duration(milliseconds: 160);

  /// How long the face going takes to fade when the shape shrinks, whose
  /// edge would otherwise cut it near full strength.
  static const Duration shrinkFade = Duration(milliseconds: 80);
  static const Curve curve = Curves.easeOutCubic;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final fit = _FaceFit.of(context);
    final crossFade = _CrossFade(
      duration: still ? fade : morph,
      out: still ? 1 : fade.inMicroseconds / morph.inMicroseconds,
      shrinkOut: still ? 1 : shrinkFade.inMicroseconds / morph.inMicroseconds,
      inEnd: still ? 1 : 0.75,
      kind: kind,
      child: child,
    );
    final faces = fit == null
        ? crossFade
        : _SizeReporter(
            onSize: (size) => fit(size, flowing: still ? null : morph),
            child: crossFade,
          );
    return TweenAnimationBuilder<BorderRadius?>(
      tween: BorderRadiusTween(end: radius),
      duration: still ? Duration.zero : morph,
      curve: curve,
      builder: (context, now, child) => DecoratedBox(
        decoration: _shell(
          context,
          radius: now ?? radius,
          aroundNotch: aroundNotch,
        ),
        child: ClipRRect(borderRadius: now ?? radius, child: child),
      ),
      child: still
          ? faces
          : AnimatedSize(
              duration: morph,
              curve: curve,
              alignment: Alignment.topCenter,
              child: faces,
            ),
    );
  }
}

/// The face coming in fading over the one going, for [duration] even with
/// Reduce Motion, which turns motion into fades. The face coming in is there
/// to be pressed and read at once, and sets the size; the one going is only
/// seen.
class _CrossFade extends StatefulWidget {
  const _CrossFade({
    required this.duration,
    required this.out,
    required this.shrinkOut,
    required this.inEnd,
    required this.kind,
    required this.child,
  });

  final Duration duration;

  /// How far through [duration] the face going is gone, and the one coming
  /// in at full strength, 0 to 1.
  final double out;
  final double inEnd;

  /// How far through [duration] the face going is gone when the face coming
  /// in is smaller in either direction, so the shape's edge never cuts it
  /// near full strength.
  final double shrinkOut;

  /// Which face [child] is: a new kind fades in, the same kind changes in
  /// place.
  final String kind;
  final Widget child;

  @override
  State<_CrossFade> createState() => _CrossFadeState();
}

class _CrossFadeState extends State<_CrossFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: 1,
    animationBehavior: AnimationBehavior.preserve,
  )..addListener(_faded);
  late CurvedAnimation _out;
  late CurvedAnimation _in;
  late Animation<double> _going;
  Widget? _gone;
  String? _goneKind;

  /// Each face's size, by kind, as last laid out.
  final Map<String, Size> _sizes = {};

  /// Whether the face coming in is smaller than the one going.
  bool _shrinking = false;

  double get _outEnd => _shrinking ? widget.shrinkOut : widget.out;

  /// Made once for each [_CrossFade.out] and [_CrossFade.inEnd], and when
  /// the shape turns out to shrink, never on a build: each one listens to
  /// [_fade] until it is disposed.
  void _curves() {
    _out = CurvedAnimation(parent: _fade, curve: Interval(0, _outEnd));
    _in = CurvedAnimation(
      parent: _fade,
      curve: widget.inEnd < 1
          ? Interval(0, widget.inEnd, curve: Curves.easeIn)
          : Curves.linear,
    );
    _going = ReverseAnimation(_out);
  }

  @override
  void initState() {
    super.initState();
    _curves();
  }

  @override
  void didUpdateWidget(_CrossFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    _fade.duration = widget.duration;
    final changed = oldWidget.kind != widget.kind;
    if (oldWidget.out != widget.out ||
        oldWidget.shrinkOut != widget.shrinkOut ||
        oldWidget.inEnd != widget.inEnd ||
        (changed && _shrinking)) {
      _shrinking = _shrinking && !changed;
      _remakeCurves();
    }
    if (!changed) return;
    _gone = oldWidget.child;
    _goneKind = oldWidget.kind;
    _fade.forward(from: 0);
  }

  void _remakeCurves() {
    _out.dispose();
    _in.dispose();
    _curves();
  }

  /// Keeps [kind]'s size, and once the face coming in is laid out, fades
  /// the one going sooner if the shape is to shrink round it.
  void _measured(String kind, Size size) {
    _sizes[kind] = size;
    final going = _goneKind == null ? null : _sizes[_goneKind];
    if (!mounted || _shrinking || kind != widget.kind || going == null) return;
    if (size.width >= going.width && size.height >= going.height) return;
    setState(() {
      _shrinking = true;
      _remakeCurves();
    });
  }

  /// The face going is let go as soon as it has faded out.
  void _faded() {
    if (_gone != null && _fade.value >= _outEnd) {
      setState(() {
        _gone = null;
        _goneKind = null;
      });
    }
  }

  @override
  void dispose() {
    _out.dispose();
    _in.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gone = _gone;
    final kind = widget.kind;
    return Stack(
      alignment: Alignment.topCenter,
      children: [
        if (gone != null)
          Positioned(
            key: ValueKey(_goneKind),
            top: 0,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: FadeTransition(opacity: _going, child: gone),
              ),
            ),
          ),
        KeyedSubtree(
          key: ValueKey(widget.kind),
          child: _SizeReporter(
            onSize: (size) => _measured(kind, size),
            child: FadeTransition(
              opacity: _in,
              alwaysIncludeSemantics: true,
              child: widget.child,
            ),
          ),
        ),
      ],
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.aroundNotch,
    required this.notchHeight,
    this.menu = false,
    required this.child,
  });

  final bool aroundNotch;
  final double notchHeight;

  /// Holding a menu, whose rows' highlights sit [menuInset] in from its
  /// edges, their corners sharing its corners' centre.
  final bool menu;
  final Widget child;

  static const double radius = 24;
  static const double notchRadius = 26;
  static const double menuInset = 8;

  @override
  Widget build(BuildContext context) => Container(
    width: MeetingControlFace.width,
    padding: menu
        ? EdgeInsets.fromLTRB(
            menuInset,
            aroundNotch ? notchHeight + 4 : menuInset,
            menuInset,
            menuInset,
          )
        : EdgeInsets.fromLTRB(20, aroundNotch ? notchHeight + 4 : 18, 20, 20),
    child: Material(
      type: MaterialType.transparency,
      child: _MenuCorner(
        radius: (aroundNotch ? notchRadius : radius) - menuInset,
        child: child,
      ),
    ),
  );
}

/// The radius a menu row's highlight takes inside a [_Panel].
class _MenuCorner extends InheritedWidget {
  const _MenuCorner({required this.radius, required super.child});

  final double radius;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_MenuCorner>()?.radius ??
      _Panel.radius - _Panel.menuInset;

  @override
  bool updateShouldNotify(_MenuCorner oldWidget) => radius != oldWidget.radius;
}

/// Recording around the notch: the dot and the time to its left, the level
/// or the time off the record to its right.
class _NotchWings extends StatelessWidget {
  const _NotchWings({
    required this.live,
    required this.level,
    required this.screen,
  });

  final ControlLive live;
  final ValueListenable<double> level;
  final ControlScreen screen;

  @override
  Widget build(BuildContext context) {
    final off = live.offTheRecord;
    final wing = off ? 124.0 : 76.0;
    final height = screen.notchHeight ?? 37;
    return SizedBox(
      height: height,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: wing,
            padding: const EdgeInsets.only(left: 14),
            alignment: Alignment.centerLeft,
            child: _SmallLead(off: off, time: live.time),
          ),
          SizedBox(width: screen.notchWidth ?? 186),
          Container(
            width: wing,
            padding: const EdgeInsets.only(right: 14),
            alignment: Alignment.centerRight,
            child: _SmallTrail(off: off, time: live.time, level: level),
          ),
        ],
      ),
    );
  }
}

/// Recording as a small pill, at the top edge of a screen without a notch
/// or in the corner.
class _SmallPill extends StatelessWidget {
  const _SmallPill({required this.live, required this.level});

  final ControlLive live;
  final ValueListenable<double> level;

  @override
  Widget build(BuildContext context) {
    final off = live.offTheRecord;
    return Container(
      height: 30,
      padding: const EdgeInsets.only(left: 12, right: 14),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SmallLead(off: off, time: live.time),
          const SizedBox(width: 14),
          Container(width: 1, height: 14, color: _Ink.rule),
          const SizedBox(width: 14),
          _SmallTrail(off: off, time: live.time, level: level),
        ],
      ),
    );
  }
}

class _SmallLead extends StatelessWidget {
  const _SmallLead({required this.off, required this.time});

  final bool off;
  final Duration time;

  @override
  Widget build(BuildContext context) => off
      ? Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const KapyIcon(KapyIcons.pauseRounded, size: 14, color: _Ink.amber),
            const SizedBox(width: 6),
            Text(
              'Off the record',
              style: _style(12.5, weight: AppWeight.medium, color: _Ink.amber),
            ),
          ],
        )
      : Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _Dot(_Ink.red, 8),
            const SizedBox(width: 7),
            Text(controlTime(time), style: _style(12.5, mono: true)),
          ],
        );
}

class _SmallTrail extends StatelessWidget {
  const _SmallTrail({
    required this.off,
    required this.time,
    required this.level,
  });

  final bool off;
  final Duration time;
  final ValueListenable<double> level;

  @override
  Widget build(BuildContext context) => off
      ? Text(
          controlTime(time),
          style: _style(12.5, color: _Ink.amber, mono: true),
        )
      : _Level(level: level, scale: 1, bars: const [5, 11, 7, 13, 4]);
}

/// A small face as the live recording's is drawn: around the notch, [lead]
/// to its left and [trail] to its right, each [wing] wide; elsewhere, a
/// pill with [lead], a rule and [trail].
class _SmallParts extends StatelessWidget {
  const _SmallParts({
    required this.aroundNotch,
    required this.screen,
    required this.wing,
    required this.lead,
    this.trail,
  });

  final bool aroundNotch;
  final ControlScreen screen;
  final double wing;
  final Widget lead;
  final Widget? trail;

  @override
  Widget build(BuildContext context) {
    final trail = this.trail;
    if (aroundNotch) {
      return SizedBox(
        height: screen.notchHeight ?? 37,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: wing,
              padding: const EdgeInsets.only(left: 14),
              alignment: Alignment.centerLeft,
              child: lead,
            ),
            SizedBox(width: screen.notchWidth ?? 186),
            Container(
              width: wing,
              padding: const EdgeInsets.only(right: 14),
              alignment: Alignment.centerRight,
              child: trail,
            ),
          ],
        ),
      );
    }
    return Container(
      height: 30,
      padding: const EdgeInsets.only(left: 12, right: 14),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          lead,
          if (trail != null) ...[
            const SizedBox(width: 14),
            Container(width: 1, height: 14, color: _Ink.rule),
            const SizedBox(width: 14),
            trail,
          ],
        ],
      ),
    );
  }
}

/// A clock-face pie: how much of the time writing should take has gone, or
/// an empty ring when nobody can say.
class _Pie extends StatelessWidget {
  const _Pie({required this.done, required this.size});

  final double? done;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _PiePainter(done));
}

class _PiePainter extends CustomPainter {
  const _PiePainter(this.done);

  final double? done;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final ring = Paint()
      ..color = _Ink.mute
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawOval(rect.deflate(0.7), ring);
    final done = this.done;
    if (done == null || done <= 0) return;
    canvas.drawArc(
      rect.deflate(2.6),
      -math.pi / 2,
      2 * math.pi * done,
      true,
      Paint()..color = _Ink.text,
    );
  }

  @override
  bool shouldRepaint(_PiePainter old) => old.done != done;
}

/// Bars that move with how loud the meeting is, never flat while it records.
/// One painter, which moves at most [step] apart and only while the bars are
/// still on their way to the level: a call that lasts an hour doesn't keep
/// the window drawing every frame.
class _Level extends StatefulWidget {
  const _Level({required this.level, required this.scale, required this.bars});

  final ValueListenable<double> level;
  final double scale;
  final List<double> bars;

  static const step = Duration(milliseconds: 80);

  @override
  State<_Level> createState() => _LevelState();
}

class _LevelState extends State<_Level> {
  late final _shown = ValueNotifier<double>(widget.level.value);
  Timer? _moving;

  @override
  void initState() {
    super.initState();
    widget.level.addListener(_follow);
  }

  @override
  void didUpdateWidget(_Level old) {
    super.didUpdateWidget(old);
    if (old.level == widget.level) return;
    old.level.removeListener(_follow);
    widget.level.addListener(_follow);
    _follow();
  }

  @override
  void dispose() {
    widget.level.removeListener(_follow);
    _moving?.cancel();
    _shown.dispose();
    super.dispose();
  }

  void _follow() => _moving ??= Timer.periodic(_Level.step, (_) => _move());

  void _move() {
    final gap = widget.level.value - _shown.value;
    if (gap.abs() < 0.02) {
      _shown.value = widget.level.value;
      _moving?.cancel();
      _moving = null;
    } else {
      _shown.value += gap * 0.7;
    }
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      key: const ValueKey('meeting-level'),
      size: Size(
        (2 * widget.bars.length - 1) * 2.5 * widget.scale,
        14 * widget.scale,
      ),
      painter: _LevelPainter(
        loud: _shown,
        bars: widget.bars,
        scale: widget.scale,
      ),
    ),
  );
}

class _LevelPainter extends CustomPainter {
  _LevelPainter({required this.loud, required this.bars, required this.scale})
    : super(repaint: loud);

  final ValueListenable<double> loud;
  final List<double> bars;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()..color = _Ink.text;
    final width = 2.5 * scale;
    for (var i = 0; i < bars.length; i++) {
      final height =
          math.max(3.0, bars[i] * (0.25 + 0.75 * loud.value)) * scale;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            i * 2 * width,
            (size.height - height) / 2,
            width,
            height,
          ),
          Radius.circular(2 * scale),
        ),
        ink,
      );
    }
  }

  @override
  bool shouldRepaint(_LevelPainter old) =>
      old.loud != loud || old.bars != bars || old.scale != scale;
}

class _Dot extends StatelessWidget {
  const _Dot(this.color, this.size);

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

/// A title over the first of [subs] that fits on one line, or the last,
/// wrapped, when none does: what it says is never cut off.
class _FittedWords extends StatelessWidget {
  const _FittedWords({required this.title, required this.subs});

  final String title;
  final List<String> subs;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (subs.isEmpty) return _Words(title: title, sub: '');
      final scaler = MediaQuery.textScalerOf(context);
      bool fits(String sub) {
        final painter = TextPainter(
          text: TextSpan(text: sub, style: _Words.subStyle),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
          maxLines: 1,
        )..layout(maxWidth: box.maxWidth);
        final fits = !painter.didExceedMaxLines;
        painter.dispose();
        return fits;
      }

      for (final sub in subs) {
        if (fits(sub)) return _Words(title: title, sub: sub);
      }
      return _Words(title: title, sub: subs.last, subWraps: true);
    },
  );
}

class _Words extends StatelessWidget {
  const _Words({
    required this.title,
    required this.sub,
    this.wraps = false,
    this.subWraps = false,
  });

  final String title;
  final String sub;

  /// A longer text under the title, in larger type over several lines.
  final bool wraps;

  /// The one line under the title goes on to more lines rather than being
  /// cut.
  final bool subWraps;

  static TextStyle get subStyle => _style(12.5, color: _Ink.mute);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _style(15, weight: AppWeight.semibold),
      ),
      if (sub.isNotEmpty) ...[
        SizedBox(height: wraps ? 4 : 2),
        Text(
          sub,
          maxLines: wraps || subWraps ? 4 : 1,
          overflow: TextOverflow.ellipsis,
          style: wraps ? _style(13, color: _Ink.mute, line: 19) : subStyle,
        ),
      ],
    ],
  );
}

class _Button extends StatelessWidget {
  const _Button(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon,
    this.dot,
    this.primary = false,
    this.plain = false,
    this.semantics,
  });

  final String label;
  final VoidCallback onPressed;
  final KapyIconData? icon;
  final Color? dot;
  final bool primary;

  /// No fill, in the quieter ink: a close beside the main button.
  final bool plain;
  final String? semantics;

  @override
  Widget build(BuildContext context) {
    final ink = primary
        ? const Color(0xFF171717)
        : plain
        ? _Ink.mute
        : _Ink.buttonText;
    final icon = this.icon;
    final dot = this.dot;
    return Semantics(
      button: true,
      label: semantics ?? label,
      onTap: onPressed,
      child: ExcludeSemantics(
        child: Material(
          color: primary
              ? _Ink.text
              : plain
              ? Colors.transparent
              : _Ink.button,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Container(
              height: 32,
              padding: EdgeInsets.only(
                left: icon != null || dot != null ? 10 : 14,
                right: label.isEmpty ? 10 : 14,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (dot != null) ...[
                    _Dot(dot, 8),
                    if (label.isNotEmpty) const SizedBox(width: 7),
                  ],
                  if (icon != null) ...[
                    KapyIcon(icon, size: 16, color: ink),
                    if (label.isNotEmpty) const SizedBox(width: 7),
                  ],
                  if (label.isNotEmpty)
                    Text(
                      label,
                      style: _style(13, weight: AppWeight.medium, color: ink),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    super.key,
    required this.icon,
    required this.title,
    required this.sub,
    required this.onTap,
    this.danger = false,
  });

  final KapyIconData icon;
  final String title;
  final String sub;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final ink = danger ? _Ink.danger : _Ink.text;
    return Semantics(
      button: true,
      label: title,
      onTap: onTap,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(_MenuCorner.of(context)),
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(
              horizontal: 20 - _Panel.menuInset,
            ),
            child: Row(
              children: [
                KapyIcon(
                  icon,
                  size: 17,
                  color: danger ? _Ink.danger : _Ink.buttonText,
                ),
                const SizedBox(width: 12),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: _style(13.5, weight: AppWeight.medium, color: ink),
                    ),
                    const SizedBox(height: 1),
                    Text(sub, style: _style(12, color: _Ink.mute)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
