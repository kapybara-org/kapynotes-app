import 'dart:math' as math;

import 'ast.dart';
import 'contribution.dart';
import 'count_price.dart';
import 'evaluator.dart';
import 'format.dart';
import 'lexer.dart';
import 'parser.dart';
import 'phrases.dart';
import 'temporal.dart';
import 'unit.dart';
import 'unit_registry.dart';
import 'value.dart';

/// The result attached to one line of a note.
class LineResult {
  final int line;
  final CalcValue value;

  /// Compact, grouped text for the gutter chip.
  final String text;

  /// Full-precision text for the clipboard.
  final String copyText;

  final DigitGrouping grouping;

  /// Whether the line reads the note's running total, `total` or `sum`, or
  /// converts it, as `total in eur` does: the figure a list of amounts
  /// builds up to.
  final bool isTotal;

  /// What the note's total says about the line: why it is not in it, or, on
  /// a line that reads the total, what is.
  final CountNote? count;

  /// Whether the line works its answer out, with arithmetic, a conversion,
  /// a function, a percentage phrase or the note's total, rather than state
  /// one value as `2 apples`, `rent = 1200`, `3 days` or `today` do.
  final bool calculates;

  /// The word of the line's amount the note can't read, as `blah` in `blah
  /// thousand`: its mark has nothing to copy.
  final String? unread;

  /// Whether the note shows the result beside the line. A line that only
  /// states its value, as `Clips: 25mm` does, already says it, so it shows
  /// nothing unless a total line in the note counts it. A line that works its
  /// answer out, gives a name a value with `=`, or is a date and nothing
  /// else, as `next friday` is, shows it.
  final bool shows;

  /// The result in words for its chip's hover, `2 crore`, when it is big
  /// enough for words to help. Worked out only when a chip is hovered.
  late final String? words = ResultFormatter.words(value, grouping: grouping);

  LineResult({
    required this.line,
    required this.value,
    required this.text,
    required this.copyText,
    this.grouping = DigitGrouping.international,
    this.isTotal = false,
    this.count,
    this.calculates = false,
    this.shows = true,
    this.unread,
  });

  /// The same result with what the total says about it.
  LineResult withCount(CountNote count) => _copy(count: count, shows: shows);

  /// The same result, as [amount].
  LineResult _as(CalcValue amount) => LineResult(
    line: line,
    value: amount,
    text: ResultFormatter.display(amount, grouping: grouping),
    copyText: ResultFormatter.copy(amount),
    grouping: grouping,
    isTotal: isTotal,
    count: count,
    calculates: calculates,
    shows: shows,
    unread: unread,
  );

  LineResult _copy({required CountNote? count, required bool shows}) =>
      LineResult(
        line: line,
        value: value,
        text: text,
        copyText: copyText,
        grouping: grouping,
        isTotal: isTotal,
        count: count,
        calculates: calculates,
        shows: shows,
        unread: unread,
      );

  ResultKind get kind => value.kind;
}

/// One pass over a note, including both its line-by-line results and the
/// total the note's footer shows.
class DocumentEvaluation {
  final Map<int, LineResult> results;

  /// The note's total, each amount counted once. Null when the note has a
  /// `total` or `sum` line of its own, so that the footer never contradicts
  /// a total the writer wrote.
  final CalcValue? total;

  /// Writes what the total counted and how, for its hover: null when it
  /// counted nothing. It is worked out only when asked, since a note is read
  /// on every keystroke and the hover is seen rarely.
  final String Function()? describeTotal;

  /// Whether the total left out a line it could not join, which its readout
  /// marks as a line's result is marked.
  final bool totalLeavesOut;
  final DigitGrouping grouping;

  const DocumentEvaluation({
    required this.results,
    required this.total,
    this.describeTotal,
    this.totalLeavesOut = false,
    this.grouping = DigitGrouping.international,
  });

  String? get totalDetail => describeTotal?.call();

  /// Null when the note holds no calculations at all, so the footer can omit
  /// the readout rather than claim a total of zero, and when it has a `total`
  /// or `sum` line of its own.
  String? get totalText => total == null
      ? null
      : ResultFormatter.display(total!, grouping: grouping);
}

class _EvaluatedLine {
  final LineResult result;
  final bool isAggregateReadout;

  /// What the line says, null for a line read from words alone.
  final Node? node;

  /// Whether the line is worked out from the note's total, reading an
  /// aggregate such as `total` or `prev`.
  final bool readsAggregate;

  /// Whether the line counts things it names, as `7 nights` does.
  final bool counts;

  /// The words of an amount the line gives in words it cannot read, as
  /// `pachpan thousand`: the line is marked and left out of the total.
  final String? unread;

  /// Why the line shows no answer and the total leaves it out, marked, as
  /// for `Tiles 60 x 60 cm × €25`, where a price is multiplied and the line
  /// does not say by how many.
  final String? leftOut;

  /// The tax a line that names one adds, as `VAT 20%` does, and the amount
  /// it is worked out on.
  final ({String name, CalcValue amount, CalcValue base})? tax;

  const _EvaluatedLine({
    required this.result,
    required this.isAggregateReadout,
    this.node,
    this.readsAggregate = false,
    this.counts = false,
    this.unread,
    this.leftOut,
    this.tax,
  });

  /// Line [index], which shows no answer and which the total leaves out,
  /// marked, saying [why].
  _EvaluatedLine.leftOut(int index, String this.leftOut)
    : result = LineResult(
        line: index,
        value: const PhraseValue(''),
        text: '',
        copyText: '',
      ),
      isAggregateReadout = false,
      node = null,
      readsAggregate = false,
      counts = false,
      unread = null,
      tax = null;

  /// The same outcome, marked as worked out from the total.
  _EvaluatedLine readingAggregate() => _EvaluatedLine(
    result: result,
    isAggregateReadout: isAggregateReadout,
    node: node,
    readsAggregate: true,
    counts: counts,
    unread: unread,
    leftOut: leftOut,
    tax: tax,
  );

  /// The same outcome, worked out as [amount].
  _EvaluatedLine valued(CalcValue amount) => _EvaluatedLine(
    result: result._as(amount),
    isAggregateReadout: isAggregateReadout,
    node: node,
    readsAggregate: readsAggregate,
    counts: counts,
    unread: unread,
    leftOut: leftOut,
    tax: tax,
  );

  /// The same outcome, marked as a count of what the line names.
  _EvaluatedLine counting() => _EvaluatedLine(
    result: result,
    isAggregateReadout: isAggregateReadout,
    node: node,
    readsAggregate: readsAggregate,
    counts: true,
    unread: unread,
    leftOut: leftOut,
    tax: tax,
  );

  /// The same outcome on line [line].
  _EvaluatedLine at(int line) => _EvaluatedLine(
    result: LineResult(
      line: line,
      value: result.value,
      text: result.text,
      copyText: result.copyText,
      grouping: result.grouping,
      isTotal: result.isTotal,
      calculates: result.calculates,
      unread: result.unread,
    ),
    isAggregateReadout: isAggregateReadout,
    node: node,
    readsAggregate: readsAggregate,
    counts: counts,
    unread: unread,
    leftOut: leftOut,
    tax: tax,
  );
}

/// What a note's taxes were worked out on so far, so that the same tax
/// never counts an amount twice and no tax counts another.
class _Charges {
  /// The line that last gave each name its value.
  final definedAt = <String, int>{};

  /// The lines whose names each line read, as they stood then.
  final reads = <int, List<int>>{};

  /// The lines of the taxes the total took in.
  final taxes = <int>{};

  /// The lines each charge word was worked out on.
  final chargedOn = <String, Set<int>>{};

  /// The last line of each tax worked out on the total above it, as
  /// `VAT 20%` is.
  final onTotal = <String, int>{};

  /// The lines each charge the total took in was worked out on.
  final on = <int, Set<int>>{};

  /// The lines built from a tax, so that no walk goes past them again.
  final fromTax = <int>{};

  /// The lines built from what each charge word was worked out on.
  final fromCharged = <String, Set<int>>{};

  /// Notes that line [line] gives [name] its value from [names].
  void define(String name, int line, List<String> names) {
    CalcEngine.debugChargeSteps += names.length;
    reads[line] = [for (final read in names) ?definedAt[read]];
    definedAt[name] = line;
  }

  /// The lines [names] are built from, theirs among them; or, walking
  /// back only as far as the first line [stop] stops at, what it says of
  /// it and the lines that led there.
  ({Set<int>? on, String? why, List<int> path}) under(
    Iterable<String> names,
    String? Function(int line) stop,
  ) {
    final from = <int, int?>{};
    final next = <(int, int?)>[
      for (final name in names)
        if (definedAt[name] case final at?) (at, null),
    ];
    while (next.isNotEmpty) {
      final (line, via) = next.removeLast();
      CalcEngine.debugChargeSteps++;
      if (from.containsKey(line)) continue;
      from[line] = via;
      if (stop(line) case final why?) {
        return (
          on: null,
          why: why,
          path: [for (int? at = line; at != null; at = from[at]) at],
        );
      }
      for (final read in reads[line] ?? const <int>[]) {
        next.add((read, line));
      }
    }
    return (on: from.keys.toSet(), why: null, path: const []);
  }
}

/// Evaluates a note, one line at a time, against a scope that carries
/// forward — so `subtotal = 42` on line 1 is usable on line 7.
///
/// An engine is immutable with respect to its unit table; when exchange rates
/// change a new engine is built rather than mutated, which keeps evaluation
/// free of half-updated currency state.
///
/// It remembers the lines it reads, each with what it read from the scope,
/// and reads a line again only when its text or one of those reads changes,
/// so a keystroke in a long note costs a line or two rather than the note.
class CalcEngine {
  /// How many steps working out what charges are built on has taken, for
  /// tests that a keystroke in a long note costs about the note once.
  static int debugChargeSteps = 0;

  final UnitRegistry registry;
  final DateTime Function() _now;
  final String? timeZoneId;
  late final TemporalExpressions _temporal = TemporalExpressions(
    now: _now,
    defaultTimeZoneId: timeZoneId,
  );

  /// Where separators fall in the results this engine renders. Changing it
  /// means building a new engine, exactly as a rate change does.
  final DigitGrouping grouping;

  /// Whether the times of day in this engine's results read 18:40 rather
  /// than 6:40 PM: the region's clock. Like [grouping], changing it means
  /// building a new engine, so no result read on the other clock is kept.
  final bool clock24;

  /// The date the exchange rates are from, as the total's hover says it.
  final String? ratesAsOf;

  /// The ISO 4217 code a plain number is in, as `500 in usd` and the note's
  /// total read it: the device region's currency. Null leaves a plain
  /// number without one, as it is where that currency has no rate.
  final String? defaultCurrency;

  late final Unit? _plainCurrency = registry.currency(defaultCurrency);

  late final Phrases _phrases = Phrases(
    registry: registry,
    now: _now,
    timeZoneId: timeZoneId,
  );

