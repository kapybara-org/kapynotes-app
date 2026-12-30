import 'dart:math' as math;

import '../data/time_zones.dart';
import 'ast.dart';
import 'contribution.dart';
import 'notation.dart';
import 'parser.dart';
import 'unit.dart';
import 'unit_registry.dart';
import 'value.dart';

/// Mutable state shared by every line of a note, top to bottom.
///
/// Lines reach it only through the members below, so that while a line is
/// traced, from [beginTrace] to [endTrace], the scope can write down what the
/// line read and what it changed. [reuse] then tells whether the same text
/// would do exactly the same again in another scope, and if so does it.
class CalcScope {
  CalcScope({this.plainCurrency, this.rupees});

  /// The currency a plain number is in, where one is known: a total that
  /// mixes currencies, or plain numbers with money, is shown in it, the rest
  /// converted, and `500 in usd` converts 500 of it. A total all in one
  /// currency stays in that one.
  final Unit? plainCurrency;

  /// Rupees, which a plain amount written in lakh or crore is in, as
  /// `1.5 crore` and `flat 45 lakh` are, whatever else the note holds: the
  /// engine gives such a line, and the name it sets, rupees.
  final Unit? rupees;

  final Map<String, CalcValue> _variables = {};
  CalcValue? _prev;

  /// The line [_prev] is from.
  int? _prevLine;

  /// Every amount some line has added to the note's total, in line order.
  final List<CountedAmount> _entries = [];

  /// The entry that last defined each name an amount was counted under.
  final Map<String, List<CountedAmount>> _owners = {};

  /// What the total says about the lines that added nothing, by line.
  final Map<int, CountNote> _skipped = {};

  /// The total is in the unit of the first amount that has one, and holds
  /// the amounts of that kind. Bare numbers add up apart from them and are
  /// the total while no amount has a unit. A total in money also takes in
  /// the bare numbers that are not counts of something, which [_plainSum]
  /// holds: `rent: 1200` under `5 lakh INR` is 1,200 INR.
  CalcValue? _unitSum;
  int _unitCount = 0;
  CalcValue? _bareSum;
  int _bareCount = 0;
  CalcValue? _plainSum;
  int _plainCount = 0;

  /// How many live amounts the total could not join.
  int _unjoined = 0;

  /// The currencies of the amounts in [_unitSum], by symbol.
  final Set<String> _currencies = {};

  /// Whether an amount has come off the total since it was last added up.
  bool _stale = false;

  /// Names a colon gave a stated amount, as `rent: 1200` does. They work as
  /// variables, and stay free to label a later line, as in `rent 1200`.
  final Set<String> _labels = {};

  /// The defined names, sorted and joined, so that scopes defining the same
  /// names hold equal strings. Null once a name comes or goes, until asked
  /// for again.
  String? _names = '';

  ScopeTrace? _trace;

  /// The value the note gave [name], or null if it gave it none.
  CalcValue? operator [](String name) {
    final value = _variables[name];
    _trace?._sawValue(name, value);
    return value;
  }

  /// Whether the note has given [name] a value.
  bool defines(String name) {
    final defined = _variables.containsKey(name);
    _trace?._sawDefined(name, defined);
    return defined;
  }

  void operator []=(String name, CalcValue value) {
    if (!_variables.containsKey(name)) _names = null;
    _variables[name] = value;
    _trace?._wrote[name] = value;
    _setLabel(name, false);
  }

  /// Takes back the value the note gave [name], if it gave it one.
  void remove(String name) {
    if (_variables.remove(name) != null) _names = null;
    _trace?._wrote[name] = null;
    _setLabel(name, false);
  }

  /// Whether [name] got its value from a colon before a stated amount, which
  /// leaves it free to label a later line.
  bool labels(String name) {
    final labelled = _labels.contains(name);
    _trace?._sawLabel(name, labelled);
    return labelled;
  }

  /// Marks [name], which the line just gave a value, as a label's word.
  void markLabel(String name) => _setLabel(name, true);

  void _setLabel(String name, bool labelled) {
    if (labelled) {
      _labels.add(name);
    } else {
      _labels.remove(name);
    }
    _trace?._wroteLabels[name] = labelled;
  }

  CalcValue? get prev {
    _trace
      ?.._readsPrev = true
      .._prevSeen = _prev;
    return _prev;
  }

  /// The tax the lines so far have added, as `VAT 20%` and `+ 9% CGST` do,
  /// which no later tax is worked out on.
  CalcValue? get taxed {
    _trace
      ?.._readsTaxed = true
      .._taxedSeen = _taxed;
    return _taxed;
  }

  CalcValue? _taxed;

  /// What the lines of the tax [name] so far were worked out on, which no
  /// later line of it counts again.
  CalcValue? taken(String name) {
    final taken = _taken[name];
    _trace?._takenSeen.putIfAbsent(name, () => taken);
    return taken;
  }

  final Map<String, CalcValue> _taken = {};

  /// Adds [amount] of the tax [name], worked out on [base], to the tax so
  /// far.
  void addTax(String name, CalcValue amount, CalcValue base) {
    _taxed = _taxed == null ? amount : Arith.add(_taxed!, amount);
    _taken[name] = switch (_taken[name]) {
      final taken? => Arith.add(taken, base),
      null => base,
    };
  }

