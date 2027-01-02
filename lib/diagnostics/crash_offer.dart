import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../audio/voice_recording_controller.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../meetings/meeting_control.dart';
import '../sync/account.dart';
import '../sync/contact.dart';
import '../ui/account/sync_pane.dart';
import '../ui/settings_rows.dart';
import '../ui/sheet_grabber.dart';
import '../ui/touch_sheet.dart';
import 'crash_box.dart';
import 'crash_hooks.dart';
import 'crash_text.dart';

/// The next open after a crash. One card, once, and not while the person is
/// in the first-run steps, a call, a meeting or a recording.
class CrashOffer extends StatefulWidget {
  const CrashOffer({
    super.key,
    required this.child,
    required this.held,
    this.recording,
    this.meeting,
    this.account,
    this.box,
    this.onSend,
  });

  final Widget child;
  final bool Function() held;
  final VoiceRecordingController? recording;
  final MeetingControl? meeting;
  final Account? account;

  /// Set by a test. The app uses [CrashHooks].
  final CrashBox? box;
  final Future<void> Function(CrashReport report)? onSend;

  @override
  State<CrashOffer> createState() => _CrashOfferState();
}

class _CrashOfferState extends State<CrashOffer> {
  bool _showing = false;
  Timer? _wait;

  CrashBox? get _box => widget.box ?? CrashHooks.instance?.box;

  @override
  void initState() {
    super.initState();
    widget.recording?.addListener(_nudge);
    widget.meeting?.addListener(_nudge);
    widget.account?.addListener(_nudge);
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  @override
  void didUpdateWidget(CrashOffer old) {
    super.didUpdateWidget(old);
    if (old.recording != widget.recording) {
      old.recording?.removeListener(_nudge);
      widget.recording?.addListener(_nudge);
    }
    if (old.meeting != widget.meeting) {
      old.meeting?.removeListener(_nudge);
      widget.meeting?.addListener(_nudge);
    }
    if (old.account != widget.account) {
      old.account?.removeListener(_nudge);
      widget.account?.addListener(_nudge);
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    widget.recording?.removeListener(_nudge);
    widget.meeting?.removeListener(_nudge);
    widget.account?.removeListener(_nudge);
    super.dispose();
  }

  Future<void> _open() async {
    if (widget.box == null) {
      final hooks = CrashHooks.instance;
      if (hooks != null && !hooks.opened) await hooks.open();
    }
    if (!mounted) return;
    _nudge();
  }

  void _nudge() {
    if (!mounted || _showing) return;
    final box = _box;
    if (box == null || box.pending.isEmpty) {
      _wait?.cancel();
      _wait = null;
      return;
    }
    if (widget.held()) {
      _wait ??= Timer.periodic(const Duration(seconds: 1), (_) => _nudge());
      return;
    }
    _wait?.cancel();
    _wait = null;
    unawaited(_show(box));
  }

  Future<void> _show(CrashBox box) async {
    if (widget.held() || box.pending.isEmpty) {
      _nudge();
      return;
    }
    final report = box.pending.first;
    _showing = true;
    await showSheetOrDialog<void>(
      context,
      routeSettings: const RouteSettings(name: 'crash-report'),
      builder: (asSheet) => CrashCard(
        asSheet: asSheet,
        report: report,
        box: box,
        email: contactPersonOf(widget.account)?.email,
        onSend: (reply) async {
          final preview = box.preview(report, reply: reply);
          final send = widget.onSend;
          if (send != null) {
            await send(preview);
          } else {
            await CrashHooks.instance?.sendReport(
              preview,
              token: widget.account?.token,
            );
          }
        },
        onLater: () => box.dismiss(report.id),
      ),
    );
    if (box.pending.any((item) => item.id == report.id)) {
      await box.dismiss(report.id);
    }
    _showing = false;
    if (mounted) _nudge();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The card. Send report, Not now, and See what’s sent, which is the report
/// itself in plain words.
class CrashCard extends StatefulWidget {
  const CrashCard({
    super.key,
    required this.asSheet,
    required this.report,
    required this.box,
    required this.onSend,
    required this.onLater,
    this.email,
  });

  final bool asSheet;
  final CrashReport report;
  final CrashBox box;
  final String? email;
  final Future<void> Function(String? reply) onSend;
  final Future<void> Function() onLater;

  @override
  State<CrashCard> createState() => _CrashCardState();
}

class _CrashCardState extends State<CrashCard> {
  final _email = TextEditingController();
  bool _reply = false;
  bool _details = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _email.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  String? get _address {
    final signedIn = widget.email?.trim();
    if (signedIn != null && signedIn.isNotEmpty) return signedIn;
    final typed = _email.text.trim();
    return crashEmailOk(typed) ? typed : null;
  }

  bool get _canSend => !_sending && (!_reply || _address != null);

  @override
  void dispose() {
    _email.removeListener(_changed);
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!_canSend) return;
    setState(() => _sending = true);
    await widget.onSend(_reply ? _address : null);
    if (!mounted) return;
    Navigator.maybePop(context);
  }

  Future<void> _later() async {
    await widget.onLater();
    if (!mounted) return;
    Navigator.maybePop(context);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = !AppPlatform.hasPointer;
    final body = _body(palette, phone);
    if (!widget.asSheet) {
      return Dialog(
        key: const ValueKey('crash-card'),
        backgroundColor: palette.surfaceBackground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 420,
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: body,
        ),
      );
    }
    final card = inTouchCard(context);
    return Material(
      key: const ValueKey('crash-card'),
      color: palette.surfaceBackground,
      borderRadius: card
          ? BorderRadius.circular(AppRadii.surface)
          : const BorderRadius.vertical(top: Radius.circular(AppRadii.surface)),
      clipBehavior: Clip.antiAlias,
      child: body,
    );
  }

  Widget _body(CalcPalette palette, bool phone) {
    final title = widget.report.kind == 'unresponsive'
        ? 'Kapy Notes stopped answering'
        : 'Kapy Notes closed unexpectedly';
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.asSheet && !inTouchCard(context)) const SheetGrabber(),
        Padding(
          padding: EdgeInsets.fromLTRB(20, widget.asSheet ? 8 : 18, 20, 0),
          child: Semantics(
            header: true,
            child: Text(
              _details ? 'What we’ll send' : title,
              style: TextRole.title.style(palette, touch: phone),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
          child: _details ? _sent(palette) : _ask(palette, phone),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: _actions(palette, phone),
        ),
      ],
    );
    return SingleChildScrollView(child: column);
  }

  Widget _ask(CalcPalette palette, bool phone) {
    final signedIn = widget.email?.trim();
    final known = signedIn != null && signedIn.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'You can send us a short report so we can look. It doesn’t include anything you wrote.',
          style: chromeStyle(
            size: SettingsMetrics.noteSize,
            line: SettingsMetrics.noteLine,
            weight: AppWeight.regular,
            color: palette.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        SettingsToggleRow(
          title: 'Let us write back',
          subtitle: !_reply
              ? 'Off, we don’t know who sent it.'
              : known
              ? 'We’ll reply to $signedIn.'
              : 'Add your email, and we’ll write back.',
          value: _reply,
          inset: 0,
          onChanged: (value) => setState(() => _reply = value),
        ),
        if (_reply && !known) ...[
          const SizedBox(height: 8),
          SettingsField(
            key: const ValueKey('crash-email'),
            controller: _email,
            hint: 'you@example.com',
            keyboardType: TextInputType.emailAddress,
            autofill: const [AutofillHints.email],
            onSubmitted: () {
              unawaited(_send());
            },
          ),
        ],
      ],
    );
  }

