import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/window_chrome.dart';

/// The Mac's close, minimise and zoom buttons, painted where macOS draws
/// them over the window ([WindowChrome.buttonsLeft] and
/// [WindowChrome.buttonsMiddle]), for picture tests: a test has no window,
/// so without these nothing would show what comes under them. They fade
/// as [WindowChrome.showButtons] says and are gone in full screen, as the
/// real ones are.
class DrawnWindowButtons extends StatelessWidget {
  const DrawnWindowButtons({super.key, required this.child});

  final Widget child;

  static const _faces = [
    (fill: Color(0xFFFF5F57), ring: Color(0xFFE0443E)),
    (fill: Color(0xFFFEBC2E), ring: Color(0xFFDEA123)),
    (fill: Color(0xFF28C840), ring: Color(0xFF1AAB29)),
  ];

  @override
  Widget build(BuildContext context) {
    if (!WindowChrome.debugPaintButtons || !AppPlatform.isMacOS) return child;
    return Stack(
      textDirection: TextDirection.ltr,
      fit: StackFit.passthrough,
      children: [
        child,
        ValueListenableBuilder(
          valueListenable: WindowChrome.rowMiddle,
          builder: (context, middle, _) => Positioned(
            left: WindowChrome.buttonsLeft,
            top: middle - WindowChrome.buttonSize / 2,
            child: IgnorePointer(
              child: ValueListenableBuilder(
                valueListenable: WindowChrome.fullScreen,
                builder: (context, fullScreen, _) => ValueListenableBuilder(
                  valueListenable: WindowChrome.buttonsShown,
                  builder: (context, shown, _) => Visibility(
                    visible: shown && !fullScreen,
                    child: Row(
                      key: const ValueKey('drawn-window-buttons'),
                      spacing:
                          WindowChrome.buttonPitch - WindowChrome.buttonSize,
                      children: [
                        for (final face in _faces)
                          Container(
                            width: WindowChrome.buttonSize,
                            height: WindowChrome.buttonSize,
                            decoration: BoxDecoration(
                              color: face.fill,
                              shape: BoxShape.circle,
                              border: Border.all(color: face.ring, width: 0.5),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
