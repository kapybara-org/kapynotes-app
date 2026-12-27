// KAP-1014 probe: one launch of glyph_probe.dart's stress scene, 4096 loops
// a pixel.
import 'glyph_probe.dart';

void main() => run(GlyphScene.stress, iters: 4096);
