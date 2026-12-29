import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import '../data/data_version.dart';
import '../data/note.dart';
import '../ui/copy_guard_pages.dart';
import 'one_copy.dart';
import 'platform.dart';
import 'theme.dart';

/// What a computer checks before it opens anybody's notes: that no other
/// copy of Kapy Notes has them open, and that no newer one wrote them in a
/// way this copy would lose something by saving.
///
/// Either way, when this copy may not open them it shows one page of its
/// own instead of the app, and nothing that writes is ever made.
class CopyGuard {
  CopyGuard._();

  /// True when this copy may go on to open the notes. False when it showed
  /// a page of its own instead, and quits from there.
  static Future<bool> letsThisCopyOpen() async {
    final Directory directory;
    try {
      directory = await getApplicationSupportDirectory();
    } on Object catch (error) {
      debugPrint('KapyNotes: no support folder to guard: ${error.runtimeType}');
      return true;
    }
    if (await OneCopy.take(directory) == OneCopyLock.elsewhere) {
      if (await OneCopy.showOther()) exit(0);
      // The other copy may have gone meanwhile: then this one opens the
      // notes, and "already open" never shows with nothing open.
      final again = await OneCopy.take(
        directory,
        wait: Duration.zero,
        staying: () async => false,
      );
      if (again == OneCopyLock.elsewhere) {
        await _show(const AlreadyOpenPage());
        return false;
      }
    }
    final app = await _appVersion();
    final check = await DataVersionMark.check(directory, app: app);
    if (check case final DataVersionNewer newer) {
      await _show(
        NewerDataPage(
          newer: newer,
          current: app,
          notes: () => readNotesForCopy(directory),
          images: Directory('${directory.path}/images'),
        ),
      );
      return false;
    }
    return true;
  }

  static Future<String> _appVersion() async {
    try {
      return (await PackageInfo.fromPlatform()).version;
    } on Object {
      return '';
    }
  }

  static Future<void> _show(Widget page) async {
    await windowManager.ensureInitialized();
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Kapy Notes',
        theme: KapyTheme.light(),
        darkTheme: KapyTheme.dark(),
        home: page,
      ),
    );
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        size: const Size(560, 440),
        minimumSize: const Size(420, 360),
        center: true,
        title: 'Kapy Notes',
        titleBarStyle: AppPlatform.isLinux
            ? TitleBarStyle.normal
            : TitleBarStyle.hidden,
        windowButtonVisibility: true,
      ),
    );
    await windowManager.setPreventClose(true);
    windowManager.addListener(_QuitOnClose());
    await windowManager.show();
    await windowManager.focus();
  }

  /// Where this copy is updated from: the Microsoft Store's own updates for
  /// its copy, and our site for every other desktop build.
  static Uri get updateLink => AppPlatform.isMicrosoftStore
      ? Uri.parse('ms-windows-store://downloadsandupdates')
      : Uri.parse('https://kapynotes.com/');
}

/// Closing the page's window quits: there is nothing behind it to keep.
class _QuitOnClose with WindowListener {
  @override
  void onWindowClose() => exit(0);
}

/// The notes in the store file in [directory], read and never written: what
/// "Save a copy of my notes" saves. Trashed notes are left out, as they are
/// from an export, and a note this copy can't read is skipped rather than
/// guessed at.
Future<List<Note>> readNotesForCopy(Directory directory) async {
  final file = File('${directory.path}/kapy-notes.json');
  if (!await file.exists()) return const [];
  final text = await file.readAsString();
  if (text.trim().isEmpty) return const [];
  final decoded = text.length < 64 * 1024
      ? jsonDecode(text)
      : await Isolate.run<Object?>(() => jsonDecode(text));
  if (decoded is! Map) return const [];
  final raw = switch (decoded['notes.v2']) {
    {'notes': final List<Object?> notes} => notes,
    _ => switch (decoded['notes.v1']) {
      final List<Object?> notes => notes,
      _ => const <Object?>[],
    },
  };
  return [
    for (final entry in raw)
      if (Note.fromJson(entry) case final note? when !note.isTrashed) note,
  ];
}
