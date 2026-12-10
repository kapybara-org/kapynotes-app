/// A clock that starts at noon on 19 Nov 2026 and runs on from there, for a
/// test that seeds today and later checks it: on the real clock the two can
/// fall either side of midnight.
DateTime Function() noonClock() {
  final watch = Stopwatch()..start();
  return () => DateTime(2026, 11, 19, 12).add(watch.elapsed);
}
