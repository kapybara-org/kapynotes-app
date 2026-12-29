import 'dart:math' as math;

import 'notation.dart';
import 'unit.dart';

/// Raised for anything the engine cannot compute. Lines that throw simply
/// render no result — a half-typed expression is not an error worth showing.
class CalcError implements Exception {
  final String message;
  const CalcError(this.message);

  @override
  String toString() => 'CalcError: $message';
}

/// What a line evaluated to. Drives both formatting and gutter colour.
enum ResultKind { number, currency, unit, boolean, other }

enum TemporalDisplay { date, time, dateTime }

sealed class CalcValue {
  const CalcValue();

  ResultKind get kind;
}

class NumberValue extends CalcValue {
  final double value;

  /// The most decimals any number it was worked out from was written with.
  final int decimals;

  /// The decimal places it keeps when shown, trailing zeros included.
  final int places;
  const NumberValue(this.value, [this.decimals = 0, this.places = 0]);

  @override
  ResultKind get kind => ResultKind.number;
}

/// A plain number carrying an explicit representation requested by the user.
/// Arithmetic can still consume [value]; the notation only controls this
/// line's result text and a bare `prev` readout.
class FormattedNumberValue extends CalcValue {
  final double value;
  final NumericNotation notation;
  const FormattedNumberValue(this.value, this.notation);

  @override
  ResultKind get kind => ResultKind.number;
}

/// An instant together with the wall-clock view the expression asked for.
/// Keeping the instant in UTC makes zone conversions and arithmetic exact;
/// [timeZoneId] only controls presentation.
class DateTimeValue extends CalcValue {
  final DateTime instant;
  final String? timeZoneId;
  final TemporalDisplay display;

  const DateTimeValue(
    this.instant, {
    required this.timeZoneId,
    required this.display,
  });

  @override
  ResultKind get kind => ResultKind.other;

  DateTimeValue move(Duration delta) => DateTimeValue(
    instant.add(delta),
    timeZoneId: timeZoneId,
    display: display,
  );
}

/// A number carrying a unit — including currency, which is just a unit whose
/// conversion factor happens to come from the network.
class QuantityValue extends CalcValue {
  final double value;
  final Unit unit;

  /// The most decimals any number it was worked out from was written with,
  /// which its result never shows fewer of.
  final int decimals;

  /// The decimal places it keeps when shown, trailing zeros included: those
  /// of the numbers written in it, so `300.50 kg` keeps two and so does
  /// `4.50 kg * 3`. A conversion, a power or a function works out digits of
  /// its own and keeps none.
  final int places;
  const QuantityValue(
    this.value,
    this.unit, [
    this.decimals = 0,
    this.places = 0,
  ]);

  @override
  ResultKind get kind =>
      unit.isCurrency ? ResultKind.currency : ResultKind.unit;

  /// Magnitude in base units, ignoring any additive offset. Correct for
  /// multiplication, division and *differences* between temperatures.
  double get linearBase => value * unit.factor;

  /// Magnitude in base units including the offset. Correct for an explicit
  /// conversion such as `20 degC to degF`.
  double get affineBase => value * unit.factor + unit.offset;
}

/// A percentage retains its "percent-ness" through the parse so that
/// `1250 + 8%` can mean "add 8 percent of 1250" rather than "add 0.08".
class PercentValue extends CalcValue {
  /// `20%` is stored as 0.2.
  final double fraction;
  const PercentValue(this.fraction);

  @override
  ResultKind get kind => ResultKind.number;
}

/// A result a phrase gives in words, such as `2 h 25 min` or `1 ¾`: shown and
/// copied as [text], and not a number that later lines can add.
class PhraseValue extends CalcValue {
  final String text;
  const PhraseValue(this.text);

  @override
  ResultKind get kind => ResultKind.other;
}

class BooleanValue extends CalcValue {
  final bool value;
  const BooleanValue(this.value);

  @override
  ResultKind get kind => ResultKind.boolean;
}

