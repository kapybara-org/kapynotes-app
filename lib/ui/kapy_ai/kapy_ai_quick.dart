import 'dart:async';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../core/phone_keyboard.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../data/note.dart';
import '../editor/editor_context_menu.dart';
import '../sharing_sheet.dart' show SharingSheetFrame;
import '../sidebar_timestamp.dart';
import '../touch_sheet.dart';
import 'kapy_ai_attach.dart';
import 'kapy_ai_parts.dart';

/// What the files waiting in a composer are, for the quick options they get.
enum KapyQuickKind { photo, video, recording, file, several }

/// One kind when every file is of it, and [KapyQuickKind.several] for a mix.
KapyQuickKind kapyQuickKindOf(List<KapyAttachment> files) {
  final kinds = {for (final file in files) file.kind};
  if (kinds.length != 1) return KapyQuickKind.several;
  return switch (kinds.single) {
    KapyAttachmentKind.picture => KapyQuickKind.photo,
    KapyAttachmentKind.video => KapyQuickKind.video,
    KapyAttachmentKind.audio => KapyQuickKind.recording,
    KapyAttachmentKind.file => KapyQuickKind.file,
  };
}

/// A new chat's one line while [draft] holds files: a question about them.
String kapyAttachedLine(KapyAttachDraft draft) => draft.files.length > 1
    ? 'What should I do with these?'
    : 'What should I do with this?';

/// What a quick option does: the files into a note, chosen or new, without
/// Kapy AI; its words asked, as typing them and pressing Send would; or its
/// words put in the field for the person to finish.
enum KapyQuickAction { addToNote, newNote, ask, finish }

@immutable
class KapyQuickOption {
  const KapyQuickOption(this.label, this.action, {this.words});

  final String label;
  final KapyQuickAction action;

  /// What is asked, or put in the field; null for the note options.
  final String? words;

  bool get needsAi =>
      action == KapyQuickAction.ask || action == KapyQuickAction.finish;

  KapyIconData get icon => switch (action) {
    KapyQuickAction.addToNote => KapyIcons.noteOutlined,
    KapyQuickAction.newNote => KapyIcons.noteAddRounded,
    _ => KapyIcons.sparklesOutlined,
  };

  @override
  bool operator ==(Object other) =>
      other is KapyQuickOption &&
      other.label == label &&
      other.action == action &&
      other.words == words;

  @override
  int get hashCode => Object.hash(label, action, words);

  @override
  String toString() => label;
}

/// The options for [files], the most likely first and at most five: Add to
/// a note and New note where [notes] says the files can go into one, then
/// what Kapy AI does with that kind. Chosen from what is attached, never by
/// asking Kapy AI.
List<KapyQuickOption> kapyQuickOptions(
  List<KapyAttachment> files, {
  bool notes = true,
}) {
  if (files.isEmpty) return const [];
  final one = files.length == 1;
  final it = one ? 'this' : 'these';
  KapyQuickOption ask(String words) =>
      KapyQuickOption(words, KapyQuickAction.ask, words: words);
  final sumUp = ask(one ? 'Sum it up' : 'Sum them up');
  final todos = ask('Make tasks from $it');
  return [
    if (notes) ...const [
      KapyQuickOption('Add to a note', KapyQuickAction.addToNote),
      KapyQuickOption('New note', KapyQuickAction.newNote),
    ],
    ...switch (kapyQuickKindOf(files)) {
      KapyQuickKind.photo => [
        todos,
        ask(one ? 'Write out its text' : 'Write out their text'),
        KapyQuickOption(
          'Remind me about $it…',
          KapyQuickAction.finish,
          words: 'Remind me about $it ',
        ),
      ],
      KapyQuickKind.video ||
      KapyQuickKind.recording => [ask('Write down what’s said'), sumUp, todos],
      KapyQuickKind.file || KapyQuickKind.several => [sumUp, todos],
    },
  ];
}

