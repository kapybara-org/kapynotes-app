import 'dart:async';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../billing/billing.dart';
import '../../billing/entitlements.dart';
import '../../core/keyring.dart';
import '../../core/platform.dart';
import '../../core/text_file_export.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../images/image_ingest.dart';
import '../../images/image_picker.dart';
import '../../sync/account.dart';
import '../../sync/auth_api.dart' show SignInProvider, SignOutElsewhere;
import '../../sync/device_name.dart';
import '../../sync/key_bundle.dart';
import '../../sync/link_api.dart' show cleanLinkName;
import '../../sync/recovery_key.dart';
import '../../sync/sync_service.dart';
import '../billing/pro_sheet.dart' show buyAndSay;
import '../billing/trial_offer.dart';
import '../editor/editor_context_menu.dart';
import '../link/link_join.dart' show showJoinLink;
import '../link/link_parts.dart' show linkNoteStyle, linkTitleStyle;
import '../pro_crown.dart';
import '../profile_avatar.dart';
import '../settings_rows.dart';
import '../spaces_rail.dart' show SignedOutFace;
import 'device_places.dart';
import 'encryption_pane.dart';
import 'provider_buttons.dart';
import 'recovery_key_dialog.dart';

/// Everything about the account, in one settings pane.
///
/// It is a small state machine rather than a form, because "signed in" is not
/// one condition: an account can be signed in and unreadable, or readable and
/// offline, and each of those needs a different sentence and a different next
/// step. Showing one form with disabled bits would hide which.
class SyncPane extends StatelessWidget {
  const SyncPane({
    super.key,
    required this.account,
    this.wasSignedIn = false,
    this.middle = const [],
    this.onSecurity,
    this.onLinkDevice,
    this.saveTextFile,
    this.passphraseGenerator,
    this.firstRun = false,
  });

  final Account account;

  /// Straight after a first-run sign-in, where closing the account is left
  /// to Settings › Account.
  final bool firstRun;

  /// This install was signed in before, so signing in again is what keeps
  /// its notes syncing.
  final bool wasSignedIn;

  /// Groups between the header and sync: the plan, in settings.
  final List<Widget> middle;

  /// Opens Sign-in and security, one level in. Null leaves its row out.
  final VoidCallback? onSecurity;

  /// Opens Settings › Link a device, from the Devices group's first row.
  /// Null leaves the row out.
  final VoidCallback? onLinkDevice;
  final TextFileSaver? saveTextFile;
  final String Function()? passphraseGenerator;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: account,
      builder: (context, _) => switch (account.state) {
        AccountState.restoring => const _Busy(),
        AccountState.signedOut => SignInPanel(
          account: account,
          mark: const SignedOutFace(extent: 72),
          title: "You're not signed in",
          line:
              account.signedOutReason ??
              signedOutLine(wasSignedIn: wasSignedIn),
        ),
        AccountState.needsProfile => _ProfileSetup(account: account),
        AccountState.needsPassphrase => _PassphraseForm(
          account: account,
          saveTextFile: saveTextFile ?? TextFileExport.save,
          passphraseGenerator: passphraseGenerator ?? generatePassphrase,
        ),
        AccountState.locked || AccountState.keysChanged => _UnlockForm(
          account: account,
          saveTextFile: saveTextFile,
          passphraseGenerator: passphraseGenerator,
          firstRun: firstRun,
        ),
        AccountState.needsAccountDecision => _AccountSwitch(account: account),
        AccountState.ready => _Ready(
          account: account,
          middle: middle,
          onSecurity: onSecurity,
          onLinkDevice: account.links == null ? null : onLinkDevice,
        ),
      },
    );
  }
}

/// "this Mac", "this PC", "this iPhone": the device a sentence is shown on.
/// What Account & sync says while nobody is signed in: it promises "your
/// other devices", never every one.
String signedOutLine({required bool wasSignedIn}) {
  const where = 'your other devices';
  return wasSignedIn
      ? 'New changes are only on this device. Sign in again to keep them on '
            '$where.'
      : 'Notes are only on this device. Sign in to keep them on $where, '
            'encrypted.';
}

String get _thisDevice =>
    'this ${AppPlatform.isWindows ? 'PC' : thisDeviceWord}';

class _Busy extends StatelessWidget {
  const _Busy();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 40),
    child: Center(
      child: SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    ),
  );
}

/// The head of the pane: a picture, a name in large type, and the words
/// under it, centred, as System Settings heads an account.
class _Hero extends StatelessWidget {
  const _Hero({
    super.key,
    required this.title,
    this.mark,
    this.lines = const [],
    this.below = const [],
  });

  final Widget? mark;
  final String title;
  final List<String> lines;
  final List<Widget> below;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 4),
      child: Column(
        children: [
          if (mark case final mark?) ...[mark, const SizedBox(height: 10)],
          Text(
            title,
            textAlign: TextAlign.center,
            style: chromeStyle(
              size: 20,
              line: 26,
              weight: AppWeight.semibold,
              color: palette.textPrimary,
            ),
          ),
          for (final line in lines) ...[
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Text(
                line,
                textAlign: TextAlign.center,
                style: TextRole.body.inColor(
                  palette.textTertiary,
                  touch: false,
                ),
              ),
            ),
          ],
          for (final widget in below) ...[const SizedBox(height: 12), widget],
        ],
      ),
    );
  }
}

/// A form: where things stand at the top, then the card that asks, then the
/// other ways on as rows of their own.
class _Panel extends StatelessWidget {
  const _Panel({
    super.key,
    required this.title,
    required this.blurb,
    this.aside,
    required this.body,
    this.mark,
    this.rows = const [],
  });

  final String title;
  final String blurb;
  final String? aside;
  final Widget? mark;

  /// What goes in the card that asks.
  final List<Widget> body;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Hero(mark: mark, title: title, lines: [blurb, ?aside]),
      SizedBox(height: SettingsMetrics.groupGap),
      SettingsGroup(
        children: [
          Padding(
            padding: EdgeInsets.all(SettingsMetrics.inset + 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: body,
            ),
          ),
        ],
      ),
      if (rows.isNotEmpty) ...[
        SizedBox(height: SettingsMetrics.groupGap),
        SettingsGroup(children: rows),
      ],
    ],
  );
}

/// A row that goes somewhere: its words and the chevron.
class _Way extends StatelessWidget {
  const _Way(
    this.title, {
    super.key,
    this.subtitle,
    this.onTap,
    this.destructive = false,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) => SettingsRow(
    title: title,
    subtitle: subtitle,
    destructive: destructive,
    trailing: destructive ? null : const SettingsValue(''),
    onTap: onTap,
  );
}

class _Field extends StatelessWidget {
  const _Field({
    super.key,
    required this.controller,
    required this.hint,
    this.autofill,
    this.obscure = false,
    this.autofocus = false,
    this.keyboardType,
    this.onSubmitted,
    this.focusNode,
  });

  final TextEditingController controller;
  final String hint;
  final bool obscure;
  final FocusNode? focusNode;

  /// What the field holds, for the password managers that fill it. None for
  /// the passphrase, which is not the account's password.
  final List<String>? autofill;

  final bool autofocus;
  final TextInputType? keyboardType;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) => SettingsField(
    controller: controller,
    focusNode: focusNode,
    hint: hint,
    obscure: obscure,
    autofocus: autofocus,
    keyboardType: keyboardType,
    onSubmitted: onSubmitted,
    autofill: autofill,
  );
}

/// A filled well to type into, ringed in the accent while it has focus.
class SettingsField extends StatelessWidget {
  const SettingsField({
    super.key,
    required this.controller,
    required this.hint,
    this.obscure = false,
    this.autofocus = false,
    this.keyboardType,
    this.onSubmitted,
    this.maxLength,
    this.maxLines = 1,
    this.minLines,
    this.autocorrect = false,
    this.enableSuggestions = false,
    this.textInputAction,
    this.inputFormatters,
    this.capitalization = TextCapitalization.none,
    this.autofill,
    this.focusNode,
    this.inset,
  });

  final TextEditingController controller;
  final String hint;
  final bool obscure;
  final bool autofocus;
  final FocusNode? focusNode;
  final TextInputType? keyboardType;
  final VoidCallback? onSubmitted;
  final int? maxLength;

  /// More than one line for a letter. One, the default, keeps a field a
  /// single line, as every field that was here already is.
  final int? maxLines;
  final int? minLines;
  final bool autocorrect;
  final bool enableSuggestions;
  final TextInputAction? textInputAction;
  final List<TextInputFormatter>? inputFormatters;
  final TextCapitalization capitalization;

