import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/format.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/calc/keyword_help.dart';

/// A count times a price, the way people type it (KAP-1086).
///
/// Each [Line] is one line of a note as people write it, with `Total` under
/// it: what the note shows beside the line and counts in the total, and,
/// where 1.40 showed something else, what that was. `null` is no answer.
/// The lists are the record of what the calculator reads, so they are kept
/// for reading as much as for running.
class Line {
  final String typed;
  final String? right;

  /// What 1.40 showed beside the line, or [same].
  final String? was;

  const Line(this.typed, this.right, {this.was = same});

  static const same = 'the same';
}

/// A note of a few lines, with `Total` under it (KAP-1089): what each line
/// shows and, last, what the total line shows; and, where it differed, what
/// they showed before.
class Note {
  final String typed;
  final List<String?> right;
  final List<String?>? was;

  const Note(this.typed, this.right, {this.was});
}

/// The same small rate table as calc_engine_test, so amounts are fixed.
const _rates = <String, double>{
  'EUR': 0.5,
  'GBP': 0.25,
  'JPY': 100.0,
  'INR': 80.0,
};

/// Lines of money: a count times a price, which comes to money.
const priced = <String, List<Line>>{
  'the lines of 29 December': [
    Line('Design 4 x €450', '1,800.00 EUR', was: '450.00 EUR'),
    Line('Photos 40 x \$3.50', '140.00 USD', was: '3.50 USD'),
    Line('Hotel 9 nights x €128', '1,152.00 EUR', was: '128.00 EUR'),
    Line('Hotel 9 nights × €128', '1,152.00 EUR', was: null),
    Line('Paint 2 cans × \$32', '64.00 USD', was: null),
    Line('Dinner 4 people × €35', '140.00 EUR', was: null),
    Line('Website 5 days at €450', '2,250.00 EUR', was: '450.00 EUR'),
    Line('Hotel: 9 nights at €128', '1,152.00 EUR', was: '128.00 EUR'),
    Line('40 photos at \$3.50', '140.00 USD', was: '3.50 USD'),
    Line('Photos 40 @ \$3.50', '140.00 USD', was: '3.50 USD'),
    Line('3 hours at \$80/hour', '240.00 USD', was: '80 USD/h'),
    Line('12h @ \$80', '960.00 USD', was: '80.00 USD'),
    Line('Bananas 1.5 kg × ₹60', '90.00 INR', was: '90.0 kg·INR'),
    Line('Petrol 32 l × €1.68', '53.76 EUR', was: '53.76 L·EUR'),
    Line('Drive 240 km × €0.30', '72.00 EUR', was: '72.00 km·EUR'),
    Line('3 tickets \$20 each', '60.00 USD', was: null),
    Line('Design: 4 x €450', '1,800.00 EUR'),
    Line('Hotel: 9 nights × €128', '1,152.00 EUR'),
  ],
  'x, X, × and * read alike, either way round': [
    Line('Design 4 X €450', '1,800.00 EUR', was: '450.00 EUR'),
    Line('Design 4 * €450', '1,800.00 EUR'),
    Line('Design 4x€450', '1,800.00 EUR', was: '450.00 EUR'),
    Line('Design 4 x€450', '1,800.00 EUR', was: '450.00 EUR'),
    Line('Coffee 2x€3.50', '7.00 EUR', was: '3.50 EUR'),
    Line('Photos 40x\$3.50', '140.00 USD', was: '3.50 USD'),
    Line('4 x €450', '1,800.00 EUR'),
    Line('2 x 3 x €4', '24.00 EUR'),
    Line('Design €450 x 4', '1,800.00 EUR'),
    Line('€450 x 4 days', '1,800.00 EUR', was: '1,800 EUR·day'),
    Line('Hotel €128 × 9 nights', '1,152.00 EUR', was: null),
    Line('Hotel €128 x 9 nights', '1,152.00 EUR', was: null),
    Line('Mangoes ₹450 × 3 kg', '1,350.00 INR', was: '1,350 INR·kg'),
    Line('\$80/hour × 3 hours', '240.00 USD'),
    Line('1.5 kg × ₹60/kg', '90.00 INR'),
    Line('Rate \$80/h x 12 h', '960.00 USD'),
    Line('hotel = 9 nights at €128', '1,152.00 EUR', was: '128.00 EUR'),
  ],
  'quotes and invoices': [
    Line('Copywriting 2,000 words x \$0.12', '240.00 USD', was: '0.12 USD'),
    Line('Translation 3500 words × €0.08', '280.00 EUR', was: null),
    Line('Translation: 3,500 words at €0.08', '280.00 EUR', was: '0.08 EUR'),
    Line('Translation 1,200 words @ €0.10', '120.00 EUR', was: '0.10 EUR'),
    Line('Consulting 6 hours × £95', '570.00 GBP', was: '570 h·GBP'),
    Line('Consulting: 6 hrs x £95', '570.00 GBP', was: '570 h·GBP'),
    Line('- Logo 3 hours x \$80', '240.00 USD', was: '80.00 USD'),
    Line('Editing 2.5 hours x £60', '150.00 GBP', was: '60.00 GBP'),
    Line('Voiceover 30 min x \$5', '150.00 USD', was: '150 min·USD'),
    Line('3 hours at \$80 per hour', '240.00 USD', was: '80 USD/h'),
    Line('Dev 10 days x €600', '6,000.00 EUR', was: '600.00 EUR'),
    Line('Photography 1 day × £850', '850.00 GBP', was: '850 day·GBP'),
    Line('Support 2 weeks × €900', '1,800.00 EUR', was: '1,800 week·EUR'),
    Line('Retainer 3 months × \$1,500', '4,500.00 USD', was: '4,500 month·USD'),
    Line('Coworking 3 months at €250', '750.00 EUR', was: '250.00 EUR'),
    Line('Hosting 12 months x €8', '96.00 EUR', was: '8.00 EUR'),
    Line('Storage 200 GB × \$0.02', '4.00 USD', was: '4.00 GB·USD'),
    Line('Licences 5 x \$49', '245.00 USD', was: '49.00 USD'),
    Line('Figma 3 seats × \$15', '45.00 USD', was: null),
    Line('Stock photos 15 licences × \$12', '180.00 USD', was: null),
    Line('Seats: 12 × \$8', '96.00 USD'),
    Line('Workshop 2 x ₹15,000', '30,000.00 INR', was: '15,000.00 INR'),
    Line('Logo 1 x \$400', '400.00 USD'),
    Line('Hours: 37.5 x £40', '1,500.00 GBP'),
    Line('Interviews 8 @ €150', '1,200.00 EUR', was: '150.00 EUR'),
    Line('Illustrations 6 at £120', '720.00 GBP', was: '120.00 GBP'),
    Line('Licences 10 x \$49 - 15%', '416.50 USD', was: '41.65 USD'),
    Line('Design 2 x €450 - 10%', '810.00 EUR', was: '405.00 EUR'),
    Line('Copy 1,000 words x £0.10 + 20%', '120.00 GBP', was: '0.12 GBP'),
    Line('Design 4 x €450 for the website', '1,800.00 EUR', was: null),
    Line('Deadline 15 Jan, 2 x €100', '200.00 EUR', was: '100.00 EUR'),
  ],
  'groceries': [
    Line('Milk 2 x £1.15', '2.30 GBP', was: '1.15 GBP'),
    Line('• Bread 2 × £1.40', '2.80 GBP'),
    Line('☐ Apples 3 kg x €2.40', '7.20 EUR', was: '2.40 EUR'),
    Line('☑ Tomatoes 2 kg @ ₹40', '80.00 INR', was: '40.00 INR'),
    Line('• Eggs: 2 x \$3.20', '6.40 USD'),
    Line('Rice 5 kg × ₹62', '310.00 INR', was: '310 kg·INR'),
    Line('Oil 2 l x ₹180', '360.00 INR', was: '180.00 INR'),
    Line('Onions 2kg x ₹35', '70.00 INR', was: '35.00 INR'),
    Line('Cheese 0.5 kg × €18', '9.00 EUR', was: '9.0 kg·EUR'),
    Line('Chicken 1.2 kg at £7.50', '9.00 GBP', was: '7.50 GBP'),
    Line('Yogurt 6 x \$0.89', '5.34 USD', was: '0.89 USD'),
    Line('Water 24 bottles × \$0.50', '12.00 USD', was: null),
    Line('Avocados 4 @ \$1.25', '5.00 USD', was: '1.25 USD'),
    Line('Bananas 6 at ₹5', '30.00 INR', was: '5.00 INR'),
    Line('Groceries: 3 × ₹1,250', '3,750.00 INR'),
    Line('Fabric 3 m × €12', '36.00 EUR', was: '36 m·EUR'),
  ],
  'shared bills and the home': [
    Line('Pizza 3 x \$14', '42.00 USD', was: '14.00 USD'),
    Line('Drinks: 8 × €6.50', '52.00 EUR'),
    Line('Beers 6 x €4', '24.00 EUR', was: '4.00 EUR'),
    Line('2 coffees €3.50 each', '7.00 EUR', was: null),
    Line('Split dinner 6 people × €42', '252.00 EUR', was: null),
    Line('Cinema 4 tickets x £12', '48.00 GBP', was: '12.00 GBP'),
    Line('Concert 2 tickets @ \$85', '170.00 USD', was: '85.00 USD'),
    Line('Tickets: 3 at \$20 each', '60.00 USD', was: null),
    Line('Taxi 2 rides × ₹350', '700.00 INR', was: null),
    Line('Uber 3 trips x \$18.40', '55.20 USD', was: '18.40 USD'),
    Line('☐ Plumber 2 hours @ £65', '130.00 GBP', was: '65.00 GBP'),
    Line('☑ Paint 3 tins x £28', '84.00 GBP', was: '28.00 GBP'),
    Line('Babysitter 4 hours × ₹250', '1,000.00 INR', was: '1,000 h·INR'),
    Line('Weekly cleaner 4 weeks x £60', '240.00 GBP', was: '60.00 GBP'),
    Line('Electricity 320 kWh × ₹8', '2,560.00 INR', was: '2,560 kWh·INR'),
    Line('Mobile data 5 GB x ₹19', '95.00 INR', was: '19.00 INR'),
  ],
  'trips': [
    Line('Hotel 3 nights × ₹4,500', '13,500.00 INR', was: null),
    Line('Airbnb 5 nights x \$142', '710.00 USD', was: '142.00 USD'),
    Line('Parking 3 days @ €12', '36.00 EUR', was: '12.00 EUR'),
    Line('Car rental 4 days x €45', '180.00 EUR', was: '45.00 EUR'),
    Line('Flights 2 x £230', '460.00 GBP', was: '230.00 GBP'),
    Line('Flights 3 x ₹6,800', '20,400.00 INR', was: '6,800.00 INR'),
    Line('Train 2 tickets × €39.90', '79.80 EUR', was: null),
    Line('Visa 2 × \$160', '320.00 USD'),
    Line('Museum 3 x €17', '51.00 EUR', was: '17.00 EUR'),
    Line('Fuel 45 l × £1.52', '68.40 GBP', was: '68.40 L·GBP'),
    Line('Tolls 2 × ₹285', '570.00 INR'),
    Line('Taxi 12 km × ₹22', '264.00 INR', was: '264 km·INR'),
  ],
  'rent, and rupees in lakh': [
    Line(
      'Rent 12 months × ₹25,000',
      '300,000.00 INR',
      was: '300,000 month·INR',
    ),
    Line('Rent 11 months x ₹18,500', '203,500.00 INR', was: '18,500.00 INR'),
    Line('Rent 6 x £1,100', '6,600.00 GBP', was: '1,100.00 GBP'),
    Line('Rent: 3 months at €950', '2,850.00 EUR', was: '950.00 EUR'),
    Line('Deposit 2 months × \$1,800', '3,600.00 USD', was: '3,600 month·USD'),
    Line('Sublet 2 rooms at £700', '1,400.00 GBP', was: '700.00 GBP'),
    Line('Maintenance 12 × ₹2,500', '30,000.00 INR'),
    Line('Rent 12 x ₹1.2 lakh', '1,440,000.00 INR', was: '120,000.00 INR'),
    Line('Salary 12 × ₹1,20,000', '1,440,000.00 INR'),
    Line('Interior 2 rooms × ₹1.5 lakh', '300,000.00 INR', was: null),
    Line('Flats 2 × ₹45 lakh', '9,000,000.00 INR'),
  ],
};

