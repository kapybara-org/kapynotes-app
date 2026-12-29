import 'package:flutter/services.dart';

import 'platform.dart';

/// What became of something offered to the system's own share sheet.
enum SystemShareOutcome {
  /// Another app took it, as far as the system says. Android and Windows
  /// can't say, so there this means the sheet opened.
  shared,

  /// The sheet closed with nothing picked. Nothing needs saying.
  cancelled,

  /// No handler answered: Linux, or a build without the channel.
  unsupported,

  /// The platform tried and could not.
  failed,
}

/// "Other apps…": the operating system's own share sheet, which lists
/// whatever the person has installed to send things with.
///
/// - iOS presents `UIActivityViewController`, as a popover on an iPad.
/// - Android starts an `ACTION_SEND` chooser.
/// - macOS shows `NSSharingServicePicker` beside the button.
/// - Windows opens its Share window for the app's window.
///
/// Linux has no such sheet, so nothing offers it there.
///
/// A file goes over as itself, under its own name, so the caller names it as
/// it should arrive. On Android the other app reads it through the export
/// provider, which serves only files directly inside the temporary folder's
/// `export` directory: write it there, as the note export does.
class SystemShare {
  const SystemShare._();

  static const MethodChannel channel = MethodChannel('kapynotes/system_share');

  /// Whether this platform has a share sheet to offer.
  static bool get isOffered =>
      AppPlatform.isIOS ||
      AppPlatform.isAndroid ||
      AppPlatform.isMacOS ||
      AppPlatform.isWindows;

  /// Offers [text], with [subject] for the apps that take one, such as mail.
  /// [from] is the pressed button in global logical pixels, which an iPad's
  /// popover and the Mac's picker point at. Never throws.
  static Future<SystemShareOutcome> shareText(
    String text, {
    String? subject,
    Rect? from,
  }) => _offer('text', {'text': text, 'subject': subject}, from);

  /// Offers the file at [path] as [mimeType]. [suggestedName] labels it
  /// where the platform keeps a label apart from the file's own name.
  /// Never throws.
  static Future<SystemShareOutcome> shareFile(
    String path, {
    required String mimeType,
    String? suggestedName,
    Rect? from,
  }) => _offer('file', {
    'path': path,
    'mimeType': mimeType,
    'suggestedName': suggestedName,
  }, from);

  static Future<SystemShareOutcome> _offer(
    String method,
    Map<String, Object?> arguments,
    Rect? from,
  ) async {
    try {
      final shared = await channel.invokeMethod<bool>(method, {
        ...arguments,
        'from': from == null
            ? null
            : {
                'x': from.left,
                'y': from.top,
                'width': from.width,
                'height': from.height,
              },
      });
      return shared == true
          ? SystemShareOutcome.shared
          : SystemShareOutcome.cancelled;
    } on MissingPluginException {
      return SystemShareOutcome.unsupported;
    } on PlatformException {
      return SystemShareOutcome.failed;
    } catch (_) {
      // A unit test with no binding behind the channel throws neither of the
      // above, and a share must not fail on the way to asking.
      return SystemShareOutcome.unsupported;
    }
  }
}