  final _LineMemo _memo = _LineMemo();

  CalcEngine({
    Map<String, double> ratesPerUsd = const {},
    this.grouping = DigitGrouping.international,
    this.clock24 = true,
    DateTime Function()? now,
    this.timeZoneId,
    this.ratesAsOf,
    this.defaultCurrency,
  }) : registry = UnitRegistry(ratesPerUsd: ratesPerUsd),
       _now = now ?? DateTime.now;

  /// An engine with this one's units, rates and settings that reads the time
  /// as it is now, and holds nothing of the app, so it can be sent to another
  /// isolate to evaluate a note there.
  CalcEngine snapshot() => CalcEngine._(
    registry: registry,
    grouping: grouping,
    clock24: clock24,
    now: _fixed(_now()),
    timeZoneId: timeZoneId,
    ratesAsOf: ratesAsOf,
    defaultCurrency: defaultCurrency,
  );

  CalcEngine._({
    required this.registry,
    required this.grouping,
    required this.clock24,
    required DateTime Function() now,
    required this.timeZoneId,
    required this.ratesAsOf,
    required this.defaultCurrency,
  }) : _now = now;

  static DateTime Function() _fixed(DateTime at) =>
      () => at;

  /// Evaluates every line of [body], returning results keyed by line index.
  /// Lines that are prose, blank, or unparseable are simply absent.
  Map<int, LineResult> evaluateDocument(String body, {bool titled = false}) =>
      evaluateDocumentWithSummary(body, titled: titled).results;

  /// Evaluates a note once and exposes the same running total used by the
  /// `sum` and `total` aggregate names.
  ///
  /// With [titled], line 0 is the note's title. A title names the note, so a
  /// daily note titled "Today" gets no date beside it: the line shows no
  /// answer and adds nothing to a total. It is still read, so a variable it
  /// sets, as `rent = 1200` does, works on the lines below.
  DocumentEvaluation evaluateDocumentWithSummary(
    String body, {
    bool titled = false,
  }) {
    final scope = CalcScope(
      plainCurrency: _plainCurrency,
      rupees: registry.currency('INR'),
    );
    final evaluator = Evaluator(
      registry: registry,
      scope: scope,
      now: _now,
      timeZoneId: timeZoneId,
    );
    final results = <int, LineResult>{};
    final dates = <int>{};
    final unread = <int, String>{};
    final unanswered = <int, String>{};
    // The lines a later line carries on, which still show what they say.
    final carried = <int>{};
    final totalsAt = <int, bool>{};
    // The names lines without a colon gave, as `rent 1200` does.
    final plain = <String>{};
    final charges = _Charges();
    final pass = _memo.begin(body);
    final cover = _coverByTotal(pass.lines, titled: titled);

    for (var i = 0; i < pass.lines.length; i++) {
      final evaluated = _evaluateLine(pass, i, evaluator, scope, cover[i]);
      if (evaluated == null || (titled && i == 0)) continue;
      if (evaluated.leftOut case final why?) {
        unanswered[i] = why;
        continue;
      }
      results[i] = evaluated.result;
      if (evaluated.unread case final words?) {
        unread[i] = words;
        continue;
      }
      if (evaluated.result.value is DateTimeValue &&
          evaluated.node is! AssignNode) {
        dates.add(i);
      }
      // A total line adds up what is above it, so it marks what it left out
      // when it was read, not what lines below it add later.
      if (evaluated.result.isTotal && scope.runningSum != null) {
        totalsAt[i] =
            scope.leavesOut || unread.isNotEmpty || unanswered.isNotEmpty;
      }
      // Aggregate readouts, including conversions such as `total to usd`,
      // report the total without becoming another entry in it.
      if (!evaluated.isAggregateReadout) {
        // A line that builds on the ones above it counts in the total, in
        // the place of what it builds on. A list's bullet is not part of
        // that sum: `• + 50` carries on the line above, as `+ 50` does.
        final builds = _continuation(
          pass.lines[i].trim().replaceFirst(_listMarks, ''),
        );
        final carries = builds != _Builds.none && scope.prev != null;
        if (carries && builds != _Builds.onTop) {
          carried.addAll(scope.carryOn(i, all: builds == _Builds.onTotal));
        }
        // A tax line's tax is kept, so that no later tax is worked out on
        // it, and so is what it was worked out on, which the same tax does
        // not count again.
        if (evaluated.tax case (:final name, :final amount, :final base)?) {
          scope.addTax(name, amount, base);
          charges.taxes.add(i);
          charges.onTotal[name] = i;
        }
        var node = evaluated.node;
        if (_plainName(pass.lines[i], evaluated, scope, plain)
            case final name?) {
          scope[name] = evaluated.result.value;
          scope.markLabel(name);
          plain.add(name);
          node = AssignNode(name, node!, item: true);
        } else if (node case AssignNode(:final name)) {
          plain.remove(name);
        }
        if (node case AssignNode(:final name, :final value)) {
          charges.define(name, i, Contribution.namesIn(value));
        }
        scope.record(
          i,
          evaluated.result.value,
          _percentCharge(
                pass.lines[i],
                i,
                node,
                evaluated,
                evaluator,
                scope,
                charges,
              ) ??
              Contribution.of(
                node,
                evaluated.result.value,
                readsAggregate: evaluated.readsAggregate && !carries,
                owner: scope.liveOwner,
                valueOf: (name) => scope[name],
              ),
          counts: evaluated.counts,
        );
      }
    }
    _memo.end(pass);
    final totalLines = [
      for (final MapEntry(key: line, value: result) in results.entries)
        if (result.isTotal) line,
    ];
    final lastTotal = totalLines.isEmpty ? -1 : totalLines.reduce(math.max);
    final counted = {
      for (final entry in scope.counted)
        if (entry.line < lastTotal) entry.line,
    };
    final quiet = {
      for (final MapEntry(key: line, value: result) in results.entries)
        if (!result.calculates &&
            !dates.contains(line) &&
            !_scaled(pass.lines[line]) &&
            !counted.contains(line) &&
            !carried.contains(line) &&
            !unread.containsKey(line) &&
            !_givesAName(pass.lines[line]))
          line,
    };
    // With no total line, the note's own total adds what the note shows and
    // the money it states; a size that shows nothing adds nothing. A plain
    // number is money in a total of money, as `rent: 1200` under `5 lakh
    // INR` is, and adds nothing to any other.
    if (lastTotal < 0) {
      final dropped = {
        for (final line in quiet)
          if (results[line]!.value case QuantityValue(
            :final unit,
          ) when !unit.isCurrency)
            line,
      };
      if (!scope.totalsMoney) {
        dropped.addAll([
          for (final line in quiet)
            if (results[line]!.value is! QuantityValue) line,
        ]);
      }
      scope.drop(dropped);
      // A charge goes with the amounts it was worked out on, where the
      // total adds none of them.
      final left = {for (final entry in scope.counted) entry.line};
      scope.drop({
        for (final MapEntry(key: line, value: on) in charges.on.entries)
          if (on.any(dropped.contains) && !on.any(left.contains)) line,
      });
    }
    for (final line in quiet) {
      final result = results[line]!;
      results[line] = result._copy(count: result.count, shows: false);
    }
    // A plain number in a total of money is in the default currency, so
    // every line the total counts shows what it adds as that: `100` beside
    // `1.5 crore`, `x = 4` and `20% of 300` alike (KAP-894). A line the
    // total leaves out, as `x * 2` under `x = 10` is, keeps its plain
    // result.
    final home = scope.plainCurrency;
    final inHome = home != null && scope.totalsMoney ? home : null;
    if (inHome != null) {
      final inTotal = scope.counted.toSet();
      for (final line in [
        for (final entry in inTotal) entry.line,
        ...carried,
      ]) {
        final result = results[line];
        final adds = lastTotal < 0 && quiet.contains(line);
        if (result == null || !(result.shows || adds)) continue;
        if (result.value case NumberValue(:final value, :final decimals)) {
          results[line] = result
              ._as(QuantityValue(value, inHome, decimals))
              ._copy(count: result.count, shows: true);
        }
      }
      // A total line read before the first amount of money added up plain
      // numbers alone. Where each of them now shows in the default currency,
      // so does the total, as `total` under `Coffee: 12.40` does once
      // `Rs20` comes below it.
      bool Function(int line)? addedOnly;
      for (final line in totalsAt.keys) {
        final result = results[line]!;
        if (result.value case NumberValue(:final value, :final decimals)) {
          addedOnly ??= scope.addedOnly(inTotal, pass.lines.length);
          if (!addedOnly(line)) continue;
          results[line] = result._as(QuantityValue(value, inHome, decimals));
        }
      }
    }
    final notes = {
      ...scope.notes(),
      for (final MapEntry(key: line, value: words) in unread.entries)
        line: CountNote(
          "Not in the total: it can't read “$words” as a number",
          mark: true,
        ),
      for (final MapEntry(key: line, value: why) in unanswered.entries)
        line: CountNote('Not in the total: $why', mark: true),
    };
    final describe = switch (scope.runningSum) {
      null => null,
      final total => () => _describeTotal(scope.counted, total, notes, inHome),
    };
    notes.forEach((line, note) {
      final result = results[line];
      if (result != null) results[line] = result.withCount(note);
    });
    final leavesOut =
        scope.leavesOut || unread.isNotEmpty || unanswered.isNotEmpty;
    totalsAt.forEach((line, leftOut) {
      final result = results[line]!;
      final total = result.value;
      String hover() {
        final above = scope.countedAbove(
          line,
          shownIn: total is QuantityValue ? total.unit : null,
        );
        return _describeTotal(above.counted, total, {
          ...above.notes,
          for (final MapEntry(key: at, value: note) in notes.entries)
            if (at < line &&
                (unread.containsKey(at) || unanswered.containsKey(at)))
              at: note,
        }, inHome);
      }

      results[line] = result.withCount(CountNote.lazy(hover, mark: leftOut));
    });
    return DocumentEvaluation(
      results: Map<int, LineResult>.unmodifiable(results),
      total: results.values.any((result) => result.isTotal) || scope.countsOnly
          ? null
          : scope.runningSum,
      describeTotal: describe,
      totalLeavesOut: leavesOut,
      grouping: grouping,
    );
  }

  /// [evaluated] in rupees where [line] gives a plain amount in lakh or
  /// crore, as `1.5 crore` and `salary = 12 lakh` do (KAP-889): those count
  /// only rupees, so the line's answer is rupees, and so is the name it
  /// gives it, which makes `salary / 12` rupees too. Done while the line is
  /// traced, so a line read again gives its name rupees again. One lakh
  /// amount divided by another, as `2 lakh / 1 lakh` is, is a plain ratio.
  _EvaluatedLine _inRupees(
    _EvaluatedLine evaluated,
    String line,
    CalcScope scope,
  ) {
    final rupees = scope.rupees;
    if (rupees == null) return evaluated;
    if (evaluated.result.value case NumberValue(
      :final value,
      :final decimals,
    ) when _inLakhs(line, scope) && !_isRatio(evaluated.node)) {
      final amount = QuantityValue(value, rupees, decimals);
      if (evaluated.node case AssignNode(:final name)) scope[name] = amount;
      return evaluated.valued(amount);
    }
    return evaluated;
  }

