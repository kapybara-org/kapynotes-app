import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'platform.dart';

/// What another app shared to Kapy Notes, as the platform left it in the
/// inbox: the files, already copied into the app's own storage, and what
/// was left behind.
@immutable
class SharedItems {
  const SharedItems({
    this.files = const [],
    this.over = 0,
    this.unread = 0,
    this.tooBig = const [],
    this.words,
    this.texts = const [],
    this.unreadText = false,
    this.toNote = false,
  });

  /// The files, in the order they were shared, each under the name it had
  /// there. Each is a copy the app owns, so it can be read for as long as
  /// the share is held.
  final List<XFile> files;

  /// How many more were shared than a question takes.
  final int over;

  /// How many couldn't be read, or are of a kind the app doesn't take from
  /// other apps.
  final int unread;

  /// The names of files too big to attach, which were never copied.
  final List<String> tooBig;

  /// What the person wrote for Kapy AI as they shared, where the platform
  /// asks.
  final String? words;

  /// The words shared, as text, a link or both, in the order they were
  /// shared: one for each share taken.
  final List<SharedText> texts;

  /// Whether words were shared that couldn't be read.
  final bool unreadText;

  /// Whether the person chose Add to Notes in the Share extension on an
  /// iPhone or iPad: what was shared goes into the note they pick, as with
  /// Kapy AI switched off, rather than to Kapy AI.
  final bool toNote;

  bool get isEmpty =>
      files.isEmpty &&
      over == 0 &&
      unread == 0 &&
      tooBig.isEmpty &&
      words == null &&
      texts.isEmpty;
}

/// Words another app shared: text, as plain words and, where the app gave
/// it, the same words as rich text, a page's address, and a title for them.
/// Read only from what the share itself carried: nothing is ever fetched
/// from an address.
@immutable
class SharedText {
  const SharedText({
    this.text,
    this.html,
    this.subject,
    this.links = const [],
    this.cut = false,
  });

  /// The words, as plain text.
  final String? text;

  /// The same words as HTML, where the other app shared them as rich text.
  final String? html;

  /// What the other app called what it shared, as a page's title.
  final String? subject;

  /// Web addresses shared as links rather than as words.
  final List<String> links;

  /// Whether the words were longer than [maxChars], and only their start
  /// was kept.
  final bool cut;

  /// The most characters of words a share keeps: a long article whole,
  /// several times over.
  static const int maxChars = 1000000;

  bool get isEmpty =>
      (text ?? '').trim().isEmpty &&
      (html ?? '').trim().isEmpty &&
      links.isEmpty;
}

/// A share taken from the inbox, until [done] lets its copies go.
class SharedBatch {
  SharedBatch._(this.items, this._dirs);

  final SharedItems items;
  final List<Directory> _dirs;
  bool _done = false;

  /// Deletes the inbox's copies. Call it once their bytes have been read
  /// into wherever they go next, or when they go nowhere.
  Future<void> done() async {
    if (_done) return;
    _done = true;
    for (final dir in _dirs) {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException catch (error) {
        debugPrint('KapyNotes: a share could not be cleared: ${error.osError}');
      }
    }
  }
}

/// The kinds of file another app may share to Kapy Notes today. The inbox
/// reads any kind; these are the ones a share is taken with. Words come
/// apart from files, in a share's record (see [SharedText]).
const Set<String> sharedKinds = {'image', 'video', 'audio'};

