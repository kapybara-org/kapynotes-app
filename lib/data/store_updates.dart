import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/platform.dart';
import '../core/system_region.dart';
import 'local_store.dart';
import 'release_history.dart';

/// The newest Kapy Notes the App Store or Google Play offers this phone, as
/// the store itself answered.
@immutable
class StoreOffer {
  const StoreOffer({
    this.version = '',
    this.build,
    this.notes = '',
    this.released = '',
    this.staleDays,
  });

  /// The version the App Store sells, such as `1.35.4`. Empty from Google
  /// Play, which names a release only by its [build].
  final String version;

  /// The version code Google Play offers. Null from the App Store.
  final int? build;

  /// What the App Store says the version brought, for when the changelog has
  /// no entry for it yet. Google Play says nothing.
  final String notes;

  /// When the App Store released [version], as it wrote it.
  final String released;

  /// How many days Google Play had offered [build] to this phone when it
  /// answered. Null from the App Store, and when Play would not say.
  final int? staleDays;

  /// What the store calls the release: its build on Google Play, its version
  /// on the App Store.
  String get name => build?.toString() ?? version;

  /// An answer that names no release this app can read is no answer.
  static StoreOffer? fromJson(Object? decoded) {
    if (decoded is! Map) return null;
    final version = decoded['version'];
    final build = decoded['build'];
    final notes = decoded['notes'];
    final released = decoded['released'];
    final staleDays = decoded['staleDays'];
    final offer = StoreOffer(
      version: version is String ? version.trim() : '',
      build: build is int && build > 0 ? build : null,
      notes: notes is String ? notes : '',
      released: released is String ? released : '',
      staleDays: staleDays is int && staleDays >= 0 ? staleDays : null,
    );
    if (offer.build == null && compareVersions(offer.version, '0') == null) {
      return null;
    }
    return offer;
  }

  Map<String, Object?> toJson() => {
    if (version.isNotEmpty) 'version': version,
    'build': ?build,
    if (notes.isNotEmpty) 'notes': notes,
    if (released.isNotEmpty) 'released': released,
    'staleDays': ?staleDays,
  };
}

/// Orders two versions written like `1.35.4`, part by part as numbers, so
/// 1.35.10 comes after 1.35.9. Null when either is written any other way,
/// so that an answer nobody can read never counts as newer.
int? compareVersions(String a, String b) {
  final left = _versionParts(a);
  final right = _versionParts(b);
  if (left == null || right == null) return null;
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final diff = (i < left.length ? left[i] : 0).compareTo(
      i < right.length ? right[i] : 0,
    );
    if (diff != 0) return diff;
  }
  return 0;
}

final RegExp _versionPattern = RegExp(r'^\d{1,6}(\.\d{1,6}){0,3}$');

List<int>? _versionParts(String version) {
  final trimmed = version.trim();
  if (!_versionPattern.hasMatch(trimmed)) return null;
  return [for (final part in trimmed.split('.')) int.parse(part)];
}

/// Asks a store for the newest release it offers [installed], or null when
/// it would not say.
typedef StoreLookup = Future<StoreOffer?> Function(PackageInfo installed);

/// Whether the App Store or Google Play has a newer Kapy Notes than this
/// phone runs, and what each version brought.
///
/// A phone updates through its store, so only the store can say an update is
/// there. The changelog cannot: the site publishes a release before either
/// store has finished reviewing it, so the newest version it lists can be
/// days from reaching anyone. It only says what a version brought, once the
/// store has said that version is there.
///
/// Asking costs a request, so the store is asked as the app opens or comes
/// back, and when Settings opens, at most once a day whether or not it
/// answers, and the answer is kept.
/// Anything that goes wrong (no network, a timeout, an answer nobody can
/// read, a copy Google Play did not install) leaves the last answer standing
/// and adds nothing. A check that got no answer must never look like an
/// update, nor like "you have the latest version".
///
/// Home mentions an update only once it has been out for [noticeAfter], so
/// a phone that updates by itself never hears of it, and stays quiet for
/// [closedFor] once its notice is closed. Settings says so straight away.
class StoreUpdates extends ChangeNotifier {
  StoreUpdates(
    LocalStore store, {
    http.Client? client,
    StoreLookup? lookup,
    PackageInfo? packageInfo,
    Future<bool> Function(Uri listing)? launch,
  }) : _store = store,
       _client = client,
       _lookup = lookup,
       _packageInfo = packageInfo,
       _launch = launch ?? _launchListing,
       history = ReleaseHistory(store, client: client) {
    channel.setMethodCallHandler(_heard);
  }

