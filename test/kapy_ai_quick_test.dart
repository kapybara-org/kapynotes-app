import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_attach.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_conversation.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_page.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_quick.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// Kapy AI's quick options for what is attached (KAP-980): which options
/// each kind gets, what each one does in the panel, the phone's sheet and
/// the phone's page, Add to a note's picker, and a share while Kapy AI is
/// off.

KapyAttachment _file(String name, KapyAttachmentKind kind, String fill) =>
    KapyAttachment(
      kind: kind,
      hash: fill * 64,
      name: name,
      mime: switch (kind) {
        KapyAttachmentKind.picture => 'image/jpeg',
        KapyAttachmentKind.video => 'video/mp4',
        KapyAttachmentKind.audio => 'audio/mp4',
        KapyAttachmentKind.file => 'application/pdf',
      },
      bytes: 10,
    );

final _photo = _file('IMG_2041.jpg', KapyAttachmentKind.picture, 'a');
final _photo2 = _file('IMG_2042.jpg', KapyAttachmentKind.picture, 'b');
final _video = _file('Standup.mp4', KapyAttachmentKind.video, 'c');
final _audio = _file('Voice 003.m4a', KapyAttachmentKind.audio, 'd');
final _pdf = _file('Lease.pdf', KapyAttachmentKind.file, 'e');

const _attach = ValueKey('kapy-ai-attach');
const _send = ValueKey('kapy-ai-send');
const _field = ValueKey('kapy-ai-field');
const _quick = ValueKey('kapy-ai-quick');

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

List<String> _labels(List<KapyAttachment> files, {bool notes = true}) => [
  for (final option in kapyQuickOptions(files, notes: notes)) option.label,
];

Note _note(
  String id,
  String title, {
  required DateTime at,
  DateTime? created,
}) => Note(
  id: id,
  body: '$title\nSome words',
  createdAt: created ?? at,
  updatedAt: at,
);

final _now = DateTime(2026, 12, 25, 16, 40);

KapyNoteSource _source({
  List<Note> today = const [],
  List<Note> latest = const [],
}) => (
  today: today,
  latest: latest,
  search: (query) => [
    for (final note in [...today, ...latest])
      if (note.title.toLowerCase().contains(query.toLowerCase())) note,
  ],
  now: _now,
);

/// A note picker's note option in the composer, Add to a note's and New
/// note's every call written down, and what each answers.
class _ToNote {
  final List<({List<KapyAttachment> files, bool newNote})> calls = [];
  final List<String> undone = [];
  bool undoWorks = true;
  KapyFilesPut? answer;

  Future<KapyFilesPut?> call(
    BuildContext context,
    List<KapyAttachment> files, {
    required bool newNote,
  }) async {
    calls.add((files: files, newNote: newNote));
    if (answer == null) return null;
    final put = answer!;
    return KapyFilesPut(
      noteId: put.noteId,
      title: put.title,
      made: newNote,
      undo: () {
        undone.add(put.noteId);
        return undoWorks;
      },
    );
  }
}