/// Lines with a size, a time, a date, a name or a number in words beside a
/// price, or none: none of them is multiplied.
const notMultiplied = <Line>[
  Line('Frame 30 x 40 cm €25', '25.00 EUR'),
  Line('Monitor 1920 x 1080 \$199', '199.00 USD'),
  Line('Timber 2 x 4 \$12', '12.00 USD'),
  Line('Rug 160 x 230 cm €199', '199.00 EUR'),
  Line('Screen 2560 x 1440 \$329', '329.00 USD'),
  Line('Box 30x20x10 cm £4', '4.00 GBP'),
  Line('Plywood 8 x 4 ft £35', '35.00 GBP'),
  Line('Door 2.1 x 0.9 m €180', '180.00 EUR'),
  Line('Photo 6 x 4 print £3', '3.00 GBP'),
  Line('Paper A4 x 500 sheets \$6', '6.00 USD'),
  Line('Cable 2 m \$9', '9.00 USD'),
  Line('Hire a 4 x 4 \$80', null),
  Line('iPhone 16 x 2 \$799', '799.00 USD'),
  Line('Model 7 inverter 850 usd', '850.00 USD'),
  Line('Gym 3 x a week', null),
  Line('Gym 3 x a week €40', null),
  Line('3 x a day', null),
  Line('Take 2 x daily', null),
  Line('Chapter 3 x 2', null),
  Line('Lunch 12:30 @ \$15', null),
  Line('Meeting 2:30 x \$50', null),
  Line('Standup 9:15 at €40', null),
  Line('Order #4 at \$20', '20.00 USD'),
  Line('Seat #12 @ \$40', '40.00 USD'),
  Line('Meeting at 3', null),
  Line('Call at 10:30', null),
  Line('Dinner at 8 €40', '40.00 EUR'),
  Line('Lunch at Nopi €35', '35.00 EUR'),
  Line('Lunch with 4 at 1pm €60', null),
  Line('Table for 6 at 8pm', null),
  Line('Kids 2 at home', null),
  Line('Meet at 7 @ Joe\'s', null),
  Line('Flight at 6:45 £120', null),
  Line('Train at 9:15 €42', null),
  Line('Bus 42 at 8:15', null),
  Line('Flight BA 283 at 14:05 £320', null),
  Line('Platform 9 at 10:15', null),
  Line('Room 4 at €90', '90.00 EUR'),
  Line('Seat 12 @ \$40', '40.00 USD'),
  Line('Apt 4 at €1,200', '1,200.00 EUR'),
  Line('Unit 5 at €950', '950.00 EUR'),
  Line('Order 1042 @ \$35', '35.00 USD'),
  Line('Shirts €25 each', null),
  Line('Party on 12/25 \$200', null),
  Line('Due 3/4 €200', null),
  Line('Due 15 Jan €450', '450.00 EUR'),
  Line('Invoice #1042 €450', '450.00 EUR'),
  Line('Phone +44 20 7946 0958', null),
  Line('Call 555-1234', null),
  Line('Version 2.4.1', null),
  Line('App v1.41.0', null),
  Line('221B Baker Street', null),
  Line('Flat 4, 12 Rue de Rivoli', null),
];

