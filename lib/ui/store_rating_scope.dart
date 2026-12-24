import 'package:flutter/widgets.dart';

import '../data/store_rating.dart';
import 'back_entry.dart';

/// Hands the app's [StoreRating] to where a good moment, an error or a
/// message about paying happens. Holds null on a computer, and is missing
/// in a test that doesn't build the app.
class StoreRatingScope extends InheritedWidget {
  const StoreRatingScope({
    super.key,
    required this.rating,
    required super.child,
  });

  final StoreRating? rating;

  /// The rating above [context], without depending on it: everything that
  /// tells it something does so once, outside a build.
  static StoreRating? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<StoreRatingScope>()?.rating;

  @override
  bool updateShouldNotify(StoreRatingScope oldWidget) =>
      rating != oldWidget.rating;
}

/// Something that says what went wrong, or talks about paying, such as an
/// Upgrade button: once it has shown, the store's rating request waits a
/// day.
class HoldsRatingBack extends StatefulWidget {
  const HoldsRatingBack({super.key, required this.child});

  final Widget child;

  @override
  State<HoldsRatingBack> createState() => _HoldsRatingBackState();
}

class _HoldsRatingBackState extends State<HoldsRatingBack> {
  bool _told = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_told) return;
    _told = true;
    StoreRatingScope.maybeOf(context)?.holdBack();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Whether nothing on screen is in the way of the store's rating request:
/// no text field focused and no keyboard up, nothing open over the app on
/// [root] (Settings, a sheet, a dialog), and no menu, popover or sheet over
/// a page on a navigator of its own.
bool screenIsCalm(NavigatorState? root) {
  if (root == null || !root.mounted || root.canPop()) return false;
  if (BackEntry.anyOpen) return false;
  for (final view in WidgetsBinding.instance.platformDispatcher.views) {
    if (view.viewInsets.bottom > 0) return false;
  }
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null || !focused.mounted) return true;
  if (focused.widget is EditableText ||
      focused.findAncestorWidgetOfExactType<EditableText>() != null) {
    return false;
  }
  return ModalRoute.of(focused) is! PopupRoute;
}
