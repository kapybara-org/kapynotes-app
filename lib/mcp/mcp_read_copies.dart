import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../sync/aead.dart';
import '../sync/key_wrap.dart';
import '../sync/mcp_web_api.dart';
import '../sync/sealed_box.dart';
import 'mcp_tools.dart';

/// One connection's copy key and folders, once this device opened them.
typedef McpReadOpened = ({String keyId, Uint8List key, Set<String> folders});

/// Reading at any time, on this device: the folders a person lets one
/// assistant on the web read while no device of theirs is open.
///
/// The copy is built here, from the chosen folders' notes as the read tools
/// answer for them ([McpTools.readCopy]), and sealed with a random copy key
/// for that connection. The server keeps the key sealed to the account's
/// identity key, for the person's devices, and sealed to each of the
/// assistant's tokens, which this device seals it to when the server lists
/// one that has none. It can open the copy only while that assistant's own
/// token is asking. See "Reading at any time" in
/// packages/contract/src/mcp.ts.
class McpReadCopies {
  McpReadCopies(this.tools);

  final McpTools tools;

  final Map<String, McpReadOpened> _opened = {};

  /// What this device last wrote to each copy, without when it was built.
  final Map<String, Digest> _written = {};

  /// Connections whose chosen folders grew over the server's size, with the
  /// keys of the copies the server deleted for it.
  final Map<String, Set<String>> _tooBig = {};

  /// The tokens this device sealed each connection's key to.
  final Map<String, Set<String>> _keyed = {};

  /// The server's limit on tokens sealed in one request.
  static const int _keysMax = 50;

  /// The folders [grant] reads at any time, once this device opened them.
  Set<String>? foldersOf(String grant) => _opened[grant]?.folders;

  /// Whether [grant]'s folders grew too big to copy, so the server
  /// deleted the copy, until it reads at any time again.
  bool tooBig(String grant) => _tooBig.containsKey(grant);

  /// Whether this device holds the key of any copy.
  bool get hasCopies => _opened.isNotEmpty;

  /// Whether any connection reads at any time, as the server last listed
  /// them, whether or not this device could open its key.
  bool get anyReading => _on.isNotEmpty;

  /// The connections that read at any time.
  final Set<String> _on = {};

  /// Opens each copy's key and folders as [grants] lists them, forgets the
  /// ones turned off, and seals each key to the tokens that need it.
  Future<void> sync(McpWebApi api, List<McpWebGrant> grants) async {
    final on = {for (final grant in grants) grant.id: ?grant.readAnytime};
    _opened.removeWhere((id, opened) => on[id]?.keyId != opened.keyId);
    _written.removeWhere((id, _) => !_opened.containsKey(id));
    _keyed.removeWhere((id, _) => !_opened.containsKey(id));
    _tooBig.removeWhere(
      (id, dropped) =>
          !grants.any((grant) => grant.id == id) ||
          (on[id] != null && !dropped.contains(on[id]!.keyId)),
    );
    _on
      ..clear()
      ..addAll(on.keys.where((id) => !_tooBig.containsKey(id)));
    for (final MapEntry(key: id, value: reading) in on.entries) {
      if (_tooBig.containsKey(id)) continue;
      final key = _opened[id]?.key ?? await api.openReadKey(reading.key);
      if (key == null) continue;
      final folders = await _folders(reading.choice, key);
      if (folders == null) continue;
      final before = _opened[id]?.folders;
      if (before != null && !_same(before, folders)) _written.remove(id);
      _opened[id] = (keyId: reading.keyId, key: key, folders: folders);
      final needs = [
        for (final need in reading.needs)
          if (!(_keyed[id]?.contains(need.id) ?? false)) need,
      ];
      for (var at = 0; at < needs.length; at += _keysMax) {
        final batch = needs.skip(at).take(_keysMax).toList();
        final keys = [
          for (final need in batch)
            {
              'id': need.id,
              'sealed': (await sealToPublicKey(key, need.publicKey)).toJson(),
            },
        ];
        final result = await api.addReadKeys(id, {
          'key_id': reading.keyId,
          'keys': keys,
        });
        if (result == McpReadWrite.done) {
          (_keyed[id] ??= {}).addAll([for (final need in batch) need.id]);
        }
      }
    }
  }