/// Plain numbers either side of an x, with no price on the line: worked out
/// as they were, as `taxi 2 * 150` is.
const plainNumbers = <Line>[
  Line('4 x 4', '16'),
  Line('2 x 3', '6'),
  Line('4 x 450', '1,800'),
  Line('Coffee 2 x 3.50', '7.00'),
  Line('Coffee 2x3.50', null),
  Line('iPhone 16 x 2', '32'),
  Line('PIN 4 x 4', '16'),
  Line('Size 10 x 2', '20'),
];

/// Lines with a count, a sign and a price the note can't work out: no
/// answer, and the total leaves them out, marked.
const leftOut = <Line>[
  Line('Tiles 60 x 60 cm × €25', null, was: '1,500 cm·EUR'),
  Line('Hotel 2 rooms x 3 nights x €90', null, was: '90.00 EUR'),
  Line('Hours 12 @ €80/h', null, was: '80 EUR/h'),
];

/// Lines that build on the ones above them (KAP-1089): a line that starts
/// with an operator takes the place of the line it carries on, a
/// percentage after + or - is of the total so far, a tax, tip or discount
/// written as a percentage is added on top of it; a size is no sum, and a
/// price shared among people is each one's share.
const builds = <Note>[
  Note(
    '100\n+ 12\n+ 5',
    ['100', '112', '117', '117'],
    was: ['100', '112', '117', '100'],
  ),
  Note(
    '1400\n× 12',
    ['1,400', '16,800', '16,800'],
    was: ['1,400', '16,800', '1,400'],
  ),
  Note(
    '1400\n* 12',
    ['1,400', '16,800', '16,800'],
    was: ['1,400', '16,800', '1,400'],
  ),
  Note(
    'Rent: 1200\n÷ 4',
    ['1,200', '300', '300'],
    was: ['1,200', '300', '1,200'],
  ),
  Note(
    '100\n+ 50\n* 2',
    ['100', '150', '300', '300'],
    was: ['100', '150', '300', '100'],
  ),
  Note(
    'Design: €1800\n+ 20% VAT',
    ['1,800.00 EUR', '2,160.00 EUR', '2,160.00 EUR'],
    was: ['1,800.00 EUR', '2,160.00 EUR', '1,800.00 EUR'],
  ),
  Note(
    'Design: €1800\n+ 20%',
    ['1,800.00 EUR', '2,160.00 EUR', '2,160.00 EUR'],
    was: ['1,800.00 EUR', '2,160.00 EUR', '1,800.00 EUR'],
  ),
  Note(
    'Design: €1800\nHosting: €100\n+ 20% VAT',
    ['1,800.00 EUR', '100.00 EUR', '2,280.00 EUR', '2,280.00 EUR'],
    was: ['1,800.00 EUR', '100.00 EUR', '120.00 EUR', '1,900.00 EUR'],
  ),
  Note(
    'Design: €1800\nHosting: €100\n- 10% discount\n+ 20% VAT',
    [
      '1,800.00 EUR',
      '100.00 EUR',
      '1,710.00 EUR',
      '2,052.00 EUR',
      '2,052.00 EUR',
    ],
    was: ['1,800.00 EUR', '100.00 EUR', null, '0.1', '1,900.00 EUR'],
  ),
  Note(
    'Design: €1800\nHosting: €100\n− 10% discount\n+ 20% VAT',
    [
      '1,800.00 EUR',
      '100.00 EUR',
      '1,710.00 EUR',
      '2,052.00 EUR',
      '2,052.00 EUR',
    ],
    was: ['1,800.00 EUR', '100.00 EUR', null, '0.1', '1,900.00 EUR'],
  ),
  Note(
    'Logo: 3 hours x \$80\nDesign: 4 x \$100\n+ 20% VAT',
    ['240.00 USD', '400.00 USD', '768.00 USD', '768.00 USD'],
    was: ['240.00 USD', '400.00 USD', '480.00 USD', '640.00 USD'],
  ),
  Note(
    'Design: €1800\n+ €200 rush fee',
    ['1,800.00 EUR', '2,000.00 EUR', '2,000.00 EUR'],
    was: ['1,800.00 EUR', '2,000.00 EUR', '1,800.00 EUR'],
  ),
  Note(
    'Design: €1800\nVAT 20%',
    ['1,800.00 EUR', '360.00 EUR', '2,160.00 EUR'],
    was: ['1,800.00 EUR', null, '1,800.00 EUR'],
  ),
  Note(
    'Design: €1800\n20% VAT',
    ['1,800.00 EUR', '360.00 EUR', '2,160.00 EUR'],
    was: ['1,800.00 EUR', null, '1,800.00 EUR'],
  ),
  Note(
    'Design: €1800\nHosting: €100\nDiscount 10%\nVAT 20%',
    ['1,800.00 EUR', '100.00 EUR', '-190.00 EUR', '342.00 EUR', '2,052.00 EUR'],
    was: ['1,800.00 EUR', '100.00 EUR', null, null, '1,900.00 EUR'],
  ),
  Note(
    'Dinner €120\nTip 15%',
    ['120.00 EUR', '18.00 EUR', '138.00 EUR'],
    was: ['120.00 EUR', null, '120.00 EUR'],
  ),
  Note(
    'Dinner €120\nService charge 12.5%',
    ['120.00 EUR', '15.00 EUR', '135.00 EUR'],
    was: ['120.00 EUR', null, '120.00 EUR'],
  ),
  Note(
    'Dinner €120\nSales tax 8%',
    ['120.00 EUR', '9.60 EUR', '129.60 EUR'],
    was: ['120.00 EUR', null, '120.00 EUR'],
  ),
  Note(
    'Laptop ₹80,000\nGST 18%',
    ['80,000.00 INR', '14,400.00 INR', '94,400.00 INR'],
    was: ['80,000.00 INR', null, '80,000.00 INR'],
  ),
  Note(
    'Groceries £60\ntax 5%',
    ['60.00 GBP', '3.00 GBP', '63.00 GBP'],
    was: ['60.00 GBP', null, '60.00 GBP'],
  ),
  Note(
    '• Dinner €120\n• Tip 10%',
    ['120.00 EUR', '12.00 EUR', '132.00 EUR'],
    was: ['120.00 EUR', null, '120.00 EUR'],
  ),
  Note('Design: €1800\nVAT 20% incl.', ['1,800.00 EUR', null, '1,800.00 EUR']),
  Note('Design: €1800\nincl. 20% VAT', ['1,800.00 EUR', null, '1,800.00 EUR']),
  Note('Design: €1800\nVAT 20% included', [
    '1,800.00 EUR',
    null,
    '1,800.00 EUR',
  ]),
  Note('Design: €1800\nincluding 20% VAT', [
    '1,800.00 EUR',
    null,
    '1,800.00 EUR',
  ]),
  Note('Design: €1800\nVAT: 20%', ['1,800.00 EUR', null, '1,800.00 EUR']),
  Note('VAT 20%', [null, null]),
  Note('20% VAT', [null, null]),
  Note('20% vat in 120', ['20', '20']),
  Note('Bed 140 x 200', [null, null], was: ['28,000', '28,000']),
  Note(
    'Bed 140 x 200\nLamp €30',
    [null, '30.00 EUR', '30.00 EUR'],
    was: ['28,000', '30.00 EUR', '28,030.00 EUR'],
  ),
  Note('Monitor 1920 x 1080', [null, null], was: ['2,073,600', '2,073,600']),
  Note('Rug 160 x 230 cm', [null, null], was: ['230 cm', '230 cm']),
  Note('Rent \$1200/3 people', ['400.00 USD', '400.00 USD'], was: [null, null]),
  Note('Dinner €186 / 4 people', ['46.50 EUR', '46.50 EUR'], was: [null, null]),
  Note('Rent \$1200/3 months', ['400 USD/month', '400 USD/month']),
  Note(
    'lunch \$12\n-5\n+ 12',
    ['12.00 USD', '-5', '7', '19.00 USD'],
    was: ['12.00 USD', '-5', '7', '7.00 USD'],
  ),
  Note(
    'lunch \$12\nrent 1200\n+ 12',
    ['12.00 USD', '1,200', '1,212', '1,224.00 USD'],
    was: ['12.00 USD', '1,200', '1,212', '1,212.00 USD'],
  ),
  Note('100\n-5', ['100', '-5', '95']),
  Note('100\n- 5', ['100', '-5', '95']),
  Note('- 1 x 100A isolator\n- 3 x 100A fuses', [null, null, null]),
  Note(
    '₹1000\n+ 9% CGST\n+ 9% SGST',
    ['1,000.00 INR', '1,090.00 INR', '1,180.00 INR', '1,180.00 INR'],
    was: ['1,000.00 INR', '1,090.00 INR', '1,188.10 INR', '1,000.00 INR'],
  ),
  Note(
    '₹1000\nCGST 9%\nSGST 9%',
    ['1,000.00 INR', '90.00 INR', '90.00 INR', '1,180.00 INR'],
    was: ['1,000.00 INR', null, null, '1,000.00 INR'],
  ),
  Note(
    '₹1000\n+ 9%\n+ 9%',
    ['1,000.00 INR', '1,090.00 INR', '1,188.10 INR', '1,188.10 INR'],
    was: ['1,000.00 INR', '1,090.00 INR', '1,188.10 INR', '1,000.00 INR'],
  ),
  Note(
    'Design: €1800\nVAT 20%\nVAT 20%',
    ['1,800.00 EUR', '360.00 EUR', null, '2,160.00 EUR'],
    was: ['1,800.00 EUR', null, null, '1,800.00 EUR'],
  ),
  Note(
    '€100\nVAT 20%\nTotal\n€50\nVAT 20%\nTotal',
    [
      '100.00 EUR',
      '20.00 EUR',
      '120.00 EUR',
      '50.00 EUR',
      '10.00 EUR',
      '180.00 EUR',
      '180.00 EUR',
    ],
    was: [
      '100.00 EUR',
      null,
      '100.00 EUR',
      '50.00 EUR',
      null,
      '150.00 EUR',
      '150.00 EUR',
    ],
  ),
  Note(
    '€100\nVAT 20%\n€50\nVAT 5%',
    ['100.00 EUR', '20.00 EUR', '50.00 EUR', '2.50 EUR', '172.50 EUR'],
    was: ['100.00 EUR', null, '50.00 EUR', null, '150.00 EUR'],
  ),
  Note(
    '€100\n€50\nSubtotal\nVAT 20%',
    ['100.00 EUR', '50.00 EUR', null, '30.00 EUR', '180.00 EUR'],
    was: ['100.00 EUR', '50.00 EUR', null, null, '150.00 EUR'],
  ),
  Note(
    '€100\n+ 20% VAT\n€50\n+ 20% VAT',
    ['100.00 EUR', '120.00 EUR', '50.00 EUR', '180.00 EUR', '180.00 EUR'],
    was: ['100.00 EUR', '120.00 EUR', '50.00 EUR', '60.00 EUR', '150.00 EUR'],
  ),
  Note(
    '€100\n+ 20% VAT\n+ 20% VAT',
    ['100.00 EUR', '120.00 EUR', null, '120.00 EUR'],
    was: ['100.00 EUR', '120.00 EUR', '144.00 EUR', '100.00 EUR'],
  ),
  Note(
    'Design: €1800\nDiscount 10%\nVAT 20%',
    ['1,800.00 EUR', '-180.00 EUR', '324.00 EUR', '1,944.00 EUR'],
    was: ['1,800.00 EUR', null, null, '1,800.00 EUR'],
  ),
  Note(
    'Dinner €100\nService charge 10%\nVAT 20%',
    ['100.00 EUR', '10.00 EUR', '22.00 EUR', '132.00 EUR'],
    was: ['100.00 EUR', null, null, '100.00 EUR'],
  ),
  Note(
    'Dinner €100\nVAT 20%\nTip 10%',
    ['100.00 EUR', '20.00 EUR', '12.00 EUR', '132.00 EUR'],
    was: ['100.00 EUR', null, null, '100.00 EUR'],
  ),
  Note(
    'Dinner €100\nTip 15%\nTip 15%',
    ['100.00 EUR', '15.00 EUR', '17.25 EUR', '132.25 EUR'],
    was: ['100.00 EUR', null, null, '100.00 EUR'],
  ),
  Note(
    'Laptop \$1000\n+ 5% GST\n+ 7% PST',
    ['1,000.00 USD', '1,050.00 USD', '1,120.00 USD', '1,120.00 USD'],
    was: ['1,000.00 USD', '1,050.00 USD', '1,123.50 USD', '1,000.00 USD'],
  ),
  Note(
    'Laptop \$1000\nHST 13%',
    ['1,000.00 USD', '130.00 USD', '1,130.00 USD'],
    was: ['1,000.00 USD', null, '1,000.00 USD'],
  ),
  Note('100\n+ 9% GST', ['100', '109', '109'], was: ['100', '109', '100']),
  Note('Boxes 12 x 24', ['288', '288']),
  Note('Tiles 12 x 12', ['144', '144']),
  Note('Seats 12 x 30 rows', [null, null]),
  Note('Bed area = 140 x 200', ['28,000', '28,000']),
  Note('Kitchen floor = 12 x 15', ['180', '180']),
];

