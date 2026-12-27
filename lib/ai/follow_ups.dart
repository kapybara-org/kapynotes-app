import '../ui/editor/markdown_syntax.dart' show markdownCodeBlocks;
import 'kapy_ai.dart';

/// A next step offered under the latest answer: what its button says, and
/// the question it asks.
typedef KapyFollowUp = ({String label, String question});

/// The next steps after [answer] that its shape earns, worked out on this
/// device, so they cost nothing and come whatever answered: a long answer
/// offers a shorter one, and a list offers its items as tasks, in the note
/// asked about when [note] holds that note's text, or else in a new note.
/// Items the note already holds don't count, so it never offers to add a
/// note's own lines to it again, and neither do lines of code. Nothing after
/// a short answer, a change, or an answer stopped or cut.
///
/// "Shorter" asks about the answer and never changes a note; only the tasks
/// ask for one, the way a person would.
List<KapyFollowUp> followUpsFor(KapyMessage answer, {String? note}) {
  if (answer.role != KapyRole.assistant ||
      answer.act != null ||
      answer.end != null) {
    return const [];
  }
  final text = answer.text.trim();
  if (text.isEmpty) return const [];
  final held = note == null
      ? const <String>{}
      : {for (final line in note.split('\n')) _bare(line)};
  final code = markdownCodeBlocks(text);
  var items = 0;
  var start = 0;
  for (final line in text.split('\n')) {
    final end = start + line.length;
    final inCode = code.any((block) => block.start < end && block.end > start);
    start = end + 1;
    if (inCode || !_item.hasMatch(line) || _task.hasMatch(line)) continue;
    if (!held.contains(_bare(line))) items++;
  }
  return [
    if (text.length >= _long)
      (label: 'Shorter', question: 'Say that in fewer words.'),
    if (items >= 2)
      note != null
          ? (
              label: 'Add as tasks',
              question: 'Add these to this note as tasks.',
            )
          : (
              label: 'Save as tasks',
              question: 'Put these in a new note as tasks.',
            ),
  ];
}

/// [line]'s words without its bullet, number or tick box, to match a list
/// item against a note's line whatever marks each.
String _bare(String line) =>
    line.replaceFirst(_marker, '').trim().toLowerCase();

/// Where an answer starts to read as long on a phone: about ten lines.
const int _long = 600;

final RegExp _item = RegExp(r'^\s*(?:[-*•]|\d{1,2}[.)])\s+\S');
final RegExp _task = RegExp(r'^\s*(?:[-*]\s+\[[ xX]\]|[☐☑])');
final RegExp _marker = RegExp(
  r'^\s*(?:(?:[-*•]|\d{1,2}[.)])\s+)?(?:\[[ xX]\]\s*|[☐☑]\s*)?',
);
