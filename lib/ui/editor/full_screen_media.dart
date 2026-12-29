import 'package:flutter/widgets.dart';

/// Where a note's photo or video opens full screen: over the whole app, on
/// the root navigator.
///
/// On a phone the note page sits in a navigator of its own, which the
/// regular layout builds again once the turned phone is wider than
/// kRegularWidth: a viewer pushed there was dropped with it, so the photo
/// closed as the phone turned and the app stood upright again (KAP-1049).
/// Over the whole app it outlives the layout below it, so Hidden Notes close
/// it themselves as they lock ([closeAll]).
abstract final class FullScreenMedia {
  static final Set<Route<Object?>> _open = {};

  /// Pushes [route] over the whole app from [context].
  static Future<T?> push<T>(BuildContext context, Route<T> route) {
    _open.add(route);
    route.popped.whenComplete(() => _open.remove(route));
    return Navigator.of(context, rootNavigator: true).push(route);
  }

  /// Closes every photo and video open full screen, as Hidden Notes lock: one
  /// opened from a hidden note mustn't stay over the app once they have.
  static void closeAll() {
    for (final route in [..._open]) {
      if (route.isActive) route.navigator?.removeRoute(route);
    }
    _open.clear();
  }
}
