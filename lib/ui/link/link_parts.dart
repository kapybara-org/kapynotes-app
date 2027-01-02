import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../../core/haptics.dart';
import '../../core/screen_capture.dart';
import '../../core/theme.dart';
import '../../sync/link_api.dart' show shownDeviceText;
import '../../sync/link_flow.dart';
import '../app_logo.dart';
import '../checklist_pie.dart';

/// The other device as the words name it: "Sam’s iPhone", or "your other
/// device" before it is known. The name is whatever that device says, so it
/// shows only cleaned and inside an isolate.
String linkPeerName(LinkPeer? peer) => _named(peer) ?? 'your other device';

/// Capitalised for the start of a title.
String linkPeerTitle(LinkPeer? peer) => _named(peer) ?? 'Your other device';

String? _named(LinkPeer? peer) => switch (shownDeviceText(peer?.name ?? '')) {
  '' => null,
  final name => name,
};

/// The prompt's question. It names the device by the code the person just
/// used, never by what that device says about itself.
String linkPromptTitle(LinkVia? via) => switch (via) {
  LinkVia.scanned => 'Link the device you just scanned?',
  LinkVia.typed => 'Link the device whose code you typed?',
  LinkVia.theyTyped => 'Link the device that just typed this code?',
  LinkVia.theyScanned || null => 'Link the device that just scanned this code?',
};

/// The quiet line under the prompt's question: what the device says it is.
String? linkPromptSays(LinkPeer? peer) {
  final name = _named(peer);
  if (name == null) return null;
  final platform = shownDeviceText(peer!.platform);
  return platform.isEmpty ? 'Says it’s $name' : 'Says it’s $name · $platform';
}

/// A phone, as the server read it from the other device.
bool linkPeerIsPhone(LinkPeer? peer) => switch (peer?.platform) {
  'iPhone' || 'iPad' || 'Android phone' => true,
  _ => false,
};

/// The words a progress step shows while it runs.
String linkStepWords(LinkStep step) => switch (step) {
  LinkStep.signingIn => 'Signing in',
  LinkStep.unlocking => 'Unlocking your notes',
  LinkStep.notes => 'Bringing your notes',
  LinkStep.settings => 'Copying your settings',
};

/// One failure as a screen says it: a title, at most one line, and one
/// action (spec §6).
typedef LinkFailureWords = ({String title, String? line, String action});

/// What the new device says when its link stopped.
LinkFailureWords joiningFailureWords(LinkFailure failure, LinkPeer? peer) =>
    switch (failure) {
      LinkFailure.ranOut => (
        title: 'This code ran out',
        line: null,
        action: 'Show a new code',
      ),
      LinkFailure.noAnswer => (
        title: '${linkPeerTitle(peer)} didn’t answer',
        line: 'Nothing was shared',
        action: 'Try again',
      ),
      LinkFailure.declined => (
        title: '${linkPeerTitle(peer)} said no',
        line: 'Nothing was shared',
        action: 'Try again',
      ),
      LinkFailure.notCollected => (
        title: 'This link ran out',
        line: null,
        action: 'Start again',
      ),
      LinkFailure.offline => (
        title: 'You’re offline',
        line: 'Connect to link this device',
        action: 'Try again',
      ),
      LinkFailure.didntMatch => (
        title: 'This code didn’t match',
        line: 'Nothing was linked',
        action: 'Start again',
      ),
      LinkFailure.twoDevices => (
        title: 'Two devices tried this code',
        line: 'Nothing was linked',
        action: 'Show a new code',
      ),
      LinkFailure.lockChanged => (
        title: 'Your notes’ lock changed on another device',
        line: 'Nothing was linked',
        action: 'Start again',
      ),
      LinkFailure.wrongCode ||
      LinkFailure.tooManyTries ||
      LinkFailure.tooManyToday ||
      LinkFailure.notReady ||
      LinkFailure.other => (
        title: 'Something went wrong',
        line: 'Nothing was shared',
        action: 'Try again',
      ),
    };

