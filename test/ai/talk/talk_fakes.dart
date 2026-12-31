import 'dart:async';
import 'dart:typed_data';

import 'package:kapy_notes/ai/talk/talk_audio.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/ai/talk/talk_socket.dart';

class FakeConnection implements TalkConnection {
  final server = StreamController<TalkMessage>.broadcast(sync: true);
  final voiceIn = StreamController<({int turn, Uint8List pcm})>.broadcast(
    sync: true,
  );
  final sent = <Map<String, Object?>>[];
  final sound = <Uint8List>[];
  bool closed = false;
  int numbered = 0;

  void say(Map<String, Object?> json) {
    if (json['n'] case final int n) numbered = n;
    server.add(TalkMessage.fromJson(json)!);
  }

  /// The socket goes, as a lost connection's does, with no `end`.
  void drop() => unawaited(server.close());

  @override
  int get lastNumber => numbered;

  List<Object?> get kinds => [for (final message in sent) message['t']];

  @override
  Stream<TalkMessage> get messages => server.stream;

  @override
  Stream<({int turn, Uint8List pcm})> get voice => voiceIn.stream;

  @override
  void send(Map<String, Object?> message) => sent.add(message);

  @override
  void sendSound(Uint8List pcm) => sound.add(pcm);

  @override
  Future<void> close() async {
    closed = true;
  }
}

class FakeAudio implements TalkAudio {
  bool allow = true;
  bool noMicrophone = false;
  final mic = StreamController<Uint8List>.broadcast(sync: true);
  final played = <int, int>{};
  final stopped = <int>[];
  bool closed = false;

  @override
  Future<bool> allowed() async => allow;

  @override
  Future<Stream<Uint8List>> hear() async {
    if (noMicrophone) throw StateError('no microphone');
    return mic.stream;
  }

  @override
  void play(int turn, Uint8List pcm) =>
      played[turn] = (played[turn] ?? 0) + pcm.length;

  /// The connecting ring, or null once it has stopped.
  Uint8List? ringing;

  @override
  void ring(Uint8List? pcm) => ringing = pcm;

  @override
  Future<Duration> stop(int turn) async {
    stopped.add(turn);
    return const Duration(milliseconds: 1250);
  }

  @override
  bool get playing => false;

  @override
  Future<void> close({Uint8List? tone}) async {
    closed = true;
    closingTone = tone;
  }

  /// The tone played as the talk closed, when it ended by itself.
  Uint8List? closingTone;

  /// Every state shown outside the app, in order, and null where it was
  /// taken away.
  final outside = <TalkOutside?>[];
  DateTime? shownSince;
  final pressed = StreamController<TalkPress>.broadcast(sync: true);

  @override
  void showOutside(TalkOutside state, {required DateTime began}) {
    outside.add(state);
    shownSince = began;
  }

  @override
  void hideOutside() => outside.add(null);

  /// Whether the sound comes back after a call, and how often it was asked.
  bool soundBack = true;
  int carriedOn = 0;
  Object? carryOnError;

  @override
  Future<bool> carryOn() async {
    carriedOn++;
    final error = carryOnError;
    if (error != null) throw error;
    return soundBack;
  }

  @override
  Stream<TalkPress> get presses => pressed.stream;
}
