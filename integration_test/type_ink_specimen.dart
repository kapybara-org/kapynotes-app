// KAPY-130's ink probe: the notes list's three strings in Geist across the
// wght axis, over the boards' colours, for measuring how heavy text draws.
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
  );
  final String name;
  final String text;
  final double size;
  final double line;
  final Color dark;
  final Color light;
  final Color darkBg;
  final Color lightBg;
}

const inkSamples = [
  InkSample(
    'title',
    'Morning pages',
    14,
    16,
    Color(0xFFEDEDED),
    Color(0xFF171717),
    Color(0xFF1A1A1A),
    Color(0xFFFFFFFF),
  ),
  InkSample(
    'snippet',
    'Three things: the deck, the room, a walk',
    12,
    14,
    Color(0xFFA3A3A3),
    Color(0xFF525252),
    Color(0xFF1A1A1A),
    Color(0xFFFFFFFF),
  ),
  InkSample(
    'heading',
    'Today',
    13,
    14,
    Color(0xFF939393),
    Color(0xFF171717),
    Color(0xFF0D0D0D),
    Color(0xFFF4F4F4),
  ),
];

final inkWeights = [for (var w = 300; w <= 620; w += 10) w];
const inkRow = 19.0;
const inkWidth = 300.0;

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
      height: inkRow * inkWeights.length,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final w in inkWeights)
            SizedBox(
              height: inkRow,
              child: Padding(
                padding: const EdgeInsets.only(left: 8, top: 2),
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
