import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../billing/billing.dart';
import '../../billing/entitlements.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../sync/account.dart';
import '../../sync/auth_api.dart' show SignOutElsewhere;
import '../../sync/device_name.dart';
import '../../sync/key_bundle.dart';
import '../billing/pro_sheet.dart' show buyAndSay;
import '../link/link_parts.dart' show LinkPrimaryButton, LinkQuietButton;
import '../settings_rows.dart';
import '../tasks/task_marks.dart' show uiStyle;
import 'sync_pane.dart' show DevicesGroup, seenAgo;

/// "iPhone", "iPad", "Mac", "PC", "computer": what a sentence about this
/// device's place calls it.
String get placeDeviceWord => AppPlatform.isWindows ? 'PC' : thisDeviceWord;

/// The words every screen about device places shares, from the server's
/// answer and nothing else (KAP-1002).
class DevicePlaceWords {
  const DevicePlaceWords(this.places, {required this.trial, this.price});

  final DevicePlaces places;

  /// The account is trying Pro rather than owning it.
  final bool trial;

  /// What one more device costs here, or null where it can't be bought: a
  /// trial, no price yet, or a store without the product.
  final String? price;

  int get _count => places.places ?? proDevicePlaces;
  bool get _addable => !trial && places.canAdd && price != null;

  /// "Pro covers 3 devices", or the trial's.
  String get covers => trial
      ? 'Your trial covers $_count devices'
      : places.extraPlaces == 0
      ? 'Pro covers $proDevicePlaces devices'
      : 'Pro covers $proDevicePlaces devices, and you added '
            '${places.extraPlaces}';

  /// The choice's heading.
  String get title => trial || places.extraPlaces == 0
      ? covers
      : 'All $_count of your devices are in use';

  /// The choice's sentence under its heading.
  String get choiceBody {
    final add = _addable ? ', or add it for $price, once' : '';
    return 'You’re signed in on ${places.used} already. Sign one out to use '
        'this $placeDeviceWord instead$add. Your notes come over as soon as '
        'it syncs.';
  }

  /// The choice's sentence when the line in the notes list opens it again,
  /// under [cardTitle].
  String get lineChoiceBody {
    final add = _addable ? ', or add it for $price, once' : '';
    return '$covers and you’re using ${places.used}. Sign one out and this '
        '$placeDeviceWord takes its place$add.';
  }

  /// The card at the top of Account & sync, and the line in the notes list.
  String get cardTitle => 'This $placeDeviceWord isn’t syncing yet';
  String get cardBody {
    final add = _addable ? ' or add this $placeDeviceWord' : '';
    return '$covers and you’re using ${places.used}. Everything you write '
        'here stays on it and syncs once you sign one out$add.';
  }

  String get line => trial || places.extraPlaces == 0
      ? 'Not syncing yet · $covers'
      : 'Not syncing yet · All $_count devices in use';

  /// The main button that buys this device its place.
  String? get addLabel => !_addable
      ? null
      : AppPlatform.isDesktop
      ? 'Add this $placeDeviceWord for $price'
      : 'Add this $placeDeviceWord · $price';

  static String get paidOnce => AppPlatform.isDesktop
      ? 'Paid once in your browser. It stays with your account.'
      : 'Paid once. It stays with your account.';

  /// Under the Devices group in Account & sync.
  String get footer {
    if (places.places == null) return 'Your Pro has no device limit.';
    if (places.waiting) {
      return 'Sign one out and this $placeDeviceWord takes its place.';
    }
    if (trial) return '$covers. With Pro Lifetime you can add more.';
    if (places.extraPlaces > 0) return '$covers.';
    return places.used >= _count
        ? '$covers. Sign one out to make room for another.'
        : '$covers.';
  }
}

/// The words for [billing]'s places, or null while nothing limits them.
DevicePlaceWords? devicePlaceWords(Billing billing) {
  final places = billing.devicePlaces;
  if (places == null) return null;
  return DevicePlaceWords(
    places,
    trial: billing.trialRunning,
    price: billing.canAddDevice ? billing.devicePrice : null,
  );
}

/// "4th", "5th": the device one more place would be for.
String ordinal(int n) {
  final teen = n % 100 >= 11 && n % 100 <= 13;
  final suffix = teen
      ? 'th'
      : switch (n % 10) {
          1 => 'st',
          2 => 'nd',
          3 => 'rd',
          _ => 'th',
        };
  return '$n$suffix';
}

/// Which account's choice was put away with Not now in this run, so a
/// computer's Account & sync shows its card instead from then on.
final Set<String> _choiceSetAside = {};