/// What the signed-in device says when a link it was part of stopped, on a
/// page or in its code card. [scanned] is a link this device read a code
/// for, rather than one it showed. Declined, no answer and two devices are a
/// toast and a fresh start instead ([approvingFailureToast]); a wrong or
/// spent typed code is a line under the field ([typedCodeError]).
LinkFailureWords approvingFailureWords(
  LinkFailure failure,
  LinkPeer? peer, {
  required bool scanned,
}) => switch (failure) {
  LinkFailure.ranOut when scanned => (
    title: 'That code ran out',
    line: 'Show a new one on your new device',
    action: 'Scan again',
  ),
  LinkFailure.ranOut => (
    title: 'This code ran out',
    line: null,
    action: 'Show a new code',
  ),
  LinkFailure.notCollected => (
    title: '${linkPeerTitle(peer)} didn’t finish in time. Nothing was shared',
    line: null,
    action: scanned ? 'Scan again' : 'Show a new code',
  ),
  LinkFailure.offline => (
    title: 'You’re offline',
    line: 'Connect to link this device',
    action: 'Try again',
  ),
  LinkFailure.didntMatch => (
    title: 'This code didn’t match',
    line: 'Nothing was linked',
    action: 'Start again',
  ),
  LinkFailure.tooManyToday => (
    title: 'You’ve linked a lot of devices today',
    line: 'Try again tomorrow',
    action: 'OK',
  ),
  LinkFailure.notReady => (
    title: 'Unlock your notes on this device first',
    line: null,
    action: 'Unlock',
  ),
  _ => (
    title: 'Something went wrong',
    line: 'Nothing was shared',
    action: 'Try again',
  ),
};

/// The toast a signed-in device shows for a link that ended on its own, or
/// null for one its screen explains.
String? approvingFailureToast(LinkFailure failure) => switch (failure) {
  LinkFailure.declined => 'Not linked',
  LinkFailure.twoDevices => 'Two devices tried this code. Nothing was linked',
  _ => null,
};

/// The line under a typed code that didn't work, or null.
String? typedCodeError(LinkView view) => switch (view.failure) {
  LinkFailure.wrongCode => 'That code didn’t work',
  LinkFailure.tooManyTries =>
    'Too many tries. Try again in ${_minutes(view.retryAfter)}',
  LinkFailure.ranOut => 'That code ran out',
  _ => null,
};

String? scanFailureLine(LinkFailure? failure, {required bool signedIn}) =>
    switch (failure) {
      LinkFailure.ranOut || LinkFailure.wrongCode =>
        signedIn
            ? 'The code may have expired or both devices may be signed in.'
            : 'The code may have expired or both devices may be signed out.',
      LinkFailure.didntMatch ||
      LinkFailure.other => 'That code didn’t work, try a new one.',
      _ => null,
    };

String _minutes(Duration? wait) {
  final minutes = math.max(1, ((wait?.inSeconds ?? 600) / 60).ceil());
  return minutes == 1 ? '1 minute' : '$minutes minutes';
}

/// Whether a failure is one [approvingFailureToast] says and the screen
/// starts over from, rather than one it explains.
bool approvingStartsOver(LinkFailure failure) =>
    failure == LinkFailure.declined ||
    failure == LinkFailure.twoDevices ||
    failure == LinkFailure.noAnswer;

// --------------------------------------------------------------------- type

/// The one line of instruction a link screen has: 17/24 medium.
TextStyle linkLineStyle(CalcPalette p) => chromeStyle(
  size: 17,
  line: 24,
  weight: AppWeight.medium,
  color: p.textPrimary,
);

/// A link screen's title: 24/30 semibold.
TextStyle linkTitleStyle(CalcPalette p) => chromeStyle(
  size: 24,
  line: 30,
  weight: AppWeight.semibold,
  color: p.textPrimary,
  letterSpacing: -0.3,
);

/// A failure's title: 22/28 semibold.
TextStyle linkFailureTitleStyle(CalcPalette p) => chromeStyle(
  size: 22,
  line: 28,
  weight: AppWeight.semibold,
  color: p.textPrimary,
  letterSpacing: -0.2,
);

/// The grey line under a title.
TextStyle linkNoteStyle(CalcPalette p, {required bool phone}) => chromeStyle(
  size: phone ? 15 : 14,
  line: phone ? 21 : 20,
  weight: AppWeight.regular,
  color: p.textSecondary,
);

/// A typed code: Geist Mono, spaced, as it is read aloud.
TextStyle linkTypedStyle(CalcPalette p, {double size = 22}) => chromeStyle(
  size: size,
  line: size + 8,
  weight: AppWeight.medium,
  color: p.textPrimary,
  family: AppFonts.mono,
  fallback: AppFonts.monoFallback,
  letterSpacing: 2,
);

// ------------------------------------------------------------------ buttons

