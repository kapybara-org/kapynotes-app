import 'package:flutter/foundation.dart';

import 'local_store.dart';

/// The day's question on this device: whether it asks, and at what minute
/// of the day on the person's own clock. Off until the person says yes, on
/// a new install and on one that had the app before. Kept on this device
/// alone: a link never copies it and nothing syncs it, so saying yes on a
/// phone doesn't make the computer ask too.
class CheckInPrefs extends ChangeNotifier {
  CheckInPrefs(this._store);

  final LocalStore _store;

  static const String storeKey = 'checkIn.v1';

  /// 9:00 PM, until the person picks another time.
  static const int defaultMinute = 21 * 60;

  Map<String, Object?> get _data => switch (_store.data[storeKey]) {
    final Map<Object?, Object?> raw => {
      for (final MapEntry(:key, :value) in raw.entries)
        if (key is String) key: value,
    },
    _ => const {},
  };

  /// Whether this device asks.
  bool get isOn => _data['on'] == true;

  /// The minute of the day it asks at, kept while it's off so turning it
  /// back on asks at the same time.
  int get minute => switch (_data['minute']) {
    final int m when m >= 0 && m < 24 * 60 => m,
    _ => defaultMinute,
  };

  set isOn(bool value) {
    if (value == isOn) return;
    _put({..._data, 'on': value, if (value) 'offer': 'done'});
  }

  /// Whether the notes list's one-time offer of the question has had an
  /// earlier open of the app to wait through: see [armOffer].
  bool get offerArmed => _data['offer'] == 'armed';

  /// Whether the question has been offered on this device, by the first-run
  /// step or the list's card, or turned on: it is never offered again.
  bool get offered => _data['offer'] == 'done';

  /// The first open that knows of the offer: it comes no sooner than the
  /// next one, so never on the open straight after an update.
  void armOffer() {
    if (offerArmed || offered) return;
    _put({..._data, 'offer': 'armed'});
  }

  void markOffered() {
    if (offered) return;
    _put({..._data, 'offer': 'done'});
  }

  /// Whether the question offers a call with Kapy on this device, as the app
  /// last knew: talking is offered to this account, this device can talk,
  /// and there is talk time left. Kept, so a launch hands the question over
  /// as the last one did until it knows again.
  bool get callOffered => _data['call'] == true;

  set callOffered(bool value) {
    if (value == callOffered) return;
    _put({..._data, 'call': value});
  }

  /// Whether what a call from the question does has been shown on this
  /// device, before its first call.
  bool get callIntroShown => _data['callIntro'] == true;

  void markCallIntroShown() {
    if (callIntroShown) return;
    _put({..._data, 'callIntro': true});
  }

  set minute(int value) {
    if (value < 0 || value >= 24 * 60 || value == minute) return;
    _put({..._data, 'minute': value});
  }

  void _put(Map<String, Object?> data) {
    _store.putNow(storeKey, data);
    notifyListeners();
  }
}