bool deviceChoiceSetAside(Account account) =>
    _choiceSetAside.contains(account.user?.id);

/// On a phone, the choice as a page of its own: right after signing in on a
/// device that waits, and from the line in the notes list. It closes itself
/// once this device has a place.
Future<void> showDeviceChoice(
  BuildContext context, {
  required Account account,
  bool afterSignIn = false,
}) {
  final billing = account.billing;
  if (billing == null) return Future.value();
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (context) => _ChoicePage(
        account: account,
        billing: billing,
        afterSignIn: afterSignIn,
      ),
    ),
  );
}

class _ChoicePage extends StatefulWidget {
  const _ChoicePage({
    required this.account,
    required this.billing,
    required this.afterSignIn,
  });

  final Account account;
  final Billing billing;
  final bool afterSignIn;

  @override
  State<_ChoicePage> createState() => _ChoicePageState();
}

class _ChoicePageState extends State<_ChoicePage> {
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    widget.billing.addListener(_changed);
  }

  @override
  void dispose() {
    widget.billing.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (widget.billing.deviceWaiting) return;
    _close();
  }

  void _close() {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Material(
    color: context.palette.sidebarBackground,
    child: SafeArea(
      child: DeviceChoice(
        account: widget.account,
        billing: widget.billing,
        dismissLabel: widget.afterSignIn ? 'Not now' : 'Close',
        fromLine: !widget.afterSignIn,
        onDismiss: _close,
      ),
    ),
  );
}

/// The choice a device that waits for a place is given: the devices that
/// hold one, each with Sign out, and one main action, adding this device or,
/// on a trial, Pro Lifetime. A page of its own on a phone, and in place of
/// Account & sync on a computer.
class DeviceChoice extends StatefulWidget {
  const DeviceChoice({
    super.key,
    required this.account,
    required this.billing,
    required this.dismissLabel,
    required this.onDismiss,
    this.fromLine = false,
    this.now,
  });

  final Account account;
  final Billing billing;
  final String dismissLabel;
  final VoidCallback onDismiss;

  /// Opened again from the line in the notes list, so it leads with why this
  /// device isn't syncing rather than with what Pro covers.
  final bool fromLine;

  /// For a test; the clock otherwise.
  final DateTime? now;

  @override
  State<DeviceChoice> createState() => _DeviceChoiceState();
}

class _DeviceChoiceState extends State<DeviceChoice> {
  List<SyncDevice>? _devices;
  DevicePlaces? _heard;
  final Set<String> _signingOut = {};

  Billing get _billing => widget.billing;

  @override
  void initState() {
    super.initState();
    _heard = _billing.devicePlaces;
    _billing.addListener(_changed);
    unawaited(_load());
    if (!_billing.usesWebCheckout &&
        _billing.offers.isEmpty &&
        !_billing.offersLoading) {
      unawaited(_billing.loadOffers());
    }
  }

  @override
  void dispose() {
    _billing.removeListener(_changed);
    super.dispose();
  }

  /// The places changed (a device signed out, one more bought, a refund), so
  /// which devices hold them is read again.
  void _changed() {
    final now = _billing.devicePlaces;
    if (now != _heard) {
      _heard = now;
      unawaited(_load());
    }
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final devices = await widget.account.devices();
    if (mounted && devices != null) setState(() => _devices = devices);
  }

  /// Signs [device] out at once, keeping its notes, as the note under the
  /// list says: its place goes to the device that has waited longest.
  Future<void> _signOut(SyncDevice device) async {
    final id = device.id;
    if (id == null || !_signingOut.add(id)) return;
    setState(() {});
    final name = DevicesGroup.nameOf(device);
    final progress = Toast.showProgress(context, 'Signing out $name…');
    final result = await widget.account.signOutDevice(device);
    _signingOut.remove(id);
    if (!mounted) return;
    switch (result) {
      case SignOutElsewhere.done:
        progress.success('$name signed out');
        setState(() => _devices = [...?_devices]..remove(device));
        // The server tells this device's socket too; asking here as well
        // means a device without one learns it at once.
        unawaited(_billing.placesMayHaveChanged());
        widget.account.sync?.recheckCoverage();
        unawaited(_load());
      case SignOutElsewhere.sessionEnded:
        progress.error("This device's session has ended. Sign in again.");
      case SignOutElsewhere.failed:
        progress.error('Couldn’t reach Kapy cloud. Try again.');
    }
  }

  void _add() =>
      unawaited(buyAndSay(context, _billing, Sku.device1, inSheet: false));

