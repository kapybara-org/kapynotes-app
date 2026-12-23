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

/// "Continue with Google" or "Continue with Apple", in each provider's own
/// colours: Google's "G" on white (dark in dark mode), and Apple's black
/// logo on white, outlined in light mode so the app's own colour stays the
/// one main action. The two are always the same size and weight, as Apple
/// asks that its button be no less prominent than any other.
class ProviderButton extends StatelessWidget {
  const ProviderButton({
    super.key,
    required this.provider,
    required this.onPressed,
    required this.phone,
  });

  final SignInProvider provider;
  final VoidCallback? onPressed;
  final bool phone;

  static double heightFor({required bool phone}) => phone ? 50 : 36;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final height = heightFor(phone: phone);
    // Each provider's own button colours, from their guidelines.
    final (Color fill, Color words, Color? edge) = switch (provider) {
      SignInProvider.google when dark => (
        const Color(0xFF131314),
        const Color(0xFFE3E3E3),
        const Color(0xFF8E918F),
      ),
      SignInProvider.google => (
        const Color(0xFFFFFFFF),
        const Color(0xFF1F1F1F),
        const Color(0xFF747775),
      ),
      SignInProvider.apple when dark => (
        const Color(0xFFFFFFFF),
        const Color(0xFF000000),
        null,
      ),
      SignInProvider.apple => (
        const Color(0xFFFFFFFF),
        const Color(0xFF000000),
        const Color(0xFF000000),
      ),
    };
    final label = 'Continue with ${provider.label}';
    final mark = switch (provider) {
      SignInProvider.google => Padding(
        padding: const EdgeInsets.only(right: 10),
        child: ProviderMark(provider, size: phone ? 20 : 18),
      ),
      // Apple's file is the button's height, its padding the gap.
      SignInProvider.apple => ProviderMark(
        provider,
        size: height,
        color: words,
      ),
    };
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: SizedBox(
        height: height,
        child: Material(
          color: fill,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(phone ? 14 : AppRadii.control),
            side: edge == null ? BorderSide.none : BorderSide(color: edge),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Opacity(
              opacity: onPressed == null ? 0.5 : 1,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  mark,
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: chromeStyle(
                        size: phone ? 16 : 14,
                        line: 20,
                        weight: AppWeight.medium,
                        color: words,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The ways in that [providers] names, one above the other at the same
/// size, each its own row's full width.
class ProviderButtons extends StatelessWidget {
  const ProviderButtons({
    super.key,
    required this.providers,
    required this.onPressed,
    required this.phone,
  });

  final List<SignInProvider> providers;
  final void Function(SignInProvider provider)? onPressed;
  final bool phone;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: phone ? 10 : 8,
    children: [
      for (final provider in providers)
        ProviderButton(
          key: ValueKey('continue-with-${provider.name}'),
          provider: provider,
          phone: phone,
          onPressed: onPressed == null ? null : () => onPressed!(provider),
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