  Widget _sent(CalcPalette palette) {
    final preview = widget.box.preview(
      widget.report,
      reply: _reply ? _address : null,
    );
    final lines = crashLines(preview);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < lines.length; i++)
          Text(
            lines[i],
            key: ValueKey('crash-line-$i'),
            style: chromeStyle(
              size: SettingsMetrics.noteSize,
              line: SettingsMetrics.noteLine,
              weight: AppWeight.regular,
              color: palette.textSecondary,
            ),
          ),
        const SizedBox(height: 8),
        Text(
          'Nothing you wrote is in this.',
          style: chromeStyle(
            size: SettingsMetrics.noteSize,
            line: SettingsMetrics.noteLine,
            weight: AppWeight.regular,
            color: palette.textTertiary,
          ),
        ),
      ],
    );
  }

  /// The theme's text button pads its label in by 16. Here the words sit on
  /// the same edges as the title and the send button.
  ButtonStyle _edgeLabel(bool phone, {required bool end}) {
    return TextButton.styleFrom(
      padding: EdgeInsets.symmetric(vertical: phone ? 12 : 8),
      minimumSize: Size(0, phone ? 44 : 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      alignment: end ? Alignment.centerRight : Alignment.centerLeft,
      visualDensity: VisualDensity.standard,
    );
  }

  Widget _actions(CalcPalette palette, bool phone) {
    final height = phone ? 48.0 : 36.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: height,
          child: FilledButton(
            key: const ValueKey('crash-send'),
            onPressed: _canSend ? _send : null,
            style: FilledButton.styleFrom(
              backgroundColor: palette.accentFill,
              foregroundColor: palette.onAccent,
              disabledBackgroundColor: palette.accentFill.withValues(alpha: 0.45),
              disabledForegroundColor: palette.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(phone ? 14 : 8),
              ),
              textStyle: chromeStyle(
                size: phone ? 17 : 14,
                line: phone ? 22 : 18,
                weight: AppWeight.medium,
                color: palette.onAccent,
              ),
            ),
            child: Text(_sending ? 'Sending…' : 'Send report'),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            TextButton(
              key: const ValueKey('crash-later'),
              style: _edgeLabel(phone, end: false),
              onPressed: _sending ? null : _later,
              child: const Text('Not now'),
            ),
            const Spacer(),
            TextButton(
              key: const ValueKey('crash-see'),
              style: _edgeLabel(phone, end: true),
              onPressed: () => setState(() => _details = !_details),
              child: Text(_details ? 'Back' : 'See what’s sent'),
            ),
          ],
        ),
      ],
    );
  }
}
