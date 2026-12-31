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

  /// Whether a later line multiplies or divides money by the amount, as
  /// `cost = $30 * guests` does `guests = 12`: a headcount beside money,
  /// which is not a total of its own.
  bool factor = false;

  /// False once a later line took the amount's place.
  bool live = true;

  /// The line that took the amount's place, once one has.
  int? retiredBy;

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
/// as much as `1200`. A line of money worked out from money the note named
/// takes that money's place, so `nightly * 7` under `nightly = 128 eur`
/// counts and `nightly` comes off the total. Any other line worked out from
/// a name the note gave a value, or from the total, adds nothing: what it is
/// built from is in the total already, so `x * 2` under `x = 4` leaves it
/// as it was. A line that multiplies or divides an amount it states by
/// plain numbers the note named, as `cost = $30 * guests` does, counts too:
/// those are counts, which a total of money leaves out.
class Contribution {
  /// The amount the line adds, or null where it adds none.
  final CalcValue? amount;

  /// The name the line gives its value.
  final String? defines;

  /// Whether the line takes the place of the amount an earlier line counted
  /// under [defines]: a line that gives it with `=`. An item in a list,
  /// `Coffee: 4`, never does, however often its word comes back (KAP-975).
  final bool replaces;

  /// The names of earlier amounts the line takes as its input, each with the
  /// part it plays there: their contributions come off the total.
  final Map<String, String> consumes;

