// Phren's 3D renderer: deep water, a seabed with caustics and the things it made, marine snow,
// tentacles and oral arms, and the jellyfish itself as real translucent geometry, lit in HDR and
// finished with bloom, depth of field, tonemapping, grain and a vignette.
//
// Passes (see Renderer.swift): scene (water, seabed, traces, snow, ribbons, bell back faces)
// into an HDR target; jelly (the scene copied, then bell front faces and the planula refracting
// it, then sparks) into a 4x MSAA target resolved to HDR; bloom down and up; composite with depth
// of field and tonemapping into LDR; MetalFX upscale; present with grain.

#include <metal_stdlib>
using namespace metal;

constant float TAU = 6.28318530718;

struct Uniforms {
    float4x4 viewProj;
    float4x4 invViewProj;
    float4x4 view;
    float4x4 bellModel;
    float4 camPos;      // xyz, time
    float4 screen;      // w, h, 1/w, 1/h
    float4 lightDir;
    float4 fog;
    float4 waterTop;
    float4 waterBottom;
    float4 hue0, hue1, hue2;
    float4 bellA;       // R, H, cut, phiMax
    float4 bellB;       // innerR, innerH, innerPhiMax, jiggle
    float4 bellC;       // contraction, arms, web, scallops
    float4 bellD;       // scallopDepth, canals, branched, canalLevel
    float4 bellE;       // marginLevel, gonadLevel, gonadShape, gonadSize
    float4 mood;        // iridescence, light, valence, unease
    float4 mood2;       // scatter, sleeping, night, flinch
    float4 mood3;       // warmth, arousal, curiosity, glow
    float4 mood4;       // milk, patina, planula weight, cilia phase
    float4 burst;       // object xyz, age
    float4 touch;       // strength, warm, strokeAt, strokeLevel
    float4 touch2;      // strokePhase, hold, maturity, squash
    float4 planula;     // half-length, radius, spin, 0
    float4 dof;         // focus, range, max blur, 0
    float4 post;        // bloom, exposure, grain, vignette
    float4 seabed;      // y, caustics, render scale, ripple
    float4 worldA;      // clarity, nutrients, light, season
    float4 worldB;      // winter, ripple, 0, 0
    float4 look;        // pigment, iridescence, softness, gonad lobes
    float4 slosh;       // water offset x, y, turbulence, loudness
    float4 creatureLight;   // world xyz, intensity
    float4 creatureColor;   // rgb, range
    float4 floraLights[6];  // world xyz, intensity
    float4 floraColors[6];  // rgb, range
    float4 flow;            // wake, vortex, vortex age, drift
    float4 wakeAxis;        // direction behind the bell, bell radius
    float4 vortex;          // world xyz of the last touch
    float4 surface;         // y, grid origin x, origin z, size
    float4 daylight;        // light, dark
    float4 bellGlow;        // the bell's milky lantern glow
    float4 rimColor;        // its hot rim
    float4 armGlow;         // the oral-arm curtain
    float4 threadColor;     // the tentacles
};

// The room (Room.metal, RoomInput in Renderer.swift). Must match `RoomUniforms` in Renderer.swift.
struct RoomUniforms {
    float4 mode;     // in room (0..1), pour level, camera is YCbCr, has depth
    float4 image0;   // view uv -> image uv: a, c, tx
    float4 image1;   // b, d, ty
    float4 projZ;    // proj[2][2], proj[3][2], metres per body unit, has environment
    float4 ambient;  // white balance rgb, ambient light (0 dark .. 1 bright)
    float4 splash;   // light splash strength, contact shadow strength, caustic time, 0
};

// In the room, whether a fragment is behind something real (the LiDAR depth written in the scene
// pass): furniture, walls and hands hide it.
bool hiddenByRoom(float4 pos, constant Uniforms &U, constant RoomUniforms &R, depth2d<float> roomZ) {
    if (R.mode.x < 0.5) { return false; }
    constexpr sampler pt(filter::nearest, address::clamp_to_edge);
    float z = roomZ.sample(pt, pos.xy * U.screen.zw);
    return pos.z > z + 0.0004;
}

// MARK: Helpers

float sq(float x) { return x * x; }
float bump(float x) { return max(1.0 - x * x, 0.0); }
float hash11(float x) { return fract(sin(x * 127.1 + 311.7) * 43758.5453); }
float hash21(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }

float3 spectrum(float x) {
    float3 c = float3(bump((x - 0.18) / 0.26) + 0.45 * bump((x - 0.98) / 0.14),
                      bump((x - 0.48) / 0.25),
                      bump((x - 0.78) / 0.25));
    return c * 0.9 + 0.08;
}

// Thin-film interference for a film `d` nanometres thick seen at cos(angle) `c`: the colours of a
// soap bubble or a comb plate.
float3 thinFilm(float d, float c) {
    float3 lambda = float3(650.0, 532.0, 450.0);
    float opd = 2.0 * 1.36 * d * sqrt(max(1.0 - (1.0 - c * c) / (1.36 * 1.36), 0.0));
    return 0.5 + 0.5 * cos(TAU * opd / lambda);
}

float3 fogged(float3 c, float dist, constant Uniforms &U) {
    float f = 1.0 - exp(-dist * U.fog.w);
    return mix(c, U.fog.rgb, f);
}

// The water seen along a direction: lighter toward the surface, a soft sun glow from above.
float3 environment(float3 d, constant Uniforms &U) {
    float3 c = mix(U.waterBottom.rgb, U.waterTop.rgb, smoothstep(-0.7, 0.9, d.y));
    float s = max(dot(d, U.lightDir.xyz), 0.0);
    c += U.waterTop.rgb * 0.8 * pow(s, 6.0) + float3(0.6, 0.8, 1.0) * 0.3 * pow(s, 120.0);
    return c;
}

// Light from the creature and the glowing flora reaching point `p` with normal `n` (zero normal:
// a particle, lit from every side). Soft falloff, wrapped diffuse.
float3 livingLight(float3 p, float3 n, constant Uniforms &U) {
    float3 sum = float3(0.0);
    float3 d = U.creatureLight.xyz - p;
    float r = U.creatureColor.w;
    float fall = 1.0 / (1.0 + dot(d, d) / (r * r) * 4.0);
    float wrap = length(n) > 0.0 ? saturate(dot(n, normalize(d)) * 0.6 + 0.4) : 1.0;
    sum += U.creatureColor.rgb * U.creatureLight.w * fall * wrap;
    for (int i = 0; i < 6; i++) {
        float3 df = U.floraLights[i].xyz - p;
        float rf = U.floraColors[i].w;
        float ff = 1.0 / (1.0 + dot(df, df) / (rf * rf) * 4.0);
        sum += U.floraColors[i].rgb * U.floraLights[i].w * ff;
    }
    return sum;
}

// The surface's height at world (x, z), from the wave simulation.
float surfaceHeight(texture2d<float> h, float2 xz, constant Uniforms &U) {
    constexpr sampler rep(filter::linear, address::repeat);
    float2 uv = (xz - U.surface.yz) / U.surface.w;
    return h.sample(rep, uv).r;
}

// Gradient and curvature of the surface at `xz`: where the surface curves inward, it focuses
// light into a caustic below.
float3 surfaceShape(texture2d<float> h, float2 xz, constant Uniforms &U) {
    float e = U.surface.w / 64.0;
    float c = surfaceHeight(h, xz, U);
    float l = surfaceHeight(h, xz - float2(e, 0.0), U), r = surfaceHeight(h, xz + float2(e, 0.0), U);
    float d = surfaceHeight(h, xz - float2(0.0, e), U), u = surfaceHeight(h, xz + float2(0.0, e), U);
    return float3((r - l) / (2.0 * e), (u - d) / (2.0 * e), (l + r + d + u - 4.0 * c) / (e * e));
}

// Snow drifts on a slow curling current, is pushed back by the jet wake after each pulse, and
// swirls round a touch. `Flow.offset` in Flora.swift is the same wake and vortex.
float3 snowFlow(float3 p, constant Uniforms &U) {
    float t = U.camPos.w;
    float3 drift = float3(sin(p.y * 0.6 + t * 0.11) + 0.5 * sin(p.z * 1.3 - t * 0.07),
                          0.5 * sin(p.z * 0.5 + t * 0.09),
                          sin(p.x * 0.55 - t * 0.1) + 0.5 * sin(p.y * 1.1 + t * 0.05)) * U.flow.w;
    float3 axis = U.wakeAxis.xyz;
    float R = U.wakeAxis.w;
    float3 rel = p - U.creatureLight.xyz;
    float along = dot(rel, axis);
    float3 across = rel - axis * along;
    float side = exp(-dot(across, across) / sq(R * 1.4));
    float ahead = saturate((along + R * 0.2) / (R * 1.2));
    float fade = exp(-max(along, 0.0) / (R * 5.0));
    float3 wake = axis * (U.flow.x * side * ahead * fade * R * 0.8);
    float3 rv = p - U.vortex.xyz;
    float3 viewAxis = normalize(U.creatureLight.xyz - U.camPos.xyz);
    float3 swirl = cross(viewAxis, rv) * (U.flow.y * exp(-dot(rv, rv) / 0.8)) * 0.8;
    return drift + wake + swirl;
}

struct FullscreenOut {
    float4 position [[position]];
    float2 uv;
};

vertex FullscreenOut fullscreenVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    FullscreenOut o;
    o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

// MARK: Water, light shafts and seabed

// Caustics: light focused by the rippling surface, a net of bright lines drifting on the sand.
float caustic(float2 p, float t) {
    float2 q = p * 1.7;
    for (int i = 0; i < 3; i++) {
        float fi = float(i);
        q += float2(sin(q.y * 1.3 + t * 0.55 + fi * 1.7), cos(q.x * 1.1 - t * 0.47 + fi * 2.3)) * 0.55;
    }
    float v = abs(sin(q.x) + sin(q.y) + 0.6 * sin((q.x + q.y) * 0.7));
    return exp(-v * v * 6.0);
}

// Light shafts: brightness of the light reaching point `p`, from a rippled surface above.
float shafts(float3 p, constant Uniforms &U) {
    float3 L = U.lightDir.xyz;
    float surface = 7.0;
    float2 s = p.xz + L.xz * (surface - p.y) / max(L.y, 0.2);
    float t = U.camPos.w;
    float r = U.seabed.w;
    float a = sin(s.x * 1.4 + t * (0.08 + 0.4 * r) + sin(s.y * 0.5 + t * r) * 1.5) * sin(s.y * 1.1 - t * 0.06 + sin(s.x * 0.4));
    float beam = pow(saturate(0.5 + 0.5 * a), 7.0);
    return beam * exp(-(surface - p.y) * 0.09);
}

struct BackgroundOut {
    float4 color [[color(0)]];
    float depth [[depth(any)]];
};

