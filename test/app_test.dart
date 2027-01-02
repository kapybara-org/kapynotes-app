import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart'
    show
        PointerDeviceKind,
        kBackMouseButton,
        kMiddleMouseButton,
        kSecondaryButton;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart'
    show CameraPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/audio/recording_controls.dart';
import 'package:kapy_notes/audio/voice_recording_controller.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/deep_links.dart';
import 'package:kapy_notes/core/desktop_integration.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/quick_capture.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/status_bar.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/ui/command_menu.dart';
import 'package:kapy_notes/data/usage_counts.dart';
import 'package:kapy_notes/data/auto_titles.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/clean_copies.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/editor_workspace.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_folds.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/print/print_fonts.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:kapy_notes/core/system_region.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/time_zones.dart';
import 'package:kapy_notes/data/writing_streak.dart';
import 'package:kapy_notes/data/kapy_peek_day.dart';
import 'package:kapy_notes/ui/kapy_cursor_peek.dart';
import 'package:kapy_notes/images/camera_capture.dart';
import 'package:kapy_notes/images/image_picker.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart'
    show ImagePickerPlatform, MediaOptions, XFile;
import 'package:plugin_platform_interface/plugin_platform_interface.dart'
    show MockPlatformInterfaceMixin;
import 'package:kapy_notes/speech/summarizer.dart';
import 'package:kapy_notes/speech/transcriber.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/presence.dart';
import 'package:kapy_notes/sync/sharing.dart';
import 'package:kapy_notes/sync/space_keyring.dart';
import 'package:kapy_notes/sync/sync_service.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/sync/trust.dart';
import 'package:kapy_notes/ui/checklist_pie.dart';
import 'package:kapy_notes/ui/compact_icon_button.dart';
import 'package:kapy_notes/ui/context_menu.dart';
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/draw/drawing_canvas.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/task_details_chrome.dart';
import 'package:kapy_notes/ui/editor/note_sliver.dart' show RenderNoteLine;
import 'package:kapy_notes/ui/editor/note_footer.dart';
import 'package:kapy_notes/ui/editor/note_header.dart';
import 'package:kapy_notes/ui/editor/results_gutter.dart';
import 'package:kapy_notes/ui/editor_panes.dart';
import 'package:kapy_notes/ui/empty_state.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';
import 'package:kapy_notes/ui/home_page.dart';
import 'package:kapy_notes/ui/import/import_notes.dart';
import 'package:kapy_notes/ui/keycap.dart';
import 'package:kapy_notes/ui/reminders/when_picker.dart' show WhenPicker;
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/core/window_material.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/tasks/task_choice_cards.dart' show taskText;
import 'package:kapy_notes/ui/tasks/task_marks.dart' show TaskTick;
import 'package:kapy_notes/ui/tasks/tasks_screen.dart';
import 'package:kapy_notes/ui/tasks/tasks_sidebar.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:kapy_notes/ui/settings_search.dart' show SettingsFlashLayer;
import 'package:kapy_notes/ui/note_tabs.dart';
import 'package:kapy_notes/ui/chrome_capsule.dart'
    show CapsuleButton, ChromeCapsule, FirstFit;
import 'package:kapy_notes/ui/window_pane.dart' show WindowPane;
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:kapy_notes/ui/sidebar_days.dart';
import 'package:kapy_notes/ui/back_forward.dart';
import 'package:kapy_notes/ui/floating_glass.dart';
import 'package:kapy_notes/ui/focus_ring.dart' show FocusRingTarget;
import 'package:kapy_notes/ui/notebook_page.dart' show NotebookPage;
import 'package:kapy_notes/ui/notebook_tree.dart' show NotebookTree;
import 'package:kapy_notes/ui/recaps/recap_rail.dart';
import 'package:kapy_notes/ui/sidebar_timestamp.dart';
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:kapy_notes/ui/split_view.dart' show PageStart;
import 'package:kapy_notes/ui/tag_colours.dart' show TagDots;
import 'package:kapy_notes/ui/tag_ui.dart';
import 'package:kapy_notes/ui/page_pane.dart';
import 'package:kapy_notes/ui/page_toolbar.dart';
import 'package:kapy_notes/ui/phone_bar_edge.dart';
import 'package:kapy_notes/ui/phone_home_header.dart';
import 'package:kapy_notes/ui/phone_tab_row.dart';
import 'package:kapy_notes/ui/window_drag_area.dart';

import 'audio/voice_recording_controller_test.dart'
    show FakeRecordingControls, FakeVoiceRecorder;
import 'kapy_icon_finder.dart';
import 'images/fake_camera.dart';
import 'note_editor_test.dart' show sendShortcut;
import 'quick_capture_test.dart' show stubLaunchIntent;
import 'support/ask_bar.dart' show openPageFilters;
import 'support/back_forward.dart';
import 'support/clock.dart';
import 'support/confirm_buttons.dart';
import 'support/haptics.dart';
import 'support/note_driver.dart';
import 'sync/fake_server.dart';
import 'test_fonts.dart';

/// A store that never touches the filesystem, so tests stay hermetic.
class MemoryStore extends LocalStore {
  MemoryStore() : super(fileName: 'test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  /// Writes straight through: no delay timer to outlive the test.
  @override
  void put(String key, Object? value) => data[key] = value;

  /// Still asks for [flush], so a note switch reaches a store that logs its
  /// writes, and leaves [writes] as it was: this store has no disk to wait on.
  @override
  void putNow(String key, Object? value) {
    data[key] = value;
    unawaited(flush());
  }
}

class DeferredMemoryStore extends MemoryStore {
  final Completer<void> _loadCompleter = Completer<void>();

  @override
  Future<void> load() => _loadCompleter.future;

  void completeLoad() => _loadCompleter.complete();
}

late MemoryStore store;
late NotesStore notes;
late LayoutPrefs prefs;
late RatesRepository rates;
late ShortcutPrefs shortcuts;

/// What the window answers when asked to put a blurred desktop behind the
/// Flutter view. True is a runner that can; false is Windows 10 without the
/// composition attribute, or no runner at all.
bool windowGlassAvailable = true;

/// The material the window was last asked for, or null if it was never asked.
bool? windowGlassRequested;

/// The amount that went with it. The window needs this as well as the flag:
/// the blur material has a body of its own, and thinning only the tints
/// Flutter paints leaves it in place.
double? windowGlassAmount;

/// Each light or dark the Windows title bar was asked for, in order: true is
/// dark.
final titleBarsRequested = <bool>[];

const _windowMaterialChannel = MethodChannel('kapynotes/window_material');

/// An iPhone held on its side, which has the desktop layout.
const _sideways = Size(956, 440);

Future<void> pumpApp(
  WidgetTester tester, {
  Size size = const Size(1100, 760),
  DesktopIntegration? desktopIntegration,
  bool sidebarVisible = true,
  bool firstRun = false,
  HiddenNotesGate? hiddenNotesGate,
  ImageFileAcquirer? imageAcquirer,
  MediaFileAcquirer? phoneCameraAcquirer,
  Account? account,
  TagStore? tags,
  FolderStore? folders,
  NoteDayStore? days,
  TitleModel titleModel = const NoTitleModel('Not in tests'),
  VoiceRecordingController? recording,
  TaskLibrary? tasks,
  TextScaler? textScaler,
  UsageCounts? usage,
  DeepLinks? deepLinks,
}) async {
  // Almost everything here speaks for somebody who has opened the app before,
  // and they have already met the welcome note. The tests about a genuinely
  // new install ask for one instead of every other test inheriting it.
  if (!firstRun) store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  // The first-run steps over it have tests of their own.
  store.data[Onboarding.setupKey] = true;
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);

  await notes.load();
  prefs.load();
  // Most of this suite speaks for somebody who has used the app before, and
  // they have opened the notes list at some point. A new install now starts
  // with it closed, which is asserted where it belongs rather than assumed
  // by every test that happens to look at the sidebar.
  if (prefs.sidebarVisible != sidebarVisible) prefs.toggleSidebar();
  shortcuts.load();
  final app = KapyNotesApp(
    store: store,
    notes: notes,
    rates: rates,
    prefs: prefs,
    shortcuts: shortcuts,
    desktopIntegration: desktopIntegration,
    hiddenNotesGate: hiddenNotesGate,
    imageAcquirer: imageAcquirer,
    phoneCameraAcquirer: phoneCameraAcquirer,
    account: account,
    tags: tags,
    folders: folders,
    days: days,
    titleModel: titleModel,
    recording: recording,
    tasks: tasks,
    usage: usage,
    deepLinks: deepLinks,
  );
  await tester.pumpWidget(
    textScaler == null
        ? app
        : Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: textScaler),
              child: app,
            ),
          ),
  );
  await tester.pumpAndSettle();
}

/// Names every note the same, at once.
class _InstantTitles implements TitleModel {
  _InstantTitles(this.title);

  final String title;
  int asked = 0;

  @override
  Future<String?> unavailableReason() async => null;

  @override
  Future<String> name({
    required String instructions,
    required String prompt,
  }) async {
    asked++;
    return title;
  }
}

/// A model whose answer arrives when the test gives it.
class _LaterTitles implements TitleModel {
  final List<Completer<String>> asked = [];

  @override
  Future<String?> unavailableReason() async => null;

  @override
  Future<String> name({required String instructions, required String prompt}) {
    asked.add(Completer<String>());
    return asked.last.future;
  }
}

class _HiddenGate implements HiddenNotesGate {
  _HiddenGate({this.allowConfigure = true, this.allowUnlock = true});

  bool allowConfigure;
  bool allowUnlock;
  int configureCalls = 0;
  int unlockCalls = 0;

  @override
  Future<bool> ensureConfigured(BuildContext context) async {
    configureCalls++;
    return allowConfigure;
  }

  @override
  Future<bool> unlock(BuildContext context) async {
    unlockCalls++;
    return allowUnlock;
  }

  @override
  Future<bool> isConfigured() async => true;

  @override
  Future<bool> usesPin() async => false;

  @override
  Future<bool> changePin(BuildContext context) async => false;
}

/// The [TextField] of the note the editor is currently showing.
NoteField openNoteField(WidgetTester tester) => tester.widget<NoteField>(
  find.descendant(of: find.byType(NoteEditor), matching: noteField),
);

/// What that note says, without the blank line the editor keeps below it to
/// type into. Leading whitespace is left alone: list indentation is content.
String openNoteBody(WidgetTester tester) =>
    openNoteField(tester).controller.text.trimRight();

/// The text field of the note in the pane at [index], counting from the left.
NoteField fieldInPane(WidgetTester tester, int index) =>
    tester.widget<NoteField>(
      find.descendant(
        of: find.byType(EditorPaneFrame).at(index),
        matching: noteField,
      ),
    );

/// What the note in the pane at [index] says, read as [openNoteBody] reads.
String bodyInPane(WidgetTester tester, int index) =>
    fieldInPane(tester, index).controller.text.trimRight();

/// The way into settings on every layout: the rail's gear beside a wide
/// window's notes list, and the notes list's labelled row everywhere else.
Finder settingsAffordance() => find.byWidgetPredicate(
  (widget) =>
      widget.key == const ValueKey('rail-settings') ||
      widget.key == const ValueKey('sidebar-settings'),
);

/// The empty state's own New note, rather than the one over the notes list.
Finder emptyStateNewNote() => find.descendant(
  of: emptyPage,
  matching: find.byKey(const ValueKey('empty-new-note')),
);

/// The name of the space the notes list is showing, in the bar over it.
String? spaceTitle(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('sidebar-space-title'))).data;

/// How many notes that space holds, beside its name.
/// The count in the space title's tooltip, "2" of "2 notes".
String? spaceCount(WidgetTester tester) => tester
    .widget<Tooltip>(
      find.ancestor(
        of: find.byKey(const ValueKey('sidebar-space-title')),
        matching: find.byType(Tooltip),
      ),
    )
    .message
    ?.split(' ')
    .first;

/// Finds the notes-list toolbar action without coupling tests to the shortcut
/// suffix that its hover tooltip now teaches.
Finder notesToggleWithLabel(String label) => find.byWidgetPredicate(
  (widget) => widget is Tooltip && (widget.message ?? '').startsWith(label),
);

/// Puts the notes list on screen, wherever this layout keeps it.
///
/// The toolbar button says which state it is in, and it is the same button on
/// a window with the list closed and on a phone with the drawer shut.
/// Opens every folded card on Home's timeline, top card first, so the
/// notes of earlier weeks, months and years are on the list.
Future<void> openEarlierCards(WidgetTester tester) async {
  while (true) {
    final folded = find.byWidgetPredicate(
      (widget) =>
          widget is RecapPeriodCard && !widget.open ||
          widget is PeriodFoldRow && !widget.open,
    );
    if (folded.evaluate().isEmpty) return;
    await tester.tap(folded.first);
    await tester.pumpAndSettle();
  }
}

Future<void> showNotesList(WidgetTester tester) async {
  // A phone's list is under the page it opened on.
  final back = find.byKey(const ValueKey('note-back'));
  if (back.evaluate().isNotEmpty) {
    await tester.tap(back);
    await tester.pumpAndSettle();
    return;
  }
  final open = notesToggleWithLabel(showListWords);
  if (open.evaluate().isEmpty) return;
  await tester.tap(open.first);
  await tester.pumpAndSettle();
}

/// Opens the note on [row] in a tab behind, with a middle click.
Future<void> openBehind(WidgetTester tester, Finder row) async {
  await tester.tap(
    row,
    buttons: kMiddleMouseButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
}

/// Opens Home's whole Pinned list from View all.
Future<void> viewAllPinned(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('sidebar-view-all-pinned')));
  await tester.pumpAndSettle();
}

/// Opens a phone's Drawings, a place in the Notebooks sidebar.
Future<void> openPhoneDrawings(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('sidebar-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('sidebar-place-drawings')));
  await tester.pumpAndSettle();
}

/// Rests the pointer on a note in the list, where the desktop list shows the
/// note's actions button.
/// [title]'s row in the list, rather than its pinned tile over it.
Finder inDay(String title) => find.byWidgetPredicate(
  (widget) =>
      widget is NoteRow &&
      widget.style != NoteRowStyle.tile &&
      widget.note.title == title,
);

Future<TestGesture> hoverNote(WidgetTester tester, String noteId) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(
    location: tester.getCenter(
      find
          .byWidgetPredicate(
            (w) =>
                w is NoteRow &&
                w.note.id == noteId &&
                w.style != NoteRowStyle.tile,
          )
          .first,
    ),
  );
  await tester.pumpAndSettle();
  return mouse;
}

/// Add notes on [folder]'s phone page, from its ···: a phone's pages have
/// no search well to carry a button of their own.
Future<void> openAddNotes(WidgetTester tester, Folder folder) async {
  await tester.tap(find.byKey(const ValueKey('page-list-more')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('notebook-add-${folder.id}')));
  await tester.pumpAndSettle();
}

/// Opens the page's More menu and picks [value] from it.
Future<void> pickPageAction(WidgetTester tester, String value) async {
  await tester.tap(find.byKey(const ValueKey('page-more')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('page-more-$value')));
  await tester.pumpAndSettle();
}

Future<void> openPhoneFilters(WidgetTester tester) async {
  if (find.byKey(const ValueKey('phone-filter-row')).evaluate().isEmpty &&
      find.byKey(const ValueKey('notes-view')).evaluate().isEmpty) {
    await openPageFilters(tester);
  }
}

Future<void> putPhoneFiltersAway(WidgetTester tester) async {
  if (find.byKey(const ValueKey('phone-filter-row')).evaluate().isNotEmpty) {
    await openPageFilters(tester);
  }
}

/// The selected pill under the title while a filter narrows the list.
Finder get phoneFilteredChip => find.byKey(const ValueKey('notes-filter-chip'));

/// Chooses [show] in the View menu beside the rail, or a phone's filter.
Future<void> showInFilter(WidgetTester tester, NotesShow show) async {
  await openPhoneFilters(tester);
  final view = find.byKey(const ValueKey('notes-view'));
  await tester.tap(
    view.evaluate().isEmpty
        ? find.byKey(const ValueKey('sidebar-notes-filter'))
        : view,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('notes-filter-${show.name}')));
  await tester.pumpAndSettle();
}

Future<void> openNoteActions(WidgetTester tester, String noteId) async {
  final mouse = await hoverNote(tester, noteId);
  await tester.tap(find.byKey(ValueKey('note-actions-$noteId')));
  await mouse.removePointer();
  await tester.pumpAndSettle();
}

Future<void> pressShortcut(
  WidgetTester tester,
  ShortcutBinding binding, {
  bool settle = true,
}) async {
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
  await tester.sendKeyDownEvent(binding.logicalKey);
  await tester.sendKeyUpEvent(binding.logicalKey);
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
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

/// Opens settings and selects [section].
Future<void> openSettings(
  WidgetTester tester, {
  SettingsSection section = SettingsSection.appearance,
}) async {
  await showNotesList(tester);
  await tester.tap(settingsAffordance().first);
  await tester.pumpAndSettle();
  // A narrow window stacks every section in one list, with no sidebar.
  final row = find.byKey(ValueKey('settings-section-${section.name}'));
  if (row.evaluate().isEmpty) return;
  await tester.tap(row);
  await tester.pumpAndSettle();
}

/// The page with nothing open on it, rather than an empty list.
final Finder emptyPage = find.byWidgetPredicate(
  (widget) => widget is EmptyState && !widget.inList,
  description: 'the empty page',
);

String _dayKey(DateTime day) => '${day.year}-${day.month}-${day.day}';

/// Opens the row's day navigator, where it is shut.
/// Brings a folded toolbar row back, as a pointer coming to it does, so
/// the tabs show again once the page has been scrolled down.
Future<void> unfoldRow(WidgetTester tester) async {
  final folded = find.byKey(const ValueKey('note-tabs-folded'));
  if (folded.evaluate().isEmpty) return;
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.moveTo(tester.getCenter(folded));
  await tester.pumpAndSettle();
  expect(folded, findsNothing);
}

Future<void> openDayNavigator(WidgetTester tester) async {
  if (find.byKey(const ValueKey('day-navigator')).evaluate().isNotEmpty) {
    return;
  }
  await tester.tap(find.byKey(const ValueKey('day-strip-date')));
  await tester.pumpAndSettle();
}

/// Opens the navigator's month on [day]'s, paging from the day shown.
Future<Finder> openDayMonth(WidgetTester tester, DateTime day) async {
  await openDayNavigator(tester);
  await tester.tap(find.byKey(const ValueKey('day-strip-month')));
  await tester.pumpAndSettle();
  final navigator = tester.widget<DayNavigator>(find.byType(DayNavigator));
  final shown = navigator.picked ?? navigator.today;
  final cell = find.byKey(ValueKey('day-month-${_dayKey(day)}'));
  for (var page = 0; page < 24 && cell.evaluate().isEmpty; page++) {
    await tester.tap(
      find.byKey(
        ValueKey(day.isBefore(shown) ? 'day-month-back' : 'day-month-forward'),
      ),
    );
    await tester.pumpAndSettle();
  }
  return cell;
}

/// Picks [day] in the row's day navigator as a person would: one of its
/// three days, or from its month where the day is further off.
Future<void> pickDay(WidgetTester tester, DateTime day) async {
  await openDayNavigator(tester);
  final cell = find.byKey(ValueKey('day-strip-${_dayKey(day)}'));
  if (cell.hitTestable().evaluate().isNotEmpty) {
    await tester.tap(cell.hitTestable());
  } else {
    await tester.tap(await openDayMonth(tester, day));
  }
  await tester.pumpAndSettle();
}

/// How many notes the navigator marks on [day]: the dots under it where it
/// shows the day, else what its month says of it.
Future<int> notesMarked(WidgetTester tester, DateTime day) async {
  await openDayNavigator(tester);
  final cell = find.byKey(ValueKey('day-strip-${_dayKey(day)}'));
  if (cell.evaluate().isNotEmpty) {
    return find
        .descendant(
          of: cell,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.decoration is BoxDecoration &&
                (widget.decoration! as BoxDecoration).shape == BoxShape.circle,
          ),
        )
        .evaluate()
        .length;
  }
  final inMonth = await openDayMonth(tester, day);
  final semantics = tester.ensureSemantics();
  final label = tester.getSemantics(inMonth).label;
  semantics.dispose();
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
  final count = RegExp(r'(\d+) notes?').firstMatch(label);
  return count == null ? 0 : int.parse(count.group(1)!);
}

void main() {
  setUpAll(loadTestFonts);

  setUp(() {
    store = MemoryStore();
    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
    rates = RatesRepository(store);
    shortcuts = ShortcutPrefs(store);
    windowGlassAvailable = true;
    windowGlassRequested = null;
    windowGlassAmount = null;
    titleBarsRequested.clear();
    WindowMaterial.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_windowMaterialChannel, (call) async {
          if (call.method == 'setTitleBar') {
            titleBarsRequested.add((call.arguments as Map)['dark'] as bool);
            return null;
          }
          if (call.method != 'setGlass') return null;
          final arguments = call.arguments as Map;
          final enabled = arguments['enabled'] as bool;
          windowGlassRequested = enabled;
          windowGlassAmount = arguments['amount'] as double?;
          return enabled && windowGlassAvailable;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_windowMaterialChannel, null);
  });

  testWidgets(
    'is ready to type before storage loads and preserves the launch text',
    (tester) async {
      final deferredStore = DeferredMemoryStore();
      final deferredNotes = NotesStore(deferredStore);
      final deferredPrefs = LayoutPrefs(deferredStore);
      final deferredRates = RatesRepository(deferredStore);
      final deferredShortcuts = ShortcutPrefs(deferredStore);

      await tester.pumpWidget(
        KapyNotesApp(
          store: deferredStore,
          notes: deferredNotes,
          rates: deferredRates,
          prefs: deferredPrefs,
          shortcuts: deferredShortcuts,
        ),
      );
      await tester.pump();

      final launchEditor = find.byKey(const ValueKey('instant-capture-editor'));
      expect(launchEditor, findsOneWidget);
      final editable = tester.widget<EditableText>(launchEditor);
      expect(editable.focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.enterText(launchEditor, 'Call the dentist at 9');
      deferredStore.completeLoad();
      await tester.pumpAndSettle();

      // A first launch that arrives with text keeps the text in front. The
      // welcome note is still seeded, underneath it in the list rather than
      // in its way, so a stray keystroke at launch does not cost the tour.
      expect(deferredNotes.notes, hasLength(2));
      expect(deferredNotes.notes.first.body, 'Call the dentist at 9');
      expect(deferredNotes.notes.last.body, welcomeNoteBody);
      final hydratedEditor = tester.widget<NoteField>(
        find.descendant(of: find.byType(NoteEditor), matching: noteField),
      );
      expect(hydratedEditor.controller.text, 'Call the dentist at 9\n\n');
      expect(hydratedEditor.focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    },
  );

  group('the daily usage count', () {
    UsageCounts usageWith(_UsageApi api) => UsageCounts(
      store: store,
      prefs: prefs,
      api: api,
      platform: 'macos',
      version: () async => '1.35.23',
    );

    testWidgets(
      'goes once the app is open, and a failing one changes nothing',
      (tester) async {
        final api = _UsageApi()..fail = true;
        await pumpApp(tester, usage: usageWith(api));
        await tester.pumpAndSettle();
        expect(api.calls, 1);
        expect(tester.takeException(), isNull);
        expect(find.byType(HomePage), findsOneWidget);

        // Coming back soon after does not ask again; nothing was queued.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(api.calls, 1);
      },
    );

    testWidgets('one that never answers holds nothing up', (tester) async {
      final api = _UsageApi()..hold = Completer<bool>();
      await pumpApp(tester, usage: usageWith(api));
      await tester.pumpAndSettle();
      expect(api.calls, 1);
      expect(find.byType(HomePage), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(api.calls, 1);
      api.hold!.complete(false);
    });

    testWidgets('sends nothing with the switch off', (tester) async {
      final api = _UsageApi();
      prefs.load();
      prefs.shareUsageCounts = false;
      await pumpApp(tester, usage: usageWith(api));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(api.calls, 0);
    });
  });

  group('a widget launch puts the caret in first', () {
    late DeferredMemoryStore deferredStore;
    late NotesStore deferredNotes;
    late TaskLibrary tasks;
    late Note last;

    setUp(() async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      await notes.load();
      notes.create(body: 'Older');
      last = notes.create(body: 'Groceries\n☐ Milk');
      store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    });

    tearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      stubLaunchIntent(null, respond: false);
    });

    /// Made inside the test, so the load it holds back completes in the
    /// test's own fake time rather than the real zone setUp runs in.
    void prepareStores() {
      deferredStore = DeferredMemoryStore()..data.addAll(store.data);
      deferredNotes = NotesStore(deferredStore);
      tasks = TaskLibrary(
        notes: deferredNotes,
        store: deferredStore,
        storage: MemoryDocStorage(),
      );
    }

    Future<void> launch(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        KapyNotesApp(
          store: deferredStore,
          notes: deferredNotes,
          rates: RatesRepository(deferredStore),
          prefs: LayoutPrefs(deferredStore),
          shortcuts: ShortcutPrefs(deferredStore),
          tasks: tasks,
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('instant-capture-editor')),
        findsOneWidget,
      );
    }

    /// Pumps until the note editor has drawn its first frame.
    Future<void> pumpToEditor(WidgetTester tester) async {
      for (
        var i = 0;
        i < 10 && find.byType(NoteEditor).evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(NoteEditor), findsOneWidget);
    }

    testWidgets(
      'a tap that lands before storage loads opens the last note with its '
      'caret at the end, and the task index waits behind it',
      (tester) async {
        stubLaunchIntent('continueWriting');
        prepareStores();
        bool? caretWhenTasksLoaded;
        tasks.addListener(
          () => caretWhenTasksLoaded ??= tester
              .widget<NoteField>(noteField)
              .focusNode
              .hasFocus,
        );
        await launch(tester);

        deferredStore.completeLoad();
        await pumpToEditor(tester);
        expect(tasks.isLoaded, isFalse);

        await tester.pumpAndSettle();
        // The task documents' own coalesced write.
        await tester.pump(const Duration(seconds: 1));
        final field = tester.widget<NoteField>(noteField);
        expect(field.controller.text, startsWith(last.body));
        expect(field.focusNode.hasFocus, isTrue);
        expect(
          field.controller.selection,
          TextSelection.collapsed(offset: field.controller.text.length),
        );
        expect(deferredNotes.notes, hasLength(2));
        expect(
          tester.widget<HomePage>(find.byType(HomePage)).launchIntent,
          LaunchIntent.continueWriting,
        );
        expect(tasks.isLoaded, isTrue);
        expect(caretWhenTasksLoaded, isTrue);
      },
    );

    testWidgets('an action this version does not know opens normally', (
      tester,
    ) async {
      stubLaunchIntent('teleport');
      prepareStores();
      await launch(tester);

      deferredStore.completeLoad();
      await pumpToEditor(tester);
      await tester.pumpAndSettle();
      // The task documents' own coalesced write.
      await tester.pump(const Duration(seconds: 1));

      expect(
        tester.widget<HomePage>(find.byType(HomePage)).launchIntent,
        LaunchIntent.open,
      );
      expect(deferredNotes.notes, hasLength(2));
      expect(tasks.isLoaded, isTrue);
    });

    testWidgets('a host that never answers still opens the editor', (
      tester,
    ) async {
      stubLaunchIntent(null, respond: false);
      prepareStores();
      await launch(tester);

      deferredStore.completeLoad();
      await tester.pump(const Duration(milliseconds: 500));
      await pumpToEditor(tester);
      await tester.pumpAndSettle();
      // The task documents' own coalesced write.
      await tester.pump(const Duration(seconds: 1));

      expect(
        tester.widget<HomePage>(find.byType(HomePage)).launchIntent,
        LaunchIntent.open,
      );
      // A phone opens it to read, with the keyboard down.
      expect(tester.widget<NoteField>(noteField).focusNode.hasFocus, isFalse);
      expect(tasks.isLoaded, isTrue);
    });

    testWidgets(
      "an action that came with Dart's arguments waits on no answer from "
      'the host',
      (tester) async {
        stubLaunchIntent(null, respond: false);
        QuickCapture.startedWith(['continueWriting']);
        prepareStores();
        await launch(tester);

        deferredStore.completeLoad();
        await tester.pump();
        await tester.pump();
        expect(find.byType(NoteEditor), findsOneWidget);
        expect(
          tester.widget<HomePage>(find.byType(HomePage)).launchIntent,
          LaunchIntent.continueWriting,
        );

        await tester.pumpAndSettle();
        // The task documents' own coalesced write.
        await tester.pump(const Duration(seconds: 1));
        final field = tester.widget<NoteField>(noteField);
        expect(field.controller.text, startsWith(last.body));
        expect(field.focusNode.hasFocus, isTrue);
      },
    );
  });

  testWidgets('with the notes loaded first, the task index still waits for '
      'the frame after the first', (tester) async {
    final tasks = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
    );
    await notes.load();
    notes.create(body: 'Groceries\n☐ Milk');
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    prefs.load();
    shortcuts.load();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: rates,
        prefs: prefs,
        shortcuts: shortcuts,
        tasks: tasks,
      ),
    );
    expect(find.byType(HomePage), findsOneWidget);
    expect(tasks.isLoaded, isFalse);

    await tester.pumpAndSettle();
    expect(tasks.isLoaded, isTrue);
    // The task documents' own coalesced write.
    await tester.pump(const Duration(seconds: 1));
  });

  group(
    'a swipe and the mouse buttons step where the pointer is (KAPY-97)',
    () {
      const back = BackForwardStep.back;
      const forward = BackForwardStep.forward;
      final desktop = TargetPlatformVariant.desktop();

      Future<FolderStore> pumpWithFolders(WidgetTester tester) async {
        asDesktop();
        final folders = FolderStore(store);
        await folders.load();
        await pumpApp(tester, size: const Size(1400, 800), folders: folders);
        return folders;
      }

      /// The list beside the rail, or the notebooks' tree in its place.
      final besideRail = find.byWidgetPredicate(
        (widget) => widget is Sidebar || widget is NotebookTree,
      );

      String? folderInFront(WidgetTester tester) {
        final page = find.byType(NotebookPage);
        return page.evaluate().isEmpty
            ? null
            : tester.widget<NotebookPage>(page).folderId;
      }

      for (final by in StepBy.values) {
        testWidgets('${by.name}: over the list it turns Notes and Notebooks, '
            'and the list stays open', (tester) async {
          await pumpWithFolders(tester);
          notes.create(body: 'Alpha');
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(NoteRow, 'Alpha'));
          await tester.pumpAndSettle();
          final list = besideRail;
          expect(prefs.foldersShown, isFalse);

          await stepOver(tester, list, back, by);
          expect(prefs.foldersShown, isFalse, reason: 'Notes is the first');
          await stepOver(tester, list, forward, by);
          expect(prefs.foldersShown, isTrue);
          expect(find.byType(NotebookTree), findsOneWidget);
          await stepOver(tester, list, forward, by);
          expect(prefs.foldersShown, isTrue, reason: 'Notebooks is the last');
          await stepOver(tester, list, back, by);
          expect(prefs.foldersShown, isFalse);
          expect(find.byType(Sidebar), findsOneWidget);
          expect(openNoteBody(tester), 'Alpha', reason: 'the note stays');
        }, variant: desktop);

        testWidgets('${by.name}: over a list with no Folders it walks the '
            'notes shown, as the page does', (tester) async {
          asDesktop();
          await pumpApp(tester, size: const Size(1400, 800));
          notes.create(body: 'First note');
          notes.create(body: 'Second note');
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(NoteRow, 'First note'));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(NoteRow, 'Second note'));
          await tester.pumpAndSettle();
          final list = besideRail;

          await stepOver(tester, list, back, by);
          expect(openNoteBody(tester), 'First note');
          await stepOver(tester, list, forward, by);
          expect(openNoteBody(tester), 'Second note');
        }, variant: desktop);

        testWidgets('${by.name}: over the note it walks the notes shown', (
          tester,
        ) async {
          asDesktop();
          await pumpApp(tester, size: const Size(1400, 800));
          notes.create(body: 'First note');
          notes.create(body: 'Second note');
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(NoteRow, 'First note'));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(NoteRow, 'Second note'));
          await tester.pumpAndSettle();
          final page = find.byType(NoteEditor);

          await stepOver(tester, page, back, by);
          expect(openNoteBody(tester), 'First note');
          await stepOver(tester, page, forward, by);
          expect(openNoteBody(tester), 'Second note');
          expect(find.byType(Sidebar), findsOneWidget, reason: 'list stays');
        }, variant: desktop);

        testWidgets('${by.name}: over the tab row it moves to the tab beside', (
          tester,
        ) async {
          asDesktop();
          await pumpApp(tester, size: const Size(1400, 800));
          notes.create(body: 'First note');
          notes.create(body: 'Second note');
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(NoteRow, 'First note'));
          await tester.pumpAndSettle();
          await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
          final row = find.byType(NoteTabRow);
          expect(openNoteBody(tester), 'First note');

          await stepOver(tester, row, back, by);
          expect(openNoteBody(tester), 'First note', reason: 'the first tab');
          await stepOver(tester, row, forward, by);
          expect(openNoteBody(tester), 'Second note');
          await stepOver(tester, row, back, by);
          expect(openNoteBody(tester), 'First note');
        }, variant: desktop);

        testWidgets('${by.name}: a step from the new tab made by + goes to the '
            'one before or after it, and no further than either end '
            '(KAP-433)', (tester) async {
          asDesktop();
          await pumpApp(tester, size: const Size(1400, 800));
          notes.create(body: 'First note');
          notes.create(body: 'Second note');
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(NoteRow, 'First note'));
          await tester.pumpAndSettle();
          await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
          await tester.tap(find.byKey(const ValueKey('note-tabs-new')));
          await tester.pumpAndSettle();
          final row = find.byType(NoteTabRow);
          expect(tester.widget<NoteTabRow>(row).tabs, hasLength(3));
          expect(openNoteBody(tester), Note.untitled);

          await stepOver(tester, row, back, by);
          expect(openNoteBody(tester), 'First note');
          await stepOver(tester, row, back, by);
          expect(openNoteBody(tester), 'First note', reason: 'the first tab');
          await stepOver(tester, row, forward, by);
          expect(openNoteBody(tester), Note.untitled);
          await stepOver(tester, row, forward, by);
          expect(openNoteBody(tester), 'Second note');
          await stepOver(tester, row, forward, by);
          expect(openNoteBody(tester), 'Second note', reason: 'the last tab');
        }, variant: desktop);

        testWidgets('${by.name}: over Tasks it moves between its views', (
          tester,
        ) async {
          asDesktop();
          await notes.load();
          notes.create(body: 'Errands\n☐ Pay the rent');
          final tasks = TaskLibrary(
            notes: notes,
            store: store,
            storage: MemoryDocStorage(),
          );
          await tasks.load();
          await tasks.reconcileNow();
          await pumpApp(tester, size: const Size(1400, 800), tasks: tasks);
          await tester.tap(find.byKey(const ValueKey('rail-tasks')));
          await tester.pumpAndSettle();
          bool done() =>
              tester.widget<TasksScreen>(find.byType(TasksScreen)).filter.done;
          expect(done(), isFalse);

          await stepOver(tester, find.byType(TasksScreen), forward, by);
          expect(done(), isTrue);
          await stepOver(tester, find.byType(TasksSidebar), back, by);
          expect(done(), isFalse);
        }, variant: desktop);

        testWidgets('${by.name}: over the filter menu Back closes its submenu '
            'and Forward opens it again', (tester) async {
          asDesktop();
          await pumpApp(tester, size: const Size(1400, 800));
          notes.create(body: 'Alpha');
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('notes-view')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('When'));
          await tester.pumpAndSettle();
          final when = find.byWidgetPredicate(
            (widget) => widget.runtimeType.toString() == '_WhenMenu',
          );
          expect(when, findsOneWidget);
          final menu = tester.getCenter(find.text('When'));

          await stepAt(tester, menu, back, by);
          expect(when, findsNothing);
          expect(find.text('When'), findsOneWidget, reason: 'the menu stays');
          await stepAt(tester, menu, forward, by);
          expect(when, findsOneWidget);
        }, variant: desktop);
      }

      testWidgets('Notes and Notebooks on the rail and the tabs take keyboard '
          'focus, and Enter turns them, as a step does', (tester) async {
        await pumpWithFolders(tester);
        notes.create(body: 'First note');
        notes.create(body: 'Second note');
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(NoteRow, 'First note'));
        await tester.pumpAndSettle();
        await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));

        Future<void> enterOn(Finder target) async {
          Focus.of(tester.element(target)).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
        }

        await enterOn(
          find.descendant(
            of: find.byType(NoteTabRow),
            matching: find.text('Second note'),
          ),
        );
        expect(openNoteBody(tester), 'Second note');
        Finder onRail(String key) => find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(FocusRingTarget),
        );
        await enterOn(onRail('rail-notebooks'));
        expect(prefs.foldersShown, isTrue);
        await enterOn(onRail('rail-notes'));
        expect(prefs.foldersShown, isFalse);
      }, variant: desktop);

      testWidgets(
        'over the list, Back goes up out of the folder in front, then '
        'to Notes, and Forward comes back down',
        (tester) async {
          final folders = await pumpWithFolders(tester);
          final trips = folders.create('Trips')!;
          final lisbon = folders.create('Lisbon', parentId: trips.id)!;
          prefs.setFolderOpen(trips.id, true);
          prefs.foldersShown = true;
          await tester.pumpAndSettle();
          await tester.tap(find.text('Lisbon'));
          await tester.pumpAndSettle();
          expect(folderInFront(tester), lisbon.id);
          final list = besideRail;

          await stepOver(tester, list, back, StepBy.pan);
          expect(folderInFront(tester), trips.id);
          expect(prefs.foldersShown, isTrue);
          await stepOver(tester, list, back, StepBy.wheel);
          expect(prefs.foldersShown, isFalse);
          expect(folderInFront(tester), trips.id, reason: 'the page stays');
          await stepOver(tester, list, forward, StepBy.button);
          expect(prefs.foldersShown, isTrue);
          await stepOver(tester, list, forward, StepBy.pan);
          expect(folderInFront(tester), lisbon.id);
          await stepOver(tester, list, forward, StepBy.wheel);
          expect(
            folderInFront(tester),
            lisbon.id,
            reason: 'nothing further in',
          );
        },
        variant: desktop,
      );

      testWidgets(
        'over the list, Forward will not go back down into a folder that is '
        'no longer a child of the one in front',
        (tester) async {
          final folders = await pumpWithFolders(tester);
          final trips = folders.create('Trips')!;
          final lisbon = folders.create('Lisbon', parentId: trips.id)!;
          prefs.setFolderOpen(trips.id, true);
          prefs.foldersShown = true;
          await tester.pumpAndSettle();
          await tester.tap(find.text('Lisbon'));
          await tester.pumpAndSettle();
          final list = besideRail;

          await stepOver(tester, list, back, StepBy.pan);
          expect(folderInFront(tester), trips.id);
          folders.move(lisbon.id);
          await tester.pumpAndSettle();
          await stepOver(tester, list, forward, StepBy.pan);
          expect(folderInFront(tester), trips.id, reason: 'Lisbon moved out');
          expect(prefs.foldersShown, isTrue);
          folders.move(lisbon.id, parentId: trips.id);
          await tester.pumpAndSettle();
          await stepOver(tester, list, forward, StepBy.pan);
          expect(
            folderInFront(tester),
            trips.id,
            reason: 'the way is forgotten',
          );
        },
        variant: desktop,
      );

      testWidgets(
        'over the list, Forward forgets every way down once one of them is '
        'gone',
        (tester) async {
          final folders = await pumpWithFolders(tester);
          final trips = folders.create('Trips')!;
          final lisbon = folders.create('Lisbon', parentId: trips.id)!;
          final oldTown = folders.create('Old town', parentId: lisbon.id)!;
          prefs.setFolderOpen(trips.id, true);
          prefs.setFolderOpen(lisbon.id, true);
          prefs.foldersShown = true;
          await tester.pumpAndSettle();
          await tester.tap(find.text('Old town'));
          await tester.pumpAndSettle();
          expect(folderInFront(tester), oldTown.id);
          final list = besideRail;

          await stepOver(tester, list, back, StepBy.pan);
          await stepOver(tester, list, back, StepBy.pan);
          expect(folderInFront(tester), trips.id);
          folders.move(lisbon.id);
          await tester.pumpAndSettle();
          await stepOver(tester, list, forward, StepBy.pan);
          expect(folderInFront(tester), trips.id, reason: 'Lisbon moved out');
          folders.move(oldTown.id, parentId: trips.id);
          await tester.pumpAndSettle();
          await stepOver(tester, list, forward, StepBy.pan);
          expect(
            folderInFront(tester),
            trips.id,
            reason: 'Old town is a child again, but the way was forgotten',
          );
        },
        variant: desktop,
      );
    },
  );

  testWidgets(
    '+ on the tab row makes a new note in a new tab right after the one in '
    'front, in front, with its title picked to type over, and the other tabs '
    'stay (KAP-433)',
    (tester) async {
      asDesktop();
      await pumpApp(tester, size: const Size(1400, 800));
      notes.create(body: 'First note');
      notes.create(body: 'Second note');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'First note'));
      await tester.pumpAndSettle();
      await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
      final row = find.byType(NoteTabRow);
      final before = tester.widget<NoteTabRow>(row).tabs;
      expect(before.map((tab) => tab.title), ['First note', 'Second note']);
      final count = notes.notes.length;

      await tester.tap(find.byKey(const ValueKey('note-tabs-new')));
      await tester.pumpAndSettle();

      expect(notes.notes, hasLength(count + 1));
      final after = tester.widget<NoteTabRow>(row);
      expect(after.tabs.map((tab) => tab.title), [
        'First note',
        Note.untitled,
        'Second note',
      ]);
      expect(
        [after.tabs.first.id, after.tabs.last.id],
        [before.first.id, before.last.id],
      );
      expect(after.activeId, after.tabs[1].id);
      final field = openNoteField(tester);
      expect(field.controller.text, Note.blankBody);
      expect(field.focusNode.hasFocus, isTrue);
      expect(
        field.controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: Note.untitled.length),
      );
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'Cmd+T or Ctrl+T with one note open makes a new note in a new tab, and '
    'the tab row already has its + (KAP-433)',
    (tester) async {
      asDesktop();
      await pumpApp(tester, size: const Size(1400, 800));
      notes.create(body: 'Only note');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Only note'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NoteTabRow>(find.byType(NoteTabRow)).tabs.single.title,
        'Only note',
      );
      expect(find.byKey(const ValueKey('note-tabs-new')), findsOneWidget);
      final count = notes.notes.length;

      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.newNoteInNewTab)!,
      );

      expect(notes.notes, hasLength(count + 1));
      final row = tester.widget<NoteTabRow>(find.byType(NoteTabRow));
      expect(row.tabs.map((tab) => tab.title), ['Only note', Note.untitled]);
      expect(row.activeId, row.tabs.last.id);
      expect(find.byKey(const ValueKey('note-tabs-new')), findsOneWidget);
      expect(openNoteField(tester).focusNode.hasFocus, isTrue);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  group('a note\'s place in a long note (KAP-699)', () {
    Finder tabOf(String title) => find.descendant(
      of: find.byType(NoteTabRow),
      matching: find.text(title),
    );

    ScrollPosition scrollOf(WidgetTester tester) => tester
        .state<NoteFieldState>(find.byType(NoteField))
        .widget
        .scrollController
        .position;

    Future<void> openAlphaScrolledWithBetaInATab(WidgetTester tester) async {
      asDesktop();
      await pumpApp(tester, size: const Size(1400, 800));
      notes.create(
        body: 'Alpha\n${[for (var i = 1; i <= 200; i++) 'Line $i'].join('\n')}',
      );
      notes.create(body: 'Beta\nShort');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Alpha'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(NoteRow, 'Beta'),
        buttons: kMiddleMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      scrollOf(tester).jumpTo(1200);
      await tester.pumpAndSettle();
    }

    testWidgets(
      'a note comes back from another tab at the place it was scrolled to, '
      'with the caret where it was',
      (tester) async {
        await openAlphaScrolledWithBetaInATab(tester);
        NoteFieldState field() =>
            tester.state<NoteFieldState>(find.byType(NoteField));
        ScrollPosition position() => field().widget.scrollController.position;
        final left = field().layout.heights!.lineAt(position().pixels);
        double into() =>
            position().pixels - field().layout.heights!.topOf(left);
        final seen = into();
        final caret = openNoteField(tester).controller.selection;

        // Scrolled down, the row is folded until the pointer comes to it.
        await unfoldRow(tester);
        await tester.tap(tabOf('Beta'));
        await tester.pumpAndSettle();
        expect(openNoteBody(tester), startsWith('Beta'));
        await tester.tap(tabOf('Alpha'));
        await tester.pumpAndSettle();

        expect(openNoteBody(tester), startsWith('Alpha'));
        expect(field().layout.heights!.lineAt(position().pixels), left);
        expect(into(), moreOrLessEquals(seen, epsilon: 2));
        expect(openNoteField(tester).controller.selection, caret);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'a note whose tab was closed and is opened again from the list is at '
      'its caret, not where it was scrolled to',
      (tester) async {
        await openAlphaScrolledWithBetaInATab(tester);
        final scrolledTo = scrollOf(tester).pixels;
        expect(scrolledTo, 1200);

        await pressShortcut(
          tester,
          shortcuts.bindingFor(ShortcutAction.closeTab)!,
        );
        expect(openNoteBody(tester), startsWith('Beta'));
        await tester.tap(find.widgetWithText(NoteRow, 'Alpha'));
        await tester.pumpAndSettle();

        expect(openNoteBody(tester), startsWith('Alpha'));
        expect(scrollOf(tester).pixels, lessThan(300));
      },
      variant: TargetPlatformVariant.desktop(),
    );
  });

  group('everything new opens in a new tab and leaves the tab in front '
      'alone (KAP-563)', () {
    Future<void> press(WidgetTester tester, ShortcutAction action) =>
        pressShortcut(tester, shortcuts.bindingFor(action)!);

    List<String> tabTitles(WidgetTester tester) => [
      for (final tab in tester.widget<NoteTabRow>(find.byType(NoteTabRow)).tabs)
        tab.title,
    ];

    Future<void> tapTab(WidgetTester tester, int index) async {
      final tabs = tester.widget<NoteTabRow>(find.byType(NoteTabRow)).tabs;
      await tester.tap(find.byKey(ValueKey('note-tab-${tabs[index].id}')));
      await tester.pumpAndSettle();
    }

    String activeTitle(WidgetTester tester) {
      final row = tester.widget<NoteTabRow>(find.byType(NoteTabRow));
      return row.tabs.firstWhere((tab) => tab.id == row.activeId).title;
    }

    /// Opens "Open note" by a click, the only tab there is.
    Future<void> openNote(
      WidgetTester tester, {
      DesktopIntegration? integration,
      FolderStore? folders,
      TaskLibrary? tasks,
    }) async {
      asDesktop();
      await pumpApp(
        tester,
        size: const Size(1400, 800),
        desktopIntegration: integration,
        folders: folders,
        tasks: tasks,
      );
      notes.create(body: 'Open note');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Open note'));
      await tester.pumpAndSettle();
      expect(tabTitles(tester), ['Open note']);
      expect(openNoteBody(tester), 'Open note');
    }

    /// The tab in front is a new tab right after the one that was there,
    /// which is still first, with its words.
    void expectAfterOpenNote(WidgetTester tester, String newTitle) {
      expect(tabTitles(tester), ['Open note', newTitle]);
      expect(activeTitle(tester), newTitle);
      expect(
        notes.notes.where((note) => note.body == 'Open note'),
        hasLength(1),
      );
    }

    testWidgets(
      'Ctrl+N from an open note opens the new note in a new tab and keeps '
      'the note',
      (tester) async {
        await openNote(tester);
        await press(tester, ShortcutAction.newNote);
        expectAfterOpenNote(tester, Note.untitled);
        expect(openNoteField(tester).controller.text, Note.blankBody);
        expect(openNoteField(tester).focusNode.hasFocus, isTrue);

        await tapTab(tester, 0);
        expect(tabTitles(tester), ['Open note', Note.untitled]);
        expect(openNoteBody(tester), 'Open note');
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'Ctrl+N from the Welcome tab opens the new note in a new tab and '
      'keeps Welcome',
      (tester) async {
        asDesktop();
        await pumpApp(tester, size: const Size(1400, 800), firstRun: true);
        final welcome = notes.notes.singleWhere(
          (note) => note.body == welcomeNoteBody,
        );
        expect(tabTitles(tester), [welcome.title]);
        expect(openNoteBody(tester), welcomeNoteBody.trimRight());

        await press(tester, ShortcutAction.newNote);

        expect(tabTitles(tester), [welcome.title, Note.untitled]);
        expect(activeTitle(tester), Note.untitled);
        expect(notes.byId(welcome.id)!.body, welcomeNoteBody);

        await tapTab(tester, 0);
        expect(openNoteBody(tester), welcomeNoteBody.trimRight());
        expect(tabTitles(tester), [welcome.title, Note.untitled]);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'Ctrl+N again while the new note is still blank stays on it, with no '
      'second tab',
      (tester) async {
        await openNote(tester);
        await press(tester, ShortcutAction.newNote);
        final count = notes.notes.length;
        await press(tester, ShortcutAction.newNote);
        expect(notes.notes, hasLength(count));
        expectAfterOpenNote(tester, Note.untitled);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'Ctrl+N from inside a table cell opens the new note in a new tab, as '
      'from anywhere else in the note (KAP-593)',
      (tester) async {
        asDesktop();
        await pumpApp(tester, size: const Size(1400, 800));
        notes.create(
          body: 'Open note\n\n| Item | Cost |\n| --- | --- |\n| Tea | 4 |\n',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(NoteRow, 'Open note'));
        await tester.pumpAndSettle();
        final frame = tester
            .state<NoteEditorState>(find.byType(NoteEditor))
            .debugTableFrames
            .single;
        await tester.tapAt(
          Offset(
            (frame.columnEdges[0] + frame.columnEdges[1]) / 2,
            (frame.rowEdges[1] + frame.rowEdges[2]) / 2,
          ),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        final cell = find.descendant(
          of: find.byKey(const ValueKey('table-cell-editor')),
          matching: find.byType(EditableText),
        );
        expect(tester.widget<EditableText>(cell).focusNode.hasFocus, isTrue);
        final count = notes.notes.length;

        await press(tester, ShortcutAction.newNote);

        expect(notes.notes, hasLength(count + 1));
        expect(activeTitle(tester), Note.untitled);
        expect(openNoteField(tester).focusNode.hasFocus, isTrue);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      "a table cell keeps the note's own chords: Bold, Code, the text style "
      'and Undo never reach the words around the table (KAP-593)',
      (tester) async {
        asDesktop();
        await pumpApp(tester, size: const Size(1400, 800));
        notes.create(
          body: 'Open note\n\n| Item | Cost |\n| --- | --- |\n| Tea | 4 |\n',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(NoteRow, 'Open note'));
        await tester.pumpAndSettle();
        final frame = tester
            .state<NoteEditorState>(find.byType(NoteEditor))
            .debugTableFrames
            .single;
        await tester.tapAt(
          Offset(
            (frame.columnEdges[0] + frame.columnEdges[1]) / 2,
            (frame.rowEdges[1] + frame.rowEdges[2]) / 2,
          ),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        final cell = find.descendant(
          of: find.byKey(const ValueKey('table-cell-editor')),
          matching: find.byType(EditableText),
        );
        final body = notes.notes.single.body;

        for (final action in [
          ShortcutAction.formatBold,
          ShortcutAction.formatCode,
          ShortcutAction.cycleTextStyle,
        ]) {
          await press(tester, action);
        }
        await tester.sendKeyDownEvent(
          AppPlatform.isMacOS
              ? LogicalKeyboardKey.metaLeft
              : LogicalKeyboardKey.controlLeft,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(
          AppPlatform.isMacOS
              ? LogicalKeyboardKey.metaLeft
              : LogicalKeyboardKey.controlLeft,
        );
        await tester.pumpAndSettle();

        expect(notes.notes.single.body, body);
        expect(tester.widget<EditableText>(cell).focusNode.hasFocus, isTrue);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'a table cell keeps its own editing chords: Cmd+Backspace on a Mac, '
      'which archives a note from its words, deletes in the cell (KAP-593)',
      (tester) async {
        asDesktop();
        await pumpApp(tester, size: const Size(1400, 800));
        notes.create(
          body:
              'Open note\n\n| Item | Cost |\n| --- | --- |\n| Tea pot | 4 |\n',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(NoteRow, 'Open note'));
        await tester.pumpAndSettle();
        final frame = tester
            .state<NoteEditorState>(find.byType(NoteEditor))
            .debugTableFrames
            .single;
        await tester.tapAt(
          Offset(
            (frame.columnEdges[0] + frame.columnEdges[1]) / 2,
            (frame.rowEdges[1] + frame.rowEdges[2]) / 2,
          ),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        final cell = find.descendant(
          of: find.byKey(const ValueKey('table-cell-editor')),
          matching: find.byType(EditableText),
        );
        final field = tester.widget<EditableText>(cell);
        field.controller.selection = const TextSelection.collapsed(offset: 7);
        await tester.pump();
        final modifier = AppPlatform.isMacOS
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;

        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.sendKeyUpEvent(modifier);
        await tester.pumpAndSettle();

        expect(notes.notes, hasLength(1));
        expect(cell, findsOneWidget);
        expect(tester.widget<EditableText>(cell).focusNode.hasFocus, isTrue);
        expect(
          tester.widget<EditableText>(cell).controller.text,
          AppPlatform.isMacOS ? '' : 'Tea ',
        );
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'a table cell keeps back the chords that put something into the note: '
      'Insert image, video, file, camera and voice do nothing from a cell '
      '(KAP-593)',
      (tester) async {
        asDesktop();
        var asked = 0;
        await pumpApp(
          tester,
          size: const Size(1400, 800),
          imageAcquirer: (_) async {
            asked++;
            return const [];
          },
        );
        notes.create(
          body: 'Open note\n\n| Item | Cost |\n| --- | --- |\n| Tea | 4 |\n',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(NoteRow, 'Open note'));
        await tester.pumpAndSettle();
        final frame = tester
            .state<NoteEditorState>(find.byType(NoteEditor))
            .debugTableFrames
            .single;
        await tester.tapAt(
          Offset(
            (frame.columnEdges[0] + frame.columnEdges[1]) / 2,
            (frame.rowEdges[1] + frame.rowEdges[2]) / 2,
          ),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        final cell = find.descendant(
          of: find.byKey(const ValueKey('table-cell-editor')),
          matching: find.byType(EditableText),
        );
        final body = notes.notes.single.body;

        for (final action in [
          ShortcutAction.insertImage,
          ShortcutAction.insertVideo,
          ShortcutAction.insertFile,
          ShortcutAction.openCamera,
          ShortcutAction.recordVoiceNote,
        ]) {
          final binding = shortcuts.bindingFor(action);
          if (binding == null) continue;
          await press(tester, action);
          expect(asked, 0, reason: action.name);
          expect(notes.notes.single.body, body, reason: action.name);
          expect(
            tester.widget<EditableText>(cell).focusNode.hasFocus,
            isTrue,
            reason: action.name,
          );
        }
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets('the + in the notes list opens the new note in a new tab', (
      tester,
    ) async {
      await openNote(tester);
      await tester.tap(find.byKey(listNewKey()));
      await tester.pumpAndSettle();
      expectAfterOpenNote(tester, Note.untitled);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets(
      "New drawing opens the drawing on Drawings' own page, with no tabs, "
      'and the note waits in its tab for Notes',
      (tester) async {
        await openNote(tester);
        await press(tester, ShortcutAction.newDrawing);
        expect(notes.notes.where((note) => note.isDrawing), hasLength(1));
        expect(find.byType(DrawingCanvas), findsOneWidget);
        expect(find.byType(NoteTabRow), findsNothing);

        await tester.tap(find.byKey(const ValueKey('rail-notes')));
        await tester.pumpAndSettle();
        expect(tabTitles(tester), ['Open note']);
        expect(activeTitle(tester), 'Open note');
        expect(find.byType(DrawingCanvas), findsNothing);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'a new note made from Quick find opens in a new tab, whether it starts '
      "from words typed or from none, and a new drawing on Drawings' own page",
      (tester) async {
        await openNote(tester);
        Finder row(String title) =>
            find.byKey(ValueKey('command-menu-row-$title'));
        Future<void> choose(String typed, String title) async {
          await press(tester, ShortcutAction.findNotes);
          if (typed.isNotEmpty) {
            await tester.enterText(
              find.byKey(const ValueKey('command-menu-field')),
              typed,
            );
            await tester.pumpAndSettle();
          }
          await tester.tap(row(title));
          await tester.pumpAndSettle();
        }

        await choose('Call the garage', 'New note: Call the garage');
        expectAfterOpenNote(tester, 'Call the garage');

        await choose('', 'New drawing');
        expect(notes.notes.where((note) => note.isDrawing), hasLength(1));
        expect(find.byType(DrawingCanvas), findsOneWidget);
        expect(find.byType(NoteTabRow), findsNothing);

        await tester.tap(find.byKey(const ValueKey('rail-notes')));
        await tester.pumpAndSettle();
        expectAfterOpenNote(tester, 'Call the garage');
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'New notebook, named in the tree, makes it there and keeps the note in '
      'front',
      (tester) async {
        final folders = FolderStore(store);
        await openNote(tester, folders: folders);
        await tester.tap(find.byKey(const ValueKey('rail-notebooks')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('sidebar-new-notebook')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('notebook-name-field')),
          'Ideas',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        expect(folders.tree.top.single.name, 'Ideas');
        expect(find.byType(NotebookPage), findsNothing);
        expect(openNoteBody(tester), 'Open note');
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'a note started from the tray or the menu bar panel opens in a new tab',
      (tester) async {
        final integration = DesktopIntegration(layoutPrefs: prefs);
        await openNote(tester, integration: integration);

        integration.onNewNoteRequested!();
        await tester.pumpAndSettle();
        expectAfterOpenNote(tester, Note.untitled);

        final captured = notes.create(body: 'From the panel');
        integration.window!.openNewNote(captured.id);
        await tester.pumpAndSettle();
        expect(tabTitles(tester), [
          'Open note',
          Note.untitled,
          'From the panel',
        ]);
        expect(activeTitle(tester), 'From the panel');
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'New task goes to Tasks, which is a page and not a tab, and leaves '
      'every tab as it was',
      (tester) async {
        final tasks = TaskLibrary(
          notes: notes,
          store: store,
          storage: MemoryDocStorage(),
        );
        await tasks.load();
        await tasks.reconcileNow();
        await openNote(tester, tasks: tasks);
        await press(tester, ShortcutAction.newNoteInNewTab);
        expectAfterOpenNote(tester, Note.untitled);
        final count = notes.notes.length;

        await press(tester, ShortcutAction.newTask);

        expect(notes.notes, hasLength(count));
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'Add a task');

        await press(tester, ShortcutAction.showNotes);
        expectAfterOpenNote(tester, Note.untitled);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'on Android a new note opens in a new tab too, and keeps the note',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await pumpApp(tester, size: const Size(1400, 800));
        notes.create(body: 'Open note');
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(NoteRow, 'Open note'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(listNewKey()));
        await tester.pumpAndSettle();

        // The blank page Android opens on keeps the first tab.
        expect(tabTitles(tester).skip(1), ['Open note', Note.untitled]);
        expect(activeTitle(tester), Note.untitled);
        expect(openNoteField(tester).controller.text, Note.blankBody);
      },
    );
  });

  group('Reopen closed tab (KAP-497)', () {
    Future<void> press(WidgetTester tester, ShortcutAction action) =>
        pressShortcut(tester, shortcuts.bindingFor(action)!);
    List<String> tabTitles(WidgetTester tester) => [
      for (final tab in tester.widget<NoteTabRow>(find.byType(NoteTabRow)).tabs)
        tab.title,
    ];

    /// Opens "Only note", then a new note in a new tab with [body] written
    /// in it.
    Future<void> writeInNewTab(WidgetTester tester, String body) async {
      asDesktop();
      await pumpApp(tester, size: const Size(1400, 800));
      notes.create(body: 'Only note');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Only note'));
      await tester.pumpAndSettle();
      await press(tester, ShortcutAction.newNoteInNewTab);
      expect(openNoteField(tester).focusNode.hasFocus, isTrue);
      tester.testTextInput.enterText(body);
      await tester.pumpAndSettle();
    }

    testWidgets(
      'a closed tab of a written note comes back with the shortcut and with '
      "the notice's Reopen",
      (tester) async {
        await writeInNewTab(tester, 'Groceries 12 + 4');
        final count = notes.notes.length;

        await press(tester, ShortcutAction.closeTab);
        expect(openNoteBody(tester), 'Only note');
        expect(tabTitles(tester), ['Only note']);
        expect(find.text('Reopen'), findsOneWidget);

        await press(tester, ShortcutAction.reopenTab);
        expect(openNoteBody(tester), 'Groceries 12 + 4');
        expect(tabTitles(tester), hasLength(2));
        expect(
          find.text('Reopen'),
          findsNothing,
          reason: 'the notice offers back a tab that is back',
        );

        await press(tester, ShortcutAction.closeTab);
        await tester.tap(find.text('Reopen'));
        await tester.pumpAndSettle();
        expect(openNoteBody(tester), 'Groceries 12 + 4');
        expect(tabTitles(tester), hasLength(2));
        expect(notes.notes, hasLength(count), reason: 'a tab closes no note');
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'a click where the notice was, just after it went, lands in the note '
      'and adds no line to it',
      (tester) async {
        await writeInNewTab(tester, 'Groceries 12 + 4');
        await press(tester, ShortcutAction.closeTab);
        final at = tester.getCenter(find.text('Reopen'));
        final bodies = [for (final note in notes.notes) note.body];
        final field = openNoteField(tester).controller.text;

        Toast.debugTimeUp();
        await tester.pumpAndSettle();
        expect(find.text('Reopen'), findsNothing);
        await tester.tapAt(at);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 3));

        expect([for (final note in notes.notes) note.body], bodies);
        expect(openNoteField(tester).controller.text, field);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'on Linux, Ctrl+Shift+T as GTK delivers it reopens the tab: T lowered '
      'to its logical key, typing a capital T',
      (tester) async {
        await writeInNewTab(tester, 'Groceries 12 + 4');
        expect(
          shortcuts.bindingFor(ShortcutAction.reopenTab),
          isA<ShortcutBinding>()
              .having((b) => b.control, 'control', isTrue)
              .having((b) => b.shift, 'shift', isTrue)
              .having((b) => b.meta, 'meta', isFalse)
              .having((b) => b.logicalKey, 'key', LogicalKeyboardKey.keyT),
        );
        await press(tester, ShortcutAction.closeTab);
        expect(openNoteBody(tester), 'Only note');

        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.controlLeft,
          platform: 'linux',
        );
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.shiftLeft,
          platform: 'linux',
        );
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.keyT,
          platform: 'linux',
          physicalKey: PhysicalKeyboardKey.keyT,
          character: 'T',
        );
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.keyT,
          platform: 'linux',
          physicalKey: PhysicalKeyboardKey.keyT,
        );
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.shiftLeft,
          platform: 'linux',
        );
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.controlLeft,
          platform: 'linux',
        );
        await tester.pumpAndSettle();

        expect(openNoteBody(tester), 'Groceries 12 + 4');
        expect(tabTitles(tester), hasLength(2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'an empty new note dropped as its tab closes is never offered back, so '
      'the shortcut brings back the tab closed before it, or nothing',
      (tester) async {
        asDesktop();
        await pumpApp(tester, size: const Size(1400, 800));
        notes.create(body: 'Second note');
        notes.create(body: 'First note');
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(NoteRow, 'First note'));
        await tester.pumpAndSettle();
        await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
        await tester.tap(
          find.descendant(
            of: find.byType(NoteTabRow),
            matching: find.text('Second note'),
          ),
        );
        await tester.pumpAndSettle();
        await press(tester, ShortcutAction.closeTab);
        expect(openNoteBody(tester), 'First note');
        final count = notes.notes.length;

        await press(tester, ShortcutAction.newNoteInNewTab);
        expect(notes.notes, hasLength(count + 1));
        await press(tester, ShortcutAction.closeTab);
        expect(notes.notes, hasLength(count), reason: 'nobody wrote in it');
        expect(
          find.text('Closed “${Note.untitled}”'),
          findsNothing,
          reason: 'it simply closes, with nothing to offer back',
        );
        expect(openNoteBody(tester), 'First note');

        await press(tester, ShortcutAction.reopenTab);
        expect(openNoteBody(tester), 'Second note');
        expect(tabTitles(tester), ['First note', 'Second note']);

        // With no tab closed before it, the shortcut brings nothing back.
        await press(tester, ShortcutAction.newNoteInNewTab);
        await press(tester, ShortcutAction.closeTab);
        expect(find.text('Reopen'), findsNothing);
        await press(tester, ShortcutAction.reopenTab);
        expect(tabTitles(tester), ['First note', 'Second note']);
        expect(openNoteBody(tester), 'Second note');
        expect(notes.notes, hasLength(count));
      },
      variant: TargetPlatformVariant.desktop(),
    );
  });

  testWidgets(
    'a new note still being recorded into stays as its tab closes, so it is '
    'offered back (KAP-497)',
    (tester) async {
      asDesktop();
      final temp = Directory.systemTemp.createTempSync('kapy-reopen');
      addTearDown(() => temp.deleteSync(recursive: true));
      final recording = VoiceRecordingController(
        recorder: FakeVoiceRecorder(writesFile: false),
        tempDirectory: temp,
      );
      addTearDown(recording.dispose);
      await pumpApp(tester, size: const Size(1400, 800), recording: recording);
      notes.create(body: 'Only note');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Only note'));
      await tester.pumpAndSettle();
      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.newNoteInNewTab)!,
      );
      final blank = notes.notes.singleWhere((note) => note.isEmpty);
      await tester.tap(
        find.descendant(
          of: find.byType(NoteTabRow),
          matching: find.text('Only note'),
        ),
      );
      await tester.pumpAndSettle();
      // Into the new note in the tab behind, which closing that tab leaves
      // running.
      expect(await recording.start(noteId: blank.id), isTrue);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byTooltip('Close tab'));
      await tester.pump(const Duration(milliseconds: 500));

      expect(openNoteBody(tester), 'Only note');
      expect(recording.isRecording, isTrue);
      expect(notes.byId(blank.id), isNotNull);
      expect(find.text('Reopen'), findsOneWidget);

      await tester.runAsync(recording.cancel);
      await tester.pump(const Duration(seconds: 10));
    },
    variant: TargetPlatformVariant.desktop(),
  );

  group('Next tab and Previous tab (KAP-433)', () {
    Future<void> openTabs(WidgetTester tester, List<String> bodies) async {
      await tester.tap(find.widgetWithText(NoteRow, bodies.first));
      await tester.pumpAndSettle();
      // Each opens right after the tab in front, so the last goes first.
      for (final body in bodies.skip(1).toList().reversed) {
        await openBehind(tester, find.widgetWithText(NoteRow, body));
      }
    }

    Future<void> press(WidgetTester tester, ShortcutAction action) =>
        pressShortcut(tester, shortcuts.bindingFor(action)!);

    testWidgets(
      'walk the open tabs in the row\'s order, round from either end, and '
      'never reach a note that is not open as a tab',
      (tester) async {
        asDesktop();
        await pumpApp(tester, size: const Size(1400, 800));
        notes.create(body: 'Not a tab');
        notes.create(body: 'Third note');
        notes.create(body: 'Second note');
        notes.create(body: 'First note');
        await tester.pumpAndSettle();
        await openTabs(tester, ['First note', 'Second note', 'Third note']);
        final row = find.byType(NoteTabRow);
        expect(tester.widget<NoteTabRow>(row).tabs.map((tab) => tab.title), [
          'First note',
          'Second note',
          'Third note',
        ]);
        expect(
          openNoteBody(tester),
          'First note',
          reason: 'the others open behind',
        );

        final forward = <String>[];
        for (var i = 0; i < 4; i++) {
          await press(tester, ShortcutAction.nextTab);
          forward.add(openNoteBody(tester));
        }
        expect(forward, [
          'Second note',
          'Third note',
          'First note',
          'Second note',
        ]);

        final back = <String>[];
        for (var i = 0; i < 4; i++) {
          await press(tester, ShortcutAction.previousTab);
          back.add(openNoteBody(tester));
        }
        expect(back, ['First note', 'Third note', 'Second note', 'First note']);
        expect(tester.widget<NoteTabRow>(row).tabs, hasLength(3));
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets('do nothing with one tab', (tester) async {
      asDesktop();
      await pumpApp(tester, size: const Size(1400, 800));
      notes.create(body: 'Other note');
      notes.create(body: 'Only tab');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Only tab'));
      await tester.pumpAndSettle();

      await press(tester, ShortcutAction.nextTab);
      expect(openNoteBody(tester), 'Only tab');
      await press(tester, ShortcutAction.previousTab);
      expect(openNoteBody(tester), 'Only tab');
      expect(
        tester.widget<NoteTabRow>(find.byType(NoteTabRow)).tabs,
        hasLength(1),
      );
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('on a Mac, Cmd+Shift+] and Cmd+Shift+[ step through the tabs '
        'too, unless a shortcut already uses them', (tester) async {
      asDesktop();
      await pumpApp(tester, size: const Size(1400, 800));
      notes.create(body: 'Second note');
      notes.create(body: 'First note');
      await tester.pumpAndSettle();
      await openTabs(tester, ['First note', 'Second note']);
      // Shift+] types }, so that is the key a Mac reports.
      Future<void> chord(
        LogicalKeyboardKey brace,
        PhysicalKeyboardKey key,
      ) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyDownEvent(brace, physicalKey: key);
        await tester.sendKeyUpEvent(brace, physicalKey: key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pumpAndSettle();
      }

      Future<void> next() => chord(
        LogicalKeyboardKey.braceRight,
        PhysicalKeyboardKey.bracketRight,
      );
      Future<void> previous() =>
          chord(LogicalKeyboardKey.braceLeft, PhysicalKeyboardKey.bracketLeft);

      expect(openNoteBody(tester), 'First note');
      await next();
      expect(openNoteBody(tester), 'Second note');
      await next();
      expect(openNoteBody(tester), 'First note');
      await previous();
      expect(openNoteBody(tester), 'Second note');

      final results = prefs.resultsVisible;
      shortcuts.update(
        ShortcutAction.toggleResults,
        const ShortcutBinding(
          logicalKey: LogicalKeyboardKey.braceRight,
          physicalKey: PhysicalKeyboardKey.bracketRight,
          meta: true,
          shift: true,
        ),
      );
      await tester.pumpAndSettle();
      await next();
      expect(prefs.resultsVisible, !results);
      expect(
        openNoteBody(tester),
        'Second note',
        reason: 'the chord shows or hides the results now, and only that',
      );
      await previous();
      expect(openNoteBody(tester), 'First note');
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('off a Mac, Shift+Meta+] is no tab shortcut', (tester) async {
      asDesktop();
      await pumpApp(tester, size: const Size(1400, 800));
      notes.create(body: 'Second note');
      notes.create(body: 'First note');
      await tester.pumpAndSettle();
      await openTabs(tester, ['First note', 'Second note']);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      // Windows has no key code for a brace, so the event is a Mac's.
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.braceRight,
        platform: 'macos',
        physicalKey: PhysicalKeyboardKey.bracketRight,
      );
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.braceRight,
        platform: 'macos',
        physicalKey: PhysicalKeyboardKey.bracketRight,
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'First note');
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  group('voice choices survive a relaunch', () {
    void saveChoices(LocalStore saved) {
      saved.data['voice.transcriptEngine.v1'] = 'device';
      saved.data['voice.summaryEngine.v1'] = 'device';
      saved.data['voice.transcriptionDeclinedVersion.v1'] = 3;
    }

    void expectChoices(WidgetTester tester) {
      final voice = tester.widget<HomePage>(find.byType(HomePage)).voicePrefs!;
      expect(voice.transcriptEngine, TranscriptEngine.device);
      expect(voice.summaryEngine, SummaryEngine.device);
      expect(voice.transcriptionDeclinedVersion, 3);
    }

    testWidgets('when the notes load before the app starts', (tester) async {
      saveChoices(store);
      await pumpApp(tester);
      expectChoices(tester);
    });

    testWidgets('when the notes load behind the first frame', (tester) async {
      final deferredStore = DeferredMemoryStore();
      saveChoices(deferredStore);
      await tester.pumpWidget(
        KapyNotesApp(
          store: deferredStore,
          notes: NotesStore(deferredStore),
          rates: RatesRepository(deferredStore),
          prefs: LayoutPrefs(deferredStore),
          shortcuts: ShortcutPrefs(deferredStore),
        ),
      );
      deferredStore.completeLoad();
      await tester.pumpAndSettle();
      expectChoices(tester);
    });
  });

  testWidgets('a build with no sync keeps its tags across a relaunch', (
    tester,
  ) async {
    final tags = TagStore(store);
    await tags.load();
    await pumpApp(tester, tags: tags);
    final note = notes.create(body: 'Trip to Kochi');
    final shown = tester.widget<HomePage>(find.byType(HomePage)).tags!;
    shown.addTag(note.id, shown.create('Travel')!.id);
    await tester.pumpWidget(const SizedBox());

    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
    rates = RatesRepository(store);
    shortcuts = ShortcutPrefs(store);
    final relaunched = TagStore(store);
    expect(await relaunched.load(), isTrue);
    await pumpApp(tester, tags: relaunched);
    final home = tester.widget<HomePage>(find.byType(HomePage));
    expect(home.account, isNull);
    expect(home.tags, same(relaunched));
    expect(relaunched.tagsOf(note.id).map((t) => t.name.v), ['Travel']);
  });

  group('tags', () {
    late TagStore tags;

    setUp(() async {
      tags = TagStore(store);
      await tags.load();
    });

    List<String> namesOn(String noteId) => [
      for (final tag in tags.tagsOf(noteId)) tag.name.v,
    ];

    Future<void> openPicker(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('note-add-tag')));
      await tester.pumpAndSettle();
    }

    Future<void> typeAndEnter(WidgetTester tester, String text) async {
      await tester.enterText(
        find.byKey(const ValueKey('tag-picker-field')),
        text,
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    Future<void> openTagsFilter(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('notes-view')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notes-filter-tags')));
      await tester.pumpAndSettle();
    }

    String countOn(WidgetTester tester, Tag tag) => tester
        .widget<Text>(
          find
              .descendant(
                of: find.byKey(ValueKey('tag-filter-${tag.id}')),
                matching: find.byType(Text),
              )
              .last,
        )
        .data!;

    testWidgets('in dark, a tag row in the View menu lifts off the menu '
        'under the pointer (KAP-465)', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final note = notes.create(body: 'Call with Arjun');
      final work = tags.create('Work')!;
      tags.addTag(note.id, work.id);
      await pumpApp(tester, tags: tags);
      await openTagsFilter(tester);

      final row = find.byKey(ValueKey('tag-filter-${work.id}'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(row));
      await tester.pumpAndSettle();

      final palette = tester.element(row).palette;
      final fill =
          tester
                  .widget<Container>(
                    find
                        .descendant(of: row, matching: find.byType(Container))
                        .first,
                  )
                  .decoration!
              as BoxDecoration;
      expect(fill.color, palette.menuHighlight);
      expect(fill.color, isNot(palette.menuBackground));
    });

    testWidgets('+ Tag creates a tag, and its name in another case picks it', (
      tester,
    ) async {
      final note = notes.create(body: 'Trip to Kochi');
      await pumpApp(tester, tags: tags);
      await openPicker(tester);
      await typeAndEnter(tester, 'Travel');
      expect(namesOn(note.id), ['Travel']);

      tags.removeTag(note.id, tags.tags.single.id);
      await tester.pumpAndSettle();
      await typeAndEnter(tester, 'TRAVEL');
      expect(tags.tags, hasLength(1));
      expect(namesOn(note.id), ['Travel']);
    });

    testWidgets('the date line reads the day and the time, the tasks while '
        'the note has some, then each tag as its dot and its name', (
      tester,
    ) async {
      final note = notes.create(body: 'Call with Arjun\n☐ Send the deck');
      final work = tags.create('Work')!;
      final acme = tags.create('Acme')!;
      tags
        ..addTag(note.id, work.id)
        ..addTag(note.id, acme.id);
      await pumpApp(tester, tags: tags);

      final line = find.byType(NoteMetaRow);
      Finder onLine(Finder finder) =>
          find.descendant(of: line, matching: finder);
      final today = prefs.displayTime(notes.now());
      final date = onLine(
        find.text(
          '${SidebarTimestamp.shortDay(today, now: today)} · '
          '${SidebarTimestamp.clock(prefs.displayTime(note.updatedAt))}',
        ),
      );
      final progress = onLine(find.text('0 of 1 done'));
      expect(date, findsOneWidget);
      expect(progress, findsOneWidget);
      expect(onLine(find.textContaining('Edited')), findsNothing);
      expect(onLine(find.byType(ChecklistPie)), findsNothing);
      expect(onLine(find.text('·')), findsOneWidget);
      final chips = [
        for (final tag in [work, acme])
          find.byKey(ValueKey('tag-chip-${tag.id}')),
      ];
      for (final (index, tag) in [work, acme].indexed) {
        final dot = find.descendant(
          of: chips[index],
          matching: find.byType(TagDot),
        );
        expect(tester.widget<TagDot>(dot).colour, tagColourOf(tag.colour.v));
        expect(
          find.descendant(of: chips[index], matching: find.text(tag.name.v)),
          findsOneWidget,
        );
      }
      final add = find.byKey(const ValueKey('note-add-tag'));
      final order = [date, progress, ...chips, add];
      for (var index = 1; index < order.length; index++) {
        expect(
          tester.getRect(order[index]).left,
          greaterThan(tester.getRect(order[index - 1]).right),
        );
      }
    });

    testWidgets('at twice the text size the date line keeps its proportions: '
        'the dots between facts and + Tag grow with the words', (tester) async {
      notes.create(body: 'Call with Arjun\n☐ Send the deck');
      final sizes = <double, (double, double)>{};
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final scale in [1.0, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await pumpApp(tester, tags: tags);
        final line = find.byType(NoteMetaRow);
        final dot = tester.getRect(
          find.descendant(of: line, matching: find.text('·')),
        );
        final plus = tester.widget<KapyIcon>(
          find.descendant(
            of: find.byKey(const ValueKey('note-add-tag')),
            matching: find.byType(KapyIcon),
          ),
        );
        final progress = tester.getRect(
          find.descendant(of: line, matching: find.text('0 of 1 done')),
        );
        sizes[scale] = (progress.left - dot.right, plus.size!);
      }
      expect(sizes[2]!.$1, closeTo(sizes[1]!.$1 * 2, 1));
      expect(sizes[2]!.$2, sizes[1]!.$2 * 2);
    });

    testWidgets("a note from another day, with no tasks or tags, reads that "
        "day and its time alone, and a note given a day reads that day", (
      tester,
    ) async {
      final days = NoteDayStore(store);
      await days.load();
      final now = notes.now();
      final at = DateTime(now.year, now.month, now.day - 3, 8, 55);
      await notes.load();
      notes.importNotes([
        Note(id: 'old', body: 'Spare keys', createdAt: at, updatedAt: at),
      ]);
      await pumpApp(tester, tags: tags, days: days);

      final line = find.byType(NoteMetaRow);
      Finder onLine(Finder finder) =>
          find.descendant(of: line, matching: finder);
      final today = prefs.displayTime(now);
      final shown = prefs.displayTime(at);
      final clock = SidebarTimestamp.clock(shown);
      expect(
        onLine(
          find.text('${SidebarTimestamp.shortDay(shown, now: today)} · $clock'),
        ),
        findsOneWidget,
      );
      expect(onLine(find.textContaining('done')), findsNothing);
      expect(onLine(find.text('·')), findsNothing);
      expect(onLine(find.byType(TagDot)), findsNothing);
      expect(
        onLine(find.byKey(const ValueKey('note-add-tag'))),
        findsOneWidget,
      );

      final later = DateTime(today.year, today.month, today.day + 2);
      days.setDay('old', later);
      await tester.pumpAndSettle();
      expect(
        onLine(
          find.text('${SidebarTimestamp.shortDay(later, now: today)} · $clock'),
        ),
        findsOneWidget,
      );
    });

    testWidgets("⌘K sets the open note's time as its menu does: Remind me… "
        'with none, then Change reminder… or Change time… (KAP-848)', (
      tester,
    ) async {
      final days = NoteDayStore(store);
      await days.load();
      await notes.load();
      final note = notes.create(body: 'Renew passport');
      await pumpApp(tester, days: days);

      Future<Finder> quickFind(String typed, String action) async {
        await pressShortcut(
          tester,
          shortcuts.bindingFor(ShortcutAction.findNotes)!,
        );
        await tester.enterText(
          find.byKey(const ValueKey('command-menu-field')),
          typed,
        );
        await tester.pumpAndSettle();
        return find.byKey(ValueKey('command-menu-row-$action'));
      }

      expect(await quickFind('remind', 'Remind me…'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('command-menu')), findsNothing);
      expect(find.byType(WhenPicker), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('when-save')));
      await tester.pumpAndSettle();
      expect(find.byType(WhenPicker), findsNothing);
      expect(days.timeOf(note.id)?.alert, isTrue);

      expect(await quickFind('change', 'Change reminder…'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('command-menu-row-Remind me…')),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(WhenPicker), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(WhenPicker), findsNothing);

      final time = days.timeOf(note.id)!;
      days.setTime(note.id, days.dayOf(note.id)!, time.minute, alert: false);
      await tester.pumpAndSettle();
      expect(await quickFind('change', 'Change time…'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    });

    testWidgets("a note's tag is a small pill with its dot and its name, as "
        '2KEM-0 draws it', (tester) async {
      final note = notes.create(body: 'Trip to Kochi');
      tags.addTag(note.id, tags.create('Travel')!.id);
      await pumpApp(tester, tags: tags);

      final chip = find.byKey(ValueKey('tag-chip-${tags.tags.single.id}'));
      final palette = tester.element(chip).palette;
      final face = tester.widget<Container>(
        find.descendant(of: chip, matching: find.byType(Container)).first,
      );
      expect(
        face.decoration,
        BoxDecoration(
          color: palette.trackBackground,
          borderRadius: BorderRadius.circular(9),
        ),
      );
      expect(face.constraints?.minHeight, 17.5);
      final name = tester
          .widget<Text>(
            find.descendant(of: chip, matching: find.text('Travel')),
          )
          .style!;
      expect(name.color, palette.textTertiary);
      expect(name.fontSize, 11);
    });

    testWidgets('a name past 32 characters stops at 32', (tester) async {
      final note = notes.create(body: 'Long names');
      await pumpApp(tester, tags: tags);
      await openPicker(tester);
      await typeAndEnter(tester, 'x' * 33);
      expect(namesOn(note.id), ['x' * 32]);
    });

    testWidgets('a note takes at most 20 tags, and says so', (tester) async {
      final note = notes.create(body: 'Busy');
      tags.setTags(note.id, [
        for (var i = 0; i < noteTagsMax; i++) tags.create('tag $i')!.id,
      ]);
      await pumpApp(tester, tags: tags);
      await openPicker(tester);
      await typeAndEnter(tester, 'One more');
      expect(find.text('A note takes at most 20 tags.'), findsOneWidget);
      expect(tags.tags.map((tag) => tag.name.v), isNot(contains('One more')));
      expect(tags.tagsOf(note.id), hasLength(noteTagsMax));
    });

    testWidgets(
      'while Hidden is locked, no count includes it and no tag gives it away',
      (tester) async {
        final hidden = notes.create(body: 'Private');
        final open = notes.create(body: 'Public');
        notes.hide(hidden.id);
        prefs.load();
        prefs.hiddenFolderVisible = true;
        final work = tags.create('Work')!;
        final secret = tags.create('Secret')!;
        tags.addTag(open.id, work.id);
        tags.addTag(hidden.id, work.id);
        tags.addTag(hidden.id, secret.id);
        await pumpApp(tester, tags: tags, hiddenNotesGate: _HiddenGate());

        await openTagsFilter(tester);
        expect(countOn(tester, work), '1');
        expect(find.byKey(ValueKey('tag-filter-${secret.id}')), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        await openPicker(tester);
        expect(find.byKey(ValueKey('tag-row-${secret.id}')), findsNothing);
        await typeAndEnter(tester, 'secret');
        expect(find.text('Create “secret”'), findsOneWidget);
        expect(find.text(chooseAnotherName), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('tag-picker')),
            matching: find.textContaining(
              RegExp('hidden', caseSensitive: false),
            ),
          ),
          findsNothing,
        );
        expect(namesOn(open.id), ['Work']);
        expect(tags.tags, hasLength(2));
        await tester.tapAt(const Offset(1000, 700));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('notes-view')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('notes-filter-hidden')));
        await tester.pumpAndSettle();
        await openTagsFilter(tester);
        expect(countOn(tester, work), '2');
        expect(countOn(tester, secret), '1');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        await openPicker(tester);
        expect(find.byKey(ValueKey('tag-row-${secret.id}')), findsOneWidget);
        await typeAndEnter(tester, 'secret');
        expect(find.text(chooseAnotherName), findsNothing);
        expect(find.byKey(const ValueKey('tag-create')), findsNothing);
        expect(tags.tags, hasLength(2));
      },
    );

    testWidgets(
      'a name a locked Hidden tag holds is refused like any other clash',
      (tester) async {
        final hidden = notes.create(body: 'Private');
        notes.create(body: 'Public');
        notes.hide(hidden.id);
        prefs.load();
        prefs.hiddenFolderVisible = true;
        final work = tags.create('Work')!;
        tags.create('Home');
        final secret = tags.create('Secret')!;
        tags.addTag(hidden.id, secret.id);
        await pumpApp(tester, tags: tags, hiddenNotesGate: _HiddenGate());

        Future<void> refuses(String name) async {
          final hiddenText = find.textContaining('Hidden');
          final shown = hiddenText.evaluate().length;
          await tester.enterText(
            find.byKey(const ValueKey('tag-name-field')),
            name,
          );
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<Text>(find.byKey(const ValueKey('tag-name-refused')))
                .data,
            chooseAnotherName,
            reason: name,
          );
          expect(hiddenText, findsExactly(shown), reason: name);
        }

        Future<void> rename(String moreKey) async {
          await tester.tap(find.byKey(ValueKey(moreKey)));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('tag-action-rename')));
          await tester.pumpAndSettle();
        }

        await openTagsFilter(tester);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(
          location: tester.getCenter(
            find.byKey(ValueKey('tag-filter-${work.id}')),
          ),
        );
        await tester.pumpAndSettle();
        await rename('tag-filter-more-${work.id}');
        await refuses('secret');
        await refuses('HOME');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        await openSettings(tester, section: SettingsSection.notes);
        final row = find.byKey(ValueKey('settings-tag-${work.id}'));
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await rename('settings-tag-more-${work.id}');
        await refuses('Secret');
        await refuses('home');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(row, findsOneWidget);
        expect(find.byKey(const ValueKey('tag-name-field')), findsNothing);

        await tester.tap(find.byKey(const ValueKey('settings-new-tag')));
        await tester.pumpAndSettle();
        await refuses('secret');
        await refuses('Home');
        expect(tags.tags.map((tag) => tag.name.v), ['Work', 'Home', 'Secret']);
      },
    );

    testWidgets('a synced name arrives cut and sits on one line in Settings', (
      tester,
    ) async {
      final long = Tag.fromPayload(
        't1',
        Tag(
          id: 't1',
          name: Stamped('W' * 40, 1),
          colour: Stamped('teal', 1),
          order: Stamped(0, 1),
          createdAt: 1,
        ).toPayload(),
      )!;
      tags.applyRemoteTag(long, 1);
      await pumpApp(tester, tags: tags);
      await openSettings(tester, section: SettingsSection.notes);

      final name = find.descendant(
        of: find.byKey(const ValueKey('settings-tag-t1')),
        matching: find.text('W' * tagNameMax),
      );
      await tester.ensureVisible(name);
      await tester.pumpAndSettle();
      expect(name, findsOneWidget);
      final text = tester.widget<Text>(name);
      expect(text.maxLines, 1);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(tester.getSize(name).height, lessThan(24));
    });

    testWidgets('ticked tags narrow the list, any or all', (tester) async {
      final both = notes.create(body: 'Both');
      final workOnly = notes.create(body: 'Work only');
      notes.create(body: 'Bare');
      final work = tags.create('Work')!;
      final home = tags.create('Home')!;
      tags.setTags(both.id, [work.id, home.id]);
      tags.setTags(workOnly.id, [work.id]);
      await pumpApp(tester, tags: tags);

      String count() => spaceCount(tester)!;
      expect(count(), contains('3'));
      await openTagsFilter(tester);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('tag-filter-none')),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
      final ticked = find.byKey(const ValueKey('notes-filter-tags-ticked'));
      await tester.tap(find.byKey(const ValueKey('tag-filter-none')));
      await tester.pumpAndSettle();
      expect(count(), contains('1'));
      expect(
        find.descendant(of: ticked, matching: find.text('No tag')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('tag-filter-none')));
      await tester.pumpAndSettle();
      expect(ticked, findsNothing);
      await tester.tap(find.byKey(ValueKey('tag-filter-${work.id}')));
      await tester.pumpAndSettle();
      expect(count(), contains('2'));
      expect(find.byKey(const ValueKey('tag-filter-any')), findsNothing);
      expect(
        find.descendant(of: ticked, matching: find.text('Work')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(ValueKey('tag-filter-${home.id}')));
      await tester.pumpAndSettle();
      expect(count(), contains('2'));
      expect(find.byKey(const ValueKey('tag-filter-any')), findsOneWidget);
      expect(
        find.descendant(of: ticked, matching: find.text('2')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('tag-filter-all')));
      await tester.pumpAndSettle();
      expect(count(), contains('1'));
      await tester.tap(find.byKey(const ValueKey('tag-filter-none')));
      await tester.pumpAndSettle();
      expect(count(), contains('2'));
    });

    testWidgets('delete goes at once, and Undo puts the tag back in place', (
      tester,
    ) async {
      final note = notes.create(body: 'Plans');
      final ideas = tags.create('Ideas')!;
      final work = tags.create('Work')!;
      tags.setTags(note.id, [ideas.id, work.id]);
      await pumpApp(tester, tags: tags);

      unawaited(
        deleteTag(tester.element(find.byType(HomePage)), tags, (
          tag: ideas,
          count: 1,
        )),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(namesOn(note.id), ['Work']);
      expect(find.text('Deleted “Ideas”'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(namesOn(note.id), ['Ideas', 'Work']);
    });

    testWidgets("Kapy AI's delete asks once, and Undo puts the tag back", (
      tester,
    ) async {
      final note = notes.create(body: 'Plans');
      final ideas = tags.create('Ideas')!;
      final work = tags.create('Work')!;
      tags.setTags(note.id, [ideas.id, work.id]);
      await pumpApp(tester, tags: tags);

      unawaited(
        deleteTag(tester.element(find.byType(HomePage)), tags, (
          tag: ideas,
          count: 1,
        ), ask: true),
      );
      await tester.pumpAndSettle();
      expect(find.text('Delete “Ideas”?'), findsOneWidget);
      expect(
        find.textContaining("It's on 1 note. The notes stay as they are"),
        findsOneWidget,
      );
      expectDestructive(
        tester,
        find.byKey(const ValueKey('tag-delete-confirm')),
      );
      await tester.tap(find.byKey(const ValueKey('tag-delete-confirm')));
      await tester.pumpAndSettle();
      expect(namesOn(note.id), ['Work']);
      expect(find.text('Deleted “Ideas”'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(namesOn(note.id), ['Ideas', 'Work']);
    });

    testWidgets('Settings › Notes › Tags lists, creates and renames tags', (
      tester,
    ) async {
      final first = notes.create(body: 'One');
      final second = notes.create(body: 'Two');
      final work = tags.create('Work')!;
      tags.addTag(first.id, work.id);
      tags.addTag(second.id, work.id);
      await pumpApp(tester, tags: tags);
      await openSettings(tester, section: SettingsSection.notes);

      final row = find.byKey(ValueKey('settings-tag-${work.id}'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: row, matching: find.text('2 notes')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(ValueKey('settings-tag-more-${work.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tag-action-rename')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('tag-name-field')),
        'Office',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(tags.byId(work.id)!.name.v, 'Office');

      await tester.tap(find.byKey(const ValueKey('settings-new-tag')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('tag-name-field')),
        'office',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(tags.tags, hasLength(1));
    });

    testWidgets('on a phone the filter is a popover whose Tags page narrows '
        'the list live', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final hidden = notes.create(body: 'Private plan');
      final trip = notes.create(body: 'Trip to Kochi');
      notes.create(body: 'Groceries');
      notes.hide(hidden.id);
      final work = tags.create('Work')!;
      final secret = tags.create('Secret')!;
      tags.addTag(trip.id, work.id);
      tags.addTag(hidden.id, secret.id);
      await pumpApp(tester, size: const Size(390, 760), tags: tags);
      await showNotesList(tester);
      await openPhoneFilters(tester);

      await tester.tap(find.byKey(const ValueKey('sidebar-notes-filter')));
      await tester.pumpAndSettle();
      final popover = find.byKey(const ValueKey('notes-filter-popover'));
      expect(popover, findsOneWidget);
      expect(tester.getRect(popover).left, 12);
      expect(tester.getRect(popover).right, 378);
      expect(
        find.descendant(of: popover, matching: find.text('Filter')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('notes-filter-menu')), findsNothing);
      expect(find.text('Show'), findsOneWidget);
      expect(find.text('Media'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('notes-filter-tags')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('tag-filter-${work.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('tag-filter-${secret.id}')), findsNothing);
      await tester.tap(find.byKey(ValueKey('tag-filter-${work.id}')));
      await tester.pumpAndSettle();
      expect(find.text('Groceries'), findsNothing);
      expect(find.text('Trip to Kochi'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('notes-filter-back')));
      await tester.pumpAndSettle();
      expect(find.text('Work'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('notes-filter-done')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notes-filter-popover')), findsNothing);
      expect(find.text('Groceries'), findsNothing);
    });

    group('hold a tag', () {
      late Tag travel;
      late Tag home;
      late Note trip;
      Finder key(String name) => find.byKey(ValueKey(name));

      setUp(() {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        travel = tags.create('Travel')!;
        home = tags.create('Home')!;
        notes.create(body: 'Groceries');
        trip = notes.create(body: 'Lisbon');
        tags.addTag(trip.id, travel.id);
      });

      tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

      Future<void> phone(WidgetTester tester) async {
        await pumpApp(tester, size: const Size(390, 760), tags: tags);
        await showNotesList(tester);
        await openPhoneFilters(tester);
      }

      Future<void> tap(WidgetTester tester, String name) async {
        await tester.tap(key(name));
        await tester.pumpAndSettle();
      }

      Future<void> hold(WidgetTester tester, String name) async {
        final played = listenForHaptics(busy: false);
        await tester.longPress(key(name));
        await tester.pumpAndSettle();
        expect(played, [AppPlatform.isAndroid ? Felt.longPress : Felt.medium]);
        for (final action in ['rename', 'colour', 'manage', 'delete']) {
          expect(key('tag-action-$action'), findsOneWidget);
        }
      }

      testWidgets(
        'media, Any, All and No tag apply immediately; holding edits the named tag',
        (tester) async {
          tags.addTag(trip.id, home.id);
          tags.addTag(notes.create(body: 'Airport').id, travel.id);
          await phone(tester);
          await tap(tester, 'sidebar-notes-filter');
          expect(find.text('Tags'), findsOneWidget);
          expect(key('notes-filter-hidden'), findsNothing);
          expect(find.text('All selected'), findsOneWidget);
          await tap(tester, 'media-filter-Video');
          await tap(tester, 'media-filter-Image');
          await tap(tester, 'media-filter-Voice');
          expect(
            find.descendant(
              of: phoneFilteredChip,
              matching: find.text('Voice'),
            ),
            findsOneWidget,
          );
          await tap(tester, 'media-filter-All media');
          expect(phoneFilteredChip, findsNothing);
          await tap(tester, 'notes-filter-tags');
          await tap(tester, 'tag-filter-${travel.id}');
          expect(key('tag-filter-any'), findsNothing);
          await tap(tester, 'tag-filter-${home.id}');
          expect(find.byType(NoteRow), findsNWidgets(2));
          await tap(tester, 'tag-filter-all');
          expect(find.byType(NoteRow), findsOneWidget);
          await tap(tester, 'tag-filter-none');
          expect(find.byType(NoteRow), findsNWidgets(2));
          await tap(tester, 'tag-filter-any');
          expect(find.byType(NoteRow), findsNWidgets(3));
          await tap(tester, 'notes-filter-back');
          expect(find.text('Tags: Travel +2'), findsOneWidget);
          await hold(tester, 'notes-filter-tags');
          await tap(tester, 'tag-action-colour');
          await tap(tester, 'tag-colour-none');
          expect(tags.byId(travel.id)!.colour.v, 'none');
          expect(
            tester.getSemantics(key('notes-filter-chip-open')).label,
            'Travel, Home, No tag',
          );
        },
      );

      testWidgets('a swipe scrolls; a hold edits without filtering', (
        tester,
      ) async {
        for (var i = 0; i < 8; i++) {
          tags.create('Project $i');
        }
        await phone(tester);
        final pill = 'phone-tag-${travel.id}';
        final before = tester.getCenter(key(pill));
        await tester.drag(key(pill), const Offset(-80, 0));
        await tester.pumpAndSettle();
        expect(tester.getCenter(key(pill)).dx, lessThan(before.dx));
        expect(key('tag-action-rename'), findsNothing);
        await tester.ensureVisible(key(pill));
        await tester.pumpAndSettle();
        await hold(tester, pill);
        expect(phoneFilteredChip, findsNothing);
        final header = find.byType(KapyMenuSheetHeader);
        expect(
          find.descendant(of: header, matching: find.byType(TagDot)),
          findsOneWidget,
        );
        final height = tester.getSize(header).height;
        await tap(tester, 'tag-action-colour');
        expect(tester.getSize(header).height, height);
        expect(
          find.descendant(of: header, matching: find.text('Tag colour')),
          findsOneWidget,
        );
        await tap(tester, 'tag-colour-plum');
        expect(tags.byId(travel.id)!.colour.v, 'plum');
        expect(tester.getCenter(key(pill)).dx, lessThanOrEqualTo(before.dx));
        expect(find.byType(NoteRow), findsNWidgets(2));
      });

      testWidgets(
        'rename, refuse a duplicate, delete and undo on a selected pill',
        (tester) async {
          await phone(tester);
          final pill = 'phone-tag-${travel.id}';
          await tap(tester, pill);
          expect(find.byType(NoteRow), findsOneWidget);
          await putPhoneFiltersAway(tester);
          await hold(tester, pill);
          await tap(tester, 'tag-action-rename');
          await tester.enterText(key('tag-name-field'), ' home ');
          await tap(tester, 'tag-name-save');
          expect(key('tag-name-refused'), findsOneWidget);
          expect(namesOn(trip.id), ['Travel']);
          await tester.enterText(key('tag-name-field'), 'Trips');
          await tap(tester, 'tag-name-save');
          expect(namesOn(trip.id), ['Trips']);
          expect(tester.getSemantics(key(pill)).label, 'Trips');
          expect(find.byType(NoteRow), findsOneWidget);
          await hold(tester, pill);
          await tap(tester, 'tag-action-delete');
          expect(find.text('Delete “Trips”?'), findsOneWidget);
          expect(namesOn(trip.id), ['Trips']);
          await tap(tester, 'tag-delete-confirm');
          expect(phoneFilteredChip, findsNothing);
          expect(find.byType(NoteRow), findsNWidgets(2));
          await tester.tap(find.text('Undo'));
          await tester.pumpAndSettle();
          expect(namesOn(trip.id), ['Trips']);
          expect(tester.getSemantics(key(pill)).label, 'Trips');
          expect(find.byType(NoteRow), findsOneWidget);
        },
      );

      testWidgets(
        'holding a row closes Filter and opens the right Settings list',
        (tester) async {
          AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
          await phone(tester);
          await tap(tester, 'sidebar-notes-filter');
          await tap(tester, 'notes-filter-tags');
          final row = 'tag-filter-${travel.id}';
          expect(
            tester
                .getSemantics(key(row))
                .getSemanticsData()
                .hasAction(SemanticsAction.longPress),
            isTrue,
          );
          await hold(tester, row);
          expect(key('notes-filter-popover'), findsNothing);
          expect(phoneFilteredChip, findsNothing);
          await tap(tester, 'tag-action-manage');
          expect(
            key('settings-tag-${travel.id}').hitTestable(),
            findsOneWidget,
          );
        },
      );

      testWidgets('Edit tags and the screen reader reach the same actions', (
        tester,
      ) async {
        await phone(tester);
        final node = tester.getSemantics(key('phone-tag-${travel.id}'));
        node.owner!.performAction(node.id, SemanticsAction.longPress);
        await tester.pumpAndSettle();
        expect(key('tag-action-manage'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tap(tester, 'sidebar-notes-filter');
        await tap(tester, 'notes-filter-tags');
        await tap(tester, 'notes-filter-edit-tags');
        expect(key('settings-tag-${travel.id}').hitTestable(), findsOneWidget);
      });

      testWidgets('a moving chip reorders; a still one opens its options', (
        tester,
      ) async {
        tags.addTag(trip.id, home.id);
        await phone(tester);
        await tester.tap(inDay('Lisbon'));
        await tester.pumpAndSettle();
        final chip = 'tag-chip-${travel.id}';
        await tester.drag(
          key(chip),
          tester.getCenter(key('tag-chip-${home.id}')) -
              tester.getCenter(key(chip)),
        );
        await tester.pumpAndSettle();
        expect(key('tag-action-rename'), findsNothing);
        expect(namesOn(trip.id), ['Home', 'Travel']);
        await hold(tester, chip);
        await tap(tester, 'tag-action-colour');
        await tap(tester, 'tag-colour-sage');
        expect(tags.byId(travel.id)!.colour.v, 'sage');
        expect(key(chip), findsOneWidget);
        await pickPageAction(tester, 'tags');
        await hold(tester, 'tag-row-${home.id}');
        expect(key('tag-picker'), findsNothing);
        expect(namesOn(trip.id), ['Home', 'Travel']);
      });

      testWidgets('the tablet picker closes without tagging', (tester) async {
        await pumpApp(tester, size: const Size(1194, 834), tags: tags);
        await openPicker(tester);
        await hold(tester, 'tag-row-${home.id}');
        expect(key('tag-picker'), findsNothing);
        expect(namesOn(trip.id), ['Travel']);
      });

      testWidgets('a tag heading is editable, not the No tag heading', (
        tester,
      ) async {
        prefs.load();
        prefs.notesGrouping = NotesGrouping.byTag;
        final folders = FolderStore(store);
        await folders.load();
        await pumpApp(
          tester,
          size: const Size(1194, 834),
          tags: tags,
          folders: folders,
        );
        await tester.longPressAt(tester.getCenter(key('sidebar-group-No tag')));
        await tester.pumpAndSettle();
        expect(key('tag-action-rename'), findsNothing);
        await hold(tester, 'sidebar-group-Travel');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        final notebook = folders.create('Plans')!;
        folders.file([trip.id], notebook.id);
        prefs.foldersShown = true;
        await tester.pumpAndSettle();
        await tap(tester, 'notebook-row-${notebook.id}');
        await hold(tester, 'notebook-group-Travel');
      });

      testWidgets('a tablet search result and Tag note picker can edit a tag', (
        tester,
      ) async {
        await pumpApp(tester, size: const Size(1194, 834), tags: tags);
        Future<void> search(String query) async {
          tester.widget<Sidebar>(find.byType(Sidebar)).onSearch();
          await tester.pumpAndSettle();
          await tester.enterText(key('command-menu-field'), query);
          await tester.pumpAndSettle();
        }

        await search('#Tra');
        await hold(tester, 'command-menu-row-Travel');
        expect(key('command-menu-field'), findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await search('tag');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await hold(tester, 'tag-row-${home.id}');
        expect(key('command-menu-field'), findsNothing);
        expect(namesOn(trip.id), ['Travel']);
      });
    });

    testWidgets('⌘K # filters by a tag, and Tag note… tags the open note', (
      tester,
    ) async {
      final trip = notes.create(body: 'Trip to Kochi');
      notes.create(body: 'Groceries');
      final work = tags.create('Work')!;
      tags.addTag(trip.id, work.id);
      await pumpApp(tester, tags: tags);

      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.findNotes)!,
      );
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        '#wo',
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('command-menu')), findsNothing);
      final inList = find.descendant(
        of: find.byType(Sidebar),
        matching: find.text('Groceries'),
      );
      expect(inList, findsNothing);
      expect(find.text('Trip to Kochi'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('notes-filter-chip')));
      await tester.pumpAndSettle();
      await tester.tap(inList.first);
      await tester.pumpAndSettle();
      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.findNotes)!,
      );
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'tag',
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'Errands',
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final groceries = notes.notes.firstWhere(
        (note) => note.title == 'Groceries',
      );
      expect(namesOn(groceries.id), ['Errands']);
    });
  });

  testWidgets('opens on the empty state and builds a note from it', (
    tester,
  ) async {
    await pumpApp(tester);

    expect(emptyPage, findsOneWidget);
    expect(find.byType(PageToolbar), findsOneWidget);
    expect(find.text('No notes yet'), findsOneWidget);

    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();

    expect(emptyPage, findsNothing);
    expect(find.byType(NoteEditor), findsOneWidget);
    expect(notes.notes, hasLength(1));
  });

  testWidgets('opens a desktop note on a fresh line ready to type', (
    tester,
  ) async {
    store.data['notes.v1'] = [
      {
        'id': 'desktop-latest',
        'body': 'Desktop thought\nfinal line',
        'createdAt': 1000,
        'updatedAt': 2000,
      },
    ];
    await pumpApp(tester);

    final field = tester.widget<NoteField>(
      find.descendant(of: find.byType(NoteEditor), matching: noteField),
    );
    expect(field.controller.text, 'Desktop thought\nfinal line\n\n');
    expect(field.controller.selection.baseOffset, field.controller.text.length);
    expect(field.focusNode.hasFocus, isTrue);
    expect(notes.notes.single.body, 'Desktop thought\nfinal line');
  });

  testWidgets('ready-to-type behavior can be disabled on desktop', (
    tester,
  ) async {
    store.data['readyToTypeOnOpen.v1'] = false;
    store.data['notes.v1'] = [
      {
        'id': 'desktop-continue',
        'body': 'Leave this exactly here',
        'createdAt': 1000,
        'updatedAt': 2000,
      },
    ];
    final integration = DesktopIntegration(layoutPrefs: prefs);

    await pumpApp(tester, desktopIntegration: integration);

    final field = tester.widget<NoteField>(
      find.descendant(of: find.byType(NoteEditor), matching: noteField),
    );
    expect(field.controller.text, 'Leave this exactly here');
    expect(field.focusNode.hasFocus, isFalse);

    integration.onOpenRequested!();
    await tester.pump();
    expect(field.controller.text, 'Leave this exactly here');
    expect(field.focusNode.hasFocus, isFalse);

    await tester.tap(find.byKey(listNewKey()));
    await tester.pumpAndSettle();
    final newNoteField = tester.widget<NoteField>(
      find.descendant(of: find.byType(NoteEditor), matching: noteField),
    );
    expect(newNoteField.controller.text, Note.blankBody);
    expect(newNoteField.focusNode.hasFocus, isTrue);
  });

  group('a new note', () {
    const trip =
        'Flights to Lisbon are 900 for two, the hotel near Alfama is 120 a '
        'night, and the train to Sintra is cheap';

    // Naming is off by default; these speak for someone who turned it on.
    setUp(() => prefs.autoTitlesEnabled = true);

    Future<TextEditingController> newNote(WidgetTester tester) async {
      await tester.tap(find.byKey(listNewKey()));
      await tester.pumpAndSettle();
      return tester
          .widget<NoteField>(
            find.descendant(of: find.byType(NoteEditor), matching: noteField),
          )
          .controller;
    }

    testWidgets('opens on the line below New Note when it will be named', (
      tester,
    ) async {
      await pumpApp(tester, titleModel: _InstantTitles('Unused'));
      final field = await newNote(tester);
      expect(field.text, Note.blankBody);
      expect(field.selection, const TextSelection.collapsed(offset: 9));
      expect(notes.notes.first.title, 'New Note');
    });

    testWidgets('opens on New Note, selected, where nothing will name it', (
      tester,
    ) async {
      await pumpApp(tester);
      final field = await newNote(tester);
      expect(field.text, Note.blankBody);
      expect(
        field.selection,
        const TextSelection(baseOffset: 0, extentOffset: 8),
      );

      field.value = const TextEditingValue(
        text: 'Groceries\n',
        selection: TextSelection.collapsed(offset: 9),
      );
      await tester.pumpAndSettle();
      expect(
        notes.notes.first.title,
        'Groceries',
        reason: 'typed, it names it',
      );
    });

    testWidgets('with the setting off, opens on New Note, selected', (
      tester,
    ) async {
      prefs.autoTitlesEnabled = false;
      await pumpApp(tester, titleModel: _InstantTitles('Unused'));
      final field = await newNote(tester);
      expect(
        field.selection,
        const TextSelection(baseOffset: 0, extentOffset: 8),
      );
    });

    testWidgets('a caret in New Note takes all of it', (tester) async {
      await pumpApp(tester, titleModel: _InstantTitles('Unused'));
      final field = await newNote(tester);

      field.selection = const TextSelection.collapsed(offset: 3);
      await tester.pump();
      expect(
        field.selection,
        const TextSelection(baseOffset: 0, extentOffset: 8),
      );

      field.selection = const TextSelection.collapsed(offset: 8);
      await tester.pump();
      expect(
        field.selection,
        const TextSelection.collapsed(offset: 9),
        reason: 'right out of the title goes to the line below',
      );

      field.selection = const TextSelection(baseOffset: 0, extentOffset: 8);
      field.value = const TextEditingValue(
        text: 'Trip\n',
        selection: TextSelection.collapsed(offset: 4),
      );
      await tester.pumpAndSettle();
      expect(notes.notes.first.title, 'Trip');
      field.selection = const TextSelection.collapsed(offset: 2);
      await tester.pump();
      expect(
        field.selection,
        const TextSelection.collapsed(offset: 2),
        reason: 'a title they wrote is edited like any line',
      );
    });

    testWidgets('left alone, it is let go like any blank note', (tester) async {
      await pumpApp(tester);
      final before = notes.notes.length;
      await newNote(tester);
      expect(notes.notes.length, before + 1);
      await newNote(tester);
      expect(notes.notes.length, before + 1, reason: 'the blank one is reused');
    });

    testWidgets('is named by the model on this device after a pause', (
      tester,
    ) async {
      final model = _InstantTitles('lisbon trip budget.');
      await pumpApp(tester, titleModel: model);
      final field = await newNote(tester);
      field.value = const TextEditingValue(
        text: 'New Note\n$trip',
        selection: TextSelection.collapsed(offset: 9 + trip.length),
      );
      await tester.pump();
      expect(model.asked, 0);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(model.asked, 1);
      expect(notes.notes.first.title, 'Lisbon trip budget');
      expect(field.text, 'Lisbon trip budget\n$trip');
    });

    testWidgets('a title the model sends once the person is in New Note '
        'loses to what they type', (tester) async {
      final model = _LaterTitles();
      await pumpApp(tester, titleModel: model);
      final field = await newNote(tester);
      field.value = const TextEditingValue(
        text: 'New Note\n$trip',
        selection: TextSelection.collapsed(offset: 9 + trip.length),
      );
      await tester.pump(const Duration(seconds: 4));
      expect(model.asked, hasLength(1));
      final editor = tester.state<NoteEditorState>(find.byType(NoteEditor));
      expect(editor.selectionInTitle, isFalse);

      field.selection = const TextSelection.collapsed(offset: 3);
      await tester.pump();
      expect(
        field.selection,
        const TextSelection(baseOffset: 0, extentOffset: 8),
      );
      expect(editor.selectionInTitle, isTrue);

      model.asked.single.complete('Lisbon trip budget');
      await tester.pumpAndSettle();
      expect(field.text, 'New Note\n$trip');
      expect(notes.notes.first.title, 'New Note');

      field.value = const TextEditingValue(
        text: 'Holiday\n$trip',
        selection: TextSelection.collapsed(offset: 7),
      );
      await tester.pumpAndSettle();
      expect(field.text, 'Holiday\n$trip');
      expect(notes.notes.first.body, 'Holiday\n$trip');

      field.value = const TextEditingValue(
        text: 'New Note\n$trip',
        selection: TextSelection.collapsed(offset: 9 + trip.length),
      );
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(
        model.asked,
        hasLength(1),
        reason: 'named by the person for good, even put back to New Note',
      );
    });

    testWidgets('a note from another device is not named here', (tester) async {
      store.data['notes.v1'] = [
        {
          'id': 'from-the-phone',
          'body': 'New Note\n',
          'createdAt': 1000,
          'updatedAt': 2000,
        },
      ];
      final model = _InstantTitles('Lisbon trip');
      await pumpApp(tester, titleModel: model);
      await tester.enterNote('New Note\n$trip');
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(model.asked, 0);
      expect(notes.byId('from-the-phone')!.title, 'New Note');
    });

    testWidgets('with the setting off it stays New Note', (tester) async {
      final model = _InstantTitles('Lisbon trip');
      prefs.autoTitlesEnabled = false;
      await pumpApp(tester, titleModel: model);
      final field = await newNote(tester);
      field.value = const TextEditingValue(
        text: 'New Note\n$trip',
        selection: TextSelection.collapsed(offset: 9 + trip.length),
      );
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(model.asked, 0);
      expect(notes.notes.first.title, 'New Note');
    });

    // KAP-893: shown by its first line where its name shows, while its first
    // line, and so its title and what syncs, stay New Note.
    testWidgets('one left unnamed is called by its first line in the list '
        'and its tab', (tester) async {
      prefs.autoTitlesEnabled = false;
      await pumpApp(tester);
      final field = await newNote(tester);
      const body = 'New Note\nGroceries for Sunday\nmilk';
      field.value = const TextEditingValue(
        text: body,
        selection: TextSelection.collapsed(offset: body.length),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(notes.notes.first.title, 'New Note');
      expect(notes.notes.first.body, body);
      Finder inTabs(String text) => find.descendant(
        of: find.byType(NoteTabRow),
        matching: find.text(text),
      );
      expect(inTabs('Groceries for Sunday'), findsOneWidget);
      expect(inTabs('New Note'), findsNothing);
      expect(
        find.widgetWithText(NoteRow, 'Groceries for Sunday'),
        findsOneWidget,
      );
      expect(find.widgetWithText(NoteRow, 'New Note'), findsNothing);
    });
  });

  testWidgets('coming back the same day leaves the caret where it was', (
    tester,
  ) async {
    store.data['dailySeparators.v1'] = false;
    store.data['notes.v1'] = [
      {
        'id': 'desktop-return',
        'body': 'Earlier thought',
        'createdAt': 1000,
        'updatedAt': 2000,
      },
    ];
    final integration = DesktopIntegration(layoutPrefs: prefs);

    await pumpApp(tester, desktopIntegration: integration);
    final field = tester.widget<NoteField>(
      find.descendant(of: find.byType(NoteEditor), matching: noteField),
    );
    await tester.enterNote('Earlier thought\n\nMore');
    await tester.pumpAndSettle();
    // Somewhere in the middle, which is the position worth keeping: the end
    // is where an append session would have put it anyway.
    field.controller.selection = const TextSelection.collapsed(offset: 5);
    await tester.pump();
    field.focusNode.unfocus();
    await tester.pump();

    integration.onOpenRequested!();
    await tester.pump();

    // No blank lines appended, and the caret is still where it was left.
    expect(field.controller.text, 'Earlier thought\n\nMore');
    expect(field.controller.selection.baseOffset, 5);
    expect(field.focusNode.hasFocus, isTrue);
    expect(notes.notes.single.body, 'Earlier thought\n\nMore');
  });

  group("a computer's window", () {
    // Yesterday's caret: coming back used to start an append session for
    // it, which put a blank line under the note and the caret after it.
    void yesterdaysNote() {
      store.data['dailySeparators.v1'] = false;
      store.data['notes.v1'] = [
        {
          'id': 'desktop-back',
          'body': 'Earlier thought\nSecond line',
          'createdAt': 1000,
          'updatedAt': 2000,
        },
      ];
      store.data['caret.v1'] = {
        'desktop-back': [
          5,
          DateTime.now()
              .subtract(const Duration(days: 1))
              .millisecondsSinceEpoch,
        ],
      };
    }

    NoteField field(WidgetTester tester) => tester.widget<NoteField>(
      find.descendant(of: find.byType(NoteEditor), matching: noteField),
    );

    Future<void> caretAtFive(WidgetTester tester) async {
      field(tester).controller.selection = const TextSelection.collapsed(
        offset: 5,
      );
      await tester.pump();
    }

    void lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
      for (final state in states) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    testWidgets('that only gets the focus back from another app moves '
        'nothing: no keyboard taken, no caret moved, nothing added', (
      tester,
    ) async {
      yesterdaysNote();
      final integration = DesktopIntegration(layoutPrefs: prefs);
      await pumpApp(tester, desktopIntegration: integration);
      await caretAtFive(tester);
      final text = field(tester).controller.text;
      field(tester).focusNode.unfocus();
      await tester.pump();

      lifecycle(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      integration.onWindowFocus();
      await tester.pumpAndSettle();

      expect(field(tester).focusNode.hasFocus, isFalse);
      expect(field(tester).controller.text, text);
      expect(field(tester).controller.selection.baseOffset, 5);
    });

    testWidgets('that only gets the focus back leaves the keyboard with the '
        'note that had it, its caret where it was', (tester) async {
      yesterdaysNote();
      await pumpApp(tester);
      await caretAtFive(tester);
      expect(field(tester).focusNode.hasFocus, isTrue);
      final text = field(tester).controller.text;

      lifecycle(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      await tester.pumpAndSettle();

      expect(field(tester).focusNode.hasFocus, isTrue);
      expect(field(tester).controller.text, text);
      expect(field(tester).controller.selection.baseOffset, 5);
    });

    testWidgets('coming back from minimised leaves the keyboard with what '
        'had it, here the notes list, and the note does not take it', (
      tester,
    ) async {
      yesterdaysNote();
      final integration = DesktopIntegration(layoutPrefs: prefs);
      await pumpApp(tester, desktopIntegration: integration);
      await tester.tap(find.widgetWithText(NoteRow, 'Earlier thought'));
      await tester.pumpAndSettle();
      final had = FocusManager.instance.primaryFocus;
      expect(had, isNotNull);
      expect(had, isNot(isA<FocusScopeNode>()));
      expect(field(tester).focusNode.hasFocus, isFalse);

      integration.onWindowMinimize();
      lifecycle(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      integration.onWindowFocus();
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, same(had));
      expect(field(tester).focusNode.hasFocus, isFalse);
    });

    testWidgets('coming back from minimised gives the note the keyboard when '
        'nothing had it, with its caret where it was and nothing added', (
      tester,
    ) async {
      yesterdaysNote();
      final integration = DesktopIntegration(layoutPrefs: prefs);
      await pumpApp(tester, desktopIntegration: integration);
      await caretAtFive(tester);
      final text = field(tester).controller.text;
      field(tester).focusNode.unfocus();
      await tester.pump();

      integration.onWindowMinimize();
      lifecycle(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      integration.onWindowFocus();
      await tester.pumpAndSettle();

      expect(field(tester).focusNode.hasFocus, isTrue);
      expect(field(tester).controller.text, text);
      expect(field(tester).controller.selection.baseOffset, 5);
      expect(notes.notes.single.body, 'Earlier thought\nSecond line');
    });

    testWidgets('called up by the shortcut or the tray, the note that had '
        'the keyboard keeps it where it was', (tester) async {
      yesterdaysNote();
      final integration = DesktopIntegration(layoutPrefs: prefs);
      await pumpApp(tester, desktopIntegration: integration);
      await caretAtFive(tester);
      final text = field(tester).controller.text;

      integration.onOpenRequested!();
      await tester.pumpAndSettle();

      expect(field(tester).focusNode.hasFocus, isTrue);
      expect(field(tester).controller.text, text);
      expect(field(tester).controller.selection.baseOffset, 5);
    });
  });

  testWidgets('a caret left on another day starts a new append session', (
    tester,
  ) async {
    store.data['dailySeparators.v1'] = false;
    store.data['notes.v1'] = [
      {
        'id': 'desktop-return',
        'body': 'Earlier thought',
        'createdAt': 1000,
        'updatedAt': 2000,
      },
    ];
    // Yesterday's position, which load() throws away rather than offer back:
    // coming back tomorrow is starting something, not finishing it.
    store.data['caret.v1'] = {
      'desktop-return': [
        5,
        DateTime.now().subtract(const Duration(days: 1)).millisecondsSinceEpoch,
      ],
    };
    final integration = DesktopIntegration(layoutPrefs: prefs);

    await pumpApp(tester, desktopIntegration: integration);
    final field = tester.widget<NoteField>(
      find.descendant(of: find.byType(NoteEditor), matching: noteField),
    );

    expect(field.controller.text, 'Earlier thought\n\n');
    expect(field.controller.selection.baseOffset, field.controller.text.length);
    // And the blank line is presentation only until something is typed.
    expect(notes.notes.single.body, 'Earlier thought');
  });

  testWidgets('More pins the page\'s note, and keeps the window on top', (
    tester,
  ) async {
    await pumpApp(tester);
    final note = notes.create(body: 'alpha');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NoteRow, 'alpha'));
    await tester.pumpAndSettle();

    // A button, so it answers at once rather than after the drag region's
    // double-tap timeout.
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('page-more')),
        matching: find.byType(WindowDragArea),
      ),
      findsNothing,
    );
    await pickPageAction(tester, 'pin');
    expect(notes.isPinned(note.id), isTrue);

    await pickPageAction(tester, 'on-top');
    expect(prefs.alwaysOnTop, isTrue);
    await tester.tap(find.byKey(const ValueKey('page-more')));
    await tester.pumpAndSettle();
    expect(find.text('Unpin note'), findsOneWidget);
    expect(find.text('Stop keeping on top'), findsOneWidget);
    expect(find.text('Unpin note'), findsOneWidget);
  });

  testWidgets('on a computer typing says nothing of saving, on the note\'s '
      'date line or in the bar, in a narrow window and a wide one alike', (
    tester,
  ) async {
    final inBar = find.byKey(const ValueKey('page-saved'));
    final onDateLine = find.byKey(const ValueKey('note-saved'));
    final field = find.descendant(
      of: find.byType(NoteEditor),
      matching: noteField,
    );
    notes.create(body: 'alpha');
    await pumpApp(
      tester,
      size: LayoutPrefs.minimumWindowSize,
      sidebarVisible: false,
    );
    expect(tester.getSize(find.byType(PageToolbar)).width, lessThan(560));

    for (final words in ['alpha beta', 'alpha beta gamma']) {
      await tester.enterNote(words, field);
      await tester.pump();
      expect(find.text('Saving…'), findsNothing);
      await tester.pump(const Duration(milliseconds: 1100));
      expect(find.text('Saved'), findsNothing);
      expect(inBar, findsNothing);
      expect(onDateLine, findsNothing);
      await tester.pump(const Duration(milliseconds: 2400));
      tester.view.physicalSize = const Size(1100, 760);
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a first run opens on a page, with the notes list closed', (
    tester,
  ) async {
    // pumpApp speaks for an established user by default, so this is the one
    // place that asks for the state a new install actually starts in.
    await pumpApp(tester, sidebarVisible: false);

    expect(prefs.sidebarVisible, isFalse);
    // SplitView keeps the list mounted inside an OverflowBox and collapses
    // the container around it, so the list's own rect keeps its width either
    // way, the hide button in its header included, and geometry says nothing
    // here. The toolbar does: it offers to show the notes rather than to hide
    // them.
    expect(notesToggleWithLabel(showListWords), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(PageToolbar),
        matching: notesToggleWithLabel(hideListWords),
      ),
      findsNothing,
    );
  });

  testWidgets(
    'a list open over a narrow page stands beside it once the window widens',
    (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

      final barrier = find.byKey(const ValueKey('sidebar-overlay-barrier'));

      await pumpApp(tester, size: const Size(620, 620), sidebarVisible: false);

      await tester.tap(notesToggleWithLabel(showListWords));
      await tester.pumpAndSettle();
      expect(find.byType(Sidebar), findsOneWidget);
      expect(barrier, findsOneWidget);

      // Still on screen with room to stand beside the page, so it does.
      tester.view.physicalSize = const Size(760, 620);
      await tester.pumpAndSettle();
      expect(barrier, findsNothing);
      expect(prefs.sidebarVisible, isTrue);
      expect(
        tester.getRect(find.byType(Sidebar)).right,
        lessThanOrEqualTo(pageRect(tester).left),
      );

      // Narrowed again, the window folds it away and keeps every action.
      tester.view.physicalSize = const Size(622, 620);
      await tester.pumpAndSettle();
      expect(find.byType(Sidebar), findsNothing);
      expect(barrier, findsNothing);
      for (final key in ['page-show-list', 'page-more']) {
        expect(find.byKey(ValueKey(key)), findsOneWidget);
      }

      tester.view.physicalSize = const Size(760, 620);
      await tester.pumpAndSettle();
      expect(find.byType(Sidebar), findsOneWidget);
      expect(barrier, findsNothing);
    },
  );

  testWidgets(
    'Keep on top survives every desktop width, and never reaches a phone',
    (tester) async {
      // The bug this replaces: the compact toolbar is a second call site, and
      // it was reached by a narrow desktop window as well as by a phone. The
      // pin went missing on the desktop at small widths as a result.
      for (final size in [
        const Size(1100, 760),
        const Size(700, 620),
        LayoutPrefs.minimumWindowSize,
      ]) {
        await pumpApp(tester, size: size);
        await tester.tap(find.byKey(const ValueKey('page-more')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('page-more-on-top')),
          findsOneWidget,
          reason: 'Keep on top went missing at $size',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }

      // A phone has no window to float, so the control is absent rather than
      // present and inert.
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpApp(tester, size: const Size(420, 800));
      expect(findKapyIcon(KapyIcons.pinOutlined), findsNothing);
    },
  );

  group('Pin and Keep on top live in More', () {
    Finder lineOf(String value) => find.byKey(ValueKey('page-more-$value'));
    Future<void> openMore(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('page-more')));
      await tester.pumpAndSettle();
    }

    testWidgets('and the bar has no button for either, on any desktop, at '
        'any width', (tester) async {
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final buttons = find.descendant(
        of: find.byKey(const ValueKey('page-toolbar')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              RegExp(
                '^(Keep on top|Pin note|Unpin note)',
              ).hasMatch(widget.message ?? ''),
        ),
      );
      await notes.load();
      notes.create(body: 'alpha');
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        for (final size in [
          const Size(1100, 760),
          const Size(700, 620),
          LayoutPrefs.minimumWindowSize,
        ]) {
          for (final sidebarVisible in [true, false]) {
            await pumpApp(tester, size: size, sidebarVisible: sidebarVisible);
            for (final space in ['notes', 'drawings']) {
              await tester.tap(find.byKey(ValueKey('rail-$space')));
              await tester.pumpAndSettle();
              final reason =
                  '$space on ${platform.name} at $size, list $sidebarVisible';
              expect(buttons, findsNothing, reason: reason);
              expect(
                find.byKey(const ValueKey('page-more')),
                findsOneWidget,
                reason: reason,
              );
            }
          }
        }
      }
    });

    testWidgets(
      'the smallest window, 400 by 520, holds the rail, the list, the '
      'bar, a note and Settings whole on every desktop, at Large text too',
      (tester) async {
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        expect(LayoutPrefs.minimumWindowSize, const Size(400, 520));
        const window = Rect.fromLTWH(0, 0, 400, 520);
        bool inside(Rect rect) => rect == rect.intersect(window);
        final bar = find.byKey(const ValueKey('page-toolbar'));
        for (final platform in [
          TargetPlatform.macOS,
          TargetPlatform.windows,
          TargetPlatform.linux,
        ]) {
          AppPlatform.debugTargetPlatformOverride = platform;
          for (final scale in [1.0, 1.2]) {
            final reason = '${platform.name}, ${scale}x';
            await pumpApp(
              tester,
              size: LayoutPrefs.minimumWindowSize,
              textScaler: TextScaler.linear(scale),
            );
            notes.create(body: 'Groceries\nMilk 2.40\nBread 3.10\nTotal');
            await tester.pumpAndSettle();

            // The list, then the note over it with the list put away.
            for (final listShown in [true, false]) {
              final show = find.byKey(const ValueKey('page-show-list'));
              final list = find.byType(Sidebar);
              if (listShown && list.evaluate().isEmpty) {
                await tester.tap(show);
                await tester.pumpAndSettle();
              }
              final where = '$reason, list ${listShown ? 'shown' : 'away'}';
              expect(tester.takeException(), isNull, reason: where);
              for (final key in [
                'rail-notes',
                'rail-drawings',
                'rail-settings',
              ]) {
                final control = tester.getRect(find.byKey(ValueKey(key)));
                expect(inside(control), isTrue, reason: '$key, $where');
              }
              if (list.evaluate().isNotEmpty) {
                expect(inside(tester.getRect(list)), isTrue, reason: where);
              }
              if (!listShown) {
                final more = tester.getRect(
                  find.byKey(const ValueKey('page-more')),
                );
                expect(inside(tester.getRect(bar)), isTrue, reason: where);
                expect(
                  more,
                  more.intersect(tester.getRect(bar)),
                  reason: where,
                );
              }
              if (listShown) {
                await tester.tapAt(const Offset(390, 300));
                await tester.pumpAndSettle();
              }
            }

            await tester.tap(find.byKey(const ValueKey('rail-settings')));
            await tester.pumpAndSettle();
            expect(find.byType(SettingsDialog), findsOneWidget, reason: reason);
            expect(tester.takeException(), isNull, reason: reason);
            final done = tester.getRect(
              find.byKey(const ValueKey('settings-done')),
            );
            expect(inside(done), isTrue, reason: 'Done, $reason');
            await tester.tap(find.byKey(const ValueKey('settings-done')));
            await tester.pumpAndSettle();
          }
        }
      },
    );

    testWidgets('its pin line draws the one pin, to pin and to unpin', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final note = notes.create(body: 'alpha');
      await pumpApp(tester);
      final pin = find.descendant(
        of: lineOf('pin'),
        matching: findKapyIcon(KapyIcons.pinOutlined),
      );

      await openMore(tester);
      expect(find.text('Pin note'), findsOneWidget);
      expect(pin, findsOneWidget);
      await tester.tap(lineOf('pin'));
      await tester.pumpAndSettle();
      expect(notes.isPinned(note.id), isTrue);

      await openMore(tester);
      expect(find.text('Unpin note'), findsOneWidget);
      expect(pin, findsOneWidget);
    });

    testWidgets('More pins the note and floats the window, side by side, each '
        'saying which', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final note = notes.create(body: 'alpha');
      await pumpApp(tester);
      Finder says(String value, String text) =>
          find.descendant(of: lineOf(value), matching: find.text(text));
      // As the app's keycaps print it, rather than spelled out.
      expect(
        shortcuts.bindingFor(ShortcutAction.toggleAlwaysOnTop)!.keycapLabel,
        '⌃⌘T',
      );

      await openMore(tester);
      expect(says('pin', 'Pin note'), findsOneWidget);
      expect(says('on-top', 'Keep on top'), findsOneWidget);
      expect(says('on-top', '⌃⌘T'), findsOneWidget);
      expect(
        tester.getRect(lineOf('pin')).top,
        closeTo(tester.getRect(lineOf('on-top')).bottom, 0.01),
      );
      await tester.tap(lineOf('pin'));
      await tester.pumpAndSettle();
      expect(notes.isPinned(note.id), isTrue);

      // Turned on from Settings or its shortcut, the line follows.
      prefs.alwaysOnTop = true;
      await tester.pumpAndSettle();
      await openMore(tester);
      expect(says('pin', 'Unpin note'), findsOneWidget);
      expect(says('on-top', 'Stop keeping on top'), findsOneWidget);
      await tester.tap(lineOf('on-top'));
      await tester.pumpAndSettle();
      expect(prefs.alwaysOnTop, isFalse);
      expect(notes.isPinned(note.id), isTrue);

      await openMore(tester);
      await tester.tap(lineOf('pin'));
      await tester.pumpAndSettle();
      expect(notes.isPinned(note.id), isFalse);
    });

    testWidgets('More shows every line in full, with its shortcut, on every '
        'desktop', (tester) async {
      // Keep on top's label used to give way to "Cmd + Shift + T", and
      // Archive's to "Cmd + Delete".
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final lines = find.byType(KapyMenuActionRow);
      void expectInFull(String reason) {
        expect(lines, findsWidgets, reason: reason);
        for (final line in tester.renderObjectList<RenderParagraph>(
          find.descendant(of: lines, matching: find.byType(RichText)),
        )) {
          expect(
            line.didExceedMaxLines,
            isFalse,
            reason: '"${line.text.toPlainText()}" is cut short $reason',
          );
        }
      }

      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        // A fresh window on each, with nothing chosen yet.
        await tester.pumpWidget(const SizedBox.shrink());
        store = MemoryStore();
        notes = NotesStore(store);
        prefs = LayoutPrefs(store);
        rates = RatesRepository(store);
        shortcuts = ShortcutPrefs(store);
        await pumpApp(
          tester,
          size: LayoutPrefs.defaultWindowSize,
          sidebarVisible: false,
        );
        await openMore(tester);
        expect(find.text('Choose a note for this pane first'), findsOneWidget);
        expectInFull('with nothing open on ${platform.name}');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        await tester.tap(emptyStateNewNote());
        await tester.pumpAndSettle();
        notes.togglePinned(notes.notes.single.id);
        prefs.alwaysOnTop = true;
        await tester.pumpAndSettle();
        await openMore(tester);
        expectInFull('with a note open on ${platform.name}');
        for (final action in [
          ShortcutAction.splitEditor,
          ShortcutAction.toggleAlwaysOnTop,
          ShortcutAction.deleteNote,
        ]) {
          expect(
            find.descendant(
              of: lines,
              matching: find.text(shortcuts.bindingFor(action)!.keycapLabel),
            ),
            findsOneWidget,
            reason: '$action on ${platform.name}',
          );
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }
    });
  });

  testWidgets('keeps exchange-rate status out of the toolbar', (tester) async {
    await pumpApp(tester);

    expect(find.byType(PageToolbar), findsOneWidget);
    expect(find.textContaining('Rates'), findsNothing);
  });

  testWidgets('uses compact toolbar surfaces on desktop', (tester) async {
    await pumpApp(tester);
    notes.create();
    await tester.pumpAndSettle();

    expect(
      tester.getSize(find.byKey(const ValueKey('page-more'))),
      const Size(32, 28),
    );
    expect(tester.getSize(find.byType(NoteRow).first).height, 30);
  });

  testWidgets('dragging resizes and clicking hides the desktop sidebar', (
    tester,
  ) async {
    await pumpApp(tester);
    notes.create();
    await tester.pumpAndSettle();

    final divider = find.byKey(const ValueKey('sidebar-divider'));
    expect(divider, findsOneWidget);
    expect(
      find.byTooltip('Drag to resize. Click to hide notes.'),
      findsOneWidget,
    );

    await tester.drag(divider, const Offset(-240, 0));
    await tester.pumpAndSettle();

    expect(prefs.sidebarWidth, LayoutPrefs.minSidebarWidth);
    expect(prefs.sidebarVisible, isTrue);

    await tester.tap(find.byKey(const ValueKey('sidebar-divider')));
    await tester.pumpAndSettle();

    expect(prefs.sidebarVisible, isFalse);
    expect(find.byKey(const ValueKey('sidebar-divider')), findsNothing);
    expect(notesToggleWithLabel(showListWords), findsOneWidget);
  });

  // KAP-889: Sanjay's note on a fresh profile set to English (US). A plain
  // number is in the default currency, which India's time zone makes rupees
  // on a computer that says US, and which Settings › Currency can pick.
  group('a note of rupees on a device set to the US', () {
    const sanjay =
        'Rupees\n5 lakh rupees\ntwo thousand rupees\n20% of 300\nx = 4\n'
        'x * 2\n3 pm';

    String total(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const ValueKey('note-total')))
        .textSpan!
        .toPlainText()
        .replaceAll('\u00A0', ' ');

    Future<void> pumpAt(WidgetTester tester, Duration offset) async {
      store.data['rates.v1'] = RateSnapshot(
        base: 'USD',
        date: '15 Dec 2026',
        fetchedAt: DateTime(2026, 12, 15, 12),
        rates: const {'INR': 92.06, 'EUR': 0.86},
        provider: RateProvider.frankfurter,
      ).toJson();
      prefs = LayoutPrefs(
        store,
        locale: () => const Locale('en', 'US'),
        region: () async => 'US',
        utcOffset: () => offset,
      );
      await pumpApp(tester);
      await tester.tap(emptyStateNewNote());
      await tester.pumpAndSettle();
      await tester.enterNote(sanjay);
      await tester.pumpAndSettle();
    }

    testWidgets('totals in rupees in India\'s time zone', (tester) async {
      await pumpAt(tester, const Duration(hours: 5, minutes: 30));
      expect(prefs.defaultCurrency, 'INR');
      expect(total(tester), 'Total: 502,064.00 INR');
    });

    testWidgets('totals in dollars elsewhere, until Currency is set to '
        'rupees', (tester) async {
      await pumpAt(tester, const Duration(hours: -5));
      expect(prefs.defaultCurrency, 'USD');
      expect(total(tester), 'Total: 5,516.97 USD');

      await openSettings(tester, section: SettingsSection.general);
      final button = find.byKey(const ValueKey('currency-button'));
      await tester.ensureVisible(button);
      expect(
        find.descendant(
          of: button,
          matching: find.text('Match my region (USD)'),
        ),
        findsOneWidget,
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('currency-option-EUR')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('currency-option-EUR')),
          matching: find.text('EUR €'),
        ),
        findsOneWidget,
      );
      final search = find.byKey(const ValueKey('currency-search'));
      await tester.enterText(search, 'inr');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('currency-option-EUR')), findsNothing);
      expect(find.byKey(const ValueKey('currency-option-INR')), findsOneWidget);
      await tester.enterText(search, 'rupee');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('currency-option-EUR')), findsNothing);
      expect(find.text('INR ₹'), findsOneWidget);
      await tester.enterText(search, 'yen');
      await tester.pumpAndSettle();
      expect(find.text('No matching currencies'), findsOneWidget);
      await tester.enterText(search, 'rupee');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('currency-option-INR')));
      await tester.pumpAndSettle();
      expect(prefs.currency, 'INR');
      expect(store.data['currency.v1'], 'INR');
      expect(
        find.descendant(of: button, matching: find.text('INR')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('settings-done')));
      await tester.pumpAndSettle();
      expect(total(tester), 'Total: 502,064.00 INR');
    });
  });

  testWidgets('types into a note, calculates, and derives its title', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();

    await tester.enterNote('Weekend budget\ndinner = 64\ndinner * 3');
    await tester.pumpAndSettle();

    expect(find.widgetWithText(ResultChip, '192'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('note-total')))
          .textSpan!
          .toPlainText(),
      'Total: 64',
      reason: 'dinner * 3 is worked out from dinner, which is counted once',
    );
    expect(settingsAffordance(), findsOneWidget);
    // Note identity stays in the note list instead of being repeated in the
    // app-level toolbar.
    expect(notes.notes.single.title, 'Weekend budget');
    expect(find.widgetWithText(NoteRow, 'Weekend budget'), findsOneWidget);
    // Its tab names it; nothing else in the row does.
    final inRow = find.descendant(
      of: find.byType(PageToolbar),
      matching: find.text('Weekend budget'),
    );
    final inTabs = find.descendant(
      of: find.byType(NoteTabRow),
      matching: find.text('Weekend budget'),
    );
    expect(inRow.evaluate().length, inTabs.evaluate().length);
  });

  testWidgets("the notes list's name is handwritten, Shantell 22/28 at 500", (
    tester,
  ) async {
    await pumpApp(tester);
    final title = tester
        .widget<Text>(find.byKey(const ValueKey('sidebar-space-title')))
        .style!;
    expect(title.fontFamily, AppFonts.hand);
    expect(title.fontSize, 22);
    expect(title.height, 28 / 22);
    expect(
      title.fontVariations,
      contains(FontVariation('wght', AppWeight.drawn(500))),
    );
  });

  testWidgets('opens footer settings and resets desktop panel widths', (
    tester,
  ) async {
    store.data['sidebar.v1'] = 360.0;
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();

    await openSettings(tester, section: SettingsSection.notes);

    expect(find.byType(SettingsDialog), findsOneWidget);
    final dailyToggle = find.byKey(const ValueKey('daily-separators-toggle'));
    final compactSwitch = find.descendant(
      of: dailyToggle,
      matching: find.byKey(const ValueKey('compact-switch-indicator')),
    );
    expect(prefs.dailySeparatorsEnabled, isTrue);
    expect(tester.getSize(compactSwitch), const Size(32, 18));

    // Opening, the window and its widths are General's.
    await tester.tap(find.byKey(const ValueKey('settings-section-general')));
    await tester.pumpAndSettle();
    final readyToType = find.byKey(
      const ValueKey('ready-to-type-on-open-toggle'),
    );
    expect(prefs.readyToTypeOnOpen, isTrue);
    await tester.tap(readyToType);
    await tester.pumpAndSettle();
    expect(prefs.readyToTypeOnOpen, isFalse);

    final sidebarToggle = find.byKey(const ValueKey('sidebar-toggle'));
    await tester.ensureVisible(sidebarToggle);
    await tester.pumpAndSettle();
    await tester.tap(sidebarToggle);
    await tester.pumpAndSettle();
    expect(prefs.sidebarVisible, isFalse);

    final advanced = find.byKey(const ValueKey('settings-advanced'));
    await tester.ensureVisible(advanced);
    await tester.tap(advanced);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings-advanced-sheet')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('reset-panel-widths')));
    await tester.pumpAndSettle();
    expect(prefs.sidebarWidth, LayoutPrefs.defaultSidebarWidth);
    await tester.tap(find.byKey(const ValueKey('settings-advanced-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-advanced-sheet')), findsNothing);
  });

  testWidgets('spell check is native, subtle, and can be turned off', (
    tester,
  ) async {
    // Linux has no system spell checker, so the switch is left out there.
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();

    expect(prefs.spellCheckEnabled, isTrue);
    expect(
      tester.widget<NoteEditor>(find.byType(NoteEditor)).spellCheckEnabled,
      isTrue,
    );
    await tester.tap(
      find.descendant(of: find.byType(NoteEditor), matching: noteField),
    );
    await tester.pump();
    expect(tester.testTextInput.setClientArgs!['autocorrect'], isFalse);

    await openSettings(tester, section: SettingsSection.notes);
    final toggle = find.byKey(const ValueKey('spell-check-toggle'));
    expect(
      find.descendant(of: toggle, matching: find.text('Check spelling')),
      findsOneWidget,
    );
    // On a Mac, Settings starts under the window's row, so the switch may
    // be further down its pane.
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    expect(prefs.spellCheckEnabled, isFalse);
    expect(
      tester.widget<NoteEditor>(find.byType(NoteEditor)).spellCheckEnabled,
      isFalse,
    );
  });

  testWidgets('settings heads its groups in Figtree at the section weight', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();
    await openSettings(tester, section: SettingsSection.notes);

    final settings = find.byType(SettingsDialog);
    TextStyle styleOf(String label) {
      final finder = find.descendant(of: settings, matching: find.text(label));
      return DefaultTextStyle.of(
        tester.element(finder.first),
      ).style.merge(tester.widget<Text>(finder.first).style);
    }

    expect(styleOf('Typing').fontFamily, isNot('Shantell Sans'));
    // p-J-0 sets a group's heading at regular, 12 in a quieter grey, over
    // regular row titles.
    expect(
      styleOf('Typing').fontVariations,
      AppWeight.variations(AppWeight.regular),
    );
    expect(styleOf('A date line each day').fontFamily, isNot('Shantell Sans'));
    expect(
      styleOf(
            'Deleted notes wait in Recently deleted for 30 days. A note '
            'shared with others always asks.',
          ).fontWeight ??
          FontWeight.w400,
      FontWeight.w400,
    );
  });

  testWidgets('the times beside notes follow a change of the device\'s time '
      'zone within a minute, without a restart', (tester) async {
    final device = _DeviceZonePrefs(store);
    prefs = device;
    AppTimeZones.debugDeviceZone = () => device.zone;
    addTearDown(() => AppTimeZones.debugDeviceZone = null);
    final edited = DateTime.utc(2026, 12, 23, 9, 10);
    notes = NotesStore(store, now: () => edited);
    notes.create(body: 'Standup\nNotes');
    await pumpApp(tester, size: const Size(1400, 800));
    final before = clockTime(device.displayTime(edited));
    expect(find.text(before), findsWidgets);

    device
      ..zone = 'IST+05:30'
      ..offset = const Duration(hours: 5, minutes: 30);
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();

    final after = clockTime(device.displayTime(edited));
    expect(after, isNot(before));
    expect(find.text(after), findsWidgets);
    expect(find.text(before), findsNothing);
    expect(find.textContaining('· $after'), findsOneWidget);
  });

  testWidgets('selects and persists the note time zone from settings', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();
    await openSettings(tester, section: SettingsSection.general);

    // Rarely changed, so it waits behind Advanced….
    expect(find.byKey(const ValueKey('time-zone-setting')), findsNothing);
    final advanced = find.byKey(const ValueKey('settings-advanced'));
    await tester.ensureVisible(advanced);
    await tester.tap(advanced);
    await tester.pumpAndSettle();
    final setting = find.byKey(const ValueKey('time-zone-setting'));
    expect(
      find.descendant(of: setting, matching: find.text('Time zone')),
      findsOneWidget,
    );
    expect(find.text('This device · System time zone'), findsOneWidget);
    expect(
      find.text(
        'For note dates and times. Follows this device unless you pick one.',
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('settings-advanced-sheet')).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: setting, matching: find.byType(SettingsMenuButton)),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('time-zone-search')),
      'Kolkata',
    );
    await tester.pumpAndSettle();
    final kolkata = find.byKey(const ValueKey('time-zone-option-Asia/Kolkata'));
    expect(kolkata, findsOneWidget);
    await tester.tap(kolkata);
    await tester.pumpAndSettle();

    expect(prefs.timeZoneId, 'Asia/Kolkata');
    expect(
      find.descendant(of: setting, matching: find.textContaining('Kolkata')),
      findsOneWidget,
    );
    expect((LayoutPrefs(store)..load()).timeZoneId, 'Asia/Kolkata');
  });

  testWidgets('chooses a fixed startup note and can return to last opened', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();
    await tester.enterNote(
      'Daily log',
      find.descendant(of: find.byType(NoteEditor), matching: noteField),
    );
    await tester.pumpAndSettle();
    final id = notes.notes.single.id;

    await openSettings(tester, section: SettingsSection.general);
    final setting = find.byKey(const ValueKey('default-note-setting'));
    final button = find.descendant(
      of: setting,
      matching: find.byType(SettingsMenuButton),
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('default-note-option-$id')));
    await tester.pumpAndSettle();

    expect(prefs.defaultNoteId, id);
    expect(find.text('Daily log'), findsWidgets);

    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('default-note-option-last-opened')),
    );
    await tester.pumpAndSettle();
    expect(prefs.defaultNoteId, isNull);
  });

  testWidgets('names only a rate provider whose terms ask for it', (
    tester,
  ) async {
    // Frankfurter asks for no credit (its FAQ: "Do I need to credit
    // Frankfurter? No"); ExchangeRate-API's open access requires one.
    expect(RateProvider.frankfurter.attributionRequired, isFalse);
    expect(RateProvider.exchangeRateApi.attributionRequired, isTrue);
    expect(RateProvider.frankfurter.attributionLabel, 'Rates by Frankfurter');
    expect(
      RateProvider.frankfurter.attributionUrl.toString(),
      'https://frankfurter.dev',
    );
    // Keep the fallback's required exact credit pinned as well.
    expect(
      RateProvider.exchangeRateApi.attributionLabel,
      'Rates By Exchange Rate API',
    );
    expect(
      RateProvider.exchangeRateApi.attributionUrl.toString(),
      'https://www.exchangerate-api.com',
    );

    store.data['rates.v1'] = RateSnapshot(
      base: 'USD',
      date: '01 Sep 2026',
      fetchedAt: DateTime(2026, 9, 1, 12),
      rates: const {'EUR': 0.86},
      provider: RateProvider.frankfurter,
    ).toJson();

    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();
    await openSettings(tester, section: SettingsSection.general);

    expect(find.text('Exchange rates updated 01 Sep 2026.'), findsOneWidget);
    expect(find.byKey(const ValueKey('rate-attribution')), findsNothing);
    expect(find.textContaining('Frankfurter'), findsNothing);
  });

  testWidgets('a new install with no rates yet shows its money, and Settings '
      'the day the starting rates are from', (tester) async {
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();
    await tester.enterNote('Trip\nFlights: €412\nTotal');
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(ResultChip),
        matching: find.text('412.00 EUR'),
      ),
      findsNWidgets(2),
      reason: 'the line and the total',
    );

    await openSettings(tester, section: SettingsSection.general);

    expect(rates.refreshedDate, isNotEmpty);
    expect(
      find.text('Exchange rates updated ${rates.refreshedDate}.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('rate-attribution')), findsNothing);
    expect(store.data, isNot(contains(RatesRepository.storeKey)));
  });

  testWidgets('the ExchangeRate-API credit keeps the provider\'s words and '
      'reads as a quiet line, not a link in the accent', (tester) async {
    final launched = <String>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      final url = (call.arguments as Map?)?['url'];
      if (url is String) launched.add(url);
      return true;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    store.data['rates.v1'] = RateSnapshot(
      base: 'USD',
      date: '01 Sep 2026',
      fetchedAt: DateTime(2026, 9, 1, 12),
      rates: const {'EUR': 0.86},
      provider: RateProvider.exchangeRateApi,
    ).toJson();

    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();
    await openSettings(tester, section: SettingsSection.general);

    final credit = find.byKey(const ValueKey('rate-attribution'));
    await tester.ensureVisible(credit);
    final text = tester.widget<Text>(
      find.descendant(of: credit, matching: find.byType(Text)),
    );
    expect(text.data, 'Rates By Exchange Rate API');
    final palette = tester.element(credit).palette;
    expect(text.style!.color, palette.textTertiary);
    expect(text.style!.color, isNot(palette.accentText));
    expect(
      tester
          .widget<MouseRegion>(
            find
                .descendant(of: credit, matching: find.byType(MouseRegion))
                .first,
          )
          .cursor,
      SystemMouseCursors.click,
    );
    expect(find.text('Exchange rates updated 01 Sep 2026.'), findsOneWidget);

    await tester.tap(credit);
    await tester.pumpAndSettle();
    expect(launched, ['https://www.exchangerate-api.com']);
  });

  testWidgets("a time answer follows the region's clock as it changes", (
    tester,
  ) async {
    addTearDown(() => RegionTime.current.value = const RegionTime());
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();
    await tester.enterNote('Call\ntime in London');
    await tester.pumpAndSettle();
    Finder chip(Pattern text) => find.descendant(
      of: find.byType(ResultChip),
      matching: find.textContaining(text),
    );
    final clock24 = RegExp(r'^\d{1,2}:\d\d(:\d\d)?\s(GMT|BST)$');
    final clock12 = RegExp(r'^\d{1,2}:\d\d(:\d\d)?\s[AP]M\s(GMT|BST)$');
    expect(chip(clock24), findsOneWidget);

    // The open note re-evaluates against the new engine without being touched.
    RegionTime.current.value = const RegionTime(use24Hour: false);
    await tester.pumpAndSettle();
    expect(chip(clock12), findsOneWidget);
    expect(chip(clock24), findsNothing);

    RegionTime.current.value = const RegionTime(use24Hour: true);
    await tester.pumpAndSettle();
    expect(chip(clock24), findsOneWidget);
  });

  testWidgets('switches the number system and reformats live', (tester) async {
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();
    await tester.enterNote('Revenue\nrev = 7000000');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ResultChip, '7,000,000'), findsOneWidget);
    expect(find.byTooltip('7 million\nClick to copy'), findsOneWidget);

    await openSettings(tester, section: SettingsSection.general);
    final button = find.byKey(const ValueKey('number-system-button'));
    await tester.ensureVisible(button);
    // The sample beside it is what a number comes to, before it is opened.
    expect(find.text('1,234,567'), findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('number-system-indian')));
    await tester.pumpAndSettle();
    expect(prefs.numberSystem, NumberSystem.indian);
    expect(find.text('12,34,567'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('settings-done')));
    await tester.pumpAndSettle();

    // The open note re-evaluates against the new engine without being touched.
    expect(find.widgetWithText(ResultChip, '70,00,000'), findsOneWidget);
    expect(find.byTooltip('70 lakh\nClick to copy'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('note-total')))
          .textSpan!
          .toPlainText(),
      'Total: 70,00,000',
    );
  });

  testWidgets('changes the writing font live and persists it', (tester) async {
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();

    NoteField editor() => tester.widget<NoteField>(
      find.descendant(of: find.byType(NoteEditor), matching: noteField),
    );

    expect(prefs.writingFont, WritingFont.clean);
    expect(editor().style.fontFamily, WritingFont.clean.fontFamily);

    await openSettings(tester, section: SettingsSection.notes);
    expect(find.text('Writing font'), findsOneWidget);
    for (final font in WritingFont.values) {
      expect(find.byKey(ValueKey('writing-font-${font.name}')), findsOneWidget);
    }
    // Each choice shows "Aa" in the type it sets.
    Text labelOf(WritingFont font) => tester.widget<Text>(
      find.descendant(
        of: find.byKey(ValueKey('writing-font-${font.name}')),
        matching: find.text('Aa'),
      ),
    );
    expect(
      labelOf(WritingFont.handwritten).style?.fontVariations,
      WritingFont.handwritten.fontVariations,
    );
    expect(
      labelOf(WritingFont.mixed).style?.fontFamily,
      WritingFont.handwritten.fontFamily,
      reason: 'Mixed is named in the hand its titles are written in',
    );

    final monospace = find.byKey(const ValueKey('writing-font-monospace'));
    await tester.ensureVisible(monospace);
    await tester.pumpAndSettle();
    await tester.tap(monospace);
    await tester.pumpAndSettle();
    expect(prefs.writingFont, WritingFont.monospace);
    expect(editor().style.fontFamily, WritingFont.monospace.fontFamily);

    final restored = LayoutPrefs(store)..load();
    expect(restored.writingFont, WritingFont.monospace);
  });

  test('Pixel is kept, and a writing style from a later version reads as '
      'Clean', () {
    store.data['writingFont.v1'] = 'pixel';
    expect((LayoutPrefs(store)..load()).writingFont, WritingFont.pixel);
    store.data['writingFont.v1'] = 'a style from a later version';
    expect((LayoutPrefs(store)..load()).writingFont, WritingFont.clean);
  });

  Future<void> openPhoneSettings(
    WidgetTester tester,
    double width, {
    SettingsSection section = SettingsSection.notes,
  }) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 700);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSettings(
                context,
                layoutPrefs: LayoutPrefs(store)..load(),
                shortcuts: ShortcutPrefs(store)..load(),
                rates: RatesRepository(store),
                notes: notes,
                section: section,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    if (section != SettingsSection.notes) return;
    await tester.ensureVisible(
      find.byKey(const ValueKey('writing-font-pixel')),
    );
  }

  testWidgets('a phone shares a choice equally when its labels fit, each '
      'label measured in the face it is drawn in', (tester) async {
    double width(String key) => tester.getSize(find.byKey(ValueKey(key))).width;

    await openPhoneSettings(tester, 320);
    expect({
      for (final paper in PaperStyle.values) width('paper-style-${paper.name}'),
    }, hasLength(1));

    tester.view.physicalSize = const Size(390, 700);
    await tester.pumpAndSettle();
    expect({
      for (final font in WritingFont.values) width('writing-font-${font.name}'),
    }, hasLength(1));
  });

  testWidgets('a phone names the time zone it follows in a word, so neither '
      'line is cut', (tester) async {
    for (final width in [320.0, 390.0]) {
      await openPhoneSettings(tester, width, section: SettingsSection.general);
      final row = find.byKey(const ValueKey('time-zone-setting'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      for (final words in ['Time zone', 'This phone']) {
        final text = find.descendant(of: row, matching: find.text(words));
        expect(
          tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
          isFalse,
          reason: '$words at $width',
        );
      }
      expect(
        find.text(
          'For note dates and times. Follows this phone unless you pick one.',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('on a 320 pt phone all five writing styles keep their names', (
    tester,
  ) async {
    await openPhoneSettings(tester, 320);
    for (final font in WritingFont.values) {
      final label = find
          .descendant(
            of: find.byKey(ValueKey('writing-font-${font.name}')),
            matching: find.byType(Text),
          )
          .last;
      expect(
        tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
        isFalse,
        reason: font.name,
      );
    }
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('writing-font-handwritten')),
        matching: find.text('Hand'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('changes app text size live and persists it', (tester) async {
    notes.create(body: 'Readable everywhere');
    await pumpApp(tester);

    final editor = find.byType(NoteEditor).first;
    expect(MediaQuery.textScalerOf(tester.element(editor)).scale(10), 10);

    await openSettings(tester, section: SettingsSection.appearance);
    final large = find.byKey(const ValueKey('app-text-size-large'));
    await tester.ensureVisible(large);
    await tester.tap(large);
    await tester.pumpAndSettle();

    expect(prefs.appTextSize, AppTextSize.large);
    expect(MediaQuery.textScalerOf(tester.element(editor)).scale(10), 12);
    expect(MediaQuery.textScalerOf(tester.element(large)).scale(10), 12);
    expect((LayoutPrefs(store)..load()).appTextSize, AppTextSize.large);
  });

  testWidgets('the zoom keys step the whole window, persist, and reset it, '
      'leaving note text as it is', (tester) async {
    notes.create(body: 'Zoom this note\n2 + 2');
    await pumpApp(tester);

    double editorFontSize() => openNoteField(tester).style.fontSize!;
    Future<void> press(ShortcutAction action) =>
        pressShortcut(tester, shortcuts.bindingFor(action)!);

    final seen = <double>[];
    for (var i = 0; i < 7; i++) {
      await press(ShortcutAction.zoomIn);
      seen.add(prefs.zoom);
    }
    expect(seen, [1.1, 1.25, 1.5, 1.75, 2, 2, 2]);
    expect((LayoutPrefs(store)..load()).zoom, 2);
    expect(prefs.editorTextScale, 1);
    expect(editorFontSize(), WritingFont.clean.editorSize);

    for (var i = 0; i < 8; i++) {
      await press(ShortcutAction.zoomOut);
    }
    expect(prefs.zoom, 0.8);
    expect((LayoutPrefs(store)..load()).zoom, 0.8);

    await press(ShortcutAction.resetZoom);
    expect(prefs.zoom, 1);
    expect((LayoutPrefs(store)..load()).zoom, 1);
    expect(prefs.editorTextScale, 1);
  });

  testWidgets('Settings shows the zoom and steps it', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpApp(tester);
    await openSettings(tester, section: SettingsSection.appearance);
    final row = find.byKey(const ValueKey('zoom-setting'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: row, matching: find.text('Zoom')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.text('100%')),
      findsOneWidget,
    );
    // The note text size has its own row, in Notes.
    expect(find.byKey(const ValueKey('note-text-size-setting')), findsNothing);

    await tester.tap(
      find.descendant(
        of: row,
        matching: find.byKey(const ValueKey('stepper-up')),
      ),
    );
    await tester.pumpAndSettle();
    expect(prefs.zoom, 1.1);
    expect(
      find.descendant(of: row, matching: find.text('110%')),
      findsOneWidget,
    );
    expect(prefs.editorTextScale, 1);
  });

  testWidgets('at 150% the narrowest window, and a short one at 200%, keep '
      'every control in view', (tester) async {
    // The app draws a zoomed window as a screen of that much higher pixel
    // density, so these are the same windows on screen, laid out zoomed. The
    // narrowest window grows with the zoom, up to what the display holds.
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final bar = find.byKey(const ValueKey('page-toolbar'));
    for (final (zoom, window) in [
      (1.5, LayoutPrefs.minimumWindowSize * 1.5),
      (2.0, Size(LayoutPrefs.minimumWindowSize.width * 2, 876)),
    ]) {
      for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        for (final listShown in [true, false]) {
          final reason =
              '${(zoom * 100).round()}%, ${platform.name}, list '
              '${listShown ? 'shown' : 'hidden'}';
          await pumpApp(tester, sidebarVisible: listShown);
          prefs.zoom = zoom;
          tester.view.devicePixelRatio = zoom;
          tester.view.physicalSize = window;
          notes.create(body: 'Trip budget\nFlights 420 + hotel 380');
          await tester.pumpAndSettle();

          final page = tester.getRect(bar);
          final more = tester.getRect(find.byKey(const ValueKey('page-more')));
          expect(page.intersect(more), more, reason: 'page-more, $reason');
          final screen = Offset.zero & (window / zoom);
          for (final key in ['rail-notes', 'rail-drawings']) {
            final item = tester.getRect(find.byKey(ValueKey(key)));
            expect(screen.intersect(item), item, reason: '$key, $reason');
          }

          await openSettings(tester);
          final done = find.byKey(const ValueKey('settings-done'));
          expect(done, findsOneWidget, reason: reason);
          final doneRect = tester.getRect(done);
          expect(screen.intersect(doneRect), doneRect, reason: reason);
          final zoomRow = find.byKey(const ValueKey('zoom-setting'));
          await tester.ensureVisible(zoomRow);
          await tester.pumpAndSettle();
          for (final words in ['Zoom', '${(zoom * 100).round()}%']) {
            final text = find.descendant(
              of: zoomRow,
              matching: find.text(words),
            );
            expect(
              tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
              isFalse,
              reason: '$words, $reason',
            );
          }
          await tester.tap(done);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: reason);
        }
      }
    }
  });

  testWidgets(
    "the title bar wears the app's light or dark, not the desktop's",
    (tester) async {
      // Windows' caption, and the GTK header bar the Linux runner adds under
      // GNOME.
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      store.data['appearance.v1'] = 'dark';

      await pumpApp(tester);
      expect(prefs.appearance, AppearanceMode.dark);
      expect(titleBarsRequested, [
        true,
      ], reason: 'Dark against a light desktop gets a dark title bar');

      prefs.appearance = AppearanceMode.light;
      await tester.pumpAndSettle();
      expect(titleBarsRequested, [true, false]);

      prefs.appearance = AppearanceMode.system;
      await tester.pumpAndSettle();
      expect(
        titleBarsRequested,
        [true, false, false],
        reason: 'Auto on a light desktop is still light, now as the desktop\'s',
      );

      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      expect(titleBarsRequested, [
        true,
        false,
        false,
        true,
      ], reason: 'Auto follows the desktop as it turns dark');

      await tester.pump(const Duration(seconds: 1));
      expect(titleBarsRequested, [
        true,
        false,
        false,
        true,
      ], reason: 'rebuilds that change nothing send nothing');
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets('transparency thins the whole window, and persists', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();

    CalcPalette palette() => Theme.of(
      tester.element(find.byType(NoteEditor)),
    ).extension<CalcPalette>()!;

    // The fill actually painted behind the note list, rather than the palette
    // it was asked to derive it from.
    double sidebarAlpha() {
      final fill = tester.widget<ColoredBox>(
        find
            .descendant(
              of: find.byType(Sidebar),
              matching: find.byType(ColoredBox),
            )
            .first,
      );
      return fill.color.a;
    }

    // And the fill the page paints under the writing.
    double paperAlpha() {
      final page = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(NoteEditor),
              matching: find.byType(Container),
            )
            .first,
      );
      return page.color!.a;
    }

    final opaque = palette();
    final opaqueSidebarAlpha = sidebarAlpha();
    expect(prefs.transparencyEnabled, isFalse);
    expect(opaque.isGlass, isFalse);
    expect(paperAlpha(), 1);
    expect(
      windowGlassRequested,
      isFalse,
      reason: 'the window is told at launch which material to show',
    );

    await openSettings(tester, section: SettingsSection.appearance);
    // One slider whose left end is Off: moving it turns the mode on.
    final slider = find.byKey(const ValueKey('transparency-slider'));
    await tester.ensureVisible(slider);
    await tester.drag(slider, const Offset(40, 0));
    await tester.pumpAndSettle();

    expect(prefs.transparencyEnabled, isTrue);
    expect(windowGlassRequested, isTrue);
    expect(
      windowGlassAmount,
      prefs.transparencyAmount,
      reason: 'the window fades its own material to match the slider',
    );
    expect(palette().isGlass, isTrue);
    expect(
      sidebarAlpha(),
      opaqueSidebarAlpha,
      reason:
          'the notes list is a panel over the glass rather than part of it, '
          'and thinned with the chrome it came out further through than the '
          'paper beside it',
    );
    expect(paperAlpha(), lessThan(1));
    expect((LayoutPrefs(store)..load()).transparencyEnabled, isTrue);

    // Further along thins the paint further.
    final amount = prefs.transparencyAmount;
    final partPaperAlpha = paperAlpha();
    await tester.drag(slider, const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(prefs.transparencyAmount, greaterThan(amount));
    expect(paperAlpha(), lessThan(partPaperAlpha));
    expect(
      (LayoutPrefs(store)..load()).transparencyAmount,
      prefs.transparencyAmount,
    );
    expect(
      windowGlassAmount,
      prefs.transparencyAmount,
      reason: 'dragging the slider re-asks the window, not just the theme',
    );

    // The palette's colours are the same values; only the paint derived from
    // them thins. The type never does.
    expect(palette().editorBackground, opaque.editorBackground);
    expect(palette().surfaceBackground, opaque.surfaceBackground);
    expect(palette().textPrimary, opaque.textPrimary);
    expect(palette().textSecondary, opaque.textSecondary);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(highContrast: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpAndSettle();

    expect(
      prefs.transparencyEnabled,
      isTrue,
      reason: 'the choice is preserved',
    );
    expect(
      palette().isGlass,
      isFalse,
      reason: 'High Contrast asks for separation, so the window goes solid',
    );
    expect(sidebarAlpha(), opaqueSidebarAlpha);
    expect(paperAlpha(), 1);
  });

  testWidgets('transparency off is the slider at its Off end', (tester) async {
    await pumpApp(tester);
    await openSettings(tester, section: SettingsSection.appearance);
    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('transparency-slider')),
    );
    expect(prefs.transparencyEnabled, isFalse);
    expect(slider.value, 0);
  });

  testWidgets('a window that cannot blur keeps its opaque paint', (
    tester,
  ) async {
    // Windows 10 without the composition attribute answers no. Tints painted
    // over an unblurred window show black through every gap, so the setting
    // is kept but the surfaces are not thinned.
    windowGlassAvailable = false;
    store.data['transparencyEnabled.v1'] = true;
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();

    final palette = Theme.of(
      tester.element(find.byType(NoteEditor)),
    ).extension<CalcPalette>()!;
    expect(prefs.transparencyEnabled, isTrue);
    expect(windowGlassRequested, isTrue);
    expect(palette.isGlass, isFalse);
  });

  testWidgets('a desktop editor is a text field to assistive tools', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();

    // Dictation apps and text expanders do not type: they write into whatever
    // the system reports as the focused accessibility element, and only if it
    // is a text field. Switching that tree on is the runner's job (on macOS,
    // AccessibilityTree.swift; a handle taken here cannot do it, and this
    // binding holds one anyway). What the widgets owe the tree is a focused,
    // writable text-field node for the editor, so the words have a place to
    // land the moment the note is open.
    expect(
      tester.getSemantics(
        find.descendant(of: find.byType(NoteEditor), matching: noteField),
      ),
      isSemantics(isTextField: true, isFocused: true, isReadOnly: false),
    );
  });

  testWidgets('desktop can keep the app running and open it at login', (
    tester,
  ) async {
    // Linux offers the first only where a tray host answers its runner.
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    // Stands in for the runners, which a widget test has none of.
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    void mock(String name, Future<Object?> Function(MethodCall) handler) {
      final channel = MethodChannel(name);
      messenger.setMockMethodCallHandler(channel, handler);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    final native = <String>[];
    for (final name in ['window_manager', 'tray_manager']) {
      mock(name, (call) async {
        native.add(call.method);
        return call.method.startsWith('is') ? false : null;
      });
    }
    var openAtLogin = false;
    mock('kapynotes/login_item', (call) async {
      switch (call.method) {
        case 'isSupported':
          return true;
        case 'isEnabled':
          return openAtLogin;
        case 'setEnabled':
          openAtLogin = (call.arguments as Map)['enabled'] as bool;
          return null;
      }
      return null;
    });

    final integration = DesktopIntegration(layoutPrefs: prefs);
    await pumpApp(tester, desktopIntegration: integration);
    await openSettings(tester, section: SettingsSection.general);

    final keepRunning = find.byKey(const ValueKey('keep-running-toggle'));
    await tester.ensureVisible(keepRunning);

    // Desktop starts here rather than arriving by being asked.
    expect(prefs.keepRunningInBackground, isTrue);

    await tester.tap(keepRunning);
    await tester.pumpAndSettle();
    expect(prefs.keepRunningInBackground, isFalse);

    await tester.tap(keepRunning);
    await tester.pumpAndSettle();
    expect(prefs.keepRunningInBackground, isTrue);
    // The tray and the close button change meaning together, whichever way
    // the switch was moved.
    expect(native, containsAll(['setPreventClose', 'setIcon']));

    final login = find.byKey(const ValueKey('login-item-toggle'));
    await tester.ensureVisible(login);
    await tester.tap(login);
    await tester.pumpAndSettle();
    expect(openAtLogin, isTrue);

    // The toast that explains what the close button now does.
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('the startup row is absent where the OS has no mechanism', (
    tester,
  ) async {
    // Linux offers the tray row only where a tray host answers its runner.
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final channel = const MethodChannel('kapynotes/login_item');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);

    await pumpApp(
      tester,
      desktopIntegration: DesktopIntegration(layoutPrefs: prefs),
    );
    await openSettings(tester, section: SettingsSection.general);

    // A switch that cannot do anything is worse than no switch.
    expect(find.byKey(const ValueKey('login-item-toggle')), findsNothing);
    expect(find.byKey(const ValueKey('keep-running-toggle')), findsOneWidget);
  });

  testWidgets("the window's Keep running action opens Settings at that row, "
      "as Linux's can't-remind line asks", (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final integration = DesktopIntegration(layoutPrefs: prefs);
    await pumpApp(tester, desktopIntegration: integration);
    await tester.pumpAndSettle();

    integration.window!.openKeepRunning();
    await tester.pump();
    final keepRunning = find.byKey(const ValueKey('keep-running-toggle'));
    expect(keepRunning, findsOneWidget);
    // Revealed: the row it was sent to is lit for a moment, which a plain
    // open of General never does.
    var lit = false;
    for (var frame = 0; frame < 20 && !lit; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
      lit = tester
          .renderObjectList(find.byType(SettingsFlashLayer))
          .any((light) => ((paints..rrect()) as Matcher).matches(light, {}));
    }
    expect(lit, isTrue, reason: 'Keep running was never revealed');
    await tester.pumpAndSettle();
    final row = tester.getRect(keepRunning);
    final screen = tester.getRect(find.byType(MaterialApp).first);
    expect(row.top, greaterThanOrEqualTo(screen.top));
    expect(row.bottom, lessThanOrEqualTo(screen.bottom));
  });

  testWidgets('the system-wide new-note shortcut lands on a blank note', (
    tester,
  ) async {
    // Registering the hot key needs a host window manager, so this stands in
    // for the press itself: what the handler calls once the window is up.
    final integration = DesktopIntegration(layoutPrefs: prefs);
    await pumpApp(tester, desktopIntegration: integration);

    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();
    await tester.enterNote(
      'petrol 40',
      find.descendant(of: find.byType(NoteEditor), matching: noteField),
    );
    await tester.pumpAndSettle();

    expect(integration.onNewNoteRequested, isNotNull);
    integration.onNewNoteRequested!();
    await tester.pumpAndSettle();

    expect(notes.notes, hasLength(2));
    // The new note is the one being edited, and the old one is untouched.
    final editor = tester.widget<NoteField>(
      find.descendant(of: find.byType(NoteEditor), matching: noteField),
    );
    expect(editor.controller.text, Note.blankBody);
    expect(notes.notes.last.body, startsWith('petrol 40'));
  });

  testWidgets('Settings finds Search by K and by Shift and F, until Search '
      'is moved off its default', (tester) async {
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();
    await openSettings(tester, section: SettingsSection.shortcuts);

    final field = find.byKey(const ValueKey('settings-search'));
    final row = find.byKey(
      const ValueKey('settings-search-result-shortcut-row-findNotes'),
    );
    Future<void> search(String keys) async {
      await tester.enterText(field, keys);
      await tester.pumpAndSettle();
    }

    final defaults = ShortcutPrefs.defaultFor(ShortcutAction.findNotes)!;
    await search(defaults.keycapLabel);
    expect(row, findsOneWidget);
    await search(ShortcutPrefs.searchAlias.keycapLabel);
    expect(row, findsOneWidget);
    await search(AppPlatform.isMacOS ? 'Cmd' : 'Ctrl');
    expect(row, findsOneWidget);

    shortcuts.update(
      ShortcutAction.findNotes,
      ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyU,
        physicalKey: PhysicalKeyboardKey.keyU,
        meta: AppPlatform.isMacOS,
        control: !AppPlatform.isMacOS,
      ),
    );
    await tester.pumpAndSettle();
    await search(ShortcutPrefs.searchAlias.keycapLabel);
    expect(row, findsNothing);
  });

  testWidgets('shows and records every editable desktop shortcut', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(emptyStateNewNote());
    await tester.pumpAndSettle();
    await openSettings(tester, section: SettingsSection.shortcuts);

    // The shortcuts another app can refuse lead the pane, then the in-app
    // keys by what they act on: the list, the panes beside it, the window,
    // what goes into a note, and how it is formatted.
    Finder label(String text) => find.byWidgetPredicate(
      (widget) => widget is SettingsLabel && widget.text == text,
    );
    const headings = [
      'From anywhere',
      'Notes and search',
      'Tabs and panes',
      'Window',
      'Writing',
      'Formatting',
    ];
    for (final heading in headings) {
      expect(label(heading), findsOneWidget);
    }
    for (var index = 1; index < headings.length; index++) {
      expect(
        tester.getTopLeft(label(headings[index - 1])).dy,
        lessThan(tester.getTopLeft(label(headings[index])).dy),
      );
    }
    // The rail shows one pane at a time, so the general options are gone.
    expect(find.text('Daily separators'), findsNothing);
    for (final action in ShortcutAction.values) {
      if ((action == ShortcutAction.toggleKapyAi ||
              action == ShortcutAction.newKapyChat ||
              action == ShortcutAction.kapyAiLargeView) &&
          !kapyAiAvailable) {
        continue;
      }
      expect(find.text(action.label), findsWidgets);
    }

    final findButton = find.byKey(const ValueKey('shortcut-findNotes'));
    await tester.ensureVisible(findButton);
    await tester.tap(findButton);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('shortcut-recording-note')),
      findsOneWidget,
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyU);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyU);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();

    final recorded = shortcuts.bindingFor(ShortcutAction.findNotes)!;
    expect(recorded.logicalKey, LogicalKeyboardKey.keyU);
    expect(recorded.meta, isTrue);
    expect(recorded.shift, isTrue);
  });

  testWidgets('Keep on top answers from More in a narrow window', (
    tester,
  ) async {
    // The size a fresh install opens at.
    await pumpApp(tester, size: LayoutPrefs.defaultWindowSize);
    notes.create(body: 'alpha');
    await tester.pumpAndSettle();

    await pickPageAction(tester, 'on-top');
    expect(prefs.alwaysOnTop, isTrue);

    await pickPageAction(tester, 'on-top');
    expect(prefs.alwaysOnTop, isFalse);
  });

  testWidgets('rebinding a shortcut updates the hints already on screen', (
    tester,
  ) async {
    await pumpApp(tester);
    notes.create(body: 'alpha');
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(SpacesRail),
        matching: find.byTooltip(
          'Settings · ${shortcuts.bindingFor(ShortcutAction.openSettings)!.keycapLabel}',
        ),
      ),
      findsOneWidget,
    );

    // More prints Keep on top's shortcut as the keycaps do, and keeps up with
    // a new one.
    Finder onTopHint(String label) => find.descendant(
      of: find.byKey(const ValueKey('page-more-on-top')),
      matching: find.text(label),
    );
    final pin = shortcuts.bindingFor(ShortcutAction.toggleAlwaysOnTop)!;
    await tester.tap(find.byKey(const ValueKey('page-more')));
    await tester.pumpAndSettle();
    expect(onTopHint(pin.keycapLabel), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    shortcuts.update(
      ShortcutAction.toggleAlwaysOnTop,
      const ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyJ,
        physicalKey: PhysicalKeyboardKey.keyJ,
        meta: true,
        shift: true,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('page-more')));
    await tester.pumpAndSettle();
    final rebound = shortcuts.bindingFor(ShortcutAction.toggleAlwaysOnTop)!;
    expect(rebound.keycapLabel, isNot(pin.keycapLabel));
    expect(onTopHint(rebound.keycapLabel), findsOneWidget);
  });

  testWidgets('Import notes answers to a key the person gives it', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(shortcuts.bindingFor(ShortcutAction.importNotes), isNull);

    shortcuts.update(
      ShortcutAction.importNotes,
      const ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyI,
        physicalKey: PhysicalKeyboardKey.keyI,
        control: true,
        alt: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(find.byType(ImportNotes), findsOneWidget);
  });

  for (final (platform, glyphs) in [
    (TargetPlatform.macOS, true),
    (TargetPlatform.windows, false),
  ]) {
    testWidgets('Settings spells a shortcut as the menus do on '
        '${platform.name}: ${glyphs ? 'glyph keycaps' : 'Ctrl+ words'}', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpApp(tester);
      await openSettings(tester, section: SettingsSection.shortcuts);

      final binding = shortcuts.bindingFor(ShortcutAction.toggleResults)!;
      final keys = find.byKey(const ValueKey('shortcut-toggleResults'));
      await tester.ensureVisible(keys);
      // One cap per key: ⌘ and R on a Mac, Ctrl and R elsewhere.
      final caps = tester
          .widgetList<Text>(
            find.descendant(of: keys, matching: find.byType(Text)),
          )
          .map((text) => text.data)
          .toList();
      expect(caps, glyphs ? ['⌘', 'R'] : ['Ctrl', 'R']);
      expect(binding.keycapLabel, glyphs ? '⌘R' : 'Ctrl+R');
      expect(find.textContaining(' + '), findsNothing);
      expect(find.textContaining('Option'), findsNothing);
    });
  }

  // KAP-886: at the default window, Shortcuts' search says what it does in
  // full, and a shortcut with no keys says Not set and is set the same way.
  testWidgets('Shortcuts at the default window: the search fits, and an unset '
      'shortcut says Not set', (tester) async {
    await pumpApp(tester, size: LayoutPrefs.defaultWindowSize);
    await openSettings(tester, section: SettingsSection.shortcuts);
    final hint = find.descendant(
      of: find.byKey(const ValueKey('shortcut-filter')),
      matching: find.text('Search shortcuts'),
    );
    expect(hint, findsOneWidget);
    final words = tester.renderObject<RenderParagraph>(hint);
    expect(
      words.size.width,
      greaterThanOrEqualTo(words.getMaxIntrinsicWidth(double.infinity)),
      reason: 'drawn whole, not cut short',
    );
    expect(words.didExceedMaxLines, isFalse);

    for (final action in [
      ShortcutAction.importNotes,
      ShortcutAction.exportNote,
    ]) {
      final row = find.byKey(ValueKey('shortcut-row-${action.name}'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: row, matching: find.text('Not set')),
        findsOneWidget,
        reason: action.name,
      );
      expect(
        find.descendant(of: row, matching: find.text('None')),
        findsNothing,
      );
    }
    await tester.tap(find.byKey(const ValueKey('shortcut-importNotes')));
    await tester.pumpAndSettle();
    expect(find.text('Press new keys'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyY);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyY);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(shortcuts.bindingFor(ShortcutAction.importNotes), isNotNull);
  });

  // KAP-887: Shortcuts' own search finds a shortcut by what its row shows,
  // so Not set lists every shortcut with no keys.
  testWidgets('Shortcuts\' search lists every shortcut that says Not set', (
    tester,
  ) async {
    await pumpApp(tester, size: LayoutPrefs.defaultWindowSize);
    await openSettings(tester, section: SettingsSection.shortcuts);
    final unset = [
      for (final action in ShortcutAction.values)
        if (shortcuts.bindingFor(action) == null &&
            find
                .byKey(ValueKey('shortcut-row-${action.name}'))
                .evaluate()
                .isNotEmpty)
          action,
    ];
    expect(
      unset,
      containsAll([ShortcutAction.importNotes, ShortcutAction.exportNote]),
    );
    for (final query in ['Not set', 'not set', 'set', 'Not']) {
      await tester.enterText(
        find.byKey(const ValueKey('shortcut-filter')),
        query,
      );
      await tester.pumpAndSettle();
      for (final action in unset) {
        expect(
          find.byKey(ValueKey('shortcut-row-${action.name}')),
          findsOneWidget,
          reason: '$query: ${action.name}',
        );
      }
      expect(
        find.textContaining('No shortcut is called'),
        findsNothing,
        reason: query,
      );
    }
    await tester.enterText(
      find.byKey(const ValueKey('shortcut-filter')),
      'Not set',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('shortcut-row-toggleResults')),
      findsNothing,
      reason: 'a shortcut with keys is not Not set',
    );
  });

  testWidgets('a shortcut can be removed, and then answers nothing', (
    tester,
  ) async {
    await pumpApp(tester);
    notes.create(body: '2 + 2');
    await tester.pumpAndSettle();
    expect(prefs.resultsVisible, isTrue);

    await openSettings(tester, section: SettingsSection.shortcuts);
    final row = find.byKey(const ValueKey('shortcut-row-toggleResults'));
    final keys = find.byKey(const ValueKey('shortcut-toggleResults'));
    await tester.ensureVisible(keys);
    await tester.tap(keys);
    await tester.pumpAndSettle();

    // Backspace on its own takes it away.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.backspace);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();

    expect(shortcuts.bindingFor(ShortcutAction.toggleResults), isNull);
    // The row stays where it was — it is also the way to give the key back.
    expect(
      find.descendant(of: row, matching: find.text('Not set')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('settings-done')));
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();

    expect(prefs.resultsVisible, isTrue, reason: 'the chord is nobody\'s now');
  });

  testWidgets('Backspace on its own clears the shortcut being recorded', (
    tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester, section: SettingsSection.shortcuts);

    final row = find.byKey(const ValueKey('shortcut-findNotes'));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();

    // Bare Backspace cannot be recorded as a chord — a binding needs a
    // modifier — so it is free to mean "take this one away".
    await tester.sendKeyDownEvent(LogicalKeyboardKey.backspace);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();

    expect(shortcuts.bindingFor(ShortcutAction.findNotes), isNull);
    expect(find.byKey(const ValueKey('shortcut-recording-note')), findsNothing);
  });

  testWidgets('Ctrl+Tab leaves a list line alone on its way past', (
    tester,
  ) async {
    asDesktop();
    notes.create(body: 'alpha');
    notes.create(body: '\u2022 bravo');
    await pumpApp(tester, size: const Size(1400, 800));
    await openBehind(tester, find.widgetWithText(NoteRow, 'alpha'));
    expect(openNoteBody(tester), '\u2022 bravo');
    openNoteField(tester).focusNode.requestFocus();
    await tester.pump();

    // Opening a note parks the caret on the blank line underneath, and Tab
    // only claims a line that is actually a list item.
    Future<void> caretOnTheListLine() async {
      openNoteField(tester).controller.selection =
          const TextSelection.collapsed(offset: 4);
      await tester.pump();
    }

    const ctrl = LogicalKeyboardKey.controlLeft;
    Future<void> tab({bool control = false}) async {
      if (control) await tester.sendKeyDownEvent(ctrl);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
      if (control) await tester.sendKeyUpEvent(ctrl);
      await tester.pumpAndSettle();
    }

    // Plain Tab nests the item — which is what makes the next assertion mean
    // something, rather than passing because the caret was somewhere inert.
    await caretOnTheListLine();
    await tab();
    expect(openNoteBody(tester), '  \u25e6 bravo');

    // The same key carrying Ctrl belongs to the next tab. It has to
    // pass straight through the editor: nesting the item a second time on the
    // way out would be a keystroke nobody asked for.
    await caretOnTheListLine();
    await tab(control: true);
    expect(openNoteBody(tester), 'alpha');
    expect(
      notes.notes.map((note) => note.body.trimRight()),
      contains('  \u25e6 bravo'),
    );
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('each pane holds one note, and a note is never open twice', (
    tester,
  ) async {
    await pumpApp(tester);
    final first = notes.create(body: 'First note');
    final second = notes.create(body: 'Second note');
    final third = notes.create(body: 'Third note');
    await tester.pumpAndSettle();

    // A list click shows the note in place of the one on screen. Nothing
    // piles up behind it, and a lone pane has no title bar: it looks exactly
    // as the editor always has.
    await tester.tap(find.widgetWithText(NoteRow, 'Second note'));
    await tester.pumpAndSettle();
    expect(openNoteBody(tester), 'Second note');
    expect(find.byType(EditorPaneFrame), findsOneWidget);
    expect(find.byKey(const ValueKey('pane-title-0')), findsNothing);

    // More's Split view opens an empty pane beside the note, and
    // the list fills whichever pane has the focus: the new one.
    await pickPageAction(tester, 'split');
    expect(find.byType(EditorPaneFrame), findsNWidgets(2));
    expect(find.text('Choose a note'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-more')));
    await tester.pumpAndSettle();
    expect(
      find.text('Choose a note for this pane first'),
      findsOneWidget,
      reason: 'no second blank beside the first',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(NoteRow, 'Third note'));
    await tester.pumpAndSettle();
    expect(bodyInPane(tester, 0), 'Second note');
    expect(bodyInPane(tester, 1), 'Third note');

    // A note already on screen is selected where it is, never opened again,
    // and the list rings the one open beside it. The sidebar keeps the
    // keyboard until Right hands it to that editor.
    await tester.tap(find.widgetWithText(NoteRow, 'Second note'));
    await tester.pumpAndSettle();
    expect(find.byType(NoteEditor), findsNWidgets(2));
    expect(bodyInPane(tester, 1), 'Third note');
    expect(fieldInPane(tester, 0).focusNode.hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(fieldInPane(tester, 0).focusNode.hasFocus, isTrue);
    NoteRow row(String title) =>
        tester.widget<NoteRow>(find.widgetWithText(NoteRow, title));
    expect(row('Third note').openElsewhere, isTrue);
    expect(row('Second note').openElsewhere, isFalse);

    // The menu offers the side only to a note that is not on screen.
    await tester.tap(
      find.widgetWithText(NoteRow, 'Third note'),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('Open to the side'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await tester.tap(
      find.widgetWithText(NoteRow, 'First note'),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('Open in new tab'), findsOneWidget);
    await tester.tap(find.text('Open to the side'));
    await tester.pumpAndSettle();
    expect(
      [for (var index = 0; index < 3; index++) bodyInPane(tester, index)],
      ['Second note', 'First note', 'Third note'],
    );
    expect(fieldInPane(tester, 1).focusNode.hasFocus, isTrue);

    // Closing a pane takes the note off the screen and nothing else.
    await tester.tap(find.byKey(const ValueKey('close-pane-2')));
    await tester.pumpAndSettle();
    expect(find.byType(NoteEditor), findsNWidgets(2));
    expect(notes.byId(third.id)?.body, 'Third note');
    expect(notes.byId(first.id)?.isArchived, isFalse);
    expect(notes.byId(second.id)?.isArchived, isFalse);
  });

  testWidgets(
    'Split view from More takes the keyboard from the editor that had it, so '
    'the list fills the new pane',
    (tester) async {
      await pumpApp(tester);
      notes.create(body: 'Alpha');
      notes.create(body: 'Bravo');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Alpha'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(fieldInPane(tester, 0).focusNode.hasFocus, isTrue);

      await pickPageAction(tester, 'split');
      expect(fieldInPane(tester, 0).focusNode.hasFocus, isFalse);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'empty-pane');
      await tester.tap(find.widgetWithText(NoteRow, 'Bravo'));
      await tester.pumpAndSettle();
      expect(bodyInPane(tester, 0), 'Alpha');
      expect(bodyInPane(tester, 1), 'Bravo');
    },
  );

  testWidgets('three panes answer the split, focus and close shortcuts', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(1400, 800));
    notes.create(body: 'Left note');
    final middle = notes.create(body: 'Middle note');
    final right = notes.create(body: 'Right note');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NoteRow, 'Left note'));
    await tester.pumpAndSettle();

    Future<void> press(ShortcutAction action) =>
        pressShortcut(tester, shortcuts.bindingFor(action)!);

    // With one pane the close chord closes the tab, the last one too, and
    // Reopen brings it back.
    await press(ShortcutAction.closeTab);
    expect(find.byType(EditorPaneFrame), findsNothing);
    expect(emptyPage, findsOneWidget);
    await press(ShortcutAction.reopenTab);
    expect(find.byType(EditorPaneFrame), findsOneWidget);

    await press(ShortcutAction.splitEditor);
    await tester.tap(find.widgetWithText(NoteRow, 'Middle note'));
    await tester.pumpAndSettle();
    await press(ShortcutAction.splitEditor);
    await tester.tap(find.widgetWithText(NoteRow, 'Right note'));
    await tester.pumpAndSettle();
    expect(
      [for (var index = 0; index < 3; index++) bodyInPane(tester, index)],
      ['Left note', 'Middle note', 'Right note'],
    );

    // Three is as many as there are.
    await press(ShortcutAction.splitEditor);
    expect(find.byType(EditorPaneFrame), findsNWidgets(3));
    await tester.tap(find.byKey(const ValueKey('page-more')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.byKey(const ValueKey('page-more-split')),
          )
          .enabled,
      isFalse,
    );
    expect(find.text('Up to three notes side by side'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await press(ShortcutAction.focusSecondPane);
    expect(fieldInPane(tester, 1).focusNode.hasFocus, isTrue);
    await press(ShortcutAction.focusThirdPane);
    expect(fieldInPane(tester, 2).focusNode.hasFocus, isTrue);
    await press(ShortcutAction.focusFirstPane);
    expect(fieldInPane(tester, 0).focusNode.hasFocus, isTrue);

    // Every pane is a live editor on its own note.
    await tester.enterNote(
      'Middle note, edited',
      find.descendant(
        of: find.byType(EditorPaneFrame).at(1),
        matching: noteField,
      ),
    );
    await tester.pumpAndSettle();
    expect(notes.byId(middle.id)?.body, 'Middle note, edited');
    expect(bodyInPane(tester, 0), 'Left note');
    expect(bodyInPane(tester, 2), 'Right note');

    List<num> savedWeights() =>
        ((((store.data[EditorWorkspace.storeKey] as Map)['tabs'] as List).single
                    as Map)['weights']
                as List)
            .cast<num>();

    // A divider resizes the two panes either side of it, and is remembered.
    final before = savedWeights();
    await tester.drag(
      find.byKey(const ValueKey('editor-split-divider-0')),
      const Offset(60, 0),
    );
    await tester.pumpAndSettle();
    final after = savedWeights();
    expect(after[0], greaterThan(before[0]));
    expect(after[1], lessThan(before[1]));
    expect(after[2], closeTo(before[2], 1e-9));

    // A double click evens every pane out.
    final divider = find.byKey(const ValueKey('editor-split-divider-1'));
    await tester.tap(divider);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(divider);
    await tester.pumpAndSettle();
    for (final weight in savedWeights()) {
      expect(weight, closeTo(1 / 3, 1e-9));
    }

    // Closing the focused pane hands the focus to the pane beside it, and
    // leaves its note exactly as it was.
    await press(ShortcutAction.focusThirdPane);
    await press(ShortcutAction.closeTab);
    expect(find.byType(EditorPaneFrame), findsNWidgets(2));
    expect(notes.byId(right.id)?.body, 'Right note');
    expect(fieldInPane(tester, 1).focusNode.hasFocus, isTrue);

    // A pane that is not there cannot take the focus.
    await press(ShortcutAction.focusThirdPane);
    expect(fieldInPane(tester, 1).focusNode.hasFocus, isTrue);
  });

  group('tabs', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    Finder tabRow() => find.byType(NoteTabRow);
    Finder tab(String title) =>
        find.descendant(of: tabRow(), matching: find.text(title));
    List<String> tabTitles(WidgetTester tester) => [
      for (final tab in tester.widget<NoteTabRow>(tabRow()).tabs) tab.title,
    ];

    Future<void> press(WidgetTester tester, ShortcutAction action) =>
        pressShortcut(tester, shortcuts.bindingFor(action)!);

    Future<void> threeNotes(WidgetTester tester) async {
      await pumpApp(tester, size: const Size(1400, 800));
      notes.create(body: 'First note');
      notes.create(body: 'Second note');
      notes.create(body: 'Third note');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'First note'));
      await tester.pumpAndSettle();
    }

    /// The lines of the menu on screen, in order.
    List<String> menuLines(WidgetTester tester) => [
      for (final row in tester.widgetList<KapyMenuActionRow>(
        find.descendant(
          of: find.byKey(const ValueKey('kapy-context-menu')),
          matching: find.byType(KapyMenuActionRow),
        ),
      ))
        row.action.label,
    ];

    Future<void> rightClick(WidgetTester tester, Finder target) async {
      await tester.tapAt(
        tester.getCenter(target),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
    }

    testWidgets("a tab's right-click opens its note's menu from the notes "
        "list, the same lines in the same order, with the tab's own under it "
        '(KAP-751)', (tester) async {
      await threeNotes(tester);
      await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
      expect(tabTitles(tester), ['First note', 'Second note']);

      await rightClick(tester, find.widgetWithText(NoteRow, 'Second note'));
      final row = menuLines(tester);
      expect(row, containsAll(['Pin note', 'Share', 'Archive note']));
      expect(row, isNot(contains('Export…')));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await rightClick(tester, tab('Second note'));
      final shown = menuLines(tester);
      // Select picks notes in the list (KAP-902), which a tab is not in.
      expect(row.first, 'Select');
      expect(shown, [
        ...row.skip(1),
        'Keep tab on every day',
        'Close tab',
        'Close other tabs',
      ]);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // The note's own lines work from the tab: Pin note pins the note.
      final second = notes.notes.firstWhere((n) => n.title == 'Second note');
      await rightClick(tester, tab('Second note'));
      await tester.tap(find.byKey(ValueKey('pin-note-${second.id}')));
      await tester.pumpAndSettle();
      expect(notes.isPinned(second.id), isTrue);

      // And the tab's own: Close tab closes it.
      await rightClick(tester, tab('Second note'));
      await tester.tap(find.byKey(const ValueKey('tab-menu-close')));
      await tester.pumpAndSettle();
      expect(tabTitles(tester), ['First note']);
    });

    testWidgets('a focused tab opens the same menu from the keyboard, the '
        'menu key or Shift+F10 (KAP-751)', (tester) async {
      await threeNotes(tester);
      await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
      Focus.of(tester.element(tab('Second note'))).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.pumpAndSettle();
      expect(menuLines(tester), isEmpty, reason: 'F10 alone opens nothing');

      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(menuLines(tester), contains('Pin note'));
      expect(menuLines(tester), contains('Close tab'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(menuLines(tester), isEmpty);

      Focus.of(tester.element(tab('Second note'))).requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(menuLines(tester), contains('Share'));
    });

    testWidgets('a middle click opens a note in a tab right behind the one in '
        'front, and the row shows from the first tab on', (tester) async {
      await threeNotes(tester);
      expect(tabTitles(tester), ['First note'], reason: 'one tab has a row');
      expect(tester.getSize(tabRow()).height, ChromeCapsule.outer);

      await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
      expect(openNoteBody(tester), 'First note');
      expect(tabTitles(tester), ['First note', 'Second note']);
      expect(tester.getSize(tabRow()).height, ChromeCapsule.outer);

      // A note with a tab already, in front or behind, gets no second one.
      await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
      await openBehind(tester, find.widgetWithText(NoteRow, 'First note'));
      expect(tabTitles(tester), ['First note', 'Second note']);
      expect(openNoteBody(tester), 'First note');

      await tester.tap(tab('Second note'));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Second note');

      // ⌘W closes the tab in front, and its neighbour comes forward, the
      // left one for the last tab. The toast offers it back.
      await press(tester, ShortcutAction.closeTab);
      expect(openNoteBody(tester), 'First note');
      expect(tabTitles(tester), ['First note']);
      expect(find.text('Closed “Second note”'), findsOneWidget);
      await tester.tap(find.text('Reopen'));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Second note');
      expect(tabTitles(tester), ['First note', 'Second note']);

      // The × closes a tab behind and leaves the one in front alone.
      await tester.tap(find.byTooltip('Close tab'));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Second note');
      expect(tabTitles(tester), ['Second note']);

      // ⌘W closes the last tab too, and the row has nothing left to show.
      await press(tester, ShortcutAction.closeTab);
      expect(tabRow(), findsNothing);
      expect(emptyPage, findsOneWidget);

      // ⇧⌘T brings back the tab closed last, then the one before it, in front
      // and where it was.
      await press(tester, ShortcutAction.reopenTab);
      expect(openNoteBody(tester), 'Second note');
      await press(tester, ShortcutAction.reopenTab);
      expect(openNoteBody(tester), 'First note');
      expect(tabTitles(tester), ['First note', 'Second note']);
      expect(notes.notes, hasLength(3), reason: 'a tab closes no note');
    });

    testWidgets('a note opened from the list takes a new tab right after the '
        'one in front, and one already open comes forward (KAPY-129)', (
      tester,
    ) async {
      await threeNotes(tester);
      await tester.tap(find.widgetWithText(NoteRow, 'Second note'));
      await tester.pumpAndSettle();
      expect(tabTitles(tester), ['First note', 'Second note']);
      expect(openNoteBody(tester), 'Second note');

      await tester.tap(tab('First note'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Third note'));
      await tester.pumpAndSettle();
      expect(tabTitles(tester), ['First note', 'Third note', 'Second note']);
      expect(openNoteBody(tester), 'Third note');

      await tester.tap(find.widgetWithText(NoteRow, 'Second note'));
      await tester.pumpAndSettle();
      expect(tabTitles(tester), ['First note', 'Third note', 'Second note']);
      expect(openNoteBody(tester), 'Second note');

      // A new tab from + or ⌘T goes right after the one in front as well.
      await tester.tap(tab('First note'));
      await tester.pumpAndSettle();
      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.newNoteInNewTab)!,
      );
      expect(tabTitles(tester), [
        'First note',
        Note.untitled,
        'Third note',
        'Second note',
      ]);
      expect(notes.notes.where((note) => note.isEmpty), hasLength(1));
    });

    testWidgets('closing a tab shows the tab on its right, or on its left for '
        'the last, and the last one closed leaves a calm page (KAPY-129)', (
      tester,
    ) async {
      notes = NotesStore(store, now: noonClock());
      await threeNotes(tester);
      for (final title in ['Second note', 'Third note']) {
        await tester.tap(find.widgetWithText(NoteRow, title));
        await tester.pumpAndSettle();
      }
      expect(tabTitles(tester), ['First note', 'Second note', 'Third note']);

      await tester.tap(tab('Second note'));
      await tester.pumpAndSettle();
      await press(tester, ShortcutAction.closeTab);
      expect(tabTitles(tester), ['First note', 'Third note']);
      expect(openNoteBody(tester), 'Third note');

      Future<void> closeFront() async {
        final id = tester.widget<NoteTabRow>(tabRow()).activeId;
        await tester.tap(find.byKey(ValueKey('close-tab-$id')));
        await tester.pumpAndSettle();
      }

      await closeFront();
      expect(tabTitles(tester), ['First note']);
      expect(openNoteBody(tester), 'First note');

      await closeFront();
      expect(tabRow(), findsNothing);
      expect(emptyPage, findsOneWidget);
      final now = notes.now();
      expect(
        find.text(
          SidebarTimestamp.fullDay(DateTime(now.year, now.month, now.day)),
        ),
        findsOneWidget,
      );
      expect(find.text('No note open'), findsNothing);
      expect(notes.notes, hasLength(3), reason: 'a tab closes no note');

      await tester.tap(emptyStateNewNote());
      await tester.pumpAndSettle();
      expect(emptyPage, findsNothing);
      expect(tabTitles(tester), [Note.untitled]);
    });

    testWidgets('deleting, archiving or hiding an open note closes its tab as '
        'x would, and opens nothing in its place (KAPY-129)', (tester) async {
      await threeNotes(tester);
      final fourth = notes.create(body: 'Fourth note');
      for (final title in ['Second note', 'Third note', 'Fourth note']) {
        await tester.tap(find.widgetWithText(NoteRow, title));
        await tester.pumpAndSettle();
      }
      expect(tabTitles(tester), [
        'First note',
        'Second note',
        'Third note',
        'Fourth note',
      ]);
      final count = notes.notes.length;

      notes.archive(
        notes.notes.singleWhere((n) => n.title == 'Second note').id,
      );
      await tester.pumpAndSettle();
      expect(tabTitles(tester), ['First note', 'Third note', 'Fourth note']);
      expect(openNoteBody(tester), 'Fourth note');

      await tester.tap(tab('First note'));
      await tester.pumpAndSettle();
      notes.hide(notes.notes.singleWhere((n) => n.title == 'First note').id);
      await tester.pumpAndSettle();
      expect(tabTitles(tester), ['Third note', 'Fourth note']);
      expect(openNoteBody(tester), 'Third note');

      notes.delete(notes.notes.singleWhere((n) => n.title == 'Third note').id);
      await tester.pumpAndSettle();
      expect(tabTitles(tester), ['Fourth note']);
      expect(openNoteBody(tester), 'Fourth note');
      expect(notes.notes, hasLength(count - 3));

      notes.delete(fourth.id);
      await tester.pumpAndSettle();
      expect(tabRow(), findsNothing);
      expect(emptyPage, findsOneWidget);
    });

    testWidgets(
      'a launch brings back the tabs left, on the tab left (KAPY-129)',
      (tester) async {
        notes = NotesStore(store, now: noonClock());
        final first = notes.create(body: 'First note');
        final second = notes.create(body: 'Second note');
        final third = notes.create(body: 'Third note');
        store.data[EditorWorkspace.storeKey] = {
          'tabs': [
            for (final note in [first, second, third])
              {
                'panes': [note.id],
              },
          ],
          'tab': 1,
          'day': WritingStreak.dayOf(notes.now()),
        };
        await pumpApp(tester, size: const Size(1400, 800));
        expect(tabTitles(tester), ['First note', 'Second note', 'Third note']);
        expect(openNoteBody(tester), 'Second note');
        expect(notes.notes, hasLength(3));
      },
    );

    testWidgets('⇧⌘T again goes on back through the closed tabs, each to its '
        'place on the row with its caret where it was', (tester) async {
      await threeNotes(tester);
      notes.create(body: 'Fourth note');
      await tester.pumpAndSettle();
      for (final title in ['Fourth note', 'Third note', 'Second note']) {
        await openBehind(tester, find.widgetWithText(NoteRow, title));
      }
      expect(tabTitles(tester), [
        'First note',
        'Second note',
        'Third note',
        'Fourth note',
      ]);

      await tester.tap(tab('Third note'));
      await tester.pumpAndSettle();
      openNoteField(tester).controller.selection =
          const TextSelection.collapsed(offset: 3);
      await tester.pump();
      await press(tester, ShortcutAction.closeTab);
      await tester.tap(tab('First note'));
      await tester.pumpAndSettle();
      await press(tester, ShortcutAction.closeTab);
      expect(tabTitles(tester), ['Second note', 'Fourth note']);
      expect(find.text('Closed “First note”'), findsOneWidget);

      await press(tester, ShortcutAction.reopenTab);
      expect(openNoteBody(tester), 'First note');
      expect(tabTitles(tester), ['First note', 'Second note', 'Fourth note']);
      expect(
        find.text('Closed “First note”'),
        findsNothing,
        reason: 'the toast offers back a tab that is back',
      );

      await press(tester, ShortcutAction.reopenTab);
      expect(openNoteBody(tester), 'Third note');
      expect(
        openNoteField(tester).controller.selection,
        const TextSelection.collapsed(offset: 3),
      );
      expect(tabTitles(tester), [
        'First note',
        'Second note',
        'Third note',
        'Fourth note',
      ]);

      await press(tester, ShortcutAction.reopenTab);
      expect(tabTitles(tester), hasLength(4), reason: 'none is left closed');
    });

    testWidgets('a new install answers its shortcuts before anything is '
        'clicked', (tester) async {
      await pumpApp(tester, firstRun: true, size: const Size(1400, 800));
      expect(prefs.sidebarVisible, isTrue);

      // The welcome note waits untouched, without a caret.
      await press(tester, ShortcutAction.toggleSidebar);
      expect(prefs.sidebarVisible, isFalse);
    });

    testWidgets('a middle click and the menu open a tab behind', (
      tester,
    ) async {
      await threeNotes(tester);
      await tester.tap(
        find.widgetWithText(NoteRow, 'Second note'),
        buttons: kMiddleMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(tabTitles(tester), ['First note', 'Second note']);

      await tester.tap(
        find.widgetWithText(NoteRow, 'Third note'),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      // Hints are keycaps, and a modifier-click is its keycap and Click.
      expect(find.text('⌘↵'), findsOneWidget);
      expect(find.text('⌥ click'), findsOneWidget);
      await tester.tap(find.text('Open in new tab'));
      await tester.pumpAndSettle();
      expect(tabTitles(tester), ['First note', 'Third note', 'Second note']);
      expect(openNoteBody(tester), 'First note');

      // A note with a tab already is not offered another.
      await tester.tap(
        find.widgetWithText(NoteRow, 'Second note'),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('Open in new tab'), findsNothing);
      expect(find.text('Open to the side'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    });

    testWidgets('Back and Forward walk the notes shown, mouse buttons too', (
      tester,
    ) async {
      await threeNotes(tester);
      await tester.tap(find.widgetWithText(NoteRow, 'Second note'));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Second note');
      expect(tabTitles(tester), [
        'First note',
        'Second note',
      ], reason: 'a plain click opens a new tab right after the one in front');

      await press(tester, ShortcutAction.goBack);
      expect(openNoteBody(tester), 'First note');
      await press(tester, ShortcutAction.goForward);
      expect(openNoteBody(tester), 'Second note');

      await tester.tapAt(
        tester.getCenter(find.byType(NoteEditor)),
        buttons: kBackMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'First note');
    });

    testWidgets('⌘↵ in the list sends the note the arrows reached to a tab '
        'behind', (tester) async {
      await threeNotes(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Second note');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'First note');
      expect(tabTitles(tester), ['First note', 'Second note']);
    });

    testWidgets('a click in the list ends the walk, so ⌘↵ after it moves '
        'nothing', (tester) async {
      await threeNotes(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Second note');

      await tester.tap(find.widgetWithText(NoteRow, 'Third note'));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Third note');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Third note');
      expect(tabTitles(tester), ['First note', 'Second note', 'Third note']);
    });

    testWidgets(
      "a new day opens today's notes in today's own tabs, and makes no "
      'blank note',
      (tester) async {
        // A minute apart, early today: on the real clock the two could share
        // a millisecond, which the store keeps, or not, and which one comes
        // in front turned on that.
        final now = DateTime.now();
        var clock = DateTime(now.year, now.month, now.day);
        notes = NotesStore(store, now: () => clock);
        final first = notes.create(body: 'First note');
        clock = clock.add(const Duration(minutes: 1));
        final second = notes.create(body: 'Second note');
        store.data[EditorWorkspace.storeKey] = {
          'tabs': [
            {
              'panes': [first.id],
            },
            {
              'panes': [second.id],
            },
          ],
          'tab': 1,
          'day': WritingStreak.dayOf(now) - 1,
        };
        await pumpApp(tester, size: const Size(1400, 800));
        expect(notes.notes.where((note) => note.isEmpty), isEmpty);
        // The earliest started first, the one edited last in front.
        expect(tabTitles(tester), ['First note', 'Second note']);
        expect(openNoteBody(tester), 'Second note');
        expect(notes.notes.map((note) => note.id), [second.id, first.id]);
      },
    );

    testWidgets('a new day starts on the note chosen to open on launch', (
      tester,
    ) async {
      notes = NotesStore(store, now: noonClock());
      final first = notes.create(body: 'First note');
      final second = notes.create(body: 'Second note');
      prefs.defaultNoteId = first.id;
      store.data[EditorWorkspace.storeKey] = {
        'tabs': [
          {
            'panes': [second.id],
          },
        ],
        'day': WritingStreak.dayOf(notes.now()) - 1,
      };
      await pumpApp(tester, size: const Size(1400, 800));
      expect(openNoteBody(tester), 'First note');
      expect(notes.notes, hasLength(2), reason: 'no draft beside it');
    });

    testWidgets('coming back past midnight with the microphone on changes '
        'nothing: the recording carries on and the note stays in front', (
      tester,
    ) async {
      var clock = DateTime(2026, 11, 18, 23, 40);
      final temp = Directory.systemTemp.createTempSync('kapy-new-day');
      addTearDown(() => temp.deleteSync(recursive: true));
      notes = NotesStore(
        store,
        now: () => clock,
        blobs: BlobStore(directory: temp),
      );
      final first = notes.create(body: 'First note');
      final recorder = FakeVoiceRecorder(writesFile: false);
      final recording = VoiceRecordingController(
        recorder: recorder,
        tempDirectory: temp,
      );
      addTearDown(recording.dispose);
      await pumpApp(tester, size: const Size(1400, 800), recording: recording);
      expect(await recording.start(noteId: first.id), isTrue);
      // Written here, because the recorder's own write is real file work that
      // never finishes on the test's fake clock.
      final tone = File('test/fixtures/tone_5s.m4a').readAsBytesSync();
      File(recorder.startedAt!).writeAsBytesSync(tone);
      await tester.pump();

      // Away past midnight with the microphone on, and back.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      clock = DateTime(2026, 11, 19, 8);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(recording.isRecording, isTrue);
      expect(notes.notes, hasLength(1), reason: 'no blank draft is made');
      expect(openNoteBody(tester), 'First note');
      expect(tabTitles(tester), ['First note']);

      await tester.runAsync(recording.cancel);
      await tester.pump(const Duration(seconds: 10));
    });

    group('coming back on a later day, as a launch would open it', () {
      late DateTime clock;

      Future<void> away(WidgetTester tester, DateTime back) async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        clock = back;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump(HomePage.pressWithFocus);
        await tester.pumpAndSettle();
      }

      Future<Note> pumpOnEighteenth(
        WidgetTester tester, {
        DesktopIntegration? desktopIntegration,
      }) async {
        clock = DateTime(2026, 11, 18, 22);
        notes = NotesStore(store, now: () => clock);
        final note = notes.create(body: 'Written on the 18th');
        await pumpApp(
          tester,
          size: const Size(1400, 800),
          desktopIntegration: desktopIntegration,
        );
        expect(openNoteBody(tester), 'Written on the 18th');
        return note;
      }

      testWidgets("after midnight today's notes open, with no blank note, and "
          "the 18th's tabs wait in its own row", (tester) async {
        await pumpOnEighteenth(tester);
        clock = DateTime(2026, 11, 19, 7);
        final today = notes.create(body: 'Written on the 19th');
        await away(tester, DateTime(2026, 11, 19, 8));

        expect(tabTitles(tester), ['Written on the 19th']);
        expect(openNoteBody(tester), 'Written on the 19th');
        expect(notes.notes, hasLength(2), reason: 'no blank note is made');
        expect(notes.byId(today.id), isNotNull);
        expect(
          tester.widget<DayNavigator>(find.byType(DayNavigator)).today,
          DateTime(2026, 11, 19),
        );

        await pickDay(tester, DateTime(2026, 11, 18));
        expect(tabTitles(tester), ['Written on the 18th']);
      });

      testWidgets("after midnight with nothing written today, today's own "
          'page opens and no note is made', (tester) async {
        await pumpOnEighteenth(tester);
        await away(tester, DateTime(2026, 11, 19, 8));

        final row = find.byType(NoteTabRow);
        expect(
          row.evaluate().isEmpty || tester.widget<NoteTabRow>(row).tabs.isEmpty,
          isTrue,
          reason: "the 18th's tab is not on the 19th's row",
        );
        expect(notes.notes, hasLength(1), reason: 'no blank note is made');
        expect(
          tester.widget<DayNavigator>(find.byType(DayNavigator)).today,
          DateTime(2026, 11, 19),
        );
        await pickDay(tester, DateTime(2026, 11, 18));
        expect(tabTitles(tester), ['Written on the 18th']);
      });

      testWidgets('the note chosen to open on launch comes forward, as on a '
          'launch', (tester) async {
        final first = await pumpOnEighteenth(tester);
        final chosen = notes.create(body: 'Chosen to open');
        prefs.defaultNoteId = chosen.id;
        await away(tester, DateTime(2026, 11, 19, 8));
        expect(openNoteBody(tester), 'Chosen to open');
        expect(notes.byId(first.id), isNotNull);
      });

      testWidgets("on a computer, a plain switch back from another app after "
          'midnight leaves the tabs, when the window was touched within the '
          'hour', (tester) async {
        await pumpOnEighteenth(tester);
        clock = DateTime(2026, 11, 18, 23, 58);
        await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
        clock = DateTime(2026, 11, 19, 0, 2);
        notes.create(body: 'Written on the 19th');
        await away(tester, DateTime(2026, 11, 19, 0, 5));

        expect(tabTitles(tester), ['Written on the 18th']);
        expect(openNoteBody(tester), 'Written on the 18th');
      });

      testWidgets("on a computer, coming back from minimised on a later day "
          "brings today's tabs, even within the hour", (tester) async {
        final integration = DesktopIntegration(layoutPrefs: prefs);
        await pumpOnEighteenth(tester, desktopIntegration: integration);
        clock = DateTime(2026, 11, 18, 23, 58);
        await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
        clock = DateTime(2026, 11, 19, 0, 2);
        notes.create(body: 'Written on the 19th');
        integration.onWindowMinimize();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        clock = DateTime(2026, 11, 19, 0, 5);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        integration.onWindowFocus();
        await tester.pumpAndSettle();

        expect(tabTitles(tester), ['Written on the 19th']);
      });

      testWidgets('on a computer, a window only covered by other windows '
          '(which macOS reports as hidden) and shown again after midnight '
          'leaves the tabs, when it was touched within the hour', (
        tester,
      ) async {
        final integration = DesktopIntegration(layoutPrefs: prefs);
        await pumpOnEighteenth(tester, desktopIntegration: integration);
        clock = DateTime(2026, 11, 18, 23, 58);
        await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
        clock = DateTime(2026, 11, 19, 0, 2);
        notes.create(body: 'Written on the 19th');
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        clock = DateTime(2026, 11, 19, 0, 5);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        integration.onWindowFocus();
        await tester.pump(HomePage.pressWithFocus);
        await tester.pumpAndSettle();

        expect(tabTitles(tester), ['Written on the 18th']);
        expect(openNoteBody(tester), 'Written on the 18th');
      });

      testWidgets('on a computer, a click that brings the window forward '
          'after an hour lands on what was shown, and the tabs stay', (
        tester,
      ) async {
        await pumpOnEighteenth(tester);
        clock = DateTime(2026, 11, 19, 7);
        notes.create(body: 'Written on the 19th');
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        clock = DateTime(2026, 11, 19, 8);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump(const Duration(milliseconds: 30));
        expect(tabTitles(tester), ['Written on the 18th']);
        await tester.tapAt(tester.getCenter(find.byType(NoteEditor)));
        await tester.pump(HomePage.pressWithFocus);
        await tester.pumpAndSettle();

        expect(tabTitles(tester), ['Written on the 18th']);
        expect(openNoteBody(tester), 'Written on the 18th');
      });

      testWidgets('the same day, coming back changes nothing', (tester) async {
        await pumpOnEighteenth(tester);
        clock = DateTime(2026, 11, 18, 22, 5);
        final second = notes.create(body: 'Second on the 18th');
        await tester.pumpAndSettle();
        await tester.tap(tab('Written on the 18th'));
        await tester.pumpAndSettle();
        expect(notes.byId(second.id), isNotNull);
        final shown = tabTitles(tester);
        await away(tester, DateTime(2026, 11, 18, 23, 30));
        expect(tabTitles(tester), shown);
        expect(openNoteBody(tester), 'Written on the 18th');
      });

      test('the week moves at midnight where notes keep their time, '
          "behind the device's zone or ahead of it", () {
        for (final (zone, at, wait) in [
          ('America/New_York', DateTime.utc(2026, 11, 19, 3), 2 * 60),
          ('Asia/Kolkata', DateTime.utc(2026, 11, 18, 17), 90),
          ('UTC', DateTime.utc(2026, 11, 18, 22), 2 * 60),
        ]) {
          expect(
            untilNextDay(AppTimeZones.convert(at, zone)),
            Duration(minutes: wait, seconds: 1),
            reason: zone,
          );
        }
      });

      testWidgets('keeping on in the app across midnight moves the week to '
          'the new day and leaves the note being written where it is', (
        tester,
      ) async {
        await pumpOnEighteenth(tester);
        clock = DateTime(2026, 11, 19, 0, 5);
        notes.create(body: 'Written on the 19th');
        await tester.pump(const Duration(hours: 3));
        await tester.pumpAndSettle();

        expect(
          tester.widget<DayNavigator>(find.byType(DayNavigator)).today,
          DateTime(2026, 11, 19),
        );
        expect(tabTitles(tester), ['Written on the 18th']);
        expect(openNoteBody(tester), 'Written on the 18th');
      });

      testWidgets('keeping on in the app, the week moves at midnight where '
          'notes keep their time, not where the device is', (tester) async {
        const zone = 'Pacific/Kiritimati';
        store.data['timeZone.v1'] = zone;
        clock = AppTimeZones.fromWallClock(
          year: 2026,
          month: 11,
          day: 18,
          hour: 22,
          locationId: zone,
        );
        notes = NotesStore(store, now: () => clock);
        notes.create(body: 'Written on the 18th');
        await pumpApp(tester, size: const Size(1400, 800));
        expect(
          tester.widget<DayNavigator>(find.byType(DayNavigator)).today,
          DateTime(2026, 11, 18),
        );

        clock = clock.add(const Duration(hours: 2, minutes: 5));
        await tester.pump(const Duration(hours: 3));
        await tester.pumpAndSettle();

        expect(
          tester.widget<DayNavigator>(find.byType(DayNavigator)).today,
          DateTime(2026, 11, 19),
        );
      });
    });

    /// Holds the tab titled [title] with a mouse and moves it a little, so
    /// the drag has begun.
    Future<TestGesture> holdTab(WidgetTester tester, String title) async {
      final gesture = await tester.startGesture(
        tester.getCenter(tab(title)),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(12, 0));
      await tester.pump();
      return gesture;
    }

    Future<void> letGo(WidgetTester tester, TestGesture gesture) async {
      await gesture.up();
      await tester.pumpAndSettle();
    }

    Offset onRow(WidgetTester tester, double dx) => Offset(
      tester.getTopLeft(tabRow()).dx + dx,
      tester.getCenter(tabRow()).dy,
    );

    Future<void> fourNotes(WidgetTester tester) async {
      await threeNotes(tester);
      notes.create(body: 'Fourth note');
      await tester.pumpAndSettle();
    }

    Offset spotIn(WidgetTester tester, int pane, PaneDropZone zone) {
      final rect = tester.getRect(find.byType(EditorPaneFrame).at(pane));
      return switch (zone) {
        PaneDropZone.left => rect.centerLeft + const Offset(24, 0),
        PaneDropZone.center => rect.center,
        PaneDropZone.right => rect.centerRight - const Offset(24, 0),
      };
    }

    List<String> panesOf(WidgetTester tester) => [
      for (var i = 0; i < find.byType(EditorPaneFrame).evaluate().length; i++)
        bodyInPane(tester, i),
    ];

    testWidgets('a tab dragged along the row takes the place it is let go '
        'in, with the tab in front staying in front (KAP-349)', (tester) async {
      await threeNotes(tester);
      await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
      await openBehind(tester, find.widgetWithText(NoteRow, 'Third note'));
      final row = tabTitles(tester);
      expect(row, hasLength(3));
      expect(row.first, 'First note');

      final gesture = await holdTab(tester, row.last);
      await gesture.moveTo(onRow(tester, 14));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('tab-drop-mark')),
        findsOneWidget,
        reason: 'a mark says where it lands',
      );
      expect(
        find.byType(NoteDragFeedback),
        findsNothing,
        reason: 'over the row it is a copy of the tab',
      );
      await letGo(tester, gesture);
      expect(tabTitles(tester), [row.last, row.first, row[1]]);
      expect(openNoteBody(tester), 'First note');
      expect(find.byKey(const ValueKey('tab-drop-mark')), findsNothing);
    });

    testWidgets('a tab moves a place with Shift and ⌘ and an arrow while it '
        'has the keyboard, no further than the pinned line (KAP-349)', (
      tester,
    ) async {
      await threeNotes(tester);
      await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
      await openBehind(tester, find.widgetWithText(NoteRow, 'Third note'));
      final row = tabTitles(tester);

      Future<void> move(String title, LogicalKeyboardKey arrow) async {
        Focus.of(tester.element(tab(title))).requestFocus();
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(arrow);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pumpAndSettle();
      }

      tester.takeAnnouncements();
      await move(row.last, LogicalKeyboardKey.arrowLeft);
      expect(tabTitles(tester), [row.first, row.last, row[1]]);
      expect(
        tester.takeAnnouncements(),
        contains(isAccessibilityAnnouncement('Moved to 2 of 3')),
      );
      expect(openNoteBody(tester), 'First note');

      // The front tab, pinned, stays first: nothing passes it.
      await tester.tap(tab(row.first), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep tab on every day'));
      await tester.pumpAndSettle();
      await move(row.last, LogicalKeyboardKey.arrowLeft);
      expect(tabTitles(tester), [row.first, row.last, row[1]]);
      expect(tester.takeAnnouncements(), isEmpty);
      await move(row.last, LogicalKeyboardKey.arrowRight);
      expect(tabTitles(tester), [row.first, row[1], row.last]);
    });

    testWidgets('a tab dragged to the edge of the editor opens its note in a '
        'new pane on that side, and with three open, nowhere (KAP-349)', (
      tester,
    ) async {
      await fourNotes(tester);
      Future<void> dragInto(
        String title,
        PaneDropZone zone,
        String promise, {
        int pane = 0,
      }) async {
        final gesture = await holdTab(tester, title);
        await gesture.moveTo(spotIn(tester, pane, zone));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text(promise), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(NoteDragFeedback),
            matching: find.text(title),
          ),
          findsOneWidget,
          reason: 'a card with its title follows the pointer over the editor',
        );
        await letGo(tester, gesture);
        expect(find.text(promise), findsNothing);
      }

      await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
      await openBehind(tester, find.widgetWithText(NoteRow, 'Third note'));
      await openBehind(tester, find.widgetWithText(NoteRow, 'Fourth note'));
      expect(tabTitles(tester), hasLength(4));

      await dragInto('Second note', PaneDropZone.right, 'Open on the right');
      expect(panesOf(tester), ['First note', 'Second note']);
      expect(tabTitles(tester), hasLength(3), reason: 'its own tab went');

      await dragInto('Third note', PaneDropZone.left, 'Open on the left');
      expect(panesOf(tester), ['Third note', 'First note', 'Second note']);
      expect(tabTitles(tester), hasLength(2));

      // Three open leave no room beside a pane, and a tab never takes a
      // pane's place: its own tab and the one in front both stay.
      final before = tabTitles(tester);
      expect(before, hasLength(2));
      final gesture = await holdTab(tester, 'Fourth note');
      for (final zone in PaneDropZone.values) {
        await gesture.moveTo(spotIn(tester, 1, zone));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        for (final promise in [
          'Open here',
          'Open on the left',
          'Open on the right',
        ]) {
          expect(find.text(promise), findsNothing, reason: '$promise $zone');
        }
      }
      await letGo(tester, gesture);
      expect(panesOf(tester), ['Third note', 'First note', 'Second note']);
      expect(tabTitles(tester), before);
    });

    testWidgets('a tab dragged into the middle of the editor the way a '
        'person drags opens beside the note in front, on the side of the half '
        'it is let go in, and the tab in front stays (KAP-643)', (
      tester,
    ) async {
      // Sanjay's drag on 1.35.18, as xdotool replayed it under X11: a press
      // on the tab, 60 small moves over a second to just right of the
      // editor's middle, a pause there, and the release.
      Future<void> humanDrag(String title, Offset to, String promise) async {
        final from = tester.getCenter(tab(title));
        final gesture = await tester.startGesture(
          from,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 120));
        for (var i = 1; i <= 60; i++) {
          await gesture.moveTo(Offset.lerp(from, to, i / 60)!);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pump(const Duration(milliseconds: 900));
        expect(find.text(promise), findsOneWidget);
        expect(find.text('Open here'), findsNothing);
        await letGo(tester, gesture);
      }

      await threeNotes(tester);
      await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
      await openBehind(tester, find.widgetWithText(NoteRow, 'Third note'));
      expect(tabTitles(tester), hasLength(3));
      expect(panesOf(tester), ['First note']);

      final middle = tester.getCenter(find.byType(EditorPaneFrame));
      await humanDrag(
        'Second note',
        middle + const Offset(7, 0),
        'Open on the right',
      );
      expect(panesOf(tester), ['First note', 'Second note']);
      expect(tabTitles(tester), hasLength(2), reason: 'only its own tab went');

      await humanDrag(
        'Third note',
        tester.getCenter(find.byType(EditorPaneFrame).first) -
            const Offset(7, 0),
        'Open on the left',
      );
      expect(panesOf(tester), ['Third note', 'First note', 'Second note']);
      expect(tabTitles(tester), hasLength(1));
    });

    testWidgets('Escape during a tab drag over the editor puts the tab back '
        '(KAP-349)', (tester) async {
      await threeNotes(tester);
      await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
      final before = tabTitles(tester);
      final gesture = await holdTab(tester, 'Second note');
      await gesture.moveTo(spotIn(tester, 0, PaneDropZone.right));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Open on the right'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Open on the right'), findsNothing);
      await letGo(tester, gesture);
      expect(panesOf(tester), ['First note']);
      expect(tabTitles(tester), before);
      expect(find.byType(NoteDragFeedback), findsNothing);
    });

    testWidgets('a tab let go over its own note, or holding no note of its '
        'own, promises nothing and changes nothing (KAP-349)', (tester) async {
      await threeNotes(tester);
      await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
      await tester.tap(tab('Second note'));
      await tester.pumpAndSettle();
      await press(tester, ShortcutAction.splitEditor);
      await tester.tap(find.widgetWithText(NoteRow, 'Third note'));
      await tester.pumpAndSettle();
      await tester.tap(tab('First note'));
      await tester.pumpAndSettle();
      expect(panesOf(tester), ['First note']);
      final before = tabTitles(tester);
      expect(before, hasLength(2));

      // A tab of notes side by side has no one note to give.
      var gesture = await holdTab(tester, before.last);
      for (final zone in PaneDropZone.values) {
        await gesture.moveTo(spotIn(tester, 0, zone));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        for (final promise in [
          'Open here',
          'Open on the left',
          'Open on the right',
        ]) {
          expect(find.text(promise), findsNothing, reason: '$promise $zone');
        }
      }
      await letGo(tester, gesture);
      expect(tabTitles(tester), before);
      expect(panesOf(tester), ['First note']);

      // And the tab in front, over its own pane.
      gesture = await holdTab(tester, 'First note');
      await gesture.moveTo(spotIn(tester, 0, PaneDropZone.right));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Open on the right'), findsNothing);
      await letGo(tester, gesture);
      expect(tabTitles(tester), before);
      expect(panesOf(tester), ['First note']);
    });

    testWidgets('Alt with a click or Enter on a tab, or the tab\'s own action '
        'for a screen reader, sends its note to a pane beside the one in '
        'front, the way a drag does (KAP-349)', (tester) async {
      final handle = tester.ensureSemantics();
      await fourNotes(tester);
      await openBehind(tester, find.widgetWithText(NoteRow, 'Second note'));
      await openBehind(tester, find.widgetWithText(NoteRow, 'Third note'));
      await openBehind(tester, find.widgetWithText(NoteRow, 'Fourth note'));
      final row = tabTitles(tester);
      expect(row, hasLength(4));

      // The tab in front has nothing to send beside itself.
      final front = tester.semantics.find(
        find.descendant(of: tabRow(), matching: find.text(row.first)).first,
      );
      expect([
        for (final id
            in front.getSemanticsData().customSemanticsActionIds ??
                const <int>[])
          CustomSemanticsAction.getAction(id)!.label,
      ], isNot(contains('Open to the side')));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.tap(tab(row[1]));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(panesOf(tester), [row.first, row[1]]);
      expect(tabTitles(tester), hasLength(3), reason: 'its own tab went');

      final next = tabTitles(tester)[1];
      Focus.of(tester.element(tab(next))).requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(panesOf(tester), hasLength(3));
      expect(tabTitles(tester), hasLength(2));

      // With three panes there is no room beside one: the note takes the
      // place of the pane beside the focused one, and none is lost.
      final last = tabTitles(tester)[1];
      final tabNode = tester.semantics.find(
        find.descendant(of: tabRow(), matching: find.text(last)).first,
      );
      final action = [
        for (final id
            in tabNode.getSemanticsData().customSemanticsActionIds ??
                const <int>[])
          if (CustomSemanticsAction.getAction(id)!.label == 'Open to the side')
            id,
      ];
      expect(action, hasLength(1));
      tabNode.owner!.performAction(
        tabNode.id,
        SemanticsAction.customAction,
        action.single,
      );
      await tester.pumpAndSettle();
      expect(panesOf(tester), hasLength(3));
      expect(panesOf(tester), contains(last));
      expect(tabTitles(tester), hasLength(1));
      expect(
        notes.notes.where((note) => note.isArchived || note.isTrashed),
        isEmpty,
      );
      handle.dispose();
    });
  });

  group('with no microphone (KAP-372)', () {
    late FakeVoiceRecorder recorder;
    late VoiceRecordingController recording;

    for (final platform in [
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    ]) {
      testWidgets('the shortcut on ${platform.name} says "No microphone '
          'found" and records nothing', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final temp = Directory.systemTemp.createTempSync('kapy-no-mic');
        addTearDown(() => temp.deleteSync(recursive: true));
        recorder = FakeVoiceRecorder(writesFile: false, microphone: false);
        recording = VoiceRecordingController(
          recorder: recorder,
          tempDirectory: temp,
        );
        addTearDown(recording.dispose);
        final note = notes.create(body: 'Standup');
        await pumpApp(
          tester,
          size: const Size(1400, 800),
          recording: recording,
        );

        await sendShortcut(
          tester,
          shortcuts.bindingFor(ShortcutAction.recordVoiceNote)!,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('No microphone found'), findsOneWidget);
        expect(find.text('Recording started'), findsNothing);
        expect(find.byKey(const ValueKey('recording-status')), findsNothing);
        expect(recorder.startedAt, isNull, reason: 'nothing may record');
        expect(recording.isRecording, isFalse);
        expect(notes.byId(note.id)!.attachments, isEmpty);
        await tester.pump(const Duration(seconds: 5));
      });
    }
  });

  group('with a silent microphone (KAP-424)', () {
    for (final platform in [
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    ]) {
      testWidgets('on ${platform.name} the bar says so, and the shortcut that '
          'stops it saves nothing', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final temp = Directory.systemTemp.createTempSync('kapy-silent-mic');
        addTearDown(() => temp.deleteSync(recursive: true));
        final recorder = FakeVoiceRecorder(writesFile: false);
        final recording = VoiceRecordingController(
          recorder: recorder,
          tempDirectory: temp,
        );
        addTearDown(recording.dispose);
        final note = notes.create(body: 'Standup');
        await pumpApp(
          tester,
          size: const Size(1400, 800),
          recording: recording,
        );
        final shortcut = shortcuts.bindingFor(ShortcutAction.recordVoiceNote)!;

        await sendShortcut(tester, shortcut);
        await tester.pump();
        expect(recording.isRecording, isTrue);
        // A muted microphone: a level every tenth of a second, all silence.
        for (var tenth = 0; tenth < 55; tenth++) {
          recorder.amplitudes.add(-160);
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('recording-status')))
              .data,
          'No sound coming in',
        );
        // The timer's own text: a note's time in the list reads 0:05 too
        // when the suite gets here five minutes past midnight.
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('recording-elapsed')))
              .data,
          '0:05',
        );

        await sendShortcut(tester, shortcut);
        final told = find.text('Nothing saved: the microphone was silent');
        for (var wait = 0; wait < 100 && told.evaluate().isEmpty; wait++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }

        expect(recording.isRecording, isFalse);
        expect(told, findsOneWidget);
        expect(find.text('Recording stopped'), findsNothing);
        expect(notes.byId(note.id)!.attachments, isEmpty);
        expect(temp.listSync(), isEmpty, reason: 'no clip and no marker left');
        await tester.pump(const Duration(seconds: 5));
      });
    }
  });

  group('the shortcut with no note open (KAP-941)', () {
    late Directory temp;
    late FakeVoiceRecorder recorder;
    late VoiceRecordingController recording;
    late FolderStore folders;
    late Folder work;
    late Note standup;
    final onLinux = TargetPlatformVariant.only(TargetPlatform.linux);
    final shortcut = ShortcutPrefs.defaultFor(ShortcutAction.recordVoiceNote)!;

    List<String> tabTitles(WidgetTester tester) => [
      for (final tab in tester.widget<NoteTabRow>(find.byType(NoteTabRow)).tabs)
        tab.title,
    ];

    /// A Linux window with Standup open, filed in Work, and then Work's
    /// tab opened beside it and in front, so no note is.
    Future<void> pumpOnFolderTab(
      WidgetTester tester, {
      bool microphone = true,
      bool permitted = true,
      bool openFolder = true,
    }) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      temp = Directory.systemTemp.createTempSync('kapy-folder-voice');
      addTearDown(() => temp.deleteSync(recursive: true));
      notes = NotesStore(store, blobs: BlobStore(directory: temp));
      recorder = FakeVoiceRecorder(
        writesFile: false,
        microphone: microphone,
        permitted: permitted,
      );
      recording = VoiceRecordingController(
        recorder: recorder,
        tempDirectory: temp,
      );
      addTearDown(recording.dispose);
      folders = FolderStore(store);
      standup = notes.create(body: 'Standup');
      work = folders.create('Work')!;
      folders.file([standup.id], work.id);
      await pumpApp(
        tester,
        size: const Size(1400, 800),
        folders: folders,
        recording: recording,
      );
      if (!openFolder) return;
      await tester.tap(find.byKey(const ValueKey('rail-notebooks')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('notebook-row-${work.id}')));
      await tester.pumpAndSettle();
      expect(find.byType(NotebookPage), findsOneWidget);
      expect(tabTitles(tester), ['Standup', 'Work']);
    }

    /// Lets the real clock run for the file work starting and stopping do,
    /// and the test's clock for what comes back, until [done].
    Future<void> until(WidgetTester tester, bool Function() done) async {
      for (var wait = 0; wait < 100 && !done(); wait++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> press(WidgetTester tester) async {
      await pressShortcut(tester, shortcut, settle: false);
      await tester.pump();
    }

    Iterable<NoteVoiceRef> voiceIn(String noteId) =>
        notes.byId(noteId)!.attachments.whereType<NoteVoiceRef>();

    testWidgets("on a folder's tab it makes a note in the folder, opens it "
        'and records into it', (tester) async {
      await pumpOnFolderTab(tester);
      final before = {for (final note in notes.allNotes) note.id};

      await press(tester);
      await until(tester, () => recording.isRecording);
      await tester.pump(const Duration(milliseconds: 300));

      final made = notes.allNotes.singleWhere(
        (note) => !before.contains(note.id),
      );
      expect(
        find.text('Recording started'),
        findsNothing,
        reason: 'the bar says Recording, and a notice would cover it',
      );
      expect(find.text('Starting recording…'), findsNothing);
      expect(find.byKey(const ValueKey('recording-status')), findsOneWidget);
      expect(recording.session?.noteId, made.id);
      expect(folders.tree.folderOf(made.id), work.id);
      expect(find.byType(NotebookPage), findsNothing);
      expect(tabTitles(tester), ['Standup', 'Work', made.title]);
      expect(find.byType(NoteEditor), findsOneWidget);

      File(
        recorder.startedAt!,
      ).writeAsBytesSync(File('test/fixtures/tone_5s.m4a').readAsBytesSync());
      recorder.amplitudes.add(-30);
      await press(tester);
      await until(tester, () => voiceIn(made.id).isNotEmpty);

      expect(recording.isRecording, isFalse);
      expect(voiceIn(made.id), hasLength(1));
      expect(find.text('Recording stopped'), findsOneWidget);
      expect(tabTitles(tester), ['Standup', 'Work', made.title]);
      expect(voiceIn(standup.id), isEmpty);
      await tester.pump(const Duration(seconds: 5));
    }, variant: onLinux);

    testWidgets('with no microphone it says so and makes no note', (
      tester,
    ) async {
      await pumpOnFolderTab(tester, microphone: false);
      final before = notes.allNotes.length;

      await press(tester);
      await until(
        tester,
        () => find.text('No microphone found').evaluate().isNotEmpty,
      );

      expect(find.text('No microphone found'), findsOneWidget);
      expect(recorder.startedAt, isNull, reason: 'nothing may record');
      expect(recording.isRecording, isFalse);
      expect(notes.allNotes, hasLength(before));
      expect(tabTitles(tester), ['Standup', 'Work']);
      expect(find.byType(NotebookPage), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    }, variant: onLinux);

    testWidgets('a microphone that will not open leaves no note behind', (
      tester,
    ) async {
      await pumpOnFolderTab(tester, permitted: false);
      final before = notes.allNotes.length;

      await press(tester);
      await until(
        tester,
        () => find.text('Could not open a microphone').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(find.text('Could not open a microphone'), findsOneWidget);
      expect(recording.isRecording, isFalse);
      expect(notes.allNotes, hasLength(before));
      expect(tabTitles(tester), ['Standup', 'Work']);
      expect(find.byType(NotebookPage), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    }, variant: onLinux);

    testWidgets('a silent microphone, stopped by the shortcut, leaves no note '
        'behind', (tester) async {
      await pumpOnFolderTab(tester);
      // A tab to the right of Work's, which the page would fall to.
      await pressShortcut(
        tester,
        ShortcutPrefs.defaultFor(ShortcutAction.newNoteInNewTab)!,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(NoteTabRow),
          matching: find.text('Work'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NotebookPage), findsOneWidget);
      final tabs = tabTitles(tester);
      expect(tabs, hasLength(3));
      final before = notes.allNotes.length;

      await press(tester);
      await until(tester, () => recording.isRecording);
      expect(notes.allNotes, hasLength(before + 1));
      for (var tenth = 0; tenth < 55; tenth++) {
        recorder.amplitudes.add(-160);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await press(tester);
      final told = find.text('Nothing saved: the microphone was silent');
      await until(tester, () => told.evaluate().isNotEmpty);
      await tester.pumpAndSettle();

      expect(told, findsOneWidget);
      expect(recording.isRecording, isFalse);
      expect(notes.allNotes, hasLength(before));
      expect(tabTitles(tester), tabs);
      expect(find.byType(NotebookPage), findsOneWidget, reason: 'back on Work');
      expect(temp.listSync().whereType<File>(), isEmpty);
      await tester.pump(const Duration(seconds: 5));
    }, variant: onLinux);

    testWidgets('with a note open it records into that note, makes none, and '
        'stops on the shortcut again', (tester) async {
      await pumpOnFolderTab(tester, openFolder: false);
      expect(openNoteBody(tester), 'Standup');
      final before = notes.allNotes.length;

      await press(tester);
      await until(tester, () => recording.isRecording);
      expect(recording.session?.noteId, standup.id);
      expect(notes.allNotes, hasLength(before));

      File(
        recorder.startedAt!,
      ).writeAsBytesSync(File('test/fixtures/tone_5s.m4a').readAsBytesSync());
      recorder.amplitudes.add(-30);
      await press(tester);
      await until(tester, () => voiceIn(standup.id).isNotEmpty);

      expect(recording.isRecording, isFalse);
      expect(voiceIn(standup.id), hasLength(1));
      expect(notes.allNotes, hasLength(before));
      await tester.pump(const Duration(seconds: 5));
    }, variant: onLinux);

    /// Starts recording with the shortcut and waits until it runs, and
    /// returns the note it records into.
    Future<String> startRecording(WidgetTester tester) async {
      await press(tester);
      await until(tester, () => recording.isRecording);
      expect(recording.isRecording, isTrue);
      return recording.session!.noteId;
    }

    /// Lets a muted microphone run until the bar asks about it.
    Future<void> goSilent(WidgetTester tester) async {
      for (var tenth = 0; tenth < 55; tenth++) {
        recorder.amplitudes.add(-160);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const ValueKey('recording-discard-silent')), findsOne);
    }

    /// Taps [button] and waits for the recording to be thrown away, which
    /// ends once its clip and marker are off the disk.
    Future<void> discard(WidgetTester tester, Finder button) async {
      await tester.tap(button);
      await until(
        tester,
        () =>
            !recording.isRecording && temp.listSync().whereType<File>().isEmpty,
      );
      for (var settle = 0; settle < 3; settle++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(recording.isRecording, isFalse);
      expect(temp.listSync().whereType<File>(), isEmpty);
    }

    final discardButton = find.byTooltip('Discard recording');
    final discardSilent = find.byKey(
      const ValueKey('recording-discard-silent'),
    );

    group('Discard (KAP-978)', () {
      for (final silent in [false, true]) {
        final from = silent ? '"No sound coming in"' : 'the bar';
        testWidgets("on a folder's tab, Discard from $from takes the note it "
            "made away again and puts the folder's tab back in front", (
          tester,
        ) async {
          await pumpOnFolderTab(tester);
          final tabs = tabTitles(tester);
          final before = notes.allNotes.length;

          final made = await startRecording(tester);
          expect(notes.allNotes, hasLength(before + 1));
          expect(folders.tree.folderOf(made), work.id);
          expect(tabTitles(tester), [...tabs, notes.byId(made)!.title]);
          if (silent) await goSilent(tester);
          await discard(tester, silent ? discardSilent : discardButton);

          expect(notes.byId(made), isNull);
          expect(notes.allNotes, hasLength(before));
          expect(tabTitles(tester), tabs);
          expect(find.byType(NotebookPage), findsOneWidget, reason: 'on Work');
          expect(notes.byId(standup.id)!.body, 'Standup');
          expect(temp.listSync().whereType<File>(), isEmpty);
          await tester.pump(const Duration(seconds: 5));
        }, variant: onLinux);
      }

      testWidgets('on a day with no note open, Discard takes the note it made '
          "away again and leaves the day's own page", (tester) async {
        await pumpOnFolderTab(tester, openFolder: false);
        final today = DateTime.now();
        final empty = DateTime(today.year, today.month, today.day - 3);
        await pickDay(tester, empty);
        expect(find.byType(NoteEditor), findsNothing, reason: 'no note open');
        final row = find.byType(NoteTabRow);
        bool noTabs() =>
            row.evaluate().isEmpty ||
            tester.widget<NoteTabRow>(row).tabs.isEmpty;
        expect(noTabs(), isTrue);
        final before = notes.allNotes.length;

        final made = await startRecording(tester);
        expect(notes.allNotes, hasLength(before + 1));
        expect(find.byType(NoteEditor), findsOneWidget);
        await discard(tester, discardButton);

        expect(notes.byId(made), isNull);
        expect(notes.allNotes, hasLength(before));
        expect(noTabs(), isTrue);
        expect(find.byType(NoteEditor), findsNothing, reason: "the day's page");
        await tester.pump(const Duration(seconds: 5));
      }, variant: onLinux);

      testWidgets('a note recording made keeps what was typed into it, and '
          'its tab', (tester) async {
        await pumpOnFolderTab(tester);
        final made = await startRecording(tester);
        final tabs = tabTitles(tester);
        notes.updateBody(made, 'Typed while it recorded');
        await tester.pump();
        await discard(tester, discardButton);

        expect(notes.byId(made)!.body, 'Typed while it recorded');
        expect(tabTitles(tester), hasLength(tabs.length));
        expect(find.byType(NotebookPage), findsNothing);
        expect(openNoteBody(tester), 'Typed while it recorded');
        await tester.pump(const Duration(seconds: 5));
      }, variant: onLinux);

      testWidgets('a note an earlier recording made stays when it is open as '
          'the next one starts', (tester) async {
        await pumpOnFolderTab(tester);
        final made = await startRecording(tester);
        // Ended as switching notes or closing the window ends it, too short
        // to keep, so the note it made is still empty.
        await tester.runAsync(recording.finishRecordingAndFlush);
        await tester.pumpAndSettle();
        expect(recording.isRecording, isFalse);
        expect(notes.byId(made)!.isEmpty, isTrue);
        final tabs = tabTitles(tester);

        expect(await startRecording(tester), made);
        await discard(tester, discardButton);

        expect(notes.byId(made), isNotNull);
        expect(tabTitles(tester), tabs);
        await tester.pump(const Duration(seconds: 5));
      }, variant: onLinux);

      testWidgets('a note open before recording stays, empty as it is', (
        tester,
      ) async {
        await pumpOnFolderTab(tester);
        await pressShortcut(
          tester,
          ShortcutPrefs.defaultFor(ShortcutAction.newNoteInNewTab)!,
        );
        final row = tester.widget<NoteTabRow>(find.byType(NoteTabRow));
        final blank = row.tabs.last.noteId!;
        expect(notes.byId(blank)!.isEmpty, isTrue);
        final tabs = tabTitles(tester);
        final before = notes.allNotes.length;

        expect(await startRecording(tester), blank);
        expect(notes.allNotes, hasLength(before));
        expect(
          tester.getRect(discardButton).bottom,
          lessThan(
            tester.getRect(find.byKey(const ValueKey('kapy-page-bar'))).top,
          ),
          reason:
              "the recording's bar stands above the bar at the page's "
              'foot, never under it',
        );
        await goSilent(tester);
        await discard(tester, discardSilent);

        expect(notes.byId(blank), isNotNull);
        expect(notes.allNotes, hasLength(before));
        expect(tabTitles(tester), tabs);
        expect(find.byType(NotebookPage), findsNothing);
        await tester.pump(const Duration(seconds: 5));
      }, variant: onLinux);
    });
  });

  group('notes list', () {
    late DesktopIntegration integration;
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    // Thursday 19 November, at noon. Call with Arjun was started on the 2nd
    // and last edited today.
    /// The four notes, today Thu 19 November 2026, with [tabs] left open on
    /// today, the first in front, where there are some.
    Future<void> library(
      WidgetTester tester, {
      FolderStore? folders,
      NoteDayStore? days,
      List<String>? tabs,
      DesktopIntegration? integration,
    }) async {
      if (tabs != null) {
        store.data[EditorWorkspace.storeKey] = {
          'shown': WritingStreak.dayOf(DateTime(2026, 11, 19)),
          'tabs': [
            for (final id in tabs)
              {
                'panes': [id],
              },
          ],
          'tab': 0,
        };
      }
      int at(int month, int day, int hour) =>
          DateTime(2026, month, day, hour).millisecondsSinceEpoch;
      Map<String, Object?> note(String body, int created, int updated) => {
        'id': body,
        'body': body,
        'createdAt': created,
        'updatedAt': updated,
      };
      store.data['notes.v1'] = [
        note('Call with Arjun', at(11, 2, 9), at(11, 19, 11)),
        note('Standup notes', at(11, 18, 9), at(11, 18, 17)),
        note('Pricing ideas', at(11, 17, 8), at(11, 17, 8)),
        note('October plan', at(10, 20, 8), at(10, 20, 8)),
      ];
      notes = NotesStore(store, now: () => DateTime(2026, 11, 19, 12));
      await pumpApp(
        tester,
        size: const Size(1400, 800),
        folders: folders,
        days: days,
        desktopIntegration: integration,
      );
    }

    testWidgets('a row works its money sum out again when the rates land '
        '(KAP-548)', (tester) async {
      // The row's first words, with Show previews on.
      store.data['notesPreviews.v1'] = true;
      // Rates with no euro among them, until the refresh below lands.
      store.data[RatesRepository.storeKey] = RateSnapshot(
        base: 'USD',
        date: '19 Nov 2026',
        fetchedAt: DateTime(2026, 11, 19),
        rates: const {'USD': 1},
      ).toJson();
      rates = RatesRepository(
        store,
        client: MockClient(
          (_) async => http.Response(
            jsonEncode([
              for (final (quote, rate) in const [
                ('EUR', 0.86),
                ('GBP', 0.76),
                ('JPY', 156.4),
                ('INR', 88.7),
                ('AUD', 1.53),
                ('BRL', 5.33),
                ('CAD', 1.4),
                ('CHF', 0.8),
                ('CNY', 7.11),
                ('CZK', 20.9),
                ('DKK', 6.43),
                ('HKD', 7.78),
                ('HUF', 332.0),
                ('KRW', 1465.0),
                ('MXN', 18.4),
                ('NOK', 10.1),
                ('NZD', 1.77),
                ('PLN', 3.65),
                ('SEK', 9.5),
                ('SGD', 1.3),
              ])
                {
                  'date': '2026-11-20',
                  'base': 'USD',
                  'quote': quote,
                  'rate': rate,
                },
            ]),
            200,
          ),
        ),
      );
      notes.create(body: 'Trip budget\n180 EUR + 232 EUR');
      await pumpApp(tester);
      Finder reads(Type face, String text) =>
          find.descendant(of: find.byType(face), matching: find.text(text));
      expect(reads(NoteListRowFace, '180 EUR + 232 EUR = 412'), findsOneWidget);

      await tester.runAsync(rates.refresh);
      await tester.pump();
      expect(
        reads(NoteListRowFace, '180 EUR + 232 EUR = 412.00 EUR'),
        findsOneWidget,
        reason: 'a row keeps the line and its answer',
      );
    });

    // What heads the list, top to bottom: a letter's heading, and on Home's
    // timeline each day's date beside its card, a section's heading and each
    // folded card. The whole library on the list: Today, the section over
    // this month's earlier days and the two days, and October under its name
    // with its day, since four days of notes are too few to fold any away
    // (KAP-960).
    const wholeList = 6;

    List<String> headings(WidgetTester tester) => [
      for (final heading in tester.widgetList(
        find.byWidgetPredicate(
          (widget) => widget is NotesGroupHeading || widget is PeriodFoldRow,
        ),
      ))
        switch (heading) {
          NotesGroupHeading() => [heading.label, ?heading.detail].join(' '),
          RecapDayTitle() => [heading.label, ?heading.date].join(' '),
          RecapSectionTitle() => heading.label,
          RecapPeriodCard() => heading.period.label,
          PeriodFoldRow() => heading.period.label,
          _ => throw StateError('not a heading'),
        },
    ];

    testWidgets('notes sit under the day they were last edited, or by letter', (
      tester,
    ) async {
      await library(tester);
      // Today stands alone, the month's earlier days sit under its section,
      // and October shows its day under its name, with too few days of notes
      // in view to fold it (KAP-960).
      expect(headings(tester), [
        'Today',
        'Earlier in November',
        'Yesterday',
        'Tue 17',
        'October 2026',
        'Tue 20',
      ]);
      expect(find.text('October plan'), findsOneWidget);
      expect(find.text('By date'), findsNothing, reason: 'in the View menu');

      await tester.tap(find.byKey(const ValueKey('notes-view')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notes-grouping-aToZ')));
      await tester.pumpAndSettle();
      expect(headings(tester), ['C', 'O', 'P', 'S']);
      expect(find.byKey(const ValueKey('notes-filter-menu')), findsNothing);
      // Kept for the next launch.
      expect(store.data['notesGrouping.v1'], 'aToZ');
    });

    testWidgets('When narrows the list, and its chip goes back to any time', (
      tester,
    ) async {
      await library(tester);
      Future<void> tap(Key key) async {
        await tester.tap(find.byKey(key));
        await tester.pumpAndSettle();
      }

      // The menu's When row says how far back the list reaches, and its
      // submenu the days each span covers.
      await tap(const ValueKey('notes-view'));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('notes-filter-when')),
          matching: find.text('Any time'),
        ),
        findsOneWidget,
      );
      await tap(const ValueKey('notes-filter-when'));
      final menu = find.byKey(const ValueKey('notes-when-menu'));
      for (final detail in ['Thu 19', 'November']) {
        expect(
          find.descendant(of: menu, matching: find.text(detail)),
          findsOneWidget,
        );
      }

      await tap(const ValueKey('notes-filter-when-thisWeek'));
      expect(headings(tester), ['Today', 'Yesterday', 'Tue 17']);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('notes-filter-chip')),
          matching: find.text('This week'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('notes-filter-chip')));
      await tester.pumpAndSettle();
      expect(headings(tester), hasLength(wholeList));
      expect(find.byKey(const ValueKey('notes-filter-chip')), findsNothing);

      // Nothing was written last week: the list says so, and offers the way
      // back.
      await tap(const ValueKey('notes-view'));
      await tap(const ValueKey('notes-filter-when'));
      await tap(const ValueKey('notes-filter-when-lastWeek'));
      expect(find.text('No notes last week'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sidebar-empty-action')));
      await tester.pumpAndSettle();
      expect(headings(tester), hasLength(wholeList));
    });

    Finder day(int date) => find.byKey(ValueKey('day-strip-2026-11-$date'));

    /// The day the navigator shows.
    int picked(WidgetTester tester) {
      final navigator = tester.widget<DayNavigator>(find.byType(DayNavigator));
      return (navigator.picked ?? navigator.today).day;
    }

    Future<void> pick(WidgetTester tester, int date) =>
        pickDay(tester, DateTime(2026, 11, date));
    Finder dayDate(int date) =>
        find.byKey(ValueKey('day-heading-2026-11-$date'));

    /// The day whose heading the list marks as the one the page shows: in
    /// the secondary grey, as today's always is.
    List<int> outlined(WidgetTester tester) {
      final strong = [
        for (final heading in tester.widgetList<NotesGroupHeading>(
          find.byWidgetPredicate(
            (widget) =>
                widget is NotesGroupHeading &&
                '${widget.key}'.contains('day-heading-2026-11-'),
          ),
        ))
          if (heading.strong)
            int.parse(
              '${heading.key}'.split('-').last.replaceAll(RegExp(r'\D'), ''),
            ),
      ];
      return [
        for (final day in strong)
          if (day != 19 || strong.length == 1) day,
      ];
    }

    Future<int> marked(WidgetTester tester, int date) =>
        notesMarked(tester, DateTime(2026, 11, date));

    /// Shuts the navigator [marked] leaves open, so the tabs beside it are
    /// whole again rather than folded to the open one.
    Future<void> shutDay(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('day-navigator')), findsNothing);
    }

    final whenChip = find.byKey(const ValueKey('notes-filter-chip'));
    Future<void> tap(WidgetTester tester, Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    /// The list's row for [title], and whether it is open and lit for the day
    /// picked in the week.
    NoteRow rowOf(WidgetTester tester, String title) => tester.widget<NoteRow>(
      find
          .ancestor(
            of: find.descendant(
              of: find.byType(Sidebar),
              matching: find.text(title),
            ),
            matching: find.byType(NoteRow),
          )
          .first,
    );
    List<String> lit(WidgetTester tester) {
      final ofPickedDay = tester
          .widget<Sidebar>(find.byType(Sidebar))
          .ofPickedDay;
      return [
        for (final row in tester.widgetList<NoteRow>(find.byType(NoteRow)))
          if (ofPickedDay?.call(row.note) ?? false) row.note.title,
      ];
    }

    /// The titles of the tabs, in the row's order.
    List<String> tabTitles(WidgetTester tester) => [
      for (final tab in tester.widget<NoteTabRow>(find.byType(NoteTabRow)).tabs)
        tab.title,
    ];

    testWidgets("a day in the week shows that day's own tabs, its note in "
        'front, and marks its notes in the list and scrolls to them', (
      tester,
    ) async {
      await library(tester);
      expect(find.byType(DayNavigator), findsOneWidget);
      expect(openNoteBody(tester), 'Call with Arjun');
      expect(tabTitles(tester), ['Call with Arjun']);
      expect(picked(tester), 19);
      expect(outlined(tester), [19]);

      await pick(tester, 18);
      expect(openNoteBody(tester), 'Standup notes');
      expect(tabTitles(tester), ['Standup notes']);
      expect(rowOf(tester, 'Standup notes').selected, isTrue);
      expect(lit(tester), ['Standup notes']);
      expect(outlined(tester), [18], reason: "the day's date is outlined");
      expect(rowOf(tester, 'Standup notes').revealed, isFalse);
      expect(
        find.ancestor(of: dayDate(18), matching: find.byType(RevealAtTop)),
        findsOneWidget,
        reason: "the day's date comes to the top, not its first note",
      );
      expect(headings(tester), hasLength(wholeList));
      expect(whenChip, findsNothing);
      expect(picked(tester), 18);
      expect(find.textContaining('Opened'), findsNothing);
      expect(find.text('Undo'), findsNothing);

      await pick(tester, 19);
      expect(openNoteBody(tester), 'Call with Arjun');
      expect(tabTitles(tester), ['Call with Arjun']);
      expect(outlined(tester), [19]);
      await pick(tester, 19);
      expect(tabTitles(tester), ['Call with Arjun']);
    });

    testWidgets("a picked day's note, once typed in, keeps its place in the "
        'list, and the page its day and tabs, still typing; another note '
        'opened, it moves under Today (KAP-1049)', (tester) async {
      await library(tester);
      await pick(tester, 18);
      expect(tabTitles(tester), ['Standup notes']);

      await tap(tester, find.widgetWithText(NoteRow, 'Standup notes'));
      final listed = headings(tester);
      expect(listed, contains('Yesterday'));
      final row = tester.getRect(find.widgetWithText(NoteRow, 'Standup notes'));
      await tester.enterNote('Standup notes\nShip it');
      await tester.pumpAndSettle();

      expect(headings(tester), listed, reason: 'no row runs to Today');
      expect(
        tester.getRect(find.widgetWithText(NoteRow, 'Standup notes')),
        row,
      );
      expect(picked(tester), 18, reason: "the page keeps the 18th's date");
      expect(tabTitles(tester), ['Standup notes']);
      expect(openNoteBody(tester), 'Standup notes\nShip it');

      // The same editor, still focused, with the caret where the typing left
      // it: the next keys go on.
      final field = tester.state<NoteFieldState>(noteField);
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorStateOfType<NoteFieldState>(),
        same(field),
      );
      expect(
        tester.widget<NoteField>(noteField).controller.selection,
        const TextSelection.collapsed(offset: 'Standup notes\nShip it'.length),
      );
      tester.testTextInput.enterText('Standup notes\nShip it today');
      await tester.pumpAndSettle();
      expect(notes.byId('Standup notes')!.body, 'Standup notes\nShip it today');
      expect(tester.state<NoteFieldState>(noteField), same(field));
      expect(headings(tester), listed);

      // Another note opened, it takes its place under Today.
      await tap(tester, find.widgetWithText(NoteRow, 'Pricing ideas'));
      expect(headings(tester), isNot(contains('Yesterday')));
      expect(
        tester.getRect(find.widgetWithText(NoteRow, 'Standup notes')).top,
        lessThan(
          tester.getRect(find.widgetWithText(NoteRow, 'Pricing ideas')).top,
        ),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('the open note keeps its place while another device changes '
        'it, and takes its new one when another note opens (KAP-1049)', (
      tester,
    ) async {
      await library(tester);
      await tap(tester, find.widgetWithText(NoteRow, 'Pricing ideas'));
      final listed = headings(tester);
      final row = tester.getRect(find.widgetWithText(NoteRow, 'Pricing ideas'));

      final note = notes.byId('Pricing ideas')!;
      notes.updateDocument(
        note.id,
        'Pricing ideas\nFrom the phone',
        note.formats,
        note.attachments,
        null,
      );
      await tester.pumpAndSettle();
      expect(headings(tester), listed);
      expect(
        tester.getRect(find.widgetWithText(NoteRow, 'Pricing ideas')),
        row,
      );

      await tap(tester, find.widgetWithText(NoteRow, 'Standup notes'));
      expect(headings(tester), isNot(contains('Tue 17')));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a note given a day of its own, once typed in on that day's "
        'page, stays there (KAPY-220)', (tester) async {
      final days = NoteDayStore(store);
      await days.load();
      days.setDay('Standup notes', DateTime(2026, 11, 18));
      await library(tester, days: days);
      await pick(tester, 18);
      await tester.enterNote('Standup notes\nShip it');
      await tester.pumpAndSettle();
      expect(outlined(tester), [18]);
      expect(picked(tester), 18);
      expect(tabTitles(tester), ['Standup notes']);
      expect(await marked(tester, 18), 1);
    });

    Future<void> closeFrontTab(WidgetTester tester) async {
      final id = tester.widget<NoteTabRow>(find.byType(NoteTabRow)).activeId;
      await tap(tester, find.byKey(ValueKey('close-tab-$id')));
    }

    Finder dayPageNote(String id) => find.byKey(ValueKey('day-page-note-$id'));

    testWidgets("a day picked whose tabs were all closed brings its notes up "
        "again, from the week, the day shown and Return; the day's page "
        'lists them meanwhile (KAPY-153)', (tester) async {
      await library(tester);
      await pick(tester, 18);
      expect(tabTitles(tester), ['Standup notes']);

      await closeFrontTab(tester);
      expect(find.byType(NoteTabRow), findsNothing);
      expect(
        dayPageNote('Standup notes'),
        findsOneWidget,
        reason: 'a day with notes never looks empty',
      );
      expect(emptyStateNewNote(), findsOneWidget);
      expect(find.text('Wednesday, 18 November'), findsOneWidget);
      expect(
        find.text('Open one of this day’s notes, or start another.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('empty-show-list')), findsNothing);

      await pick(tester, 18);
      expect(tabTitles(tester), ['Standup notes']);
      expect(openNoteBody(tester), 'Standup notes');

      await closeFrontTab(tester);
      await pick(tester, 19);
      expect(tabTitles(tester), ['Call with Arjun']);
      await pick(tester, 18);
      expect(tabTitles(tester), ['Standup notes']);

      // From the keyboard: Return on the day navigator opens its month on
      // the day shown, and Return there picks it again.
      await closeFrontTab(tester);
      tester
          .widgetList<Focus>(
            find.descendant(
              of: find.byType(DayNavigator),
              matching: find.byType(Focus),
            ),
          )
          .firstWhere((focus) => focus.focusNode?.debugLabel == 'day-navigator')
          .focusNode!
          .requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(DayPicker), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tabTitles(tester), ['Standup notes']);
    });

    testWidgets("a day's own page offers Show notes while the list is "
        'hidden, and New note with its key (KAP-673)', (tester) async {
      await library(tester);
      await pick(tester, 18);
      await closeFrontTab(tester);
      prefs.toggleSidebar();
      await tester.pumpAndSettle();

      final newNote = emptyStateNewNote();
      expect(
        find.descendant(
          of: newNote,
          matching: find.text(
            shortcuts.hintFor(ShortcutAction.newNote)!.keycapLabel,
          ),
        ),
        findsOneWidget,
      );
      final show = find.byKey(const ValueKey('empty-show-list'));
      expect(find.text(showListWords), findsOneWidget);
      await tap(tester, show);
      expect(prefs.sidebarVisible, isTrue);
      expect(show, findsNothing);
      expect(dayPageNote('Standup notes'), findsOneWidget);
    });

    testWidgets("a day's date in the list is words: a click on it changes "
        'neither the list, the tabs nor the day picked (KAP-1048)', (
      tester,
    ) async {
      final days = NoteDayStore(store);
      await days.load();
      await library(tester, days: days);
      Finder heading(int date) => dayDate(date);
      DateTime? picked() =>
          tester.widget<DayNavigator>(find.byType(DayNavigator)).picked;
      ScrollPosition list() => tester
          .state<ScrollableState>(
            find
                .ancestor(of: heading(17), matching: find.byType(Scrollable))
                .first,
          )
          .position;
      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(heading(17)),
        isSemantics(
          isHeader: true,
          isButton: false,
          hasTapAction: false,
          label: 'Tuesday, 17 November, 1 note',
          hint: '',
        ),
      );
      semantics.dispose();

      Future<void> clickChangesNothing(Finder date) async {
        final day = picked();
        final tabs = tabTitles(tester);
        final body = openNoteBody(tester);
        final at = list().pixels;
        await tester.tap(
          find.descendant(of: date, matching: find.byType(Text)).first,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(picked(), day);
        expect(tabTitles(tester), tabs);
        expect(openNoteBody(tester), body);
        expect(list().pixels, at);
      }

      await clickChangesNothing(heading(17));
      expect(outlined(tester), [19]);
      await clickChangesNothing(heading(18));

      // A later day's heading over the list, there while it is picked, is
      // words too.
      days.setDay('October plan', DateTime(2026, 11, 21));
      await tester.pumpAndSettle();
      await pick(tester, 21);
      final later = find.byKey(const ValueKey('sidebar-group-picked-later'));
      expect(later, findsOneWidget);
      await clickChangesNothing(later);
      await clickChangesNothing(heading(17));
      expect(picked(), DateTime(2026, 11, 21));
    });

    testWidgets("a day picked brings its heading, whole, to the list's top, "
        'or as near as the list ends allow (KAPY-153)', (tester) async {
      store.data['notes.v1'] = [
        for (final date in [16, 17, 18, 19])
          for (var index = 0; index < 12; index++)
            {
              'id': 'd$date-$index',
              'body': 'Note $index of the $date',
              'createdAt': DateTime(
                2026,
                11,
                date,
                5 + index ~/ 2,
                index % 2 * 30,
              ).millisecondsSinceEpoch,
              'updatedAt': DateTime(
                2026,
                11,
                date,
                5 + index ~/ 2,
                index % 2 * 30,
              ).millisecondsSinceEpoch,
            },
      ];
      notes = NotesStore(store, now: () => DateTime(2026, 11, 19, 12));
      await pumpApp(tester, size: const Size(1400, 600));
      final heading = find.byType(RevealAtTop);
      Rect list() => tester.getRect(
        find.ancestor(of: heading, matching: find.byType(Scrollable)).first,
      );
      ScrollPosition position() => tester
          .state<ScrollableState>(
            find.ancestor(of: heading, matching: find.byType(Scrollable)).first,
          )
          .position;

      await pick(tester, 17);
      expect(heading, findsOneWidget);
      expect(
        find.descendant(of: heading, matching: dayDate(17)),
        findsOneWidget,
      );
      expect(tester.getRect(heading).top, moreOrLessEquals(list().top + 4));

      // At its top, the list rests where it starts.
      await pick(tester, 19);
      expect(position().pixels, 0);
      expect(tester.getRect(heading).top, moreOrLessEquals(list().top + 4));

      // At the list's foot, the heading stays whole as far up as it goes.
      await pick(tester, 16);
      expect(position().pixels, position().maxScrollExtent);
      expect(tester.getRect(heading).top, greaterThanOrEqualTo(list().top));
      expect(tester.getRect(heading).bottom, lessThanOrEqualTo(list().bottom));
    });

    group("a day picked in the toolbar moves the list only while its date "
        'and first note are not both in view (KAP-1048)', () {
      void seed({List<int> dates = const [16, 17, 18, 19], int month = 11}) {
        store.data['notes.v1'] = [
          for (final date in dates)
            for (var index = 0; index < 12; index++)
              {
                'id': 'd$month-$date-$index',
                'body': 'Note $index of the $date',
                'createdAt': DateTime(
                  2026,
                  month,
                  date,
                  5 + index ~/ 2,
                  index % 2 * 30,
                ).millisecondsSinceEpoch,
                'updatedAt': DateTime(
                  2026,
                  month,
                  date,
                  5 + index ~/ 2,
                  index % 2 * 30,
                ).millisecondsSinceEpoch,
              },
        ];
      }

      Finder list() => find
          .ancestor(
            of: find.byType(NoteRow).first,
            matching: find.byType(Scrollable),
          )
          .first;
      ScrollPosition position(WidgetTester tester) =>
          tester.state<ScrollableState>(list()).position;
      Rect shown(WidgetTester tester) => tester.getRect(list());
      Finder date(int date) => find.byKey(
        ValueKey('day-heading-2026-11-$date'),
        skipOffstage: false,
      );
      Rect rectOf(Element element) {
        final box = element.renderObject! as RenderBox;
        return box.localToGlobal(Offset.zero) & box.size;
      }

      /// The rect of [day]'s first note: the highest of its rows.
      Rect firstNote(WidgetTester tester, int day) {
        final rows = [
          for (final element
              in find.byType(NoteRow, skipOffstage: false).evaluate())
            if ((element.widget as NoteRow).note.id.startsWith('d11-$day-'))
              rectOf(element),
        ]..sort((a, b) => a.top.compareTo(b.top));
        return rows.first;
      }

      /// Scrolls the list so [day]'s heading tops at [top] under the list's
      /// own top.
      Future<void> headingAt(WidgetTester tester, int day, double top) async {
        final at = position(tester);
        for (
          var tries = 0;
          tries < 40 && date(day).evaluate().isEmpty;
          tries++
        ) {
          at.jumpTo((at.pixels + 300).clamp(0, at.maxScrollExtent));
          await tester.pump();
        }
        final heading = tester.getRect(date(day)).top - shown(tester).top;
        at.jumpTo(at.pixels + heading - top);
        await tester.pumpAndSettle();
      }

      bool whole(WidgetTester tester, Rect rect) =>
          rect.top >= shown(tester).top - 0.5 &&
          rect.bottom <= shown(tester).bottom + 0.5;

      Future<void> start(WidgetTester tester) async {
        seed();
        notes = NotesStore(store, now: () => DateTime(2026, 11, 19, 12));
        await pumpApp(tester, size: const Size(1400, 600));
      }

      testWidgets('in view, the list stays still and the day is marked', (
        tester,
      ) async {
        await start(tester);
        await headingAt(tester, 18, 150);
        expect(whole(tester, tester.getRect(date(18))), isTrue);
        expect(whole(tester, firstNote(tester, 18)), isTrue);
        final before = position(tester).pixels;

        await pick(tester, 18);
        expect(position(tester).pixels, before);
        expect(picked(tester), 18);
        expect(outlined(tester), [18]);
      });

      testWidgets('with its date in view but its first note cut at the foot, '
          "the date goes to the list's top", (tester) async {
        await start(tester);
        await headingAt(tester, 17, 200);
        final height = tester.getRect(date(17)).height;
        await headingAt(tester, 17, shown(tester).height - height - 2);
        expect(whole(tester, tester.getRect(date(17))), isTrue);
        expect(whole(tester, firstNote(tester, 17)), isFalse);

        await pick(tester, 17);
        expect(
          tester.getRect(date(17)).top,
          moreOrLessEquals(shown(tester).top + 4),
        );
        expect(outlined(tester), [17]);
      });

      testWidgets("with its date half off the top, the date goes to the "
          "list's top", (tester) async {
        await start(tester);
        final height = tester.getRect(date(18)).height;
        await headingAt(tester, 18, -height / 2);
        expect(whole(tester, firstNote(tester, 18)), isTrue);

        await pick(tester, 18);
        expect(
          tester.getRect(date(18)).top,
          moreOrLessEquals(shown(tester).top + 4),
        );
      });

      testWidgets("out of view, the date goes to the list's top", (
        tester,
      ) async {
        await start(tester);
        expect(position(tester).pixels, 0);
        expect(
          date(17).evaluate().isEmpty ||
              !whole(tester, tester.getRect(date(17))),
          isTrue,
        );

        await pick(tester, 17);
        expect(
          tester.getRect(date(17)).top,
          moreOrLessEquals(shown(tester).top + 4),
        );
      });

      testWidgets(
        "near the list's end, a day in view leaves the list where it is, "
        'and one out of view goes as far up as the list allows',
        (tester) async {
          await start(tester);
          await pick(tester, 16);
          final end = position(tester).maxScrollExtent;
          expect(position(tester).pixels, end);
          expect(whole(tester, tester.getRect(date(16))), isTrue);

          await pick(tester, 19);
          expect(position(tester).pixels, 0);

          position(tester).jumpTo(end - 100);
          await tester.pumpAndSettle();
          expect(whole(tester, tester.getRect(date(16))), isTrue);
          expect(whole(tester, firstNote(tester, 16)), isTrue);
          await pick(tester, 16);
          expect(position(tester).pixels, end - 100);
          expect(outlined(tester), [16]);
        },
      );

      testWidgets('in a folded month, the list stays still and the folded '
          "month marks the day", (tester) async {
        // October's twenty days of notes fill the days the list keeps in
        // view, so September folds.
        seed();
        final november = store.data['notes.v1']! as List;
        seed(dates: [for (var date = 1; date <= 20; date++) date], month: 10);
        final october = store.data['notes.v1']! as List;
        seed(dates: [14], month: 9);
        store.data['notes.v1'] = [
          ...november,
          ...october,
          ...store.data['notes.v1']! as List,
        ];
        notes = NotesStore(store, now: () => DateTime(2026, 11, 19, 12));
        await pumpApp(tester, size: const Size(1400, 600));
        final september = find.byWidgetPredicate(
          (widget) =>
              widget is PeriodFoldRow &&
              widget.period.first == DateTime(2026, 9),
          skipOffstage: false,
        );
        final at = position(tester);
        for (
          var tries = 0;
          tries < 40 && september.evaluate().isEmpty;
          tries++
        ) {
          at.jumpTo((at.pixels + 300).clamp(0, at.maxScrollExtent));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(tester.widget<PeriodFoldRow>(september).open, isFalse);
        final before = at.pixels;

        await pickDay(tester, DateTime(2026, 9, 14));
        expect(at.pixels, before);
        expect(tester.widget<PeriodFoldRow>(september).open, isFalse);
        expect(
          tester.widget<PeriodFoldRow>(september).openDay,
          DateTime(2026, 9, 14),
        );
      });
    });

    testWidgets("a note on the day's page opens with one click, alone", (
      tester,
    ) async {
      final days = NoteDayStore(store);
      await days.load();
      await library(tester, days: days);
      days.setDay('October plan', DateTime(2026, 11, 18));
      await tester.pumpAndSettle();
      await pick(tester, 18);
      await closeFrontTab(tester);
      await closeFrontTab(tester);
      expect(dayPageNote('October plan'), findsOneWidget);
      expect(dayPageNote('Standup notes'), findsOneWidget);

      await tap(tester, dayPageNote('Standup notes'));
      expect(tabTitles(tester), ['Standup notes']);
      expect(openNoteBody(tester), 'Standup notes');
    });

    testWidgets('a day with no notes still shows only its name and New note', (
      tester,
    ) async {
      await library(tester);
      await pick(tester, 20);
      expect(find.byType(NoteTabRow), findsNothing);
      expect(find.text('Friday, 20 November'), findsOneWidget);
      expect(emptyStateNewNote(), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'day-page-note-',
              ),
        ),
        findsNothing,
      );
    });

    testWidgets(
      "launching on today, whose tabs were all closed, brings today's "
      'notes up',
      (tester) async {
        await library(tester, tabs: const []);
        expect(tabTitles(tester), ['Call with Arjun']);
        expect(openNoteBody(tester), 'Call with Arjun');
      },
    );

    // Every way into one note opens that note alone, on its own day, with
    // none of the day's other notes, and leaves behind the tabs only a pick
    // of the day opened (KAP-671).
    final noteEntries = <String, Future<void> Function(WidgetTester)>{
      'the notes list': (tester) =>
          tap(tester, find.widgetWithText(NoteRow, 'October plan')),
      'Quick find': (tester) async {
        await pressShortcut(
          tester,
          shortcuts.bindingFor(ShortcutAction.findNotes)!,
        );
        await tester.enterText(
          find.byKey(const ValueKey('command-menu-field')),
          'October',
        );
        await tester.pumpAndSettle();
        await tap(
          tester,
          find.byKey(const ValueKey('command-menu-row-October plan')),
        );
      },
    };
    for (final MapEntry(key: entry, value: open) in noteEntries.entries) {
      testWidgets('a note opened from $entry opens alone on its day, never '
          "with the day's other notes", (tester) async {
        final days = NoteDayStore(store);
        await days.load();
        await library(tester, days: days);
        days
          ..setDay('October plan', DateTime(2026, 11, 18))
          ..setDay('Pricing ideas', DateTime(2026, 11, 18));
        await tester.pumpAndSettle();

        await open(tester);
        expect(tabTitles(tester), ['October plan']);
        expect(openNoteBody(tester), 'October plan');
        expect(picked(tester), 18);

        // A pick of the day opens them all; a note opened later, from
        // another day, leaves the ones only that pick opened.
        await closeFrontTab(tester);
        await pick(tester, 18);
        expect(tabTitles(tester), hasLength(3));
        await pick(tester, 19);
        await open(tester);
        expect(tabTitles(tester), ['October plan']);
      });
    }

    testWidgets('a day with several notes opens them all in its tabs, the '
        'earliest started first, the one edited last in front, and lights '
        'them in the list', (tester) async {
      final days = NoteDayStore(store);
      await days.load();
      await library(tester, days: days);
      days.setDay('October plan', DateTime(2026, 11, 18));
      await tester.pumpAndSettle();
      final kept = {for (final note in notes.allNotes) note.id};

      await pick(tester, 18);
      expect(tabTitles(tester), ['October plan', 'Standup notes']);
      expect(openNoteBody(tester), 'Standup notes');
      expect(lit(tester), unorderedEquals(['Standup notes', 'October plan']));
      expect({for (final note in notes.allNotes) note.id}, kept);
    });

    testWidgets("a pinned note sits in its day, so its day's dots, its pick "
        "and its page count and open it with the day's other notes "
        '(KAP-820, KAP-947)', (tester) async {
      final days = NoteDayStore(store);
      await days.load();
      await library(tester, days: days);
      days
        ..setDay('October plan', DateTime(2026, 11, 18))
        ..setDay('Pricing ideas', DateTime(2026, 11, 18));
      notes.pinAll(['Pricing ideas'], pinned: true);
      await tester.pumpAndSettle();
      final pricing = inDay('Pricing ideas');
      expect(
        pricing,
        findsOneWidget,
        reason: 'once in its day, as well as in its tile',
      );
      expect(
        find.descendant(
          of: pricing,
          matching: find.byKey(const ValueKey('note-row-pin')),
        ),
        findsOneWidget,
      );

      expect(await marked(tester, 18), 3);
      expect(
        tester.getSemantics(day(18)),
        isSemantics(label: 'Wednesday, 18 November, 3 notes'),
      );

      await pick(tester, 18);
      expect(
        tabTitles(tester),
        unorderedEquals(['October plan', 'Standup notes', 'Pricing ideas']),
      );

      // With its tabs closed, the day's own page lists the same three.
      await closeFrontTab(tester);
      await closeFrontTab(tester);
      await closeFrontTab(tester);
      expect(dayPageNote('October plan'), findsOneWidget);
      expect(dayPageNote('Standup notes'), findsOneWidget);
      expect(dayPageNote('Pricing ideas'), findsOneWidget);
    });

    testWidgets("a tab whose note now sits on another day stays in its day's "
        "row and names that day beside its title, and the day's dots count "
        'only the notes still on it (KAP-820)', (tester) async {
      await library(tester);
      await pick(tester, 18);
      expect(tabTitles(tester), ['Standup notes']);
      expect(await marked(tester, 18), 1);
      await shutDay(tester);
      Finder dayOfTab() => find.descendant(
        of: find.byType(NoteTabRow),
        matching: find.textContaining(' · '),
      );
      expect(dayOfTab(), findsNothing);

      // Edited today somewhere else, as on another device, the note moves to
      // today in the list and the week, and the page stays where it is.
      notes.updateBody('Standup notes', 'Standup notes\nShip it');
      await tester.pumpAndSettle();
      expect(tabTitles(tester), ['Standup notes']);
      expect(await marked(tester, 18), 0);
      await shutDay(tester);
      expect(tester.widget<Text>(dayOfTab()).data, ' · Today');

      await pick(tester, 19);
      expect(dayOfTab(), findsNothing);
      await pick(tester, 18);
      expect(tabTitles(tester), ['Standup notes']);
      expect(tester.widget<Text>(dayOfTab()).data, ' · Today');

      // Already today's, typed in here it leaves the page where it is: only
      // an edit that moves it to today takes the page there (KAPY-220).
      await tester.enterNote('Standup notes\nShip it now');
      await tester.pumpAndSettle();
      expect(picked(tester), 18);
      expect(tabTitles(tester), ['Standup notes']);
      expect(tester.widget<Text>(dayOfTab()).data, ' · Today');

      // Pinned, it shows on every day, and names none.
      await tester.tap(
        find.descendant(
          of: find.byType(NoteTabRow),
          matching: find.text('Standup notes'),
        ),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text('Keep tab on every day'));
      expect(dayOfTab(), findsNothing);
    });

    // Sanjay's Sun 6 on 1.35.28: a tab of a pinned note last edited that
    // day, which the list now shows under the day with the others.
    Finder whyOfTab(String title) => find.descendant(
      of: find
          .ancestor(
            of: find.descendant(
              of: find.byType(NoteTabRow),
              matching: find.text(title),
            ),
            matching: find.byType(Row),
          )
          .first,
      matching: find.textContaining(' · '),
    );

    testWidgets("a pinned note's tab on its own day names no other place, "
        "since the list shows it among the day's notes (KAP-820, KAP-947)", (
      tester,
    ) async {
      final days = NoteDayStore(store);
      await days.load();
      await library(tester, days: days);
      days
        ..setDay('October plan', DateTime(2026, 11, 18))
        ..setDay('Pricing ideas', DateTime(2026, 11, 18));
      notes.pinAll(['Pricing ideas'], pinned: true);
      await tester.pumpAndSettle();

      await tap(tester, inDay('Pricing ideas'));
      expect(picked(tester), 18);
      await tap(tester, find.widgetWithText(NoteRow, 'Standup notes'));
      await tap(tester, find.widgetWithText(NoteRow, 'October plan'));
      expect(
        tabTitles(tester),
        unorderedEquals(['Pricing ideas', 'Standup notes', 'October plan']),
      );
      expect(await marked(tester, 18), 3);
      await shutDay(tester);
      expect(whyOfTab('Pricing ideas'), findsNothing);
      expect(whyOfTab('Standup notes'), findsNothing);
      expect(whyOfTab('October plan'), findsNothing);
    });

    testWidgets("a day's tabs saved before 1.35.28, which its pick opened with "
        'a pinned note among them, come back with that tab one of the '
        "day's own (KAP-820, KAP-947)", (tester) async {
      store.data[EditorWorkspace.storeKey] = {
        'shown': WritingStreak.dayOf(DateTime(2026, 11, 18)),
        'tabs': [
          for (final id in ['October plan', 'Standup notes', 'Pricing ideas'])
            {
              'panes': [id],
            },
        ],
        'tab': 1,
      };
      store.data['pinnedNoteIds.v1'] = ['Pricing ideas'];
      final days = NoteDayStore(store);
      await days.load();
      days
        ..setDay('October plan', DateTime(2026, 11, 18))
        ..setDay('Pricing ideas', DateTime(2026, 11, 18));
      await library(tester, days: days);
      await pick(tester, 19);
      await pick(tester, 18);
      expect(tabTitles(tester), [
        'October plan',
        'Standup notes',
        'Pricing ideas',
      ]);
      expect(await marked(tester, 18), 3);
      await shutDay(tester);
      expect(whyOfTab('Pricing ideas'), findsNothing);
    });

    testWidgets("once, a pinned note's tab that a day's pick before 1.35.28 "
        'opened on its own, and that was never opened since, leaves the '
        "day's tabs (KAP-820)", (tester) async {
      store.data[EditorWorkspace.storeKey] = {
        'shown': WritingStreak.dayOf(DateTime(2026, 11, 18)),
        'tabs': [
          {
            'panes': ['October plan'],
            'byDay': true,
          },
          {
            'panes': ['Standup notes'],
            'byDay': true,
          },
          {
            'panes': ['Pricing ideas'],
            'byDay': true,
          },
        ],
        'tab': 1,
      };
      store.data['pinnedNoteIds.v1'] = ['Pricing ideas'];
      final days = NoteDayStore(store);
      await days.load();
      days
        ..setDay('October plan', DateTime(2026, 11, 18))
        ..setDay('Pricing ideas', DateTime(2026, 11, 18));
      await library(tester, days: days);
      await pick(tester, 18);
      expect(tabTitles(tester), ['October plan', 'Standup notes']);
      expect(await marked(tester, 18), 3);
      expect(inDay('Pricing ideas'), findsOneWidget);
    });

    testWidgets("a note opened from the list shows its own day's tabs and "
        'lights that day, and its tab stays with that day', (tester) async {
      await library(tester);
      await tap(tester, find.widgetWithText(NoteRow, 'Standup notes'));
      expect(openNoteBody(tester), 'Standup notes');
      expect(tabTitles(tester), ['Standup notes']);
      expect(picked(tester), 18);
      expect(picked(tester), isNot(19));

      await tap(tester, find.widgetWithText(NoteRow, 'Call with Arjun'));
      expect(tabTitles(tester), ['Call with Arjun']);
      expect(picked(tester), 19);

      // October's note sits under its month, which too few days of notes
      // keep open (KAP-960).
      await tap(tester, find.widgetWithText(NoteRow, 'October plan'));
      expect(openNoteBody(tester), 'October plan');
      expect(tabTitles(tester), ['October plan']);
      expect(lit(tester), isEmpty);
    });

    testWidgets("a day with no notes starts fresh: no tabs, and its own page "
        "with the day's name and New note, which writes a page on that day", (
      tester,
    ) async {
      final days = NoteDayStore(store);
      await days.load();
      await library(tester, days: days);
      final kept = {for (final note in notes.allNotes) note.id};

      await pick(tester, 16);
      expect(
        find.text(SidebarTimestamp.fullDay(DateTime(2026, 11, 16))),
        findsOneWidget,
      );
      expect(find.byType(NoteEditor), findsNothing);
      expect(find.byType(NoteTabRow), findsNothing);
      expect(find.text('No notes on Mon 16'), findsNothing);
      expect({for (final note in notes.allNotes) note.id}, kept);
      expect(picked(tester), 16);

      await tap(tester, find.text('New note'));
      expect(openNoteBody(tester), isEmpty);
      expect(tabTitles(tester), hasLength(1));

      await tester.enterNote('Lunch');
      await tester.pumpAndSettle();
      final lunch = notes.allNotes.singleWhere((note) => note.title == 'Lunch');
      expect(days.dayOf(lunch.id), DateTime(2026, 11, 16));

      await pick(tester, 19);
      expect(tabTitles(tester), ['Call with Arjun']);
      await pick(tester, 16);
      expect(tabTitles(tester), ['Lunch']);
    });

    testWidgets("Return on a day's own page writes on that day", (
      tester,
    ) async {
      final days = NoteDayStore(store);
      await days.load();
      await library(tester, days: days);
      await pick(tester, 20);
      expect(
        find.text(SidebarTimestamp.fullDay(DateTime(2026, 11, 20))),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsOneWidget);
      await tester.enterNote('Plans');
      await tester.pumpAndSettle();
      final plans = notes.allNotes.singleWhere((note) => note.title == 'Plans');
      expect(days.dayOf(plans.id), DateTime(2026, 11, 20));
    });

    testWidgets("← on the date picks the day before, shows its tabs, and "
        'leaves the keyboard on the date', (tester) async {
      await library(tester);
      await openDayNavigator(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Standup notes');
      expect(tabTitles(tester), ['Standup notes']);
      expect(lit(tester), ['Standup notes']);
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<DayNavigator>(),
        isNotNull,
      );
    });

    testWidgets("a later day's note stays off the list until its day, and the "
        "week's dot for that day shows it over the list under its day, ringed, "
        'opening nothing, until another day is picked (PFP-0, KAPY-129)', (
      tester,
    ) async {
      final days = NoteDayStore(store);
      await days.load();
      await library(tester, days: days);
      final shown = headings(tester);
      days.setDay('Pricing ideas', DateTime(2026, 11, 21));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(NoteRow, 'Pricing ideas'), findsNothing);
      expect(
        find.byKey(const ValueKey('sidebar-group-Upcoming')),
        findsNothing,
      );
      expect(headings(tester), isNot(contains('Upcoming')));
      expect(headings(tester).length, lessThanOrEqualTo(shown.length));
      expect(await marked(tester, 21), 1);

      final later = find.byKey(const ValueKey('sidebar-group-picked-later'));
      await pick(tester, 21);
      expect(openNoteBody(tester), 'Pricing ideas');
      expect(tabTitles(tester), ['Pricing ideas']);
      expect(later, findsOneWidget);
      expect(find.widgetWithText(NoteRow, 'Pricing ideas'), findsOneWidget);
      expect(lit(tester), ['Pricing ideas']);
      expect(find.textContaining('No notes'), findsNothing);

      await pick(tester, 18);
      expect(later, findsNothing);
      expect(find.widgetWithText(NoteRow, 'Pricing ideas'), findsNothing);
    });

    for (final grouping in [NotesGrouping.byTag, NotesGrouping.aToZ]) {
      testWidgets(
        'grouped ${grouping.name}, a later day picked leaves its note in its '
        'group, once, with no heading for the day over the list',
        (tester) async {
          final days = NoteDayStore(store);
          await days.load();
          await library(tester, days: days);
          days.setDay('Pricing ideas', DateTime(2026, 11, 21));
          prefs.notesGrouping = grouping;
          await tester.pumpAndSettle();
          expect(find.widgetWithText(NoteRow, 'Pricing ideas'), findsOneWidget);

          await pick(tester, 21);
          expect(
            find.byKey(const ValueKey('sidebar-group-picked-later')),
            findsNothing,
          );
          expect(find.widgetWithText(NoteRow, 'Pricing ideas'), findsOneWidget);
          expect(lit(tester), ['Pricing ideas']);
        },
      );
    }

    testWidgets("a later day's note past the week is found from ⌘K, and the "
        'month picks its day, which shows it', (tester) async {
      final days = NoteDayStore(store);
      await days.load();
      await library(tester, days: days);
      days.setDay('Pricing ideas', DateTime(2026, 11, 28));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(NoteRow, 'Pricing ideas'), findsNothing);

      await openDayNavigator(tester);
      await tap(tester, find.byKey(const ValueKey('day-strip-month')));
      await tap(tester, find.byKey(const ValueKey('day-month-2026-11-28')));
      expect(openNoteBody(tester), 'Pricing ideas');
      expect(tabTitles(tester), ['Pricing ideas']);

      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.findNotes)!,
      );
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'Pricing',
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('command-menu')),
          matching: find.text('Pricing ideas'),
        ),
        findsWidgets,
      );
    });

    testWidgets('Quick find opens a note at the words it found, brought on '
        'screen, with nothing added at its end (KAP-1049)', (tester) async {
      await library(tester);
      final body = [
        'October plan',
        for (var i = 0; i < 80; i++) 'Line $i of the plan',
        'A day in Cascais, by train',
        for (var i = 0; i < 40; i++) 'More $i',
      ].join('\n');
      notes.updateBody('October plan', body);
      await tester.pumpAndSettle();

      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.findNotes)!,
      );
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'Cascais',
      );
      await tester.pumpAndSettle();
      await tap(
        tester,
        find
            .descendant(
              of: find.byKey(const ValueKey('command-menu')),
              matching: find.text('October plan'),
            )
            .first,
      );

      expect(openNoteBody(tester), body);
      final field = tester.widget<NoteField>(noteField);
      expect(field.controller.text, body, reason: 'no blank line is added');
      expect(
        field.controller.selection,
        TextSelection.collapsed(offset: body.indexOf('Cascais')),
      );
      final shown = tester.state<NoteFieldState>(noteField);
      final box = shown.context.findRenderObject()! as RenderBox;
      final caret = box.localToGlobal(
        shown
            .caretRectAt(TextPosition(offset: body.indexOf('Cascais')))!
            .center,
      );
      expect(
        tester.getRect(find.byType(NoteEditor)).contains(caret),
        isTrue,
        reason: 'the line found is on screen',
      );
    });

    testWidgets('the week counts what the filter shows, and is only in My '
        'notes', (tester) async {
      await library(tester);
      expect(await marked(tester, 18), 1);

      // Shown only notes with a voice note, the list is empty, and so is
      // every day.
      await tap(tester, find.byKey(const ValueKey('notes-view')));
      await tap(tester, find.byKey(const ValueKey('media-filter-video')));
      await tap(tester, find.byKey(const ValueKey('media-filter-image')));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(headings(tester), isEmpty);
      for (final date in [17, 18, 19]) {
        expect(await marked(tester, date), 0, reason: '$date November');
      }

      for (final (space, shown) in [('drawings', false), ('notes', true)]) {
        await tap(tester, find.byKey(ValueKey('rail-$space')));
        expect(
          find.byType(DayNavigator),
          shown ? findsOneWidget : findsNothing,
          reason: space,
        );
      }
      await tap(tester, find.byKey(const ValueKey('notes-view')));
      await tap(tester, find.byKey(const ValueKey('notes-filter-archive')));
      expect(find.byType(DayNavigator), findsNothing);
    });

    testWidgets('on a folder in front the week counts that folder alone, and '
        "a day picked shows that day's tabs, the folder's staying with its "
        'own day', (tester) async {
      final folders = FolderStore(store);
      await folders.load();
      await library(tester, folders: folders);
      final work = folders.create('Work')!;
      folders.file(['Standup notes', 'Pricing ideas'], work.id);
      prefs.foldersShown = true;
      await tester.pumpAndSettle();
      await tap(tester, find.byKey(ValueKey('notebook-row-${work.id}')));
      expect(find.byKey(ValueKey('notebook-page-${work.id}')), findsOneWidget);

      // Today's note is in no folder.
      expect(await marked(tester, 19), 0);
      expect(await marked(tester, 18), 1);
      await pick(tester, 18);
      expect(find.byKey(ValueKey('notebook-page-${work.id}')), findsNothing);
      expect(openNoteBody(tester), 'Standup notes');
      expect(find.text('Undo'), findsNothing);

      await pick(tester, 19);
      expect(find.byKey(ValueKey('notebook-page-${work.id}')), findsOneWidget);
    });

    // Every way to start a note on a day picked in the week puts it on that
    // day: its tab in that day's row, its row under that day in the list, and
    // its day written with its first words.
    final entryPoints = <String, Future<void> Function(WidgetTester)>{
      'Ctrl+N with the list focused': (tester) async {
        Focus.of(
          tester.element(
            find.descendant(
              of: find.byType(Sidebar),
              matching: find.text('Call with Arjun'),
            ),
          ),
        ).requestFocus();
        await tester.pump();
        await pressShortcut(
          tester,
          shortcuts.bindingFor(ShortcutAction.newNote)!,
        );
      },
      'Ctrl+N with the editor focused': (tester) async {
        await tester.tap(find.byType(NoteEditor));
        await tester.pump();
        await pressShortcut(
          tester,
          shortcuts.bindingFor(ShortcutAction.newNote)!,
        );
      },
      'Ctrl+N with nothing focused': (tester) async {
        final focus = FocusManager.instance.primaryFocus;
        if (focus is! FocusScopeNode) focus?.unfocus();
        await tester.pump();
        await pressShortcut(
          tester,
          shortcuts.bindingFor(ShortcutAction.newNote)!,
        );
      },
      'the list\'s +': (tester) => tap(tester, find.byKey(listNewKey())),
      'the tab row\'s +': (tester) =>
          tap(tester, find.byKey(const ValueKey('note-tabs-new'))),
      'New note in the command menu': (tester) async {
        await pressShortcut(
          tester,
          shortcuts.bindingFor(ShortcutAction.findNotes)!,
        );
        await tap(
          tester,
          find.byKey(const ValueKey('command-menu-row-New note')),
        );
      },
      'the menu bar and tray': (tester) async {
        integration.onNewNoteRequested!();
        await tester.pumpAndSettle();
      },
      "an empty day's New note": (tester) => tap(tester, find.text('New note')),
    };
    final shownDays = [
      (18, 'a past day with a note'),
      (16, 'a past day with none'),
      (19, 'today'),
      (22, 'a later day'),
    ];
    for (final (date, label) in shownDays) {
      for (final MapEntry(key: entry, value: start) in entryPoints.entries) {
        final empty = date == 16 || date == 22;
        if (entry == "an empty day's New note" && !empty) continue;
        if (empty && entry == 'Ctrl+N with the editor focused') continue;
        if (empty && entry == "the tab row's +") continue;
        testWidgets('on $label, $entry starts a note on that day', (
          tester,
        ) async {
          final days = NoteDayStore(store);
          await days.load();
          integration = DesktopIntegration(layoutPrefs: prefs);
          await library(tester, days: days, integration: integration);
          await pick(tester, date);
          final shown = DateTime(2026, 11, date);
          final before = {for (final note in notes.allNotes) note.id};

          await start(tester);

          final made = notes.allNotes.singleWhere(
            (note) => !before.contains(note.id),
          );
          expect(
            tester.widget<Sidebar>(find.byType(Sidebar)).ownDay?.call(made),
            date == 19 ? isNull : shown,
          );
          expect(
            find.widgetWithText(NoteRow, made.title),
            findsOneWidget,
            reason: 'in the list, under its day',
          );
          expect(tabTitles(tester).where((title) => title == made.title), [
            made.title,
          ]);
          if (entry != "an empty day's New note") {
            expect(
              tester
                  .widget<Text>(find.byKey(const ValueKey('note-edited')))
                  .data,
              startsWith(SidebarTimestamp.shortDay(shown, now: notes.now())),
              reason: "the page's date line names the day too",
            );
          }
          expect(picked(tester), date);

          await tester.enterNote('Lunch');
          await tester.pumpAndSettle();
          expect(days.dayOf(made.id), date == 19 ? isNull : shown);
          expect(tabTitles(tester), contains('Lunch'));

          await pick(tester, date == 19 ? 18 : 19);
          expect(tabTitles(tester), isNot(contains('Lunch')));
          await pick(tester, date);
          expect(tabTitles(tester), contains('Lunch'));
        });
      }
    }

    testWidgets("a day picked keeps a blank page in its own day's tab, and "
        'the note stays for the tab', (tester) async {
      await library(tester);
      await tap(tester, find.byKey(listNewKey()));
      final blank = notes.allNotes.singleWhere((note) => note.isEmpty);

      await pick(tester, 18);
      expect(openNoteBody(tester), 'Standup notes');
      expect(notes.byId(blank.id), isNotNull);
      expect(lit(tester), ['Standup notes']);

      await pick(tester, 19);
      expect(openNoteBody(tester), blank.body.trimRight());
    });

    testWidgets('a new note is written on the day picked, and on today when '
        "the day came with a note opened from the list (KAP-1049)", (
      tester,
    ) async {
      final days = NoteDayStore(store);
      await days.load();
      await library(tester, days: days);
      Note made() => notes.allNotes.singleWhere((note) => note.isEmpty);

      await tap(tester, find.widgetWithText(NoteRow, 'Standup notes'));
      expect(picked(tester), 18, reason: "the note's day comes with it");
      await pressShortcut(
        tester,
        ShortcutPrefs.defaultFor(ShortcutAction.newNote)!,
      );
      final first = made();
      expect(days.shownDayOf(first.id), isNull);
      expect(headings(tester).first, 'Today');
      await tester.enterNote('Written today');
      await tester.pumpAndSettle();

      await pick(tester, 18);
      await pressShortcut(
        tester,
        ShortcutPrefs.defaultFor(ShortcutAction.newNote)!,
      );
      expect(days.shownDayOf(made().id), DateTime(2026, 11, 18));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    /// The tab on the row titled [title].
    Finder tabOf(String title) => find
        .ancestor(
          of: find.descendant(
            of: find.byType(NoteTabRow),
            matching: find.text(title),
          ),
          matching: find.byWidgetPredicate(
            (widget) => '${widget.key}'.contains('note-tab-'),
          ),
        )
        .first;
    Finder pinOn(String title) => find.descendant(
      of: tabOf(title),
      matching: findKapyIcon(KapyIcons.pinOutlined),
    );
    Future<void> tabMenu(WidgetTester tester, String title) async {
      await tester.tap(tabOf(title), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
    }

    testWidgets("Keep tab on every day in a tab's menu moves it first with a "
        "pin in its icon's place, and Keep tab on this day only puts the pin "
        'away', (tester) async {
      await library(
        tester,
        tabs: ['Call with Arjun', 'Standup notes', 'Pricing ideas'],
      );
      await tap(tester, tabOf('Pricing ideas'));
      expect(tabTitles(tester), [
        'Call with Arjun',
        'Standup notes',
        'Pricing ideas',
      ]);
      expect(pinOn('Pricing ideas'), findsNothing);

      await tabMenu(tester, 'Pricing ideas');
      await tap(tester, find.text('Keep tab on every day'));
      expect(tabTitles(tester), [
        'Pricing ideas',
        'Call with Arjun',
        'Standup notes',
      ]);
      expect(openNoteBody(tester), 'Pricing ideas');
      expect(pinOn('Pricing ideas'), findsOneWidget);

      // A tab pinned later goes after the pinned ones.
      await tabMenu(tester, 'Standup notes');
      await tap(tester, find.text('Keep tab on every day'));
      expect(tabTitles(tester), [
        'Pricing ideas',
        'Standup notes',
        'Call with Arjun',
      ]);
      expect(openNoteBody(tester), 'Pricing ideas');

      // A pin stays through the note's own edits, and Keep tab on this day
      // only leaves the tab just after the tabs still pinned.
      notes.updateBody('Standup notes', 'Standup notes\nmoved on');
      await tester.pumpAndSettle();
      expect(pinOn('Standup notes'), findsOneWidget);
      await tabMenu(tester, 'Pricing ideas');
      await tap(tester, find.text('Keep tab on this day only'));
      expect(tabTitles(tester), [
        'Standup notes',
        'Pricing ideas',
        'Call with Arjun',
      ]);
      expect(pinOn('Pricing ideas'), findsNothing);
      expect(pinOn('Standup notes'), findsOneWidget);
    });

    testWidgets("a screen reader pins and unpins a tab with the tab's own "
        'action', (tester) async {
      final handle = tester.ensureSemantics();
      await library(tester, tabs: ['Call with Arjun', 'Standup notes']);
      await tap(tester, tabOf('Standup notes'));
      SemanticsNode node(String title) => tester.semantics.find(
        find.descendant(of: tabOf(title), matching: find.text(title)).first,
      );
      Map<String, int> actions(String title) => {
        for (final id
            in node(title).getSemanticsData().customSemanticsActionIds ??
                const <int>[])
          CustomSemanticsAction.getAction(id)!.label!: id,
      };
      Future<void> act(String title, String label) async {
        final tab = node(title);
        final id = actions(title)[label];
        expect(id, isNotNull, reason: '$title offers $label');
        tab.owner!.performAction(tab.id, SemanticsAction.customAction, id);
        await tester.pumpAndSettle();
      }

      expect(
        actions('Standup notes').keys,
        containsAll(['Keep tab on every day', 'Close tab']),
      );
      await act('Standup notes', 'Keep tab on every day');
      expect(tabTitles(tester), ['Standup notes', 'Call with Arjun']);
      expect(pinOn('Standup notes'), findsOneWidget);
      await act('Standup notes', 'Keep tab on this day only');
      expect(pinOn('Standup notes'), findsNothing);
      handle.dispose();
    });

    testWidgets('a tab split with another note beside it can be pinned too', (
      tester,
    ) async {
      await library(tester, tabs: ['Call with Arjun', 'Pricing ideas']);
      await pickPageAction(tester, 'split');
      await tap(tester, find.widgetWithText(NoteRow, 'Standup notes'));
      expect(bodyInPane(tester, 1), 'Standup notes');
      expect(tabTitles(tester), ['Standup notes', 'Pricing ideas']);

      await tabMenu(tester, 'Pricing ideas');
      await tap(tester, find.text('Keep tab on every day'));
      expect(tabTitles(tester), ['Pricing ideas', 'Standup notes']);
      await tabMenu(tester, 'Standup notes');
      await tap(tester, find.text('Keep tab on every day'));
      expect(
        tester.widget<NoteTabRow>(find.byType(NoteTabRow)).tabs.last.pinned,
        isTrue,
      );
      expect(pinOn('Standup notes'), findsOneWidget);
    });

    testWidgets('Split view leaves the keyboard in the new pane, so the list '
        'fills it', (tester) async {
      await library(tester);

      await pickPageAction(tester, 'split');
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'empty-pane');
      await tap(tester, find.widgetWithText(NoteRow, 'Standup notes'));
      expect(bodyInPane(tester, 0), 'Call with Arjun');
      expect(bodyInPane(tester, 1), 'Standup notes');
      expect(tabTitles(tester), ['Standup notes']);
    });

    testWidgets("the row's empty space drags the window, up to its top edge, "
        'with the list shown or hidden', (tester) async {
      await library(tester);
      final toolbar = find.byKey(const ValueKey('page-toolbar'));
      final drag = find.descendant(
        of: toolbar,
        matching: find.byType(WindowDragArea),
      );
      for (final shown in [true, false]) {
        if (!shown) {
          prefs.toggleSidebar();
          await tester.pumpAndSettle();
        }
        final bar = tester.getRect(toolbar);
        expect(bar.top, 0, reason: 'shown: $shown');
        expect(tester.getRect(drag), bar, reason: 'shown: $shown');
        // Just before the date, in the gap the path or the tabs leave.
        final date = tester.getRect(find.byType(DayNavigator));
        final result = HitTestResult();
        tester.binding.hitTestInView(
          result,
          Offset(date.left - 8, bar.top + 1),
          tester.view.viewId,
        );
        final area = tester.renderObject(
          find.descendant(of: drag, matching: find.byType(Listener)).first,
        );
        expect(
          result.path.any((entry) => entry.target == area),
          isTrue,
          reason: 'shown: $shown',
        );
      }
    });

    for (final (device, platform) in [
      ('a desktop', null),
      ('an iPad', TargetPlatform.iOS),
    ]) {
      testWidgets("on $device, a later day's note grouped by tag names its "
          'own day, not its last edit, with its task ring only when it has '
          'boxes', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final days = NoteDayStore(store);
        await days.load();
        await library(tester, days: days);
        notes.updateBody(
          'Pricing ideas',
          'Pricing ideas\n☐ Send the deck\n☑ Draft the deck',
        );
        days
          ..setDay('Standup notes', DateTime(2026, 11, 20))
          ..setDay('Pricing ideas', DateTime(2026, 11, 21))
          ..setDay('October plan', DateTime(2026, 12, 7));
        prefs.notesGrouping = NotesGrouping.byTag;
        await tester.pumpAndSettle();

        Finder row(String title) => find.byWidgetPredicate(
          (widget) => widget is NoteListRowFace && widget.note.title == title,
        );
        String date(String title) =>
            tester.widget<NoteListRowFace>(row(title)).date;
        Finder ring(String title) => find.descendant(
          of: row(title),
          matching: find.byType(ChecklistPie),
        );
        final edited = notes.allNotes
            .firstWhere((n) => n.id == 'Pricing ideas')
            .updatedAt;
        expect((edited.month, edited.day), (11, 19));
        expect(date('Pricing ideas'), 'Sat 21');
        final pie = tester.widget<ChecklistPie>(ring('Pricing ideas'));
        expect((pie.done, pie.total), (1, 2));
        expect(
          find.descendant(
            of: row('Pricing ideas'),
            matching: find.text('Sat 21'),
          ),
          findsOneWidget,
        );
        expect(date('October plan'), '7 Dec');
        expect(ring('October plan'), findsNothing);
        expect(date('Standup notes'), 'Tomorrow');
        expect(
          date('Call with Arjun'),
          '11:00',
          reason: 'a row under no day heading gives the clock for today',
        );
      });

      testWidgets('on $device, a row under a day gives its time, whichever '
          'the day, after its ring, and its day and time under Pinned, by tag '
          "and on a folder's page by tag", (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final folders = FolderStore(store);
        await folders.load();
        await library(tester, folders: folders);
        notes.updateBody(
          'Call with Arjun',
          'Call with Arjun\n☐ Send the deck\n☑ Book a room',
        );
        await tester.pumpAndSettle();
        await tap(tester, find.widgetWithText(NoteRow, 'Standup notes'));

        Finder row(String title) => find.byWidgetPredicate(
          (widget) => widget is NoteListRowFace && widget.note.title == title,
        );
        String rowDate(String title) =>
            tester.widget<NoteListRowFace>(row(title)).date;

        // October's note is under its month, which too few days of notes
        // keep open (KAP-960).
        expect(headings(tester), [
          'Today',
          platform == null ? 'Earlier in November' : 'November 2026',
          'Yesterday',
          'Tue 17',
          'October 2026',
          'Tue 20',
        ]);
        String time(String title) => SidebarTimestamp.clock(
          prefs.displayTime(
            notes.allNotes.firstWhere((n) => n.id == title).updatedAt,
          ),
        );
        expect(rowDate('Call with Arjun'), '12:00');
        expect(rowDate('Standup notes'), time('Standup notes'));
        expect(rowDate('October plan'), time('October plan'));
        final ring = find.descendant(
          of: row('Call with Arjun'),
          matching: find.byType(ChecklistPie),
        );
        expect(
          tester.getRect(ring).right,
          lessThan(
            tester
                .getRect(
                  find.descendant(
                    of: row('Call with Arjun'),
                    matching: find.text('12:00'),
                  ),
                )
                .left,
          ),
        );

        // Pinned, a note keeps its time in its day, with its pin.
        notes.togglePinned('Call with Arjun');
        notes.togglePinned('Standup notes');
        await tester.pumpAndSettle();
        expect(rowDate('Call with Arjun'), '12:00');
        expect(rowDate('Standup notes'), time('Standup notes'));
        expect(
          find.descendant(
            of: row('Call with Arjun'),
            matching: find.byKey(const ValueKey('note-row-pin')),
          ),
          findsOneWidget,
        );

        expect(
          find.descendant(
            of: row('Call with Arjun'),
            matching: find.byType(ChecklistPie),
          ),
          findsOneWidget,
        );
        // And in its tile over the list.
        expect(
          find.widgetWithText(NotePinTile, 'Call with Arjun'),
          findsOneWidget,
        );

        prefs.notesGrouping = NotesGrouping.byTag;
        await tester.pumpAndSettle();
        expect(headings(tester), ['No tag']);
        expect(rowDate('Pricing ideas'), 'Tue');
        expect(rowDate('October plan'), '20 Oct');

        prefs.notesGrouping = NotesGrouping.byDate;
        notes
          ..togglePinned('Call with Arjun')
          ..togglePinned('Standup notes');
        final work = folders.create('Work')!;
        folders.file(['Call with Arjun', 'Pricing ideas'], work.id);
        prefs.foldersShown = true;
        await tester.pumpAndSettle();
        // An iPad has the computer's notebooks' tree (KAP-1008).
        await tap(tester, find.byKey(ValueKey('notebook-row-${work.id}')));
        final page = find.byKey(ValueKey('notebook-page-${work.id}'));
        String pageDate(String title) => tester
            .widget<NoteListRowFace>(
              find.descendant(of: page, matching: row(title)),
            )
            .date;
        expect(pageDate('Call with Arjun'), '12:00');
        expect(pageDate('Pricing ideas'), time('Pricing ideas'));
        prefs.notesGrouping = NotesGrouping.byTag;
        await tester.pumpAndSettle();
        expect(pageDate('Call with Arjun'), '12:00');
        expect(pageDate('Pricing ideas'), 'Tue');
      });

      testWidgets('on $device, a note given another day reads as the rows '
          'of that day do: its time, as under any day, with the date beside '
          'its card naming the day', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final days = NoteDayStore(store);
        await days.load();
        await library(tester, days: days);
        Finder row(String title) => find.byWidgetPredicate(
          (widget) => widget is NoteListRowFace && widget.note.title == title,
        );
        String rowDate(String title) =>
            tester.widget<NoteListRowFace>(row(title)).date;
        expect(rowDate('Call with Arjun'), '11:00');
        String time(String title) => SidebarTimestamp.clock(
          prefs.displayTime(
            notes.allNotes.firstWhere((n) => n.id == title).updatedAt,
          ),
        );
        final standup = time('Standup notes');
        expect(rowDate('Standup notes'), standup);
        double top(Finder finder) => tester.getRect(finder).top;

        days
          ..setDay('Call with Arjun', DateTime(2026, 11, 18))
          ..setDay('Standup notes', DateTime(2026, 11, 19));
        await tester.pumpAndSettle();
        expect(
          rowDate('Call with Arjun'),
          '11:00',
          reason: 'a row keeps its time, whichever day it is given',
        );
        expect(rowDate('Standup notes'), standup);
        expect(
          tester.getCenter(row('Call with Arjun')).dy,
          inInclusiveRange(top(dayDate(18)), top(dayDate(17))),
          reason: 'edited today, given Wednesday, it sits by Wed 18',
        );
        expect(
          top(row('Standup notes')),
          lessThan(top(dayDate(18))),
          reason: 'edited Wednesday, given today, it sits by Today',
        );
      });

      testWidgets('on $device, someone in a shared note under a day heading '
          'shows where its time would be', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final note = Note(
          id: 'shared',
          body: 'Shared\n☐ Send the deck',
          createdAt: DateTime(2026, 11, 1),
          updatedAt: DateTime(2026, 11, 19, 11, 32),
        );
        for (final style in [NoteRowStyle.row]) {
          for (final people in [
            const <Collaborator>[],
            const [Collaborator(userId: 'ana', name: 'Ana', fullName: 'Ana')],
          ]) {
            await tester.pumpWidget(
              MaterialApp(
                theme: KapyTheme.dark(),
                home: Material(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 300,
                      child: NoteRow(
                        note: note,
                        query: '',
                        displayTime: (time) => time,
                        selected: false,
                        onTap: () {},
                        style: style,
                        clockOnly: true,
                        shared: true,
                        collaborators: people,
                        now: () => DateTime(2026, 11, 19, 12),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(
              find.text(
                people.isEmpty ? '11:32' : presenceStatusText(['Ana'])!,
              ),
              findsOneWidget,
              reason: '$style',
            );
          }
        }
      });
    }

    testWidgets("on a phone, a shared row in My notes' day list gives its time "
        'while someone is in the note', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view
        ..physicalSize = const Size(393, 852)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final server = FakeServer()..seedBundle('user-1');
      final api = FakeApi(server, device: 'device-1', userId: 'user-1');
      final keyring = SpaceKeyring(
        userId: 'user-1',
        store: store,
        trust: TrustStore(store),
      );
      final sync = SyncService(
        notes: notes,
        state: SyncState(store),
        api: api,
        keyring: keyring,
        docs: DocStore(MemoryDocStorage(), replica: 'device-1'),
        vault: vaultFor('user-1'),
        sendDelay: const Duration(hours: 1),
      );
      final sharing = Sharing(
        api: api,
        vault: vaultFor('user-1'),
        keyring: keyring,
        notes: notes,
        sync: sync,
      );
      addTearDown(() {
        sharing.dispose();
        sync.dispose();
      });
      final note = Note(
        id: 'shared',
        body: 'Shared\nThe deck',
        spaceId: 'space-1',
        createdAt: DateTime(2026, 11, 1),
        updatedAt: DateTime(2026, 11, 19, 11, 32),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Sidebar(
              phone: true,
              notes: [note],
              selectedId: null,
              query: '',
              displayTime: (time) => time,
              now: () => DateTime(2026, 11, 19, 12),
              onSearch: () {},
              onSelect: (_) {},
              windowBar: const SizedBox(),
              sharing: sharing,
              onTabChanged: (_) {},
              collaborators: const {
                'shared': [
                  Collaborator(userId: 'ana', name: 'Ana', fullName: 'Ana'),
                ],
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final row = find.widgetWithText(NoteRow, 'Shared');
      expect(row, findsOneWidget);
      expect(tester.widget<NoteRow>(row).clockOnly, isTrue);
      expect(
        find.descendant(of: row, matching: find.text('11:32')),
        findsOneWidget,
      );
      expect(find.text(presenceStatusText(['Ana'])!), findsNothing);
    });

    testWidgets("When's spans count a note by its own day, and one with none "
        'by the day it was last edited', (tester) async {
      final days = NoteDayStore(store);
      await days.load();
      await library(tester, days: days);
      days
        ..setDay('October plan', DateTime(2026, 11, 21))
        ..setDay('Standup notes', DateTime(2026, 10, 30));
      await tester.pumpAndSettle();
      final list = find.byType(Sidebar);
      Set<String> listed() => {
        for (final row in tester.widgetList<NoteRow>(
          find.descendant(of: list, matching: find.byType(NoteRow)),
        ))
          row.note.title,
      };
      Future<void> when(String span) async {
        await tap(tester, find.byKey(const ValueKey('notes-view')));
        await tap(tester, find.byKey(const ValueKey('notes-filter-when')));
        await tap(tester, find.byKey(ValueKey('notes-filter-when-$span')));
      }

      // Picked in the week, the day after tomorrow's note is not under Today.
      await pick(tester, 21);
      expect(openNoteBody(tester), 'October plan');
      await when('today');
      expect(listed(), {'Call with Arjun'});

      // Its day still to come, it stays off the list in every span.
      for (final span in ['thisWeek', 'thisMonth']) {
        await when(span);
        expect(listed(), {'Call with Arjun', 'Pricing ideas'}, reason: span);
      }
      await when('lastWeek');
      expect(listed(), isEmpty);
    });

    testWidgets('on a narrow page the week is one button', (tester) async {
      await library(tester);
      tester.view.physicalSize = const Size(1040, 800);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('day-strip-date')), findsOneWidget);
      expect(day(19), findsNothing);

      await tap(tester, find.byKey(const ValueKey('notes-view')));
      await tap(tester, find.byKey(const ValueKey('notes-filter-when')));
      expect(find.byKey(const ValueKey('notes-when-menu')), findsOneWidget);
    });

    testWidgets('the narrowest list keeps the View icon and the chip', (
      tester,
    ) async {
      await library(tester);
      prefs.sidebarWidth = LayoutPrefs.minSidebarWidth;
      await tester.pumpAndSettle();
      for (final key in [
        'notes-view',
        'notes-filter-when',
        'notes-filter-when-thisMonth',
      ]) {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
      }

      final list = tester.getRect(find.byType(Sidebar));
      for (final key in ['notes-view', 'notes-filter-chip']) {
        expect(
          tester.getRect(find.byKey(ValueKey(key))).right,
          lessThanOrEqualTo(list.right),
        );
      }
      await tester.tap(find.byKey(const ValueKey('notes-filter-chip')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notes-filter-chip')), findsNothing);
      expect(headings(tester), hasLength(wholeList));
    });
  });

  // KAP-173: split at 600, the left note's "1 of 3 done" ran into its
  // pane's edge, cut with no ellipsis, and + Tag sat past it.
  testWidgets("split at 600, a note's meta line keeps to its column, and what "
      'has no room there steps aside whole', (tester) async {
    notes = NotesStore(store, now: noonClock());
    await notes.load();
    final tags = TagStore(store);
    await tags.load();
    notes.create(body: 'Right note');
    final left = notes.create(body: 'Left note\n☑ One\n☐ Two\n☐ Three');
    store.data[EditorWorkspace.storeKey] = {
      'shown': WritingStreak.dayOf(notes.now()),
      'tabs': [
        {
          'panes': [left.id],
        },
      ],
      'tab': 0,
    };
    await pumpApp(tester, tags: tags);
    await tester.tap(find.widgetWithText(NoteRow, 'Left note'));
    await tester.pumpAndSettle();
    await pickPageAction(tester, 'split');
    await tester.tap(find.widgetWithText(NoteRow, 'Right note'));
    await tester.pumpAndSettle();

    final line = find.byType(NoteMetaRow).first;
    Finder onLine(String key) =>
        find.descendant(of: line, matching: find.byKey(ValueKey(key)));
    Future<void> inColumn(double width) async {
      tester.view.physicalSize = Size(width, 760);
      await tester.pumpAndSettle();
      final pane = tester.getRect(find.byType(EditorPaneFrame).first);
      final column = pane.right - (tester.getRect(line).left - pane.left);
      expect(onLine('note-edited').hitTestable(), findsOneWidget);
      for (final key in [
        'note-edited',
        'note-saved',
        'note-progress',
        'note-add-tag',
      ]) {
        final shown = onLine(key).hitTestable();
        if (shown.evaluate().isEmpty) continue;
        expect(
          tester.getRect(shown).right,
          lessThanOrEqualTo(column),
          reason: '$key at $width',
        );
      }
    }

    await inColumn(1280);
    expect(onLine('note-progress').hitTestable(), findsOneWidget);
    await inColumn(600);
  });

  testWidgets(
    "at 400, + Tag's list opens inside the window and stays put while "
    'ticking tags pushes + Tag off the line',
    (tester) async {
      notes = NotesStore(store, now: () => DateTime(2026, 11, 19, 8, 55));
      await notes.load();
      final tags = TagStore(store);
      await tags.load();
      for (var i = 0; i < 6; i++) {
        tags.create('Longer tag $i');
      }
      notes.create(body: 'Quote for the deck');
      await pumpApp(
        tester,
        size: const Size(400, 700),
        tags: tags,
        sidebarVisible: false,
      );
      final add = find.byKey(const ValueKey('note-add-tag'));
      await tester.tap(add);
      await tester.pumpAndSettle();
      final list = find.byType(TagPicker);
      final opened = tester.getRect(list);
      expect(opened.right, lessThanOrEqualTo(400));
      var ticked = 0;
      while (add.hitTestable().evaluate().isNotEmpty && ticked < 6) {
        await tester.tap(
          find.descendant(of: list, matching: find.text('Longer tag $ticked')),
        );
        ticked++;
        await tester.pumpAndSettle();
        expect(tester.getRect(list), opened);
      }
      expect(add.hitTestable(), findsNothing);
      expect(
        find.byKey(const ValueKey('tag-picker-field')).hitTestable(),
        findsOneWidget,
      );
    },
  );

  // At 400 the line had no room for its tag, yet the chip sat at the window's
  // edge, and the × it shows under the pointer fell outside it (KAP-378).
  testWidgets("at 400, a note's tags step aside where the line has no room "
      "for them, and where it has, a chip's × shows inside the window", (
    tester,
  ) async {
    notes = NotesStore(store, now: () => DateTime(2026, 11, 19, 8, 55));
    await notes.load();
    final tags = TagStore(store);
    await tags.load();
    final note = notes.create(
      body: 'Quote for the deck\n☑ One\n☐ Two\n☐ Three',
    );
    // The line no longer carries a Saved at rest and the pill is the board's
    // smaller one, so the tag is long enough to be the one that has no room
    // beside the progress.
    final quarter = tags.create('Q4 planning and budget')!;
    tags.addTag(note.id, quarter.id);
    await pumpApp(
      tester,
      size: const Size(400, 700),
      tags: tags,
      sidebarVisible: false,
    );
    final chip = find.byKey(ValueKey('tag-chip-${quarter.id}'));
    final remove = find.byKey(ValueKey('tag-chip-remove-${quarter.id}'));
    expect(find.text('1 of 3 done').hitTestable(), findsOneWidget);
    expect(chip.hitTestable(), findsNothing);

    notes.updateBody(note.id, 'Quote for the deck');
    await tester.pumpAndSettle();
    expect(chip.hitTestable(), findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(chip));
    await tester.pumpAndSettle();
    expect(remove.hitTestable(), findsOneWidget);
    expect(tester.getRect(remove).right, lessThanOrEqualTo(400));
  });

  testWidgets('picked notes dragged together promise nothing over the panes, '
      'and letting go there opens nothing', (tester) async {
    final folders = FolderStore(store);
    await folders.load();
    await pumpApp(tester, size: const Size(1400, 800), folders: folders);
    notes.create(body: 'Alpha');
    notes.create(body: 'Bravo');
    notes.create(body: 'Charlie');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NoteRow, 'Alpha'));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.widgetWithText(NoteRow, 'Bravo'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    final gesture = await tester.startGesture(
      tester.getCenter(find.widgetWithText(NoteRow, 'Bravo')),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(12, 0));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(NoteDragFeedback),
        matching: find.text('2 notes'),
      ),
      findsOneWidget,
    );
    final pane = tester.getRect(find.byType(EditorPaneFrame));
    for (final to in [pane.centerRight - const Offset(24, 0), pane.center]) {
      await gesture.moveTo(to);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      for (final promise in ['Open on the right', 'Open here', 'Swap places']) {
        expect(find.text(promise), findsNothing, reason: promise);
      }
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byType(EditorPaneFrame), findsOneWidget);
    expect(bodyInPane(tester, 0), 'Alpha');
  });

  testWidgets('dragging a note opens it beside a pane, in place, or moves it', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(1400, 800));
    final alpha = notes.create(body: 'Alpha');
    notes.create(body: 'Bravo');
    notes.create(body: 'Charlie');
    notes.create(body: 'Delta');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NoteRow, 'Alpha'));
    await tester.pumpAndSettle();

    List<String> panes() => [
      for (
        var index = 0;
        index < find.byType(EditorPaneFrame).evaluate().length;
        index++
      )
        bodyInPane(tester, index),
    ];

    Offset spot(int pane, PaneDropZone zone) {
      final rect = tester.getRect(find.byType(EditorPaneFrame).at(pane));
      return switch (zone) {
        PaneDropZone.left => rect.centerLeft + const Offset(24, 0),
        PaneDropZone.center => rect.center,
        PaneDropZone.right => rect.centerRight - const Offset(24, 0),
      };
    }

    // Drags with a mouse, and reads what the highlight promises before
    // letting go: a drop is never a guess.
    Future<void> dragTo(
      Finder from,
      Offset to, {
      required String promise,
    }) async {
      final gesture = await tester.startGesture(
        tester.getCenter(from),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(12, 0));
      await tester.pump();
      await gesture.moveTo(to);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text(promise), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text(promise), findsNothing);
    }

    // Beside a pane: a new pane, in that half of it.
    await dragTo(
      find.widgetWithText(NoteRow, 'Bravo'),
      spot(0, PaneDropZone.right),
      promise: 'Open on the right',
    );
    expect(panes(), ['Alpha', 'Bravo']);

    await dragTo(
      find.widgetWithText(NoteRow, 'Charlie'),
      spot(0, PaneDropZone.left),
      promise: 'Open on the left',
    );
    expect(panes(), ['Charlie', 'Alpha', 'Bravo']);

    // Three open leave no room beside, so an edge means the pane itself.
    await dragTo(
      find.widgetWithText(NoteRow, 'Delta'),
      spot(1, PaneDropZone.right),
      promise: 'Open here',
    );
    expect(panes(), ['Charlie', 'Delta', 'Bravo']);
    expect(notes.byId(alpha.id)?.isArchived, isFalse);

    // A pane moves by its title bar.
    await dragTo(
      find.byKey(const ValueKey('pane-title-2')),
      spot(0, PaneDropZone.left),
      promise: 'Move to the left',
    );
    expect(panes(), ['Bravo', 'Charlie', 'Delta']);

    // A note already open trades places with the one it lands on.
    await dragTo(
      find.widgetWithText(NoteRow, 'Delta'),
      spot(0, PaneDropZone.center),
      promise: 'Swap places',
    );
    expect(panes(), ['Delta', 'Charlie', 'Bravo']);
    expect(find.byType(NoteEditor), findsNWidgets(3));

    // Over its own pane a note promises nothing, and changes nothing.
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('pane-title-1'))),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    for (final promise in ['Open here', 'Swap places', 'Move here']) {
      expect(find.text(promise), findsNothing);
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(panes(), ['Delta', 'Charlie', 'Bravo']);
  });

  testWidgets('esc calls a note dragged over a pane off: its promise goes '
      'and letting go opens nothing', (tester) async {
    await pumpApp(tester, size: const Size(1400, 800));
    notes.create(body: 'Alpha');
    notes.create(body: 'Bravo');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NoteRow, 'Alpha'));
    await tester.pumpAndSettle();
    final pane = tester.getRect(find.byType(EditorPaneFrame).first);

    final gesture = await tester.startGesture(
      tester.getCenter(find.widgetWithText(NoteRow, 'Bravo')),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(12, 0));
    await tester.pump();
    await gesture.moveTo(pane.centerRight - const Offset(24, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Open on the right'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await gesture.moveBy(const Offset(-4, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Open on the right'), findsNothing);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byType(EditorPaneFrame), findsOneWidget);
    expect(bodyInPane(tester, 0), 'Alpha');
  });

  testWidgets('results have a shortcut like the notes list', (tester) async {
    await pumpApp(tester);
    notes.create(body: 'Sums\n2 + 2');
    await tester.pumpAndSettle();
    expect(prefs.resultsVisible, isTrue);
    expect(prefs.sidebarVisible, isTrue);

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
    }

    // Cmd+R hides the results at the ends of their lines and brings them
    // back; Cmd+S does the same for the list on the left. Notes autosave, so
    // the conventional save chord is free for the pane itself.
    expect(find.widgetWithText(ResultChip, '4'), findsOneWidget);
    await press(LogicalKeyboardKey.keyR);
    expect(prefs.resultsVisible, isFalse);
    expect(find.byType(ResultChip), findsNothing);

    await press(LogicalKeyboardKey.keyR);
    expect(prefs.resultsVisible, isTrue);
    expect(find.widgetWithText(ResultChip, '4'), findsOneWidget);

    await press(LogicalKeyboardKey.keyS);
    expect(prefs.sidebarVisible, isFalse);
  });

  testWidgets('the notes shortcut opens and closes the list over a narrow page', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(600, 700));
    notes.create(body: 'Narrow note');
    await tester.pumpAndSettle();

    final binding = shortcuts.bindingFor(ShortcutAction.toggleSidebar)!;
    expect(find.byType(Sidebar), findsNothing);

    await pressShortcut(tester, binding);
    expect(find.byType(Sidebar), findsOneWidget);
    // The list takes the keyboard, so nothing typed lands in the note under it.
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'sidebar-overlay');

    await pressShortcut(tester, binding);
    expect(find.byType(Sidebar), findsNothing);
    // A wide window's list is a choice of its own, and stays as it was.
    expect(prefs.sidebarVisible, isTrue);
  });

  testWidgets('the show-list tooltip includes its current shortcut', (
    tester,
  ) async {
    await pumpApp(tester, sidebarVisible: false);

    final tooltip = tester.widget<Tooltip>(
      find
          .descendant(
            of: find.byKey(const ValueKey('page-show-list')),
            matching: find.byType(Tooltip),
          )
          .first,
    );
    expect(
      tooltip.message,
      contains(shortcuts.bindingFor(ShortcutAction.toggleSidebar)!.keycapLabel),
    );
  });

  testWidgets('a phone opens Settings from S on Drawings, the bar holding '
      'no Settings of its own', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpApp(tester, size: const Size(390, 844));
    await showNotesList(tester);
    expect(find.byKey(const ValueKey('bar-settings')), findsNothing);

    await openPhoneDrawings(tester);
    final account = find.byKey(const ValueKey('phone-account'));
    expect(tester.getSize(account), const Size(44, 44));
    await tester.tap(account);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsDialog), findsOneWidget);
  });

  testWidgets('desktop Settings has room for a calm two-pane layout', (
    tester,
  ) async {
    // D13's dialog, in a window as tall as the board's.
    await pumpApp(tester, size: const Size(1100, 900));
    await openSettings(tester);

    expect(
      tester.getSize(find.byKey(const ValueKey('settings-dialog-content'))),
      const Size(940, 860),
    );
  });

  testWidgets('in a window too short for it, Settings comes up over the '
      "top of the page's New, so none of New shows above it", (tester) async {
    await pumpApp(tester, size: const Size(1100, 700));
    final dialog = find.byKey(const ValueKey('settings-dialog-content'));
    final create = find.byKey(const ValueKey('page-new'));
    expect(create, findsOneWidget);
    await openSettings(tester);

    expect(
      tester.getRect(dialog).top,
      lessThanOrEqualTo(tester.getRect(create).top),
    );
    expect(tester.getRect(dialog).height, 700 - 32);
  });

  testWidgets('note actions fade in inside a sidebar that can hold them', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(760, 520));
    notes.create(body: 'Context menu');
    await tester.pumpAndSettle();
    final note = notes.notes.single;

    await openNoteActions(tester, note.id);

    final menu = find.byKey(const ValueKey('kapy-context-menu'));
    expect(menu, findsOneWidget);
    expect(
      find.ancestor(of: menu, matching: find.byType(FadeTransition)),
      findsOneWidget,
    );
    // As wide as its longest line, so none is cut short.
    for (final line in tester.renderObjectList<RenderParagraph>(
      find.descendant(of: menu, matching: find.byType(RichText)),
    )) {
      expect(line.didExceedMaxLines, isFalse, reason: line.text.toPlainText());
    }
    final menuRect = tester.getRect(menu);
    final rowRect = tester.getRect(find.byType(Sidebar));
    expect(menuRect.left, greaterThanOrEqualTo(rowRect.left));
    expect(menuRect.right, lessThanOrEqualTo(rowRect.right));
  });

  group('search', () {
    Finder menuField() => find.byKey(const ValueKey('command-menu-field'));
    Finder menuRow(String title) =>
        find.byKey(ValueKey('command-menu-row-$title'));

    Future<void> search(WidgetTester tester, String text) async {
      await tester.enterText(menuField(), text);
      await tester.pumpAndSettle();
    }

    testWidgets('the bar opens the menu, and the list is never narrowed', (
      tester,
    ) async {
      await pumpApp(tester);
      notes.create(body: 'Groceries\nolive oil 12.50');
      notes.create(body: 'Car\ntyres 240');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('kapy-page-bar')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: menuField(),
          matching: find.byWidgetPredicate(
            (widget) => widget is EditableText && widget.focusNode.hasFocus,
          ),
        ),
        findsOneWidget,
      );
      await search(tester, 'olive');

      expect(menuRow('Groceries'), findsOneWidget);
      expect(menuRow('Car'), findsNothing);
      // The matching line explains a result whose title does not.
      expect(
        find.descendant(
          of: menuRow('Groceries'),
          matching: find.textContaining('oil 12.50', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(find.byType(NoteRow), findsNWidgets(2));

      await tester.tap(menuRow('Groceries'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('command-menu')), findsNothing);
      expect(
        tester
            .widget<NoteRow>(find.widgetWithText(NoteRow, 'Groceries'))
            .selected,
        isTrue,
      );
    });

    // Liquid Glass check, item 2: it grows out of the bar, over the page
    // left in view.
    testWidgets('it grows out of the bar: the field in its place and as '
        'wide, the results above it, and no scrim over the page', (
      tester,
    ) async {
      await pumpApp(tester, size: const Size(1280, 800));
      notes.create(body: 'Groceries\nolive oil 12.50');
      await tester.pumpAndSettle();
      final bar = tester.getRect(find.byKey(const ValueKey('kapy-page-bar')));

      await tester.tap(find.byKey(const ValueKey('kapy-page-bar')));
      await tester.pumpAndSettle();
      final glass = tester.getRect(find.byKey(const ValueKey('command-menu')));
      final field = tester.getRect(menuField());
      expect(glass.bottom, moreOrLessEquals(bar.bottom, epsilon: 0.5));
      expect(glass.left, moreOrLessEquals(bar.left, epsilon: 0.5));
      expect(glass.width, moreOrLessEquals(bar.width, epsilon: 0.5));
      expect(field.bottom, lessThanOrEqualTo(bar.bottom + 0.5));
      expect(field.top, greaterThanOrEqualTo(bar.top - 0.5));

      await search(tester, 'olive');
      expect(
        tester.getRect(menuRow('Groceries')).bottom,
        lessThanOrEqualTo(tester.getRect(menuField()).top),
      );
      expect(
        tester
            .widgetList<ModalBarrier>(find.byType(ModalBarrier))
            .map((barrier) => barrier.color),
        everyElement(anyOf(isNull, Colors.transparent)),
      );
    });

    testWidgets('a setting it finds opens Settings on that pane', (
      tester,
    ) async {
      await pumpApp(tester);
      await tester.tap(find.byKey(const ValueKey('kapy-page-bar')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'text size',
      );
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('command-menu')), findsNothing);
      expect(find.byType(SettingsDialog), findsOneWidget);
    });

    testWidgets('a setting in General\'s Advanced sheet opens that sheet', (
      tester,
    ) async {
      await pumpApp(tester);
      await tester.tap(find.byKey(const ValueKey('kapy-page-bar')));
      await tester.pumpAndSettle();
      await search(tester, 'time zone');
      await tester.tap(menuRow('Time zone'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsDialog), findsOneWidget);
      expect(find.byKey(const ValueKey('time-zone-setting')), findsOneWidget);
    });

    testWidgets('its shortcut opens it over a hidden list, and it finds '
        'nested content', (tester) async {
      await pumpApp(tester, sidebarVisible: false);
      notes.create(
        body:
            '# Launch plan\n- Website\n  - Accessibility\n    - Check contrast tokens',
      );
      notes.create(body: 'Weekend errands\n- Buy coffee');
      await tester.pumpAndSettle();

      final binding = shortcuts.bindingFor(ShortcutAction.findNotes)!;
      expect(binding.logicalKey, LogicalKeyboardKey.keyK);
      expect(binding.shift, isFalse);
      await pressShortcut(tester, binding);
      expect(find.byKey(const ValueKey('command-menu')), findsOneWidget);
      expect(prefs.sidebarVisible, isFalse);

      await search(tester, 'launch contrast');
      expect(menuRow('Launch plan'), findsOneWidget);
      expect(menuRow('Weekend errands'), findsNothing);
    });

    // F opened Search as well as its own chord did.
    testWidgets('F finds words in the open note, not in every note', (
      tester,
    ) async {
      await pumpApp(tester);
      notes.create(body: 'Camping\nPack the tent\nTent pegs');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Camping'));
      await tester.pumpAndSettle();

      await pressShortcut(
        tester,
        ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyF,
          physicalKey: PhysicalKeyboardKey.keyF,
          meta: AppPlatform.isMacOS,
          control: !AppPlatform.isMacOS,
        ),
      );
      expect(find.byKey(const ValueKey('command-menu')), findsNothing);
      expect(find.byKey(const ValueKey('note-find-bar')), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('note-find-field')),
        'tent',
      );
      await tester.pumpAndSettle();
      expect(find.text('1 of 2'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('note-find-bar')), findsNothing);
    });

    testWidgets('the words become a note, or a search Archive keeps', (
      tester,
    ) async {
      await pumpApp(tester);
      notes.archive(notes.create(body: 'Old Sintra plan').id);
      notes.create(body: 'Something else');
      await tester.pumpAndSettle();

      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.findNotes)!,
      );
      await search(tester, 'sintra');
      await tester.tap(menuRow('1 more in Archive'));
      await tester.pumpAndSettle();

      expect(spaceTitle(tester), 'Archive');
      expect(
        tester
            .widgetList<NoteRow>(find.byType(NoteRow))
            .map((row) => row.note.title),
        ['Old Sintra plan'],
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('sidebar-query')),
          matching: find.text('sintra'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sidebar-query')), findsNothing);
      expect(find.byType(NoteRow), findsNWidgets(1));

      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.findNotes)!,
      );
      await search(tester, 'Call the garage');
      await tester.tap(menuRow('New note: Call the garage'));
      await tester.pumpAndSettle();
      expect(notes.notes.first.body, 'Call the garage');
      expect(notes.notes.first.isArchived, isFalse);
    });

    Future<Finder> openNoteField(WidgetTester tester) async {
      notes.create(body: 'Read the tram timetable');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Read the tram timetable'));
      await tester.pumpAndSettle();
      final editor = find.descendant(
        of: find.byType(NoteEditor),
        matching: noteField,
      );
      await tester.tap(editor);
      await tester.pumpAndSettle();
      return editor;
    }

    testWidgets('K opens Search with words selected or none, and Shift and K '
        'links the words selected', (tester) async {
      await pumpApp(tester);
      final editor = await openNoteField(tester);
      final key = shortcuts.bindingFor(ShortcutAction.findNotes)!;
      final link = shortcuts.bindingFor(ShortcutAction.formatLink)!;
      expect(link.logicalKey, LogicalKeyboardKey.keyK);
      expect(link.shift, isTrue);
      expect(key.shift, isFalse);
      final menu = find.byKey(const ValueKey('command-menu'));
      final field = find.byKey(const ValueKey('selection-link-field'));

      for (final selection in const [
        TextSelection(baseOffset: 9, extentOffset: 23),
        TextSelection.collapsed(offset: 4),
      ]) {
        tester.widget<NoteField>(editor).controller.selection = selection;
        await tester.pump();
        await pressShortcut(tester, key);
        expect(menu, findsOneWidget, reason: '$selection');
        expect(field, findsNothing, reason: '$selection');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }

      tester.widget<NoteField>(editor).controller.selection =
          const TextSelection(baseOffset: 9, extentOffset: 23);
      await tester.pump();
      await pressShortcut(tester, link);
      expect(menu, findsNothing);
      expect(field, findsOneWidget);
    });

    testWidgets("K opens Search from a new note, whose title the caret "
        'selects as it lands', (tester) async {
      await pumpApp(tester);
      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.newNote)!,
      );
      await tester.pumpAndSettle();
      final editor = find.descendant(
        of: find.byType(NoteEditor),
        matching: noteField,
      );
      final controller = tester.widget<NoteField>(editor).controller;
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: Note.untitled.length,
      );
      await tester.pump();

      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.findNotes)!,
      );
      expect(find.byKey(const ValueKey('command-menu')), findsOneWidget);
      expect(find.byKey(const ValueKey('selection-link-field')), findsNothing);
    });

    testWidgets('K opens Search from the list, a note, Tasks, Drawings and '
        'Shared', (tester) async {
      await pumpApp(tester);
      final key = shortcuts.bindingFor(ShortcutAction.findNotes)!;
      final menu = find.byKey(const ValueKey('command-menu'));

      Future<void> opens(String reason) async {
        await pressShortcut(tester, key);
        expect(menu, findsOneWidget, reason: reason);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(menu, findsNothing, reason: reason);
      }

      await opens('the list');
      await openNoteField(tester);
      await opens('a note');
      for (final space in ['tasks', 'drawings', 'shared']) {
        final rail = find.byKey(ValueKey('rail-$space'));
        if (rail.evaluate().isEmpty) continue;
        await tester.tap(rail);
        await tester.pumpAndSettle();
        await opens(space);
      }
    });

    testWidgets('Shift and F still opens Search, with or without words '
        'selected', (tester) async {
      await pumpApp(tester);
      final editor = await openNoteField(tester);
      final alias = shortcuts.findNotesAlias!;
      expect(alias, ShortcutPrefs.searchAlias);
      expect(alias.logicalKey, LogicalKeyboardKey.keyF);
      expect(alias.shift, isTrue);

      await pressShortcut(tester, alias);
      expect(find.byKey(const ValueKey('command-menu')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      tester.widget<NoteField>(editor).controller.selection =
          const TextSelection(baseOffset: 9, extentOffset: 23);
      await tester.pump();
      await pressShortcut(tester, alias);
      expect(find.byKey(const ValueKey('command-menu')), findsOneWidget);
    });

    testWidgets("a Search key of someone's own leaves K and Shift and F "
        'free', (tester) async {
      final own = ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyU,
        physicalKey: PhysicalKeyboardKey.keyU,
        meta: AppPlatform.isMacOS,
        control: !AppPlatform.isMacOS,
        shift: true,
      );
      shortcuts.update(ShortcutAction.findNotes, own);
      await pumpApp(tester);
      final editor = await openNoteField(tester);
      final menu = find.byKey(const ValueKey('command-menu'));
      final link = shortcuts.bindingFor(ShortcutAction.formatLink)!;

      await pressShortcut(tester, link);
      expect(menu, findsNothing);
      await pressShortcut(tester, ShortcutPrefs.searchAlias);
      expect(menu, findsNothing);

      await pressShortcut(tester, own);
      expect(menu, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      tester.widget<NoteField>(editor).controller.selection =
          const TextSelection(baseOffset: 9, extentOffset: 23);
      await tester.pump();
      await pressShortcut(tester, link);
      expect(
        find.byKey(const ValueKey('selection-link-field')),
        findsOneWidget,
      );
    });

    testWidgets('New drawing and the Go to keys work from anywhere', (
      tester,
    ) async {
      await pumpApp(tester);
      notes.create(body: 'Plain note');
      await tester.pumpAndSettle();

      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.newDrawing)!,
      );
      expect(notes.notes.first.isDrawing, isTrue);
      expect(spaceTitle(tester), 'Drawings');

      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.showArchive)!,
      );
      expect(spaceTitle(tester), 'Archive');
      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.showNotes)!,
      );
      expect(spaceTitle(tester), 'My notes');
    });
  });

  testWidgets('the list over a narrow page is the list beside a wide one', (
    tester,
  ) async {
    await notes.load();
    notes.create(body: 'Something written');
    await pumpApp(tester, size: const Size(600, 760));
    await showNotesList(tester);

    final rail = tester.getRect(find.byType(SpacesRail));
    final sidebar = tester.getRect(find.byType(Sidebar));
    final bar = tester.getRect(find.byType(SidebarWindowBar));

    expect(sidebar.left, rail.right);
    expect(sidebar.width, LayoutPrefs.defaultSidebarWidth);
    expect(bar.top, sidebar.top);
    expect(find.byKey(const ValueKey('sidebar-search-field')), findsNothing);
    // New note leads the window's row, as it does beside the page, and
    // the list's bar has none of its own.
    expect(find.byKey(const ValueKey('sidebar-new-note')), findsNothing);
    expect(find.byKey(const ValueKey('page-new')), findsOneWidget);
  });

  testWidgets("the bar at the page's foot prints Search's chord at its end, "
      'plain Geist in T3, and the list has no field of its own', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(find.byKey(const ValueKey('sidebar-search-box')), findsNothing);
    final binding = shortcuts.bindingFor(ShortcutAction.findNotes)!;
    final bar = tester.getRect(find.byKey(const ValueKey('kapy-page-bar')));
    final keycap = find.byKey(const ValueKey('kapy-page-bar-keycap'));
    expect(tester.widget<Keycap>(keycap).label, binding.keycapLabel);
    expect(tester.widget<Keycap>(keycap).plain, isTrue);
    final hint = find.descendant(
      of: keycap,
      matching: find.text(binding.keycapLabel),
    );
    final style = tester.widget<Text>(hint).style!;
    final palette = tester.element(keycap).palette;
    expect(style.fontFamily, AppFonts.ui);
    expect(style.color, palette.textTertiary);
    expect(bar.right - tester.getRect(keycap).right, lessThanOrEqualTo(16));
    expect(tester.getCenter(keycap).dy, closeTo(bar.center.dy, 1));
    expect(
      tester.getRect(find.text('Search notes, tasks and events')).width,
      greaterThan(40),
    );
  });

  group('drawings', () {
    Finder plus() => find.byKey(listNewKey());
    Finder modeSwitch() => find.byKey(const ValueKey('note-mode-switch'));
    List<String> titles(WidgetTester tester) => [
      for (final row in tester.widgetList<NoteRow>(find.byType(NoteRow)))
        row.note.title,
    ];

    testWidgets('the bar over a new note holds no Write | Draw, and keeps '
        'Share and More on it, at every desktop width', (tester) async {
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final bar = find.byKey(const ValueKey('page-toolbar'));
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        for (final listShown in [true, false]) {
          await pumpApp(tester, sidebarVisible: listShown);
          if (listShown) {
            await tester.tap(find.byKey(listNewKey()));
            await tester.pumpAndSettle();
          } else {
            await pressShortcut(
              tester,
              shortcuts.bindingFor(ShortcutAction.newNote)!,
            );
          }
          for (
            var width = LayoutPrefs.minimumWindowSize.width;
            width <= 1400;
            width += 20
          ) {
            tester.view.physicalSize = Size(width, 720);
            await tester.pumpAndSettle();
            final reason =
                '${platform.name}, ${width.round()} wide, list '
                '${listShown ? 'shown' : 'hidden'}';
            expect(modeSwitch(), findsNothing, reason: reason);
            for (final key in ['page-more']) {
              final control = tester.getRect(find.byKey(ValueKey(key)));
              expect(
                tester.getRect(bar).intersect(control),
                control,
                reason: '$key, $reason',
              );
            }
          }
        }
      }
    });

    testWidgets("Drawings' + names New drawing and its chord on hover, as "
        "My notes' + names New note, and neither prints a keycap", (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpApp(tester);
      final chord = shortcuts.hintFor(ShortcutAction.newNote)!;
      // The + leading the window's row, as on every computer.
      expect(
        tester.widget<CapsuleButton>(plus()).tooltip,
        SidebarWindowBar.newTooltip('note', chord),
      );

      await tester.tap(find.byKey(const ValueKey('rail-drawings')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CapsuleButton>(plus()).tooltip,
        SidebarWindowBar.newTooltip('drawing', chord),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('page-toolbar')),
          matching: find.text(chord.keycapLabel),
        ),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('sidebar-search-field')), findsNothing);
      expect(
        find.byKey(const ValueKey('kapy-page-bar')),
        findsNothing,
        reason: "the canvas keeps its foot free",
      );
    });

    testWidgets('an open drawing\'s header reads Drawings › its title, and '
        'its title follows the writing font as a note\'s does', (tester) async {
      final drawing = notes.create(drawing: true);
      notes.updateDrawing(drawing.id, NoteDrawing.empty, title: 'Shelf plan');
      await pumpApp(tester);
      await tester.tap(find.byKey(const ValueKey('rail-drawings')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Shelf plan').first);
      await tester.pumpAndSettle();

      final path = find.byKey(const ValueKey('page-path'));
      for (final text in ['Drawings', 'Shelf plan']) {
        expect(
          find.descendant(of: path, matching: find.text(text)),
          findsOneWidget,
          reason: text,
        );
      }
      TextStyle title() => tester
          .widget<TextField>(find.byKey(const ValueKey('drawing-title')))
          .style!;
      expect(title().fontFamily, AppFonts.ui);
      expect(title().fontWeight, EditorMetrics.titleWeight);

      prefs.writingFont = WritingFont.handwritten;
      await tester.pumpAndSettle();
      expect(title().fontFamily, WritingFont.handwritten.fontFamily);
      expect(title().fontWeight, EditorMetrics.titleWeight);
    });

    testWidgets('a new note has no Write | Draw, and New in Drawings starts a '
        'drawing', (tester) async {
      await pumpApp(tester);
      await tester.tap(plus());
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsOneWidget);
      expect(modeSwitch(), findsNothing);

      await tester.tap(find.byKey(const ValueKey('rail-drawings')));
      await tester.pumpAndSettle();
      await tester.tap(plus());
      await tester.pumpAndSettle();
      expect(notes.notes.first.isDrawing, isTrue);
      expect(find.byType(DrawingCanvas), findsOneWidget);
      expect(modeSwitch(), findsNothing);
    });

    testWidgets('a new note on a phone has no Write | Draw over it', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpApp(tester, size: const Size(420, 800));
      await tester.pumpAndSettle();
      expect(notes.notes.single.isEmpty, isTrue);
      expect(find.byType(NoteEditor), findsOneWidget);
      expect(modeSwitch(), findsNothing);
    });

    testWidgets('Notes lists and counts notes, and Drawings drawings, in the '
        'archive too', (tester) async {
      await notes.load();
      final at = DateTime(2026, 11, 16, 9);
      notes.importNotes([
        Note(id: 'plain', body: 'Groceries', createdAt: at, updatedAt: at),
        Note(
          id: 'sketch',
          body: 'Floor plan',
          drawing: NoteDrawing.empty,
          createdAt: at,
          updatedAt: at,
        ),
        Note(
          id: 'old-plain',
          body: 'Old list',
          createdAt: at,
          updatedAt: at,
          archivedAt: at,
        ),
        Note(
          id: 'old-sketch',
          body: 'Old plan',
          drawing: NoteDrawing.empty,
          createdAt: at,
          updatedAt: at,
          archivedAt: at,
        ),
      ]);
      await pumpApp(tester);
      Future<void> showArchive() async {
        await tester.tap(find.byKey(const ValueKey('notes-view')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('notes-filter-archive')));
        await tester.pumpAndSettle();
      }

      await openEarlierCards(tester);
      expect(titles(tester), ['Groceries']);
      expect(spaceCount(tester), '1');
      await showArchive();
      await openEarlierCards(tester);
      expect(titles(tester), ['Old list']);

      await tester.tap(find.byKey(const ValueKey('rail-drawings')));
      await tester.pumpAndSettle();
      await openEarlierCards(tester);
      expect(titles(tester), ['Floor plan']);
      expect(spaceCount(tester), '1');
      await showArchive();
      expect(titles(tester), ['Old plan']);
    });

    testWidgets('search finds drawings beside notes, and opens each where it '
        'lives', (tester) async {
      await notes.load();
      final at = DateTime(2026, 11, 16, 9);
      notes.importNotes([
        Note(
          id: 'plain',
          body: 'Garden tools\nrake and twine',
          createdAt: at,
          updatedAt: at,
        ),
        Note(
          id: 'sketch',
          body: 'Garden plan',
          drawing: NoteDrawing.empty,
          createdAt: at,
          updatedAt: at,
        ),
      ]);
      await pumpApp(tester);
      Finder row(String title) =>
          find.byKey(ValueKey('command-menu-row-$title'));
      Future<void> search(String text) async {
        await tester.tap(find.byKey(const ValueKey('kapy-page-bar')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('command-menu-field')),
          text,
        );
        await tester.pumpAndSettle();
      }

      await openEarlierCards(tester);
      expect(titles(tester), ['Garden tools']);
      await search('Garden');
      expect(row('Garden tools'), findsOneWidget);
      expect(row('Garden plan'), findsOneWidget);
      await tester.tap(row('Garden plan'));
      await tester.pumpAndSettle();
      expect(spaceTitle(tester), 'Drawings');
      expect(titles(tester), ['Garden plan']);
      expect(find.byType(DrawingCanvas), findsOneWidget);
      expect(
        find.byKey(const ValueKey('kapy-page-bar')),
        findsNothing,
        reason: 'Drawings keeps its foot free',
      );

      // Drawings alone are a pill away in the menu ⌘K opens.
      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.findNotes)!,
      );
      await tester.tap(find.byKey(const ValueKey('command-scope-drawings')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'Garden',
      );
      await tester.pumpAndSettle();
      expect(row('Garden plan'), findsOneWidget);
      expect(row('Garden tools'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(NoteRow, 'Garden plan'));
      await tester.pumpAndSettle();
      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.findNotes)!,
      );
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'Garden',
      );
      await tester.pumpAndSettle();
      await tester.tap(row('Garden tools'));
      await tester.pumpAndSettle();
      expect(spaceTitle(tester), 'My notes');
      expect(titles(tester), ['Garden tools']);
      expect(find.byType(DrawingCanvas), findsNothing);
      expect(openNoteBody(tester), 'Garden tools\nrake and twine');
    });

    testWidgets('a phone keeps Drawings open as the keyboard comes up and the '
        'phone turns', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data['notes.v1'] = [
        {
          'id': 'plain',
          'body': 'Groceries',
          'createdAt': 1000,
          'updatedAt': 1000,
        },
        {
          'id': 'sketch',
          'body': 'Floor plan',
          'createdAt': 2000,
          'updatedAt': 2000,
          'drawing': {'elements': <Object?>[]},
        },
      ];
      await pumpApp(tester, size: const Size(420, 800));
      await showNotesList(tester);
      Future<Set<String>> listed() async => titles(tester).toSet();

      // Drawings live in Drawings, as they do on a window.
      await tester.tap(find.byKey(const ValueKey('bar-notes')));
      await tester.pumpAndSettle();
      await openEarlierCards(tester);
      expect(await listed(), {'Groceries'});
      await openPhoneDrawings(tester);
      expect(await listed(), {'Floor plan'});
      expect(
        find.descendant(
          of: find.byType(Sidebar),
          matching: find.text('Drawings'),
        ),
        findsOneWidget,
      );

      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();
      expect(await listed(), {'Floor plan'});

      tester.view.viewInsets = FakeViewPadding.zero;
      tester.view.physicalSize = const Size(800, 420);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(420, 800);
      await tester.pumpAndSettle();
      expect(await listed(), {'Floor plan'});
    });

    testWidgets('a drawing that a sync race left words beside is in Notes for '
        'them, and on the canvas in Drawings', (tester) async {
      await notes.load();
      final at = DateTime(2026, 11, 16, 9);
      notes.importNotes([
        Note(
          id: 'both',
          body: 'Garden\nTomatoes by the shed',
          drawing: NoteDrawing.empty,
          createdAt: at,
          updatedAt: at,
        ),
      ]);
      await pumpApp(tester);
      await openEarlierCards(tester);
      expect(titles(tester), ['Garden']);
      await tester.tap(find.widgetWithText(NoteRow, 'Garden'));
      await tester.pumpAndSettle();
      expect(find.byType(DrawingCanvas), findsNothing);
      expect(openNoteBody(tester), 'Garden\nTomatoes by the shed');

      await tester.tap(find.byKey(const ValueKey('rail-drawings')));
      await tester.pumpAndSettle();
      await openEarlierCards(tester);
      expect(titles(tester), ['Garden']);
      await tester.tap(find.widgetWithText(NoteRow, 'Garden'));
      await tester.pumpAndSettle();
      expect(find.byType(DrawingCanvas), findsOneWidget);
    });

    testWidgets('a drawing that a sync race left words beside counts under '
        'its tag in Notes, which lists it', (tester) async {
      final tags = TagStore(store);
      await tags.load();
      await notes.load();
      final at = DateTime(2026, 11, 16, 9);
      notes.importNotes([
        Note(id: 'plain', body: 'Seeds\nbasil', createdAt: at, updatedAt: at),
        Note(
          id: 'both',
          body: 'Garden\nTomatoes by the shed',
          drawing: NoteDrawing.empty,
          createdAt: at,
          updatedAt: at,
        ),
      ]);
      final garden = tags.create('Garden')!;
      tags.addTag('both', garden.id);
      await pumpApp(tester, tags: tags);
      expect(spaceTitle(tester), 'My notes');
      await openEarlierCards(tester);
      expect(titles(tester), unorderedEquals(['Seeds', 'Garden']));

      await tester.tap(find.byKey(const ValueKey('notes-view')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notes-filter-tags')));
      await tester.pumpAndSettle();
      final count = find.descendant(
        of: find.byKey(ValueKey('tag-filter-${garden.id}')),
        matching: find.byType(Text),
      );
      expect(tester.widget<Text>(count.last).data, '1');
    });

    testWidgets('a stroke across a drawing on a phone stays a stroke', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data['notes.v1'] = [
        {
          'id': 'phone-drawing',
          'body': 'Sketch',
          'createdAt': 1000,
          'updatedAt': 1000,
          'drawing': {'elements': <Object?>[]},
        },
      ];
      await pumpApp(tester, size: const Size(420, 800));
      for (final key in [
        'note-back',
        'sidebar-menu',
        'sidebar-place-drawings',
      ]) {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.widgetWithText(NoteRow, 'Sketch'));
      await tester.pumpAndSettle();
      expect(find.byType(DrawingCanvas), findsOneWidget);

      // Long and sideways: the shape of a page swipe, which opened the notes
      // drawer or made a new note instead of leaving the line drawn.
      final surface = tester.getRect(
        find.byKey(const ValueKey('drawing-surface')),
      );
      await tester.dragFrom(
        surface.center - const Offset(120, 0),
        const Offset(240, 0),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NoteRow), findsNothing);
      expect(notes.notes, hasLength(1));
      expect(notes.byId('phone-drawing')!.drawing!.elements, hasLength(1));
    });

    test('restoring an archive over a drawing keeps the canvas', () async {
      await notes.load();
      final note = notes.create(drawing: true);
      notes.updateDrawing(
        note.id,
        NoteDrawing([
          DrawElement(
            id: 'r',
            kind: DrawKind.rect,
            points: const [0, 0, 40, 30],
            z: 0,
          ),
        ]),
      );
      // An archive holds no drawings yet: the note comes back as its title.
      final restored = notes
          .byId(note.id)!
          .copyWith(drawing: null, body: 'Plan');
      notes.importNotes([restored]);
      expect(notes.byId(note.id)!.drawing!.elements, hasLength(1));
      expect(notes.byId(note.id)!.body, 'Plan');
    });

    testWidgets('strokes and a title are saved to the note', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byKey(const ValueKey('rail-drawings')));
      await tester.pumpAndSettle();
      await tester.tap(plus());
      await tester.pumpAndSettle();
      final id = notes.notes.first.id;

      final surface = tester.getRect(
        find.byKey(const ValueKey('drawing-surface')),
      );
      final gesture = await tester.startGesture(
        surface.center,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(40, 30));
      await gesture.moveBy(const Offset(40, -10));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(notes.byId(id)!.drawing!.elements, hasLength(1));

      await tester.enterText(
        find.byKey(const ValueKey('drawing-title')),
        'Garden plan',
      );
      await tester.pumpAndSettle();
      expect(notes.byId(id)!.title, 'Garden plan');
      expect(notes.byId(id)!.drawing!.elements, hasLength(1));
    });
  });

  /// Opens the keyboard on a note of thirty lines, with the caret at its end
  /// and the note scrolled to the row being typed.
  Future<void> typeAtTheEnd(WidgetTester tester, double keyboard) async {
    await tester.tapAt(
      tester.getRect(noteField).topLeft + const Offset(40, 12),
    );
    await tester.pump();
    final text = [
      for (var line = 1; line <= 30; line++) 'line $line',
    ].join('\n');
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
    );
    await tester.pumpAndSettle();
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
    await tester.pumpAndSettle();
  }

  for (final (platform, size) in const [
    (TargetPlatform.iOS, Size(320, 568)),
    (TargetPlatform.iOS, Size(375, 667)),
    (TargetPlatform.iOS, Size(430, 932)),
    (TargetPlatform.android, Size(412, 915)),
  ]) {
    for (final scale in [1.0, 3.1]) {
      void usePhone() {
        AppPlatform.debugTargetPlatformOverride = platform;
        AppPlatform.debugAppleVersionOverride = 26;
        addTearDown(() {
          AppPlatform.debugTargetPlatformOverride = null;
          AppPlatform.debugAppleVersionOverride = null;
        });
      }

      testWidgets('The last line clears the floating format bar at $size, '
          '$scale×', (tester) async {
        usePhone();
        await pumpApp(
          tester,
          size: size,
          textScaler: TextScaler.linear(scale),
          sidebarVisible: false,
        );
        final keyboard = size.height < 700 ? 216.0 : 320.0;
        await typeAtTheEnd(tester, keyboard);
        final driver = NoteDriver(tester);
        final caret = driver
            .caretRect(driver.value.selection.extent)
            .shift(driver.toGlobal(Offset.zero));
        final bar = tester.getRect(
          find.byKey(const ValueKey('phone-format-bar')),
        );
        expect(
          bar,
          Rect.fromLTWH(10, size.height - keyboard - 50, size.width - 20, 44),
        );
        expect(caret.bottom, lessThanOrEqualTo(bar.top));
        expect(
          caret.top,
          greaterThanOrEqualTo(tester.getTopLeft(noteField).dy),
        );
      });

      testWidgets('Notes paint to the edge behind both bar heights and the '
          'last row clears the full bar at $size, $scale×', (tester) async {
        usePhone();
        final now = DateTime.now();
        store.data['notes.v1'] = [
          for (var i = 0; i < 40; i++)
            {
              'id': 'edge-$i',
              'body': 'Weekend walk $i',
              'createdAt': now
                  .subtract(Duration(minutes: i))
                  .millisecondsSinceEpoch,
              'updatedAt': now
                  .subtract(Duration(minutes: i))
                  .millisecondsSinceEpoch,
            },
        ];
        await pumpApp(tester, size: size, textScaler: TextScaler.linear(scale));
        await showNotesList(tester);
        final edge = find.byType(PhoneBarEdge);
        final ask = find.byKey(const ValueKey('kapy-ask-bar'));
        final list = Scrollable.of(
          tester.element(find.byType(NoteRow).first),
        ).position;
        final title = find.text('Weekend walk 16', findRichText: true);
        final last = find.byKey(const ValueKey('edge-39'));
        Future<void> checkInk() async {
          expect(tester.getTopLeft(edge).dy, tester.getTopLeft(ask).dy - 16);
          final y = size.height - 10;
          list.jumpTo(list.pixels + tester.getCenter(title.first).dy - y);
          await tester.pumpAndSettle();
          expect(tester.getCenter(title.first).dy, closeTo(y, 1));
          final ink = await tester.runAsync(() async {
            final layer =
                tester.binding.renderViews.first.debugLayer! as OffsetLayer;
            final image = await layer.toImage(
              Rect.fromLTWH(44, y - 6, 180, 12),
            );
            final pixels = (await image.toByteData())!;
            image.dispose();
            var darkest = 255;
            var lightest = 0;
            for (var i = 0; i < pixels.lengthInBytes; i += 4) {
              final red = pixels.getUint8(i);
              if (red < darkest) darkest = red;
              if (red > lightest) lightest = red;
            }
            return lightest - darkest;
          });
          expect(ink, greaterThan(20));
          expect(ink, lessThan(50));
        }

        await tester.dragFrom(size.center(Offset.zero), const Offset(0, -200));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          title,
          180,
          scrollable: find
              .ancestor(
                of: find.byType(NoteRow).first,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(tester.getSize(edge).height, 90);
        await checkInk();
        await tester.tap(find.byKey(const ValueKey('phone-bar-shrunk')));
        await tester.pumpAndSettle();
        expect(tester.getSize(edge).height, 158);
        await checkInk();
        list.jumpTo(list.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(
          tester.getBottomLeft(last).dy,
          lessThanOrEqualTo(tester.getTopLeft(ask).dy - 16),
        );
      });
    }
  }

  group('Tasks keys', () {
    Future<void> pumpWithPair(WidgetTester tester) async {
      await notes.load();
      notes.create(
        body:
            'Lisbon trip\n☐ Ask Ana which Sintra palace to skip\n'
            '☐ Renew passport before the trip\n☐ Book the Sintra train tickets',
      );
      notes.create(body: 'Quote for the deck\n☐ Book the room');
      final tasks = TaskLibrary(
        notes: notes,
        store: store,
        storage: MemoryDocStorage(),
      );
      await tasks.load();
      await tasks.reconcileNow();
      await pumpApp(tester, tasks: tasks);
    }

    Future<void> press(WidgetTester tester, ShortcutAction action) async {
      final binding = shortcuts.bindingFor(action)!;
      final held = [
        if (binding.meta) LogicalKeyboardKey.metaLeft,
        if (binding.control) LogicalKeyboardKey.controlLeft,
        if (binding.alt) LogicalKeyboardKey.altLeft,
        if (binding.shift) LogicalKeyboardKey.shiftLeft,
      ];
      for (final key in held) {
        await tester.sendKeyDownEvent(key);
      }
      await tester.sendKeyEvent(binding.logicalKey);
      for (final key in held.reversed) {
        await tester.sendKeyUpEvent(key);
      }
      await tester.pumpAndSettle();
    }

    // No note is in front of you on Tasks, so F finds a task there
    // (KAP-1090), while the page's other keys still answer.
    testWidgets('F opens Find a task on Tasks, not a note\'s find bar', (
      tester,
    ) async {
      await pumpWithPair(tester);
      await tester.tap(find.byKey(const ValueKey('rail-tasks')));
      await tester.pumpAndSettle();

      final modifier = AppPlatform.isMacOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      final handled = await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
      expect(handled, isTrue);
      expect(find.byKey(const ValueKey('tasks-find-field')), findsOneWidget);
      expect(find.byKey(const ValueKey('note-find-bar')), findsNothing);
      expect(find.byKey(const ValueKey('command-menu')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tasks-find-field')), findsNothing);

      await press(tester, ShortcutAction.findNotes);
      expect(find.byKey(const ValueKey('command-menu')), findsOneWidget);
    });

    testWidgets("esc on Which is more important? changes no task; ↵ still "
        'starts your pick so far', (tester) async {
      await tester.runAsync(TaskFolds.open);
      await pumpWithPair(tester);
      await tester.tap(find.byKey(const ValueKey('rail-tasks')));
      await tester.pumpAndSettle();
      final gotIt = find.byKey(const ValueKey('tasks-got-it'));
      if (gotIt.evaluate().isNotEmpty) {
        await tester.tap(gotIt);
        await tester.pumpAndSettle();
      }
      final pair = find.byKey(const ValueKey('tasks-pair'));
      final doNow = find.byKey(const ValueKey('tasks-do-now'));
      expect(pair, findsOneWidget);
      final bodies = [for (final note in notes.allNotes) note.body];

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(pair, findsOneWidget);
      expect(doNow, findsNothing);
      expect([for (final note in notes.allNotes) note.body], bodies);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(doNow, findsOneWidget, reason: '↵ is Stop choosing\'s key');
      await tester.pump(const Duration(seconds: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('once How Tasks works is put away, the pair still says what '
        'picking does', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.runAsync(TaskFolds.open);
      await pumpWithPair(tester);
      await tester.tap(find.byKey(const ValueKey('rail-tasks')));
      await tester.pumpAndSettle();
      final gotIt = find.byKey(const ValueKey('tasks-got-it'));
      if (gotIt.evaluate().isNotEmpty) {
        await tester.tap(gotIt);
        await tester.pumpAndSettle();
      }
      expect(gotIt, findsNothing);
      const line =
          'Tasks shows two at a time. Pick the more important one. The most '
          'important becomes Do now.';
      expect(find.text('Which is more important?'), findsOneWidget);
      expect(find.text(line), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    Future<void> pumpWithWaiting(WidgetTester tester, {Size? size}) async {
      await notes.load();
      notes.create(body: 'Errands\n☐ Pay the rent\n☐ Call the bank');
      final renewal = notes.create(
        body: 'Renewal notes\n☐ Renew the domain\n☐ Renew the van',
      );
      final days = NoteDayStore(store);
      await days.load();
      final now = notes.now();
      days.setDay(renewal.id, DateTime(now.year, now.month, now.day + 3));
      final tasks = TaskLibrary(
        notes: notes,
        store: store,
        storage: MemoryDocStorage(),
      );
      await tasks.load();
      await tasks.reconcileNow();
      await pumpApp(
        tester,
        size: size ?? const Size(1100, 760),
        tasks: tasks,
        days: days,
      );
    }

    testWidgets("a window's Tasks counts leave out tasks whose note waits: "
        "the bar's open count and Today in the sidebar", (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpWithWaiting(tester);
      await tester.tap(find.byKey(const ValueKey('rail-tasks')));
      await tester.pumpAndSettle();

      final bar = tester.widget<SidebarWindowBar>(
        find.descendant(
          of: find.byType(TasksSidebar),
          matching: find.byType(SidebarWindowBar),
        ),
      );
      expect(bar.count, 2);
      expect(
        [
          for (final text in tester.widgetList<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('tasks-filter-all')),
              matching: find.byType(Text),
            ),
          ))
            text.data,
        ].join(' '),
        'Today 2',
      );
    });

    testWidgets("a phone's header counts Tasks without the tasks whose note "
        'waits', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpWithWaiting(tester, size: const Size(393, 852));
      await showNotesList(tester);
      await tester.tap(find.byKey(const ValueKey('bar-tasks')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<PhoneHomeHeader>(find.byType(PhoneHomeHeader)).tasksCount,
        2,
      );
    });

    for (final (platform, ios) in const [
      (TargetPlatform.iOS, 26),
      (TargetPlatform.android, null),
    ]) {
      testWidgets("on ${platform.name} Notes and Tasks run behind the bar "
          "to the bottom edge", (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        AppPlatform.debugAppleVersionOverride = ios;
        addTearDown(() {
          AppPlatform.debugTargetPlatformOverride = null;
          AppPlatform.debugAppleVersionOverride = null;
        });
        await pumpWithWaiting(tester, size: const Size(393, 852));
        await showNotesList(tester);
        // The ask bar sits over the tabs at rest (KAP-1000): the bar's top
        // is its top.
        final barTop = tester
            .getTopLeft(find.byKey(const ValueKey('kapy-ask-bar')))
            .dy;
        final words = find.byKey(const ValueKey('kapy-ask-bar-words'));
        final palette = tester.element(words).palette;
        expect(
          tester.widget<Text>(words).style!.color,
          ios == 26 ? palette.textSecondary : palette.textTertiary,
        );
        Finder listIn(Type page) => find
            .descendant(
              of: find.byType(page),
              matching: find.byType(Scrollable),
            )
            .hitTestable()
            .first;
        double footOf(Finder list) => tester.getBottomLeft(list).dy;
        final edge = find.byType(PhoneBarEdge);
        expect(tester.getTopLeft(edge).dy, barTop - 16);
        expect(tester.getBottomLeft(edge).dy, 852);

        final notes = listIn(Sidebar);
        expect(footOf(notes), 852);

        await tester.tap(find.byKey(const ValueKey('bar-tasks')));
        await tester.pumpAndSettle();
        final tasks = listIn(TasksScreen);
        expect(
          tester.widget<Scrollable>(tasks).axisDirection,
          AxisDirection.down,
        );
        expect(footOf(tasks), 852);
        expect(tester.getTopLeft(edge).dy, barTop - 16);
      });
    }

    /// Tasks open on [today] with a pick kept, so Choose again shows beside
    /// the count.
    Future<void> pumpTasksChoosing(
      WidgetTester tester, {
      required double scale,
      Size size = const Size(1100, 760),
      DateTime? today,
      List<String> errands = const [],
    }) async {
      final now = today ?? DateTime(2026, 12, 1, 12);
      notes = NotesStore(store, now: () => now);
      await notes.load();
      notes.create(
        body:
            'Lisbon trip\n☐ Ask Ana which Sintra palace to skip\n'
            '☐ Renew passport before the trip\n☐ Book the Sintra train '
            'tickets\n☐ Pack the adapters\n☐ Print the boarding passes',
      );
      notes.create(body: 'Quote for the deck\n☐ Book the room');
      if (errands.isNotEmpty) {
        notes.create(body: 'Errands\n${errands.map((e) => '☐ $e').join('\n')}');
      }
      final tasks = TaskLibrary(
        notes: notes,
        store: store,
        storage: MemoryDocStorage(),
      );
      await tasks.load();
      await tasks.reconcileNow();
      await pumpApp(
        tester,
        size: size,
        tasks: tasks,
        textScaler: TextScaler.linear(scale),
      );
      await tester.tap(find.byKey(const ValueKey('rail-tasks')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tasks-pair-right')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tasks-choose-again')), findsOneWidget);
    }

    const count = ValueKey('tasks-done-today');
    const chooseAgain = ValueKey('tasks-choose-again');

    /// What the count says, or "gone", after checking that it, and with
    /// [withChooseAgain] Choose again too, lies whole inside the room the
    /// toolbar gives the row's right end.
    String countShown(WidgetTester tester, {bool withChooseAgain = true}) {
      final room = tester.getRect(
        find.ancestor(
          of: find.byKey(chooseAgain),
          matching: find.byType(FirstFit),
        ),
      );
      final width = tester.view.physicalSize.width;
      if (withChooseAgain) {
        expect(
          tester.getRect(find.byKey(chooseAgain)).left,
          greaterThanOrEqualTo(room.left - 0.5),
          reason: 'Choose again is cut in a window $width wide',
        );
      }
      if (find.byKey(count).evaluate().isEmpty) return 'gone';
      final text = tester.widget<Text>(find.byKey(count)).data!;
      expect(
        tester.getRect(find.byKey(count)).left,
        greaterThanOrEqualTo(room.left - 0.5),
        reason: '"$text" is cut in a window $width wide',
      );
      return text;
    }

    for (final (scale, platform) in [
      (1.0, TargetPlatform.macOS),
      (1.0, TargetPlatform.windows),
      (1.5, TargetPlatform.macOS),
    ]) {
      testWidgets('on ${platform.name} at ${scale}x text, the count in '
          "Tasks' header is whole, shorter or gone at every width, never cut, "
          'with Choose again beside it (KAP-983)', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await pumpTasksChoosing(tester, scale: scale);
        final forms = <String>{};
        var widestGone = 0.0;
        for (var width = 1100.0; width >= 400; width -= 4) {
          tester.view.physicalSize = Size(width, 760);
          await tester.pumpAndSettle();
          // Narrower, Windows' caption buttons leave no room for it.
          final shown = countShown(tester, withChooseAgain: width >= 500);
          forms.add(shown);
          if (shown == 'gone' && width > widestGone) widestGone = width;
          // From "0 of 6" on, Choose again is its icon alone.
          expect(
            find.descendant(
              of: find.byKey(chooseAgain),
              matching: find.text('Choose again'),
            ),
            shown.endsWith('done') || shown.endsWith('today')
                ? findsOneWidget
                : findsNothing,
            reason: 'beside "$shown" in a window $width wide',
          );
        }
        // On a Mac "0 of 6" keeps its room in the smallest window at 1x
        // text (rc-log741 add.8); Windows' caption buttons don't leave it.
        // At 1.5x text the Mac's row, which starts past the window's buttons,
        // lets it go only in a window under 420 wide.
        final roomy = platform == TargetPlatform.macOS && scale == 1;
        expect(forms, {
          '0 of 6 done today',
          '0 of 6 done',
          '0 of 6',
          if (!roomy) 'gone',
        });
        if (platform == TargetPlatform.macOS) {
          expect(widestGone, lessThan(420));
        }
      });
    }

    /// How large Tasks' name and its date stand in the toolbar's row.
    (double?, double?) crumbSizes(WidgetTester tester) {
      final crumb = find.byKey(const ValueKey('tasks-band-title'));
      double? size(String text) {
        final found = find.descendant(of: crumb, matching: find.text(text));
        return found.evaluate().isEmpty
            ? null
            : tester.widget<Text>(found).style!.fontSize;
      }

      return (
        size('Today'),
        size(SidebarTimestamp.dayAndDate(DateTime(2026, 12, 1, 12))),
      );
    }

    testWidgets("on a Mac at normal text size, Tasks' name and its date stand "
        "at 17, the page name's size, as Calendar's title, with the count "
        'and Choose again whole beside them', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpTasksChoosing(tester, scale: 1);
      expect(crumbSizes(tester), (17.0, 17.0));
      expect(countShown(tester), '0 of 6 done today');
      final name = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('tasks-band-title')),
          matching: find.text('Today'),
        ),
      );
      expect(name.style!.fontWeight, FontWeight.w600);
    });

    testWidgets("on a Mac at 1.5x text in a window 432 wide, Tasks' name "
        "steps down to the bar's size rather than send the count away", (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpTasksChoosing(tester, scale: 1.5);
      tester.view.physicalSize = const Size(432, 760);
      await tester.pumpAndSettle();
      expect(crumbSizes(tester).$1, 13);
      expect(countShown(tester), isNot('gone'));
    });

    testWidgets("with ten tasks, Tasks' count keeps the room of its widest, "
        '"10 of 10 done today", while it says "0 of 10"', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpTasksChoosing(
        tester,
        scale: 1,
        errands: const [
          'Buy stamps',
          'Return the library books',
          'Water the plants',
          'Call the bank',
        ],
      );
      expect(countShown(tester), '0 of 10 done today');
      final text = tester.widget<Text>(find.byKey(count));
      final painter = TextPainter(
        text: TextSpan(
          text: '10 of 10 done today',
          style: DefaultTextStyle.of(
            tester.element(find.byKey(count)),
          ).style.merge(text.style),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      addTearDown(painter.dispose);
      expect(
        tester.getSize(find.byKey(count)).width,
        greaterThanOrEqualTo(painter.width - 0.5),
      );
    });

    for (final scale in [1.0, 1.5]) {
      testWidgets("on a Mac at ${scale}x text, Tasks' name steps down once "
          'as the window is dragged narrower, on each side of the list folding '
          'away, comes back at the same widths as it widens, and stays as it '
          'is while a task is ticked', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await pumpTasksChoosing(tester, scale: scale);
        final crumb = find.byKey(const ValueKey('tasks-band-title'));
        // Each width's size, and where the name starts: past the list while
        // it stands beside Today, at the window's buttons once it folds away.
        final narrowing = <double, (double, double?)>{};
        final widening = <double, (double, double?)>{};
        for (var width = 1100.0; width >= 400; width -= 4) {
          tester.view.physicalSize = Size(width, 760);
          await tester.pumpAndSettle();
          narrowing[width] = (
            tester.getRect(crumb).left,
            crumbSizes(tester).$1,
          );
        }
        for (var width = 400.0; width <= 1100; width += 4) {
          tester.view.physicalSize = Size(width, 760);
          await tester.pumpAndSettle();
          widening[width] = (tester.getRect(crumb).left, crumbSizes(tester).$1);
        }
        expect(widening, narrowing);
        // The list beside Today puts the name past 300; folded away, the
        // name starts at the window's buttons.
        final sides = <bool, List<double?>>{};
        for (final (left, size) in narrowing.values) {
          (sides[left > 300] ??= []).add(size);
        }
        expect(sides.keys, {true, false});
        for (final sizes in sides.values) {
          final steps = [
            for (var i = 1; i < sizes.length; i++)
              if (sizes[i] != sizes[i - 1]) (sizes[i - 1], sizes[i]),
          ];
          expect(steps, anyOf(isEmpty, [(17.0, 13.0)]));
        }
        expect(narrowing[1100.0]!.$2, 17);
        expect(narrowing[400.0]!.$2, 13);
        final narrowestLarge = narrowing.entries
            .where((e) => e.value.$2 == 17)
            .map((e) => e.key)
            .reduce((a, b) => a < b ? a : b);
        tester.view.physicalSize = Size(narrowestLarge, 760);
        await tester.pumpAndSettle();
        final countBefore = tester.getRect(find.byKey(count));
        await tester.tap(find.byType(TaskTick).first);
        await tester.pumpAndSettle();
        expect(crumbSizes(tester).$1, 17);
        expect(tester.getRect(find.byKey(count)), countBefore);
        expect(countShown(tester), startsWith('1 of 6'));
      });
    }

    /// The day of [year] whose weekday and date take the most room beside
    /// Today.
    DateTime widestDay(int year) {
      double width(DateTime day) {
        final painter = TextPainter(
          text: TextSpan(
            text: SidebarTimestamp.dayAndDate(day),
            style: taskText(13, 18, const Color(0xFF000000)),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final width = painter.width;
        painter.dispose();
        return width;
      }

      final days = [
        for (var date = 1; DateTime(year, 1, date).year == year; date++)
          DateTime(year, 1, date, 12),
      ];
      return days.reduce((a, b) => width(b) > width(a) ? b : a);
    }

    for (final (screen, scale) in [
      (const Size(820, 1180), 1.0),
      (const Size(820, 1180), 1.5),
      (const Size(744, 1133), 1.0),
      (const Size(744, 1133), 1.5),
    ]) {
      for (final (day, pick) in <(String, DateTime Function())>[
        ('on Sat 26 December', () => DateTime(2026, 12, 26, 12)),
        ('on the widest day of 2027', () => widestDay(2027)),
      ]) {
        testWidgets('on an iPad ${screen.width.toInt()} wide held upright '
            'with the list open, at ${scale}x text, $day, the count in '
            "Tasks' header and Choose again are never cut, and Today and its "
            'date stay whole (KAP-983)', (tester) async {
          AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
          addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
          tester.view.display.size = screen * 2;
          tester.view.display.devicePixelRatio = 2;
          addTearDown(tester.view.display.reset);
          final today = pick();
          await pumpTasksChoosing(
            tester,
            scale: scale,
            size: screen,
            today: today,
          );
          expect(find.text(SidebarTimestamp.dayAndDate(today)), findsOneWidget);
          // The list is open: no way back to it in the toolbar.
          expect(find.byKey(const ValueKey('page-show-list')), findsNothing);
          countShown(tester);
          // Today and its date stay whole beside it.
          final crumb = find.byKey(const ValueKey('tasks-band-title'));
          expect(
            tester.getSize(crumb).width,
            greaterThanOrEqualTo(
              tester
                      .renderObject<RenderBox>(crumb)
                      .getMaxIntrinsicWidth(double.infinity) -
                  1,
            ),
          );
        });
      }
    }

    testWidgets("Tasks' header has no More, as D09a draws it, and Keep on "
        'top still answers its keys there', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpWithPair(tester);
      expect(find.byKey(const ValueKey('page-more')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('rail-tasks')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tasks-done-today')), findsOneWidget);
      expect(find.byKey(const ValueKey('page-more')), findsNothing);

      final before = prefs.alwaysOnTop;
      await press(tester, ShortcutAction.toggleAlwaysOnTop);
      expect(prefs.alwaysOnTop, !before);
      await press(tester, ShortcutAction.toggleAlwaysOnTop);
      expect(prefs.alwaysOnTop, before);
    });

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      testWidgets('on ${platform.name}, the pair answers its keys as soon as '
          'a click on the rail opens Tasks', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await pumpWithPair(tester);
        await tester.tap(find.byKey(const ValueKey('rail-tasks')));
        await tester.pumpAndSettle();
        expect(find.text('First on your list'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.text('Most important so far'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('tasks-do-now')),
          findsNothing,
          reason: 'Esc never starts a task (KAP-1049)',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('tasks-do-now')), findsOneWidget);
      });

      testWidgets('on ${platform.name}, ↵ stops choosing and starts your pick '
          'so far', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await pumpWithPair(tester);
        await tester.tap(find.byKey(const ValueKey('rail-tasks')));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.text('Most important so far'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('tasks-do-now')), findsOneWidget);
      });

      testWidgets('on ${platform.name}, Go to Tasks from a note being typed '
          'in puts the caret in the add row, and Escape hands the keys to '
          'the pair (KAP-761)', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await pumpWithPair(tester);
        await tester.tap(find.text('Quote for the deck').first);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(NoteEditor));
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          startsWith('note-editor'),
        );

        await press(tester, ShortcutAction.showTasks);
        expect(find.text('First on your list'), findsOneWidget);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'Add a task');

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.text('Most important so far'), findsOneWidget);
      });

      testWidgets('on ${platform.name}, New task from Notes still puts the '
          'caret in the add row, the arrows stay with it, and Escape hands '
          'them back to the pair', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await pumpWithPair(tester);

        await press(tester, ShortcutAction.newTask);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'Add a task');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.text('First on your list'), findsOneWidget);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'Add a task');

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('First on your list'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.text('Most important so far'), findsOneWidget);
      });
    }
  });

  group(
    'the note new tasks go into is never listed as a note (KAP-522, KAP-562)',
    () {
      const tasksBody =
          'Tasks\n☐ Call Arjun\n  Ring after lunch\n\n- [x] Pay rent\n';
      late Note home;
      late Note groceries;

      Finder row(String title) => find.byWidgetPredicate(
        (widget) => widget is NoteRow && widget.note.title == title,
      );

      // Wide enough for a folder page to keep Add notes beside it.
      Future<void> pumpHome(
        WidgetTester tester, {
        Size size = const Size(1200, 760),
        FolderStore? folders,
        TagStore? tags,
        void Function()? before,
      }) async {
        await notes.load();
        groceries = notes.create(body: 'Groceries\nOat milk');
        home = notes.create(body: tasksBody);
        before?.call();
        final tasks = TaskLibrary(
          notes: notes,
          store: store,
          storage: MemoryDocStorage(),
        );
        await tasks.load();
        await tasks.reconcileNow();
        await pumpApp(
          tester,
          size: size,
          tasks: tasks,
          folders: folders,
          tags: tags,
        );
        await tester.pump(const Duration(seconds: 1));
        await showNotesList(tester);
      }

      int listCount(WidgetTester tester) => tester
          .widget<SidebarWindowBar>(find.byType(SidebarWindowBar).first)
          .count;

      Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> openFromTasks(WidgetTester tester, Finder tasksTab) async {
        await tapAndSettle(tester, tasksTab);
        await tapAndSettle(tester, find.text('Call Arjun'));
        await tapAndSettle(tester, find.byKey(const ValueKey('task-note-row')));
      }

      Future<void> search(WidgetTester tester, String words) async {
        // A phone searches from the ask bar's box (KAP-1000).
        final bar = find.byKey(const ValueKey('kapy-ask-bar'));
        final phone = bar.evaluate().isNotEmpty;
        await tapAndSettle(
          tester,
          phone ? bar : find.byKey(const ValueKey('kapy-page-bar')),
        );
        await tester.enterText(
          find.byKey(ValueKey(phone ? 'kapy-ask-field' : 'command-menu-field')),
          words,
        );
        await tester.pumpAndSettle();
      }

      Finder addNote(Note note) => find.byKey(ValueKey('add-note-${note.id}'));

      Future<void> focusList(WidgetTester tester) async {
        final sidebar = tester.getRect(find.byType(Sidebar));
        await tester.tapAt(sidebar.bottomCenter - const Offset(0, 40));
        await tester.pumpAndSettle();
      }

      String selectedTitle(WidgetTester tester) => tester
          .widgetList<NoteRow>(find.byType(NoteRow))
          .singleWhere((row) => row.selected)
          .note
          .title;

      group('on a desktop', () {
        final desktop = TargetPlatformVariant.desktop();
        final railTasks = find.byKey(const ValueKey('rail-tasks'));

        testWidgets(
          'while it holds only its title, tasks with their details and blank '
          'lines it is not listed, and the count leaves it out',
          (tester) async {
            asDesktop();
            await pumpHome(tester);

            expect(row('Groceries'), findsOneWidget);
            expect(row('Tasks'), findsNothing);
            expect(listCount(tester), 1);
          },
          variant: desktop,
        );

        testWidgets('once the person writes in it, it lists as their note', (
          tester,
        ) async {
          asDesktop();
          await pumpHome(tester);

          notes.updateBody(home.id, '${tasksBody}Remember the keys');
          await tester.pump(const Duration(seconds: 1));
          await tester.pumpAndSettle();
          expect(row('Tasks'), findsOneWidget);
          expect(listCount(tester), 2);
        }, variant: desktop);

        testWidgets('pinned, it stays out', (tester) async {
          asDesktop();
          await pumpHome(tester, before: () => notes.togglePinned(home.id));

          expect(row('Tasks'), findsNothing);
          expect(listCount(tester), 1);
        }, variant: desktop);

        testWidgets("a folder's Add notes leaves it out", (tester) async {
          asDesktop();
          final folders = FolderStore(store);
          await folders.load();
          final errands = folders.create('Errands')!;
          await pumpHome(tester, folders: folders);

          await tapAndSettle(
            tester,
            find.byKey(const ValueKey('rail-notebooks')),
          );
          await tapAndSettle(
            tester,
            find.byKey(ValueKey('notebook-row-${errands.id}')),
          );
          expect(find.byKey(const ValueKey('add-notes')), findsOneWidget);
          expect(addNote(groceries), findsOneWidget);
          expect(addNote(home), findsNothing);
        }, variant: desktop);

        testWidgets('filed in a folder, it stays out of Home and the folder', (
          tester,
        ) async {
          asDesktop();
          final folders = FolderStore(store);
          await folders.load();
          final errands = folders.create('Errands')!;
          await pumpHome(
            tester,
            folders: folders,
            before: () => folders.file([home.id], errands.id),
          );

          expect(row('Tasks'), findsNothing);
          expect(listCount(tester), 1);
          await tapAndSettle(
            tester,
            find.byKey(const ValueKey('rail-notebooks')),
          );
          await tapAndSettle(
            tester,
            find.byKey(ValueKey('notebook-row-${errands.id}')),
          );
          expect(
            find.descendant(
              of: find.byType(NotebookPage),
              matching: row('Tasks'),
            ),
            findsNothing,
          );
          expect(addNote(groceries), findsOneWidget);
        }, variant: desktop);

        testWidgets('a tag it carries neither lists it nor counts it', (
          tester,
        ) async {
          asDesktop();
          final tags = TagStore(store);
          await tags.load();
          final errands = tags.create('Errands')!;
          await pumpHome(
            tester,
            tags: tags,
            before: () {
              tags.addTag(groceries.id, errands.id);
              tags.addTag(home.id, errands.id);
            },
          );

          await tapAndSettle(tester, find.byKey(const ValueKey('notes-view')));
          await tapAndSettle(
            tester,
            find.byKey(const ValueKey('notes-filter-tags')),
          );
          final tagRow = find.byKey(ValueKey('tag-filter-${errands.id}'));
          expect(
            tester
                .widget<Text>(
                  find.descendant(of: tagRow, matching: find.byType(Text)).last,
                )
                .data,
            '1',
          );
          await tapAndSettle(tester, tagRow);
          expect(row('Groceries'), findsOneWidget);
          expect(row('Tasks'), findsNothing);
        }, variant: desktop);

        testWidgets('a newer note called Tasks is not the one the Tasks page '
            'writes to, so it lists', (tester) async {
          asDesktop();
          await pumpHome(
            tester,
            before: () => notes.create(body: 'Tasks\n☐ Book the dentist'),
          );

          expect(row('Tasks'), findsOneWidget);
          expect(tester.widget<NoteRow>(row('Tasks')).note.id, isNot(home.id));
          expect(listCount(tester), 2);
        }, variant: desktop);

        testWidgets('a search that finds it opens Tasks, not the note', (
          tester,
        ) async {
          asDesktop();
          await pumpHome(tester);

          await search(tester, 'Tasks');
          await tapAndSettle(
            tester,
            find.byKey(const ValueKey('command-menu-row-Tasks')),
          );

          expect(find.byType(TasksScreen), findsOneWidget);
          expect(find.byType(NoteEditor), findsNothing);
        }, variant: desktop);

        testWidgets('opened from Tasks, it is not in Recent, and neither its '
            'page nor Quick find offers Move to folder', (tester) async {
          asDesktop();
          final folders = FolderStore(store);
          await folders.load();
          folders.create('Errands');
          await pumpHome(tester, folders: folders);
          await openFromTasks(tester, railTasks);
          expect(openNoteBody(tester), startsWith('Tasks\n☐ Call Arjun'));

          await tapAndSettle(tester, find.byKey(const ValueKey('page-more')));
          expect(find.byKey(const ValueKey('page-more-pin')), findsOneWidget);
          expect(find.byKey(const ValueKey('page-more-folder')), findsNothing);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();

          await search(tester, '');
          expect(find.text('Recent'), findsNothing);
          await tester.enterText(
            find.byKey(const ValueKey('command-menu-field')),
            'move',
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('command-menu-row-Move to notebook…')),
            findsNothing,
          );
        }, variant: desktop);

        testWidgets('its tab, dragged onto a folder, lights no folder and '
            'files nothing', (tester) async {
          asDesktop();
          final folders = FolderStore(store);
          await folders.load();
          final errands = folders.create('Errands')!;
          await pumpHome(tester, folders: folders);
          await openFromTasks(tester, railTasks);
          final tasks = notes.notes.firstWhere(
            (note) => note.body.startsWith('Tasks\n'),
          );
          final folder = find.byKey(ValueKey('notebook-row-${errands.id}'));
          await tapAndSettle(
            tester,
            find.byKey(const ValueKey('rail-notebooks')),
          );
          final tab = find.descendant(
            of: find.byType(NoteTabRow),
            matching: find.text('Tasks'),
          );
          expect(tab, findsOneWidget);

          final drag = await tester.startGesture(
            tester.getCenter(tab),
            kind: PointerDeviceKind.mouse,
          );
          await drag.moveBy(const Offset(0, 60));
          await tester.pump();
          await drag.moveTo(tester.getCenter(folder));
          await tester.pump();
          expect(find.byType(NoteDragFeedback), findsOneWidget);
          final fill = find
              .descendant(of: folder, matching: find.byType(Container))
              .first;
          expect(
            (tester.widget<Container>(fill).decoration as BoxDecoration?)
                ?.color,
            isNot(Theme.of(tester.element(fill)).colorScheme.primaryContainer),
          );
          await drag.up();
          await tester.pumpAndSettle();
          expect(folders.tree.folderOf(tasks.id), isNull);
          expect(find.textContaining('Moved to'), findsNothing);
        }, variant: desktop);

        testWidgets('opened from the Tasks page it is on the page with no row, '
            'and the arrow keys walk the list from the top', (tester) async {
          asDesktop();
          await pumpHome(tester);
          notes.create(body: 'Dentist');
          await tester.pumpAndSettle();

          await openFromTasks(tester, railTasks);
          expect(openNoteBody(tester), startsWith('Tasks\n☐ Call Arjun'));
          expect(row('Tasks'), findsNothing);
          expect(
            tester
                .widgetList<NoteRow>(find.byType(NoteRow))
                .where((r) => r.selected),
            isEmpty,
          );

          await focusList(tester);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
          expect(selectedTitle(tester), 'Dentist');
        }, variant: desktop);

        testWidgets('with one other note listed, an arrow still reaches it '
            'from the open Tasks note', (tester) async {
          asDesktop();
          await pumpHome(tester);
          await openFromTasks(tester, railTasks);

          await focusList(tester);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pumpAndSettle();
          expect(selectedTitle(tester), 'Groceries');
        }, variant: desktop);
      });

      group('on a phone', () {
        const phone = Size(393, 852);
        final homeTasks = find.byKey(const ValueKey('bar-tasks'));

        setUp(
          () => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS,
        );
        tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

        int headerCount(WidgetTester tester) => tester
            .widget<PhoneHomeHeader>(find.byType(PhoneHomeHeader))
            .notesCount;

        testWidgets('Home leaves it out and counts without it', (tester) async {
          await pumpHome(tester, size: phone);

          expect(row('Groceries'), findsOneWidget);
          expect(row('Tasks'), findsNothing);
          expect(headerCount(tester), 1);
        });

        testWidgets('once the person writes in it, it lists as their note', (
          tester,
        ) async {
          await pumpHome(tester, size: phone);
          notes.updateBody(home.id, '${tasksBody}Remember the keys');
          await tester.pump(const Duration(seconds: 1));
          await tester.pumpAndSettle();

          expect(row('Tasks'), findsOneWidget);
          expect(headerCount(tester), 2);
        });

        testWidgets('pinned, it stays out', (tester) async {
          await pumpHome(
            tester,
            size: phone,
            before: () => notes.togglePinned(home.id),
          );

          expect(row('Tasks'), findsNothing);
          expect(headerCount(tester), 1);
        });

        testWidgets('a newer note called Tasks lists', (tester) async {
          await pumpHome(
            tester,
            size: phone,
            before: () => notes.create(body: 'Tasks\n☐ Book the dentist'),
          );

          expect(row('Tasks'), findsOneWidget);
          expect(headerCount(tester), 2);
        });

        testWidgets("a folder's Add notes leaves it out", (tester) async {
          final folders = FolderStore(store);
          await folders.load();
          final errands = folders.create('Errands')!;
          await pumpHome(tester, size: phone, folders: folders);

          await tapAndSettle(
            tester,
            find.byKey(const ValueKey('sidebar-menu')),
          );
          await tapAndSettle(
            tester,
            find.byKey(ValueKey('sidebar-notebook-${errands.id}')),
          );
          await openAddNotes(tester, errands);
          expect(find.byKey(const ValueKey('add-notes')), findsOneWidget);
          expect(addNote(groceries), findsOneWidget);
          expect(addNote(home), findsNothing);
        });

        testWidgets('a search that finds it opens Tasks', (tester) async {
          await pumpHome(tester, size: phone);

          await search(tester, 'Tasks');
          await tapAndSettle(
            tester,
            find.byKey(const ValueKey('command-menu-row-Tasks')),
          );

          expect(find.byType(TasksScreen), findsOneWidget);
          expect(find.byType(NoteEditor), findsNothing);
        });

        testWidgets('the Tasks page opens it with no row for it, and its page '
            'offers no Move to folder', (tester) async {
          final folders = FolderStore(store);
          await folders.load();
          folders.create('Errands');
          await pumpHome(tester, size: phone, folders: folders);
          await openFromTasks(tester, homeTasks);

          expect(openNoteBody(tester), startsWith('Tasks\n☐ Call Arjun'));
          await tapAndSettle(tester, find.byKey(const ValueKey('page-more')));
          expect(find.byKey(const ValueKey('page-more-pin')), findsOneWidget);
          expect(find.byKey(const ValueKey('page-more-folder')), findsNothing);
          await tester.tapAt(const Offset(20, 800));
          await tester.pumpAndSettle();

          await tapAndSettle(tester, find.byKey(const ValueKey('note-back')));
          await tapAndSettle(tester, find.byKey(const ValueKey('bar-notes')));
          expect(row('Tasks'), findsNothing);
        });
      });
    },
  );

  group('New beside the way back to the list', () {
    final pageNew = find.byKey(const ValueKey('page-new'));
    final showList = find.byKey(const ValueKey('page-show-list'));
    final sidebarNew = find
        .byKey(const ValueKey('sidebar-new-note'))
        .hitTestable();

    Future<void> pumpWithTasks(WidgetTester tester) async {
      await notes.load();
      notes.create(body: 'Groceries');
      await pumpApp(
        tester,
        tasks: TaskLibrary(
          notes: notes,
          store: store,
          storage: MemoryDocStorage(),
        ),
      );
    }

    void expectBesideShowList(WidgetTester tester) {
      expect(showList, findsOneWidget);
      expect(pageNew, findsOneWidget);
      expect(tester.getSize(pageNew), tester.getSize(showList));
      // Two buttons of one capsule, 2 apart (Final M1).
      expect(
        tester.getTopLeft(pageNew).dx - tester.getTopRight(showList).dx,
        2,
      );
      expect(tester.getCenter(pageNew).dy, tester.getCenter(showList).dy);
    }

    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      testWidgets('on ${platform.name}, every page that leads with the way '
          'back to the list has New beside it, making what the space '
          'holds', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        // Every computer's window row leads with both whether the list
        // shows or not, and its list has no New of its own.
        await pumpWithTasks(tester);
        expect(sidebarNew, findsNothing);
        expectBesideShowList(tester);

        await tester.tap(find.byKey(listHideKey()));
        await tester.pumpAndSettle();
        expect(sidebarNew, findsNothing);
        expectBesideShowList(tester);
        expect(tester.getSemantics(pageNew).label, 'New note');

        final before = notes.notes.length;
        await tester.tap(pageNew);
        await tester.pumpAndSettle();
        expect(notes.notes, hasLength(before + 1));
        expect(notes.notes.first.isDrawing, isFalse);
        expect(find.byType(NoteEditor), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('rail-drawings')));
        await tester.pumpAndSettle();
        expectBesideShowList(tester);
        expect(tester.getSemantics(pageNew).label, 'New drawing');
        await tester.tap(pageNew);
        await tester.pumpAndSettle();
        expect(notes.notes.where((note) => note.isDrawing), hasLength(1));
        expect(notes.notes.first.isDrawing, isTrue);
        expect(find.byType(DrawingCanvas), findsOneWidget);

        // Tasks draws a band of its own over its page.
        await tester.tap(find.byKey(const ValueKey('rail-tasks')));
        await tester.pumpAndSettle();
        expectBesideShowList(tester);
        expect(tester.getSemantics(pageNew).label, 'New task');
        final beforeTask = notes.notes.length;
        await tester.tap(pageNew);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'Add a task');
        expect(notes.notes, hasLength(beforeTask));

        await tester.tap(showList);
        await tester.pumpAndSettle();
        expect(pageNew, findsOneWidget);
        expect(find.byKey(const ValueKey('rail-new')), findsNothing);
        expect(sidebarNew, findsNothing);
      });
    }

    testWidgets('names what it makes and its chord, and a keyboard reaches it '
        'with Tab and presses it with Enter or Space', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await notes.load();
      notes.create(body: 'Groceries');
      await pumpApp(tester, sidebarVisible: false);
      expect(
        find.descendant(
          of: pageNew,
          matching: find.byTooltip(
            SidebarWindowBar.newTooltip(
              'note',
              shortcuts.hintFor(ShortcutAction.newNote),
            ),
          ),
        ),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(pageNew),
        isSemantics(
          label: 'New note',
          tooltip:
              'New note  ${shortcuts.hintFor(ShortcutAction.newNote)!.keycapLabel}',
          isButton: true,
          hasTapAction: true,
          isFocusable: true,
          hasEnabledState: true,
          isEnabled: true,
        ),
      );

      final plus = find.descendant(
        of: pageNew,
        matching: findKapyIcon(KapyIcons.addRounded),
      );
      bool focused() => Focus.of(tester.element(plus)).hasPrimaryFocus;
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      var tabs = 0;
      while (!focused() && tabs < 50) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        tabs++;
      }
      expect(focused(), isTrue);

      final before = notes.notes.length;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(notes.notes, hasLength(before + 1));
      expect(notes.notes.first.isDrawing, isFalse);

      notes.updateBody(notes.notes.first.id, 'Written');
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      tabs = 0;
      while (!focused() && tabs < 50) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        tabs++;
      }
      expect(focused(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(notes.notes, hasLength(before + 2));
    });

    testWidgets('the rail stays put as the list hides and shows', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpWithTasks(tester);
      final tiles = [
        for (final name in ['notes', 'tasks', 'drawings'])
          find.byKey(ValueKey('rail-$name')),
      ];
      final shown = [for (final tile in tiles) tester.getRect(tile)];

      await tester.tap(find.byKey(listHideKey()));
      await tester.pumpAndSettle();
      expect(pageNew, findsOneWidget);
      expect([for (final tile in tiles) tester.getRect(tile)], shown);

      await tester.tap(showList);
      await tester.pumpAndSettle();
      expect([for (final tile in tiles) tester.getRect(tile)], shown);
    });
  });

  group('asking for a new note while already in one', () {
    Finder plus() => find.byKey(listNewKey());

    testWidgets('a blank note is the new note, so no second one appears', (
      tester,
    ) async {
      await pumpApp(tester);
      notes.create(body: 'Something written');
      await tester.pumpAndSettle();

      await tester.tap(plus());
      await tester.pumpAndSettle();
      final made = notes.notes.length;
      final blank = notes.notes.first;
      expect(blank.isEmpty, isTrue);

      // Ask twice more. The blank note is already the new note.
      await tester.tap(plus());
      await tester.pumpAndSettle();
      await tester.tap(plus());
      await tester.pumpAndSettle();

      expect(notes.notes, hasLength(made));
      expect(notes.notes.first.id, blank.id);
      // And the caret is back in it, which is the whole of what plus is for.
      expect(prefs.lastOpenedNoteId, blank.id);
    });

    testWidgets('an empty note from an older build is reused as New Note', (
      tester,
    ) async {
      store.data['notes.v1'] = [
        {'id': 'old-blank', 'body': '', 'createdAt': 1000, 'updatedAt': 2000},
      ];
      prefs.autoTitlesEnabled = true;
      await pumpApp(tester, titleModel: _InstantTitles('Unused'));
      await tester.tap(plus());
      await tester.pumpAndSettle();
      expect(notes.notes, hasLength(1));
      expect(notes.byId('old-blank')!.body, Note.blankBody);
      final field = tester
          .widget<NoteField>(
            find.descendant(of: find.byType(NoteEditor), matching: noteField),
          )
          .controller;
      expect(field.text, Note.blankBody);
      expect(
        field.selection,
        const TextSelection(baseOffset: 0, extentOffset: 8),
        reason: 'not made here, so nothing names it and the person does',
      );
    });

    testWidgets('writing in it makes the next press a real new note', (
      tester,
    ) async {
      await pumpApp(tester);
      await tester.tap(plus());
      await tester.pumpAndSettle();
      final started = notes.notes.first;
      final made = notes.notes.length;

      notes.updateBody(started.id, 'Now it says something');
      await tester.pumpAndSettle();

      await tester.tap(plus());
      await tester.pumpAndSettle();
      expect(notes.notes, hasLength(made + 1));
      expect(notes.notes.first.id, isNot(started.id));
    });

    testWidgets('a blank note holding a picture is not blank', (tester) async {
      await pumpApp(tester);
      await tester.tap(plus());
      await tester.pumpAndSettle();
      final started = notes.notes.first;
      final made = notes.notes.length;

      // The body is only the character the picture anchors to, so a reading
      // that trusted the text alone would call this note empty.
      notes
          .updateDocument(started.id, NoteAttachmentRef.placeholder, const [], [
            NoteImageRef(
              offset: 0,
              hash: 'abc123',
              key: Uint8List(32),
              mime: 'image/png',
              width: 10,
              height: 20,
              bytes: 100,
            ),
          ]);
      await tester.pumpAndSettle();

      await tester.tap(plus());
      await tester.pumpAndSettle();
      expect(notes.notes, hasLength(made + 1));
    });

    testWidgets('a blank note in the archive is not the one to come back to', (
      tester,
    ) async {
      await pumpApp(tester);
      await tester.tap(plus());
      await tester.pumpAndSettle();
      final blank = notes.notes.first;
      notes.archive(blank.id);
      await tester.pumpAndSettle();
      await showInFilter(tester, NotesShow.archive);
      final made = notes.notes.length;

      // Asking for a new note from inside the archive leaves the archive, so
      // the blank note sitting in it is not the one being asked for.
      await tester.tap(plus());
      await tester.pumpAndSettle();
      expect(notes.notes, hasLength(made + 1));
      expect(notes.archivedNotes.single.id, blank.id);
    });
  });

  group('leaving a new note without writing in it', () {
    Finder plus() => find.byKey(listNewKey());
    Finder row(String title) =>
        find.widgetWithText(NoteRow, title).hitTestable().first;

    testWidgets('deletes it, so the list keeps only written notes', (
      tester,
    ) async {
      await pumpApp(tester);
      notes.create(body: 'Something written');
      await tester.pumpAndSettle();
      final before = notes.notes.length;

      await tester.tap(plus());
      await tester.pumpAndSettle();
      final blank = notes.notes.first;
      expect(blank.isEmpty, isTrue);
      expect(notes.notes, hasLength(before + 1));

      expect(notes.byId(blank.id), isNotNull, reason: 'its tab is still open');
      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.closeTab)!,
      );

      expect(notes.byId(blank.id), isNull);
      expect(notes.notes, hasLength(before));
      // Gone everywhere, not only here.
      expect(notes.tombstones.map((stone) => stone.id), contains(blank.id));
    });

    testWidgets('keeps it once anything is written', (tester) async {
      await pumpApp(tester);
      notes.create(body: 'Something written');
      await tester.pumpAndSettle();

      await tester.tap(plus());
      await tester.pumpAndSettle();
      final started = notes.notes.first;
      notes.updateBody(started.id, 'Now it says something');
      await tester.pumpAndSettle();

      await tester.tap(row('Something written'));
      await tester.pumpAndSettle();
      expect(notes.byId(started.id), isNotNull);
    });

    testWidgets('leaves alone a blank note it did not just make', (
      tester,
    ) async {
      await pumpApp(tester);
      // As though it arrived from another device, or was emptied by hand.
      final arrived = notes.create();
      notes.create(body: 'Something written');
      await tester.pumpAndSettle();

      await tester.tap(row('Something written'));
      await tester.pumpAndSettle();
      expect(notes.byId(arrived.id), isNotNull);
    });
  });

  testWidgets('shows updated times and keeps the latest note at the top', (
    tester,
  ) async {
    final olderAt = DateTime.utc(2026, 9, 1, 12);
    final latestAt = DateTime.utc(2026, 9, 2, 8, 5);
    final editedAt = DateTime.utc(2026, 9, 3, 9, 10);
    store.data['timeZone.v1'] = 'UTC';
    store.data['notes.v1'] = [
      {
        'id': 'older',
        'body': 'Older\nolder details',
        'createdAt': olderAt.millisecondsSinceEpoch,
        'updatedAt': olderAt.millisecondsSinceEpoch,
      },
      {
        'id': 'latest',
        'body': 'Latest\nlatest details',
        'createdAt': latestAt.millisecondsSinceEpoch,
        'updatedAt': latestAt.millisecondsSinceEpoch,
      },
    ];
    notes = NotesStore(store, now: () => editedAt);
    // Each row's first words, with Show previews on.
    store.data['notesPreviews.v1'] = true;

    await pumpApp(tester);

    List<String> rowTitles() => tester
        .widgetList<NoteRow>(find.byType(NoteRow))
        .map((row) => row.note.title)
        .toList();
    expect(rowTitles(), ['Latest', 'Older']);
    expect(find.widgetWithText(NoteRow, '8:05'), findsOneWidget);
    expect(find.widgetWithText(NoteRow, '12:00'), findsOneWidget);
    expect(find.widgetWithText(NoteRow, 'latest details'), findsOneWidget);

    await tester.tap(find.widgetWithText(NoteRow, 'Older'));
    await tester.pumpAndSettle();
    await tester.enterNote('Older\nchanged details');
    await tester.pumpAndSettle();

    expect(rowTitles(), ['Latest', 'Older'], reason: 'held while it is open');
    await tester.tap(find.widgetWithText(NoteRow, 'Latest'));
    await tester.pumpAndSettle();
    expect(rowTitles(), ['Older', 'Latest']);
    expect(notes.notes.map((note) => note.id), ['older', 'latest']);
    expect(
      tester
          .widget<NoteListRowFace>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is NoteListRowFace && widget.note.id == 'older',
            ),
          )
          .date,
      '9:10',
    );
  });

  testWidgets('pins a note as a tile over the days, and allows unpinning', (
    tester,
  ) async {
    await pumpApp(tester);
    final reference = notes.create(body: 'Reference');
    notes.create(body: 'Today');
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(NoteRow, 'Reference'));
    await tester.pumpAndSettle();
    await openNoteActions(tester, reference.id);
    await tester.tap(find.byKey(ValueKey('pin-note-${reference.id}')));
    await tester.pumpAndSettle();

    List<String> rowTitles() => tester
        .widgetList<NoteRow>(find.byType(NoteRow))
        .where((row) => row.style == NoteRowStyle.row)
        .map((row) => row.note.title)
        .toList();
    final tile = find.byType(NotePinTile);
    expect(
      tester.widgetList<NotePinTile>(tile).map((tile) => tile.note.title),
      ['Reference'],
    );
    expect(
      tester.getRect(tile).bottom,
      lessThan(
        tester.getRect(find.byKey(const ValueKey('sidebar-pins'))).bottom + 1,
      ),
    );
    expect(rowTitles(), ['Reference', 'Today'], reason: 'in its day too');
    expect(notes.isPinned(reference.id), isTrue);

    await openNoteActions(tester, reference.id);
    expect(find.text('Unpin note'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('pin-note-${reference.id}')));
    await tester.pumpAndSettle();

    expect(tile, findsNothing);
    // Back in the list, Reference takes its last-edited place again: opening
    // it does not lift it above Today.
    expect(rowTitles(), ['Today', 'Reference']);
    expect(notes.isPinned(reference.id), isFalse);
  });

  group('the notes list stays in last-edited order', () {
    final base = DateTime(2026, 11, 1, 9);

    Future<void> pumpSyncedNotes(WidgetTester tester) async {
      store = MemoryStore();
      store.data['notes.v1'] = [
        for (final (index, body) in ['Oldest', 'Middle', 'Newest'].indexed)
          {
            'id': body.toLowerCase(),
            'body': body,
            'createdAt': base.millisecondsSinceEpoch,
            'updatedAt': base
                .add(Duration(hours: index))
                .millisecondsSinceEpoch,
            'syncedAt': base.add(Duration(hours: index)).millisecondsSinceEpoch,
          },
      ];
      notes = NotesStore(store, now: () => DateTime(2026, 11, 18, 12));
      prefs = LayoutPrefs(store);
      rates = RatesRepository(store);
      shortcuts = ShortcutPrefs(store);
      await pumpApp(tester);
    }

    List<String> rowTitles(WidgetTester tester) => tester
        .widgetList<NoteRow>(find.byType(NoteRow))
        .map((row) => row.note.title)
        .toList();

    Map<String, DateTime> stamps() => {
      for (final note in notes.notes) note.id: note.updatedAt,
    };

    Future<void> open(WidgetTester tester, String title) async {
      await tester.tap(find.widgetWithText(NoteRow, title));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith(title));
    }

    testWidgets('opening and leaving notes neither moves nor syncs them', (
      tester,
    ) async {
      await pumpSyncedNotes(tester);
      final before = stamps();
      expect(rowTitles(tester), ['Newest', 'Middle', 'Oldest']);
      expect(notes.dirtyNotes, isEmpty);

      for (final title in ['Oldest', 'Middle', 'Newest', 'Oldest']) {
        await open(tester, title);
        expect(rowTitles(tester), ['Newest', 'Middle', 'Oldest']);
      }
      await open(tester, 'Newest');

      expect(stamps(), before);
      expect(notes.dirtyNotes, isEmpty);
    });

    testWidgets('switching between two notes keeps their places', (
      tester,
    ) async {
      await pumpSyncedNotes(tester);

      for (var round = 0; round < 3; round++) {
        await open(tester, 'Oldest');
        expect(rowTitles(tester), ['Newest', 'Middle', 'Oldest']);
        await open(tester, 'Middle');
        expect(rowTitles(tester), ['Newest', 'Middle', 'Oldest']);
      }
      expect(notes.dirtyNotes, isEmpty);
    });

    testWidgets('a real edit moves the note to the top, and only that', (
      tester,
    ) async {
      await pumpSyncedNotes(tester);
      await open(tester, 'Oldest');

      final field = openNoteField(tester);
      final edited = '${field.controller.text.trimRight()}\nmore';
      field.controller.value = TextEditingValue(
        text: edited,
        selection: TextSelection.collapsed(offset: edited.length),
      );
      await tester.pumpAndSettle();

      expect(rowTitles(tester), [
        'Newest',
        'Middle',
        'Oldest',
      ], reason: 'held while it is open');
      expect(notes.dirtyNotes.map((note) => note.id), ['oldest']);

      await open(tester, 'Middle');
      expect(rowTitles(tester), ['Oldest', 'Newest', 'Middle']);
      expect(notes.dirtyNotes.map((note) => note.id), ['oldest']);
    });
  });

  testWidgets('archives a note, then restores it from the archive', (
    tester,
  ) async {
    await pumpApp(tester);
    for (final body in ['First', 'Second', 'Third']) {
      notes.create();
      notes.updateBody(notes.notes.first.id, body);
    }
    await tester.pumpAndSettle();

    // Notes are newest-first; pick the top one, then archive it.
    await tester.tap(find.widgetWithText(NoteRow, 'Third'));
    await tester.pumpAndSettle();

    final third = notes.notes.singleWhere((note) => note.title == 'Third');
    await openNoteActions(tester, third.id);
    await tester.tap(find.byKey(ValueKey('archive-note-${third.id}')));
    await tester.pumpAndSettle();

    expect(notes.notes.map((n) => n.title), ['Second', 'First']);
    expect(notes.archivedNotes.single.title, 'Third');
    expect(find.widgetWithText(NoteRow, 'Third'), findsNothing);
    expect(
      find.byType(NoteEditor),
      findsNothing,
      reason: 'its tab was the last',
    );
    expect(emptyPage, findsOneWidget);

    await showInFilter(tester, NotesShow.archive);
    expect(find.widgetWithText(NoteRow, 'Third'), findsOneWidget);

    await openNoteActions(tester, third.id);
    await tester.tap(find.byKey(ValueKey('restore-note-${third.id}')));
    await tester.pumpAndSettle();
    expect(notes.archivedNotes, isEmpty);
    expect(notes.notes.first.title, 'Third');
  });

  testWidgets(
    'Hidden Notes authenticates every entry and locks when the app leaves',
    (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await notes.load();
      notes.create(body: 'Visible note');
      final private = notes.create(body: 'Private note');
      final gate = _HiddenGate();
      await pumpApp(tester, hiddenNotesGate: gate);

      final hiddenShortcut = shortcuts.bindingFor(
        ShortcutAction.toggleHiddenFolder,
      )!;
      expect(prefs.hiddenFolderVisible, isTrue);

      await openNoteActions(tester, private.id);
      await tester.tap(find.byKey(ValueKey('hide-note-${private.id}')));
      await tester.pumpAndSettle();
      expect(gate.configureCalls, 1);
      expect(notes.hiddenNotes.single.id, private.id);
      expect(notes.search('Private'), isEmpty);
      expect(
        find.text(
          'Moved to Hidden Notes. Press ${hiddenShortcut.keycapLabel} to '
          'find it.',
        ),
        findsOneWidget,
      );

      // The shortcut opens Notes with Hidden chosen, behind the gate.
      await pressShortcut(tester, hiddenShortcut);
      expect(gate.unlockCalls, 1);
      expect(spaceTitle(tester), 'Hidden');
      expect(spaceCount(tester), '1');
      expect(find.widgetWithText(NoteRow, 'Private note'), findsOneWidget);
      expect(openNoteBody(tester), 'Private note');
      expect(
        find.byKey(const ValueKey('sidebar-hidden-locks-again')),
        findsOneWidget,
      );

      // Pressed again, it leaves Hidden, and Hidden locks behind it.
      await pressShortcut(tester, hiddenShortcut);
      expect(find.widgetWithText(NoteRow, 'Private note'), findsNothing);
      await showInFilter(tester, NotesShow.hidden);
      expect(gate.unlockCalls, 2, reason: 'entering again must authenticate');
      expect(find.widgetWithText(NoteRow, 'Private note'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(NoteRow, 'Private note'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(NoteRow, 'Private note'), findsNothing);
      expect(gate.unlockCalls, 2);
    },
  );

  testWidgets('on a Mac ⌘H is left to the app menu, which hides the app, '
      'from a note and from Hidden Notes, and ⌃⌘H opens Hidden Notes', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await notes.load();
    notes.hide(notes.create(body: 'Private note').id);
    notes.create(body: 'Visible note');
    await pumpApp(tester, hiddenNotesGate: _HiddenGate());
    expect(openNoteField(tester).focusNode.hasFocus, isTrue);

    Future<bool> commandH() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      final handled = await tester.sendKeyDownEvent(LogicalKeyboardKey.keyH);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyH);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      return handled;
    }

    expect(await commandH(), isFalse, reason: 'the menu gets ⌘H');
    expect(spaceTitle(tester), isNot('Hidden'));
    expect(openNoteBody(tester), 'Visible note');

    final hidden = shortcuts.bindingFor(ShortcutAction.toggleHiddenFolder)!;
    expect(hidden.keycapLabel, '⌃⌘H');
    await pressShortcut(tester, hidden);
    expect(spaceTitle(tester), 'Hidden');
    expect(await commandH(), isFalse, reason: 'the menu gets ⌘H');
    expect(spaceTitle(tester), 'Hidden');
  });

  testWidgets("Kapy peeks from the caret once on the app's day, and not in "
      'the next note opened that day', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await notes.load();
    notes.create(body: 'First note');
    notes.create(body: 'Second note');
    await pumpApp(tester);
    final peek = find.byKey(KapyCursorPeek.overlayKey);
    expect(openNoteField(tester).focusNode.hasFocus, isTrue);

    await tester.pump(NoteEditor.kapyPeekIdleDelay);
    await tester.pump();
    expect(peek, findsOneWidget);
    expect(store.data[KapyPeekDay.cursorKey], WritingStreak.dayOf(notes.now()));
    await tester.pump(KapyCursorPeek.defaultDuration);
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(NoteRow, 'First note'));
    await tester.pumpAndSettle();
    expect(openNoteBody(tester), 'First note');
    await tester.tap(
      find.descendant(of: find.byType(NoteEditor), matching: noteField),
    );
    await tester.pumpAndSettle();
    expect(openNoteField(tester).focusNode.hasFocus, isTrue);
    await tester.pump(NoteEditor.kapyPeekIdleDelay);
    await tester.pump();
    expect(peek, findsNothing);
  });

  for (final width in [400.0, 900.0, 1280.0]) {
    testWidgets('no notice lies over Quick find at ${width.toInt()} wide: '
        "Focus mode's waits, its time paused, and comes back with its Undo, "
        'and one that comes while Quick find is open waits too', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      Toast.debugAnimateLifetimeInTests = true;
      addTearDown(() => Toast.debugAnimateLifetimeInTests = false);
      await notes.load();
      notes.create(body: 'Lisbon trip\nFlights 420');
      await pumpApp(tester, size: Size(width, 760));
      final notice = find.byKey(const ValueKey('toast-surface'));
      final quickFind = find.byType(CommandMenu);

      /// Pumps for [time] a frame at a time, and at every frame no notice
      /// on screen overlaps Quick find.
      Future<void> watch(Duration time) async {
        const frame = Duration(milliseconds: 100);
        for (var gone = Duration.zero; gone < time; gone += frame) {
          await tester.pump(frame);
          if (notice.hitTestable().evaluate().isEmpty) continue;
          if (quickFind.evaluate().isEmpty) continue;
          expect(
            tester.getRect(notice).overlaps(tester.getRect(quickFind)),
            isFalse,
            reason: 'a notice over Quick find at $gone',
          );
        }
      }

      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.focusMode)!,
        settle: false,
      );
      await watch(const Duration(milliseconds: 300));
      expect(prefs.focusMode, isTrue);
      expect(notice.hitTestable(), findsOneWidget);

      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.findNotes)!,
        settle: false,
      );
      await watch(const Duration(seconds: 1));
      expect(quickFind, findsOneWidget);
      expect(notice.hitTestable(), findsNothing);
      // Longer than the notice has, which stands still meanwhile.
      await watch(Toast.actionLifetime + const Duration(seconds: 2));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await watch(const Duration(seconds: 1));
      expect(quickFind, findsNothing);
      expect(prefs.focusMode, isTrue);
      expect(notice.hitTestable(), findsOneWidget);
      await tester.tap(find.text('Undo').hitTestable());
      await watch(const Duration(milliseconds: 300));
      expect(prefs.focusMode, isFalse, reason: 'its Undo still works');

      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.findNotes)!,
        settle: false,
      );
      await watch(const Duration(seconds: 1));
      Toast.show(tester.element(quickFind), 'Copied');
      await watch(const Duration(seconds: 1));
      expect(notice.hitTestable(), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await watch(const Duration(seconds: 1));
      expect(quickFind, findsNothing);
      expect(find.text('Copied').hitTestable(), findsOneWidget);
      await watch(Toast.plainLifetime + const Duration(seconds: 1));
    });
  }

  testWidgets('Hidden shows no tabs, and leaving it brings the tabs back as '
      'they were (KAPY-129)', (tester) async {
    notes = NotesStore(store, now: noonClock());
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await notes.load();
    final first = notes.create(body: 'First note');
    final second = notes.create(body: 'Second note');
    notes.hide(notes.create(body: 'Private note').id);
    store.data[EditorWorkspace.storeKey] = {
      'tabs': [
        for (final note in [first, second])
          {
            'panes': [note.id],
          },
      ],
      'tab': 0,
      'day': WritingStreak.dayOf(notes.now()),
    };
    await pumpApp(
      tester,
      size: const Size(1400, 800),
      hiddenNotesGate: _HiddenGate(),
    );
    List<String> titles() => [
      for (final tab in tester.widget<NoteTabRow>(find.byType(NoteTabRow)).tabs)
        tab.title,
    ];
    expect(titles(), ['First note', 'Second note']);
    expect(openNoteBody(tester), 'First note');

    final shortcut = shortcuts.bindingFor(ShortcutAction.toggleHiddenFolder)!;
    await pressShortcut(tester, shortcut);
    expect(spaceTitle(tester), 'Hidden');
    expect(find.byType(NoteTabRow), findsNothing);
    expect(openNoteBody(tester), 'Private note');

    await pressShortcut(tester, shortcut);
    expect(find.byType(NoteTabRow), findsOneWidget);
    expect(titles(), ['First note', 'Second note']);
    expect(openNoteBody(tester), 'First note');
  });

  testWidgets('desktop Settings can list Hidden in the notes filter', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await notes.load();
    final private = notes.create(body: 'Private note');
    notes.hide(private.id);
    prefs.load();
    prefs.hiddenFolderVisible = false;
    await pumpApp(tester);

    expect(prefs.hiddenFolderVisible, isFalse);
    await tester.tap(find.byKey(const ValueKey('notes-view')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notes-filter-hidden')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('notes-filter-all')));
    await tester.pumpAndSettle();

    await openSettings(tester, section: SettingsSection.privacy);
    final toggle = find.byKey(const ValueKey('hidden-notes-sidebar-toggle'));
    final settingsScrollable = find
        .ancestor(of: toggle, matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(
      toggle,
      180,
      scrollable: settingsScrollable,
    );
    expect(
      find.descendant(
        of: toggle,
        matching: find.textContaining(
          shortcuts.bindingFor(ShortcutAction.toggleHiddenFolder)!.keycapLabel,
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(prefs.hiddenFolderVisible, isTrue);

    await tester.tap(find.byKey(const ValueKey('settings-done')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('notes-view')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notes-filter-hidden')), findsOneWidget);
  });

  group("a note's calculations switch (KAP-601)", () {
    final calculations = find.byKey(const ValueKey('note-calculations'));
    const budget = 'Budget\nrent 1200\nfood 300 + 50\nsalary 9226\ntotal';

    testWidgets(
      'hides and shows the answers and total of the note in front, from its '
      'bar and its More, with every word kept',
      (tester) async {
        asDesktop();
        await pumpApp(tester, size: const Size(1400, 800));
        final note = notes.create(body: budget);
        notes.create(body: 'Plain\nJust words');
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(NoteRow, 'Budget'));
        await tester.pumpAndSettle();
        expect(find.byType(ResultChip), findsWidgets);
        expect(find.byTooltip('Hide results'), findsOneWidget);
        expect(
          find.descendant(
            of: calculations,
            matching: findKapyIcon(KapyIcons.calculatorOutlined),
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<CompactIconButton>(calculations).foregroundColor,
          isNull,
        );

        await tester.tap(calculations);
        await tester.pumpAndSettle();

        expect(notes.calculationsHidden(note.id), isTrue);
        expect(find.byType(ResultChip), findsNothing);
        expect(find.text('10,776'), findsNothing);
        expect(openNoteBody(tester), budget);
        expect(notes.byId(note.id)!.body, budget);
        expect(find.byTooltip('Show results'), findsOneWidget);
        expect(
          tester.widget<CompactIconButton>(calculations).foregroundColor,
          isNotNull,
          reason: 'the off look',
        );

        await tester.tap(find.byKey(const ValueKey('page-more')));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('page-more-calculations')),
            matching: find.text('Show results'),
          ),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('page-more-calculations')));
        await tester.pumpAndSettle();
        expect(notes.calculationsHidden(note.id), isFalse);
        expect(find.byType(ResultChip), findsWidgets);

        await tester.tap(find.widgetWithText(NoteRow, 'Plain'));
        await tester.pumpAndSettle();
        expect(calculations, findsNothing);
        await tester.tap(find.byKey(const ValueKey('page-more')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('page-more-calculations')),
          findsNothing,
        );
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'a calculation typed into a note whose calculations are hidden brings '
      'the struck switch straight away, with no answer',
      (tester) async {
        asDesktop();
        await pumpApp(tester, size: const Size(1400, 800));
        final note = notes.create(body: 'Budget\nJust words');
        notes.setCalculationsHidden(note.id, hidden: true);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(NoteRow, 'Budget'));
        await tester.pumpAndSettle();
        expect(calculations, findsNothing);

        openNoteField(tester).controller.text = 'Budget\nJust words\n2 + 2';
        await tester.pumpAndSettle();

        expect(find.byTooltip('Show results'), findsOneWidget);
        expect(find.byType(ResultChip), findsNothing);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'with answers off for the whole app, no note offers the switch',
      (tester) async {
        asDesktop();
        prefs.resultsVisible = false;
        await pumpApp(tester, size: const Size(1400, 800));
        notes.create(body: budget);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(NoteRow, 'Budget'));
        await tester.pumpAndSettle();
        expect(calculations, findsNothing);
        await tester.tap(find.byKey(const ValueKey('page-more')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('page-more-calculations')),
          findsNothing,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  });

  testWidgets('system image UI does not close an unlocked hidden note', (
    tester,
  ) async {
    await notes.load();
    notes.create(body: 'Visible note');
    final private = notes.create(body: 'Private note');
    notes.hide(private.id);
    final picker = Completer<void>();
    await pumpApp(
      tester,
      hiddenNotesGate: _HiddenGate(),
      imageAcquirer: (_) async {
        await picker.future;
        return const [];
      },
    );

    await showInFilter(tester, NotesShow.hidden);
    expect(openNoteBody(tester), 'Private note');

    await pressShortcut(
      tester,
      shortcuts.bindingFor(ShortcutAction.insertImage)!,
      settle: false,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(openNoteBody(tester), 'Private note');

    picker.complete();
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(NoteRow, 'Private note'), findsNothing);
    // Coming back asks the platform why the app opened, which waits 400 ms.
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'sharing before signing in opens Profile & sync on the sign-in form, and says why',
    (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final syncState = SyncState(store);
      final account = Account(
        auth: FakeAuth(),
        syncApi: (_) =>
            FakeApi(FakeServer(), device: 'device-1', userId: 'user-1'),
        keys: KeyStore(InMemorySecureStore()),
        notes: notes,
        state: syncState,
        store: store,
        tags: TagStore(store),
        tasks: TaskLibrary(
          notes: notes,
          store: store,
          state: syncState,
          storage: MemoryDocStorage(),
        ),
      );
      addTearDown(account.dispose);
      await tester.runAsync(account.restore);
      expect(account.state, AccountState.signedOut);
      await notes.load();
      notes.create(body: 'Trip plan');
      await pumpApp(tester, account: account);

      await pickPageAction(tester, 'share');

      // The sheet, with what needs no account, and Sign in in place of the
      // people and the link.
      expect(find.byKey(const ValueKey('share-copy-text')), findsOneWidget);
      expect(find.byKey(const ValueKey('share-email')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('share-sign-in-button')));
      await tester.pumpAndSettle();

      // Not General: the pane that signs in, and the reason it opened.
      expect(find.byType(SettingsDialog), findsOneWidget);
      expect(find.byKey(const ValueKey('sign-in-continue')), findsOneWidget);
      expect(find.text('Sign in first to share this note'), findsOneWidget);
    },
  );

  testWidgets("a phone's Photos row does not close an unlocked hidden note", (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final library = _HeldLibrary();
    final platform = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = library;
    addTearDown(() => ImagePickerPlatform.instance = platform);
    await notes.load();
    notes.create(body: 'Visible note');
    final private = notes.create(body: 'Private note');
    notes.hide(private.id);
    await pumpApp(
      tester,
      size: const Size(390, 844),
      hiddenNotesGate: _HiddenGate(),
    );
    await showNotesList(tester);
    await showInFilter(tester, NotesShow.hidden);
    await tester.tap(find.widgetWithText(NoteRow, 'Private note'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NoteField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('format-attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attach-photos')));
    await tester.pump();
    expect(library.opened, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(openNoteBody(tester), 'Private note');

    library.held.complete(const []);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(NoteRow, 'Private note'), findsNothing);
    // Coming back asks the platform why the app opened, which waits 400 ms.
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets("a phone's Camera row does not close an unlocked hidden note", (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final held = Completer<List<XFile>>();
    var opened = 0;
    await notes.load();
    notes.create(body: 'Visible note');
    final private = notes.create(body: 'Private note');
    notes.hide(private.id);
    await pumpApp(
      tester,
      size: const Size(390, 844),
      hiddenNotesGate: _HiddenGate(),
      phoneCameraAcquirer: (_) {
        opened++;
        return held.future;
      },
    );
    await showNotesList(tester);
    await showInFilter(tester, NotesShow.hidden);
    await tester.tap(find.widgetWithText(NoteRow, 'Private note'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NoteField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('format-attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attach-camera')));
    await tester.pump();
    expect(opened, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(openNoteBody(tester), 'Private note');

    held.complete(const []);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(NoteRow, 'Private note'), findsNothing);
    // Coming back asks the platform why the app opened, which waits 400 ms.
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('settings does not name a hidden startup note', (tester) async {
    await notes.load();
    final private = notes.create(body: 'Private startup note');
    notes.hide(private.id);
    prefs.load();
    prefs.defaultNoteId = private.id;
    shortcuts.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: SettingsDialog(
          layoutPrefs: prefs,
          shortcuts: shortcuts,
          rates: rates,
          notes: notes,
          section: SettingsSection.general,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final setting = find.byKey(const ValueKey('default-note-setting'));
    expect(
      find.descendant(of: setting, matching: find.text('Last opened note')),
      findsOneWidget,
    );
    expect(find.text('Private startup note'), findsNothing);
  });

  testWidgets('a note is not hidden when credential setup is canceled', (
    tester,
  ) async {
    await notes.load();
    final note = notes.create(body: 'Keep this visible');
    final gate = _HiddenGate(allowConfigure: false);
    await pumpApp(tester, hiddenNotesGate: gate);

    await openNoteActions(tester, note.id);
    await tester.tap(find.byKey(ValueKey('hide-note-${note.id}')));
    await tester.pumpAndSettle();

    expect(gate.configureCalls, 1);
    expect(notes.hiddenNotes, isEmpty);
    expect(notes.notes.single.id, note.id);
  });

  testWidgets('phone note actions open as one labeled bottom sheet', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await notes.load();
    final note = notes.create(body: 'Mobile actions');
    await pumpApp(tester, size: const Size(390, 844));
    await showNotesList(tester);

    expect(find.byKey(ValueKey('pin-note-${note.id}')), findsNothing);
    expect(find.byKey(ValueKey('archive-note-${note.id}')), findsNothing);
    expect(find.byKey(ValueKey('hide-note-${note.id}')), findsNothing);

    await openNoteActions(tester, note.id);

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('Pin note'), findsOneWidget);
    expect(find.text('Archive note'), findsOneWidget);
    expect(find.text('Move to Hidden Notes'), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('pin-note-${note.id}')));
    await tester.pumpAndSettle();
    expect(notes.isPinned(note.id), isTrue);
  });

  testWidgets('puts hiding above Archive note at the bottom, where only '
      'Delete is in the warning colour', (tester) async {
    await pumpApp(tester);
    final note = notes.create(body: 'Menu order');
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(NoteRow, 'Menu order'));
    await tester.pumpAndSettle();
    await openNoteActions(tester, note.id);

    final hide = find.byKey(ValueKey('hide-note-${note.id}'));
    final archive = find.byKey(ValueKey('archive-note-${note.id}'));
    final delete = find.byKey(ValueKey('delete-note-${note.id}'));
    expect(tester.getCenter(hide).dy, lessThan(tester.getCenter(archive).dy));
    expect(tester.getCenter(archive).dy, lessThan(tester.getCenter(delete).dy));

    Color? colour(Finder item) => tester
        .widget<Text>(
          find.descendant(of: item, matching: find.byType(Text)).first,
        )
        .style
        ?.color;
    final red = tester.element(archive).palette.dangerText;
    expect(colour(archive), isNot(red));
    expect(colour(delete), red);
  });

  testWidgets("the list's note menu offers one Share, whose Save as a file "
      'opens the four formats', (tester) async {
    await pumpApp(tester);
    final note = notes.create(body: 'Exported from the list');
    await tester.pumpAndSettle();
    await openNoteActions(tester, note.id);

    expect(find.byKey(ValueKey('export-note-${note.id}')), findsNothing);
    final share = find.byKey(ValueKey('share-note-${note.id}'));
    expect(
      find.descendant(of: share, matching: find.text('Share')),
      findsOneWidget,
    );
    await tester.tap(share);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('share-save-file')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('note-export-chooser')), findsOneWidget);
    for (final label in ['PDF', 'Word document', 'Markdown', 'Plain text']) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('an archived note has no Share in its menu, and Save as a '
      'file in its place opens the four formats', (tester) async {
    await pumpApp(tester);
    final note = notes.create(body: 'Kept for later');
    notes.archive(note.id);
    await tester.pumpAndSettle();
    await showInFilter(tester, NotesShow.archive);
    await openNoteActions(tester, note.id);

    expect(find.byKey(ValueKey('share-note-${note.id}')), findsNothing);
    final save = find.byKey(ValueKey('export-note-${note.id}'));
    expect(
      find.descendant(of: save, matching: find.text('Save as a file')),
      findsOneWidget,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('note-export-chooser')), findsOneWidget);
    for (final label in ['PDF', 'Word document', 'Markdown', 'Plain text']) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('a failed unlock leaves Hidden Notes closed', (tester) async {
    await notes.load();
    final note = notes.create(body: 'Still private');
    notes.hide(note.id);
    final gate = _HiddenGate(allowUnlock: false);
    await pumpApp(tester, hiddenNotesGate: gate);

    await showInFilter(tester, NotesShow.hidden);

    expect(gate.unlockCalls, 1);
    expect(find.widgetWithText(NoteRow, 'Still private'), findsNothing);
    expect(find.text('Hidden Notes is empty'), findsNothing);
  });

  testWidgets('pull filters never reveals locked notes or their tags', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await notes.load();
    notes.create(body: 'Plans');
    final private = notes.create(body: 'Private note');
    final tags = TagStore(store);
    final secret = tags.create('Secret')!;
    tags.addTag(private.id, secret.id);
    notes.hide(private.id);
    final gate = _HiddenGate(allowUnlock: false);
    await pumpApp(
      tester,
      size: const Size(390, 844),
      tags: tags,
      hiddenNotesGate: gate,
    );
    await showNotesList(tester);
    await tester.drag(
      find.widgetWithText(NoteRow, 'Plans'),
      const Offset(0, 140),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone-filter-row')), findsOneWidget);
    expect(find.byKey(ValueKey('phone-tag-${secret.id}')), findsNothing);
    expect(gate.unlockCalls, 0);
    await showInFilter(tester, NotesShow.hidden);
    expect(gate.unlockCalls, 1);
    expect(find.text('Private note'), findsNothing);
    gate.allowUnlock = true;
    await showInFilter(tester, NotesShow.hidden);
    expect(gate.unlockCalls, 2);
    expect(find.widgetWithText(NoteRow, 'Private note'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Private note'), findsNothing);
    expect(find.byKey(ValueKey('phone-tag-${secret.id}')), findsNothing);
  });

  testWidgets('a phone reaches Hidden and Archive from the filter, with no '
      'footer button for them', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await notes.load();
    for (var index = 0; index < 30; index++) {
      notes.create(body: 'Note $index');
    }
    notes.hide(notes.create(body: 'Only private note').id);
    final gate = _HiddenGate();
    await pumpApp(tester, size: const Size(390, 844), hiddenNotesGate: gate);
    await showNotesList(tester);
    final streak = find.byKey(const ValueKey('phone-streak'));
    expect(streak, findsOneWidget);
    await openPhoneFilters(tester);

    expect(find.byKey(const ValueKey('sidebar-hidden-notes')), findsNothing);
    expect(find.byKey(const ValueKey('sidebar-archive')), findsNothing);
    expect(find.text('Archived Notes'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('sidebar-notes-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('notes-filter-hidden')));
    await tester.pumpAndSettle();

    expect(gate.unlockCalls, 1);
    expect(find.widgetWithText(NoteRow, 'Only private note'), findsOneWidget);
    expect(streak, findsNothing);
    expect(find.byKey(const ValueKey('phone-account')), findsNothing);
    expect(find.byKey(const ValueKey('home-title-notes')), findsNothing);

    await openPhoneFilters(tester);
    await tester.tap(find.byKey(const ValueKey('sidebar-notes-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('notes-filter-archive')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('phone-list-title'))).data,
      'Archive',
    );
    expect(streak, findsNothing);
    expect(find.byKey(const ValueKey('phone-account')), findsNothing);
    expect(find.byKey(const ValueKey('home-title-notes')), findsNothing);
  });

  testWidgets('pulling down shows the filters and the list takes the room', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await notes.load();
    notes.create(body: 'A quiet list');
    await pumpApp(tester, size: const Size(390, 844));
    await showNotesList(tester);

    final row = find.byKey(const ValueKey('phone-filter-row'));
    expect(row, findsNothing);
    expect(find.byKey(const ValueKey('phone-filters')), findsNothing);
    final listTop = tester
        .getRect(find.widgetWithText(NoteRow, 'A quiet list'))
        .top;

    await tester.drag(
      find.widgetWithText(NoteRow, 'A quiet list'),
      const Offset(0, 100),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kapy-ask-box')), findsNothing);
    expect(row, findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar-notes-filter')), findsOneWidget);
    expect(
      tester.getRect(find.widgetWithText(NoteRow, 'A quiet list')).top,
      greaterThan(listTop),
      reason: 'the row moved the list down',
    );

    await putPhoneFiltersAway(tester);
    expect(row, findsNothing);
  });

  for (final count in [2, 2000]) {
    testWidgets(
      'pull filters with $count notes: track, settle and scroll away',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        store.data['notes.v1'] = [
          for (var i = 0; i < count; i++)
            {
              'id': 'note-$i',
              'body': 'Note $i',
              'createdAt': 1000 + i,
              'updatedAt': 1000 + i,
            },
        ];
        await pumpApp(tester, size: const Size(390, 844));
        await showNotesList(tester);
        final first = find.byType(NoteRow).first;
        final list = Scrollable.of(tester.element(first)).position;
        final row = find.byKey(const ValueKey('phone-filter-row'));
        final top = tester.getTopLeft(first).dy;
        expect(row, findsNothing);
        final start = tester.getCenter(first);
        Future<TestGesture> drag(double dy) async {
          final gesture = await tester.startGesture(start);
          await gesture.moveBy(Offset(0, dy.sign * 24));
          await tester.pump();
          await gesture.moveBy(Offset(0, dy.sign * 5));
          await gesture.moveBy(Offset(0, dy));
          await tester.pump();
          return gesture;
        }

        final short = await drag(14);
        final part = tester.getTopLeft(first).dy - top;
        expect(part, inInclusiveRange(5, 20));
        await short.up();
        await tester.pumpAndSettle();
        expect(row, findsNothing);
        expect(tester.getTopLeft(first).dy, top);

        final pull = await drag(34);
        expect(tester.getTopLeft(first).dy - top, inInclusiveRange(25, 40));
        await pull.up();
        await tester.pumpAndSettle();
        final height = tester.getSize(row).height;
        expect(tester.getTopLeft(first).dy, closeTo(top + height, 0.1));
        expect(tester.testTextInput.isVisible, isFalse);
        expect(
          find.byKey(const ValueKey('notes-filter-popover')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('kapy-ask-box')), findsNothing);

        final up = await drag(-18);
        expect(tester.getTopLeft(first).dy - top, inInclusiveRange(20, 38));
        expect(list.pixels, 0);
        await up.moveBy(const Offset(0, -110));
        await tester.pump();
        expect(row, findsNothing);
        if (count > 2) expect(list.pixels, greaterThan(65));
        await up.up();
        await tester.pumpAndSettle();
        if (count > 2) {
          final back = await drag(190);
          await back.up();
          await tester.pumpAndSettle();
          expect(list.pixels, 0);
          expect(
            row,
            findsNothing,
            reason: 'returning to the top is not a pull',
          );
        }
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  }

  testWidgets('empty Notes can pull or use the title without motion', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pumpApp(
      tester,
      size: const Size(390, 844),
      textScaler: const TextScaler.linear(2),
    );
    await showNotesList(tester);
    final title = find.byKey(const ValueKey('phone-filter-title'));
    final row = find.byKey(const ValueKey('phone-filter-row'));
    final node = tester.getSemantics(title);
    expect(
      node,
      isSemantics(isButton: true, hasTapAction: true, hint: 'Show filters'),
    );
    node.owner!.performAction(node.id, SemanticsAction.tap);
    await tester.pump();
    expect(row, findsOneWidget);
    expect(tester.getSize(title).height, greaterThanOrEqualTo(44));
    await tester.dragFrom(const Offset(170, 440), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    await tester.dragFrom(const Offset(170, 440), const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sidebar-notes-filter')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notes-filter-popover')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.drag(row, const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(row, findsNothing);
  });

  testWidgets('pull filters at large text: combine tags and clear in one tap', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await notes.load();
    final note = notes.create(body: 'Both tags');
    final tags = TagStore(store);
    final ids = [
      for (final name in ['Work', 'Travel']) tags.create(name)!.id,
    ];
    for (final id in ids) {
      tags.addTag(note.id, id);
    }
    await pumpApp(
      tester,
      size: const Size(320, 720),
      tags: tags,
      textScaler: const TextScaler.linear(2),
    );
    await showNotesList(tester);
    await tester.drag(find.byType(NoteRow).first, const Offset(0, 160));
    await tester.pumpAndSettle();
    Future<void> press(String key) async {
      final target = find.byKey(ValueKey(key));
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await press('sidebar-notes-filter');
    await press('notes-filter-tags');
    for (final id in ids) {
      await press('tag-filter-$id');
    }
    await press('tag-filter-all');
    await press('notes-filter-back');
    await press('notes-filter-done');
    expect(find.byType(NoteRow), findsOneWidget);
    expect(find.text('+1'), findsOneWidget);
    expect(find.text('Work'), findsOneWidget);
    expect(find.textContaining('Filtered:'), findsNothing);
    final name = find.byKey(const ValueKey('notes-filter-chip-open'));
    final before = tester.getRect(phoneFilteredChip);
    await putPhoneFiltersAway(tester);
    expect(tester.getRect(phoneFilteredChip), before);
    expect(tester.getSize(name).shortestSide, greaterThanOrEqualTo(44));
    expect(tester.getSemantics(name).label, contains('Travel'));
    expect(tester.getSemantics(name).label, contains('Work'));
    final clear = find.byKey(const ValueKey('notes-filter-chip-clear'));
    expect(tester.getSize(clear).shortestSide, greaterThanOrEqualTo(44));
    expect(
      tester.getSemantics(clear),
      isSemantics(
        isButton: true,
        label: 'Clear all filters',
        hasTapAction: true,
      ),
    );
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(phoneFilteredChip, findsNothing);
  });

  testWidgets(
    'a long tag picked beyond the edge stays visible on a narrow phone',
    (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await notes.load();
      final note = notes.create(body: 'Plan');
      final tags = TagStore(store);
      const longName = 'A long journey across the ocean';
      final choices = [
        for (final name in ['Travel', 'Work', 'House', 'Design', longName])
          tags.create(name)!,
      ];
      for (final tag in choices) {
        tags.addTag(note.id, tag.id);
      }
      await pumpApp(
        tester,
        size: const Size(320, 720),
        tags: tags,
        textScaler: const TextScaler.linear(2),
      );
      await showNotesList(tester);
      await openPhoneFilters(tester);
      final tag = find.byKey(ValueKey('phone-tag-${choices.last.id}'));
      expect(tester.getRect(tag).left, greaterThan(320));
      await tester.ensureVisible(tag);
      await tester.pumpAndSettle();
      await tester.tap(tag);
      await tester.pumpAndSettle();
      final clear = find.byKey(const ValueKey('notes-filter-chip-clear'));
      expect(find.text(longName), findsOneWidget);
      expect(tester.getRect(phoneFilteredChip).left, 20);
      expect(tester.getRect(clear).right, lessThan(320));
      expect(tester.getSemantics(clear).label, 'Clear $longName');
      await putPhoneFiltersAway(tester);
      await tester.tap(tag);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone-filter-row')), findsOneWidget);
      expect(find.text(longName), findsOneWidget);
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(phoneFilteredChip, findsNothing);
    },
  );

  testWidgets('one selected pill combines No tag and media and clears all', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await notes.load();
    final note = notes.create(body: 'Work meeting');
    notes.create(body: 'Phone call');
    final tags = TagStore(store);
    tags.addTag(note.id, tags.create('Work')!.id);
    await pumpApp(tester, size: const Size(390, 844), tags: tags);
    await showNotesList(tester);
    await openPhoneFilters(tester);
    Future<void> press(String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    await press('sidebar-notes-filter');
    await press('media-filter-Video');
    await press('notes-filter-tags');
    await press('tag-filter-none');
    await press('notes-filter-done');
    final name = find.byKey(const ValueKey('notes-filter-chip-open'));
    expect(tester.getSemantics(name).label, 'No tag, Voice, Image');
    expect(find.text('No tag'), findsOneWidget);
    expect(find.text('+2'), findsOneWidget);
    await putPhoneFiltersAway(tester);
    expect(find.text('No tag'), findsOneWidget);
    expect(find.text('+2'), findsOneWidget);
    await press('notes-filter-chip-clear');
    expect(phoneFilteredChip, findsNothing);
    expect(find.byType(NoteRow), findsNWidgets(2));
  });

  for (final size in [const Size(680, 840), const Size(1100, 800)]) {
    testWidgets('pull filters in the touch list at $size', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await notes.load();
      final note = notes.create(body: 'Spring trip');
      final tags = TagStore(store);
      final tag = tags.create('Travel')!;
      tags.addTag(note.id, tag.id);
      final folders = FolderStore(store);
      await folders.load();
      await pumpApp(tester, size: size, tags: tags, folders: folders);
      final row = find.byKey(const ValueKey('phone-filter-row'));
      final trip = find.widgetWithText(NoteRow, 'Spring trip');
      expect(row, findsNothing);
      await tester.drag(trip, const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
      await tester.tap(find.byKey(ValueKey('phone-tag-${tag.id}')));
      await tester.pumpAndSettle();
      final selected = tester.getRect(phoneFilteredChip);
      expect(
        find.descendant(of: phoneFilteredChip, matching: find.text('Travel')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('Travel')),
        findsNothing,
      );
      expect(selected.center.dy, tester.getRect(row).center.dy);
      await tester.drag(trip, const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(row, findsNothing);
      expect(phoneFilteredChip, findsOneWidget);
      expect(tester.getRect(phoneFilteredChip), selected);
      await tester.tap(find.byKey(const ValueKey('notes-filter-chip-open')));
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('notes-filter-chip-clear')));
      await tester.pumpAndSettle();
      expect(phoneFilteredChip, findsNothing);
      if (size.shortestSide < 720) {
        await putPhoneFiltersAway(tester);
        expect(row, findsNothing);
      } else {
        final work = folders.create('Work')!;
        folders.file([note.id], work.id);
        prefs.foldersShown = true;
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('notebook-row-${work.id}')));
        await tester.pumpAndSettle();
        await tester.drag(
          find.byKey(const ValueKey('notebook-page')),
          const Offset(0, 120),
        );
        await tester.pumpAndSettle();
        expect(row, findsOneWidget);
      }
    });
  }

  testWidgets('a phone keeps its filter row open while a filter narrows the '
      'list, and with the row put away the selected tag opens the '
      'row again and clears the filter', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final tags = TagStore(store);
    final trip = notes.create(body: 'Trip to Kochi');
    notes.create(body: 'Groceries');
    final travel = tags.create('Trip')!;
    tags.addTag(trip.id, travel.id);
    await pumpApp(tester, size: const Size(393, 852), tags: tags);
    await showNotesList(tester);
    await openPhoneFilters(tester);

    final rowShown = find.byKey(const ValueKey('phone-filter-row'));
    final chip = find.byKey(const ValueKey('notes-filter-chip'));
    expect(chip, findsNothing);

    final tag = find.byKey(ValueKey('phone-tag-${travel.id}'));
    final tripRow = find.widgetWithText(NoteRow, 'Trip to Kochi');
    final before = tester.getBottomLeft(rowShown).dy;
    await tester.tap(tag);
    await tester.pumpAndSettle();
    expect(rowShown, findsOneWidget, reason: 'the row stays while it narrows');
    expect(find.text('Trip'), findsOneWidget);
    expect(find.textContaining('Filtered:'), findsNothing);
    expect(tester.getBottomLeft(rowShown).dy, before);
    expect(tester.getRect(chip).center.dy, tester.getRect(rowShown).center.dy);
    final openRect = tester.getRect(chip);
    final filteredTop = tester.getTopLeft(tripRow).dy;
    expect(
      chip,
      findsOneWidget,
      reason: 'clear stays available with the row open',
    );

    await tester.drag(
      find.widgetWithText(NoteRow, 'Trip to Kochi'),
      const Offset(0, -160),
    );
    await tester.pumpAndSettle();
    expect(rowShown, findsNothing);
    expect(chip, findsOneWidget);
    expect(tester.getRect(chip), openRect);
    expect(tester.getTopLeft(tripRow).dy, filteredTop);
    expect(find.text('Trip'), findsOneWidget);
    final name = find.byKey(const ValueKey('notes-filter-chip-open'));
    expect(tester.getSize(name).shortestSide, greaterThanOrEqualTo(44));
    expect(
      tester.getSemantics(name),
      isSemantics(
        isSelected: true,
        isButton: true,
        label: 'Trip',
        hint: 'Show filters',
        hasTapAction: true,
      ),
    );
    expect(find.widgetWithText(NoteRow, 'Groceries'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('notes-filter-chip-open')));
    await tester.pumpAndSettle();
    expect(rowShown, findsOneWidget);
    expect(chip, findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('notes-filter-chip-clear')));
    await tester.pumpAndSettle();
    expect(chip, findsNothing);
    expect(rowShown, findsOneWidget);
    expect(find.widgetWithText(NoteRow, 'Groceries'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('phone-tag-${travel.id}')));
    await tester.pumpAndSettle();
    await putPhoneFiltersAway(tester);
    await tester.tap(find.byKey(const ValueKey('notes-filter-chip-clear')));
    await tester.pumpAndSettle();
    expect(chip, findsNothing);
    expect(find.widgetWithText(NoteRow, 'Groceries'), findsOneWidget);
  });

  testWidgets('a phone says where to find a note after hiding it', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await notes.load();
    final private = notes.create(body: 'Only private note');
    final gate = _HiddenGate();
    await pumpApp(tester, size: const Size(390, 844), hiddenNotesGate: gate);
    await showNotesList(tester);

    await openNoteActions(tester, private.id);
    await tester.tap(find.byKey(ValueKey('hide-note-${private.id}')));
    await tester.pumpAndSettle();

    expect(gate.configureCalls, 1);
    expect(notes.hiddenNotes.single.id, private.id);
    expect(
      find.text(
        'Moved to Hidden Notes. Choose Hidden in the notes filter to find it.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Pull down'), findsNothing);

    await openPhoneFilters(tester);
    await tester.tap(find.byKey(const ValueKey('sidebar-notes-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('notes-filter-hidden')));
    await tester.pumpAndSettle();
    expect(gate.unlockCalls, 1);
    expect(find.widgetWithText(NoteRow, 'Only private note'), findsOneWidget);
  });

  testWidgets('keeps all note actions reachable at the narrowest sidebar', (
    tester,
  ) async {
    await pumpApp(tester);
    final note = notes.create(
      body: 'A title long enough that a narrow list has to cut it short',
    );
    await tester.pumpAndSettle();

    prefs.sidebarWidth = LayoutPrefs.minSidebarWidth;
    await tester.pumpAndSettle();

    // Open it as a reader would, then use the one compact menu for both
    // actions without sacrificing the title to a strip of glyphs.
    await tester.tap(find.byType(NoteRow));
    await tester.pumpAndSettle();

    await openNoteActions(tester, note.id);
    await tester.tap(find.byKey(ValueKey('pin-note-${note.id}')));
    await tester.pumpAndSettle();
    expect(notes.isPinned(note.id), isTrue);

    await openNoteActions(tester, note.id);
    await tester.tap(find.byKey(ValueKey('archive-note-${note.id}')));
    await tester.pumpAndSettle();
    expect(notes.archivedNotes.single.id, note.id);
  });

  group('the archive shortcut', () {
    /// Three notes with the newest open and the caret in it, which is where
    /// "Ready to type on open" leaves it.
    Future<void> openNote(WidgetTester tester, TargetPlatform platform) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpApp(tester);
      for (final body in ['First', 'Second', 'Third']) {
        notes.create();
        notes.updateBody(notes.notes.first.id, body);
      }
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Third'));
      await tester.pumpAndSettle();
    }

    Future<void> press(
      WidgetTester tester,
      LogicalKeyboardKey modifier,
      LogicalKeyboardKey key,
    ) async {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
    }

    testWidgets('is Cmd+Delete on a Mac, and answers with the caret in the '
        'note', (tester) async {
      await openNote(tester, TargetPlatform.macOS);
      expect(
        shortcuts.bindingFor(ShortcutAction.deleteNote)!.keycapLabel,
        '⌘⌫',
      );

      await press(
        tester,
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.backspace,
      );

      expect(notes.archivedNotes.single.title, 'Third');
      expect(notes.notes.map((note) => note.title), ['Second', 'First']);
    });

    testWidgets('is Shift+Delete on Windows', (tester) async {
      await openNote(tester, TargetPlatform.windows);
      expect(
        shortcuts.bindingFor(ShortcutAction.deleteNote)!.keycapLabel,
        'Shift+Delete',
      );

      await press(
        tester,
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.delete,
      );

      expect(notes.archivedNotes.single.title, 'Third');
    });

    testWidgets('moves a note in the archive to Recently deleted at once', (
      tester,
    ) async {
      await openNote(tester, TargetPlatform.macOS);
      for (final note in [...notes.notes]) {
        notes.archive(note.id);
      }
      await tester.pumpAndSettle();
      await showInFilter(tester, NotesShow.archive);
      await tester.tap(find.widgetWithText(NoteRow, 'Third'));
      await tester.pumpAndSettle();

      await press(
        tester,
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.backspace,
      );

      // It goes to Recently deleted, not archived twice.
      expect(find.text('Delete note?'), findsNothing);
      expect(
        notes.archivedNotes.map((note) => note.title),
        unorderedEquals(['First', 'Second']),
      );
      Toast.debugTimeUp();
      await tester.pumpAndSettle();
      expect(notes.trashedNotes.single.title, 'Third');
      expect(notes.tombstones, isEmpty);
    });

    testWidgets('names itself in the row menu', (tester) async {
      await openNote(tester, TargetPlatform.macOS);

      await tester.longPress(find.widgetWithText(NoteRow, 'Third'));
      await tester.pumpAndSettle();

      expect(find.text('Archive note'), findsOneWidget);
      expect(find.text('⌘⌫'), findsOneWidget);
    });

    // The list's menu used to cut "Archive note" to "Archive…" beside its
    // shortcut.
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      testWidgets('names itself in full in the list, as does every other '
          'line, on ${platform.name}', (tester) async {
        await openNote(tester, platform);
        final row = find.widgetWithText(NoteRow, 'Second');
        expect(tester.widget<NoteRow>(row).style, NoteRowStyle.row);

        await tester.longPress(row);
        await tester.pumpAndSettle();

        final lines = find.byType(KapyMenuActionRow);
        final shortcut = shortcuts
            .bindingFor(ShortcutAction.deleteNote)!
            .keycapLabel;
        expect(
          find.descendant(of: lines, matching: find.text('Archive note')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: lines, matching: find.text(shortcut)),
          findsOneWidget,
        );
        for (final line in tester.renderObjectList<RenderParagraph>(
          find.descendant(of: lines, matching: find.byType(RichText)),
        )) {
          expect(
            line.didExceedMaxLines,
            isFalse,
            reason: '"${line.text.toPlainText()}" is cut short',
          );
        }
      });
    }
  });

  group('Print', () {
    const printing = MethodChannel('net.nfet.printing');

    /// The system's print window as the printing plugin reaches it: whether
    /// this device can print, and each document handed to it, with its name
    /// and paper. A job closes at once, as if the person pressed Cancel.
    List<Map<Object?, Object?>> printer(
      WidgetTester tester, {
      bool canPrint = true,
      String? region,
    }) {
      final jobs = <Map<Object?, Object?>>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemRegion.channel,
        (_) async => region,
      );
      messenger.setMockMethodCallHandler(printing, (call) async {
        switch (call.method) {
          case 'printingInfo':
            return {'canPrint': canPrint};
          case 'printPdf':
            final args = call.arguments as Map;
            jobs.add(args);
            scheduleMicrotask(
              () => messenger.handlePlatformMessage(
                printing.name,
                printing.codec.encodeMethodCall(
                  MethodCall('onCompleted', {
                    'job': args['job'],
                    'completed': false,
                  }),
                ),
                (_) {},
              ),
            );
            return 1;
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(printing, null);
        messenger.setMockMethodCallHandler(SystemRegion.channel, null);
      });
      return jobs;
    }

    /// Waits for the note to be read away from the app, which takes real time,
    /// and handed to the print window.
    Future<void> printed(
      WidgetTester tester,
      List<Map<Object?, Object?>> jobs,
    ) async {
      await tester.runAsync(() async {
        for (var wait = 0; wait < 500 && jobs.isEmpty; wait++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
    }

    Future<void> openNote(WidgetTester tester, TargetPlatform platform) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      // The bundled fonts are read for real, which a widget test's clock
      // never lets finish, so they're read ahead, outside it.
      await tester.runAsync(PrintFonts.load);
      await pumpApp(tester);
      notes.create(body: 'Lisbon trip\nFlights 420');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Lisbon trip'));
      await tester.pumpAndSettle();
    }

    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      testWidgets('${platform == TargetPlatform.macOS ? "Cmd" : "Ctrl"}+P '
          'hands the open note to the print window on ${platform.name}', (
        tester,
      ) async {
        final jobs = printer(tester);
        await openNote(tester, platform);
        final binding = shortcuts.bindingFor(ShortcutAction.printNote)!;
        expect(binding.logicalKey, LogicalKeyboardKey.keyP);
        expect(binding.meta, platform == TargetPlatform.macOS);
        expect(binding.control, platform != TargetPlatform.macOS);

        await pressShortcut(tester, binding);
        await printed(tester, jobs);
        expect(jobs.map((job) => job['name']), ['Lisbon trip']);
      });
    }

    testWidgets("Print… sits after Share in the note's menu, shows its keys, "
        'and prints', (tester) async {
      final jobs = printer(tester);
      await openNote(tester, TargetPlatform.macOS);
      await tester.tap(find.byKey(const ValueKey('page-more')));
      await tester.pumpAndSettle();

      final item = find.byKey(const ValueKey('page-more-print'));
      expect(
        find.descendant(of: item, matching: find.text('Print…')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: item, matching: find.text('⌘P')),
        findsOneWidget,
      );
      expect(
        tester.getRect(item).top,
        greaterThan(
          tester.getRect(find.byKey(const ValueKey('page-more-share'))).top,
        ),
      );

      await tester.tap(item);
      await printed(tester, jobs);
      expect(jobs.map((job) => job['name']), ['Lisbon trip']);
    });

    testWidgets("the note's menu has no Export… beside Share, whose Save as a "
        'file opens the four formats', (tester) async {
      await openNote(tester, TargetPlatform.macOS);
      await tester.tap(find.byKey(const ValueKey('page-more')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('page-more-export')), findsNothing);
      expect(find.text('Export…'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('page-more-share')));
      await tester.pumpAndSettle();
      // On a Mac it's in More, with Other apps….
      await tester.tap(find.byKey(const ValueKey('share-out-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('share-save-file')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('note-export-chooser')), findsOneWidget);
      for (final label in ['PDF', 'Word document', 'Markdown', 'Plain text']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('note-export-share')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('note-export-chooser')), findsNothing);
    });

    for (final (region, paper, name) in [
      ('US', PdfPageFormat.letter, 'Letter'),
      ('IN', PdfPageFormat.a4, 'A4'),
      (null, PdfPageFormat.a4, 'A4'),
    ]) {
      testWidgets('the print window starts on $name where the region is '
          '$region', (tester) async {
        final jobs = printer(tester, region: region);
        await openNote(tester, TargetPlatform.macOS);
        await pressShortcut(
          tester,
          shortcuts.bindingFor(ShortcutAction.printNote)!,
        );
        await printed(tester, jobs);
        expect(jobs.single['width'], paper.width);
        expect(jobs.single['height'], paper.height);
      });
    }

    testWidgets("a device that can't print says so, and opens nothing", (
      tester,
    ) async {
      final jobs = printer(tester, canPrint: false);
      await openNote(tester, TargetPlatform.linux);
      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.printNote)!,
      );
      await tester.pumpAndSettle();

      expect(find.text("This device can't print"), findsOneWidget);
      expect(jobs, isEmpty);
      Toast.debugTimeUp();
      await tester.pumpAndSettle();
    });

    testWidgets('with no note open, Print does nothing', (tester) async {
      final jobs = printer(tester);
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpApp(tester);
      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.printNote)!,
      );
      await tester.pumpAndSettle();
      expect(jobs, isEmpty);
      expect(find.text("This device can't print"), findsNothing);
    });
  });

  group('the Delete key in the notes list', () {
    /// The app with the notes list holding the keyboard.
    ///
    /// "Ready to type on open" is what decides where the keyboard goes when a
    /// note is opened: on, and opening one puts the caret in it, which is
    /// where a Delete belongs to the text. Off, and the list keeps it — which
    /// is the state these are about, and the one a click on the note already
    /// open leaves behind with the setting on.
    Future<void> listHasTheKeyboard(
      WidgetTester tester, {
      TargetPlatform platform = TargetPlatform.macOS,
    }) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data['readyToTypeOnOpen.v1'] = false;
      await pumpApp(tester);
    }

    /// Three notes, newest first, with the list showing them.
    Future<void> threeNotes(
      WidgetTester tester, {
      TargetPlatform platform = TargetPlatform.macOS,
    }) async {
      await listHasTheKeyboard(tester, platform: platform);
      for (final body in ['First', 'Second', 'Third']) {
        notes.create();
        notes.updateBody(notes.notes.first.id, body);
      }
      await tester.pumpAndSettle();
    }

    /// [key] with [modifiers] held: the archive shortcut, Cmd+Delete on a
    /// Mac, unless a test says otherwise.
    Future<void> chord(
      WidgetTester tester, {
      List<LogicalKeyboardKey> modifiers = const [LogicalKeyboardKey.metaLeft],
      LogicalKeyboardKey key = LogicalKeyboardKey.backspace,
    }) async {
      for (final modifier in modifiers) {
        await tester.sendKeyDownEvent(modifier);
      }
      await tester.sendKeyEvent(key);
      for (final modifier in modifiers.reversed) {
        await tester.sendKeyUpEvent(modifier);
      }
      await tester.pumpAndSettle();
    }

    testWidgets('never archives the clicked note on its own', (tester) async {
      await threeNotes(tester);

      await tester.tap(find.widgetWithText(NoteRow, 'Third'));
      await tester.pumpAndSettle();
      // Both keys a Mac calls delete: the big one and fn+delete. Nothing on
      // screen says the list has the keyboard, so either one may have been
      // meant for the note's text.
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();

      expect(notes.archivedNotes, isEmpty);
      expect(notes.notes.map((note) => note.title), [
        'Third',
        'Second',
        'First',
      ]);
      expect(find.text('Moved to Archive'), findsNothing);
    });

    testWidgets('archives the clicked note with Cmd+Delete, and the next one '
        'after it', (tester) async {
      await threeNotes(tester);

      await tester.tap(find.widgetWithText(NoteRow, 'Third'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Second'));
      await tester.pumpAndSettle();
      await chord(tester);

      expect(notes.archivedNotes.single.title, 'Second');
      expect(find.text('Moved to Archive'), findsOneWidget);

      // The list keeps the keyboard: archiving the open note closes its tab
      // and hands the caret to the tab that takes its place, and the next
      // press must still be the list's and not that editor's. A Delete is
      // nobody's there, so the note now open keeps every letter.
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(notes.notes.map((note) => note.title), ['Third', 'First']);

      await chord(tester);
      expect(
        notes.archivedNotes.map((note) => note.title),
        unorderedEquals(['Third', 'Second']),
      );
      expect(notes.notes.single.title, 'First');
    });

    testWidgets('answers Shift+Delete on Windows, and not Delete on its own', (
      tester,
    ) async {
      await threeNotes(tester, platform: TargetPlatform.windows);

      await tester.tap(find.widgetWithText(NoteRow, 'Third'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(notes.archivedNotes, isEmpty);

      await chord(
        tester,
        modifiers: const [LogicalKeyboardKey.shiftLeft],
        key: LogicalKeyboardKey.delete,
      );
      expect(notes.archivedNotes.single.title, 'Third');
    });

    testWidgets('follows the archive shortcut when it is changed or cleared', (
      tester,
    ) async {
      await threeNotes(tester);
      shortcuts.update(
        ShortcutAction.deleteNote,
        const ShortcutBinding(
          logicalKey: LogicalKeyboardKey.backspace,
          physicalKey: PhysicalKeyboardKey.backspace,
          meta: true,
          shift: true,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(NoteRow, 'Third'));
      await tester.pumpAndSettle();
      await chord(tester);
      expect(notes.archivedNotes, isEmpty);

      const cmdShift = [
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.shiftLeft,
      ];
      await chord(tester, modifiers: cmdShift);
      expect(notes.archivedNotes.single.title, 'Third');

      shortcuts.clear(ShortcutAction.deleteNote);
      await tester.pumpAndSettle();
      await chord(tester, modifiers: cmdShift);
      await chord(tester);
      expect(notes.archivedNotes, hasLength(1));
    });

    testWidgets('leaves the note alone once the editor has the keyboard', (
      tester,
    ) async {
      await threeNotes(tester);

      // The list first, so this is the press that has to go back to being a
      // character: clicking into the note is what hands the keyboard over.
      await tester.tap(find.widgetWithText(NoteRow, 'Third'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: find.byType(NoteEditor), matching: noteField),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();

      expect(notes.archivedNotes, isEmpty);
      expect(notes.notes.first.title, 'Third');
    });

    testWidgets('leaves the note alone while search has the keyboard', (
      tester,
    ) async {
      await threeNotes(tester);
      await tester.tap(find.widgetWithText(NoteRow, 'Third'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('kapy-page-bar')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'Third',
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();

      expect(notes.archivedNotes, isEmpty);
      expect(notes.notes, hasLength(3));
    });

    testWidgets('stops when the list has nothing left to archive', (
      tester,
    ) async {
      await listHasTheKeyboard(tester);
      notes.create(body: 'Only');
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(NoteRow, 'Only'));
      await tester.pumpAndSettle();
      await chord(tester);
      expect(notes.notes, isEmpty);

      // The list still holds the keyboard, and now has nothing to answer
      // with. Pressing again must be a press that does nothing.
      await chord(tester);
      expect(notes.notes, isEmpty);
      expect(notes.archivedNotes, hasLength(1));
    });

    testWidgets('moves an archived note to Recently deleted', (tester) async {
      await threeNotes(tester);
      for (final note in [...notes.notes]) {
        notes.archive(note.id);
      }
      await tester.pumpAndSettle();
      await showInFilter(tester, NotesShow.archive);

      await tester.tap(find.widgetWithText(NoteRow, 'Third'));
      await tester.pumpAndSettle();
      // Delete on its own asks nothing here either.
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(find.text('Delete note?'), findsNothing);

      expect(notes.archivedNotes, hasLength(3));

      await chord(tester);
      expect(find.text('Delete note?'), findsNothing);
      expect(
        notes.archivedNotes.map((note) => note.title),
        unorderedEquals(['First', 'Second']),
      );
      Toast.debugTimeUp();
      await tester.pumpAndSettle();
      expect(notes.trashedNotes.single.title, 'Third');
      expect(notes.tombstones, isEmpty);
    });
  });

  testWidgets('sidebar arrows scrub notes until Right enters the editor', (
    tester,
  ) async {
    await pumpApp(tester);
    for (final body in ['First', 'Second', 'Third']) {
      notes.create(body: body);
    }
    await tester.pumpAndSettle();

    String selectedTitle() => tester
        .widgetList<NoteRow>(find.byType(NoteRow))
        .singleWhere((row) => row.selected)
        .note
        .title;
    List<String> rowTitles() => tester
        .widgetList<NoteRow>(find.byType(NoteRow))
        .map((row) => row.note.title)
        .toList();

    await tester.tap(find.widgetWithText(NoteRow, 'Second'));
    await tester.pumpAndSettle();
    expect(selectedTitle(), 'Second');
    expect(rowTitles(), ['Third', 'Second', 'First']);
    expect(openNoteField(tester).focusNode.hasFocus, isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(selectedTitle(), 'Third');
    expect(rowTitles(), ['Third', 'Second', 'First']);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(selectedTitle(), 'Second');

    // The first arrow keeps the keyboard with the list, so another arrow can
    // continue the walk without another click.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(selectedTitle(), 'Third');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final editor = openNoteField(tester);
    expect(editor.focusNode.hasFocus, isTrue);
    expect(editor.controller.selection.isCollapsed, isTrue);
    expect(rowTitles(), ['Third', 'Second', 'First']);
  });

  group('deleting from the archive', () {
    /// Three notes, all archived, with the archive open.
    Future<List<Note>> openArchive(WidgetTester tester) async {
      await pumpApp(tester);
      for (final body in ['First', 'Second', 'Third']) {
        notes.create();
        notes.updateBody(notes.notes.first.id, body);
      }
      await tester.pumpAndSettle();
      for (final note in [...notes.notes]) {
        notes.archive(note.id);
      }
      await tester.pumpAndSettle();
      await showInFilter(tester, NotesShow.archive);
      return notes.archivedNotes;
    }

    Future<void> confirm(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('confirm-delete')));
      await tester.pumpAndSettle();
    }

    testWidgets('the way into the archive is named beside its box', (
      tester,
    ) async {
      await pumpApp(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notes-view')));
      await tester.pumpAndSettle();

      // A bare box once sent people looking for a delete, so the word is
      // what this pins. The View menu's rows are words alone (KAP-408).
      final entry = find.byKey(const ValueKey('notes-filter-archive'));
      expect(entry, findsOneWidget);
      expect(
        find.descendant(of: entry, matching: find.text('Archive')),
        findsOneWidget,
      );
    });

    testWidgets('a note in the archive moves to Recently deleted', (
      tester,
    ) async {
      final archived = await openArchive(tester);
      final third = archived.firstWhere((note) => note.title == 'Third');
      // Row actions only show on the row under the pointer or the open one,
      // so open it first, exactly as a reader would.
      await tester.tap(find.widgetWithText(NoteRow, 'Third'));
      await tester.pumpAndSettle();

      await openNoteActions(tester, third.id);
      await tester.tap(find.byKey(ValueKey('delete-note-${third.id}')));
      await tester.pumpAndSettle();
      expect(find.text('Delete note?'), findsNothing);

      expect(
        notes.archivedNotes.map((note) => note.title),
        unorderedEquals(['First', 'Second']),
      );
      expect(find.text('Moved to Recently deleted'), findsOneWidget);
      Toast.debugTimeUp();
      await tester.pumpAndSettle();
      expect(notes.trashedNotes.single.id, third.id);
      expect(notes.tombstones, isEmpty);
    });

    testWidgets('backing out of the question, when asked for, keeps the '
        'note', (tester) async {
      final archived = await openArchive(tester);
      prefs.askBeforeDeleting = true;
      await openNoteActions(tester, archived.first.id);
      await tester.tap(
        find.byKey(ValueKey('delete-note-${archived.first.id}')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(notes.archivedNotes, hasLength(3));
      expect(notes.tombstones, isEmpty);
    });

    testWidgets('delete all moves it to Recently deleted in one go', (
      tester,
    ) async {
      await openArchive(tester);

      await tester.tap(find.byKey(const ValueKey('archive-delete-all')));
      await tester.pumpAndSettle();
      expect(find.text('Delete all archived notes?'), findsOneWidget);
      await confirm(tester);

      expect(notes.archivedNotes, isEmpty);
      expect(find.text('Moved 3 notes to Recently deleted'), findsOneWidget);
      Toast.debugTimeUp();
      await tester.pumpAndSettle();
      expect(notes.trashedNotes, hasLength(3));
      expect(notes.tombstones, isEmpty);
      // The notes that were never archived are untouched.
      expect(notes.notes, isEmpty);
    });

    testWidgets('several can be picked and restored together', (tester) async {
      final archived = await openArchive(tester);

      await tester.tap(find.byKey(const ValueKey('archive-start-selecting')));
      await tester.pumpAndSettle();
      // Picking replaces opening: the row's own actions are gone while it is
      // a checkbox.
      expect(
        find.byKey(ValueKey('delete-note-${archived.first.id}')),
        findsNothing,
      );

      await tester.tap(find.widgetWithText(NoteRow, 'First'));
      await tester.tap(find.widgetWithText(NoteRow, 'Second'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('picked-restore')));
      await tester.pumpAndSettle();

      expect(
        notes.notes.map((note) => note.title),
        unorderedEquals(['First', 'Second']),
      );
      expect(notes.archivedNotes.single.title, 'Third');
      expect(find.text('2 notes restored'), findsOneWidget);
    });

    testWidgets('several can be picked and deleted together', (tester) async {
      await openArchive(tester);

      await tester.tap(find.byKey(const ValueKey('archive-start-selecting')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pick-all')));
      await tester.pumpAndSettle();
      expect(find.text('3 selected'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('picked-delete')));
      await tester.pumpAndSettle();
      expect(find.text('Delete 3 notes?'), findsNothing);

      expect(notes.archivedNotes, isEmpty);
      Toast.debugTimeUp();
      await tester.pumpAndSettle();
      expect(notes.trashedNotes, hasLength(3));
      expect(notes.tombstones, isEmpty);
    });

    testWidgets('leaving the archive puts the picking away', (tester) async {
      await openArchive(tester);
      await tester.tap(find.byKey(const ValueKey('archive-start-selecting')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'First'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('rail-notes')));
      await tester.pumpAndSettle();
      await showInFilter(tester, NotesShow.archive);

      // Back to opening notes, with nothing held over from last time.
      expect(find.text('1 selected'), findsNothing);
      expect(
        find.byKey(const ValueKey('archive-start-selecting')),
        findsOneWidget,
      );
    });

    testWidgets('the strip still fits a sidebar dragged to its narrowest', (
      tester,
    ) async {
      await openArchive(tester);
      prefs.sidebarWidth = LayoutPrefs.minSidebarWidth;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('archive-start-selecting')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pick-all')));
      await tester.pumpAndSettle();

      // Four actions and a count in 150pt, which is as narrow as the pane goes.
      expect(tester.takeException(), isNull);
      expect(find.text('3 selected'), findsOneWidget);
      expect(find.byKey(const ValueKey('picked-delete')), findsOneWidget);
    });

    testWidgets('the ordinary list has no Delete all: a note is deleted from '
        'its own menu', (tester) async {
      await pumpApp(tester);
      notes.create();
      notes.updateBody(notes.notes.first.id, 'Keep me');
      await tester.pumpAndSettle();

      final note = notes.notes.single;
      expect(find.byKey(const ValueKey('archive-delete-all')), findsNothing);
      final mouse = await hoverNote(tester, note.id);
      expect(find.byKey(ValueKey('note-actions-${note.id}')), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('note-actions-${note.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('delete-note-${note.id}')), findsOneWidget);
      await mouse.removePointer();
    });
  });

  group('compact editor', () {
    testWidgets(
      'puts results at the ends of lines in a narrow desktop window',
      (tester) async {
        store.data['notes.v1'] = [
          {
            'id': 'desktop-compact',
            'body': 'Compact budget\n6 * 7',
            'createdAt': 1000,
            'updatedAt': 1000,
          },
        ];

        await pumpApp(tester, size: const Size(600, 630));

        expect(find.widgetWithText(ResultChip, '42'), findsOneWidget);
        expect(find.byType(ResultLeader), findsWidgets);
        // The writing keeps the whole pane: nothing beside it but its margin.
        final field = tester.getRect(noteField);
        final pane = tester.getRect(find.byType(NoteEditor));
        expect(
          pane.right - field.right,
          lessThanOrEqualTo(EditorMetrics.padding.right),
        );
      },
    );

    testWidgets(
      'Windows keeps the results shortcut at its minimum client width',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        store.data['notes.v1'] = [
          {
            'id': 'windows-minimum',
            'body': 'Minimum window\n6 * 7',
            'createdAt': 1000,
            'updatedAt': 1000,
          },
        ];

        // The Windows frame consumes a few pixels of the native minimum
        // width, so Flutter can receive a client area just below the minimum.
        await pumpApp(
          tester,
          size: Size(LayoutPrefs.minimumWindowSize.width - 12, 630),
        );

        expect(find.widgetWithText(ResultChip, '42'), findsOneWidget);
        await pressShortcut(
          tester,
          shortcuts.bindingFor(ShortcutAction.toggleResults)!,
        );

        expect(prefs.resultsVisible, isFalse);
        expect(find.byType(ResultChip), findsNothing);
      },
    );

    testWidgets('the results key says the results are hidden, with Show to '
        'bring them back (KAP-1049)', (tester) async {
      store.data['notes.v1'] = [
        {
          'id': 'budget',
          'body': 'Budget\n6 * 7',
          'createdAt': 1000,
          'updatedAt': 1000,
        },
      ];
      await pumpApp(tester);
      final key = shortcuts.bindingFor(ShortcutAction.toggleResults)!;

      await pressShortcut(tester, key);
      expect(prefs.resultsVisible, isFalse);
      expect(find.text('Results hidden'), findsOneWidget);
      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
      expect(prefs.resultsVisible, isTrue);
      expect(find.widgetWithText(ResultChip, '42'), findsOneWidget);

      await pressShortcut(tester, key);
      expect(find.text('Results hidden'), findsOneWidget);
      await pressShortcut(tester, key);
      await tester.pumpAndSettle();
      expect(prefs.resultsVisible, isTrue);
      expect(
        find.text('Results hidden'),
        findsNothing,
        reason: 'shown again by the key, the toast goes',
      );
    });

    testWidgets("Settings search says how to show results: the key, or "
        "where to choose one when it has none", (tester) async {
      await pumpApp(tester);
      await openSettings(tester, section: SettingsSection.notes);
      final field = find.byKey(const ValueKey('settings-search'));
      final key = shortcuts.bindingFor(ShortcutAction.toggleResults)!;

      await tester.enterText(field, 'results');
      await tester.pumpAndSettle();
      expect(find.text('Press ${key.keycapLabel} on the page'), findsOneWidget);

      shortcuts.clear(ShortcutAction.toggleResults);
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      await tester.enterText(field, 'results');
      await tester.pumpAndSettle();
      expect(
        find.text('Choose keys for Toggle results in Shortcuts'),
        findsOneWidget,
      );
    });

    testWidgets('keeps results beside their lines on phones', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data['notes.v1'] = [
        {
          'id': 'phone-compact',
          'body': 'Phone budget\n6 * 7',
          'createdAt': 1000,
          'updatedAt': 1000,
        },
      ];

      await pumpApp(tester, size: const Size(420, 800));

      expect(find.widgetWithText(ResultChip, '42'), findsOneWidget);
      expect(find.byType(ResultLeader), findsNothing);
    });

    testWidgets('the phone notes filter is a 44 pt target', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpApp(tester, size: const Size(390, 844));
      await showNotesList(tester);
      await openPhoneFilters(tester);

      final filter = find.byKey(const ValueKey('sidebar-notes-filter'));
      expect(filter, findsOneWidget);
      expect(tester.getSize(filter).height, greaterThanOrEqualTo(44));
    });

    testWidgets('gives prose-only phone notes the full writing width', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data['notes.v1'] = [
        {
          'id': 'phone-prose',
          'body': 'Field notes\nA quiet place to keep the whole thought.',
          'createdAt': 1000,
          'updatedAt': 1000,
        },
      ];

      await pumpApp(tester, size: const Size(420, 800));

      final editable = tester.getRect(noteField);
      expect(
        editable.width,
        greaterThan(350),
        reason: 'an empty results rail must not consume a third of the note',
      );
    });

    testWidgets('does not reserve an empty results rail on tablets', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data['notes.v1'] = [
        {
          'id': 'tablet-journal',
          'body': 'September 2\nA calm place to keep the whole day.',
          'createdAt': 1000,
          'updatedAt': 1000,
        },
      ];
      // Ready to type, which a tablet is only when switched on (KAP-1049).
      store.data['readyToTypeOnOpen.v1'] = true;

      await pumpApp(tester, size: const Size(1100, 760));

      expect(find.byType(ResultLeader), findsNothing);
      final field = tester.widget<NoteField>(
        find.descendant(of: find.byType(NoteEditor), matching: noteField),
      );
      expect(
        field.controller.text,
        'September 2\nA calm place to keep the whole day.\n\n',
      );
      expect(
        field.controller.selection.baseOffset,
        field.controller.text.length,
      );
      expect(field.focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    });

    testWidgets('keeps complete currency results visible on a wide phone', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data['rates.v1'] = RateSnapshot(
        base: 'USD',
        date: '02 Sep 2026',
        fetchedAt: DateTime(2026, 9, 2, 12),
        rates: const {'EUR': 0.86},
        provider: RateProvider.frankfurter,
      ).toJson();
      store.data['notes.v1'] = [
        {
          'id': 'phone-currency',
          'body': 'Trip total\namount = 2288 eur',
          'createdAt': 1000,
          'updatedAt': 1000,
        },
      ];

      await pumpApp(tester, size: const Size(440, 956));

      final result = find.descendant(
        of: find.byType(ResultChip),
        matching: find.text('2,288.00 EUR'),
      );
      expect(result, findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(result).didExceedMaxLines,
        isFalse,
        reason: 'the live result is the primary payoff and must not ellipsize',
      );
    });

    testWidgets('raises the formatting bar over the phone keyboard', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data['readyToTypeOnOpen.v1'] = true;
      store.data['notes.v1'] = [
        {
          'id': 'phone-footer',
          'body': 'Phone budget\n6 * 7',
          'createdAt': 1000,
          'updatedAt': 1000,
        },
      ];

      await pumpApp(tester, size: const Size(320, 720));

      final bar = find.byKey(const ValueKey('phone-format-bar'));
      expect(bar, findsNothing);
      expect(find.byType(NoteFooter), findsNothing);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();

      expect(bar, findsOneWidget);
      expect(tester.getRect(bar).bottom, closeTo(720 - 300 - 6, 0.01));
      // Settings is at the end of the list's bar, not under the thumb that
      // is writing.
      expect(find.byKey(const ValueKey('note-settings')), findsNothing);
      expect(
        tester
            .widget<SingleChildScrollView>(
              find.byKey(const ValueKey('phone-format-scroll')),
            )
            .scrollDirection,
        Axis.horizontal,
      );
      expect(openNoteField(tester).focusNode.hasFocus, isTrue);

      // A "/" on a new line opens Commands, which hides the keyboard.
      openNoteField(tester).controller.selection =
          const TextSelection.collapsed(offset: 18);
      await tester.pump();
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'Phone budget\n6 * 7\n/',
          selection: TextSelection.collapsed(offset: 20),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('slash-command-menu')), findsOneWidget);

      const commandOrder = [
        'checklist',
        'bulletedList',
        'numberedList',
        'heading1',
        'heading2',
        'heading3',
      ];
      final commandTops = [
        for (final command in commandOrder)
          tester.getTopLeft(find.byKey(ValueKey('slash-command-$command'))).dy,
      ];
      for (var index = 1; index < commandTops.length; index++) {
        expect(commandTops[index], greaterThan(commandTops[index - 1]));
      }

      await tester.drag(
        find.byKey(const ValueKey('slash-command-list')),
        const Offset(0, -260),
      );
      await tester.pumpAndSettle();
      const finalCommandOrder = [
        'quote',
        'codeBlock',
        'formula',
        'table',
        'divider',
      ];
      final finalCommandTops = [
        for (final command in finalCommandOrder)
          tester.getTopLeft(find.byKey(ValueKey('slash-command-$command'))).dy,
      ];
      for (var index = 1; index < finalCommandTops.length; index++) {
        expect(
          finalCommandTops[index],
          greaterThan(finalCommandTops[index - 1]),
        );
      }
      // The inserts are one row of icons under the list, and a drawing is
      // a note of its own rather than something to insert.
      final inserts = tester.getRect(
        find.byKey(const ValueKey('slash-command-inserts')),
      );
      for (final command in ['image', 'video', 'voiceNote']) {
        final icon = tester.getRect(
          find.byKey(ValueKey('slash-command-$command')),
        );
        expect(icon.center.dy, closeTo(inserts.center.dy, 1));
      }
      expect(find.byKey(const ValueKey('slash-command-drawing')), findsNothing);
    });

    testWidgets('Voice note from the bar\'s attach sheet records into the '
        'open note, at the caret', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      // Notices come and go as they do in the app, so Recording started is
      // not left over Stop.
      Toast.debugAnimateLifetimeInTests = true;
      addTearDown(() => Toast.debugAnimateLifetimeInTests = false);
      final temp = Directory.systemTemp.createTempSync('kapy-attach-voice-');
      addTearDown(() => temp.deleteSync(recursive: true));
      notes = NotesStore(store, blobs: BlobStore(directory: temp));
      final note = notes.create(body: 'Groceries\nOat milk');
      final recorder = FakeVoiceRecorder(writesFile: false);
      final recording = VoiceRecordingController(
        recorder: recorder,
        tempDirectory: temp,
      );
      addTearDown(recording.dispose);
      await pumpApp(tester, size: const Size(393, 852), recording: recording);
      await tester.tap(noteField);
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      openNoteField(tester).controller.selection =
          const TextSelection.collapsed(offset: 9);
      await tester.pump();

      // Starting and delivering are real file work, so the real clock is let
      // run, and the test's clock is pumped for what comes back.
      final notice = find.byKey(const ValueKey('toast-surface'));
      Future<void> until(bool Function() done) async {
        for (var wait = 0; wait < 100 && !done(); wait++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.tap(find.byKey(const ValueKey('format-attach')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('attach-voice')));
      await tester.pump();
      await until(() => recording.isRecording && notice.evaluate().isEmpty);
      expect(recording.session?.noteId, note.id);
      File(
        recorder.startedAt!,
      ).writeAsBytesSync(File('test/fixtures/tone_5s.m4a').readAsBytesSync());

      await tester.tap(find.byKey(const ValueKey('recording-stop')));
      Iterable<NoteVoiceRef> voice() =>
          notes.byId(note.id)!.attachments.whereType<NoteVoiceRef>();
      await until(() => voice().isNotEmpty && notice.evaluate().isEmpty);

      expect(recording.isRecording, isFalse);
      final body = notes.byId(note.id)!.body;
      final at = voice().single.offset;
      expect(body, startsWith('Groceries\n'));
      expect(at, greaterThanOrEqualTo('Groceries\n'.length));
      expect(body.indexOf('Oat milk'), greaterThan(at));
    });

    testWidgets(
      'holds the note above the home indicator and the bar above the keyboard',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        store.data['notes.v1'] = [
          {
            'id': 'home-indicator',
            'body': 'Phone note',
            'createdAt': 1000,
            'updatedAt': 1000,
          },
        ];
        // The strip a phone keeps for its home indicator. Set before pumpApp,
        // which pins the ratio these physical pixels are read at to one and
        // resets the view afterwards.
        tester.view.padding = const FakeViewPadding(bottom: 34);

        await pumpApp(tester, size: const Size(390, 844));

        expect(find.byType(NoteFooter), findsNothing);
        expect(find.byKey(const ValueKey('phone-format-bar')), findsNothing);
        expect(
          tester.getRect(find.byType(NoteEditor)).bottom,
          closeTo(844, 0.01),
        );

        await tester.tap(noteField);
        await tester.pumpAndSettle();
        // The system takes the keyboard's height out of the inset it reports
        // for the home indicator.
        tester.view.padding = FakeViewPadding.zero;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        final bar = tester.getRect(
          find.byKey(const ValueKey('phone-format-bar')),
        );
        expect(bar.height, 44);
        expect(bar.bottom, closeTo(844 - 300 - 6, 0.01));
      },
    );

    testWidgets(
      'with the cursor put back on, opens the last opened note with the '
      'caret and focus at its end',
      (tester) async {
        store.data['readyToTypeOnOpen.v1'] = true;
        store.data['notes.v1'] = [
          {
            'id': 'created-last',
            'body': 'Created last\n2 + 2',
            'createdAt': 3000,
            'updatedAt': 3000,
          },
          {
            'id': 'edited-last',
            'body': 'Edited last\nfirst line\nfinal line',
            'createdAt': 1000,
            'updatedAt': 5000,
          },
        ];
        // Last opened is the default startup behavior.
        store.data['selectedNote.v1'] = 'created-last';
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

        await pumpApp(tester, size: const Size(420, 800));

        expect(find.byType(NoteEditor), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(NoteEditor),
            matching: find.text('Edited last'),
          ),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('phone-tab-edited-last')),
          findsNothing,
          reason: 'a note opened on launch opens alone, not its day',
        );
        expect(find.byType(NoteRow), findsNothing);

        final field = tester.widget<NoteField>(noteField);
        expect(field.controller.text, 'Created last\n2 + 2\n\n');
        expect(notes.byId('created-last')!.body, 'Created last\n2 + 2');
        expect(
          field.controller.selection.baseOffset,
          field.controller.text.length,
        );
        expect(field.focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
      },
    );

    testWidgets('ready-to-type behavior can be disabled on mobile', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data['readyToTypeOnOpen.v1'] = false;
      store.data['notes.v1'] = [
        {
          'id': 'mobile-continue',
          'body': 'Keep my place',
          'createdAt': 1000,
          'updatedAt': 2000,
        },
      ];

      await pumpApp(tester, size: const Size(420, 800));

      final field = tester.widget<NoteField>(noteField);
      expect(field.controller.text, 'Keep my place');
      expect(field.focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    });

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets('a long press on a phone row offers Delete note, which '
          'goes at once with Undo (${platform.name}, KAP-1049)', (
        tester,
      ) async {
        store.data['notes.v1'] = [
          {
            'id': 'first',
            'body': 'First note',
            'createdAt': 1000,
            'updatedAt': 1000,
          },
          {
            'id': 'second',
            'body': 'Second note',
            'createdAt': 2000,
            'updatedAt': 2000,
          },
        ];
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await pumpApp(tester, size: const Size(420, 800));
        await showNotesList(tester);
        await openEarlierCards(tester);

        await tester.longPress(find.widgetWithText(NoteRow, 'First note'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('delete-note-first')),
            matching: find.text('Delete note'),
          ),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('delete-note-first')));
        await tester.pumpAndSettle();
        expect(find.text('Delete note?'), findsNothing);
        expect(find.widgetWithText(NoteRow, 'First note'), findsNothing);
        expect(find.text('Moved to Recently deleted'), findsOneWidget);
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(notes.byId('first')!.isTrashed, isFalse);
        expect(find.widgetWithText(NoteRow, 'First note'), findsOneWidget);

        await tester.longPress(find.widgetWithText(NoteRow, 'First note'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('delete-note-first')));
        await tester.pumpAndSettle();
        Toast.debugTimeUp();
        await tester.pumpAndSettle();
        expect(notes.byId('first')!.isTrashed, isTrue);
        expect(notes.tombstones, isEmpty);
      });
    }

    testWidgets(
      'archive and hidden folders never raise a keyboard on the list',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await notes.load();
        notes.create(body: 'Visible note');
        final archived = notes.create(body: 'Archived note');
        notes.archive(archived.id);
        final hidden = notes.create(body: 'Hidden note');
        notes.hide(hidden.id);

        await pumpApp(
          tester,
          size: const Size(420, 800),
          hiddenNotesGate: _HiddenGate(),
        );
        expect(tester.testTextInput.isVisible, isFalse);
        await tester.tap(noteField);
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);

        await showNotesList(tester);
        expect(tester.testTextInput.isVisible, isFalse);
        tester.testTextInput.log.clear();

        Future<void> choose(String show) async {
          await openPhoneFilters(tester);
          await tester.tap(find.byKey(const ValueKey('sidebar-notes-filter')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(ValueKey('notes-filter-$show')));
          await tester.pumpAndSettle();
        }

        await openPhoneFilters(tester);
        expect(tester.testTextInput.isVisible, isFalse);
        tester.testTextInput.log.clear();
        await choose('archive');
        expect(find.widgetWithText(NoteRow, 'Archived note'), findsOneWidget);
        expect(find.byType(NoteEditor), findsNothing);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(
          tester.testTextInput.log.map((call) => call.method),
          isNot(contains('TextInput.show')),
        );

        tester.testTextInput.log.clear();
        await choose('all');
        await choose('hidden');
        expect(find.widgetWithText(NoteRow, 'Hidden note'), findsOneWidget);
        expect(find.byType(NoteEditor), findsNothing);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(
          tester.testTextInput.log.map((call) => call.method),
          isNot(contains('TextInput.show')),
        );
      },
    );

    testWidgets('takes the formatting bar away with the note it belongs to', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data['notes.v1'] = [
        {
          'id': 'drawer-bar',
          'body': 'Open the list',
          'createdAt': 1000,
          'updatedAt': 1000,
        },
      ];

      await pumpApp(tester, size: const Size(420, 800));
      await tester.tap(noteField);
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final bar = find.byKey(const ValueKey('phone-format-bar'));
      expect(bar, findsOneWidget);

      await showNotesList(tester);
      await openEarlierCards(tester);
      expect(find.widgetWithText(NoteRow, 'Open the list'), findsOneWidget);
      expect(bar, findsNothing);
    });

    testWidgets('creates a blank note when the store is empty, with the '
        'keyboard down until a tap in it', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpApp(tester, size: const Size(420, 800));

      expect(notes.notes, hasLength(1));
      expect(find.byType(NoteEditor), findsOneWidget);
      final field = tester.widget<NoteField>(noteField);
      expect(field.controller.text, Note.blankBody);
      expect(field.focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);

      await tester.tap(noteField);
      await tester.pumpAndSettle();
      expect(field.focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    });

    testWidgets('a phone comes back to its note with the keyboard down', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      stubLaunchIntent(null);
      addTearDown(() => stubLaunchIntent(null, respond: false));
      await pumpApp(tester, size: const Size(420, 800));
      expect(openNoteField(tester).focusNode.hasFocus, isFalse);

      tester.testTextInput.log.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(openNoteField(tester).focusNode.hasFocus, isFalse);
      expect(
        tester.testTextInput.log.map((call) => call.method),
        isNot(contains('TextInput.show')),
      );
    });

    testWidgets('with the cursor put back on, restores editor focus and the '
        'keyboard on app resume', (tester) async {
      store.data['readyToTypeOnOpen.v1'] = true;
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      // A phone asks on every resume whether a widget was tapped meanwhile.
      // Nothing was.
      stubLaunchIntent(null);
      addTearDown(() => stubLaunchIntent(null, respond: false));
      await pumpApp(tester, size: const Size(420, 800));

      tester.testTextInput.hide();
      tester.testTextInput.log.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final field = tester.widget<NoteField>(noteField);
      expect(field.focusNode.hasFocus, isTrue);
      expect(
        tester.testTextInput.log.map((call) => call.method),
        contains('TextInput.show'),
      );
    });
  });

  group('phone shell', () {
    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      store.data['notes.v1'] = [
        {
          'id': 'phone-shell',
          'body': 'Lisbon trip\nflights = 2 * 1147.50 eur',
          'createdAt': 1000,
          'updatedAt': 1000,
        },
      ];
    });
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    testWidgets('opens on the note, keyboard down, over its list, and a tap '
        'in its text brings the keyboard up there', (tester) async {
      await pumpApp(tester, size: const Size(393, 852));

      expect(openNoteField(tester).focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.byKey(const ValueKey('phone-bar')), findsNothing);

      final driver = NoteDriver(tester);
      const at = 'Lisbon trip'.length;
      await tester.tapAt(
        driver.toGlobal(
          driver.caretRect(const TextPosition(offset: at)).center,
        ),
      );
      await tester.pumpAndSettle();
      expect(openNoteField(tester).focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(openNoteField(tester).controller.selection.isCollapsed, isTrue);
      expect(openNoteField(tester).controller.selection.baseOffset, at);
      expect(find.text('Back'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.byKey(const ValueKey('phone-bar')), findsOneWidget);

      await openEarlierCards(tester);
      await tester.tap(find.widgetWithText(NoteRow, 'Lisbon trip'));
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsOneWidget);
      expect(find.byKey(const ValueKey('phone-bar')), findsNothing);
    });

    testWidgets('left from its list, it opens on the list next time, and '
        'left from a note, on that note (KAP-488)', (tester) async {
      Future<void> relaunch() async {
        await tester.pumpWidget(const SizedBox());
        notes = NotesStore(store);
        prefs = LayoutPrefs(store);
        rates = RatesRepository(store);
        shortcuts = ShortcutPrefs(store);
        await pumpApp(tester, size: const Size(393, 852));
      }

      await pumpApp(tester, size: const Size(393, 852));
      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsNothing);

      await relaunch();
      expect(find.byType(NoteEditor), findsNothing);
      expect(find.byKey(const ValueKey('phone-bar')), findsOneWidget);

      await openEarlierCards(tester);
      await tester.tap(find.widgetWithText(NoteRow, 'Lisbon trip'));
      await tester.pumpAndSettle();
      await relaunch();
      expect(openNoteBody(tester), startsWith('Lisbon trip'));
    });

    testWidgets('names no desktop keys, and its result pills say Tap', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      final semantics = tester.ensureSemantics();
      final keys = RegExp(r'Ctrl|Cmd|Alt \+|Option \+|[⌘⌥⌃⇧]');
      List<String> tooltips() => [
        for (final tooltip in tester.widgetList<Tooltip>(find.byType(Tooltip)))
          tooltip.message ?? tooltip.richMessage?.toPlainText() ?? '',
      ];
      void expectNoKeys() {
        expect(tooltips().where(keys.hasMatch), isEmpty);
        expect(
          find.semantics.byPredicate(
            (node) => keys.hasMatch(node.label) || keys.hasMatch(node.tooltip),
          ),
          findsNothing,
        );
      }

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await pumpApp(tester, size: const Size(412, 915));
      await tester.tap(noteField);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone-format-bar')), findsOneWidget);
      expect(find.semantics.byLabel('Bold'), findsOneWidget);
      expect(
        tooltips().where((message) => message.endsWith('Tap to copy')),
        isNotEmpty,
      );
      expect(tooltips().where((message) => message.contains('Click')), isEmpty);
      expectNoKeys();

      tester.view.resetViewInsets();
      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone-bar')), findsOneWidget);
      expectNoKeys();

      await openEarlierCards(tester);
      expectNoKeys();
      await tester.tap(find.widgetWithText(NoteRow, 'Lisbon trip'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('page-more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('page-more-archive')), findsOneWidget);
      expectNoKeys();
      semantics.dispose();
    });

    testWidgets('pins from the page menu; the bar has no Pin button', (
      tester,
    ) async {
      await pumpApp(tester, size: const Size(393, 852));
      expect(find.byKey(const ValueKey('page-pin')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('page-more')));
      await tester.pumpAndSettle();
      expect(find.text('Pin note'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('page-more-pin')));
      await tester.pumpAndSettle();
      expect(notes.pinnedNoteIds, contains('phone-shell'));

      await tester.tap(find.byKey(const ValueKey('page-more')));
      await tester.pumpAndSettle();
      expect(find.text('Unpin note'), findsOneWidget);
    });

    testWidgets('the system back gesture leaves the page for the list', (
      tester,
    ) async {
      await pumpApp(tester, size: const Size(393, 852));
      expect(find.byType(NoteEditor), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsNothing);
      await openEarlierCards(tester);
      expect(find.widgetWithText(NoteRow, 'Lisbon trip'), findsOneWidget);
    });

    testWidgets("the +'s New note makes a note and opens it with the keyboard "
        'up', (tester) async {
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);
      final before = notes.notes.length;

      await tester.tap(find.byKey(const ValueKey('phone-new')));
      await tester.pumpAndSettle();
      expect(notes.notes.length, before);
      await tester.tap(find.byKey(const ValueKey('phone-new-note')));
      await tester.pumpAndSettle();

      expect(notes.notes.length, before + 1);
      final field = openNoteField(tester);
      expect(field.focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(field.controller.selection.baseOffset, isNonNegative);
    });

    testWidgets('a tap on the + offers New', (tester) async {
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);

      await tester.tap(find.byKey(const ValueKey('phone-new')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone-new-drawing')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('phone-new-drawing')));
      await tester.pumpAndSettle();
      expect(notes.notes.where((note) => note.isDrawing), hasLength(1));
      expect(find.byType(DrawingCanvas), findsOneWidget);
    });

    testWidgets('Back from a drawing made on Notes is Notes again, and from '
        'one made on Drawings, Drawings (KAP-1049)', (tester) async {
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);

      await tester.tap(find.byKey(const ValueKey('phone-new')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone-new-drawing')));
      await tester.pumpAndSettle();
      expect(find.byType(DrawingCanvas), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
      expect(find.widgetWithText(NoteRow, 'Lisbon trip'), findsOneWidget);

      await openPhoneDrawings(tester);
      await tester.tap(find.byKey(const ValueKey('phone-new')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone-new-drawing')));
      await tester.pumpAndSettle();
      expect(find.byType(DrawingCanvas), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-title-notes')), findsNothing);
      expect(find.widgetWithText(NoteRow, 'Lisbon trip'), findsNothing);
    });

    testWidgets('the bar moves between spaces and its targets are 44 pt', (
      tester,
    ) async {
      await pumpApp(tester, size: const Size(375, 667));
      await showNotesList(tester);
      await openEarlierCards(tester);

      expect(find.byKey(const ValueKey('bar-notes')), findsOneWidget);
      for (final item in ['notes', 'tasks', 'kapyAi']) {
        if (find.byKey(ValueKey('bar-$item')).evaluate().isEmpty) continue;
        final size = tester.getSize(find.byKey(ValueKey('bar-$item')));
        expect(size.height, greaterThanOrEqualTo(44), reason: item);
        expect(size.width, greaterThanOrEqualTo(44), reason: item);
      }
      expect(
        tester.getSize(find.byKey(const ValueKey('phone-new'))),
        const Size(62, 62),
      );

      await openPhoneDrawings(tester);
      expect(find.widgetWithText(NoteRow, 'Lisbon trip'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('bar-notes')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
      expect(find.widgetWithText(NoteRow, 'Lisbon trip'), findsOneWidget);
    });

    testWidgets("Android's page has a back arrow, and its list the pill", (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      await pumpApp(tester, size: const Size(412, 915));

      expect(find.text('Notes'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone-bar')), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
    });
  });

  group('phone home', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    testWidgets("a phone's tab held and let go opens its note's menu, the "
        'one its row in the list has, with Keep tab on every day and Close tab '
        'under it (KAP-751)', (tester) async {
      final alpha = notes.create(body: 'Alpha');
      final beta = notes.create(body: 'Beta');
      await pumpApp(tester, size: const Size(420, 800));
      await showNotesList(tester);
      await tester.tap(find.text('Alpha').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Beta').first);
      await tester.pumpAndSettle();

      await tester.longPress(find.byKey(ValueKey('phone-tab-${alpha.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('pin-note-${alpha.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('archive-note-${alpha.id}')), findsOneWidget);
      expect(find.byKey(const ValueKey('phone-tab-menu-pin')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('phone-tab-menu-close')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('phone-tab-${alpha.id}')),
        findsNothing,
        reason: 'Close tab closed it',
      );
      expect(notes.byId(beta.id), isNotNull);
    });

    testWidgets("coming back on a later day, a phone keeps the note left on "
        "screen; Back finds today's tabs, and with no note on screen it "
        'comes back to the list, never an empty page (KAP-1049)', (
      tester,
    ) async {
      var clock = DateTime(2026, 11, 18, 22);
      notes = NotesStore(store, now: () => clock);
      notes.create(body: 'Written on the 18th');
      await pumpApp(tester, size: const Size(390, 844));
      expect(openNoteBody(tester), 'Written on the 18th');

      Future<void> away(DateTime back) async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        clock = back;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
      }

      clock = DateTime(2026, 11, 19, 7);
      notes.create(body: 'Written on the 19th');
      await away(DateTime(2026, 11, 19, 8));
      expect(openNoteBody(tester), 'Written on the 18th');
      expect(notes.notes, hasLength(2), reason: 'no blank note is made');
      expect(
        tester.widget<DayStrip>(find.byType(DayStrip)).today,
        DateTime(2026, 11, 19),
      );

      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsNothing);
      await tester.tap(find.text('Written on the 19th').first);
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Written on the 19th');
      expect(
        find.byKey(ValueKey('phone-tab-${notes.notes.last.id}')),
        findsNothing,
        reason: "the 18th's tab stays with the 18th",
      );

      await away(DateTime(2026, 11, 19, 20));
      expect(openNoteBody(tester), 'Written on the 19th');

      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      await away(DateTime(2026, 11, 20, 8));
      expect(find.byType(NoteEditor), findsNothing);
      expect(find.text('Friday, 20 November'), findsNothing);
      expect(notes.notes, hasLength(2), reason: 'no blank note is made');
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets("a note made while a later day waits for the phone's open "
        'note goes on that day, the new one (KAP-1049)', (tester) async {
      var clock = DateTime(2026, 11, 18, 22);
      notes = NotesStore(store, now: () => clock);
      notes.create(body: 'Written on the 18th');
      await pumpApp(tester, size: const Size(390, 844));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      clock = DateTime(2026, 11, 19, 8);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Written on the 18th');

      await tester.tap(find.byKey(const ValueKey('phone-tabs-new')));
      await tester.pumpAndSettle();
      expect(notes.notes, hasLength(2));
      expect(openNoteBody(tester), isNot('Written on the 18th'));
      expect(
        tester.widget<DayStrip>(find.byType(DayStrip)).picked,
        DateTime(2026, 11, 19),
      );
      await tester.pump(const Duration(seconds: 30));
    });

    group("Home's Pinned", () {
      final heading = find.byKey(const ValueKey('sidebar-pinned-heading'));
      final scroller = find.byKey(const ValueKey('phone-pinned-cards'));
      final viewAll = find.byKey(const ValueKey('sidebar-view-all-pinned'));
      Finder card(String title) => find.byWidgetPredicate(
        (widget) =>
            widget is NoteRow &&
            widget.style == NoteRowStyle.phoneCard &&
            widget.note.title == title,
      );

      Future<List<String>> pumpPinned(
        WidgetTester tester,
        int count, {
        Size size = const Size(390, 844),
        TextScaler? textScaler,
      }) async {
        final titles = [for (var i = 1; i <= count; i++) 'Pinned $i'];
        for (final title in titles) {
          notes.togglePinned(notes.create(body: '$title\nFirst line').id);
        }
        notes.create(body: 'Groceries\nOat milk, lemons');
        await pumpApp(tester, size: size, textScaler: textScaler);
        await showNotesList(tester);
        return titles;
      }

      for (final brightness in Brightness.values) {
        testWidgets('in ${brightness.name} a pinned card is the card fill with '
            "the list card's edge, on the canvas (2MF7-0)", (tester) async {
          tester.platformDispatcher.platformBrightnessTestValue = brightness;
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          await pumpPinned(tester, 2);
          final face = find.byType(PhoneCardFace).first;
          final palette = tester.element(face).palette;
          final card = tester
              .widgetList<Container>(
                find.descendant(of: face, matching: find.byType(Container)),
              )
              .firstWhere((each) => each.decoration is BoxDecoration);
          final decoration = card.decoration! as BoxDecoration;
          expect(decoration.color, palette.cardBackground);
          expect(decoration.boxShadow, listCardEdge(palette));
          expect(card.foregroundDecoration, isNull);
          expect(
            tester
                .widgetList<ColoredBox>(
                  find.ancestor(of: face, matching: find.byType(ColoredBox)),
                )
                .map((box) => box.color),
            contains(palette.sidebarColor),
            reason: 'the list stands on the canvas, so the card shows',
          );
          expect(
            palette.sidebarColor,
            brightness == Brightness.dark
                ? const Color(0xFF0D0D0D)
                : const Color(0xFFF4F4F4),
          );
        });
      }

      List<String> inDays(WidgetTester tester) {
        final today = find.bySemanticsLabel(RegExp(r'^Today, '));
        final top = tester.getTopLeft(today).dy;
        return [
          for (final row in tester.widgetList<NoteRow>(find.byType(NoteRow)))
            if (row.style == NoteRowStyle.touch &&
                tester.getTopLeft(find.byWidget(row)).dy > top)
              row.note.title,
        ];
      }

      testWidgets('Write from a widget, tapped over View all, opens the note '
          'over Home, which Back goes to (KAP-488)', (tester) async {
        await pumpPinned(tester, 7);
        await tester.tap(viewAll);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pinned-page')), findsOneWidget);

        stubLaunchIntent('continueWriting');
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pumpAndSettle();
        expect(find.byType(NoteEditor), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('note-back')));
        await tester.pumpAndSettle();
        expect(find.byType(NoteEditor), findsNothing);
        expect(find.byKey(const ValueKey('pinned-page')), findsNothing);
      });

      testWidgets("the first heading keeps Pinned's gap under the header, "
          'whether it is Pinned or Today', (tester) async {
        // Notes has no search well under its header now (KAP-1000).
        final header = find.byType(PhoneHomeHeader);
        final first = find.byKey(const ValueKey('phone-day-heading')).first;
        double under(Finder heading) =>
            tester.getTopLeft(heading).dy - tester.getBottomLeft(header).dy;

        await pumpPinned(tester, 1);
        expect(
          find.descendant(of: first, matching: find.text('Pinned')),
          findsOneWidget,
        );
        final pinnedGap = under(first);

        notes.togglePinned(notes.search('Pinned 1').single.id);
        await tester.pumpAndSettle();
        expect(heading, findsNothing);
        final today = find.byType(RecapHeading).first;
        expect(
          find.descendant(of: today, matching: find.textContaining('Today')),
          findsOneWidget,
        );
        expect(under(today), pinnedGap, reason: 'Today sits where Pinned did');
      });

      testWidgets('nothing pinned draws no section', (tester) async {
        await pumpPinned(tester, 0);
        expect(heading, findsNothing);
        expect(scroller, findsNothing);
        expect(find.text('Pinned'), findsNothing);
      });

      testWidgets('one pinned note is one card, under "Pinned 1" and View '
          'all, and leaves the days', (tester) async {
        await pumpPinned(tester, 1);
        expect(
          find.descendant(of: heading, matching: find.text('Pinned')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: heading, matching: find.text('1')),
          findsOneWidget,
        );
        expect(viewAll, findsOneWidget);
        expect(
          tester.widget<PhonePinnedCards>(scroller).children,
          hasLength(1),
        );
        expect(card('Pinned 1'), findsOneWidget);
        expect(
          find.descendant(
            of: card('Pinned 1'),
            matching: find.text('First line'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: card('Pinned 1'),
            matching: find.byType(PhoneCardFace),
          ),
          findsOneWidget,
        );
        expect(inDays(tester), ['Groceries']);
        final today = find.bySemanticsLabel(RegExp(r'^Today, '));
        expect(
          tester.getBottomLeft(scroller).dy,
          lessThan(tester.getTopLeft(today).dy),
        );
      });

      testWidgets('the scroller holds five of seven, two in full on a 390 '
          'wide phone and a sliver of the third, and the rest stay out of '
          'the days', (tester) async {
        final titles = await pumpPinned(tester, 7);
        expect(
          find.descendant(of: heading, matching: find.text('7')),
          findsOneWidget,
        );
        final children = tester.widget<PhonePinnedCards>(scroller).children;
        expect(children, hasLength(5));
        expect(inDays(tester), ['Groceries']);

        final shown = [
          for (final title in titles)
            if (card(title).evaluate().isNotEmpty) tester.getRect(card(title)),
        ]..sort((a, b) => a.left.compareTo(b.left));
        expect(shown.length, greaterThanOrEqualTo(3));
        expect(shown[0].left, 20);
        expect(shown[1].right, lessThanOrEqualTo(390));
        expect(shown[2].left, lessThan(390));
        expect(shown[2].right, greaterThan(390));
        expect(shown[0].width, 156.5);
        expect(shown[1].width, 156.5);
        expect(shown[1].left - shown[0].right, PhonePinnedCards.gap);
        expect(390 - shown[2].left, 37);
        expect(PhonePinnedCards.cardWidth(393, 20, count: 7), 158);
      });

      for (final (count, scale) in [(2, 1.0), (1, 2.0)]) {
        testWidgets('$count pinned at $scale× text share the row up to its '
            'far margin, with no room left for a sliver', (tester) async {
          final titles = await pumpPinned(
            tester,
            count,
            textScaler: TextScaler.linear(scale),
          );
          expect(tester.takeException(), isNull);
          final shown = [
            for (final title in titles) tester.getRect(card(title)),
          ]..sort((a, b) => a.left.compareTo(b.left));
          expect(shown.first.left, 20);
          expect(shown.last.right, 370);
          if (count == 2) {
            expect(shown[0].width, shown[1].width);
            expect(shown[1].left - shown[0].right, PhonePinnedCards.gap);
          }
        });
      }

      testWidgets('at 2× text a heading gives its count the room it needs '
          'and its word the rest, not half the row each (KAP-485)', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(2)),
                child: const Scaffold(
                  body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 170,
                      child: PhoneDayHeading(lead: 'Pinned', date: '2'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        for (final word in ['Pinned', '2']) {
          expect(
            tester
                .renderObject<RenderParagraph>(find.text(word))
                .didExceedMaxLines,
            isFalse,
            reason: word,
          );
        }
      });

      // Every weekday, each with a two-figure date, as Today and Yesterday.
      for (final scale in [1.0, 2.0, 3.1]) {
        for (var day = 23; day <= 29; day++) {
          final today = DateTime(2026, 11, day, 12);
          testWidgets('at $scale× text on '
              '${SidebarTimestamp.weekdayAndDay(today)} the Pinned heading '
              'and the days under it keep their words whole '
              '(KAP-485, KAP-527)', (tester) async {
            var now = today.subtract(const Duration(days: 1));
            notes = NotesStore(store, now: () => now);
            notes.create(body: 'Ferry times\nThe late one');
            now = today;
            await pumpPinned(tester, 3, textScaler: TextScaler.linear(scale));
            expect(tester.takeException(), isNull);
            final pinned = tester.renderObject<RenderParagraph>(
              find.descendant(
                of: find.byKey(const ValueKey('phone-day-heading')),
                matching: find.text('Pinned'),
              ),
            );
            expect(pinned.didExceedMaxLines, isFalse, reason: 'Pinned');
            // Today's and Yesterday's headings are the rail's, on every
            // weekday, a Sunday included.
            final list = find
                .ancestor(
                  of: find.byType(RecapDayTitle).first,
                  matching: find.byType(Scrollable),
                )
                .first;
            for (final label in ['Today', 'Yesterday']) {
              final title = find.ancestor(
                of: find.text(label),
                matching: find.byType(RecapDayTitle),
              );
              await tester.scrollUntilVisible(title, 120, scrollable: list);
              await tester.pumpAndSettle();
              final date = find.descendant(
                of: title,
                matching: find.text(
                  SidebarTimestamp.weekdayAndDay(
                    label == 'Today'
                        ? today
                        : today.subtract(const Duration(days: 1)),
                  ),
                ),
              );
              for (final words in [find.text(label), date]) {
                expect(
                  tester
                      .renderObject<RenderParagraph>(
                        find.descendant(of: title, matching: words),
                      )
                      .didExceedMaxLines,
                  isFalse,
                  reason: '$label at $scale×',
                );
              }
              if (scale == 1) {
                expect(
                  tester.getTopLeft(date).dy,
                  tester.getTopLeft(find.text(label)).dy,
                  reason: 'at 1× the date keeps the label\'s line',
                );
              }
            }
          });
        }
      }

      testWidgets('a card has no swipe; a long press opens its menu', (
        tester,
      ) async {
        await pumpPinned(tester, 2);
        await tester.drag(card('Pinned 1'), const Offset(-200, 0));
        await tester.pumpAndSettle();
        expect(find.text('Unpin'), findsNothing);
        // The drag is the page's, as one anywhere on it is.
        await tester.tap(find.byKey(const ValueKey('bar-notes')));
        await tester.pumpAndSettle();
        await tester.longPress(card('Pinned 1'));
        await tester.pumpAndSettle();
        expect(find.text('Unpin note'), findsOneWidget);
      });

      testWidgets('View all opens every pinned note as the day list\'s '
          'rows, newest first between hairlines, and Back comes home', (
        tester,
      ) async {
        final titles = await pumpPinned(tester, 7);
        await tester.tap(viewAll);
        await tester.pumpAndSettle();
        expect(scroller, findsNothing);
        expect(find.widgetWithText(NoteRow, 'Groceries'), findsNothing);
        expect(find.byKey(const ValueKey('pinned-page')), findsOneWidget);
        // One search, the ask bar at its foot.
        expect(find.byKey(const ValueKey('sidebar-search-box')), findsNothing);
        expect(find.byKey(const ValueKey('kapy-ask-bar')), findsOneWidget);
        expect(
          tester.widget<PhoneSpaces>(find.byType(PhoneSpaces)).tab,
          PhoneTab.notes,
        );
        expect(find.byType(PhoneCardFace), findsNothing);
        expect(heading, findsNothing, reason: 'no heading over the rows');
        final rows = tester.widgetList<NoteRow>(find.byType(NoteRow)).toList();
        expect(rows.every((row) => row.style == NoteRowStyle.touch), isTrue);
        expect([
          for (final row in rows) row.note.title,
        ], titles.reversed.take(rows.length).toList());
        final first = tester.getRect(find.byWidget(rows[0]));
        final second = tester.getRect(find.byWidget(rows[1]));
        expect(first.left, 4, reason: 'on the page, as 20DM-0');
        expect(first.width, 390 - 2 * 4);
        expect(second.top, greaterThan(first.bottom - 0.5));
        final words = find.descendant(
          of: find.byWidget(rows[0]),
          matching: find.text(rows[0].note.title),
        );
        expect(tester.getTopLeft(words).dx, 20);
        final style = tester.widget<Text>(words).style!;
        expect((style.fontSize, style.fontWeight), (17, FontWeight.w400));
        final divider = tester.widget<Divider>(
          find
              .descendant(
                of: find.byType(Sidebar),
                matching: find.byType(Divider),
              )
              .first,
        );
        expect(divider.indent, NoteListRowFace.textStart);
        expect(divider.endIndent, NoteListRowFace.textStart);
        final palette = tester.element(find.byType(Sidebar)).palette;
        expect(
          divider.color,
          palette.brightness == Brightness.light
              ? palette.controlBorder
              : palette.pageBorder,
          reason: 'on the page, a line a step darker in light (KAPY-35)',
        );
        final title = tester
            .widget<Text>(find.byKey(const ValueKey('phone-list-title')))
            .style!;
        expect(title.fontFamily, AppFonts.hand, reason: 'Refine D list title');
        expect(title.fontSize, 30);
        await tester.scrollUntilVisible(
          find.widgetWithText(NoteRow, titles[0]),
          200,
        );
        expect(find.widgetWithText(NoteRow, titles[0]), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(scroller, findsOneWidget);
        expect(find.widgetWithText(NoteRow, 'Groceries'), findsOneWidget);
      });

      for (final android in const [
        _AndroidScaler('1.15', [
          9.2,
          11.5,
          13.8,
          16.4,
          19.8,
          21.8,
          25.2,
          30,
          100,
        ]),
        _AndroidScaler('1.3', [
          10.4,
          13,
          15.6,
          18.8,
          21.6,
          23.6,
          26.4,
          30,
          100,
        ]),
        _AndroidScaler('1.5', [12, 15, 18, 22, 24, 26, 28, 30, 100]),
        _AndroidScaler('1.8', [
          14.4,
          18,
          21.6,
          24.4,
          27.6,
          30.8,
          32.8,
          34.8,
          100,
        ]),
        _AndroidScaler('2.0', [16, 20, 24, 26, 30, 34, 36, 38, 100]),
      ]) {
        testWidgets("at Android 14's ${android.name}×, which grows large text "
            'less than small, the cards hold their three lines whole', (
          tester,
        ) async {
          AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
          addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
          await pumpPinned(
            tester,
            3,
            size: const Size(412, 915),
            textScaler: android,
          );
          expect(tester.takeException(), isNull);
          final face = find.byType(PhoneCardFace).first;
          expect(MediaQuery.textScalerOf(tester.element(face)), android);
          final card = tester.getRect(face);
          for (final text in tester.widgetList<Text>(
            find.descendant(of: face, matching: find.byType(Text)),
          )) {
            expect(
              tester.getRect(find.byWidget(text)).bottom,
              lessThanOrEqualTo(card.bottom - 12 + 0.5),
              reason: text.data,
            );
          }
        });
      }

      testWidgets("at 2× text Pinned's pin stays centred on its word", (
        tester,
      ) async {
        await pumpPinned(tester, 3, textScaler: const TextScaler.linear(2));
        final heading = find.byKey(const ValueKey('sidebar-pinned-heading'));
        final word = tester.getRect(
          find.descendant(of: heading, matching: find.text('Pinned')),
        );
        final pin = tester.getRect(
          find.descendant(of: heading, matching: find.byType(KapyIcon)).first,
        );
        expect(pin.center.dy, moreOrLessEquals(word.center.dy, epsilon: 0.5));
      });

      for (final scale in [1.5, 2.0]) {
        testWidgets('at $scale× text a pinned card takes the room of two and '
            'keeps its title whole (KAP-468)', (tester) async {
          for (final body in [
            'Lisbon budget\n412.00 EUR',
            'Reading list\nThe Overstory, Piranesi',
          ]) {
            notes.togglePinned(notes.create(body: body).id);
          }
          await pumpApp(
            tester,
            size: const Size(390, 844),
            textScaler: TextScaler.linear(scale),
          );
          await showNotesList(tester);
          expect(tester.takeException(), isNull);

          final face = card('Reading list');
          expect(
            tester.getSize(face).width,
            greaterThan(tester.getSize(scroller).width / 2),
          );
          final title = tester.renderObject<RenderParagraph>(
            find.descendant(of: face, matching: find.text('Reading list')),
          );
          expect(title.didExceedMaxLines, isFalse);
        });
      }

      for (final scale in [1.3, 2.0, 3.1]) {
        testWidgets("at $scale× text Home's top section and its cards grow "
            'and nothing clips', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
          await pumpPinned(tester, 3, size: const Size(412, 915));
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('phone-filter-row')), findsNothing);
          expect(find.byKey(const ValueKey('kapy-ask-bar')), findsOneWidget);
          void fits(Finder within, String where) {
            expect(tester.takeException(), isNull, reason: where);
            for (final text in tester.widgetList<Text>(
              find.descendant(of: within, matching: find.byType(Text)),
            )) {
              final box = tester.renderObject<RenderParagraph>(
                find.byWidget(text),
              );
              expect(
                box.size.height,
                greaterThanOrEqualTo(
                  box.getMaxIntrinsicHeight(box.size.width) - 0.5,
                ),
                reason: '$where: "${text.data}" is shorter than its lines',
              );
            }
            for (final face in tester.widgetList(
              find.descendant(of: within, matching: find.byType(PhoneCardFace)),
            )) {
              final rect = tester.getRect(find.byWidget(face));
              for (final text in tester.widgetList(
                find.descendant(
                  of: find.byWidget(face),
                  matching: find.byType(RichText),
                ),
              )) {
                final inner = tester.getRect(find.byWidget(text));
                expect(
                  inner.bottom,
                  lessThanOrEqualTo(rect.bottom + 0.5),
                  reason: '$where: a line falls out of its card',
                );
              }
            }
          }

          final first = tester.getSize(find.byType(PhoneCardFace).first).height;
          expect(
            first,
            greaterThanOrEqualTo((20 + 18 + 16) * scale + 12 + 3 + 12 + 12),
            reason: 'the card grows with its three lines',
          );
          fits(scroller, 'Home');
          await openPhoneFilters(tester);
          final filterRow = find.byKey(const ValueKey('phone-filter-row'));
          fits(filterRow, 'the filter row');
          final pill = find.byKey(const ValueKey('sidebar-notes-filter'));
          final label = find.descendant(
            of: pill,
            matching: find.byType(RichText),
          );
          final pillBox = tester.getRect(
            find.descendant(of: pill, matching: find.byType(Container)).first,
          );
          expect(
            tester.getRect(label).top,
            greaterThanOrEqualTo(pillBox.top),
            reason: 'All notes is whole inside its pill',
          );
          expect(
            tester.getRect(label).bottom,
            lessThanOrEqualTo(pillBox.bottom),
            reason: 'All notes is whole inside its pill',
          );
          await putPhoneFiltersAway(tester);
          await tester.tap(viewAll);
          await tester.pumpAndSettle();
          fits(find.byKey(const ValueKey('pinned-page')), 'Pinned');
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          for (final text in [
            ...tester.widgetList<Text>(
              find.descendant(
                of: find.byType(PhoneHomeHeader),
                matching: find.byType(Text),
              ),
            ),
            ...tester.widgetList<Text>(
              find.descendant(of: heading, matching: find.byType(Text)),
            ),
            ...tester.widgetList<Text>(
              find.descendant(of: scroller, matching: find.byType(Text)),
            ),
          ]) {
            final box = tester.renderObject<RenderParagraph>(
              find.byWidget(text),
            );
            expect(
              box.didExceedMaxLines && text.overflow == TextOverflow.clip,
              isFalse,
              reason: '"${text.data}" is cut',
            );
            expect(
              box.size.height,
              greaterThanOrEqualTo(
                box.getMaxIntrinsicHeight(box.size.width) - 0.5,
              ),
              reason: '"${text.data}" is shorter than its lines',
            );
          }
        });
      }
    });

    testWidgets("Home's header carries the streak 12 pt before S, and "
        'Drawings keeps its own title with none of the rest of the header', (
      tester,
    ) async {
      notes.create(body: 'Written today');
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);

      final streak = find.byKey(const ValueKey('phone-streak'));
      final avatar = find.byKey(const ValueKey('phone-account'));
      expect(
        find.descendant(of: streak, matching: find.text('1')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: streak,
          matching: findKapyIcon(KapyIcons.fireOutlined),
        ),
        findsOneWidget,
      );
      // KAP-859: a tap opens the streak card, so a phone names the streak to
      // a screen reader rather than in a tooltip.
      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(streak),
        isSemantics(
          label: '1-day writing streak',
          isButton: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();
      final circle = find.descendant(
        of: avatar,
        matching: find.byKey(const ValueKey('account-circle')),
      );
      expect(tester.getSize(avatar), const Size(44, 44));
      expect(tester.getTopRight(circle).dx, 393 - 20);
      expect(tester.getTopLeft(circle).dx - tester.getTopRight(streak).dx, 12);
      expect(find.byKey(const ValueKey('phone-list-title')), findsNothing);
      expect(find.byKey(const ValueKey('rail-streak')), findsNothing);

      await openPhoneDrawings(tester);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('phone-list-title')))
            .data,
        'Drawings',
      );
      expect(streak, findsNothing);
      expect(avatar, findsOneWidget, reason: 'M03 keeps S at the right');
      expect(find.byKey(const ValueKey('home-title-notes')), findsNothing);
    });

    testWidgets('Home shows no streak before anything is written', (
      tester,
    ) async {
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);

      expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
      expect(find.byKey(const ValueKey('phone-account')), findsOneWidget);
      expect(find.byKey(const ValueKey('phone-streak')), findsNothing);
    });

    testWidgets("S on Home's header opens Settings", (tester) async {
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);

      await tester.tap(find.byKey(const ValueKey('phone-account')));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsDialog), findsOneWidget);
    });

    group('Notes and Tasks', () {
      final notesTitle = find.byKey(const ValueKey('home-title-notes'));
      final tasksTitle = find.byKey(const ValueKey('home-title-tasks'));
      final barNotes = find.byKey(const ValueKey('bar-notes'));
      final barTasks = find.byKey(const ValueKey('bar-tasks'));
      final tasksPage = find.byType(TasksScreen);
      final sidebar = find.byKey(const ValueKey('sidebar-panel'));
      final groceries = find.widgetWithText(NoteRow, 'Groceries');
      late String groceriesId;

      Future<void> pumpHome(
        WidgetTester tester, {
        TagStore? tags,
        String? also,
        Size size = const Size(393, 852),
      }) async {
        await notes.load();
        groceriesId = notes.create(body: 'Groceries\nOat milk').id;
        if (also != null) notes.create(body: also);
        await pumpApp(
          tester,
          size: size,
          tags: tags,
          tasks: TaskLibrary(
            notes: notes,
            store: store,
            storage: MemoryDocStorage(),
          ),
        );
        await showNotesList(tester);
      }

      testWidgets('the ask bar names tasks and events, which its box finds '
          'too, beside notes', (tester) async {
        notes.create(body: 'Lisbon trip\n☐ Renew passport before the trip');
        final tasks = TaskLibrary(
          notes: notes,
          store: store,
          storage: MemoryDocStorage(),
        );
        await tasks.load();
        await tasks.reconcileNow();
        await pumpApp(tester, size: const Size(393, 852), tasks: tasks);
        await showNotesList(tester);

        final bar = find.byKey(const ValueKey('kapy-ask-bar'));
        expect(
          find.descendant(
            of: bar,
            matching: find.text('Search notes, tasks and events'),
          ),
          findsOneWidget,
        );
        await tester.tap(bar);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('kapy-ask-field')),
          'passport',
        );
        await tester.pumpAndSettle();
        // The task's own row; the note's row under it shows the same words.
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey('command-menu-row-Renew passport before the trip'),
            ),
            matching: find.text('Renew passport before the trip'),
          ),
          findsOneWidget,
        );
      });

      testWidgets('Notes and Tasks are handwritten, Shantell 30/36 at 500, '
          'each a 44 pt target, with the count in the system face', (
        tester,
      ) async {
        // 430 wide, where Notes' count fits beside ☰ and the streak.
        await pumpHome(tester, size: const Size(430, 932));
        void expectHand(Finder title) {
          final words = tester
              .widgetList<Text>(
                find.descendant(of: title, matching: find.byType(Text)),
              )
              .first
              .style!;
          expect(words.fontFamily, AppFonts.hand);
          expect(words.fontSize, 30);
          expect(words.height, 36 / 30);
          expect(
            words.fontVariations,
            contains(FontVariation('wght', AppWeight.drawn(500))),
          );
          expect(tester.getSize(title).height, greaterThanOrEqualTo(44));
        }

        expectHand(notesTitle);
        final count = tester
            .widgetList<Text>(
              find.descendant(of: notesTitle, matching: find.byType(Text)),
            )
            .last
            .style!;
        expect(count.fontFamily, AppFonts.ui);
        await tester.tap(barTasks);
        await tester.pumpAndSettle();
        expectHand(tasksTitle);
      });

      testWidgets("the bar's Tasks shows Tasks under a header of its own, "
          "and the bar's Notes comes back", (tester) async {
        await pumpHome(tester);
        expect(tasksTitle, findsNothing);

        await tester.tap(barTasks);
        await tester.pumpAndSettle();
        expect(tasksPage, findsOneWidget);
        expect(groceries, findsNothing);
        expect(tasksTitle, findsOneWidget);
        expect(notesTitle, findsNothing);
        expect(find.byKey(const ValueKey('phone-account')), findsOneWidget);

        await tester.tap(barNotes);
        await tester.pumpAndSettle();
        expect(tasksPage, findsNothing);
        expect(groceries, findsOneWidget);
        expect(notesTitle, findsOneWidget);
      });

      testWidgets("Tasks marks only the header's title, and a home with no "
          'tasks shows No tasks yet with no Today line (2O5P-0)', (
        tester,
      ) async {
        await pumpHome(tester);
        await tester.tap(barTasks);
        await tester.pumpAndSettle();

        expect(notesTitle, findsNothing);
        expect(tasksTitle, findsOneWidget);
        final clay = tester.element(tasksPage).palette.clay;
        expect(
          find.descendant(
            of: tasksPage,
            matching: find.byWidgetPredicate(
              (widget) => widget is Container && widget.color == clay,
            ),
          ),
          findsNothing,
        );
        expect(
          find.descendant(of: tasksPage, matching: find.text('Today')),
          findsNothing,
        );
        expect(
          find.descendant(of: tasksPage, matching: find.text('No tasks yet')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: tasksPage,
            matching: find.byKey(const ValueKey('tasks-done-count')),
          ),
          findsNothing,
          reason: 'this home has no tasks, so nothing is counted (KAP-470)',
        );
      });

      PhoneTab barTab(WidgetTester tester) =>
          tester.widget<PhoneSpaces>(find.byType(PhoneSpaces).first).tab;

      testWidgets('a swipe left turns Notes to Tasks and a swipe right turns '
          'it back', (tester) async {
        await pumpHome(tester);
        final header = find.byType(PhoneHomeHeader);

        await tester.drag(header, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(tasksPage, findsOneWidget);
        expect(barTab(tester), PhoneTab.tasks);
        expect(sidebar, findsNothing);

        await tester.drag(header, const Offset(120, 0));
        await tester.pumpAndSettle();
        expect(tasksPage, findsNothing);
        expect(barTab(tester), PhoneTab.notes);
        expect(notesTitle, findsOneWidget);
        expect(sidebar, findsNothing);
      });

      testWidgets('while a swipe moves, Tasks slides in beside Notes under '
          "the finger, header and all, and the bar's selection follows", (
        tester,
      ) async {
        await pumpHome(tester);
        final header = find.byType(PhoneHomeHeader);
        final selection = find.byKey(const ValueKey('bar-open'));
        final from = tester.getCenter(selection).dx;
        final step =
            tester.getCenter(barTasks).dx - tester.getCenter(barNotes).dx;

        final drag = await tester.startGesture(tester.getCenter(header));
        await drag.moveBy(const Offset(-40, 0));
        await drag.moveBy(const Offset(-160, 0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(tasksPage, findsOneWidget, reason: 'Tasks slides in');
        expect(tester.getTopLeft(tasksPage).dx, closeTo(393 - 200, 1));
        final headers = [
          for (final element in header.evaluate())
            tester.getTopLeft(find.byElementPredicate((e) => e == element)).dx,
        ]..sort();
        expect(headers, [closeTo(-200, 1), closeTo(393 - 200, 1)]);
        expect(
          tester.getCenter(selection).dx - from,
          closeTo(step * 200 / 393, 2),
        );

        await drag.up();
        await tester.pumpAndSettle();
        expect(barTab(tester), PhoneTab.tasks);
        expect(tester.getTopLeft(tasksPage).dx, 0);
        expect(tester.getCenter(selection).dx, closeTo(from + step, 0.5));
      });

      testWidgets('swipes along the header turn from tab to tab and stop at '
          'either end, with no Kapy AI tab after Calendar here', (
        tester,
      ) async {
        await pumpHome(tester);
        final across = Offset(
          250,
          tester.getCenter(find.byType(PhoneHomeHeader)).dy,
        );
        Future<PhoneTab> swipe(double dx) async {
          await tester.dragFrom(across, Offset(dx, 0));
          await tester.pumpAndSettle();
          return barTab(tester);
        }

        expect(find.byKey(const ValueKey('bar-kapyAi')), findsNothing);
        expect(await swipe(-160), PhoneTab.tasks);
        expect(await swipe(-160), PhoneTab.calendar);
        expect(await swipe(-160), PhoneTab.calendar);
        expect(await swipe(160), PhoneTab.tasks);
        expect(await swipe(160), PhoneTab.notes);
        expect(sidebar, findsNothing);
        // Before Notes, the first tab, is the sidebar.
        expect(await swipe(160), PhoneTab.notes);
        expect(sidebar, findsOneWidget);
      });

      testWidgets("on Calendar, a swipe on the week strip goes a week on "
          'and turns no tab; anywhere else it turns the tab', (tester) async {
        await pumpHome(tester);
        await tester.tap(find.byKey(const ValueKey('bar-calendar')));
        await tester.pumpAndSettle();
        expect(barTab(tester), PhoneTab.calendar);
        final week = find.byKey(const ValueKey('phone-calendar-week'));
        Set<String> days() => {
          for (final element
              in find
                  .descendant(
                    of: week,
                    matching: find.byWidgetPredicate(
                      (w) =>
                          w.key is ValueKey<String> &&
                          (w.key! as ValueKey<String>).value.startsWith(
                            'phone-calendar-day-',
                          ),
                    ),
                  )
                  .evaluate())
            (element.widget.key! as ValueKey<String>).value,
        };
        final shown = days();
        expect(shown, hasLength(7));

        await tester.fling(week, const Offset(-300, 0), 1000);
        await tester.pumpAndSettle();
        expect(barTab(tester), PhoneTab.calendar);
        expect(days().intersection(shown), isEmpty, reason: 'a week on');

        await tester.fling(week, const Offset(300, 0), 1000);
        await tester.pumpAndSettle();
        expect(barTab(tester), PhoneTab.calendar);
        expect(days(), shown);

        final below = tester.getRect(week).bottomCenter + const Offset(0, 120);
        await tester.dragFrom(below, const Offset(160, 0));
        await tester.pumpAndSettle();
        expect(barTab(tester), PhoneTab.tasks);

        // Across the header, between its title and the month.
        await tester.tap(find.byKey(const ValueKey('bar-calendar')));
        await tester.pumpAndSettle();
        final header = Offset(
          tester.view.physicalSize.width / tester.view.devicePixelRatio / 2,
          tester
              .getCenter(
                find.descendant(
                  of: find.byKey(const ValueKey('phone-calendar')),
                  matching: find.text('Calendar'),
                ),
              )
              .dy,
        );
        await tester.dragFrom(header, const Offset(160, 0));
        await tester.pumpAndSettle();
        expect(barTab(tester), PhoneTab.tasks);
      });

      testWidgets('while notes are picked, a swipe turns no tab', (
        tester,
      ) async {
        await pumpHome(tester);
        await tester.longPress(groceries);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Select'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(PhoneHomeHeader), const Offset(-160, 0));
        await tester.pumpAndSettle();
        expect(tasksPage, findsNothing);
        expect(find.text('1 selected'), findsOneWidget);
      });

      Future<String> filterByTag(WidgetTester tester, TagStore tags) async {
        final trip = notes.create(body: 'Lisbon trip\nFour days');
        final travel = tags.create('Travel')!;
        tags.addTag(trip.id, travel.id);
        await tester.pumpAndSettle();
        await openPhoneFilters(tester);
        await tester.tap(find.byKey(ValueKey('phone-tag-${travel.id}')));
        await tester.pumpAndSettle();
        await putPhoneFiltersAway(tester);
        return trip.id;
      }

      final dot = phoneFilteredChip;
      final trip = find.widgetWithText(NoteRow, 'Lisbon trip');

      void expectFiltered() {
        expect(dot, findsOneWidget);
        expect(trip, findsOneWidget);
        expect(groceries, findsNothing);
        expect(notesTitle, findsOneWidget);
      }

      testWidgets('Notes keeps its filter through Tasks, the sidebar and a '
          'tap on its title', (tester) async {
        final tags = TagStore(store);
        await pumpHome(tester, tags: tags);
        await filterByTag(tester, tags);
        expectFiltered();

        await tester.tap(notesTitle);
        await tester.pumpAndSettle();
        expectFiltered();

        await tester.tap(barTasks);
        await tester.pumpAndSettle();
        expect(tasksPage, findsOneWidget);
        expect(dot, findsNothing, reason: "Notes' filter row stays on Notes");
        expect(find.byKey(const ValueKey('phone-filter-row')), findsNothing);

        await tester.tap(barNotes);
        await tester.pumpAndSettle();
        expect(tasksPage, findsNothing);
        expectFiltered();

        await tester.tap(find.byKey(const ValueKey('sidebar-menu')));
        await tester.pumpAndSettle();
        expect(sidebar, findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(sidebar, findsNothing);
        expectFiltered();
      });

      testWidgets('a swipe right on Notes, the first tab, pulls the sidebar '
          'out and keeps the filter', (tester) async {
        final tags = TagStore(store);
        await pumpHome(tester, tags: tags);
        await filterByTag(tester, tags);

        await tester.drag(find.byType(PhoneHomeHeader), const Offset(120, 0));
        await tester.pumpAndSettle();
        expect(sidebar, findsOneWidget);
        expect(tasksPage, findsNothing);
        expect(barTab(tester), PhoneTab.notes);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(sidebar, findsNothing);
        expectFiltered();
      });

      testWidgets('Back from Tasks comes to Notes with its filter kept', (
        tester,
      ) async {
        final tags = TagStore(store);
        await pumpHome(tester, tags: tags);
        await filterByTag(tester, tags);
        await tester.tap(barTasks);
        await tester.pumpAndSettle();
        expect(tasksPage, findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tasksPage, findsNothing);
        expectFiltered();
      });

      testWidgets('the picks wait on Notes: no selection bar on Tasks, and '
          'it is back on the return', (tester) async {
        await pumpHome(tester);
        await tester.longPress(groceries);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Select'));
        await tester.pumpAndSettle();
        final bar = find.text('1 selected');
        expect(bar, findsOneWidget);

        await tester.tap(barTasks);
        await tester.pumpAndSettle();
        expect(tasksPage, findsOneWidget);
        expect(bar, findsNothing);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tasksPage, findsNothing);
        expect(bar, findsOneWidget);
      });

      testWidgets('the list comes back from Tasks where it was scrolled to', (
        tester,
      ) async {
        await notes.load();
        for (var index = 0; index < 30; index++) {
          notes.create(body: 'Note $index');
        }
        await pumpHome(tester);
        ScrollPosition list() => tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(ListView),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        await tester.drag(find.byType(ListView).first, const Offset(0, -400));
        await tester.pumpAndSettle();
        final scrolled = list().pixels;
        expect(scrolled, greaterThan(0));

        // Scrolling down shrank the bar to Notes; a tap brings its tabs back.
        await tester.tap(find.byKey(const ValueKey('phone-bar-shrunk')));
        await tester.pumpAndSettle();
        expect(list().pixels, scrolled);
        await tester.tap(barTasks);
        await tester.pumpAndSettle();
        await tester.tap(barNotes);
        await tester.pumpAndSettle();
        expect(list().pixels, scrolled);

        // Drawings, from the sidebar, takes Notes' place, and All notes
        // comes back from it as it was left (KAP-1046).
        await openPhoneDrawings(tester);
        await tester.tap(barNotes);
        await tester.pumpAndSettle();
        expect(list().pixels, scrolled);
      });

      testWidgets("the bar's Notes, tapped again, still resets the list", (
        tester,
      ) async {
        final tags = TagStore(store);
        await pumpHome(tester, tags: tags);
        await filterByTag(tester, tags);
        expectFiltered();

        await tester.tap(barNotes);
        await tester.pumpAndSettle();
        expect(dot, findsNothing);
        expect(groceries, findsOneWidget);
      });

      testWidgets("the bar's Notes, tapped again on Drawings, comes back to "
          'Notes', (tester) async {
        await pumpHome(tester);
        await openPhoneDrawings(tester);
        expect(notesTitle, findsNothing);

        await tester.tap(barNotes);
        await tester.pumpAndSettle();
        expect(notesTitle, findsOneWidget);
        expect(groceries, findsOneWidget);
      });

      testWidgets("Drawings keeps the bar's Notes lit, the bar's Tasks lights "
          "Tasks, and the bar's Notes back keeps the filter", (tester) async {
        final tags = TagStore(store);
        await pumpHome(tester, tags: tags);
        PhoneTab highlighted() =>
            tester.widget<PhoneSpaces>(find.byType(PhoneSpaces)).tab;

        await openPhoneDrawings(tester);
        expect(highlighted(), PhoneTab.notes);
        await tester.tap(barNotes);
        await tester.pumpAndSettle();
        await filterByTag(tester, tags);

        await tester.tap(barTasks);
        await tester.pumpAndSettle();
        expect(tasksPage, findsOneWidget);
        expect(highlighted(), PhoneTab.tasks);

        await tester.tap(barNotes);
        await tester.pumpAndSettle();
        expect(tasksPage, findsNothing);
        expectFiltered();
      });

      testWidgets('a slow 60 pt drag stays put', (tester) async {
        await pumpHome(tester);
        await tester.timedDrag(
          find.byType(PhoneHomeHeader),
          const Offset(-60, 0),
          const Duration(milliseconds: 600),
        );
        await tester.pumpAndSettle();
        expect(tasksPage, findsNothing);
      });

      testWidgets('a slow 100 pt drag turns the tab', (tester) async {
        await pumpHome(tester);
        await tester.timedDrag(
          find.byType(PhoneHomeHeader),
          const Offset(-100, 0),
          const Duration(milliseconds: 1000),
        );
        await tester.pumpAndSettle();
        expect(tasksPage, findsOneWidget);
      });

      testWidgets('a short slow swipe stays put, and a short fast one turns '
          'the tab', (tester) async {
        await pumpHome(tester);
        final header = find.byType(PhoneHomeHeader);

        await tester.timedDrag(
          header,
          const Offset(-40, 0),
          const Duration(milliseconds: 400),
        );
        await tester.pumpAndSettle();
        expect(tasksPage, findsNothing);
        expect(notesTitle, findsOneWidget);

        await tester.fling(header, const Offset(-60, 0), 1000);
        await tester.pumpAndSettle();
        expect(tasksPage, findsOneWidget);
      });

      testWidgets("a swipe on Drawings turns the tab, as Drawings takes "
          "Notes' place, and Notes comes back on Drawings (KAP-1046)", (
        tester,
      ) async {
        await pumpHome(tester);
        await openPhoneDrawings(tester);

        final title = find.byKey(const ValueKey('phone-list-title'));
        await tester.drag(title, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(sidebar, findsNothing);
        expect(tasksPage, findsOneWidget);
        await tester.tap(barNotes);
        await tester.pumpAndSettle();
        expect(tasksPage, findsNothing);
        expect(tester.widget<Text>(title).data, 'Drawings');
      });

      testWidgets("Tasks' title counts the open tasks, and Today shows its "
          'date', (tester) async {
        notes = NotesStore(store, now: noonClock());
        await notes.load();
        notes.create(
          body: 'Errands\n☐ Post the parcel\n☐ Call the bank\n☐ Book flights',
        );
        await pumpHome(tester);
        expect(
          find.descendant(of: notesTitle, matching: find.text('2')),
          findsOneWidget,
          reason: 'with no Notebooks beside it, Notes has room for its count',
        );

        await tester.tap(barTasks);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: tasksTitle, matching: find.text('3')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: tasksPage,
            matching: find.text(SidebarTimestamp.weekdayAndDay(notes.now())),
          ),
          findsOneWidget,
        );
      });

      testWidgets("a row's own swipe still opens its actions rather than "
          'turning to Tasks', (tester) async {
        await pumpHome(tester);

        await tester.drag(groceries, const Offset(-200, 0));
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('swipe-pin-$groceriesId')), findsOneWidget);
        expect(tasksPage, findsNothing);
        expect(notesTitle, findsOneWidget);
      });

      // Plain Home has no level to go back to, so its left edge keeps the
      // tag chips' and the rows' own drags.
      testWidgets('on plain Home, a right drag from the left edge scrolls '
          'the tag chips back', (tester) async {
        final tags = TagStore(store);
        await pumpHome(tester, tags: tags);
        for (var i = 1; i <= 8; i++) {
          tags.addTag(groceriesId, tags.create('Travel plans $i')!.id);
        }
        await tester.pumpAndSettle();
        await openPhoneFilters(tester);
        final row = find.byKey(const ValueKey('phone-filter-row'));
        final chips = tester.state<ScrollableState>(
          find.descendant(of: row, matching: find.byType(Scrollable)),
        );
        await tester.drag(row, const Offset(-300, 0));
        await tester.pumpAndSettle();
        final scrolled = chips.position.pixels;
        expect(scrolled, greaterThan(100));

        await tester.dragFrom(
          Offset(10, tester.getCenter(row).dy),
          const Offset(100, 0),
        );
        await tester.pumpAndSettle();
        expect(chips.position.pixels, lessThan(scrolled - 50));
        expect(sidebar, findsNothing);
      });

      testWidgets('on plain Home, a right drag from the left edge closes an '
          'open row', (tester) async {
        await pumpHome(tester);
        await tester.drag(groceries, const Offset(-200, 0));
        await tester.pumpAndSettle();
        final pin = find.byKey(ValueKey('swipe-pin-$groceriesId'));
        expect(pin.hitTestable(), findsOneWidget);

        await tester.dragFrom(
          Offset(10, tester.getCenter(groceries).dy),
          const Offset(200, 0),
        );
        await tester.pumpAndSettle();
        expect(pin.hitTestable(), findsNothing);
        expect(
          tester.getTopLeft(groceries).dx,
          44,
          reason: "at rest, right of the rail's column",
        );
      });

      testWidgets('on plain Home, a left drag from the left edge over a row '
          "opens the row's actions rather than turning to Tasks", (
        tester,
      ) async {
        await pumpHome(tester);

        await tester.dragFrom(
          Offset(
            tester.getTopLeft(groceries).dx + 10,
            tester.getCenter(groceries).dy,
          ),
          const Offset(-200, 0),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('swipe-pin-$groceriesId')), findsOneWidget);
        expect(tasksPage, findsNothing);
        expect(notesTitle, findsOneWidget);
      });

      testWidgets('Back from Tasks goes to Notes rather than leaving', (
        tester,
      ) async {
        await pumpHome(tester);
        await tester.tap(barTasks);
        await tester.pumpAndSettle();
        expect(tasksPage, findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tasksPage, findsNothing);
        expect(groceries, findsOneWidget);
      });

      group('a task opened (M14)', () {
        const trip =
            'Lisbon trip\n☐ Book the train\n☐ Pack the adapters\n'
            '☐ Renew the passport\n  It runs out in May.\n☐ Buy euros';
        final taskPage = find.byKey(const ValueKey('task-sheet'));
        final bar = find.byKey(const ValueKey('phone-bar'));

        Future<void> openTask(WidgetTester tester) async {
          await pumpHome(tester, also: trip);
          await tester.tap(barTasks);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Renew the passport'));
          await tester.pumpAndSettle();
          expect(taskPage, findsOneWidget);
        }

        testWidgets('opens its Task sheet over the list and the bar, and '
            'Done comes back', (tester) async {
          await openTask(tester);
          expect(bar.hitTestable(), findsNothing);
          expect(find.text('It runs out in May.'), findsOneWidget);

          await tester.tap(find.byKey(const ValueKey('task-done')));
          await tester.pumpAndSettle();
          expect(taskPage, findsNothing);
          expect(tasksPage.hitTestable(), findsOneWidget);
          expect(tasksTitle.hitTestable(), findsOneWidget);
        });

        testWidgets("a row's menu covers the whole screen, the bar too, and "
            'a tap anywhere closes it', (tester) async {
          await pumpHome(tester, also: trip);
          await tester.tap(barTasks);
          await tester.pumpAndSettle();
          await tester.longPress(find.text('Buy euros'));
          await tester.pumpAndSettle();
          final doNow = find.byKey(const ValueKey('task-menu-Do now'));
          expect(doNow, findsOneWidget);
          expect(bar.hitTestable(), findsNothing);
          await tester.tapAt(const Offset(8, 8));
          await tester.pumpAndSettle();
          expect(doNow, findsNothing);
          expect(bar.hitTestable(), findsOneWidget);
        });

        for (final (name, opener) in [
          ('the filter menu', 'tasks-filters'),
          ('the note chooser', 'tasks-note-picker'),
        ]) {
          testWidgets('$name covers the whole screen, the bar too, and a '
              'tap anywhere closes it', (tester) async {
            await pumpHome(tester, also: trip);
            await tester.tap(barTasks);
            await tester.pumpAndSettle();
            if (opener == 'tasks-note-picker') {
              await tester.tap(find.byKey(const ValueKey('phone-new')));
              await tester.pumpAndSettle();
              // With no keyboard to dock over, the add row sits clear of
              // the floating bar and its +.
              expect(
                tester.getRect(find.byKey(ValueKey(opener))).bottom,
                lessThanOrEqualTo(
                  tester.getRect(find.byKey(const ValueKey('phone-new'))).top,
                ),
              );
            }
            if (opener == 'tasks-filters') {
              // Filter in the ask bar's box opens it (KAP-1000).
              await tester.tap(find.byKey(const ValueKey('kapy-ask-bar')));
              await tester.pumpAndSettle();
              await tester.tap(
                find.byKey(const ValueKey('kapy-ask-task-filter')),
              );
            } else {
              await tester.tap(find.byKey(ValueKey(opener)));
            }
            await tester.pumpAndSettle();
            final items = find.byWidgetPredicate(
              (widget) => widget is PopupMenuItem,
            );
            expect(items, findsWidgets);
            expect(bar.hitTestable(), findsNothing);
            await tester.tapAt(const Offset(8, 8));
            await tester.pumpAndSettle();
            expect(items, findsNothing);
            expect(bar.hitTestable(), findsOneWidget);
          });
        }

        testWidgets("the system back comes back to Tasks, and only then "
            'to Notes', (tester) async {
          await openTask(tester);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(taskPage, findsNothing);
          expect(tasksPage, findsOneWidget);

          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(tasksPage, findsNothing);
          expect(groceries, findsOneWidget);
        });

        testWidgets("a sideways swipe on the sheet doesn't turn Home to "
            'Notes', (tester) async {
          await openTask(tester);
          await tester.dragFrom(const Offset(200, 600), const Offset(200, 0));
          await tester.pumpAndSettle();
          expect(taskPage, findsOneWidget);
          expect(find.byType(TasksScreen, skipOffstage: false), findsOneWidget);
        });

        for (final reduceMotion in [false, true]) {
          testWidgets('Tasks tapped again goes back to the top of its list, '
              '${reduceMotion ? 'at once with Reduce Motion' : 'scrolling'}', (
            tester,
          ) async {
            if (reduceMotion) {
              tester.platformDispatcher.accessibilityFeaturesTestValue =
                  const FakeAccessibilityFeatures(disableAnimations: true);
              addTearDown(
                tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
              );
            }
            await notes.load();
            for (var i = 0; i < 30; i++) {
              notes.create(body: 'Chores $i\n☐ Sweep the hall $i');
            }
            await pumpHome(tester);
            await tester.tap(barTasks);
            await tester.pumpAndSettle();

            ScrollPosition list() => tester
                .state<ScrollableState>(
                  find
                      .descendant(
                        of: tasksPage,
                        matching: find.byType(Scrollable),
                      )
                      .first,
                )
                .position;
            await tester.drag(tasksPage, const Offset(0, -500));
            await tester.pumpAndSettle();
            final scrolled = list().pixels;
            expect(scrolled, greaterThan(0));

            // Scrolling down shrank the bar; a tap brings its tabs back
            // where they were.
            await tester.tap(find.byKey(const ValueKey('phone-bar-shrunk')));
            await tester.pumpAndSettle();
            expect(list().pixels, scrolled);
            await tester.tap(barTasks);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 100));
            if (reduceMotion) {
              expect(list().pixels, 0);
            } else {
              expect(list().pixels, inExclusiveRange(0, scrolled));
            }
            await tester.pumpAndSettle();
            expect(list().pixels, 0);
            expect(tasksPage.hitTestable(), findsOneWidget);
          });
        }

        testWidgets("the sheet's Note row opens the note at the task's line", (
          tester,
        ) async {
          await openTask(tester);
          await tester.tap(find.byKey(const ValueKey('task-note-row')));
          await tester.pumpAndSettle();
          expect(tasksPage, findsNothing);
          final field = tester.widget<NoteField>(
            find.descendant(of: find.byType(NoteEditor), matching: noteField),
          );
          expect(field.controller.text, startsWith('Lisbon trip'));
          final line = '☐ Renew the passport';
          expect(
            field.controller.selection,
            TextSelection.collapsed(offset: trip.indexOf(line) + line.length),
          );
        });
      });
    });

    group('Folders', () {
      late FolderStore folders;
      late Folder work;
      late Folder clients;
      late Folder acme;
      final menu = find.byKey(const ValueKey('sidebar-menu'));
      final barNotes = find.byKey(const ValueKey('bar-notes'));
      final home = find.byKey(const ValueKey('home-title-notes'));
      final title = find.byKey(const ValueKey('phone-list-title'));
      final brief = find.widgetWithText(NoteRow, 'Acme brief');
      final groceries = find.widgetWithText(NoteRow, 'Groceries');
      PhoneTab lit(WidgetTester tester) =>
          tester.widget<PhoneSpaces>(find.byType(PhoneSpaces)).tab;
      String titleOf(WidgetTester tester) => tester.widget<Text>(title).data!;
      Finder page(Folder folder) =>
          find.byKey(ValueKey('phone-folder-${folder.id}'));

      Future<void> pumpFolders(
        WidgetTester tester, {
        Size size = const Size(393, 852),
        TextScaler? textScaler,
        bool tasks = false,
      }) async {
        folders = FolderStore(store);
        await folders.load();
        await notes.load();
        final note = notes.create(body: 'Acme brief\nScope and dates');
        notes.create(body: 'Groceries\nOat milk');
        final drawing = notes.create(drawing: true);
        notes.updateDrawing(drawing.id, NoteDrawing.empty, title: 'Deck flow');
        work = folders.create('Work')!;
        clients = folders.create('Clients', parentId: work.id)!;
        acme = folders.create('Acme', parentId: clients.id)!;
        folders.file([note.id], acme.id);
        await pumpApp(
          tester,
          size: size,
          textScaler: textScaler,
          folders: folders,
          tasks: tasks
              ? TaskLibrary(
                  notes: notes,
                  store: store,
                  storage: MemoryDocStorage(),
                )
              : null,
        );
        await showNotesList(tester);
      }

      Future<void> tap(WidgetTester tester, Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      // A phone's notebooks are in the sidebar, which ☰ opens from Notes.
      Future<void> showSidebar(WidgetTester tester) async {
        if (menu.hitTestable().evaluate().isEmpty) await tap(tester, barNotes);
        await tap(tester, menu);
      }

      Future<void> openFolder(WidgetTester tester, Folder folder) async {
        // At large text a row can sit below the sidebar's foot: scrolled up
        // first, as a person would.
        Future<void> reach(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
          await tap(tester, finder);
        }

        await showSidebar(tester);
        final row = find.byKey(ValueKey('sidebar-notebook-${folder.id}'));
        if (row.evaluate().isEmpty) {
          await reach(find.byKey(ValueKey('sidebar-fold-${work.id}')));
          await reach(find.byKey(ValueKey('sidebar-fold-${clients.id}')));
        }
        // Its name, as the arrow after it folds the notebooks inside.
        await reach(find.descendant(of: row, matching: find.text(folder.name)));
      }

      testWidgets("after a visit to Tasks a notebook's note still opens, "
          "Notes comes back on the notebook, and the bar's Notes again goes "
          'to Notes', (tester) async {
        await pumpFolders(tester, tasks: true);
        // It opens on the newest note, a drawing, so on Drawings.
        await tap(tester, barNotes);
        await tap(tester, find.byKey(const ValueKey('bar-tasks')));
        expect(find.byType(TasksScreen), findsOneWidget);

        await openFolder(tester, work);
        await tap(tester, brief);
        expect(find.byType(NoteEditor), findsOneWidget);
        expect(openNoteBody(tester), startsWith('Acme brief'));

        await tap(tester, find.byKey(const ValueKey('note-back')));
        await tap(tester, find.byKey(const ValueKey('bar-tasks')));
        await tap(tester, barNotes);
        expect(find.byType(TasksScreen), findsNothing);
        expect(page(work), findsOneWidget);
        await tap(tester, barNotes);
        expect(page(work), findsNothing);
        expect(home, findsOneWidget);
        expect(groceries, findsOneWidget);
      });

      testWidgets('on an iPhone, a swipe in from the left edge opens the '
          'sidebar on a notebook from it, on Drawings and on Notes, as each '
          "takes Notes' place (KAP-1046)", (tester) async {
        await pumpFolders(tester);
        final sidebarRow = find.byKey(ValueKey('sidebar-notebook-${work.id}'));
        Future<void> swipe(Finder row) async {
          await tester.dragFrom(
            Offset(2, tester.getCenter(row).dy),
            const Offset(300, 0),
          );
          await tester.pumpAndSettle();
        }

        await openFolder(tester, work);
        await swipe(brief);
        expect(sidebarRow.hitTestable(), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(page(work), findsOneWidget);
        expect(lit(tester), PhoneTab.notes);

        await openPhoneDrawings(tester);
        await swipe(find.text('Deck flow'));
        expect(sidebarRow.hitTestable(), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(title, findsOneWidget);
        expect(lit(tester), PhoneTab.notes);

        await tap(tester, barNotes);
        await swipe(groceries);
        expect(
          find.byKey(ValueKey('sidebar-notebook-${work.id}')).hitTestable(),
          findsOneWidget,
        );
        expect(lit(tester), PhoneTab.notes);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

      testWidgets("Drawings' title is in the hand face, its count small beside "
          "it, its Pinned label is D's 17 pt section heading (M03), and Recent "
          'a quiet 13 pt label (20AF-0)', (tester) async {
        await pumpFolders(tester);
        final shelf = notes.create(drawing: true);
        notes.updateDrawing(shelf.id, NoteDrawing.empty, title: 'Shelf plan');
        notes.togglePinned(shelf.id);
        await openPhoneDrawings(tester);
        final palette = tester.element(title).palette;

        final heading = tester.widget<Text>(title).style!;
        expect(heading.fontFamily, AppFonts.hand);
        expect(heading.fontSize, 30);
        expect(heading.height, 36 / 30);
        expect(heading.color, palette.textHeading);
        final count = tester
            .widget<Text>(
              find.descendant(
                of: find.byType(PhoneListTitle),
                matching: find.text('2'),
              ),
            )
            .style!;
        expect(count.fontFamily, AppFonts.ui);
        expect(count.fontSize, 13);
        expect(count.color, palette.textQuiet);

        final pinned = tester.widget<Text>(find.text('Pinned')).style!;
        expect(pinned.fontFamily, AppFonts.ui);
        expect(pinned.fontSize, 17);
        expect(pinned.height, 22 / 17);
        expect(pinned.color, palette.textPrimary);
        final recent = find.text('Recent');
        final quiet = tester.widget<Text>(recent).style!;
        expect(quiet.fontFamily, AppFonts.ui);
        expect(quiet.fontSize, 13);
        expect(quiet.height, 18 / 13);
        expect(quiet.color, palette.textQuiet);
        expect(tester.getTopLeft(recent).dx, 20);
      });

      testWidgets("a folder's page has no search well, its Add notes is in "
          'its ···, 44 pt, and an empty one says so with Add notes of its '
          'own', (tester) async {
        await pumpFolders(tester);
        await openFolder(tester, work);
        expect(find.byKey(const ValueKey('sidebar-search-box')), findsNothing);
        expect(find.byKey(const ValueKey('phone-filters')), findsNothing);
        expect(find.byKey(const ValueKey('kapy-ask-bar')), findsOneWidget);
        await tap(tester, find.byKey(const ValueKey('page-list-more')));
        final add = find.byKey(ValueKey('notebook-add-${work.id}'));
        expect(tester.getSize(add).height, 44);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(add, findsNothing);
        expect(find.text('Nothing in this notebook yet'), findsNothing);

        final personal = folders.create('Personal')!;
        await openFolder(tester, personal);
        expect(find.text('Nothing in this notebook yet'), findsOneWidget);
        await tap(tester, find.byKey(const ValueKey('phone-folder-empty-add')));
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('add-notes')),
            matching: find.text('Add notes to Personal'),
          ),
          findsOneWidget,
        );

        // Under a filter an empty list may only be filtered, so it doesn't
        // say the folder is empty or offer to fill it.
        await tester.tapAt(const Offset(196, 40));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('add-notes')), findsNothing);
        await openPhoneFilters(tester);
        await tap(tester, find.byKey(const ValueKey('sidebar-notes-filter')));
        await tap(tester, find.byKey(const ValueKey('media-filter-Voice')));
        expect(find.text('Nothing in this notebook yet'), findsNothing);
        expect(
          find.byKey(const ValueKey('phone-folder-empty-add')),
          findsNothing,
        );
      });

      group('with the keyboard up', () {
        final sheet = find.byKey(const ValueKey('add-notes'));
        final field = find.byKey(const ValueKey('add-notes-field'));
        final add = find.byKey(const ValueKey('add-notes-add'));
        Future<void> keyboard(WidgetTester tester, double height) async {
          tester.view.viewInsets = FakeViewPadding(bottom: height);
          addTearDown(tester.view.resetViewInsets);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        testWidgets('on a small phone turned on its side, Add notes lets its '
            'title and field scroll away, and Add stays on the sheet', (
          tester,
        ) async {
          await pumpFolders(tester, size: const Size(375, 667));
          final groceriesId = notes.notes
              .firstWhere((note) => note.title == 'Groceries')
              .id;
          await openFolder(tester, clients);
          await openAddNotes(tester, clients);
          await tester.showKeyboard(field);
          tester.view.physicalSize = const Size(667, 375);
          await keyboard(tester, 200);
          expect(
            tester.getRect(add).bottom,
            lessThanOrEqualTo(tester.getRect(sheet).bottom),
          );
          final row = find.byKey(ValueKey('add-note-$groceriesId'));
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          await tap(tester, row);
          await tap(tester, add);
          expect(folders.tree.folderOf(groceriesId), clients.id);
        });

        testWidgets('at 3.1× text, Add notes with no match reads to its end', (
          tester,
        ) async {
          await pumpFolders(
            tester,
            size: const Size(375, 667),
            textScaler: const TextScaler.linear(3.1),
          );
          await openFolder(tester, work);
          await openAddNotes(tester, work);
          await tester.enterText(field, 'zebra');
          await keyboard(tester, 260);
          final detail = find.text(
            'Notes already in a notebook aren’t listed here.',
          );
          await tester.ensureVisible(detail);
          await tester.pumpAndSettle();
          expect(
            tester.getRect(detail).bottom,
            lessThanOrEqualTo(tester.getRect(sheet).bottom),
          );
        });

        testWidgets("at 3.1× text, an empty folder's Add notes stays in reach "
            'above it', (tester) async {
          await pumpFolders(
            tester,
            size: const Size(375, 667),
            textScaler: const TextScaler.linear(3.1),
          );
          final personal = folders.create('Personal')!;
          await openFolder(tester, personal);
          await keyboard(tester, 260);
          final empty = find.byKey(const ValueKey('phone-folder-empty-add'));
          await tester.ensureVisible(empty);
          await tester.pumpAndSettle();
          expect(empty.hitTestable(), findsOneWidget);
          await tap(tester, empty);
          expect(sheet, findsOneWidget);
        });
      });

      testWidgets('Add notes lists the notes in no folder; the ticked ones go '
          'into the folder together, the sheet closes, and Undo takes them '
          'back out', (tester) async {
        await pumpFolders(tester);
        final fish = notes.create(body: 'Fish market\nSaturday');
        await openFolder(tester, clients);
        await openAddNotes(tester, clients);
        final sheet = find.byKey(const ValueKey('add-notes'));
        Finder inSheet(String text) =>
            find.descendant(of: sheet, matching: find.text(text));
        expect(inSheet('Add notes to Clients'), findsOneWidget);
        expect(inSheet('2 not in a notebook'), findsOneWidget);
        expect(inSheet('Fish market'), findsOneWidget);
        expect(inSheet('Groceries'), findsOneWidget);
        expect(inSheet('Acme brief'), findsNothing);
        expect(inSheet('Deck flow'), findsNothing);
        // A note changed today gives its time, as 20KL-0's rows do (A9).
        expect(
          find.descendant(
            of: sheet,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Text &&
                  RegExp(r'^\d{1,2}:\d{2}$').hasMatch(widget.data ?? ''),
            ),
          ),
          findsWidgets,
        );
        expect(inSheet('Today'), findsNothing);
        expect(
          tester.getRect(inSheet('Fish market')).top,
          lessThan(tester.getRect(inSheet('Groceries')).top),
        );
        final add = find.byKey(const ValueKey('add-notes-add'));
        expect(
          find.descendant(of: add, matching: find.text('Add notes')),
          findsOneWidget,
        );
        await tap(tester, add);
        expect(sheet, findsOneWidget);

        await tap(tester, find.byKey(ValueKey('add-note-${fish.id}')));
        expect(
          tester.getSemantics(find.byKey(ValueKey('add-note-${fish.id}'))),
          isSemantics(isChecked: true),
        );
        expect(
          find.descendant(of: add, matching: find.text('Add 1 note')),
          findsOneWidget,
        );
        await tap(tester, find.byKey(const ValueKey('add-notes-select-all')));
        expect(
          find.byKey(const ValueKey('add-notes-select-all')),
          findsNothing,
        );
        expect(
          find.descendant(of: add, matching: find.text('Add 2 notes')),
          findsOneWidget,
        );
        await tap(tester, add);
        expect(sheet, findsNothing);
        expect(folders.tree.folderOf(fish.id), clients.id);
        expect(find.text('Added 2 notes to “Clients”'), findsOneWidget);
        expect(find.widgetWithText(NoteRow, 'Fish market'), findsOneWidget);
        expect(groceries, findsOneWidget);

        await tap(tester, find.text('Undo'));
        expect(folders.tree.folderOf(fish.id), isNull);
        expect(find.widgetWithText(NoteRow, 'Fish market'), findsNothing);
        expect(groceries, findsNothing);
      });

      testWidgets("Add notes' Find a note narrows it, and with a note filed "
          'meanwhile the sheet keeps up, then says every note is in a '
          'folder', (tester) async {
        await pumpFolders(tester);
        final groceriesId = notes.notes
            .firstWhere((note) => note.title == 'Groceries')
            .id;
        await openFolder(tester, clients);
        await openAddNotes(tester, clients);
        final field = find.byKey(const ValueKey('add-notes-field'));
        await tester.enterText(field, 'zebra');
        await tester.pumpAndSettle();
        expect(find.text('No notes match “zebra”'), findsOneWidget);
        await tester.enterText(field, 'oat');
        await tester.pumpAndSettle();
        final row = find.byKey(ValueKey('add-note-$groceriesId'));
        expect(row, findsOneWidget);
        await tap(tester, row);

        folders.file([groceriesId], work.id);
        await tester.pumpAndSettle();
        expect(row, findsNothing);
        expect(find.text('Every note is in a notebook'), findsOneWidget);
        expect(find.byKey(const ValueKey('add-notes-add')), findsNothing);
      });

      for (final scale in [1.3, 3.1]) {
        testWidgets('on an SE at $scale× text Add notes fits, and its rows, '
            'Select all, field and Add take at least 44 pt', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pumpFolders(tester, size: const Size(375, 667));
          final groceriesId = notes.notes
              .firstWhere((note) => note.title == 'Groceries')
              .id;
          await openFolder(tester, clients);
          expect(tester.takeException(), isNull);
          await tap(tester, find.byKey(const ValueKey('page-list-more')));
          final add = find.byKey(ValueKey('notebook-add-${clients.id}'));
          expect(tester.getSize(add).height, greaterThanOrEqualTo(44));
          await tap(tester, add);
          expect(tester.takeException(), isNull);
          for (final target in [
            find.byKey(ValueKey('add-note-$groceriesId')),
            find.byKey(const ValueKey('add-notes-select-all')),
            find.byKey(const ValueKey('add-notes-field')),
            find.byKey(const ValueKey('add-notes-add')),
          ]) {
            final size = tester.getSize(target);
            expect(size.height, greaterThanOrEqualTo(44), reason: '$target');
          }
          await tap(tester, find.byKey(ValueKey('add-note-$groceriesId')));
          await tap(tester, find.byKey(const ValueKey('add-notes-add')));
          expect(tester.takeException(), isNull);
          expect(folders.tree.folderOf(groceriesId), clients.id);
        });
      }

      testWidgets("Add notes' sheet has round ticks in the deeper orange, a "
          'title at 17 / 22 semibold, 20 corners and an orange Add label', (
        tester,
      ) async {
        await pumpFolders(tester);
        final groceriesId = notes.notes
            .firstWhere((note) => note.title == 'Groceries')
            .id;
        await openFolder(tester, clients);
        await openAddNotes(tester, clients);
        final palette = tester
            .element(find.byKey(const ValueKey('add-notes')))
            .palette;
        final off = find.byKey(const ValueKey('add-tick-off'));
        expect(off, findsWidgets);
        final ring =
            tester.widget<Container>(off.first).decoration! as BoxDecoration;
        expect(ring.shape, BoxShape.circle);
        expect(ring.border!.top.color, palette.checkboxBorder);
        await tap(tester, find.byKey(ValueKey('add-note-$groceriesId')));
        final tick = tester.widget<Container>(
          find.byKey(const ValueKey('add-tick-on')),
        );
        final disc = tick.decoration! as BoxDecoration;
        expect(disc.shape, BoxShape.circle);
        expect(disc.color, palette.accentFill);
        expect(
          tester.getSize(find.byKey(const ValueKey('add-tick-on'))),
          const Size(20, 20),
        );
        final title = tester.widget<Text>(find.text('Add notes to Clients'));
        expect(title.style!.fontSize, 17);
        expect(title.style!.height! * 17, 22);
        expect(title.style!.fontWeight, FontWeight.w600);
        final label = tester.widget<Text>(find.text('Add 1 note'));
        expect(label.style!.color, palette.accentText);
        expect(label.style!.fontWeight, FontWeight.w600);
        final sheet = find.ancestor(
          of: find.byKey(const ValueKey('add-notes')),
          matching: find.byType(DecoratedBox),
        );
        final surface =
            tester.widget<DecoratedBox>(sheet.first).decoration
                as BoxDecoration;
        expect(
          surface.borderRadius,
          const BorderRadius.vertical(top: Radius.circular(20)),
        );
        expect(
          tester.getSize(sheet.first).height,
          closeTo(852 * 572 / 780, 0.01),
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('add-notes-add'))).height,
          50,
        );
      });

      testWidgets('Back in a notebook lets the picks go first, then goes to '
          'Notes', (tester) async {
        await pumpFolders(tester);
        await openFolder(tester, work);
        await tester.longPress(brief);
        await tester.pumpAndSettle();
        await tap(tester, find.text('Select'));
        final picked = find.text('1 selected');
        expect(picked, findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(picked, findsNothing);
        expect(find.byKey(ValueKey('phone-folder-${work.id}')), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(page(work), findsNothing);
        expect(home, findsOneWidget);
      });

      testWidgets('+ in a folder files the new note there', (tester) async {
        await pumpFolders(tester);
        await openFolder(tester, work);
        final before = {for (final note in notes.notes) note.id};

        await tap(tester, find.byKey(const ValueKey('phone-new')));
        await tap(tester, find.byKey(const ValueKey('phone-new-note')));
        final made = notes.notes.singleWhere(
          (note) => !before.contains(note.id),
        );
        expect(folders.tree.folderOf(made.id), work.id);
        expect(find.byType(NoteEditor), findsOneWidget);
      });

      testWidgets("Notes' search finds a notebook, and choosing it opens it "
          'over Notes', (tester) async {
        await pumpFolders(tester);
        await tap(tester, find.byKey(const ValueKey('kapy-ask-bar')));
        await tester.enterText(
          find.byKey(const ValueKey('kapy-ask-field')),
          'Acme',
        );
        await tester.pumpAndSettle();
        await tap(tester, find.byKey(const ValueKey('command-menu-row-Acme')));
        expect(page(acme), findsOneWidget);
        expect(lit(tester), PhoneTab.notes);
        expect(brief, findsOneWidget);
      });

      testWidgets('with its notebook deleted, its page goes and Notes stays', (
        tester,
      ) async {
        await pumpFolders(tester);
        await openFolder(tester, work);
        folders.delete(work.id);
        await tester.pumpAndSettle();
        expect(page(work), findsNothing);
        expect(home, findsOneWidget);
        expect(lit(tester), PhoneTab.notes);
      });

      testWidgets("Pinned doesn't narrow a folder, and its title counts the "
          'folder alone', (tester) async {
        await pumpFolders(tester);
        final invoice = notes.create(body: 'Acme invoice\nNet 30');
        folders.file([invoice.id], acme.id);
        notes.togglePinned(invoice.id);
        await tap(tester, barNotes);
        await viewAllPinned(tester);
        expect(find.widgetWithText(NoteRow, 'Groceries'), findsNothing);

        await openFolder(tester, acme);
        expect(brief, findsOneWidget);
        expect(find.widgetWithText(NoteRow, 'Acme invoice'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(PhoneListTitle),
            matching: find.text('2'),
          ),
          findsOneWidget,
        );
      });

      testWidgets('a nested notebook opens from the sidebar with its notes, '
          "in Notes' place; opened card by card instead, its arrow and Back "
          'go back a notebook at a time, then to Notes (KAP-1046)', (
        tester,
      ) async {
        final back = find.byKey(const ValueKey('page-back'));
        Finder card(Folder folder) =>
            find.byKey(ValueKey('page-notebook-${folder.id}'));
        await pumpFolders(tester);
        await openFolder(tester, acme);
        expect(page(acme), findsOneWidget);
        expect(titleOf(tester), 'Acme');
        expect(brief, findsOneWidget);
        expect(groceries, findsNothing);
        expect(lit(tester), PhoneTab.notes);
        expect(back, findsNothing);
        expect(menu, findsOneWidget);

        await openFolder(tester, work);
        await tap(tester, card(clients));
        await tap(tester, card(acme));
        expect(page(acme), findsOneWidget);
        expect(menu, findsNothing);
        await tap(tester, back);
        expect(page(acme), findsNothing);
        expect(page(clients), findsOneWidget);
        expect(titleOf(tester), 'Clients');

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(page(work), findsOneWidget);
        expect(back, findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(page(work), findsNothing);
        expect(home, findsOneWidget);
        expect(lit(tester), PhoneTab.notes);
        expect(groceries, findsOneWidget);
      });

      testWidgets("the bar's Notes tapped again takes a nested notebook's "
          'page straight to Notes', (tester) async {
        await pumpFolders(tester);
        await openFolder(tester, acme);
        expect(page(acme), findsOneWidget);
        expect(brief, findsOneWidget, reason: 'a notebook holds its notes');

        await tap(tester, barNotes);
        expect(page(acme), findsNothing);
        expect(page(clients), findsNothing);
        expect(home, findsOneWidget);
      });

      testWidgets('Drawings opens from the sidebar in Notes\' place with Notes '
          "still lit, ☰ and no arrow; Back and the bar's Notes go to Notes", (
        tester,
      ) async {
        await pumpFolders(tester);
        await openPhoneDrawings(tester);
        expect(titleOf(tester), 'Drawings');
        expect(find.byType(PhoneDrawingRowFace), findsOneWidget);
        expect(lit(tester), PhoneTab.notes);
        expect(find.byKey(const ValueKey('page-back')), findsNothing);
        expect(menu, findsOneWidget);

        await openPhoneDrawings(tester);
        expect(titleOf(tester), 'Drawings');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(home, findsOneWidget);

        await openPhoneDrawings(tester);
        await tap(tester, barNotes);
        expect(lit(tester), PhoneTab.notes);
        expect(home, findsOneWidget);
        expect(find.byType(PhoneDrawingRowFace), findsNothing);
      });

      testWidgets('a folder and a subfolder are the day list\'s rows under '
          'its day headings', (tester) async {
        await pumpFolders(tester);
        for (final folder in [acme, work]) {
          await openFolder(tester, folder);
          final page = find.byKey(ValueKey('phone-folder-${folder.id}'));
          expect(page, findsOneWidget);
          expect(tester.widget<NoteRow>(brief).style, NoteRowStyle.touch);
          expect(
            tester.getSize(brief).width,
            393 - 2 * 20,
            reason: 'a row across the list card',
          );
          expect(find.byType(NoteListRowFace), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(Sidebar),
              matching: find.bySemanticsLabel(RegExp(r'^Today, ')),
            ),
            findsOneWidget,
          );
          await tap(tester, barNotes);
        }
      });

      testWidgets('a folder and Drawings, which have no View all, list every '
          'pinned note, six of six, as rows', (tester) async {
        await pumpFolders(tester);
        final pinnedNotes = [
          for (var i = 1; i <= 6; i++)
            notes.create(body: 'Pinned note $i\nFirst line').id,
        ];
        folders.file(pinnedNotes, work.id);
        final pinnedDrawings = [
          for (var i = 1; i <= 6; i++) notes.create(drawing: true).id,
        ];
        for (final (index, id) in pinnedDrawings.indexed) {
          notes.updateDrawing(
            id,
            NoteDrawing.empty,
            title: 'Pinned drawing ${index + 1}',
          );
        }
        for (final id in [...pinnedNotes, ...pinnedDrawings]) {
          notes.togglePinned(id);
        }
        await tester.pumpAndSettle();
        final viewAll = find.byKey(const ValueKey('sidebar-view-all-pinned'));
        final cards = find.byKey(const ValueKey('phone-pinned-cards'));
        // The Notes heading's list stays built under Folders' pages.
        int listedPinned(String prefix) => tester
            .widgetList<NoteRow>(
              find.descendant(
                of: find.byKey(
                  const ValueKey('phone-folders-turn'),
                  skipOffstage: false,
                ),
                matching: find.byType(NoteRow, skipOffstage: false),
              ),
            )
            .where(
              (row) =>
                  row.note.title.startsWith(prefix) &&
                  row.style == NoteRowStyle.touch,
            )
            .length;

        await openFolder(tester, work);
        // Its own notebooks' cards scroll sideways; the list scrolls down.
        await tester.scrollUntilVisible(
          find.widgetWithText(NoteRow, 'Pinned note 1'),
          200,
          scrollable: find
              .byWidgetPredicate(
                (widget) =>
                    widget is Scrollable &&
                    widget.axisDirection == AxisDirection.down,
              )
              .last,
        );
        expect(viewAll, findsNothing);
        expect(cards, findsNothing);
        expect(listedPinned('Pinned note'), 6);

        await tap(tester, barNotes);
        await openPhoneDrawings(tester);
        expect(titleOf(tester), 'Drawings');
        expect(viewAll, findsNothing);
        expect(cards, findsNothing);
        expect(listedPinned('Pinned drawing'), 6);
      });

      testWidgets('a build without notebooks still opens Drawings from the '
          'sidebar', (tester) async {
        await pumpApp(tester, size: const Size(393, 852));
        await showNotesList(tester);
        await showSidebar(tester);
        expect(
          find.byKey(const ValueKey('sidebar-notebooks-label')),
          findsNothing,
        );
        await tap(tester, find.byKey(const ValueKey('sidebar-place-drawings')));
        expect(titleOf(tester), 'Drawings');
        expect(lit(tester), PhoneTab.notes);
      });

      for (final scale in [1.3, 3.1]) {
        testWidgets('on an SE at $scale× text the sidebar fits, and its '
            'places, notebooks and arrows take at least 44 pt', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pumpFolders(tester, size: const Size(375, 667));
          await showSidebar(tester);
          await tap(tester, find.byKey(ValueKey('sidebar-fold-${work.id}')));
          expect(tester.takeException(), isNull);
          for (final target in [
            find.byKey(const ValueKey('sidebar-place-drawings')),
            find.byKey(ValueKey('sidebar-notebook-${work.id}')),
            find.byKey(ValueKey('sidebar-notebook-${clients.id}')),
            find.byKey(ValueKey('sidebar-fold-${work.id}')),
          ]) {
            final size = tester.getSize(target);
            expect(size.height, greaterThanOrEqualTo(44), reason: '$target');
            expect(size.width, greaterThanOrEqualTo(44), reason: '$target');
          }

          await tap(
            tester,
            find.byKey(const ValueKey('sidebar-place-drawings')),
          );
          expect(tester.takeException(), isNull);
          expect(titleOf(tester), 'Drawings');
        });
      }
    });

    group("the +'s menu", () {
      final plus = find.byKey(const ValueKey('phone-new'));
      final close = find.byKey(const ValueKey('phone-new-close'));
      final menu = find.byKey(const ValueKey('phone-new-menu'));
      final dim = find.byKey(const ValueKey('phone-new-dim'));
      late VoiceRecordingController recording;

      Future<void> pumpPlus(
        WidgetTester tester, {
        Size size = const Size(393, 852),
      }) async {
        final temp = Directory.systemTemp.createTempSync('kapy-plus-');
        addTearDown(() => temp.deleteSync(recursive: true));
        recording = VoiceRecordingController(
          recorder: FakeVoiceRecorder(writesFile: false),
          tempDirectory: temp,
        );
        addTearDown(recording.dispose);
        await notes.load();
        notes.create(body: 'Groceries\nOat milk');
        await pumpApp(
          tester,
          size: size,
          recording: recording,
          tasks: TaskLibrary(
            notes: notes,
            store: store,
            storage: MemoryDocStorage(),
          ),
        );
        await showNotesList(tester);
      }

      Future<void> open(WidgetTester tester) async {
        await tester.tap(plus);
        await tester.pumpAndSettle();
      }

      Future<void> choose(WidgetTester tester, String value) async {
        await open(tester);
        await tester.tap(find.byKey(ValueKey('phone-new-$value')));
        await tester.pumpAndSettle();
      }

      testWidgets(
        'a tap on + opens the menu and makes nothing; so does holding '
        'it, and after its × a tap opens it again',
        (tester) async {
          await pumpPlus(tester);
          final before = notes.notes.length;
          expect(menu, findsNothing);
          await tester.tap(plus);
          await tester.pumpAndSettle();
          expect(menu, findsOneWidget);
          expect(notes.notes.length, before);
          expect(find.byType(NoteEditor), findsNothing);

          await tester.tap(close);
          await tester.pumpAndSettle();
          expect(menu, findsNothing);
          await tester.longPress(plus);
          await tester.pumpAndSettle();
          expect(menu, findsOneWidget);
          expect(notes.notes.length, before);

          await tester.tap(close);
          await tester.pumpAndSettle();
          await tester.tap(plus);
          await tester.pumpAndSettle();
          expect(menu, findsOneWidget);
          expect(notes.notes.length, before);
        },
      );

      testWidgets("offers New note, New task, New voice note, New photo or "
          "video and New drawing, in M05's order, each at least 44 pt, and no "
          "Quick find", (tester) async {
        await pumpPlus(tester);
        await open(tester);
        expect(
          [
            for (final text
                in find
                    .descendant(of: menu, matching: find.byType(Text))
                    .evaluate())
              (text.widget as Text).data,
          ],
          [
            'New note',
            'New task',
            'New voice note',
            'New photo or video',
            'New drawing',
          ],
        );
        for (final value in ['note', 'task', 'voice', 'camera', 'drawing']) {
          final row = find.byKey(ValueKey('phone-new-$value'));
          expect(tester.getSize(row).height, greaterThanOrEqualTo(44));
        }
        expect(find.byKey(const ValueKey('phone-new-find')), findsNothing);
        expect(find.text('Quick find'), findsNothing);
      });

      testWidgets('New photo or video makes a note and opens the camera; '
          'closed with nothing kept, it leaves no note behind', (tester) async {
        final temp = Directory.systemTemp.createTempSync('kapy-camera-');
        addTearDown(() => temp.deleteSync(recursive: true));
        final previous = CameraPlatform.instance;
        CameraPlatform.instance = FakeCameraPlatform(temp);
        addTearDown(() => CameraPlatform.instance = previous);
        await pumpPlus(tester);
        final before = notes.notes.length;

        await choose(tester, 'camera');
        expect(find.byType(CameraCapturePage), findsOneWidget);
        expect(notes.notes.length, before + 1);

        await tester.tap(find.byKey(const ValueKey('camera-close')));
        await tester.pumpAndSettle();
        expect(find.byType(CameraCapturePage), findsNothing);
        expect(find.byType(NoteEditor), findsOneWidget);

        // Its tab keeps it while another note is open, and closing the tab
        // sends the blank note away.
        final blank = notes.notes.singleWhere((note) => note.isEmpty);
        await tester.tap(find.byKey(const ValueKey('note-back')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Groceries').first);
        await tester.pumpAndSettle();
        expect(notes.notes.length, before + 1);

        await tester.tap(find.byKey(ValueKey('phone-tab-${blank.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('close-phone-tab-${blank.id}')));
        await tester.pumpAndSettle();
        expect(notes.notes.length, before);
      });

      testWidgets('New note makes a note and opens it', (tester) async {
        await pumpPlus(tester);
        final before = notes.notes.length;
        await choose(tester, 'note');
        expect(notes.notes.length, before + 1);
        expect(notes.notes.where((note) => note.isDrawing), isEmpty);
        expect(find.byType(NoteEditor), findsOneWidget);
      });

      testWidgets('New task opens Tasks to add one', (tester) async {
        await pumpPlus(tester);
        await choose(tester, 'task');
        expect(find.byType(TasksScreen), findsOneWidget);
        expect(
          tester.widget<PhoneSpaces>(find.byType(PhoneSpaces)).tab,
          PhoneTab.tasks,
        );
      });

      testWidgets('New voice note makes a note and starts recording', (
        tester,
      ) async {
        await pumpPlus(tester);
        final before = notes.notes.length;
        await choose(tester, 'voice');
        for (var wait = 0; wait < 100 && !recording.isRecording; wait++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        expect(notes.notes.length, before + 1);
        expect(recording.isRecording, isTrue);
        await tester.runAsync(recording.cancel);
        await tester.pumpAndSettle();
      });

      testWidgets('New drawing makes a drawing and opens its canvas', (
        tester,
      ) async {
        await pumpPlus(tester);
        await choose(tester, 'drawing');
        expect(notes.notes.where((note) => note.isDrawing), hasLength(1));
        expect(find.byType(DrawingCanvas), findsOneWidget);
      });

      testWidgets('while it is open the page dims behind it, all but the bar, '
          'and + is a sage × that closes it, as a tap on the page does', (
        tester,
      ) async {
        await pumpPlus(tester);
        final before = notes.notes.length;
        expect(dim, findsNothing);
        expect(close, findsNothing);

        await open(tester);
        expect(menu, findsOneWidget);
        expect(dim, findsOneWidget);
        expect(tester.getRect(dim), Offset.zero & const Size(393, 852));
        expect(tester.getRect(close), tester.getRect(plus));
        expect(
          find.descendant(
            of: close,
            matching: findKapyIcon(KapyIcons.closeRounded),
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FloatingGlass>(
                find.descendant(
                  of: close,
                  matching: find.byType(FloatingGlass),
                ),
              )
              .role,
          GlassRole.accent,
        );
        expect(
          tester.getRect(menu).bottom,
          tester.getRect(plus).top - 12,
          reason: 'the menu rises from the + where the thumb already is',
        );
        expect(tester.getRect(menu).right, tester.getRect(plus).right);

        await tester.tap(close);
        await tester.pumpAndSettle();
        expect(menu, findsNothing);
        expect(dim, findsNothing);
        expect(close, findsNothing);
        expect(
          find.descendant(
            of: plus,
            matching: findKapyIcon(KapyIcons.addRounded),
          ),
          findsOneWidget,
        );

        await open(tester);
        await tester.tapAt(const Offset(200, 300));
        await tester.pumpAndSettle();
        expect(menu, findsNothing);
        expect(dim, findsNothing);
        expect(notes.notes.length, before, reason: 'closing makes nothing');
        expect(find.byType(NoteEditor), findsNothing);
      });

      testWidgets("the dim leaves the bar as it was and darkens the page", (
        tester,
      ) async {
        await pumpPlus(tester);
        final tab = tester.getRect(find.byKey(const ValueKey('bar-tasks')));
        final points = [
          tab.topLeft + const Offset(6, 8),
          const Offset(200, 300),
        ];
        Future<List<Color>> pixels() async {
          final (data, width) = (await tester.runAsync(() async {
            final image = await captureImage(
              find.byType(KapyNotesApp).evaluate().single,
            );
            final data = await image.toByteData();
            final width = image.width;
            image.dispose();
            return (data!, width);
          }))!;
          return [
            for (final point in points)
              Color(
                data.getUint32(
                  (point.dy.round() * width + point.dx.round()) * 4,
                ),
              ),
          ];
        }

        final before = await pixels();
        await open(tester);
        final after = await pixels();
        expect(after.first, before.first, reason: 'the bar stays as it was');
        expect(after.last, isNot(before.last), reason: 'the page dims');
      });

      testWidgets('the menu fits an SE at 3.1× text', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 3.1;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpPlus(tester, size: const Size(375, 667));
        await open(tester);
        expect(tester.takeException(), isNull);
        expect(tester.getRect(menu).top, greaterThanOrEqualTo(0));
        expect(tester.getRect(menu).left, greaterThanOrEqualTo(16));
      });
    });

    testWidgets(
      'Drawings from the sidebar reads "☰ Drawings" with its count and S, '
      'no underline, then Recent, with Pinned only once something is',
      (tester) async {
        final drawings = [
          for (var i = 0; i < 2; i++) notes.create(drawing: true).id,
        ];
        for (final (id, title) in [
          (drawings[0], 'Deck flow'),
          (drawings[1], 'Shelf plan'),
        ]) {
          notes.updateDrawing(id, NoteDrawing.empty, title: title);
        }
        await pumpApp(tester, size: const Size(393, 852));
        await showNotesList(tester);
        final clay = tester.element(find.byType(Sidebar)).palette.clay;
        Finder underline() => find.descendant(
          of: find.byType(PhoneListTitle),
          matching: find.byWidgetPredicate(
            (widget) => widget is Container && widget.color == clay,
          ),
        );

        await openPhoneDrawings(tester);
        final header = find.byType(PhoneListTitle);
        final menu = find.byKey(const ValueKey('sidebar-menu'));
        final account = find.byKey(const ValueKey('phone-account'));
        expect(find.descendant(of: header, matching: menu), findsOneWidget);
        expect(find.byKey(const ValueKey('page-back')), findsNothing);
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('phone-list-title')))
              .data,
          'Drawings',
        );
        expect(
          find.descendant(of: header, matching: find.text('2')),
          findsOneWidget,
        );
        expect(find.descendant(of: header, matching: account), findsOneWidget);
        expect(tester.getRect(account).right, 393 - 14);
        expect(underline(), findsNothing);
        expect(find.text('Recent'), findsOneWidget);
        expect(find.text('Pinned'), findsNothing);

        notes.togglePinned(drawings.first);
        await tester.pumpAndSettle();
        expect(find.text('Pinned'), findsOneWidget);
        expect(find.text('Recent'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Pinned')).dy,
          lessThan(tester.getTopLeft(find.text('Recent')).dy),
        );
      },
    );

    group('a later day', () {
      late NoteDayStore days;
      late String renewal;
      Finder listed(String title) =>
          find.descendant(of: find.byType(Sidebar), matching: find.text(title));

      DateTime inDays(int count) {
        final now = notes.now();
        return DateTime(now.year, now.month, now.day + count);
      }

      Future<void> pumpLater(
        WidgetTester tester, {
        FolderStore? folders,
      }) async {
        days = NoteDayStore(store);
        await days.load();
        await notes.load();
        renewal = notes.create(body: 'Renewal notes\nRead the contract').id;
        final board = notes.create(body: 'Board review\nThe numbers');
        notes.create(body: 'Standup\nShip it');
        days.setDay(board.id, inDays(5));
        days.setDay(renewal, inDays(1));
        await pumpApp(
          tester,
          size: const Size(393, 852),
          days: days,
          folders: folders,
        );
        await showNotesList(tester);
      }

      Future<void> tap(WidgetTester tester, Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      // A day's heading on a page's list, or on Home's timeline rail.
      List<String> dayHeadings(WidgetTester tester) => [
        for (final heading in tester.widgetList(
          find.byWidgetPredicate(
            (widget) =>
                widget.key == const ValueKey('phone-day-heading') ||
                widget is RecapDayTitle,
          ),
        ))
          if (heading is RecapDayTitle)
            [heading.label, ?heading.date].join(' ')
          else
            [
              for (final text in tester.widgetList<Text>(
                find.descendant(
                  of: find.byWidget(heading),
                  matching: find.byType(Text),
                  matchRoot: true,
                ),
              ))
                text.data,
            ].join(' '),
      ];

      testWidgets("a note started on a past day's page, with the page's tab "
          "row + or from Home's +, is on that day: in its tab row and its "
          'list, and written with its first words', (tester) async {
        // A Wednesday: the strip shows the locale's week, and on a Sunday
        // the day before is in the week before, off the strip.
        notes = NotesStore(store, now: () => DateTime(2026, 11, 18, 12));
        await pumpLater(tester);
        final past = inDays(-1);
        final standup = notes.allNotes.singleWhere(
          (note) => note.title == 'Standup',
        );
        days.setDay(standup.id, past);
        await tester.pumpAndSettle();
        await tap(tester, find.widgetWithText(NoteRow, 'Standup'));
        await tap(
          tester,
          find.byKey(
            ValueKey('day-strip-${past.year}-${past.month}-${past.day}'),
          ),
        );
        expect(openNoteBody(tester), startsWith('Standup'));

        for (final start in [
          () => tap(tester, find.byKey(const ValueKey('phone-tabs-new'))),
          () async {
            await tap(tester, find.byKey(const ValueKey('note-back')));
            await tap(tester, find.byKey(const ValueKey('phone-new')));
            await tap(tester, find.byKey(const ValueKey('phone-new-note')));
          },
        ]) {
          final before = {for (final note in notes.allNotes) note.id};
          await start();
          final made = notes.allNotes.singleWhere(
            (note) => !before.contains(note.id),
          );
          List<String> tabbed() => [
            for (final note
                in tester.widget<PhoneTabRow>(find.byType(PhoneTabRow)).notes)
              note.id,
          ];
          expect(tabbed(), contains(made.id));
          expect(days.dayOf(made.id), isNull, reason: 'blank, nothing written');
          await tap(tester, find.byKey(const ValueKey('note-back')));
          expect(
            listed(made.title),
            findsOneWidget,
            reason: 'in the list, under its day',
          );
          await tap(tester, find.widgetWithText(NoteRow, made.title));
          await tester.enterNote('Lunch ${before.length}');
          await tester.pumpAndSettle();
          expect(days.dayOf(made.id), past);
          expect(tabbed(), contains(made.id));
        }
      });

      testWidgets("a note for a later day stays off Home's days, with no "
          'heading for its day, and comes back once its day is taken off', (
        tester,
      ) async {
        await pumpLater(tester);
        expect(listed('Standup'), findsOneWidget);
        expect(listed('Renewal notes'), findsNothing);
        expect(listed('Board review'), findsNothing);
        expect(dayHeadings(tester), [startsWith('Today')]);

        days.clearDay(renewal);
        await tester.pumpAndSettle();
        expect(listed('Renewal notes'), findsOneWidget);
        expect(listed('Board review'), findsNothing);
      });

      testWidgets("Home's header counts what it counted before: the notes "
          'Home lists, leaving out those for a later day', (tester) async {
        await pumpLater(tester);
        expect(
          tester
              .widget<PhoneHomeHeader>(find.byType(PhoneHomeHeader))
              .notesCount,
          1,
        );
      });

      testWidgets("a folder's page leaves its later day's note out of its "
          "days and its title's count until its day, though pinned it stays "
          'with Pinned and counts', (tester) async {
        final folders = FolderStore(store);
        await folders.load();
        await pumpLater(tester, folders: folders);
        final work = folders.create('Work')!;
        folders.file([
          renewal,
          notes.notes.firstWhere((note) => note.title == 'Standup').id,
        ], work.id);
        await tap(tester, find.byKey(const ValueKey('sidebar-menu')));
        await tap(tester, find.byKey(ValueKey('sidebar-notebook-${work.id}')));
        expect(find.byKey(ValueKey('phone-folder-${work.id}')), findsOneWidget);
        expect(listed('Standup'), findsOneWidget);
        expect(listed('Renewal notes'), findsNothing);
        expect(dayHeadings(tester), [startsWith('Today')]);
        int? count() =>
            tester.widget<PhoneListTitle>(find.byType(PhoneListTitle)).count;
        expect(count(), 1);

        notes.togglePinned(renewal);
        await tester.pumpAndSettle();
        expect(listed('Renewal notes'), findsOneWidget);
        expect(count(), 2);

        notes.togglePinned(renewal);
        days.setDay(renewal, inDays(0));
        await tester.pumpAndSettle();
        expect(listed('Renewal notes'), findsOneWidget);
        expect(count(), 2);
      });

      testWidgets("a folder whose only note waits for a later day counts "
          "none on its page, and doesn't say it is empty", (tester) async {
        final folders = FolderStore(store);
        await folders.load();
        await pumpLater(tester, folders: folders);
        final work = folders.create('Work')!;
        folders.file([renewal], work.id);
        await tap(tester, find.byKey(const ValueKey('sidebar-menu')));
        await tap(tester, find.byKey(ValueKey('sidebar-notebook-${work.id}')));
        expect(listed('Renewal notes'), findsNothing);
        expect(
          tester.widget<PhoneListTitle>(find.byType(PhoneListTitle)).count,
          0,
        );
        expect(find.text('Nothing in this notebook yet'), findsNothing);
      });

      testWidgets("Home files a note under the day it was given, as the list "
          'beside the rail does', (tester) async {
        await pumpLater(tester);
        final standup = notes.notes.firstWhere((n) => n.title == 'Standup');
        final yesterday = inDays(-1);
        days.setDay(standup.id, yesterday);
        await tester.pumpAndSettle();
        await openEarlierCards(tester);
        expect(dayHeadings(tester), [startsWith('Yesterday')]);
      });

      testWidgets("a note given today's own day stays on Home, under Today", (
        tester,
      ) async {
        await pumpLater(tester);
        days.setDay(renewal, inDays(0));
        await tester.pumpAndSettle();
        expect(listed('Renewal notes'), findsOneWidget);
        expect(dayHeadings(tester), [startsWith('Today')]);
      });

      testWidgets('a pinned note for a later day stays with Pinned', (
        tester,
      ) async {
        await pumpLater(tester);
        notes.togglePinned(renewal);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('phone-pinned-cards')),
            matching: find.text('Renewal notes'),
          ),
          findsOneWidget,
        );
      });

      testWidgets('the ask bar finds a note for a later day', (tester) async {
        await pumpLater(tester);
        await tap(tester, find.byKey(const ValueKey('kapy-ask-bar')));
        await tester.enterText(
          find.byKey(const ValueKey('kapy-ask-field')),
          'Board',
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('command-menu')),
            matching: find.text('Board review'),
          ),
          findsWidgets,
        );
      });

      testWidgets("one note for a later day, end to end on a phone: off Home's "
          "days and out of the day groups even pinned, found by the ask bar, "
          "on its day in the week, and filled on its day in the month sheet", (
        tester,
      ) async {
        await pumpLater(tester);
        String key(DateTime day) => '${day.year}-${day.month}-${day.day}';
        final cards = find.byKey(const ValueKey('phone-pinned-cards'));
        expect(listed('Renewal notes'), findsNothing);

        notes.togglePinned(renewal);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: cards, matching: find.text('Renewal notes')),
          findsOneWidget,
        );
        expect(
          listed('Renewal notes'),
          findsOneWidget,
          reason: 'only its card',
        );
        expect(dayHeadings(tester), [
          startsWith('Pinned'),
          startsWith('Today'),
        ]);
        notes.togglePinned(renewal);
        await tester.pumpAndSettle();
        expect(listed('Renewal notes'), findsNothing);

        await tap(tester, find.byKey(const ValueKey('kapy-ask-bar')));
        await tester.enterText(
          find.byKey(const ValueKey('kapy-ask-field')),
          'Renewal',
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('command-menu')),
            matching: find.text('Renewal notes'),
          ),
          findsWidgets,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        await tap(tester, find.widgetWithText(NoteRow, 'Standup'));
        final later = inDays(1);
        final day = find.byKey(ValueKey('day-strip-${key(later)}'));
        if (day.evaluate().isEmpty) {
          await tester.drag(
            find.byKey(const ValueKey('day-strip-weeks')),
            const Offset(-220, 0),
          );
          await tester.pumpAndSettle();
        }
        await tap(tester, day);
        expect(openNoteBody(tester), startsWith('Renewal notes'));

        await tap(tester, find.byKey(const ValueKey('page-more')));
        await tap(tester, find.byKey(const ValueKey('page-more-day')));
        expect(find.byKey(const ValueKey('day-sheet')), findsOneWidget);
        expect(
          tester.getSemantics(find.byKey(ValueKey('day-month-${key(later)}'))),
          isSemantics(isSelected: true),
        );
        expect(days.dayOf(renewal), later);
      });
    });

    testWidgets("a filter narrows Home's Pinned as it does the desktop's, and "
        'View all opens the pinned notes with the filter cleared', (
      tester,
    ) async {
      final tags = TagStore(store);
      final trip = notes.create(body: 'Lisbon trip\nFour days in May');
      final reading = notes.create(body: 'Reading list\nThe Overstory');
      final groceries = notes.create(body: 'Groceries\nOat milk, lemons');
      notes.togglePinned(trip.id);
      notes.togglePinned(reading.id);
      final travel = tags.create('Travel')!;
      tags.addTag(trip.id, travel.id);
      final food = tags.create('Food')!;
      tags.addTag(groceries.id, food.id);
      await pumpApp(tester, size: const Size(393, 852), tags: tags);
      await showNotesList(tester);
      await openPhoneFilters(tester);
      final heading = find.byKey(const ValueKey('sidebar-pinned-heading'));

      await tester.tap(find.byKey(ValueKey('phone-tag-${food.id}')));
      await tester.pumpAndSettle();
      expect(heading, findsNothing, reason: 'no pinned note is Food');

      await tester.tap(find.byKey(ValueKey('phone-tag-${travel.id}')));
      await tester.pumpAndSettle();
      await putPhoneFiltersAway(tester);
      expect(phoneFilteredChip, findsOneWidget);
      expect(
        find.descendant(of: heading, matching: find.text('1')),
        findsOneWidget,
      );

      await viewAllPinned(tester);
      expect(phoneFilteredChip, findsNothing);
      for (final title in ['Lisbon trip', 'Reading list']) {
        expect(find.widgetWithText(NoteRow, title), findsOneWidget);
      }
      expect(find.widgetWithText(NoteRow, 'Groceries'), findsNothing);
    });

    testWidgets("Back from Pinned ends where Pinned's own chevron does, "
        'with the filter chosen there kept', (tester) async {
      final tags = TagStore(store);
      final trip = notes.create(body: 'Lisbon trip\nFour days in May');
      final reading = notes.create(body: 'Reading list\nThe Overstory');
      notes.create(body: 'Groceries\nOat milk, lemons');
      notes.togglePinned(trip.id);
      notes.togglePinned(reading.id);
      final travel = tags.create('Travel')!;
      tags.addTag(trip.id, travel.id);
      await pumpApp(tester, size: const Size(393, 852), tags: tags);
      await showNotesList(tester);

      final ends = <List<Object>>[];
      for (final chevron in [true, false]) {
        await viewAllPinned(tester);
        await openPhoneFilters(tester);
        await tester.tap(find.byKey(ValueKey('phone-tag-${travel.id}')));
        await tester.pumpAndSettle();
        await putPhoneFiltersAway(tester);

        if (chevron) {
          await tester.tap(find.byKey(const ValueKey('page-back')));
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pinned-page')), findsNothing);
        ends.add([
          phoneFilteredChip.evaluate().length,
          for (final title in ['Lisbon trip', 'Reading list', 'Groceries'])
            find.widgetWithText(NoteRow, title).evaluate().length,
        ]);

        await openPhoneFilters(tester);
        await tester.tap(find.byKey(ValueKey('phone-tag-${travel.id}')));
        await tester.pumpAndSettle();
      }
      // Travel's pinned Lisbon trip as its card, and nothing else.
      expect(ends.first, [1, 1, 0, 0]);
      expect(ends.last, ends.first);
    });

    testWidgets('on an iPhone, a swipe in from the left edge takes Pinned '
        'back to Home', (tester) async {
      final trip = notes.create(body: 'Lisbon trip\nFour days in May');
      final reading = notes.create(body: 'Reading list\nThe Overstory');
      notes.create(body: 'Groceries\nOat milk, lemons');
      notes.togglePinned(trip.id);
      notes.togglePinned(reading.id);
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);
      await viewAllPinned(tester);
      expect(find.byKey(const ValueKey('pinned-page')), findsOneWidget);

      // A tap near the edge passes through to the card under it.
      final row = find.widgetWithText(NoteRow, 'Lisbon trip');
      await tester.tapAt(
        Offset(tester.getRect(row).left + 2, tester.getCenter(row).dy),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsNothing);
      expect(find.byKey(const ValueKey('pinned-page')), findsOneWidget);

      // Over a row, whose own swipe the edge has to win.
      await tester.dragFrom(
        Offset(2, tester.getCenter(row).dy),
        const Offset(300, 0),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pinned-page')), findsNothing);
      expect(
        find.byKey(const ValueKey('sidebar-view-all-pinned')),
        findsOneWidget,
      );
      expect(find.widgetWithText(NoteRow, 'Groceries'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('the rows come a day at a time, newest first, each with its '
        'tag dots and then its time, under an earlier day too, whose heading '
        'already names it', (tester) async {
      int at(int day, int hour) =>
          DateTime(2026, 11, day, hour).millisecondsSinceEpoch;
      store.data['notes.v1'] = [
        for (final (id, body, day, hour) in [
          ('ahead', 'Stamped by a clock ahead', 20, 8),
          ('today', 'Call with Arjun', 19, 9),
          ('yesterday', 'Quote for the deck', 18, 17),
          ('older', 'Renewal notes', 15, 11),
        ])
          {
            'id': id,
            'body': body,
            'createdAt': at(day, hour),
            'updatedAt': at(day, hour),
          },
      ];
      notes = NotesStore(store, now: () => DateTime(2026, 11, 19, 12));
      final tags = TagStore(store);
      await notes.load();
      final trip = tags.create('Trip')!;
      final money = tags.create('Money')!;
      tags.addTag('today', trip.id);
      tags.addTag('today', money.id);
      tags.addTag('older', trip.id);
      await pumpApp(tester, size: const Size(393, 852), tags: tags);
      await showNotesList(tester);

      final headings = find.byType(RecapDayTitle);
      expect(headings, findsNWidgets(3));
      double top(Finder finder) => tester.getTopLeft(finder).dy;
      final today = find.bySemanticsLabel('Today, Thu 19');
      final yesterday = find.bySemanticsLabel('Yesterday, Wed 18');
      final older = find.bySemanticsLabel('Sun 15');
      expect(today, findsOneWidget);
      expect(yesterday, findsOneWidget);
      expect(older, findsOneWidget);
      Finder row(String title) => find.widgetWithText(NoteRow, title);
      expect(
        top(today),
        lessThan(top(row('Stamped by a clock ahead'))),
        reason: 'a note stamped later than now files under today',
      );
      expect(top(today), lessThan(top(row('Call with Arjun'))));
      expect(top(row('Call with Arjun')), lessThan(top(yesterday)));
      expect(top(yesterday), lessThan(top(row('Quote for the deck'))));
      expect(top(row('Quote for the deck')), lessThan(top(older)));
      expect(top(older), lessThan(top(row('Renewal notes'))));

      final title = tester.widget<Text>(find.text('Call with Arjun'));
      expect(title.style?.fontFamily, AppFonts.ui);
      final dots = find.descendant(
        of: row('Call with Arjun'),
        matching: find.byType(TagDots),
      );
      expect(dots, findsOneWidget);
      expect(tester.widget<TagDots>(dots).tags, hasLength(2));
      final time = find.descendant(
        of: row('Call with Arjun'),
        matching: find.text('9:00'),
      );
      expect(
        tester.getTopLeft(time).dx - tester.getTopRight(dots).dx,
        8,
        reason: 'the time comes right after the dots',
      );
      expect(tester.getTopRight(time).dx, 393 - 20 - 16);
      expect(TagDots.size, 6);
      expect(tester.widget<TagDots>(dots).spacing, 5);
      final timeStyle = tester.widget<Text>(time).style!;
      expect(timeStyle.fontSize, 13);
      expect(timeStyle.fontSize! * timeStyle.height!, closeTo(16, 0.01));
      expect(
        timeStyle.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
      expect(
        find.descendant(
          of: row('Quote for the deck'),
          matching: find.byType(TagDots),
        ),
        findsNothing,
      );
      expect(
        tester
            .getTopRight(
              find.descendant(
                of: row('Quote for the deck'),
                matching: find.text('17:00'),
              ),
            )
            .dx,
        tester.getTopRight(time).dx,
        reason: "the times end at the card's inset, so they line up",
      );
      final single = find.descendant(
        of: row('Renewal notes'),
        matching: find.byType(TagDots),
      );
      expect(tester.widget<TagDots>(single).tags, hasLength(1));
      expect(
        tester
                .getTopLeft(
                  find.descendant(
                    of: row('Renewal notes'),
                    matching: find.text('11:00'),
                  ),
                )
                .dx -
            tester.getTopRight(single).dx,
        8,
        reason: 'a single dot also sits right before its time',
      );
      for (final (title, stamp) in [
        ('Stamped by a clock ahead', '8:00'),
        ('Call with Arjun', '9:00'),
        ('Quote for the deck', '17:00'),
        ('Renewal notes', '11:00'),
      ]) {
        expect(
          find.descendant(of: row(title), matching: find.text(stamp)),
          findsOneWidget,
          reason: 'every row under a day gives its time, as on a computer',
        );
      }
      for (final weekday in ['Wed', 'Sun']) {
        expect(
          find.descendant(
            of: find.byType(NoteRow),
            matching: find.text(weekday),
          ),
          findsNothing,
          reason: 'the heading names the day; the row needs not say it again',
        );
      }
    });

    testWidgets('a pinned note, under no heading, keeps its day', (
      tester,
    ) async {
      int at(int day, int hour) =>
          DateTime(2026, 11, day, hour).millisecondsSinceEpoch;
      store.data['notes.v1'] = [
        for (final (id, body, day, hour) in [
          ('quote', 'Quote for the deck', 18, 17),
          ('renewal', 'Renewal notes', 15, 11),
        ])
          {
            'id': id,
            'body': body,
            'createdAt': at(day, hour),
            'updatedAt': at(day, hour),
          },
      ];
      notes = NotesStore(store, now: () => DateTime(2026, 11, 19, 12));
      await notes.load();
      notes.togglePinned('renewal');
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);

      Finder row(String title) => find.widgetWithText(NoteRow, title);
      expect(
        find.descendant(of: row('Renewal notes'), matching: find.text('Sun')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row('Quote for the deck'),
          matching: find.text('17:00'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a note given another day gives its time under that day, as '
        'every row under a heading does', (tester) async {
      int at(int day, int hour) =>
          DateTime(2026, 11, day, hour).millisecondsSinceEpoch;
      store.data['notes.v1'] = [
        for (final (id, body, day, hour) in [
          ('moved', 'Call with Arjun', 19, 9),
          ('kept', 'Quote for the deck', 18, 17),
          ('later', 'Renewal notes', 18, 11),
        ])
          {
            'id': id,
            'body': body,
            'createdAt': at(day, hour),
            'updatedAt': at(day, hour),
          },
      ];
      notes = NotesStore(store, now: () => DateTime(2026, 11, 19, 12));
      final days = NoteDayStore(store);
      await notes.load();
      await days.load();
      days
        ..setDay('moved', DateTime(2026, 11, 18))
        ..setDay('later', DateTime(2026, 11, 19));
      await pumpApp(tester, size: const Size(393, 852), days: days);
      await showNotesList(tester);

      Finder row(String title) => find.widgetWithText(NoteRow, title);
      for (final (title, stamp) in [
        ('Call with Arjun', '9:00'),
        ('Quote for the deck', '17:00'),
        ('Renewal notes', '11:00'),
      ]) {
        expect(
          find.descendant(of: row(title), matching: find.text(stamp)),
          findsOneWidget,
          reason: title,
        );
      }
    });

    testWidgets("a day's heading is the section label, then its date 6 after "
        'it a grey quieter', (tester) async {
      final nine = DateTime(2026, 11, 19, 9).millisecondsSinceEpoch;
      store.data['notes.v1'] = [
        {
          'id': 'pages',
          'body': 'Morning pages',
          'createdAt': nine,
          'updatedAt': nine,
        },
      ];
      notes = NotesStore(store, now: () => DateTime(2026, 11, 19, 12));
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);

      // On the rail the label is in the heading's own style, then 6 on, the
      // date in a quieter one, on the label's baseline.
      final heading = find.byType(RecapDayTitle);
      final palette = tester.element(heading).palette;
      Finder text(String data) =>
          find.descendant(of: heading, matching: find.text(data));
      final label = tester.widget<Text>(text('Today'));
      final date = tester.widget<Text>(text('Thu 19'));
      expect(label.style?.fontFamily, AppFonts.ui);
      expect(label.style?.fontSize, 17);
      expect(label.style?.color, palette.textPrimary);
      expect(
        tester.getTopLeft(text('Thu 19')).dx -
            tester.getTopRight(text('Today')).dx,
        6,
        reason: 'the date 6 after',
      );
      expect(date.style?.fontFamily, AppFonts.ui);
      expect(date.style?.fontSize, 15);
      expect(date.style?.height, 22 / 15);
      expect(date.style?.color, palette.textTertiary);
      expect(
        find.bySemanticsLabel('Today, Thu 19'),
        findsOneWidget,
        reason: 'read aloud as one heading',
      );
    });

    testWidgets('a hairline as wide as the text sits under every row of a '
        'day but its last', (tester) async {
      int at(int day, int hour) =>
          DateTime(2026, 11, day, hour).millisecondsSinceEpoch;
      store.data['notes.v1'] = [
        for (final (id, body, day, hour) in [
          ('pages', 'Morning pages', 19, 9),
          ('arjun', 'Call with Arjun', 19, 8),
          ('quote', 'Quote for the deck', 19, 7),
          ('renewal', 'Renewal notes', 18, 11),
        ])
          {
            'id': id,
            'body': body,
            'createdAt': at(day, hour),
            'updatedAt': at(day, hour),
          },
      ];
      notes = NotesStore(store, now: () => DateTime(2026, 11, 19, 12));
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);

      final lines = find.descendant(
        of: find.byType(Sidebar),
        matching: find.byType(Divider),
      );
      expect(lines, findsNWidgets(2));
      Finder row(String title) => find.widgetWithText(NoteRow, title);
      final rects = [for (var i = 0; i < 2; i++) tester.getRect(lines.at(i))];
      for (var i = 0; i < 2; i++) {
        final line = tester.widget<Divider>(lines.at(i));
        // The text starts 36 in, and the rail's 24 pt column is before it.
        expect(rects[i].left + line.indent!, 36 + 24);
        expect(rects[i].right - (line.endIndent ?? 0), 393 - 20);
      }
      expect(rects[0].top, tester.getRect(row('Morning pages')).bottom);
      expect(rects[1].top, tester.getRect(row('Call with Arjun')).bottom);
      expect(
        tester.widget<Divider>(lines.first).color,
        tester.element(lines.first).palette.pageBorder,
      );
    });

    testWidgets('a row with a preview and what it holds is 92 from hairline '
        'to hairline, and one with words alone keeps two lines', (
      tester,
    ) async {
      int at(int hour) => DateTime(2026, 11, 19, hour).millisecondsSinceEpoch;
      store.data['notes.v1'] = [
        for (final (id, body, hour) in [
          (
            'arjun',
            'Call with Arjun\nPricing page by Friday\n☐ Send the deck',
            9,
          ),
          ('quote', 'Quote for the deck\nBook it\n☐ Book the room', 8),
          ('renewal', 'Renewal notes\nFor the call with Acme on Friday.', 7),
        ])
          {
            'id': id,
            'body': body,
            'createdAt': at(hour),
            'updatedAt': at(hour),
          },
      ];
      notes = NotesStore(store, now: () => DateTime(2026, 11, 19, 12));
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);

      final lines = find.descendant(
        of: find.byType(Sidebar),
        matching: find.byType(Divider),
      );
      expect(lines, findsNWidgets(2));
      expect(
        tester.getTopLeft(lines.at(1)).dy - tester.getTopLeft(lines.at(0)).dy,
        92,
      );
      final edges = find.descendant(
        of: find.byType(Sidebar),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.foregroundPainter.runtimeType.toString() == '_CardEdge',
        ),
      );
      expect(
        edges,
        findsNWidgets(5),
        reason:
            "the day's card has the list card's ring round its three "
            'rows and the two hairlines between them, as 2MF7-0 draws it',
      );
      Finder holdsOf(String title) => find.descendant(
        of: find.widgetWithText(NoteRow, title),
        matching: find.byKey(const ValueKey('note-row-holds')),
      );
      expect(
        find.descendant(
          of: holdsOf('Quote for the deck'),
          matching: find.text('0 of 1'),
        ),
        findsOneWidget,
      );
      expect(holdsOf('Renewal notes'), findsNothing);
    });

    testWidgets('a row swipes left to Pin and Delete', (tester) async {
      final groceries = notes.create(body: 'Groceries\nOat milk');
      final offsite = notes.create(body: 'Team offsite');
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);

      await tester.drag(
        find.widgetWithText(NoteRow, 'Groceries'),
        const Offset(-200, 0),
      );
      await tester.pumpAndSettle();
      final pin = find.byKey(ValueKey('swipe-pin-${groceries.id}'));
      expect(tester.getSize(pin).height, greaterThanOrEqualTo(44));
      await tester.tap(pin);
      await tester.pumpAndSettle();
      expect(notes.pinnedNoteIds, contains(groceries.id));

      final cards = find.byKey(const ValueKey('phone-pinned-cards'));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('sidebar-pinned-heading')),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cards, matching: find.text('Groceries')),
        findsOneWidget,
      );

      await tester.drag(
        find.widgetWithText(NoteRow, 'Team offsite'),
        const Offset(-200, 0),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('swipe-delete-${offsite.id}')));
      await tester.pumpAndSettle();
      expect(find.text('Delete note?'), findsNothing);
      Toast.debugTimeUp();
      await tester.pumpAndSettle();
      expect(notes.byId(offsite.id)!.isTrashed, isTrue);
    });

    testWidgets('a short swipe springs back and a tap still opens the note', (
      tester,
    ) async {
      notes.create(body: 'Groceries');
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);

      await tester.drag(
        find.widgetWithText(NoteRow, 'Groceries'),
        const Offset(-30, 0),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Groceries'));
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsOneWidget);
    });

    testWidgets('the ask bar opens the ask box, a pull only shows filters', (
      tester,
    ) async {
      notes.create(body: 'Groceries');
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);

      final box = find.byKey(const ValueKey('kapy-ask-box'));
      await tester.tap(find.byKey(const ValueKey('kapy-ask-bar')));
      await tester.pumpAndSettle();
      expect(box, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(box, findsNothing);

      await tester.fling(
        find.widgetWithText(NoteRow, 'Groceries'),
        const Offset(0, 300),
        1000,
      );
      await tester.pumpAndSettle();
      expect(box, findsNothing);
      expect(find.byKey(const ValueKey('phone-filter-row')), findsOneWidget);
    });

    testWidgets('Drawings is rows under Recent, each led by its thumbnail', (
      tester,
    ) async {
      for (final title in ['Garden plan', 'Living room', 'App wireframe']) {
        final drawing = notes.create(drawing: true);
        notes.updateDrawing(drawing.id, NoteDrawing.empty, title: title);
      }
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);
      await openPhoneDrawings(tester);

      expect(find.byKey(const ValueKey('sidebar-search-box')), findsNothing);
      expect(find.text('Recent'), findsOneWidget);
      final rows = find.byType(PhoneDrawingRowFace);
      expect(rows, findsNWidgets(3));
      final first = tester.getRect(rows.at(0));
      final second = tester.getRect(rows.at(1));
      expect(first.left, 4, reason: 'on the page, as board 20AF-0');
      expect(first.width, 393 - 2 * 4);
      expect(second.top, greaterThan(first.bottom - 0.5));
      final thumbnail = find.descendant(
        of: rows.first,
        matching: find.byKey(const ValueKey('phone-drawing-thumbnail')),
      );
      expect(tester.getSize(thumbnail), const Size(64, 40));
      final inset =
          (tester.widget<Container>(thumbnail).decoration! as BoxDecoration)
              .color!;
      expect(
        inset.computeLuminance(),
        lessThan(
          tester
              .element(thumbnail)
              .palette
              .sidebarBackground
              .computeLuminance(),
        ),
        reason: 'a darker inset than the list',
      );
      expect(tester.getTopLeft(thumbnail).dx, 20);
      final line = tester.widget<Divider>(
        find
            .descendant(
              of: find.byType(Sidebar),
              matching: find.byType(Divider),
            )
            .first,
      );
      expect((line.indent, line.endIndent), (16.0, 16.0));
      final card = tester.element(rows.first).palette.cardBackground;
      expect(
        find.ancestor(
          of: rows.first,
          matching: find.byWidgetPredicate(
            (widget) => widget is ColoredBox && widget.color == card,
          ),
        ),
        findsNothing,
        reason: 'no card around the drawings',
      );
      expect(tester.getCenter(thumbnail).dy, closeTo(first.center.dy, 0.5));
      final title = find.descendant(
        of: rows.first,
        matching: find.text('App wireframe'),
      );
      expect(
        tester.getTopLeft(title).dx,
        tester.getTopLeft(thumbnail).dx + 64 + 12,
      );
      expect(tester.widget<Text>(title).style?.fontSize, 17);
      final date = find.descendant(
        of: rows.first,
        matching: find.textContaining(RegExp(r'^Today, ')),
      );
      expect(date, findsOneWidget);
      expect(tester.widget<Text>(date).style?.fontSize, 13);
      expect(
        tester.getTopLeft(date).dy - tester.getBottomLeft(title).dy,
        closeTo(2, 0.5),
      );
      expect(
        find.descendant(
          of: find.byType(Sidebar),
          matching: find.byType(Divider),
        ),
        findsNWidgets(2),
      );

      await tester.tap(find.text('Living room'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('note-back')), findsOneWidget);
    });

    testWidgets('a tag pill narrows the list, and a second tap widens it', (
      tester,
    ) async {
      final tags = TagStore(store);
      final trip = notes.create(body: 'Trip to Kochi');
      notes.create(body: 'Groceries');
      final travel = tags.create('Trip')!;
      tags.addTag(trip.id, travel.id);
      await pumpApp(tester, size: const Size(393, 852), tags: tags);
      await showNotesList(tester);
      await openPhoneFilters(tester);

      final pill = find.byKey(ValueKey('phone-tag-${travel.id}'));
      expect(tester.getSize(pill).height, greaterThanOrEqualTo(44));
      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(NoteRow, 'Groceries'), findsNothing);
      expect(find.widgetWithText(NoteRow, 'Trip to Kochi'), findsOneWidget);

      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(NoteRow, 'Groceries'), findsOneWidget);
    });
  });

  group('spaces rail', () {
    List<String> rowTitles(WidgetTester tester) => tester
        .widgetList<NoteRow>(find.byType(NoteRow))
        .map((row) => row.note.title)
        .toList();

    Future<void> openSpace(WidgetTester tester, String space) async {
      await tester.tap(find.byKey(ValueKey('rail-$space')));
      await tester.pumpAndSettle();
    }

    testWidgets('the bar names the open space and counts all of it', (
      tester,
    ) async {
      await notes.load();
      notes.create(body: 'Groceries');
      notes.create(body: 'Standup');
      await pumpApp(tester);

      expect(spaceTitle(tester), 'My notes');
      expect(spaceCount(tester), '2');
    });

    testWidgets('the page sits on the window right of the inset pane that '
        'holds the rail and the list, with no edge of its own', (tester) async {
      await notes.load();
      notes.create(body: 'Call with Arjun');
      await pumpApp(tester, size: const Size(1440, 900));
      final pane = find.byType(PagePane);
      Rect sidePane() => tester.getRect(
        find
            .ancestor(
              of: find.byType(SpacesRail),
              matching: find.byType(WindowPane),
            )
            .first,
      );
      final page = pageRect(tester);
      expect(
        sidePane().right,
        greaterThan(tester.getRect(find.byType(Sidebar)).right - 1),
      );
      expect(page.left, sidePane().right);
      expect(page.top, 0);
      expect(page.right, 1440);
      expect(page.bottom, 900);
      Container box() =>
          tester.widget<Container>(find.byKey(const ValueKey('page-pane')));
      expect(box().foregroundDecoration, isNull);
      expect(box().decoration, isNull);
      expect(box().color, tester.element(pane).palette.paperColor);

      await tester.tap(find.byKey(listHideKey()));
      await tester.pumpAndSettle();
      expect(pageRect(tester).left, sidePane().right);
      expect(
        sidePane().right,
        closeTo(tester.getRect(find.byType(SpacesRail)).right, 0.01),
      );
    });

    testWidgets('New note is the + leading the window\'s row over the list, '
        'its chord in its tooltip', (tester) async {
      await notes.load();
      notes.create(body: 'Something written');
      await pumpApp(tester);

      final add = find.byKey(listNewKey());
      final list = tester.getRect(find.byType(Sidebar));
      expect(add, findsOneWidget);
      expect(tester.getRect(add).bottom, lessThanOrEqualTo(list.top));
      expect(
        find.text(shortcuts.bindingFor(ShortcutAction.newNote)!.keycapLabel),
        findsNothing,
      );
      expect(
        find.byTooltip(
          'New note  ${shortcuts.bindingFor(ShortcutAction.newNote)!.keycapLabel}',
        ),
        findsOneWidget,
      );

      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(notes.notes, hasLength(2));
    });

    testWidgets('a list dragged narrow keeps the name and the plus', (
      tester,
    ) async {
      await notes.load();
      notes.create(body: 'Something written');
      await pumpApp(tester);
      prefs.sidebarWidth = LayoutPrefs.minSidebarWidth;
      await tester.pumpAndSettle();

      final add = find.byKey(listNewKey());
      expect(
        find.descendant(of: add, matching: find.text('New note')),
        findsNothing,
      );
      expect(
        find.byTooltip(
          'New note  ${shortcuts.bindingFor(ShortcutAction.newNote)!.keycapLabel}',
        ),
        findsOneWidget,
      );
      expect(spaceTitle(tester), 'My notes');

      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(notes.notes, hasLength(2));
    });

    testWidgets('Drawings lists only drawings, and New there makes one', (
      tester,
    ) async {
      store.data['notes.v1'] = [
        {'id': 'words', 'body': 'Words', 'createdAt': 2000, 'updatedAt': 2000},
        {
          'id': 'sketch',
          'body': 'Sketch',
          'createdAt': 1000,
          'updatedAt': 1000,
          'drawing': {'elements': <Object?>[]},
        },
      ];
      await pumpApp(tester);
      await openEarlierCards(tester);
      expect(rowTitles(tester), ['Words']);

      await openSpace(tester, 'drawings');
      await openEarlierCards(tester);
      expect(rowTitles(tester), ['Sketch']);
      expect(spaceTitle(tester), 'Drawings');
      expect(spaceCount(tester), '1');

      await openSpace(tester, 'notes');
      await openEarlierCards(tester);
      expect(rowTitles(tester), ['Words']);
      expect(spaceTitle(tester), 'My notes');

      // New in Drawings makes a drawing, so the list stays where it is.
      await openSpace(tester, 'drawings');
      await tester.tap(find.byKey(listNewKey()));
      await tester.pumpAndSettle();
      expect(spaceTitle(tester), 'Drawings');
      expect(spaceCount(tester), '2');
      expect(notes.notes, hasLength(3));
      expect(notes.notes.where((note) => note.isDrawing), hasLength(2));
      expect(find.byType(DrawingCanvas), findsOneWidget);
    });

    testWidgets('every New in Drawings makes a drawing', (tester) async {
      await notes.load();
      notes.create(body: 'Words');
      await pumpApp(tester);
      await openSpace(tester, 'drawings');

      // Each New opens a fresh drawing; the blank one before it is swept the
      // way a blank note is, so what counts is the drawing that is open.
      final opened = <String>[];
      void expectNewDrawing() {
        final canvas = tester.widget<DrawingCanvas>(find.byType(DrawingCanvas));
        final id = (canvas.key! as ValueKey<String>).value.substring(
          'drawing-'.length,
        );
        expect(opened, isNot(contains(id)));
        expect(notes.byId(id)!.isDrawing, isTrue);
        opened.add(id);
      }

      await tester.tap(find.byKey(const ValueKey('empty-new-drawing')));
      await tester.pumpAndSettle();
      expectNewDrawing();

      await tester.tap(find.byKey(listNewKey()));
      await tester.pumpAndSettle();
      expectNewDrawing();

      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.newNote)!,
      );
      expectNewDrawing();

      await tester.tap(notesToggleWithLabel(hideListWords));
      await tester.pumpAndSettle();
      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.newNote)!,
      );
      expectNewDrawing();

      await tester.tap(notesToggleWithLabel(showListWords));
      await tester.pumpAndSettle();
      expect(spaceTitle(tester), 'Drawings');
      expect(notes.byId(opened.last), isNotNull);
    });

    testWidgets('Drawings has no media filter', (tester) async {
      await notes.load();
      notes.create(body: 'Words');
      await pumpApp(tester);
      Future<Finder> openFilter() async {
        await tester.tap(find.byKey(const ValueKey('notes-view')));
        await tester.pumpAndSettle();
        return find.byKey(const ValueKey('media-filter-voice'));
      }

      Future<void> closeFilter() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }

      expect(await openFilter(), findsOneWidget);
      await closeFilter();

      await openSpace(tester, 'drawings');
      expect(await openFilter(), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('notes-filter-all')),
          matching: find.text('All drawings'),
        ),
        findsOneWidget,
      );
      await closeFilter();

      await openSpace(tester, 'notes');
      expect(await openFilter(), findsOneWidget);
    });

    testWidgets('a drawing left in a tab by an older build opens in no tab, '
        'and the app opens on Notes even when the drawing was the last one '
        'open', (tester) async {
      store.data['notes.v1'] = [
        {'id': 'words', 'body': 'Words', 'createdAt': 2000, 'updatedAt': 2000},
        {
          'id': 'sketch',
          'body': 'Sketch',
          'createdAt': 3000,
          'updatedAt': 3000,
          'drawing': {'elements': <Object?>[]},
        },
      ];
      store.data[EditorWorkspace.storeKey] = {
        'tabs': [
          {
            'panes': ['words'],
          },
          {
            'panes': ['sketch'],
          },
        ],
        'tab': 1,
      };
      prefs.lastOpenedNoteId = 'sketch';
      await pumpApp(tester);
      expect(spaceTitle(tester), 'My notes');
      expect(find.byType(DrawingCanvas), findsNothing);
      expect(
        tester
            .widget<NoteTabRow>(find.byType(NoteTabRow))
            .tabs
            .map((tab) => tab.title),
        ['Words'],
      );
    });

    testWidgets('Drawings says so while there are none', (tester) async {
      await notes.load();
      notes.create(body: 'Words');
      await pumpApp(tester);

      await openSpace(tester, 'drawings');
      expect(find.byType(NoteRow), findsNothing);
      expect(find.text('No drawings yet'), findsOneWidget);
      expect(spaceCount(tester), '0');
    });

    testWidgets('Drawings never keeps a note on the page, and Notes gets '
        'it back', (tester) async {
      await notes.load();
      notes.create(body: 'Words');
      await pumpApp(tester);
      expect(openNoteBody(tester), 'Words');

      await openSpace(tester, 'drawings');
      expect(find.text('No drawings yet'), findsOneWidget);
      expect(emptyPage, findsOneWidget);
      expect(noteField, findsNothing);
      expect(find.byType(DrawingCanvas), findsNothing);

      await openSpace(tester, 'notes');
      expect(openNoteBody(tester), 'Words');
    });

    testWidgets('Notes lists notes and Drawings drawings, and a drawing '
        "opens on Drawings' own page wherever it was found, never in a tab", (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data['notes.v1'] = [
        {'id': 'words', 'body': 'Words', 'createdAt': 2000, 'updatedAt': 2000},
        {
          'id': 'sketch',
          'body': 'Sketch',
          'createdAt': 1000,
          'updatedAt': 1000,
          'drawing': {'elements': <Object?>[]},
        },
      ];
      prefs.lastOpenedNoteId = 'words';
      await pumpApp(tester);
      await openEarlierCards(tester);
      expect(rowTitles(tester), ['Words']);
      expect(spaceCount(tester), '1');

      await openSpace(tester, 'drawings');
      await openEarlierCards(tester);
      expect(rowTitles(tester), ['Sketch']);

      // Found from Notes, the drawing takes the list to Drawings, and the
      // day's tabs wait as they were.
      await openSpace(tester, 'notes');
      expect(openNoteBody(tester), 'Words');
      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.findNotes)!,
      );
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'Sketch',
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(DrawingCanvas), findsOneWidget);
      expect(spaceTitle(tester), 'Drawings');
      await openEarlierCards(tester);
      expect(rowTitles(tester), ['Sketch']);
      expect(find.byType(NoteTabRow), findsNothing);

      await openSpace(tester, 'notes');
      expect(openNoteBody(tester), 'Words');
      expect(
        tester
            .widget<NoteTabRow>(find.byType(NoteTabRow))
            .tabs
            .map((tab) => tab.title),
        ['Words'],
      );
    });

    for (final (drawings, listShown) in [
      (false, true),
      (false, false),
      (true, true),
      (true, false),
    ]) {
      testWidgets(
        "Drawings' own page with ${drawings ? 'drawings' : 'none yet'} and "
        'the list ${listShown ? 'shown' : 'hidden'} always offers New '
        'drawing, and Show drawings and Recent only with the list hidden',
        (tester) async {
          store.data['notes.v1'] = [
            {
              'id': 'words',
              'body': 'Words',
              'createdAt': 2000,
              'updatedAt': 2000,
            },
            if (drawings)
              {
                'id': 'sketch',
                'body': 'Sketch',
                'createdAt': 1000,
                'updatedAt': 1000,
                'drawing': {'elements': <Object?>[]},
              },
          ];
          prefs.lastOpenedNoteId = 'words';
          await pumpApp(tester);
          if (!listShown) {
            prefs.toggleSidebar();
            await tester.pumpAndSettle();
          }
          await openSpace(tester, 'drawings');

          expect(
            find.text(
              drawings ? 'No drawing open' : 'Start your first drawing',
            ),
            findsOneWidget,
          );
          expect(
            find.textContaining('Sketches, diagrams and wireframes'),
            drawings ? findsNothing : findsOneWidget,
            reason: 'with none yet the page says what drawings are for',
          );
          expect(
            find.byKey(const ValueKey('sidebar-empty-new-drawing')),
            findsNothing,
            reason: "beside the page, the page's New drawing leads",
          );
          final show = find.byKey(const ValueKey('empty-show-list'));
          expect(show, drawings && !listShown ? findsOneWidget : findsNothing);
          expect(
            find.byKey(const ValueKey('recent-drawing-sketch')),
            drawings && !listShown ? findsOneWidget : findsNothing,
          );
          if (show.evaluate().isNotEmpty) {
            await tester.tap(show);
            await tester.pumpAndSettle();
            expect(prefs.sidebarVisible, isTrue);
            expect(find.widgetWithText(NoteRow, 'Sketch'), findsOneWidget);
            expect(show, findsNothing);
          }

          await tester.tap(find.byKey(const ValueKey('empty-new-drawing')));
          await tester.pumpAndSettle();
          expect(
            notes.notes.where((note) => note.isDrawing),
            hasLength(drawings ? 2 : 1),
          );
          expect(find.byType(DrawingCanvas), findsOneWidget);
        },
      );
    }

    testWidgets('in a window too narrow for the list beside the page, '
        "the header's way to the list opens it over the page, and there it "
        'keeps its own New drawing', (tester) async {
      await notes.load();
      notes.create(body: 'Words');
      await pumpApp(tester, size: const Size(600, 720));
      await openSpace(tester, 'drawings');
      expect(find.text('Start your first drawing'), findsOneWidget);
      expect(find.byType(Sidebar), findsNothing);

      await tester.tap(find.byKey(const ValueKey('page-show-list')));
      await tester.pumpAndSettle();
      expect(find.byType(Sidebar), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sidebar-empty-new-drawing')));
      await tester.pumpAndSettle();
      expect(notes.notes.where((note) => note.isDrawing), hasLength(1));
      expect(find.byType(DrawingCanvas), findsOneWidget);
    });

    testWidgets("Drawings opens on its own page, with New drawing and the "
        'recent drawings to open there, and Notes gets the note back', (
      tester,
    ) async {
      store.data['notes.v1'] = [
        {'id': 'words', 'body': 'Words', 'createdAt': 2000, 'updatedAt': 2000},
        {
          'id': 'sketch',
          'body': 'Sketch',
          'createdAt': 1000,
          'updatedAt': 1000,
          'drawing': {'elements': <Object?>[]},
        },
      ];
      prefs.lastOpenedNoteId = 'words';
      await pumpApp(tester);
      expect(openNoteBody(tester), 'Words');

      await openSpace(tester, 'drawings');
      expect(noteField, findsNothing);
      expect(find.byType(DrawingCanvas), findsNothing);
      expect(find.byKey(const ValueKey('empty-new-drawing')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('recent-drawing-sketch')),
        findsNothing,
        reason: 'beside the list Recent would only repeat its cards',
      );
      prefs.toggleSidebar();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('recent-drawing-sketch')));
      await tester.pumpAndSettle();
      expect(find.byType(DrawingCanvas), findsOneWidget);
      expect(find.byType(NoteTabRow), findsNothing);

      await openSpace(tester, 'notes');
      expect(find.byType(DrawingCanvas), findsNothing);
      expect(openNoteBody(tester), 'Words');

      await openSpace(tester, 'drawings');
      await tester.tap(find.byKey(const ValueKey('empty-new-drawing')));
      await tester.pumpAndSettle();
      expect(notes.notes.where((note) => note.isDrawing), hasLength(2));
      expect(find.byType(DrawingCanvas), findsOneWidget);
      expect(spaceTitle(tester), 'Drawings');
    });

    for (final (shown, title, detail) in [
      ('archive', 'Archive is empty', 'Notes you archive wait here.'),
      (
        'trash',
        'Recently deleted is empty',
        'Deleted notes wait here for 30 days.',
      ),
    ]) {
      testWidgets('an empty $shown with the list hidden says so on the page, '
          'and Show notes brings the list back', (tester) async {
        await notes.load();
        notes.create(body: 'Words');
        await pumpApp(tester);
        await tester.tap(find.byKey(const ValueKey('notes-view')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('notes-filter-$shown')));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('No note open'), findsOneWidget);
        expect(find.byKey(const ValueKey('empty-new-note')), findsNothing);

        prefs.toggleSidebar();
        await tester.pumpAndSettle();
        Finder onPage(String text) => find.descendant(
          of: find.byType(PagePane),
          matching: find.text(text),
        );
        expect(onPage(title), findsOneWidget);
        expect(onPage(detail), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('empty-show-list')));
        await tester.pumpAndSettle();
        expect(prefs.sidebarVisible, isTrue);
        expect(find.byKey(const ValueKey('empty-show-list')), findsNothing);
        expect(find.text('No note open'), findsOneWidget);
      });
    }

    for (final shown in ['archive', 'trash']) {
      testWidgets('leaving the $shown opened from Drawings comes back to '
          "Drawings' own page, and Notes still has the note", (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        store.data['notes.v1'] = [
          {
            'id': 'words',
            'body': 'Words',
            'createdAt': 2000,
            'updatedAt': 2000,
          },
          {
            'id': 'sketch',
            'body': 'Sketch',
            'createdAt': 1000,
            'updatedAt': 1000,
            'drawing': {'elements': <Object?>[]},
          },
        ];
        prefs.lastOpenedNoteId = 'words';
        await pumpApp(tester);
        await openSpace(tester, 'drawings');
        await tester.tap(find.widgetWithText(NoteRow, 'Sketch'));
        await tester.pumpAndSettle();
        expect(find.byType(DrawingCanvas), findsOneWidget);

        for (final show in [shown, 'all']) {
          await tester.tap(find.byKey(const ValueKey('notes-view')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(ValueKey('notes-filter-$show')));
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }
        expect(spaceTitle(tester), 'Drawings');
        expect(find.byKey(const ValueKey('empty-new-drawing')), findsOneWidget);
        expect(find.byType(NoteTabRow), findsNothing);

        await openSpace(tester, 'notes');
        expect(openNoteBody(tester), 'Words');
      });
    }

    for (final leave in ['hidden', 'archived']) {
      testWidgets('a note $leave while Drawings is open does not come back '
          'on the page in Notes', (tester) async {
        store.data['notes.v1'] = [
          {
            'id': 'words',
            'body': 'Words',
            'createdAt': 2000,
            'updatedAt': 2000,
          },
          {
            'id': 'sketch',
            'body': 'Sketch',
            'createdAt': 1000,
            'updatedAt': 1000,
            'drawing': {'elements': <Object?>[]},
          },
        ];
        prefs.lastOpenedNoteId = 'words';
        await pumpApp(tester);
        expect(openNoteBody(tester), 'Words');

        await openSpace(tester, 'drawings');
        await tester.tap(find.widgetWithText(NoteRow, 'Sketch'));
        await tester.pumpAndSettle();
        expect(find.byType(DrawingCanvas), findsOneWidget);
        if (leave == 'hidden') {
          notes.hide('words');
        } else {
          notes.archive('words');
        }
        await tester.pumpAndSettle();

        await openSpace(tester, 'notes');
        expect(noteField, findsNothing);
        expect(find.text('Words'), findsNothing);
        // Nor does the drawing take its place: Notes has nothing to open.
        expect(find.byType(DrawingCanvas), findsNothing);
        expect(emptyPage, findsOneWidget);
      });
    }

    testWidgets('Drawings with nothing to open offers no action on the note '
        'it is not showing', (tester) async {
      await notes.load();
      notes.create(body: 'Words');
      await pumpApp(tester);
      Future<void> openMore() async {
        await tester.tap(find.byKey(const ValueKey('page-more')));
        await tester.pumpAndSettle();
      }

      await openMore();
      expect(find.byKey(const ValueKey('page-more-pin')), findsOneWidget);
      expect(find.byKey(const ValueKey('page-more-hide')), findsOneWidget);
      expect(find.byKey(const ValueKey('page-more-archive')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await openSpace(tester, 'drawings');
      await openMore();
      expect(
        tester
            .widget<PopupMenuItem<String>>(
              find.byKey(const ValueKey('page-more-share')),
            )
            .enabled,
        isFalse,
      );
      expect(find.byKey(const ValueKey('page-more-pin')), findsNothing);
      expect(find.byKey(const ValueKey('page-more-hide')), findsNothing);
      expect(find.byKey(const ValueKey('page-more-archive')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(noteField, findsNothing);
    });

    testWidgets('the archive opens from the filter, and its ✕ leaves it', (
      tester,
    ) async {
      await notes.load();
      notes.create(body: 'Kept');
      final done = notes.create(body: 'Done with');
      notes.archive(done.id);
      await pumpApp(tester);

      await showInFilter(tester, NotesShow.archive);
      expect(rowTitles(tester), ['Done with']);
      expect(spaceTitle(tester), 'Archive');
      expect(spaceCount(tester), '1');

      await tester.tap(find.byKey(const ValueKey('notes-filter-chip')));
      await tester.pumpAndSettle();
      expect(rowTitles(tester), ['Kept']);
      expect(spaceTitle(tester), 'My notes');
      expect(
        tester.getSemantics(find.byKey(const ValueKey('rail-notes'))),
        isSemantics(isSelected: true),
      );
    });

    testWidgets('the rail\'s gear teaches its shortcut and opens settings', (
      tester,
    ) async {
      await pumpApp(tester);

      final gear = find.byKey(const ValueKey('rail-settings'));
      final binding = shortcuts.bindingFor(ShortcutAction.openSettings)!;
      expect(gear, findsOneWidget);
      expect(
        find.byTooltip('Settings · ${binding.keycapLabel}'),
        findsOneWidget,
      );
      // One way in: the page's toolbar no longer carries a second gear.
      expect(
        find.descendant(
          of: find.byType(PageToolbar),
          matching: findKapyIcon(KapyIcons.settingsOutlined),
        ),
        findsNothing,
      );

      await tester.tap(gear);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsDialog), findsOneWidget);
    });

    testWidgets('the streak moves to the rail, and still says what it means', (
      tester,
    ) async {
      await notes.load();
      notes.create(body: 'Written today');
      await pumpApp(tester);

      final streak = find.byKey(const ValueKey('rail-streak'));
      expect(
        find.descendant(of: streak, matching: find.text('1 day')),
        findsOneWidget,
      );
      expect(find.byTooltip('1-day writing streak'), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar-streak')), findsNothing);
    });

    testWidgets(
      'the media filter keeps the notes holding a kind still ticked',
      (tester) async {
        await notes.load();
        final at = DateTime(2026, 11, 16, 9);
        notes.importNotes([
          Note(id: 'plain', body: 'Groceries', createdAt: at, updatedAt: at),
          Note(
            id: 'photo',
            body: 'Floor plan\n${NoteAttachmentRef.placeholder}',
            attachments: [
              NoteImageRef(
                offset: 11,
                hash: 'abc123',
                key: Uint8List(32),
                mime: 'image/png',
                width: 10,
                height: 20,
                bytes: 100,
              ),
            ],
            createdAt: at,
            updatedAt: at,
          ),
        ]);
        await pumpApp(tester);
        await openEarlierCards(tester);
        final filter = find.byKey(const ValueKey('notes-view'));
        Future<void> tick(String kind) async {
          await tester.tap(find.byKey(ValueKey('media-filter-$kind')));
          await tester.pumpAndSettle();
        }

        await tester.tap(filter);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('media-filter-drawing')),
          findsNothing,
        );
        await tick('voice');
        await tick('video');
        expect(rowTitles(tester), ['Floor plan']);
        final chip = find.byKey(const ValueKey('notes-filter-chip'));
        expect(
          find.descendant(of: chip, matching: find.text('Image')),
          findsOneWidget,
        );

        // The last kind ticked stays ticked: nothing ticked would read as a
        // library that had lost its notes.
        await tick('image');
        expect(rowTitles(tester), ['Floor plan']);

        await tick('all');
        expect(rowTitles(tester).toSet(), {'Groceries', 'Floor plan'});
        expect(chip, findsNothing);
        expect(spaceCount(tester), '2');

        // The chip gives every kind back too.
        await tick('voice');
        await tick('video');
        expect(rowTitles(tester), ['Floor plan']);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(rowTitles(tester).toSet(), {'Groceries', 'Floor plan'});
        expect(chip, findsNothing);
      },
    );

    // Home's pinned tiles on a phone on its side, which lays out as a
    // tablet does (KAP-1008), with rows one line each so a short window
    // still holds every pinned note's row.
    void onItsSide() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      store.data['notesPreviews.v1'] = false;
    }

    final tiles = find.byType(NotePinTile);
    List<String> tileTitles(WidgetTester tester) => [
      for (final tile in tester.widgetList<NotePinTile>(tiles)) tile.note.title,
    ];
    List<String> listed(WidgetTester tester) => [
      for (final row in tester.widgetList<NoteRow>(find.byType(NoteRow)))
        if (row.style == NoteRowStyle.row) row.note.title,
    ];

    testWidgets('Pinned is tiles two across, and past six View all opens the '
        'rest', (tester) async {
      onItsSide();
      final semantics = tester.ensureSemantics();
      await notes.load();
      for (var i = 1; i <= 8; i++) {
        notes.togglePinned(notes.create(body: 'Pinned $i').id);
      }
      await pumpApp(tester, size: _sideways);

      expect(tileTitles(tester), hasLength(6));
      final first = tester.getRect(tiles.at(0));
      final second = tester.getRect(tiles.at(1));
      expect(second.top, first.top);
      expect(second.left, greaterThan(first.right));
      expect(
        second.right,
        lessThanOrEqualTo(tester.getRect(find.byType(Sidebar)).right),
      );

      final viewAll = find.byKey(const ValueKey('sidebar-view-all-pinned'));
      expect(
        find.descendant(of: viewAll, matching: find.text('View all')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.descendant(of: viewAll, matching: find.byType(CountBadge)),
          matching: find.text('8'),
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('View all 8 pinned notes'), findsOneWidget);
      semantics.dispose();
      await tester.tap(viewAll);
      await tester.pumpAndSettle();

      // The Pinned list takes the list's title, with its count and a way back,
      // and lists every pinned note as a row.
      final bar = find.byType(SidebarWindowBar);
      expect(
        find.descendant(of: bar, matching: find.text('Pinned')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.descendant(of: bar, matching: find.byType(CountBadge)),
          matching: find.text('8'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: bar,
          matching: find.byKey(const ValueKey('sidebar-pinned-back')),
        ),
        findsOneWidget,
      );
      expect(listed(tester), hasLength(8));
      expect(tiles, findsNothing);
      expect(viewAll, findsNothing);

      await tester.tap(find.byKey(const ValueKey('sidebar-pinned-back')));
      await tester.pumpAndSettle();
      expect(tileTitles(tester), hasLength(6));
    });

    testWidgets('View all takes Enter, and Esc goes back to Home', (
      tester,
    ) async {
      onItsSide();
      await notes.load();
      for (var i = 1; i <= 7; i++) {
        notes.togglePinned(notes.create(body: 'Pinned $i').id);
      }
      await pumpApp(tester, size: _sideways);
      final viewAll = find.byKey(const ValueKey('sidebar-view-all-pinned'));

      Focus.of(
        tester.element(
          find.descendant(of: viewAll, matching: find.byType(GestureDetector)),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final back = find.byKey(const ValueKey('sidebar-pinned-back'));
      expect(back, findsOneWidget);
      expect(listed(tester), hasLength(7));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(back, findsNothing);
      expect(tileTitles(tester), hasLength(6));
      expect(viewAll, findsOneWidget);
    });

    testWidgets('six or fewer pinned notes are all tiles, with no View all', (
      tester,
    ) async {
      onItsSide();
      await notes.load();
      for (var i = 1; i <= 2; i++) {
        notes.togglePinned(notes.create(body: 'Pinned $i').id);
      }
      notes.create(body: 'Loose');
      await pumpApp(tester, size: _sideways);

      expect(tileTitles(tester), hasLength(2));
      expect(listed(tester), contains('Loose'));
      expect(
        find.byKey(const ValueKey('sidebar-view-all-pinned')),
        findsNothing,
      );
    });

    testWidgets("at 2× text the tiles grow with it and each name keeps to "
        'its line', (tester) async {
      onItsSide();
      await notes.load();
      for (final body in [
        'Lisbon budget\n412.00 EUR',
        'Reading list\nThe Overstory, Piranesi',
      ]) {
        notes.togglePinned(notes.create(body: body).id);
      }
      await pumpApp(
        tester,
        size: _sideways,
        textScaler: const TextScaler.linear(2),
      );
      expect(tester.takeException(), isNull);
      expect(tileTitles(tester), hasLength(2));
      for (final title in ['Lisbon budget', 'Reading list']) {
        final tile = find.widgetWithText(NotePinTile, title);
        expect(
          tester.getSize(tile).height,
          greaterThanOrEqualTo(44 * 2),
          reason: title,
        );
        final words = tester.getSize(
          find.descendant(of: tile, matching: find.text(title)),
        );
        expect(words.height, lessThan(2 * 2 * 20), reason: title);
      }
    });

    testWidgets('a narrow list keeps its tiles inside it, with View all for '
        'the rest', (tester) async {
      onItsSide();
      await notes.load();
      for (var i = 1; i <= 7; i++) {
        notes.togglePinned(notes.create(body: 'Pinned $i').id);
      }
      prefs.sidebarWidth = 220;
      await pumpApp(tester, size: _sideways);

      expect(tileTitles(tester), hasLength(6));
      for (final tile in tiles.evaluate()) {
        expect(
          tester.getRect(find.byWidget(tile.widget)).right,
          lessThanOrEqualTo(tester.getRect(find.byType(Sidebar)).right),
        );
      }
      final viewAll = find.byKey(const ValueKey('sidebar-view-all-pinned'));
      expect(
        find.descendant(of: viewAll, matching: find.text('7')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(viewAll);
      await tester.pumpAndSettle();
      expect(listed(tester), hasLength(7));
      expect(tester.takeException(), isNull);
    });
  });

  group('narrow window', () {
    final barrier = find.byKey(const ValueKey('sidebar-overlay-barrier'));

    testWidgets('keeps the rail and the page, and folds the list away', (
      tester,
    ) async {
      await notes.load();
      notes.create(body: 'Narrow note');
      // The size every new window opens at.
      await pumpApp(tester, size: LayoutPrefs.defaultWindowSize);

      expect(find.byType(SpacesRail), findsOneWidget);
      expect(find.byType(Scaffold), findsNothing);
      // Shown, as far as a window with room for it is concerned.
      expect(prefs.sidebarVisible, isTrue);
      expect(find.byType(Sidebar), findsNothing);
      expect(notesToggleWithLabel(showListWords), findsOneWidget);
      // The page stands flush against the rail, as D10 draws the window with
      // the list hidden.
      expect(
        pageRect(tester).left,
        tester.getRect(find.byType(SpacesRail)).right,
      );
    });

    testWidgets('opens the list over the page, and puts it away again', (
      tester,
    ) async {
      await notes.load();
      notes.create(body: 'First note');
      notes.create(body: 'Second note');
      await pumpApp(tester, size: const Size(600, 720));
      final page = tester.getRect(find.byType(PagePane));

      Future<void> open() async {
        await tester.tap(notesToggleWithLabel(showListWords));
        await tester.pumpAndSettle();
        expect(find.byType(Sidebar), findsOneWidget);
        expect(barrier, findsOneWidget);
      }

      // Over the page, which keeps its place and its width.
      await open();
      expect(tester.getRect(find.byType(PagePane)), page);

      // A click on the page beside it.
      await tester.tapAt(Offset(page.right - 8, page.center.dy));
      await tester.pumpAndSettle();
      expect(find.byType(Sidebar), findsNothing);

      await open();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(Sidebar), findsNothing);

      await open();
      await tester.tap(find.byKey(listHideKey()));
      await tester.pumpAndSettle();
      expect(find.byType(Sidebar), findsNothing);

      // A note chosen from it opens ready to type.
      await open();
      await tester.tap(find.widgetWithText(NoteRow, 'First note'));
      await tester.pumpAndSettle();
      expect(find.byType(Sidebar), findsNothing);
      expect(barrier, findsNothing);
      final field = tester.widget<NoteField>(
        find.descendant(of: find.byType(NoteEditor), matching: noteField),
      );
      expect(field.controller.text, startsWith('First note'));
      expect(field.focusNode.hasFocus, isTrue);

      // So does a new one.
      await open();
      final before = notes.notes.length;
      await tester.tap(find.byKey(listNewKey()));
      await tester.pumpAndSettle();
      expect(notes.notes, hasLength(before + 1));
      expect(find.byType(Sidebar), findsNothing);

      // None of it touched the list a wide window shows.
      expect(prefs.sidebarVisible, isTrue);
    });

    // Parity item 63: at 820 a notice centred on the window sat over the
    // list's Notes and Folders switch.
    testWidgets('a notice centres on the page beside the list, clear of it, '
        'and on the window once the list is hidden', (tester) async {
      await notes.load();
      notes.create(body: 'Narrow note');
      final notice = find.byKey(const ValueKey('toast-surface'));
      for (final width in [720.0, 820.0, 1280.0]) {
        await pumpApp(tester, size: Size(width, 760));
        await pickPageAction(tester, 'pin');

        expect(
          tester.getCenter(notice).dx,
          pageRect(tester).center.dx,
          reason: '$width',
        );
        expect(
          tester.getRect(notice).left,
          greaterThan(tester.getRect(find.byType(Sidebar)).right),
          reason: '$width',
        );
      }

      // With the list hidden, the page beside the rail's inset pane.
      await tester.tap(find.byKey(listHideKey()));
      await tester.pumpAndSettle();
      expect(tester.getCenter(notice).dx, pageRect(tester).center.dx);
      expect(
        tester.getRect(notice).left,
        greaterThan(tester.getRect(find.byType(SpacesRail)).right),
      );
    });

    testWidgets('a notice keeps beside the list open over the page where '
        'that leaves it room, and on the window where not', (tester) async {
      await notes.load();
      notes.create(body: 'Narrow note');
      final notice = find.byKey(const ValueKey('toast-surface'));
      await pumpApp(tester, size: const Size(700, 720));
      await tester.tap(notesToggleWithLabel(showListWords));
      await tester.pumpAndSettle();
      expect(barrier, findsOneWidget);
      Toast.show(tester.element(find.byType(Sidebar)), 'Note pinned');
      await tester.pumpAndSettle();
      // 288 beside a list 336 wide.
      expect(tester.getCenter(notice).dx, 350);

      // The list ends 150 past the rail, which stands 8 in.
      prefs.sidebarWidth = 150;
      await tester.pumpAndSettle();
      const listEnd = WindowPane.inset + SpacesRail.width + 150;
      expect(tester.getRect(find.byType(Sidebar)).right, listEnd);
      expect(tester.getCenter(notice).dx, (listEnd + 700) / 2);
    });

    testWidgets('a notice centred on the window over the list keeps as low '
        'as with the list away, its foot holding no switch now', (
      tester,
    ) async {
      await notes.load();
      notes.create(body: 'Narrow note');
      final folders = FolderStore(store);
      await folders.load();
      final notice = find.byKey(const ValueKey('toast-surface'));
      await pumpApp(tester, size: const Size(600, 720), folders: folders);
      Toast.show(tester.element(find.byType(PagePane)), 'Note pinned');
      await tester.pumpAndSettle();
      final low = tester.getRect(notice).bottom;

      await tester.tap(notesToggleWithLabel(showListWords));
      await tester.pumpAndSettle();
      expect(tester.getCenter(notice).dx, 300);
      expect(tester.getRect(notice).bottom, low);

      await tester.tap(find.byKey(listHideKey()));
      await tester.pumpAndSettle();
      expect(tester.getRect(notice).bottom, low);
    });

    testWidgets('a notice beside the list keeps its place as the list slides '
        "open, just above the bar at the page's foot", (tester) async {
      await notes.load();
      notes.create(body: 'Narrow note');
      final folders = FolderStore(store);
      await folders.load();
      final notice = find.byKey(const ValueKey('toast-surface'));
      await pumpApp(
        tester,
        size: const Size(820, 720),
        folders: folders,
        sidebarVisible: false,
      );
      Toast.show(tester.element(find.byType(PagePane)), 'Note pinned');
      await tester.pumpAndSettle();
      final low = tester.getRect(notice).bottom;

      await tester.tap(notesToggleWithLabel(showListWords));
      for (var frame = 1; frame <= 12; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.getRect(notice).bottom, low, reason: 'frame $frame');
      }
      await tester.pumpAndSettle();
      expect(tester.getRect(notice).bottom, low);
      expect(
        low,
        lessThan(
          tester.getRect(find.byKey(const ValueKey('kapy-page-bar'))).top,
        ),
        reason: 'above the bar at the foot of the page, never under it',
      );
      expect(tester.getCenter(notice).dx, pageRect(tester).center.dx);
    });

    // Parity item 64: the page's menu took the notice to the window's
    // centre, over the list, until it closed, and so did the tag list that
    // a note's menu opens.
    testWidgets('a notice keeps its place beside the list while a menu is '
        "open, and the tag list from a note's menu", (tester) async {
      await notes.load();
      final tags = TagStore(store);
      await tags.load();
      notes.create(body: 'Narrow note');
      final notice = find.byKey(const ValueKey('toast-surface'));
      final menu = find.byType(KapyContextMenuSurface);
      final picker = find.byKey(const ValueKey('tag-picker'));
      await pumpApp(tester, size: const Size(820, 760), tags: tags);
      await pickPageAction(tester, 'pin');
      final place = tester.getRect(notice);
      expect(
        place.left,
        greaterThan(tester.getRect(find.byType(Sidebar)).right),
      );

      await tester.tap(find.byKey(const ValueKey('page-more')));
      await tester.pumpAndSettle();
      expect(menu, findsOneWidget);
      expect(tester.getRect(notice), place);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(tester.getRect(notice), place);

      await tester.tap(inDay('Narrow note'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(menu, findsOneWidget);
      expect(tester.getRect(notice), place);
      await tester.tap(find.text('Tags…'));
      await tester.pumpAndSettle();
      expect(menu, findsOneWidget, reason: 'the tag list opens beside it');
      expect(picker, findsOneWidget);
      expect(tester.getRect(notice), place);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(picker, findsNothing);
      expect(menu, findsOneWidget);
      expect(tester.getRect(notice), place);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(tester.getRect(notice), place);
    });
  });

  group('window chrome', () {
    testWidgets(
      'keeps a narrow window\'s toolbar clear of macOS window controls',
      (tester) async {
        await pumpApp(tester, size: const Size(600, 630));
        notes.create();
        await tester.pumpAndSettle();

        // The rail still runs down the window's left edge, under the row
        // that holds the traffic lights, as it does in a wide window.
        expect(
          tester.getRect(find.byType(SpacesRail)).topLeft,
          const Offset(WindowPane.inset, PageToolbar.height),
        );
        // The first thing of ours past the buttons is the edge of the
        // capsule holding the way to the list, at trafficLightsWidth, and
        // the button stands inside it.
        final toggle = tester.getRect(notesToggleWithLabel(showListWords));
        final capsule = tester.getRect(
          find
              .ancestor(
                of: notesToggleWithLabel(showListWords),
                matching: find.byType(ChromeCapsule),
              )
              .first,
        );
        expect(
          capsule.left,
          WindowChrome.trafficLightsWidth,
          reason: 'the toolbar overlapped the macOS traffic lights',
        );
        expect(toggle.left, greaterThan(capsule.left));
      },
      skip: !WindowChrome.overlaysContent,
      tags: 'mac',
    );

    testWidgets(
      'keeps the way to the list and New in one place past the macOS '
      'window controls, with the list open or hidden',
      (tester) async {
        await pumpApp(tester);
        notes.create();
        await tester.pumpAndSettle();

        final rail = tester.getRect(find.byType(SpacesRail));
        final list = find.byKey(const ValueKey('page-show-list'));
        final create = find.byKey(const ValueKey('page-new'));

        // The rail and the list start under the row the traffic lights are
        // on, and the page beside them.
        expect(
          rail.topLeft,
          const Offset(WindowPane.inset, PageToolbar.height),
        );
        expect(tester.getRect(find.byType(Sidebar)).left, rail.right);
        // The list's own bar leaves New and hiding it to the row.
        expect(find.byKey(const ValueKey('sidebar-new-note')), findsNothing);
        expect(find.byKey(const ValueKey('sidebar-hide')), findsNothing);
        expect(notesToggleWithLabel(hideListWords), findsOneWidget);
        final shown = (tester.getRect(list), tester.getRect(create));
        // Their capsule's edge is the first thing past the buttons, at
        // trafficLightsWidth, with both inside it.
        final capsule = tester.getRect(
          find.ancestor(of: list, matching: find.byType(ChromeCapsule)).first,
        );
        expect(capsule.left, WindowChrome.trafficLightsWidth);
        expect(shown.$1.left, greaterThan(capsule.left));
        expect(shown.$2.right, lessThan(capsule.right));
        expect(shown.$1.center.dy, WindowChrome.buttonsMiddle);

        prefs.toggleSidebar();
        await tester.pumpAndSettle();

        expect(notesToggleWithLabel(showListWords), findsOneWidget);
        expect((tester.getRect(list), tester.getRect(create)), shown);
      },
      skip: !WindowChrome.overlaysContent,
      tags: 'mac',
    );

    testWidgets(
      'runs one row across the window over the pane with the rail and the '
      'list, its tabs over the page beside it',
      (tester) async {
        await pumpApp(tester);
        notes.create(body: 'First note');
        await tester.pumpAndSettle();
        // Opened from the list, the note has a tab, and the row its tabs.
        await tester.tap(find.widgetWithText(NoteRow, 'First note'));
        await tester.pumpAndSettle();
        expect(find.byType(NoteTabRow), findsOneWidget);

        final pane = tester.getRect(find.byType(WindowPane));
        expect(pane.top, PageToolbar.height);
        final bar = tester.getRect(find.byType(SidebarWindowBar));
        expect(bar.top, PageToolbar.height);
        expect(
          tester.getRect(find.byKey(const ValueKey('rail-notes'))).top,
          greaterThanOrEqualTo(bar.top),
        );
        // The page runs flush to the window's top and right, under the row,
        // whose middle line is the window buttons'. The row runs from the
        // window's left, past the buttons, and its tabs start over the page,
        // past the pane's edge.
        final page = tester.getRect(find.byType(PagePane));
        expect(page.top, 0);
        expect(page.right, 1100);
        final row = tester.getRect(find.byKey(const ValueKey('page-toolbar')));
        expect(row.top, 0);
        expect(row.left, PageToolbar.lead);
        expect(row.center.dy, WindowChrome.buttonsMiddle);
        expect(
          tester.getRect(find.byType(NoteTabRow)).left,
          greaterThanOrEqualTo(pane.right),
        );
      },
      skip: !WindowChrome.overlaysContent,
      tags: 'mac',
    );

    testWidgets('keeps every pane inside the display safe area', (
      tester,
    ) async {
      const safeTop = 59.0;
      const safeBottom = 34.0;
      tester.view.padding = const FakeViewPadding(
        top: safeTop,
        bottom: safeBottom,
      );
      addTearDown(tester.view.reset);

      const size = Size(1100, 800);
      notes.create();
      notes.updateBody(notes.notes.first.id, 'Budget\n2 + 2');
      await pumpApp(tester, size: size);

      // The rail, the bar over the list and the page all begin below the
      // status bar, while the canvas they stand on runs up behind it.
      expect(
        tester.getRect(find.byKey(const ValueKey('rail-notes'))).top,
        greaterThanOrEqualTo(safeTop),
      );
      expect(
        tester.getRect(find.byType(SidebarWindowBar)).top,
        greaterThanOrEqualTo(safeTop),
      );
      // The page starts at the status bar's foot, its row over it.
      expect(tester.getTopLeft(find.byType(PagePane)).dy, safeTop);
      expect(
        tester.getTopLeft(findKapyIcon(KapyIcons.addRounded).last).dy,
        greaterThanOrEqualTo(safeTop),
      );
      expect(
        tester.getRect(find.byType(ListView)).bottom,
        lessThanOrEqualTo(size.height - safeBottom),
      );

      // Editor: text stops short of the home indicator.
      expect(
        tester.getRect(noteField).bottom,
        lessThanOrEqualTo(size.height - safeBottom),
      );

      // Footer: the running total sits above it as well. A tablet reaches
      // this layout, where nothing else reserves that strip.
      expect(
        tester.getRect(find.byKey(const ValueKey('note-total'))).bottom,
        lessThanOrEqualTo(size.height - safeBottom),
      );
      // The page itself runs down to the window's edge, and its footer holds
      // the controls above the indicator rather than the page stopping short
      // over a band of canvas.
      expect(tester.getRect(find.byType(PagePane)).bottom, size.height);
    });

    testWidgets('lifts the two-pane layout clear of a software keyboard', (
      tester,
    ) async {
      // The two-pane layout is not a Scaffold, so nothing resizes it for the
      // keyboard on a tablet unless the layout does it itself.
      const keyboard = 336.0;
      tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
      addTearDown(tester.view.reset);

      const size = Size(1100, 800);
      notes.create();
      notes.updateBody(notes.notes.first.id, 'Budget\n2 + 2');
      await pumpApp(tester, size: size);

      expect(find.byType(Sidebar), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const ValueKey('note-total'))).bottom,
        lessThanOrEqualTo(size.height - keyboard),
      );
    });
  });

  group('a phone on its side', () {
    final phones = {
      TargetPlatform.android: (
        size: const Size(923, 411),
        padding: const FakeViewPadding(top: 53, left: 53),
        keyboard: 252.0,
      ),
      TargetPlatform.iOS: (
        size: const Size(874, 402),
        padding: const FakeViewPadding(left: 62, right: 62, bottom: 21),
        keyboard: 209.0,
      ),
    };
    final android = phones[TargetPlatform.android]!;

    /// What the app has asked Android to do with its status bar, in order.
    late List<String> statusBar;

    setUp(() {
      statusBar = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(StatusBar.channel, (call) async {
            statusBar.add(call.method);
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(StatusBar.channel, null);
    });

    /// An Android phone on its side, typing at the end of a long note, which
    /// has just asked for the status bar to go.
    Future<void> typeOnAndroid(WidgetTester tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.padding = android.padding;
      addTearDown(tester.view.reset);
      await pumpApp(tester, size: android.size, sidebarVisible: false);
      await typeAtTheEnd(tester, android.keyboard);
      expect(statusBar, ['hide']);
    }

    for (final MapEntry(key: platform, value: phone) in phones.entries) {
      testWidgets('keeps the lines being typed in sight with the keyboard '
          'up, on ${platform.name}', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        tester.view.padding = phone.padding;
        addTearDown(tester.view.reset);
        await pumpApp(tester, size: phone.size, sidebarVisible: false);
        expect(find.byType(PageToolbar), findsOneWidget);

        await typeAtTheEnd(tester, phone.keyboard);

        expect(tester.testTextInput.isVisible, isTrue);
        expect(find.byType(PageToolbar), findsNothing);
        expect(tester.getTopLeft(find.byType(PagePane)).dy, phone.padding.top);
        if (platform == TargetPlatform.android) {
          expect(statusBar, ['hide']);
          // Android takes the bar away, and the page moves up into its room.
          tester.view.padding = FakeViewPadding(left: phone.padding.left);
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(find.byType(PagePane)).dy, 0);
        } else {
          expect(statusBar, isEmpty);
        }

        final driver = NoteDriver(tester);
        final caret = driver
            .caretRect(driver.value.selection.extent)
            .shift(driver.toGlobal(Offset.zero));
        final view = tester.getRect(noteField);
        final card = tester.getRect(find.byType(PagePane));
        final bar = tester.getRect(
          find.byKey(const ValueKey('phone-format-bar')),
        );
        final shown = 'note $view, caret $caret, bar $bar, card $card';
        expect(
          bar.bottom,
          lessThanOrEqualTo(phone.size.height - phone.keyboard),
          reason: shown,
        );
        expect(caret.bottom, lessThanOrEqualTo(bar.top), reason: shown);
        // The line being typed, and the two before it.
        expect(
          caret.top - 2 * driver.rowHeight,
          greaterThanOrEqualTo(view.top),
          reason: shown,
        );
        // The editor gives its top padding to the lines.
        expect(
          view.top - card.top,
          lessThan(EditorMetrics.phonePadding.top),
          reason: shown,
        );

        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        if (platform == TargetPlatform.android) {
          expect(statusBar, ['hide', 'show']);
          tester.view.padding = phone.padding;
          await tester.pumpAndSettle();
        }
        expect(find.byType(PageToolbar), findsOneWidget);
        expect(tester.getTopLeft(find.byType(PagePane)).dy, phone.padding.top);
      });
    }

    testWidgets('gives the status bar back when the phone turns upright', (
      tester,
    ) async {
      await typeOnAndroid(tester);

      tester.view.physicalSize = android.size.flipped;
      await tester.pumpAndSettle();
      expect(statusBar, ['hide', 'show']);
    });

    testWidgets('gives the status bar back when the caret leaves the note', (
      tester,
    ) async {
      await typeOnAndroid(tester);

      // The keyboard stays up, as it does for a field the caret moves to.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(tester.view.viewInsets.bottom, android.keyboard);
      expect(statusBar, ['hide', 'show']);
    });

    testWidgets('gives the status bar back while the app is away', (
      tester,
    ) async {
      await typeOnAndroid(tester);

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      expect(statusBar, ['hide', 'show']);

      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      // Back in the same note, still on its side with the keyboard up.
      expect(statusBar, ['hide', 'show', 'hide']);

      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(statusBar, ['hide', 'show', 'hide', 'show']);
      // Resuming asked the platform for a launch intent, which waits up to
      // 400 ms for its answer; the page no longer animates for that long.
      await tester.pump(const Duration(milliseconds: 400));
    });

    final tablets = {
      TargetPlatform.android: (
        size: const Size(1280, 800),
        padding: const FakeViewPadding(top: 24, bottom: 48),
        keyboard: 340.0,
      ),
      TargetPlatform.iOS: (
        size: const Size(1194, 834),
        padding: const FakeViewPadding(top: 24, bottom: 20),
        keyboard: 398.0,
      ),
    };
    for (final MapEntry(key: platform, value: tablet) in tablets.entries) {
      testWidgets('a tablet keeps its page toolbar and status bar with the '
          'keyboard up, on ${platform.name}', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        tester.view.padding = tablet.padding;
        addTearDown(tester.view.reset);
        await pumpApp(tester, size: tablet.size, sidebarVisible: false);

        await typeAtTheEnd(tester, tablet.keyboard);

        expect(tester.testTextInput.isVisible, isTrue);
        expect(find.byType(PageToolbar), findsOneWidget);
        expect(tester.getTopLeft(find.byType(PagePane)).dy, tablet.padding.top);
        expect(statusBar, isEmpty);
      });
    }

    testWidgets('keeps the rail clear of the camera cutout on either side', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      addTearDown(tester.view.reset);
      const size = Size(923, 411);
      const cutout = 53.0;
      tester.view.padding = const FakeViewPadding(top: 53);
      await pumpApp(tester, size: size, sidebarVisible: false);
      final width = tester
          .getSize(find.byKey(const ValueKey('rail-notes')))
          .width;

      for (final left in [true, false]) {
        tester.view.padding = FakeViewPadding(
          top: 53,
          left: left ? cutout : 0,
          right: left ? 0 : cutout,
        );
        await tester.pumpAndSettle();
        final side = left ? 'left' : 'right';
        final item = tester.getRect(find.byKey(const ValueKey('rail-notes')));
        expect(item.width, width, reason: 'cutout on the $side');
        expect(
          item.left,
          greaterThanOrEqualTo(left ? cutout : 0),
          reason: 'cutout on the $side',
        );
        expect(
          tester.getRect(find.byType(PagePane)).right,
          lessThanOrEqualTo(size.width - (left ? 0 : cutout)),
          reason: 'cutout on the $side',
        );
      }
    });
  });

  group('themes', () {
    CalcPalette palette(WidgetTester tester) => Theme.of(
      tester.element(find.byType(HomePage)),
    ).extension<CalcPalette>()!;

    Brightness side(WidgetTester tester) =>
        Theme.of(tester.element(find.byType(HomePage))).brightness;

    Future<void> reveal(WidgetTester tester, String key) async {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    testWidgets('a theme picked in Settings dresses the window at once and '
        'is there on the next launch', (tester) async {
      await pumpApp(tester);
      await openSettings(tester);
      await reveal(tester, 'theme-graphite');
      await tester.tap(find.byKey(const ValueKey('theme-graphite')));
      await tester.pumpAndSettle();

      expect(prefs.theme, AppTheme.graphite);
      expect(
        palette(tester).editorBackground,
        KapyTheme.palette(AppTheme.graphite, side(tester)).editorBackground,
      );
      expect((LayoutPrefs(store)..load()).theme, AppTheme.graphite);
    });

    testWidgets('Increase contrast follows the system until it is switched '
        'by hand', (tester) async {
      await pumpApp(tester);
      expect(palette(tester).increasedContrast, isFalse);

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(highContrast: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpAndSettle();
      expect(palette(tester).increasedContrast, isTrue);
      expect(prefs.increaseContrast, isNull, reason: 'still following');

      await openSettings(tester);
      await reveal(tester, 'increase-contrast-setting');
      final row = find.byKey(const ValueKey('increase-contrast-setting'));
      bool shown() => tester
          .widget<SettingsSwitch>(
            find.descendant(of: row, matching: find.byType(SettingsSwitch)),
          )
          .value;
      expect(shown(), isTrue);

      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(shown(), isFalse);
      expect(prefs.increaseContrast, isFalse);
      expect(
        palette(tester).increasedContrast,
        isFalse,
        reason: 'the person can still turn it off',
      );
    });

    testWidgets('At night takes over at 22:00 and lets go at 06:00', (
      tester,
    ) async {
      var clock = DateTime(2026, 11, 19, 21, 59);
      notes = NotesStore(store, now: () => clock);
      await pumpApp(tester);
      prefs.nightTheme = const NightTheme(enabled: true);
      await tester.pumpAndSettle();
      expect(side(tester), Brightness.light);
      expect(
        palette(tester).editorBackground,
        KapyTheme.lightPalette.editorBackground,
      );

      final lamplight = KapyTheme.palette(AppTheme.lamplight, Brightness.dark);
      clock = DateTime(2026, 11, 19, 22);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(side(tester), Brightness.dark);
      expect(palette(tester).editorBackground, lamplight.editorBackground);

      clock = DateTime(2026, 11, 20, 5, 59);
      await tester.pump(const Duration(hours: 7, minutes: 59));
      await tester.pumpAndSettle();
      expect(palette(tester).editorBackground, lamplight.editorBackground);

      clock = DateTime(2026, 11, 20, 6);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(side(tester), Brightness.light);
      expect(
        palette(tester).editorBackground,
        KapyTheme.lightPalette.editorBackground,
      );
    });

    testWidgets('At night catches up when the app resumes or the clock jumps', (
      tester,
    ) async {
      var clock = DateTime(2026, 11, 19, 21);
      notes = NotesStore(store, now: () => clock);
      await pumpApp(tester);
      prefs.nightTheme = const NightTheme(enabled: true);
      await tester.pumpAndSettle();
      expect(side(tester), Brightness.light);

      clock = DateTime(2026, 11, 19, 23, 30);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(
        side(tester),
        Brightness.dark,
        reason: 'a phone that slept through 22:00 resumes at 23:30',
      );

      clock = DateTime(2026, 11, 20, 6);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(
        side(tester),
        Brightness.light,
        reason:
            'the clock reached 06:00 while the timers counted only minutes: '
            'a Mac waking from sleep, a clock or time zone change, or a '
            'spring-forward night',
      );
    });

    testWidgets('At night shows its theme and hours once it is on, and both '
        'can be changed', (tester) async {
      await pumpApp(tester);
      await openSettings(tester);
      await reveal(tester, 'night-theme-setting');
      expect(find.byKey(const ValueKey('night-theme-button')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('night-theme-setting')));
      await tester.pumpAndSettle();
      expect(prefs.nightTheme.enabled, isTrue);

      await reveal(tester, 'night-theme-button');
      await tester.tap(find.byKey(const ValueKey('night-theme-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('night-theme-midnight')));
      await tester.pumpAndSettle();
      expect(prefs.nightTheme.theme, AppTheme.midnight);

      await reveal(tester, 'night-from-button');
      await tester.tap(find.byKey(const ValueKey('night-from-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('night-hour-1380')));
      await tester.pumpAndSettle();
      expect(prefs.nightTheme.from, 23 * 60);
      expect(find.text('23:00'), findsOneWidget);
      expect((LayoutPrefs(store)..load()).nightTheme, prefs.nightTheme);
    });
  });

  group('a day of its own', () {
    Future<int> dotsOn(WidgetTester tester, DateTime day) =>
        notesMarked(tester, day);
    final blankRow = find.descendant(
      of: find.byType(Sidebar),
      matching: find.text(Note.untitled),
    );

    Future<(NoteDayStore, DateTime, Set<String>)> open(
      WidgetTester tester,
    ) async {
      final days = NoteDayStore(store);
      await days.load();
      notes.create(body: 'Plan\nCall Ana');
      await pumpApp(tester, size: const Size(1600, 900), days: days);
      final now = notes.now();
      final later = DateTime(now.year, now.month, now.day + 2);
      final before = {for (final note in notes.allNotes) note.id};
      await pickDay(tester, later);
      await tester.tap(find.text('New note'));
      await tester.pumpAndSettle();
      return (days, later, before);
    }

    testWidgets('a tapped day left untouched writes no note and no day', (
      tester,
    ) async {
      final (days, later, before) = await open(tester);
      expect(days.noteIds, isEmpty, reason: 'nothing typed, so no day yet');
      expect(days.owed, isEmpty);
      final today = DateTime(later.year, later.month, later.day - 2);
      final todayDots = await dotsOn(tester, today);

      // The page is listed under its day, as every note started there is,
      // though nothing is written for it until it has words.
      expect(find.byType(NoteEditor), findsOneWidget);
      expect(blankRow, findsOneWidget);
      expect(await dotsOn(tester, today), todayDots);
      await pressShortcut(
        tester,
        shortcuts.bindingFor(ShortcutAction.closeTab)!,
      );

      expect({for (final note in notes.allNotes) note.id}, before);
      expect(days.noteIds, isEmpty);
      expect(days.owed, isEmpty);
      expect(
        await dotsOn(tester, today),
        todayDots,
        reason: 'the page never had a dot',
      );
    });

    testWidgets('the first words make the note, on the day tapped', (
      tester,
    ) async {
      final (days, later, before) = await open(tester);
      final field = tester
          .widget<NoteField>(
            find.descendant(of: find.byType(NoteEditor), matching: noteField),
          )
          .controller;
      field.value = const TextEditingValue(
        text: 'Renewal notes\n',
        selection: TextSelection.collapsed(offset: 13),
      );
      await tester.pumpAndSettle();

      final made = [
        for (final note in notes.allNotes)
          if (!before.contains(note.id)) note,
      ];
      expect(made.single.title, 'Renewal notes');
      expect(days.dayOf(made.single.id), later);
      expect(days.owed.single.payload!['day'], {
        'v': dayKey(later),
        'at': isA<int>(),
      });
    });

    testWidgets('a day tapped while recording leaves the recorded note alone', (
      tester,
    ) async {
      final temp = Directory.systemTemp.createTempSync('kapy-days-');
      addTearDown(() => temp.deleteSync(recursive: true));
      notes = NotesStore(store, blobs: BlobStore(directory: temp));
      final first = notes.create(body: 'First note');
      final recorder = FakeVoiceRecorder(writesFile: false);
      final recording = VoiceRecordingController(
        recorder: recorder,
        tempDirectory: temp,
      );
      addTearDown(recording.dispose);
      final days = NoteDayStore(store);
      await days.load();
      await pumpApp(
        tester,
        size: const Size(1600, 900),
        recording: recording,
        days: days,
      );
      expect(await recording.start(noteId: first.id), isTrue);
      final tone = File('test/fixtures/tone_5s.m4a').readAsBytesSync();
      File(recorder.startedAt!).writeAsBytesSync(tone);
      await tester.pump();

      final now = notes.now();
      final later = DateTime(now.year, now.month, now.day + 2);
      // The recording lands in its note first, on the real clock, and only
      // then does the empty day's own page come up, whose New note opens the
      // new page.
      final day = await openDayMonth(tester, later);
      await tester.runAsync(() async {
        await tester.tap(day);
        final newNote = find.descendant(
          of: emptyPage,
          matching: find.text('New note'),
        );
        for (var wait = 0; wait < 100 && newNote.evaluate().isEmpty; wait++) {
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await tester.tap(newNote);
        for (var wait = 0; wait < 100 && notes.notes.length == 1; wait++) {
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();

      expect(days.dayOf(first.id), isNull, reason: 'the recorded note');
      expect(days.noteIds, isEmpty, reason: 'nothing typed on the new page');
      final made = notes.notes.singleWhere((note) => note.isEmpty);

      final field = tester
          .widget<NoteField>(
            find.descendant(of: find.byType(NoteEditor), matching: noteField),
          )
          .controller;
      field.value = const TextEditingValue(
        text: 'Renewal notes\n',
        selection: TextSelection.collapsed(offset: 13),
      );
      await tester.pumpAndSettle();
      expect(days.dayOf(made.id), later);
      expect(days.dayOf(first.id), isNull);
    });

    testWidgets("a phone keeps a note for a later day off Home's days, and "
        'the sidebar has no Upcoming', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final days = NoteDayStore(store);
      await days.load();
      final renewal = notes.create(body: 'Renewal notes\nRead the contract');
      notes.create(body: 'Standup\nShip it');
      final now = notes.now();
      days.setDay(renewal.id, DateTime(now.year, now.month, now.day + 2));
      await pumpApp(tester, size: const Size(390, 844), days: days);
      await showNotesList(tester);

      Finder listed(String title) =>
          find.descendant(of: find.byType(Sidebar), matching: find.text(title));
      expect(listed('Renewal notes'), findsNothing);
      expect(listed('Standup'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('sidebar-menu')));
      await tester.pumpAndSettle();
      expect(find.text('Upcoming'), findsNothing);
    });

    testWidgets("a phone's Drawings lists a drawing for a later day under "
        'Recent and counts it, as it does every drawing', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final days = NoteDayStore(store);
      await days.load();
      final folders = FolderStore(store);
      await folders.load();
      final shelf = notes.create(drawing: true);
      notes.updateDrawing(shelf.id, NoteDrawing.empty, title: 'Shelf plan');
      final deck = notes.create(drawing: true);
      notes.updateDrawing(deck.id, NoteDrawing.empty, title: 'Deck flow');
      final now = notes.now();
      days.setDay(shelf.id, DateTime(now.year, now.month, now.day + 2));
      await pumpApp(
        tester,
        size: const Size(390, 844),
        folders: folders,
        days: days,
      );
      await showNotesList(tester);
      await tester.tap(find.byKey(const ValueKey('sidebar-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sidebar-place-drawings')));
      await tester.pumpAndSettle();

      Finder listed(String title) =>
          find.descendant(of: find.byType(Sidebar), matching: find.text(title));
      expect(listed('Shelf plan'), findsOneWidget);
      expect(listed('Deck flow'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PhoneListTitle),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('⋮ gives the open note another day, and Remove day takes it '
        'off', (tester) async {
      final days = NoteDayStore(store);
      await days.load();
      final plan = notes.create(body: 'Plan\nCall Ana');
      await pumpApp(tester, size: const Size(1600, 900), days: days);
      final now = notes.now();
      final later = DateTime(now.year, now.month, now.day + 2);
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.byKey(const ValueKey('page-more')));
      await tap(find.byKey(const ValueKey('page-more-day')));
      expect(tester.takeException(), isNull);
      if (later.month != now.month) {
        await tap(find.byTooltip('Next month'));
      }
      await tap(
        find.byKey(
          ValueKey('day-month-${later.year}-${later.month}-${later.day}'),
        ),
      );
      expect(days.dayOf(plan.id), later);
      final line = find.byKey(const ValueKey('note-edited'));
      String day(DateTime shown) => SidebarTimestamp.shortDay(shown, now: now);
      expect(tester.widget<Text>(line).data, startsWith('${day(later)} · '));

      await tap(find.byKey(const ValueKey('page-more')));
      await tap(find.byKey(const ValueKey('page-more-undate')));
      expect(days.dayOf(plan.id), isNull);
      expect(tester.widget<Text>(line).data, startsWith('${day(now)} · '));
    });

    testWidgets("a note for a later day stays off the desktop list's days, "
        "with no Upcoming, and out of the window's count until its day, "
        'pinned too, though the pin shows it under Pinned', (tester) async {
      final days = NoteDayStore(store);
      await days.load();
      final renewal = notes.create(body: 'Renewal notes\nRead the contract');
      notes.create(body: 'Standup\nShip it');
      await pumpApp(tester, size: const Size(1600, 900), days: days);
      int count() =>
          tester.widget<SidebarWindowBar>(find.byType(SidebarWindowBar)).count;
      final before = count();

      final now = notes.now();
      days.setDay(renewal.id, DateTime(now.year, now.month, now.day + 2));
      await tester.pumpAndSettle();
      final list = find.byType(Sidebar);
      expect(
        find.byKey(const ValueKey('sidebar-group-Upcoming')),
        findsNothing,
      );
      expect(
        find.descendant(of: list, matching: find.text('Renewal notes')),
        findsNothing,
      );
      expect(
        find.descendant(of: list, matching: find.text('Standup')),
        findsOneWidget,
      );
      expect(count(), before - 1, reason: 'the count is what the list shows');

      // Pinned, its tile shows it over the list, still out of the days.
      notes.togglePinned(renewal.id);
      await tester.pumpAndSettle();
      final tile = find.widgetWithText(NotePinTile, 'Renewal notes');
      expect(tile, findsOneWidget);
      expect(
        find.descendant(of: list, matching: find.text('Renewal notes')),
        findsOneWidget,
        reason: 'only its tile',
      );
      expect(count(), before - 1);

      notes.togglePinned(renewal.id);
      days.setDay(renewal.id, DateTime(now.year, now.month, now.day));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: list, matching: find.text('Renewal notes')),
        findsOneWidget,
      );
      expect(count(), before);
    });

    testWidgets("a drawing for a later day stays off the desktop's Drawings "
        'and out of its count until its day, though pinned it stays and '
        'counts, and A to Z lists and counts it', (tester) async {
      final days = NoteDayStore(store);
      await days.load();
      final shelf = notes.create(drawing: true);
      notes.updateDrawing(shelf.id, NoteDrawing.empty, title: 'Shelf plan');
      final deck = notes.create(drawing: true);
      notes.updateDrawing(deck.id, NoteDrawing.empty, title: 'Deck flow');
      await pumpApp(tester, size: const Size(1600, 900), days: days);
      await tester.tap(find.byKey(const ValueKey('rail-drawings')));
      await tester.pumpAndSettle();
      int count() =>
          tester.widget<SidebarWindowBar>(find.byType(SidebarWindowBar)).count;
      Finder listed(String title) =>
          find.descendant(of: find.byType(Sidebar), matching: find.text(title));
      expect(count(), 2);

      final now = notes.now();
      days.setDay(shelf.id, DateTime(now.year, now.month, now.day + 2));
      await tester.pumpAndSettle();
      expect(listed('Shelf plan'), findsNothing);
      expect(listed('Deck flow'), findsOneWidget);
      expect(count(), 1, reason: 'the count is what the list shows');

      prefs.notesGrouping = NotesGrouping.aToZ;
      await tester.pumpAndSettle();
      expect(listed('Shelf plan'), findsOneWidget);
      expect(count(), 2);

      prefs.notesGrouping = NotesGrouping.byDate;
      notes.togglePinned(shelf.id);
      await tester.pumpAndSettle();
      expect(listed('Shelf plan'), findsOneWidget);
      expect(count(), 2);

      notes.togglePinned(shelf.id);
      days.setDay(shelf.id, DateTime(now.year, now.month, now.day));
      await tester.pumpAndSettle();
      expect(listed('Shelf plan'), findsOneWidget);
      expect(count(), 2);
    });

    testWidgets('Archived Notes lists and counts an archived note for a '
        'later day, as it does every note in it', (tester) async {
      final days = NoteDayStore(store);
      await days.load();
      final renewal = notes.create(body: 'Renewal notes\nRead the contract');
      notes.create(body: 'Standup\nShip it');
      final now = notes.now();
      days.setDay(renewal.id, DateTime(now.year, now.month, now.day + 2));
      notes.archive(renewal.id);
      await pumpApp(tester, size: const Size(1600, 900), days: days);
      await showInFilter(tester, NotesShow.archive);
      expect(
        find.descendant(
          of: find.byType(Sidebar),
          matching: find.text('Renewal notes'),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<SidebarWindowBar>(find.byType(SidebarWindowBar)).count,
        1,
      );
    });

    testWidgets("a pinned note for a later day shows on the Pinned page, "
        'naming its day', (tester) async {
      final days = NoteDayStore(store);
      await days.load();
      final renewal = notes.create(body: 'Renewal notes\nRead the contract');
      notes.togglePinned(renewal.id);
      final now = notes.now();
      final later = DateTime(now.year, now.month, now.day + 2);
      days.setDay(renewal.id, later);
      await pumpApp(tester, size: const Size(1600, 900), days: days);
      for (var i = 0; i < 6; i++) {
        notes.togglePinned(notes.create(body: 'Pinned $i').id);
      }
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sidebar-view-all-pinned')));
      await tester.pumpAndSettle();
      final row = find.widgetWithText(NoteRow, 'Renewal notes');
      expect(row, findsOneWidget);
      expect(
        find.descendant(
          of: row,
          matching: find.text(SidebarTimestamp.weekdayAndDay(later)),
        ),
        findsOneWidget,
      );
    });

    testWidgets('grouped by tag, a later day\'s note keeps its place under '
        'its tag, and a tag named Upcoming is only a tag', (tester) async {
      final days = NoteDayStore(store);
      await days.load();
      final tags = TagStore(store);
      await tags.load();
      final renewal = notes.create(body: 'Renewal notes\nRead the contract');
      final standup = notes.create(body: 'Standup\nShip it');
      final now = notes.now();
      days.setDay(renewal.id, DateTime(now.year, now.month, now.day + 2));
      tags.addTag(standup.id, tags.create('Upcoming')!.id);
      await pumpApp(
        tester,
        size: const Size(1600, 900),
        days: days,
        tags: tags,
      );

      final list = find.byType(Sidebar);
      final upcoming = find.byKey(const ValueKey('sidebar-group-Upcoming'));
      expect(upcoming, findsNothing);
      expect(
        find.descendant(of: list, matching: find.text('Renewal notes')),
        findsNothing,
      );

      await tester.tap(find.byKey(const ValueKey('notes-view')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notes-grouping-byTag')));
      await tester.pumpAndSettle();
      expect(tester.widget<NotesGroupHeading>(upcoming).label, 'Upcoming');
      expect(
        find.descendant(of: list, matching: find.text('Standup')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: list, matching: find.text('Renewal notes')),
        findsOneWidget,
        reason: 'under No tag',
      );
    });
  });
  group('phone levels are pages (KAP-306)', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    final homeTitle = find.byKey(const ValueKey('home-title-notes'));
    late Folder work;
    late Folder inner;
    late FolderStore notebooks;

    // Each level opened over its tab's own page, with what shows the level
    // and what shows the page under it.
    final levels = <String, Future<(Finder, Finder)> Function(WidgetTester)>{
      'Pinned': (tester) async {
        await viewAllPinned(tester);
        return (find.byKey(const ValueKey('pinned-page')), homeTitle);
      },
      // A notebook from its pinned card on Notes is one level in; one from
      // the sidebar takes Notes' place instead (KAP-1046).
      'a folder': (tester) async {
        notebooks.setPinned(work.id, pinned: true);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('pinned-notebook-${work.id}')));
        await tester.pumpAndSettle();
        return (find.byKey(ValueKey('phone-folder-${work.id}')), homeTitle);
      },
      'Archive': (tester) async {
        await showInFilter(tester, NotesShow.archive);
        return (find.widgetWithText(NoteRow, 'Done with'), homeTitle);
      },
      // A notebook opened in a notebook goes back to that notebook, through
      // the trail, on the same level.
      'a folder in a folder': (tester) async {
        notebooks.setPinned(work.id, pinned: true);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('pinned-notebook-${work.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('page-notebook-${inner.id}')));
        await tester.pumpAndSettle();
        return (
          find.byKey(ValueKey('phone-folder-${inner.id}')),
          find.byKey(ValueKey('phone-folder-${work.id}')),
        );
      },
    };

    // A row on each level, which an edge swipe starts over.
    const rows = {
      'Pinned': 'Lisbon trip',
      'a folder': 'Acme brief',
      'Archive': 'Done with',
      'a folder in a folder': 'Deep plan',
    };

    Future<(Finder, Finder)> open(WidgetTester tester, String level) async {
      await notes.load();
      final trip = notes.create(body: 'Lisbon trip\nFour days in May');
      notes.togglePinned(trip.id);
      final reading = notes.create(body: 'Reading list\nThe Overstory');
      notes.togglePinned(reading.id);
      notes.create(body: 'Kept\nStill here');
      final done = notes.create(body: 'Done with\nFiled');
      notes.archive(done.id);
      final brief = notes.create(body: 'Acme brief\nScope and dates');
      final deep = notes.create(body: 'Deep plan\nInside');
      final folders = FolderStore(store);
      await folders.load();
      work = folders.create('Work')!;
      inner = folders.create('Inner', parentId: work.id)!;
      folders.file([brief.id], work.id);
      folders.file([deep.id], inner.id);
      notebooks = folders;
      await pumpApp(tester, size: const Size(393, 852), folders: folders);
      await showNotesList(tester);
      final (shown, under) = await levels[level]!(tester);
      expect(shown, findsOneWidget);
      expect(under, findsNothing);
      return (shown, under);
    }

    // A slow drag from the left edge, [by] past where it starts to move.
    Future<TestGesture> drag(WidgetTester tester, double by) async {
      final gesture = await tester.startGesture(const Offset(5, 400));
      await gesture.moveBy(
        const Offset(20, 0),
        timeStamp: const Duration(milliseconds: 100),
      );
      await gesture.moveBy(
        Offset(by, 0),
        timeStamp: const Duration(milliseconds: 900),
      );
      await tester.pump();
      return gesture;
    }

    for (final level in ['Pinned', 'a folder', 'Archive']) {
      testWidgets('pull filters on $level', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        await open(tester, level);
        final row = find.byKey(const ValueKey('phone-filter-row'));
        final note = find.widgetWithText(NoteRow, rows[level]!);
        expect(row, findsNothing);
        await tester.drag(note, const Offset(0, 120));
        await tester.pumpAndSettle();
        expect(row, findsOneWidget);
        await tester.drag(note, const Offset(0, -120));
        await tester.pumpAndSettle();
        expect(row, findsNothing);
      });
    }

    testWidgets("Android's Back on Pinned lets the picks go first, then "
        'goes Home', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      final (shown, under) = await open(tester, 'Pinned');
      await tester.longPress(find.widgetWithText(NoteRow, 'Lisbon trip'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      final picked = find.text('1 selected');
      expect(picked, findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(picked, findsNothing);
      expect(shown, findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(shown, findsNothing);
      expect(under, findsOneWidget);
    });

    for (final level in levels.keys) {
      // A notebook in a notebook goes back through the trail, with no page
      // under it to show while the finger moves; its edge swipe short of a
      // quarter is the one below that stays.
      if (level != 'a folder in a folder') {
        testWidgets('on an iPhone, a part swipe from the left edge of $level '
            'follows the finger, and let go early it stays', (tester) async {
          final (shown, under) = await open(tester, level);
          final left = tester.getTopLeft(shown).dx;

          final gesture = await drag(tester, 100);
          expect(under, findsOneWidget, reason: 'the page under it shows');
          expect(tester.getTopLeft(shown).dx, greaterThan(left + 80));
          expect(tester.getTopLeft(shown).dx, lessThan(left + 125));

          await gesture.up(timeStamp: const Duration(milliseconds: 1700));
          await tester.pumpAndSettle();
          expect(shown, findsOneWidget);
          expect(under, findsNothing);
          expect(tester.getTopLeft(shown).dx, left);
        }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
      }

      testWidgets('on an iPhone, a whole swipe from the left edge takes '
          '$level back one level', (tester) async {
        final (shown, under) = await open(tester, level);
        final gesture = await drag(tester, 300);
        await gesture.up(timeStamp: const Duration(milliseconds: 1700));
        await tester.pumpAndSettle();
        expect(shown, findsNothing);
        expect(under, findsOneWidget);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

      // In from the very edge, where iOS's own back swipe starts, beside a
      // row: quick, slow past the middle, and slow short of a quarter.
      for (final (way, by, time, back) in const [
        ('a quick swipe', 200.0, 300, true),
        ('a slow swipe past the middle', 260.0, 2000, true),
        ('a slow swipe short of a quarter', 80.0, 2000, false),
      ]) {
        testWidgets('on an iPhone, $way from the very left edge of $level '
            '${back ? 'goes back one level' : 'stays'}', (tester) async {
          final (shown, under) = await open(tester, level);
          final row = find.widgetWithText(NoteRow, rows[level]!);
          await tester.timedDragFrom(
            Offset(2, tester.getCenter(row).dy),
            Offset(by, 0),
            Duration(milliseconds: time),
          );
          await tester.pumpAndSettle();
          expect(shown, back ? findsNothing : findsOneWidget);
          expect(under, back ? findsOneWidget : findsNothing);
        }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
      }

      testWidgets('on Android, a swipe in from the left edge over a row of '
          '$level goes back one level', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
        final (shown, under) = await open(tester, level);
        final row = find.widgetWithText(NoteRow, rows[level]!);
        await tester.timedDragFrom(
          Offset(2, tester.getCenter(row).dy),
          const Offset(200, 0),
          const Duration(milliseconds: 300),
        );
        await tester.pumpAndSettle();
        expect(shown, findsNothing);
        expect(under, findsOneWidget);
      });

      testWidgets("Android's Back takes $level back one level", (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
        final (shown, under) = await open(tester, level);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(shown, findsNothing);
        expect(under, findsOneWidget);
      });
    }
  });

  group('phone Back (KAP-305)', () {
    final popped = <String>[];
    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      popped.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'SystemNavigator.pop') popped.add(call.method);
            return null;
          });
    });
    tearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final homeTitle = find.byKey(const ValueKey('home-title-notes'));

    Future<void> pumpPhone(WidgetTester tester) async {
      await notes.load();
      notes.create(body: 'Kept\nStill here');
      final done = notes.create(body: 'Done with\nFiled');
      notes.archive(done.id);
      final secret = notes.create(body: 'Secret\nShh');
      notes.hide(secret.id);
      await pumpApp(
        tester,
        size: const Size(393, 852),
        hiddenNotesGate: _HiddenGate(),
      );
      await showNotesList(tester);
    }

    for (final show in [NotesShow.archive, NotesShow.hidden]) {
      testWidgets("Android's Back from ${show.name} goes Home and stays in "
          'the app', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
        await pumpPhone(tester);
        await showInFilter(tester, show);
        expect(homeTitle, findsNothing);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(popped, isEmpty);
        expect(homeTitle, findsOneWidget);
        expect(find.widgetWithText(NoteRow, 'Kept'), findsOneWidget);
      });

      testWidgets('on an iPhone, a swipe in from the left edge takes '
          '${show.name} back Home', (tester) async {
        await pumpPhone(tester);
        await showInFilter(tester, show);
        expect(homeTitle, findsNothing);

        await tester.dragFrom(const Offset(5, 400), const Offset(200, 0));
        await tester.pumpAndSettle();
        expect(homeTitle, findsOneWidget);
        expect(find.widgetWithText(NoteRow, 'Kept'), findsOneWidget);
      });
    }
    group('a note opened from Quick find or a task', () {
      // A phone finds through the ask bar's box, over a folder too.
      final menuField = find.byKey(const ValueKey('kapy-ask-field'));
      final askBar = find.byKey(const ValueKey('kapy-ask-bar'));
      final tasksPage = find.byType(TasksScreen);
      late Folder work;

      Future<void> pumpWithFolder(WidgetTester tester) async {
        final folders = FolderStore(store);
        await folders.load();
        await notes.load();
        final brief = notes.create(body: 'Acme brief\nScope and dates');
        notes.create(body: 'Groceries\nOat milk');
        work = folders.create('Work')!;
        folders.file([brief.id], work.id);
        await pumpApp(tester, size: const Size(393, 852), folders: folders);
        await showNotesList(tester);
        await tester.tap(find.byKey(const ValueKey('sidebar-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('sidebar-notebook-${work.id}')));
        await tester.pumpAndSettle();
      }

      Future<void> back(WidgetTester tester, {required bool swipe}) async {
        if (swipe) {
          await tester.dragFrom(const Offset(5, 400), const Offset(300, 0));
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pumpAndSettle();
      }

      for (final swipe in [false, true]) {
        final how = swipe ? "iPhone's edge swipe" : "Android's Back";
        final TestVariant<Object?> variant = swipe
            ? TargetPlatformVariant.only(TargetPlatform.iOS)
            : const DefaultTestVariant();
        testWidgets('$how from a note the ask box found over a folder goes '
            'back to the box with its words, then to the folder', (
          tester,
        ) async {
          if (!swipe) {
            AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
          }
          await pumpWithFolder(tester);
          await tester.tap(askBar);
          await tester.pumpAndSettle();
          await tester.enterText(menuField, 'Acme');
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('command-menu-row-Acme brief')),
          );
          await tester.pumpAndSettle();
          expect(find.byType(NoteEditor), findsOneWidget);

          await back(tester, swipe: swipe);
          expect(find.byType(NoteEditor), findsNothing);
          expect(menuField, findsOneWidget);
          expect(tester.widget<TextField>(menuField).controller!.text, 'Acme');
          expect(
            find.byKey(const ValueKey('command-menu-row-Groceries')),
            findsNothing,
          );

          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(menuField, findsNothing);
          expect(
            find.byKey(ValueKey('phone-folder-${work.id}')),
            findsOneWidget,
          );
          expect(popped, isEmpty);

          await tester.tap(askBar);
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(menuField).controller!.text, isEmpty);
        }, variant: variant);

        testWidgets("$how from a note a task's sheet opened goes back to "
            'Tasks', (tester) async {
          if (!swipe) {
            AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
          }
          await notes.load();
          notes.create(body: 'Lisbon trip\n☐ Renew the passport');
          await pumpApp(
            tester,
            size: const Size(393, 852),
            tasks: TaskLibrary(
              notes: notes,
              store: store,
              storage: MemoryDocStorage(),
            ),
          );
          await showNotesList(tester);
          await tester.tap(find.byKey(const ValueKey('bar-tasks')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Renew the passport'));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('task-note-row')));
          await tester.pumpAndSettle();
          expect(find.byType(NoteEditor), findsOneWidget);

          await back(tester, swipe: swipe);
          expect(find.byType(NoteEditor), findsNothing);
          expect(tasksPage.hitTestable(), findsOneWidget);
          expect(find.text('Renew the passport'), findsOneWidget);
        }, variant: variant);
      }
    });

    testWidgets("a half-typed task is still in Tasks' field when Tasks opens "
        'again', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      await notes.load();
      notes.create(body: 'Groceries\nOat milk');
      await pumpApp(
        tester,
        size: const Size(393, 852),
        tasks: TaskLibrary(
          notes: notes,
          store: store,
          storage: MemoryDocStorage(),
        ),
      );
      await showNotesList(tester);
      final tasksTitle = find.byKey(const ValueKey('bar-tasks'));
      final field = find.byKey(
        const ValueKey('tasks-add-field'),
        skipOffstage: false,
      );
      await tester.tap(tasksTitle);
      await tester.pumpAndSettle();
      // On Tasks a tap on the + adds a task, with no New menu first.
      await tester.tap(find.byKey(const ValueKey('phone-new')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone-new-task')), findsNothing);
      await tester.enterText(field, 'Buy sta');
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(TasksScreen), findsNothing);
      expect(popped, isEmpty);

      await tester.tap(tasksTitle);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'Buy sta');
    });
    testWidgets("the phone's add field goes away with the keyboard", (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      await notes.load();
      notes.create(body: 'Groceries\nOat milk');
      await pumpApp(
        tester,
        size: const Size(393, 852),
        tasks: TaskLibrary(
          notes: notes,
          store: store,
          storage: MemoryDocStorage(),
        ),
      );
      await showNotesList(tester);
      final field = find.byKey(
        const ValueKey('tasks-add-field'),
        skipOffstage: false,
      );
      await tester.tap(find.byKey(const ValueKey('bar-tasks')));
      await tester.pumpAndSettle();
      // A hold on the + still opens New on Tasks.
      await tester.longPress(find.byKey(const ValueKey('phone-new')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone-new-task')));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(field.hitTestable(), findsOneWidget);

      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
      expect(field.hitTestable(), findsNothing);
    });
    testWidgets("Android's Back closes a note's slash menu before the page", (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      await notes.load();
      notes.create(body: 'Phone budget\n6 * 7');
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);
      await tester.tap(find.widgetWithText(NoteRow, 'Phone budget'));
      await tester.pumpAndSettle();
      final field = openNoteField(tester);
      field.focusNode.requestFocus();
      await tester.pump();
      field.controller.selection = const TextSelection.collapsed(offset: 18);
      await tester.pump();
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'Phone budget\n6 * 7\n/',
          selection: TextSelection.collapsed(offset: 20),
        ),
      );
      await tester.pump();
      await tester.pump();
      final menu = find.byKey(const ValueKey('slash-command-menu'));
      expect(menu, findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(find.byType(NoteEditor), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsNothing);
      expect(popped, isEmpty);
    });
    testWidgets("on an iPhone, the keyboard goes as the page's back swipe "
        'starts', (tester) async {
      await notes.load();
      notes.create(body: 'Phone budget\n6 * 7');
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);
      await tester.tap(find.widgetWithText(NoteRow, 'Phone budget'));
      await tester.pumpAndSettle();
      final field = openNoteField(tester);
      field.focusNode.requestFocus();
      await tester.pump();
      expect(field.focusNode.hasFocus, isTrue);

      final swipe = await tester.startGesture(const Offset(5, 400));
      await swipe.moveBy(const Offset(40, 0));
      await tester.pump();
      await swipe.moveBy(const Offset(40, 0));
      await tester.pump();
      expect(field.focusNode.hasFocus, isFalse);
      await swipe.moveBy(const Offset(220, 0));
      await swipe.up();
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    testWidgets("Android's Back on Home clears a tag first, and only then "
        'leaves the app', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      final tags = TagStore(store);
      await notes.load();
      final trip = notes.create(body: 'Lisbon trip\nFour days in May');
      notes.create(body: 'Groceries\nOat milk, lemons');
      final travel = tags.create('Travel')!;
      tags.addTag(trip.id, travel.id);
      await pumpApp(tester, size: const Size(393, 852), tags: tags);
      await showNotesList(tester);
      await openPhoneFilters(tester);
      await tester.tap(find.byKey(ValueKey('phone-tag-${travel.id}')));
      await tester.pumpAndSettle();
      await putPhoneFiltersAway(tester);
      final dot = phoneFilteredChip;
      expect(dot, findsOneWidget);
      expect(find.widgetWithText(NoteRow, 'Groceries'), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(popped, isEmpty);
      expect(dot, findsNothing);
      expect(find.widgetWithText(NoteRow, 'Groceries'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(popped, ['SystemNavigator.pop']);
    });

    testWidgets('on an iPhone, plain Home keeps no back zone at its left '
        'edge, even with a tag chosen', (tester) async {
      final tags = TagStore(store);
      await notes.load();
      final trip = notes.create(body: 'Lisbon trip\nFour days in May');
      final travel = tags.create('Travel')!;
      tags.addTag(trip.id, travel.id);
      await pumpApp(tester, size: const Size(393, 852), tags: tags);
      await showNotesList(tester);
      await openPhoneFilters(tester);
      await tester.tap(find.byKey(ValueKey('phone-tag-${travel.id}')));
      await tester.pumpAndSettle();
      await putPhoneFiltersAway(tester);
      final row = find.widgetWithText(NoteRow, 'Lisbon trip');
      await tester.dragFrom(
        Offset(5, tester.getCenter(row).dy),
        const Offset(200, 0),
      );
      await tester.pumpAndSettle();
      expect(phoneFilteredChip, findsOneWidget);
      expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
    });

    testWidgets('on an iPhone, a row swipe from 24 pt in still opens its '
        'actions on Pinned, where the edge goes back', (tester) async {
      final trip = notes.create(body: 'Lisbon trip\nFour days in May');
      notes.create(body: 'Groceries\nOat milk, lemons');
      notes.togglePinned(trip.id);
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);
      await viewAllPinned(tester);
      final row = find.widgetWithText(NoteRow, 'Lisbon trip');
      await tester.dragFrom(
        Offset(24, tester.getCenter(row).dy),
        const Offset(-200, 0),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('swipe-pin-${trip.id}')), findsOneWidget);
      expect(find.byKey(const ValueKey('pinned-page')), findsOneWidget);
    });
    testWidgets("after a note the ask box found, the page's Back goes back "
        'to the box as the phone\'s back does, and the next one starts '
        'empty (KAP-488)', (tester) async {
      await notes.load();
      notes.create(body: 'Groceries\nOat milk');
      notes.create(body: 'Lisbon trip\nFour days in May');
      await pumpApp(tester, size: const Size(393, 852));
      await showNotesList(tester);
      // The ask bar's box finds on a phone now (KAP-1000).
      final menuField = find.byKey(const ValueKey('kapy-ask-field'));
      final bar = find.byKey(const ValueKey('kapy-ask-bar'));
      await tester.tap(bar);
      await tester.pumpAndSettle();
      await tester.enterText(menuField, 'Groc');
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('command-menu-row-Groceries')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsNothing);
      expect(menuField, findsOneWidget);
      expect(tester.widget<TextField>(menuField).controller!.text, 'Groc');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(menuField, findsNothing);

      await tester.tap(bar);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(menuField).controller!.text, isEmpty);
    });
  });

  testWidgets('"/voice" typed over a new note\'s title gives the title back, '
      'so a discarded recording leaves no blank page', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final temp = Directory.systemTemp.createTempSync('kapy-slash-voice-');
    addTearDown(() => temp.deleteSync(recursive: true));
    notes = NotesStore(store, blobs: BlobStore(directory: temp));
    notes.create(body: 'Groceries');
    final recording = VoiceRecordingController(
      recorder: FakeVoiceRecorder(writesFile: false),
      tempDirectory: temp,
    );
    addTearDown(recording.dispose);
    await pumpApp(tester, recording: recording);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(listNewKey()));
    await tester.pumpAndSettle();
    final note = notes.allNotes.singleWhere((note) => note.isEmpty);
    expect(openNoteField(tester).controller.text, Note.blankBody);

    // Typed into the title a new note opens with selected, so "/" took its
    // place.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '/voice\n',
        selection: TextSelection.collapsed(offset: 6),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('slash-command-menu')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    for (var wait = 0; wait < 100 && !recording.isRecording; wait++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(recording.session?.noteId, note.id);
    expect(openNoteField(tester).controller.text, Note.blankBody);

    await tester.pump();
    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is CompactIconButton &&
            widget.tooltip == 'Discard recording',
      ),
    );
    for (var wait = 0; wait < 100 && recording.isRecording; wait++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();

    expect(recording.isRecording, isFalse);
    expect(openNoteField(tester).controller.text, Note.blankBody);
    expect(notes.byId(note.id)?.body, Note.blankBody);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  group('a phone recording away from the app (KAP-308)', () {
    late Directory temp;
    late FakeVoiceRecorder recorder;
    late FakeRecordingControls controls;
    late VoiceRecordingController recording;
    final tone = File('test/fixtures/tone_5s.m4a').readAsBytesSync();

    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      stubLaunchIntent(null);
      temp = Directory.systemTemp.createTempSync('kapy-away-');
      notes = NotesStore(store, blobs: BlobStore(directory: temp));
      recorder = FakeVoiceRecorder(writesFile: false);
      controls = FakeRecordingControls();
      recording = VoiceRecordingController(
        recorder: recorder,
        tempDirectory: temp,
        controls: controls,
      );
    });

    tearDown(() {
      recording.dispose();
      AppPlatform.debugTargetPlatformOverride = null;
      stubLaunchIntent(null, respond: false);
      temp.deleteSync(recursive: true);
    });

    /// Starts recording into [note], with the recorder's file written here:
    /// its own write is real file work the test's fake clock never finishes.
    Future<void> record(WidgetTester tester, Note note) async {
      expect(await recording.start(noteId: note.id), isTrue);
      File(recorder.startedAt!).writeAsBytesSync(tone);
      await tester.pump();
    }

    void leave(WidgetTester tester) {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    void comeBack(WidgetTester tester) {
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    Iterable<NoteVoiceRef> voiceIn(Note note) =>
        notes.byId(note.id)!.attachments.whereType<NoteVoiceRef>();

    /// Delivery is real file work too, so the real clock is let run, and the
    /// test's clock is pumped for what each piece of that work comes back to.
    Future<void> delivered(WidgetTester tester, Note note) async {
      for (var wait = 0; wait < 100 && voiceIn(note).isEmpty; wait++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

    /// Ends a recording a test leaves going, so its clock is not left ticking.
    Future<void> discard(WidgetTester tester) async {
      unawaited(recording.cancel());
      await tester.pump();
    }

    testWidgets('carries on in the background, and ends when the app does', (
      tester,
    ) async {
      final note = notes.create(body: 'Standup');
      await pumpApp(tester, size: const Size(393, 852), recording: recording);
      await record(tester, note);

      leave(tester);
      await tester.pump(const Duration(minutes: 2));
      expect(recording.isRecording, isTrue);
      expect(recording.session!.elapsed, const Duration(minutes: 2));
      expect(recorder.stopped, isFalse);
      expect(controls.calls, ['show', 'prepare', 'show']);

      comeBack(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(recording.isRecording, isTrue);

      leave(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
      await delivered(tester, note);
      await tester.pump();
      expect(recorder.stopped, isTrue);
      expect(recording.isRecording, isFalse);
      expect(voiceIn(note), hasLength(1));
      expect(controls.calls.last, 'hide');
    });

    testWidgets('a desktop going to the background is left as it was', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final note = notes.create(body: 'Standup');
      await pumpApp(tester, recording: recording);
      await record(tester, note);

      leave(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
      await tester.pump(const Duration(seconds: 2));
      expect(recording.isRecording, isTrue);
      expect(recorder.stopped, isFalse);
      await discard(tester);
    });

    testWidgets('Stop on its notification puts it in its note', (tester) async {
      final note = notes.create(body: 'Standup');
      await pumpApp(tester, size: const Size(393, 852), recording: recording);
      await record(tester, note);
      leave(tester);
      await tester.pump(const Duration(seconds: 5));

      await tester.runAsync(() async {
        expect(await controls.press(RecordingCommand.stop), isTrue);
      });
      await tester.pump();
      expect(recording.isRecording, isFalse);
      expect(voiceIn(note), hasLength(1));
    });

    testWidgets('the thirty-minute cap still ends it in the background', (
      tester,
    ) async {
      final note = notes.create(body: 'Standup');
      await pumpApp(tester, size: const Size(393, 852), recording: recording);
      await record(tester, note);
      leave(tester);

      await tester.pump(VoiceRecordingController.maxDuration);
      expect(recording.session?.finishing ?? true, isTrue);
      await delivered(tester, note);
      await tester.pump();
      expect(recording.isRecording, isFalse);
      expect(voiceIn(note), hasLength(1));
    });

    testWidgets('a tap on its notification opens the note it is going into', (
      tester,
    ) async {
      final interview = notes.create(body: 'Interview\nwith Mira');
      notes.create(body: 'Groceries\nMilk');
      await pumpApp(tester, size: const Size(393, 852), recording: recording);
      await record(tester, interview);
      leave(tester);

      stubLaunchIntent('recording');
      comeBack(tester);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Interview\nwith Mira');
      expect(recording.isRecording, isTrue);
      await discard(tester);
    });

    testWidgets('a tap never opens a hidden note past its gate', (
      tester,
    ) async {
      final secret = notes.create(body: 'Secret\nShh');
      notes.hide(secret.id);
      notes.create(body: 'Groceries\nMilk');
      await pumpApp(
        tester,
        size: const Size(393, 852),
        recording: recording,
        hiddenNotesGate: _HiddenGate(),
      );
      await record(tester, secret);
      leave(tester);

      stubLaunchIntent('recording');
      comeBack(tester);
      await tester.pump();
      await tester.pumpAndSettle();
      // Back as it was, on the note that was open.
      expect(openNoteBody(tester), 'Groceries\nMilk');
      expect(recording.isRecording, isTrue);
      await discard(tester);
    });

    testWidgets('a tap on the notice that noise was removed opens its note', (
      tester,
    ) async {
      final interview = notes.create(body: 'Interview\nwith Mira');
      notes.create(body: 'Groceries\nMilk');
      await pumpApp(tester, size: const Size(393, 852), recording: recording);
      expect(openNoteBody(tester), isNot('Interview\nwith Mira'));
      leave(tester);

      stubLaunchIntent('noiseRemoved:${interview.id}');
      comeBack(tester);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Interview\nwith Mira');
    });
  });

  final phones = ValueVariant({TargetPlatform.iOS, TargetPlatform.android});
  testWidgets('phones name no desktop keys or clicks on any surface: the '
      "page, its slash menu and a task line's hint, Home, the ask box, the +, "
      'Folders, Tasks and a task, and Settings (KAP-115)', (tester) async {
    AppPlatform.debugTargetPlatformOverride = phones.currentValue;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final semantics = tester.ensureSemantics();
    final keys = RegExp(
      r'Ctrl|Cmd|Alt ?\+|Option ?\+|Shift ?\+|[⌘⌥⌃⇧↵]|\besc\b|[Cc]lick',
    );
    void expectNoKeys(String where) {
      final shown = [
        for (final tooltip in tester.widgetList<Tooltip>(find.byType(Tooltip)))
          tooltip.message ?? tooltip.richMessage?.toPlainText() ?? '',
        for (final text in tester.widgetList<Text>(find.byType(Text)))
          text.data ?? text.textSpan?.toPlainText() ?? '',
        for (final rich in tester.widgetList<RichText>(find.byType(RichText)))
          rich.text.toPlainText(),
      ];
      expect(shown.where(keys.hasMatch), isEmpty, reason: where);
      expect(
        find.semantics.byPredicate(
          (node) =>
              keys.hasMatch(node.label) ||
              keys.hasMatch(node.tooltip) ||
              keys.hasMatch(node.hint),
        ),
        findsNothing,
        reason: where,
      );
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tester.runAsync(TaskFolds.open);
    await notes.load();
    notes.create(body: 'Errands\n☐ Post the parcel\n☐ ');
    final folders = FolderStore(store);
    await folders.load();
    folders.create('Work');
    await pumpApp(
      tester,
      size: const Size(393, 852),
      folders: folders,
      tasks: TaskLibrary(
        notes: notes,
        store: store,
        storage: MemoryDocStorage(),
      ),
    );
    await tester.pumpAndSettle();

    // The page, typing on an empty task line, where a Mac offers details.
    final field = openNoteField(tester);
    field.focusNode.requestFocus();
    await tester.pump();
    final body = field.controller.text;
    field.controller.selection = TextSelection.collapsed(
      offset: body.indexOf('☐ ', body.indexOf('parcel')) + 2,
    );
    await tester.pumpAndSettle();
    expectNoKeys('the page');

    // The slash menu.
    final text = '${field.controller.text}\n/';
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('slash-command-menu')), findsOneWidget);
    expectNoKeys('the slash menu');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tap(find.byKey(const ValueKey('note-back')));
    expectNoKeys('Home');

    await tap(find.byKey(const ValueKey('kapy-ask-bar')));
    expect(find.byKey(const ValueKey('kapy-ask-field')), findsOneWidget);
    expectNoKeys('the ask box');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.longPress(find.byKey(const ValueKey('phone-new')));
    await tester.pumpAndSettle();
    expectNoKeys("the +'s menu");
    await tap(find.byKey(const ValueKey('phone-new-close')));

    await tap(find.byKey(const ValueKey('sidebar-menu')));
    expectNoKeys('the Notebooks sidebar');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tap(find.byKey(const ValueKey('bar-tasks')));
    expectNoKeys('Tasks');
    await tap(find.text('Post the parcel'));
    expect(find.byKey(const ValueKey('task-sheet')), findsOneWidget);
    expectNoKeys("a task's sheet");
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tap(find.byKey(const ValueKey('phone-account')).first);
    expectNoKeys('Settings');
    semantics.dispose();
  }, variant: phones);
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final (width, scale) in [(320.0, 1.0), (393.0, 1.3), (393.0, 2.0)]) {
      testWidgets(
        'on ${platform.name}, on a ${width.toInt()} pt phone at ${scale}x text, a long '
        "result such as a week wraps whole, and its line grows to hold it "
        '(KAP-143)',
        (tester) async {
          AppPlatform.debugTargetPlatformOverride = platform;
          addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await notes.load();
          notes.create(body: 'Sprint\nweek 44 2026\nNext');
          await pumpApp(tester, size: Size(width, 800));
          final chip = find.byType(ResultChip);
          final result = tester.widget<ResultChip>(chip).result.text;
          expect(result, 'Oct 26 – Nov 1, 2026');
          final words = find.descendant(of: chip, matching: find.text(result));
          final paragraph = tester.renderObject<RenderParagraph>(words);
          expect(paragraph.didExceedMaxLines, isFalse);
          expect(paragraph.debugHasOverflowShader, isFalse);
          expect(
            paragraph.getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: result.length),
            ),
            isNotEmpty,
          );
          RenderObject? week = tester.renderObject(chip);
          while (week is! RenderNoteLine) {
            week = week!.parent;
          }
          final rect = tester.getRect(words);
          final line = MatrixUtils.transformRect(
            week.getTransformTo(null),
            Offset.zero & week.size,
          );
          expect(rect.top, greaterThanOrEqualTo(line.top - 0.5));
          expect(rect.bottom, lessThanOrEqualTo(line.bottom + 0.5));
        },
      );
    }
  }

  // KAP-887: the mark on an amount the note can't read has nothing to copy,
  // so a click or a tap on it names the word it couldn't read instead.
  for (final (platform, size) in [
    (TargetPlatform.linux, const Size(1100, 760)),
    (TargetPlatform.iOS, const Size(393, 852)),
  ]) {
    testWidgets('on ${platform.name}, the ? on an amount it can\'t read copies '
        'nothing and names the word', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final copied = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await notes.load();
      notes.create(body: 'Costs\nblah thousand');
      await pumpApp(tester, size: size);
      final mark = find.widgetWithText(ResultChip, '?');
      expect(mark, findsOneWidget);
      await tester.tap(mark);
      await tester.pump();
      expect(copied, isEmpty);
      expect(find.text('Can’t read “blah” as a number'), findsOneWidget);
      expect(find.textContaining('Copied'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    });
  }

  // KAP-469: on the narrowest phone at twice the text size, the search on
  // Notes, a notebook, Drawings and Tasks says its whole placeholder: the
  // ask bar's words, each page's one search.
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('on ${platform.name}, on a 320 pt phone at 2× text, every '
        'search shows its whole placeholder', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await notes.load();
      notes.create(body: 'Trip\n- [ ] Book the train');
      final folders = FolderStore(store);
      await folders.load();
      final work = folders.create('Work')!;
      await pumpApp(
        tester,
        size: const Size(320, 568),
        folders: folders,
        tasks: TaskLibrary(
          notes: notes,
          store: store,
          storage: MemoryDocStorage(),
        ),
      );
      await showNotesList(tester);

      // Every page has the ask bar's words in place of a well (KAP-1000).
      void expectWhole(String page) {
        final box = find.byKey(const ValueKey('kapy-ask-bar'));
        expect(box, findsOneWidget, reason: page);
        expect(
          find.byKey(const ValueKey('sidebar-search-box')),
          findsNothing,
          reason: page,
        );
        final words = find.descendant(of: box, matching: find.byType(Text));
        final paragraph = tester.renderObject<RenderParagraph>(words.first);
        final text = paragraph.text.toPlainText();
        expect(text, isNotEmpty, reason: page);
        expect(paragraph.didExceedMaxLines, isFalse, reason: '$page: $text');
        expect(
          paragraph.getMaxIntrinsicWidth(double.infinity),
          lessThanOrEqualTo(paragraph.size.width + 0.5),
          reason: '$page: $text',
        );
        final rect = tester.getRect(words.first);
        expect(
          tester.getRect(box).inflate(0.5).contains(rect.bottomRight),
          isTrue,
          reason: '$page: $text',
        );
      }

      expectWhole('Notes');
      await tester.tap(find.byKey(const ValueKey('sidebar-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('sidebar-notebook-${work.id}')));
      await tester.pumpAndSettle();
      expectWhole('a notebook');
      await openPhoneDrawings(tester);
      expectWhole('Drawings');
      await tester.tap(find.byKey(const ValueKey('bar-notes')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bar-tasks')));
      await tester.pumpAndSettle();
      expectWhole('Tasks');
      expect(tester.takeException(), isNull);
    });
  }

  // KAP-453: the app hands its noise-off set to the clean-copy sweep, so a
  // sweep forgets the recordings no note has any more.
  testWidgets('a sweep forgets recordings set to play their original that no '
      'note has', (tester) async {
    final temp = Directory.systemTemp.createTempSync('kapy-noise-off');
    addTearDown(() => temp.deleteSync(recursive: true));
    notes = NotesStore(
      store,
      blobs: BlobStore(directory: Directory('${temp.path}/blobs')),
      cleanCopies: CleanCopies(directory: Directory('${temp.path}/clean')),
    );
    final kept = 'aa' * 32, gone = 'dd' * 32;
    store.data['voice.noiseOff.v1'] = [kept, gone];
    final note = notes.create();
    notes.updateDocument(
      note.id,
      '${NoteAttachmentRef.placeholder} Standup',
      const [],
      [
        NoteVoiceRef(
          offset: 0,
          hash: kept,
          key: Uint8List(32),
          bytes: 3,
          durationMs: 1000,
        ),
      ],
    );

    await pumpApp(tester);
    expect(store.data['voice.noiseOff.v1'], [kept, gone]);
    await tester.runAsync(notes.sweepBlobs);

    expect(store.data['voice.noiseOff.v1'], [kept]);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      'on ${platform.name}, on a 320 pt phone, a copied result that takes '
      "more rows than its line's writing keeps its words in place and its "
      'check inside the line (KAP-319)',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        // At 1x no result is longer than the column, so a larger text size
        // makes one wrap even on a row of its own, under its writing.
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final semantics = tester.ensureSemantics();
        await notes.load();
        notes.create(body: 'Trip\nweek 44 2026');
        await pumpApp(tester, size: const Size(320, 800));
        final chip = find.byType(ResultChip).last;
        final result = tester.widget<ResultChip>(chip).result.text;
        final words = find.descendant(of: chip, matching: find.text(result));
        expect(
          tester
              .renderObject<RenderParagraph>(words)
              .getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: result.length),
              )
              .map((box) => box.top)
              .toSet(),
          hasLength(greaterThan(1)),
        );
        RenderObject? y = tester.renderObject(chip);
        while (y is! RenderNoteLine) {
          y = y!.parent;
        }
        final line = y;
        Rect bounds() => MatrixUtils.transformRect(
          line.getTransformTo(null),
          Offset.zero & line.size,
        );
        void expectInside(Finder finder) {
          final rect = tester.getRect(finder);
          expect(rect.top, greaterThanOrEqualTo(bounds().top - 0.5));
          expect(rect.bottom, lessThanOrEqualTo(bounds().bottom + 0.5));
        }

        final copied = <String>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        int spoken() => find
            .bySemanticsLabel(RegExp(RegExp.escape(result)))
            .evaluate()
            .length;
        final spokenAtRest = spoken();
        expect(spokenAtRest, greaterThan(0));
        final before = bounds();
        final laidOut = tester.getRect(words);
        expectInside(words);
        await tester.tap(chip);
        await tester.pump();
        expect(copied, [tester.widget<ResultChip>(chip).result.copyText]);
        final check = find.descendant(
          of: chip,
          matching: findKapyIcon(KapyIcons.checkRounded),
        );
        expect(check, findsOneWidget);
        expect(bounds(), before);
        expect(tester.getRect(words), laidOut);
        expect(
          tester
              .widget<Opacity>(
                find.ancestor(of: words, matching: find.byType(Opacity)).first,
              )
              .opacity,
          0,
        );
        expect(spoken(), spokenAtRest);
        expect(tester.getRect(check).right, tester.getRect(words).right);
        expectInside(words);
        expectInside(check);
        await tester.pumpAndSettle(const Duration(seconds: 1));
        expect(check, findsNothing);
        semantics.dispose();
      },
    );
  }

  group('the Shift+Enter hint on an empty task line (KAP-312)', () {
    Future<NoteField> openEmptyTask(
      WidgetTester tester,
      TargetPlatform platform,
      Size size,
    ) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.runAsync(TaskFolds.open);
      await notes.load();
      notes.create(body: 'Errands\n- [ ] Post the parcel\n- [ ] ');
      await pumpApp(tester, size: size);
      await tester.pumpAndSettle();
      final field = openNoteField(tester);
      field.focusNode.requestFocus();
      await tester.pump();
      final body = field.controller.text;
      field.controller.selection = TextSelection.collapsed(
        offset: body.indexOf('- [ ] ', body.indexOf('parcel')) + 6,
      );
      await tester.pumpAndSettle();
      return field;
    }

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      testWidgets('on ${platform.name}, it shows on an empty task line, past '
          'its box, and goes once there are words', (tester) async {
        final field = await openEmptyTask(
          tester,
          platform,
          const Size(1100, 760),
        );
        final hint = find.text('Shift+Enter adds details');
        expect(hint, findsOneWidget);
        final caret = tester
            .state<NoteFieldState>(find.byType(NoteField))
            .caretRectAt(field.controller.selection.extent)!;
        expect(
          tester.getTopLeft(hint).dx,
          greaterThan(
            tester.getTopLeft(find.byType(NoteField)).dx + caret.right,
          ),
        );

        final body = field.controller.text;
        final at = field.controller.selection.extentOffset;
        field.controller.value = TextEditingValue(
          text: '${body.substring(0, at)}Buy stamps${body.substring(at)}',
          selection: TextSelection.collapsed(offset: at + 10),
        );
        await tester.pumpAndSettle();
        expect(hint, findsNothing);
      });
    }

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets('on a phone (${platform.name}), it never shows', (
        tester,
      ) async {
        await openEmptyTask(tester, platform, const Size(393, 852));
        expect(
          tester
              .widget<TaskDetailsChrome>(find.byType(TaskDetailsChrome))
              .showHint,
          isTrue,
          reason: 'the note offers the hint; only the keyboard rule hides it',
        );
        expect(find.text('Shift+Enter adds details'), findsNothing);
      });
    }
  });

  testWidgets(
    'on Linux a window left with a note open draws nothing more, its caret '
    'showing, 10 seconds after the last key',
    (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      // At noon: the five minutes it waits never reach midnight, when the
      // app rightly draws the new day.
      final today = DateTime.now();
      final noon = DateTime(today.year, today.month, today.day, 12);
      final started = tester.binding.clock.now();
      notes = NotesStore(
        store,
        now: () => noon.add(tester.binding.clock.now().difference(started)),
      );
      await notes.load();
      notes.create(body: 'Groceries');
      await pumpApp(tester);

      await tester.enterNote('Coffee: 12.40\nOats: 3.99\ntotal');
      final driver = NoteDriver(tester);
      expect(driver.state.layout.marks.caretColor, isNotNull);
      await tester.binding.delayed(const Duration(milliseconds: 500));
      expect(tester.binding.hasScheduledFrame, isTrue);

      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(driver.state.layout.marks.caretColor, isNotNull);
      await tester.binding.delayed(const Duration(minutes: 5));
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.binding.transientCallbackCount, 0);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  group('what was typed is written', () {
    late _WriteLog log;

    setUp(() {
      log = _WriteLog();
      store = log;
      notes = NotesStore(store);
      prefs = LayoutPrefs(store);
      rates = RatesRepository(store);
      shortcuts = ShortcutPrefs(store);
    });

    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    Future<void> typeThen(
      WidgetTester tester,
      String text,
      FutureOr<void> Function() ending,
      String reason,
    ) async {
      await tester.enterNote(text);
      expect(log.written, isNot(contains(text)), reason: reason);
      await ending();
      await tester.pump();
      expect(log.written, contains(text), reason: reason);
    }

    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.iOS,
      TargetPlatform.android,
    ]) {
      testWidgets('on ${platform.name}, as the app leaves the screen, closes '
          'or is asked to quit', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        stubLaunchIntent(null);
        addTearDown(() => stubLaunchIntent(null, respond: false));
        await notes.load();
        notes.create(body: 'Groceries');
        final phone =
            platform == TargetPlatform.iOS ||
            platform == TargetPlatform.android;
        await pumpApp(
          tester,
          size: phone ? const Size(420, 800) : const Size(1100, 760),
        );
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.detached,
        ]) {
          await typeThen(
            tester,
            'Typed before ${state.name}',
            () => tester.binding.handleAppLifecycleStateChanged(state),
            state.name,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
        }
        await typeThen(
          tester,
          'Typed before quitting',
          () => tester.binding.handleRequestAppExit(),
          'quit',
        );
      }, variant: TargetPlatformVariant.only(platform));
    }

    testWidgets('as another note is opened', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      await notes.load();
      notes.create(body: 'Groceries');
      notes.create(body: 'Standup');
      await pumpApp(tester);
      await typeThen(tester, 'Standup moved to 10', () async {
        await tester.tap(find.widgetWithText(NoteRow, 'Groceries'));
      }, 'switch');
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });
}

/// A store that keeps what its last write would have put on disk.
class _WriteLog extends MemoryStore {
  String written = '';

  @override
  Future<void> flush() async => written = jsonEncode(data);
}

/// Android 14's text scale, which grows large type less than small: the
/// steps AOSP's FontScaleConverterFactory takes from 8 to 100 sp.
class _AndroidScaler extends TextScaler {
  const _AndroidScaler(this.name, this.to);

  final String name;
  final List<double> to;
  static const _from = [8.0, 10.0, 12.0, 14.0, 18.0, 20.0, 24.0, 30.0, 100.0];

  @override
  double scale(double fontSize) {
    if (fontSize <= _from.first) return fontSize * to.first / _from.first;
    for (var i = 1; i < _from.length; i++) {
      if (fontSize <= _from[i]) {
        final t = (fontSize - _from[i - 1]) / (_from[i] - _from[i - 1]);
        return to[i - 1] + t * (to[i] - to[i - 1]);
      }
    }
    return fontSize * to.last / _from.last;
  }

  @override
  double get textScaleFactor => to.first / _from.first;

  @override
  bool operator ==(Object other) =>
      other is _AndroidScaler && other.name == name;

  @override
  int get hashCode => name.hashCode;
}

/// A photo library that stays in front until the test closes it.
class _HeldLibrary extends ImagePickerPlatform with MockPlatformInterfaceMixin {
  int opened = 0;
  final held = Completer<List<XFile>>();

  @override
  Future<List<XFile>> getMedia({required MediaOptions options}) {
    opened++;
    return held.future;
  }
}

class _UsageApi implements UsageCountApi {
  int calls = 0;
  bool fail = false;
  Completer<bool>? hold;

  @override
  Future<bool> send(Map<String, Object> count, {Future<void>? abort}) async {
    calls++;
    if (fail) throw Exception('offline');
    if (hold case final hold?) return hold.future;
    return true;
  }
}

/// The notes list's New: in its bar on a tablet, or on a computer at the
/// start of the window's row, where it is whether the list shows or not.
ValueKey<String> listNewKey() =>
    ValueKey(WindowChrome.rowAcross ? 'page-new' : 'sidebar-new-note');

/// What hides the notes list: the toggle in its bar on a tablet, or on a
/// computer the way to the list at the start of the window's row.
ValueKey<String> listHideKey() =>
    ValueKey(WindowChrome.rowAcross ? 'page-show-list' : 'sidebar-hide');

/// Where the page stands: right of the pane, which a row across the window
/// leaves under the page's own paint ([PageStart]).
Rect pageRect(WidgetTester tester) {
  final page = tester.getRect(find.byType(PagePane));
  final start = find.byType(PageStart);
  if (start.evaluate().isEmpty) return page;
  return Rect.fromLTRB(
    page.left + tester.widget<PageStart>(start.first).start,
    page.top,
    page.right,
    page.bottom,
  );
}

/// The device's own zone, as a test moves it: the zone its clock names, and
/// the offset the times shown beside notes are read at.
class _DeviceZonePrefs extends LayoutPrefs {
  _DeviceZonePrefs(super.store);

  String zone = 'UTC+00:00';
  Duration offset = Duration.zero;

  @override
  DateTime displayTime(DateTime instant) => instant.toUtc().add(offset);
}
