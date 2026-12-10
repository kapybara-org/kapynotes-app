import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/store_updates.dart';
import 'keyboard_support.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-card-move-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

final _now = DateTime(2025, 11, 19, 9, 41);
const _anchor = NoteAttachmentRef.placeholder;

NoteVoiceRef _voice(int offset, String hash, String title) => NoteVoiceRef(
  offset: offset,
  hash: hash,
  key: Uint8List(32),
  bytes: 2048,
  durationMs: 184000,
  peaks: Uint8List.fromList(List.generate(100, (i) => 40 + (i * 37) % 180)),
  summary: VoiceSummary(engine: 'test', at: 1, title: title, points: const []),
);

Finder _chip(String hash) => find.byWidgetPredicate(
  (widget) => widget is NoteVoiceChip && widget.ref.hash == hash,
);

/// The note's text with each recording written as its hash in brackets.
String _shown(NotesStore notes, String id) {
  final note = notes.byId(id)!;
  final out = StringBuffer();
  for (var i = 0; i < note.body.length; i++) {
    final ref = note.attachments.where((ref) => ref.offset == i).firstOrNull;
    out.write(ref == null ? note.body[i] : '[${ref.hash}]');
  }
  return out.toString().trimRight();
}

/// Sanjay's note from KAP-567: a recording on its first line, his words under
/// it, and a second recording at the end. On the phone, a tap over the first
/// card opens a title line there, holding the second card lifts it, dragging
/// moves it between lines, and letting go without moving shows its menu.
void main() {
  offlineBinding();

  testWidgets('a title over a recording, and a recording held and dragged', (
    tester,
  ) async {
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final prefs = LayoutPrefs(store)..load();
    final notes = NotesStore(
      store,
      now: () => _now,
      blobs: BlobStore(
        directory: await Directory.systemTemp.createTemp('card-move'),
      ),
    );
    await notes.load();
    const body =
        '$_anchor\nOkay so for the solar, they put the meter in on Thursday.\n'
        'Call the installer about the inverter.\n$_anchor\n';
    final id = notes.create().id;
    notes.updateDocument(id, body, const [], [
      _voice(0, 'solar', 'Solar Installation and Meter Update Discussion'),
      _voice(body.lastIndexOf(_anchor), 'inverter', 'Inverter warranty call'),
    ]);

    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        storeUpdates: quietStoreUpdates(store),
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    FocusManager.instance.primaryFocus?.unfocus();
    await settleKeyboard(tester, up: false);
    expect(find.text('New Note'), findsOneWidget);
    await screenshot('card-move-title-before', device: true);

    await tester.tap(find.byKey(const ValueKey('title-above-card')));
    await settleKeyboard(tester, up: true);
    await screenshot('card-move-title-open', device: true);
    tester.state<NoteFieldState>(find.byType(NoteField)).takeTyping('Solar');
    await tester.pumpAndSettle();
    expect(
      _shown(notes, id),
      'Solar\n[solar]\nOkay so for the solar, they put the meter in on '
      'Thursday.\nCall the installer about the inverter.\n[inverter]',
    );
    expect(notes.byId(id)!.title, 'Solar');
    FocusManager.instance.primaryFocus?.unfocus();
    await settleKeyboard(tester, up: false);

    final start = tester.getCenter(_chip('inverter'));
    final gesture = await tester.startGesture(start);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('card-lifted')), findsOneWidget);
    final target = tester.getTopLeft(_chip('solar')).dy + 4;
    for (var step = 1; step <= 12; step++) {
      await gesture.moveTo(
        Offset(start.dx, start.dy + (target - start.dy) * step / 12),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byKey(const ValueKey('card-drop-line')), findsOneWidget);
    await screenshot('card-move-dragging', device: true);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('card-lifted')), findsNothing);
    expect(
      _shown(notes, id),
      'Solar\n[inverter]\n[solar]\nOkay so for the solar, they put the meter '
      'in on Thursday.\nCall the installer about the inverter.',
    );
    await screenshot('card-move-dropped', device: true);

    final held = await tester.startGesture(tester.getCenter(_chip('inverter')));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 200));
    await held.up();
    await tester.pumpAndSettle();
    expect(find.text('Move up'), findsNothing);
    expect(find.text('Move down'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    await screenshot('card-move-menu', device: true);
    await tester.tap(find.text('Move down'));
    await tester.pumpAndSettle();
    expect(
      _shown(notes, id),
      'Solar\n[solar]\n[inverter]\nOkay so for the solar, they put the meter '
      'in on Thursday.\nCall the installer about the inverter.',
    );
    expect(tester.takeException(), isNull);
  });
}
