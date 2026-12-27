import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/app_image.dart';
import 'signed_update_installer.dart';
import 'update_installer.dart';
import 'update_manifest.dart';
import 'update_signature.dart';

/// Updates an AppImage the way Windows updates: the new AppImage downloads in
/// the background, its signature is checked, and the click puts it in the old
/// one's place and starts it.
///
/// The download goes into the AppImage's own folder, under a hidden name, so
/// that it is on the same disk and the click is a single rename: the old file
/// is there until the moment the new one is, and nothing between. The new
/// file takes the old one's name, so a desktop entry, a shortcut or an
/// autostart entry that starts it starts the new version. The running copy is
/// unaffected, because its runtime already has the old file open.
///
/// Signed with the same key as the Windows installer, which every Linux build
/// already carries, and checked to be an AppImage for this processor before
/// its signature, so that a validly signed file of the wrong kind is refused
/// too.
class AppImageUpdateInstaller extends SignedUpdateInstaller {
  AppImageUpdateInstaller({
    required this.appImage,
    super.client,
    @visibleForTesting LinuxFiles files = const LinuxFiles(),
    @visibleForTesting
    Future<void> Function(
      String executable,
      List<String> arguments,
      Map<String, String> environment,
      String workingDirectory,
    )?
    launch,
    @visibleForTesting Map<String, String>? environment,
    @visibleForTesting int? processId,
    @visibleForTesting super.publicKeyPem = windowsUpdatePublicKey,
    @visibleForTesting super.openPart,
  }) : _files = files,
       _launch = launch ?? _launchDetached,
       _environment = environment ?? Platform.environment,
       _processId = processId ?? pid;

  /// Downloads are named after this, and [cleanUp] deletes nothing else from
  /// the person's folder.
  static const filePrefix = '.kapynotes-update-';

  /// How long the new copy waits for this one to have quit. The app only
  /// runs once, so it has to: started any sooner, it would hand itself to
  /// this copy and close.
  static const quitWait = Duration(seconds: 60);

  /// Waits for the process numbered $1 to end, then starts $2. Everything
  /// comes in as arguments, never as part of the script, so no path can be
  /// read as a command. If this copy never quits, nothing starts.
  static const restartScript = r'''
pid="$1"
app="$2"
tries="$3"
while kill -0 "$pid" 2>/dev/null; do
  tries=$((tries - 1))
  [ "$tries" -gt 0 ] || exit 0
  sleep 0.1
done
exec "$app"
''';

  final RunningAppImage appImage;
  final LinuxFiles _files;
  final Future<void> Function(String, List<String>, Map<String, String>, String)
  _launch;
  final Map<String, String> _environment;
  final int _processId;

  @override
  bool get quitsTheApp => false;

  static Future<void> _launchDetached(
    String executable,
    List<String> arguments,
    Map<String, String> environment,
    String workingDirectory,
  ) => Process.start(
    executable,
    arguments,
    mode: ProcessStartMode.detached,
    environment: environment,
    includeParentEnvironment: false,
    workingDirectory: workingDirectory,
  );

  @override
  UpdatePackage? packageOf(AvailableUpdate update) =>
      update.appImages[appImage.architecture];

  @override
  String get noPackageMessage =>
      'This release has no download for this computer';

  @override
  Future<Directory> directory() async => Directory(appImage.folder);

  @override
  String fileName(String version) =>
      '$filePrefix$version-${appImage.architecture}.AppImage';

  @override
  bool isOwnFile(String name) => name.startsWith(filePrefix);

  @override
  Future<bool> isExpectedKind(File file) async {
    try {
      final handle = await file.open();
      try {
        final head = await handle.read(RunningAppImage.headerLength);
        return RunningAppImage.isAppImageFor(appImage.architecture, head);
      } finally {
        await handle.close();
      }
    } catch (error) {
      debugPrint('KapyNotes: could not read the downloaded AppImage: $error');
      return false;
    }
  }

  /// ENOSPC, and EDQUOT for a disk that has room but not for this person.
  @override
  bool isOutOfSpace(OSError? error) =>
      error?.errorCode == 28 || error?.errorCode == 122;

  static const _moved = UpdateInstallerException(
    'Kapy Notes was moved. Open it again to update',
  );

  /// Still the file the app was started from, in the same place: not moved,
  /// renamed, replaced by another copy or written to since.
  bool get _inPlace {
    final now = _files.identify(appImage.path);
    return now != null && now.isSameFileAs(appImage.identity);
  }

  /// Nothing is fetched for a file that is no longer there to replace: the
  /// download would land in a folder the app has left.
  @override
  Future<StagedUpdate> download(
    AvailableUpdate update, {
    void Function(double? fraction)? onProgress,
  }) async {
    if (!_inPlace) throw _moved;
    return super.download(update, onProgress: onProgress);
  }

  @override
  Future<void> installFile(File file) async {
    // Anything but the file the app was started from is left exactly as it
    // is.
    if (!_inPlace) {
      forgetStaged();
      await deleteFile(file);
      throw _moved;
    }
    final staged = _files.identify(file.path, followLinks: false);
    if (staged == null ||
        !staged.isRegularFile ||
        staged.device != appImage.identity.device ||
        !_files.canWriteFolder(appImage.folder)) {
      throw const UpdateInstallerException('Could not replace Kapy Notes');
    }

    // Up to the rename nothing has changed for the running copy, and the
    // rename either happens whole or not at all.
    if (!_files.setPermissions(file.path, appImage.identity.permissions) ||
        !_files.sync(file.path)) {
      throw const UpdateInstallerException('Could not replace Kapy Notes');
    }
    try {
      await file.rename(appImage.path);
    } catch (error) {
      debugPrint('KapyNotes: could not put the update in place: $error');
      throw const UpdateInstallerException('Could not replace Kapy Notes');
    }
    forgetStaged();
    _files.sync(appImage.folder);

    try {
      await _launch(
        '/bin/sh',
        [
          '-c',
          restartScript,
          'kapynotes-restart',
          '$_processId',
          appImage.path,
          '${quitWait.inMilliseconds ~/ 100}',
        ],
        _restartEnvironment(),
        appImage.folder,
      );
    } catch (error) {
      // The new version is in place and starts next time. Saying so is all
      // that is left to do.
      debugPrint('KapyNotes: could not start the new version: $error');
      throw const UpdateInstallerException(
        'Updated. Quit and open Kapy Notes to finish',
      );
    }
  }

  /// This copy's environment, without what its runtime added: the new
  /// runtime sets its own, and the old mount is gone by the time it starts.
  Map<String, String> _restartEnvironment() {
    final mount = _environment['APPDIR'] ?? '';
    final environment = Map.of(_environment)
      ..remove('APPIMAGE')
      ..remove('APPDIR')
      ..remove('ARGV0')
      ..remove('OWD');
    final path = environment['PATH'];
    if (path != null && mount.isNotEmpty) {
      environment['PATH'] = path
          .split(':')
          .where((entry) => entry != mount && !entry.startsWith('$mount/'))
          .join(':');
    }
    return environment;
  }
}
