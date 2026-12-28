import 'package:material_ui/material_ui.dart';

import '../core/haptics.dart';
import 'editor_panes.dart' show NoteDragFeedback;

/// A note a phone carries, held and then moved, towards ☰ and a notebook
/// (KAP-1004): its id and title, and where the finger is.
typedef NoteLiftState = ({String noteId, String title, Offset at});

/// The note a hold lifted on a phone, as its card follows the finger. ☰
/// springs the sidebar open under it, and the sidebar's notebooks take it.
abstract final class NoteLift {
  /// The note carried, if one is, and where.
  static final ValueNotifier<NoteLiftState?> carrying = ValueNotifier(null);

  static final _drops = <bool Function(NoteLiftState)>[];
  static OverlayEntry? _card;

  /// Lifts [noteId] at [at], its card over everything in [context]'s
  /// window.
  static void start(
    BuildContext context, {
    required String noteId,
    required String title,
    required Offset at,
  }) {
    cancel();
    carrying.value = (noteId: noteId, title: title, at: at);
    final card = OverlayEntry(
      builder: (_) => ValueListenableBuilder(
        valueListenable: carrying,
        builder: (context, lift, child) => lift == null
            ? const SizedBox.shrink()
            : Positioned(
                left: lift.at.dx - 24,
                top: lift.at.dy - 58,
                child: IgnorePointer(
                  child: Transform.rotate(
                    angle: -0.035,
                    child: NoteDragFeedback(
                      key: const ValueKey('note-lift-card'),
                      title: lift.title,
                    ),
                  ),
                ),
              ),
      ),
    );
    _card = card;
    Overlay.of(context, rootOverlay: true).insert(card);
  }

  /// The finger moved to [at].
  static void move(Offset at) {
    final lift = carrying.value;
    if (lift == null) return;
    carrying.value = (noteId: lift.noteId, title: lift.title, at: at);
  }

  /// The finger let go: the last place to take it, the topmost, does.
  static void drop() {
    final lift = carrying.value;
    cancel();
    if (lift == null) return;
    for (final take in _drops.reversed.toList()) {
      if (take(lift)) return Haptics.dropped();
    }
  }

  /// Puts the note down where it came from.
  static void cancel() {
    _card?.remove();
    _card?.dispose();
    _card = null;
    carrying.value = null;
  }

  /// [take] is offered every note let go, and says whether it took it.
  static void addDrop(bool Function(NoteLiftState) take) => _drops.add(take);

  static void removeDrop(bool Function(NoteLiftState) take) =>
      _drops.remove(take);
}
