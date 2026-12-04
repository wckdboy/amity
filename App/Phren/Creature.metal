// Phren's body: a jellyfish that grows along one maturity value, from a ciliated planula through
// an eight-armed ephyra to a pulsing medusa. Nearly invisible glass, seen by how it bends the
// world behind it, by its canals and margin, and by its light.
//
// The bell is ray-cast analytically per pixel (orthographic): the solid is an outer ellipsoid of
// revolution cut at the margin plane, minus an inner ellipsoid (the subumbrellar cavity). Arms
// (ephyra) and margin notches are masks evaluated at the ray's hits. Canals, margin and touch
// light are evaluated on the front and back surfaces; the four gonads lie on a plane inside.
// The planula is a small ellipsoid with travelling ciliary rainbows, the first stage's beauty.
//
// Everything that does not vary per pixel is computed on the CPU in `World.parameters`; the
// order there must match `unpack` here. `maturity` stays last.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace {

constant float TAU = 6.28318530718;

float hash11(float x) { return fract(sin(x * 127.1 + 311.7) * 43758.5453); }
float sq(float x) { return x * x; }
float bump(float x) { return max(1.0 - x * x, 0.0); }

struct Params {
    float2 center;
    float R, H, cut, innerR, innerH, shift, sx, sy, time;
    float3 hue0, hue1, hue2;
    float ch, sh, ct, st;
    float contraction, jiggle, jy, jz;
    float arms, web, scallops, scallopDepth;
    float canals, branched, canalLevel, marginLevel, gonadLevel, gonadShape, gonadSize;
    float iridescence, light, valence, unease, scatter, sleeping, night, flinch;
    float warmth, arousal, curiosity, glow, milk, patina;
    float planula, ciliaPhase, spin;
    float burstAlong, burstAcross, burstAge, burstStrength, burstWarm;
    float strokeAt, strokeLevel, strokePhase;
    float hold;
    float3 waterTop, waterMid, waterBottom, shaftColor;
    float waterHeight;
    float shaftX[5], shaftA[5];
    float maturity;
};

Params unpack(device const float *v) {
    Params p;
    int i = 0;
    p.center = float2(v[0], v[1]); i = 2;
    p.R = v[i++]; p.H = v[i++]; p.cut = v[i++]; p.innerR = v[i++]; p.innerH = v[i++]; p.shift = v[i++];
    p.sx = v[i++]; p.sy = v[i++]; p.time = v[i++];
    p.hue0 = float3(v[i], v[i + 1], v[i + 2]); i += 3;
    p.hue1 = float3(v[i], v[i + 1], v[i + 2]); i += 3;
    p.hue2 = float3(v[i], v[i + 1], v[i + 2]); i += 3;
    p.ch = v[i++]; p.sh = v[i++]; p.ct = v[i++]; p.st = v[i++];
    p.contraction = v[i++]; p.jiggle = v[i++]; p.jy = v[i++]; p.jz = v[i++];
    p.arms = v[i++]; p.web = v[i++]; p.scallops = v[i++]; p.scallopDepth = v[i++];
    p.canals = v[i++]; p.branched = v[i++]; p.canalLevel = v[i++]; p.marginLevel = v[i++];
    p.gonadLevel = v[i++]; p.gonadShape = v[i++]; p.gonadSize = v[i++];
    p.iridescence = v[i++]; p.light = v[i++]; p.valence = v[i++]; p.unease = v[i++]; p.scatter = v[i++];
    p.sleeping = v[i++]; p.night = v[i++]; p.flinch = v[i++];
    p.warmth = v[i++]; p.arousal = v[i++]; p.curiosity = v[i++]; p.glow = v[i++]; p.milk = v[i++]; p.patina = v[i++];
    p.planula = v[i++]; p.ciliaPhase = v[i++]; p.spin = v[i++];
    p.burstAlong = v[i++]; p.burstAcross = v[i++]; p.burstAge = v[i++];
    p.burstStrength = v[i++]; p.burstWarm = v[i++];
    p.strokeAt = v[i++]; p.strokeLevel = v[i++]; p.strokePhase = v[i++];
    p.hold = v[i++];
    p.waterTop = float3(v[i], v[i + 1], v[i + 2]); i += 3;
    p.waterMid = float3(v[i], v[i + 1], v[i + 2]); i += 3;
    p.waterBottom = float3(v[i], v[i + 1], v[i + 2]); i += 3;
    p.shaftColor = float3(v[i], v[i + 1], v[i + 2]); i += 3;
    p.waterHeight = v[i++];
    for (int k = 0; k < 5; k++) { p.shaftX[k] = v[i++]; }
    for (int k = 0; k < 5; k++) { p.shaftA[k] = v[i++]; }
    p.maturity = v[i++];
    return p;
}

