import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../images/camera_capture.dart' show CameraPhone;
import '../../sync/link_flow.dart';
import '../onboarding/onboarding_flow.dart' show OnboardingWindow;
import 'link_parts.dart';
import 'link_scanner.dart';

/// Opens linking on its own, for signed-out Account's "Sign in with another
/// device": the same screens as onboarding, in
/// the first-run window on a computer and full screen on a phone. Returns
/// once it's finished or left.
Future<void> showJoinLink(BuildContext context, LinkFlows flows) =>
    showGeneralDialog<void>(
      context: context,
      barrierLabel: 'Sign in with another device',
      barrierColor: AppPlatform.hasPointer
          ? context.palette.scrim
          : Colors.transparent,
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (context, _, _) => _OwnLink(flows: flows),
      transitionBuilder: (context, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        child: child,
      ),
    );

class _OwnLink extends StatefulWidget {
  const _OwnLink({required this.flows});

  final LinkFlows flows;

  @override
  State<_OwnLink> createState() => _OwnLinkState();
}

class _OwnLinkState extends State<_OwnLink> {
  late final JoiningLink _link = widget.flows.joining();

  @override
  Widget build(BuildContext context) {
    void close() => Navigator.of(context).pop();
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: Focus(
        autofocus: true,
        child: JoinLinkScreen(
          link: _link,
          onBack: close,
          onFinished: (_) => close(),
        ),
      ),
    );
  }
}

/// Whether a link screen takes the first-run window's shape, as onboarding's
/// steps do: beside a pointer, with room for the art and the words beside it.
bool linkWindowLayout(BoxConstraints constraints) =>
    AppPlatform.hasPointer &&
    constraints.maxWidth >= 880 &&
    constraints.maxHeight >= 520;

enum _Shows { scanner, square, typed }

/// The new, signed-out device linking itself to an account that is signed in
/// on another device (spec §8, §9). A phone opens on its camera, with "Show a
/// code" for a phone or a camera that's off; a computer shows its code. Then
/// it waits for the other device's yes, ticks off its steps, and says All
/// set.
class JoinLinkScreen extends StatefulWidget {
  const JoinLinkScreen({
    super.key,
    required this.link,
    required this.onBack,
    required this.onFinished,
    this.freePlan = _no,
  });

  final JoiningLink link;

  /// Back: the link is called off first.
  final VoidCallback onBack;

  /// Continue on All set; true when settings came across, which leaves Make
  /// it yours out.
  final ValueChanged<bool> onFinished;

  /// Whether the account is on Free, whose notes stay on each device.
  final ValueGetter<bool> freePlan;

  static bool _no() => false;

  @override
  State<JoinLinkScreen> createState() => _JoinLinkScreenState();
}

class _JoinLinkScreenState extends State<JoinLinkScreen> {
  late _Shows _shows = AppPlatform.isMobile ? _Shows.scanner : _Shows.square;
  LinkCameraProblem? _cameraProblemSeen;
  bool _foreign = false;
  bool _openingSettings = false;

  /// A failure the person has moved past, to the scanner.
  LinkView? _cleared;
  late final _pacer = _StepPacer();
  late final AppLifecycleListener _lifecycle;

  JoiningLink get _link => widget.link;
  LinkView get _view => _link.value;

  @override
  void initState() {
    super.initState();
    _link.addListener(_changed);
    _pacer.addListener(_paced);
    _lifecycle = AppLifecycleListener(
      onShow: () {
        _link.visible = true;
        if (_openingSettings && _view.phase == LinkPhase.showing) _scan();
        _openingSettings = false;
      },
      onHide: () => _link.visible = false,
    );
    _link.visible = true;
    if (_shows != _Shows.scanner) unawaited(_link.show());
    _pacer.feed(_view);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _link.removeListener(_changed);
    _pacer.dispose();
    _link.visible = false;
    if (_view.phase != LinkPhase.done) unawaited(_link.cancel());
    super.dispose();
  }

  void _changed() {
    final view = _view;
    _pacer.feed(view);
    setState(() {});
  }

  void _paced() => setState(() {});

  void _back() {
    unawaited(_link.cancel());
    widget.onBack();
  }

  void _showCode() {
    setState(() {
      if (_shows == _Shows.scanner) _shows = _Shows.typed;
      _foreign = false;
    });
    unawaited(_link.show());
  }

