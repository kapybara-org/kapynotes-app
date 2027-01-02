import '../data/local_store.dart';
import '../recaps/recap_period.dart';
import 'kapy_ai.dart';
import 'posts.dart';
import 'talk/talk_hearing.dart';
import 'talk/talk_protocol.dart';

/// Kapy AI's settings and chats, in the app's [LocalStore].
///
/// Two records. `kapyAi.v1` holds the settings, and everything in it is
/// about this device: the switch, the default model, which notices were
/// agreed to here. `kapyAi.chats.v1` holds the chats and the ids of the ones
/// deleted. Chats are local in this release, but each is already the record
/// sync will seal: plain JSON with its own id and [KapyChat.updatedAt], and a
/// deletion is kept as an id and a time rather than as an absence, so a device
/// that syncs later can tell "deleted" from "never had it".
///
/// Keys and tokens never come here: they live in the keychain.
class KapyAiStore {
  KapyAiStore(this._store);

  final LocalStore _store;

  static const String _settingsKey = 'kapyAi.v1';
  static const String _chatsKey = 'kapyAi.chats.v1';

  Map<String, Object?> get _settings =>
      _store.read<Map<String, Object?>>(_settingsKey) ?? const {};

  void _set(String key, Object? value) =>
      _store.putNow(_settingsKey, {..._settings, key: value});

  bool get enabled => _settings['enabled'] != false;
  set enabled(bool value) => _set('enabled', value);

  /// Null until somebody picks one in Settings.
  KapyModel? get defaultModel => KapyModel.fromJson(_settings['defaultModel']);
  set defaultModel(KapyModel? value) => _set('defaultModel', value?.toJson());

  /// "Before the first answer", agreed to on this device since it has said
  /// that Kapy AI searches notes, to-dos and earlier chats on the device and
  /// sends what fits, with the names of notebooks and tags. Agreeing to an
  /// earlier notice, before that, is asked once more.
  bool get cloudConsent => _settings['cloudLookupsConsent'] == true;
  set cloudConsent(bool value) => _set('cloudLookupsConsent', value);

  /// Whether Kapy AI has kept something on this device without being told
  /// to remember it, so the line saying where to see them all shows once.
  bool get memoryNoticed => _settings['memoryNoticed'] == true;
  set memoryNoticed(bool value) => _set('memoryNoticed', value);

  /// The same, agreed to for a recording's transcript: it covers questions
  /// about a recording only, so the panel still asks before it sends notes.
  bool get recordingCloudConsent => _settings['recordingCloudConsent'] == true;
  set recordingCloudConsent(bool value) => _set('recordingCloudConsent', value);

  /// How fast Kapy speaks in a talk, one of [talkSpeeds]; 1 until the
  /// person picks another.
  double get talkSpeed {
    final speed = _settings['talkSpeed'];
    return speed is num && talkSpeeds.contains(speed.toDouble())
        ? speed.toDouble()
        : 1;
  }

  set talkSpeed(double value) => _set('talkSpeed', value);

  TalkSensitivity get talkSensitivity => TalkSensitivity.values.firstWhere(
    (step) => step.name == _settings['talkSensitivity'],
    orElse: () => TalkSensitivity.normal,
  );

  set talkSensitivity(TalkSensitivity value) =>
      _set('talkSensitivity', value.name);

  /// The voice a call uses, one of [talkVoices]. The first until the person
  /// picks another. Kept on this device, with the other talk settings.
  String get talkVoice {
    final voice = _settings['talkVoice'];
    return voice is String && talkVoices.containsKey(voice)
        ? voice
        : talkVoices.keys.first;
  }

  set talkVoice(String value) {
    if (talkVoices.containsKey(value)) _set('talkVoice', value);
  }

  /// Whether the server lets this account talk, as it last said, and when
  /// it said so. False until it has said.
  bool get talkOffered => _settings['talkOffered'] == true;
  DateTime? get talkAskedAt => switch (_settings['talkAskedAt']) {
    final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
    _ => null,
  };

