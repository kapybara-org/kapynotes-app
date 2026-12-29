import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/haptics.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../data/folders.dart';
import '../../export/importer.dart' as backup;
import '../../import/import_model.dart';
import '../../import/import_writer.dart';
import '../../import/task_lists.dart' show importedTaskMinute;
import '../../sync/device_name.dart' show thisDeviceWord, thisPhoneWord;
import '../clear_of_window_buttons.dart';
import '../fading_scroll.dart';
import '../reminders/reminder_time.dart' show minuteTime;
import '../settings_rows.dart' show SettingsSwitch;
import '../large_text.dart';
import '../sharing_sheet.dart';
import '../store_rating_scope.dart';

/// One screen of Import: what the frame shows above, beside and below it.
class ImportView {
  const ImportView({
    required this.title,
    required this.body,
    this.app,
    this.list,
    this.listOnly = false,
    this.back,
    this.toApps,
    this.close,
    this.footerNote,
    this.actions = const [],
  });

  final String title;
  final Widget body;

  /// The app whose mark goes beside a phone's title.
  final ImportApp? app;

  /// The list of apps beside the body, on a desktop.
  final Widget? list;

  /// Whether [list] takes the whole dialog, in a window too narrow for it
  /// beside the steps ([importOneColumn]).
  final bool listOnly;

  /// A phone's way back to the list.
  final VoidCallback? back;

  /// The way back to the apps from an app's steps that took the list's
  /// place in a narrow window, as Calendar's and Tasks' panes have
  /// (KAP-1055).
  final VoidCallback? toApps;

  /// A phone's corner button in place of Cancel, such as Done.
  final String? close;
  final String? footerNote;
  final List<ImportAction> actions;
}

class ImportAction {
  const ImportAction({
    this.key,
    required this.label,
    required this.onPressed,
    this.primary = false,
  });

  final Key? key;
  final String label;
  final VoidCallback? onPressed;
  final bool primary;
}

/// The list of apps beside a desktop's steps, and the least room the
/// steps need beside it to stay readable at the default text; that room
/// grows with the reader's text.
const double _listWidth = 268;
const double _stepsRoom = 200;

/// Whether a desktop's Import is too narrow for its list beside the steps,
/// where the list takes the whole dialog and an app's steps take its place
/// (KAP-1055): the dialog, 20 in from each side of the window, would leave
/// the steps beside the list less than [_stepsRoom] at the reader's text.
bool importOneColumn(BuildContext context) {
  final width = math.min(720, MediaQuery.sizeOf(context).width - 40);
  final growth = math.max(1.0, MediaQuery.textScalerOf(context).scale(13) / 13);
  return width - _listWidth - 48 < _stepsRoom * growth;
}

/// The dialog on a desktop, the sheet on a phone. [onClose] is null while
/// an import is being written: Stop is the only way out then.
class ImportFrame extends StatelessWidget {
  const ImportFrame({
    super.key,
    required this.asSheet,
    required this.view,
    required this.onClose,
  });

