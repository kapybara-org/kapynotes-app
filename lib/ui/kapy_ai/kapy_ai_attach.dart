import 'dart:async';
import 'dart:io' show File;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pasteboard/pasteboard.dart';

import '../../ai/kapy_ai.dart';
import '../../ai/kapy_attachment.dart' show kapyAttachmentMaxBytes;
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../files/file_picker.dart';
import '../../images/camera_capture.dart';
import '../../images/image_picker.dart';
import '../compact_icon_button.dart';
import '../editor/phone_format_bar.dart'
    show FormatBarAttachment, chooseAttachment;
import 'kapy_ai_parts.dart';

/// The files a composer holds for its next question: attached with the
/// paperclip, dropped onto Kapy AI, or pasted. They go with the question
/// and leave the composer as it is sent.
class KapyAttachDraft extends ChangeNotifier {
  final List<KapyAttachment> _files = [];
  int _adding = 0;

  List<KapyAttachment> get files => List.unmodifiable(_files);

  /// Files on their way in, still being copied or shrunk.
  bool get adding => _adding > 0;

  bool get isEmpty => _files.isEmpty && _adding == 0;

  /// How many more the next question takes.
  int get room => KapyAttachment.perQuestion - _files.length;

  /// Adds what [attach] keeps, given the room left, and says on [context]
  /// why any were left out. Files that arrive together share the room: what
  /// comes in past it is let go of with [kapyAi].
  Future<void> add(
    BuildContext context,
    KapyAi kapyAi,
    Future<KapyAttachBatch> Function(int room) attach,
  ) async {
    _adding++;
    notifyListeners();
    final KapyAttachBatch batch;
    try {
      batch = await attach(room);
    } finally {
      _adding--;
    }
    var over = 0;
    for (final file in batch.attached) {
      if (_files.any((kept) => kept.hash == file.hash)) continue;
      if (_files.length >= KapyAttachment.perQuestion) {
        over++;
        kapyAi.letGo(file);
        continue;
      }
      _files.add(file);
    }
    notifyListeners();
    final refused = over > 0
        ? 'A question takes up to ${KapyAttachment.perQuestion} files, so '
              '${over == 1 ? '1 was' : '$over were'} left out.'
        : batch.refused;
    if (refused != null && context.mounted) {
      Toast.show(context, refused, icon: KapyIcons.attachFileRounded);
    }
  }

  /// A chip's ✕: the file leaves the composer, and [kapyAi] may let its
  /// bytes go.
  void remove(KapyAi kapyAi, KapyAttachment file) {
    if (!_files.remove(file)) return;
    kapyAi.letGo(file);
    notifyListeners();
  }

  /// What the question being sent carries, which the next one starts
  /// without.
  List<KapyAttachment> take() {
    final taken = List.of(_files);
    _files.clear();
    notifyListeners();
    return taken;
  }

  /// Takes [files] out of the composer with their bytes still held, as
  /// they go into a note: [putBack] brings them back if that's undone, and
  /// otherwise each is let go once it can't be.
  void takeOut(Iterable<KapyAttachment> files) {
    final out = files.toSet();
    final before = _files.length;
    _files.removeWhere(out.contains);
    if (_files.length != before) notifyListeners();
  }

  /// [files] [takeOut] took, back in the composer after what waits there,
  /// as many as it has room for; the rest are let go.
  void putBack(KapyAi kapyAi, List<KapyAttachment> files) {
    for (final file in files) {
      if (_files.any((kept) => kept.hash == file.hash)) continue;
      if (_files.length >= KapyAttachment.perQuestion) {
        kapyAi.letGo(file);
        continue;
      }
      _files.add(file);
    }
    notifyListeners();
  }

  /// Puts back what a question carried, to edit and ask it again, in place
  /// of what was waiting.
  void restore(KapyAi kapyAi, List<KapyAttachment> files) {
    final back = files.take(KapyAttachment.perQuestion).toList();
    for (final file in _files) {
      if (!back.contains(file)) kapyAi.letGo(file);
    }
    for (final file in back) {
      kapyAi.holdAgain(file);
    }
    _files
      ..clear()
      ..addAll(back);
    notifyListeners();
  }
}

