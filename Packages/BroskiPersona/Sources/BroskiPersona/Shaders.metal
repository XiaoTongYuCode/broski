#include <metal_stdlib>
using namespace metal;

// Must match `PersonaUniforms` in Renderer.swift (all 16-byte aligned members).
struct PersonaUniforms {
    float4x4 viewProjection;  // camera, with the head's screen offset folded in
    float4x4 model;           // head pose (rotation + translation + scale)
    float4 eyes;              // lEyeBlink, rEyeBlink, smileEyes, glow
    float4 look;              // glowWidth, shading, dark (0…1), eyeScale
    float4 gaze;              // eyeOffset.x, eyeOffset.y, time, squint
    float4 body;              // neckTop.x, bodyShift.x, breath, neckTop.y (block units)
    float4 canvas;            // block center x, block center y (px), block size u (px), pixel scale
    float visibility;
};

// MARK: - Palettes

static float falloff(float2 delta, float2 radii) {
    float2 q = delta / radii;
    return exp(-dot(q, q));
}

// Broad overlapping colour fields under a milky rim. The warm light wraps
// around the jaw while the crown scatters towards pale rose.
static float3 headLight(float t, float facing) {
    float3 center = mix(float3(1.0, 0.92, 0.035), float3(1.0, 0.46, 0.09),
                        smoothstep(-1.06, -0.17, t));
    center = mix(center, float3(1.0, 0.32, 0.38), smoothstep(-0.51, 0.18, t));
    center = mix(center, float3(0.61, 0.35, 0.66), smoothstep(0.06, 1.12, t));
    float3 edge = mix(float3(1.0, 0.93, 0.055), float3(1.0, 0.80, 0.54),
                      smoothstep(-0.78, 0.19, t));
    edge = mix(edge, float3(0.90, 0.80, 0.86), smoothstep(-0.05, 1.0, t));
    float scatter = 1.0 - facing * facing;
    return mix(center, edge, scatter * (0.65 + 0.35 * scatter));
}

static float3 headDark(float t, float facing) {
    // The neck lights the underside of the jaw. Keep the crown deep blue
    // and let grazing angles pick up progressively more cyan toward the chin.
    float jaw = 1.0 - smoothstep(-0.85, 0.52, t);
    float rim = 1.0 - facing;
    float3 blue = mix(float3(0.015, 0.055, 0.92), float3(0.055, 0.29, 1.0),
                      1.0 - smoothstep(-0.25, 1.0, t));
    float3 edge = mix(float3(0.09, 0.36, 1.0), float3(0.68, 1.0, 1.0), jaw);
    float scatter = (0.32 + 0.68 * jaw) * (1.0 - pow(facing, 4.2));
    float3 color = mix(blue, edge, scatter);
    color = mix(color, float3(0.65, 0.98, 1.0), (0.17 + 0.55 * jaw) * rim * rim * rim);
    float bounce = 1.0 - smoothstep(-1.04, -0.29, t);
    return mix(color, float3(0.94, 1.0, 1.0), bounce * bounce);
}

// MARK: - SDF helpers

// Upper arc of a ring: the "^" of happy, smiling eyes.
static float sdArc(float2 p, float radius, float thickness, float halfAngle) {
    p.x = abs(p.x);
    float2 sc = float2(sin(halfAngle), cos(halfAngle));
    float d = (sc.y * p.x > sc.x * p.y) ? length(p - sc * radius) : abs(length(p) - radius);
    return d - thickness;
}

// Interpolate half-width with matching tangents at each traced shoulder landmark.
static float profileWidth(float y, float2 a, float2 b, float slopeA, float slopeB) {
    float span = b.x - a.x;
    float t = saturate((y - a.x) / span);
    return mix(a.y, b.y, t * t * (3.0 - 2.0 * t))
         + span * t * (1.0 - t) * ((1.0 - t) * slopeA - t * slopeB);
}

// Signed distance to one eye, in head object units. `side` is -1 (left) or +1 (right).
static float eyeDistance(float2 p, float side, float blink, float smile, float squint,
                         float scale, float2 offset) {
    float2 center = float2(0.164 * side, -0.055) + offset;
    float2 q = p - center;
    float open = saturate(1.0 - blink) * (1.0 - 0.65 * squint);
    float a = 0.21 * side * open;
    q = float2(cos(a) * q.x - sin(a) * q.y, sin(a) * q.x + cos(a) * q.y);

    // An upright oval closes into a short, rounded line.
    float2 radii = float2(0.063, mix(0.008, 0.074, open)) * scale;
    float oval = (length(q / radii) - 1.0) * min(radii.x, radii.y);
    float lid = length(float2(max(abs(q.x) - 0.069 * scale, 0.0), q.y)) - 0.008 * scale;
    float dEye = mix(lid, oval, smoothstep(0.0, 0.32, open));

    float dSmile = sdArc(q + float2(0.0, 0.035 * scale), 0.062 * scale, 0.0085, 1.15);
    return mix(dEye, dSmile, smoothstep(0.0, 1.0, smile));
}