fragment BackgroundOut backgroundFragment(FullscreenOut in [[stage_in]], constant Uniforms &U [[buffer(0)]],
                                          texture2d<float> waves [[texture(0)]]) {
    float2 ndc = float2(in.uv.x * 2.0 - 1.0, 1.0 - in.uv.y * 2.0);
    float4 a = U.invViewProj * float4(ndc, 0.0, 1.0);
    float4 b = U.invViewProj * float4(ndc, 1.0, 1.0);
    float3 ro = a.xyz / a.w;
    float3 rd = normalize(b.xyz / b.w - ro);

    float3 col = environment(rd, U);
    float hitT = 40.0;
    float depthOut = 1.0;
    float seaY = U.seabed.x;
    if (rd.y < -0.001) {
        float t = (seaY - ro.y) / rd.y;
        if (t > 0.0 && t < 40.0) {
            hitT = t;
            float3 p = ro + rd * t;
            float2 g = p.xz;
            // Sand: dim, softly rippled, with caustics drifting over it.
            float ripple = 0.5 + 0.5 * sin(g.x * 3.1 + sin(g.y * 1.7) * 2.0) * sin(g.y * 2.3);
            float3 sand = (U.waterTop.rgb * 0.6 + float3(0.004, 0.0045, 0.005)) * (0.75 + 0.25 * ripple);
            // Caustics: light focused by the surface far above. Follow the light up to the
            // surface; its ripples bend the pattern and, where it curves inward, focus it brighter.
            float3 L = U.lightDir.xyz;
            float2 above = g + L.xz * (U.surface.x - seaY) / max(L.y, 0.2);
            float3 shape = surfaceShape(waves, above, U);
            float2 bent = g + shape.xy * 2.2 + U.slosh.xy * 0.3;
            float ct = U.camPos.w * (1.0 + 1.5 * U.seabed.w);
            float c = caustic(bent, ct) * 0.7 + caustic(bent * 1.9 + 3.1, ct * 1.3) * 0.35;
            c *= 1.0 + 0.8 * U.seabed.w;
            c += saturate(-shape.z * 0.35) * 1.5;
            float day = U.daylight.x;
            sand += mix(float3(0.45, 0.8, 1.0), U.hue1.rgb, 0.3) * c * 0.06 * U.seabed.y * day;
            // Its own light, and the flora's, on the sand.
            sand += livingLight(p, float3(0.0, 1.0, 0.0), U) * float3(0.07, 0.065, 0.06);
            // The floor fades into the dark a few metres off: no horizon.
            col = mix(col, fogged(sand, t, U), exp(-max(t - 4.0, 0.0) * 0.18));
            float4 clip = U.viewProj * float4(p, 1.0);
            depthOut = clip.z / clip.w;
        }
    }
    // The surface from below: from down here it is mostly a dark mirror; it shimmers where the
    // ripples curve, and glints where a wave tilts toward the light. Only in daylight.
    if (rd.y > 0.02) {
        float ts = (U.surface.x - ro.y) / rd.y;
        if (ts > 0.0) {
            float3 ps = ro + rd * ts;
            float3 shape = surfaceShape(waves, ps.xz, U);
            float3 n = normalize(float3(-shape.x * 0.35, 1.0, -shape.y * 0.35));
            float day = U.daylight.x;
            float shimmer = 0.5 + 0.5 * sin(ps.x * 2.1 + U.camPos.w * 0.4) * sin(ps.z * 1.7 - U.camPos.w * 0.3);
            float3 under = U.waterTop.rgb * (2.2 + 1.2 * shimmer) * day;
            under += U.waterTop.rgb * saturate(-shape.z * 0.25) * 4.0 * day;
            float glint = pow(saturate(dot(n, normalize(U.lightDir.xyz - rd))), 600.0);
            under += float3(0.9, 0.95, 1.0) * glint * 0.8 * day;
            under += livingLight(ps, float3(0.0, -1.0, 0.0), U) * 0.01;
            float f = exp(-ts * U.fog.w * 0.2) * smoothstep(0.02, 0.35, rd.y);
            col = mix(col, under, f);
            hitT = min(hitT, ts);
        }
    }
    // God rays: a short jittered march through the water toward what the ray hits.
    float steps = 7.0;
    float end = min(hitT, 18.0);
    float j = hash21(in.position.xy + fract(U.camPos.w) * 61.0);
    float acc = 0.0;
    for (int i = 0; i < 7; i++) {
        float tt = (float(i) + j) / steps * end;
        float3 p = ro + rd * tt;
        acc += shafts(p, U) * exp(-tt * 0.07);
    }
    float dayRays = U.daylight.x * U.daylight.x;
    col += (U.waterTop.rgb * 2.5 + float3(0.008, 0.016, 0.018)) * acc / steps * end * 0.14 * U.lightDir.w * dayRays;
    // A faint haze of its own light in the water around it.
    float3 toC = U.creatureLight.xyz - ro;
    float tc = max(dot(toC, rd), 0.0);
    float3 closest = ro + rd * min(tc, hitT);
    float3 dc = U.creatureLight.xyz - closest;
    float haze = U.creatureLight.w / (1.0 + dot(dc, dc) * 6.0);
    col += U.creatureColor.rgb * haze * 0.035;

    BackgroundOut o;
    o.color = float4(col, 1.0);
    o.depth = depthOut;
    return o;
}

// MARK: Things it made: glass beads and woven rings on the seabed

struct ObjectInstance {
    float4x4 model;
    float4 color;    // rgb, kind (0 bead, 1 ring)
    float4 params;   // phase, age fade, 0, 0
};

struct ObjectOut {
    float4 position [[position]];
    float3 world;
    float3 normal;
    float3 local;
    float4 color;
    float4 params;
};

vertex ObjectOut objectVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                              const device float4 *verts [[buffer(0)]],
                              const device ObjectInstance *inst [[buffer(1)]],
                              constant Uniforms &U [[buffer(2)]]) {
    float4 p = verts[vid * 2];
    float4 n = verts[vid * 2 + 1];
    ObjectInstance I = inst[iid];
    float4 w = I.model * float4(p.xyz, 1.0);
    ObjectOut o;
    o.position = U.viewProj * w;
    o.world = w.xyz;
    o.normal = normalize((I.model * float4(n.xyz, 0.0)).xyz);
    o.local = p.xyz;
    o.color = I.color;
    o.params = I.params;
    return o;
}

fragment float4 objectFragment(ObjectOut in [[stage_in]], constant Uniforms &U [[buffer(0)]]) {
    float3 V = normalize(U.camPos.xyz - in.world);
    float3 N = normalize(in.normal);
    float nv = saturate(dot(N, V));
    float fres = 0.04 + 0.96 * pow(1.0 - nv, 5.0);
    float3 hue = in.color.rgb;
    float3 c;
    if (in.color.w < 0.5) {
        // A glass bead: dark glass, a glowing seed, a rim of sky, a sliver of spectrum.
        float seed = pow(nv, 5.0);
        c = hue * 0.06 + hue * seed * 1.6;
        c += environment(reflect(-V, N), U) * fres * 3.0;
        float ang = atan2(in.local.z, in.local.x);
        c += spectrum(fract(ang / TAU + U.camPos.w * 0.05 + in.params.x)) * pow(1.0 - nv, 3.0) * 0.6;
    } else {
        // A woven ring of shed tentacle: fine glowing threads.
        float weave = 0.5 + 0.5 * sin(atan2(in.local.z, in.local.x) * 40.0 + in.local.y * 30.0);
        c = hue * (0.25 + 0.9 * weave) + float3(1.0) * fres * 0.5;
    }
    c += livingLight(in.world, N, U) * hue * 0.25;
    c *= in.params.y;
    c = fogged(c, length(U.camPos.xyz - in.world), U);
    return float4(c, 1.0);
}

// MARK: Marine snow, sparks and flecks: instanced billboards with depth

struct ParticleOut {
    float4 position [[position]];
    float2 q;
    float4 color;
};

// Snow: positions come from the instance index and time, nothing from the CPU.
vertex ParticleOut snowVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant Uniforms &U [[buffer(0)]]) {
    float fi = float(iid);
    float t = U.camPos.w;
    float3 p = float3(hash11(fi * 1.3) * 14.0 - 7.0, hash11(fi * 2.7) * 13.0 - 6.0, hash11(fi * 4.1) * 16.0 - 11.0);
    float speed = 0.02 + 0.05 * hash11(fi * 5.9);
    p.y = fract((p.y + 6.0 - t * speed) / 13.0) * 13.0 - 6.0;
    p.x += sin(t * 0.07 + fi) * 0.3;
    // Tilted, the water carries the snow; shaken, it swirls.
    p.xy += U.slosh.xy * (0.6 + 0.8 * hash11(fi * 3.3));
    p += snowFlow(p, U);
    p += float3(sin(t * 3.1 + fi), sin(t * 2.7 + fi * 1.3), sin(t * 2.3 + fi * 0.7)) * U.slosh.z * 0.35;
    float3 toCam = U.camPos.xyz - p;
    float dist = length(toCam);
    // Out of focus, a flake opens into a dim disc.
    float coc = saturate(abs(dist - U.dof.x) / (U.dof.y * 4.0));
    float size = (0.012 + 0.012 * hash11(fi * 7.7)) * (1.0 + coc * 5.0);
    float3 right = normalize(float3(U.view[0][0], U.view[1][0], U.view[2][0]));
    float3 up = normalize(float3(U.view[0][1], U.view[1][1], U.view[2][1]));
    float2 corner = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
    float3 w = p + (right * corner.x + up * corner.y) * size;
    ParticleOut o;
    o.position = U.viewProj * float4(w, 1.0);
    o.q = corner;
    float a = (0.35 + 0.4 * hash11(fi * 9.1)) / (1.0 + coc * 6.0) * exp(-dist * 0.05);
    // Lit by daylight from above, and by the creature and flora when it passes near.
    float3 lit = mix(float3(0.75, 0.85, 1.0), U.hue1.rgb, 0.2) * 0.16 * (0.2 + 0.8 * U.daylight.x);
    lit += livingLight(p, float3(0.0), U) * (0.5 + 1.5 * U.daylight.y);
    o.color = float4(lit * a, 0.0);
    return o;
}

struct SparkInstance {
    float4 position;   // xyz, size
    float4 color;      // rgb (premultiplied intensity), streak
    float4 velocity;   // xyz, 0
};

vertex ParticleOut sparkVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                               const device SparkInstance *sp [[buffer(0)]],
                               constant Uniforms &U [[buffer(1)]]) {
    SparkInstance s = sp[iid];
    float3 right = normalize(float3(U.view[0][0], U.view[1][0], U.view[2][0]));
    float3 up = normalize(float3(U.view[0][1], U.view[1][1], U.view[2][1]));
    float2 corner = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
    float3 w = s.position.xyz + (right * corner.x + up * corner.y) * s.position.w;
    ParticleOut o;
    o.position = U.viewProj * float4(w, 1.0);
    o.q = corner;
    o.color = s.color;
    return o;
}