/// Where the paperclip takes files from on a phone.
enum KapyAttachSource { photos, camera, files }

/// Asks for files from [source], as the editor's Attach does.
typedef KapyAttachPicker =
    Future<List<XFile>> Function(BuildContext context, KapyAttachSource source);

/// Tests pick their own files.
@visibleForTesting
KapyAttachPicker? debugKapyAttachPicker;

/// Reads the clipboard's files and picture. Tests fake it.
@visibleForTesting
Future<({List<String> files, Uint8List? picture})> Function()?
debugKapyAttachClipboard;

Future<List<XFile>> _pick(
  BuildContext context,
  KapyAi kapyAi,
  KapyAttachSource source,
) async {
  if (debugKapyAttachPicker case final picker?) return picker(context, source);
  try {
    if (source == KapyAttachSource.camera) {
      return await showNoteCamera(
        context,
        chooseFromLibrary: pickExistingMedia,
        attachmentMaxBytes: kapyAttachmentMaxBytes(pro: kapyAi.isPro),
      );
    }
    return source == KapyAttachSource.photos
        ? await pickExistingMedia()
        : await acquireAttachmentFiles();
  } catch (error) {
    debugPrint('KapyNotes: Kapy AI could not pick: ${error.runtimeType}');
    if (context.mounted) {
      Toast.show(
        context,
        libraryFailedMessage('photo or video'),
        icon: KapyIcons.attachFileRounded,
      );
    }
    return const [];
  }
}

/// Adds [files] to [draft], as many as it has room for.
Future<void> kapyAttachFiles(
  BuildContext context,
  KapyAi kapyAi,
  KapyAttachDraft draft,
  List<XFile> files,
) async {
  if (files.isEmpty) return;
  await draft.add(
    context,
    kapyAi,
    (room) => kapyAi.attachFiles(files, room: room),
  );
}

/// ⌘V or Ctrl+V on a desktop: the files or picture on the clipboard go to
/// [draft], and true; false when it holds neither, for the words to paste
/// as they would.
Future<bool> kapyAttachPaste(
  BuildContext context,
  KapyAi kapyAi,
  KapyAttachDraft draft,
) async {
  final read = debugKapyAttachClipboard ?? _readClipboard;
  final clipboard = await read();
  if (!context.mounted) return false;
  if (clipboard.files.isNotEmpty) {
    await kapyAttachFiles(context, kapyAi, draft, [
      for (final path in clipboard.files) XFile(path),
    ]);
    return true;
  }
  final picture = clipboard.picture;
  if (picture == null || picture.isEmpty) return false;
  await draft.add(context, kapyAi, (room) async {
    if (room <= 0) {
      return const KapyAttachBatch(
        refused:
            'A question takes up to ${KapyAttachment.perQuestion} files, so '
            '1 was left out.',
      );
    }
    return kapyAi.attachPicture(picture);
  });
  return true;
}

Future<({List<String> files, Uint8List? picture})> _readClipboard() async {
  try {
    final files = await Pasteboard.files();
    if (files.isNotEmpty) return (files: files, picture: null);
    return (files: const <String>[], picture: await Pasteboard.image);
  } catch (error) {
    debugPrint(
      'KapyNotes: Kapy AI could not read the clipboard: ${error.runtimeType}',
    );
    return (files: const <String>[], picture: null);
  }
}

/// Whether [event] is a desktop's paste: ⌘V on a Mac, Ctrl+V elsewhere.
bool kapyIsPaste(KeyEvent event) {
  if (event is! KeyDownEvent ||
      event.logicalKey != LogicalKeyboardKey.keyV ||
      !AppPlatform.isDesktop) {
    return false;
  }
  final keys = HardwareKeyboard.instance;
  final command = AppPlatform.isMacOS
      ? keys.isMetaPressed
      : keys.isControlPressed;
  return command && !keys.isAltPressed && !keys.isShiftPressed;
}

/// Pastes the clipboard's words into [field] in place of its selection, as
/// the field itself would have.
Future<void> kapyPasteWords(TextEditingController field) async {
  final data = await Clipboard.getData(Clipboard.kTextPlain);
  final words = data?.text;
  if (words == null || words.isEmpty) return;
  final value = field.value;
  final selection = value.selection.isValid
      ? value.selection
      : TextSelection.collapsed(offset: value.text.length);
  field.value = TextEditingValue(
    text: value.text.replaceRange(selection.start, selection.end, words),
    selection: TextSelection.collapsed(offset: selection.start + words.length),
  );
}

