import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ai/posts.dart' show PostNetwork, postOpenUri;
import '../billing/billing.dart';
import '../core/haptics.dart';
import '../core/platform.dart';
import '../core/system_share.dart';
import '../core/popup_keyboard.dart';
import '../core/theme.dart';
import '../core/toast.dart';
import '../data/note.dart';
import '../images/image_clipboard.dart';
import '../pages/note_pages.dart';
import '../pages/page_builder.dart';
import '../pages/page_document.dart';
import '../pages/page_email.dart';
import '../sync/joining.dart';
import '../sync/presence.dart';
import '../sync/safety.dart';
import '../sync/sharing.dart';
import '../sync/spaces.dart';
import '../sync/sync_api.dart'
    show SyncRefusedException, SyncTransientException;
import 'account/encryption_pane.dart' show changeDate;
import 'billing/pro_sheet.dart';
import 'control_surface.dart';
import 'clear_of_window_buttons.dart';
import 'context_menu.dart';
import 'editor/editor_context_menu.dart';
import 'fading_scroll.dart';
import 'join/join_requests_panel.dart';
import 'join/joining_ui.dart';
import 'join/space_link_panel.dart';
import 'profile_avatar.dart';
import 'safety_dialogs.dart';
import 'sharing_sheet.dart';
import 'shared_sign.dart' show pageAsItWas;
import 'tonal_button.dart';

/// What leaves the app from Share beside the people: the thing as text for a
/// chat, as a file, to another app, and as a post.
class ShareOut {
  const ShareOut({
    required this.text,
    this.saveAsFile,
    this.makePost,
    this.postSpendsCredit = false,
    this.page,
  });

  /// The note as a page anyone with the link can open. Null where the thing
  /// can't be a page.
  final SharePage? page;

  /// The thing as plain text, for Copy as text and Other apps….
  final Future<String> Function() text;

  /// Save as a file: the four formats, then the system's Save window, or on
  /// a phone its Save or Share. Null where there is no file to make.
  final Future<void> Function()? saveAsFile;

  /// Make a post, which opens Kapy AI's draft of a post. Null leaves the
  /// row out.
  final VoidCallback? makePost;

  /// Whether Kapy AI Cloud writes the post, so a credit would be spent.
  final bool postSpendsCredit;
}

/// How a note becomes a page: the draft made when Copy link or Update is
/// pressed, never when Share opens, and what would stay out of it.
class SharePage {
  const SharePage({
    required this.kind,
    required this.draft,
    this.leftOut = PageLeftOut.none,
    this.guests = const [],
    this.declined = const [],
    this.guestsCut = false,
    this.stillWriting,
  });

  final PageKind kind;

  /// Whether a meeting's notes are still being written into the note, so
  /// the page waits for them.
  final bool Function()? stillWriting;

  /// A meeting's guests from its calendar event, filled in as chips: never
  /// this account, a room, or a guest who said no.
  final List<ShareGuest> guests;

  /// Guests who said no to the call: the first suggestions, not filled in.
  final List<ShareGuest> declined;

  /// The note kept only its first guests and the event isn't on this
  /// device, so some may be missing.
  final bool guestsCut;

  /// The note as it is when pressed, with a meeting's [MeetingParts].
  final PageDraftMaker Function(MeetingParts? parts) draft;

  /// What stays in the note, as far as is known before its pictures are
  /// read.
  final PageLeftOut leftOut;
}

/// Somebody on a meeting's calendar event: the name the calendar gives,
/// where it gives one.
class ShareGuest {
  const ShareGuest({required this.email, this.name});

  final String email;
  final String? name;
}

/// Opens an email in the person's own mail app, and says whether one
/// opened. Tests stand in for the mail app here.
@visibleForTesting
Future<bool> Function(PageEmail email) debugOpenMailApp = _openMailApp;

Future<bool> _openMailApp(PageEmail email) async {
  try {
    return await launchUrl(email.mailto);
  } on Object {
    return false;
  }
}

/// The one Share, for a note: who can see it and what each of them may do,
/// its link, and every other way the note leaves the app.
///
/// Always in the same order (one-share.md): who, what they can do and the one
/// button once somebody is there, the people with access, the link, Make a
/// post, then Copy as text, Save as a file and Other apps…. Rows that make no
/// sense for the note aren't there. Signed out, one line with Sign in stands
/// in place of the people and the link.
///
/// When the note is already shared together with other notes, adding somebody
/// asks whether they get only this note or every note they would otherwise
/// join, so an invitation sent from one note never quietly opens the rest.
Future<void> showShareDialog(
  BuildContext context, {
  required Note note,
  required Sharing? sharing,
  required ShareOut out,
  Billing? billing,
  NotePages? pages,
  String? subtitle,
  bool myDay = false,
  VoidCallback? onSignIn,
}) {
  keepMobilePopupKeyboardClosed();
  return showSharingSheet(
    context,
    (asSheet) => _NoteShareSheet(
      note: note,
      sharing: sharing,
      billing: billing,
      pages: pages,
      out: out,
      subtitle: subtitle,
      myDay: myDay,
      onSignIn: onSignIn,
      asSheet: asSheet,
    ),
  );
}

/// The one Share for words that aren't a note of their own: a recording's
/// summary or what was said, titled by [subtitle].
Future<void> showShareTextSheet(
  BuildContext context, {
  required String subtitle,
  required ShareOut out,
}) => showSharingSheet(
  context,
  (asSheet) => Builder(
    builder: (context) => _SheetScaffold(
      asSheet: asSheet,
      title: 'Share',
      subtitle: subtitle,
      onClose: () => Navigator.of(context).pop(),
      send: _SendLine(out: out, subject: subtitle),
    ),
  ),
);

/// The one Share for a picture, the month's look back: the picture itself,
/// Copy picture, Save picture and Other apps….
Future<void> showSharePictureSheet(
  BuildContext context, {
  required Uint8List png,
  required String name,
  required String subtitle,
  required Future<void> Function() savePicture,
}) => showSharingSheet(
  context,
  (asSheet) => Builder(
    builder: (context) => _SheetScaffold(
      asSheet: asSheet,
      title: 'Share',
      subtitle: subtitle,
      onClose: () => Navigator.of(context).pop(),
      body: _PictureRows(
        png: png,
        name: name,
        subject: subtitle,
        savePicture: savePicture,
      ),
    ),
  ),
);

/// A whole shared space's people, opened from the list or from Settings,
/// without a note in hand. Its notes are managed from the notes themselves.
Future<void> showSpaceDialog(
  BuildContext context, {
  required String spaceId,
  required Sharing sharing,
}) {
  keepMobilePopupKeyboardClosed();
  return showSharingSheet(
    context,
    (asSheet) =>
        _SpaceShareSheet(spaceId: spaceId, sharing: sharing, asSheet: asSheet),
  );
}

/// Who a new person's invitation is for: this note on its own, or every note
/// in the space it is already shared in.
enum _Audience { thisNote, allNotes }

// ---------------------------------------------------------------------------
// The note's sheet
// ---------------------------------------------------------------------------

class _NoteShareSheet extends StatefulWidget {
  const _NoteShareSheet({
    required this.note,
    required this.sharing,
    required this.billing,
    required this.pages,
    required this.out,
    required this.subtitle,
    required this.myDay,
    required this.onSignIn,
    required this.asSheet,
  });

  final Note note;

  /// The account's pages. Null, or off on the server, leaves the page out
  /// of the sheet.
  final NotePages? pages;

  /// Null while signed out: the sheet then offers Sign in in place of the
  /// people and the link, and everything else works as it does signed in.
  final Sharing? sharing;
  final Billing? billing;
  final ShareOut out;

  /// What the header says under Share in place of the note's title: My
  /// day's date.
  final String? subtitle;

  /// My day: private, so nobody is filled in, and Make a post stands first.
  final bool myDay;
  final VoidCallback? onSignIn;
  final bool asSheet;

  @override
  State<_NoteShareSheet> createState() => _NoteShareSheetState();
}

class _NoteShareSheetState extends State<_NoteShareSheet> {
  final _email = TextEditingController();
  final _focus = FocusNode();
  final _rows = FocusNode(canRequestFocus: false, skipTraversal: true);
  final _chips = <String>[];
  SpaceRole _role = SpaceRole.viewer;
  _Audience _audience = _Audience.thisNote;
  bool _busy = false;
  bool _proAsked = false;
  bool _pagesProAsked = false;
  String? _error;

  /// What stayed out of the page this sheet last made or updated, exactly:
  /// before that, [SharePage.leftOut]'s guess.
  PageLeftOut? _leftOut;

  /// The email no mail app took, for the sheet to offer to copy.
  PageEmail? _noMailApp;

  /// What of a meeting goes on its page and in the email.
  late MeetingParts _parts =
      widget.pages?.pageOf(widget.note.id)?.record?.parts ??
      const MeetingParts();

  /// Whether Change is open, under the button.
  bool _changingParts = false;

  /// Whether a meeting's guests have been filled in, once.
  bool _guestsIn = false;
  String? _notice;
  String? _loadedLinkOf;

  /// Only where the sheet is signed in: every path that reaches this checks
  /// [Widget.sharing] first.
  Sharing get _sharing => widget.sharing!;

  /// The note as it stands, so a move made while the sheet is open shows at
  /// once.
  Note get _note => widget.sharing?.noteById(widget.note.id) ?? widget.note;

  Space? get _space {
    final note = _note;
    final sharing = widget.sharing;
    return note.spaceId == null || sharing == null
        ? null
        : sharing.spaceById(note.spaceId);
  }

  bool get _isOwner => _space?.isOwner ?? true;

  @override
  void initState() {
    super.initState();
    widget.sharing?.addListener(_changed);
    widget.sharing?.presenceChanges.addListener(_changed);
    widget.pages?.addListener(_changed);
    _focus.addListener(_changed);
    _rows.addListener(_changed);
    if (widget.sharing != null) unawaited(_refreshQuietly());
    if (widget.pages case final pages? when !pages.loaded) {
      unawaited(pages.refresh().catchError((Object _) {}));
    }
    _fillInGuests();
  }

  /// A meeting's guests as chips, once pages are known to be on: only then
  /// does Can view email them a page rather than invite them.
  void _fillInGuests() {
    final page = widget.out.page;
    if (_guestsIn || page == null || !_pageShown || widget.myDay) return;
    _guestsIn = true;
    if (_chips.isNotEmpty || _email.text.isNotEmpty) return;
    _chips.addAll({for (final guest in page.guests) guest.email.toLowerCase()});
  }

  @override
  void dispose() {
    widget.sharing?.removeListener(_changed);
    widget.sharing?.presenceChanges.removeListener(_changed);
    widget.pages?.removeListener(_changed);
    _focus.removeListener(_changed);
    _rows.removeListener(_changed);
    _focus.dispose();
    _rows.dispose();
    _email.dispose();
    // A removal held for Undo goes out once the sheet closes: after this
    // frame, since sending tells listeners at once and the tree is locked.
    if (widget.sharing case final sharing?) {
      final noteId = widget.note.id;
      scheduleMicrotask(() => sharing.sendHeldRemovalsQuietly(noteId));
    }
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(_fillInGuests);
  }

  Future<void> _refreshQuietly() async {
    try {
      await _sharing.refresh();
    } on Object {
      // Offline: the sheet says so and the cached list is still worth showing.
    }
  }