  /// What the field holds, for the password managers that fill it: iCloud
  /// Keychain, Google Password Manager and the rest.
  final List<String>? autofill;

  /// Where the text starts, when this field should line up with a control
  /// that is not a text field. The outline's extra gap is left off, and the
  /// desktop's tighter density is not applied, so the text starts at this
  /// inset. Other fields keep the padding they already had.
  final EdgeInsetsGeometry? inset;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final touch = !AppPlatform.hasPointer;
    final pad =
        inset ?? EdgeInsets.symmetric(horizontal: 12, vertical: touch ? 13 : 8);
    OutlineInputBorder ring(Color? color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(touch ? 10 : 6),
      gapPadding: inset == null ? 4 : 0,
      borderSide: color == null
          ? BorderSide.none
          : BorderSide(color: color, width: 1.5),
    );
    return TextField(
      contextMenuBuilder: kapyTextFieldMenu,
      controller: controller,
      focusNode: focusNode,
      obscureText: obscure,
      autofocus: autofocus,
      keyboardType: keyboardType,
      autofillHints: autofill,
      autocorrect: autocorrect,
      enableSuggestions: enableSuggestions,
      maxLength: maxLength,
      maxLines: maxLines,
      minLines: minLines,
      textInputAction: textInputAction,
      textAlignVertical: inset != null || maxLines == null || maxLines! > 1
          ? TextAlignVertical.top
          : null,
      inputFormatters: inputFormatters,
      textCapitalization: capitalization,
      style: chromeStyle(
        size: SettingsMetrics.titleSize,
        line: SettingsMetrics.titleLine,
        weight: AppWeight.regular,
        color: palette.textPrimary,
      ),
      onSubmitted: (_) => onSubmitted?.call(),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: chromeStyle(
          size: SettingsMetrics.titleSize,
          line: SettingsMetrics.titleLine,
          weight: AppWeight.regular,
          color: palette.textTertiary,
        ),
        isDense: true,
        counterText: '',
        visualDensity: inset == null ? null : VisualDensity.standard,
        contentPadding: pad,
        filled: true,
        fillColor: palette.controlBackground,
        border: ring(null),
        enabledBorder: ring(null),
        disabledBorder: ring(null),
        focusedBorder: ring(palette.accent),
      ),
    );
  }
}

/// A form's last field with its button beside it, as a search field and its
/// Go sit together.
class _FieldWithAction extends StatelessWidget {
  const _FieldWithAction({required this.field, required this.action});

  final Widget field;
  final Widget action;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: field),
      const SizedBox(width: 8),
      action,
    ],
  );
}

class _Message extends StatelessWidget {
  const _Message(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Text(
      text,
      style: chromeStyle(
        size: SettingsMetrics.noteSize,
        line: SettingsMetrics.noteLine,
        weight: AppWeight.regular,
        color: context.palette.textTertiary,
      ),
    ),
  );
}

// ---------------------------------------------------------------------------

/// What the sign-in form is currently asking for.
///
/// An enum rather than a handful of booleans because the states are exclusive
/// and two of them look almost identical — a six-digit field either signs you
/// in or precedes a new password, and only this says which.
enum _SignInStep { choices, password, email, code, resetRequest, resetCode }

/// Every place that asks someone to sign in: Settings › Account & sync and
/// the first-run steps' Sign in. On a phone it opens on the ways in, one
/// above the other: Apple and Google, then email, with another device below
/// and no keyboard until a way that needs typing is chosen. Email opens on
/// the password, with the emailed code one tap away. On a computer Apple
/// and Google sit above the email form.
class SignInPanel extends StatefulWidget {
  const SignInPanel({
    super.key,
    required this.account,
    required this.title,
    required this.line,
    this.mark,
    this.onDevice,
  });

  final Account account;

  /// The words at the top while the panel offers the ways in; a code or a
  /// password reset says its own.
  final String title;
  final String line;
  final Widget? mark;

  /// Signs in with another device. Null opens the link sheet, when this
  /// build can link at all.
  final VoidCallback? onDevice;

  @override
  State<SignInPanel> createState() => SignInPanelState();
}

