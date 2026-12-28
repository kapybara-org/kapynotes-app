// Writes lib/data/starting_rates.dart, the exchange rates a new install starts
// with until it has fetched its own. Run it when a release is cut:
//
//   dart tool/update_starting_rates.dart

import 'dart:convert';
import 'dart:io';

import 'package:kapy_notes/calc/lexer.dart';

/// The service the app asks first.
final _endpoint = Uri.parse('https://api.frankfurter.dev/v2/rates?base=USD');

Future<void> main() async {
  final client = HttpClient();
  final String body;
  try {
    final response = await (await client.getUrl(_endpoint)).close();
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}', uri: _endpoint);
    }
    body = await response.transform(utf8.decoder).join();
  } finally {
    client.close();
  }

  final rates = <String, num>{'USD': 1};
  var date = '';
  for (final row in jsonDecode(body) as List) {
    final {'base': base, 'quote': String code, 'rate': num rate} = row as Map;
    // Money only: the service also lists coins such as LINK and DOT, which
    // are words in a note and whose prices are soon far out.
    if (base != 'USD' || !isoCurrencyCodes.contains(code) || rate <= 0) {
      continue;
    }
    rates[code] = rate;
    final day = row['date'] as String;
    if (day.compareTo(date) > 0) date = day;
  }
  final missing = currencySymbolCodes.values.toSet().difference(
    rates.keys.toSet(),
  );
  if (missing.isNotEmpty) {
    throw StateError('The answer has no rate for ${missing.join(', ')}');
  }

  final file = File.fromUri(
    Platform.script.resolve('../lib/data/starting_rates.dart'),
  );
  final codes = rates.keys.toList()..sort();
  file.writeAsStringSync('''
// Written by tool/update_starting_rates.dart. Don't edit by hand.

/// The day the service gave the rates below.
const String startingRatesDate = '$date';

/// Units of each currency per 1 USD, from $_endpoint
const Map<String, double> startingRatesPerUsd = {
${codes.map((code) => "  '$code': ${rates[code]},").join('\n')}
};
''');
  stdout.writeln('Wrote ${codes.length} rates of $date to ${file.path}');
}
