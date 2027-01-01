import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../billing/entitlements.dart' show DevicePlaces;
import '../../core/haptics.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../images/camera_capture.dart' show CameraPhone;
import '../../sync/account.dart' show Account, AccountState;
import '../../sync/link_flow.dart';
import '../editor/editor_context_menu.dart' show kapyTextFieldMenu;
import '../hidden_notes_gate.dart';
import '../settings_rows.dart';
import '../sharing_sheet.dart';
import '../touch_sheet.dart' show showSheetOrDialog;
import 'link_join.dart' show LinkRoundBack;
import 'link_parts.dart';
import 'link_scanner.dart';

/// The system unlock a yes needs, where the device has one: Face ID, Touch
/// ID, Windows Hello or the device code. Linux has none, and a device with no
/// lock set up has nothing to ask, so both go ahead on the prompt alone.
Future<bool> confirmWithDeviceUnlock(DeviceAuthenticator authenticator) async {
  if (AppPlatform.isLinux) return true;
  final result = await authenticator.authenticate();
  return result == DeviceAuthenticationResult.authenticated ||
      result == DeviceAuthenticationResult.unavailable;
}

DeviceAuthenticator _defaultAuthenticator() =>
    LocalDeviceAuthenticator(null, 'Link a device');

/// The answer to "Link the device you just scanned?": whether to link, and
/// whether to copy this device's settings once.
typedef LinkAnswer = ({bool link, bool copySettings});

/// Asks before anything moves: a dialog on a computer, a sheet on a phone.
/// It closes by itself, with null, once the link stops waiting for it.
///
/// With every one of the account's device [places] in use, it says first, in
/// one line, that the new device will wait; Link stays the main action.
Future<LinkAnswer?> showLinkPrompt(
  BuildContext context, {
  required ApprovingLink link,
  required DeviceAuthenticator authenticator,
  DevicePlaces? places,
}) => showSheetOrDialog<LinkAnswer>(
  context,
  builder: (asSheet) => _LinkPrompt(
    link: link,
    asSheet: asSheet,
    authenticator: authenticator,
    places: places,
  ),
);

/// The line before Link when the new device would wait for a place, or null
/// while there is room, or nothing limits the account's devices.
String? linkWaitsLine(DevicePlaces? places) {
  final count = places?.places;
  if (places == null || count == null || places.used < count) return null;
  final add = places.canAdd ? ' or add it' : '';
  return 'You’re using $count of $count devices. After linking, it waits to '
      'sync until you sign one out$add.';
}

class _LinkPrompt extends StatefulWidget {
  const _LinkPrompt({
    required this.link,
    required this.asSheet,
    required this.authenticator,
    this.places,
  });

  final DevicePlaces? places;
  final ApprovingLink link;
  final bool asSheet;
  final DeviceAuthenticator authenticator;

  @override
  State<_LinkPrompt> createState() => _LinkPromptState();
}

