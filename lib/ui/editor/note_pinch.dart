import 'package:flutter/gestures.dart';

/// Two fingers on a note, from the moment the second one lands until either
/// lifts (KAP-1107).
///
/// It hears every finger that lands on the note and asks for none of them
/// while there is only one, so one finger does what it always did. The
/// second takes both at once: a tap, a press-and-hold or a swipe the first
/// was about to become never happens. A finger that already became something
/// is left to it, unless [mayTakeOver] says it is only scrolling the note.
class NotePinchRecognizer extends OneSequenceGestureRecognizer {
  NotePinchRecognizer({
    required this.mayTakeOver,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    super.debugOwner,
  }) : super(supportedDevices: const {PointerDeviceKind.touch});

  final bool Function() mayTakeOver;

  /// The point between the fingers, and how far apart they are.
  final void Function(Offset between, double apart) onStart;
  final void Function(Offset between, double apart) onUpdate;

  /// How fast the point between the fingers was going as one lifted.
  final void Function(Velocity velocity) onEnd;

  final Map<int, Offset> _fingers = {};
  final Set<int> _lost = {};
  (int, int)? _pair;
  VelocityTracker? _tracker;

  /// Whether two fingers have the note.
  bool get active => _pair != null;

  Offset get _between => (_fingers[_pair!.$1]! + _fingers[_pair!.$2]!) / 2;
  double get _apart => (_fingers[_pair!.$1]! - _fingers[_pair!.$2]!).distance;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    final others = _fingers.keys.toList();
    _fingers[event.pointer] = event.position;
    if (active) {
      resolvePointer(event.pointer, GestureDisposition.accepted);
      return;
    }
    if (others.length != 1) return;
    if (_lost.contains(others.single) && !mayTakeOver()) return;
    _pair = (others.single, event.pointer);
    _tracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, _between);
    resolve(GestureDisposition.accepted);
    onStart(_between, _apart);
  }

  @override
  void handleEvent(PointerEvent event) {
    final pointer = event.pointer;
    if (!_fingers.containsKey(pointer)) return;
    final pair = _pair;
    final paired = pair != null && (pair.$1 == pointer || pair.$2 == pointer);
    if (event is PointerMoveEvent) {
      _fingers[pointer] = event.position;
      if (paired) {
        _tracker!.addPosition(event.timeStamp, _between);
        onUpdate(_between, _apart);
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _fingers.remove(pointer);
      _lost.remove(pointer);
      if (paired) {
        final velocity = event is PointerUpEvent
            ? _tracker!.getVelocity()
            : Velocity.zero;
        _pair = null;
        _tracker = null;
        onEnd(velocity);
      } else {
        resolvePointer(pointer, GestureDisposition.rejected);
      }
      stopTrackingPointer(pointer);
    }
  }

  @override
  void rejectGesture(int pointer) {
    if (_fingers.containsKey(pointer)) _lost.add(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void dispose() {
    _pair = null;
    _fingers.clear();
    super.dispose();
  }

  @override
  String get debugDescription => 'note pinch';
}
