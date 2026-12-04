// Comb jelly: a body of almost invisible glass, seen by how it bends the world behind it and by
// its comb rows, which break light into rainbows that travel along them.
//
// The body is an ellipsoid of revolution, oriented by heading (in the screen plane) and tilt
// (toward the person), ray-cast analytically per pixel (orthographic). The screen plane is warped
// first to give the genome's shape: egg taper, oral lobes and the cleft between them. Comb rows
// are evaluated on the front and back surfaces. Organs are Gaussian blobs whose integral through
// the body has a closed form, so each costs one exp per pixel.
//
// Everything that does not vary per pixel (trig of heading and tilt, gains, organ projections)
// is computed on the CPU in `World.parameters`; the order there must match `unpack` here.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace {

constant float TAU = 6.28318530718;

float hash11(float x) { return fract(sin(x * 127.1 + 311.7) * 43758.5453); }
float sq(float x) { return x * x; }
float bump(float x) { return max(1.0 - x * x, 0.0); }

struct Organ {
    float mx, isx, my, isy, mz, isz, ky, kz, invAlpha, norm;
};

struct Params {
    float2 center;
    float a, c, sx, sy, time;
    float3 hue0, hue1, hue2;
    float ch, sh, ct, st;
    float taper, flare, cleft, jiggle, jy, jz;
    float rows, plates, plateWidth, rowStart, rowEnd;
    float spin, combPhase, waves, combLight, valence, unease, scatter;
    float sleeping, night, flinch, breath, warmth, arousal, curiosity;
    float milk, organGain, glow;
    Organ organ[4];
    float burstAlong, burstAcross, burstAge, burstStrength, burstWarm;
    float strokeAt, strokeLevel, strokePhase;
    float hold, holdPulse;
    float3 waterTop, waterMid, waterBottom, shaftColor;
    float waterHeight;
    float shaftX[5], shaftA[5];
    float maturity;
};

