import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../images/camera_capture.dart';
import 'platform.dart';

/// What the app can be given leave to use, which Settings lists.
enum AppPermission {
  microphone,
  speechRecognition,
  camera,
  reminders,
  calendars,
  appleNotes,
}

/// Where a permission stands with the system right now.
///
/// [notAsked] is the question not having been put yet, or, where the system
/// can't tell the two apart, no refusal on record. [restricted] is a choice
/// the person can't make for themselves, such as a managed device.
enum PermissionState { allowed, denied, notAsked, restricted }

/// Opens a system page for a link, answering whether anything opened.
typedef SettingsLauncher = Future<bool> Function(Uri uri);

Future<bool> _launchExternally(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

Future<void> _openAppSettings() => const CameraPhone().openSettings();

/// Where each permission stands, read from the runners, and the way to the
/// page that changes it.
///
/// A read only asks for the current answer. It never shows the system's
/// question, so Settings can list every permission without prompting for any.
///
/// Each platform lists the permissions it has: the Mac all six, an iPhone
/// all but Calendars and Notes, Android the microphone and camera. Windows and Linux have
/// no such list, so they are never asked. Where the runner can't answer, or
/// fails to, the map comes back empty and the list stays hidden rather than
/// showing an error.
class Permissions {
  const Permissions({
    MethodChannel channel = const MethodChannel('kapynotes/permissions'),
    this.launcher = _launchExternally,
    this.appSettings = _openAppSettings,
  }) : _channel = channel;

  final MethodChannel _channel;
  final SettingsLauncher launcher;

  /// Opens Kapy Notes' own page in the phone's Settings.
  final Future<void> Function() appSettings;

  /// The permissions this platform has, in the order Settings lists them.
  static List<AppPermission> get onThisPlatform {
    if (AppPlatform.isMacOS) return AppPermission.values;
    if (AppPlatform.isIOS) {
      return [
        for (final permission in AppPermission.values)
          if (permission != AppPermission.appleNotes &&
              permission != AppPermission.calendars)
            permission,
      ];
    }
    if (AppPlatform.isAndroid) {
      return const [AppPermission.microphone, AppPermission.camera];
    }
    return const [];
  }

  /// The current state of every permission this platform has, or an empty
  /// map where there is none to show.
  Future<Map<AppPermission, PermissionState>> read() async {
    final wanted = onThisPlatform;
    if (wanted.isEmpty) return const {};
    try {
      final reply = await _channel.invokeMethod<Map<Object?, Object?>>('read');
      if (reply == null) return const {};
      final states = <AppPermission, PermissionState>{};
      for (final permission in wanted) {
        final state = _states[reply[permission.name]];
        if (state != null) states[permission] = state;
      }
      return states;
    } on PlatformException catch (error) {
      debugPrint('KapyNotes: could not read permissions: ${error.code}');
    } on MissingPluginException {
      debugPrint('KapyNotes: no permission reads on this build');
    }
    return const {};
  }

  /// Opens the system page where [permission] is changed: the matching
  /// Privacy pane on the Mac, Kapy Notes' own page in Settings on a phone.
  /// Answers whether a page opened.
  Future<bool> openSettings(AppPermission permission) async {
    if (!onThisPlatform.contains(permission)) return false;
    try {
      if (AppPlatform.isMacOS) return await launcher(_macPane(permission));
      await appSettings();
      return true;
    } catch (error) {
      debugPrint('KapyNotes: could not open settings: $error');
      return false;
    }
  }

  static Uri _macPane(AppPermission permission) => Uri.parse(
    'x-apple.systempreferences:com.apple.preference.security?${switch (permission) {
      AppPermission.microphone => 'Privacy_Microphone',
      AppPermission.speechRecognition => 'Privacy_SpeechRecognition',
      AppPermission.camera => 'Privacy_Camera',
      AppPermission.reminders => 'Privacy_Reminders',
      AppPermission.calendars => 'Privacy_Calendars',
      AppPermission.appleNotes => 'Privacy_Automation',
    }}',
  );

  static final Map<Object?, PermissionState> _states = {
    for (final state in PermissionState.values) state.name: state,
  };
}