  /// The note's total so far: what `total` and `sum` read.
  CalcValue? get runningSum {
    final sum = _total;
    _trace
      ?.._readsSum = true
      .._sumSeen = sum;
    return sum;
  }

  CalcValue? get average {
    final sum = runningSum;
    final count = _totalCount;
    _trace
      ?.._readsCount = true
      .._countSeen = count;
    if (sum == null || count == 0) return null;
    return Arith.scale(sum, 1 / count);
  }

  CalcValue? get _total {
    if (_stale) _addUp();
    final sum = _unitSum;
    if (sum == null) return _bareSum;
    if (!_inMoney) return sum;
    // All in one currency, the total stays in it. Mixed, or with plain
    // numbers beside it, it is in the default currency, which the plain
    // numbers are in.
    final home = plainCurrency;
    final mixed = _plainSum != null || _currencies.length > 1;
    var money = home == null || !mixed ? sum : Arith.convert(sum, home);
    if (_plainSum case final plain?) money = Arith.add(money, plain);
    return money;
  }

  int get _totalCount {
    if (_stale) _addUp();
    if (_unitSum == null) return _bareCount;
    return _inMoney ? _unitCount + _plainCount : _unitCount;
  }

  bool get _inMoney => switch (_unitSum) {
    QuantityValue(:final unit) => unit.isCurrency,
    _ => false,
  };

  /// Whether [entry], live and joined, is in a total of [total]'s kind.
  static bool _adds(CountedAmount entry, CalcValue? total) => switch (total) {
    QuantityValue(:final unit) =>
      entry.amount is QuantityValue || (unit.isCurrency && !entry.counts),
    _ => entry.amount is! QuantityValue,
  };

  /// Whether the total left out an amount it could not join, as `5 kg` in a
  /// total in euros is.
  bool get leavesOut {
    if (_stale) _addUp();
    return _unjoined > 0;
  }

  /// Whether the line being traced read `prev`, `sum`, `total` or `avg`:
  /// whether it is worked out from the total itself.
  bool get tracedReadsAggregate {
    final trace = _trace!;
    return trace._readsPrev || trace._readsSum || trace._readsCount;
  }

  /// The amounts an earlier line is still counting under [name]: the ones it
  /// gave it, and the ones the name was built on, as `rent + utilities` is.
  List<CountedAmount> liveOwner(String name) => [
    for (final entry in _owners[name] ?? const <CountedAmount>[])
      if (entry.live) entry,
  ];

  /// Folds line [line], which gave [value], into the total as [claim] says.
  /// A line that adds nothing still updates `prev`; one that redefines a
  /// name, or takes earlier amounts as its input, takes their place in the
  /// total, and a name stands for every amount it was built from.
  void record(
    int line,
    CalcValue value,
    Contribution claim, {
    bool counts = false,
  }) {
    _prev = value;
    _prevLine = line;
    if (claim.skipped case final reason?) _skipped[line] = CountNote(reason);
    final name = claim.defines;
    final standsFor = <CountedAmount>{
      for (final stands in claim.stands) ...liveOwner(stands),
    };
    claim.consumes.forEach((consumed, role) {
      final entries = liveOwner(consumed);
      final part = entries.length > 1 ? 'base' : role;
      for (final entry in entries) {
        _retire(
          entry,
          line,
          'used as a $part by ${name ?? 'line ${line + 1}'}',
        );
      }
    });
    if (name != null && claim.replaces) {
      for (final entry in liveOwner(name)) {
        _retire(entry, line, '$name is set again below');
      }
    }
    for (final operand in claim.operands) {
      for (final entry in liveOwner(operand)) {
        if (entry.amount is QuantityValue) continue;
        entry.factor = true;
        if (entry.counts) continue;
        entry.counts = true;
        _stale = true;
      }
    }
    final amount = claim.amount;
    final entry = amount == null
        ? null
        : CountedAmount(line, amount, name, counts: counts);
    if (entry != null) {
      _entries.add(entry);
      if (!_stale) _join(entry);
    }
    if (name == null) return;
    final holds = [
      for (final held in standsFor)
        if (held.live) held,
      ?entry,
    ];
    if (holds.isEmpty) {
      _owners.remove(name);
    } else {
      _owners[name] = holds;
    }
  }

  /// Takes out of the total what line [line] carries on, so that its own
  /// amount stands in their place: the line above, as `+ 12` carries on
  /// `100`, or with [all] every amount so far, as `+ 20% VAT` carries on
  /// the whole quote.
  /// Returns the lines it took out.
  Set<int> carryOn(int line, {required bool all}) {
    final carried = <int>{};
    // Amounts are in line order, so the line above's are at the end.
    for (var i = _entries.length - 1; i >= 0; i--) {
      final entry = _entries[i];
      if (!all && entry.line != _prevLine) {
        if (entry.line < (_prevLine ?? 0)) break;
        continue;
      }
      if (!entry.live) continue;
      _retire(entry, line, 'used as a base by line ${line + 1}');
      carried.add(entry.line);
    }
    return carried;
  }

  /// Whether the total holds nothing but headcounts that money was
  /// multiplied or divided by, as `guests = 12` is under `cost = $30 *
  /// guests`: they say how many people, not an amount, so the note's own
  /// total shows none. Counts of things, as `12 mangoes`, add up as usual.
  bool get countsOnly {
    if (_total == null || _unitSum != null) return false;
    return _entries.every(
      (entry) => !entry.live || !entry.joined || entry.factor,
    );
  }