  static const String _key = 'storeUpdate.v1';
  static const String _seenKey = 'storeUpdate.seen.v1';
  static const String _closedKey = 'storeUpdate.closed.v1';

  /// How long a release is out before Home mentions it. A phone that updates
  /// by itself has it by then.
  static const Duration noticeAfter = Duration(days: 3);

  /// How long Home keeps quiet once its notice is closed.
  static const Duration closedFor = Duration(days: 7);

  static const Duration staleAfter = Duration(hours: 24);
  static const Duration timeout = Duration(seconds: 8);

  static const String bundleId = 'com.kapybara.kapynotes';

  /// Kapy Notes on the App Store, whose page opens over the app.
  static const int appStoreId = 6807810082;

  /// Our listing, in the store's own app first, and on the web when that
  /// will not open.
  static final Uri appStoreApp = Uri.parse(
    'itms-apps://apps.apple.com/app/id6807810082',
  );
  static final Uri appStorePage = Uri.parse(
    'https://apps.apple.com/app/id6807810082',
  );
  static final Uri playApp = Uri.parse('market://details?id=$bundleId');
  static final Uri playPage = Uri.parse(
    'https://play.google.com/store/apps/details?id=$bundleId',
  );

  /// Our listing open where a review is written, in the App Store's app
  /// first, and on the web when that will not open.
  static final Uri appStoreReview = Uri.parse(
    'itms-apps://apps.apple.com/app/id6807810082?action=write-review',
  );
  static final Uri appStoreReviewPage = Uri.parse(
    'https://apps.apple.com/app/id6807810082?action=write-review',
  );

  /// The store on the phone: Google Play's answer and its update sheet,
  /// from the Play Core library behind it, and the App Store's page for
  /// Kapy Notes on an iPhone.
  static const MethodChannel channel = MethodChannel('kapynotes/store_update');

  /// What each release brought, from the changelog.
  final ReleaseHistory history;

  final LocalStore _store;
  final StoreLookup? _lookup;
  final Future<bool> Function(Uri listing) _launch;
  http.Client? _client;
  PackageInfo? _packageInfo;

  StoreOffer? _latest;

  /// When the store gave [_latest].
  DateTime? _answeredAt;

  /// When the store was last asked, whether or not it answered.
  DateTime? _askedAt;
  bool _cacheLoaded = false;
  bool _checking = false;
  bool _disposed = false;
  bool _downloaded = false;

  /// Google Play has downloaded the update, and a restart installs it.
  bool get downloaded => _downloaded;

  /// The version this phone runs, empty until it has been read.
  String get installedVersion => _packageInfo?.version.trim() ?? '';

  /// The running build's number, or empty before it has been read.
  String get installedBuild => _packageInfo?.buildNumber.trim() ?? '';

  /// The store's last answer, whatever it says.
  StoreOffer? get latest => _latest;

  /// The newer release the store offers, or null.
  ///
  /// Measured against what this phone runs on every read rather than stored:
  /// the answer is kept on disk, and outlives the update it found.
  StoreOffer? get update => (_order ?? 0) > 0 ? _latest : null;

  /// Whether the store said, within the last day, that it has nothing newer
  /// than this phone runs. An older answer may be out of date by now.
  bool get isLatest => (_order ?? 1) <= 0 && _withinADay(_answeredAt);

  /// How the store's answer stands against what this phone runs: above zero
  /// when it is newer. Null without an answer, or when the two can't be
  /// compared, which says neither that there is an update nor that there
  /// isn't.
  int? get _order {
    final offer = _latest;
    final installed = installedVersion;
    if (offer == null || installed.isEmpty) return null;
    final build = offer.build;
    if (build == null) return compareVersions(offer.version, installed);
    final installedBuild = int.tryParse(_packageInfo?.buildNumber.trim() ?? '');
    return installedBuild == null ? null : build.compareTo(installedBuild);
  }

  static bool _withinADay(DateTime? at) => _within(at, staleAfter);

  static bool _within(DateTime? at, Duration span) {
    if (at == null) return false;
    final now = clock.now();
    return !now.isBefore(at) && now.isBefore(at.add(span));
  }

  /// Whether Home shows its notice: an update Google Play has downloaded, or
  /// one the store has offered for [noticeAfter], unless the notice was
  /// closed in the last [closedFor].
  bool get noticeShown {
    if (_within(_time(_store.read<String>(_closedKey)), closedFor)) {
      return false;
    }
    if (_downloaded) return true;
    final out = _outFor;
    return out != null && out >= noticeAfter;
  }

