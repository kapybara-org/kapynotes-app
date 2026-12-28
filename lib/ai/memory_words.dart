import 'kapy_memory.dart';

/// What a message asks of Kapy AI's memory, read on the device from the
/// person's own words, so it works the same whichever model answers.
class MemoryAsk {
  const MemoryAsk({
    this.remember = const [],
    this.forget = const [],
    this.forgetAll = false,
    required this.rest,
  });

  /// "Remember that …": each thing to keep, in the person's words.
  final List<String> remember;

  /// "Forget …": what each forgetting is about.
  final List<String> forget;

  /// "Forget everything you remember".
  final bool forgetAll;

  /// The rest of the message, still to be answered. Empty when the message
  /// was only about memory.
  final String rest;
}

/// The sentences of [text] that ask Kapy AI to remember or forget, or null
/// when none does.
MemoryAsk? parseMemoryAsk(String text) {
  final remember = <String>[];
  final forget = <String>[];
  var forgetAll = false;
  final rest = <String>[];
  for (final sentence in _sentences(text)) {
    final plain = _plain(sentence);
    final asked = _rememberAsk.firstMatch(plain);
    // A question remembers only when it says what to keep: "Can you
    // remember that I'm vegetarian?", never "Can you remember my dentist?".
    if (asked != null &&
        (!plain.endsWith('?') || (asked[1] != null && asked[2] != null))) {
      remember.add(_tidy(asked[3]!));
      continue;
    }
    final gone = _forgetAsk.firstMatch(plain);
    // "Forget the train, how do I get there by bus?" is a question.
    final about = gone == null || (plain.endsWith('?') && gone[1] == null)
        ? null
        : _tidy(gone[2]!);
    if (about != null && !_vague.hasMatch(about) && !_clause.hasMatch(about)) {
      if (_everything.hasMatch(about)) {
        forgetAll = true;
      } else {
        forget.add(about);
      }
      continue;
    }
    rest.add(sentence);
  }
  if (remember.isEmpty && forget.isEmpty && !forgetAll) return null;
  return MemoryAsk(
    remember: [
      for (final fact in remember)
        if (fact.isNotEmpty) fact,
    ],
    forget: forget,
    forgetAll: forgetAll,
    rest: rest.join(' ').trim(),
  );
}

/// The lasting things [text] says about the person: who they are, what they
/// are working on, who is who to them, and how they like answers. Questions
/// say nothing lasting, except the clause before one ("I'm installing a
/// 5 kW system, how many panels do I need?").
List<String> noticeMemories(String text) {
  final found = <String>[];
  for (final sentence in _sentences(text)) {
    var plain = _plain(sentence);
    if (plain.endsWith('?')) {
      final comma = plain.indexOf(', ');
      if (comma < 0) continue;
      plain = plain.substring(0, comma);
    }
    final clause = _tidy(plain);
    if (_lasting.any((pattern) => pattern.hasMatch(clause))) {
      found.add(clause);
    }
    if (found.length == 3) break;
  }
  return found;
}

/// Whether Kapy AI may keep [fact] by itself, without being told to
/// remember it: nothing about health beyond diet and allergies, nor faith,
/// politics or sex, nor a secret or a number that identifies. The same words
/// as Kapy AI Cloud's own check (NEVER_KEPT in the kapynotes server's
/// ai-lookups.ts), in English, Hindi and Hinglish.
bool keptByItself(String fact) => !_neverKept.hasMatch(fact);

