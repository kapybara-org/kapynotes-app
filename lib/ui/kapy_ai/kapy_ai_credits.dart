import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/phone_keyboard.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../checklist_pie.dart';
import 'kapy_ai_parts.dart';

/// What is left of Kapy AI Cloud's credits for the month, as a 14 px clock
/// face filling with the share that is left. It turns clay for the last
/// tenth and is an empty ring at none.
///
/// Hovering it, or a tap where there is no pointer, opens a small card with
/// the count in words, when the credits renew (only when the server said) and
/// the way to the plan.
class KapyAiCredits extends StatefulWidget {
  const KapyAiCredits({
    super.key,
    required this.remaining,
    required this.limit,
    this.resetsAt,
    this.onPlan,
  });

  final int remaining;
  final int limit;
  final DateTime? resetsAt;

  /// Opens the plan. Without one the card has no link.
  final VoidCallback? onPlan;

  @override
  State<KapyAiCredits> createState() => _KapyAiCreditsState();
}

class _KapyAiCreditsState extends State<KapyAiCredits> {
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  bool _overRing = false;
  bool _overCard = false;
  bool _pinned = false;
  Timer? _hide;

  bool get _low => widget.remaining * 10 <= widget.limit;

  String get _words => widget.remaining > 0
      ? '${widget.remaining} of ${widget.limit} credits left this month'
      : 'No credits left this month';

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _update() {
    _hide?.cancel();
    if (_overRing || _overCard || _pinned) {
      if (!_portal.isShowing) _portal.show();
      return;
    }
    _hide = Timer(const Duration(milliseconds: 150), () {
      if (mounted && _portal.isShowing) _portal.hide();
    });
  }

  void _close() {
    _pinned = false;
    _overRing = false;
    _overCard = false;
    _hide?.cancel();
    if (_portal.isShowing) _portal.hide();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) => Stack(
        children: [
          if (_pinned)
            Positioned.fill(
              child: KeepsKeyboard(
                child: GestureDetector(
                  key: const ValueKey('kapy-ai-credits-barrier'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _close,
                ),
              ),
            ),
          CompositedTransformFollower(
            link: _link,
            targetAnchor: Alignment.topRight,
            followerAnchor: Alignment.bottomRight,
            offset: const Offset(0, -6),
            child: Align(
              alignment: Alignment.bottomRight,
              child: MouseRegion(
                onEnter: (_) {
                  _overCard = true;
                  _update();
                },
                onExit: (_) {
                  _overCard = false;
                  _update();
                },
                child: _card(context),
              ),
            ),
          ),
        ],
      ),
      child: CompositedTransformTarget(
        link: _link,
        child: MouseRegion(
          onEnter: (_) {
            _overRing = true;
            _update();
          },
          onExit: (_) {
            _overRing = false;
            _update();
          },
          child: Semantics(
            button: true,
            label: _words,
            child: GestureDetector(
              key: const ValueKey('kapy-ai-credits-ring'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                _pinned = !_pinned;
                _update();
              },
              child: SizedBox.square(
                dimension: 28,
                child: Center(
                  child: ExcludeSemantics(
                    child: ClockPie(
                      share: widget.limit <= 0
                          ? 0
                          : (widget.remaining / widget.limit).clamp(0, 1),
                      fill: _low && widget.remaining > 0
                          ? palette.clay
                          : palette.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(BuildContext context) {
    final palette = context.palette;
    final resetsAt = widget.resetsAt;
    final onPlan = widget.onPlan;
    return KeepsKeyboard(
      child: Container(
        key: const ValueKey('kapy-ai-credits-card'),
        constraints: const BoxConstraints(maxWidth: 260),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: palette.menuBackground,
          border: Border.fromBorderSide(palette.menuEdge),
          borderRadius: BorderRadius.circular(AppRadii.surface),
          boxShadow: AppPlatform.hasPointer
              ? palette.menuShadow
              : [
                  BoxShadow(
                    color: palette.shadowAt(0x80),
                    offset: const Offset(0, 16),
                    blurRadius: 32,
                    spreadRadius: -16,
                  ),
                ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _words,
              style: TextRole.body.inColor(palette.textPrimary, touch: false),
            ),
            if (resetsAt != null)
              Text(
                'Renews ${resetsAt.day} '
                '${kapyMonths[resetsAt.month - 1].substring(0, 3)}',
                style: TextRole.meta.inColor(
                  palette.textTertiary,
                  touch: false,
                ),
              ),
            if (onPlan != null)
              InkWell(
                key: const ValueKey('kapy-ai-credits-plan'),
                borderRadius: BorderRadius.circular(AppRadii.control),
                onTap: () {
                  _close();
                  onPlan();
                },
                child: Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 2),
                  child: Text(
                    'See your plan',
                    style: TextRole.secondary.inColor(
                      palette.accentText,
                      touch: false,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
