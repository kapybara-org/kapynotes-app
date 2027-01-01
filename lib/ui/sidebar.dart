import 'back_forward.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kMiddleMouseButton;
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, RenderSliverMultiBoxAdaptor;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/haptics.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../core/toast.dart';
import '../core/window_chrome.dart';
import '../calc/engine.dart';
import '../calendar/calendar_region.dart';
import '../data/folders.dart';
import '../data/layout_prefs.dart' show LayoutPrefs, NotesGrouping;
import '../data/note.dart';
import '../data/shortcut_prefs.dart';
import '../pages/note_pages.dart' show NotePages;
import '../sync/presence.dart';
import '../sync/safety.dart';
import '../sync/sharing.dart';
import '../sync/spaces.dart';
import '../sync/sync_api.dart' show SyncRefusedException;
import 'calendar/meeting_line.dart' show meetingMention;
import 'collaborator_colors.dart';
import 'compact_icon_button.dart';
import 'context_menu.dart';
import 'editor/note_footer.dart' show typingStatusText;
import 'editor_panes.dart';
import 'empty_state.dart';
import 'floating_glass.dart';
import 'folders_ui.dart';
import 'kapy_ai/kapy_call_inset.dart';
import 'join/joining_ui.dart' show joinedLine;
import 'member_avatars.dart';
import 'note_hover_preview.dart';
import 'note_menu.dart';
import 'note_picks.dart';
import 'note_row_swipe.dart';
import 'note_tabs.dart' show clickOpensTabBehind;
import '../recaps/recap_digest.dart';
import '../recaps/recap_period.dart';
import '../recaps/recap_timeline.dart';
import 'note_day_scope.dart';
import 'notes_grouping.dart';
import 'reminders/reminder_notices.dart' show ReminderIcons;
import 'reminders/reminder_time.dart' show atMinute, listWhen;
import 'notes_list.dart';
import 'shared_sign.dart';
import 'note_lift.dart';
import 'notebook_actions.dart' show NotebookNameField, phonePinsShown;
import 'notebook_cover.dart' show lookOf;
import 'notebooks_sidebar.dart' show NotebooksSidebar, SidebarMenuButton;
import 'phone_home_header.dart' show PhoneTitleBar;
import 'phone_note_filters.dart';
import 'recaps/recap_rail.dart';
import 'regular_width.dart';
import 'safety_dialogs.dart';
import 'sharing_sheet.dart';
import 'sidebar_days.dart';
import 'sidebar_timestamp.dart';
import 'tag_colours.dart';
import 'tag_ui.dart';
import 'tasks/task_marks.dart' show uiStyle;
import 'tonal_button.dart';
import 'window_drag_area.dart';

/// What putting a note away looks like, everywhere it is offered: the filing
/// box the spaces rail draws for the Archive.
///
/// A bare box once sent people looking for a delete that was not there, so
/// the box never stands alone: the rail names it Archive, the note menu says
/// Archive note, and the toast says where the note went. Destruction is
/// [deleteIcon], the crossed-out bin, the pairing mail clients use for the
/// same two ideas.
const KapyIconData archiveIcon = KapyIcons.archiveOutlined;

/// Taking a note out of the archive and back into the list.
///
/// Not `restore_from_trash`, which would have been the tidier pair: at the
/// 14pt the sidebar draws these at, a bin with an arrow in it and a bin with a
/// cross in it are the same shape, and the two sit side by side on every
/// archived row. An arrow turning back is legible at any size and cannot be
/// mistaken for a deletion.
const KapyIconData restoreIcon = KapyIcons.restoreRounded;

/// Gone for good, from here and from every device that syncs.
const KapyIconData deleteIcon = KapyIcons.deleteForeverOutlined;

/// Recently deleted, and the delete that moves a note there: the plain bin,
/// beside [deleteIcon]'s crossed-out one for the delete that can't be undone.
const KapyIconData trashIcon = KapyIcons.deleteOutlined;

/// The protected folder and the action that moves a note into it.
const KapyIconData hiddenIcon = KapyIcons.lockRounded;

/// Returns a note from Hidden Notes to the ordinary list.
const KapyIconData unhideIcon = KapyIcons.unlockRounded;

/// The two halves of a signed-in library.
///
/// A note belongs to whoever owns the space it is in. The person's own notes,
/// shared or not, are one list: sharing a note does not make it any less
/// theirs, so it stays where they left it and only gains the faces of the
/// people it is open to. The other list is everything shared, theirs and
/// other people's, grouped by who it is shared with.
enum SidebarTab { mine, shared }

/// Whether [tab] lists [note]. A note of the person's own that they share is
/// in both.
bool sidebarTabLists(SidebarTab tab, Note note, Sharing sharing) =>
    switch (tab) {
      SidebarTab.mine => sidebarTabOf(note, sharing) == SidebarTab.mine,
      SidebarTab.shared => note.isShared,
    };

/// The tab [note] belongs to, and is shown on when it is opened from
/// somewhere other than the list.
///
/// A shared note in a space this device has not heard the details of yet is
/// counted as somebody else's: the owner's own spaces are always known here,
/// since this device made them or was told about them when they were made.
SidebarTab sidebarTabOf(Note note, Sharing sharing) {
  if (!note.isShared) return SidebarTab.mine;
  final space = sharing.spaceOf(note);
  return space != null && space.ownerId == sharing.userId
      ? SidebarTab.mine
      : SidebarTab.shared;
}

/// The person's folders as the list beside the rail shows them: [shown]
/// puts a phone's folder tree in place of the notes, [open] and [onOpen]
/// are the folders open in the tree, and [inFront] and [onTab] are the
/// folder shown beside it and how a folder comes to show.
typedef SidebarFolders = ({
  FolderStore store,
  bool shown,
  Set<String> open,
  void Function(String folderId, bool open) onOpen,
  String? inFront,
  void Function(String folderId, {required bool behind})? onTab,

  /// What New folder, beside a phone's search field (M02), bumps to have
  /// the tree name a new folder at its top.
  ValueNotifier<int>? newFolder,
});

/// What can be done to many picked notes at once.
enum PickedAction {
  openTabs,
  pin,
  unpin,
  hide,
  unhide,
  archive,
  restore,
  putBack,
  delete,
  deleteNow,
}

KapyIconData _pickedIcon(PickedAction action) => switch (action) {
  PickedAction.openTabs => KapyIcons.openExternalRounded,
  PickedAction.pin => KapyIcons.pinOutlined,
  PickedAction.unpin => KapyIcons.pinOutlined,
  PickedAction.hide => hiddenIcon,
  PickedAction.unhide => unhideIcon,
  PickedAction.archive => archiveIcon,
  PickedAction.restore => restoreIcon,
  PickedAction.putBack => restoreIcon,
  PickedAction.delete => trashIcon,
  PickedAction.deleteNow => deleteIcon,
};

/// The note list, under the field that opens search.
class Sidebar extends StatelessWidget {
  const Sidebar({
    super.key,
    required this.notes,
    this.pinnedNoteIds = const {},
    this.lockedNoteIds = const {},
    required this.selectedId,
    this.width = LayoutPrefs.defaultSidebarWidth,
    this.textScaler = TextScaler.noScaling,
    required this.query,
    required this.displayTime,
    required this.onSearch,
    required this.onSelect,
    this.onClearQuery,
    this.onMoveSelect,
    this.onEnterSelected,
    this.onOpenToSide,
    this.openElsewhereIds = const {},
    this.ofPickedDay,
    this.openDay,
    this.changedElsewhere,
    this.pickedLater,
    this.revealId,
    this.onOpenInNewTab,
    this.onOpenSelectedInNewTab,
    this.tabbedIds = const {},
    this.onArchive,
    this.onRestore,
    this.onPutBack,
    this.onHide,
    this.onUnhide,
    this.onTogglePin,
    this.onShare,
    this.onSaveAsFile,
    this.sharing,
    this.pages,
    this.searchPlaceholder = 'Search',
    this.archiveShortcut,
    this.archiveMode = false,
    this.hiddenMode = false,
    this.trashMode = false,
    this.onDelete,
    this.asksBeforeDeleting = _alwaysAsks,
    this.onDeleteAll,
    this.picks,
    this.onPicked,
    this.collaborators = const {},
    this.onOpenPerson,
    this.onStartSharing,
    this.tab = SidebarTab.mine,
    this.onTabChanged,
    required this.windowBar,
    this.drawings = false,
    this.onNewDrawing,
    this.engine,
    this.now = DateTime.now,
    this.phone = false,
    this.phoneTiles,
    this.notice,
    this.folderBelow,
    this.filtersActive = false,
    this.controls,
    this.filterChip,
    this.waitingLine,
    this.searchField = true,
    this.pinnedOnly = false,
    this.onPinnedOnlyChanged,
    this.pinnedNotebooks = const [],
    this.notebookPins = const [],
    this.notebookCards = const [],
    this.liftsNotes = false,
    this.holdsToDrag = false,
    this.pinnedInDays = false,
    this.grouping = NotesGrouping.byDate,
    this.previews = false,
    this.ownDay,
    this.when = NotesWhen.anyTime,
    this.onWhenChanged,
    this.folders,
    this.fileTo,
    this.onAddNotes,
    this.timeline,
  });

  /// The notes to list, already narrowed to [tab] while the tabs are shown.
  final List<Note> notes;
  final Set<String> pinnedNoteIds;

  /// Notes the note limit holds read-only, marked so the reason is visible
  /// before one is opened.
  final Set<String> lockedNoteIds;
  final String? selectedId;

  /// The search the ⌘K menu carried into Archive, which the list is narrowed
  /// to; empty everywhere else.
  final String query;
  final DateTime Function(DateTime) displayTime;

  /// Opens the ⌘K menu, from a phone's field over the list.
  final VoidCallback onSearch;

  /// Drops [query]. Null leaves it without its ✕.
  final VoidCallback? onClearQuery;
  final ValueChanged<String> onSelect;

  /// Selects a row reached by sidebar arrow keys without committing its MRU
  /// position. Null uses [onSelect], as compact layouts do.
  final ValueChanged<String>? onMoveSelect;

  /// Hands the selected desktop note from the list to its editor. Null on
  /// layouts where choosing a row already leaves the sidebar.
  final VoidCallback? onEnterSelected;

  /// Puts a note in a pane beside the focused one, and is what lets rows be
  /// dragged onto the panes. Null in the compact and archive layouts, where
  /// there is only ever one note on screen.
  final ValueChanged<String>? onOpenToSide;

  /// Notes open in a pane other than the focused one. Their rows are ringed,
  /// so the list says what is already on screen before a click there would
  /// only move the focus to it.
  final Set<String> openElsewhereIds;

  /// Whether a note is on the day last picked in the page's week, whose rows
  /// are ringed together in their card. Asked only of the rows built.
  final bool Function(Note note)? ofPickedDay;

  /// The day whose notes are the page's tabs, whose date a desktop's list
  /// outlines, as it does a folded month or year holding it. Null where the
  /// page has no days.
  final DateTime? openDay;

  /// Whether a note changed on another device, or someone it is shared with
  /// changed it, since it was last open here: its row's time says so.
  final bool Function(String id)? changedElsewhere;

  /// A later day picked in the week, and its notes, which wait off the list
  /// until their day: shown under that day's heading over the list while the
  /// day stays picked.
  final ({DateTime day, List<Note> notes})? pickedLater;

  /// The note whose row scrolls into view as it comes to this, as a day
  /// picked in the week names the first of its notes.
  final String? revealId;

  /// Opens a note in a tab of its own behind the one in front: a middle click,
  /// ⌘↵ or Ctrl+Enter, or the menu. Null in the compact and archive layouts,
  /// which have no tabs.
  final ValueChanged<String>? onOpenInNewTab;

  /// ⌘↵ or Ctrl+Enter while the list holds the keyboard: the highlighted note
  /// goes to a tab of its own.
  final VoidCallback? onOpenSelectedInNewTab;

  /// Notes open in a tab, in front or behind. A new tab for one of them would
  /// only be a second tab for the same note, so their menus leave it out.
  final Set<String> tabbedIds;
  final ValueChanged<String>? onArchive;
  final ValueChanged<String>? onRestore;

  /// Takes a note out of Recently deleted, back where it was.
  final ValueChanged<String>? onPutBack;
  final ValueChanged<String>? onHide;
  final ValueChanged<String>? onUnhide;
  final ValueChanged<String>? onTogglePin;

  /// Null where there is nothing to share to: a build without a server.
  /// The row then shows no share affordance rather than one that opens onto
  /// an error.
  final ValueChanged<String>? onShare;

  /// Saves a note as a file where its row offers no Share: in Archive,
  /// Hidden Notes and Recently deleted.
  final ValueChanged<String>? onSaveAsFile;

  /// Names the spaces shared notes are in. Null until the account is
  /// unlocked; the list then reads exactly as it did before sharing existed.
  final Sharing? sharing;

  /// The notes out as a page, which their rows' sign says.
  final NotePages? pages;

  /// What a phone's search field reads at rest.
  final String searchPlaceholder;

  /// The key that files the open note away, for the row's menu to name.
  ///
  /// Worth the two words it takes: nothing else announces the chord, and a
  /// shortcut nobody can find is a shortcut nobody uses. Read from the
  /// binding rather than written out, so a rebound key is not misnamed here.
  final ShortcutBinding? archiveShortcut;

  final bool archiveMode;
  final bool hiddenMode;

  /// Whether the list is Recently deleted.
  final bool trashMode;

  /// Throws one note away for good, or takes one somebody else shares out of
  /// the reader's notes.
  final ValueChanged<String>? onDelete;

  /// Whether [onDelete] asks first for a note, which its menu item says
  /// with an ellipsis.
  final bool Function(Note note) asksBeforeDeleting;

  static bool _alwaysAsks(Note note) => true;

  /// Empties the archive.
  final VoidCallback? onDeleteAll;

  /// The notes picked to act on together. Null where none can be.
  final NotePicks? picks;

  /// Does an action to the picked notes on screen it applies to, given in
  /// the list's order.
  final void Function(PickedAction action, List<String> ids)? onPicked;

  /// Whoever else has each shared note open right now, by note. A row with
  /// somebody in it says so where its timestamp would be.
  final Map<String, List<Collaborator>> collaborators;

  /// Opens a person's page in Settings → Sharing, by address, from a heading
  /// in the Shared list. Null leaves the heading a label.
  final ValueChanged<String>? onOpenPerson;

  /// Home's list by date on the timeline's rail: this week and this month
  /// day by day, then earlier months and years folded into cards. Null for
  /// every other list, and while a search or a filter narrows this one.
  final SidebarTimeline? timeline;

  /// Opens Settings → Sharing on Share with someone, from the empty Shared
  /// list. Null leaves the button out.
  final VoidCallback? onStartSharing;

  /// Whose notes the list is showing. Only read while the tabs are shown:
  /// with an account unlocked, outside the archive and Hidden Notes.
  final SidebarTab tab;

  /// Switches tabs. Null leaves the tabs out, as a build without an account
  /// has nothing to put in the second one.
  final ValueChanged<SidebarTab>? onTabChanged;

  /// The bar across the top of the list in the wide window, where the spaces
  /// rail stands beside it: see [SidebarWindowBar].
  ///
  /// The rail holds what the list would otherwise carry, so with a window bar
  /// the tabs are left out while [tab] still narrows the list, and
  /// invitations wait under Shared, where the rail's badge points. Without
  /// one, the list is the compact layout's drawer, under the wordmark.
  final Widget windowBar;

  /// Whether the list is the Drawings space: every item a drawing, shown by
  /// a thumbnail of it, with no media filter to narrow it by.
  final bool drawings;

  /// Starts a drawing from the empty Drawings space.
  final VoidCallback? onNewDrawing;

  /// Works out the sums a card or row shows under a note's title.
  final CalcEngine? engine;

  /// The clock a note's "Today" and "Sat" are told by.
  final DateTime Function() now;

  /// A phone's home: a large title over the list, the rest as rows that
  /// swipe. Only beside a [windowBar], which is the phone's title.
  final bool phone;

  /// The tiles a phone's Folders puts over its tree: Drawings and Shared.
  final Widget? phoneTiles;

  /// A phone's Home notice at the top of the list, under the search: see
  /// [StoreUpdateRow]. Put away while notes are being picked.
  final Widget? notice;

  /// In the regular layout, the folder chosen in the tree, whose notes the
  /// Folders tab shows under it: see [FoldersTab.below].
  final ({Folder? folder, List<Note> notes})? folderBelow;

  /// The filter row a touch screen can pull into sight.
  final Widget? controls;

  /// What narrows the list, as one chip under the title beside the rail,
  /// or above the scrolling list on a phone: see
  /// [NotesFilterChip]. Null while nothing does.
  final Widget? filterChip;

  /// While this device waits for one of the account's device places, the
  /// one quiet line that says so (KAP-1002): under the title, first, on a
  /// phone's list with no search well, with [filterChip] after it; under the
  /// search well, or the title beside the rail, everywhere else.
  final Widget? waitingLine;

  /// Whether a phone's list has its search well. A phone's pages have none:
  /// the ask bar over the tabs finds and asks (KAP-1000);
  /// only the regular layout, which has no such bar, keeps
  /// it. Beside the rail there is never one: the bar at the page's foot
  /// finds and asks (KAP-1008).
  final bool searchField;

  /// Whether a filter narrows the list while the row is put away, so the
  /// button can say so rather than leave a hidden filter a surprise.
  final bool filtersActive;

  /// The list's width, which sets where a desktop's dates go and how many
  /// pinned cards and drawings show before View all.
  final double width;

  /// The reader's text size, which widens each of those cards.
  final TextScaler textScaler;

  /// Whether the list shows only the pinned notes, from View all: on a
  /// phone, in Drawings, and on a desktop's Home once more notes are pinned
  /// than its tiles show.
  final bool pinnedOnly;
  final ValueChanged<bool>? onPinnedOnlyChanged;

  /// The pinned notebooks' cards, which lead a phone Home's Pinned.
  final List<Widget> pinnedNotebooks;

  /// The pinned notebooks' tiles, which lead a computer's pins
  /// ([NotebookPinTile]).
  final List<Widget> notebookPins;

  /// The cards of the notebooks inside the one a phone has open, over its
  /// notes.
  final List<Widget> notebookCards;

  /// Whether a hold that moves lifts a note row, to carry it to a notebook
  /// (see [NoteLift]).
  final bool liftsNotes;

  /// Whether a finger takes a note row up by holding it, to file it in the
  /// notebooks' tree, as a tablet does (KAP-1008); let go in place, the
  /// hold opens the row's menu.
  final bool holdsToDrag;

  /// Whether each pinned note sits in its day too, with its pin, under the
  /// tiles: a desktop's and a tablet's list, whose days count, pick and
  /// open their pinned notes with the rest (KAP-820, KAP-947). A phone's,
  /// either way up, keeps them apart.
  final bool pinnedInDays;

  /// How the list beside the rail groups what Pinned leaves.
  final NotesGrouping grouping;

  /// Whether a desktop's rows bring back their second line, where the note
  /// is filed and its first words: View › Show previews.
  final bool previews;

  /// The day a note was given, where it has one: a note waiting for a later
  /// day stays out of the days until it comes.
  final DateTime? Function(Note note)? ownDay;

  /// How far back the filter reaches, for an empty list to say so and to
  /// offer any time again.
  final NotesWhen when;
  final ValueChanged<NotesWhen>? onWhenChanged;

  /// The person's folders: the Folders tab, and Move to folder… on their own
  /// notes. Null leaves folders out. While the tree shows, [notes] are the
  /// notes it files.
  final SidebarFolders? folders;

  /// Where a held row's Move to notebook… files the note while [folders] is
  /// left out, as on a phone's lists, whose rows show no notebook.
  final FolderStore? fileTo;

  /// Add notes on a phone's folder page while the folder is empty: the
  /// sheet of the notes in no folder.
  final VoidCallback? onAddNotes;

  @override
  Widget build(BuildContext context) {
    if (controls == null) return _build(context, null);
    return PhoneNoteFilters(
      key: ValueKey((
        drawings,
        tab,
        pinnedOnly,
        archiveMode,
        hiddenMode,
        trashMode,
        folderBelow?.folder?.id,
      )),
      titleButton: phone && !searchField,
      selection: filterChip,
      builder: (filters) => _build(context, filters),
    );
  }

  Widget _build(BuildContext context, PhoneNoteFiltersState? filters) {
    if (!phone) return _column(context, filters, 0);
    return LayoutBuilder(
      builder: (context, box) {
        final inset = KapyCallInset.of(context);
        final underGlass =
            windowLayout(context) == WindowLayout.phone &&
            inset?.extra == KapyCallInset.space &&
            GlassLook.of(context) == GlassLook.glass;
        final height = underGlass
            ? box.maxHeight -
                  MediaQuery.paddingOf(context).vertical +
                  KapyCallInset.space
            : 0.0;
        return _column(context, filters, height);
      },
    );
  }

