import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../calendar/calendar_http.dart';
import '../calendar/change_events_in_build.dart';
import '../calendar/calendar_model.dart';
import '../calendar/calendar_oauth.dart';
import '../calendar/calendar_prefs.dart';
import '../calendar/calendar_source.dart';
import '../core/haptics.dart';
import '../core/keyring.dart';
import '../core/permissions.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../sync/device_name.dart';
import 'context_menu.dart';
import 'reminders/reminder_scope.dart';
import 'settings/settings_sections.dart';
import 'settings_rows.dart';
import 'settings_search.dart';

/// Hands the window's calendars to whatever shows them: Settings now, the
/// panel and the Calendar page later.
class CalendarScope extends InheritedNotifier<CalendarSource> {
  const CalendarScope({
    super.key,
    required CalendarSource source,
    required super.child,
  }) : super(notifier: source);

  static CalendarSource? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CalendarScope>()?.notifier;

  /// The source without listening to it, for a question asked outside a
  /// build: whether there are calendars at all.
  static CalendarSource? peek(BuildContext context) =>
      context.getInheritedWidgetOfExactType<CalendarScope>()?.notifier;
}

/// Where the device's own calendars come from, under their name.
String get _deviceSources => AppPlatform.isAndroid
    ? 'Google and your other accounts'
    : AppPlatform.isIOS
    ? 'iCloud and the accounts in Settings'
    : 'iCloud and the accounts in System Settings';

/// The region line under Show (F12): "Week start and clock follow this
/// Mac's region.", or this PC's, this iPhone's, this iPad's, this phone's,
/// this tablet's or this computer's.
String get regionCaption =>
    "Week start and clock follow this ${AppPlatform.isWindows ? 'PC' : thisDeviceWord}'s region.";

/// What Google's page asks while it's open: its two boxes start unticked,
/// and nothing is read without them.
const String googleBoxesHint = "Tick both boxes on Google's page";

/// Why a connect stopped, in the words Settings and the first run show.
String calendarConnectWords(CalendarAuthProblem problem) => switch (problem) {
  CalendarAuthProblem.refused =>
    "Access wasn't allowed, so nothing was connected.",
  CalendarAuthProblem.needsAdmin =>
    'Your work account needs your IT admin to allow Kapy Notes first.',
  CalendarAuthProblem.missingAccess =>
    'Kapy Notes needs to see your calendars and events. Try again and '
        "tick both boxes on Google's page.",
  CalendarAuthProblem.offline =>
    "Couldn't connect. Check your internet connection and try again.",
  CalendarAuthProblem.cancelled ||
  CalendarAuthProblem.needsReconnecting ||
  CalendarAuthProblem.failed => "That didn't connect. Try again.",
};

const String _accounts = 'Accounts';
const String _show = 'Show';
const String _meetingNotes = 'Meeting notes';

/// Where Kapy's icon lives on this computer, as Settings names it.
String get _trayPlace => AppPlatform.isMacOS
    ? 'Menu bar'
    : AppPlatform.isWindows
    ? 'Notification area'
    : 'System tray';

/// When a meeting reminds, as Settings offers it: "At the start",
/// "10 minutes before", "1 hour before".
String meetingLeadLabel(Duration lead) {
  if (lead == Duration.zero) return 'At the start';
  final minutes = lead.inMinutes;
  if (minutes % 60 == 0) {
    final hours = minutes ~/ 60;
    return '$hours ${hours == 1 ? 'hour' : 'hours'} before';
  }
  return '$minutes ${minutes == 1 ? 'minute' : 'minutes'} before';
}

/// How long before an event starts it shows by Kapy's icon, as Settings
/// offers it: "A day before", "3 hours before", "15 minutes before".
String menuBarAppearsLabel(Duration appears) =>
    appears == const Duration(hours: 24)
    ? 'A day before'
    : meetingLeadLabel(appears);