Params unpack(device const float *v) {
    Params p;
    int i = 0;
    p.center = float2(v[0], v[1]); i = 2;
    p.a = v[i++]; p.c = v[i++]; p.sx = v[i++]; p.sy = v[i++]; p.time = v[i++];
    p.hue0 = float3(v[i], v[i + 1], v[i + 2]); i += 3;
    p.hue1 = float3(v[i], v[i + 1], v[i + 2]); i += 3;
    p.hue2 = float3(v[i], v[i + 1], v[i + 2]); i += 3;
    p.ch = v[i++]; p.sh = v[i++]; p.ct = v[i++]; p.st = v[i++];
    p.taper = v[i++]; p.flare = v[i++]; p.cleft = v[i++]; p.jiggle = v[i++]; p.jy = v[i++]; p.jz = v[i++];
    p.rows = v[i++]; p.plates = v[i++]; p.plateWidth = v[i++]; p.rowStart = v[i++]; p.rowEnd = v[i++];
    p.spin = v[i++]; p.combPhase = v[i++]; p.waves = v[i++]; p.combLight = v[i++];
    p.valence = v[i++]; p.unease = v[i++]; p.scatter = v[i++];
    p.sleeping = v[i++]; p.night = v[i++]; p.flinch = v[i++]; p.breath = v[i++];
    p.warmth = v[i++]; p.arousal = v[i++]; p.curiosity = v[i++];
    p.milk = v[i++]; p.organGain = v[i++]; p.glow = v[i++];
    for (int k = 0; k < 4; k++) {
        p.organ[k].mx = v[i++]; p.organ[k].isx = v[i++];
        p.organ[k].my = v[i++]; p.organ[k].isy = v[i++];
        p.organ[k].mz = v[i++]; p.organ[k].isz = v[i++];
        p.organ[k].ky = v[i++]; p.organ[k].kz = v[i++];
        p.organ[k].invAlpha = v[i++]; p.organ[k].norm = v[i++];
    }
    p.burstAlong = v[i++]; p.burstAcross = v[i++]; p.burstAge = v[i++];
    p.burstStrength = v[i++]; p.burstWarm = v[i++];
    p.strokeAt = v[i++]; p.strokeLevel = v[i++]; p.strokePhase = v[i++];
    p.hold = v[i++]; p.holdPulse = v[i++];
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

// Diffraction spectrum, x in [0, 1]: red through violet, with a little white in it like real
// cilia, which never give pure spectral colour.
float3 spectrum(float x) {
    float3 c = float3(bump((x - 0.18) / 0.26) + 0.45 * bump((x - 0.98) / 0.14),
                      bump((x - 0.48) / 0.25),
                      bump((x - 0.78) / 0.25));
    return c * 0.9 + 0.08;
}

// Light from the combs at a point on the surface, in body coordinates (u.x, u.y across, u.z
// along the axis), plus the touch light at screen-frame point `sp` (points along, across).
float3 combs(float3 u, float2 sp, float facing, float front, thread const Params &P, thread float &canalOut) {
    float lam = atan2(u.y, u.x);
    float rho = length(u.xy);
    float h = u.z / P.a;  // -1 apical pole, +1 oral pole
    float stepA = TAU / P.rows;
    float s = (lam - P.spin) / stepA;
    float k = floor(s + 0.5);
    float dist = (s - k) * stepA * rho;  // points across the row
    float kk = k - P.rows * floor(k / P.rows);

    float tr = (h - P.rowStart) / (P.rowEnd - P.rowStart);
    float rowMask = smoothstep(0.0, 0.05, tr) * smoothstep(1.0, 0.9, tr);
    if (rowMask <= 0.0 && tr > 1.1) { canalOut = 0.0; return float3(0.0); }
    float cell = fract(tr * P.plates);
    // Plates widen toward the middle of the row, as on the real animal.
    float hw = P.c * P.plateWidth * (0.45 + 0.55 * bump(clamp(tr, 0.0, 1.0) * 2.0 - 1.0));
    hw = max(hw, 0.6);
    float across = abs(dist) / hw;
    float bar = exp(-sq((cell - 0.5) / 0.16));
    float plate = (bar * smoothstep(1.15, 0.5, across) + 0.22 * exp(-sq(across * 1.1))) * rowMask;
    float bloom = exp(-sq(abs(dist) / (hw * 2.6))) * rowMask;
    canalOut = exp(-sq(dist / (P.c * 0.028))) * smoothstep(-0.04, 0.04, tr) * smoothstep(1.06, 0.96, tr);

    // Touch: a ring of light running out from the touch point along the rows.
    float R = P.c;
    float d = length(sp - float2(P.burstAlong, P.burstAcross)) / R;
    float age = P.burstAge;
    float ring = exp(-sq((d - age * 2.4) / 0.28)) * exp(-age * 1.5) * P.burstStrength;
    float flash = exp(-sq(d / 0.45)) * exp(-age * 5.0) * P.burstStrength;

    // The metachronal wave: plates beat in sequence, apical to oral. Calm rows beat in step;
    // unease and a touch knock them out of step, and they find each other again.
    float desync = (P.unease * 1.1 + P.scatter * 1.3) * (hash11(kk + 3.1) - 0.5) * 2.0;
    float ph = tr * P.waves - P.combPhase + desync + kk * 0.07 - ring * 0.25;
    float fw = fract(ph);
    float crest = smoothstep(0.0, 0.22, fw) * smoothstep(0.62, 0.26, fw);
    crest *= crest;
    // Colour sweeps through the crest; viewing angle and position across the plate shift it.
    float x = fw / 0.62 + 0.18 * (dist / hw) + 0.2 * facing;
    // Valence opens the spectrum: content shows the whole rainbow, low shows only cold blue.
    x = mix(0.8, 0.5, P.valence) + (x - 0.5) * (0.4 + 0.75 * P.valence);
    float3 sc = mix(spectrum(fract(x)), float3(1.0), 0.18);
    float3 diff = sc * (crest * 1.9 * plate + crest * 0.6 * bloom) + float3(0.8, 0.88, 1.0) * 0.1 * plate;
    float c3 = crest * crest * crest;
    diff += float3(1.0) * c3 * c3 * bar * smoothstep(0.9, 0.0, across) * 0.8;
    float gate = 1.0 - step(hash11(kk * 7.3 + floor(P.time * 9.0)), P.unease * 0.55);
    float3 light = diff * P.combLight * gate;

    // Touch light on the rows: the ring in rainbow (warm gold after a hold), the stroke band in
    // one coherent rainbow across all rows, following the finger.
    float3 rc = mix(spectrum(fract(d * 0.7 - age * 1.2 + kk * 0.13)), float3(1.0, 0.72, 0.38), P.burstWarm);
    light += rc * (ring * 1.6 + flash * 0.9) * (plate * 2.2 + bloom * 0.9);
    float sb = exp(-sq((h - P.strokeAt) / 0.17)) * P.strokeLevel * front;
    float3 scol = spectrum(fract((h - P.strokeAt) * 1.6 + P.strokePhase));
    light += scol * sb * (plate * 2.4 + bloom * 1.0);
    // Held: every plate lifts together on the heartbeat, in warm light.
    light += float3(1.0, 0.75, 0.45) * P.hold * P.holdPulse * plate * 0.9;

    // Bioluminescence: asleep or at night the canals glow on their own, one slow band drifting
    // down each row in turn; a hard scare floods them blue-green.
    float band2 = fract(tr * 0.6 - P.breath / TAU * 0.5 - kk / P.rows);
    float pulse = exp(-sq((band2 - 0.5) / 0.09));
    float own = (P.sleeping * 0.9 + P.night * 0.3) * (0.06 + 0.94 * pulse) + P.flinch * P.flinch * 2.5;
    light += float3(0.25, 1.0, 0.78) * (canalOut * 0.9 + plate * 0.5 + bloom * 0.3) * own * rowMask;
    return light * P.maturity;
}

// Closed-form line integral of exp(-Q) through one organ, along the view ray at (w, |u1|).
float organ(thread const Organ &o, float qx, float w, float a, float c, float ct, float st, thread float &zq) {
    float X = sq((qx - o.mx) * o.isx);
    float by = (-st * w / c - o.my) * o.isy;
    float bz = (ct * w / a - o.mz) * o.isz;
    float cross = o.ky * bz - o.kz * by;
    float zs = -(o.ky * by + o.kz * bz) * o.invAlpha;
    zq = (ct * w + st * zs) / a;
    return o.norm * exp(-(X + cross * cross * o.invAlpha));
}

// Deep water: a vertical gradient and five soft shafts of light from far above. Their drifting
// positions and brightness are computed once per frame on the CPU.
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

}  // namespace

