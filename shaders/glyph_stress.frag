#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform float uTime;
uniform float uIters;

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  float acc = 0.0;
  // A fixed bound with a break, for Skia's shading language too.
  for (float i = 0.0; i < 16384.0; i += 1.0) {
    if (i >= uIters) break;
    acc += sin(uv.x * (i + 1.0) * 12.9898 + uTime) *
           cos(uv.y * (i + 1.0) * 78.233 - uTime);
  }
  acc /= max(uIters, 1.0);
  fragColor = vec4(vec3(0.5 + 0.5 * sin(acc * 6.28318 + uTime)), 1.0) * 0.25;
}
