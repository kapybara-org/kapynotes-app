import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../core/popup_keyboard.dart';
import '../../core/theme.dart';
import '../../data/folders.dart';
import '../../data/note.dart';
import 'kapy_ai_chats.dart' show KapyAiSearchField;
import 'kapy_ai_parts.dart';
import 'kapy_call_inset.dart';

/// One row @ and Add offer: what it picks, and the quiet line beside it.
typedef KapyMentionOffer = ({KapyMention mention, String detail});

/// What @ and Add offer for [query], best first.
typedef KapyMentionSource = List<KapyMentionOffer> Function(String query);

/// Where the person is, for what @ offers first: the note on screen, the
/// notes open in tabs, the ones opened lately, every note Kapy AI may read
/// (their own and those shared with them), the folders, and each day's
/// notes.
class KapyMentionPlace {
  const KapyMentionPlace({
    required this.notes,
    required this.today,
    required this.notesOnDay,
    this.onScreen,
    this.open = const [],
    this.recent = const [],
    this.folders = const [],
    this.notesInFolder,
  });

  final List<Note> notes;
  final DateTime today;
  final List<Note> Function(DateTime day) notesOnDay;

  final String? onScreen;
  final List<String> open;
  final List<String> recent;
  final List<Folder> folders;
  final List<Note> Function(String folderId)? notesInFolder;
}

/// The most rows @ shows at once.
const int kapyMentionRowsMax = 6;

/// What @ offers for [query]: with nothing typed, the note on screen, the
/// open tabs and the recent notes, then Today and Yesterday; as it is typed,
/// the notes whose title has it (from its start first, then from a word, then
/// anywhere), then days and folders it names, then notes whose words have it.
List<KapyMentionOffer> kapyMentionOffers(
  String query,
  KapyMentionPlace place, {
  Set<KapyMention> taken = const {},
  int max = kapyMentionRowsMax,
  KapyMentionKind? kind,
}) {
  final byId = {for (final note in place.notes) note.id: note};
  final wanted = query.trim().toLowerCase();
  final out = <KapyMentionOffer>[];
  bool add(KapyMention mention, String detail) {
    if (kind != null && kind != mention.kind) return true;
    if (taken.contains(mention) || out.any((o) => o.mention == mention)) {
      return out.length < max;
    }
    out.add((mention: mention, detail: detail));
    return out.length < max;
  }

  KapyMention noteMention(Note note) =>
      KapyMention(kind: KapyMentionKind.note, id: note.id, label: _title(note));
  String placeOf(String id) => id == place.onScreen
      ? 'On screen'
      : place.open.contains(id)
      ? 'Open'
      : place.recent.contains(id)
      ? 'Recent'
      : kapyDay(byId[id]!.updatedAt, place.today);
  final near = [
    ?place.onScreen,
    ...place.open,
    ...place.recent,
  ].where(byId.containsKey).toList();

  final days = _days(wanted, place.today);
  if (wanted.isEmpty && kind != KapyMentionKind.folder) {
    for (final id in near) {
      if (!add(noteMention(byId[id]!), placeOf(id))) return out;
    }
    for (final day in days) {
      if (!add(_dayMention(day, place), _count(place.notesOnDay(day)))) {
        return out;
      }
    }
    for (final note in place.notes) {
      if (!add(noteMention(note), kapyDay(note.updatedAt, place.today))) {
        return out;
      }
    }
    return out;
  }

  int rank(Note note) {
    final fit = _fit(_title(note), wanted);
    if (fit == 0) return 0;
    final at = near.indexOf(note.id);
    return fit + (at < 0 ? 0 : 50 - at);
  }

  final titled =
      [
        for (final note in place.notes)
          if ((kind == null || kind == KapyMentionKind.note) && rank(note) > 0)
            note,
      ]..sort((a, b) {
        final by = rank(b).compareTo(rank(a));
        return by != 0 ? by : b.updatedAt.compareTo(a.updatedAt);
      });
  for (final note in titled.take(max - 1)) {
    if (!add(noteMention(note), placeOf(note.id))) return out;
  }
  for (final day in days) {
    if (!add(_dayMention(day, place), _count(place.notesOnDay(day)))) {
      return out;
    }
  }
  final inFolder = place.notesInFolder;
  if (inFolder != null && (kind == null || kind == KapyMentionKind.folder)) {
    final notebook = wanted.isEmpty || namesNotebooks(wanted) ? 100 : 0;
    int fit(Folder folder) {
      final byName = _fit(folder.name, wanted);
      return byName > notebook ? byName : notebook;
    }

    final named =
        [
          for (final (i, folder) in place.folders.indexed)
            if (fit(folder) > 0) (i, folder),
        ]..sort((a, b) {
          final by = fit(b.$2).compareTo(fit(a.$2));
          return by != 0 ? by : a.$1.compareTo(b.$1);
        });
    for (final (_, folder) in named) {
      final notes = inFolder(folder.id);
      final mention = KapyMention(
        kind: KapyMentionKind.folder,
        id: folder.id,
        label: folder.name,
        noteIds: [for (final note in notes.take(KapyMention.notesMax)) note.id],
        beyond: notes.length - KapyMention.notesMax,
      );
      if (!add(mention, 'Notebook · ${_count(notes)}')) return out;
    }
  }
  if (kind != null && kind != KapyMentionKind.note) return out;
  for (final note in place.notes) {
    if (rank(note) > 0) continue;
    if (!note.searchText.toLowerCase().contains(wanted)) continue;
    if (!add(noteMention(note), placeOf(note.id))) return out;
  }
  return out;
}

