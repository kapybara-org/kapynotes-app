import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_memory.dart';
import 'package:kapy_notes/ai/memory_words.dart';
import 'package:kapy_notes/data/stamped.dart';

KapyMemory _memory(String text, {int at = 1, String? id}) =>
    KapyMemory(id: id ?? 'id-$text', text: Stamped(text, at), createdAt: at);

void main() {
  group('parseMemoryAsk', () {
    test('"remember that" keeps the rest of the sentence, as said', () {
      final ask = parseMemoryAsk('Remember that Gunjan is my colleague.')!;
      expect(ask.remember, ['Gunjan is my colleague']);
      expect(ask.rest, isEmpty);
    });

    test('a request phrased as a question still asks', () {
      expect(
        parseMemoryAsk('Can you remember that I’m vegetarian?')!.remember,
        ["I'm vegetarian"],
      );
      expect(
        parseMemoryAsk('please keep in mind: keep answers short')!.remember,
        ['Keep answers short'],
      );
    });

    test('a question to answer is left over', () {
      final ask = parseMemoryAsk(
        'Remember that I prefer metric units. How long is the Dehradun trip?',
      )!;
      expect(ask.remember, ['I prefer metric units']);
      expect(ask.rest, 'How long is the Dehradun trip?');
    });

    test('what is not about memory is not read as a memory', () {
      expect(parseMemoryAsk('Remember to call mum tomorrow'), isNull);
      expect(parseMemoryAsk('Remember that trip to Goa?'), isNull);
      expect(parseMemoryAsk('Do you remember my trip note?'), isNull);
      expect(parseMemoryAsk('What did I note about rooftop panels?'), isNull);
      expect(parseMemoryAsk('Forget it'), isNull);
      expect(parseMemoryAsk('Forget the previous answer'), isNull);
    });

    test('"forget" says what about, or everything', () {
      expect(parseMemoryAsk('Forget that Gunjan is my colleague')!.forget, [
        'Gunjan is my colleague',
      ]);
      expect(parseMemoryAsk('please forget about Dehradun.')!.forget, [
        'Dehradun',
      ]);
      expect(
        parseMemoryAsk('Forget everything you know about me')!.forgetAll,
        isTrue,
      );
      expect(parseMemoryAsk('forget everything')!.forgetAll, isTrue);
      expect(
        parseMemoryAsk(
          'Forget that Sam, Priya and Ana are my colleagues',
        )!.forget,
        ['Sam, Priya and Ana are my colleagues'],
      );
      expect(parseMemoryAsk('Could you forget Dehradun?')!.forget, [
        'Dehradun',
      ]);
    });

    test('a question that only mentions remembering goes to the model', () {
      expect(parseMemoryAsk("Can you remember my dentist's name?"), isNull);
      expect(
        parseMemoryAsk('Could you remember the wifi password from my notes?'),
        isNull,
      );
    });

    test('"forget" that runs on into a question is the question', () {
      for (final text in [
        'Forget the train, how do I get there by bus?',
        'Forget Lisbon, what did I plan for Porto?',
        'Forget Lisbon, tell me about Porto instead',
        'Forget about the budget for now and summarise the trip',
      ]) {
        expect(parseMemoryAsk(text), isNull, reason: text);
      }
    });
  });

  group('noticeMemories', () {
    test('lasting facts and preferences are noticed', () {
      expect(
        noticeMemories("I'm installing a 5 kW rooftop system in Dehradun."),
        ["I'm installing a 5 kW rooftop system in Dehradun"],
      );
      expect(noticeMemories('keep answers short'), ['Keep answers short']);
      expect(noticeMemories('Gunjan is my colleague'), [
        'Gunjan is my colleague',
      ]);
      expect(noticeMemories('My name is Sanjay.'), ['My name is Sanjay']);
      expect(noticeMemories('I’m a solar engineer in Pune'), [
        "I'm a solar engineer in Pune",
      ]);
      expect(noticeMemories('Always answer in Hindi'), [
        'Always answer in Hindi',
      ]);
    });

    test('the clause before a question is read, the question is not', () {
      expect(
        noticeMemories(
          "I'm installing a 5 kW rooftop system in Dehradun, how many panels do I need?",
        ),
        ["I'm installing a 5 kW rooftop system in Dehradun"],
      );
      expect(noticeMemories('Is Gunjan my colleague?'), isEmpty);
      expect(noticeMemories('Where do I live?'), isEmpty);
    });

    test('passing moods and other people\'s things are not', () {
      expect(noticeMemories("I'm tired today"), isEmpty);
      expect(noticeMemories("I'm a little under the weather"), isEmpty);
      expect(noticeMemories("This is my colleague's report"), isEmpty);
      expect(noticeMemories('Summarise my notes from this week'), isEmpty);
      expect(noticeMemories("I'm going to the shop"), isEmpty);
    });
  });

  group('forgetMatches', () {
    final memories = [
      _memory('Gunjan is my colleague'),
      _memory("I'm installing a 5 kW rooftop system in Dehradun"),
      _memory('My name is Sanjay'),
    ];

    test('finds the memory that shares most of its words', () {
      expect(forgetMatches(memories, 'Gunjan').map((m) => m.text.v), [
        'Gunjan is my colleague',
      ]);
      expect(
        forgetMatches(memories, 'the rooftop system').map((m) => m.text.v),
        ["I'm installing a 5 kW rooftop system in Dehradun"],
      );
      expect(
        forgetMatches(memories, 'my name').single.text.v,
        'My name is Sanjay',
      );
    });

    test('finds nothing for words no memory has', () {
      expect(forgetMatches(memories, 'my cat'), isEmpty);
      expect(
        forgetMatches(memories, 'Priya and her rooftop garden plans'),
        isEmpty,
      );
    });
  });

  group('pickMemories', () {
    test('how answers should be and the matching ones come first', () {
      final memories = [
        _memory('Gunjan is my colleague', at: 5),
        _memory('Keep answers short', at: 1),
        _memory("I'm installing a 5 kW rooftop system in Dehradun", at: 2),
        _memory('I live in Pune', at: 4),
      ];
      final picked = pickMemories(
        memories,
        'How many panels for my rooftop system?',
        max: 2,
      );
      expect(picked.map((m) => m.text.v), [
        'Keep answers short',
        "I'm installing a 5 kW rooftop system in Dehradun",
      ]);
    });

    test('the newest fill what is left', () {
      final memories = [
        _memory('Old fact one', at: 1),
        _memory('Newer fact two', at: 2),
        _memory('Newest fact three', at: 3),
      ];
      expect(
        pickMemories(
          memories,
          'Unrelated question',
          max: 2,
        ).map((m) => m.text.v),
        ['Newest fact three', 'Newer fact two'],
      );
    });

    test('they never pass the budget, however many there are', () {
      final memories = [
        for (var i = 0; i < 200; i++) _memory('Fact number $i NaN', at: i),
      ];
      final picked = pickMemories(memories, 'fact');
      expect(picked.length, lessThanOrEqualTo(memoryContextMax));
      expect(
        picked.fold<int>(0, (sum, m) => sum + m.text.v.length),
        lessThanOrEqualTo(memoryContextChars),
      );
      expect(picked, isNotEmpty);
    });
  });

  test('memorySlot: a new name or home replaces the old one', () {
    expect(memorySlot('My name is Sanjay'), 'name');
    expect(memorySlot('Call me Sanj'), 'name');
    expect(memorySlot('I live in Dehradun'), 'home');
    expect(memorySlot('Keep answers short'), isNull);
  });
}
