import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../sync/sync_api.dart' show protocolHeader, protocolVersion;
import 'answer_engine.dart';
import 'kapy_ai.dart';
import 'server_events.dart';

/// Kapy AI Cloud: Kapy's server, which hands the question and the notes it
/// read to a model it never names, and keeps nothing but a count.
///
/// The contract is `GET /ai/usage`, `POST /ai/answer` and `POST /ai/act`
/// (see the kapynotes repository), behind the same session and protocol
/// header as every other call, and Pro only.
class KapyCloudClient implements StreamingAnswerEngine {
  KapyCloudClient({
    required Uri baseUrl,
    required String? Function() token,
    required http.Client client,
    this.timeout = const Duration(seconds: 90),
  }) : _baseUrl = baseUrl,
       _token = token,
       _client = client;

  final Uri _baseUrl;
  final String? Function() _token;
  final http.Client _client;

  /// Longer than the server's own wait on the model, so a slow model comes
  /// back as the server's 502 rather than a socket closed under us.
  final Duration timeout;

  /// What the server said last, from any of its answers.
  CloudUsage? usage;

  /// What the last answer took, when the server said: a server from before
  /// pictures doesn't.
  int? credits;

  /// Whether the last answer's pictures were looked at. False when a server
  /// from before pictures ignored or refused them, so the answer came from
  /// the words alone.
  bool sawPictures = false;

  /// What the last answer did about the web: the search it ran, or why the
  /// one it wanted didn't run. Null when it wanted none, or wasn't asked.
  KapyWeb? web;

  /// Told the words of each search as a streamed answer starts it.
  void Function(List<String> words)? onSearch;

  Future<CloudUsage> fetchUsage() async {
    final body = await _send(http.Request('GET', _baseUrl.resolve('ai/usage')));
    return usage = _usageFrom(body) ?? (throw const AnswerFailed(_broken));
  }

  @override
  Future<String> answer(KapyModel model, AnswerRequest request) async {
    final (body, pictures) = await _asked(request, null);
    _stopAtNotice(body, change: request.act != null);
    _took(body, pictures);
    if (request.act != null) {
      if (body['reply'] is! String) throw const AnswerFailed(_broken);
      return jsonEncode({
        for (final key in ['reply', 'changes', 'newNote', 'sources', 'actions'])
          if (body.containsKey(key)) key: body[key],
      });
    }
    return _answerIn(body);
  }

  /// The answer as the server writes it (`Accept: text/event-stream`). A
  /// server from before streaming answers with the whole answer at once,
  /// which comes as one piece. Cancelling stops the request, and the server
  /// stops the model.
  @override
  Stream<String> stream(KapyModel model, AnswerRequest request) =>
      answerStream((add, stop) async {
        final (response, pictures) = await _opened(request, stop.future);
        final type = response.headers['content-type'] ?? '';
        if (!type.startsWith('text/event-stream')) {
          final body = _decode(await _read(response));
          _stopAtNotice(body);
          _took(body, pictures);
          add(_answerIn(body));
          return;
        }
        var written = 0;
        try {
          await for (final event in serverEvents(
            response.stream.timeout(timeout),
          )) {
            switch (event.event) {
              case 'delta':
                final text = _decode(event.data)['text'];
                if (text is! String) continue;
                written += text.length;
                if (written > maxAnswerChars) throw const AnswerFailed(_broken);
                add(text);
              case 'search':
                if (_wordsIn(_decode(event.data)['words']) case final words?) {
                  onSearch?.call(words);
                }
              case 'ask':
                _stopAtNotice(_decode(event.data));
                throw const AnswerFailed(_broken);
              case 'done':
                _took(_decode(event.data), pictures);
                return;
              case 'error':
                throw const AnswerFailed(_failed);
            }
          }
        } on AnswerFailure {
          rethrow;
        } catch (_) {
          // The connection: dropped, or closed by Stop.
        }
        if (stop.stopped) return;
        throw const AnswerFailed(dropped);
      }, fallback: const AnswerFailed(_broken));

  /// Past this an answer is not an answer, and is read no further.
  static const int maxAnswerChars = 64 * 1024;

  /// What a stream that ended before the answer did says.
  static const String dropped =
      'The connection dropped before the answer finished. Try again.';

  /// The question asked, once more with the words alone when the server is
  /// one from before pictures and refused them.
  Future<(Map<String, Object?>, bool)> _asked(
    AnswerRequest request,
    Future<void>? abort,
  ) async {
    final (response, pictures) = await _opened(request, abort, stream: false);
    return (_decode(await _read(response)), pictures);
  }