// Sparks in the jelly pass: like any particle, but hidden behind real things in the room.
fragment float4 sparkFragment(ParticleOut in [[stage_in]], constant Uniforms &U [[buffer(0)]],
                              constant RoomUniforms &RM [[buffer(2)]], depth2d<float> roomZ [[texture(1)]]) {
    if (hiddenByRoom(in.position, U, RM, roomZ)) { discard_fragment(); }
    float r2 = dot(in.q, in.q);
    if (r2 > 1.0) { discard_fragment(); }
    float core = exp(-r2 * 9.0);
    float halo = (1.0 - r2) * 0.35;
    return float4(in.color.rgb * (core * 2.0 + halo), 0.0);
}

fragment float4 particleFragment(ParticleOut in [[stage_in]]) {
    float r2 = dot(in.q, in.q);
    if (r2 > 1.0) { discard_fragment(); }
    float core = exp(-r2 * 9.0);
    float halo = (1.0 - r2) * 0.35;
    return float4(in.color.rgb * (core * 2.0 + halo), 0.0);
}

// MARK: Tentacles and oral arms: camera-facing ribbons built on the CPU each frame

struct RibbonVertex {
    float4 center;     // xyz, across (-1 or 1)
    float4 side;       // half-width vector
    float4 data;       // along (0..1), kind (0 tentacle, 1 oral arm, 2 flora), id, alpha
    float4 color;      // rgb, glow
};

struct RibbonOut {
    float4 position [[position]];
    float3 world;
    float across;
    float along;
    float kind;
    float id;
    float alpha;
    float4 color;
};

// Ribbons are at least a pixel and a half wide on screen; thinner ones are widened and fade by
// how much of that pixel they would cover, so a thread stays continuous instead of breaking into
// dashes.
vertex RibbonOut ribbonVertex(uint vid [[vertex_id]], const device RibbonVertex *v [[buffer(0)]],
                              constant Uniforms &U [[buffer(1)]]) {
    RibbonVertex r = v[vid];
    float3 c = r.center.xyz;
    float4 cc = U.viewProj * float4(c, 1.0);
    float4 cs = U.viewProj * float4(c + r.side.xyz, 1.0);
    float2 pc = cc.xy / cc.w * 0.5 * U.screen.xy, ps = cs.xy / cs.w * 0.5 * U.screen.xy;
    float halfPx = length(ps - pc);
    float minHalf = 0.75;
    float k = max(minHalf / max(halfPx, 1e-4), 1.0);
    float3 w = c + r.side.xyz * r.center.w * k;
    RibbonOut o;
    o.position = U.viewProj * float4(w, 1.0);
    o.world = w;
    o.across = r.center.w;
    o.along = r.data.x;
    o.kind = r.data.y;
    o.id = r.data.z;
    o.alpha = r.data.w / k;
    o.color = r.color;
    return o;
}

// A dream glowing down through the oral arms (defined with the dreams, below).
struct ExpressionLight;
float3 dreamCurtain(float3 c, float along, float across, float id, constant Uniforms &U, constant ExpressionLight &X);

fragment float4 ribbonFragment(RibbonOut in [[stage_in]], constant Uniforms &U [[buffer(0)]],
                               constant ExpressionLight &X [[buffer(1)]]) {
    float a = abs(in.across);
    float t = U.camPos.w;
    float dist = length(U.camPos.xyz - in.world);
    if (in.kind < 0.5) {
        // A tentacle: a thin thread glowing in the rim's hot colour, additive.
        float core = exp(-a * a * 3.0);
        float3 c = in.color.rgb * core * (1.6 - 1.0 * in.along);
        c = fogged(c, dist, U) * in.alpha * (1.0 - 0.55 * in.along);
        return float4(c, 0.0);
    }
    if (in.kind < 1.5) {
        // An oral arm: folds of translucent tissue glowing from within, brightest along the
        // middle and at the ruffled edges, lit from above, fading toward the tips.
        // Soft volume: a glowing core across the width, a gently brighter frilled edge, and slow
        // cloud-like variation along it (low frequency, so it never bands).
        // Each arm is a core (id a multiple of 5) and four wings (`fillRibbons`). A wing's edge
        // is cut into small crinkled lobes along its length, brightest just inside the cut, with
        // fine folds running across it: lace, not a band.
        bool core = fmod(in.id + 0.5, 5.0) < 1.0;
        float fr = 0.6 * sin(in.along * 31.0 + in.id * 3.1 + t * 0.4) + 0.4 * sin(in.along * 73.0 + in.id * 1.7 - t * 0.3);
        float lim = core ? 1.0 : 0.72 + 0.26 * fr;
        float aa = fwidth(a) * 1.5 + 0.01;
        float inside = 1.0 - smoothstep(lim - aa, lim, a);
        float edge = smoothstep(lim - 0.4, lim - 0.04, a) * inside;
        float centre = exp(-a * a * 2.5);
        float fold = 0.5 + 0.5 * sin(in.along * 45.0 + a * 5.0 + in.id * 2.3);
        fold = fold * fold * fold * inside * (core ? 0.0 : 1.0);
        float cloud = 0.75 + 0.25 * sin(in.along * 7.0 + in.id * 2.1) * sin(in.along * 4.3 - in.id * 1.3);
        float top = 1.0 - 0.55 * in.along;
        float coreGain = core ? 1.3 : 1.0;
        float3 c = in.color.rgb * (0.4 * centre * coreGain + 0.9 * edge + 0.3 * fold) * cloud * top;
        c += in.color.rgb * exp(-sq(in.along / 0.3)) * 0.6 * centre;
        float alpha = (0.06 * centre + 0.22 * edge + 0.06 * fold) * in.alpha * top;
        c = dreamCurtain(c, in.along, a, in.id, U, X);
        c = fogged(c, dist, U) * in.alpha;
        return float4(c, alpha);
    }
    // Flora: translucent fronds lit from within, brightest toward the tips.
    float core = exp(-a * a * 2.5);
    float edge = smoothstep(0.5, 0.95, a) * (1.0 - a) * 2.0;
    float glow = in.color.w;
    float3 c = in.color.rgb * (0.08 + 0.5 * in.along * in.along + edge * 0.3) * glow * (0.6 + 0.4 * core);
    c += in.color.rgb * 0.04 * glow;
    // Lit by the creature passing over, and brighter in the dark.
    c += livingLight(in.world, float3(0.0), U) * in.color.rgb * 0.15;
    c *= 0.7 + 0.6 * U.daylight.y;
    float alpha = (0.25 + 0.5 * core) * in.alpha * smoothstep(0.0, 0.08, glow);
    c = fogged(c, dist, U) * alpha;
    return float4(c, alpha * 0.6);
}

// MARK: The bell

struct BellOut {
    float4 position [[position]];
    float3 world;
    float3 normal;
    float3 object;
    float theta;
    float s;       // 0 apex .. 1 margin (along the shaped profile)
    float side;    // 0 outer (exumbrella) .. 1 inner (subumbrella)
    float wall;    // local mesoglea thickness, in radii
};

// A point on the bell in object space, from the mesh's parameters: angle round the axis, position
// down the profile, and side (outer, rim, inner). Shape follows the genome, the growth stage
// (ephyra arms, the web filling in) and the pulse.
float3 bellPoint(float theta, float s, float side, constant Uniforms &U) {
    float R = U.bellA.x, H = U.bellA.y, phiMax = U.bellA.w;
    float iR = U.bellB.x, iH = U.bellB.y, iPhiMax = U.bellB.z;
    float c = U.bellC.x, arms = U.bellC.y, web = U.bellC.z, scallops = U.bellC.w;
    // Ephyra: eight arms with forked tips; the web between them grows with maturity.
    float a = fract(theta * 8.0 / TAU + 0.5) - 0.5;
    float arm = smoothstep(0.25, 0.07, abs(a));
    float fork = exp(-sq(a / 0.03)) * 0.16;
    float star = web + (1.0 - web) * arm * (1.0 - fork);
    float ext = mix(1.0, star, arms);
    // Adult: notches in the margin where the rhopalia sit.
    float an = fract(theta * scallops / TAU + 0.5) - 0.5;
    ext *= 1.0 - U.bellD.x * exp(-sq(an / 0.2));
    float se = s * ext;
    float phiO = se * phiMax, phiI = se * iPhiMax;
    float2 po = float2(R * sin(phiO), H * cos(phiO));
    float2 pi = float2(iR * sin(phiI), iH * cos(phiI));
    // The wall thins toward the margin, which is a fine edge, not a slab.
    pi = mix(pi, po * float2(0.985, 1.0) - float2(0.0, R * 0.006), smoothstep(0.75, 1.0, se));
    float2 p = mix(po, pi, side);
    // The pulse: the margin pulls in more than the apex, the bell grows taller.
    float k = se * se;
    float r = p.x * (1.0 - 0.26 * c * k);
    float y = p.y * (1.0 + 0.18 * c);
    // A slow gelatinous jiggle, and a squash when poked.
    float t = U.camPos.w;
    float jig = U.bellB.w * 0.012 * R * sin(theta * 3.0 + t * 1.3) * se;
    r += jig;
    y *= 1.0 - U.touch2.w * 0.5;
    r *= 1.0 + U.touch2.w * 0.3;
    return float3(r * cos(theta), y, r * sin(theta));
}

vertex BellOut bellVertex(uint vid [[vertex_id]], const device float4 *mesh [[buffer(0)]],
                          constant Uniforms &U [[buffer(1)]]) {
    float4 m = mesh[vid];
    float theta = m.x, s = m.y, side = m.z, rim = m.w;
    float3 p = bellPoint(theta, s, side, U);
    float e = 0.002;
    float3 pt = bellPoint(theta + e, s, side, U);
    float3 pv = rim > 0.5 ? bellPoint(theta, s, side + e, U) : bellPoint(theta, s + e, side, U);
    // cross(d theta, d s) points out of the outer surface and out of the rim; the inner surface
    // faces into the cavity.
    float3 n = cross(pt - p, pv - p);
    if (rim < 0.5 && side > 0.5) { n = -n; }
    if (length(n) < 1e-9) { n = float3(0.0, side > 0.5 ? -1.0 : 1.0, 0.0); }
    n = normalize(n);
    if (s < 0.004) { n = float3(0.0, side > 0.5 ? -1.0 : 1.0, 0.0); }
    float4 w = U.bellModel * float4(p, 1.0);
    BellOut o;
    o.position = U.viewProj * w;
    o.world = w.xyz;
    o.normal = (U.bellModel * float4(n, 0.0)).xyz;
    o.object = p;
    o.theta = theta;
    o.s = s;
    o.side = side;
    float wallTop = (U.bellA.y - U.bellB.y) / U.bellA.x, wallSide = (U.bellA.x - U.bellB.x) / U.bellA.x;
    o.wall = mix(wallTop, wallSide, s);
    return o;
}

