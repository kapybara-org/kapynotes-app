import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/platform.dart';
import 'local_store.dart';

enum ShortcutAction {
  openApp,
  newNoteAnywhere,
  openMenuBarPanel,
  newNote,
  findNotes,
  findInNote,
  newTask,
  newDrawing,
  showNotes,
  showNotebooks,
  showTasks,
  showCalendar,
  showDrawings,
  showShared,
  showArchive,
  goBack,
  goForward,
  newNoteInNewTab,
  nextTab,
  previousTab,
  closeTab,
  reopenTab,
  splitEditor,
  focusFirstPane,
  focusSecondPane,
  focusThirdPane,
  toggleSidebar,
  focusMode,
  toggleHiddenFolder,
  toggleResults,
  toggleAlwaysOnTop,
  toggleKapyAi,
  newKapyChat,
  kapyAiLargeView,
  deleteNote,
  printNote,
  exportNote,
  openSettings,
  zoomIn,
  zoomOut,
  resetZoom,
  openCamera,
  insertImage,
  insertVideo,
  insertFile,
  cycleTextStyle,
  formatBold,
  formatItalic,
  formatStrikethrough,
  formatCode,
  formatLink,
  formatBullets,
  formatChecklist,
  recordVoiceNote,
  pasteAsPlainText,
  importNotes,
}

extension ShortcutActionCopy on ShortcutAction {
  String get label => switch (this) {
    ShortcutAction.openApp => 'Open Kapy Notes',
    ShortcutAction.newNoteAnywhere => 'New note from anywhere',
    ShortcutAction.openMenuBarPanel => 'Menu bar panel',
    ShortcutAction.newNote => 'New note',
    ShortcutAction.findNotes => 'Search',
    ShortcutAction.findInNote => 'Find in note',
    ShortcutAction.newTask => 'New task',
    ShortcutAction.newDrawing => 'New drawing',
    ShortcutAction.showNotes => 'Go to Notes',
    ShortcutAction.showNotebooks => 'Go to Notebooks',
    ShortcutAction.showTasks => 'Go to Tasks',
    ShortcutAction.showCalendar => 'Go to Calendar',
    ShortcutAction.showDrawings => 'Go to Drawings',
    ShortcutAction.showShared => 'Go to Shared',
    ShortcutAction.showArchive => 'Go to Archive',
    ShortcutAction.goBack => 'Go back',
    ShortcutAction.goForward => 'Go forward',
    ShortcutAction.newNoteInNewTab => 'New note in a new tab',
    ShortcutAction.nextTab => 'Next tab',
    ShortcutAction.previousTab => 'Previous tab',
    ShortcutAction.closeTab => 'Close tab',
    ShortcutAction.reopenTab => 'Reopen closed tab',
    ShortcutAction.splitEditor => 'Split view',
    ShortcutAction.focusFirstPane => 'Focus pane 1',
    ShortcutAction.focusSecondPane => 'Focus pane 2',
    ShortcutAction.focusThirdPane => 'Focus pane 3',
    ShortcutAction.toggleSidebar =>
      AppPlatform.isDesktop ? 'Toggle list' : 'Toggle notes list',
    ShortcutAction.focusMode => 'Focus mode',
    ShortcutAction.toggleHiddenFolder => 'Show Hidden Notes',
    ShortcutAction.toggleResults => 'Toggle results',
    ShortcutAction.toggleAlwaysOnTop => 'Keep window on top',
    ShortcutAction.toggleKapyAi => 'Open or close Kapy AI',
    ShortcutAction.newKapyChat => 'New Kapy AI chat',
    ShortcutAction.kapyAiLargeView => 'Kapy AI large view',
    ShortcutAction.deleteNote => 'Archive current note',
    ShortcutAction.printNote => 'Print',
    ShortcutAction.exportNote => 'Save as a file',
    ShortcutAction.openSettings => 'Open settings',
    ShortcutAction.zoomIn => 'Zoom in',
    ShortcutAction.zoomOut => 'Zoom out',
    ShortcutAction.resetZoom => 'Reset zoom',
    ShortcutAction.openCamera => 'Open the camera',
    ShortcutAction.insertImage => 'Add an image',
    ShortcutAction.insertVideo => 'Add a video',
    ShortcutAction.insertFile => 'Attach a file',
    ShortcutAction.cycleTextStyle => 'Cycle text style',
    ShortcutAction.formatBold => 'Bold',
    ShortcutAction.formatItalic => 'Italic',
    ShortcutAction.formatStrikethrough => 'Strikethrough',
    ShortcutAction.formatCode => 'Inline code',
    ShortcutAction.formatLink => 'Link',
    ShortcutAction.formatBullets => 'Bulleted list',
    ShortcutAction.formatChecklist => 'Checklist',
    ShortcutAction.recordVoiceNote => 'Record a voice note',
    ShortcutAction.pasteAsPlainText => 'Paste as plain text',
    ShortcutAction.importNotes => 'Import notes',
  };

