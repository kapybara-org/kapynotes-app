import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'meeting_audio.dart';
import 'meeting_rules.dart';

/// Runs a command to its end: what the Linux meeting recorder asks the sound
/// server through. Tests answer in its place.
typedef RunCommand =
    Future<ProcessResult> Function(String executable, List<String> arguments);

/// Starts a long-running command, `pactl subscribe` or ffmpeg.
typedef StartCommand =
    Future<Process> Function(String executable, List<String> arguments);

/// In the C locale, so pactl's labels are the English ones parsed here.
const Map<String, String> pactlEnvironment = {'LC_ALL': 'C', 'LANG': 'C'};

Future<ProcessResult> runPactl(String executable, List<String> arguments) =>
    Process.run(executable, arguments, environment: pactlEnvironment);

Future<Process> startPactl(String executable, List<String> arguments) =>
    Process.start(executable, arguments, environment: pactlEnvironment);

/// The sound server's default output and input, as `pactl info` names them.
/// Null where it names none.
class PulseDefaults {
  const PulseDefaults({this.sink, this.source});
  final String? sink;
  final String? source;

  /// The output's monitor: everything the computer plays.
  String? get monitor => sink == null ? null : '$sink.monitor';

  /// Whether the default input is a microphone rather than an output's
  /// monitor, which is what a computer without one falls back to.
  bool get hasMicrophone => source != null && !source!.endsWith('.monitor');

  @override
  bool operator ==(Object other) =>
      other is PulseDefaults && other.sink == sink && other.source == source;

  @override
  int get hashCode => Object.hash(sink, source);

  @override
  String toString() => 'PulseDefaults($sink, $source)';

  /// From what `pactl info` printed.
  static PulseDefaults parse(String info) {
    String? field(String label) {
      final match = RegExp(
        '^$label: *(.*)\$',
        multiLine: true,
      ).firstMatch(info);
      final value = match?.group(1)?.trim();
      return value == null || value.isEmpty || value == 'n/a' ? null : value;
    }

    return PulseDefaults(
      sink: field('Default Sink'),
      source: field('Default Source'),
    );
  }
}

/// One block of `pactl list`: its number, its `Key: value` lines and its
/// properties.
class PulseEntry {
  PulseEntry(this.index);
  final int index;
  final fields = <String, String>{};
  final properties = <String, String>{};

