// The binding every integration test starts with. It is the integration
// binding, with the network shut: the binding leaves the real network open,
// and a simulator or an emulator has it, so the app's own clients (the update
// check, rates, Kapy AI) reached the real servers (KAP-690). Any request to
// another machine now fails and names its URL. Not a test file itself, so
// neither workflow runs it on its own.
import 'package:integration_test/integration_test.dart';

import '../test/support/no_network.dart';

IntegrationTestWidgetsFlutterBinding offlineBinding() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  blockNetwork();
  return binding;
}