  /// Whether the total so far is an amount of money.
  bool get totalsMoney => _total is QuantityValue && _inMoney;

  /// Takes the amounts of [lines] out of the total, as though those lines
  /// had added nothing.
  void drop(Set<int> lines) {
    if (lines.isEmpty) return;
    _entries.removeWhere((entry) => lines.contains(entry.line));
    _skipped.removeWhere((line, _) => lines.contains(line));
    _stale = true;
  }

  void _retire(CountedAmount entry, int line, String reason) {
    entry
      ..live = false
      ..retiredBy = line;
    entry.note = CountNote('Not in the total: $reason');
    _stale = true;
  }

  /// Adds the amounts that are still in the total up afresh, which is how an
  /// amount comes out of it without leaving rounding behind, and lets one
  /// that was of another kind join if the amount that set the kind is gone.
  void _addUp() {
    _stale = false;
    _unitSum = null;
    _unitCount = 0;
    _bareSum = null;
    _bareCount = 0;
    _plainSum = null;
    _plainCount = 0;
    _unjoined = 0;
    _currencies.clear();
    // Money first: the total is in the first currency amount, and only a
    // note with no money totals in the first unit it has.
    QuantityValue? first;
    for (final entry in _entries) {
      final amount = entry.amount;
      if (!entry.live || amount is! QuantityValue) continue;
      first ??= amount;
      if (amount.unit.isCurrency) {
        first = amount;
        break;
      }
    }
    for (final entry in _entries) {
      if (!entry.live) continue;
      entry.joined = true;
      final amount = entry.amount;
      if (amount is QuantityValue &&
          amount.unit.dimension != first!.unit.dimension) {
        entry.joined = false;
        _unjoined++;
        continue;
      }
      _join(entry);
    }
  }

  void _join(CountedAmount entry) {
    final amount = entry.amount;
    if (amount is! QuantityValue) {
      _bareSum = _bareSum == null ? amount : Arith.add(_bareSum!, amount);
      _bareCount++;
      if (!entry.counts) {
        _plainSum = _plainSum == null ? amount : Arith.add(_plainSum!, amount);
        _plainCount++;
      }
      return;
    }
    final sum = _unitSum;
    if (sum is! QuantityValue) {
      _unitSum = amount;
      _unitCount = 1;
      if (amount.unit.isCurrency) _currencies.add(amount.unit.format());
    } else if (sum.unit.dimension == amount.unit.dimension) {
      _unitSum = Arith.add(sum, amount);
      _unitCount++;
      if (amount.unit.isCurrency) _currencies.add(amount.unit.format());
    } else if (amount.unit.isCurrency && !sum.unit.isCurrency) {
      _stale = true;
    } else {
      entry.joined = false;
      _unjoined++;
    }
  }

  /// What the total says about each line it left out or could not join,
  /// by line. A bare number is left out of a total that has a unit, unless
  /// the total is in money and the number counts nothing.
  Map<int, CountNote> notes() {
    final total = _total;
    final notes = {..._skipped};
    for (final entry in _entries) {
      if (!entry.live) {
        notes[entry.line] = entry.note!;
      } else if (!entry.joined) {
        final amount = entry.amount as QuantityValue;
        final into = (total as QuantityValue).unit.format();
        notes[entry.line] = CountNote(
          "Not in the total: ${amount.unit.format()} doesn't add to $into",
          mark: true,
          into: into,
        );
      } else if (total is QuantityValue && !_adds(entry, total)) {
        notes[entry.line] = CountNote(
          "Not in the total: it has no unit, so it doesn't add to ${total.unit.format()}",
          mark: true,
          into: total.unit.format(),
        );
      }
    }
    return notes;
  }

  /// What a total line on [line] added up when it was read: the amounts
  /// above it that were in the total then, in line order, and what it said
  /// of the lines above it that it left out. Worked out from what the note
  /// holds now, only when a total's hover is read, so that reading a total
  /// line costs nothing more on a keystroke. [shownIn] is the unit the
  /// total line shows, which a total of money may be in rather than that of
  /// its first amount.
  ({List<CountedAmount> counted, Map<int, CountNote> notes}) countedAbove(
    int line, {
    Unit? shownIn,
  }) {
    if (_stale) _addUp();
    bool liveThen(CountedAmount entry) =>
        entry.retiredBy == null || entry.retiredBy! > line;
    QuantityValue? first;
    for (final entry in _entries) {
      final amount = entry.amount;
      if (entry.line >= line) break;
      if (!liveThen(entry) || amount is! QuantityValue) continue;
      first ??= amount;
      if (amount.unit.isCurrency) {
        first = amount;
        break;
      }
    }
    final into = first?.unit;
    final name = (into != null && into.isCurrency ? shownIn : null) ?? into;
    final counted = <CountedAmount>[];
    final notes = {
      for (final MapEntry(key: at, value: note) in _skipped.entries)
        if (at < line) at: note,
    };
    for (final entry in _entries) {
      final amount = entry.amount;
      if (entry.line >= line) break;
      if (!liveThen(entry)) {
        notes[entry.line] = entry.note!;
      } else if (amount is QuantityValue &&
          amount.unit.dimension != into!.dimension) {
        notes[entry.line] = CountNote(
          "Not in the total: ${amount.unit.format()} doesn't add to "
          '${name!.format()}',
          mark: true,
          into: name.format(),
        );
      } else if (into != null &&
          amount is! QuantityValue &&
          (!into.isCurrency || entry.counts)) {
        notes[entry.line] = CountNote(
          "Not in the total: it has no unit, so it doesn't add to "
          '${name!.format()}',
          mark: true,
          into: name.format(),
        );
      } else {
        counted.add(entry);
      }
    }
    return (counted: counted, notes: notes);
  }

