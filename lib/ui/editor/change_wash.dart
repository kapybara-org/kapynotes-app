import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Where an assistant just changed a note: [ranges] of the note's text as
/// [body], the text it wrote.
typedef ChangeWashMark = ({String noteId, String body, List<TextRange> ranges});

/// Tells an editor showing a note that an assistant just wrote in it, so it
/// can wash the new text for a moment and bring it into view.
abstract final class ChangeWash {
  static final ValueNotifier<ChangeWashMark?> latest = ValueNotifier(null);

  /// Marks [ranges] of [body], the note [noteId] as just written.
  static void show(String noteId, String body, List<TextRange> ranges) =>
      latest.value = (noteId: noteId, body: body, ranges: ranges);
}
