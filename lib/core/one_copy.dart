import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What [OneCopy.take] found.
enum OneCopyLock {
  /// This copy holds the lock, until the process ends.
  ours,

  /// Another copy of Kapy Notes holds it, and still did after the wait.
  elsewhere,

  /// No lock could be made here, such as on a network home folder or a
  /// read-only disk. The app starts as it did before there was a lock.
  unavailable,
}

/// One copy of Kapy Notes at a time on a computer's notes.
///
/// Two copies that open the same notes file each write the whole file, so
/// the one that writes last takes away whatever the other wrote: the Mac App
/// Store's copy and the one from our site share their notes on a Mac, and
/// so do the Microsoft Store's copy and setup.exe on Windows, or the .deb and
/// an AppImage on Linux.
///
/// The lock is the operating system's own, on [fileName] beside the notes:
/// fcntl on macOS and Linux and LockFileEx on Windows. The system lets go
/// of it the moment the process ends, however it ends, so a crash or a
/// forced restart never leaves anyone locked out. Nothing is written into
/// the file; it only has to exist.
///
/// Windows (a named mutex) and Linux (the session bus) already keep a second
/// launch of the same install from starting at all; this catches the copies
/// they cannot see, and is the only guard on a Mac.
class OneCopy {
  OneCopy._();

  static const String fileName = 'kapy-notes.lock';

  /// How long a copy waits for the lock before deciding another copy is
  /// open. Long enough for the copy an update or a restart replaces to
  /// finish quitting.
  static const Duration wait = Duration(seconds: 10);

  /// Kept open for the life of the process: closing it would let the lock
  /// go.
  static RandomAccessFile? _held;

  /// How often a copy that finds the lock taken asks the copy holding it
  /// whether it is staying.
  static const Duration askEvery = Duration(seconds: 1);

  /// Takes the lock in [directory], waiting up to [wait] for a copy that is
  /// quitting to let go of it.
  ///
  /// A copy that is staying says so when asked ([staying], by default
  /// [askStaying]): asked at once and again each [askEvery], a yes, late or
  /// not, ends the wait, so a second start doesn't sit out the whole [wait]
  /// for a copy that will never let go. One that is quitting, or frozen,
  /// says nothing, and is waited for as before.
  static Future<OneCopyLock> take(
    Directory directory, {
    Duration wait = OneCopy.wait,
    Duration every = const Duration(milliseconds: 200),
    Duration askEvery = OneCopy.askEvery,
    Future<bool> Function()? staying,
  }) async {
    if (_held != null) return OneCopyLock.ours;
    final RandomAccessFile file;
    try {
      await directory.create(recursive: true);
      file = await File(
        '${directory.path}/$fileName',
      ).open(mode: FileMode.append);
    } on FileSystemException catch (error) {
      debugPrint('KapyNotes: no lock for one copy at a time: ${error.osError}');
      return OneCopyLock.unavailable;
    }
    final ask = staying ?? askStaying;
    final waited = Stopwatch()..start();
    Duration? asked;
    while (true) {
      try {
        await file.lock(FileLock.exclusive);
        _held = file;
        await _holding(true);
        return OneCopyLock.ours;
      } on FileSystemException catch (error) {
        if (!_heldByAnother(error)) {
          debugPrint(
            'KapyNotes: no lock for one copy at a time: ${error.osError}',
          );
          await file.close();
          return OneCopyLock.unavailable;
        }
        if (asked == null || waited.elapsed - asked >= askEvery) {
          asked = waited.elapsed;
          if (await ask()) {
            await file.close();
            return OneCopyLock.elsewhere;
          }
        }
        if (waited.elapsed >= wait) {
          await file.close();
          return OneCopyLock.elsewhere;
        }
        await Future<void>.delayed(every);
      }
    }
  }

  /// What the system says when the lock is another process's: EAGAIN (11
  /// on Linux, 35 on macOS) or EACCES (13) from fcntl, and
  /// ERROR_LOCK_VIOLATION (33) from LockFileEx. Anything else means locks
  /// don't work here.
  static bool _heldByAnother(FileSystemException error) =>
      switch (error.osError?.errorCode) {
        13 => true,
        11 => Platform.isLinux,
        35 => Platform.isMacOS,
        33 => Platform.isWindows,
        _ => false,
      };

  /// Lets go of the lock, for tests.
  @visibleForTesting
  static Future<void> release() async {
    final held = _held;
    _held = null;
    await held?.close();
    if (held != null) await _holding(false);
  }

  static const MethodChannel _channel = MethodChannel('kapynotes/one_copy');

  /// Asks the other copy of Kapy Notes whether it is staying: true when it
  /// said so, now or since the last time it was asked. Only a Mac asks; on
  /// Windows and Linux the system brings an open copy forward before a
  /// second one starts, and the lock only waits out one that is quitting.
  static Future<bool> askStaying() async {
    if (!Platform.isMacOS) return false;
    try {
      return await _channel.invokeMethod<bool>('askStaying') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Only the copy that holds the lock says it is staying: not one showing
  /// "already open", nor one still waiting for the lock itself.
  static Future<void> _holding(bool value) async {
    if (!Platform.isMacOS) return;
    try {
      await _channel.invokeMethod<void>('holding', value);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  /// From the moment a quit begins, this copy stops saying it is staying,
  /// so a second copy waits for it to let go instead of bringing it forward.
  static Future<void> quitting([bool value = true]) async {
    if (!Platform.isMacOS) return;
    try {
      await _channel.invokeMethod<void>('quitting', value);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  /// Brings the copy that holds the lock to the front, as opening it again
  /// would: true when there was one to bring. Only a Mac can; Windows and
  /// Linux bring their own forward before this copy ever starts.
  static Future<bool> showOther() async {
    if (!Platform.isMacOS) return false;
    try {
      return await _channel.invokeMethod<bool>('showOther') ?? false;
    } on PlatformException catch (error) {
      debugPrint(
        'KapyNotes: could not bring the other copy forward: ${error.code}',
      );
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