  /// Whether [line] writes its amount in lakh or crore, which only rupees
  /// are counted in, so a plain amount on it is rupees. A word the note made
  /// a name, as `lakh = 7` does, is that name.
  static bool _inLakhs(String line, CalcScope scope) =>
      Lexer(line).tokenize().any(
        (token) =>
            token.type == TokenType.identifier &&
            rupeeScaleNames.contains(token.text.toLowerCase()) &&
            !scope.defines(token.text),
      );

  /// Whether [node] divides its lakh and crore amounts away, as
  /// `2 lakh / 1 lakh` and `50000 / 1 lakh * 100` do.
  static bool _isRatio(Node? node) => switch (_rupeePower(node)) {
    final power? => power < 1,
    null => false,
  };

  /// How many times [node] multiplies by an amount in lakh or crore, less
  /// the times it divides by one, or null where it has none.
  static int? _rupeePower(Node? node) {
    int? either(int? a, int? b) => a == null ? b : (b == null || a > b ? a : b);
    return switch (node) {
      RupeeScaledNode() => 1,
      BinaryNode(op: '*', :final left, :final right) => switch ((
        _rupeePower(left),
        _rupeePower(right),
      )) {
        (null, null) => null,
        (final a, final b) => (a ?? 0) + (b ?? 0),
      },
      BinaryNode(op: '/', :final left, :final right) => switch ((
        _rupeePower(left),
        _rupeePower(right),
      )) {
        (null, null) => null,
        (final a, final b) => (a ?? 0) - (b ?? 0),
      },
      BinaryNode(:final left, :final right) => either(
        _rupeePower(left),
        _rupeePower(right),
      ),
      UnaryNode(:final operand) ||
      PercentNode(:final operand) => _rupeePower(operand),
      AssignNode(:final value) ||
      ConvertNode(:final value) ||
      FormatNode(:final value) => _rupeePower(value),
      QuantityNode(:final magnitude) => _rupeePower(magnitude),
      CallNode(:final args) => args.map(_rupeePower).fold(null, either),
      _ => null,
    };
  }

  /// Whether [line] scales a number with a word, as `1.5 crore` and
  /// `5 lakh INR` do, or writes its amount in words, as `ten thousand
  /// rupees` and `das hazaar rupaye` do: what it counts as is not what is
  /// written, so it shows.
  static bool _scaled(String line) {
    if (Phrases.writesInWords(line)) return true;
    final tokens = [
      for (final token in Lexer(line).tokenize())
        if (token.type != TokenType.whitespace) token,
    ];
    for (var i = 1; i < tokens.length; i++) {
      if (tokens[i - 1].type == TokenType.number &&
          tokens[i].type == TokenType.identifier &&
          numberScaleNames.containsKey(tokens[i].text.toLowerCase())) {
        return true;
      }
    }
    return false;
  }

  /// Whether [line] gives a name its value with `=`, as `flights = 412` does.
  static bool _givesAName(String line) => Lexer(line).tokenize().any(
    (token) => token.type == TokenType.operator && token.text == '=',
  );

  /// The amounts, and the lines left out, that a total's hover names before it
  /// says how many more there are.
  static const _describedAmounts = 20;

  /// What a total of [counted] came to and how: how many amounts, in what
  /// unit, at which rates, then each amount, then the lines it could not
  /// join. A plain amount in a total of money is in [home], as its line
  /// shows it.
  String _describeTotal(
    List<CountedAmount> counted,
    CalcValue total,
    Map<int, CountNote> notes,
    Unit? home,
  ) {
    final unit = total is QuantityValue ? total.unit : null;
    final inHome = unit != null && unit.isCurrency ? home : null;
    String amount(CalcValue value) => ResultFormatter.display(
      switch (value) {
        NumberValue(:final value, :final decimals) when inHome != null =>
          QuantityValue(value, inHome, decimals),
        _ => value,
      },
      grouping: grouping,
      clock24: clock24,
    );
    final headline = [
      '${counted.length} ${counted.length == 1 ? 'amount' : 'amounts'}',
      if (unit != null) unit.format(),
    ].join(' · ');

    final converted = <String>{};
    final rates = <String>[];
    if (unit != null && unit.isCurrency) {
      for (final entry in counted) {
        final amount = entry.amount;
        if (amount is! QuantityValue) continue;
        final other = amount.unit;
        if (other == unit || !converted.add(other.format())) continue;
        final one = Arith.convert(QuantityValue(1, unit), other);
        final rate = (one as QuantityValue).value
            .toStringAsFixed(4)
            .replaceFirst(RegExp(r'\.?0+$'), '');
        rates.add('1 ${unit.format()} = $rate ${other.format()}');
      }
    }
    final conversion = rates.isEmpty
        ? null
        : '${converted.join(', ')} converted at ${rates.join(', ')}'
              '${ratesAsOf == null ? '' : ' (rates of $ratesAsOf)'}';

    String label(CountedAmount entry) => entry.name ?? 'line ${entry.line + 1}';
    final marked = [
      for (final MapEntry(key: line, value: note) in notes.entries)
        if (note.mark)
          'line ${line + 1} (${note.text.replaceFirst('Not in the total: ', '')})',
    ];
    final left = [
      ...marked.take(_describedAmounts),
      if (marked.length > _describedAmounts)
        'and ${marked.length - _describedAmounts} more',
    ];
    return [
      [headline, ?conversion].join(' · '),
      [
        for (final entry in counted.take(_describedAmounts))
          '${label(entry)} ${amount(entry.amount)}',
        if (counted.length > _describedAmounts)
          'and ${counted.length - _describedAmounts} more',
      ].join(', '),
      if (left.isNotEmpty) 'Not in the total: ${left.join(', ')}',
    ].join('\n');
  }

  /// True when the parsed expression only reads an aggregate, optionally
  /// converting it to another unit or currency for display.
  /// A variable the note named `sum` or `total` is its own value, not a
  /// readout, which is why [scope] is asked first.
  static bool _isAggregateReadout(Node node, CalcScope scope) => switch (node) {
    IdentifierNode() =>
      !scope.defines(node.name) &&
          aggregateNames.contains(node.name.toLowerCase()),
    ConvertNode() => _isAggregateReadout(node.value, scope),
    _ => false,
  };

  /// The readouts of the running total itself, as against `prev` or `avg`.
  static bool _isTotalReadout(Node node, CalcScope scope) => switch (node) {
    IdentifierNode() =>
      !scope.defines(node.name) &&
          const {'sum', 'total'}.contains(node.name.toLowerCase()),
    ConvertNode() => _isTotalReadout(node.value, scope),
    _ => false,
  };

  /// Line [index] of [pass]: an earlier reading of the same text where it
  /// holds in [scope], otherwise a fresh one, remembered for next time.
  /// [cover] is whether a total line closes the line's block.
  _EvaluatedLine? _evaluateLine(
    _Pass pass,
    int index,
    Evaluator evaluator,
    CalcScope scope,
    _Cover cover,
  ) {
    final reading = _memo.reuse(pass, index, scope, cover);
    if (reading != null) return reading.at(index);
    scope.beginTrace();
    var evaluated = _readLine(
      pass.lines[index],
      index,
      evaluator,
      scope,
      cover,
    );
    if (evaluated != null && scope.tracedReadsAggregate) {
      evaluated = evaluated.readingAggregate();
    }
    if (evaluated != null) {
      evaluated = _inRupees(evaluated, pass.lines[index], scope);
    }
    _memo.remember(pass, index, cover, scope.endTrace(), evaluated);
    return evaluated;
  }

  _EvaluatedLine? _readLine(
    String rawLine,
    int index,
    Evaluator evaluator,
    CalcScope scope,
    _Cover cover,
  ) {
    final prepared = _prepare(rawLine, scope);
    if (prepared == null) return null;
    final source = Phrases.spoken(prepared) ?? prepared;
    if (_charged(source, index, scope) case (:final line)) return line;

    final whole = _evaluateExpression(source, index, evaluator, scope);
    if (whole != null) {
      _keepColonNameALabel(source, scope);
      return whole;
    }
    final tokens = Lexer(source)
        .tokenize()
        .where((t) => t.isSignificant && t.type != TokenType.eof)
        .toList();
    if (_isSize(tokens)) return null;
    final assigned = _labelledAssignment(source, index, evaluator, scope);
    if (assigned != null) return assigned;
    final labelled =
        _explicitLabel(source, index, evaluator, scope) ??
        _countTimesPrice(source, index, evaluator, scope) ??
        _labelledArithmetic(source, index, evaluator, scope) ??
        _labelledAmount(source, index, evaluator, scope, cover: cover) ??
        _namedExpression(source, index, evaluator, scope);
    if (labelled == null) return _unreadAmount(prepared, index);
    // `Team sync: next friday` says when; only a line that is a date and
    // nothing else asks for one.
    return labelled.result.value is DateTimeValue ? null : labelled;
  }

  /// A line whose amount is in words it cannot read, as `pachpan thousand
  /// rupees`: it shows that the currency's amount is unknown, rather than
  /// read as one thousand.
  static _EvaluatedLine? _unreadAmount(String line, int index) {
    final unread = Phrases.unreadAmount(line);
    if (unread == null) return null;
    final text = switch (unread.currency) {
      final currency? => '? $currency',
      null => '?',
    };
    return _EvaluatedLine(
      result: LineResult(
        line: index,
        value: PhraseValue(text),
        text: text,
        copyText: text,
        unread: unread.word,
      ),
      isAggregateReadout: false,
      unread: unread.words,
    );
  }

  /// A line that reads the note's total, as `total`, `= sum` or
  /// `total in eur` do.
  static final _totalLine = RegExp(
    r'^=?\s*(?:total|sum)(?:\s+(?:in|to|as|into)\s+\S+)?\s*=?$',
    caseSensitive: false,
  );

  static final _listMarks = RegExp(r'^(?:[•◦▪☐☑]\s+)+');

  /// [line] without the bullets and boxes in front of it where what is left is
  /// a total line, so an item that says only that reads the total as a plain
  /// line does. A markdown task comes here as two marks.
  static String _unlistedTotal(String line) {
    final item = line.replaceFirst(_listMarks, '');
    return _totalLine.hasMatch(item) ? item : line;
  }