  /// Whether a total line on a given line of a note of [lines] lines, read
  /// while every amount above it was a plain number, added up amounts that
  /// are all still in [inTotal], the total as the note ends. Worked out in
  /// one pass over the amounts, however many total lines are asked about.
  bool Function(int line) addedOnly(Set<CountedAmount> inTotal, int lines) {
    final outside = List<int>.filled(lines + 1, 0);
    var first = lines;
    for (final entry in _entries) {
      if (inTotal.contains(entry)) {
        if (entry.line < first) first = entry.line;
        continue;
      }
      // Out of the total now, it was in it for the total lines below it
      // and above the line that took its place, if one did.
      final until = math.min(entry.retiredBy ?? lines, lines);
      if (until <= entry.line + 1) continue;
      outside[entry.line + 1]++;
      outside[until]--;
    }
    for (var i = 1; i <= lines; i++) {
      outside[i] += outside[i - 1];
    }
    return (line) => line > first && outside[line] == 0;
  }

  /// The amounts in the total, in line order.
  List<CountedAmount> get counted {
    final total = _total;
    return [
      for (final entry in _entries)
        if (entry.live && entry.joined && _adds(entry, total)) entry,
    ];
  }

  /// Starts writing down what the next line reads and writes.
  void beginTrace() => _trace = ScopeTrace._(_definedNames);

  /// Stops writing down, and returns what the line read and wrote: null when
  /// its answer could change with nothing in the note changing.
  ScopeTrace? endTrace() {
    final trace = _trace!;
    _trace = null;
    if (trace._unrepeatable) return null;
    return trace.._namesAfter = _definedNames;
  }

  /// Marks the line being traced as one whose answer can change with nothing
  /// in the note changing: it read the clock, drew a random number, or shows
  /// a date in the device's time zone, which the device can change.
  void markUnrepeatable() => _trace?._unrepeatable = true;

  /// Redoes the line [trace] was taken from if every read it made would see
  /// the same here: makes the line's writes and returns true. Otherwise
  /// leaves the scope as it is and returns false.
  bool reuse(ScopeTrace trace) {
    final names = _definedNames;
    final sameNames = names == trace._namesBefore;
    if (!sameNames && trace._defined.isNotEmpty) {
      for (final MapEntry(key: name, value: defined)
          in trace._defined.entries) {
        if (_variables.containsKey(name) != defined) return false;
      }
    }
    if (trace._values.isNotEmpty) {
      for (final MapEntry(key: name, :value) in trace._values.entries) {
        if (!_same(_variables[name], value)) return false;
      }
    }
    if (trace._labels.isNotEmpty) {
      for (final MapEntry(key: name, value: labelled)
          in trace._labels.entries) {
        if (_labels.contains(name) != labelled) return false;
      }
    }
    if ((trace._readsPrev && !_same(_prev, trace._prevSeen)) ||
        (trace._readsSum && !_same(_total, trace._sumSeen)) ||
        (trace._readsCount && _totalCount != trace._countSeen) ||
        (trace._readsTaxed && !_same(_taxed, trace._taxedSeen))) {
      return false;
    }
    for (final MapEntry(key: name, value: seen) in trace._takenSeen.entries) {
      if (!_same(_taken[name], seen)) return false;
    }
    if (trace._wrote.isNotEmpty) {
      trace._wrote.forEach(
        (name, value) => value == null ? remove(name) : this[name] = value,
      );
    }
    trace._wroteLabels.forEach(_setLabel);
    if (sameNames) {
      _names = trace._namesAfter;
    } else {
      // The names are likely to be these next time too, and then they need
      // no checking one by one.
      trace
        .._namesBefore = names
        .._namesAfter = _definedNames;
    }
    return true;
  }

  String get _definedNames =>
      _names ??= (_variables.keys.toList()..sort()).join('\n');

  /// Whether a line could tell [a] from [b]: not if they are the same value,
  /// or the same kind of value with the same number, unit, notation or
  /// instant. The running total is added up afresh on every pass, so a
  /// `total` line could never be reused if only the same object would do.
  static bool _same(CalcValue? a, CalcValue? b) =>
      identical(a, b) ||
      switch ((a, b)) {
        (NumberValue x, NumberValue y) =>
          _sameNumber(x.value, y.value) &&
              x.decimals == y.decimals &&
              x.places == y.places,
        (FormattedNumberValue x, FormattedNumberValue y) =>
          x.notation == y.notation && _sameNumber(x.value, y.value),
        (PercentValue x, PercentValue y) => _sameNumber(x.fraction, y.fraction),
        (QuantityValue x, QuantityValue y) =>
          _sameNumber(x.value, y.value) &&
              _sameUnit(x.unit, y.unit) &&
              x.decimals == y.decimals &&
              x.places == y.places,
        (BooleanValue x, BooleanValue y) => x.value == y.value,
        (PhraseValue x, PhraseValue y) => x.text == y.text,
        (DateTimeValue x, DateTimeValue y) =>
          x.instant == y.instant &&
              x.timeZoneId == y.timeZoneId &&
              x.display == y.display,
        _ => false,
      };