  /// Writes each copy whose notes changed since this device last wrote it.
  Future<void> keepCurrent(McpWebApi api, {required DateTime now}) async {
    for (final MapEntry(key: id, value: opened) in Map.of(_opened).entries) {
      final copy = tools.readCopy(opened.folders, at: now);
      final digest = _digestOf(copy);
      if (_written[id] == digest) continue;
      final result = await api.patchReadCopy(id, {
        'key_id': opened.keyId,
        'choice': (await _sealed(_choiceOf(opened.folders), opened.key)),
        'copy': (await _sealed(copy, opened.key)),
      });
      _settle(id, result, digest, opened.keyId);
    }
  }

  /// Lets [grant] read [folders] at any time: under a new key when it
  /// couldn't yet, or under its own with the new choice when it could.
  Future<McpReadWrite> allow(
    McpWebApi api,
    String grant,
    Set<String> folders, {
    required DateTime now,
  }) async {
    final copy = tools.readCopy(folders, at: now);
    final digest = _digestOf(copy);
    if (_opened[grant] case final opened?) {
      final result = await api.patchReadCopy(grant, {
        'key_id': opened.keyId,
        'choice': await _sealed(_choiceOf(folders), opened.key),
        'copy': await _sealed(copy, opened.key),
      });
      if (result == McpReadWrite.done) {
        _opened[grant] = (
          keyId: opened.keyId,
          key: opened.key,
          folders: folders,
        );
      }
      _settle(grant, result, digest, opened.keyId);
      if (result case McpReadWrite.done || McpReadWrite.tooBig) return result;
    }
    final identity = api.identityPublic;
    if (identity == null) throw StateError('identity key locked');
    final key = randomKey();
    final keyId = base64Url.encode(randomBytes(16)).replaceAll('=', '');
    final result = await api.putReadCopy(grant, {
      'key_id': keyId,
      'key': (await sealToPublicKey(key, identity)).toJson(),
      'choice': await _sealed(_choiceOf(folders), key),
      'copy': await _sealed(copy, key),
      'keys': const <Object?>[],
    });
    if (result == McpReadWrite.done) {
      _keyed.remove(grant);
      _opened[grant] = (keyId: keyId, key: key, folders: folders);
      _on.add(grant);
    }
    _settle(grant, result, digest, keyId);
    return result;
  }

  /// Stops [grant] reading at any time: the server deletes the copy.
  Future<void> stop(McpWebApi api, String grant) async {
    await api.deleteReadCopy(grant);
    forget(grant);
    _on.remove(grant);
  }

  /// Forgets [grant]'s key and copy on this device.
  void forget(String grant) {
    _opened.remove(grant);
    _written.remove(grant);
    _tooBig.remove(grant);
    _keyed.remove(grant);
  }

  /// Forgets every key, when the person signs out or turns assistants on
  /// the web off here.
  void clear() {
    _on.clear();
    _opened.clear();
    _written.clear();
    _tooBig.clear();
    _keyed.clear();
  }

  void _settle(String grant, McpReadWrite result, Digest digest, String keyId) {
    switch (result) {
      case McpReadWrite.done:
        _written[grant] = digest;
        _tooBig.remove(grant);
      case McpReadWrite.tooBig:
        final dropped = {...?_tooBig[grant], ?_opened[grant]?.keyId, keyId};
        forget(grant);
        _on.remove(grant);
        _tooBig[grant] = dropped;
      case McpReadWrite.gone:
        forget(grant);
        _on.remove(grant);
      case McpReadWrite.stale:
        forget(grant);
    }
  }

  static Map<String, Object?> _choiceOf(Set<String> folders) => {
    'v': 1,
    'folders': folders.toList()..sort(),
  };

  static Future<Set<String>?> _folders(SealedBox choice, Uint8List key) async {
    final opened = await openBytes(choice, key);
    if (opened == null) return null;
    try {
      return switch (jsonDecode(utf8.decode(opened))) {
        {'v': 1, 'folders': final List<Object?> folders}
            when folders.isNotEmpty =>
          {for (final folder in folders) ?(folder is String ? folder : null)},
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  static Future<Map<String, Object?>> _sealed(
    Map<String, Object?> value,
    Uint8List key,
  ) async => (await sealBytes(
    Uint8List.fromList(utf8.encode(jsonEncode(value))),
    key,
  )).toJson();

  static Digest _digestOf(Map<String, Object?> copy) =>
      sha256.convert(utf8.encode(jsonEncode({...copy, 'built_at': null})));

  static bool _same(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);
}
