import 'dart:typed_data';

/// Talking with Kapy AI (`GET /voice/ws`), as the kapynotes contract has it
/// in packages/contract/src/voice.ts: one socket for a whole talk.
///
/// The app sends what the microphone hears as binary frames of 16 kHz mono
/// 16-bit PCM and JSON for everything else; the server sends Kapy's voice as
/// binary frames of 24 kHz PCM behind a four-byte turn number, and JSON for
/// the words, the state and what to change.

const String talkPath = 'voice/ws';
const String talkUsagePath = 'voice/usage';

/// What the app sends: mono 16-bit little-endian PCM.
const int talkInputRate = 16000;

/// What Kapy's voice comes back as: mono 16-bit little-endian PCM.
const int talkOutputRate = 24000;

/// The speeds the person can choose for Kapy's voice, played at the same
/// pitch; the server takes any from `VOICE_SPEED_MIN` 0.5 to
/// `VOICE_SPEED_MAX` 2.
const List<double> talkSpeeds = [0.75, 1, 1.25, 1.5, 2];

/// Voices a call can use, the default first.
const talkVoices = {
  'Zoe': 'Bright and lively',
  'Nate': 'Quick and upbeat',
  'Maya': 'Warm, with an Indian accent',
  'Finn': 'Jolly, with a Scottish accent',
  'Ruby': 'Teasing, with a British accent',
};

/// Bytes ahead of the PCM in every audio frame the server sends: the turn.
const int talkAudioHeaderBytes = 4;

/// The largest audio frame the app may send: one second of sound.
const int talkFrameMaxBytes = talkInputRate * 2;

/// Each side sends something at least this often: the app sound or
/// `alive`, the server `tick` when it has nothing else to say.
const Duration talkAlive = Duration(seconds: 2);

/// With nothing from the server for this long the connection counts as
/// lost, and the talk rejoins over a new one.
const Duration talkDead = Duration(seconds: 5);

/// How long the server keeps a talk whose socket was lost, for a rejoin.
const Duration talkRejoin = Duration(seconds: 60);

/// The longest language code the server takes.
const int talkLangMaxChars = 16;

// Refusals, as `error` in an HTTP body before the socket opens.
const String talkOff = 'voice-off';
const String talkUnavailable = 'voice-unavailable';
const String talkBusy = 'voice-busy';
const String talkUsedUp = 'talk-time-used-up';

/// What [TalkUsage] counts: the one balance, or a trial's own allowance.
enum TalkPeriod { balance, trial }

/// Talk time, in seconds: the balance, or every talk of a trial.
class TalkUsage {
  const TalkUsage({
    required this.usedSeconds,
    required this.quotaSeconds,
    required this.creditSeconds,
    this.proSeconds = 0,
    this.period = TalkPeriod.balance,
  });

  final int usedSeconds;
  final int quotaSeconds;

  /// The one balance, what came with Pro and what was bought, spent only
  /// after a trial's [quotaSeconds] is.
  final int creditSeconds;

  /// What Pro brings, for a trial's words. Zero until the server sets it.
  final int proSeconds;
  final TalkPeriod period;

  /// Seconds of talk time left: the trial's, then the balance.
  int get secondsLeft =>
      (quotaSeconds - usedSeconds).clamp(0, quotaSeconds) + creditSeconds;

  /// The trial's own seconds left, without the balance.
  int get includedLeft => (quotaSeconds - usedSeconds).clamp(0, quotaSeconds);

  static TalkUsage? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final used = raw['usedSeconds'];
    final quota = raw['quotaSeconds'];
    final credit = raw['creditSeconds'];
    final pro = raw['proSeconds'];
    if (used is! int || quota is! int || credit is! int) return null;
    return TalkUsage(
      usedSeconds: used,
      quotaSeconds: quota,
      creditSeconds: credit,
      proSeconds: pro is int && pro > 0 ? pro : 0,
      period: raw['period'] == 'trial' ? TalkPeriod.trial : TalkPeriod.balance,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TalkUsage &&
      other.usedSeconds == usedSeconds &&
      other.quotaSeconds == quotaSeconds &&
      other.creditSeconds == creditSeconds &&
      other.proSeconds == proSeconds &&
      other.period == period;

  @override
  int get hashCode =>
      Object.hash(usedSeconds, quotaSeconds, creditSeconds, proSeconds, period);
}

/// listening: the person may talk. thinking: Kapy is answering their turn.
/// speaking: Kapy's voice is on its way. paused: nobody spoke for a while,
/// so nothing is heard or counted until the person carries on.
enum TalkState { listening, thinking, speaking, paused }

/// Why a talk ended. The server's reasons, and [lost] when the connection
/// went and the talk couldn't be rejoined. [quiet]: paused ten minutes.
enum TalkEnd {
  ended,
  usedUp,
  tooLong,
  quiet,
  replaced,
  busy,
  signedOut,
  failed,
  server,
  lost;

  static TalkEnd from(Object? raw) => switch (raw) {
    'ended' => ended,
    'used-up' => usedUp,
    'too-long' => tooLong,
    'quiet' => quiet,
    'lost' => lost,
    'replaced' => replaced,
    'busy' => busy,
    'signed-out' => signedOut,
    'server' => server,
    _ => failed,
  };
}

/// One change to the open note, as `POST /ai/act` gives it.
typedef TalkChange = ({String op, String quote, String text});

/// What the server sends as JSON.
sealed class TalkMessage {
  const TalkMessage();

