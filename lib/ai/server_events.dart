import 'dart:async';
import 'dart:convert';

/// One event of a `text/event-stream`: its name and its data lines joined.
typedef ServerEvent = ({String event, String data});

/// Reads [bytes] as server-sent events.
///
/// The bytes are decoded as they arrive, so a character split across two
/// chunks comes out whole, and a line split across chunks is joined before
/// it is read. Comments (`: ping`) are skipped. Cancelling the subscription
/// cancels the read of [bytes].
Stream<ServerEvent> serverEvents(Stream<List<int>> bytes) async* {
  var event = 'message';
  final data = <String>[];
  await for (final line
      in bytes
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())) {
    if (line.isEmpty) {
      if (data.isNotEmpty) yield (event: event, data: data.join('\n'));
      event = 'message';
      data.clear();
      continue;
    }
    if (line.startsWith(':')) continue;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    switch (field) {
      case 'event':
        event = value;
      case 'data':
        data.add(value);
    }
  }
  if (data.isNotEmpty) yield (event: event, data: data.join('\n'));
}

/// [lines] of JSON, one object each, as they arrive: what Claude Code
/// writes with `--output-format stream-json`. A line that is not a JSON
/// object is skipped.
Stream<Map<String, Object?>> jsonLines(Stream<List<int>> bytes) async* {
  await for (final line
      in bytes
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())) {
    if (line.trim().isEmpty) continue;
    try {
      final decoded = jsonDecode(line);
      if (decoded is Map<String, Object?>) yield decoded;
    } on FormatException {
      // Not a line of the stream: a warning a tool printed to stdout.
    }
  }
}