  /// The names whose amounts the line's own name now stands for, because it
  /// restates them (`monthly = rent + utilities`) or builds on them.
  final List<String> stands;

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
    this.consumes = const {},
    this.stands = const [],
    this.operands = const [],
    this.skipped,
  });

  /// The contribution of a line that gave [value]: [node] is what the line
  /// says (null for a line worked out from words alone), [owner] the amounts
  /// an earlier line counted under a name, and [valueOf] the value the note
  /// gave a name, null where it gave it none. A line worked out from the
  /// total itself adds nothing, whatever it says.
  factory Contribution.of(
    Node? node,
    CalcValue value, {
    required bool readsAggregate,
    required List<CountedAmount> Function(String name) owner,
    required CalcValue? Function(String name) valueOf,
  }) {
    var expression = node;
    String? name;
    final item = node is AssignNode && node.item;
    while (expression is AssignNode) {
      name ??= expression.name;
      expression = expression.value;
    }
    final replaces =
        name != null &&
        !item &&
        expression != null &&
        !_names(expression).contains(name);
    final operands = value is QuantityValue && expression != null
        ? _products(expression)
        : const <String>[];

    Contribution claim({
      CalcValue? amount,
      String? skipped,
      Map<String, String> consumes = const {},
      List<String> stands = const [],
    }) => Contribution(
      amount: amount,
      defines: name,
      replaces: replaces,
      consumes: consumes,
      stands: stands,
      operands: operands,
      skipped: skipped,
    );

    if (readsAggregate) {
      return claim(skipped: "Not added: it's worked out from the total");
    }
    if (!_isAmount(value)) return claim();
    bool isVariable(String name) => valueOf(name) != null;
    final reads = <String>{
      if (expression != null)
        for (final read in _names(expression))
          if (isVariable(read)) read,
    }.toList();
    if (reads.isEmpty) return claim(amount: value);
    if (_isMoney(value)) {
      switch (expression) {
        case ConvertNode(value: final inner):
          return claim(
            skipped: _restates(inner),
            stands: [if (inner is IdentifierNode) inner.name],
          );
        case IdentifierNode():
          return claim(
            skipped: 'Not added again: restates ${expression.name}',
            stands: [expression.name],
          );
        case BinaryNode(op: '+' || '-'):
          return _additive(expression, value, owner, valueOf, claim);
        case BinaryNode(op: '*' || '/'):
          return claim(
            amount: value,
            consumes: _consumed(expression, owner, isVariable),
          );
        case _:
          return claim(amount: value);
      }
    }
    if (operands.isNotEmpty && reads.every((read) => _isPlain(valueOf(read)))) {
      return claim(amount: value);
    }
    return switch (expression) {
      IdentifierNode() || ConvertNode(value: IdentifierNode()) => claim(
        skipped: 'Not added again: restates ${reads.single}',
        stands: reads,
      ),
      _ => claim(
        skipped: "Not added: it's worked out from ${_list(reads)}",
        stands: [if (reads.contains(name)) ?name],
      ),
    };
  }

  static Contribution _additive(
    BinaryNode expression,
    CalcValue value,
    List<CountedAmount> Function(String name) owner,
    CalcValue? Function(String name) valueOf,
    Contribution Function({
      CalcValue? amount,
      String? skipped,
      Map<String, String> consumes,
      List<String> stands,
    })
    claim,
  ) {
    final terms = <(int, Node)>[];
    Node node = expression;
    while (node is BinaryNode && (node.op == '+' || node.op == '-')) {
      terms.add((node.op == '+' ? 1 : -1, node.right));
      node = node.left;
    }
    terms.add((1, node));

    var rest = value;
    final names = <String>[];
    try {
      for (final (sign, term) in terms.reversed) {
        final reference = switch (term) {
          ConvertNode(value: IdentifierNode()) =>
            (term.value as IdentifierNode).name,
          IdentifierNode() => term.name,
          _ => null,
        };
        final counted = reference == null
            ? const <CountedAmount>[]
            : owner(reference);
        if (counted.isEmpty) continue;
        var held = counted.first.amount;
        for (final entry in counted.skip(1)) {
          held = Arith.add(held, entry.amount);
        }
        // A discount is counted as what it takes off, so taking it away, as
        // `Subtotal - Discount` does, is what the total holds of it.
        final own = valueOf(reference!);
        final takesOff =
            own != null &&
            !_isNothing(own, own) &&
            _isNothing(Arith.add(held, own), own);
        rest = (sign > 0) != takesOff
            ? Arith.subtract(rest, held)
            : Arith.add(rest, held);
        names.add(reference);
      }
    } on CalcError {
      return claim(amount: value);
    }
    if (names.isEmpty) return claim(amount: value);
    if (_isNothing(rest, value)) {
      return claim(
        skipped: 'Not added again: restates ${names.join(' and ')}',
        stands: names,
      );
    }
    return claim(amount: rest, stands: names);
  }

  /// The earlier amounts a product or quotient takes as its input, and the
  /// part each plays: a rate (or a base, where the line only divides) with a
  /// unit, a count where a unitless amount goes with it, and a lone unitless
  /// amount is a base. A percentage factor is a share of the base, which
  /// stays; two amounts with units, or two unitless ones, are a new amount
  /// of their own.
  static Map<String, String> _consumed(
    BinaryNode expression,
    List<CountedAmount> Function(String name) owner,
    bool Function(String name) isVariable,
  ) {
    final references = <String, List<CountedAmount>>{};
    var multiplies = false;
    var usable = true;

    void walk(Node node, bool denominator) {
      switch (node) {
        case BinaryNode(op: '*'):
          multiplies = true;
          walk(node.left, denominator);
          walk(node.right, denominator);
        case BinaryNode(op: '/'):
          walk(node.left, denominator);
          walk(node.right, !denominator);
        case NumberNode():
          break;
        case IdentifierNode():
          final counted = owner(node.name);
          if (counted.isNotEmpty) {
            if (denominator || references.containsKey(node.name)) {
              usable = false;
            }
            references[node.name] = counted;
          } else if (isVariable(node.name)) {
            usable = false;
          }
        default:
          usable = false;
      }
    }

    walk(expression, false);
    if (!usable || references.isEmpty) return const {};
    final withUnit = [
      for (final entry in references.entries)
        if (entry.value.any((held) => held.amount is QuantityValue)) entry.key,
    ];
    if (withUnit.length > 1) return const {};
    if (withUnit.isEmpty && references.length > 1) return const {};
    if (withUnit.isEmpty) return {references.keys.single: 'base'};
    return {
      for (final name in references.keys)
        name: name == withUnit.single
            ? (multiplies ? 'rate' : 'base')
            : 'count',
    };
  }

  /// The names [node] reads.
  static List<String> namesIn(Node node) => _names(node);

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

  static String _restates(Node node) => switch (node) {
    IdentifierNode() => 'Not added again: restates ${node.name}',
    _ => 'Not added again: a conversion restates its amount',
  };

  static bool _isMoney(CalcValue value) =>
      value is QuantityValue && value.unit.isCurrency;

  static bool _isPlain(CalcValue? value) =>
      value is NumberValue || value is FormattedNumberValue;

  static bool _isAmount(CalcValue value) => switch (value) {
    NumberValue(:final value) => value.isFinite,
    FormattedNumberValue(:final value) => value.isFinite,
    QuantityValue(:final value) => value.isFinite,
    _ => false,
  };

  static bool _isNothing(CalcValue rest, CalcValue value) {
    final left = switch (rest) {
      QuantityValue(:final value) => value,
      NumberValue(:final value) => value,
      FormattedNumberValue(:final value) => value,
      _ => 1.0,
    };
    final whole = switch (value) {
      QuantityValue(:final value) => value,
      NumberValue(:final value) => value,
      FormattedNumberValue(:final value) => value,
      _ => 1.0,
    };
    return left.abs() <= 1e-9 * (whole.abs() > 1 ? whole.abs() : 1);
  }
}
