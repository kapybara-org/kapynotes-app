/// Whether this build carries talking with Kapy and talk time at all.
///
/// On by default, so tests, goldens and the computers have them. A phone's
/// store build sets `KAPYNOTES_TALK=false` (packaging/release.sh): App Review
/// bars features that are there but switched off (2.3.1), and talking is off
/// on the server until it goes on for everyone. Then nothing of it shows,
/// whatever the server says: no Talk, no talk time in Settings or on the Pro
/// page, nothing to buy. A TestFlight build can turn it back on.
///
/// Not const, so a test can take it out as a store build does.
bool talkInBuild = const bool.fromEnvironment(
  'KAPYNOTES_TALK',
  defaultValue: true,
);