  /// [offered] as the server said it at [at], or with no [at], not yet
  /// asked for the account now signed in.
  void setTalkOffered(bool offered, DateTime? at) =>
      _store.putNow(_settingsKey, {
        ..._settings,
        'talkOffered': offered,
        'talkAskedAt': at?.millisecondsSinceEpoch,
      });

  /// Settings › Kapy AI › Search the web, on unless turned off here.
  bool get webSearch => _settings['webSearch'] != false;
  set webSearch(bool value) => _set('webSearch', value);

  /// The notice before the first search, agreed to on this device.
  bool get webSearchAgreed => _settings['webSearchAgreed'] == true;
  set webSearchAgreed(bool value) => _set('webSearchAgreed', value);

  /// The network a post was written for last (KAP-1079), which the next
  /// is written for; null until the first, which is LinkedIn's.
  PostNetwork? get postNetwork => PostNetwork.parse(_settings['postNetwork']);
  set postNetwork(PostNetwork? value) => _set('postNetwork', value?.wire);

  /// "Goes to OpenAI", once per account. The person's own key is asked once
  /// more since its notice says pictures and files go too.
  bool hasAccountConsent(KapyAccountKind account) =>
      (_settings['accountConsent'] as List?)?.contains(_consented(account)) ??
      false;

  void giveAccountConsent(KapyAccountKind account) {
    if (hasAccountConsent(account)) return;
    _set('accountConsent', [
      ...?(_settings['accountConsent'] as List?),
      _consented(account),
    ]);
  }

  static String _consented(KapyAccountKind account) =>
      account == KapyAccountKind.openRouter ? 'openRouterMedia' : account.name;

  /// Codex's and Claude Code's switches in Settings: on, the default, means
  /// Kapy may run the tool once it finds it signed in.
  bool isToolAllowed(KapyAccountKind tool) =>
      !((_settings['toolsOff'] as List?)?.contains(tool.name) ?? false);

  void allowTool(KapyAccountKind tool, bool allowed) {
    if (isToolAllowed(tool) == allowed) return;
    final off = [...?(_settings['toolsOff'] as List?)];
    allowed ? off.remove(tool.name) : off.add(tool.name);
    _set('toolsOff', off);
  }

  Map<String, Object?> get _chatsRecord =>
      _store.read<Map<String, Object?>>(_chatsKey) ?? const {};

  /// Newest first.
  List<KapyChat> readChats() {
    final chats = [
      for (final raw in (_chatsRecord['chats'] as List?) ?? const [])
        ?chatFromJson(raw),
    ];
    chats.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return chats;
  }

  /// Deleted chats' ids, with when.
  Map<String, DateTime> readDeleted() => {
    for (final entry in ((_chatsRecord['deleted'] as Map?) ?? const {}).entries)
      if (entry.value is int)
        '${entry.key}': DateTime.fromMillisecondsSinceEpoch(entry.value as int),
  };

  /// Chats change every time somebody asks, so they go out with the store's
  /// usual coalescing rather than one write per answer.
  void writeChats(List<KapyChat> chats, Map<String, DateTime> deleted) =>
      _store.put(_chatsKey, {
        'chats': [for (final chat in chats) chatToJson(chat)],
        'deleted': {
          for (final entry in deleted.entries)
            entry.key: entry.value.millisecondsSinceEpoch,
        },
      });

  /// Clearing is somebody deciding the history should be gone, so it is
  /// written at once, like a setting.
  void clearChats(Map<String, DateTime> deleted) {
    writeChats(const [], deleted);
    _store.flush();
  }
}

Map<String, Object?> chatToJson(KapyChat chat) => {
  'id': chat.id,
  'title': chat.title,
  'createdAt': chat.createdAt.millisecondsSinceEpoch,
  'updatedAt': chat.updatedAt.millisecondsSinceEpoch,
  'titleAt': chat.titleAt.millisecondsSinceEpoch,
  'modelAt': chat.modelAt.millisecondsSinceEpoch,
  'model': chat.model.toJson(),
  'messages': [for (final message in chat.messages) _messageToJson(message)],
  if (chat.recording case final recording?) 'recording': recording.toJson(),
  'recap': ?chat.recap,
  if (chat.scope case final scope?) 'scope': scope.toJson(),
  if (chat.talk case final talk?) 'talk': talk.millisecondsSinceEpoch,
};