// Diffraction spectrum, x in [0, 1]: red through violet, with a little white in it.
float3 spectrum(float x) {
    float3 c = float3(bump((x - 0.18) / 0.26) + 0.45 * bump((x - 0.98) / 0.14),
                      bump((x - 0.48) / 0.25),
                      bump((x - 0.78) / 0.25));
    return c * 0.9 + 0.08;
}

// Deep water: a vertical gradient and five soft shafts of light from far above.
float3 water(float2 pos, thread const Params &P) {
    float t = pos.y / P.waterHeight;
    float3 c = t < 0.5 ? mix(P.waterTop, P.waterMid, t * 2.0) : mix(P.waterMid, P.waterBottom, (t - 0.5) * 2.0);
    float s = pos.y / (P.waterHeight * 0.8);
    if (s < 1.0) {
        float acc = 0.0;
        for (int i = 0; i < 5; i++) {
            float fi = float(i);
            float cx = P.shaftX[i] + s * (38.0 + 7.0 * fi);
            float hw = 26.0 + s * (8.0 + fi);
            float d = (pos.x - cx) / hw;
            acc += P.shaftA[i] * max(1.0 - d * d, 0.0);
        }
        c += P.shaftColor * acc * (1.0 - s) * 0.8;
    }
    return c;
}

// The world behind, through glass bent along normal `n` by `k` points, split into colour.
float3 refract3(float2 pos, float2 n, float k, float3 wat, SwiftUI::Layer world) {
    half4 s0 = world.sample(pos - n * k * 0.9);
    half4 s1 = world.sample(pos - n * k);
    half4 s2 = world.sample(pos - n * k * 1.12);
    return float3(wat.r * (1.0 - float(s0.a)) + float(s0.r),
                  wat.g * (1.0 - float(s1.a)) + float(s1.g),
                  wat.b * (1.0 - float(s2.a)) + float(s2.b));
}

// Touch light around screen-frame point `sp` (points along the apex, across, from the centre).
float touchRing(float2 sp, thread const Params &P, thread float &flash, thread float &d) {
    d = length(sp - float2(P.burstAlong, P.burstAcross)) / P.R;
    float age = P.burstAge;
    flash = exp(-sq(d / 0.45)) * exp(-age * 5.0) * P.burstStrength;
    return exp(-sq((d - age * 2.4) / 0.28)) * exp(-age * 1.5) * P.burstStrength;
}

// MARK: The planula

