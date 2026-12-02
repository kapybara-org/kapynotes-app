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
    'title',
    'Call with Arjun',
    26,
    32,
    Color(0xFFEDEDED),
    Color(0xFF171717),
    Color(0xFF1A1A1A),
    Color(0xFFFFFFFF),
    34,
  ),
  InkSample(
    'heading',
    'Weekly review',
    20,
    26,
    Color(0xFFEDEDED),
    Color(0xFF171717),
    Color(0xFF1A1A1A),
    Color(0xFFFFFFFF),
    28,
  ),
];

final inkWeights = [for (var w = 250; w <= 650; w += 20) w];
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
