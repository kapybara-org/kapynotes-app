import '../sync/sealed_box.dart';
import 'page_document.dart';

/// One of the account's pages that is switched on, as `GET /pages` lists
/// it. Mirrors `PageSummary` in packages/contract/src/pages.ts.
class WirePage {
  const WirePage({
    required this.id,
    required this.spaceId,
    required this.noteId,
    required this.kind,
    required this.createdAt,
    required this.updatedAt,
    required this.ownerKey,
  });

  final String id;
  final String spaceId;
  final String noteId;
  final PageKind kind;
  final DateTime createdAt;

  /// When its document was last put; null before the first.
  final DateTime? updatedAt;

  /// `{pageId, noteId, K}` sealed under the account's master key; null from
  /// an account without sync, whose K stays on the device that made it.
  final SealedBox? ownerKey;

  static WirePage? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final spaceId = raw['spaceId'];
    final noteId = raw['noteId'];
    final kind = switch (raw['kind']) {
      'note' => PageKind.note,
      'meeting' => PageKind.meeting,
      _ => null,
    };
    final createdAt = DateTime.tryParse('${raw['createdAt']}');
    final updated = raw['updatedAt'];
    if (id is! String ||
        !pageIdPattern.hasMatch(id) ||
        spaceId is! String ||
        noteId is! String ||
        kind == null ||
        createdAt == null) {
      return null;
    }
    return WirePage(
      id: id,
      spaceId: spaceId,
      noteId: noteId,
      kind: kind,
      createdAt: createdAt,
      updatedAt: updated == null ? null : DateTime.tryParse('$updated'),
      ownerKey: raw['ownerKey'] == null
          ? null
          : SealedBox.fromJson(raw['ownerKey']),
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'spaceId': spaceId,
    'noteId': noteId,
    'kind': kind.name,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt?.toUtc().toIso8601String(),
    'ownerKey': ownerKey?.toJson(),
  };
}

/// `GET /pages/limits`: whether pages are on at all, whether making one
/// needs Pro here, and how much of each limit is left.
class WirePageLimits {
  const WirePageLimits({
    required this.on,
    required this.needsPro,
    required this.allowed,
    required this.live,
    required this.liveMax,
    required this.newToday,
    required this.newPerDay,
    required this.updatesToday,
    required this.updatesPerDay,
    required this.pictureBytes,
    required this.pictureBytesMax,
  });

  /// False while pages are switched off for everyone: Share then leaves the
  /// page out, and pages already out can still be switched off.
  final bool on;
  final bool needsPro;

  /// Whether this account may make pages now: on, not blocked, and Pro where
  /// Pro is needed.
  final bool allowed;
  final int live;
  final int liveMax;
  final int newToday;
  final int newPerDay;
  final int updatesToday;
  final int updatesPerDay;
  final int pictureBytes;
  final int pictureBytesMax;

  /// What an answer that can't be read counts as: pages off.
  static const off = WirePageLimits(
    on: false,
    needsPro: false,
    allowed: false,
    live: 0,
    liveMax: 0,
    newToday: 0,
    newPerDay: 0,
    updatesToday: 0,
    updatesPerDay: 0,
    pictureBytes: 0,
    pictureBytesMax: 0,
  );

  static WirePageLimits fromJson(Object? raw) {
    if (raw is! Map) return off;
    int count(String key) => switch (raw[key]) {
      final int value when value >= 0 => value,
      _ => 0,
    };
    final on = raw['on'] == true;
    return WirePageLimits(
      on: on,
      needsPro: raw['needsPro'] == true,
      allowed: on && raw['allowed'] == true,
      live: count('live'),
      liveMax: count('liveMax'),
      newToday: count('newToday'),
      newPerDay: count('newPerDay'),
      updatesToday: count('updatesToday'),
      updatesPerDay: count('updatesPerDay'),
      pictureBytes: count('pictureBytes'),
      pictureBytesMax: count('pictureBytesMax'),
    );
  }

  Map<String, Object?> toJson() => {
    'on': on,
    'needsPro': needsPro,
    'allowed': allowed,
    'live': live,
    'liveMax': liveMax,
    'newToday': newToday,
    'newPerDay': newPerDay,
    'updatesToday': updatesToday,
    'updatesPerDay': updatesPerDay,
    'pictureBytes': pictureBytes,
    'pictureBytesMax': pictureBytesMax,
  };
}

/// The server's word for pages switched off for everyone (`PAGES_OFF`).
const String pagesOffCode = 'pages-off';

/// An account a takedown blocked from making pages (`PAGES_BLOCKED`).
const String pagesBlockedCode = 'pages-blocked';

/// A limit that refused (`PageLimitRefusal`).
const String pageLimitCode = 'page-limit';