// A small oval, its surface rippling with cilia that throw a faint travelling rainbow.
float4 planula(float2 pos, float3 bg, float3 wat, thread const Params &P, SwiftUI::Layer world) {
    float c = P.R * 0.62, a = P.R * 0.95;
    float2 p = pos - P.center;
    float w = p.x * P.ch + p.y * P.sh;
    float u = -p.x * P.sh + p.y * P.ch;
    // Swims with its broad end first: a gentle egg.
    u /= 1.0 + 0.12 * clamp(w / a, -1.0, 1.0);
    float r2 = sq(w / a) + sq(u / c);
    float outD = max(sqrt(r2) - 1.0, 0.0);
    float3 glowC = mix(P.hue0, float3(0.7, 0.9, 1.0), 0.4);
    float3 outside = bg + glowC * exp(-outD * 5.0) * 0.08 * (0.6 + P.glow);
    if (r2 >= 1.0) { return float4(outside, 0.0); }
    float cover = clamp((1.0 - sqrt(r2)) * c * 0.7, 0.0, 1.0);
    float nz = sqrt(max(1.0 - r2, 0.0));
    float edge = 1.0 - nz;
    float2 n2 = float2(w / a, u / c);
    float2 nscr = float2(n2.x * P.ch - n2.y * P.sh, n2.x * P.sh + n2.y * P.ch);
    float3 body = refract3(pos, nscr, c * 0.25 * edge, wat, world) * 1.03;
    // Its own glow: a warm core in the first hue, brighter toward the front end.
    body += P.hue0 * nz * (0.18 + 0.2 * P.glow) * (0.8 + 0.2 * sin(P.ciliaPhase * 2.0));
    body += float3(1.0, 0.95, 0.9) * exp(-sq((w / a - 0.55) / 0.2) - sq(u / c / 0.25)) * 0.25;
    // Cilia: fine rows along the body, a rainbow packet running down them.
    float lam = atan2(nz, u / c);
    float rows = 12.0;
    float k = fract(lam / TAU * rows * 2.0 + P.spin) - 0.5;
    float line = exp(-sq(k / 0.1)) * smoothstep(0.98, 0.7, abs(w / a));
    float tr = w / a * 0.5 + 0.5;
    float fw = fract(tr * 1.5 - P.ciliaPhase);
    float crest = smoothstep(0.0, 0.25, fw) * smoothstep(0.6, 0.3, fw);
    float3 sc = spectrum(fract(fw / 0.6 + 0.2 * nz));
    body += sc * crest * line * (0.6 + 0.4 * P.arousal) * (1.0 - 0.7 * P.sleeping);
    body += float3(0.85, 0.95, 1.0) * line * 0.08;
    float flash, d;
    float ring = touchRing(float2(w, u), P, flash, d);
    body += mix(spectrum(fract(d - P.burstAge)), float3(1.0, 0.72, 0.38), P.burstWarm) * (ring + flash) * 0.6;
    body += float3(0.25, 1.0, 0.78) * P.flinch * P.flinch * 0.6 * nz;
    body += float3(1.0, 0.65, 0.35) * P.hold * nz * 0.25;
    // Rim.
    float e2 = edge * edge;
    body += float3(0.9, 0.95, 1.0) * e2 * e2 * edge * 0.6;
    return float4(mix(outside, body, cover), 1.0);
}

// MARK: The medusa

struct Hit {
    float3 q;      // bell coordinates: across, depth, along the axis
    float valid;   // 0..1, after margin, notches and arms
};

// Whether a surface point belongs to the bell: above the (notched) margin, and on an arm or the
// web between them.
float bellMask(float3 q, thread const Params &P, thread float &lam, thread float &rn) {
    lam = atan2(q.y, q.x);
    rn = length(q.xy) / P.R;
    float px = 1.2 / P.R;  // about a pixel in radius units, for soft edges
    // Margin, with notches where the rhopalia sit.
    float a8 = fract(lam / TAU * P.scallops + 0.5) - 0.5;
    float notch = exp(-sq(a8 / 0.09)) * P.scallopDepth * P.H;
    float above = smoothstep(-1.2, 1.2, q.z - P.cut - notch);
    // Ephyra: eight arms with forked tips; the web fills in between them as it grows.
    float a = fract(lam / TAU * 8.0 + 0.5) - 0.5;
    float hw = 0.2 * (1.0 - 0.3 * rn) + 0.03;
    float arm = smoothstep(hw + px * 3.0, hw - px * 3.0, abs(a));
    float fork = 1.0 - smoothstep(0.78, 0.86, rn) * smoothstep(0.06, 0.03, abs(a));
    float web = smoothstep(P.web + px, P.web - px, rn);
    float shape = mix(1.0, max(web, arm * fork), P.arms);
    return above * shape;
}

