import 'dart:async';
import 'dart:developer' show Timeline;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';

/// The smallest useful mobile first frame: a focused, editable note surface,
/// or, with [typing] off, as for a share that opens Kapy AI, only its page.
///
/// It intentionally has no storage, calculator, assets, custom fonts, routes,
/// or Material theme on its critical path. The root app replaces it after
/// saved notes finish hydrating and carries its text into a normal note.
class InstantCaptureApp extends StatefulWidget {
  const InstantCaptureApp({
    super.key,
    required this.controller,
    this.typing = true,
  });

  static const editorKey = ValueKey('instant-capture-editor');

  final TextEditingController controller;

  /// Whether the surface takes typing: with it off there is no field, no
  /// caret and no keyboard.
  final bool typing;

  @override
  State<InstantCaptureApp> createState() => _InstantCaptureAppState();
}

class _InstantCaptureAppState extends State<InstantCaptureApp>
    with WidgetsBindingObserver {
  static const _retryInterval = Duration(milliseconds: 150);
  static const _maxKeyboardRetries = 10;

  final FocusNode _focusNode = FocusNode(debugLabel: 'instant-capture');
  Timer? _keyboardRetryTimer;

  @override
  void initState() {
    super.initState();
    if (!widget.typing) return;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Timeline.instantSync('KapyNotes.readyToType');
      _focusAndShowKeyboard();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusAndShowKeyboard();
      });
    }
  }

  void _focusAndShowKeyboard() {
    _focusNode.requestFocus();
    _keyboardRetryTimer?.cancel();
    if (!AppPlatform.isMobile && !AppPlatform.isFlutterTest) return;

    _showKeyboard();
    _keyboardRetryTimer = Timer.periodic(_retryInterval, (timer) {
      if (!mounted ||
          !_focusNode.hasFocus ||
          MediaQuery.viewInsetsOf(context).bottom > 0 ||
          timer.tick >= _maxKeyboardRetries) {
        timer.cancel();
        return;
      }
      _showKeyboard();
    });
  }

  void _showKeyboard() =>
      unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.show'));

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _keyboardRetryTimer?.cancel();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      color: KapyTheme.lightPalette.editorBackground,
      debugShowCheckedModeBanner: false,
      builder: (context, _) => widget.typing
          ? _CaptureSurface(
              controller: widget.controller,
              focusNode: _focusNode,
            )
          : const _SharePage(),
    );
  }
}

class _CaptureSurface extends StatelessWidget {
  const _CaptureSurface({required this.controller, required this.focusNode});

  final TextEditingController controller;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final brightness = MediaQuery.platformBrightnessOf(context);
    final palette = brightness == Brightness.dark
        ? KapyTheme.darkPalette
        : KapyTheme.lightPalette;

    return ColoredBox(
      color: palette.editorBackground,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
          child: Semantics(
            label: 'Quick note',
            textField: true,
            child: EditableText(
              key: InstantCaptureApp.editorKey,
              controller: controller,
              focusNode: focusNode,
              autofocus: true,
              expands: true,
              maxLines: null,
              minLines: null,
              style: TextStyle(
                color: palette.textPrimary,
                fontSize: 16,
                height: 1.55,
                fontWeight: FontWeight.w300,
                fontFamilyFallback: AppFonts.uiFallback,
              ),
              cursorColor: palette.accent,
              backgroundCursorColor: palette.editorBackground,
              selectionColor: palette.selection,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              keyboardAppearance: brightness,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.none,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              scrollPadding: const EdgeInsets.all(40),
            ),
          ),
        ),
      ),
    );
  }
}

/// Kapy AI's page, plain, while a share starts the app: what follows is
/// Kapy AI over the same colour.
class _SharePage extends StatelessWidget {
  const _SharePage();

  @override
  Widget build(BuildContext context) {
    final palette = MediaQuery.platformBrightnessOf(context) == Brightness.dark
        ? KapyTheme.darkPalette
        : KapyTheme.lightPalette;
    return ColoredBox(color: palette.sidebarBackground);
  }
}