class _LinkPromptState extends State<_LinkPrompt> {
  bool _copySettings = true;
  bool _busy = false;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    widget.link.addListener(_changed);
  }

  @override
  void deactivate() {
    widget.link.removeListener(_changed);
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    widget.link.addListener(_changed);
  }

  void _changed() {
    if (widget.link.value.phase == LinkPhase.asking || _closed) return;
    _close(null);
  }

  void _close(LinkAnswer? answer) {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop(answer);
  }

  Future<void> _link() async {
    setState(() => _busy = true);
    final ok = await confirmWithDeviceUnlock(widget.authenticator);
    if (!mounted) return;
    if (!ok) return setState(() => _busy = false);
    _close((link: true, copySettings: _copySettings));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final phone = widget.asSheet;
    final peer = widget.link.value.peer;
    final title = linkPromptTitle(widget.link.value.via);
    final says = linkPromptSays(peer);
    final settings = Semantics(
      toggled: _copySettings,
      label: 'Your settings, copied once',
      child: InkWell(
        key: const ValueKey('link-copy-settings'),
        borderRadius: BorderRadius.circular(AppRadii.control),
        onTap: _busy
            ? null
            : () {
                setState(() => _copySettings = !_copySettings);
                Haptics.switched();
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: ExcludeSemantics(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your settings',
                        style: chromeStyle(
                          size: SettingsMetrics.titleSize,
                          line: SettingsMetrics.titleLine,
                          weight: AppWeight.regular,
                          color: p.textPrimary,
                        ),
                      ),
                      Text(
                        'Copied once',
                        style: chromeStyle(
                          size: SettingsMetrics.subtitleSize,
                          line: SettingsMetrics.subtitleLine,
                          weight: AppWeight.regular,
                          color: p.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                SettingsSwitch(value: _copySettings, enabled: !_busy),
              ],
            ),
          ),
        ),
      ),
    );
    final yes = LinkPrimaryButton(
      key: const ValueKey('link-approve'),
      label: 'Link',
      onPressed: _busy ? null : () => unawaited(_link()),
      phone: phone,
    );
    final no = phone
        ? LinkQuietButton(
            key: const ValueKey('link-decline'),
            label: 'Don’t link',
            onPressed: _busy
                ? null
                : () => _close((link: false, copySettings: false)),
            phone: true,
          )
        : SizedBox(
            height: 36,
            child: FilledButton(
              key: const ValueKey('link-decline'),
              onPressed: _busy
                  ? null
                  : () => _close((link: false, copySettings: false)),
              style: FilledButton.styleFrom(
                backgroundColor: p.controlBackground,
                foregroundColor: p.textPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
                textStyle: chromeStyle(
                  size: 14,
                  line: 20,
                  weight: AppWeight.medium,
                  color: p.textPrimary,
                ),
              ),
              child: const Text('Don’t link'),
            ),
          );
    final body = Column(
      key: const ValueKey('link-prompt'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KapyIcon(
          linkPeerIsPhone(peer)
              ? KapyIcons.smartPhoneOutlined
              : KapyIcons.laptopOutlined,
          size: phone ? 28 : 22,
          color: p.textSecondary,
        ),
        SizedBox(height: phone ? 14 : 10),
        Text(
          title,
          textAlign: TextAlign.center,
          style: chromeStyle(
            size: phone ? 22 : 16,
            line: phone ? 28 : 22,
            weight: AppWeight.semibold,
            color: p.textPrimary,
          ),
        ),
        if (says != null)
          Text(
            says,
            key: const ValueKey('link-prompt-says'),
            textAlign: TextAlign.center,
            style: TextRole.secondary.inColor(p.textTertiary),
          ),
        SizedBox(height: phone ? 14 : 12),
        Text(
          'It will be able to read all your notes. Only link it if it’s with '
          'you right now',
          textAlign: TextAlign.center,
          style: phone
              ? TextRole.row.inColor(
                  p.textSecondary,
                  weight: AppWeight.regular,
                  line: 22,
                  touch: true,
                )
              : TextRole.body.inColor(p.textSecondary),
        ),
        if (linkWaitsLine(widget.places) case final waits?) ...[
          SizedBox(height: phone ? 14 : 10),
          Container(
            key: const ValueKey('link-prompt-waits'),
            padding: EdgeInsets.symmetric(
              horizontal: phone ? 12 : 10,
              vertical: phone ? 10 : 8,
            ),
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadii.control),
            ),
            child: Text(
              waits,
              style: TextRole.secondary.inColor(p.textPrimary),
            ),
          ),
        ],
        SizedBox(height: phone ? 14 : 10),
        settings,
        SizedBox(height: phone ? 16 : 14),
        if (phone) ...[
          yes,
          const SizedBox(height: 4),
          no,
        ] else
          Row(
            children: [
              Expanded(child: no),
              const SizedBox(width: 10),
              Expanded(child: yes),
            ],
          ),
      ],
    );
    if (phone) {
      return SharingSheetFrame(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: body,
        ),
      );
    }
    return Dialog(
      backgroundColor: p.cardBackground,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.surface),
      ),
      child: SizedBox(
        width: 340,
        child: Padding(padding: const EdgeInsets.all(20), child: body),
      ),
    );
  }
}

/// A big orange check: the code card, or the phone's sheet, once the new
/// device has what it needs. It grows from 0.8 as the code fades (300 ms).
class LinkSentCheck extends StatelessWidget {
  const LinkSentCheck({super.key, this.size = 44});

  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: reduce ? 150 : 300),
      curve: reduce ? Curves.linear : Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.scale(scale: reduce ? 1 : 0.8 + 0.2 * t, child: child),
      ),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: p.accentFill, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: KapyIcon(
          KapyIcons.checkRounded,
          size: size * 0.5,
          color: p.onAccent,
        ),
      ),
    );
  }
}

