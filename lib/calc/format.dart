import 'dart:math' as math;

import '../data/time_zones.dart';
import 'notation.dart';
import 'value.dart';

/// Where the separators fall inside a grouped integer.
///
/// Only the integer part differs between the two; the decimal point and the
/// separator character are the same either way.
enum DigitGrouping {
  /// Uniform groups of three: `1,234,567`.
  international,

  /// Thousands, then pairs: `12,34,567` — one lakh is `1,00,000` and one
  /// crore is `1,00,00,000`.
  indian,
}

/// Renders results for the gutter chip, its explanatory tooltip, and the
/// clipboard.
class ResultFormatter {
  const ResultFormatter._();

  static const List<String> _monthNames = [
    '',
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

  /// Grouped, at most 6 decimal places — what the user sees. A time of day
  /// reads on the 24-hour clock unless [clock24] is false.
  static String display(
    CalcValue value, {
    DigitGrouping grouping = DigitGrouping.international,
    bool clock24 = true,
  }) {
    if (value is BooleanValue) return value.value ? 'true' : 'false';
    if (value is PhraseValue) return value.text;
    if (value is DateTimeValue) return _temporal(value, clock24: clock24);
    if (value is FormattedNumberValue) return _notation(value);
    if (value is PercentValue) {
      return _number(value.fraction, 6, group: true, grouping: grouping);
    }
    if (value is NumberValue) {
      return _number(
        value.value,
        6,
        group: true,
        grouping: grouping,
        minDecimals: _places(value),
      );
    }
    if (value is QuantityValue) {
      final text = _number(
        value.value,
        _displayDecimals(value),
        group: true,
        grouping: grouping,
        fixed: value.unit.isCurrency,
        minDecimals: _places(value),
      );
      final unit = value.unit.format();
      return unit.isEmpty ? text : '$text $unit';
    }
    return '';
  }

  /// This formatter's own output for a number big enough to show where the
  /// separators fall, so a settings preview cannot drift from the real thing.
  static String sample(DigitGrouping grouping, [double value = 12345678]) =>
      _number(value, 0, group: true, grouping: grouping);

  /// Ungrouped and full precision — what lands on the clipboard. A time of
  /// day reads on the clock [display] uses.
  static String copy(CalcValue value, {bool clock24 = true}) {
    if (value is BooleanValue) return value.value ? 'true' : 'false';
    if (value is PhraseValue) return value.text;
    if (value is DateTimeValue) return _temporal(value, clock24: clock24);
    if (value is FormattedNumberValue) return _notation(value);
    if (value is PercentValue) return _number(value.fraction, 12);
    if (value is NumberValue) {
      return _number(value.value, 12, minDecimals: _places(value));
    }
    if (value is QuantityValue) {
      final text = _number(
        value.value,
        value.unit.isCurrency ? 2 : 12,
        fixed: value.unit.isCurrency,
        minDecimals: _places(value),
      );
      final unit = value.unit.format();
      return unit.isEmpty ? text : '$text $unit';
    }
    return '';
  }

  /// A big result in words, in its short form: `2 crore`, or `20 million`
  /// outside India. Null below a million, where the digits read easily.
  static String? words(
    CalcValue value, {
    DigitGrouping grouping = DigitGrouping.international,
  }) {
    final raw = _rawNumber(value);
    if (raw == null || !raw.isFinite) return null;
    final size = raw.abs();
    if (size < 1000000) return null;
    final (divisor, label) = switch (grouping) {
      DigitGrouping.indian when size >= 1e7 => (1e7, 'crore'),
      DigitGrouping.indian => (1e5, 'lakh'),
      _ when size >= 1e12 => (1e12, 'trillion'),
      _ when size >= 1e9 => (1e9, 'billion'),
      _ => (1e6, 'million'),
    };
    final suffix = value is QuantityValue ? ' ${value.unit.format()}' : '';
    return '${_number(raw / divisor, 2, group: true, grouping: grouping)} '
        '$label$suffix';
  }

  static String _number(
    double raw,
    int maxDecimals, {
    bool group = false,
    DigitGrouping grouping = DigitGrouping.international,
    bool fixed = false,
    int minDecimals = 0,
  }) {
    if (raw.isNaN) return 'NaN';
    if (raw.isInfinite) return raw.isNegative ? '-∞' : '∞';

    final cleaned = _stripFloatNoise(raw);

    // Very large or very small magnitudes are unreadable in positional form.
    final magnitude = cleaned.abs();
    if (magnitude != 0 && (magnitude >= 1e15 || magnitude < 1e-9)) {
      return _trimExponential(cleaned);
    }

    var text = fixed
        ? cleaned.toStringAsFixed(maxDecimals)
        : _toFixedTrimmed(cleaned, maxDecimals);
    final shown = text.contains('.') ? text.length - text.indexOf('.') - 1 : 0;
    final keep = math.min(minDecimals, maxDecimals);
    if (shown < keep) {
      text = '$text${shown == 0 ? '.' : ''}${'0' * (keep - shown)}';
    }

    if (!group) return text;

    final negative = text.startsWith('-');
    if (negative) text = text.substring(1);
    final dot = text.indexOf('.');
    final intPart = dot == -1 ? text : text.substring(0, dot);
    final fracPart = dot == -1 ? '' : text.substring(dot);
    return '${negative ? '-' : ''}${_group(intPart, grouping)}$fracPart';
  }

  static double? _rawNumber(CalcValue value) => switch (value) {
    NumberValue() => value.value,
    FormattedNumberValue() => value.value,
    PercentValue() => value.fraction,
    QuantityValue() => value.value,
    BooleanValue() => null,
    DateTimeValue() => null,
    PhraseValue() => null,
  };

  /// A date, a time or both: "6 Sep 2026, 18:40:05 GMT", or with [clock24]
  /// false "6:40:05 PM GMT". Seconds show only when there are any.
  static String _temporal(DateTimeValue value, {required bool clock24}) {
    final shown = AppTimeZones.convert(value.instant, value.timeZoneId);
    final date = '${shown.day} ${_monthNames[shown.month]} ${shown.year}';
    final hour = clock24
        ? shown.hour
        : shown.hour % 12 == 0
        ? 12
        : shown.hour % 12;
    final minute = shown.minute.toString().padLeft(2, '0');
    final second = shown.second == 0
        ? ''
        : ':${shown.second.toString().padLeft(2, '0')}';
    final meridiem = clock24
        ? ''
        : shown.hour < 12
        ? ' AM'
        : ' PM';
    final zone = shown.timeZoneName.trim();
    final time = '$hour:$minute$second$meridiem${zone.isEmpty ? '' : ' $zone'}';
    return switch (value.display) {
      TemporalDisplay.date => date,
      TemporalDisplay.time => time,
      TemporalDisplay.dateTime => '$date, $time',
    };
  }

  static String _notation(FormattedNumberValue value) {
    if (value.notation == NumericNotation.scientific) {
      return _trimExponential(value.value);
    }
    if (value.notation == NumericNotation.decimal) {
      return _number(value.value, 12);
    }

    final number = value.value.toInt();
    final negative = number < 0;
    final digits = number.abs().toRadixString(switch (value.notation) {
      NumericNotation.binary => 2,
      NumericNotation.octal => 8,
      NumericNotation.hexadecimal => 16,
      NumericNotation.decimal || NumericNotation.scientific => 10,
    });
    final prefix = switch (value.notation) {
      NumericNotation.binary => '0b',
      NumericNotation.octal => '0o',
      NumericNotation.hexadecimal => '0x',
      NumericNotation.decimal || NumericNotation.scientific => '',
    };
    return '${negative ? '-' : ''}$prefix$digits';
  }

  /// Money reads wrong without exactly two decimals. A measurement reads
  /// best with two at most, `5.59 mi`, and below one keeps three significant
  /// digits, `0.00621 mi`, so a small amount never rounds away to nothing.
  /// A plain number keeps six. A measurement never hides decimals someone
  /// wrote, so it shows at least as many as the numbers it was worked out
  /// from were written with, up to that same six: `2.345 kg + 1 kg` is
  /// `3.345 kg`, and so is a total of those two lines.
  static int _displayDecimals(CalcValue value) {
    if (value is! QuantityValue) return 6;
    if (value.unit.isCurrency) return 2;
    final magnitude = _stripFloatNoise(value.value).abs();
    final rounded = magnitude > 0 && magnitude < 1
        ? math.min(9, 2 - (math.log(magnitude) / math.ln10).floor())
        : 2;
    return math.max(rounded, math.min(6, value.decimals));
  }

  /// The decimal places a value keeps when it is shown or copied, trailing
  /// zeros included: `300.50` stays `300.50`. A plain number shows six at
  /// most, so that is the most it keeps.
  static int _places(CalcValue value) => math.min(6, Arith.places(value));

  /// 0.1 + 0.2 should read as 0.3, not 0.30000000000000004. Rounding to 12
  /// significant digits removes binary-float artefacts without touching
  /// values the user actually typed.
  static double _stripFloatNoise(double raw) {
    if (raw == 0 || !raw.isFinite) return raw;
    final parsed = double.tryParse(raw.toStringAsPrecision(12));
    return parsed ?? raw;
  }

  static String _toFixedTrimmed(double value, int decimals) {
    var text = value.toStringAsFixed(decimals);
    if (text.contains('.')) {
      text = text.replaceFirst(RegExp(r'0+$'), '');
      text = text.replaceFirst(RegExp(r'\.$'), '');
    }
    // toStringAsFixed can produce "-0"; normalise it away.
    if (text == '-0') return '0';
    return text;
  }

  static String _trimExponential(double value) {
    var text = value.toStringAsExponential(6);
    text = text.replaceFirstMapped(
      RegExp(r'^(-?\d)\.(\d*?)0*e'),
      (m) => m.group(2)!.isEmpty
          ? '${m.group(1)}e'
          : '${m.group(1)}.${m.group(2)}e',
    );
    return text.replaceFirst('e+', 'e');
  }

  /// Splits [digits] from the right. The last three always travel together;
  /// everything above them is cut into groups of three, or of two under
  /// [DigitGrouping.indian].
  static String _group(String digits, DigitGrouping grouping) {
    if (digits.length <= 3) return digits;
    final step = grouping == DigitGrouping.indian ? 2 : 3;
    final groups = <String>[digits.substring(digits.length - 3)];
    var cut = digits.length - 3;
    while (cut > step) {
      groups.add(digits.substring(cut - step, cut));
      cut -= step;
    }
    groups.add(digits.substring(0, cut));
    return groups.reversed.join(',');
  }
}
