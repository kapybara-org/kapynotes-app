import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/toast.dart';
import '../../sync/account.dart';
import '../../sync/auth_api.dart';
import '../settings_rows.dart';

/// Ends the session of every other device on the account, after asking.
///
/// The counterweight to sessions that last a year: a lost phone stays signed
/// in until somebody signs it out, and this is how to do that from here.
class SignOutOthersRow extends StatelessWidget {
  const SignOutOthersRow({super.key, required this.account});

  final Account account;

  @override
  Widget build(BuildContext context) => SettingsRow(
    title: 'Other devices',
    trailing: SettingsRowButton(
      key: const ValueKey('sign-out-others'),
      label: 'Sign out…',
      onPressed: () => unawaited(_confirm(context)),
    ),
  );

  Future<void> _confirm(BuildContext context) async {
    final confirmed = await showSettingsConfirm(
      context,
      title: 'Sign out other devices?',
      body:
          'Every other device signed in to this account stops syncing until '
          'it signs in again. Notes on those devices stay there.',
      action: 'Sign out',
      actionKey: const ValueKey('sign-out-others-confirm'),
    );
    if (!confirmed || !context.mounted) return;
    final progress = Toast.showProgress(context, 'Signing out other devices…');
    switch (await account.signOutOtherDevices()) {
      case SignOutElsewhere.done:
        progress.success('Other devices signed out');
      case SignOutElsewhere.sessionEnded:
        progress.error("This device's session has ended. Sign in again.");
      case SignOutElsewhere.failed:
        progress.error('Couldn’t reach Kapy cloud. Try again.');
    }
  }
}
