import 'dart:io';

import 'package:flutter/services.dart';

import 'linux_autostart.dart';
import 'linux_desktop.dart';
import 'platform.dart';

/// "Open at login", which the runners implement and this asks about.
///
/// Native rather than a package for two reasons. The ones on pub pin a `win32`
/// major that `package_info_plus` has already moved past, so adding one means
/// giving up the version check. And their macOS half writes a LaunchAgent
/// plist into `~/Library`, which this bundle is sandboxed out of — the
/// registration would fail on exactly the builds that ship.
///
/// Linux has no runner half: an XDG autostart entry is a file, written from
/// here by [LinuxAutostart].
///
/// Every call answers rather than throws. A platform with no handler behind
/// this channel — the phones, a widget test — reads as "not supported here",
/// which is the truth and leaves the setting hidden.
class LoginItem {
  const LoginItem._();

  static const MethodChannel _channel = MethodChannel('kapynotes/login_item');

  /// What a launch at login carries on Linux and Windows: the autostart
  /// entry and the Run value both start the app with it.
  static const String backgroundFlag = '--background';

  /// Whether the computer opened Kapy Notes as it logged in, from [args] on
  /// Linux and Windows, and from the launch's own event on a Mac.
  static Future<bool> launchedAtLogin(List<String> args) async =>
      AppPlatform.isMacOS
      ? await _ask('launchedAtLogin') ?? false
      : args.contains(backgroundFlag);

  /// Whether this launch keeps the window in the tray or the menu bar: the
  /// computer opened the app at login, and its icon is there to bring the
  /// window back, which on Linux needs a desktop that shows tray icons
  /// (KAP-1049). With [keepRunning] off there is no icon at all.
  static Future<bool> startsInTray(
    List<String> args, {
    required bool keepRunning,
  }) async =>
      keepRunning &&
      await launchedAtLogin(args) &&
      (!AppPlatform.isLinux || await LinuxDesktop.hasTrayHost());

  /// Whether this host can register the app at all.
  ///
  /// False on macOS 12, where the only mechanism is the one the sandbox
  /// forbids: the API that replaced it arrived in 13. False in the Flatpak
  /// too, whose autostart entry would land in its own sandboxed config, where
  /// no desktop looks.
  static Future<bool> isSupported() async => AppPlatform.isLinux
      ? !AppPlatform.isFlatpak
      : await _ask('isSupported') ?? false;

  /// Read from the OS every time. A login item can also be removed from
  /// System Settings or the Task Manager's Startup tab, and a remembered
  /// answer would go on claiming otherwise.
  static Future<bool> isEnabled() async => AppPlatform.isLinux
      ? LinuxAutostart().isEnabled()
      : await _ask('isEnabled') ?? false;

  /// Adds or removes the login item, returning what went wrong in words the
  /// settings pane can show, or null if it worked.
  static Future<String?> setEnabled(bool enabled) async {
    if (AppPlatform.isLinux) {
      try {
        await LinuxAutostart().setEnabled(enabled);
        return null;
      } on FileSystemException {
        return 'Kapy Notes could not change your startup apps.';
      }
    }
    try {
      await _channel.invokeMethod<void>('setEnabled', {'enabled': enabled});
      return null;
    } on PlatformException catch (error) {
      return error.message ?? 'Kapy Notes could not change your login items.';
    } on MissingPluginException {
      return 'Opening at login is not available on this system.';
    }
  }

  static Future<bool?> _ask(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
