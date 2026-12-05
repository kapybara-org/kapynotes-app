import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../sync/sync_api.dart' show protocolHeader, protocolVersion;
import 'answer_engine.dart';
import 'kapy_ai.dart';

/// Kapy AI Cloud: Kapy's server, which hands the question and the notes it
/// read to a model it never names, and keeps nothing but a count.
///
/// The contract is `GET /ai/usage`, `POST /ai/answer` and `POST /ai/act`
/// (see the kapynotes repository), behind the same session and protocol
/// header as every other call, and Pro only.
class KapyCloudClient implements AnswerEngine {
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

  Future<CloudUsage> fetchUsage() async {
    final body = await _send(http.Request('GET', _baseUrl.resolve('ai/usage')));
    return usage = _usageFrom(body) ?? (throw const AnswerFailed(_broken));
  }

  @override
  Future<String> answer(KapyModel model, AnswerRequest request) async {
    credits = null;
    sawPictures = false;
    var pictures = request.images.isNotEmpty;
    Map<String, Object?> body;
    try {
      body = await _send(_answerRequest(request, pictures: pictures));
    } on _TooLarge {
      if (!pictures) throw const AnswerFailed(_broken);
      pictures = false;
      body = await _send(_answerRequest(request, pictures: false));
    }
    usage = _usageFrom(body['usage']) ?? usage;
    final took = body['credits'];
    credits = took is int && took > 0 ? took : null;
    sawPictures = pictures && credits != null;
    if (request.act != null) {
      if (body['reply'] is! String) throw const AnswerFailed(_broken);
      return jsonEncode({
        for (final key in ['reply', 'changes', 'newNote', 'sources'])
          if (body.containsKey(key)) key: body[key],
      });
    }
    final answer = body['answer'];
    if (answer is! String || answer.trim().isEmpty) {
      throw const AnswerFailed(_broken);
    }
    return answer.trim();
  }

  http.Request _answerRequest(
    AnswerRequest request, {
    required bool pictures,
  }) =>
      http.Request(
          'POST',
          _baseUrl.resolve(request.act == null ? 'ai/answer' : 'ai/act'),
        )
        ..headers['content-type'] = 'application/json'
        ..body = jsonEncode({
          if (request.act case final act?) ...{
            'target': act.target,
            'markdownNote': act.markdownNote,
            'research': act.research,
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
              {'role': message.role.name, 'text': message.text},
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
        });

  Future<Map<String, Object?>> _send(http.Request request) async {
    final token = _token();
    if (token == null) throw const AnswerSignInNeeded();
    request.headers
      ..['authorization'] = 'Bearer $token'
      ..['accept'] = 'application/json'
      ..[protocolHeader] = '$protocolVersion';

    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _client.send(request).timeout(timeout),
      );
    } catch (_) {
      throw const AnswerOffline();
    }

    final body = _decode(response.body);
    switch (response.statusCode) {
      case 200:
        return body;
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
      case 429 when body['error'] == 'research needs credits':
        usage = _usageFrom(body['usage']) ?? usage;
        throw const AnswerResearchUnavailable();
      case 503 when body['error'] == 'research off':
        throw const AnswerResearchUnavailable();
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
        throw const AnswerFailed("Couldn't answer just now. Try again.");
      default:
        throw const AnswerFailed(_busy);
    }
  }

  static const String _broken = "Kapy AI couldn't answer. Try again.";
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