final RegExp _neverKept = RegExp(
  r'''(diabet|insulin|blood pressure|\bbp\b|thyroid|cancer|asthma|anxiety|depress|adhd|autis|bipolar|therap|medicat|medicine|tablet|pregnan|\bhiv\b|disorder|disease|illness|surgery|hindu|muslim|islam|christian|\bjain|sikh|buddhis|jewish|pooja|puja|namaz|\bpray|worship|\bgod\b|allah|bhagwan|ramadan|ramzan|roza|navratri|ekadashi|\bvrat|upvas|gurdwara|mandir|masjid|church|temple|mosque|religio|atheis|\bbjp\b|congress|\bvot(e|ing)\b|politic|liberal|conservative|\bgay\b|lesbian|bisexual|queer|transgender|sexual|password|\bpin\b|passport|aadhaar|\bpan card|\d{6,}|मधुमेह|डायबिटीज|बीपी|थायरॉइड|डिप्रेशन|दवा|पूजा|नमाज़|नमाज|मंदिर|मस्जिद|धर्म|हिंदू|मुस्लिम|जैन|सिख|ईसाई|भाजपा|कांग्रेस|वोट|पासवर्ड|आधार|survivor|patient|sufferer|wheelchair|crutch|disab|\bdeaf|blind(ness)?\b|hearing|eyesight|glaucoma|cataract|\bstroke|injur|paraly|palsy|amput|epilep|seizure|migraine|arthrit|dialysis|kidney|heart (attack|condition|disease|patient|problem)|cardiac|cholesterol|obes|\bpcod?s?\b|endometriosis|menstru|\bmy periods?\b|\bivf\b|infertil|fertility|miscarr|chemo|tumou?r|covid|\bocd\b|ptsd|schizo|anorex|bulim|insomnia|apno?ea|dyslex|mental health|health condition|\bpain\b|\bsick\b|unwell|\bin (the )?hospital|hospitali[sz]|addict|alcohol|rehab|\bsober\b|teetotal|smok|bimar|bimaar|sugar hai|dawai|catholic|protestant|\bbible|quran|koran|\bgita\b|synagogue|spiritual|halal|kosher|jhatka|hajj|umrah|\beid\b|diwali|christmas|easter|karva ?chauth|chhath|iskcon|baptis|\bparsi|zoroastr|caste|brahmin|dalit|\bfasting\b|\bpriest|communist|socialist|marxis|left-wing|right-wing|democrat|republican|\btory\b|labour party|\bmodi\b|aam aadmi|election|activist|feminis|\bsex\b|\btrans\b|non-?binary|asexual|pansexual|\blgbt|condom|contracept|\bporn|\bstd\b|\bsti\b|बीमार|कैंसर|विकलांग|गर्भ|अस्पताल|ईद|व्रत|रोज़ा|रोजा|नवरात्रि|गुरुद्वारा|चर्च|जाति|ब्राह्मण|चुनाव|सेक्स|समलैंगिक)''',
  caseSensitive: false,
);

/// Whether [text], the person's own message, says something about them, so
/// Kapy AI Cloud may check it for a lasting fact to keep: a sentence, or the
/// clause before a question, that starts with "I", "my", "we", "call me",
/// "always", "keep", "main", "mera", "मैं" and the like. Questions alone say
/// nothing about them.
bool saysAboutThemself(String text) {
  for (final sentence in _sentences(text.replaceAll('।', '.'))) {
    var plain = _plain(sentence);
    if (plain.endsWith('?')) {
      final comma = plain.indexOf(', ');
      if (comma < 0) continue;
      plain = plain.substring(0, comma);
    }
    if (_aboutMe.hasMatch(plain)) return true;
  }
  return false;
}

final RegExp _aboutMe = RegExp(
  r"^(?:(?:also|and|so|ok|okay|btw|fyi|hey|hi|well|actually|by the way|"
  r"please)[,!]?\s+)?"
  r"(?:i|i'm|im|i've|i'd|i'll|my|we|we're|our|call me|always|never|keep|"
  r"main|mai|mein|mera|meri|mere|mujhe|hum|hamara|hamari|humara|humari|"
  r"hamesha)\b"
  r"|^(?:मैं|मै|मेरा|मेरी|मेरे|मुझे|हम|हमारा|हमारी)(?:\s|$)",
  caseSensitive: false,
);

/// What a memory is about when there can be only one of it, such as the
/// person's name: a new one replaces the old.
String? memorySlot(String text) {
  final plain = _plain(text).toLowerCase();
  if (RegExp(r"^(?:my name is|call me|i go by)\b").hasMatch(plain)) {
    return 'name';
  }
  if (RegExp(r"^i (?:live in|am based in|'m based in)\b").hasMatch(plain)) {
    return 'home';
  }
  return null;
}

/// [text] as two memories that say the same thing compare: lower case, its
/// words alone.
String sameMemory(String text) => _plain(text)
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// The memories "forget [about]" means: those that share most of its words.
List<KapyMemory> forgetMatches(List<KapyMemory> memories, String about) {
  final wanted = _words(about);
  if (wanted.isEmpty) return const [];
  final scored = [
    for (final memory in memories)
      (memory, _words(memory.text.v).intersection(wanted).length),
  ];
  final best = scored.fold(0, (best, item) => item.$2 > best ? item.$2 : best);
  if (best == 0 || best * 2 < wanted.length) return const [];
  return [
    for (final (memory, score) in scored)
      if (score == best) memory,
  ];
}

/// The most memories one answer is given.
const int memoryContextMax = 10;