  /// One action, with the sharing rules offered if the server asks for them
  /// first. A failure is said in the sheet and nowhere else.
  Future<void> _run(Future<void> Function() action, {String? notice}) async {
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      try {
        // A removal still held goes first, so nothing else is worked out
        // from people the sheet already shows gone.
        await _sharing.sendHeldRemovals(_note.id);
        await action();
      } on SyncRefusedException catch (error) {
        if (error.code != termsRequiredCode || !mounted) rethrow;
        setState(() => _busy = false);
        final accepted = await showSharingTermsSheet(
          context,
          sharing: _sharing,
        );
        if (!accepted || !mounted) return;
        setState(() => _busy = true);
        await action();
      }
      if (mounted && notice != null) setState(() => _notice = notice);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = switch (error) {
          _PageWords(:final words) => words,
          _ => describeSharingError(error),
        },
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Typing clears what the sheet last said, and an address followed by a
  /// comma, a semicolon or a space becomes a chip, as a pasted list does.
  void _typed(String typed) {
    setState(() {
      _error = null;
      _notice = null;
      _proAsked = false;
    });
    if (!typed.contains(RegExp(r'[,;\s]'))) return;
    final parts = typed.split(RegExp(r'[,;\s]+'));
    final rest = parts.removeLast();
    final done = [
      for (final part in parts)
        if (part.isNotEmpty) part,
    ];
    if (done.isEmpty || !done.every(_looksLikeEmail)) return;
    setState(() {
      for (final address in done) {
        final lower = address.toLowerCase();
        if (!_chips.contains(lower)) _chips.add(lower);
      }
      _email.value = TextEditingValue(
        text: rest,
        selection: TextSelection.collapsed(offset: rest.length),
      );
    });
  }

  /// Return in the field: what is typed becomes a chip, and nothing is sent.
  void _submitted() {
    final typed = _email.text.trim();
    if (typed.isEmpty) return;
    if (!_split(typed).every(_looksLikeEmail)) {
      setState(() => _error = _notAnEmail);
      return;
    }
    for (final address in _split(typed)) {
      _addChip(address);
    }
  }

  static const String _notAnEmail = 'That doesn’t look like an email address.';

  void _addChip(String email) {
    final address = email.trim().toLowerCase();
    if (address.isEmpty) return;
    setState(() {
      if (!_chips.contains(address)) _chips.add(address);
      _email.clear();
      _error = null;
      _notice = null;
      _proAsked = false;
    });
    _focus.requestFocus();
  }

  void _removeChip(String email) {
    setState(() {
      _chips.remove(email);
      _proAsked = false;
    });
  }

  /// Somebody is in the field: a chip, or a whole address typed.
  bool get _someoneIn =>
      _chips.isNotEmpty || _looksLikeEmail(_email.text.trim());

  static bool _looksLikeEmail(String address) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(address);

  static List<String> _split(String raw) => [
    for (final part in raw.split(RegExp(r'[,\s;]+')))
      if (part.trim().isNotEmpty) part.trim(),
  ];

  List<String> get _addresses => [
    ..._chips,
    for (final typed in _split(_email.text)) typed.toLowerCase(),
  ];

  /// Everybody who could be added from here: the people already shared with,
  /// minus those who can already see this note.
  List<SharePerson> get _suggestions {
    final space = _space;
    final taken = {
      for (final member in space?.othersThan(_sharing.userId) ?? const [])
        member.email.toLowerCase(),
      for (final invite in space?.invites ?? const [])
        invite.email.toLowerCase(),
    };
    final query = _email.text.trim().toLowerCase();
    bool wanted(String name, String email) =>
        !taken.contains(email) &&
        !_chips.contains(email) &&
        (query.isEmpty ||
            name.toLowerCase().contains(query) ||
            email.contains(query));
    final declined = [
      for (final guest in widget.out.page?.declined ?? const <ShareGuest>[])
        if (_pageShown && wanted(guest.name ?? '', guest.email.toLowerCase()))
          SharePerson(
            email: guest.email.toLowerCase(),
            name: guest.name?.trim().isNotEmpty ?? false
                ? guest.name!.trim()
                : guest.email,
          ),
    ];
    return [
      ...declined,
      for (final person in _sharing.people)
        if (!declined.any((said) => said.email == person.email) &&
            wanted(person.name, person.email))
          person,
    ].take(4).toList();
  }

  /// The notes this person would join when the note is shared with others.
  List<Note> get _otherNotes {
    final space = _space;
    if (space == null) return const [];
    return _sharing.notesIn(space.id);
  }

  Future<void> _share() async {
    final addresses = _addresses;
    if (addresses.isEmpty) return;
    if (!addresses.every(_looksLikeEmail)) {
      setState(() => _error = _notAnEmail);
      return;
    }
    if (_emailing) {
      await _emailPeople(addresses);
      return;
    }
    // Without Pro the button shows what Pro adds, in the sheet, and sends
    // nothing.
    if (_outOfPro) {
      setState(() => _proAsked = true);
      return;
    }
    final allNotes = _audience == _Audience.allNotes;
    // Several people on a note nobody else is on go into one space made for
    // them, rather than one person's space with everybody else invited after.
    final group = _space == null && addresses.length > 1;
    // The note moves into a space of its own, and its page can't go with it.
    final pages = widget.pages;
    final paged = _space == null && pages?.pageOf(_note.id) != null;
    if (paged) {
      final ok = await askFirst(
        context,
        title: 'Share this note to edit together?',
        body:
            'Its page goes off, because the note moves. You can make a new '
            'one after.',
        action: 'Invite',
      );
      if (ok != true || !mounted) return;
    }
    await _run(() async {
      if (_note.isHidden) {
        throw const SyncRefusedException(409, 'hidden-note', {});
      }
      // As late as the move allows, so a refusal before it leaves the page
      // on; the server switches it off with the move in any case.
      Future<void> pageOff() async {
        if (!paged) return;
        try {
          await pages!.switchOff(_note.id);
        } on PageRefusal {
          // Already off: the move goes ahead.
        }
      }

      if (group) {
        final made = await _sharing.createSpace(groupSpaceName(addresses));
        try {
          for (final address in addresses) {
            await _sharing.invite(made.id, address, role: _role);
          }
        } catch (_) {
          await _endQuietly(made.id);
          rethrow;
        }
        await pageOff();
        await _sharing.shareNote(_note.id, spaceId: made.id);
      } else {
        await pageOff();
        for (final address in addresses) {
          await _sharing.addPerson(
            _note.id,
            address,
            role: _role,
            allNotes: allNotes,
          );
        }
      }
      setState(() {
        _chips.clear();
        _email.clear();
        _audience = _Audience.thisNote;
        _notice = addresses.length == 1
            ? 'Shared with ${_nameOf(addresses.single)}'
            : 'Shared with ${addresses.length} people';
      });
      Haptics.succeeded();
    });
  }

  /// What to call an address: the person's name when this account knows one.
  String _nameOf(String email) {
    for (final person in _sharing.people) {
      if (person.email == email.toLowerCase()) {
        return _firstName(person.name, email);
      }
    }
    return email;
  }

  String get _addingPhrase => _listedNames(_addresses.map(_nameOf).toList());

  static String _listedNames(List<String> names) => switch (names.length) {
    0 => '',
    1 => names.single,
    2 => '${names.first} and ${names.last}',
    _ => '${names.first} and ${names.length - 1} others',
  };

  String _peoplePhrase(Space space) =>
      space.peoplePhrase(_sharing.userId) ?? 'The people here';

  /// Access is for everything shared with that person together, so a change
  /// that reaches further than this note asks first, naming what else.
  Future<void> _changeAccess(String email, SpaceRole role) async {
    final name = _nameOf(email);
    final others = [
      for (final note in _sharing.notesIn(_note.spaceId!))
        if (!note.isHidden && note.id != _note.id) note,
    ];
    if (others.isNotEmpty) {
      final ok = await askFirst(
        context,
        title: role.canEdit ? 'Let $name edit?' : 'Let $name only view?',
        body: others.length == 1
            ? '$name sees this note together with “${others.single.title}”, '
                  'so the change is for both.'
            : '$name sees ${others.length + 1} notes you share together, '
                  'and the change is for all of them.',
        action: 'Change access',
      );
      if (ok == null || !mounted) return;
    }
    await _run(() async {
      await _sharing.changeAccessTo(_note.id, email, role);
      if (!mounted) return;
      Toast.show(
        context,
        '$name ${role.canEdit ? 'can edit' : 'can view'} now',
      );
    });
  }

  /// A person taken off one note. The removal is held on this device while
  /// the toast offers Undo, so Undo puts them back with nothing sent; it goes
  /// out when the toast does, or when the sheet closes first.
  Future<void> _removePerson(SpaceMember member) async {
    final name = member.firstName;
    final role = member.role;
    final ok = await askFirst(
      context,
      title: 'Remove $name from this note?',
      body:
          '$name stops seeing this note, and it leaves their devices. It '
          'stays in your notes, with everything $name wrote.',
      action: 'Remove',
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      if (!mounted) return;
      final sharing = _sharing;
      final noteId = _note.id;
      sharing.holdRemoval(
        noteId,
        member.email,
        Toast.actionLifetime,
        onRefused: (error) {
          if (!mounted) return false;
          setState(() => _error = describeSharingError(error));
          return true;
        },
      );
      final overlay = Overlay.of(context, rootOverlay: true);
      Toast.show(
        context,
        'Removed $name from this note',
        icon: AppPlatform.hasPointer ? null : KapyIcons.checkCircleRounded,
        action: 'Undo',
        onAction: () => unawaited(
          undoSharing(overlay, () async {
            if (sharing.cancelRemoval(noteId, member.email)) {
              return '$name can see this note again';
            }
            await sharing.sendHeldRemovals(noteId);
            await sharing.addPerson(noteId, member.email, role: role);
            return sharing.memberOn(noteId, member.email) == null
                ? 'Invited $name again. They can see the note once they '
                      'accept.'
                : '$name can see this note again';
          }),
        ),
      );
    });
  }