/// How well [text] fits what was typed, ignoring case: 300 from its start,
/// 200 from the start of a later word, 150 from the middle of a word, or 0.
int _fit(String text, String wanted) {
  final lower = text.toLowerCase();
  if (lower.startsWith(wanted)) return 300;
  if (lower.split(RegExp(r'\s+')).any((word) => word.startsWith(wanted))) {
    return 200;
  }
  return lower.contains(wanted) ? 150 : 0;
}

/// [note] as the rest of the app names it: its [Note.name], so an untitled
/// note is offered by its first line of words, not "New Note" (KAP-902).
String _title(Note note) {
  final title = note.name.trim();
  return title.isEmpty ? 'Untitled' : title;
}

KapyMention _dayMention(DateTime day, KapyMentionPlace place) {
  final notes = place.notesOnDay(day);
  return KapyMention(
    kind: KapyMentionKind.day,
    id: '${day.year}-${_two(day.month)}-${_two(day.day)}',
    label: _dayName(day, place.today),
    noteIds: [for (final note in notes.take(KapyMention.notesMax)) note.id],
    beyond: notes.length - KapyMention.notesMax,
  );
}

String _count(List<Note> notes) =>
    notes.length == 1 ? '1 note' : '${notes.length} notes';

const _months = [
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
const _weekdays = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];

DateTime _date(DateTime at) => DateTime(at.year, at.month, at.day);

String _dayName(DateTime day, DateTime today) {
  final t = _date(today);
  if (day == t) return 'Today';
  if (day == t.subtract(const Duration(days: 1))) return 'Yesterday';
  return '${day.day} ${_months[day.month - 1]}'
      '${day.year == t.year ? '' : ' ${day.year}'}';
}

String _two(int n) => n.toString().padLeft(2, '0');

/// The days [wanted] names: Today and Yesterday, a weekday (the last one),
/// or a date such as "3 Dec", "Dec 3" or "2026-12-03". With nothing typed,
/// Today and Yesterday.
List<DateTime> _days(String wanted, DateTime now) {
  final today = _date(now);
  final yesterday = today.subtract(const Duration(days: 1));
  if (wanted.isEmpty) return [today, yesterday];
  final found = <DateTime>[];
  if ('today'.startsWith(wanted)) found.add(today);
  if ('yesterday'.startsWith(wanted)) found.add(yesterday);
  if (wanted.length >= 3) {
    for (final (i, name) in _weekdays.indexed) {
      if (!name.startsWith(wanted)) continue;
      var back = (today.weekday - (i + 1)) % 7;
      if (back == 0) back = 7;
      found.add(today.subtract(Duration(days: back)));
    }
  }
  final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(wanted);
  if (iso != null) {
    found.add(
      DateTime(int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3]!)),
    );
  }
  final words = RegExp(
    r'^(?:(\d{1,2})\s+([a-z]{3,})|([a-z]{3,})\s+(\d{1,2}))$',
  ).firstMatch(wanted);
  if (words != null) {
    final day = int.parse(words[1] ?? words[4]!);
    final month = _months.indexWhere(
      (m) => (words[2] ?? words[3]!).startsWith(m.toLowerCase()),
    );
    if (month >= 0 && day >= 1 && day <= 31) {
      var date = DateTime(today.year, month + 1, day);
      if (date.isAfter(today)) date = DateTime(today.year - 1, month + 1, day);
      found.add(date);
    }
  }
  return found;
}