  /// For each line, whether a total line closes the block it is in: comes
  /// after it with no blank line between. With [titled], the line under the
  /// title starts a block, since the title is a heading of its own.
  static List<_Cover> _coverByTotal(
    List<String> lines, {
    required bool titled,
  }) {
    final cover = List.filled(lines.length, _Cover.none);
    var closed = false;
    for (var i = lines.length - 1; i >= 0; i--) {
      final line = _unlistedTotal(lines[i].trim());
      if (line.isEmpty) {
        closed = false;
        continue;
      }
      if (closed) {
        cover[i] = i == 0 || (titled && i == 1) || lines[i - 1].trim().isEmpty
            ? _Cover.top
            : _Cover.inside;
      }
      if (line.length <= 24 && _totalLine.hasMatch(line)) closed = true;
    }
    return cover;
  }

  /// `Subtotal Rent + Food`, a name and an expression with no colon: the same
  /// reading as `Subtotal: Rent + Food`. The name is one word of the note's
  /// own, not one already given with `=`, and the rest is a sum of names the
  /// note has defined. A sentence stays a sentence: any other word, or a line
  /// that is itself a sum (`Subtotal + Rent`), is left unread.
  _EvaluatedLine? _namedExpression(
    String source,
    int index,
    Evaluator evaluator,
    CalcScope scope,
  ) {
    if (source.contains(':') || source.contains('=')) return null;
    final tokens = Lexer(source)
        .tokenize()
        .where((t) => t.isSignificant && t.type != TokenType.eof)
        .toList();
    if (tokens.length < 3 || tokens.first.type != TokenType.identifier) {
      return null;
    }
    final name = tokens.first;
    if (name.text.contains(RegExp(r'[0-9]')) ||
        !_isOwnWord(name.text) ||
        !isAssignableName(name.text, ':') ||
        (scope.defines(name.text) && !scope.labels(name.text))) {
      return null;
    }
    final rest = source.substring(name.end).trimLeft();
    if (rest.isEmpty || _continues.hasMatch(rest)) return null;
    var referenced = false;
    var operates = false;
    for (final token in tokens.skip(1)) {
      if (token.type == TokenType.operator &&
          _sumOperators.contains(token.text)) {
        operates = true;
      }
      if (token.type != TokenType.identifier) continue;
      if (scope.defines(token.text)) {
        referenced = true;
        continue;
      }
      if (!calcKeywords.contains(token.text.toLowerCase())) return null;
    }
    if (!referenced || !operates) return null;

    final amount = _evaluateExpression(rest, index, evaluator, scope);
    if (amount == null || !_isAmount(amount.result.value)) return null;
    final before = scope[name.text];
    final wasLabel = before != null && scope.labels(name.text);
    final written = '${name.text}: $rest';
    final read = _evaluateExpression(written, index, evaluator, scope);
    if (read == null || !_isAmount(read.result.value)) {
      if (before == null) {
        scope.remove(name.text);
      } else {
        scope[name.text] = before;
        if (wasLabel) scope.markLabel(name.text);
      }
      return null;
    }
    _keepColonNameALabel(written, scope);
    return read;
  }

  static const _sumOperators = ['+', '-', '*', '/', '^', '×', '÷', '−'];

  static final _continues = RegExp(r'^[+\-*/^×÷−]');

  /// Reads `mailboxes = domains * 5 mail boxes` or `fee: $2/mailbox`: an
  /// assignment whose value carries the same words [_labelledArithmetic] and
  /// [_labelledAmount] already read on a line of their own.
  ///
  /// Those readings only ever saw whole lines, so a value that was fine alone
  /// failed as soon as it was given a name, and then so did every later line
  /// that used the name. Here the name stays put, the words are read out of
  /// the value alone, and the result is bound exactly as a plain assignment
  /// would be.
  _EvaluatedLine? _labelledAssignment(
    String source,
    int index,
    Evaluator evaluator,
    CalcScope scope,
  ) {
    final tokens = Lexer(source)
        .tokenize()
        .where((t) => t.isSignificant && t.type != TokenType.eof)
        .toList();
    if (tokens.length < 3) return null;
    final name = tokens[0];
    final assign = tokens[1];
    // The same heads the parser takes as an assignment.
    if (name.type != TokenType.identifier ||
        assign.type != TokenType.operator ||
        !isAssignableName(name.text, assign.text)) {
      return null;
    }

    // A colon also ends a label, `Milk: 2 bottles`, which shows its amount
    // and names nothing; making `Milk` a variable would stop it labelling
    // `Milk powder $8` further down. There only a value that works something
    // out is a definition, as `fee: $2/mailbox` is.
    if (assign.text == ':' && !_computes(tokens.sublist(2), scope)) {
      return null;
    }

    final head = source.substring(0, assign.end);
    final value = source.substring(assign.end);
    // Each reading evaluates `name = …`, which gives the name a value even
    // when the reading then refuses what it got: `n = Room 12` is a bare
    // number, not an amount. Unless one of them keeps its answer, the name
    // goes back to what it was.
    final before = scope[name.text];
    final wasLabel = before != null && scope.labels(name.text);
    final read =
        _countTimesPrice(value, index, evaluator, scope, head: head) ??
        _labelledArithmetic(value, index, evaluator, scope, head: head) ??
        _labelledAmount(value, index, evaluator, scope, head: head);
    if (read == null || read.leftOut != null) {
      if (before == null) {
        scope.remove(name.text);
      } else {
        scope[name.text] = before;
        if (wasLabel) scope.markLabel(name.text);
      }
    }
    return read;
  }

  /// `rent: 1200` gives `rent` a value later lines can use, as `rent / 4`,
  /// and is a label too: the colon only states the amount. So the word stays
  /// free to label a later line, `rent 1200`, as it would be had the colon
  /// line never been written. A value that works something out, `fee: $2 x 3`,
  /// makes a definition, and its word means the variable from then on.
  void _keepColonNameALabel(String source, CalcScope scope) {
    if (!source.contains(':')) return;
    final tokens = Lexer(source)
        .tokenize()
        .where((t) => t.isSignificant && t.type != TokenType.eof)
        .toList();
    if (tokens.length < 3 ||
        tokens[0].type != TokenType.identifier ||
        tokens[1].type != TokenType.operator ||
        tokens[1].text != ':' ||
        !isAssignableName(tokens[0].text, ':') ||
        _computes(tokens.sublist(2), scope)) {
      return;
    }
    scope.markLabel(tokens[0].text);
  }

