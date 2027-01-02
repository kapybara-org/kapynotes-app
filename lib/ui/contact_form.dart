import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../diagnostics/crash_hooks.dart';
import '../sync/account.dart';
import '../sync/contact.dart';
import 'account/sync_pane.dart';
import 'context_menu.dart';
import 'settings_rows.dart';
import 'sheet_grabber.dart';
import 'touch_sheet.dart';

/// Opens the letter from Settings, over whatever is already open.
///
/// [version] is the one Settings already read, when it has. A computer does
/// not read one there, so the form reads the package itself, and sends
/// "unknown" if that is not a version either. [person] is who is signed in.
/// The server reads their name and address from the account; the form only
/// says who the reply goes to, and does not send either.
Future<void> showContactForm(
  BuildContext context, {
  Account? account,
  ContactPerson? person,
  String? version,
  ContactDrafts? drafts,
  ContactWriter? send,
  Future<String> Function()? readVersion,
  List<String> Function()? bugDetails,
  Future<void> Function({String? token})? sendBugDetails,
}) {
  final signedIn = person ?? contactPersonOf(account);
  final hooks = CrashHooks.instance;
  return showSheetOrDialog<void>(
    context,
    builder: (asSheet) => ContactForm(
      asSheet: asSheet,
      person: signedIn,
      version: version,
      drafts: drafts ?? const FileContactDrafts(),
      send: send ?? sendContact,
      readVersion: readVersion ?? _packageVersion,
      bugDetails: bugDetails ?? (hooks == null ? null : () => hooks.bugLines()),
      sendBugDetails:
          sendBugDetails ??
          (hooks == null ? null : ({String? token}) => hooks.sendBug(token: token)),
    ),
  );
}

Future<String> _packageVersion() async =>
    (await PackageInfo.fromPlatform()).version;

/// The same inset for the topic, email, name and message. A text field's
/// outline adds its own gap, so the fields pass this and turn that gap off.
const _letterInset = EdgeInsets.fromLTRB(12, 10, 12, 10);

/// The letter. One action, Send. Closing keeps what was typed, unless it
/// was sent, in which case the draft is already gone.
class ContactForm extends StatefulWidget {
  const ContactForm({
    super.key,
    required this.asSheet,
    required this.drafts,
    required this.send,
    required this.readVersion,
    this.person,
    this.version,
    this.bugDetails,
    this.sendBugDetails,
  });

  final bool asSheet;
  final ContactPerson? person;
  final String? version;
  final ContactDrafts drafts;
  final ContactWriter send;
  final Future<String> Function() readVersion;

  /// Set only when a crash report can be attached. Existing callers that
  /// do not pass it keep the letter exactly as it was.
  final List<String> Function()? bugDetails;
  final Future<void> Function({String? token})? sendBugDetails;

  @override
  State<ContactForm> createState() => _ContactFormState();
}

class _ContactFormState extends State<ContactForm> {
  final _topicKey = GlobalKey();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _message = TextEditingController();

  /// Who the letter is from. Starts as the signed-in person, and becomes
  /// null when that sign-in has ended, so the form can ask for a name and
  /// email without losing the message.
  ContactPerson? _person;

  ContactTopic _topic = ContactTopic.bug;
  bool _includeDetails = true;
  bool _showDetails = false;
  String _status = '';
  bool _statusIsFailure = false;
  bool _sending = false;

  /// False until the saved draft has been read, so closing before that
  /// cannot write an empty letter over a real one.
  bool _ready = false;

  /// True once the person has changed anything, so a late draft cannot
  /// wipe what they just typed.
  bool _edited = false;

  /// True once this letter was mailed, so closing does not save it again.
  bool _sent = false;

  /// Who this letter waits for. The account the form was opened as, not the
  /// sign-in after it ends: an ended sign-in must not move the letter into
  /// the slot for nobody.
  String? get _draftAccount => widget.person?.email;

  @override
  void initState() {
    super.initState();
    _person = widget.person;
    _name.addListener(_changed);
    _email.addListener(_changed);
    _message.addListener(_changed);
    unawaited(_load());
  }

