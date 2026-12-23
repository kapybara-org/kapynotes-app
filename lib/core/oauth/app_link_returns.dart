import 'dart:async';

import 'package:flutter/foundation.dart';

/// Answers that come back to the app as a link of its own, such as
/// `kapynotes://sign-in?…&state=…` on Android, given to the one wait with
/// the same state.
///
/// A link is an answer only when it's addressed to [scheme]://[host] and
/// carries the waiting state. Every such link is kept from the app's other
/// links (see [offer]), and one that isn't the awaited answer is dropped: a
/// stale tab, another state, or nothing waiting at all.
class AppLinkReturns {
  AppLinkReturns({
    required this.scheme,
    required this.host,
    this.settle = const Duration(seconds: 2),
  });

  final String scheme;
  final String host;

  /// How long after the person comes back to the app an answer may still
  /// arrive. Past it, they closed the page without finishing.
  final Duration settle;

  _Waiting? _waiting;

  bool get waiting => _waiting != null;

  bool isReturn(Uri uri) =>
      uri.scheme == scheme && uri.host == host;

  /// Waits for the answer with [state] until [timeout]. Null when nothing
  /// came. A wait already here is let go.
  Future<Map<String, String>?> wait(String state, Duration timeout) {
    _end(null);
    final waiting = _Waiting(state);
    waiting.timeout = Timer(timeout, () {
      waiting.timedOut = true;
      _end(null, waiting);
    });
    _waiting = waiting;
    return waiting.answer.future;
  }

  /// Whether the wait for [state] ended because nothing came in time.
  bool timedOut(String state) => _lastTimedOut == state;
  String? _lastTimedOut;

  /// Takes [uri] when it's one of these answers, answering whether it was,
  /// so nothing else acts on it.
  bool offer(Uri uri) {
    if (!isReturn(uri)) return false;
    final waiting = _waiting;
    final query = uri.queryParameters;
    if (waiting == null || query['state'] != waiting.state) {
      debugPrint('KapyNotes: an answer came back with no wait for it');
      return true;
    }
    _end(Map.unmodifiable(query), waiting);
    return true;
  }

  /// The app is in front again: an answer still to come arrives within
  /// [settle], or the person closed the page.
  void resumed() {
    final waiting = _waiting;
    if (waiting == null) return;
    waiting.settle?.cancel();
    waiting.settle = Timer(settle, () => _end(null, waiting));
  }

  /// Lets go of the wait for [state], if it's still here.
  void stop(String state) {
    final waiting = _waiting;
    if (waiting != null && waiting.state == state) _end(null, waiting);
  }

  void _end(Map<String, String>? answer, [_Waiting? only]) {
    final waiting = _waiting;
    if (waiting == null || (only != null && !identical(waiting, only))) return;
    _waiting = null;
    waiting.timeout?.cancel();
    waiting.settle?.cancel();
    if (waiting.timedOut) _lastTimedOut = waiting.state;
    if (!waiting.answer.isCompleted) waiting.answer.complete(answer);
  }
}

class _Waiting {
  _Waiting(this.state);

  final String state;
  final Completer<Map<String, String>?> answer = Completer();
  Timer? timeout;
  Timer? settle;
  bool timedOut = false;
}