/// Files that went into a note from the composer: which note, whether it
/// was made for them, and [undo], which takes them out again (and a note
/// made for them away) and says whether it could.
@immutable
class KapyFilesPut {
  const KapyFilesPut({
    required this.noteId,
    required this.title,
    required this.made,
    required this.undo,
  });

  final String noteId;
  final String title;
  final bool made;
  final bool Function() undo;
}

/// Puts [files] into a note: one the person picks, or with [newNote] a new
/// one for today. Null when nothing went in, cancelled or refused, having
/// said why.
typedef KapyFilesToNote =
    Future<KapyFilesPut?> Function(
      BuildContext context,
      List<KapyAttachment> files, {
      required bool newNote,
    });

/// What went in, with Undo and Open. [onUndone] runs once Undo has taken
/// the files out again, and [onSettled] once they stay in the note.
void showKapyFilesPut(
  BuildContext context,
  KapyFilesPut put, {
  required VoidCallback onOpen,
  VoidCallback? onUndone,
  VoidCallback? onSettled,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  Toast.showOn(
    overlay,
    put.made ? 'Added to a new note' : 'Added to “${put.title}”',
    icon: KapyIcons.noteOutlined,
    action: 'Undo',
    onAction: () {
      if (put.undo()) {
        onUndone?.call();
        return;
      }
      onSettled?.call();
      Toast.showOn(
        overlay,
        'The note has changed since, so this can’t be undone',
        icon: KapyIcons.noteOutlined,
      );
    },
    secondAction: 'Open',
    onSecondAction: () {
      onSettled?.call();
      onOpen();
    },
    onGone: onSettled,
  );
}

/// Uses [option] in a composer holding [draft] and [field]: the note
/// options through [toNote], with the files out of the composer once they
/// are in, and back if Undo takes them out; [ask] with an option's words;
/// or its words in the field, ready to finish.
Future<void> kapyUseQuickOption(
  BuildContext context, {
  required KapyQuickOption option,
  required KapyAi kapyAi,
  required KapyAttachDraft draft,
  required TextEditingController field,
  required FocusNode focus,
  required ValueChanged<String> ask,
  required KapyFilesToNote? toNote,
  required ValueChanged<String> onOpen,
}) async {
  switch (option.action) {
    case KapyQuickAction.ask:
      ask(option.words!);
    case KapyQuickAction.finish:
      final words = option.words!;
      field.value = TextEditingValue(
        text: words,
        selection: TextSelection.collapsed(offset: words.length),
      );
      focus.requestFocus();
    case KapyQuickAction.addToNote || KapyQuickAction.newNote:
      final files = draft.files;
      if (toNote == null || files.isEmpty || draft.adding) return;
      final put = await toNote(
        context,
        files,
        newNote: option.action == KapyQuickAction.newNote,
      );
      if (put == null || !context.mounted) return;
      draft.takeOut(files);
      var settled = false;
      showKapyFilesPut(
        context,
        put,
        onOpen: () => onOpen(put.noteId),
        // Back in the composer while it is still there; with it gone, as on
        // a phone's page left since, they go.
        onUndone: () {
          if (context.mounted) return draft.putBack(kapyAi, files);
          for (final file in files) {
            kapyAi.letGo(file);
          }
        },
        onSettled: () {
          if (settled) return;
          settled = true;
          for (final file in files) {
            if (draft.files.any((kept) => kept.hash == file.hash)) continue;
            kapyAi.letGo(file);
          }
        },
      );
  }
}

/// Files shared from another app while Kapy AI is off: kept on this device
/// as the composer keeps them, which sends nothing, then into the note
/// picked in the picker, New note first, with Undo and Open. Nothing
/// happens when the picker closes without a pick. [put] is what Add to a
/// note does with the pick: into its note, or a new one when it names none.
/// [withWords] when words were shared too, which [put] puts in, with the
/// files or without any. [onPicking] runs as the picker comes up.
Future<void> kapyShareToNote(
  BuildContext context, {
  required KapyAi kapyAi,
  required List<XFile> files,
  bool withWords = false,
  required KapyNoteSource Function() source,
  required Future<KapyFilesPut?> Function(
    List<KapyAttachment> files, {
    String? into,
  })
  put,
  required ValueChanged<String> onOpen,
  VoidCallback? onPicking,
}) async {
  if (files.isEmpty && !withWords) return;
  final batch = files.isEmpty
      ? const KapyAttachBatch()
      : await kapyAi.attachFiles(files, room: files.length);
  final attached = batch.attached;
  var gone = false;
  void letGo() {
    if (gone) return;
    gone = true;
    for (final file in attached) {
      kapyAi.letGo(file);
    }
  }

  if (!context.mounted) return letGo();
  if (batch.refused case final refused?) {
    Toast.show(context, refused, icon: KapyIcons.attachFileRounded);
  }
  if (attached.isEmpty && !withWords) return;
  final picking = showKapyNotePicker(context, source: source(), offerNew: true);
  onPicking?.call();
  final pick = await picking;
  final done = pick == null || !context.mounted
      ? null
      : await put(attached, into: pick.noteId);
  if (done == null || !context.mounted) return letGo();
  showKapyFilesPut(
    context,
    done,
    onOpen: () => onOpen(done.noteId),
    onUndone: letGo,
    onSettled: letGo,
  );
}

/// The quick options over a composer whose files wait with nothing typed.
/// The note options work as they are; Kapy AI's wait while it can't take a
/// question, as Ask does.
class KapyQuickOptions extends StatelessWidget {
  const KapyQuickOptions({
    super.key,
    required this.options,
    required this.onPick,
    this.canAsk = true,
    this.bottom = 6,
  });

  final List<KapyQuickOption> options;
  final ValueChanged<KapyQuickOption> onPick;
  final bool canAsk;

  /// The room under the options, before the composer.
  final double bottom;

  @override
  Widget build(BuildContext context) {
    if (options.isEmpty) return const SizedBox.shrink();
    final touch = !AppPlatform.hasPointer;
    return Padding(
      key: const ValueKey('kapy-ai-quick'),
      padding: EdgeInsets.only(bottom: bottom),
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'Quick options for what you attached',
        child: LayoutBuilder(
          builder: (context, constraints) {
            final children = [
              for (final (i, option) in options.indexed)
                _QuickOption(
                  key: ValueKey('kapy-ai-quick-$i'),
                  option: option,
                  maxWidth: constraints.maxWidth,
                  minHeight: touch ? 36 : 28,
                  onTap: option.needsAi && !canAsk
                      ? null
                      : () => onPick(option),
                ),
            ];
            if (!_short(context)) {
              return Wrap(spacing: 6, runSpacing: 6, children: children);
            }
            return SingleChildScrollView(
              key: const ValueKey('kapy-ai-quick-row'),
              scrollDirection: Axis.horizontal,
              child: Row(spacing: 6, children: children),
            );
          },
        ),
      ),
    );
  }
}