// Canals, margin and touch light at a surface point.
float3 surfaceLight(float3 q, float lam, float rn, float2 sp, float facing, float front, thread const Params &P) {
    float3 L = float3(0.0);
    float rho = length(q.xy);
    float hn = clamp((q.z - P.cut) / max(P.H - P.cut, 1.0), 0.0, 1.0);  // 0 margin, 1 apex
    // Radial canals: fine lines from the stomach to the margin, forking outward on some genomes.
    float s = (lam - P.spin * 0.0) / TAU * P.canals;
    float dc = (fract(s + 0.5) - 0.5) * TAU / P.canals * rho;
    float width = P.R * 0.012 + 0.6;
    float canal = exp(-sq(dc / width));
    float s2 = s * 2.0 + 0.5;
    float dc2 = (fract(s2 + 0.5) - 0.5) * TAU / (P.canals * 2.0) * rho;
    canal += P.branched * exp(-sq(dc2 / width)) * smoothstep(0.55, 0.75, rn) * 0.8;
    canal *= smoothstep(0.12, 0.25, rn);
    // Iridescence: colour runs down the canals from the apex, faster on each pulse.
    float x = rn * 1.3 - P.iridescence + 0.15 * facing;
    x = mix(0.8, 0.5, P.valence) + (fract(x) - 0.5) * (0.4 + 0.75 * P.valence);
    float3 iri = spectrum(fract(x));
    float3 canalC = mix(P.hue1, iri, 0.55 + 0.25 * P.contraction);
    float desync = (P.unease * 0.6 + P.scatter) * (hash11(floor(s + 0.5) + 3.1) - 0.5);
    float flick = 1.0 - step(hash11(floor(s + 0.5) * 7.3 + floor(P.time * 9.0)), P.unease * 0.4);
    float wave = 0.55 + 0.45 * sin((rn * 2.2 - P.iridescence * 3.0 + desync * 3.0) * TAU);
    L += canalC * canal * P.canalLevel * (0.35 + 0.5 * wave) * flick * P.light;

    // Margin: a ring canal glowing with its own light, beads at the notches.
    float ring = exp(-sq((q.z - P.cut) / (P.H * 0.035 + 1.0)));
    // A flat ephyra's rim is better found radially: its arm tips.
    ring = max(ring, exp(-sq((rn - 0.93) / 0.07)) * P.arms);
    float a8 = fract(lam / TAU * P.scallops + 0.5) - 0.5;
    float bead = exp(-sq(a8 / 0.05)) * ring;
    float3 lum = float3(0.25, 1.0, 0.78);
    float3 marginC = mix(mix(P.hue2, lum, 0.45), iri, 0.3);
    float own = 0.45 + 0.55 * P.glow + P.night * 0.4 + P.sleeping * 0.3;
    L += marginC * (ring * 0.7 + bead * (1.4 + 2.5 * P.arms)) * P.marginLevel * own * (0.6 + 0.6 * P.contraction);

    // Touch: a ring of rainbow over the bell from the touch point, brightest on the canals.
    float flash, d;
    float tr = touchRing(sp, P, flash, d);
    float3 rc = mix(spectrum(fract(d * 0.7 - P.burstAge * 1.2 + lam * 0.3)), float3(1.0, 0.72, 0.38), P.burstWarm);
    L += rc * (tr * 1.4 + flash * 0.8) * (0.25 + canal * 1.6 + ring);
    // Stroke: one coherent rainbow band across the bell, following the finger.
    float sb = exp(-sq((hn - P.strokeAt) / 0.14)) * P.strokeLevel * front;
    L += spectrum(fract((hn - P.strokeAt) * 1.6 + P.strokePhase)) * sb * (0.35 + canal * 1.4 + ring);
    // Fright: a blue-green flood along canals and margin; asleep, one slow band of it.
    float sleepBand = exp(-sq((fract(hn * 0.8 - P.time * 0.05) - 0.5) / 0.1));
    float flood = P.flinch * P.flinch * 2.2 + P.sleeping * 0.5 * sleepBand + P.night * 0.15;
    L += lum * (canal * 0.8 + ring * 0.8 + 0.08) * flood;
    return L;
}

