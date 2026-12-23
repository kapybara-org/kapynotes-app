import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/toast.dart';
import '../../sync/account.dart';
import '../../sync/auth_api.dart'
    show SignInMethod, SignInMethodKind, SignInProvider;
import '../settings_rows.dart';

// Sign-in and security's Ways to sign in: the emailed code, always there,
// then Google and Apple where they're linked, or where they could be added.
// The password keeps its own group below.

/// The rows Ways to sign in shows for Google and Apple: each one linked,
/// and each one this device can add once the server has said what's linked.
List<SignInProvider> providerWays(Account account) {
  final methods = account.signInMethods;
  return [
    for (final provider in Account.providerOrder)
      if (linkedWay(methods, provider) != null ||
          (methods != null && account.canSignInWith(provider)))
        provider,
  ];
}

/// The way in [provider] gives, when it's linked.
SignInMethod? linkedWay(List<SignInMethod>? methods, SignInProvider provider) {
  for (final method in methods ?? const <SignInMethod>[]) {
    if (method.provider == provider) return method;
  }
  return null;
}

/// The emailed code to the account's own address: always a way in, and
/// never removed. Asks the server for the ways in as the page opens.
class EmailCodeRow extends StatefulWidget {
  const EmailCodeRow({super.key, required this.account});

  final Account account;

  @override
  State<EmailCodeRow> createState() => _EmailCodeRowState();
}

class _EmailCodeRowState extends State<EmailCodeRow> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.account.loadSignInMethods());
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    SignInMethod? code;
    for (final method in account.signInMethods ?? const <SignInMethod>[]) {
      if (method.kind == SignInMethodKind.code) code = method;
    }
    return SettingsRow(
      title: 'Email code',
      subtitle: code?.reachable == false
          ? 'Email to this address isn’t reaching you'
          : null,
      trailing: SettingsValue(
        code?.email ?? account.user?.email ?? '',
        chevron: false,
      ),
    );
  }
}

/// Google or Apple: its address and Remove… when it's linked, or Add.
class ProviderWayRow extends StatefulWidget {
  const ProviderWayRow({
    super.key,
    required this.account,
    required this.provider,
  });

  final Account account;
  final SignInProvider provider;

  @override
  State<ProviderWayRow> createState() => _ProviderWayRowState();
}

class _ProviderWayRowState extends State<ProviderWayRow> {
  bool _busy = false;

  SignInProvider get _provider => widget.provider;

  Future<void> _add() async {
    setState(() => _busy = true);
    final change = await widget.account.linkProvider(_provider);
    if (!mounted) return;
    setState(() => _busy = false);
    if (change.cancelled) return;
    if (change.problem case final problem?) {
      Toast.show(context, problem, isError: true, long: true);
    } else {
      Toast.show(context, '${_provider.label} added');
    }
  }

  Future<void> _remove() async {
    final name = _provider.label;
    final methods = widget.account.signInMethods ?? const <SignInMethod>[];
    final codeReaches = !methods.any(
      (method) => method.kind == SignInMethodKind.code && !method.reachable,
    );
    final hasPassword = methods.any(
      (method) => method.kind == SignInMethodKind.password,
    );
    final otherProvider = methods
        .map((method) => method.provider)
        .whereType<SignInProvider>()
        .where((provider) => provider != _provider)
        .firstOrNull;
    final stillIn = codeReaches
        ? 'a code we email you'
        : hasPassword
        ? 'your password'
        : otherProvider != null
        ? otherProvider.label
        : 'a code we email you';
    final confirmed = await showSettingsConfirm(
      context,
      title: 'Remove $name?',
      body:
          'You won’t sign in to Kapy Notes with $name any more. You can '
          'still sign in with $stillIn.',
      action: 'Remove',
      actionKey: ValueKey('remove-${_provider.name}-confirm'),
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    final progress = Toast.showProgress(context, 'Removing $name…');
    final change = await widget.account.unlinkProvider(_provider);
    if (mounted) setState(() => _busy = false);
    if (change.problem case final problem?) {
      progress.error(problem, long: true);
    } else {
      progress.success('$name removed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final linked = linkedWay(widget.account.signInMethods, _provider);
    final String? address = switch (linked) {
      null => null,
      SignInMethod(privateEmail: true) => 'Hidden email',
      SignInMethod(:final email) => email,
    };
    return SettingsRow(
      title: _provider.label,
      trailing: linked == null
          ? SettingsRowButton(
              key: ValueKey('add-${_provider.name}'),
              label: 'Add',
              onPressed: _busy ? null : () => unawaited(_add()),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (address != null && address.isNotEmpty) ...[
                  Flexible(child: SettingsValue(address, chevron: false)),
                  const SizedBox(width: 10),
                ],
                SettingsRowButton(
                  key: ValueKey('remove-${_provider.name}'),
                  label: 'Remove…',
                  onPressed: _busy ? null : () => unawaited(_remove()),
                ),
              ],
            ),
    );
  }
}
