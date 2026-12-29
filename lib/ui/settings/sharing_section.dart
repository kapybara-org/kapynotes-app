import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../billing/billing.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../data/note.dart';
import '../../data/notes_store.dart';
import '../../pages/note_pages.dart' show LivePage, NotePages;
import '../../sync/account.dart';
import '../../sync/joining.dart';
import '../../sync/safety.dart';
import '../../sync/sharing.dart';
import '../../sync/spaces.dart';
import '../../sync/sync_api.dart' show SyncRefusedException;
import '../context_menu.dart';
import '../editor/editor_context_menu.dart';
import '../join/join_link_sheet.dart';
import '../join/joining_ui.dart';
import '../profile_avatar.dart';
import '../safety_dialogs.dart';
import '../settings_rows.dart';
import '../shared_sign.dart' show pageAsItWas;
import '../sharing_sheet.dart';
import '../sidebar_timestamp.dart';
import '../store_rating_scope.dart';

/// Settings → Sharing: the people this account shares notes with, and what
/// each of them can see.
///
/// Before the account can share, it says what stands in the way, as the
/// account's own pane does. [page] names a page one level in: a person's,
/// joining, the invitations sent, or the people blocked.
class SharingSection extends StatelessWidget {
  const SharingSection({
    super.key,
    required this.account,
    required this.notes,
    this.displayTime = _asIs,
    this.page,
    this.start,
    this.onStarted,
    this.onOpen,
    this.onBack,
    this.onOpenNote,
    this.onShareNote,
    this.onShowPlan,
  });

  final Account account;
  final NotesStore notes;
  final DateTime Function(DateTime) displayTime;
  final String? page;
  final SharingStart? start;
  final VoidCallback? onStarted;
  final ValueChanged<String>? onOpen;
  final VoidCallback? onBack;
  final ValueChanged<String>? onOpenNote;
  final ValueChanged<String>? onShareNote;
  final VoidCallback? onShowPlan;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: account,
    builder: (context, _) {
      final sharing = account.sharing;
      if (sharing == null) {
        return SettingsGroup(
          children: [
            SettingsRow(
              title: switch (account.state) {
                AccountState.signedOut =>
                  'Sign in, and unlock your notes, to share them with people.',
                AccountState.needsProfile =>
                  'Finish your profile before sharing notes.',
                AccountState.needsPassphrase =>
                  'Save your passphrase to start sharing notes.',
                AccountState.locked ||
                AccountState.keysChanged => 'Unlock your notes to share them.',
                _ => 'Sharing becomes available once your notes are unlocked.',
              },
            ),
          ],
        );
      }
      return SharingSectionBody(
        sharing: sharing,
        notes: notes,
        pages: account.pages,
        billing: account.billing,
        displayTime: displayTime,
        page: page,
        start: start,
        onStarted: onStarted,
        onOpen: onOpen,
        onBack: onBack,
        onOpenNote: onOpenNote,
        onShareNote: onShareNote,
        onShowPlan: onShowPlan,
      );
    },
  );
}

DateTime _asIs(DateTime time) => time.toLocal();

/// Where Settings → Sharing opens, when whatever opened it chose.
class SharingStart {
  /// The page of the person with this address.
  const SharingStart.person(String this.person) : picking = false;

  /// Share with someone, unless the plan does not include starting to share.
  const SharingStart.picking() : person = null, picking = true;

  final String? person;
  final bool picking;
}

/// Sharing's pages one level in, by id.
abstract final class SharingPages {
  static const join = 'join';
  static const sent = 'sent';
  static const blocked = 'blocked';
  static const _person = 'person:';

  /// The page of the person with [email].
  static String person(String email) => '$_person${email.toLowerCase()}';

  static String? personOf(String page) =>
      page.startsWith(_person) ? page.substring(_person.length) : null;

  /// What the toolbar calls [page], or null for no such page.
  static String? title(Sharing? sharing, String page) {
    if (personOf(page) case final email?) {
      for (final person in sharing?.people ?? const <SharePerson>[]) {
        if (person.email.toLowerCase() == email) return person.name;
      }
      return email;
    }
    return switch (page) {
      join => 'Join with a link or code',
      sent => 'Invitations you sent',
      blocked => 'Blocked people',
      _ => null,
    };
  }
}

/// The section's contents, given a [Sharing] directly, so a test can mount it
/// without a whole signed-in [Account].
class SharingSectionBody extends StatefulWidget {
  const SharingSectionBody({
    super.key,
    required this.sharing,
    required this.notes,
    this.pages,
    this.billing,
    this.displayTime = _asIs,
    this.page,
    this.start,
    this.onStarted,
    this.onOpen,
    this.onBack,
    this.onOpenNote,
    this.onShareNote,
    this.onShowPlan,
  });

  final Sharing sharing;
  final NotesStore notes;

  /// The account's pages, for Pages you share, each with its Switch off.
  final NotePages? pages;

  /// Says whether the plan includes starting to share. Null, or no answer
  /// yet, leaves the server to say so if it does not.
  final Billing? billing;
  final DateTime Function(DateTime) displayTime;

  /// The page one level in, from [SharingPages]; null is the list.
  final String? page;

  /// Where the list opens. Null opens on everyone.
  final SharingStart? start;

  /// Called once [start] has been acted on, so it is not acted on again.
  final VoidCallback? onStarted;

  /// Opens a page one level in, by its [SharingPages] id.
  final ValueChanged<String>? onOpen;

  /// Back out of the page to the list.
  final VoidCallback? onBack;

  /// Leaves settings for a note. Null leaves Open out.
  final ValueChanged<String>? onOpenNote;

  /// Leaves settings for a note with its Share open, from its page's row.
  final ValueChanged<String>? onShareNote;

  /// Goes to the plan, from the Pro line.
  final VoidCallback? onShowPlan;

  @override
  State<SharingSectionBody> createState() => _SharingSectionBodyState();
}

class _SharingSectionBodyState extends State<SharingSectionBody> {
  final _code = TextEditingController();
  bool _busy = false;

  /// The one thing that went wrong, said under the group it happened in.
  ({String at, String text})? _error;

  Sharing get _sharing => widget.sharing;

