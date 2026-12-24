import AuthenticationServices
import Flutter
import UIKit

/// Backs the `kapynotes/apple_sign_in` channel on the iPhone
/// (lib/sync/sign_in/apple_sign_in.dart): Apple's own Sign in with Apple
/// sheet.
///
/// `signIn` takes `{nonce}`, the SHA-256 of the nonce Dart keeps, and asks
/// for the name and the email. It answers `{identityToken, authorizationCode,
/// givenName, familyName}`; Apple gives the name only the first time, so
/// either part may be missing. Closing the sheet answers the error
/// `cancelled`. Nothing is kept here.
final class AppleSignIn: NSObject, ASAuthorizationControllerDelegate,
  ASAuthorizationControllerPresentationContextProviding
{
  static let channelName = "kapynotes/apple_sign_in"

  private var controller: ASAuthorizationController?
  private var pending: FlutterResult?

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    let signIn = AppleSignIn()
    channel.setMethodCallHandler { call, result in signIn.handle(call, result) }
    return channel
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "signIn":
      let arguments = call.arguments as? [String: Any] ?? [:]
      guard let nonce = arguments["nonce"] as? String, !nonce.isEmpty else {
        result(FlutterError(code: "failed", message: "no nonce", details: nil))
        return
      }
      start(nonce, result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func start(_ nonce: String, _ result: @escaping FlutterResult) {
    // Only the newest sign-in is waited on; one still showing ends as closed.
    finish(FlutterError(code: "cancelled", message: nil, details: nil))
    let request = ASAuthorizationAppleIDProvider().createRequest()
    request.requestedScopes = [.fullName, .email]
    request.nonce = nonce
    let controller = ASAuthorizationController(authorizationRequests: [request])
    controller.delegate = self
    controller.presentationContextProvider = self
    self.controller = controller
    pending = result
    controller.performRequests()
  }

  func authorizationController(
    controller: ASAuthorizationController,
    didCompleteWithAuthorization authorization: ASAuthorization
  ) {
    guard controller === self.controller else { return }
    guard
      let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
      let tokenData = credential.identityToken,
      let token = String(data: tokenData, encoding: .utf8)
    else {
      finish(FlutterError(code: "failed", message: nil, details: nil))
      return
    }
    var answer: [String: Any] = ["identityToken": token]
    if let codeData = credential.authorizationCode,
      let code = String(data: codeData, encoding: .utf8)
    {
      answer["authorizationCode"] = code
    }
    if let given = credential.fullName?.givenName { answer["givenName"] = given }
    if let family = credential.fullName?.familyName { answer["familyName"] = family }
    finish(answer)
  }

  func authorizationController(
    controller: ASAuthorizationController,
    didCompleteWithError error: Error
  ) {
    guard controller === self.controller else { return }
    let cancelled = (error as? ASAuthorizationError)?.code == .canceled
    finish(FlutterError(code: cancelled ? "cancelled" : "failed", message: nil, details: nil))
  }

  func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
    keyWindowAnchor()
  }

  private func finish(_ answer: Any?) {
    let result = pending
    pending = nil
    controller = nil
    result?(answer)
  }
}
