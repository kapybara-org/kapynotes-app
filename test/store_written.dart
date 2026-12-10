import 'dart:async';

import 'package:kapy_notes/data/local_store.dart';

/// Completes once the store's write has landed. A write that fails leaves the
/// state at failed through every later change until one succeeds, so this
/// waits for the store itself rather than for a stretch of real time.
Future<void> storeWritten(LocalStore store) {
  if (store.writes.value == StoreWrite.written) return Future<void>.value();
  final done = Completer<void>();
  void check() {
    if (store.writes.value != StoreWrite.written) return;
    store.writes.removeListener(check);
    done.complete();
  }

  store.writes.addListener(check);
  return done.future;
}
