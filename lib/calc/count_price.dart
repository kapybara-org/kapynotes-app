import 'lexer.dart';
import 'parser.dart';
import 'unit_registry.dart';

/// The words and the sign read as "times" between a count and a price,
/// which the note colours as the calculator's words and explains.
const Set<String> countTimesWords = {'x', 'at', '@', 'each'};

/// A count and a price on one line, joined by a word or sign that means
/// "times": `4 x €450`, `9 nights × €128`, `40 photos at $3.50`,
/// `12h @ $80`, `3 tickets $20 each`, or the other way round, `€128 x 9
/// nights`. The count is a number, with the unit or the words of what it
/// counts after it, `5 days`, `2,000 words`.
///
/// Found from the tokens alone, so the engine, which reads it, and the
/// highlighter, which colours its word, agree on every line.
class CountPrice {
  /// The token what is multiplied starts at: the count, or the price where
  /// it comes first.
  final int start;

  /// The token read as "times": `x`, `×`, `*`, `at`, `@` or `each`.
  final int sign;

  /// The first token of the price.
  final int price;

  /// Whether the count is the second side of a size, as in `60 x 60 cm ×
  /// €25`, so that nothing on the line says how many.
  final bool sized;

  /// Whether the count is a number alone, as in `Room 4 at €90`, where the
  /// word before it can make it a name rather than how many.
  final bool bare;

  const CountPrice._({
    required this.start,
    required this.sign,
    required this.price,
    this.sized = false,
    this.bare = false,
  });

  /// Whether [sign] comes after the price, as `each` does.
  bool _after(List<Token> tokens) => tokens[sign].text.toLowerCase() == 'each';

  /// The count times the price, from the count on, written the way the
  /// parser reads it: `at`, `@` and `each` become `×`, and an `each`
  /// after a price that already has its sign goes.
  String text(String source, List<Token> tokens) {
    final from = tokens[start].start;
    if (_after(tokens)) {
      return '${source.substring(from, tokens[price].start)}× '
          '${source.substring(tokens[price].start, tokens[sign].start)}';
    }
    final last = tokens.last;
    final end = _isEach(last) && tokens.length - 1 > sign
        ? last.start
        : source.length;
    if (!_isAt(tokens[sign])) return source.substring(from, end);
    return '${source.substring(from, tokens[sign].start)}×'
        '${source.substring(tokens[sign].end, end)}';
  }

  /// The count and price in [tokens], the significant tokens of one line,
  /// or null where it has none. [isBound] tells a name the note gave a
  /// value, which is never a word of a count nor a currency.
  static CountPrice? find(
    List<Token> tokens,
    UnitRegistry registry, {
    required bool Function(String name) isBound,
  }) {
    final reader = _Reader(tokens, registry, isBound);
    return reader.countFirst() ?? reader.each() ?? reader.priceFirst();
  }

  /// `x`, `×` or `*`.
  static bool isTimes(Token token) =>
      (token.type == TokenType.operator &&
          (token.text == '*' || token.text == '×')) ||
      (token.type == TokenType.identifier && token.text.toLowerCase() == 'x');

  static bool _isAt(Token token) =>
      (token.type == TokenType.identifier &&
          token.text.toLowerCase() == 'at') ||
      (token.type == TokenType.unknown && token.text == '@');

  static bool _isEach(Token token) =>
      token.type == TokenType.identifier && token.text.toLowerCase() == 'each';
}

class _Reader {
  final List<Token> tokens;
  final UnitRegistry registry;
  final bool Function(String name) isBound;

  _Reader(this.tokens, this.registry, this.isBound);

  /// A word read as "times" only where the note gave it no value: once
  /// `x = 5`, `4 x €450` multiplies by that x, as the parser reads it.
  bool _isTimes(Token token) =>
      CountPrice.isTimes(token) && !isBound(token.text);

  bool _isAt(Token token) => CountPrice._isAt(token) && !isBound(token.text);

  bool _isEach(Token token) =>
      CountPrice._isEach(token) && !isBound(token.text);

  /// At most this many words name what a count counts, `3 large pizzas`.
  static const _countWords = 3;

  /// `4 x €450`, `40 photos at $3.50`.
  CountPrice? countFirst() {
    for (var s = 1; s + 1 < tokens.length; s++) {
      final sign = tokens[s];
      if (!_isTimes(sign) && !_isAt(sign)) continue;
      if (_priceEnd(s + 1) == null) continue;
      final count = _countBefore(s);
      if (count == null) continue;
      return CountPrice._(
        start: count,
        sign: s,
        price: s + 1,
        sized: count > 0 && CountPrice.isTimes(tokens[count - 1]),
        bare: count == s - 1,
      );
    }
    return null;
  }

