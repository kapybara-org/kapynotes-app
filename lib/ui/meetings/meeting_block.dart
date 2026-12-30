import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/region_time.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../data/note_attachment.dart';
import '../../meetings/meeting_language.dart';
import '../../meetings/meeting_timeline.dart';
import '../busy_pie.dart';
import '../tonal_button.dart';

/// What a meeting's note can do beyond showing itself, wired by the window.
class MeetingNoteScope extends InheritedWidget {
  const MeetingNoteScope({
    super.key,
    required this.openTranscript,
    required this.addTodos,
    required this.thisDevice,
    this.setUpSpeech,
    this.chooseLanguage,
    this.languageGap,
    this.writeAgain,
    this.hasSound,
    this.taskIn,
    this.taskExists,
    this.displayTime = _local,
    required super.child,
  });

  static DateTime _local(DateTime instant) => instant.toLocal();

  /// An instant in the time zone the person's notes are dated in, the same
  /// on every device that opens the note.
  final DateTime Function(DateTime instant) displayTime;

  /// Opens the words of [ref], in [noteId], at [atMs] after its start.
  final void Function(String noteId, NoteMeetingRef ref, {int? atMs})
  openTranscript;

  /// Adds the to-dos at [indices] to Tasks.
  final Future<void> Function(
    String noteId,
    NoteMeetingRef ref,
    List<int> indices,
  )
  addTodos;

  /// Whether the task [taskId] is a line of the note [noteId].
  final bool Function(String noteId, String taskId)? taskIn;

  /// Whether the task [taskId] is still in Tasks, in any note; null while
  /// Tasks can't say.
  final bool Function(String taskId)? taskExists;

  /// What this computer is called, to tell whether it holds the sound.
  final String Function() thisDevice;

  /// Settings, where this computer gets what it needs to write words down.
  final VoidCallback? setUpSpeech;

  /// Settings › Voice, at the language meetings are written down in.
  final VoidCallback? chooseLanguage;

  /// The language chosen, while this computer can't write meetings down in
  /// it, and the one it can write them down in instead.
  final Future<MeetingLanguageGap?> Function()? languageGap;

  /// Writes a recording that couldn't be written down up again from its
  /// sound, in [language] when given; false when the sound isn't on this
  /// computer any more.
  final Future<bool> Function(
    String noteId,
    NoteMeetingRef ref, {
    String? language,
  })?
  writeAgain;

  /// Whether a recording's sound is still on this computer.
  final Future<bool> Function(NoteMeetingRef ref)? hasSound;

  static MeetingNoteScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MeetingNoteScope>();

  @override
  bool updateShouldNotify(MeetingNoteScope oldWidget) =>
      openTranscript != oldWidget.openTranscript ||
      addTodos != oldWidget.addTodos ||
      taskIn != oldWidget.taskIn ||
      taskExists != oldWidget.taskExists ||
      setUpSpeech != oldWidget.setUpSpeech ||
      chooseLanguage != oldWidget.chooseLanguage ||
      languageGap != oldWidget.languageGap ||
      writeAgain != oldWidget.writeAgain ||
      hasSound != oldWidget.hasSound ||
      displayTime != oldWidget.displayTime;
}

/// The sizes the block is laid out at: the same in [MeetingBlock.heightOf]
/// and in the widget, so the text engine reserves what it draws.
class _Metrics {
  _Metrics() : touch = !AppPlatform.hasPointer;

  final bool touch;
  double get row => touch ? 40 : 28;
  double get heading => 26;
  double get todoHeading =>
      math.max(heading, AppControlMetrics.tonalButtonHeight);
  double get section => 14;
  double get bottom => 10;
  double get summaryGap => 4;
}

TextStyle _headingStyle(CalcPalette palette) => chromeStyle(
  size: 13,
  line: 16,
  weight: AppWeight.semibold,
  color: palette.textSecondary,
);

TextStyle _summaryStyle(CalcPalette palette) => chromeStyle(
  size: 14.5,
  line: 24,
  weight: AppWeight.regular,
  color: palette.textPrimary,
);

TextStyle _rowStyle(CalcPalette palette, {Color? color}) => chromeStyle(
  size: 14,
  line: 20,
  weight: AppWeight.regular,
  color: color ?? palette.textPrimary,
);

TextStyle _metaStyle(CalcPalette palette) => chromeStyle(
  size: 12.5,
  line: 16,
  weight: AppWeight.regular,
  color: palette.textTertiary,
  tabular: true,
);