/// Arithmetic over [CalcValue], including the percentage and unit rules that
/// make natural phrasing work.
class Arith {
  const Arith._();

  /// Collapses a value to a bare number where one is required.
  static double scalar(CalcValue v) {
    if (v is NumberValue) return v.value;
    if (v is FormattedNumberValue) return v.value;
    if (v is PercentValue) return v.fraction;
    if (v is BooleanValue) return v.value ? 1 : 0;
    if (v is QuantityValue) return v.value;
    throw const CalcError('expected a number');
  }

  /// The decimals [v] was written with: none for a value that has no digits.
  static int decimals(CalcValue v) => switch (v) {
    NumberValue(:final decimals) || QuantityValue(:final decimals) => decimals,
    _ => 0,
  };

  /// The decimal places [v] keeps when shown.
  static int places(CalcValue v) => switch (v) {
    NumberValue(:final places) || QuantityValue(:final places) => places,
    _ => 0,
  };

  static int _both(CalcValue a, CalcValue b) =>
      math.max(decimals(a), decimals(b));

  static int _bothPlaces(CalcValue a, CalcValue b) =>
      math.max(places(a), places(b));

  static CalcValue add(CalcValue a, CalcValue b) => _addSub(a, b, 1);

  static CalcValue subtract(CalcValue a, CalcValue b) => _addSub(a, b, -1);

  static CalcValue _addSub(CalcValue a, CalcValue b, int sign) {
    if (a is DateTimeValue) {
      if (b is DateTimeValue) {
        if (sign > 0) throw const CalcError('cannot add two dates');
        final hours = a.instant.difference(b.instant).inMicroseconds / 3.6e9;
        return QuantityValue(hours, Unit.single(_hour));
      }
      if (b is QuantityValue &&
          b.unit.dimension == Dimension.base(Dimension.time)) {
        final micros = (b.linearBase * 1000000 * sign).round();
        return a.move(Duration(microseconds: micros));
      }
      throw const CalcError('dates can only move by a duration');
    }
    if (b is DateTimeValue) {
      if (sign < 0 ||
          a is! QuantityValue ||
          a.unit.dimension != Dimension.base(Dimension.time)) {
        throw const CalcError('invalid date arithmetic');
      }
      final micros = (a.linearBase * 1000000).round();
      return b.move(Duration(microseconds: micros));
    }

    // `1250 + 8%` — a trailing percentage scales the left operand.
    if (b is PercentValue && a is! PercentValue) {
      return scale(a, 1 + sign * b.fraction);
    }
    if (a is PercentValue && b is PercentValue) {
      return PercentValue(a.fraction + sign * b.fraction);
    }

    if (a is QuantityValue && b is QuantityValue) {
      if (a.unit.dimension != b.unit.dimension) {
        throw const CalcError('cannot add values with different units');
      }
      // Factor-only conversion: adding 9 degF to a Celsius value means adding
      // a 5 degC *difference*, not re-basing through absolute zero.
      final converted = b.value * (b.unit.factor / a.unit.factor);
      return QuantityValue(
        a.value + sign * converted,
        a.unit,
        math.max(a.decimals, _convertedDecimals(b, converted, a.unit)),
        _bothPlaces(a, b),
      );
    }
    // A bare number alongside a quantity adopts the quantity's unit, which is
    // what "100 usd + 5" means to someone jotting down a total.
    if (a is QuantityValue) {
      return QuantityValue(
        a.value + sign * scalar(b),
        a.unit,
        _both(a, b),
        _bothPlaces(a, b),
      );
    }
    if (b is QuantityValue) {
      return QuantityValue(
        scalar(a) + sign * b.value,
        b.unit,
        _both(a, b),
        _bothPlaces(a, b),
      );
    }
    return NumberValue(
      scalar(a) + sign * scalar(b),
      _both(a, b),
      _bothPlaces(a, b),
    );
  }