  /// Every block headed [heading] (`Source Output`, `Source`) in [listing].
  static List<PulseEntry> parse(String listing, String heading) {
    final entries = <PulseEntry>[];
    PulseEntry? current;
    var inProperties = false;
    final head = RegExp('^${RegExp.escape(heading)} #(\\d+)\\s*\$');
    final property = RegExp(r'^\s+([\w.\-]+) = "(.*)"\s*$');
    final field = RegExp(r'^\t([^\t:][^:]*):[ \t]?(.*)$');
    for (final line in const LineSplitter().convert(listing)) {
      final started = head.firstMatch(line);
      if (started != null) {
        current = PulseEntry(int.parse(started.group(1)!));
        entries.add(current);
        inProperties = false;
        continue;
      }
      if (current == null) continue;
      if (line.isNotEmpty && !line.startsWith('\t')) {
        current = null;
        continue;
      }
      if (inProperties && line.startsWith('\t\t')) {
        final match = property.firstMatch(line);
        if (match != null) {
          current.properties[match.group(1)!] = match
              .group(2)!
              .replaceAll(r'\"', '"')
              .replaceAll(r'\\', r'\');
        }
        continue;
      }
      final match = field.firstMatch(line);
      if (match == null) continue;
      final key = match.group(1)!.trim();
      inProperties = key == 'Properties';
      if (!inProperties) current.fields[key] = match.group(2)!.trim();
    }
    return entries;
  }
}

/// The apps holding a microphone now, from `pactl list source-outputs` and
/// `pactl list sources`: one [CallApp] for each process with a recording
/// stream that a process opened, that isn't corked, and that isn't on an
/// output's monitor. Each app is named by its program, `zoom` or `chrome`,
/// as its bundle id.
///
/// Kapy Notes' own streams, the meeting recorder's and a voice note's, are
/// never among them: [own] says which processes are this one or its
/// children. Neither is a sound settings panel's level meter.
List<CallApp> parseMicHolders(
  String sourceOutputs,
  String sources, {
  required bool Function(int pid) own,
}) {
  final monitors = <int>{
    for (final source in PulseEntry.parse(sources, 'Source'))
      if ((source.fields['Name'] ?? '').endsWith('.monitor') ||
          !const {'', 'n/a'}.contains(source.fields['Monitor of Sink'] ?? ''))
        source.index,
  };
  final holders = <int, CallApp>{};
  for (final output in PulseEntry.parse(sourceOutputs, 'Source Output')) {
    final props = output.properties;
    final pid = int.tryParse(props['application.process.id'] ?? '');
    if (pid == null || pid <= 0 || holders.containsKey(pid)) continue;
    final source = int.tryParse(output.fields['Source'] ?? '');
    if (source != null && monitors.contains(source)) continue;
    if (output.fields['Corked'] == 'yes') continue;
    if (props['media.name'] == 'Peak detect' ||
        props['application.id'] == 'org.PulseAudio.pavucontrol') {
      continue;
    }
    if (own(pid)) continue;
    holders[pid] = _app(pid, props);
  }
  return holders.values.toList();
}

/// The apps playing sound now, from `pactl list sink-inputs`: one [CallApp]
/// for each process with a stream that isn't corked, named as
/// [parseMicHolders] names them. A stream plays while it runs, so a call
/// with nobody speaking yet plays too. Never Kapy Notes' own, nor event
/// sounds such as a notification's.
List<CallApp> parsePlayers(
  String sinkInputs, {
  required bool Function(int pid) own,
}) {
  final players = <int, CallApp>{};
  for (final input in PulseEntry.parse(sinkInputs, 'Sink Input')) {
    final props = input.properties;
    final pid = int.tryParse(props['application.process.id'] ?? '');
    if (pid == null || pid <= 0 || players.containsKey(pid)) continue;
    if (input.fields['Corked'] == 'yes') continue;
    if (props['media.role'] == 'event') continue;
    if (own(pid)) continue;
    players[pid] = _app(pid, props);
  }
  return players.values.toList();
}

CallApp _app(int pid, Map<String, String> props) {
  final binary = props['application.process.binary'] ?? '';
  return CallApp(
    pid: pid,
    bundleId: binary,
    name: linuxAppName(binary, props['application.name'] ?? ''),
  );
}

/// Call apps whose streams the sound server names for what is underneath
/// rather than for the app, such as Zoom's "ZOOM VoiceEngine" or an Electron
/// app's "Chromium", by program.
const Map<String, String> _linuxAppNames = {
  'zoom': 'Zoom',
  'teams-for-linux': 'Microsoft Teams',
  'slack': 'Slack',
  'Discord': 'Discord',
  'discord': 'Discord',
  'skypeforlinux': 'Skype',
  'telegram-desktop': 'Telegram',
  'Telegram': 'Telegram',
  'signal-desktop': 'Signal',
  'CiscoCollabHost': 'Webex',
};

/// The name a person knows the app by, as the Mac shows it: [binary]'s own
/// when it is a call app the sound server misnames, else the stream's
/// [streamName] without the " input" Chromium-based browsers add to their
/// recording streams, so "Google Chrome input" is Google Chrome.
String linuxAppName(String binary, String streamName) =>
    _linuxAppNames[binary] ??
    streamName.replaceFirst(RegExp(r'\s+input$', caseSensitive: false), '');

/// Whether [process] is this one or one it started, at any depth, from
/// /proc. A process gone by now isn't.
bool ownProcess(int process) {
  var at = process;
  for (var depth = 0; depth < 32 && at > 1; depth++) {
    if (at == pid) return true;
    final String stat;
    try {
      stat = File('/proc/$at/stat').readAsStringSync();
    } on FileSystemException {
      return false;
    }
    // pid (comm) state ppid …, where comm may hold spaces and parentheses.
    final rest = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
    at = rest.length > 1 ? int.tryParse(rest[1]) ?? 0 : 0;
  }
  return false;
}

/// The sound server, through pactl. Every answer is "can't say" when pactl
/// isn't installed or can't reach a server.
class Pulse {
  Pulse({
    this.pactl = 'pactl',
    RunCommand? run,
    StartCommand? start,
    bool Function(int pid)? own,
  }) : _run = run ?? runPactl,
       _start = start ?? startPactl,
       own = own ?? ownProcess;

  final String pactl;
  final RunCommand _run;
  final StartCommand _start;
  final bool Function(int pid) own;

  Future<String?> _ask(List<String> arguments) async {
    try {
      final result = await _run(pactl, arguments);
      if (result.exitCode != 0) return null;
      return '${result.stdout}';
    } on ProcessException {
      return null;
    }
  }

  /// Whether pactl is installed at all, whatever the server says. Without
  /// it no call is noticed: it comes in pulseaudio-utils.
  Future<bool> installed() async {
    try {
      await _run(pactl, ['--version']);
      return true;
    } on ProcessException {
      return false;
    }
  }