  /// Equal and with the same sign, since a line that divides by zero tells
  /// -0 from 0.
  static bool _sameNumber(double a, double b) =>
      a == b && a.isNegative == b.isNegative;

  static bool _sameUnit(Unit a, Unit b) {
    if (a.terms.length != b.terms.length) return false;
    for (var i = 0; i < a.terms.length; i++) {
      if (!identical(a.terms[i].def, b.terms[i].def) ||
          a.terms[i].exponent != b.terms[i].exponent) {
        return false;
      }
    }
    return true;
  }
}

/// What one line read from a [CalcScope] and what it wrote there, between
/// [CalcScope.beginTrace] and [CalcScope.endTrace].
///
/// Only what the line found already in the scope counts as read: once the
/// line has written a name, what it reads back is its own doing.
class ScopeTrace {
  ScopeTrace._(this._namesBefore);

  /// The names defined before and after the line, the last time it was read
  /// or reused.
  String _namesBefore;
  late String _namesAfter;

  /// Names the line asked about, and whether each was defined. They need
  /// checking only in a scope that defines other names than [_namesBefore].
  final Map<String, bool> _defined = {};

  /// Names whose values the line read, and the values.
  final Map<String, CalcValue> _values = {};

  /// Names the line wrote, and what it left: null where it took a value away.
  final Map<String, CalcValue?> _wrote = {};

  /// Names the line asked about as labels' words, and the answers.
  final Map<String, bool> _labels = {};

  /// Names the line made a label's word or stopped being one.
  final Map<String, bool> _wroteLabels = {};

  bool _readsPrev = false;
  CalcValue? _prevSeen;
  bool _readsSum = false;
  CalcValue? _sumSeen;
  bool _readsCount = false;
  int _countSeen = 0;
  bool _readsTaxed = false;
  CalcValue? _taxedSeen;

  /// The taxes whose amounts taken so far the line read, and the amounts.
  final Map<String, CalcValue?> _takenSeen = {};
  bool _unrepeatable = false;

  void _sawDefined(String name, bool defined) {
    if (_wrote.containsKey(name) || _values.containsKey(name)) return;
    _defined[name] = defined;
  }

  void _sawLabel(String name, bool labelled) {
    if (_wroteLabels.containsKey(name)) return;
    _labels.putIfAbsent(name, () => labelled);
  }

  void _sawValue(String name, CalcValue? value) {
    if (value == null) {
      _sawDefined(name, false);
    } else if (!_wrote.containsKey(name)) {
      _defined.remove(name);
      _values[name] = value;
    }
  }
}

/// Walks the AST produced by [Parser] and produces a [CalcValue].
class Evaluator {
  static final math.Random _random = math.Random();

  final UnitRegistry registry;
  final CalcScope scope;
  final DateTime Function() now;
  final String? timeZoneId;

  const Evaluator({
    required this.registry,
    required this.scope,
    required this.now,
    this.timeZoneId,
  });

  /// The value of [node], a whole line or the value given a name, where a
  /// price times an amount of something is money: `5 days * €450` is
  /// 2,250 EUR, not 2,250 day·EUR. Only the finished product is: inside
  /// `3 h * $80 / h` the hours are still there to divide out.
  CalcValue evaluateLine(Node node) => _settled(node);

  CalcValue _settled(Node node) => switch (node) {
    BinaryNode(op: '*' || '/' || 'of' || 'on' || 'off') => Arith.priced(
      evaluate(node),
    ),
    _ => evaluate(node),
  };