// The four gonads on a plane inside the bell, in object x-z: horseshoes or round leaves, with
// the stomach glowing at the centre.
float3 gonadGlow(float2 xz, constant Uniforms &U) {
    float R = U.bellA.x;
    float r = length(xz) / R;
    if (r > 0.75) { return float3(0.0); }
    float lam = atan2(xz.y, xz.x);
    float n = max(U.look.w, 1.0);
    float lf = fract(lam / (TAU / n)) * (TAU / n) - TAU / (2.0 * n);
    float2 l = r * float2(cos(lf), sin(lf)) - float2(0.3 + 0.015 * n, 0.0);
    float rr = U.bellE.w * (4.0 / max(n, 4.0) * 0.4 + 0.6), shape = U.bellE.z;
    float ringD = abs(length(l) - rr * (1.0 - 0.45 * shape));
    float leaf = exp(-sq(ringD / (0.05 + 0.06 * shape))) * 0.55;
    leaf += exp(-sq(length(l) / (rr * 0.95))) * (0.4 + 0.3 * shape);
    leaf *= mix(smoothstep(-0.9, -0.3, l.x / rr), 1.0, shape);
    leaf *= 0.8 + 0.2 * sin(lam * 9.0 + r * 30.0);
    float3 c = mix(U.hue0.rgb, float3(1.0, 0.92, 0.85), 0.15) * leaf;
    c += mix(U.hue0.rgb, U.hue2.rgb, 0.5) * exp(-sq(r / 0.16)) * 0.5;
    return c;
}

// How near a ray (o, d) passes to an ellipsoid's centre c, in the ellipsoid's own units (radii r):
// x 0 through the middle, 1 grazing it; y the ray parameter there.
float2 ellipsoidPass(float3 o, float3 d, float3 c, float3 r) {
    float3 oo = (o - c) / r, dd = d / r;
    float tm = -dot(oo, dd) / max(dot(dd, dd), 1e-6);
    float3 q = oo + dd * tm;
    return float2(dot(q, q), tm);
}

// The inner dome: the stomach and manubrium hanging from the subumbrella under the apex, a milky
// cap glowing from within with a scalloped lower edge and a brighter skin, and the gonad pouches
// beneath it. Found by how near the view ray (bell object space) passes, so it has volume from
// every side and stays inside the jelly. Grows in with the adult.
float3 innerDome(float3 o, float3 d, constant Uniforms &U) {
    float R = U.bellA.x, cut = U.bellA.z, iH = U.bellB.y;
    float grow = smoothstep(2.2, 3.1, U.touch2.z) * (1.0 - U.bellC.y);
    if (grow < 0.01) { return float3(0.0); }
    float c = max(U.bellC.x, 0.0);
    float depth = max(iH - cut, R * 0.2);
    float b = min(R * 0.22, depth * 0.4) * (1.0 + 0.1 * c);
    float a = R * 0.42 * (1.0 - 0.12 * c);
    float yc = cut + depth * 0.62;
    float3 milk = mix(float3(1.0), U.bellGlow.rgb, 0.3);
    float3 blush = mix(U.bellGlow.rgb, U.rimColor.rgb, 0.4);
    float3 col = float3(0.0);
    float2 cap = ellipsoidPass(o, d, float3(0.0, yc, 0.0), float3(a, b, a));
    if (cap.x < 1.0) {
        float3 q = o + d * cap.y;
        float lam = atan2(q.z, q.x);
        float scal = 0.5 + 0.5 * cos(lam * 8.0);
        float lower = yc - b * (0.1 + 0.5 * scal);
        float keep = smoothstep(lower - R * 0.03, lower + R * 0.03, q.y);
        float fill = sqrt(1.0 - cap.x);
        float skin = exp(-sq((cap.x - 0.82) / 0.12));
        float up = smoothstep(yc - b, yc + b, q.y);
        col += mix(blush, milk, 0.4 + 0.6 * up) * (0.6 * fill + 0.7 * skin) * keep;
    }
    // The pouches: rounded lobes hanging round the stomach under the cap.
    int n = int(clamp(U.look.w, 0.0, 6.0) + 0.5);
    for (int i = 0; i < n; i++) {
        float ang = (float(i) + 0.5) / float(n) * TAU;
        float3 pc = float3(cos(ang) * R * 0.2, yc - b * 0.95, sin(ang) * R * 0.2);
        float2 g = ellipsoidPass(o, d, pc, float3(R * 0.13, R * 0.1, R * 0.13) * (0.8 + 0.4 * U.bellE.w));
        float s = saturate(1.0 - g.x);
        col += mix(blush, U.rimColor.rgb, 0.3) * s * s * 0.55 * U.bellE.y;
    }
    float light = 0.6 + 0.4 * U.mood.y;
    float gain = grow * (0.55 + 0.3 * U.mood3.w) * (1.0 + 0.35 * c) * (1.0 + 0.3 * U.daylight.y) * light;
    return col * gain * 1.8;
}

// MARK: Expression light (the expression lane's one hook; see Expression.swift)

// Body language in light: patterns over the canals and margin for each feeling, its song, firsts
// and thoughts, then the mood's colour over all of the bell's own light. Must match the Swift
// struct `ExpressionLight`. Bound at fragment buffer 1 for the bell.
struct ExpressionLight {
    float4 a;   // greeting level, greeting age, joy sparkle, curiosity sweep
    float4 b;   // sweep angle, fear strobe, contented wave, wave phase
    float4 c;   // sleepy ember, song level, song angle, song hue
    float4 d;   // first flash, first age, beat shimmer, blink
    float4 e;   // thought level, thought pattern bits, thought tone, thought turn
    float4 f;   // warm (+) / cool (-), desaturate, gain, inner glow
    float4 g;   // eye contact, song note brightness, dream segment, dream seed
    float4 h;   // dream: level, clock, tone, packed motifs and shape (DreamLight.swift)
};

// MARK: Dreams (Dreams.swift, DreamLight.swift)

// A soft point of light seen through milky tissue: a core and a wide halo.
float dreamGlow(float2 p, float2 c, float r) {
    float2 d = p - c;
    float k = dot(d, d) / (r * r);
    return exp(-k) + 0.15 * exp(-k / 6.0);
}
float2 dreamRot(float2 p, float a) { float c = cos(a), s = sin(a); return float2(c * p.x - s * p.y, s * p.x + c * p.y); }

// One remembered moment as light inside the body, on a chart that faces the camera (x across,
// y up, the body's middle at 0, its silhouette near |x| = 1). rgb is light added; w darkens the
// body's own light (a scare). f: 0..1 through the moment.
float4 dreamMotif(uint m, float2 q, float f, float clock, float seed, float3 toneC, constant Uniforms &U) {
    float bloom = smoothstep(0.0, 0.3, f);
    float a0 = seed * 0.37;
    float3 c = float3(0.0);
    float dim = 0.0;
    float3 milk = float3(1.0, 0.9, 0.95);
    if (m == 0u) {
        // Its hatching: its own palette, the colours of that moment, swirling in soft points.
        float r = length(q), a = atan2(q.y, q.x);
        float band = exp(-sq((fract(a / TAU * 3.0 + r * 1.4 - clock * 0.05) - 0.5) / 0.2));
        float2 cell = float2(a / TAU * 18.0, r * 6.0);
        float h = hash21(floor(cell) + seed);
        float2 d = fract(cell) - (float2(hash11(h * 91.0), hash11(h * 37.0)) * 0.6 + 0.2);
        float pt = exp(-dot(d, d) / 0.09);
        // Two of its hues, blended slowly and softened toward milk: never a rainbow.
        float k = 0.5 + 0.5 * sin(a + clock * 0.12 + r * 2.0);
        float3 pal = mix(U.hue0.rgb, U.hue2.rgb, k);
        pal = mix(pal / max(max(pal.r, max(pal.g, pal.b)), 0.05), milk, 0.45);
        c = pal * band * (0.25 + 1.2 * pt) * smoothstep(1.1, 0.2, r) * bloom;
    } else if (m == 1u) {
        // A touch: a warm hand blooming open, a palm and five fingers of light.
        float2 palm = dreamRot(float2(0.18, 0.0), a0) + float2(0.0, -0.15);
        float sz = 0.12 + 0.1 * bloom;
        float g = exp(-dot(q - palm, q - palm) / sq(sz * 1.1)) * 0.6;
        float ang[5] = {-1.25, -0.42, -0.12, 0.18, 0.5};
        float len[5] = {0.65, 0.95, 1.05, 0.95, 0.75};
        for (int k = 0; k < 5; k++) {
            float2 d = dreamRot(float2(0.0, 1.0), ang[k]);
            for (int j = 1; j <= 3; j++) {
                g += dreamGlow(q, palm + d * sz * (0.9 + 1.6 * len[k] * float(j) / 3.0), 0.05) * 0.6;
            }
        }
        c = mix(float3(1.0, 0.5, 0.72), toneC, 0.25) * g * bloom * (0.85 + 0.15 * sin(clock * 1.3));
    } else if (m == 2u) {
        // Being held or rocked: a slow wave of light swaying from side to side.
        float sway = 0.45 * sin(clock * 0.55);
        float y = -0.05 + 0.16 * sin(3.0 * (q.x - sway) + 0.8 * sin(clock * 0.55));
        float line = exp(-sq((q.y - y) / 0.1));
        float beads = 0.45 + 0.55 * pow(0.5 + 0.5 * sin(q.x * 14.0 - clock * 0.6), 4.0);
        c = mix(float3(0.85, 0.7, 1.0), toneC, 0.35) * line * beads * exp(-sq((q.x - sway) / 0.7)) * bloom * 1.2;
    } else if (m == 3u) {
        // A reunion: two lights drifting together, then one glow.
        float sep = 0.75 * (1.0 - smoothstep(0.05, 0.6, f));
        float meet = smoothstep(0.55, 0.85, f);
        float2 mid = float2(0.0, 0.05 * sin(a0));
        float g1 = 0.0, g2 = 0.0;
        for (int k = 0; k < 4; k++) {
            float back = float(k) * 0.07 * (1.0 - meet), w = 1.0 - float(k) * 0.22;
            g1 += dreamGlow(q, mid + float2(-sep - back, 0.06 * sin(clock + float(k))), 0.07) * w;
            g2 += dreamGlow(q, mid + float2(sep + back, 0.06 * sin(clock * 1.1 + float(k))), 0.07) * w;
        }
        float joined = dreamGlow(q, mid, 0.12 + 0.18 * meet) * meet;
        c = mix(U.hue0.rgb, float3(1.0, 0.75, 0.7), 0.6) * g1 + mix(U.hue2.rgb, float3(0.8, 0.8, 1.0), 0.6) * g2;
        c = (c + milk * joined * 1.4) * bloom;
    } else if (m == 4u) {
        // A scare: the body's light sinks and flickers, slowly and softly, a few cold glints.
        float x = clock * 1.8;
        float n = mix(hash11(floor(x) + seed), hash11(floor(x) + 1.0 + seed), smoothstep(0.0, 1.0, fract(x)));
        dim = (0.3 + 0.3 * n) * bloom;
        float2 cell = q * 3.5;
        float h = hash21(floor(cell) + seed * 3.0);
        float2 d = fract(cell) - 0.5;
        float spark = exp(-dot(d, d) / 0.03) * step(0.75, h) * pow(saturate(sin(clock * (1.0 + 2.0 * h) + h * 30.0)), 4.0);
        c = float3(0.45, 0.55, 1.0) * spark * 0.6 * bloom;
    } else if (m == 5u) {
        // Being stroked: a soft band of light passing slowly across it.
        float centre = -1.2 + 2.4 * fract(clock * 0.07 + seed * 0.1);
        float band = exp(-sq((q.x + 0.3 * q.y - centre) / 0.18));
        c = mix(float3(0.95, 0.55, 0.9), toneC, 0.35) * band * smoothstep(1.2, 0.3, abs(q.y)) * bloom;
    } else if (m == 6u) {
        // Sleep: embers rising slowly through it.
        float g = 0.0;
        for (int k = 0; k < 10; k++) {
            float hk = hash11(float(k) * 7.1 + seed);
            float y = fract(hash11(float(k) * 3.3 + seed) + clock * 0.03);
            g += dreamGlow(q, float2((hk - 0.5) * 1.4, y * 2.0 - 1.0), 0.06) * sin(3.14159 * y);
        }
        c = mix(float3(1.0, 0.45, 0.6), toneC, 0.4) * g * bloom;
    } else {
        // Something it made or noticed: a small cluster of lights, twinkling slowly.
        float g = 0.0;
        for (int k = 0; k < 7; k++) {
            float hk = hash11(float(k) * 5.7 + seed);
            float2 at = (float2(hash11(hk * 19.0), hash11(hk * 43.0)) - 0.5) * 1.0;
            g += dreamGlow(q, at, 0.05) * (0.5 + 0.5 * sin(clock * (0.8 + hk) + hk * 20.0));
        }
        c = mix(toneC, float3(0.7, 0.6, 1.0), 0.4) * g * bloom * 1.2;
    }
    return float4(c, dim);
}