/// A mention's icon: a note, a day, a folder.
KapyIconData kapyMentionIcon(KapyMentionKind kind) => switch (kind) {
  KapyMentionKind.note => KapyIcons.noteOutlined,
  KapyMentionKind.day => KapyIcons.calendarOutlined,
  KapyMentionKind.folder => KapyIcons.folderOutlined,
};

/// The rows @ shows above the composer, the highlighted one marked: a
/// click or a tap picks one.
class KapyMentionList extends StatelessWidget {
  const KapyMentionList({
    super.key,
    required this.offers,
    required this.highlighted,
    required this.onPick,
    this.empty,
  });

  /// What it says with nothing to offer, in place of "No … match".
  final String? empty;
  final List<KapyMentionOffer> offers;
  final int highlighted;
  final ValueChanged<KapyMention> onPick;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (offers.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Text(
          empty ?? 'No notes, days or notebooks match',
          style: TextRole.meta.inColor(palette.textTertiary, line: 18),
        ),
      );
    }
    return Column(
      key: const ValueKey('kapy-ai-mentions'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, offer) in offers.indexed)
          Material(
            color: i == highlighted ? palette.hover : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadii.control),
            child: InkWell(
              key: ValueKey('kapy-ai-mention-$i'),
              borderRadius: BorderRadius.circular(AppRadii.control),
              onTap: () => onPick(offer.mention),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    KapyIcon(
                      kapyMentionIcon(offer.mention.kind),
                      size: 14,
                      color: palette.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        offer.mention.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextRole.body.inColor(
                          palette.textPrimary,
                          touch: false,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      offer.detail,
                      style: TextRole.meta.inColor(palette.textTertiary),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// A phone's Add: a sheet with a search field over the same rows.
Future<KapyMention?> showKapyMentionSheet(
  BuildContext context,
  KapyMentionSource source, {
  required KapyMentionKind kind,
}) => showModalBottomSheet<KapyMention>(
  context: context,
  routeSettings: const TypingPopupSettings(),
  useSafeArea: (KapyCallInset.of(context)?.extra ?? 0) > 0,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (context) => _MentionSheet(source: source, kind: kind),
);

class _MentionSheet extends StatefulWidget {
  const _MentionSheet({required this.source, required this.kind});

  final KapyMentionSource source;
  final KapyMentionKind kind;

  @override
  State<_MentionSheet> createState() => _MentionSheetState();
}

class _MentionSheetState extends State<_MentionSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Add to your question',
              style: TextRole.title.inColor(palette.textPrimary, touch: false),
            ),
            const SizedBox(height: 10),
            KapyAiSearchField(
              fieldKey: const ValueKey('kapy-ai-mention-search'),
              hint: switch (widget.kind) {
                KapyMentionKind.note => 'Find a note',
                KapyMentionKind.day => 'A day or date',
                KapyMentionKind.folder => 'Find a notebook',
              },
              autofocus: true,
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: 8),
            KapyMentionList(
              offers: widget.source(_query),
              empty: switch (widget.kind) {
                KapyMentionKind.note => 'No notes match',
                KapyMentionKind.day => 'No days match',
                KapyMentionKind.folder => 'No notebooks match',
              },
              highlighted: -1,
              onPick: (mention) => Navigator.of(context).pop(mention),
            ),
          ],
        ),
      ),
    );
  }
}

/// What the next question reads, a note picked with @ or "17–23 Nov", and
/// its ✕.
class KapyScopeChip extends StatelessWidget {
  const KapyScopeChip({
    required super.key,
    required this.removeKey,
    required this.icon,
    required this.label,
    required this.onRemove,
    this.removeTip = 'Search all notes',
  });

  final String removeTip;
  final Key removeKey;
  final KapyIconData icon;
  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      height: 24,
      padding: const EdgeInsets.only(left: 7, right: 3),
      decoration: BoxDecoration(
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      child: InkLayer(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            KapyIcon(icon, size: 13, color: palette.textSecondary),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextRole.secondary.inColor(
                  palette.textSubheading,
                  touch: false,
                ),
              ),
            ),
            const SizedBox(width: 3),
            Tooltip(
              message: removeTip,
              child: InkWell(
                key: removeKey,
                borderRadius: BorderRadius.circular(AppRadii.small),
                onTap: onRemove,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: KapyIcon(
                    KapyIcons.closeRounded,
                    size: 12,
                    color: palette.textTertiary,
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