/// What the signed-in device's link screens share: the link, asking before a
/// yes, the toasts, and starting over.
mixin _Approving<T extends StatefulWidget> on State<T> {
  Account get account;
  DeviceAuthenticator get authenticator;

  late final ApprovingLink link = account.links!.approving();

  /// The typed code, cleared once the link it read ends either way.
  final field = TextEditingController();
  LinkView? _ended;
  bool _prompting = false;
  LinkView? _toasted;

  LinkView get view => link.value;

  void startApproving() {
    link.addListener(_changed);
    link.visible = true;
  }

  void stopApproving() {
    link.removeListener(_changed);
    link.visible = false;
    if (view.phase != LinkPhase.done) unawaited(link.cancel());
  }

  void _changed() {
    final view = this.view;
    if (view.phase == LinkPhase.asking && !_prompting) {
      unawaited(_ask());
    }
    final ended =
        view.phase == LinkPhase.done || view.phase == LinkPhase.failed;
    if (ended && !identical(view, _ended)) {
      _ended = view;
      field.clear();
    }
    if (view.phase == LinkPhase.failed && !identical(view, _toasted)) {
      _toasted = view;
      final failure = view.failure ?? LinkFailure.other;
      if (approvingFailureToast(failure) case final words?) {
        Toast.show(context, words);
      }
      if (approvingStartsOver(failure)) startOver();
      failed(failure);
    }
    if (mounted) setState(() {});
  }

  Future<void> _ask() async {
    _prompting = true;
    final answer = await showLinkPrompt(
      context,
      link: link,
      authenticator: authenticator,
      places: account.billing?.devicePlaces,
    );
    _prompting = false;
    if (!mounted || view.phase != LinkPhase.asking) return;
    if (answer != null && answer.link) {
      await link.approve(copySettings: answer.copySettings);
    } else {
      await link.decline();
    }
  }

  /// After a no, a second device or no answer: a fresh code, or the camera.
  void startOver();

  /// Any failure, once, after its toast.
  void failed(LinkFailure failure) {}
}

/// Settings › Link a device on a computer: this device's code and one line,
/// with "Type a code" for a new computer, or a phone whose camera is
/// off. A device that isn't unlocked asks for that first.
class LinkDevicePane extends StatelessWidget {
  const LinkDevicePane({
    super.key,
    required this.account,
    required this.onUnlock,
    this.authenticator,
  });

  final Account account;
  final VoidCallback onUnlock;
  final DeviceAuthenticator? authenticator;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: account,
    builder: (context, _) => account.state == AccountState.ready
        ? _CodeCard(
            account: account,
            authenticator: authenticator ?? _defaultAuthenticator(),
          )
        : LinkNotReady(onUnlock: onUnlock, phone: false),
  );
}

/// "Unlock your notes on this device first", in place of the code.
class LinkNotReady extends StatelessWidget {
  const LinkNotReady({super.key, required this.onUnlock, required this.phone});

  final VoidCallback onUnlock;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    const words = 'Unlock your notes on this device first';
    if (phone) {
      return Column(
        key: const ValueKey('link-not-ready'),
        children: [
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  words,
                  textAlign: TextAlign.center,
                  style: linkFailureTitleStyle(p),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: LinkPrimaryButton(
              key: const ValueKey('link-unlock'),
              label: 'Unlock',
              onPressed: onUnlock,
              phone: true,
            ),
          ),
        ],
      );
    }
    return SettingsGroup(
      key: const ValueKey('link-not-ready'),
      children: [
        SettingsRow(
          title: words,
          trailing: SettingsRowButton(
            key: const ValueKey('link-unlock'),
            label: 'Unlock',
            prominent: true,
            onPressed: onUnlock,
          ),
        ),
      ],
    );
  }
}

class _CodeCard extends StatefulWidget {
  const _CodeCard({required this.account, required this.authenticator});

  final Account account;
  final DeviceAuthenticator authenticator;

  @override
  State<_CodeCard> createState() => _CodeCardState();
}

class _CodeCardState extends State<_CodeCard> with _Approving<_CodeCard> {
  bool _typing = false;

  /// This device read a typed code, rather than showing its own.
  bool _read = false;

