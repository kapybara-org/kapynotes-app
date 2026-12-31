import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'floating_glass.dart';
import 'kapy_ai/kapy_ai_parts.dart' show kapyText;

/// Call Kapy over a day's entry nobody has written in yet, opened from the
/// day's question while a call is offered: writing takes no tap, calling
/// one. Above a phone's keyboard, at the foot of a computer's page.
class DayCallCapsule extends StatelessWidget {
  const DayCallCapsule({super.key, required this.onCall});

  final VoidCallback onCall;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: SizedBox(
        height: 44,
        child: FloatingGlass(
          key: const ValueKey('day-call-capsule'),
          role: GlassRole.bar,
          look: GlassLook.of(context),
          child: Material(
            type: MaterialType.transparency,
            child: Semantics(
              button: true,
              label: 'Call Kapy',
              excludeSemantics: true,
              onTap: onCall,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onCall,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      KapyIcon(
                        KapyIcons.callOutlined,
                        size: 16,
                        color: palette.textPrimary,
                      ),
                      Text(
                        'Call Kapy',
                        maxLines: 1,
                        style: kapyText(15, 20, palette.textPrimary),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
