import '../auth_api.dart';

/// What running Google's or Apple's own sign-in on this device came to.
sealed class SignInFlowResult {
  const SignInFlowResult();
}

/// The provider vouched for someone: send this to the server.
class SignInFlowCredential extends SignInFlowResult {
  const SignInFlowCredential(this.credential);
  final ProviderCredential credential;
}

/// The person closed the page or the sheet, or chose no account. Nothing to
/// say: the button is there to press again.
class SignInFlowCancelled extends SignInFlowResult {
  const SignInFlowCancelled();
}

/// Why a sign-in on this device stopped short.
enum SignInFlowProblem {
  /// The provider or the server couldn't be reached.
  offline,

  /// Nothing came back before the wait ran out.
  timedOut,

  /// Anything else: a page that wouldn't open, an answer that made no sense.
  failed,
}

class SignInFlowFailed extends SignInFlowResult {
  const SignInFlowFailed(this.problem);
  final SignInFlowProblem problem;
}

/// Runs Google's or Apple's sign-in the way this device does it, and hands
/// back what the server needs. Never sees a note or a key.
abstract class SignInFlows {
  /// Whether this build can run [provider] here: it has the client it needs.
  bool supports(SignInProvider provider);

  /// Runs [provider]'s sign-in with a fresh nonce.
  Future<SignInFlowResult> run(SignInProvider provider);

  /// Stops a sign-in still waiting on a browser; its [run] answers
  /// [SignInFlowCancelled].
  Future<void> cancel();
}