  String get description => switch (this) {
    ShortcutAction.openApp => 'Show or hide Kapy Notes from anywhere',
    ShortcutAction.newNoteAnywhere => 'Open a blank note from anywhere',
    ShortcutAction.openMenuBarPanel => 'Open the menu bar panel from anywhere',
    ShortcutAction.newNote => 'Create and focus a blank note',
    ShortcutAction.findNotes =>
      'Find notes, tasks and drawings, or make one, from anywhere',
    ShortcutAction.findInNote =>
      'Find words in the note you are in, and step through each one',
    ShortcutAction.newTask => 'Add a task from anywhere',
    ShortcutAction.newDrawing => 'Start a blank drawing from anywhere',
    ShortcutAction.showNotes => 'Open your notes',
    ShortcutAction.showNotebooks => 'Open your notebooks',
    ShortcutAction.showTasks => 'Open Tasks',
    ShortcutAction.showCalendar => 'Open Calendar',
    ShortcutAction.showDrawings => 'Open Drawings',
    ShortcutAction.showShared => 'Open the notes shared with you',
    ShortcutAction.showArchive => 'Open Archived Notes',
    ShortcutAction.goBack => 'Show the note you had open before',
    ShortcutAction.goForward => 'Go forward again after going back',
    ShortcutAction.newNoteInNewTab =>
      'Start a note in a tab of its own at the end of the row',
    ShortcutAction.nextTab =>
      'Move to the open tab on the right, or from the last back to the first',
    ShortcutAction.previousTab =>
      'Move to the open tab on the left, or from the first round to the last',
    ShortcutAction.closeTab =>
      'Close the tab you are in. Its note stays in the list',
    ShortcutAction.reopenTab => 'Bring back closed tabs, the last one first',
    ShortcutAction.splitEditor =>
      'Open a pane beside this note, for up to three side by side',
    ShortcutAction.focusFirstPane => 'Move the keyboard to the leftmost pane',
    ShortcutAction.focusSecondPane => 'Move the keyboard to the second pane',
    ShortcutAction.focusThirdPane => 'Move the keyboard to the third pane',
    ShortcutAction.toggleSidebar => 'Show or hide the notes list on the left',
    ShortcutAction.focusMode =>
      'Hide everything around the note, or bring it all back',
    ShortcutAction.toggleHiddenFolder =>
      'Open Notes with the Hidden filter on, asking for the PIN or '
          'system lock first',
    ShortcutAction.toggleResults =>
      'Show or hide the results at the ends of calculating lines',
    ShortcutAction.toggleAlwaysOnTop =>
      'Float the window over other apps, or let it fall behind again',
    ShortcutAction.toggleKapyAi =>
      'Ask about your notes in a panel beside the page, or put it away',
    ShortcutAction.newKapyChat =>
      'Start a new Kapy AI chat about the note you are in, ready to type',
    ShortcutAction.kapyAiLargeView =>
      'Make Kapy AI large, with your chats and drafts beside the chat, or go '
          'back to the panel',
    ShortcutAction.deleteNote =>
      'Move the note you are editing to Archived Notes, or delete it for good '
          'if it is already there',
    ShortcutAction.printNote =>
      'Print the note you are in, or save it as a PDF',
    ShortcutAction.exportNote =>
      'Save the note you are in as a PDF, Word document, Markdown or plain text',
    ShortcutAction.openSettings => 'Open Settings',
    ShortcutAction.zoomIn => 'Make everything in the window one step larger',
    ShortcutAction.zoomOut => 'Make everything in the window one step smaller',
    ShortcutAction.resetZoom => 'Return the window to its usual size',
    ShortcutAction.openCamera => 'Take a photo or record a video for the note',
    ShortcutAction.insertImage => 'Choose a picture or take a photo',
    ShortcutAction.insertVideo => 'Choose a video to play in the note',
    ShortcutAction.insertFile =>
      'Attach any file to open on your other devices',
    ShortcutAction.cycleTextStyle =>
      'Switch between Text, Heading, and Subtitle',
    ShortcutAction.formatBold => 'Toggle bold on the selection or new text',
    ShortcutAction.formatItalic => 'Toggle italic on the selection or new text',
    ShortcutAction.formatStrikethrough =>
      'Strike through the selection, in Markdown',
    ShortcutAction.formatCode =>
      'Set the selection as inline code, in Markdown',
    ShortcutAction.formatLink =>
      'Link the selected words to an address. Only while text is selected',
    ShortcutAction.formatBullets =>
      'Toggle a bulleted list on the current lines',
    ShortcutAction.formatChecklist => 'Toggle a checklist on the current lines',
    ShortcutAction.recordVoiceNote =>
      'Start recording into this note, or stop the one running',
    ShortcutAction.pasteAsPlainText =>
      'Paste only the words, without the formatting they came with',
    ShortcutAction.importNotes => 'Bring in notes and tasks from other apps',
  };

  /// Registered with the operating system rather than the widget tree, so it
  /// answers while another app is in front — and can be refused outright if
  /// something else already holds the chord.
  bool get isGlobal => switch (this) {
    ShortcutAction.openApp ||
    ShortcutAction.newNoteAnywhere ||
    ShortcutAction.openMenuBarPanel => true,
    _ => false,
  };
}

@immutable
class ShortcutBinding {
  const ShortcutBinding({
    required this.logicalKey,
    required this.physicalKey,
    this.meta = false,
    this.control = false,
    this.alt = false,
    this.shift = false,
  });

  final LogicalKeyboardKey logicalKey;
  final PhysicalKeyboardKey physicalKey;
  final bool meta;
  final bool control;
  final bool alt;
  final bool shift;

  bool get hasModifier => meta || control || alt || shift;

  SingleActivator get activator => SingleActivator(
    logicalKey,
    meta: meta,
    control: control,
    alt: alt,
    shift: shift,
  );

