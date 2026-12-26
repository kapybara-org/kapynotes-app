// KAP-1014: integration_test/menu_bar_text_probe3_test.dart's scene with the
// icon, opened 60 times: quiet.
import 'menu_bar_text_probe3_test.dart' as probe;

void main() => probe.run(icon: true, quietWindow: true, openings: 60);
