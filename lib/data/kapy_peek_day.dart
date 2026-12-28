import 'local_store.dart';

/// Kapy's one peek a day on this device (KAP-1049): from the caret at the
/// first pause of the app's day, and from the page's corner at the first
/// idle minute, each on a day of its own, in whichever tab, pane or launch
/// it comes. Remembered on this device alone, never synced.
class KapyPeekDay {
  /// Kapy's peek out from the caret, which counts as soon as it has started.
  KapyPeekDay.cursor(LocalStore store, {required int Function() today})
    : this._(store, cursorKey, today);

  /// Kapy's look-in from the page's corner, which counts once it is out: one
  /// held back, or sent away on its way in, is still to come.
  KapyPeekDay.page(LocalStore store, {required int Function() today})
    : this._(store, pageKey, today);

  KapyPeekDay._(this._store, this._key, this._today);

  static const String cursorKey = 'kapyCursorPeekDay.v1';
  static const String pageKey = 'kapyPagePeekDay.v1';

  final LocalStore _store;
  final String _key;

  /// The app's own day, as the day's tabs count it.
  final int Function() _today;

  /// Whether a pane has today's peek on its way, so no other starts one.
  bool _claimed = false;

  /// Whether Kapy has yet to peek today.
  bool get due => _store.read<int>(_key) != _today();

  /// Takes today's peek for one pane while it comes out, or false where it
  /// was had today or another pane has it on its way.
  bool claim() {
    if (!due || _claimed) return false;
    return _claimed = true;
  }

  /// The peek [claim] took was sent away before it was out: still to come.
  void release() => _claimed = false;

  /// Kapy has peeked: not again until tomorrow.
  void peeked() {
    _claimed = false;
    _store.putNow(_key, _today());
  }
}