// MARK: - Body (2D)

static float3 lightBody(float x, float y, float width) {
    float rim = saturate(abs(x) / width);
    float3 neck = mix(float3(1.0, 0.49, 0.095), float3(1.0, 0.87, 0.37), rim * rim);
    neck = mix(neck, float3(1.0, 0.87, 0.05), 1.0 - smoothstep(-0.08, 0.045, y));

    // Offset the warm and cool pools so their overlap follows the collar.
    float amber = falloff(float2(x - 0.10, y - 0.15), float2(0.15, 0.16));
    float3 shoulders = mix(float3(0.56, 0.43, 0.76), float3(1.0, 0.76, 0.24), amber);
    float3 haze = mix(float3(0.64, 0.75, 0.87), float3(0.71, 0.83, 0.75),
                      smoothstep(-0.24, 0.12, x));
    float spread = y + 0.27 * abs(x);
    float3 light = mix(neck, shoulders, smoothstep(0.075, 0.27, spread));
    light = mix(light, haze, smoothstep(0.16, 0.385, y + 0.12 * abs(x)));
    light = mix(light, float3(0.98, 1.0, 1.0), 0.56 * pow(rim, 4.0) * smoothstep(0.06, 0.28, y));
    return light;
}

static float3 darkBody(float x, float y, float glow) {
    // A cool, pale core spans the neck and fans out over the collarbones.
    float2 throat = float2(x, max(y - 0.045, 0.0));
    float energy = 0.91 + 0.12 * glow;
    float core = energy * falloff(throat, float2(0.215, 0.175));
    float spill = falloff(throat, float2(0.30, 0.36));
    float3 darkC = mix(float3(0.005, 0.05, 0.77), float3(0.055, 0.35, 1.0), spill);
    darkC = mix(darkC, float3(0.52, 0.86, 1.0), spill * spill);
    darkC = mix(darkC, float3(0.89, 0.93, 0.98), smoothstep(0.045, 0.98, core));
    return darkC;
}

struct BodyOut {
    float4 position [[position]];
};

vertex BodyOut bodyVertex(uint vid [[vertex_id]]) {
    // One oversized triangle covering the screen.
    float2 p = float2((vid << 1) & 2, vid & 2);
    BodyOut out;
    out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    return out;
}

fragment float4 bodyFragment(BodyOut in [[stage_in]], constant PersonaUniforms &u [[buffer(0)]]) {
    // Block space: origin at the persona block's centre, y down, 1 unit = block size.
    float2 p = (in.position.xy - u.canvas.xy) / u.canvas.z;
    float dark = u.look.z;
    float neckX = u.body.x;
    float shift = u.body.y;
    float breath = u.body.z;
    float headY = u.body.w;

    p.y -= breath * 0.004 * smoothstep(headY, 0.15, p.y);

    float2 collar = float2(0.046, 0.090);
    float2 shoulder = float2(0.169, 0.282);
    float2 outerEdge = float2(0.286, 0.382);
    float width;
    if (p.y < collar.x) {
        width = profileWidth(p.y, float2(min(headY, collar.x - 0.01), 0.081), collar, 0.0, 0.20);
    } else if (p.y < shoulder.x) {
        width = profileWidth(p.y, collar, shoulder, 0.20, 2.2);
    } else {
        width = profileWidth(p.y, shoulder, outerEdge, 2.2, 0.0);
    }
    // Narrow the hidden end so its corners stay inside even the smallest head.
    width *= mix(0.55, 1.0, smoothstep(headY, headY + 0.085, p.y));
    float bodyCenter = mix(neckX, shift, smoothstep(headY, outerEdge.x, p.y));
    float d = max(abs(p.x - bodyCenter) - width, headY - p.y);
    float soft = mix(0.001, 0.035, smoothstep(0.24, 0.48, p.y)) + u.canvas.w;
    float alpha = 1.0 - smoothstep(-soft, soft, d);
    float x = p.x - bodyCenter;

    // Elliptical falloff keeps the sternum visible below both shoulders.
    float2 chest = float2(x / 0.443, max(p.y - 0.16, 0.0) / 0.355);
    float radius = length(chest);
    float mist = 1.0 - smoothstep(0.37, 1.25, radius);
    float silhouette = 1.0 - smoothstep(0.76, 1.15, radius);
    alpha *= mix(mist, silhouette, dark);

    // Paint the light spilling onto the backdrop independently of the silhouette.
    float2 fromNeck = p - float2(neckX, 0.035);
    float aura = 0.45 * dark * falloff(fromNeck, float2(0.47, 0.45));
    if (alpha + aura < 0.001) discard_fragment();

    float3 surface;
    if (dark <= 0.0) {
        surface = lightBody(x, p.y, width);
    } else if (dark >= 1.0) {
        surface = darkBody(x, p.y, u.eyes.w);
    } else {
        surface = mix(lightBody(x, p.y, width), darkBody(x, p.y, u.eyes.w), dark);
    }
    float3 backdrop = mix(float3(0.035, 0.07, 0.26), float3(0.37, 0.46, 0.66),
                          falloff(fromNeck, float2(0.24, 0.22)));
    float behind = aura * (1.0 - alpha);
    float3 color = surface * alpha + backdrop * behind;
    return float4(color, alpha + behind) * u.visibility;
}