/// A screen's one main action: full width on a phone.
class LinkPrimaryButton extends StatelessWidget {
  const LinkPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.phone,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SizedBox(
      height: phone ? 50 : 36,
      width: phone ? double.infinity : null,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: p.accentFill,
          foregroundColor: p.onAccent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(phone ? 14 : AppRadii.control),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 22),
          textStyle: chromeStyle(
            size: phone ? 16 : 14,
            line: 20,
            weight: AppWeight.medium,
            color: p.onAccent,
          ),
        ),
        child: Text(label),
      ),
    );
  }
}

/// The quiet way to something else.
class LinkQuietButton extends StatelessWidget {
  const LinkQuietButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.phone,
    this.onCamera = false,
    this.fitLabel = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool phone;

  /// Drawn over the camera.
  final bool onCamera;
  final bool fitLabel;

  /// The words over the camera, as its round back button draws them.
  static const cameraWords = Color(0xFFEDEDED);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = onCamera ? cameraWords : p.textSecondary;
    return SizedBox(
      height: phone ? 44 : 28,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: color,
          backgroundColor: onCamera ? const Color(0x99000000) : null,
          shape: onCamera ? const StadiumBorder() : null,
          minimumSize: Size.zero,
          padding: EdgeInsets.symmetric(horizontal: onCamera ? 16 : 8),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: chromeStyle(
            size: phone ? 16 : 13,
            line: 20,
            weight: AppWeight.regular,
            color: color,
          ),
        ),
        child: fitLabel
            ? FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1))
            : Text(label),
      ),
    );
  }
}

/// ‹ Back, at a link screen's top left.
class LinkBackButton extends StatelessWidget {
  const LinkBackButton({
    super.key,
    required this.onPressed,
    required this.phone,
  });

  final VoidCallback onPressed;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TextButton.icon(
      key: const ValueKey('link-back'),
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: p.textSecondary,
        minimumSize: Size(0, phone ? 44 : 28),
        padding: EdgeInsets.symmetric(horizontal: phone ? 8 : 4),
        textStyle: chromeStyle(
          size: phone ? 16 : 13,
          line: 20,
          weight: AppWeight.regular,
          color: p.textSecondary,
        ),
      ),
      icon: KapyIcon(
        KapyIcons.chevronLeftRounded,
        size: phone ? 18 : 16,
        color: p.textSecondary,
      ),
      label: const Text('Back'),
    );
  }
}

// ------------------------------------------------------------------- motion

/// Fades [child] in as it rises [rise] points into place after [delay]: the
/// entrances of spec §11. Under Reduce Motion, a 150 ms fade.
class LinkEnter extends StatefulWidget {
  const LinkEnter({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 280),
    this.delay = Duration.zero,
    this.rise = 8,
    this.dx = 0,
    this.scale = 1,
  });

  final Widget child;
  final Duration duration;
  final Duration delay;
  final double rise;
  final double dx;
  final double scale;

  @override
  State<LinkEnter> createState() => _LinkEnterState();
}

class _LinkEnterState extends State<LinkEnter>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  late Animation<double> _t;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller.isAnimating || _controller.isCompleted) return;
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce) {
      _controller.duration = const Duration(milliseconds: 150);
      _t = _controller;
    } else {
      final total = widget.delay + widget.duration;
      _controller.duration = total;
      _t = CurvedAnimation(
        parent: _controller,
        curve: Interval(
          widget.delay.inMicroseconds / total.inMicroseconds,
          1,
          curve: Curves.easeOutCubic,
        ),
      );
    }
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _t.value;
        if (reduce) return Opacity(opacity: t, child: child);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(widget.dx * (1 - t), widget.rise * (1 - t)),
            child: Transform.scale(
              scale: widget.scale + (1 - widget.scale) * t,
              child: child,
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// A crossfade between what [child] shows, keyed by its key: 200 ms
/// easeInOutCubic unless [duration] says otherwise, and 150 ms linear under
/// Reduce Motion.
class LinkCrossfade extends StatelessWidget {
  const LinkCrossfade({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 200),
    this.curve = Curves.easeInOutCubic,
  });

  final Widget child;
  final Duration duration;
  final Curve curve;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: reduce ? const Duration(milliseconds: 150) : duration,
      switchInCurve: reduce ? Curves.linear : curve,
      switchOutCurve: reduce ? Curves.linear : curve,
      layoutBuilder: (current, previous) =>
          Stack(alignment: Alignment.center, children: [...previous, ?current]),
      child: child,
    );
  }
}