  /// What the last typed code came to. It stays under the field while a
  /// fresh code of this device's own takes the one the typing voided.
  String? _typedError;

  /// The last code this device showed, drawn dimmed under a failure that
  /// took it away.
  LinkCode? _lastCode;

  void _remember() {
    if (link.value.code case final code?) _lastCode = code;
  }

  final _focus = FocusNode();

  @override
  Account get account => widget.account;
  @override
  DeviceAuthenticator get authenticator => widget.authenticator;

  @override
  void initState() {
    super.initState();
    link.addListener(_remember);
    startApproving();
    unawaited(link.offer());
  }

  @override
  void dispose() {
    link.removeListener(_remember);
    stopApproving();
    field.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  void startOver() {
    _read = false;
    _typedError = null;
    unawaited(link.offer());
  }

  @override
  void failed(LinkFailure failure) {
    if (!_read) return;
    final error = typedCodeError(view);
    if (error == null) return;
    _typedError = error;
    _read = false;
    unawaited(link.offer());
  }

  void _newCode() {
    setState(() {
      _read = false;
      _typedError = null;
    });
    unawaited(link.offer());
  }

  void _submit() {
    final typed = field.text.trim();
    if (typed.isEmpty || view.phase == LinkPhase.working) return;
    setState(() {
      _read = true;
      _typedError = null;
    });
    unawaited(link.readTyped(typed));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final view = this.view;
    final failure = view.phase == LinkPhase.failed ? view.failure : null;
    final typedError = _read ? typedCodeError(view) : _typedError;
    final explained =
        failure != null && typedError == null && !approvingStartsOver(failure);
    final done = view.phase == LinkPhase.done;
    final waiting = switch (view.phase) {
      LinkPhase.claimed || LinkPhase.asking || LinkPhase.sent => true,
      _ => false,
    };
    final words = explained
        ? approvingFailureWords(failure, view.peer, scanned: _read)
        : null;
    final text = chromeStyle(
      size: 13,
      line: 19,
      weight: AppWeight.regular,
      color: p.textPrimary,
    );
    final String line;
    if (done) {
      line = 'Sent. Finish on ${linkPeerName(view.peer)}';
    } else if (words != null) {
      line = words.line == null ? words.title : '${words.title}. ${words.line}';
    } else if (waiting && !_read) {
      line = 'Waiting for ${linkPeerName(view.peer)}';
    } else {
      line =
          'On your new phone, tap “Sign in with another device” and scan this code.';
    }
    final action = done ? 'Show a new code' : words?.action;
    final tile = SizedBox.square(
      dimension: 176,
      child: LinkCrossfade(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        child: done
            ? const Center(key: ValueKey('sent'), child: LinkSentCheck())
            : LinkCodeTile(
                key: const ValueKey('code'),
                code: explained ? view.code ?? _lastCode : view.code,
                size: 176,
                dimmed:
                    waiting ||
                    explained ||
                    _read && view.phase != LinkPhase.showing,
              ),
      ),
    );
    final card = DecoratedBox(
      key: const ValueKey('link-code-card'),
      decoration: BoxDecoration(
        color: p.cardBackground,
        borderRadius: BorderRadius.circular(SettingsMetrics.cardRadius + 2),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final side = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                LinkCrossfade(
                  child: Text(
                    line,
                    key: ValueKey(line),
                    style: waiting && !_read
                        ? text.copyWith(color: p.textSecondary)
                        : text,
                  ),
                ),
                const SizedBox(height: 12),
                if (action != null)
                  LinkEnter(
                    delay: Duration(milliseconds: done ? 150 : 0),
                    duration: const Duration(milliseconds: 200),
                    rise: 0,
                    child: SettingsRowButton(
                      key: const ValueKey('link-card-action'),
                      label: action,
                      onPressed: _newCode,
                    ),
                  )
                else if (!waiting && view.code != null && !_read)
                  LinkTimePie(code: view.code),
              ],
            );
            // Too narrow for the words beside the code: they go under it.
            if (constraints.maxWidth < 440) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(child: tile),
                  const SizedBox(height: 16),
                  side,
                ],
              );
            }
            return Row(
              children: [
                tile,
                const SizedBox(width: 24),
                Expanded(child: side),
              ],
            );
          },
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card,
        const SizedBox(height: 10),
        LinkCrossfade(
          child: _typing
              ? _typedCard(context, typedError)
              : Align(
                  alignment: Alignment.centerLeft,
                  child: LinkQuietButton(
                    key: const ValueKey('link-type-instead'),
                    label: 'Type a code',
                    onPressed: () {
                      setState(() => _typing = true);
                      _focus.requestFocus();
                    },
                    phone: false,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _typedCard(BuildContext context, String? error) {
    final p = context.palette;
    final checking = _read && view.phase == LinkPhase.working;
    final danger = p.dangerText;
    return DecoratedBox(
      key: const ValueKey('link-typed-card'),
      decoration: BoxDecoration(
        color: p.cardBackground,
        borderRadius: BorderRadius.circular(SettingsMetrics.cardRadius + 2),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: LinkCodeField(
                    controller: field,
                    focusNode: _focus,
                    error: error != null,
                    phone: false,
                    onSubmitted: _submit,
                  ),
                ),
                const SizedBox(width: 8),
                SettingsRowButton(
                  key: const ValueKey('link-typed-submit'),
                  label: 'Link',
                  prominent: true,
                  onPressed: checking ? null : _submit,
                ),
              ],
            ),
            if (error != null || checking)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  error ?? 'Checking the code',
                  key: const ValueKey('link-typed-error'),
                  style: TextRole.secondary.inColor(
                    error != null ? danger : p.textSecondary,
                    touch: false,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The field a typed code goes in: Geist Mono, upper case, in groups of four
/// as the new device shows it.
class LinkCodeField extends StatelessWidget {
  const LinkCodeField({
    super.key,
    required this.controller,
    required this.error,
    required this.phone,
    required this.onSubmitted,
    this.focusNode,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final bool error;
  final bool phone;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final danger = Theme.of(context).colorScheme.error;
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(phone ? 14 : AppRadii.control),
      borderSide: BorderSide(color: color, width: error ? 1 : 0.5),
    );
    return TextField(
      key: const ValueKey('link-code-field'),
      controller: controller,
      focusNode: focusNode,
      autocorrect: false,
      enableSuggestions: false,
      textCapitalization: TextCapitalization.characters,
      textAlign: phone ? TextAlign.center : TextAlign.start,
      inputFormatters: const [_TypedCodeFormatter()],
      onSubmitted: (_) => onSubmitted(),
      contextMenuBuilder: kapyTextFieldMenu,
      style: linkTypedStyle(p, size: phone ? 22 : 15),
      decoration: InputDecoration(
        hintText: 'K7QM 2XD9 T4RB',
        hintStyle: linkTypedStyle(
          p,
          size: phone ? 22 : 15,
        ).copyWith(color: p.textTertiary),
        isDense: true,
        filled: true,
        fillColor: phone ? p.cardBackground : p.sidebarBackground,
        contentPadding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: phone ? 13 : 8,
        ),
        border: border(error ? danger : p.separator),
        enabledBorder: border(error ? danger : p.separator),
        focusedBorder: border(error ? danger : p.accent),
      ),
    );
  }
}

/// Upper case, the 32 letters and digits a code can hold, in groups of
/// four, twelve at most.
class _TypedCodeFormatter extends TextInputFormatter {
  const _TypedCodeFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final caret = newValue.selection.isValid
        ? newValue.selection.extentOffset.clamp(0, newValue.text.length)
        : newValue.text.length;
    // A full code takes no more: a letter typed into it is the one refused.
    if (_letters(newValue.text).length > 12 &&
        _letters(oldValue.text).length == 12) {
      return oldValue;
    }
    final kept = _code(newValue.text);
    final before = math.min(
      _code(newValue.text.substring(0, caret)).length,
      kept.length,
    );
    final grouped = StringBuffer();
    var offset = 0;
    for (var i = 0; i < kept.length; i++) {
      if (i > 0 && i % 4 == 0) grouped.write(' ');
      grouped.write(kept[i]);
      if (i + 1 == before) offset = grouped.length;
    }
    return TextEditingValue(
      text: grouped.toString(),
      selection: TextSelection.collapsed(offset: offset),
    );
  }

  /// The code's own letters and digits, upper case, at most 12.
  static String _code(String text) {
    final raw = _letters(text);
    return raw.length > 12 ? raw.substring(0, 12) : raw;
  }

  static String _letters(String text) =>
      text.toUpperCase().replaceAll(RegExp('[^0-9A-Z]'), '');
}

/// Opens Settings › Link a device on a phone.
Future<void> openLinkOnPhone(
  BuildContext context, {
  required Account account,
  required VoidCallback onUnlock,
  DeviceAuthenticator? authenticator,
}) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => LinkScanPage(
      account: account,
      onUnlock: onUnlock,
      authenticator: authenticator ?? _defaultAuthenticator(),
    ),
  ),
);

