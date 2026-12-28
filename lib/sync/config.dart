/// Where the app talks to.
///
/// Overridable at build time so a development build can point at a local
/// server without editing source that would then be easy to commit by
/// accident: `flutter run --dart-define=KAPYNOTES_API=http://localhost:3000/`.
const String kApiBaseUrl = String.fromEnvironment(
  'KAPYNOTES_API',
  defaultValue: 'https://api.kapynotes.com/',
);

/// Whether this build has a server to sync with. False disables the account
/// UI entirely rather than showing controls that cannot work.
const bool kSyncEnabled = bool.fromEnvironment(
  'KAPYNOTES_SYNC',
  defaultValue: true,
);

/// Where an invitation link sends people.
///
/// Its own constant rather than derived from [kApiBaseUrl]: the page that
/// explains an invitation is on the marketing site, which is a different
/// origin and a different deploy. A build pointed at a local API still wants
/// real links unless it is told otherwise.
const String kSiteBaseUrl = String.fromEnvironment(
  'KAPYNOTES_SITE',
  defaultValue: 'https://kapynotes.com/',
);

/// RevenueCat's public key for the App Store app, on an iPhone, an iPad and
/// the Mac App Store's copy alike.
///
/// Public by design — it can start a purchase, never grant or read one — so it
/// sits in source beside the API's address rather than in a build secret that
/// a release could be cut without. Empty means this build sells nothing, and
/// the Pro row does not appear.
const String kRevenueCatAppleKey = String.fromEnvironment(
  'KAPYNOTES_RC_APPLE_KEY',
  defaultValue: 'appl_rfjTUTTpCTPXctKuWahOkemLwpU',
);

/// The same, for the Play app. Empty until the Play products exist, which is
/// what keeps the Android build from offering something it cannot sell.
const String kRevenueCatGoogleKey = String.fromEnvironment(
  'KAPYNOTES_RC_GOOGLE_KEY',
  defaultValue: 'goog_sXpjJnAAcxGCgWLNipIjhfGQNfd',
);
