/// Token categories produced by [Lexer].
///
/// The same token stream drives both evaluation and syntax highlighting, so
/// what you see coloured is exactly what the parser saw.
enum TokenType {
  number,
  identifier,
  currencySymbol,
  operator,
  percent,
  lparen,
  rparen,
  comma,
  comment,
  whitespace,
  unknown,
  eof,
}

class Token {
  final TokenType type;
  final String text;
  final int start;
  final int end;

  /// Parsed value for [TokenType.number] tokens.
  final double? number;

  const Token({
    required this.type,
    required this.text,
    required this.start,
    required this.end,
    this.number,
  });

  bool get isSignificant =>
      type != TokenType.whitespace && type != TokenType.comment;

  @override
  String toString() => '${type.name}("$text")';
}

/// Currency symbols recognised directly in source text. They lex as their own
/// token type so `$100` and `100 $` both work without whitespace rules.
const Map<String, String> currencySymbolCodes = {
  r'$': 'USD',
  '€': 'EUR',
  '£': 'GBP',
  '¥': 'JPY',
  '₹': 'INR',
  '₩': 'KRW',
  '₽': 'RUB',
  '₺': 'TRY',
  '₦': 'NGN',
  '₱': 'PHP',
  '₫': 'VND',
  '฿': 'THB',
  '₪': 'ILS',
  '₴': 'UAH',
  '₣': 'CHF',
  '₡': 'CRC',
  '₸': 'KZT',
  '₮': 'MNT',
};

/// The ISO 4217 currency codes a total can be shown in with no rate, as
/// 'total in eur' is with no rates at all.
///
/// LAK is left out, because 'lak' is a common spelling of lakh and 'total in
/// lak' is not the Lao kip.
final Set<String> isoCurrencyCodes =
    ('AED AFN ALL AMD AOA ARS AUD AWG AZN BAM BBD BDT '
            'BGN BHD BIF BMD BND BOB BRL BSD BTN BWP BYN BZD '
            'CAD CDF CHF CLP CNY COP CRC CUP CVE CZK DJF DKK '
            'DOP DZD EGP ERN ETB EUR FJD FKP GBP GEL GHS GIP '
            'GMD GNF GTQ GYD HKD HNL HTG HUF IDR ILS INR IQD '
            'IRR ISK JMD JOD JPY KES KGS KHR KMF KPW KRW KWD '
            'KYD KZT LBP LKR LRD LSL LYD MAD MDL MGA MKD MMK '
            'MNT MOP MRU MUR MVR MWK MXN MYR MZN NAD NGN NIO '
            'NOK NPR NZD OMR PAB PEN PGK PHP PKR PLN PYG QAR '
            'RON RSD RUB RWF SAR SBD SCR SDG SEK SGD SHP SLE '
            'SOS SRD SSP STN SVC SYP SZL THB TJS TMT TND TOP '
            'TRY TTD TWD TZS UAH UGX USD UYU UZS VES VND VUV '
            'WST XAF XCD XCG XOF XPF YER ZAR ZMW ZWG')
        .split(' ')
        .toSet();

/// The codes in [isoCurrencyCodes] that are also everyday words or names, so
/// 'total in bob' and 'total in try' stay prose. They count only in capitals.
const Set<String> wordLikeCurrencyCodes = {
  'ALL',
  'TRY',
  'PEN',
  'MOP',
  'TOP',
  'SOS',
  'BOB',
  'MAD',
  'GEL',
  'RON',
  'CUP',
};

/// The codes outside [isoCurrencyCodes] that nobody writes as a word, so they
/// count in small letters too. The rate services name other coins and money
/// after words, such as LINK, DOT and NEAR: a code outside the ISO list that
/// is not here counts only in capitals.
const Set<String> nonWordCurrencyCodes = {
  // Coins.
  'AAVE', 'AVAX', 'AXS', 'BCH', 'BTC', 'ETH', 'LTC', 'SNX', //
  'USDC', 'USDT', 'XLM', 'XRP', 'XTZ', 'ZEC',
  // Money and metals.
  'CLF', 'CNH', 'FOK', 'GGP', 'HRK', 'JEP', 'SLL', 'TVD', //
  'XAG', 'XAU', 'XDR', 'XPD', 'XPT', 'ZWL',
};

/// Multi-character operators, longest first so `<=` never lexes as `<`.
const List<String> _multiCharOperators = [
  '**',
  '==',
  '!=',
  '<=',
  '>=',
  '<<',
  '>>',
  '->',
];

/// En and em dashes are left out: in prose they join ranges, `2020–2024` and
/// `pages 10–20`, so they stay part of the words around them.
const String _singleCharOperators = '+-*/^<>=!:&|×÷−';

/// Turns a single line of note text into tokens.
///
/// The lexer is total: it never throws and never skips input. Anything it
/// cannot classify becomes [TokenType.unknown], which keeps highlight spans
/// covering every character of the line.
class Lexer {
  final String source;
  int _pos = 0;

