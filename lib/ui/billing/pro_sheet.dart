import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../ai/talk/platform_talk_audio.dart';
import '../../billing/billing.dart';
import '../../billing/entitlements.dart';
import '../../billing/purchase_store.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../clear_of_window_buttons.dart';
import '../large_text.dart';
import '../safety_dialogs.dart' show unawaitedLaunch;
import '../store_rating_scope.dart';
import '../touch_sheet.dart';
import 'talk_time_format.dart';
import 'talk_time_sheet.dart';
import 'trial_offer.dart';

/// Opens what Pro is and the way to buy it: a dialog on desktop, a sheet on a
/// phone, a card on a wide touch screen, the same split every other panel in
/// the app follows.
///
/// Signing in from the sheet closes it and calls [signIn], which opens the
/// sign-in page and resolves once that is closed. Signed in by then, the
/// person is back at the sheet with buying one tap away; otherwise they are
/// back where they started. Without [signIn] the sheet just closes, for the
/// one place the sign-in form is already behind it: Settings.
///
/// [focus] is what somebody came for, from a locked feature: it leads
/// "Everything included", under the offer.
///
/// A message about paying: the store's rating request waits a day after it.
Future<void> showProSheet(
  BuildContext context, {
  required Billing billing,
  Future<void> Function()? signIn,
  ProFocus focus = ProFocus.notes,
}) async {
  StoreRatingScope.maybeOf(context)?.holdBack();
  final toSignIn = await showSheetOrDialog<bool>(
    context,
    builder: (asSheet) =>
        ProSheet(billing: billing, asSheet: asSheet, focus: focus),
  );
  if (toSignIn != true || signIn == null) return;
  await signIn();
  if (!context.mounted || !billing.isSignedIn) return;
  await showProSheet(context, billing: billing, signIn: signIn, focus: focus);
}

/// Which of "Everything included" goes first. Notes, sync and sharing are
/// one row, and the first already, so the note limit, sharing and sync all
/// come here as [notes]. [voice], online speech to text and summaries, has a
/// row only when somebody came for it: the transcription allowance under the
/// list already says what Pro gives everyone.
enum ProFocus { notes, kapyAi, recaps, voice }

/// Waits for the page that sells Pro, opened by [show], to close, then calls
/// [then] if [hasPro] says the account has it. Closed while the account's
/// plan was still on its way, it waits up to [planArrives] for the plan,
/// listening on [plan], as long as [still] holds: whoever opened the page is
/// still there, and nothing else was chosen meanwhile.
Future<void> afterProPage(
  Future<void> Function() show, {
  required Listenable plan,
  required bool Function() hasPro,
  required bool Function() still,
  required VoidCallback then,
  Duration planArrives = const Duration(minutes: 1),
}) async {
  await show();
  if (!still()) return;
  if (hasPro()) {
    then();
    return;
  }
  final settled = Completer<void>();
  void check() {
    if (settled.isCompleted) return;
    if (!still()) {
      settled.complete();
    } else if (hasPro()) {
      settled.complete();
      then();
    }
  }

  plan.addListener(check);
  await settled.future.timeout(planArrives, onTimeout: () {});
  plan.removeListener(check);
}

/// Buys [sku] and says how it went. Completed-but-not-arrived and pending
/// both leave [Billing.notice], which the Pro sheet shows in place and
/// which, from anywhere else ([inSheet] false), is said as a toast; a cancel
/// needs no comment at all.
Future<void> buyAndSay(
  BuildContext context,
  Billing billing,
  Sku sku, {
  bool inSheet = true,
}) async {
  // A device bought its own place hears "This iPhone syncs now" from
  // whatever watches its place, the moment it has one.
  final placeForThis = sku == Sku.device1 && billing.deviceWaiting;
  final outcome = await billing.buy(sku);
  if (!context.mounted) return;
  final notice = billing.notice;
  switch (outcome) {
    case PurchaseCompleted() when notice == null && placeForThis:
      break;
    case PurchaseCompleted() when notice == null:
      Toast.show(context, switch (sku) {
        Sku.proLifetime => 'Pro Lifetime is yours. Thank you.',
        Sku.device1 => 'One more device added.',
        Sku.storage5gb => '5 GB added to your storage.',
        Sku.voice1000 => '1,000 minutes added.',
        _ =>
          '${talkTimeLength(Duration(minutes: sku.talkMinutes ?? 0))} of talk '
              'time added.',
      });
    case PurchaseFailed(:final message):
      Toast.show(context, message, isError: true);
    case PurchaseCompleted() || PurchasePending() when !inSheet:
      if (notice != null) Toast.show(context, notice);
    case PurchaseCompleted() ||
        PurchaseCancelled() ||
        PurchasePending() ||
        PurchaseOpened():
      break;
  }
}

/// The one plan, what it adds today, and the packs that top it up.
///
/// Says what Pro changes *now*, in this build, rather than what it will change
/// one day. Until plans are enforced every account syncs, shares and keeps as
/// many notes as it likes, and a sheet promising those as if they were locked
/// would be selling something already given away — so that line reads from
/// the server's answer instead of from a script.
class ProSheet extends StatefulWidget {
  const ProSheet({
    super.key,
    required this.billing,
    this.asSheet = false,
    this.focus = ProFocus.notes,
  });