// The four gonads on a plane inside the bell: horseshoes or round leaves in the first hue.
float3 gonads(float2 xy, thread const Params &P) {
    float r = length(xy) / P.R;
    if (r > 0.75) { return float3(0.0); }
    float lam = atan2(xy.y, xy.x) + P.spin * 0.0;
    float lf = fract(lam / (TAU / 4.0)) * (TAU / 4.0) - TAU / 8.0;
    float2 l = r * float2(cos(lf), sin(lf)) - float2(0.34, 0.0);
    float rr = P.gonadSize;
    float ringD = abs(length(l) - rr * (1.0 - 0.45 * P.gonadShape));
    float leaf = exp(-sq(ringD / (0.05 + 0.06 * P.gonadShape))) * 0.55;
    // Filled softly inside, so a gonad reads as tissue, not a drawn ring.
    leaf += exp(-sq(length(l) / (rr * 0.95))) * (0.4 + 0.3 * P.gonadShape);
    leaf *= 0.8 + 0.2 * sin(lam * 9.0 + r * 30.0);
    // Open toward the centre: a horseshoe.
    leaf *= mix(smoothstep(-0.9, -0.3, l.x / rr), 1.0, P.gonadShape);
    float3 c = mix(P.hue0, float3(1.0, 0.92, 0.85), 0.15) * leaf;
    // The stomach at the centre, a soft glow.
    c += mix(P.hue0, P.hue2, 0.5) * exp(-sq(r / 0.16)) * 0.5;
    return c;
}