  String get keyLabel {
    if (logicalKey == LogicalKeyboardKey.space) return 'Space';
    if (logicalKey == LogicalKeyboardKey.tab) return 'Tab';
    // A Mac has one key with delete written on it, and it is the one every
    // other keyboard calls Backspace. Naming it Backspace in a pane on a Mac
    // sends the reader looking for a key that is not there.
    if (logicalKey == LogicalKeyboardKey.backspace) {
      return AppPlatform.isMacOS ? 'Delete' : 'Backspace';
    }
    if (logicalKey == LogicalKeyboardKey.delete) {
      return AppPlatform.isMacOS ? 'Forward Delete' : 'Delete';
    }
    if (logicalKey == LogicalKeyboardKey.backslash) return r'\';
    final label = logicalKey.keyLabel.trim();
    return label.isEmpty
        ? (physicalKey.debugName ?? 'Key')
        : label.toUpperCase();
  }

  /// The binding as a keycap, a tooltip or a sentence names it: ⌘F, and ⌃⌥⇧⌘
  /// in the order a Mac's menus list them, with ⌫ and ⌦ for its two delete
  /// keys as they print them too, or Ctrl+F elsewhere.
  String get keycapLabel {
    if (AppPlatform.isMacOS) {
      return [
        if (control) '⌃',
        if (alt) '⌥',
        if (shift) '⇧',
        if (meta) '⌘',
        switch (logicalKey) {
          LogicalKeyboardKey.backspace => '⌫',
          LogicalKeyboardKey.delete => '⌦',
          _ => keyLabel,
        },
      ].join();
    }
    return [
      if (control) 'Ctrl',
      if (alt) 'Alt',
      if (shift) 'Shift',
      if (meta) AppPlatform.isLinux ? 'Super' : 'Win',
      keyLabel,
    ].join('+');
  }

  /// The modifier names someone might type to find this chord, beside the
  /// glyphs [keycapLabel] prints: Cmd or Command on a Mac where it prints ⌘.
  List<String> get modifierWords {
    final mac = AppPlatform.isMacOS;
    return [
      if (control) ...['Ctrl', 'Control'],
      if (alt) ...[mac ? 'Option' : 'Alt', if (mac) 'Alt'],
      if (shift) 'Shift',
      if (meta)
        ...mac ? ['Cmd', 'Command'] : [AppPlatform.isLinux ? 'Super' : 'Win'],
    ];
  }

  Map<String, Object?> toJson() => {
    'logicalKey': logicalKey.keyId,
    'physicalKey': physicalKey.usbHidUsage,
    'meta': meta,
    'control': control,
    'alt': alt,
    'shift': shift,
  };

