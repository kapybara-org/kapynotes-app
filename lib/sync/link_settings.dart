import '../core/appearance.dart';
import '../core/editor_font.dart';
import '../data/layout_prefs.dart';
import '../data/local_store.dart';

/// Settings a link copies once, from the approving device to the new one
/// (spec §10): Look, Writing, Numbers and Lists between any two devices, and
/// Keyboard only from a computer to a computer. Voice, Window and everything
/// per device by nature (the Hidden Notes PIN, connected apps, sync and
/// billing entries, keys, window size and place) never come.
///
/// Both ends read through the same validators. The approving device sends
/// only what reads as the right type; the new device applies only allowed
/// keys whose values read as the right type, and ignores the rest. The grant
/// is from the person's own device, but it's still parsed as untrusted.
///
/// `dayTabs.v1` from the spec's Lists group is left out: the store retires
/// it on load (LocalStore.retiredKeys), so there is nothing to copy.

typedef _Read = Object? Function(Object? raw);

Object? _bool(Object? raw) => raw is bool ? raw : null;

_Read _oneOf(List<Enum> values) {
  final names = {for (final value in values) value.name};
  return (raw) => raw is String && names.contains(raw) ? raw : null;
}

Object? _textScale(Object? raw) =>
    raw is num &&
        raw.isFinite &&
        raw >= LayoutPrefs.minEditorTextScale &&
        raw <= LayoutPrefs.maxEditorTextScale
    ? raw.toDouble()
    : null;

bool _minute(Object? raw) => raw is int && raw >= 0 && raw < 24 * 60;

Object? _nightTheme(Object? raw) {
  if (raw is! Map) return null;
  final enabled = raw['enabled'];
  final theme = _oneOf(AppTheme.values)(raw['theme']);
  final from = raw['from'];
  final to = raw['to'];
  if (enabled is! bool || theme == null || !_minute(from) || !_minute(to)) {
    return null;
  }
  return {'enabled': enabled, 'theme': theme, 'from': from, 'to': to};
}

/// Where the caret was in each note, for the notes opened most recently:
/// enough to land where the person left off, small enough for the grant.
const int _caretsCopied = 40;

Object? _carets(Object? raw) {
  if (raw is! Map) return null;
  final kept = <(String, int, int)>[];
  for (final entry in raw.entries) {
    final id = entry.key;
    final value = entry.value;
    if (id is! String || id.isEmpty || id.length > 64) continue;
    if (value is! List || value.length != 2) continue;
    final offset = value[0];
    final at = value[1];
    if (offset is! int || at is! int || offset < 0 || at < 0) continue;
    kept.add((id, offset, at));
  }
  if (kept.isEmpty) return null;
  kept.sort((a, b) => b.$3.compareTo(a.$3));
  return {
    for (final (id, offset, at) in kept.take(_caretsCopied)) id: [offset, at],
  };
}

/// The shortcut map as ShortcutPrefs writes it: an action's name to a
/// binding, or to "unbound", plus the list of actions put back on a retired
/// default. Only those shapes pass, and ShortcutPrefs.load checks each binding
/// again when it reads them.
Object? _shortcuts(Object? raw) {
  if (raw is! Map || raw.length > 200) return null;
  final out = <String, Object?>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    final value = entry.value;
    if (key is! String || key.isEmpty || key.length > 64) continue;
    if (value is String && value.length <= 64) {
      out[key] = value;
    } else if (value is List && value.length <= 200) {
      final names = [
        for (final each in value)
          if (each is String && each.length <= 64) each,
      ];
      if (names.length == value.length) out[key] = names;
    } else if (value is Map && value.length <= 16) {
      final binding = <String, Object?>{};
      for (final field in value.entries) {
        final name = field.key;
        final v = field.value;
        if (name is! String || name.length > 32) continue;
        if (v is bool || v is int) binding[name] = v;
      }
      if (binding.isNotEmpty) out[key] = binding;
    }
  }
  return out.isEmpty ? null : out;
}

/// The keys every pair of devices copies, and how each must read.
final Map<String, _Read> _everywhere = {
  // Look
  'theme.v1': _oneOf(AppTheme.values),
  'appearance.v1': _oneOf(AppearanceMode.values),
  'nightTheme.v1': _nightTheme,
  'increaseContrast.v1': _bool,
  // Writing
  'paper.v1': _oneOf(PaperStyle.values),
  'writingFont.v1': _oneOf(WritingFont.values),
  'editorTextScale.v1': _textScale,
  'markdownInNotes.v1': _bool,
  'spellCheck.v1': _bool,
  'autoTitles.v1': _bool,
  'caret.v1': _carets,
  // Numbers
  'numberSystem.v1': _oneOf(NumberSystem.values),
  'resultsVisible.v2': _bool,
  // Lists
  'notesGrouping.v1': _oneOf(NotesGrouping.values),
  'dailySeparators.v1': _bool,
  'askBeforeDeleting.v1': _bool,
};

/// Only from a computer to a computer: phones have no shortcut map.
final Map<String, _Read> _computers = {'shortcuts.v1': _shortcuts};

/// Every key a link may copy, for tests and for review.
Set<String> linkSettingKeys({required bool keyboard}) => {
  ..._everywhere.keys,
  if (keyboard) ..._computers.keys,
};

/// Whether a link between these two platforms copies the keyboard.
bool copiesKeyboard(String from, String to) =>
    _isComputer(from) && _isComputer(to);

bool _isComputer(String platform) =>
    platform == 'macos' || platform == 'windows' || platform == 'linux';

Map<String, _Read> _allowed(bool keyboard) => {
  ..._everywhere,
  if (keyboard) ..._computers,
};

/// What the approving device puts in the grant. Null when nothing it holds
/// would come across.
Map<String, Object?>? readLinkSettings(
  LocalStore store, {
  required bool keyboard,
}) {
  final out = <String, Object?>{};
  for (final MapEntry(:key, value: read) in _allowed(keyboard).entries) {
    final value = read(store.data[key]);
    if (value != null) out[key] = value;
  }
  return out.isEmpty ? null : out;
}

/// Applies a grant's settings on the new device, and returns the keys it
/// wrote. Anything not on the allow-list, or not of the right type, is
/// skipped.
List<String> applyLinkSettings(
  LocalStore store,
  Object? raw, {
  required bool keyboard,
}) {
  if (raw is! Map) return const [];
  final allowed = _allowed(keyboard);
  final applied = <String>[];
  for (final entry in raw.entries) {
    final read = allowed[entry.key];
    if (read == null) continue;
    final value = read(entry.value);
    if (value == null) continue;
    store.put(entry.key as String, value);
    applied.add(entry.key as String);
  }
  return applied;
}
