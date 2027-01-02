import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:kapy_notes/ai/talk/talk_audio.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/ai/talk/talk_socket.dart';

Uint8List sound(int ms, [double? db, bool varying = true]) {
  final samples = Int16List(ms * 16);
  final amplitude = db == null ? 0.0 : 32767 * math.pow(10, db / 20);
  for (var i = 0; i < samples.length; i++) {
    samples[i] =
        (amplitude *
                (varying ? 1 + .19 * math.sin(i / 230) : 1) *
                math.sin(2 * math.pi * 200 * i / 16000))
            .round() +
        i % 3 -
        1;
  }
  return Uint8List.sublistView(samples);
}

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