  Future<void> _stopSharing() async {
    // Sends a removal still held first, so the ask names who is really on it.
    await _run(() async {});
    final space = _space;
    if (space == null || _error != null || !mounted) return;
    final audience = _sharing.audienceOf(space);
    final names = {for (final email in audience.keys) email: _nameOf(email)};
    final people = space.othersThan(_sharing.userId).length;
    final who = _peoplePhrase(space);
    final ok = await askFirst(
      context,
      title: 'Stop sharing “${_note.title}”?',
      body:
          '$who ${people > 1 ? 'lose' : 'loses'} access. The note '
          'stays in your notes, with every change.',
      action: 'Stop sharing',
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      await _sharing.unshareNote(_note.id);
      if (!mounted) return;
      final sharing = _sharing;
      final noteId = _note.id;
      final overlay = Overlay.of(context, rootOverlay: true);
      Toast.show(
        context,
        'Stopped sharing “${_note.title}”',
        action: 'Undo',
        onAction: () => unawaited(
          undoSharing(overlay, () async {
            await sharing.shareNoteWithPeople(noteId, audience);
            final invited = [
              for (final email in audience.keys)
                if (sharing.memberOn(noteId, email) == null) names[email]!,
            ];
            if (invited.isEmpty) return '$who can see this note again';
            return 'Invited ${_listedNames(invited)} again. They can see the '
                'note once they accept.';
          }),
        ),
      );
    });
  }

  Future<void> _leave() async {
    final space = _space;
    if (space == null) return;
    final keep = await _askToLeave(
      context,
      sharing: _sharing,
      space: space,
      title: _note.title,
    );
    if (keep == null || !mounted) return;
    final leave = Navigator.of(context);
    await _run(() async {
      await _sharing.leave(space.id, keepCopies: keep);
      leave.pop();
    });
  }

  Future<void> _copyPrivate(Note note) async {
    await _run(() async {
      await _sharing.makePrivateCopy(note.id);
      if (!mounted) return;
      Toast.show(context, 'Copied to my notes');
    });
  }

  Future<void> _reportNote(Space space) => showReportDialog(
    context,
    sharing: _sharing,
    target: ReportTarget.note(
      spaceId: space.id,
      noteId: _note.id,
      noteBody: _note.body,
    ),
  );

  Future<void> _block(SpaceMember member) async {
    if (!await _askToBlock(context, member) || !mounted) return;
    final done = Navigator.of(context);
    final overlay = Overlay.of(context, rootOverlay: true);
    await _run(() async {
      await _sharing.blockEverywhere(member.email);
      Toast.showOn(overlay, 'Blocked ${member.displayName}');
      done.pop();
    }, notice: null);
  }

  Future<void> _copyLink(String token) async {
    final host = context;
    await Clipboard.setData(
      ClipboardData(text: _sharing.inviteLink(token).toString()),
    );
    if (host.mounted) Toast.show(host, 'Invitation link copied');
  }

  Future<void> _sendAgain(Space space, SpaceInvite invite) async {
    await _run(() async {
      await _sharing.invite(space.id, invite.email, role: invite.role);
      if (!mounted) return;
      setState(() => _notice = 'Sent again to ${invite.email}');
    });
  }

  Future<void> _cancelInvite(Space space, SpaceInvite invite) async {
    final ok = await askFirst(
      context,
      title: 'Cancel the invitation to ${invite.email}?',
      body:
          'The invitation and its link stop working. The note stays as it is.',
      action: 'Cancel invitation',
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      await _sharing.revokeInvite(space.id, invite.token);
      if (!mounted) return;
      setState(() => _notice = 'Invitation to ${invite.email} cancelled');
    });
  }

  // -------------------------------------------------------------------------
  // The link
  // -------------------------------------------------------------------------

  void _loadLinkIfNeeded(Joining? joining) {
    final space = _space;
    if (joining == null || space == null) return;
    if (joining.knowsLinkOf(space.id) || _loadedLinkOf == space.id) return;
    _loadedLinkOf = space.id;
    unawaited(_loadLinkQuietly(joining, space.id));
  }

  Future<void> _loadLinkQuietly(Joining joining, String spaceId) async {
    try {
      await joining.loadLink(spaceId);
    } on Object {
      // Offline, or not the owner after all: the switch stays off.
    }
  }

  /// Switch off, asked first: everyone who has the link loses it, and a new
  /// one is a new link.
  Future<void> _switchOffLink(Joining joining) async {
    final space = _space;
    if (space == null) return;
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
    final host = context;
    await _run(() async {
      await joining.turnOffLink(space.id);
      Haptics.switched();
      if (host.mounted) Toast.show(host, 'The link is off');
    });
  }

  /// Ends a space this sheet just made for nobody. Best effort: if it cannot
  /// be ended now, it holds no notes, so it is harmless where it is.
  Future<void> _endQuietly(String spaceId) async {
    try {
      await _sharing.stopSharing(spaceId);
    } on Object {
      // Left for the owner to stop from the list; it shares nothing.
    }
  }

  // -------------------------------------------------------------------------
  // Build
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final sharing = widget.sharing;
    final subtitle = widget.subtitle ?? _note.title;
    if (sharing == null) {
      return _SheetScaffold(
        asSheet: widget.asSheet,
        title: 'Share',
        subtitle: subtitle,
        onClose: () => Navigator.of(context).pop(),
        send: _SendLine(
          out: widget.out,
          subject: _note.title,
          postInMore: !widget.myDay,
        ),
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.onSignIn case final signIn?)
              _SignInLine(
                onSignIn: () {
                  Navigator.of(context).pop();
                  signIn();
                },
              ),
            if (widget.myDay) _PostRow(out: widget.out, quiet: false),
          ],
        ),
      );
    }
    final space = _space;
    final owner = _isOwner;
    final joining = JoiningScope.of(context);
    _loadLinkIfNeeded(joining);
    final enabled = !_busy && !_sharing.isOffline;

    return _SheetScaffold(
      asSheet: widget.asSheet,
      title: _note.isHidden
          ? 'Private'
          : owner
          ? 'Share'
          : 'Shared with you',
      subtitle: subtitle,
      onClose: () => Navigator.of(context).pop(),
      more: space == null || owner
          ? null
          : _OverflowMenu(onReportNote: () => _reportNote(space)),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_note.isHidden)
            const _StatePanel(
              key: ValueKey('share-hidden'),
              icon: KapyIcons.lockRounded,
              title: 'Hidden notes stay private',
              body:
                  'Hidden notes are never shared. To share this one, take it '
                  'out of Hidden first.',
            )
          else if (!owner) ...[
            ..._memberBody(context, space!),
            if (_pageOfferedToOwner) ...[
              const _OrDivider(),
              Text(
                'Only the person who shared this note can make a page of it.',
                key: const ValueKey('share-page-theirs'),
                style: TextRole.meta.inColor(context.palette.textSecondary),
              ),
            ],
          ] else ...[
            ..._ownerBody(context, space, joining, enabled),
            if (widget.myDay) _PostRow(out: widget.out, quiet: _someoneIn),
          ],
        ],
      ),
      send: _note.isHidden
          ? null
          : _SendLine(
              out: owner ? widget.out : _withoutPost(widget.out),
              subject: _note.title,
              postInMore: !widget.myDay,
            ),
      actions: _actions(space: space, owner: owner, enabled: enabled),
    );
  }

  /// A note somebody else shared: theirs to make a post of, not this
  /// reader's.
  static ShareOut _withoutPost(ShareOut out) =>
      ShareOut(text: out.text, saveAsFile: out.saveAsFile);

  /// Only when the server says this account can't share: an account whose
  /// plan has not been answered yet, or that the server lets share without
  /// Pro, is not told sharing is closed to it.
  bool get _outOfPro =>
      _space == null && widget.billing?.entitlements?.sharing == false;

  List<Widget> _ownerBody(
    BuildContext context,
    Space? space,
    Joining? joining,
    bool enabled,
  ) {
    final others = _otherNotes;
    final questionsScope = space != null && others.length > 1 && !_emailing;
    final someone = _someoneIn;
    return [
      if (_sharing.isOffline) ...[
        _Banner(
          key: const ValueKey('share-offline'),
          icon: _sharing.noNetwork
              ? KapyIcons.wifiOffRounded
              : KapyIcons.cloudOffRounded,
          text: _sharing.noNetwork
              ? 'You’re offline. Sharing changes need a connection. Your '
                    'note is safe.'
              : 'Can’t reach sharing right now. Changes wait until it’s '
                    'back. Your note is safe.',
        ),
        const SizedBox(height: 12),
      ],
      _PeopleRow(
        field: _WhoField(
          controller: _email,
          focus: _focus,
          chips: [for (final email in _chips) (email, _chipLabel(email))],
          enabled: enabled,
          onChanged: _typed,
          onSubmit: enabled ? _submitted : null,
          onRemove: enabled ? _removeChip : null,
          trailing: someone
              ? _RoleChoice(
                  role: _role,
                  enabled: enabled,
                  onRole: (role) => setState(() {
                    _role = role;
                    _proAsked = false;
                  }),
                )
              : null,
        ),
        button: someone
            ? _MainButton(
                key: const ValueKey('share-submit-Invite'),
                label: _busy
                    ? 'Sharing…'
                    : _emailing
                    ? _emailLabel
                    : 'Invite',
                onPressed: enabled ? _share : null,
              )
            : null,
        line: !someone
            ? null
            : _proAsked
            ? _StatePanel(
                key: const ValueKey('share-free'),
                icon: KapyIcons.groupOutlined,
                title: 'Editing together is part of Pro',
                body:
                    'Share notes with the people you choose and edit together. '
                    'The people you invite don’t need Pro.',
                action: FilledButton(
                  onPressed: () =>
                      showProSheet(context, billing: widget.billing!),
                  child: const Text('See Pro'),
                ),
              )
            : _emailing
            ? switch (_emailLine(context)) {
                null => null,
                final line => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    line,
                    if (_meetingParts != null && _changingParts)
                      _PartsChoice(
                        parts: _parts,
                        enabled: enabled,
                        onChanged: (parts) => setState(() => _parts = parts),
                      ),
                  ],
                ),
              }
            : Text(
                'They get an email and see it in Shared.',
                key: const ValueKey('share-line'),
                style: TextRole.meta.inColor(context.palette.textTertiary),
              ),
      ),
      if (_pageShown &&
          (widget.out.page?.guestsCut ?? false) &&
          _chips.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Only the first 8 guests are kept with the note. Add anyone '
            'missing.',
            key: const ValueKey('share-guests-cut'),
            style: TextRole.meta.inColor(context.palette.textSecondary),
          ),
        ),
      if (_noMailApp case final email?)
        _StatePanel(
          key: const ValueKey('share-no-mail-app'),
          icon: KapyIcons.mailOutlined,
          title: 'No mail app opened',
          body:
              'Copy the message and the addresses, and paste them into an '
              'email.',
          action: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                key: const ValueKey('share-copy-message'),
                onPressed: () =>
                    _copyMailPart('${email.subject}\n\n${email.body}'),
                child: const Text('Copy message'),
              ),
              TonalButton(
                weight: _buttonWeight,
                key: const ValueKey('share-copy-addresses'),
                neutral: true,
                onPressed: () => _copyMailPart(email.to.join(', ')),
                label: 'Copy addresses',
              ),
            ],
          ),
        ),
      if (_focus.hasFocus || _rows.hasFocus || _email.text.isNotEmpty)
        // The field's own: they show only while it has focus, so a press on
        // one must not take that focus away before it lifts.
        TextFieldTapRegion(
          child: Focus(
            focusNode: _rows,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final person in _suggestions)
                  _SuggestionRow(
                    key: ValueKey('share-suggest-${person.email}'),
                    person: person,
                    note: _saidNo(person.email) ? 'said no to the call' : null,
                    onTap: enabled ? () => _addChip(person.email) : null,
                  ),
              ],
            ),
          ),
        ),
      if (someone && questionsScope) ...[
        const SizedBox(height: 14),
        _ScopeChoice(
          noteId: _note.id,
          noteTitle: _note.title.trim().isEmpty ? 'This note' : _note.title,
          who: _addingPhrase,
          shared: _peoplePhrase(space),
          notes: others,
          selected: _audience,
          enabled: enabled,
          onChanged: (value) => setState(() => _audience = value),
        ),
      ],
      if (_notice case final notice?) ...[
        const SizedBox(height: 12),
        _Message(notice),
      ],
      if (_error case final error?) ...[
        const SizedBox(height: 12),
        _Message(error, key: const ValueKey('share-error'), isError: true),
      ],
      if (space != null) ...[
        const _Divider(),
        _PeopleWithAccess(
          sharing: _sharing,
          space: space,
          noteId: _note.id,
          busy: !enabled,
          onAccess: _changeAccess,
          removeLabel: 'Remove from this note',
          onRemove: _removePerson,
          onBlock: _block,
          onReport: (member) => showReportDialog(
            context,
            sharing: _sharing,
            target: ReportTarget.member(
              spaceId: space.id,
              email: member.email,
              name: member.displayName,
            ),
          ),
          onCopyLink: _copyLink,
          onSendAgain: (invite) => _sendAgain(space, invite),
          onCancelInvite: (invite) => _cancelInvite(space, invite),
        ),
      ],
      if (_joinLink(space, joining) case final link?) ...[
        const _OrDivider(),
        _LinkRow(
          link: link,
          enabled: enabled,
          opensMore: (space?.liveNotes ?? 0) > 1
              ? 'The link opens ${_notesPhrase(space!.liveNotes)} here, not '
                    'only this one.'
              : null,
          onCopy: () => _copyLinkOf(link),
          onSwitchOff: () => _switchOffLink(joining!),
        ),
      ] else if (_pageShown) ...[
        const _OrDivider(),
        _PageRow(
          page: widget.pages!.pageOf(_note.id),
          changed: _changedSincePage,
          enabled: !_busy,
          leftOut: (_leftOut ?? widget.out.page!.leftOut).line,
          onCopy: _copyPageLink,
          onUpdate: _updatePage,
          onSwitchOff: _switchOffPage,
        ),
        if (_pagesProAsked) ...[
          const SizedBox(height: 12),
          _StatePanel(
            key: const ValueKey('share-pages-pro'),
            icon: KapyIcons.linkRounded,
            title: 'Pages are part of Pro',
            body:
                'Make a page of any note that anyone can open, without the '
                'app.',
            action: FilledButton(
              onPressed: () => showProSheet(context, billing: widget.billing!),
              child: const Text('See Pro'),
            ),
          ),
        ],
      ],
    ];
  }

  // -------------------------------------------------------------------------
  // The page
  // -------------------------------------------------------------------------

  /// A link made before pages, on the space the note is shared in: it keeps
  /// its row, with Switch off, and is the only link the sheet shows.
  JoinLink? _joinLink(Space? space, Joining? joining) =>
      space == null || joining == null ? null : joining.linkOf(space.id);

  /// Whether the sheet offers the note as a page: the server has pages on,
  /// the note can be one, and it is this account's to publish.
  bool get _pageShown => _pageOfferable && _isOwner;

  /// Somebody else's note, which only they may make a page of: the sheet
  /// says so where the link would be.
  bool get _pageOfferedToOwner => _pageOfferable && !_isOwner;

  bool get _pageOfferable =>
      (widget.pages?.on ?? false) && widget.out.page != null && !_note.isHidden;

  /// Can view, where the note can be a page: the button fills an email in
  /// the person's own mail app with the page's link, and nobody is added
  /// to a space.
  bool get _emailing => _role == SpaceRole.viewer && _pageShown;

  /// "Email 2 people", "Email 1 person": who gets it.
  String get _emailLabel {
    final count = _addresses.length;
    return count == 1 ? 'Email 1 person' : 'Email $count people';
  }

  /// A meeting's notes still being written: the page waits, and says so.
  bool _waitsForNotes() {
    if (!(widget.out.page?.stillWriting?.call() ?? false)) return false;
    Toast.show(
      context,
      'The notes are still being written. You can share them when they’re '
      'ready.',
    );
    return true;
  }

  /// Email N people: the page, made on this press when it isn't out yet and
  /// put again first when it is older than the note, so the mail and the
  /// page say one thing; then the email in the person's own mail app. A
  /// page that can't be put opens no mail. Kapy Notes sends nothing.
  Future<void> _emailPeople(List<String> addresses) async {
    final pages = widget.pages!;
    final page = widget.out.page!;
    final host = context;
    if (_waitsForNotes()) return;
    final names = [
      for (final address in addresses)
        switch (_chipLabel(address)) {
          final label when label != address => label,
          _ => null,
        },
    ];
    setState(() => _noMailApp = null);
    final older = _pageOlder;
    await _runPage(() async {
      PageDraft? made;
      PageDraftMaker keeping(MeetingParts? parts) {
        final drafted = _drafting(parts);
        return ({required id, required update}) async =>
            made = await drafted(id: id, update: update);
      }

      final keep = keeping(_meetingParts);
      final live = pages.pageOf(_note.id);
      final Uri link;
      if (live?.link case final out?) {
        link = out;
        final parts = _meetingParts ?? live!.record?.parts;
        if (older) {
          await pages.update(_note, draft: keeping(parts), parts: parts);
        } else {
          made = await page.draft(live!.record?.parts ?? _meetingParts)(
            id: live.id,
            update: live.record?.update ?? 0,
          );
        }
      } else {
        link = await pages.make(
          _note,
          kind: page.kind,
          draft: keep,
          parts: _meetingParts,
        );
      }
      final short = AppPlatform.isWindows || AppPlatform.isLinux;
      final sender = switch (made?.document.sender) {
        final String name when name.trim().isNotEmpty => name,
        _ => null,
      };
      final email = switch (made?.document.meeting) {
        final meeting? => meetingEmail(
          to: addresses,
          names: names,
          meeting: meeting,
          link: link,
          sender: sender,
          now: DateTime.now(),
          short: short,
        ),
        null => noteEmail(
          to: addresses,
          names: names,
          title: _note.title,
          text: _withoutTitle(await widget.out.text()),
          link: link,
          sender: sender,
          short: short,
        ),
      };
      final opened = await debugOpenMailApp(email);
      if (!mounted) return;
      if (!opened) {
        setState(() => _noMailApp = email);
        return;
      }
      setState(() {
        _chips.clear();
        _email.clear();
      });
      Haptics.succeeded();
      if (host.mounted) Toast.show(host, 'The email is ready in your mail app');
    }, doing: older ? 'The page can be updated' : 'The page can be made');
  }

  /// Copy as text's form without its first line where that is the title,
  /// which the email's subject already is.
  String _withoutTitle(String text) {
    final title = _note.title.trim();
    final lines = text.split('\n');
    if (title.isEmpty || lines.first.trim() != title) return text.trim();
    return lines.skip(1).join('\n').trim();
  }

  Future<void> _copyMailPart(String text) =>
      Clipboard.setData(ClipboardData(text: text));

  /// Whether a page is out whose link this device holds, and it is older
  /// than the note: Email N people puts the note as it is now first.
  bool get _pageOlder =>
      widget.pages?.pageOf(_note.id)?.link != null && _changedSincePage;

  /// Whether the note changed after its page was last put, or a meeting's
  /// parts were changed since.
  bool get _changedSincePage {
    final page = widget.pages?.pageOf(_note.id);
    final at = page?.updatedAt;
    if (at == null) return false;
    final parts = _meetingParts;
    final was = page?.record?.parts;
    return _note.updatedAt.isAfter(at) ||
        (parts != null && was != null && parts != was);
  }

  /// The draft maker [SharePage] gives, keeping what it says stayed out.
  PageDraftMaker _drafting(MeetingParts? parts) {
    final make = widget.out.page!.draft(parts);
    return ({required id, required update}) async {
      final draft = await make(id: id, update: update);
      if (mounted) setState(() => _leftOut = draft.leftOut);
      return draft;
    };
  }

  /// Copy link: the page's link when it's out, or a page made for this
  /// press. Nothing is made by opening the sheet.
  Future<void> _copyPageLink() async {
    final pages = widget.pages!;
    final host = context;
    if (pages.pageOf(_note.id)?.link case final link?) {
      await Clipboard.setData(ClipboardData(text: link.toString()));
      if (host.mounted) Toast.show(host, 'Link copied');
      return;
    }
    if (_waitsForNotes()) return;
    await _runPage(() async {
      final link = await pages.make(
        _note,
        kind: widget.out.page!.kind,
        draft: _drafting(_meetingParts),
        parts: _meetingParts,
      );
      await Clipboard.setData(ClipboardData(text: link.toString()));
      if (host.mounted) Toast.show(host, 'Link copied');
    });
  }

  /// Update: the note as it is now, behind the same link.
  Future<void> _updatePage() async {
    final pages = widget.pages!;
    final host = context;
    final parts = _meetingParts ?? pages.pageOf(_note.id)?.record?.parts;
    if (_waitsForNotes()) return;
    await _runPage(() async {
      await pages.update(_note, draft: _drafting(parts), parts: parts);
      if (!host.mounted) return;
      Toast.show(host, 'The page shows the note as it is now');
    }, doing: 'The page can be updated');
  }

  /// Switch off, asked first: the link stops opening for everyone, and a
  /// new one is a new link.
  Future<void> _switchOffPage() async {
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
    final host = context;
    await _runPage(() async {
      await widget.pages!.switchOff(_note.id);
      Haptics.switched();
      if (host.mounted) Toast.show(host, 'The link is off');
    }, doing: 'The link can be switched off');
  }

  /// One page action, through [_run] for the sharing terms, with what the
  /// server refused said in the sheet's own words, and offline what [doing]
  /// waits for: the page made, updated, or the link switched off.
  Future<void> _runPage(
    Future<void> Function() action, {
    String doing = 'The page can be made',
  }) async {
    setState(() => _pagesProAsked = false);
    await _run(() async {
      try {
        await action();
      } on PagesNeedPro {
        if (mounted) setState(() => _pagesProAsked = true);
      } on PagesOff {
        // The row has gone with the server's answer: nothing to say.
      } on PageRefusal catch (refusal) {
        throw _PageWords(_pageRefusalWords(refusal));
      } on SyncTransientException {
        throw _PageWords('You’re offline. $doing once you’re back online.');
      }
    });
  }

  /// What a chip says: the person's name where this account knows it.
  String _chipLabel(String email) {
    for (final person in _sharing.people) {
      if (person.email == email) return person.name;
    }
    final page = widget.out.page;
    for (final guest in [...?page?.guests, ...?page?.declined]) {
      final name = guest.name?.trim() ?? '';
      if (guest.email.toLowerCase() == email && name.isNotEmpty) return name;
    }
    return email;
  }

  /// Under Email 2 people, for a meeting: what goes, and Change; on
  /// Windows and Linux, what the shorter email holds. For any other note,
  /// nothing, as the mail app shows the message, unless its page is older
  /// than the note, which the press updates first: said here before it.
  Widget? _emailLine(BuildContext context) {
    final quiet = TextRole.meta.inColor(context.palette.textTertiary);
    final older = _pageOlder;
    if (_meetingParts == null) {
      return older
          ? Text(
              'The note as it is now',
              key: const ValueKey('share-line'),
              style: quiet,
            )
          : null;
    }
    final now = older ? ', as they are now' : '';
    return Column(
      key: const ValueKey('share-line'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('${_partsPhrase(_parts)}$now · ', style: quiet),
            _InlineAction(
              key: const ValueKey('share-parts-change'),
              label: 'Change',
              onTap: () => setState(() => _changingParts = !_changingParts),
            ),
          ],
        ),
        if (AppPlatform.isWindows || AppPlatform.isLinux)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Your mail app gets the summary and the link. The decisions '
              'and to-dos are on the page.',
              key: const ValueKey('share-line-short'),
              style: quiet,
            ),
          ),
      ],
    );
  }

  bool _saidNo(String email) =>
      widget.out.page?.declined.any(
        (guest) => guest.email.toLowerCase() == email,
      ) ??
      false;

  /// A meeting's parts, where the note is a meeting; null for any other.
  MeetingParts? get _meetingParts =>
      widget.out.page?.kind == PageKind.meeting ? _parts : null;

  Future<void> _copyLinkOf(JoinLink link) async {
    final host = context;
    await Clipboard.setData(ClipboardData(text: link.url.toString()));
    if (host.mounted) Toast.show(host, 'Link copied');
  }

  List<Widget> _memberBody(BuildContext context, Space space) {
    final owner = space.member(space.ownerId);
    final me = space.member(_sharing.userId);
    final others = [
      for (final member in space.othersThan(_sharing.userId))
        if (!member.isOwner) member,
    ];
    final waiting = !_sharing.holdsKey(space.id);
    return [
      if (waiting) ...[
        _Banner(icon: KapyIcons.hourglassRounded, text: waitingForAccessText),
      ],
      const _Label('People with access'),
      Column(
        children: [
          if (owner != null)
            _PersonRow(
              key: ValueKey('member-row-${owner.userId}'),
              name: owner.displayName,
              detail: owner.email,
              trailing: const _RoleText('Owner'),
            ),
          if (me != null)
            _PersonRow(
              key: ValueKey('member-row-${me.userId}'),
              name: me.displayName,
              label: 'You',
              detail: me.role.canEdit
                  ? 'You can edit this note'
                  : 'You can only view this note',
              trailing: _RoleText(me.role.canEdit ? 'Can edit' : 'Can view'),
            ),
          for (final member in others)
            _PersonRow(
              key: ValueKey('member-row-${member.userId}'),
              name: member.displayName,
              detail: member.email,
              trailing: _RoleText(
                member.role.canEdit ? 'Can edit' : 'Can view',
              ),
            ),
        ],
      ),
      const SizedBox(height: 10),
      Text(
        'Only ${space.shortNameOf(space.ownerId)} can add people or change '
        'access.',
        style: chromeStyle(
          size: AppTypeScale.caption,
          line: AppTypeScale.caption * 1.4,
          weight: AppWeight.regular,
          color: context.palette.textTertiary,
        ),
      ),
      if (_error case final error?) ...[
        const SizedBox(height: 12),
        _Message(error, key: const ValueKey('share-error'), isError: true),
      ],
    ];
  }

  List<_FooterAction> _actions({
    required Space? space,
    required bool owner,
    required bool enabled,
  }) {
    if (space == null || _note.isHidden) return const [];
    if (!owner) {
      return [
        (
          key: const ValueKey('copy-note'),
          label: 'Make a private copy',
          onPressed: enabled ? () => _copyPrivate(_note) : null,
        ),
        (
          key: const ValueKey('leave-space'),
          label: 'Leave',
          onPressed: enabled ? _leave : null,
        ),
      ];
    }
    return [
      (
        key: const ValueKey('stop-sharing'),
        label: 'Stop sharing',
        onPressed: enabled ? _stopSharing : null,
      ),
    ];
  }
}