  CalcValue evaluate(Node node) {
    switch (node) {
      case NumberNode():
        return NumberValue(node.value, node.decimals, node.decimals);

      case IdentifierNode():
        return _identifier(node.name);

      case QuantityNode():
        final magnitude = evaluate(node.magnitude);
        final unit = _contextualUnit(node.unit);
        if (magnitude is QuantityValue) {
          // e.g. `$5 km` — nonsensical, but combine rather than crash.
          return QuantityValue(
            magnitude.value,
            magnitude.unit * unit,
            magnitude.decimals,
            magnitude.places,
          );
        }
        return QuantityValue(
          Arith.scalar(magnitude),
          unit,
          Arith.decimals(magnitude),
          Arith.places(magnitude),
        );

      case PercentNode():
        return PercentValue(Arith.scalar(evaluate(node.operand)) / 100);

      case UnaryNode():
        final operand = evaluate(node.operand);
        return node.op == 'not'
            ? BooleanValue(!Arith.truth(operand))
            : Arith.negate(operand);

      case BinaryNode():
        return _binary(node);

      case CallNode():
        return _call(node);

      case AssignNode():
        final value = _settled(node.value);
        scope[node.name] = value;
        return value;

      case ConvertNode():
        final value = _settled(node.value);
        final target = _contextualUnit(node.target);
        final readout = switch (node.value) {
          IdentifierNode(:final name) =>
            !scope.defines(name) && aggregateNames.contains(name.toLowerCase()),
          _ => false,
        };
        final home = scope.plainCurrency;
        if (value is NumberValue &&
            target.isCurrency &&
            home != null &&
            target.simple?.rated != false) {
          return Arith.convert(
            QuantityValue(value.value, home, value.decimals, value.places),
            target,
          );
        }
        if (readout && value is NumberValue && target.isCurrency) {
          return QuantityValue(
            value.value,
            target,
            value.decimals,
            value.places,
          );
        }
        if (target.simple?.rated == false) {
          throw CalcError('no exchange rate for ${target.simple!.symbol}');
        }
        return Arith.convert(value, target);

      case FormatNode():
        final value = evaluate(node.value);
        if (value is QuantityValue || value is BooleanValue) {
          throw const CalcError('numeric notation needs a plain number');
        }
        final number = Arith.scalar(value);
        if (node.notation != NumericNotation.scientific &&
            (!number.isFinite || number != number.truncateToDouble())) {
          throw const CalcError('base notation needs an integer');
        }
        return FormattedNumberValue(number, node.notation);

      case AsPercentOfNode():
        final part = evaluate(node.part);
        final whole = evaluate(node.whole);
        final numerator = switch (node.relationship) {
          'of' => part,
          'on' => Arith.subtract(part, whole),
          'off' => Arith.subtract(whole, part),
          _ => throw CalcError(
            'unknown percentage relationship ${node.relationship}',
          ),
        };
        final ratio = Arith.divide(numerator, whole);
        return NumberValue(Arith.scalar(ratio) * 100);

      case SolvePercentNode():
        final rate = evaluate(node.rate);
        if (rate is! PercentValue) {
          throw const CalcError('a percentage is required before "what"');
        }
        final divisor = switch (node.operation) {
          'of' => rate.fraction,
          'on' => 1 + rate.fraction,
          'off' => 1 - rate.fraction,
          _ => throw CalcError(
            'unknown percentage operation ${node.operation}',
          ),
        };
        if (divisor == 0) {
          throw const CalcError('percentage does not have a finite base');
        }
        return Arith.scale(evaluate(node.result), 1 / divisor);
    }
  }

  CalcValue _binary(BinaryNode node) {
    final op = node.op;

    // `20% off 50` and `20% on 50` read right-to-left: the percentage applies
    // to the value that follows it.
    if (op == 'off' || op == 'on') {
      final rate = evaluate(node.left);
      final base = evaluate(node.right);
      final delta = rate is PercentValue
          ? Arith.scale(base, rate.fraction)
          : Arith.multiply(base, rate);
      return op == 'off' ? Arith.subtract(base, delta) : Arith.add(base, delta);
    }
    if (op == 'of') {
      final rate = evaluate(node.left);
      final base = evaluate(node.right);
      return Arith.multiply(rate, base);
    }

    // What is added up is each amount as it is finished, so `5 days * €450 +
    // €100` adds money to money.
    final adds = op == '+' || op == '-';
    final left = adds ? _settled(node.left) : evaluate(node.left);
    final right = adds ? _settled(node.right) : evaluate(node.right);

    switch (op) {
      case '+':
        return Arith.add(left, right);
      case '-':
        return Arith.subtract(left, right);
      case '*':
        return Arith.multiply(left, right);
      case '/':
        return Arith.divide(left, right);
      case '^':
        return Arith.power(left, right);
      case 'mod':
        return Arith.modulo(left, right);
      case 'and':
        if (left is BooleanValue && right is BooleanValue) {
          return BooleanValue(left.value && right.value);
        }
        return Arith.add(left, right);
      case 'or':
        return BooleanValue(Arith.truth(left) || Arith.truth(right));
      case 'xor':
        if (left is BooleanValue && right is BooleanValue) {
          return BooleanValue(left.value ^ right.value);
        }
        return NumberValue((_integer(left) ^ _integer(right)).toDouble());
      case '&':
        return NumberValue((_integer(left) & _integer(right)).toDouble());
      case '|':
        return NumberValue((_integer(left) | _integer(right)).toDouble());
      case '<<':
        return NumberValue((_integer(left) << _shift(right)).toDouble());
      case '>>':
        return NumberValue((_integer(left) >> _shift(right)).toDouble());
      case '==':
      case '!=':
      case '<':
      case '>':
      case '<=':
      case '>=':
        return Arith.compare(op, left, right);
    }
    throw CalcError('unknown operator $op');
  }

  static int _integer(CalcValue value) {
    final number = Arith.scalar(value);
    if (!number.isFinite || number != number.truncateToDouble()) {
      throw const CalcError('bitwise operations need integers');
    }
    return number.toInt();
  }

  static int _shift(CalcValue value) {
    final amount = _integer(value);
    if (amount < 0 || amount > 63) {
      throw const CalcError('shift must be between 0 and 63');
    }
    return amount;
  }

  Unit _contextualUnit(Unit unit) {
    final ppi = _positiveScalar(scope['ppi']);
    final em = scope['em'];
    final emFactor =
        em is QuantityValue &&
            em.unit.dimension == Dimension.base(Dimension.length)
        ? em.linearBase
        : null;
    if (ppi == null && emFactor == null) return unit;

    return Unit(
      unit.terms.map((term) {
        final def = term.def;
        final factor = switch (def.symbol) {
          'px' when ppi != null => 0.0254 / ppi,
          'em' when emFactor != null => emFactor,
          _ => def.factor,
        };
        if (factor == def.factor) return term;
        return UnitTerm(
          UnitDef(
            symbol: def.symbol,
            dimension: def.dimension,
            factor: factor,
            aliases: def.aliases,
            category: def.category,
            offset: def.offset,
          ),
          term.exponent,
        );
      }).toList(),
    );
  }