/// A link screen changing to the next: the old one fades and settles to
/// 0.96 (200 ms) while the new one fades in from 16 points to the right
/// (280 ms, 80 ms later), as onboarding's steps change. Reduce Motion makes
/// it a 150 ms crossfade.
class LinkPageSwitcher extends StatelessWidget {
  const LinkPageSwitcher({super.key, required this.child});

  /// Keyed by the page it is.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: Duration(milliseconds: reduce ? 150 : 360),
      reverseDuration: Duration(milliseconds: reduce ? 150 : 200),
      switchInCurve: reduce
          ? Curves.linear
          : const Interval(80 / 360, 1, curve: Curves.easeOutCubic),
      switchOutCurve: reduce ? Curves.linear : Curves.easeOutCubic,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.center,
        fit: StackFit.expand,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, animation) {
        if (reduce) return FadeTransition(opacity: animation, child: child);
        final entering = child.key == this.child.key;
        return AnimatedBuilder(
          animation: animation,
          builder: (context, faded) => entering
              ? Transform.translate(
                  offset: Offset(16 * (1 - animation.value), 0),
                  child: faded,
                )
              : Transform.scale(
                  scale: 0.96 + 0.04 * animation.value,
                  child: faded,
                ),
          child: FadeTransition(opacity: animation, child: child),
        );
      },
      child: RepaintBoundary(key: child.key, child: child),
    );
  }
}

// --------------------------------------------------------------------- code

/// The square code on its white tile: always dark on white, in both themes,
/// because some phones' cameras can't read a light code on dark. It
/// crossfades to each new code, dims to 15 % once the code is spent or read
/// ([dimmed]), and keeps itself out of screenshots while it shows.
class LinkCodeTile extends StatelessWidget {
  const LinkCodeTile({
    super.key,
    required this.code,
    required this.size,
    this.dimmed = false,
  });

