part of '../settings_dialog.dart';

/// Under When a call starts on a Linux computer without pactl, which is how
/// calls are noticed there.
const String meetingsNeedPactl =
    'Kapy Notes can’t notice calls on this computer until pulseaudio-utils '
    'is installed. Install it, then quit Kapy Notes and open it again. You '
    'can still record from a meeting’s note.';

extension _MeetingsSection on _SettingsDialogState {
  /// Settings › Meetings: when a call starts, where Kapy shows, which calls
  /// count, what happens while recording and after.
  List<_Group> _meetingsGroups() {
    final prefs = widget.meetingPrefs;
    if (prefs == null) return const [];
    final writes = 'On $kapyThisDevice';
    final keep = _keepSoundLabel(prefs.keepSound);
    final place = prefs.place;
    return [
      _Group(
        'When a call starts',
        [
          for (final start in MeetingStart.values)
            _meetingStartRow(prefs, start),
        ],
        note: prefs.noticesCalls
            ? 'You can choose differently for a single meeting in Calendar; a '
                  'repeating meeting keeps it.'
            : meetingsNeedPactl,
      ),
      if (!prefs.controlIsNotification)
        _Group('During a call', [
          _Setting(
            'meeting-place',
            'Where Kapy shows',
            about: 'Where Kapy shows while a call is on',
            keywords: const ['pill', 'corner', 'top of the screen', 'notch'],
            value: _placeLabel(place),
            reset: _resetTo(
              place,
              MeetingPlace.topEdge,
              (value) => prefs.place = value,
            ),
            row: _MeetingPlaceRow(
              selected: place,
              onSelected: (value) => prefs.place = value,
              onReset: _resetTo(
                place,
                MeetingPlace.topEdge,
                (value) => prefs.place = value,
              ),
            ),
          ),
        ]),
      _Group(
        'Which calls',
        [
          _toggle(
            'meeting-calendar-only',
            'Only meetings on my calendar',
            'Only calls while a meeting on your calendar is on',
            subtitle: 'Off: any call in the apps below',
            value: prefs.calendarOnly,
            onChanged: (value) => value || prefs.start != MeetingStart.record
                ? prefs.calendarOnly = value
                : unawaited(
                    _recordEveryCall(prefs, () => prefs.calendarOnly = false),
                  ),
            byDefault: false,
          ),
          for (final app in prefs.apps) _meetingAppRow(prefs, app),
        ],
        note:
            'An app shows up here the first time Kapy Notes notices a call in '
            'it. With a calendar connected, calls in a browser count only '
            'during a meeting on your calendar. Turn an app off and its calls '
            'aren’t asked about.',
      ),
      _Group(
        'While recording',
        [
          _toggle(
            'meeting-stop-with-call',
            'Stop when the call ends',
            null,
            value: prefs.stopWhenCallEnds,
            onChanged: (value) => prefs.stopWhenCallEnds = value,
            byDefault: true,
          ),
          _toggle(
            'meeting-chat-line',
            'Offer a line for the chat',
            'A line to paste in the call’s chat when recording starts. It is '
                'never posted for you.',
            subtitle: '“${prefs.chatLine}”',
            value: prefs.offerChatLine,
            onChanged: (value) => prefs.offerChatLine = value,
            byDefault: false,
            keywords: const ['tell the others', 'consent', 'message'],
          ),
          _Setting(
            'meeting-edit-line',
            'Edit the line',
            about: 'Write the chat line in your own words',
            value: prefs.chatLine == meetingChatLineByDefault
                ? 'Default'
                : 'Your own',
            reset: _resetTo(
              prefs.chatLine,
              meetingChatLineByDefault,
              (line) => prefs.chatLine = line,
            ),
            control: const SettingsValue(''),
            onTap: () => unawaited(_editChatLine(prefs)),
          ),
        ],
        note: 'In many places everyone on a call has to agree to be recorded.',
      ),
      _Group('Afterwards', [
        _Setting(
          'meeting-write-down',
          'Write it down',
          subtitle: 'In the language you speak, set in Voice notes',
          about:
              'Meetings are always written down on $kapyThisDevice, in the '
              'language set in Voice notes',
          keywords: const ['transcribe', 'transcript', 'speech to text'],
          value: writes,
          control: SettingsValue(writes),
          onTap: widget.voicePrefs == null
              ? null
              : () => _showSection(SettingsSection.voice),
        ),
        _picker(
          'meeting-keep-sound',
          'Keep the sound',
          subtitle: 'The notes and the words stay',
          value: keep,
          keywords: const ['delete', 'audio', 'storage', 'days'],
          reset: _resetTo<Duration?>(
            prefs.keepSound,
            const Duration(days: 30),
            (value) => prefs.keepSound = value,
          ),
          buttonKey: const ValueKey('meeting-keep-sound-button'),
          onPressed: () => unawaited(_pickKeepSound(prefs)),
        ),
      ]),
    ];
  }