KapyChat? chatFromJson(Object? raw) {
  if (raw is! Map) return null;
  final id = raw['id'];
  final title = raw['title'];
  final model = KapyModel.fromJson(raw['model']);
  if (id is! String || title is! String || model == null) return null;
  return KapyChat(
    id: id,
    title: title,
    createdAt: _date(raw['createdAt']),
    updatedAt: _date(raw['updatedAt']),
    titleAt: raw['titleAt'] is int ? _date(raw['titleAt']) : null,
    modelAt: raw['modelAt'] is int ? _date(raw['modelAt']) : null,
    model: model,
    messages: [
      for (final message in (raw['messages'] as List?) ?? const [])
        ?_messageFromJson(message),
    ],
    recording: KapyRecordingRef.fromJson(raw['recording']),
    recap: _map(raw['recap']),
    scope: RecapPeriod.fromJson(raw['scope']),
    talk: raw['talk'] is int ? _date(raw['talk']) : null,
  );
}

Map<String, Object?>? _map(Object? raw) =>
    raw is Map ? raw.cast<String, Object?>() : null;

Map<String, Object?> _messageToJson(KapyMessage message) => {
  'id': message.id,
  'role': message.role.name,
  'text': message.text,
  'at': message.at.millisecondsSinceEpoch,
  if (message.read.isNotEmpty)
    'read': [
      for (final note in message.read)
        {
          'noteId': note.noteId,
          'title': note.title,
          'edited': note.edited.millisecondsSinceEpoch,
          if (note.media case final media?) 'media': media.toJson(),
        },
    ],
  if (message.matching > 0) 'matching': message.matching,
  if (message.latest > 0) 'latest': message.latest,
  if (message.looked) 'looked': true,
  if (message.model case final model?) 'model': model.toJson(),
  if (message.readTo case final readTo?) 'readTo': readTo.inMilliseconds,
  if (message.leftOut.isNotEmpty) 'leftOut': message.leftOut,
  'credits': ?message.credits,
  'web': ?message.web?.toJson(),
  if (message.mentions.isNotEmpty)
    'mentions': [for (final mention in message.mentions) mention.toJson()],
  if (message.attached.isNotEmpty)
    'attached': [for (final file in message.attached) file.toJson()],
  'end': ?message.end?.name,
};

KapyMessage? _messageFromJson(Object? raw) {
  if (raw is! Map) return null;
  final id = raw['id'];
  final role = KapyRole.values.asNameMap()[raw['role']];
  final text = raw['text'];
  if (id is! String || role == null || text is! String) return null;
  final matching = raw['matching'];
  return KapyMessage(
    id: id,
    role: role,
    text: text,
    at: _date(raw['at']),
    read: [
      for (final note in (raw['read'] as List?) ?? const [])
        if (note is Map && note['noteId'] is String && note['title'] is String)
          KapyNoteRef(
            noteId: note['noteId'] as String,
            title: note['title'] as String,
            edited: _date(note['edited']),
            media: KapyMediaRead.fromJson(note['media']),
          ),
    ],
    matching: matching is int ? matching : 0,
    latest: raw['latest'] is int ? raw['latest'] as int : 0,
    looked: raw['looked'] == true,
    model: KapyModel.fromJson(raw['model']),
    readTo: raw['readTo'] is int
        ? Duration(milliseconds: raw['readTo'] as int)
        : null,
    leftOut: leftOutOf(raw['leftOut']),
    credits: raw['credits'] is int ? raw['credits'] as int : null,
    web: KapyWeb.fromJson(raw['web']),
    mentions: KapyMention.listOf(raw['mentions']),
    attached: KapyAttachment.listOf(raw['attached']),
    end: KapyEnd.values.asNameMap()[raw['end']],
  );
}

DateTime _date(Object? value) =>
    DateTime.fromMillisecondsSinceEpoch(value is int ? value : 0);