  static CalcValue multiply(CalcValue a, CalcValue b) {
    if (a is PercentValue) return scale(b, a.fraction);
    if (b is PercentValue) return scale(a, b.fraction);

    if (a is QuantityValue && b is QuantityValue) {
      final unit = a.unit * b.unit;
      final base = a.linearBase * b.linearBase;
      if (unit.dimension.isScalar) {
        return NumberValue(base, _both(a, b), _bothPlaces(a, b));
      }
      return QuantityValue(
        base / unit.factor,
        unit,
        _both(a, b),
        _bothPlaces(a, b),
      );
    }
    if (a is QuantityValue) {
      return QuantityValue(
        a.value * scalar(b),
        a.unit,
        _both(a, b),
        _bothPlaces(a, b),
      );
    }
    if (b is QuantityValue) {
      return QuantityValue(
        scalar(a) * b.value,
        b.unit,
        _both(a, b),
        _bothPlaces(a, b),
      );
    }
    return NumberValue(scalar(a) * scalar(b), _both(a, b), _bothPlaces(a, b));
  }

  /// [value] as money where it is a price times an amount of something, as
  /// `3 h * $80`, `5 days * €450` and `1.5 kg * ₹60` are: the price of that
  /// much, at the price for each unit written. A price per something,
  /// `$80/h * 3 h`, has already come out as money, and anything else is
  /// [value] as it is.
  static CalcValue priced(CalcValue value) {
    if (value is! QuantityValue) return value;
    final money = value.unit.terms.where((term) => term.def.isCurrency);
    if (money.length != 1 ||
        money.single.exponent != 1 ||
        value.unit.terms.length < 2 ||
        value.unit.terms.any((term) => term.exponent < 0)) {
      return value;
    }
    return QuantityValue(
      value.value,
      Unit.single(money.single.def),
      value.decimals,
      value.places,
    );
  }

  static CalcValue divide(CalcValue a, CalcValue b) {
    if (b is PercentValue) return scale(a, 1 / b.fraction);
    if (a is PercentValue && b is! QuantityValue) {
      return NumberValue(a.fraction / scalar(b));
    }

    if (a is QuantityValue && b is QuantityValue) {
      final unit = a.unit / b.unit;
      final base = a.linearBase / b.linearBase;
      if (unit.dimension.isScalar) {
        return NumberValue(base, _both(a, b), _bothPlaces(a, b));
      }
      return QuantityValue(
        base / unit.factor,
        unit,
        _both(a, b),
        _bothPlaces(a, b),
      );
    }
    if (a is QuantityValue) {
      return QuantityValue(
        a.value / scalar(b),
        a.unit,
        _both(a, b),
        _bothPlaces(a, b),
      );
    }
    if (b is QuantityValue) {
      final unit = Unit.none / b.unit;
      final base = scalar(a) / b.linearBase;
      return QuantityValue(
        base / unit.factor,
        unit,
        _both(a, b),
        _bothPlaces(a, b),
      );
    }
    return NumberValue(scalar(a) / scalar(b), _both(a, b), _bothPlaces(a, b));
  }

  static CalcValue power(CalcValue a, CalcValue b) {
    final exponent = scalar(b);
    if (a is QuantityValue && exponent == exponent.roundToDouble()) {
      final n = exponent.toInt();
      final unit = a.unit.pow(n);
      final value = _pow(a.value, exponent);
      if (unit.dimension.isScalar) {
        return NumberValue(_pow(a.linearBase, exponent), a.decimals);
      }
      return QuantityValue(value, unit, a.decimals);
    }
    return NumberValue(_pow(scalar(a), exponent), decimals(a));
  }

  static CalcValue modulo(CalcValue a, CalcValue b) =>
      NumberValue(scalar(a) % scalar(b), _both(a, b));

  static CalcValue negate(CalcValue a) {
    if (a is QuantityValue) {
      return QuantityValue(-a.value, a.unit, a.decimals, a.places);
    }
    if (a is PercentValue) return PercentValue(-a.fraction);
    return NumberValue(-scalar(a), decimals(a), places(a));
  }