  /// Null while the code is being made: the room it will take.
  final LinkCode? code;
  final double size;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final code = this.code;
    final tile = BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      boxShadow: const [BoxShadow(color: Color(0x1F000000), spreadRadius: 0.5)],
    );
    if (code == null) return SizedBox.square(dimension: size);
    final blank = DecoratedBox(
      decoration: tile,
      child: SizedBox.square(dimension: size),
    );
    return Semantics(
      label: 'Link code',
      image: true,
      child: AnimatedOpacity(
        opacity: dimmed ? 0.15 : 1,
        duration: Duration(
          milliseconds: MediaQuery.disableAnimationsOf(context) ? 150 : 200,
        ),
        curve: Curves.easeOutCubic,
        child: OffScreenshots(
          hidden: blank,
          child: DecoratedBox(
            decoration: tile,
            child: SizedBox.square(
              dimension: size,
              child: LinkCrossfade(
                child: CustomPaint(
                  key: ValueKey(code.url),
                  size: Size.square(size),
                  painter: _SquareCodePainter(code.url),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SquareCodePainter extends CustomPainter {
  _SquareCodePainter(String text)
    : _image = QrImage(
        QrCode.fromData(data: text, errorCorrectLevel: QrErrorCorrectLevel.M),
      );

  final QrImage _image;

  @override
  void paint(Canvas canvas, Size size) {
    final count = _image.moduleCount;
    const margin = 4;
    final cell = size.shortestSide / (count + 2 * margin);
    final ink = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    final path = Path();
    for (var y = 0; y < count; y++) {
      for (var x = 0; x < count; x++) {
        if (_image.isDark(y, x)) {
          path.addRect(
            Rect.fromLTWH(
              (x + margin) * cell,
              (y + margin) * cell,
              cell + 0.02,
              cell + 0.02,
            ),
          );
        }
      }
    }
    canvas.drawPath(path, ink);
  }

  @override
  bool shouldRepaint(_SquareCodePainter old) => false;
}

/// A typed code, "K7QM 2XD9 T4RB", in Geist Mono. Selectable, so it can be
/// read off and copied.
class LinkTypedCode extends StatelessWidget {
  const LinkTypedCode({super.key, required this.code, this.size = 22});

  final LinkCode? code;
  final double size;

  @override
  Widget build(BuildContext context) {
    final style = linkTypedStyle(context.palette, size: size);
    final typed = code?.typed;
    if (typed == null) return SizedBox(height: style.fontSize! + 8);
    return OffScreenshots(
      hidden: SizedBox(height: style.fontSize! + 8),
      child: LinkCrossfade(
        child: Text(
          typed,
          key: ValueKey(typed),
          textAlign: TextAlign.center,
          style: style,
        ),
      ),
    );
  }
}

/// The 14 px pie for a code's time left: its sweep runs down over the code's
/// life, the one long motion, since it carries the time.
class LinkTimePie extends StatefulWidget {
  const LinkTimePie({super.key, required this.code});

  final LinkCode? code;

  @override
  State<LinkTimePie> createState() => _LinkTimePieState();
}

class _LinkTimePieState extends State<LinkTimePie> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  double get _share {
    final code = widget.code;
    if (code == null) return 0;
    final life = code.expiresAt.difference(code.issuedAt).inMilliseconds;
    if (life <= 0) return 0;
    final left = code.expiresAt.difference(clock.now()).inMilliseconds;
    return (left / life).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final share = _share;
    return Semantics(
      label: 'Time left',
      value: '${(share * 100).round()}%',
      child: ExcludeSemantics(
        child: ClockPie(
          share: share >= 1 ? 0.999 : share,
          fill: p.accent,
          track: p.checkboxBorder,
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ progress

/// The row of marks on the new device: a tick for each step done, a filling
/// pie for the one in progress and an empty ring for each to come, the
/// optional settings step drawn dashed until it starts.
class LinkStepMarks extends StatelessWidget {
  const LinkStepMarks({
    super.key,
    required this.steps,
    required this.at,
    this.progress,
  });

  final List<LinkStep> steps;

  /// How many steps are done; the one at this index is in progress.
  final int at;

  /// The share of notes brought, while that step runs.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: 'Step ${math.min(at + 1, steps.length)} of ${steps.length}',
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, step) in steps.indexed) ...[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Container(width: 20, height: 1.5, color: p.separator),
                ),
              _StepMark(
                key: ValueKey('link-step-${step.name}'),
                state: i < at
                    ? _MarkState.done
                    : i == at
                    ? _MarkState.active
                    : _MarkState.waiting,
                optional: step == LinkStep.settings,
                share: step == LinkStep.notes ? (progress ?? 0.5) : 0.5,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

enum _MarkState { waiting, active, done }

class _StepMark extends StatelessWidget {
  const _StepMark({
    super.key,
    required this.state,
    required this.optional,
    required this.share,
  });

  final _MarkState state;
  final bool optional;
  final double share;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final Widget mark = switch (state) {
      _MarkState.done => TweenAnimationBuilder<double>(
        key: const ValueKey('done'),
        tween: Tween(begin: 0, end: 1),
        duration: Duration(milliseconds: reduce ? 150 : 300),
        builder: (context, t, _) {
          final circle = reduce
              ? t
              : Curves.easeOutCubic.transform((t * 300 / 220).clamp(0.0, 1.0));
          final tick = reduce
              ? 1.0
              : Curves.easeOutCubic.transform(
                  ((t * 300 - 80) / 180).clamp(0.0, 1.0),
                );
          return Opacity(
            opacity: reduce ? t : 1,
            child: Transform.scale(
              scale: reduce ? 1 : 0.8 + 0.2 * circle,
              child: CustomPaint(
                size: const Size.square(20),
                painter: _TickPainter(
                  fill: p.accentFill,
                  tick: p.onAccent,
                  drawn: tick,
                ),
              ),
            ),
          );
        },
      ),
      _MarkState.active => SizedBox.square(
        key: const ValueKey('active'),
        dimension: 20,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: share.clamp(0.0, 0.99)),
          duration: Duration(milliseconds: reduce ? 150 : 160),
          curve: Curves.easeOutCubic,
          builder: (context, share, _) => ClockPie(
            share: share,
            fill: p.accent,
            track: p.checkboxBorder,
            size: 20,
          ),
        ),
      ),
      _MarkState.waiting => CustomPaint(
        key: const ValueKey('waiting'),
        size: const Size.square(20),
        painter: _RingPainter(color: p.checkboxBorder, dashed: optional),
      ),
    };
    return SizedBox.square(
      dimension: 20,
      child: LinkCrossfade(
        duration: const Duration(milliseconds: 160),
        child: mark,
      ),
    );
  }
}

class _TickPainter extends CustomPainter {
  _TickPainter({required this.fill, required this.tick, required this.drawn});

  final Color fill;
  final Color tick;
  final double drawn;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 24;
    canvas.drawCircle(
      size.center(Offset.zero),
      size.shortestSide / 2,
      Paint()..color = fill,
    );
    if (drawn <= 0) return;
    final path = Path()
      ..moveTo(7.2 * s, 12.4 * s)
      ..lineTo(10.6 * s, 15.6 * s)
      ..lineTo(16.8 * s, 8.8 * s);
    final metric = path.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(0, metric.length * drawn),
      Paint()
        ..color = tick
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2 * s
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_TickPainter old) =>
      old.drawn != drawn || old.fill != fill || old.tick != tick;
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.color, required this.dashed});

  final Color color;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: size.shortestSide / 2 - 0.75,
    );
    if (!dashed) return canvas.drawOval(rect, paint);
    const dashes = 12;
    const sweep = 2 * math.pi / dashes;
    for (var i = 0; i < dashes; i++) {
      canvas.drawArc(rect, i * sweep, sweep * 0.55, false, paint);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.color != color || old.dashed != dashed;
}

// ---------------------------------------------------------------------- art

/// What a drawn device shows on its screen.
enum LinkScreen { logo, notes }

/// The device drawing on link screens: this device with the mark while it
/// links, with notes and the orange check once it's set ([badge]), or the
/// phone that is to scan beside a computer's code.
class LinkDeviceArt extends StatelessWidget {
  const LinkDeviceArt({
    super.key,
    required this.phone,
    required this.screen,
    this.badge = false,
  });

  final bool phone;
  final LinkScreen screen;
  final bool badge;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final content = switch (screen) {
      LinkScreen.logo => AppLogo(
        size: phone ? 33 : 54,
        excludeFromSemantics: true,
      ),
      LinkScreen.notes => _NotesSketch(p, rows: phone ? 4 : 3, wide: !phone),
    };
    final body = phone
        ? Container(
            width: 120,
            height: 228,
            decoration: BoxDecoration(
              color: p.cardBackground,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: p.separator, width: 6),
            ),
            alignment: screen == LinkScreen.logo
                ? Alignment.center
                : Alignment.topCenter,
            padding: const EdgeInsets.fromLTRB(10, 14, 10, 10),
            child: content,
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 190,
                height: 124,
                decoration: BoxDecoration(
                  color: p.cardBackground,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: p.separator, width: 4),
                ),
                alignment: screen == LinkScreen.logo
                    ? Alignment.center
                    : Alignment.topLeft,
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
                child: content,
              ),
              Container(
                width: 226,
                height: 5,
                decoration: BoxDecoration(
                  color: p.separator,
                  borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(3),
                  ),
                ),
              ),
            ],
          );
    return ExcludeSemantics(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          body,
          if (badge)
            Positioned(right: -12, top: -12, child: const _LandingBadge()),
        ],
      ),
    );
  }
}