  Widget _column(
    BuildContext context,
    PhoneNoteFiltersState? filters,
    double height,
  ) {
    final palette = context.palette;
    final controls = this.controls;
    Widget searchButton(
      Key key,
      String label,
      KapyIconData icon,
      VoidCallback onPressed,
    ) => SizedBox.square(
      dimension: 44,
      child: CompactIconButton(
        key: key,
        tooltip: label,
        semanticLabel: label,
        extent: 44,
        onPressed: onPressed,
        icon: KapyIcon(icon, size: 18, color: palette.textSecondary),
      ),
    );

    // Solid, rather than the GlassSurface the toolbar and footer use: the
    // notes list stays put whatever the window is doing behind it. See
    // [CalcPalette.sidebarColor]. One traversal group, so Tab takes the
    // list's controls together, before the note's toolbar. On a desktop's
    // Pinned page, Esc anywhere in it brings every note back, as the back
    // arrow does.
    final leavePinned = pinnedOnly && !phone && onPinnedOnlyChanged != null
        ? () => onPinnedOnlyChanged!(false)
        : null;
    final group = FocusTraversalGroup(
      child: ColoredBox(
        color: phone
            ? palette.sidebarColor
            : Color.alphaBlend(palette.desk.side, palette.editorBackground),
        // Colour runs to the window edges; content stays clear of the status
        // bar, home indicator and any display cutout.
        child: InkLayer(
          child: SafeArea(
            right: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                windowBar,
                if (!phone)
                  if (query.isNotEmpty && onClearQuery != null)
                    SidebarQueryRow(query: query, onClear: onClearQuery!)
                  else
                    const SizedBox.shrink()
                else if (!searchField) ...[
                  if (query.isNotEmpty && onClearQuery != null)
                    SidebarQueryRow(
                      query: query,
                      onClear: onClearQuery!,
                      phone: true,
                    ),
                ] else
                  SidebarSearchField(
                    onSearch: onSearch,
                    query: query,
                    onClear: onClearQuery,
                    placeholder: PhoneCardFace.largeText(context)
                        ? 'Search'
                        : searchPlaceholder,
                    trailing: switch ([
                      if (controls != null && filters != null)
                        PhoneFiltersButton(
                          key: const ValueKey('phone-filters'),
                          active: filtersActive,
                          onPressed: filters.toggle,
                        ),
                      if (folders?.newFolder case final newFolder?
                          when _foldersTab)
                        searchButton(
                          const ValueKey('phone-new-folder'),
                          'New notebook',
                          KapyIcons.folderAddOutlined,
                          () => newFolder.value++,
                        ),
                    ]) {
                      [] => null,
                      [final button] => button,
                      final buttons => Row(
                        mainAxisSize: MainAxisSize.min,
                        children: buttons,
                      ),
                    },
                  ),
                if (controls != null && filters != null)
                  filters.reveal(controls),
                if (phone) ...[
                  if (waitingLine case final line?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: line,
                      ),
                    ),
                ] else if (!_foldersTab)
                  for (final line in [
                    ?waitingLine,
                    if (filters == null) ?filterChip,
                  ])
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: line,
                      ),
                    ),
                if (notice case final notice? when !_picking) notice,
                if (_picking ||
                    ((archiveMode || trashMode) && notes.isNotEmpty))
                  _pickBar(context),
                Expanded(
                  child: _BelowInvitations(
                    // With no well over them, a phone's invitations start
                    // where a notebook page's first card does.
                    top: phone && !searchField ? 16 : 0,
                    invitations:
                        !_specialMode &&
                            sharing != null &&
                            sharing!.invites.isNotEmpty &&
                            _onSharedTab
                        ? _Invitations(
                            sharing: sharing!,
                            onJoined: onTabChanged == null
                                ? null
                                : () => onTabChanged!(SidebarTab.shared),
                          )
                        : null,
                    child: _NoteListKeys(
                      onMoveSelected: _moveSelected,
                      onEnterSelected: onEnterSelected,
                      onOpenSelectedInNewTab: onOpenSelectedInNewTab,
                      onArchiveSelected: _archiveSelected,
                      onDeleteSelected: _deleteSelected,
                      onPickAll: picks == null || notes.isEmpty
                          ? null
                          : () => picks!.all(_order),
                      onExtendPick: picks == null || notes.isEmpty
                          ? null
                          : (delta) => picks!.step(
                              _order,
                              delta,
                              open: _highlighted?.id,
                            ),
                      onEscape: _picking
                          ? picks!.clear
                          : pinnedOnly && !phone && onPinnedOnlyChanged != null
                          ? () => onPinnedOnlyChanged!(false)
                          : null,
                      archiveShortcut: archiveShortcut,
                      child: BackForwardSlide(
                        child: _foldersTab
                            ? _buildFolders(context)
                            // A notebook that holds only notebooks shows
                            // their cards, and the one being named.
                            : notes.isEmpty && notebookCards.isEmpty
                            ? filters == null
                                  ? _buildEmpty(context)
                                  : CustomScrollView(
                                      primary: true,
                                      slivers: [
                                        SliverFillRemaining(
                                          hasScrollBody: false,
                                          child: _buildEmpty(context),
                                        ),
                                      ],
                                    )
                            : _sweeps(switch (_timeline) {
                                final timeline? => ListenableBuilder(
                                  listenable: timeline.folds,
                                  builder: (context, _) =>
                                      _buildBesideRail(context, height),
                                ),
                                null => _buildBesideRail(context, height),
                              }),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): ?leavePinned,
      },
      child: group,
    );
  }

  /// A note's row away from the list: on a notebook's page, with the face,
  /// clicks and menu it has here, giving only its time under a heading that
  /// names its day ([clockOnly]). One line, as View › Show previews has it,
  /// with no path before its first words. One of the page's own notes is
  /// marked with its kind, since the notebook's name and cover would say the
  /// same on every row; one from a notebook further in wears that notebook's
  /// cover and is named [inside] after its title.
  Widget noteTile(Note note, {bool clockOnly = false, String? inside}) => _row(
    note,
    shared: sharing != null && note.isShared,
    style: NoteRowStyle.row,
    clockOnly: clockOnly,
    placeUnder: folders?.store.tree.folderOf(note.id),
    covered: inside != null,
    inside: inside,
  );
}

extension on Sidebar {
  bool get _specialMode => archiveMode || hiddenMode || trashMode;

  /// The tabs split the ordinary list only. The archive and Hidden Notes
  /// are folders of their own, and a build without an account has nobody
  /// else's notes to show.
  bool get _tabbed => sharing != null && !_specialMode && onTabChanged != null;

  bool get _onSharedTab => _tabbed && tab == SidebarTab.shared;

  bool get _foldersTab => folders?.shown ?? false;

  /// The cover of the notebook [note] is in, for its mark (KAP-1008): null
  /// for a note in none, or one notebooks don't hold.
  NotebookLook? _coverOf(Note note) {
    if (!_files(note) || note.isTrashed) return null;
    final tree = folders!.store.tree;
    return switch (tree.folderOf(note.id)) {
      final id? => switch (tree.byId(id)) {
        final folder? => lookOf(folder),
        null => null,
      },
      null => null,
    };
  }

  /// Whether Move to folder… files [note]: one of the person's own notes,
  /// which the Folders tab lists. Folders hold notes only, and an archived
  /// or Hidden note never shows in one.
  bool _files(Note note) =>
      folders != null &&
      !_specialMode &&
      !note.isDrawing &&
      (sharing == null || sidebarTabOf(note, sharing!) == SidebarTab.mine);

  /// Whether [note] may be carried to a notebook: one of the reader's own
  /// notes, not a drawing, outside Archive, Trash and Hidden.
  bool _carries(Note note) =>
      !_specialMode &&
      !note.isDrawing &&
      !note.isTrashed &&
      (sharing == null || sidebarTabOf(note, sharing!) == SidebarTab.mine);

  Widget _buildEmpty(BuildContext context) {
    final onWhenChanged = this.onWhenChanged;
    final searching = query.trim().isNotEmpty;
    // The Pinned page with a filter that leaves none of them.
    final pinned = !phone && pinnedOnly;
    if (!searching && when != NotesWhen.anyTime) {
      return EmptyState.list(
        title:
            'No ${drawings
                ? 'drawings'
                : pinned
                ? 'pinned notes'
                : 'notes'} ${when.phrase}',
        action: onWhenChanged == null
            ? null
            : EmptyAction(
                key: const ValueKey('sidebar-empty-action'),
                icon: KapyIcons.calendarOutlined,
                label: NotesWhen.anyTime.label,
                onPressed: () => onWhenChanged(NotesWhen.anyTime),
              ),
      );
    }
    if (drawings && !searching) {
      final onNewDrawing = this.onNewDrawing;
      return EmptyState.list(
        title: 'No drawings yet',
        hand: true,
        detail: onNewDrawing == null
            ? null
            : 'Sketches, diagrams and wireframes live here, apart from your '
                  'notes.',
        action: onNewDrawing == null
            ? null
            : EmptyAction(
                key: const ValueKey('sidebar-empty-new-drawing'),
                label: 'New drawing',
                onPressed: onNewDrawing,
              ),
      );
    }
    if (onAddNotes case final onAddNotes? when !searching && !filtersActive) {
      return EmptyState.list(
        title: 'Nothing in this notebook yet',
        action: EmptyAction(
          key: const ValueKey('phone-folder-empty-add'),
          icon: KapyIcons.noteAddRounded,
          label: 'Add notes',
          onPressed: onAddNotes,
        ),
      );
    }
    if (pinned) return EmptyState.list(title: 'No matching pinned notes');
    final nothingShared = !searching && _onSharedTab;
    final onStartSharing = this.onStartSharing;
    return EmptyState.list(
      hand: !searching,
      title: !searching
          ? archiveMode
                ? 'Archived Notes is empty'
                : trashMode
                ? 'Recently deleted is empty'
                : hiddenMode
                ? 'Hidden Notes is empty'
                : _onSharedTab
                ? 'Nothing shared yet'
                : 'No notes yet'
          : drawings
          ? 'No matching drawings'
          : 'No matching notes',
      detail: nothingShared && onStartSharing != null
          ? 'Pick notes and someone to share them with. Only the people you '
                'add, or anyone with a link you turn on, can see them.'
          : trashMode && !searching
          ? 'Deleted notes wait here for 30 days.'
          : archiveMode && !searching
          ? 'Notes you archive wait here.'
          : hiddenMode && !searching
          ? 'Notes you hide wait here.'
          : null,
      action: nothingShared && onStartSharing != null
          ? EmptyAction(
              key: const ValueKey('sidebar-empty-share'),
              icon: KapyIcons.shareRounded,
              label: 'Share with someone',
              onPressed: onStartSharing,
            )
          : null,
    );
  }

  /// Whether the reader may change [note]: their own always, a shared one
  /// only where the space says so. The row's rule, and the keyboard's.
  bool _mayEdit(Note note) => sharing?.canEdit(note) ?? !note.isShared;

  /// Whether the reader may take [note] out of their notes: what they may
  /// change, and anything somebody else shares with them, view-only too.
  bool _mayRemove(Note note) => sharing?.mayRemove(note) ?? !note.isShared;

  /// What a row's delete says it does. A note somebody else owns only leaves
  /// the reader's notes, as the question that follows says; their own goes
  /// to Recently deleted, and from there for good, which always asks. The
  /// ellipsis is the question, and goes with it.
  String _deleteLabel(Note note) {
    if (_deletesNow(note)) return 'Delete now…';
    final label = _theirs(note) ? 'Remove note' : 'Delete note';
    return asksBeforeDeleting(note) ? '$label…' : label;
  }

  /// Whether deleting [note] is for good: one of the reader's own, already
  /// in Recently deleted.
  bool _deletesNow(Note note) => note.isTrashed && !_theirs(note);

  /// Whether [note] is somebody else's, shared with the reader: a delete only
  /// takes it out of their notes.
  bool _theirs(Note note) {
    final space = sharing?.spaceOf(note);
    return space != null && space.isTeam && !space.isOwner;
  }

  bool get _picking => picks?.on ?? false;

  /// The notes in the order their rows are painted, which is the order the
  /// arrows walk and a range of picks runs across.
  List<Note> get _painted => _railOrder;

  List<String> get _order => [for (final note in _painted) note.id];

  /// The picked notes on screen, in the list's order. One picked in another
  /// list, or filtered out by a search, is not what an action here acts on.
  /// With [joining], that note too, as a right click on its row picks it
  /// before the menu opens.
  List<Note> _picked([String? joining]) => [
    for (final note in _painted)
      if (note.id == joining || (picks?.contains(note.id) ?? false)) note,
  ];

  /// What can be done to the picked notes, each with the ones it applies to:
  /// the row menu's own rules, note by note, so one a reader may only view
  /// is left out of what would change it.
  List<(PickedAction, List<Note>)> _pickedChoices([String? joining]) {
    final picked = _picked(joining);
    List<Note> those(bool Function(Note note) applies) =>
        picked.where(applies).toList();
    final unpinned = those((note) => !pinnedNoteIds.contains(note.id));
    return [
      if (onOpenInNewTab != null)
        (PickedAction.openTabs, those((note) => !tabbedIds.contains(note.id))),
      if (onTogglePin != null)
        unpinned.isEmpty
            ? (PickedAction.unpin, picked)
            : (PickedAction.pin, unpinned),
      if (!_specialMode && onHide != null)
        (PickedAction.hide, those((note) => !note.isShared && _mayEdit(note))),
      if (archiveMode && onRestore != null)
        (PickedAction.restore, those(_mayEdit)),
      if (hiddenMode && onUnhide != null)
        (
          PickedAction.unhide,
          those((note) => !note.isTrashed && _mayEdit(note)),
        ),
      if ((trashMode || hiddenMode) && onPutBack != null)
        (
          PickedAction.putBack,
          those((note) => note.isTrashed && _mayEdit(note)),
        ),
      if (!_specialMode && onArchive != null)
        (PickedAction.archive, those(_mayEdit)),
      if (onDelete != null && (!trashMode || picked.any(_theirs)))
        (
          PickedAction.delete,
          those((note) => _mayRemove(note) && !_deletesNow(note)),
        ),
      if ((trashMode || hiddenMode) && onDelete != null)
        (
          PickedAction.deleteNow,
          those((note) => _mayRemove(note) && _deletesNow(note)),
        ),
    ];
  }

  /// What an action says it does, under the line that counts the picked
  /// notes. One that leaves some of them out says how many it acts on. One
  /// note deletes as a row does, asking only if the reader still wants to be
  /// asked; more always ask off a computer, and on one when any of them asks.
  String _pickedLabel(PickedAction action, List<Note> notes, int picked) {
    final some = notes.length < picked ? ' ${_count(notes.length)}' : '';
    final severalAsk = !AppPlatform.isDesktop || notes.any(asksBeforeDeleting);
    return switch (action) {
      PickedAction.openTabs => 'Open in tabs',
      PickedAction.pin => 'Pin$some',
      PickedAction.unpin => 'Unpin$some',
      PickedAction.hide => 'Move$some to Hidden Notes',
      PickedAction.unhide => 'Move$some to Notes',
      PickedAction.archive => 'Archive$some',
      PickedAction.restore => 'Restore$some',
      PickedAction.putBack => 'Put back$some',
      PickedAction.delete =>
        notes.length == 1
            ? _deleteLabel(notes.single)
            : notes.every(_theirs)
            ? 'Remove ${_count(notes.length)}…'
            : 'Delete ${_count(notes.length)}${severalAsk ? '…' : ''}',
      PickedAction.deleteNow =>
        notes.length == 1
            ? _deleteLabel(notes.single)
            : 'Delete ${_count(notes.length)} now…',
    };
  }

  static String _count(int notes) => notes == 1 ? '1 note' : '$notes notes';

  /// The picked notes Tags… tags: all of them, as a row's Tags tags its note.
  List<String> _taggable(BuildContext context, [String? joining]) =>
      TagShelf.maybeOf(context) == null
      ? const []
      : [for (final note in _picked(joining)) note.id];

  /// The picked notes Move to folder… files: the ones a row would offer it on.
  List<String> _fileable([String? joining]) => [
    for (final note in _picked(joining))
      if (_files(note)) note.id,
  ];

  /// What dragging [note]'s row carries: the picked notes while it is one
  /// of them, which no pane takes and a folder files. Null where there is no
  /// pointer, or nowhere for it to go.
  NoteDragData? _dragOf(Note note) {
    if (!AppPlatform.hasPointer && !holdsToDrag) return null;
    if (_picking && picks!.contains(note.id)) {
      final fileable = _fileable();
      return fileable.isEmpty
          ? null
          : NoteDragData(
              noteId: note.id,
              title: note.name,
              together: [for (final each in _picked()) each.id],
              fileable: fileable,
            );
    }
    final fileable = [if (_files(note)) note.id];
    if (onOpenToSide == null && fileable.isEmpty) return null;
    return NoteDragData(
      noteId: note.id,
      title: note.name,
      fileable: fileable,
      cover: phone ? null : _coverOf(note),
    );
  }

  /// The menu a right click or long press on a row opens while notes are
  /// picked, with the row's note, [joining], among them, as the click picks
  /// it first: how many, then the row menu's groups. How to open them, what
  /// to do to them, and the ways out of the list.
  KapyMenu _pickedMenu(BuildContext context, String joining) {
    final picked = _picked(joining).length;
    final choices = {
      for (final (action, notes) in _pickedChoices(joining))
        if (notes.isNotEmpty) action: notes,
    };
    List<KapyMenuAction> those(List<PickedAction> actions) => [
      for (final action in actions)
        if (choices[action] case final notes?)
          KapyMenuAction(
            value: 'picked-${action.name}',
            label: _pickedLabel(action, notes, picked),
            icon: _pickedIcon(action),
            destructive:
                action == PickedAction.delete ||
                action == PickedAction.deleteNow,
          ),
    ];
    return (
      heading: _count(picked),
      groups: [
        those(const [PickedAction.openTabs]),
        [
          ...those(const [PickedAction.pin, PickedAction.unpin]),
          if (_taggable(context, joining).isNotEmpty)
            const KapyMenuAction(
              value: 'picked-tags',
              label: 'Tags…',
              icon: KapyIcons.tagRounded,
              submenu: true,
            ),
          if (_fileable(joining).isNotEmpty)
            const KapyMenuAction(
              value: 'picked-folder',
              label: 'Move to notebook…',
              icon: KapyIcons.folderMoveOutlined,
              submenu: true,
            ),
          ...those(const [
            PickedAction.hide,
            PickedAction.unhide,
            PickedAction.restore,
            PickedAction.putBack,
          ]),
        ],
        those(const [
          PickedAction.archive,
          PickedAction.delete,
          PickedAction.deleteNow,
        ]),
      ],
    );
  }

  /// Does what the picked notes' menu names. Tags and Move to folder… open
  /// their pickers from [anchor], or with [beside] beside the menu still
  /// open there; the rest go to [onPicked]. Says whether that menu closes
  /// after, as [showKapyContextMenu]'s onSubmenu asks.
  Future<bool> _choosePicked(
    String value,
    BuildContext context,
    MenuSpot anchor, {
    bool beside = false,
  }) async {
    if (value == 'picked-tags') {
      return showTagPickerAt(
        context,
        anchor,
        _taggable(context),
        beside: beside,
      );
    }
    if (folders case final folders? when value == 'picked-folder') {
      return moveNotesToFolder(
        context,
        anchor,
        folders.store,
        _fileable(),
        beside: beside,
      );
    }
    for (final (action, notes) in _pickedChoices()) {
      if (value != 'picked-${action.name}' || notes.isEmpty) continue;
      onPicked?.call(action, [for (final note in notes) note.id]);
    }
    return true;
  }

  /// [action] on the picked notes it applies to; null where it applies to
  /// none of them, which greys its button out.
  VoidCallback? _pickedAction(PickedAction action) {
    final onPicked = this.onPicked;
    if (onPicked == null) return null;
    for (final (each, notes) in _pickedChoices()) {
      if (each != action || notes.isEmpty) continue;
      return () => onPicked(action, [for (final note in notes) note.id]);
    }
    return null;
  }

  /// Over the list while notes are picked: how many, what can be done to
  /// them, and Done. Over the archive at rest, its Select and Delete all, and
  /// over Recently deleted its Select and Empty, at the right with no name:
  /// the title over the list already says which it is.
  ///
  /// With a pointer the bar holds the picked notes' menu, minus Open in tabs,
  /// where the list is wide enough for it; a narrower list keeps what most
  /// often happens to them and Delete, and the rest stay in their menu.
  /// Before anything is picked, as the archive's Select notes leaves it, it
  /// holds Select all instead. A touch screen keeps the shorter bar, with
  /// Select all until everything is picked, since it has no ⌘A to press.
  Widget _pickBar(BuildContext context) {
    final picks = this.picks;
    if (picks == null || !picks.on) {
      return _PickActions(
        phone: phone,
        buttons: [
          _IconButton(
            key: ValueKey(
              trashMode ? 'trash-start-selecting' : 'archive-start-selecting',
            ),
            icon: KapyIcons.checklistRounded,
            tooltip: 'Select notes',
            onPressed: picks?.start,
          ),
          _IconButton(
            key: ValueKey(trashMode ? 'trash-empty' : 'archive-delete-all'),
            icon: KapyIcons.deleteSweepOutlined,
            tooltip: trashMode ? 'Empty' : 'Delete all',
            onPressed: onDeleteAll,
          ),
        ],
      );
    }
    final picked = _picked().length;
    final order = _order;
    final label = picked == 0 ? 'Select notes' : '$picked selected';
    final primary = archiveMode
        ? PickedAction.restore
        : trashMode
        ? PickedAction.putBack
        : hiddenMode
        ? PickedAction.unhide
        : PickedAction.archive;
    final choices = {
      for (final (action, notes) in _pickedChoices()) action: notes,
    };
    // Nothing to act on yet: no row of greyed buttons.
    List<Widget> those(List<PickedAction> actions) => [
      for (final action in actions)
        if (choices[action] case final notes? when picked > 0)
          _IconButton(
            key: ValueKey('picked-${action.name}'),
            icon: _pickedIcon(action),
            tooltip: _pickedLabel(
              action,
              notes.isEmpty ? _picked() : notes,
              picked,
            ),
            onPressed: _pickedAction(action),
          ),
    ];
    final selectAll = _IconButton(
      key: const ValueKey('pick-all'),
      icon: KapyIcons.selectAllRounded,
      tooltip: 'Select all',
      onPressed: () => picks.all(order),
    );
    final short = those([
      primary,
      trashMode ? PickedAction.deleteNow : PickedAction.delete,
    ]);
    if (!AppPlatform.hasPointer) {
      return _PickActions(
        phone: phone,
        label: label,
        buttons: [
          if (picked < order.length) selectAll,
          ...short,
          _IconButton(
            key: const ValueKey('pick-done'),
            icon: KapyIcons.closeRounded,
            tooltip: 'Done selecting',
            onPressed: picks.clear,
          ),
        ],
      );
    }
    final full = [
      ...those(const [PickedAction.pin, PickedAction.unpin]),
      if (_taggable(context).isNotEmpty)
        _pickerButton('picked-tags', KapyIcons.tagRounded, 'Tags'),
      if (_fileable().isNotEmpty)
        _pickerButton(
          'picked-folder',
          KapyIcons.folderMoveOutlined,
          'Move to notebook…',
        ),
      ...those(const [
        PickedAction.hide,
        PickedAction.unhide,
        PickedAction.restore,
        PickedAction.putBack,
        PickedAction.archive,
        PickedAction.delete,
        PickedAction.deleteNow,
      ]),
    ];
    final done = TonalButton(
      key: const ValueKey('pick-done'),
      label: 'Done',
      onPressed: picks.clear,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: label, style: _PickActions.labelStyle(context)),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final needed =
            _PickActions.padding.horizontal +
            painter.width +
            full.length * (AppControlMetrics.iconButtonExtent + _pickGap) +
            _pickGap * 2 +
            TonalButton.widthOf(context, 'Done', icon: false);
        painter.dispose();
        final buttons = picked == 0
            ? [selectAll]
            : needed <= constraints.maxWidth
            ? full
            : short;
        return _PickActions(
          label: label,
          buttons: [
            for (final button in buttons) ...[
              const SizedBox(width: _pickGap),
              button,
            ],
            const SizedBox(width: _pickGap * 2),
            done,
          ],
        );
      },
    );
  }

  /// The room between the picked notes' bar buttons.
  static const double _pickGap = 6;

  /// One of the picked notes' bar buttons that opens a picker under itself.
  Widget _pickerButton(String value, KapyIconData icon, String tooltip) =>
      Builder(
        builder: (context) => _IconButton(
          key: ValueKey(value),
          icon: icon,
          tooltip: tooltip,
          onPressed: () {
            final box = context.findRenderObject() as RenderBox?;
            unawaited(
              _choosePicked(
                value,
                context,
                spotAt(
                  box?.localToGlobal(box.size.bottomLeft(Offset.zero)) ??
                      Offset.zero,
                ),
              ),
            );
          },
        ),
      );

  /// Lets a mouse press dragged down the rows pick every note it crosses.
  Widget _sweeps(Widget list) {
    final picks = this.picks;
    if (picks == null || !AppPlatform.hasPointer) return list;
    return NoteSweep(
      onStart: picks.sweepFrom,
      onUpdate: (id) => picks.sweepTo(_order, id),
      child: list,
    );
  }

  /// The note a keypress acts on: the highlighted one, as long as the list on
  /// screen is really showing it. A selection a search has filtered out, or
  /// one left behind in the other list, is not what the reader is looking at
  /// and must not be what a key removes.
  Note? get _highlighted {
    final id = selectedId;
    if (id == null) return null;
    for (final note in notes) {
      if (note.id == id) return note;
    }
    return null;
  }

  /// Files the highlighted note away: what the archive shortcut does in the
  /// list, mirroring the glyph the row itself offers, or files away every
  /// picked note while there are picks. Null where there is nothing to file.
  VoidCallback? get _archiveSelected {
    if (_specialMode || onArchive == null) return null;
    if (_picking) return _pickedAction(PickedAction.archive);
    final note = _highlighted;
    if (note == null || !_mayEdit(note)) return null;
    return () => onArchive!(note.id);
  }

  /// Deletes it, or every picked note while there are picks: in Recently
  /// deleted for good, behind the question that always asks. Archive, Hidden
  /// Notes and Recently deleted only: in the list the key files the note
  /// away instead, which keeps it.
  VoidCallback? get _deleteSelected {
    if (!_specialMode) return null;
    if (_picking) {
      return _pickedAction(
        trashMode ? PickedAction.deleteNow : PickedAction.delete,
      );
    }
    if (onDelete == null) return null;
    final note = _highlighted;
    if (note == null || !_mayRemove(note)) return null;
    return () => onDelete!(note.id);
  }

  /// Moves the highlight in the same order the rows are painted.
  ///
  /// This is deliberately owned by the sidebar rather than the window-wide
  /// next-note shortcut: sections can lift pinned and shared notes out of the
  /// store's order, and an arrow key must follow what is visibly above or
  /// below the current row.
  void _moveSelected(int delta) {
    if (_picking) return;
    final ordered = _painted;
    final current = ordered.indexWhere((note) => note.id == selectedId);
    if (ordered.isEmpty || (ordered.length == 1 && current >= 0)) return;
    final next = current < 0
        ? (delta > 0 ? 0 : ordered.length - 1)
        : (current + delta) % ordered.length;
    (onMoveSelect ?? onSelect)(ordered[next].id);
  }

  Widget _row(
    Note note, {
    required bool shared,
    NoteRowStyle style = NoteRowStyle.row,
    double inset = 0,
    bool clockOnly = false,
    bool previews = false,
    String? placeUnder,
    bool reveals = true,
    bool covered = true,
    String? inside,
  }) => MetaData(
    metaData: NotePickTarget(note.id),
    child: _noteRow(
      note,
      shared: shared,
      style: style,
      inset: inset,
      clockOnly: clockOnly,
      previews: previews,
      placeUnder: placeUnder,
      reveals: reveals,
      covered: covered,
      inside: inside,
    ),
  );

  Widget _noteRow(
    Note note, {
    required bool shared,
    required NoteRowStyle style,
    required double inset,
    bool clockOnly = false,
    bool previews = false,
    String? placeUnder,
    bool reveals = true,
    bool covered = true,
    String? inside,
  }) => NoteRow(
    key: ValueKey(note.id),
    note: note,
    style: style,
    inset: inset,
    clockOnly: clockOnly,
    previews: previews || this.previews,
    placeUnder: placeUnder,
    onPage: phone && pinnedOnly,
    laterDay: clockOnly ? null : _laterDay(note),
    folders: _files(note) && !note.isTrashed ? folders?.store : null,
    fileTo: folders == null && _carries(note) ? fileTo : null,
    cover: covered && !phone ? _coverOf(note) : null,
    inside: inside,
    engine: engine,
    now: now,
    query: query,
    displayTime: displayTime,
    selected: note.id == selectedId,
    shared: shared,
    sign: SharedSign.of(note, sharing: sharing, pages: pages),
    pinned: pinnedNoteIds.contains(note.id),
    pinMark:
        !phone &&
        !pinnedOnly &&
        (pinnedInDays || _specialMode) &&
        pinnedNoteIds.contains(note.id),
    locked: lockedNoteIds.contains(note.id),
    collaborators: shared && !(phone && clockOnly)
        ? collaborators[note.id] ?? const []
        : const [],
    // Shared's own list leaves the faces off: its headings name them.
    shareGroup: phone && shared && !_onSharedTab
        ? sharing?.groupOf(note)
        : null,
    viewOnly: shared && !_mayEdit(note),
    onTap: () => onSelect(note.id),
    onOpenToSide: onOpenToSide == null ? null : () => onOpenToSide!(note.id),
    drag: _dragOf(note),
    holdsToDrag: holdsToDrag,
    lifts: liftsNotes && _carries(note),
    openElsewhere: openElsewhereIds.contains(note.id),
    changedElsewhere: changedElsewhere?.call(note.id) ?? false,
    revealed: reveals && note.id == revealId,
    onOpenInNewTab: onOpenInNewTab == null
        ? null
        : () => onOpenInNewTab!(note.id),
    tabbed: tabbedIds.contains(note.id),
    onTogglePin: onTogglePin == null ? null : () => onTogglePin!(note.id),
    archiveShortcut: archiveShortcut,
    onShare: _specialMode || onShare == null ? null : () => onShare!(note.id),
    onSaveAsFile: onSaveAsFile == null ? null : () => onSaveAsFile!(note.id),
    onArchive: _specialMode || onArchive == null || !_mayEdit(note)
        ? null
        : () => onArchive!(note.id),
    onRestore:
        !archiveMode || note.isTrashed || onRestore == null || !_mayEdit(note)
        ? null
        : () => onRestore!(note.id),
    onPutBack: !note.isTrashed || onPutBack == null || !_mayEdit(note)
        ? null
        : () => onPutBack!(note.id),
    onHide: _specialMode || note.isShared || onHide == null || !_mayEdit(note)
        ? null
        : () => onHide!(note.id),
    onUnhide:
        !hiddenMode || note.isTrashed || onUnhide == null || !_mayEdit(note)
        ? null
        : () => onUnhide!(note.id),
    onDelete: onDelete == null || !_mayRemove(note)
        ? null
        : () => onDelete!(note.id),
    deleteLabel: _deleteLabel(note),
    theirs: _theirs(note),
    // A phone's list rows only: cards scroll sideways or sit in a grid, and
    // keep their menu. So do Archived and Hidden notes, whose ways out are
    // menu choices. A note in Recently deleted swipes to Put back, or to
    // Delete now, which asks first.
    swipe:
        phone &&
        (!_specialMode || note.isTrashed) &&
        style == NoteRowStyle.touch,
    selecting: _picking,
    checked: picks?.contains(note.id) ?? false,
    onToggleChecked: picks == null ? null : () => picks!.toggle(note.id),
    onCommandClick: picks == null
        ? null
        : () => picks!.toggle(note.id, open: _highlighted?.id),
    onPickTo: picks == null || !AppPlatform.hasPointer
        ? null
        : () => picks!.extendTo(_order, note.id, open: _highlighted?.id),
    pickedActions: picks == null
        ? null
        : (context) => _pickedMenu(context, note.id),
    onPickedAction: _choosePicked,
  );

  /// Pinned notes lead, then the shared spaces, then everything else.
  ///
  /// Shared notes come before your own because they are the ones that move
  /// without you: a space you are in changes while you are not looking, and
  /// the list is where you would find out. Your own notes are where you left
  /// them, so they can wait at the bottom.
  ///
  /// A note appears once. Pinning lifts it out of whichever section it would
  /// otherwise have been in rather than repeating it there.
  SidebarNoteGroups get _noteGroups => SidebarNoteGroups(
    notes: notes,
    pinnedNoteIds: pinnedNoteIds,
    pinnedInPlace: pinnedInDays && !pinnedOnly,
    sharing: sharing,
    specialMode: _specialMode,
    tab: _tabbed ? tab : null,
  );

  /// The pinned notes the list beside the rail shows over the rest: five in
  /// a phone Home's sideways cards, and as many as [_pinnedFit] in a phone's
  /// row on its side and in a desktop's Drawings, unless View all or a search
  /// asks for every one. A list with no View all shows them all, and one
  /// whose pin shows them on their own has none over the rest.
  List<Note> _shownPinned(SidebarNoteGroups groups) =>
      pinnedOnly || query.trim().isNotEmpty || onPinnedOnlyChanged == null
      ? groups.pinned
      : groups.pinned.take(phone ? phonePinsShown : _pinnedFit).toList();

  /// How many pinned notes show over the rest before View all: six tiles
  /// on a desktop's list, and four drawings in Drawings.
  int get _pinnedFit => drawings ? 4 : 6;

  /// How many notes "Earlier this week" holds before it folds into one row
  /// (KAPY-291, board 5).
  static const _weekFoldsPast = 12;

  List<Note> get _railOrder {
    if (folders case final folders? when folders.shown) {
      return [
        for (final line in folderLines(folders.store.tree, notes, folders.open))
          if (line case NoteLine(:final note)) note,
      ];
    }
    final groups = _noteGroups;
    if (pinnedOnly) return groups.pinned;
    final timeline = _timeline;
    final List<Note> days;
    if (timeline == null) {
      days = groups.mine;
    } else if (!phone && !drawings && !_onSharedTab) {
      final (:rail, :lines) = _onRail(timeline, groups.mine, todayApart: true);
      final week = _week(timeline, rail, lines);
      final folded = week.open ? const <DateTime>{} : {...week.days.keys};
      days = [
        for (final (row, notes) in lines)
          if (row is! RecapDayRow || !folded.contains(row.day)) ...notes,
      ];
    } else {
      days = [
        for (final (_, notes) in _onRail(timeline, groups.mine).lines) ...notes,
      ];
    }
    final listed = <Note>[
      for (final key in groups.groupOrder) ...groups.byGroup[key]!,
      ...days,
    ];
    final inPlace = {for (final note in listed) note.id};
    // A pinned note shown in its day is walked there, between the rows
    // painted either side of it; one whose day is folded away, at its tile.
    return {
      for (final note in _shownPinned(groups))
        if (!inPlace.contains(note.id)) note,
      ...listed,
    }.toList();
  }

  /// The days "Earlier this week" heads among [lines], each with its notes,
  /// and whether they are open: always up to [_weekFoldsPast] notes, and past
  /// it once the week is unfolded or holds the note being revealed.
  ({Map<DateTime, List<Note>> days, bool folds, bool open}) _week(
    SidebarTimeline timeline,
    RecapTimeline rail,
    List<(RecapRow, List<Note>)> lines,
  ) {
    final days = <DateTime, List<Note>>{};
    var inWeek = false;
    for (final (row, notes) in lines) {
      switch (row) {
        case RecapSectionRow(thisWeek: true):
          inWeek = true;
        case RecapDayRow(:final day) when inWeek:
          days[day] = notes;
        case RecapDayRow():
          break;
        default:
          inWeek = false;
      }
    }
    final count = days.values.fold(0, (sum, notes) => sum + notes.length);
    final folds = count > _weekFoldsPast;
    final revealing = revealId;
    final open =
        !folds ||
        timeline.folds.isOpen(rail.week) ||
        (revealing != null &&
            days.values.any(
              (notes) => notes.any((note) => note.id == revealing),
            ));
    return (days: days, folds: folds, open: open);
  }

  /// [timeline], unless this list isn't one it lays out.
  SidebarTimeline? get _timeline =>
      _specialMode ||
          pinnedOnly ||
          drawings ||
          query.trim().isNotEmpty ||
          (!phone && grouping != NotesGrouping.byDate)
      ? null
      : timeline;

  /// The timeline's rows, each with the notes of [mine] it shows in the
  /// list's order: a day's, and none for a card or a heading. A day whose
  /// every note sits elsewhere, such as under Pinned, has no row. The
  /// timeline's [SidebarTimeline.reveal] note has its cards opened, once.
  ({RecapTimeline rail, List<(RecapRow, List<Note>)> lines}) _onRail(
    SidebarTimeline timeline,
    List<Note> mine, {
    bool todayApart = false,
  }) {
    final rail = RecapTimeline(
      notes: timeline.notes,
      tasks: timeline.tasks,
      displayTime: displayTime,
      firstWeekday: timeline.firstWeekday,
      now: now(),
      ownDay: ownDay,
      making: timeline.recaps?.maker.progressOf,
    );
    timeline.folds.reveal(timeline.reveal, rail.holding);
    final order = {for (final (index, note) in mine.indexed) note.id: index};
    final lines = <(RecapRow, List<Note>)>[];
    for (final row in rail.rows(timeline.folds, todayApart: todayApart)) {
      if (row is! RecapDayRow) {
        lines.add((row, const []));
        continue;
      }
      final shown = [
        for (final note in row.notes)
          if (order.containsKey(note.id)) note,
      ]..sort((a, b) => order[a.id]!.compareTo(order[b.id]!));
      if (shown.isNotEmpty) lines.add((row, shown));
    }
    return (rail: rail, lines: lines);
  }

  /// How a row of the timeline is keyed: its period's kind and first day.
  static String _recapKey(RecapPeriod period) =>
      '${period.kind.name}-${period.first.year}-${period.first.month}-'
      '${period.first.day}';

  /// [period]'s recap icon on [ground], or none where Kapy AI can't make
  /// recaps or the row has no state. A header held at the list's top keys
  /// its copy apart from the row's own.
  Widget? _recapIcon(
    SidebarTimeline timeline,
    RecapPeriod period,
    RecapState? state,
    Color ground, {
    String key = 'recap-icon',
  }) => switch ((timeline.recaps, state)) {
    (final recaps?, final state?) => RecapIcon(
      key: ValueKey('$key-${_recapKey(period)}'),
      period: period,
      state: state,
      maker: recaps.maker,
      hooks: recaps.hooks,
      phone: phone,
      ground: ground,
    ),
    _ => null,
  };

  /// The heading over one group of the Shared list. A tap opens the page of
  /// the first person it names: the owner of a From group, and the first by
  /// name of a group of several, whose page lists the notes they share with
  /// the others too.
  Widget _groupHeading(SidebarNoteGroups groups, String key) {
    final notes = groups.byGroup[key]!;
    final group = groups.shareGroups[key];
    final onOpenPerson = this.onOpenPerson;
    final title =
        group?.title ??
        sharing?.spaceOf(notes.first)?.titleFor(sharing!.userId) ??
        'Shared';
    final present = <String>{
      for (final note in notes)
        for (final person in collaborators[note.id] ?? const []) person.userId,
    };
    final attention = {
      for (final note in notes) ?note.spaceId,
    }.any((id) => sharing?.trust.warningsFor(id).isNotEmpty ?? false);
    final onTap = group == null || onOpenPerson == null
        ? null
        : () => onOpenPerson(group.people.first.email);
    return phone
        ? _PhoneShareHeading(
            key: ValueKey('share-group-$key'),
            group: group,
            title: title,
            count: notes.length,
            present: present,
            attention: attention,
            onTap: onTap,
          )
        : _ShareGroupHeader(
            key: ValueKey('share-group-$key'),
            group: group,
            title: title,
            present: present,
            attention: attention,
            onTap: onTap,
          );
  }

  /// The list beside the spaces rail. On a desktop (KAP-1008) it is one
  /// surface with rows straight on it: the pinned notes as tiles two across,
  /// then grey headings over one-line rows, earlier weeks, months and years
  /// folding into rows of their own. A phone's rows sit in a card a group.
  Widget _buildBesideRail(BuildContext context, double height) {
    final palette = context.palette;
    final groups = _noteGroups;
    final pinned = _shownPinned(groups);
    final rows = <WidgetBuilder>[];
    // A phone's rows swipe; a desktop's sit straight on the list, except in
    // Drawings, whose drawings are cards two to a row.
    final style = phone ? NoteRowStyle.touch : NoteRowStyle.row;
    final gridded = !phone && drawings;
    final desk = !phone && !gridded;
    final touchList = !AppPlatform.hasPointer;
    final margin = phone ? 20.0 : AppSpace.s8;
    final end = margin;
    final onPinnedOnlyChanged = this.onPinnedOnlyChanged;
    final onOpenPinned = phone && !drawings && onPinnedOnlyChanged != null
        ? () => onPinnedOnlyChanged(true)
        : null;

    void gap(double height) => rows.add((_) => SizedBox(height: height));

    // A desktop heading carries its own inset, on its rows' marks. A
    // phone's heading insets itself inside the margin.
    final axis = margin;

    // A desktop's day heading is 12 under the rows over it and 4 over its
    // own, a section's 24 and 4 (KAPY-291); a tablet's 20 and 6.
    final dayAbove = touchList ? 20.0 : AppSpace.s12;
    final headingBelow = touchList ? 6.0 : AppSpace.s4;

    // Where the heading over the day picked sits among the rows, for the list
    // to scroll to while it is too far off to be built.
    int? revealAt;

    // Each open week's, month's and year's rows on a desktop, whose row
    // stays at the list's top while they scroll under it.
    final held = <_Held>[];

    void heading(
      Widget heading, {
      bool onAxis = true,
      double? above,
      double? below,
    }) {
      if (rows.isNotEmpty) {
        gap(above ?? (phone ? 22 : dayAbove));
      } else if (phone) {
        // The first heading sits as far under search as Home's Pinned does.
        gap(12);
      } else if (desk) {
        gap(touchList ? 4 : AppSpace.s4);
      }
      rows.add(
        (_) => Padding(
          padding: EdgeInsets.only(left: onAxis ? axis : margin, right: end),
          child: heading,
        ),
      );
      if (heading is RevealAtTop) revealAt = rows.length - 1;
      gap(below ?? (phone ? 12 : headingBelow));
    }

    // The heading over the day picked in the week, which comes to the top of
    // the list with the room its first heading has, rather than the note
    // under it (headed in [section]).
    Widget revealing(Widget heading, Iterable<Note> notes) {
      final id = revealId;
      if (id == null || !notes.any((note) => note.id == id)) return heading;
      return RevealAtTop(id: id, child: heading);
    }

    // A phone's pinned cards upright: its sideways cards. A day picked never
    // scrolls to one, which sits under Pinned rather than its day.
    Widget pinnedCard(Note note) => _row(
      note,
      shared: sharing != null && note.isShared,
      style: NoteRowStyle.phoneCard,
      reveals: false,
    );

    // A desktop's pinned notes as tiles, two across, with View all under
    // them while there are more than fit (KAP-1008).
    void pinTiles() {
      final tiles = <Widget Function()>[
        for (final pin in notebookPins) () => pin,
        for (final note in pinned)
          () => _row(
            note,
            shared: sharing != null && note.isShared,
            style: NoteRowStyle.tile,
            reveals: false,
          ),
      ];
      if (tiles.isEmpty) return;
      final gapBetween = NotePinTile.gap;
      for (var index = 0; index < tiles.length; index += 2) {
        if (index > 0) gap(gapBetween);
        final pair = tiles.skip(index).take(2).toList();
        rows.add(
          (context) => Padding(
            key: index == 0 ? const ValueKey('sidebar-pins') : null,
            padding: EdgeInsets.only(left: margin, right: end),
            child: Row(
              spacing: gapBetween,
              children: [
                for (final tile in [pair.first, pair.elementAtOrNull(1)])
                  Expanded(child: tile == null ? const SizedBox() : tile()),
              ],
            ),
          ),
        );
      }
      if (pinned.length < groups.pinned.length && onPinnedOnlyChanged != null) {
        gap(AppSpace.s4);
        rows.add(
          (_) => Padding(
            padding: EdgeInsets.only(
              left: margin,
              right: end + NoteListRowFace.padding,
            ),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: ViewAllLink(
                key: const ValueKey('sidebar-view-all-pinned'),
                count: groups.pinned.length,
                onPressed: () => onPinnedOnlyChanged(true),
              ),
            ),
          ),
        );
      }
      gap(AppSpace.s8);
    }

    // A run of notes, [lead] in: on a desktop one row each, straight on the
    // list; in Drawings two cards to a row; on a phone one card a section,
    // built a row at a time so a long folder stays lazy.
    void section(
      Iterable<Note> notes, {
      bool clockOnly = false,
      double lead = 0,
      bool headed = false,
      bool ringsPicked = true,
    }) {
      final list = notes.toList();
      if (gridded) {
        final height = DrawingCardFace.height;
        Widget card(Note note) => _row(
          note,
          shared: sharing != null && note.isShared,
          style: NoteRowStyle.drawingCard,
          clockOnly: clockOnly,
          reveals: !headed,
        );
        for (var index = 0; index < list.length; index += 2) {
          if (index > 0) gap(AppSpace.s16);
          final pair = list.skip(index).take(2).toList();
          rows.add(
            (context) => Padding(
              padding: EdgeInsets.only(left: margin + lead, right: end),
              child: SizedBox(
                height: AppControlMetrics.scaleBar(context, height),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: card(pair.first)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: pair.length > 1
                          ? card(pair.last)
                          : const SizedBox(),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        return;
      }
      Widget note(Note note) => _row(
        note,
        shared: sharing != null && note.isShared,
        style: style,
        clockOnly: clockOnly,
        reveals: !headed,
      );
      // The picked day's notes in a run of rows ringed together (2UVS-0).
      bool picked(int index) =>
          ringsPicked &&
          index >= 0 &&
          index < list.length &&
          (ofPickedDay?.call(list[index]) ?? false);
      if (!phone) {
        for (final (index, each) in list.indexed) {
          rows.add(
            (context) => Padding(
              padding: EdgeInsets.only(left: margin + lead, right: end),
              child: !picked(index)
                  ? note(each)
                  : CustomPaint(
                      foregroundPainter: _CardEdge(
                        context.palette.checkboxBorder,
                        radius: AppRadii.control,
                        first: !picked(index - 1),
                        last: !picked(index + 1),
                        width: 1,
                      ),
                      child: note(each),
                    ),
            ),
          );
        }
        return;
      }
      // A hairline between two rows, from the text to the card's edge, left
      // out beside the open row, whose fill is edge enough. A phone's
      // Drawings and Pinned sit on the page with no card, as boards 20AF-0
      // and 20DM-0 draw them: rows and lines both 20 in from the screen's
      // edges. Shared's people each have a card, as Notes' days do.
      const indent = NoteListRowFace.textStart;
      final bare = drawings || pinnedOnly;
      Color hairline(BuildContext context, int index) =>
          list[index - 1].id == selectedId || list[index].id == selectedId
          ? Colors.transparent
          : bare && context.palette.brightness == Brightness.light
          ? context.palette.controlBorder
          : context.palette.pageBorder;
      const radius = AppRadii.phoneList;
      Widget carded(
        BuildContext context,
        Widget child, {
        bool first = false,
        bool last = false,
        int? index,
      }) {
        if (bare) {
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: margin - indent),
            child: child,
          );
        }
        final slice = ClipRRect(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(first ? radius : 0),
            bottom: Radius.circular(last ? radius : 0),
          ),
          child: ColoredBox(
            color: context.palette.cardBackground,
            child: child,
          ),
        );
        final edged = CustomPaint(
          foregroundPainter: _CardEdge(
            listCardEdge(context.palette).last.color,
            radius: radius,
            first: first,
            last: last,
          ),
          child: slice,
        );
        return Padding(
          padding: EdgeInsets.only(left: margin + lead, right: end),
          child: index == null || !picked(index)
              ? edged
              : CustomPaint(
                  foregroundPainter: _CardEdge(
                    context.palette.checkboxBorder,
                    radius: radius,
                    first: !picked(index - 1),
                    last: !picked(index + 1),
                    width: 1,
                  ),
                  child: edged,
                ),
        );
      }

      for (final (index, each) in list.indexed) {
        if (index > 0) {
          rows.add(
            (context) => carded(
              context,
              Divider(
                height: AppHairline.of(context),
                thickness: AppHairline.of(context),
                indent: indent,
                endIndent: bare ? indent : 0,
                color: hairline(context, index),
              ),
            ),
          );
        }
        rows.add(
          (context) => carded(
            context,
            note(each),
            first: index == 0,
            last: index == list.length - 1,
            index: index,
          ),
        );
      }
    }

    // Home by date on a desktop (KAP-1008): a grey heading over each day's
    // one-line rows, today's and the day the page shows in the secondary
    // grey, a heading over each run of days or folded months, and each
    // earlier month and year folded into a row with its count and its
    // recap. "Earlier this week" folds into a row of its own past
    // [_weekFoldsPast] notes.
    void byDay(SidebarTimeline timeline) {
      final (:rail, :lines) = _onRail(timeline, groups.mine, todayApart: true);
      if (lines.isEmpty) return;
      final openDay = this.openDay;
      final ground = palette.desk.side;
      Widget padded(Widget child) => Padding(
        padding: EdgeInsets.only(left: margin, right: end),
        child: child,
      );
      final week = _week(timeline, rail, lines);
      final weekDays = [
        for (final day in week.days.entries) (day.key, day.value),
      ];
      final weekNotes = weekDays.fold(0, (sum, day) => sum + day.$2.length);
      final weekFolds = week.folds;
      final weekOpen = week.open;
      final opened =
          <({RecapPeriod period, int start, WidgetBuilder header})>[];
      void close(bool Function(RecapPeriod period) ends) {
        while (opened.isNotEmpty && ends(opened.last.period)) {
          final last = opened.removeLast();
          held.add((start: last.start, end: rows.length, header: last.header));
        }
      }

      for (final (row, notes) in lines) {
        close(
          (period) => switch (row) {
            RecapDayRow(day: final first) ||
            RecapGroupRow(
              period: RecapPeriod(:final first),
            ) => !period.contains(first),
            RecapSectionRow() => true,
          },
        );
        switch (row) {
          case RecapDayRow(:final day):
            if (!weekOpen && weekDays.any((each) => each.$1 == day)) continue;
            // Under its month's or year's heading a day needs no month.
            final today = rail.today;
            final label = day == today
                ? 'Today'
                : day == DateTime(today.year, today.month, today.day - 1)
                ? 'Yesterday'
                : SidebarTimestamp.weekdayAndDay(day);
            heading(
              revealing(
                NotesGroupHeading(
                  key: ValueKey(
                    'day-heading-${day.year}-${day.month}-${day.day}',
                  ),
                  label: label,
                  strong: day == today || day == openDay,
                  spoken: [
                    if (day == today) 'Today',
                    SidebarTimestamp.fullDay(day),
                    if (day == openDay) 'selected day',
                    '${notes.length} ${notes.length == 1 ? 'note' : 'notes'}',
                  ].join(', '),
                ),
                notes,
              ),
            );
            section(notes, clockOnly: true, headed: true, ringsPicked: false);
          case RecapGroupRow(
            :final period,
            :final counts,
            :final state,
            :final open,
          ):
            // The row's own keys, 'recap-card-…' and 'recap-icon-…', or
            // its held copy's.
            Widget periodRow(String key) => PeriodFoldRow(
              key: ValueKey('$key-card-${_recapKey(period)}'),
              period: period,
              counts: counts,
              open: open,
              openDay: !open && openDay != null && rail.folds(period, openDay)
                  ? openDay
                  : null,
              thisYear: rail.today.year,
              onToggle: () => timeline.folds.toggle(period),
              icon: _recapIcon(
                timeline,
                period,
                state,
                ground,
                key: '$key-icon',
              ),
            );
            if (open) {
              opened.add((
                period: period,
                start: rows.length,
                // Held only while rows scroll under it, so its foot is
                // marked where they are cut.
                header: (context) => DecoratedBox(
                  decoration: BoxDecoration(
                    color: ground,
                    border: Border(
                      bottom: BorderSide(
                        color: context.palette.desk.line,
                        width: AppHairline.of(context),
                      ),
                    ),
                  ),
                  child: padded(periodRow('recap-held')),
                ),
              ));
            }
            rows.add((_) => padded(periodRow('recap')));
          case RecapSectionRow(:final period, :final state):
            final week = row.thisWeek;
            heading(
              NotesGroupHeading(
                key: ValueKey(
                  'recap-heading-${week
                      ? 'week'
                      : period == null
                      ? 'years'
                      : _recapKey(period)}',
                ),
                label: week
                    ? 'Earlier this week'
                    : recapSectionLabel(
                        period,
                        today: AppPlatform.isDesktop ? rail.today : null,
                      ),
                section: true,
                trailing: week && weekFolds
                    ? null
                    : week
                    ? _recapIcon(
                        timeline,
                        rail.week,
                        rail.stateOf(rail.week),
                        ground,
                      )
                    : period == null
                    ? null
                    : _recapIcon(timeline, period, state, ground),
              ),
              above: rows.isEmpty ? null : (touchList ? 24 : AppSpace.s24),
            );
            if (week && weekFolds) {
              final first = weekDays.last.$1;
              final last = weekDays.first.$1;
              final title =
                  '${SidebarTimestamp.weekdayAndDay(first)} – '
                  '${SidebarTimestamp.weekdayAndDay(last)}';
              Widget weekRow(String key) => PeriodFoldRow(
                key: ValueKey('$key-week-fold'),
                period: rail.week,
                title: title,
                counts: RecapCounts(
                  notes: weekNotes,
                  tasksDone: 0,
                  voiceNotes: 0,
                  voiceMinutes: 0,
                ),
                open: weekOpen,
                openDay:
                    !weekOpen &&
                        openDay != null &&
                        weekDays.any((day) => day.$1 == openDay)
                    ? openDay
                    : null,
                thisYear: rail.today.year,
                onToggle: () => timeline.folds.toggle(rail.week),
                icon: _recapIcon(
                  timeline,
                  rail.week,
                  rail.stateOf(rail.week),
                  ground,
                  key: '$key-icon',
                ),
              );
              if (weekOpen) {
                opened.add((
                  period: rail.week,
                  start: rows.length,
                  header: (context) => DecoratedBox(
                    decoration: BoxDecoration(
                      color: ground,
                      border: Border(
                        bottom: BorderSide(
                          color: context.palette.desk.line,
                          width: AppHairline.of(context),
                        ),
                      ),
                    ),
                    child: padded(weekRow('recap-held')),
                  ),
                ));
              }
              rows.add((_) => padded(weekRow('recap')));
            }
        }
      }
      close((_) => true);
    }

    // Home by date on a phone's timeline rail. Each row carries the gap over
    // it, so the rail runs unbroken from the first node to the list's foot.
    void onRail(SidebarTimeline timeline) {
      final (:rail, :lines) = _onRail(timeline, groups.mine);
      if (lines.isEmpty) return;
      const column = AppTimeline.column;
      // Every heading and card on the rail starts on the note titles' edge.
      final axis = NoteListRowFace.textStart;
      final ground = palette.sidebarColor;
      const keyOf = _recapKey;
      Widget? icon(RecapPeriod period, RecapState? state, Color on) =>
          _recapIcon(timeline, period, state, on);
      void onTheRail(Widget? node, Widget child) {
        rows.add(
          (_) => Padding(
            padding: EdgeInsets.only(left: margin, right: end),
            child: RecapRailRow(node: node, child: child),
          ),
        );
        if (child is RevealAtTop) revealAt = rows.length - 1;
      }

      Widget dayTitle(DateTime day) {
        final (:label, :date) = recapDayWords(day, today: rail.today);
        return RecapDayTitle(label: label, date: date);
      }

      gap(12);
      final start = rows.length;
      for (final (index, (row, notes)) in lines.indexed) {
        switch (row) {
          case RecapDayRow(:final day):
            if (index > 0) gap(8);
            onTheRail(
              RecapNode(
                kind: RecapKind.day,
                ground: ground,
                today: day == rail.today,
              ),
              revealing(
                RecapHeading(
                  key: ValueKey(
                    'recap-heading-day-${day.year}-${day.month}-${day.day}',
                  ),
                  axis: axis,
                  title: dayTitle(day),
                ),
                notes,
              ),
            );
            gap(4);
            section(notes, clockOnly: true, lead: column, headed: true);
          case RecapGroupRow(
            :final period,
            :final counts,
            :final state,
            :final open,
          ):
            if (index > 0) gap(8);
            onTheRail(
              RecapNode(kind: period.kind, ground: ground),
              RecapPeriodCard(
                key: ValueKey('recap-card-${keyOf(period)}'),
                period: period,
                counts: counts,
                open: open,
                axis: axis,
                onToggle: () => timeline.folds.toggle(period),
                icon: icon(
                  period,
                  state,
                  open ? ground : palette.cardBackground,
                ),
              ),
            );
          case RecapSectionRow(:final period, :final state):
            if (index > 0) gap(24);
            onTheRail(
              period == null
                  ? null
                  : RecapNode(kind: period.kind, ground: ground),
              RecapHeading(
                key: ValueKey(
                  'recap-heading-${period == null ? 'years' : keyOf(period)}',
                ),
                axis: axis,
                title: RecapSectionTitle(recapSectionLabel(period)),
                icon: period == null ? null : icon(period, state, ground),
              ),
            );
            gap(4);
        }
      }
      for (var index = start; index < rows.length; index++) {
        final row = rows[index];
        final first = index == start;
        rows[index] = (context) => RecapRailLine(
          x: margin + column / 2,
          start: first
              ? MediaQuery.textScalerOf(context).scale(recapHeadingHeight) / 2
              : 0,
          child: row(context),
        );
      }
    }

    if (_specialMode) {
      section(notes);
      if (hiddenMode) {
        gap(12);
        rows.add(
          (_) => Padding(
            key: const ValueKey('sidebar-hidden-locks-again'),
            padding: const EdgeInsets.fromLTRB(20, 6, 18, 0),
            child: Row(
              children: [
                KapyIcon(hiddenIcon, size: 14, color: palette.textTertiary),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Locks again when you leave Hidden',
                    style: TextStyle(
                      fontSize: AppTypeScale.small,
                      height: 16 / AppTypeScale.small,
                      color: palette.textTertiary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }
    } else if (pinnedOnly) {
      // Every pinned note as a row: under Pinned and All notes on a desktop,
      // and on the Pinned page from View all.
      section(groups.pinned);
    } else if (phone) {
      // Home's Pinned, the one list with View all: up to five cards in a
      // sideways row. Elsewhere, Drawings, Shared or a folder, every pinned
      // note sits over the rest as the list draws it.
      if (notebookCards.isNotEmpty) {
        rows.add(
          (_) => Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 6),
            child: PhonePinnedCards(
              key: const ValueKey('phone-notebook-cards'),
              margin: margin,
              children: notebookCards,
            ),
          ),
        );
      }
      final notebooks = onOpenPinned == null
          ? const <Widget>[]
          : pinnedNotebooks.take(phonePinsShown).toList();
      if (onOpenPinned case final onOpenPinned?
          when pinned.isNotEmpty || notebooks.isNotEmpty) {
        rows.add(
          (_) => Padding(
            // 16 over it with the list's own 4 at the top.
            padding: EdgeInsets.fromLTRB(margin, 12, margin, 10),
            child: Row(
              key: const ValueKey('sidebar-pinned-heading'),
              children: [
                const Expanded(
                  child: PhoneDayHeading(lead: 'Pinned', pin: true),
                ),
                // Grows no further than the header's own controls, so the
                // heading keeps its word at the largest text (KAP-485).
                if (groups.pinned.isNotEmpty)
                  MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.3,
                    child: ViewAllLink(
                      key: const ValueKey('sidebar-view-all-pinned'),
                      phone: true,
                      count: groups.pinned.length,
                      onPressed: onOpenPinned,
                    ),
                  ),
              ],
            ),
          ),
        );
        rows.add(
          (_) => PhonePinnedCards(
            key: const ValueKey('phone-pinned-cards'),
            margin: margin,
            children: [
              ...notebooks,
              for (final note in pinned.take(phonePinsShown - notebooks.length))
                pinnedCard(note),
            ],
          ),
        );
      } else if (pinned.isNotEmpty) {
        heading(const PhoneDayHeading(lead: 'Pinned', pin: true));
        section(pinned);
      }
      // Each person over their notes' card, as Notes heads a day.
      for (final key in groups.groupOrder) {
        heading(_groupHeading(groups, key));
        section(groups.byGroup[key]!);
      }
      if (drawings) {
        // Drawings stay one list under Recent, without a heading a day.
        if (groups.mine.isNotEmpty) {
          heading(
            Semantics(
              header: true,
              child: Text(
                'Recent',
                style: TextRole.body.inColor(palette.textQuiet, touch: false),
              ),
            ),
          );
          section(groups.mine);
        }
      } else if (_timeline case final timeline?) {
        onRail(timeline);
      } else {
        // A day at a time, newest first, under the day the note was last
        // edited, each note giving its time alone, even while others have it
        // open.
        for (final day in _phoneDays(
          groups.mine,
          now: now(),
          displayTime: displayTime,
          ownDay: ownDay,
        )) {
          heading(
            revealing(
              PhoneDayHeading(lead: day.lead, date: day.date),
              day.notes,
            ),
          );
          section(day.notes, clockOnly: true, headed: true);
        }
      }
    } else {
      // Home's and Shared's pinned notes as tiles over the rest (KAP-1008);
      // in Drawings, pinned cards under Pinned, with View all for more than
      // fit.
      if (desk) {
        pinTiles();
      } else if (pinned.isNotEmpty) {
        heading(
          NotesGroupHeading(
            key: const ValueKey('sidebar-pinned-heading'),
            label: 'Pinned',
            trailing:
                pinned.length < groups.pinned.length &&
                    onPinnedOnlyChanged != null
                ? ViewAllLink(
                    key: const ValueKey('sidebar-view-all-pinned'),
                    count: groups.pinned.length,
                    onPressed: () => onPinnedOnlyChanged(true),
                  )
                : null,
          ),
        );
        section(pinned);
      }
      if (pickedLater case (:final day, :final notes) when notes.isNotEmpty) {
        heading(
          revealing(
            NotesGroupHeading(
              key: const ValueKey('sidebar-group-picked-later'),
              label: SidebarTimestamp.dayHeading(
                day,
                today: dayShown(now(), displayTime),
              ).$1,
              strong: day == openDay,
            ),
            notes,
          ),
        );
        section(notes, clockOnly: true, headed: true);
      }
      for (final key in groups.groupOrder) {
        heading(_groupHeading(groups, key), above: AppSpace.s16);
        section(groups.byGroup[key]!);
      }
      if (_timeline case final timeline?) {
        byDay(timeline);
        return _fading(
          context,
          _list(rows, height, revealAt: revealAt, held: held),
        );
      }
      final grouped = groupNotes(
        groups.mine,
        grouping,
        today: dayShown(now(), displayTime),
        displayTime: displayTime,
        firstTag: (note) => TagMarks.of(context, note.id).firstOrNull?.name,
        ownDay: ownDay,
      );
      for (final group in grouped) {
        heading(
          revealing(
            NotesGroupHeading(
              key: ValueKey('sidebar-group-${group.label}'),
              label: group.label,
              detail: group.detail,
              strong: group.day != null && group.day == openDay,
            ),
            group.notes,
          ),
        );
        section(group.notes, clockOnly: group.day != null, headed: true);
      }
    }

    return _fading(context, _list(rows, height, revealAt: revealAt));
  }

  /// How far under the list's top its first heading sits: past the list's
  /// own room, and the room a first heading has over it.
  double get _headingTop => phone ? _listTop + 12 : _listTop + AppSpace.s4;

  double get _listTop => phone ? 4 : 0;

  /// The list of [rows]. A desktop's opens again at its top as View all
  /// swaps it for the pinned notes and back; a pin or an unpin on its own
  /// keeps the list's place.
  Widget _list(
    List<WidgetBuilder> rows,
    double height, {
    int? revealAt,
    List<_Held>? held,
  }) {
    Widget buildList(double overlap) {
      final list = ListView.builder(
        key: ValueKey(!phone && pinnedOnly),
        physics: phone ? const AlwaysScrollableScrollPhysics() : null,
        // A phone's list clears the floating bar and its +.
        padding: EdgeInsets.only(
          top: _listTop + overlap,
          bottom: phone ? 120 : 40,
        ),
        itemCount: rows.length,
        addAutomaticKeepAlives: false,
        itemBuilder: (context, index) => rows[index](context),
      );
      final viewport = !phone
          ? list
          : OverflowBox(
              alignment: Alignment.bottomCenter,
              maxHeight: overlap > 0 ? height : null,
              minHeight: overlap > 0 ? height : null,
              child: ClipPath(
                clipBehavior: overlap > 0 ? Clip.hardEdge : Clip.none,
                clipper: _UnderCall(overlap),
                child: list,
              ),
            );
      return _SeekRow(
        index: revealAt,
        id: revealId,
        inset: _headingTop,
        overlap: overlap,
        child: held == null
            ? viewport
            : _HeldHeaders(held: held, listTop: _listTop, child: viewport),
      );
    }

    if (!phone) return buildList(0);
    return LayoutBuilder(
      builder: (context, box) => buildList(math.max(0, height - box.maxHeight)),
    );
  }

  /// The day [note] was given, when that is a later one, for its row to name.
  DateTime? _laterDay(Note note) {
    final own = ownDay?.call(note);
    return waitsForLaterDay(own, dayShown(now(), displayTime)) ? own : null;
  }

  /// The Folders tab: the folder tree, then the notes in no folder.
  Widget _buildFolders(BuildContext context) {
    final folders = this.folders!;
    return _fading(
      context,
      FoldersTab(
        store: folders.store,
        notes: notes,
        open: folders.open,
        onOpen: folders.onOpen,
        inFront: folders.inFront,
        onTab: folders.onTab,
        header: phoneTiles,
        newFolder: folders.newFolder,
        below: switch (folderBelow) {
          (:final folder, :final notes) => (
            folder: folder,
            notes: notes,
            row: (note) => _row(
              note,
              shared: sharing != null && note.isShared,
              style: NoteRowStyle.touch,
              placeUnder: folder?.id,
            ),
          ),
          null => null,
        },
        noteRow: (note, inset) => _row(
          note,
          shared: sharing != null && note.isShared,
          style: NoteRowStyle.phoneFiled,
          inset: inset,
        ),
      ),
    );
  }

  /// [list] fading out at the foot of the list beside the rail.
  Widget _fading(BuildContext context, Widget list) => FadingFoot(child: list);
}