/// All of them together, in characters, so they never slow an answer down
/// or crowd the notes out.
const int memoryContextChars = 1200;

/// The memories that go with [question]: how the person likes answers and
/// what they are called always, then those that share its words, then the
/// newest, as many as fit [max] and [chars].
List<KapyMemory> pickMemories(
  List<KapyMemory> memories,
  String question, {
  int max = memoryContextMax,
  int chars = memoryContextChars,
}) {
  final asked = _words(question);
  int score(KapyMemory memory) =>
      (_shapesAnswers(memory.text.v) ? 100 : 0) +
      _words(memory.text.v).intersection(asked).length;
  final ranked = [...memories]
    ..sort((a, b) {
      final byScore = score(b).compareTo(score(a));
      return byScore != 0 ? byScore : b.createdAt.compareTo(a.createdAt);
    });
  final picked = <KapyMemory>[];
  var spent = 0;
  for (final memory in ranked) {
    if (picked.length == max) break;
    final size = memory.text.v.length;
    if (spent + size > chars) continue;
    picked.add(memory);
    spent += size;
  }
  return picked;
}

bool _shapesAnswers(String text) {
  final plain = _plain(text).toLowerCase();
  return memorySlot(plain) == 'name' ||
      RegExp(r'\b(?:answers?|repl(?:y|ies)|responses?)\b').hasMatch(plain);
}

final _rememberAsk = RegExp(
  r"^(?:(?:please|ok|okay|also|and|hey kapy)[,!]?\s+)*"
  r"((?:can|could|would|will) you\s+(?:please\s+)?)?"
  r"(?:remember|don't forget|do not forget|keep in mind)"
  r"(?!\s+(?:to|when|how|what|where|why|which|if)\b)"
  r"(\s+that)?[:,]?\s+(.+)$",
  caseSensitive: false,
);

final _forgetAsk = RegExp(
  r"^(?:(?:please|ok|okay|also|and)[,!]?\s+)*"
  r"((?:can|could|would|will) you\s+(?:please\s+)?)?"
  r"forget(?:\s+(?:that|about|what i (?:said|told you) about))?\s+(.+)$",
  caseSensitive: false,
);

/// A forget that runs on into something else to do, which is for the model.
final _clause = RegExp(
  r'; |, (?:how|what|where|when|why|who|which|is|are|do|does|did|can|could|'
  r"would|will|please|now|instead|then|just|let's|let us|tell|show|give|"
  r'write|find|explain|summari[sz]e|list|make)\b|'
  r'\band (?:then )?(?:summari[sz]e|tell|show|list|give|write|find|'
  r'explain|answer|make)\b',
  caseSensitive: false,
);

/// "Forget it" and the like are about the chat, not a memory.
final _vague = RegExp(
  r'^(?:it|this|that|me|them|the (?:last|previous) (?:answer|reply|one|question))$',
  caseSensitive: false,
);

final _everything = RegExp(
  r'^(?:everything|all of it|all)(?: (?:you (?:know|remember|have remembered)'
  r'(?: about me)?|about me|i (?:told|asked) you(?: to remember)?))?$',
  caseSensitive: false,
);

const _people =
    'colleague|coworker|co-worker|manager|boss|wife|husband|partner|son|'
    'daughter|brother|sister|friend|best friend|mother|father|mom|mum|dad|'
    'assistant|client|doctor|teacher|accountant|landlord|teammate|'
    'cofounder|co-founder|neighbour|neighbor|fiancée?|girlfriend|boyfriend|'
    'dog|cat';

/// The jobs "I'm a …" keeps by itself, and being a parent. Anything else
/// is left to Kapy AI Cloud's own check, so that what someone is never
/// turns out to be their health.
const _jobs =
    'engineer|developer|programmer|designer|architect|manager|director|'
    'founder|co-?founder|ceo|cto|cfo|coo|consultant|analyst|accountant|ca|'
    'lawyer|advocate|attorney|solicitor|barrister|judge|teacher|professor|'
    'lecturer|tutor|principal|researcher|scientist|economist|statistician|'
    'mathematician|physicist|chemist|biologist|student|intern|trainee|'
    'apprentice|doctor|nurse|surgeon|dentist|pharmacist|physician|vet|'
    'veterinarian|chef|cook|baker|writer|author|journalist|editor|reporter|'
    'photographer|artist|illustrator|animator|musician|singer|actor|actress|'
    'dancer|filmmaker|producer|farmer|electrician|plumber|carpenter|'
    'mechanic|technician|driver|pilot|banker|entrepreneur|freelancer|'
    'contractor|marketer|salesperson|recruiter|officer|civil servant|'
    'soldier|firefighter|homemaker|housewife|retiree|administrator|'
    'secretary|receptionist|clerk|cashier|shopkeeper|trader|investor|'
    'translator|interpreter|librarian|coach|trainer|athlete|gardener|'
    'tailor|beautician|hairdresser|barber|parent|mother|father|mom|mum|dad';

