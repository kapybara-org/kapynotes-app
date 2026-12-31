import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../sync/key_store.dart';
import 'calendar_model.dart';
import 'calendar_oauth.dart';

/// A connected account with what keeps it signed in.
class StoredCalendarAccount {
  const StoredCalendarAccount({
    required this.account,
    required this.refreshToken,
    this.accessToken,
    this.expiresAt,
    this.canChange = false,
  });

  final CalendarAccount account;
  final String refreshToken;
  final String? accessToken;
  final DateTime? expiresAt;

  /// Whether these tokens may change events: the person let Kapy Notes,
  /// and signed in again for it ([CalendarProvider.toChange]).
  final bool canChange;

  StoredCalendarAccount copyWith({
    CalendarAccount? account,
    String? refreshToken,
    String? accessToken,
    DateTime? expiresAt,
    bool? canChange,
  }) => StoredCalendarAccount(
    account: account ?? this.account,
    refreshToken: refreshToken ?? this.refreshToken,
    accessToken: accessToken ?? this.accessToken,
    expiresAt: expiresAt ?? this.expiresAt,
    canChange: canChange ?? this.canChange,
  );

  Map<String, Object?> _toJson() => {
    'kind': account.kind.name,
    'id': account.id,
    'label': account.label,
    if (account.needsReconnecting) 'reconnect': true,
    'refresh': refreshToken,
    if (accessToken != null) 'access': accessToken,
    if (expiresAt != null) 'expires': expiresAt!.toUtc().toIso8601String(),
    if (canChange) 'change': true,
  };

  static StoredCalendarAccount? _fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = CalendarKind.named(json['kind']);
    final id = json['id'];
    final label = json['label'];
    final refresh = json['refresh'];
    if (kind == null ||
        kind == CalendarKind.apple ||
        kind == CalendarKind.android) {
      return null;
    }
    if (id is! String || refresh is! String) return null;
    final access = json['access'];
    final expires = json['expires'];
    return StoredCalendarAccount(
      account: CalendarAccount(
        kind: kind,
        id: id,
        label: label is String ? label : '',
        needsReconnecting: json['reconnect'] == true,
      ),
      refreshToken: refresh,
      accessToken: access is String ? access : null,
      expiresAt: expires is String ? DateTime.tryParse(expires) : null,
      canChange: json['change'] == true,
    );
  }
}

/// The Google and Outlook accounts connected on this device, kept in the
/// device's keychain (Keychain, Credential Manager or libsecret) through
/// [SecureStore], under an entry of their own.
///
/// They never sync and never reach preferences: each device connects its own
/// accounts. Where there's no keychain, as on a Linux desktop without a
/// keyring, the forgiving store drops the writes and the accounts last until
/// the app quits.
class CalendarTokenStore {
  CalendarTokenStore(this._store);

  final SecureStore _store;

  static const String entry = 'calendar.accounts.v1';

  List<StoredCalendarAccount>? _accounts;
  Future<void> _writes = Future.value();

  /// Every connected account, read from the keychain once.
  Future<List<StoredCalendarAccount>> read() async {
    final held = _accounts;
    if (held != null) return List.unmodifiable(held);
    final accounts = <StoredCalendarAccount>[];
    final stored = await _store.read(entry);
    if (stored != null) {
      try {
        final decoded = jsonDecode(stored);
        if (decoded is List) {
          for (final item in decoded) {
            final account = StoredCalendarAccount._fromJson(item);
            if (account != null) accounts.add(account);
          }
        }
      } on FormatException {
        debugPrint('KapyNotes: unreadable calendar accounts entry');
      }
    }
    _accounts ??= accounts;
    return List.unmodifiable(_accounts!);
  }

  StoredCalendarAccount? byKey(String key) {
    for (final stored in _accounts ?? const <StoredCalendarAccount>[]) {
      if (stored.account.key == key) return stored;
    }
    return null;
  }

  /// Adds [account], or replaces the one with its key: reconnecting.
  Future<void> put(StoredCalendarAccount account) async {
    final accounts = [...await read()];
    final at = accounts.indexWhere((a) => a.account.key == account.account.key);
    if (at < 0) {
      accounts.add(account);
    } else {
      accounts[at] = account;
    }
    await _save(accounts);
  }

  /// Saves what a sign-in or a refresh gave back for [key].
  Future<StoredCalendarAccount?> updateTokens(
    String key,
    CalendarTokens tokens,
  ) async {
    final current = byKey(key);
    if (current == null) return null;
    final next = current.copyWith(
      account: current.account.copyWith(needsReconnecting: false),
      refreshToken: tokens.refreshToken,
      accessToken: tokens.accessToken,
      expiresAt: tokens.expiresAt,
    );
    await put(next);
    return next;
  }

  /// Saves the tokens of [key]'s sign-in to change events, which stand for
  /// the read-only ones from now on.
  Future<StoredCalendarAccount?> allowChanges(
    String key,
    CalendarTokens tokens,
  ) async {
    final current = byKey(key);
    if (current == null) return null;
    final next = StoredCalendarAccount(
      account: current.account.copyWith(needsReconnecting: false),
      refreshToken: tokens.refreshToken ?? current.refreshToken,
      accessToken: tokens.accessToken,
      expiresAt: tokens.expiresAt,
      canChange: true,
    );
    await put(next);
    return next;
  }

  /// Marks [key] as needing to sign in again. Its tokens are dropped, since
  /// the provider no longer takes them; the account stays listed.
  Future<void> markNeedsReconnecting(String key) async {
    final current = byKey(key);
    if (current == null || current.account.needsReconnecting) return;
    await put(
      StoredCalendarAccount(
        account: current.account.copyWith(needsReconnecting: true),
        refreshToken: '',
      ),
    );
  }

  /// Forgets every account and its tokens, after any write already under
  /// way: the notes were removed from this device, and a token refreshed
  /// while that ran must not bring its account back.
  Future<void> forgetAll() => _save(const []);

  /// Forgets [key] and its tokens.
  Future<void> remove(String key) async {
    final accounts = [...await read()]
      ..removeWhere((a) => a.account.key == key);
    await _save(accounts);
  }

  Future<void> _save(List<StoredCalendarAccount> accounts) {
    _accounts = accounts;
    final text = jsonEncode([for (final a in accounts) a._toJson()]);
    final next = _writes.then((_) async {
      if (accounts.isEmpty) {
        await _store.delete(entry);
      } else {
        await _store.write(entry, text);
      }
    });
    _writes = next.catchError((Object _) {});
    return next;
  }
}