  /// Whether [tokens], the value of an assignment, work something out rather
  /// than state one amount: an operator after the first token, the letter x
  /// between amounts, or a name the note has defined.
  bool _computes(List<Token> tokens, CalcScope scope) {
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      // A sign in front of the amount is part of it, and a colon between
      // numbers is a time or a ratio.
      if (token.type == TokenType.operator &&
          i > 0 &&
          const ['+', '-', '*', '/', '^', '×', '÷', '−'].contains(token.text)) {
        return true;
      }
      if (token.type == TokenType.identifier && scope.defines(token.text)) {
        return true;
      }
      if (_isTimesLetter(token, i + 1 < tokens.length ? tokens[i + 1] : null)) {
        return true;
      }
    }
    return false;
  }

  /// Reads the value to the right of an explicit label boundary.
  ///
  /// A colon is a promise from the writer that the left side is a name and
  /// the right side is the amount: `Solar system: 12000rs`. That is stronger
  /// evidence than the word-order heuristics used for unpunctuated lines, so
  /// model numbers and other digits in the label must never leak into the
  /// answer. Single-name labels such as `budget: 120` are parsed first as
  /// assignments and keep defining a reusable variable.
  ///
  /// The first equals sign makes the same promise once more than a name
  /// stands before it, so `looker connector = 29 usd` reads as
  /// `looker connector: 29 usd` does and names nothing. A single name before
  /// it is an assignment, read before this. Colons are tried first, so
  /// `Q1: revenue = 1000` still defines `revenue`.
  ///
  /// Work from the rightmost colon so nested descriptions such as
  /// `Quote 7: panels: 12000rs` still select the final value. A colon joining
  /// two adjacent numbers is time/ratio punctuation (`12:30`, `1:2`), not a
  /// label boundary.
  _EvaluatedLine? _explicitLabel(
    String source,
    int index,
    Evaluator evaluator,
    CalcScope scope,
  ) {
    final tokens = Lexer(source)
        .tokenize()
        .where((t) => t.isSignificant && t.type != TokenType.eof)
        .toList();
    final equals = tokens.indexWhere(
      (token) => token.type == TokenType.operator && token.text == '=',
    );
    final boundaries = [
      for (var i = tokens.length - 2; i > 0; i--)
        if (tokens[i].type == TokenType.operator && tokens[i].text == ':') i,
      if (equals > 1 && equals < tokens.length - 1) equals,
    ];
    for (final i in boundaries) {
      final boundary = tokens[i];
      final before = tokens[i - 1];
      final after = tokens[i + 1];
      final joinsNumbers =
          before.type == TokenType.number &&
          after.type == TokenType.number &&
          before.end == boundary.start &&
          boundary.end == after.start;
      if (joinsNumbers) continue;

      final hasLabel = tokens
          .take(i)
          .any((token) => _isExplicitLabelToken(token, scope));
      if (!hasLabel) continue;

      final right = source.substring(boundary.end).trim();
      if (right.isEmpty) continue;
      final evaluated =
          _evaluateExpression(right, index, evaluator, scope) ??
          _countTimesPrice(right, index, evaluator, scope) ??
          _labelledArithmetic(right, index, evaluator, scope) ??
          _labelledAmount(right, index, evaluator, scope);
      if (evaluated != null) return evaluated;
    }
    return null;
  }

  /// Explicit labels may contain ordinary prose, product codes and model
  /// numbers. A recognised calculator name is deliberately not enough on its
  /// own: `2:3` and `subtotal:2` either have another meaning or were already
  /// handled by the complete-expression parser.
  bool _isExplicitLabelToken(Token token, CalcScope scope) {
    if (token.type == TokenType.unknown) return true;
    if (token.type != TokenType.identifier) return false;
    return !scope.defines(token.text) && _isOwnWord(token.text);
  }

  /// Whether [word] means nothing to the calculator, so a note can make it
  /// a name of its own.
  bool _isOwnWord(String word) {
    final name = word.toLowerCase();
    return !calcKeywords.contains(name) &&
        !aggregateNames.contains(name) &&
        !mathConstants.contains(name) &&
        !temporalNames.contains(name) &&
        !booleanLiterals.contains(name) &&
        !functionNames.contains(name) &&
        !registry.isUnit(name);
  }

  _EvaluatedLine? _evaluateExpression(
    String source,
    int index,
    Evaluator evaluator,
    CalcScope scope,
  ) {
    try {
      final temporal = _temporal.evaluate(source);
      if (temporal != null) {
        scope.markUnrepeatable();
        return _EvaluatedLine(
          result: LineResult(
            line: index,
            value: temporal,
            text: ResultFormatter.display(
              temporal,
              grouping: grouping,
              clock24: clock24,
            ),
            copyText: ResultFormatter.copy(temporal, clock24: clock24),
            grouping: grouping,
            calculates: temporal is! DateTimeValue,
          ),
          isAggregateReadout: false,
        );
      }
      Node parse(String text) => Parser(
        text,
        registry: registry,
        isBound: (name) =>
            !unitConfigurationNames.contains(name.toLowerCase()) &&
            scope.defines(name),
      ).parseLine();
      final phrase = _phrases.read(source, (text) {
        try {
          return evaluator.evaluateLine(parse(text));
        } on CalcError {
          return null;
        }
      }, usesClock: scope.markUnrepeatable);
      if (phrase != null) {
        return _EvaluatedLine(
          result: LineResult(
            line: index,
            value: phrase,
            text: ResultFormatter.display(phrase, grouping: grouping),
            copyText: ResultFormatter.copy(phrase),
            grouping: grouping,
            calculates: true,
          ),
          isAggregateReadout: false,
        );
      }
      final node = parse(source);
      final value = evaluator.evaluateLine(node);
      // Shown in the device's zone, a date reads the zone as it is written.
      if (value is DateTimeValue && value.timeZoneId == null) {
        scope.markUnrepeatable();
      }
      return _EvaluatedLine(
        result: LineResult(
          line: index,
          value: value,
          text: ResultFormatter.display(
            value,
            grouping: grouping,
            clock24: clock24,
          ),
          copyText: ResultFormatter.copy(value, clock24: clock24),
          grouping: grouping,
          isTotal: _isTotalReadout(node, scope),
          calculates: _calculates(node),
        ),
        isAggregateReadout: _isAggregateReadout(node, scope),
        node: node,
      );
    } on CalcError {
      return null;
    } catch (_) {
      // A malformed line is a line the user is still typing, not an error.
      return null;
    }
  }

  /// Whether [node] works something out rather than states one value: a
  /// signed number, an amount, a percentage or a name read alone does not,
  /// except the note's running total.
  static bool _calculates(Node node) => switch (node) {
    NumberNode() => false,
    IdentifierNode(:final name) => aggregateNames.contains(name.toLowerCase()),
    QuantityNode(:final magnitude) => _calculates(magnitude),
    PercentNode(:final operand) => _calculates(operand),
    UnaryNode(:final op, :final operand) =>
      !const ['-', '+', '−'].contains(op) || _calculates(operand),
    AssignNode(:final value) => _calculates(value),
    BinaryNode() ||
    CallNode() ||
    ConvertNode() ||
    FormatNode() ||
    AsPercentOfNode() ||
    SolvePercentNode() => true,
  };

  /// Reads `Design 4 x €450`, `Hotel 9 nights × €128`, `40 photos at
  /// $3.50`, `12h @ $80` or `3 tickets $20 each`: a count times a price,
  /// after a label or none, as [CountPrice] finds it. The answer is money,
  /// the price of that many, whatever the count counts.
  ///
  /// Tried before [_labelledArithmetic] and [_labelledAmount], which read
  /// only the price of such a line, or nothing. A line with a count and a
  /// price this cannot work out into money, or whose count is the side of
  /// a size, `Tiles 60 x 60 cm × €25`, shows no answer and is left out of
  /// the total, marked, rather than counted as its price alone. A number
  /// that names something, `Room 4 at €90`, is no count, and the line is
  /// read as it would be without this.
  ///
  /// [head] is as for [_labelledAmount].
  _EvaluatedLine? _countTimesPrice(
    String source,
    int index,
    Evaluator evaluator,
    CalcScope scope, {
    String head = '',
  }) {
    final tokens = Lexer(source)
        .tokenize()
        .where((t) => t.isSignificant && t.type != TokenType.eof)
        .toList();
    final found = countTimesPrice(
      tokens,
      registry,
      isBound: (name) => scope.defines(name) && !scope.labels(name),
    );
    if (found == null) return null;
    if (!found.sized) {
      final text = found.text(source, tokens);
      final evaluated =
          _evaluateExpression('$head$text', index, evaluator, scope) ??
          _labelledArithmetic(text, index, evaluator, scope, head: head);
      if (evaluated != null &&
          evaluated.result.value.kind == ResultKind.currency) {
        return evaluated;
      }
    }
    return _EvaluatedLine.leftOut(
      index,
      "it can't tell how many times to count the price",
    );
  }

  /// The count and price in [tokens], the significant tokens of a line or
  /// of what follows its colon, that the note reads as a count times a
  /// price: [CountPrice.find]'s, after words that label them or none. A
  /// number that names something, `Room 4 at €90` or `RS-232 x $5`, is no
  /// count. [isBound] tells a name the note gave a value of its own. Shared
  /// with the highlighter, so the word read as "times" is the word coloured.
  static CountPrice? countTimesPrice(
    List<Token> tokens,
    UnitRegistry registry, {
    required bool Function(String name) isBound,
  }) {
    final found = CountPrice.find(tokens, registry, isBound: isBound);
    if (found == null ||
        !_countLabel(
          tokens.take(found.start),
          isBound,
          bare: found.bare,
          spoken:
              tokens[found.sign].type != TokenType.operator &&
              tokens[found.sign].text.toLowerCase() != 'x',
        ) ||
        writesNumberedName(tokens, found.start - 1, registry, isBound) ||
        writesNumberedName(tokens, found.start - 2, registry, isBound)) {
      return null;
    }
    return found;
  }

  /// Whether [prefix], the words before a count and its price, label them:
  /// words, numbers and the marks of a list, none of them the calculator's
  /// own nor an amount. Before a number alone, the last word must not make
  /// it a place in a sequence or a date, as `Room 4` and `Nov 27` do, and
  /// where the price follows a word, [spoken], `at`, `@` or `each`, it must
  /// name things in the plural, `Photos 40 @ $3.50`: after one thing,
  /// `Apt 4 at €1,200`, the number is its name.
  static bool _countLabel(
    Iterable<Token> prefix,
    bool Function(String name) isBound, {
    required bool bare,
    required bool spoken,
  }) {
    Token? last;
    for (final token in prefix) {
      switch (token.type) {
        case TokenType.identifier:
          final name = token.text.toLowerCase();
          if (isBound(token.text) ||
              aggregateNames.contains(name) ||
              mathConstants.contains(name) ||
              temporalNames.contains(name) ||
              booleanLiterals.contains(name) ||
              functionNames.contains(name) ||
              calcKeywords.contains(name)) {
            return false;
          }
          last = token;
        case TokenType.operator:
          if (!const ['-', '−', ':'].contains(token.text)) return false;
          last = null;
        case TokenType.currencySymbol:
        case TokenType.percent:
          return false;
        default:
          last = null;
      }
    }
    if (!bare || last == null) return true;
    final word = last.text.toLowerCase();
    return !_notAmountLabel(word) && (!spoken || _plural(word));
  }

  /// Whether [word] names more than one thing: `photos`, `people`, not
  /// `apt`, `bus` or `glass`.
  static bool _plural(String word) =>
      _plurals.contains(word) ||
      (word.length > 3 && word.endsWith('s') && !word.endsWith('ss'));

  static const _plurals = {'people', 'children', 'men', 'women'};

  /// Reads `Coffee $4.50`, `Run 5 km`, or `Model 7 inverter 850 usd`: a
  /// human label followed by an amount that says what it is.
  ///
  /// Only tried once the line has failed to parse whole, and only a suffix
  /// carrying a currency or a unit is accepted. A bare trailing number is
  /// refused on purpose — `Room 12` and `Chapter 4` are the same shape as
  /// `Lunch 12`, and nothing in the text distinguishes them. The unit or
  /// currency is the user saying which one they meant.
  ///
  /// Digits and punctuation are allowed inside the label because product
  /// names and capacities routinely contain them. Operators are not: that
  /// keeps an invalid `2 + + 3 usd` from being rescued as `3 usd`. The other
  /// order, `12 mangoes`, is handled by [_labelledArithmetic].
  ///
  /// [head] is an assignment the amount is given to, `name =`, kept in front
  /// of whatever is evaluated.
  ///
  /// A sum after a label, `food 300 + 50`, is worked out wherever it is, as
  /// `food: 300 + 50` is. The one place a bare trailing number is taken is a
  /// block a total line closes, [cover]: there `rent 1200` above `total` is
  /// an amount in the list. Either way a label that ends the way a sentence,
  /// a date or a numbering does, `Meeting at 3`, `Nov 27`, `Chapter 12`, is
  /// refused.
  _EvaluatedLine? _labelledAmount(
    String source,
    int index,
    Evaluator evaluator,
    CalcScope scope, {
    String head = '',
    _Cover cover = _Cover.none,
  }) {
    final tokens = Lexer(source)
        .tokenize()
        .where((t) => t.isSignificant && t.type != TokenType.eof)
        .toList();
    if (tokens.length < 2) return null;

    for (var i = tokens.length - 1; i > 0; i--) {
      if (!_couldStartAmount(
        tokens[i],
        i + 1 < tokens.length ? tokens[i + 1] : null,
      )) {
        continue;
      }
      if (!_safeLabelPrefix(tokens.take(i), scope)) continue;
      // `RS-232 cable`: the number is the name's, not an amount after it.
      if (writesNumberedName(tokens, i - 1, registry, scope.defines) ||
          writesNumberedName(tokens, i - 2, registry, scope.defines)) {
        continue;
      }
      final evaluated =
          _evaluateExpression(
            '$head${source.substring(tokens[i].start)}',
            index,
            evaluator,
            scope,
          ) ??
          _share(source, tokens, i, index, evaluator, scope, head: head);
      if (evaluated == null) continue;
      final kind = evaluated.result.value.kind;
      if (kind == ResultKind.currency || kind == ResultKind.unit) {
        return evaluated;
      }
      if ((cover != _Cover.none || evaluated.result.calculates) &&
          evaluated.result.value is NumberValue &&
          _namesAnAmount(
            tokens,
            i,
            scope,
            heading: cover == _Cover.top,
            calculates: evaluated.result.calculates,
          )) {
        return evaluated;
      }
    }
    return null;
  }

  /// `$1200/3 people` from [at] in [tokens]: a price shared out among a
  /// number of something the calculator doesn't know, which is that price
  /// divided by the number. `$120 / 3 months`, over a unit, is a rate and
  /// read as one elsewhere.
  _EvaluatedLine? _share(
    String source,
    List<Token> tokens,
    int at,
    int index,
    Evaluator evaluator,
    CalcScope scope, {
    required String head,
  }) {
    if (tokens[at].type != TokenType.currencySymbol ||
        at + 4 >= tokens.length ||
        tokens[at + 1].type != TokenType.number ||
        !_isPerOperator(tokens[at + 2]) ||
        tokens[at + 2].type != TokenType.operator ||
        tokens[at + 3].type != TokenType.number ||
        !tokens.skip(at + 4).every((token) => _isLabelWord(token, scope))) {
      return null;
    }
    final evaluated = _evaluateExpression(
      '$head${source.substring(tokens[at].start, tokens[at + 3].end)}',
      index,
      evaluator,
      scope,
    );
    return evaluated?.result.value.kind == ResultKind.currency
        ? evaluated
        : null;
  }

  /// Whether the words before [at] in [tokens] name the amount from [at]
  /// on: only words before it, the last of them none that would make the
  /// number a time, a date or a place in a sequence. The amount is a plain
  /// number, or with [calculates] a sum worked out from numbers, as
  /// `food 300 + 50` is.
  bool _namesAnAmount(
    List<Token> tokens,
    int at,
    CalcScope scope, {
    required bool heading,
    required bool calculates,
  }) {
    if ((tokens[at].type != TokenType.number &&
            !(calculates && tokens[at].type == TokenType.lparen)) ||
        (heading && _isThisYearish(tokens[at].text, scope))) {
      return false;
    }
    for (final token in tokens.skip(at)) {
      if (token.type != TokenType.number &&
          token.type != TokenType.identifier &&
          !(calculates &&
              const [
                TokenType.operator,
                TokenType.percent,
                TokenType.lparen,
                TokenType.rparen,
              ].contains(token.type))) {
        return false;
      }
    }
    // A dash or a slash written tight between two numbers, `10-20`,
    // `555-1234`, `12/25` or `4/5`, is a range, a phone number, a date or a
    // score after a label, not a sum to count.
    for (var i = at; calculates && i + 2 < tokens.length; i++) {
      final (from, dash, to) = (tokens[i], tokens[i + 1], tokens[i + 2]);
      if (from.type == TokenType.number &&
          dash.type == TokenType.operator &&
          const ['-', '−', '–', '/'].contains(dash.text) &&
          to.type == TokenType.number &&
          from.end == dash.start &&
          dash.end == to.start) {
        return false;
      }
    }
    Token? last;
    for (final token in tokens.take(at)) {
      if (token.type == TokenType.identifier &&
          !token.text.contains(RegExp(r'[0-9]')) &&
          token.text.contains(RegExp(r'\p{L}', unicode: true))) {
        last = token;
      } else if (token.type != TokenType.operator ||
          !const ['-', '−'].contains(token.text)) {
        return false;
      }
    }
    return last != null && !_notAmountLabel(last.text.toLowerCase());
  }

  /// Last words of a label that make the number after it something other
  /// than an amount: a time or a date (`at 3`, `Nov 27`, `Monday 4`), or a
  /// place in a sequence (`Chapter 12`, `Room 4`).
  static bool _notAmountLabel(String word) =>
      _sequenceWords.contains(word) || _dateWord.hasMatch(word);

  /// Whether [text] is a year within five of this one, which on the first
  /// line of a block is a heading, `Goa trip 2026`, rather than an amount.
  /// `rent 2000` there, and any amount further down, is still read. The
  /// answer moves with the clock, so the line is not remembered.
  bool _isThisYearish(String text, CalcScope scope) {
    if (!RegExp(r'^[0-9]{4}$').hasMatch(text)) return false;
    scope.markUnrepeatable();
    return (int.parse(text) - _now().year).abs() <= 5;
  }

  static final _sequenceWords =
      ('at on by in from to until till since before after around about for of '
              'chapter page room step day week month year part version item '
              'line no number level floor seat table gate platform row round '
              'phase episode season lesson section scene question')
          .split(' ')
          .toSet();

  static final _dateWord = RegExp(
    r'^(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|'
    r'aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?|'
    r'mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:rs?(?:day)?)?|'
    r'fri(?:day)?|sat(?:urday)?|sun(?:day)?)$',
  );

  static bool _couldStartAmount(Token token, Token? next) {
    if (token.type == TokenType.number || token.type == TokenType.lparen) {
      return true;
    }
    if (token.type == TokenType.currencySymbol) {
      return next != null &&
          (next.type == TokenType.number ||
              next.type == TokenType.lparen ||
              (next.type == TokenType.operator && next.text == '-'));
    }
    return token.type == TokenType.operator &&
        const ['-', '−'].contains(token.text) &&
        next != null &&
        (next.type == TokenType.number ||
            next.type == TokenType.currencySymbol ||
            next.type == TokenType.lparen);
  }

  bool _safeLabelPrefix(Iterable<Token> prefix, CalcScope scope) {
    var hasWord = false;
    for (final token in prefix) {
      switch (token.type) {
        case TokenType.identifier:
          final name = token.text.toLowerCase();
          if ((scope.defines(token.text) && !scope.labels(token.text)) ||
              aggregateNames.contains(name) ||
              mathConstants.contains(name) ||
              temporalNames.contains(name) ||
              booleanLiterals.contains(name) ||
              functionNames.contains(name) ||
              calcKeywords.contains(name)) {
            return false;
          }
          hasWord = true;
        case TokenType.operator:
          // Hyphens belong naturally in model names (`Model-7`). Every other
          // operator is evidence that the discarded prefix was arithmetic.
          if (!const ['-', '−'].contains(token.text)) return false;
        case TokenType.currencySymbol:
        case TokenType.percent:
          return false;
        case TokenType.number:
        case TokenType.lparen:
        case TokenType.rparen:
        case TokenType.comma:
        case TokenType.unknown:
          break;
        case TokenType.comment:
        case TokenType.whitespace:
        case TokenType.eof:
          break;
      }
    }
    return hasWord;
  }

  /// Reads a line whose numbers carry words naming what they count:
  /// `12 mangoes`, `20 domains * 2`, `$2/mailbox`.
  ///
  /// The mirror of [_labelledAmount], and safe where that one needs a unit to
  /// be safe. Word order carries the meaning: a line that *opens* with a word
  /// is naming something — `Room 12`, `Chapter 4`, `iPhone 15` — while one
  /// that opens with an amount is stating a quantity. So the first word of the
  /// line has to be one the calculator already understands.
  ///
  /// After that the labels are simply taken out and what remains is evaluated
  /// as ordinary arithmetic. A label only counts as a label where it can only
  /// be one: directly after an amount, or after another label already dropped.
  /// That single rule is what separates `12 mangoes` from `10 min break` — in
  /// the first the word follows a bare number and is what the number counts,
  /// in the second it follows a unit that has already said what the amount is,
  /// and everything after that is prose. It is also what keeps `12 + mangoes`
  /// out: a word after an operator is an operand, and an operand nobody has
  /// defined is a line still being typed rather than a line about mangoes.
  ///
  /// `$2/mailbox` is the one shape that needs more than that. The label is the
  /// thing the rate is *per*, so the divide belongs to it and goes too, and
  /// what is left is the amount — which is what someone writing a price per
  /// mailbox means by it. A rate over something the calculator does know,
  /// `$120 / 3 months`, is untouched and stays a rate.
  ///
  /// [head] is as for [_labelledAmount].
  _EvaluatedLine? _labelledArithmetic(
    String source,
    int index,
    Evaluator evaluator,
    CalcScope scope, {
    String head = '',
  }) {
    final tokens = Lexer(source)
        .tokenize()
        .where((t) => t.isSignificant && t.type != TokenType.eof)
        .toList();
    if (tokens.length < 2) return null;
    // Named, not counted.
    if (_isLabelWord(tokens.first, scope)) return null;

    final dropped = <int>{};
    for (var i = 1; i < tokens.length; i++) {
      if (!_isLabelWord(tokens[i], scope)) continue;
      // `2 x 3 widgets`: the parser reads that x as a multiplication sign, so
      // taking it out as a label here would leave two numbers side by side and
      // lose the line. See Parser's own rule for the shape.
      if (_isTimesLetter(
        tokens[i],
        i + 1 < tokens.length ? tokens[i + 1] : null,
      )) {
        continue;
      }
      if (_statesAnAmount(tokens[i - 1], dropped.contains(i - 1))) {
        dropped.add(i);
        continue;
      }
      // `$2/mailbox`, `$2 per mailbox`.
      final over = i - 1;
      if (over > 0 &&
          _isPerOperator(tokens[over]) &&
          _statesAnAmount(tokens[over - 1], dropped.contains(over - 1))) {
        dropped
          ..add(over)
          ..add(i);
      }
    }
    if (dropped.isEmpty) return null;
    // `15 x Clips(25mm)`: with the words gone, the bracket would sit against
    // the count and multiply it, which nobody wrote.
    for (var i = 1; i < tokens.length; i++) {
      if (tokens[i].type == TokenType.lparen && dropped.contains(i - 1)) {
        return null;
      }
    }

    final evaluated = _evaluateExpression(
      '$head${_withoutTokens(source, tokens, dropped)}',
      index,
      evaluator,
      scope,
    );
    if (evaluated == null) return null;
    // A comparison that happens to be followed by words is not a quantity.
    final kind = evaluated.result.value.kind;
    if (kind == ResultKind.boolean || kind == ResultKind.other) return null;
    return evaluated.counting();
  }

  /// Whether [token] is the end of something with an amount in it, and so
  /// something a following word could be naming.
  static bool _statesAnAmount(Token token, bool wasDropped) =>
      wasDropped ||
      token.type == TokenType.number ||
      token.type == TokenType.percent ||
      token.type == TokenType.currencySymbol;

  static bool _isTimesLetter(Token token, Token? next) =>
      token.type == TokenType.identifier &&
      token.text.toLowerCase() == 'x' &&
      next != null &&
      (next.type == TokenType.number ||
          next.type == TokenType.currencySymbol ||
          next.type == TokenType.lparen);

  static bool _isPerOperator(Token token) =>
      (token.type == TokenType.operator &&
          (token.text == '/' || token.text == '÷')) ||
      (token.type == TokenType.identifier && token.text.toLowerCase() == 'per');

  /// [source] with the given tokens cut out, spacing preserved so the offsets
  /// of everything kept still read the same way.
  static String _withoutTokens(
    String source,
    List<Token> tokens,
    Set<int> dropped,
  ) {
    final buffer = StringBuffer();
    var cursor = 0;
    for (final i in dropped.toList()..sort()) {
      buffer.write(source.substring(cursor, tokens[i].start));
      cursor = tokens[i].end;
    }
    buffer.write(source.substring(cursor));
    return buffer.toString();
  }

  /// True for a word the calculator can make nothing of, and so can read as
  /// part of a label.
  bool _isLabelWord(Token token, CalcScope scope) {
    if (token.type != TokenType.identifier) return false;
    // A word with a digit in it is a code, a model or a run-together sum —
    // `2x3` lexes as `2` and `x3` — and none of those are what a number
    // counts. Reading them as labels answered `2x3` with 2, which is a wrong
    // answer where saying nothing was available.
    if (token.text.contains(RegExp(r'[0-9]'))) return false;
    final name = token.text.toLowerCase();
    return !scope.defines(token.text) &&
        !calcKeywords.contains(name) &&
        !aggregateNames.contains(name) &&
        !mathConstants.contains(name) &&
        !booleanLiterals.contains(name) &&
        !functionNames.contains(name) &&
        !registry.isUnit(name);
  }

  /// Decides whether a line is worth evaluating, and rewrites the couple of
  /// shorthands that are easier to handle before parsing than during it.
  ///
  /// Returns null for lines that should stay plain text.
  String? _prepare(String rawLine, CalcScope scope) {
    var line = _unlistedTotal(rawLine.trim());
    if (line.isEmpty) return null;
    // A list item is not arithmetic, but one that gives a name its value,
    // `• rent = 1200`, gives it to the lines below as a line of its own does.
    // One that continues the line above, `• + 50`, is that continuation:
    // the bullet is the list, and the plus is the sum.
    final item = line.replaceFirst(_listMarks, '');
    if (item != line &&
        (_assigns(item) || _continuation(item) != _Builds.none)) {
      line = item;
    }
    // Full-line comments must be dismissed before the leading-operator
    // continuation below. Otherwise `// note` begins with `/` and can be
    // rewritten as `prev // note`, accidentally repeating the prior result.
    if (line.startsWith('//') || line.startsWith('#')) return null;

    // A leading `=` is how many people start a calculation out of habit.
    if (line.startsWith('=') && !line.startsWith('==')) {
      line = line.substring(1).trim();
    }
    // A trailing `=` is the same habit from the other end.
    if (line.endsWith('=') && !line.endsWith('==')) {
      line = line.substring(0, line.length - 1).trim();
    }
    if (line.isEmpty) return null;

    // A line starting with an operator continues the one above it, so a
    // column of `+ 12` reads as a running tally. A percentage, `+ 20% VAT`
    // or `- 10% discount`, is of the total so far. Only such
    // a line asks about the line above, so that no other line depends on it.
    switch (_continuation(line)) {
      case _Builds.onLine when scope.prev != null:
        line = 'prev $line';
      case _Builds.onTotal when scope.prev != null:
        // `+ 9% CGST` names a tax, which [_charged] works out on the total
        // without the taxes in it, where there is a total.
        if (!_isTax(line) || scope.runningSum == null) {
          line = '${_isTax(line) ? 'prev' : 'total'} $line';
        }
      default:
        break;
    }

    return _looksLikeMath(line, scope.defines) ? line : null;
  }

  /// How [line], trimmed, builds on the lines above it: a line that starts
  /// with an operator, `+ 12` or `× 12`, carries on the line above, and one
  /// that adds or takes off a percentage, `+ 20% VAT` or `− 10% discount`,
  /// carries on the total so far. A tax, a tip or a discount written as a
  /// percentage with no sign, `VAT 20%`, is added on top of it.
  static _Builds _continuation(String line) {
    if (line.length < 2) return _Builds.none;
    final first = line[0];
    final rest = line.substring(1).trimLeft();
    // `- 1 x 100A isolator` is an item of a list written out, and `-5` a
    // number below zero: only a percentage carries on after a minus.
    if (first == '-' || first == '−') {
      return line[1].trim().isEmpty && _percent.hasMatch(rest)
          ? _Builds.onTotal
          : _Builds.none;
    }
    if (!const ['+', '*', '/', '^', '×', '÷'].contains(first)) {
      return line.contains('%') && _charge.hasMatch(line)
          ? _Builds.onTop
          : _Builds.none;
    }
    return first == '+' && _percent.hasMatch(rest)
        ? _Builds.onTotal
        : _Builds.onLine;
  }

  static final _percent = RegExp(r'^[0-9]+(?:\.[0-9]+)?\s*%');

  static const _taxWords = 'vat|gst|cgst|sgst|igst|hst|pst|qst|sales tax|tax';

  static const _chargeWords = '$_taxWords|service charge|service|tip|discount';

  /// `VAT 20%`, `20% GST`, `Discount 10%`, `+ 9% CGST`, as a list item or
  /// not.
  static final _charge = RegExp(
    '^(?:[•◦▪☐☑]\\s+)?(?:([+\\-−])\\s*)?'
    '(?:($_chargeWords)\\s+([0-9]+(?:\\.[0-9]+)?)\\s*%|'
    '([0-9]+(?:\\.[0-9]+)?)\\s*%\\s+($_chargeWords))\$',
    caseSensitive: false,
  );

  static final _tax = RegExp('^(?:$_taxWords)\$', caseSensitive: false);

  /// Whether [line] adds or takes off a tax it names, `+ 9% CGST`.
  static bool _isTax(String line) {
    final match = _charge.firstMatch(line);
    return match != null && _tax.hasMatch(match[2] ?? match[5]!);
  }

  /// A tax, a tip or a discount as a percentage under a price. With no sign,
  /// `VAT 20%`, the line is the tax on everything above it, which the total
  /// takes in, or for a discount what it takes off; read only where the
  /// total so far is money. With a sign, `+ 9% CGST`, it is the total so far
  /// with the tax added. A tax is never worked out on another tax, and the
  /// same tax never counts an amount twice: its base is the total so far
  /// less the taxes in it and what lines of the same tax above it took. A
  /// line of a tax with nothing left to take shows nothing and adds nothing.
  /// Null where [line] is no such charge.
  ({_EvaluatedLine? line})? _charged(String line, int index, CalcScope scope) {
    final match = _charge.firstMatch(line);
    if (match == null) return null;
    final sign = match[1];
    final word = (match[2] ?? match[5])!.toLowerCase();
    final tax = _tax.hasMatch(word);
    if (sign != null && !tax) return null;
    final total = scope.runningSum;
    if (total == null ||
        (sign == null && (total is! QuantityValue || !total.unit.isCurrency))) {
      return null;
    }
    final rate = double.parse(match[3] ?? match[4]!) / 100;
    var base = total;
    if (tax) {
      if (scope.taxed case final taxed?) base = Arith.subtract(base, taxed);
      if (scope.taken(word) case final taken?) {
        base = Arith.subtract(base, taken);
        if (!_aboveZero(base)) return (line: null);
      }
    }
    final charge = Arith.scale(
      base,
      word == 'discount' || sign == '-' || sign == '−' ? -rate : rate,
    );
    final value = sign == null ? charge : Arith.add(total, charge);
    return (
      line: _EvaluatedLine(
        result: LineResult(
          line: index,
          value: value,
          text: ResultFormatter.display(value, grouping: grouping),
          copyText: ResultFormatter.copy(value),
          grouping: grouping,
          calculates: true,
        ),
        isAggregateReadout: false,
        tax: tax ? (name: word, amount: charge, base: base) : null,
      ),
    );
  }

  /// A tax, a service charge or a tip worked out as a percentage of amounts
  /// above it, as `Tax: 10% of Subtotal` and `Tip 15% of Bill` are, with a
  /// colon or without: the total takes it in, and a discount worked out so
  /// it takes off. As with `VAT 20%`, the same tax never counts an amount
  /// twice and no tax counts another. Null where [line] is no such charge.
  Contribution? _percentCharge(
    String line,
    int index,
    Node? node,
    _EvaluatedLine evaluated,
    Evaluator evaluator,
    CalcScope scope,
    _Charges charges,
  ) {
    if (evaluated.readsAggregate || !_isAmount(evaluated.result.value)) {
      return null;
    }
    final (name, expression) = switch (node) {
      AssignNode(:final name, :final value) => (name, value),
      _ => (null, node),
    };
    final base = switch (expression) {
      BinaryNode(op: 'of' || '*', left: PercentNode(), :final right) => right,
      BinaryNode(op: '*', :final left, right: PercentNode()) => left,
      _ => null,
    };
    if (base == null) return null;
    final reads = Contribution.namesIn(base);
    if (reads.isEmpty || reads.any((read) => scope[read] == null)) return null;
    final word = _chargeName(line);
    if (word == null) return null;
    final value = evaluated.result.value;
    final tax = _tax.hasMatch(word);
    const onTax = "Not added: tax isn't added on tax";
    final charged = charges.chargedOn[word] ?? const <int>{};
    final fromCharged = charges.fromCharged[word] ??= {};
    final onTotal = charges.onTotal[word];
    Set<int>? inTotal;
    final (:on, :why, :path) = charges.under(reads, (line) {
      if (tax &&
          (charges.taxes.contains(line) || charges.fromTax.contains(line))) {
        return onTax;
      }
      if (charged.contains(line) ||
          fromCharged.contains(line) ||
          (onTotal != null &&
              line < onTotal &&
              (inTotal ??= {
                for (final entry in scope.counted) entry.line,
              }).contains(line))) {
        return switch (word) {
          _ when tax => 'Not added again: this amount is taxed above',
          'discount' => 'Not taken off again: the same discount is above',
          _ => 'Not added again: the same $word is above',
        };
      }
      return null;
    });
    if (on == null) {
      (why == onTax ? charges.fromTax : fromCharged).addAll(path);
      return Contribution(defines: name, skipped: why);
    }
    (charges.chargedOn[word] ??= {}).addAll(on);
    if (tax) {
      charges.taxes.add(index);
      try {
        scope.addTax(word, value, evaluator.evaluate(base));
      } on CalcError {
        // What it is worked out on is a sum the note can't redo here.
      }
    }
    charges.on[index] = on;
    return Contribution(
      amount: word == 'discount' ? Arith.negate(value) : value,
      defines: name,
    );
  }

  /// The tax, service charge, tip or discount [line] is named for, lower
  /// case: the words before its colon, or without one before its amount.
  static String? _chargeName(String line) {
    final item = line.trim().replaceFirst(_listMarks, '');
    final colon = item.indexOf(':');
    final label = colon >= 0
        ? item.substring(0, colon)
        : item.substring(
            0,
            item.indexOf(RegExp(r'[0-9]')).clamp(0, item.length),
          );
    final word = label.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    return _chargeNames.hasMatch(word) ? word : null;
  }

  static final _chargeNames = RegExp(
    '^(?:$_taxWords|service charge|tip|discount)\$',
  );

  static bool _isAmount(CalcValue value) => switch (value) {
    NumberValue(:final value) ||
    FormattedNumberValue(:final value) ||
    QuantityValue(:final value) => value.isFinite,
    _ => false,
  };

  /// The name a line without a colon gives the amount it shows, as
  /// `Rent 1200` gives `Rent` as much as `Rent: 1200` does: one word, then
  /// the amount. A name given with a colon or `=` keeps its value, and the
  /// word stays free to label a later line. Null where [line] gives none.
  String? _plainName(
    String line,
    _EvaluatedLine evaluated,
    CalcScope scope,
    Set<String> plain,
  ) {
    final node = evaluated.node;
    if (node == null ||
        node is AssignNode ||
        evaluated.readsAggregate ||
        evaluated.counts ||
        !_isAmount(evaluated.result.value)) {
      return null;
    }
    final tokens = Lexer(line.trim())
        .tokenize()
        .where((t) => t.isSignificant && t.type != TokenType.eof)
        .toList();
    if (tokens.length < 2 ||
        tokens[0].type != TokenType.identifier ||
        (tokens[1].type != TokenType.number &&
            tokens[1].type != TokenType.currencySymbol) ||
        tokens.any(
          (t) =>
              t.type == TokenType.operator && (t.text == ':' || t.text == '='),
        )) {
      return null;
    }
    final name = tokens[0].text;
    if (!isAssignableName(name, ':') ||
        !_isOwnWord(name) ||
        (scope.defines(name) && !plain.contains(name)) ||
        Contribution.namesIn(node).contains(name)) {
      return null;
    }
    return name;
  }

  /// Whether [amount] is more than nothing, give or take what adding up
  /// leaves over.
  static bool _aboveZero(CalcValue amount) => switch (amount) {
    QuantityValue(:final value) || NumberValue(:final value) => value > 1e-9,
    _ => true,
  };

  /// A size, `Bed 140 x 200`: words, then two whole numbers of three digits
  /// or more with `x` or `×` between them, and no price, colon, `=`, `at` or
  /// `each` on the line. It is no sum: the line shows nothing and adds nothing.
  bool _isSize(List<Token> tokens) {
    if (tokens.isEmpty || tokens.first.type != TokenType.identifier) {
      return false;
    }
    bool whole(Token token) =>
        token.type == TokenType.number &&
        RegExp(r'^[0-9][0-9,]*$').hasMatch(token.text) &&
        token.text.replaceAll(',', '').length >= 3;
    var sized = false;
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      final word = token.text.toLowerCase();
      if (token.type == TokenType.currencySymbol ||
          (token.type == TokenType.operator &&
              (token.text == ':' || token.text == '=')) ||
          (token.type == TokenType.unknown && token.text == '@') ||
          (token.type == TokenType.identifier &&
              (word == 'at' ||
                  word == 'each' ||
                  (registry.lookup(token.text)?.isCurrency ?? false)))) {
        return false;
      }
      if (i > 0 &&
          i + 1 < tokens.length &&
          (word == 'x' || token.text == '×') &&
          whole(tokens[i - 1]) &&
          whole(tokens[i + 1])) {
        sized = true;
      }
    }
    return sized;
  }

  /// Whether [line] gives a name its value with `=`, as `rent = 1200` does.
  static bool _assigns(String line) {
    final tokens = Lexer(line)
        .tokenize()
        .where((t) => t.isSignificant && t.type != TokenType.eof)
        .take(3)
        .toList();
    return tokens.length == 3 &&
        tokens[0].type == TokenType.identifier &&
        tokens[1].type == TokenType.operator &&
        tokens[1].text == '=';
  }

  /// Prose and calculations share the document, so the engine only attempts
  /// lines that carry some arithmetic signal: a digit, an operator, or a name
  /// the document has already defined.
  ///
  /// Also used by the highlighter, so colouring and evaluation agree on which
  /// lines are calculations.
  static bool looksLikeMath(String line, Set<String> knownNames) =>
      _looksLikeMath(line, knownNames.contains);

  static bool _looksLikeMath(String line, bool Function(String name) isKnown) {
    final tokens = Lexer(
      line,
    ).tokenize().where((t) => t.isSignificant).toList();
    // Drop the trailing EOF.
    if (tokens.isNotEmpty) tokens.removeLast();
    if (tokens.isEmpty) return false;
    // A constant alone on a line is a word, as a lone `e` is in a list or a
    // sentence cut short. It still counts inside an expression, and a name
    // the note defined is the note's own value.
    if (tokens.length == 1 &&
        tokens.single.type == TokenType.identifier &&
        mathConstants.contains(tokens.single.text.toLowerCase()) &&
        !isKnown(tokens.single.text)) {
      return false;
    }

    var hasNumber = false;
    var hasOperator = false;
    var hasKnownName = false;

    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      switch (token.type) {
        case TokenType.number:
          hasNumber = true;
        case TokenType.operator:
        case TokenType.percent:
        case TokenType.currencySymbol:
          hasOperator = true;
        case TokenType.identifier:
          final name = token.text;
          if (isKnown(name) ||
              aggregateNames.contains(name.toLowerCase()) ||
              mathConstants.contains(name.toLowerCase()) ||
              temporalNames.contains(name.toLowerCase()) ||
              (functionNames.contains(name.toLowerCase()) &&
                  i + 1 < tokens.length &&
                  tokens[i + 1].type == TokenType.lparen)) {
            hasKnownName = true;
          }
        default:
          break;
      }
    }
    return hasNumber ||
        hasOperator ||
        hasKnownName ||
        Phrases.recognizes(line) ||
        Phrases.writesRupees(line) ||
        Phrases.hasSpelledAmount(line) ||
        Phrases.unreadAmount(line) != null;
  }
}

