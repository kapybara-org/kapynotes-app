import AuthenticationServices
import Flutter
import UIKit

/// Backs the `kapynotes/web_auth_session` channel on the iPhone
/// (lib/core/oauth/web_auth_session.dart): a sign-in in iOS's own sign-in
/// sheet (ASWebAuthenticationSession).
///
/// `start` takes `{url, scheme}`, shows the page at `url`, and answers the
/// address the page was sent back to on `scheme`. The sheet catches that
/// scheme itself, so it needs no entry in Info.plist and no other app can
/// take the answer. It shares Safari's sign-ins, so a person already signed
/// in there needn't type a password again. Closing the sheet answers the
/// error `cancelled`; `cancel` closes it from Dart. Dart checks the
/// answer's state; nothing is kept here.
final class WebAuthSession: NSObject, ASWebAuthenticationPresentationContextProviding {
  static let channelName = "kapynotes/web_auth_session"

  private var session: ASWebAuthenticationSession?

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    let webAuth = WebAuthSession()
    channel.setMethodCallHandler { call, result in webAuth.handle(call, result) }
    return channel
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      let arguments = call.arguments as? [String: Any] ?? [:]
      guard
        let url = (arguments["url"] as? String).flatMap(URL.init(string:)),
        url.scheme == "https",
        let scheme = arguments["scheme"] as? String, !scheme.isEmpty
      else {
        result(FlutterError(code: "failed", message: "no page to open", details: nil))
        return
      }
      start(url, scheme, result)
    case "cancel":
      session?.cancel()
      session = nil
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func start(_ url: URL, _ scheme: String, _ result: @escaping FlutterResult) {
    session?.cancel()
    // A session's answer clears the field only while it's still the one
    // there: an earlier one, cancelled by this start, answers later.
    weak var started: ASWebAuthenticationSession?
    let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) {
      [weak self] answer, error in
      DispatchQueue.main.async {
        if let self, let started, self.session === started { self.session = nil }
        if let answer {
          result(answer.absoluteString)
        } else if let error = error as? ASWebAuthenticationSessionError,
          error.code == .canceledLogin
        {
          result(FlutterError(code: "cancelled", message: nil, details: nil))
        } else {
          result(FlutterError(code: "failed", message: nil, details: nil))
        }
      }
    }
    started = session
    session.presentationContextProvider = self
    session.prefersEphemeralWebBrowserSession = false
    self.session = session
    if !session.start() {
      self.session = nil
      result(FlutterError(code: "failed", message: "the sheet didn't open", details: nil))
    }
  }

  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    keyWindowAnchor()
  }
}

/// The window a sign-in sheet shows over: the key window of the scene in
/// front.
func keyWindowAnchor() -> ASPresentationAnchor {
  let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
  let scene =
    scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
  return scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
    ?? ASPresentationAnchor()
}