const _projects =
    'installing|building|renovating|planning|setting up|working on|writing|'
    'learning|studying|training for|preparing for|moving to|saving for|'
    'organising|organizing|running|launching|designing|researching';

final _lasting = [
  RegExp(r"^(?:my name is|call me|i go by)\s+\S", caseSensitive: false),
  RegExp(
    r"^i (?:live|am based|'m based|work|study|grew up) (?:in|at|for|as)\s+\S",
    caseSensitive: false,
  ),
  RegExp(r"^i(?:'m| am) (?:from|based in)\s+\S", caseSensitive: false),
  RegExp(r"^i(?:'m| am) (?:" + _projects + r")\s+\S", caseSensitive: false),
  RegExp(
    "^i(?:'m| am) (?:a|an) (?:[\\p{L}-]+ ){0,2}(?:$_jobs)"
    r"(?: (?:in|at|for|from|with) .+)?$",
    caseSensitive: false,
    unicode: true,
  ),
  RegExp(
    r"^i(?:'m| am) (?:vegetarian|vegan|allergic to|left-handed)\b",
    caseSensitive: false,
  ),
  RegExp(
    "^(?!(?:This|That|It|Here|There|He|She|Who|What|Which)\\b)"
    "[\\p{Lu}][\\p{L}'-]*(?: [\\p{Lu}][\\p{L}'-]*)? is my "
    "(?:$_people)\\b(?!')",
    unicode: true,
  ),
  RegExp(r"^my (?:" + _people + r")(?:'s name)? is\s+\S", caseSensitive: false),
  RegExp(
    r"^my (?:birthday|time ?zone|company|team|job|role|first language|"
    r"native language|home ?town) is\s+\S",
    caseSensitive: false,
  ),
  RegExp(
    r"^(?:i prefer|i like|i'd like|i want) (?:my |your |the )?"
    r"(?:answers|replies|responses)\b",
    caseSensitive: false,
  ),
  RegExp(r"^i prefer\s+\S", caseSensitive: false),
  RegExp(
    r"^(?:keep|make) (?:your |the |my )?(?:answers|replies|responses)\s+\S",
    caseSensitive: false,
  ),
  RegExp(
    r"^(?:always|never) (?:answer|reply|respond|use|write|call me)\b",
    caseSensitive: false,
  ),
];

/// Every sentence of [text], with what ends it.
List<String> _sentences(String text) => [
  for (final sentence in text.split(RegExp(r'(?<=[.!?])\s+|\n+')))
    if (sentence.trim().isNotEmpty) sentence.trim(),
];

/// Curly quotes as straight ones and spaces as one, so a phone keyboard's
/// "I’m" reads as "I'm".
String _plain(String text) => text
    .replaceAll(RegExp('[\u2018\u2019]'), "'")
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// A memory as kept: its words without the full stop, starting with a
/// capital.
String _tidy(String text) {
  final words = _plain(text).replaceAll(RegExp(r'[\s.!?,;:]+$'), '');
  if (words.isEmpty) return words;
  return '${words[0].toUpperCase()}${words.substring(1)}';
}

const _common = {
  'the',
  'and',
  'for',
  'that',
  'this',
  'with',
  'you',
  'your',
  'are',
  'was',
  'what',
  'when',
  'how',
  'who',
  'why',
  'where',
  'which',
  'have',
  'has',
  'from',
  'about',
  'into',
  'its',
  'our',
  'out',
  'can',
  'could',
  'would',
  'should',
  'will',
  'did',
  'does',
  'not',
  'but',
  'all',
  'any',
  'some',
  'tell',
  'know',
  'remember',
  'forget',
  'said',
  'told',
  'please',
  'mine',
};

Set<String> _words(String text) => {
  for (final match in RegExp(
    r"[\p{L}\p{N}]+",
    unicode: true,
  ).allMatches(_plain(text).toLowerCase()))
    if (match[0]!.length >= 3 && !_common.contains(match[0]))
      match[0]!.endsWith('s') && match[0]!.length > 3
          ? match[0]!.substring(0, match[0]!.length - 1)
          : match[0]!,
};