  Future<void> _load() async {
    final draft = await widget.drafts.load(_draftAccount);
    if (!mounted) return;
    if (draft != null && !_edited) {
      _topic = ContactTopic.byWire(draft.topic);
      _name.text = draft.name;
      _email.text = draft.email;
      _message.text = draft.message;
    }
    setState(() => _ready = true);
    if (_edited) _persist();
  }

  void _changed() {
    _edited = true;
    if (_sent) _sent = false;
    _persist();
  }

  ContactDraft get _draft => ContactDraft(
    topic: _topic.wire,
    name: _name.text,
    email: _email.text,
    message: _message.text,
  );

  bool get _blank {
    final draft = _draft;
    return draft.topic == ContactTopic.bug.wire &&
        draft.name.trim().isEmpty &&
        draft.email.trim().isEmpty &&
        draft.message.trim().isEmpty;
  }

  void _persist() {
    if (!_ready || _sent) return;
    if (_blank) {
      unawaited(widget.drafts.clear(_draftAccount));
    } else {
      unawaited(widget.drafts.save(_draftAccount, _draft));
    }
  }

  @override
  void dispose() {
    _persist();
    _name.dispose();
    _email.dispose();
    _message.dispose();
    super.dispose();
  }

  Future<void> _pickTopic() async {
    final menu = (
      heading: "What’s this about?",
      groups: [
        [
          for (final topic in ContactTopic.values)
            KapyMenuAction(
              value: topic.wire,
              label: topic.label,
              checked: topic == _topic,
            ),
        ],
      ],
    );
    final box = _topicKey.currentContext?.findRenderObject() as RenderBox?;
    final at = box == null || !box.hasSize
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    final picked = AppPlatform.hasPointer
        ? await showKapyContextMenu<String>(
            context: context,
            globalPosition: at == null
                ? Offset.zero
                : at.bottomLeft.translate(0, 4),
            avoidGlobalBounds: at,
            useRootNavigator: true,
            items: kapyMenuItems(menu, key: (value) => 'contact-topic-$value'),
          )
        : await showKapyMenuSheet(
            context,
            menu,
            title: "What’s this about?",
            key: (value) => 'contact-topic-$value',
            useRootNavigator: true,
          );
    if (picked == null || !mounted) return;
    setState(() => _topic = ContactTopic.byWire(picked));
    _changed();
  }

  String? _problem() {
    final signedIn = _person != null;
    if (!signedIn) {
      if (!contactEmailOk(_email.text)) {
        return "That email doesn’t look right.";
      }
      final name = _name.text.trim();
      if (name.isEmpty ||
          name.toLowerCase() == _email.text.trim().toLowerCase()) {
        return 'Add your name.';
      }
      if (!contactNameOk(name)) {
        return "That doesn’t look right. Your message is still here.";
      }
    }
    if (_message.text.trim().isEmpty) return 'Write your message.';
    if (!contactMessageOk(_message.text)) {
      return "That doesn’t look right. Your message is still here.";
    }
    return null;
  }

