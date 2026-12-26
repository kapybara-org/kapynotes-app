import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../../billing/billing.dart';
import '../../billing/entitlements.dart';
import '../../billing/purchase_store.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../store_rating_scope.dart';
import '../touch_sheet.dart';
import 'pro_sheet.dart';
import 'talk_time_format.dart';
import 'talk_time_ruler.dart';

/// Where the talk time sheet was opened from. Only voice mode's "Add more
/// talk time" starts a talk once the time has arrived.
enum TalkTimeFrom { usedUp, settings, proPage }

/// Opens the sheet that buys talk time: a sheet on a phone, a dialog on a
/// computer. Any length from half an hour to ten hours, in half-hour steps.
///
/// Returns the account's talk time once a purchase has arrived, and null
/// otherwise: closed, cancelled, still waiting, or nothing on sale. Opens
/// nothing while talk time isn't on sale or nobody is signed in.
///
/// An account that doesn't own Pro is shown what Pro gives instead, and led
/// to it; once Pro arrives the sheet offers the lengths.
Future<TalkTime?> showTalkTimeSheet(
  BuildContext context, {
  required Billing billing,
  required TalkTimeFrom from,
}) async {
  if (!billing.isSignedIn || billing.entitlements?.talkTime == null) {
    return null;
  }
  StoreRatingScope.maybeOf(context)?.holdBack();
  TalkTime? arrived;
  final closedWith = await showSheetOrDialog<TalkTime>(
    context,
    builder: (asSheet) => TalkTimeSheet(
      billing: billing,
      from: from,
      asSheet: asSheet,
      onArrived: (talk) => arrived = talk,
    ),
  );
  return closedWith ?? arrived;
}

enum _Stage { choosing, buying, failed, pending, browser, bought }

/// The talk time sheet itself; open it with [showTalkTimeSheet].
///
/// Choosing a length on the ruler, then buying it: through the store on a
/// phone, in the browser on a computer. A purchase waiting on approval, or
/// on the account hearing about it, says so and turns to Bought by itself
/// when the time arrives.
class TalkTimeSheet extends StatefulWidget {
  const TalkTimeSheet({
    super.key,
    required this.billing,
    required this.from,
    this.asSheet = false,
    this.onArrived,
  });

  final Billing billing;
  final TalkTimeFrom from;
  final bool asSheet;

  /// Called with the account's talk time when a purchase arrives, so the
  /// sheet's opener has it however the sheet is closed.
  final ValueChanged<TalkTime>? onArrived;

  /// The length the sheet opens on the first time.
  static const int firstMinutes = 150;

  /// The line a failed purchase leaves above the button.
  static const didntGoThrough =
      'That didn’t go through, and you weren’t charged. Try again in a moment.';
  static const waitingForApproval =
      'Waiting for the payment to be approved. Your talk time is added as '
      'soon as it is.';
  static const offline = 'You’re offline. Connect to buy talk time.';
  static const priceDidntLoad = 'The price didn’t load.';

  /// From this text size on, the sheet opens full height and the failure
  /// line scrolls with the rest instead of sitting over the button.
  static const double largeTextScale = 1.5;

  @override
  State<TalkTimeSheet> createState() => _TalkTimeSheetState();
}

class _TalkTimeSheetState extends State<TalkTimeSheet> {
  Billing get _billing => widget.billing;

  late int _minutes = _billing.lastTalkMinutes ?? TalkTimeSheet.firstMinutes;

  /// The length chosen, or the next longer one worth choosing when the
  /// store's prices leave it out (see [Billing.talkLengths]).
  int get _length => _billing.talkLengths.firstWhere(
    (minutes) => minutes >= _minutes,
    orElse: () => talkMaxMinutes,
  );

  _Stage _stage = _Stage.choosing;

  /// The line above the button: why it didn't go through, or what it waits
  /// for.
  String? _line;

  /// The bought time before the purchase, to see it arrive against.
  int _baseline = 0;
  Sku? _buying;

  /// Whether the prices have been asked for once, so the button says it is
  /// getting them rather than that they failed before anything was asked.
  bool _pricesAsked = false;
  bool _pricesStarted = false;

