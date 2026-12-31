import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/format.dart';
import 'package:kapy_notes/calc/value.dart';

/// A small, fixed rate table so currency tests are deterministic.
const _rates = <String, double>{
  'EUR': 0.5,
  'GBP': 0.25,
  'JPY': 100.0,
  'INR': 80.0,
};

late CalcEngine engine;

/// Evaluates a one-line note and returns the displayed chip text.
String? line(String source) => engine.evaluateDocument(source)[0]?.text;

/// Evaluates a multi-line note and returns display text per line index.
Map<int, String> doc(String body) => engine
    .evaluateDocument(body)
    .map((key, value) => MapEntry(key, value.text));

/// Evaluates a one-line note through an engine using Indian grouping.
String? indianLine(String source) => CalcEngine(
  ratesPerUsd: _rates,
  grouping: DigitGrouping.indian,
).evaluateDocument(source)[0]?.text;

String? words(String source, {DigitGrouping? grouping}) => CalcEngine(
  ratesPerUsd: _rates,
  grouping: grouping ?? DigitGrouping.international,
).evaluateDocument(source)[0]?.words;

/// An engine at noon UTC on 9 Sep 2026 in India, writing times on the
/// 12-hour clock unless [clock24].
CalcEngine clockEngine({bool clock24 = false}) => CalcEngine(
  ratesPerUsd: _rates,
  timeZoneId: 'Asia/Kolkata',
  now: () => DateTime.utc(2026, 9, 9, 12),
  clock24: clock24,
);

