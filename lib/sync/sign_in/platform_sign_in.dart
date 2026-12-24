import '../../core/platform.dart';
import '../auth_api.dart';
import 'apple_sign_in.dart';
import 'google_sign_in.dart';
import 'sign_in_flow.dart';

/// Google and Apple the way this device signs in with them.
class PlatformSignInFlows implements SignInFlows {
  PlatformSignInFlows({required this.google, required this.apple});

  final GoogleSignIn google;
  final AppleSignIn apple;

  @override
  bool supports(SignInProvider provider) => switch (provider) {
    SignInProvider.google =>
      AppPlatform.isIOS
          ? google.clients.iPhone.isNotEmpty
          : AppPlatform.isAndroid
          ? google.clients.web.isNotEmpty
          : AppPlatform.isDesktop && google.clients.desktop.isNotEmpty,
    // Apple's own sheet on an iPhone, and our server's page elsewhere: no
    // client of the app's own to be missing.
    SignInProvider.apple => AppPlatform.isMobile || AppPlatform.isDesktop,
  };

  @override
  Future<SignInFlowResult> run(SignInProvider provider) async {
    if (!supports(provider)) {
      return const SignInFlowFailed(SignInFlowProblem.failed);
    }
    return switch (provider) {
      SignInProvider.google =>
        AppPlatform.isIOS
            ? google.onIPhone()
            : AppPlatform.isAndroid
            ? google.onAndroid()
            : google.onComputer(),
      SignInProvider.apple =>
        AppPlatform.isIOS
            ? apple.onIPhone()
            : AppPlatform.isAndroid
            ? apple.onAndroid()
            : apple.onComputer(),
    };
  }

  @override
  Future<void> cancel() async {
    await google.cancel();
    await apple.cancel();
  }
}
