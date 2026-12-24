import 'package:url_launcher/url_launcher.dart';

/// Opens [uri], answering whether it opened.
typedef BrowserLauncher = Future<bool> Function(Uri uri);

/// The system browser, where a computer signs in: it has the person's saved
/// sign-ins, and the app never sees what they type there.
Future<bool> openInSystemBrowser(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// A browser tab over the app: a Custom Tab where an Android phone has one,
/// else its browser.
Future<bool> openInBrowserTab(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.inAppBrowserView);
