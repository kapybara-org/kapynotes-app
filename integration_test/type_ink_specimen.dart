// KAPY-130's ink probe: strings in Geist across the wght axis, over the
// boards' colours, for measuring how heavy text draws.
import 'package:flutter/widgets.dart';

class InkSample {
  const InkSample(
    this.name,
    this.text,
    this.size,
    this.line,
    this.dark,
    this.light,
    this.darkBg,
    this.lightBg,
    this.row,
  );
  final String name;
  final String text;
  final double size;
  final double line;
  final Color dark;
  final Color light;
  final Color darkBg;
  final Color lightBg;
  final double row;
}

const inkSamples = [
  InkSample(
    'body',
    'Pricing page by Friday. He wants the annual plan',
    15,
    24,
    Color(0xFFEDEDED),
    Color(0xFF171717),
    Color(0xFF1A1A1A),
    Color(0xFFFFFFFF),
    26,
  ),
  InkSample(
    'caption',
    '1 day · 2 Nov · 3 notes · 1 voice note',
    11,
    12.5,
    Color(0xFF8F8F8F),
    Color(0xFF6E6E6E),
    Color(0xFF0D0D0D),
    Color(0xFFF4F4F4),
    16,
  ),
];

final inkWeights = [for (var w = 150; w <= 550; w += 20) w];
const inkWidth = 420.0;

FontWeight _named(double axis) {
  if (axis < 450) return FontWeight.w400;
  if (axis < 550) return FontWeight.w500;
  if (axis < 650) return FontWeight.w600;
  return FontWeight.w700;
}

Widget inkSpecimen(InkSample sample, {required bool dark, Key? key}) {
  final fg = dark ? sample.dark : sample.light;
  return Directionality(
    key: key,
    textDirection: TextDirection.ltr,
    child: Container(
      color: dark ? sample.darkBg : sample.lightBg,
      width: inkWidth,
      height: sample.row * inkWeights.length,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final w in inkWeights)
            SizedBox(
              height: sample.row,
              child: Padding(
                padding: const EdgeInsets.only(left: 8, top: 1),
                child: Text(
                  sample.text,
                  maxLines: 1,
                  softWrap: false,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontFamily: 'Geist',
                    fontSize: sample.size,
                    height: sample.line / sample.size,
                    fontWeight: _named(w.toDouble()),
                    fontVariations: [FontVariation('wght', w.toDouble())],
                    color: fg,
                    letterSpacing: 0,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
