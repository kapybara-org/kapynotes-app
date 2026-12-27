import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'signed_update_installer.dart';
import 'update_installer.dart';
import 'update_manifest.dart';
import 'update_signature.dart';

/// Downloads the Windows installer in the background, checks its signature,
/// and runs it silently when asked.
///
/// This used to be WinSparkle's job, but WinSparkle cannot download without
/// its own window on screen, which is the one thing a background download
/// must not do. The parts that made it safe are kept exactly: the same DSA
/// signature over the same bytes, checked against the same public key before
/// anything is run, and the same Inno arguments it passed.
class WindowsUpdateInstaller extends SignedUpdateInstaller {
  WindowsUpdateInstaller({
    super.client,
    @visibleForTesting Future<Directory> Function()? directory,
    @visibleForTesting
    Future<void> Function(String executable, List<String> arguments)? launch,
    @visibleForTesting super.publicKeyPem = windowsUpdatePublicKey,
  }) : _directory = directory ?? _defaultDirectory,
       _launch = launch ?? _launchDetached;

  /// What WinSparkle ran the installer with. Very silent, because the app has
  /// already said what is about to happen; Inno's `[Run]` entry guarded by
  /// `WizardSilent` brings the new version back up once it is done.
  static const installerArguments = [
    '/VERYSILENT',
    '/SUPPRESSMSGBOXES',
    '/NORESTART',
  ];

  final Future<Directory> Function() _directory;
  final Future<void> Function(String, List<String>) _launch;

  @override
  bool get quitsTheApp => false;

  /// `%LOCALAPPDATA%\com.kapybara\Kapy Notes\Updates`: local rather than
  /// roaming, because a roaming profile would carry fifty megabytes of
  /// installer to every machine the user signs in to.
  static Future<Directory> _defaultDirectory() async {
    final cache = await getApplicationCacheDirectory();
    return Directory('${cache.path}${Platform.pathSeparator}Updates');
  }

  static Future<void> _launchDetached(String executable, List<String> args) =>
      Process.start(executable, args, mode: ProcessStartMode.detached);

  @override
  UpdatePackage? packageOf(AvailableUpdate update) => update.windows;

  @override
  String get noPackageMessage => 'This release has no Windows installer';

  @override
  Future<Directory> directory() => _directory();

  @override
  String fileName(String version) => 'KapyNotes-$version-setup.exe';

  /// The folder is the updater's alone.
  @override
  bool isOwnFile(String name) => true;

  @override
  Future<void> installFile(File file) async {
    try {
      await _launch(file.path, installerArguments);
    } catch (error) {
      debugPrint('KapyNotes: could not start the installer: $error');
      throw const UpdateInstallerException('Could not start the installer');
    }
  }
}
