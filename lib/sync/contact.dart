import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../core/platform.dart';
import 'account.dart';
import 'config.dart';
import 'device_name.dart';
import 'safety.dart';

/// Where a letter from Settings goes, and the words the form uses when the
/// route is not there yet. Matches [safetyContact].
const String contactAddress = safetyContact;

/// The search and Quick find target for Contact us. It is not a row key:
/// opening it shows the form rather than scrolling to a setting.
const String contactUsTarget = 'contact-us';

/// Wire values mirrored from kapynotes/packages/contract/src/contact.ts.
/// Flutter does not import that package.
enum ContactTopic {
  bug('bug', 'Bug report'),
  idea('idea', 'Feature idea'),
  feedback('feedback', 'Feedback'),
  question('question', 'Question'),
  pro('pro', 'Kapy Pro and payments'),
  account('account', 'Account and sign-in'),
  other('other', 'Something else');

  const ContactTopic(this.wire, this.label);
  final String wire;
  final String label;

  static ContactTopic byWire(String wire) => ContactTopic.values.firstWhere(
    (topic) => topic.wire == wire,
    orElse: () => ContactTopic.bug,
  );
}

const int contactMessageMax = 4000;
const int contactNameMax = 80;
const int contactEmailMax = 320;

final RegExp _emailShape = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
final RegExp _nameControls = RegExp(r'[\u0000-\u001f\u007f]');
final RegExp _messageControls = RegExp(
  r'[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]',
);
final RegExp contactVersionPattern = RegExp(
  r'^[0-9A-Za-z][0-9A-Za-z.+-]{0,31}$',
);

/// Whether [email] is worth sending. The server checks again.
bool contactEmailOk(String email) {
  final value = email.trim();
  return value.length <= contactEmailMax &&
      !_nameControls.hasMatch(value) &&
      _emailShape.hasMatch(value);
}

/// Whether [name] is one line we can show. Whitespace alone is not a name.
bool contactNameOk(String name) {
  final value = name.trim();
  return value.isNotEmpty &&
      value.length <= contactNameMax &&
      !_nameControls.hasMatch(value);
}

/// Whether [message] is a letter. Newline and tab may stay; other controls may not.
bool contactMessageOk(String message) {
  final value = message.trim();
  return value.isNotEmpty &&
      value.length <= contactMessageMax &&
      !_messageControls.hasMatch(value);
}

bool contactVersionOk(String version) =>
    contactVersionPattern.hasMatch(version);

/// Who a signed-in letter is from. [name] is null when the account has none
/// worth showing, the same rule as [AccountUser.needsName].
class ContactPerson {
  const ContactPerson({required this.email, required this.token, this.name});

  final String email;
  final String? name;
  final String token;
}

/// The signed-in person, or null. The server reads the name and address from
/// the account; this is only who the form says the letter is from.
ContactPerson? contactPersonOf(Account? account) {
  final user = account?.user;
  final token = account?.token;
  if (user == null || token == null || token.isEmpty) return null;
  final name = user.name.trim();
  final shown = user.needsName || _nameControls.hasMatch(name) ? null : name;
  return ContactPerson(email: user.email, name: shown, token: token);
}

/// "From Ada. We’ll reply to ada@example.com." or, with no name, the reply line.
/// The address is the account's, including Apple's hidden address.
String contactFromLine(ContactPerson person) {
  final name = person.name;
  if (name == null || name.isEmpty) return "We’ll reply to ${person.email}.";
  return "From $name. We’ll reply to ${person.email}.";
}

/// The system kind the server knows. A tablet is an iPad only on iOS; Android
/// stays Android, which is the word the contract has for it.
String contactSystem() {
  if (AppPlatform.isMacOS) return 'mac';
  if (AppPlatform.isWindows) return 'windows';
  if (AppPlatform.isIOS) return hasTabletScreen ? 'ipad' : 'iphone';
  if (AppPlatform.isAndroid) return 'android';
  return 'linux';
}

/// What the form asks the server to mail. [name] and [email] are set only
/// when nobody is signed in. [token] is the session, never written into the body.
class ContactWrite {
  const ContactWrite({
    required this.topic,
    required this.message,
    required this.system,
    required this.version,
    this.name,
    this.email,
    this.token,
  });

  final String topic;
  final String message;
  final String system;
  final String version;
  final String? name;
  final String? email;
  final String? token;

  Map<String, Object?> toJson() => {
    'topic': topic,
    'message': message.replaceAll('\r\n', '\n').replaceAll('\r', '\n'),
    'system': system,
    'version': version,
    if (name != null) 'name': name,
    if (email != null) 'email': email,
  };
}

enum ContactOutcome {
  sent,
  offline,
  missing,
  slow,
  rejected,
  unavailable,

  /// The bearer was not a live sign-in. The letter was not sent. The form
  /// asks for a name and email and keeps what was typed.
  signedOut,
}

typedef ContactWriter = Future<ContactOutcome> Function(ContactWrite write);