// The dream inside the body: the moment on stage, moved by the dream's shape, fading as the next
// comes. q: the camera-facing chart; s: 0 top to 1 bottom; mass: how much glowing tissue is
// there. Added to the body's light L; a scare darkens it instead.
float3 dreamLight(float3 L, float2 q, float s, float mass, constant Uniforms &U, constant ExpressionLight &X) {
    float clock = X.h.y, t = U.camPos.w, level = X.h.x;
    uint packed = uint(X.h.w);
    uint n = ((packed >> 9) & 3u) + 1u, shape = (packed >> 11) & 7u;
    float seg = X.g.z;
    uint i = uint(floor(seg)) % n;
    float f = fract(seg);
    uint m = (packed >> (3u * i)) & 7u;
    float seed = X.g.w + float(i) * 17.0;
    float3 toneC = mix(float3(0.55, 0.6, 1.0), float3(1.0, 0.62, 0.68), 0.5 + 0.5 * X.h.z);
    float gain = 1.0;
    // The shape: turning and coming back, sinking, circling, drifting.
    if (shape == 0u) { q = dreamRot(q, -0.5 * sin(clock * 0.22)); }
    if (shape == 1u) { float fall = fract(clock * 0.05); q.y += 0.5 * fall; gain = 0.35 + 0.65 * sin(3.14159 * fall); }
    if (shape == 3u) { q = dreamRot(q, -clock * 0.3); }
    if (shape == 4u) { q = dreamRot(q, -clock * 0.04) + 0.06 * float2(sin(clock * 0.1), cos(clock * 0.13)); }
    float4 d = dreamMotif(m, q, f, clock, seed, toneC, U) * (1.0 - smoothstep(0.82, 1.0, f));
    float3 E = d.rgb * gain * mass * 5.0;
    // Warmth: a glow breathing from within. Rain: soft drops of light sinking through it.
    if (shape == 2u) { E += float3(1.0, 0.7, 0.6) * (1.0 - 0.6 * s) * mass * (0.12 + 0.06 * sin(clock * 0.5)); }
    if (shape == 5u) {
        float col = floor(q.x * 5.0);
        float drop = 1.0 - 2.0 * fract(t * 0.1 + hash11(col * 3.1 + X.g.w));
        float across = exp(-sq((fract(q.x * 5.0) - 0.5) / 0.18));
        E += toneC * exp(-sq((q.y - drop) / 0.08)) * across * mass * 0.45;
    }
    // While it dreams, its own light sinks a little, so the dream reads through the tissue.
    return (E - L * (0.22 + d.w)) * level;
}

// The dream in the oral-arm curtain: soft light of the moment on stage, sinking slowly down the
// arms; a scare dims them.
float3 dreamCurtain(float3 c, float along, float across, float id, constant Uniforms &U, constant ExpressionLight &X) {
    float level = X.h.x;
    if (level < 0.001) { return c; }
    float clock = X.h.y;
    uint packed = uint(X.h.w);
    uint n = ((packed >> 9) & 3u) + 1u;
    uint m = (packed >> (3u * (uint(floor(X.g.z)) % n))) & 7u;
    float3 toneC = mix(float3(0.55, 0.6, 1.0), float3(1.0, 0.62, 0.68), 0.5 + 0.5 * X.h.z);
    float3 mc = m == 0u ? mix(U.hue0.rgb, U.hue2.rgb, 0.5 + 0.5 * sin(clock * 0.3 + id))
              : m == 1u ? float3(1.0, 0.5, 0.72) : m == 2u ? float3(0.8, 0.68, 1.0)
              : m == 5u ? float3(0.95, 0.55, 0.9) : m == 6u ? float3(1.0, 0.45, 0.6) : toneC;
    float band = exp(-sq((fract(along * 1.3 - clock * 0.05 + id * 0.13) - 0.5) / 0.16));
    float body = exp(-across * across * 2.0) * (1.0 - 0.6 * along);
    float scare = m == 4u ? 0.35 : 0.0;
    return c * (1.0 - (0.2 + scare) * level) + mix(mc, toneC, 0.3) * (0.15 + 0.6 * band) * body * level * 0.6;
}

float3 expressionLight(float3 L, BellOut in, float canal, float ring, constant Uniforms &U, constant ExpressionLight &X) {
    float t = U.camPos.w;
    float s = in.s, th = in.theta;
    // Patterns show along the canals and the margin, and faintly everywhere.
    float lines = canal * 1.4 + ring + 0.04;
    float3 warmC = float3(1.0, 0.7, 0.4);
    float3 E = float3(0.0);
    if (X.h.x > 0.001) {
        // On a chart facing the camera, so the dream shows inside the bell as you look at it.
        float3x3 rot = float3x3(U.bellModel[0].xyz, U.bellModel[1].xyz, U.bellModel[2].xyz);
        float3 cam = transpose(rot) * (U.camPos.xyz - U.bellModel[3].xyz);
        float du = (fract((th - atan2(cam.z, cam.x)) / TAU + 0.5) - 0.5) * TAU;
        float2 q = float2(du / 1.4, (0.55 - s) * 1.3);
        // Only on the near wall: the far wall's light would come back through the glass's dispersion
        // as colour fringes.
        float facing = dot(normalize(in.normal), normalize(U.camPos.xyz - in.world));
        float mass = (0.75 + 0.25 * (1.0 - s)) * smoothstep(1.5, 0.9, abs(q.x)) * smoothstep(-0.05, 0.25, facing);
        E += dreamLight(L, q, s, mass, U, X);
    }
    // Greeting: three rings running from the apex to the margin.
    if (X.a.x > 0.001) {
        float g = 0.0;
        for (int k = 0; k < 3; k++) {
            float r = X.a.y * 0.7 - float(k) * 0.22;
            g += exp(-sq((s - r) / 0.05)) * step(0.0, r);
        }
        E += mix(U.hue2.rgb, float3(1.0, 0.9, 0.75), 0.4) * g * X.a.x * lines * 1.6;
    }
    // Joy: sparkles twinkling over the bell; more of them, the more joy.
    if (X.a.z > 0.001) {
        float2 cellJ = float2(th / TAU * 24.0, s * 10.0);
        float hj = hash21(floor(cellJ));
        // A point of light inside its cell, at a place of its own, never the cell's square.
        float2 at = float2(hash11(hj * 91.0), hash11(hj * 37.0)) * 0.6 + 0.2;
        float2 dj = (fract(cellJ) - at) * float2(1.0, 0.6);
        float spark = exp(-dot(dj, dj) / 0.012);
        float tw = pow(saturate(sin(t * (3.0 + 4.0 * hj) + hj * 40.0)), 8.0);
        float3 sc = mix(spectrum(fract(hj * 3.0 + t * 0.1)), float3(1.0, 0.9, 0.6), 0.4);
        E += sc * spark * tw * step(1.0 - X.a.z * 0.6, hj) * (0.3 + lines) * 2.2;
    }
    // Curiosity: a scanning sweep around the bell.
    if (X.a.w > 0.001) {
        float dS = abs(fract((th - X.b.x) / TAU + 0.5) - 0.5) * TAU;
        E += float3(0.35, 0.85, 1.0) * exp(-sq(dS / 0.3)) * X.a.w * lines * 1.3;
    }
    // Fear: a low, irregular strobe of blue-white (its rate and depth are capped in Swift).
    E += float3(0.6, 0.8, 1.0) * X.b.y * (canal * 1.2 + ring * 0.8) * 0.9;
    // Contentment: one slow, wide band breathing down the bell.
    if (X.b.z > 0.001) {
        float band = exp(-sq((fract(s * 0.9 - X.b.w) - 0.5) / 0.18));
        E += mix(U.hue0.rgb, warmC, 0.4) * band * X.b.z * (0.03 + lines * 0.5);
    }
    // Sleepy: slow embers on the canals.
    if (X.c.x > 0.001) {
        float he = hash11(floor(th / TAU * 16.0) * 13.0 + floor(s * 6.0));
        float glowE = 0.5 + 0.5 * sin(t * (0.3 + 0.4 * he) + he * 30.0);
        E += float3(1.0, 0.38, 0.12) * pow(glowE, 4.0) * step(0.55, he) * X.c.x * (canal * 2.0 + ring * 0.6 + 0.1) * 1.2;
    }
    // Its song: each note lights its own place round the margin, in its own hue.
    if (X.c.y > 0.001) {
        float dN = abs(fract((th - X.c.z) / TAU + 0.5) - 0.5) * TAU;
        float3 sc = spectrum(fract(X.c.w + X.c.z / TAU * 0.5));
        E += sc * exp(-sq(dN / 0.45)) * X.c.y * X.g.y * (ring * 1.5 + canal + 0.1 * (1.0 - s)) * 1.6;
    }
    // A first: everything flashes once, from the apex outward.
    if (X.d.x > 0.001) {
        float front = exp(-sq((s - X.d.y * 0.6) / 0.15));
        E += spectrum(fract(s * 0.8 + th / TAU)) * (front + 0.3) * X.d.x * (0.4 + lines) * 1.5;
    }
    // The beat: a shimmer through the margin and canals.
    E += spectrum(fract(th / TAU * 2.0 + t * 0.3)) * X.d.z * (ring * 1.4 + canal * 0.8) * 0.9;
    // A thought: a constellation from the memories it is about, warm or cool by its tone.
    if (X.e.x > 0.001) {
        uint bits = uint(X.e.y);
        float around = fract(th / TAU + X.e.w);
        uint seg = uint(around * 12.0) % 12u;
        uint row = s < 0.55 ? 0u : 1u;
        float on = float((bits >> (seg + 12u * row)) & 1u);
        float spot = exp(-sq((fract(around * 12.0) - 0.5) / 0.14)) * exp(-sq((s - (row == 0u ? 0.35 : 0.72)) / 0.06));
        float3 tc = mix(float3(0.45, 0.6, 1.0), float3(1.0, 0.75, 0.45), 0.5 + 0.5 * X.e.z);
        // Each lit place breathes on its own slow clock, so the constellation seems to think.
        float breathe = 0.6 + 0.4 * sin(t * 0.9 + float(seg) * 1.7 + float(row) * 2.3);
        E += tc * on * spot * breathe * X.e.x * 3.0;
    }
    // Eye contact: a soft glow when you look at it. Warmth: a glow from within.
    E += mix(U.hue2.rgb, float3(1.0), 0.3) * X.g.x * (ring * 0.6 + canal * 0.3) * 0.8;
    E += warmC * mix(U.hue0.rgb, float3(1.0), 0.5) * X.f.w * (1.0 - 0.6 * s) * 0.02 * (1.0 + in.side);

    float3 c = L + E;
    // The mood's colour: warm or cool, drained by unease, brightened or dimmed.
    float w = X.f.x;
    c *= float3(1.0 + 0.22 * w, 1.0 + 0.04 * w, 1.0 - 0.22 * w);
    float grey = dot(c, float3(0.2126, 0.7152, 0.0722));
    c = mix(c, float3(grey), X.f.y);
    // A blink echoes yours: the margin dims for a moment.
    c *= 1.0 - X.d.w * 0.7 * ring;
    return max(c * X.f.z, 0.0);
}