/// [child], a list, fading into the page's colour over its last 64 points,
/// so its rows run out softly where it ends: beside the rail, and on a
/// phone just over the bar, which then floats over the page alone.
class FadingFoot extends StatelessWidget {
  const FadingFoot({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ground = context.palette.sidebarColor;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 64,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [ground.withValues(alpha: 0), ground],
                  stops: const [0, 0.85],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The keys the note list answers for the note it has highlighted.
///
/// A focus of its own rather than a binding over the whole window, because
/// the same arrows have to go on moving the caret while somebody is typing:
/// the only thing that tells the two apart is where the keyboard is pointed.
/// Pressing anywhere in the list points it here, and the search field above
/// is outside this subtree, so it keeps its own keys untouched.
///
/// Left out on touch, which has no Delete key and would only lose its
/// on-screen keyboard to this.
class _NoteListKeys extends StatefulWidget {
  const _NoteListKeys({
    required this.onMoveSelected,
    required this.onEnterSelected,
    required this.onOpenSelectedInNewTab,
    required this.onArchiveSelected,
    required this.onDeleteSelected,
    required this.onPickAll,
    required this.onExtendPick,
    required this.onEscape,
    required this.archiveShortcut,
    required this.child,
  });

  /// Walks the highlight by one visible row. Negative is up, positive down.
  final ValueChanged<int> onMoveSelected;

  /// ⌘A, or Ctrl+A off a Mac: picks every note in the list. Null where
  /// nothing can be picked, which leaves the chord to whoever else wants it.
  final VoidCallback? onPickAll;

  /// Shift with ↑ or ↓: the picked range one row further that way.
  final ValueChanged<int>? onExtendPick;

  /// Esc in the list: it lets picked notes go, or leaves the Pinned page for
  /// Home. Null otherwise, so Esc goes on to whatever it closes.
  final VoidCallback? onEscape;

  /// Moves focus from the selected row into its editor.
  final VoidCallback? onEnterSelected;

  /// Puts the selected row's note in a tab of its own: ⌘↵, or Ctrl+Enter.
  final VoidCallback? onOpenSelectedInNewTab;

  /// Files the highlighted note away, exactly as its own glyph does. Null
  /// where nothing in the list can be archived.
  final VoidCallback? onArchiveSelected;

  /// Throws it away for good: Archive and Hidden Notes only, behind the
  /// question the menu item asks, unless the reader said not to ask.
  final VoidCallback? onDeleteSelected;

  /// The one press that removes the highlighted note: the same shortcut the
  /// editor answers, so it means one thing wherever the keyboard is. Null
  /// where the reader has cleared it, and then no key removes a note here.
  final ShortcutBinding? archiveShortcut;

  final Widget child;

  @override
  State<_NoteListKeys> createState() => _NoteListKeysState();
}

class _NoteListKeysState extends State<_NoteListKeys> {
  final FocusNode _node = FocusNode(debugLabel: 'Notes list');

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  /// Whether [event] is the archive shortcut, the press this list answers by
  /// removing the note it has picked.
  ///
  /// Never Delete on its own, on any platform. Any press in the list hands it
  /// the keyboard, a click on the note already open included, and nothing on
  /// screen says so: the caret just goes out. A Delete meant for the note's
  /// text then filed the whole note away.
  ///
  /// Only the press, never the repeat: a key held down must not empty the
  /// list.
  bool _removes(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final shortcut = widget.archiveShortcut;
    return shortcut != null &&
        shortcut.activator.accepts(event, HardwareKeyboard.instance);
  }

  /// Bare vertical arrows belong to the list while it holds the keyboard.
  /// Repeats are welcome here: holding an arrow is how long lists are walked.
  static int? _movement(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return null;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isMetaPressed ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed) {
      return null;
    }
    return switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => null,
    };
  }

  /// ⌘↵ on a Mac, Ctrl+Enter elsewhere: a browser's open in a new tab.
  static bool _opensInNewTab(KeyEvent event) {
    if (event is! KeyDownEvent ||
        (event.logicalKey != LogicalKeyboardKey.enter &&
            event.logicalKey != LogicalKeyboardKey.numpadEnter)) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    return (AppPlatform.isMacOS
            ? keyboard.isMetaPressed && !keyboard.isControlPressed
            : keyboard.isControlPressed && !keyboard.isMetaPressed) &&
        !keyboard.isAltPressed &&
        !keyboard.isShiftPressed;
  }

  /// Shift with a vertical arrow, and no other modifier: how far the picked
  /// range grows. Repeats too, as a held arrow walks the list.
  static int? _extension(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return null;
    final keyboard = HardwareKeyboard.instance;
    if (!keyboard.isShiftPressed ||
        keyboard.isMetaPressed ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed) {
      return null;
    }
    return switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => null,
    };
  }

