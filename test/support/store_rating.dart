import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/store_rating.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'store-rating-support.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// A rating that writes down what it was told, for a test of where good
/// moments, errors and messages about paying come from: `recap`,
/// `summary`, `days N` and `hold`.
class ToldRating extends StoreRating {
  ToldRating() : super(_Store(), calm: () => false);

  final List<String> told = [];

  @override
  void recapOpened() => told.add('recap');

  @override
  void summaryFinished() => told.add('summary');

  @override
  void writingDays(int days) => told.add('days $days');

  @override
  void holdBack() => told.add('hold');
}
