import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/check_in_prefs.dart';

/// Offers the day's question once to somebody who had the app before it
/// came, in the notes list: they never see the first-run step that offers it
/// to a new install.
///
/// Once per device and never again after either answer, never where the
/// first-run step offered it or the question is already on, and never on the
/// open it is first known on, which is the one straight after the update
/// that brings it. Like the trial's notice it waits for a calm moment
/// ([calm]), which also keeps it away while another notice is showing.
class CheckInOffer extends ChangeNotifier {
  CheckInOffer({
    required CheckInPrefs prefs,
    required bool Function() calm,
    this.lookEvery = const Duration(seconds: 5),
  }) : _prefs = prefs,
       _calm = calm,
       _waited = prefs.offerArmed {
    _prefs.armOffer();
    _prefs.addListener(_update);
    _update();
  }

  final CheckInPrefs _prefs;
  final bool Function() _calm;

  /// Whether an earlier open already knew of the offer.
  final bool _waited;

  /// How often an offer that is due looks for a calm moment.
  final Duration lookEvery;

  Timer? _look;
  bool _showing = false;
  bool _disposed = false;

  /// Whether the card is on screen.
  bool get showing => _showing;

  bool get _due => _waited && !_prefs.offered && !_prefs.isOn;

  void _update() {
    if (_disposed) return;
    final due = _due;
    final next = due && (_showing || _calm());
    if (next != _showing) {
      _showing = next;
      notifyListeners();
    }
    if (due && !_showing) {
      _look ??= Timer.periodic(lookEvery, (_) => _update());
    } else {
      _look?.cancel();
      _look = null;
    }
  }

  /// Something that [calm] reads has just changed: looks now rather than
  /// at the next tick.
  void look() => _update();

  /// Either answer, Ask me each day or the ×: it has been offered.
  void close() => _prefs.markOffered();

  @override
  void dispose() {
    _disposed = true;
    _look?.cancel();
    _prefs.removeListener(_update);
    super.dispose();
  }
}