  /// `3 tickets $20 each`.
  CountPrice? each() {
    final last = tokens.length - 1;
    if (last < 2 || !_isEach(tokens[last])) return null;
    for (var p = last - 1; p >= 1 && p >= last - 3; p--) {
      if (_priceEnd(p) != last) continue;
      final count = _countBefore(p);
      if (count == null) return null;
      return CountPrice._(
        start: count,
        sign: last,
        price: p,
        sized: count > 0 && CountPrice.isTimes(tokens[count - 1]),
        bare: count == p - 1,
      );
    }
    return null;
  }

  /// `€128 × 9 nights`: the count ends the line.
  CountPrice? priceFirst() {
    for (var s = 2; s + 1 < tokens.length; s++) {
      if (!_isTimes(tokens[s])) continue;
      for (var p = s - 1; p >= 0 && p >= s - 3; p--) {
        if (_priceEnd(p) != s) continue;
        if (tokens[s + 1].type != TokenType.number ||
            tokens.length - s - 2 > _countWords ||
            !tokens.skip(s + 2).every(_countsWord)) {
          break;
        }
        return CountPrice._(start: p, sign: s, price: p);
      }
    }
    return null;
  }

  /// Where the count before the sign at [sign] starts: a number, then at
  /// most a few words or units of what it counts.
  int? _countBefore(int sign) {
    for (var i = sign - 1; i >= 0 && i >= sign - 1 - _countWords; i--) {
      final token = tokens[i];
      if (token.type == TokenType.number) return _isCount(i) ? i : null;
      if (!_countsWord(token)) return null;
    }
    return null;
  }

  /// Whether the number at [at] can be a count: not the minutes of a time,
  /// `12:30`, nor a number after `#`, `Order #4`, which names something.
  bool _isCount(int at) {
    if (at == 0) return true;
    final before = tokens[at - 1];
    if (before.end != tokens[at].start) return true;
    if (before.type == TokenType.unknown && before.text == '#') return false;
    return !(before.type == TokenType.operator &&
        before.text == ':' &&
        at >= 2 &&
        tokens[at - 2].type == TokenType.number &&
        tokens[at - 2].end == before.start);
  }

  /// Where a price that starts at [at] ends: `€450`, `450 EUR`, `EUR 450`,
  /// `₹1.5 lakh`, `2 lakh rupees`.
  int? _priceEnd(int at) {
    if (at >= tokens.length) return null;
    int afterNumber(int i) =>
        i < tokens.length && _isScale(tokens[i]) ? i + 1 : i;
    if (_isCurrency(tokens[at])) {
      if (at + 1 < tokens.length && tokens[at + 1].type == TokenType.number) {
        return afterNumber(at + 2);
      }
      return null;
    }
    if (tokens[at].type != TokenType.number) return null;
    // `1080 $199`: the sign is the next amount's.
    final unit = afterNumber(at + 1);
    if (unit < tokens.length &&
        _isCurrency(tokens[unit]) &&
        (unit + 1 == tokens.length ||
            tokens[unit + 1].type != TokenType.number)) {
      return unit + 1;
    }
    return null;
  }

  bool _isCurrency(Token token) {
    if (token.type == TokenType.currencySymbol) return true;
    if (token.type != TokenType.identifier || isBound(token.text)) {
      return false;
    }
    return registry.lookup(token.text)?.isCurrency ?? false;
  }

  bool _isScale(Token token) =>
      token.type == TokenType.identifier &&
      !isBound(token.text) &&
      numberScaleNames.containsKey(token.text.toLowerCase());

  /// A word that can say what a count counts: `nights`, `people`, a unit
  /// such as `hours` or `kg`. Not a word of the calculator's own, nor a
  /// name the note gave a value, nor money.
  bool _countsWord(Token token) {
    if (token.type != TokenType.identifier) return false;
    final word = token.text.toLowerCase();
    if (token.text.contains(RegExp(r'[0-9]')) ||
        isBound(token.text) ||
        calcKeywords.contains(word) ||
        aggregateNames.contains(word) ||
        mathConstants.contains(word) ||
        booleanLiterals.contains(word) ||
        temporalNames.contains(word) ||
        functionNames.contains(word) ||
        numberScaleNames.containsKey(word) ||
        countTimesWords.contains(word)) {
      return false;
    }
    return !(registry.lookup(token.text)?.isCurrency ?? false);
  }
}