/// What a member is told while the key to the space has not reached them.
const String waitingForAccessText =
    'Waiting for someone to let you in. The note opens in a moment.';

// ---------------------------------------------------------------------------
// The space's sheet
// ---------------------------------------------------------------------------

class _SpaceShareSheet extends StatefulWidget {
  const _SpaceShareSheet({
    required this.spaceId,
    required this.sharing,
    required this.asSheet,
  });

  final String spaceId;
  final Sharing sharing;
  final bool asSheet;

  @override
  State<_SpaceShareSheet> createState() => _SpaceShareSheetState();
}

class _SpaceShareSheetState extends State<_SpaceShareSheet> {
  final _email = TextEditingController();
  SpaceRole _role = SpaceRole.member;
  bool _busy = false;
  String? _error;
  String? _notice;

  Sharing get _sharing => widget.sharing;
  Space? get _space => _sharing.spaceById(widget.spaceId);

  @override
  void initState() {
    super.initState();
    _sharing.addListener(_changed);
    unawaited(_refreshQuietly());
  }

  @override
  void dispose() {
    _sharing.removeListener(_changed);
    _email.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshQuietly() async {
    try {
      await _sharing.refresh();
    } on Object {
      // Offline: the cached list is still worth showing.
    }
  }

  Future<void> _run(Future<void> Function() action, {String? notice}) async {
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      try {
        await action();
      } on SyncRefusedException catch (error) {
        if (error.code != termsRequiredCode || !mounted) rethrow;
        setState(() => _busy = false);
        final accepted = await showSharingTermsSheet(
          context,
          sharing: _sharing,
        );
        if (!accepted || !mounted) return;
        setState(() => _busy = true);
        await action();
      }
      if (mounted && notice != null) setState(() => _notice = notice);
    } catch (error) {
      if (mounted) setState(() => _error = describeSharingError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _block(SpaceMember member) async {
    if (!await _askToBlock(context, member) || !mounted) return;
    final overlay = Overlay.of(context, rootOverlay: true);
    await _run(() async {
      await _sharing.blockEverywhere(member.email);
      Toast.showOn(overlay, 'Blocked ${member.displayName}');
    });
  }

  Future<void> _leave(Space space) async {
    final keep = await _askToLeave(
      context,
      sharing: _sharing,
      space: space,
      title:
          [
            for (final note in _sharing.notesIn(space.id))
              if (!note.isHidden) note.title,
          ].firstOrNull ??
          space.titleFor(_sharing.userId),
    );
    if (keep == null || !mounted) return;
    final leave = Navigator.of(context);
    await _run(() async {
      await _sharing.leave(space.id, keepCopies: keep);
      leave.pop();
    });
  }

  /// The notes here that the people in it see, Hidden ones left out.
  List<Note> _notesOf(Space space) => [
    for (final note in _sharing.notesIn(space.id))
      if (!note.isHidden) note,
  ];

  /// Someone taken off every note here, asked first as the note's sheet asks,
  /// with one tap to invite them back.
  Future<void> _removePerson(Space space, SpaceMember member) async {
    final name = member.firstName;
    final many = _notesOf(space).length > 1;
    final where = many ? 'these notes' : 'this note';
    final ok = await askFirst(
      context,
      title: 'Remove $name from $where?',
      body: many
          ? '$name stops seeing these notes, and they leave $name’s devices. '
                'They stay in your notes, with everything $name wrote.'
          : '$name stops seeing this note, and it leaves their devices. It '
                'stays in your notes, with everything $name wrote.',
      action: 'Remove',
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      await _sharing.removeMember(space.id, member.userId);
      if (!mounted) return;
      final sharing = _sharing;
      final overlay = Overlay.of(context, rootOverlay: true);
      Toast.show(
        context,
        'Removed $name from $where',
        action: 'Undo',
        onAction: () => unawaited(
          undoSharing(overlay, () async {
            await sharing.invite(space.id, member.email, role: member.role);
            return 'Invitation sent to ${member.email}';
          }),
        ),
      );
    });
  }

  /// Ends the share, asked first as the note's sheet asks, with one tap to
  /// share the same notes with the same people again.
  Future<void> _stopSharing(Space space) async {
    final notes = _notesOf(space);
    final audience = _sharing.audienceOf(space);
    final people = space.othersThan(_sharing.userId).length;
    final who = space.peoplePhrase(_sharing.userId) ?? 'The people here';
    final what = switch (notes.length) {
      0 => '',
      1 => ' “${notes.single.title}”',
      final count => ' $count notes',
    };
    final ok = await askFirst(
      context,
      title: 'Stop sharing$what?',
      body:
          '$who ${people > 1 ? 'lose' : 'loses'} access. '
          '${switch (notes.length) {
            0 => 'Everything here stays',
            1 => 'The note stays',
            _ => 'The notes stay',
          }} in your notes, with every change.',
      action: 'Stop sharing',
    );
    if (ok != true || !mounted) return;
    final close = Navigator.of(context);
    await _run(() async {
      await _sharing.stopSharing(space.id);
      if (!mounted) return;
      final sharing = _sharing;
      final overlay = Overlay.of(context, rootOverlay: true);
      Toast.show(
        context,
        'Stopped sharing$what',
        action: notes.isEmpty ? null : 'Undo',
        onAction: () => unawaited(
          undoSharing(overlay, () async {
            final again = await sharing.shareNoteWithPeople(
              notes.first.id,
              audience,
            );
            for (final note in notes.skip(1)) {
              await sharing.shareNote(note.id, spaceId: again.id);
            }
            if (notes.any(
              (note) => audience.keys.any(
                (email) => sharing.memberOn(note.id, email) != null,
              ),
            )) {
              return 'Shared again with $who';
            }
            return audience.length == 1
                ? 'Invitation sent to $who'
                : 'Invitations sent to $who';
          }),
        ),
      );
      close.pop();
    });
  }

  /// Access is for every note here, so a change that covers more than one
  /// asks first, as the note's sheet and Settings do.
  Future<void> _changeAccess(Space space, String email, SpaceRole role) async {
    final member = space
        .othersThan(_sharing.userId)
        .where((member) => member.email.toLowerCase() == email.toLowerCase())
        .firstOrNull;
    if (member == null) return;
    final name = member.firstName;
    final together = _notesOf(space).length;
    if (together > 1) {
      final ok = await askFirst(
        context,
        title: role.canEdit ? 'Let $name edit?' : 'Let $name only view?',
        body:
            '$name sees $together notes you share together, and the change '
            'is for all of them.',
        action: 'Change access',
      );
      if (ok == null || !mounted) return;
    }
    await _run(
      () => _sharing.changeAccess(space.id, member.userId, role),
      notice: 'Access changed',
    );
  }

  /// The join panels share this sheet's one way of running an action.
  Future<void> _panelRun(
    Future<void> Function() action, {
    String waiting = 'Updating sharing…',
    String? done,
    String? success,
  }) => _run(action, notice: done ?? success);

  Future<void> _invite() async {
    final space = _space;
    final email = _email.text.trim();
    if (space == null) return;
    if (!_NoteShareSheetState._looksLikeEmail(email)) {
      setState(() => _error = 'Enter an email address.');
      return;
    }
    await _run(() async {
      await _sharing.invite(space.id, email, role: _role);
      _email.clear();
      if (mounted) setState(() => _notice = 'Invitation sent to $email');
      Haptics.succeeded();
    });
  }

  @override
  Widget build(BuildContext context) {
    final space = _space;
    final enabled = !_busy && !_sharing.isOffline;
    final joining = JoiningScope.of(context);
    return _SheetScaffold(
      asSheet: widget.asSheet,
      title: space?.titleFor(_sharing.userId) ?? 'Shared notes',
      subtitle: 'Who can see these notes',
      onClose: () => Navigator.of(context).pop(),
      body: space == null
          ? const _StatePanel(
              key: ValueKey('space-missing'),
              icon: KapyIcons.groupOutlined,
              title: 'This share has ended',
              body: 'Nobody else can see its notes now.',
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PeopleWithAccess(
                  sharing: _sharing,
                  space: space,
                  busy: !enabled,
                  onAccess: (email, role) => _changeAccess(space, email, role),
                  removeLabel: _notesOf(space).length > 1
                      ? 'Remove from these notes'
                      : 'Remove from this note',
                  onRemove: (member) => _removePerson(space, member),
                  onBlock: _block,
                  onReport: (member) => showReportDialog(
                    context,
                    sharing: _sharing,
                    target: ReportTarget.member(
                      spaceId: space.id,
                      email: member.email,
                      name: member.displayName,
                    ),
                  ),
                  onCopyLink: (token) async {
                    await Clipboard.setData(
                      ClipboardData(
                        text: _sharing.inviteLink(token).toString(),
                      ),
                    );
                    if (context.mounted) {
                      Toast.show(context, 'Invitation link copied');
                    }
                  },
                  onSendAgain: (invite) => _run(
                    () => _sharing.invite(
                      space.id,
                      invite.email,
                      role: invite.role,
                    ),
                    notice: 'Sent again to ${invite.email}',
                  ),
                  onCancelInvite: (invite) => _run(
                    () => _sharing.revokeInvite(space.id, invite.token),
                    notice: 'Invitation to ${invite.email} cancelled',
                  ),
                ),
                if (space.isOwner) ...[
                  const _Label('Add someone by email'),
                  _AccessAndShare(
                    role: _role,
                    enabled: enabled && _sharing.holdsKey(space.id),
                    busy: _busy,
                    field: _EmailField(
                      controller: _email,
                      enabled: enabled,
                      onChanged: (_) => setState(() {
                        _error = null;
                        _notice = null;
                      }),
                      onSubmit: _invite,
                      hint: 'Email address',
                    ),
                    action: 'Invite',
                    onRole: (role) => setState(() => _role = role),
                    onShare: _invite,
                  ),
                  if (joining != null) ...[
                    const SizedBox(height: 18),
                    SpaceLinkPanel(
                      spaceId: space.id,
                      joining: joining,
                      run: _panelRun,
                      scope: space.liveNotes > 1
                          ? 'It opens ${_notesPhrase(space.liveNotes)} shared '
                                'here, not only the one you are in.'
                          : null,
                      enabled: enabled,
                    ),
                    JoinRequestsPanel(
                      spaceId: space.id,
                      joining: joining,
                      run: _panelRun,
                      enabled: enabled,
                    ),
                  ],
                ],
                if (_notice case final notice?) ...[
                  const SizedBox(height: 12),
                  _Message(notice),
                ],
                if (_error case final error?) ...[
                  const SizedBox(height: 12),
                  _Message(
                    error,
                    key: const ValueKey('share-error'),
                    isError: true,
                  ),
                ],
              ],
            ),
      actions: _actions(space, enabled),
    );
  }

  List<_FooterAction> _actions(Space? space, bool enabled) {
    if (space == null) return const [];
    return [
      if (space.isOwner)
        (
          key: const ValueKey('stop-sharing'),
          label: 'Stop sharing',
          onPressed: enabled ? () => _stopSharing(space) : null,
        )
      else
        (
          key: const ValueKey('leave-space'),
          label: 'Leave',
          onPressed: enabled ? () => _leave(space) : null,
        ),
    ];
  }
}

// ---------------------------------------------------------------------------
// Pieces both sheets use
// ---------------------------------------------------------------------------

/// Asks before blocking [member]. Blocking ends everything shared between
/// this account and them, so the question says so.
Future<bool> _askToBlock(BuildContext context, SpaceMember member) async {
  final name = member.firstName;
  return await askFirst(
        context,
        title: 'Block ${member.displayName}?',
        body:
            '$name loses access to everything you share, you leave what $name '
            'shares with you (keeping copies), and $name can’t invite you '
            'again.',
        action: 'Block',
      ) ==
      true;
}