  static ShortcutBinding? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final logicalId = raw['logicalKey'];
    final physicalId = raw['physicalKey'];
    if (logicalId is! num || physicalId is! num) return null;
    final logical = LogicalKeyboardKey.findKeyByKeyId(logicalId.toInt());
    final physical = PhysicalKeyboardKey.findKeyByCode(physicalId.toInt());
    if (logical == null || physical == null) return null;
    return ShortcutBinding(
      logicalKey: logical,
      physicalKey: physical,
      meta: raw['meta'] == true,
      control: raw['control'] == true,
      alt: raw['alt'] == true,
      shift: raw['shift'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ShortcutBinding &&
      other.logicalKey == logicalKey &&
      other.physicalKey == physicalKey &&
      other.meta == meta &&
      other.control == control &&
      other.alt == alt &&
      other.shift == shift;

  @override
  int get hashCode =>
      Object.hash(logicalKey, physicalKey, meta, control, alt, shift);
}

class ShortcutPrefs extends ChangeNotifier {
  ShortcutPrefs(this._store) {
    // Settings can be painted while the on-disk store is still opening. The
    // shipped defaults are a safe answer for that brief window; [load] then
    // replaces them with the user's saved choices and notifies listeners.
    _bindings = {
      for (final action in ShortcutAction.values) action: ?defaultFor(action),
    };
  }

  static const String _key = 'shortcuts.v1';

  /// What a deliberately cleared shortcut looks like on disk.
  ///
  /// A missing entry cannot mean this: an action added in a later version is
  /// missing from every file written before it existed, and those installs
  /// must get its default rather than nothing. So "the user removed this" is
  /// written down, in a word rather than as an absence.
  static const String _unbound = 'unbound';

  /// Where the saved map lists the actions the person put back on a default
  /// since retired. No action has this name.
  static const String _repickedKey = 'repicked';

  final LocalStore _store;

  /// Only the actions that have a key. An action missing from here is one the
  /// user cleared, which is why [bindingFor] can answer null.
  late Map<ShortcutAction, ShortcutBinding> _bindings;

  /// Actions on a retired default because the person picked it again, which
  /// [load] must not mistake for an install that never moved off it.
  Set<ShortcutAction> _repicked = {};

  void load() {
    final raw = _store.data[_key];
    final saved = raw is Map ? raw : const <Object?, Object?>{};
    _bindings = {
      for (final action in ShortcutAction.values)
        if (_saved(saved, action) != _unbound)
          action:
              ?ShortcutBinding.fromJson(_saved(saved, action)) ??
              defaultFor(action),
    };
    final repicked = saved[_repickedKey];
    _repicked = {
      for (final action in ShortcutAction.values)
        if (repicked is List && repicked.contains(action.name)) action,
    };

    // Changing the default alone would only reach new installs. Anyone still
    // carrying a superseded binding never chose it — it was simply what
    // shipped — so move them across and write it back once. A binding they
    // actually picked, even an unlucky one, is theirs to keep.
    var migrated = false;
    for (final action in ShortcutAction.values) {
      final current = _bindings[action];
      if (current == null ||
          _repicked.contains(action) ||
          !_supersededDefaults(action).contains(current)) {
        continue;
      }
      final replacement = defaultFor(action);
      // Unless something else already answers to the new default. An old
      // default that still works beats two actions on one chord — and a
      // system-wide one would swallow the other's key outright. Link's K is
      // the exception: it is Search's now, so with Shift+K taken as well,
      // Link waits in Settings with no key rather than take K back.
      if (replacement == null || conflictFor(action, replacement) != null) {
        if (action == ShortcutAction.formatLink &&
            conflictFor(action, current) != null) {
          _bindings.remove(action);
          migrated = true;
        }
        continue;
      }
      _bindings[action] = replacement;
      migrated = true;
    }

    // An action newer than the saved shortcuts starts on its default, unless
    // a key the person set already answers to it. That key stays theirs, and
    // the new action waits in Settings with none.
    if (raw is Map) {
      for (final action in ShortcutAction.values) {
        final binding = _bindings[action];
        if (binding == null || _saved(saved, action) != null) continue;
        if (conflictFor(action, binding) == null) continue;
        _bindings.remove(action);
        migrated = true;
      }
    }
    if (migrated) {
      _persist();
      return;
    }

    notifyListeners();
  }

  /// What [saved] holds for [action]. Close tab was Close pane until there
  /// were tabs, Next tab and Previous tab were Next note and Previous note
  /// until they stepped through the tabs, and Focus mode was Just the note
  /// in 1.37.0, on the same keys.
  static Object? _saved(Map<Object?, Object?> saved, ShortcutAction action) =>
      saved[action.name] ??
      switch (action) {
        ShortcutAction.closeTab => saved['closePane'],
        ShortcutAction.nextTab => saved['nextNote'],
        ShortcutAction.previousTab => saved['previousNote'],
        ShortcutAction.focusMode => saved['justTheNote'],
        _ => null,
      };

  /// The defaults [action] has shipped with and since given up.
  ///
  /// A method rather than a constant because the answer depends on the host
  /// platform, which tests override.
  static List<ShortcutBinding> _supersededDefaults(ShortcutAction action) {
    final useMeta = AppPlatform.isMacOS;
    return switch (action) {
      ShortcutAction.openApp => [
        // 1.0.0: Cmd/Ctrl+Shift+Space, which is also 1Password's Quick
        // Access. Registration went to whichever app asked first, and it was
        // rarely this one.
        ShortcutBinding(
          logicalKey: LogicalKeyboardKey.space,
          physicalKey: PhysicalKeyboardKey.space,
          meta: useMeta,
          control: !useMeta,
          shift: true,
        ),
        // Then Option+Cmd+X and Ctrl+Shift+X, which other apps spend on
        // their own shortcuts. See [defaultFor].
        ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyX,
          physicalKey: PhysicalKeyboardKey.keyX,
          meta: useMeta,
          control: !useMeta,
          alt: useMeta,
          shift: !useMeta,
        ),
        // Then Shift+Option+Cmd+X and Alt+Shift+X, one modifier away from
        // strikethrough.
        ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyX,
          physicalKey: PhysicalKeyboardKey.keyX,
          meta: useMeta,
          alt: true,
          shift: true,
        ),
      ],
      // Option+Cmd+N and Ctrl+Shift+N: Finder's New Smart Folder, Explorer's
      // New folder, a browser's private window.
      ShortcutAction.newNoteAnywhere => [
        ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyN,
          physicalKey: PhysicalKeyboardKey.keyN,
          meta: useMeta,
          control: !useMeta,
          alt: useMeta,
          shift: !useMeta,
        ),
      ],
      // Cmd+Shift+Delete and Ctrl+Shift+Delete: a chord chosen to collide
      // with nothing, which is also a chord nobody reaches for. Anyone who
      // still carries it never picked it, so they are moved to the key their
      // machine already uses for this. See [defaultFor].
      ShortcutAction.deleteNote => [
        ShortcutBinding(
          logicalKey: useMeta
              ? LogicalKeyboardKey.backspace
              : LogicalKeyboardKey.delete,
          physicalKey: useMeta
              ? PhysicalKeyboardKey.backspace
              : PhysicalKeyboardKey.delete,
          meta: useMeta,
          control: !useMeta,
          shift: true,
        ),
      ],
      // Cmd/Ctrl+F, when this was the sidebar's find field, which Find in
      // note answers to now. Then Cmd/Ctrl+Shift+F, while Cmd/Ctrl+K was
      // Link's alone. Search is back on K, Link is on Shift+K, and Shift+F
      // stays as Search's second key. See [defaultFor] and [searchAlias].
      ShortcutAction.findNotes => [
        ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyF,
          physicalKey: PhysicalKeyboardKey.keyF,
          meta: useMeta,
          control: !useMeta,
        ),
        searchAlias,
      ],
      // Cmd/Ctrl+K, which Search shared while words were selected. A new
      // note's title is selected as the caret lands in it, so K there made a
      // link rather than opening Search. See [defaultFor].
      ShortcutAction.formatLink => [
        ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyK,
          physicalKey: PhysicalKeyboardKey.keyK,
          meta: useMeta,
          control: !useMeta,
        ),
      ],
      // Cmd/Ctrl+Shift+T until there were tabs, which is what every tabbed
      // app reopens a closed tab with. See [defaultFor].
      ShortcutAction.toggleAlwaysOnTop => [
        ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyT,
          physicalKey: PhysicalKeyboardKey.keyT,
          meta: useMeta,
          control: !useMeta,
          shift: true,
        ),
      ],
      // Cmd/Ctrl+T, which New note in a new tab answers to now.
      ShortcutAction.cycleTextStyle => [
        ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyT,
          physicalKey: PhysicalKeyboardKey.keyT,
          meta: useMeta,
          control: !useMeta,
        ),
      ],
      // Cmd+H on a Mac, which the app menu's Hide answers to in every other
      // Mac app. See [defaultFor].
      ShortcutAction.toggleHiddenFolder => [
        if (useMeta)
          const ShortcutBinding(
            logicalKey: LogicalKeyboardKey.keyH,
            physicalKey: PhysicalKeyboardKey.keyH,
            meta: true,
          ),
      ],
      // The first notes-list default. Cmd/Ctrl+S is a better fit because
      // every note saves itself and there is no manual Save to displace.
      ShortcutAction.toggleSidebar => [
        ShortcutBinding(
          logicalKey: LogicalKeyboardKey.backslash,
          physicalKey: PhysicalKeyboardKey.backslash,
          meta: useMeta,
          control: !useMeta,
        ),
      ],
      _ => const [],
    };
  }

  /// The key [action] answers to, or null where the user has cleared it.
  ///
  /// Nullable on purpose: every caller has to decide what an action with no
  /// key does, and the compiler is a better reminder than a comment. Callers
  /// that only want to say the shortcut out loud drop the mention; callers
  /// that bind keys leave the entry out of the map entirely.
  ShortcutBinding? bindingFor(ShortcutAction action) => _bindings[action];

  /// The binding a tooltip, label or keycap names: none without a pointer,
  /// because a phone's screen keyboard has none of these keys.
  ShortcutBinding? hintFor(ShortcutAction action) =>
      AppPlatform.hasPointer ? _bindings[action] : null;

  ShortcutAction? conflictFor(
    ShortcutAction action,
    ShortcutBinding candidate,
  ) {
    for (final entry in _bindings.entries) {
      if (entry.key == action || entry.value != candidate) continue;
      return entry.key;
    }
    return null;
  }

  /// Search's second key, Shift+F beside Find in note's F, which it was on
  /// from 1.35.0 until K came back. Only the default has it: a person who
  /// moved Search, or cleared it, is left with the key they chose, and one
  /// who gave Shift+F to something else keeps that.
  static ShortcutBinding get searchAlias => ShortcutBinding(
    logicalKey: LogicalKeyboardKey.keyF,
    physicalKey: PhysicalKeyboardKey.keyF,
    meta: AppPlatform.isMacOS,
    control: !AppPlatform.isMacOS,
    shift: true,
  );

  /// [searchAlias] while Search is still on its default and nothing else holds
  /// that chord, otherwise null.
  ShortcutBinding? get findNotesAlias {
    final alias = searchAlias;
    return bindingFor(ShortcutAction.findNotes) ==
                defaultFor(ShortcutAction.findNotes) &&
            conflictFor(ShortcutAction.findNotes, alias) == null
        ? alias
        : null;
  }

  void update(ShortcutAction action, ShortcutBinding binding) {
    if (_bindings[action] == binding) return;
    _bindings[action] = binding;
    if (_supersededDefaults(action).contains(binding)) {
      _repicked.add(action);
    } else {
      _repicked.remove(action);
    }
    _persist();
  }

  /// Leaves [action] with no key at all. The action stays reachable wherever
  /// it has a button; it simply stops answering the keyboard.
  void clear(ShortcutAction action) {
    if (_bindings.remove(action) == null) return;
    _persist();
  }

  void resetAll() {
    _bindings = {
      for (final action in ShortcutAction.values) action: ?defaultFor(action),
    };
    _repicked = {};
    _persist();
  }

  void _persist() {
    _store.putNow(_key, {
      for (final action in ShortcutAction.values)
        action.name: _bindings[action]?.toJson() ?? _unbound,
      _repickedKey: [for (final action in _repicked) action.name],
    });
    notifyListeners();
  }

  static ShortcutBinding _section(
    LogicalKeyboardKey logical,
    PhysicalKeyboardKey physical,
  ) => ShortcutBinding(
    logicalKey: logical,
    physicalKey: physical,
    meta: AppPlatform.isMacOS,
    alt: true,
  );

  /// Null for an action that ships with no key.
  static ShortcutBinding? defaultFor(ShortcutAction action) {
    final useMeta = AppPlatform.isMacOS;
    return switch (action) {
      // Registered system-wide, so for as long as this app runs, every other
      // app loses the chord: its own shortcut there simply stops working. The
      // bar is therefore "nothing else uses it", not "nothing here does".
      //
      // macOS: Shift+Option+Cmd, which no system shortcut, Services item or
      // common app menu binds to L (RStudio's Unfold Selected and Lightroom
      // Classic's select command are the ones found). Option+Cmd alone was
      // the previous pair and is crowded: +X is Xcode's Pull, and +N is
      // Finder's New Smart Folder, IntelliJ's Inline and Arc's Little Arc,
      // which Arc also holds system-wide. Control stays out because
      // Control+Option is VoiceOver's own modifier (VO-X opens its Activity
      // Chooser, VO-N its notifications), and without Cmd, Option and
      // Option+Shift type characters.
      //
      // Windows: Alt+Shift. Win chords are the OS's. Ctrl+Alt is what AltGr
      // sends on international layouts, so a global Ctrl+Alt+X would fire
      // whenever a Polish or German user typed a character in that layer.
      // Ctrl+Shift is where apps keep their own shortcuts: Ctrl+Shift+X was
      // VS Code's Extensions, Slack's strikethrough and Teams' compose box.
      // What claims Alt+Shift+L is narrow: Eclipse's Extract Local Variable
      // and a handful of tools' own bindings.
      //
      // Untested: Left Alt+Shift on its own is Windows' switch-language chord,
      // and fires on release. Whether a letter RegisterHotKey swallows still
      // cancels it has not been tried on a machine with two input languages.
      //
      // L because no shortcut inside the app uses it on any platform. A
      // system-wide chord one modifier away from one of the app's own is a
      // slip waiting to happen: X, its letter until 1.35.x, sat beside
      // strikethrough, and reaching for that with Alt or Option instead of
      // Ctrl or Cmd hid the window mid-sentence.
      ShortcutAction.openApp => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyL,
        physicalKey: PhysicalKeyboardKey.keyL,
        meta: useMeta,
        alt: true,
        shift: true,
      ),
      // The summon shortcut's sibling, and the second and last one the OS
      // hears. It carries the same modifiers so that learning one teaches the
      // other, over N because that is the letter every app already spends on
      // "new".
      //
      // Which is also why N is the contested letter. Shift+Option+Cmd+N takes
      // only menu items inside other apps — Photoshop's new layer without the
      // dialog, a tab in Mail's viewer window, Xcode's new playground. Alt+
      // Shift+N takes Word's Merge a Document, Photoshop's Normal blend mode
      // and Eclipse's New menu. The pair it replaced took far more: Finder's
      // New Smart Folder and Arc's Little Arc on the Mac, Explorer's New folder
      // and Chrome's and Edge's private windows on Windows.
      ShortcutAction.newNoteAnywhere => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyN,
        physicalKey: PhysicalKeyboardKey.keyN,
        meta: useMeta,
        alt: true,
        shift: true,
      ),
      // The third of the family, over Space because it summons. None of
      // macOS' own Space chords (⌘, ⌥⌘, ⌃, ⌃⌥, ⌃⌘) nor the usual summon
      // defaults (1Password's ⇧⌘, ⌥ for Raycast and Alfred, Things' ⌃) is
      // Shift+Option+Cmd. On Windows, Alt+Space is the window menu and
      // PowerToys Run, Win+Space the input language; Alt+Shift+Space is free.
      ShortcutAction.openMenuBarPanel => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.space,
        physicalKey: PhysicalKeyboardKey.space,
        meta: useMeta,
        alt: true,
        shift: true,
      ),
      ShortcutAction.newNote => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyN,
        physicalKey: PhysicalKeyboardKey.keyN,
        meta: useMeta,
        control: !useMeta,
      ),
      // The key a command menu answers to, as Notion's and every editor's
      // does, wherever the caret is. [searchAlias] opens it as well.
      ShortcutAction.findNotes => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyK,
        physicalKey: PhysicalKeyboardKey.keyK,
        meta: useMeta,
        control: !useMeta,
      ),
      // What finds in a page or a document in every app.
      ShortcutAction.findInNote => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyF,
        physicalKey: PhysicalKeyboardKey.keyF,
        meta: useMeta,
        control: !useMeta,
      ),
      ShortcutAction.newTask => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyN,
        physicalKey: PhysicalKeyboardKey.keyN,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      ShortcutAction.newDrawing => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyD,
        physicalKey: PhysicalKeyboardKey.keyD,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      // Option+Cmd and a number on a Mac, beside the Cmd and a number that
      // focus the panes. Alt and a number elsewhere: Ctrl+Alt is AltGr on
      // international layouts, where it types ² and ³.
      ShortcutAction.showNotes => _section(
        LogicalKeyboardKey.digit1,
        PhysicalKeyboardKey.digit1,
      ),
      ShortcutAction.showTasks => _section(
        LogicalKeyboardKey.digit2,
        PhysicalKeyboardKey.digit2,
      ),
      ShortcutAction.showDrawings => _section(
        LogicalKeyboardKey.digit3,
        PhysicalKeyboardKey.digit3,
      ),
      ShortcutAction.showShared => _section(
        LogicalKeyboardKey.digit4,
        PhysicalKeyboardKey.digit4,
      ),
      ShortcutAction.showArchive => _section(
        LogicalKeyboardKey.digit5,
        PhysicalKeyboardKey.digit5,
      ),
      ShortcutAction.showCalendar => _section(
        LogicalKeyboardKey.digit6,
        PhysicalKeyboardKey.digit6,
      ),
      ShortcutAction.showNotebooks => _section(
        LogicalKeyboardKey.digit7,
        PhysicalKeyboardKey.digit7,
      ),
      // Control on both platforms, and the one pair of defaults that does not
      // follow [useMeta]. Cmd+Tab is the macOS application switcher: the window
      // server takes it before any app is told a key moved, so a Cmd default
      // here would simply never fire. Ctrl+Tab is free on both, and is
      // already what every tabbed app means by "the next tab".
      ShortcutAction.nextTab => const ShortcutBinding(
        logicalKey: LogicalKeyboardKey.tab,
        physicalKey: PhysicalKeyboardKey.tab,
        control: true,
      ),
      ShortcutAction.previousTab => const ShortcutBinding(
        logicalKey: LogicalKeyboardKey.tab,
        physicalKey: PhysicalKeyboardKey.tab,
        control: true,
        shift: true,
      ),
      // What every tabbed app opens a new tab with. Reopen closed tab keeps
      // the same key with Shift.
      ShortcutAction.newNoteInNewTab => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyT,
        physicalKey: PhysicalKeyboardKey.keyT,
        meta: useMeta,
        control: !useMeta,
      ),
      // The same split chord as VS Code. The notes-list toggle originally
      // occupied it, but that default migrated to S and left this free.
      ShortcutAction.splitEditor => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.backslash,
        physicalKey: PhysicalKeyboardKey.backslash,
        meta: useMeta,
        control: !useMeta,
      ),
      // A browser's Back and Forward: Cmd and the square brackets on a Mac,
      // Alt and the arrows elsewhere.
      ShortcutAction.goBack => ShortcutBinding(
        logicalKey: useMeta
            ? LogicalKeyboardKey.bracketLeft
            : LogicalKeyboardKey.arrowLeft,
        physicalKey: useMeta
            ? PhysicalKeyboardKey.bracketLeft
            : PhysicalKeyboardKey.arrowLeft,
        meta: useMeta,
        alt: !useMeta,
      ),
      ShortcutAction.goForward => ShortcutBinding(
        logicalKey: useMeta
            ? LogicalKeyboardKey.bracketRight
            : LogicalKeyboardKey.arrowRight,
        physicalKey: useMeta
            ? PhysicalKeyboardKey.bracketRight
            : PhysicalKeyboardKey.arrowRight,
        meta: useMeta,
        alt: !useMeta,
      ),
      // What closes a tab or a document everywhere. The macOS menu bar has no
      // Close item to take it first, and with no tab open nothing answers it
      // at all, so it can never close the window by surprise.
      ShortcutAction.closeTab => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyW,
        physicalKey: PhysicalKeyboardKey.keyW,
        meta: useMeta,
        control: !useMeta,
      ),
      // Every tabbed app's reopen, which Keep window on top gave up for it.
      ShortcutAction.reopenTab => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyT,
        physicalKey: PhysicalKeyboardKey.keyT,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      // Numbered the way a browser numbers its tabs: by position, from the
      // left.
      ShortcutAction.focusFirstPane => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.digit1,
        physicalKey: PhysicalKeyboardKey.digit1,
        meta: useMeta,
        control: !useMeta,
      ),
      ShortcutAction.focusSecondPane => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.digit2,
        physicalKey: PhysicalKeyboardKey.digit2,
        meta: useMeta,
        control: !useMeta,
      ),
      ShortcutAction.focusThirdPane => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.digit3,
        physicalKey: PhysicalKeyboardKey.digit3,
        meta: useMeta,
        control: !useMeta,
      ),
      ShortcutAction.toggleSidebar => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyS,
        physicalKey: PhysicalKeyboardKey.keyS,
        meta: useMeta,
        control: !useMeta,
      ),
      // Shift on the notes list's own key: the list, then everything around
      // the note. Every note saves itself, so no Save As is displaced.
      ShortcutAction.focusMode => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyS,
        physicalKey: PhysicalKeyboardKey.keyS,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      // Control and Cmd on a Mac, beside Keep on top's Control+Cmd+T, because
      // Cmd+H is how every Mac app hides itself. See [_supersededDefaults].
      ShortcutAction.toggleHiddenFolder => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyH,
        physicalKey: PhysicalKeyboardKey.keyH,
        meta: useMeta,
        control: true,
      ),
      // R for results. The obvious pairing would be Shift plus the sidebar's
      // own backslash, but the logical key a shifted punctuation key reports
      // is the character it produces, and that is layout-dependent — on a US
      // keyboard Shift+\ arrives as `|`, so a default written as backslash
      // would match nothing. Letters carry their unshifted identity
      // everywhere, which is why every other modified default here is one.
      ShortcutAction.toggleResults => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyR,
        physicalKey: PhysicalKeyboardKey.keyR,
        meta: useMeta,
        control: !useMeta,
      ),
      // T for top, beside the T that cycles text style and the one that
      // reopens a tab. Control+Cmd on a Mac, where the window's own chords
      // live (Control+Cmd+F is full screen). Alt+Shift elsewhere, the family
      // the system-wide keys use: Ctrl+Alt is AltGr on international layouts
      // and opens a terminal on Ubuntu. Windows switches input language on
      // Alt+Shift only when both are let go with no other key pressed, so
      // Alt+Shift+T leaves the layout alone. Not P for pin: Cmd+Shift+P opens
      // the camera.
      ShortcutAction.toggleAlwaysOnTop => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyT,
        physicalKey: PhysicalKeyboardKey.keyT,
        meta: useMeta,
        control: useMeta,
        alt: !useMeta,
        shift: !useMeta,
      ),
      // J sits under the right hand beside K, which Search takes, and
      // nothing here or in the editor binds it.
      ShortcutAction.toggleKapyAi => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyJ,
        physicalKey: PhysicalKeyboardKey.keyJ,
        meta: useMeta,
        control: !useMeta,
      ),
      // Shift on the key that opens Kapy AI, so the pair is learnt together.
      ShortcutAction.newKapyChat => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyJ,
        physicalKey: PhysicalKeyboardKey.keyJ,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      // Option on the key that opens Kapy AI, for the same Kapy AI made
      // large. Alt alone beside J elsewhere, where Ctrl+Alt is AltGr on
      // international layouts.
      ShortcutAction.kapyAiLargeView => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyJ,
        physicalKey: PhysicalKeyboardKey.keyJ,
        meta: useMeta,
        alt: true,
      ),
      // What the machine itself uses to take a row out of a list: Cmd+Delete
      // in the Finder and in Apple's own Notes, Shift+Delete in Explorer.
      // Neither is free — the editor would otherwise read Cmd+Delete as
      // "delete to the start of the line" and Shift+Delete as Cut — and both
      // are given up deliberately. A note is the thing on screen; a line
      // start and a cut both have other keys, and no shortcut nobody can
      // guess is worth more than the one everybody already knows.
      ShortcutAction.deleteNote => ShortcutBinding(
        logicalKey: useMeta
            ? LogicalKeyboardKey.backspace
            : LogicalKeyboardKey.delete,
        physicalKey: useMeta
            ? PhysicalKeyboardKey.backspace
            : PhysicalKeyboardKey.delete,
        meta: useMeta,
        shift: !useMeta,
      ),
      // The key every app prints with.
      ShortcutAction.printNote => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyP,
        physicalKey: PhysicalKeyboardKey.keyP,
        meta: useMeta,
        control: !useMeta,
      ),
      ShortcutAction.openSettings => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.comma,
        physicalKey: PhysicalKeyboardKey.comma,
        meta: useMeta,
        control: !useMeta,
      ),
      // The same three zoom keys used by browsers and document editors. The
      // unshifted equals key is intentional: it works without knowing which
      // keyboard layout puts `+` above it.
      ShortcutAction.zoomIn => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.equal,
        physicalKey: PhysicalKeyboardKey.equal,
        meta: useMeta,
        control: !useMeta,
      ),
      ShortcutAction.zoomOut => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.minus,
        physicalKey: PhysicalKeyboardKey.minus,
        meta: useMeta,
        control: !useMeta,
      ),
      ShortcutAction.resetZoom => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.digit0,
        physicalKey: PhysicalKeyboardKey.digit0,
        meta: useMeta,
        control: !useMeta,
      ),
      // P for photo: ⌘⇧C is Checklist, and nothing else here holds P.
      ShortcutAction.openCamera => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyP,
        physicalKey: PhysicalKeyboardKey.keyP,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      // Shift keeps this distinct from Italic while retaining the mnemonic.
      ShortcutAction.insertImage => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyI,
        physicalKey: PhysicalKeyboardKey.keyI,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      // M for movie: ⌘⇧V is Paste as plain text.
      ShortcutAction.insertVideo => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyM,
        physicalKey: PhysicalKeyboardKey.keyM,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      // A for attach: ⌘⇧F is Search, as it is in most apps.
      ShortcutAction.insertFile => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyA,
        physicalKey: PhysicalKeyboardKey.keyA,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      // H for heading. T was the first default, until New note in a new tab
      // took the key every browser opens a tab with. See
      // [_supersededDefaults].
      ShortcutAction.cycleTextStyle => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyH,
        physicalKey: PhysicalKeyboardKey.keyH,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      ShortcutAction.formatBold => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyB,
        physicalKey: PhysicalKeyboardKey.keyB,
        meta: useMeta,
        control: !useMeta,
      ),
      ShortcutAction.formatItalic => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyI,
        physicalKey: PhysicalKeyboardKey.keyI,
        meta: useMeta,
        control: !useMeta,
      ),
      // X for crossed out: ⌘X alone is Cut.
      ShortcutAction.formatStrikethrough => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyX,
        physicalKey: PhysicalKeyboardKey.keyX,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      ShortcutAction.formatCode => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyE,
        physicalKey: PhysicalKeyboardKey.keyE,
        meta: useMeta,
        control: !useMeta,
      ),
      // Shift on Search's K, as Slack and Linear put link when K opens
      // their own command menus. See [_supersededDefaults].
      ShortcutAction.formatLink => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyK,
        physicalKey: PhysicalKeyboardKey.keyK,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      ShortcutAction.formatBullets => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyB,
        physicalKey: PhysicalKeyboardKey.keyB,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      ShortcutAction.formatChecklist => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyC,
        physicalKey: PhysicalKeyboardKey.keyC,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      // Shift is what keeps this off ⌘R, which browsers and half the desktop
      // world have trained people to read as "reload".
      ShortcutAction.recordVoiceNote => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyR,
        physicalKey: PhysicalKeyboardKey.keyR,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      // The chord browsers, Google Docs and Slack all use for it.
      ShortcutAction.pasteAsPlainText => ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyV,
        physicalKey: PhysicalKeyboardKey.keyV,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      ),
      // Occasional, so it spends no chord. Settings can give it one.
      ShortcutAction.importNotes => null,
      // Occasional too, and the free chords near it read as something else:
      // Cmd+Shift+S is Save As elsewhere and Cmd+Shift+E nothing at all.
      ShortcutAction.exportNote => null,
    };
  }
}
