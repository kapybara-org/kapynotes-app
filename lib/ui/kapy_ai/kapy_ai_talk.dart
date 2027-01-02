import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../ai/talk/kapy_talk.dart';
import '../../ai/talk/talk_protocol.dart';
import '../../ai/talk/talk_ring.dart';
import '../../audio/in_app_sound.dart';
import '../../core/platform.dart';
import '../../data/note.dart' show Note;
import '../../notify/day_call.dart' show dayCallWords;
import '../../notify/day_check_in.dart' show checkInTitle;
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../sync/device_name.dart';
import '../billing/talk_time_format.dart';
import '../context_menu.dart';
import '../touch_sheet.dart';
import 'kapy_ai_change.dart';
import 'kapy_ai_parts.dart';
import 'kapy_call_face.dart';

/// Whether the app records, which a call can't start during. Says so.
bool recordingHoldsTalk(BuildContext context) {
  if (!inAppSound.recording.value) return false;
  Toast.show(context, 'Stop the recording first');
  return true;
}

/// Talk, in the slot Ask takes once something is typed (V1): one tap starts
/// a talk with Kapy, about the note when the box is about one.
class KapyTalkButton extends StatelessWidget {
  const KapyTalkButton({
    super.key,
    required this.onPressed,
    this.extent = 28,
    this.iconSize = 16,
    this.round = false,
  });

  final VoidCallback? onPressed;
  final double extent;
  final double iconSize;