  static double? _positiveScalar(CalcValue? value) {
    if (value == null) return null;
    try {
      final number = Arith.scalar(value);
      return number.isFinite && number > 0 ? number : null;
    } on CalcError {
      return null;
    }
  }

  CalcValue _identifier(String name) {
    final variable = scope[name];
    if (variable != null) return variable;

    final lower = name.toLowerCase();

    switch (lower) {
      case 'prev':
        final value = scope.prev;
        if (value == null) throw const CalcError('no previous result');
        return value;
      case 'sum':
      case 'total':
        final value = scope.runningSum;
        if (value == null) throw const CalcError('nothing to total');
        return value;
      case 'avg':
      case 'average':
        final value = scope.average;
        if (value == null) throw const CalcError('nothing to average');
        return value;
      case 'pi':
        return const NumberValue(math.pi);
      case 'e':
        // `e` is also the electron-charge-free base of natural logs; a unit
        // named `e` does not exist, so this is unambiguous.
        return NumberValue(math.e);
      case 'tau':
        return NumberValue(math.pi * 2);
      case 'phi':
        return NumberValue((1 + math.sqrt(5)) / 2);
      case 'inf':
      case 'infinity':
        return const NumberValue(double.infinity);
      case 'true':
        return const BooleanValue(true);
      case 'false':
        return const BooleanValue(false);
      case 'now':
        return DateTimeValue(
          _clock().toUtc(),
          timeZoneId: timeZoneId,
          display: TemporalDisplay.dateTime,
        );
      case 'time':
        return DateTimeValue(
          _clock().toUtc(),
          timeZoneId: timeZoneId,
          display: TemporalDisplay.time,
        );
      case 'today':
      case 'tomorrow':
      case 'yesterday':
        final shown = AppTimeZones.convert(_clock(), timeZoneId);
        final offset = lower == 'tomorrow'
            ? 1
            : lower == 'yesterday'
            ? -1
            : 0;
        return DateTimeValue(
          AppTimeZones.fromWallClock(
            year: shown.year,
            month: shown.month,
            day: shown.day + offset,
            locationId: timeZoneId,
          ),
          timeZoneId: timeZoneId,
          display: TemporalDisplay.date,
        );
    }

    // Fall back to treating the bare word as one of that unit, which makes
    // `100 / 2 h` and `60 km / h` work without special-casing.
    final unit = registry.lookup(name);
    if (unit != null) return QuantityValue(1, Unit.single(unit));

    throw CalcError('unknown name "$name"');
  }

  /// The time now, which a line that asks for can't be reused for.
  DateTime _clock() {
    scope.markUnrepeatable();
    return now();
  }