// Light of the bell's own: iridescent canals, the glowing notched margin, gonads, touch light.
float3 bellEmission(BellOut in, float nv, constant Uniforms &U, constant ExpressionLight &X) {
    float R = U.bellA.x;
    float3 L = float3(0.0);
    float3 o = in.object;
    float rho = length(o.xz);
    float t = U.camPos.w;
    float iri = U.mood.x, light = U.mood.y, valence = U.mood.z, unease = U.mood.w;
    float scatter = U.mood2.x, sleeping = U.mood2.y, night = U.mood2.z, flinch = U.mood2.w;
    float glow = U.mood3.w, arms = U.bellC.y;

    // Radial canals with thin-film colour running down from the apex on each pulse.
    float N = U.bellD.y;
    float sc = in.theta / TAU * N;
    float dc = (fract(sc + 0.5) - 0.5) * TAU / N * rho;
    // Soft, wide bands of light rather than lines: the radial structure seen through milky jelly.
    float width = max(R * 0.05, fwidth(dc) * 1.2);
    float canal = exp(-sq(dc / width)) * 0.35;
    float sc2 = sc * 2.0 + 0.5;
    float dc2 = (fract(sc2 + 0.5) - 0.5) * TAU / (N * 2.0) * rho;
    canal += U.bellD.z * exp(-sq(dc2 / width)) * 0.2 * smoothstep(0.55, 0.75, in.s);
    canal *= smoothstep(0.1, 0.22, in.s);
    float wave = 0.55 + 0.45 * sin(TAU * (in.s * 1.4 - iri * 2.5));
    float d = 300.0 + 220.0 * sin(TAU * (in.s * 1.2 - iri)) + 60.0 * valence;
    float3 film = thinFilm(d, nv);
    float vivid = U.look.y;
    // At most a faint sheen of colour in them.
    float3 canalC = mix(U.bellGlow.rgb, film, 0.06 + 0.1 * vivid);
    float desync = (unease * 0.6 + scatter) * (hash11(floor(sc + 0.5) + 3.1) - 0.5);
    float flick = 1.0 - step(hash11(floor(sc + 0.5) * 7.3 + floor(t * 9.0)), unease * 0.4);
    L += canalC * canal * U.bellD.w * (0.5 + 0.5 * (wave + desync)) * flick * light * 0.5;

    // The margin: a ring of its own light, beads at the notches (rhopalia).
    // The rim: the outer surface's last stretch, the rim band itself, and the inner margin.
    float ringRow = smoothstep(0.9, 1.0, in.s) * (1.0 - in.side) + in.side * (1.0 - in.side) * 3.0
                  + smoothstep(0.92, 1.0, in.s) * in.side * 0.6;
    float ring = saturate(ringRow);
    float an = fract(in.theta * U.bellC.w / TAU + 0.5) - 0.5;
    float bead = exp(-sq(an / 0.05)) * ring;
    float3 lum = float3(0.25, 1.0, 0.78);
    float3 marginC = mix(U.rimColor.rgb, film, 0.04 * vivid);
    float own = 0.5 + 0.6 * glow + night * 0.4 + sleeping * 0.3;
    // Each lappet glows along its rounded edge, brightest where it hangs lowest.
    float lobeEdge = 0.6 + 0.4 * (1.0 - exp(-sq(an / 0.12)));
    // A row of lappets above the rim: rounded lobes, each outlined in the rim's light.
    float lp = fract(in.theta * 16.0 / TAU) - 0.5;
    float arc = 0.9 + 0.07 * (1.0 - 4.0 * lp * lp);
    float lappet = exp(-sq((in.s - arc) / 0.012)) + 0.25 * smoothstep(arc - 0.02, arc, in.s) * smoothstep(1.0, 0.97, in.s);
    L += marginC * lappet * (1.0 - in.side) * (1.0 - U.bellC.y) * U.bellE.x * 1.0;
    L += marginC * (ring * lobeEdge * 1.5 + bead * (0.6 + 2.0 * arms)) * max(U.bellE.x, 0.35 * (1.0 - U.mood4.z)) * own * (0.8 + 0.5 * max(U.bellC.x, 0.0)) * 1.6;
    // The ephyra: light runs out along each of its eight arms to the glowing rhopalia at the tips.
    if (arms > 0.01) {
        float a8 = fract(in.theta * 8.0 / TAU + 0.5) - 0.5;
        float armLine = exp(-sq(a8 / 0.03));
        float run = pow(saturate(0.5 + 0.5 * sin(TAU * (in.s * 1.6 - t * 0.45))), 4.0);
        float3 armC = U.rimColor.rgb;
        L += armC * armLine * (0.2 + 1.3 * run) * arms * smoothstep(0.1, 0.3, in.s);
        L += armC * exp(-sq((in.s - 0.97) / 0.05)) * exp(-sq(a8 / 0.08)) * arms * (1.5 + 0.8 * max(U.bellC.x, 0.0));
    }

    // Gonads on the subumbrella near the top: seen directly on the inner surface.
    if (in.side > 0.5 && U.look.w > 0.5) { L += gonadGlow(o.xz, U) * U.bellE.y * (0.15 + 0.15 * glow) * (1.0 + 0.7 * U.touch2.y); }

    // Touch: a ring of rainbow over the bell from the touch point, brightest on the canals.
    float dd = length(o - U.burst.xyz) / R;
    float age = U.burst.w;
    float ringT = exp(-sq((dd - age * 2.2) / 0.25)) * exp(-age * 1.5) * U.touch.x;
    float flash = exp(-sq(dd / 0.4)) * exp(-age * 5.0) * U.touch.x;
    float3 rc = mix(spectrum(fract(dd * 0.7 - age * 1.2 + in.theta * 0.2)), float3(1.0, 0.72, 0.38), U.touch.y);
    L += rc * (ringT * 1.6 + flash) * (0.3 + canal * 1.6 + ring);
    // Stroke: one coherent rainbow band across the bell, following the finger.
    float sb = exp(-sq((in.s - U.touch.z) / 0.12)) * U.touch.w;
    L += spectrum(fract((in.s - U.touch.z) * 1.6 + U.touch2.x)) * sb * (0.4 + canal * 1.4 + ring);
    // Fright: a blue-green flood; asleep, one slow band drifting down.
    float sleepBand = exp(-sq((fract(in.s * 0.8 - t * 0.05) - 0.5) / 0.1));
    float flood = flinch * flinch * 2.4 + sleeping * 0.5 * sleepBand + night * 0.15;
    L += lum * (canal * 0.9 + ring * 0.8 + 0.07) * flood;
    // The young ephyra glows softly on its own.
    L += U.bellGlow.rgb * 0.06 * arms * (0.6 + 0.4 * glow);
    return expressionLight(L, in, canal, ring, U, X);
}

// Back faces (the far wall and the inside of the near wall): their light, dimmed by the jelly in
// front, laid over the scene before the front faces refract it.
fragment float4 bellBackFragment(BellOut in [[stage_in]], constant Uniforms &U [[buffer(0)]],
                                 constant ExpressionLight &X [[buffer(1)]]) {
    float3 V = normalize(U.camPos.xyz - in.world);
    float nv = saturate(abs(dot(normalize(in.normal), V)));
    float3 e = bellEmission(in, nv, U, X) * 0.45;
    // The far wall of the lantern glows too, so the bell reads as a volume of light.
    e += U.bellGlow.rgb * (0.06 + 0.3 * exp(-sq(in.s / 0.45))) * (1.0 - 0.6 * U.bellC.y);
    float alpha = (0.05 + 0.08 * in.wall) * (1.0 - U.mood4.z);
    return float4(e * (1.0 - U.mood4.z), alpha);
}