float4 medusa(float2 pos, float3 bg, float3 wat, thread const Params &P, SwiftUI::Layer world) {
    float R = P.R, H = P.H;
    float2 p = pos - P.center;
    float ext = max(R, H) * 1.8 + P.shift;
    if (dot(p, p) > sq(ext)) { return float4(bg, 0.0); }

    // Squash, then a slow gelatinous jiggle.
    p.x /= P.sx;
    p.y /= P.sy;
    float jt = P.time * (0.7 + 0.6 * P.arousal);
    p += R * 0.02 * P.jiggle * float2(sin(p.y / R * 2.5 + jt * 1.3 + P.jy), sin(p.x / R * 2.1 + jt * 1.1 + P.jz));

    float ct = P.ct, st = P.st;
    float w = p.x * P.ch + p.y * P.sh + P.shift;   // along the axis from the bell's origin
    float u1 = -p.x * P.sh + p.y * P.ch;          // across
    float2 sp = float2(w - P.shift, u1);
    // Contracting, the margin pulls in more than the apex.
    float an = clamp((w * ct - P.cut) / max(H - P.cut, 1.0), 0.0, 1.0);
    u1 /= 1.0 - 0.26 * P.contraction * (1.0 - an);

    float ic2 = 1.0 / (R * R), ia2 = 1.0 / (H * H);
    float A = ct * ct * ic2 + st * st * ia2;
    float B = 2.0 * w * st * ct * (ia2 - ic2);
    float C = u1 * u1 * ic2 + w * w * (st * st * ic2 + ct * ct * ia2) - 1.0;
    float fmin = C - B * B / (4.0 * A);

    // Outside: a faint iridescent haze and its own light around the margin.
    float outD = (sqrt(max(fmin + 1.0, 0.0)) - 1.0) * R;
    if (outD > R * 1.2) { return float4(bg, 0.0); }
    outD = max(outD, 0.0);
    float haze = exp(-outD / (R * 0.2)) * (0.2 + 0.6 * P.arousal) * (1.0 - 0.7 * P.sleeping) * P.canalLevel;
    float3 hazeC = mix(spectrum(fract(atan2(p.y, p.x) / TAU * 2.0 - P.iridescence)), float3(1.0, 0.7, 0.4), P.hold * 0.7);
    float warm = 0.35 + 0.65 * P.warmth + 0.6 * P.hold;
    float3 outside = bg + hazeC * haze * 0.07 + P.hue2 * exp(-outD / (R * 0.5)) * 0.04 * warm * (0.4 + P.glow);
    if (fmin >= 0.0) { return float4(outside, 0.0); }
    float coverO = clamp(-fmin * R * 0.5, 0.0, 1.0);

    float disc = sqrt(max(B * B - 4.0 * A * C, 0.0));
    float zf = (-B + disc) / (2.0 * A);
    float zb = (-B - disc) / (2.0 * A);
    float3 qf = float3(u1, -st * w + ct * zf, ct * w + st * zf);
    float3 qb = float3(u1, -st * w + ct * zb, ct * w + st * zb);
    float lamF, rnF, lamB, rnB;
    float vF = bellMask(qf, P, lamF, rnF);
    float vB = bellMask(qb, P, lamB, rnB);
    float cover = coverO * max(vF, vB);
    if (cover <= 0.0) { return float4(outside, 0.0); }

    // Thickness: the outer chord above the margin, less the cavity's.
    float lo = zb, hi = zf;
    if (abs(st) > 1e-3) {
        float zc = (P.cut - ct * w) / st;
        if (st > 0.0) { lo = max(lo, zc); } else { hi = min(hi, zc); }
    }
    float chord = max(hi - lo, 0.0);
    float iR = P.innerR, iH = P.innerH;
    float ic2i = 1.0 / (iR * iR), ia2i = 1.0 / (iH * iH);
    float Ai = ct * ct * ic2i + st * st * ia2i;
    float Bi = 2.0 * w * st * ct * (ia2i - ic2i);
    float Ci = u1 * u1 * ic2i + w * w * (st * st * ic2i + ct * ct * ia2i) - 1.0;
    float di = Bi * Bi - 4.0 * Ai * Ci;
    if (di > 0.0) {
        float sdi = sqrt(di);
        float zfi = (-Bi + sdi) / (2.0 * Ai), zbi = (-Bi - sdi) / (2.0 * Ai);
        chord -= max(min(zfi, hi) - max(zbi, lo), 0.0);
    }
    float thick = clamp(chord / R, 0.0, 2.0);

    // Normal at the front visible surface; seen from below through the opening, the back one.
    float3 e1 = float3(-P.sh, P.ch, 0.0);
    float3 e2 = float3(-st * P.ch, -st * P.sh, ct);
    float3 ax = float3(ct * P.ch, ct * P.sh, st);
    float3 qn = vF > 0.5 ? qf : qb;
    float3 n = normalize(qn.x * ic2 * e1 + qn.y * ic2 * e2 + qn.z * ia2 * ax);
    if (vF <= 0.5) { n = -n; }
    float nz = clamp(abs(n.z), 0.0, 1.0);
    float edge = 1.0 - nz;

    // Glass: the world bent toward the middle like a lens, split into colour at the edge.
    float k = R * (0.12 + 0.2 * min(thick, 1.0)) * edge * sqrt(sqrt(edge)) + R * 0.05 * thick;
    float3 refr = refract3(pos, n.xy, min(k, 46.0), wat, world);
    float3 tint = mix(float3(1.0), mix(P.hue1, P.hue0, 0.5), 0.1 + 0.08 * P.warmth);
    float3 body = refr * tint * (1.0 - 0.12 * thick * P.milk) * 1.03;
    // Mesoglea: a ghost of milk, thicker toward the apex; elders gather a warm patina.
    float3 milkC = mix(float3(0.72, 0.82, 0.95), P.hue0, 0.25);
    body += milkC * thick * (0.03 + 0.05 * P.milk) * (0.6 + 0.4 * P.glow);
    body += float3(0.95, 0.82, 0.62) * thick * P.patina * (0.05 + 0.04 * hash11(floor(qn.x * 0.4) + floor(qn.z * 0.4) * 17.0));
    body += float3(1.0, 0.62, 0.32) * thick * P.hold * (0.08 + 0.14 * P.contraction);
    // The young ephyra glows on its own, softly, in its colours.
    body += mix(P.hue0, float3(0.6, 0.9, 1.0), 0.5) * (0.22 + 0.6 * thick) * P.arms * (0.6 + 0.4 * P.glow);

    // Gonads and stomach, on a plane near the top of the cavity.
    if (P.gonadLevel > 0.0) {
        float hg = P.cut + (P.innerH - P.cut) * 0.55;
        float stc = st >= 0.0 ? max(st, 0.22) : min(st, -0.22);
        float zg = (hg - ct * w) / stc;
        float2 g = float2(u1, -st * w + ct * zg);
        float gain = P.gonadLevel * (0.5 + 0.6 * P.glow) * (0.5 + 0.5 * P.valence) * (1.0 + 0.7 * P.hold) * (1.0 - 0.4 * P.unease);
        body += gonads(g, P) * gain * min(0.35 / abs(stc), 1.4) * (0.55 + 0.45 * P.warmth);
    }

    // Canals, margin and touch light: the back surface dimly through the bell, the front bright.
    if (vB > 0.0) { body += surfaceLight(qb, lamB, rnB, sp, -nz, 0.0, P) * 0.4 * vB; }
    if (vF > 0.0) { body += surfaceLight(qf, lamF, rnF, sp, nz, 1.0, P) * vF; }

    // Surface: a cool sky reflection from above, a fine bright rim, a small sharp highlight.
    float e2v = edge * edge;
    body += float3(0.75, 0.85, 1.0) * smoothstep(0.1, 0.9, -n.y) * e2v * sqrt(edge) * 0.2;
    float e8 = e2v * e2v; e8 *= e8;
    body += float3(0.9, 0.95, 1.0) * e8 * edge * 0.5;
    float3 Hv = normalize(float3(-0.4, -0.7, 1.6));
    body += pow(max(dot(n, Hv), 0.0), 400.0) * 0.6;

    return float4(mix(outside, body, cover), 1.0);
}

}  // namespace

