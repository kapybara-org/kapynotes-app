/// Whether this build lets a person change and delete calendar events.
///
/// Off by default, and no release build turns it on (packaging/release.sh
/// doesn't name it), so main keeps shipping a calendar that only reads until
/// Google allows the wider sign-in: sign-in asks only to read, the "only
/// reads" lines stay, and nothing about changing an event shows. Android's
/// WRITE_CALENDAR is in the debug manifest alone. A debug build turns it on
/// with `--dart-define=KAPYNOTES_CHANGE_EVENTS=true`.
///
/// Not const, so a test can turn it on, and the suite still covers the
/// build that ships.
bool changeEventsInBuild = const bool.fromEnvironment(
  'KAPYNOTES_CHANGE_EVENTS',
);
