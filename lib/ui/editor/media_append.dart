import '../../data/note_attachment.dart';
import 'file_insertion.dart';
import 'image_insertion.dart';
import 'voice_insertion.dart';

/// [media] at the end of [body], placed as the editor places files attached
/// with the caret there: the pictures side by side, then the videos side by
/// side, then each recording and each other file on a line of its own. For
/// files that go into a note that isn't open, such as Kapy AI's Add to a
/// note.
ImageInsertion appendMediaToBody({
  required String body,
  required List<NoteAttachmentRef> existing,
  required List<NoteAttachmentRef> media,
}) {
  var placed = ImageInsertion(
    body: body,
    attachments: existing,
    selection: body.length,
  );
  void atEnd(
    ImageInsertion Function(String body, List<NoteAttachmentRef> refs) insert,
  ) {
    placed = insert(placed.body, placed.attachments);
  }

  final pictures = [
    for (final ref in media)
      if (ref is NoteImageRef) ref,
  ];
  final videos = [
    for (final ref in media)
      if (ref is NoteVideoRef) ref,
  ];
  final files = [
    for (final ref in media)
      if (ref is NoteFileRef) ref,
  ];
  for (final group in [pictures, videos]) {
    if (group.isEmpty) continue;
    atEnd(
      (body, refs) => insertImagesIntoBody(
        body: body,
        existing: refs,
        caret: body.length,
        incoming: group,
      ),
    );
  }
  for (final ref in media) {
    if (ref is! NoteVoiceRef) continue;
    atEnd(
      (body, refs) => insertVoiceIntoBody(
        body: body,
        existing: refs,
        caret: body.length,
        incoming: ref,
      ),
    );
  }
  if (files.isNotEmpty) {
    atEnd(
      (body, refs) => insertFilesIntoBody(
        body: body,
        existing: refs,
        caret: body.length,
        incoming: files,
      ),
    );
  }
  return placed;
}
