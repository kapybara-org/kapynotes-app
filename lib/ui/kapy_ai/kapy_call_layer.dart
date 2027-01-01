import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import 'kapy_call_inset.dart';
import 'kapy_ai_panel.dart' show KapyAiPanelController;
import 'kapy_call_strip.dart';

class KapyCallNavigation extends NavigatorObserver with ChangeNotifier {
  KapyAiPanelController? _panel;
  Route<dynamic>? _top;
  VoidCallback? _show;
  VoidCallback? _end;

  void attach({
    required KapyAiPanelController panel,
    required VoidCallback onShow,
    required VoidCallback onEnd,
  }) {
    _panel = panel..addListener(notifyListeners);
    _show = onShow;
    _end = onEnd;
    _refresh();
  }

  void detach() {
    _panel?.removeListener(notifyListeners);
    _panel = null;
    _show = null;
    _end = null;
    _refresh();
  }

  bool get showsPill {
    final panel = _panel;
    if (panel == null) return false;
    if (!panel.isOpen || panel.callAside) return true;
    final sheet = panel.sheet;
    return sheet != null ? sheet != _top : _top?.isFirst == false;
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    _top = topRoute;
    _refresh();
  }

  void _refresh() => scheduleMicrotask(() {
    if (hasListeners) notifyListeners();
  });
}

class KapyCallLayer extends StatefulWidget {
  const KapyCallLayer({
    super.key,
    required this.navigation,
    required this.ai,
    required this.child,
  });

  final KapyCallNavigation navigation;
  final KapyAi ai;
  final Widget child;

  @override
  State<KapyCallLayer> createState() => _KapyCallLayerState();
}

class _KapyCallLayerState extends State<KapyCallLayer> {
  Widget? _pill;

  @override
  Widget build(BuildContext context) {
    final navigation = widget.navigation;
    final media = MediaQuery.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([widget.ai, navigation]),
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        child: widget.child,
      ),
      builder: (context, child) {
        final talk = widget.ai.talk;
        final show = talk != null && widget.ai.inCall && navigation.showsPill;
        if (show) {
          _pill = KapyCallStrip(
            key: ObjectKey(talk),
            talk: talk,
            onShow: navigation._show!,
            onEnd: navigation._end!,
          );
        }
        return TweenAnimationBuilder<double>(
          tween: Tween(end: show ? 1 : 0),
          duration: media.disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          child: child,
          builder: (context, value, child) {
            if (value == 0 && !show) _pill = null;
            final inset = KapyCallInset.space * value;
            return Stack(
              fit: StackFit.expand,
              children: [
                MediaQuery(
                  data: media.copyWith(
                    padding: media.padding.copyWith(
                      top: media.padding.top + inset,
                    ),
                    viewPadding: media.viewPadding.copyWith(
                      top: media.viewPadding.top + inset,
                    ),
                  ),
                  child: KapyCallInset(
                    system: media.padding.top,
                    extra: inset,
                    child: child!,
                  ),
                ),
                if (_pill case final pill?)
                  Positioned(
                    top: media.padding.top,
                    left: media.padding.left + KapyCallInset.margin,
                    right: media.padding.right + KapyCallInset.margin,
                    child: IgnorePointer(
                      ignoring: !show,
                      child: ClipRect(
                        clipBehavior: value == 1 ? Clip.none : Clip.hardEdge,
                        child: Align(
                          heightFactor: value,
                          alignment: Alignment.bottomCenter,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: KapyCallInset.gap,
                            ),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                maxWidth: KapyCallInset.maxWidth,
                              ),
                              child: pill,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}
