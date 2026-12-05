/// What a word in a question may mean besides itself, all worked out on this
/// device: nothing here reaches a search service.
///
/// [wordStem] folds a word's common English endings, so "flights" finds
/// "flight" and "booked" finds "booking". [relatedWords] links a word to its
/// topic ("trip" to "flight" and "hotel", "much" to amounts of money) and a
/// place to what lies in it ("Lisbon" to "Alfama", "Japan" to "Kyoto").
library;

/// [word] without its common English endings: "flights" and "flight",
/// "booked" and "booking", "cities" and "city" each come to one form.
String wordStem(String word) {
  var w = word.toLowerCase();
  if (w.endsWith("'s") || w.endsWith('’s')) w = w.substring(0, w.length - 2);
  if (w.length <= 3) return w;
  String cut(int n) => w.substring(0, w.length - n);
  if (w.endsWith('ies') && w.length > 4) return '${cut(3)}y';
  if (w.endsWith('sses')) return cut(2);
  if (w.endsWith('ing') && w.length > 5) return _undouble(cut(3));
  if (w.endsWith('ed') && w.length > 4) return _undouble(cut(2));
  if (w.endsWith('es') && w.length > 4 && _sibilant.hasMatch(cut(2))) {
    return cut(2);
  }
  if (w.endsWith('s') && !_keepsS.hasMatch(w)) return cut(1);
  return w;
}

final RegExp _keepsS = RegExp(r'(?:ss|us|is)$');

final RegExp _sibilant = RegExp(r'(?:s|x|z|ch|sh)$');

/// "planned" and "shopping" lose their doubled last letter with the ending.
String _undouble(String w) =>
    w.length > 3 &&
        w[w.length - 1] == w[w.length - 2] &&
        !'lsz'.contains(w[w.length - 1])
    ? w.substring(0, w.length - 1)
    : w;

/// The words [term] is linked to by topic or place, as stems, without the
/// term's own. Amounts of money also match by their currency signs, which
/// are in [moneySigns].
Set<String> relatedWords(String term) {
  final stem = wordStem(term);
  return {for (final group in _links[stem] ?? const <int>[]) ..._groups[group]}
    ..remove(stem);
}

/// Whether [term] asks about money, so a note's amounts count.
bool asksAboutMoney(String term) =>
    (_links[wordStem(term)] ?? const <int>[]).contains(0);

/// The signs an amount of money is written with.
const List<String> moneySigns = ['₹', r'$', '€', '£', '¥'];

/// Topic words first, money at 0, then each place with what lies in it.
final List<Set<String>> _groups = [
  for (final words in [..._topics, ..._places])
    {for (final w in words.split(' ')) wordStem(w)},
];

final Map<String, List<int>> _links = () {
  final links = <String, List<int>>{};
  for (final (i, group) in _groups.indexed) {
    for (final stem in group) {
      (links[stem] ??= []).add(i);
    }
  }
  return links;
}();

const List<String> _topics = [
  'money much cost costs price spend spent spending budget total paid pay '
      'payment expense expenses amount bill bills fee fees rs inr usd eur '
      'rupee rupees dollar dollars euro euros',
  'trip travel journey holiday vacation flight hotel airbnb hostel booking '
      'itinerary airport train visa passport luggage packing tour sightseeing '
      'ticket tickets',
  'food eat restaurant dinner lunch breakfast meal groceries grocery recipe '
      'cafe snack cook cooking',
  'health doctor appointment medicine dentist clinic hospital prescription '
      'symptom checkup',
  'work meeting agenda standup project deadline client office minutes '
      'colleague',
  'home rent house flat apartment repair plumber electrician maintenance '
      'landlord',
  'shopping buy purchase order delivery',
  'exercise workout gym run running yoga fitness',
  'todo task pending checklist reminder',
  'birthday party gift celebration anniversary',
  'school class homework exam study lecture course',
  'car fuel petrol diesel service insurance mileage',
  'solar panel panels inverter rooftop battery kw',
];

const List<String> _places = [
  'portugal lisbon porto alfama belem baixa chiado sintra cascais algarve',
  'lisbon alfama belem baixa chiado sintra cascais',
  'spain madrid barcelona seville valencia granada malaga ibiza',
  'barcelona gracia eixample sagrada barceloneta gothic',
  'france paris nice lyon marseille bordeaux provence',
  'paris montmartre marais louvre eiffel versailles',
  'italy rome florence venice milan naples amalfi tuscany',
  'rome trastevere vatican colosseum',
  'uk england london edinburgh manchester oxford cambridge scotland',
  'london soho camden shoreditch westminster heathrow kensington',
  'germany berlin munich hamburg frankfurt cologne',
  'berlin kreuzberg mitte',
  'netherlands amsterdam rotterdam jordaan',
  'greece athens santorini mykonos crete',
  'turkey istanbul cappadocia antalya sultanahmet beyoglu kadikoy',
  'czech prague',
  'austria vienna salzburg',
  'switzerland zurich geneva interlaken zermatt lucerne',
  'usa america nyc york manhattan brooklyn queens francisco chicago boston '
      'seattle vegas miami',
  'nyc manhattan brooklyn queens harlem jfk',
  'canada toronto vancouver montreal banff',
  'japan tokyo kyoto osaka hokkaido nara hiroshima',
  'tokyo shibuya shinjuku asakusa ginza akihabara harajuku',
  'kyoto gion arashiyama',
  'thailand bangkok phuket chiang krabi pattaya',
  'indonesia bali ubud seminyak canggu kuta jakarta',
  'singapore sentosa marina orchard',
  'uae dubai abu dhabi marina',
  'vietnam hanoi saigon danang hoi',
  'australia sydney melbourne brisbane perth',
  'india mumbai delhi bangalore bengaluru chennai kolkata hyderabad pune goa '
      'jaipur kerala',
  'mumbai bandra andheri colaba juhu powai worli',
  'delhi gurgaon gurugram noida saket connaught',
  'bangalore bengaluru koramangala indiranagar whitefield hsr jayanagar',
  'goa panaji calangute anjuna baga',
  'kerala kochi munnar alleppey',
  'nepal kathmandu pokhara',
  'sri lanka colombo kandy galle ella',
  'maldives male',
  'egypt cairo giza luxor',
  'mexico cancun tulum oaxaca',
  'brazil rio paulo',
  'korea seoul busan',
];