Future<(FakeKapyAi, KapyAiPanelController, _ToNote, List<String>)> _pumpPanel(
  WidgetTester tester, {
  FakeKapyAi? kapyAi,
  bool notes = true,
  bool dark = false,
  bool inSheet = false,
  Size size = const Size(1000, 800),
  double width = 380,
  double textScale = 1,
}) async {
  AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
  addTearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    debugKapyAttachPicker = null;
  });
  addTearDown(tester.view.reset);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  final ai =
      kapyAi ??
      (FakeKapyAi(
        pro: true,
        usage: CloudUsage(
          remaining: 412,
          limit: 500,
          resetsAt: DateTime(2026, 12),
        ),
      )..set(model: KapyModel.cloud));
  final controller = KapyAiPanelController()..open();
  addTearDown(controller.dispose);
  final toNote = _ToNote()
    ..answer = KapyFilesPut(
      noteId: 'n1',
      title: 'Groceries',
      made: false,
      undo: () => true,
    );
  final opened = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? KapyTheme.dark() : KapyTheme.light(),
      debugShowCheckedModeBanner: false,
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: SizedBox(
              width: width,
              height: size.height - 100,
              child: KapyAiPanel(
                kapyAi: ai,
                controller: controller,
                inSheet: inSheet,
                noteOf: (id) => (title: 'Note $id', archived: false),
                onOpenNote: opened.add,
                onManageAccounts: () {},
                onClose: controller.close,
                onFilesToNote: notes ? toNote.call : null,
                now: () => _now,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return (ai, controller, toNote, opened);
}

/// Attaches [files] with the paperclip, as the file dialog picks them.
Future<void> _attachFiles(
  WidgetTester tester,
  FakeKapyAi ai,
  List<KapyAttachment> files,
) async {
  debugKapyAttachPicker = (context, source) async => [
    for (final file in files) XFile('/tmp/${file.name}'),
  ];
  ai.attachBatches.add(KapyAttachBatch(attached: files));
  await tester.tap(find.byKey(_attach).first);
  await tester.pumpAndSettle();
}

List<String> _shownOptions(WidgetTester tester) => [
  for (final text in tester.widgetList<Text>(
    find.descendant(of: find.byKey(_quick), matching: find.byType(Text)),
  ))
    text.data!,
];

void main() {
  setUpAll(loadTestFonts);

  group('the options for each kind', () {
    test('a photo: the note options, then tasks, its text and a reminder', () {
      expect(_labels([_photo]), [
        'Add to a note',
        'New note',
        'Make tasks from this',
        'Write out its text',
        'Remind me about this…',
      ]);
    });

    test('photos: the same, about them', () {
      expect(_labels([_photo, _photo2]), [
        'Add to a note',
        'New note',
        'Make tasks from these',
        'Write out their text',
        'Remind me about these…',
      ]);
    });

    test("a video or a recording: what's said, a summary and tasks", () {
      for (final file in [_video, _audio]) {
        expect(_labels([file]), [
          'Add to a note',
          'New note',
          'Write down what’s said',
          'Sum it up',
          'Make tasks from this',
        ]);
      }
      expect(kapyQuickKindOf([_video]), KapyQuickKind.video);
      expect(kapyQuickKindOf([_audio]), KapyQuickKind.recording);
    });

    test('another file: a summary and tasks', () {
      expect(_labels([_pdf]), [
        'Add to a note',
        'New note',
        'Sum it up',
        'Make tasks from this',
      ]);
    });

    test('several kinds at once: a summary and tasks, about them', () {
      expect(kapyQuickKindOf([_photo, _pdf]), KapyQuickKind.several);
      expect(_labels([_photo, _video, _pdf]), [
        'Add to a note',
        'New note',
        'Sum them up',
        'Make tasks from these',
      ]);
    });

    test('never more than five, the note options first, and none for '
        'nothing attached', () {
      for (final files in [
        [_photo],
        [_photo, _photo2],
        [_video],
        [_audio],
        [_pdf],
        [_photo, _audio],
      ]) {
        final options = kapyQuickOptions(files);
        expect(options.length, lessThanOrEqualTo(5));
        expect(options.take(2).map((option) => option.action), [
          KapyQuickAction.addToNote,
          KapyQuickAction.newNote,
        ]);
        expect(options.take(2).any((option) => option.needsAi), isFalse);
        expect(options.skip(2).every((option) => option.needsAi), isTrue);
      }
      expect(kapyQuickOptions(const []), isEmpty);
    });

    test('where the files can go into no note, only what Kapy AI does', () {
      expect(_labels([_photo], notes: false), [
        'Make tasks from this',
        'Write out its text',
        'Remind me about this…',
      ]);
    });
  });

  group('in the panel', () {
    testWidgets('they come with the files, step aside as the person types, '
        'and come back when the field is empty again', (tester) async {
      final (ai, _, _, _) = await _pumpPanel(tester);
      expect(find.byKey(_quick), findsNothing);

      await _attachFiles(tester, ai, [_photo]);
      expect(_shownOptions(tester), _labels([_photo]));

      await tester.enterText(find.byKey(_field), 'What');
      await tester.pump();
      expect(find.byKey(_quick), findsNothing);

      await tester.enterText(find.byKey(_field), '  ');
      await tester.pump();
      expect(find.byKey(_quick), findsOneWidget);

      await tester.enterText(find.byKey(_field), '');
      await tester.pump();
      expect(_shownOptions(tester), _labels([_photo]));
    }, variant: _mac);

    testWidgets('each kind shows its own set', (tester) async {
      for (final files in [
        [_photo],
        [_video],
        [_audio],
        [_pdf],
        [_photo, _pdf],
      ]) {
        final (ai, _, _, _) = await _pumpPanel(tester);
        await _attachFiles(tester, ai, files);
        expect(_shownOptions(tester), _labels(files), reason: '$files');
      }
    }, variant: _mac);

    testWidgets('with files attached, typed or not, the questions to start '
        'from step aside and the line asks about the files; with the last '
        'one out, the page is as before', (tester) async {
      final (ai, controller, _, _) = await _pumpPanel(tester);
      final line = find.byKey(const ValueKey('kapy-ai-empty-line'));
      String said() => tester.widget<Text>(line).data!;
      expect(said(), 'Ask about anything in your notes');
      final questions = tester.widgetList(find.byType(KapySuggestion)).length;
      expect(questions, greaterThan(0));

      await _attachFiles(tester, ai, [_photo]);
      expect(said(), 'What should I do with this?');
      expect(find.byType(KapySuggestion), findsNothing);

      await tester.enterText(find.byKey(_field), 'What');
      await tester.pump();
      expect(said(), 'What should I do with this?');
      expect(find.byType(KapySuggestion), findsNothing);

      await _attachFiles(tester, ai, [_pdf]);
      expect(said(), 'What should I do with these?');
      expect(find.byType(KapySuggestion), findsNothing);

      controller.attachments.remove(ai, _pdf);
      await tester.pump();
      expect(said(), 'What should I do with this?');
      controller.attachments.remove(ai, _photo);
      await tester.pump();
      expect(said(), 'Ask about anything in your notes');
      expect(find.byType(KapySuggestion), findsNWidgets(questions));
    }, variant: _mac);

    testWidgets('with files attached, the Pro notice stays as it is', (
      tester,
    ) async {
      final (ai, _, _, _) = await _pumpPanel(
        tester,
        kapyAi: _LockedUpFront(
          const KapyCloudLocked(signIn: false, upgrade: true),
        ),
      );
      List<String> says() => [
        for (final text in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(KapyAiNotice),
            matching: find.byType(Text),
          ),
        ))
          text.data ?? text.textSpan!.toPlainText(),
      ];
      final before = says();
      expect(before, isNotEmpty);

      await _attachFiles(tester, ai, [_photo]);
      expect(says(), before);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('kapy-ai-empty-line')))
            .data,
        'What should I do with this?',
      );
    }, variant: _mac);

    testWidgets("a picture's chip shows the picture; other files keep their "
        'icons, and a picture with no file here keeps its own', (tester) async {
      final ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
      final dir = Directory.systemTemp.createTempSync('kapy_chip');
      addTearDown(() => dir.deleteSync(recursive: true));
      ai.attachmentFiles[_photo.hash] = File('${dir.path}/IMG_2041.jpg')
        ..writeAsBytesSync(_png);
      await _pumpPanel(tester, kapyAi: ai);
      await _attachFiles(tester, ai, [_photo, _photo2, _video, _pdf]);

      Finder picture(KapyAttachment file) =>
          find.byKey(ValueKey('kapy-ai-attached-${file.hash}-picture'));
      Finder inChip(KapyAttachment file, Finder what) => find.descendant(
        of: find.byKey(ValueKey('kapy-ai-attached-${file.hash}')),
        matching: what,
      );

      final image = tester.widget<Image>(
        find.descendant(of: picture(_photo), matching: find.byType(Image)),
      );
      expect(image.width, 18);
      expect(image.height, 18);
      expect(image.excludeFromSemantics, isTrue);
      expect(inChip(_photo, find.byType(KapyIcon)), findsOneWidget);
      expect(
        tester
            .getSize(find.byKey(ValueKey('kapy-ai-attached-${_photo.hash}')))
            .height,
        24,
      );

      expect(picture(_photo2), findsOneWidget);
      expect(inChip(_photo2, find.byType(Image)), findsNothing);
      for (final file in [_video, _pdf]) {
        expect(picture(file), findsNothing);
        expect(inChip(file, find.byType(Image)), findsNothing);
        expect(inChip(file, find.byType(KapyIcon)), findsNWidgets(2));
      }
    }, variant: _mac);

    testWidgets('nothing waits while a file is still on its way in', (
      tester,
    ) async {
      final (ai, controller, _, _) = await _pumpPanel(tester);
      await _attachFiles(tester, ai, [_photo]);
      expect(find.byKey(_quick), findsOneWidget);
      controller.attachments.remove(ai, _photo);
      await tester.pump();
      expect(find.byKey(_quick), findsNothing);
    }, variant: _mac);

    for (final (name, make) in [
      ('without an AI set up', () => FakeKapyAi()),
      ('on Free', () => FakeKapyAi(pro: false)..set(model: KapyModel.cloud)),
      ('with Pro', () => FakeKapyAi(pro: true)..set(model: KapyModel.cloud)),
    ]) {
      for (final (files, option) in [
        for (final files in [
          [_photo],
          [_video],
          [_audio],
          [_pdf],
          [_photo, _pdf],
        ])
          for (final option in kapyQuickOptions(files))
            if (option.action == KapyQuickAction.ask) (files, option),
      ]) {
        testWidgets('$name, "$option" with $files asks as typing it and '
            'pressing Send '
            'would, and the composer is empty after', (tester) async {
          final typed = make();
          final (sent, sentController, _, _) = await _pumpPanel(
            tester,
            kapyAi: typed,
          );
          await _attachFiles(tester, sent, files);
          await tester.enterText(find.byKey(_field), option.words!);
          await tester.pump();
          await tester.tap(find.byKey(_send));
          await tester.pump();
          final bySend = (
            calls: sent.calls.where((call) => call.startsWith('ask')).toList(),
            attached: sent.askedAttached,
          );
          expect(sentController.attachments.files, isEmpty);

          final tapped = make();
          final (ai, controller, toNote, _) = await _pumpPanel(
            tester,
            kapyAi: tapped,
          );
          await _attachFiles(tester, ai, files);
          final i = kapyQuickOptions(files).indexOf(option);
          await tester.tap(find.byKey(ValueKey('kapy-ai-quick-$i')));
          await tester.pump();
          expect(
            ai.calls.where((call) => call.startsWith('ask')).toList(),
            bySend.calls,
          );
          expect(ai.askedAttached, bySend.attached);
          expect(controller.attachments.files, isEmpty);
          expect(controller.composer.text, isEmpty);
          expect(find.byKey(_quick), findsNothing);
          expect(toNote.calls, isEmpty);
        }, variant: _mac);
      }
    }

    testWidgets('a reminder puts its words in the field to finish, and asks '
        'nothing yet', (tester) async {
      final (ai, controller, _, _) = await _pumpPanel(tester);
      await _attachFiles(tester, ai, [_photo]);
      await tester.tap(find.text('Remind me about this…'));
      await tester.pump();
      expect(controller.composer.text, 'Remind me about this ');
      expect(
        controller.composer.selection,
        const TextSelection.collapsed(offset: 21),
      );
      expect(controller.composerFocus.hasFocus, isTrue);
      expect(ai.calls.where((call) => call.startsWith('ask')), isEmpty);
      expect(controller.attachments.files, [_photo]);
      expect(find.byKey(_quick), findsNothing);
    }, variant: _mac);

    testWidgets("while an answer is being written, Kapy AI's options wait as "
        'Ask does, and the note options still work', (tester) async {
      final (ai, controller, toNote, _) = await _pumpPanel(tester);
      await _attachFiles(tester, ai, [_photo]);
      ai.set(answering: true);
      await tester.pump();
      await tester.tap(find.text('Make tasks from this'));
      await tester.pump();
      expect(ai.calls.where((call) => call.startsWith('ask')), isEmpty);
      expect(
        tester.getSemantics(find.byKey(const ValueKey('kapy-ai-quick-2'))),
        isSemantics(isButton: true, isEnabled: false),
      );

      await tester.tap(find.text('Add to a note'));
      await tester.pump();
      expect(toNote.calls.single.newNote, isFalse);
      expect(controller.attachments.files, isEmpty);
      Toast.debugTimeUp();
    }, variant: _mac);

    testWidgets('Add to a note: the files go, the composer empties, and the '
        'toast offers Undo and Open', (tester) async {
      final (ai, controller, toNote, opened) = await _pumpPanel(tester);
      await _attachFiles(tester, ai, [_photo, _photo2]);
      await tester.tap(find.text('Add to a note'));
      await tester.pump();
      expect(toNote.calls.single.files, [_photo, _photo2]);
      expect(toNote.calls.single.newNote, isFalse);
      expect(controller.attachments.files, isEmpty);
      expect(controller.composer.text, isEmpty);
      expect(find.byKey(_quick), findsNothing);
      expect(find.text('Added to “Groceries”'), findsOneWidget);
      expect(ai.letGoOf, isEmpty);

      await tester.tap(find.text('Open'));
      await tester.pump();
      expect(opened, ['n1']);
      expect(ai.letGoOf, [_photo, _photo2]);
      expect(ai.calls.where((call) => call.startsWith('ask')), isEmpty);
    }, variant: _mac);

    testWidgets("Undo takes the files out of the note and puts them back in "
        'the composer', (tester) async {
      final (ai, controller, toNote, _) = await _pumpPanel(tester);
      await _attachFiles(tester, ai, [_photo]);
      await tester.tap(find.text('Add to a note'));
      await tester.pump();
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(toNote.undone, ['n1']);
      expect(controller.attachments.files, [_photo]);
      expect(ai.letGoOf, isEmpty);
      expect(_shownOptions(tester), _labels([_photo]));
    }, variant: _mac);

    testWidgets('an Undo that comes too late says so, and the files stay in '
        'the note', (tester) async {
      final (ai, controller, toNote, _) = await _pumpPanel(tester);
      toNote.undoWorks = false;
      await _attachFiles(tester, ai, [_photo]);
      await tester.tap(find.text('Add to a note'));
      await tester.pump();
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(
        find.text('The note has changed since, so this can’t be undone'),
        findsOneWidget,
      );
      expect(controller.attachments.files, isEmpty);
      expect(ai.letGoOf, [_photo]);
      Toast.debugTimeUp();
    }, variant: _mac);

    testWidgets('a file attached again before the toast goes stays in the '
        'composer, and its copy is kept', (tester) async {
      final (ai, controller, _, _) = await _pumpPanel(tester);
      await _attachFiles(tester, ai, [_photo]);
      await tester.tap(find.text('Add to a note'));
      await tester.pump();
      expect(controller.attachments.files, isEmpty);
      await _attachFiles(tester, ai, [_photo]);
      expect(controller.attachments.files, [_photo]);
      Toast.debugTimeUp();
      await tester.pump();
      expect(ai.letGoOf, isEmpty);
      expect(controller.attachments.files, [_photo]);
    }, variant: _mac);

    testWidgets('once the toast goes, the copies Kapy AI kept are let go', (
      tester,
    ) async {
      final (ai, _, _, _) = await _pumpPanel(tester);
      await _attachFiles(tester, ai, [_pdf]);
      await tester.tap(find.text('New note'));
      await tester.pump();
      expect(find.text('Added to a new note'), findsOneWidget);
      Toast.debugTimeUp();
      await tester.pump();
      expect(ai.letGoOf, [_pdf]);
    }, variant: _mac);

    testWidgets('New note asks for a new note; cancelled, everything stays', (
      tester,
    ) async {
      final (ai, controller, toNote, _) = await _pumpPanel(tester);
      toNote.answer = null;
      await _attachFiles(tester, ai, [_audio]);
      await tester.tap(find.text('New note'));
      await tester.pump();
      expect(toNote.calls.single.newNote, isTrue);
      expect(controller.attachments.files, [_audio]);
      expect(find.byKey(_quick), findsOneWidget);
      expect(ai.letGoOf, isEmpty);
    }, variant: _mac);

    testWidgets('where no note can take them, only Kapy AI\'s options show', (
      tester,
    ) async {
      final (ai, _, _, _) = await _pumpPanel(tester, notes: false);
      await _attachFiles(tester, ai, [_photo]);
      expect(_shownOptions(tester), _labels([_photo], notes: false));
    }, variant: _mac);

    testWidgets('with a keyboard: Tab reaches the options and Space uses one', (
      tester,
    ) async {
      final (ai, _, toNote, _) = await _pumpPanel(tester);
      await _attachFiles(tester, ai, [_photo]);
      await tester.tap(find.byKey(_field));
      await tester.pump();
      for (var i = 0; i < 20; i++) {
        final focused = FocusManager.instance.primaryFocus?.context;
        final add = find.byKey(const ValueKey('kapy-ai-quick-0'));
        if (focused != null &&
            find
                .descendant(of: add, matching: find.byWidget(focused.widget))
                .evaluate()
                .isNotEmpty) {
          break;
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(toNote.calls.single.newNote, isFalse);
      Toast.debugTimeUp();
    }, variant: _mac);

    testWidgets('a screen reader hears each option as a button, and the '
        'reminder says it waits for more', (tester) async {
      final handle = tester.ensureSemantics();
      final (ai, _, _, _) = await _pumpPanel(tester);
      await _attachFiles(tester, ai, [_photo]);
      expect(
        tester.getSemantics(find.byKey(const ValueKey('kapy-ai-quick-0'))),
        matchesSemantics(
          label: 'Add to a note',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
      expect(
        tester.getSemantics(find.byKey(const ValueKey('kapy-ai-quick-4'))).hint,
        'Puts the words in the field to finish',
      );
      handle.dispose();
    }, variant: _mac);

    testWidgets('at twice the text size they wrap and nothing overflows', (
      tester,
    ) async {
      final (ai, _, _, _) = await _pumpPanel(tester, textScale: 2);
      await _attachFiles(tester, ai, [_photo]);
      expect(tester.takeException(), isNull);
      final quick = tester.getRect(find.byKey(_quick));
      expect(quick.width, lessThanOrEqualTo(380));
      for (var i = 0; i < 5; i++) {
        final option = tester.getRect(find.byKey(ValueKey('kapy-ai-quick-$i')));
        expect(quick.contains(option.topLeft), isTrue);
        expect(option.right, lessThanOrEqualTo(quick.right + 0.5));
      }
    }, variant: _mac);
  });

  group("on a phone's sheet", () {
    testWidgets('the options sit over the composer and a tap uses one', (
      tester,
    ) async {
      final (ai, controller, toNote, _) = await _pumpPanel(
        tester,
        inSheet: true,
        size: const Size(393, 852),
        width: 393,
      );
      await _attachFiles(tester, ai, [_video]);
      await tester.tap(find.text('Photos'));
      await tester.pumpAndSettle();
      expect(_shownOptions(tester), _labels([_video]));
      final quick = tester.getRect(find.byKey(_quick));
      final card = tester.getRect(
        find.byKey(const ValueKey('kapy-ai-composer-card')),
      );
      expect(quick.bottom, lessThanOrEqualTo(card.top));
      expect(
        tester.getSize(find.byKey(const ValueKey('kapy-ai-quick-0'))).height,
        greaterThanOrEqualTo(36),
      );
      await tester.tap(find.text('Write down what’s said'));
      await tester.pump();
      expect(ai.calls, contains('ask:Write down what’s said:'));
      expect(ai.askedAttached.single, [_video]);
      expect(controller.attachments.files, isEmpty);
      expect(toNote.calls, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  group("on the phone's Kapy AI page", () {
    Future<(FakeKapyAi, _ToNote, List<String>, List<String>)> pumpPage(
      WidgetTester tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() {
        AppPlatform.debugTargetPlatformOverride = null;
        debugKapyAttachPicker = null;
      });
      const size = Size(393, 852);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
      final toNote = _ToNote()
        ..answer = KapyFilesPut(
          noteId: 'n9',
          title: 'Trip',
          made: false,
          undo: () => true,
        );
      final opened = <String>[];
      final chats = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: MediaQuery(
            data: const MediaQueryData(size: size),
            child: Scaffold(
              body: KapyAiPage(
                kapyAi: ai,
                onOpenChat: () => chats.add('opened'),
                onManageAccounts: () {},
                account: null,
                onFilesToNote: toNote.call,
                onOpenNote: opened.add,
                now: () => _now,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return (ai, toNote, opened, chats);
    }

    testWidgets('a photo gets its options; one of Kapy AI\'s asks in a new '
        'chat', (tester) async {
      final (ai, _, _, chats) = await pumpPage(tester);
      debugKapyAttachPicker = (context, source) async => [
        XFile('/tmp/IMG_2041.jpg'),
      ];
      ai.attachBatches.add(KapyAttachBatch(attached: [_photo]));
      await tester.tap(find.byKey(_attach));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Photos'));
      await tester.pumpAndSettle();
      expect(_shownOptions(tester), _labels([_photo]));

      await tester.tap(find.text('Write out its text'));
      await tester.pump();
      expect(
        ai.calls,
        containsAllInOrder(['newChat', 'ask:Write out its text:']),
      );
      expect(ai.askedAttached.single, [_photo]);
      expect(chats, ['opened']);
      expect(find.byKey(_quick), findsNothing);
    });

    testWidgets('with files attached, the line asks about them; with none, '
        'it is as before', (tester) async {
      final (ai, _, _, _) = await pumpPage(tester);
      expect(find.text('Ask about anything in your notes'), findsOneWidget);
      debugKapyAttachPicker = (context, source) async => [
        XFile('/tmp/IMG_2041.jpg'),
        XFile('/tmp/IMG_2042.jpg'),
      ];
      ai.attachBatches.add(KapyAttachBatch(attached: [_photo, _photo2]));
      await tester.tap(find.byKey(_attach));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Photos'));
      await tester.pumpAndSettle();
      expect(find.text('What should I do with these?'), findsOneWidget);
      expect(find.text('Ask about anything in your notes'), findsNothing);

      await tester.tap(
        find.byKey(ValueKey('kapy-ai-attached-${_photo2.hash}-remove')),
      );
      await tester.pump();
      expect(find.text('What should I do with this?'), findsOneWidget);
      await tester.tap(
        find.byKey(ValueKey('kapy-ai-attached-${_photo.hash}-remove')),
      );
      await tester.pump();
      expect(find.text('Ask about anything in your notes'), findsOneWidget);
    });

    testWidgets('Add to a note opens the note from its toast', (tester) async {
      final (ai, toNote, opened, _) = await pumpPage(tester);
      debugKapyAttachPicker = (context, source) async => [
        XFile('/tmp/IMG_2041.jpg'),
      ];
      ai.attachBatches.add(KapyAttachBatch(attached: [_photo]));
      await tester.tap(find.byKey(_attach));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Photos'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to a note'));
      await tester.pump();
      expect(toNote.calls.single.files, [_photo]);
      expect(find.byKey(_quick), findsNothing);
      await tester.tap(find.text('Open'));
      await tester.pump();
      expect(opened, ['n9']);
    });
  });

  testWidgets("an Undo after the phone's page has gone takes the files out "
      'and lets them go, with no composer to return to', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      debugKapyAttachPicker = null;
    });
    final ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
    final toNote = _ToNote()
      ..answer = KapyFilesPut(
        noteId: 'n9',
        title: 'Trip',
        made: false,
        undo: () => true,
      );
    final page = ValueNotifier(true);
    addTearDown(page.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: page,
            builder: (context, shown, _) => shown
                ? KapyAiPage(
                    kapyAi: ai,
                    onOpenChat: () {},
                    onManageAccounts: () {},
                    account: null,
                    onFilesToNote: toNote.call,
                    now: () => _now,
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
    debugKapyAttachPicker = (context, source) async => [
      XFile('/tmp/IMG_2041.jpg'),
    ];
    ai.attachBatches.add(KapyAttachBatch(attached: [_photo]));
    await tester.tap(find.byKey(_attach));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Photos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to a note'));
    await tester.pump();

    page.value = false;
    await tester.pump();
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(toNote.undone, ['n9']);
    expect(ai.letGoOf, [_photo]);
  });

  group("Add to a note's picker", () {
    Future<KapyNotePick?> Function() open(
      WidgetTester tester,
      KapyNoteSource source, {
      bool offerNew = false,
      TargetPlatform platform = TargetPlatform.macOS,
      bool dark = false,
    }) {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      late Future<KapyNotePick?> picked;
      return () {
        picked = showKapyNotePicker(
          tester.element(find.byType(Scaffold)),
          source: source,
          offerNew: offerNew,
        );
        return picked;
      };
    }

    Future<void> pumpHost(WidgetTester tester, {bool dark = false}) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? KapyTheme.dark() : KapyTheme.light(),
          home: const Scaffold(),
        ),
      );
    }

    final today1 = _note('t1', 'Standup', at: DateTime(2026, 12, 25, 9));
    final today2 = _note('t2', 'Groceries', at: DateTime(2026, 12, 25, 15));
    final older = _note('o1', 'Trip to Goa', at: DateTime(2026, 12, 20, 9));
    final yesterday = _note(
      'o2',
      'Reading list',
      at: DateTime(2026, 12, 24, 20),
    );

    List<String> rowTitles(WidgetTester tester) => [
      for (final element
          in find
              .byWidgetPredicate(
                (widget) =>
                    widget.key is ValueKey<String> &&
                    (widget.key! as ValueKey<String>).value.startsWith(
                      'kapy-ai-note-picker-',
                    ),
              )
              .evaluate())
        (element.widget.key! as ValueKey<String>).value.substring(20),
    ];

    testWidgets("today's notes first, then the latest, each note once", (
      tester,
    ) async {
      await pumpHost(tester);
      final show = open(
        tester,
        _source(
          today: [today1, today2],
          latest: [today2, yesterday, today1, older],
        ),
      );
      final picked = show();
      await tester.pumpAndSettle();
      expect(find.text('Add to a note'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Latest'), findsOneWidget);
      expect(rowTitles(tester), ['search', 't1', 't2', 'o2', 'o1']);
      expect(find.text('Yesterday'), findsOneWidget);

      await tester.tap(find.text('Groceries'));
      await tester.pumpAndSettle();
      expect(await picked, (noteId: 't2'));
    });

    testWidgets('search narrows to the notes it finds, and says when none '
        'match', (tester) async {
      await pumpHost(tester);
      final show = open(
        tester,
        _source(today: [today1], latest: [older, yesterday]),
      );
      final picked = show();
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('kapy-ai-note-picker-search')),
        'goa',
      );
      await tester.pump();
      expect(rowTitles(tester), ['search', 'o1']);
      expect(find.text('Today'), findsNothing);

      await tester.enterText(
        find.byKey(const ValueKey('kapy-ai-note-picker-search')),
        'zzz',
      );
      await tester.pump();
      expect(find.text('No notes match'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(await picked, isNull);
    }, variant: _mac);

    testWidgets('with a keyboard: the search takes typing, ↓ moves, ↵ picks', (
      tester,
    ) async {
      await pumpHost(tester);
      final show = open(
        tester,
        _source(today: [today1, today2], latest: [older]),
      );
      final picked = show();
      await tester.pumpAndSettle();
      final search = tester.widget<TextField>(
        find.byKey(const ValueKey('kapy-ai-note-picker-search')),
      );
      expect(search.autofocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(await picked, (noteId: 'o1'));
    }, variant: _mac);

    testWidgets('on a phone it is a sheet whose rows are touch targets, and '
        'the keyboard waits for a tap on the search', (tester) async {
      await pumpHost(tester);
      final show = open(
        tester,
        _source(today: [today1], latest: [older]),
        platform: TargetPlatform.iOS,
      );
      final picked = show();
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('kapy-ai-note-picker-search')),
            )
            .autofocus,
        isFalse,
      );
      expect(
        tester
            .getSize(find.byKey(const ValueKey('kapy-ai-note-picker-t1')))
            .height,
        greaterThanOrEqualTo(44),
      );
      await tester.tap(find.text('Trip to Goa'));
      await tester.pumpAndSettle();
      expect(await picked, (noteId: 'o1'));
    });

    testWidgets('with New note offered, it leads, and picks a new note', (
      tester,
    ) async {
      await pumpHost(tester);
      final show = open(tester, _source(today: [today1]), offerNew: true);
      final picked = show();
      await tester.pumpAndSettle();
      expect(rowTitles(tester), ['search', 'new', 't1']);
      await tester.tap(find.text('New note'));
      await tester.pumpAndSettle();
      expect(await picked, (noteId: null));
    });

    testWidgets('with no notes to add to, it says so', (tester) async {
      await pumpHost(tester);
      final show = open(tester, _source());
      show();
      await tester.pumpAndSettle();
      expect(find.text('No notes to add to yet'), findsOneWidget);
    });

    testWidgets('a screen reader hears each note with when it changed', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpHost(tester);
      final show = open(tester, _source(today: [today2], latest: [older]));
      show();
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(
          find.byKey(const ValueKey('kapy-ai-note-picker-t2')),
        ),
        matchesSemantics(
          label: 'Groceries, 15:00',
          isButton: true,
          hasTapAction: true,
        ),
      );
      handle.dispose();
    }, variant: _mac);
  });

  group('a share while Kapy AI is off', () {
    testWidgets('goes straight to the picker, New note first, and into the '
        'note picked; nothing is asked', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ai = FakeKapyAi()..enabled = false;
      ai.attachBatches.add(KapyAttachBatch(attached: [_photo]));
      await tester.pumpWidget(
        MaterialApp(theme: KapyTheme.light(), home: const Scaffold()),
      );
      final puts = <String?>[];
      final opened = <String>[];
      final sharing = kapyShareToNote(
        tester.element(find.byType(Scaffold)),
        kapyAi: ai,
        files: [XFile('/tmp/IMG_2041.jpg')],
        source: () => _source(
          today: [_note('t1', 'Standup', at: DateTime(2026, 12, 25, 9))],
        ),
        put: (files, {into}) async {
          puts.add(into);
          return KapyFilesPut(
            noteId: 'made',
            title: 'Photo',
            made: true,
            undo: () => true,
          );
        },
        onOpen: opened.add,
      );
      await tester.pumpAndSettle();
      expect(ai.calls, contains('attachFiles:IMG_2041.jpg:1'));
      await tester.tap(find.text('New note'));
      await tester.pumpAndSettle();
      await sharing;
      expect(puts, [null]);
      expect(find.text('Added to a new note'), findsOneWidget);
      await tester.tap(find.text('Open'));
      await tester.pump();
      expect(opened, ['made']);
      expect(ai.letGoOf, [_photo]);
      expect(ai.calls.where((call) => call.startsWith('ask')), isEmpty);
    });

    testWidgets('closed without a pick, nothing goes in and the copies go', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final ai = FakeKapyAi()..enabled = false;
      ai.attachBatches.add(KapyAttachBatch(attached: [_pdf]));
      await tester.pumpWidget(
        MaterialApp(theme: KapyTheme.light(), home: const Scaffold()),
      );
      var put = false;
      final sharing = kapyShareToNote(
        tester.element(find.byType(Scaffold)),
        kapyAi: ai,
        files: [XFile('/tmp/Lease.pdf')],
        source: _source,
        put: (files, {into}) async {
          put = true;
          return null;
        },
        onOpen: (_) {},
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await sharing;
      expect(put, isFalse);
      expect(ai.letGoOf, [_pdf]);
    });
  });
}

/// A Kapy AI whose chosen way can't answer, said before anything is asked.
class _LockedUpFront extends FakeKapyAi {
  _LockedUpFront(this.locked);

  final KapyCloudLocked? locked;

  @override
  KapyCloudLocked? get lockedUpFront => locked;
}

/// A one-pixel picture.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);