  void _getPro() =>
      unawaited(buyAndSay(context, _billing, Sku.proLifetime, inSheet: false));

  @override
  Widget build(BuildContext context) {
    final words = devicePlaceWords(_billing);
    if (words == null || !words.places.waiting) return const SizedBox.shrink();
    final desktop = AppPlatform.isDesktop;
    if (desktop && _billing.addingDeviceInBrowser) {
      return _BrowserWait(billing: _billing);
    }
    final palette = context.palette;
    final touch = !AppPlatform.hasPointer;
    final held = [
      for (final device in _devices ?? const <SyncDevice>[])
        if (!device.current && device.hasPlace == true) device,
    ];
    final trial = words.trial;
    final proPrice = desktop
        ? _billing.webPrice?.label
        : _billing.offerFor(Sku.proLifetime)?.price;
    final String? main;
    final VoidCallback? onMain;
    final String? caption;
    if (trial) {
      main = !_billing.canPurchase
          ? null
          : proPrice == null
          ? 'Get Pro Lifetime'
          : desktop
          ? 'Get Pro Lifetime for $proPrice'
          : 'Get Pro Lifetime · $proPrice';
      onMain = _billing.activity == BillingActivity.idle ? _getPro : null;
      final each = _billing.devicePrice;
      caption = each == null
          ? 'With Pro Lifetime you can add more devices.'
          : 'With Pro Lifetime you can add more devices, $each each.';
    } else {
      main = words.addLabel;
      onMain = _billing.activity == BillingActivity.idle ? _add : null;
      caption = main == null ? null : DevicePlaceWords.paidOnce;
    }
    final accent = Theme.of(context).colorScheme.primary;
    final hero = Column(
      children: [
        Container(
          width: touch ? 56 : 52,
          height: touch ? 56 : 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: KapyIcon(
            AppPlatform.isMobile
                ? KapyIcons.smartPhoneOutlined
                : AppPlatform.isMacOS
                ? KapyIcons.laptopOutlined
                : KapyIcons.computerOutlined,
            size: touch ? 24 : 22,
            color: accent,
          ),
        ),
        SizedBox(height: touch ? 18 : 14),
        Text(
          widget.fromLine ? words.cardTitle : words.title,
          key: const ValueKey('device-choice-title'),
          textAlign: TextAlign.center,
          style: chromeStyle(
            size: touch ? 26 : 22,
            line: touch ? 32 : 28,
            weight: AppWeight.semibold,
            color: palette.textPrimary,
          ),
        ),
        SizedBox(height: touch ? 12 : 10),
        Text(
          widget.fromLine ? words.lineChoiceBody : words.choiceBody,
          key: const ValueKey('device-choice-body'),
          textAlign: TextAlign.center,
          style: chromeStyle(
            size: touch ? 16 : 14,
            line: touch ? 22 : 20,
            weight: AppWeight.regular,
            color: palette.textSecondary,
          ),
        ),
      ],
    );
    final list = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsLabel(
          'Your devices',
          action: PlacesCount(
            used: words.places.used,
            places: words.places.places,
          ),
        ),
        SettingsGroup(
          children: [
            for (final (index, device) in held.indexed)
              _row(context, index, device),
          ],
        ),
        const SettingsNote(
          'A device you sign out keeps the notes already on it.',
        ),
      ],
    );
    final actions = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: touch
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.center,
      children: [
        if (main != null) ...[
          LinkPrimaryButton(
            key: const ValueKey('device-choice-main'),
            label: main,
            onPressed: onMain,
            phone: touch,
          ),
          if (caption != null) ...[
            const SizedBox(height: 8),
            Text(
              caption,
              key: const ValueKey('device-choice-caption'),
              textAlign: TextAlign.center,
              style: chromeStyle(
                size: touch ? 13 : 12,
                line: touch ? 18 : 16,
                weight: AppWeight.regular,
                color: palette.textTertiary,
              ),
            ),
          ],
          const SizedBox(height: 6),
        ],
        LinkQuietButton(
          key: const ValueKey('device-choice-dismiss'),
          label: widget.dismissLabel,
          onPressed: widget.onDismiss,
          phone: touch,
        ),
      ],
    );
    if (touch) {
      return Column(
        key: const ValueKey('device-choice'),
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 32, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: hero,
                  ),
                  const SizedBox(height: 26),
                  list,
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: actions,
          ),
        ],
      );
    }
    return Center(
      key: const ValueKey('device-choice'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              hero,
              const SizedBox(height: 22),
              list,
              const SizedBox(height: 22),
              actions,
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, int index, SyncDevice device) {
    final palette = context.palette;
    final touch = !AppPlatform.hasPointer;
    final seen = seenAgo(device.lastSeenAt, now: widget.now);
    final button = SettingsRowButton(
      key: ValueKey('device-choice-sign-out-$index'),
      label: 'Sign out',
      padded: touch,
      onPressed: _signingOut.contains(device.id)
          ? null
          : () => unawaited(_signOut(device)),
    );
    return SettingsRow(
      key: ValueKey('device-choice-$index'),
      leading: KapyIcon(
        DevicesGroup.markFor(device.platform),
        size: touch ? 20 : 16,
        color: palette.textSecondary,
      ),
      title: DevicesGroup.nameOf(device),
      subtitle: touch ? seen : null,
      trailing: touch
          ? button
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SettingsValue(seen, chevron: false),
                const SizedBox(width: 10),
                button,
              ],
            ),
    );
  }
}

