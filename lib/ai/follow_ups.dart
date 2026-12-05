import 'kapy_ai.dart';

/// A next step offered under the latest answer: what its button says, and
/// the question it asks.
typedef KapyFollowUp = ({String label, String question});

/// Up to two next steps after [answer], worked out on this device from the
/// answer's shape, so they cost nothing and come whatever answered: a long
/// answer offers a shorter one, a list offers its items as tasks, in the
/// note asked about when [aboutNote] or else in a new note, and a short
/// answer offers more. None after a change, or an answer stopped or cut.
///
/// "Shorter" and "Tell me more" ask about the answer and never change a
/// note; only the tasks ask for one, the way a person would.
List<KapyFollowUp> followUpsFor(KapyMessage answer, {required bool aboutNote}) {
  if (answer.role != KapyRole.assistant ||
      answer.act != null ||
      answer.end != null) {
    return const [];
  }
  final text = answer.text.trim();
  if (text.isEmpty) return const [];
  final long = text.length >= _long;
  final items = text
      .split('\n')
      .where((line) => _item.hasMatch(line) && !_task.hasMatch(line))
      .length;
  return [
    if (long) (label: 'Shorter', question: 'Say that in fewer words.'),
    if (items >= 2)
      aboutNote
          ? (
              label: 'Add as tasks',
              question: 'Add these to this note as tasks.',
            )
          : (
              label: 'Save as tasks',
              question: 'Put these in a new note as tasks.',
            )
    else if (!long)
      (label: 'Tell me more', question: 'Tell me more.'),
  ];
}

/// Where an answer starts to read as long on a phone: about ten lines.
const int _long = 600;

final RegExp _item = RegExp(r'^\s*(?:[-*•]|\d{1,2}[.)])\s+\S');
final RegExp _task = RegExp(r'^\s*(?:[-*]\s+\[[ xX]\]|[☐☑])');
