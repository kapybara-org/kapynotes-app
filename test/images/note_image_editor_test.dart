import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActionSheet;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout, kSecondaryButton;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart'
    show ImagePickerPlatform, MultiImagePickerOptions;
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/attachment_limits.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/images/image_clipboard.dart';
import 'package:kapy_notes/images/image_codec.dart';
import 'package:kapy_notes/images/image_ingest.dart';
import 'package:kapy_notes/images/image_picker.dart';
import 'package:kapy_notes/paste/clipboard_snapshot.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/ui/desktop_camera_window.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/note_image_view.dart';
import 'package:kapy_notes/ui/editor/file_chip.dart';
import 'package:kapy_notes/ui/editor/note_video_view.dart';
import 'package:kapy_notes/ui/tonal_button.dart';
import 'package:kapy_notes/files/file_ingest.dart';
import 'package:kapy_notes/files/file_opener.dart';
import 'package:kapy_notes/video/video_ingest.dart';
import 'package:kapy_notes/video/video_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fake_camera.dart';

import '../support/note_driver.dart';
import '../test_fonts.dart';

const anchor = NoteAttachmentRef.placeholder;

late CalcEngine engine;
late ShortcutPrefs shortcutPrefs;
late Directory tempDir;
late BlobStore store;
late BlobStore immediateStore;

/// Refs prepared once, outside any test body.
///
/// Every byte of this has to be written before `testWidgets` starts: a test
/// body runs inside a fake-async zone where real file I/O never completes, so
/// awaiting a disk write in there hangs the run rather than failing it.
late List<NoteImageRef> refs;

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'note-image-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

class _ImmediateBlobStore extends BlobStore {
  _ImmediateBlobStore({required Directory directory, required this.bytesByHash})
    : super(directory: directory);

  final Map<String, Uint8List> bytesByHash;

  @override
  Future<Uint8List?> read(String hash) async => bytesByHash[hash];

  @override
  Future<String> put(Uint8List bytes, {String extension = ''}) async {
    final hash = BlobStore.hashOf(bytes);
    bytesByHash[hash] = bytes;
    return hash;
  }
}

/// A real, decodable PNG of the given size, so the editor is exercising the
/// actual image pipeline rather than a stub.
Uint8List pngOf(int width, int height, {int seed = 0}) {
  final image = img.Image(width: width, height: height, numChannels: 3);
  img.fill(image, color: img.ColorRgb8(20 + seed * 40, 120, 200));
  return Uint8List.fromList(img.encodePng(image, level: 1));
}

Future<NoteImageRef> storeImage({
  int width = 800,
  int height = 600,
  int seed = 0,
}) async {
  final bytes = pngOf(width, height, seed: seed);
  final hash = await store.put(bytes);
  return NoteImageRef(
    offset: 0,
    hash: hash,
    key: Uint8List(32),
    mime: 'image/png',
    width: width,
    height: height,
    bytes: bytes.length,
  );
}

/// Ctrl/Cmd-Z through the real shortcut path, so the test exercises what a
/// user's keyboard does rather than a method only tests call.
/// One of the prepared images, anchored where the caller needs it.
NoteImageRef at(int offset, {int which = 0}) =>
    refs[which].copyWith(offset: offset);

NoteVideoRef videoAt(int offset) => NoteVideoRef(
  offset: offset,
  hash: 'video-that-is-not-local',
  key: Uint8List(32),
  mime: 'video/mp4',
  bytes: 1024,
  width: 1920,
  height: 1080,
  durationMs: 95000,
);

Future<void> sendShortcut(WidgetTester tester, ShortcutBinding binding) async {
  if (binding.meta) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  }
  if (binding.control) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  }
  if (binding.alt) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  }
  if (binding.shift) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  }
  await tester.sendKeyEvent(binding.logicalKey);
  if (binding.shift) {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  }
  if (binding.alt) {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  }
  if (binding.control) {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }
  if (binding.meta) {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  }
}

/// A clipboard that holds whatever a test puts on it.
class FakeClipboard implements ImageClipboard {
  FakeClipboard({
    this.image,
    this.files = const [],
    this.fragment,
    this.snapshot,
    this.kapy,
    this.onReadImage,
  });

  ClipboardImage? image;
  List<String> files;
  NoteClipboardFragment? fragment;
  ClipboardSnapshot? snapshot;

  /// What the clipboard holds in Kapy Notes' own type.
  String? kapy;
  VoidCallback? onReadImage;
  int reads = 0;
  final List<NoteClipboardFragment> writes = [];
  Completer<void>? _nextWrite;

  Future<void> waitForWrite() {
    if (writes.isNotEmpty) return Future.value();
    return (_nextWrite ??= Completer<void>()).future;
  }

  @override
  Future<void> writePicture(Uint8List png) async {}

  @override
  Future<void> writeFragment(NoteClipboardFragment fragment) async {
    writes.add(fragment);
    _nextWrite?.complete();
    _nextWrite = null;
  }

  @override
  Future<ClipboardImage?> readImage() async {
    reads++;
    onReadImage?.call();
    return image;
  }

  @override
  Future<List<String>> readImageFiles() async => files;

  @override
  Future<ClipboardSnapshot> readSnapshot() async =>
      snapshot ?? ClipboardSnapshot(html: fragment?.html, kapy: kapy);
}

Widget harness(
  String body, {
  required List<NoteAttachmentRef> attachments,
  List<NoteFormatRange> formats = const [],
  bool markdownEnabled = false,
  BlobStore? images,
  ImageClipboard? clipboard,
  ValueChanged<List<NoteAttachmentRef>>? onAttachmentsChanged,
  ValueChanged<List<NoteFormatRange>>? onFormatsChanged,
  GlobalKey<NoteEditorState>? editorKey,
  ImageFileAcquirer? imageAcquirer,
  MediaFileAcquirer? mediaAcquirer,
  MediaFileAcquirer? phoneCameraAcquirer,
  ImageBatchIngestor? imageIngestor,
  Future<ImageIngestResult> Function(StagedImage staged, BlobStore store)?
  imageFinalizer,
  ImagePrepared? onImagePrepared,
  VideoFileAcquirer? videoAcquirer,
  Future<List<XFile>> Function(BuildContext context)? cameraAcquirer,
  VideoBatchIngestor? videoIngestor,
  int Function()? videoAttachmentMaxBytes,
  FileBatchIngestor? fileIngestor,
  AttachmentUploadProgressFor? uploadProgressFor,
  bool startAtEnd = false,
  bool readOnly = false,
}) => MaterialApp(
  theme: KapyTheme.dark(),
  home: Scaffold(
    body: NoteEditor(
      // Keyed by body so re-pumping with different text remounts the editor,
      // the way switching notes does in the app.
      key: editorKey ?? ValueKey(body),
      noteId: 'test',
      initialBody: body,
      initialFormats: formats,
      initialAttachments: attachments,
      markdownEnabled: markdownEnabled,
      images: images ?? store,
      clipboard: clipboard ?? FakeClipboard(),
      imageAcquirer: imageAcquirer,
      mediaAcquirer: mediaAcquirer,
      phoneCameraAcquirer: phoneCameraAcquirer,
      imageIngestor: imageIngestor,
      imageFinalizer: imageFinalizer,
      onImagePrepared: onImagePrepared,
      videoAcquirer: videoAcquirer,
      cameraAcquirer: cameraAcquirer,
      videoIngestor: videoIngestor,
      videoAttachmentMaxBytes: videoAttachmentMaxBytes,
      fileIngestor: fileIngestor,
      uploadProgressFor: uploadProgressFor,
      startAtEnd: startAtEnd,
      readOnly: readOnly,
      engine: engine,
      highlighter: Highlighter(engine.registry),
      resultsVisible: true,
      writingFont: WritingFont.handwritten,
      shortcuts: shortcutPrefs,
      onDocumentChanged: (body, formats, refs, _) {
        onAttachmentsChanged?.call(refs);
        onFormatsChanged?.call(formats);
      },
      onSettingsPressed: () {},
    ),
  ),
);

/// Top of the line containing [offset], in the editable's own coordinates.
///
/// The render box itself is no use here: the field expands to fill the pane,
/// so its height is the viewport's whatever the note contains. Caret geometry
/// is what actually moves when a line grows to hold a picture.
double lineTop(WidgetTester tester, int offset) =>
    NoteDriver(tester).caretRect(TextPosition(offset: offset)).top;