/// Shares from other apps, waiting for the app to take them.
///
/// The platform copies what was shared into a folder of the app's own,
/// one folder per share, and says so: Android from the activity the share
/// opened, the iPhone from its Share extension, through an App Group the two
/// share. A share's folder is complete once it holds its `share.json`, and
/// is taken once: [take] renames it out of the way before reading it, and
/// [SharedBatch.done] deletes it.
///
/// A share is copied before the app has a page to put it on, so it waits
/// here through a first run, a dialog, or a cold start, and nothing in it
/// leaves the device.
class ShareInbox {
  ShareInbox({MethodChannel? channel, Future<Directory?> Function()? root})
    : _channel = channel ?? const MethodChannel('kapynotes/share'),
      _rootOverride = root {
    if (root == null && _supported) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'arrived') _arrivals.value++;
        if (call.method == 'opening') _openings.value++;
      });
    }
  }

  /// The one inbox of the running app.
  static ShareInbox get instance =>
      debugInstance ?? (_instance ??= ShareInbox());
  static ShareInbox? _instance;

  /// Stands in for [instance] in a test.
  @visibleForTesting
  static ShareInbox? debugInstance;

  final MethodChannel _channel;
  final Future<Directory?> Function()? _rootOverride;

  static bool get _supported => AppPlatform.isAndroid || AppPlatform.isIOS;

  /// Ticks each time the platform says a share has arrived while the app
  /// is open.
  ValueListenable<int> get arrivals => _arrivals;
  final ValueNotifier<int> _arrivals = ValueNotifier(0);

  /// Says a share has arrived, for a test.
  @visibleForTesting
  void debugArrived() => _arrivals.value++;

  /// Ticks each time the Share extension on an iPhone or iPad brings the
  /// running app back to the front with a share.
  ValueListenable<int> get openings => _openings;
  final ValueNotifier<int> _openings = ValueNotifier(0);

  /// Says the Share extension brought the app back, for a test.
  @visibleForTesting
  void debugOpening() => _openings.value++;

  /// The folders this run has taken and not yet let go of, by name.
  final Set<String> _taking = {};

  /// How long a share waits to be taken before it is cleared away.
  static const Duration keptFor = Duration(days: 7);

  /// How long a copy may take before its half-made folder is cleared away.
  static const Duration copyFor = Duration(days: 1);

  static const String _manifest = 'share.json';

  /// share.json's `into` for a share the person chose Add to Notes for.
  static const String _intoNote = 'note';
  static const String _takingPrefix = '.taking-';

  Directory? _root;

  Future<Directory?> _folder() async {
    if (_root case final root?) return root;
    final override = _rootOverride;
    if (override != null) return _root = await override();
    if (!_supported) return null;
    try {
      final path = await _channel.invokeMethod<String>('inbox');
      if (path == null || path.isEmpty) return null;
      return _root = Directory(path);
    } on PlatformException catch (error) {
      debugPrint('KapyNotes: no share inbox: ${error.code}');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// The mark the Share extension on an iPhone or iPad looks for: with
  /// Kapy AI switched off, a share goes into a note, so it asks for no
  /// words and says so (ios/ShareExtension).
  static const String kapyAiOffMark = '.kapy-ai-off';

  /// Leaves word for the Share extension of whether Kapy AI is on. Only an
  /// iPhone or iPad has one.
  Future<void> tellKapyAi({required bool on}) async {
    if (!AppPlatform.isIOS) return;
    final root = await _folder();
    if (root == null) return;
    final mark = File('${root.path}${Platform.pathSeparator}$kapyAiOffMark');
    try {
      if (on) {
        if (await mark.exists()) await mark.delete();
      } else {
        await root.create(recursive: true);
        await mark.writeAsString('');
      }
    } on FileSystemException catch (error) {
      debugPrint(
        'KapyNotes: could not tell the Share extension: ${error.osError?.errorCode}',
      );
    }
  }

  /// Where the inbox is, for a test on a device.
  @visibleForTesting
  Future<String?> debugRoot() async => (await _folder())?.path;

  /// Whether a share is waiting.
  Future<bool> get hasWaiting async => (await _waiting()).isNotEmpty;

  /// Takes every share waiting, as one, or null when none is.
  ///
  /// A folder this run took and didn't let go of stays with it; one a
  /// previous run took and never let go of, because it ended first, is
  /// waiting again, since what it was put into ended with that run.
  ///
  /// Shares going to a note and shares going to Kapy AI are never taken
  /// together: those going where the first waiting one goes are taken, and
  /// the rest wait for the next take.
  Future<SharedBatch?> take() async {
    final waiting = await _waiting();
    if (waiting.isEmpty) return null;
    final files = <XFile>[];
    final tooBig = <String>[];
    final words = <String>[];
    final texts = <SharedText>[];
    final dirs = <Directory>[];
    var over = 0;
    var unread = 0;
    var unreadText = false;
    bool? toNote;
    for (final dir in waiting) {
      final note = await _goesToNote(dir);
      toNote ??= note;
      if (note != toNote) continue;
      final name = _nameOf(dir);
      final id = name.startsWith(_takingPrefix)
          ? name.substring(_takingPrefix.length)
          : name;
      final taken = '$_takingPrefix$id';
      final Directory claimed;
      try {
        claimed = name == taken
            ? dir
            : await dir.rename(
                '${dir.parent.path}${Platform.pathSeparator}$taken',
              );
      } on FileSystemException {
        continue;
      }
      _taking.add(taken);
      dirs.add(claimed);
      final share = await _read(claimed);
      if (share == null) continue;
      files.addAll(share.files);
      tooBig.addAll(share.tooBig);
      over += share.over;
      unread += share.unread;
      if (share.words case final said?) words.add(said);
      texts.addAll(share.texts);
      unreadText = unreadText || share.unreadText;
    }
    if (dirs.isEmpty) return null;
    return SharedBatch._(
      SharedItems(
        files: files,
        over: over,
        unread: unread,
        tooBig: tooBig,
        words: words.isEmpty ? null : words.join('\n'),
        texts: texts,
        unreadText: unreadText,
        toNote: toNote ?? false,
      ),
      dirs,
    );
  }

  /// Whether the share in [dir] goes to a note, as its record says, read
  /// before the share is taken.
  Future<bool> _goesToNote(Directory dir) async {
    try {
      final raw = jsonDecode(
        await File(
          '${dir.path}${Platform.pathSeparator}$_manifest',
        ).readAsString(),
      );
      return raw is Map && raw['into'] == _intoNote;
    } on Object {
      return false;
    }
  }

  /// Clears away shares never taken within [keptFor], and copies the
  /// platform gave up on within [copyFor].
  Future<void> sweep({DateTime? now}) async {
    final root = await _folder();
    if (root == null || !await root.exists()) return;
    final at = now ?? DateTime.now();
    await for (final entry in root.list(followLinks: false)) {
      if (entry is! Directory) continue;
      final name = _nameOf(entry);
      if (_taking.contains(name)) continue;
      final Duration limit;
      if (name.startsWith('.tmp-')) {
        limit = copyFor;
      } else if (name.startsWith(_takingPrefix) || !name.startsWith('.')) {
        limit = keptFor;
      } else {
        continue;
      }
      try {
        final changed = (await entry.stat()).modified;
        if (at.difference(changed) > limit) {
          await entry.delete(recursive: true);
        }
      } on FileSystemException {
        continue;
      }
    }
  }

  Future<List<Directory>> _waiting() async {
    final root = await _folder();
    if (root == null || !await root.exists()) return const [];
    final waiting = <Directory>[];
    try {
      await for (final entry in root.list(followLinks: false)) {
        if (entry is! Directory) continue;
        final name = _nameOf(entry);
        final mine = _taking.contains(name);
        final open =
            !name.startsWith('.') || (name.startsWith(_takingPrefix) && !mine);
        if (!open) continue;
        if (!await File(
          '${entry.path}${Platform.pathSeparator}$_manifest',
        ).exists()) {
          continue;
        }
        waiting.add(entry);
      }
    } on FileSystemException {
      return const [];
    }
    waiting.sort((a, b) => _nameOf(a).compareTo(_nameOf(b)));
    return waiting;
  }

  static String _nameOf(FileSystemEntity entity) =>
      entity.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty);

  /// The share in [dir], or null when its record can't be read. A file named
  /// outside the folder, missing, or of a kind not taken is left out.
  Future<SharedItems?> _read(Directory dir) async {
    final Object? raw;
    try {
      raw = jsonDecode(
        await File(
          '${dir.path}${Platform.pathSeparator}$_manifest',
        ).readAsString(),
      );
    } on Object catch (error) {
      debugPrint('KapyNotes: a share could not be read: ${error.runtimeType}');
      return null;
    }
    if (raw is! Map) return null;
    final files = <XFile>[];
    var unread = _int(raw['unread']);
    final listed = raw['files'];
    for (final item in listed is List ? listed : const []) {
      if (item is! Map) continue;
      final file = item['file'];
      final mime = item['mime'];
      if (file is! String || mime is! String || !_isPlainName(file)) {
        unread++;
        continue;
      }
      if (!sharedKinds.contains(mime.split('/').first)) {
        unread++;
        continue;
      }
      final path = '${dir.path}${Platform.pathSeparator}$file';
      if (!await File(path).exists()) {
        unread++;
        continue;
      }
      files.add(XFile(path, mimeType: mime));
    }
    final tooBig = [
      for (final name
          in raw['tooBig'] is List ? raw['tooBig'] as List : const [])
        if (name is String && name.isNotEmpty) name,
    ];
    final words = raw['words'];
    final text = _text(raw);
    return SharedItems(
      files: files,
      over: _int(raw['over']),
      unread: unread,
      tooBig: tooBig,
      words: words is String && words.trim().isNotEmpty ? words.trim() : null,
      texts: [?text],
      unreadText: raw['textUnread'] == true,
    );
  }

  /// The words in a share's record, or null when it carries none: its
  /// `text`, `html` and `subject`, and the web addresses in `links`. A
  /// subject ending in a colon introduces the words rather than naming them,
  /// as Chrome's "Including link:" over a quote, so it's left out.
  /// Words past [SharedText.maxChars] are cut, and rich text that long is
  /// left out for the plain words.
  static SharedText? _text(Map<Object?, Object?> raw) {
    String? string(String key) {
      final value = raw[key];
      return value is String && value.trim().isNotEmpty ? value : null;
    }

    var text = string('text');
    var html = string('html');
    var cut = raw['cut'] == true;
    if (text != null && text.length > SharedText.maxChars) {
      text = text.substring(0, SharedText.maxChars);
      cut = true;
    }
    if (html != null && html.length > SharedText.maxChars * 4) html = null;
    final listed = raw['links'];
    final links = [
      for (final link in listed is List ? listed : const [])
        if (link is String && _isWebAddress(link.trim())) link.trim(),
    ];
    final subject = string('subject')?.trim();
    final shared = SharedText(
      text: text,
      html: html,
      subject: subject == null || subject.length > 300 || subject.endsWith(':')
          ? null
          : subject,
      links: links,
      cut: cut,
    );
    return shared.isEmpty ? null : shared;
  }

  static bool _isWebAddress(String address) {
    final uri = Uri.tryParse(address);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty &&
        !address.contains(RegExp(r'\s'));
  }

  static int _int(Object? value) => value is int && value > 0 ? value : 0;

  /// Whether [name] names a file in the share's own folder and nowhere else.
  static bool _isPlainName(String name) =>
      name.isNotEmpty &&
      name != '.' &&
      name != '..' &&
      !name.contains('/') &&
      !name.contains(r'\') &&
      !name.startsWith('.');
}
