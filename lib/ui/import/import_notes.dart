import 'dart:async';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/haptics.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../data/attachment_limits.dart';
import '../../data/folders.dart';
import '../../data/notes_store.dart';
import '../../data/tags.dart';
import '../../data/task_library.dart';
import '../../export/archive.dart';
import '../../export/archive_service.dart';
import '../../export/importer.dart' as backup;
import '../../import/import_model.dart';
import '../../import/import_session.dart';
import '../../import/import_writer.dart';
import '../../sync/account.dart';
import '../billing/pro_sheet.dart';
import '../checklist_pie.dart';
import '../sharing_sheet.dart';
import 'import_drop_target.dart';
import 'import_parts.dart';

/// Picks the files or folder an import reads; a test passes its own.
abstract class ImportFilePicker {
  const ImportFilePicker();

  Future<List<ImportInput>> files(List<String> extensions);

  Future<ImportInput?> folder();
}

class _SystemPicker extends ImportFilePicker {
  const _SystemPicker();

  @override
  Future<List<ImportInput>> files(List<String> extensions) async {
    final picked = await openFiles(
      acceptedTypeGroups: [
        XTypeGroup(
          label: 'Exports',
          extensions: extensions,
          uniformTypeIdentifiers: const ['public.data'],
        ),
      ],
    );
    return [for (final file in picked) ImportInput(file.path)];
  }

  @override
  Future<ImportInput?> folder() async {
    final path = await getDirectoryPath();
    return path == null ? null : ImportInput(path);
  }
}

/// Opens Import: a dialog on a desktop, a sheet on a phone. [dropped] are
/// files dropped on the window, read straight away as whichever app made
/// them. [onShowFolder] opens the folder an import went into, and [signIn]
/// is how the Pro sheet offered past the note limit signs in (see
/// [showProSheet]). [tasks] is where the tasks an import brings get their
/// dates; [sources] stand in for the apps' readers in a test. Resolves true
/// when the person finished with Done or Show notes, and false when they
/// closed it any other way, Esc and the system's back included.
Future<bool> showImportNotes(
  BuildContext context, {
  required NotesStore notes,
  FolderStore? folders,
  TagStore? tags,
  TaskLibrary? tasks,
  Account? account,
  List<ImportInput> dropped = const [],
  ValueChanged<String>? onShowFolder,
  Future<void> Function()? signIn,
  NoteArchiveService? archives,
  ImportFilePicker? picker,
  List<ImportSource>? sources,
}) => showSharingSheet<bool>(
  context,
  (asSheet) => ImportNotes(
    asSheet: asSheet,
    notes: notes,
    folders: folders,
    tags: tags,
    tasks: tasks,
    account: account,
    dropped: dropped,
    onShowFolder: onShowFolder,
    signIn: signIn,
    archives: archives,
    picker: picker,
    sources: sources,
  ),
).then((finished) => finished ?? false);

/// The apps the list offers here, Apple Notes first: Notes and
/// Reminders only where they are, Apple's copy of iCloud Notes everywhere,
/// then Evernote, and Microsoft To Do where [sources] can read it.
List<ImportApp> importAppsHere(List<ImportSource> sources) => [
  if (AppPlatform.isMacOS || AppPlatform.isIOS) ImportApp.appleNotes,
  ImportApp.appleCopy,
  ImportApp.evernote,
  if (AppPlatform.isMacOS || AppPlatform.isIOS) ImportApp.reminders,
  if (sources.any((source) => source.app == ImportApp.microsoftTodo))
    ImportApp.microsoftTodo,
  ImportApp.keep,
  ImportApp.todoist,
  ImportApp.ticktick,
  ImportApp.other,
  ImportApp.kapyBackup,
];

class ImportNotes extends StatefulWidget {
  const ImportNotes({
    super.key,
    required this.asSheet,
    required this.notes,
    this.folders,
    this.tags,
    this.tasks,
    this.account,
    this.dropped = const [],
    this.onShowFolder,
    this.signIn,
    this.archives,
    this.picker,
    this.sources,
  });

  final bool asSheet;
  final NotesStore notes;
  final FolderStore? folders;
  final TagStore? tags;
  final TaskLibrary? tasks;
  final Account? account;
  final List<ImportInput> dropped;
  final ValueChanged<String>? onShowFolder;
  final Future<void> Function()? signIn;
  final NoteArchiveService? archives;
  final ImportFilePicker? picker;
  final List<ImportSource>? sources;