/// What a meeting's note shows of the meeting, where it sits in the note:
/// its summary, decisions, to-dos and timeline, or how far it is in being
/// written.
class MeetingBlock extends StatelessWidget {
  const MeetingBlock({
    super.key,
    required this.ref,
    required this.noteId,
    required this.width,
    this.readOnly = false,
    this.apart = const {},
    this.gone = const {},
  });

  final NoteMeetingRef ref;
  final String noteId;
  final double width;
  final bool readOnly;

  /// The places of the to-dos that are lines of their own in the note,
  /// which the block leaves out so none shows twice.
  final Set<int> apart;

  /// The places of the to-dos added to Tasks whose task is gone since, which
  /// the block offers to add again.
  final Set<int> gone;

  /// How tall the block is at [width], before the field's text scale.
  static double heightOf(
    NoteMeetingRef ref,
    double width,
    CalcPalette palette, {
    Set<int> apart = const {},
  }) {
    final m = _Metrics();
    final parts = _Parts.of(ref, apart: apart);
    var height = 0.0;
    if (parts.status) height += m.row + m.section;
    if (parts.waits) height += m.row;
    final summary = parts.summary;
    if (summary != null) {
      final painter = TextPainter(
        text: TextSpan(text: summary, style: _summaryStyle(palette)),
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.noScaling,
      )..layout(maxWidth: width);
      height +=
          m.heading + m.summaryGap + painter.height.ceilToDouble() + m.section;
      painter.dispose();
    }
    if (parts.decisions.isNotEmpty) {
      height += m.heading + parts.decisions.length * m.row + m.section;
    }
    if (parts.todos.isNotEmpty) {
      height += m.todoHeading + parts.todos.length * m.row + m.section;
    }
    if (parts.timeline.isNotEmpty) {
      height += m.heading + parts.timeline.length * m.row + m.section;
    }
    if (parts.stoppedQuiet) height += m.row + m.section;
    return height == 0 ? m.row + m.bottom : height - m.section + m.bottom;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final m = _Metrics();
    final parts = _Parts.of(ref, apart: apart);
    final scope = MeetingNoteScope.maybeOf(context);
    final shown = scope?.displayTime ?? MeetingNoteScope._local;
    String timeOf(int ms) => meetingClockTime(ref, ms, shown);
    void open(int? ms) => scope?.openTranscript(noteId, ref, atMs: ms);

    final children = <Widget>[];
    void section(List<Widget> widgets) {
      if (children.isNotEmpty) children.add(SizedBox(height: m.section));
      children.addAll(widgets);
    }

    if (parts.status) {
      section([
        SizedBox(
          height: m.row,
          child: _Status(
            ref: ref,
            noteId: noteId,
            scope: scope,
            readOnly: readOnly,
          ),
        ),
        if (parts.waits)
          SizedBox(
            height: m.row,
            child: _Waits(
              ref: ref,
              noteId: noteId,
              language: parts.waitsFor,
              scope: scope,
              readOnly: readOnly,
            ),
          ),
      ]);
    }
    final summary = parts.summary;
    if (summary != null) {
      section([
        _Heading('Summary', height: m.heading),
        SizedBox(height: m.summaryGap),
        Text(
          summary,
          style: _summaryStyle(palette),
          textScaler: TextScaler.noScaling,
        ),
      ]);
    }
    if (parts.decisions.isNotEmpty) {
      section([
        _Heading('Decisions', height: m.heading),
        for (final decision in parts.decisions)
          _Row(
            height: m.row,
            onTap: () => open(decision.ms),
            lead: KapyIcon(
              KapyIcons.checkCircleRounded,
              size: 16,
              color: palette.textSecondary,
            ),
            text: decision.t,
            meta: timeOf(decision.ms),
          ),
      ]);
    }
    if (parts.todos.isNotEmpty) {
      final open = [
        for (final (i, todo) in parts.todos)
          if (todo.task == null || gone.contains(i)) i,
      ];
      final add = readOnly ? null : scope?.addTodos;
      section([
        SizedBox(
          height: m.todoHeading,
          child: Row(
            children: [
              Expanded(child: _Heading('To-dos', height: m.heading)),
              if (add != null && open.isNotEmpty)
                TonalButton(
                  key: const ValueKey('meeting-add-todos'),
                  icon: KapyIcons.tasksOutlined,
                  label: open.length == 1
                      ? 'Add to Tasks'
                      : 'Add ${open.length} to Tasks',
                  onPressed: () => add(noteId, ref, open),
                ),
            ],
          ),
        ),
        for (final (i, todo) in parts.todos)
          _TodoRow(
            todo: todo,
            added: todo.task != null && !gone.contains(i),
            height: m.row,
            today: shown(clock.now()),
            onAdd: add == null || (todo.task != null && !gone.contains(i))
                ? null
                : () => add(noteId, ref, [i]),
          ),
      ]);
    }
    if (parts.timeline.isNotEmpty) {
      section([
        _Heading('Timeline', height: m.heading),
        for (final row in parts.timeline)
          _TimelineRow(
            row: row,
            clock: timeOf(row.ms),
            height: m.row,
            onTap: row.notRecorded == null ? () => open(row.ms) : null,
          ),
      ]);
    }
    if (parts.stoppedQuiet) {
      section([
        SizedBox(
          height: m.row,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              meetingStoppedQuiet(timeOf(ref.durationMs)),
              key: const ValueKey('meeting-stopped-quiet'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _rowStyle(palette, color: palette.textTertiary),
            ),
          ),
        ),
      ]);
    }
    if (children.isEmpty) {
      children.add(SizedBox(height: m.row));
    }
    return MediaQuery.withNoTextScaling(
      child: Padding(
        padding: EdgeInsets.only(bottom: m.bottom),
        child: Column(
          key: ValueKey('meeting-block-${ref.hash}'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

/// What of [ref] the block shows.
class _Parts {
  _Parts({
    required this.status,
    required this.summary,
    required this.decisions,
    required this.todos,
    required this.timeline,
    required this.stoppedQuiet,
    required this.waits,
    required this.waitsFor,
  });

  factory _Parts.of(NoteMeetingRef ref, {Set<int> apart = const {}}) {
    final outline = ref.outline;
    final summary = outline?.summary.trim() ?? '';
    // A timeline of only what wasn't recorded would read as if nothing
    // else was kept: it waits for a line someone said.
    final timeline = meetingTimeline(ref);
    final said = timeline.any((row) => row.notRecorded == null);
    return _Parts(
      status: ref.stage != MeetingNoteStage.done || ref.outlineMissed,
      summary: summary.isEmpty ? null : summary,
      decisions: outline?.decisions ?? const [],
      todos: [
        for (final (i, todo)
            in (outline?.todos ?? const <MeetingTodo>[]).indexed)
          if (!apart.contains(i)) (i, todo),
      ],
      timeline: said ? timeline : const [],
      stoppedQuiet: ref.stoppedQuiet,
      waits: ref.stage == MeetingNoteStage.needsSpeech,
      waitsFor: ref.stage == MeetingNoteStage.needsSpeech ? ref.language : null,
    );
  }

  /// The words wait for this recording's computer, which says until when
  /// it keeps the sound.
  final bool waits;

  /// The language this recording's computer can't write it down in, while
  /// its sound waits for another.
  final String? waitsFor;
  final bool status;
  final String? summary;
  final List<MeetingMoment> decisions;

  /// Each to-do the block shows, with its place among the meeting's.
  final List<(int, MeetingTodo)> todos;
  final List<MeetingRow> timeline;
  final bool stoppedQuiet;
}

/// Where a meeting's note says its recording stopped by itself, at [clock].
String meetingStoppedQuiet(String clock) =>
    'Recording stopped at $clock, after 10 minutes with nobody heard';

class _Heading extends StatelessWidget {
  const _Heading(this.text, {required this.height});

  final String text;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Align(
      alignment: Alignment.centerLeft,
      child: Text(
        text,
        maxLines: 1,
        style: _headingStyle(context.palette),
        semanticsLabel: text,
      ),
    ),
  );
}

/// Where the note is in being written, said in one line.
class _Status extends StatelessWidget {
  const _Status({
    required this.ref,
    required this.noteId,
    required this.scope,
    required this.readOnly,
  });

  final NoteMeetingRef ref;
  final String noteId;
  final MeetingNoteScope? scope;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final here = ref.device.isEmpty || scope?.thisDevice() == ref.device;
    final where = here ? '' : ' on ${ref.device}';
    final (words, busy) = switch (ref.stage) {
      MeetingNoteStage.words => ('Writing down what was said$where…', true),
      MeetingNoteStage.outline => ('Writing the summary…', true),
      MeetingNoteStage.needsSpeech when ref.language != null => (
        meetingUnwrittenIn(ref.language!, here ? 'this computer' : ref.device),
        false,
      ),
      MeetingNoteStage.needsSpeech => (
        here
            ? 'What was said gets written down once this computer is set up for it'
            : 'What was said gets written down once ${ref.device} is set up for it',
        false,
      ),
      MeetingNoteStage.nothingSaid => ('Nothing anyone said was heard', false),
      MeetingNoteStage.unwritten => (
        'What was said couldn’t be written down',
        false,
      ),
      MeetingNoteStage.soundGone => (meetingSoundGone(ref), false),
      MeetingNoteStage.done when ref.outlineMissed => (
        'The summary couldn’t be written',
        false,
      ),
      MeetingNoteStage.done => ('', false),
    };
    final setUp = scope?.setUpSpeech;
    return Row(
      key: const ValueKey('meeting-status'),
      spacing: 10,
      children: [
        if (busy)
          const SizedBox.square(dimension: 14, child: BusyPie(least: 1 / 12))
        else
          KapyIcon(KapyIcons.micRounded, size: 16, color: palette.textTertiary),
        Expanded(
          child: Text(
            words,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _rowStyle(palette, color: palette.textSecondary),
          ),
        ),
        if (ref.stage == MeetingNoteStage.needsSpeech &&
            ref.language == null &&
            here &&
            setUp != null &&
            !readOnly)
          TextButton(
            key: const ValueKey('meeting-set-up-speech'),
            onPressed: setUp,
            style: _compact,
            child: const Text('Set up'),
          ),
        if (ref.stage == MeetingNoteStage.unwritten && here && !readOnly)
          if ((scope?.writeAgain, scope?.hasSound) case (
            final again?,
            final sound?,
          ))
            _TryAgain(
              ref: ref,
              hasSound: sound,
              onPressed: () => again(noteId, ref),
            ),
        if (ref.stage == MeetingNoteStage.done &&
            ref.outlineMissed &&
            !readOnly)
          if (scope?.writeAgain case final again?)
            _TryAgain(
              ref: ref,
              hasSound: _wordsAreEnough,
              onPressed: () => again(noteId, ref),
            ),
      ],
    );
  }
}

/// Where a meeting's note says why its words wait: [computer] can't write
/// down [language]. "this computer" starts the sentence capitalised; a
/// device's own name stays as it is.
String meetingUnwrittenIn(String language, String computer) =>
    '${computer == 'this computer' ? 'This computer' : computer} '
    'can’t write down ${languageName(language)}';

/// Until when a recording's computer keeps the sound its words wait for,
/// as [MeetingNoteStage.soundGone] says once it hasn't: "on this computer
/// until Mon 26 Jan", or always where its setting keeps it.
String meetingSoundKept(
  NoteMeetingRef ref,
  String computer,
  DateTime Function(DateTime instant) displayTime,
) {
  final until = _soundDay(ref, displayTime);
  final on = computer == 'this computer' ? '' : ' on $computer';
  if (until == null) return 'The sound is kept on $computer';
  return 'The sound is kept$on until $until';
}

/// The day [ref]'s sound is kept until, "Sun 7 Feb", or null for always.
String? _soundDay(
  NoteMeetingRef ref,
  DateTime Function(DateTime instant) displayTime,
) {
  final until = ref.soundUntil;
  if (until == null) return null;
  final day = displayTime(
    DateTime.fromMillisecondsSinceEpoch(until, isUtc: true),
  );
  final today = displayTime(clock.now().toUtc());
  final words =
      '${_weekdays[day.weekday - 1]}\u00A0${day.day}\u00A0'
      '${_months[day.month - 1]}';
  return day.year == today.year ? words : '$words\u00A0${day.year}';
}

/// Where a meeting's note says its sound went before it could be written
/// down, after the days its computer's setting keeps a sound.
String meetingSoundGone(NoteMeetingRef ref) {
  final until = ref.soundUntil;
  final days = until == null
      ? null
      : Duration(milliseconds: until - ref.startedAt).inDays;
  return days == null || days <= 0
      ? 'The sound was deleted before it could be written down'
      : 'The sound was deleted after $days '
            '${days == 1 ? 'day' : 'days'}, before it could be written down';
}

/// While a recording's words wait: until when its sound is kept and, for a
/// language this computer can't write down, the two ways on: choosing
/// another in Settings, or writing this one down in the language this
/// computer has.
class _Waits extends StatelessWidget {
  const _Waits({
    required this.ref,
    required this.noteId,
    required this.language,
    required this.scope,
    required this.readOnly,
  });

  final NoteMeetingRef ref;
  final String noteId;
  final String? language;
  final MeetingNoteScope? scope;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final here = ref.device.isEmpty || scope?.thisDevice() == ref.device;
    final choose = scope?.chooseLanguage;
    final again = scope?.writeAgain;
    final gap = scope?.languageGap;
    final shown = scope?.displayTime ?? MeetingNoteScope._local;
    final kept = Text(
      meetingSoundKept(ref, here ? 'this computer' : ref.device, shown),
      key: const ValueKey('meeting-sound-kept'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: _metaStyle(palette),
    );
    final day = _soundDay(ref, shown);
    if (language == null ||
        !here ||
        readOnly ||
        choose == null ||
        again == null ||
        gap == null) {
      return Align(alignment: AlignmentDirectional.centerStart, child: kept);
    }
    return Row(
      key: const ValueKey('meeting-language-ways'),
      spacing: 4,
      children: [
        Flexible(
          child: TextButton(
            key: const ValueKey('meeting-choose-language'),
            onPressed: choose,
            style: _compact,
            child: const Text(
              'Change language',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        Flexible(
          child: FutureBuilder<MeetingLanguageGap?>(
            future: gap(),
            builder: (context, snapshot) {
              final instead = snapshot.data?.instead;
              if (instead == null) return const SizedBox.shrink();
              return TextButton(
                key: const ValueKey('meeting-write-instead'),
                onPressed: () =>
                    unawaited(again(noteId, ref, language: instead)),
                style: _compact,
                child: Text(
                  'Write it down in ${languageName(instead)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              );
            },
          ),
        ),
        if (day != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 4),
            child: Text(
              'Sound kept until $day',
              key: const ValueKey('meeting-sound-kept'),
              maxLines: 1,
              style: _metaStyle(palette),
            ),
          ),
      ],
    );
  }
}

/// What Try again needs for a summary alone: the words, already in the note.
Future<bool> _wordsAreEnough(NoteMeetingRef ref) async => true;

/// Try again, for a recording that couldn't be written down, shown once
/// its sound is known to be on this computer still.
class _TryAgain extends StatefulWidget {
  const _TryAgain({
    required this.ref,
    required this.hasSound,
    required this.onPressed,
  });

  final NoteMeetingRef ref;
  final Future<bool> Function(NoteMeetingRef ref) hasSound;
  final Future<bool> Function() onPressed;

  @override
  State<_TryAgain> createState() => _TryAgainState();
}

class _TryAgainState extends State<_TryAgain> {
  late Future<bool> _sound = widget.hasSound(widget.ref);

  @override
  void didUpdateWidget(_TryAgain oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ref.hash != widget.ref.hash ||
        oldWidget.hasSound != widget.hasSound) {
      _sound = widget.hasSound(widget.ref);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _sound,
    builder: (context, sound) => sound.data ?? false
        ? TextButton(
            key: const ValueKey('meeting-try-again'),
            onPressed: () => unawaited(widget.onPressed()),
            style: _compact,
            child: const Text('Try again'),
          )
        : const SizedBox.shrink(),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.height,
    required this.lead,
    required this.text,
    this.meta,
    this.onTap,
  });

  final double height;
  final Widget lead;
  final String text;
  final String? meta;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final row = SizedBox(
      height: height,
      child: Row(
        spacing: 10,
        children: [
          SizedBox(width: 16, child: Center(child: lead)),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _rowStyle(palette),
            ),
          ),
          if (meta case final meta?)
            Text(meta, maxLines: 1, style: _metaStyle(palette)),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.small),
      child: row,
    );
  }
}

class _TodoRow extends StatefulWidget {
  const _TodoRow({
    required this.todo,
    required this.added,
    required this.height,
    required this.today,
    required this.onAdd,
  });

  final MeetingTodo todo;
  final bool added;
  final double height;
  final DateTime today;
  final VoidCallback? onAdd;

  @override
  State<_TodoRow> createState() => _TodoRowState();
}

class _TodoRowState extends State<_TodoRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final todo = widget.todo;
    final added = widget.added;
    final onAdd = widget.onAdd;
    final meta = [
      ?todo.who,
      if (todo.due case final due?) meetingDue(due, widget.today),
    ].join(' · ');
    final showAdd = _hovered && onAdd != null;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: SizedBox(
        height: widget.height,
        child: Row(
          spacing: 10,
          children: [
            SizedBox(
              width: 16,
              child: Center(
                child: added
                    ? Tooltip(
                        message: 'In Tasks',
                        child: KapyIcon(
                          KapyIcons.tasksOutlined,
                          size: 16,
                          color: palette.textTertiary,
                        ),
                      )
                    : KapyIcon(
                        KapyIcons.circleOutlined,
                        size: 16,
                        color: palette.textTertiary,
                      ),
              ),
            ),
            Expanded(
              child: Text(
                todo.t,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _rowStyle(palette),
              ),
            ),
            if (showAdd)
              TextButton(
                key: ValueKey('meeting-add-todo-${todo.t}'),
                onPressed: onAdd,
                style: _compact,
                child: const Text('Add to Tasks'),
              )
            else if (meta.isNotEmpty)
              Text(meta, maxLines: 1, style: _metaStyle(palette)),
          ],
        ),
      ),
    );
  }
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({
    required this.row,
    required this.clock,
    required this.height,
    required this.onTap,
  });

  final MeetingRow row;
  final String clock;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final gap = row.notRecorded;
    final line = SizedBox(
      height: height,
      child: Row(
        children: [
          SizedBox(
            width: 72,
            child: Text(clock, maxLines: 1, style: _metaStyle(palette)),
          ),
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: gap == null ? palette.textTertiary : null,
              border: gap == null
                  ? null
                  : Border.all(color: palette.textTertiary),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              gap == null ? row.t : '${row.t} · ${meetingSpan(gap)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _rowStyle(
                palette,
                color: gap == null ? null : palette.textTertiary,
              ),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return line;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.small),
      child: line,
    );
  }
}