/// A tax, a service charge or a tip worked out as a percentage of amounts
/// above it is a new amount, and the total takes it in, with a colon or
/// without; a discount worked out so takes off (KAP-1102). Any other name
/// is part of what it is a percentage of, as before. The same tax never
/// counts an amount twice, and no tax counts another. `was` is 1.42.0.
const charges = <Note>[
  Note(
    'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\nTax: 10% of Subtotal',
    ['1,200', '300', '1,500', '150', '1,650'],
    was: ['1,200', '300', '1,500', '150', '1,500'],
  ),
  Note(
    'Rent 1200\nFood 300\nSubtotal: Rent + Food\nTax 10% of Subtotal',
    ['1,200', '300', '1,500', '150', '1,650'],
    was: ['1,200', '300', null, null, '1,500'],
  ),
  Note(
    'Rent 1200\nFood 300\nSubtotal Rent + Food\nTax 10% of Subtotal',
    ['1,200', '300', '1,500', '150', '1,650'],
  ),
  Note(
    'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\nTax 10% of Subtotal',
    ['1,200', '300', '1,500', '150', '1,650'],
    was: ['1,200', '300', '1,500', '150', '1,500'],
  ),
  Note(
    'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\nTax: Subtotal * 10%',
    ['1,200', '300', '1,500', '150', '1,650'],
    was: ['1,200', '300', '1,500', '150', '1,500'],
  ),
  Note(
    'Rent: 1200\nFood: 300\nTax: 10% of (Rent + Food)',
    ['1,200', '300', '150', '1,650'],
    was: ['1,200', '300', '150', '1,500'],
  ),
  Note(
    'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\nSales tax: 10% of Subtotal',
    ['1,200', '300', '1,500', '150', '1,650'],
    was: ['1,200', '300', '1,500', '150', '1,500'],
  ),
  Note(
    'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\nTip: 15% of Subtotal',
    ['1,200', '300', '1,500', '225', '1,725'],
    was: ['1,200', '300', '1,500', '225', '1,500'],
  ),
  Note(
    'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\n'
    'Service charge: 10% of Subtotal',
    ['1,200', '300', '1,500', '150', '1,650'],
    was: ['1,200', '300', '1,500', '150', '1,500'],
  ),
  Note(
    'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\nDiscount: 10% of Subtotal',
    ['1,200', '300', '1,500', '150', '1,350'],
    was: ['1,200', '300', '1,500', '150', '1,500'],
  ),
  Note(
    'Rent: €1200\nFood: €300\nSubtotal: Rent + Food\n'
    'Discount: 10% of Subtotal',
    [
      '1,200.00 EUR',
      '300.00 EUR',
      '1,500.00 EUR',
      '150.00 EUR',
      '1,350.00 EUR',
    ],
    was: [
      '1,200.00 EUR',
      '300.00 EUR',
      '1,500.00 EUR',
      '150.00 EUR',
      '1,650.00 EUR',
    ],
  ),
  Note(
    'Bill \$80\nTip 15% of Bill',
    ['80.00 USD', '12.00 USD', '92.00 USD'],
    was: ['80.00 USD', null, '80.00 USD'],
  ),
  Note(
    'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\nTax: 10% of Subtotal\n'
    'Total: Subtotal + Tax',
    [null, null, '1,500', '150', '1,650', '1,650'],
  ),
  Note(
    'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\n'
    'Discount: 10% of Subtotal\nTotal: Subtotal - Discount',
    [null, null, '1,500', '150', '1,350', '1,350'],
  ),
  Note(
    'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\nTax: 10% of Subtotal\n'
    'Tax: 10% of Subtotal',
    ['1,200', '300', '1,500', '150', '150', '1,650'],
    was: ['1,200', '300', '1,500', '150', '150', '1,500'],
  ),
  Note(
    'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\nTax: 10% of Subtotal\n'
    'Tax: 10% of Rent',
    ['1,200', '300', '1,500', '150', '120', '1,650'],
    was: ['1,200', '300', '1,500', '150', '120', '1,500'],
  ),
  Note(
    'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\nTax: 10% of Subtotal\n'
    'VAT: 20% of Tax',
    ['1,200', '300', '1,500', '150', '30', '1,650'],
    was: ['1,200', '300', '1,500', '150', '30', '1,500'],
  ),
  Note(
    'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\nTax: 10% of Subtotal\n'
    'VAT 20%',
    ['1,200', '300', '1,500', '150', null, '1,650'],
    was: ['1,200', '300', '1,500', '150', null, '1,500'],
  ),
  Note(
    'Rent: €1200\nFood: €300\nSubtotal: Rent + Food\nTax: 10% of Subtotal\n'
    'VAT 20%',
    [
      '1,200.00 EUR',
      '300.00 EUR',
      '1,500.00 EUR',
      '150.00 EUR',
      '300.00 EUR',
      '1,950.00 EUR',
    ],
    was: [
      '1,200.00 EUR',
      '300.00 EUR',
      '1,500.00 EUR',
      '150.00 EUR',
      '330.00 EUR',
      '1,980.00 EUR',
    ],
  ),
  Note('Rent: 1200\nFood: 300\nSubtotal: Rent + Food\nVAT: 20%', [
    '1,200',
    '300',
    '1,500',
    null,
    '1,500',
  ]),
  Note('Income: 5000\nSavings: 10% of Income', ['5,000', '500', '5,000']),
  Note(
    'Bill: 80\nTip: 15% of Bill\nTip: 15% of Bill',
    ['80', '12', '12', '92'],
    was: ['80', '12', '12', '80'],
  ),
  Note(
    'Bill 80\nTip 15% of Bill\nTip 15% of Bill',
    ['80', '12', '12', '92'],
    was: ['80', null, null, '80'],
  ),
  Note(
    'Bill: 80\nService charge: 10% of Bill\nService charge: 10% of Bill',
    ['80', '8', '8', '88'],
    was: ['80', '8', '8', '80'],
  ),
  Note(
    'Bill: 80\nDiscount: 10% of Bill\nDiscount: 10% of Bill',
    ['80', '8', '8', '72'],
    was: ['80', '8', '8', '80'],
  ),
  Note(
    'Rent 1200\nFood 300\nSubtotal: Rent + Food\nSavings 10% of Subtotal',
    ['1,200', '300', '1,500', '150', '1,500'],
    was: ['1,200', '300', null, null, '1,500'],
  ),
];

