import 'dart:io' as io;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

import '../core/platform.dart';

/// What this device calls itself, for "changed on 18 Nov from Sanjay's
/// MacBook". Computers carry a name their owner chose; phones only report a
/// model, so they borrow the account's first name. Null when nothing useful is
/// known, which reads as "another device".
Future<String?> thisDeviceName({String? ownerName}) async {
  final info = DeviceInfoPlugin();
  try {
    final named = AppPlatform.isMacOS
        ? (await info.macOsInfo).computerName
        : AppPlatform.isWindows
        ? (await info.windowsInfo).computerName
        : AppPlatform.isLinux
        ? await _linuxName(info)
        : null;
    if (named != null && named.trim().isNotEmpty) return named.trim();

    final model =
        (AppPlatform.isIOS
                ? (await info.iosInfo).model
                : AppPlatform.isAndroid
                ? (await info.androidInfo).model
                : '')
            .trim();
    if (model.isEmpty) return null;
    final first = ownerName?.trim().split(RegExp(r'\s+')).first ?? '';
    return first.isEmpty ? model : '$first’s $model';
  } catch (_) {
    return null;
  }
}

/// The platform as the server's device registry names it.
String get thisDevicePlatform => AppPlatform.isMacOS
    ? 'macos'
    : AppPlatform.isWindows
    ? 'windows'
    : AppPlatform.isIOS
    ? 'ios'
    : AppPlatform.isAndroid
    ? 'android'
    : 'linux';

/// "Mac", "iPhone", "phone": the platform's own word, which a link sends as
/// this device's name when it has none. Sentences on screen say
/// [thisDeviceWord], which knows tablets.
String get thisDeviceKind => AppPlatform.isMacOS
    ? 'Mac'
    : AppPlatform.isIOS
    ? 'iPhone'
    : AppPlatform.isAndroid
    ? 'phone'
    : 'computer';

/// "this Mac", "this iPhone", "this iPad", "this phone", "this tablet": how a
/// sentence names the device it is shown on.
String get thisDeviceWord => switch (thisDeviceKind) {
  'iPhone' when hasTabletScreen => 'iPad',
  'phone' when hasTabletScreen => 'tablet',
  final kind => kind,
};

/// "phone", or [thisDeviceWord] on a tablet, "iPad" or "tablet": for a
/// sentence only a phone or tablet shows, which has always said "phone" on
/// an iPhone too.
String get thisPhoneWord => hasTabletScreen ? thisDeviceWord : 'phone';

/// Whether this phone or tablet is a tablet: its screen's shortest side is
/// 600 points or more, Android's smallest width for a tablet. It goes by the
/// screen, never the window, so a tablet in split screen is still a tablet.
/// On Android the screen is the largest window the device can show, so a
/// closed foldable, on its outer screen, is a phone. Where no screen is
/// known, before the app's binding is up or in a background isolate, it
/// reads as a phone.
bool get hasTabletScreen {
  if (!AppPlatform.isMobile) return false;
  final WidgetsBinding binding;
  try {
    binding = WidgetsBinding.instance;
  } catch (_) {
    return false;
  }
  final dispatcher = binding.platformDispatcher;
  final display =
      dispatcher.implicitView?.display ?? dispatcher.displays.firstOrNull;
  if (display == null || display.devicePixelRatio <= 0) return false;
  return display.size.shortestSide / display.devicePixelRatio >= 600;
}

/// "On this Mac", "On this iPad", "On this phone": the group the device's
/// own calendars are under, in Settings and beside the Calendar page.
String get onThisDevice => 'On this $thisDeviceWord';

/// The host name, or the system's own name ("Ubuntu 26.04 LTS") when the
/// host name is a placeholder. Asked through the plugin first, as the other
/// computers are, so a run without it reads as unnamed.
Future<String?> _linuxName(DeviceInfoPlugin info) async {
  final system = (await info.linuxInfo).prettyName.trim();
  return linuxDeviceName(io.Platform.localHostname) ??
      (system.isEmpty ? null : system);
}

/// A Linux computer's name: its host name without a domain ("sam-thinkpad"
/// from "sam-thinkpad.lan"). Null for the placeholders a fresh install or a
/// container carries, which name nothing.
/// This iPhone's hardware id, such as `iPhone16,1`, or null off iOS and when
/// the read fails. The Shortcuts page uses it to tell whether this phone has
/// an Action button. A test sets [AppPlatform.debugIphoneMachineOverride]
/// and does not call this.
Future<String?> readIphoneMachine() async {
  if (!AppPlatform.isHostIOS) return null;
  try {
    final machine = (await DeviceInfoPlugin().iosInfo).utsname.machine.trim();
    return machine.isEmpty ? null : machine;
  } catch (_) {
    return null;
  }
}

String? linuxDeviceName(String hostName) {
  final name = hostName.trim().split('.').first.trim();
  if (name.isEmpty || name == 'localhost' || name == '(none)') return null;
  return name;
}