/// What settings search finds in Calendars.
List<SettingsSearchEntry<SettingsSection>> calendarSearchEntries(
  CalendarSource source,
) {
  const words = ['calendar', 'meetings', 'events'];
  SettingsSearchEntry<SettingsSection> entry(
    String title, {
    required String target,
    required String group,
    String? value,
    List<String> keywords = const [],
  }) => SettingsSearchEntry(
    section: SettingsSection.calendars,
    sectionLabel: SettingsSection.calendars.label,
    title: title,
    icon: SettingsSection.calendars.icon,
    target: target,
    group: group,
    value: value,
    keywords: [...keywords, ...words],
  );
  String onOff(bool on) => on ? 'On' : 'Off';
  final prefs = source.prefs;
  return [
    if (source.device case final device?)
      entry(
        device.kind.label,
        target: 'calendars-apple',
        group: onThisDevice,
        value: onOff(prefs.deviceCalendarsOn),
        keywords: const [
          'iCloud',
          'Mac',
          'iPhone',
          'iPad',
          'phone',
          'tablet',
          'Google',
        ],
      ),
    if (source.providers.isNotEmpty || source.accounts.isNotEmpty)
      entry(
        'Add an account',
        target: 'calendars-accounts',
        group: _accounts,
        keywords: [
          for (final provider in source.providers) provider.kind.label,
          for (final account in source.accounts) account.kind.label,
          'connect',
          'Microsoft',
          'Google',
        ],
      ),
    entry(
      'All-day events',
      target: 'calendars-all-day',
      group: _show,
      value: onOff(prefs.allDayEvents),
    ),
    entry(
      'Meetings you declined',
      target: 'calendars-declined',
      group: _show,
      value: onOff(prefs.declinedMeetings),
    ),
    if (AppPlatform.isDesktop)
      entry(
        'Upcoming meetings',
        target: 'calendars-menu-bar',
        group: _trayPlace,
        value: prefs.menuBarMeetings.label,
        keywords: const [
          'menu bar',
          'tray',
          'notification area',
          'countdown',
          'next meeting',
          'screen sharing',
        ],
      ),
    if (AppPlatform.isDesktop &&
        prefs.menuBarMeetings != MenuBarMeetings.off) ...[
      entry(
        'Only meetings with other people',
        target: 'calendars-menu-bar-others',
        group: _trayPlace,
        value: onOff(prefs.menuBarOnlyWithOthers),
        keywords: const ['menu bar', 'tray', 'events'],
      ),
      entry(
        'Appears',
        target: 'calendars-menu-bar-appears',
        group: _trayPlace,
        value: menuBarAppearsLabel(prefs.menuBarAppears),
        keywords: const ['menu bar', 'tray', 'countdown', 'before'],
      ),
      entry(
        'Time left once it starts',
        target: 'calendars-menu-bar-left',
        group: _trayPlace,
        value: onOff(prefs.menuBarTimeLeft),
        keywords: const ['menu bar', 'tray', 'countdown', 'left', 'running'],
      ),
    ],
    entry(
      'Put the time and people in the note',
      target: 'calendars-meeting-details',
      group: _meetingNotes,
      value: onOff(prefs.meetingDetails),
      keywords: const ['attendees'],
    ),
    entry(
      'Link earlier notes with the same people',
      target: 'calendars-link-earlier',
      group: _meetingNotes,
      value: onOff(prefs.linkEarlierNotes),
    ),
    entry(
      'Remind me to take notes',
      target: 'calendars-meeting-start',
      group: _meetingNotes,
      value: prefs.meetingReminders
          ? meetingLeadLabel(prefs.meetingLead)
          : onOff(false),
      keywords: const [
        'reminder',
        'notification',
        'meeting starts',
        'before',
        'minutes',
        'early',
      ],
    ),
  ];
}

/// Settings › Calendars: the device's own calendars, the connected Google and
/// Outlook accounts with their calendars, what's shown, and how meeting
/// notes start.
class CalendarsPane extends StatefulWidget {
  const CalendarsPane({super.key, this.keepRunning, this.keepsRunning = true});

  /// Shows General's Keep running, for Linux's can't-remind line and the
  /// upcoming meetings' note.
  final VoidCallback? keepRunning;

  /// Whether Kapy Notes keeps running in the menu bar or tray, where the
  /// upcoming meetings show.
  final bool keepsRunning;

  @override
  State<CalendarsPane> createState() => _CalendarsPaneState();
}

class _CalendarsPaneState extends State<CalendarsPane> {
  CalendarSource? _source;