/// A line without a colon that shows an amount gives its name to the lines
/// below, as one with a colon does (KAP-1102): a line uses it when all it
/// works out is names and numbers the note knows. A sentence stays a
/// sentence, and a line that shows no amount gives no name. `was` is
/// 1.42.0.
const plainNames = <Note>[
  Note(
    'Rent 1200\nFood 300\nRent + Food',
    ['1,200', '300', '1,500', '1,500'],
    was: ['1,200', '300', null, '1,500'],
  ),
  Note(
    'Rent 1200\nFood 300\nSubtotal = Rent + Food',
    ['1,200', '300', '1,500', '1,500'],
    was: ['1,200', '300', null, '1,500'],
  ),
  Note(
    'Rent \$1200\nFood \$300\nRent + Food',
    ['1,200.00 USD', '300.00 USD', '1,500.00 USD', '1,500.00 USD'],
    was: ['1,200.00 USD', '300.00 USD', null, '1,500.00 USD'],
  ),
  Note(
    'Apples 3\nPears 4\n(Apples + Pears) / 2',
    ['3', '4', '3.5', '7'],
    was: ['3', '4', null, '7'],
  ),
  Note(
    'Run 5 km\nRun + 2',
    ['5 km', '7 km', '5 km'],
    was: ['5 km', null, '5 km'],
  ),
  Note(
    'Income 5000\nSavings 10% of Income',
    ['5,000', '500', '5,000'],
    was: ['5,000', null, '5,000'],
  ),
  Note(
    'Rent 1200\nRent: 1000\nRent + 1',
    ['1,200', '1,000', '1,001', '2,200'],
    was: ['1,200', '1,000', '1,001', '2,200'],
  ),
  Note(
    'Rent: 1000\nRent 1200\nRent + 1',
    ['1,000', '1,200', '1,001', '2,200'],
    was: ['1,000', '1,200', '1,001', '2,200'],
  ),
  Note(
    'Rent 1200\nRent 1300\nRent + 1',
    ['1,200', '1,300', '1,301', '2,500'],
    was: ['1,200', '1,300', null, '2,500'],
  ),
  Note('Rent 1200\nFood 300\nPay the Rent + Food', [
    '1,200',
    '300',
    null,
    '1,500',
  ]),
  Note('Rent 1200\nFood 300\nbought Rent and Food', [
    '1,200',
    '300',
    null,
    '1,500',
  ]),
  Note('Rent 1200\nFood 300\nRent + Food is too much', [
    '1,200',
    '300',
    null,
    '1,500',
  ]),
  Note('Rent 1200\nFood 300\nRent - paid', ['1,200', '300', null, '1,500']),
  Note('Rent 1200\nPay rent', ['1,200', null, '1,200']),
  Note('Food 300\nRent 1200\nFood and rent', ['300', '1,200', null, '1,500']),
  Note('Food 300\nFoodstuff + 1', ['300', null, '300']),
  Note('Food 300\nFood court + 1', ['300', null, '300']),
  Note('Car insurance 300\ninsurance + 1\nCar + 1', ['300', null, null, '300']),
  Note('Day 1\nDay 2\nDay 1 + Day 2', [null, null, null, null]),
  Note('Room 4\nRoom + 1', [null, null, null]),
  Note('Meeting 12 Jan\nMeeting + 1', [null, null, null]),
  Note('Call 98450 12345\nCall + 1', [null, null, null]),
  Note('Bed 140 x 200\nBed + 1', [null, null, null]),
  Note('Step 1\nStep 2\nStep 1 - Step 2', [null, null, null, null]),
  Note('Q1 100\nQ2 200\nQ1 + Q2', [null, null, null, null]),
  Note('Version 2\nVersion + 1', [null, null, null]),
  Note('☐ Milk 2\n☐ Eggs 12\nMilk + Eggs', [null, null, null, null]),
];

