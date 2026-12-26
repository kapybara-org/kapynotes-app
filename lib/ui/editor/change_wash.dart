import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Where an assistant just changed a note: [ranges] of the note's text as
/// [body], the text it wrote. With [hold], the wash stays while the
/// assistant's card for it is on screen rather than fading at once.
typedef ChangeWashMark = ({
  String noteId,
  String body,
  List<TextRange> ranges,
  bool hold,
});

/// Tells an editor showing a note that an assistant just wrote in it, so it
/// can wash the new text for a moment and bring it into view.
abstract final class ChangeWash {
  static final ValueNotifier<ChangeWashMark?> latest = ValueNotifier(null);

  /// How much of the bottom of the screen an assistant's sheet covers while
  /// it rests over the note, so the editor can hold that much room below the
  /// note and bring a wash into view above the sheet. Zero with no sheet up.
  static final ValueNotifier<double> sheetCover = ValueNotifier(0);

  /// The longest a held wash stays, when nothing ends it sooner.
  static const Duration holdFor = Duration(seconds: 30);

  /// Marks [ranges] of [body], the note [noteId] as just written. With
  /// [hold], the mark stays until the note is edited, the assistant closes
  /// ([letGo]) or [holdFor] passes, whichever comes first. Never saved.
  static void show(
    String noteId,
    String body,
    List<TextRange> ranges, {
    bool hold = false,
  }) => latest.value = (noteId: noteId, body: body, ranges: ranges, hold: hold);

  /// The assistant closed: a held wash goes.
  static void letGo() {
    if (latest.value?.hold ?? false) latest.value = null;
  }
}