// Front faces: glass. Screen-space refraction of the scene with dispersion, Fresnel reflection,
// absorption tinted by the genome, light through the gonads, and the bell's own light.
fragment float4 bellFrontFragment(BellOut in [[stage_in]], constant Uniforms &U [[buffer(0)]],
                                  constant ExpressionLight &X [[buffer(1)]], texture2d<float> scene [[texture(0)]],
                                  constant RoomUniforms &RM [[buffer(2)]], depth2d<float> roomZ [[texture(1)]],
                                  texturecube<float> envCube [[texture(2)]]) {
    if (hiddenByRoom(in.position, U, RM, roomZ)) { discard_fragment(); }
    constexpr sampler lin(filter::linear, address::clamp_to_edge);
    float3 N = normalize(in.normal);
    float3 V = normalize(U.camPos.xyz - in.world);
    float nvRaw = dot(N, V);
    if (nvRaw < 0.0) { N = -N; nvRaw = -nvRaw; }
    float nv = saturate(nvRaw);
    float R = U.bellA.x;
    float2 uv = in.position.xy * U.screen.zw;
    float3 vn = (U.view * float4(N, 0.0)).xyz;
    float thick = in.wall + (1.0 - nv) * 0.6;
    float2 off = vn.xy * float2(1.0, -1.0) * (0.018 + 0.05 * thick) * R;
    // Dispersion grows toward the edges, where the glass is seen at a slant.
    float spread = 0.03 + 0.06 * (1.0 - nv);
    float3 refr = float3(scene.sample(lin, uv - off * (1.0 - spread)).r,
                         scene.sample(lin, uv - off).g,
                         scene.sample(lin, uv - off * (1.0 + spread)).b);
    float3 tint = mix(float3(1.0), mix(U.hue1.rgb, U.hue0.rgb, 0.5 + 0.3 * U.look.x), 0.08 + 0.08 * U.mood3.x + 0.45 * U.look.x);
    float milk = U.mood4.x;
    float3 absorb = exp(-thick * (0.25 + 0.5 * milk + 0.8 * U.look.x) * (1.0 - tint) * 2.0);
    // The young star is clearer glass: less milk, less absorption.
    float clear = 1.0 - 0.6 * U.bellC.y;
    absorb = mix(float3(1.0), absorb, clear);
    float3 c = refr * absorb * (1.0 - 0.1 * thick * milk * clear);
    // Subsurface: daylight from above scatters forward through the jelly toward the eye, and its
    // own lamp glows inside the mesoglea, deeper where it is thicker.
    float3 inner = mix(U.hue0.rgb, U.hue1.rgb, 0.5);
    float forward = pow(saturate(dot(-V, -U.lightDir.xyz) * 0.5 + 0.5), 4.0);
    c += inner * thick * forward * 0.06 * U.daylight.x * U.lightDir.w;
    c += U.creatureColor.rgb * U.creatureLight.w * thick * 0.05 * (0.5 + 0.5 * U.daylight.y);
    // A lantern: the jelly glows from inside, milky and soft, brightest in a core under the apex,
    // fading to gentle transparency at the edges.
    // The inner dome (stomach and gonads): a soft round glow inside under the apex, found by
    // how close the view ray passes to it, not painted on the surface.
    float3x3 rotC = float3x3(U.bellModel[0].xyz, U.bellModel[1].xyz, U.bellModel[2].xyz);
    float3 camC = transpose(rotC) * (U.camPos.xyz - U.bellModel[3].xyz);
    float3 rayC = normalize(in.object - camC);
    float3 domeC = float3(0.0, U.bellA.z + (U.bellB.y - U.bellA.z) * 0.62, 0.0);
    float tC = max(dot(domeC - camC, rayC), 0.0);
    float dC = length(camC + rayC * tC - domeC) / (U.bellA.x * 0.36);
    float coreGlow = exp(-dC * dC) * 1.3 + exp(-sq(in.s / 0.5)) * 0.15;
    float body = 0.06 + 0.3 * saturate(thick) + 0.9 * coreGlow;
    float edgeFade = smoothstep(0.05, 0.6, nv);
    float3 lantern = U.bellGlow.rgb * body * (0.45 + 0.55 * edgeFade) * (0.7 + 0.3 * U.mood3.w);
    float lanternGain = (0.22 + 0.15 * U.daylight.y) * (1.0 - 0.6 * U.bellC.y);
    // Toward the margin the glow takes on the rim's colour: the lavender-to-pink gradient.
    float3 grad = mix(float3(1.0), U.rimColor.rgb * 0.7 + U.bellGlow.rgb * 0.3, smoothstep(0.3, 0.95, in.s) * 0.8);
    c = c * (1.0 - 0.2 * edgeFade) + lantern * grad * lanternGain;
    c += innerDome(camC, rayC, U);
    // Mesoglea scatters a little light; elders gather a warm patina.
    c += mix(float3(0.7, 0.82, 0.95), U.hue0.rgb, 0.25) * thick * (0.015 + 0.03 * milk) * (0.6 + 0.4 * U.mood3.w);
    float speck = 0.5 + 0.25 * sin(in.object.x * 9.0 + sin(in.object.z * 7.0)) + 0.25 * sin(in.object.z * 11.0 + in.object.y * 5.0);
    c += float3(0.95, 0.8, 0.6) * U.mood4.y * thick * (0.03 + 0.05 * speck);
    // Held: a warm glow from inside, on the heartbeat.
    c += float3(1.0, 0.62, 0.32) * U.touch2.y * thick * (0.08 + 0.2 * max(U.bellC.x, 0.0));

    // Light through the gonads and stomach: march the view ray through a slab of glowing tissue
    // inside the bell, so the lobes have volume from every side.
    if (U.bellE.y > 0.0 && U.look.w > 0.5) {
        float3x3 rot = float3x3(U.bellModel[0].xyz, U.bellModel[1].xyz, U.bellModel[2].xyz);
        float3 camO = transpose(rot) * (U.camPos.xyz - U.bellModel[3].xyz);
        float3 dir = normalize(in.object - camO);
        float yg = U.bellA.z + (U.bellB.y - U.bellA.z) * 0.62;
        float hg = R * (0.07 + 0.05 * U.bellE.z);
        float len = R * 2.0;
        float acc = 0.0;
        float3 col = float3(0.0);
        for (int i = 0; i < 8; i++) {
            float3 q = in.object + dir * (len * (float(i) + 0.5) / 8.0);
            float slab = exp(-sq((q.y - yg) / hg));
            if (slab > 0.01) {
                float3 g = gonadGlow(q.xz, U);
                col += g * slab;
                acc += slab;
            }
        }
        float gain = U.bellE.y * (0.5 + 0.6 * U.mood3.w) * (0.5 + 0.5 * U.mood.z) * (1.0 + 0.7 * U.touch2.y) * (1.0 - 0.4 * U.mood.w);
        c += col * (len / 8.0) / (hg * 1.77) * gain * (0.6 + 0.4 * U.mood3.x) * 0.4;
    }

    c += bellEmission(in, nv, U, X);
    // Fresnel: the water and the light above, mirrored at grazing angles; a sharp highlight.
    float fres = 0.02 + 0.98 * pow(1.0 - nv, 5.0);
    float3 refl = environment(reflect(-V, N), U);
    // In the room, the real room mirrored: ARKit's environment probe.
    if (RM.mode.x > 0.5 && RM.projZ.w > 0.5) {
        float3 e = envCube.sample(lin, reflect(-V, N)).rgb;
        refl = pow(e, float3(2.2)) * 0.8 / max(U.post.y, 0.05);
    }
    c += refl * fres * 1.4;
    float3 Hh = normalize(U.lightDir.xyz + V);
    c += float3(1.0, 0.97, 0.92) * pow(saturate(dot(N, Hh)), 900.0) * 0.8;
    // Wet: a broad soft sheen under the sharp highlight, and its own light caught on the surface.
    c += float3(0.8, 0.9, 1.0) * pow(saturate(dot(N, Hh)), 48.0) * 0.05 * U.daylight.x;
    // Rim of thin film at grazing angles: the glass catching colour.
    c += thinFilm(420.0 + 120.0 * in.s, nv) * pow(1.0 - nv, 3.0) * 0.04 * U.look.y;
    float alpha = 1.0 - U.mood4.z;
    return float4(c * alpha, alpha);
}

// MARK: The planula: a small ciliated oval, glowing

struct PlanulaOut {
    float4 position [[position]];
    float3 world;
    float3 normal;
    float3 local;     // on the unit sphere
    float3 camLocal;  // the camera, in the same unit space
};

vertex PlanulaOut planulaVertex(uint vid [[vertex_id]], const device float4 *verts [[buffer(0)]],
                                constant Uniforms &U [[buffer(1)]]) {
    float3 p = verts[vid * 2].xyz;
    float3 n = verts[vid * 2 + 1].xyz;
    float a = U.planula.x, c = U.planula.y;
    float3 scale = float3(c, a, c);
    float3 offset = float3(0.0, (U.bellA.y + U.bellA.z) * 0.5, 0.0);
    float3 ln = normalize(n / scale);
    float4 w = U.bellModel * float4(p * scale + offset, 1.0);
    float3x3 rot = float3x3(U.bellModel[0].xyz, U.bellModel[1].xyz, U.bellModel[2].xyz);
    float3 camObj = transpose(rot) * (U.camPos.xyz - U.bellModel[3].xyz) - offset;
    PlanulaOut o;
    o.position = U.viewProj * w;
    o.world = w.xyz;
    o.normal = (U.bellModel * float4(ln, 0.0)).xyz;
    o.local = p;
    o.camLocal = camObj / scale;
    return o;
}

// Where cell `i` of 8 sits when the planula has divided `level` times (0 to 3): first along its
// length, then across, then front to back.
float3 cellAt(int i, int level) {
    float y = level >= 1 ? (((i >> 2) & 1) == 1 ? 0.38 : -0.38) : 0.0;
    float x = level >= 2 ? (((i >> 1) & 1) == 1 ? 0.3 : -0.3) : 0.0;
    float z = level >= 3 ? ((i & 1) == 1 ? 0.28 : -0.28) : 0.0;
    return float3(x, y, z);
}