/// Whether the screen above the keyboard is too short for the options on
/// rows of their own, as on a small phone or with large text: there they
/// go on one row that scrolls sideways, leaving the question in view.
bool _short(BuildContext context) {
  final room =
      MediaQuery.sizeOf(context).height -
      MediaQuery.viewInsetsOf(context).bottom;
  return room < MediaQuery.textScalerOf(context).scale(400);
}

class _QuickOption extends StatelessWidget {
  const _QuickOption({
    super.key,
    required this.option,
    required this.maxWidth,
    required this.minHeight,
    required this.onTap,
  });

  final KapyQuickOption option;
  final double maxWidth;
  final double minHeight;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final enabled = onTap != null;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.control),
      side: BorderSide(color: palette.separator),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: option.label,
      hint: option.action == KapyQuickAction.finish
          ? 'Puts the words in the field to finish'
          : null,
      excludeSemantics: true,
      onTap: onTap,
      child: KeepsKeyboard(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth, minHeight: minHeight),
          child: Material(
            type: MaterialType.transparency,
            shape: shape,
            child: InkWell(
              customBorder: shape,
              hoverColor: palette.kapyMenu,
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(9, 5, 11, 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KapyIcon(
                      option.icon,
                      size: 14,
                      color: enabled
                          ? palette.textSecondary
                          : palette.textTertiary,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        option.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextRole.body.inColor(
                          enabled
                              ? palette.textSubheading
                              : palette.textTertiary,
                          touch: false,
                        ),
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

/// The notes Add to a note offers: today's first, then the latest others,
/// and a search over every note it may add to. Hidden notes, and notes the
/// person can't change, are never among them.
typedef KapyNoteSource = ({
  List<Note> today,
  List<Note> latest,
  List<Note> Function(String query) search,
  DateTime now,
});

/// What the picker picked: a note, or a new one ([noteId] null).
typedef KapyNotePick = ({String? noteId});

/// Add to a note's picker: a small dialog where there's a pointer, a sheet
/// on a phone. With [offerNew], New note leads it. Null when it closed
/// without a pick.
Future<KapyNotePick?> showKapyNotePicker(
  BuildContext context, {
  required KapyNoteSource source,
  bool offerNew = false,
}) {
  final touch = !AppPlatform.hasPointer;
  final picker = KapyNotePicker(
    source: source,
    offerNew: offerNew,
    touch: touch,
  );
  if (!touch) {
    return showDialog<KapyNotePick>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: context.palette.surfaceBackground,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380, maxHeight: 480),
          child: picker,
        ),
      ),
    );
  }
  return showTouchSheet<KapyNotePick>(
    context,
    builder: (context) => SharingSheetFrame(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: picker,
      ),
    ),
  );
}