  final bool asSheet;
  final ImportView view;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) =>
      asSheet ? _sheet(context) : _dialog(context);

  Widget _dialog(BuildContext context) {
    final palette = context.palette;
    final media = MediaQuery.sizeOf(context);
    final list = view.list;
    final width = list == null ? 560.0 : 720.0;
    const corners = BorderRadius.all(Radius.circular(AppRadii.surface));
    // Larger text: the header grows to hold its title.
    final grows = textEnlarged(context);
    final header = AtLeastHeight(
      height: 42,
      child: Padding(
        padding: EdgeInsets.fromLTRB(22, 13, 16, grows ? 6 : 0),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(view.title, style: TextRole.title.style(palette)),
              ),
            ),
            if (onClose case final close?)
              SizedBox.square(
                dimension: 24,
                child: IconButton(
                  key: const ValueKey('import-close'),
                  tooltip: 'Close',
                  padding: EdgeInsets.zero,
                  onPressed: close,
                  icon: KapyIcon(
                    KapyIcons.closeRounded,
                    size: 14,
                    color: palette.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    final Widget content;
    final toApps = view.toApps;
    if (list != null && view.listOnly) {
      content = SizedBox(height: math.min(520, media.height - 82), child: list);
    } else if (list != null) {
      content = SizedBox(
        height: math.min(520, media.height - 82),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: _listWidth,
              decoration: BoxDecoration(
                border: Border(right: BorderSide(color: palette.paneEdge)),
              ),
              child: list,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 14, 24, 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: FadingScroll(
                        fadeKey: const ValueKey('import-body-fade'),
                        child: view.body,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _footer(context, view, edge: false),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    } else {
      final column = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: FadingScroll(
              fadeKey: const ValueKey('import-body-fade'),
              padding: const EdgeInsets.fromLTRB(22, 6, 22, 22),
              child: toApps == null
                  ? view.body
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: _ToApps(onBack: toApps),
                        ),
                        const SizedBox(height: 14),
                        view.body,
                      ],
                    ),
            ),
          ),
          if (view.actions.isNotEmpty) _footer(context, view, edge: true),
        ],
      );
      // Esc goes back to the apps from their place, as it does from
      // Calendar's and Tasks' panes, before it closes Import.
      content = toApps == null
          ? column
          : CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): toApps,
              },
              child: FocusScope(autofocus: true, child: column),
            );
    }
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      child: WindowButtonsCard(
        child: Container(
          key: const ValueKey('import-dialog'),
          width: math.min(width, media.width - 40),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: palette.surfaceBackground,
            borderRadius: corners,
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: corners,
            border: Border.all(
              color: palette.brightness == Brightness.dark
                  ? const Color(0xFF1D1D1C)
                  : const Color(0xFFE3E3E2),
              width: 3,
              strokeAlign: BorderSide.strokeAlignOutside,
            ),
          ),
          child: DefaultTextHeightBehavior(
            textHeightBehavior: const TextHeightBehavior(
              leadingDistribution: TextLeadingDistribution.even,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                Flexible(child: content),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _footer(BuildContext context, ImportView view, {required bool edge}) {
    final palette = context.palette;
    final buttons = Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final action in view.actions) _DesktopButton(action: action),
      ],
    );
    // Two buttons leave no room beside them for the drop hint.
    final note = view.actions.length > 1 ? null : view.footerNote;
    // The drop hint goes over the buttons where it has no room for its
    // words on one line beside them, rather than being squeezed into a
    // column of a word or two a line (KAP-1055).
    final Widget row = note == null
        ? Align(alignment: Alignment.centerRight, child: buttons)
        : OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            spacing: 12,
            overflowSpacing: 8,
            overflowAlignment: OverflowBarAlignment.end,
            children: [
              Text(note, style: TextRole.meta.style(palette)),
              buttons,
            ],
          );
    if (!edge) return row;
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 14),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.paneEdge)),
      ),
      child: row,
    );
  }

  Widget _sheet(BuildContext context) {
    final palette = context.palette;
    final media = MediaQuery.of(context);
    final accent = TextStyle(
      fontSize: 17,
      height: 22 / 17,
      color: palette.accentText,
    );
    final Widget leading;
    if (view.back case final back?) {
      leading = TextButton(
        key: const ValueKey('import-back'),
        onPressed: onClose == null ? null : back,
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: const Size(44, 44),
          alignment: Alignment.centerLeft,
          foregroundColor: palette.accentText,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            KapyIcon(
              KapyIcons.chevronLeftRounded,
              size: 20,
              color: palette.accentText,
            ),
            const SizedBox(width: 2),
            Text('Apps', style: accent),
          ],
        ),
      );
    } else if (onClose case final close?) {
      leading = TextButton(
        key: const ValueKey('import-close'),
        onPressed: close,
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: const Size(44, 44),
          alignment: Alignment.centerLeft,
          foregroundColor: palette.accentText,
        ),
        child: Text(view.close ?? 'Cancel', style: accent),
      );
    } else {
      leading = const SizedBox.shrink();
    }
    final app = view.app;
    final titleStyle = TextRole.title.style(palette, touch: true);
    final grows = textEnlarged(context);
    Widget title({required bool whole}) => Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (app != null) ...[
          ImportAppMark(app: app, size: 20),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Semantics(
            header: true,
            child: Text(
              view.title,
              maxLines: whole ? null : 1,
              overflow: whole ? null : TextOverflow.ellipsis,
              textAlign: whole ? TextAlign.center : null,
              style: titleStyle,
            ),
          ),
        ),
      ],
    );
    Widget bar({required bool whole}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          SizedBox(
            width: 72,
            child: Align(alignment: Alignment.centerLeft, child: leading),
          ),
          Expanded(child: title(whole: whole)),
          const SizedBox(width: 72),
        ],
      ),
    );
    final Widget nav;
    if (!grows) {
      nav = SizedBox(height: 48, child: bar(whole: false));
    } else {
      // Larger text: the bar grows with its words, and once the way back
      // or the title no longer fits beside the other, the title goes under
      // it.
      nav = LayoutBuilder(
        builder: (context, constraints) {
          final back = view.back != null;
          final label = back ? 'Apps' : view.close ?? 'Cancel';
          final leadingWidth = onClose == null && !back
              ? 0.0
              : textWidth(context, label, accent) + (back ? 22 : 0);
          final room = constraints.maxWidth - 32 - 144 - (app == null ? 0 : 28);
          if (leadingWidth <= 72 &&
              textWidth(context, view.title, titleStyle, words: true) <= room) {
            return ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: bar(whole: true),
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(alignment: Alignment.centerLeft, child: leading),
                title(whole: true),
              ],
            ),
          );
        },
      );
    }
    return SharingSheetFrame(
      child: SizedBox(
        height: media.size.height * 0.92 - media.viewInsets.bottom,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            nav,
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: view.body,
              ),
            ),
            if (view.actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, action) in view.actions.indexed) ...[
                      if (i > 0) const SizedBox(height: 10),
                      _PhoneButton(action: action),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

ButtonStyle _buttonStyle(
  BuildContext context,
  ImportAction action, {
  required Size size,
  required double radius,
}) {
  final palette = context.palette;
  return TextButton.styleFrom(
    minimumSize: size,
    padding: const EdgeInsets.symmetric(horizontal: 14),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    backgroundColor: action.primary
        ? palette.accentFill
        : palette.controlBackground,
    foregroundColor: action.primary ? palette.onAccent : palette.textPrimary,
    disabledForegroundColor: palette.textTertiary,
    disabledBackgroundColor: palette.controlBackground,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
  );
}

class _DesktopButton extends StatelessWidget {
  const _DesktopButton({required this.action});

  final ImportAction action;

  @override
  Widget build(BuildContext context) => TextButton(
    key: action.key,
    onPressed: action.onPressed,
    style: _buttonStyle(
      context,
      action,
      size: const Size(0, 30),
      radius: AppRadii.control,
    ),
    child: Text(
      action.label,
      style: chromeStyle(
        size: 13,
        line: 16,
        weight: AppWeight.medium,
        color: action.onPressed == null
            ? context.palette.textTertiary
            : action.primary
            ? context.palette.onAccent
            : context.palette.textPrimary,
      ),
    ),
  );
}

class _PhoneButton extends StatelessWidget {
  const _PhoneButton({required this.action});

  final ImportAction action;

  @override
  Widget build(BuildContext context) => TextButton(
    key: action.key,
    onPressed: action.onPressed,
    style: _buttonStyle(
      context,
      action,
      size: const Size.fromHeight(50),
      radius: 12,
    ),
    child: Text(
      action.label,
      style: chromeStyle(
        size: 16,
        line: 21,
        weight: AppWeight.medium,
        color: action.onPressed == null
            ? context.palette.textTertiary
            : action.primary
            ? context.palette.onAccent
            : context.palette.textPrimary,
      ),
    ),
  );
}

/// An app's mark: the brand's own logo where its owner allows that use, a
/// plain glyph otherwise (assets/import/logos/SOURCES.md says which and why).
class ImportAppMark extends StatelessWidget {
  const ImportAppMark({super.key, required this.app, required this.size});

  final ImportApp app;

  /// The slot. Each logo is scaled within it to sit level with the glyphs,
  /// and never changed otherwise.
  final double size;

  @override
  Widget build(BuildContext context) {
    final (String? logo, double scale) = switch (app) {
      ImportApp.evernote => ('evernote', 1.3),
      ImportApp.todoist => ('todoist', 0.8),
      ImportApp.ticktick => ('ticktick', 1.15),
      _ => (null, 1.0),
    };
    final Widget mark;
    if (logo != null) {
      mark = OverflowBox(
        maxWidth: size * scale,
        maxHeight: size * scale,
        child: SvgPicture.asset(
          'assets/import/logos/$logo.svg',
          width: size * scale,
          height: size * scale,
          excludeFromSemantics: true,
        ),
      );
    } else {
      mark = KapyIcon(
        switch (app) {
          ImportApp.appleNotes || ImportApp.appleCopy => KapyIcons.noteOutlined,
          ImportApp.reminders => KapyIcons.checklistRounded,
          ImportApp.microsoftTodo => KapyIcons.tasksOutlined,
          ImportApp.keep => KapyIcons.stickyNoteOutlined,
          ImportApp.other => KapyIcons.diskFolderOutlined,
          _ => KapyIcons.archiveOutlined,
        },
        size: size,
        color: context.palette.textSecondary,
      );
    }
    return SizedBox.square(
      dimension: size,
      child: Center(child: mark),
    );
  }
}

/// Back to the apps, over an app's steps in their place: a chevron and the
/// list's name, quiet, as at the head of Calendar's and Tasks' panes.
class _ToApps extends StatelessWidget {
  const _ToApps({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      key: const ValueKey('import-to-apps'),
      onTap: onBack,
      borderRadius: BorderRadius.circular(AppRadii.small),
      child: Semantics(
        button: true,
        label: 'Back to Apps',
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              KapyIcon(
                KapyIcons.chevronLeftRounded,
                size: 14,
                color: palette.textTertiary,
              ),
              Text(
                'Apps',
                style: chromeStyle(
                  size: AppTypeScale.body,
                  line: AppTypeScale.body + 4,
                  weight: AppWeight.regular,
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The apps to import from: a quiet list beside the steps on a desktop, a
/// grouped list on a phone.
class ImportAppList extends StatelessWidget {
  const ImportAppList({
    super.key,
    required this.apps,
    required this.selected,
    required this.onPick,
    required this.asSheet,
  });

  final List<ImportApp> apps;
  final ImportApp? selected;
  final ValueChanged<ImportApp> onPick;
  final bool asSheet;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (!asSheet) {
      return FadingScroll(
        fadeKey: const ValueKey('import-list-fade'),
        padding: const EdgeInsets.fromLTRB(12, 8, 10, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final app in apps)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Material(
                  color: app == selected
                      ? palette.controlBackground
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppRadii.control),
                  child: InkWell(
                    key: ValueKey('import-app-${app.name}'),
                    onTap: () => onPick(app),
                    borderRadius: BorderRadius.circular(AppRadii.control),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          ImportAppMark(app: app, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _Titled(
                              title: app.label,
                              subtitle: ImportAppWords.of(app).subtitle,
                              titleStyle: chromeStyle(
                                size: 14,
                                line: 16,
                                weight: AppWeight.medium,
                                color: palette.textPrimary,
                              ),
                              subtitleStyle: TextRole.label.inColor(
                                palette.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: ColoredBox(
        color: palette.sidebarBackground,
        child: Column(
          children: [
            for (final (i, app) in apps.indexed)
              InkWell(
                key: ValueKey('import-app-${app.name}'),
                onTap: () => onPick(app),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 11, 14, 11),
                  decoration: BoxDecoration(
                    border: i == apps.length - 1
                        ? null
                        : Border(bottom: BorderSide(color: palette.paneEdge)),
                  ),
                  child: Row(
                    children: [
                      ImportAppMark(app: app, size: 22),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _Titled(
                          title: app.label,
                          subtitle: ImportAppWords.of(app).subtitle,
                          titleStyle: chromeStyle(
                            size: 16,
                            line: 21,
                            weight: AppWeight.medium,
                            color: palette.textPrimary,
                          ),
                          subtitleStyle: chromeStyle(
                            size: 13,
                            line: 17,
                            weight: AppWeight.regular,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      KapyIcon(
                        KapyIcons.chevronRightRounded,
                        size: 16,
                        color: palette.textTertiary,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Titled extends StatelessWidget {
  const _Titled({
    required this.title,
    required this.subtitle,
    required this.titleStyle,
    required this.subtitleStyle,
  });

  final String title;
  final String subtitle;
  final TextStyle titleStyle;
  final TextStyle subtitleStyle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: titleStyle),
      const SizedBox(height: 2),
      Text(subtitle, style: subtitleStyle),
    ],
  );
}

TextStyle _body(BuildContext context, {Color? color}) =>
    TextRole.body.inColor(color ?? context.palette.textPrimary);

TextStyle _quiet(BuildContext context) =>
    TextRole.secondary.style(context.palette);

TextStyle _heading(BuildContext context, {bool large = false}) => chromeStyle(
  size: large ? 17 : 15,
  line: 22,
  weight: large ? AppWeight.semibold : AppWeight.medium,
  color: context.palette.textPrimary,
);

/// An app's steps for getting its export, or what went wrong with it.
class ImportSteps extends StatelessWidget {
  const ImportSteps({
    super.key,
    required this.app,
    required this.steps,
    required this.showTitle,
    this.heading,
    this.detail,
    this.note,
  });

  final ImportApp app;
  final List<String> steps;
  final bool showTitle;
  final String? heading;
  final String? detail;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final problem = heading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showTitle) ...[
          Row(
            children: [
              ImportAppMark(app: app, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  app.label,
                  style: TextRole.title.style(palette, touch: true),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        if (problem != null)
          ImportMessage(
            key: const ValueKey('import-problem'),
            heading: problem,
            detail: detail,
          )
        else ...[
          for (final (i, step) in steps.indexed) ...[
            if (i > 0) const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 20,
                  height: 20,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.controlBackground,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '${i + 1}',
                    style: chromeStyle(
                      size: 12,
                      line: 14,
                      weight: AppWeight.medium,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(step, style: _body(context))),
              ],
            ),
          ],
          if (note case final note?) ...[
            const SizedBox(height: 16),
            Text(note, style: _quiet(context)),
          ],
        ],
      ],
    );
  }
}

/// A heading and a line, for an outcome with nothing else to show.
class ImportMessage extends StatelessWidget {
  const ImportMessage({super.key, required this.heading, this.detail});

  final String heading;
  final String? detail;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(heading, style: _heading(context)),
      if (detail case final detail?) ...[
        const SizedBox(height: 4),
        Text(
          detail,
          style: _body(context, color: context.palette.textSecondary),
        ),
      ],
    ],
  );
}

/// What an import will do, or did: the counts, where it goes, what is left
/// out and why, and the limits it meets.
class ImportSummary extends StatelessWidget {
  const ImportSummary({
    super.key,
    required this.heading,
    this.source,
    this.large = false,
    this.lines = const [],
    this.choice,
    this.leftOut = const [],
    this.limit,
    this.onUpgrade,
    this.storage,
  });

  final String heading;
  final String? source;
  final bool large;
  final List<String> lines;

  /// What the person picks before importing, under the lines.
  final Widget? choice;
  final List<String> leftOut;
  final String? limit;
  final VoidCallback? onUpgrade;
  final String? storage;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (source case final source? when source.isNotEmpty) ...[
          Text(source, style: _quiet(context)),
          const SizedBox(height: 12),
        ],
        Text(
          heading,
          key: const ValueKey('import-heading'),
          style: _heading(context, large: large),
        ),
        for (final line in lines) ...[
          SizedBox(height: large ? 4 : 14),
          Text(
            line,
            style: _body(context, color: large ? palette.textSecondary : null),
          ),
        ],
        if (choice case final choice?) ...[const SizedBox(height: 14), choice],
        if (leftOut.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text('Left out', style: _quiet(context)),
          for (final line in leftOut) ...[
            const SizedBox(height: 6),
            Text(line, style: _quiet(context)),
          ],
        ],
        if (limit case final limit?) ...[
          const SizedBox(height: 18),
          Text(limit, style: _body(context)),
          if (onUpgrade case final upgrade?)
            HoldsRatingBack(
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: InkWell(
                  key: const ValueKey('import-upgrade'),
                  onTap: upgrade,
                  child: Text(
                    'Upgrade to edit them all',
                    style: _body(context, color: palette.accentText),
                  ),
                ),
              ),
            ),
        ],
        if (storage case final storage?) ...[
          const SizedBox(height: 18),
          Text(storage, style: _body(context)),
        ],
      ],
    );
  }
}

/// One list to pick before importing: picked or not, and [here] when an
/// earlier import already brought it.
typedef ImportListRow = ({ImportGroup group, bool picked, bool here});

/// The lists an app offers, each with a tick and how many tasks it brings,
/// and whether the finished tasks come too.
class ImportListChoice extends StatelessWidget {
  const ImportListChoice({
    super.key,
    required this.groups,
    required this.finished,
    required this.onPick,
    required this.onFinished,
    required this.asSheet,
  });

  final List<ImportListRow> groups;
  final bool finished;
  final void Function(String key, bool picked) onPick;
  final ValueChanged<bool> onFinished;
  final bool asSheet;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = asSheet;
    final name = chromeStyle(
      size: phone ? 16 : 13,
      line: phone ? 21 : 17,
      weight: AppWeight.regular,
      color: palette.textPrimary,
    );
    final quiet = phone
        ? TextRole.body.inColor(
            palette.textTertiary,
            tabular: true,
            touch: true,
          )
        : TextRole.meta.inColor(palette.textTertiary, touch: false);
    final rowPadding = phone
        ? const EdgeInsets.fromLTRB(16, 12, 16, 12)
        : const EdgeInsets.fromLTRB(10, 7, 12, 7);
    final anyFinished = groups.any((row) => row.group.finished > 0);
    Widget row(int i, ImportListRow row) {
      final group = row.group;
      final brings = group.open + (finished ? group.finished : 0);
      final live = !row.here && brings > 0;
      final note = row.here
          ? 'Already here'
          : brings == 0
          ? (group.finished > 0 ? 'Only finished' : 'Empty')
          : '$brings ${brings == 1 ? 'task' : 'tasks'}';
      final label = group.name.trim().isEmpty ? 'Tasks' : group.name.trim();
      return Semantics(
        key: ValueKey('import-list-${group.key}'),
        button: true,
        enabled: live,
        checked: row.picked,
        label:
            '$label, ${row.here ? 'already here' : '$brings ${brings == 1 ? 'task' : 'tasks'}'}',
        excludeSemantics: true,
        child: InkWell(
          onTap: live ? () => onPick(group.key, !row.picked) : null,
          child: Container(
            padding: rowPadding,
            decoration: BoxDecoration(
              border: i == 0
                  ? null
                  : Border(top: BorderSide(color: palette.paneEdge)),
            ),
            child: Row(
              children: [
                KapyIcon(
                  row.picked
                      ? KapyIcons.checkCircleRounded
                      : KapyIcons.circleOutlined,
                  size: phone ? 22 : 16,
                  color: row.picked ? palette.accentFill : palette.textTertiary,
                ),
                SizedBox(width: phone ? 12 : 9),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: live
                        ? name
                        : name.copyWith(color: palette.textTertiary),
                  ),
                ),
                const SizedBox(width: 10),
                Text(note, style: quiet),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(
            phone ? AppRadii.card : AppRadii.control,
          ),
          child: ColoredBox(
            color: palette.sidebarBackground,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, group) in groups.indexed) row(i, group),
              ],
            ),
          ),
        ),
        if (anyFinished) ...[
          SizedBox(height: phone ? 10 : 8),
          Semantics(
            key: const ValueKey('import-finished'),
            toggled: finished,
            button: true,
            label: 'Bring finished tasks too',
            excludeSemantics: true,
            child: InkWell(
              onTap: () {
                onFinished(!finished);
                Haptics.switched();
              },
              borderRadius: BorderRadius.circular(AppRadii.control),
              child: Padding(
                padding: phone
                    ? const EdgeInsets.fromLTRB(16, 10, 16, 10)
                    : const EdgeInsets.fromLTRB(10, 6, 12, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('Bring finished tasks too', style: name),
                    ),
                    const SizedBox(width: 10),
                    SettingsSwitch(value: finished),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class ImportProgress extends StatelessWidget {
  const ImportProgress({
    super.key,
    required this.pie,
    required this.heading,
    required this.detail,
  });

  final Widget pie;
  final String heading;
  final String detail;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(padding: const EdgeInsets.only(top: 4), child: pie),
      const SizedBox(width: 10),
      Expanded(
        child: ImportMessage(heading: heading, detail: detail),
      ),
    ],
  );
}

/// A Kapy Notes backup: restore it, or add it as copies.
class ImportBackupPreview extends StatelessWidget {
  const ImportBackupPreview({
    super.key,
    required this.saved,
    required this.mode,
    required this.onMode,
    required this.lines,
    required this.problems,
  });

  final String saved;

  /// Null when there is nothing here yet, so nothing to choose.
  final backup.ImportMode? mode;
  final ValueChanged<backup.ImportMode> onMode;
  final List<String> lines;
  final List<String> problems;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget choice(backup.ImportMode value, String label, String detail) {
      final selected = mode == value;
      return Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          key: ValueKey('import-mode-${value.name}'),
          onTap: () => onMode(value),
          borderRadius: BorderRadius.circular(AppRadii.control),
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.control),
              border: Border.all(
                color: selected
                    ? palette.selectedBorder
                    : palette.controlBorder,
                width: selected ? 1.2 : 0.5,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                KapyIcon(
                  selected
                      ? KapyIcons.radioCheckedRounded
                      : KapyIcons.radioUncheckedRounded,
                  size: AppControlMetrics.iconControl,
                  color: selected ? palette.accentFill : palette.textTertiary,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: _body(context)),
                      const SizedBox(height: 2),
                      Text(detail, style: _quiet(context)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(saved, style: _quiet(context)),
        if (mode != null) ...[
          const SizedBox(height: 14),
          choice(
            backup.ImportMode.restore,
            'Restore',
            'Puts notes back as they were. Newer changes here stay.',
          ),
          const SizedBox(height: 6),
          choice(
            backup.ImportMode.copies,
            'Add as copies',
            'Adds every note as a new copy. Notes here stay as they are.',
          ),
        ],
        const SizedBox(height: 14),
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              line,
              style: _body(context, color: palette.textSecondary),
            ),
          ),
        for (final problem in problems)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              problem,
              style: _quiet(context).copyWith(color: palette.dangerText),
            ),
          ),
      ],
    );
  }
}

typedef ImportLink = ({String label, Uri url});

/// Everything Import says about one app.
class ImportAppWords {
  const ImportAppWords({
    required this.subtitle,
    required this.short,
    required this.steps,
    required this.which,
    this.phoneSteps,
    this.note,
    this.link,
    this.notAllowed,
    this.allowIt,
  });

  final String subtitle;

  /// The app's name in a sentence: "Keep's bin".
  final String short;
  final List<String> steps;
  final List<String>? phoneSteps;
  final String? note;

  /// Which files to choose, after the wrong ones were.
  final String which;
  final ImportLink? link;

  /// What Import says when the person hasn't let Kapy Notes read the app on
  /// this device, and where to allow it.
  final String? notAllowed;
  final String? allowIt;

  static ImportAppWords of(ImportApp app) => switch (app) {
    ImportApp.evernote => const ImportAppWords(
      subtitle: 'Notes, notebooks and tags',
      short: 'Evernote',
      steps: [
        'Open Evernote on a computer. The website can’t export.',
        'Right-click a notebook, choose Export notebook, pick “.enex”, and save.',
        'Do the same for each notebook, then choose all the files here.',
      ],
      note:
          'Each Evernote notebook becomes a notebook inside From Evernote. '
          'Tags, checklists, pictures and dates come too.',
      which: 'Choose the files Evernote saved. Their names end in “.enex”.',
    ),
    ImportApp.appleNotes when AppPlatform.isMacOS => const ImportAppWords(
      subtitle: 'Read straight from Notes',
      short: 'Notes',
      steps: [
        'Choose Read from Notes.',
        'The first time, your Mac asks whether Kapy Notes may use Notes. '
            'Allow it. Kapy Notes only reads your notes.',
      ],
      note:
          'Each Apple Notes folder becomes a notebook inside From Apple Notes, '
          'and tags come too. Pictures, PDFs, drawings and locked notes stay in Notes.',
      which: '',
      notAllowed: 'Kapy Notes can’t open Notes',
      allowIt:
          'Allow it in System Settings, under Privacy & Security, then '
          'Automation.',
    ),
    ImportApp.appleNotes => const ImportAppWords(
      subtitle: 'Notes you saved as files',
      short: 'Notes',
      steps: [
        'In Notes, choose a note, then File, Export To, Markdown.',
        'Save it. Notes saves one note at a time.',
        'Choose the files here.',
      ],
      phoneSteps: [
        'In Notes, open a note, tap Share, then Export as Markdown.',
        'Save it to Files. Notes saves one note at a time.',
        'Choose the files here.',
      ],
      note:
          'Lots of notes? Bring them all at once from the copy Apple sends '
          'you: it’s the next Apple Notes in the list.',
      which: 'Choose the files Notes saved. Their names end in “.md”.',
    ),
    ImportApp.appleCopy => ImportAppWords(
      subtitle: AppPlatform.isMacOS
          ? 'From the copy Apple sends you'
          : 'All your notes, no Mac needed',
      short: 'Notes',
      steps: [
        'Go to Apple’s privacy page and sign in with your Apple Account.',
        'Choose Request a copy of your data, pick iCloud Notes, and finish '
            'the request.',
        'Apple emails you when your copy is ready, which can take a few '
            'days. Download it, then choose the file named “iCloud Notes” '
            'here. If it came in parts, choose every part.'
            '${AppPlatform.isMacOS ? ' If your Mac opened it into folders, '
                      'drop them all here.' : ''}',
      ],
      phoneSteps: [
        'Go to Apple’s privacy page and sign in with your Apple Account.',
        'Choose Request a copy of your data, pick iCloud Notes, and finish '
            'the request.',
        'Apple emails you when your copy is ready, which can take a few '
            'days. Save it to your $thisPhoneWord, then choose the file '
            'named “iCloud Notes” here. If it came in parts, choose every '
            'part.',
      ],
      note:
          'Each Notes folder becomes a notebook inside From Apple Notes, with '
          'its pictures, files and dates. Apple’s copy keeps the words but '
          'not how they look, so checklists come as plain lines. Locked '
          'notes, drawings and tables aren’t in it. With Advanced Data '
          'Protection on, Apple’s copy can’t include your notes.',
      which:
          'Choose the file named “iCloud Notes” that Apple sent. If it came '
          'in parts, choose every part.',
      link: (
        label: 'Open Apple’s privacy page',
        url: Uri.parse('https://privacy.apple.com/'),
      ),
    ),
    ImportApp.reminders => ImportAppWords(
      subtitle: 'Lists and due dates',
      short: 'Reminders',
      steps: [
        'Choose Read from Reminders.',
        'The first time, your $thisDeviceWord asks '
            'whether Kapy Notes may see your reminders. Allow it.',
      ],
      note:
          'Each list becomes a notebook inside From Reminders. Tags and '
          'pictures in Reminders stay behind.',
      which: '',
      notAllowed: 'Kapy Notes can’t see your reminders',
      allowIt: AppPlatform.isMacOS
          ? 'Allow it in System Settings, under Privacy & Security, then '
                'Reminders.'
          : 'Allow it in Settings, under Apps, then Kapy Notes. Your '
                'reminders stay as they are.',
    ),
    ImportApp.microsoftTodo => const ImportAppWords(
      subtitle: 'Lists, steps and due dates',
      short: 'Microsoft To Do',
      steps: [
        'Choose Sign in with Microsoft, and sign in with the account your '
            'lists are in.',
        'Microsoft asks whether Kapy Notes may read your tasks. Kapy Notes '
            'only reads them, this once, and forgets the sign-in after. '
            'Nothing in To Do changes.',
        'Pick the lists to bring.',
      ],
      note:
          'Each list becomes a note in From Microsoft To Do. Its tasks come '
          'word for word, with their steps, notes, files, dates, reminders '
          'and repeats. List groups, My Day, sharing and links to emails '
          'don’t come across, and flagged emails stay in Outlook. Anything '
          'else that can’t come is listed before you import.',
      which: '',
      notAllowed: 'Your work or school account needs permission first',
      allowIt:
          'Ask whoever looks after that account to allow Kapy Notes, or sign '
          'in with a personal Microsoft account instead.',
    ),
    ImportApp.keep => ImportAppWords(
      subtitle: 'Notes, lists and labels',
      short: 'Keep',
      steps: const [
        'Open Google Takeout. Keep is already picked.',
        'Click Next step, then Create export. Google emails you when it’s ready.',
        'Download the file, then choose it here.',
      ],
      phoneSteps: [
        'Open Google Takeout. Keep is already picked.',
        'Tap Next step, then Create export. Google emails you when it’s ready.',
        'Save the file to your $thisPhoneWord, then choose it here.',
      ],
      note: 'Labels become tags. Everything goes in From Google Keep.',
      which:
          'Choose the file Google Takeout made. Its name starts with '
          '“takeout”.',
      link: (
        label: 'Open Google Takeout',
        url: Uri.parse(
          'https://takeout.google.com/settings/takeout/custom/keep',
        ),
      ),
    ),
    ImportApp.todoist => const ImportAppWords(
      subtitle: 'Projects and tasks',
      short: 'Todoist',
      steps: [
        'In Todoist, open Settings, then Backups.',
        'Download the newest backup.',
        'Choose the file here.',
      ],
      note:
          'On the free plan, open each project’s menu, choose Import & '
          'export, then Export as CSV, and choose those files instead. Each '
          'project becomes a notebook inside From Todoist.',
      which: 'Choose the backup Todoist saved, or a project’s CSV file.',
    ),
    ImportApp.ticktick => const ImportAppWords(
      subtitle: 'Lists, tasks and notes',
      short: 'TickTick',
      steps: [
        'Open TickTick on the web or a computer, then Settings, then Account.',
        'Under Backup, choose Generate backup and save the file.',
        'Choose the file here.',
      ],
      note: 'Each list becomes a notebook inside From TickTick.',
      which: 'Choose the backup TickTick saved. Its name ends in “.csv”.',
    ),
    ImportApp.other => const ImportAppWords(
      subtitle: 'Bear, Obsidian, Notion and more',
      short: 'that app',
      steps: [
        'In your notes app, export your notes as Markdown or text.',
        'Choose the folder it saved, or the files.',
      ],
      note:
          'Bear, Obsidian, Notion, Simplenote and Joplin can all do this. '
          'Their folders come in as notebooks. Tags and pictures come too.',
      which: 'Choose Markdown or text files, or a folder of them.',
    ),
    ImportApp.kapyBackup => const ImportAppWords(
      subtitle: 'A backup you saved',
      short: 'Kapy Notes',
      steps: [
        'Choose a file you saved with Export all notes.',
        'Then pick whether to restore the notes or add them as copies.',
      ],
      which: 'Choose a file you saved with Export all notes.',
    ),
  };

  List<String> get phoneStepsOrSteps => phoneSteps ?? steps;

  /// Why notes past the account's cap on folders and filed notes stay in
  /// My notes.
  static final _noRoom =
      'because your notebooks already hold as many notes as an account can '
      '(${folderRecordsMax.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',')})';

  static String _notes(int count) => count == 1 ? '1 note' : '$count notes';

  /// Where an import will go, for its preview.
  String goes(ImportPlan plan) {
    final unfiled = plan.unfiled;
    final morning = minuteTime(importedTaskMinute);
    final dates = plan.timedTaskTotal == 0
        ? ''
        : plan.dayOnlyTotal == 0
        ? ' Tasks with a date show on their day in Tasks.'
        : ' Tasks with a date show on their day in Tasks, at $morning '
              'with no reminder when they had no time.';
    if (unfiled >= plan.noteTotal && unfiled > 0) {
      return 'They’ll go in My notes, $_noRoom.$dates';
    }
    final into = 'They’ll go in ${plan.rootFolder}';
    final where = switch (plan.read.app) {
      ImportApp.evernote =>
        '$into, with a notebook for each Evernote notebook.',
      ImportApp.keep => '$into. Labels become tags.',
      ImportApp.todoist => '$into, with a notebook for each project.',
      ImportApp.ticktick ||
      ImportApp.reminders => '$into, with a notebook for each list.',
      ImportApp.microsoftTodo => '$into, a note for each list.',
      ImportApp.appleNotes when AppPlatform.isMacOS =>
        '$into, with a notebook for each folder.',
      ImportApp.appleCopy => '$into, with a notebook for each folder.',
      ImportApp.other => '$into, with a notebook for each folder.',
      _ => '$into.',
    };
    final rest = unfiled == 0
        ? ''
        : ' ${_notes(unfiled)} will go in My notes, $_noRoom.';
    return '$where$rest$dates';
  }

  /// Where an import went, for its summary. [unfiled] of its notes are in
  /// My notes, past the folder cap.
  String went(ImportPlan plan, {int unfiled = 0, int notes = 0}) {
    final what = switch (plan.read.app) {
      ImportApp.keep => 'labels, pictures and dates',
      ImportApp.todoist ||
      ImportApp.ticktick ||
      ImportApp.reminders => 'tasks, dates and repeats',
      ImportApp.microsoftTodo => 'steps, dates, reminders and repeats',
      ImportApp.appleNotes when AppPlatform.isMacOS => 'dates and tags',
      ImportApp.appleCopy => 'pictures, files and dates',
      _ => 'dates, tags and pictures',
    };
    final untouched = plan.read.app == ImportApp.microsoftTodo
        ? ' Your lists in To Do are just as they were.'
        : '';
    if (unfiled >= notes && unfiled > 0) {
      return 'They’re in My notes with their $what, $_noRoom.$untouched';
    }
    final rest = unfiled == 0
        ? ''
        : ' ${_notes(unfiled)} ${unfiled == 1 ? 'is' : 'are'} in My notes, '
              '$_noRoom.';
    return 'They’re in ${plan.rootFolder}, with their $what.$rest$untouched';
  }
}