// A glassy cell, lit from within: the clear body refracts the water behind; inside it, cells
// divide 1, 2, 4, 8 as it ripens, each a soft luminous sphere with a brighter nucleus.
fragment float4 planulaFragment(PlanulaOut in [[stage_in]], constant Uniforms &U [[buffer(0)]],
                                constant ExpressionLight &X [[buffer(1)]], texture2d<float> scene [[texture(0)]],
                                constant RoomUniforms &RM [[buffer(2)]], depth2d<float> roomZ [[texture(1)]]) {
    if (hiddenByRoom(in.position, U, RM, roomZ)) { discard_fragment(); }
    constexpr sampler lin(filter::linear, address::clamp_to_edge);
    float3 N = normalize(in.normal);
    float3 V = normalize(U.camPos.xyz - in.world);
    float nv = saturate(dot(N, V));
    float2 uv = in.position.xy * U.screen.zw;
    float3 vn = (U.view * float4(N, 0.0)).xyz;
    float2 off = vn.xy * float2(1.0, -1.0) * 0.03 * (1.0 - nv);
    float3 c = float3(scene.sample(lin, uv - off * 0.9).r, scene.sample(lin, uv - off).g, scene.sample(lin, uv - off * 1.1).b);
    c *= mix(float3(1.0), U.hue1.rgb, 0.08);
    float glow = U.mood3.w;

    // The cells: trace the view ray through the unit sphere and find how near it passes each.
    float L = U.planula.w * 3.0;
    int level = min(int(L), 2);
    float f = smoothstep(0.15, 0.85, L - float(level));
    if (L >= 3.0) { level = 2; f = 1.0; }
    float rc = 0.5 * exp2(-L / 3.0) * 0.95;
    float3 dir = normalize(in.local - in.camLocal);
    float membrane = 0.0, fill = 0.0, nucleus = 0.0;
    for (int i = 0; i < 8; i++) {
        float3 ci = mix(cellAt(i, level), cellAt(i, level + 1), f);
        float tt = max(dot(ci - in.local, dir), 0.0);
        float d = length(in.local + dir * tt - ci);
        membrane = max(membrane, exp(-sq((d - rc) / (rc * 0.12))));
        fill = max(fill, smoothstep(rc, rc * 0.6, d));
        nucleus = max(nucleus, exp(-sq(d / (rc * 0.28))));
    }
    float3 cellC = mix(U.hue0.rgb, float3(1.0, 0.95, 0.9), 0.35);
    c += cellC * (fill * 0.05 + membrane * 0.22 + nucleus * 0.55) * (0.6 + 0.5 * glow);
    c += U.hue0.rgb * pow(nv, 2.0) * 0.04;
    // Rows of cilia as faint meridians, a rainbow packet running down them.
    float lam = atan2(in.local.z, in.local.x);
    float k = fract(lam / TAU * 16.0 + U.planula.z) - 0.5;
    float line = exp(-sq(k / 0.1)) * smoothstep(0.98, 0.7, abs(in.local.y));
    float fw = fract(in.local.y * -0.75 + 0.5 - U.mood4.w);
    float crest = smoothstep(0.0, 0.25, fw) * smoothstep(0.6, 0.3, fw);
    c += spectrum(fract(fw / 0.6 + 0.2 * nv)) * crest * line * (0.35 + 0.3 * U.mood3.y) * pow(1.0 - nv, 0.5);
    // Glass: a cool rim and the water mirrored at grazing angles.
    float fres = 0.02 + 0.98 * pow(1.0 - nv, 5.0);
    c += environment(reflect(-V, N), U) * fres * 2.0;
    c += float3(0.8, 0.9, 1.0) * pow(1.0 - nv, 4.0) * 0.12;
    c += float3(0.25, 1.0, 0.78) * U.mood2.w * U.mood2.w * 0.6 * (fill + 0.2);
    c += float3(1.0, 0.65, 0.35) * U.touch2.y * (fill * 0.3 + 0.05);
    // A dream, seen through the cell (DreamLight.swift).
    if (X.h.x > 0.001) {
        float du = (fract((atan2(in.local.z, in.local.x) - atan2(in.camLocal.z, in.camLocal.x)) / TAU + 0.5) - 0.5) * TAU;
        c += dreamLight(c, float2(du / 1.4, in.local.y), 0.5 - 0.5 * in.local.y, 0.9, U, X);
    }
    float alpha = U.mood4.z;
    return float4(c * alpha, alpha);
}

// Cilia: instanced hairs over the planula, beating in a metachronal wave that throws rainbow.
vertex RibbonOut ciliumVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant Uniforms &U [[buffer(0)]]) {
    float count = 1100.0;
    float fi = float(iid);
    float y = 1.0 - 2.0 * (fi + 0.5) / count;
    float r = sqrt(max(1.0 - y * y, 0.0));
    float phi = fi * 2.39996;
    float a = U.planula.x, c = U.planula.y;
    float3 base = float3(r * cos(phi) * c, y * a, r * sin(phi) * c);
    float3 n = normalize(float3(base.x / (c * c), base.y / (a * a), base.z / (c * c)));
    float3 tangent = normalize(float3(0.0, -1.0, 0.0) - n * dot(float3(0.0, -1.0, 0.0), n) + 1e-4);
    uint seg = vid / 2;
    float u = float(seg) / 5.0;
    float beat = sin(TAU * (y * 1.2 - U.mood4.w * 1.5));
    float len = c * 0.22;
    float3 p = base + n * len * u + tangent * len * (0.5 + 0.6 * beat) * u * u;
    float3 off = float3(0.0, (U.bellA.y + U.bellA.z) * 0.5, 0.0);
    float3 w = (U.bellModel * float4(p + off, 1.0)).xyz;
    float3 toCam = normalize(U.camPos.xyz - w);
    float3 dirW = normalize((U.bellModel * float4(n + tangent * beat * u, 0.0)).xyz);
    float3 side = normalize(cross(dirW, toCam)) * c * 0.007 * (1.0 - u * 0.6);
    float sgn = (vid & 1) ? 1.0 : -1.0;
    w += side * sgn;
    RibbonOut o;
    o.position = U.viewProj * float4(w, 1.0);
    o.world = w;
    o.across = sgn;
    o.along = u;
    o.kind = y;
    o.id = beat;
    o.alpha = U.mood4.z;
    return o;
}

fragment float4 ciliumFragment(RibbonOut in [[stage_in]], constant Uniforms &U [[buffer(0)]],
                               constant RoomUniforms &RM [[buffer(2)]], depth2d<float> roomZ [[texture(1)]]) {
    if (hiddenByRoom(in.position, U, RM, roomZ)) { discard_fragment(); }
    float core = 1.0 - abs(in.across);
    float fw = fract(in.kind * -0.75 + 0.5 - U.mood4.w);
    float crest = smoothstep(0.0, 0.25, fw) * smoothstep(0.6, 0.3, fw);
    float3 c = float3(0.7, 0.85, 1.0) * 0.12 + spectrum(fract(fw / 0.6 + in.along * 0.3)) * crest * 0.9;
    // Each cilium's tip catches the light.
    c += float3(0.85, 0.95, 1.0) * smoothstep(0.7, 1.0, in.along) * 0.35;
    float a = core * in.alpha * (1.0 - in.along * 0.5) * 0.5;
    return float4(c * a, 0.0);
}

// MARK: Post

fragment float4 copyFragment(FullscreenOut in [[stage_in]], texture2d<float> src [[texture(0)]]) {
    constexpr sampler pt(filter::nearest);
    return src.sample(pt, in.uv);
}

// Dual-filter (Kawase) bloom: a 13-tap-ish down and a tent up, energy-conserving, no threshold,
// so bright jelly light simply spreads.
fragment float4 downsampleFragment(FullscreenOut in [[stage_in]], texture2d<float> src [[texture(0)]],
                                   constant float2 &texel [[buffer(0)]]) {
    constexpr sampler lin(filter::linear, address::clamp_to_edge);
    float2 uv = in.uv, h = texel;
    float4 c = src.sample(lin, uv) * 4.0;
    c += src.sample(lin, uv + float2(-h.x, -h.y));
    c += src.sample(lin, uv + float2(h.x, -h.y));
    c += src.sample(lin, uv + float2(-h.x, h.y));
    c += src.sample(lin, uv + float2(h.x, h.y));
    return min(c / 8.0, float4(64.0));
}

fragment float4 upsampleFragment(FullscreenOut in [[stage_in]], texture2d<float> low [[texture(0)]],
                                 texture2d<float> high [[texture(1)]], constant float2 &texel [[buffer(0)]]) {
    constexpr sampler lin(filter::linear, address::clamp_to_edge);
    float2 uv = in.uv, h = texel;
    float4 c = low.sample(lin, uv + float2(-h.x * 2.0, 0.0));
    c += low.sample(lin, uv + float2(-h.x, h.y)) * 2.0;
    c += low.sample(lin, uv + float2(0.0, h.y * 2.0));
    c += low.sample(lin, uv + float2(h.x, h.y)) * 2.0;
    c += low.sample(lin, uv + float2(h.x * 2.0, 0.0));
    c += low.sample(lin, uv + float2(h.x, -h.y)) * 2.0;
    c += low.sample(lin, uv + float2(0.0, -h.y * 2.0));
    c += low.sample(lin, uv + float2(-h.x, -h.y)) * 2.0;
    return c / 12.0 + high.sample(lin, uv);
}

float3 aces(float3 x) {
    return saturate((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14));
}

// Composite: depth of field from the scene depth (focused on the creature), bloom, exposure,
// ACES tonemapping, vignette, and sRGB encoding.
fragment float4 compositeFragment(FullscreenOut in [[stage_in]], constant Uniforms &U [[buffer(0)]],
                                  texture2d<float> color [[texture(0)]], depth2d<float> depth [[texture(1)]],
                                  texture2d<float> blur1 [[texture(2)]], texture2d<float> blur2 [[texture(3)]],
                                  texture2d<float> bloom [[texture(4)]]) {
    constexpr sampler lin(filter::linear, address::clamp_to_edge);
    float2 uv = in.uv;
    float3 c = color.sample(lin, uv).rgb;
    constexpr sampler pt(filter::nearest, address::clamp_to_edge);
    float z = depth.sample(pt, uv);
    float coc = 0.0;
    if (z < 1.0) {
        float2 ndc = float2(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0);
        float4 w = U.invViewProj * float4(ndc, z, 1.0);
        float dist = length(w.xyz / w.w - U.camPos.xyz);
        coc = saturate(abs(dist - U.dof.x) / U.dof.y - 1.0) * U.dof.z;
    } else {
        coc = 0.35 * U.dof.z;
    }
    float3 b1 = blur1.sample(lin, uv).rgb, b2 = blur2.sample(lin, uv).rgb;
    float3 blurred = mix(b1, b2, smoothstep(0.4, 1.0, coc));
    c = mix(c, blurred, smoothstep(0.02, 0.5, coc));
    c += bloom.sample(lin, uv).rgb * U.post.x;
    c *= U.post.y;
    // Hue-preserving tonemap: compress by the brightest channel so saturated emissives (the rim,
    // the threads) keep their colour; only far past white do they bleach, as light really does.
    float peak = max(max(c.r, c.g), c.b);
    float3 hue = peak > 1e-5 ? c * (aces(float3(peak)).r / peak) : c;
    c = mix(hue, aces(c), smoothstep(4.0, 16.0, peak));
    float2 v = uv - 0.5;
    c *= 1.0 - U.post.w * smoothstep(0.25, 0.85, length(v * float2(1.0, 0.7)));
    c = pow(c, float3(1.0 / 2.2));
    return float4(c, 1.0);
}

// Present: the (upscaled) image, with a fine film grain at full resolution.
fragment float4 presentFragment(FullscreenOut in [[stage_in]], constant Uniforms &U [[buffer(0)]],
                                texture2d<float> src [[texture(0)]]) {
    constexpr sampler lin(filter::linear, address::clamp_to_edge);
    float3 c = src.sample(lin, in.uv).rgb;
    float g = hash21(in.position.xy + fract(U.camPos.w * 13.0) * 97.0) - 0.5;
    c += g * U.post.z;
    return float4(c, 1.0);
}
