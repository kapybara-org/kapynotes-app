import 'dart:async';

import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/sync/sign_in/sign_in_flow.dart';

/// Google's and Apple's sign-ins on a device, answering whatever a test
/// says, without a browser, a sheet or the network.
class FakeSignInFlows implements SignInFlows {
  FakeSignInFlows({this.runnable = const {...SignInProvider.values}});

  /// The providers this build "has a client for".
  Set<SignInProvider> runnable;

  /// What the next run answers; a credential with the raw nonce 'n' x 43
  /// when null.
  SignInFlowResult? next;

  /// Holds a run until completed, as a browser that is still open.
  Completer<void>? hold;

  final List<SignInProvider> runs = [];
  int cancels = 0;

  static final String nonce = 'n' * 43;

  @override
  bool supports(SignInProvider provider) => runnable.contains(provider);

  @override
  Future<SignInFlowResult> run(SignInProvider provider) async {
    runs.add(provider);
    await hold?.future;
    return next ??
        SignInFlowCredential(
          ProviderCredential(
            provider: provider,
            nonce: nonce,
            idToken: provider == SignInProvider.google ? 'google-token' : null,
            handoff: provider == SignInProvider.apple ? 'h' * 20 : null,
          ),
        );
  }

  @override
  Future<void> cancel() async => cancels++;
}