late CalcEngine engine;

/// [typed] with `Total` under it: what shows beside each of its lines, by
/// line, and the total line's own answer last.
List<String?> withTotal(String typed) {
  final lines = typed.split('\n');
  final results = engine
      .evaluateDocumentWithSummary([...lines, 'Total'].join('\n'))
      .results;
  return [
    for (var i = 0; i <= lines.length; i++)
      if (results[i] case final result? when result.shows)
        result.text
      else
        null,
  ];
}

DocumentEvaluation note(String body) =>
    engine.evaluateDocumentWithSummary(body);

void main() {
  setUp(() => engine = CalcEngine(ratesPerUsd: _rates));

  group('a count times a price is money, beside the line and in the total', () {
    for (final MapEntry(key: kind, value: lines) in priced.entries) {
      test(kind, () {
        for (final line in lines) {
          expect(withTotal(line.typed), [
            line.right,
            line.right,
          ], reason: line.typed);
        }
      });
    }

    test('there are at least 100 of them', () {
      expect(priced.values.expand((lines) => lines).length, greaterThan(100));
    });

    test('a quote with a rate and a fixed price adds up', () {
      expect(withTotal('Website: 5 days × €450\nHosting: €100'), [
        '2,250.00 EUR',
        '100.00 EUR',
        '2,350.00 EUR',
      ]);
      expect(withTotal('Logo: 3 hours x \$80\nDesign: 4 x \$100'), [
        '240.00 USD',
        '400.00 USD',
        '640.00 USD',
      ]);
      expect(
        note('Website: 5 days × €450\nHosting: €100').totalText,
        '2,350.00 EUR',
      );
      expect(
        note('Logo: 3 hours x \$80\nDesign: 4 x \$100').totalText,
        '640.00 USD',
      );
      expect(
        note('Logo: 3 hours x \$80\nDesign: 4 x \$100').totalLeavesOut,
        isFalse,
      );
    });

    test('a list of them adds up, bullets and all', () {
      expect(
        withTotal(
          '• Hotel 9 nights x €128\n• Flights 2 x €95\n• Museum 2 × €17',
        ),
        ['1,152.00 EUR', '190.00 EUR', '34.00 EUR', '1,376.00 EUR'],
      );
      expect(
        note(
          'Design 4 X €450\nPhotos 40 @ €3.50\n3 tickets €20 each',
        ).totalText,
        '2,000.00 EUR',
      );
    });

    test('a name keeps the price of what it counts', () {
      expect(withTotal('hotel = 9 nights at €128\nhotel + €100'), [
        '1,152.00 EUR',
        '1,252.00 EUR',
        '1,252.00 EUR',
      ]);
    });

    test('rupees show in lakh and crore where the region writes them so', () {
      final indian = CalcEngine(
        ratesPerUsd: _rates,
        grouping: DigitGrouping.indian,
      );
      String? shown(String typed) =>
          indian.evaluateDocument('$typed\nTotal')[0]?.text;
      expect(shown('Rent 12 months × ₹25,000'), '3,00,000.00 INR');
      expect(shown('Rent 12 x ₹1.2 lakh'), '14,40,000.00 INR');
      expect(shown('Interior 2 rooms × ₹1.5 lakh'), '3,00,000.00 INR');
    });

    test('a keystroke that changes the count changes the amount', () {
      expect(withTotal('Design 4 x €450'), ['1,800.00 EUR', '1,800.00 EUR']);
      expect(withTotal('Design 5 x €450'), ['2,250.00 EUR', '2,250.00 EUR']);
      expect(withTotal('Design 5 x €45'), ['225.00 EUR', '225.00 EUR']);
      expect(withTotal('Design 5 hours at €45'), ['225.00 EUR', '225.00 EUR']);
    });
  });

  group('a quantity times money is money', () {
    test('whatever the quantity counts', () {
      for (final (typed, right) in const [
        ('5 days × €450', '2,250.00 EUR'),
        ('€450 x 4 days', '1,800.00 EUR'),
        ('3 h * \$80', '240.00 USD'),
        ('1.5 kg * ₹60', '90.00 INR'),
        ('32 l × €1.68', '53.76 EUR'),
        ('240 km × €0.30', '72.00 EUR'),
        ('200 GB × \$0.02', '4.00 USD'),
        ('3 months × \$1,500', '4,500.00 USD'),
        ('2 weeks × €900', '1,800.00 EUR'),
        ('3 m × €12', '36.00 EUR'),
      ]) {
        expect(withTotal(typed), [right, right], reason: typed);
      }
    });

    test('a price per something stays right', () {
      expect(withTotal('\$80/hour × 3 hours').first, '240.00 USD');
      expect(withTotal('1.5 kg × ₹60/kg').first, '90.00 INR');
      expect(withTotal('3 hours × \$80/hour').first, '240.00 USD');
      expect(withTotal('\$80/h x 12 h').first, '960.00 USD');
    });

    test('adds, converts and is named as money', () {
      expect(withTotal('5 days × €450 + €100').first, '2,350.00 EUR');
      expect(withTotal('5 days × €450 in usd').first, '4,500.00 USD');
      expect(withTotal('fee = 3 h * \$80\nfee / 2'), [
        '240.00 USD',
        '120.00 USD',
        '120.00 USD',
      ]);
    });

    test('no answer is a unit times money', () {
      final answers = [
        for (final line in priced.values.expand((lines) => lines)) ?line.right,
      ];
      expect(answers, isNot(contains(contains('·'))));
    });
  });

  group('sizes, times, names and words are not multiplied', () {
    test('a price beside them is the price', () {
      for (final line in notMultiplied) {
        expect(line.was, Line.same, reason: '${line.typed} is as it was');
        expect(withTotal(line.typed), [
          line.right,
          line.right,
        ], reason: line.typed);
      }
    });

    test('there are at least 40 of them', () {
      expect(notMultiplied.length, greaterThanOrEqualTo(40));
    });

    test('plain numbers either side of x, with no price, are worked out as '
        'before', () {
      for (final line in plainNumbers) {
        expect(line.was, Line.same, reason: '${line.typed} is as it was');
        expect(withTotal(line.typed).first, line.right, reason: line.typed);
      }
    });

    test('x stays a name the note gave a value', () {
      expect(
        withTotal('x = 3\nDesign 4 x €450'),
        isNot(contains('1,800.00 EUR')),
      );
      expect(note('x = 3\n4 x 2').results[1]?.text, isNull);
    });
  });

  group('a line with a count and a price it cannot read', () {
    test('shows no answer, and the total leaves it out, marked', () {
      for (final line in leftOut) {
        final read = note('${line.typed}\nDesign: €100\nTotal');
        expect(read.results[0], isNull, reason: line.typed);
        expect(read.results[2]?.text, '100.00 EUR', reason: line.typed);
        expect(read.results[2]?.count?.mark, isTrue, reason: line.typed);
        final footer = note('${line.typed}\nDesign: €100');
        expect(footer.totalText, '100.00 EUR', reason: line.typed);
        expect(footer.totalLeavesOut, isTrue, reason: line.typed);
        expect(
          footer.totalDetail,
          contains(
            "Not in the total: line 1 (it can't tell how many times to "
            'count the price)',
          ),
          reason: line.typed,
        );
      }
    });

    test('rather than count its price alone, as it did', () {
      for (final line in leftOut) {
        expect(line.right, isNull, reason: line.typed);
        expect(line.was, isNot(Line.same), reason: line.typed);
      }
    });

    test('marks a total line read below it, not one above', () {
      final read = note('Design: €100\nTotal\nTiles 60 x 60 cm × €25\nTotal');
      expect(read.results[1]?.count?.mark, isFalse);
      expect(read.results[3]?.count?.mark, isTrue);
    });
  });

  group('a line that builds on the ones above it', () {
    test('counts in the total in the place of what it builds on', () {
      for (final note in builds) {
        expect(withTotal(note.typed), note.right, reason: note.typed);
      }
    });

    test('and the footer agrees with a Total typed there', () {
      for (final (typed, total) in const [
        ('100\n+ 12\n+ 5', '117'),
        ('1400\n× 12', '16,800'),
        ('Design: €1800\n+ 20% VAT', '2,160.00 EUR'),
        ('Design: €1800\nHosting: €100\n+ 20% VAT', '2,280.00 EUR'),
        (
          'Design: €1800\nHosting: €100\n- 10% discount\n+ 20% VAT',
          '2,052.00 EUR',
        ),
        ('Design: €1800\nVAT 20%', '2,160.00 EUR'),
        ('Dinner €120\nTip 15%', '138.00 EUR'),
        ('Bed 140 x 200\nLamp €30', '30.00 EUR'),
        ('₹1000\n+ 9% CGST\n+ 9% SGST', '1,180.00 INR'),
        ('₹1000\nCGST 9%\nSGST 9%', '1,180.00 INR'),
        ('€100\nVAT 20%\n€50\nVAT 20%', '180.00 EUR'),
        ('€100\n+ 20% VAT\n€50\n+ 20% VAT', '180.00 EUR'),
        ('€100\n+ 20% VAT\n+ 20% VAT', '120.00 EUR'),
        ('Rent \$1200/3 people', '400.00 USD'),
      ]) {
        expect(note(typed).totalText, total, reason: typed);
      }
    });

    test('reads a tax again when another tax takes what it took', () {
      expect(withTotal('€100\nVAT 20%\n€50\nVAT 20%')[3], '10.00 EUR');
      expect(withTotal('€100\nTax 20%\n€50\nVAT 20%')[3], '30.00 EUR');
      expect(withTotal('€100\nVAT 20%\n€50\nVAT 20%')[3], '10.00 EUR');
    });

    test('says on the line it carries on where it went', () {
      final read = note('Design: €1800\nHosting: €100\n+ 20% VAT');
      expect(
        read.results[0]?.count?.text,
        'Not in the total: used as a base by line 3',
      );
      expect(
        read.results[1]?.count?.text,
        'Not in the total: used as a base by line 3',
      );
      expect(read.results[2]?.count, isNull);
    });

    test('works out a size given a name, with = or a colon', () {
      expect(withTotal('Kitchen floor = 12 x 15'), ['180', '180']);
      expect(withTotal('Bed area = 140 x 200'), ['28,000', '28,000']);
      expect(withTotal('Bed: 140 x 200'), ['28,000', '28,000']);
      expect(withTotal('kitchen = 12 x 15'), ['180', '180']);
    });

    test('leaves an item of a list written with dashes as it was', () {
      expect(withTotal('Design: €1800\n- 1 x 100A isolator'), [
        '1,800.00 EUR',
        null,
        '1,800.00 EUR',
      ]);
    });
  });

  group('the word read as times', () {
    String? coloured(String line, String word) {
      final at = line.indexOf(word);
      final spans = Highlighter(engine.registry).spans(line);
      for (final span in spans) {
        if (span.start == at && span.end == at + word.length) {
          return span.kind.name;
        }
      }
      return null;
    }

    test('is coloured as the calculator\'s words are', () {
      expect(coloured('Design 4 x €450', ' x ')?.toString(), isNull);
      expect(coloured('Design 4 x €450', 'x'), 'keyword');
      expect(coloured('Design 4 X €450', 'X'), 'keyword');
      expect(coloured('Design: 4 x €450', 'x'), 'keyword');
      expect(coloured('Website 5 days at €450', 'at'), 'keyword');
      expect(coloured('Photos 40 @ \$3.50', '@'), 'keyword');
      expect(coloured('3 tickets \$20 each', 'each'), 'keyword');
      expect(coloured('Hotel €128 x 9 nights', 'x'), 'keyword');
    });

    test('keeps the colour of a sign where it is one', () {
      expect(coloured('Hotel 9 nights × €128', '×'), 'operator');
      expect(coloured('Design 4 * €450', '*'), 'operator');
    });

    test('is not coloured where nothing is multiplied', () {
      expect(coloured('Dinner at 8 €40', 'at'), isNull);
      expect(coloured('Lunch at Nopi €35', 'at'), isNull);
      expect(coloured('Room 4 at €90', 'at'), isNull);
      expect(coloured('Frame 30 x 40 cm €25', 'x'), isNull);
      expect(coloured('Gym 3 x a week', 'x'), isNull);
      expect(coloured('Shirts €25 each', 'each'), isNull);
    });

    test('says what it does when pointed at', () {
      for (final word in ['x', 'at', '@', 'each']) {
        expect(calcKeywordHelp[word], startsWith('Multiplies'), reason: word);
      }
    });
  });

  group('a tax, a service charge or a tip on amounts above it', () {
    test('counts in the total, and a discount takes off', () {
      for (final note in charges) {
        expect(withTotal(note.typed), note.right, reason: note.typed);
      }
    });

    test('says why a charge it leaves out adds nothing', () {
      const above =
          'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\n'
          'Tax: 10% of Subtotal\n';
      expect(
        note('${above}VAT: 20% of Tax').results[4]?.count?.text,
        "Not added: tax isn't added on tax",
      );
      expect(
        note('${above}Tax: 10% of Rent').results[4]?.count?.text,
        'Not added again: this amount is taxed above',
      );
      for (final (typed, why) in const [
        (
          'Bill: 80\nTip: 15% of Bill\nTip: 15% of Bill',
          'Not added again: the same tip is above',
        ),
        (
          'Bill 80\nTip 15% of Bill\nTip 15% of Bill',
          'Not added again: the same tip is above',
        ),
        (
          'Bill: 80\nService charge: 10% of Bill\nService charge: 10% of Bill',
          'Not added again: the same service charge is above',
        ),
        (
          'Bill: 80\nDiscount: 10% of Bill\nDiscount: 10% of Bill',
          'Not taken off again: the same discount is above',
        ),
      ]) {
        expect(
          note('$typed\nTotal').results[2]?.count?.text,
          why,
          reason: typed,
        );
      }
    });

    test('and the footer agrees with a Total typed there', () {
      for (final (typed, total) in const [
        (
          'Rent: €1200\nFood: €300\nSubtotal: Rent + Food\nTax: 10% of Subtotal',
          '1,650.00 EUR',
        ),
        (
          'Rent: €1200\nFood: €300\nSubtotal: Rent + Food\n'
              'Discount: 10% of Subtotal\nTotal: Subtotal - Discount',
          '1,350.00 EUR',
        ),
        (
          'Rent: €1200\nFood: €300\nSubtotal: Rent + Food\n'
              'Discount: 10% of Subtotal',
          '1,350.00 EUR',
        ),
        ('Bill \$80\nTip 15% of Bill', '92.00 USD'),
        (
          'Rent: 1200\nFood: 300\nSubtotal: Rent + Food\nTax: 10% of Subtotal',
          null,
        ),
      ]) {
        expect(note(typed).totalText, total, reason: typed);
      }
    });
  });

  group('a name without a colon', () {
    test('is used below as a name with a colon is', () {
      for (final note in plainNames) {
        expect(withTotal(note.typed), note.right, reason: note.typed);
      }
    });
  });
}