  Lexer(this.source);

  /// Tokenises the whole line, including whitespace and comments, so callers
  /// that need full coverage (highlighting) get it. Parsers filter them out.
  List<Token> tokenize() {
    final tokens = <Token>[];
    while (_pos < source.length) {
      final token = _next();
      tokens.add(token);
      // Defensive: a zero-width token would spin forever.
      if (token.end <= token.start) break;
    }
    tokens.add(
      Token(
        type: TokenType.eof,
        text: '',
        start: source.length,
        end: source.length,
      ),
    );
    return tokens;
  }

  Token _next() {
    final start = _pos;
    final ch = source[_pos];

    if (_isSpace(ch)) {
      while (_pos < source.length && _isSpace(source[_pos])) {
        _pos++;
      }
      return _make(TokenType.whitespace, start);
    }

    // Comments run to end of line. `#` only counts at the very start of the
    // line or after whitespace, so `#1` in "item #1" still lexes as text
    // rather than swallowing the rest of the line.
    if (ch == '/' && _peek(1) == '/') {
      _pos = source.length;
      return _make(TokenType.comment, start);
    }
    if (ch == '#' &&
        (start == 0 || _isSpace(source[start - 1])) &&
        !_isDigit(_peek(1) ?? '')) {
      _pos = source.length;
      return _make(TokenType.comment, start);
    }
    // Numi-style quoted annotations are calculator comments wherever they
    // occur. They remain ordinary note text, but numbers and operators inside
    // them cannot affect the result. An unfinished quote simply comments the
    // rest of the line, which is the least surprising state while typing.
    if (ch == '"') {
      _pos++;
      while (_pos < source.length && source[_pos] != '"') {
        _pos++;
      }
      if (_pos < source.length) _pos++;
      return _make(TokenType.comment, start);
    }

    if (currencySymbolCodes.containsKey(ch)) {
      _pos++;
      return _make(TokenType.currencySymbol, start);
    }

    final radix = ch == '0' ? _radixForPrefix(_peek(1)) : null;
    if (radix != null) {
      final firstDigit = _peek(2);
      if (firstDigit != null && _isRadixDigit(firstDigit, radix)) {
        return _radixNumber(start, radix);
      }
    }

    if (_isDigit(ch) || (ch == '.' && _isDigit(_peek(1) ?? ''))) {
      return _number(start);
    }

    if (_isIdentStart(ch)) {
      _pos++;
      while (_pos < source.length && _isIdentPart(source[_pos])) {
        _pos++;
      }
      return _make(TokenType.identifier, start);
    }

    if (ch == '%') {
      _pos++;
      return _make(TokenType.percent, start);
    }
    if (ch == '(' || ch == '[') {
      _pos++;
      return _make(TokenType.lparen, start);
    }
    if (ch == ')' || ch == ']') {
      _pos++;
      return _make(TokenType.rparen, start);
    }
    if (ch == ';') {
      _pos++;
      return _make(TokenType.comma, start);
    }
    if (ch == ',') {
      _pos++;
      return _make(TokenType.comma, start);
    }

    for (final op in _multiCharOperators) {
      if (source.startsWith(op, _pos)) {
        _pos += op.length;
        return _make(TokenType.operator, start);
      }
    }
    if (_singleCharOperators.contains(ch)) {
      _pos++;
      return _make(TokenType.operator, start);
    }

    _pos++;
    return _make(TokenType.unknown, start);
  }

  /// Reads a number, absorbing `,`/`_` group separators, an optional exponent,
  /// and an attached `k`, `M` or `mn` magnitude suffix. Uppercase `K` remains
  /// kelvin. A lone `m` is metres, `6mm wire: 20m`, except after a currency
  /// sign, where `$20m` is twenty million. A comma only counts as a
  /// separator when the digits after it complete a grouped integer —
  /// `1,250` and the Indian `12,34,567` are single numbers, while
  /// `max(1, 250)` stays two arguments.
  Token _number(int start) {
    final buffer = StringBuffer();
    while (_pos < source.length) {
      final ch = source[_pos];
      if (_isDigit(ch)) {
        buffer.write(ch);
        _pos++;
      } else if (ch == '_' && _isDigit(_peek(1) ?? '')) {
        _pos++;
      } else if (ch == ',' && _isThousandsSeparator(_pos)) {
        _pos++;
      } else {
        break;
      }
    }

    if (_pos < source.length &&
        source[_pos] == '.' &&
        _isDigit(_peek(1) ?? '')) {
      buffer.write('.');
      _pos++;
      while (_pos < source.length && _isDigit(source[_pos])) {
        buffer.write(source[_pos]);
        _pos++;
      }
    }

    // Scientific notation, but only when digits actually follow the sign.
    if (_pos < source.length && (source[_pos] == 'e' || source[_pos] == 'E')) {
      final save = _pos;
      var lookahead = _pos + 1;
      if (lookahead < source.length &&
          (source[lookahead] == '+' || source[lookahead] == '-')) {
        lookahead++;
      }
      if (lookahead < source.length && _isDigit(source[lookahead])) {
        buffer.write('e');
        _pos++;
        if (source[_pos] == '+' || source[_pos] == '-') {
          buffer.write(source[_pos]);
          _pos++;
        }
        while (_pos < source.length && _isDigit(source[_pos])) {
          buffer.write(source[_pos]);
          _pos++;
        }
      } else {
        _pos = save;
      }
    }

    var multiplier = 1.0;
    if (_pos < source.length) {
      final suffix = source[_pos];
      final after = _peek(1);
      final ends = after == null || !_isIdentPart(after);
      if (suffix == 'm' && after == 'n' && !_isIdentPart(_peek(2) ?? ' ')) {
        multiplier = 1000000;
        _pos += 2;
      } else if (ends &&
          (suffix == 'k' ||
              suffix == 'M' ||
              (suffix == 'm' && _afterCurrencySign(start)))) {
        multiplier = suffix == 'k' ? 1000 : 1000000;
        _pos++;
      }
    }

    final parsed = double.tryParse(buffer.toString());
    final value = parsed == null ? null : parsed * multiplier;
    return Token(
      type: TokenType.number,
      text: source.substring(start, _pos),
      start: start,
      end: _pos,
      number: value,
    );
  }