[[ stitchable ]] half4 creature(float2 pos, SwiftUI::Layer world, device const float *v, int count) {
    Params P = unpack(v);
    // The drawn world (premultiplied, mostly transparent) over the water.
    half4 drawn = world.sample(pos);
    float3 wat = water(pos, P);
    float3 bg = wat * (1.0 - float(drawn.a)) + float3(drawn.rgb);
    half4 behind = half4(half3(bg), 1.0h);
    float a = P.a, c = P.c;
    float2 p = pos - P.center;
    float ext = max(a * (1.0 + P.flare), c * (1.0 + P.flare + P.taper));
    if (dot(p, p) > sq(ext * 1.7)) { return behind; }

    // Breath and squash, then a slow gelatinous jiggle.
    p.x /= P.sx;
    p.y /= P.sy;
    float jt = P.time * (0.8 + 0.8 * P.arousal);
    p += c * 0.026 * P.jiggle * float2(sin(p.y / c * 2.7 + jt * 1.3 + P.jy), sin(p.x / c * 2.3 + jt * 1.1 + P.jz));

    float ct = P.ct, st = P.st;
    float w = p.x * P.ch + p.y * P.sh;      // along the axis, screen plane
    float u1 = -p.x * P.sh + p.y * P.ch;    // across
    float2 sp = float2(w, u1);

    // Shape: taper toward the apical end, lobes flaring at the oral end, a cleft between them.
    float wn = clamp(w * ct / a, -1.0, 1.0);
    float lobe = smoothstep(0.2, 1.0, wn);
    u1 /= 1.0 + P.taper * wn + P.flare * lobe;
    w /= 1.0 + 0.45 * P.flare * ct * smoothstep(0.0, 1.0, wn);
    w += P.cleft * a * ct * exp(-sq(u1 / (0.5 * c))) * smoothstep(0.3, 0.95, wn);

    float ic2 = 1.0 / (c * c), ia2 = 1.0 / (a * a);
    float A = ct * ct * ic2 + st * st * ia2;
    float B = 2.0 * w * st * ct * (ia2 - ic2);
    float C = u1 * u1 * ic2 + w * w * (st * st * ic2 + ct * ct * ia2) - 1.0;
    float fmin = C - B * B / (4.0 * A);
    float cover = clamp(-fmin * c * 0.5 + 0.5, 0.0, 1.0);

    float warm = 0.35 + 0.65 * P.warmth + 0.5 * P.hold;
    // Light thrown off the combs into the water: a faint corona whose colours turn with the wave.
    float outD = (sqrt(max(fmin + 1.0, 0.0)) - 1.0) * c;
    if (outD > c * 1.3) { return behind; }
    outD = max(outD, 0.0);
    float corona = exp(-outD / (c * 0.18)) * (0.25 + 0.75 * P.arousal) * (1.0 - P.sleeping) * (1.0 - 0.6 * P.unease) * P.maturity;
    float ang = atan2(p.y, p.x);
    float3 coronaC = spectrum(fract(ang / TAU * 2.0 - P.combPhase * 0.5 + P.spin));
    coronaC = mix(coronaC, float3(1.0, 0.7, 0.4), P.hold * 0.7);
    float3 outside = bg + coronaC * corona * (0.09 + 0.08 * P.hold * P.holdPulse) + P.hue0 * exp(-outD / (c * 0.45)) * 0.045 * warm;
    if (cover <= 0.0) { return half4(half3(outside), 1.0h); }

    float sq0 = sqrt(max(B * B - 4.0 * A * C, 0.0));
    float zf = (-B + sq0) / (2.0 * A);
    float zb = (-B - sq0) / (2.0 * A);

    float3 e1 = float3(-P.sh, P.ch, 0.0);
    float3 e2 = float3(-st * P.ch, -st * P.sh, ct);
    float3 ax = float3(ct * P.ch, ct * P.sh, st);
    float3 uf = float3(u1, -st * w + ct * zf, ct * w + st * zf);
    float3 ub = float3(u1, -st * w + ct * zb, ct * w + st * zb);
    float3 n = normalize(uf.x * ic2 * e1 + uf.y * ic2 * e2 + uf.z * ia2 * ax);
    float nz = clamp(n.z, 0.0, 1.0);
    float edge = 1.0 - nz;
    float e2v = edge * edge;

    // Glass: the world bent toward the middle like a lens, split into colour at the edge.
    float kr = c * 0.34 * edge * sqrt(sqrt(edge));
    float2 dir = n.xy;
    half4 s0 = world.sample(pos - dir * kr * 0.9);
    half4 s1 = world.sample(pos - dir * kr);
    half4 s2 = world.sample(pos - dir * kr * 1.12);
    float3 refr = float3(wat.r * (1.0 - float(s0.a)) + float(s0.r),
                         wat.g * (1.0 - float(s1.a)) + float(s1.g),
                         wat.b * (1.0 - float(s2.a)) + float(s2.b));
    float thick = (zf - zb) / (2.0 * c);
    float3 tint = mix(float3(1.0), mix(P.hue1, P.hue0, 0.5), 0.12 + 0.1 * P.warmth);
    float3 body = refr * tint * (1.0 - 0.15 * thick * P.milk) * 1.04;

    // Organs: pharynx (hue 0, ringed), stomach (hue 2), tentacle bulbs (hue 1, mirrored), and the
    // apical organ, a bead of light at the far pole.
    float qx = u1 / c, zq;
    float3 organs = P.hue0 * organ(P.organ[0], qx, w, a, c, ct, st, zq);
    organs *= 0.6 + 0.5 * sq(sin(zq * 26.0));
    organs += P.hue2 * 1.1 * organ(P.organ[1], qx, w, a, c, ct, st, zq);
    organs += P.hue1 * 0.9 * organ(P.organ[2], abs(qx), w, a, c, ct, st, zq);
    organs += float3(1.0, 0.97, 0.9) * (0.35 + 0.35 * P.curiosity) * organ(P.organ[3], qx, w, a, c, ct, st, zq);
    float pulse = 0.85 + 0.15 * sin(P.breath);
    organs *= P.organGain * pulse * (1.0 + 0.8 * P.hold * (0.5 + 0.5 * P.holdPulse));
    body += 1.0 - exp(-organs * 1.4);
    // Mesoglea: a ghost of milk that thickens inward; held, it warms from inside.
    body += mix(float3(0.7, 0.8, 0.95), P.hue0, 0.3) * thick * thick * (0.03 + 0.06 * P.milk) * (0.6 + 0.4 * P.glow);
    body += float3(1.0, 0.62, 0.32) * thick * P.hold * (0.06 + 0.12 * P.holdPulse);
    // Less mature: a simpler, cell-like body, lit evenly from within.
    body += P.hue0 * thick * thick * (1.0 - P.maturity) * 0.25;

    // Comb rows: the back ones seen dimly through the body, the front ones bright.
    float canalB, canalF;
    float3 back = combs(ub, sp, -nz, 0.0, P, canalB);
    float3 front = combs(uf, sp, nz, 1.0, P, canalF);
    float3 canalTint = mix(P.hue1, P.hue0, 0.4) * warm * P.maturity;
    body += back * 0.35 + canalTint * canalB * 0.05;
    body += front + canalTint * canalF * 0.1;

    // Surface: a cool sky reflection from above, and a fine bright rim.
    float sky = smoothstep(0.1, 0.9, -n.y) * e2v * sqrt(edge);
    body += float3(0.75, 0.85, 1.0) * sky * 0.22;
    float e8 = e2v * e2v; e8 *= e8;
    body += float3(0.9, 0.95, 1.0) * e8 * edge * 0.55;
    float3 H = normalize(float3(-0.4, -0.7, 1.6));
    body += pow(max(dot(n, H), 0.0), 400.0) * 0.6;

    return half4(half3(mix(outside, body, cover)), 1.0h);
}

