import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../core/theme.dart';
import '../../data/folders.dart';
import '../../data/note.dart';
import '../editor/editor_context_menu.dart' show kapyTextFieldMenu;
import 'kapy_ai_parts.dart';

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
    required this.dayOf,
    this.onScreen,
    this.open = const [],
    this.recent = const [],
    this.folders = const [],
    this.notesInFolder,
  });

  final List<Note> notes;
  final DateTime today;
  final List<Note> Function(DateTime day) notesOnDay;

  /// The day a note is on, as the list shows it.
  final DateTime Function(Note note) dayOf;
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
/// the notes whose title has it, then days and folders it names, then notes
/// whose words have it.
List<KapyMentionOffer> kapyMentionOffers(
  String query,
  KapyMentionPlace place, {
  Set<KapyMention> taken = const {},
  int max = kapyMentionRowsMax,
}) {
  final byId = {for (final note in place.notes) note.id: note};
  final wanted = query.trim().toLowerCase();
  final out = <KapyMentionOffer>[];
  bool add(KapyMention mention, String detail) {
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
      : _dayName(place.dayOf(byId[id]!), place.today);
  final near = [
    ?place.onScreen,
    ...place.open,
    ...place.recent,
  ].where(byId.containsKey).toList();

  final days = _days(wanted, place.today);
  if (wanted.isEmpty) {
    for (final id in near) {
      if (!add(noteMention(byId[id]!), placeOf(id))) return out;
    }
    for (final day in days) {
      if (!add(_dayMention(day, place), _count(place.notesOnDay(day)))) {
        return out;
      }
    }
    for (final note in place.notes) {
      if (!add(noteMention(note), _dayName(place.dayOf(note), place.today))) {
        return out;
      }
    }
    return out;
  }

  int rank(Note note) {
    final title = _title(note).toLowerCase();
    final at = near.indexOf(note.id);
    final close = at < 0 ? 0 : 50 - at;
    if (title.startsWith(wanted)) return 300 + close;
    if (title.split(RegExp(r'\s+')).any((w) => w.startsWith(wanted))) {
      return 200 + close;
    }
    if (title.contains(wanted)) return 150 + close;
    return 0;
  }

  final titled =
      [
        for (final note in place.notes)
          if (rank(note) > 0) note,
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
  if (inFolder != null) {
    for (final folder in place.folders) {
      if (!folder.name.toLowerCase().contains(wanted)) continue;
      final notes = inFolder(folder.id);
      final mention = KapyMention(
        kind: KapyMentionKind.folder,
        id: folder.id,
        label: folder.name,
        noteIds: [for (final note in notes.take(KapyMention.notesMax)) note.id],
      );
      if (!add(mention, 'Folder · ${_count(notes)}')) return out;
    }
  }
  for (final note in place.notes) {
    if (rank(note) > 0) continue;
    if (!note.searchText.toLowerCase().contains(wanted)) continue;
    if (!add(noteMention(note), placeOf(note.id))) return out;
  }
  return out;
}

String _title(Note note) {
  final title = note.title.trim();
  return title.isEmpty ? 'Untitled' : title;
}

KapyMention _dayMention(DateTime day, KapyMentionPlace place) => KapyMention(
  kind: KapyMentionKind.day,
  id: '${day.year}-${_two(day.month)}-${_two(day.day)}',
  label: _dayName(day, place.today),
  noteIds: [
    for (final note in place.notesOnDay(day).take(KapyMention.notesMax))
      note.id,
  ],
);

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
          empty ?? 'No notes, days or folders match',
          style: kapyText(12.5, 18, palette.textTertiary),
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
                        style: kapyText(13, 18, palette.textPrimary),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      offer.detail,
                      style: kapyText(11.5, 16, palette.textTertiary),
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
  KapyMentionSource source,
) => showModalBottomSheet<KapyMention>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (context) => _MentionSheet(source: source),
);

class _MentionSheet extends StatefulWidget {
  const _MentionSheet({required this.source});

  final KapyMentionSource source;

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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Add to your question',
            style: kapyText(
              15,
              20,
              palette.textPrimary,
              weight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('kapy-ai-mention-search'),
            contextMenuBuilder: kapyTextFieldMenu,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'A note, a day or a folder',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 8),
          KapyMentionList(
            offers: widget.source(_query),
            highlighted: -1,
            onPick: (mention) => Navigator.of(context).pop(mention),
          ),
        ],
      ),
    );
  }
}
