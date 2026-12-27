#version 460 core
// The string and the strobe: one object, drawn in one pass (docs/DESIGN_SYSTEM.md §3).
//
// Everything is measured along the string (`s`, upwards from its anchor) and across it (`d`, outwards),
// so bending it into the sweep changes only the curvature. `StrobePainter` sets the uniforms by name.
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uAnchor;    // Where the string stands now; coiled, the sweep's leftmost point.
uniform float uCurve;    // Curvature, 1/px. Zero is a straight string.
uniform vec2 uEnds;      // How far the string runs down and up from the anchor, in px.
uniform vec2 uCut;       // Where it fades out, down and up: past the edges while it is straight.
uniform vec4 uBand;      // Half the string's thickness, half a band's, half the gap, corner radius.
uniform float uOpen;     // 0 one line, 1 two bands.
uniform float uPeriod;   // The inner band's segment and the space after it, in px. The outer's is half.
uniform vec2 uPhase;     // Periods turned: inner, outer.
uniform vec4 uSwing;     // The string's displacement now in its first four modes,
uniform vec4 uReach;     // and how far it goes in each.
uniform float uLoops;    // Displacement of the short loops that become segments.
uniform float uLit;      // Light of the segments.
uniform vec2 uGlint;     // Where the glint is along the string, and its light.
uniform vec2 uError;     // Reduced motion: the lit length from the anchor, and whether it replaces segments.
uniform vec4 uTrack;     // Colours, not premultiplied: the string or unlit band,
uniform vec4 uLight;     // the lit segments,
uniform float uGlow;     // and how much they glow.

out vec4 fragColor;

const float PI = 3.14159265359;
const float REACH = 48.0;

float cover(float distance) { return clamp(0.5 - distance, 0.0, 1.0); }

// A box of half size `half_`, rounded by `r`, at offset `q` from its centre.
float box(vec2 q, vec2 half_, float r) {
  vec2 e = abs(q) - half_ + r;
  return length(max(e, 0.0)) + min(max(e.x, e.y), 0.0) - r;
}

// One band: the unlit track in x, the lit segment's distance in y.
vec2 band(float s, float d, float centre, float thickness, float period, float phase) {
  float track = abs(d - centre) - thickness;
  float along = (fract(s / period + phase) - 0.5) * period;
  float lit = box(vec2(along, d - centre), vec2(period * 0.25, thickness), min(uBand.w, thickness));
  float middle = uError.x * 0.5;
  float still = box(vec2(s - middle, d - centre), vec2(abs(middle) + uBand.w * 2.0, thickness), min(uBand.w, thickness));
  return vec2(track, mix(lit, still, uError.y));
}

void main() {
  vec2 p = FlutterFragCoord().xy - uAnchor;
  float up = -p.y;
  // Distance to a circle of curvature k through the anchor, in a form that stays exact as k nears zero.
  float q = 1.0 - uCurve * p.x;
  float m = sqrt(q * q + uCurve * uCurve * up * up);
  float d = (uCurve * dot(p, p) - 2.0 * p.x) / (m + 1.0);
  if (abs(d) > REACH + dot(uReach, vec4(1.0))) {
    fragColor = vec4(0.0);
    return;
  }
  float s = uCurve < 1e-5 ? up : atan(uCurve * up, q) / uCurve;

  // The swing: long modes between the string's ends, each from the two before it, and the short loops.
  float along = clamp((s + uEnds.x) / (uEnds.x + uEnds.y), 0.0, 1.0);
  float twice = 2.0 * cos(PI * along);
  vec4 modes;
  modes.x = sin(PI * along);
  modes.y = twice * modes.x;
  modes.z = twice * modes.y - modes.x;
  modes.w = twice * modes.z - modes.y;
  float loops = sin(2.0 * PI * (s / uPeriod + uPhase.x));
  float moved = d - dot(uSwing, modes) - uLoops * loops;

  float thickness = mix(uBand.x, uBand.y, uOpen);
  float centre = mix(0.0, uBand.y + uBand.z, uOpen);
  vec2 inner = band(s, moved, -centre, thickness, uPeriod, uPhase.x);
  vec2 outer = band(s, moved, centre, thickness, uPeriod * 0.5, uPhase.y);

  float track = max(cover(inner.x), cover(outer.x));
  float lit = max(cover(inner.y), cover(outer.y)) * uLit;
  // A string swings too fast to follow, and is seen as a long exposure: a veil as wide as its swing, and
  // brightest at the edges, where it turns and so spends the most time.
  float wide = length(uReach * modes);
  float turning = min(abs(d) / max(wide, 0.5), 1.0);
  float edge = turning * turning * turning * turning * turning;
  float veil = smoothstep(0.5, 3.0, wide) * cover(abs(d) - wide) * (0.10 + 0.34 * edge);
  // Products and not `pow`, which is undefined below zero: that is one side of the light.
  float off = (s - uGlint.x) / 54.0;
  float glint = uGlint.y * exp(-off * off);
  float glow = exp(-max(min(inner.y, outer.y), 0.0) / 7.0) * uGlow * uLit * (1.0 + 2.0 * glint);

  float shown = (1.0 - smoothstep(uCut.x - 72.0, uCut.x, -s)) * (1.0 - smoothstep(uCut.y - 72.0, uCut.y, s));

  float light = clamp(max(lit, glow) + glint * track, 0.0, 1.0) * uLight.a;
  float ground = max(track, veil) * uTrack.a;
  vec3 colour = uLight.rgb * light + uTrack.rgb * ground * (1.0 - light);
  fragColor = vec4(colour, light + ground * (1.0 - light)) * shown;
}