// The unhatched egg: a clear sphere with a curled larva inside, its comb rows only a flicker of
// rainbow now and then, turning slowly as if asleep. `box` is the egg's frame.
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

        // The larva inside: a small round body turning about its axis, tipped and drifting.
        float rot = time * 0.25;
        float tip = 0.45 + 0.15 * sin(time * 0.3);
        float2 q = float2(p.x * cos(tip) + p.y * sin(tip), -p.x * sin(tip) + p.y * cos(tip));
        q -= float2(0.04 * sin(time * 0.4), 0.05 * cos(time * 0.33));
        float2 lr = float2(0.44, 0.52);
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
            // Eight rows as meridians; a rainbow packet runs down them now and then.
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
            // A warm seed of an organ, and the apical spark.
            larva += float3(1.0, 0.75, 0.55) * exp(-sq(length(q - float2(0.0, 0.08)) / 0.14)) * 0.35;
            larva += float3(1.0) * exp(-sq(length(q - float2(0.0, -0.46)) / 0.04)) * 0.9;
        }
        // Two tentacle buds curled against the larva.
        for (int s = -1; s <= 1; s += 2) {
            float2 b = q - float2(float(s) * 0.47, 0.12);
            float arc = abs(length(b) - 0.08);
            float side = smoothstep(-0.05, 0.05, b.y * float(s) + b.x * float(s));
            larva += float3(0.75, 0.9, 1.0) * exp(-sq(arc / 0.01)) * 0.3 * side;
        }
        float3 inside = shell + larva * (1.0 - 0.2 * lcover) + float3(0.5, 0.75, 1.0) * nz * 0.03;
        col = mix(col, inside, cover);
        alpha = max(alpha, cover * clamp(max(max(inside.r, inside.g), inside.b) * 1.5 + 0.12, 0.0, 1.0));
    }
    alpha = clamp(alpha, 0.0, 1.0);
    return half4(half3(col), half(alpha));
}