void main() {
  setUp(() => engine = CalcEngine(ratesPerUsd: _rates));

  group('a titled note', () {
    Map<int, String> titled(String body) => engine
        .evaluateDocument(body, titled: true)
        .map((key, value) => MapEntry(key, value.text));

    test('a variable the title sets works below it, unanswered', () {
      expect(titled('rent = 1200\nrent / 2'), {1: '600'});
      expect(titled('rent = 1200\nrent * 12'), {1: '14,400'});
    });

    test('the title adds nothing to a total, even as a plain number', () {
      expect(titled('100\n20\n30\ntotal'), {1: '20', 2: '30', 3: '50'});
      final footer = engine.evaluateDocumentWithSummary(
        '100\n20 * 1\n30 * 1',
        titled: true,
      );
      expect(footer.totalText, '50');
      final rent = engine.evaluateDocumentWithSummary(
        'rent = 1200\nrent * 12',
        titled: true,
      );
      expect(
        rent.totalText,
        isNull,
        reason: 'rent * 12 is worked out from rent, and the title adds nothing',
      );
    });

    test('"Today" as a title is not worked out into a date', () {
      expect(clockEngine().evaluateDocument('Today', titled: true), isEmpty);
      expect(titled('Today\n2 + 2'), {1: '4'});
      expect(clockEngine().evaluateDocument('Today'), isNotEmpty);
    });

    test('nothing reads the title as the line before', () {
      expect(titled('100\nprev + 1'), isNot(contains(0)));
      expect(titled('100\nprev + 1')[1], isNot('101'));
    });
  });

  group('number system', () {
    // KAP-525: a number keeps the decimal places it was written with, trailing
    // zeros included, and so does a sum of such numbers.
    test('keeps the zeros a number was written with', () {
      expect(line('300.50'), '300.50');
      expect(line('300.50 EUR'), '300.50 EUR');
      expect(line('1.859 EUR'), '1.86 EUR', reason: 'money keeps two');
      expect(line('0.125 usd'), '0.13 USD');
      expect(line('40 * 1.859 EUR'), '74.36 EUR');
      expect(line('1,000.10'), '1,000.10');
      expect(line('-300.50'), '-300.50');
      expect(line('0.10'), '0.10');
      expect(line('300.50 kg'), '300.50 kg');
      expect(indianLine('100000.50'), '1,00,000.50');
      expect(doc('300.50\n1,000.10\ntotal')[2], '1,300.60');
      expect(doc('300.50 EUR\n1,000.10 EUR\ntotal')[2], '1,300.60 EUR');
      expect(doc('w = 300.50\nw'), {0: '300.50', 1: '300.50'});
      final summary = engine.evaluateDocumentWithSummary(
        'a = 300.50\nb = 1,000.10',
      );
      expect(summary.totalText, '1,300.60');
      expect(summary.results[0]!.copyText, '300.50');
    });

    test('keeps written zeros through a product or a percentage', () {
      expect(line('4.50 + 4.50'), '9.00');
      expect(line('2.50 * 2'), '5.00');
      expect(line('Coffee: 4.50 * 3'), '13.50');
      expect(line('2.50 km * 2'), '5.00 km');
      expect(line('10.50 / 2'), '5.25');
      expect(line('10.00 / 3'), '3.333333');
      expect(line('1.25 * 0.5'), '0.625');
      expect(line('300.00 + 10%'), '330.00');
      expect(line('100.00 - 20%'), '80.00');
      expect(line('20% of 300.00'), '60.00');
    });

    test('keeps no zeros for digits a calculation worked out', () {
      expect(line('0.50 km in m'), '500 m');
      expect(line('round(2.60 km)'), '3 km');
      expect(line('2.50 ^ 2'), '6.25');
      expect(line('2.5k'), '2,500');
      expect(line('2.5 million'), '2,500,000');
      expect(line('1.50e3'), '1,500');
      expect(line('9 km in miles'), '5.59 mi', reason: 'KAP-499 still rounds');
      expect(line('1 / 3'), '0.333333');
    });

    test('understands attached thousand and million suffixes', () {
      expect(line('6k'), '6,000');
      expect(line('6k usd'), '6,000.00 USD');
      expect(line('6M'), '6,000,000');
      expect(line('6mn'), '6,000,000');
      expect(line('\$6m'), '6,000,000.00 USD', reason: 'after money, millions');
      expect(line('6m'), '6 m', reason: 'an attached m is metres');
      expect(line('2.5M USD'), '2,500,000.00 USD');
      expect(line('6K'), '6,000', reason: 'attached, K is thousands');
      expect(line('6 K'), '6 K', reason: 'a spaced K remains kelvin');
      expect(line('6 m'), '6 m', reason: 'a spaced m remains metres');
      expect(line('6km'), '6 km', reason: 'unit identifiers stay intact');
    });

    test('groups in threes by default', () {
      expect(line('7000000'), '7,000,000');
      expect(line('1234.5678'), '1,234.5678');
      expect(line('40249440 inr'), '40,249,440.00 INR');
    });

    test('groups in lakh and crore when asked', () {
      expect(indianLine('7000000'), '70,00,000');
      expect(indianLine('1000'), '1,000');
      expect(indianLine('100000'), '1,00,000');
      expect(indianLine('1234.5678'), '1,234.5678');
      expect(indianLine('-40249440'), '-4,02,49,440');
      expect(indianLine('40249440 inr'), '4,02,49,440.00 INR');
    });

    test('leaves the clipboard value ungrouped either way', () {
      final results = CalcEngine(
        grouping: DigitGrouping.indian,
      ).evaluateDocument('7000000');
      expect(results[0]!.copyText, '7000000');
    });

    test('carries the grouping into the running total', () {
      final evaluation = CalcEngine(
        grouping: DigitGrouping.indian,
      ).evaluateDocumentWithSummary('a = 40,00,000\nb = 30,00,000');
      expect(evaluation.totalText, '70,00,000');
    });

    test('says a big result in words once, in its short form', () {
      expect(words('12345678'), '12.35 million');
      expect(words('2500000000'), '2.5 billion');
      expect(words('-12345678'), '-12.35 million');
      expect(words('12345678 inr'), '12.35 million INR');
      expect(words('20000000', grouping: DigitGrouping.indian), '2 crore');
      expect(words('7000000', grouping: DigitGrouping.indian), '70 lakh');
    });

    test('says nothing in words below a million', () {
      expect(words('999999'), isNull);
      expect(words('999999', grouping: DigitGrouping.indian), isNull);
      expect(words('-1200.5 km'), isNull);
      expect(words('1.375 kg'), isNull);
    });

    test('reads binary, octal and hexadecimal literals', () {
      expect(line('0b1010 + 0o10 + 0x10'), '34');
      expect(line('0xff + 1'), '256');
      expect(line('-0b101'), '-5');
    });

    test('formats a result in another numeral system', () {
      expect(line('255 in hex'), '0xff');
      expect(line('255 to binary'), '0b11111111');
      expect(line('255 as octal'), '0o377');
      expect(line('0xff in decimal'), '255');
      expect(line('-10 in hex'), '-0xa');
      expect(line('5300 in sci'), '5.3e3');
    });

    test('understands written international and Indian scales', () {
      expect(line('2 thousand'), '2,000');
      expect(line('2.5 million'), '2,500,000');
      expect(line('3 billion'), '3,000,000,000');
      expect(line('1 lakh'), '100,000.00 INR', reason: 'lakh is rupees');
      expect(line('2.5 crore'), '25,000,000.00 INR');
      expect(line('2 million eur'), '2,000,000.00 EUR');
    });
  });

  group('arithmetic', () {
    test('evaluates basic expressions', () {
      expect(line('2 + 2 * 3'), '8');
      expect(line('(2 + 2) * 3'), '12');
      expect(line('10 / 4'), '2.5');
      expect(line('2 ^ 10'), '1,024');
      expect(line('-5 + 3'), '-2');
      expect(line('7 mod 3'), '1');
    });

    test('reads the ×, ÷ and − signs', () {
      expect(line('3 × 49 usd'), '147.00 USD');
      expect(line('10 ÷ 4'), '2.5');
      expect(line('10 − 3'), '7');
      expect(line('3 x 49 usd'), '147.00 USD');
      expect(line('3 * 49 usd'), '147.00 USD');
    });

    test('strips thousands separators', () {
      expect(line('1,250 + 750'), '2,000');
      expect(line('1_000_000 / 4'), '250,000');
    });

    test('keeps commas as argument separators', () {
      expect(line('max(1, 250)'), '250');
      expect(line('min(4, 9, 2)'), '2');
      // Unspaced pairs never close on a group of three, so they stay a list.
      expect(line('max(10,20,30)'), '30');
    });

    test('reads numbers grouped in lakh and crore', () {
      expect(line('70,00,000 / 2'), '3,500,000');
      expect(line('4,02,49,440 - 40,249,440'), '0');
    });

    test('cleans binary float noise', () {
      expect(line('0.1 + 0.2'), '0.3');
      expect(line('1.1 * 3'), '3.3');
    });

    test('groups large results and honours 6 decimal places', () {
      expect(line('1234567 + 0'), '1,234,567');
      expect(line('2 / 3'), '0.666667');
    });

    test('handles a leading or trailing equals sign', () {
      expect(line('= 5 * 5'), '25');
      expect(line('5 * 5 ='), '25');
    });

    test('accepts natural-language operators without fragile phrasing', () {
      expect(line('8 plus 9'), '17');
      expect(line('8 and 9'), '17');
      expect(line('20 with 4'), '24');
      expect(line('20 minus 3'), '17');
      expect(line('20 subtract 3'), '17');
      expect(line('20 without 3'), '17');
      expect(line('6 times 7'), '42');
      expect(line('6 multiplied by 7'), '42');
      expect(line('6 multiply by 7'), '42');
      expect(line('6 mul 7'), '42');
      expect(line('20 divided by 4'), '5');
      expect(line('20 divide by 4'), '5');
    });

    test('multiplies adjacent parenthesised expressions', () {
      expect(line('6 (3)'), '18');
      expect(line('(2 + 1)(4 + 2)'), '18');
      expect(line('2(3 + 4)'), '14');
    });

    test('supports integer bitwise operations', () {
      expect(line('6 & 3'), '2');
      expect(line('6 | 3'), '7');
      expect(line('6 xor 3'), '5');
      expect(line('1 << 8'), '256');
      expect(line('256 >> 4'), '16');
    });

    test('composes boolean operators with comparisons', () {
      expect(line('3 > 2 and 5 > 4'), 'true');
      expect(line('3 > 4 or 5 > 4'), 'true');
      expect(line('true or false == true'), 'true');
    });

    test('reads a written equation as a comparison', () {
      expect(line('2 + 2 = 4'), 'true');
      expect(line('1 meter 20 cm = 120 cm'), 'true');
      expect(line('2 + 2 = 5'), 'false');
    });
  });

  group('percentages', () {
    test('X% of Y', () {
      expect(line('20% of 80'), '16');
      expect(line('15% of 250'), '37.5');
    });

    test('value + X% and value - X%', () {
      expect(line('1,250 + 8%'), '1,350');
      expect(line('200 - 10%'), '180');
    });

    test('X% off and X% on', () {
      expect(line('20% off 50'), '40');
      expect(line('20% on 50'), '60');
    });

    test('X as a % of Y', () {
      expect(line('25 as a % of 200'), '12.5');
      expect(line('25 as % of 200'), '12.5');
    });

    test('relative percentage increase and reduction', () {
      expect(line(r'$70 as a % on $20'), '250');
      expect(line(r'$20 as a % off $70'), '71.428571');
    });

    test('solves the base behind a percentage result', () {
      expect(line('5% of what is 6 EUR'), '120.00 EUR');
      expect(line('5% on what is 6 EUR'), '5.71 EUR');
      expect(line('5% off what is 6 EUR'), '6.32 EUR');
    });

    test('accepts the word "percent" wherever "%" works', () {
      expect(line('20 percent of 80'), '16');
      expect(line('1250 + 8 percent'), '1,350');
      expect(line('25 as a percent of 200'), '12.5');
      expect(line('50 pct of 40'), '20');
      expect(line('20 percent off 50'), '40');
    });

    test('bare percentage is a fraction', () {
      expect(line('50%'), '0.5');
    });

    test('percentages bind tighter than addition', () {
      expect(line('20% of 80 + 5'), '21');
      expect(line('10% of 50 * 2'), '10');
    });
  });

  group('units', () {
    // KAP-499: a measurement shows two decimals at most, as money does, and
    // three significant digits below one, so nothing small reads as 0.
    test('rounds a measurement to two decimals, or three digits below one', () {
      expect(line('9 km in miles'), '5.59 mi');
      expect(line('12400 km in miles'), '7,705 mi');
      expect(line('0.01 km in miles'), '0.00621 mi');
      expect(line('-9 km in miles'), '-5.59 mi');
      expect(line('1 inch in cm'), '2.54 cm');
      expect(line('0.5 km in m'), '500 m');
      expect(line('1 mm in km'), '0.000001 km');
      expect(line('1 nm in km'), '1e-12 km');
      expect(line('2 / 3 km'), '0.667 1/km');
      expect(line('1 mi + 1 km in km'), '2.61 km', reason: 'mixed units');
      expect(line('1 / 3'), '0.333333', reason: 'a plain number keeps six');
      expect(line('10 eur / 3'), '3.33 EUR', reason: 'money keeps exactly two');
    });

    test('never hides the decimals a number on the line was written with', () {
      expect(line('2.345 kg + 1 kg'), '3.345 kg');
      expect(line('1.375 kg'), '1.375 kg');
      expect(line('Flour 1.375 kg'), '1.375 kg');
      expect(line('1.375 mi + 1 km in km'), '3.213 km', reason: 'mixed units');
      expect(line('1.5 mi + 1 km in km'), '3.41 km', reason: 'mixed units');
      expect(line('9 km in miles'), '5.59 mi');
      expect(line('1.1234567 kg'), '1.123457 kg', reason: 'six at most');
    });

    // KAP-512: a conversion to a larger unit keeps the digits it was typed
    // with, as a measurement keeps its written decimals.
    test('keeps the digits a measurement was typed with in a larger unit', () {
      expect(line('2.345 m to km'), '0.002345 km');
      expect(line('2.345 metres in km'), '0.002345 km');
      expect(line('2.345 g in kg'), '0.002345 kg');
      expect(line('-2.345 m to km'), '-0.002345 km');
      expect(line('1234 m to km'), '1.234 km');
      expect(line('1234 s to h'), '0.3428 h');
      expect(line('2.345 m to mi'), '0.001457 mi');
      expect(doc('run = 2.345 m to km\nrun'), {
        0: '0.002345 km',
        1: '0.002345 km',
      });
      expect(doc('2.345 m to km\n1 km\ntotal')[2], '1.002345 km');
    });

    test('a conversion grows no digits that were not typed', () {
      expect(line('1500 m to mi'), '0.932 mi', reason: 'zeros only place it');
      expect(line('5 m to km'), '0.005 km');
      expect(line('10 m / 3 to km'), '0.00333 km', reason: 'a quotient');
      expect(line('2.345 km to m'), '2,345 m', reason: 'a smaller unit');
      expect(
        line('1.111 ft to inches'),
        '13.332 in',
        reason: 'a smaller unit keeps the decimals it was written with',
      );
      expect(line('20.5 degC to degF'), '68.9 °F');
      expect(line('12.3456 m to km'), '0.012346 km', reason: 'six at most');
      expect(line('9 km in miles'), '5.59 mi');
      expect(line('1 / 3'), '0.333333');
      expect(line('10 eur / 3'), '3.33 EUR');
      expect(line('2.345 usd to inr'), '187.60 INR', reason: 'money keeps two');
      expect(line('1234 inr to usd'), '15.43 USD', reason: 'money keeps two');
    });

    test('an m before in and a unit converts metres', () {
      expect(line('2.345 m in km'), '0.002345 km');
      expect(line('7 m in ft'), '22.97 ft');
      expect(line('1500 m in mi'), '0.932 mi');
      expect(line('5 sq m in sq ft'), '53.82 ft²');
    });

    test('a unit of several words reads as it did', () {
      expect(line('6 ft 2 in'), '6.17 ft');
      expect(line('6 ft 2 in in cm'), '187.96 cm');
      expect(line('10 fl oz'), '10 floz');
      expect(line('10 fl oz in ml'), '295.74 mL');
      expect(line('5 min'), '5 min');
      expect(line('5 min in s'), '300 s');
      expect(line('5m'), '5 m');
      expect(line('1 nautical mile in km'), '1.85 km');
    });

    // KAP-918: a sum of mixed units keeps the digits each amount was typed
    // with, by the rule a conversion keeps them.
    test(
      'a sum of mixed units keeps the digits each amount was typed with',
      () {
        expect(line('1 km + 2.345 m'), '1.002345 km');
        expect(line('1 km - 2.345 m'), '0.997655 km');
        expect(line('1.2 km + 345 m'), '1.545 km');
        expect(line('1 kg + 250 g'), '1.25 kg');
        expect(line('1 l + 330 ml'), '1.33 L');
        expect(line('5 ft + 2.5 in'), '5.21 ft');
        expect(line('1 km 234 m'), '1.234 km');
        expect(doc('Walk 1 km\nRun 2.345 m\ntotal')[2], '1.002345 km');
      },
    );

    test('a sum of mixed units grows no digits that were not typed', () {
      expect(line('2.345 m + 1 km'), '1,002.345 m', reason: 'a smaller unit');
      expect(line('100 m + 1 km'), '1,100 m');
      expect(line('1 km + 1 m'), '1.001 km');
      expect(line('10 kg + 500 g'), '10.5 kg');
      expect(line('1 h + 30 min'), '1.5 h');
      expect(line('1 h + 25 min'), '1.42 h');
      expect(line('2 ft + 6 in'), '2.5 ft');
      expect(line('20 degC + 9 degF'), '25 °C');
      expect(line('1 km + 2 km'), '3 km');
      expect(line('€10 + \$2.345'), '11.17 EUR', reason: 'money keeps two');
    });

    test(
      'totals and reads a measurement in the decimals it was written with',
      () {
        const recipe = 'Flour 1.375 kg\nSugar 0.25 kg';
        expect(doc('$recipe\ntotal')[2], '1.625 kg');
        expect(
          engine.evaluateDocumentWithSummary(recipe).totalText,
          isNull,
          reason: 'stated sizes add up only under a total line',
        );
        expect(
          engine.evaluateDocumentWithSummary('$recipe\ntotal').totalDetail,
          contains('Flour 1.375 kg'),
        );
        expect(
          engine.evaluateDocumentWithSummary('1.375 kg + 2 kg').totalText,
          '3.375 kg',
        );
        expect(doc('w = 1.375 kg\nw\nw * 2'), {
          0: '1.375 kg',
          1: '1.375 kg',
          2: '2.750 kg',
        });
        expect(doc('9 km in miles\n1 km in miles\ntotal')[2], '6.21 mi');
      },
    );

    test('copies a rounded measurement in full', () {
      expect(
        engine.evaluateDocument('9 km in miles')[0]!.copyText,
        '5.59234073014 mi',
      );
    });

    test('converts length', () {
      expect(line('10 km to miles'), '6.21 mi');
      expect(line('12 in to cm'), '30.48 cm');
      expect(line('2 ft + 6 in'), '2.5 ft');
    });

    test('converts mass and volume', () {
      expect(line('5 kg to lb'), '11.02 lb');
      expect(line('2 l to ml'), '2,000 mL');
    });

    test('converts temperature with offsets', () {
      expect(line('100 degC to degF'), '212 °F');
      expect(line('32 degF to degC'), '0 °C');
    });

    test('treats a same-unit sum as a difference, not a re-basing', () {
      expect(line('20 degC + 5 degC'), '25 °C');
    });

    test('builds compound units', () {
      expect(line('100 km / 2 h'), '50 km/h');
      expect(line('120 km/h to mph'), '74.56 mph');
    });

    test('cancels units that divide out', () {
      expect(line('10 km / 2 m'), '5,000');
      expect(line('1 GB / 1 MB'), '1,000');
    });

    test('keeps compact data-unit symbols case-sensitive', () {
      expect(line('1 B in b'), '8 b');
      expect(line('1 MB in Mb'), '8 Mb');
      expect(line('1 Mb in kB'), '125 kB');
      expect(line('1 mB in B'), '0.001 B');
      expect(line('1 gb'), '1 GB', reason: 'common lowercase input is allowed');
    });

    test('resolves "in" as inches only when no unit follows', () {
      expect(line('10 in'), '10 in');
      expect(line('10 in + 2 in'), '12 in');
      expect(line('10 in to cm'), '25.4 cm');
      expect(line('1 ft in inches'), '12 in');
    });

    test('accepts plural and long unit names', () {
      expect(line('3 hours to minutes'), '180 min');
      expect(line('2 kilometers to meters'), '2,000 m');
    });

    test('adds adjacent mixed-unit amounts as one measurement', () {
      expect(line('1 meter 20 cm'), '1.2 m');
      expect(line('5 ft 6 in'), '5.5 ft');
      expect(line('1 h 30 min'), '1.5 h');
    });

    test('understands written square and cubic units', () {
      expect(line('20 sq cm'), '20 cm²');
      expect(line('30 cubic inches'), '30 in³');
      expect(line('2 m * 3 m'), '6 m²');
      expect(line('11 cbm'), '11 m³');
    });

    // KAP-918: the in after sq or cu is inches, not the word that converts.
    test('reads sq in and cu in as square and cubic inches', () {
      expect(line('5 sq in'), '5 in²');
      expect(line('3 cu in'), '3 in³');
      expect(line('5 square in'), '5 in²');
      expect(line('3 cubic in'), '3 in³');
      expect(line('3 cb in'), '3 in³');
      expect(line('Tile: 36 sq in'), '36 in²');
      expect(line('5 sq in + 2 sq in'), '7 in²');
      expect(line('12 sq in in sq cm'), '77.42 cm²');
      expect(line('1 sq ft in sq in'), '144 in²');
      expect(line('10 cu in to ml'), '163.87 mL');
      expect(line('10 in'), '10 in');
      for (final unit in ['ft', 'yd', 'mi', 'm', 'cm', 'mm', 'km']) {
        expect(line('5 sq $unit'), '5 $unit²', reason: unit);
        expect(line('3 cu $unit'), '3 $unit³', reason: unit);
      }
      for (final prose in [
        'Times Square in New York',
        'Meet at the square in town',
        '5 square in the garden',
        'cubic in shape',
      ]) {
        expect(line(prose), isNull, reason: prose);
      }
    });

    test('supports screen and print units at familiar defaults', () {
      expect(line('12 pt in px'), '16 px');
      expect(line('1 inch in px'), '96 px');
      expect(line('1 em in px'), '16 px');
      expect(line('2 pints to ml'), '946.35 mL');
    });

    test('lets a note set its pixel density and em size', () {
      expect(doc('ppi = 192\n1 inch in px\nem = 20px\n1.2 em in px'), {
        0: '192',
        1: '192 px',
        2: '20 px',
        3: '24 px',
      });
    });

    test('accepts multi-word and less common everyday units', () {
      expect(line('1 nautical mile in km'), '1.85 km');
      expect(line('1 furlong in meters'), '201.17 m');
      expect(line('1 stone in pounds'), '14 lb');
      expect(line('1 carat in grams'), '0.2 g');
      expect(line('1 acre in square meters'), '4,046.86 m²');
      expect(line('1 line in pt'), '12 pt');
    });

    test('derives long-form SI prefixes instead of requiring a fixed list', () {
      expect(line('1 picometer in meters'), '1e-12 m');
      expect(line('1 femtosecond in seconds'), '1e-15 s');
      expect(line('2 gigameters in km'), '2,000,000 km');
      expect(line('3 milliwatts in watts'), '0.003 W');
      expect(line('4 micrograms in mg'), '0.004 mg');
      expect(line('1 year in days'), '365 day');
      expect(line('round(1 month in days)'), '30 day');
    });
  });

  group('currency', () {
    test('converts between codes', () {
      expect(line('100 usd to eur'), '50.00 EUR');
      expect(line('100 USD to GBP'), '25.00 GBP');
      expect(line('50 eur to usd'), '100.00 USD');
    });

    test('accepts every loaded currency code without a space', () {
      for (final code in _rates.keys) {
        expect(line('10${code.toLowerCase()}'), '10.00 $code', reason: code);
      }
    });

    test('treats rs as an INR shorthand', () {
      expect(line('10rs'), line('10inr'));
      expect(line('10RS'), '10.00 INR');
      expect(line('10rs + 5inr'), '15.00 INR');
    });

    test('accepts "in" for currency conversion', () {
      expect(line('100 usd in eur'), '50.00 EUR');
    });

    test('reads currency symbols before and after the amount', () {
      expect(line(r'$100 to EUR'), '50.00 EUR');
      expect(line('100 \$ to EUR'), '50.00 EUR');
      expect(line('€20 to usd'), '40.00 USD');
    });

    test('mixes codes in one expression', () {
      expect(line('50 EUR + 20 usd'), '60.00 EUR');
    });

    test('always shows two decimals for money', () {
      expect(line('10 usd / 3'), '3.33 USD');
      expect(line(r'$1234.5 + 0'), '1,234.50 USD');
    });

    test('adds a bare number to a money amount', () {
      expect(line('100 usd + 5'), '105.00 USD');
    });

    test('produces nothing when the rate is unknown', () {
      expect(line('100 usd to xyz'), isNull);
    });

    test('produces nothing at all when no rates are loaded', () {
      engine = CalcEngine();
      expect(line('100 usd to eur'), isNull);
      // Non-currency math must still work offline.
      expect(line('2 + 2'), '4');
    });
  });

  group('functions and constants', () {
    test('evaluates functions', () {
      expect(line('sqrt(16)'), '4');
      expect(line('round(2.567, 2)'), '2.57');
      expect(line('abs(-7)'), '7');
      expect(line('hypot(3, 4)'), '5');
    });

    test('evaluates trigonometry in radians and degrees', () {
      expect(line('sin(pi/2)'), '1');
      expect(line('sin(90 deg)'), '1');
    });

    test('keeps units through unit-safe functions', () {
      expect(line('round(2.6 km)'), '3 km');
    });

    test('accepts calculator-style functions without mandatory brackets', () {
      expect(line('sqrt 16'), '4');
      expect(line('cbrt 8'), '2');
      expect(line('abs -7'), '7');
      expect(line('fact 5'), '120');
      expect(line('5!'), '120');
      expect(line('sin 90 deg'), '1');
    });

    test('supports N-th roots and logarithms with a written base', () {
      expect(line('root 3 (27)'), '3');
      expect(line('root 2 (81)'), '9');
      expect(line('log 2 (8)'), '3');
    });

    test('accepts long inverse-trigonometry names', () {
      expect(line('arcsin(0)'), '0');
      expect(line('arccos(1)'), '0');
      expect(line('arctan(0)'), '0');
    });

    test('compares compatible units in min, max, and median', () {
      expect(line('min(1 m, 50 cm)'), '50 cm');
      expect(line('max(1 m, 50 cm)'), '1 m');
      expect(line('median(1 m, 50 cm, 2 m)'), '1 m');
      expect(line('median(50 cm, 2 m)'), '125 cm');
    });

    test('random supports an optional range', () {
      final zeroToOne = double.parse(line('random()')!);
      final tenToTwenty = double.parse(line('random(10, 20)')!);
      expect(zeroToOne, inInclusiveRange(0, 1));
      expect(tenToTwenty, inInclusiveRange(10, 20));
    });
  });

  group('running scope', () {
    test('carries variables down the document', () {
      expect(doc('subtotal = 42\nsubtotal * 3'), {0: '42', 1: '126'});
    });

    // A name the note chooses is that name from then on, whatever the word
    // means to the calculator elsewhere.
    test('any word can be a variable', () {
      for (final name in [
        'min',
        'max',
        'sum',
        'avg',
        'log',
        'ln',
        'round',
        'sqrt',
        'mod',
        'a',
        'in',
        'to',
        'per',
        'of',
        'on',
        'with',
        'hex',
        'dec',
        'lakh',
      ]) {
        expect(doc('$name = 7\n$name * 2\n$name + 1'), {
          0: '7',
          1: '14',
          2: '8',
        }, reason: name);
      }
      // Before this, `min = 7` compared a minute with seven and said false.
      expect(doc('min = 7\nmin * 2'), {0: '7', 1: '14'});
      // A colon is not enough for a word that already means something:
      // `min: 18` is a setting far more often than a definition.
      expect(doc('min: 18\nWalk 20 min')[1], '20 min');
      expect(doc('sum = 7\n1\nsum'), {0: '7', 1: '1', 2: '7'});
      // A call is still a call.
      expect(doc('min = 7\nmin(3, 5)'), {0: '7', 1: '3'});
    });

    test('a joining word needs = to become a variable', () {
      // `To: 5 people` is prose far more often than a definition, and taking
      // it as one would stop `to` converting further down.
      expect(doc('to: 5 people\n5 km to m'), {1: '5,000 m'});
    });

    test('supports colon assignment', () {
      expect(doc('Groceries: 120\nGroceries / 4'), {0: '120', 1: '30'});
    });

    test('exposes prev, sum, total and avg', () {
      final result = doc('10\n20\n30\nprev\nsum\ntotal\navg\naverage');
      expect(result[3], '30');
      expect(result[4], '60');
      expect(result[5], '60');
      expect(result[6], '20');
      expect(result[7], '20');
    });

    test('treats a leading operator as a continuation of the line above', () {
      expect(doc('100\n+ 50\n* 2'), {0: '100', 1: '150', 2: '300'});
    });

    test('does not treat a leading minus as a continuation', () {
      expect(doc('100\n-5'), {0: '100', 1: '-5'});
    });

    test('lets a user variable shadow a unit name', () {
      expect(doc('h = 5\nh * 2'), {0: '5', 1: '10'});
    });

    test('keeps a running total across currencies of one kind', () {
      final result = doc('10 usd\n20 usd\nsum');
      expect(result[2], '30.00 USD');
    });

    test(
      'exposes the final running total without double-counting readouts',
      () {
        final result = engine.evaluateDocumentWithSummary(
          'a = 10\nb = 20\navg',
        );

        expect(result.results[2]!.text, '15');
        expect(result.totalText, '30');
        expect(
          engine.evaluateDocumentWithSummary('notes only').totalText,
          isNull,
        );

        final converted = engine.evaluateDocumentWithSummary(
          '10 usd\n20 usd\ntotal\ntotal to eur',
        );
        expect(converted.results[2]!.text, '30.00 USD');
        expect(converted.results[3]!.text, '15.00 EUR');
        expect(converted.totalText, isNull, reason: "the note's own total");
      },
    );
  });

  group("the note's total", () {
    String? total(String body) =>
        engine.evaluateDocumentWithSummary(body).totalText;

    String? freshTotal(String body) => CalcEngine(
      ratesPerUsd: _rates,
    ).evaluateDocumentWithSummary(body).totalText;

    test('leaves out a line worked out from another result', () {
      const body = 'Total spend = 412 + 896 + 38\nPer person = total / 2';
      expect(total(body), '1,346');
      expect(doc(body), {0: '1,346', 1: '673'}, reason: 'results are as shown');
    });

    test('adds a plain list up as it always did', () {
      expect(total('Rent = 1200\nFood = 300'), '1,500');
      expect(total('Rent = 1200\nFood = 300\nTax 5\n20 + 5'), '1,525');
    });

    test('leaves a total of the list under it out of the footer', () {
      const body = 'Rent = 1200\nFood = 300\nTotal = Rent + Food';
      expect(total(body), '1,500');
      expect(doc(body)[2], '1,500', reason: 'the line still shows its result');
    });

    test('leaves out a line that reads prev, sum or avg', () {
      expect(total('a = 10\nb = 20\nprev * 2'), '30');
      expect(total('a = 10\nb = 20\nsum + 5'), '30');
      expect(total('a = 10\nb = 20\navg * 4'), '30');
    });

    test('does not count a readout or conversion of a derived value', () {
      expect(total('Rent = 1200 usd\nRent in eur'), '1,200.00 USD');
      expect(total('100 usd\n200 usd\nper person = sum / 2 usd'), '300.00 USD');
    });

    test('hides the footer under a total or sum line of the note\'s own', () {
      const derived = 'Rent = 1200\nFood = 300\nTotal = Rent + Food';
      expect(total('$derived\ntotal'), isNull);
      expect(total('$derived\nsum'), isNull);
      const priced = 'Rent = 1200 usd\nFood = 300 usd\nTotal = Rent + Food';
      expect(total('$priced\ntotal in eur'), isNull);
      expect(total('$priced\nsum to eur'), isNull);
    });

    test('brings the footer back when the total line goes, and back again', () {
      const body = 'Rent = 1200\nFood = 300\nPer person = Rent / 2';
      for (final (edited, expected) in [
        (body, '1,500'),
        ('$body\ntotal', null),
        (body, '1,500'),
        ('$body\nsum', null),
        (body, '1,500'),
      ]) {
        expect(total(edited), expected, reason: edited);
        expect(total(edited), freshTotal(edited), reason: 'as a fresh engine');
      }
    });

    test('reads the total in a list item as the plain line does', () {
      const above = 'Design: €1800\n+ 500';
      List<String?> read(String line) {
        final read = engine.evaluateDocumentWithSummary('$above\n$line');
        return [read.results[2]?.text, read.totalText];
      }

      final plain = {
        for (final words in ['Total', 'Sum', 'Total in EUR'])
          words: read(words),
      };
      expect(plain['Total'], ['2,300.00 EUR', null]);
      // A markdown list reaches the calculator as a bullet, and a markdown
      // task as two marks.
      for (final mark in ['• ', '◦ ', '▪ ', '☐ ', '☑ ', '  • ', '• •   ']) {
        for (final MapEntry(key: words, value: expected) in plain.entries) {
          expect(read('$mark$words'), expected, reason: '$mark$words');
        }
      }
    });

    test('keeps an item that says more than total as text', () {
      final read = engine.evaluateDocumentWithSummary(
        'Design: €1800\n• Total cost of ownership',
      );
      expect(read.results[1], isNull);
      expect(read.totalText, '1,800.00 EUR');
    });

    test('keeps the footer under an avg or prev line', () {
      expect(total('Rent = 1200\nFood = 300\navg'), '1,500');
      expect(total('Rent = 1200\nFood = 300\nprev'), '1,500');
      expect(total('Rent = 1200\nFood = 300\nprev * 2'), '1,500');
    });

    test('keeps the footer when a variable is named total', () {
      const issue = 'Total spend = 412 + 896 + 38\nPer person = total / 2';
      expect(total(issue), '1,346');
      expect(total('total = 5\nextra = 3'), '8');
    });

    test('drops an add-on such as a tip, by design', () {
      expect(
        total('Dinner = 80\nTip = Dinner * 15%'),
        '80',
        reason: 'a total that counts a derived line twice is the worse error',
      );
    });

    test('follows an edit that turns a plain line derived, and back', () {
      const lines = ['a = 10', 'b = 5', 'c = 7'];
      for (final (body, expected) in [
        (lines.join('\n'), '22'),
        ('a = 10\nb = a * 2\nc = 7', '17'),
        (lines.join('\n'), '22'),
        ('a = 10\nb = 5\nc = b * 2', '15'),
        (lines.join('\n'), '22'),
      ]) {
        expect(total(body), expected, reason: body);
        expect(total(body), freshTotal(body), reason: 'as a fresh engine');
      }
    });

    test('follows a referenced variable being renamed or deleted', () {
      const body = 'price = 10\nitem = price * 2\nextra = 5';
      expect(total(body), '15');
      for (final (edited, expected) in [
        ('cost = 10\nitem = price * 2\nextra = 5', '15'),
        ('item = price * 2\nextra = 5', '5'),
        (body, '15'),
      ]) {
        expect(total(edited), expected, reason: edited);
        expect(total(edited), freshTotal(edited), reason: 'as a fresh engine');
      }
    });
  });

  group('each amount counts once', () {
    DocumentEvaluation read(String body, [CalcEngine? using]) =>
        (using ?? engine).evaluateDocumentWithSummary(body);

    String? total(String body) => read(body).totalText;

    String? hover(String body, int index) =>
        read(body).results[index]?.count?.text;

    bool? marked(String body, int index) =>
        read(body).results[index]?.count?.mark;

    test(
      'counts a conversion, a bare reference or a sum of names as nothing',
      () {
        const priced = 'price = 100 usd\nprice in eur\nprice';
        expect(total(priced), '100.00 USD');
        expect(hover(priced, 1), 'Not added again: restates price');
        expect(hover(priced, 2), 'Not added again: restates price');
        expect(marked(priced, 1), isFalse, reason: 'left out by rule, no mark');
        const sums = 'rent = 1200\nfood = 300\nrent + food';
        expect(total(sums), '1,500');
        expect(hover(sums, 2), "Not added: it's worked out from rent and food");
        expect(marked(sums, 2), isFalse, reason: 'left out by rule, no mark');
      },
    );

    test('counts only what a line of money adds to a name, and leaves out '
        'a plain one', () {
      expect(total('flights = 412 eur\nflights + 20 eur'), '432.00 EUR');
      expect(total('flights = 412 eur\n20 eur + flights'), '432.00 EUR');
      expect(total('flights = 412 eur\nflights - 10%'), '370.80 EUR');
      expect(total('a = 10\nb = a + 5\nc = 7'), '17');
      expect(
        hover('a = 10\nb = a + 5\nc = 7', 1),
        "Not added: it's worked out from a",
      );
    });

    test('counts a line that sets a name to an amount, not one that reads '
        'a name', () {
      expect(total('hotel = 96 eur * 7'), '672.00 EUR');
      expect(total('dinner = 80\ntip = dinner * 15%'), '80');
      expect(
        hover('a = 1\nb = 2\nc = 3\nd = a + b * c', 3),
        "Not added: it's worked out from a, b and c",
      );
    });

    test('counts a name that is redefined once', () {
      const twice = 'flights = 412 eur\nflights = 412 eur';
      expect(total(twice), '412.00 EUR');
      expect(hover(twice, 0), 'Not in the total: flights is set again below');
      expect(total('x = 5\nx = 7'), '7');
      expect(total('x = 5\nx = x + 1'), '5', reason: 'x + 1 is worked out');
    });

    test('retires the money a budget was built from, and leaves out plain '
        'lines worked out from names', () {
      const budget =
          'rent = 1000 eur\nutilities = 200 eur\nmonthly = rent + utilities\n'
          'yearly = monthly * 12';
      expect(total(budget), '14,400.00 EUR');
      expect(hover(budget, 0), 'Not in the total: used as a base by yearly');
      expect(hover(budget, 2), 'Not added again: restates rent and utilities');
      expect(total('a = 10\nb = a + 5\nc = b * 2'), '10');
      expect(total('a = 10\nb = a + 5\nb'), '10');
    });

    test('counts a plain name built up from itself as it was first given, '
        'and money as it ends up', () {
      expect(total('x = 5\nx = x + 1\nx = x * 2'), '5');
      expect(total('x = 5\nx = x + 1\ny = x / 2'), '5');
      expect(total('x = 5\nx = x + 1\nx = 9'), '9', reason: 'a new amount');
      const balance =
          'balance = 100 eur\nbalance = balance - 20 eur\nbalance = balance * 2';
      expect(total(balance), '160.00 EUR', reason: 'money builds on itself');
    });

    test('totals in money when any line has a currency amount', () {
      const grocery = 'Flour 2 kg \$3\nSugar 1 kg \$2';
      expect(total(grocery), '5.00 USD');
      const mixed = 'a = 2 kg\n\$3\nb = 1 kg\n\$2';
      expect(total(mixed), '5.00 USD');
      expect(marked(mixed, 0), isTrue);
      expect(hover(mixed, 0), "Not in the total: kg doesn't add to USD");
      expect(read(mixed).results[0]!.count!.into, 'USD');
      expect(
        total('a = 2 kg\nb = 3 kg'),
        '5 kg',
        reason: 'no money, first unit',
      );
      expect(total('a = 2 kg\nb = 3 km'), '2 kg');
    });

    test('names a bounded number of amounts in the total hover', () {
      final body = [for (var i = 1; i <= 25; i++) 'a$i = $i'].join('\n');
      final detail = read(body).totalDetail!;
      expect(detail, startsWith('25 amounts\n'));
      expect(detail, contains('a20 20, and 5 more'));
      expect(detail, isNot(contains('a21')));
      final unjoined = [for (var i = 1; i <= 25; i++) 'k$i = $i kg'].join('\n');
      final left = read('\$1\n$unjoined').totalDetail!;
      expect(left, contains('and 5 more'));
    });

    test('counts a conversion of a typed amount, not of a name', () {
      const kitchen = 'Tiles 4200 eur to usd';
      expect(total(kitchen), '8,400.00 USD');
      expect(marked(kitchen, 0), isNull);
      expect(
        total('Tiles 4200 eur to usd\nLabor 800 usd'),
        '9,200.00 USD',
        reason: 'both count',
      );
      const rent = 'rent = 1000 eur\nrent to usd';
      expect(total(rent), '1,000.00 EUR');
      expect(hover(rent, 1), 'Not added again: restates rent');
      expect(
        total('rent = 1000 eur\nrent to usd\n5 km to miles'),
        '1,000.00 EUR',
      );
    });

    test('counts a labelled redefinition once', () {
      const body = 'Lunch = \$10\nLunch = Burger \$12';
      expect(total(body), '12.00 USD');
      expect(hover(body, 0), 'Not in the total: Lunch is set again below');
      expect(total('$body\nLunch = Pizza \$9'), '9.00 USD');
    });

    test('takes a rate of money as the input of a line that multiplies it', () {
      const rate = 'nightly = 128 eur\nhotel = nightly * 7';
      expect(total(rate), '896.00 EUR');
      expect(hover(rate, 0), 'Not in the total: used as a rate by hotel');
      expect(hover(rate, 1), isNull);
      expect(total('nightly = 128 eur\nhotel = 7 * nightly'), '896.00 EUR');
    });

    test('takes a rate of money and a count as the input of their product', () {
      const body = 'nightly = 128 eur\nnights = 7\nhotel = nightly * nights';
      expect(total(body), '896.00 EUR');
      expect(hover(body, 0), 'Not in the total: used as a rate by hotel');
      expect(hover(body, 1), 'Not in the total: used as a count by hotel');
    });

    test('keeps the base of a share or a percentage, and leaves the share '
        'out', () {
      expect(total('dinner = 80\nshare = dinner / 2'), '80');
      expect(total('dinner = 80\ntip = 15% * dinner'), '80');
      expect(total('dinner = 80\nx = 160 / dinner'), '80');
      expect(total('hours = 40\nrate = 25\npay = hours * rate'), '65');
    });

    test('lets a redefinition replace a name, worked out or not', () {
      const body = 'nightly = 128 eur\nhotel = nightly * 7\nhotel = 800 eur';
      expect(total(body), '800.00 EUR');
      expect(hover(body, 1), 'Not in the total: hotel is set again below');
      const worked = 'nightly = 128 eur\nhotel = 800 eur\nhotel = nightly * 7';
      expect(total(worked), '896.00 EUR');
      expect(hover(worked, 1), 'Not in the total: hotel is set again below');
    });

    test('adds each amount of a kind to the first amount that has a unit', () {
      const body = 'a = 4 usd\nb = 3 eur\ntotal';
      expect(total(body), isNull, reason: "the note's own total");
      expect(read(body).results[2]!.text, '10.00 USD');
      expect(read('b = 3 eur\na = 4 usd\ntotal').results[2]!.text, '5.00 EUR');
    });

    test('leaves out an amount of another kind, and marks it', () {
      const body = 'a = 12 eur\nb = 5 kg\nc = 7';
      expect(total(body), '19.00 EUR', reason: 'the plain 7 is in euros');
      expect(hover(body, 1), "Not in the total: kg doesn't add to EUR");
      expect(marked(body, 1), isTrue);
      expect(marked(body, 2), isNull);
      expect(marked(body, 0), isNull);
    });

    test('leaves a plain number out of a total in a unit other than money', () {
      const body = 'a = 5 kg\nb = 3';
      expect(total(body), '5 kg');
      expect(
        hover(body, 1),
        "Not in the total: it has no unit, so it doesn't add to kg",
      );
      expect(marked(body, 1), isTrue);
    });

    test('adds bare numbers as before where no amount has a unit', () {
      const body = 'a = 5\nb = 7';
      expect(total(body), '12');
      expect(
        read(body).results.values.map((r) => r.count),
        everyElement(isNull),
      );
    });

    test('lets a bare number in once the amount that set the kind is gone', () {
      const body = 'a = 5 kg\na = 6\nb = 4';
      expect(total(body), '10');
    });

    test('reads total, sum and avg from the same amounts', () {
      const body = 'a = 10\nb = 20\nc = a\ntotal\nsum\navg';
      final results = read(body).results;
      expect(results[3]!.text, '30');
      expect(results[4]!.text, '30');
      expect(results[5]!.text, '15');
    });

    test("counts Sanjay's note once", () {
      const body =
          'flights = 412 eur\nflights to usd\nhotel = 96 eur * 7\ntotalLisbon trip\n'
          'flights = 412 eur\nflights to usd\nhotel = 96 eur * 7 nights\n'
          'food = 45 eur * 7\ntotal\ntotal to usd';
      final results = read(body).results;
      expect(results[8]!.text, '1,399.00 EUR');
      expect(results[9]!.text, '2,798.00 USD');
      expect(total(body), isNull, reason: "the note's own total");
      expect(
        results[8]!.count!.text,
        '3 amounts · EUR\nflights 412.00 EUR, hotel 672.00 EUR, food 315.00 EUR',
      );
    });

    test('totals the Lisbon note from the lines worked out from its rates', () {
      const body =
          'Lisbon trip budget\n\nFlights for two\nflights = 412 eur\nflights to usd\n\n'
          'Hotel: 7 nights\nnightly = 128 eur\nnightly * 7\n\n'
          'Food and getting around // rough guess\ndaily = 55 eur\ndaily * 7\n\n'
          'total\ntotal to usd';
      final results = read(body).results;
      expect(
        results[14]!.text,
        '1,693.00 EUR',
        reason: 'nightly * 7 and daily * 7 take the place of their rates',
      );
      expect(marked(body, 6), isTrue, reason: 'the bare 7 has no unit');
    });

    test('says which rates the total used, and from when', () {
      final dated = CalcEngine(ratesPerUsd: _rates, ratesAsOf: '18 Nov 2026');
      final detail = read('a = 4 usd\nb = 3 eur\ntotal', dated).results[2]!;
      expect(
        detail.count!.text,
        '2 amounts · USD · EUR converted at 1 USD = 0.5 EUR '
        '(rates of 18 Nov 2026)\na 4.00 USD, b 3.00 EUR',
      );
      final listed = read('a = 12 eur\nb = 5 kg\ntotal', dated).results[2]!;
      expect(
        listed.count!.text,
        endsWith("Not in the total: line 2 (kg doesn't add to EUR)"),
      );
    });

    test('shows the total hover in the footer', () {
      const body = 'rent = 1200\nfood = 300';
      expect(read(body).totalDetail, '2 amounts\nrent 1,200, food 300');
    });

    test('reads the same through an engine that has read other notes', () {
      for (final body in [
        'nightly = 128 eur\nhotel = nightly * 7\nhotel = 800 eur',
        'a = 12 eur\nb = 5 kg\nc = 7\ntotal',
        'price = 100 usd\nprice in eur\nprice',
        'dinner = 80\nshare = dinner / 2\ntip = dinner * 15%',
        'rent = 1000 eur\nutilities = 200 eur\nmonthly = rent + utilities\nyearly = monthly * 12',
        'balance = 100 eur\nbalance = balance - 20 eur\nbalance = balance * 2',
      ]) {
        final fresh = read(body, CalcEngine(ratesPerUsd: _rates));
        final again = read(body);
        expect(again.totalDetail, fresh.totalDetail, reason: body);
        expect(
          again.results.map((k, v) => MapEntry(k, (v.words, v.count?.text))),
          fresh.results.map((k, v) => MapEntry(k, (v.words, v.count?.text))),
          reason: body,
        );
      }
    });
  });

  group('an item written twice (KAP-975)', () {
    CalcEngine inr() => CalcEngine(ratesPerUsd: _rates, defaultCurrency: 'INR');

    DocumentEvaluation read(String body, [CalcEngine? using]) =>
        (using ?? engine).evaluateDocumentWithSummary(body);

    String? text(String body, int index, [CalcEngine? using]) =>
        read(body, using).results[index]?.text;

    String? hover(String body, int index, [CalcEngine? using]) =>
        read(body, using).results[index]?.count?.text;

    test('counts every line with a colon, however often its word comes '
        'back', () {
      const trip = 'Coffee: \$4\nLunch: \$12\nCoffee: \$4';
      expect(read(trip).totalText, '20.00 USD');
      expect(hover(trip, 0), isNull);
      expect(
        read('coffee: \$4\nCoffee: \$4\ncoffee: \$4').totalText,
        '12.00 USD',
      );
      const listed = '$trip\ntotal';
      expect(text(listed, 3), '20.00 USD');
      expect(
        hover(listed, 3),
        '3 amounts · USD\nCoffee 4.00 USD, Lunch 12.00 USD, Coffee 4.00 USD',
      );
      for (final line in [0, 1, 2]) {
        expect(read(listed).results[line]!.shows, isTrue, reason: 'line $line');
        expect(hover(listed, line), isNull, reason: 'line $line');
      }
      expect(text('Coffee: 4\nLunch: 12\nCoffee: 4\ntotal', 3), '20');
      expect(
        read('fee: \$2 * 3\nfee: \$2 * 3').totalText,
        '12.00 USD',
        reason: 'a colon item that works its amount out counts each time too',
      );
    });

    test('still lets "=" give a name a new value in place of the old', () {
      const rent = 'rent = 1200\nrent = 1300';
      expect(read(rent).totalText, '1,300');
      expect(hover(rent, 0), 'Not in the total: rent is set again below');
      const after = 'rent: 1200 eur\nrent: 1300 eur\nrent = 1500 eur';
      expect(read(after).totalText, '2,700.00 EUR');
      expect(hover(after, 0), isNull);
      expect(hover(after, 1), 'Not in the total: rent is set again below');
    });

    test('a line below reads the latest value and takes the place of that '
        'line alone', () {
      const nightly = 'nightly: 128 eur\nnightly: 90 eur\nnightly * 2';
      expect(text(nightly, 2), '180.00 EUR');
      expect(read(nightly).totalText, '308.00 EUR');
      expect(hover(nightly, 0), isNull);
      expect(hover(nightly, 1), 'Not in the total: used as a rate by line 3');
      const listed = 'Coffee: \$4\nCoffee: \$5\nCoffee * 2\ntotal';
      expect(text(listed, 2), '10.00 USD');
      expect(text(listed, 3), '14.00 USD');
    });

    test('a total shows the currency its lines show', () {
      const body = 'Coffee: 12.40\nOats: 3.99\ntotal\n\nRs20\ntotal';
      expect(text(body, 0, inr()), '12.40 INR');
      expect(text(body, 2, inr()), '16.39 INR');
      expect(
        hover(body, 2, inr()),
        '2 amounts · INR\nCoffee 12.40 INR, Oats 3.99 INR',
      );
      expect(text(body, 5, inr()), '36.39 INR');
      expect(text(body, 0), '12.40', reason: 'no default currency');
      expect(text(body, 2), '16.39');
      const nights = '3 nights\ntotal\n\nRs20\ntotal';
      expect(text(nights, 1, inr()), '3', reason: 'its line shows no currency');
    });

    test('a total adds up everything above it in the note', () {
      const body = 'Coffee: 4\nLunch: 12\ntotal\n\nCoffee: 4\ntotal';
      expect(text(body, 2), '16');
      expect(hover(body, 2), '2 amounts\nCoffee 4, Lunch 12');
      expect(text(body, 5), '20');
      expect(hover(body, 5), '3 amounts\nCoffee 4, Lunch 12, Coffee 4');
    });

    test('a total names what it added when it was read, and takes the '
        "default currency only where all of that is still in the note's "
        'total', () {
      const set = 'rent = 1200\ntotal\nrent = 1300\ntotal';
      expect(hover(set, 1), '1 amount\nrent 1,200');
      expect(hover(set, 3), '1 amount\nrent 1,300');

      const before = 'rent = 12\nrent = 15\ntotal\nRs20';
      expect(text(before, 2, inr()), '15.00 INR');
      expect(hover(before, 2, inr()), '1 amount · INR\nrent 15.00 INR');

      const after = 'y = 3\nx = 5\ntotal\nx = 6\nRs20';
      expect(text(after, 2, inr()), '8', reason: 'x = 5 left the total');
      expect(text(after, 3, inr()), '6.00 INR');

      const unread = 'Rs10\ntotal\npachpan thousand rupees\ntotal';
      expect(
        hover(unread, 1, inr()),
        '1 amount · INR\nline 1 10.00 INR',
        reason: 'the line it cannot read is below it',
      );
      expect(hover(unread, 3, inr()), contains('“pachpan thousand”'));

      const mixed = '\$3\nCoffee: 4\ntotal\n5 km\ntotal';
      expect(text(mixed, 4, inr()), endsWith(' INR'));
      expect(hover(mixed, 4, inr()), contains("km doesn't add to INR"));
    });

    test("Sanjay's note on 1.35.53 adds up to 22.89 INR, then 884.29 INR", () {
      const note =
          'Welcome to Kapy Notes\n\nThis note is also a calculator.\n\n'
          'Coffee: 12.40\nOats: 3.99\nPastries: 6.50\n\ntotal\n\n'
          'Edit any number above and the results keep up. Everything else '
          'stays exactly as you wrote it.\n\n'
          'Now try 20% of 60, or 9 km in miles.\n'
          'Coffee: 12.40\nRs20 + Rs30\n100 m + 50 cm\n10 sq in in sq cm\n'
          'iPhone 16: 799\ntotal';
      final read = inr().evaluateDocumentWithSummary(note, titled: true);
      final shown = {
        for (final MapEntry(key: line, value: result) in read.results.entries)
          if (result.shows) line: result.text,
      };
      expect(shown, {
        4: '12.40 INR',
        5: '3.99 INR',
        6: '6.50 INR',
        8: '22.89 INR',
        13: '12.40 INR',
        14: '50.00 INR',
        15: '100.5 m',
        16: '64.52 cm²',
        17: '799.00 INR',
        18: '884.29 INR',
      });
      expect(read.results[4]!.count, isNull, reason: 'the first Coffee counts');
      expect(read.results[13]!.count, isNull);
      expect(
        read.results[8]!.count!.text,
        '3 amounts · INR\nCoffee 12.40 INR, Oats 3.99 INR, Pastries 6.50 INR',
      );
      expect(
        read.results[18]!.count!.text,
        '6 amounts · INR\n'
        'Coffee 12.40 INR, Oats 3.99 INR, Pastries 6.50 INR, Coffee 12.40 INR, '
        'line 15 50.00 INR, line 18 799.00 INR\n'
        "Not in the total: line 16 (m doesn't add to INR), "
        "line 17 (cm² doesn't add to INR)",
      );
      expect(read.results[8]!.count!.mark, isFalse);
      expect(read.results[18]!.count!.mark, isTrue);
    });
  });

  group('a total in money', () {
    DocumentEvaluation read(String body) =>
        engine.evaluateDocumentWithSummary(body);

    test("counts plain numbers in the money's currency, as Sanjay wrote", () {
      const lines = '5 lakh INR\nrent: 1200\nfood: 300';
      final listed = read('$lines\ntotal');
      expect(listed.results[3]!.text, '501,500.00 INR');
      expect(listed.results[1]!.count, isNull, reason: 'rent is in it');
      expect(listed.results[2]!.count, isNull, reason: 'food is in it');
      expect(
        listed.results[3]!.count!.text,
        '3 amounts · INR\nline 1 500,000.00 INR, rent 1,200, food 300',
      );
      expect(listed.results[3]!.count!.mark, isFalse);
      final footer = read(lines);
      expect(footer.totalText, '501,500.00 INR', reason: 'the header total');
      expect(footer.totalLeavesOut, isFalse);
    });

    test('counts plain numbers written before the money too', () {
      expect(
        read('rent: 1200\n5 lakh INR\ntotal').results[2]!.text,
        '501,200.00 INR',
      );
      expect(
        read('rent = 1200\n\$10\ntotal to eur').results[2]!.text,
        '605.00 EUR',
      );
    });

    test('reads sum and avg from the same amounts', () {
      final results = read('10 usd\n20\nsum\navg').results;
      expect(results[2]!.text, '30.00 USD');
      expect(results[3]!.text, '15.00 USD');
    });

    test('leaves a count of something out, and the total unmarked', () {
      final evaluation = read('Hotel: 7 nights\nnightly = 128 eur\ntotal');
      expect(evaluation.results[2]!.text, '128.00 EUR');
      expect(evaluation.results[0]!.count!.mark, isTrue);
      expect(evaluation.results[2]!.count!.mark, isFalse);
    });

    test('shows no total of headcounts money was multiplied by alone', () {
      const body = 'guests = 12\ncost = \$30 * guests\ncost = guests * 2';
      expect(read(body).totalText, isNull, reason: 'guests is a count');
      expect(read('guests = 12\nrent = 1200').totalText, '1,212');
      expect(read('a = 12 mangoes\nb = 13 bananas').totalText, '25');
      expect(read('12 mangoes\n13 bananas\ntotal').results[2]!.text, '25');
      final unrated = CalcEngine();
      expect(
        unrated
            .evaluateDocumentWithSummary('flights = 412 eur\nhotel = 300 eur')
            .totalText,
        '712',
        reason: 'before any rates are saved, eur is a word, not a headcount',
      );
    });

    test('takes the place of money worked out again, and leaves out a plain '
        'number worked out again', () {
      const body =
          'Trip\nnightly = 128 eur\nnightly * 7\nx = 4\nx * 2\nlunch = 20 eur';
      final note = read(body);
      expect(note.results[2]!.text, '896.00 EUR');
      expect(note.results[4]!.text, '8');
      expect(
        note.totalText,
        '920.00 EUR',
        reason: 'nightly * 7, x = 4 and lunch, with x * 2 and nightly left out',
      );
      expect(
        note.results[1]!.count?.text,
        'Not in the total: used as a rate by line 3',
      );
      expect(note.results[4]!.count?.text, "Not added: it's worked out from x");
    });

    test('leaves out a plain number a later line multiplies or divides money '
        'by, and counts the money that line makes', () {
      final hotel = read('\$100\nnights = 7\nhotel = nights * \$20\ntotal');
      expect(hotel.results[3]!.text, '240.00 USD');
      expect(hotel.results[1]!.count!.mark, isTrue);
      final split = read('people = 4\nshare = \$120 / people');
      expect(split.totalText, '30.00 USD');
      expect(
        split.results[0]!.count!.text,
        "Not in the total: it has no unit, so it doesn't add to USD",
      );
      expect(split.results[1]!.count, isNull);
      expect(
        read('qty = 3\ncost = qty * 15 usd\ntotal').results[2]!.text,
        '45.00 USD',
      );
      expect(read('guests = 12\ncost = \$30 * guests').totalText, '360.00 USD');
      expect(
        read('guests = 12\ncost = \$30 * guests\ntips = \$20').totalText,
        '380.00 USD',
      );
      expect(
        read(
          'guests = 12\nkids = 3\ncost = \$30 * guests + \$10 * kids',
        ).totalText,
        '390.00 USD',
        reason: 'a sum of products of money and counts is money',
      );
      expect(
        read('x = 4\nx * 2\n\$10').totalText,
        '14.00 USD',
        reason: 'x * 2 is no money, so x = 4 is an amount of its own',
      );
      expect(
        read('n = 5\nn * 2 kg').totalText,
        '10 kg',
        reason:
            'an amount with a unit times a plain count counts, as money does',
      );
      expect(
        read('hours = 6\nrate = 40 eur\nrate * hours').totalText,
        '240.00 EUR',
        reason: 'rate * hours takes the place of the rate',
      );
    });

    test('marks the total, as a line and in the header, when it leaves out '
        'a line it cannot join', () {
      final listed = read('5 lakh INR\nrent: 1200\nboxes = 4 kg\ntotal');
      expect(listed.results[3]!.text, '501,200.00 INR');
      expect(listed.results[2]!.count!.mark, isTrue);
      expect(listed.results[3]!.count!.mark, isTrue);
      expect(
        listed.results[3]!.count!.text,
        endsWith("Not in the total: line 3 (kg doesn't add to INR)"),
      );
      final footer = read('5 lakh INR\nrent: 1200\nboxes = 4 kg');
      expect(footer.totalText, '501,200.00 INR');
      expect(footer.totalLeavesOut, isTrue);
      expect(read('5 lakh INR\nrent: 1200').totalLeavesOut, isFalse);
    });
  });

  // KAP-828: a plain number is in the default currency, the device region's,
  // and the total is shown in it. KAP-889: one in lakh or crore is in rupees.
  group('a plain number in the default currency', () {
    CalcEngine inr() => CalcEngine(ratesPerUsd: _rates, defaultCurrency: 'INR');
    String? say(CalcEngine engine, String body, [int line = 0]) =>
        engine.evaluateDocument(body)[line]?.text;

    test('converts to another currency, as "500 in usd" asks', () {
      final engine = inr();
      expect(say(engine, '500 in usd'), '6.25 USD');
      expect(say(engine, '500 to eur'), '3.13 EUR');
      expect(say(engine, '2 lakh in usd'), '2,500.00 USD');
      expect(say(engine, '1.5 crore in usd'), '187,500.00 USD');
      expect(say(engine, '₹2 lakh in usd'), '2,500.00 USD');
      expect(say(engine, '500 in inr'), '500.00 INR');
      expect(say(engine, '\$10 in inr'), '800.00 INR');
      expect(
        engine.evaluateDocumentWithSummary('500 in usd').results[0]!.shows,
        isTrue,
      );
    });

    test('a scaled amount converted is in rupees wherever the device is', () {
      final usd = CalcEngine(ratesPerUsd: _rates, defaultCurrency: 'USD');
      expect(say(usd, '2 lakh in eur'), '1,250.00 EUR');
      expect(say(usd, '2 lakh in usd'), '2,500.00 USD');
      expect(say(usd, '1.5 crore to usd'), '187,500.00 USD');
      expect(say(usd, '₹100\n2 lakh in usd', 1), '2,500.00 USD');
      expect(say(usd, '500 in eur'), '250.00 EUR');
      expect(say(usd, '2 lakh'), '200,000.00 INR');
    });

    test('the total is in the default currency, other money converted at the '
        'same rates', () {
      final engine = inr();
      final mixed = engine.evaluateDocumentWithSummary(
        'rent: 500\nbooks ₹1000\nlunch \$10\n1.5 crore',
      );
      expect(mixed.totalText, '15,002,300.00 INR');
      expect(
        mixed.totalDetail,
        startsWith('4 amounts · INR · USD converted at 1 INR = 0.0125 USD'),
      );
      expect(
        say(engine, 'rent 500\nlunch \$10\ntotal', 2),
        '1,300.00 INR',
        reason: 'a total line reads the same total',
      );
      expect(say(engine, 'rent 500\nlunch \$10\ntotal in usd', 2), '16.25 USD');
      expect(
        engine.evaluateDocumentWithSummary('\$10\n50 eur').totalText,
        '8,800.00 INR',
        reason: 'two currencies, no plain number',
      );
    });

    // KAP-859: a line that shows, and counts in a total of money, shows it in
    // the default currency, the way the total counts it.
    test('a shown plain number in a total of money is in the default '
        'currency', () {
      final engine = inr();
      Map<int, String> shown(String body) => {
        for (final MapEntry(key: line, value: result)
            in engine.evaluateDocumentWithSummary(body).results.entries)
          if (result.shows) line: result.text,
      };
      final mixed = engine.evaluateDocumentWithSummary(
        'rent: 500\nbooks ₹1000\nlunch \$10\n1.5 crore',
      );
      expect(mixed.results[3]!.text, '15,000,000.00 INR');
      expect(mixed.results[3]!.copyText, contains('INR'));
      expect(shown('rent: 500\nbooks ₹1000\nlunch \$10\n1.5 crore'), {
        0: '500.00 INR',
        3: '15,000,000.00 INR',
      }, reason: 'a plain 500 shows what it adds to the total, KAP-894');
      expect(shown('₹10\n1.5 crore\ntotal'), {
        0: '10.00 INR',
        1: '15,000,000.00 INR',
        2: '15,000,010.00 INR',
      });
      expect(shown('food: 300 + 50\n\$10'), {0: '350.00 INR'});
      expect(shown('1.5 crore\n500 + 2'), {
        0: '15,000,000.00 INR',
        1: '502.00 INR',
      }, reason: 'a crore is rupees, and a sum it counts shows what it adds');
      expect(shown('Hotel: 7 nights\nnightly = 128 eur'), {
        1: '128.00 EUR',
      }, reason: 'a count of something is not money');
      expect(
        CalcEngine(
          ratesPerUsd: _rates,
        ).evaluateDocument('rent 1200\n\$10\ntotal')[0]!.text,
        '1,200',
        reason: 'with no default currency a plain number stays plain',
      );
    });

    // KAP-885: a line takes a currency from what is written on it or the
    // names it reads. KAP-894: one the total counts shows what it adds.
    test('a line that names a value shows what it adds, and one that works '
        'from a name keeps its own units', () {
      final engine = CalcEngine(ratesPerUsd: _rates, defaultCurrency: 'USD');
      Map<int, String> shown(String body) => {
        for (final MapEntry(key: line, value: result)
            in engine.evaluateDocumentWithSummary(body).results.entries)
          if (result.shows) line: result.text,
      };
      expect(shown('lunch \$12\nx = 10\nx * 2\n• y = 5\ny * 3\ntotal'), {
        0: '12.00 USD',
        1: '10.00 USD',
        2: '20',
        3: '5.00 USD',
        4: '15',
        5: '27.00 USD',
      }, reason: 'x * 2 and y * 3 are worked out from a name, and left out');
      expect(shown('rent = 1200\nlunch \$12\ntotal'), {
        0: '1,200.00 USD',
        1: '12.00 USD',
        2: '1,212.00 USD',
      }, reason: 'a name given a plain number counts, and shows what it adds');
      expect(shown('price = \$4\nprice * 3\nlunch \$12'), {
        0: '4.00 USD',
        1: '12.00 USD',
      }, reason: 'a name in money is money');
      expect(shown('lunch \$12\nrent 1200\nfood: 300 + 50\ntotal'), {
        0: '12.00 USD',
        1: '1,200.00 USD',
        2: '350.00 USD',
        3: '1,562.00 USD',
      }, reason: 'a plain amount in a total of money stays as it was');
    });

    // KAP-886: a calculation with no label, no currency written on it and
    // no input that carries one is a plain number. KAP-894: in a total of
    // money it shows what it adds.
    test('a calculation with no currency of its own shows what it adds', () {
      final engine = CalcEngine(ratesPerUsd: _rates, defaultCurrency: 'USD');
      Map<int, String> shown(String body) => {
        for (final MapEntry(key: line, value: result)
            in engine.evaluateDocumentWithSummary(body).results.entries)
          if (result.shows) line: result.text,
      };
      expect(shown('5 lakh rupees\n20% of 300\ntotal'), {
        0: '500,000.00 INR',
        1: '60.00 USD',
        2: '6,310.00 USD',
      });
      expect(
        shown(
          'lunch \$12\n2 * 3\n300 + 50\n10% off 200\nsqrt(16)\n'
          'rent 1200\nfood: 300 + 50\ntaxi 300 + 50\ntip 20% of 300\n'
          '1200\ntotal',
        ),
        {
          0: '12.00 USD',
          1: '6.00 USD',
          2: '350.00 USD',
          3: '180.00 USD',
          4: '4.00 USD',
          5: '1,200.00 USD',
          6: '350.00 USD',
          7: '350.00 USD',
          8: '60.00 USD',
          9: '1,200.00 USD',
          10: '3,712.00 USD',
        },
        reason: 'every line the total counts shows what it adds',
      );
      expect(shown('lunch \$12\n\$5 * 3'), {
        1: '15.00 USD',
      }, reason: 'a currency written on the line is its own');
    });

    // KAP-1089: a line that starts with an operator now counts, in the place
    // of the line it carries on, so `+ 12` is in the total and shows in the
    // default currency as every line the total counts does.
    test('a line worked out from the one above or from the total shows as '
        'it did before KAP-886', () {
      final engine = CalcEngine(ratesPerUsd: _rates, defaultCurrency: 'USD');
      Map<int, String> shown(String body) => {
        for (final MapEntry(key: line, value: result)
            in engine.evaluateDocumentWithSummary(body).results.entries)
          if (result.shows) line: result.text,
      };
      expect(shown('lunch \$12\n-5\n+ 12\ntotal'), {
        0: '12.00 USD',
        1: '-5.00 USD',
        2: '7.00 USD',
        3: '19.00 USD',
      });
      expect(shown('lunch \$12\nrent 1200\n+ 12\ntotal'), {
        0: '12.00 USD',
        1: '1,200.00 USD',
        2: '1,212.00 USD',
        3: '1,224.00 USD',
      });
      expect(shown('lunch \$12\n20% of 300\ntotal / 2\ntotal'), {
        0: '12.00 USD',
        1: '60.00 USD',
        2: '36.00 USD',
        3: '72.00 USD',
      });
    });

    test('a total all in one currency stays in it, as before', () {
      final engine = inr();
      final euros = engine.evaluateDocumentWithSummary('100 eur\n50 eur');
      expect(euros.totalText, '150.00 EUR');
      expect(
        say(engine, 'hotel 100 eur\ntrain 50 eur\ntotal', 2),
        '150.00 EUR',
      );
      final dollars = engine.evaluateDocumentWithSummary('\$10\n\$5');
      expect(dollars.totalText, '15.00 USD');
      expect(say(engine, '\$10\n\$5\ntotal in eur', 2), '7.50 EUR');
      expect(
        engine.evaluateDocumentWithSummary('₹100\n₹50').totalText,
        '150.00 INR',
      );
      expect(
        engine
            .evaluateDocumentWithSummary('Hotel: 7 nights\nnightly = 128 eur')
            .totalText,
        '128.00 EUR',
        reason: 'a count of something is no plain number in the total',
      );
    });

    test('a plain number beside one currency puts the total in the default '
        'currency', () {
      final engine = inr();
      expect(
        engine.evaluateDocumentWithSummary('\$10\n500').totalText,
        '1,300.00 INR',
      );
      expect(
        engine.evaluateDocumentWithSummary('100 eur\n2 lakh').totalText,
        '216,000.00 INR',
      );
      final sanjay = engine.evaluateDocumentWithSummary(
        '5 lakh rupees\ntwo thousand rupees\n20% of 300\nx = 4\nx * 2\n'
        '3 pm',
      );
      expect(sanjay.totalText, '502,064.00 INR');
      expect(sanjay.results[3]!.count, isNull, reason: 'x = 4 counts');
      expect(
        sanjay.results[4]!.count?.text,
        "Not added: it's worked out from x",
      );
      expect(sanjay.results[5]!.count, isNull);
    });

    // KAP-894: a plain number the note's own total counts as money says how
    // much it adds, so the total can be read off the lines.
    test('a plain number the total counts as money shows what it adds', () {
      final engine = inr();
      Map<int, String> shown(String body) => {
        for (final MapEntry(key: line, value: result)
            in engine.evaluateDocumentWithSummary(body).results.entries)
          if (result.shows) line: result.text,
      };
      expect(shown('100\n250\n1.5 crore'), {
        0: '100.00 INR',
        1: '250.00 INR',
        2: '15,000,000.00 INR',
      });
      expect(
        engine.evaluateDocumentWithSummary('100\n250\n1.5 crore').totalText,
        '15,000,350.00 INR',
        reason: 'the total is as it was',
      );
      expect(shown('1,200\nrent: 300\n\$5'), {
        0: '1,200.00 INR',
        1: '300.00 INR',
      }, reason: r'$5 says its own currency');
      expect(shown('100\n250'), isEmpty, reason: 'no money, so clean, KAP-604');
      expect(shown('7 nights\n\$5'), isEmpty, reason: 'a count adds nothing');
      expect(shown('x = 4\nx * 2\n20% of 300\n\$5'), {
        0: '4.00 INR',
        1: '8',
        2: '60.00 INR',
      }, reason: 'x = 4 and 20% of 300 count; x * 2 is left out and stays');
      expect(shown('a = 12\n\$5'), {
        0: '12.00 INR',
      }, reason: r'in the currency the total adds it in, beside $5');
      expect(
        engine
            .evaluateDocumentWithSummary('x = 4\nx * 2\n20% of 300\n\$5')
            .totalText,
        engine.evaluateDocumentWithSummary('4\n60\n\$5').totalText,
        reason: 'the total is the sum of what the lines show',
      );
      expect(shown('100\n\$5\ntotal'), {
        0: '100.00 INR',
        1: '5.00 USD',
        2: '500.00 INR',
      }, reason: 'under a total line, as before');
      expect(shown('\$5\ntotal\n100'), {
        0: '5.00 USD',
        1: '5.00 USD',
      }, reason: 'a number after the total line adds nothing to it');
    });

    // KAP-893: a lakh or crore is rupees with no other money in the note, so
    // the note totals in money and its bare numbers count as KAP-422 has
    // them, exactly as beside `1.5 crore INR`.
    test('a lakh or crore alone makes a total in rupees', () {
      final engine = inr();
      final crore = engine.evaluateDocumentWithSummary('100\n250\n1.5 crore');
      expect(crore.results[2]!.text, '15,000,000.00 INR');
      expect(crore.results[2]!.copyText, contains('INR'));
      expect(crore.totalText, '15,000,350.00 INR');
      expect(
        [
          for (final line in [0, 1]) crore.results[line]!.text,
        ],
        ['100.00 INR', '250.00 INR'],
        reason: 'what each adds to the total, KAP-894',
      );
      expect(crore.results[0]!.shows, isTrue);
      final written = engine.evaluateDocumentWithSummary(
        '100\n250\n1.5 crore INR',
      );
      expect(written.results[2]!.text, '15,000,000.00 INR');
      expect(written.totalText, crore.totalText);
      expect(
        engine.evaluateDocumentWithSummary('100\n250').totalText,
        isNull,
        reason: 'bare numbers alone are no total',
      );
      expect(
        engine.evaluateDocumentWithSummary('1.5 crore').totalText,
        '15,000,000.00 INR',
      );
      expect(say(engine, '100\n250\n1.5 crore\ntotal', 3), '15,000,350.00 INR');
      expect(
        CalcEngine(
          ratesPerUsd: _rates,
          defaultCurrency: 'USD',
        ).evaluateDocumentWithSummary('100\n250\n1.5 crore').totalText,
        '187,850.00 USD',
        reason: 'rupees and plain numbers mix, so the default currency',
      );
    });

    // KAP-893: a name given an amount in lakh or crore holds rupees, so what
    // is worked out from it is rupees too.
    test('a name given lakh or crore holds rupees', () {
      final engine = inr();
      Map<int, String> texts(String body) => {
        for (final MapEntry(key: line, value: result)
            in engine.evaluateDocumentWithSummary(body).results.entries)
          line: result.text,
      };
      expect(texts('salary = 12 lakh\nmonthly = salary / 12'), {
        0: '1,200,000.00 INR',
        1: '100,000.00 INR',
      });
      expect(texts('x = 2 lakh\nx'), {
        0: '200,000.00 INR',
        1: '200,000.00 INR',
      });
      expect(texts('price = 5 lakh\ntax = 18% of price')[1], '90,000.00 INR');
      expect(
        engine
            .evaluateDocumentWithSummary(
              'salary = 12 lakh\nmonthly = salary / 12',
            )
            .totalText,
        '100,000.00 INR',
        reason: 'monthly takes the place of salary, as money does',
      );
      expect(texts('lakh = 7\nlakh * 2'), {0: '7', 1: '14'});
      expect(
        texts('2 lakh in usd')[0],
        '2,500.00 USD',
        reason: 'a conversion is in the currency it asks for',
      );
    });

    test('one lakh or crore amount divided by another is a plain ratio', () {
      final engine = inr();
      String? text(String line) =>
          engine.evaluateDocumentWithSummary(line).results[0]?.text;
      expect(text('ratio = 2 lakh / 1 lakh'), '2');
      expect(text('1 crore / 50 lakh'), '2');
      expect(text('50000 / 1 lakh * 100'), '50');
      expect(text('(3 lakh + 1 lakh) / 2 lakh'), '2');
      expect(text('2 lakh / 4'), '50,000.00 INR');
      expect(text('2 lakh * 3'), '600,000.00 INR');
      expect(text('2 lakh + 50000'), '250,000.00 INR');
    });

    // KAP-889: a plain amount in lakh or crore is rupees wherever a plain
    // amount takes a currency, whatever the default.
    test('a plain amount in lakh or crore is in rupees', () {
      final usd = CalcEngine(ratesPerUsd: _rates, defaultCurrency: 'USD');
      Map<int, String> shown(String body) => {
        for (final MapEntry(key: line, value: result)
            in usd.evaluateDocumentWithSummary(body).results.entries)
          if (result.shows) line: result.text,
      };
      expect(
        usd.evaluateDocumentWithSummary('100 eur\n2 lakh').totalText,
        '2,700.00 USD',
        reason: 'euros and rupees mix, so the default currency',
      );
      expect(shown('lunch \$12\nflat 45 lakh\ntotal'), {
        0: '12.00 USD',
        1: '4,500,000.00 INR',
        2: '56,262.00 USD',
      });
      expect(shown('₹10\n1.5 crore\ntotal'), {
        0: '10.00 INR',
        1: '15,000,000.00 INR',
        2: '15,000,010.00 INR',
      });
      expect(shown('50 eur\nrent 1200\ntotal'), {
        0: '50.00 EUR',
        1: '1,200.00 USD',
        2: '1,300.00 USD',
      }, reason: 'a plain number without lakh stays in the default');
      expect(shown('flat 45 lakh\nrent 1200\ntotal'), {
        0: '4,500,000.00 INR',
        1: '1,200.00 USD',
        2: '57,450.00 USD',
      }, reason: 'lakh is rupees with no other money in the note');
      expect(shown('lakh = 7\nlakh * 2'), {
        0: '7',
        1: '14',
      }, reason: 'a name is no scale');
    });

    test('a note of plain numbers keeps a plain total, and converts it from '
        'the default currency', () {
      final engine = inr();
      expect(say(engine, 'rent 12000\nfood 3000\ntotal', 2), '15,000');
      expect(
        say(engine, 'rent 12000\nfood 3000\ntotal in usd', 2),
        '187.50 USD',
      );
    });

    test('leaves a count of something out of a total in money', () {
      final evaluation = inr().evaluateDocumentWithSummary(
        'Hotel: 7 nights\nnightly = 128 eur\ntotal',
      );
      expect(evaluation.results[2]!.text, '128.00 EUR');
      expect(evaluation.results[0]!.count!.mark, isTrue);
    });

    test('keeps prose and labels quiet', () {
      final engine = inr();
      expect(say(engine, '2 lakh people came'), isNull);
      expect(say(engine, 'meet in 5 min'), isNull);
      expect(
        engine
            .evaluateDocumentWithSummary('Flat 2 rent 12000')
            .results[0]
            ?.shows,
        isNot(isTrue),
      );
    });

    test('with no rate for the default currency, a plain number has none', () {
      final engine = CalcEngine(ratesPerUsd: _rates, defaultCurrency: 'AUD');
      expect(say(engine, '500 in usd'), isNull);
      expect(say(engine, '2 lakh in usd'), '2,500.00 USD');
      expect(
        engine.evaluateDocumentWithSummary('rent: 1200\n\$10').totalText,
        '1,210.00 USD',
      );
    });
  });

  group('date and time', () {
    test('does calendar arithmetic with deterministic clock input', () {
      engine = clockEngine();
      expect(line('today'), '9 Sep 2026');
      expect(line('today + 2 weeks'), '23 Sep 2026');
      expect(line('tomorrow - 1 day'), '9 Sep 2026');
      expect(line('now + 90 min'), '9 Sep 2026, 7:00 PM IST');
      expect(line('time + 90 min'), '7:00 PM IST');
    });

    test('a time keeps its seconds and its zone on either clock', () {
      final london = DateTime.utc(2026, 1, 6, 18, 40);
      LineResult? read(String source, {required bool clock24}) => CalcEngine(
        timeZoneId: 'Europe/London',
        now: () => london,
        clock24: clock24,
      ).evaluateDocument(source)[0];
      for (final (clock24, time, dateTime) in [
        (true, '18:40:05 GMT', '6 Jan 2026, 18:40:05 GMT'),
        (false, '6:40:05 PM GMT', '6 Jan 2026, 6:40:05 PM GMT'),
      ]) {
        final later = read('time + 5 s', clock24: clock24);
        expect(later?.text, time);
        expect(later?.copyText, time);
        expect(read('now + 5 s', clock24: clock24)?.text, dateTime);
      }
    });

    test('the 24-hour clock writes the hour without AM or PM', () {
      engine = clockEngine(clock24: true);
      expect(line('now + 90 min'), '9 Sep 2026, 19:00 IST');
      expect(line('2:30 pm'), '14:30 IST');
      expect(line('12am'), '0:00 IST');
      expect(line('fromunix(0)'), '1 Jan 1970, 5:30 IST');
      expect(line('2:30 pm HKT in Berlin'), '8:30 CEST');
    });

    test('a new engine writes times on the 24-hour clock, as the app does '
        'where the region has not said', () {
      expect(CalcEngine(timeZoneId: 'UTC').clock24, isTrue);
      expect(clockEngine(clock24: true).snapshot().clock24, isTrue);
      expect(clockEngine().snapshot().clock24, isFalse);
    });

    test('turns Unix timestamps into local date-times', () {
      engine = clockEngine();
      expect(line('fromunix(0)'), '1 Jan 1970, 5:30 AM IST');
      expect(line('fromunix 0'), '1 Jan 1970, 5:30 AM IST');
    });

    test('keeps dates in variables and previous-result continuations', () {
      engine = clockEngine();
      expect(doc('deadline = today + 2 weeks\ndeadline - 1 day'), {
        0: '23 Sep 2026',
        1: '22 Sep 2026',
      });
      expect(doc('today\n+ 2 days'), {0: '9 Sep 2026', 1: '11 Sep 2026'});
    });

    test('reads clock times without mistaking prose for a calculation', () {
      engine = clockEngine();
      expect(line('12:30'), '12:30 PM IST');
      expect(line('2:30 pm'), '2:30 PM IST');
      expect(line('Meeting at 12:30'), isNull);
    });

    test('reads a whole hour as a clock time, not a length', () {
      engine = clockEngine();
      expect(line('4pm'), '4:00 PM IST');
      expect(line('4 pm'), '4:00 PM IST');
      expect(line('7am'), '7:00 AM IST');
      expect(line('12am'), '12:00 AM IST');
      expect(line('11 PM'), '11:00 PM IST');
      expect(line('4 pm in New York'), '4:00 PM EDT');
      expect(line('Thursday 4pm'), isNull);
      expect(line('Meeting at 4 pm'), isNull);
    });

    test(
      'still converts lengths written out, and a compact pm used as one',
      () {
        expect(line('4 picometres in m'), '4e-12 m');
        expect(line('4 picometers in meters'), '4e-12 m');
        expect(line('1 picometer in meters'), '1e-12 m');
        // A real zone wins (`4 pm in New York` above). `nm` is not a zone,
        // so the compact unit still converts.
        expect(line('4 pm in nm'), '0.004 nm');
        expect(line('4pm in nm'), '0.004 nm');
      },
    );

    test('a whole-hour time in an expression matches a minuted one', () {
      engine = clockEngine();
      expect(line('4:00 pm - 3:00 pm'), isNull);
      expect(line('4:30 pm * 2'), isNull);
      expect(line('4 pm - 3 pm'), isNull);
      expect(line('4pm - 3pm'), isNull);
      expect(line('4pm*2'), isNull);
      expect(line('4 pm * 2'), isNull);
      expect(line('4 pm to 6 pm'), '2 h');
      expect(line('4 pm in nm'), '0.004 nm');
      expect(line('4 pm to m'), '4e-12 m');
      expect(line('4 picometres in m'), '4e-12 m');
      expect(line('4 picometers in meters'), '4e-12 m');
    });

    test('converts current and stated times between named zones', () {
      engine = clockEngine();
      expect(line('PST time'), '5:00 AM PDT');
      expect(line('time in Madrid'), '2:00 PM CEST');
      expect(line('2:30 pm HKT in Berlin'), '8:30 AM CEST');
      expect(line('2:30 pm in New York'), '2:30 PM EDT');
      expect(line('New York time - PST time'), '3 h');
      expect(line('time in Madrid - PST time'), '9 h');
    });
  });

  group('prose coexistence', () {
    test('ignores lines with no arithmetic signal', () {
      expect(line('Trip planning notes'), isNull);
      expect(line('Remember to call the hotel'), isNull);
    });

    test('ignores prose that merely contains a number', () {
      expect(line('I have 3 apples'), isNull);
      expect(line('Meeting at 3 with the team'), isNull);
      expect(line('take a 10 min break'), isNull);
    });

    test('ignores headings that end in a colon', () {
      expect(line('Budget:'), isNull);
      expect(line('# Trip to Lisbon'), isNull);
    });

    test('leaves en and em dashes as text', () {
      expect(line('Lunch — 12 usd'), '12.00 USD');
      expect(line('2020–2024'), isNull);
      expect(line('pages 10–20'), isNull);
    });

    test('never throws on partially typed input', () {
      for (final partial in ['1 +', '(', '20% of', '100 usd to', '=', '3 *']) {
        expect(() => engine.evaluateDocument(partial), returnsNormally);
        expect(line(partial), isNull, reason: partial);
      }
    });

    test('strips trailing comments', () {
      expect(line('100 + 50 // total cost'), '150');
      expect(line('100 + 50 # total cost'), '150');
    });

    test('treats quoted text as an inline calculator comment', () {
      expect(line(r'$275 "Model 227"'), '275.00 USD');
      expect(line('100 "ignore 999" + 50'), '150');
      expect(line('100 + 50 "unfinished note'), '150');
      expect(line('"Model 227"'), isNull);
    });

    test('never evaluates an automatic date separator', () {
      expect(doc('Second note\n6 * 7\n// ── 1 Sep 2026 · 9:42 PM ──\n'), {
        1: '42',
      });
    });

    test('does not treat a mid-word hash as a comment', () {
      expect(line('2 + 2'), '4');
    });
  });

  // A label followed by an amount that says what it is. The marker is the
  // whole rule: without it `Lunch 12` cannot be told apart from `Room 12`.
  group('labelled amounts', () {
    test('an explicit label always takes its value from the right', () {
      expect(line('7KvA Solar System : 12000rs'), '12,000.00 INR');
      expect(line('7 kVA solar system: 12,000 rs'), '12,000.00 INR');
      expect(line('Phase 2 materials: 12,000'), '12,000');
      expect(line('Quote #7: panels: 12000rs'), '12,000.00 INR');
      expect(line('Estimate: 10000 + 18%'), '11,800');
    });

    test('reads words before = as it reads them before a colon', () {
      expect(line('looker connector = 29 usd'), '29.00 USD');
      expect(line('outreach seats = 3 × 49 usd'), '147.00 USD');
      expect(line('monthly rent = 1200 usd'), '1,200.00 USD');
      expect(line('my budget = 120'), '120');
    });

    test('words before = name nothing, and a single name still does', () {
      expect(doc('looker connector = 29 usd\nlooker connector * 12'), {
        0: '29.00 USD',
      });
      expect(doc('ahrefs = 129 usd\nahrefs * 12'), {
        0: '129.00 USD',
        1: '1,548.00 USD',
      });
      // The colon is read first, so the assignment after it still counts.
      expect(doc('Q1: revenue = 1000\nrevenue * 4'), {0: '1,000', 1: '4,000'});
    });

    test("computes Riverbank's sample note as Paper shows it", () {
      expect(
        doc(
          'Tool costs per month\n'
          'ahrefs = 129 usd\n'
          'looker connector = 29 usd\n'
          'outreach seats = 3 × 49 usd\n'
          'total',
        ),
        {1: '129.00 USD', 2: '29.00 USD', 3: '147.00 USD', 4: '305.00 USD'},
      );
    });

    test('an explicit label does not turn time-like prose into an amount', () {
      expect(line('Meeting at 12:30'), isNull);
      expect(line('Ratio 1:2'), isNull);
      expect(line('Chapter 4:'), isNull);
    });

    test('reads a label followed by a marked amount', () {
      expect(line(r'Coffee $4.50'), '4.50 USD');
      expect(line('Lunch 12 usd'), '12.00 USD');
      expect(line('Flights 412 eur'), '412.00 EUR');
      expect(line('Run 5 km'), '5 km');
      expect(line('Long descriptive label here 30 usd'), '30.00 USD');
    });

    test(
      'keeps numbers inside an unpunctuated product label out of the value',
      () {
        expect(line('7KvA Solar System 12000rs'), '12,000.00 INR');
        expect(line('Model 7 inverter 850 usd'), '850.00 USD');
        expect(line('iPhone 15 799usd'), '799.00 USD');
        expect(line('Version 2.0.1 storage 5gb'), '5 GB');
      },
    );

    test('refuses a bare trailing number, whatever the label', () {
      expect(line('Room 12'), isNull);
      expect(line('Chapter 4'), isNull);
      expect(line('iPhone 15'), isNull);
      expect(line('Lunch 12'), isNull);
    });

    test('leaves prose alone even when it contains a unit', () {
      expect(line('take a 10 min break'), isNull);
      expect(line('I have 3 apples'), isNull);
      expect(line('Bought 2 shirts and 3 hats'), isNull);
    });

    test('labelled amounts feed the running total', () {
      final evaluation = engine.evaluateDocumentWithSummary(
        'Lisbon trip\nCoffee \$4.50\nLunch \$12\nTaxi \$8.25\ntotal',
      );
      expect(evaluation.results[0], isNull, reason: 'the heading');
      expect(evaluation.results[4]?.text, '24.75 USD');
      expect(evaluation.totalText, isNull, reason: "the note's own total");
      expect(
        engine
            .evaluateDocumentWithSummary(
              'Lisbon trip\nCoffee \$4.50\nLunch \$12\nTaxi \$8.25',
            )
            .totalText,
        '24.75 USD',
      );
    });

    test('reads a plain amount after a label in a block a total closes', () {
      expect(doc('rent 1200\nfood 300\ntotal'), {
        0: '1,200',
        1: '300',
        2: '1,500',
      });
      expect(doc('Flat\n5 lakh INR\nrent 1200\nfood 300\ntotal'), {
        1: '500,000.00 INR',
        2: '1,200',
        3: '300',
        4: '501,500.00 INR',
      });
      expect(doc('car-insurance 300\nrent 1,200\nsum')[2], '1,500');
      expect(doc('rent 1200\n= total in usd')[1], '1,200.00 USD');
    });

    test('reads a plain amount after a label nowhere else', () {
      expect(doc('rent 1200\nfood 300'), isEmpty, reason: 'no total line');
      expect(doc('rent 1200\n\ntotal'), isEmpty, reason: 'another block');
      expect(doc('total\nrent 1200'), isEmpty, reason: 'under the total');
      expect(doc('rent 1200\ntotal spend\n5 + 5'), {
        2: '10',
      }, reason: 'total spend is prose');
    });

    // KAP-579: `food 300 + 50` was left out of the total while `food 350`
    // was not.
    test('reads a calculation after a label in a block a total closes', () {
      expect(doc('food 300 + 50\ntotal'), {0: '350', 1: '350'});
      expect(doc('house rent bills 1200 + 300\ntotal'), {
        0: '1,500',
        1: '1,500',
      });
      expect(doc('taxi 2 * 150\ntotal'), {0: '300', 1: '300'});
      expect(doc('food 300 - 50\ntotal'), {0: '250', 1: '250'});
      expect(doc('food 300 + 50 + 20\ntotal'), {0: '370', 1: '370'});
      expect(doc('food 300 + 10%\ntotal')[0], '330');
      expect(doc('taxi (2 + 3) * 150\ntotal')[0], '750');
      expect(doc('car-insurance 300 + 50\nsum'), {0: '350', 1: '350'});
    });

    test("adds a labelled calculation to the total, as in Sanjay's sheet", () {
      const without = 'rent 1200\n100 USD in INR\ntotal';
      const sheet = 'rent 1200\nfood 300 + 50\n100 USD in INR\ntotal';
      final before = doc(without);
      final after = doc(sheet);
      expect(before, {0: '1,200', 1: '8,000.00 INR', 2: '9,200.00 INR'});
      expect(after, {
        0: '1,200',
        1: '350',
        2: '8,000.00 INR',
        3: '9,550.00 INR',
      });
    });

    test('keeps the label rules as they were beside a calculation', () {
      expect(doc('rent 1200\ntotal'), {0: '1,200', 1: '1,200'});
      expect(doc('rent 1200'), isEmpty, reason: 'a lone number needs a total');
      expect(doc('food 300 + 50\n\ntotal'), doc('food: 300 + 50\n\ntotal'));
      expect(doc('total\nfood 300 + 50'), doc('total\nfood: 300 + 50'));
      expect(doc('• food 300 + 50'), isEmpty, reason: 'a list marker');
      expect(doc('food 12 + 3 usd\ntotal'), {0: '15.00 USD', 1: '15.00 USD'});
    });

    test('works out a sum after a label on a line of its own, as with a '
        'colon (KAP-592)', () {
      expect(doc('food 300 + 50'), {0: '350'});
      expect(doc('food: 300 + 50'), {0: '350'});
      expect(doc('taxi 2 * 150'), {0: '300'});
      expect(doc('rent 1200\nfood 300 + 50\nsalary 9226\ntotal'), {
        0: '1,200',
        1: '350',
        2: '9,226',
        3: '10,776',
      });
      expect(doc('pages 10-20'), isEmpty);
      expect(doc('Meeting at 3 + 4'), isEmpty);
      expect(doc('Chapter 12 + 1'), isEmpty);
      expect(doc('due 12/25'), isEmpty, reason: 'a date');
      expect(doc('rated 4/5'), isEmpty, reason: 'a score');
      expect(doc('dinner 1200 / 4'), {0: '300'});
    });

    test('reads a dash tight between two numbers after a label as a range '
        'or a phone number, not a sum', () {
      expect(doc('pages 10-20\ntotal'), isEmpty);
      expect(doc('call 555-1234\ntotal'), isEmpty);
      expect(doc('rent 1200\npages 10-20\ntotal'), {0: '1,200', 2: '1,200'});
      expect(doc('food 300 - 50\ntotal'), {0: '250', 1: '250'});
      expect(doc('food 300-50+10\ntotal'), isEmpty);
    });

    test('leaves a tight dash on a line with no label as it was', () {
      expect(doc('300-50\ntotal'), {0: '250', 1: '250'});
      expect(doc('10-20'), {0: '-10'});
      expect(doc('rent 1200\n300-50\ntotal'), {
        0: '1,200',
        1: '250',
        2: '1,450',
      });
    });

    test('refuses a sentence or a numbering with a calculation too', () {
      const lines = [
        'Meeting at 3 + 4',
        'Chapter 12 + 1',
        'Monday 4 * 2',
        'Room 12 + 1',
        'Dinner for 4 + 2',
        'Page 4 - 1',
        'Notes (2)',
        'Notes (2 + 3',
        'Room 12 floor 3 + 1',
        'I have 3 apples + 4 pears',
      ];
      for (final text in lines) {
        expect(doc('$text\nrent 100\ntotal'), {
          1: '100',
          2: '100',
        }, reason: text);
      }
    });

    test('leaves a lone constant text and a constant in a sum answered', () {
      expect(doc('e\nrent 100\ntotal'), {1: '100', 2: '100'});
      expect(doc('pi\nrent 100\ntotal'), {1: '100', 2: '100'});
      expect(line('2 * pi'), '6.283185');
      expect(doc('taxi 2 * pi\ntotal')[0], '6.283185');
    });

    // KAP-498: `rent: 1200` gives `rent` a value, and that used to stop a
    // later `rent 1200` reading as a label, so it dropped out of the total.
    test('reads a label after a colon line gave its word a value', () {
      expect(doc('rent: 1200\nrent 1200\ntotal'), {
        0: '1,200',
        1: '1,200',
        2: '2,400',
      });
      expect(doc('rent 1200\nrent: 1200\ntotal'), {
        0: '1,200',
        1: '1,200',
        2: '2,400',
      }, reason: 'the other order');
      expect(doc('rent: 1200\nrent 1200\nrent 300\ntotal'), {
        0: '1,200',
        1: '1,200',
        2: '300',
        3: '2,700',
      }, reason: 'a third line');
      expect(doc('rent: \$1200\nrent \$1200\ntotal')[2], '2,400.00 USD');
      expect(doc('rent: 1200\nrent 1200\nrent / 4'), {
        0: '1,200',
        2: '300',
      }, reason: 'the colon still gives rent its value');
    });

    test('marks a total that leaves out a line beside a colon label', () {
      final evaluation = engine.evaluateDocumentWithSummary(
        '5 lakh INR\nrent: 1200\nrent 1200\nboxes = 4 kg\ntotal',
      );
      expect(evaluation.results[2]!.text, '1,200');
      expect(evaluation.results[4]!.text, '502,400.00 INR');
      expect(evaluation.results[4]!.count!.mark, isTrue, reason: '4 kg');
    });

    test('keeps a name a definition gave its value as the variable', () {
      expect(doc('rent = 1200\nrent 1200\ntotal'), {0: '1,200', 2: '1,200'});
      expect(doc('fee: 2 * 3\nfee 1200\ntotal'), {0: '6', 2: '6'});
      expect(doc('rent: 1200\nrent = 1500\nrent 1200\ntotal'), {
        0: '1,200',
        1: '1,500',
        3: '1,500',
      }, reason: 'a later definition takes the word back');
      expect(doc('rent: 1200\nrent = Room 12\nrent 1200\ntotal'), {
        0: '1,200',
        2: '1,200',
        3: '2,400',
      }, reason: 'a definition that is refused leaves the label as it was');
    });

    test('refuses a sentence, a date or a numbering even above a total', () {
      const lines = [
        'Meeting at 3',
        'Chapter 12',
        'Nov 27',
        'September 2026',
        'Monday 4',
        'Room 12',
        'Dinner for 4',
        'Page 4',
        'Q3 2026',
        'Room 12 floor 3',
      ];
      for (final text in lines) {
        expect(doc('$text\nrent 100\ntotal'), {
          1: '100',
          2: '100',
        }, reason: text);
      }
    });

    test('reads this year on a block\'s first line as its heading', () {
      final dated = CalcEngine(
        ratesPerUsd: _rates,
        now: () => DateTime(2026, 11, 27),
      );
      Map<int, String> read(String body) => dated
          .evaluateDocument(body)
          .map((key, value) => MapEntry(key, value.text));
      expect(
        read('Budget\n\nGoa trip 2026\nflights \$400\nhotel \$600\ntotal')[5],
        '1,000.00 USD',
        reason: 'Goa trip 2026 is a heading',
      );
      expect(
        dated
            .evaluateDocument(
              'Holidays\nGoa trip 2026\nflights \$400\nhotel \$600\ntotal',
              titled: true,
            )[4]!
            .text,
        '1,000.00 USD',
        reason: 'the line under a title starts its block',
      );
      expect(read('rent 2000\nfood 300\ntotal')[2], '2,300');
      expect(read('rent: 2025\nfood 300\ntotal')[2], '2,325');
      expect(read('rent 100\nbonus 2026\ntotal')[2], '2,126');
      expect(read('flights 1950\ntotal')[1], '1,950');
    });

    test('follows a total line written under the list and taken away', () {
      const list = 'rent 1200\nfood 300';
      for (final (body, expected) in [
        (list, <int, String>{}),
        ('$list\ntotal', {0: '1,200', 1: '300', 2: '1,500'}),
        (list, <int, String>{}),
        ('$list\n\ntotal', <int, String>{}),
        ('$list\nsum', {0: '1,200', 1: '300', 2: '1,500'}),
      ]) {
        expect(doc(body), expected, reason: body);
        final fresh = CalcEngine(
          ratesPerUsd: _rates,
        ).evaluateDocument(body).map((key, value) => MapEntry(key, value.text));
        expect(doc(body), fresh, reason: '$body, as a fresh engine');
      }
    });

    test('a name the note has defined keeps its meaning', () {
      // `budget` resolves, so the line is a comparison and not a label.
      expect(doc('budget = 100 usd\nbudget 40 usd'), {0: '100.00 USD'});
    });

    test('does not rescue a half-typed expression by dropping its start', () {
      expect(line('100 usd +'), isNull);
      expect(line('* 20 usd'), isNull);
    });

    test('whole-line expressions still win over the label reading', () {
      expect(line('100 km / 2 h'), '50 km/h');
      expect(line('20% of 80'), '16');
      expect(line('Coffee: 4.50'), '4.50');
    });
  });

  // The other word order: the amount leads and the words that follow name it.
  group('quantities with a label', () {
    test('reads a number followed by plain words', () {
      expect(line('12 mangoes'), '12');
      expect(line('12 bananas'), '12');
      expect(line('3 shirts'), '3');
      expect(line('12 ripe alphonso mangoes'), '12');
      expect(line('2.5 boxes'), '2.5');
    });

    test('keeps the amount whole, whatever arithmetic it is made of', () {
      expect(line(r'$5 apples'), '5.00 USD');
      expect(line('2 + 3 apples'), '5');
      expect(line('(2 + 3) * 4 boxes'), '20');
      expect(line('-5 apples'), '-5');
      // Exactly what a bare `50%` renders as; the label changes nothing.
      expect(line('50% discount'), '0.5');
    });

    // The words have to be what the number counts. An amount that already
    // says what it is has been read whole; words after it are prose.
    test('an amount that names itself is not looking for a label', () {
      expect(line('5 kg apples'), isNull);
      expect(line('10 min break'), isNull);
      expect(line('2 hours later he left'), isNull);
      expect(line('5 usd apples'), isNull);
    });

    test('the number still has to lead', () {
      // Named, not counted. Unchanged by this reading.
      expect(line('Room 12'), isNull);
      expect(line('Chapter 4'), isNull);
      expect(line('iPhone 15'), isNull);
      // A colon is an explicit label boundary, so its right side wins even
      // when the unpunctuated version would be ordinary prose.
      expect(line('Hotel: 7 nights'), '7');
    });

    test('a word the calculator knows is not a label', () {
      // Each of these is a calculation part way through being typed.
      expect(line('100 usd to'), isNull);
      expect(line('100 usd to xyz'), isNull);
      expect(line('20 mod'), isNull);
      expect(line('7 sqrt'), isNull);
      expect(line('12 pi'), isNull);
      expect(line('5 total'), isNull);
      expect(doc('mangoes = 4\n12 mangoes'), {0: '4'});
    });

    test('prose that opens with a number is still not a calculation', () {
      expect(line('12 + mangoes'), isNull);
      expect(line('12 mangoes 13'), isNull);
      expect(line('• 12 mangoes'), isNull);
      expect(line('☐ 12 mangoes'), isNull);
    });

    // A label names what the number counts; it should not stop the number
    // being counted with. Everything here read as prose before.
    test('a labelled quantity is still a number to work with', () {
      expect(line('20 domains * 2'), '40');
      expect(line('20 domains + 5 domains'), '25');
      expect(line(r'3 users * $10'), '30.00 USD');
      expect(line('12 boxes / 4'), '3');
      expect(line('100 credits - 40 credits'), '60');
    });

    test('a rate reads as the amount it is a rate of', () {
      expect(line(r'$2/mailbox'), '2.00 USD');
      expect(line(r'$50/user'), '50.00 USD');
      expect(line('100/domain'), '100');
      expect(line(r'$2 per mailbox'), '2.00 USD');
      expect(line(r'$2/mailbox * 40 mailboxes'), '80.00 USD');
    });

    // The per-word only disappears when what follows it is meaningless. A
    // real rate is still a rate.
    test('a real rate is left alone', () {
      expect(line('100 km / 2 h'), '50 km/h');
      expect(line(r'$120 / 3 months'), '40 USD/month');
    });

    // `x` between two amounts, which is how most people write a product by
    // hand and how every screen size is written.
    test('an x between two amounts multiplies them', () {
      expect(line('3 x 4'), '12');
      expect(line('1920 x 1080'), '2,073,600');
      expect(line('2 x 3 widgets'), '6');
      expect(line('5 users X 10'), '50');
      expect(line(r'12 seats x $8'), '96.00 USD');
    });

    test('but x is still the name everyone gives a variable', () {
      expect(doc('x = 5\nx * 2'), {0: '5', 1: '10'});
      // Defined by the note, so it stays a name wherever it appears.
      expect(doc('x = 5\n3 x 4'), {0: '5'});
      expect(line('x'), isNull);
    });

    test('a word with a digit in it is not a label', () {
      // `2x3` lexes as `2` and `x3`. Answering 2 was worse than answering
      // nothing, which is what the rest of the engine does when unsure.
      expect(line('2x3'), isNull);
      expect(line('20 domains v2'), isNull);
    });

    // The same words, once the amount is given a name. They used to fail
    // there, and so then did every later line that used the name.
    test('a labelled value can be assigned', () {
      expect(
        doc(
          'domains = 20\n'
          'mailboxes= domains * 5 mail boxes\n'
          '\n'
          'domain_cost = domains * \$10/domain\n'
          'mailbox_cost: mailboxes * \$2/mailbox\n'
          '\n'
          'total_cost = domain_cost + mailbox_cost',
        ),
        {0: '20', 1: '100', 3: '200.00 USD', 4: '200.00 USD', 6: '400.00 USD'},
      );
      expect(doc('rent = Flat 4B 1200 usd\nrent * 2'), {
        0: '1,200.00 USD',
        1: '2,400.00 USD',
      });
      expect(doc('seats: 12 seats x \$8\nseats / 2'), {
        0: '96.00 USD',
        1: '48.00 USD',
      });
    });

    test('an assigned value is held to the same rules as a line', () {
      expect(line('n = 10 min break'), isNull);
      expect(line('n = 12 + mangoes'), isNull);
      expect(line('n = Room 12'), isNull);
      // And a line that shows nothing gives its name nothing either.
      expect(doc('apt = Room 12\napt * 2'), isEmpty);
      expect(doc('apt = 3\napt = Room 12\napt * 2'), {0: '3', 2: '6'});
    });

    // `Milk: 2 bottles` is a label with its amount, as it always was. Taking
    // `Milk` for a variable would stop it labelling the lines below.
    test('a colon label keeps its word free for later labels', () {
      expect(doc('Milk: 2 bottles\nMilk powder \$8'), {0: '2', 1: '8.00 USD'});
      expect(doc('Hotel: 3 nights\nHotel rate \$120\nHotel tax \$25'), {
        0: '3',
        1: '120.00 USD',
        2: '25.00 USD',
      });
      // A value that works something out still defines the name.
      expect(doc('fee: \$2/mailbox + \$1\nfee * 2'), {
        0: '3.00 USD',
        1: '6.00 USD',
      });
    });

    test('an article stays an article when a is a variable', () {
      expect(doc('a = 2\nTake 2 pills 3 times a day'), {0: '2'});
      expect(doc('a = 2\n3 times a week'), {0: '2'});
      expect(doc('a = 5\n25 as a % of 200')[1], '12.5');
      expect(doc('a = 3\nb = 4\nsqrt(a^2 + b^2)')[2], '5');
    });

    test('quantities feed the running total', () {
      final evaluation = engine.evaluateDocumentWithSummary(
        'Shopping\n12 mangoes\n13 bananas\ntotal',
      );
      expect(evaluation.results[0], isNull, reason: 'the heading');
      expect(evaluation.results[3]?.text, '25');
      expect(evaluation.totalText, isNull, reason: "the note's own total");
      expect(
        engine
            .evaluateDocumentWithSummary('Shopping\n12 mangoes\n13 bananas')
            .totalText,
        isNull,
        reason: 'counts that show nothing add up only under a total line',
      );
    });
  });

  // Sub-lists are written as leading spaces before the list prefix, so the
  // engine has to be blind to indentation or nesting an item would change what
  // the note computes.
  group('indentation', () {
    test('leading whitespace does not change a result', () {
      expect(line('2 + 2'), '4');
      expect(line('  2 + 2'), '4');
      expect(line('\t2 + 2'), '4');
      // Indented continuation lines see the same scope as unindented ones.
      expect(doc('price = 10 usd\n    price * 2'), {
        0: '10.00 USD',
        1: '20.00 USD',
      });
    });

    test('a list marker is not arithmetic, at any depth', () {
      // A bullet line is not a sum. Nesting must not change that either way.
      // A plus under the bullet is the exception: it continues the line above.
      expect(line('• 2 + 2'), isNull);
      expect(line('  • 2 + 2'), isNull);
      expect(line('☐ 2 + 2'), isNull);
    });

    test('a plus inside a list item continues the line above', () {
      expect(doc('100\n+ 50\n• Coffee: 20\n• + 50\nTotal'), {
        0: '100',
        1: '150',
        2: '20',
        3: '70',
        4: '220',
      });
      expect(doc('Coffee: 20\n+ 50\nTotal'), doc('• Coffee: 20\n• + 50\nTotal'));
    });

    // KAP-885: a list item that gives a name its value gives it to every
    // line below, as a line of its own does.
    test('a name given a value in a list item is seen below it', () {
      expect(doc('• y = 5\ny * 3'), {0: '5', 1: '15'});
      expect(doc('  ◦ w = 7\nw + 1'), {0: '7', 1: '8'});
      expect(doc('☐ z = 2\nz * 4'), {0: '2', 1: '8'});
      expect(doc('☑ z = 2\nz * 4'), {0: '2', 1: '8'});
      expect(doc('•   y = 5\ny * 3'), {0: '5', 1: '15'}, reason: 'markdown');
      expect(doc('• rent = 1200 usd\nrent / 4'), {
        0: '1,200.00 USD',
        1: '300.00 USD',
      });
      expect(line('• 2 + 2'), isNull, reason: 'still not arithmetic');
      expect(doc('• milk 2 + 3\nmilk'), isEmpty);
    });
  });

  group('result kinds and copy text', () {
    test('classifies results for gutter colouring', () {
      final results = engine.evaluateDocument(
        '2 + 2\n100 usd to eur\n10 km to mi\n3 > 2',
      );
      expect(results[0]!.kind, ResultKind.number);
      expect(results[1]!.kind, ResultKind.currency);
      expect(results[2]!.kind, ResultKind.unit);
      expect(results[3]!.kind, ResultKind.boolean);
    });

    test('copy text is full precision and ungrouped', () {
      final result = engine.evaluateDocument('2 / 3\n1234567 + 0');
      expect(result[0]!.text, '0.666667');
      expect(result[0]!.copyText, '0.666666666667');
      expect(result[1]!.text, '1,234,567');
      expect(result[1]!.copyText, '1234567');
    });

    test('renders infinity and NaN readably', () {
      expect(line('1 / 0'), '∞');
      expect(line('-1 / 0'), '-∞');
      expect(line('0 / 0'), 'NaN');
    });

    test('renders booleans', () {
      expect(line('3 > 2'), 'true');
      expect(line('3 == 4'), 'false');
    });
  });

  group('whether a line works its answer out (KAP-550)', () {
    setUp(() => engine = CalcEngine(ratesPerUsd: _rates));
    bool? calculates(String body) =>
        engine.evaluateDocument(body).values.last.calculates;

    test('arithmetic, conversions, functions, phrases and the total do', () {
      for (final body in [
        '2 + 3',
        '100 usd in eur',
        'sqrt(16)',
        '20% of 50',
        'days left in this month',
        'x = 2 * 3',
        '2 x 3 widgets',
        'Coffee: 2 * 4.50',
        '4\n5\ntotal',
      ]) {
        expect(calculates(body), isTrue, reason: body);
      }
    });

    test('a value stated alone does not', () {
      for (final body in [
        '412.00 eur',
        '2 apples',
        'rent = 1200',
        '3 days',
        'today',
        '50%',
        '-5',
        '4pm',
        'time in Tokyo',
      ]) {
        expect(calculates(body), isFalse, reason: body);
      }
    });
  });

  group('a constant alone on a line', () {
    test('is text, with no answer', () {
      for (final body in ['e', 'E', 'pi', 'tau', 'phi', 'inf', '= e', 'pi =']) {
        expect(engine.evaluateDocument(body), isEmpty, reason: body);
      }
    });

    test('stays out of the Total', () {
      const body = '100 USD in INR\ne';
      final summary = engine.evaluateDocumentWithSummary(body);
      expect(summary.results.keys, [0]);
      expect(summary.totalText, '8,000.00 INR');
      expect(doc('$body\ntotal'), {0: '8,000.00 INR', 2: '8,000.00 INR'});
    });

    test('still counts inside an expression', () {
      expect(line('e^2'), '7.389056');
      expect(line('2 * pi'), '6.283185');
      expect(line('100 * e'), '271.828183');
      expect(line('-e'), '-2.718282');
    });

    test('a name the note gave a value keeps it', () {
      expect(doc('e = 5\ne'), {0: '5', 1: '5'});
      expect(doc('pi = 3\npi * 2'), {0: '3', 1: '6'});
    });
  });

  group('a line shows its result only when it works one out (KAP-604)', () {
    Map<int, String> shown(String body) => {
      for (final MapEntry(key: line, value: result)
          in engine.evaluateDocumentWithSummary(body).results.entries)
        if (result.shows) line: result.text,
    };

    const electrician =
        'My vs electrician requirements\n'
        '- **UECO box:** 1, next to the meter, where the service cable lands.\n'
        '- 1 x 100A 4-pole isolator\n'
        '- 3 x 100A kit-kat fuses: #Check that 100A matches your load\n'
        '- 6mm 4-core 3-Phase Wire: 20m #Confirm it is enough\n'
        '- 1 x Clips & Fastners: 25mm\n'
        '- 4 x Pipes: 1inch\n'
        '- 1 x 6mm copper bundle - 90mm\n'
        '- 1 x 10mm 4-core 3-Phase Wire: 25m\n'
        '- 15 x Clips(25mm)';

    test("Sanjay's electrician note shows no result and no total", () {
      final evaluation = engine.evaluateDocumentWithSummary(
        electrician,
        titled: true,
      );
      expect(evaluation.results.values.where((r) => r.shows), isEmpty);
      expect(evaluation.totalText, isNull);
    });

    test('an attached m is metres, and millions need M, mn or money', () {
      expect(line('20m'), '20 m');
      expect(line('Wire: 20m'), '20 m');
      expect(line('20M'), '20,000,000');
      expect(line('20mn'), '20,000,000');
      expect(line('\$20m'), '20,000,000.00 USD');
      expect(line('20 m + 5 m'), '25 m');
    });

    test('an m beside a currency sign, code or word is millions', () {
      expect(line('Rs 20m'), '20,000,000.00 INR');
      expect(line('Rs. 20m'), '20,000,000.00 INR');
      expect(line('INR 20m'), '20,000,000.00 INR');
      expect(line('USD 20m'), '20,000,000.00 USD');
      expect(line('20m USD'), '20,000,000.00 USD');
      expect(line('20m rupees'), '20,000,000.00 INR');
      expect(line('₹20m'), '20,000,000.00 INR');
      expect(line('20m €'), '20,000,000.00 EUR');
      expect(line('Rs 2.5m'), '2,500,000.00 INR');
      expect(line('Rs 20M'), '20,000,000.00 INR');
      expect(line('20m'), '20 m');
      expect(line('20m cable'), '20 m·cable');
      expect(line('20 m'), '20 m');
      expect(line('top 20m'), '20 m');
      expect(line('TRY 20m'), '20 m');
      expect(line('PEN 20m'), '20 m');
      expect(line('CUP 20m'), '20 m');
      expect(line('1,500m USD'), '1,500 m·USD');
    });

    // KAP-612: Rs before an amount is the rupee sign, as ₹ is.
    test('Rs, Rs. or INR before an amount is rupees', () {
      for (final amount in [
        'Rs 20',
        'Rs. 20',
        'rs 20',
        'RS 20',
        'Rs.20',
        'Rs20',
        'rs20',
      ]) {
        expect(line(amount), '20.00 INR', reason: amount);
      }
      expect(line('INR 20'), line('₹20'));
      expect(line('₹20'), '20.00 INR');
      expect(line('Rs 1,200.50'), '1,200.50 INR');
      expect(line('Rs 2 lakh'), '200,000.00 INR');
      expect(line('Rs 20 + 5'), '25.00 INR');
      expect(line('Rs 20 in usd'), '0.25 USD');
      expect(line('Lunch: Rs. 200'), '200.00 INR');
      expect(line('Tea Rs20'), '20.00 INR');
      expect(line('Rs20 + 5'), '25.00 INR');
      expect(line('Rs20,000'), '20,000.00 INR');
      expect(doc('Rent: Rs 20000\nFood: Rs. 500\ntotal'), {
        0: '20,000.00 INR',
        1: '500.00 INR',
        2: '20,500.00 INR',
      });
    });

    // KAP-938: a currency's code before an amount keeps its currency in a
    // sum, as ₹ and Rs do.
    test("a sum after a currency's code keeps the currency", () {
      expect(line('INR 20 + 5'), line('₹20 + 5'));
      expect(line('INR 20 + 5'), '25.00 INR');
      expect(line('USD 20 + 5'), '25.00 USD');
      expect(line('EUR 3.50 + 2'), '5.50 EUR');
      expect(line('GBP 20 - 5'), '15.00 GBP');
      expect(line('JPY 20 * 2'), '40.00 JPY');
      expect(line('INR 20 / 4'), '5.00 INR');
      expect(line('INR 20 + 5%'), '21.00 INR');
      expect(line('INR 20,000 + 500'), '20,500.00 INR');
      expect(line('INR 2 lakh + 5'), '200,005.00 INR');
      expect(line('INR 20 + 5 in usd'), line('₹20 + 5 in usd'));
      expect(line('Lunch: INR 200 + 50'), '250.00 INR');
      expect(line('Food INR 500 + 50'), '550.00 INR');
      expect(line('x = INR 20 + 5'), '25.00 INR');
      expect(doc('Rent: INR 20000\nFood: INR 500 + 50\ntotal'), {
        0: '20,000.00 INR',
        1: '550.00 INR',
        2: '20,550.00 INR',
      });
      expect(line('INR 20'), '20.00 INR');
      expect(line('USD 20m'), '20,000,000.00 USD');
    });

    test('a code that is also a word, or in small letters, is not a '
        'currency before a sum', () {
      expect(line('TRY 20 + 5'), '25');
      expect(line('ABC 20 + 5'), '25');
      expect(line('inr 20 + 5'), '25');
    });

    test('a word that ends in rs before a number is not rupees', () {
      for (final prose in [
        'Mrs 20',
        'Mrs. 20',
        'Yrs 20',
        'Hrs. 4',
        'Drs 3',
        'rsvp 20',
        'Mrs20',
        'Yrs20',
        'RS20',
        'RS232',
        'RS232 + 5',
        'covers 20',
        'Rs',
      ]) {
        expect(line(prose), isNull, reason: prose);
      }
      expect(line('Mrs 20 + 5'), '25');
      expect(line('10rs'), '10.00 INR');
    });

    // KAP-918: RS-232 is a name. Read as a sum it was one rupee less 232.
    test("a unit's word with a dash and a number names something", () {
      for (final name in [
        'RS-232',
        'RS-485',
        'Rs-20',
        'RS-232 cable',
        'Buy an RS-232 cable',
        '2 RS-232 cables',
        '5 + RS-232',
        'F-16',
        'B-52',
        'KB-1',
      ]) {
        expect(line(name), isNull, reason: name);
      }
      expect(line('RS-232 adapter Rs 450'), '450.00 INR');
      expect(doc('Milk-40\nRS-232\ntotal'), {0: '40', 2: '40'});
      expect(line('Rice-5 kg'), '5 kg');
      expect(line('5km-2km'), '3 km');
      expect(line('10 km-2 km'), '8 km');
      expect(line('5 km-2'), line('5km-2'), reason: 'spaced as tight');
      expect(line('10 kg-2'), '8 kg');
      expect(line('100 USD-20'), '80.00 USD');
      expect(line('10 min-5'), '5 min');
      expect(line('pi-1'), '2.141593');
      expect(doc('km = 5\nkm-2'), {0: '5', 1: '3'});
    });

    test('the header total counts millions written as money as money', () {
      final evaluation = engine.evaluateDocumentWithSummary(
        'Budget\nRent: Rs 20m\nDeposit: INR 3m\nFees: 1m USD\nCable: 20m',
        titled: true,
      );
      expect(evaluation.results.values.where((r) => r.shows), isEmpty);
      expect(evaluation.totalText, '103,000,000.00 INR');
    });

    test('an x multiplies only between two amounts', () {
      expect(line('3 x 4'), '12');
      expect(line('15 x Clips(25mm)'), '25 mm');
      expect(line('1 x Clips & Fastners: 25mm'), '25 mm');
      expect(shown('15 x Clips(25mm)'), isEmpty);
    });

    test('a line that only states a value shows nothing', () {
      expect(
        shown('Clips: 25mm\nRun 5 km\n12 mangoes\nmilk \$3\n100'),
        isEmpty,
      );
    });

    test(
      'a line that works its answer out, or gives a name a value, shows it',
      () {
        expect(shown('food 300 + 50'), {0: '350'});
        expect(shown('hotel = 7 * 128'), {0: '896'});
        expect(shown('flights = 412'), {0: '412'});
        expect(shown('looker connector = 29 usd'), {0: '29.00 USD'});
        expect(shown('5 m to cm'), {0: '500 cm'});
      },
    );

    test('a stated line shows its value when a total line counts it', () {
      expect(shown('food: 300\nrent: 1200\ntotal'), {
        0: '300',
        1: '1,200',
        2: '1,500',
      });
      expect(
        shown('total\nfood: 300'),
        isNot(contains(1)),
        reason: 'the total is above it',
      );
    });

    // KAP-859: a number a word scales counts as something other than what is
    // written, so it shows what it counts as; a bare number still shows
    // nothing.
    test('a lakh or crore shows what it counts as', () {
      expect(shown('1.5 crore'), {0: '15,000,000.00 INR'});
      expect(shown('2 lakh\n500'), {0: '200,000.00 INR'});
      expect(shown('5 lakh INR'), {0: '500,000.00 INR'});
      expect(shown('₹2 lakh'), {0: '200,000.00 INR'});
      expect(shown('-3 lakh'), {0: '-300,000.00 INR'});
      expect(shown('500\n₹1000\nrent: 1200'), isEmpty);
      expect(shown('budget 3 crore'), isEmpty, reason: 'prose (KAP-122)');
    });

    // KAP-864: a scale word scales the number before it, so one before its
    // number, or with none, is a word like any other and shows nothing.
    test('a lakh or crore scales only a number it follows', () {
      expect(shown('5 lakh'), {0: '500,000.00 INR'});
      expect(shown('2 crore'), {0: '20,000,000.00 INR'});
      for (final line in [
        'lakh 5',
        'crore 2',
        'Crore 2',
        'lakh: 5',
        'lakh 5 INR',
        'crore + 5',
        'lakh',
        'a crore',
      ]) {
        expect(shown(line), isEmpty, reason: line);
      }
    });

    // KAPY-216: an amount written in words counts as a figure that is not
    // written, so it shows it, in English, Hindi and Hindi in Latin letters.
    // A label and a bare number is prose outside a block a total closes.
    test('an amount in words shows what it counts as', () {
      expect(
        shown('ten thousand rupees\ndas hazaar rupaye\nrent 12000\nfood 4500'),
        {0: '10,000.00 INR', 1: '10,000.00 INR'},
      );
      expect(shown('दस हज़ार रुपये'), {0: '10,000.00 INR'});
      expect(shown('10 hazaar rupaye'), {0: '10,000.00 INR'});
      expect(shown('5 हज़ार रुपये'), {0: '5,000.00 INR'});
      expect(shown('rent 12000\nfood 4500'), isEmpty);
      expect(shown('rent 12000\nfood 4500\ntotal'), {
        0: '12,000',
        1: '4,500',
        2: '16,500',
      });
    });

    test('a date shows only when the line is the date and nothing else', () {
      final clock = clockEngine();
      Iterable<int> showing(String body) => clock
          .evaluateDocumentWithSummary(body)
          .results
          .entries
          .where((entry) => entry.value.shows)
          .map((entry) => entry.key);
      expect(showing('today'), [0]);
      expect(showing('deadline = today'), [0]);
      expect(showing('Meeting: today'), isEmpty);
      expect(showing('Team sync: today'), isEmpty);
      expect(showing('call him today'), isEmpty);
    });

    test('the header total adds what shows and the money a note states', () {
      String? total(String body) =>
          engine.evaluateDocumentWithSummary(body).totalText;
      expect(total('milk \$3\neggs \$4'), '7.00 USD');
      expect(total('Clips: 25mm\nPipes: 1inch'), isNull);
      expect(total('Clips: 25mm\na = 2 + 3'), '5');
      expect(total('5 lakh INR\nrent: 1200\nfood: 300'), '501,500.00 INR');
      expect(total('Rent: 1200\nfood: 300'), isNull);
    });
  });
}
