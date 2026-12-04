// The unhatched egg on the hatch screen: a SwiftUI color effect, separate from the 3D renderer.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace {

constant float TAU = 6.28318530718;

float sq(float x) { return x * x; }
float bump(float x) { return max(1.0 - x * x, 0.0); }

float3 spectrum(float x) {
    float3 c = float3(bump((x - 0.18) / 0.26) + 0.45 * bump((x - 0.98) / 0.14),
                      bump((x - 0.48) / 0.25),
                      bump((x - 0.78) / 0.25));
    return c * 0.9 + 0.08;
}

}  // namespace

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