  /// The last talk time the account had, kept for the moment the sale ends
  /// while this is open.
  TalkTime? _talk;

  final _scroll = ScrollController();
  final _lineKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _talk = _billing.entitlements?.talkTime;
    _billing.addListener(_onBilling);
    // After the frame: these notify, and a notification during the build
    // that opened this would rebuild whatever is behind it mid-frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_billing.refresh());
      if (_billing.entitlements?.isPro ?? false) unawaited(_loadPrices());
    });
  }

  @override
  void dispose() {
    _billing.removeListener(_onBilling);
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadPrices() async {
    _pricesStarted = true;
    await _billing.loadTalkPrices();
    if (mounted) setState(() => _pricesAsked = true);
  }

  void _onBilling() {
    final now = _billing.entitlements;
    if (now?.talkTime case final talk?) _talk = talk;
    // Pro bought from "See Pro", behind this: now there are lengths to sell.
    if ((now?.isPro ?? false) && !_pricesStarted) unawaited(_loadPrices());
    final waiting =
        _stage == _Stage.pending ||
        _stage == _Stage.browser ||
        _stage == _Stage.buying;
    if (!waiting || _buying == null || now == null) return;
    if (now.talkCreditSeconds > _baseline && _stage != _Stage.buying) {
      _arrive(now);
    }
  }

  void _arrive(Entitlements now) {
    if (!mounted) return;
    setState(() {
      _stage = _Stage.bought;
      _line = null;
    });
    final talk = now.talkTime ?? _talk;
    if (talk != null) widget.onArrived?.call(talk);
  }

  Future<void> _buy() async {
    final again = _stage == _Stage.browser;
    final sku = again ? _buying : Sku.talk(_length);
    if (sku == null) return;
    setState(() {
      // Opening the checkout again keeps the browser's page up meanwhile.
      if (!again) {
        _stage = _Stage.buying;
        _baseline = _billing.entitlements?.talkCreditSeconds ?? 0;
      }
      _line = null;
      _buying = sku;
    });
    final outcome = await _billing.buy(sku);
    if (!mounted) return;
    final now = _billing.entitlements;
    final arrived = now != null && now.talkCreditSeconds > _baseline;
    switch (outcome) {
      case PurchaseCompleted() when arrived:
        _arrive(now);
      case PurchaseCompleted():
        _show(
          _Stage.pending,
          _billing.notice ??
              'The payment has gone through. It can take a minute to reach '
                  'your account, and it shows here when it does.',
        );
      case PurchasePending():
        _show(_Stage.pending, TalkTimeSheet.waitingForApproval);
      case PurchaseOpened():
        setState(() => _stage = _Stage.browser);
      case PurchaseCancelled():
        setState(() => _stage = _Stage.choosing);
      case PurchaseFailed(:final message):
        _show(
          _Stage.failed,
          message == Billing.talkNeedsPro || message == Billing.talkTimeOff
              ? message
              : TalkTimeSheet.didntGoThrough,
        );
    }
  }

  /// Puts [line] above the button, or at the end of the scroll at the
  /// largest text sizes, where it is scrolled to; either way it is said.
  void _show(_Stage stage, String line) {
    setState(() {
      _stage = stage;
      _line = line;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _lineKey.currentContext;
      if (_largeText(context) && target != null) {
        unawaited(
          Scrollable.ensureVisible(
            target,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
          ),
        );
      }
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          line,
          Directionality.of(context),
        ),
      );
    });
  }

  void _close() => Navigator.of(context).maybePop(
    _stage == _Stage.bought ? _billing.entitlements?.talkTime ?? _talk : null,
  );

  Future<void> _seePro() async {
    await showProSheet(context, billing: _billing, focus: ProFocus.voice);
  }

  static bool _largeText(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(10) / 10 >=
      TalkTimeSheet.largeTextScale;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _billing,
    builder: (context, _) {
      final plan = _billing.entitlements;
      final talk = plan?.talkTime ?? _talk;
      if (plan == null || talk == null) return const SizedBox.shrink();
      if (!plan.isPro) return _withPro(context, talk);
      return switch (_stage) {
        _Stage.browser => _browser(context),
        _Stage.bought => _bought(context, plan, talk),
        _ => _choosing(context, plan, talk),
      };
    },
  );

  bool get _phone => !AppPlatform.hasPointer;

  _Metrics get _m => _phone ? _Metrics.phone : _Metrics.computer;

  // ---- The states -------------------------------------------------------

  Widget _choosing(BuildContext context, Entitlements plan, TalkTime talk) {
    final palette = context.palette;
    final m = _m;
    final web = _billing.usesWebCheckout;
    final sku = Sku.talk(_length);
    final price = sku == null ? null : _billing.talkPrice(sku);
    final busy = _stage == _Stage.buying;
    final locked = busy || _stage == _Stage.pending;
    final loading =
        price == null && (!_pricesAsked || _billing.talkPricesLoading);
    final offline = price == null && !loading && _billing.talkPricesOffline;
    // A computer can still buy without the price: the checkout shows it.
    final noPrice = price == null && !loading && !offline && !web;
    final length = Duration(minutes: _length);
    final there = talk.left;

    final String? line = switch (_stage) {
      _Stage.failed || _Stage.pending => _line,
      _ when offline => TalkTimeSheet.offline,
      _ when noPrice => TalkTimeSheet.priceDidntLoad,
      _ => null,
    };
    final lineIcon = switch (_stage) {
      _Stage.failed => KapyIcons.errorOutlined,
      _Stage.pending => _loadingIcon,
      _ when offline => KapyIcons.wifiOffRounded,
      _ => KapyIcons.errorOutlined,
    };

    final Widget button;
    if (_stage == _Stage.pending) {
      button = _MainButton(label: 'Done', onPressed: _close);
    } else if (busy) {
      button = const _MainButton(label: 'Buying', icon: _loadingIcon);
    } else if (loading) {
      button = const _MainButton(
        label: 'Getting the price',
        icon: _loadingIcon,
      );
    } else if (offline) {
      button = const _MainButton(label: 'Buy');
    } else if (noPrice) {
      button = _MainButton(
        label: 'Try again',
        onPressed: () => unawaited(_loadPrices()),
      );
    } else {
      button = _MainButton(
        label: price == null ? 'Buy' : 'Buy for $price',
        onPressed: _buy,
      );
    }

    return _Frame(
      asSheet: widget.asSheet,
      scroll: _scroll,
      large: _largeText(context),
      header: _Header(
        title: 'Add talk time',
        subtitle: _balanceLine(talk),
        onClose: _close,
      ),
      gapAbove: _phone ? 20 : 36,
      body: [
        _Hero(length: length, metrics: m),
        if (there > Duration.zero) ...[
          SizedBox(height: m.heroGap),
          Text(
            '${talkTimeLength(length + there)} in all',
            key: const ValueKey('talk-in-all'),
            textAlign: TextAlign.center,
            style: chromeStyle(
              size: m.inAllSize,
              line: m.inAllLine,
              weight: AppWeight.regular,
              color: palette.textSecondary,
            ),
          ),
        ],
        SizedBox(height: m.rulerGap),
        TalkTimeRuler(
          key: const ValueKey('talk-ruler'),
          minutes: _length,
          lengths: _billing.talkLengths,
          enabled: !locked,
          describe: (minutes) {
            final spoken = talkTimeSpoken(Duration(minutes: minutes));
            final at = Sku.talk(minutes);
            final cost = at == null ? null : _billing.talkPrice(at);
            return cost == null ? spoken : '$spoken, $cost';
          },
          onChanged: (minutes) => setState(() {
            _minutes = minutes;
            if (_stage == _Stage.failed) _stage = _Stage.choosing;
          }),
        ),
        if (!_phone)
          Text(
            'Drag, scroll, or use the arrow keys',
            textAlign: TextAlign.center,
            style: chromeStyle(
              size: 12,
              line: 16,
              weight: AppWeight.regular,
              color: palette.textSecondary,
            ),
          ),
      ],
      gapBelow: _phone ? 20 : 18,
      caption: line == null
          ? _Caption(
              'Kept until you use it. Your '
              '${_allowanceMinutes(plan, talk)} minutes each month go first.',
              metrics: m,
            )
          : null,
      line: line == null
          ? null
          : _Line(key: _lineKey, icon: lineIcon, text: line, metrics: m),
      button: button,
      below: web && !locked && _stage != _Stage.pending
          ? Text(
              'Opens checkout in your browser.',
              textAlign: TextAlign.center,
              style: chromeStyle(
                size: 12,
                line: 16,
                weight: AppWeight.regular,
                color: palette.textSecondary,
              ),
            )
          : null,
    );
  }

  Widget _bought(BuildContext context, Entitlements plan, TalkTime talk) {
    final palette = context.palette;
    final m = _m;
    final added = Duration(minutes: _buying?.talkMinutes ?? _length);
    TextStyle row(Color color, {bool value = false}) => chromeStyle(
      size: 15,
      line: 20,
      weight: value ? AppWeight.medium : AppWeight.regular,
      color: color,
      tabular: value,
    );
    Widget balance(String label, Duration length, Key key) => Container(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.separator)),
      ),
      // Side by side, or the amount under its label when the text is too
      // big for one line.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 12,
        runSpacing: 2,
        children: [
          Text(label, style: row(palette.textSecondary)),
          Text(
            talkTimeLength(length),
            textAlign: TextAlign.end,
            style: row(palette.textPrimary, value: true),
          ),
        ],
      ),
    );
    final accent = palette.accentText;
    return _Frame(
      asSheet: widget.asSheet,
      scroll: _scroll,
      large: _largeText(context),
      header: _Header(onClose: _close),
      gapAbove: 16,
      body: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: KapyIcon(
                  KapyIcons.checkCircleRounded,
                  size: _phone ? 22 : 18,
                  color: accent,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '${talkTimeLength(added)} added',
                  key: const ValueKey('talk-added'),
                  style: chromeStyle(
                    size: _phone ? 17 : 15,
                    line: _phone ? 22 : 20,
                    weight: AppWeight.semibold,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: _phone ? 14 : 8),
        _Hero(length: talk.left, metrics: m),
        SizedBox(height: _phone ? 14 : 24),
        Text(
          'of talk time ready',
          textAlign: TextAlign.center,
          style: chromeStyle(
            size: m.inAllSize,
            line: m.inAllLine,
            weight: AppWeight.regular,
            color: palette.textSecondary,
          ),
        ),
      ],
      gapBelow: 16,
      caption: Padding(
        padding: EdgeInsets.symmetric(horizontal: m.inset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            balance(
              'Left this month',
              talk.allowanceLeft,
              const ValueKey('talk-left-this-month'),
            ),
            balance(
              'Bought, kept until used',
              talk.credit,
              const ValueKey('talk-bought'),
            ),
          ],
        ),
      ),
      captionGap: 4,
      button: _MainButton(
        label: widget.from == TalkTimeFrom.usedUp ? 'Start talking' : 'Done',
        onPressed: _close,
      ),
    );
  }

  /// Trial and Free: no ruler and no prices, only what Pro gives and the way
  /// to it.
  Widget _withPro(BuildContext context, TalkTime talk) {
    final palette = context.palette;
    final m = _m;
    final String subtitle;
    if (talk.period == TalkPeriod.trial) {
      final left = talk.left;
      subtitle = left > Duration.zero
          ? '${talkTimeLength(left)} left in your trial'
          : 'Your trial’s '
                '${talkTimeLength(Duration(seconds: talk.quotaSeconds))} '
                'are used up';
    } else {
      subtitle = 'Talking with Kapy comes with Pro';
    }
    return _Frame(
      asSheet: widget.asSheet,
      scroll: _scroll,
      large: _largeText(context),
      header: _Header(
        title: 'Add talk time',
        subtitle: subtitle,
        onClose: _close,
      ),
      gapAbove: _phone ? 16 : 36,
      body: [
        _Hero(length: proTalkTimePerMonth, metrics: m),
        const SizedBox(height: 10),
        Text(
          'every month with Pro',
          textAlign: TextAlign.center,
          style: chromeStyle(
            size: _phone ? 17 : 15,
            line: _phone ? 23 : 20,
            weight: AppWeight.medium,
            color: palette.textPrimary,
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Text(
            'And you can buy more whenever you need it. It’s kept until you '
            'use it.',
            textAlign: TextAlign.center,
            style: chromeStyle(
              size: _phone ? 15 : 14,
              line: _phone ? 22 : 20,
              weight: AppWeight.regular,
              color: palette.textSecondary,
            ),
          ),
        ),
      ],
      gapBelow: _phone ? 16 : 28,
      button: _MainButton(
        key: const ValueKey('talk-see-pro'),
        label: 'See Pro',
        onPressed: _seePro,
      ),
    );
  }

  /// A computer's checkout is open in the browser. Closes by itself, to
  /// Bought, when the time arrives; closing it doesn't stop the payment.
  Widget _browser(BuildContext context) {
    final palette = context.palette;
    final length = Duration(minutes: _buying?.talkMinutes ?? _length);
    final tonal = TextButton.styleFrom(
      backgroundColor: palette.selectedBackground,
      foregroundColor: palette.textPrimary,
      minimumSize: const Size(0, 32),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      textStyle: chromeStyle(
        size: 13,
        line: 18,
        weight: AppWeight.medium,
        color: palette.textPrimary,
      ),
    );
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(top: 14, end: 16),
            child: _CloseButton(onPressed: _close, extent: 26, icon: 12),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(36, 18, 36, 10),
          child: Column(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: palette.selectedBackground,
                  shape: BoxShape.circle,
                ),
                child: _glyph(
                  _loadingIcon,
                  size: 22,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Finish in your browser',
                textAlign: TextAlign.center,
                style: chromeStyle(
                  size: 20,
                  line: 26,
                  weight: AppWeight.semibold,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Checkout for ${talkTimeLength(length)} of talk time opened '
                'in your browser. It’s added here as soon as the payment goes '
                'through. If you close this, it’s still added once you pay.',
                textAlign: TextAlign.center,
                style: chromeStyle(
                  size: 14,
                  line: 20,
                  weight: AppWeight.regular,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    key: const ValueKey('talk-checkout-again'),
                    style: tonal,
                    onPressed: _billing.activity == BillingActivity.idle
                        ? _buy
                        : null,
                    child: const Text('Open checkout again'),
                  ),
                  TextButton(
                    key: const ValueKey('talk-browser-close'),
                    style: tonal,
                    onPressed: _close,
                    child: const Text('Close'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
      ],
    );
    return _Frame.plain(asSheet: widget.asSheet, child: body);
  }

  // ---- Words --------------------------------------------------------------

  /// "12 min left this month · 1 h bought".
  static String _balanceLine(TalkTime talk) {
    final left = talkTimeLength(talk.allowanceLeft);
    final period = talk.period == TalkPeriod.trial
        ? 'in your trial'
        : 'this month';
    final bought = talk.creditSeconds >= 60
        ? ' · ${talkTimeLength(talk.credit)} bought'
        : '';
    return '$left left $period$bought';
  }

  static int _allowanceMinutes(Entitlements plan, TalkTime talk) =>
      plan.isPro && talk.period == TalkPeriod.month && talk.quotaSeconds > 0
      ? talk.quotaSeconds ~/ 60
      : proTalkTimePerMonth.inMinutes;
}

const _loadingIcon = KapyIcons.loadingRounded;

/// [icon] at [size]: the waiting mark turns, everything else holds still.
Widget _glyph(KapyIconData icon, {required double size, required Color color}) {
  final glyph = KapyIcon(icon, size: size, color: color);
  return icon == _loadingIcon ? TurningWhileWaiting(child: glyph) : glyph;
}

/// Turns [child] slowly, once every [period], so a wait reads as under way
/// rather than stuck. Holds still when the platform asks for less motion.
class TurningWhileWaiting extends StatefulWidget {
  const TurningWhileWaiting({super.key, required this.child});

  final Widget child;

  static const period = Duration(milliseconds: 2400);

  @override
  State<TurningWhileWaiting> createState() => _TurningWhileWaitingState();
}

class _TurningWhileWaitingState extends State<TurningWhileWaiting>
    with SingleTickerProviderStateMixin {
  late final AnimationController _turns = AnimationController(
    vsync: this,
    duration: TurningWhileWaiting.period,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _turns
        ..stop()
        ..value = 0;
    } else if (!_turns.isAnimating) {
      unawaited(_turns.repeat());
    }
  }

  @override
  void dispose() {
    _turns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RotationTransition(turns: _turns, child: widget.child);
}

/// The sizes the boards give a phone and a computer.
class _Metrics {
  const _Metrics({
    required this.heroSize,
    required this.unitSize,
    required this.heroGap,
    required this.inAllSize,
    required this.inAllLine,
    required this.rulerGap,
    required this.captionSize,
    required this.captionLine,
    required this.buttonHeight,
    required this.buttonText,
    required this.buttonLine,
    required this.inset,
  });

  final double heroSize;
  final double unitSize;
  final double heroGap;
  final double inAllSize;
  final double inAllLine;
  final double rulerGap;
  final double captionSize;
  final double captionLine;
  final double buttonHeight;
  final double buttonText;
  final double buttonLine;
  final double inset;

  static const phone = _Metrics(
    heroSize: 96,
    unitSize: 26,
    heroGap: 8,
    inAllSize: 15,
    inAllLine: 21,
    rulerGap: 26,
    captionSize: 14,
    captionLine: 20,
    buttonHeight: 54,
    buttonText: 17,
    buttonLine: 22,
    inset: 20,
  );

  static const computer = _Metrics(
    heroSize: 80,
    unitSize: 22,
    heroGap: 6,
    inAllSize: 14,
    inAllLine: 20,
    rulerGap: 22,
    captionSize: 13,
    captionLine: 18,
    buttonHeight: 40,
    buttonText: 15,
    buttonLine: 20,
    inset: 22,
  );
}

/// The sheet's frame: the header and everything above the button scroll,
/// and the button stays put. At the largest text sizes ([large]) a phone's
/// sheet opens full height and [line] is the last thing in the scroll;
/// otherwise it sits right above the button.
class _Frame extends StatelessWidget {
  const _Frame({
    required this.asSheet,
    required this.scroll,
    required this.large,
    required this.header,
    required this.gapAbove,
    required this.body,
    required this.gapBelow,
    required this.button,
    this.caption,
    this.captionGap = 14,
    this.line,
    this.below,
  }) : child = null;

  const _Frame.plain({required this.asSheet, required Widget this.child})
    : scroll = null,
      large = false,
      header = null,
      gapAbove = 0,
      body = const [],
      gapBelow = 0,
      button = null,
      caption = null,
      captionGap = 0,
      line = null,
      below = null;

  final bool asSheet;
  final ScrollController? scroll;
  final bool large;
  final Widget? header;
  final double gapAbove;
  final List<Widget> body;
  final double gapBelow;
  final Widget? caption;
  final double captionGap;
  final Widget? line;
  final Widget? button;
  final Widget? below;
  final Widget? child;

  bool get _phone => !AppPlatform.hasPointer;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final inset = _phone ? _Metrics.phone.inset : _Metrics.computer.inset;
    final plain = child;

    Widget content;
    if (plain != null) {
      content = SingleChildScrollView(child: plain);
    } else {
      final pinnedLine = large ? null : line;
      final scrolledLine = large ? line : null;
      final ends = [
        if (caption case final caption?) ...[
          SizedBox(height: gapBelow),
          caption,
        ],
        if (scrolledLine != null) ...[
          SizedBox(height: gapBelow),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: scrolledLine,
          ),
        ],
      ];
      final bottom = Padding(
        padding: EdgeInsets.fromLTRB(inset, 0, inset, _phone ? 0 : 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (pinnedLine != null) ...[
              SizedBox(height: caption == null ? gapBelow : 14),
              pinnedLine,
            ],
            SizedBox(
              height: caption == null && pinnedLine == null
                  ? gapBelow
                  : captionGap,
            ),
            ?button,
            if (below case final below?) ...[const SizedBox(height: 12), below],
          ],
        ),
      );
      if (_phone && asSheet) {
        // Spaced as the boards space it, and stretched to the sheet: the
        // gaps share what is left, and none closes below its least.
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) => SingleChildScrollView(
                  controller: scroll,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: box.maxHeight),
                    child: IntrinsicHeight(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ?header,
                          SizedBox(height: gapAbove),
                          const Expanded(flex: 10, child: SizedBox()),
                          ...body,
                          const Expanded(flex: 14, child: SizedBox()),
                          ...ends,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            bottom,
          ],
        );
      } else {
        content = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                controller: scroll,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ?header,
                    SizedBox(height: gapAbove),
                    ...body,
                    ...ends,
                  ],
                ),
              ),
            ),
            bottom,
          ],
        );
      }
    }

    if (inTouchCard(context)) {
      return LayoutBuilder(
        builder: (context, constraints) => SizedBox(
          height: constraints.maxHeight,
          child: ColoredBox(color: palette.surfaceBackground, child: content),
        ),
      );
    }
    if (asSheet) {
      final media = MediaQuery.of(context);
      final scale = media.textScaler.scale(10) / 10;
      final room = media.size.height - media.padding.top;
      final height = scale >= TalkTimeSheet.largeTextScale
          ? room
          : (584 + (scale - 1).clamp(0, 1) * 220).clamp(0, room * 0.92);
      return SizedBox(
        height: height.toDouble(),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: palette.surfaceBackground,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Center(
                  child: Container(
                    width: 36,
                    height: 5,
                    decoration: BoxDecoration(
                      color: palette.textTertiary.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: SafeArea(
                  top: false,
                  minimum: const EdgeInsets.only(bottom: 20),
                  child: content,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Dialog(
      backgroundColor: palette.surfaceBackground,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 760),
        child: content,
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({this.title, this.subtitle, required this.onClose});

  final String? title;
  final String? subtitle;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = !AppPlatform.hasPointer;
    final title = this.title;
    final subtitle = this.subtitle;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(20, 14, 20, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null)
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: chromeStyle(
                        size: 17,
                        line: 22,
                        weight: AppWeight.semibold,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    key: const ValueKey('talk-balance'),
                    style: chromeStyle(
                      size: 14,
                      line: 19,
                      weight: AppWeight.regular,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          _CloseButton(onPressed: onClose, extent: 30, icon: 14, padded: phone),
        ],
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({
    required this.onPressed,
    required this.extent,
    required this.icon,
    this.padded = false,
  });

  final VoidCallback onPressed;
  final double extent;
  final double icon;

  /// A finger's whole target around a small mark, without moving it.
  final bool padded;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final button = IconButton(
      key: const ValueKey('talk-close'),
      tooltip: 'Close',
      style:
          IconButton.styleFrom(
            fixedSize: Size.square(extent),
            minimumSize: Size.square(extent),
            maximumSize: Size.square(extent),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: const CircleBorder(),
          ).copyWith(
            backgroundColor: KapyTheme.fillStates(
              palette.selectedBackground,
              ink: palette.textPrimary,
              disabled: palette.selectedBackground,
            ),
          ),
      onPressed: onPressed,
      icon: KapyIcon(
        KapyIcons.closeRounded,
        size: icon,
        color: palette.textSecondary,
      ),
    );
    if (!padded) return button;
    // The target reaches past the mark on every side, as a 44 point one.
    final reach = (44 - extent) / 2;
    return SizedBox.square(
      dimension: extent,
      child: OverflowBox(
        maxWidth: 44,
        maxHeight: 44,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: onPressed,
          child: Padding(padding: EdgeInsets.all(reach), child: button),
        ),
      ),
    );
  }
}

/// The length, big: "2 h 30 min". Keeps its size whatever the text size,
/// and reads as "2 hours 30 minutes".
class _Hero extends StatelessWidget {
  const _Hero({required this.length, required this.metrics});

  final Duration length;
  final _Metrics metrics;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final minutes = length.isNegative ? 0 : length.inMinutes;
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    final number = chromeStyle(
      size: metrics.heroSize,
      line: metrics.heroSize,
      weight: AppWeight.semibold,
      color: palette.textPrimary,
      tabular: true,
      letterSpacing: -0.055 * metrics.heroSize,
    );
    // The number keeps its size; its units grow with the text, as far as
    // the largest text's board draws them (26 to 40 on a phone).
    final unitSize = MediaQuery.textScalerOf(context)
        .scale(metrics.unitSize)
        .clamp(metrics.unitSize, metrics.unitSize * 40 / 26);
    final unit = chromeStyle(
      size: unitSize,
      line: metrics.heroSize,
      weight: AppWeight.medium,
      color: palette.textSecondary,
      letterSpacing: -0.01 * unitSize,
    );
    return Semantics(
      label: talkTimeSpoken(length),
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: metrics.inset),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(
              children: [
                if (hours > 0) ...[
                  TextSpan(text: '$hours', style: number),
                  TextSpan(text: rest > 0 ? ' h ' : ' h', style: unit),
                ],
                if (rest > 0 || hours == 0) ...[
                  TextSpan(text: '$rest', style: number),
                  TextSpan(text: ' min', style: unit),
                ],
              ],
            ),
            key: const ValueKey('talk-length'),
            textAlign: TextAlign.center,
            textScaler: TextScaler.noScaling,
            maxLines: 1,
          ),
        ),
      ),
    );
  }
}

