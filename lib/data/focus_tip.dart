import 'local_store.dart';

/// Why the tip about Focus mode is offered.
enum FocusTipMoment {
  /// The person has just hidden the notes list themselves, asking for less
  /// around the note.
  listHidden,

  /// A long stretch of writing in one note has come to a pause.
  writingPaused,
}

/// The one tip that tells somebody Focus mode is there (KAP-1032): once per
/// device in all, never for somebody who has used Focus mode, and never in
/// the session the app was first opened in, when the first-run steps are
/// enough to take in.
///
/// It only says whether the tip is still due and remembers that it was
/// shown; when it is calm enough to show is the window's to judge.
class FocusTipOffer {
  FocusTipOffer(this._store, {required bool Function() used}) : _used = used;

  static const String _shownKey = 'focusModeTip.v1';
  static const String _sessionsKey = 'focusModeTipSessions.v1';

  /// How long somebody writes in one note, with no gap longer than
  /// [writingGap], before a pause in it may bring the tip.
  static const Duration writingStretch = Duration(minutes: 10);

  /// A longer gap between keys ends a stretch of writing.
  static const Duration writingGap = Duration(seconds: 30);

  /// How long nothing is typed before it counts as a pause.
  static const Duration pause = Duration(seconds: 5);

  final LocalStore _store;
  final bool Function() _used;
  bool _counted = false;

  /// Counts this session, once, so the first one on this device is known.
  void countSession() {
    if (_counted || shown) return;
    _counted = true;
    _store.putNow(_sessionsKey, sessions + 1);
  }

  /// The sessions counted on this device before the tip was shown.
  int get sessions => _store.read<int>(_sessionsKey) ?? 0;

  /// Whether the tip has been shown on this device.
  bool get shown => _store.read<bool>(_shownKey) ?? false;

  /// Whether the tip may still be shown: not yet shown, not in the first
  /// session, and not to somebody who has used Focus mode.
  bool get due => !shown && sessions >= 2 && !_used();

  /// The tip is on screen: never again on this device.
  void markShown() => _store.putNow(_shownKey, true);
}
