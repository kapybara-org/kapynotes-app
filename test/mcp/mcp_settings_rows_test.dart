import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/voice_prefs.dart';
import 'package:kapy_notes/mcp/mcp_settings.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/settings_search.dart';
import 'package:material_ui/material_ui.dart';

import 'mcp_test_helpers.dart';

void main() {
  testWidgets('every setting Kapy AI and connected apps change is the row '
      'Settings shows, in the section it shows it in', (tester) async {
    final store = McpTestStore();
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store);
    prefs.nightTheme = prefs.nightTheme.copyWith(enabled: true);
    final voice = VoicePrefs(store)..load();
    final shortcuts = ShortcutPrefs(store)..load();
    late SettingsIndex index;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: SettingsDialog(
            layoutPrefs: prefs,
            shortcuts: shortcuts,
            rates: RatesRepository(store),
            notes: notes,
            voicePrefs: voice,
            onIndex: (lent) => index = lent,
          ),
        ),
      ),
    );
    final entries = <SettingsSearchEntry<SettingsSection>>[...index()];
    final settings = McpSettings(
      prefs: prefs,
      voice: () => voice,
      shortcuts: shortcuts,
    );
    for (final setting in settings.all) {
      if (setting.id.startsWith('shortcut_')) continue;
      final rows = setting.row == null
          ? entries.where((entry) => entry.title == setting.title)
          : entries.where((entry) => entry.target == setting.row);
      if (rows.isEmpty && setting.write == null) continue;
      expect(rows, isNotEmpty, reason: setting.id);
      expect(rows.first.sectionLabel, setting.place, reason: setting.id);
      if (!const {'app_text_size', 'keep_running'}.contains(setting.id)) {
        expect(rows.first.title, setting.title, reason: setting.id);
      }
    }
  });
}