  @override
  State<ImportNotes> createState() => _ImportNotesState();
}

class _ImportNotesState extends State<ImportNotes> {
  late final ImportSession _session = ImportSession(
    notes: widget.notes,
    folders: widget.folders,
    tags: widget.tags,
    tasks: widget.tasks,
    limits: _limits,
    sources: widget.sources,
  )..addListener(_changed);

  late final List<ImportApp> _apps = importAppsHere(_session.sources);

  /// The app whose steps show. A desktop opens on the first; a phone opens
  /// on the list.
  ImportApp? _app;

  /// In a window too narrow for the list beside the steps
  /// ([importOneColumn]): whether [_app]'s steps have taken the list's
  /// place, rather than the list taking the whole dialog.
  bool _stepsShown = false;

  /// Whether this desktop's dialog is one column, as the window is now.
  bool get _oneColumn => !widget.asSheet && importOneColumn(context);
  String _inputLabel = '';
  bool _picking = false;

  ArchiveContents? _backup;
  backup.ImportMode _mode = backup.ImportMode.restore;
  int? _restored;
  String? _backupFault;

  ImportFilePicker get _picker => widget.picker ?? const _SystemPicker();

  @override
  void initState() {
    super.initState();
    _app = widget.asSheet ? null : _apps.first;
    if (widget.dropped.isNotEmpty) unawaited(_read(widget.dropped));
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  ImportLimits _limits() {
    final account = widget.account;
    final entitlements = account?.billing?.entitlements;
    final storage = entitlements?.storageBytes ?? 0;
    return ImportLimits(
      maxFileBytes: entitlements?.attachmentMaxBytes ?? freeAttachmentMaxBytes,
      noteLimit: account?.noteLimit?.limit,
      noteCount: account?.noteLimit?.count ?? 0,
      storageRoom: storage > 0
          ? math.max(0, storage - entitlements!.storageUsedBytes)
          : null,
    );
  }

  Future<void> _read(List<ImportInput> inputs, {ImportApp? app}) async {
    _inputLabel = _names(inputs.map((i) => i.name).toList());
    await _session.read(inputs, app: app);
    if (!mounted) return;
    setState(() {
      _app = _session.app ?? app ?? _app;
      // Files dropped on the list show what they were found to be.
      _stepsShown = true;
    });
  }

  void _dropped(List<ImportInput> inputs) {
    if (_picking || _session.stage != null || _backup != null) return;
    if (_restored != null) return;
    unawaited(_read(inputs));
  }

  Future<void> _choose(ImportApp app, {bool folder = false}) async {
    if (_picking) return;
    if (app == ImportApp.kapyBackup) return _chooseBackup();
    setState(() => _picking = true);
    try {
      final inputs = folder
          ? [?await _picker.folder()]
          : await _picker.files(_extensions(app));
      if (inputs.isEmpty || !mounted) return;
      await _read(inputs, app: app);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _chooseBackup() async {
    setState(() => _picking = true);
    final contents = await (widget.archives ?? NoteArchiveService())
        .openArchive();
    if (!mounted) return;
    setState(() {
      _picking = false;
      if (contents == null) return;
      _restored = null;
      _mode = backup.ImportMode.restore;
      _backupFault = contents.isReadable
          ? null
          : switch (contents.fault) {
              ArchiveFault.noManifest => 'This file isn’t a Kapy Notes backup',
              ArchiveFault.futureSchema =>
                'This backup is from a newer Kapy Notes',
              _ => 'This backup couldn’t be read',
            };
      _backup = contents.isReadable ? contents : null;
    });
  }

  backup.ImportPlan _backupPlan(ArchiveContents contents) =>
      backup.ImportPlan.from(
        archive: contents,
        existing: widget.notes.allNotes,
        tombstones: widget.notes.tombstones,
        mode: _mode,
        now: DateTime.now(),
      );

  Future<void> _restore(ArchiveContents contents) async {
    final plan = _backupPlan(contents);
    // Pictures first: a note restored before its pictures would show holes.
    await backup.restoreImportedImages(widget.notes.blobs, contents);
    final written = backup.applyImportPlan(widget.notes, plan);
    Haptics.succeeded();
    if (mounted) setState(() => _restored = written);
  }

  Future<void> _back() async {
    await _session.reset();
    if (!mounted) return;
    setState(() {
      _backup = null;
      _backupFault = null;
      _restored = null;
      if (widget.asSheet) _app = null;
    });
  }

  void _pick(ImportApp app) {
    setState(() {
      _app = app;
      _stepsShown = true;
      _backupFault = null;
    });
    unawaited(_session.reset());
  }

  /// From an app's steps in the list's place back to the list.
  void _toApps() {
    setState(() {
      _stepsShown = false;
      _backupFault = null;
    });
    unawaited(_session.reset());
  }

  void _close({bool finished = false}) =>
      unawaited(Navigator.of(context).maybePop(finished));

  void _finish() => _close(finished: true);

  void _showNotes() {
    final folder = _session.result?.rootFolderId;
    _finish();
    if (folder != null) widget.onShowFolder?.call(folder);
  }

  @override
  Widget build(BuildContext context) {
    final writing = _session.stage == ImportStage.writing;
    final frame = ImportFrame(
      asSheet: widget.asSheet,
      view: _view(),
      onClose: writing ? null : _close,
    );
    return PopScope(
      canPop: !writing,
      child: widget.asSheet
          ? frame
          : ImportDropTarget(onFiles: _dropped, child: frame),
    );
  }

  ImportView _view() {
    final app = _app;
    if (_restored case final written?) return _backupDone(written);
    if (_backup case final contents?) return _backupPreview(contents);
    return switch (_session.stage) {
      ImportStage.reading => _steps(app!, reading: true),
      ImportStage.preview => _preview(),
      ImportStage.writing => _progress(),
      ImportStage.done => _done(),
      null when app == null => _list(),
      null when _oneColumn && !_stepsShown => _list(),
      null => _steps(app!),
    };
  }

  Widget _appList() => ImportAppList(
    apps: _apps,
    selected: widget.asSheet || _oneColumn ? null : _app,
    onPick: _pick,
    asSheet: widget.asSheet,
  );

  /// The apps alone: a phone's first page, and a narrow window's dialog.
  ImportView _list() => widget.asSheet
      ? ImportView(title: 'Import notes', body: _appList())
      : ImportView(
          title: 'Import notes',
          body: const SizedBox.shrink(),
          list: _appList(),
          listOnly: true,
        );

  /// The list beside an app's steps, where the window has room for both.
  Widget? _beside() => widget.asSheet || _oneColumn ? null : _appList();

  /// The way back to the list from an app's steps in its place.
  VoidCallback? get _toAppsHere => _oneColumn ? _toApps : null;

  static String _partsLeft(List<String> parts) =>
      '${_names(parts)} of Apple’s copy, which you didn’t choose: go back '
      'and choose every part';

  String _fetching(ImportApp app) =>
      app == ImportApp.appleCopy ? 'downloading' : 'exporting';

  ImportView _steps(ImportApp app, {bool reading = false}) {
    final words = ImportAppWords.of(app);
    if (_session.readsHere(app)) return _readHere(app, words, reading: reading);
    final fault = app == ImportApp.kapyBackup ? _backupFault : null;
    final (String? heading, String? detail) = switch (_session.problem) {
      ImportProblem.notThisApp => (
        switch (_session.holds) {
          final holds? => 'This file holds your $holds, not your notes',
          null => 'This file isn’t ${_article(app)} export',
        },
        words.which,
      ),
      ImportProblem.unfamiliar => (
        'Kapy Notes can’t read this copy yet',
        'It’s laid out differently from the copies Kapy Notes knows, so '
            'nothing was imported.',
      ),
      ImportProblem.unknown => (
        'Kapy Notes can’t tell which app made this',
        'Pick the app it came from, then choose the files.',
      ),
      _ when fault != null => (fault, words.which),
      _ => (null, null),
    };
    final folder = app == ImportApp.other && AppPlatform.isDesktop;
    final busy = reading || _picking;
    final one = app == ImportApp.kapyBackup || app == ImportApp.keep;
    return ImportView(
      title: widget.asSheet ? app.label : 'Import notes',
      app: app,
      back: widget.asSheet ? () => unawaited(_back()) : null,
      body: ImportSteps(
        app: app,
        heading: heading,
        detail: detail,
        steps: widget.asSheet ? words.phoneStepsOrSteps : words.steps,
        note: words.note,
        showTitle: !widget.asSheet,
      ),
      list: _beside(),
      toApps: _toAppsHere,
      footerNote: widget.asSheet || app == ImportApp.kapyBackup
          ? null
          : 'Or drop the files on this window',
      actions: [
        if (words.link case final link?)
          ImportAction(
            key: const ValueKey('import-open-link'),
            label: link.label,
            onPressed: () => unawaited(
              launchUrl(link.url, mode: LaunchMode.externalApplication),
            ),
          ),
        if (folder)
          ImportAction(
            key: const ValueKey('import-choose-files'),
            label: 'Choose files…',
            onPressed: busy ? null : () => unawaited(_choose(app)),
          ),
        ImportAction(
          key: const ValueKey('import-choose'),
          label: reading
              ? (_session.total == 0
                    ? 'Reading…'
                    : 'Reading ${_session.done} of ${_session.total}…')
              : folder
              ? 'Choose a folder…'
              : widget.asSheet
              ? (one ? 'Choose the file' : 'Choose files')
              : (one ? 'Choose the file…' : 'Choose files…'),
          onPressed: busy
              ? null
              : () => unawaited(_choose(app, folder: folder)),
          primary: true,
        ),
      ],
    );
  }

  /// The steps for an app read straight from this device, or signed in to,
  /// with the one button that reads it, or that opens the setting it needs.
  ImportView _readHere(
    ImportApp app,
    ImportAppWords words, {
    required bool reading,
  }) {
    final signsIn = app == ImportApp.microsoftTodo;
    final (String? heading, String? detail) = switch (_session.problem) {
      ImportProblem.notAllowed => (words.notAllowed, words.allowIt),
      ImportProblem.unreachable when signsIn => (
        'Kapy Notes couldn’t reach Microsoft',
        'Check your internet connection and try again. Nothing was imported.',
      ),
      ImportProblem.unreachable => (
        'Kapy Notes couldn’t read ${words.short}',
        'Try again in a moment.',
      ),
      ImportProblem.signedOut => (
        'Microsoft signed you out before your lists were read',
        'Sign in again to carry on. Nothing was imported.',
      ),
      ImportProblem.signInFailed => (
        'That sign-in didn’t work',
        'Try again, or sign in with another Microsoft account.',
      ),
      _ => (null, null),
    };
    final total = _session.total;
    final settings = _session.problem == ImportProblem.notAllowed && !signsIn;
    return ImportView(
      title: widget.asSheet ? app.label : 'Import notes',
      app: app,
      back: widget.asSheet ? () => unawaited(_back()) : null,
      body: ImportSteps(
        app: app,
        heading: heading,
        detail: detail,
        steps: widget.asSheet ? words.phoneStepsOrSteps : words.steps,
        note: words.note,
        showTitle: !widget.asSheet,
      ),
      list: _beside(),
      toApps: _toAppsHere,
      actions: [
        if (settings)
          ImportAction(
            key: const ValueKey('import-open-settings'),
            label: AppPlatform.isMacOS
                ? 'Open System Settings'
                : 'Open Settings',
            onPressed: () => unawaited(
              launchUrl(
                Uri.parse(switch (app) {
                  _ when !AppPlatform.isMacOS => 'app-settings:',
                  ImportApp.appleNotes =>
                    'x-apple.systempreferences:com.apple.preference.security'
                        '?Privacy_Automation',
                  _ =>
                    'x-apple.systempreferences:com.apple.preference.security'
                        '?Privacy_Reminders',
                }),
                mode: LaunchMode.externalApplication,
              ),
            ),
            primary: true,
          )
        else ...[
          if (signsIn && reading)
            ImportAction(
              key: const ValueKey('import-stop-sign-in'),
              label: 'Cancel',
              onPressed: () => unawaited(_session.reset()),
            ),
          ImportAction(
            key: const ValueKey('import-read'),
            label: !reading
                ? (signsIn
                      ? 'Sign in with Microsoft'
                      : 'Read from ${words.short}')
                : total == 0
                ? (signsIn ? 'Waiting for Microsoft…' : 'Reading…')
                : signsIn
                ? 'Reading ${math.min(_session.done + 1, total)} of $total '
                      '${total == 1 ? 'list' : 'lists'}…'
                : 'Reading ${_session.done} of $total…',
            onPressed: reading
                ? null
                : () => unawaited(_read(const [], app: app)),
            primary: true,
          ),
        ],
      ],
    );
  }

  ImportView _preview() {
    final plan = _session.plan!;
    final app = _session.app!;
    final cut = plan.read.cutOff;
    final title = widget.asSheet ? app.label : 'Import notes';
    final shown = widget.asSheet ? app : null;

    final groups = _session.groups;
    final choosing =
        groups.isNotEmpty &&
        groups.any(
          (g) => g.open + g.finished > 0 && !_session.alreadyHere(g.key),
        );
    final nothing = _session.problem == ImportProblem.nothing;
    final parts = [
      for (final skip in plan.read.skipped)
        if (skip.reason == ImportSkipReason.partMissing && skip.name != null)
          skip.name!,
    ];
    if (nothing && app == ImportApp.microsoftTodo) {
      return ImportView(
        title: title,
        app: shown,
        back: () => unawaited(_back()),
        body: const ImportMessage(
          heading: 'No tasks to import',
          detail:
              'This Microsoft account’s lists are empty. If your lists are '
              'in another account, sign in with that one.',
        ),
        actions: [
          ImportAction(
            key: const ValueKey('import-sign-in-again'),
            label: 'Use another account',
            onPressed: () => unawaited(_read(const [], app: app)),
          ),
          ImportAction(
            key: const ValueKey('import-done'),
            label: 'Done',
            onPressed: _finish,
            primary: true,
          ),
        ],
      );
    }
    if (nothing || (plan.nothingNew && !choosing)) {
      final broken = nothing && cut.isNotEmpty;
      return ImportView(
        title: title,
        app: shown,
        back: () => unawaited(_back()),
        body: ImportMessage(
          heading: broken
              ? '${_names(cut)} couldn’t be read'
              : nothing
              ? 'Nothing to import here'
              : 'Everything here is already in Kapy Notes',
          detail: broken
              ? 'It may have been cut off, so try ${_fetching(app)} it again.'
              : nothing && app == ImportApp.appleCopy && parts.isNotEmpty
              ? 'This is only part of Apple’s copy. Choose every part '
                    'together to bring your notes.'
              : nothing && app == ImportApp.appleCopy
              ? 'Apple’s copy has no notes to bring. With Advanced Data '
                    'Protection on, it can’t include them.'
              : nothing && _session.readsHere(app)
              ? '${ImportAppWords.of(app).short} has nothing to import.'
              : nothing
              ? 'These files hold no notes or tasks.'
              : 'Nothing new to add.',
        ),
        actions: [
          ImportAction(
            key: const ValueKey('import-done'),
            label: 'Done',
            onPressed: _finish,
          ),
        ],
      );
    }

    final count = plan.noteTotal;
    final limit = plan.noteLimit;
    final billing = widget.account?.billing;
    return ImportView(
      title: title,
      app: shown,
      back: () => unawaited(_back()),
      body: ImportSummary(
        source: _inputLabel,
        heading: cut.isEmpty
            ? _counts(plan)
            : 'Part of ${_names(cut)} couldn’t be read',
        lines: [
          if (cut.isNotEmpty)
            '$count ${count == 1 ? 'note is' : 'notes are'} ready. The rest '
                'may have been cut off, so try ${_fetching(app)} '
                '${cut.length == 1 ? 'that' : 'those'} again.'
          else
            ImportAppWords.of(app).goes(plan),
        ],
        choice: groups.isEmpty
            ? null
            : ImportListChoice(
                groups: [
                  for (final group in groups)
                    (
                      group: group,
                      picked: _session.picked.contains(group.key),
                      here: _session.alreadyHere(group.key),
                    ),
                ],
                finished: _session.finished,
                onPick: (key, picked) =>
                    _session.pickGroup(key, picked: picked),
                onFinished: _session.bringFinished,
                asSheet: widget.asSheet,
              ),
        leftOut: _leftOut(plan, app),
        limit: plan.readOnly == 0 || limit == null
            ? null
            : 'You can edit $limit notes on Free. The other '
                  '${plan.readOnly == 1 ? 'note' : plan.readOnly} you import '
                  'can be read, copied and exported.',
        onUpgrade: plan.readOnly == 0 || billing == null
            ? null
            : () => unawaited(
                showProSheet(context, billing: billing, signIn: widget.signIn),
              ),
        storage: plan.storageShort == 0
            ? null
            : 'Your pictures and files need ${_size(plan.fileBytes)} and you '
                  'have ${_size(plan.storageRoom ?? 0)} left. Everything will '
                  'be on this device; what doesn’t fit won’t reach your other '
                  'devices until you add room.',
      ),
      actions: [
        if (!widget.asSheet)
          ImportAction(
            key: const ValueKey('import-back'),
            label: cut.isEmpty ? 'Back' : 'Cancel',
            onPressed: () => unawaited(_back()),
          ),
        ImportAction(
          key: const ValueKey('import-confirm'),
          label: count == 0
              ? 'Pick a list'
              : 'Import $count ${count == 1 ? 'note' : 'notes'}',
          onPressed: count == 0 ? null : () => unawaited(_session.write()),
          primary: true,
        ),
      ],
    );
  }

  ImportView _progress() {
    final palette = context.palette;
    final total = _session.total;
    return ImportView(
      title: widget.asSheet ? _session.app!.label : 'Import notes',
      app: widget.asSheet ? _session.app : null,
      body: ImportProgress(
        pie: ChecklistPie(
          done: _session.done,
          total: math.max(total, 1),
          fill: palette.accentFill,
          check: palette.accentFill,
        ),
        heading:
            'Importing ${_session.done} of $total '
            '${total == 1 ? 'note' : 'notes'}',
        detail: 'Stopping keeps what’s in so far. You can undo it after.',
      ),
      actions: [
        ImportAction(
          key: const ValueKey('import-stop'),
          label: 'Stop',
          onPressed: _session.stop,
        ),
      ],
    );
  }

  ImportView _done() {
    final result = _session.result!;
    final plan = _session.plan!;
    final app = _session.app!;
    final title = widget.asSheet ? app.label : 'Import notes';
    final shown = widget.asSheet ? app : null;
    final close = widget.asSheet ? 'Done' : null;
    if (_session.undone) {
      return ImportView(
        title: title,
        app: shown,
        close: close,
        body: const ImportMessage(
          heading: 'Import undone',
          detail: 'The notes are in Recently deleted for 30 days.',
        ),
        actions: [
          ImportAction(
            key: const ValueKey('import-put-back'),
            label: 'Put back',
            onPressed: () => unawaited(_session.putBack()),
          ),
        ],
      );
    }
    final notes = result.notes;
    final tasks = plan.taskTotal;
    final heading = result.stopped
        ? 'Imported $notes of ${plan.noteTotal} notes'
        : 'Imported $notes ${notes == 1 ? 'note' : 'notes'}'
              '${tasks == 0 ? '' : ' and $tasks ${tasks == 1 ? 'task' : 'tasks'}'}';
    return ImportView(
      title: title,
      app: shown,
      close: close,
      body: ImportSummary(
        heading: heading,
        large: true,
        lines: [
          ImportAppWords.of(
            app,
          ).went(plan, unfiled: result.unfiled, notes: result.notes),
        ],
        leftOut: _leftOut(plan, app, result: result),
      ),
      actions: [
        ImportAction(
          key: const ValueKey('import-undo'),
          label: 'Undo',
          onPressed: notes == 0 ? null : _session.undo,
        ),
        if (widget.onShowFolder != null &&
            result.rootFolderId != null &&
            result.unfiled < notes)
          ImportAction(
            key: const ValueKey('import-show-notes'),
            label: 'Show notes',
            onPressed: _showNotes,
            primary: true,
          )
        else if (!widget.asSheet)
          ImportAction(
            key: const ValueKey('import-done'),
            label: 'Done',
            onPressed: _finish,
            primary: true,
          ),
      ],
    );
  }

  ImportView _backupPreview(ArchiveContents contents) {
    final plan = _backupPlan(contents);
    final manifest = contents.manifest!;
    final count = plan.applyCount;
    return ImportView(
      title: widget.asSheet ? ImportApp.kapyBackup.label : 'Import notes',
      app: widget.asSheet ? ImportApp.kapyBackup : null,
      back: () => unawaited(_back()),
      body: ImportBackupPreview(
        saved:
            'Saved ${_day(manifest.exportedAt)} · '
            '${manifest.notes.length} notes',
        // On a device with nothing on it there is only one sensible answer.
        mode: widget.notes.allNotes.isEmpty ? null : _mode,
        onMode: (mode) => setState(() => _mode = mode),
        lines: _backupLines(plan),
        problems: plan.problems,
      ),
      actions: [
        if (!widget.asSheet)
          ImportAction(label: 'Back', onPressed: () => unawaited(_back())),
        ImportAction(
          key: const ValueKey('import-confirm'),
          label: plan.isEmpty
              ? 'Nothing to import'
              : 'Import $count ${count == 1 ? 'note' : 'notes'}',
          onPressed: plan.isEmpty ? null : () => unawaited(_restore(contents)),
          primary: true,
        ),
      ],
    );
  }

  ImportView _backupDone(int written) => ImportView(
    title: widget.asSheet ? ImportApp.kapyBackup.label : 'Import notes',
    app: widget.asSheet ? ImportApp.kapyBackup : null,
    close: widget.asSheet ? 'Done' : null,
    body: ImportMessage(
      heading: written == 0
          ? 'Everything in this backup is already here'
          : 'Imported $written ${written == 1 ? 'note' : 'notes'}',
    ),
    actions: [
      ImportAction(
        key: const ValueKey('import-done'),
        label: 'Done',
        onPressed: _finish,
        primary: true,
      ),
    ],
  );

  List<String> _backupLines(backup.ImportPlan plan) {
    String count(int value, String noun) =>
        '$value ${value == 1 ? noun : '${noun}s'}';
    final same = plan.countOf(backup.ImportOutcome.alreadyHere);
    final newer = plan.countOf(backup.ImportOutcome.keptNewer);
    final deleted = plan.countOf(backup.ImportOutcome.deletedSince);
    final missing = plan.countOf(backup.ImportOutcome.missingFile);
    return [
      if (plan.mode == backup.ImportMode.copies)
        '${count(plan.applyCount, 'note')} will be added as copies.'
      else if (plan.applyCount == 0)
        'No notes need writing.'
      else
        '${count(plan.applyCount, 'note')} will be written.',
      if (same > 0) '${count(same, 'note')} already up to date.',
      if (newer > 0)
        '${count(newer, 'note')} kept because this device has a newer copy.',
      if (deleted > 0) '${count(deleted, 'note')} deleted since this backup.',
      if (missing > 0) '${count(missing, 'note')} missing from the backup.',
      if (plan.handEditedCount > 0)
        '${count(plan.handEditedCount, 'file')} edited since the backup; '
            'formatting will be read from the text.',
    ];
  }

  List<String> _leftOut(
    ImportPlan plan,
    ImportApp app, {
    ImportResult? result,
  }) {
    final skipped = plan.read.skipped;
    int count(ImportSkipReason reason) =>
        skipped.where((s) => s.reason == reason).length;
    List<String> named(ImportSkipReason reason) => [
      for (final s in skipped)
        if (s.reason == reason && s.name != null) s.name!,
    ];
    final short = ImportAppWords.of(app).short;
    final locked = count(ImportSkipReason.locked);
    final empty = count(ImportSkipReason.empty);
    final trashed = count(ImportSkipReason.trashed);
    final unreadable = named(ImportSkipReason.unreadable);
    final unnamed = count(ImportSkipReason.unreadable) - unreadable.length;
    final big = [
      ...named(ImportSkipReason.tooBig),
      ...(result?.tooBig ?? plan.tooBig),
    ];
    final stayed = named(ImportSkipReason.filesStayed);
    final flagged = count(ImportSkipReason.flaggedEmail);
    final drawings = named(ImportSkipReason.drawing);
    final parts = named(ImportSkipReason.partMissing);
    final words = plan.repeatsInWords;
    final unread = result?.unread ?? const <String>[];
    final them = locked == 1 ? 'it' : 'them';
    final again = _session.readsHere(app) ? 'import' : 'export';
    return [
      if (app == ImportApp.microsoftTodo)
        'List groups, My Day, sharing and links to emails',
      if (app == ImportApp.appleCopy)
        'Locked notes, tables and how your words looked, which Apple’s copy '
            'leaves out',
      if (parts.isNotEmpty) _partsLeft(parts),
      if (locked > 0)
        '$locked locked ${locked == 1 ? 'note' : 'notes'}. Unlock $them in '
            '$short and $again again to bring $them.',
      if (trashed > 0)
        '$trashed ${trashed == 1 ? 'note' : 'notes'} in '
            '${app == ImportApp.appleNotes || app == ImportApp.appleCopy ? 'Recently Deleted' : '$short’s bin'}',
      if (stayed.isNotEmpty)
        'Pictures or files stayed in $short for ${stayed.length} '
            '${stayed.length == 1 ? 'note' : 'notes'}: ${stayed.join(', ')}',
      if (drawings.isNotEmpty)
        'Drawings stayed in $short for ${drawings.length} '
            '${drawings.length == 1 ? 'note' : 'notes'}: ${drawings.join(', ')}',
      if (empty > 0) '$empty empty ${empty == 1 ? 'note' : 'notes'}',
      if (flagged > 0)
        '$flagged flagged ${flagged == 1 ? 'email' : 'emails'}, which '
            '${flagged == 1 ? 'stays' : 'stay'} in Outlook',
      if (words > 0)
        '${words == 1 ? 'A repeat' : '$words repeats'} Kapy Notes can’t '
            'follow yet, written after ${words == 1 ? 'its task' : 'their tasks'} '
            'instead',
      if (unread.isNotEmpty)
        '${unread.length} ${unread.length == 1 ? 'file' : 'files'} '
            'couldn’t be brought from $short: ${unread.join(', ')}',
      if (big.isNotEmpty)
        '${big.length} ${big.length == 1 ? 'file' : 'files'} over '
            '${plan.maxFileBytes ~/ (1024 * 1024)} MB: ${big.join(', ')}',
      if (unreadable.isNotEmpty)
        '${unreadable.length} ${unreadable.length == 1 ? 'file' : 'files'} '
            'couldn’t be read: ${unreadable.join(', ')}',
      if (unnamed > 0)
        '$unnamed ${unnamed == 1 ? 'note' : 'notes'} couldn’t be read from '
            '$short',
    ];
  }

  static String _counts(ImportPlan plan) {
    String n(int value, String noun) =>
        '$value ${value == 1 ? noun : '${noun}s'}';
    final kept = [
      for (final entry in plan.writing)
        if (entry.fate == ImportFate.fresh)
          for (final place in entry.note.content.files)
            if (place.file.size <= plan.maxFileBytes) place.file,
    ];
    final pictures = kept.where((file) => file.isImage).length;
    final files = kept.length;
    final parts = [
      n(plan.noteTotal, 'note'),
      if (plan.taskTotal > 0) n(plan.taskTotal, 'task'),
      if (files > 0)
        pictures == files
            ? n(files, 'picture')
            : pictures == 0
            ? n(files, 'file')
            : '$files pictures and files',
    ];
    if (parts.length == 2 && !parts.last.contains(' and ')) {
      return '${parts.first} and ${parts.last}';
    }
    return parts.join(', ');
  }

  static String _names(List<String> names) => switch (names.length) {
    0 => '',
    1 => names.single,
    2 => '${names.first} and ${names.last}',
    _ => '${names.first} and ${names.length - 1} more',
  };

  static String _article(ImportApp app) =>
      '${RegExp('^[AEIOU]').hasMatch(app.label) ? 'an' : 'a'} ${app.label}';

  static String _size(int bytes) {
    const gb = 1024 * 1024 * 1024;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(1)} GB';
    return '${(bytes / (1024 * 1024)).ceil()} MB';
  }

  static String _day(DateTime at) {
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
    final local = at.toLocal();
    return '${local.day} ${months[local.month - 1]} ${local.year}';
  }

  static List<String> _extensions(ImportApp app) => switch (app) {
    ImportApp.evernote => const ['enex'],
    ImportApp.keep ||
    ImportApp.appleCopy ||
    ImportApp.kapyBackup => const ['zip'],
    ImportApp.todoist => const ['zip', 'csv'],
    ImportApp.ticktick => const ['csv'],
    ImportApp.appleNotes ||
    ImportApp.other ||
    ImportApp.reminders => const ['md', 'markdown', 'txt'],
    ImportApp.microsoftTodo => const [],
  };
}