/// All set's orange check landing on the drawing: it grows from 0.6 as it
/// fades in (300 ms), its tick draws, and the phone plays success.
class _LandingBadge extends StatefulWidget {
  const _LandingBadge();

  @override
  State<_LandingBadge> createState() => _LandingBadgeState();
}

class _LandingBadgeState extends State<_LandingBadge> {
  @override
  void initState() {
    super.initState();
    Haptics.succeeded();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: reduce ? 150 : 480),
      builder: (context, t, _) {
        final land = reduce
            ? t
            : Curves.easeOutCubic.transform((t * 480 / 300).clamp(0.0, 1.0));
        final tick = reduce
            ? 1.0
            : Curves.easeOutCubic.transform(
                ((t * 480 - 300) / 180).clamp(0.0, 1.0),
              );
        return Opacity(
          opacity: land,
          child: Transform.scale(
            scale: reduce ? 1 : 0.6 + 0.4 * land,
            child: CustomPaint(
              size: const Size.square(28),
              painter: _TickPainter(
                fill: p.accentFill,
                tick: p.onAccent,
                drawn: tick,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _NotesSketch extends StatelessWidget {
  const _NotesSketch(this.p, {required this.rows, required this.wide});

  final CalcPalette p;
  final int rows;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    Widget bar(double width, Color color, {double height = 3}) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(2),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        bar(wide ? 90 : 26, p.textTertiary, height: 5),
        const SizedBox(height: 12),
        for (var i = 0; i < rows; i++) ...[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              bar(8, p.controlBackground, height: 8),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  bar(wide ? (i.isEven ? 110 : 90) : 30, p.checkboxBorder),
                  const SizedBox(height: 3),
                  bar(wide ? 60 : 20, p.controlBackground),
                ],
              ),
            ],
          ),
          const SizedBox(height: 9),
        ],
      ],
    );
  }
}
