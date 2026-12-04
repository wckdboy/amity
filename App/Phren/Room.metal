// Into the room: the phone's camera image as the world behind the creature, with LiDAR depth so
// real things hide it, its own light splashed onto real walls and floor with caustic ripples, and
// a soft contact shadow below it. Drawn in the scene pass in place of the water, which pours out
// through the screen on the way in (`RoomUniforms.mode.y`, the pour level) and refills on the way out.
//
// The camera image is display-referred. It is made linear and passed through the inverse of the
// composite's tonemapping, so after bloom-free compositing it comes back as it was, and the
// creature, lit in HDR, sits in it with matched exposure.

#include <metal_stdlib>
using namespace metal;

// Mirrors the first fields of `Uniforms` in Renderer.metal that this file reads.
struct Uniforms {
    float4x4 viewProj;
    float4x4 invViewProj;
    float4x4 view;
    float4x4 bellModel;
    float4 camPos;
    float4 screen;
    float4 lightDir;
    float4 fog;
    float4 waterTop;
    float4 waterBottom;
    float4 hue0, hue1, hue2;
    float4 bellA, bellB, bellC, bellD, bellE;
    float4 mood, mood2, mood3, mood4;
    float4 burst, touch, touch2, planula, dof, post, seabed, worldA, worldB, look, slosh;
    float4 creatureLight;
    float4 creatureColor;
};

// Must match `RoomUniforms` in Renderer.swift.
struct RoomUniforms {
    float4 mode;     // in room (0..1), pour level, camera is YCbCr (1) or RGB (0), has depth
    float4 image0;   // view uv -> image uv: a, c, tx
    float4 image1;   // b, d, ty
    float4 projZ;    // proj[2][2], proj[3][2], metres per body unit, has environment
    float4 ambient;  // white balance rgb, ambient light (0 dark .. 1 bright)
    float4 splash;   // light splash strength, contact shadow strength, caustic time, 0
};

struct FullscreenOut {
    float4 position [[position]];
    float2 uv;
};

namespace {

float sq(float x) { return x * x; }

// The composite's tonemap, inverted, so a display-referred colour survives it unchanged.
float inverseAces(float y) {
    y = clamp(y, 0.0, 0.985);
    float a = 2.51 - 2.43 * y;
    float b = 0.03 - 0.59 * y;
    float c = -0.14 * y;
    return (-b + sqrt(max(b * b - 4.0 * a * c, 0.0))) / (2.0 * a);
}

float caustic(float2 p, float t) {
    float2 q = p * 1.7;
    for (int i = 0; i < 3; i++) {
        float fi = float(i);
        q += float2(sin(q.y * 1.3 + t * 0.55 + fi * 1.7), cos(q.x * 1.1 - t * 0.47 + fi * 2.3)) * 0.55;
    }
    float v = abs(sin(q.x) + sin(q.y) + 0.6 * sin((q.x + q.y) * 0.7));
    return exp(-v * v * 6.0);
}

}  // namespace

struct RoomOut {
    float4 color [[color(0)]];
    float depth [[depth(any)]];
};