  /// [raw] read, or null for one this build doesn't know or can't read,
  /// which a talk passes over.
  static TalkMessage? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final turn = raw['turn'];
    final text = raw['text'];
    switch (raw['t']) {
      case 'ready':
        final usage = TalkUsage.fromJson(raw['usage']);
        final talk = raw['talk'];
        return usage == null
            ? null
            : TalkReady(usage, talk is String ? talk : null);
      case 'state':
        final state = TalkState.values.asNameMap()[raw['state']];
        return state == null ? null : TalkStateChanged(state);
      case 'partial' when text is String:
        return TalkPartial(text);
      case 'final' when turn is int && text is String:
        return TalkFinal(turn, text);
      case 'say' when turn is int && text is String:
        return TalkSay(turn, text);
      case 'aside' when turn is int && text is String:
        return TalkAside(turn, text);
      case 'tick':
        return const TalkTick();
      case 'stop' when turn is int:
        return TalkCutIn(turn);
      case 'done' when turn is int:
        final reply = raw['reply'];
        if (reply is! String) return null;
        final newNote = raw['newNote'];
        return TalkDone(
          turn: turn,
          reply: reply,
          changes: [
            for (final change
                in raw['changes'] is List ? raw['changes'] as List : const [])
              if (change is Map &&
                  change['op'] is String &&
                  change['quote'] is String &&
                  change['text'] is String)
                (
                  op: change['op'] as String,
                  quote: change['quote'] as String,
                  text: change['text'] as String,
                ),
          ],
          newNote:
              newNote is Map &&
                  newNote['title'] is String &&
                  newNote['body'] is String
              ? (
                  title: newNote['title'] as String,
                  body: newNote['body'] as String,
                )
              : null,
          actions: [
            for (final action
                in raw['actions'] is List ? raw['actions'] as List : const [])
              if (action is Map &&
                  action['do'] is String &&
                  action['input'] is String)
                (
                  name: action['do'] as String,
                  input: action['input'] as String,
                ),
          ],
          cut: raw['cut'] == true,
        );
      case 'failed' when turn is int:
        return TalkTurnFailed(turn);
      case 'usage':
        final usage = TalkUsage.fromJson(raw['usage']);
        return usage == null ? null : TalkUsageChanged(usage);
      case 'end':
        return TalkEnded(
          TalkEnd.from(raw['reason']),
          TalkUsage.fromJson(raw['usage']),
        );
    }
    return null;
  }
}

class TalkReady extends TalkMessage {
  const TalkReady(this.usage, [this.talk]);
  final TalkUsage usage;

  /// What a rejoin names, when the server can be rejoined.
  final String? talk;
}

/// Kapy says something of its own as [turn], not an answer: a minute left,
/// or asking for words a lost connection took. Not one of the talk's lines.
class TalkAside extends TalkMessage {
  const TalkAside(this.turn, this.text);
  final int turn;
  final String text;
}

/// The server has nothing else to say: the connection is alive.
class TalkTick extends TalkMessage {
  const TalkTick();
}

class TalkStateChanged extends TalkMessage {
  const TalkStateChanged(this.state);
  final TalkState state;
}

/// The person's words so far, as the listener hears them.
class TalkPartial extends TalkMessage {
  const TalkPartial(this.text);
  final String text;
}

/// The person's turn is over; Kapy answers it as [turn].
class TalkFinal extends TalkMessage {
  const TalkFinal(this.turn, this.text);
  final int turn;
  final String text;
}

/// The words of the voice that follows, a sentence at a time.
class TalkSay extends TalkMessage {
  const TalkSay(this.turn, this.text);
  final int turn;
  final String text;
}

/// The person cut in: stop playing [turn] at once.
class TalkCutIn extends TalkMessage {
  const TalkCutIn(this.turn);
  final int turn;
}

/// The whole answer, with what to make. [cut] when the person cut in first,
/// and then there is nothing to make.
class TalkDone extends TalkMessage {
  const TalkDone({
    required this.turn,
    required this.reply,
    required this.changes,
    required this.newNote,
    required this.actions,
    required this.cut,
  });

  final int turn;
  final String reply;
  final List<TalkChange> changes;
  final ({String title, String body})? newNote;
  final List<({String name, String input})> actions;
  final bool cut;
}

/// Kapy couldn't answer [turn]; the talk carries on.
class TalkTurnFailed extends TalkMessage {
  const TalkTurnFailed(this.turn);
  final int turn;
}

class TalkUsageChanged extends TalkMessage {
  const TalkUsageChanged(this.usage);
  final TalkUsage usage;
}

class TalkEnded extends TalkMessage {
  const TalkEnded(this.reason, this.usage);
  final TalkEnd reason;
  final TalkUsage? usage;
}

/// A frame of Kapy's voice: [turn] and its PCM, or null when [frame] is too
/// short to hold a turn.
({int turn, Uint8List pcm})? talkAudioOf(Uint8List frame) {
  if (frame.length < talkAudioHeaderBytes) return null;
  final turn = ByteData.sublistView(
    frame,
    0,
    talkAudioHeaderBytes,
  ).getUint32(0, Endian.little);
  return (turn: turn, pcm: Uint8List.sublistView(frame, talkAudioHeaderBytes));
}