/// Posts [write] to `/contact`. A network failure is [ContactOutcome.offline].
/// Nothing of the letter is printed.
Future<ContactOutcome> sendContact(
  ContactWrite write, {
  http.Client? client,
}) async {
  final own = client == null;
  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .post(
          Uri.parse(kApiBaseUrl).resolve('contact'),
          headers: {
            'content-type': 'application/json',
            'accept': 'application/json',
            if (write.token != null) 'authorization': 'Bearer ${write.token}',
          },
          body: jsonEncode(write.toJson()),
        )
        .timeout(const Duration(seconds: 30));
    return switch (response.statusCode) {
      204 => ContactOutcome.sent,
      404 => ContactOutcome.missing,
      429 => ContactOutcome.slow,
      400 || 413 || 415 => ContactOutcome.rejected,
      401 => ContactOutcome.signedOut,
      _ => ContactOutcome.unavailable,
    };
  } on TimeoutException {
    return ContactOutcome.offline;
  } catch (_) {
    return ContactOutcome.offline;
  } finally {
    if (own) httpClient.close();
  }
}

/// What was typed, so closing the form does not lose it. Not a note.
class ContactDraft {
  const ContactDraft({
    required this.topic,
    required this.name,
    required this.email,
    required this.message,
  });

  final String topic;
  final String name;
  final String email;
  final String message;

  Map<String, Object?> toJson() => {
    'topic': topic,
    'name': name,
    'email': email,
    'message': message,
  };

  static ContactDraft? parse(String raw) {
    try {
      return fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  static ContactDraft? fromJson(Object? decoded) {
    if (decoded is! Map) return null;
    return ContactDraft(
      topic: decoded['topic'] is String
          ? decoded['topic'] as String
          : ContactTopic.bug.wire,
      name: decoded['name'] is String ? decoded['name'] as String : '',
      email: decoded['email'] is String ? decoded['email'] as String : '',
      message: decoded['message'] is String ? decoded['message'] as String : '',
    );
  }
}

/// The address a letter waits under. Empty when nobody is signed in, so
/// that letter is not the next account's.
String _draftKey(String? account) => account?.trim().toLowerCase() ?? '';

/// Where an unsent letter waits. Each account has its own, and a letter
/// typed while nobody is signed in waits apart from those. [account] is the
/// signed-in address, or null when nobody is signed in. A failure to read
/// or write must not crash the form: the words stay on screen either way.
abstract class ContactDrafts {
  const ContactDrafts();
  Future<ContactDraft?> load(String? account);
  Future<void> save(String? account, ContactDraft draft);
  Future<void> clear(String? account);
}

class MemoryContactDrafts extends ContactDrafts {
  final Map<String, ContactDraft> _letters = {};

  /// The letter saved while nobody is signed in.
  ContactDraft? get current => _letters[_draftKey(null)];

  @override
  Future<ContactDraft?> load(String? account) async =>
      _letters[_draftKey(account)];

  @override
  Future<void> save(String? account, ContactDraft draft) {
    _letters[_draftKey(account)] = draft;
    return Future.value();
  }

  @override
  Future<void> clear(String? account) {
    _letters.remove(_draftKey(account));
    return Future.value();
  }
}

/// `contact-draft.json` in application support, beside the notes store and
/// not in it. One file holds every waiting letter, each under its account.
/// A letter saved before accounts were kept names nobody, so it is not
/// shown. Every path and IO failure is swallowed.
class FileContactDrafts extends ContactDrafts {
  const FileContactDrafts();

  static const fileName = 'contact-draft.json';

  Future<File?> _file() async {
    try {
      final support = await getApplicationSupportDirectory();
      return File('${support.path}/$fileName');
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, ContactDraft>> _read() async {
    try {
      final file = await _file();
      if (file == null || !file.existsSync()) return {};
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map || decoded['message'] is String) return {};
      final letters = <String, ContactDraft>{};
      for (final entry in decoded.entries) {
        final draft = ContactDraft.fromJson(entry.value);
        if (draft != null) letters['${entry.key}'] = draft;
      }
      return letters;
    } catch (_) {
      return {};
    }
  }

  Future<void> _write(Map<String, ContactDraft> letters) async {
    try {
      final file = await _file();
      if (file == null) return;
      if (letters.isEmpty) {
        if (file.existsSync()) file.deleteSync();
        return;
      }
      file.writeAsStringSync(
        jsonEncode({
          for (final entry in letters.entries) entry.key: entry.value.toJson(),
        }),
      );
    } catch (_) {}
  }

  @override
  Future<ContactDraft?> load(String? account) async =>
      (await _read())[_draftKey(account)];

  @override
  Future<void> save(String? account, ContactDraft draft) async {
    final letters = await _read();
    letters[_draftKey(account)] = draft;
    await _write(letters);
  }

  @override
  Future<void> clear(String? account) async {
    final letters = await _read();
    letters.remove(_draftKey(account));
    await _write(letters);
  }
}
