import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../billing/billing.dart';
import '../../billing/entitlements.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../speech/cloud_access.dart';
import '../../sync/account.dart';
import '../../sync/device_name.dart';
import '../billing/pro_sheet.dart';
import '../settings_rows.dart';

/// The plan, and what of it is used: one row for the plan with the way to Pro,
/// and one per allowance this account can spend, each with a pie.
///
/// The online allowances show only where they are open to this account, so a
/// free plan that runs everything on the device is not shown minutes it
/// cannot use; Free counts its notes instead.
class PlanGroup extends StatelessWidget {
  const PlanGroup({super.key, required this.account, this.cloudAccess});

  final Account account;
  final CloudAccess? cloudAccess;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: account,
    builder: (context, _) {
      final billing = account.billing;
      return ListenableBuilder(
        listenable: Listenable.merge([billing, cloudAccess, account.noteLimit]),
        builder: (context, _) => _contents(context, billing),
      );
    },
  );

  Widget _contents(BuildContext context, Billing? billing) {
    final current = billing?.entitlements;
    final failed = billing?.refreshFailed ?? false;
    final trialDays = (billing?.trialRunning ?? false)
        ? billing?.trialDaysLeft
        : null;
    final pro = current != null && (current.isPro || trialDays != null);
    final (title, value) = switch ((current, trialDays)) {
      (_, 1) => ('Pro trial', 'Ends today'),
      (_, final int days) => ('Pro trial', 'Ends in $days days'),
      (final Entitlements value, _) when value.isPro => ('Pro', 'Lifetime'),
      (Entitlements(), _) => ('Free plan', null),
      _ when failed => ('Plan unavailable', null),
      _ => ('Checking your plan', null),
    };
    final buysPro =
        billing != null &&
        billing.canPurchase &&
        current != null &&
        (!current.isPro || trialDays != null);
    final notes = account.noteLimit;
    final noteLimit = notes?.limit;
    final usage = current == null
        ? const <Widget>[]
        : [
            if (!pro && noteLimit != null)
              SettingsRow(
                key: const ValueKey('plan-note-usage'),
                title: 'Notes',
                trailing: _Usage(
                  used: notes!.count,
                  limit: noteLimit,
                  label: '${_count(notes.count)} of ${_count(noteLimit)}',
                ),
              ),
            if (pro && (cloudAccess?.cloudTranscriptionAllowed ?? true))
              SettingsRow(
                key: const ValueKey('plan-transcription-usage'),
                title: 'Online speech to text',
                trailing: _Usage(
                  used: current.speechSecondsUsedThisMonth,
                  limit: current.speechSecondsPerMonth,
                  label:
                      '${_minutes(current.speechSecondsUsedThisMonth)} of '
                      '${_minutes(current.speechSecondsPerMonth)} min',
                ),
              ),
            if (pro && (cloudAccess?.cloudSummariesAllowed ?? true))
              SettingsRow(
                key: const ValueKey('plan-summary-usage'),
                title: 'Online summaries',
                trailing: _Usage(
                  used: current.summaryGenerationsUsedThisMonth,
                  limit: current.summaryGenerationsPerMonth,
                  label:
                      '${_count(current.summaryGenerationsUsedThisMonth)} of '
                      '${_count(current.summaryGenerationsPerMonth)}',
                ),
              ),
            SettingsRow(
              key: const ValueKey('plan-storage-usage'),
              title: 'Storage',
              trailing: _Usage(
                used: current.storageUsedBytes,
                limit: current.storageBytes,
                label: _bytes(current.storageUsedBytes, current.storageBytes),
              ),
            ),
          ];
    final palette = context.palette;
    final valueStyle = chromeStyle(
      size: SettingsMetrics.titleSize,
      line: SettingsMetrics.titleLine,
      weight: AppWeight.regular,
      color: palette.textTertiary,
      tabular: true,
    );
    final note = switch (current) {
      _ when failed && current != null =>
        'Showing your last saved plan. Couldn’t reach Kapy cloud.',
      _ when failed => 'Couldn’t reach Kapy cloud.',
      null => null,
      final plan when trialDays != null =>
        'Then sync, sharing and online voice stop. ${_resetLine(plan)}',
      final plan when plan.isPro => _resetLine(plan),
      final plan => _freeLine(plan, noteLimit),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsLabel('Plan'),
        SettingsGroup(
          children: [
            SettingsRow(
              key: const ValueKey('plan-current'),
              title: title,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (value != null) Text(value, style: valueStyle),
                  if (value != null && (failed || buysPro))
                    const SizedBox(width: 10),
                  if (failed)
                    SettingsRowButton(
                      key: const ValueKey('plan-refresh'),
                      label: 'Try again',
                      onPressed: billing!.refreshing
                          ? null
                          : () => unawaited(billing.refresh()),
                    )
                  else if (buysPro)
                    SettingsRowButton(
                      key: const ValueKey('plan-get-pro'),
                      label: 'Get Pro',
                      prominent: true,
                      onPressed: () =>
                          unawaited(showProSheet(context, billing: billing)),
                    ),
                ],
              ),
            ),
            ...usage,
          ],
        ),
        if (note != null) SettingsNote(note),
      ],
    );
  }

  static String get _device =>
      'this ${AppPlatform.isWindows ? 'PC' : thisDeviceKind}';

  /// What Free gives, from the entitlements the server sent: everything on
  /// the device, online minutes only where the device has no engine, and
  /// sync and sharing left to Pro while they are.
  static String _freeLine(Entitlements plan, int? noteLimit) => [
    if (noteLimit != null) 'Free keeps ${_count(noteLimit)} notes.',
    plan.sync
        ? 'Voice notes and summaries run on $_device.'
        : 'Voice notes and summaries run on $_device, and sync and sharing '
              'come with Pro.',
    if (plan.speechSecondsPerMonth > 0)
      'Online speech to text covers a language $_device can’t do, for '
          '${_minutes(plan.speechSecondsPerMonth)} min a month.',
  ].join(' ');

  /// When the monthly allowances start again, and the minutes that don't.
  static String _resetLine(Entitlements plan) {
    final at = plan.speechResetsAt;
    final extra = plan.speechCreditSeconds;
    return [
      at == null
          ? 'Minutes and summaries start again each month, and rewriting a '
                'summary counts as one.'
          : 'Minutes and summaries start again on ${at.day} '
                '${_months[at.month - 1]}, and rewriting a summary counts as '
                'one.',
      extra > 0
          ? 'Your ${_minutes(extra)} extra minutes never run out.'
          : 'Extra minutes you buy never run out.',
    ].join(' ');
  }

  static const _months = [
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

  static String _minutes(int seconds) {
    final minutes = seconds / 60;
    return minutes == minutes.roundToDouble()
        ? _count(minutes.round())
        : minutes.toStringAsFixed(1);
  }

  static String _count(int value) => value.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );

  /// Both sides in the limit's unit, said once: "0.4 of 1 GB".
  static String _bytes(int used, int limit) {
    const mb = 1024 * 1024;
    const gb = mb * 1024;
    final (unit, name) = limit >= gb ? (gb, 'GB') : (mb, 'MB');
    String compact(double value) =>
        value >= 100 || value == value.roundToDouble()
        ? '${value.round()}'
        : value.toStringAsFixed(1);
    return '${compact(used / unit)} of ${compact(limit / unit)} $name';
  }
}

/// How much of an allowance is gone: the numbers, then the pie.
class _Usage extends StatelessWidget {
  const _Usage({required this.used, required this.limit, required this.label});

  final int used;
  final int limit;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        label,
        style: chromeStyle(
          size: SettingsMetrics.titleSize,
          line: SettingsMetrics.titleLine,
          weight: AppWeight.regular,
          color: context.palette.textSecondary,
          tabular: true,
        ),
      ),
      const SizedBox(width: 7),
      SettingsPie(fraction: limit <= 0 ? null : used / limit),
    ],
  );
}