/// Asks before leaving [space], named by the note [title], and whether to
/// keep copies; null means no. Leaving takes every note in the space, so
/// with more than one the question counts them.
Future<bool?> _askToLeave(
  BuildContext context, {
  required Sharing sharing,
  required Space space,
  required String title,
}) {
  final owner = space.shortNameOf(space.ownerId);
  final together = [
    for (final note in sharing.notesIn(space.id))
      if (!note.isHidden) note,
  ].length;
  return askFirst(
    context,
    title: together > 1
        ? 'Leave $together notes from $owner?'
        : 'Leave “$title”?',
    body: together > 1
        ? '$owner shares “$title” together with ${together - 1} more, so '
              'you leave all of them. You stop seeing $owner’s changes, and '
              '$owner keeps the notes.'
        : 'You stop seeing $owner’s changes. $owner keeps the note.',
    action: 'Leave',
    option: together > 1
        ? 'Keep private copies'
        : 'Keep a private copy in my notes',
  );
}

/// Marks what sits on a phone sheet, so the pieces both sheets use take the
/// phone's measurements there and the Mac dialog's everywhere else.
class _OnPhone extends InheritedWidget {
  const _OnPhone({required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_OnPhone>() != null;

  @override
  bool updateShouldNotify(_OnPhone oldWidget) => false;
}

/// A footer action beside Done, in words only.
typedef _FooterAction = ({Key key, String label, VoidCallback? onPressed});

/// A dialog on a desktop, a sheet with a grab handle on a phone: the same
/// header, body and footer either way, at each one's measurements.
class _SheetScaffold extends StatelessWidget {
  const _SheetScaffold({
    required this.asSheet,
    required this.title,
    required this.subtitle,
    required this.onClose,
    this.body,
    this.actions = const [],
    this.more,
    this.send,
  });

  final bool asSheet;
  final String title;
  final String subtitle;
  final VoidCallback onClose;
  final Widget? body;
  final List<_FooterAction> actions;

  /// The quiet menu beside close, for what is rare enough not to earn a row.
  final Widget? more;

  /// Copy as text and More: on a computer at the left of Done, on a phone
  /// the last line of the body.
  final Widget? send;

  @override
  Widget build(BuildContext context) {
    final content = Builder(
      builder: (context) {
        final palette = context.palette;
        final phone = asSheet;
        ButtonStyle text(Color color) => TextButton.styleFrom(
          foregroundColor: color,
          minimumSize: Size(0, phone ? 44 : 28),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: TextRole.body.inColor(color, weight: AppWeight.medium),
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Header(
              title: title,
              subtitle: subtitle,
              onClose: onClose,
              more: more,
            ),
            Flexible(
              child: FadingScroll(
                fadeKey: const ValueKey('share-fade'),
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ?body,
                    if (send case final send? when phone) ...[
                      if (body != null) const _Divider(),
                      send,
                    ],
                  ],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: palette.textPrimary.withValues(alpha: 0.06),
                    width: AppHairline.of(context),
                  ),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  phone ? 4 : 8,
                  12,
                  phone ? 0 : 8,
                ),
                child: Builder(
                  builder: (context) {
                    final words = Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final action in actions)
                          TextButton(
                            key: action.key,
                            onPressed: action.onPressed,
                            style: text(palette.textSecondary),
                            child: Text(action.label),
                          ),
                        TextButton(
                          key: const ValueKey('share-done'),
                          onPressed: onClose,
                          style: text(palette.textPrimary),
                          child: const Text('Done'),
                        ),
                      ],
                    );
                    final send = this.send;
                    if (send == null || phone) {
                      return Row(
                        children: [
                          Expanded(
                            child: Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                for (final action in actions)
                                  TextButton(
                                    key: action.key,
                                    onPressed: action.onPressed,
                                    style: text(palette.textSecondary),
                                    child: Text(action.label),
                                  ),
                              ],
                            ),
                          ),
                          TextButton(
                            key: const ValueKey('share-done'),
                            onPressed: onClose,
                            style: text(palette.textPrimary),
                            child: const Text('Done'),
                          ),
                        ],
                      );
                    }
                    // Side by side while they fit, else the ways out over
                    // the words, which keep to the right.
                    return OverflowBar(
                      alignment: MainAxisAlignment.spaceBetween,
                      overflowAlignment: OverflowBarAlignment.end,
                      overflowSpacing: 4,
                      spacing: 8,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: send,
                        ),
                        words,
                      ],
                    );
                  },
                ),
              ),
            ),
            // A phone's sheet opens the same room in its frame.
            if (!phone) const ToastClearance.room(),
          ],
        );
      },
    );
    if (asSheet) return SharingSheetFrame(child: _OnPhone(child: content));
    return Dialog(
      alignment: Alignment.topCenter,
      elevation: 0,
      insetPadding: EdgeInsets.fromLTRB(
        20,
        ((MediaQuery.sizeOf(context).height - 520) / 2).clamp(24, 150),
        20,
        24,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: WindowButtonsCard(
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: title,
          child: SizedBox(
            key: const ValueKey('share-dialog'),
            width: 500,
            child: content,
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.subtitle,
    required this.onClose,
    this.more,
  });

  final String title;
  final String subtitle;
  final VoidCallback onClose;
  final Widget? more;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = _OnPhone.of(context);
    final box = phone ? 44.0 : 28.0;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: phone ? 52 : 0),
      child: Padding(
        padding: phone
            ? const EdgeInsets.fromLTRB(20, 0, 8, 4)
            : const EdgeInsets.fromLTRB(20, 16, 12, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextRole.title.style(palette),
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    key: const ValueKey('share-subtitle'),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextRole.meta.inColor(
                      palette.textSecondary,
                      line: 16,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            if (more != null) SizedBox.square(dimension: box, child: more),
            SizedBox.square(
              dimension: box,
              child: IconButton(
                key: const ValueKey('share-dialog-close'),
                tooltip: 'Close',
                padding: EdgeInsets.zero,
                onPressed: onClose,
                icon: KapyIcon(
                  KapyIcons.closeRounded,
                  size: phone ? 20 : 16,
                  color: palette.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Who is on the note, and what each of them may do.
class _PeopleWithAccess extends StatelessWidget {
  const _PeopleWithAccess({
    required this.sharing,
    required this.space,
    this.noteId,
    required this.busy,
    required this.onAccess,
    required this.removeLabel,
    required this.onRemove,
    required this.onBlock,
    required this.onReport,
    required this.onCopyLink,
    required this.onSendAgain,
    required this.onCancelInvite,
  });

  final Sharing sharing;
  final Space space;

  /// The note this list is for, whose removals held for Undo it leaves out
  /// until they miss the server and wait to go again.
  final String? noteId;
  final bool busy;
  final void Function(String email, SpaceRole role) onAccess;

  /// What taking someone off is called here: this note, or every note in
  /// the share.
  final String removeLabel;
  final ValueChanged<SpaceMember> onRemove;
  final ValueChanged<SpaceMember> onBlock;
  final ValueChanged<SpaceMember> onReport;
  final ValueChanged<String> onCopyLink;
  final ValueChanged<SpaceInvite> onSendAgain;
  final ValueChanged<SpaceInvite> onCancelInvite;

  @override
  Widget build(BuildContext context) {
    final me = sharing.userId;
    final noteId = this.noteId;
    final present = {
      for (final person in sharing.presentIn(space.id)) person.userId: person,
    };
    final warnings = sharing.trust.warningsFor(space.id);
    final members = [
      for (final member in space.members)
        if (noteId == null ||
            !sharing.isRemovalHeld(noteId, member.email) ||
            sharing.isRemovalWaiting(noteId, member.email))
          member,
    ];
    final here = [
      ...members.where((m) => m.userId == me),
      ...members.where((m) => m.userId != me && present.containsKey(m.userId)),
      ...members.where((m) => m.userId != me && !present.containsKey(m.userId)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final warning in warnings)
          _Banner(
            icon: KapyIcons.warningRounded,
            isWarning: true,
            text: switch (space.member(warning.userId)) {
              SpaceMember(:final displayName, :final identityResetAt?) =>
                '$displayName reset encryption on '
                    '${changeDate(identityResetAt)}, so their safety code '
                    'changed. Shared notes aren’t affected. Compare safety '
                    'codes before trusting it: ${warning.current}',
              final member =>
                '${member?.displayName ?? warning.email}’s safety code '
                    'changed. If they set up a new account, compare this '
                    'safety code with them before trusting it: '
                    '${warning.current}',
            },
            action: TextButton(
              onPressed: () => sharing.trustNewKey(warning),
              child: const Text('Trust this safety code'),
            ),
          ),
        const _Label('People with access'),
        Column(
          key: const ValueKey('share-access-card'),
          children: [
            for (final member in here)
              _PersonRow(
                key: ValueKey('member-row-${member.userId}'),
                name: member.displayName,
                label: member.userId == me ? 'You' : null,
                detail: _detailFor(member, present[member.userId]),
                live: present.containsKey(member.userId),
                trailing: member.userId == me
                    ? _RoleText(member.isOwner ? 'Owner' : 'You')
                    : member.isOwner
                    ? const _RoleText('Owner')
                    : noteId != null &&
                          sharing.isRemovalWaiting(noteId, member.email)
                    ? const _RoleText('Removing…')
                    : _MemberMenu(
                        key: ValueKey('member-menu-${member.userId}'),
                        role: member.role,
                        enabled: !busy,
                        canManage: space.isOwner,
                        canRemove: space.isOwner,
                        removeLabel: removeLabel,
                        onAccess: (role) => onAccess(member.email, role),
                        onReport: () => onReport(member),
                        onBlock: () => onBlock(member),
                        onRemove: () => onRemove(member),
                      ),
              ),
            for (final invite in space.invites)
              _PersonRow(
                key: ValueKey('invite-row-${invite.token}'),
                invited: true,
                name: invite.email,
                detail: '${_accessLabel(invite.role)} · waiting to join',
                trailing: _InviteMenu(
                  key: ValueKey('invite-menu-${invite.token}'),
                  enabled: !busy && space.isOwner,
                  onCopyLink: () => onCopyLink(invite.token),
                  onSendAgain: () => onSendAgain(invite),
                  onCancel: () => onCancelInvite(invite),
                ),
              ),
          ],
        ),
      ],
    );
  }

  String _detailFor(SpaceMember member, Collaborator? present) {
    if (present != null) return present.typing ? 'Typing…' : 'Here now';
    if (!member.hasKey) {
      return member.x25519Public == null
          ? 'Hasn’t unlocked yet'
          : 'Waiting for access';
    }
    return member.email;
  }
}

String _accessLabel(SpaceRole role) => role.canEdit ? 'Can edit' : 'Can view';

/// Two notes are both notes; more are counted.
String _notesPhrase(int count) =>
    count == 2 ? 'both notes' : 'all $count notes';

/// One person: their face, their name, and what they may do.
class _PersonRow extends StatelessWidget {
  const _PersonRow({
    super.key,
    required this.name,
    this.label,
    required this.detail,
    this.trailing,
    this.invited = false,
    this.live = false,
  });

  /// Who they are: what their face is drawn from.
  final String name;

  /// What the row calls them when that isn't [name]: "You".
  final String? label;
  final String detail;
  final Widget? trailing;
  final bool invited;

  /// [detail] says what they are doing right now: typing, or here. Their face
  /// carries the sage dot while it does.
  final bool live;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = _OnPhone.of(context);
    final avatar = phone ? 32.0 : 28.0;
    final dot = phone ? 12.0 : 10.0;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: phone ? 56 : 44),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                if (invited)
                  Container(
                    key: const ValueKey('invite-face'),
                    width: avatar,
                    height: avatar,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: palette.textPrimary.withValues(alpha: 0.07),
                    ),
                    child: KapyIcon(
                      KapyIcons.mailOutlined,
                      size: phone ? 16 : 14,
                      color: palette.textTertiary,
                    ),
                  )
                else
                  ProfileAvatar(extent: avatar, name: name),
                if (live)
                  Positioned(
                    key: const ValueKey('presence-dot'),
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: dot,
                      height: dot,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: palette.accentText,
                        border: Border.all(
                          color: phone
                              ? palette.cardBackground
                              : palette.surfaceBackground,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label ?? name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextRole.body.style(palette),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextRole.meta.inColor(
                      live ? palette.textSecondary : palette.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
            if (trailing case final trailing?) ...[
              const SizedBox(width: 12),
              trailing,
            ],
          ],
        ),
      ),
    );
  }
}

/// What a sheet rarely needs, behind one button in its header so no label
/// has to share a line with it.
class _OverflowMenu extends StatelessWidget {
  const _OverflowMenu({required this.onReportNote});

  final VoidCallback onReportNote;

  @override
  Widget build(BuildContext context) {
    final phone = _OnPhone.of(context);
    return _RowMenu(
      key: const ValueKey('share-more'),
      enabled: true,
      tooltip: 'More',
      items: [
        PopupMenuItem(
          key: const ValueKey('report-note'),
          value: 'report',
          height: _menuRow,
          child: const Text('Report this note'),
        ),
      ],
      onSelected: (_) => onReportNote(),
      child: SizedBox.square(
        dimension: phone ? 44 : 28,
        child: Center(
          child: KapyIcon(
            KapyIcons.moreVerticalRounded,
            size: phone ? 20 : 16,
            color: context.palette.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _RoleText extends StatelessWidget {
  const _RoleText(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextRole.body.inColor(context.palette.textTertiary),
    );
  }
}

/// What a person on the note may do, and how to take them off it.
class _MemberMenu extends StatelessWidget {
  const _MemberMenu({
    super.key,
    required this.role,
    required this.enabled,
    required this.canManage,
    required this.canRemove,
    required this.removeLabel,
    required this.onAccess,
    required this.onReport,
    required this.onBlock,
    required this.onRemove,
  });

  final SpaceRole role;
  final bool enabled;
  final bool canManage;
  final bool canRemove;
  final String removeLabel;
  final ValueChanged<SpaceRole> onAccess;
  final VoidCallback onReport;
  final VoidCallback onBlock;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => _RowMenu(
    enabled: enabled,
    tooltip: _accessLabel(role),
    onSelected: (value) => switch (value) {
      'edit' => onAccess(SpaceRole.member),
      'view' => onAccess(SpaceRole.viewer),
      'report' => onReport(),
      'block' => onBlock(),
      _ => onRemove(),
    },
    items: [
      if (canManage) ...[
        PopupMenuItem(
          value: 'edit',
          height: _menuRow,
          enabled: !role.canEdit,
          child: const Text('Can edit'),
        ),
        PopupMenuItem(
          value: 'view',
          height: _menuRow,
          enabled: role.canEdit,
          child: const Text('Can view'),
        ),
        const PopupMenuDivider(),
      ],
      PopupMenuItem(
        value: 'report',
        height: _menuRow,
        child: const Text('Report…'),
      ),
      PopupMenuItem(
        value: 'block',
        height: _menuRow,
        child: const Text('Block…'),
      ),
      if (canRemove) ...[
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'remove',
          height: _menuRow,
          child: Text(removeLabel),
        ),
      ],
    ],
    child: _AccessButton(_accessLabel(role), chevron: canManage),
  );
}

/// An invitation nobody has accepted yet.
class _InviteMenu extends StatelessWidget {
  const _InviteMenu({
    super.key,
    required this.enabled,
    required this.onCopyLink,
    required this.onSendAgain,
    required this.onCancel,
  });

  final bool enabled;
  final VoidCallback onCopyLink;
  final VoidCallback onSendAgain;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => _RowMenu(
    enabled: enabled,
    tooltip: 'Invitation',
    onSelected: (value) => switch (value) {
      'copy' => onCopyLink(),
      'resend' => onSendAgain(),
      _ => onCancel(),
    },
    items: [
      PopupMenuItem(
        value: 'copy',
        height: _menuRow,
        child: const Text('Copy link'),
      ),
      PopupMenuItem(
        value: 'resend',
        height: _menuRow,
        child: const Text('Send again'),
      ),
      PopupMenuDivider(),
      PopupMenuItem(
        value: 'cancel',
        height: _menuRow,
        child: const Text('Cancel invitation…'),
      ),
    ],
    child: _AccessButton('Invited', chevron: enabled),
  );
}

/// A line's height in these menus: 28 with a pointer, a tap's on touch.
double get _menuRow =>
    AppControlMetrics.menuRow(touch: kMinInteractiveDimension);

/// A row's menu, which hides a notice showing while it is open. The notice
/// comes back when the menu's route ends, however it ends, even when the
/// row has gone from under it.
class _RowMenu extends StatelessWidget {
  const _RowMenu({
    super.key,
    required this.enabled,
    required this.tooltip,
    required this.items,
    required this.onSelected,
    required this.child,
  });

  final bool enabled;
  final String tooltip;
  final List<PopupMenuEntry<String>> items;
  final ValueChanged<String> onSelected;
  final Widget child;

  void _open(BuildContext context) {
    final button = context.findRenderObject()! as RenderBox;
    Toast.hide(true);
    showKapyContextMenu<String>(
      context: context,
      globalPosition: button.localToGlobal(Offset(0, button.size.height)),
      items: items,
    ).whenComplete(() => Toast.hide(false)).then((value) {
      if (value != null && context.mounted) onSelected(value);
    });
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: InkWell(
      onTap: enabled ? () => _open(context) : null,
      canRequestFocus: enabled,
      child: child,
    ),
  );
}

/// What a person row's menu opens from: their access, or that they are
/// invited, with a chevron while it can be changed.
class _AccessButton extends StatelessWidget {
  const _AccessButton(this.label, {required this.chevron, this.small = false});

  final String label;
  final bool chevron;

  /// In the people field on a Mac or a PC, at the chips' size, so two
  /// names, the + and this stand in one row.
  final bool small;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = _OnPhone.of(context);
    return SizedBox(
      height: phone ? 44 : 28,
      child: Padding(
        padding: EdgeInsets.only(left: 8, right: phone ? 0 : 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: (small && !phone ? TextRole.label : TextRole.body).inColor(
                palette.textSecondary,
              ),
            ),
            if (chevron) ...[
              const SizedBox(width: 4),
              KapyIcon(
                KapyIcons.chevronDownRounded,
                size: phone ? 14 : 12,
                color: palette.textSecondary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The address field, with the people this account already shares with
/// offered underneath it.
class _EmailField extends StatelessWidget {
  const _EmailField({
    required this.controller,
    required this.enabled,
    required this.onChanged,
    required this.onSubmit,
    this.hint = 'Add people by email',
  });

  final TextEditingController controller;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final VoidCallback? onSubmit;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = _OnPhone.of(context);
    final text = TextRole.body.style(palette);
    OutlineInputBorder border([BorderSide side = BorderSide.none]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(phone ? 9 : 6),
          borderSide: side,
        );
    return TextField(
      key: const ValueKey('share-email'),
      contextMenuBuilder: kapyTextFieldMenu,
      controller: controller,
      enabled: enabled,
      keyboardType: TextInputType.emailAddress,
      autocorrect: false,
      enableSuggestions: false,
      onChanged: onChanged,
      onSubmitted: (_) => onSubmit?.call(),
      style: text,
      textAlignVertical: TextAlignVertical.center,
      cursorColor: palette.accentText,
      cursorWidth: 1.5,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: text.copyWith(color: palette.textTertiary),
        isCollapsed: true,
        constraints: BoxConstraints.tightFor(height: phone ? 44 : 32),
        filled: true,
        fillColor: palette.textPrimary.withValues(alpha: 0.04),
        contentPadding: EdgeInsets.fromLTRB(0, 0, phone ? 12 : 10, 0),
        prefixIcon: Padding(
          padding: EdgeInsets.only(left: phone ? 12 : 10, right: 8),
          child: KapyIcon(
            KapyIcons.mailOutlined,
            size: phone ? 16 : AppControlMetrics.iconAdornment,
            color: palette.textTertiary,
          ),
        ),
        prefixIconConstraints: const BoxConstraints(),
        border: WidgetStateInputBorder.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? border(palette.focusEdge)
              : border(),
        ),
      ),
    );
  }
}

/// Who someone new may be: Can edit or Can view, side by side on one quiet
/// track, the chosen side lifted a little.
class _AccessSegments extends StatelessWidget {
  const _AccessSegments({required this.role, required this.onRole});

  final SpaceRole role;
  final ValueChanged<SpaceRole>? onRole;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = _OnPhone.of(context);
    return Container(
      key: const ValueKey('share-role'),
      height: phone ? 36 : 28,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: palette.textPrimary.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(phone ? 9 : 6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          for (final (value, label) in const [
            (SpaceRole.viewer, 'Can view'),
            (SpaceRole.member, 'Can edit'),
          ])
            Semantics(
              selected: value == role,
              inMutuallyExclusiveGroup: true,
              child: TextButton(
                key: ValueKey('share-role-${value.name}'),
                onPressed: onRole == null ? null : () => onRole!(value),
                style: TextButton.styleFrom(
                  backgroundColor: value == role
                      ? palette.textPrimary.withValues(alpha: 0.07)
                      : null,
                  disabledBackgroundColor: value == role
                      ? palette.textPrimary.withValues(alpha: 0.07)
                      : null,
                  foregroundColor: value == role
                      ? palette.textPrimary
                      : palette.textSecondary,
                  minimumSize: Size(0, phone ? 32 : 24),
                  padding: EdgeInsets.symmetric(horizontal: phone ? 12 : 10),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(phone ? 7 : 5),
                  ),
                  textStyle: TextRole.body.style(palette),
                ),
                child: Text(label),
              ),
            ),
        ],
      ),
    );
  }
}

class _SuggestionRow extends StatelessWidget {
  const _SuggestionRow({
    super.key,
    required this.person,
    required this.onTap,
    this.note,
  });

  final SharePerson person;
  final VoidCallback? onTap;

  /// What the calendar says of them, after their name: said no to the call.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.control),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
        child: Row(
          children: [
            ProfileAvatar(extent: 24, name: person.name, image: person.image),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    note == null ? person.name : '${person.name} · $note',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: chromeStyle(
                      size: AppTypeScale.control,
                      line: null,
                      weight: AppWeight.regular,
                      color: palette.textPrimary,
                    ),
                  ),
                  Text(
                    person.email,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: chromeStyle(
                      size: AppTypeScale.caption,
                      line: null,
                      weight: AppWeight.regular,
                      color: palette.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

/// Only this note, or every note the new person would otherwise join.
class _ScopeChoice extends StatelessWidget {
  const _ScopeChoice({
    required this.noteId,
    required this.noteTitle,
    required this.who,
    required this.shared,
    required this.notes,
    required this.selected,
    required this.enabled,
    required this.onChanged,
  });

  /// The note being shared, named rather than called "this note" twice.
  final String noteId;
  final String noteTitle;

  /// Whoever is being added, by name where this account knows one.
  final String who;

  /// The people already on it, in one phrase.
  final String shared;

  /// Every note in the space, this one included.
  final List<Note> notes;
  final _Audience selected;
  final bool enabled;
  final ValueChanged<_Audience> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final others = [
      for (final note in notes)
        if (note.id != noteId) note.title,
    ];
    final count = notes.length;
    return KapyControlSurface(
      key: const ValueKey('share-scope'),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$noteTitle is shared with $shared together with '
            '${_othersPhrase(others)}. Give $who:',
            style: chromeStyle(
              size: AppTypeScale.small,
              line: AppTypeScale.small * 1.4,
              weight: AppWeight.regular,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          _ChoiceRow(
            key: const ValueKey('share-scope-one'),
            label: 'Only this note',
            selected: selected == _Audience.thisNote,
            enabled: enabled,
            onTap: () => onChanged(_Audience.thisNote),
          ),
          _ChoiceRow(
            key: const ValueKey('share-scope-all'),
            label: count == 2 ? 'Both notes' : 'All $count notes',
            selected: selected == _Audience.allNotes,
            enabled: enabled,
            onTap: () => onChanged(_Audience.allNotes),
          ),
        ],
      ),
    );
  }

  static String _othersPhrase(List<String> titles) => switch (titles.length) {
    0 => 'nothing else',
    1 => titles.single,
    2 => '${titles.first} and 1 other',
    _ => '${titles.first} and ${titles.length - 1} others',
  };
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    super.key,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(AppRadii.control),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: KapyIcon(
                selected
                    ? KapyIcons.radioCheckedRounded
                    : KapyIcons.radioUncheckedRounded,
                size: AppControlMetrics.iconControl,
                color: selected
                    ? Theme.of(context).colorScheme.primary
                    : palette.textTertiary,
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                label,
                style: chromeStyle(
                  size: AppTypeScale.control,
                  line: null,
                  weight: AppWeight.regular,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Can view or can edit, and the one button, which says what happens next.
class _AccessAndShare extends StatelessWidget {
  const _AccessAndShare({
    required this.role,
    required this.enabled,
    required this.busy,
    required this.onRole,
    required this.onShare,
    this.field,
    this.action = 'Invite',
  });

  final SpaceRole role;
  final bool enabled;
  final bool busy;
  final ValueChanged<SpaceRole> onRole;
  final VoidCallback onShare;
  final Widget? field;
  final String action;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = _OnPhone.of(context);
    final buttons = Row(
      children: [
        _AccessSegments(role: role, onRole: enabled ? onRole : null),
        const Spacer(),
        FilledButton(
          key: ValueKey('share-submit-$action'),
          onPressed: enabled ? onShare : null,
          style: FilledButton.styleFrom(
            backgroundColor: phone
                ? palette.accentText.withValues(alpha: KapyTheme.tintChip)
                : palette.textPrimary.withValues(alpha: 0.06),
            foregroundColor: palette.accentText,
            disabledBackgroundColor: palette.textPrimary.withValues(
              alpha: 0.04,
            ),
            disabledForegroundColor: palette.textTertiary,
            minimumSize: Size(0, phone ? 36 : 28),
            padding: EdgeInsets.symmetric(horizontal: phone ? 16 : 12),
            tapTargetSize: phone
                ? MaterialTapTargetSize.padded
                : MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(phone ? 9 : 6),
            ),
            textStyle: chromeStyle(
              size: phone ? 15 : 13,
              line: phone ? 20 : 18,
              weight: phone ? AppWeight.semibold : AppWeight.regular,
              color: palette.accentText,
            ),
          ),
          child: Text(busy ? 'Sharing…' : action),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (field case final field?) ...[
          field,
          SizedBox(height: phone ? 6 : 10),
        ],
        buttons,
      ],
    );
  }
}

/// The first line of Share: the field, and with the first person in it the
/// one button beside it, and a quiet line under them. On a phone the button
/// runs across the sheet, under the line.
class _PeopleRow extends StatelessWidget {
  const _PeopleRow({required this.field, this.button, this.line});

  final Widget field;
  final Widget? button;
  final Widget? line;

  @override
  Widget build(BuildContext context) {
    final phone = _OnPhone.of(context);
    final button = this.button;
    final line = this.line;
    if (phone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field,
          if (line != null) ...[const SizedBox(height: 10), line],
          if (button != null) ...[const SizedBox(height: 12), button],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: field),
            if (button != null) ...[const SizedBox(width: 8), button],
          ],
        ),
        if (line != null) ...[const SizedBox(height: 8), line],
      ],
    );
  }
}

/// What somebody new may do, quietly at the field's end: Can view ⌄.
class _RoleChoice extends StatelessWidget {
  const _RoleChoice({
    required this.role,
    required this.enabled,
    required this.onRole,
  });

  final SpaceRole role;
  final bool enabled;
  final ValueChanged<SpaceRole> onRole;

  @override
  Widget build(BuildContext context) => _RowMenu(
    key: const ValueKey('share-role'),
    enabled: enabled,
    tooltip: 'What they can do',
    onSelected: (value) =>
        onRole(value == 'edit' ? SpaceRole.member : SpaceRole.viewer),
    items: [
      for (final (value, choice) in const [
        ('view', SpaceRole.viewer),
        ('edit', SpaceRole.member),
      ])
        PopupMenuItem(
          key: ValueKey('share-role-${choice.name}'),
          value: value,
          height: _menuRow,
          child: _Ticked(_accessLabel(choice), ticked: choice == role),
        ),
    ],
    child: _AccessButton(_accessLabel(role), chevron: true, small: true),
  );
}

/// A menu line with a tick at its end when it's the one chosen.
class _Ticked extends StatelessWidget {
  const _Ticked(this.label, {required this.ticked});

  final String label;
  final bool ticked;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: ticked,
    child: Row(
      children: [
        Expanded(child: Text(label)),
        if (ticked)
          KapyIcon(
            KapyIcons.checkRounded,
            size: 14,
            color: context.palette.textSecondary,
          ),
      ],
    ),
  );
}

/// The sheet's one main button, beside the field: as tall as the field on a
/// computer, across the sheet on a phone.
class _MainButton extends StatelessWidget {
  const _MainButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final phone = _OnPhone.of(context);
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: Size(0, phone ? 44 : 32),
        padding: EdgeInsets.symmetric(horizontal: phone ? 16 : 14),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: TextRole.control.style(
          context.palette,
          weight: AppWeight.medium,
        ),
      ),
      child: Text(label),
    );
  }
}

/// "or", small, between the people and the link: the link is the other way.
class _OrDivider extends StatelessWidget {
  const _OrDivider();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget line() => Expanded(
      child: Container(
        height: AppHairline.of(context),
        color: palette.textPrimary.withValues(alpha: 0.06),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          line(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              'or',
              key: const ValueKey('share-or'),
              // Two thin letters: the tertiary grey reads lighter on them
              // than on a line of words (rc-log844 L1).
              style: TextRole.meta.inColor(palette.textSecondary),
            ),
          ),
          line(),
        ],
      ),
    );
  }
}

