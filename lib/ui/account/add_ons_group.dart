import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../billing/billing.dart';
import '../../billing/entitlements.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../sync/account.dart';
import '../billing/pro_sheet.dart';
import '../billing/talk_time_format.dart';
import '../billing/talk_time_sheet.dart';
import '../pro_crown.dart';
import '../settings_rows.dart';

/// The add-ons Pro Lifetime can buy, each paid once: 5 GB more storage, and
/// 1,000 more minutes of speech to text. Each row has its price from the
/// store and the way to buy it; a free account sees what each is, waiting on
/// Pro, and a computer, which has no store to buy them from, says where to.
///
/// While talk time is on sale it has a row too, whose Choose opens the talk
/// time sheet, on a computer as well: it is sold in the browser there.
class AddOnsGroup extends StatefulWidget {
  const AddOnsGroup({super.key, required this.account});

  final Account account;

  /// Where add-ons are bought, for a device that can't.
  static const where =
      'Buy them in Kapy Notes on an iPhone, iPad or Android phone, paid once. '
      'They’re added to this account everywhere.';

  /// The same, while talk time is listed: that one a computer sells, in the
  /// browser.
  static const whereWithTalk =
      'Storage and speech-to-text minutes are bought in Kapy Notes on an '
      'iPhone, iPad or Android phone; talk time here, in your browser. Each '
      'is paid once and added to this account everywhere.';

  @override
  State<AddOnsGroup> createState() => _AddOnsGroupState();
}

class _AddOnsGroupState extends State<AddOnsGroup> {
  @override
  void initState() {
    super.initState();
    // After the frame: loading notifies, and a notification during the build
    // that drew this would rebuild the page mid-frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final billing = widget.account.billing;
      if (!mounted || billing == null || !billing.canBuyPacks) return;
      if (billing.offerFor(Sku.storage5gb) == null) {
        unawaited(billing.loadOffers());
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.account,
    builder: (context, _) => switch (widget.account.billing) {
      final billing? => ListenableBuilder(
        listenable: billing,
        builder: (context, _) => _contents(context, billing),
      ),
      null => const SizedBox.shrink(),
    },
  );

  Widget _contents(BuildContext context, Billing billing) {
    final plan = billing.entitlements;
    if (plan == null) return const SizedBox.shrink();
    final pro = plan.isPro;
    // Only a computer is sent elsewhere: a phone without its store, such as
    // a build from outside it, just doesn't sell.
    final elsewhere = !billing.canBuyPacks && AppPlatform.isDesktop;
    final where = plan.talkTime != null
        ? AddOnsGroup.whereWithTalk
        : AddOnsGroup.where;
    final note = switch ((pro, elsewhere)) {
      (false, false) => 'Add-ons need Pro Lifetime. Each is paid once.',
      (false, true) => 'Add-ons need Pro Lifetime. $where',
      (true, true) => where,
      _ when billing.offersFailed => null,
      _ => 'Each is paid once, with no subscription.',
    };
    return Column(
      key: const ValueKey('add-ons'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsLabel('Add-ons'),
        SettingsGroup(
          children: [
            for (final sku in const [Sku.storage5gb, Sku.voice1000])
              _AddOnRow(sku: sku, billing: billing, plan: plan),
            if (plan.talkTime != null)
              _TalkTimeRow(billing: billing, plan: plan),
          ],
        ),
        if (note != null)
          SettingsNote(note)
        else
          _PricesFailed(onRetry: () => unawaited(billing.loadOffers())),
      ],
    );
  }
}

class _AddOnRow extends StatelessWidget {
  const _AddOnRow({
    required this.sku,
    required this.billing,
    required this.plan,
  });

  final Sku sku;
  final Billing billing;
  final Entitlements plan;

