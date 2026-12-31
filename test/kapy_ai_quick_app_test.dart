import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_attach.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// Add to a note and New note in the app (KAP-980): which notes the picker
/// offers, where the files land, and Undo.

class QuickTestStore extends LocalStore {
  QuickTestStore() : super(fileName: 'kapy-ai-quick-app-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

late QuickTestStore store;
late NotesStore notes;
late FakeKapyAi ai;

const _windowMaterial = MethodChannel('kapynotes/window_material');

final _photo = KapyAttachment(
  kind: KapyAttachmentKind.picture,
  hash: 'a' * 64,
  name: 'IMG_2041.jpg',
  mime: 'image/jpeg',
  bytes: 10,
  width: 40,
  height: 30,
);

final _pdf = KapyAttachment(
  kind: KapyAttachmentKind.file,
  hash: 'b' * 64,
  name: 'Lease.pdf',
  mime: 'application/pdf',
  bytes: 10,
);

Future<void> _pump(WidgetTester tester) async {
  AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
  addTearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    debugKapyAttachPicker = null;
  });
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  tester.view.physicalSize = const Size(1500, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await notes.load();
  final prefs = LayoutPrefs(store)..load();
  final shortcuts = ShortcutPrefs(store)..load();
  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: prefs,
      shortcuts: shortcuts,
      kapyAi: ai,
    ),
  );
  await tester.pumpAndSettle();
}

/// Opens Kapy AI and attaches [files] with the paperclip.
Future<void> _attach(WidgetTester tester, List<KapyAttachment> files) async {
  await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
  await tester.pumpAndSettle();
  debugKapyAttachPicker = (context, source) async => [
    for (final file in files) XFile('/tmp/${file.name}'),
  ];
  ai.attachBatches.add(KapyAttachBatch(attached: files));
  await tester.tap(find.byKey(const ValueKey('kapy-ai-attach')));
  await tester.pumpAndSettle();
}

