import 'dart:async';

import 'package:flutter/scheduler.dart';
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
  _Drawn? _drawn;
  bool _waiting = false;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(KapyCallLayer old) {
    super.didUpdateWidget(old);
    if (old.ai == widget.ai && old.navigation == widget.navigation) return;
    old.ai.removeListener(_onNotice);
    old.navigation.removeListener(_onNotice);
    _follow();
  }

  void _follow() {
    widget.ai.addListener(_onNotice);
    widget.navigation.addListener(_onNotice);
  }

  @override
  void dispose() {
    widget.ai.removeListener(_onNotice);
    widget.navigation.removeListener(_onNotice);
    super.dispose();
  }

  _Drawn _now() {
    final navigation = widget.navigation;
    final talk = widget.ai.talk;
    final show = talk != null && widget.ai.inCall && navigation.showsPill;
    return _Drawn(
      show,
      show ? talk : null,
      show ? navigation._show : null,
      show ? navigation._end : null,
    );
  }

  void _onNotice() {
    if (_now() == _drawn) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    final building =
        phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks;
    if (building) {
      if (_waiting) return;
      _waiting = true;
      scheduleMicrotask(() {
        _waiting = false;
        if (!mounted || _now() == _drawn) return;
        setState(() {});
      });
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final drawn = _now();
    _drawn = drawn;
    final show = drawn.show;
    final talk = widget.ai.talk;
    if (show) {
      _pill = KapyCallStrip(
        key: ObjectKey(talk),
        talk: talk!,
        onShow: drawn.onShow!,
        onEnd: drawn.onEnd!,
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(end: show ? 1 : 0),
      duration: media.disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        child: widget.child,
      ),
      builder: (context, value, child) {
        if (value == 0 && !show) _pill = null;
        final inset = KapyCallInset.space * value;
        return Stack(
          fit: StackFit.expand,
          children: [
            MediaQuery(
              data: media.copyWith(
                padding: media.padding.copyWith(top: media.padding.top + inset),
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
  }
}

class _Drawn {
  const _Drawn(this.show, this.talk, this.onShow, this.onEnd);

  final bool show;
  final Object? talk;
  final VoidCallback? onShow;
  final VoidCallback? onEnd;

  @override
  bool operator ==(Object other) =>
      other is _Drawn &&
      show == other.show &&
      identical(talk, other.talk) &&
      identical(onShow, other.onShow) &&
      identical(onEnd, other.onEnd);

  @override
  int get hashCode => Object.hash(
    show,
    identityHashCode(talk),
    identityHashCode(onShow),
    identityHashCode(onEnd),
  );
}
