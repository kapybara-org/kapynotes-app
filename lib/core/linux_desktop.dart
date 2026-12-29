import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'platform.dart';

/// The `kapynotes/linux` channel: what the Linux session can do for the
/// app, which depends on the desktop the person runs rather than on the OS.
///
/// Every question answers rather than throws. A host with no runner behind
/// the channel is taken to be an X11 session with nothing to draw a tray
/// icon.
class LinuxDesktop {
  const LinuxDesktop._();

  @visibleForTesting
  static const MethodChannel channel = MethodChannel('kapynotes/linux');

  /// Whether GTK is drawing through Wayland, where an app can neither place
  /// its own window nor listen for keys pressed in other apps.
  static Future<bool> isWayland() => _ask('isWayland');

  /// Whether a StatusNotifierWatcher with a host is on the session bus, which
  /// is what makes a tray icon appear. Stock GNOME has none, and accepts an
  /// icon it never shows. Asked afresh each time: a host arrives or leaves
  /// when an extension is switched on or a panel restarts.
  static Future<bool> hasTrayHost() => _ask('hasTrayHost');

  /// Sets the least size of the Flutter view, which the window keeps to
  /// afterwards. `window_manager` sets it as a hint on the GdkWindow, which
  /// under a header bar includes the shadow GTK draws round the window: a
  /// window asked to stay 400 wide went down to 348 on GNOME. Asked of the
  /// runner, which sets it on the view and leaves GTK to add the header bar
  /// and the shadow.
  static Future<void> setMinimumSize(Size size) => channel.invokeMethod<void>(
    'setMinimumSize',
    {'width': size.width, 'height': size.height},
  );

  /// Whether the session bus has a keyring, or can start one. Not Linux
  /// answers yes: other platforms keep their own store.
  ///
  /// A question that cannot be answered answers yes too, so a probe that
  /// times out never tells someone their keyring is not running; the first
  /// read then fails and says so instead.
  static Future<bool> hasKeyring() async {
    if (!AppPlatform.isLinux) return true;
    try {
      return await channel.invokeMethod<bool>('hasKeyring') ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<bool> _ask(String method) async {
    if (!AppPlatform.isLinux) return false;
    try {
      return await channel.invokeMethod<bool>(method) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Runs [onNewNote] when a launch asks for a new note: `kapynotes
  /// --new-note`, which is what a system shortcut runs on Wayland.
  static void listen({required VoidCallback onNewNote}) {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'newNote') onNewNote();
      return null;
    });
  }

  static void stopListening() => channel.setMethodCallHandler(null);

  /// The command that starts this copy of the app, for an autostart entry or
  /// a system shortcut to run.
  ///
  /// The AppImage's own path rather than the mount it runs from, which moves
  /// every launch; the snap's command in /snap/bin rather than its binary,
  /// which moves with every revision; the .deb's /usr/bin/kapynotes; and
  /// otherwise the binary itself, wherever the tarball was unpacked.
  static String launchCommand({
    Map<String, String>? environment,
    String? executable,
    String installed = '/usr/bin/kapynotes',
  }) {
    if (AppPlatform.isSnap) return '/snap/bin/${AppPlatform.snapName}';
    final appImage = (environment ?? Platform.environment)['APPIMAGE'];
    if (appImage != null && appImage.isNotEmpty) return appImage;
    final running = executable ?? Platform.resolvedExecutable;
    try {
      if (File(installed).resolveSymbolicLinksSync() == running) {
        return installed;
      }
    } on FileSystemException {
      // Not installed from the .deb.
    }
    return running;
  }

  /// [launchCommand] as a person would type it into a shortcut's command
  /// field: the bare name where it is on PATH, and otherwise the path, in
  /// single quotes when a shell would read anything in it as syntax. The
  /// Flatpak's own path is inside its sandbox, so the host starts it by ID.
  static String shortcutCommand([String? command]) {
    if (AppPlatform.isFlatpak) return 'flatpak run com.kapybara.kapynotes';
    final launch = command ?? launchCommand();
    if (launch == '/usr/bin/kapynotes') return 'kapynotes';
    if (launch == '/snap/bin/${AppPlatform.snapName}') {
      return AppPlatform.snapName;
    }
    return RegExp(r'^[\w./+@%:,=-]+$').hasMatch(launch)
        ? launch
        : "'${launch.replaceAll("'", r"'\''")}'";
  }
}