  static String _placeLabel(MeetingPlace place) => switch (place) {
    MeetingPlace.topEdge => 'Top of the screen',
    MeetingPlace.corner => 'Top right corner',
  };

  static String _keepSoundLabel(Duration? keep) => switch (keep) {
    null => 'Until I delete it',
    final keep => '${keep.inDays} days',
  };

  _Setting _meetingStartRow(MeetingPrefs prefs, MeetingStart start) {
    final (title, subtitle) = switch (start) {
      MeetingStart.ask => (
        'Ask me',
        'A short question, before anything records',
      ),
      MeetingStart.record => (
        'Record by itself',
        'It shows Recording for 8 seconds, with Don’t record',
      ),
      MeetingStart.never => (
        'Never',
        'Record from a meeting’s note when you want',
      ),
    };
    final selected = prefs.start == start;
    return _Setting(
      'meeting-start-${start.name}',
      title,
      subtitle: subtitle,
      value: selected ? 'Chosen' : null,
      keywords: const ['when a call starts', 'ask', 'automatic'],
      row: _MeetingRadioRow(
        key: ValueKey('meeting-start-${start.name}-row'),
        title: title,
        subtitle: subtitle,
        selected: selected,
        trailing: start == MeetingStart.ask ? 'Default' : null,
        onTap: () => start == MeetingStart.record && !prefs.calendarOnly
            ? unawaited(_recordEveryCall(prefs, () => prefs.start = start))
            : prefs.start = start,
      ),
    );
  }

