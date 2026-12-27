// KAP-1014 probe: one launch of glyph_probe.dart's stress scene, 4096 loops
// a pixel, without
// Impeller (mac_tests.sh turns it off for a *_skia_test.dart).
import 'glyph_probe.dart';

void main() => run(GlyphScene.stress, iters: 4096);