  /// How long [update] has been out: since the App Store released it, or as
  /// long as Google Play has offered it to this phone. Null when the store
  /// did not say, which never counts as long enough.
  Duration? get _outFor {
    final offer = update;
    if (offer == null) return null;
    final now = clock.now();
    if (offer.build == null) {
      final released = DateTime.tryParse(offer.released);
      return released == null ? null : now.difference(released);
    }
    final days = offer.staleDays;
    final answeredAt = _answeredAt;
    if (days == null || answeredAt == null) return null;
    return Duration(days: days) + now.difference(answeredAt);
  }

  /// Home's notice closed, for [closedFor].
  void closeNotice() {
    if (_disposed) return;
    _store.putNow(_closedKey, clock.now().toIso8601String());
    notifyListeners();
  }

  /// Opens the update without leaving the app where the store allows it: the
  /// App Store's page for Kapy Notes over the app on an iPhone, and Google
  /// Play's own sheet on Android, which downloads it while the app stays in
  /// use. Where that can't run (a copy Play did not install, or the store
  /// erring), the store's page in its own app, or on the web. False when
  /// nothing opened.
  Future<bool> openUpdate() async {
    String? answer;
    try {
      answer = await channel.invokeMethod<String>(
        'open',
        AppPlatform.isIOS ? {'id': appStoreId} : null,
      );
    } catch (error) {
      debugPrint('KapyNotes: the store could not open in the app: $error');
    }
    switch (answer) {
      case 'downloaded':
        _setDownloaded(true);
        return true;
      // The App Store's page was closed, or Play's sheet was answered.
      case 'closed' || 'downloading' || 'declined':
        return true;
      case final String other:
        debugPrint('KapyNotes: the store did not open in the app: $other');
    }
    for (final listing
        in AppPlatform.isIOS
            ? [appStoreApp, appStorePage]
            : [playApp, playPage]) {
      try {
        if (await _launch(listing)) return true;
      } catch (_) {
        // On to the next way in.
      }
    }
    return false;
  }

  /// Opens our listing where a rating or review is written: straight at the
  /// App Store's review page on an iPhone, and Google Play's page, whose
  /// rating section is on it, on Android. False when nothing opened.
  ///
  /// Never the store's in-app request, which only a good moment makes:
  /// Google Play asks that no button calls it, since it may show nothing.
  Future<bool> openReviewPage() async {
    for (final listing
        in AppPlatform.isIOS
            ? [appStoreReview, appStoreReviewPage]
            : [playApp, playPage]) {
      try {
        if (await _launch(listing)) return true;
      } catch (_) {
        // On to the next way in.
      }
    }
    return false;
  }

  /// Installs the update Google Play downloaded, which restarts the app.
  /// False when Play would not.
  Future<bool> restart() async {
    try {
      await channel.invokeMethod<void>('restart');
      return true;
    } catch (error) {
      debugPrint('KapyNotes: Google Play could not install the update: $error');
      return false;
    }
  }

  static Future<bool> _launchListing(Uri listing) =>
      launchUrl(listing, mode: LaunchMode.externalApplication);

  /// Google Play, telling how the download it started is going.
  Future<void> _heard(MethodCall call) async {
    if (call.method == 'installState') {
      _setDownloaded(call.arguments == 'downloaded');
    }
  }

  void _setDownloaded(bool downloaded) {
    if (_disposed || downloaded == _downloaded) return;
    _downloaded = downloaded;
    notifyListeners();
  }

  /// Whether [update] waits for somebody who has not seen About & updates
  /// since it turned up.
  bool get updateUnseen {
    final offer = update;
    return offer != null && _store.read<String>(_seenKey) != offer.name;
  }

  /// About & updates has been seen with [update] on it.
  void markSeen() {
    final offer = update;
    if (_disposed || offer == null || !updateUnseen) return;
    _store.putNow(_seenKey, offer.name);
    notifyListeners();
  }

  /// The changelog's entry for [offer], once the changelog has it.
  ReleaseNote? noteFor(StoreOffer offer) {
    final build = offer.build;
    for (final release in history.releases) {
      if (build == null
          ? release.version == offer.version
          : release.build == build) {
        return release;
      }
    }
    return null;
  }

  /// The changelog's entry for the version this phone runs.
  ReleaseNote? get installedNote {
    final installed = installedVersion;
    for (final release in history.releases) {
      if (release.version == installed) return release;
    }
    return null;
  }

