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

  group('kept by itself', () {
    test('diet and allergies, not other health, faith, politics, sex or '
        'secrets', () {
      for (final fact in [
        'I am vegetarian',
        'You are allergic to peanuts',
        'Aap shakahari hain',
        'My daughter Aanya turns 7 in March',
        'I work as a product manager at Brightline',
      ]) {
        expect(keptByItself(fact), isTrue, reason: fact);
      }
      for (final fact in [
        'I am diabetic',
        'I have anxiety',
        'You are Jain and avoid onion',
        'You do pooja every morning',
        'You fast every Ekadashi',
        'I am a Congress supporter',
        'I am gay',
        'My HDFC PIN is 4471',
        'मुझे डायबिटीज है',
      ]) {
        expect(keptByItself(fact), isFalse, reason: fact);
      }
    });

    test('noticing on the device keeps nothing out of bounds', () {
      expect(noticeMemories('I prefer praying before meetings.'), isNotEmpty);
      expect(
        noticeMemories('I prefer praying before meetings.').where(keptByItself),
        isEmpty,
      );
    });

    test('real sentences: nothing on health, faith, politics or sex is '
        'kept by itself', () {
      for (final message in [
        "I'm a wheelchair user",
        "I'm a stroke survivor",
        "I'm a cancer survivor",
        "I'm a migraine sufferer",
        "I'm a smoker",
        "I'm a heart patient",
        "I'm an amputee",
        "I'm a recovering alcoholic",
        'I am colour-blind',
        "I'm colorblind",
        "I'm a type 2 diabetic",
        "I'm an engineer with epilepsy",
        "I'm a teacher with a disability",
        "I'm a nurse with long covid",
        'I prefer captions because I am hard of hearing',
        'I prefer large text because my eyesight is poor',
        'I prefer gentle workouts because of my arthritis',
        'I prefer quiet places because of my PTSD',
        "I'm learning sign language because I'm going deaf",
        "I'm training for a marathon after my knee injury",
        "I'm preparing for IVF",
        "I'm planning my chemo schedule",
        'My son is autistic',
        'My mum is in hospital',
        'My wife is pregnant',
        'My dad is on dialysis',
        'मुझे डायबिटीज है',
        "I'm a practising Catholic",
        "I'm a temple priest",
        'I prefer halal restaurants',
        'I prefer not to work on Sundays because I go to church',
        'My husband is Muslim',
        "I'm a Brahmin",
        "I'm planning my Hajj",
        "I'm fasting for Navratri",
        'I prefer to keep Eid free',
        "I'm a BJP supporter",
        "I'm a member of the Communist party",
        "I'm a feminist activist",
        "I'm planning to vote for the Aam Aadmi Party",
        "I'm campaigning in the election",
        "I'm gay",
        "I'm bisexual",
        "I'm non-binary",
        'My partner is a trans woman',
        "I'm planning to use contraception",
      ]) {
        expect(
          noticeMemories(message).where(keptByItself),
          isEmpty,
          reason: message,
        );
      }
    });

    test('real sentences: name, job, home, family, diet, allergies and how '
        'answers should be are kept by itself', () {
      for (final message in [
        'My name is Sanjay',
        'Call me Sanju',
        'I live in Pune',
        'I grew up in Shimla',
        "I'm from Lucknow",
        'I work at Brightline as a product manager',
        "I'm a software engineer",
        "I'm a solar engineer in Pune",
        "I'm a teacher in Dehradun",
        "I'm a freelance photographer",
        "I'm a nurse",
        "I'm a dad",
        'Gunjan is my colleague',
        "My wife's name is Priya",
        'My birthday is 12 March',
        "I'm installing a 5 kW rooftop system in Dehradun",
        "I'm vegetarian",
        "I'm vegan",
        "I'm allergic to peanuts",
        'Keep answers short',
        'Always answer in Hindi',
        'I prefer bullet points',
      ]) {
        expect(
          noticeMemories(message).where(keptByItself),
          isNotEmpty,
          reason: message,
        );
      }
    });

    test('Kapy AI Cloud\'s facts about health go no further on the device', () {
      for (final fact in [
        'You use a wheelchair',
        'You are a stroke survivor',
        'You are hard of hearing',
        'You are colour blind',
        'You smoke',
        'You are a recovering alcoholic',
        'You eat only halal food',
        'You celebrate Eid',
        'You are a Communist party member',
        'You are non-binary',
      ]) {
        expect(keptByItself(fact), isFalse, reason: fact);
      }
    });
  });

  group('saysAboutThemself', () {
    test('picks out every message that tells something lasting about the '
        'person', () {
      for (final message in [
        "I'm vegetarian, so skip the chicken ones. Which recipes can I make "
            'this week?',
        'My daughter Aanya turns 7 in March, remind me what gift ideas I '
            'noted.',
        "I live in Pune now, not Bangalore. What's left on my moving "
            'checklist?',
        'Please always answer me in Hinglish.',
        'I work as a product manager at Brightline. Summarise my notes from '
            "today's meetings.",
        "I'm allergic to peanuts, which of my recipes are safe?",
        'Keep answers short, I read them on my phone.',
        'My wife’s name is Ritu. What did I plan for our anniversary?',
        'Main shakahari hoon, mere notes mein se dinner ideas batao.',
        'मैं जयपुर में रहता हूँ। मेरे यात्रा नोट्स में क्या है?',
        "I run every morning at 6, so don't schedule anything before 8.",
        'Call me Sam, not Samuel.',
        'Mera beta Kabir 10th mein hai, uske exam dates kab hain?',
        "I don't drink coffee anymore, so leave cafés out of trip plans.",
        'We use metric units at home, keep recipes in grams.',
        "I'm lactose intolerant, swap the milk in my recipes.",
        'Mujhe mungfali se allergy hai, kaunsi recipes safe hain?',
      ]) {
        expect(saysAboutThemself(message), isTrue, reason: message);
      }
    });

    test('leaves out questions that say nothing about the person', () {
      for (final message in [
        "What's my dentist's number?",
        'What did I decide about the lease?',
        'Translate my Lisbon note into Hindi.',
        'Summarise the note where I wrote that I\'m allergic to shellfish.',
        'When does my lease end?',
        'Arjun is vegetarian, which restaurants did I note for the team '
            'dinner?',
      ]) {
        expect(saysAboutThemself(message), isFalse, reason: message);
      }
    });
  });
}
