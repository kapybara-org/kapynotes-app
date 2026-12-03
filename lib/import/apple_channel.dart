import 'package:flutter/services.dart';

import 'import_model.dart';

/// Reads Notes and Reminders on this device through the
/// `kapynotes/apple_import` channel (macos/Runner/AppleImport.swift, and
/// ios/Runner/AppleImport.swift for Reminders). The native side only
/// fetches, in the shapes of test/fixtures/import/apple-notes/
/// apple-events.json and test/fixtures/import/reminders/eventkit.json;
/// everything they become is decided in Dart.
class AppleImportChannel {
  const AppleImportChannel([this._channel = const MethodChannel(channelName)]);

  static const channelName = 'kapynotes/apple_import';

  final MethodChannel _channel;

  /// Every folder in Notes, and the ids of every note:
  /// `{folders: [{id, name, parent, account, trash}], notes: [id]}`.
  Future<Map<String, Object?>> notesIndex() async =>
      appleMap(await _call(ImportApp.appleNotes, 'notesIndex'));

  /// The notes with [ids], as `{id, folder, name, locked, created, modified,
  /// body, attachments}`, or `{id, error}` for a note Notes wouldn't give, in
  /// no particular order.
  Future<List<Map<String, Object?>>> notesPage(List<String> ids) async =>
      appleMaps(await _call(ImportApp.appleNotes, 'notesPage', ids));

  /// Every list and reminder: `{lists: [{id, title}], reminders: [...]}`.
  Future<Map<String, Object?>> reminders() async =>
      appleMap(await _call(ImportApp.reminders, 'reminders'));

  Future<Object?> _call(
    ImportApp app,
    String method, [
    Object? arguments,
  ]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on PlatformException catch (e) {
      if (e.code == 'denied') throw ImportNotAllowed(app);
      throw ImportUnreachable(app);
    } on MissingPluginException {
      throw ImportUnreachable(app);
    }
  }
}

/// [value] as a map with text keys, or an empty one when it isn't a map.
Map<String, Object?> appleMap(Object? value) => value is Map
    ? {for (final MapEntry(:key, :value) in value.entries) '$key': value}
    : const {};

/// [value] as a list of maps, leaving out anything that isn't one.
List<Map<String, Object?>> appleMaps(Object? value) => [
  if (value is List)
    for (final item in value)
      if (item is Map) appleMap(item),
];

/// [value] as text, or null when it is none or blank.
String? appleText(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

/// [value] as an instant, from the ISO 8601 text the native side sends.
DateTime? appleDate(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;
