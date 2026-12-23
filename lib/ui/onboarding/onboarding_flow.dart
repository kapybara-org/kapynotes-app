import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../billing/billing.dart';
import '../../billing/entitlements.dart';
import '../../billing/plan_terms.dart';
import '../../billing/purchase_store.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../data/layout_prefs.dart';
import '../../data/folders.dart';
import '../../data/local_store.dart';
import '../../data/note_days.dart';
import '../../data/notes_store.dart';
import '../../data/onboarding.dart';
import '../../data/tags.dart';
import '../../sync/account.dart' show Account, AccountState, ProviderSignIn;
import '../../sync/auth_api.dart' show SignInProvider;
import '../account/provider_buttons.dart';
import '../kapy_ai/kapy_ai_parts.dart' show kapyDeviceWord;
import '../safety_dialogs.dart' show unawaitedLaunch;
import '../settings_rows.dart' show SettingsSwitch;
import '../editor/editor_context_menu.dart' show kapyTextFieldMenu;
import '../import/import_notes.dart' show showImportNotes;
import '../theme_cards.dart';
import '../link/link_join.dart';
import '../link/link_parts.dart';
import '../../sync/link_flow.dart' show JoiningLink;
import 'onboarding_art.dart';

/// The first-run steps, in order. Each is left out where it has nothing to
/// offer: no account in a build without sync, no Kapy AI where it is not
/// built, no Pro where nothing can be bought or it is already owned.
enum OnboardingStep { welcome, account, appearance, import, kapyAi, pro, done }

/// Shows the first-run steps over the app: a window on a desktop, full-screen
/// pages on a phone. Returns when they are done or skipped. With [replay],
/// they are played again from Settings, every step there is.
Future<void> showOnboarding(
  BuildContext context, {
  required LayoutPrefs prefs,
  required Future<bool> Function(BuildContext context) onImport,
  Account? account,
  KapyAi? kapyAi,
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
    this.days,
    required this.child,
    this.account,
    this.kapyAi,
    this.held = false,
  });

  final LocalStore store;
  final LayoutPrefs prefs;
  final NotesStore notes;
  final FolderStore? folders;
  final TagStore? tags;
  final NoteDayStore? days;
  final Account? account;
  final KapyAi? kapyAi;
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
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await showOnboarding(
        context,
        prefs: widget.prefs,
        account: widget.account,
        kapyAi: widget.kapyAi,
        onImport: (context) => showImportNotes(
          context,
          notes: widget.notes,
          folders: widget.folders,
          tags: widget.tags,
          days: widget.days,
          account: widget.account,
        ),
      );
      onboarding.markSetupDone();
    });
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
    this.replay = false,
  });

  final LayoutPrefs prefs;
  final Account? account;
  final KapyAi? kapyAi;
  final Future<bool> Function(BuildContext context) onImport;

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

enum _SignIn { password, email, code }

/// Sign in on the first step: the choice of how, then linking with the
/// other device.
enum _Way { choice, device }

class _OnboardingFlowState extends State<OnboardingFlow> {
  OnboardingStep _step = OnboardingStep.welcome;
  bool _forward = true;

  /// Signed in to an account that already existed: the short version, which
  /// leaves out what that account has already answered.
  bool _returning = false;

  /// Desktop Pro buys on the web as an account, so a press there while signed
  /// out goes to the sign-in step and comes straight back after it.
  bool _proAfterSignIn = false;

  /// Whether the steps go through signing in. Get started goes on without
  /// an account; Sign in, or Pro paid on the web, leads there.
  bool _toAccount = false;

  /// Where Sign in on the first step has led, or null on the steps.
  _Way? _way;

  /// The email form was reached from the choice, so Back returns there.
  bool _emailFromChoice = false;
  JoiningLink? _joining;

  /// Signed in by linking: All set already said what Welcome back would,
  /// and Make it yours is left out once settings came across.
  bool _linked = false;
  bool _settingsCame = false;

  /// Whether the account was signed out when the steps began. A device signed
  /// in already has nothing to sign in to.
  late final bool _offerSignIn;
  AccountState? _seen;

