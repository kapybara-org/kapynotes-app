import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/theme.dart';
import '../core/toast.dart';
import '../sync/joining.dart';
import '../sync/safety.dart';
import '../sync/sharing.dart';
import '../sync/sync_api.dart';
import 'editor/editor_context_menu.dart';
import 'tonal_button.dart';

/// The two screens sharing needs in order to be somewhere people can be
/// protected from each other: the rules, and the way to report a breach of
/// them.

/// The rules of a shared space, shown before somebody can take part in one.
///
/// Returns true if they accepted. A person who does not accept simply does not
/// share — there is no partial state, and nothing is held against them.
Future<bool> showSharingTermsSheet(
  BuildContext context, {
  required Sharing sharing,
}) async {
  final accepted = await showDialog<bool>(
    context: context,
    // The one dialog in the app that cannot be dismissed by tapping past it:
    // agreeing is a decision, and a stray tap is not one.
    barrierDismissible: false,
    builder: (context) => _TermsSheet(sharing: sharing),
  );
  return accepted ?? false;
}

class _TermsSheet extends StatefulWidget {
  const _TermsSheet({required this.sharing});
  final Sharing sharing;

  @override
  State<_TermsSheet> createState() => _TermsSheetState();
}

class _TermsSheetState extends State<_TermsSheet> {
  bool _busy = false;
  String? _error;

