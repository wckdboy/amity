// The body, drawn per pixel: a soft, domed, translucent creature seen through glass.
//
// Applied as a SwiftUI layer effect over the world, so it can bend the world behind it. Everything
// here is a view of the creature (app layer): it may use any math, and never feeds back into
// creature state. Parameters arrive packed in one float array; see `CreatureShader.parameters`.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace {

constant float TAU = 6.28318530718;

float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float noise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash21(i), hash21(i + float2(1, 0)), u.x),
               mix(hash21(i + float2(0, 1)), hash21(i + float2(1, 1)), u.x), u.y);
}

// Distance to the nearest cell wall in a slowly shifting Voronoi pattern: membranes.
float membranes(float2 p, float t) {
    float2 i = floor(p);
    float2 f = fract(p);
    float f1 = 8.0, f2 = 8.0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float2 g = float2(x, y);
            float2 o = float2(hash21(i + g), hash21(i + g + 17.3));
            o = 0.5 + 0.35 * sin(t * 0.25 + TAU * o);
            float dd = length(g + o - f);
            if (dd < f1) { f2 = f1; f1 = dd; } else if (dd < f2) { f2 = dd; }
        }
    }
    return f2 - f1;
}

float fbm(float2 p) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 4; i++) {
        v += a * noise(p);
        p = p * 2.03 + float2(1.7, 9.2);
        a *= 0.5;
    }
    return v;
}

// Thin-film interference: the oily rainbow on a soap bubble's rim.
float3 thinFilm(float x) {
    return 0.5 + 0.5 * cos(TAU * (x + float3(0.0, 0.33, 0.67)));
}

struct Params {
    float2 center;
    float radius, sx, sy, time;
    float3 hue0, hue1, hue2;
    float translucency, glow, wobble, roundness;
    float4 ripples;
    float arousal, valence, warmth, unease;
    float2 look;
    float open, sleeping, eyeSpacing, eyeSize, night, fatigue, flinch;
};

Params unpack(device const float *v) {
    Params p;
    p.center = float2(v[0], v[1]);
    p.radius = v[2]; p.sx = v[3]; p.sy = v[4]; p.time = v[5];
    p.hue0 = float3(v[6], v[7], v[8]);
    p.hue1 = float3(v[9], v[10], v[11]);
    p.hue2 = float3(v[12], v[13], v[14]);
    p.translucency = v[15]; p.glow = v[16]; p.wobble = v[17]; p.roundness = v[18];
    p.ripples = float4(v[19], v[20], v[21], v[22]);
    p.arousal = v[23]; p.valence = v[24]; p.warmth = v[25]; p.unease = v[26];
    p.look = float2(v[27], v[28]);
    p.open = v[29]; p.sleeping = v[30]; p.eyeSpacing = v[31]; p.eyeSize = v[32];
    p.night = v[33]; p.fatigue = v[34]; p.flinch = v[35];
    return p;
}

// The outline radius in a direction: a circle rippled by slow waves whose phases are genetic.
float outline(float angle, Params P) {
    float ripple = 0.0;
    for (int k = 0; k < 4; k++) {
        float f = float(k + 2);
        ripple += sin(angle * f + P.ripples[k] * TAU
                      + P.time * (0.3 + 0.25 * float(k)) * (0.5 + P.arousal)) / f;
    }
    return P.radius * (1.0 + (0.03 + 0.07 * P.wobble) * ripple * (1.4 - P.roundness));
}

}  // namespace