  Future<(http.StreamedResponse, bool)> _opened(
    AnswerRequest request,
    Future<void>? abort, {
    bool stream = true,
  }) async {
    credits = null;
    sawPictures = false;
    web = null;
    var pictures = request.images.isNotEmpty;
    try {
      return (
        await _open(
          _answerRequest(request, pictures: pictures, abort: abort),
          stream: stream,
        ),
        pictures,
      );
    } on _TooLarge {
      if (!pictures) throw const AnswerFailed(_broken);
      pictures = false;
      return (
        await _open(
          _answerRequest(request, pictures: false, abort: abort),
          stream: stream,
        ),
        pictures,
      );
    }
  }

  /// What [body], an answer's last word, says it took.
  void _took(Map<String, Object?> body, bool pictures) {
    usage = _usageFrom(body['usage']) ?? usage;
    final took = body['credits'];
    credits = took is int && took > 0 ? took : null;
    sawPictures = pictures && credits != null;
    web = _webIn(body);
  }

  /// Throws [AnswerSearchAsk] when [body] stops at the notice before the
  /// first search, with the words the model would search for.
  static void _stopAtNotice(Map<String, Object?> body, {bool change = false}) {
    if (body['ask'] case final Map ask) {
      if (_wordsIn(ask['words']) case final words?) {
        throw AnswerSearchAsk(
          words,
          fromNotes: [
            for (final word in (ask['fromNotes'] as List?) ?? const [])
              if (word is String && word.trim().isNotEmpty)
                word.length <= KapyWeb.wordsChars
                    ? word.trim()
                    : word.substring(0, KapyWeb.wordsChars).trim(),
          ].take(KapyWeb.fromNotesMax).toList(),
          agreed: switch (ask['agreed']) {
            final String agreed
                when agreed.isNotEmpty &&
                    agreed.length <= KapyWeb.agreedChars =>
              agreed,
            _ => null,
          },
          change: change,
        );
      }
    }
  }

  /// A reply's search words, each within [KapyWeb.wordsChars], or null when
  /// it holds none.
  static List<String>? _wordsIn(Object? raw) {
    if (raw is! List) return null;
    final words = [
      for (final item in raw)
        if (item is String && item.trim().isNotEmpty)
          item.length <= KapyWeb.wordsChars
              ? item.trim()
              : item.substring(0, KapyWeb.wordsChars).trim(),
    ].take(KapyWeb.wordsMax).toList();
    return words.isEmpty ? null : words;
  }

  /// What [body], an answer's last word, says of the web. Only pages with a
  /// web address of their own are kept, to be opened from the answer.
  static KapyWeb? _webIn(Map<String, Object?> body) {
    if (body['searched'] case final Map searched) {
      final words = _wordsIn(searched['words']);
      if (words == null) return null;
      final pages = [
        for (final source in (searched['sources'] as List?) ?? const [])
          ?KapyWeb.sourceOf(source),
      ];
      final seen = <String>{};
      return KapyWeb(
        status: KapyWebStatus.searched,
        words: words,
        sources: [
          for (final page in pages)
            if (seen.add(page.url)) page,
        ].take(KapyWeb.sourcesMax).toList(),
      );
    }
    if (body['notSearched'] case final Map notSearched) {
      final status = switch (notSearched['because']) {
        'off' => KapyWebStatus.off,
        'credits' => KapyWebStatus.credits,
        _ => null,
      };
      if (status == null) return null;
      return KapyWeb(
        status: status,
        words: _wordsIn(notSearched['words']) ?? const [],
      );
    }
    return null;
  }

  static String _answerIn(Map<String, Object?> body) {
    final answer = body['answer'];
    if (answer is! String || answer.trim().isEmpty) {
      throw const AnswerFailed(_broken);
    }
    return answer.trim();
  }

