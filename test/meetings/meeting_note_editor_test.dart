import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/meetings/meeting_block.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'meeting-note-editor-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const _p = NoteAttachmentRef.placeholder;

NoteMeetingRef _meeting({int offset = 0, MeetingOutline? outline}) =>
    NoteMeetingRef(
      offset: offset,
      hash: 'meeting-20270108T101500-a9ee088e',
      key: Uint8List(32),
      startedAt: DateTime(2027, 1, 8, 10, 15).millisecondsSinceEpoch,
      durationMs: 42 * 60000,
      stage: MeetingNoteStage.done,
      device: 'Sanjay’s MacBook Air',
      outline: outline,
    );

final _outline = MeetingOutline(
  engine: 'cloud',
  at: 1,
  summary: 'Launch moves a week, to Fri 22 Jan. The price stays as it is.',
  todos: const [MeetingTodo('Confirm the launch date', who: 'Priya')],
  timeline: const [MeetingMoment(0, 'Where the launch stands')],
);

void main() {
  late CalcEngine engine;
  late BlobStore store;
  late ShortcutPrefs shortcuts;

  setUpAll(() async {
    await loadTestFonts();
    engine = CalcEngine();
    store = BlobStore(
      directory: await Directory.systemTemp.createTemp('kapy-meeting-note'),
    );
    shortcuts = ShortcutPrefs(_MemoryStore())..load();
  });
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  Future<GlobalKey<NoteEditorState>> pump(
    WidgetTester tester, {
    required String body,
    required List<NoteAttachmentRef> attachments,
    double scale = 1,
    void Function(String body, List<NoteAttachmentRef> attachments)? changed,
    List<int?>? opened,
    bool readOnly = false,
    bool Function(String noteId, String taskId)? taskIn,
  }) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(1800, 3200);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final key = GlobalKey<NoteEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: MeetingNoteScope(
            openTranscript: (_, _, {atMs}) => opened?.add(atMs),
            addTodos: (_, _, _) async {},
            taskIn: taskIn,
            thisDevice: () => 'Sanjay’s MacBook Air',
            child: NoteEditor(
              key: key,
              noteId: 'meeting',
              readOnly: readOnly,
              initialBody: body,
              initialAttachments: attachments,
              images: store,
              engine: engine,
              highlighter: Highlighter(engine.registry),
              resultsVisible: true,
              writingFont: WritingFont.handwritten,
              shortcuts: shortcuts,
              onDocumentChanged: (body, _, attachments, _) =>
                  changed?.call(body, attachments),
              onSettingsPressed: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return key;
  }

  const body = 'Weekly design sync\n$_p\nMy own notes';

  testWidgets('the meeting sits under the title, above what was written', (
    tester,
  ) async {
    final opened = <int?>[];
    await pump(
      tester,
      body: body,
      attachments: [_meeting(offset: 19, outline: _outline)],
      opened: opened,
    );
    final block = tester.getRect(find.byType(MeetingBlock));
    final title = tester.getRect(find.text('Summary'));
    expect(title.top, greaterThanOrEqualTo(block.top));
    expect(block.height, greaterThan(100));

    await tester.tap(find.text('Recording · 42 min'));
    await tester.tap(find.text('Where the launch stands'));
    expect(opened, [null, 0]);
  });

  testWidgets('its words grow once with the text', (tester) async {
    double summary() => tester.getRect(find.text('Summary')).height;
    await pump(
      tester,
      body: body,
      attachments: [_meeting(offset: 19, outline: _outline)],
    );
    final plain = summary();
    await pump(
      tester,
      body: body,
      attachments: [_meeting(offset: 19, outline: _outline)],
      scale: 1.3,
    );
    expect(summary() / plain, moreOrLessEquals(1.3, epsilon: 0.05));
  });

  testWidgets('a recording kept while the note is open goes in under the '
      'title', (tester) async {
    String? saved;
    List<NoteAttachmentRef>? refs;
    final key = await pump(
      tester,
      body: 'Call\nnotes so far',
      attachments: const [],
      changed: (body, attachments) {
        saved = body;
        refs = attachments;
      },
    );
    final editor = key.currentState!;
    editor.insertMeeting(_meeting());
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(saved, 'Call\n$_p\nnotes so far');
    expect(refs!.single, isA<NoteMeetingRef>());
    expect(refs!.single.offset, 5);
    expect(find.byType(MeetingBlock), findsOneWidget);
  });

  group('to-dos added as lines of the note', () {
    final added = MeetingOutline(
      engine: 'cloud',
      at: 1,
      summary: 'Launch moves a week.',
      todos: const [
        MeetingTodo('Confirm the launch date', who: 'Priya', task: 't1'),
        MeetingTodo('Redo the store pictures', task: 't2'),
        MeetingTodo('Send the screenshots', who: 'You'),
      ],
    );
    Finder inBlock(String text) => find.descendant(
      of: find.byType(MeetingBlock),
      matching: find.text(text),
    );

    for (final readOnly in [false, true]) {
      testWidgets('one whose line is in the note leaves the block, one '
          'added elsewhere stays with In Tasks${readOnly ? ', in a note '
                    'this person can’t change, with no Add' : ''}', (
        tester,
      ) async {
        const body =
            'Weekly design sync\n$_p\n☐ Priya: Confirm the launch date';
        await pump(
          tester,
          body: body,
          attachments: [_meeting(offset: 19, outline: added)],
          readOnly: readOnly,
        );
        expect(inBlock('Confirm the launch date'), findsNothing);
        expect(inBlock('Redo the store pictures'), findsOneWidget);
        expect(find.byTooltip('In Tasks'), findsOneWidget);
        expect(inBlock('Send the screenshots'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('meeting-add-todos')),
          readOnly ? findsNothing : findsOneWidget,
        );
        final palette = tester.element(find.byType(MeetingBlock)).palette;
        final width = tester.getSize(find.byType(MeetingBlock)).width;
        expect(
          tester.getSize(find.byType(MeetingBlock)).height,
          MeetingBlock.heightOf(
            _meeting(offset: 19, outline: added),
            width,
            palette,
            apart: const {0},
          ),
          reason: 'the room reserved is the room drawn',
        );
      });
    }

    testWidgets('a line whose words were changed still holds its to-do', (
      tester,
    ) async {
      await pump(
        tester,
        body: 'Weekly design sync\n$_p\n☐ Confirm the date with Priya',
        attachments: [_meeting(offset: 19, outline: added)],
        taskIn: (noteId, task) => noteId == 'meeting' && task == 't1',
      );
      expect(inBlock('Confirm the launch date'), findsNothing);
      expect(inBlock('Redo the store pictures'), findsOneWidget);
    });

    testWidgets('a line deleted gives the row back to the block', (
      tester,
    ) async {
      final key = await pump(
        tester,
        body: 'Weekly design sync\n$_p\n☐ Priya: Confirm the launch date',
        attachments: [_meeting(offset: 19, outline: added)],
      );
      final field = tester.widget<NoteField>(find.byType(NoteField));
      field.controller.text = 'Weekly design sync\n$_p\n';
      await tester.pumpAndSettle();
      expect(key.currentState, isNotNull);
      expect(inBlock('Confirm the launch date'), findsOneWidget);
      expect(
        find.byTooltip('In Tasks'),
        findsNWidgets(2),
        reason: 'still marked added, as the meeting has it',
      );
    });
  });
}
