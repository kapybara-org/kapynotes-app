// KAP-1014 probe: one launch of glyph_probe.dart's stress scene, 16384 loops
// a pixel.
import 'glyph_probe.dart';

void main() => run(GlyphScene.stress, iters: 16384);