  http.Request _answerRequest(
    AnswerRequest request, {
    required bool pictures,
    Future<void>? abort,
  }) =>
      http.AbortableRequest(
          'POST',
          _baseUrl.resolve(request.act == null ? 'ai/answer' : 'ai/act'),
          abortTrigger: abort,
        )
        ..headers['content-type'] = 'application/json'
        ..body = jsonEncode({
          if (request.act case final act?) ...{
            'target': act.target,
            'markdownNote': act.markdownNote,
            if (act.actions.isNotEmpty)
              'actions': [
                for (final action in act.actions)
                  {'name': action.name, 'about': action.about},
              ],
          },
          'question': request.question,
          'notes': [
            for (final note in request.notes)
              {
                'title': note.title,
                'text': note.text,
                'edited': note.edited.toUtc().toIso8601String(),
              },
            if (request.memories.isNotEmpty)
              {
                'title': memoriesTitle,
                'text': memoriesNote(request.memories),
                'edited': request.today.toUtc().toIso8601String(),
              },
          ],
          'history': [
            for (final message in request.history)
              {
                'role': message.role.name,
                'text': message.text,
                if (message.web case final web?
                    when web.status == KapyWebStatus.searched &&
                        message.role == KapyRole.assistant)
                  'searched': {
                    'words': web.words,
                    'sources': [
                      for (final source in web.sources)
                        {'url': source.url, 'title': source.title},
                    ],
                  },
              },
          ],
          if (pictures && request.images.isNotEmpty)
            'images': [
              for (final image in request.images)
                {
                  'note': image.note,
                  'kind': image.kind.name,
                  'data': base64.encode(image.jpeg),
                },
            ],
          if (request.leftOut.isNotEmpty) 'leftOut': request.leftOut,
          'webSearch': ?request.webSearch?.name,
          if (request.webSearch == KapyWebSearch.on &&
              request.searchFor.isNotEmpty) ...{
            'searchFor': request.searchFor.take(KapyWeb.wordsMax).toList(),
            'searchAgreed': ?request.searchAgreed,
          },
        });

  Future<Map<String, Object?>> _send(http.Request request) async =>
      _decode(await _read(await _open(request, stream: false)));

  static Future<String> _read(http.StreamedResponse response) async {
    try {
      return await response.stream.bytesToString();
    } catch (error) {
      throw notReached(error);
    }
  }

  /// [request] sent, and its response once it is a 200: anything else is
  /// read here and thrown as what it means. With [stream], the server is
  /// asked to write the answer as it goes.
  Future<http.StreamedResponse> _open(
    http.Request request, {
    required bool stream,
  }) async {
    final token = _token();
    if (token == null) throw const AnswerSignInNeeded();
    request.headers
      ..['authorization'] = 'Bearer $token'
      ..['accept'] = stream ? 'text/event-stream' : 'application/json'
      ..[protocolHeader] = '$protocolVersion';

    final http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(timeout);
    } catch (error) {
      throw notReached(error);
    }
    if (response.statusCode == 200) return response;

    final body = _decode(await _read(response));
    switch (response.statusCode) {
      case 401 when body['error'] == 'unauthorized':
        throw const AnswerSignInNeeded();
      case 402:
        throw const AnswerProNeeded();
      case 413:
        throw const _TooLarge();
      case 426:
        throw const AnswerFailed(
          'Update Kapy Notes to use Kapy AI Cloud.',
          retry: false,
        );
      case 429:
        final usage = _usageFrom(body['usage']);
        if (usage == null) {
          final wait =
              int.tryParse(response.headers['retry-after'] ?? '') ??
              body['retryAfter'];
          throw wait is int && wait > 0
              ? AnswerTooFast(_busy, Duration(seconds: wait))
              : const AnswerFailed(_busy);
        }
        this.usage = usage;
        throw AnswerLimitReached(usage);
      case 502:
        throw const AnswerFailed(_failed);
      default:
        throw const AnswerFailed(_busy);
    }
  }

  static const String _broken = "Kapy AI couldn't answer. Try again.";
  static const String _failed = "Couldn't answer just now. Try again.";
  static const String _busy = "Kapy AI Cloud can't answer right now.";

  static CloudUsage? _usageFrom(Object? raw) {
    if (raw is! Map) return null;
    final remaining = raw['remaining'];
    final limit = raw['limit'];
    final resetsAt = DateTime.tryParse('${raw['resetsAt']}');
    if (remaining is! int || limit is! int || resetsAt == null) return null;
    return CloudUsage(
      remaining: remaining,
      limit: limit,
      resetsAt: resetsAt.toLocal(),
    );
  }

  static Map<String, Object?> _decode(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map ? decoded.cast<String, Object?>() : const {};
    } on FormatException {
      return const {};
    }
  }
}

/// A 413: the request held more than the server takes. From a server from
/// before pictures, the question is asked again with the words alone.
class _TooLarge implements Exception {
  const _TooLarge();
}
