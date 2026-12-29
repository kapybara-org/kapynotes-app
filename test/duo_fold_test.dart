import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/talk_in_build.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow, PhonePinnedCards;
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'support/note_driver.dart';
import 'test_fonts.dart';

/// The iPhone Duo folding and opening (KAPY-136, Paper p-E-0): the outer
/// display has the phone's layout, the inner one the regular layout, and
/// what is open stays open across the fold, unfold a to d.

class DuoTestStore extends LocalStore {
  DuoTestStore() : super(fileName: 'duo-fold-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

typedef _Window = ({Size size, FakeViewPadding padding});

/// The outer display, its status column on the right.
const _folded = (
  size: Size(466, 678),
  padding: FakeViewPadding(right: 84, bottom: 34),
);

/// The inner display on its side, and upright.
const _sideways = (
  size: Size(951, 669),
  padding: FakeViewPadding(right: 84, bottom: 34),
);
const _upright = (
  size: Size(669, 951),
  padding: FakeViewPadding(top: 82, bottom: 34),
);

const _windowMaterial = MethodChannel('kapynotes/window_material');

late DuoTestStore store;
late NotesStore notes;
late LayoutPrefs prefs;
late FakeKapyAi ai;

final _rail = find.byType(TouchRail);
final _bar = find.byKey(const ValueKey('phone-bar'));
final _desktopRail = find.byType(SpacesRail);
final _sheet = find.byKey(const ValueKey('kapy-ai-sheet'));
final _panel = find.byKey(const ValueKey('kapy-ai-panel'));
final _editor = find.byType(NoteEditor);

Future<void> _window(WidgetTester tester, _Window window) async {
  tester.view.physicalSize = window.size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = window.padding;
  tester.view.viewPadding = window.padding;
  await tester.pumpAndSettle();
}

Future<void> _pump(
  WidgetTester tester,
  _Window window, {
  TargetPlatform platform = TargetPlatform.iOS,
  FolderStore? folders,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  addTearDown(tester.view.reset);
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  tester.view.physicalSize = window.size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = window.padding;
  tester.view.viewPadding = window.padding;
  await notes.load();
  prefs.load();
  final shortcuts = ShortcutPrefs(store)..load();
  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: prefs,
      shortcuts: shortcuts,
      kapyAi: ai,
      folders: folders,
    ),
  );
  await tester.pumpAndSettle();
  final back = find.byKey(const ValueKey('note-back'));
  if (_rail.evaluate().isEmpty &&
      _desktopRail.evaluate().isEmpty &&
      back.evaluate().isNotEmpty) {
    await tester.tap(back);
    await tester.pumpAndSettle();
  }
}

/// Whether a note has the caret and the keyboard is up for it.
bool _typing(WidgetTester tester) =>
    (FocusManager.instance.primaryFocus?.debugLabel?.startsWith(
          'note-editor',
        ) ??
        false) &&
    tester.testTextInput.isVisible;

void main() {
  late bool wasAvailable;

  setUpAll(loadTestFonts);

  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
    store = DuoTestStore();
    notes = NotesStore(store, now: () => DateTime(2026, 11, 19, 9, 41));
    prefs = LayoutPrefs(store);
    ai = FakeKapyAi();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_windowMaterial, (call) async => false);
    notes.create(body: 'Quote for the deck\n40 seats x 12 = 480');
    notes.create(body: 'Call with Arjun\nPricing page by Friday');
  });

  tearDown(() {
    kapyAiAvailable = wasAvailable;
    ai.dispose();
  });

  testWidgets('folded is the phone; open, sideways or upright, is the '
      'rail beside the list and the note', (tester) async {
    await _pump(tester, _folded);
    expect(_bar, findsOneWidget);
    expect(_rail, findsNothing);

    for (final open in [_sideways, _upright]) {
      await _window(tester, open);
      expect(_bar, findsNothing);
      expect(_rail, findsOneWidget);
      expect(_desktopRail, findsNothing);
      expect(tester.getSize(_rail).width, 76);
      expect(find.widgetWithText(NoteRow, 'Call with Arjun'), findsOneWidget);
      expect(_editor, findsOneWidget);
      // The note stops at the status column, sideways.
      expect(
        tester.getRect(_editor).right,
        lessThanOrEqualTo(open.size.width - open.padding.right),
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('unfold a: from the list, the list and the last note, with '
      'no keyboard', (tester) async {
    await _pump(tester, _folded);
    expect(_editor, findsNothing);
    await _window(tester, _sideways);
    expect(find.widgetWithText(NoteRow, 'Call with Arjun'), findsOneWidget);
    expect(_editor, findsOneWidget);
    expect(_typing(tester), isFalse);

    // Folded again, nothing was opened, so the list is back.
    await _window(tester, _folded);
    expect(_bar, findsOneWidget);
    expect(_editor, findsNothing);
  });

  testWidgets('the list button hides the list, and the next unfold shows it '
      'again', (tester) async {
    await _pump(tester, _sideways);
    final row = find.widgetWithText(NoteRow, 'Call with Arjun');
    expect(row, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('note-list')));
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    expect(tester.getRect(_editor).left, lessThan(76 + 40));
    await _window(tester, _folded);
    await _window(tester, _sideways);
    expect(row, findsOneWidget);
  });

  testWidgets('unfold b: typing, the same note keeps its caret and the '
      'keyboard; folded again, it stays on screen', (tester) async {
    await _pump(tester, _folded);
    await tester.tap(find.widgetWithText(NoteRow, 'Call with Arjun'));
    await tester.pumpAndSettle();
    await tester.showNoteKeyboard();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'Call with Arjun\nPricing page by Friday, annual plan first',
        selection: TextSelection.collapsed(offset: 30),
      ),
    );
    await tester.pumpAndSettle();
    final editor = tester.state<NoteEditorState>(_editor);
    expect(_typing(tester), isTrue);

    await _window(tester, _sideways);
    expect(tester.state<NoteEditorState>(_editor), same(editor));
    expect(_typing(tester), isTrue);
    final value = NoteDriver(tester).value;
    expect(value.text, contains('annual plan first'));
    expect(value.selection, const TextSelection.collapsed(offset: 30));

    await _window(tester, _folded);
    expect(_bar, findsNothing, reason: 'the note stays over the list');
    expect(tester.state<NoteEditorState>(_editor), same(editor));
    expect(_typing(tester), isTrue);
  });

  testWidgets('unfold b, when the fold closes the keyboard\'s connection: the '
      'caret comes back where it was', (tester) async {
    await _pump(tester, _folded);
    await tester.tap(find.widgetWithText(NoteRow, 'Call with Arjun'));
    await tester.pumpAndSettle();
    await tester.showNoteKeyboard();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'Call with Arjun\nPricing page by Friday, annual plan first',
        selection: TextSelection.collapsed(offset: 30),
      ),
    );
    await tester.pumpAndSettle();

    tester.view.physicalSize = _sideways.size;
    tester.view.padding = _sideways.padding;
    tester.view.viewPadding = _sideways.padding;
    await tester.pump();
    tester.testTextInput.closeConnection();
    await tester.pump();
    expect(_typing(tester), isFalse);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(_typing(tester), isTrue);
    expect(
      NoteDriver(tester).value.selection,
      const TextSelection.collapsed(offset: 30),
    );
  });

  testWidgets('unfold b: a field tapped as the caret comes back keeps it', (
    tester,
  ) async {
    await _pump(tester, _folded);
    await tester.tap(find.widgetWithText(NoteRow, 'Call with Arjun'));
    await tester.pumpAndSettle();
    await tester.showNoteKeyboard();

    tester.view.physicalSize = _sideways.size;
    tester.view.padding = _sideways.padding;
    tester.view.viewPadding = _sideways.padding;
    await tester.pump();
    tester.testTextInput.closeConnection();
    await tester.pump();
    final search = find.byKey(const ValueKey('sidebar-search-field'));
    await tester.tap(search.first);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(_typing(tester), isFalse);
    expect(FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()));
  });

  testWidgets('unfold c: one Kapy AI, its question kept, from the sheet to '
      'the panel and back', (tester) async {
    await _pump(tester, _folded);
    await tester.tap(find.widgetWithText(NoteRow, 'Call with Arjun'));
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kapy-note-pill-ask')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sum it up'));
    await tester.pumpAndSettle();
    ai.set(answering: false);
    await tester.pumpAndSettle();
    ai.calls.clear();
    expect(_sheet, findsOneWidget);
    final composer = find.descendant(
      of: _panel,
      matching: find.byType(EditableText),
    );
    await tester.enterText(composer, 'What is left on this call?');
    await tester.pumpAndSettle();

    await _window(tester, _sideways);
    expect(_sheet, findsNothing);
    expect(_panel, findsOneWidget);
    expect(
      tester.widget<EditableText>(composer).controller.text,
      'What is left on this call?',
    );
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'kapy-ai-composer',
      reason: 'the question being typed keeps the keyboard',
    );
    await tester.tap(find.byKey(const ValueKey('kapy-ai-send')));
    await tester.pumpAndSettle();
    expect(ai.calls.where((call) => call.startsWith('ask:')), hasLength(1));

    await _window(tester, _folded);
    expect(_sheet, findsOneWidget);
    expect(_panel, findsOneWidget);
    await _window(tester, _sideways);
    expect(_sheet, findsNothing);
    expect(_panel, findsOneWidget);
    expect(ai.calls.where((call) => call.startsWith('ask:')), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('unfold d: Settings stays open on its page, from a sheet to a '
      'centred card and back', (tester) async {
    final settings = find.byKey(const ValueKey('settings-sheet'));
    await _pump(tester, _folded);
    await tester.tap(find.byKey(const ValueKey('phone-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    expect(find.text('Dark'), findsWidgets);
    expect(tester.getSize(settings).width, 466);
    expect(tester.getRect(find.text('Dark').first).right, lessThan(382));

    await _window(tester, _sideways);
    expect(settings, findsOneWidget);
    expect(find.text('Dark'), findsWidgets);
    expect(_rail, findsOneWidget);
    expect(tester.getSize(settings).width, 540);
    expect(tester.getCenter(settings).dx, 867 / 2);

    await _window(tester, _folded);
    expect(settings, findsOneWidget);
    expect(find.text('Dark'), findsWidgets);
    expect(tester.getSize(settings).width, 466);
    expect(tester.takeException(), isNull);
  });

  for (final shows in [true, false]) {
    testWidgets('Talk is in the panel only while the server lets the account '
        'talk (${shows ? 'it does' : 'it does not'}); the window asks at '
        'launch and each time it comes back', (tester) async {
      ai.talkShows = shows;
      await _pump(tester, _sideways);
      expect(ai.talkChecks, 1);
      await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);
      expect(
        find.byKey(const ValueKey('kapy-talk')),
        shows ? findsOneWidget : findsNothing,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(ai.talkChecks, 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('a build without talking has no Talk in the panel, even with '
      'the server letting the account talk', (tester) async {
    talkInBuild = false;
    addTearDown(() => talkInBuild = true);
    ai.talkShows = true;
    await _pump(tester, _sideways);
    await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
    await tester.pumpAndSettle();
    expect(_panel, findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-talk')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets("the rail's Kapy AI makes the panel's chat the large view, in "
      'place of the list and the note', (tester) async {
    await _pump(tester, _sideways);
    await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
    await tester.pumpAndSettle();
    expect(_panel, findsOneWidget);
    final beside = tester.getRect(_panel);
    await tester.tap(find.byKey(const ValueKey('touch-rail-kapyAi')));
    await tester.pumpAndSettle();
    expect(_panel, findsOneWidget);
    final large = find.byKey(const ValueKey('kapy-ai-large'));
    expect(large, findsOneWidget);
    // It starts where the list did, at the rail, and has no sheet of its
    // own: a tablet's large view is the window's.
    expect(tester.getRect(large).left, beside.left);
    expect(find.byKey(const ValueKey('kapy-ai-large-sheet')), findsNothing);
    expect(find.byKey(const ValueKey('kapy-ai-large-chats')), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-ai-large-header')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('kapy-ai-new-chat')),
      findsOneWidget,
      reason: 'New chat is the chats column\'s alone',
    );
    expect(find.byKey(const ValueKey('kapy-ai-chats')), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.getRect(_panel).right, 951 - 84);
    tester.view.viewInsets = const FakeViewPadding(bottom: 228);
    await tester.pumpAndSettle();
    // With nothing typed, Talk holds Ask's place at the field's end.
    expect(
      tester.getRect(find.byKey(const ValueKey('kapy-talk'))).bottom,
      lessThanOrEqualTo(669 - 228),
    );
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();

    // Back to the panel puts it beside the note again.
    await tester.tap(find.byKey(const ValueKey('kapy-ai-panel-view')));
    await tester.pumpAndSettle();
    expect(large, findsNothing);
    expect(tester.getRect(_panel), beside);
    await tester.tap(find.byKey(const ValueKey('touch-rail-kapyAi')));
    await tester.pumpAndSettle();
    expect(large, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('touch-rail-notes')));
    await tester.pumpAndSettle();
    expect(_panel, findsNothing);
  });

  testWidgets("upright, narrower than a computer's large view, the rail's "
      'Kapy AI still draws the large view in place of the list and the note', (
    tester,
  ) async {
    await _pump(tester, _upright);
    await tester.tap(find.byKey(const ValueKey('touch-rail-kapyAi')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kapy-ai-large')), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-ai-large-chats')), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-ai-panel-view')), findsOneWidget);
  });

  testWidgets("in the large view, the open chat is the chats' picked row, "
      'and its More renames it or deletes it in the header', (tester) async {
    final at = DateTime(2026, 11, 19, 9, 30);
    final chat = KapyChat(
      id: 'arjun',
      title: 'What is left on Call with Arjun',
      createdAt: at,
      updatedAt: at,
      model: KapyModel.cloud,
    );
    ai.chatList = [chat];
    await _pump(tester, _sideways);
    await tester.tap(find.byKey(const ValueKey('touch-rail-kapyAi')));
    await tester.pumpAndSettle();
    ai.openChat(chat.id);
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('kapy-ai-chat-arjun'));
    expect(row, findsOneWidget);
    expect(
      tester
          .widget<Material>(
            find.ancestor(of: row, matching: find.byType(Material)).first,
          )
          .color,
      isNot(Colors.transparent),
    );
    final title = find.byKey(const ValueKey('kapy-ai-chat-title'));
    expect(
      find.descendant(
        of: title,
        matching: find.text(chat.title),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    final more = find.byKey(const ValueKey('kapy-ai-chat-more'));
    expect(tester.getSize(more).shortestSide, greaterThanOrEqualTo(44));

    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kapy-ai-chat-rename')));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('kapy-ai-chat-title-field'));
    expect(field, findsOneWidget);
    await tester.enterText(field, '  Arjun follow-ups ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(ai.calls, contains('renameChat:arjun:Arjun follow-ups'));
    expect(field, findsNothing);

    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kapy-ai-chat-delete')));
    await tester.pumpAndSettle();
    expect(
      find.text('Delete this chat? This can’t be undone.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(ai.calls, isNot(contains('deleteChat:arjun')));

    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kapy-ai-chat-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kapy-ai-chat-delete')));
    await tester.pumpAndSettle();
    expect(ai.calls, contains('deleteChat:arjun'));
    expect(row, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets("Folders open is the tree with the chosen folder's notes under "
      "it; folded, that folder is the phone's own page", (tester) async {
    final folders = FolderStore(store);
    await folders.load();
    final work = folders.create('Work')!;
    folders.file([
      for (final note in notes.notes)
        if (note.body.startsWith('Call')) note.id,
    ], work.id);
    await _pump(tester, _sideways, folders: folders);
    await tester.tap(find.byKey(const ValueKey('touch-rail-folders')));
    await tester.pumpAndSettle();
    final below = find.byKey(const ValueKey('folders-below-heading'));
    expect(below, findsNothing);
    await tester.tap(find.byKey(ValueKey('folder-${work.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('folder-${work.id}')), findsOneWidget);
    expect(below, findsOneWidget);
    expect(
      find.descendant(of: below, matching: find.text('Work')),
      findsOneWidget,
    );
    final call = find.widgetWithText(NoteRow, 'Call with Arjun');
    expect(call, findsOneWidget);
    expect(
      find.descendant(
        of: call,
        matching: find.textContaining('Work', findRichText: true),
      ),
      findsNothing,
      reason: 'the heading over the card already names the folder',
    );
    expect(find.widgetWithText(NoteRow, 'Quote for the deck'), findsNothing);
    expect(_rail, findsOneWidget);

    await _window(tester, _folded);
    expect(_rail, findsNothing);
    await tester.tap(find.byKey(const ValueKey('note-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('phone-folder-${work.id}')), findsOneWidget);
    expect(below, findsNothing);
    expect(find.byKey(ValueKey('folder-${work.id}')), findsNothing);
    expect(find.widgetWithText(NoteRow, 'Call with Arjun'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test("pinned cards keep about a phone card's width in the list column", () {
    expect(PhonePinnedCards.cardWidth(300, 16, count: 7, regular: true), 160);
    expect(PhonePinnedCards.cardWidth(260, 12, count: 1, regular: true), 150);
    expect(
      PhonePinnedCards.cardWidth(300, 16, count: 7, regular: true, large: true),
      PhonePinnedCards.cardWidth(300, 16, count: 7, large: true),
    );
  });

  group('which layout a window gets', () {
    for (final (name, window, platform, layout) in [
      (
        'an iPad upright',
        (size: const Size(820, 1180), padding: FakeViewPadding.zero),
        TargetPlatform.iOS,
        'desktop',
      ),
      (
        'an iPad on its side',
        (size: const Size(1180, 820), padding: FakeViewPadding.zero),
        TargetPlatform.iOS,
        'desktop',
      ),
      (
        'an iPad in half of Split View',
        (size: const Size(678, 1024), padding: FakeViewPadding.zero),
        TargetPlatform.iOS,
        'regular',
      ),
      (
        'an iPhone Pro Max on its side, as before',
        (
          size: const Size(956, 440),
          padding: const FakeViewPadding(left: 62, right: 62, bottom: 21),
        ),
        TargetPlatform.iOS,
        'desktop',
      ),
      (
        'an Android tablet',
        (size: const Size(1280, 800), padding: FakeViewPadding.zero),
        TargetPlatform.android,
        'desktop',
      ),
      (
        'an iPhone SE on its side, as before',
        (
          size: const Size(667, 375),
          padding: const FakeViewPadding(bottom: 21),
        ),
        TargetPlatform.iOS,
        'phone',
      ),
      (
        'a Mac window as wide as the Duo',
        (size: const Size(951, 669), padding: FakeViewPadding.zero),
        TargetPlatform.macOS,
        'desktop',
      ),
      (
        'a Mac window narrower than a phone',
        (size: const Size(466, 678), padding: FakeViewPadding.zero),
        TargetPlatform.macOS,
        'desktop',
      ),
    ]) {
      testWidgets('$name: $layout', (tester) async {
        await _pump(tester, window, platform: platform);
        expect(_rail, layout == 'regular' ? findsOneWidget : findsNothing);
        expect(
          _desktopRail,
          layout == 'desktop' ? findsOneWidget : findsNothing,
        );
        expect(_bar, layout == 'phone' ? findsOneWidget : findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
