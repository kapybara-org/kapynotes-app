import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../sync/config.dart';
import 'crash_text.dart';

enum CrashSend { sent, later, dropped }

/// Posts [report] to `/crashes`. A missing route, or a body the server will
/// never accept, is [CrashSend.dropped]: retrying would show nothing and
/// change nothing. A down server or a slow one is [CrashSend.later].
Future<CrashSend> postCrash(
  CrashReport report, {
  http.Client? client,
  String? token,
  String? baseUrl,
}) async {
  if (!report.sendable) return CrashSend.dropped;
  final own = client == null;
  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .post(
          Uri.parse(baseUrl ?? kApiBaseUrl).resolve('crashes'),
          headers: {
            'content-type': 'application/json',
            'accept': 'application/json',
            if (token != null && token.isNotEmpty) 'authorization': 'Bearer $token',
          },
          body: crashBytes(report),
        )
        .timeout(const Duration(seconds: 30));
    return switch (response.statusCode) {
      204 => CrashSend.sent,
      400 || 404 || 413 || 415 => CrashSend.dropped,
      _ => CrashSend.later,
    };
  } on TimeoutException {
    return CrashSend.later;
  } catch (_) {
    return CrashSend.later;
  } finally {
    if (own) httpClient.close();
  }
}

/// Sends what is queued. A sent or dropped report leaves the queue. A report
/// that has to wait stays, and the next open tries again.
Future<void> flushCrashes(
  List<CrashReport> queued,
  Future<void> Function(String id, CrashSend result) settle, {
  http.Client? client,
  String? token,
  String? baseUrl,
  Future<CrashSend> Function(CrashReport report)? post,
}) async {
  for (final report in [...queued]) {
    final result = post == null
        ? await postCrash(report, client: client, token: token, baseUrl: baseUrl)
        : await post(report);
    if (result == CrashSend.sent || result == CrashSend.dropped) {
      await settle(report.id, result);
    }
  }
}

/// The JSON a test, or the card, can read back. Not a second shape.
String crashWire(CrashReport report) => jsonEncode(report.toJson());