  @override
  void initState() {
    super.initState();
    _sharing.addListener(_changed);
    _sharing.presenceChanges.addListener(_changed);
    widget.billing?.addListener(_changed);
    widget.pages?.addListener(_changed);
    unawaited(_refreshQuietly());
    final start = widget.start;
    if (widget.page == null && start != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.onStarted?.call();
        if (start.person case final email?) {
          widget.onOpen?.call(SharingPages.person(email));
        } else if (start.picking && _idle && _mayStart) {
          unawaited(_pick(null));
        }
      });
    }
  }

  @override
  void dispose() {
    _sharing.removeListener(_changed);
    _sharing.presenceChanges.removeListener(_changed);
    widget.billing?.removeListener(_changed);
    widget.pages?.removeListener(_changed);
    _code.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshQuietly() async {
    try {
      await _sharing.refresh();
    } on Object {
      // Offline: what was last seen still shows.
    }
  }

  bool get _mayStart => widget.billing?.entitlements?.sharing ?? true;

  /// Whether Settings counts invitations beside Sharing: on Pro and its
  /// trial, and until the plan is known.
  bool get _counted {
    final billing = widget.billing;
    return billing?.entitlements == null || billing!.hasPro;
  }

  bool get _idle => !_busy && !_sharing.isOffline;

  /// Runs one action. A failure is said once, under [at], and nowhere else;
  /// [done] is said as a toast, with Undo when [undo] can take it back; [undo]
  /// answers with what to say once it has.
  Future<bool> _run(
    String at,
    Future<void> Function() action, {
    String? done,
    Future<String> Function()? undo,
  }) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      try {
        await action();
      } on SyncRefusedException catch (error) {
        if (error.code != termsRequiredCode || !mounted) rethrow;
        final accepted = await showSharingTermsSheet(
          context,
          sharing: _sharing,
        );
        if (!accepted || !mounted) return false;
        await action();
      }
      if (mounted && done != null) {
        final overlay = Overlay.of(context, rootOverlay: true);
        Toast.show(
          context,
          done,
          action: undo == null ? null : 'Undo',
          onAction: undo == null
              ? null
              : () => unawaited(undoSharing(overlay, undo)),
        );
      }
      return true;
    } catch (error) {
      if (mounted) {
        setState(() => _error = (at: at, text: describeSharingError(error)));
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Who is who

  static String _first(String name) => name.trim().split(' ').first;

  static String _count(int count) => count == 1 ? '1 note' : '$count notes';

  static String _access(SpaceRole role) =>
      role.canEdit ? 'Can edit' : 'Can view';

  List<Note> _visible(List<Note> notes) => [
    for (final note in notes)
      if (!note.isHidden) note,
  ];

  /// Every shared space between this account and [email]: the ones it owns
  /// with them in, invited or joined, and the ones they own.
  List<Space> _spacesWith(String email) => [
    for (final space in _sharing.teams)
      if (space.isOwner
          ? space
                    .othersThan(_sharing.userId)
                    .any((member) => member.email.toLowerCase() == email) ||
                space.invites.any(
                  (invite) => invite.email.toLowerCase() == email,
                )
          : space.member(space.ownerId)?.email.toLowerCase() == email)
        space,
  ];

  bool _here(SharePerson person) =>
      person.userId != null &&
      _spacesWith(person.email).any(
        (space) => _sharing
            .presentIn(space.id)
            .any((other) => other.userId == person.userId),
      );

  /// What [email] may do with a note this account owns, or null when they
  /// are not on it.
  ({SpaceRole role, bool invited})? _accessOf(Note note, String email) {
    final space = _sharing.spaceOf(note);
    if (space == null) return null;
    for (final member in space.othersThan(_sharing.userId)) {
      if (member.email.toLowerCase() == email) {
        return (role: member.role, invited: false);
      }
    }
    for (final invite in space.invites) {
      if (invite.email.toLowerCase() == email) {
        return (role: invite.role, invited: true);
      }
    }
    return null;
  }

  /// A state worth more than the counts, when there is one.
  String? _trouble(SharePerson person) {
    final first = _first(person.name);
    final spaces = _spacesWith(person.email);
    if (spaces.any(
      (space) => _sharing.trust
          .warningsFor(space.id)
          .any((warning) => warning.userId == person.userId),
    )) {
      return "$first's safety code changed. Check it's really them before "
          'you share more';
    }
    for (final space in spaces) {
      if (_sharing.needsPro(space.id)) {
        return space.isOwner
            ? 'Paused until you have Pro'
            : 'Paused until you or $first has Pro';
      }
    }
    if (spaces.any((space) => !space.isOwner && !_sharing.holdsKey(space.id))) {
      return 'Waiting for $first to let you in';
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Asking first

  Future<T?> _menu<T>(
    BuildContext button,
    List<({T value, String label})> items,
  ) {
    final box = button.findRenderObject() as RenderBox?;
    if (box == null) return Future<T?>.value();
    return showKapyContextMenu<T>(
      context: button,
      globalPosition: box.localToGlobal(
        Offset(box.size.width, box.size.height + 4),
      ),
      items: [
        for (final item in items)
          PopupMenuItem<T>(
            value: item.value,
            height: 36,
            child: Text(item.label),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Invitations to this account

  Future<void> _inviteMenu(BuildContext button, PendingInvite invite) async {
    final name = invite.inviterDisplayName;
    final choice = await _menu<String>(button, [
      (value: 'report', label: 'Report…'),
      (value: 'block', label: 'Block $name…'),
    ]);
    if (!mounted) return;
    if (choice == 'report') {
      await showReportDialog(
        context,
        sharing: _sharing,
        target: ReportTarget.invitation(
          token: invite.token,
          email: invite.invitedBy,
        ),
      );
    } else if (choice == 'block') {
      final ok = await showSettingsConfirm(
        context,
        title: 'Block $name?',
        body:
            'They can’t invite you again, and this invitation goes away. '
            'You can unblock them here, under Blocked people.',
        action: 'Block',
        actionKey: const ValueKey('block-confirm'),
      );
      if (!ok || !mounted) return;
      await _run(
        'invites',
        () => _sharing.blockPerson(invite.invitedBy),
        done: 'Blocked $name',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // A person

  Future<void> _pick(SharePerson? person) async {
    final shared = await showDialog<String>(
      context: context,
      builder: (context) => SharePicker(
        sharing: _sharing,
        notes: widget.notes,
        person: person,
        displayTime: widget.displayTime,
      ),
    );
    if (shared != null && mounted) Toast.show(context, shared);
  }

  Future<void> _report(SharePerson person) async {
    final spaces = _spacesWith(person.email);
    if (spaces.isEmpty) return;
    await showReportDialog(
      context,
      sharing: _sharing,
      target: ReportTarget.member(
        spaceId: spaces.first.id,
        email: person.email,
        name: person.name,
      ),
    );
  }

  Future<void> _block(SharePerson person) async {
    final first = _first(person.name);
    final ok = await showSettingsConfirm(
      context,
      title: 'Block ${person.name}?',
      body:
          '$first loses access to everything you share, you leave what '
          '$first shares with you (keeping copies), and $first can’t '
          'invite you again.',
      action: 'Block',
      actionKey: const ValueKey('block-confirm'),
    );
    if (!ok || !mounted) return;
    final blocked = await _run(
      'person',
      () => _sharing.blockEverywhere(person.email),
      done: 'Blocked ${person.name}',
    );
    if (blocked && mounted) widget.onBack?.call();
  }

  Future<void> _accessMenu(
    BuildContext button,
    Note note,
    SharePerson person,
    ({SpaceRole role, bool invited}) access,
  ) async {
    final choice = await _menu<SpaceRole?>(button, [
      if (!access.invited) ...[
        (value: SpaceRole.member, label: 'Can edit'),
        (value: SpaceRole.viewer, label: 'Can view'),
      ],
      (value: SpaceRole.owner, label: 'Stop sharing this note'),
    ]);
    if (choice == null || !mounted) return;
    final first = _first(person.name);
    final title = _titleOf(note);
    final sharing = _sharing;
    if (choice == SpaceRole.owner) {
      final ok = await showSettingsConfirm(
        context,
        title: 'Stop sharing “$title” with $first?',
        body:
            '$first stops seeing this note. It stays in your notes, with '
            'everything $first wrote.',
        action: 'Stop sharing',
        actionKey: const ValueKey('stop-sharing-confirm'),
      );
      if (!ok || !mounted) return;
      await _run(
        'mine',
        () => _sharing.removeFromNote(note.id, person.email),
        done: 'Stopped sharing “$title” with $first',
        undo: () async {
          await sharing.addPerson(note.id, person.email, role: access.role);
          return sharing.memberOn(note.id, person.email) == null
              ? 'Invitation sent to ${person.email}'
              : '$first can see “$title” again';
        },
      );
      return;
    }
    if (choice.canEdit == access.role.canEdit) return;
    final together = _visible(_sharing.notesIn(note.spaceId!)).length;
    if (together > 1) {
      final ok = await showSettingsConfirm(
        context,
        title: choice.canEdit ? 'Let $first edit?' : 'Let $first only view?',
        body:
            '$first sees $together notes you share together, and the change '
            'is for all of them.',
        action: 'Change access',
        destructive: false,
        actionKey: const ValueKey('change-access-confirm'),
      );
      if (!ok || !mounted) return;
    }
    await _run(
      'mine',
      () => _sharing.changeAccessTo(note.id, person.email, choice),
      done: '$first ${choice.canEdit ? 'can edit' : 'can view'} now',
    );
  }

  Future<void> _receivedMenu(
    BuildContext button,
    Note note,
    SharePerson person,
  ) async {
    final open = widget.onOpenNote;
    final choice = await _menu<String>(button, [
      if (open != null) (value: 'open', label: 'Open'),
      (value: 'copy', label: 'Make a private copy'),
      (value: 'leave', label: 'Leave this note'),
    ]);
    if (!mounted) return;
    final first = _first(person.name);
    final title = _titleOf(note);
    switch (choice) {
      case 'open':
        open?.call(note.id);
      case 'copy':
        await _run(
          'theirs',
          () => _sharing.makePrivateCopy(note.id),
          done: 'Copied to your notes',
        );
      case 'leave':
        final spaceId = note.spaceId!;
        final together = _visible(_sharing.notesIn(spaceId)).length;
        final keep = await askFirst(
          context,
          title: together > 1
              ? 'Leave $together notes from $first?'
              : 'Leave “$title”?',
          body: together > 1
              ? '$first shares “$title” together with ${together - 1} more, '
                    'so you leave all of them. You stop seeing $first’s '
                    'changes, and $first keeps the notes.'
              : 'You stop seeing $first’s changes. $first keeps the note.',
          action: 'Leave',
          option: together > 1
              ? 'Keep private copies'
              : 'Keep a private copy in my notes',
        );
        if (keep == null || !mounted) return;
        await _run(
          'theirs',
          () => _sharing.leave(spaceId, keepCopies: keep),
          done: keep ? 'Left. Your copy is in your notes' : 'Left',
        );
    }
  }

  Future<void> _stopSharingWith(SharePerson person) async {
    final first = _first(person.name);
    final mine = _visible(_sharing.notesSharedWith(person.email));
    final ok = await showSettingsConfirm(
      context,
      title: 'Stop sharing with $first?',
      body:
          '$first loses access to the ${_count(mine.length)} you share. They '
          'stay in your notes, with every change. Notes $first shares with '
          "you aren't affected.",
      action: 'Stop sharing',
      actionKey: const ValueKey('stop-sharing-confirm'),
    );
    if (!ok || !mounted) return;
    final before = {
      for (final note in mine)
        if (_accessOf(note, person.email) case final access?)
          note.id: access.role,
    };
    final sharing = _sharing;
    await _run(
      'stop',
      () => _sharing.stopSharingWith(person.email),
      done: 'Stopped sharing with $first',
      undo: () async {
        for (final MapEntry(key: id, value: role) in before.entries) {
          await sharing.addPerson(id, person.email, role: role);
        }
        return before.keys.any(
              (id) => sharing.memberOn(id, person.email) != null,
            )
            ? 'Shared again with $first'
            : 'Invitation sent to $first';
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Invitations this account sent

  Future<void> _copyLink(String token) async {
    await Clipboard.setData(
      ClipboardData(text: _sharing.inviteLink(token).toString()),
    );
    if (mounted) Toast.show(context, 'Invitation link copied');
  }

  Future<void> _cancel(Space space, SpaceInvite invite) async {
    final ok = await showSettingsConfirm(
      context,
      title: 'Cancel the invitation to ${invite.email}?',
      body:
          'The invitation and its link stop working. The notes stay as '
          'they are.',
      action: 'Cancel invitation',
      cancel: 'Keep it',
      actionKey: const ValueKey('cancel-invitation-confirm'),
    );
    if (!ok || !mounted) return;
    await _run(
      'sent',
      () => _sharing.revokeInvite(space.id, invite.token),
      done: 'Invitation to ${invite.email} cancelled',
    );
  }

  static String _expiry(DateTime expiresAt) {
    final days = (expiresAt.difference(DateTime.now()).inMinutes / 1440).ceil();
    return switch (days) {
      <= 1 => 'expires today',
      2 => 'expires tomorrow',
      _ => 'expires in $days days',
    };
  }

  // ---------------------------------------------------------------------------
  // Joining

  /// A pasted invitation: the code on its own, or the whole link.
  static String _tokenFrom(String typed) {
    final trimmed = typed.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        uri.pathSegments.length >= 2 &&
        uri.pathSegments.first == 'join') {
      return uri.pathSegments[1];
    }
    return trimmed.split('/').last;
  }

  Future<void> _join() async {
    // A space's link asks the owner rather than joining outright, so it opens
    // the sheet that says what the space is before anything is asked.
    final target = parseJoinTarget(_code.text);
    if (target is SpaceLinkTarget) {
      final joining = JoiningScope.of(context);
      if (joining == null) return;
      _code.clear();
      await showJoinLinkSheet(
        context,
        token: target.token,
        joining: joining,
        sharing: _sharing,
      );
      return;
    }
    final token = target?.token ?? _tokenFrom(_code.text);
    if (token.isEmpty) return;
    String? joined;
    await _run('join', () async {
      final space = await _sharing.acceptInvite(token);
      _code.clear();
      joined = space.titleFor(_sharing.userId);
    });
    if (joined != null && mounted) {
      Toast.show(context, joinedLine);
      widget.onBack?.call();
    }
  }

  // ---------------------------------------------------------------------------
  // Drawing

  String _day(DateTime time) {
    final day = SidebarTimestamp.glance(
      time,
      now: DateTime.now(),
      displayTime: widget.displayTime,
      today: true,
      clock: false,
    );
    return day == 'Today' || day == 'Yesterday' ? day.toLowerCase() : day;
  }

  Widget get _gap => SizedBox(height: SettingsMetrics.groupGap);

  Widget _errorAt(String at) {
    final error = _error;
    if (error == null || error.at != at) return const SizedBox.shrink();
    return Semantics(
      liveRegion: true,
      child: SettingsNote(
        error.text,
        key: const ValueKey('sharing-error'),
        color: context.palette.dangerText,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final email = page == null ? null : SharingPages.personOf(page);
    final person = email == null
        ? null
        : _sharing.people
              .where((person) => person.email.toLowerCase() == email)
              .firstOrNull;
    if (email != null && person == null) {
      // Blocked, or nothing is shared any more: their page has gone.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onBack?.call();
      });
    }
    final children = switch (page) {
      null => _list(_sharing.people),
      SharingPages.join => _joinPage(),
      SharingPages.sent => _sentPage(),
      SharingPages.blocked => _blockedPage(),
      _ => person == null ? const <Widget>[] : _page(person),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_sharing.isOffline) ...[
          SettingsNote(
            _sharing.noNetwork
                ? "You're offline. What's here stays as it is, and changes "
                      "wait until you're back."
                : "Can't reach sharing right now. What's here stays as it "
                      "is, and changes wait until it's back.",
            key: const ValueKey('sharing-offline'),
          ),
          _gap,
        ],
        ...children,
      ],
    );
  }

  /// What a person's row says at its end: trouble first, else how many notes
  /// go between you.
  String _status(SharePerson person) {
    final spaces = _spacesWith(person.email);
    if (spaces.any(
      (space) => _sharing.trust
          .warningsFor(space.id)
          .any((warning) => warning.userId == person.userId),
    )) {
      return 'Check safety code';
    }
    if (spaces.any((space) => _sharing.needsPro(space.id))) return 'Paused';
    if (spaces.any((space) => !space.isOwner && !_sharing.holdsKey(space.id))) {
      return 'Waiting';
    }
    if (person.isInvited) return 'Invited';
    final count =
        _visible(_sharing.notesSharedWith(person.email)).length +
        _visible(_sharing.notesSharedFrom(person.email)).length;
    return count == 0 ? 'Nothing shared' : _count(count);
  }

  List<Widget> _list(List<SharePerson> people) {
    final invites = _sharing.invites;
    final sent = [
      for (final space in _sharing.teams)
        if (space.isOwner) ...space.invites,
    ];
    final onShowPlan = widget.onShowPlan;
    final open = widget.onOpen;
    final faceSize = AppPlatform.hasPointer ? 26.0 : 30.0;
    return [
      if (!_mayStart) ...[
        HoldsRatingBack(
          child: SettingsGroup(
            key: const ValueKey('sharing-pro'),
            children: [
              SettingsRow(
                title: 'Sharing comes with Pro',
                trailing: onShowPlan == null
                    ? null
                    : SettingsRowButton(
                        key: const ValueKey('sharing-see-plans'),
                        label: 'See plans',
                        prominent: true,
                        onPressed: onShowPlan,
                      ),
              ),
            ],
          ),
        ),
        const SettingsNote(
          "Share a note with anyone and edit it together. People you invite "
          "don't need Pro, and notes shared with you keep working.",
        ),
        _gap,
      ],
      if (invites.isNotEmpty) ...[
        const SettingsLabel(
          'Waiting for you',
          key: ValueKey('sharing-invites'),
        ),
        SettingsGroup(
          children: [
            for (final invite in invites)
              _InviteRow(
                key: ValueKey('invite-${invite.token}'),
                invite: invite,
                attention: _counted,
                enabled: _idle,
                onMenu: (button) => _inviteMenu(button, invite),
                onDecline: () =>
                    _run('invites', () => _sharing.declineInvite(invite.token)),
                onAccept: () => _run(
                  'invites',
                  () => _sharing.acceptInvite(invite.token),
                  done: joinedLine,
                ),
              ),
          ],
        ),
        _errorAt('invites'),
        _gap,
      ],
      SettingsLabel(
        'People',
        key: const ValueKey('sharing-people'),
        action: SettingsLabelAction(
          key: const ValueKey('share-with-someone'),
          label: AppPlatform.hasPointer ? 'Share with someone…' : 'Share…',
          onPressed: _idle && _mayStart ? () => _pick(null) : null,
        ),
      ),
      SettingsGroup(
        children: [
          if (people.isEmpty) const SettingsRow(title: 'No one yet'),
          for (final person in people)
            SettingsRow(
              key: ValueKey('person-${person.email}'),
              leading: _Face(
                person: person,
                here: _here(person),
                extent: faceSize,
              ),
              title: person.name,
              trailing: SettingsValue(_status(person)),
              onTap: open == null
                  ? null
                  : () {
                      setState(() => _error = null);
                      open(SharingPages.person(person.email));
                    },
            ),
        ],
      ),
      _errorAt('person'),
      _gap,
      SettingsGroup(
        children: [
          SettingsRow(
            key: const ValueKey('join-row'),
            title: 'Join with a link or code',
            trailing: const SettingsValue(''),
            onTap: open == null ? null : () => open(SharingPages.join),
          ),
          SettingsRow(
            key: const ValueKey('sharing-sent'),
            title: 'Invitations you sent',
            trailing: SettingsValue(sent.isEmpty ? '' : '${sent.length}'),
            onTap: open == null ? null : () => open(SharingPages.sent),
          ),
          SettingsRow(
            key: const ValueKey('blocked-people'),
            title: 'Blocked people',
            trailing: const SettingsValue(''),
            onTap: open == null ? null : () => open(SharingPages.blocked),
          ),
        ],
      ),
      const SettingsNote(
        'Only the people you share a note with can read it, not even Kapy, '
        'and hidden notes are never shared. To report someone, choose their '
        'name under People. One person reads every report, usually within '
        '$reportResponseDays working days, or write to $safetyContact.',
      ),
      if (widget.pages?.all.toList() case final pages?
          when pages.isNotEmpty) ...[
        _gap,
        const SettingsLabel('Pages you share', key: ValueKey('sharing-pages')),
        SettingsGroup(children: [for (final page in pages) _pageRow(page)]),
        _errorAt('pages'),
      ],
    ];
  }

  /// A page's row: its note, whether the note changed since, and Switch
  /// off. It opens the note with its Share, unless the note isn't on this
  /// device or this device can't open the page.
  Widget _pageRow(LivePage page) {
    final note = widget.notes.byId(page.noteId);
    final at = page.updatedAt;
    final share = widget.onShareNote;
    return SettingsRow(
      key: ValueKey('page-${page.id}'),
      title: note == null ? 'A note that isn’t on this device' : _titleOf(note),
      subtitle: [
        'Anyone with the link can view',
        if (note != null && at != null && note.updatedAt.isAfter(at))
          pageAsItWas(
            widget.displayTime(at),
            now: widget.displayTime(DateTime.now()),
          ),
      ].join(' · '),
      onTap: note == null || page.key == null || share == null
          ? null
          : () => share(note.id),
      trailing: SettingsRowButton(
        key: ValueKey('page-off-${page.id}'),
        label: 'Switch off',
        onPressed: _idle ? () => unawaited(_switchOff(page)) : null,
      ),
    );
  }

  /// Switch off, asked first, as on the sheet's link row.
  Future<void> _switchOff(LivePage page) async {
    final ok = await askFirst(
      context,
      title: 'Switch off the link?',
      body:
          'The page stops opening for everyone who has the link. Switching '
          'it on again makes a new link.',
      action: 'Switch off',
      cancel: 'Keep it on',
    );
    if (ok != true || !mounted) return;
    await _run(
      'pages',
      () => widget.pages!.switchOff(page.noteId),
      done: 'The link is off',
    );
  }

  List<Widget> _page(SharePerson person) {
    final first = _first(person.name);
    final mine = _visible(_sharing.notesSharedWith(person.email));
    final theirs = _visible(_sharing.notesSharedFrom(person.email));
    final open = widget.onOpenNote;
    final here = _here(person);
    DateTime? since;
    for (final space in _spacesWith(person.email)) {
      for (final member in space.members) {
        if (member.email.toLowerCase() != person.email) continue;
        if (since == null || member.joinedAt.isBefore(since)) {
          since = member.joinedAt;
        }
      }
    }
    return [
      SettingsNote(
        [
          person.email,
          if (person.isInvited)
            'invited, not joined yet'
          else if (since != null)
            'sharing since ${_day(since)}',
          if (here) 'here now',
        ].join(' · '),
        key: const ValueKey('person-header'),
      ),
      if (_trouble(person) case final trouble?) SettingsNote(trouble),
      _errorAt('person'),
      _gap,
      SettingsLabel(
        'Notes you share with $first',
        action: SettingsLabelAction(
          key: const ValueKey('add-notes'),
          label: 'Add notes…',
          onPressed: _idle && _mayStart ? () => _pick(person) : null,
        ),
      ),
      SettingsGroup(
        children: [
          if (mine.isEmpty) const SettingsRow(title: 'Nothing yet'),
          for (final note in mine)
            if (_accessOf(note, person.email) case final access?)
              SettingsRow(
                key: ValueKey('mine-${note.id}'),
                title: _titleOf(note),
                onTap: open == null ? null : () => open(note.id),
                trailing: Builder(
                  builder: (button) => SettingsMenuButton(
                    key: ValueKey('access-${note.id}'),
                    hint: access.invited ? 'Invited' : null,
                    label: _access(access.role),
                    onPressed: _idle
                        ? () => unawaited(
                            _accessMenu(button, note, person, access),
                          )
                        : null,
                  ),
                ),
              ),
        ],
      ),
      if (mine.isEmpty)
        SettingsNote(
          'Add notes and $first sees them in Shared, with the access you '
          'choose.',
        ),
      _errorAt('mine'),
      if (theirs.isNotEmpty) ...[
        _gap,
        SettingsLabel('Notes $first shares with you'),
        SettingsGroup(
          children: [
            for (final note in theirs)
              SettingsRow(
                key: ValueKey('theirs-${note.id}'),
                title: _titleOf(note),
                onTap: open == null ? null : () => open(note.id),
                trailing: Builder(
                  builder: (button) => _IconAction(
                    key: ValueKey('received-${note.id}'),
                    icon: KapyIcons.moreHorizontalRounded,
                    tooltip: 'More for ${_titleOf(note)}',
                    onPressed: _idle
                        ? () => _receivedMenu(button, note, person)
                        : null,
                  ),
                ),
              ),
          ],
        ),
        SettingsNote(
          '${open == null ? 'Make a private copy of one' : 'Open one, make a private copy'}, '
          'or leave it from its menu.',
        ),
        _errorAt('theirs'),
      ],
      _gap,
      SettingsGroup(
        children: [
          SettingsRow(
            key: const ValueKey('report-person'),
            title: 'Report $first…',
            onTap: _idle ? () => unawaited(_report(person)) : null,
          ),
          SettingsRow(
            key: const ValueKey('block-person'),
            title: 'Block $first…',
            destructive: true,
            onTap: _idle ? () => unawaited(_block(person)) : null,
          ),
          if (mine.isNotEmpty)
            SettingsRow(
              key: const ValueKey('stop-sharing-with'),
              title: 'Stop sharing with $first…',
              destructive: true,
              onTap: _idle ? () => unawaited(_stopSharingWith(person)) : null,
            ),
        ],
      ),
      SettingsNote(
        [
          if (mine.isNotEmpty)
            'Stopping takes away $first’s access; the notes stay in yours.',
          'Blocking also removes the notes $first shares with you (you keep '
              'copies), and $first can’t invite you again.',
        ].join(' '),
      ),
      _errorAt('stop'),
    ];
  }

  List<Widget> _joinPage() => [
    SettingsGroup(
      children: [
        Padding(
          padding: EdgeInsets.all(SettingsMetrics.inset),
          child: Row(
            children: [
              Expanded(
                child: _Field(
                  key: const ValueKey('join-code'),
                  controller: _code,
                  hint: 'kapynotes.com/join/… or code',
                  enabled: _idle,
                  autofocus: true,
                  onSubmitted: _idle ? _join : null,
                ),
              ),
              const SizedBox(width: 8),
              SettingsRowButton(
                key: const ValueKey('join-submit'),
                label: 'Join',
                prominent: true,
                onPressed: _idle ? _join : null,
              ),
            ],
          ),
        ),
      ],
    ),
    const SettingsNote(
      'For an invitation someone sent you outside the app: paste its link or '
      'its code.',
    ),
    _errorAt('join'),
  ];

  List<Widget> _sentPage() {
    final sent = [
      for (final space in _sharing.teams)
        if (space.isOwner)
          for (final invite in space.invites) (space: space, invite: invite),
    ];
    return [
      SettingsGroup(
        children: [
          if (sent.isEmpty) const SettingsRow(title: 'None waiting'),
          for (final (:space, :invite) in sent)
            SettingsRow(
              key: ValueKey('sent-${space.id}-${invite.token}'),
              leading: const _Face.invited(),
              title: invite.email,
              subtitle: [
                [
                  for (final note in _visible(_sharing.notesIn(space.id)))
                    _titleOf(note),
                ].join(', '),
                _expiry(invite.expiresAt),
              ].where((part) => part.isNotEmpty).join(' · '),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _IconAction(
                    key: ValueKey('copy-${invite.token}'),
                    icon: KapyIcons.copyRounded,
                    tooltip: 'Copy invitation link',
                    onPressed: () => _copyLink(invite.token),
                  ),
                  const SizedBox(width: 4),
                  SettingsRowButton(
                    key: ValueKey('cancel-${invite.token}'),
                    label: 'Cancel…',
                    onPressed: _idle ? () => _cancel(space, invite) : null,
                  ),
                ],
              ),
            ),
        ],
      ),
      const SettingsNote(
        'An invitation works until it is taken up or it expires. Copy its '
        'link to send it another way.',
      ),
      _errorAt('sent'),
    ];
  }

  List<Widget> _blockedPage() {
    final blocks = _sharing.blocks;
    return [
      SettingsGroup(
        children: [
          if (blocks.isEmpty) const SettingsRow(title: 'No one'),
          for (final block in blocks)
            SettingsRow(
              key: ValueKey('block-${block.email}'),
              title: block.email,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SettingsValue(
                    'Blocked ${_day(block.createdAt)}',
                    chevron: false,
                  ),
                  const SizedBox(width: 10),
                  SettingsRowButton(
                    key: ValueKey('unblock-${block.email}'),
                    label: 'Unblock',
                    onPressed: _idle
                        ? () => _run(
                            'more',
                            () => _sharing.unblockPerson(block.email),
                            done: 'Unblocked ${block.email}',
                          )
                        : null,
                  ),
                ],
              ),
            ),
        ],
      ),
      const SettingsNote(
        "Someone blocked can't invite you or share notes with you.",
      ),
      _errorAt('more'),
    ];
  }
}

String _glanceWith(DateTime time, DateTime Function(DateTime) displayTime) {
  final now = DateTime.now();
  final shown = displayTime(time);
  final today = displayTime(now);
  final days = DateTime(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime(shown.year, shown.month, shown.day)).inDays;
  if (days >= 2 && days < 7) return SidebarTimestamp.weekdayAndDay(shown);
  return SidebarTimestamp.glance(time, now: now, displayTime: displayTime);
}

String _titleOf(Note note) {
  final title = note.title.trim();
  return title.isEmpty ? 'Untitled' : title;
}

String _listed(List<String> names) => switch (names.length) {
  1 => names.single,
  2 => '${names.first} and ${names.last}',
  _ => '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}',
};

/// Picks notes to share with one person, or with an address typed here.
///
/// Hidden notes are never listed, and it says so. Each note goes to the
/// person on its own, so the people already on it keep their access and get
/// nothing more. Closes with what to say about it.
class SharePicker extends StatefulWidget {
  const SharePicker({
    super.key,
    required this.sharing,
    required this.notes,
    this.person,
    this.displayTime = _asIs,
  });

  final Sharing sharing;
  final NotesStore notes;

  /// Null asks for their address.
  final SharePerson? person;
  final DateTime Function(DateTime) displayTime;

  @override
  State<SharePicker> createState() => _SharePickerState();
}

class _SharePickerState extends State<SharePicker> {
  final _email = TextEditingController();
  final _find = TextEditingController();
  final Set<String> _picked = {};
  SpaceRole _role = SpaceRole.member;
  bool _busy = false;
  String? _error;

  Sharing get _sharing => widget.sharing;

  @override
  void initState() {
    super.initState();
    _find.addListener(() => setState(() {}));
    _email.addListener(() {
      if (_error != null) setState(() => _error = null);
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _find.dispose();
    super.dispose();
  }

  /// This account's own notes that can go to the person: private ones, and
  /// ones it shares from spaces it owns, but never a Hidden one.
  List<Note> get _candidates {
    final person = widget.person;
    final already = {
      if (person != null)
        for (final note in _sharing.notesSharedWith(person.email)) note.id,
    };
    final query = _find.text.trim().toLowerCase();
    return [
      for (final note in widget.notes.notes)
        if (!note.isHidden &&
            !already.contains(note.id) &&
            (note.spaceId == null ||
                (_sharing.spaceOf(note)?.isOwner ?? false)) &&
            (query.isEmpty || note.title.toLowerCase().contains(query)))
          note,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  String _about(Note note) {
    final names = [
      for (final person
          in _sharing.spaceOf(note)?.peopleExcept(_sharing.userId) ??
              const <SpacePerson>[])
        person.name.trim().split(' ').first,
    ];
    if (names.isNotEmpty) {
      final who = names.length == 1 ? 'who keeps' : 'who keep';
      return 'Shared with ${_listed(names)}, $who access';
    }
    return 'Private · edited ${_glanceWith(note.updatedAt, widget.displayTime)}';
  }

  Future<void> _share() async {
    final person = widget.person;
    final email = (person?.email ?? _email.text).trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(
        () => _error = email.isEmpty
            ? 'Add their email first'
            : '“$email” isn’t an email address',
      );
      return;
    }
    final ids = [
      for (final note in widget.notes.notes)
        if (_picked.contains(note.id)) note.id,
    ];
    setState(() {
      _busy = true;
      _error = null;
    });
    var done = 0;
    try {
      for (final id in ids) {
        try {
          await _sharing.addPerson(id, email, role: _role);
        } on SyncRefusedException catch (error) {
          if (error.code != termsRequiredCode || !mounted) rethrow;
          if (!await showSharingTermsSheet(context, sharing: _sharing)) return;
          await _sharing.addPerson(id, email, role: _role);
        }
        done++;
      }
      if (!mounted) return;
      final who = person == null ? email : person.name.trim().split(' ').first;
      Navigator.of(
        context,
      ).pop('Shared ${done == 1 ? '1 note' : '$done notes'} with $who');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _picked.removeAll(ids.take(done));
        _error = [
          if (done > 0) 'Shared $done of ${ids.length}.',
          describeSharingError(error),
        ].join(' ');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseRole(BuildContext button) async {
    final box = button.findRenderObject() as RenderBox?;
    if (box == null) return;
    final chosen = await showKapyContextMenu<SpaceRole>(
      context: button,
      globalPosition: box.localToGlobal(Offset(0, box.size.height + 4)),
      items: [
        PopupMenuItem(
          value: SpaceRole.member,
          height: AppControlMetrics.menuRow(),
          child: const Text('Can edit'),
        ),
        PopupMenuItem(
          value: SpaceRole.viewer,
          height: AppControlMetrics.menuRow(),
          child: const Text('Can view'),
        ),
      ],
    );
    if (chosen != null && mounted) setState(() => _role = chosen);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final person = widget.person;
    final who = person?.name.trim().split(' ').first;
    final candidates = _candidates;
    final count = _picked.length;
    final small = TextRole.meta.style(palette, touch: false);
    return Dialog(
      key: const ValueKey('share-picker'),
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 620),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Share with ${who ?? 'someone'}',
                                style: TextRole.title.style(
                                  palette,
                                  touch: false,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                'Choose the notes and what ${who ?? 'they'} can do',
                                style: small.copyWith(
                                  color: palette.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _IconAction(
                          key: const ValueKey('picker-close'),
                          icon: KapyIcons.closeRounded,
                          size: 16,
                          tooltip: 'Close',
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (person == null) ...[
                      _Field(
                        key: const ValueKey('picker-email'),
                        controller: _email,
                        hint: 'name@example.com',
                        icon: KapyIcons.mailOutlined,
                        label: 'Email',
                        autofocus: true,
                        keyboardType: TextInputType.emailAddress,
                      ),
                    ],
                    _Field(
                      key: const ValueKey('picker-find'),
                      controller: _find,
                      hint: 'Find a note…',
                      icon: KapyIcons.searchRounded,
                      label: 'Notes',
                      autofocus: person != null,
                    ),
                    const SizedBox(height: 4),
                    Flexible(
                      child: candidates.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 18),
                              child: Text(
                                _find.text.trim().isEmpty
                                    ? 'No notes to share yet'
                                    : 'No notes match “${_find.text.trim()}”',
                                textAlign: TextAlign.center,
                                style: small,
                              ),
                            )
                          : ListView(
                              shrinkWrap: true,
                              children: [
                                for (final note in candidates)
                                  _PickRow(
                                    key: ValueKey('pick-${note.id}'),
                                    title: _titleOf(note),
                                    subtitle: _about(note),
                                    picked: _picked.contains(note.id),
                                    onTap: _busy
                                        ? null
                                        : () => setState(() {
                                            if (!_picked.remove(note.id)) {
                                              _picked.add(note.id);
                                            }
                                          }),
                                  ),
                              ],
                            ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      key: const ValueKey('picker-hidden-note'),
                      children: [
                        KapyIcon(
                          KapyIcons.lockRounded,
                          size: 12,
                          color: palette.textTertiary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            "Hidden notes can't be shared, so they aren't listed.",
                            style: small,
                          ),
                        ),
                      ],
                    ),
                    if (_error case final error?)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          error,
                          key: const ValueKey('picker-error'),
                          style: small.copyWith(color: palette.dangerText),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 16, 12),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: palette.pageBorder,
                    width: AppHairline.of(context),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Builder(
                    builder: (button) => _TextAction(
                      key: const ValueKey('picker-access'),
                      label: _role.canEdit ? 'Can edit' : 'Can view',
                      chevron: true,
                      onPressed: () => unawaited(_chooseRole(button)),
                    ),
                  ),
                  const Spacer(),
                  _TextAction(
                    label: 'Cancel',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 4),
                  _ShareButton(
                    key: const ValueKey('picker-share'),
                    label: _busy
                        ? 'Sharing…'
                        : count == 0
                        ? 'Share'
                        : 'Share ${count == 1 ? '1 note' : '$count notes'}',
                    onPressed: count == 0 || _busy ? null : _share,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Parts

/// What the pane measures: the Mac boards' 28 tall controls and 48 tall rows
/// beside a pointer, the phone board's 36 and 15 / 20 under a thumb.
class _Size {
  const _Size._();

  static bool get pointer => AppPlatform.hasPointer;
  static double get face => pointer ? 28 : 32;
  static double get title => pointer ? 13 : 15;
  static double get titleLine => pointer ? 18 : 20;
  static double get control => pointer ? 28 : 36;
}

/// An invitation to this account: what it is to, who from by name and by
/// address, and Decline, Accept and the ⋯ that reports or blocks. The
/// buttons go under the words where the row is too narrow for both, and
/// wrap at large text.
class _InviteRow extends StatelessWidget {
  const _InviteRow({
    super.key,
    required this.invite,
    required this.enabled,
    required this.onMenu,
    required this.onDecline,
    required this.onAccept,
    required this.attention,
  });

  final PendingInvite invite;
  final bool enabled;
  final ValueChanged<BuildContext> onMenu;
  final VoidCallback onDecline;
  final VoidCallback onAccept;

  /// Whether the list counts it beside Sharing, as it does on Pro.
  final bool attention;

  @override
  Widget build(BuildContext context) => SettingsRow(
    wide: true,
    attention: attention,
    title: invite.hasGeneratedSpaceName ? 'Shared notes' : invite.spaceName,
    // The address stays on an invitation: it comes from somebody you may not
    // know yet, and a name is only what they call themselves.
    subtitle: [
      'from ${invite.inviterDisplayName}',
      if (invite.invitedByName != null) invite.invitedBy,
      invite.role.canEdit ? 'Can edit' : 'Can view',
    ].join(' · '),
    trailing: Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SettingsRowButton(
          key: ValueKey('decline-${invite.token}'),
          label: 'Decline',
          onPressed: enabled ? onDecline : null,
        ),
        SettingsRowButton(
          key: ValueKey('accept-${invite.token}'),
          label: 'Accept',
          prominent: true,
          onPressed: enabled ? onAccept : null,
        ),
        Builder(
          builder: (button) => _IconAction(
            key: ValueKey('invite-menu-${invite.token}'),
            icon: KapyIcons.moreHorizontalRounded,
            tooltip: 'More',
            onPressed: enabled ? () => onMenu(button) : null,
          ),
        ),
      ],
    ),
  );
}

/// Someone's face, with a dot while they are in a shared note right now. An
/// invitation not yet taken up has an envelope where the face will be.
class _Face extends StatelessWidget {
  const _Face({required this.person, required this.here, double? extent})
    : invited = false,
      _extent = extent;

  const _Face.invited()
    : person = null,
      here = false,
      invited = true,
      _extent = null;

  final SharePerson? person;
  final bool here;
  final bool invited;
  final double? _extent;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final extent = _extent ?? _Size.face;
    final person = this.person;
    if (invited || (person != null && person.isInvited)) {
      return Container(
        width: extent,
        height: extent,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: palette.selectedBackground,
        ),
        child: KapyIcon(
          KapyIcons.mailOutlined,
          size: 14,
          color: palette.textSecondary,
        ),
      );
    }
    final face = ProfileAvatar(
      name: person!.name,
      image: person.image,
      extent: extent,
      letterSize: extent == 44 ? 16 : null,
    );
    if (!here) return face;
    return SizedBox.square(
      dimension: extent,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          face,
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              key: const ValueKey('here-now'),
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IconAction extends StatelessWidget {
  const _IconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size,
  });

  final KapyIconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double? size;

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onPressed,
    tooltip: tooltip,
    constraints: BoxConstraints.tightFor(
      width: _Size.control,
      height: _Size.control,
    ),
    padding: EdgeInsets.zero,
    icon: KapyIcon(
      icon,
      size: size ?? (_Size.pointer ? 14 : 16),
      color: onPressed == null
          ? context.palette.textTertiary
          : context.palette.textSecondary,
    ),
  );
}

/// A quiet button: words alone, in the secondary grey, with a chevron after
/// them for one that opens a menu.
class _TextAction extends StatelessWidget {
  const _TextAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.chevron = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final enabled = onPressed != null;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: Size(0, _Size.control),
        padding: EdgeInsets.fromLTRB(8, 0, chevron ? 6 : 8, 0),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: palette.textSecondary,
        disabledForegroundColor: palette.textTertiary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: chromeStyle(
                size: _Size.title,
                line: _Size.titleLine,
                weight: AppWeight.regular,
                color: enabled ? palette.textSecondary : palette.textTertiary,
              ),
            ),
          ),
          if (chevron) ...[
            const SizedBox(width: 4),
            KapyIcon(
              KapyIcons.chevronDownRounded,
              size: 12,
              color: enabled ? palette.textSecondary : palette.textTertiary,
            ),
          ],
        ],
      ),
    );
  }
}

/// The one action a sheet is for, in the accent on a fill of its own.
class _ShareButton extends StatelessWidget {
  const _ShareButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: Size(0, _Size.control),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: palette.controlBackground,
        foregroundColor: palette.accentText,
        disabledForegroundColor: palette.textTertiary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(_Size.pointer ? 6 : 8),
        ),
      ),
      child: Text(
        label,
        style: chromeStyle(
          size: _Size.title,
          line: _Size.titleLine,
          weight: AppWeight.regular,
          color: onPressed == null ? palette.textTertiary : palette.accentText,
        ),
      ),
    );
  }
}