Finder _row(String id) => find.byKey(ValueKey('kapy-ai-note-picker-$id'));

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
    store = QuickTestStore();
    store.data['dailySeparators.v1'] = false;
    notes = NotesStore(store, now: () => DateTime(2026, 12, 25, 16, 40));
    ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_windowMaterial, (call) async => false);
  });
  tearDown(() {
    kapyAiAvailable = wasAvailable;
    ai.dispose();
    Toast.debugTimeUp();
  });

  testWidgets('the picker offers only notes the files can go into: never a '
      'hidden, archived or deleted note, or a drawing', (tester) async {
    final groceries = notes.create(body: 'Groceries\nmilk');
    final standup = notes.create(body: 'Standup\nnotes');
    final hidden = notes.create(body: 'Diary\nprivate');
    notes.hide(hidden.id);
    final archived = notes.create(body: 'Old plan\ngone');
    notes.archive(archived.id);
    final drawing = notes.create(drawing: true);
    final trashed = notes.create(body: 'Deleted one\nx');
    notes.trashAll([trashed.id]);
    await _pump(tester);
    await _attach(tester, [_photo]);

    await tester.tap(find.text('Add to a note'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kapy-ai-note-picker')), findsOneWidget);
    expect(_row(groceries.id), findsOneWidget);
    expect(_row(standup.id), findsOneWidget);
    for (final id in [hidden.id, archived.id, drawing.id, trashed.id]) {
      expect(_row(id), findsNothing);
    }

    await tester.enterText(
      find.byKey(const ValueKey('kapy-ai-note-picker-search')),
      'diary',
    );
    await tester.pump();
    expect(find.text('No notes match'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('kapy-ai-note-picker-search')),
      'old',
    );
    await tester.pump();
    expect(find.text('No notes match'), findsOneWidget);
  });

  testWidgets('the picker shows the latest changed first in Today and in '
      'Latest', (tester) async {
    var at = DateTime(2026, 12, 25, 16, 40);
    notes = NotesStore(store, now: () => at);
    String written(String title, int day, int hour, int minute) {
      at = DateTime(2026, 12, day, hour, minute);
      return notes.create(body: '$title\nwords').id;
    }

    final walk = written('Walk', 25, 11, 8);
    final older = written('Paint colours', 20, 9, 0);
    final early = written('Shopping', 25, 9, 0);
    final dentist = written('Dentist', 25, 18, 5);
    final yesterday = written('Recipe', 24, 21, 30);
    final call = written('Call back', 25, 11, 7);
    final train = written('Train times', 25, 11, 9);
    at = DateTime(2026, 12, 25, 15, 43);
    notes.updateBody(early, 'Shopping\nmore words');
    at = DateTime(2026, 12, 25, 18, 30);

    await _pump(tester);
    await _attach(tester, [_photo]);
    await tester.tap(find.text('Add to a note'));
    await tester.pumpAndSettle();

    final expected = [dentist, early, train, walk, call, yesterday, older];
    double top(String id) => tester.getTopLeft(_row(id)).dy;
    final shown = [...expected]..sort((a, b) => top(a).compareTo(top(b)));
    expect(shown, expected);
  });

  testWidgets('a picked note gets the files at its end, as if attached '
      'there, and Undo takes them out again', (tester) async {
    final groceries = notes.create(body: 'Groceries\nmilk');
    await _pump(tester);
    await _attach(tester, [_photo, _pdf]);
    await tester.tap(find.text('Add to a note'));
    await tester.pumpAndSettle();
    await tester.tap(_row(groceries.id));
    await tester.pumpAndSettle();

    expect(ai.calls, contains('noteMedia:IMG_2041.jpg,Lease.pdf'));
    final note = notes.byId(groceries.id)!;
    const p = NoteAttachmentRef.placeholder;
    expect(note.body, 'Groceries\nmilk\n$p\n$p\n');
    expect(note.attachments.map((ref) => ref.runtimeType), [
      NoteImageRef,
      NoteFileRef,
    ]);
    expect(note.attachments.map((ref) => ref.hash), [_photo.hash, _pdf.hash]);
    expect(find.text('Added to “Groceries”'), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-ai-quick')), findsNothing);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    final back = notes.byId(groceries.id)!;
    expect(back.body, 'Groceries\nmilk');
    expect(back.attachments, isEmpty);
    expect(find.byKey(const ValueKey('kapy-ai-quick')), findsOneWidget);
  });

  testWidgets('Undo leaves alone a note written in since, as long as the '
      'files are still last', (tester) async {
    final groceries = notes.create(body: 'Groceries\nmilk');
    await _pump(tester);
    await _attach(tester, [_pdf]);
    await tester.tap(find.text('Add to a note'));
    await tester.pumpAndSettle();
    await tester.tap(_row(groceries.id));
    await tester.pumpAndSettle();
    final put = notes.byId(groceries.id)!;
    notes.updateDocument(
      groceries.id,
      put.body.replaceFirst('milk', 'milk, eggs'),
      put.formats,
      [for (final ref in put.attachments) ref.copyWith(offset: ref.offset + 6)],
    );
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(notes.byId(groceries.id)!.body, 'Groceries\nmilk, eggs');
    expect(notes.byId(groceries.id)!.attachments, isEmpty);
  });

  testWidgets('Undo after a day\'s separator puts the note back as it was, '
      'blank lines at its end and all', (tester) async {
    final today = DateTime.now();
    var at = today.subtract(const Duration(days: 3));
    notes = NotesStore(store, now: () => at);
    store.data['dailySeparators.v1'] = true;
    final groceries = notes.create(body: 'Groceries\nmilk\n\n\n');
    at = today;
    await _pump(tester);
    await _attach(tester, [_pdf]);
    await tester.tap(find.text('Add to a note'));
    await tester.pumpAndSettle();
    await tester.tap(_row(groceries.id));
    await tester.pumpAndSettle();
    final put = notes.byId(groceries.id)!;
    expect(put.body, startsWith('Groceries\nmilk\n\n'));
    expect(put.body, isNot(startsWith('Groceries\nmilk\n\n\n')));
    expect(put.attachments.single, isA<NoteFileRef>());

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(notes.byId(groceries.id)!.body, 'Groceries\nmilk\n\n\n');
    expect(notes.byId(groceries.id)!.attachments, isEmpty);
  });

  testWidgets('New note makes a note for today, named for what went in, '
      'and Undo takes it away', (tester) async {
    await _pump(tester);
    final before = {for (final note in notes.allNotes) note.id};
    await _attach(tester, [_photo]);
    await tester.tap(find.byKey(const ValueKey('kapy-ai-quick-1')));
    await tester.pumpAndSettle();

    final made = [
      for (final note in notes.allNotes)
        if (!before.contains(note.id)) note,
    ].single;
    expect(made.title, 'Photo');
    expect(made.body, 'Photo\n${NoteAttachmentRef.placeholder}\n');
    expect(made.attachments.single, isA<NoteImageRef>());
    expect(made.isHidden, isFalse);
    expect(made.createdAt, DateTime(2026, 12, 25, 16, 40));
    expect(find.text('Added to a new note'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(notes.byId(made.id), isNull);
  });

  testWidgets('Undo leaves a new note written in since, and says so', (
    tester,
  ) async {
    await _pump(tester);
    final before = {for (final note in notes.allNotes) note.id};
    await _attach(tester, [_photo]);
    await tester.tap(find.byKey(const ValueKey('kapy-ai-quick-1')));
    await tester.pumpAndSettle();
    final made = [
      for (final note in notes.allNotes)
        if (!before.contains(note.id)) note,
    ].single;
    notes.updateDocument(
      made.id,
      '${made.body}Receipt for the bike',
      made.formats,
      made.attachments,
    );

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(notes.byId(made.id)?.body, endsWith('Receipt for the bike'));
    expect(
      find.text('The note has changed since, so this can’t be undone'),
      findsOneWidget,
    );
  });

  testWidgets('a file that is no longer on the device says so, and stays in '
      'the composer', (tester) async {
    ai.noteMediaRefusal = '“IMG_2041.jpg” isn’t on this device any more.';
    await _pump(tester);
    final before = notes.allNotes.length;
    await _attach(tester, [_photo]);
    await tester.tap(find.byKey(const ValueKey('kapy-ai-quick-1')));
    await tester.pumpAndSettle();
    expect(
      find.text('“IMG_2041.jpg” isn’t on this device any more.'),
      findsOneWidget,
    );
    expect(notes.allNotes.length, before);
    expect(find.byKey(const ValueKey('kapy-ai-quick')), findsOneWidget);
  });
}