  /// Whether a currency sign stands just before [start], spaces aside.
  bool _afterCurrencySign(int start) {
    var at = start - 1;
    while (at >= 0 && _isSpace(source[at])) {
      at--;
    }
    return at >= 0 && currencySymbolCodes.containsKey(source[at]);
  }

  /// Reads `0b`, `0o` and `0x` integer literals. Keeping their numeric value
  /// on the ordinary number token means the rest of the grammar, including
  /// units and arithmetic, needs no radix-specific branch.
  Token _radixNumber(int start, int radix) {
    _pos += 2;
    final digits = StringBuffer();
    while (_pos < source.length) {
      final ch = source[_pos];
      if (_isRadixDigit(ch, radix)) {
        digits.write(ch);
        _pos++;
      } else if (ch == '_' && _isRadixDigit(_peek(1) ?? '', radix)) {
        _pos++;
      } else {
        break;
      }
    }
    final parsed = BigInt.tryParse(digits.toString(), radix: radix);
    return Token(
      type: TokenType.number,
      text: source.substring(start, _pos),
      start: start,
      end: _pos,
      number: parsed?.toDouble(),
    );
  }

  /// A run of separated groups, anchored at one comma: either the final
  /// group of three, or — for Indian grouping — pairs leading to one.
  ///
  /// Matching the whole run rather than a single group is what keeps
  /// `max(10,20,30)` three arguments: `,20,30` never reaches a closing group
  /// of three, so neither comma is a separator.
  static final RegExp _groupRun = RegExp(
    r',\d{3}(?!\d)|(?:,\d{2})+,\d{3}(?!\d)',
  );

  bool _isThousandsSeparator(int commaIndex) {
    if (commaIndex == 0) return false;
    if (!_isDigit(source[commaIndex - 1])) return false;
    return _groupRun.matchAsPrefix(source, commaIndex) != null;
  }

  Token _make(TokenType type, int start) => Token(
    type: type,
    text: source.substring(start, _pos),
    start: start,
    end: _pos,
  );

  String? _peek(int offset) =>
      _pos + offset < source.length ? source[_pos + offset] : null;

  static bool _isSpace(String ch) =>
      ch == ' ' || ch == '\t' || ch == ' ' || ch == ' ';

  static bool _isDigit(String ch) =>
      ch.length == 1 && ch.codeUnitAt(0) >= 0x30 && ch.codeUnitAt(0) <= 0x39;

  static int? _radixForPrefix(String? ch) => switch (ch?.toLowerCase()) {
    'b' => 2,
    'o' => 8,
    'x' => 16,
    _ => null,
  };

  static bool _isRadixDigit(String ch, int radix) {
    if (ch.length != 1) return false;
    final code = ch.toLowerCase().codeUnitAt(0);
    final value = code >= 0x30 && code <= 0x39
        ? code - 0x30
        : code >= 0x61 && code <= 0x66
        ? code - 0x61 + 10
        : -1;
    return value >= 0 && value < radix;
  }

  /// Letters past ASCII start names too, `café` and `größe`, but the signs
  /// among them, `×`, `÷` and `−`, are operators.
  static bool _isIdentStart(String ch) {
    final c = ch.codeUnitAt(0);
    return (c >= 0x41 && c <= 0x5a) ||
        (c >= 0x61 && c <= 0x7a) ||
        ch == '_' ||
        ch == '°' ||
        c > 0x7f &&
            !currencySymbolCodes.containsKey(ch) &&
            !_singleCharOperators.contains(ch);
  }

  static bool _isIdentPart(String ch) => _isIdentStart(ch) || _isDigit(ch);
}