[[ stitchable ]] half4 creature(float2 pos, SwiftUI::Layer world, device const float *v, int count) {
    Params P = unpack(v);
    half4 behind = world.sample(pos);
    float3 bg = float3(behind.rgb);

    // Body space: centered, unsquashed.
    float2 q = pos - P.center;
    q.x /= P.sx;
    q.y /= P.sy;
    float len = length(q);
    float R = outline(atan2(q.y, q.x), P);
    float d = len - R;

    // Light it gives off: a halo that breathes with warmth.
    float glowAmount = (0.25 + 0.75 * P.glow) * (0.45 + 0.55 * P.warmth) * (P.night > 0.5 ? 1.2 : 1.0);
    float halo = exp(-max(d, 0.0) / (R * 0.55)) * glowAmount;
    float3 outside = bg + P.hue2 * halo * 0.22 + P.hue0 * halo * 0.08;
    if (d > R * 2.5) { return half4(half3(outside), 1.0h); }

    // A dome: height from the edge, normals from the dome.
    float2 u = q / R;
    float rr = clamp(len / R, 0.0, 1.0);
    float z = sqrt(max(1.0 - rr * rr, 0.0));
    float3 n = normalize(float3(u, z * 1.25));
    float3 L = normalize(float3(-0.45, -0.65, 0.62));
    float3 V = float3(0, 0, 1);
    float diffuse = max(dot(n, L), 0.0);
    float fresnel = pow(1.0 - z, 2.6);

    // Glass: the world behind, bent outward by the dome and tinted by the skin.
    float2 bent = pos + u * R * 0.22 * (1.0 - z) * P.sy;
    float3 refracted = float3(world.sample(bent).rgb);

    // Flesh: a bright core fading to a deep edge, like light through jelly.
    float core = pow(z, 1.3);
    float3 flesh = mix(P.hue1 * 0.55, P.hue0 * 1.1, core);
    flesh *= 0.6 + 0.5 * diffuse;

    // Organelles: slow, drifting inner texture.
    float2 drift = float2(P.time * 0.035, -P.time * 0.025);
    float tissue = fbm(u * 1.5 + drift + P.ripples.xy * 7.0);
    flesh *= 0.82 + 0.36 * tissue;
    // Cells: faint membranes, seen deeper toward the middle, shifting as it lives.
    float2 cellSpace = (u / (0.6 + 0.4 * z)) * 2.3 + P.ripples.zw * 11.0;
    float wall = smoothstep(0.22, 0.0, membranes(cellSpace, P.time));
    flesh += mix(P.hue2, P.hue0, 0.5) * wall * wall * 0.07 * z;
    // Motes suspended inside, drifting slowly.
    for (int m = 0; m < 7; m++) {
        float fm = float(m);
        float2 mp = float2(sin(P.time * 0.07 * (1.0 + 0.3 * fm) + fm * 2.1),
                           cos(P.time * 0.05 * (1.0 + 0.2 * fm) + fm * 1.3)) * (0.25 + 0.08 * fm) * 0.9;
        float md = length(u - mp) / (0.03 + 0.012 * fract(fm * 0.37));
        flesh += mix(P.hue0, float3(1.0), 0.5) * exp(-md * md) * 0.25 * z;
    }

    // Inner light: the core glows with warmth, a little brighter when content.
    float inner = exp(-rr * rr * 2.6) * (0.18 + 0.42 * P.glow) * (0.5 + 0.5 * P.warmth + 0.3 * P.valence);
    flesh += mix(P.hue0, float3(1.0, 0.95, 0.85), 0.35) * inner * 0.55;

    // Translucency: thin at the edge, so the world shows through.
    float see = clamp((0.25 + P.translucency * 0.75) * (1.0 - core), 0.0, 0.9);
    float3 body = mix(flesh, refracted * (0.6 + 0.4 * P.hue0) + flesh * 0.25, see);

    // Bioluminescent spots: four, placed by the genome, pulsing with arousal and mood.
    for (int i = 0; i < 4; i++) {
        float a = P.ripples[i] * TAU;
        float dist = 0.25 + 0.38 * float(i % 2);
        float2 s = float2(cos(a) * dist, sin(a) * dist * 0.8 + 0.18);
        float pulse = 0.5 + 0.5 * sin(P.time * (0.6 + P.arousal * 2.0) + P.ripples[i] * 6.0);
        float sd = length(u - s) / (0.055 + 0.035 * pulse);
        body += P.hue2 * exp(-sd * sd) * (0.15 + 0.5 * P.valence) * (0.5 + 0.7 * pulse) * z;
    }

    // Rim: a soap-film shimmer and a cool backlight.
    float3 film = thinFilm(fresnel * 1.6 + P.time * 0.015 + P.ripples.x);
    // Deep, cool edge around a warm core: light travels further through the rim.
    body = mix(body, body * 0.45 + P.hue1 * 0.4, smoothstep(0.5, 1.0, rr) * 0.65);
    float rim = pow(1.0 - z, 4.5);
    body += film * rim * 0.35;
    body += P.hue2 * rim * 0.4;

    // Wet highlights: a sharp glint and a broad sheen.
    float3 H = normalize(L + V);
    float nh = max(dot(n, H), 0.0);
    body += float3(1.0) * (pow(nh, 220.0) * 0.6 + pow(nh, 18.0) * 0.04);

    // Eyes: wet, dark and set into the body, so they look back.
    float spacing = (0.28 + 0.2 * P.eyeSpacing);
    float eyeR = (0.12 + 0.1 * P.eyeSize) * (1.0 + 0.2 * P.unease);
    for (int side = -1; side <= 1; side += 2) {
        float2 ec = float2(float(side) * spacing + P.look.x * 0.06, -0.12 + P.look.y * 0.05);
        float2 e = (u - ec) / eyeR;
        float ed = length(e);
        // A soft socket around each eye gives depth.
        if (P.sleeping < 0.5) {
            body *= 1.0 - 0.22 * exp(-pow(max(ed - 0.95, 0.0) * 3.0, 2.0)) * smoothstep(0.7, 1.05, ed);
        } else {
            // Closed: a soft, slightly smiling crease.
            float crease = abs(e.y - 0.18 * (1.0 - e.x * e.x) * 1.0 - 0.05);
            float w = smoothstep(0.12, 0.0, crease) * smoothstep(1.0, 0.75, abs(e.x));
            body = mix(body, body * 0.35, w * 0.8);
            continue;
        }
        float open = max(P.open, 0.06);
        // The lid closes from the top: visible only below the lid line.
        float lid = -1.0 + 2.0 * (1.0 - open);
        float visible = smoothstep(lid - 0.06, lid + 0.06, e.y) * smoothstep(1.02, 0.94, ed);
        if (visible <= 0.0) { continue; }
        float ez = sqrt(max(1.0 - ed * ed, 0.0));
        float3 en = normalize(float3(e, ez));
        // Deep iris tinted by its second hue, with a faint ring of light.
        float fibres = 0.94 + 0.06 * sin(atan2(e.y, e.x) * 22.0 + P.ripples.y * 30.0);
        float3 iris = mix(P.hue1 * 0.3 + P.hue0 * 0.12, float3(0.02, 0.02, 0.03), smoothstep(0.55, 1.0, ed)) * fibres;
        iris += P.hue0 * 0.22 * exp(-pow((ed - 0.6) * 8.0, 2.0));
        // Pupil widens when uneasy and in the dark.
        float pupil = 0.42 + 0.18 * P.unease + 0.1 * P.night;
        iris *= mix(0.04, 1.0, smoothstep(pupil - 0.05, pupil + 0.05, ed));
        float3 eh = normalize(L + V);
        float glint = pow(max(dot(en, eh), 0.0), 140.0) * 1.4;
        float2 g2 = e - float2(0.32, 0.36);
        glint += exp(-dot(g2, g2) * 140.0) * 0.55;
        float3 eye = iris + float3(1.0) * glint + float3(0.6, 0.7, 0.9) * pow(1.0 - ez, 3.0) * 0.12;
        body = mix(body, eye, visible);
        // Lid edge catches a little light.
        body += P.hue0 * 0.25 * exp(-pow((e.y - lid) * 18.0, 2.0)) * step(ed, 1.0) * step(0.08, 1.0 - open);
    }

    // Night: dimmer, cooler, but its own light carries.
    if (P.night > 0.5) { body = body * 0.85 + P.hue2 * inner * 0.15; }

    float edge = smoothstep(1.2, -1.2, d);
    float3 color = mix(outside, body, edge);
    return half4(half3(color), 1.0h);
}