  Future<void> _send() async {
    final problem = _problem();
    if (problem != null) {
      setState(() {
        _status = problem;
        _statusIsFailure = true;
      });
      return;
    }
    setState(() {
      _sending = true;
      _status = 'Sending…';
      _statusIsFailure = false;
    });
    final person = _person;
    final write = ContactWrite(
      topic: _topic.wire,
      message: _message.text,
      system: contactSystem(),
      version: await _version(),
      token: person?.token,
      name: person == null ? _name.text.trim() : null,
      email: person == null ? _email.text.trim() : null,
    );
    final outcome = await widget.send(write);
    if (outcome == ContactOutcome.sent) {
      _sent = true;
      if (_topic == ContactTopic.bug &&
          _includeDetails &&
          widget.sendBugDetails != null) {
        try {
          await widget.sendBugDetails!(token: person?.token);
        } catch (_) {}
      }
      await widget.drafts.clear(_draftAccount);
      _name.clear();
      _email.clear();
      _message.clear();
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (outcome == ContactOutcome.signedOut) _person = null;
      _status = _said(outcome);
      _statusIsFailure = outcome != ContactOutcome.sent;
    });
  }

  Future<String> _version() async {
    final given = widget.version?.trim() ?? '';
    if (contactVersionOk(given)) return given;
    try {
      final read = (await widget.readVersion()).trim();
      if (contactVersionOk(read)) return read;
    } catch (_) {}
    return 'unknown';
  }

  String _said(ContactOutcome outcome) => switch (outcome) {
    ContactOutcome.sent => "Sent. We’ll write back.",
    ContactOutcome.offline => "You’re offline. Your message is still here.",
    ContactOutcome.missing =>
      "Couldn’t send that. Write to $contactAddress. Your message is still here.",
    ContactOutcome.slow =>
      "That’s a lot of messages. Try again in a while. Your message is still here.",
    ContactOutcome.rejected =>
      "That doesn’t look right. Your message is still here.",
    ContactOutcome.unavailable =>
      "Couldn’t send that. Try again in a while. Your message is still here.",
    ContactOutcome.signedOut =>
      "Your sign-in has ended. Add your name and email. Your message is still here.",
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = !AppPlatform.hasPointer;
    final body = _letter(palette, phone);
    if (!widget.asSheet) {
      return Dialog(
        key: const ValueKey('contact-form'),
        backgroundColor: palette.surfaceBackground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 440,
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: body,
        ),
      );
    }
    final card = inTouchCard(context);
    return Material(
      key: const ValueKey('contact-form'),
      color: palette.surfaceBackground,
      borderRadius: card
          ? BorderRadius.circular(AppRadii.surface)
          : const BorderRadius.vertical(top: Radius.circular(AppRadii.surface)),
      clipBehavior: Clip.antiAlias,
      child: SheetOverKeyboard(color: palette.surfaceBackground, child: body),
    );
  }

  Widget _letter(CalcPalette palette, bool phone) {
    final person = _person;
    final details = widget.bugDetails?.call();
    final fields = <Widget>[
      _label(palette, "What’s this about?"),
      const SizedBox(height: 6),
      _topicButton(palette, phone),
      if (person != null) ...[
        const SizedBox(height: 14),
        Text(
          contactFromLine(person),
          key: const ValueKey('contact-from'),
          style: chromeStyle(
            size: SettingsMetrics.noteSize,
            line: SettingsMetrics.noteLine,
            weight: AppWeight.regular,
            color: palette.textSecondary,
          ),
        ),
      ] else ...[
        const SizedBox(height: 14),
        _label(palette, 'Email'),
        const SizedBox(height: 6),
        SettingsField(
          key: const ValueKey('contact-email'),
          controller: _email,
          hint: 'you@example.com',
          keyboardType: TextInputType.emailAddress,
          autofill: const [AutofillHints.email],
          textInputAction: TextInputAction.next,
          inset: _letterInset,
        ),
        const SizedBox(height: 14),
        _label(palette, 'Name'),
        const SizedBox(height: 6),
        SettingsField(
          key: const ValueKey('contact-name'),
          controller: _name,
          hint: 'Your name',
          capitalization: TextCapitalization.words,
          autofill: const [AutofillHints.name],
          textInputAction: TextInputAction.next,
          inset: _letterInset,
        ),
      ],
      const SizedBox(height: 14),
      _label(palette, 'Message'),
      const SizedBox(height: 6),
      SettingsField(
        key: const ValueKey('contact-message'),
        controller: _message,
        hint: 'What should we know?',
        minLines: 5,
        maxLines: 8,
        maxLength: contactMessageMax,
        autocorrect: true,
        enableSuggestions: true,
        keyboardType: TextInputType.multiline,
        textInputAction: TextInputAction.newline,
        capitalization: TextCapitalization.sentences,
        inset: _letterInset,
      ),
      const SizedBox(height: 10),
      Text(
        "We’ll also get your app version and what kind of device you use.",
        style: chromeStyle(
          size: SettingsMetrics.noteSize,
          line: SettingsMetrics.noteLine,
          weight: AppWeight.regular,
          color: palette.textTertiary,
        ),
      ),
      if (details != null && _topic == ContactTopic.bug) ...[
        const SizedBox(height: 8),
        SettingsToggleRow(
          title: 'Include what went wrong',
          subtitle: 'The same details a crash report sends. Nothing you wrote.',
          value: _includeDetails,
          onChanged: (value) => setState(() {
            _includeDetails = value;
            if (!value) _showDetails = false;
          }),
        ),
        if (_includeDetails)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('bug-see'),
              onPressed: () => setState(() => _showDetails = !_showDetails),
              child: Text(
                _showDetails ? 'Hide what’s included' : 'See what’s included',
              ),
            ),
          ),
        if (_includeDetails && _showDetails)
          for (var i = 0; i < details.length; i++)
            Text(
              details[i],
              key: ValueKey('bug-line-$i'),
              style: chromeStyle(
                size: SettingsMetrics.noteSize,
                line: SettingsMetrics.noteLine,
                weight: AppWeight.regular,
                color: palette.textSecondary,
              ),
            ),
      ],
    ];
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.asSheet && !inTouchCard(context)) const SheetGrabber(),
        _header(palette, phone),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: fields,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                key: const ValueKey('contact-status'),
                liveRegion: true,
                child: Text(
                  _status,
                  style: chromeStyle(
                    size: SettingsMetrics.noteSize,
                    line: SettingsMetrics.noteLine,
                    weight: AppWeight.regular,
                    color: _statusIsFailure
                        ? palette.dangerText
                        : palette.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              _sendButton(palette, phone),
            ],
          ),
        ),
      ],
    );
    final scroll = SingleChildScrollView(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: column,
    );
    if (widget.asSheet) {
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.92,
        ),
        child: scroll,
      );
    }
    return scroll;
  }

  Widget _label(CalcPalette palette, String text) => Text(
    text,
    style: chromeStyle(
      size: SettingsMetrics.noteSize,
      line: SettingsMetrics.noteLine,
      weight: AppWeight.medium,
      color: palette.textSecondary,
    ),
  );

  Widget _topicButton(CalcPalette palette, bool phone) {
    return Semantics(
      button: true,
      label: "What’s this about?",
      value: _topic.label,
      child: Material(
        key: _topicKey,
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(phone ? 10 : 6),
        child: InkWell(
          key: const ValueKey('contact-topic'),
          onTap: _sending ? null : _pickTopic,
          borderRadius: BorderRadius.circular(phone ? 10 : 6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: _letterInset,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _topic.label,
                        style: chromeStyle(
                          size: SettingsMetrics.titleSize,
                          line: SettingsMetrics.titleLine,
                          weight: AppWeight.regular,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    KapyIcon(
                      KapyIcons.chevronDownRounded,
                      size: 16,
                      color: palette.textTertiary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(CalcPalette palette, bool phone) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, widget.asSheet ? 4 : 16, 12, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Semantics(
                header: true,
                child: Text(
                  'Contact us',
                  style: TextRole.title.style(palette, touch: phone),
                ),
              ),
            ),
          ),
          _close(palette, phone),
        ],
      ),
    );
  }

  Widget _close(CalcPalette palette, bool phone) {
    final extent = phone ? 44.0 : 30.0;
    return IconButton(
      key: const ValueKey('contact-close'),
      tooltip: 'Close',
      style:
          IconButton.styleFrom(
            fixedSize: Size.square(extent),
            minimumSize: Size.square(extent),
            maximumSize: Size.square(extent),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: const CircleBorder(),
          ).copyWith(
            backgroundColor: KapyTheme.fillStates(
              phone ? Colors.transparent : palette.selectedBackground,
              ink: palette.textPrimary,
              disabled: palette.selectedBackground,
            ),
          ),
      onPressed: () => Navigator.maybePop(context),
      icon: KapyIcon(
        KapyIcons.closeRounded,
        size: phone ? 18 : 14,
        color: palette.textSecondary,
      ),
    );
  }

  Widget _sendButton(CalcPalette palette, bool phone) {
    return SizedBox(
      height: phone ? 48 : 36,
      child: FilledButton(
        key: const ValueKey('contact-send'),
        onPressed: _sending ? null : _send,
        style: FilledButton.styleFrom(
          backgroundColor: palette.accentFill,
          foregroundColor: palette.onAccent,
          disabledBackgroundColor: palette.accentFill.withValues(alpha: 0.45),
          disabledForegroundColor: palette.onAccent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(phone ? 14 : 8),
          ),
          textStyle: chromeStyle(
            size: phone ? 17 : 14,
            line: phone ? 22 : 18,
            weight: AppWeight.medium,
            color: palette.onAccent,
          ),
        ),
        child: Text(_sending ? 'Sending…' : 'Send'),
      ),
    );
  }
}
