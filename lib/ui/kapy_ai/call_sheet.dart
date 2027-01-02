import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/talk/call_feedback.dart';
import '../../ai/talk/talk_hearing.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../editor/editor_context_menu.dart';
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
            child: _CallSurface(child: child),
          ),
        ),
      );
      return asSheet ? sheet : Center(child: sheet);
    },
  ),
);

class _CallSurface extends StatelessWidget {
  const _CallSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => FloatingGlass(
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
  );
}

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

Future<T?> _ratingDialog<T>(BuildContext context, WidgetBuilder builder) {
  final route = DialogRoute<T>(
    context: context,
    barrierColor: context.palette.scrim,
    builder: (context) => Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(),
      insetPadding: const EdgeInsets.all(24),
      constraints: const BoxConstraints(maxWidth: 340),
      child: _CallSurface(child: builder(context)),
    ),
  );
  unawaited(Navigator.of(context, rootNavigator: true).push(route));
  return route.completed;
}

Future<CallReport?> showCallFeedback(
  BuildContext context, {
  required CallFeedback feedback,
  required Future<bool> Function()? openReview,
}) async {
  StoreRatingScope.maybeOf(context)?.holdBack();
  // A computer has no store page, so five stars thanks the person and the
  // card closes. A phone still offers the store when a review is due.
  final open = AppPlatform.isMobile && feedback.offerReview ? openReview : null;
  final rating = _Rating(openReview: open, notNow: feedback.notNow);
  final report = AppPlatform.isMobile
      ? await _ratingDialog<CallReport>(context, (_) => rating)
      : await _show<CallReport>(context, rating);
  if (report?.stars != 5) return report;
  if (!context.mounted || open == null) return null;
  await _ratingDialog<void>(context, (context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Thank you.',
          textAlign: TextAlign.center,
          style: surfaceTitleStyle(p),
        ),
        const SizedBox(height: 8),
        Text(
          'Would you rate us on $_storeName?',
          textAlign: TextAlign.center,
          style: chromeStyle(
            size: 16,
            line: 22,
            weight: AppWeight.regular,
            color: p.textSecondary,
          ),
        ),
        const SizedBox(height: 20),
        _StoreButton(open: open, primary: true),
        const SizedBox(height: 4),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: p.textSecondary),
          onPressed: () {
            feedback.notNow();
            Navigator.pop(context);
          },
          child: const Text('Not now'),
        ),
      ],
    );
  });
  return null;
}

String get _storeName => AppPlatform.isIOS ? 'the App Store' : 'Google Play';

class _StoreButton extends StatefulWidget {
  const _StoreButton({required this.open, this.primary = false});

  final Future<bool> Function() open;
  final bool primary;

  @override
  State<_StoreButton> createState() => _StoreButtonState();
}

class _StoreButtonState extends State<_StoreButton> {
  bool _failed = false;

  Future<void> _open() async {
    final opened = await widget.open();
    if (!mounted) return;
    if (opened && widget.primary && ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context);
    } else {
      setState(() => _failed = !opened);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.primary)
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: p.accentFill,
              foregroundColor: p.onAccent,
              minimumSize: const Size(0, 52),
              shape: const StadiumBorder(),
              textStyle: chromeStyle(
                size: 17,
                line: 23,
                weight: AppWeight.semibold,
                color: p.onAccent,
              ),
            ),
            icon: KapyIcon(
              AppPlatform.isIOS ? KapyIcons.appStore : KapyIcons.playStore,
              size: 28,
              color: p.onAccent,
            ),
            label: const Text('Rate Kapy Notes', textAlign: TextAlign.center),
            onPressed: _open,
          )
        else
          TextButton(
            style: TextButton.styleFrom(foregroundColor: p.textPrimary),
            onPressed: _open,
            child: Text(
              'Rate Kapy Notes on $_storeName',
              textAlign: TextAlign.center,
            ),
          ),
        if (_failed)
          Semantics(
            liveRegion: true,
            child: Text(
              'Could not open $_storeName',
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}

const _computerThanks = Duration(milliseconds: 900);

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
  Timer? _thanks;

  @override
  void dispose() {
    _thanks?.cancel();
    _comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final report = _stars > 0 && _stars < 5;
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
                      if (n == 5 && open != null) {
                        Navigator.pop<CallReport>(context, (
                          stars: 5,
                          problems: {},
                          comment: '',
                        ));
                        return;
                      }
                      _thanks?.cancel();
                      setState(() => _stars = n);
                      if (n == 5 && !AppPlatform.isMobile) {
                        _thanks = Timer(_computerThanks, () {
                          if (!mounted ||
                              ModalRoute.isCurrentOf(context) != true) {
                            return;
                          }
                          Navigator.pop(context);
                        });
                      }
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
              button: true,
              child: InkWell(
                key: ValueKey('call-problem-${problem.name}'),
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
            contextMenuBuilder: kapyTextFieldMenu,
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
            key: const ValueKey('call-send'),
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
        if (open != null) _StoreButton(open: open),
        if (!(_stars == 5 && !AppPlatform.isMobile))
          TextButton(
            key: const ValueKey('call-dismiss'),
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