  /// Reads what this phone runs and the last answer, and asks the store again
  /// once it was last asked a day ago. Safe to call each time the app comes
  /// back or Settings opens: the store hears from this phone at most once a
  /// day, answer or not.
  Future<void> check() async {
    if (_disposed || _checking) return;
    _checking = true;
    try {
      // Settings asks as it opens, in the middle of a build, so what this
      // tells its listeners always waits for the build to end.
      await Future<void>.value();
      final installed = _packageInfo ??= await PackageInfo.fromPlatform();
      _loadCache();
      if (_withinADay(_askedAt)) return;
      // Counted as the request goes out, so that a store that never answers
      // this phone is not asked again on every visit.
      _askedAt = clock.now();
      _save();
      final offer = await (_lookup ?? _ask)(installed).timeout(timeout);
      if (_disposed || offer == null) return;
      _latest = offer;
      _answeredAt = clock.now();
      _save();
    } catch (error) {
      debugPrint('KapyNotes: could not ask the store about updates: $error');
    } finally {
      _checking = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Reads the changelog for About & updates: the entry for the release the
  /// store offers when there is one, and the daily read otherwise.
  Future<void> loadNotes() {
    final offer = update;
    final build = offer?.build;
    if (offer == null) return history.load();
    return build == null
        ? history.loadForVersion(offer.version)
        : history.loadForBuild(build);
  }

  /// Written as soon as it changes rather than after the store's usual pause:
  /// a phone that asked must still know it did if the app closes right away.
  void _save() => _store.putNow(_key, {
    'askedAt': ?_askedAt?.toIso8601String(),
    'answeredAt': ?_answeredAt?.toIso8601String(),
    'offer': ?_latest?.toJson(),
  });

  void _loadCache() {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    final cached = _store.read<Map<String, Object?>>(_key);
    if (cached == null) return;
    _askedAt = _time(cached['askedAt']);
    final offer = StoreOffer.fromJson(cached['offer']);
    final answeredAt = _time(cached['answeredAt']);
    if (offer == null || answeredAt == null) return;
    _latest = offer;
    _answeredAt = answeredAt;
  }

  static DateTime? _time(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;

  Future<StoreOffer?> _ask(PackageInfo installed) {
    if (AppPlatform.isIOS) return _askAppStore();
    if (AppPlatform.isAndroid) return _askPlay(installed);
    return Future.value();
  }

  /// The App Store's lookup for our bundle id, in the storefront the phone's
  /// Region names. StoreKit can name the storefront itself, but only by a
  /// three-letter code the lookup refuses, and every storefront sells the
  /// same build, so the country only decides whose copy of the notes comes
  /// back. The request carries the bundle id and that country, nothing else.
  Future<StoreOffer?> _askAppStore() async {
    final country = await SystemRegion.read();
    final client = _client ??= http.Client();
    final response = await client.get(
      Uri.https('itunes.apple.com', '/lookup', {
        'bundleId': bundleId,
        'country': ?country?.toLowerCase(),
      }),
    );
    if (response.statusCode != 200) return null;
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    final results = decoded is Map ? decoded['results'] : null;
    if (results is! List) return null;
    for (final result in results) {
      if (result is! Map || result['bundleId'] != bundleId) continue;
      // A version this phone's iOS can't run is one the App Store won't
      // offer it, and the lookup can't say which older one it would.
      final minimum = result['minimumOsVersion'];
      if (minimum is String &&
          (compareVersions(minimum, _systemVersion) ?? 0) > 0) {
        return null;
      }
      return StoreOffer.fromJson({
        'version': result['version'],
        'notes': result['releaseNotes'],
        'released': result['currentVersionReleaseDate'],
      });
    }
    return null;
  }

  /// The version of the system this runs on, such as `18.2`, or empty.
  static String get _systemVersion =>
      RegExp(
        r'\d+(\.\d+)*',
      ).firstMatch(Platform.operatingSystemVersion)?.group(0) ??
      '';

  /// Google Play's in-app update check. Play answers only for a copy it
  /// installed: a sideloaded or debug build, or a phone with no Play, gets
  /// nothing back. Nothing newer comes back as the build this phone runs.
  Future<StoreOffer?> _askPlay(PackageInfo installed) async {
    final answer = await channel.invokeMapMethod<String, Object?>('check');
    // A download that finished while the app was away waits for Restart.
    if (answer?['downloaded'] case final bool downloaded) {
      _setDownloaded(downloaded);
    }
    final code = answer?['versionCode'];
    final stale = answer?['staleDays'];
    final build = int.tryParse(installed.buildNumber.trim());
    return switch (answer?['available']) {
      true when code is int && code > 0 => StoreOffer(
        build: code,
        staleDays: stale is int && stale >= 0 ? stale : null,
      ),
      false when build != null && build > 0 => StoreOffer(build: build),
      _ => null,
    };
  }

  @override
  void dispose() {
    _disposed = true;
    channel.setMethodCallHandler(null);
    history.dispose();
    _client?.close();
    super.dispose();
  }
}
