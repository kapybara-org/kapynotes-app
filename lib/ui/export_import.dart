import 'package:material_ui/material_ui.dart';

import '../core/toast.dart';
import '../data/notes_store.dart';
import '../export/archive_service.dart';

/// The two things a person does with an archive, and what they are told about
/// it while it happens.
///
/// The word "backup" is deliberately absent from every string here. A backup
/// is something that runs on its own; this runs when somebody asks it to, and
/// anyone who reads the other word will assume they are covered when they are
/// not.

/// Writes every note to a `.zip` the user picks.
Future<void> runExport(
  BuildContext context,
  NotesStore notes, {
  NoteArchiveService? service,
}) async {
  final messenger = _Messenger(context);
  final progress = messenger.progress('Exporting notes…');
  final result = await (service ?? NoteArchiveService()).exportNotes([
    for (final note in notes.allNotes)
      if (!note.isTrashed) note,
  ], images: notes.blobs);
  if (!context.mounted) {
    progress.dismiss();
    return;
  }

  switch (result.status) {
    case ExportStatus.cancelled:
      progress.dismiss();
      return;
    case ExportStatus.failed:
      progress.error(result.error ?? 'Kapy Notes could not write the export.');
    case ExportStatus.written:
      final count = result.noteCount;
      progress.success(
        result.chosenByUser
            ? 'Exported $count ${count == 1 ? 'note' : 'notes'}'
            // Only where the system's save UI could not be reached and the app
            // picked the folder itself. Nobody else knows where it went, so
            // the message has to say, or the file may as well not exist.
            : 'Exported to ${result.path?.split('/').last}',
      );
  }
}

/// Holds the overlay from before the first await, so a toast still has
/// somewhere to go after a file picker has been and gone.
class _Messenger {
  _Messenger(this.context);

  final BuildContext context;

  ToastProgress progress(String message) =>
      Toast.showProgress(context, message);
}