/// How a line builds on the lines above it: not at all; carrying on the
/// line above, `+ 12`; carrying on the total so far, `+ 20% VAT`; or added
/// on top of the total so far, `VAT 20%`.
enum _Builds { none, onLine, onTotal, onTop }

/// Where a total line closing a line's block puts the line: in no such
/// block, on the block's first line, or further down it.
enum _Cover { none, top, inside }

/// One reading of a line's text in one scope: what the line read and wrote
/// there, and what it gave.
class _Reading {
  final ScopeTrace trace;

  /// Where a total line closing the line's block put it when it was read.
  final _Cover cover;
  _EvaluatedLine? outcome;

  /// The last pass that used this reading, which is what [_LineMemo] forgets
  /// by.
  int used;

  _Reading(this.trace, this.cover, this.outcome, this.used);

  /// The outcome, as line [index] of the note.
  _EvaluatedLine? at(int index) {
    final outcome = this.outcome;
    if (outcome == null || outcome.result.line == index) return outcome;
    return this.outcome = outcome.at(index);
  }
}

/// One evaluation of a note: the text of each line, and the reading each
/// line used. Until a line is evaluated, its reading is the one the same line
/// used in the earlier pass this one was matched against, if any.
class _Pass {
  final int number;
  final List<String> lines;
  final List<_Reading?> readings;

