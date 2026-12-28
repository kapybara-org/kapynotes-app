import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// How notes and the rest of the store are written down, as a number that
/// rises only when a copy of Kapy Notes from before the change would lose
/// something by opening them: a field it doesn't know, re-saved without it.
///
/// test/data/stored_fields_test.dart holds it to that. It lists every field
/// the store's own files write, and fails when one is added and this has
/// not risen.
const int kDataVersion = 1;

/// What [DataVersionMark.check] found.
sealed class DataVersionCheck {
  const DataVersionCheck();
}

/// This copy can open the notes. The mark now says it did.
class DataVersionOk extends DataVersionCheck {
  const DataVersionOk();
}

/// A newer Kapy Notes wrote these notes in a way this copy doesn't know.
/// It opens nothing that writes, and asks to be updated instead.
class DataVersionNewer extends DataVersionCheck {
  const DataVersionNewer({required this.dataVersion, required this.app});

  final int dataVersion;

  /// The version of the copy that last opened the notes, such as 1.41.0,
  /// or empty when it didn't say.
  final String app;
}

/// The small file beside the notes that says how they are written and which
/// version of Kapy Notes last opened them.
///
/// Its own shape never changes, so every copy from this one on can read it:
/// `{"dataVersion": 1, "app": "1.40.0"}`. Copies from before it don't read
/// it, which is why it has to reach people before anything raises the
/// number.
class DataVersionMark {
  DataVersionMark._();

  static const String fileName = 'kapy-notes.data.json';

  /// Reads the mark in [directory]. Notes this copy can open get the mark
  /// written for [app] and [kDataVersion], never lowering it; notes from a
  /// newer data version are left exactly as they are.
  ///
  /// A mark that is missing or can't be read is the same as data version 1,
  /// the one every store had before there was a mark. One that can't be
  /// written is logged and the app opens: refusing would lock someone out of
  /// notes this copy can read perfectly well.
  static Future<DataVersionCheck> check(
    Directory directory, {
    required String app,
    int dataVersion = kDataVersion,
  }) async {
    final file = File('${directory.path}/$fileName');
    final found = await _read(file);
    if (found != null && found.dataVersion > dataVersion) {
      return DataVersionNewer(dataVersion: found.dataVersion, app: found.app);
    }
    if (found?.dataVersion != dataVersion || found?.app != app) {
      await _write(file, dataVersion: dataVersion, app: app);
    }
    return const DataVersionOk();
  }

  static Future<({int dataVersion, String app})?> _read(File file) async {
    try {
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return null;
      final version = decoded['dataVersion'];
      final app = decoded['app'];
      if (version is! int || version < 1) return null;
      return (dataVersion: version, app: app is String ? app : '');
    } on Object catch (error) {
      debugPrint(
        'KapyNotes: could not read ${file.path}: ${error.runtimeType}',
      );
      return null;
    }
  }

  /// Beside it first, then renamed over it, so a mark is always whole.
  static Future<void> _write(
    File file, {
    required int dataVersion,
    required String app,
  }) async {
    final temporary = File('${file.path}.tmp');
    try {
      await file.parent.create(recursive: true);
      await temporary.writeAsString(
        jsonEncode({'dataVersion': dataVersion, 'app': app}),
        flush: true,
      );
      await temporary.rename(file.path);
    } on FileSystemException catch (error) {
      debugPrint('KapyNotes: could not write ${file.path}: ${error.osError}');
    }
  }
}
