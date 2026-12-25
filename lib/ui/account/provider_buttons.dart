import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../sync/auth_api.dart' show SignInProvider;

/// Google's or Apple's own mark, the one place the app shows a mark that
/// isn't a Hugeicon: both providers' button rules require theirs.
/// assets/sign_in/SOURCES.md says where each came from.
class ProviderMark extends StatelessWidget {
  const ProviderMark(
    this.provider, {
    super.key,
    required this.size,
    this.color,
  });

  final SignInProvider provider;

  /// Google's "G" is drawn [size] square. Apple's logo file is [size] tall,
  /// with Apple's own padding around the logo in it.
  final double size;

  /// Apple's logo in white or black; Google's "G" keeps its own colours.
  final Color? color;

  static const String googleAsset = 'assets/sign_in/google_g.svg';
  static const String appleAsset = 'assets/sign_in/apple_logo.svg';

  /// Apple's logo file is 31 by 44.
  static const double appleAspect = 31 / 44;

  @override
  Widget build(BuildContext context) => switch (provider) {
    SignInProvider.google => SvgPicture.asset(
      googleAsset,
      width: size,
      height: size,
      excludeFromSemantics: true,
    ),
    SignInProvider.apple => SvgPicture.asset(
      appleAsset,
      width: size * appleAspect,
      height: size,
      excludeFromSemantics: true,
      colorFilter: ColorFilter.mode(
        color ?? context.palette.textPrimary,
        BlendMode.srcIn,
      ),
    ),
  };
}

/// One full-width way in: its mark in a slot at the left, the same slot on
/// every button so the marks line up, and its words centred across the
/// whole button so they line up too. While [waiting], a spinner takes the
/// mark's place.
class SignInWayButton extends StatelessWidget {
  const SignInWayButton({
    super.key,
    required this.label,
    required this.mark,
    required this.fill,
    required this.words,
    required this.onPressed,
    required this.phone,
    this.edge,
    this.waiting = false,
  });

  final String label;

  /// Drawn centred in the mark's slot, and free to spill out of it, as
  /// Apple's logo file does with its padding.
  final Widget mark;
  final Color fill;
  final Color words;
  final Color? edge;
  final VoidCallback? onPressed;
  final bool phone;
  final bool waiting;

  /// Apple's proportions for its button: the title 43% of the height.
  static double heightFor({required bool phone}) => phone ? 44 : 33;

  /// On a phone the press reaches into the gap around the button, so a
  /// finger has 48 points to land on.
  static const double phoneTouch = 48;

  /// The space between two ways in, less what their touch areas take.
  static double gapFor({required bool phone}) =>
      phone ? 10 - (phoneTouch - heightFor(phone: true)) : 8;

  /// The left inset and the mark's slot.
  static ({double inset, double slot}) metricsFor({required bool phone}) =>
      phone ? (inset: 16, slot: 24) : (inset: 12, slot: 18);

  @override
  Widget build(BuildContext context) {
    final height = heightFor(phone: phone);
    final (:inset, :slot) = metricsFor(phone: phone);
    // Waiting, the button stays at full strength while the others dim.
    final dimmed = onPressed == null && !waiting;
    final spinner = SizedBox.square(
      dimension: phone ? 18 : 14,
      child: CircularProgressIndicator(strokeWidth: 2, color: words),
    );
    final button = Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: height),
        child: Material(
          color: fill,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(phone ? 14 : AppRadii.control),
            side: edge == null ? BorderSide.none : BorderSide(color: edge!),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Opacity(
              opacity: dimmed ? 0.5 : 1,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: inset, vertical: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: slot,
                      height: slot,
                      child: OverflowBox(
                        maxWidth: height,
                        maxHeight: height,
                        child: waiting ? spinner : mark,
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: phone ? 8 : 6,
                        ),
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          maxLines: phone ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: chromeStyle(
                            size: phone ? 19 : 14,
                            line: phone ? 24 : 20,
                            weight: AppWeight.medium,
                            color: words,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: slot),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (!phone) return button;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: (phoneTouch - height) / 2),
        child: button,
      ),
    );
  }
}

/// "Continue with Apple" or "Continue with Google", in each company's own
/// colours: Apple solid black (white in dark mode, as Apple asks on dark
/// backgrounds), Google white with its thin outline in both, so in dark
/// mode the two are a white pair. Both the same size as every other way in.
class ProviderButton extends StatelessWidget {
  const ProviderButton({
    super.key,
    required this.provider,
    required this.onPressed,
    required this.phone,
    this.waiting = false,
  });

  final SignInProvider provider;
  final VoidCallback? onPressed;
  final bool phone;
  final bool waiting;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final height = SignInWayButton.heightFor(phone: phone);
    // Each company's own button colours, from their guidelines.
    final (Color fill, Color words, Color? edge) = switch (provider) {
      SignInProvider.apple when dark => (
        const Color(0xFFFFFFFF),
        const Color(0xFF000000),
        null,
      ),
      SignInProvider.apple => (
        const Color(0xFF000000),
        const Color(0xFFFFFFFF),
        null,
      ),
      SignInProvider.google => (
        const Color(0xFFFFFFFF),
        const Color(0xFF1F1F1F),
        const Color(0xFF747775),
      ),
    };
    return SignInWayButton(
      label: 'Continue with ${provider.label}',
      phone: phone,
      fill: fill,
      words: words,
      edge: edge,
      waiting: waiting,
      onPressed: onPressed,
      mark: switch (provider) {
        SignInProvider.google => ProviderMark(provider, size: phone ? 20 : 16),
        // Apple's file at the button's height, its padding around the logo.
        SignInProvider.apple => ProviderMark(
          provider,
          size: height,
          color: words,
        ),
      },
    );
  }
}

/// The ways in that [providers] names, one above the other at the same
/// size, each its own row's full width. While one is [waiting], the others
/// wait too.
class ProviderButtons extends StatelessWidget {
  const ProviderButtons({
    super.key,
    required this.providers,
    required this.onPressed,
    required this.phone,
    this.waiting,
  });

  final List<SignInProvider> providers;
  final void Function(SignInProvider provider)? onPressed;
  final bool phone;
  final SignInProvider? waiting;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: SignInWayButton.gapFor(phone: phone),
    children: [
      for (final provider in providers)
        ProviderButton(
          key: ValueKey('continue-with-${provider.name}'),
          provider: provider,
          phone: phone,
          waiting: waiting == provider,
          onPressed: onPressed == null || waiting != null
              ? null
              : () => onPressed!(provider),
        ),
    ],
  );
}

/// The quiet line between Google and Apple and the email form: "or".
class OrDivider extends StatelessWidget {
  const OrDivider({super.key, required this.phone});

  final bool phone;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final line = Expanded(child: Container(height: 0.5, color: p.separator));
    return Padding(
      padding: EdgeInsets.symmetric(vertical: phone ? 14 : 12),
      child: Row(
        children: [
          line,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              'or',
              style: chromeStyle(
                size: phone ? 14 : 12,
                line: 16,
                weight: AppWeight.regular,
                color: p.textTertiary,
              ),
            ),
          ),
          line,
        ],
      ),
    );
  }
}
