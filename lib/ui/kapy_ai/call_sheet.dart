import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/talk/call_feedback.dart';
import '../../ai/talk/talk_hearing.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../floating_glass.dart';
import '../store_rating_scope.dart';
import '../touch_sheet.dart';

Future<T?> _show<T>(BuildContext context, Widget child) => showSheetOrDialog<T>(
  context,
  builder: (asSheet) => Builder(
    builder: (context) {
      final sheet = Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          minimum: const EdgeInsets.all(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: FloatingGlass(
              role: GlassRole.thick,
              look: GlassLook.of(context),
              radius: 28,
              child: Material(
                type: MaterialType.transparency,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      );
      return asSheet ? sheet : Center(child: sheet);
    },
  ),
);

Future<TalkSensitivity?> pickCallSensitivity(
  BuildContext context,
  TalkSensitivity current,
) => _show<TalkSensitivity>(
  context,
  Builder(
    builder: (context) {
      final p = context.palette;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Mic sensitivity',
            style: surfaceTitleStyle(p),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          for (final choice in TalkSensitivity.values)
            Semantics(
              selected: choice == current,
              button: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadii.control),
                onTap: () => Navigator.pop(context, choice),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              choice.label,
                              style: chromeStyle(
                                size: 17,
                                line: 23,
                                weight: AppWeight.medium,
                                color: p.textPrimary,
                              ),
                            ),
                            Text(
                              switch (choice) {
                                TalkSensitivity.low =>
                                  'For noisy places. Speak close to the mic.',
                                TalkSensitivity.normal =>
                                  'Hear a quiet voice close by, with less background noise.',
                                TalkSensitivity.high =>
                                  'Hear softer voices from farther away.',
                              },
                              style: chromeStyle(
                                size: 14,
                                line: 20,
                                weight: AppWeight.regular,
                                color: p.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 24,
                        child: choice == current
                            ? KapyIcon(
                                KapyIcons.checkRounded,
                                color: p.textPrimary,
                              )
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: p.textSecondary),
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      );
    },
  ),
);

Future<CallReport?> showCallFeedback(
  BuildContext context, {
  required CallFeedback feedback,
  required Future<bool> Function()? openReview,
}) {
  StoreRatingScope.maybeOf(context)?.holdBack();
  return _show<CallReport>(
    context,
    _Rating(
      openReview: feedback.offerReview ? openReview : null,
      notNow: feedback.notNow,
    ),
  );
}

class _Rating extends StatefulWidget {
  const _Rating({required this.openReview, required this.notNow});
  final Future<bool> Function()? openReview;
  final VoidCallback notNow;

  @override
  State<_Rating> createState() => _RatingState();
}

class _RatingState extends State<_Rating> {
  int _stars = 0;
  final _problems = <CallProblem>{};
  final _comment = TextEditingController();

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final report = _stars > 0 && _stars < 5;
    final store = AppPlatform.isIOS ? 'the App Store' : 'Google Play';
    final open = widget.openReview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'How was your call?',
          style: surfaceTitleStyle(p),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var n = 1; n <= 5; n++)
              Flexible(
                child: Semantics(
                  label: n == 1 ? '1 star' : '$n stars',
                  selected: n == _stars,
                  button: true,
                  child: InkResponse(
                    key: ValueKey('call-star-$n'),
                    onTap: () {
                      FocusScope.of(context).unfocus();
                      setState(() => _stars = n);
                    },
                    child: SizedBox.square(
                      dimension: 52,
                      child: Center(
                        child: KapyIcon(
                          n <= _stars ? KapyIcons.starFilled : KapyIcons.star,
                          color: n <= _stars ? p.textPrimary : p.textTertiary,
                          size: 34,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (report) ...[
          const SizedBox(height: 12),
          Text(
            'What went wrong?',
            style: chromeStyle(
              size: 16,
              line: 24,
              weight: AppWeight.semibold,
              color: p.textHeading,
            ),
          ),
          const SizedBox(height: 4),
          for (final problem in CallProblem.values)
            Semantics(
              checked: _problems.contains(problem),
              child: InkWell(
                onTap: () => setState(() {
                  if (!_problems.add(problem)) _problems.remove(problem);
                }),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Row(
                    children: [
                      KapyIcon(
                        _problems.contains(problem)
                            ? KapyIcons.checkCircleRounded
                            : KapyIcons.circleOutlined,
                        size: 22,
                        color: _problems.contains(problem)
                            ? p.textPrimary
                            : p.textTertiary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          problem.label,
                          style: chromeStyle(
                            size: 16,
                            line: 22,
                            weight: AppWeight.regular,
                            color: p.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: _comment,
            minLines: 2,
            maxLines: 4,
            inputFormatters: [
              TextInputFormatter.withFunction(
                (old, value) => value.text.length <= 1000 ? value : old,
              ),
            ],
            decoration: InputDecoration(
              hintText: 'Anything else? (optional)',
              filled: true,
              fillColor: p.controlBackground,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: p.accentFill,
              foregroundColor: p.onAccent,
              minimumSize: const Size(0, 48),
              shape: const StadiumBorder(),
            ),
            onPressed: () => Navigator.pop(context, (
              stars: _stars,
              problems: _problems,
              comment: _comment.text,
            )),
            child: const Text('Send feedback'),
          ),
        ],
        if (_stars == 5) ...[
          const SizedBox(height: 8),
          Text(
            'Thank you.',
            textAlign: TextAlign.center,
            style: chromeStyle(
              size: 16,
              line: 22,
              weight: AppWeight.regular,
              color: p.textSecondary,
            ),
          ),
        ],
        if (open != null)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: p.textPrimary),
            onPressed: () async {
              final opened = await open();
              if (!context.mounted) return;
              if (opened) {
                if (_stars == 5 && ModalRoute.isCurrentOf(context) == true) {
                  Navigator.pop(context);
                }
                return;
              }
              Toast.show(
                context,
                'Could not open $store',
                icon: KapyIcons.errorOutlined,
                isError: true,
              );
            },
            child: Text(
              'Rate Kapy Notes on $store',
              textAlign: TextAlign.center,
            ),
          ),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: p.textSecondary),
          onPressed: () {
            if (!report && open != null) widget.notNow();
            Navigator.pop(context);
          },
          child: Text(
            _stars == 5 && open == null
                ? 'Done'
                : report
                ? 'Cancel'
                : 'Not now',
          ),
        ),
      ],
    );
  }
}
