import 'local_store.dart';

/// Kapy peeks out from the caret once a day on this device (KAP-1049): at the
/// first pause of the app's day, in whichever tab, pane or launch it comes.
/// Remembered on this device alone, never synced. The day counts as soon as
/// the peek has started.
class KapyPeekDay {
  KapyPeekDay(this._store, {required int Function() today}) : _today = today;

  static const String storeKey = 'kapyCursorPeekDay.v1';

  final LocalStore _store;

  /// The app's own day, as the day's tabs count it.
  final int Function() _today;

  /// Whether Kapy has yet to peek today.
  bool get due => _store.read<int>(storeKey) != _today();

  /// Kapy has started to peek: not again until tomorrow.
  void peeked() => _store.putNow(storeKey, _today());
}
