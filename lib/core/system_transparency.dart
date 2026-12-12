import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Whether iOS's Reduce Transparency is on, which Flutter does not report.
///
/// The platform answers on this channel and calls back each time the
/// setting changes, so glass turns solid while the app is open. Everywhere
/// else nothing answers, and this stays false.
class SystemTransparency extends ValueNotifier<bool> {
  SystemTransparency() : super(false);

  static const MethodChannel channel = MethodChannel('kapynotes/transparency');

  bool _disposed = false;

  /// Reads the setting once and listens for every change after that.
  Future<void> start() async {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'changed' && !_disposed) {
        value = call.arguments == true;
      }
    });
    try {
      final reduced = await channel.invokeMethod<bool>('reduceTransparency');
      if (!_disposed) value = reduced ?? false;
    } catch (_) {
      // No handler on this platform, or none behind a test: nothing reduced.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    channel.setMethodCallHandler(null);
    super.dispose();
  }

  /// Whether Reduce Transparency is on for what is under [context]; false
  /// with no [SystemTransparencyScope] above it.
  static bool reducedOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<SystemTransparencyScope>()
          ?.notifier
          ?.value ??
      false;
}

/// Hands [SystemTransparency] down, rebuilding what reads it on each change.
class SystemTransparencyScope extends InheritedNotifier<SystemTransparency> {
  const SystemTransparencyScope({
    super.key,
    required SystemTransparency super.notifier,
    required super.child,
  });
}
