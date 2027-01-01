import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/platform.dart';
import '../../data/local_store.dart';
import '../../data/notes_store.dart';
import '../../data/store_rating.dart';
import '../../sync/config.dart';
import '../../sync/sync_api.dart' show protocolHeader, protocolVersion;
import 'kapy_talk.dart';

enum CallProblem {
  noise('Background noise'),
  cutOff('Kapy got stuck or cut off'),
  cantHearKapy('I couldn’t hear Kapy'),
  cantHearMe('Kapy couldn’t hear me'),
  slow('It was slow');

  const CallProblem(this.label);
  final String label;
}

typedef CallReport = ({int stars, Set<CallProblem> problems, String comment});

class CallFeedback {
  CallFeedback(
    this._store, {
    required this.userId,
    required this.token,
    http.Client? client,
  }) : _client = client;

  final LocalStore _store;
  final String? Function() userId;
  final String? Function() token;
  final http.Client? _client;
  bool _sending = false;
  String? _caller;

  String? ended(KapyTalk? talk) {
    if (talk?.began != null && talk?.stopped == null) {
      _caller ??= userId();
      return null;
    }
    final previous = _caller;
    _caller = null;
    return previous == userId() ? previous : null;
  }

  bool get offerReview => !StoreRating.deferred(_store);

  String get _system {
    if (AppPlatform.isIOS) return 'iOS';
    if (AppPlatform.isMacOS) return 'macOS';
    if (AppPlatform.isWindows) return 'Windows';
    if (AppPlatform.isLinux) return 'Linux';
    return 'Android';
  }

  void notNow() => StoreRating.notNow(_store);

  List<Map<String, Object?>> _queue(String key) =>
      _store
          .read<List<Object?>>(key)
          ?.whereType<Map<String, Object?>>()
          .toList() ??
      [];

  Future<String?> _version() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final version = RegExp(r'^\d+\.\d+\.\d+').stringMatch(info.version);
      if (version == null) return null;
      return RegExp(r'^\d+$').hasMatch(info.buildNumber)
          ? '$version+${info.buildNumber}'
          : version;
    } on Exception {
      return null;
    }
  }

  Future<void> save(String owner, CallReport report) async {
    if (report.stars < 1 || report.stars > 4) return;
    final key = 'callFeedback.v1.$owner';
    final version = await _version();
    _store.putNow(key, [
      ..._queue(key),
      {
        'id': NotesStore.newId(),
        'stars': report.stars,
        'problems': [for (final problem in report.problems) problem.name],
        'comment': utf8.decode(
          utf8.encode(report.comment.replaceAll('\x00', '').trim()),
        ),
        'system': _system,
        'version': version,
      },
    ]);
    await retry();
  }

  Future<void> retry() async {
    final owner = userId();
    if (_sending || owner == null) return;
    final key = 'callFeedback.v1.$owner';
    _sending = true;
    try {
      while (userId() == owner) {
        final next = _queue(key).firstOrNull;
        if (next == null) return;
        if (next['version'] == null) {
          final version = await _version();
          if (version == null) return;
          next['version'] = version;
          _store.putNow(key, _queue(key));
        }
        final bearer = token();
        if (userId() != owner || bearer == null) return;
        final post = _client?.post ?? http.post;
        final response = await post(
          Uri.parse(kApiBaseUrl).resolve('voice/feedback'),
          headers: {
            'authorization': 'Bearer $bearer',
            protocolHeader: '$protocolVersion',
            'content-type': 'application/json',
          },
          body: jsonEncode({
            for (final field in const [
              'id',
              'stars',
              'problems',
              'comment',
              'system',
              'version',
            ])
              field: next[field],
          }),
        ).timeout(const Duration(seconds: 15));
        if (response.statusCode != 204) return;
        _store.putNow(
          key,
          _queue(key)..removeWhere((item) => item['id'] == next['id']),
        );
      }
    } on Exception {
      return;
    } finally {
      _sending = false;
    }
  }
}