  /// Multiplies by a plain factor while preserving the value's shape.
  static CalcValue scale(CalcValue v, double factor) {
    if (v is QuantityValue) {
      return QuantityValue(v.value * factor, v.unit, v.decimals, v.places);
    }
    if (v is PercentValue) return PercentValue(v.fraction * factor);
    return NumberValue(scalar(v) * factor, decimals(v), places(v));
  }

  /// Explicit `to`/`in` conversion, offset-aware so temperatures work.
  static CalcValue convert(CalcValue value, Unit target) {
    if (value is! QuantityValue) {
      if (target.dimension.isScalar) return value;
      throw const CalcError('cannot convert a plain number to a unit');
    }
    if (value.unit.dimension != target.dimension) {
      throw const CalcError('incompatible units');
    }
    final converted = (value.affineBase - target.offset) / target.factor;
    return QuantityValue(
      converted,
      target,
      _convertedDecimals(value, converted, target),
    );
  }

  /// The decimals [value] keeps as [converted] in [target]: those it was
  /// written with, and more where [target] is a larger unit, so that every
  /// significant digit it was written with still shows. `2.345 m` is
  /// `0.002345 km`, not `0.00235 km`. Money keeps its own rounding.
  static int _convertedDecimals(
    QuantityValue value,
    double converted,
    Unit target,
  ) {
    final kept = value.decimals;
    if (value.unit.isCurrency || target.isCurrency) return kept;
    final digits = _significantDigits(value.value, kept);
    if (digits == 0 || converted == 0 || !converted.isFinite) return kept;
    final magnitude = (math.log(converted.abs()) / math.ln10).floor();
    return math.max(kept, digits - 1 - magnitude);
  }

  /// The significant digits [value] has when written with [decimals]
  /// decimals: `2.345` has four, `0.05` one, and `1500`, whose zeros only
  /// place the figure, two.
  static int _significantDigits(double value, int decimals) {
    if (!value.isFinite || value.abs() >= 1e15) return 0;
    var digits = value
        .abs()
        .toStringAsFixed(decimals)
        .replaceFirst('.', '')
        .replaceFirst(RegExp(r'^0+'), '');
    if (decimals == 0) digits = digits.replaceFirst(RegExp(r'0+$'), '');
    return digits.length;
  }

  static CalcValue compare(String op, CalcValue a, CalcValue b) {
    final double left;
    final double right;
    if (a is DateTimeValue && b is DateTimeValue) {
      left = a.instant.microsecondsSinceEpoch.toDouble();
      right = b.instant.microsecondsSinceEpoch.toDouble();
    } else if (a is QuantityValue && b is QuantityValue) {
      if (a.unit.dimension != b.unit.dimension) {
        throw const CalcError('incomparable units');
      }
      left = a.affineBase;
      right = b.affineBase;
    } else {
      left = scalar(a);
      right = scalar(b);
    }
    switch (op) {
      case '==':
        return BooleanValue((left - right).abs() < 1e-12);
      case '!=':
        return BooleanValue((left - right).abs() >= 1e-12);
      case '<':
        return BooleanValue(left < right);
      case '>':
        return BooleanValue(left > right);
      case '<=':
        return BooleanValue(left <= right);
      case '>=':
        return BooleanValue(left >= right);
    }
    throw CalcError('unknown comparison $op');
  }

  static bool truth(CalcValue v) {
    if (v is BooleanValue) return v.value;
    return scalar(v) != 0;
  }

  static double _pow(double base, double exponent) {
    if (exponent == exponent.roundToDouble() && exponent.abs() < 1000) {
      var result = 1.0;
      final n = exponent.toInt().abs();
      for (var i = 0; i < n; i++) {
        result *= base;
      }
      return exponent < 0 ? 1 / result : result;
    }
    return _mathPow(base, exponent);
  }

  static double _mathPow(double base, double exponent) {
    return math.pow(base, exponent).toDouble();
  }

  static final UnitDef _hour = UnitDef(
    symbol: 'h',
    dimension: Dimension.base(Dimension.time),
    factor: 3600,
    aliases: const ['h', 'hour'],
    category: 'time',
  );
}