  /// ⌘A on a Mac, Ctrl+A elsewhere, alone.
  static bool _picksAll(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.keyA) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    final command = AppPlatform.isMacOS
        ? keyboard.isMetaPressed && !keyboard.isControlPressed
        : keyboard.isControlPressed && !keyboard.isMetaPressed;
    return command && !keyboard.isShiftPressed && !keyboard.isAltPressed;
  }

  static bool _entersEditor(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowRight) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    return !keyboard.isMetaPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isShiftPressed;
  }

  /// Not past a question the press put on screen: the dialog has the
  /// keyboard until it is answered, and hands it back here itself.
  void _keepFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
        _node.requestFocus();
      }
    });
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (_opensInNewTab(event)) {
      final open = widget.onOpenSelectedInNewTab;
      if (open == null) return KeyEventResult.ignored;
      open();
      _keepFocus();
      return KeyEventResult.handled;
    }

    if (_entersEditor(event)) {
      final enter = widget.onEnterSelected;
      if (enter == null) return KeyEventResult.ignored;
      enter();
      return KeyEventResult.handled;
    }

    final pickAll = widget.onPickAll;
    if (pickAll != null && _picksAll(event)) {
      pickAll();
      return KeyEventResult.handled;
    }

    final extendPick = widget.onExtendPick;
    final extension = _extension(event);
    if (extendPick != null && extension != null) {
      extendPick(extension);
      return KeyEventResult.handled;
    }

    final escape = widget.onEscape;
    if (escape != null &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      escape();
      return KeyEventResult.handled;
    }

    final movement = _movement(event);
    if (movement != null) {
      widget.onMoveSelected(movement);
      // A newly mounted editor may ask for autofocus as the note changes.
      // The arrow came from the list, so leave the keyboard here for the next
      // press instead of turning it into caret movement halfway through.
      _keepFocus();
      return KeyEventResult.handled;
    }

    if (!_removes(event)) return KeyEventResult.ignored;

    // A delete that asks first leaves the keyboard to its question; one the
    // reader told not to ask goes at once, and the next note's editor must
    // not take the keyboard for the next press.
    final delete = widget.onDeleteSelected;
    if (delete != null) {
      delete();
      _keepFocus();
      return KeyEventResult.handled;
    }

    final archive = widget.onArchiveSelected;
    if (archive == null) return KeyEventResult.ignored;
    archive();
    // Archiving the open note moves the caret into whichever note takes its
    // place, which is right when the note was archived from the editor and
    // wrong when the press came from here: the next arrow would move that
    // note's caret instead of walking the list. Asking for the keyboard back
    // afterwards is answered after that, post-frame callbacks running in the
    // order they were asked for.
    _keepFocus();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (!AppPlatform.hasPointer) return widget.child;
    return Focus(
      focusNode: _node,
      // Reached by pressing in the list, never by Tab: a stop in the ring
      // that draws nothing when it arrives is a stop nobody can explain.
      skipTraversal: true,
      onKeyEvent: _onKeyEvent,
      child: Listener(
        // A listener rather than a gesture, so every tap still reaches the
        // row it was aimed at. Taken once the press has reached everything
        // else: the note being typed in lets go of the keyboard when pressed
        // outside of, and that must not undo this. Not past a menu the press
        // put on screen.
        onPointerDown: (_) => scheduleMicrotask(() {
          if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
            _node.requestFocus();
          }
        }),
        child: widget.child,
      ),
    );
  }
}