  /// Record by itself with any call counting records every call without a
  /// question, so the first choice that makes it so asks once.
  Future<void> _recordEveryCall(
    MeetingPrefs prefs,
    void Function() choose,
  ) async {
    if (prefs.everyCallAsked) return choose();
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('meeting-every-call-sheet'),
        title: const Text('Record every call without asking?'),
        content: Text(
          prefs.controlIsNotification
              ? 'Telling the others is up to you. A notification stays while '
                    'Kapy records, with buttons to go off the record or stop, '
                    'and if “Offer a line for the chat” is on, the line is '
                    'still copied for you at every call.'
              : 'Telling the others is up to you. The red dot stays at the top '
                    'of the screen while Kapy records, and if “Offer a line for '
                    'the chat” is on, the line is still copied for you at every '
                    'call.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('meeting-every-call-yes'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Record every call'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    prefs.everyCallAsked = true;
    choose();
  }

  _Setting _meetingAppRow(MeetingPrefs prefs, MeetingApp app) => _Setting(
    'meeting-app-${app.id}',
    app.name,
    about: 'Calls in ${app.name} count',
    value: app.on ? 'On' : 'Off',
    row: _MeetingAppRow(
      key: ValueKey('meeting-app-${app.id}-row'),
      app: app,
      used: meetingAppUsed(app.lastUsed, DateTime.now()),
      icon: widget.meetingAppIcon,
      onChanged: (on) => prefs.setAppOn(app.id, on),
    ),
  );

  Future<void> _editChatLine(MeetingPrefs prefs) async {
    final line = await showInstructionSheet(
      context,
      title: 'The line for the chat',
      help:
          'Offered when a recording starts, to copy into the call’s chat. '
          'Kapy Notes never posts it.',
      hint: meetingChatLineByDefault,
      initial: prefs.chatLine,
      confirmLabel: 'Save',
      resetLabel: 'Restore default',
      resetTo: meetingChatLineByDefault,
    );
    if (line == null || !mounted) return;
    prefs.chatLine = line;
  }

  Future<void> _pickKeepSound(MeetingPrefs prefs) async {
    final chosen = await showDialog<(Duration?,)>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Keep the sound'),
        children: [
          for (final keep in meetingSoundKeeps)
            SimpleDialogOption(
              key: ValueKey('meeting-keep-${keep?.inDays ?? 'always'}'),
              onPressed: () => Navigator.of(context).pop((keep,)),
              child: Text(_keepSoundLabel(keep)),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    prefs.keepSound = chosen.$1;
  }
}

/// When an app last used the microphone, said the way the Settings board
/// does: Today, Yesterday, a weekday within the week, then weeks, then the
/// date.
String meetingAppUsed(DateTime used, DateTime now) {
  final day = DateTime(used.year, used.month, used.day);
  final today = DateTime(now.year, now.month, now.day);
  final days = today.difference(day).inHours ~/ 24;
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return weekdays[used.weekday - 1];
  if (days < 14) return 'Last week';
  if (days < 35) return '${days ~/ 7} weeks ago';
  final date = '${used.day} ${months[used.month - 1]}';
  return used.year == now.year ? date : '$date ${used.year}';
}

/// One of three choices, the one chosen marked: a radio button before the
/// words, and [trailing] in quiet words at the end.
class _MeetingRadioRow extends StatelessWidget {
  const _MeetingRadioRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final trailing = this.trailing;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      label: title,
      child: InkWell(
        onTap: onTap,
        hoverColor: palette.hoverWash,
        child: ExcludeSemantics(
          child: SettingsRow(
            title: title,
            subtitle: subtitle,
            leading: KapyIcon(
              selected
                  ? KapyIcons.radioCheckedRounded
                  : KapyIcons.radioUncheckedRounded,
              size: AppControlMetrics.iconControl,
              color: selected ? palette.accentFill : palette.textTertiary,
            ),
            trailing: trailing == null
                ? null
                : Text(
                    trailing,
                    style: chromeStyle(
                      size: SettingsMetrics.subtitleSize,
                      line: SettingsMetrics.subtitleLine,
                      weight: AppWeight.regular,
                      color: palette.textTertiary,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Where Kapy shows while a call is on: two small pictures of a screen,
/// the top edge and the top right corner, the chosen one ringed.
class _MeetingPlaceRow extends StatelessWidget {
  const _MeetingPlaceRow({
    required this.selected,
    required this.onSelected,
    this.onReset,
  });

  final MeetingPlace selected;
  final ValueChanged<MeetingPlace> onSelected;
  final VoidCallback? onReset;

  /// Narrower than this, the pictures go under the words.
  static const double _sideBySide = 520;

  @override
  Widget build(BuildContext context) {
    final pictures = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final place in MeetingPlace.values) ...[
          if (place != MeetingPlace.values.first) const SizedBox(width: 16),
          _MeetingPlaceChoice(
            place: place,
            selected: place == selected,
            onTap: () => onSelected(place),
          ),
        ],
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final under = constraints.maxWidth < _sideBySide;
        return SettingsRow(
          title: 'Where Kapy shows',
          onReset: onReset,
          trailing: under
              ? null
              : Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: pictures,
                ),
          below: under
              ? Align(alignment: Alignment.centerLeft, child: pictures)
              : null,
        );
      },
    );
  }
}

class _MeetingPlaceChoice extends StatelessWidget {
  const _MeetingPlaceChoice({
    required this.place,
    required this.selected,
    required this.onTap,
  });

  final MeetingPlace place;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final label = _MeetingsSection._placeLabel(place);
    final quiet = chromeStyle(
      size: SettingsMetrics.subtitleSize - 0.5,
      line: SettingsMetrics.subtitleLine,
      weight: AppWeight.regular,
      color: palette.textTertiary,
    );
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      label: label,
      child: InkWell(
        key: ValueKey('meeting-place-${place.name}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: ExcludeSemantics(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // The ring shares the picture's centre: its 2 and the 3 inside
              // it round the picture's 7.
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: selected ? palette.accentFill : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: _MeetingScreenPicture(place: place),
              ),
              const SizedBox(height: 6),
              // As wide as the picture, so a long label wraps under it.
              SizedBox(
                width: _MeetingScreenPicture.width + 10,
                child: Column(
                  children: [
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: chromeStyle(
                        size: SettingsMetrics.subtitleSize + 0.5,
                        line: SettingsMetrics.subtitleLine,
                        weight: selected ? AppWeight.medium : AppWeight.regular,
                        color: selected
                            ? palette.textPrimary
                            : palette.textSecondary,
                      ),
                    ),
                    // Default stays under the top edge whichever is chosen,
                    // as it does beside Ask me; the corner keeps the same
                    // height.
                    Text(
                      place == MeetingPlace.topEdge ? 'Default' : '',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: quiet,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A screen in miniature: the menu bar, a window, and Kapy where [place]
/// puts it.
class _MeetingScreenPicture extends StatelessWidget {
  const _MeetingScreenPicture({required this.place});

  static const double width = 132;
  static const double height = 84;

  final MeetingPlace place;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final dark = palette.brightness == Brightness.dark;
    final desk = dark ? const Color(0xFF636367) : const Color(0xFFE9E9E9);
    final bar = dark ? const Color(0xFF636367) : const Color(0xFFDCDCDC);
    final window = dark ? const Color(0xFF48484A) : const Color(0xFFFFFFFF);
    // In dark, an edge keeps the pill apart from the window it overlaps.
    final edge = dark ? Border.all(color: const Color(0x1FFFFFFF)) : null;
    const kapy = Color(0xFF0B0B0C);
    const line = Color(0xFF5A5A5E);
    const red = Color(0xFFE5484D);
    Widget dot() => Container(
      width: 4,
      height: 4,
      decoration: const BoxDecoration(color: red, shape: BoxShape.circle),
    );
    Widget stroke(double width) => Container(
      width: width,
      height: 3,
      decoration: BoxDecoration(
        color: line,
        borderRadius: BorderRadius.circular(2),
      ),
    );
    return Container(
      width: width,
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: desk,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: palette.separator, width: 0.5),
      ),
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            right: 0,
            height: 8,
            child: ColoredBox(color: bar),
          ),
          Positioned(
            left: 14,
            top: 18,
            width: 104,
            height: 56,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: window,
                borderRadius: BorderRadius.circular(4),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x1A000000),
                    blurRadius: 3,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
            ),
          ),
          if (place == MeetingPlace.topEdge)
            Positioned(
              left: 43,
              top: 0,
              width: 46,
              height: 13,
              child: Container(
                decoration: BoxDecoration(
                  color: kapy,
                  border: edge,
                  borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(7),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [dot(), const SizedBox(width: 3), stroke(22)],
                ),
              ),
            )
          else
            Positioned(
              right: 6,
              top: 12,
              width: 44,
              height: 22,
              child: Container(
                padding: const EdgeInsets.only(left: 5),
                decoration: BoxDecoration(
                  color: kapy,
                  border: edge,
                  borderRadius: BorderRadius.circular(5),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x40000000),
                      blurRadius: 6,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  children: [dot(), const SizedBox(width: 3), stroke(24)],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// An app that has used the microphone: its own icon, its name, when it last
/// did, and whether its calls count.
class _MeetingAppRow extends StatefulWidget {
  const _MeetingAppRow({
    super.key,
    required this.app,
    required this.used,
    required this.icon,
    required this.onChanged,
  });

  final MeetingApp app;
  final String used;
  final Future<Uint8List?> Function(String appId)? icon;
  final ValueChanged<bool> onChanged;

  @override
  State<_MeetingAppRow> createState() => _MeetingAppRowState();
}

class _MeetingAppRowState extends State<_MeetingAppRow> {
  static final Map<String, Uint8List?> _icons = {};
  Uint8List? _icon;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_MeetingAppRow old) {
    super.didUpdateWidget(old);
    if (old.app.id != widget.app.id) _load();
  }

  void _load() {
    final id = widget.app.id;
    _icon = _icons[id];
    final icon = widget.icon;
    if (icon == null || _icons.containsKey(id)) return;
    unawaited(() async {
      Uint8List? png;
      try {
        png = await icon(id);
      } catch (_) {
        png = null;
      }
      _icons[id] = png;
      if (mounted && widget.app.id == id) setState(() => _icon = png);
    }());
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final icon = _icon;
    return SettingsToggleRow(
      title: widget.app.name,
      value: widget.app.on,
      onChanged: widget.onChanged,
      leading: SizedBox.square(
        dimension: 20,
        child: icon == null
            ? DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.controlBackground,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: palette.controlBorder, width: 0.5),
                ),
              )
            : Image.memory(icon, width: 20, height: 20, gaplessPlayback: true),
      ),
      trailing: widget.used.isEmpty
          ? null
          : Text(
              widget.used,
              style: chromeStyle(
                size: SettingsMetrics.subtitleSize,
                line: SettingsMetrics.subtitleLine,
                weight: AppWeight.regular,
                color: palette.textTertiary,
              ),
            ),
    );
  }
}