/// The paperclip. On a desktop it opens the file dialog; on a phone, a sheet
/// of Camera, Photos and File, as a note's Attach does.
class KapyAttachButton extends StatelessWidget {
  const KapyAttachButton({
    super.key,
    required this.kapyAi,
    required this.draft,
    this.extent = 28,
    this.iconSize = 15,
  });

  final KapyAi kapyAi;
  final KapyAttachDraft draft;
  final double extent;
  final double iconSize;

  Future<void> _attach(BuildContext context) async {
    final source = AppPlatform.isMobile
        ? switch (await chooseAttachment(context, voice: false)) {
            FormatBarAttachment.camera => KapyAttachSource.camera,
            FormatBarAttachment.photos => KapyAttachSource.photos,
            FormatBarAttachment.file => KapyAttachSource.files,
            FormatBarAttachment.voice || null => null,
          }
        : KapyAttachSource.files;
    if (source == null || !context.mounted) return;
    await kapyPickAttachment(context, kapyAi, draft, source);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: draft,
    builder: (context, _) {
      final full = draft.room <= 0;
      return CompactIconButton(
        key: const ValueKey('kapy-ai-attach'),
        extent: extent,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        icon: KapyIcon(
          KapyIcons.attachFileRounded,
          size: iconSize,
          color: full
              ? context.palette.textTertiary
              : context.palette.textSecondary,
        ),
        tooltip: full
            ? 'A question takes up to ${KapyAttachment.perQuestion} files'
            : 'Attach files',
        onPressed: full ? null : () => unawaited(_attach(context)),
      );
    },
  );
}

Future<void> kapyPickAttachment(
  BuildContext context,
  KapyAi kapyAi,
  KapyAttachDraft draft,
  KapyAttachSource source,
) async {
  final files = await _pick(context, kapyAi, source);
  if (context.mounted) await kapyAttachFiles(context, kapyAi, draft, files);
}

/// The icon a file attached to a question shows with.
KapyIconData kapyAttachmentIcon(KapyAttachmentKind kind) => switch (kind) {
  KapyAttachmentKind.picture => KapyIcons.imageOutlined,
  KapyAttachmentKind.video => KapyIcons.videoOutlined,
  KapyAttachmentKind.audio => KapyIcons.audioWaveOutlined,
  KapyAttachmentKind.file => KapyIcons.fileOutlined,
};

/// What waits in the composer for the next question, each file with its ✕,
/// and "Adding…" while one is on its way in. Nothing when nothing waits.
class KapyAttachChips extends StatelessWidget {
  const KapyAttachChips({
    super.key,
    required this.kapyAi,
    required this.draft,
    this.bottom = 8,
  });

  final KapyAi kapyAi;
  final KapyAttachDraft draft;

  /// The room under the chips, before the field.
  final double bottom;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: draft,
    builder: (context, _) {
      if (draft.isEmpty) return const SizedBox.shrink();
      final palette = context.palette;
      return Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final file in draft.files)
              _Chip(
                key: ValueKey('kapy-ai-attached-${file.hash}'),
                icon: kapyAttachmentIcon(file.kind),
                lead: file.kind == KapyAttachmentKind.picture
                    ? _Picture(
                        key: ValueKey('kapy-ai-attached-${file.hash}-picture'),
                        kapyAi: kapyAi,
                        file: file,
                      )
                    : null,
                label: file.name,
                trailing: Tooltip(
                  message: 'Remove',
                  child: InkWell(
                    key: ValueKey('kapy-ai-attached-${file.hash}-remove'),
                    borderRadius: BorderRadius.circular(AppRadii.small),
                    onTap: () => draft.remove(kapyAi, file),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: KapyIcon(
                        KapyIcons.closeRounded,
                        size: 12,
                        color: palette.textTertiary,
                      ),
                    ),
                  ),
                ),
              ),
            if (draft.adding)
              const _Chip(
                key: ValueKey('kapy-ai-attaching'),
                icon: KapyIcons.attachFileRounded,
                label: 'Adding…',
              ),
          ],
        ),
      );
    },
  );
}