/// The note-only shape of the grouped list, shared by painting and keyboard
/// navigation so the row above on screen is also the row Arrow Up selects.
class SidebarNoteGroups {
  SidebarNoteGroups({
    required List<Note> notes,
    required Set<String> pinnedNoteIds,
    bool pinnedInPlace = false,
    required Sharing? sharing,
    required bool specialMode,
    SidebarTab? tab,
  }) : pinned = specialMode
           ? const []
           : notes.where((note) => pinnedNoteIds.contains(note.id)).toList(),
       // Behind the tabs the person's own shared notes sit among the rest
       // of theirs, and are gathered under their people only in Shared.
       hasSharedSections = switch (tab) {
         SidebarTab.mine => false,
         SidebarTab.shared => sharing != null && notes.isNotEmpty,
         null => sharing != null && notes.any((note) => note.isShared),
       } {
    final pinnedIds = pinnedInPlace
        ? const <String>{}
        : pinned.map((note) => note.id).toSet();
    final remaining = notes
        .where((note) => !pinnedIds.contains(note.id))
        .toList();
    mine = hasSharedSections
        ? remaining.where((note) => !note.isShared).toList()
        : remaining;
    if (hasSharedSections) {
      // In the order the notes come, so the group with the latest change
      // leads. A note whose people this device cannot name yet keeps to its
      // own space.
      for (final note in remaining) {
        if (!note.isShared) continue;
        final group = sharing?.groupOf(note);
        final key = group?.key ?? 'space:${note.spaceId}';
        shareGroups.putIfAbsent(key, () => group);
        byGroup.putIfAbsent(key, () => []).add(note);
      }
    }
  }

  final List<Note> pinned;
  late final List<Note> mine;

  /// The shared notes under each heading, by [ShareGroup.key], in the order
  /// the headings come.
  final Map<String, List<Note>> byGroup = {};

  /// What each heading names; null for a note in a space nobody else is in
  /// yet, or one this device has not heard about.
  final Map<String, ShareGroup?> shareGroups = {};
  final bool hasSharedSections;

  Iterable<String> get groupOrder => byGroup.keys;

  List<Note> get displayOrder => [
    ...pinned,
    for (final key in groupOrder) ...byGroup[key]!,
    ...mine,
  ];
}

/// The bar over the list while notes are picked, and over the archive at
/// rest: what it holds, then what can be done with it.
///
/// Never over the ordinary notes at rest. A bar that stayed there would be a
/// bar of dangerous buttons over the notes people actually keep.
///
/// Icons rather than words on the right, because the sidebar can be dragged
/// down to 150pt and the count on the left is the part that must stay
/// readable when it is: four at most, and whatever else picked notes can do
/// is in their menu.
class _PickActions extends StatelessWidget {
  const _PickActions({this.label, required this.buttons, this.phone = false});

  /// How many are picked, or null at rest, where the buttons stand alone.
  final String? label;
  final List<Widget> buttons;

  /// On a phone the count starts at the list's margin, over the rows.
  final bool phone;

  static const padding = EdgeInsets.fromLTRB(12, 0, 8, 8);

  /// The count's style over the text around the bar, so that the bar
  /// measures the count in the face it reads in.
  static TextStyle labelStyle(BuildContext context) =>
      DefaultTextStyle.of(context).style.merge(
        TextStyle(
          fontSize: AppTypeScale.small,
          fontWeight: AppWeight.font(AppWeight.regular),
          fontVariations: AppWeight.wght(
            AppWeight.regular,
            size: AppTypeScale.small,
          ),
          color: context.palette.textSecondary,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final label = this.label;
    return Padding(
      padding: phone ? padding.copyWith(left: 20) : padding,
      child: Row(
        children: [
          if (label == null)
            const Spacer()
          else
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: labelStyle(context),
                ),
              ),
            ),
          ...buttons,
        ],
      ),
    );
  }
}

/// The bar across the top of the notes list in the wide window: the name of
/// the space the list is showing and how many notes it holds, its View menu,
/// New note, and the way to put the list away.
///
/// It sits level with the traffic lights over the rail beside it, and like a
/// title bar it drags the window wherever nothing on it is a button.
class SidebarWindowBar extends StatelessWidget {
  const SidebarWindowBar({
    super.key,
    required this.title,
    required this.count,
    this.onCreate,
    required this.onHide,
    this.noun = 'note',
    this.newNoteShortcut,
    this.hideShortcut,
    this.countLabel,
    this.view,
    this.onBack,
    this.onNewNotebook,
    this.createTooltip,
    this.onTitle,
  });

  final String title;

  /// New notebook, before New, over the notebooks' tree: a book with a
  /// plus, so it never reads as New. Null leaves it out.
  final VoidCallback? onNewNotebook;

  /// What New's tooltip says in place of "New note  ⌘N", as "New note in
  /// Trips  ⌘N" while a notebook is open.
  final String? createTooltip;

  /// The title as a link, as "Notebooks" opens the page of all of them.
  final void Function({required bool behind})? onTitle;

  static Widget _dragUnlessPressable({
    required bool pressable,
    required Widget child,
  }) => pressable ? child : WindowDragArea(child: child);

  /// Set on the Pinned list from View all, in Drawings and on a phone on its
  /// side: an arrow before the title goes back, as Esc does, and the count
  /// shows in a [CountBadge].
  final VoidCallback? onBack;

  /// Said after the count in the title's tooltip, as Tasks says "10 tasks
  /// open".
  final String? countLabel;

  /// What the space holds and New makes: a note, or a drawing in Drawings.
  final String noun;

  /// How many notes the space holds, whatever a search has narrowed the list
  /// to.
  final int count;

  /// New, as a + before hide. Null leaves it out, as over Calendar. A
  /// computer leaves both out: they are in the window's row
  /// ([WindowChrome.rowAcross]).
  final VoidCallback? onCreate;
  final VoidCallback onHide;

  /// Named in the + button's tooltip, "New note  ⌘N".
  final ShortcutBinding? newNoteShortcut;
  final ShortcutBinding? hideShortcut;

  /// The list's View menu, left of the +: see [NotesListControls]. Null
  /// leaves it out, as over Tasks, Calendar and the notebooks.
  final Widget? view;

  static const double height = 52;

  /// New's name and chord on hover, as the page's + names it while this bar
  /// is hidden.
  static String newTooltip(String noun, ShortcutBinding? shortcut) =>
      ['New $noun', ?shortcut?.keycapLabel].join('  ');

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hideShortcut = this.hideShortcut;
    final view = this.view;
    final onBack = this.onBack;
    final desktop = AppPlatform.hasPointer;
    final titleStyle = handTitle(
      size: 22,
      line: 28,
      color: palette.textHeading,
    );
    // The title grows with the text only to its largest step, 28, so a name
    // as long as "Notebooks" stays whole beside the buttons.
    final titleScaler = MediaQuery.textScalerOf(
      context,
    ).clamp(maxScaleFactor: 28 / 22);
    // A tablet's buttons keep 8 between their 44 pt targets while the bar
    // has room for its title beside them; narrower, they give up both, so
    // nothing runs off the bar's end.
    // On a computer, New and the way to hide the list are in the window's
    // row, in the same place whether the list shows or not.
    final inRow = WindowChrome.rowAcross;
    final onCreate = inRow ? null : this.onCreate;
    final buttons = [?view, ?onCreate, if (!inRow) onHide].length;
    final touchRow = (onBack == null ? 0 : 52 + 30) + 8 + buttons * 56;
    var tight = false;
    Widget gap() => SizedBox(width: desktop || tight ? 0 : 8);
    // A desktop's three buttons sit 30 apart, the last glyph 13 in from the
    // edge, as the board sets them.
    final extent = desktop ? 30.0 : 32.0;