// MARK: - Head (3D)

struct HeadIn {
    float3 position [[attribute(0)]];
    float3 normal [[attribute(1)]];
};

struct HeadOut {
    float4 position [[position]];
    float3 object;
    float3 normal;   // world space
    float3 world;
};

vertex HeadOut headVertex(HeadIn in [[stage_in]], constant PersonaUniforms &u [[buffer(1)]]) {
    // Shallow the cranium and fill the lower cheek. Transform normals by
    // the inverse transpose of the deformation so the rim follows the jaw.
    float cheek = saturate(-in.position.y / 0.42);
    float chin = saturate((-in.position.y - 0.33) / 0.27);
    float width = 0.98 + 0.045 * smoothstep(0.0, 1.0, cheek) - 0.12 * chin * chin;
    float3 scale = float3(width, 1.0, 0.83);
    float3 point = in.position * scale;
    float3 normal = in.normal / scale;
    float slope = -0.045 * 6.0 * cheek * (1.0 - cheek) / 0.42 + 0.24 * chin / 0.27;
    normal.y -= normal.x * in.position.x * slope;
    float4 world = u.model * float4(point, 1.0);
    HeadOut out;
    out.position = u.viewProjection * world;
    out.object = in.position;
    out.normal = normalize((u.model * float4(normal, 0.0)).xyz);
    out.world = world.xyz;
    return out;
}

fragment float4 headFragment(HeadOut in [[stage_in]], constant PersonaUniforms &u [[buffer(0)]],
                             constant float3 &cameraPosition [[buffer(1)]]) {
    float3 n = normalize(in.normal);
    float3 v = normalize(cameraPosition - in.world);
    float facing = saturate(dot(n, v));
    float dark = u.look.z;

    // Height on the head, -1 at the chin, +1 at the crown.
    float t = clamp((in.object.y + 0.03) / 0.59, -1.0, 1.0);
    float side = in.object.x / 0.41;
    float3 light = headLight(t + side * 0.025, facing);
    float3 darkC = headDark(t, facing);
    float3 color = mix(light, darkC, dark);

    // Optional shading (the reference runs it at 0: a flat, emissive look).
    float3 L = normalize(float3(-0.4, 0.8, 0.6));
    float lambert = 0.55 + 0.45 * saturate(dot(n, L));
    color *= mix(1.0, lambert, u.look.y);

    // Eyes: flat glowing shapes painted on the face plane.
    float2 p = in.object.xy;
    float onFace = smoothstep(0.18, 0.32, in.object.z);
    float blinkL = u.eyes.x, blinkR = u.eyes.y, smile = u.eyes.z, glow = u.eyes.w;
    float scale = u.look.w;
    float2 offset = u.gaze.xy * float2(0.030, 0.020);
    float dL = eyeDistance(p, -1.0, blinkL, smile, u.gaze.w, scale, offset);
    float dR = eyeDistance(p, 1.0, blinkR, smile, u.gaze.w, scale, offset);
    float de = min(dL, dR);
    float aa = max(fwidth(de), 1e-4) * 0.9;
    float core = (1.0 - smoothstep(-aa, aa, de)) * onFace;
    float width = 0.006 + u.look.x * 0.045;
    float halo = glow * exp(-max(de, 0.0) / width) * onFace;

    float3 haloColor = mix(float3(1.0, 0.93, 0.86), float3(0.80, 0.90, 1.0), dark);
    color = mix(color, haloColor, saturate(halo * 0.70));
    color = mix(color, float3(1.0), core);

    // Soft silhouette: the edge melts into the background, like the blurred reference.
    float alpha = smoothstep(0.0, 0.13, facing) * u.visibility;
    return float4(color * alpha, alpha);
}