/// A picture waiting in the composer, small, in place of its icon, so the
/// person sees which one came through whatever its name. The icon while it
/// loads, and where it can't be read.
class _Picture extends StatefulWidget {
  const _Picture({super.key, required this.kapyAi, required this.file});

  final KapyAi kapyAi;
  final KapyAttachment file;

  static const double size = 18;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  late final Future<File?> _file = widget.kapyAi.attachmentFile(widget.file);

  @override
  Widget build(BuildContext context) {
    final icon = KapyIcon(
      kapyAttachmentIcon(widget.file.kind),
      size: 13,
      color: context.palette.textSecondary,
    );
    return FutureBuilder<File?>(
      future: _file,
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null) return icon;
        final pixels = (_Picture.size * MediaQuery.devicePixelRatioOf(context))
            .ceil();
        return ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.small),
          child: Image.file(
            file,
            width: _Picture.size,
            height: _Picture.size,
            fit: BoxFit.cover,
            cacheWidth: pixels,
            excludeFromSemantics: true,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => icon,
          ),
        );
      },
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.icon,
    required this.label,
    this.lead,
    this.trailing,
  });

  final KapyIconData icon;
  final String label;

  /// What leads in place of [icon]: a picture's own small picture.
  final Widget? lead;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      height: 24,
      padding: EdgeInsets.only(left: 7, right: trailing == null ? 7 : 3),
      decoration: BoxDecoration(
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      child: InkLayer(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            lead ?? KapyIcon(icon, size: 13, color: palette.textSecondary),
            const SizedBox(width: 5),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextRole.secondary.inColor(
                    palette.textSubheading,
                    touch: false,
                  ),
                ),
              ),
            ),
            if (trailing case final trailing?) ...[
              const SizedBox(width: 3),
              trailing,
            ],
          ],
        ),
      ),
    );
  }
}

/// A file a question carried, under it: its name, and on a desktop that
/// holds it, a click opens it. A device it synced to names it and can't
/// open it.
class KapyAttachedChip extends StatelessWidget {
  const KapyAttachedChip({super.key, required this.kapyAi, required this.file});

  final KapyAi kapyAi;
  final KapyAttachment file;

  Future<void> _open(BuildContext context) async {
    if (await kapyAi.openAttachment(file) || !context.mounted) return;
    Toast.show(
      context,
      'This file is only on the device it was attached on.',
      icon: KapyIcons.attachFileRounded,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: kapyRaisedFill(context),
      borderRadius: BorderRadius.circular(AppRadii.control),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('kapy-ai-asked-file-${file.hash}'),
        onTap: AppPlatform.isDesktop ? () => unawaited(_open(context)) : null,
        child: Container(
          height: 22,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KapyIcon(
                kapyAttachmentIcon(file.kind),
                size: 12,
                color: palette.textSecondary,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 200),
                  child: Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextRole.secondary.inColor(
                      palette.textSubheading,
                      touch: false,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Files dragged from the desktop onto Kapy AI wait in [draft] for the next
/// question. Only where there is a pointer to drop with; elsewhere [child]
/// as it is.
class KapyAttachDrop extends StatefulWidget {
  const KapyAttachDrop({
    super.key,
    required this.kapyAi,
    required this.draft,
    required this.child,
    this.enabled = true,
  });

  final KapyAi kapyAi;
  final KapyAttachDraft draft;
  final Widget child;
  final bool enabled;

  @override
  State<KapyAttachDrop> createState() => _KapyAttachDropState();
}

class _KapyAttachDropState extends State<KapyAttachDrop> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || !AppPlatform.isDesktop) return widget.child;
    return DropTarget(
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: (details) {
        setState(() => _over = false);
        unawaited(
          kapyAttachFiles(context, widget.kapyAi, widget.draft, [
            ...details.files,
          ]),
        );
      },
      child: DecoratedBox(
        key: const ValueKey('kapy-ai-attach-drop'),
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: _over
              ? Border.all(color: context.palette.accent, width: 2)
              : null,
        ),
        child: widget.child,
      ),
    );
  }
}