    final bar = SizedBox(
      height: AppControlMetrics.scaleBar(context, height),
      child: Stack(
        children: [
          const Positioned.fill(
            child: WindowDragArea(child: SizedBox.expand()),
          ),
          Positioned.fill(
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                start: 16,
                end: desktop ? 5 : 16,
              ),
              child: LayoutBuilder(
                builder: (context, box) {
                  tight = !desktop && box.maxWidth - touchRow < 60;
                  return CompactTargets(
                    shrink: tight,
                    child: Row(
                      children: [
                        // Outside the drag region, whose double click would hold
                        // its tap.
                        if (onBack != null) ...[
                          CompactIconButton(
                            key: const ValueKey('sidebar-pinned-back'),
                            tooltip: 'Back to all notes',
                            extent: 24,
                            radius: AppRadii.control,
                            foregroundColor: palette.textSecondary,
                            onPressed: onBack,
                            icon: const KapyIcon(
                              KapyIcons.chevronLeftRounded,
                              size: 16,
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Expanded(
                          // Its own drag region, because text takes the pointer
                          // before the bar's can; but not where the title opens
                          // a page, as the region's double click would hold its
                          // tap.
                          child: _dragUnlessPressable(
                            pressable: onTitle != null,
                            child: Container(
                              padding: EdgeInsets.only(top: desktop ? 4 : 0),
                              alignment: AlignmentDirectional.centerStart,
                              // How many the space holds waits in the tooltip,
                              // which is also what a screen reader hears after the
                              // name: "My notes, 36 notes".
                              child: Tooltip(
                                message: [
                                  count == 1 ? '1 $noun' : '$count ${noun}s',
                                  ?countLabel,
                                ].join(' '),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: switch (onTitle) {
                                        final onTitle? => Semantics(
                                          header: true,
                                          link: true,
                                          onTap: () => onTitle(behind: false),
                                          child: MouseRegion(
                                            cursor: SystemMouseCursors.click,
                                            child: GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onTap: () => onTitle(
                                                behind: clickOpensTabBehind(),
                                              ),
                                              onTertiaryTapUp: (_) =>
                                                  onTitle(behind: true),
                                              child: Text(
                                                title,
                                                key: const ValueKey(
                                                  'sidebar-space-title',
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: titleStyle,
                                                textScaler: titleScaler,
                                              ),
                                            ),
                                          ),
                                        ),
                                        null => Semantics(
                                          header: true,
                                          child: Text(
                                            title,
                                            key: const ValueKey(
                                              'sidebar-space-title',
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: titleStyle,
                                            textScaler: titleScaler,
                                          ),
                                        ),
                                      },
                                    ),
                                    if (onBack != null) ...[
                                      const SizedBox(width: 6),
                                      ExcludeSemantics(
                                        child: UnconstrainedBox(
                                          child: CountBadge(
                                            count,
                                            key: const ValueKey(
                                              'sidebar-space-count',
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (view != null) ...[view, gap()],
                        if (onNewNotebook case final onNewNotebook?) ...[
                          CompactIconButton(
                            key: const ValueKey('sidebar-new-notebook'),
                            tooltip: 'New notebook',
                            extent: extent,
                            radius: AppRadii.control,
                            onPressed: onNewNotebook,
                            icon: KapyIcon(
                              KapyIcons.notebookAdd,
                              size: AppControlMetrics.iconAction,
                            ),
                          ),
                          gap(),
                        ],
                        if (onCreate != null) ...[
                          CompactIconButton(
                            key: const ValueKey('sidebar-new-note'),
                            tooltip:
                                createTooltip ??
                                newTooltip(noun, newNoteShortcut),
                            semanticLabel: 'New $noun',
                            extent: extent,
                            radius: AppRadii.control,
                            onPressed: onCreate,
                            icon: KapyIcon(
                              KapyIcons.addRounded,
                              size: AppControlMetrics.iconAction,
                            ),
                          ),
                          gap(),
                        ],
                        if (!inRow)
                          CompactIconButton(
                            key: const ValueKey('sidebar-hide'),
                            tooltip: hideShortcut == null
                                ? hideListWords
                                : '$hideListWords  ${hideShortcut.keycapLabel}',
                            extent: extent,
                            radius: AppRadii.control,
                            onPressed: onHide,
                            icon: KapyIcon(
                              KapyIcons.menuOpenRounded,
                              size: AppControlMetrics.iconAction,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
    if (onBack == null) return bar;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): onBack},
      child: _TakesFocus(child: bar),
    );
  }
}

/// Takes focus as it appears, so Esc on the Pinned list View all opened goes
/// back to Home rather than to the note that had focus before.
class _TakesFocus extends StatefulWidget {
  const _TakesFocus({required this.child});

  final Widget child;

  @override
  State<_TakesFocus> createState() => _TakesFocusState();
}

class _TakesFocusState extends State<_TakesFocus> {
  final _node = FocusNode(skipTraversal: true);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _node.requestFocus();
    });
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: _node, child: widget.child);
}

/// Invitations waiting for an answer, just under the search field.
///
/// Where they are seen: an invitation used to wait in Settings › Sharing,
/// which nobody opens to find out whether somebody has shared something with
/// them. Accepting from here opens Shared, where the notes arrive.
///
/// Report and Block stay one tap away behind the card's menu, as they are in
/// Settings: an invitation is somebody else's words arriving unasked, and the
/// stores expect the way to refuse them to sit wherever they are shown.
class _Invitations extends StatefulWidget {
  const _Invitations({required this.sharing, this.onJoined});

  final Sharing sharing;

  /// Shows the notes an accepted invitation brings.
  final VoidCallback? onJoined;

  @override
  State<_Invitations> createState() => _InvitationsState();
}

class _InvitationsState extends State<_Invitations> {
  /// The invitation being answered. One at a time, so a second tap cannot
  /// race the first to the server.
  String? _busy;

  Future<void> _act(
    PendingInvite invite,
    Future<void> Function() action, {
    required String waiting,
    required String done,
    bool joins = false,
  }) async {
    if (_busy != null) return;
    setState(() => _busy = invite.token);
    final sharing = widget.sharing;
    final onJoined = widget.onJoined;
    var progress = Toast.showProgress(context, waiting);
    try {
      try {
        await action();
      } on SyncRefusedException catch (error) {
        if (error.code != termsRequiredCode || !mounted) rethrow;
        // Reading the rules is not work in progress, so the spinner stops
        // until they are agreed to and the answer goes through again.
        progress.dismiss();
        final accepted = await showSharingTermsSheet(context, sharing: sharing);
        if (!accepted || !mounted) return;
        progress = Toast.showProgress(context, waiting);
        await action();
      }
      progress.success(done);
      // Answered, the invitation leaves the list and may take this card with
      // it, so the switch does not wait on it being mounted.
      if (joins) onJoined?.call();
    } catch (error) {
      progress.error(describeSharingError(error));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _more(PendingInvite invite, Offset position) async {
    final sharing = widget.sharing;
    final choice = await showKapyContextMenu<String>(
      context: context,
      globalPosition: position,
      items: [
        PopupMenuItem(
          key: ValueKey('invite-report-${invite.token}'),
          value: 'report',
          height: AppControlMetrics.menuRow(),
          child: const Text('Report…'),
        ),
        PopupMenuItem(
          key: ValueKey('invite-block-${invite.token}'),
          value: 'block',
          height: AppControlMetrics.menuRow(),
          // Phones ask first, as the member menu's Block… does.
          child: Text(
            AppPlatform.isMobile
                ? 'Block…'
                : 'Block ${invite.inviterDisplayName}',
          ),
        ),
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case 'report':
        await showReportDialog(
          context,
          sharing: sharing,
          target: ReportTarget.invitation(
            token: invite.token,
            email: invite.invitedBy,
          ),
        );
      case 'block':
        if (AppPlatform.isMobile) {
          final ok = await askFirst(
            context,
            title: 'Block ${invite.inviterDisplayName}?',
            body:
                'They can’t invite you again, and this invitation goes away. '
                'You can unblock them in Settings, under Blocked people.',
            action: 'Block',
          );
          if (ok == null || !mounted) return;
        }
        await _act(
          invite,
          () => sharing.blockPerson(invite.invitedBy),
          waiting: 'Blocking…',
          done: 'Blocked ${invite.inviterDisplayName}',
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final sharing = widget.sharing;
    final desk = AppPlatform.hasPointer;
    return Column(
      key: const ValueKey('sidebar-invitations'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (desk && sharing.invites.isNotEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(
              AppSpace.s8,
              AppSpace.s8,
              AppSpace.s8,
              AppSpace.s4,
            ),
            child: NotesGroupHeading(label: 'Waiting for you', section: true),
          ),
        for (final invite in sharing.invites)
          (desk ? _DeskInvitation.new : _InvitationCard.new)(
            key: ValueKey('sidebar-invite-${invite.token}'),
            invite: invite,
            busy: _busy != null,
            onAccept: () => _act(
              invite,
              () => sharing.acceptInvite(invite.token),
              waiting: 'Joining…',
              done: joinedLine,
              joins: true,
            ),
            onDecline: () => _act(
              invite,
              () => sharing.declineInvite(invite.token),
              waiting: 'Declining…',
              done: 'Invitation declined',
            ),
            onMore: (position) => unawaited(_more(invite, position)),
          ),
      ],
    );
  }
}

/// An invitation in a computer's Shared list (KAP-1008): a row with the
/// sender's initial, what they share and "from Priya", then under it who
/// they are and what they let you do, Accept, Decline, and the menu with
/// Report and Block.
class _DeskInvitation extends StatelessWidget {
  const _DeskInvitation({
    super.key,
    required this.invite,
    required this.busy,
    required this.onAccept,
    required this.onDecline,
    required this.onMore,
  });

  final PendingInvite invite;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final ValueChanged<Offset> onMore;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final who = invite.inviterDisplayName;
    final name = invite.hasGeneratedSpaceName
        ? 'Shared notes'
        : invite.spaceName;
    // The address stays on an invitation: it comes from somebody who may be
    // a stranger, and a name is only what they call themselves.
    final detail = [
      if (invite.invitedByName != null) invite.invitedBy,
      invite.role.accessLabel,
    ].join(' · ');
    final initial = who.trim().isEmpty ? '?' : who.trim()[0].toUpperCase();
    final scale = MediaQuery.textScalerOf(context);
    final indent =
        NoteListRowFace.padding +
        NoteListRowFace.markSlot +
        NoteListRowFace.gap;
    Widget button(
      String label, {
      required Key key,
      required VoidCallback onPressed,
      bool quiet = false,
    }) => TextButton(
      key: key,
      style: TextButton.styleFrom(
        minimumSize: Size(0, scale.scale(28)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.s12),
        backgroundColor: quiet ? palette.desk.control : null,
        foregroundColor: palette.textPrimary,
        textStyle: NoteListRowFace.nameStyle(palette.textPrimary, open: true),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
        ),
      ),
      onPressed: busy ? null : onPressed,
      child: Text(label),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          container: true,
          label: '$who invited you to $name. $detail',
          excludeSemantics: true,
          child: Container(
            constraints: BoxConstraints(
              minHeight: scale.scale(NoteListRowFace.rowHeight),
            ),
            padding: EdgeInsets.symmetric(horizontal: NoteListRowFace.padding),
            child: Row(
              spacing: NoteListRowFace.gap,
              children: [
                Container(
                  width: NoteListRowFace.markSlot,
                  height: NoteListRowFace.markSlot,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.desk.control,
                  ),
                  child: Text(
                    initial,
                    textScaler: TextScaler.noScaling,
                    style: chromeStyle(
                      size: 9,
                      line: 12,
                      weight: AppWeight.medium,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NoteListRowFace.nameStyle(palette.textPrimary),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: scale.scale(120)),
                  child: Text(
                    'from $who',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NoteListRowFace.timeStyle(palette.textTertiary),
                  ),
                ),
              ],
            ),
          ),
        ),
        // The row above already says this to a screen reader.
        ExcludeSemantics(
          child: Padding(
            padding: EdgeInsets.only(
              left: indent,
              right: NoteListRowFace.padding,
            ),
            child: Text(
              detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: NoteListRowFace.timeStyle(palette.textTertiary),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            indent,
            AppSpace.s4,
            NoteListRowFace.padding - 6,
            AppSpace.s8,
          ),
          child: Row(
            spacing: AppSpace.s8,
            children: [
              // Stacked where the sidebar is dragged too narrow for both.
              Expanded(
                child: Wrap(
                  spacing: AppSpace.s8,
                  runSpacing: AppSpace.s4,
                  children: [
                    button(
                      'Accept',
                      key: ValueKey('sidebar-invite-accept-${invite.token}'),
                      onPressed: onAccept,
                      quiet: true,
                    ),
                    button(
                      'Decline',
                      key: ValueKey('sidebar-invite-decline-${invite.token}'),
                      onPressed: onDecline,
                    ),
                  ],
                ),
              ),
              Builder(
                builder: (buttonContext) => CompactIconButton(
                  key: ValueKey('sidebar-invite-more-${invite.token}'),
                  tooltip: 'More',
                  extent: 28,
                  foregroundColor: palette.textSecondary,
                  onPressed: busy
                      ? null
                      : () {
                          final box =
                              buttonContext.findRenderObject() as RenderBox?;
                          onMore(
                            box == null
                                ? Offset.zero
                                : box.localToGlobal(
                                    box.size.bottomRight(Offset.zero),
                                  ),
                          );
                        },
                  icon: KapyIcon(
                    KapyIcons.moreVerticalRounded,
                    size: AppControlMetrics.iconAdornment,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _InvitationCard extends StatelessWidget {
  const _InvitationCard({
    super.key,
    required this.invite,
    required this.busy,
    required this.onAccept,
    required this.onDecline,
    required this.onMore,
  });

  final PendingInvite invite;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final ValueChanged<Offset> onMore;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final who = invite.inviterDisplayName;
    final title = invite.hasGeneratedSpaceName
        ? '$who invited you to share notes'
        : '$who invited you to ${invite.spaceName}';
    // The address stays on an invitation: it comes from somebody who may be
    // a stranger, and a name is only what they call themselves.
    final detail = [
      if (invite.invitedByName != null) invite.invitedBy,
      invite.role.accessLabel,
    ].join(' · ');
    final avatar = 32.0;
    final button = 36.0;
    // A button's text style replaces the theme's rather than adding to it,
    // so the face is named here.
    final label = TextRole.control.style(palette, touch: true);
    final buttonStyle = TextButton.styleFrom(
      minimumSize: Size(0, button),
      tapTargetSize: MaterialTapTargetSize.padded,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      textStyle: label,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
    );
    final initial = who.trim().isEmpty ? '?' : who.trim()[0].toUpperCase();
    // A phone's card stands on the list's edges and rounds as its notes'
    // cards do, its face in line with their titles.
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
        decoration: BoxDecoration(
          color: palette.cardBackground,
          boxShadow: listCardEdge(palette),
          borderRadius: BorderRadius.circular(AppRadii.phoneList),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: avatar,
                  height: avatar,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.textPrimary.withValues(alpha: 0.07),
                  ),
                  child: Text(
                    initial,
                    style: TextStyle(
                      fontSize: 14,
                      height: 18 / 14,
                      fontWeight: AppWeight.font(AppWeight.regular),
                      fontVariations: AppWeight.wght(AppWeight.regular),
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: label.copyWith(color: palette.textPrimary),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextRole.secondary.style(palette, touch: true),
                      ),
                    ],
                  ),
                ),
                Builder(
                  builder: (buttonContext) => CompactIconButton(
                    key: ValueKey('sidebar-invite-more-${invite.token}'),
                    tooltip: 'More',
                    extent: 32,
                    foregroundColor: palette.textSecondary,
                    onPressed: busy
                        ? null
                        : () {
                            final box =
                                buttonContext.findRenderObject() as RenderBox?;
                            onMore(
                              box == null
                                  ? Offset.zero
                                  : box.localToGlobal(
                                      box.size.bottomRight(Offset.zero),
                                    ),
                            );
                          },
                    icon: KapyIcon(
                      KapyIcons.moreVerticalRounded,
                      size: AppControlMetrics.iconAdornment,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Side by side where they fit, stacked where the sidebar is
            // dragged too narrow for both.
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              overflowSpacing: 4,
              spacing: 4,
              children: [
                TextButton(
                  key: ValueKey('sidebar-invite-decline-${invite.token}'),
                  style: buttonStyle.copyWith(
                    foregroundColor: WidgetStatePropertyAll(
                      palette.textSecondary,
                    ),
                  ),
                  onPressed: busy ? null : onDecline,
                  child: const Text('Decline'),
                ),
                TextButton(
                  key: ValueKey('sidebar-invite-accept-${invite.token}'),
                  style: buttonStyle.copyWith(
                    foregroundColor: WidgetStatePropertyAll(
                      palette.textPrimary,
                    ),
                    backgroundColor: KapyTheme.fillStates(
                      palette.textPrimary.withValues(alpha: 0.06),
                      ink: palette.textPrimary,
                      disabled: palette.textPrimary.withValues(alpha: 0.06),
                    ),
                  ),
                  onPressed: busy ? null : onAccept,
                  child: const Text('Accept'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The note list, under whatever invitations are waiting.
///
/// The cards scroll by themselves once they would take more than half the
/// height, so a few invitations in a short window cannot push the list, and
/// the footer under it, off the screen.
class _BelowInvitations extends StatelessWidget {
  const _BelowInvitations({
    required this.invitations,
    required this.child,
    this.top = 0,
  });

  final Widget? invitations;
  final Widget child;

  /// The room over [invitations].
  final double top;

  @override
  Widget build(BuildContext context) {
    final invitations = this.invitations;
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (invitations != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: constraints.maxHeight / 2),
              child: SingleChildScrollView(
                padding: EdgeInsets.only(top: top),
                child: invitations,
              ),
            ),
          Expanded(key: const ValueKey('sidebar-note-list'), child: child),
        ],
      ),
    );
  }
}

/// The regular layout's field at the top of its list. It opens Quick find,
/// which does the searching; the list itself is never narrowed from here.
///
/// The one search a list keeps is the menu's way into Archive, which shows
/// here as [query] with a ✕ that drops it. On a phone and beside the rail
/// the bar at the page's foot finds instead, and [SidebarQueryRow] carries
/// that query.
class SidebarSearchField extends StatelessWidget {
  const SidebarSearchField({
    super.key,
    required this.onSearch,
    this.query = '',
    this.onClear,
    this.placeholder = 'Search',
    this.trailing,
    this.field,
  });

  /// A text field in the well in place of the placeholder, for a page that
  /// narrows its own list as you type, as Kapy AI's chats do. A tap
  /// elsewhere in the well calls [onSearch].
  final Widget? field;

  /// What sits beside the field, outside its own tap area so pressing it
  /// never starts a search: the filter button.
  final Widget? trailing;

  final VoidCallback onSearch;
  final String query;
  final VoidCallback? onClear;
  final String placeholder;

  /// The line the placeholder and field are set on.
  static TextStyle phoneLine(Color color) =>
      TextRole.body.inColor(color, line: 18, touch: true);

  /// How tall the well stands with the room round it at [scaler]: a 40 card
  /// at least, taller as its line grows with the text size, in a 44 target.
  static double phoneExtent(TextScaler scaler) =>
      9 + math.max(40, 8 + scaler.scale(15) * 18 / 15) + 6;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final searching = query.isNotEmpty;
    final trailing = this.trailing;
    final onClear = this.onClear;
    final field = this.field;
    // Inside the field's tap region, so Clear keeps the keyboard up.
    final end = searching && onClear != null
        ? TextFieldTapRegion(
            child: CompactIconButton(
              tooltip: 'Clear search',
              extent: 32,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: palette.textTertiary,
              onPressed: onClear,
              icon: KapyIcon(
                KapyIcons.cancelRounded,
                size: AppControlMetrics.iconAdornment,
              ),
            ),
          )
        : null;
    // The card is 40 tall, as 2MF7-0 draws it, in a 44 pt target, as every
    // touch target is, and grows with the text size rather than cutting the
    // placeholder's letters off.
    final well = MouseRegion(
      cursor: SystemMouseCursors.text,
      child: Padding(
        key: const ValueKey('sidebar-search-target'),
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Container(
          key: const ValueKey('sidebar-search-box'),
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
          decoration: BoxDecoration(
            color: palette.cardBackground,
            borderRadius: BorderRadius.circular(AppRadii.surface),
            boxShadow: listCardEdge(palette),
          ),
          child: Row(
            children: [
              KapyIcon(
                KapyIcons.searchRounded,
                size: 16,
                color: palette.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child:
                    field ??
                    Text(
                      searching ? query : placeholder,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: phoneLine(
                        searching ? palette.textPrimary : palette.textTertiary,
                      ),
                    ),
              ),
              ?end,
            ],
          ),
        ),
      ),
    );
    // The last button's 44 target ends 10 from the edge, so its icon sits
    // within 3 of where 2MF7-0 draws it.
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 7, trailing == null ? 20 : 10, 4),
      child: Row(
        children: [
          Expanded(
            child: field != null
                ? GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onSearch,
                    child: well,
                  )
                : Semantics(
                    button: true,
                    label: searching ? 'Search, $query' : placeholder,
                    child: GestureDetector(
                      key: const ValueKey('sidebar-search-field'),
                      behavior: HitTestBehavior.opaque,
                      onTap: onSearch,
                      child: well,
                    ),
                  ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// The search the ⌘K menu, or a phone's ask bar, carried into Archive,
/// Hidden Notes or Recently deleted, under the list's title beside the rail
/// or on a [phone]: what the list is narrowed to, and Clear search, which
/// drops it.
class SidebarQueryRow extends StatelessWidget {
  const SidebarQueryRow({
    super.key,
    required this.query,
    required this.onClear,
    this.phone = false,
  });

  final String query;
  final VoidCallback onClear;

  /// On a phone's page, in line with its title and its filter chip, and
  /// drawn as that chip is, as wide as its words: a full-width row would
  /// read as a second search field over the ask bar (KAP-1046).
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (phone) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Container(
            key: const ValueKey('sidebar-query'),
            height: 32,
            padding: const EdgeInsets.only(left: 12),
            decoration: BoxDecoration(
              color: palette.tonalBackground,
              border: Border.all(color: palette.tonalKeyBackground),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                KapyIcon(
                  KapyIcons.searchRounded,
                  size: 12,
                  color: palette.tonalKeyText,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Semantics(
                    label: 'Search, $query',
                    excludeSemantics: true,
                    child: Text(
                      query,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: uiStyle(
                        AppTypeScale.small,
                        16,
                        FontWeight.w400,
                        palette.tonalForeground,
                      ),
                    ),
                  ),
                ),
                CompactIconButton(
                  key: const ValueKey('sidebar-query-clear'),
                  tooltip: 'Clear search',
                  extent: 32,
                  foregroundColor: palette.tonalKeyText,
                  onPressed: onClear,
                  icon: const KapyIcon(KapyIcons.closeRounded, size: 12),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 10, 8),
      child: Container(
        key: const ValueKey('sidebar-query'),
        constraints: const BoxConstraints(minHeight: 30),
        padding: const EdgeInsets.only(left: 10),
        decoration: BoxDecoration(
          color: palette.cardBackground,
          borderRadius: BorderRadius.circular(AppRadii.group),
          boxShadow: palette.brightness == Brightness.dark
              ? null
              : listCardEdge(palette),
        ),
        child: Row(
          children: [
            KapyIcon(
              KapyIcons.searchRounded,
              size: 14,
              color: palette.textSecondary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                label: 'Search, $query',
                excludeSemantics: true,
                child: Text(
                  query,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: uiStyle(
                    AppTypeScale.control,
                    15,
                    FontWeight.w400,
                    palette.textPrimary,
                  ),
                ),
              ),
            ),
            CompactIconButton(
              key: const ValueKey('sidebar-query-clear'),
              tooltip: 'Clear search',
              extent: 30,
              foregroundColor: palette.textTertiary,
              onPressed: onClear,
              icon: KapyIcon(
                KapyIcons.cancelRounded,
                size: AppControlMetrics.iconAdornment,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The button beside a phone's search well. It opens the list's filters,
/// and it carries a dot while a filter out of sight narrows the list.
class PhoneFiltersButton extends StatelessWidget {
  const PhoneFiltersButton({
    super.key,
    required this.active,
    required this.onPressed,
    this.tooltip = 'Filters',
  });

  final bool active;
  final VoidCallback onPressed;

  /// What a screen reader and a long press say it does.
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox(
      width: 44,
      height: 44,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Semantics(
            selected: active,
            child: CompactIconButton(
              tooltip: tooltip,
              extent: 44,
              onPressed: onPressed,
              icon: KapyIcon(
                KapyIcons.filterRounded,
                size: 18,
                color: active ? palette.textPrimary : palette.textSecondary,
              ),
            ),
          ),
          if (active)
            Positioned(
              right: 8,
              top: 8,
              child: Container(
                key: const ValueKey('phone-filters-dot'),
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: palette.accent,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// How a [NoteRow] draws its note: the desktop list's row or sticky card
/// beside the spaces rail, a phone's row, or a phone's Folders' note in an
/// open folder ([phoneFiled]).
enum NoteRowStyle { row, tile, drawingCard, phoneCard, touch, phoneFiled }

class _UnderCall extends CustomClipper<Path> {
  const _UnderCall(this.overlap);

  final double overlap;

  @override
  Path getClip(Size size) {
    final width = math.min(
      size.width - 2 * KapyCallInset.margin,
      KapyCallInset.maxWidth,
    );
    final pill = Rect.fromLTWH(
      (size.width - width) / 2,
      KapyCallInset.gap,
      width,
      KapyCallInset.height,
    );
    return Path()
      ..addRRect(
        RRect.fromRectAndRadius(pill.deflate(1), const Radius.circular(30)),
      )
      ..addRect(Rect.fromLTRB(0, overlap, size.width, size.height));
  }

  @override
  bool shouldReclip(_UnderCall oldClipper) => oldClipper.overlap != overlap;
}

/// One row in the note list.
/// A list, [child], scrolled so the [RevealAtTop] in its row at [index]
/// sits [inset] under its top, as its first heading does, or as near as the
/// list's ends allow. While the row is too far off to be built, the list
/// moves near it a frame at a time, judged from the rows that are. Only a
/// new [id] scrolls it again, never the row coming back into view, and not
/// while the heading and the first note under it are both whole on screen
/// already: then the list stays where it is.
class _SeekRow extends StatefulWidget {
  const _SeekRow({
    required this.index,
    required this.id,
    required this.inset,
    required this.overlap,
    required this.child,
  });

  final int? index;
  final String? id;
  final double inset;
  final double overlap;
  final Widget child;

  @override
  State<_SeekRow> createState() => _SeekRowState();
}

class _SeekRowState extends State<_SeekRow> {
  @override
  void initState() {
    super.initState();
    _seek();
  }

  @override
  void didUpdateWidget(_SeekRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.id != oldWidget.id) _seek();
  }

  void _seek([int tries = 8, bool fresh = true]) {
    if (widget.index == null || tries == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final index = widget.index;
      if (!mounted || index == null) return;
      RenderSliverMultiBoxAdaptor? rows;
      ScrollPosition? position;
      var covered = widget.overlap;
      void find(Element element) {
        if (element case StatefulElement(:final ScrollableState state)) {
          position ??= state.position;
        }
        if (element case StatefulElement(:final _HeldHeadersState state)) {
          covered += state.covers;
        }
        if (element.renderObject case final RenderSliverMultiBoxAdaptor list
            when rows == null) {
          rows = list;
          return;
        }
        element.visitChildren(find);
      }

      context.visitChildElements(find);
      final list = rows;
      final at = position;
      final first = list?.firstChild;
      final last = list?.lastChild;
      if (list == null || at == null || first == null || last == null) return;
      final from = list.indexOf(first);
      final to = list.indexOf(last);
      if (index >= from && index <= to) {
        RenderObject? heading;
        void mark(Element element) {
          if (element.widget is RevealAtTop) {
            heading = element.renderObject;
            return;
          }
          if (heading == null) element.visitChildren(mark);
        }

        context.visitChildElements(mark);
        final box = heading;
        final viewport = box == null
            ? null
            : RenderAbstractViewport.maybeOf(box);
        if (box == null || viewport == null) return;
        final top = viewport.getOffsetToReveal(box, 0).offset;
        if (fresh && _whole(viewport, at, top: top, covered: covered)) return;
        final target = top - widget.inset - widget.overlap;
        final clamped = target.clamp(at.minScrollExtent, at.maxScrollExtent);
        if ((at.pixels - clamped).abs() < 0.5) return;
        at.jumpTo(clamped);
        // A lazy list only guesses its length until its foot is laid out, so
        // one cut short at its end goes again once it knows.
        if (clamped != target) _seek(tries - 1, false);
        return;
      }
      final top = list.childScrollOffset(first)!;
      final bottom = list.childScrollOffset(last)! + last.size.height;
      final each = (bottom - top) / (to - from + 1);
      at.jumpTo(
        (index < from
                ? top - (from - index) * each
                : bottom + (index - to - 1) * each)
            .clamp(at.minScrollExtent, at.maxScrollExtent),
      );
      _seek(tries - 1, false);
    });
  }

  /// Whether the heading at [top] and the first note's row under it are
  /// both whole between the list's top, below the [covered] height a held
  /// header takes, and its foot.
  bool _whole(
    RenderAbstractViewport viewport,
    ScrollPosition at, {
    required double top,
    required double covered,
  }) {
    if (top < at.pixels + covered - 0.5) return false;
    ({double start, double end})? first;
    void find(Element element) {
      if (element.widget case MetaData(metaData: NotePickTarget())) {
        if (element.renderObject case final RenderBox row when row.hasSize) {
          final start = viewport.getOffsetToReveal(row, 0).offset;
          if (start >= top && (first == null || start < first!.start)) {
            first = (start: start, end: start + row.size.height);
          }
        }
        return;
      }
      element.visitChildren(find);
    }

    context.visitChildElements(find);
    final end = first?.end;
    return end != null && end <= at.pixels + at.viewportDimension + 0.5;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// [child], the heading of the day picked in the week, which the list puts
/// at its top ([_SeekRow]) for the note [id] it names.
/// An open month's or year's header row and the rows under it, up to [end].
typedef _Held = ({int start, int end, WidgetBuilder header});

/// A desktop's list with the header of the open month or year its top rows
/// belong to held at its top once the header itself has scrolled off, so
/// the dates under it still say which month they are in. The innermost
/// open period wins: a month opened inside a year. It wraps the list with
/// nothing open too, so opening the first card or folding the last keeps the
/// list where it was.
class _HeldHeaders extends StatefulWidget {
  const _HeldHeaders({
    required this.held,
    required this.listTop,
    required this.child,
  });

  final List<_Held> held;
  final double listTop;
  final Widget child;

  @override
  State<_HeldHeaders> createState() => _HeldHeadersState();
}

class _HeldHeadersState extends State<_HeldHeaders> {
  _Held? _shown;
  final _header = GlobalKey();

  /// How much of the list's top the held header covers: none while none is
  /// held.
  double get covers =>
      _shown == null ? 0 : _header.currentContext?.size?.height ?? 0;

  @override
  void didUpdateWidget(_HeldHeaders oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.held != oldWidget.held) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _look());
    }
  }

  /// Which held header the list's top is under, from the rows it has laid
  /// out: the one whose header row starts above the top and whose rows
  /// reach past it.
  void _look() {
    if (!mounted) return;
    RenderSliverMultiBoxAdaptor? list;
    ScrollPosition? position;
    void find(Element element) {
      if (element case StatefulElement(:final ScrollableState state)) {
        position ??= state.position;
      }
      if (element.renderObject case final RenderSliverMultiBoxAdaptor rows) {
        list = rows;
        return;
      }
      if (list == null) element.visitChildren(find);
    }

    context.visitChildElements(find);
    final rows = list;
    _Held? shown;
    if (rows != null) {
      final top = math.max(0, (position?.pixels ?? 0) - widget.listTop);
      var child = rows.firstChild;
      int? first;
      while (child != null) {
        if (rows.childScrollOffset(child)! + child.size.height > top) {
          first = rows.indexOf(child);
          break;
        }
        child = rows.childAfter(child);
      }
      if (first != null) {
        for (final held in widget.held) {
          if (held.start < first &&
              first < held.end &&
              (shown == null || held.start > shown.start)) {
            shown = held;
          }
        }
      }
    }
    if (shown != _shown) setState(() => _shown = shown);
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _look();
        return false;
      },
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (_) {
          _look();
          return false;
        },
        child: Stack(
          children: [
            widget.child,
            if (shown != null)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: KeyedSubtree(
                  key: _header,
                  child: Builder(builder: shown.header),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class RevealAtTop extends StatelessWidget {
  const RevealAtTop({super.key, required this.id, required this.child});

  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class NoteRow extends StatefulWidget {
  const NoteRow({
    super.key,
    required this.note,
    required this.query,
    required this.displayTime,
    required this.selected,
    required this.onTap,
    this.onOpenToSide,
    this.drag,
    this.lifts = false,
    this.holdsToDrag = false,
    this.openElsewhere = false,
    this.changedElsewhere = false,
    this.onPage = false,
    this.revealed = false,
    this.onOpenInNewTab,
    this.tabbed = false,
    this.onShare,
    this.onSaveAsFile,
    this.onArchive,
    this.onRestore,
    this.onPutBack,
    this.onHide,
    this.onUnhide,
    this.onDelete,
    this.deleteLabel = 'Delete note…',
    this.onTogglePin,
    this.archiveShortcut,
    this.pinned = false,
    this.pinMark = false,
    this.shared = false,
    this.sign,
    this.collaborators = const [],
    this.shareGroup,
    this.viewOnly = false,
    this.locked = false,
    this.selecting = false,
    this.checked = false,
    this.onToggleChecked,
    this.onCommandClick,
    this.onPickTo,
    this.pickedActions,
    this.onPickedAction,
    this.style = NoteRowStyle.row,
    this.swipe = false,
    this.theirs = false,
    this.inset = 0,
    this.previews = false,
    this.clockOnly = false,
    this.laterDay,
    this.engine,
    this.now = DateTime.now,
    this.folders,
    this.fileTo,
    this.placeUnder,
    this.cover,
    this.inside,
  });

  final Note note;
  final NoteRowStyle style;

  /// Whether the row slides left, as a phone's list row does, to Pin and
  /// Delete and, all the way across, to Archive.
  final bool swipe;

  /// Whether the note is somebody else's, shared with the reader, so its
  /// delete only takes it out of their notes.
  final bool theirs;

  /// How far in a [NoteRowStyle.phoneFiled] note's
  /// icon sits in the folder tree.
  final double inset;

  /// Whether a desktop's [NoteRowStyle.row] brings back its second line, as
  /// [NoteListRowFace.previews] draws it.
  final bool previews;

  /// Whether the row sits under a heading that already names its day, so it
  /// gives only the time it was last changed, unless others have it open.
  final bool clockOnly;

  /// The later day the note was given, which the row names in place of when
  /// it was changed, as no heading over it does.
  final DateTime? laterDay;

  /// Works out the sum a card or row shows under the title.
  final CalcEngine? engine;

  /// The clock the card's date is told by.
  final DateTime Function() now;
  final String query;
  final DateTime Function(DateTime) displayTime;
  final bool selected;
  final VoidCallback onTap;

  /// Opens the note in a pane beside the focused one: from the menu, with
  /// Option- or Alt-click, and by dragging the row onto the panes.
  final VoidCallback? onOpenToSide;

  /// What dragging the row carries, to the panes or a folder; null where it
  /// doesn't drag.
  final NoteDragData? drag;

  /// Whether the note is already open in a pane other than the focused one.
  final bool openElsewhere;

  /// Whether the note changed elsewhere since it was last open here, which
  /// a desktop's row says with its time.
  final bool changedElsewhere;

  /// A phone's row straight on the page, as Pinned's and Shared's boards
  /// (20DM-0, 21JR-0) draw it: 12 above and below and a regular title.
  final bool onPage;

  /// Whether the row scrolls into view, once, as it comes to this.
  final bool revealed;

  /// Opens the note in a tab of its own behind the one in front: a middle
  /// click and the menu. Null where there are no tabs.
  final VoidCallback? onOpenInNewTab;

  /// Whether the note is open in a tab already, in front or behind.
  final bool tabbed;
  final VoidCallback? onShare;
  final VoidCallback? onSaveAsFile;
  final VoidCallback? onArchive;
  final VoidCallback? onRestore;
  final VoidCallback? onPutBack;
  final VoidCallback? onHide;
  final VoidCallback? onUnhide;

  /// Throws the note away for good, or takes one somebody else shares out of
  /// the reader's notes.
  final VoidCallback? onDelete;

  /// What [onDelete]'s menu item says.
  final String deleteLabel;
  final VoidCallback? onTogglePin;

  /// Whether a hold that then moves lifts the note to carry it, its menu
  /// gone, towards ☰ and a notebook (see [NoteLift]).
  final bool lifts;

  /// Whether a finger takes [drag] up by holding the row, which opens its
  /// menu only when let go where it was held ([NoteDraggable.onHeld]).
  final bool holdsToDrag;

  /// The chord that archives the open note, named in the menu beside the
  /// item that does the same thing. Null leaves the item unannotated.
  final ShortcutBinding? archiveShortcut;

  final bool pinned;

  /// Whether a desktop's row or card carries the pin, where the list shows
  /// its pinned notes among the rest.
  final bool pinMark;

  /// Whether the list is picking notes rather than opening them. Every row
  /// shows a box instead of its actions, and a tap ticks it.
  final bool selecting;

  /// Whether this row is one of the picked ones.
  final bool checked;

  /// Picks the note or lets it go while notes are being picked: what any
  /// click on it does then, with ⌘ or Ctrl or without. On a phone its menu's
  /// Select starts picking with it.
  final VoidCallback? onToggleChecked;

  /// A click with ⌘ (Ctrl off a Mac) while nothing is picked: adds the note
  /// to the picks, with the open note, as Finder does.
  final VoidCallback? onCommandClick;

  /// A click with Shift: picks every note from the last one picked, or the
  /// open one, to this.
  final VoidCallback? onPickTo;

  /// While picking, the menu a right click or long press opens instead of
  /// the note's own, for every picked note with this one among them, and
  /// what was chosen from it, with the row's context and where a picker it
  /// opens goes, or with beside the menu it opens beside, still open. Says
  /// whether that menu closes after.
  final KapyMenu Function(BuildContext context)? pickedActions;
  final Future<bool> Function(
    String value,
    BuildContext context,
    MenuSpot at, {
    bool beside,
  })?
  onPickedAction;

  /// Whether the note is in a shared space, which the row marks so a person
  /// typing knows somebody else can see it.
  final bool shared;

  /// What of the note is out, which the row's sign says.
  final SharedSign? sign;

  /// Whoever else has the note open right now. While anybody does, the row
  /// says who in place of when it was last changed.
  final List<Collaborator> collaborators;

  /// Who a phone's row shows the note is shared with, at the end of its last
  /// line. Null leaves the faces off.
  final ShareGroup? shareGroup;

  /// Somebody else's note that this account may only read, which a phone's
  /// row says on its last line.
  final bool viewOnly;

  /// Whether the note limit holds the note read-only.
  final bool locked;

  /// Where Move to folder… files the note. Null leaves it out of the menu.
  final FolderStore? folders;

  /// Where its menu's Move to notebook… files the note when the row shows
  /// no notebook, so has no [folders].
  final FolderStore? fileTo;

  /// The folder whose notes the row is listed under, so its place line
  /// names only the folders inside that one.
  final String? placeUnder;

  /// The cover of the notebook the note is in, for its mark on a computer's
  /// row and pin ([NoteListRowFace.cover]).
  final NotebookLook? cover;

  /// [NoteListRowFace.inside].
  final String? inside;

  @override
  State<NoteRow> createState() => _NoteRowState();
}

class _NoteRowState extends State<NoteRow> {
  bool _hovering = false;
  Offset? _heldAt;
  bool _lifted = false;

  @override
  void dispose() {
    if (_lifted) NoteLift.cancel();
    super.dispose();
  }

  /// A hold opens the row's menu, or where the note can be carried, waits
  /// to see whether the finger moves: let go in place, the menu opens, as
  /// one opened under the finger would take it from the drag.
  void _held(BuildContext context, LongPressStartDetails details) {
    Haptics.held();
    if (!widget.lifts) {
      unawaited(_showContextMenu(context, details.globalPosition));
      return;
    }
    _heldAt = details.globalPosition;
  }

  /// Past [NotebooksSidebar.liftAfter] the hold lifts the note, which
  /// follows the finger.
  void _heldMoved(BuildContext context, LongPressMoveUpdateDetails details) {
    final at = details.globalPosition;
    if (_lifted) return NoteLift.move(at);
    final from = _heldAt;
    if (from == null || (at - from).distance <= NotebooksSidebar.liftAfter) {
      return;
    }
    _lifted = true;
    NoteLift.start(
      context,
      noteId: widget.note.id,
      title: widget.note.name,
      at: at,
    );
  }

  /// The system took the finger (a back gesture, a call): a lifted note
  /// goes back where it was, with no menu.
  void _lost() {
    _heldAt = null;
    if (!_lifted) return;
    _lifted = false;
    NoteLift.cancel();
  }

  void _letGo(BuildContext context, LongPressEndDetails details) {
    final held = _heldAt;
    _heldAt = null;
    if (!_lifted) {
      if (held != null) unawaited(_showContextMenu(context, held));
      return;
    }
    _lifted = false;
    NoteLift.drop();
  }

  @override
  void initState() {
    super.initState();
    if (widget.revealed) _reveal();
  }

  @override
  void didUpdateWidget(NoteRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revealed && !oldWidget.revealed) _reveal();
  }

  /// Scrolls the list so the row shows, once it is laid out.
  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) unawaited(Scrollable.ensureVisible(context));
  });

  /// Not for a note already on screen: a note is only ever open once, so
  /// beside itself is nowhere it can go.
  bool get _canOpenToSide =>
      widget.onOpenToSide != null &&
      !widget.selecting &&
      !widget.selected &&
      !widget.openElsewhere;

  bool get _canOpenInNewTab =>
      widget.onOpenInNewTab != null && !widget.selecting && !widget.tabbed;

  /// A click opens the note where the focus is. Option- or Alt-click opens it
  /// beside that instead, the way a code editor's file list does. Shift picks
  /// the range from the open note, as a file list does, and while notes are
  /// picked any other click picks too. A click with ⌘ or Ctrl while nothing
  /// is picked starts picking, through [NoteRow.onCommandClick].
  void _open() {
    final keyboard = HardwareKeyboard.instance;
    final pickTo = widget.onPickTo;
    if (pickTo != null && keyboard.isShiftPressed) return pickTo();
    if (widget.selecting) return (widget.onToggleChecked ?? widget.onTap)();
    final commandClick = widget.onCommandClick;
    final command = AppPlatform.isMacOS
        ? keyboard.isMetaPressed
        : keyboard.isControlPressed;
    if (commandClick != null && command && AppPlatform.hasPointer) {
      return commandClick();
    }
    if (_canOpenToSide && keyboard.isAltPressed) {
      widget.onOpenToSide!();
      return;
    }
    widget.onTap();
  }

  KapyMenu _menu() {
    if (widget.selecting) {
      return widget.pickedActions?.call(context) ??
          (heading: null, groups: const []);
    }
    return (heading: null, groups: noteMenuGroups(context, _actions));
  }

  /// What this row's menu offers, by what the list gives it.
  NoteMenuActions get _actions => NoteMenuActions(
    onSelect: widget.onToggleChecked,
    onOpenInNewTab: _canOpenInNewTab ? widget.onOpenInNewTab : null,
    onOpenToSide: _canOpenToSide ? widget.onOpenToSide : null,
    onTogglePin: widget.onTogglePin,
    pinned: widget.pinned,
    folders: widget.folders ?? widget.fileTo,
    onShare: widget.onShare,
    onSaveAsFile: widget.onSaveAsFile,
    onHide: widget.onHide,
    onRestore: widget.onRestore,
    onPutBack: widget.onPutBack,
    onUnhide: widget.onUnhide,
    onArchive: widget.onArchive,
    archiveShortcut: widget.archiveShortcut,
    onDelete: widget.onDelete,
    deleteLabel: widget.deleteLabel,
    deleteCannotUndo: widget.note.isTrashed || widget.theirs,
  );

  String _actionKey(String value) => '$value-note-${widget.note.id}';

  /// The menu as a sheet on a phone: what it acts on, the note's title
  /// unless the menu names its own, over every line of it.
  Future<String?> _showTouchActions(BuildContext context, KapyMenu menu) =>
      showKapyMenuSheet(
        context,
        menu,
        title: widget.note.name,
        key: _actionKey,
      );

  /// While picking, a menu is the picked notes', and the note it was opened
  /// on is one of them: a right click, a long press or an accessibility
  /// action on a row not picked yet picks it first.
  void _joinPicks() {
    if (widget.selecting && !widget.checked) widget.onToggleChecked?.call();
  }

  /// Right-click on desktop, long-press on touch, or the row's More button.
  /// Whether a hold takes the row up rather than opening its menu.
  bool get _heldDrags => widget.holdsToDrag && widget.drag != null;

  Future<void> _showContextMenu(BuildContext context, Offset position) async {
    _joinPicks();
    final menu = _menu();
    if (menu.groups.every((group) => group.isEmpty)) return;

    String? choice;
    var spot = spotAt(position);
    if (AppPlatform.isMobile) {
      choice = await _showTouchActions(context, menu);
    } else {
      // A card is narrower than the menu, so beside the rail the menu keeps
      // to the whole list rather than to the note it belongs to.
      final row =
          (Scrollable.maybeOf(this.context)?.context ?? this.context)
                  .findRenderObject()
              as RenderBox?;
      final rowOrigin = row?.localToGlobal(Offset.zero);
      final preferredBounds = row == null || rowOrigin == null
          ? null
          : Rect.fromLTWH(
              rowOrigin.dx,
              0,
              row.size.width,
              MediaQuery.sizeOf(context).height,
            );
      final note = this.context.findRenderObject() as RenderBox?;
      choice = await showKapyContextMenu<String>(
        context: context,
        globalPosition: position,
        preferredGlobalBounds: preferredBounds,
        avoidGlobalBounds: note == null
            ? null
            : note.localToGlobal(Offset.zero) & note.size,
        items: kapyMenuItems(menu, key: _actionKey),
        onClosed: (placed) => spot = placed,
        minWidth: KapyContextMenuSurface.rowMenuWidth,
        submenus: submenusOf(menu.groups.expand((group) => group)),
        onSubmenu: (choice, beside) =>
            _choose(choice, at: beside, beside: true),
      );
    }
    await _choose(choice, at: spot);
  }

  /// Runs one of the row's menu choices. The menu offers them, and so does the
  /// row itself as accessibility actions, so both go through here. With
  /// [beside], a list it opens goes beside the menu still open at [at]; says
  /// whether that menu closes after.
  Future<bool> _choose(
    String? choice, {
    MenuSpot? at,
    bool beside = false,
  }) async {
    if (!mounted) return true;
    MenuSpot anchor() {
      final box = context.findRenderObject() as RenderBox?;
      return at ??
          spotAt(
            box == null
                ? Offset.zero
                : box.localToGlobal(box.size.bottomRight(Offset.zero)),
          );
    }

    if (widget.selecting) {
      if (choice == null) return true;
      return await widget.onPickedAction?.call(
            choice,
            context,
            anchor(),
            beside: beside,
          ) ??
          true;
    }
    return runNoteMenuChoice(
      context,
      choice,
      noteId: widget.note.id,
      actions: _actions,
      at: anchor,
      beside: beside,
    );
  }

  /// The desktop list's row or card, with its actions button while the
  /// pointer is over it.
  Widget _boardFace({required String? snippet, required bool hasMenu}) {
    final note = widget.note;
    final people = widget.collaborators;
    final drawingRow = widget.style == NoteRowStyle.touch && note.isDrawing;
    final card = widget.style == NoteRowStyle.phoneCard;
    final phoneFiled = widget.style == NoteRowStyle.phoneFiled;
    String stamp({bool clock = true}) => switch (widget.laterDay) {
      final day? => SidebarTimestamp.briefDay(
        day,
        today: dayShown(widget.now(), widget.displayTime),
      ),
      null => SidebarTimestamp.glance(
        note.updatedAt,
        now: widget.now(),
        displayTime: widget.displayTime,
        today: card || drawingRow || phoneFiled,
        clock: clock,
      ),
    };
    final ends = note.trashEndsAt;
    final day =
        card && people.isEmpty && widget.laterDay == null && ends == null
        ? stamp(clock: false)
        : null;
    final live = people.isEmpty
        ? null
        : typingStatusText([
                for (final person in people)
                  if (person.typing) person.name,
              ]) ??
              presenceStatusText([for (final person in people) person.name])!;
    final today = dayShown(widget.now(), widget.displayTime);
    // A phone's row keeps its time and says who is in it on its last line.
    final touch = widget.style == NoteRowStyle.touch;
    final rowStyle = touch || widget.style == NoteRowStyle.row;
    // A row shows a time to come in place of the edit time until it passes.
    final days = rowStyle && ends == null
        ? NoteDayScope.maybeOf(context)
        : null;
    final noteTime = days?.timeOf(note.id);
    final timeDay = noteTime == null ? null : days?.dayOf(note.id);
    final upcoming =
        noteTime != null &&
        timeDay != null &&
        widget.now().isBefore(atMinute(timeDay, noteTime.minute));
    final date = live != null && !touch
        ? live
        : upcoming
        ? listWhen(timeDay, noteTime.minute, today: today)
        : ends != null
        ? SidebarTimestamp.daysLeft(ends, now: widget.now())
        // Under a heading that names the day, a row says only its time, on
        // a phone as on a computer.
        : widget.clockOnly
        ? SidebarTimestamp.clock(widget.displayTime(note.updatedAt))
        : stamp();
    final glance = NoteGlance.of(note, widget.engine);
    final picking = widget.selecting ? widget.checked : null;
    // While picking, what is lit is what is picked: the open note keeps its
    // highlight only once it is one of them.
    final selected = widget.selected && !widget.selecting;
    final ringed = widget.openElsewhere && !widget.selected;
    final lit = _hovering;
    final face = switch (widget.style) {
      NoteRowStyle.phoneCard => PhoneCardFace(
        note: note,
        glance: glance,
        date: date,
        day: day,
        selected: selected,
        locked: widget.locked,
        shared: widget.sign,
        picking: picking,
      ),
      NoteRowStyle.tile => NotePinTile(
        note: note,
        glance: glance,
        selected: selected,
        hovering: lit,
        ringed: ringed,
        picking: picking,
        cover: widget.cover,
      ),
      NoteRowStyle.drawingCard => DrawingCardFace(
        note: note,
        date: date,
        selected: selected,
        hovering: lit,
        ringed: ringed,
        locked: widget.locked,
        shared: widget.sign,
        picking: picking,
      ),
      NoteRowStyle.phoneFiled => PhoneTreeNoteFace(
        note: note,
        inset: widget.inset,
        date: date,
        selected: selected,
      ),
      NoteRowStyle.touch when drawingRow => PhoneDrawingRowFace(
        note: note,
        date: date,
        selected: selected,
        hovering: lit,
        picking: picking,
      ),
      NoteRowStyle.row || NoteRowStyle.touch => NoteListRowFace(
        touch: touch,
        cover: touch ? null : widget.cover,
        inside: touch ? null : widget.inside,
        timeMark: upcoming && (touch || live == null)
            ? (noteTime.alert ? ReminderIcons.bell : KapyIcons.scheduleRounded)
            : null,
        previews: widget.previews,
        timeHidden: hasMenu && _hovering && !touch,
        onPage: widget.onPage,
        note: note,
        glance: glance,
        date: date,
        live: touch ? live : null,
        viewOnly: widget.viewOnly,
        snippet:
            snippet ??
            switch (NoteDayScope.maybeOf(context)?.meetingOf(note.id)) {
              final meeting? => meetingLine(
                meetingMention(meeting, note.name, CalendarRegion.of(context)),
                glance.listed,
              ),
              null => null,
            },
        people: switch (widget.shareGroup) {
          final group? => _SharePeople(group: group),
          null => null,
        },
        place: switch ([
          for (final folder
              in (widget.folders?.tree.pathOfNote(note.id) ?? const <Folder>[])
                  .reversed
                  .takeWhile((folder) => folder.id != widget.placeUnder)
                  .toList()
                  .reversed)
            folder.name,
        ]) {
          final names when names.isNotEmpty => names.join(' › '),
          _ => null,
        },
        selected: selected,
        hovering: lit,
        ringed: ringed,
        locked: widget.locked,
        shared: widget.sign,
        pinned: !touch && widget.pinMark,
        picking: picking,
        changedElsewhere: !touch && widget.changedElsewhere,
      ),
    };
    if (!hasMenu || !_hovering || widget.style == NoteRowStyle.tile) {
      return face;
    }
    // The face keeps the room it has unhovered, so the whole row lights up
    // rather than only as much of it as its words take. On a desktop's row
    // the ⋮ takes the time's place (KAP-1008).
    final row = widget.style == NoteRowStyle.row;
    final oneLine = row && !widget.previews && snippet == null;
    final button = NotePreviewQuiet(
      child: Builder(
        builder: (buttonContext) => _RowAction(
          key: ValueKey('note-actions-${note.id}'),
          icon: KapyIcons.moreVerticalRounded,
          tooltip: 'Note actions',
          onPressed: () => _showActionsFromButton(buttonContext),
        ),
      ),
    );
    return Stack(
      fit: StackFit.passthrough,
      children: [
        face,
        PositionedDirectional(
          top: oneLine
              ? 0
              : row
              ? 5
              : 4,
          bottom: oneLine ? 0 : null,
          end: row ? NoteListRowFace.padding - 4 : 4,
          child: oneLine ? Center(child: button) : button,
        ),
      ],
    );
  }

  void _showActionsFromButton(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    final position = box == null
        ? Offset.zero
        : box.localToGlobal(Offset(box.size.width, box.size.height));
    unawaited(_showContextMenu(context, position));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    // While searching, show the line that actually matched instead of the
    // timestamp, so the reason for the hit remains visible.
    final snippet = widget.query.trim().isEmpty
        ? null
        : widget.note.matchSnippet(widget.query.trim());

    final hasMenu = widget.selecting
        ? widget.pickedActions != null
        : widget.onTogglePin != null ||
              _canOpenToSide ||
              widget.onArchive != null ||
              widget.onRestore != null ||
              widget.onPutBack != null ||
              widget.onHide != null ||
              widget.onUnhide != null ||
              widget.onDelete != null ||
              widget.onShare != null ||
              widget.onSaveAsFile != null;

    final face = _boardFace(
      snippet: snippet,
      hasMenu: hasMenu && !widget.selecting,
    );

    final row = MouseRegion(
      // The row is the main click target in the sidebar; matching the
      // settings rows, which are InkWells and already say so.
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Semantics(
        container: true,
        button: true,
        selected: widget.selecting ? widget.checked : widget.selected,
        // Neither VoiceOver nor TalkBack can right-click or long-press a row
        // to reach its menu, so the menu's choices are actions on the row
        // itself. Same list, and the same pick first, so the two can never
        // drift.
        customSemanticsActions: {
          for (final action in _menu().groups.expand((group) => group))
            CustomSemanticsAction(label: action.label): () {
              _joinPicks();
              unawaited(_choose(action.value));
            },
        },
        child: GestureDetector(
          onTap: _open,
          onSecondaryTapDown: !hasMenu
              ? null
              : (details) => _showContextMenu(context, details.globalPosition),
          onLongPressStart: !hasMenu || _heldDrags
              ? null
              : (details) => _held(context, details),
          onLongPressMoveUpdate: !hasMenu || !widget.lifts
              ? null
              : (details) => _heldMoved(context, details),
          onLongPressEnd: !hasMenu || !widget.lifts
              ? null
              : (details) => _letGo(context, details),
          behavior: HitTestBehavior.opaque,
          child: Listener(
            // A middle click opens the note in a tab behind, as a
            // browser's middle click opens a link, anywhere on the row.
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) {
              if (event.buttons == kMiddleMouseButton && _canOpenInNewTab) {
                widget.onOpenInNewTab!();
              }
            },
            onPointerCancel: (_) => _lost(),
            child: face,
          ),
        ),
      ),
    );
    if (widget.swipe && !widget.selecting) {
      final onTogglePin = widget.onTogglePin;
      final onDelete = widget.onDelete;
      final onArchive = widget.onArchive;
      final onPutBack = widget.onPutBack;
      final danger = Theme.of(context).colorScheme.error;
      return NoteRowSwipe(
        id: widget.note.id,
        actions: [
          if (onTogglePin != null)
            (
              key: 'pin',
              label: widget.pinned ? 'Unpin' : 'Pin',
              icon: KapyIcons.pinOutlined,
              background: palette.controlBackground,
              foreground: palette.textPrimary,
              onPressed: onTogglePin,
            ),
          if (onDelete != null)
            (
              key: 'delete',
              label: widget.theirs
                  ? 'Remove'
                  : widget.note.isTrashed
                  ? 'Delete now'
                  : 'Delete',
              icon: widget.note.isTrashed || widget.theirs
                  ? deleteIcon
                  : trashIcon,
              background: Color.alphaBlend(
                danger.withValues(alpha: KapyTheme.tintDanger),
                palette.paperColor,
              ),
              foreground: palette.dangerText,
              onPressed: onDelete,
            ),
        ],
        full: onArchive != null
            ? (
                key: 'archive',
                label: 'Archive',
                icon: archiveIcon,
                background: palette.controlBackground,
                foreground: palette.textPrimary,
                onPressed: onArchive,
              )
            : onPutBack != null
            ? (
                key: 'put-back',
                label: 'Put back',
                icon: restoreIcon,
                background: palette.controlBackground,
                foreground: palette.textPrimary,
                onPressed: onPutBack,
              )
            : null,
        child: row,
      );
    }
    final previewed = NotePreviewTarget(
      note: widget.note,
      enabled:
          !widget.selected &&
          !widget.openElsewhere &&
          widget.style != NoteRowStyle.touch &&
          widget.style != NoteRowStyle.phoneCard &&
          widget.style != NoteRowStyle.phoneFiled,
      private: widget.locked || widget.note.isHidden,
      folder: widget.folders?.tree.pathOfNote(widget.note.id).lastOrNull?.name,
      now: widget.now,
      displayTime: widget.displayTime,
      child: row,
    );
    // Dragged onto the panes, to open beside a note there or in its place,
    // or onto a folder to file it there.
    return switch (widget.drag) {
      final drag? => NoteDraggable(
        data: drag,
        onHeld: _heldDrags
            ? (at) => unawaited(_showContextMenu(context, at))
            : null,
        child: previewed,
      ),
      null => previewed,
    };
  }
}

/// The single trailing action on a note row.
///
class _RowAction extends StatelessWidget {
  const _RowAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final KapyIconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => CompactIconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    icon: KapyIcon(icon, size: AppControlMetrics.iconAdornment),
    foregroundColor: context.palette.textTertiary,
  );
}

/// Who else is in a note, in as few words as the row has room for.
String? presenceStatusText(List<String> names) => switch (names.length) {
  0 => null,
  1 => '${names[0]} is here',
  2 => '${names[0]} and ${names[1]} are here',
  _ => '${names[0]} and ${names.length - 1} others are here',
};

/// The heading over a group of the Shared list beside the rail (KAP-1008):
/// their faces, ringed while they are in one of the notes, then whose notes
/// they are, "With Priya", in a heading's grey. A phone heads
/// its groups with [_PhoneShareHeading]. The heading opens the page of the
/// person it names in Settings → Sharing, which is where what they can see
/// is changed.
class _ShareGroupHeader extends StatefulWidget {
  const _ShareGroupHeader({
    super.key,
    required this.group,
    required this.title,
    this.present = const {},
    this.attention = false,
    this.onTap,
  });

  /// Null for notes whose people this device cannot name yet.
  final ShareGroup? group;
  final String title;

  /// Everyone in one of its notes right now, by account.
  final Set<String> present;

  /// A member's safety code changed and nobody has looked yet.
  final bool attention;
  final VoidCallback? onTap;

  @override
  State<_ShareGroupHeader> createState() => _ShareGroupHeaderState();
}

class _ShareGroupHeaderState extends State<_ShareGroupHeader> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final brightness = palette.brightness;
    final widget = this.widget;
    final group = widget.group;
    final present = widget.present;
    final onTap = widget.onTap;
    final people = group?.people ?? const <SharePerson>[];
    final heading = Row(
      spacing: AppSpace.s4,
      children: [
        if (widget.attention)
          Tooltip(
            message: "A member's safety code changed",
            child: KapyIcon(
              KapyIcons.warningRounded,
              size: 14,
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        if (people.isNotEmpty)
          AvatarStack(
            keyPrefix: 'share-group-avatar-${group!.key}',
            extent: 16,
            avatars: [
              for (final person in people)
                StackedAvatar(
                  id: person.userId ?? person.email,
                  name: person.name,
                  image: person.image,
                  pending: person.isInvited,
                  highlight: present.contains(person.userId)
                      ? collaboratorColor(person.userId!, on: brightness)
                      : null,
                  tooltip: person.isInvited
                      ? '${person.name}\nInvited'
                      : '${person.name}\n${person.email}',
                ),
            ],
          ),
        Expanded(
          child: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: NotesGroupHeading.style(palette),
          ),
        ),
        if (onTap != null)
          KapyIcon(
            KapyIcons.chevronRightRounded,
            size: 12,
            color: palette.textTertiary,
          ),
      ],
    );
    final here = [
      for (final person in people)
        if (present.contains(person.userId)) person.firstName,
    ];

    return Semantics(
      header: true,
      button: onTap != null,
      onTap: onTap,
      label: [
        widget.title,
        ?presenceStatusText(here),
        if (widget.attention) "A member's safety code changed",
      ].join('. '),
      child: ExcludeSemantics(
        child: MouseRegion(
          cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              constraints: BoxConstraints(
                minHeight: MediaQuery.textScalerOf(
                  context,
                ).scale(NotesGroupHeading.height),
              ),
              padding: EdgeInsets.symmetric(
                horizontal: NoteListRowFace.padding,
              ),
              decoration: BoxDecoration(
                color: _hovering && onTap != null ? palette.desk.hover : null,
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
              child: heading,
            ),
          ),
        ),
      ),
    );
  }
}

class _IconButton extends StatelessWidget {
  const _IconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final KapyIconData icon;
  final String tooltip;

  /// Null greys the button out rather than removing it, so a bar of actions
  /// keeps its shape while some of them have nothing to act on.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return CompactIconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: KapyIcon(icon, size: AppControlMetrics.iconAction),
      foregroundColor: onPressed == null
          ? context.palette.textTertiary
          : context.palette.textSecondary,
    );
  }
}

/// A day's notes on a phone's list, newest day first, under the heading
/// [SidebarTimestamp.phoneDay] gives the day. Days are counted by calendar
/// date, so a change of clocks never moves a note to another day, and a note
/// stamped later than now joins today's. A note given a later day stays out
/// until that day comes.
List<({String? lead, String date, List<Note> notes})> _phoneDays(
  List<Note> notes, {
  required DateTime now,
  required DateTime Function(DateTime) displayTime,
  DateTime? Function(Note note)? ownDay,
}) {
  final today = dayShown(now, displayTime);
  final days = <DateTime, List<Note>>{};
  for (final note in notes) {
    final own = ownDay?.call(note);
    if (waitsForLaterDay(own, today)) continue;
    final day = noteDay(note, displayTime, ownDay: own);
    // An edit from a clock ahead of this one counts as today's.
    (days[day.isAfter(today) ? today : day] ??= []).add(note);
  }
  final order = days.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final day in order)
      if (SidebarTimestamp.phoneDay(day, now: today) case (
        :final lead,
        :final date,
      ))
        (lead: lead, date: date, notes: days[day]!),
  ];
}

/// Who a shared note on a phone's row is open to: a face for each person,
/// with their initial, and an envelope for anyone who has not joined yet.
class _SharePeople extends StatelessWidget {
  const _SharePeople({required this.group});

  final ShareGroup group;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    const extent = 16.0;
    const step = extent - 5;
    final people = group.people.take(3).toList();
    Widget face(SharePerson person) => Container(
      width: extent,
      height: extent,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.controlBackground,
        shape: BoxShape.circle,
        border: Border.all(color: palette.paperColor, width: 1.5),
      ),
      child: person.isInvited
          ? KapyIcon(KapyIcons.mailOutlined, size: 9, color: palette.textMuted)
          : Text(
              (person.name.trim().isEmpty ? person.email : person.name.trim())
                      .characters
                      .firstOrNull
                      ?.toUpperCase() ??
                  '?',
              textScaler: TextScaler.noScaling,
              style: chromeStyle(
                size: 9,
                line: 10,
                weight: 600,
                color: palette.textPrimary,
              ),
            ),
    );
    return Semantics(
      label: group.title,
      child: ExcludeSemantics(
        child: SizedBox(
          width: extent + (people.length - 1) * step,
          height: extent,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final (index, person) in people.indexed.toList().reversed)
                Positioned(
                  key: ValueKey('share-face-${person.email}'),
                  left: index * step,
                  child: face(person),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The heading over one person's card on a phone's Shared page, as Notes
/// heads a day's: their faces as a shared note's bar draws them, ringed in
/// their colour while they are in one of its notes, their names in the
/// list's heading style, and under them in the time's quieter ink which way
/// the notes go and how many. The whole row opens that person in Settings →
/// Sharing, with a › on the card's edge, as View all has. A group this
/// device cannot name yet has its words alone. A changed safety code puts a
/// clay mark before the ›.
class _PhoneShareHeading extends StatelessWidget {
  const _PhoneShareHeading({
    super.key,
    required this.group,
    required this.title,
    required this.count,
    required this.present,
    required this.attention,
    required this.onTap,
  });

  final ShareGroup? group;
  final String title;

  /// How many of its notes the list shows under it.
  final int count;
  final Set<String> present;
  final bool attention;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final group = this.group;
    final onTap = this.onTap;
    final people = group?.people ?? const <SharePerson>[];
    final name = group?.names ?? title;
    final line = group?.line(count);
    final here = [
      for (final person in people)
        if (present.contains(person.userId)) person.firstName,
    ];
    // The faces and the › stay level with the name and the first line under
    // it, however many lines a narrow column wraps that line to.
    final scaler = MediaQuery.textScalerOf(context);
    final lead = scaler.scale(22) + (line == null ? 0 : 2 + scaler.scale(16));
    Widget level(Widget child, {double least = 0}) => SizedBox(
      height: math.max(lead, least),
      child: Center(child: child),
    );
    return Semantics(
      header: true,
      button: onTap != null,
      onTap: onTap,
      label: [
        name,
        ?line,
        ?presenceStatusText(here),
        if (attention) "A member's safety code changed",
      ].join('. '),
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            alignment: Alignment.centerLeft,
            // In line with the words in the card under it.
            padding: const EdgeInsets.only(left: NoteListRowFace.textStart),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                if (people.isNotEmpty)
                  level(
                    least: 32,
                    AvatarStack(
                      keyPrefix: 'share-face',
                      extent: 32,
                      maxAvatars: 3,
                      ring: palette.sidebarColor,
                      avatars: [
                        for (final person in people)
                          StackedAvatar(
                            id: person.email,
                            name: person.name,
                            image: person.image,
                            pending: person.isInvited,
                            highlight: present.contains(person.userId)
                                ? collaboratorColor(
                                    person.userId!,
                                    on: palette.brightness,
                                  )
                                : null,
                          ),
                      ],
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    spacing: 2,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _phoneHeadingStyle(palette),
                      ),
                      if (line != null)
                        // Wraps rather than cut, so a narrow column still
                        // says who is to join; its names stop at "and N
                        // others".
                        Text(
                          line,
                          style: TextRole.meta.inColor(
                            palette.textTertiary,
                            tabular: true,
                            line: 16,
                            touch: true,
                          ),
                        ),
                    ],
                  ),
                ),
                if (attention)
                  level(
                    KapyIcon(
                      KapyIcons.errorOutlined,
                      size: 14,
                      color: palette.clay,
                    ),
                  ),
                if (onTap != null)
                  level(
                    KapyIcon(
                      KapyIcons.chevronRightRounded,
                      size: 14,
                      color: palette.textTertiary,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A day's heading over its card on a phone's list: "Today" firm in the
/// text's own colour, then the date smaller and a grey quieter. A day with
/// no name is headed by its date alone. Folders heads its notes in no folder
/// with it too (M02): the words alone. Pinned leads with its pin.
class PhoneDayHeading extends StatelessWidget {
  const PhoneDayHeading({
    super.key,
    required this.lead,
    this.date,
    this.pin = false,
  });

  final String? lead;
  final String? date;
  final bool pin;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      header: true,
      label: [?lead, ?date].join(', '),
      excludeSemantics: true,
      child: Padding(
        // In line with the words in the card under it.
        padding: const EdgeInsets.only(left: 16),
        child: Row(
          key: const ValueKey('phone-day-heading'),
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          spacing: 6,
          children: [
            // Centred on the label's line, which large text makes taller.
            if (pin)
              SizedBox(
                height: MediaQuery.textScalerOf(context).scale(17) * 22 / 17,
                child: Center(
                  child: KapyIcon(
                    KapyIcons.pinOutlined,
                    size: 18,
                    color: palette.textPrimary,
                  ),
                ),
              ),
            if (lead case final lead?)
              Flexible(
                child: Text(
                  lead,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _phoneHeadingStyle(palette),
                ),
              ),
            // Only the lead gives way, so a short date or count never takes
            // half the row from it at large text (KAP-485).
            if (date case final date?)
              Flexible(
                flex: lead == null ? 1 : 0,
                child: Text(
                  date,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: lead == null
                      ? _phoneHeadingStyle(palette)
                      : chromeStyle(
                          size: 15,
                          line: 22,
                          weight: AppWeight.regular,
                          color: palette.textTertiary,
                          tabular: true,
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The ring round one slice of a list group's card: its sides, and its
/// rounded top or foot where the slice is the card's first or last row.
class _CardEdge extends CustomPainter {
  const _CardEdge(
    this.color, {
    required this.radius,
    required this.first,
    required this.last,
    this.width = 0.5,
  });

  final Color color;
  final double radius;
  final bool first;
  final bool last;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final ring = width;
    canvas.clipRect(
      Rect.fromLTRB(
        -ring,
        first ? -ring : 0,
        size.width + ring,
        last ? size.height + ring : size.height,
      ),
    );
    final top = Radius.circular(first ? radius + ring / 2 : 0);
    final foot = Radius.circular(last ? radius + ring / 2 : 0);
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        Rect.fromLTRB(
          0,
          first ? 0 : -radius,
          size.width,
          last ? size.height : size.height + radius,
        ).inflate(ring / 2),
        topLeft: top,
        topRight: top,
        bottomLeft: foot,
        bottomRight: foot,
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = ring
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_CardEdge old) =>
      old.color != color ||
      old.width != width ||
      old.radius != radius ||
      old.first != first ||
      old.last != last;
}

/// A phone Home's pinned notes: cards in a row that scrolls sideways, two in
/// full on screen and a sliver of the next, saying there is more.
class PhonePinnedCards extends StatelessWidget {
  const PhonePinnedCards({
    super.key,
    required this.margin,
    required this.children,
  });

  /// The list's own margin, which the first card lines up with.
  final double margin;
  final List<Widget> children;

  /// Between two cards, across and down.
  static const double gap = 10;

  /// How much of the third card shows past the second.
  static const double peek = 37;

  /// A card's width in a row [width] wide: two cards and the next one's
  /// sliver after the margin, 158 on a 393 phone (2MF7-0). With [large] text one card
  /// takes the room of two, so its title keeps its words (KAP-468). When all
  /// [count] cards fit, they share the row up to its far margin instead. In
  /// the [regular] layout's list column a card keeps about a phone's width,
  /// 160 in the column sideways and 150 upright, so the column's edge cuts
  /// through the next card's title (p-E-0).
  static double cardWidth(
    double width,
    double margin, {
    required int count,
    bool large = false,
    bool regular = false,
  }) {
    if (regular && !large) return width >= 300 ? 160 : 150;
    final across = large ? 1 : 2;
    if (count <= across) {
      return (width - 2 * margin - (across - 1) * gap) / across;
    }
    return (width - margin - across * gap - peek) / across;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = cardWidth(
        constraints.maxWidth,
        margin,
        count: children.length,
        large: PhoneCardFace.largeText(context),
        regular: windowLayout(context) == WindowLayout.regular,
      );
      return SizedBox(
        height: PhoneCardFace.height(context),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: margin),
          itemCount: children.length,
          separatorBuilder: (_, _) => const SizedBox(width: gap),
          itemBuilder: (_, index) =>
              SizedBox(width: width, child: children[index]),
        ),
      );
    },
  );
}

/// A section heading on a phone's list: Pinned, Today, a day.
TextStyle _phoneHeadingStyle(CalcPalette palette) =>
    TextRole.heading.style(palette, tabular: true, touch: true);

/// A phone list's title: the space's name large, its count small and quiet
/// beside it (M02, M03), in Home's header frame ([PhoneTitleBar]) so a tab
/// or page switched to keeps the title's line, S and the search under it.
class PhoneListTitle extends StatelessWidget {
  const PhoneListTitle({
    super.key,
    required this.title,
    this.count,
    this.onBack,
    this.trailing,
    this.handwritten = false,
    this.onMenu,
    this.menuDot = false,
    this.onMore,
    this.onRenamed,
  });

  final String title;

  /// While set, the title is a field renaming the page's notebook, which
  /// gets what it says once Return or a tap elsewhere ends it.
  final ValueChanged<String>? onRenamed;

  /// ☰ before the title, which opens the notebooks sidebar, with Shared's
  /// dot on it; null for none.
  final VoidCallback? onMenu;
  final bool menuDot;

  /// Set for a tab's own title, Folders' and Kapy AI's: handwritten at
  /// Home's Notes size, as Refine D sets a phone's screen titles.
  final bool handwritten;

  /// Left out where the page counts nothing, as Folders does.
  final int? count;

  /// Set for a page reached from Home or Folders, such as Shared or
  /// Drawings: its arrow goes back.
  final VoidCallback? onBack;

  /// At the row's end, such as the S that opens Settings.
  final Widget? trailing;

  /// ··· before [trailing], with where it sits, for the page's own menu,
  /// such as a notebook's actions.
  final ValueChanged<Rect>? onMore;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final style = handwritten
        ? handTitle(size: 30, line: 36, color: palette.textHeading)
        : uiStyle(
            AppTypeScale.spaceTitle,
            32,
            FontWeight.w600,
            palette.textHeading,
          );
    if (onRenamed case final onRenamed?) {
      return _bar(
        palette,
        NotebookNameField(initial: title, style: style, onDone: onRenamed),
      );
    }
    final heading = Semantics(
      header: true,
      label: count == null ? title : '$title, $count',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Flexible(
            child: Text(
              title,
              key: const ValueKey('phone-list-title'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 6),
            Text(
              '$count',
              style: TextRole.body.inColor(
                palette.textQuiet,
                line: 16,
                tabular: true,
                touch: false,
              ),
            ),
          ],
        ],
      ),
    );
    return _bar(palette, PhoneFilterTitle(child: heading));
  }

  Widget _bar(CalcPalette palette, Widget heading) {
    final onBack = this.onBack;
    final onMenu = this.onMenu;
    final back = onBack == null
        ? null
        : IconButton(
            key: const ValueKey('page-back'),
            tooltip: 'Back',
            onPressed: onBack,
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            padding: EdgeInsets.zero,
            color: palette.textPrimary,
            icon: KapyIcon(KapyIcons.arrowBackRounded, size: 22),
          );
    final menu = onMenu == null
        ? null
        : SidebarMenuButton(onPressed: onMenu, dot: menuDot);
    return PhoneTitleBar(
      leading: back != null && menu != null
          ? Row(mainAxisSize: MainAxisSize.min, children: [back, menu])
          : back ?? menu,
      // Home's titles are 44 tall to tap, their words a quarter of the way
      // down the room that leaves them: the same box puts this one on their
      // line.
      title: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Align(
          alignment: const AlignmentDirectional(-1, -0.5),
          heightFactor: 1,
          child: heading,
        ),
      ),
      trailing: [
        if (onMore case final onMore?)
          Builder(
            builder: (button) => IconButton(
              key: const ValueKey('page-list-more'),
              tooltip: 'More',
              onPressed: () {
                final box = button.findRenderObject()! as RenderBox;
                onMore(box.localToGlobal(Offset.zero) & box.size);
              },
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
              padding: EdgeInsets.zero,
              color: palette.textPrimary,
              icon: KapyIcon(KapyIcons.moreHorizontalRounded, size: 22),
            ),
          ),
        ?trailing,
      ],
    );
  }
}