class _Caption extends StatelessWidget {
  const _Caption(this.text, {required this.metrics});

  final String text;
  final _Metrics metrics;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: metrics.inset + 8),
    child: Text(
      text,
      key: const ValueKey('talk-promise'),
      textAlign: TextAlign.center,
      style: chromeStyle(
        size: metrics.captionSize,
        line: metrics.captionLine,
        weight: AppWeight.regular,
        color: context.palette.textSecondary,
      ),
    ),
  );
}

/// One line about the purchase: why it didn't go through, what it waits
/// for, or that there is no connection.
class _Line extends StatelessWidget {
  const _Line({
    super.key,
    required this.icon,
    required this.text,
    required this.metrics,
  });

  final KapyIconData icon;
  final String text;
  final _Metrics metrics;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        key: const ValueKey('talk-line'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: palette.selectedBackground,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: _glyph(icon, size: 18, color: palette.textPrimary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: chromeStyle(
                  size: metrics.captionSize,
                  line: metrics.captionLine,
                  weight: AppWeight.medium,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The sheet's one main action, in ink: Kapy's orange is kept for the mark
/// on the ruler and the line that says time was added.
class _MainButton extends StatelessWidget {
  const _MainButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final KapyIconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final m = AppPlatform.hasPointer ? _Metrics.computer : _Metrics.phone;
    final icon = this.icon;
    final ink = onPressed == null
        ? palette.textSecondary
        : palette.surfaceBackground;
    return FilledButton(
      key: const ValueKey('talk-main'),
      style:
          FilledButton.styleFrom(
            minimumSize: Size(0, m.buttonHeight),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            elevation: 0,
            shadowColor: Colors.transparent,
            foregroundColor: palette.surfaceBackground,
            disabledForegroundColor: palette.textSecondary,
            shape: const StadiumBorder(),
            textStyle: chromeStyle(
              size: m.buttonText,
              line: m.buttonLine,
              weight: AppWeight.semibold,
              color: ink,
              tabular: true,
            ),
          ).copyWith(
            backgroundColor: KapyTheme.fillStates(
              palette.textPrimary,
              ink: palette.surfaceBackground,
              disabled: palette.selectedBackground,
            ),
          ),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            _glyph(icon, size: 18, color: ink),
            const SizedBox(width: 8),
          ],
          Flexible(child: Text(label, textAlign: TextAlign.center)),
        ],
      ),
    );
  }
}