void main() {
  setUpAll(() async {
    await loadTestFonts();
    engine = CalcEngine();
    tempDir = await Directory.systemTemp.createTemp('kapy-image-test');
    store = BlobStore(directory: tempDir);
    refs = [for (var seed = 0; seed < 4; seed++) await storeImage(seed: seed)];
    immediateStore = _ImmediateBlobStore(
      directory: tempDir,
      bytesByHash: {
        for (final ref in refs) ref.hash: (await store.read(ref.hash))!,
      },
    );
  });

  tearDownAll(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  setUp(() {
    shortcutPrefs = ShortcutPrefs(_MemoryStore())..load();
  });

  testWidgets('an image renders in place of its placeholder', (tester) async {
    final ref = at(6);
    await tester.pumpWidget(
      harness('above\n$anchor\nbelow', attachments: [ref]),
    );
    await tester.pump();

    expect(find.byType(NoteImageView), findsOneWidget);
  });

  testWidgets('the image line grows to hold it', (tester) async {
    // A plain three-line note: every row is the editor's fixed 29px.
    await tester.pumpWidget(
      harness('above\nmiddle\nbelow', attachments: const []),
    );
    await tester.pump();
    final plainRow = lineTop(tester, 13) - lineTop(tester, 6);

    await tester.pumpWidget(
      harness('above\n$anchor\nbelow', attachments: [at(6)]),
    );
    await tester.pump();
    final imageRow = lineTop(tester, 8) - lineTop(tester, 6);

    expect(plainRow, closeTo(EditorMetrics.lineHeight, 0.5));
    // A 4:3 image across the writing column is far taller than a row of text.
    // With the strut still forced this would also come out at 29px, and the
    // picture would paint straight through "below".
    expect(imageRow, greaterThan(120));
  });

  testWidgets('one image fills the column; three become tiles', (tester) async {
    // Tall enough that one image fills the column rather than stopping at its
    // height cap.
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final single = at(0);
    await tester.pumpWidget(harness(anchor, attachments: [single]));
    await tester.pump();
    final wide = tester.getSize(find.byType(NoteImageView)).width;

    await tester.pumpWidget(
      harness(
        '$anchor$anchor$anchor',
        attachments: [at(0, which: 1), at(1, which: 2), at(2, which: 3)],
      ),
    );
    await tester.pump();

    final tiles = tester.widgetList<NoteImageView>(find.byType(NoteImageView));
    expect(tiles, hasLength(3));
    final tileWidth = tester.getSize(find.byType(NoteImageView).first).width;
    // Three across, so each is comfortably under half the single-image width.
    expect(tileWidth, lessThan(wide / 2));
    for (final tile in tiles) {
      expect(tile.box.cropped, isTrue);
    }
  });

  testWidgets('deleting the placeholder removes the image', (tester) async {
    final ref = at(1);
    List<NoteAttachmentRef>? reported;
    await tester.pumpWidget(
      harness(
        'a${anchor}b',
        attachments: [ref],
        onAttachmentsChanged: (refs) => reported = refs,
      ),
    );
    await tester.pump();
    expect(find.byType(NoteImageView), findsOneWidget);

    final state = tester.state<NoteFieldState>(noteField);
    state.updateEditingValue(
      const TextEditingValue(
        text: 'ab',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pump();

    expect(reported, isEmpty);
    expect(find.byType(NoteImageView), findsNothing);
  });

  testWidgets('inserting images puts them on their own line', (tester) async {
    final editorKey = GlobalKey<NoteEditorState>();
    List<NoteAttachmentRef>? reported;
    await tester.pumpWidget(
      harness(
        'a note',
        attachments: const [],
        editorKey: editorKey,
        onAttachmentsChanged: (refs) => reported = refs,
      ),
    );
    await tester.pump();

    // Caret in the middle of the word, which the insert must not split around.
    final state = tester.state<NoteFieldState>(noteField);
    state.updateEditingValue(
      const TextEditingValue(
        text: 'a note',
        selection: TextSelection.collapsed(offset: 3),
      ),
    );
    await tester.pump();

    editorKey.currentState!.insertImages([at(0, which: 1), at(0, which: 2)]);
    await tester.pump();

    expect(reported, hasLength(2));
    expect(find.byType(NoteImageView), findsNWidgets(2));
    final text = tester
        .state<NoteFieldState>(noteField)
        .widget
        .controller
        .value
        .text;
    expect(text, 'a n\n$anchor$anchor\note');
  });

  testWidgets('typing beside an image moves the words under it', (
    tester,
  ) async {
    final ref = at(0);
    List<NoteAttachmentRef>? reported;
    await tester.pumpWidget(
      harness(
        anchor,
        attachments: [ref],
        onAttachmentsChanged: (refs) => reported = refs,
      ),
    );
    await tester.pump();

    // The caret is beside the picture and a letter arrives, the way the
    // keyboard delivers one.
    final state = tester.state<NoteFieldState>(noteField);
    state.updateEditingValue(
      TextEditingValue(
        text: '${anchor}h',
        selection: const TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump();

    final value = tester
        .state<NoteFieldState>(noteField)
        .widget
        .controller
        .value;
    expect(value.text, '$anchor\nh');
    // The caret went with the letter, so typing simply continues.
    expect(value.selection.baseOffset, 3);
    // And the picture is still a picture, anchored where it always was.
    expect(find.byType(NoteImageView), findsOneWidget);
    expect(reported?.single.offset, 0);
  });

  testWidgets('typing before an image moves the words above it', (
    tester,
  ) async {
    await tester.pumpWidget(harness(anchor, attachments: [at(0)]));
    await tester.pump();

    final state = tester.state<NoteFieldState>(noteField);
    state.updateEditingValue(
      TextEditingValue(
        text: 'h$anchor',
        selection: const TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pump();

    final value = tester
        .state<NoteFieldState>(noteField)
        .widget
        .controller
        .value;
    expect(value.text, 'h\n$anchor');
    expect(value.selection.baseOffset, 1);
    expect(find.byType(NoteImageView), findsOneWidget);
  });

  testWidgets('a line under an image cannot be merged onto it', (tester) async {
    await tester.pumpWidget(harness('$anchor\nwords', attachments: [at(0)]));
    await tester.pump();

    // Backspace at the start of the line below, which would otherwise put the
    // words on the picture's own row.
    final state = tester.state<NoteFieldState>(noteField);
    state.updateEditingValue(
      TextEditingValue(
        text: '${anchor}words',
        selection: const TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pump();

    final value = tester
        .state<NoteFieldState>(noteField)
        .widget
        .controller
        .value;
    expect(value.text, '$anchor\nwords');
    expect(find.byType(NoteImageView), findsOneWidget);
  });

  testWidgets('shows image progress and completion while a file is added', (
    tester,
  ) async {
    final editorKey = GlobalKey<NoteEditorState>();
    final ingest = Completer<ImageBatch>();
    await tester.pumpWidget(
      harness(
        'a note',
        attachments: const [],
        editorKey: editorKey,
        imageIngestor: (_, _) => ingest.future,
      ),
    );
    await tester.pump();

    final adding = editorKey.currentState!.insertFiles([
      XFile.fromData(Uint8List(0), name: 'photo.png'),
    ]);
    await tester.pump();

    expect(find.text('Adding image…'), findsOneWidget);

    ingest.complete(ImageBatch(images: [at(0)], rejections: const []));
    await tester.pump();
    await adding;
    await tester.pump();

    expect(find.text('Image added'), findsOneWidget);
    expect(find.byType(NoteImageView), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('shows a blurred local preview before preparation finishes', (
    tester,
  ) async {
    final editorKey = GlobalKey<NoteEditorState>();
    final finishing = Completer<ImageIngestResult>();
    StagedImage? staged;
    List<NoteAttachmentRef> reported = const [];
    await tester.pumpWidget(
      harness(
        'a note',
        attachments: const [],
        images: immediateStore,
        editorKey: editorKey,
        imageFinalizer: (image, _) {
          staged = image;
          return finishing.future;
        },
        onAttachmentsChanged: (attachments) => reported = attachments,
      ),
    );
    await tester.pump();

    late Future<void> adding;
    await tester.runAsync(() async {
      adding = editorKey.currentState!.insertFiles([
        XFile.fromData(
          pngOf(320, 180, seed: 9),
          name: 'instant.png',
          mimeType: 'image/png',
        ),
      ]);
      while (staged == null) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    });
    await tester.pump();

    expect(reported, hasLength(1));
    final preview = reported.single as NoteImageRef;
    expect(preview.isPreparing, isTrue);
    expect(preview.previewBytes, isNotEmpty);
    expect(find.byType(NoteImageView), findsOneWidget);
    expect(find.byKey(const ValueKey('image-preparing')), findsOneWidget);
    expect(
      tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
      isTrue,
    );

    final ready = staged!.ref.copyWith(isPreparing: false, previewBytes: null);
    finishing.complete(
      ImageIngestResult.ok(
        IngestedImage(
          ref: ready,
          originalBytes: staged!.source.length,
          kind: ImageKind.graphic,
          reencoded: false,
        ),
      ),
    );
    await tester.runAsync(() => adding);
    await tester.pump();

    expect((reported.single as NoteImageRef).isPreparing, isFalse);
    expect(find.byKey(const ValueKey('image-preparing')), findsNothing);
    expect(
      tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
      isFalse,
    );
  });

  testWidgets(
    'shows real upload percentage and clears the blur at completion',
    (tester) async {
      final progress = ValueNotifier<double?>(0.37);
      addTearDown(progress.dispose);
      final ref = at(0);
      await tester.pumpWidget(
        harness(
          anchor,
          attachments: [ref],
          images: immediateStore,
          uploadProgressFor: (_) => progress,
        ),
      );
      await tester.pump();

      expect(find.text('Uploading 37%'), findsOneWidget);
      expect(
        tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
        isTrue,
      );

      progress.value = 1;
      await tester.pump();
      expect(find.text('Uploading 100%'), findsOneWidget);
      expect(
        tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
        isFalse,
      );

      await tester.pumpWidget(
        harness(
          anchor,
          attachments: [ref.copyWith(attachmentId: 'uploaded')],
          images: immediateStore,
          uploadProgressFor: (_) => progress,
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('image-upload-percentage')),
        findsNothing,
      );
    },
  );

  NoteFileRef pdfAt(int offset, {String name = 'Q3 report.pdf'}) => NoteFileRef(
    offset: offset,
    hash: 'file-that-is-not-local',
    key: Uint8List(32),
    mime: 'application/pdf',
    bytes: 2400000,
    name: name,
  );

  testWidgets('a dropped document becomes a file chip on its own line', (
    tester,
  ) async {
    final editorKey = GlobalKey<NoteEditorState>();
    List<NoteAttachmentRef>? latest;
    await tester.pumpWidget(
      harness(
        'Taxes',
        attachments: const [],
        editorKey: editorKey,
        startAtEnd: true,
        onAttachmentsChanged: (refs) => latest = refs,
        fileIngestor: (files, _) async => FileBatch(
          files: [pdfAt(0, name: files.single.name)],
          rejections: const [],
        ),
      ),
    );
    await tester.pump();

    unawaited(
      editorKey.currentState!.insertDroppedMedia([
        // Drops arrive with a path; the name is read from it.
        XFile('/Users/someone/Desktop/Q3 report.pdf'),
      ]),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NoteFileChip), findsOneWidget);
    expect(find.text('Q3 report.pdf'), findsOneWidget);
    expect(find.text('2.3 MB'), findsOneWidget);
    expect(latest!.single, isA<NoteFileRef>());
    // After the writing, never beside it.
    expect(latest!.single.offset, greaterThan('Taxes'.length));
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a dropped folder is refused by name with what to do instead', (
    tester,
  ) async {
    final editorKey = GlobalKey<NoteEditorState>();
    await tester.pumpWidget(
      harness(
        'a note',
        attachments: const [],
        editorKey: editorKey,
        fileIngestor: (_, _) async => const FileBatch(
          files: [],
          rejections: [
            (name: 'Photos', reason: FileRejection.directory, bytes: 0),
          ],
        ),
      ),
    );
    await tester.pump();

    unawaited(
      editorKey.currentState!.insertDroppedMedia([
        XFile.fromData(Uint8List(0), name: 'Photos'),
      ]),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Photos is a folder'), findsOneWidget);
    expect(find.byType(NoteFileChip), findsNothing);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('removing a file chip takes it out of the note', (tester) async {
    List<NoteAttachmentRef>? latest;
    await tester.pumpWidget(
      harness(
        '$anchor\n',
        attachments: [pdfAt(0)],
        onAttachmentsChanged: (refs) => latest = refs,
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('remove-note-file')));
    await tester.pumpAndSettle();

    expect(find.byType(NoteFileChip), findsNothing);
    expect(latest, isEmpty);
  });

  group('NoteFileChip', () {
    Widget chip({
      required bool canOpen,
      required FileHandoff open,
      required FileHandoff save,
      NoteFileRef? ref,
    }) => MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: NoteFileChip(
          ref: ref ?? pdfAt(0),
          store: store,
          canOpen: canOpen,
          open: open,
          save: save,
        ),
      ),
    );

    testWidgets('opens on a desktop and saves on a phone', (tester) async {
      final calls = <String>[];
      Future<FileHandoffOutcome> record(String what) async {
        calls.add(what);
        return FileHandoffOutcome.done;
      }

      await tester.pumpWidget(
        chip(
          canOpen: true,
          open: (ref, {required store, fetch}) => record('open'),
          save: (ref, {required store, fetch}) => record('save'),
        ),
      );
      await tester.tap(find.byType(NoteFileChip));
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        chip(
          canOpen: false,
          open: (ref, {required store, fetch}) => record('open'),
          save: (ref, {required store, fetch}) => record('save'),
        ),
      );
      await tester.tap(find.byType(NoteFileChip));
      await tester.pumpAndSettle();

      expect(calls, ['open', 'save']);
    });

    testWidgets('a program is saved, never opened', (tester) async {
      final calls = <String>[];
      await tester.pumpWidget(
        chip(
          canOpen: true,
          ref: pdfAt(0, name: 'setup.exe'),
          open: (ref, {required store, fetch}) async {
            calls.add('open');
            return FileHandoffOutcome.done;
          },
          save: (ref, {required store, fetch}) async {
            calls.add('save');
            return FileHandoffOutcome.cancelled;
          },
        ),
      );
      await tester.tap(find.byType(NoteFileChip));
      await tester.pumpAndSettle();

      expect(calls, ['save']);
    });

    testWidgets('a failed download says so on the chip and can be retried', (
      tester,
    ) async {
      var attempts = 0;
      await tester.pumpWidget(
        chip(
          canOpen: true,
          open: (ref, {required store, fetch}) async {
            attempts++;
            return attempts == 1
                ? FileHandoffOutcome.notDownloaded
                : FileHandoffOutcome.done;
          },
          save: (ref, {required store, fetch}) async => FileHandoffOutcome.done,
        ),
      );
      await tester.tap(find.byType(NoteFileChip));
      await tester.pumpAndSettle();
      expect(find.textContaining("Couldn't download"), findsWidgets);

      await tester.pump(const Duration(seconds: 3));
      await tester.tap(find.byType(NoteFileChip));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text('2.3 MB'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  testWidgets('adding a video inserts a playable video block', (tester) async {
    var opened = 0;
    final editorKey = GlobalKey<NoteEditorState>();
    await tester.pumpWidget(
      harness(
        'a note',
        attachments: const [],
        editorKey: editorKey,
        videoAcquirer: () async {
          opened++;
          return [XFile.fromData(Uint8List(0), name: 'clip.mp4')];
        },
        videoIngestor: (_, _) async =>
            VideoBatch(videos: [videoAt(0)], rejections: const []),
      ),
    );
    await tester.pump();

    unawaited(editorKey.currentState!.pickAndInsertVideos());
    await tester.pumpAndSettle();

    expect(opened, 1);
    expect(find.byType(NoteVideoView), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a video from the camera window lands in the note where the '
      'caret was, as a playable video', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    VideoPlayerPlatform.instance = FakeVideoPlayerPlatform();
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final captures = Directory.systemTemp.createTempSync('kapy-camera-note-');
    addTearDown(() => captures.deleteSync(recursive: true));
    final camera = FakeDesktopCamera();
    final ingested = <XFile>[];
    final placed = <int>[];
    final editorKey = GlobalKey<NoteEditorState>();
    await tester.pumpWidget(
      harness(
        'Tile samples:',
        attachments: const [],
        editorKey: editorKey,
        startAtEnd: true,
        cameraAcquirer: (context) => showDesktopCamera(
          context,
          camera: camera,
          attachmentMaxBytes: freeAttachmentMaxBytes,
          chooseFiles: () async => const [],
          startInVideo: true,
          captureDirectory: () async => captures,
        ),
        videoIngestor: (files, _) async {
          ingested.addAll(files);
          return VideoBatch(videos: [videoAt(0)], rejections: const []);
        },
        onAttachmentsChanged: (refs) => placed
          ..clear()
          ..addAll([for (final ref in refs) ref.offset]),
      ),
    );
    await tester.pump();

    unawaited(editorKey.currentState!.openCameraAndInsert());
    await tester.pumpAndSettle();
    expect(camera.calls, ['open built-in video sound']);
    await tester.tap(find.byKey(const ValueKey('camera-shutter')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.byKey(const ValueKey('camera-shutter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('camera-use')));
    await tester.pumpAndSettle();

    expect(ingested.single.path, startsWith(captures.path));
    expect(ingested.single.path, endsWith('.mp4'));
    expect(find.byType(NoteVideoView), findsOneWidget);
    expect(placed, isNotEmpty);
    expect(placed.single, greaterThanOrEqualTo('Tile samples:'.length));
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a Pro-sized video rejection names the 100 MB ceiling', (
    tester,
  ) async {
    final editorKey = GlobalKey<NoteEditorState>();
    await tester.pumpWidget(
      harness(
        'a note',
        attachments: const [],
        editorKey: editorKey,
        videoAttachmentMaxBytes: () => proAttachmentMaxBytes,
        videoAcquirer: () async => [
          XFile.fromData(Uint8List(0), name: 'large.mp4'),
        ],
        videoIngestor: (_, _) async => const VideoBatch(
          videos: [],
          rejections: [
            (
              name: 'large.mp4',
              reason: VideoRejection.tooLarge,
              bytes: 300 * 1024 * 1024,
            ),
          ],
        ),
      ),
    );
    await tester.pump();

    unawaited(editorKey.currentState!.pickAndInsertVideos());
    await tester.pumpAndSettle();

    expect(
      find.text(
        'large.mp4 (300 MB) is too big to add. Videos can be up to 100 MB. '
        'Try a shorter clip.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a video sits in the note with a photo\'s corners, and one '
      'that is not here yet opens nothing when clicked', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await tester.pumpWidget(harness(anchor, attachments: [videoAt(0)]));
    await tester.pump();

    final clip = tester.widget<ClipRRect>(
      find
          .descendant(
            of: find.byType(NoteVideoView),
            matching: find.byType(ClipRRect),
          )
          .first,
    );
    expect(clip.borderRadius, BorderRadius.circular(10));

    await tester.tap(find.byType(NoteVideoView));
    await tester.pumpAndSettle();

    expect(find.byType(NoteVideoViewer), findsNothing);
  });

  group('the bar\'s attach button', () {
    var imagesIngested = <String>[];
    var videosIngested = <String>[];
    ImageBatchIngestor? imageIngestor;
    VideoBatchIngestor? videoIngestor;

    setUp(() {
      imagesIngested = [];
      videosIngested = [];
      imageIngestor = (files, _) async {
        imagesIngested = [for (final file in files) file.name];
        return ImageBatch(images: [at(0)], rejections: const []);
      };
      videoIngestor = (files, _) async {
        videosIngested = [for (final file in files) file.name];
        return VideoBatch(videos: [videoAt(0)], rejections: const []);
      };
    });

    Future<void> openAttach(
      WidgetTester tester, {
      MediaFileAcquirer? camera,
      MediaFileAcquirer? photos,
    }) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.pumpWidget(
        harness(
          'a note',
          attachments: const [],
          mediaAcquirer: photos,
          phoneCameraAcquirer: camera,
          imageIngestor: imageIngestor,
          videoIngestor: videoIngestor,
        ),
      );
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      tester.widget<NoteField>(noteField).focusNode.requestFocus();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('format-attach')));
      await tester.pumpAndSettle();
    }

    Future<void> choose(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    XFile file(String name) => XFile('/photos/$name');

    testWidgets('Camera opens the camera and puts a photo in the note', (
      tester,
    ) async {
      var opened = 0;
      await openAttach(
        tester,
        camera: (_) async {
          opened++;
          return [file('camera.jpg')];
        },
      );
      await choose(tester, 'attach-camera');

      expect(opened, 1);
      expect(imagesIngested, ['camera.jpg']);
      expect(videosIngested, isEmpty);
      expect(find.byKey(const ValueKey('phone-format-bar')), findsOneWidget);
      expect(find.byType(NoteImageView), findsOneWidget);
    });

    testWidgets('Camera puts a video it kept in the note', (tester) async {
      await openAttach(tester, camera: (_) async => [file('camera.mp4')]);
      await choose(tester, 'attach-camera');

      expect(videosIngested, ['camera.mp4']);
      expect(imagesIngested, isEmpty);
      expect(find.byType(NoteVideoView), findsOneWidget);
    });

    testWidgets('closing the camera leaves the note untouched', (tester) async {
      await openAttach(tester, camera: (_) async => const []);
      await choose(tester, 'attach-camera');

      expect(imagesIngested, isEmpty);
      expect(videosIngested, isEmpty);
      expect(find.byType(NoteImageView), findsNothing);
      expect(find.byType(NoteVideoView), findsNothing);
      expect(find.byKey(const ValueKey('phone-format-bar')), findsOneWidget);
    });

    testWidgets('Photos with photos and videos sends each its own way', (
      tester,
    ) async {
      var opened = 0;
      await openAttach(
        tester,
        photos: (_) async {
          opened++;
          return [file('one.jpg'), file('clip.mov'), file('two.heic')];
        },
      );
      await choose(tester, 'attach-photos');

      expect(opened, 1);
      expect(imagesIngested, ['one.jpg', 'two.heic']);
      expect(videosIngested, ['clip.mov']);
      expect(find.byType(NoteImageView), findsOneWidget);
      expect(find.byType(NoteVideoView), findsOneWidget);
    });

    testWidgets('Photos with only pictures does what Photo did', (
      tester,
    ) async {
      await openAttach(
        tester,
        photos: (_) async => [file('a.jpg'), file('b.png')],
      );
      await choose(tester, 'attach-photos');

      expect(imagesIngested, ['a.jpg', 'b.png']);
      expect(videosIngested, isEmpty);
      expect(find.byType(NoteImageView), findsOneWidget);
    });

    testWidgets('closing Photos leaves the note untouched', (tester) async {
      await openAttach(tester, photos: (_) async => const []);
      await choose(tester, 'attach-photos');

      expect(imagesIngested, isEmpty);
      expect(videosIngested, isEmpty);
      expect(find.byType(NoteImageView), findsNothing);
      expect(find.byType(NoteVideoView), findsNothing);
    });

    testWidgets('a video that is too large is refused by name, and the '
        'picture beside it still goes in', (tester) async {
      videoIngestor = (_, _) async => const VideoBatch(
        videos: [],
        rejections: [
          (
            name: 'big.mp4',
            reason: VideoRejection.tooLarge,
            bytes: 300 * 1024 * 1024,
          ),
        ],
      );
      await openAttach(
        tester,
        photos: (_) async => [file('one.jpg'), file('big.mp4')],
      );
      await choose(tester, 'attach-photos');

      expect(find.byType(NoteImageView), findsOneWidget);
      expect(find.byType(NoteVideoView), findsNothing);
      expect(
        find.text(
          'big.mp4 (300 MB) is too big to add. Videos can be up to 25 MB. Try '
          'a shorter clip.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a video that is too big is named beside the one that went '
        'in', (tester) async {
      videoIngestor = (_, _) async => VideoBatch(
        videos: [videoAt(0)],
        rejections: const [
          (
            name: 'big.mp4',
            reason: VideoRejection.tooLarge,
            bytes: 300 * 1024 * 1024,
          ),
        ],
      );
      await openAttach(
        tester,
        photos: (_) async => [file('clip.mov'), file('big.mp4')],
      );
      await choose(tester, 'attach-photos');

      expect(find.byType(NoteVideoView), findsOneWidget);
      expect(
        find.text(
          'Added 1 video. big.mp4 (300 MB) is too big to add. Videos can be '
          'up to 25 MB. Try a shorter clip.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('several videos that are too big are named together', (
      tester,
    ) async {
      const refused = (
        name: 'big.mp4',
        reason: VideoRejection.tooLarge,
        bytes: 300 * 1024 * 1024,
      );
      videoIngestor = (_, _) async => VideoBatch(
        videos: [videoAt(0)],
        rejections: const [
          refused,
          (name: 'huge.mov', reason: VideoRejection.tooLarge, bytes: 900),
          (name: 'vast.mov', reason: VideoRejection.tooLarge, bytes: 900),
        ],
      );
      await openAttach(
        tester,
        photos: (_) async => [file('clip.mov'), file('big.mp4')],
      );
      await choose(tester, 'attach-photos');

      expect(
        find.text(
          'Added 1 video. big.mp4 and 2 others are too big to add. Videos can '
          'be up to 25 MB. Try shorter clips.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('refusals for different reasons are not all called too '
        'big', (tester) async {
      videoIngestor = (_, _) async => VideoBatch(
        videos: [videoAt(0)],
        rejections: const [
          (
            name: 'big.mp4',
            reason: VideoRejection.tooLarge,
            bytes: 300 * 1024 * 1024,
          ),
          (name: 'odd.avi', reason: VideoRejection.unsupported, bytes: 0),
        ],
      );
      await openAttach(
        tester,
        photos: (_) async => [file('clip.mov'), file('big.mp4')],
      );
      await choose(tester, 'attach-photos');

      expect(
        find.text(
          'Added 1 video. big.mp4 (300 MB) is too big to add. Videos can be up '
          'to 25 MB. Try a shorter clip. 1 more could not be added.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a picture that cannot be read is refused by name', (
      tester,
    ) async {
      imageIngestor = (_, _) async => const ImageBatch(
        images: [],
        rejections: [(name: 'odd.jpg', reason: ImageRejection.unreadable)],
      );
      await openAttach(tester, photos: (_) async => [file('odd.jpg')]);
      await choose(tester, 'attach-photos');

      expect(find.byType(NoteImageView), findsNothing);
      expect(find.text('odd.jpg is not an image we can read'), findsOneWidget);
    });
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('Image on ${platform.name} goes straight to the library, with '
        'no camera question first', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final library = _OneLibrary();
      final previous = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = library;
      addTearDown(() => ImagePickerPlatform.instance = previous);
      final editorKey = GlobalKey<NoteEditorState>();
      var ingested = <String>[];
      await tester.pumpWidget(
        harness(
          'a note',
          attachments: const [],
          editorKey: editorKey,
          imageIngestor: (files, _) async {
            ingested = [for (final file in files) file.name];
            return ImageBatch(images: [at(0)], rejections: const []);
          },
        ),
      );
      await tester.pump();

      unawaited(editorKey.currentState!.pickAndInsertImages());
      await tester.pumpAndSettle();

      expect(library.asked, 1);
      expect(ingested, ['chosen.jpg']);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(CupertinoActionSheet), findsNothing);
      expect(find.byType(NoteImageView), findsOneWidget);
    });
  }

  for (final (what, pick) in <(String, Future<void> Function(NoteEditorState))>[
    ('photo', (editor) => editor.pickAndInsertImages()),
    ('photo or video', (editor) => editor.pickAndInsertMedia()),
    ('video', (editor) => editor.pickAndInsertVideos()),
  ]) {
    for (final fails in [true, false]) {
      testWidgets(
        fails
            ? 'choosing a $what that the library cannot hand over says so once '
                  'and adds nothing'
            : 'closing the library without choosing a $what says nothing',
        (tester) async {
          Future<List<XFile>> chosen() async =>
              fails ? throw StateError('the copy failed') : const <XFile>[];
          final editorKey = GlobalKey<NoteEditorState>();
          await tester.pumpWidget(
            harness(
              'a note',
              attachments: const [],
              editorKey: editorKey,
              imageAcquirer: (_) => chosen(),
              mediaAcquirer: (_) => chosen(),
              videoAcquirer: chosen,
              imageIngestor: (files, _) async => fail('nothing to ingest'),
              videoIngestor: (files, _) async => fail('nothing to ingest'),
            ),
          );
          await tester.pump();

          unawaited(pick(editorKey.currentState!));
          await tester.pumpAndSettle();

          expect(
            find.text(libraryFailedMessage(what)),
            fails ? findsOneWidget : findsNothing,
          );
          expect(find.byType(NoteImageView), findsNothing);
          await tester.pump(Toast.actionLifetime);
          await tester.pumpAndSettle();
        },
      );
    }
  }

  testWidgets('the image shortcut opens the same picker as the footer', (
    tester,
  ) async {
    var opened = 0;
    await tester.pumpWidget(
      harness(
        'a note',
        attachments: const [],
        startAtEnd: true,
        imageAcquirer: (_) async {
          opened++;
          return const [];
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(noteField);
    await tester.pump();

    await sendShortcut(
      tester,
      shortcutPrefs.bindingFor(ShortcutAction.insertImage)!,
    );
    await tester.pump();

    expect(opened, 1);
  });

  group('copying', () {
    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() {
        AppPlatform.debugTargetPlatformOverride = null;
        debugDefaultTargetPlatformOverride = null;
      });
    });

    Future<void> pressCopy(WidgetTester tester, FakeClipboard clipboard) async {
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'windows',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC, platform: 'windows');
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'windows',
      );
      await tester.runAsync(
        () => clipboard.waitForWrite().timeout(const Duration(seconds: 1)),
      );
      await tester.pump();
    }

    testWidgets(
      'single-clicking an image selects it and opens it full-screen',
      (tester) async {
        final ref = at(7);
        await tester.pumpWidget(
          harness(
            'before $anchor after',
            attachments: [ref],
            images: immediateStore,
          ),
        );
        await tester.pump();

        await tester.tap(find.byType(NoteImageView));
        await tester.pumpAndSettle();

        expect(find.byType(NoteImageViewer), findsOneWidget);
        expect(
          tester
              .state<NoteFieldState>(
                find.byType(NoteField, skipOffstage: false),
              )
              .widget
              .controller
              .value
              .selection,
          const TextSelection(baseOffset: 7, extentOffset: 8),
        );
        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets('a view-only image has a right-click Copy Image action', (
      tester,
    ) async {
      final clipboard = FakeClipboard();
      await tester.pumpWidget(
        harness(
          anchor,
          attachments: [at(0)],
          clipboard: clipboard,
          images: immediateStore,
          readOnly: true,
        ),
      );
      await tester.pump();

      await tester.tap(find.byType(NoteImageView), buttons: kSecondaryButton);
      await tester.pumpAndSettle();

      expect(find.text('Copy Image'), findsOneWidget);
      await tester.tap(find.text('Copy Image'));
      await tester.runAsync(
        () => clipboard.waitForWrite().timeout(const Duration(seconds: 1)),
      );
      expect(clipboard.writes.single.images, hasLength(1));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('right-clicking a selected image opens its menu at once', (
      tester,
    ) async {
      // The second right-click was the slow one. Selecting an image that is
      // already selected changes nothing, so nothing scheduled a frame, and
      // the post-frame callback that opens the menu waited for whatever came
      // next — in practice the caret's next blink.
      await tester.pumpWidget(
        harness(anchor, attachments: [at(0)], images: immediateStore),
      );
      await tester.pump();

      await tester.tap(find.byType(NoteImageView), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Open Image'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      // Settled: nothing is pending, so the next frame has to be asked for
      // rather than inherited from something already in flight.
      expect(SchedulerBinding.instance.hasScheduledFrame, isFalse);

      await tester.tap(find.byType(NoteImageView), buttons: kSecondaryButton);
      expect(
        SchedulerBinding.instance.hasScheduledFrame,
        isTrue,
        reason: 'without this the menu waits for an unrelated frame',
      );

      await tester.pumpAndSettle();
      expect(find.text('Open Image'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Ctrl-C preserves text and multiple images in document order', (
      tester,
    ) async {
      final body = 'before $anchor middle $anchor after';
      final clipboard = FakeClipboard();
      final editorKey = GlobalKey<NoteEditorState>();
      await tester.pumpWidget(
        harness(
          body,
          attachments: [at(7), at(16, which: 1)],
          clipboard: clipboard,
          images: immediateStore,
          editorKey: editorKey,
        ),
      );
      await tester.pump();
      editorKey.currentState!.focusAtEnd();
      final controller = tester.widget<NoteField>(noteField).controller;
      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: body.length,
      );
      await tester.pump();

      await pressCopy(tester, clipboard);

      final copied = clipboard.writes.single;
      expect(copied.body, body);
      expect(copied.images.map((image) => image.offset), [7, 16]);
      expect(copied.images.map((image) => BlobStore.hashOf(image.bytes)), [
        refs[0].hash,
        refs[1].hash,
      ]);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('right-click preserves and copies a mixed selection', (
      tester,
    ) async {
      final body = 'before $anchor after';
      final clipboard = FakeClipboard();
      final editorKey = GlobalKey<NoteEditorState>();
      await tester.pumpWidget(
        harness(
          body,
          attachments: [at(7)],
          clipboard: clipboard,
          images: immediateStore,
          editorKey: editorKey,
        ),
      );
      await tester.pump();
      editorKey.currentState!.focusAtEnd();
      final controller = tester.widget<NoteField>(noteField).controller;
      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: body.length,
      );
      await tester.pump();

      await tester.tap(find.byType(NoteImageView), buttons: kSecondaryButton);
      await tester.pumpAndSettle();

      expect(controller.selection.start, 0);
      expect(controller.selection.end, body.length);
      await tester.tap(find.text('Copy Image'));
      await tester.runAsync(
        () => clipboard.waitForWrite().timeout(const Duration(seconds: 1)),
      );
      expect(clipboard.writes.single.body, body);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('one click opens a desktop image after selecting it', (
      tester,
    ) async {
      await tester.pumpWidget(
        harness(anchor, attachments: [at(0)], images: immediateStore),
      );
      await tester.pump();

      await tester.tap(find.byType(NoteImageView));
      await tester.pumpAndSettle();

      expect(find.byType(NoteImageViewer), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('resizing', () {
    // A pointer, because the handle is a desktop affordance, and a tall
    // window so the 60%-of-viewport height cap never becomes the thing under
    // test instead of the width.
    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    });

    Future<void> pumpWide(WidgetTester tester, Widget child) async {
      tester.view.physicalSize = const Size(1100, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(child);
      await tester.pump();
    }

    testWidgets('a lone image is resizable; a tile in a row is not', (
      tester,
    ) async {
      await pumpWide(tester, harness(anchor, attachments: [at(0)]));
      expect(
        tester.widget<NoteImageView>(find.byType(NoteImageView)).resizable,
        isTrue,
      );

      await pumpWide(
        tester,
        harness('$anchor$anchor', attachments: [at(0), at(1, which: 1)]),
      );
      for (final tile in tester.widgetList<NoteImageView>(
        find.byType(NoteImageView),
      )) {
        expect(tile.resizable, isFalse);
      }
    });

    testWidgets('a stored width narrows the picture', (tester) async {
      await pumpWide(tester, harness(anchor, attachments: [at(0)]));
      final full = tester.getSize(find.byType(NoteImageView)).width;

      await pumpWide(
        tester,
        harness(anchor, attachments: [at(0).copyWith(widthFactor: 0.5)]),
      );
      final half = tester.getSize(find.byType(NoteImageView)).width;

      expect(half, closeTo(full / 2, 1));
    });

    testWidgets('dragging the handle resizes, and saves once at the end', (
      tester,
    ) async {
      final reported = <List<NoteAttachmentRef>>[];
      await pumpWide(
        tester,
        harness(
          anchor,
          attachments: [at(0)],
          onAttachmentsChanged: reported.add,
        ),
      );
      final before = tester.getSize(find.byType(NoteImageView)).width;

      // The handle only exists under a pointer, so the image has to be
      // hovered before it can be grabbed — the same order a hand does it in.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(NoteImageView)));
      await tester.pump();
      expect(find.byKey(const ValueKey('image-width-handle')), findsOneWidget);

      final image = tester.getRect(find.byType(NoteImageView));
      final grip = Offset(image.right - 9, image.center.dy);
      await mouse.moveTo(grip);
      await tester.pump();
      await mouse.down(grip);
      await tester.pump();
      await mouse.moveBy(const Offset(-120, 0));
      await tester.pump();

      final during = tester.getSize(find.byType(NoteImageView)).width;
      expect(during, lessThan(before - 100));
      // Nothing saved yet: a drag is one edit, not sixty.
      expect(reported, isEmpty);

      await mouse.up();
      await tester.pump();
      expect(reported, hasLength(1));
      expect((reported.single.single as NoteImageRef).widthFactor, lessThan(1));
    });
  });

  group('removing', () {
    testWidgets('the image has a one-click remove button', (tester) async {
      List<NoteAttachmentRef>? reported;
      final ref = at(0);
      await tester.pumpWidget(
        harness(
          anchor,
          attachments: [ref],
          startAtEnd: true,
          onAttachmentsChanged: (refs) => reported = refs,
        ),
      );
      await tester.pump();

      final remove = find.byKey(
        ValueKey('remove-image-${ref.hash}-${ref.offset}'),
      );
      expect(remove, findsOneWidget);
      await tester.tap(remove);
      await tester.pump();

      expect(reported, isEmpty);
      expect(find.byType(NoteImageView), findsNothing);
    });

    testWidgets('Ctrl-Z restores an image removed in one click', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() {
        AppPlatform.debugTargetPlatformOverride = null;
        debugDefaultTargetPlatformOverride = null;
      });
      final ref = at(0);
      List<NoteAttachmentRef>? reported;
      await tester.pumpWidget(
        harness(
          anchor,
          attachments: [ref],
          startAtEnd: true,
          onAttachmentsChanged: (refs) => reported = refs,
        ),
      );
      await tester.pump();
      // Let EditableText commit the initial value as the undo baseline.
      await tester.pump(const Duration(milliseconds: 600));

      await tester.tap(
        find.byKey(ValueKey('remove-image-${ref.hash}-${ref.offset}')),
      );
      await tester.pump();
      expect(find.byType(NoteImageView), findsNothing);
      final editable = tester.state<NoteFieldState>(noteField);
      expect(editable.widget.focusNode.hasFocus, isTrue);

      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'windows',
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ, platform: 'windows');
      await tester.pump();
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'windows',
      );
      await tester.pump();
      debugDefaultTargetPlatformOverride = null;

      expect(reported, hasLength(1));
      expect(reported!.single.hash, ref.hash);
      expect(find.byType(NoteImageView), findsOneWidget);
    });

    for (final target in [TargetPlatform.android, TargetPlatform.iOS]) {
      testWidgets(
        'leaves the caret with no handle after a picture is removed, on '
        '${target.name}',
        (tester) async {
          debugDefaultTargetPlatformOverride = target;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          final editorKey = GlobalKey<NoteEditorState>();
          await tester.pumpWidget(
            harness(
              'one\n$anchor\ntwo',
              attachments: [at(4)],
              editorKey: editorKey,
            ),
          );
          await tester.pump();
          expect(find.byType(NoteImageView), findsOneWidget);

          editorKey.currentState!.removeAttachment(4);
          await tester.pump();

          expect(find.byType(NoteImageView), findsNothing);
          final field = tester.state<NoteFieldState>(find.byType(NoteField));
          expect(field.handlesWanted, isFalse);
          expect(field.widget.focusNode.hasFocus, isTrue);
          debugDefaultTargetPlatformOverride = null;
        },
      );
    }

    testWidgets('removeAttachment deletes the right one of three', (
      tester,
    ) async {
      final editorKey = GlobalKey<NoteEditorState>();
      List<NoteAttachmentRef>? reported;
      await tester.pumpWidget(
        harness(
          '$anchor$anchor$anchor',
          attachments: [at(0), at(1, which: 1), at(2, which: 2)],
          editorKey: editorKey,
          onAttachmentsChanged: (refs) => reported = refs,
        ),
      );
      await tester.pump();

      // The middle one, with the caret nowhere near it: the offset is stated,
      // so a diff never gets the chance to guess wrong.
      editorKey.currentState!.removeAttachment(1);
      await tester.pump();

      expect(reported, hasLength(2));
      expect(reported!.map((r) => r.hash), [refs[0].hash, refs[2].hash]);
      expect(find.byType(NoteImageView), findsNWidgets(2));
    });
  });

  group('full-screen viewer', () {
    for (final target in [TargetPlatform.windows, TargetPlatform.android]) {
      testWidgets('tapping outside closes it on ${target.name}', (
        tester,
      ) async {
        AppPlatform.debugTargetPlatformOverride = target;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final size = target == TargetPlatform.android
            ? const Size(390, 844)
            : const Size(1100, 700);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => NoteImageViewer.open(
                    context,
                    ref: refs.first,
                    store: store,
                  ),
                  child: const Text('Open image'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open image'));
        await tester.pumpAndSettle();
        expect(find.byType(NoteImageViewer), findsOneWidget);
        final viewport = find.byType(InteractiveViewer);
        expect(tester.getTopLeft(viewport), Offset.zero);
        expect(tester.getSize(viewport), size);
        expect(
          find.ancestor(of: viewport, matching: find.byType(Padding)),
          findsNothing,
        );
        expect(
          find.ancestor(of: viewport, matching: find.byType(SafeArea)),
          findsNothing,
        );

        final outside = target == TargetPlatform.android
            ? const Offset(195, 100)
            : const Offset(40, 350);
        await tester.tapAt(outside);
        await tester.pumpAndSettle();

        expect(find.byType(NoteImageViewer), findsNothing);
      });
    }

    testWidgets('a phone held upright turns while it is open, and stands '
        'upright again as it closes', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      tester.view.display.size = const Size(1080, 2400);
      tester.view.display.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      addTearDown(tester.view.display.reset);
      final asked = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            asked.add(call.arguments);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => NoteImageViewer.open(
                  context,
                  ref: refs.first,
                  store: store,
                ),
                child: const Text('Open image'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open image'));
      await tester.pumpAndSettle();
      expect(asked.last, isEmpty);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(NoteImageViewer), findsNothing);
      expect(asked.last, ['DeviceOrientation.portraitUp']);
    });
  });

  group('undo restores the attachment, not just its character', () {
    // Driven by putting the exact prior text back through the text input,
    // rather than by sending ctrl/cmd-Z. Flutter's UndoHistory does not
    // record a programmatic `controller.value` change under `flutter test` —
    // verified with a bare focused TextField — so a keystroke here would
    // assert on the framework's test-mode behaviour instead of on ours.
    // Restoring the exact prior text is precisely what undo hands the
    // editor, and it is the condition `_restoreUndone` matches on.

    Future<void> restore(WidgetTester tester, String text) async {
      await tester.enterNote(text);
      await tester.pump();
    }

    testWidgets('a removed picture comes back with its hash', (tester) async {
      final editorKey = GlobalKey<NoteEditorState>();
      List<NoteAttachmentRef>? reported;
      await tester.pumpWidget(
        harness(
          'a$anchor b',
          attachments: [at(1)],
          editorKey: editorKey,
          onAttachmentsChanged: (refs) => reported = refs,
        ),
      );
      await tester.pump();

      editorKey.currentState!.removeAttachment(1);
      await tester.pump();
      expect(reported, isEmpty);

      await restore(tester, 'a$anchor b');
      expect(reported, hasLength(1));
      expect(reported!.single.hash, refs[0].hash);
      expect(reported!.single.offset, 1);
      expect(find.byType(NoteImageView), findsOneWidget);
    });

    testWidgets('an edit in between does not lose it', (tester) async {
      final editorKey = GlobalKey<NoteEditorState>();
      List<NoteAttachmentRef>? reported;
      await tester.pumpWidget(
        harness(
          'a$anchor b',
          attachments: [at(1)],
          editorKey: editorKey,
          onAttachmentsChanged: (refs) => reported = refs,
        ),
      );
      await tester.pump();

      editorKey.currentState!.removeAttachment(1);
      await tester.pump();
      await restore(tester, 'a b typed');
      expect(reported, isEmpty);

      await restore(tester, 'a$anchor b');
      expect(reported!.map((r) => r.hash), [refs[0].hash]);
    });

    testWidgets('two adjacent removals come back one step at a time', (
      tester,
    ) async {
      final editorKey = GlobalKey<NoteEditorState>();
      List<NoteAttachmentRef>? reported;
      await tester.pumpWidget(
        harness(
          '$anchor$anchor',
          attachments: [at(0), at(1, which: 1)],
          editorKey: editorKey,
          onAttachmentsChanged: (refs) => reported = refs,
        ),
      );
      await tester.pump();

      editorKey.currentState!.removeAttachment(1);
      await tester.pump();
      editorKey.currentState!.removeAttachment(0);
      await tester.pump();
      expect(reported, isEmpty);

      // Undo walks back through the states it passed, so the test does too.
      await restore(tester, anchor);
      expect(reported!.map((r) => r.hash), [refs[0].hash]);

      await restore(tester, '$anchor$anchor');
      expect(reported!.map((r) => r.hash), [refs[0].hash, refs[1].hash]);
      expect(reported!.map((r) => r.offset), [0, 1]);
    });

    testWidgets('removing it again after a restore is remembered again', (
      tester,
    ) async {
      // The redo half: the second removal arrives as an ordinary rebase drop
      // rather than through removeAttachment, and has to be recorded just the same
      // or the next undo restores nothing.
      final editorKey = GlobalKey<NoteEditorState>();
      List<NoteAttachmentRef>? reported;
      await tester.pumpWidget(
        harness(
          'a$anchor b',
          attachments: [at(1)],
          editorKey: editorKey,
          onAttachmentsChanged: (refs) => reported = refs,
        ),
      );
      await tester.pump();

      editorKey.currentState!.removeAttachment(1);
      await tester.pump();
      await restore(tester, 'a$anchor b');
      expect(reported, hasLength(1));

      await restore(tester, 'a b');
      expect(reported, isEmpty);

      await restore(tester, 'a$anchor b');
      expect(reported!.single.hash, refs[0].hash);
    });
    testWidgets('one edit that drops many pictures gives them all back', (
      tester,
    ) async {
      final editorKey = GlobalKey<NoteEditorState>();
      List<NoteAttachmentRef>? reported;
      const count = 30;
      final body = List.filled(count, anchor).join('\n');
      await tester.pumpWidget(
        harness(
          body,
          attachments: [
            for (var i = 0; i < count; i++) at(i * 2, which: i % refs.length),
          ],
          editorKey: editorKey,
          onAttachmentsChanged: (refs) => reported = refs,
        ),
      );
      await tester.pump();

      await restore(tester, 'gone');
      expect(reported, isEmpty);

      await restore(tester, body);
      expect(reported, hasLength(count));
      expect(reported!.map((ref) => ref.offset), [
        for (var i = 0; i < count; i++) i * 2,
      ]);
    });
  });

  group('copying out', () {
    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    });
    final windows = TargetPlatformVariant.only(TargetPlatform.windows);

    Future<void> pressWithControl(
      WidgetTester tester,
      LogicalKeyboardKey key,
    ) async {
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'windows',
      );
      await tester.sendKeyEvent(key, platform: 'windows');
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'windows',
      );
      await tester.pump();
    }

    Future<NoteClipboardFragment> copyWithKey(
      WidgetTester tester,
      FakeClipboard clipboard,
      LogicalKeyboardKey key,
    ) async {
      await pressWithControl(tester, key);
      await tester.runAsync(
        () => clipboard.waitForWrite().timeout(const Duration(seconds: 1)),
      );
      await tester.pump();
      return clipboard.writes.single;
    }

    Future<TextEditingController> select(
      WidgetTester tester,
      GlobalKey<NoteEditorState> editorKey,
      TextSelection selection,
    ) async {
      editorKey.currentState!.focusAtEnd();
      final controller = tester.widget<NoteField>(noteField).controller;
      controller.selection = selection;
      await tester.pump();
      return controller;
    }

    final pdf = Uint8List.fromList(utf8.encode('%PDF-1.4 a plan'));

    /// A PDF the note holds, its bytes in the store the tests copy from.
    Future<NoteFileRef> storedFile(int offset, {int? claimedBytes}) async =>
        NoteFileRef(
          offset: offset,
          hash: await immediateStore.put(pdf),
          key: Uint8List(32),
          mime: 'application/pdf',
          bytes: claimedBytes ?? pdf.length,
          name: 'plan.pdf',
        );

    testWidgets('Ctrl-C copies words alone with their styles', (tester) async {
      const body = '# Plan\nbuy **milk** today';
      final clipboard = FakeClipboard();
      final editorKey = GlobalKey<NoteEditorState>();
      await tester.pumpWidget(
        harness(
          body,
          attachments: const [],
          markdownEnabled: true,
          clipboard: clipboard,
          images: immediateStore,
          editorKey: editorKey,
        ),
      );
      await tester.pump();
      await select(
        tester,
        editorKey,
        const TextSelection(baseOffset: 0, extentOffset: 19),
      );

      final copied = await copyWithKey(
        tester,
        clipboard,
        LogicalKeyboardKey.keyC,
      );
      expect(copied.body, '# Plan\nbuy **milk**');
      expect(copied.markdown, isTrue);
      expect(copied.plainText, '# Plan\nbuy **milk**');
      expect(copied.html, '<h1>Plan</h1><p>buy <b>milk</b></p>');
    }, variant: windows);

    testWidgets(
      'without markdown, Ctrl-C copies words alone as the field does',
      (tester) async {
        final copiedText = <String?>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copiedText.add((call.arguments as Map)['text'] as String?);
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        final clipboard = FakeClipboard();
        final editorKey = GlobalKey<NoteEditorState>();
        await tester.pumpWidget(
          harness(
            'Plan\nbuy milk today',
            attachments: const [],
            formats: const [
              NoteFormatRange(start: 0, end: 4, format: NoteFormat.heading),
              NoteFormatRange(start: 9, end: 13, format: NoteFormat.bold),
            ],
            clipboard: clipboard,
            images: immediateStore,
            editorKey: editorKey,
          ),
        );
        await tester.pump();
        await select(
          tester,
          editorKey,
          const TextSelection(baseOffset: 0, extentOffset: 13),
        );

        await pressWithControl(tester, LogicalKeyboardKey.keyC);

        expect(copiedText, ['Plan\nbuy milk']);
        expect(clipboard.writes, isEmpty);
      },
      variant: windows,
    );

    testWidgets('a markdown note copies its markdown, a picture as a label', (
      tester,
    ) async {
      final body = '**Hi** $anchor';
      final clipboard = FakeClipboard();
      final editorKey = GlobalKey<NoteEditorState>();
      await tester.pumpWidget(
        harness(
          body,
          attachments: [at(7)],
          markdownEnabled: true,
          clipboard: clipboard,
          images: immediateStore,
          editorKey: editorKey,
        ),
      );
      await tester.pump();
      await select(
        tester,
        editorKey,
        TextSelection(baseOffset: 0, extentOffset: body.length),
      );

      final copied = await copyWithKey(
        tester,
        clipboard,
        LogicalKeyboardKey.keyC,
      );
      expect(copied.body, body);
      expect(copied.markdown, isTrue);
      expect(copied.plainText, '**Hi** ![image]');
      expect(copied.html, contains('<b>Hi</b>'));
      expect(
        copied.html,
        contains('<img data-kapynotes-image="0" src="data:image/png;base64,'),
      );
      await tester.pump(const Duration(seconds: 5));
    }, variant: windows);

    testWidgets('a file is copied with its bytes', (tester) async {
      final file = await storedFile(4);
      final body = 'see $anchor';
      final clipboard = FakeClipboard();
      final editorKey = GlobalKey<NoteEditorState>();
      await tester.pumpWidget(
        harness(
          body,
          attachments: [file],
          clipboard: clipboard,
          images: immediateStore,
          editorKey: editorKey,
        ),
      );
      await tester.pump();
      await select(
        tester,
        editorKey,
        TextSelection(baseOffset: 0, extentOffset: body.length),
      );

      final copied = await copyWithKey(
        tester,
        clipboard,
        LogicalKeyboardKey.keyC,
      );
      expect(copied.body, body);
      final carried = copied.attachments.single;
      expect(carried.ref.offset, 4);
      expect((carried.ref as NoteFileRef).name, 'plan.pdf');
      expect(carried.bytes, pdf);
      expect(find.text('Copied with attachments'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    }, variant: windows);

    testWidgets('past the caps, a file is copied as its label', (tester) async {
      final file = await storedFile(
        4,
        claimedBytes: maxClipboardFragmentBytes + 1,
      );
      final body = 'see $anchor';
      final clipboard = FakeClipboard();
      final editorKey = GlobalKey<NoteEditorState>();
      await tester.pumpWidget(
        harness(
          body,
          attachments: [file],
          clipboard: clipboard,
          images: immediateStore,
          editorKey: editorKey,
        ),
      );
      await tester.pump();
      await select(
        tester,
        editorKey,
        TextSelection(baseOffset: 0, extentOffset: body.length),
      );

      final copied = await copyWithKey(
        tester,
        clipboard,
        LogicalKeyboardKey.keyC,
      );
      expect(copied.body, 'see [Attachment]');
      expect(copied.attachments, isEmpty);
      expect(
        find.text(
          'Copied without its attachments, which are too large to copy at '
          'once',
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
    }, variant: windows);

    testWidgets('Ctrl-X cuts what it copied', (tester) async {
      const body = 'keep this';
      final clipboard = FakeClipboard();
      final editorKey = GlobalKey<NoteEditorState>();
      await tester.pumpWidget(
        harness(
          body,
          attachments: const [],
          markdownEnabled: true,
          clipboard: clipboard,
          images: immediateStore,
          editorKey: editorKey,
        ),
      );
      await tester.pump();
      final controller = await select(
        tester,
        editorKey,
        const TextSelection(baseOffset: 5, extentOffset: 9),
      );

      final copied = await copyWithKey(
        tester,
        clipboard,
        LogicalKeyboardKey.keyX,
      );
      expect(copied.body, 'this');
      expect(controller.text, 'keep ');
    }, variant: windows);

    testWidgets("a plain note's selection pastes back identical, in one step", (
      tester,
    ) async {
      final file = await storedFile(16);
      final picture = at(5).copyWith(widthFactor: 0.6);
      final body = 'Trip\n$anchor\nsee plan $anchor';
      final source = FakeClipboard();
      final sourceKey = GlobalKey<NoteEditorState>();
      await tester.pumpWidget(
        harness(
          body,
          attachments: [picture, file],
          formats: const [
            NoteFormatRange(start: 0, end: 4, format: NoteFormat.heading),
            NoteFormatRange(start: 11, end: 15, format: NoteFormat.bold),
          ],
          clipboard: source,
          images: immediateStore,
          editorKey: sourceKey,
        ),
      );
      await tester.pump();
      await select(
        tester,
        sourceKey,
        TextSelection(baseOffset: 0, extentOffset: body.length),
      );
      final copied = await copyWithKey(tester, source, LogicalKeyboardKey.keyC);
      await tester.pump(const Duration(seconds: 5));

      final targetKey = GlobalKey<NoteEditorState>();
      List<NoteAttachmentRef>? attachments;
      List<NoteFormatRange>? formats;
      await tester.pumpWidget(
        harness(
          'before ',
          attachments: const [],
          clipboard: FakeClipboard(kapy: copied.kapy),
          editorKey: targetKey,
          onAttachmentsChanged: (refs) => attachments = refs,
          onFormatsChanged: (ranges) => formats = ranges,
        ),
      );
      await tester.pump();
      targetKey.currentState!.focusAtEnd();
      await tester.pump();
      // Let EditableText commit the focused value as the undo baseline.
      await tester.pump(const Duration(milliseconds: 600));

      await tester.runAsync(
        () =>
            targetKey.currentState!.handlePaste(SelectionChangedCause.keyboard),
      );
      await tester.pump();
      final editable = tester.state<NoteFieldState>(noteField);
      expect(editable.widget.controller.value.text, 'before $body');
      expect(formats, const [
        NoteFormatRange(start: 7, end: 11, format: NoteFormat.heading),
        NoteFormatRange(start: 18, end: 22, format: NoteFormat.bold),
      ]);
      final [image, pasted] = attachments!;
      expect(image, isA<NoteImageRef>());
      expect(
        (
          image.offset,
          (image as NoteImageRef).width,
          image.height,
          image.widthFactor,
        ),
        (12, picture.width, picture.height, 0.6),
      );
      expect(pasted.offset, 23);
      expect(
        ((pasted as NoteFileRef).name, pasted.mime),
        ('plan.pdf', 'application/pdf'),
      );
      expect(await tester.runAsync(() => store.read(pasted.hash)), pdf);

      await tester.pump(const Duration(milliseconds: 600));
      await pressWithControl(tester, LogicalKeyboardKey.keyZ);
      expect(editable.widget.controller.value.text, 'before ');
      expect(attachments, isEmpty);
      await tester.pump(const Duration(seconds: 5));
    }, variant: windows);

    testWidgets(
      "a markdown note's selection pastes back as the same markdown",
      (tester) async {
        final body = [
          '# Plan',
          '',
          '- [ ] buy **milk**',
          '- [x] call *mom*',
          '',
          '| a | b |',
          '| --- | --: |',
          '| 1 | 2 |',
          '',
          '```js',
          'let x = 1;',
          '```',
          '',
          r'$x^2$ and [docs](https://example.com)',
          anchor,
          'the end',
        ].join('\n');
        final picture = body.indexOf(anchor);
        final selection = TextSelection(
          baseOffset: body.indexOf('- [ ]'),
          extentOffset: body.length,
        );
        final markdown = selection.textInside(body);
        final source = FakeClipboard();
        final sourceKey = GlobalKey<NoteEditorState>();
        await tester.pumpWidget(
          harness(
            body,
            attachments: [at(picture).copyWith(widthFactor: 0.6)],
            markdownEnabled: true,
            clipboard: source,
            images: immediateStore,
            editorKey: sourceKey,
          ),
        );
        await tester.pump();
        await select(tester, sourceKey, selection);
        final copied = await copyWithKey(
          tester,
          source,
          LogicalKeyboardKey.keyC,
        );
        expect(copied.body, markdown);
        expect(copied.plainText, markdown.replaceAll(anchor, '![image]'));
        await tester.pump(const Duration(seconds: 5));

        final targetKey = GlobalKey<NoteEditorState>();
        List<NoteAttachmentRef>? attachments;
        await tester.pumpWidget(
          harness(
            '',
            attachments: const [],
            markdownEnabled: true,
            clipboard: FakeClipboard(kapy: copied.kapy),
            editorKey: targetKey,
            onAttachmentsChanged: (refs) => attachments = refs,
          ),
        );
        await tester.pump();
        targetKey.currentState!.focusAtEnd();
        await tester.pump();
        await tester.runAsync(
          () => targetKey.currentState!.handlePaste(
            SelectionChangedCause.keyboard,
          ),
        );
        await tester.pump();
        expect(
          tester.state<NoteFieldState>(noteField).widget.controller.value.text,
          markdown,
        );
        final image = attachments!.single as NoteImageRef;
        expect(
          (image.offset, image.widthFactor),
          (picture - selection.start, 0.6),
        );
        await tester.pump(const Duration(seconds: 5));
      },
      variant: windows,
    );

    testWidgets('a copy from a markdown note is rewritten for a plain one', (
      tester,
    ) async {
      final copied = NoteClipboardFragment(
        body: '# Trip\n$anchor\n- **go**',
        markdown: true,
        images: [
          ClipboardFragmentImage(
            offset: 7,
            bytes: pngOf(40, 30, seed: 3),
            mime: 'image/png',
            width: 40,
            height: 30,
            widthFactor: 0.5,
          ),
        ],
      );
      final editorKey = GlobalKey<NoteEditorState>();
      List<NoteAttachmentRef>? attachments;
      List<NoteFormatRange>? formats;
      await tester.pumpWidget(
        harness(
          '',
          attachments: const [],
          clipboard: FakeClipboard(kapy: copied.kapy),
          editorKey: editorKey,
          onAttachmentsChanged: (refs) => attachments = refs,
          onFormatsChanged: (ranges) => formats = ranges,
        ),
      );
      await tester.pump();
      editorKey.currentState!.focusAtEnd();
      await tester.pump();

      await tester.runAsync(
        () =>
            editorKey.currentState!.handlePaste(SelectionChangedCause.keyboard),
      );
      await tester.pump();
      expect(
        tester.state<NoteFieldState>(noteField).widget.controller.value.text,
        'Trip\n\n$anchor\n\n• go',
      );
      expect(formats, const [
        NoteFormatRange(start: 0, end: 4, format: NoteFormat.heading),
        NoteFormatRange(start: 11, end: 13, format: NoteFormat.bold),
      ]);
      final image = attachments!.single as NoteImageRef;
      expect((image.offset, image.widthFactor), (6, 0.5));
      await tester.pump(const Duration(seconds: 5));
    }, variant: windows);

    testWidgets('a copy from a plain note is written as markdown', (
      tester,
    ) async {
      const copied = NoteClipboardFragment(
        body: 'Trip\n• go',
        markdown: false,
        images: [],
        formats: [
          NoteFormatRange(start: 0, end: 4, format: NoteFormat.heading),
        ],
      );
      final editorKey = GlobalKey<NoteEditorState>();
      await tester.pumpWidget(
        harness(
          '',
          attachments: const [],
          markdownEnabled: true,
          clipboard: FakeClipboard(kapy: copied.kapy),
          editorKey: editorKey,
        ),
      );
      await tester.pump();
      editorKey.currentState!.focusAtEnd();
      await tester.pump();

      await tester.runAsync(
        () =>
            editorKey.currentState!.handlePaste(SelectionChangedCause.keyboard),
      );
      await tester.pump();
      expect(
        tester.state<NoteFieldState>(noteField).widget.controller.value.text,
        '# Trip\n\n- go',
      );
    }, variant: windows);
  });

  testWidgets("the selection menu's Copy copies a markdown note's fragment", (
    tester,
  ) async {
    final clipboard = FakeClipboard();
    final editorKey = GlobalKey<NoteEditorState>();
    await tester.pumpWidget(
      harness(
        'Select this text',
        attachments: const [],
        markdownEnabled: true,
        clipboard: clipboard,
        images: immediateStore,
        editorKey: editorKey,
      ),
    );
    await tester.pumpAndSettle();
    // A tap first, as a person would make, so the field has its overlay.
    await tester.tap(noteField);
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    final controller = tester.widget<NoteField>(noteField).controller;
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 6);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    tester.state<NoteFieldState>(noteField).showToolbar();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('editor-context-action-Copy')));
    await tester.runAsync(
      () => clipboard.waitForWrite().timeout(const Duration(seconds: 1)),
    );
    expect(clipboard.writes.single.body, 'Select');
  });

  group('pasting', () {
    testWidgets('Paste plain text ignores a rich fragment and its image', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      const fragmentBody = 'text $anchor done';
      final fragment = NoteClipboardFragment(
        body: fragmentBody,
        images: [
          ClipboardFragmentImage(
            offset: fragmentBody.indexOf(anchor),
            bytes: pngOf(120, 90, seed: 6),
            mime: 'image/png',
            width: 120,
            height: 90,
            widthFactor: 0.6,
          ),
        ],
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        return switch (call.method) {
          'Clipboard.hasStrings' => <String, Object?>{'value': true},
          'Clipboard.getData' => <String, Object?>{'text': fragment.plainText},
          _ => null,
        };
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final editorKey = GlobalKey<NoteEditorState>();
      await tester.pumpWidget(
        harness(
          'before ',
          attachments: const [],
          clipboard: FakeClipboard(fragment: fragment),
          editorKey: editorKey,
        ),
      );
      await tester.tap(noteField);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      // A tap only places the caret; a second on it offers Paste (KAP-1049).
      await tester.tap(noteField);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      final editable = tester.state<NoteFieldState>(noteField);
      final beforePaste = editable.widget.controller.value;
      expect(beforePaste.selection.isCollapsed, isTrue);
      final expected = beforePaste.text.replaceRange(
        beforePaste.selection.start,
        beforePaste.selection.end,
        fragment.plainText,
      );

      await tester.tap(find.text('Paste plain text').hitTestable());
      await tester.pumpAndSettle();

      expect(editable.widget.controller.value.text, expected);
      expect(find.byType(NoteImageView), findsNothing);
    });

    testWidgets(
      'a copied mixed fragment pastes text and every image in place',
      (tester) async {
        final firstBytes = pngOf(120, 90, seed: 7);
        final secondBytes = pngOf(90, 120, seed: 8);
        final fragmentBody = 'text $anchor between $anchor done';
        final clipboard = FakeClipboard(
          fragment: NoteClipboardFragment(
            body: fragmentBody,
            images: [
              ClipboardFragmentImage(
                offset: fragmentBody.indexOf(anchor),
                bytes: firstBytes,
                mime: 'image/png',
                width: 120,
                height: 90,
                widthFactor: 0.6,
              ),
              ClipboardFragmentImage(
                offset: fragmentBody.lastIndexOf(anchor),
                bytes: secondBytes,
                mime: 'image/png',
                width: 90,
                height: 120,
                widthFactor: 1,
              ),
            ],
          ),
        );
        final editorKey = GlobalKey<NoteEditorState>();
        List<NoteAttachmentRef>? reported;
        await tester.pumpWidget(
          harness(
            'before ',
            attachments: const [],
            clipboard: clipboard,
            editorKey: editorKey,
            onAttachmentsChanged: (attachments) => reported = attachments,
          ),
        );
        await tester.pump();
        editorKey.currentState!.focusAtEnd();
        await tester.pump();

        await tester.runAsync(
          () => editorKey.currentState!.handlePaste(SelectionChangedCause.tap),
        );
        await tester.pump();

        final text = tester
            .state<NoteFieldState>(noteField)
            .widget
            .controller
            .value
            .text;
        expect(text, 'before $fragmentBody');
        expect(clipboard.reads, 0);
        expect(reported, hasLength(2));
        expect(reported!.map((ref) => ref.offset), [
          7 + fragmentBody.indexOf(anchor),
          7 + fragmentBody.lastIndexOf(anchor),
        ]);
        expect(find.byType(NoteImageView), findsNWidgets(2));
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets('an image on the clipboard is inserted', (tester) async {
      final editorKey = GlobalKey<NoteEditorState>();
      final clipboard = FakeClipboard(
        image: ClipboardImage(bytes: pngOf(120, 90, seed: 9), name: 'x.png'),
      );
      await tester.pumpWidget(
        harness(
          'before',
          attachments: const [],
          clipboard: clipboard,
          editorKey: editorKey,
        ),
      );
      await tester.pump();

      await tester.runAsync(
        () => editorKey.currentState!.handlePaste(SelectionChangedCause.tap),
      );
      await tester.pump();

      expect(clipboard.reads, 1);
      expect(find.byType(NoteImageView), findsOneWidget);
      final text = tester
          .state<NoteFieldState>(noteField)
          .widget
          .controller
          .value
          .text;
      expect(text, contains(anchor));
    });

    testWidgets('a rich paste comes in formatted, its picture in place', (
      tester,
    ) async {
      final png = pngOf(120, 90, seed: 10);
      final clipboard = FakeClipboard(
        snapshot: ClipboardSnapshot(
          text: 'Title\none\nafter',
          html:
              '<h1>Title</h1><ul><li><b>one</b></li></ul>'
              '<p><img src="data:image/png;base64,${base64.encode(png)}" '
              'width="120" height="90" alt="dot"></p><p>after</p>',
        ),
      );
      final editorKey = GlobalKey<NoteEditorState>();
      List<NoteAttachmentRef>? reported;
      await tester.pumpWidget(
        harness(
          '',
          attachments: const [],
          markdownEnabled: true,
          clipboard: clipboard,
          editorKey: editorKey,
          onAttachmentsChanged: (attachments) => reported = attachments,
        ),
      );
      await tester.pump();
      editorKey.currentState!.focusAtEnd();
      await tester.pump();

      await tester.runAsync(
        () => editorKey.currentState!.handlePaste(SelectionChangedCause.tap),
      );
      await tester.pump();

      final text = tester
          .state<NoteFieldState>(noteField)
          .widget
          .controller
          .value
          .text;
      expect(text, '# Title\n\n- **one**\n\n$anchor\n\nafter');
      expect(reported, hasLength(1));
      expect(reported!.single.offset, text.indexOf(anchor));
      expect(find.byType(NoteImageView), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('a web picture that cannot be fetched keeps its place', (
      tester,
    ) async {
      final clipboard = FakeClipboard(
        snapshot: const ClipboardSnapshot(
          text: 'Before\nAfter',
          html:
              '<p>Before</p><p><img src="https://example.com/photo.png" '
              'width="360" height="240" alt="photo"></p><p>After</p>',
        ),
      );
      final editorKey = GlobalKey<NoteEditorState>();
      List<NoteAttachmentRef>? reported;
      await tester.pumpWidget(
        harness(
          '',
          attachments: const [],
          markdownEnabled: true,
          clipboard: clipboard,
          editorKey: editorKey,
          onAttachmentsChanged: (attachments) => reported = attachments,
        ),
      );
      await tester.pump();
      editorKey.currentState!.focusAtEnd();
      await tester.pump();

      await tester.runAsync(
        () => HttpOverrides.runZoned(() async {
          await editorKey.currentState!.handlePaste(SelectionChangedCause.tap);
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }, createHttpClient: (_) => throw const SocketException('offline')),
      );
      await tester.pump();

      final text = tester
          .state<NoteFieldState>(noteField)
          .widget
          .controller
          .value
          .text;
      expect(text, 'Before\n\n$anchor\n\nAfter');
      final ref = reported!.single as NoteImageRef;
      expect(ref.offset, text.indexOf(anchor));
      expect(ref.src, 'https://example.com/photo.png');
      expect(ref.isPreparing, isFalse);
      // Nothing holds the note back: it syncs with the address.
      expect(ref.isUploaded, isTrue);
      expect(find.text("Couldn't load image from example.com"), findsOneWidget);
      expect(
        find.byKey(const ValueKey('retry-image-download')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('open-image-address')), findsOneWidget);
    });

    testWidgets('Retry fetches a picture that came in as its address', (
      tester,
    ) async {
      // A file stands in for the web, which the test binding answers with 400.
      final folder = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('kapy_retry_'),
      ))!;
      addTearDown(() => folder.delete(recursive: true));
      final file = File('${folder.path}/photo.png')
        ..writeAsBytesSync(pngOf(120, 90, seed: 11));
      final address = file.uri.toString();
      final arrived = NoteImageRef(
        offset: 0,
        hash: BlobStore.hashOf(Uint8List.fromList(utf8.encode(address))),
        key: Uint8List.fromList(List.generate(32, (i) => i)),
        mime: 'image/png',
        width: 360,
        height: 240,
        bytes: 0,
        src: address,
      );
      List<NoteAttachmentRef>? reported;
      await tester.pumpWidget(
        harness(
          anchor,
          attachments: [arrived],
          onAttachmentsChanged: (attachments) => reported = attachments,
        ),
      );
      await tester.pump();

      NoteImageRef? current() => reported?.single as NoteImageRef?;
      await tester.runAsync(() async {
        tester
            .widget<TonalButton>(
              find.byKey(const ValueKey('retry-image-download')),
            )
            .onPressed!();
        for (var i = 0; i < 200 && current()?.src != null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pump();

      final fetched = current()!;
      expect(fetched.src, isNull);
      expect(fetched.hash, isNot(arrived.hash));
      expect(fetched.key, arrived.key);
      expect(await tester.runAsync(() => store.has(fetched.hash)), isTrue);
      // An ordinary picture now, which sync uploads like any other.
      expect(fetched.attachmentId, isNull);
      expect(find.byKey(const ValueKey('retry-image-download')), findsNothing);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('an empty clipboard falls through to the text paste', (
      tester,
    ) async {
      final editorKey = GlobalKey<NoteEditorState>();
      final clipboard = FakeClipboard();
      await tester.pumpWidget(
        harness(
          'before',
          attachments: const [],
          clipboard: clipboard,
          editorKey: editorKey,
        ),
      );
      await tester.pump();

      await tester.runAsync(
        () => editorKey.currentState!.handlePaste(SelectionChangedCause.tap),
      );
      await tester.pump();

      expect(clipboard.reads, 1);
      expect(find.byType(NoteImageView), findsNothing);
      // The note is untouched: nothing was on the clipboard to paste.
      final text = tester
          .state<NoteFieldState>(noteField)
          .widget
          .controller
          .value
          .text;
      expect(text, 'before');
    });

    testWidgets('auto-paste captures dictated text before it is restored', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      var clipboardText = 'dictated words';
      var textReads = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            textReads++;
            return <String, Object?>{'text': clipboardText};
          }
          if (call.method == 'Clipboard.hasStrings') {
            return <String, Object?>{'value': clipboardText.isNotEmpty};
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      final editorKey = GlobalKey<NoteEditorState>();
      final clipboard = FakeClipboard(
        // Dictation tools restore the previous clipboard as soon as the
        // receiving app has read their promised text. Image inspection must
        // not postpone Kapy Notes' one chance to capture that text.
        onReadImage: () => clipboardText = 'previous clipboard',
      );
      await tester.pumpWidget(
        harness(
          'before ',
          attachments: const [],
          clipboard: clipboard,
          editorKey: editorKey,
        ),
      );
      await tester.pump();
      editorKey.currentState!.focusAtEnd();
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;

      expect(textReads, 1);
      expect(clipboard.reads, 1);
      final text = tester
          .state<NoteFieldState>(noteField)
          .widget
          .controller
          .value
          .text;
      expect(text, 'before dictated words');
    });

    testWidgets('a dictated transcript outranks the clipboard it replaced', (
      tester,
    ) async {
      // What a dictation app does: hold the transcript only long enough for its
      // Cmd+V to land, then put back the picture that was on the clipboard
      // before. The bitmap read arrives after that swap, so it describes the
      // older clipboard and must not outrank what the person just said.
      var clipboardText = 'dictated words';
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            return <String, Object?>{'text': clipboardText};
          }
          if (call.method == 'Clipboard.hasStrings') {
            return <String, Object?>{'value': clipboardText.isNotEmpty};
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      final editorKey = GlobalKey<NoteEditorState>();
      List<NoteAttachmentRef>? reported;
      final clipboard = FakeClipboard(
        image: ClipboardImage(bytes: pngOf(120, 90, seed: 4), name: 'old.png'),
        onReadImage: () => clipboardText = 'previous clipboard',
      );
      await tester.pumpWidget(
        harness(
          'before ',
          attachments: const [],
          clipboard: clipboard,
          editorKey: editorKey,
          onAttachmentsChanged: (refs) => reported = refs,
        ),
      );
      await tester.pump();

      await tester.runAsync(
        () => editorKey.currentState!.handlePaste(SelectionChangedCause.tap),
      );
      await tester.pump();

      final text = tester
          .state<NoteFieldState>(noteField)
          .widget
          .controller
          .value
          .text;
      expect(text, 'before dictated words');
      expect(find.byType(NoteImageView), findsNothing);
      expect(reported, anyOf(isNull, isEmpty));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('auto-paste survives an accessibility focus round trip', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      late TextEditingController controller;
      var textReads = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            textReads++;
            // Dictation apps explicitly refocus the AXTextArea immediately
            // before synthesizing Cmd+V. Flutter can briefly clear the
            // selection while that accessibility focus reaches EditableText.
            controller.selection = const TextSelection.collapsed(offset: -1);
            return <String, Object?>{'text': 'dictated words'};
          }
          if (call.method == 'Clipboard.hasStrings') {
            return <String, Object?>{'value': true};
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      final editorKey = GlobalKey<NoteEditorState>();
      final clipboard = FakeClipboard();
      await tester.pumpWidget(
        harness(
          'before after',
          attachments: const [],
          clipboard: clipboard,
          editorKey: editorKey,
        ),
      );
      await tester.pump();
      controller = tester.widget<NoteField>(noteField).controller;
      editorKey.currentState!.focusAtEnd();
      await tester.pump();
      controller.selection = const TextSelection.collapsed(offset: 7);
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;

      expect(textReads, 1);
      expect(clipboard.reads, 1);
      expect(controller.text, 'before dictated wordsafter');
      expect(controller.selection, const TextSelection.collapsed(offset: 21));
    });
  });
}

/// A phone's photo library that hands back one picture.
class _OneLibrary extends ImagePickerPlatform with MockPlatformInterfaceMixin {
  int asked = 0;

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async {
    asked++;
    return [XFile('/library/chosen.jpg')];
  }
}
