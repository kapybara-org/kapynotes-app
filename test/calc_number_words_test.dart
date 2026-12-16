import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/number_words.dart';
import 'package:kapy_notes/calc/phrases.dart';

const _rates = <String, double>{'EUR': 0.5, 'GBP': 0.25, 'INR': 80.0};

String? _line(String source) =>
    CalcEngine(ratesPerUsd: _rates).evaluateDocument(source)[0]?.text;

int? _value(String words) => NumberWords.value(words);

void main() {
  group('number words with a currency', () {
    test('reads the amounts MAI writes in Hindi words', () {
      expect(_line('दोपहर का खाना दो सौ पचास रुपए'), '250.00 INR');
      expect(_line('टैक्सी एक सौ बीस रुपए'), '120.00 INR');
      expect(_line('खाना दो सौ पचास रुपये'), '250.00 INR');
      expect(_line('खाना सौ रुपये'), '100.00 INR');
      expect(_line('चाय पचास पैसे'), '0.50 INR');
    });

    test('reads rupees, paise, dollars and cents in English words', () {
      expect(_line('chai twenty rupees and fifty paise'), '20.50 INR');
      expect(_line('chai twenty rupees fifty paise'), '20.50 INR');
      expect(_line('lunch fifteen dollars and twenty cents'), '15.20 USD');
      expect(_line('tip twenty five cents'), '0.25 USD');
      expect(_line('lunch two hundred and fifty rupees'), '250.00 INR');
      expect(
        _line('rent thirty-eight thousand five hundred rupees'),
        '38,500.00 INR',
      );
      expect(_line('trip fifteen hundred rupees'), '1,500.00 INR');
    });

    // KAPY-216 follow-up (KAPY-35 N1): 'a' or 'an' before a hundred or a
    // scale is one of it, as 'one' is.
    test('reads "a" or "an" before a hundred or a scale as one', () {
      expect(_line('a hundred and twenty euros'), '120.00 EUR');
      expect(_line('a thousand rupees'), '1,000.00 INR');
      expect(_line('A lakh rupees'), '100,000.00 INR');
      expect(_line('rent a thousand dollars'), '1,000.00 USD');
      expect(_line('an hundred rupees'), '100.00 INR');
      expect(_line('not a hundred dollars'), isNull);
      expect(_value('a hundred and twenty'), 120);
      expect(_value('A lakh'), 100000);
    });

    test('reads Hindi words for dollars and cents', () {
      expect(_line('किताब पंद्रह डॉलर बीस सेंट'), '15.20 USD');
      expect(_line('किताब पंद्रह डॉलर'), '15.00 USD');
    });

    test('scales with lakh, crore and hazaar in words', () {
      expect(_line('budget one lakh twenty thousand rupees'), '120,000.00 INR');
      expect(_line('बजट दो लाख पचास हज़ार रुपये'), '250,000.00 INR');
      expect(_line('बजट दो लाख पचास हजार रुपये'), '250,000.00 INR');
      expect(_line('बजट एक करोड़ रुपये'), '10,000,000.00 INR');
      expect(_line('बजट एक करोड\u093C रुपये'), '10,000,000.00 INR');
      expect(_line('कमरा हज़ार रुपये'), '1,000.00 INR');
      expect(_line('पाँच हज़ार दो सौ रुपये'), '5,200.00 INR');
    });

    // KAPY-216: Hindi in Latin letters, for the words whose spelling people
    // agree on, and 'do' that is an English verb before an English number.
    test('reads Hindi number words written in Latin letters', () {
      expect(_line('das hazaar rupaye'), '10,000.00 INR');
      expect(_line('rent pachaas hazaar rupaye'), '50,000.00 INR');
      expect(_line('do sau pachaas rupaye'), '250.00 INR');
      expect(_line('paanch lakh rupaye'), '500,000.00 INR');
      expect(_line('chai bees rupaye'), '20.00 INR');
      expect(_line('10 hazaar rupaye'), '10,000.00 INR');
      expect(_line('I can do ten dollars'), '10.00 USD');
      expect(_line('das hazaar'), isNull, reason: 'no currency, prose');
      expect(_line('bees paanch rupaye'), isNull, reason: 'no such number');
    });

    // KAPY-216: a hundred or a scale is one of it on its own only where no
    // word in Latin letters comes before it. Such a word may be a number it
    // can't read, as 'pachpan' (55), so the line is marked and left out,
    // rather than counted as 1,000 or 100. Every Hindi number to 99 is read
    // in Devanagari, so a Devanagari word there is a label.
    test('marks an amount whose words before the scale it cannot read', () {
      final engine = CalcEngine(ratesPerUsd: _rates);
      for (final (body, words) in [
        ('pachpan thousand rupees', 'pachpan thousand'),
        ('rent pachpan hazaar rupaye', 'pachpan hazaar'),
        ('pachpan sau rupaye', 'pachpan sau'),
        ('lunch hundred rupees', 'lunch hundred'),
      ]) {
        final result = engine.evaluateDocumentWithSummary(
          'thousand rupees\n$body',
        );
        final line = result.results[1]!;
        expect(line.text, '? INR', reason: body);
        expect(line.shows, isTrue, reason: body);
        expect(line.count?.mark, isTrue, reason: body);
        expect(line.count?.text, contains('“$words”'), reason: body);
        expect(result.totalText, '1,000.00 INR', reason: body);
        expect(result.totalLeavesOut, isTrue, reason: body);
      }
      expect(_line('thousand rupees'), '1,000.00 INR');
      expect(_line('sau rupaye'), '100.00 INR');
      expect(_line('rent: thousand rupees'), '1,000.00 INR');
      expect(_line('कमरा हज़ार रुपये'), '1,000.00 INR');
      expect(_line('खाना सौ रुपये'), '100.00 INR');
      expect(_line('पचपन हज़ार रुपये'), '55,000.00 INR');
      expect(_line('rent paanch hazaar rupaye'), '5,000.00 INR');
      expect(_line('not thousand rupees'), isNull);
      // 'a' before the scale says one of it, so nothing goes unread.
      for (final body in [
        'a hundred dollars',
        'rent a thousand rupees',
        'about an hundred rupees',
        'A lakh rupees',
      ]) {
        expect(Phrases.unreadAmount(body), isNull, reason: body);
        expect(_line(body), isNot(startsWith('?')), reason: body);
      }
      final total = engine.evaluateDocumentWithSummary(
        'pachpan thousand rupees\n500 rupees\ntotal',
      );
      expect(total.results[2]!.text, '500.00 INR');
      expect(total.results[2]!.count?.mark, isTrue);
      expect(total.results[2]!.count?.text, contains('line 1'));
    });

    // KAP-887: the mark names the one word it couldn't read.
    test('a marked amount knows the word it could not read', () {
      final engine = CalcEngine(ratesPerUsd: _rates);
      for (final (body, word) in [
        ('blah thousand', 'blah'),
        ('Blah Thousand', 'Blah'),
        ('blah thousand five hundred', 'blah'),
        ('pachpan thousand rupees', 'pachpan'),
        ('rent pachpan hazaar rupaye', 'pachpan'),
      ]) {
        final line = engine.evaluateDocumentWithSummary(body).results[0]!;
        expect(line.text, startsWith('?'), reason: body);
        expect(line.unread, word, reason: body);
      }
      expect(
        engine.evaluateDocumentWithSummary('5 thousand').results[0]?.unread,
        isNull,
      );
    });

    // KAP-885: a line of just a word and a scale, as '3 thousand' is with a
    // figure, is marked where the word makes no number.
    test('marks a word before a scale on a line of its own', () {
      final engine = CalcEngine(ratesPerUsd: _rates);
      for (final (body, words) in [
        ('blah thousand', 'blah thousand'),
        ('pachpan hazaar', 'pachpan hazaar'),
        ('Blah Thousand', 'Blah Thousand'),
        ('blah thousand five hundred', 'blah thousand five hundred'),
      ]) {
        final result = engine.evaluateDocumentWithSummary('$body\n500\ntotal');
        final line = result.results[0]!;
        expect(line.text, '?', reason: body);
        expect(line.shows, isTrue, reason: body);
        expect(line.count?.mark, isTrue, reason: body);
        expect(line.count?.text, contains('“$words”'), reason: body);
        expect(result.results[2]!.text, '500', reason: body);
        expect(result.results[2]!.count?.mark, isTrue, reason: body);
      }
      for (final body in [
        'five thousand',
        'a thousand',
        'thousand',
        'Thousand Oaks',
        'blah five thousand',
        'one in a thousand',
        'I walked a thousand miles',
        'कमरा हज़ार',
        'Top hundred',
        'the thousand',
        'my hundred',
        'few hundred',
        'First thousand',
      ]) {
        expect(Phrases.unreadAmount(body), isNull, reason: body);
        expect(_line(body), isNull, reason: body);
      }
      expect(
        engine.evaluateDocument('blah = 3\nblah thousand')[1]?.text,
        '3,000',
        reason: 'a name the note gave a value is read',
      );
    });

    // KAPY-75 L1 on #639: 'a' or 'an' is one only before a hundred or a
    // scale, never before any other number word.
    test('reads "a" before other number words as nothing', () {
      expect(_line('a twenty dollars'), isNull);
      expect(_line('an fifty rupees'), isNull);
    });

    test('leaves a figure with a scale word to that figure', () {
      expect(_line('budget 2 lakh rupees'), '200,000.00 INR');
      expect(_line('बजट 5 सौ रुपये'), isNot('100.00 INR'));
    });

    test('says what each Hindi word is worth', () {
      const words = {
        'एक': 1,
        'पाँच': 5,
        'पांच': 5,
        'छह': 6,
        'दस': 10,
        'उन्नीस': 19,
        'इक्कीस': 21,
        'पच्चीस': 25,
        'उनतीस': 29,
        'अड\u093Cतीस': 38,
        'पैंतीस': 35,
        'उनचास': 49,
        'अड\u093Cतालीस': 48,
        'पचास': 50,
        'छप्पन': 56,
        'सड\u093Cसठ': 67,
        'अड\u093Cसठ': 68,
        'उनहत्तर': 69,
        'पचहत्तर': 75,
        'उन्यासी': 79,
        'अस्सी': 80,
        'नवासी': 89,
        'नब्बे': 90,
        'निन्यानवे': 99,
      };
      words.forEach((word, number) {
        expect(_value(word), number, reason: word);
      });
    });

    test('reads a nukta written as one letter or as two', () {
      expect(_line('खाना अ\u095Cतीस रुपये'), '38.00 INR');
      expect(_line('खाना अड\u093Cतीस रुपये'), '38.00 INR');
    });

    test('counts the words the way they are said', () {
      expect(_value('two hundred fifty'), 250);
      expect(_value('one hundred and five thousand'), 105000);
      expect(_value('twenty-five'), 25);
      expect(_value('दो सौ पचास'), 250);
      expect(_value('एक सौ और पाँच'), 105);
      expect(_value('two lakh fifty thousand'), 250000);
    });

    test('refuses words that do not make a number', () {
      expect(_value('one two'), isNull);
      expect(_value('twenty fifty'), isNull);
      expect(_value('twenty and fifty'), isNull);
      expect(_value('बीस पाँच'), isNull);
      expect(_value('two hundred hundred'), isNull);
      expect(_value('thousand lakh'), isNull);
      expect(_value('fifty thousand two lakh'), isNull);
      expect(_line('chai ten and five rupees'), isNull);
      expect(_line('chai one two rupees'), isNull);
    });
  });

  group('number words stay prose without a currency', () {
    test('plain sentences and bare number words are not calculations', () {
      expect(_line('I have two apples'), isNull);
      expect(_line('one two three'), isNull);
      expect(_line('twenty five'), isNull);
      expect(_line('दो सौ पचास'), isNull);
      expect(_line('मेरे पास दो भाई हैं'), isNull);
      expect(_line('meeting at five'), isNull);
    });

    test('a spelled amount after not or or is not read', () {
      expect(Phrases.spoken('not one dollar'), isNull);
      expect(
        Phrases.spoken('five rupees or ten rupees'),
        '5 rupees or ten rupees',
      );
      expect(Phrases.spoken('नहीं पचास रुपये'), isNull);
      expect(_line('not one dollar'), isNull);
    });

    test('a minor unit after and still joins its major', () {
      expect(_line('chai twenty rupees and fifty paise'), '20.50 INR');
      expect(
        Phrases.spoken('ten dollars and fifteen dollars'),
        '10 dollars and fifteen dollars',
      );
    });

    test('a weight in pounds is not money', () {
      expect(_line('I weigh seventy pounds'), isNull);
      expect(Phrases.spoken('I weigh seventy pounds'), isNull);
    });

    test('a word that only holds a number word is left alone', () {
      expect(Phrases.spoken('someone paid money'), isNull);
      expect(Phrases.spoken('stone rupees'), isNull);
    });

    test('rewrites only the words before the currency', () {
      expect(Phrases.spoken('chai fifty paise'), 'chai 0.5 inr');
      expect(Phrases.spoken('lunch two hundred rupees'), 'lunch 200 rupees');
    });
  });
}