  _Pass(this.number, this.lines, this.readings);
}

/// The lines an engine has read, so that a note is read again only where an
/// edit could have changed it.
///
/// A line's outcome depends on its text and on what it read from the scope,
/// so each text keeps a [_Reading] for each of the last few scopes it was
/// read in. Even so, looking every line of a long note up by its text costs
/// more than the rest of an incremental pass together, so the memo also
/// keeps the last few passes. A note is matched against the one it shares
/// most lines with, from its first line down and its last line up, and only
/// the lines in between are looked up by text.
class _LineMemo {
  /// Readings kept, past which all but the most recently used are forgotten,
  /// leaving fewer than half as many.
  static const _capacity = 10000;

  /// Readings kept for one text, past which the one used longest ago is
  /// forgotten. A `total` line under figures that keep changing is read in a
  /// new scope on every pass, and each reading kept is one more to compare.
  static const _readingsPerText = 4;

  /// Earlier passes kept to match new ones against.
  static const _passesKept = 4;

  final Map<String, List<_Reading>> _readings = {};
  final List<_Pass> _passes = [];
  int _size = 0;
  int _count = 0;

  /// Starts a pass over [body]. An earlier pass that shares most of its
  /// lines with it was an earlier version of the same note, which this pass
  /// replaces.
  _Pass begin(String body) {
    _Pass? earlier;
    var shared = (head: 0, tail: 0, from: 0, to: body.length);
    for (final pass in _passes) {
      final candidate = _shared(body, pass.lines);
      if (candidate.head + candidate.tail > shared.head + shared.tail) {
        earlier = pass;
        shared = candidate;
      }
    }
    final (:head, :tail, :from, :to) = shared;
    final kept = earlier?.lines.length ?? 0;
    if ((head + tail) * 2 > kept) _passes.remove(earlier);
    final changed = from > to
        ? const <String>[]
        : body.substring(from, to).split('\n');
    return _Pass(
      ++_count,
      [
        ...?earlier?.lines.sublist(0, head),
        ...changed,
        ...?earlier?.lines.sublist(kept - tail),
      ],
      [
        ...?earlier?.readings.sublist(0, head),
        for (final _ in changed) null,
        ...?earlier?.readings.sublist(kept - tail),
      ],
    );
  }

