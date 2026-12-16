import 'package:flutter/services.dart';

import '../core/appearance.dart';
import '../core/editor_font.dart';
import '../core/platform.dart';
import '../data/layout_prefs.dart';
import '../data/shortcut_prefs.dart';
import '../data/voice_prefs.dart';
import 'mcp_library.dart';

/// One setting an assistant may read, and change when [write] is set: what
/// Settings calls it, where it lives there, the row it opens on, and the
/// words its choices go by.
class McpSetting {
  const McpSetting({
    required this.id,
    required this.title,
    required this.place,
    required this.read,
    this.row,
    this.choices = const [],
    this.write,
  });

  final String id;
  final String title;

  /// The Settings section it sits in, as Settings names it.
  final String place;

  /// The key of its row in Settings, which opens there.
  final String? row;

  /// What it may be set to; empty for a shortcut, which takes keys.
  final List<String> choices;
  final String Function() read;
  final void Function(String value)? write;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'place': place,
    'value': read(),
    if (choices.isNotEmpty) 'choices': choices,
    'can_change': write != null,
  };
}

/// The person's settings as one list, for Kapy AI and connected apps to
/// read and change, each change one the person can take back.
///
/// Only settings whose whole effect is their own value are changeable here.
/// One that asks for something first (the microphone, a download, a sign-in,
/// starting at login) is listed read-only, and its row in Settings is where
/// it changes. Nothing secret is ever listed: no key, PIN, password or
/// connection code.
class McpSettings {
  McpSettings({
    required this.prefs,
    VoicePrefs? Function()? voice,
    this.shortcuts,
  }) : _voice = voice ?? (() => null);

  final LayoutPrefs prefs;
  final VoicePrefs? Function() _voice;
  final ShortcutPrefs? shortcuts;

  static const String _on = 'On';
  static const String _off = 'Off';
  static const List<String> _onOff = [_on, _off];

  static String _onOrOff(bool on) => on ? _on : _off;

  static McpSetting _toggle(
    String id,
    String title,
    String place,
    String? row,
    bool Function() read,
    void Function(bool on)? write,
  ) => McpSetting(
    id: id,
    title: title,
    place: place,
    row: row,
    choices: _onOff,
    read: () => _onOrOff(read()),
    write: write == null ? null : (value) => write(value == _on),
  );

  static McpSetting _choice<T>(
    String id,
    String title,
    String place,
    String? row,
    List<T> values,
    String Function(T value) label,
    T Function() read,
    void Function(T value) write,
  ) => McpSetting(
    id: id,
    title: title,
    place: place,
    row: row,
    choices: [for (final value in values) label(value)],
    read: () => label(read()),
    write: (chosen) => write(values.firstWhere((v) => label(v) == chosen)),
  );