  CalcValue _call(CallNode node) {
    final args = node.args.map(evaluate).toList();

    double arg(int i) {
      if (i >= args.length) {
        throw CalcError('${node.name} needs more arguments');
      }
      return Arith.scalar(args[i]);
    }

    /// Preserves the unit of the first argument for functions that are
    /// dimension-safe, so `round(2.6 km)` stays `3 km`.
    CalcValue keepUnit(double result) {
      final first = args.isNotEmpty ? args.first : null;
      if (first is QuantityValue) {
        return QuantityValue(result, first.unit, first.decimals);
      }
      if (first is PercentValue) return PercentValue(result);
      return NumberValue(result);
    }

    switch (node.name) {
      case 'sqrt':
        return NumberValue(math.sqrt(arg(0)));
      case 'root':
        final degree = arg(0);
        final value = arg(1);
        if (degree == 0) throw const CalcError('root degree cannot be zero');
        if (value < 0 &&
            degree == degree.roundToDouble() &&
            degree.toInt().isOdd) {
          return NumberValue(-math.pow(-value, 1 / degree).toDouble());
        }
        return NumberValue(math.pow(value, 1 / degree).toDouble());
      case 'cbrt':
        final v = arg(0);
        return NumberValue(
          v < 0
              ? -math.pow(-v, 1 / 3).toDouble()
              : math.pow(v, 1 / 3).toDouble(),
        );
      case 'abs':
        return keepUnit(arg(0).abs());
      case 'round':
        final digits = args.length > 1 ? arg(1).toInt() : 0;
        final factor = math.pow(10, digits).toDouble();
        return keepUnit((arg(0) * factor).roundToDouble() / factor);
      case 'floor':
        return keepUnit(arg(0).floorToDouble());
      case 'ceil':
        return keepUnit(arg(0).ceilToDouble());
      case 'trunc':
        return keepUnit(arg(0).truncateToDouble());
      case 'sign':
        return NumberValue(arg(0).sign);
      case 'min':
        return _reduce(args, chooseLower: true);
      case 'max':
        return _reduce(args, chooseLower: false);
      case 'sum':
        return args.reduce(Arith.add);
      case 'avg':
      case 'mean':
        return Arith.scale(args.reduce(Arith.add), 1 / args.length);
      case 'median':
        if (args.isEmpty) throw const CalcError('median needs values');
        final sorted = [...args]..sort(_compareValues);
        final mid = sorted.length ~/ 2;
        return sorted.length.isOdd
            ? sorted[mid]
            : Arith.scale(Arith.add(sorted[mid - 1], sorted[mid]), 0.5);
      case 'log':
        return NumberValue(
          args.length > 1
              ? math.log(arg(0)) / math.log(arg(1))
              : math.log(arg(0)),
        );
      case 'ln':
        return NumberValue(math.log(arg(0)));
      case 'log10':
        return NumberValue(math.log(arg(0)) / math.ln10);
      case 'log2':
        return NumberValue(math.log(arg(0)) / math.ln2);
      case 'exp':
        return NumberValue(math.exp(arg(0)));
      case 'pow':
        return Arith.power(args[0], args[1]);
      case 'mod':
        return NumberValue(arg(0) % arg(1));
      case 'sin':
        return NumberValue(math.sin(_angle(args, 0)));
      case 'cos':
        return NumberValue(math.cos(_angle(args, 0)));
      case 'tan':
        return NumberValue(math.tan(_angle(args, 0)));
      case 'asin':
      case 'arcsin':
        return NumberValue(math.asin(arg(0)));
      case 'acos':
      case 'arccos':
        return NumberValue(math.acos(arg(0)));
      case 'atan':
      case 'arctan':
        return NumberValue(math.atan(arg(0)));
      case 'atan2':
        return NumberValue(math.atan2(arg(0), arg(1)));
      case 'sinh':
        return NumberValue((math.exp(arg(0)) - math.exp(-arg(0))) / 2);
      case 'cosh':
        return NumberValue((math.exp(arg(0)) + math.exp(-arg(0))) / 2);
      case 'tanh':
        final x = arg(0);
        final ex = math.exp(2 * x);
        return NumberValue((ex - 1) / (ex + 1));
      case 'cot':
        return NumberValue(1 / math.tan(_angle(args, 0)));
      case 'csc':
        return NumberValue(1 / math.sin(_angle(args, 0)));
      case 'sec':
        return NumberValue(1 / math.cos(_angle(args, 0)));
      case 'coth':
        final y = math.exp(2 * arg(0));
        return NumberValue((y + 1) / (y - 1));
      case 'csch':
        return NumberValue(2 / (math.exp(arg(0)) - math.exp(-arg(0))));
      case 'sech':
        return NumberValue(2 / (math.exp(arg(0)) + math.exp(-arg(0))));
      case 'asinh':
        final z = arg(0);
        return NumberValue(math.log(z + math.sqrt(z * z + 1)));
      case 'acosh':
        final z = arg(0);
        return NumberValue(math.log(z + math.sqrt(z * z - 1)));
      case 'atanh':
        final z = arg(0);
        return NumberValue(0.5 * math.log((1 + z) / (1 - z)));
      case 'hypot':
        return NumberValue(math.sqrt(arg(0) * arg(0) + arg(1) * arg(1)));
      case 'gcd':
        return NumberValue(_gcd(arg(0).round(), arg(1).round()).toDouble());
      case 'lcm':
        final a = arg(0).round();
        final b = arg(1).round();
        if (a == 0 || b == 0) return const NumberValue(0);
        return NumberValue((a * b ~/ _gcd(a, b)).abs().toDouble());
      case 'fact':
        final n = arg(0).round();
        if (n < 0 || n > 170) throw const CalcError('factorial out of range');
        var result = 1.0;
        for (var i = 2; i <= n; i++) {
          result *= i;
        }
        return NumberValue(result);
      case 'random':
        if (args.length > 2) {
          throw const CalcError('random accepts zero, one, or two values');
        }
        final lower = args.length == 2 ? arg(0) : 0.0;
        final upper = args.isEmpty ? 1.0 : arg(args.length - 1);
        if (!lower.isFinite || !upper.isFinite || upper < lower) {
          throw const CalcError('random needs a valid ascending range');
        }
        scope.markUnrepeatable();
        return NumberValue(lower + _random.nextDouble() * (upper - lower));
      case 'fromunix':
        return DateTimeValue(
          DateTime.fromMillisecondsSinceEpoch(
            (arg(0) * 1000).round(),
            isUtc: true,
          ),
          timeZoneId: timeZoneId,
          display: TemporalDisplay.dateTime,
        );
    }
    throw CalcError('unknown function ${node.name}');
  }

  /// Trig takes radians unless the argument carries an angle unit, so both
  /// `sin(pi/2)` and `sin(90 deg)` do the right thing.
  double _angle(List<CalcValue> args, int index) {
    if (index >= args.length) throw const CalcError('missing argument');
    final value = args[index];
    if (value is QuantityValue &&
        value.unit.dimension == Dimension.base(Dimension.angle)) {
      return value.linearBase;
    }
    return Arith.scalar(value);
  }

  CalcValue _reduce(List<CalcValue> args, {required bool chooseLower}) {
    if (args.isEmpty) throw const CalcError('needs at least one value');
    var best = args.first;
    for (final candidate in args.skip(1)) {
      final order = _compareValues(best, candidate);
      if ((chooseLower && order > 0) || (!chooseLower && order < 0)) {
        best = candidate;
      }
    }
    return best;
  }

  static int _compareValues(CalcValue left, CalcValue right) {
    final isLess = Arith.compare('<', left, right) as BooleanValue;
    if (isLess.value) return -1;
    final isGreater = Arith.compare('>', left, right) as BooleanValue;
    return isGreater.value ? 1 : 0;
  }

  static int _gcd(int a, int b) {
    a = a.abs();
    b = b.abs();
    while (b != 0) {
      final t = b;
      b = a % b;
      a = t;
    }
    return a;
  }
}
