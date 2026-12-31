import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../ai/kapy_ai.dart';
import '../../billing/billing.dart';
import '../../billing/entitlements.dart';
import '../../billing/plan_terms.dart';
import '../../billing/purchase_store.dart';
import '../../core/desktop_integration.dart';
import '../../core/haptics.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../data/layout_prefs.dart';
import '../../data/folders.dart';
import '../../data/local_store.dart';
import '../../data/notes_store.dart';
import '../../data/onboarding.dart';
import '../../data/tags.dart';
import '../../data/task_library.dart';
import '../../notify/day_check_in.dart' show checkInTitle;
import '../../sync/account.dart' show Account, AccountState;
import '../account/sync_pane.dart' show SignInPanel, SignInPanelState, SyncPane;
import '../../sync/device_name.dart' show thisDeviceWord;
import '../billing/trial_offer.dart';
import '../check_in/check_in_time.dart';
import '../reminders/reminder_scope.dart';
import '../safety_dialogs.dart' show unawaitedLaunch;
import '../settings_rows.dart' show SettingsSwitch;
import '../sidebar_timestamp.dart';
import '../import/import_notes.dart' show showImportNotes;
import '../theme_cards.dart';
import '../link/link_join.dart';
import '../link/link_parts.dart';
import '../../sync/link_flow.dart' show JoiningLink;
import '../large_text.dart';
import 'onboarding_art.dart';

/// The first-run steps, in order. Each is left out where it has nothing to
/// offer: no account in a build without sync, no Kapy AI where it is not
/// built, no Pro where nothing can be bought or it is already owned.
/// Signing in is a page of its own along the way, not a step.
enum OnboardingStep { welcome, appearance, import, kapyAi, checkIn, pro, done }

/// All set's line about the login item, beside its switch.
const String opensAtLoginWords =
    'Opens with your computer, so reminders come on time';

/// Shows the first-run steps over the app: a window on a desktop, full-screen
/// pages on a phone. Returns when they are done or skipped. With [replay],
/// they are played again from Settings, every step there is.
Future<void> showOnboarding(
  BuildContext context, {
  required LayoutPrefs prefs,
  required Future<bool> Function(BuildContext context) onImport,
  Account? account,
  KapyAi? kapyAi,
  DesktopIntegration? integration,
  bool replay = false,
}) => showGeneralDialog<void>(
  context: context,
  barrierLabel: 'Welcome to Kapy Notes',
  barrierColor: AppPlatform.hasPointer
      ? context.palette.scrim
      : Colors.transparent,
  transitionDuration: const Duration(milliseconds: 200),
  pageBuilder: (context, _, _) => OnboardingFlow(
    prefs: prefs,
    account: account,
    kapyAi: kapyAi,
    integration: integration,
    onImport: onImport,
    replay: replay,
    onFinish: () => Navigator.of(context).pop(),
  ),
  transitionBuilder: (context, animation, _, child) => FadeTransition(
    opacity: CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    ),
    child: child,
  ),
);

/// Opens the first-run steps over [child] on the launches they are due, and
/// records them as done once they are finished or skipped.
class FirstRunSteps extends StatefulWidget {
  const FirstRunSteps({
    super.key,
    required this.store,
    required this.prefs,
    required this.notes,
    this.folders,
    this.tags,
    this.tasks,
    required this.child,
    this.account,
    this.kapyAi,
    this.integration,
    this.held = false,
  });

  final LocalStore store;
  final LayoutPrefs prefs;
  final NotesStore notes;
  final FolderStore? folders;
  final TagStore? tags;

  /// Where an import's tasks get their dates.
  final TaskLibrary? tasks;
  final Account? account;
  final KapyAi? kapyAi;

  /// Whether the computer opens Kapy Notes at login, which All set says.
  final DesktopIntegration? integration;
  final Widget child;

  /// A launch that has the person writing already, with text typed before
  /// the notes loaded or a widget's action, leaves them for the next launch.
  final bool held;

  @override
  State<FirstRunSteps> createState() => _FirstRunStepsState();
}