  /// The calendar whose colours are spread out to pick from.
  String? _picking;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final source = CalendarScope.maybeOf(context);
    if (identical(source, _source)) return;
    _source?.close(events: false);
    _source = source?..open(events: false);
  }

  @override
  void dispose() {
    _source?.close(events: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = CalendarScope.maybeOf(context);
    if (source == null) return const SizedBox.shrink();
    final prefs = source.prefs;
    final gap = SizedBox(height: SettingsMetrics.groupGap);
    final error = context.palette.dangerText;
    final connectProblem = source.connectProblem;
    final showAccounts =
        source.accounts.isNotEmpty || source.providers.isNotEmpty;
    return Column(
      key: const ValueKey('calendars-pane'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (source.device != null) ...[
          SettingsLabel(onThisDevice),
          SettingsGroup(
            children: [
              _deviceRow(source),
              ..._calendarRows(source, _grouped(source.deviceCalendars)),
            ],
          ),
          if (_deviceRefused(source))
            SettingsNote(
              key: const ValueKey('calendars-apple-refused'),
              "Kapy Notes isn't allowed to see your calendars.",
              link: AppPlatform.isMacOS
                  ? 'Open System Settings'
                  : 'Open Settings',
              linkKey: const ValueKey('calendars-apple-open-settings'),
              onLink: () => unawaited(source.openDeviceSettings()),
            )
          else if (AppPlatform.isMacOS && source.providers.isNotEmpty)
            SettingsNote(
              'Windows and Linux connect '
              '${source.providers.map((p) => p.kind.label).join(' or ')} '
              'below.',
            ),
          gap,
        ],
        if (showAccounts) ...[
          const SettingsLabel(_accounts),
          SettingsGroup(
            children: [
              for (final account in source.accounts) ...[
                _AccountRow(
                  key: ValueKey('calendars-account-${account.key}'),
                  account: account,
                  problem: source.problemOf(account),
                  onReconnect:
                      source.connecting == null &&
                          source.providers.any((p) => p.kind == account.kind)
                      ? () => unawaited(source.connect(account.kind))
                      : null,
                  onRemove: () => unawaited(source.remove(account)),
                ),
                ..._calendarRows(source, source.calendarsOf(account)),
              ],
              if (source.providers.isNotEmpty) _addRow(source),
            ],
          ),
          if (source.keyringMissing) const SettingsNote(KeyringNotice.connect),
          if (connectProblem != null)
            SettingsNote(
              key: const ValueKey('calendars-connect-problem'),
              calendarConnectWords(connectProblem),
              color: error,
            ),
          gap,
        ],
        const SettingsLabel(_show),
        SettingsGroup(
          children: [
            SettingsToggleRow(
              key: const ValueKey('calendars-all-day'),
              title: 'All-day events',
              value: prefs.allDayEvents,
              onChanged: (on) => prefs.allDayEvents = on,
            ),
            SettingsToggleRow(
              key: const ValueKey('calendars-declined'),
              title: 'Meetings you declined',
              value: prefs.declinedMeetings,
              onChanged: (on) => prefs.declinedMeetings = on,
            ),
          ],
        ),
        SettingsNote(regionCaption, key: const ValueKey('calendars-region')),
        gap,
        if (AppPlatform.isDesktop) ...[
          SettingsLabel(_trayPlace),
          SettingsGroup(
            children: [
              SettingsRow(
                key: const ValueKey('calendars-menu-bar'),
                title: 'Upcoming meetings',
                wide: true,
                trailing: Builder(
                  builder: (button) => SettingsMenuButton(
                    key: const ValueKey('calendars-menu-bar-button'),
                    label: prefs.menuBarMeetings.label,
                    onPressed: () => unawaited(
                      _choose(
                        button,
                        keyPrefix: 'calendars-menu-bar',
                        values: MenuBarMeetings.values,
                        chosen: prefs.menuBarMeetings,
                        name: (shown) => shown.name,
                        label: (shown) => shown.label,
                        onChosen: (shown) => prefs.menuBarMeetings = shown,
                      ),
                    ),
                  ),
                ),
              ),
              if (prefs.menuBarMeetings != MenuBarMeetings.off)
                ..._menuBarChoices(source, prefs),
            ],
          ),
          if (prefs.menuBarMeetings != MenuBarMeetings.off &&
              _menuBarCalendars(source, prefs).isNotEmpty)
            const SettingsNote(
              key: ValueKey('calendars-menu-bar-calendars-note'),
              'Only calendars that are on in Kapy Notes are listed.',
            ),
          if (!widget.keepsRunning &&
              prefs.menuBarMeetings != MenuBarMeetings.off)
            SettingsNote(
              key: const ValueKey('calendars-menu-bar-keep-running'),
              'Shows only while Kapy Notes keeps running in the '
              '${_trayPlace.toLowerCase()}.',
              link: widget.keepRunning == null ? null : 'Keep running',
              linkKey: const ValueKey('calendars-menu-bar-keep-running-link'),
              onLink: widget.keepRunning,
            ),
          gap,
        ],
        const SettingsLabel(_meetingNotes),
        SettingsGroup(
          children: [
            SettingsToggleRow(
              key: const ValueKey('calendars-meeting-details'),
              title: 'Put the time and people in the note',
              value: prefs.meetingDetails,
              onChanged: (on) => prefs.meetingDetails = on,
            ),
            SettingsToggleRow(
              key: const ValueKey('calendars-link-earlier'),
              title: 'Link earlier notes with the same people',
              value: prefs.linkEarlierNotes,
              onChanged: (on) => prefs.linkEarlierNotes = on,
            ),
            SettingsToggleRow(
              key: const ValueKey('calendars-meeting-start'),
              title: 'Remind me to take notes',
              value: prefs.meetingReminders,
              onChanged: (on) {
                prefs.meetingReminders = on;
                if (on) ReminderScope.maybeOf(context)?.askPermission();
              },
            ),
            if (prefs.meetingReminders)
              SettingsRow(
                key: const ValueKey('calendars-meeting-lead'),
                title: 'When',
                trailing: Builder(
                  builder: (button) => SettingsMenuButton(
                    key: const ValueKey('calendars-meeting-lead-button'),
                    label: meetingLeadLabel(prefs.meetingLead),
                    onPressed: () => unawaited(_chooseLead(button, prefs)),
                  ),
                ),
              ),
          ],
        ),
        if (prefs.meetingReminders)
          if (ReminderScope.maybeOf(context) case final reminders?
              when reminders.cantRemind)
            if (reminders.notice(
                  leave: () {},
                  keepRunning: widget.keepRunning,
                  synced: false,
                )
                case final notice?)
              SettingsNotice(
                key: const ValueKey('calendars-meeting-start-cant-remind'),
                notice,
              ),
        SettingsNote(
          changeEventsInBuild
              ? 'Kapy Notes changes an event only when you do, and asks the '
                    'first time.'
              : 'Kapy Notes only reads your calendars and never changes them.',
        ),
      ],
    );
  }

  static const double _leadMenuWidth = 200;

  /// The calendars that are on in Kapy Notes, the ones the icon can show.
  List<CalendarInfo> _menuBarCalendars(
    CalendarSource source,
    CalendarPrefs prefs,
  ) {
    final deviceOn =
        source.prefs.deviceCalendarsOn &&
        source.deviceAccess == PermissionState.allowed;
    return [
      if (source.device != null && deviceOn)
        for (final calendar in source.deviceCalendars)
          if (prefs.isShown(calendar)) calendar,
      for (final account in source.accounts)
        for (final calendar in source.calendarsOf(account))
          if (prefs.isShown(calendar)) calendar,
    ];
  }

  /// The calendars that are on in Kapy Notes, each with its tick for the
  /// icon, then what else decides what shows there.
  List<Widget> _menuBarChoices(CalendarSource source, CalendarPrefs prefs) {
    final calendars = _menuBarCalendars(source, prefs);
    final ticked = calendars.where(prefs.inMenuBar).length;
    final palette = context.palette;
    return [
      if (calendars.isNotEmpty) ...[
        SettingsRow(
          key: const ValueKey('calendars-menu-bar-calendars'),
          title: 'Calendars',
          trailing: Text(
            '$ticked of ${calendars.length}',
            style: chromeStyle(
              size: SettingsMetrics.titleSize,
              line: SettingsMetrics.titleLine,
              weight: AppWeight.regular,
              color: palette.textTertiary,
            ),
          ),
        ),
        for (final calendar in calendars)
          _MenuBarCalendarRow(
            key: ValueKey('calendars-menu-bar-calendar-${calendar.key}'),
            name: calendar.name,
            ticked: prefs.inMenuBar(calendar),
            color: prefs.colorOf(calendar) ?? palette.textTertiary,
            onToggle: () =>
                prefs.setInMenuBar(calendar, !prefs.inMenuBar(calendar)),
          ),
      ],
      SettingsToggleRow(
        key: const ValueKey('calendars-menu-bar-others'),
        title: 'Only meetings with other people',
        value: prefs.menuBarOnlyWithOthers,
        onChanged: (on) => prefs.menuBarOnlyWithOthers = on,
      ),
      SettingsRow(
        key: const ValueKey('calendars-menu-bar-appears'),
        title: 'Appears',
        wide: true,
        trailing: Builder(
          builder: (button) => SettingsMenuButton(
            key: const ValueKey('calendars-menu-bar-appears-button'),
            label: menuBarAppearsLabel(prefs.menuBarAppears),
            onPressed: () => unawaited(
              _choose(
                button,
                keyPrefix: 'calendars-menu-bar-appears',
                values: menuBarAppearances,
                chosen: prefs.menuBarAppears,
                name: (appears) => '${appears.inMinutes}',
                label: menuBarAppearsLabel,
                onChosen: (appears) => prefs.menuBarAppears = appears,
              ),
            ),
          ),
        ),
      ),
      SettingsToggleRow(
        key: const ValueKey('calendars-menu-bar-left'),
        title: 'Time left once it starts',
        value: prefs.menuBarTimeLeft,
        onChanged: (on) => prefs.menuBarTimeLeft = on,
      ),
    ];
  }

  /// A menu of [values] under [button], lined up with its end, the
  /// [chosen] one ticked. Each item's key is [keyPrefix], a dash and its
  /// [name].
  Future<void> _choose<T extends Object>(
    BuildContext button, {
    required String keyPrefix,
    required List<T> values,
    required T chosen,
    required String Function(T value) name,
    required String Function(T value) label,
    required ValueChanged<T> onChosen,
  }) async {
    final box = button.findRenderObject() as RenderBox?;
    if (box == null) return;
    final palette = context.palette;
    final picked = await showKapyContextMenu<T>(
      context: button,
      globalPosition: box.localToGlobal(
        Offset(box.size.width - _leadMenuWidth, box.size.height + 4),
      ),
      minWidth: _leadMenuWidth,
      items: [
        for (final value in values)
          PopupMenuItem(
            key: ValueKey('$keyPrefix-${name(value)}'),
            value: value,
            height: AppControlMetrics.menuRow(touch: 34),
            child: Row(
              children: [
                SizedBox(
                  width: 14,
                  child: value == chosen
                      ? KapyIcon(
                          KapyIcons.checkRounded,
                          size: 14,
                          color: palette.textPrimary,
                        )
                      : null,
                ),
                const SizedBox(width: 8),
                Text(
                  label(value),
                  style: TextRole.control.inColor(
                    palette.textPrimary,
                    touch: false,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    if (picked != null) onChosen(picked);
  }

  /// The menu of when a meeting reminds, under its button, lined up with
  /// its end.
  Future<void> _chooseLead(BuildContext button, CalendarPrefs prefs) async {
    final box = button.findRenderObject() as RenderBox?;
    if (box == null) return;
    final palette = context.palette;
    final chosen = await showKapyContextMenu<Duration>(
      context: button,
      globalPosition: box.localToGlobal(
        Offset(box.size.width - _leadMenuWidth, box.size.height + 4),
      ),
      minWidth: _leadMenuWidth,
      items: [
        for (final lead in meetingLeads)
          PopupMenuItem(
            key: ValueKey('calendars-meeting-lead-${lead.inMinutes}'),
            value: lead,
            height: AppControlMetrics.menuRow(touch: 34),
            child: Row(
              children: [
                SizedBox(
                  width: 14,
                  child: lead == prefs.meetingLead
                      ? KapyIcon(
                          KapyIcons.checkRounded,
                          size: 14,
                          color: palette.textPrimary,
                        )
                      : null,
                ),
                const SizedBox(width: 8),
                Text(
                  meetingLeadLabel(lead),
                  style: TextRole.control.inColor(
                    palette.textPrimary,
                    touch: false,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    if (chosen != null) prefs.meetingLead = chosen;
  }

  bool _deviceRefused(CalendarSource source) =>
      source.deviceAccess == PermissionState.denied ||
      source.deviceAccess == PermissionState.restricted;

  Widget _deviceRow(CalendarSource source) {
    final on =
        source.prefs.deviceCalendarsOn &&
        source.deviceAccess == PermissionState.allowed;
    final restricted = source.deviceAccess == PermissionState.restricted;
    return _HeadRow(
      key: const ValueKey('calendars-apple'),
      title: source.device!.kind.label,
      subtitle: _deviceSources,
      toggled: on,
      onTap: restricted || !source.loaded
          ? null
          : () => unawaited(source.setDeviceCalendars(!on)),
      trailing: ExcludeSemantics(
        child: SettingsSwitch(value: on, enabled: !restricted),
      ),
    );
  }

  /// The device's calendars under the account Settings files them in,
  /// in Calendar's own order, the account named only when there's more than
  /// one.
  List<Object> _grouped(List<CalendarInfo> calendars) {
    final groups = <String, List<CalendarInfo>>{};
    for (final calendar in calendars) {
      (groups[calendar.group ?? ''] ??= []).add(calendar);
    }
    if (groups.length < 2) return calendars;
    return [
      for (final MapEntry(:key, :value) in groups.entries) ...[key, ...value],
    ];
  }

  List<Widget> _calendarRows(CalendarSource source, List<Object> items) => [
    for (final item in items)
      if (item is CalendarInfo)
        _CalendarRow(
          key: ValueKey('calendars-calendar-${item.key}'),
          name: item.name,
          shown: source.prefs.isShown(item),
          color: source.prefs.colorOf(item) ?? context.palette.textTertiary,
          picking: _picking == item.key,
          onToggle: () => source.setShown(item, !source.prefs.isShown(item)),
          onPick: () =>
              setState(() => _picking = _picking == item.key ? null : item.key),
          onColor: (color) {
            source.prefs.setColor(item, color);
            setState(() => _picking = null);
          },
        )
      else if (item is String && item.isNotEmpty)
        _GroupRow(item),
  ];

  Widget _addRow(CalendarSource source) {
    final connecting = source.connecting;
    final buttons = [
      for (final provider in source.providers)
        SettingsRowButton(
          key: ValueKey('calendars-connect-${provider.kind.name}'),
          label: provider.kind.label,
          onPressed: () => unawaited(source.connect(provider.kind)),
        ),
    ];
    // A phone has no room for two buttons beside the words, so they go
    // under them.
    if (connecting == null && buttons.length > 1 && AppPlatform.isMobile) {
      return Padding(
        key: const ValueKey('calendars-accounts'),
        padding: EdgeInsets.fromLTRB(
          SettingsMetrics.inset,
          12,
          SettingsMetrics.inset,
          12,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            const SettingsRowCopy(
              title: 'Add an account',
              titleWeight: AppWeight.regular,
            ),
            Wrap(spacing: 6, runSpacing: 6, children: buttons),
          ],
        ),
      );
    }
    return _HeadRow(
      key: const ValueKey('calendars-accounts'),
      title: 'Add an account',
      subtitle: switch (connecting) {
        null => null,
        CalendarKind.google => googleBoxesHint,
        _ => 'Finish connecting ${connecting.label} in your browser',
      },
      weight: AppWeight.regular,
      buttons: true,
      trailing: connecting != null
          ? SettingsRowButton(
              key: const ValueKey('calendars-connect-cancel'),
              label: 'Cancel',
              onPressed: () => unawaited(source.cancelConnect()),
            )
          : Wrap(spacing: 6, runSpacing: 6, children: buttons),
    );
  }
}

/// A row that leads a list of calendars: its name a little heavier. With
/// [buttons], they go under the words where, beside them, the words would
/// not fit whole, as in a narrow window or with large text.
class _HeadRow extends StatelessWidget {
  const _HeadRow({
    super.key,
    required this.title,
    required this.trailing,
    this.subtitle,
    this.onTap,
    this.toggled,
    this.weight = AppWeight.medium,
    this.buttons = false,
  });

  final String title;
  final String? subtitle;
  final Widget trailing;
  final VoidCallback? onTap;
  final bool? toggled;
  final double weight;
  final bool buttons;

  @override
  Widget build(BuildContext context) {
    final subtitle = this.subtitle;
    final copy = SettingsRowCopy(
      title: title,
      subtitle: subtitle,
      titleWeight: weight,
      maxSubtitleLines: buttons ? null : 1,
    );
    final row = Container(
      constraints: BoxConstraints(
        minHeight: subtitle == null
            ? SettingsMetrics.minRowHeight
            : SettingsMetrics.describedRowHeight,
      ),
      alignment: buttons ? AlignmentDirectional.centerStart : null,
      padding: EdgeInsets.symmetric(
        horizontal: SettingsMetrics.inset,
        vertical: subtitle != null
            ? 8
            : buttons
            ? 6
            : 0,
      ),
      child: buttons
          ? OverflowBar(
              spacing: SettingsMetrics.gap,
              overflowSpacing: 8,
              alignment: MainAxisAlignment.spaceBetween,
              children: [copy, trailing],
            )
          : Row(
              children: [
                Expanded(child: copy),
                SizedBox(width: SettingsMetrics.gap),
                trailing,
              ],
            ),
    );
    final onTap = this.onTap;
    final toggled = this.toggled;
    if (toggled == null) return row;
    return Semantics(
      toggled: toggled,
      button: true,
      enabled: onTap != null,
      label: title,
      child: onTap == null
          ? row
          : InkWell(
              onTap: () {
                onTap();
                Haptics.switched();
              },
              hoverColor: context.palette.hoverWash,
              child: row,
            ),
    );
  }
}

/// A connected account: its name, the address it signed in with, and the
/// way to remove it, or to sign in again when it stopped working.
class _AccountRow extends StatelessWidget {
  const _AccountRow({
    super.key,
    required this.account,
    required this.problem,
    required this.onReconnect,
    required this.onRemove,
  });

  final CalendarAccount account;
  final CalendarReadProblem? problem;
  final VoidCallback? onReconnect;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final label = account.label.isEmpty ? null : account.label;
    final said = switch (problem) {
      CalendarReadProblem.needsReconnecting => 'Signed out',
      CalendarReadProblem.notAllowed => "Can't read its calendars",
      CalendarReadProblem.offline || null => null,
    };
    final subtitle = [?label, ?said].join(' · ');
    return _HeadRow(
      title: account.kind.label,
      subtitle: subtitle.isEmpty ? null : subtitle,
      buttons: true,
      trailing: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          if (problem == CalendarReadProblem.needsReconnecting)
            SettingsRowButton(
              key: ValueKey('calendars-reconnect-${account.key}'),
              label: 'Reconnect',
              prominent: true,
              onPressed: onReconnect,
            ),
          SettingsRowButton(
            key: ValueKey('calendars-remove-${account.key}'),
            label: 'Remove',
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

/// The name of the account a run of the Mac's calendars is filed under.
class _GroupRow extends StatelessWidget {
  const _GroupRow(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 30),
    alignment: Alignment.centerLeft,
    padding: EdgeInsets.only(
      left: SettingsMetrics.inset + 24,
      right: SettingsMetrics.inset,
    ),
    child: Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: chromeStyle(
        size: SettingsMetrics.subtitleSize,
        line: SettingsMetrics.subtitleLine,
        weight: AppWeight.regular,
        color: context.palette.textTertiary,
      ),
    ),
  );
}

/// One calendar: a box in its colour that says whether it's shown, its
/// name, and its colour, which opens into the colours to pick from.
class _CalendarRow extends StatelessWidget {
  const _CalendarRow({
    super.key,
    required this.name,
    required this.shown,
    required this.color,
    required this.picking,
    required this.onToggle,
    required this.onPick,
    required this.onColor,
  });

  final String name;
  final bool shown;
  final Color color;
  final bool picking;
  final VoidCallback onToggle;
  final VoidCallback onPick;
  final ValueChanged<Color> onColor;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      checked: shown,
      child: InkWell(
        onTap: onToggle,
        hoverColor: palette.hoverWash,
        child: Container(
          constraints: BoxConstraints(minHeight: SettingsMetrics.minRowHeight),
          padding: EdgeInsets.only(
            left: SettingsMetrics.inset + 24,
            right: SettingsMetrics.inset,
          ),
          child: Row(
            children: [
              _ShownBox(shown: shown, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: chromeStyle(
                    size: SettingsMetrics.titleSize,
                    line: SettingsMetrics.titleLine,
                    weight: AppWeight.regular,
                    color: shown ? palette.textPrimary : palette.textSecondary,
                  ),
                ),
              ),
              SizedBox(width: SettingsMetrics.gap),
              if (picking)
                _Swatches(selected: color, onColor: onColor)
              else
                _ColorButton(color: color, name: name, onPressed: onPick),
            ],
          ),
        ),
      ),
    );
  }
}

/// A calendar that's on in Kapy Notes, with its tick for whether it counts
/// by Kapy's icon. Its colour is picked above, with the calendar.
class _MenuBarCalendarRow extends StatelessWidget {
  const _MenuBarCalendarRow({
    super.key,
    required this.name,
    required this.ticked,
    required this.color,
    required this.onToggle,
  });

  final String name;
  final bool ticked;
  final Color color;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      checked: ticked,
      child: InkWell(
        onTap: onToggle,
        hoverColor: palette.hoverWash,
        child: Container(
          constraints: BoxConstraints(minHeight: SettingsMetrics.minRowHeight),
          padding: EdgeInsets.only(
            left: SettingsMetrics.inset + 24,
            right: SettingsMetrics.inset,
          ),
          child: Row(
            children: [
              _ShownBox(shown: ticked, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: chromeStyle(
                    size: SettingsMetrics.titleSize,
                    line: SettingsMetrics.titleLine,
                    weight: AppWeight.regular,
                    color: ticked ? palette.textPrimary : palette.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The box beside a calendar: filled in its colour with a tick when shown,
/// an outline in its colour when not.
class _ShownBox extends StatelessWidget {
  const _ShownBox({required this.shown, required this.color});

  final bool shown;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 14,
    height: 14,
    decoration: BoxDecoration(
      color: shown ? color : null,
      borderRadius: BorderRadius.circular(4),
      border: shown ? null : Border.all(color: color, width: 1.3),
    ),
    child: shown
        ? const CustomPaint(painter: _TickPainter())
        : const SizedBox.shrink(),
  );
}

class _TickPainter extends CustomPainter {
  const _TickPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final scale = 10 / 24;
    final inset = (size.width - 10) / 2;
    final path = Path()
      ..moveTo(inset + 5 * scale, inset + 14 * scale)
      ..lineTo(inset + 8.5 * scale, inset + 17.5 * scale)
      ..lineTo(inset + 19 * scale, inset + 6.5 * scale);
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6 * scale
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_TickPainter oldDelegate) => false;
}

/// A calendar's colour as a dot, with a chevron saying it opens.
class _ColorButton extends StatelessWidget {
  const _ColorButton({
    required this.color,
    required this.name,
    required this.onPressed,
  });

  final Color color;
  final String name;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Colour for $name',
    child: InkResponse(
      onTap: onPressed,
      radius: 14,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Dot(color: color, size: 10),
            const SizedBox(width: 4),
            KapyIcon(
              KapyIcons.chevronDownRounded,
              size: 11,
              color: context.palette.textTertiary,
            ),
          ],
        ),
      ),
    ),
  );
}

/// The colours to pick from, the calendar's own ringed.
class _Swatches extends StatelessWidget {
  const _Swatches({required this.selected, required this.onColor});

  final Color selected;
  final ValueChanged<Color> onColor;

  @override
  Widget build(BuildContext context) {
    final card = context.palette.cardBackground;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final color in calendarColors) ...[
          if (color != calendarColors.first) const SizedBox(width: 8),
          Semantics(
            button: true,
            selected: color == selected,
            child: InkResponse(
              key: ValueKey('calendars-color-${color.toARGB32()}'),
              onTap: () => onColor(color),
              radius: 12,
              child: Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  boxShadow: color == selected
                      ? [
                          BoxShadow(color: color, spreadRadius: 3.5),
                          BoxShadow(color: card, spreadRadius: 2),
                        ]
                      : null,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}
