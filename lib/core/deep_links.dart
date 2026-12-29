import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

import '../calendar/calendar_redirects.dart' show calendarReturns;
import '../sync/joining.dart';
import '../sync/sign_in/apple_sign_in.dart' show signInReturns;
import 'add_link.dart';
import 'oauth/app_link_returns.dart';

/// Links that open the app, turned into somewhere to go.
///
/// `kapynotes://join/<token>` and `kapynotes://space/<token>` on every
/// platform, and on Android the https links it has verified against
/// kapynotes.com. `kapynotes://notebooks` is a place in the app ([AppPlace]),
/// held in [place] the same way. `kapynotes://sign-in` is a sign-in coming back to Android,
/// given to the sign-in waiting for it ([returns]) and to nothing else, and
/// an Android calendar sign-in's answer goes to [calendarReturns] the same
/// way. `kapynotes://add#…`, and on a phone `https://go.kapynotes.com/add#…`,
/// hand over to-dos from a shared page ([pendingAdd]). Anything else is
/// ignored.
///
/// The latest one is held until something takes it, because a link can arrive
/// before there is anyone to act on it: at launch, while the account is still
/// restoring, or while signed out. Taking it clears it, so it is acted on once.
///
/// Built in `main()` and handed to the app, never inside a widget. With no
/// native side — which is every widget test — cancelling a subscription to the
/// platform's stream never completes, and a suite that met one would hang.
class DeepLinks extends ChangeNotifier {
  DeepLinks(
    Stream<Uri> links, {
    AppLinkReturns? returns,
    AppLinkReturns? calendar,
  }) : returns = returns ?? signInReturns,
       calendar = calendar ?? calendarReturns {
    _subscription = links.listen(offer, onError: (Object _) {});
  }

  /// Where a sign-in's answer goes.
  final AppLinkReturns returns;

  /// Where an Android calendar sign-in's answer goes.
  final AppLinkReturns calendar;

  /// The platform's links. `uriLinkStream` carries the one the app was
  /// launched with as well as every one after it, so nothing else is asked:
  /// asking `getInitialLink` too would deliver a cold start's link twice.
  factory DeepLinks.platform() => DeepLinks(AppLinks().uriLinkStream);

  late final StreamSubscription<Uri> _subscription;
  AddLink? _pendingAdd;
  JoinTarget? _pending;
  AppPlace? _place;
  Object? _last;
  DateTime? _lastAt;
  String? _lastAdd;
  DateTime? _lastAddAt;

  /// The same Add to my to-dos link again within a few seconds is the same
  /// link, handed over twice.
  bool _repeats(String link) {
    final now = DateTime.now();
    final at = _lastAddAt;
    final again =
        link == _lastAdd &&
        at != null &&
        now.difference(at) < const Duration(seconds: 5);
    _lastAdd = link;
    _lastAddAt = now;
    return again;
  }

  /// The link waiting to be acted on, if any.
  JoinTarget? get pending => _pending;

  /// To-dos from a shared page, waiting to be shown before anything is
  /// added.
  AddLink? get pendingAdd => _pendingAdd;

  /// Takes the waiting to-dos, so they are offered exactly once.
  AddLink? takeAdd() {
    final add = _pendingAdd;
    _pendingAdd = null;
    return add;
  }

  /// The place in the app a link waits to open, if any.
  AppPlace? get place => _place;

  /// Offers a link. The same one again within a few seconds is the same
  /// link: a platform can hand over a launch link twice.
  void offer(Uri uri) {
    if (returns.offer(uri) || calendar.offer(uri)) return;
    if (readAddLink(uri) case final add?) {
      if (_repeats(uri.toString())) return;
      _pendingAdd = add;
      notifyListeners();
      return;
    }
    final target = parseJoinTarget(uri.toString());
    final place = target == null ? AppPlace.of(uri) : null;
    final Object? link = target ?? place;
    if (link == null) return;
    final now = DateTime.now();
    final at = _lastAt;
    if (link == _last &&
        at != null &&
        now.difference(at) < const Duration(seconds: 5)) {
      return;
    }
    _last = link;
    _lastAt = now;
    if (target != null) _pending = target;
    if (place != null) _place = place;
    notifyListeners();
  }

  /// Takes the waiting link, so that it is acted on exactly once.
  JoinTarget? take() {
    final target = _pending;
    _pending = null;
    return target;
  }

  /// Takes the waiting place, so that it is opened exactly once.
  AppPlace? takePlace() {
    final place = _place;
    _place = null;
    return place;
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }
}

/// A place in the app a `kapynotes://` link opens, as a person would get
/// there themselves.
enum AppPlace {
  /// `kapynotes://notebooks`: Notebooks.
  notebooks;

  /// The place [uri] opens, or null for any other link.
  static AppPlace? of(Uri uri) {
    if (uri.scheme != 'kapynotes' || uri.hasQuery || uri.hasFragment) {
      return null;
    }
    if (uri.path.isNotEmpty && uri.path != '/') return null;
    return switch (uri.host) {
      'notebooks' => AppPlace.notebooks,
      _ => null,
    };
  }
}