  final Billing billing;
  final bool asSheet;
  final ProFocus focus;

  @override
  State<ProSheet> createState() => _ProSheetState();
}

class _ProSheetState extends State<ProSheet> {
  Billing get _billing => widget.billing;

  /// Whether the sheet has asked the server yet. Until then, and while it
  /// asks, an account with no answer on this device is shown as being
  /// checked, so somebody who already has Pro is never offered a price.
  bool _asked = false;

  @override
  void initState() {
    super.initState();
    // After the frame: both of these notify, and a notification during the
    // build that opened this would rebuild the settings row mid-frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _billing.clearNotice();
      unawaited(_billing.refresh());
      unawaited(_billing.loadOffers());
      setState(() => _asked = true);
    });
  }

  Future<void> _buy(Sku sku) => buyAndSay(context, _billing, sku);

  /// Closes the sheet for whoever opened it to show sign-in; see
  /// [showProSheet].
  void _signIn() => Navigator.of(context).pop(true);

  Future<void> _restore() async {
    final result = await _billing.restore();
    if (!mounted) return;
    switch (result) {
      case RestoreResult.restored:
        Toast.show(context, 'Pro Lifetime restored');
      case RestoreResult.nothingFound:
        Toast.show(
          context,
          'This $storeAccountName has no Pro Lifetime to restore.',
          icon: KapyIcons.infoOutlined,
        );
      case RestoreResult.belongsToAnotherAccount:
        Toast.show(
          context,
          'This $storeAccountName bought Pro Lifetime for a different Kapy '
          'Notes account. Sign in to that account to use it.',
          icon: KapyIcons.infoOutlined,
        );
      case RestoreResult.failed:
        Toast.show(
          context,
          'Couldn’t reach $storeName. Try again in a moment.',
          isError: true,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final body = ListenableBuilder(
      listenable: _billing,
      builder: (context, _) => _content(context),
    );

    if (inTouchCard(context)) {
      return LayoutBuilder(
        builder: (context, constraints) => SizedBox(
          height: constraints.maxHeight,
          child: ColoredBox(color: palette.surfaceBackground, child: body),
        ),
      );
    }
    if (widget.asSheet) {
      return SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.92,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: palette.surfaceBackground,
            border: Border(top: BorderSide(color: palette.controlBorder)),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(top: false, child: body),
        ),
      );
    }
    return Dialog(
      backgroundColor: palette.surfaceBackground,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      child: WindowButtonsCard(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500, maxHeight: 760),
          child: body,
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final billing = _billing;
    final now = billing.entitlements;
    final isPro = now?.isPro ?? false;
    final trialEnds = billing.trialRunning ? now?.trialEndsAt : null;
    final checking =
        billing.isSignedIn && now == null && (!_asked || billing.refreshing);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(
          asSheet: widget.asSheet,
          onClose: () => Navigator.of(context).maybePop(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              AppPlatform.hasPointer ? 28 : 24,
              0,
              AppPlatform.hasPointer ? 28 : 24,
              AppPlatform.hasPointer ? 24 : 28,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Hero(isPro: isPro, devices: _billing.devicesPromised),
                const SizedBox(height: 24),
                if (isPro)
                  const _Owned()
                else if (checking)
                  const _Checking()
                else ...[
                  if (trialEnds != null) ...[
                    _Trying(
                      endsAt: trialEnds.toLocal(),
                      daysLeft: billing.trialDaysLeft ?? 1,
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (!billing.isSignedIn)
                    _signedOut(context)
                  else
                    _buyPro(context),
                ],
                if (billing.notice case final String notice) ...[
                  const SizedBox(height: 12),
                  _Notice(text: notice),
                ],
                const SizedBox(height: 28),
                const _SectionLabel('Everything included'),
                const SizedBox(height: 10),
                _Benefits(
                  detail: _syncDetail(now),
                  focus: widget.focus,
                  trial:
                      billing.trialRunning ||
                      billing.newAccountTrialDays != null,
                ),
                const SizedBox(height: 12),
                const _GrowthNote(),
                if (isPro && (billing.canBuyPacks || _sellsTalkTime)) ...[
                  const SizedBox(height: 28),
                  _packs(context),
                ],
                const SizedBox(height: 24),
                _finePrint(context),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _syncDetail(Entitlements? now) {
    // Once the server limits devices, what Pro buys says how many: the
    // store's price on a phone, US dollars on a computer.
    final devices = _billing.devicesPromised;
    final price = _billing.devicePrice;
    final limited = devices == null
        ? null
        : price == null
        ? 'Sync on $devices devices. Add more, each paid once.'
        : 'Sync on $devices devices. Add more for $price each, paid once.';
    if (now == null) {
      return limited ??
          'Keep your notes on your phones, tablets and computers, and '
              'invite others in.';
    }
    if (now.isPro) return 'Yours on each device you sign in on.';
    if (_billing.trialRunning) {
      return 'Included during your trial. Pro keeps it active.';
    }
    if (now.sync) {
      return 'Included for now. Pro keeps it active.';
    }
    return limited ??
        'Write unlimited notes, sync them, and share with others.';
  }

  /// Buying with no account, which is allowed because one part of Pro works
  /// without one: writing past the free note limit.
  ///
  /// What the rest of it needs is said before the money, not discovered after
  /// it, and signing in later is offered rather than demanded.
  Widget _signedOut(BuildContext context) {
    final palette = context.palette;
    final owned = _billing.proOnThisDevice;
    final web = _billing.usesWebCheckout;
    final trialDays = _billing.newAccountTrialDays;
    final caption = TextStyle(
      fontSize: AppTypeScale.caption,
      height: 1.45,
      color: palette.textSecondary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (owned) const _OwnedHere() else _buyPro(context, signInInstead: web),
        const SizedBox(height: 10),
        Text(
          web
              ? switch (_billing.devicesPromised) {
                  null =>
                    'Sign in to use Pro on your other devices too. Payment '
                        'opens in your browser.',
                  final devices =>
                    'Sign in to use Pro on up to $devices devices. Payment '
                        'opens in your browser.',
                }
              : owned
              ? 'Sign in to use Pro on your other devices, with sync, sharing '
                    'and Kapy AI Cloud.'
              : 'Unlimited notes start on this device at once. Sign in to use '
                    'Pro on your other devices too, with sync, sharing and Kapy '
                    'AI Cloud.',
          textAlign: TextAlign.center,
          style: caption,
        ),
        if (trialDays != null) ...[
          const SizedBox(height: 6),
          Text(
            newAccountTrialLine(trialDays),
            key: const ValueKey('pro-trial-offer'),
            textAlign: TextAlign.center,
            style: caption,
          ),
        ],
        // On a computer the offer's own button already signs in.
        if (!web) ...[
          const SizedBox(height: 2),
          Align(
            child: TextButton(
              key: const ValueKey('pro-sign-in'),
              style: _quietButtonStyle(context),
              onPressed: _signIn,
              child: Text(owned ? 'Sign in' : 'Sign in first'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buyPro(BuildContext context, {bool signInInstead = false}) {
    final palette = context.palette;
    final billing = _billing;
    final web = billing.usesWebCheckout;
    final offer = billing.offerFor(Sku.proLifetime);
    final busy = billing.activity != BillingActivity.idle;
    // On a computer the server's price, or the checkout's word for it when
    // this device isn't sure; on a phone the store's own.
    final price = web ? billing.webPrice?.label : offer?.price;

    final String label;
    if (billing.activity == BillingActivity.buying) {
      label = web ? 'Opening secure checkout…' : 'Waiting for $storeName…';
    } else if (billing.activity == BillingActivity.confirming) {
      label = 'Adding Pro to your account…';
    } else if (billing.activity == BillingActivity.restoring) {
      label = 'Checking your purchases…';
    } else if (signInInstead) {
      label = 'Sign in to buy on the web';
    } else if (web || offer != null) {
      label = 'Get Pro Lifetime';
    } else if (billing.offersLoading) {
      label = 'Checking the price…';
    } else if (billing.offersFailed) {
      label = 'Price unavailable';
    } else {
      label = 'Get Pro Lifetime';
    }

    return Container(
      key: const ValueKey('pro-offer'),
      padding: const EdgeInsets.all(18),
      decoration: _panelDecoration(context, palette),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _OfferHeading(price: price, web: web, failed: billing.offersFailed),
          const SizedBox(height: 18),
          FilledButton(
            key: const ValueKey('pro-buy'),
            style: _primaryActionStyle(context),
            onPressed: busy
                ? null
                : signInInstead
                ? _signIn
                : web || offer != null
                ? () => _buy(Sku.proLifetime)
                : null,
            // A label on more than one line is centred, as one line is.
            child: WholeWordText(
              label,
              textAlign: textEnlarged(context) ? TextAlign.center : null,
            ),
          ),
          if (!web && offer == null && billing.offersFailed) ...[
            const SizedBox(height: 8),
            _NoAnswer(onRetry: billing.loadOffers),
          ] else ...[
            const SizedBox(height: 10),
            Text(
              web
                  ? 'Secure web checkout. No subscription.'
                  : 'No subscription. Lifetime updates included.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTypeScale.caption,
                color: palette.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Talk time is on sale, this device can talk, and this build can take
  /// money for it: through the store on a phone, in the browser on a computer.
  bool get _sellsTalkTime =>
      platformTalks &&
      _billing.entitlements?.talkTime != null &&
      _billing.canPurchase;

  Widget _packs(BuildContext context) {
    final palette = context.palette;
    final billing = _billing;
    final packs = billing.canBuyPacks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SectionLabel('Add to Pro'),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: _panelDecoration(context, palette),
          child: Column(
            children: [
              if (packs) ...[
                _Pack(
                  sku: Sku.storage5gb,
                  title: '5 GB more storage',
                  detail: billing.canAddStorage
                      ? 'Added permanently to your storage.'
                      : 'Your account has reached its storage limit.',
                  offer: billing.offerFor(Sku.storage5gb),
                  enabled:
                      billing.canAddStorage &&
                      billing.activity == BillingActivity.idle,
                  busy: billing.activeSku == Sku.storage5gb,
                  onBuy: () => _buy(Sku.storage5gb),
                ),
                Divider(height: 1, color: palette.separator),
                _Pack(
                  sku: Sku.voice1000,
                  title: '1,000 transcription minutes',
                  detail: 'Used after your monthly allowance. Never expire.',
                  offer: billing.offerFor(Sku.voice1000),
                  enabled: billing.activity == BillingActivity.idle,
                  busy: billing.activeSku == Sku.voice1000,
                  onBuy: () => _buy(Sku.voice1000),
                ),
              ],
              if (_sellsTalkTime) ...[
                if (packs) Divider(height: 1, color: palette.separator),
                _TalkTimePack(
                  enabled: billing.activity == BillingActivity.idle,
                  onChoose: () => unawaited(
                    showTalkTimeSheet(
                      context,
                      billing: billing,
                      from: TalkTimeFrom.proPage,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (packs && billing.offersFailed)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('pro-offers-retry'),
              style: _quietButtonStyle(context),
              onPressed: billing.loadOffers,
              child: const Text('Prices did not load. Try again'),
            ),
          ),
      ],
    );
  }

  Widget _finePrint(BuildContext context) {
    final palette = context.palette;
    final billing = _billing;
    final style = TextStyle(
      fontSize: AppTypeScale.caption,
      fontWeight: AppWeight.font(AppWeight.regular),
      fontVariations: AppWeight.wght(
        AppWeight.regular,
        size: AppTypeScale.caption,
      ),
      color: palette.textTertiary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          billing.usesWebCheckout
              ? 'Paid once through secure web checkout. Not a subscription, '
                    'and it belongs to this Kapy Notes account.'
              : billing.isSignedIn
              ? 'Paid once through your $storeAccountName. Not a subscription, '
                    'and it belongs to this Kapy Notes account.'
              : 'Paid once through your $storeAccountName. Not a '
                    'subscription, and it joins your account when you sign in.',
          textAlign: TextAlign.center,
          style: style.copyWith(height: 1.4),
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 2,
          children: [
            // Offered signed out too: restoring is how a wiped device, or a
            // second phone on the same store account, unlocks its notes again.
            if (billing.canRestorePurchases)
              TextButton(
                key: const ValueKey('pro-restore'),
                style: _quietButtonStyle(context),
                onPressed: billing.activity == BillingActivity.idle
                    ? _restore
                    : null,
                child: Text('Restore purchases', style: style),
              ),
            TextButton(
              style: _quietButtonStyle(context),
              onPressed: () => unawaitedLaunch('https://kapynotes.com/terms'),
              child: Text('Terms', style: style),
            ),
            TextButton(
              style: _quietButtonStyle(context),
              onPressed: () => unawaitedLaunch('https://kapynotes.com/privacy'),
              child: Text('Privacy', style: style),
            ),
          ],
        ),
      ],
    );
  }
}

BoxDecoration _panelDecoration(BuildContext context, CalcPalette palette) =>
    BoxDecoration(
      color: palette.controlBackground,
      border: Border.all(
        color: palette.controlBorder,
        width: AppHairline.of(context),
      ),
      borderRadius: BorderRadius.circular(AppRadii.surface),
    );

ButtonStyle _primaryActionStyle(BuildContext context) => FilledButton.styleFrom(
  minimumSize: Size(0, AppPlatform.hasPointer ? 44 : 52),
  elevation: 0,
  shadowColor: Colors.transparent,
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(AppRadii.surface),
  ),
  textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
    fontSize: AppTypeScale.control,
    fontWeight: AppWeight.font(AppWeight.regular),
    fontVariations: AppWeight.wght(AppWeight.regular),
    letterSpacing: -0.1,
  ),
);

ButtonStyle _quietButtonStyle(BuildContext context) => TextButton.styleFrom(
  minimumSize: Size(0, AppControlMetrics.buttonHeight),
  padding: const EdgeInsets.symmetric(horizontal: 9),
  tapTargetSize: AppControlMetrics.iconButtonTapTargetSize,
  textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
    fontSize: AppTypeScale.caption,
    fontWeight: AppWeight.font(AppWeight.regular),
    fontVariations: AppWeight.wght(
      AppWeight.regular,
      size: AppTypeScale.caption,
    ),
  ),
);

/// Pro Lifetime and its price, side by side, the price at the end. When the
/// text is too large for the two to share a line without breaking a word,
/// the price goes under the name, and a price wider than the card itself
/// shrinks to fit it rather than lose its end.
class _OfferHeading extends StatelessWidget {
  const _OfferHeading({
    required this.price,
    required this.web,
    required this.failed,
  });

  final String? price;
  final bool web;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final titleStyle = TextStyle(
      fontSize: AppTypeScale.title,
      fontWeight: AppWeight.font(AppWeight.regular),
      fontVariations: AppWeight.wght(AppWeight.regular),
      letterSpacing: -0.15,
      color: palette.textPrimary,
    );
    final subtitleStyle = TextStyle(
      fontSize: AppTypeScale.caption,
      color: palette.textSecondary,
    );
    final priceStyle = TextStyle(
      fontSize: AppPlatform.hasPointer ? 25 : 28,
      fontWeight: AppWeight.font(AppWeight.regular),
      fontVariations: AppWeight.wght(AppWeight.regular),
      letterSpacing: -0.6,
      color: palette.textPrimary,
    );
    final checkoutStyle = TextStyle(
      fontSize: AppTypeScale.caption,
      height: 1.3,
      color: palette.textSecondary,
    );
    final waitingStyle = TextStyle(
      fontSize: AppTypeScale.caption,
      color: palette.textTertiary,
    );
    final priceScaler = displayTextScaler(context);
    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Pro Lifetime', style: titleStyle),
        const SizedBox(height: 4),
        Text('One-time purchase', style: subtitleStyle),
      ],
    );
    Widget amount(TextAlign align) => switch (price) {
      final price? => Text(
        price,
        key: const ValueKey('pro-price'),
        textAlign: align,
        textScaler: priceScaler,
        style: priceStyle,
      ),
      null when web => Text(
        'Price shown\nat checkout',
        key: const ValueKey('pro-price'),
        textAlign: align,
        style: checkoutStyle,
      ),
      null => Text(
        failed ? 'Unavailable' : 'Checking…',
        textAlign: align,
        style: waitingStyle,
      ),
    };
    return LayoutBuilder(
      builder: (context, constraints) {
        final amountWidth = switch (price) {
          final price? => textWidth(
            context,
            price,
            priceStyle,
            scaler: priceScaler,
          ),
          null when web => math.max(
            textWidth(context, 'Price shown', checkoutStyle),
            textWidth(context, 'at checkout', checkoutStyle),
          ),
          null => textWidth(
            context,
            failed ? 'Unavailable' : 'Checking…',
            waitingStyle,
          ),
        };
        // Larger text: beside the price only while the name keeps to one
        // line; at the normal size, while no word of it breaks.
        final words = !textEnlarged(context);
        final nameWidth = math.max(
          textWidth(context, 'Pro Lifetime', titleStyle, words: words),
          textWidth(context, 'One-time purchase', subtitleStyle, words: words),
        );
        if (nameWidth + 16 + amountWidth <= constraints.maxWidth) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: name),
              const SizedBox(width: 16),
              amount(TextAlign.end),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            name,
            const SizedBox(height: 8),
            if (amountWidth > constraints.maxWidth)
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: amount(TextAlign.start),
              )
            else
              amount(TextAlign.start),
          ],
        );
      },
    );
  }
}

/// The store gave no prices, and a way to ask again: on one line while
/// both fit it, the way to ask again under the words when they don't.
class _NoAnswer extends StatelessWidget {
  const _NoAnswer({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final words = 'No answer from $storeName.';
    final style = TextStyle(
      fontSize: AppTypeScale.caption,
      color: palette.textSecondary,
    );
    final retry = TextButton(
      key: const ValueKey('pro-offers-retry'),
      style: _quietButtonStyle(context),
      onPressed: onRetry,
      child: const Text('Try again'),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final buttonStyle = _quietButtonStyle(context).textStyle?.resolve({});
        final fits =
            textWidth(context, words, style, words: true) +
                textWidth(context, 'Try again', buttonStyle) +
                18 <=
            constraints.maxWidth;
        if (!fits) {
          return Column(
            children: [
              Text(words, textAlign: TextAlign.center, style: style),
              retry,
            ],
          );
        }
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(child: Text(words, style: style)),
            retry,
          ],
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.asSheet, required this.onClose});

  final bool asSheet;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final closeExtent = AppPlatform.hasPointer ? 30.0 : 44.0;
    final grabber = asSheet && !inTouchCard(context);
    return SizedBox(
      height: grabber ? 66 : 52,
      child: Stack(
        children: [
          if (grabber)
            Positioned(
              top: 10,
              left: 0,
              right: 0,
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
          PositionedDirectional(
            top: grabber ? 18 : 12,
            end: 16,
            child: IconButton(
              tooltip: 'Close',
              style:
                  IconButton.styleFrom(
                    fixedSize: Size.square(closeExtent),
                    minimumSize: Size.square(closeExtent),
                    maximumSize: Size.square(closeExtent),
                    padding: EdgeInsets.zero,
                    shape: const CircleBorder(),
                  ).copyWith(
                    backgroundColor: KapyTheme.fillStates(
                      palette.selectedBackground,
                      ink: palette.textPrimary,
                      disabled: palette.selectedBackground,
                    ),
                  ),
              onPressed: onClose,
              icon: KapyIcon(
                KapyIcons.closeRounded,
                size: AppPlatform.hasPointer ? 16 : 19,
                color: palette.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.isPro, this.devices});

  final bool isPro;

  /// How many devices Pro syncs on, once the server limits them.
  final int? devices;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final accent = Theme.of(context).colorScheme.primary;
    return Column(
      children: [
        Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.08),
            border: Border.all(color: context.palette.controlBorder),
            shape: BoxShape.circle,
          ),
          child: KapyIcon(
            isPro ? KapyIcons.checkRounded : KapyIcons.infiniteRounded,
            size: 22,
            color: accent,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Kapy Notes Pro',
          style: TextStyle(
            fontSize: AppTypeScale.control,
            fontWeight: AppWeight.font(AppWeight.regular),
            fontVariations: AppWeight.wght(AppWeight.regular),
            color: palette.accentText,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          isPro ? 'Pro is yours.' : 'Write without limits.',
          textAlign: TextAlign.center,
          textScaler: displayTextScaler(context),
          style: TextStyle(
            fontSize: AppPlatform.hasPointer ? 28 : 32,
            fontWeight: AppWeight.font(AppWeight.regular),
            fontVariations: AppWeight.wght(AppWeight.regular),
            letterSpacing: -0.8,
            height: 1.1,
            color: palette.textPrimary,
          ),
        ),
        const SizedBox(height: 9),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Text(
            isPro
                ? 'Every Pro feature is available on your signed-in devices.'
                : devices == null
                ? 'One purchase unlocks every Pro feature on all your devices.'
                : 'One purchase unlocks every Pro feature on $devices of your '
                      'devices.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: AppTypeScale.body,
              height: 1.45,
              color: palette.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

class _Owned extends StatelessWidget {
  const _Owned();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      key: const ValueKey('pro-owned'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.07),
        border: Border.all(
          color: context.palette.controlBorder,
          width: AppHairline.of(context),
        ),
        borderRadius: BorderRadius.circular(AppRadii.surface),
      ),
      child: Row(
        children: [
          KapyIcon(KapyIcons.checkCircleRounded, size: 22, color: accent),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Pro Lifetime is on this account',
                  style: TextStyle(
                    fontSize: AppTypeScale.title,
                    fontWeight: AppWeight.font(AppWeight.regular),
                    fontVariations: AppWeight.wght(AppWeight.regular),
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Thank you for backing Kapy Notes.',
                  style: TextStyle(
                    fontSize: AppTypeScale.caption,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A signed-in account this device has no answer for yet: just signed in,
/// most often. Said in place of the offer until the server answers, because
/// the answer may be that the account already has Pro or is trying it. As
/// tall as the offer, so the centred sheet holds still when the answer comes.
class _Checking extends StatelessWidget {
  const _Checking();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      key: const ValueKey('pro-checking'),
      constraints: BoxConstraints(
        minHeight: AppPlatform.hasPointer ? 168 : 183,
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(18),
      decoration: _panelDecoration(context, palette),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              'Checking your plan…',
              style: TextStyle(
                fontSize: AppTypeScale.body,
                color: palette.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What a trial is, said while it runs: how long is left, and that it ends by
/// itself with nothing charged and nothing lost.
class _Trying extends StatelessWidget {
  const _Trying({required this.endsAt, required this.daysLeft});

  final DateTime endsAt;
  final int daysLeft;

  static const _months = [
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

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final accent = Theme.of(context).colorScheme.primary;
    final left = daysLeft == 1
        ? 'Last day of your Pro trial'
        : '$daysLeft days left of your Pro trial';
    return Container(
      key: const ValueKey('pro-trial'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.07),
        border: Border.all(
          color: context.palette.controlBorder,
          width: AppHairline.of(context),
        ),
        borderRadius: BorderRadius.circular(AppRadii.surface),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KapyIcon(KapyIcons.hourglassRounded, size: 22, color: accent),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  left,
                  style: TextStyle(
                    fontSize: AppTypeScale.title,
                    fontWeight: AppWeight.font(AppWeight.regular),
                    fontVariations: AppWeight.wght(AppWeight.regular),
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'On ${endsAt.day} ${_months[endsAt.month - 1]}, your account '
                  'switches to Free. You will not be charged, and nothing is '
                  'deleted.',
                  style: TextStyle(
                    fontSize: AppTypeScale.caption,
                    height: 1.4,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Bought here, with no account to put it on yet.
class _OwnedHere extends StatelessWidget {
  const _OwnedHere();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      key: const ValueKey('pro-owned-here'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.07),
        border: Border.all(
          color: context.palette.controlBorder,
          width: AppHairline.of(context),
        ),
        borderRadius: BorderRadius.circular(AppRadii.surface),
      ),
      child: Row(
        children: [
          KapyIcon(KapyIcons.checkCircleRounded, size: 22, color: accent),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Pro Lifetime is on this device',
                  style: TextStyle(
                    fontSize: AppTypeScale.title,
                    fontWeight: AppWeight.font(AppWeight.regular),
                    fontVariations: AppWeight.wght(AppWeight.regular),
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Your notes have no limit here.',
                  style: TextStyle(
                    fontSize: AppTypeScale.caption,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: AppTypeScale.caption,
      fontWeight: AppWeight.font(AppWeight.regular),
      fontVariations: AppWeight.wght(
        AppWeight.regular,
        size: AppTypeScale.caption,
      ),
      color: context.palette.textTertiary,
    ),
  );
}

class _Benefits extends StatelessWidget {
  const _Benefits({
    required this.detail,
    required this.focus,
    required this.trial,
  });

  final String detail;
  final ProFocus focus;

  /// Whether a trial is running or on offer, which has fewer credits than
  /// Pro: said beside Pro's number, so the trial is never read as having it.
  final bool trial;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      decoration: _panelDecoration(context, palette),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                for (final feature in [
                  focus,
                  for (final other in ProFocus.values)
                    if (other != focus && other != ProFocus.voice) other,
                ])
                  switch (feature) {
                    ProFocus.notes => _BenefitRow(
                      key: const ValueKey('pro-benefit-notes'),
                      icon: KapyIcons.noteOutlined,
                      title: 'Unlimited notes, sync and sharing',
                      detail: detail,
                    ),
                    ProFocus.kapyAi => _BenefitRow(
                      key: const ValueKey('pro-benefit-kapy-ai'),
                      icon: KapyIcons.sparklesOutlined,
                      title:
                          'Kapy AI Cloud, $proAiCreditsPerMonth credits a month',
                      detail:
                          'Ask about your notes on your phone, tablet or '
                          'computer. Most questions take one credit.'
                          '${trial ? ' The trial has $trialAiCreditsPerMonth a month.' : ''}',
                    ),
                    ProFocus.voice => const _BenefitRow(
                      key: ValueKey('pro-benefit-voice'),
                      icon: KapyIcons.micRounded,
                      title: 'Online speech to text and summaries',
                      detail:
                          'Quicker than on your device, with 2 hours of '
                          'transcription a month.',
                    ),
                    ProFocus.recaps => const _BenefitRow(
                      key: ValueKey('pro-benefit-recaps'),
                      icon: KapyIcons.recapOutlined,
                      title: 'Monthly and yearly recaps',
                      detail:
                          'A look back at what you wrote and got done, made with '
                          'Kapy AI Cloud credits, or your own AI account if you '
                          'use one.',
                    ),
                  },
              ],
            ),
          ),
          Divider(
            height: 1,
            indent: 16,
            endIndent: 16,
            color: palette.separator,
          ),
          const Padding(padding: EdgeInsets.all(16), child: _Allowances()),
        ],
      ),
    );
  }
}

class _BenefitRow extends StatelessWidget {
  const _BenefitRow({
    super.key,
    required this.icon,
    required this.title,
    required this.detail,
  });

  final KapyIconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final accent = Theme.of(context).colorScheme.primary;
    final titleStyle = TextStyle(
      fontSize: AppTypeScale.body,
      fontWeight: AppWeight.font(AppWeight.regular),
      fontVariations: AppWeight.wght(AppWeight.regular),
      letterSpacing: -0.1,
      color: palette.textPrimary,
    );
    final detailStyle = TextStyle(
      fontSize: AppTypeScale.caption,
      height: 1.4,
      color: palette.textSecondary,
    );
    final mark = Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        shape: BoxShape.circle,
      ),
      child: KapyIcon(icon, size: 18, color: accent),
    );
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: titleStyle),
        const SizedBox(height: 4),
        Text(detail, style: detailStyle),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      // The mark goes above the words once a word would not fit beside it.
      child: LayoutBuilder(
        builder: (context, constraints) {
          final widest = math.max(
            textWidth(context, title, titleStyle, words: true),
            textWidth(context, detail, detailStyle, words: true),
          );
          if (widest + 44 > constraints.maxWidth) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [mark, const SizedBox(height: 10), words],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              mark,
              const SizedBox(width: 12),
              Expanded(child: words),
            ],
          );
        },
      ),
    );
  }
}

/// Storage and transcription, side by side, or one above the other once a
/// word of either would not fit its half.
class _Allowances extends StatelessWidget {
  const _Allowances();

  static const _both = [
    _Allowance(
      value: '1 GB',
      label: 'Encrypted storage',
      comparison: '10× the free plan',
    ),
    _Allowance(
      value: '2 hours',
      label: 'Monthly transcription',
      comparison: '8× the free plan',
    ),
  ];

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final half = (constraints.maxWidth - 25) / 2;
      final widest = [
        for (final allowance in _both) allowance.widestWord(context),
      ].reduce(math.max);
      if (widest <= half) {
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _both.first),
              const VerticalDivider(width: 25, thickness: 1),
              Expanded(child: _both.last),
            ],
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _both.first,
          const Divider(height: 25, thickness: 1),
          _both.last,
        ],
      );
    },
  );
}

class _Allowance extends StatelessWidget {
  const _Allowance({
    required this.value,
    required this.label,
    required this.comparison,
  });

  final String value;
  final String label;
  final String comparison;

  TextStyle _valueStyle(CalcPalette palette) => TextStyle(
    fontSize: AppPlatform.hasPointer ? 22 : 24,
    fontWeight: AppWeight.font(AppWeight.regular),
    fontVariations: AppWeight.wght(AppWeight.regular),
    letterSpacing: -0.5,
    color: palette.textPrimary,
  );

  TextStyle _lineStyle(Color color) =>
      TextStyle(fontSize: AppTypeScale.caption, height: 1.25, color: color);

  /// The least width this can take without breaking a word.
  double widestWord(BuildContext context) {
    final palette = context.palette;
    return [
      textWidth(
        context,
        value,
        _valueStyle(palette),
        words: true,
        scaler: displayTextScaler(context),
      ),
      textWidth(context, label, _lineStyle(palette.textPrimary), words: true),
      textWidth(
        context,
        comparison,
        _lineStyle(palette.textTertiary),
        words: true,
      ),
    ].reduce(math.max);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          textScaler: displayTextScaler(context),
          style: _valueStyle(palette),
        ),
        const SizedBox(height: 4),
        Text(label, style: _lineStyle(palette.textPrimary)),
        const SizedBox(height: 4),
        Text(comparison, style: _lineStyle(palette.textTertiary)),
      ],
    );
  }
}

class _GrowthNote extends StatelessWidget {
  const _GrowthNote();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: KapyIcon(
              KapyIcons.addRounded,
              size: 17,
              color: palette.textTertiary,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              'Need more later? Add storage or transcription with one-time '
              'packs.',
              style: TextStyle(
                fontSize: AppTypeScale.caption,
                height: 1.4,
                color: palette.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Pack extends StatelessWidget {
  const _Pack({
    required this.sku,
    required this.title,
    required this.detail,
    required this.offer,
    required this.enabled,
    required this.busy,
    required this.onBuy,
  });

  final Sku sku;
  final String title;
  final String detail;
  final StoreOffer? offer;
  final bool enabled;
  final bool busy;
  final VoidCallback onBuy;

  @override
  Widget build(BuildContext context) {
    final price = offer?.price;
    return _PackRow(
      title: title,
      detail: detail,
      label: price ?? 'Unavailable',
      button: OutlinedButton(
        key: ValueKey('pro-pack-${sku.id}'),
        style: _packButtonStyle(context),
        onPressed: enabled && price != null ? onBuy : null,
        child: busy
            ? const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(price ?? 'Unavailable'),
      ),
    );
  }
}

ButtonStyle _packButtonStyle(BuildContext context) => OutlinedButton.styleFrom(
  minimumSize: Size(0, AppPlatform.hasPointer ? 36 : 44),
  padding: const EdgeInsets.symmetric(horizontal: 12),
  textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
    fontSize: AppTypeScale.control,
    fontWeight: AppWeight.font(AppWeight.regular),
    fontVariations: AppWeight.wght(AppWeight.regular),
  ),
);

/// A pack in "Add to Pro": what it is, with its button at the end, or under
/// the words once the button would leave a word no room.
class _PackRow extends StatelessWidget {
  const _PackRow({
    required this.title,
    required this.detail,
    required this.label,
    required this.button,
  });

  final String title;
  final String detail;

  /// The words on [button], to measure it by.
  final String label;
  final Widget button;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final titleStyle = TextStyle(
      fontSize: AppTypeScale.body,
      fontWeight: AppWeight.font(AppWeight.regular),
      fontVariations: AppWeight.wght(AppWeight.regular),
      color: palette.textPrimary,
    );
    final detailStyle = TextStyle(
      fontSize: AppTypeScale.caption,
      height: 1.4,
      color: palette.textSecondary,
    );
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WholeWordText(title, style: titleStyle),
        const SizedBox(height: 3),
        WholeWordText(detail, style: detailStyle),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final widest = math.max(
            textWidth(context, title, titleStyle, words: true),
            textWidth(context, detail, detailStyle, words: true),
          );
          final buttonWidth =
              textWidth(
                context,
                label,
                _packButtonStyle(context).textStyle?.resolve({}),
              ) +
              26;
          if (widest + 12 + buttonWidth > constraints.maxWidth) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [words, const SizedBox(height: 10), button],
            );
          }
          return Row(
            children: [
              Expanded(child: words),
              const SizedBox(width: 12),
              button,
            ],
          );
        },
      ),
    );
  }
}

/// Talk time, in "Add to Pro": any length, chosen in its own sheet.
class _TalkTimePack extends StatelessWidget {
  const _TalkTimePack({required this.enabled, required this.onChoose});

  final bool enabled;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    return _PackRow(
      title: 'Talk time',
      detail: talkTimeAddOnDetail,
      label: 'Choose',
      button: OutlinedButton(
        key: const ValueKey('pro-pack-talk'),
        style: _packButtonStyle(context),
        onPressed: enabled ? onChoose : null,
        child: const Text('Choose'),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.controlBackground,
        border: Border.all(
          color: palette.controlBorder,
          width: AppHairline.of(context),
        ),
        borderRadius: BorderRadius.circular(AppRadii.surface),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: AppTypeScale.caption,
          height: 1.4,
          color: palette.textPrimary,
        ),
      ),
    );
  }
}