  List<McpSetting> get all {
    final prefs = this.prefs;
    final desktop = AppPlatform.isDesktop;
    return [
      _choice(
        'light_or_dark',
        'Light or dark',
        'Appearance',
        'mode-setting',
        AppearanceMode.values,
        (mode) => mode.label,
        () => prefs.appearance,
        (mode) => prefs.appearance = mode,
      ),
      _choice(
        'theme',
        'Theme',
        'Appearance',
        'theme-setting',
        AppTheme.values,
        (theme) => theme.label,
        () => prefs.theme,
        (theme) => prefs.theme = theme,
      ),
      _toggle(
        'night_theme',
        'Different theme at night',
        'Appearance',
        'night-theme-setting',
        () => prefs.nightTheme.enabled,
        (on) => prefs.nightTheme = prefs.nightTheme.copyWith(enabled: on),
      ),
      _choice(
        'night_theme_choice',
        'Night theme',
        'Appearance',
        'night-theme-choice-setting',
        AppTheme.values,
        (theme) => theme.label,
        () => prefs.nightTheme.theme,
        (theme) => prefs.nightTheme = prefs.nightTheme.copyWith(theme: theme),
      ),
      _choice(
        'app_text_size',
        'Text size (app)',
        'Appearance',
        'app-text-size-setting',
        AppTextSize.values,
        (size) => size.label,
        () => prefs.appTextSize,
        (size) => prefs.appTextSize = size,
      ),
      _choice(
        'paper',
        'Paper',
        'Notes',
        'paper-setting',
        PaperStyle.values,
        (paper) => paper.label,
        () => prefs.paperStyle,
        (paper) => prefs.paperStyle = paper,
      ),
      _choice(
        'writing_font',
        'Writing font',
        'Notes',
        'writing-font-setting',
        WritingFont.values,
        (font) => font.label,
        () => prefs.writingFont,
        (font) => prefs.writingFont = font,
      ),
      if (desktop)
        _choice(
          'page_width',
          'Page width',
          'Notes',
          'page-width-setting',
          PageWidth.values,
          (width) => width.label,
          () => prefs.pageWidth,
          (width) => prefs.pageWidth = width,
        ),
      _toggle(
        'format_as_you_type',
        'Format as you type',
        'Notes',
        'markdown-toggle',
        () => prefs.markdownEnabled,
        (on) => prefs.markdownEnabled = on,
      ),
      if (LayoutPrefs.supportsSpellCheck)
        _toggle(
          'check_spelling',
          'Check spelling',
          'Notes',
          'spell-check-toggle',
          () => prefs.spellCheckEnabled,
          (on) => prefs.spellCheckEnabled = on,
        ),
      _toggle(
        'date_line',
        'A date line each day',
        'Notes',
        'daily-separators-toggle',
        () => prefs.dailySeparatorsEnabled,
        (on) => prefs.dailySeparatorsEnabled = on,
      ),
      _toggle(
        'ready_to_type',
        AppPlatform.isMobile
            ? 'Open notes ready to type'
            : 'Put the cursor where you left off',
        'General',
        'ready-to-type-on-open-toggle',
        () => prefs.readyToTypeOnOpenFor(phone: AppPlatform.isMobile),
        (on) => prefs.readyToTypeOnOpen = on,
      ),
      _toggle(
        'ask_before_deleting',
        'Ask before deleting a note',
        'Notes',
        'ask-before-deleting-toggle',
        () => prefs.askBeforeDeleting,
        null,
      ),
      _toggle(
        'calculation_results',
        'Calculation results',
        'Notes',
        null,
        () => prefs.resultsVisible,
        (on) => prefs.resultsVisible = on,
      ),
      _choice(
        'number_format',
        'Number format',
        'General',
        'number-format-setting',
        NumberSystem.values,
        (system) => system.label,
        () => prefs.numberSystem,
        (system) => prefs.numberSystem = system,
      ),
      McpSetting(
        id: 'currency',
        title: 'Currency',
        place: 'General',
        row: 'currency-setting',
        read: () =>
            prefs.currency ?? 'Match my region (${prefs.regionCurrency})',
      ),
      if (desktop)
        _toggle(
          'keep_window_on_top',
          'Keep window on top',
          'General',
          'always-on-top-toggle',
          () => prefs.alwaysOnTop,
          (on) => prefs.alwaysOnTop = on,
        ),
      if (desktop)
        _toggle(
          'keep_running',
          'Keep running in the background',
          'General',
          'keep-running-toggle',
          () => prefs.keepRunningInBackground,
          null,
        ),
      if (_voice() case final voice?) ...[
        _toggle(
          'make_summary',
          'Make a summary',
          'Voice notes',
          'voice-summary-toggle',
          () => voice.summarize,
          (on) => voice.summarize = on,
        ),
        _toggle(
          'remove_noise',
          'Remove background noise',
          'Voice notes',
          'voice-remove-noise-toggle',
          () => voice.removeNoise,
          null,
        ),
        _toggle(
          'live_translation',
          'Live translation',
          'Voice notes',
          'voice-live-toggle',
          () => voice.liveTranslation,
          null,
        ),
        McpSetting(
          id: 'voice_language',
          title: 'Language you speak',
          place: 'Voice notes',
          row: 'voice-language-row',
          read: () => voice.language ?? 'Automatic',
        ),
      ],
      McpSetting(
        id: 'time_zone',
        title: 'Time zone',
        place: 'General',
        row: 'time-zone-setting',
        read: () => prefs.timeZoneId ?? 'Automatic',
      ),
      if (shortcuts case final shortcuts? when AppPlatform.hasPointer)
        for (final action in ShortcutAction.values)
          McpSetting(
            id: 'shortcut_${_snake(action.name)}',
            title: '${action.label} shortcut',
            place: 'Shortcuts',
            read: () => shortcuts.bindingFor(action)?.keycapLabel ?? 'None',
            write: action.isGlobal
                ? null
                : (keys) => _bind(shortcuts, action, keys),
          ),
    ];
  }

  static String _snake(String name) => name.replaceAllMapped(
    RegExp('[A-Z]'),
    (match) => '_${match[0]!.toLowerCase()}',
  );

  /// The setting called [name], by its id or by what Settings calls it.
  McpSetting? find(String name) {
    final wanted = name.trim().toLowerCase();
    final settings = all;
    return settings.where((setting) => setting.id == wanted).firstOrNull ??
        settings
            .where((setting) => setting.title.toLowerCase() == wanted)
            .firstOrNull;
  }