[[ stitchable ]] half4 creature(float2 pos, SwiftUI::Layer world, device const float *v, int count) {
    Params P = unpack(v);
    // The drawn world (premultiplied, mostly transparent) over the water.
    half4 drawn = world.sample(pos);
    float3 wat = water(pos, P);
    float3 bg = wat * (1.0 - float(drawn.a)) + float3(drawn.rgb);

    float3 color = bg;
    if (P.planula < 1.0) { color = medusa(pos, bg, wat, P, world).rgb; }
    if (P.planula > 0.0) { color = mix(color, planula(pos, bg, wat, P, world).rgb, P.planula); }
    return half4(half3(color), 1.0h);
}

// The unhatched egg: a clear capsule with a planula curled inside, its cilia throwing a flicker
// of rainbow now and then, turning slowly as if asleep. `box` is the egg's frame.
[[ stitchable ]] half4 egg(float2 pos, half4 color, float4 box, float time) {
    float2 ctr = box.xy + box.zw * 0.5;
    float R = min(box.z, box.w) * 0.36;
    float2 p = (pos - ctr) / R;
    float breathe = 1.0 + 0.025 * sin(time * 1.6);
    p /= breathe;
    float r = length(p);
    float3 col = float3(0.0);
    float alpha = 0.0;

    // Halo of its own faint light in the dark.
    float halo = exp(-max(r - 1.0, 0.0) * 4.0) * 0.12 * smoothstep(1.38, 1.05, r);
    col += float3(0.55, 0.85, 1.0) * halo;
    alpha = max(alpha, halo);

    if (r < 1.02) {
        float cover = smoothstep(1.02, 0.99, r);
        float nz = sqrt(max(1.0 - r * r, 0.0));
        float edge = 1.0 - nz;
        // Membrane: a thin rim, a sky highlight, a little iridescence like a soap film.
        float rim = pow(edge, 6.0) * 0.8;
        float3 film = 0.5 + 0.5 * cos(TAU * (edge * 1.6 + time * 0.03 + float3(0.0, 0.33, 0.67)));
        float3 shell = float3(0.85, 0.93, 1.0) * rim + film * pow(edge, 3.0) * 0.18;
        shell += pow(max(dot(normalize(float3(p, nz)), normalize(float3(-0.4, -0.6, 1.0))), 0.0), 500.0) * 0.9;
        shell += float3(0.4, 0.6, 0.8) * 0.04;

        // The planula inside: a small oval turning about its axis, tipped and drifting.
        float rot = time * 0.25;
        float tip = 0.45 + 0.15 * sin(time * 0.3);
        float2 q = float2(p.x * cos(tip) + p.y * sin(tip), -p.x * sin(tip) + p.y * cos(tip));
        q -= float2(0.04 * sin(time * 0.4), 0.05 * cos(time * 0.33));
        float2 lr = float2(0.36, 0.52);
        float2 qn = q / lr;
        float lrr = length(qn);
        float3 larva = float3(0.0);
        float lcover = 0.0;
        if (lrr < 1.0) {
            lcover = smoothstep(1.0, 0.94, lrr);
            float lz = sqrt(max(1.0 - lrr * lrr, 0.0));
            float ledge = 1.0 - lz;
            // Luminous jelly, brightest where it is thickest, with a fine rim.
            larva += float3(0.45, 0.7, 0.95) * lz * 0.16 + float3(0.8, 0.92, 1.0) * pow(ledge, 6.0) * 0.45;
            // Rows of cilia as meridians; a rainbow packet runs down them now and then.
            float y = qn.y;
            float wave = fract(time * 0.3);
            float on = smoothstep(0.0, 0.1, wave) * smoothstep(0.9, 0.6, wave);
            for (int i = 0; i < 8; i++) {
                float phi = float(i) / 8.0 * TAU + rot;
                float facing = cos(phi);
                if (facing < -0.2) { continue; }
                float xm = sin(phi) * sqrt(max(1.0 - y * y, 0.0));
                float d = abs(qn.x - xm) * lr.x;
                float line = exp(-sq(d / 0.016)) * smoothstep(0.85, 0.55, abs(y));
                float plates = 0.6 + 0.4 * sq(sin(y * 40.0));
                float pk = exp(-sq((y + 0.8 - wave * 1.9) / 0.2)) * on;
                float3 sc = spectrum(fract(y * 0.6 + float(i) * 0.11 + time * 0.1));
                larva += line * plates * (0.22 * float3(0.7, 0.85, 1.0) + sc * pk * 1.6) * (0.3 + 0.7 * max(facing, 0.0));
            }
            // A warm glowing core, and a brighter front end.
            larva += float3(1.0, 0.75, 0.55) * exp(-sq(length(q - float2(0.0, 0.08)) / 0.16)) * 0.35;
            larva += float3(1.0) * exp(-sq(length(q - float2(0.0, -0.4)) / 0.06)) * 0.5;
        }
        float3 inside = shell + larva * (1.0 - 0.2 * lcover) + float3(0.5, 0.75, 1.0) * nz * 0.03;
        col = mix(col, inside, cover);
        alpha = max(alpha, cover * clamp(max(max(inside.r, inside.g), inside.b) * 1.5 + 0.12, 0.0, 1.0));
    }
    alpha = clamp(alpha, 0.0, 1.0);
    return half4(half3(col), half(alpha));
}