/// "3 of 3", at the end of a devices heading.
class PlacesCount extends StatelessWidget {
  const PlacesCount({super.key, required this.used, required this.places});

  final int used;
  final int? places;

  @override
  Widget build(BuildContext context) {
    final places = this.places;
    if (places == null) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(right: SettingsMetrics.inset),
      child: Text(
        '${used > places ? places : used} of $places',
        key: const ValueKey('devices-count'),
        style: chromeStyle(
          size: SettingsMetrics.headingSize,
          line: SettingsMetrics.headingLine,
          weight: AppWeight.regular,
          color: context.palette.textTertiary,
          tabular: true,
        ),
      ),
    );
  }
}

/// A computer, while checkout for one more device is open in the browser:
/// it starts syncing by itself when the payment goes through.
class _BrowserWait extends StatelessWidget {
  const _BrowserWait({required this.billing});

  final Billing billing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final accent = Theme.of(context).colorScheme.primary;
    return Center(
      key: const ValueKey('device-browser-wait'),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.symmetric(vertical: 96),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  color: accent,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Finish in your browser',
              style: chromeStyle(
                size: 22,
                line: 28,
                weight: AppWeight.semibold,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Checkout opened in your browser. This $placeDeviceWord starts '
              'syncing as soon as the payment goes through.',
              textAlign: TextAlign.center,
              style: chromeStyle(
                size: 14,
                line: 20,
                weight: AppWeight.regular,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SettingsRowButton(
                  key: const ValueKey('device-browser-again'),
                  label: 'Open checkout again',
                  onPressed: billing.activity == BillingActivity.idle
                      ? () => unawaited(
                          buyAndSay(
                            context,
                            billing,
                            Sku.device1,
                            inSheet: false,
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 8),
                SettingsRowButton(
                  key: const ValueKey('device-browser-cancel'),
                  label: 'Cancel',
                  onPressed: billing.stopWaitingForBrowser,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// At the top of Account & sync while this device waits: why it isn't
/// syncing, and adding it, one step away.
class WaitingCard extends StatelessWidget {
  const WaitingCard({super.key, required this.billing});

  final Billing billing;

  @override
  Widget build(BuildContext context) {
    final words = devicePlaceWords(billing);
    if (words == null || !words.places.waiting) return const SizedBox.shrink();
    final palette = context.palette;
    final touch = !AppPlatform.hasPointer;
    final add = words.addLabel;
    final onAdd = billing.activity == BillingActivity.idle
        ? () => unawaited(
            buyAndSay(context, billing, Sku.device1, inSheet: false),
          )
        : null;
    final icon = KapyIcon(
      KapyIcons.cloudOffRounded,
      size: touch ? 18 : 15,
      color: palette.textSecondary,
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          words.cardTitle,
          key: const ValueKey('waiting-card-title'),
          style: chromeStyle(
            size: SettingsMetrics.titleSize,
            line: SettingsMetrics.titleLine,
            weight: AppWeight.semibold,
            color: palette.textPrimary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          words.cardBody,
          key: const ValueKey('waiting-card-body'),
          style: chromeStyle(
            size: SettingsMetrics.subtitleSize,
            line: SettingsMetrics.subtitleLine,
            weight: AppWeight.regular,
            color: palette.textSecondary,
          ),
        ),
      ],
    );
    final Widget body;
    if (touch) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.only(top: 2), child: icon),
              const SizedBox(width: 10),
              Expanded(child: text),
            ],
          ),
          if (add != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 44,
              child: FilledButton(
                key: const ValueKey('waiting-card-add'),
                onPressed: onAdd,
                style: FilledButton.styleFrom(
                  backgroundColor: palette.accentFill,
                  foregroundColor: palette.onAccent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(22),
                  ),
                  textStyle: chromeStyle(
                    size: 15,
                    line: 20,
                    weight: AppWeight.medium,
                    color: palette.onAccent,
                  ),
                ),
                child: Text(add),
              ),
            ),
          ],
        ],
      );
    } else {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: icon),
          const SizedBox(width: 10),
          Expanded(child: text),
          if (add != null) ...[
            const SizedBox(width: 12),
            SettingsRowButton(
              key: const ValueKey('waiting-card-add'),
              label: add,
              prominent: true,
              onPressed: onAdd,
            ),
          ],
        ],
      );
    }
    return SettingsGroup(
      key: const ValueKey('waiting-card'),
      children: [
        Padding(padding: EdgeInsets.all(SettingsMetrics.inset), child: body),
      ],
    );
  }
}

