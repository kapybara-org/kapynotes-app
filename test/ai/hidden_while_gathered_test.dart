import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/answer_handles.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/note_media.dart';
import 'package:kapy_notes/ai/retrieval.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/sync/key_store.dart';

import 'ai_fakes.dart';

/// A note hidden while its video is written out, which can take minutes.
class _HiddenWhileGathered implements NoteMediaReader {
  @override
  Future<void> warm() async {}

  @override
  String wordsFor(Note note) => '';

  @override
  Future<void> forgetWords(Iterable<String> hashes) async {}

  @override
  Future<GatheredMedia> gather({
    required List<ReadNote> notes,
    required NotesStore store,
    required RetrievalBudget budget,
    required bool pictures,
    Set<String> wordsOnly = const {},
    List<KapyAttachment> attached = const [],
    DateTime? attachedAt,
    AnswerHandles? handles,
  }) async {
    store.hide('open');
    return GatheredMedia(
      notes: notes,
      images: [
        for (final (index, _) in notes.indexed)
          AnswerImage(
            note: index,
            kind: KapyMediaKind.picture,
            jpeg: Uint8List.fromList([0xff, 0xd8, 0xff, index]),
          ),
      ],
      leftOut: const [],
      read: const {},
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('a note hidden while its media is read sends nothing of it', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final store = MemoryStore()
      ..data['kapyAi.v1'] = {'cloudLookupsConsent': true};
    final web = <http.Request>[];
    final notes = await notesWith([
      noteJson('open', 'Lisbon trip\nflights on Friday'),
      noteJson('ferry', 'Lisbon ferry at noon'),
    ], store: store);
    final ai = KapyAiController(
      store: store,
      notes: notes,
      device: FakeDeviceModel(),
      billing: await billingOn(pro: true),
      token: () => 'session-token',
      client: MockClient((request) async {
        web.add(request);
        return http.Response(
          jsonEncode({
            'answer': 'cloud answer',
            'usage': {
              'used': 1,
              'limit': 500,
              'remaining': 499,
              'resetsAt': testNow
                  .add(const Duration(days: 14))
                  .toUtc()
                  .toIso8601String(),
            },
          }),
          200,
        );
      }),
      secrets: InMemorySecureStore(),
      apiBaseUrl: Uri.parse('https://api.test/'),
      now: () => testNow,
      media: _HiddenWhileGathered(),
    );
    addTearDown(ai.dispose);
    await ai.ask('What did I plan for Lisbon?');

    final body =
        jsonDecode(web.singleWhere((r) => r.url.path == '/ai/answer').body)
            as Map;
    expect(jsonEncode(body), isNot(contains('flights on Friday')));
    expect(
      [for (final note in body['notes'] as List) note['text']],
      ['Lisbon ferry at noon'],
    );
    expect([for (final image in body['images'] as List) image['note']], [0]);
    expect(ai.current!.messages.last.read.map((ref) => ref.noteId), ['ferry']);
  });
}
