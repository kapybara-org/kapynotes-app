import 'ast.dart';
import 'value.dart';

/// What a note's total says about one line it left out, or could not join.
class CountNote {
  CountNote(String text, {this.mark = false, this.into})
    : _build = (() => text);

  /// A note whose text is worked out only when it is first read.
  CountNote.lazy(this._build, {this.mark = false}) : into = null;

  /// The unit of the total the line could not be added to, as `mm`.
  final String? into;

  final String Function() _build;

  late final String text = _build();

  /// Whether the line is one the writer might have expected in the total, as
  /// against one the total leaves out by its own rule. A mark shows on the
  /// line's chip; the rest only on hover.
  final bool mark;
}

/// One amount a line added to the note's total.
class CountedAmount {
  final int line;
  final CalcValue amount;
  final String? name;

  /// Whether the amount is a count of things the line names, as `7 nights`
  /// is, or a number a later line multiplies or divides an amount with a
  /// unit by, as `people = 4` is under `share = $120 / people`: a plain
  /// number that a total in money leaves out.
  bool counts;

  /// False once a later line gave its name another value.
  bool live = true;

  /// False when the amount is of another kind than the total.
  bool joined = true;

  /// Why the amount is no longer in the total, once it is not.
  CountNote? note;

  CountedAmount(this.line, this.amount, this.name, {this.counts = false});
}

/// What one line adds to the note's total, worked out from what the line
/// says and not from what the note held when it was first read, so that a
/// line read again in a later pass counts the same as one read afresh.
///
/// A line that states its amount counts, `rent = 1200` and `hotel = 7 * 128`
/// as much as `1200`. A line worked out from a name the note gave a value,
/// or from the total, adds nothing: what it is built from is in the total
/// already, so `x * 2` under `x = 4` and `rent in eur` under `rent = 1200`
/// leave it as it was. The one exception is a line that multiplies or
/// divides an amount it states by plain numbers the note named, as
/// `cost = $30 * guests` does: those are counts, which a total of money
/// leaves out, so the amount is in no other line, and the line counts.
class Contribution {
  /// The amount the line adds, or null where it adds none.
  final CalcValue? amount;

  /// The name the line gives its value.
  final String? defines;

  /// Whether the line takes the place of the amount an earlier line counted
  /// under [defines].
  final bool replaces;

  /// The names the line multiplies or divides an amount with a unit by: a
  /// plain amount among them is a count or a share, not money of its own.
  final List<String> operands;

  /// What the total says of a line that adds nothing the writer might have
  /// expected it to.
  final String? skipped;

  const Contribution({
    this.amount,
    this.defines,
    this.replaces = false,
    this.operands = const [],
    this.skipped,
  });

  /// The contribution of a line that gave [value]: [node] is what the line
  /// says (null for a line worked out from words alone), and [valueOf] the
  /// value the note gave a name, null where it gave it none. A line worked
  /// out from the total itself adds nothing, whatever it says.
  factory Contribution.of(
    Node? node,
    CalcValue value, {
    required bool readsAggregate,
    required CalcValue? Function(String name) valueOf,
  }) {
    var expression = node;
    String? name;
    while (expression is AssignNode) {
      name ??= expression.name;
      expression = expression.value;
    }
    final replaces =
        name != null &&
        expression != null &&
        !_names(expression).contains(name);
    final operands = value is QuantityValue && expression != null
        ? _products(expression)
        : const <String>[];

    Contribution claim({CalcValue? amount, String? skipped}) => Contribution(
      amount: amount,
      defines: name,
      replaces: replaces,
      operands: operands,
      skipped: skipped,
    );

    if (readsAggregate) {
      return claim(skipped: "Not added: it's worked out from the total");
    }
    if (!_isAmount(value)) return claim();
    final reads = <String>{
      if (expression != null)
        for (final read in _names(expression))
          if (valueOf(read) != null) read,
    }.toList();
    if (reads.isEmpty ||
        (operands.isNotEmpty &&
            reads.every((read) => _isPlain(valueOf(read))))) {
      return claim(amount: value);
    }
    return claim(
      skipped: switch (expression) {
        IdentifierNode() || ConvertNode(value: IdentifierNode()) =>
          'Not added again: restates ${reads.single}',
        _ => "Not added: it's worked out from ${_list(reads)}",
      },
    );
  }

  /// The names [node] reads.
  static List<String> _names(Node node) => switch (node) {
    NumberNode() => const [],
    IdentifierNode() => [node.name],
    QuantityNode() => _names(node.magnitude),
    PercentNode() => _names(node.operand),
    UnaryNode() => _names(node.operand),
    BinaryNode() => [..._names(node.left), ..._names(node.right)],
    CallNode() => [for (final arg in node.args) ..._names(arg)],
    AssignNode() => _names(node.value),
    ConvertNode() => _names(node.value),
    FormatNode() => _names(node.value),
    AsPercentOfNode() => [..._names(node.part), ..._names(node.whole)],
    SolvePercentNode() => [..._names(node.rate), ..._names(node.result)],
  };

  /// The names [node] multiplies or divides by, in a product or in each
  /// product of a sum: `guests` and `kids` in `$30 * guests + $10 * kids`.
  static List<String> _products(Node node) => switch (node) {
    BinaryNode(op: '+' || '-') => [
      ..._products(node.left),
      ..._products(node.right),
    ],
    BinaryNode(op: '*' || '/') => _names(node),
    _ => const [],
  };

  /// [names] as a reader says them: `rent`, `rent and food`, `rent, food
  /// and tax`.
  static String _list(List<String> names) => names.length == 1
      ? names.single
      : '${names.take(names.length - 1).join(', ')} and ${names.last}';

  static bool _isPlain(CalcValue? value) =>
      value is NumberValue || value is FormattedNumberValue;

  static bool _isAmount(CalcValue value) => switch (value) {
    NumberValue(:final value) => value.isFinite,
    FormattedNumberValue(:final value) => value.isFinite,
    QuantityValue(:final value) => value.isFinite,
    _ => false,
  };
}