class _FirstRunStepsState extends State<FirstRunSteps> {
  @override
  void initState() {
    super.initState();
    final onboarding = Onboarding(widget.store);
    if (widget.held || !onboarding.setupDue) return;
    if (AppPlatform.isDesktop) {
      unawaited(_seeWhatsNew());
      widget.prefs.expectClosedToTray();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await showOnboarding(
        context,
        prefs: widget.prefs,
        account: widget.account,
        kapyAi: widget.kapyAi,
        integration: widget.integration,
        onImport: (context) => showImportNotes(
          context,
          notes: widget.notes,
          folders: widget.folders,
          tags: widget.tags,
          tasks: widget.tasks,
          account: widget.account,
          signIn: OnboardingFlow.signInFrom(context),
        ),
      );
      onboarding.markSetupDone();
    });
  }

  /// A first launch has nothing to compare, so the version it installed has
  /// no news to tell: What's new waits for the next one.
  Future<void> _seeWhatsNew() async {
    try {
      final info = await PackageInfo.fromPlatform();
      widget.prefs.dismissWhatsNew(info.version);
    } catch (error) {
      debugPrint('KapyNotes: could not read the installed version: $error');
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A flat fill one step off the window, never a gradient or a tint: the
/// first-run steps' picture panel.
Color onboardingPanel(CalcPalette p, bool dark) => dark
    ? Color.lerp(p.sidebarBackground, p.cardBackground, 0.5)!
    : p.controlBackground;

/// The first-run window on a computer, 960 by 600 at most: [visual] in the
/// panel on the left, and [child], the words and actions, beside it.
class OnboardingWindow extends StatelessWidget {
  const OnboardingWindow({
    super.key,
    required this.visual,
    required this.child,
  });

  final Widget visual;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960, maxHeight: 600),
        child: Material(
          key: const ValueKey('onboarding-window'),
          color: p.sidebarBackground,
          borderRadius: BorderRadius.circular(AppRadii.surface),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 432,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: onboardingPanel(p, dark),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Center(child: visual),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(32, 6, 24, 20),
                    child: child,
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

class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({
    super.key,
    required this.prefs,
    required this.onImport,
    required this.onFinish,
    this.account,
    this.kapyAi,
    this.integration,
    this.replay = false,
  });

  final LayoutPrefs prefs;
  final Account? account;
  final KapyAi? kapyAi;

  /// The login item All set shows with its switch, on a computer that can
  /// open Kapy Notes at login.
  final DesktopIntegration? integration;
  final Future<bool> Function(BuildContext context) onImport;

  /// The steps' own sign-in, for the Pro page an Import over them opens from
  /// [context]: the Import closes, Sign in opens in its place, and once the
  /// account is ready the Import opens again. Leaving Sign in instead lands
  /// back on the Import step. Null outside the steps.
  static Future<void> Function()? signInFrom(BuildContext context) {
    final flow = switch (context) {
      StatefulElement(state: final _OnboardingFlowState state) => state,
      _ => context.findAncestorStateOfType<_OnboardingFlowState>(),
    };
    return flow?._signInForImport;
  }

  /// Played again from Settings: every step this device has, as on a first
  /// launch, though the account may be one it has been signed in to for a
  /// while. Each step shows what is set now, and changes only what is
  /// changed on it.
  final bool replay;

  /// Done, Skip, Esc and the system's back from the first step all end here.
  final VoidCallback onFinish;

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

/// Sign in, from the first step or from Pro: the sign-in page, then
/// linking with the other device.
enum _Way { choice, device }

class _OnboardingFlowState extends State<OnboardingFlow> {
  OnboardingStep _step = OnboardingStep.welcome;
  bool _forward = true;

  /// Signed in to an account that already existed: the short version, which
  /// leaves out what that account has already answered.
  bool _returning = false;

  /// Desktop Pro buys on the web as an account, so a press there while signed
  /// out goes to the sign-in page and comes straight back after it.
  bool _proAfterSignIn = false;

  /// The same for the Pro page an Import opened: completed once Sign in is
  /// done or left. See [OnboardingFlow.signInFrom].
  Completer<void>? _importAfterSignIn;

  /// Where Sign in has led, or null on the steps.
  _Way? _way;
  final _signIn = GlobalKey<SignInPanelState>();

  /// Signed in from the sign-in page, with the account's name, passphrase
  /// or unlock still to do: the page shows Settings' own step for it, and
  /// moves on once the account is ready or the person leaves it for later.
  bool _settingUp = false;
  JoiningLink? _joining;

  /// Signed in by linking: All set already said what Welcome back would,
  /// and Make it yours is left out once settings came across.
  bool _linked = false;
  bool _settingsCame = false;

  /// What Settings › Account asks of a signed-in account before it syncs.
  static const _unfinished = {
    AccountState.needsProfile,
    AccountState.needsPassphrase,
    AccountState.locked,
    AccountState.keysChanged,
    AccountState.needsAccountDecision,
  };

  /// Whether the account was signed out when the steps began. A device signed
  /// in already has nothing to sign in to.
  late final bool _offerSignIn;
  AccountState? _seen;

  Account? get _account => widget.account;
  Billing? get _billing => _account?.billing;

  @override
  void initState() {
    super.initState();
    _seen = _account?.state;
    _offerSignIn =
        _seen == AccountState.signedOut || _seen == AccountState.restoring;
    _returning =
        !widget.replay &&
        _seen != null &&
        !_offerSignIn &&
        _seen != AccountState.needsProfile;
    _account?.addListener(_onAccount);
    if (_offerSignIn) unawaited(_account?.loadSignInProviders());
    _billing?.addListener(_refresh);
    widget.kapyAi?.addListener(_refresh);
    widget.prefs.checkIn.addListener(_refresh);
  }

  @override
  void dispose() {
    _account?.removeListener(_onAccount);
    _billing?.removeListener(_refresh);
    widget.kapyAi?.removeListener(_refresh);
    widget.prefs.checkIn.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  List<OnboardingStep> get _steps {
    final billing = _billing;
    final offerPro = billing != null && billing.canPurchase && !billing.hasPro;
    return [
      OnboardingStep.welcome,
      if (!_settingsCame) OnboardingStep.appearance,
      if (!_returning) OnboardingStep.import,
      if (!_returning && widget.kapyAi != null) OnboardingStep.kapyAi,
      // A device joining an account that is already set up was asked on
      // the first one; Settings asks here too, for whoever wants both.
      if (!_returning) OnboardingStep.checkIn,
      // Kept while it is on screen, so buying Pro there does not pull the
      // step out from under the press.
      if (offerPro || _step == OnboardingStep.pro) OnboardingStep.pro,
      if (!_linked) OnboardingStep.done,
    ];
  }

  void _onAccount() {
    final state = _account!.state;
    final was = _seen;
    _seen = state;
    if (!mounted) return;
    if (_settingUp) {
      if (state == AccountState.ready) return _leaveSignIn();
      // Signed out again: the page offers the ways in once more.
      if (!_unfinished.contains(state)) _settingUp = false;
      return _refresh();
    }
    final signedIn =
        (was == AccountState.signedOut || was == AccountState.restoring) &&
        state != AccountState.signedOut &&
        state != AccountState.restoring;
    if (!signedIn) return _refresh();
    // A new account still has to choose its name and passphrase; any other
    // state belongs to an account that was there before this device. Steps
    // already passed keep the list they were passed with, so a restore that
    // lands late never pulls the current step out from under the person.
    final fromSignIn = _way == _Way.choice;
    final passed = _step != OnboardingStep.welcome && !fromSignIn;
    if (!passed) {
      _returning =
          state != AccountState.needsProfile &&
          state != AccountState.needsPassphrase;
    }
    // Linking with the other device finishes on its own All set.
    if (!fromSignIn) return _refresh();
    if (_unfinished.contains(state)) {
      return setState(() => _settingUp = true);
    }
    _leaveSignIn();
  }

  bool get _locked => switch (_account?.state) {
    AccountState.locked || AccountState.keysChanged => true,
    _ => false,
  };

  /// Signed in, and the account set up or left for later: on to the steps.
  void _leaveSignIn() {
    setState(() {
      _settingUp = false;
      _way = null;
    });
    if (_importAfterSignIn case final waiting?) {
      _importAfterSignIn = null;
      waiting.complete();
      if (_billing?.isSignedIn ?? false) unawaited(_import());
      return;
    }
    if (_proAfterSignIn) {
      _proAfterSignIn = false;
      if (_steps.contains(OnboardingStep.pro)) {
        return _go(OnboardingStep.pro, forward: true);
      }
    }
    _next();
  }

  void _go(OnboardingStep step, {required bool forward}) {
    setState(() {
      _forward = forward;
      _step = step;
    });
    if (step == OnboardingStep.checkIn) widget.prefs.checkIn.markOffered();
    final billing = _billing;
    if (step == OnboardingStep.pro &&
        billing != null &&
        !billing.usesWebCheckout &&
        billing.offers.isEmpty &&
        !billing.offersLoading) {
      unawaited(billing.loadOffers());
    }
  }

  void _next() {
    final steps = _steps;
    final at = steps.indexOf(_step);
    if (at + 1 >= steps.length) return _finish();
    _go(steps[at + 1], forward: true);
  }

  void _back() {
    if (_settingUp) return _leaveSignIn();
    if (_way == _Way.choice && (_signIn.currentState?.back() ?? false)) return;
    if (_way != null) {
      if (_way == _Way.choice) {
        _proAfterSignIn = false;
        _importAfterSignIn?.complete();
        _importAfterSignIn = null;
      }
      return setState(() => _way = _way == _Way.device ? _Way.choice : null);
    }
    final steps = _steps;
    final at = steps.indexOf(_step);
    if (at > 0) _go(steps[at - 1], forward: false);
  }

  bool get _hasBack => _way != null || _steps.indexOf(_step) > 0;

  /// Esc leaves the steps, except along Sign in, where it goes back.
  void _escape() => _way != null ? _back() : _finish();

  /// Leaves the steps. On a computer, leaving before the day's question was
  /// reached is a no to it too, so the notes list doesn't offer it later.
  void _finish() {
    if (AppPlatform.isDesktop && _steps.contains(OnboardingStep.checkIn)) {
      widget.prefs.checkIn.markOffered();
    }
    widget.onFinish();
  }

  void _haveAccount() => setState(() => _way = _Way.choice);

  Future<void> _import() async {
    final finished = await widget.onImport(context);
    if (finished && mounted) _next();
  }

  Future<void> _signInForImport() {
    final flow = ModalRoute.of(context);
    Navigator.of(context).popUntil((route) => route == flow || route.isFirst);
    final waiting = _importAfterSignIn = Completer<void>();
    setState(() => _way = _Way.choice);
    return waiting.future;
  }

  void _withDevice() => setState(() {
    _joining = _account!.links!.joining();
    _way = _Way.device;
  });

  /// Continue on All set: on to what's left, or into the app.
  void _linkFinished(bool settingsCame) {
    setState(() {
      _way = null;
      _linked = true;
      _returning = true;
      _settingsCame = settingsCame;
    });
    _next();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _hasBack ? _back() : _finish();
      },
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _escape},
        child: Focus(
          autofocus: true,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final window = linkWindowLayout(constraints);
              return AnimatedSwitcher(
                duration: Duration(milliseconds: reduce ? 150 : 200),
                switchInCurve: reduce ? Curves.linear : Curves.easeOutCubic,
                switchOutCurve: reduce ? Curves.linear : Curves.easeOutCubic,
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: [...previous, ?current],
                ),
                child: KeyedSubtree(
                  key: ValueKey(_way),
                  child: switch (_way) {
                    null =>
                      window
                          ? _desktop(context, reduce)
                          : _phone(context, reduce),
                    _Way.choice => _signInPage(context, window: window),
                    _Way.device => JoinLinkScreen(
                      key: ObjectKey(_joining),
                      link: _joining!,
                      onBack: () => setState(() => _way = _Way.choice),
                      onFinished: _linkFinished,
                      freePlan: () => _account?.sync?.personalNeedsPro ?? false,
                    ),
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- layout

  Widget _desktop(BuildContext context, bool reduce) => OnboardingWindow(
    visual: _switcher(
      reduce,
      FittedBox(
        fit: BoxFit.scaleDown,
        child: OnboardingVisual(art: _art),
      ),
    ),
    child: Column(
      children: [
        _top(context, reduce, phone: false),
        Expanded(
          child: _switcher(
            reduce,
            Column(
              children: [
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      child: _words(context, phone: false),
                    ),
                  ),
                ),
                _actions(context, phone: false),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _phone(BuildContext context, bool reduce) {
    final p = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final visualHeight = switch (_step) {
      OnboardingStep.pro => 180.0,
      OnboardingStep.appearance ||
      OnboardingStep.kapyAi ||
      OnboardingStep.checkIn => 280.0,
      _ when _step == OnboardingStep.done && _returning => 280.0,
      _ => 330.0,
    };
    // The words need the screen at the accessibility text sizes, and in a
    // window too short to show the heading under the picture: the picture
    // is left out, so the step opens on what it says.
    bool dropsVisual(double height) {
      if (accessibilityTextSize(context)) return true;
      const buttons = 50.0 * 2 + 10 + 12;
      final heading = lineHeight(
        context,
        chromeStyle(size: 28, line: 34, weight: 600, color: p.textPrimary),
      );
      return height - (visualHeight + 4) - buttons < heading + 32;
    }

    final picture = Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: visualHeight),
        // Make it yours' phone is drawn large enough to read, and runs off
        // the panel's foot.
        child: Container(
          key: _step == OnboardingStep.pro
              ? const ValueKey('onboarding-pro-picture')
              : const ValueKey('onboarding-picture'),
          height: visualHeight,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: onboardingPanel(p, dark),
            borderRadius: BorderRadius.circular(24),
          ),
          alignment: Alignment.center,
          padding: _art == OnboardingArt.appearance
              ? const EdgeInsets.fromLTRB(16, 20, 16, 0)
              : const EdgeInsets.all(16),
          child: _art == OnboardingArt.appearance
              ? OverflowBox(
                  alignment: Alignment.topCenter,
                  maxHeight: double.infinity,
                  child: OnboardingVisual(art: _art, phone: true),
                )
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: OnboardingVisual(art: _art, phone: true),
                ),
        ),
      ),
    );
    // The least the picture shows before it is left out. Make it yours'
    // phone runs off the panel's foot, which may cross its body but never
    // its note: the panel reaches past the total's row, 174 pt down, with
    // room under it.
    final least = _art == OnboardingArt.appearance ? 186.0 : 100.0;
    final words = SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
      child: _words(context, phone: true),
    );
    return Material(
      color: p.sidebarBackground,
      child: SafeArea(
        child: Column(
          children: [
            _top(context, reduce, phone: true),
            Expanded(
              child: _switcher(
                reduce,
                LayoutBuilder(
                  builder: (context, constraints) => Column(
                    children: [
                      if (accessibilityTextSize(context))
                        // The buttons scroll with the words at the
                        // accessibility sizes, so nothing starts under
                        // them; while the words are short, they still sit
                        // at the foot.
                        Expanded(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: constraints.maxHeight - 12,
                              ),
                              child: Column(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const SizedBox.shrink(),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      8,
                                      20,
                                      8,
                                      12,
                                    ),
                                    child: _words(context, phone: true),
                                  ),
                                  _actions(context, phone: true),
                                ],
                              ),
                            ),
                          ),
                        )
                      else ...[
                        if (!dropsVisual(constraints.maxHeight))
                          // The picture gives way to the words, so what a
                          // step says and offers shows whole on a short
                          // phone.
                          Expanded(
                            child: CustomMultiChildLayout(
                              delegate: _PictureGivesWay(
                                visualHeight + 4,
                                least: least,
                              ),
                              children: [
                                LayoutId(
                                  id: #picture,
                                  child: LayoutBuilder(
                                    builder: (context, room) =>
                                        room.maxHeight < least
                                        ? const SizedBox.shrink()
                                        : picture,
                                  ),
                                ),
                                LayoutId(id: #words, child: words),
                              ],
                            ),
                          )
                        else
                          Expanded(child: Center(child: words)),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: _actions(context, phone: true),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The step change: the old step fades out where it is while the new one
  /// fades in and slides 16 points from the side it comes from.
  Widget _switcher(bool reduce, Widget child) => AnimatedSwitcher(
    duration: Duration(milliseconds: reduce ? 150 : 360),
    reverseDuration: Duration(milliseconds: reduce ? 150 : 160),
    switchInCurve: reduce
        ? Curves.linear
        : const Interval(0.22, 1, curve: Curves.easeOutCubic),
    // Run backwards, so the step leaving fades on an ease-out.
    switchOutCurve: reduce ? Curves.linear : Curves.easeInCubic,
    layoutBuilder: (current, previous) =>
        Stack(alignment: Alignment.center, children: [...previous, ?current]),
    // The same wrapper for the step leaving as for the one arriving, so the
    // one leaving keeps its state, and its finished picture, while it fades.
    transitionBuilder: (child, animation) {
      final from = reduce || child.key != ValueKey(_step)
          ? 0.0
          : _forward
          ? 16.0
          : -16.0;
      return AnimatedBuilder(
        animation: animation,
        builder: (context, faded) => Transform.translate(
          offset: Offset(from * (1 - animation.value), 0),
          child: faded,
        ),
        child: FadeTransition(opacity: animation, child: child),
      );
    },
    child: KeyedSubtree(key: ValueKey(_step), child: child),
  );

  Widget _top(BuildContext context, bool reduce, {required bool phone}) {
    final p = context.palette;
    final steps = _steps;
    final at = steps.indexOf(_step);
    final done = _step == OnboardingStep.done;
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(phone ? 44 : 32),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: phone ? 8 : 0),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Semantics(
              label: 'Step ${at + 1} of ${steps.length}',
              child: ExcludeSemantics(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < steps.length; i++)
                      AnimatedContainer(
                        key: ValueKey('onboarding-dot-$i'),
                        duration: reduce
                            ? Duration.zero
                            : const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == at ? 16 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: i == at ? p.accent : p.checkboxBorder,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (_hasBack)
              Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  key: const ValueKey('onboarding-back'),
                  tooltip: 'Back',
                  onPressed: _back,
                  icon: KapyIcon(
                    KapyIcons.chevronLeftRounded,
                    size: 22,
                    color: p.textSecondary,
                  ),
                ),
              ),
            if (!done)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const ValueKey('onboarding-skip'),
                  onPressed: _finish,
                  style: TextButton.styleFrom(
                    foregroundColor: p.textSecondary,
                    textStyle: chromeStyle(
                      size: phone ? 16 : 13,
                      line: 20,
                      weight: 400,
                      color: p.textSecondary,
                    ),
                  ),
                  child: const Text('Skip'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ----------------------------------------------------------------- words

  OnboardingArt get _art => switch (_step) {
    OnboardingStep.welcome => OnboardingArt.welcome,
    OnboardingStep.appearance => OnboardingArt.appearance,
    OnboardingStep.import => OnboardingArt.import,
    OnboardingStep.kapyAi => OnboardingArt.kapyAi,
    OnboardingStep.checkIn => OnboardingArt.checkIn,
    OnboardingStep.pro => OnboardingArt.pro,
    OnboardingStep.done =>
      _returning ? OnboardingArt.welcomeBack : OnboardingArt.done,
  };

  /// When the account's Pro trial ends, while one runs.
  DateTime? get _trialEndsAt {
    final billing = _billing;
    if (billing == null || !billing.trialRunning) return null;
    return billing.entitlements?.trialEndsAt?.toLocal();
  }

  (String, String) _proIsOn(DateTime ends) => (
    'Pro is on',
    'Your account has Pro until ${ends.day} '
        '${SidebarTimestamp.monthName(ends)}, with no card and nothing to '
        'cancel. To keep it after that, get Pro Lifetime.',
  );

  int get _freeNoteLimit =>
      _account?.planTerms?.freeNoteLimit ?? PlanTerms.defaultFreeNoteLimit;

  (String, String) get _copy => switch (_step) {
    OnboardingStep.welcome => (
      'Welcome to Kapy\u00A0Notes',
      'Write anything you like. Lines with numbers work themselves out as '
          'you type.',
    ),
    OnboardingStep.appearance => (
      'Make it yours',
      'Choose how Kapy Notes looks. You can change it any time in Settings.',
    ),
    OnboardingStep.import => (
      'Bring your notes',
      'Bring in notes from ${onboardingImportApps.take(3).map((app) => app.label).join(', ')} '
          'and more, with their notebooks and tags.',
    ),
    OnboardingStep.kapyAi => (
      'Ask your notes',
      'Ask a question and Kapy AI answers from what you’ve written. It’s '
          'optional, and it reads hidden notes only while you have '
          'Hidden\u00A0Notes open.',
    ),
    OnboardingStep.checkIn when widget.prefs.checkIn.callOffered => (
      checkInTitle,
      'Kapy Notes can ask once a day, at a time you choose. Write a few '
          'lines, or call Kapy and just talk.',
    ),
    OnboardingStep.checkIn => (
      checkInTitle,
      'Kapy Notes can ask once a day, at a time you choose. A few lines are '
          'enough, and they stay with that day.',
    ),
    // Signed in along the way, a new account's trial is already running.
    OnboardingStep.pro when _trialEndsAt != null => _proIsOn(_trialEndsAt!),
    OnboardingStep.pro => (
      'Write without limits',
      'Free has everything for writing and calculating, for up to '
          '$_freeNoteLimit notes. Pro is paid once and has no limit.',
    ),
    // Left for later: nothing here says the notes are coming.
    OnboardingStep.done
        when _returning &&
            !_linked &&
            _account?.state == AccountState.needsAccountDecision =>
      (
        'Welcome back',
        'Nothing syncs until you choose what happens to the notes on this '
            '$thisDeviceWord, in Settings\u00A0›\u00A0Account.',
      ),
    OnboardingStep.done when _returning && !_linked && _locked => (
      'Welcome back',
      'Your notes stay locked on this $thisDeviceWord until you enter your '
          'passphrase in Settings\u00A0›\u00A0Account.',
    ),
    OnboardingStep.done when _returning => (
      'Welcome back',
      'Your notes are on their way to this $thisDeviceWord. They’ll appear '
          'as they arrive.',
    ),
    OnboardingStep.done when widget.replay => (
      'You’re all set',
      'You can change any of this in Settings.',
    ),
    // Welcome and the note itself already say the sums on a computer.
    OnboardingStep.done when AppPlatform.isDesktop => (
      'You’re all set',
      'Your first note shows what Kapy Notes can do.',
    ),
    OnboardingStep.done => (
      'You’re all set',
      'Your first note shows what Kapy Notes can do. Change a number and the '
          'total follows.',
    ),
  };

  Widget _words(BuildContext context, {required bool phone}) {
    final p = context.palette;
    final (title, body) = _copy;
    final extra = _extra(context, phone: phone);
    return Column(
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          textScaler: displayTextScaler(context),
          style: chromeStyle(
            size: 28,
            line: 34,
            weight: 600,
            color: p.textPrimary,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 10),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: phone ? 330 : 380),
          child: Text(
            body,
            textAlign: TextAlign.center,
            style: TextRole.row.inColor(
              p.textSecondary,
              weight: AppWeight.regular,
              line: phone ? 23 : 21,
              touch: phone,
            ),
          ),
        ),
        if (extra != null) ...[SizedBox(height: phone ? 20 : 24), extra],
      ],
    );
  }

  Widget? _extra(BuildContext context, {required bool phone}) =>
      switch (_step) {
        OnboardingStep.appearance => ListenableBuilder(
          listenable: Listenable.merge([
            widget.prefs.appearanceListenable,
            widget.prefs.themeListenable,
          ]),
          builder: (context, _) => Column(
            children: [
              // On the narrowest phone the three looks are drawn a little
              // smaller, rather than run past its edge.
              FittedBox(
                fit: BoxFit.scaleDown,
                child: AppearanceModes(
                  theme: widget.prefs.theme,
                  selected: widget.prefs.appearance,
                  onSelected: (mode) => widget.prefs.appearance = mode,
                  phone: phone,
                ),
              ),
              SizedBox(height: phone ? 22 : 20),
              ThemeSwatches(
                selected: widget.prefs.theme,
                onSelected: (theme) => widget.prefs.theme = theme,
              ),
            ],
          ),
        ),
        OnboardingStep.kapyAi => _kapyAiSwitch(context, phone: phone),
        OnboardingStep.checkIn => _checkInTime(context, phone: phone),
        OnboardingStep.pro => _plans(context, phone: phone),
        OnboardingStep.done
            when AppPlatform.isDesktop &&
                (widget.integration?.loginItemSupported ?? false) =>
          _opensAtLogin(context, widget.integration!),
        _ => null,
      };

  // ------------------------------------------------------------------ done

  /// One line that Kapy Notes opens with the computer, so reminders come,
  /// with the switch that changes it beside it (KAP-1049).
  Widget _opensAtLogin(BuildContext context, DesktopIntegration integration) {
    final p = context.palette;
    return ListenableBuilder(
      listenable: integration,
      builder: (context, _) {
        final on = integration.loginItemEnabled;
        // As wide as its one line, up to the column's width.
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: IntrinsicWidth(
            child: Material(
              color: p.cardBackground,
              borderRadius: BorderRadius.circular(AppRadii.group),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const ValueKey('onboarding-login-item'),
                onTap: () => unawaited(integration.setLoginItemEnabled(!on)),
                child: Semantics(
                  toggled: on,
                  label: opensAtLoginWords,
                  excludeSemantics: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            opensAtLoginWords,
                            style: TextRole.row.inColor(
                              p.textPrimary,
                              line: 18,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SettingsSwitch(value: on),
                      ],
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

  // ---------------------------------------------------------------- kapyAi

  Widget _kapyAiSwitch(BuildContext context, {required bool phone}) {
    final p = context.palette;
    final ai = widget.kapyAi!;
    final device = ai.device;
    // When nothing here can answer, the line Settings shows for that case,
    // so the switch never promises answers that will not come.
    final line =
        device.note ??
        (device.status == DeviceModelStatus.unavailable &&
                !ai.isPro &&
                ai.accounts.isEmpty
            ? 'No model on this device. Kapy AI Cloud on Pro still answers, '
                  'and so does a key you add'
            : 'Turn it off any time in Settings');
    return SizedBox(
      width: phone ? double.infinity : 320,
      child: Material(
        color: p.cardBackground,
        borderRadius: BorderRadius.circular(phone ? 14 : AppRadii.group),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('onboarding-kapy-ai'),
          onTap: () {
            ai.enabled = !ai.enabled;
            Haptics.switched();
          },
          child: Semantics(
            toggled: ai.enabled,
            label: 'Kapy AI',
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: phone ? 16 : 14,
                vertical: phone ? 14 : 12,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Kapy AI',
                          style: TextRole.row.inColor(
                            p.textPrimary,
                            line: phone ? 20 : 18,
                            touch: phone,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          line,
                          style: TextRole.secondary.inColor(
                            p.textSecondary,
                            line: phone ? 18 : 16,
                            touch: phone,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  ExcludeSemantics(child: SettingsSwitch(value: ai.enabled)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // --------------------------------------------------------------- checkIn

  /// The time the question comes at, which opens the list of times.
  Widget _checkInTime(BuildContext context, {required bool phone}) {
    final p = context.palette;
    final checkIn = widget.prefs.checkIn;
    final words = TextRole.row.inColor(
      p.textPrimary,
      line: phone ? 20 : 18,
      touch: phone,
    );
    return SizedBox(
      width: phone ? double.infinity : 320,
      child: Material(
        color: p.cardBackground,
        borderRadius: BorderRadius.circular(phone ? 14 : AppRadii.group),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('onboarding-check-in-time'),
          onTap: () => unawaited(_chooseCheckInTime()),
          child: Semantics(
            button: true,
            label: 'Ask at ${checkInClock(checkIn.minute)}',
            excludeSemantics: true,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: phone ? 16 : 14,
                vertical: phone ? 14 : 12,
              ),
              child: Row(
                children: [
                  Expanded(child: Text('Ask at', style: words)),
                  Text(
                    checkInClock(checkIn.minute),
                    style: TextRole.row.inColor(
                      p.textSecondary,
                      weight: AppWeight.regular,
                      line: phone ? 20 : 18,
                      tabular: true,
                      touch: phone,
                    ),
                  ),
                  const SizedBox(width: 6),
                  KapyIcon(
                    KapyIcons.chevronRightRounded,
                    size: phone ? 20 : 16,
                    color: p.textTertiary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _chooseCheckInTime() async {
    final checkIn = widget.prefs.checkIn;
    final chosen = await pickCheckInTime(context, selected: checkIn.minute);
    if (chosen != null) checkIn.minute = chosen;
  }

  /// Ask me each day: the question is on, then the system asks whether
  /// Kapy Notes may notify, once, and only now that the person said yes.
  /// Whatever they answer there, the steps go on; Settings says what a no
  /// means.
  Future<void> _askEachDay() async {
    widget.prefs.checkIn.isOn = true;
    final reminders = ReminderScope.maybeOf(context)?.reminders;
    if (reminders != null) await reminders.askPermission();
    if (mounted) _next();
  }

  // ------------------------------------------------------------------- pro

  Widget _plans(BuildContext context, {required bool phone}) {
    final p = context.palette;
    final billing = _billing!;
    final web = billing.usesWebCheckout;
    final offer = billing.offerFor(Sku.proLifetime);
    final webPrice = billing.webPrice;
    final price = web
        ? webPrice == null
              ? 'Price shown at checkout'
              : '${webPrice.label} once'
        : offer != null
        ? '${offer.price} once'
        : billing.offersFailed
        ? 'Price unavailable'
        : 'Checking the price…';
    final small = TextRole.meta.inColor(p.textTertiary, touch: phone);
    Widget link(String label, VoidCallback onPressed, {Key? key}) => TextButton(
      key: key,
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: p.textTertiary,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(0, 28),
        textStyle: small,
      ),
      child: Text(label),
    );
    final cards = [
      _PlanCard(
        name: 'Free',
        // Named in the same currency as the web price beside it.
        price: web && webPrice != null
            ? WebPrice(amount: 0, currency: webPrice.currency).label
            : r'$0',
        points: [
          'Up to $_freeNoteLimit notes',
          'Every writing and calculation feature',
          'No account needed',
        ],
        phone: phone,
      ),
      _PlanCard(
        name: 'Pro Lifetime',
        price: price,
        points: const [
          'Unlimited notes, sync and sharing',
          'Encrypted storage',
          'Monthly transcription',
          'Kapy AI Cloud',
        ],
        phone: phone,
      ),
    ];
    return SizedBox(
      width: phone ? double.infinity : 448,
      child: Column(
        children: [
          if (phone)
            for (final card in cards) ...[
              card,
              if (card != cards.last) const SizedBox(height: 10),
            ]
          else
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: cards.first),
                  const SizedBox(width: 12),
                  Expanded(child: cards.last),
                ],
              ),
            ),
          const SizedBox(height: 14),
          Text(
            phone
                ? 'Paid once. Not a subscription.'
                : 'Paid once, not a subscription. Payment opens in your browser'
                      '${billing.isSignedIn ? '.' : ', and you’ll sign in first.'}',
            textAlign: TextAlign.center,
            style: small,
          ),
          if (billing.newAccountTrialDays case final days?) ...[
            const SizedBox(height: 4),
            Text(
              newAccountTrialLine(days),
              key: const ValueKey('onboarding-trial-offer'),
              textAlign: TextAlign.center,
              style: small,
            ),
          ],
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              if (billing.newAccountTrialDays != null && _account != null)
                link(
                  'Sign in',
                  _signInFromPro,
                  key: const ValueKey('onboarding-pro-sign-in'),
                ),
              if (billing.canRestorePurchases)
                link(
                  'Restore purchases',
                  _restore,
                  key: const ValueKey('onboarding-restore'),
                ),
              link(
                'Terms',
                () => unawaitedLaunch('https://kapynotes.com/terms'),
              ),
              link(
                'Privacy',
                () => unawaitedLaunch('https://kapynotes.com/privacy'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Sign in, and back to Pro after it: with a new account's trial running
  /// by then, the step says so.
  void _signInFromPro() => setState(() {
    _proAfterSignIn = true;
    _way = _Way.choice;
  });

  Future<void> _buyPro() async {
    final billing = _billing!;
    if (billing.usesWebCheckout && !billing.isSignedIn) return _signInFromPro();
    final outcome = await billing.buy(Sku.proLifetime);
    if (!mounted) return;
    switch (outcome) {
      case PurchaseCompleted():
        Toast.show(context, 'Pro Lifetime is yours. Thank you.');
        _next();
      case PurchaseFailed(:final message):
        Toast.show(context, message, isError: true);
      case PurchaseCancelled() || PurchasePending() || PurchaseOpened():
        break;
    }
  }

  Future<void> _restore() async {
    final result = await _billing!.restore();
    if (!mounted) return;
    switch (result) {
      case RestoreResult.restored:
        Toast.show(context, 'Pro Lifetime restored');
        _next();
      case RestoreResult.nothingFound:
        Toast.show(context, 'There’s no Pro Lifetime to restore.');
      case RestoreResult.belongsToAnotherAccount:
        Toast.show(
          context,
          'That Pro Lifetime belongs to another Kapy Notes account.',
          isError: true,
        );
      case RestoreResult.failed:
        Toast.show(
          context,
          'Your purchases could not be checked. Try again.',
          isError: true,
        );
    }
  }

  // --------------------------------------------------------------- sign in

  /// The sign-in page: the same panel Settings shows, under Back. On a
  /// computer it sits in the first-run window beside its picture. Signed
  /// in, it goes on to Settings' own steps for what the account still
  /// needs, with Later instead of Back.
  Widget _signInPage(BuildContext context, {required bool window}) {
    final p = context.palette;
    final Widget panel = _settingUp
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SyncPane(account: _account!, firstRun: true),
              SizedBox(height: window ? 12 : 16),
              Center(
                child: TextButton(
                  key: const ValueKey('sign-in-later'),
                  onPressed: _leaveSignIn,
                  style: TextButton.styleFrom(
                    foregroundColor: p.textSecondary,
                    minimumSize: Size(0, window ? 32 : 44),
                  ),
                  child: const Text('Later'),
                ),
              ),
            ],
          )
        : SignInPanel(
            key: _signIn,
            account: _account!,
            title: 'Your notes, everywhere',
            // The account's own answer, as the Pro sheet reads it: once plans
            // apply here and this device's trial is over, sync is part of Pro.
            line: _account?.planTerms?.limitApplies ?? false
                ? switch (_account?.planTerms?.devicePlaces) {
                    null => 'Sign in to use Pro on all your devices.',
                    final devices =>
                      'Sign in to use Pro on up to $devices devices.',
                  }
                : 'Sign in to keep your notes on your phone and computer, and to '
                      'share them.',
            onDevice: _account?.links == null ? null : _withDevice,
          );
    if (window) {
      return OnboardingWindow(
        visual: const FittedBox(
          fit: BoxFit.scaleDown,
          child: OnboardingVisual(art: OnboardingArt.everywhere),
        ),
        child: Column(
          children: [
            SizedBox(
              height: 28,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _settingUp
                    ? null
                    : LinkBackButton(onPressed: _back, phone: false),
              ),
            ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: SizedBox(width: 360, child: panel),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Material(
      color: p.sidebarBackground,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: _settingUp
                    ? const SizedBox(height: 44)
                    : LinkBackButton(onPressed: _back, phone: true),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                child: panel,
              ),
            ),
            // This page has no scaffold, so it keeps clear of the keyboard
            // itself: the code field can then be scrolled to.
            SizedBox(height: MediaQuery.viewInsetsOf(context).bottom),
          ],
        ),
      ),
    );
  }

  // --------------------------------------------------------------- actions

  Widget _actions(BuildContext context, {required bool phone}) {
    final p = context.palette;
    final height = phone ? 50.0 : 36.0;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(phone ? 14 : AppRadii.control),
    );
    final label = TextRole.row.inColor(p.onAccent, line: 20, touch: phone);
    // Larger text: buttons grow to hold their words, which wrap centred.
    final align = textEnlarged(context) ? TextAlign.center : null;
    Widget primary(String text, VoidCallback? onPressed) => SizedBox(
      width: phone ? double.infinity : null,
      child: AtLeastHeight(
        height: height,
        child: FilledButton(
          key: const ValueKey('onboarding-primary'),
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: p.accentFill,
            foregroundColor: p.onAccent,
            shape: shape,
            padding: const EdgeInsets.symmetric(horizontal: 22),
            textStyle: label,
          ),
          child: Text(text, textAlign: align),
        ),
      ),
    );
    Widget quiet(String text, VoidCallback? onPressed, {Key? key}) =>
        AtLeastHeight(
          height: phone ? 44 : 32,
          child: TextButton(
            key: key,
            onPressed: onPressed,
            style: TextButton.styleFrom(
              foregroundColor: p.textSecondary,
              textStyle: label.copyWith(color: p.textSecondary),
            ),
            child: Text(text, textAlign: align),
          ),
        );
    final across = phone
        ? CrossAxisAlignment.stretch
        : CrossAxisAlignment.center;
    // Every step keeps room under its main button for a second one, so the
    // main button is in one place throughout and a second tap there never
    // lands on Not now.
    Widget stack(Widget first, [Widget? second, double? gap]) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: across,
      children: [
        if (second == null)
          first
        else
          SizedBox(width: phone ? null : 320, child: first),
        if (second == null)
          SizedBox(height: (phone ? 10 : 8) + height)
        else
          AtLeastHeight(
            height: (phone ? 10 : 8) + height,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: across,
              children: [
                SizedBox(height: gap ?? (phone ? 4 : 6)),
                second,
              ],
            ),
          ),
      ],
    );

    switch (_step) {
      case OnboardingStep.welcome:
        if (!_offerSignIn || _account == null) {
          return stack(primary('Get started', _next));
        }
        return stack(
          primary('Get started', _next),
          SizedBox(
            width: phone ? null : 320,
            child: AtLeastHeight(
              height: height,
              child: FilledButton(
                key: const ValueKey('onboarding-sign-in'),
                onPressed: _haveAccount,
                style: FilledButton.styleFrom(
                  backgroundColor: p.controlBackground,
                  foregroundColor: p.textPrimary,
                  shape: shape,
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  textStyle: label.copyWith(color: p.textPrimary),
                ),
                child: Text('Sign in', textAlign: align),
              ),
            ),
          ),
          phone ? 10 : 8,
        );
      case OnboardingStep.appearance || OnboardingStep.kapyAi:
        return stack(primary('Continue', _next));
      case OnboardingStep.import:
        return stack(
          primary('Choose an app…', () => unawaited(_import())),
          quiet('Not now', _next, key: const ValueKey('onboarding-not-now')),
        );
      // Played again with the question on, the time is all there is to
      // change.
      case OnboardingStep.checkIn when widget.prefs.checkIn.isOn:
        return stack(primary('Continue', _next));
      case OnboardingStep.checkIn:
        return stack(
          primary('Ask me each day', () => unawaited(_askEachDay())),
          quiet('Not now', _next, key: const ValueKey('onboarding-not-now')),
        );
      case OnboardingStep.pro:
        final billing = _billing!;
        final busy = billing.activity != BillingActivity.idle;
        final ready =
            billing.usesWebCheckout ||
            billing.offerFor(Sku.proLifetime) != null;
        final buyLabel = switch (billing.activity) {
          BillingActivity.buying =>
            billing.usesWebCheckout ? 'Opening checkout…' : 'Waiting…',
          BillingActivity.confirming => 'Adding Pro…',
          BillingActivity.restoring => 'Checking…',
          BillingActivity.idle => 'Get Pro Lifetime',
        };
        Widget half(Widget child) =>
            phone ? Expanded(child: child) : SizedBox(width: 155, child: child);
        final notNow = FilledButton(
          key: const ValueKey('onboarding-not-now'),
          onPressed: _next,
          style: FilledButton.styleFrom(
            backgroundColor: p.controlBackground,
            foregroundColor: p.textPrimary,
            shape: shape,
            textStyle: label.copyWith(color: p.textPrimary),
          ),
          child: Text(
            'Not now',
            textAlign: textEnlarged(context) ? TextAlign.center : null,
          ),
        );
        final buy = FilledButton(
          key: const ValueKey('onboarding-buy'),
          onPressed: busy || !ready ? null : _buyPro,
          style: FilledButton.styleFrom(
            backgroundColor: p.accentFill,
            foregroundColor: p.onAccent,
            shape: shape,
            textStyle: label,
          ),
          child: Text(
            buyLabel,
            textAlign: textEnlarged(context) ? TextAlign.center : null,
          ),
        );
        return LayoutBuilder(
          builder: (context, constraints) {
            final inset = filledButtonPadding(context);
            final room =
                (phone ? (constraints.maxWidth - 10) / 2 : 155) -
                inset.horizontal;
            final side =
                textWidth(context, 'Not now', label) <= room &&
                textWidth(context, buyLabel, label) <= room &&
                lineHeight(context, label) <= height - inset.vertical;
            if (side) {
              // The pair has no second button to keep room for, so it sits at
              // the foot and leaves the room to the plans, the trial and Terms
              // above.
              return Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  half(SizedBox(height: height, child: notNow)),
                  const SizedBox(width: 10),
                  half(SizedBox(height: height, child: buy)),
                ],
              );
            }
            // Too large to share a line: one above the other, buying first,
            // each as tall as its words need.
            Widget grown(Widget button) => ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: button,
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: phone
                  ? CrossAxisAlignment.stretch
                  : CrossAxisAlignment.center,
              spacing: phone ? 10 : 8,
              children: [
                SizedBox(width: phone ? null : 320, child: grown(buy)),
                SizedBox(width: phone ? null : 320, child: grown(notNow)),
              ],
            );
          },
        );
      case OnboardingStep.done:
        return stack(primary('Start writing', _finish));
    }
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.name,
    required this.price,
    required this.points,
    required this.phone,
  });

  final String name;
  final String price;
  final List<String> points;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final title = chromeStyle(
      size: phone ? 16 : 14,
      line: phone ? 20 : 18,
      weight: 600,
      color: p.textPrimary,
    );
    final detail = TextRole.secondary.inColor(p.textSecondary, touch: phone);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: phone ? 14 : 16),
      decoration: BoxDecoration(
        color: p.cardBackground,
        borderRadius: BorderRadius.circular(phone ? 14 : 10),
        border: Border.all(color: p.pageBorder, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (phone)
            // The price goes under the name once the two can't share a line
            // without breaking a word.
            LayoutBuilder(
              builder: (context, constraints) {
                final cost = Text(
                  price,
                  key: ValueKey('onboarding-price-$name'),
                  style: ladder(title, AppWeight.medium),
                );
                if (textWidth(context, name, title, words: true) +
                        textWidth(
                          context,
                          price,
                          ladder(title, AppWeight.medium),
                        ) <=
                    constraints.maxWidth) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(child: Text(name, style: title)),
                      cost,
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: title),
                    const SizedBox(height: 2),
                    cost,
                  ],
                );
              },
            )
          else ...[
            Text(name, style: title),
            const SizedBox(height: 2),
            Text(price, key: ValueKey('onboarding-price-$name'), style: detail),
          ],
          SizedBox(height: phone ? 6 : 10),
          if (phone)
            WholeWordText(points.join(' · '), style: detail)
          else
            for (final point in points)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: KapyIcon(
                        KapyIcons.checkRounded,
                        size: 14,
                        color: p.accentText,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(child: Text(point, style: detail)),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

/// A phone's picture over its words: the words take the height they need,
/// and the picture what is left of [full], down to [least], and none below
/// it. The words centre in the room under the picture, as a step's do.
class _PictureGivesWay extends MultiChildLayoutDelegate {
  _PictureGivesWay(this.full, {required this.least});

  final double full;
  final double least;

  @override
  void performLayout(Size size) {
    final words = layoutChild(
      #words,
      BoxConstraints(
        minWidth: size.width,
        maxWidth: size.width,
        maxHeight: size.height,
      ),
    );
    final room = size.height - words.height;
    final picture = room < least ? 0.0 : math.min(full, room);
    layoutChild(#picture, BoxConstraints.tight(Size(size.width, picture)));
    positionChild(#picture, Offset.zero);
    positionChild(#words, Offset(0, picture + (room - picture) / 2));
  }

  @override
  bool shouldRelayout(_PictureGivesWay old) =>
      full != old.full || least != old.least;
}