  /// How many of [earlier]'s lines [body] starts with and ends with, and the
  /// span of [body] between them.
  static ({int head, int tail, int from, int to}) _shared(
    String body,
    List<String> earlier,
  ) {
    var head = 0;
    var from = 0;
    while (head < earlier.length) {
      final line = earlier[head];
      final end = from + line.length;
      if (end > body.length ||
          !body.startsWith(line, from) ||
          (end < body.length && body.codeUnitAt(end) != 0x0A)) {
        break;
      }
      head++;
      from = end + 1;
    }
    var tail = 0;
    var to = body.length;
    while (tail < earlier.length - head) {
      final line = earlier[earlier.length - 1 - tail];
      final start = to - line.length;
      if (start < from ||
          !body.startsWith(line, start) ||
          (start > 0 && body.codeUnitAt(start - 1) != 0x0A)) {
        break;
      }
      tail++;
      to = start - 1;
    }
    return (head: head, tail: tail, from: from, to: to);
  }

  /// A reading of line [index] that holds in [scope], already redone there,
  /// and was read under the same [cover].
  _Reading? reuse(_Pass pass, int index, CalcScope scope, _Cover cover) {
    final hint = pass.readings[index];
    if (hint != null && hint.cover == cover && scope.reuse(hint.trace)) {
      return hint..used = pass.number;
    }
    pass.readings[index] = null;
    for (final reading in _readings[pass.lines[index]] ?? const <_Reading>[]) {
      if (!identical(reading, hint) &&
          reading.cover == cover &&
          scope.reuse(reading.trace)) {
        pass.readings[index] = reading;
        return reading..used = pass.number;
      }
    }
    return null;
  }

  /// Keeps what line [index] read and gave, unless [trace] is null because
  /// the line can't be reused.
  void remember(
    _Pass pass,
    int index,
    _Cover cover,
    ScopeTrace? trace,
    _EvaluatedLine? outcome,
  ) {
    if (trace == null) return;
    final reading = _Reading(trace, cover, outcome, pass.number);
    final readings = _readings[pass.lines[index]] ??= [];
    if (readings.length < _readingsPerText) {
      _size++;
    } else {
      readings.remove(readings.reduce((a, b) => b.used < a.used ? b : a));
    }
    readings.add(reading);
    pass.readings[index] = reading;
  }

  /// Keeps [pass] to match later ones against, and once there are too many
  /// readings forgets those used longest ago.
  void end(_Pass pass) {
    _passes.insert(0, pass);
    if (_passes.length > _passesKept) _passes.removeLast();
    if (_size <= _capacity) return;
    final used = [
      for (final readings in _readings.values)
        for (final reading in readings) reading.used,
    ]..sort();
    final oldest = used[used.length - _capacity ~/ 2];
    _readings.removeWhere((_, readings) {
      readings.removeWhere((reading) => reading.used <= oldest);
      return readings.isEmpty;
    });
    _size = _readings.values.fold(
      0,
      (size, readings) => size + readings.length,
    );
  }
}