/// The picker's rows: a search, New note when offered, then Today's notes
/// and the Latest, or what the search finds. ↑ and ↓ move through the rows
/// and ↵ picks; a click or a tap picks one.
class KapyNotePicker extends StatefulWidget {
  const KapyNotePicker({
    super.key,
    required this.source,
    this.offerNew = false,
    this.touch = false,
  });

  final KapyNoteSource source;
  final bool offerNew;

  /// On a phone: rows that are touch targets, and no keyboard until the
  /// search is tapped.
  final bool touch;

  @override
  State<KapyNotePicker> createState() => _KapyNotePickerState();
}

class _KapyNotePickerState extends State<KapyNotePicker> {
  final _query = TextEditingController();
  int _highlighted = 0;

  /// The most each list shows.
  static const _latest = 8;
  static const _found = 20;

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() => _highlighted = 0));
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _pick(String? noteId) =>
      Navigator.of(context).pop<KapyNotePick>((noteId: noteId));

  /// Every row in order, under the heading each one starts, if any.
  List<({String? heading, Note? note})> _rows() {
    final query = _query.text.trim();
    final source = widget.source;
    if (query.isNotEmpty) {
      return [
        for (final (i, note) in source.search(query).take(_found).indexed)
          (heading: i == 0 ? 'Notes' : null, note: note),
      ];
    }
    final today = source.today;
    final ids = {for (final note in today) note.id};
    final latest = [
      for (final note in source.latest)
        if (!ids.contains(note.id)) note,
    ].take(_latest);
    return [
      if (widget.offerNew) (heading: null, note: null),
      for (final (i, note) in today.indexed)
        (heading: i == 0 ? 'Today' : null, note: note),
      for (final (i, note) in latest.indexed)
        (heading: i == 0 ? 'Latest' : null, note: note),
    ];
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event, int count) {
    if (event is KeyUpEvent || count == 0) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      setState(() => _highlighted = (_highlighted + 1) % count);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      setState(() => _highlighted = (_highlighted - 1 + count) % count);
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter)) {
      _pick(_rows()[_highlighted.clamp(0, count - 1)].note?.id);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final rows = _rows();
    final searching = _query.text.trim().isNotEmpty;
    final highlighted = widget.touch ? -1 : _highlighted;
    return Focus(
      onKeyEvent: (node, event) => _onKey(node, event, rows.length),
      child: Column(
        key: const ValueKey('kapy-ai-note-picker'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Semantics(
              header: true,
              child: Text('Add to a note', style: surfaceTitleStyle(palette)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: _SearchField(
              controller: _query,
              autofocus: !widget.touch,
              touch: widget.touch,
            ),
          ),
          Flexible(
            child: rows.isEmpty
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                    child: Text(
                      searching ? 'No notes match' : 'No notes to add to yet',
                      key: const ValueKey('kapy-ai-note-picker-empty'),
                      style: TextRole.body.inColor(
                        palette.textTertiary,
                        touch: false,
                      ),
                    ),
                  )
                : ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
                    children: [
                      for (final (i, row) in rows.indexed) ...[
                        if (row.heading case final heading?)
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              10,
                              i == 0 ? 4 : 10,
                              10,
                              4,
                            ),
                            child: Semantics(
                              header: true,
                              child: Text(
                                heading,
                                style: TextRole.meta.inColor(
                                  palette.textTertiary,
                                  weight: AppWeight.medium,
                                  touch: false,
                                ),
                              ),
                            ),
                          ),
                        _NoteRow(
                          key: ValueKey(
                            row.note == null
                                ? 'kapy-ai-note-picker-new'
                                : 'kapy-ai-note-picker-${row.note!.id}',
                          ),
                          note: row.note,
                          now: widget.source.now,
                          touch: widget.touch,
                          highlighted: i == highlighted,
                          onTap: () => _pick(row.note?.id),
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.autofocus,
    required this.touch,
  });

  final TextEditingController controller;
  final bool autofocus;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final size = touch ? 15.0 : 13.0;
    return Container(
      constraints: BoxConstraints(minHeight: touch ? 40 : 32),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: palette.editorBackground,
        border: Border.all(color: palette.separator),
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      child: Row(
        children: [
          KapyIcon(
            KapyIcons.searchRounded,
            size: 14,
            color: palette.textTertiary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              key: const ValueKey('kapy-ai-note-picker-search'),
              contextMenuBuilder: kapyTextFieldMenu,
              controller: controller,
              autofocus: autofocus,
              maxLines: 1,
              textInputAction: TextInputAction.search,
              style: kapyText(size, 20, palette.textPrimary),
              decoration: InputDecoration.collapsed(
                hintText: 'Search notes',
                hintStyle: kapyText(size, 20, palette.textTertiary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A note's row, by its title and when it last changed, or New note.
class _NoteRow extends StatelessWidget {
  const _NoteRow({
    super.key,
    required this.note,
    required this.now,
    required this.touch,
    required this.highlighted,
    required this.onTap,
  });

  /// Null for New note.
  final Note? note;
  final DateTime now;
  final bool touch;
  final bool highlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final note = this.note;
    final title = note == null
        ? 'New note'
        : note.title.trim().isEmpty
        ? Note.untitled
        : note.title;
    final at = note?.updatedAt;
    final detail = at == null
        ? null
        : SidebarTimestamp.briefDay(at, today: now) == 'Today'
        ? SidebarTimestamp.clock(at)
        : SidebarTimestamp.briefDay(at, today: now);
    final size = touch ? 15.0 : 13.0;
    return Semantics(
      button: true,
      label: detail == null ? title : '$title, $detail',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: highlighted ? palette.hover : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.control),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.control),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: touch ? 44 : 32),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  KapyIcon(
                    note == null
                        ? KapyIcons.noteAddRounded
                        : KapyIcons.noteOutlined,
                    size: touch ? 16 : 14,
                    color: palette.textSecondary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: kapyText(size, 20, palette.textPrimary),
                    ),
                  ),
                  if (detail != null) ...[
                    const SizedBox(width: 10),
                    Text(
                      detail,
                      maxLines: 1,
                      style: TextRole.meta.inColor(
                        palette.textTertiary,
                        line: 16,
                        touch: touch,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