fragment RoomOut roomBackgroundFragment(FullscreenOut in [[stage_in]], constant Uniforms &U [[buffer(0)]],
                                        constant RoomUniforms &R [[buffer(2)]],
                                        texture2d<float> cameraY [[texture(0)]], texture2d<float> cameraCbCr [[texture(1)]],
                                        texture2d<float> roomDepth [[texture(2)]]) {
    constexpr sampler lin(filter::linear, address::clamp_to_edge);
    float2 uv = in.uv;
    // The pour: entering, the water drains from the top and the room shows through; leaving, it
    // refills from below. A wavering waterline with a bright meniscus.
    float level = R.mode.y;
    float wave = 0.012 * sin(uv.x * 23.0 + U.camPos.w * 3.1) + 0.008 * sin(uv.x * 41.0 - U.camPos.w * 4.7);
    float line = uv.y - (level + wave);
    float mask = smoothstep(0.006, -0.006, line);
    if (mask < 0.5 && level < 1.05) { discard_fragment(); }

    float2 img = float2(R.image0.x * uv.x + R.image0.y * uv.y + R.image0.z,
                        R.image1.x * uv.x + R.image1.y * uv.y + R.image1.z);
    float3 rgb;
    if (R.mode.z > 0.5) {
        float y = cameraY.sample(lin, img).r;
        float2 cbcr = cameraCbCr.sample(lin, img).rg - 0.5;
        rgb = float3(y + 1.402 * cbcr.y, y - 0.3441 * cbcr.x - 0.7141 * cbcr.y, y + 1.772 * cbcr.x);
    } else {
        rgb = cameraY.sample(lin, img).rgb;
    }
    rgb = saturate(rgb);
    float3 lin3 = pow(rgb, float3(2.2));
    float3 c = float3(inverseAces(lin3.r), inverseAces(lin3.g), inverseAces(lin3.b)) / max(U.post.y, 0.05);

    // Depth: metres from LiDAR, as this projection's depth, so real things hide the creature.
    float d = 50.0;
    if (R.mode.w > 0.5) { d = max(roomDepth.sample(lin, img).r, 0.05); }
    // While the water is still pouring out the creature is drawn in the pool's view, so the
    // room's depth only applies once it is out in the room.
    float zClip = R.mode.x > 0.5 ? (R.projZ.x * (-d) + R.projZ.y) / d : 1.0;

    // Where this pixel is in the creature's (body) units.
    float2 ndc = float2(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0);
    float4 a = U.invViewProj * float4(ndc, 0.0, 1.0);
    float4 b = U.invViewProj * float4(ndc, 1.0, 1.0);
    float3 ro = a.xyz / a.w;
    float3 rd = normalize(b.xyz / b.w - ro);
    float3 fwd = -normalize(float3(U.view[0][2], U.view[1][2], U.view[2][2]));
    float scale = max(R.projZ.z, 1e-4);
    float3 p = ro + rd * ((d / scale) / max(dot(rd, fwd), 0.05));
    float3 n = normalize(cross(dfdx(p), dfdy(p)));
    if (dot(n, -rd) < 0.0) { n = -n; }

    if (R.mode.x > 0.5 && R.mode.w > 0.5) {
        // Its own light on real surfaces: wrapped diffuse, falling off with distance, rippling
        // with caustics as if seen through water; stronger in a dark room.
        float3 toC = U.creatureLight.xyz - p;
        float dist2 = dot(toC, toC);
        // A pool of light a few tens of centimetres across (about 6 body units).
        float range = 3.0 + 3.0 * U.bellA.x;
        float fall = exp(-dist2 / (range * range));
        float lambert = saturate(dot(n, normalize(toC)) * 0.7 + 0.3);
        float rip = 0.55 + 0.9 * caustic(p.xz * 0.9 + p.y * 0.3, R.splash.z);
        float dark = 1.0 - R.ambient.w;
        float3 splash = U.creatureColor.rgb * U.creatureLight.w * fall * lambert * rip;
        // A cell's light is a speck; an adult's a lamp: the pool grows with the bell's size.
        float size = saturate(U.bellA.x);
        c += splash * R.splash.x * (0.05 + 0.9 * dark * dark) * (lin3 * 0.6 + 0.02) * 3.0 * size * size;

        // Contact shadow: a soft darkening on the surface below it.
        float R0 = U.bellA.x;
        float2 dxz = p.xz - U.creatureLight.xz;
        float below = U.creatureLight.y - p.y;
        float up = saturate(n.y);
        float sh = exp(-dot(dxz, dxz) / sq(R0 * 1.6)) * smoothstep(0.0, R0 * 0.5, below) * exp(-below / (R0 * 8.0)) * up;
        c *= 1.0 - sh * R.splash.y;

        // Resting on a surface, its light pools on what it touches: a small bright glow inside
        // the shadow, gone once it lifts a few bell heights away.
        float near = exp(-max(below, 0.0) / (R0 * 1.2)) * step(0.0, below);
        float pool = exp(-dot(dxz, dxz) / sq(R0 * 1.1)) * near * up;
        float3 glow = U.creatureColor.rgb * U.creatureLight.w * pool * (lin3 * 0.8 + 0.03);
        c += glow * R.splash.x * (0.15 + 0.85 * dark) * size * 1.5;
    }

    // The meniscus: a thin bright line where the water meets the air.
    c += float3(0.6, 0.85, 1.0) * exp(-sq(line / 0.004)) * 0.6 * step(level, 1.04);

    RoomOut o;
    o.color = float4(c, 1.0);
    o.depth = zClip;
    return o;
}
