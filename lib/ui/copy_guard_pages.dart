import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/copy_guard.dart';
import '../core/theme.dart';
import '../data/blob_store.dart';
import '../data/data_version.dart';
import '../data/note.dart';
import '../export/archive_service.dart';
import '../sync/key_store.dart';
import 'hidden_notes_gate.dart';
import 'tonal_button.dart';

/// Shown instead of the app when another copy of Kapy Notes has the notes
/// open and couldn't be brought to the front.
class AlreadyOpenPage extends StatelessWidget {
  const AlreadyOpenPage({super.key, this.quit = _quit});

  final void Function() quit;

  @override
  Widget build(BuildContext context) => _GuardPage(
    key: const ValueKey('already-open'),
    title: 'Kapy Notes is already open',
    body:
        'Another copy of Kapy Notes already has your notes open, so this one '
        'won’t open them. Switch to that copy, or quit it and open Kapy Notes '
        'again.',
    actions: [
      FilledButton(
        key: const ValueKey('already-open-quit'),
        onPressed: quit,
        child: const Text('Quit'),
      ),
    ],
  );
}

/// Shown instead of the app when a newer Kapy Notes wrote the notes in a way
/// this copy would lose something by saving. It reads them, and saves a
/// copy where the person chooses, but writes nothing of its own: no store,
/// no sync, no server, no keychain.
class NewerDataPage extends StatefulWidget {
  const NewerDataPage({
    super.key,
    required this.newer,
    required this.current,
    required this.notes,
    required this.images,
    this.openLink = _openLink,
    this.save,
    this.gate,
  });

  final DataVersionNewer newer;

  /// This copy's version, such as 1.40.0.
  final String current;

  /// The notes, read from the store and never written.
  final Future<List<Note>> Function() notes;

  /// Where their pictures are, read and never written.
  final Directory images;

  final Future<bool> Function(Uri link) openLink;

  /// What saves the copy: the app's own export, as a .zip of Markdown files
  /// and pictures, where the person chooses.
  final Future<ExportResult> Function(List<Note> notes, BlobStore images)? save;

  /// Hidden Notes' lock, read-only: a PIN guessed wrong here is counted only
  /// until this copy quits.
  final HiddenNotesGate? gate;

  @override
  State<NewerDataPage> createState() => _NewerDataPageState();
}

class _NewerDataPageState extends State<NewerDataPage> {
  bool _saving = false;
  String? _said;

  late final HiddenNotesGate _gate =
      widget.gate ?? DefaultHiddenNotesGate(store: readOnlyHiddenNotesStore());

  String get _body {
    final newer = widget.newer.app;
    final by = newer.isEmpty ? 'a newer Kapy Notes' : 'Kapy Notes $newer';
    final mine = widget.current.isEmpty
        ? 'This copy is too old'
        : 'This copy is ${widget.current}, too old';
    return 'Your notes were last opened in $by. $mine to open them without '
        'losing anything. Update it to carry on. Your notes are just as they '
        'were.';
  }

  Future<void> _update() async {
    if (await widget.openLink(CopyGuard.updateLink) || !mounted) return;
    setState(() => _said = 'Kapy Notes couldn’t open the update page.');
  }

  Future<void> _saveCopy() async {
    setState(() {
      _saving = true;
      _said = null;
    });
    try {
      final all = await widget.notes();
      if (!mounted) return;
      final hidden = all.where((note) => note.isHidden).length;
      var include = false;
      if (hidden > 0 && await _gate.isConfigured()) {
        if (!mounted) return;
        include =
            await _askAboutHidden(hidden) &&
            mounted &&
            await _gate.unlock(context);
      }
      if (!mounted) return;
      final notes = [
        for (final note in all)
          if (include || !note.isHidden) note,
      ];
      final images = BlobStore(directory: widget.images);
      final result = await (widget.save ?? _export)(notes, images);
      if (!mounted) return;
      setState(
        () => _said = switch (result.status) {
          ExportStatus.written => _savedLine(
            notes.length,
            hiddenLeftOut: include ? 0 : hidden,
          ),
          ExportStatus.cancelled => null,
          ExportStatus.failed =>
            result.error ?? 'Kapy Notes couldn’t save a copy.',
        },
      );
    } on Object catch (error) {
      debugPrint('KapyNotes: could not save a copy: ${error.runtimeType}');
      if (mounted) {
        setState(() => _said = 'Kapy Notes couldn’t read your notes.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static String _savedLine(int count, {required int hiddenLeftOut}) {
    final saved = count == 1 ? 'Saved 1 note.' : 'Saved $count notes.';
    if (hiddenLeftOut == 0) return saved;
    return hiddenLeftOut == 1
        ? '$saved 1 hidden note was left out.'
        : '$saved $hiddenLeftOut hidden notes were left out.';
  }

  Future<bool> _askAboutHidden(int count) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const ValueKey('newer-data-hidden'),
          title: const Text('Include hidden notes?'),
          content: Text(
            count == 1
                ? 'You have 1 hidden note. Enter your PIN to save it too.'
                : 'You have $count hidden notes. Enter your PIN to save them too.',
          ),
          actions: [
            QuietTextButton(
              key: const ValueKey('newer-data-hidden-leave'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Leave them out'),
            ),
            FilledButton(
              key: const ValueKey('newer-data-hidden-include'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Include them'),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) => _GuardPage(
    key: const ValueKey('newer-data'),
    title: 'This copy of Kapy Notes needs an update',
    body: _body,
    said: _said,
    actions: [
      QuietTextButton(
        key: const ValueKey('newer-data-save'),
        onPressed: _saving ? null : () => unawaited(_saveCopy()),
        child: const Text('Save a copy of my notes'),
      ),
      FilledButton(
        key: const ValueKey('newer-data-update'),
        onPressed: () => unawaited(_update()),
        child: const Text('Update Kapy Notes'),
      ),
    ],
  );
}

Future<ExportResult> _export(List<Note> notes, BlobStore images) =>
    NoteArchiveService().exportNotes(notes, images: images);

Future<bool> _openLink(Uri link) async {
  try {
    return await launchUrl(link, mode: LaunchMode.externalApplication);
  } on Object {
    return false;
  }
}

void _quit() => exit(0);

class _GuardPage extends StatelessWidget {
  const _GuardPage({
    super.key,
    required this.title,
    required this.body,
    required this.actions,
    this.said,
  });

  final String title;
  final String body;
  final String? said;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      backgroundColor: palette.surfaceBackground,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: chromeStyle(
                        size: AppTypeScale.paneTitle,
                        line: AppTypeScale.paneTitle + 5,
                        weight: 600,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      body,
                      style: TextStyle(
                        fontSize: AppTypeScale.body,
                        height: 1.4,
                        color: palette.textSecondary,
                      ),
                    ),
                    if (said case final said?) ...[
                      const SizedBox(height: 12),
                      Text(
                        said,
                        key: const ValueKey('guard-said'),
                        style: TextStyle(
                          fontSize: AppTypeScale.body,
                          color: palette.textPrimary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: actions,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