/// The notes list's one quiet line while this device waits: why it isn't
/// syncing, opening the choice again.
class WaitingLine extends StatelessWidget {
  const WaitingLine({super.key, required this.billing, required this.onOpen});

  final Billing billing;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: billing,
    builder: (context, _) {
      final words = devicePlaceWords(billing);
      if (words == null || !words.places.waiting) {
        return const SizedBox.shrink();
      }
      final palette = context.palette;
      final style = uiStyle(
        AppTypeScale.small,
        16,
        FontWeight.w400,
        palette.textTertiary,
      );
      return Semantics(
        button: true,
        label: words.line,
        excludeSemantics: true,
        onTap: onOpen,
        child: GestureDetector(
          key: const ValueKey('waiting-line'),
          behavior: HitTestBehavior.opaque,
          onTap: onOpen,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Container(
              height: 32,
              padding: const EdgeInsets.only(left: 10, right: 8),
              decoration: BoxDecoration(
                color: palette.tonalBackground,
                border: Border.all(color: palette.tonalKeyBackground),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  KapyIcon(
                    KapyIcons.cloudOffRounded,
                    size: 14,
                    color: palette.textTertiary,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      words.line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
                  ),
                  const SizedBox(width: 4),
                  KapyIcon(
                    KapyIcons.chevronRightRounded,
                    size: 14,
                    color: palette.textTertiary,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// What follows a device's place through a run of the app: on a phone, the
/// choice right after signing in on a device that waits; everywhere, "This
/// iPhone syncs now" the moment it stops waiting.
class DevicePlacesWatch {
  DevicePlacesWatch({required this.account, required this.contextOf});

  final Account account;

  /// Where a toast or the choice goes; null once there is nowhere.
  final BuildContext? Function() contextOf;

  Billing? _billing;
  String? _user;
  bool _waiting = false;
  bool _signedInHere = false;
  bool _offered = false;
  AccountState? _state;

  void start() {
    account.addListener(_check);
    _check();
  }

  void stop() {
    account.removeListener(_check);
    _billing?.removeListener(_check);
    _billing = null;
  }

  void _check() {
    final billing = account.billing;
    if (!identical(billing, _billing)) {
      _billing?.removeListener(_check);
      _billing = billing?..addListener(_check);
    }
    final state = account.state;
    if (state != _state) {
      // Signing in in this run, rather than a session restored at launch:
      // only then is the choice put in front of somebody unasked.
      if (_state == AccountState.signedOut && state != AccountState.signedOut) {
        _signedInHere = true;
      }
      _state = state;
    }
    final user = account.user?.id;
    if (user != _user) {
      _user = user;
      _waiting = false;
      _offered = false;
    }
    final ready = state == AccountState.ready;
    final waiting = ready && (billing?.deviceWaiting ?? false);
    final was = _waiting;
    _waiting = waiting;
    final toast = was && !waiting && ready && billing?.devicePlaces != null;
    final offer =
        waiting && !was && _signedInHere && !_offered && !AppPlatform.isDesktop;
    if (offer) _offered = true;
    if (!toast && !offer) return;
    // After the frame: a notification can come in the middle of one.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = contextOf();
      if (context == null || !context.mounted) return;
      if (toast) {
        Toast.show(
          context,
          'This $placeDeviceWord syncs now',
          icon: KapyIcons.checkRounded,
        );
      }
      if (offer && (account.billing?.deviceWaiting ?? false)) {
        unawaited(
          showDeviceChoice(context, account: account, afterSignIn: true),
        );
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
}

/// Put the choice away for this run, on a computer: Account & sync shows the
/// card from then on.
void setDeviceChoiceAside(Account account) {
  final user = account.user?.id;
  if (user != null) _choiceSetAside.add(user);
}
