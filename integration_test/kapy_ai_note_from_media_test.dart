// Kapy AI making a note from a picture sent with "remind me to call this
// client", in the whole app on the desktop: a real Kapy AI and its
// attachments, over a server stubbed in the test that answers with the
// note's title, task, date and details.
//
//   flutter test integration_test/kapy_ai_note_from_media_test.dart -d linux
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/kapy_ai_note_from_media_test.dart -d linux
//
// It attaches a business card drawn by the test, asks, checks the card names
// the note and its task with its time and Remind me, and that the task has
// that time in the task list, then opens the task and checks the note: the
// picture on top, the task under it and the details below, shown at the
// washed task and then from the note's title. Screenshots go to
// build/screenshots for a person to look at.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/kapy_attachment.dart';
import 'package:kapy_notes/ai/task_note.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/ai/ai_fakes.dart';
import 'rates_support.dart';
import 'screenshot.dart';

final _usage = {
  'used': 88,
  'limit': 500,
  'remaining': 412,
  'resetsAt': DateTime.utc(2027).toIso8601String(),
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<void> wait(int milliseconds) =>
      Future<void>.delayed(Duration(milliseconds: milliseconds));

  testWidgets('a picture and "remind me" make a note with its task', (
    tester,
  ) async {
    kapyAiAvailable = true;
    final temp = await Directory.systemTemp.createTemp('kapy-note-media');
    addTearDown(() => temp.delete(recursive: true));

    final store = MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(
      store,
      blobs: BlobStore(directory: Directory('${temp.path}/blobs')),
    );
    final tags = TagStore(store);
    final prefs = LayoutPrefs(store)..load();
    prefs.appearance = AppearanceMode.dark;
    final tasks = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
    );
    await notes.load();
    await tasks.load();
    await tags.load();
    final today = DateTime.now();
    final due = DateTime(today.year, today.month, today.day + 14);
    final asked = <Map<String, Object?>>[];
    final ai = KapyAiController(
      store: store,
      notes: notes,
      device: FakeDeviceModel(),
      billing: await billingOn(pro: true),
      token: () => 'session-token',
      markdownNote: () => false,
      library: McpLibrary(
        notes: notes,
        engine: CalcEngine.new,
        canCreate: () => true,
      ),
      attachments: KapyAttachmentStore(
        blobs: BlobStore(directory: Directory('${temp.path}/ai-attachments')),
      ),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/ai/usage')) {
          return http.Response(jsonEncode(_usage), 200);
        }
        asked.add(jsonDecode(request.body) as Map<String, Object?>);
        return http.Response(
          jsonEncode({
            'reply': 'Made a note for Rahul with a task to call him.',
            'changes': <Object?>[],
            'newNote': null,
            'actions': [
              {
                'do': taskNoteAction,
                'input': jsonEncode({
                  'title': 'Rahul Sharma, Acme Corp',
                  'task': 'Call Rahul Sharma',
                  'when': {
                    'words': 'in two weeks',
                    'date':
                        '${due.year}-${'${due.month}'.padLeft(2, '0')}-'
                        '${'${due.day}'.padLeft(2, '0')}',
                    'time': null,
                  },
                  'details': [
                    {'label': 'Phone', 'value': '+91 98200 12345'},
                    {'label': 'Email', 'value': 'rahul@acme.example'},
                  ],
                }),
              },
            ],
            'usage': _usage,
            'credits': 2,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
      secrets: InMemorySecureStore(),
      codex: FakeLocalTool(KapyAccountKind.codex),
      claudeCode: FakeLocalTool(KapyAccountKind.claudeCode),
      apiBaseUrl: Uri.parse('https://api.test/'),
    );
    addTearDown(ai.dispose);

    // A window wide enough for the sparkle in the row over an empty day,
    // inside the runner's screen; below about 640 it waits in More.
    if (AppPlatform.isDesktop) {
      await windowManager.ensureInitialized();
      await windowManager.setBounds(
        const ui.Offset(8, 36) & const ui.Size(1000, 660),
      );
    }
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        tags: tags,
        tasks: tasks,
        kapyAi: ai,
      ),
    );
    await wait(1200);
    await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
    await wait(800);

    final cardFile = File('${temp.path}/card.png')
      ..writeAsBytesSync(await _businessCard());
    final card = (await ai.attachFiles([XFile(cardFile.path)])).attached.single;
    final asking = ai.ask(
      'Remind me to call this client in two weeks',
      attached: [card],
    );
    await wait(300);
    if (ai.pending is KapyCloudConsent) unawaited(ai.proceed());
    await asking;
    for (var i = 0; i < 40 && ai.answering; i++) {
      await wait(250);
    }
    await wait(1200);

    expect(asked.single['actions'], isNotEmpty);
    final answer = ai.current!.messages.last;
    final act = answer.act!;
    expect(act.status, KapyActStatus.applied);
    final noteId = act.taskNoteId!;
    final note = notes.byId(noteId)!;
    expect(note.attachments.single, isA<NoteImageRef>());
    final lines = note.body.split('\n');
    expect(lines[0], 'Rahul Sharma, Acme Corp');
    expect(lines[1], NoteAttachmentRef.placeholder);
    expect(lines[2], '☐ Call Rahul Sharma');
    expect(lines.sublist(3), [
      'Phone: +91 98200 12345',
      'Email: rahul@acme.example',
    ]);
    expect(act.task!.reminds, isTrue);
    await tasks.reconcileNow();
    expect(
      tasks.index.entries.singleWhere((entry) => entry.noteId == noteId).time.v,
      TaskTime(due, taskNoteMorning, alert: true),
    );
    final taskRow = find.byKey(ValueKey('kapy-ai-new-task-$noteId'));
    expect(taskRow, findsOneWidget);
    expect(
      find.text(
        'Task: Call Rahul Sharma · ${act.task!.when!.label} · with a reminder',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await screenshot('kapy-ai-note-from-media-card');

    await tester.tap(taskRow);
    await wait(1500);
    final field = find.byType(NoteField);
    expect(field, findsOneWidget);
    expect(
      tester.widget<NoteField>(field).controller.text,
      startsWith(note.body),
    );
    expect(notes.byId(noteId)!.body, note.body);
    expect(tester.takeException(), isNull);
    await screenshot('kapy-ai-note-from-media-note');

    for (final state in tester.stateList<ScrollableState>(
      find.byType(Scrollable),
    )) {
      if (state.position.pixels > 0) state.position.jumpTo(0);
    }
    await wait(600);
    await screenshot('kapy-ai-note-from-media-note-top');
    await wait(1000);
  });
}

/// A business card as a picture, drawn here so the test needs no file from
/// the repository on a device.
Future<Uint8List> _businessCard() async {
  const size = ui.Size(700, 400);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..drawRect(
      ui.Offset.zero & size,
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
  var top = 50.0;
  for (final (text, fontSize) in [
    ('Rahul Sharma', 40.0),
    ('Sales Manager, Acme Corp', 24.0),
    ('+91 98200 12345', 24.0),
    ('rahul@acme.example', 24.0),
  ]) {
    final paragraph =
        (ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: fontSize))
              ..pushStyle(ui.TextStyle(color: const ui.Color(0xFF1F2937)))
              ..addText(text))
            .build()
          ..layout(const ui.ParagraphConstraints(width: 600));
    canvas.drawParagraph(paragraph, ui.Offset(40, top));
    top += paragraph.height + 24;
  }
  final image = await recorder.endRecording().toImage(
    size.width.toInt(),
    size.height.toInt(),
  );
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}
