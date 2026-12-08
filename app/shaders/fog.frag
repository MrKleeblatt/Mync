#version 460 core

// Ruhiger Nebel als Fensterhintergrund unter Linux (FogBackground): weiche,
// großflächige Schwaden in Grau mit einem Hauch Akzentfarbe, sehr geringer
// Kontrast, damit die leicht durchscheinenden Flächen darüber Tiefe
// bekommen, ohne vom Inhalt abzulenken. uTime läuft sehr langsam (oder
// steht still).

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTime;     // Sekunden
uniform float uStrength; // 0–1,5
uniform vec3 uBase;      // Hintergrundfarbe
uniform vec3 uAccent;    // Akzentfarbe

out vec4 fragColor;

float hash(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x),
             mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x),
             u.y);
}

float fbm(vec2 p) {
  float v = 0.0;
  float a = 0.5;
  mat2 m = mat2(1.6, 1.2, -1.2, 1.6);
  for (int i = 0; i < 4; i++) {
    v += a * noise(p);
    p = m * p;
    a *= 0.5;
  }
  return v;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = frag / uSize;
  // Maßstab an der kürzeren Seite: Schwaden gleich groß, egal wie breit
  vec2 p = frag / min(uSize.x, uSize.y) * 1.4;
  float t = uTime * 0.015;

  vec2 q = vec2(fbm(p + vec2(0.0, t)), fbm(p + vec2(5.2, 1.3) - t * 0.8));
  float f = fbm(p * 0.9 + 2.2 * q + vec2(t * 0.6, -t * 0.4));

  // helle Schwaden, dunkle Täler – um die Grundfarbe herum
  float fog = smoothstep(0.25, 0.85, f) - 0.45;
  vec3 tone = mix(vec3(0.62, 0.66, 0.72), uAccent, 0.22 + 0.25 * q.y);

  // etwas Licht von oben links, unten rechts dunkler
  float light = 0.5 - 0.5 * (uv.x * 0.6 + uv.y);

  vec3 col = uBase + tone * (fog * 0.12 + light * 0.035) * uStrength;
  fragColor = vec4(col, 1.0);
}