  bool get _storage => sku == Sku.storage5gb;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final touch = !AppPlatform.hasPointer;
    final quiet = chromeStyle(
      size: touch ? 14 : 12,
      line: 16,
      weight: AppWeight.regular,
      color: palette.textTertiary,
    );
    final bonus = plan.storageBytes - proStorageBytes;
    final credit = plan.speechCreditSeconds;
    final full = _storage && plan.isPro && !billing.canAddStorage;
    final busy = billing.activeSku == sku;
    var subtitle = switch (sku) {
      _ when full => 'Your account has reached its storage limit.',
      Sku.storage5gb when plan.isPro && bonus > 0 =>
        'You’ve added ${_gb(bonus)} · ${_gb(plan.storageBytes)} in all',
      Sku.storage5gb => 'Added to your storage for good',
      _ when credit > 0 => '${_count(credit ~/ 60)} of your extra minutes left',
      _ => 'Used after your 2 hours a month. They never run out.',
    };
    final offer = billing.offerFor(sku);
    final Widget? trailing;
    if (!plan.isPro) {
      trailing = Row(
        key: ValueKey('add-on-locked-${sku.id}'),
        mainAxisSize: MainAxisSize.min,
        children: [
          const ProCrown(size: 12),
          const SizedBox(width: 6),
          Text('With Pro', style: quiet),
        ],
      );
    } else if (!billing.canBuyPacks) {
      trailing = !AppPlatform.isDesktop
          ? null
          : Row(
              key: ValueKey('add-on-elsewhere-${sku.id}'),
              mainAxisSize: MainAxisSize.min,
              children: [
                KapyIcon(
                  KapyIcons.smartPhoneOutlined,
                  size: 14,
                  color: palette.textTertiary,
                ),
                const SizedBox(width: 6),
                Text('On your phone', style: quiet),
              ],
            );
    } else if (busy) {
      if (touch) subtitle = 'Waiting…';
      trailing = Row(
        key: ValueKey('add-on-busy-${sku.id}'),
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(
              strokeWidth: 1.5,
              color: palette.textTertiary,
            ),
          ),
          if (!touch) ...[
            const SizedBox(width: 8),
            Text('Waiting…', style: quiet),
          ],
        ],
      );
    } else if (offer == null || full) {
      trailing = null;
    } else {
      final onBuy = billing.activeSku != null
          ? null
          : () => unawaited(buyAndSay(context, billing, sku, inSheet: false));
      final owned = _storage ? bonus > 0 : credit > 0;
      // A phone has room for one control, so the price is the button, as
      // the App Store draws it; a computer says the price, then Buy.
      trailing = touch
          ? Semantics(
              label: 'Buy, ${offer.price}',
              excludeSemantics: true,
              button: true,
              child: SettingsRowButton(
                key: ValueKey('add-on-buy-${sku.id}'),
                label: offer.price,
                onPressed: onBuy,
                padded: true,
              ),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  offer.price,
                  style: chromeStyle(
                    size: SettingsMetrics.titleSize,
                    line: SettingsMetrics.titleLine,
                    weight: AppWeight.regular,
                    color: palette.textSecondary,
                    tabular: true,
                  ),
                ),
                const SizedBox(width: 10),
                SettingsRowButton(
                  key: ValueKey('add-on-buy-${sku.id}'),
                  label: switch (sku) {
                    _ when !owned => 'Buy',
                    Sku.storage5gb => 'Add 5 GB',
                    _ => 'Buy more',
                  },
                  onPressed: onBuy,
                ),
              ],
            );
    }
    return SettingsRow(
      key: ValueKey('add-on-${sku.id}'),
      leading: _AddOnTile(sku, size: touch ? 30 : 28),
      title: _storage ? '5 GB more storage' : '1,000 minutes of speech to text',
      subtitle: subtitle,
      trailing: trailing,
    );
  }

  static String _gb(int bytes) {
    final gb = bytes / proStorageBytes;
    return gb == gb.roundToDouble()
        ? '${gb.round()} GB'
        : '${gb.toStringAsFixed(1)} GB';
  }

  static String _count(int value) => value.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
}

/// Talk time: any length, chosen in its own sheet. Waits on Pro like the
/// packs.
class _TalkTimeRow extends StatelessWidget {
  const _TalkTimeRow({required this.billing, required this.plan});

  final Billing billing;
  final Entitlements plan;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final touch = !AppPlatform.hasPointer;
    final Widget? trailing;
    if (!plan.isPro) {
      trailing = Row(
        key: const ValueKey('add-on-locked-talk'),
        mainAxisSize: MainAxisSize.min,
        children: [
          const ProCrown(size: 12),
          const SizedBox(width: 6),
          Text(
            'With Pro',
            style: chromeStyle(
              size: touch ? 14 : 12,
              line: 16,
              weight: AppWeight.regular,
              color: palette.textTertiary,
            ),
          ),
        ],
      );
    } else if (!billing.canPurchase) {
      trailing = null;
    } else {
      trailing = SettingsRowButton(
        key: const ValueKey('add-on-choose-talk'),
        label: 'Choose',
        padded: touch,
        onPressed: billing.activity == BillingActivity.idle
            ? () => unawaited(
                showTalkTimeSheet(
                  context,
                  billing: billing,
                  from: TalkTimeFrom.settings,
                ),
              )
            : null,
      );
    }
    return SettingsRow(
      key: const ValueKey('add-on-talk'),
      leading: _AddOnTile(null, size: touch ? 30 : 28),
      title: 'Talk time',
      subtitle: talkTimeAddOnDetail,
      trailing: trailing,
    );
  }
}

/// An add-on's tile, in the family of Settings' own: blue for storage, rose
/// for speech to text, and orange for talk time (a null [sku]).
class _AddOnTile extends StatelessWidget {
  const _AddOnTile(this.sku, {required this.size});

  final Sku? sku;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (top, bottom, icon) = switch (sku) {
      Sku.storage5gb => (
        const Color(0xFF3D9BFF),
        const Color(0xFF0A74F0),
        KapyIcons.hardDriveOutlined,
      ),
      Sku.voice1000 => (
        const Color(0xFFFF5C7A),
        const Color(0xFFF0325A),
        KapyIcons.audioWaveOutlined,
      ),
      _ => (
        const Color(0xFFFF9F43),
        const Color(0xFFF07A1A),
        KapyIcons.micRounded,
      ),
    };
    final round = AppPlatform.isAndroid;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, bottom],
        ),
        shape: round ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: round ? null : BorderRadius.circular(size * 0.25),
      ),
      child: KapyIcon.onTile(icon, size: size * 0.64),
    );
  }
}

/// The note when the store's prices didn't come, with the way to ask again.
class _PricesFailed extends StatelessWidget {
  const _PricesFailed({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    TextStyle style(Color color) => chromeStyle(
      size: SettingsMetrics.noteSize,
      line: SettingsMetrics.noteLine,
      weight: AppWeight.regular,
      color: color,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        SettingsMetrics.inset,
        SettingsMetrics.headingGap,
        SettingsMetrics.inset,
        0,
      ),
      child: Row(
        children: [
          Text('Prices didn’t load. ', style: style(palette.textTertiary)),
          Semantics(
            button: true,
            child: GestureDetector(
              key: const ValueKey('add-ons-retry'),
              onTap: onRetry,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Text('Try again', style: style(palette.accentText)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