  /// The defaults, or null when there is no pactl or no server to ask.
  Future<PulseDefaults?> defaults() async {
    final info = await _ask(['info']);
    return info == null ? null : PulseDefaults.parse(info);
  }

  /// Who holds a microphone, or null when the server can't be asked.
  Future<List<CallApp>?> micHolders() async {
    final outputs = await _ask(['list', 'source-outputs']);
    if (outputs == null) return null;
    final sources = await _ask(['list', 'sources']) ?? '';
    return parseMicHolders(outputs, sources, own: own);
  }

  /// Who plays sound, or null when the server can't be asked.
  Future<List<CallApp>?> players() async {
    final inputs = await _ask(['list', 'sink-inputs']);
    return inputs == null ? null : parsePlayers(inputs, own: own);
  }

  /// The server's events, a line each (`Event 'new' on source-output #82`),
  /// while listened to, after an empty line once `pactl subscribe` has
  /// started. Ends when it does, at once when there's no pactl.
  Stream<String> events() {
    Process? process;
    late final StreamController<String> out;
    out = StreamController<String>(
      onListen: () async {
        try {
          final started = await _start(pactl, ['subscribe']);
          if (out.isClosed || !out.hasListener) {
            started.kill(ProcessSignal.sigkill);
            return;
          }
          process = started;
          out.add('');
          started.stderr.drain<void>().ignore();
          started.stdout
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())
              .listen(
                (line) {
                  if (!out.isClosed) out.add(line);
                },
                onDone: () {
                  if (!out.isClosed) unawaited(out.close());
                },
                onError: (Object _) {},
              );
        } on ProcessException {
          await out.close();
        }
      },
      onCancel: () {
        process?.kill(ProcessSignal.sigkill);
        process = null;
      },
    );
    return out.stream;
  }

  /// Apps starting and stopping use of a microphone, and starting and
  /// stopping playing sound, looked up again [settle] after each change to
  /// a stream, while listened to. Where who plays can't be read, a browser
  /// on the microphone counts as playing too, so its call isn't lost: it
  /// still needs a meeting on the calendar.
  /// Looked up once `pactl subscribe` has started, and again a moment
  /// later, since it may have started after a change it then never hears
  /// of; and watched again [retry] after it ends, as when the sound server
  /// restarts.
  Stream<CallChange> calls({
    Duration settle = const Duration(milliseconds: 150),
    Duration retry = const Duration(seconds: 5),
  }) {
    StreamSubscription<String>? events;
    Timer? timer;
    var known = <CallApp>{};
    var playing = <CallApp>{};
    var looking = false;
    var again = false;
    var listening = false;
    late final StreamController<CallChange> out;

    Future<void> look() async {
      if (looking) {
        again = true;
        return;
      }
      looking = true;
      do {
        again = false;
        final now = (await micHolders())?.toSet();
        final players = await this.players();
        if (!listening || now == null) continue;
        for (final app in known.difference(now)) {
          out.add(CallEnded(app));
        }
        for (final app in now.difference(known)) {
          out.add(CallStarted(app));
        }
        known = now;
        final playingNow =
            players?.toSet() ??
            {
              for (final app in now)
                if (linuxBrowsers.contains(app.bundleId)) app,
            };
        for (final app in playing.difference(playingNow)) {
          out.add(CallPlaying(app, playing: false));
        }
        for (final app in playingNow.difference(playing)) {
          out.add(CallPlaying(app, playing: true));
        }
        playing = playingNow;
      } while (again && listening);
      looking = false;
    }

    void lookSoon(Duration after) {
      timer?.cancel();
      timer = Timer(after, () => unawaited(look()));
    }

    void watch() {
      events = this.events().listen(
        (line) {
          if (line.isEmpty) {
            unawaited(look());
            lookSoon(const Duration(milliseconds: 500));
          } else if (line.contains('source-output') ||
              line.contains('sink-input') ||
              line.contains('source #')) {
            lookSoon(settle);
          }
        },
        onDone: () {
          events = null;
          if (!listening) return;
          timer?.cancel();
          timer = Timer(retry, () {
            if (listening) watch();
          });
        },
      );
    }

    out = StreamController<CallChange>.broadcast(
      onListen: () {
        listening = true;
        known = {};
        playing = {};
        watch();
      },
      onCancel: () {
        listening = false;
        timer?.cancel();
        unawaited(events?.cancel());
        events = null;
      },
    );
    return out.stream;
  }
}