  /// A circle, as the phone's box has its buttons; a rounded square beside
  /// the panel's field.
  final bool round;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final on = onPressed != null;
    return Tooltip(
      message: 'Talk with Kapy',
      child: Material(
        color: on ? palette.totalPillBackground : palette.controlBackground,
        shape: round
            ? const CircleBorder()
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('kapy-talk'),
          onTap: onPressed,
          child: SizedBox.square(
            dimension: extent,
            child: Center(
              child: KapyIcon(
                KapyIcons.callOutlined,
                size: iconSize,
                color: on ? palette.totalPillText : palette.textTertiary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The one way on from what stands in the way of a talk. [again] and
/// [newTalk] both start a talk about the same note, worded for what stopped.
enum KapyTalkWayOn { again, newTalk, settings, pro, signIn, addTime }

/// What a talk that couldn't start or stopped early says (V6, V7): a title,
/// a line on what still works, and at most one way on. Null for a talk the
/// person ended, or one another talk on this device took over. What Pro
/// brings is [usage]'s, else [proSeconds], and goes unsaid while it is 0.
/// Pro's used-up talk time offers more where [canAddTime]. Without [typed],
/// nothing says the person can still type to Kapy.
({String title, String line, KapyTalkWayOn? way})? kapyTalkProblem(
  TalkStop stop,
  TalkUsage? usage, {
  int proSeconds = 0,
  bool canAddTime = false,
  bool typed = true,
}) {
  final typing = typed ? 'You can still type to Kapy.' : '';
  final pro = usage?.proSeconds ?? proSeconds;
  final proBrings = pro > 0
      ? 'Pro comes with ${talkTimeLength(Duration(seconds: pro))} of talk time.'
      : null;
  switch (stop) {
    case TalkStop.ended || TalkStop.replaced:
      return null;
    case TalkStop.microphoneDenied:
      final device = AppPlatform.isMobile ? thisDeviceWord : 'computer';
      return (
        title: 'Kapy can’t hear you',
        line:
            'The microphone is off for Kapy Notes in your $device’s '
            'settings. Turn it on there, then try again. $typing',
        way: KapyTalkWayOn.settings,
      );
    case TalkStop.noMicrophone:
      return (
        title: 'Kapy can’t hear you',
        line:
            'No microphone could be opened. Check that one is plugged in '
            'and not in use, then try again. $typing',
        way: KapyTalkWayOn.again,
      );
    case TalkStop.offline:
      return (
        title: 'Talking needs the internet',
        line: typing,
        way: KapyTalkWayOn.again,
      );
    case TalkStop.signedOut:
      return (
        title: 'Sign in to talk with Kapy',
        line: 'Talking with Kapy comes with your Kapy Notes account. $typing',
        way: KapyTalkWayOn.signIn,
      );
    case TalkStop.proNeeded:
      return (
        title: 'Talking with Kapy comes with Pro',
        line: [
          'Ask out loud, hear the answer and talk things through, with '
              'Kapy adding tasks as you go.',
          ?proBrings,
        ].join(' '),
        way: KapyTalkWayOn.pro,
      );
    case TalkStop.usedUp:
      if (usage?.period == TalkPeriod.trial) {
        return (
          title: 'Your trial’s talk time is used up',
          line: [?proBrings, typing].join(' '),
          way: KapyTalkWayOn.pro,
        );
      }
      const still = 'You can still type to Kapy, and your notes are all here.';
      return (
        title: 'Your talk time is used up',
        line: canAddTime ? 'Add talk time to keep talking. $still' : still,
        way: canAddTime ? KapyTalkWayOn.addTime : null,
      );
    case TalkStop.tooLong:
      return (
        title: 'That talk ran as long as a talk can',
        line: 'What was said is kept in Chats. Start a new talk to carry on.',
        way: KapyTalkWayOn.newTalk,
      );
    case TalkStop.quiet:
      return (
        title: 'The talk ended after a ten-minute pause',
        line: 'What was said is kept in Chats. Start a new talk to carry on.',
        way: KapyTalkWayOn.newTalk,
      );
    case TalkStop.elsewhere:
      return (
        title: 'You’re talking with Kapy somewhere else',
        line: 'End that talk first, then try again here. $typing',
        way: KapyTalkWayOn.again,
      );
    case TalkStop.notOffered:
      return (title: 'Talking isn’t ready yet', line: typing, way: null);
    case TalkStop.notNow:
      return (
        title: 'Kapy can’t talk right now',
        line: 'Try again in a little while. $typing',
        way: KapyTalkWayOn.again,
      );
    case TalkStop.lost:
      return (
        title: 'The talk was cut off',
        line:
            'Check the internet, then try again. What was said so far is '
            'kept in Chats.',
        way: KapyTalkWayOn.again,
      );
  }
}

/// What a call from the day's question that couldn't start or stopped
/// early says: as [kapyTalkProblem], in the call's words. What the person
/// [said] is already in their day's entry, and Write instead is always
/// there.
({String title, String line, KapyTalkWayOn? way})? dayCallProblem(
  TalkStop stop,
  TalkUsage? usage, {
  bool canAddTime = false,
  bool said = false,
}) {
  final kept = said ? 'What you said is in My day.' : '';
  final pro = usage?.proSeconds ?? 0;
  switch (stop) {
    case TalkStop.ended || TalkStop.replaced:
      return null;
    case TalkStop.offline || TalkStop.notNow:
      return (
        title: 'Kapy can’t be reached right now',
        line: '',
        way: KapyTalkWayOn.again,
      );
    case TalkStop.lost:
      return (
        title: 'The call was cut off',
        line: kept,
        way: KapyTalkWayOn.again,
      );
    case TalkStop.usedUp when usage?.period == TalkPeriod.trial:
      return (
        title: 'Your trial’s talk time is used up',
        line: pro > 0
            ? 'Pro comes with ${talkTimeLength(Duration(seconds: pro))} of '
                  'talk time.'
            : '',
        way: KapyTalkWayOn.pro,
      );
    case TalkStop.usedUp:
      return (
        title: 'Your talk time is used up',
        line: canAddTime ? 'Add talk time to keep talking.' : '',
        way: canAddTime ? KapyTalkWayOn.addTime : null,
      );
    case TalkStop.tooLong || TalkStop.quiet:
      return (
        title: stop == TalkStop.quiet
            ? 'The call ended after a ten-minute pause'
            : 'That call ran as long as a call can',
        line: kept,
        way: KapyTalkWayOn.newTalk,
      );
    case TalkStop.microphoneDenied ||
        TalkStop.noMicrophone ||
        TalkStop.signedOut ||
        TalkStop.proNeeded ||
        TalkStop.elsewhere ||
        TalkStop.notOffered:
      final said = kapyTalkProblem(
        stop,
        usage,
        canAddTime: canAddTime,
        typed: false,
      );
      if (said == null) return null;
      return (title: said.title, line: said.line.trim(), way: said.way);
  }
}

/// The words on a [KapyTalkWayOn]'s button in a call from the day's
/// question.
String dayCallWayLabel(KapyTalkWayOn way) => switch (way) {
  KapyTalkWayOn.newTalk => 'Call again',
  KapyTalkWayOn.pro => 'Get Pro',
  _ => kapyTalkWayLabel(way),
};

/// The words on a [KapyTalkWayOn]'s button.
String kapyTalkWayLabel(KapyTalkWayOn way) => switch (way) {
  KapyTalkWayOn.again => 'Try again',
  KapyTalkWayOn.newTalk => 'Start a new talk',
  KapyTalkWayOn.settings => 'Open settings',
  KapyTalkWayOn.pro => 'See Pro',
  KapyTalkWayOn.signIn => 'Sign in',
  KapyTalkWayOn.addTime => 'Add talk time',
};

/// A talk (V2, V3, V6): what it reads, the words both ways as they are
/// said, what Kapy changed as a card with Undo, where the talk is, and
/// Type, the mic and End. The same on a phone's sheet and in the panel.
class KapyTalkView extends StatefulWidget {
  const KapyTalkView({
    super.key,
    required this.kapyAi,
    required this.talk,
    required this.about,
    required this.noteOf,
    required this.onOpenNote,
    required this.onType,
    required this.onEnd,
    required this.onWayOn,
    this.header = true,
    this.canAddTime = false,
  });

  final KapyAi kapyAi;
  final KapyTalk talk;

  /// The title of the note the talk is about; null for all the notes.
  final String? about;

  final ({String title, bool archived})? Function(String noteId) noteOf;
  final ValueChanged<String> onOpenNote;

  /// Turns the talk into the chat: the words kept, the mic off.
  final VoidCallback onType;

  /// Ends the talk.
  final VoidCallback onEnd;

  /// The way on from what stopped the talk.
  final ValueChanged<KapyTalkWayOn> onWayOn;

  /// Leads with the talk's own title. The panel beside a page has its
  /// header above instead.
  final bool header;

  /// Talk time is sold to this account, so used up offers more.
  final bool canAddTime;

  @override
  State<KapyTalkView> createState() => _KapyTalkViewState();
}

class _KapyTalkViewState extends State<KapyTalkView> {
  final _scroll = ScrollController();
  int _seen = 0;

  /// While the speed choice is open, the words under the wave make way.
  bool _choosingSpeed = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// The answer kept for a line, for its card.
  KapyMessage? _answer(String id) {
    for (final chat in widget.kapyAi.chats) {
      if (chat.talk == null) continue;
      for (final message in chat.messages) {
        if (message.id == id) return message;
      }
    }
    return null;
  }

  /// Follows the words down while they grow.
  void _follow(int said) {
    if (said == _seen) return;
    _seen = said;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      unawaited(
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  Widget _mark(BuildContext context, KapyIconData icon, {Color? color}) =>
      KapyIcon(icon, size: 22, color: color ?? context.palette.textPrimary);

  /// The short choice of speeds, above the Speed button.
  Future<void> _chooseSpeed(KapyTalk talk) async {
    final button = _speedKey.currentContext?.findRenderObject() as RenderBox?;
    if (button == null || !button.hasSize) return;
    final at = button.localToGlobal(Offset.zero) & button.size;
    setState(() => _choosingSpeed = true);
    final picked = await showKapyPopover<double>(
      context: context,
      barrierLabel: 'Close',
      pageBuilder: (context, _, _) =>
          _SpeedChoice(above: at, speed: talk.speed),
    );
    if (!mounted) return;
    setState(() => _choosingSpeed = false);
    if (picked != null) talk.setSpeed(picked);
  }

  final _speedKey = GlobalKey();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.talk, widget.kapyAi]),
    builder: (context, _) {
      final palette = context.palette;
      final talk = widget.talk;
      final lines = talk.lines;
      final stop = talk.stopped;
      final pickedUp =
          talk.began != null && (stop == null || stop == TalkStop.ended);
      final ringing =
          talk.phase == TalkPhase.opening &&
          !talk.reconnecting &&
          lines.isEmpty &&
          talk.hearing.isEmpty;
      final day = talk.opening == TalkOpening.day;
      final problem = stop == null
          ? null
          : day
          ? dayCallProblem(
              stop,
              talk.usage,
              canAddTime: widget.canAddTime,
              said: dayCallWords(lines).isNotEmpty,
            )
          : kapyTalkProblem(stop, talk.usage, canAddTime: widget.canAddTime);
      // With no connection, writing still works and calling again mostly
      // doesn't: Write instead is the main way on, Try again the quiet one.
      final writeFirst =
          day &&
          problem?.way == KapyTalkWayOn.again &&
          (stop == TalkStop.offline || stop == TalkStop.notNow);
      _follow(
        lines.fold<int>(0, (sum, line) => sum + line.text.length + 1) +
            talk.hearing.length,
      );
      final first = lines.where((line) => !line.kapy).firstOrNull?.text;
      final transcript = ListView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        children: [
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: line.kapy
                  ? _KapyLine(
                      line: line,
                      answer: line.answerId == null
                          ? null
                          : _answer(line.answerId!),
                      kapyAi: widget.kapyAi,
                      noteOf: widget.noteOf,
                      onOpenNote: widget.onOpenNote,
                    )
                  : _Said(text: line.text),
            ),
          if (talk.hearing.isNotEmpty) _Said(text: talk.hearing, hearing: true),
        ],
      );
      final header = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.header)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 2),
              child: Text(
                day ? checkInTitle : widget.about ?? first ?? 'Talk with Kapy',
                key: const ValueKey('kapy-talk-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextRole.title.inColor(
                  palette.textHeading,
                  touch: false,
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, widget.header ? 0 : 10, 20, 4),
            child: Row(
              children: [
                KapyIcon(
                  KapyIcons.callOutlined,
                  size: 12,
                  color: palette.textTertiary,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    day
                        ? 'Talking · ${Note.dayEntryTitle}'
                        : widget.about == null
                        ? 'Talking · All notes'
                        : 'Talking · This note',
                    key: const ValueKey('kapy-talk-reads'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextRole.meta.inColor(
                      palette.textTertiary,
                      touch: false,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
      Widget status(Widget child) => AnimatedOpacity(
        opacity: _choosingSpeed ? 0 : 1,
        duration: const Duration(milliseconds: 150),
        child: child,
      );
      return Column(
        key: const ValueKey('kapy-talk-view'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: TweenAnimationBuilder<double>(
              key: ringing || pickedUp ? ObjectKey(talk) : null,
              tween: Tween(end: pickedUp ? 1 : 0),
              duration: !pickedUp || MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 440),
              curve: Curves.easeInOutCubic,
              child: ringing
                  ? null
                  : LayoutBuilder(
                      builder: (context, box) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: transcript),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: box.maxHeight,
                            ),
                            child: SingleChildScrollView(
                              child: problem == null
                                  ? status(_Where(talk: talk))
                                  : _Problem(problem: problem),
                            ),
                          ),
                        ],
                      ),
                    ),
              builder: (context, progress, conversation) {
                final fade = (1 - progress * 2).clamp(0.0, 1.0);
                return CustomMultiChildLayout(
                  delegate: _CallLayout(
                    progress,
                    title: widget.header,
                    still: MediaQuery.disableAnimationsOf(context),
                  ),
                  children: [
                    LayoutId(id: #header, child: header),
                    if (conversation != null)
                      LayoutId(id: #conversation, child: conversation),
                    if ((ringing || pickedUp) && progress < 1)
                      LayoutId(
                        id: #caption,
                        child: ExcludeSemantics(
                          excluding: pickedUp,
                          child: Opacity(
                            opacity: fade,
                            child: status(
                              Text(
                                'Ringing Kapy…',
                                key: ringing
                                    ? const ValueKey('kapy-talk-where')
                                    : null,
                                textAlign: TextAlign.center,
                                style: TextRole.title.inColor(
                                  palette.textPrimary,
                                  touch: false,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (ringing || pickedUp)
                      LayoutId(
                        key: const ValueKey('kapy-talk-portrait'),
                        id: #portrait,
                        child: IgnorePointer(
                          child: _Portrait(
                            face: _face(talk),
                            ring: fade,
                            ringing: talk.ringing,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          if (problem?.way case final way?)
            _WayOn(
              way: way,
              onWayOn: widget.onWayOn,
              day: day,
              onWrite: writeFirst ? widget.onType : null,
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            // Four buttons are wider than the panel of a small unfolded phone,
            // where they draw a little smaller to stay one row.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  if (writeFirst)
                    _CallButton(
                      key: const ValueKey('kapy-talk-way-again'),
                      caption: dayCallWayLabel(KapyTalkWayOn.again),
                      onPressed: () => widget.onWayOn(KapyTalkWayOn.again),
                      child: _mark(context, KapyIcons.refreshRounded),
                    )
                  else
                    _CallButton(
                      key: const ValueKey('kapy-talk-type'),
                      caption: switch ((day, problem == null)) {
                        (true, true) => 'Write',
                        (true, false) => 'Write instead',
                        (false, true) => 'Type',
                        (false, false) => 'Type instead',
                      },
                      onPressed: widget.onType,
                      child: _mark(
                        context,
                        day
                            ? KapyIcons.pencilEditRounded
                            : KapyIcons.keyboardOutlined,
                      ),
                    ),
                  if (stop == null) ...[
                    _CallButton(
                      key: const ValueKey('kapy-talk-mute'),
                      caption: 'Mute',
                      toggled: talk.silent,
                      pressed: talk.silent,
                      onPressed: talk.heldOff
                          ? null
                          : () => talk.mute(!talk.muted),
                      child: _mark(
                        context,
                        talk.silent
                            ? KapyIcons.micOffRounded
                            : KapyIcons.micRounded,
                        color: talk.silent ? palette.cardBackground : null,
                      ),
                    ),
                    _CallButton(
                      key: const ValueKey('kapy-talk-speed'),
                      circleKey: _speedKey,
                      caption: 'Speed',
                      value: kapyTalkSpeedLabel(talk.speed),
                      onPressed: () => _chooseSpeed(talk),
                      child: Text(
                        kapyTalkSpeedLabel(talk.speed),
                        style: TextRole.title.inColor(
                          palette.textPrimary,
                          touch: false,
                        ),
                      ),
                    ),
                    _CallButton(
                      key: const ValueKey('kapy-talk-end'),
                      caption: 'End',
                      fill: Theme.of(context).colorScheme.error,
                      tooltip: AppPlatform.hasPointer ? 'End' : null,
                      onPressed: widget.onEnd,
                      child: const KapyIcon(
                        KapyIcons.callEndOutlined,
                        size: 26,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// What the person said, on the right; while they say it, in a dashed
/// bubble.
class _Said extends StatelessWidget {
  const _Said({required this.text, this.hearing = false});

  final String text;
  final bool hearing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final words = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Text(
        text,
        style: TextRole.body.inColor(
          hearing ? palette.textSecondary : palette.textPrimary,
          line: 21,
          touch: true,
        ),
      ),
    );
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: hearing
            ? CustomPaint(
                key: const ValueKey('kapy-talk-hearing'),
                painter: _Dashes(color: palette.textTertiary),
                child: words,
              )
            : DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.controlBackground,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: words,
              ),
      ),
    );
  }
}

/// The dashed edge of what is still being heard.
class _Dashes extends CustomPainter {
  const _Dashes({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.5),
          const Radius.circular(18),
        ),
      );
    for (final metric in path.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += 7) {
        canvas.drawPath(metric.extractPath(at, at + 4), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => old.color != color;
}

/// What Kapy said, ending in a dash where the person cut in, and what it
/// changed as the card a typed answer has, Undo and all.
class _KapyLine extends StatelessWidget {
  const _KapyLine({
    required this.line,
    required this.answer,
    required this.kapyAi,
    required this.noteOf,
    required this.onOpenNote,
  });

  final TalkLine line;
  final KapyMessage? answer;
  final KapyAi kapyAi;
  final ({String title, bool archived})? Function(String noteId) noteOf;
  final ValueChanged<String> onOpenNote;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final answer = this.answer;
    final text = answer?.text ?? line.text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (line.failed && text.isEmpty)
          Text(
            'Kapy couldn’t answer that. Say it again.',
            style: TextRole.body.inColor(
              palette.textTertiary,
              line: 22,
              touch: true,
            ),
          )
        else
          Text(
            line.cut && answer == null ? trailedOff(text) : text,
            style: TextRole.row.inColor(
              palette.textPrimary,
              weight: AppWeight.regular,
              line: 24,
              touch: true,
            ),
          ),
        if (answer != null && answer.act != null) ...[
          const SizedBox(height: 10),
          KapyAiChange(
            kapyAi: kapyAi,
            message: answer,
            noteOf: noteOf,
            onOpenNote: onOpenNote,
          ),
        ],
      ],
    );
  }
}

const _rippleScale = 1.625;
const _stillScale = 7 / 6;

class _CallLayout extends MultiChildLayoutDelegate {
  _CallLayout(this.progress, {required this.title, required this.still});

  final double progress;
  final bool title;
  final bool still;

  @override
  void performLayout(Size size) {
    final small = title ? 36.0 : 24.0;
    final across = const Interval(
      0,
      0.9,
      curve: Curves.easeOut,
    ).transform(progress);
    final inset = (small + 10) * across;
    final header = layoutChild(
      #header,
      BoxConstraints.tightFor(width: math.max(0, size.width - inset)),
    );
    positionChild(#header, Offset(inset, 0));
    final room = Size(size.width, math.max(0, size.height - header.height));
    if (hasChild(#conversation)) {
      layoutChild(#conversation, BoxConstraints.tight(room));
      positionChild(#conversation, Offset(0, header.height));
    }
    if (!hasChild(#portrait)) return;
    final dock = Offset(20 + small / 2, header.height / 2 + (title ? 2 : 3));
    var center = dock;
    var diameter = small;
    if (hasChild(#caption)) {
      final caption = layoutChild(#caption, BoxConstraints.loose(room));
      final scale = still ? _stillScale : _rippleScale;
      final padding = still ? 12.0 : 8.0;
      final face = math.min(
        math.min(144.0, room.shortestSide * 0.41),
        (room.height - caption.height - padding) / scale,
      );
      final fits = face >= 48;
      final side = face * scale;
      final gap = fits ? side + padding : 0.0;
      final top = header.height + (room.height - gap - caption.height) / 2;
      positionChild(
        #caption,
        Offset((room.width - caption.width) / 2, top + gap),
      );
      if (fits) {
        center = Offset(
          room.width / 2 * (1 - across) + dock.dx * across,
          (top + side / 2) * (1 - progress) + dock.dy * progress,
        );
        diameter = face * (1 - across) + small * across;
      } else {
        diameter = small * progress;
      }
    }
    final box = Size.square(diameter);
    layoutChild(#portrait, BoxConstraints.tight(box));
    positionChild(#portrait, center - box.center(Offset.zero));
  }

  @override
  bool shouldRelayout(_CallLayout old) =>
      progress != old.progress || title != old.title || still != old.still;
}

CallFace _face(KapyTalk talk) => switch (talk.phase) {
  TalkPhase.opening => CallFace.ringing,
  TalkPhase.ended => CallFace.bye,
  _ when talk.reconnecting => CallFace.paused,
  TalkPhase.thinking => CallFace.thinking,
  TalkPhase.paused => CallFace.paused,
  _ when talk.showsMuted || talk.cannotHear => CallFace.muted,
  TalkPhase.listening => CallFace.listening,
  TalkPhase.speaking => CallFace.speaking,
};

class _Portrait extends StatefulWidget {
  const _Portrait({
    required this.face,
    required this.ring,
    required this.ringing,
  });

  final CallFace face;
  final double ring;
  final bool ringing;

  @override
  State<_Portrait> createState() => _PortraitState();
}

class _PortraitState extends State<_Portrait> {
  Timer? _hello;

  @override
  void didUpdateWidget(_Portrait oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.face == widget.face) return;
    _hello?.cancel();
    _hello = null;
    if (oldWidget.face == CallFace.ringing &&
        widget.face == CallFace.listening) {
      _hello = Timer(const Duration(milliseconds: 1050), () {
        setState(() => _hello = null);
      });
    }
  }

  @override
  void dispose() {
    _hello?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget ripple(double age) {
      final t = (age / 1450).clamp(0.0, 1.0);
      final spread = Curves.easeOut.transform(t);
      final opacity =
          (dark ? 0.22 : 0.3) *
          math.min(1, t * 6) *
          (1 - Curves.easeInOut.transform(t * t));
      return Transform.scale(
        scale: still ? _stillScale : 1 + (_rippleScale - 1) * spread,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(
              0xFFFF940E,
            ).withValues(alpha: widget.ring * (still ? 0.2 : opacity)),
          ),
        ),
      );
    }

    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        if (widget.ring > 0)
          RepeatingAnimationBuilder<double>(
            paused: still || !widget.ringing,
            duration: talkRingCycle,
            animatable: Tween(
              begin: 0,
              end: talkRingCycle.inMilliseconds.toDouble(),
            ),
            builder: (context, ms, _) => Stack(
              fit: StackFit.expand,
              children: [
                ripple(ms),
                if (!still && ms >= talkRingSecond.inMilliseconds)
                  ripple(ms - talkRingSecond.inMilliseconds),
              ],
            ),
          ),
        RepaintBoundary(
          child: ClipOval(
            child: CustomPaint(
              key: const ValueKey('kapy-talk-photo'),
              painter: KapyCallFace(
                _hello == null ? widget.face : CallFace.hello,
                dark: dark,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Where the talk is, in one shape and a few words: the wave while Kapy
/// listens or speaks, dots while it thinks, and a pause that carries on
/// when tapped.
class _Where extends StatelessWidget {
  const _Where({required this.talk});

  final KapyTalk talk;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (Widget shape, String words) = switch (talk.phase) {
      _ when talk.reconnecting => (const _Dots(), 'Reconnecting'),
      TalkPhase.opening => (const _Dots(), 'Ringing Kapy…'),
      TalkPhase.thinking => (const _Dots(), 'Thinking'),
      _ when talk.showsMuted => (
        KapyIcon(
          KapyIcons.micOffRounded,
          size: 28,
          color: palette.textTertiary,
        ),
        'Muted',
      ),
      TalkPhase.listening || TalkPhase.speaking when talk.cannotHear => (
        KapyIcon(
          KapyIcons.micOffRounded,
          size: 28,
          color: palette.textTertiary,
        ),
        'Kapy can’t hear your microphone',
      ),
      TalkPhase.listening => (_Wave(color: palette.textPrimary), 'Listening'),
      TalkPhase.speaking => (
        _Wave(color: palette.accent),
        'Speak any time to cut in',
      ),
      TalkPhase.paused => (
        KapyIcon(KapyIcons.pauseRounded, size: 28, color: palette.textPrimary),
        talk.pausedForCall
            ? 'Paused for your call'
            : 'Paused. Speak to carry on',
      ),
      TalkPhase.ended => (const SizedBox.shrink(), ''),
    };
    final where = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(height: 36, child: Center(child: shape)),
        const SizedBox(height: 6),
        Text(
          words,
          key: const ValueKey('kapy-talk-where'),
          style: TextRole.body.inColor(palette.textSecondary, touch: false),
        ),
      ],
    );
    if (talk.phase != TalkPhase.paused) return where;
    return Center(
      child: InkWell(
        key: const ValueKey('kapy-talk-resume'),
        borderRadius: BorderRadius.circular(AppRadii.card),
        onTap: () => unawaited(talk.resume()),
        child: Padding(padding: const EdgeInsets.all(8), child: where),
      ),
    );
  }
}

/// Seven bars that rise and fall as a voice does, still where the system
/// asks for less motion.
class _Wave extends StatefulWidget {
  const _Wave({required this.color});

  final Color color;

  @override
  State<_Wave> createState() => _WaveState();
}

class _WaveState extends State<_Wave> with SingleTickerProviderStateMixin {
  late final AnimationController _beat = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _beat.stop();
    } else if (!_beat.isAnimating) {
      unawaited(_beat.repeat());
    }
  }

  @override
  void dispose() {
    _beat.dispose();
    super.dispose();
  }

  static const _rest = [0.25, 0.5, 0.8, 1.0, 0.8, 0.5, 0.25];

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _beat,
    builder: (context, _) => Row(
      key: const ValueKey('kapy-talk-wave'),
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < _rest.length; i++)
          Container(
            width: 4,
            height:
                6 +
                24 *
                    _rest[i] *
                    (0.6 +
                        0.4 *
                            math
                                .sin(_beat.value * 2 * math.pi + i * 0.9)
                                .abs()),
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: widget.color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    ),
  );
}

/// Three dots that hold the space while Kapy thinks.
class _Dots extends StatelessWidget {
  const _Dots();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final alpha in const [0.9, 0.55, 0.3])
          Container(
            width: 7,
            height: 7,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: palette.textPrimary.withValues(alpha: alpha),
              shape: BoxShape.circle,
            ),
          ),
      ],
    );
  }
}

/// What stopped the talk. It scrolls at the largest text, above its way on.
class _Problem extends StatelessWidget {
  const _Problem({required this.problem});

  final ({String title, String line, KapyTalkWayOn? way}) problem;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      key: const ValueKey('kapy-talk-problem'),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            problem.title,
            style: kapyText(
              16,
              22,
              palette.textHeading,
              weight: FontWeight.w600,
            ),
          ),
          if (problem.line.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              problem.line,
              style: TextRole.row.inColor(
                palette.textSecondary,
                weight: AppWeight.regular,
                line: 20,
                touch: false,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The one way on from what stopped the talk, always in view.
class _WayOn extends StatelessWidget {
  const _WayOn({
    required this.way,
    required this.onWayOn,
    this.day = false,
    this.onWrite,
  });

  final KapyTalkWayOn way;
  final ValueChanged<KapyTalkWayOn> onWayOn;

  /// Worded for a call from the day's question.
  final bool day;

  /// In its place, Write instead, for a call that couldn't reach Kapy.
  final VoidCallback? onWrite;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      child: SizedBox(
        height: 24 + MediaQuery.textScalerOf(context).scale(20),
        child: TextButton(
          key: ValueKey(
            onWrite == null
                ? 'kapy-talk-way-${way.name}'
                : 'kapy-talk-write-instead',
          ),
          onPressed: onWrite ?? () => onWayOn(way),
          style: TextButton.styleFrom(
            backgroundColor: palette.totalPillBackground,
            foregroundColor: palette.totalPillText,
            shape: const StadiumBorder(),
            textStyle: TextRole.title.inColor(
              palette.totalPillText,
              touch: false,
            ),
          ),
          child: Text(
            onWrite != null
                ? 'Write instead'
                : day
                ? dayCallWayLabel(way)
                : kapyTalkWayLabel(way),
          ),
        ),
      ),
    );
  }
}

/// How fast Kapy speaks, as the Speed button and its choice show it.
String kapyTalkSpeedLabel(double speed) {
  final text = speed == speed.roundToDouble()
      ? speed.toStringAsFixed(0)
      : speed.toString();
  return '$text×';
}

/// One of the round buttons along the bottom of a talk, as on a phone call:
/// a mark in a circle and its name under it.
class _CallButton extends StatelessWidget {
  const _CallButton({
    super.key,
    required this.caption,
    required this.onPressed,
    required this.child,
    this.circleKey,
    this.fill,
    this.pressed = false,
    this.toggled,
    this.value,
    this.tooltip,
  });

  final String caption;
  final VoidCallback? onPressed;
  final Widget child;
  final Key? circleKey;

  /// The circle's own colour, as End's red.
  final Color? fill;

  /// Filled with the ink, as a button that is on looks.
  final bool pressed;

  /// For a screen reader: on or off, as Mute.
  final bool? toggled;

  /// For a screen reader: what the button is set to, as Speed's 1×.
  final String? value;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color =
        fill ?? (pressed ? palette.textPrimary : palette.controlBackground);
    final ink = fill != null
        ? Colors.white
        : pressed
        ? palette.cardBackground
        : palette.textPrimary;
    Widget circle = Material(
      key: circleKey,
      color: color,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        overlayColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.pressed)
              ? ink.withValues(alpha: KapyTheme.fillPressed)
              : states.contains(WidgetState.hovered)
              ? ink.withValues(alpha: KapyTheme.fillHover)
              : null,
        ),
        child: SizedBox.square(dimension: 56, child: Center(child: child)),
      ),
    );
    if (tooltip != null) circle = Tooltip(message: tooltip, child: circle);
    return Semantics(
      button: true,
      label: caption,
      value: value,
      toggled: toggled,
      excludeSemantics: true,
      onTap: onPressed,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 60),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            circle,
            const SizedBox(height: 6),
            Text(
              caption,
              maxLines: 1,
              // No larger than the app's bars let words grow, so the row of
              // four stays one row at the largest text.
              textScaler: MediaQuery.textScalerOf(
                context,
              ).clamp(maxScaleFactor: 1.3),
              style: TextRole.secondary.inColor(
                palette.textSecondary,
                weight: AppWeight.medium,
                touch: false,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The speeds Kapy can speak at, in a short list just above the Speed
/// button, the one it speaks at ticked.
class _SpeedChoice extends StatelessWidget {
  const _SpeedChoice({required this.above, required this.speed});

  final Rect above;
  final double speed;

  static const double _width = 140;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // Raised off the sheet it opens over, which has the card's colour.
    final dark = Theme.of(context).brightness == Brightness.dark;
    final screen = MediaQuery.sizeOf(context);
    final left = (above.center.dx - _width / 2)
        .clamp(8.0, math.max(8.0, screen.width - _width - 8))
        .toDouble();
    return Stack(
      children: [
        Positioned(
          left: left,
          bottom: screen.height - above.top + 8,
          width: _width,
          child: Material(
            key: const ValueKey('kapy-talk-speeds'),
            color: dark
                ? Color.alphaBlend(
                    Colors.white.withValues(alpha: 0.07),
                    palette.cardBackground,
                  )
                : palette.cardBackground,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: dark
                    ? Colors.white.withValues(alpha: 0.12)
                    : palette.separator,
                strokeAlign: BorderSide.strokeAlignInside,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 6),
                for (final each in talkSpeeds)
                  Semantics(
                    selected: each == speed,
                    button: true,
                    child: InkWell(
                      key: ValueKey('kapy-talk-speed-$each'),
                      onTap: () => Navigator.of(context).pop(each),
                      child: SizedBox(
                        height: 42,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  kapyTalkSpeedLabel(each),
                                  style: kapyText(
                                    15,
                                    20,
                                    palette.textPrimary,
                                    weight: each == speed
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                ),
                              ),
                              if (each == speed)
                                KapyIcon(
                                  KapyIcons.checkRounded,
                                  size: 18,
                                  color: palette.textPrimary,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 6),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// What talking does, what leaves the device and what is kept, shown before
/// the first talk (V1). True for Start talking. With [day], before the
/// first call from the day's question, in its terms: it reads no notes and
/// keeps what was said in My day, not in Chats.
Future<bool> showKapyTalkIntro(BuildContext context, {bool day = false}) async {
  final start = await showSheetOrDialog<bool>(
    context,
    builder: (asSheet) => _TalkIntro(sheet: asSheet, day: day),
  );
  return start ?? false;
}

class _TalkIntro extends StatelessWidget {
  const _TalkIntro({required this.sheet, this.day = false});

  final bool sheet;
  final bool day;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final device = AppPlatform.isMobile ? thisDeviceWord : 'computer';
    final points = day
        ? [
            (
              KapyIcons.micRounded,
              'Listens only during the call',
              'The mic stays on until you end the call. You can mute it any '
                  'time.',
            ),
            (
              KapyIcons.shieldOutlined,
              'What leaves this $device',
              'Your voice leaves this $device so Kapy can understand you and '
                  'answer out loud. It’s sent only for that, and Kapy doesn’t '
                  'keep it. Kapy reads none of your notes.',
            ),
            (
              KapyIcons.noteOutlined,
              'The words stay with you',
              'What you say goes into My day, in your own words. The sound '
                  'isn’t saved.',
            ),
          ]
        : [
            (
              KapyIcons.micRounded,
              'Listens only while this is open',
              'The mic stays on from Start talking until you end, so you can cut '
                  'in. You can mute it any time.',
            ),
            (
              KapyIcons.shieldOutlined,
              'What leaves this $device',
              'Your voice and the notes Kapy needs leave this $device so Kapy can '
                  'understand you and answer out loud. They’re sent only for that, '
                  'and Kapy doesn’t keep your voice. Hidden notes are used only '
                  'while Hidden Notes is open.',
            ),
            (
              KapyIcons.chatOutlined,
              'The words stay with you',
              'Each talk is saved as words in Chats. The sound isn’t saved.',
            ),
          ];
    final body = Column(
      key: const ValueKey('kapy-talk-intro'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          day ? 'Call Kapy' : 'Talk with Kapy',
          style: handTitle(size: 26, line: 32, color: palette.textPrimary),
        ),
        const SizedBox(height: 12),
        Text(
          day
              ? 'Tell Kapy about your day out loud. Kapy listens, and asks a '
                    'question or two.'
              : 'Ask out loud and hear the answer. Talk it through, cut in any '
                    'time, and ask Kapy to add tasks or change notes.',
          style: TextRole.body.inColor(
            palette.textSecondary,
            line: 22,
            touch: true,
          ),
        ),
        for (final (icon, title, line) in points) ...[
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.controlBackground,
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(
                  dimension: 36,
                  child: Center(
                    child: KapyIcon(icon, size: 17, color: palette.textPrimary),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextRole.title.inColor(
                        palette.textPrimary,
                        touch: false,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      line,
                      style: TextRole.row.inColor(
                        palette.textSecondary,
                        weight: AppWeight.regular,
                        line: 20,
                        touch: false,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 28),
        _SheetButtons(
          primary: day ? 'Call Kapy' : 'Start talking',
          primaryKey: const ValueKey('kapy-talk-intro-start'),
          icon: KapyIcons.callOutlined,
        ),
      ],
    );
    return _TalkFrame(sheet: sheet, child: body);
  }
}

/// Talk on Free (V7): talking is a Pro feature, with one way to see Pro.
/// True for See Pro.
Future<bool> showKapyTalkPro(BuildContext context, {int proSeconds = 0}) async {
  final problem = kapyTalkProblem(
    TalkStop.proNeeded,
    null,
    proSeconds: proSeconds,
  )!;
  final see = await showSheetOrDialog<bool>(
    context,
    builder: (asSheet) => _TalkFrame(
      sheet: asSheet,
      child: Column(
        key: const ValueKey('kapy-talk-pro'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SheetTitle(problem.title),
          const SizedBox(height: 10),
          _SheetLine(problem.line),
          const SizedBox(height: 28),
          _SheetButtons(
            primary: kapyTalkWayLabel(KapyTalkWayOn.pro),
            primaryKey: const ValueKey('kapy-talk-pro-see'),
          ),
        ],
      ),
    ),
  );
  return see ?? false;
}

/// A talk's sheet on a phone, or its dialog on a computer.
class _TalkFrame extends StatelessWidget {
  const _TalkFrame({required this.sheet, required this.child});

  final bool sheet;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!sheet) {
      return Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 28, 28, 16),
            child: child,
          ),
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.palette.cardBackground,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadii.surface),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
          child: child,
        ),
      ),
    );
  }
}

class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: kapyText(
      20,
      26,
      context.palette.textHeading,
      weight: FontWeight.w600,
    ),
  );
}

class _SheetLine extends StatelessWidget {
  const _SheetLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextRole.body.inColor(
      context.palette.textSecondary,
      line: 22,
      touch: true,
    ),
  );
}

/// The sheet's one way on, filled, and Not now under it.
class _SheetButtons extends StatelessWidget {
  const _SheetButtons({
    required this.primary,
    required this.primaryKey,
    this.icon,
  });

  final String primary;
  final Key primaryKey;
  final KapyIconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final style = TextButton.styleFrom(
      backgroundColor: palette.totalPillBackground,
      foregroundColor: palette.totalPillText,
      shape: const StadiumBorder(),
      textStyle: kapyText(
        16,
        20,
        palette.totalPillText,
        weight: FontWeight.w600,
      ),
    );
    void start() => Navigator.of(context).pop(true);
    final icon = this.icon;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 52,
          child: icon == null
              ? TextButton(
                  key: primaryKey,
                  onPressed: start,
                  style: style,
                  child: Text(primary),
                )
              : TextButton.icon(
                  key: primaryKey,
                  onPressed: start,
                  icon: KapyIcon(icon, size: 17, color: palette.totalPillText),
                  label: Text(primary),
                  style: style,
                ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 44,
          child: TextButton(
            key: const ValueKey('kapy-talk-not-now'),
            onPressed: () => Navigator.of(context).pop(false),
            style: TextButton.styleFrom(
              foregroundColor: palette.textPrimary,
              textStyle: TextRole.body.inColor(
                palette.textPrimary,
                touch: true,
              ),
            ),
            child: const Text('Not now'),
          ),
        ),
      ],
    );
  }
}