  void _scan() {
    setState(() {
      _cameraProblemSeen = null;
      _shows = _Shows.scanner;
      _cleared = _view;
      _foreign = false;
    });
    unawaited(_link.cancel());
  }

  Future<void> _scanned(String text) async {
    if (!mounted ||
        _page != _Page.scanner ||
        _view.phase == LinkPhase.working) {
      return;
    }
    _foreign = false;
    final ours = await _link.readScanned(text);
    if (!ours && mounted) setState(() => _foreign = true);
  }

  void _cameraProblem(LinkCameraProblem problem) {
    if (!mounted || _shows != _Shows.scanner) return;
    _cameraProblemSeen = problem;
    _showCode();
  }

  void _retry(LinkFailure failure) {
    if (_shows == _Shows.scanner &&
        failure != LinkFailure.ranOut &&
        failure != LinkFailure.twoDevices) {
      setState(() {
        _cleared = _view;
        _foreign = false;
      });
    } else {
      _showCode();
    }
  }

  // ---------------------------------------------------------------- pages

  _Page get _page {
    final view = _view;
    if (view.phase == LinkPhase.progressing || view.phase == LinkPhase.done) {
      return _Page.progress;
    }
    if (view.phase == LinkPhase.failed && !identical(view, _cleared)) {
      if (_shows == _Shows.scanner &&
          view.peer == null &&
          scanFailureLine(view.failure, signedIn: false) != null) {
        return _Page.scanner;
      }
      return view.failure == LinkFailure.ranOut && _shows != _Shows.scanner
          ? _Page.code
          : _Page.failed;
    }
    if (view.phase == LinkPhase.claimed || view.phase == LinkPhase.sent) {
      return _shows == _Shows.scanner || view.code == null
          ? _Page.waiting
          : _Page.code;
    }
    if (_shows != _Shows.scanner) return _Page.code;
    return _Page.scanner;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) =>
        linkWindowLayout(constraints) ? _desktop(context) : _phone(context),
  );

  Widget _desktop(BuildContext context) {
    final page = _page;
    final visual = switch (page) {
      _Page.progress => LinkDeviceArt(
        key: ValueKey('art-${_pacer.allSet}'),
        phone: false,
        screen: _pacer.allSet ? LinkScreen.notes : LinkScreen.logo,
        badge: _pacer.allSet,
      ),
      _Page.waiting => const LinkDeviceArt(
        key: ValueKey('art-waiting'),
        phone: false,
        screen: LinkScreen.logo,
      ),
      _ => const LinkDeviceArt(
        key: ValueKey('art-other'),
        phone: true,
        screen: LinkScreen.notes,
      ),
    };
    return OnboardingWindow(
      visual: LinkCrossfade(child: visual),
      child: Column(
        children: [
          SizedBox(
            height: 28,
            child: Align(
              alignment: Alignment.centerLeft,
              child: page == _Page.progress
                  ? null
                  : LinkBackButton(onPressed: _back, phone: false),
            ),
          ),
          Expanded(
            child: LinkPageSwitcher(
              child: KeyedSubtree(
                key: ValueKey('link-join-${page.name}'),
                child: _body(context, page, phone: false),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _phone(BuildContext context) {
    final p = context.palette;
    final page = _page;
    return Material(
      color: p.sidebarBackground,
      child: LinkPageSwitcher(
        child: KeyedSubtree(
          key: ValueKey('link-join-${page.name}'),
          child: page == _Page.scanner
              ? _scanner(context)
              : SafeArea(
                  child: Column(
                    children: [
                      SizedBox(
                        height: 44,
                        child: Row(
                          children: [
                            if (page != _Page.progress)
                              LinkBackButton(
                                onPressed:
                                    page == _Page.code &&
                                        AppPlatform.isMobile &&
                                        _view.phase == LinkPhase.showing &&
                                        _cameraProblemSeen == null
                                    ? _scan
                                    : _back,
                                phone: true,
                              ),
                            if (_cameraProblemSeen == LinkCameraProblem.off &&
                                page == _Page.code &&
                                _view.phase == LinkPhase.showing)
                              _topAction(
                                key: const ValueKey('link-open-settings'),
                                label: 'Allow camera',
                                onPressed: () {
                                  _openingSettings = true;
                                  unawaited(const CameraPhone().openSettings());
                                },
                              ),
                          ],
                        ),
                      ),
                      Expanded(child: _body(context, page, phone: true)),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Widget _topAction({
    required Key key,
    required String label,
    required VoidCallback onPressed,
    bool onCamera = false,
  }) => Expanded(
    child: Align(
      alignment: AlignmentDirectional.centerEnd,
      child: LinkQuietButton(
        key: key,
        label: label,
        onPressed: onPressed,
        phone: true,
        onCamera: onCamera,
        fitLabel: true,
      ),
    ),
  );

  Widget _body(BuildContext context, _Page page, {required bool phone}) =>
      switch (page) {
        _Page.code => _code(context, phone: phone),
        _Page.waiting => _waiting(context, phone: phone),
        _Page.progress => _progress(context, phone: phone),
        _Page.failed => _failed(context, phone: phone),
        _Page.scanner => const SizedBox.shrink(),
      };

  Widget _bottom(Widget child, {required bool phone}) => Padding(
    padding: phone ? const EdgeInsets.fromLTRB(16, 0, 16, 12) : EdgeInsets.zero,
    child: child,
  );

  Widget _code(BuildContext context, {required bool phone}) {
    final p = context.palette;
    final view = _view;
    final typed = _shows == _Shows.typed;
    final ranOut =
        view.phase == LinkPhase.failed && view.failure == LinkFailure.ranOut;
    final waiting =
        view.phase == LinkPhase.claimed || view.phase == LinkPhase.sent;
    final line = ranOut
        ? 'This code ran out'
        : typed
        ? 'On your other device, open Settings › Link a device, choose “Type a code” and enter this code.'
        : 'On your signed-in phone, open Settings › Link a device and tap “Scan a code”.';
    final Widget shown = typed
        ? Opacity(
            opacity: waiting || ranOut ? 0.15 : 1,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: LinkTypedCode(code: view.code, size: phone ? 30 : 22),
            ),
          )
        : LinkCodeTile(
            code: view.code,
            size: phone ? 232 : 200,
            dimmed: ranOut || waiting,
          );
    return Column(
      children: [
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: phone ? 310 : 340),
                    child: LinkCrossfade(
                      child: Text(
                        line,
                        key: ValueKey(line),
                        textAlign: TextAlign.center,
                        style: linkLineStyle(p),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (view.code == null)
                    SizedBox.square(dimension: phone ? 232 : 200)
                  else
                    LinkEnter(child: shown),
                  const SizedBox(height: 24),
                  SizedBox(
                    height: 42,
                    child: waiting
                        ? LinkEnter(
                            duration: const Duration(milliseconds: 200),
                            rise: 0,
                            child: Column(
                              children: [
                                Text(
                                  'Waiting for ${linkPeerName(view.peer)}',
                                  key: const ValueKey('link-waiting'),
                                  textAlign: TextAlign.center,
                                  style: linkNoteStyle(p, phone: phone),
                                ),
                                if (view.unreachable)
                                  Text(
                                    'Can’t reach it yet. Is it online with '
                                    'Kapy Notes open?',
                                    textAlign: TextAlign.center,
                                    style: linkNoteStyle(p, phone: phone),
                                  ),
                              ],
                            ),
                          )
                        : ranOut || view.code == null
                        ? null
                        : Align(
                            alignment: Alignment.topCenter,
                            child: LinkTimePie(code: view.code),
                          ),
                  ),
                  if (ranOut && !phone)
                    LinkPrimaryButton(
                      key: const ValueKey('link-failure-action'),
                      label: 'Show a new code',
                      onPressed: _showCode,
                      phone: false,
                    ),
                ],
              ),
            ),
          ),
        ),
        if (ranOut && phone)
          _bottom(
            LinkPrimaryButton(
              key: const ValueKey('link-failure-action'),
              label: 'Show a new code',
              onPressed: _showCode,
              phone: true,
            ),
            phone: true,
          )
        else if (!waiting && !ranOut)
          LinkQuietButton(
            key: const ValueKey('link-swap-code'),
            label: typed ? 'Show the square code' : 'Show a code to type',
            onPressed: () =>
                setState(() => _shows = typed ? _Shows.square : _Shows.typed),
            phone: phone,
          )
        else
          SizedBox(height: phone ? 44 : 28),
      ],
    );
  }

  Widget _scanner(BuildContext context) {
    final p = context.palette;
    final checking = _view.phase == LinkPhase.working;
    final media = MediaQuery.of(context);
    final line = checking
        ? 'Checking the code'
        : _foreign
        ? 'That isn’t a Kapy Notes code.'
        : scanFailureLine(
                identical(_view, _cleared) ? null : _view.failure,
                signedIn: false,
              ) ??
              'On your other phone or computer, open Settings › Link a device and point this camera at the code.';
    return Stack(
      children: [
        Positioned.fill(
          bottom: 150 + media.padding.bottom,
          child: LinkScanner(
            onCode: (text) => unawaited(_scanned(text)),
            onProblem: _cameraProblem,
            found: checking,
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            height: 170 + media.padding.bottom,
            padding: EdgeInsets.fromLTRB(28, 28, 28, media.padding.bottom),
            decoration: BoxDecoration(
              color: p.cardBackground,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
            ),
            alignment: Alignment.topCenter,
            child: LinkCrossfade(
              child: Text(
                line,
                key: ValueKey(line),
                textAlign: TextAlign.center,
                style: linkLineStyle(p),
              ),
            ),
          ),
        ),
        Positioned(
          top: media.padding.top,
          left: 0,
          right: 0,
          child: SizedBox(
            height: 44,
            child: Row(
              children: [
                const SizedBox(width: 12),
                LinkRoundBack(onPressed: _back),
                if (!checking)
                  _topAction(
                    key: const ValueKey('link-show-code'),
                    label: 'Show a code',
                    onPressed: _showCode,
                    onCamera: true,
                  ),
                const SizedBox(width: 12),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _waiting(BuildContext context, {required bool phone}) {
    final p = context.palette;
    final view = _view;
    final words = [
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 260),
        child: Text(
          'Waiting for ${linkPeerName(view.peer)}',
          key: const ValueKey('link-waiting'),
          textAlign: TextAlign.center,
          style: linkTitleStyle(p),
        ),
      ),
      if (view.unreachable) ...[
        const SizedBox(height: 12),
        LinkEnter(
          duration: const Duration(milliseconds: 200),
          child: Text(
            'Can’t reach it yet. Is it online with Kapy Notes open?',
            key: const ValueKey('link-unreachable'),
            textAlign: TextAlign.center,
            style: linkNoteStyle(p, phone: phone),
          ),
        ),
      ],
    ];
    if (!phone) return _Centred(children: words);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(32, 40, 32, 24),
      child: Column(
        children: [
          const LinkDeviceArt(phone: true, screen: LinkScreen.logo),
          const SizedBox(height: 36),
          ...words,
        ],
      ),
    );
  }

  Widget _failed(BuildContext context, {required bool phone}) {
    final p = context.palette;
    final failure = _view.failure ?? LinkFailure.other;
    final words = joiningFailureWords(failure, _view.peer);
    final action = LinkPrimaryButton(
      key: const ValueKey('link-failure-action'),
      label: words.action,
      onPressed: () => _retry(failure),
      phone: phone,
    );
    return Column(
      children: [
        Expanded(
          child: _Centred(
            children: [
              Text(
                words.title,
                key: const ValueKey('link-failure-title'),
                textAlign: TextAlign.center,
                style: linkFailureTitleStyle(p),
              ),
              if (words.line case final line?) ...[
                const SizedBox(height: 8),
                Text(
                  line,
                  textAlign: TextAlign.center,
                  style: linkNoteStyle(p, phone: phone),
                ),
              ],
              if (!phone) ...[const SizedBox(height: 24), action],
            ],
          ),
        ),
        if (phone) _bottom(action, phone: true),
      ],
    );
  }

  Widget _progress(BuildContext context, {required bool phone}) {
    final p = context.palette;
    final view = _view;
    final allSet = _pacer.allSet;
    final steps = _pacer.steps;
    final shown = _pacer.shown;
    final free = allSet && widget.freePlan();
    final arrived = (view.notesProgress ?? 0) >= 1;
    final line = free
        ? 'Your notes stay on each device on Free'
        : arrived
        ? 'Your notes are all here'
        : 'Your notes are still arriving';
    final title = LinkCrossfade(
      child: ConstrainedBox(
        key: ValueKey(allSet),
        constraints: BoxConstraints(maxWidth: phone ? 260 : 360),
        child: Text(
          allSet ? 'All set' : 'Linking to ${linkPeerName(view.peer)}',
          textAlign: TextAlign.center,
          style: linkTitleStyle(p),
        ),
      ),
    );
    final below = SizedBox(
      height: 56,
      child: LinkCrossfade(
        child: allSet
            ? LinkEnter(
                key: const ValueKey('line'),
                duration: const Duration(milliseconds: 240),
                delay: const Duration(milliseconds: 200),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: LinkCrossfade(
                    child: Text(
                      line,
                      key: ValueKey(line),
                      textAlign: TextAlign.center,
                      style: linkNoteStyle(p, phone: phone),
                    ),
                  ),
                ),
              )
            : Column(
                key: const ValueKey('marks'),
                children: [
                  if (steps.isNotEmpty)
                    LinkStepMarks(
                      steps: steps,
                      at: shown,
                      progress: view.notesProgress,
                    ),
                  const SizedBox(height: 12),
                  LinkCrossfade(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    child: Text(
                      shown < steps.length ? linkStepWords(steps[shown]) : '',
                      key: ValueKey(shown),
                      style: linkNoteStyle(p, phone: phone),
                    ),
                  ),
                ],
              ),
      ),
    );
    final cont = allSet
        ? LinkEnter(
            duration: const Duration(milliseconds: 240),
            delay: const Duration(milliseconds: 200),
            child: LinkPrimaryButton(
              key: const ValueKey('link-continue'),
              label: 'Continue',
              onPressed: () =>
                  widget.onFinished(steps.contains(LinkStep.settings)),
              phone: phone,
            ),
          )
        : null;
    if (!phone) {
      return Column(
        children: [
          Expanded(
            child: _Centred(
              children: [title, const SizedBox(height: 20), below],
            ),
          ),
          SizedBox(
            height: 36,
            child: Align(alignment: Alignment.centerRight, child: cont),
          ),
        ],
      );
    }
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(32, 40, 32, 24),
            child: Column(
              children: [
                LinkCrossfade(
                  child: LinkDeviceArt(
                    key: ValueKey(allSet),
                    phone: true,
                    screen: allSet ? LinkScreen.notes : LinkScreen.logo,
                    badge: allSet,
                  ),
                ),
                const SizedBox(height: 36),
                title,
                const SizedBox(height: 20),
                below,
              ],
            ),
          ),
        ),
        _bottom(SizedBox(height: 50, child: cont), phone: true),
      ],
    );
  }
}

enum _Page { scanner, code, waiting, progress, failed }

class _Centred extends StatelessWidget {
  const _Centred({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    ),
  );
}

/// The scanner's way back: a chevron on a dark round, over the camera.
class LinkRoundBack extends StatelessWidget {
  const LinkRoundBack({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Back',
    child: GestureDetector(
      key: const ValueKey('link-back'),
      onTap: onPressed,
      child: Container(
        width: 32,
        height: 32,
        decoration: const BoxDecoration(
          color: Color(0x99262626),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: const KapyIcon(
          KapyIcons.chevronLeftRounded,
          size: 18,
          color: Colors.white,
        ),
      ),
    ),
  );
}

/// Holds each progress step on screen for at least 450 ms, so one that takes
/// 5 ms still reads, and says All set only once every step has ticked
/// (spec §11): a step's tick draws for 260 ms and the next starts 120 ms
/// after it.
class _StepPacer extends ChangeNotifier {
  static const _least = Duration(milliseconds: 450);
  static const _tick = Duration(milliseconds: 380);

  List<LinkStep> steps = const [];
  int shown = 0;
  bool allSet = false;

  int _target = 0;
  bool _done = false;
  DateTime? _since;
  Timer? _timer;

  void feed(LinkView view) {
    if (view.phase != LinkPhase.progressing && view.phase != LinkPhase.done) {
      return;
    }
    if (view.steps.isNotEmpty) steps = view.steps;
    _since ??= clock.now();
    _done = view.phase == LinkPhase.done;
    final at = view.step == null ? 0 : math.max(0, steps.indexOf(view.step!));
    _target = math.max(_target, _done ? steps.length : at);
    _schedule();
  }

  void _schedule() {
    if (_timer?.isActive ?? false) return;
    final now = clock.now();
    if (shown < _target) {
      final wait = _since!.add(_least).difference(now);
      _timer = Timer(wait.isNegative ? Duration.zero : wait, _advance);
    } else if (_done && shown >= steps.length && !allSet) {
      final wait = _since!.difference(now);
      _timer = Timer(wait.isNegative ? Duration.zero : wait, () {
        allSet = true;
        notifyListeners();
      });
    }
  }

  void _advance() {
    shown++;
    _since = clock.now().add(_tick);
    notifyListeners();
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