  Future<void> _accept() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final progress = Toast.showProgress(context, 'Enabling sharing…');
    try {
      await widget.sharing.acceptTerms();
      if (mounted) {
        Navigator.of(context).pop(true);
        progress.success('Sharing enabled');
      } else {
        progress.dismiss();
      }
    } catch (error) {
      final message = describeSharingError(error);
      if (mounted) {
        setState(() {
          _busy = false;
          _error = message;
        });
        progress.error('Could not enable sharing');
      } else {
        progress.dismiss();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AlertDialog(
      title: const Text('Before you share'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                sharingTermsSummary,
                style: TextStyle(
                  fontSize: AppTypeScale.body,
                  color: palette.textSecondary,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () =>
                      unawaitedLaunch('https://kapynotes.com/terms'),
                  child: const Text('Read the full terms'),
                ),
              ),
              if (_error case final error?) ...[
                const SizedBox(height: 8),
                Text(
                  error,
                  style: TextStyle(
                    fontSize: AppTypeScale.small,
                    color: palette.dangerText,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        QuietTextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Not now'),
        ),
        FilledButton(
          key: const ValueKey('accept-sharing-terms'),
          onPressed: _busy ? null : _accept,
          child: const Text('I agree'),
        ),
      ],
    );
  }
}

/// Reports an invitation, a note, or a person.
///
/// The consent step is the part that matters. Everything except a note's text
/// is already visible to the server, so reporting costs nothing; a note's text
/// is not, and attaching it is a decision made once, in front of a sentence
/// that says exactly what it does.
Future<bool> showReportDialog(
  BuildContext context, {
  required Sharing sharing,
  required ReportTarget target,
}) async {
  final filed = await showDialog<bool>(
    context: context,
    builder: (context) => _ReportDialog(sharing: sharing, target: target),
  );
  return filed ?? false;
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog({required this.sharing, required this.target});
  final Sharing sharing;
  final ReportTarget target;

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  final _details = TextEditingController();
  ReportReason _reason = ReportReason.spam;
  bool _includeContent = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _file() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final progress = Toast.showProgress(context, 'Sending report…');
    try {
      await widget.sharing.report(
        target: widget.target,
        reason: _reason,
        details: _details.text,
        includeContent: _includeContent,
      );
      if (!mounted) {
        progress.dismiss();
        return;
      }
      Navigator.of(context).pop(true);
      progress.success('Report sent. We will review it.');
    } catch (error) {
      final message = describeSharingError(error);
      if (mounted) {
        setState(() {
          _busy = false;
          _error = message;
        });
        progress.error('Could not send report');
      } else {
        progress.dismiss();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final target = widget.target;

    return AlertDialog(
      title: Text('Report ${target.what}'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'A person reviews every report, usually within '
                '$reportResponseDays business days.',
                style: TextStyle(
                  fontSize: AppTypeScale.body,
                  color: palette.textSecondary,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 14),
              RadioGroup<ReportReason>(
                groupValue: _reason,
                // RadioGroup wants a non-null callback; disabling is done by
                // ignoring the change while a report is in flight.
                onChanged: (value) {
                  if (_busy || value == null) return;
                  setState(() => _reason = value);
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final reason in ReportReason.values)
                      RadioListTile<ReportReason>(
                        key: ValueKey('reason-${reason.name}'),
                        value: reason,
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: Text(
                          reason.label,
                          style: TextStyle(
                            fontSize: AppTypeScale.body,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('report-details'),
                contextMenuBuilder: kapyTextFieldMenu,
                controller: _details,
                enabled: !_busy,
                maxLines: 3,
                maxLength: 2000,
                style: TextStyle(
                  fontSize: AppTypeScale.control,
                  color: palette.textPrimary,
                ),
                decoration: InputDecoration(
                  hintText: 'Anything else we should know (optional)',
                  isDense: true,
                  filled: true,
                  fillColor: palette.controlBackground,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadii.control),
                    borderSide: BorderSide(
                      color: palette.controlBorder,
                      width: AppHairline.of(context),
                    ),
                  ),
                ),
              ),
              if (target.canAttachContent) ...[
                const SizedBox(height: 6),
                // The whole encryption story, restated at the one moment it
                // could be given up, in the words it actually means.
                CheckboxListTile(
                  key: const ValueKey('include-note-content'),
                  value: _includeContent,
                  onChanged: _busy
                      ? null
                      : (value) =>
                            setState(() => _includeContent = value ?? false),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    'Send us a copy of this note',
                    style: TextStyle(
                      fontSize: AppTypeScale.body,
                      color: palette.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Notes are normally unreadable to us. Selecting this sends '
                    'an unencrypted copy of the text for this report only.',
                    style: TextStyle(
                      fontSize: AppTypeScale.small,
                      color: palette.textSecondary,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
              if (_error case final error?) ...[
                const SizedBox(height: 8),
                Text(
                  error,
                  style: TextStyle(
                    fontSize: AppTypeScale.small,
                    color: palette.dangerText,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        QuietTextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('file-report'),
          onPressed: _busy ? null : _file,
          child: const Text('Report'),
        ),
      ],
    );
  }
}

/// Opens a URL and swallows the failure. A link that will not open is worth
/// less than a crash is expensive.
void unawaitedLaunch(String url) =>
    unawaited(launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication));

/// One sentence for whatever went wrong, in place of an exception nobody sees.
///
/// It lives here rather than in the share sheet because the terms and report
/// dialogs need it too, and the share sheet imports them.
String describeSharingError(Object error) => switch (error) {
  InviteLimitException(:final reason, :final room) => switch (reason) {
    InviteLimitReason.pending =>
      room == 0
          ? 'Too many people are still to accept. Nothing was sent.'
          : 'Only $room more can be invited until some accept. Nothing was sent.',
    InviteLimitReason.full =>
      room == 0
          ? 'This space is full. Nothing was sent.'
          : 'This space has room for $room more. Nothing was sent.',
    InviteLimitReason.today =>
      room == 0
          ? 'That is enough invitations for today. Nothing was sent.'
          : 'You can send $room more invitations today. Nothing was sent.',
  },
  SyncAuthException() => 'Sign in again to share notes.',
  SyncOutdatedException() => 'Update Kapy Notes to keep sharing.',
  SyncRefusedException(:final code) => switch (code) {
    termsRequiredCode => 'Agree to the sharing rules first.',
    // Starting or growing a space, on Free: never an exit, which stay open.
    proRequiredCode => 'Sharing is part of Pro.',
    'view-only' => 'You have View only access to this space.',
    'already a member' => 'They are already in this space.',
    'too many pending invitations' => 'Too many invitations are still pending.',
    'too many invitations today' => 'Daily invitation limit reached.',
    'too many reports today' => 'Daily report limit reached.',
    'the space is full' => 'This space is full.',
    storageFullCode => 'Not enough storage for this.',
    'the new owner does not hold the key yet' =>
      'They have to be let in before they can take over.',
    'no such invitation' =>
      'That invitation is not for this account, or has expired.',
    'owned-spaces' => 'Hand over or stop sharing your spaces first.',
    'you cannot block yourself' => 'That is your own address.',
    'no such link' => 'That link expired or was disabled.',
    'too many requests' =>
      'Too many people are waiting to join. Ask the owner to let some in.',
    'confirm your email address first' => 'Confirm your email address first.',
    _ => 'That action is not available.',
  },
  SyncTransientException() =>
    'Couldn’t reach Kapy cloud. Try again in a moment.',
  SyncProtocolException(:final message) => message,
  _ => 'That did not work.',
};