  _SignIn _signIn = _SignIn.password;
  bool _busy = false;
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();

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
  }

  @override
  void dispose() {
    _account?.removeListener(_onAccount);
    _billing?.removeListener(_refresh);
    widget.kapyAi?.removeListener(_refresh);
    _email.dispose();
    _code.dispose();
    _password.dispose();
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
      if (_offerSignIn && !_linked && _toAccount) OnboardingStep.account,
      if (!_settingsCame) OnboardingStep.appearance,
      if (!_returning) OnboardingStep.import,
      if (!_returning && widget.kapyAi != null) OnboardingStep.kapyAi,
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
    final signedIn =
        (was == AccountState.signedOut || was == AccountState.restoring) &&
        state != AccountState.signedOut &&
        state != AccountState.restoring;
    if (!signedIn || !mounted) return _refresh();
    _emailFromChoice = false;
    // A new account still has to choose its name; any other state belongs
    // to an account that was there before this device. Steps already
    // passed keep the list they were passed with, so a restore that lands
    // late never pulls the current step out from under the person.
    final passed =
        _step != OnboardingStep.welcome && _step != OnboardingStep.account;
    if (!passed) _returning = state != AccountState.needsProfile;
    if (_step != OnboardingStep.account) return _refresh();
    if (_proAfterSignIn && _steps.contains(OnboardingStep.pro)) {
      _proAfterSignIn = false;
      return _go(OnboardingStep.pro, forward: true);
    }
    _next();
  }

  void _go(OnboardingStep step, {required bool forward}) {
    setState(() {
      _forward = forward;
      _step = step;
    });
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
    if (at + 1 >= steps.length) return widget.onFinish();
    _go(steps[at + 1], forward: true);
  }

  void _back() {
    if (_way != null) {
      return setState(() => _way = _way == _Way.device ? _Way.choice : null);
    }
    if (_step == OnboardingStep.account && !_signedIn) {
      _toAccount = false;
      if (_proAfterSignIn) {
        _proAfterSignIn = false;
        return _go(OnboardingStep.pro, forward: true);
      }
      if (_emailFromChoice) {
        _emailFromChoice = false;
        _go(OnboardingStep.welcome, forward: false);
        return setState(() => _way = _Way.choice);
      }
      return _go(OnboardingStep.welcome, forward: false);
    }
    final steps = _steps;
    final at = steps.indexOf(_step);
    if (at > 0) _go(steps[at - 1], forward: false);
  }

  bool get _hasBack => _way != null || _steps.indexOf(_step) > 0;

  /// Esc leaves the steps, except along Sign in on the first step, where it
  /// goes back.
  void _escape() =>
      _way != null || _emailFromChoice ? _back() : widget.onFinish();

  bool get _canLink => _account?.links != null;

  /// Google and Apple, where the server takes them and this build can run
  /// them.
  List<SignInProvider> get _providers =>
      _account?.signInProviders ?? const [];

  void _haveAccount() {
    if (_canLink || _providers.isNotEmpty) {
      return setState(() => _way = _Way.choice);
    }
    _toAccount = true;
    _go(OnboardingStep.account, forward: true);
  }

  void _withDevice() => setState(() {
    _joining = _account!.links!.joining();
    _way = _Way.device;
  });

  void _withEmail() {
    setState(() {
      _way = null;
      _emailFromChoice = true;
      _toAccount = true;
    });
    _go(OnboardingStep.account, forward: true);
  }

  /// Google or Apple, from the choice or above the email form. Signed in,
  /// the steps go on as after an emailed code; an address that already has
  /// an account goes to the code the server emailed; closing their page
  /// leaves everything as it was.
  Future<void> _withProvider(SignInProvider provider) async {
    final account = _account!;
    final fromChoice = _way == _Way.choice;
    setState(() => _busy = true);
    final ProviderSignIn outcome;
    try {
      outcome = await account.signInWith(provider);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    switch (outcome) {
      case ProviderSignIn.signedIn when fromChoice:
        setState(() {
          _way = null;
          _toAccount = true;
          _step = OnboardingStep.account;
        });
        _next();
      case ProviderSignIn.signedIn:
        // _onAccount has gone on already.
        break;
      case ProviderSignIn.confirmEmail:
        final confirm = account.providerConfirm;
        if (confirm == null) return;
        _email.text = confirm.email;
        setState(() {
          _signIn = _SignIn.code;
          _code.clear();
          if (fromChoice) {
            _way = null;
            _emailFromChoice = true;
            _toAccount = true;
          }
        });
        if (fromChoice) _go(OnboardingStep.account, forward: true);
      case ProviderSignIn.failed when fromChoice:
        final error = account.lastError;
        if (error != null) Toast.show(context, error, isError: true);
      case ProviderSignIn.failed || ProviderSignIn.cancelled:
        break;
    }
  }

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
        _hasBack ? _back() : widget.onFinish();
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
                    _Way.choice => _choice(context, window: window),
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
      OnboardingStep.account ||
      OnboardingStep.appearance ||
      OnboardingStep.kapyAi => 280.0,
      _ when _step == OnboardingStep.done && _returning => 280.0,
      _ => 330.0,
    };
    return Material(
      color: p.sidebarBackground,
      child: SafeArea(
        child: Column(
          children: [
            _top(context, reduce, phone: true),
            Expanded(
              child: _switcher(
                reduce,
                Column(
                  children: [
                    Flexible(
                      flex: 0,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: visualHeight),
                          child: Container(
                            height: visualHeight,
                            decoration: BoxDecoration(
                              color: onboardingPanel(p, dark),
                              borderRadius: BorderRadius.circular(24),
                            ),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.all(16),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: OnboardingVisual(art: _art),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
                          child: _words(context, phone: true),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: _actions(context, phone: true),
                    ),
                  ],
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
                  onPressed: widget.onFinish,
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
    OnboardingStep.account => OnboardingArt.everywhere,
    OnboardingStep.appearance => OnboardingArt.appearance,
    OnboardingStep.import => OnboardingArt.import,
    OnboardingStep.kapyAi => OnboardingArt.kapyAi,
    OnboardingStep.pro => OnboardingArt.pro,
    OnboardingStep.done =>
      _returning ? OnboardingArt.welcomeBack : OnboardingArt.done,
  };

  int get _freeNoteLimit =>
      _account?.planTerms?.freeNoteLimit ?? PlanTerms.defaultFreeNoteLimit;

  bool get _signedIn {
    final state = _account?.state;
    return state != null &&
        state != AccountState.signedOut &&
        state != AccountState.restoring;
  }

  (String, String) get _copy => switch (_step) {
    OnboardingStep.welcome => (
      'Welcome to Kapy Notes',
      'Write anything you like. Lines with numbers work themselves out as '
          'you type.',
    ),
    OnboardingStep.account when _signedIn => (
      'You’re signed in',
      'Your notes are kept on every device you sign in on.',
    ),
    OnboardingStep.account => (
      'Your notes, everywhere',
      // The account's own answer, as the Pro sheet reads it: once plans
      // apply here and this device's trial is over, sync is part of Pro.
      _account?.planTerms?.limitApplies ?? false
          ? 'Sign in to use Pro on all your devices.'
          : 'Sign in to keep your notes on your phone and computer, and to '
                'share them. You can always do this later in Settings.',
    ),
    OnboardingStep.appearance => (
      'Make it yours',
      'Choose how Kapy Notes looks. You can change it any time in Settings.',
    ),
    OnboardingStep.import => (
      'Bring your notes',
      'Bring in notes from ${onboardingImportApps.take(3).map((app) => app.label).join(', ')} '
          'and more, with their folders and tags.',
    ),
    OnboardingStep.kapyAi => (
      'Ask your notes',
      'Ask a question and Kapy AI answers from what you’ve written. It’s '
          'optional, and hidden notes are never used.',
    ),
    OnboardingStep.pro => (
      'Write without limits',
      'Free has everything for writing and calculating, for up to '
          '$_freeNoteLimit notes. Pro is paid once and has no limit.',
    ),
    OnboardingStep.done when _returning => (
      'Welcome back',
      'Your notes are on their way to this $kapyDeviceWord. They’ll appear '
          'as they arrive.',
    ),
    OnboardingStep.done when widget.replay => (
      'You’re all set',
      'You can change any of this in Settings.',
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
            style: chromeStyle(
              size: phone ? 16 : 14,
              line: phone ? 23 : 21,
              weight: 400,
              color: p.textSecondary,
            ),
          ),
        ),
        if (extra != null) ...[SizedBox(height: phone ? 20 : 24), extra],
      ],
    );
  }

  Widget? _extra(BuildContext context, {required bool phone}) =>
      switch (_step) {
        OnboardingStep.account when !_signedIn => _signInFields(
          context,
          phone: phone,
        ),
        OnboardingStep.appearance => ListenableBuilder(
          listenable: Listenable.merge([
            widget.prefs.appearanceListenable,
            widget.prefs.themeListenable,
          ]),
          builder: (context, _) => Column(
            children: [
              AppearanceModes(
                theme: widget.prefs.theme,
                selected: widget.prefs.appearance,
                onSelected: (mode) => widget.prefs.appearance = mode,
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
        OnboardingStep.pro => _plans(context, phone: phone),
        _ => null,
      };

  // --------------------------------------------------------------- account

  Widget _signInFields(BuildContext context, {required bool phone}) {
    final p = context.palette;
    final error = _account?.lastError;
    Widget field(
      TextEditingController controller,
      String hint, {
      Key? key,
      bool obscure = false,
      TextInputType? keyboard,
      List<String>? autofill,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        key: key,
        controller: controller,
        autofillHints: autofill,
        contextMenuBuilder: kapyTextFieldMenu,
        obscureText: obscure,
        keyboardType: keyboard,
        autocorrect: false,
        enabled: !_busy,
        onSubmitted: (_) => _signInPrimary(),
        style: chromeStyle(
          size: phone ? 16 : 14,
          line: 20,
          weight: 400,
          color: p.textPrimary,
        ),
        decoration: InputDecoration(
          hintText: hint,
          isDense: true,
          filled: true,
          fillColor: p.cardBackground,
          contentPadding: EdgeInsets.symmetric(
            horizontal: 14,
            vertical: phone ? 15 : 9,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(phone ? 14 : AppRadii.control),
            borderSide: BorderSide(color: p.separator, width: 0.5),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(phone ? 14 : AppRadii.control),
            borderSide: BorderSide(color: p.separator, width: 0.5),
          ),
        ),
      ),
    );
    final quiet = switch (_signIn) {
      _SignIn.email => (
        'Sign in with your password',
        () => _moveSignIn(_SignIn.password),
      ),
      // Accounts are made by code, so a newcomer is told that's the way in.
      _SignIn.password => (
        'New here, or no password? Email me a code',
        () => _moveSignIn(_SignIn.email),
      ),
      _SignIn.code => ('Send another', _sendCode),
    };
    final confirm = _account?.providerConfirm;
    // Reached by choosing email, the form is the email form alone.
    final providers = _signIn == _SignIn.code || _emailFromChoice
        ? const <SignInProvider>[]
        : _providers;
    return SizedBox(
      width: phone ? double.infinity : 320,
      // Saved only on a sign-in that worked: leaving the form offers nothing.
      child: AutofillGroup(
        onDisposeAction: AutofillContextAction.cancel,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (providers.isNotEmpty) ...[
              ProviderButtons(
                providers: providers,
                phone: phone,
                onPressed: _busy
                    ? null
                    : (provider) => unawaited(_withProvider(provider)),
              ),
              OrDivider(phone: phone),
            ],
            if (_signIn == _SignIn.code)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  confirm != null
                      ? 'This email already has a Kapy Notes account. Enter '
                            'the code we sent to ${confirm.email} to add '
                            '${confirm.provider.label} to it.'
                      : 'Enter the 6-digit code sent to ${_email.text.trim()}.',
                  textAlign: TextAlign.center,
                  style: chromeStyle(
                    size: phone ? 14 : 12,
                    line: 18,
                    weight: 400,
                    color: p.textSecondary,
                  ),
                ),
              ),
            if (_signIn != _SignIn.code)
              field(
                _email,
                'Email',
                key: const ValueKey('onboarding-email'),
                keyboard: TextInputType.emailAddress,
                autofill: const [AutofillHints.email, AutofillHints.username],
              ),
            if (_signIn == _SignIn.password)
              field(
                _password,
                'Password',
                key: const ValueKey('onboarding-password'),
                obscure: true,
                autofill: const [AutofillHints.password],
              ),
            if (_signIn == _SignIn.code)
              field(
                _code,
                '6-digit code',
                key: const ValueKey('onboarding-code'),
                keyboard: TextInputType.number,
                autofill: const [AutofillHints.oneTimeCode],
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  error,
                  textAlign: TextAlign.center,
                  style: chromeStyle(
                    size: phone ? 14 : 12,
                    line: 18,
                    weight: 400,
                    color: p.textSecondary,
                  ),
                ),
              ),
            Align(
              child: TextButton(
                onPressed: _busy ? null : quiet.$2,
                style: TextButton.styleFrom(foregroundColor: p.textSecondary),
                child: Text(quiet.$1, textAlign: TextAlign.center),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _moveSignIn(_SignIn to) {
    // Leaving the code a Google or Apple sign-in asked for lets it go.
    if (to != _SignIn.code) _account?.dropProviderConfirm();
    setState(() {
      _signIn = to;
      _code.clear();
    });
  }

  Future<void> _busyWith(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCode() => _busyWith(() async {
    if (await _account!.sendCode(_email.text.trim()) && mounted) {
      _moveSignIn(_SignIn.code);
    }
  });

  void _signInPrimary() {
    if (_busy) return;
    final account = _account!;
    final email = _email.text.trim();
    unawaited(switch (_signIn) {
      _SignIn.email => _sendCode(),
      _SignIn.code => _busyWith(() async {
        await account.signInWithCode(email: email, code: _code.text.trim());
        // Signed in, but Google or Apple couldn't be added after the code.
        final notice = account.takeSignInNotice();
        if (notice != null && mounted) {
          Toast.show(context, notice, isError: true, long: true);
        }
      }),
      _SignIn.password => _busyWith(() async {
        await account.signIn(email: email, password: _password.text);
        // Offers to save the password, or to update a saved one.
        if (account.lastError == null) TextInput.finishAutofillContext();
      }),
    });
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
          onTap: () => ai.enabled = !ai.enabled,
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
                          style: chromeStyle(
                            size: phone ? 16 : 14,
                            line: phone ? 20 : 18,
                            weight: 500,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          line,
                          style: chromeStyle(
                            size: phone ? 14 : 12,
                            line: phone ? 18 : 16,
                            weight: 400,
                            color: p.textSecondary,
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

  // ------------------------------------------------------------------- pro

  Widget _plans(BuildContext context, {required bool phone}) {
    final p = context.palette;
    final billing = _billing!;
    final web = billing.usesWebCheckout;
    final offer = billing.offerFor(Sku.proLifetime);
    final price = web
        ? 'Price shown at checkout'
        : offer != null
        ? '${offer.price} once'
        : billing.offersFailed
        ? 'Price unavailable'
        : 'Checking the price…';
    final small = chromeStyle(
      size: phone ? 13 : 12,
      line: phone ? 18 : 16,
      weight: 400,
      color: p.textTertiary,
    );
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
        price: r'$0',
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
          Wrap(
            alignment: WrapAlignment.center,
            children: [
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

  Future<void> _buyPro() async {
    final billing = _billing!;
    if (billing.usesWebCheckout && !billing.isSignedIn) {
      _proAfterSignIn = true;
      _toAccount = true;
      return _go(OnboardingStep.account, forward: false);
    }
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

  // ---------------------------------------------------------------- choice

  /// "How do you want to sign in?": the other device or email, side by side
  /// on a computer and stacked on a phone, and nothing else but Back.
  Widget _choice(BuildContext context, {required bool window}) {
    final p = context.palette;
    final title = Text(
      'How do you want to sign in?',
      textAlign: window ? TextAlign.center : TextAlign.start,
      style: linkTitleStyle(p),
    );
    final dark = Theme.of(context).brightness == Brightness.dark;
    final iconSize = window ? 20.0 : 22.0;
    Widget glyph(KapyIconData icon) =>
        KapyIcon(icon, size: iconSize, color: p.textSecondary);
    // The ways that were here first, then Google and Apple side by side at
    // the same size.
    final ways = [
      if (_canLink)
        _WayCard(
          key: const ValueKey('sign-in-with-device'),
          icon: glyph(KapyIcons.linkDeviceOutlined),
          title: 'With your other device',
          line: 'The computer or phone you use Kapy Notes on',
          phone: !window,
          onTap: _busy ? null : _withDevice,
        ),
      _WayCard(
        key: const ValueKey('sign-in-with-email'),
        icon: glyph(KapyIcons.mailOutlined),
        title: 'With your email',
        line: 'We’ll email you a code',
        phone: !window,
        onTap: _busy ? null : _withEmail,
      ),
    ];
    final providers = [
      for (final provider in _providers)
        _WayCard(
          key: ValueKey('sign-in-with-${provider.name}'),
          icon: _ProviderGlyph(
            provider,
            size: iconSize,
            color: provider == SignInProvider.apple
                ? (dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000))
                : null,
          ),
          title: 'Continue with ${provider.label}',
          line: provider == SignInProvider.apple
              ? 'Use your Apple Account'
              : 'Use your Google account',
          phone: !window,
          onTap: _busy ? null : () => unawaited(_withProvider(provider)),
        ),
    ];
    Widget row(List<Widget> cards) => cards.length == 1
        ? cards.single
        : IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final card in cards) ...[
                  if (card != cards.first) const SizedBox(width: 10),
                  Expanded(child: card),
                ],
              ],
            ),
          );
    if (window) {
      return OnboardingWindow(
        visual: const FittedBox(
          fit: BoxFit.scaleDown,
          child: OnboardingVisual(art: OnboardingArt.welcome),
        ),
        child: Column(
          children: [
            SizedBox(
              height: 28,
              child: Align(
                alignment: Alignment.centerLeft,
                child: LinkBackButton(onPressed: _back, phone: false),
              ),
            ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      title,
                      const SizedBox(height: 24),
                      row(ways),
                      if (providers.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        row(providers),
                      ],
                    ],
                  ),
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
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: LinkBackButton(onPressed: _back, phone: true),
            ),
            const SizedBox(height: 28),
            Padding(padding: const EdgeInsets.only(left: 4), child: title),
            const SizedBox(height: 20),
            for (final card in [...ways, ...providers]) ...[
              if (card != ways.first) const SizedBox(height: 12),
              card,
            ],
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
    final label = chromeStyle(
      size: phone ? 16 : 14,
      line: 20,
      weight: 500,
      color: p.onAccent,
    );
    Widget primary(String text, VoidCallback? onPressed) => SizedBox(
      height: height,
      width: phone ? double.infinity : null,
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
        child: Text(text),
      ),
    );
    Widget quiet(String text, VoidCallback? onPressed, {Key? key}) => SizedBox(
      height: phone ? 44 : 32,
      child: TextButton(
        key: key,
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: p.textSecondary,
          textStyle: label.copyWith(color: p.textSecondary),
        ),
        child: Text(text),
      ),
    );
    Widget stack(Widget first, [Widget? second]) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: phone
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.center,
      children: [
        if (second == null)
          first
        else
          SizedBox(width: phone ? null : 320, child: first),
        if (second != null) ...[SizedBox(height: phone ? 4 : 6), second],
      ],
    );

    switch (_step) {
      case OnboardingStep.welcome:
        if (!_offerSignIn || _account == null) {
          return stack(primary('Get started', _next));
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: phone
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.center,
          spacing: phone ? 10 : 8,
          children: [
            SizedBox(
              width: phone ? null : 320,
              child: primary('Get started', _next),
            ),
            SizedBox(
              height: height,
              width: phone ? null : 320,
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
                child: const Text('Sign in'),
              ),
            ),
          ],
        );
      case OnboardingStep.account when _signedIn:
        return stack(primary('Continue', _next));
      case OnboardingStep.account:
        return stack(
          SizedBox(
            width: phone ? null : 320,
            child: primary(
              _signIn == _SignIn.email ? 'Email me a code' : 'Sign in',
              _busy ? null : _signInPrimary,
            ),
          ),
        );
      case OnboardingStep.appearance || OnboardingStep.kapyAi:
        return stack(primary('Continue', _next));
      case OnboardingStep.import:
        return stack(
          primary('Choose an app…', () async {
            final finished = await widget.onImport(context);
            if (finished && mounted) _next();
          }),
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
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            half(
              SizedBox(
                height: height,
                child: FilledButton(
                  key: const ValueKey('onboarding-not-now'),
                  onPressed: _next,
                  style: FilledButton.styleFrom(
                    backgroundColor: p.controlBackground,
                    foregroundColor: p.textPrimary,
                    shape: shape,
                    textStyle: label.copyWith(color: p.textPrimary),
                  ),
                  child: const Text('Not now'),
                ),
              ),
            ),
            const SizedBox(width: 10),
            half(
              SizedBox(
                height: height,
                child: FilledButton(
                  key: const ValueKey('onboarding-buy'),
                  onPressed: busy || !ready ? null : _buyPro,
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accentFill,
                    foregroundColor: p.onAccent,
                    shape: shape,
                    textStyle: label,
                  ),
                  child: Text(buyLabel),
                ),
              ),
            ),
          ],
        );
      case OnboardingStep.done:
        return stack(primary('Start writing', widget.onFinish));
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
    final detail = chromeStyle(
      size: phone ? 14 : 12,
      line: phone ? 19 : 16,
      weight: 400,
      color: p.textSecondary,
    );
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
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(child: Text(name, style: title)),
                Text(
                  price,
                  key: ValueKey('onboarding-price-$name'),
                  style: ladder(title, AppWeight.medium),
                ),
              ],
            )
          else ...[
            Text(name, style: title),
            const SizedBox(height: 2),
            Text(price, key: ValueKey('onboarding-price-$name'), style: detail),
          ],
          SizedBox(height: phone ? 6 : 10),
          if (phone)
            Text(points.join(' · '), style: detail)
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

/// Google's or Apple's mark in a card's icon slot, at a grey icon's size.
class _ProviderGlyph extends StatelessWidget {
  const _ProviderGlyph(this.provider, {required this.size, this.color});

  final SignInProvider provider;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    // Apple's file holds the logo with Apple's padding around it, the logo
    // 19 of its 44 points tall: drawn so the logo is an icon's height.
    final file = provider == SignInProvider.apple ? size * 44 / 19 : size;
    return SizedBox.square(
      dimension: size,
      child: OverflowBox(
        maxWidth: file,
        maxHeight: file,
        child: ProviderMark(provider, size: file, color: color),
      ),
    );
  }
}

/// One way to sign in: a grey line icon (or Google's or Apple's mark), a
/// title and one short line.
class _WayCard extends StatelessWidget {
  const _WayCard({
    super.key,
    required this.icon,
    required this.title,
    required this.line,
    required this.phone,
    required this.onTap,
  });

  final Widget icon;
  final String title;
  final String line;
  final bool phone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(phone ? 16 : 12),
      side: BorderSide(color: p.pageBorder, width: 0.5),
    );
    return Material(
      color: p.cardBackground,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.all(phone ? 20 : 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              icon,
              SizedBox(height: phone ? 12 : 10),
              Text(
                title,
                style: chromeStyle(
                  size: phone ? 17 : 15,
                  line: phone ? 22 : 20,
                  weight: AppWeight.medium,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                line,
                style: chromeStyle(
                  size: phone ? 14 : 13,
                  line: phone ? 19 : 18,
                  weight: AppWeight.regular,
                  color: p.textTertiary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