/// A text field drawn as settings draws its wells.
class _Field extends StatelessWidget {
  const _Field({
    super.key,
    required this.controller,
    required this.hint,
    this.label,
    this.icon,
    this.enabled = true,
    this.autofocus = false,
    this.keyboardType,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final String? label;
  final KapyIconData? icon;
  final bool enabled;
  final bool autofocus;
  final TextInputType? keyboardType;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(6),
      borderSide: BorderSide.none,
    );
    final icon = this.icon;
    final onSubmitted = this.onSubmitted;
    final field = TextField(
      contextMenuBuilder: kapyTextFieldMenu,
      controller: controller,
      enabled: enabled,
      autofocus: autofocus,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: keyboardType,
      onSubmitted: onSubmitted == null ? null : (_) => onSubmitted(),
      style: TextRole.body.style(palette, touch: false),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextRole.body.inColor(palette.textTertiary, touch: false),
        isDense: true,
        contentPadding: EdgeInsets.fromLTRB(icon == null ? 10 : 0, 7, 10, 7),
        prefixIcon: icon == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(left: 10, right: 8),
                child: KapyIcon(icon, size: 14, color: palette.textTertiary),
              ),
        prefixIconConstraints: const BoxConstraints(),
        filled: true,
        fillColor: palette.textPrimary.withValues(alpha: 0.04),
        border: WidgetStateInputBorder.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? border.copyWith(borderSide: palette.focusEdge)
              : border,
        ),
      ),
    );
    final label = this.label;
    if (label == null) return field;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: TextRole.meta.style(palette, touch: false)),
          const SizedBox(height: 6),
          field,
        ],
      ),
    );
  }
}

/// One note in the picker, ticked or not.
class _PickRow extends StatelessWidget {
  const _PickRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.picked,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool picked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      checked: picked,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.control),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Container(
                  width: 16,
                  height: 16,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: picked ? palette.textPrimary : null,
                    border: picked
                        ? null
                        : Border.all(color: palette.checkboxBorder, width: 1.5),
                  ),
                  child: picked
                      ? KapyIcon(
                          KapyIcons.checkRounded,
                          size: 10,
                          color: palette.cardBackground,
                        )
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextRole.body.style(palette, touch: false),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextRole.meta.style(palette, touch: false),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