/// The people in the field, as chips, and the address being typed, all in
/// one box, with what they may do at its end once somebody is in it. On a
/// computer, once the field holds people and is left, a + stands in for the
/// empty space to type in.
class _WhoField extends StatelessWidget {
  const _WhoField({
    required this.controller,
    required this.focus,
    required this.chips,
    required this.enabled,
    required this.onChanged,
    required this.onSubmit,
    required this.onRemove,
    this.trailing,
  });

  final TextEditingController controller;
  final FocusNode focus;

  /// Each person in, by address and what the chip calls them.
  final List<(String, String)> chips;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final VoidCallback? onSubmit;
  final ValueChanged<String>? onRemove;

  /// Can view ⌄, with the first person.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = _OnPhone.of(context);
    final text = TextRole.body.style(palette);
    final radius = BorderRadius.circular(phone ? 9 : 6);
    final field = TextField(
      key: const ValueKey('share-email'),
      contextMenuBuilder: kapyTextFieldMenu,
      controller: controller,
      focusNode: focus,
      enabled: enabled,
      keyboardType: TextInputType.emailAddress,
      autocorrect: false,
      enableSuggestions: false,
      onChanged: onChanged,
      onSubmitted: (_) => onSubmit?.call(),
      style: text,
      textAlignVertical: TextAlignVertical.center,
      cursorColor: palette.accentText,
      cursorWidth: 1.5,
      decoration: InputDecoration(
        hintText: chips.isEmpty ? 'Add people by email' : 'Add someone',
        hintStyle: text.copyWith(color: palette.textTertiary),
        isCollapsed: true,
        filled: false,
        border: InputBorder.none,
        constraints: BoxConstraints(minHeight: phone ? 32 : 24),
        contentPadding: EdgeInsets.symmetric(vertical: phone ? 6 : 3),
      ),
    );
    final chipViews = [
      for (final (email, label) in chips)
        _Chip(
          key: ValueKey('share-chip-$email'),
          email: email,
          label: label,
          onRemove: onRemove == null ? null : () => onRemove!(email),
        ),
    ];
    final trailing = this.trailing;
    return ListenableBuilder(
      listenable: Listenable.merge([focus, controller]),
      builder: (context, _) {
        final folded =
            !phone &&
            chips.isNotEmpty &&
            !focus.hasFocus &&
            controller.text.isEmpty;
        final typing = folded
            ? Offstage(child: field)
            : Padding(
                padding: EdgeInsets.only(left: chips.isEmpty || phone ? 0 : 6),
                child: field,
              );
        final plus = Tooltip(
          message: 'Add someone',
          child: InkWell(
            key: const ValueKey('share-add'),
            onTap: enabled ? focus.requestFocus : null,
            canRequestFocus: false,
            customBorder: const CircleBorder(),
            child: Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: palette.controlBorder),
                color: palette.controlBackground,
              ),
              child: KapyIcon(
                KapyIcons.addRounded,
                size: 14,
                color: palette.textSecondary,
              ),
            ),
          ),
        );
        final Widget inside;
        if (phone) {
          inside = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (chipViews.isNotEmpty) ...[
                Wrap(
                  key: const ValueKey('share-chips'),
                  spacing: 6,
                  runSpacing: 4,
                  children: chipViews,
                ),
                const SizedBox(height: 4),
              ],
              Row(
                children: [
                  Expanded(child: typing),
                  if (trailing != null) SizedBox(height: 32, child: trailing),
                ],
              ),
            ],
          );
        } else {
          inside = Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => Wrap(
                    key: const ValueKey('share-chips'),
                    spacing: 4,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ...chipViews,
                      if (folded) ...[
                        plus,
                        typing,
                      ] else
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            minWidth: chips.isEmpty
                                ? box.maxWidth
                                : (box.maxWidth / 2).clamp(0, 140),
                            maxWidth: box.maxWidth,
                          ),
                          child: IntrinsicWidth(child: typing),
                        ),
                    ],
                  ),
                ),
              ),
              if (trailing != null) ...[
                Container(
                  width: AppHairline.of(context),
                  height: 16,
                  margin: const EdgeInsets.only(left: 6),
                  color: palette.textPrimary.withValues(alpha: 0.12),
                ),
                SizedBox(height: 24, child: trailing),
              ],
            ],
          );
        }
        return GestureDetector(
          onTap: enabled ? focus.requestFocus : null,
          behavior: HitTestBehavior.opaque,
          child: Container(
            key: const ValueKey('share-who'),
            constraints: BoxConstraints(minHeight: phone ? 44 : 32),
            padding: EdgeInsets.fromLTRB(
              chips.isEmpty ? (phone ? 12 : 10) : 4,
              chips.isEmpty ? (phone ? 5 : 3) : 3,
              trailing == null ? (phone ? 12 : 10) : 0,
              chips.isEmpty ? (phone ? 5 : 3) : 3,
            ),
            decoration: BoxDecoration(
              color: palette.textPrimary.withValues(alpha: 0.04),
              borderRadius: radius,
              border: Border.fromBorderSide(
                focus.hasFocus
                    ? palette.focusEdge
                    : const BorderSide(color: Colors.transparent),
              ),
            ),
            child: inside,
          ),
        );
      },
    );
  }
}