class SignInPanelState extends State<SignInPanel> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();

  /// The first field of whichever step is showing, which takes the focus
  /// when a press brings that step up.
  final _first = FocusNode();

  /// The step chosen by a press; until then, where the panel opens.
  _SignInStep? _chosen;
  bool _busy = false;

  /// The Google or Apple sign-in under way, whose button spins while the
  /// others wait.
  SignInProvider? _waiting;
  String? _note;

  bool get _phone => !AppPlatform.hasPointer;

  @override
  void initState() {
    super.initState();
    unawaited(widget.account.loadSignInProviders());
  }

  @override
  void didUpdateWidget(SignInPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account != widget.account) {
      unawaited(widget.account.loadSignInProviders());
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _first.dispose();
    super.dispose();
  }

  String get _address => _email.text.trim();

  /// Chosen by a press, a step that needs typing brings up the keyboard.
  void _focusFirst() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _step != _SignInStep.choices) _first.requestFocus();
  });

  bool get _occupied => _busy || _waiting != null;

  /// Where the panel opens: the ways in on a phone that has Google or Apple
  /// to offer, the email form otherwise.
  _SignInStep get _home => _phone && widget.account.signInProviders.isNotEmpty
      ? _SignInStep.choices
      : _SignInStep.password;

  _SignInStep get _step {
    final chosen = _chosen;
    if (chosen == null || chosen == _SignInStep.choices) return _home;
    return chosen;
  }

  /// A field takes the focus, and a phone its keyboard, only once someone
  /// has chosen a way that needs typing.
  bool get _autofocus => !_phone || _chosen != null;

  /// One step back towards where the panel opened, as a screen's Back does.
  /// False when it is there already.
  bool back() {
    final step = _step;
    if (step == _home || _occupied) return false;
    _goTo(switch (step) {
      _SignInStep.code when widget.account.providerConfirm == null =>
        _SignInStep.email,
      _SignInStep.resetCode => _SignInStep.resetRequest,
      _SignInStep.email || _SignInStep.resetRequest => _SignInStep.password,
      _ => _home,
    });
    return true;
  }

  Future<void> _run(
    Future<void> Function() action, {
    required String waiting,
    required String done,
    required String failed,
  }) async {
    setState(() => _busy = true);
    final progress = Toast.showProgress(context, waiting);
    try {
      await action();
      final error = widget.account.lastError;
      // Signed in, but Google or Apple couldn't be added after the code.
      final notice = widget.account.takeSignInNotice();
      if (error == null && notice != null) {
        progress.error(notice, long: true);
      } else if (error == null) {
        progress.success(done);
      } else {
        progress.error(failed);
      }
    } catch (_) {
      progress.error(failed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _goTo(_SignInStep step, {String? note}) {
    // Leaving the code a Google or Apple sign-in asked for lets it go.
    if (step != _SignInStep.code) widget.account.dropProviderConfirm();
    setState(() {
      _chosen = step;
      _note = note;
      _code.clear();
    });
    _focusFirst();
  }

  /// Google's or Apple's own sign-in, then the server. Its button spins
  /// and the others wait; closing their page or sheet puts the panel back
  /// as it was, and a failure says why under the buttons. An address with
  /// an account already goes on to the emailed code.
  Future<void> _signInWith(SignInProvider provider) async {
    setState(() => _waiting = provider);
    final ProviderSignIn outcome;
    try {
      outcome = await widget.account.signInWith(provider);
    } finally {
      if (mounted) setState(() => _waiting = null);
    }
    if (!mounted || outcome != ProviderSignIn.confirmEmail) return;
    final confirm = widget.account.providerConfirm;
    if (confirm == null) return;
    _email.text = confirm.email;
    setState(() {
      _chosen = _SignInStep.code;
      _note = null;
      _code.clear();
    });
    _focusFirst();
  }

  Future<void> _sendSignInCode() => _run(
    () async {
      if (await widget.account.sendCode(_address) && mounted) {
        _goTo(_SignInStep.code);
      }
    },
    waiting: 'Sending sign-in code…',
    done: 'Sign-in code sent',
    failed: 'Could not send sign-in code',
  );

  Future<void> _sendResetCode() => _run(
    () async {
      if (await widget.account.requestPasswordReset(_address) && mounted) {
        _goTo(_SignInStep.resetCode);
      }
    },
    waiting: 'Sending reset code…',
    done: 'Reset code sent',
    failed: 'Could not send reset code',
  );

  Future<void> _resetPassword() => _run(
    () async {
      final done = await widget.account.resetPassword(
        email: _address,
        code: _code.text.trim(),
        password: _password.text,
      );
      if (done && mounted) {
        // Offers to save the new password over the old one.
        TextInput.finishAutofillContext();
        _password.clear();
        _goTo(_SignInStep.password, note: 'Password changed. Sign in with it.');
      }
    },
    waiting: 'Changing password…',
    done: 'Password updated',
    failed: 'Could not change password',
  );

  String get _title => switch (_step) {
    _SignInStep.resetRequest || _SignInStep.resetCode => 'Reset your password',
    _ => widget.title,
  };

  String get _line {
    final confirm = widget.account.providerConfirm;
    return switch (_step) {
      _SignInStep.code when confirm != null =>
        'This email already has a Kapy Notes account. Enter the code we '
            'sent to ${confirm.email} to add ${confirm.provider.label} to it.',
      _SignInStep.code =>
        'Enter the 6-digit code sent to $_address. It expires in 10 minutes.',
      _SignInStep.resetCode =>
        'Enter the code sent to $_address and choose a new password.',
      _SignInStep.resetRequest =>
        'We will email a reset code. Your passphrase and notes will not change.',
      _ => widget.line,
    };
  }

  String? get _junkLine => switch (_step) {
    _SignInStep.code || _SignInStep.resetCode => codeInJunkLine,
    _ => null,
  };

  /// A new account's trial, said beside the ways in, since they make an
  /// account as well as sign in to one; not over a code or a new password.
  String? get _trialOffer {
    final days = switch (_step) {
      _SignInStep.choices ||
      _SignInStep.password ||
      _SignInStep.email => widget.account.billing?.newAccountTrialDays,
      _ => null,
    };
    return days == null ? null : newAccountTrialLine(days);
  }

  @override
  Widget build(BuildContext context) {
    // Saved only on a sign-in that worked: leaving the form offers nothing.
    Widget panel(BuildContext context) => AutofillGroup(
      onDisposeAction: AutofillContextAction.cancel,
      child: _phone ? _phoneLayout(context) : _computerLayout(),
    );
    final billing = widget.account.billing;
    if (billing == null) return panel(context);
    return ListenableBuilder(
      listenable: billing,
      builder: (context, _) => panel(context),
    );
  }

  /// A computer's: Apple and Google above the email form, in one card, and
  /// the other ways as rows under it.
  Widget _computerLayout() {
    final fields = _fields();
    final providers = switch (_step) {
      _SignInStep.password ||
      _SignInStep.email => widget.account.signInProviders,
      _ => const <SignInProvider>[],
    };
    return _Panel(
      mark: widget.mark,
      title: _title,
      blurb: _line,
      aside: _junkLine,
      body: [
        if (providers.isNotEmpty) ...[
          ProviderButtons(
            providers: providers,
            phone: false,
            waiting: _waiting,
            onPressed: _busy
                ? null
                : (provider) => unawaited(_signInWith(provider)),
          ),
          if (_waiting != null)
            Align(
              child: TextButton(
                key: const ValueKey('sign-in-stop-waiting'),
                onPressed: () => unawaited(widget.account.cancelSignIn()),
                child: const Text('Cancel'),
              ),
            ),
          const OrDivider(phone: false),
        ],
        for (final field in fields.take(fields.length - 1)) ...[
          field,
          const SizedBox(height: 8),
        ],
        _FieldWithAction(
          field: fields.last,
          action: SettingsRowButton(
            key: const ValueKey('sign-in-continue'),
            label: _primaryLabel,
            prominent: true,
            onPressed: _occupied ? null : _primaryAction,
          ),
        ),
        ..._messages(),
      ],
      rows: _ways(),
    );
  }

  List<Widget> _messages() => [
    if (_step == _SignInStep.email)
      const _Message('We email you a 6-digit code. No password needed.'),
    if (_trialOffer case final offer?)
      _Message(offer, key: const ValueKey('sign-in-trial-offer')),
    if (!KeyringStatus.instance.available) const _Message(KeyringNotice.signIn),
    if (_note != null) _Message(_note!),
    if (widget.account.lastError != null)
      _Message(
        widget.account.lastError!,
        key: const ValueKey('sign-in-problem'),
      ),
  ];

  /// A phone's: the ways in as three full-width buttons, or the step a
  /// press chose, in a card with its main button at full width.
  Widget _phoneLayout(BuildContext context) {
    final p = context.palette;
    final step = _step;
    final header = Column(
      children: [
        if (widget.mark case final mark?) ...[mark, const SizedBox(height: 12)],
        Text(_title, textAlign: TextAlign.center, style: linkTitleStyle(p)),
        const SizedBox(height: 8),
        Text(
          _line,
          textAlign: TextAlign.center,
          style: linkNoteStyle(p, phone: true),
        ),
        if (_junkLine case final junk?)
          Text(
            junk,
            textAlign: TextAlign.center,
            style: linkNoteStyle(p, phone: true),
          ),
      ],
    );
    final rows = _ways();
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const SizedBox(height: 24),
            if (step == _SignInStep.choices)
              ..._choices(context)
            else
              _phoneForm(context),
            if (rows.isNotEmpty) ...[
              SizedBox(height: SettingsMetrics.groupGap),
              SettingsGroup(children: rows),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _choices(BuildContext context) {
    final p = context.palette;
    final small = chromeStyle(
      size: 14,
      line: 19,
      weight: AppWeight.regular,
      color: p.textSecondary,
    );
    final error = widget.account.lastError;
    return [
      ProviderButtons(
        providers: widget.account.signInProviders,
        phone: true,
        waiting: _waiting,
        onPressed: _busy
            ? null
            : (provider) => unawaited(_signInWith(provider)),
      ),
      SizedBox(height: SignInWayButton.gapFor(phone: true)),
      SignInWayButton(
        key: const ValueKey('sign-in-with-email'),
        label: 'Continue with email',
        phone: true,
        fill: p.cardBackground,
        words: p.textPrimary,
        edge: p.separator,
        mark: KapyIcon(KapyIcons.mailOutlined, size: 22, color: p.textPrimary),
        onPressed: _occupied ? null : () => _goTo(_SignInStep.password),
      ),
      const SizedBox(height: 14),
      if (error != null) ...[
        Text(
          error,
          key: const ValueKey('sign-in-problem'),
          textAlign: TextAlign.center,
          style: small.copyWith(color: p.textPrimary),
        ),
        const SizedBox(height: 8),
      ],
      Text(
        'New here? The same buttons make your account.',
        textAlign: TextAlign.center,
        style: small.copyWith(color: p.textTertiary),
      ),
      if (_trialOffer case final offer?) ...[
        const SizedBox(height: 4),
        Text(
          offer,
          key: const ValueKey('sign-in-trial-offer'),
          textAlign: TextAlign.center,
          style: small.copyWith(color: p.textTertiary),
        ),
      ],
    ];
  }

  Widget _phoneForm(BuildContext context) {
    final p = context.palette;
    final fields = _fields();
    return SettingsGroup(
      children: [
        Padding(
          padding: EdgeInsets.all(SettingsMetrics.inset + 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final field in fields) ...[field, const SizedBox(height: 8)],
              const SizedBox(height: 4),
              SizedBox(
                height: SignInWayButton.heightFor(phone: true),
                child: FilledButton(
                  key: const ValueKey('sign-in-continue'),
                  onPressed: _occupied ? null : _primaryAction,
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accentFill,
                    foregroundColor: p.onAccent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    textStyle: chromeStyle(
                      size: 17,
                      line: 22,
                      weight: AppWeight.medium,
                      color: p.onAccent,
                    ),
                  ),
                  child: _busy
                      ? SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: p.onAccent,
                          ),
                        )
                      : Text(_primaryLabel),
                ),
              ),
              ..._messages(),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _fields() => switch (_step) {
    _SignInStep.email || _SignInStep.resetRequest => [
      _Field(
        key: const ValueKey('sign-in-email'),
        controller: _email,
        focusNode: _first,
        hint: 'you@example.com',
        autofill: _emailHints,
        autofocus: _autofocus,
        keyboardType: TextInputType.emailAddress,
        onSubmitted: _occupied ? null : _primaryAction,
      ),
    ],
    _SignInStep.password || _SignInStep.choices => [
      _Field(
        key: const ValueKey('sign-in-email'),
        controller: _email,
        focusNode: _first,
        hint: 'you@example.com',
        autofill: _emailHints,
        autofocus: _autofocus,
        keyboardType: TextInputType.emailAddress,
      ),
      _Field(
        key: const ValueKey('sign-in-password'),
        controller: _password,
        hint: 'Password',
        autofill: const [AutofillHints.password],
        obscure: true,
        onSubmitted: _occupied ? null : _primaryAction,
      ),
    ],
    _SignInStep.code => [
      _Field(
        key: const ValueKey('sign-in-code'),
        controller: _code,
        focusNode: _first,
        hint: '6-digit code',
        autofill: const [AutofillHints.oneTimeCode],
        autofocus: true,
        keyboardType: TextInputType.number,
        onSubmitted: _occupied ? null : _primaryAction,
      ),
    ],
    _SignInStep.resetCode => [
      _Field(
        key: const ValueKey('reset-code'),
        controller: _code,
        focusNode: _first,
        hint: '6-digit code',
        autofill: const [AutofillHints.oneTimeCode],
        autofocus: true,
        keyboardType: TextInputType.number,
      ),
      _Field(
        key: const ValueKey('reset-password'),
        controller: _password,
        hint: 'New password',
        autofill: const [AutofillHints.newPassword],
        obscure: true,
        onSubmitted: _occupied ? null : _primaryAction,
      ),
    ],
  };

  static const _emailHints = [AutofillHints.email, AutofillHints.username];

  String get _primaryLabel => switch (_step) {
    _SignInStep.email => 'Email me a code',
    _SignInStep.code => 'Sign in',
    _SignInStep.password || _SignInStep.choices => 'Sign in',
    _SignInStep.resetRequest => 'Email me a code',
    _SignInStep.resetCode => 'Set new password',
  };

  void _primaryAction() => switch (_step) {
    _SignInStep.email => _sendSignInCode(),
    _SignInStep.resetRequest => _sendResetCode(),
    _SignInStep.resetCode => _resetPassword(),
    _SignInStep.code => _run(
      () => widget.account.signInWithCode(
        email: _address,
        code: _code.text.trim(),
      ),
      waiting: 'Signing in…',
      done: 'Signed in',
      failed: 'Could not sign in',
    ),
    _SignInStep.password || _SignInStep.choices => _run(
      () async {
        await widget.account.signIn(email: _address, password: _password.text);
        // Offers to save the password, or to update a saved one.
        if (widget.account.lastError == null) {
          TextInput.finishAutofillContext();
        }
      },
      waiting: 'Signing in…',
      done: 'Signed in',
      failed: 'Could not sign in',
    ),
  };

  List<Widget> _ways() {
    VoidCallback? go(_SignInStep step) => _occupied ? null : () => _goTo(step);
    final links = widget.account.links;
    final onDevice =
        widget.onDevice ??
        (links == null ? null : () => unawaited(showJoinLink(context, links)));
    final withDevice = onDevice == null
        ? null
        : _Way(
            'Sign in with another device',
            key: const ValueKey('sign-in-with-device'),
            onTap: _occupied ? null : onDevice,
          );
    // Back to Apple, Google and email, on a phone that opened on them.
    final otherWays = _home == _SignInStep.choices
        ? _Way(
            'Other ways to sign in',
            key: const ValueKey('sign-in-other-ways'),
            onTap: go(_SignInStep.choices),
          )
        : null;
    // A phone's email page leads with the code, the way a new person makes
    // an account; another device is one step back, with Apple and Google.
    final useCode = _Way(
      'Use a one-time code instead',
      key: const ValueKey('sign-in-use-code'),
      subtitle: _phone || widget.account.signInProviders.isEmpty
          ? 'We email you a 6-digit code. New to Kapy Notes? Start here.'
          : 'We email you a 6-digit code. New to Kapy Notes? Any of '
                'these makes an account.',
      onTap: go(_SignInStep.email),
    );
    final forgot = _Way(
      'Forgot password?',
      key: const ValueKey('sign-in-forgot'),
      onTap: go(_SignInStep.resetRequest),
    );
    final byPassword = _Way(
      'Sign in with your password',
      onTap: go(_SignInStep.password),
    );
    return switch (_step) {
      _SignInStep.choices => [?withDevice],
      _SignInStep.password when otherWays != null => [
        useCode,
        forgot,
        otherWays,
      ],
      _SignInStep.password => [?withDevice, useCode, forgot],
      _SignInStep.email when otherWays != null => [byPassword, otherWays],
      _SignInStep.email => [?withDevice, byPassword],
      _SignInStep.code || _SignInStep.resetCode => [
        _Way(
          'Send another code',
          onTap: _occupied
              ? null
              : _step == _SignInStep.code
              ? _sendSignInCode
              : _sendResetCode,
        ),
        _step == _SignInStep.code
            ? _Way(
                'Sign in with your password',
                onTap: go(_SignInStep.password),
              )
            : _Way('Back to signing in', onTap: go(_SignInStep.password)),
      ],
      _SignInStep.resetRequest => [
        _Way('Back to signing in', onTap: go(_SignInStep.password)),
      ],
    };
  }
}

// ---------------------------------------------------------------------------

class _ProfileSetup extends StatelessWidget {
  const _ProfileSetup({required this.account});

  final Account account;

  @override
  Widget build(BuildContext context) => _Panel(
    title: 'What should people call you?',
    blurb: 'This name appears when you share notes.',
    body: [_ProfileEditor(account: account, firstRun: true)],
  );
}

class _ProfileEditor extends StatefulWidget {
  const _ProfileEditor({
    required this.account,
    this.firstRun = false,
    this.onClose,
  });

  final Account account;
  final bool firstRun;

  /// Set when the editor was opened from the profile card: it then offers a
  /// way back without saving, and closes itself once a save succeeds.
  final VoidCallback? onClose;

  @override
  State<_ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<_ProfileEditor> {
  late final TextEditingController _name;
  bool _busy = false;
  bool _imageChanged = false;
  String? _image;

  @override
  void initState() {
    super.initState();
    final user = widget.account.user;
    _name = TextEditingController(
      text: user?.needsName == true ? '' : (user?.name ?? ''),
    );
    _name.addListener(_changed);
    _image = user?.image;
  }

  @override
  void dispose() {
    _name.removeListener(_changed);
    _name.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  bool get _valid {
    final clean = _name.text.trim();
    return clean.isNotEmpty && clean.runes.length <= 50;
  }

  Future<void> _pickImage() async {
    final List<XFile> files;
    try {
      files = AppPlatform.isMobile
          ? await pickExistingImageFiles()
          : await pickImageFiles();
    } catch (error) {
      debugPrint('KapyNotes: photo library failed: $error');
      if (mounted) {
        Toast.show(
          context,
          libraryFailedMessage('photo'),
          icon: KapyIcons.errorOutlined,
          isError: true,
          long: true,
        );
      }
      return;
    }
    if (!mounted || files.isEmpty) return;
    final progress = Toast.showProgress(context, 'Preparing profile photo…');
    final prepared = await prepareProfileImageDataUrl(
      await files.first.readAsBytes(),
    );
    if (!mounted) {
      progress.dismiss();
      return;
    }
    if (prepared == null || prepared.length > 140000) {
      progress.error('Could not use that photo');
      return;
    }
    setState(() {
      _image = prepared;
      _imageChanged = true;
    });
    progress.success('Profile photo ready');
  }

  Future<void> _save() async {
    if (_busy || !_valid) return;
    setState(() => _busy = true);
    final progress = Toast.showProgress(context, 'Saving profile…');
    final ok = await widget.account.updateProfile(
      name: _name.text,
      image: _image,
      replaceImage: _imageChanged,
    );
    if (!mounted) {
      progress.dismiss();
      return;
    }
    setState(() {
      _busy = false;
      if (ok) _imageChanged = false;
    });
    if (ok) {
      progress.success(widget.firstRun ? 'Profile created' : 'Profile saved');
      widget.onClose?.call();
    } else {
      progress.error(widget.account.lastError ?? 'Could not save profile');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.account.user;
    if (user == null) return const SizedBox.shrink();
    final save = SettingsRowButton(
      key: const ValueKey('save-profile'),
      label: widget.firstRun ? 'Continue' : 'Save',
      prominent: true,
      onPressed: _busy || !_valid ? null : _save,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ProfileAvatar(
              key: const ValueKey('profile-avatar'),
              name: _name.text.trim().isEmpty ? user.displayName : _name.text,
              image: _image,
              extent: 56,
            ),
            const SizedBox(width: 14),
            SettingsRowButton(
              key: const ValueKey('choose-profile-photo'),
              label: _image == null ? 'Add photo…' : 'Change photo…',
              onPressed: _busy ? null : _pickImage,
            ),
            if (_image != null) ...[
              const SizedBox(width: 8),
              SettingsRowButton(
                key: const ValueKey('remove-profile-photo'),
                label: 'Use default picture',
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _image = null;
                        _imageChanged = true;
                      }),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),
        _FieldWithAction(
          field: SettingsField(
            key: const ValueKey('profile-name'),
            controller: _name,
            hint: 'Your name',
            autofocus: widget.firstRun,
            maxLength: 50,
            capitalization: TextCapitalization.words,
            inputFormatters: [
              LengthLimitingTextInputFormatter(50),
              FilteringTextInputFormatter.deny(
                RegExp(r'[\u0000-\u001f\u007f]'),
              ),
            ],
            onSubmitted: _save,
          ),
          action: widget.onClose == null
              ? save
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SettingsRowButton(
                      key: const ValueKey('cancel-profile'),
                      label: 'Cancel',
                      onPressed: _busy ? null : widget.onClose,
                    ),
                    const SizedBox(width: 8),
                    save,
                  ],
                ),
        ),
        const _Message('Shown to people you share notes with.'),
        if (widget.account.lastError case final error?) _Message(error),
      ],
    );
  }
}

// ---------------------------------------------------------------------------

class _PassphraseForm extends StatefulWidget {
  const _PassphraseForm({
    required this.account,
    required this.saveTextFile,
    required this.passphraseGenerator,
  });

  final Account account;
  final TextFileSaver saveTextFile;
  final String Function() passphraseGenerator;

  @override
  State<_PassphraseForm> createState() => _PassphraseFormState();
}

class _PassphraseFormState extends State<_PassphraseForm> {
  late final String _passphrase = widget.passphraseGenerator();
  String? _problem;
  bool _busy = false;
  bool _savingFile = false;

  Future<void> _create() async {
    setState(() {
      _problem = null;
      _busy = true;
    });
    final progress = Toast.showProgress(context, 'Finishing setup…');
    // A new key makes the account ready, and this form gives way to the
    // signed-in pane before the key comes back; it is shown from the root.
    final host = Navigator.of(context, rootNavigator: true).context;
    final recovery = await widget.account.createPassphrase(_passphrase);
    if (recovery == null) {
      if (!mounted) {
        progress.dismiss();
        return;
      }
      final message = widget.account.lastError ?? 'That did not work.';
      setState(() {
        _busy = false;
        _problem = message;
      });
      progress.error('Could not secure sync');
      return;
    }
    progress.dismiss();
    if (!host.mounted) return;
    await showRecoveryKeyDialog(
      host,
      recovery,
      saveTextFile: widget.saveTextFile,
    );
    widget.account.firstRecoveryKeySaved(recovery);
  }

  @override
  Widget build(BuildContext context) => _Panel(
    key: const ValueKey('passphrase-setup'),
    title: 'Save your passphrase',
    blurb: 'Use it to unlock your notes on other devices.',
    body: [
      GeneratedPassphrase(
        passphrase: _passphrase,
        saveTextFile: widget.saveTextFile,
        enabled: !_busy,
        onSaving: (saving) => setState(() => _savingFile = saving),
        onProblem: (problem) => setState(() => _problem = problem),
      ),
      const SizedBox(height: 14),
      Align(
        alignment: Alignment.centerRight,
        child: SettingsRowButton(
          key: const ValueKey('confirm-passphrase-saved'),
          label: "I've saved my passphrase",
          prominent: true,
          onPressed: _busy || _savingFile ? null : _create,
        ),
      ),
      if (!KeyringStatus.instance.available)
        const _Message(KeyringNotice.passphrase),
      if (_problem != null) _Message(_problem!),
    ],
  );
}

// ---------------------------------------------------------------------------

class _UnlockForm extends StatefulWidget {
  const _UnlockForm({
    required this.account,
    required this.saveTextFile,
    required this.passphraseGenerator,
    this.firstRun = false,
  });
  final Account account;
  final bool firstRun;
  final TextFileSaver? saveTextFile;
  final String Function()? passphraseGenerator;

  @override
  State<_UnlockForm> createState() => _UnlockFormState();
}

class _UnlockFormState extends State<_UnlockForm> {
  final _input = TextEditingController();
  bool _usingRecoveryKey = false;
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    final afterReset = widget.account.state == AccountState.keysChanged;
    final unlocked = afterReset
        ? 'Unlocked. Adding this $thisDeviceWord’s notes back…'
        : 'Notes unlocked';
    final progress = Toast.showProgress(context, 'Unlocking notes…');
    final opened = _usingRecoveryKey
        ? await widget.account.unlockWithRecoveryKey(_input.text)
        : await widget.account.unlock(_input.text);
    if (!mounted) {
      if (opened) {
        progress.success(unlocked);
      } else {
        progress.dismiss();
      }
      return;
    }
    final changes = widget.account.keyBundle?.changes;
    final reset = changes?.reset;
    final problem = opened
        ? null
        : widget.account.typedOldKey
        ? _usingRecoveryKey
              ? "That's your recovery key from before the reset. Use the new "
                    'one, or the new passphrase.'
              : "That's your passphrase from before the reset. Enter the one "
                    'set on ${changeDate(reset?.at ?? DateTime.now())}.'
        : reset != null
        ? "That doesn't match. Check it and try again."
        : _usingRecoveryKey
        ? switch (changes?.recoveryKey) {
            final change? =>
              "That doesn't match. Your recovery key was replaced on "
                  '${changeDate(change.at)} from ${changeDevice(change)}. Use '
                  'the newest one, or your passphrase.',
            null => 'That recovery key does not open this account.',
          }
        : switch (changes?.passphrase) {
            final change? =>
              "That doesn't match. Your passphrase was changed on "
                  '${changeDate(change.at)} from ${changeDevice(change)}. '
                  'Enter the new one, or use your recovery key.',
            null => 'That passphrase does not open this account.',
          };
    setState(() {
      _busy = false;
      _problem = problem;
    });
    if (opened) {
      progress.success(unlocked);
    } else {
      progress.error('Could not unlock notes');
    }
  }

  void _reset() => unawaited(
    showKeyChangeDialog(
      context,
      widget.account,
      KeyProofAction.reset,
      saveTextFile: widget.saveTextFile,
      passphraseGenerator: widget.passphraseGenerator,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final reset = widget.account.state == AccountState.keysChanged
        ? widget.account.resetElsewhere
        : null;
    final user = widget.account.user;
    return _Panel(
      mark: user == null
          ? null
          : ProfileAvatar(
              name: user.displayName,
              image: user.image,
              extent: 72,
            ),
      title: reset != null ? 'Enter your new passphrase' : 'Unlock your notes',
      blurb: reset != null
          ? 'Encryption was reset on ${changeDate(reset.at)} from '
                '${changeDevice(reset)}. The notes on this $thisDeviceWord are '
                'safe and stay here. Enter the new passphrase or recovery key, '
                'and this $thisDeviceWord adds its notes back.'
          : _usingRecoveryKey
          ? 'Paste the recovery key saved for this account.'
          : switch (widget.account.passphraseChangedSinceUnlock) {
              final change? =>
                'Your passphrase was changed on ${changeDate(change.at)} from '
                    '${changeDevice(change)}. The notes on this '
                    '$thisDeviceWord are safe. Enter the new passphrase to '
                    'keep syncing.',
              null => 'Enter your passphrase to unlock notes on this device.',
            },
      body: [
        _FieldWithAction(
          field: _Field(
            key: ValueKey(_usingRecoveryKey),
            controller: _input,
            hint: _usingRecoveryKey ? 'Recovery key' : 'Passphrase',
            obscure: !_usingRecoveryKey,
            autofocus: true,
            onSubmitted: _busy ? null : _unlock,
          ),
          action: SettingsRowButton(
            key: const ValueKey('unlock'),
            label: 'Unlock',
            prominent: true,
            onPressed: _busy ? null : _unlock,
          ),
        ),
        if (!KeyringStatus.instance.available)
          const _Message(KeyringNotice.unlock),
        if (_problem != null) _Message(_problem!),
      ],
      rows: [
        _Way(
          _usingRecoveryKey ? 'Use my passphrase' : 'Use my recovery key',
          key: const ValueKey('unlock-switch'),
          onTap: _busy
              ? null
              : () => setState(() {
                  _usingRecoveryKey = !_usingRecoveryKey;
                  _input.clear();
                  _problem = null;
                }),
        ),
        _Way(
          'Lost both? Reset encryption',
          key: const ValueKey('reset-encryption'),
          onTap: _busy ? null : _reset,
        ),
        _Way(
          'Sign out',
          key: const ValueKey('unlock-sign-out'),
          onTap: _busy
              ? null
              : () => unawaited(
                  _runAccountAction(
                    context,
                    waiting: 'Signing out…',
                    done: 'Signed out',
                    action: widget.account.signOut,
                  ),
                ),
        ),
        // Still in Settings whatever the lock state, as the stores require:
        // closing an account never needs the key.
        if (!widget.firstRun)
          _Way(
            'Delete account…',
            key: const ValueKey('delete-account'),
            destructive: true,
            onTap: _busy
                ? null
                : () => confirmDeleteAccount(context, widget.account),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------

class _AccountSwitch extends StatelessWidget {
  const _AccountSwitch({required this.account});
  final Account account;

  @override
  Widget build(BuildContext context) {
    final email = account.user?.email ?? 'this account';
    return _Panel(
      title: 'Keep the notes already on this device?',
      blurb:
          'Add them to $email to sync them, or discard them from this device. '
          'Discarded notes cannot be recovered.',
      body: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            SettingsRowButton(
              key: const ValueKey('discard-local-notes'),
              label: 'Discard local notes',
              destructive: true,
              onPressed: () => unawaited(
                _runAccountAction(
                  context,
                  waiting: 'Removing local notes…',
                  done: 'Local notes removed',
                  action: () =>
                      account.resolveAccountSwitch(keepLocalNotes: false),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SettingsRowButton(
              key: const ValueKey('keep-local-notes'),
              label: 'Add and sync',
              prominent: true,
              onPressed: () => unawaited(
                _runAccountAction(
                  context,
                  waiting: 'Adding notes to this account…',
                  done: 'Notes added to this account',
                  action: () =>
                      account.resolveAccountSwitch(keepLocalNotes: true),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------

/// Signed in and unlocked: who you are, the plan, sync, the devices, and the
/// ways out.
///
/// The profile is a head with an Edit button rather than a form left open.
/// A name field waiting to be typed into, over a full-width Save, made the
/// pane read as a page to fill in every time it was visited — when a name is
/// set once and the pane is mostly opened to sync, share or sign out.
class _Ready extends StatefulWidget {
  const _Ready({
    required this.account,
    required this.middle,
    required this.onSecurity,
    required this.onLinkDevice,
  });
  final Account account;
  final List<Widget> middle;
  final VoidCallback? onSecurity;
  final VoidCallback? onLinkDevice;

  @override
  State<_Ready> createState() => _ReadyState();
}

class _ReadyState extends State<_Ready> {
  bool _editing = false;

  /// The account's devices; null hides them, for a server without the list.
  List<SyncDevice>? _devices;

  Account get account => widget.account;
  Billing? _billing;

  /// The places last heard, so the list is read again when they change.
  DevicePlaces? _places;

  @override
  void initState() {
    super.initState();
    _billing = account.billing?..addListener(_onBilling);
    _places = _billing?.devicePlaces;
    unawaited(_loadDevices());
  }

  @override
  void dispose() {
    _billing?.removeListener(_onBilling);
    super.dispose();
  }

  /// A device signed out elsewhere, one more bought, a refund: which devices
  /// hold a place is read again.
  void _onBilling() {
    if (!mounted) return;
    final places = _billing?.devicePlaces;
    if (places != _places) {
      _places = places;
      unawaited(_loadDevices());
    }
    setState(() {});
  }

  bool get _waiting => _billing?.deviceWaiting ?? false;

  Future<void> _loadDevices() async {
    final devices = await account.devices();
    if (mounted) setState(() => _devices = devices);
  }

  /// Asks, then ends [device]'s session; once it has ended, its row goes
  /// and the list is read again.
  Future<void> _signOutDevice(SyncDevice device) async {
    final name = DevicesGroup.nameOf(device);
    const stops = 'It stops syncing until it’s signed in again.';
    const stays = '$stops The notes already on it stay there.';
    final remove = ValueNotifier(false);
    final body = ValueNotifier(stays);
    remove.addListener(() => body.value = remove.value ? stops : stays);
    final sure = await showSettingsConfirm(
      context,
      title: 'Sign out $name?',
      body: stays,
      bodyFollows: body,
      action: 'Sign out',
      actionKey: const ValueKey('device-sign-out-confirm'),
      field: _RemoveNotesField(remove: remove),
    );
    final removeNotes = remove.value;
    remove.dispose();
    body.dispose();
    if (!sure || !mounted) return;
    final progress = Toast.showProgress(context, 'Signing out $name…');
    switch (await account.signOutDevice(device, removeNotes: removeNotes)) {
      case SignOutElsewhere.done:
        progress.success(
          removeNotes
              ? '$name signed out. Your notes leave it when it next connects.'
              : '$name signed out',
        );
        if (!mounted) return;
        setState(() => _devices = [...?_devices]..remove(device));
        // Read again for what else changed; a list that can't be read now
        // keeps the one shown, less the device just signed out.
        final fresh = await account.devices();
        if (mounted && fresh != null) setState(() => _devices = fresh);
        // A place it held goes to the device that waited longest, perhaps
        // this one.
        if (_billing case final billing? when billing.devicePlaces != null) {
          unawaited(billing.placesMayHaveChanged());
        }
      case SignOutElsewhere.sessionEnded:
        progress.error("This device's session has ended. Sign in again.");
      case SignOutElsewhere.failed:
        progress.error('Couldn’t reach Kapy cloud. Try again.');
    }
  }

  bool get _paused => account.sync?.personalNeedsPro ?? false;

  static const _notYet = 'Not syncing yet';

  /// Where sync stands, said after "Sync": Just now, Syncing…, Offline.
  String get _syncStatus => switch (account.sync?.status) {
    SyncStatus.syncing => 'Syncing…',
    SyncStatus.offline => 'Offline. Will retry',
    SyncStatus.unreachable => 'Can’t reach sync. Will retry',
    SyncStatus.signedOut => 'Checking your sign-in. Will retry',
    SyncStatus.failed => account.sync?.lastError ?? 'Sync failed',
    SyncStatus.locked => 'Locked',
    _ => switch (account.sync?.lastSyncedAt) {
      final at? => seenAgo(at),
      null => 'Not synced yet',
    },
  };

  /// The same, for the chip under the name.
  String get _chip => _waiting
      ? _notYet
      : _paused
      ? 'Sync paused'
      : switch (account.sync?.status) {
          SyncStatus.syncing ||
          SyncStatus.offline ||
          SyncStatus.unreachable ||
          SyncStatus.signedOut ||
          SyncStatus.failed ||
          SyncStatus.locked => _syncStatus,
          _ => switch (account.sync?.lastSyncedAt) {
            final at? => 'Synced ${seenAgo(at).toLowerCase()}',
            null => 'Not synced yet',
          },
        };

  Future<void> _syncNow() async {
    final sync = account.sync;
    if (sync == null) return;
    final progress = Toast.showProgress(context, 'Syncing notes…');
    try {
      // Pressed by a person, so it is worth asking about what is held back
      // once more: Pro may have been bought somewhere this device never heard.
      sync.recheckCoverage();
      await sync.syncNow();
      if (sync.status == SyncStatus.failed) {
        progress.error(sync.lastError ?? 'Could not sync notes');
      } else if (sync.status == SyncStatus.offline ||
          sync.status == SyncStatus.unreachable) {
        // What the status line says, not what the connection said.
        progress.error(_syncStatus);
      } else if (sync.personalNeedsPro) {
        progress.error('Sync is part of Pro');
      } else {
        progress.success('Notes synced');
      }
    } catch (_) {
      progress.error(sync.lastError ?? 'Could not sync notes');
    }
  }

  Future<void> _signOut() async {
    // A tap on a phone's row is easier to make by mistake than a press on a
    // button, and signing out forgets the key.
    if (!AppPlatform.hasPointer) {
      final sure = await showSettingsConfirm(
        context,
        title: 'Sign out?',
        body:
            'Your notes stay on $_thisDevice. Signing in again needs your '
            'passphrase.',
        action: 'Sign out',
        actionKey: const ValueKey('sign-out-confirm'),
      );
      if (!sure || !mounted) return;
    }
    if (!mounted) return;
    await _runAccountAction(
      context,
      waiting: 'Signing out…',
      done: 'Signed out',
      action: account.signOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pointer = AppPlatform.hasPointer;
    final devices = _devices;
    final gap = SizedBox(height: SettingsMetrics.groupGap);
    final billing = _billing;
    final waiting = _waiting;
    // A computer gives the choice in this pane, where signing in happened,
    // until Not now puts it away for the card.
    if (billing != null &&
        waiting &&
        AppPlatform.isDesktop &&
        !deviceChoiceSetAside(account)) {
      return DeviceChoice(
        key: const ValueKey('pane-device-choice'),
        account: account,
        billing: billing,
        dismissLabel: 'Not now',
        onDismiss: () => setState(() => setDeviceChoiceAside(account)),
      );
    }
    final quiet = _paused || waiting;
    final syncValue = waiting
        ? _notYet
        : _paused
        ? 'Paused'
        : _syncStatus;
    final syncNow = SettingsRowButton(
      key: const ValueKey('sync-now'),
      label: 'Sync now',
      onPressed: account.isSyncing ? null : () => unawaited(_syncNow()),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_editing)
          SettingsGroup(
            children: [
              Padding(
                padding: EdgeInsets.all(SettingsMetrics.inset + 4),
                child: _ProfileEditor(
                  account: account,
                  onClose: () => setState(() => _editing = false),
                ),
              ),
            ],
          )
        else
          _ProfileHead(
            account: account,
            chip: _chip,
            onEdit: () => setState(() => _editing = true),
          ),
        if (!KeyringStatus.instance.available)
          const SettingsNote(KeyringNotice.syncing),
        if (billing != null && waiting) ...[gap, WaitingCard(billing: billing)],
        for (final group in widget.middle) ...[gap, group],
        gap,
        const SettingsLabel('Sync'),
        SettingsGroup(
          children: [
            if (MediaQuery.textScalerOf(context).scale(10) > 15)
              SettingsRow(
                key: const ValueKey('sync-status'),
                title: 'Sync',
                subtitle: syncValue,
                trailing: quiet ? null : syncNow,
              )
            else
              SettingsRow(
                key: const ValueKey('sync-status'),
                title: 'Sync',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 260),
                      child: SettingsValue(syncValue, chevron: false),
                    ),
                    if (!quiet) ...[const SizedBox(width: 10), syncNow],
                  ],
                ),
              ),
          ],
        ),
        if ((devices != null && devices.isNotEmpty) ||
            widget.onLinkDevice != null) ...[
          gap,
          DevicesGroup(
            key: const ValueKey('devices'),
            devices: devices ?? const [],
            onLink: widget.onLinkDevice,
            onSignOut: (device) => unawaited(_signOutDevice(device)),
            billing: billing,
          ),
        ],
        if (widget.onSecurity case final open?) ...[
          gap,
          SettingsGroup(
            children: [
              SettingsRow(
                key: const ValueKey('sign-in-security'),
                leading: const RowMark(KapyIcons.lockRounded),
                title: 'Sign-in and security',
                trailing: const SettingsValue(''),
                onTap: open,
              ),
            ],
          ),
          const SettingsNote(
            'Password, passphrase, recovery key and signing out other devices.',
          ),
        ],
        gap,
        SettingsGroup(
          children: [
            // Beside a pointer the row is not the button, because signing
            // out forgets the key, and a stray click should not cost a
            // passphrase. A phone's row asks first instead.
            SettingsRow(
              key: const ValueKey('sign-out-row'),
              title: 'Sign out',
              onTap: pointer ? null : () => unawaited(_signOut()),
              trailing: pointer
                  ? SettingsRowButton(
                      key: const ValueKey('sign-out'),
                      label: 'Sign out',
                      onPressed: () => unawaited(_signOut()),
                    )
                  : null,
            ),
            SettingsRow(
              key: const ValueKey('delete-account'),
              title: 'Delete account…',
              destructive: true,
              onTap: () => confirmDeleteAccount(context, account),
            ),
          ],
        ),
        SettingsNote('Signing out keeps your notes on $_thisDevice.'),
      ],
    );
  }
}

/// Who is signed in: the picture, the name over the address, the plan and
/// sync as two chips, and Edit profile.
class _ProfileHead extends StatelessWidget {
  const _ProfileHead({
    required this.account,
    required this.chip,
    required this.onEdit,
  });

  final Account account;
  final String chip;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final user = account.user;
    if (user == null) return const SizedBox.shrink();
    final billing = account.billing;
    final plan = billing?.entitlements;
    final planChip = switch (plan) {
      null => null,
      _ when billing?.trialRunning ?? false => 'Pro trial',
      final plan when plan.isPro => 'Pro',
      _ => 'Free plan',
    };
    return _Hero(
      key: const ValueKey('profile-card'),
      mark: CrownedFace(
        extent: 72,
        pro: ownsPro(account),
        child: ProfileAvatar(
          key: const ValueKey('profile-avatar'),
          name: user.displayName,
          image: user.image,
          extent: 72,
        ),
      ),
      title: user.displayName,
      lines: [user.email],
      below: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: [
            if (planChip != null)
              _Chip(planChip, strong: true, gold: ownsPro(account)),
            _Chip(chip),
          ],
        ),
        SettingsRowButton(
          key: const ValueKey('edit-profile'),
          label: 'Edit profile',
          onPressed: onEdit,
        ),
      ],
    );
  }
}

/// A word in a pill: the plan, or where sync stands. Pro's is gold, with
/// the crown.
class _Chip extends StatelessWidget {
  const _Chip(this.label, {this.strong = false, this.gold = false});

  final String label;
  final bool strong;
  final bool gold;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: chromeStyle(
        size: 12,
        line: 18,
        weight: strong ? AppWeight.medium : AppWeight.regular,
        color: gold
            ? palette.goldText
            : strong
            ? palette.textPrimary
            : palette.textSecondary,
      ),
    );
    return DecoratedBox(
      key: gold ? const ValueKey('pro-chip') : null,
      decoration: BoxDecoration(
        color: gold ? palette.goldChip : palette.controlBackground,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Padding(
        padding: EdgeInsets.only(left: gold ? 7 : 8, right: 8),
        child: gold
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ProCrown(size: 12),
                  const SizedBox(width: 4),
                  Flexible(child: text),
                ],
              )
            : text,
      ),
    );
  }
}

/// Signing out another device: whether to also remove your notes from it,
/// off until ticked, and once ticked what that means.
class _RemoveNotesField extends StatelessWidget {
  const _RemoveNotesField({required this.remove});

  final ValueNotifier<bool> remove;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final touch = !AppPlatform.hasPointer;
    return ValueListenableBuilder<bool>(
      valueListenable: remove,
      builder: (context, on, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const ValueKey('device-remove-notes'),
            borderRadius: BorderRadius.circular(AppRadii.control),
            onTap: () => remove.value = !on,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: touch ? 44 : 28),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 20,
                    child: Checkbox(
                      value: on,
                      onChanged: (value) => remove.value = value ?? false,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Also remove my notes from it',
                      style: TextRole.body.style(palette),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (on) ...[
            const SizedBox(height: 6),
            Text(
              'Your notes leave it the next time it connects, and stay in '
              'your account and on your other devices. Anything on it that '
              'hasn’t synced yet is lost. If it has an older version of Kapy '
              'Notes, it’s only signed out and keeps its notes.',
              key: const ValueKey('device-remove-notes-note'),
              style: TextRole.meta.inColor(palette.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}

/// The account's signed-in devices: each one's mark, its name, and when it
/// was last seen, or that it is this one. Every other device has Sign out,
/// where the server can sign out one device.
class DevicesGroup extends StatelessWidget {
  const DevicesGroup({
    super.key,
    required this.devices,
    this.now,
    this.onLink,
    this.onSignOut,
    this.billing,
  });

  final List<SyncDevice> devices;

  /// The account's places, for the count, Add a device and the note under
  /// the group. Null, or with nothing limiting devices, the group is as it
  /// was before the limit.
  final Billing? billing;

  /// Link a device, the group's first row. Null leaves it out.
  final VoidCallback? onLink;

  /// Signs out another device, after asking. Null leaves Sign out off.
  final ValueChanged<SyncDevice>? onSignOut;

  /// What the list calls [device]: its own name, else what it is.
  static String nameOf(SyncDevice device) =>
      switch (cleanLinkName(device.name ?? '')) {
        '' => _unnamed(device.platform),
        final name => name,
      };

  /// For a test; the clock otherwise.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final billing = this.billing;
    final words = billing == null ? null : devicePlaceWords(billing);
    final places = words?.places;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsLabel(
          'Devices',
          action: places?.places == null
              ? null
              : PlacesCount(used: places!.used, places: places.places),
        ),
        SettingsGroup(
          children: [
            if (onLink case final link?)
              SettingsRow(
                key: const ValueKey('devices-link'),
                leading: const RowMark(KapyIcons.linkDeviceOutlined),
                title: 'Link a device',
                trailing: const SettingsValue(''),
                onTap: link,
              ),
            for (final (index, device) in devices.indexed)
              _row(context, index, device, waiting: places?.waiting ?? false),
            if (billing != null &&
                places != null &&
                places.places != null &&
                !places.waiting &&
                billing.canAddDevice)
              if (billing.devicePrice case final price?)
                _addRow(context, billing, places.places!, price),
          ],
        ),
        if (words != null) SettingsNote(words.footer),
      ],
    );
  }

  /// Room for one more device, bought ahead: the store's price as the button
  /// on a phone, and on a computer "Add for US$10", which opens checkout in
  /// the browser.
  Widget _addRow(
    BuildContext context,
    Billing billing,
    int places,
    String price,
  ) {
    final palette = context.palette;
    final touch = !AppPlatform.hasPointer;
    final onAdd = billing.activity == BillingActivity.idle
        ? () => unawaited(
            buyAndSay(context, billing, Sku.device1, inSheet: false),
          )
        : null;
    final busy = billing.activeSku == Sku.device1;
    return SettingsRow(
      key: const ValueKey('devices-add'),
      leading: SizedBox(
        width: touch ? 30 : 26,
        child: KapyIcon(
          KapyIcons.addRounded,
          size: touch ? 18 : 16,
          color: palette.accentText,
        ),
      ),
      title: 'Add a device',
      subtitle: busy && touch
          ? 'Waiting…'
          : AppPlatform.isDesktop
          ? 'For a ${ordinal(places + 1)} device, paid once in your browser'
          : 'For a ${ordinal(places + 1)} device, paid once',
      trailing: Semantics(
        label: 'Add a device, $price',
        excludeSemantics: true,
        button: true,
        child: SettingsRowButton(
          key: const ValueKey('devices-add-buy'),
          label: AppPlatform.isDesktop ? 'Add for $price' : price,
          onPressed: onAdd,
          padded: touch,
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    int index,
    SyncDevice device, {
    bool waiting = false,
  }) {
    final seen = SettingsValue(
      device.current
          ? [
              'This ${AppPlatform.isWindows ? 'PC' : thisDeviceWord}',
              if (waiting) 'Not syncing yet',
            ].join(' · ')
          : seenAgo(device.lastSeenAt, now: now),
      chevron: false,
    );
    final signOut = onSignOut;
    final offered = signOut != null && !device.current && device.id != null;
    // On a phone, and at large text, when a device was last seen goes under
    // its name, as Android writes any row's value, so the name keeps its line
    // and the button has the end of the row to itself.
    final touch = !AppPlatform.hasPointer;
    final under =
        offered && (touch || MediaQuery.textScalerOf(context).scale(10) > 15);
    // This device, waiting, says so under its name on a phone: the words
    // are too long for the end of the row.
    final waitingUnder = device.current && waiting && touch;
    return SettingsRow(
      key: ValueKey('device-$index'),
      leading: RowMark(markFor(device.platform)),
      title: nameOf(device),
      subtitle: under || waitingUnder ? seen.label : null,
      trailing: waitingUnder
          ? null
          : !offered
          ? seen
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!under) ...[seen, const SizedBox(width: 10)],
                SettingsRowButton(
                  key: ValueKey('device-sign-out-$index'),
                  label: 'Sign out…',
                  padded: touch,
                  onPressed: () => signOut(device),
                ),
              ],
            ),
    );
  }

  /// A device's mark: a laptop for a Mac, a phone, else a computer.
  static KapyIconData markFor(String? platform) => switch (platform) {
    'macos' => KapyIcons.laptopOutlined,
    'ios' || 'android' => KapyIcons.smartPhoneOutlined,
    _ => KapyIcons.computerOutlined,
  };

  static String _unnamed(String? platform) => switch (platform) {
    'macos' => 'Mac',
    'windows' => 'Windows PC',
    'linux' => 'Linux computer',
    'ios' => 'iPhone or iPad',
    'android' => 'Android device',
    _ => 'Unknown device',
  };
}

/// When something last happened, coarsely: Just now, 5 min ago, 2 hr ago,
/// Yesterday, 3 days ago, then the date.
String seenAgo(DateTime at, {DateTime? now}) {
  final clock = (now ?? DateTime.now()).toLocal();
  final local = at.toLocal();
  final ago = clock.difference(local);
  if (ago.inMinutes < 1) return 'Just now';
  if (ago.inHours < 1) return '${ago.inMinutes} min ago';
  final today = DateTime(clock.year, clock.month, clock.day);
  final day = DateTime(local.year, local.month, local.day);
  final days = today.difference(day).inDays;
  if (days < 1) return '${ago.inHours} hr ago';
  if (days == 1) return 'Yesterday';
  if (days < 7) return '$days days ago';
  return changeDate(local, now: clock);
}

/// A row's mark: a line drawing on a small raised square.
class RowMark extends StatelessWidget {
  const RowMark(this.glyph, {super.key});

  final KapyIconData glyph;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final touch = !AppPlatform.hasPointer;
    return Container(
      width: touch ? 30 : 26,
      height: touch ? 30 : 26,
      decoration: BoxDecoration(
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(touch ? 8 : 6),
      ),
      alignment: Alignment.center,
      child: KapyIcon(
        glyph,
        size: touch ? 17 : 15,
        color: palette.textSecondary,
      ),
    );
  }
}

Future<void> _runAccountAction(
  BuildContext context, {
  required String waiting,
  required String done,
  required Future<void> Function() action,
}) async {
  final progress = Toast.showProgress(context, waiting);
  try {
    await action();
    progress.success(done);
  } catch (_) {
    progress.error('Couldn’t reach Kapy cloud. Try again.');
  }
}

/// Deletes the account, once the address typed matches its own: the sheet
/// says what goes and what stays, and the red button repeats the action.
Future<void> confirmDeleteAccount(BuildContext context, Account account) async {
  final email = account.user?.email ?? '';
  final typed = ValueNotifier('');
  final matches = ValueNotifier(false);
  final sure = await showSettingsConfirm(
    context,
    title: 'Delete this account?',
    body:
        'This deletes your account, your synced notes and attachments, and '
        'your encryption key, for good. Notes on $_thisDevice stay here. '
        'Type your email to confirm.',
    action: 'Delete account',
    cancel: 'Keep my account',
    actionKey: const ValueKey('delete-account-confirm'),
    field: _EmailField(email: email, typed: typed, matches: matches),
    ready: matches,
  );
  final address = typed.value.trim();
  typed.dispose();
  matches.dispose();
  if (!sure || !context.mounted) return;
  final progress = Toast.showProgress(context, 'Deleting account…');
  if (await account.deleteAccount(address)) {
    progress.success('Account deleted');
  } else {
    progress.error(account.lastError ?? 'Could not delete account');
  }
}

/// Delete account's field: the address typed, and whether it is the
/// account's own.
class _EmailField extends StatefulWidget {
  const _EmailField({
    required this.email,
    required this.typed,
    required this.matches,
  });

  final String email;
  final ValueNotifier<String> typed;
  final ValueNotifier<bool> matches;

  @override
  State<_EmailField> createState() => _EmailFieldState();
}

class _EmailFieldState extends State<_EmailField> {
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final text = _controller.text;
      widget.typed.value = text;
      widget.matches.value =
          widget.email.isNotEmpty &&
          text.trim().toLowerCase() == widget.email.trim().toLowerCase();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SettingsField(
    key: const ValueKey('delete-account-email'),
    controller: _controller,
    hint: widget.email,
    autofocus: true,
    keyboardType: TextInputType.emailAddress,
    onSubmitted: () {
      if (widget.matches.value) Navigator.of(context).pop(true);
    },
  );
}
