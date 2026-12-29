import 'package:flutter/widgets.dart';

import '../../core/platform.dart';

/// Where a note's photo or video opens full screen: over the whole app, on
/// the root navigator.
///
/// On a phone the note page sits in a navigator of its own, which the
/// regular layout builds again once the turned phone is wider than
/// kRegularWidth: a viewer pushed there was dropped with it, so the photo
/// closed as the phone turned and the app stood upright again (KAP-1049).
/// Over the whole app it outlives the layout below it, so Hidden Notes close
/// it themselves as they lock ([closeAll]), and the home page keeps the
/// layout it had under it while one is open ([changes]).
abstract final class FullScreenMedia {
  static final Set<Route<Object?>> _open = {};
  static final ValueNotifier<int> _changes = ValueNotifier(0);

  /// Tells when a photo or video opens full screen or closes.
  static Listenable get changes => _changes;

  /// Whether a photo or video is open full screen.
  static bool get isOpen {
    _open.removeWhere((route) => !route.isActive);
    return _open.isNotEmpty;
  }

  /// Pushes [route] over the whole app from [context].
  ///
  /// On a phone or tablet the note under it lets go of the keyboard first: a
  /// keyboard asked for as the photo or video opens is aborted under it, and
  /// Android then gives the next Back or two after a turn to that keyboard
  /// rather than to the viewer.
  static Future<T?> push<T>(BuildContext context, Route<T> route) {
    if (AppPlatform.isMobile) FocusManager.instance.primaryFocus?.unfocus();
    final pushed = Navigator.of(context, rootNavigator: true).push(route);
    _open.add(route);
    route.popped.whenComplete(() {
      if (_open.remove(route)) _changes.value++;
    });
    _changes.value++;
    return pushed;
  }

  /// Closes every photo and video open full screen, as Hidden Notes lock: one
  /// opened from a hidden note mustn't stay over the app once they have.
  static void closeAll() {
    final open = [..._open];
    _open.clear();
    for (final route in open) {
      if (route.isActive) route.navigator?.removeRoute(route);
    }
    if (open.isNotEmpty) _changes.value++;
  }
}