  /// Sets [name] to [value], and how to put it back. Throws [McpRefusal]
  /// for a setting there isn't, one that changes only in Settings, or a
  /// value it can't take.
  ({McpSetting setting, String was, String now, McpUndo? undo}) change(
    String name,
    String value,
  ) {
    final setting = find(name);
    if (setting == null) {
      throw McpRefusal('There’s no setting called “${name.trim()}”.');
    }
    final write = setting.write;
    if (write == null) {
      throw McpRefusal(
        '${setting.title} changes only in Settings, ${setting.place}.',
      );
    }
    final chosen = setting.choices.isEmpty
        ? value.trim()
        : setting.choices
              .where(
                (choice) => choice.toLowerCase() == value.trim().toLowerCase(),
              )
              .firstOrNull;
    if (chosen == null) {
      throw McpRefusal('${setting.title} can be ${_either(setting.choices)}.');
    }
    final was = setting.read();
    write(chosen);
    final now = setting.read();
    if (now == was) return (setting: setting, was: was, now: now, undo: null);
    return (
      setting: setting,
      was: was,
      now: now,
      undo: (
        possible: () => setting.read() == now,
        run: () => _restore(setting, write, was),
      ),
    );
  }

  static void _restore(
    McpSetting setting,
    void Function(String value) write,
    String was,
  ) {
    if (setting.choices.isNotEmpty || was != 'None') return write(was);
    write('None');
  }

  static String _either(List<String> choices) => choices.length < 2
      ? choices.join()
      : '${choices.sublist(0, choices.length - 1).join(', ')} or ${choices.last}';

  static void _bind(
    ShortcutPrefs shortcuts,
    ShortcutAction action,
    String keys,
  ) {
    if (const {
      'none',
      'off',
      'no keys',
      'nothing',
    }.contains(keys.toLowerCase())) {
      shortcuts.clear(action);
      return;
    }
    final binding = parseShortcut(keys);
    if (binding == null) {
      throw McpRefusal(
        'A shortcut is a letter or a digit with ${AppPlatform.isMacOS ? 'Cmd, Ctrl or Option' : 'Ctrl or Alt'}, and Shift if you like.',
      );
    }
    if ((binding.meta != binding.control) &&
        !binding.alt &&
        !binding.shift &&
        _editingKeys.contains(binding.logicalKey)) {
      throw McpRefusal(
        '${binding.keycapLabel} is kept for editing text, like copying and pasting.',
      );
    }
    final taken = shortcuts.conflictFor(action, binding);
    if (taken != null) {
      throw McpRefusal(
        '${binding.keycapLabel} is already the shortcut for ${taken.label}.',
      );
    }
    shortcuts.update(action, binding);
  }
}

final _editingKeys = {
  LogicalKeyboardKey.keyA,
  LogicalKeyboardKey.keyC,
  LogicalKeyboardKey.keyS,
  LogicalKeyboardKey.keyV,
  LogicalKeyboardKey.keyX,
  LogicalKeyboardKey.keyZ,
};

/// [keys] as a binding: modifiers and one letter or digit, written
/// "Ctrl+Shift+K", "Cmd Shift K" or "⌘⇧K". Null for anything else, and for
/// a key with no Cmd, Ctrl or Alt, which typing would set off.
ShortcutBinding? parseShortcut(String keys) {
  var meta = false;
  var control = false;
  var alt = false;
  var shift = false;
  String? key;
  final parts = keys
      .replaceAllMapped(RegExp('[⌘⌃⌥⇧]'), (match) => ' ${match[0]} ')
      .split(RegExp(r'[\s+\-]+'))
      .where((part) => part.isNotEmpty);
  for (final part in parts) {
    switch (part.toLowerCase()) {
      case 'cmd' || 'command' || '⌘' || 'meta' || 'super' || 'win':
        meta = true;
      case 'ctrl' || 'control' || 'ctl' || '⌃':
        control = true;
      case 'alt' || 'option' || 'opt' || '⌥':
        alt = true;
      case 'shift' || '⇧':
        shift = true;
      case final rest when rest.length == 1 && key == null:
        key = rest;
      default:
        return null;
    }
  }
  final pressed = key;
  if (pressed == null || !(meta || control || alt)) return null;
  final unit = pressed.codeUnitAt(0);
  final int usage;
  if (unit >= 0x61 && unit <= 0x7a) {
    usage = 0x00070004 + unit - 0x61;
  } else if (unit >= 0x31 && unit <= 0x39) {
    usage = 0x0007001e + unit - 0x31;
  } else if (unit == 0x30) {
    usage = 0x00070027;
  } else {
    return null;
  }
  return ShortcutBinding(
    logicalKey: LogicalKeyboardKey(unit),
    physicalKey: PhysicalKeyboardKey(usage),
    meta: meta,
    control: control,
    alt: alt,
    shift: shift,
  );
}
