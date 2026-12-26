// KAP-1014: integration_test/menu_bar_text_probe2_test.dart again, on a build
// without Impeller (the probe branch's mac_tests.sh sets FLTEnableImpeller
// off for a file named *_skia_test.dart).
import 'menu_bar_text_probe2_test.dart' as probe;

void main() => probe.main();
