import 'dart:ui' show DisplayFeature, DisplayFeatureType;

import 'package:flutter/widgets.dart';

import '../core/platform.dart';

/// How the home page lays a window out.
enum WindowLayout {
  /// The phone design: one page at a time, the bar at the foot.
  phone,

  /// A touch screen with room for the rail, the list and the note side by
  /// side, and sheets as centred cards.
  regular,

  /// The rail, a list the width of its divider, and the note under tabs that
  /// split: every desktop window, and a tablet's.
  desktop,
}

/// From this width up, and this height, a touch screen has room for the
/// regular layout: the rail with its four places, and the note's 157 pt
/// header over its lines with the keyboard up.
const double kRegularWidth = 600;

/// The width from which a touch screen had the desktop layout before the
/// regular one existed, and the shortest side from which it is a tablet. An
/// iPad's smallest, the mini upright, is 744.
const double kTabletSide = 720;

/// The layout for a window of [size] showing [features], decided here alone.
///
/// A desktop window keeps the desktop layout at every width. A touch window
/// at least [kRegularWidth] each way is regular: a phone that unfolds, held
/// either way up, and an iPad's pane in Split View. Two kinds keep what they
/// had before the regular layout (KAP-607): a tablet, a window whose
/// shortest side is [kTabletSide] or more with no fold or hinge through it,
/// so that it keeps its tabs and split editor; and a phone on its side,
/// too short for the regular layout, whose desktop layout already steps
/// aside for the keyboard. Each has the desktop layout from [kTabletSide]
/// wide and the phone's below it. Deciding by size alone is the [tablet]
/// line returning false.
WindowLayout windowLayoutOf(Size size, List<DisplayFeature> features) {
  if (!AppPlatform.isMobile) return WindowLayout.desktop;
  final tablet = _tablet(size, features);
  if (!tablet && size.shortestSide >= kRegularWidth) {
    return WindowLayout.regular;
  }
  return size.width < kTabletSide ? WindowLayout.phone : WindowLayout.desktop;
}

/// Whether a window of [size] showing [features] is a tablet's: its
/// shortest side [kTabletSide] or more, with no fold or hinge through it.
bool _tablet(Size size, List<DisplayFeature> features) =>
    size.shortestSide >= kTabletSide &&
    !features.any(
      (feature) =>
          feature.type == DisplayFeatureType.fold ||
          feature.type == DisplayFeatureType.hinge,
    );

/// Whether a window of [size] showing [features] is a phone's, held either
/// way up or unfolded: a touch screen that is no tablet.
bool phoneWindowOf(Size size, List<DisplayFeature> features) =>
    AppPlatform.isMobile && !_tablet(size, features);

/// Whether [context]'s window is a phone's; see [phoneWindowOf].
bool phoneWindow(BuildContext context) => phoneWindowOf(
  MediaQuery.sizeOf(context),
  MediaQuery.displayFeaturesOf(context),
);

/// The layout [context]'s window has.
WindowLayout windowLayout(BuildContext context) => windowLayoutOf(
  MediaQuery.sizeOf(context),
  MediaQuery.displayFeaturesOf(context),
);