final ButtonStyle _compact = TextButton.styleFrom(
  minimumSize: const Size(0, 24),
  padding: const EdgeInsets.symmetric(horizontal: 8),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// The time of day [ms] into [ref], as the app writes every time: in the
/// notes' time zone, on the region's clock (KAP-293).
String meetingClockTime(
  NoteMeetingRef ref,
  int ms,
  DateTime Function(DateTime instant) displayTime,
) => clockTime(
  displayTime(
    DateTime.fromMillisecondsSinceEpoch(ref.startedAt + ms, isUtc: true),
  ),
);

/// A to-do's due day, `YYYY-MM-DD`, as a person reads it beside [today]:
/// "Today", "Tomorrow", "Mon 11 Jan".
String meetingDue(String due, DateTime today) {
  final day = DateTime.tryParse(due);
  if (day == null) return due;
  final days = DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Tomorrow';
  final words =
      '${_weekdays[day.weekday - 1]} ${day.day} ${_months[day.month - 1]}';
  return day.year == today.year ? words : '$words ${day.year}';
}

/// "Recording · 42 min" beside a meeting note's meeting line: opens the
/// words of the meeting, with its sound where this computer has it.
class MeetingRecordedChip extends StatelessWidget {
  const MeetingRecordedChip({
    super.key,
    required this.ref,
    required this.noteId,
    required this.phone,
  });

  final NoteMeetingRef ref;
  final String noteId;
  final bool phone;

  static String words(NoteMeetingRef ref) =>
      'Recording · ${math.max(1, (meetingSoundMs(ref) / 60000).round())} min';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scope = MeetingNoteScope.maybeOf(context);
    final label = words(ref);
    return Semantics(
      button: true,
      label: '$label. Show what was said',
      excludeSemantics: true,
      child: Material(
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(AppRadii.small),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('note-meeting-recorded'),
          onTap: scope == null ? null : () => scope.openTranscript(noteId, ref),
          child: Container(
            height: phone ? 30 : 24,
            padding: EdgeInsets.symmetric(horizontal: phone ? 10 : 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: phone ? 7 : 6,
              children: [
                KapyIcon(
                  KapyIcons.micRounded,
                  size: 13,
                  color: palette.textSecondary,
                ),
                Text(
                  label,
                  maxLines: 1,
                  style: chromeStyle(
                    size: phone ? 13 : 12,
                    line: 16,
                    weight: AppWeight.regular,
                    color: palette.textSecondary,
                    tabular: true,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