/// One person in the field, by name where the account knows it, with the
/// cross that takes them out again.
class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.email,
    required this.label,
    required this.onRemove,
  });

  final String email;
  final String label;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = _OnPhone.of(context);
    return Semantics(
      label: label == email ? email : '$label, $email',
      excludeSemantics: true,
      child: Container(
        padding: EdgeInsets.fromLTRB(phone ? 12 : 8, 2, phone ? 4 : 3, 2),
        decoration: BoxDecoration(
          color: palette.controlBackground,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          border: Border.all(color: palette.controlBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: (phone ? TextRole.body : TextRole.label).style(
                  palette,
                  color: palette.textPrimary,
                  weight: AppWeight.medium,
                ),
              ),
            ),
            SizedBox(width: phone ? 6 : 4),
            Tooltip(
              message: 'Remove $label',
              child: InkWell(
                key: ValueKey('share-chip-remove-$email'),
                onTap: onRemove,
                customBorder: const CircleBorder(),
                child: Padding(
                  padding: EdgeInsets.all(phone ? 4 : 1),
                  child: Container(
                    width: phone ? 20 : 16,
                    height: phone ? 20 : 16,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: palette.textPrimary.withValues(alpha: 0.06),
                    ),
                    child: KapyIcon(
                      KapyIcons.closeRounded,
                      size: phone ? 12 : 10,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The quiet line between the sheet's parts.
class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Container(
      height: AppHairline.of(context),
      color: context.palette.textPrimary.withValues(alpha: 0.06),
    ),
  );
}

/// A row of Share with its round icon, its words, and what it does at the
/// end: the link, and My day's Make a post.
class _IconRow extends StatelessWidget {
  const _IconRow({
    super.key,
    required this.icon,
    required this.title,
    this.detail,
    this.trailing,
  });

  final KapyIconData icon;
  final String title;
  final Widget? detail;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = _OnPhone.of(context);
    final face = phone ? 36.0 : 32.0;
    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: phone ? 56 : 44),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Container(
              width: face,
              height: face,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: palette.textPrimary.withValues(alpha: 0.05),
              ),
              child: KapyIcon(
                icon,
                size: phone ? 18 : 16,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextRole.body.style(
                      palette,
                      weight: AppWeight.medium,
                    ),
                  ),
                  if (detail case final detail?) ...[
                    const SizedBox(height: 1),
                    DefaultTextStyle.merge(
                      style: TextRole.meta.inColor(palette.textTertiary),
                      child: detail,
                    ),
                  ],
                ],
              ),
            ),
            if (trailing case final trailing?) ...[
              const SizedBox(width: 12),
              trailing,
            ],
          ],
        ),
      ),
    );
    return row;
  }
}