enum _Phone { square, scanner, typed }

/// Settings › Link a device on a phone.
class LinkScanPage extends StatefulWidget {
  const LinkScanPage({
    super.key,
    required this.account,
    required this.onUnlock,
    required this.authenticator,
  });

  final Account account;
  final VoidCallback onUnlock;
  final DeviceAuthenticator authenticator;

  @override
  State<LinkScanPage> createState() => _LinkScanPageState();
}

class _LinkScanPageState extends State<LinkScanPage>
    with _Approving<LinkScanPage> {
  _Phone _shows = _Phone.square;
  bool _cameraOff = false;
  bool _foreign = false;
  bool _sentShown = false;

  /// A failure the person has moved past.
  LinkView? _cleared;
  late final AppLifecycleListener _lifecycle;

  @override
  Account get account => widget.account;
  @override
  DeviceAuthenticator get authenticator => widget.authenticator;

  bool _ready = false;

  void _accountChanged() {
    final ready = account.state == AccountState.ready;
    if (_ready == ready) return;
    setState(() {
      _ready = ready;
      _shows = _Phone.square;
      field.clear();
    });
    if (ready) {
      startApproving();
      unawaited(link.offer());
    } else {
      stopApproving();
    }
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () {
        if (_ready) link.visible = false;
      },
      onShow: () {
        if (_ready) link.visible = true;
        if (_cameraOff) setState(() => _cameraOff = false);
      },
    );
    account.addListener(_accountChanged);
    _accountChanged();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    account.removeListener(_accountChanged);
    if (_ready) stopApproving();
    field.dispose();
    super.dispose();
  }

  @override
  void startOver() {
    setState(() {
      _foreign = false;
      _cleared = view;
    });
    if (_shows == _Phone.square) unawaited(link.offer());
  }

  void _show(_Phone page) {
    setState(() {
      _shows = page;
      _cameraOff = false;
      _foreign = false;
      _cleared = view;
      field.clear();
    });
    if (page == _Phone.square) {
      unawaited(link.offer());
    } else {
      unawaited(link.cancel());
    }
  }

  void _close() => Navigator.of(context).pop();

  Future<void> _scanned(String text) async {
    if (!mounted ||
        !_ready ||
        _shows != _Phone.scanner ||
        (view.phase != LinkPhase.idle && view.phase != LinkPhase.failed)) {
      return;
    }
    _foreign = false;
    final ours = await link.readScanned(text);
    if (!ours && mounted) setState(() => _foreign = true);
  }

  void _submit() {
    final typed = field.text.trim();
    if (typed.isEmpty || view.phase == LinkPhase.working) return;
    unawaited(link.readTyped(typed));
  }

  void _problem(LinkCameraProblem problem) {
    if (!mounted || _shows != _Phone.scanner) return;
    setState(() {
      if (problem == LinkCameraProblem.off) {
        _cameraOff = true;
      } else {
        _shows = _Phone.typed;
      }
    });
  }

  Future<void> _sent() async {
    _sentShown = true;
    await showSheetOrDialog<void>(
      context,
      builder: (asSheet) => SharingSheetFrame(
        child: Padding(
          key: const ValueKey('link-sent'),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: LinkSentCheck()),
              const SizedBox(height: 16),
              Builder(
                builder: (context) => Text(
                  'Sent. Finish on ${linkPeerName(view.peer)}',
                  textAlign: TextAlign.center,
                  style: TextRole.title.style(context.palette, touch: true),
                ),
              ),
              const SizedBox(height: 20),
              Builder(
                builder: (context) => SizedBox(
                  height: 44,
                  child: FilledButton(
                    key: const ValueKey('link-done'),
                    onPressed: () => Navigator.of(context).pop(),
                    style: FilledButton.styleFrom(
                      backgroundColor: context.palette.controlBackground,
                      foregroundColor: context.palette.textPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text('Done'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted) _close();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (!_ready) {
      return Material(
        color: p.sidebarBackground,
        child: SafeArea(
          child: Column(
            children: [
              _bar(close: true),
              Expanded(
                child: LinkNotReady(
                  onUnlock: () {
                    _close();
                    widget.onUnlock();
                  },
                  phone: true,
                ),
              ),
            ],
          ),
        ),
      );
    }
    final view = this.view;
    if (view.phase == LinkPhase.done && !_sentShown) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_sentShown) unawaited(_sent());
      });
    }
    final failure = view.phase == LinkPhase.failed && !identical(view, _cleared)
        ? view.failure
        : null;
    final typedError = _shows == _Phone.typed && failure != null
        ? typedCodeError(view)
        : null;
    final scanError = _shows == _Phone.scanner && view.peer == null
        ? scanFailureLine(failure, signedIn: true)
        : null;
    final explained =
        failure != null &&
        typedError == null &&
        scanError == null &&
        !approvingStartsOver(failure);
    final away = switch (view.phase) {
      LinkPhase.claimed ||
      LinkPhase.asking ||
      LinkPhase.sent ||
      LinkPhase.done => true,
      _ => false,
    };
    final String page;
    final Widget body;
    if (explained) {
      page = 'failed';
      body = _failed(failure);
    } else if (away) {
      page = 'titled';
      body = _titled();
    } else if (_shows == _Phone.square) {
      page = 'square';
      body = _square();
    } else if (_shows == _Phone.typed) {
      page = 'typed';
      body = _typed(typedError);
    } else if (_cameraOff) {
      page = 'camera-off';
      body = _cameraOffPage();
    } else {
      page = 'scanner';
      body = _scanner(scanError);
    }
    return Material(
      color: p.sidebarBackground,
      child: LinkPageSwitcher(
        child: KeyedSubtree(key: ValueKey('link-approve-$page'), child: body),
      ),
    );
  }

  Widget _bar({bool close = false, bool camera = false}) => SizedBox(
    height: 44,
    child: Row(
      children: [
        if (camera) ...[
          const SizedBox(width: 12),
          LinkRoundBack(onPressed: () => _show(_Phone.square)),
        ] else if (close) ...[
          const SizedBox(width: 6),
          IconButton(
            key: const ValueKey('link-back'),
            tooltip: 'Close',
            onPressed: _close,
            style: IconButton.styleFrom(
              backgroundColor: context.palette.controlBackground,
              minimumSize: const Size.square(32),
              padding: EdgeInsets.zero,
              shape: const CircleBorder(),
            ),
            icon: KapyIcon(
              KapyIcons.closeRounded,
              size: 16,
              color: context.palette.textSecondary,
            ),
          ),
        ] else
          LinkBackButton(onPressed: () => _show(_Phone.square), phone: true),
        const Spacer(),
      ],
    ),
  );

  Widget _square() => SafeArea(
    child: Column(
      children: [
        _bar(close: true),
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  Text(
                    'On your new phone, tap “Sign in with another device” and scan this code.',
                    textAlign: TextAlign.center,
                    style: linkLineStyle(context.palette),
                  ),
                  const SizedBox(height: 24),
                  LinkCodeTile(code: view.code, size: 256),
                  const SizedBox(height: 24),
                  LinkTimePie(code: view.code),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
          child: LayoutBuilder(builder: _alternatives),
        ),
      ],
    ),
  );

  Widget _alternatives(BuildContext context, BoxConstraints constraints) {
    final p = context.palette;
    final style = FilledButton.styleFrom(
      backgroundColor: p.controlBackground,
      foregroundColor: p.textPrimary,
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textStyle: chromeStyle(
        size: 16,
        line: 20,
        weight: AppWeight.medium,
        color: p.textPrimary,
      ),
    );
    final scan = FilledButton(
      key: const ValueKey('link-scan-code'),
      style: style,
      onPressed: () => _show(_Phone.scanner),
      child: const Text('Scan a code'),
    );
    final type = FilledButton(
      key: const ValueKey('link-type-instead'),
      style: style,
      onPressed: () => _show(_Phone.typed),
      child: const Text('Type a code'),
    );
    if (constraints.maxWidth < 288 ||
        MediaQuery.textScalerOf(context).scale(16) > 20) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [scan, const SizedBox(height: 10), type],
      );
    }
    return Row(
      children: [
        Expanded(child: scan),
        const SizedBox(width: 12),
        Expanded(child: type),
      ],
    );
  }

  Widget _scanner(String? error) {
    final p = context.palette;
    final media = MediaQuery.of(context);
    final checking = view.phase == LinkPhase.working;
    final line = checking
        ? 'Checking the code'
        : _foreign
        ? 'That isn’t a Kapy Notes code.'
        : error ?? 'Point your camera at the code on your new device';
    return Stack(
      children: [
        Positioned.fill(
          bottom: 150 + media.padding.bottom,
          child: LinkScanner(
            onCode: (text) => unawaited(_scanned(text)),
            onProblem: _problem,
            found: checking,
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            height: 230 + media.padding.bottom,
            padding: EdgeInsets.fromLTRB(28, 40, 28, media.padding.bottom + 12),
            decoration: BoxDecoration(
              color: p.cardBackground,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
            ),
            child: Column(
              children: [
                LinkCrossfade(
                  child: Text(
                    line,
                    key: ValueKey(line),
                    textAlign: TextAlign.center,
                    style: linkLineStyle(p),
                  ),
                ),
                const Spacer(),
                if (!checking) _typeInstead(),
              ],
            ),
          ),
        ),
        Positioned(
          top: media.padding.top,
          left: 0,
          right: 0,
          child: _bar(camera: true),
        ),
      ],
    );
  }

  Widget _typeInstead() => LinkQuietButton(
    key: const ValueKey('link-type-instead'),
    label: 'Type a code',
    onPressed: () => _show(_Phone.typed),
    phone: true,
  );

  Widget _cameraOffPage() {
    final p = context.palette;
    return SafeArea(
      child: Column(
        children: [
          _bar(),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Allow the camera to scan',
                      textAlign: TextAlign.center,
                      style: linkFailureTitleStyle(p),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Kapy Notes uses it only on this screen',
                      textAlign: TextAlign.center,
                      style: linkNoteStyle(p, phone: true),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: LinkPrimaryButton(
              key: const ValueKey('link-open-settings'),
              label: 'Open Settings',
              onPressed: () => unawaited(const CameraPhone().openSettings()),
              phone: true,
            ),
          ),
          _typeInstead(),
        ],
      ),
    );
  }

  Widget _typed(String? error) {
    final p = context.palette;
    final checking = view.phase == LinkPhase.working;
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _bar(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Type the code your new device shows',
                  textAlign: TextAlign.center,
                  style: chromeStyle(
                    size: 20,
                    line: 26,
                    weight: AppWeight.semibold,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 20),
                LinkCodeField(
                  controller: field,
                  error: error != null,
                  phone: true,
                  onSubmitted: _submit,
                ),
                const SizedBox(height: 12),
                if (error != null || checking)
                  Text(
                    error ?? 'Checking the code',
                    key: const ValueKey('link-typed-error'),
                    textAlign: TextAlign.center,
                    style: chromeStyle(
                      size: 13,
                      line: 17,
                      weight: AppWeight.regular,
                      color: error != null ? p.dangerText : p.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: LinkPrimaryButton(
              key: const ValueKey('link-typed-submit'),
              label: 'Link',
              onPressed: checking ? null : _submit,
              phone: true,
            ),
          ),
        ],
      ),
    );
  }

  /// The page under the prompt and the Sent sheet: Settings' title alone.
  Widget _titled() => SafeArea(
    child: Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Text(
          'Link a device',
          style: handTitle(
            size: 30,
            line: 36,
            color: context.palette.textPrimary,
          ),
        ),
      ),
    ),
  );

  Widget _failed(LinkFailure failure) {
    final p = context.palette;
    final words = approvingFailureWords(
      failure,
      view.peer,
      scanned: _shows != _Phone.square,
    );
    return SafeArea(
      child: Column(
        children: [
          _bar(close: true),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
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
                        style: linkNoteStyle(p, phone: true),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: LinkPrimaryButton(
              key: const ValueKey('link-failure-action'),
              label: words.action,
              onPressed: switch (failure) {
                LinkFailure.tooManyToday => _close,
                LinkFailure.notReady => () {
                  _close();
                  widget.onUnlock();
                },
                _ => startOver,
              },
              phone: true,
            ),
          ),
        ],
      ),
    );
  }
}