/// A link made before pages, to the space the note is shared in: who can
/// open it, Switch off and Copy link, as it stood before.
class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.link,
    required this.enabled,
    required this.onCopy,
    required this.onSwitchOff,
    this.opensMore,
  });

  final JoinLink link;
  final bool enabled;
  final VoidCallback onCopy;
  final VoidCallback onSwitchOff;
  final String? opensMore;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final link = this.link;
    final phone = _OnPhone.of(context);
    final quiet = TextRole.meta.inColor(palette.textTertiary);
    return Column(
      key: const ValueKey('share-link'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _IconRow(
          icon: KapyIcons.linkRounded,
          title: link.role == SpaceRole.member
              ? 'Anyone with the link can edit'
              : 'Anyone with the link can view',
          detail: Wrap(
            key: const ValueKey('share-link-detail'),
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (link.approval)
                Text('They ask to join, and you let them in · ', style: quiet),
              _InlineAction(
                key: const ValueKey('share-link-off'),
                label: 'Switch off',
                onTap: enabled ? onSwitchOff : null,
              ),
            ],
          ),
          trailing: TonalButton(
            weight: _buttonWeight,
            key: const ValueKey('share-link-copy'),
            neutral: true,
            onPressed: enabled ? onCopy : null,
            label: 'Copy link',
          ),
        ),
        if (opensMore case final opensMore?)
          Padding(
            padding: EdgeInsets.only(top: phone ? 2 : 4),
            child: Row(
              children: [
                KapyIcon(
                  KapyIcons.infoOutlined,
                  size: phone ? 16 : 14,
                  color: palette.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    opensMore,
                    key: const ValueKey('share-link-scope'),
                    style: TextRole.meta.inColor(palette.textSecondary),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// What of a meeting goes, as the quiet line says it: "Summary, decisions
/// and to-dos".
String _partsPhrase(MeetingParts parts) {
  final chosen = [
    if (parts.summary) 'summary',
    if (parts.decisions) 'decisions',
    if (parts.todos) 'to-dos',
    if (parts.said) 'what was said',
  ];
  if (chosen.isEmpty) return '';
  final list = chosen.length == 1
      ? chosen.single
      : '${chosen.take(chosen.length - 1).join(', ')} and ${chosen.last}';
  return '${list[0].toUpperCase()}${list.substring(1)}';
}

/// Change, in the sheet: which of a meeting's parts go on its page. One
/// stays chosen at least.
class _PartsChoice extends StatelessWidget {
  const _PartsChoice({
    required this.parts,
    required this.enabled,
    required this.onChanged,
  });

  final MeetingParts parts;
  final bool enabled;
  final ValueChanged<MeetingParts> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final quiet = TextRole.meta.inColor(palette.textSecondary);
    final chosen = [
      parts.summary,
      parts.decisions,
      parts.todos,
      parts.said,
    ].where((on) => on).length;
    Widget part(
      String key,
      String label,
      bool on,
      MeetingParts Function(bool on) toggled, {
      String? detail,
    }) => CheckboxListTile(
      key: ValueKey('share-part-$key'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      // The sheet's one orange is its button: the ticks are ink.
      activeColor: palette.textPrimary,
      checkColor: palette.surfaceBackground,
      value: on,
      onChanged: !enabled || (on && chosen == 1)
          ? null
          : (value) => onChanged(toggled(value ?? false)),
      title: Text(label),
      subtitle: detail == null ? null : Text(detail, style: quiet),
    );
    // The phone's sheet paints its own ground, so the rows' ink needs a
    // surface of their own to show on.
    return Material(
      key: const ValueKey('share-parts'),
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            part(
              'summary',
              'Summary',
              parts.summary,
              (on) => parts.copyWith(summary: on),
            ),
            part(
              'decisions',
              'Decisions',
              parts.decisions,
              (on) => parts.copyWith(decisions: on),
            ),
            part(
              'todos',
              'To-dos, by person',
              parts.todos,
              (on) => parts.copyWith(todos: on),
            ),
            part(
              'said',
              'What was said',
              parts.said,
              (on) => parts.copyWith(said: on),
              detail: 'Everything said in the call, written down.',
            ),
            const SizedBox(height: 4),
            Text(
              'The recording itself is never shared.',
              key: const ValueKey('share-parts-recording'),
              style: quiet,
            ),
            if (parts.said)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Everything said goes on the page, marked as you or the '
                  'others.',
                  key: const ValueKey('share-parts-said'),
                  style: quiet,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What the sheet says when the server refused a page, in words.md's words.
String _pageRefusalWords(PageRefusal refusal) => switch (refusal) {
  PageLimitReached(:final limit, :final max) => switch (limit) {
    'live' =>
      'You have $max pages switched on. Switch one off to make another.',
    'new-per-day' => 'That’s $max new pages today. You can make more tomorrow.',
    'pictures' =>
      'Your pages hold a lot of pictures already. Switch off a page with '
          'pictures to make room.',
    'updates-per-day' =>
      'That’s $max updates today. You can update it again tomorrow.',
    _ =>
      'This note is too big for a page. Fewer or smaller pictures would fit.',
  },
  PageTooBig() =>
    'This note is too big for a page. Fewer or smaller pictures would fit.',
  PagesBlocked() =>
    'You can’t make pages on this account. Write to hello@kapynotes.com if '
        'you think this is wrong.',
  PageGone(removed: true) => 'This page was taken down after a report.',
  PageGone() => 'This page is off now. Copy link makes a new one.',
  PagesNeedPro() || PagesOff() => 'That did not work.',
};

/// A page refusal in its words, through the sheet's one place for errors.
class _PageWords implements Exception {
  const _PageWords(this.words);

  final String words;
}

/// The note as a page: who can open it, and Copy link. Once it's out, when
/// it was put, Update when the note has changed since, and Switch off.
class _PageRow extends StatelessWidget {
  const _PageRow({
    required this.page,
    required this.changed,
    required this.enabled,
    required this.leftOut,
    required this.onCopy,
    required this.onUpdate,
    required this.onSwitchOff,
  });

  /// The page that's out, or null before Copy link makes one.
  final LivePage? page;
  final bool changed;
  final bool enabled;

  /// What stays in the note, in one sentence; null when nothing does.
  final String? leftOut;
  final VoidCallback onCopy;
  final VoidCallback onUpdate;
  final VoidCallback onSwitchOff;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final page = this.page;
    final phone = _OnPhone.of(context);
    final quiet = TextRole.meta.inColor(palette.textSecondary);
    final off = _InlineAction(
      key: const ValueKey('share-link-off'),
      label: 'Switch off',
      onTap: enabled ? onSwitchOff : null,
    );
    final at = page?.updatedAt;
    return Column(
      key: const ValueKey('share-link'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _IconRow(
          icon: KapyIcons.linkRounded,
          title: 'Anyone with the link can view',
          detail: page == null
              ? const Text(
                  'Opens in any browser, no app needed',
                  key: ValueKey('share-link-detail'),
                )
              : Wrap(
                  key: const ValueKey('share-link-detail'),
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (changed && page.link != null && at != null) ...[
                      Text(
                        '${pageAsItWas(at.toLocal(), now: DateTime.now())} · ',
                        style: quiet,
                      ),
                      // Update and Switch off wrap together, never apart.
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _InlineAction(
                            key: const ValueKey('share-link-update'),
                            label: 'Update',
                            onTap: enabled ? onUpdate : null,
                          ),
                          Text(' · ', style: quiet),
                          off,
                        ],
                      ),
                    ] else
                      off,
                  ],
                ),
          // A page whose key this device can't open can only go off.
          trailing: page != null && page.link == null
              ? null
              : TonalButton(
                  weight: _buttonWeight,
                  key: const ValueKey('share-link-copy'),
                  neutral: true,
                  onPressed: enabled ? onCopy : null,
                  label: 'Copy link',
                ),
        ),
        if (leftOut case final leftOut?)
          Padding(
            padding: EdgeInsets.only(top: phone ? 2 : 4),
            child: Row(
              children: [
                KapyIcon(
                  KapyIcons.infoOutlined,
                  size: phone ? 16 : 14,
                  color: palette.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    leftOut,
                    key: const ValueKey('share-link-left-out'),
                    style: TextRole.meta.inColor(palette.textSecondary),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Share's buttons are medium on a Mac or a PC, as on the board; a phone's
/// keep the regular weight that lets its row of three fit.
double get _buttonWeight =>
    AppPlatform.hasPointer ? AppWeight.medium : AppWeight.regular;

/// A few underlined words in a row's small line that do something: Switch
/// off, Update, Change.
class _InlineAction extends StatelessWidget {
  const _InlineAction({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final style = TextRole.meta
        .inColor(palette.textSecondary)
        .copyWith(
          decoration: TextDecoration.underline,
          decorationColor: palette.textSecondary,
        );
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: _OnPhone.of(context) ? 6 : 1),
          child: Text(label, style: style),
        ),
      ),
    );
  }
}

/// Signed out, in place of who and the link: what signing in adds.
class _SignInLine extends StatelessWidget {
  const _SignInLine({required this.onSignIn});

  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return KapyControlSurface(
      key: const ValueKey('share-sign-in'),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Share with people, or by a link',
                  style: TextRole.body.style(palette),
                ),
                const SizedBox(height: 2),
                Text(
                  'Sign in to send it by email, edit it together, or make a '
                  'page anyone can open.',
                  style: TextRole.meta.inColor(palette.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          TonalButton(
            weight: _buttonWeight,
            key: const ValueKey('share-sign-in-button'),
            onPressed: onSignIn,
            label: 'Sign in',
          ),
        ],
      ),
    );
  }
}

/// Copy as text, and More with whatever else there is: every way the thing
/// leaves the app that isn't to a person or by the link. On a phone Other
/// apps… stands beside Copy as text, for that is WhatsApp and Messages. A
/// menu of one is no menu: that one stands there itself.
class _SendLine extends StatelessWidget {
  const _SendLine({
    required this.out,
    required this.subject,
    this.postInMore = true,
  });

  final ShareOut out;

  /// What the thing is called, for the system's sheet.
  final String subject;

  /// My day keeps Make a post in a row of its own instead.
  final bool postInMore;

  Future<void> _copy(BuildContext context) async {
    final text = await out.text();
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) Toast.show(context, 'Copied as text');
  }

  Future<void> _otherApps(BuildContext context, BuildContext button) async {
    final from = _rectOf(button);
    final text = await out.text();
    final outcome = await SystemShare.shareText(
      text,
      subject: subject,
      from: from,
    );
    // Where the system's sheet can't open, the words are on the clipboard
    // to paste instead, and the toast says so.
    if (outcome == SystemShareOutcome.failed ||
        outcome == SystemShareOutcome.unsupported) {
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) Toast.show(context, 'Copied as text');
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = _OnPhone.of(context);
    final post = postInMore ? out.makePost : null;
    final save = out.saveAsFile;
    final credit = out.postSpendsCredit ? ' · 1 credit' : '';
    final _OutButton? other = SystemShare.isOffered
        ? (
            key: const ValueKey('share-other-apps'),
            icon: KapyIcons.shareRounded,
            label: 'Other apps…',
            onPressed: (button) => _otherApps(context, button),
          )
        : null;
    final standing = <_OutButton>[
      (
        key: const ValueKey('share-copy-text'),
        icon: KapyIcons.copyRounded,
        label: 'Copy as text',
        onPressed: (_) => _copy(context),
      ),
      if (phone) ?other,
    ];
    final more = <_OutButton>[
      if (save != null)
        (
          key: const ValueKey('share-save-file'),
          icon: KapyIcons.downloadRounded,
          label: 'Save as a file',
          onPressed: (button) {
            Navigator.of(button).pop();
            unawaited(save());
          },
        ),
      if (!phone) ?other,
      if (post != null)
        (
          key: const ValueKey('share-post'),
          icon: KapyIcons.quillWriteOutlined,
          label: 'Make a post$credit',
          onPressed: (_) => _makePost(context, post),
        ),
    ];
    if (more.length == 1) standing.add(more.removeLast());
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final button in standing)
          Builder(
            builder: (context) => TonalButton(
              weight: _buttonWeight,
              key: button.key,
              neutral: true,
              icon: phone ? null : button.icon,
              label: button.label,
              onPressed: () => button.onPressed!(context),
            ),
          ),
        if (more.isNotEmpty) _MoreOut(items: more),
      ],
    );
  }
}

/// Where a pressed button is on screen, for the system's sheet to point at.
Rect? _rectOf(BuildContext button) {
  final box = button.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// One way out at the foot of Share. It is handed the context of what was
/// pressed, for the system's sheet to point at.
typedef _OutButton = ({
  Key key,
  KapyIconData icon,
  String label,
  void Function(BuildContext button)? onPressed,
});

/// More, at the foot of Share: a small menu of the ways out that don't stand
/// on the line themselves.
class _MoreOut extends StatelessWidget {
  const _MoreOut({required this.items});

  final List<_OutButton> items;

  void _open(BuildContext context) {
    final button = _rectOf(context)!;
    Toast.hide(true);
    showKapyContextMenu<int>(
      context: context,
      globalPosition: button.bottomRight.translate(0, 4),
      preferredGlobalBounds: Offset.zero & MediaQuery.sizeOf(context),
      avoidGlobalBounds: button,
      items: [
        for (final (index, item) in items.indexed)
          PopupMenuItem(
            key: item.key,
            value: index,
            height: _menuRow,
            child: Text(item.label),
          ),
      ],
    ).whenComplete(() => Toast.hide(false)).then((index) {
      if (index != null && context.mounted) {
        items[index].onPressed?.call(context);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Builder(
    builder: (context) => TonalButton(
      weight: _buttonWeight,
      key: const ValueKey('share-out-more'),
      neutral: true,
      opensMenu: true,
      onPressed: () => _open(context),
      label: 'More',
    ),
  );
}

/// Share closes for the post's draft, which opens in Kapy AI.
void _makePost(BuildContext context, VoidCallback post) {
  Navigator.of(context).pop();
  post();
}

/// My day's own row, under the link: Make a post, the one orange button
/// there.
class _PostRow extends StatelessWidget {
  const _PostRow({required this.out, required this.quiet});

  final ShareOut out;

  /// Somebody is in the field, so sending to them is the orange one.
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final makePost = out.makePost;
    if (makePost == null) return const SizedBox.shrink();
    void post() => _makePost(context, makePost);
    final phone = _OnPhone.of(context);
    final credit = out.postSpendsCredit ? ' · 1 credit' : '';
    return _IconRow(
      key: const ValueKey('share-post'),
      icon: KapyIcons.quillWriteOutlined,
      title: 'For LinkedIn or X$credit',
      trailing: quiet
          ? TonalButton(
              weight: _buttonWeight,
              key: const ValueKey('share-post-button'),
              neutral: true,
              onPressed: post,
              label: 'Make a post',
            )
          : FilledButton(
              key: const ValueKey('share-post-button'),
              onPressed: post,
              style: FilledButton.styleFrom(
                minimumSize: Size(0, phone ? 36 : 28),
                padding: EdgeInsets.symmetric(horizontal: phone ? 16 : 12),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('Make a post'),
            ),
    );
  }
}

/// Opens a post's network, the post copied first. Tests stand in for the
/// browser here.
@visibleForTesting
Future<bool> Function(Uri link) debugOpenPostLink = (link) =>
    launchUrl(link, mode: LaunchMode.externalApplication);

/// A post's one main button (one-share.md, What stands first): Open
/// LinkedIn, Open X or Open Threads, which copies the post and opens the
/// network to paste it into; an Instagram caption's Copy; on a phone the
/// system's sheet. Copy stands beside it, quiet, and the line that says so
/// under them. Kapy Notes never posts.
class PostOpenButton extends StatelessWidget {
  const PostOpenButton({
    super.key,
    required this.network,
    required this.text,
    this.phone = false,
  });

  final PostNetwork network;

  /// The post, as Copy copies it.
  final String text;

  /// On a phone, where the system's sheet takes the post.
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final open = phone ? null : postOpenUri(network, text);
    final label = phone
        ? 'Share'
        : open == null
        ? 'Copy'
        : 'Open ${network.label}';
    return Builder(
      builder: (button) => FilledButton(
        key: const ValueKey('post-open'),
        onPressed: () => unawaited(_go(button, open)),
        style: FilledButton.styleFrom(
          minimumSize: Size(0, phone ? 36 : 30),
          padding: EdgeInsets.symmetric(horizontal: phone ? 16 : 12),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text(label, maxLines: 1),
      ),
    );
  }

  Future<void> _go(BuildContext button, Uri? open) async {
    if (phone) {
      final outcome = await SystemShare.shareText(
        text,
        subject: network.title,
        from: _rectOf(button),
      );
      if (outcome != SystemShareOutcome.failed &&
          outcome != SystemShareOutcome.unsupported) {
        return;
      }
      await Clipboard.setData(ClipboardData(text: text));
      if (button.mounted) Toast.show(button, 'Copied as text');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    final opened = open != null && await debugOpenPostLink(open);
    if (!opened && button.mounted) {
      Toast.show(button, 'Copied', icon: KapyIcons.copyRounded);
    }
  }
}

/// The look back's picture, and Copy picture, Save picture and Other apps….
class _PictureRows extends StatelessWidget {
  const _PictureRows({
    required this.png,
    required this.name,
    required this.subject,
    required this.savePicture,
  });

  final Uint8List png;
  final String name;
  final String subject;
  final Future<void> Function() savePicture;

  Future<void> _copy(BuildContext context) async {
    try {
      await const ImageClipboard().writePicture(png);
      if (context.mounted) Toast.show(context, 'Copied');
    } on Object {
      if (context.mounted) {
        Toast.show(context, 'The picture couldn’t be copied', isError: true);
      }
    }
  }

  Future<void> _otherApps(BuildContext button) async {
    final from = _rectOf(button);
    // Where a note's export goes too: the one folder Android hands files
    // out of, emptied by the next export rather than now, since the other
    // app reads the file after the sheet answers.
    final directory = Directory(
      '${(await getTemporaryDirectory()).path}/export',
    );
    await directory.create(recursive: true);
    final file = File('${directory.path}/$name');
    await file.writeAsBytes(png, flush: true);
    await SystemShare.shareFile(
      file.path,
      mimeType: 'image/png',
      suggestedName: name,
      from: from,
    );
  }

  @override
  Widget build(BuildContext context) {
    final phone = _OnPhone.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: phone ? 320 : 260),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.control),
              child: Image.memory(
                png,
                key: const ValueKey('share-picture'),
                semanticLabel: subject,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            TonalButton(
              weight: _buttonWeight,
              key: const ValueKey('share-save-picture'),
              neutral: true,
              icon: KapyIcons.downloadRounded,
              label: 'Save picture',
              onPressed: () => unawaited(savePicture()),
            ),
            const Spacer(),
            TonalButton(
              weight: _buttonWeight,
              key: const ValueKey('share-copy-picture'),
              icon: KapyIcons.copyRounded,
              label: 'Copy picture',
              onPressed: () => _copy(context),
            ),
          ],
        ),
        if (SystemShare.isOffered) ...[
          const _Divider(),
          Align(
            alignment: Alignment.centerLeft,
            child: Builder(
              builder: (button) => TonalButton(
                weight: _buttonWeight,
                key: const ValueKey('share-other-apps'),
                neutral: true,
                icon: KapyIcons.shareRounded,
                label: 'Other apps…',
                onPressed: () => unawaited(_otherApps(button)),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    super.key,
    required this.icon,
    required this.text,
    this.isWarning = false,
    this.action,
  });

  final KapyIconData icon;
  final String text;
  final bool isWarning;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = isWarning
        ? Theme.of(context).colorScheme.error
        : palette.textSecondary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: KapyControlSurface(
        color: isWarning
            ? color.withValues(alpha: 0.07)
            : palette.controlBackground,
        borderColor: isWarning
            ? color.withValues(alpha: 0.42)
            : palette.controlBorder,
        padding: const EdgeInsets.fromLTRB(11, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: KapyIcon(
                    icon,
                    size: AppControlMetrics.iconAdornment,
                    color: color,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    text,
                    style: chromeStyle(
                      size: AppTypeScale.small,
                      line: AppTypeScale.small * 1.45,
                      weight: AppWeight.regular,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            if (action case final action?)
              Align(alignment: Alignment.centerRight, child: action),
          ],
        ),
      ),
    );
  }
}

/// A whole state instead of the sheet's controls: hidden, or without Pro.
class _StatePanel extends StatelessWidget {
  const _StatePanel({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  final KapyIconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: palette.controlBackground,
              borderRadius: BorderRadius.circular(AppRadii.control),
              border: Border.all(color: palette.controlBorder),
            ),
            child: KapyIcon(
              icon,
              size: AppControlMetrics.iconFeature,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: chromeStyle(
              size: AppTypeScale.control,
              line: null,
              weight: AppWeight.regular,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(body, style: _bodyStyle(context)),
          if (action case final action?) ...[
            const SizedBox(height: 12),
            Align(alignment: Alignment.centerLeft, child: action),
          ],
        ],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 4),
      child: Text(text, style: TextRole.meta.style(context.palette)),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text, {super.key, this.isError = false});

  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = isError
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.primary;
    final mark = isError ? palette.dangerText : color;
    return Semantics(
      liveRegion: true,
      child: KapyControlSurface(
        color: color.withValues(alpha: 0.07),
        borderColor: color.withValues(alpha: 0.34),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: KapyIcon(
                isError
                    ? KapyIcons.errorOutlined
                    : KapyIcons.checkCircleRounded,
                size: AppControlMetrics.iconAdornment,
                color: mark,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: chromeStyle(
                  size: AppTypeScale.small,
                  line: AppTypeScale.small * 1.4,
                  weight: AppWeight.regular,
                  color: isError ? mark : palette.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _firstName(String name, String fallback) {
  final first = name.trim().split(RegExp(r'\s+')).first;
  return first.isEmpty ? fallback : first;
}

TextStyle _bodyStyle(BuildContext context) => chromeStyle(
  size: AppTypeScale.control,
  line: AppTypeScale.control * 1.4,
  weight: AppWeight.regular,
  color: context.palette.textPrimary,
);
