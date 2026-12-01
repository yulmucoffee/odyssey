#include <metal_stdlib>
using namespace metal;

// Shared with Swift (FrameUniforms in Renderer.swift). float4 only.
struct FrameUniforms {
    float4 camRight;     // xyz: world right,   w: tan(halfFovX)
    float4 camUp;        // xyz: world up,      w: tan(halfFovY)
    float4 camForward;   // xyz: world forward, w: exposure
    float4 viewport;     // xy: pixels, z: time (s), w: pixel angular size (rad)
    float4 sky;          // x: sky gain, y: star gain, z: star sigma px, w: grain amount
    float4 camPosLy;     // xyz: observer position (ly, J2000 equatorial, Sun at origin), w: star flux clamp
};

// Shared with Swift (HeroUniforms). One resolved body: planet, moon or star.
struct HeroUniforms {
    float4 center;       // xyz: camera-relative centre in body radii, w: surface model (0 regolith,1 rocky,2 earth,3 gas,4 star)
    float4 bodyX;        // rows of world->body rotation; w: unused
    float4 bodyY;
    float4 bodyZ;
    float4 sunDir;       // xyz: direction from body to light (world), w: irradiance at body
    float4 atmosphere;   // rgb scattering colour × strength, w: scale height (radii)
    float4 ring;         // x: inner, y: outer (radii), z: has ring, w: texture kind (0 equirect, 1 moon cube)
    float4 tint;         // rgb multiply on albedo, w: has night map
    float4 star;         // rgb star colour (lum 1), w: surface radiance
    float4 misc;         // x: has clouds, y: cloud drift (rad), z: point energy (unresolved), w: mean albedo
};

struct StarRecord { packed_float3 pos; packed_float3 rgb; };

// ------------------------------------------------------------------ helpers
static float3 camRay(constant FrameUniforms& u, float2 uv) {
    float2 ndc = float2(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0);
    return normalize(u.camForward.xyz + ndc.x * u.camRight.w * u.camRight.xyz + ndc.y * u.camUp.w * u.camUp.xyz);
}

static float hash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

static float hash13(float3 p) {
    p = fract(p * 0.1031);
    p += dot(p, p.zyx + 31.32);
    return fract((p.x + p.y) * p.z);
}

static float vnoise(float3 p) {
    float3 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float n000 = hash13(i), n100 = hash13(i + float3(1,0,0)), n010 = hash13(i + float3(0,1,0)), n110 = hash13(i + float3(1,1,0));
    float n001 = hash13(i + float3(0,0,1)), n101 = hash13(i + float3(1,0,1)), n011 = hash13(i + float3(0,1,1)), n111 = hash13(i + float3(1,1,1));
    return mix(mix(mix(n000, n100, f.x), mix(n010, n110, f.x), f.y), mix(mix(n001, n101, f.x), mix(n011, n111, f.x), f.y), f.z);
}

struct FSOut { float4 position [[position]]; float2 uv; };

vertex FSOut fullscreenVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    FSOut o;
    o.position = float4(p * 2.0 - 1.0, 0, 1);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

// ------------------------------------------------------------------ sky (diffuse Milky Way, J2000 cube)
fragment half4 skyFragment(FSOut in [[stage_in]],
                           constant FrameUniforms& u [[buffer(0)]],
                           texturecube<float> sky [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float3 d = camRay(u, in.uv);
    float3 c = sky.sample(s, d).rgb * u.sky.x;
    return half4(half3(c), 1);
}

// ------------------------------------------------------------------ stars (instanced PSF sprites, real 3D parallax)
struct StarOut {
    float4 position [[position]];
    float2 offsetPx;
    float3 energy;
    float sigma;
    float radius;
};

vertex StarOut starVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                          constant FrameUniforms& u [[buffer(0)]],
                          const device StarRecord* stars [[buffer(1)]]) {
    StarOut o;
    StarRecord s = stars[iid];
    float3 rel = float3(s.pos) - u.camPosLy.xyz;
    float d2 = max(dot(rel, rel), 1e-6);
    float3 d = rel * rsqrt(d2);
    float z = dot(d, u.camForward.xyz);
    float3 e = float3(s.rgb) / d2 * u.sky.y * u.camForward.w;
    float lum = dot(e, float3(0.2126, 0.7152, 0.0722));
    if (lum > u.camPosLy.w) { e *= u.camPosLy.w / lum; lum = u.camPosLy.w; }
    float sigma = u.sky.z;
    float radius = clamp(3.0 * sigma + 6.0 * sqrt(lum), 3.0 * sigma, 64.0);
    if (z <= 0.01 || lum < 0.0004) { o.position = float4(2, 2, 2, 1); return o; }
    float2 ndc = float2(dot(d, u.camRight.xyz) / (z * u.camRight.w), dot(d, u.camUp.xyz) / (z * u.camUp.w));
    float2 corner = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
    float2 px = corner * radius;
    o.position = float4(ndc + px * 2.0 / u.viewport.xy, 0, 1);
    o.offsetPx = px;
    o.energy = e;
    o.sigma = sigma;
    o.radius = radius;
    return o;
}

static float3 psf(float r2, float s2, float3 energy) {
    float core = exp(-0.5 * r2 / s2) / (6.2831853 * s2);
    float halo = 0.012 / (6.2831853 * s2 * 9.0) * pow(1.0 + r2 / (s2 * 9.0), -2.5);
    return energy * (core + halo);
}

fragment half4 starFragment(StarOut in [[stage_in]]) {
    float r2 = dot(in.offsetPx, in.offsetPx);
    float fade = 1.0 - smoothstep(in.radius * 0.7, in.radius, sqrt(r2));
    return half4(half3(psf(r2, in.sigma * in.sigma, in.energy) * fade), 0);
}

// ------------------------------------------------------------------ hero bodies
static float3 toBody(constant HeroUniforms& h, float3 v) {
    return float3(dot(h.bodyX.xyz, v), dot(h.bodyY.xyz, v), dot(h.bodyZ.xyz, v));
}
static float3 toWorld(constant HeroUniforms& h, float3 v) {
    return h.bodyX.xyz * v.x + h.bodyY.xyz * v.y + h.bodyZ.xyz * v.z;
}

// Equirect lookup with seam-free derivatives (prime meridian at the centre, east to the right).
static float2 equirectUV(float3 nb) {
    return float2(0.5 + atan2(nb.y, nb.x) * 0.15915494, 0.5 - asin(clamp(nb.z, -1.0, 1.0)) * 0.31830989);
}
static float4 sampleEquirect(texture2d<float> t, sampler s, float2 uv) {
    float2 dx = dfdx(uv), dy = dfdy(uv);
    if (abs(dx.x) > 0.5) dx.x -= sign(dx.x);
    if (abs(dy.x) > 0.5) dy.x -= sign(dy.x);
    return t.sample(s, uv, gradient2d(dx, dy));
}

// Cheap single-scattering atmosphere along the view ray (exponential shell, Chapman-like path length).
static float3 atmosphereGlow(constant HeroUniforms& h, float3 rd, float3 c, float b, float tHit, bool hit) {
    float H = h.atmosphere.w;
    if (H <= 0.0) return float3(0);
    float3 L = h.sunDir.xyz;
    float alt = max(b - 1.0, 0.0);
    float density;
    float3 samplePos;
    if (hit) {
        // looking down through the shell onto the surface: path ~ H / mu
        float3 p = rd * tHit - c;
        float mu = max(dot(normalize(p), -rd), 0.05);
        density = H / mu * 0.8;
        samplePos = normalize(p);
    } else {
        density = exp(-alt / H) * sqrt(6.2831853 * b * H);
        samplePos = normalize(rd * dot(rd, c) - c);
    }
    float lit = smoothstep(-0.25, 0.35, dot(samplePos, L));
    float cosT = dot(rd, L);
    float phase = 0.75 * (1.0 + cosT * cosT) + 1.2 * pow(saturate(cosT), 8.0);   // Rayleigh + a little forward Mie
    float3 tau = h.atmosphere.rgb * density * 9.0;
    return (1.0 - exp(-tau)) * lit * phase * h.sunDir.w * 0.55;
}

fragment half4 heroFragment(FSOut in [[stage_in]],
                            constant FrameUniforms& u [[buffer(0)]],
                            constant HeroUniforms& h [[buffer(1)]],
                            texture2d<float> albedoMap [[texture(0)]],
                            texture2d<float> nightMap [[texture(1)]],
                            texture2d<float> cloudMap [[texture(2)]],
                            texture2d<float> ringMap [[texture(3)]],
                            texturecube<float> moonAlbedo [[texture(4)]],
                            texturecube<float> moonSlope [[texture(5)]]) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(4));
    constexpr sampler sc(filter::linear, address::clamp_to_edge);
    float3 rd = camRay(u, in.uv);
    float3 c = h.center.xyz;
    float model = h.center.w;
    float dist = length(c);
    float pixAng = u.viewport.w;
    float3 L = h.sunDir.xyz;

    // ---------- unresolved: a point of light with the body's integrated brightness
    float rPx = asin(min(1.0 / dist, 1.0)) / pixAng;
    float tc = dot(rd, c);
    if (rPx < 1.2) {
        if (tc <= 0.0) discard_fragment();
        float ang = acos(clamp(tc / dist, -1.0, 1.0)) / pixAng;
        float sigma = u.sky.z;
        float3 tint = model > 3.5 ? h.star.rgb : h.tint.rgb;
        float3 e = tint * h.misc.z * u.camForward.w;
        float3 col = psf(ang * ang, sigma * sigma, e);
        if (dot(col, float3(1)) < 1e-5) discard_fragment();
        return half4(half3(col), 0);
    }

    float3 closest = rd * tc - c;
    float b = length(closest);
    float edgePx = (1.0 - b) / (dist * pixAng);
    float coverage = saturate(edgePx + 0.5);
    bool hit = tc > 0.0 && b < 1.0;
    float tHit = hit ? tc - sqrt(max(1.0 - b * b, 0.0)) : 1e9;

    float3 col = float3(0);
    float alpha = 0.0;

    // ---------- star: limb-darkened disc, granulation, glow
    if (model > 3.5) {
        float3 sc3 = h.star.rgb;
        float glow = 0.0;
        if (tc > 0.0) {
            float rr = max(b, 1.0);
            glow = 0.035 * pow(rr, -3.0) + 0.006 * pow(rr, -1.5);
        }
        float3 outCol = sc3 * h.star.w * glow * 1.2 * u.camForward.w;
        if (hit) {
            float3 n = normalize(rd * tHit - c);
            float mu = saturate(dot(n, -rd));
            float limb = 1.0 - 0.62 * (1.0 - mu) - 0.18 * (1.0 - mu) * (1.0 - mu);
            float3 nb = toBody(h, n);
            float gran = vnoise(nb * 90.0 + u.viewport.z * 0.02) * 0.6 + vnoise(nb * 220.0) * 0.4;
            float3 surf = sc3 * h.star.w * limb * (0.92 + 0.16 * gran);
            // limb reddening
            surf *= mix(float3(1.0, 0.78, 0.6), float3(1.0), sqrt(mu));
            outCol = mix(outCol, surf * u.camForward.w, coverage);
            return half4(half3(outCol), half(coverage));
        }
        if (dot(outCol, float3(1)) < 1e-5) discard_fragment();
        return half4(half3(outCol), 0);
    }

    // ---------- planets and moons
    if (hit) {
        float3 ng = normalize(rd * tHit - c);
        float3 nb = toBody(h, ng);
        float3 albedo;
        float3 nShade = ng;
        if (h.ring.w > 0.5) {
            albedo = moonAlbedo.sample(s, nb).rgb;
            float2 enc = moonSlope.sample(s, nb).rg;
            float2 slope = tan(clamp(enc, -0.98, 0.98) * 1.5707963);
            float3 east = normalize(cross(float3(0, 0, 1), nb) + float3(1e-5, 0, 0));
            float3 north = cross(nb, east);
            nShade = toWorld(h, normalize(nb - slope.x * east - slope.y * north));
        } else {
            albedo = sampleEquirect(albedoMap, s, equirectUV(nb)).rgb;
        }
        albedo *= h.tint.rgb;

        float mu0 = dot(nShade, L);
        float mu = max(dot(nShade, -rd), 1e-3);
        float mu0g = dot(ng, L);
        float lit;
        if (model < 0.5) {            // regolith: Lommel–Seeliger + opposition surge
            float ls = max(mu0, 0.0) / (max(mu0, 0.0) + mu);
            float phase = acos(clamp(dot(L, -rd), -1.0, 1.0));
            lit = (1.7 * ls + 0.15 * max(mu0, 0.0)) * (1.0 + 0.35 * exp(-phase / 0.08));
            lit *= smoothstep(-0.08, 0.02, mu0g);
        } else if (model < 2.5) {     // rocky / earth: Lambert with a soft terminator
            lit = max(mu0, 0.0);
        } else {                      // gas giants: Minnaert limb darkening
            float k = 0.85;
            lit = pow(max(mu0, 0.0), k) * pow(mu, k - 1.0);
            lit = min(lit, 2.0);
        }
        float3 rad = albedo * lit * h.sunDir.w;

        if (model > 1.5 && model < 2.5) {   // Earth: clouds, ocean glint, city lights
            float2 uv = equirectUV(nb);
            float cloud = 0.0;
            if (h.misc.x > 0.5) {
                float2 cuv = uv + float2(h.misc.y * 0.15915494, 0);
                cloud = sampleEquirect(cloudMap, s, cuv).r;
                cloud = smoothstep(0.08, 0.9, cloud);
            }
            float ocean = saturate((albedo.b - albedo.r) * 6.0) * (1.0 - cloud);
            float3 hv = normalize(L - rd);
            float spec = pow(saturate(dot(ng, hv)), 180.0) * 2.5 + pow(saturate(dot(ng, hv)), 18.0) * 0.08;
            rad += ocean * spec * h.sunDir.w * float3(1.0, 0.92, 0.8) * step(0.0, mu0g);
            rad = mix(rad, float3(0.92) * max(mu0g, 0.0) * h.sunDir.w, cloud * 0.95);
            if (h.tint.w > 0.5) {
                float night = smoothstep(0.08, -0.12, mu0g);
                float3 lights = sampleEquirect(nightMap, s, uv).rgb;
                rad += lights * lights * float3(1.0, 0.78, 0.5) * 0.06 * night * (1.0 - cloud * 0.8);
            }
        }

        // Saturn: ring shadow on the planet
        if (h.ring.z > 0.5) {
            float3 pn = h.bodyZ.xyz;
            float3 p = rd * tHit - c;   // body-centred hit, in radii
            float denom = dot(L, pn);
            if (abs(denom) > 1e-4) {
                float t = -dot(p, pn) / denom;
                if (t > 0.0) {
                    float r = length(p + L * t);
                    if (r > h.ring.x && r < h.ring.y) {
                        float a = ringMap.sample(sc, float2((r - h.ring.x) / (h.ring.y - h.ring.x), 0.5)).a;
                        rad *= 1.0 - a * 0.85;
                    }
                }
            }
        }
        rad += albedo * 0.00025;   // faint ambient (earthshine / starlight)
        col = rad;
        alpha = coverage;
    }

    // atmosphere rim (in front of the surface and as a halo beyond the limb)
    if (tc > 0.0) col += atmosphereGlow(h, rd, c, b, tHit, hit);

    // ---------- rings (in front of or behind the planet)
    if (h.ring.z > 0.5) {
        float3 pn = h.bodyZ.xyz;
        float denom = dot(rd, pn);
        if (abs(denom) > 1e-5) {
            float t = dot(c, pn) / denom;
            if (t > 0.0) {
                float3 p = rd * t - c;
                float r = length(p);
                if (r > h.ring.x && r < h.ring.y) {
                    float4 rs = ringMap.sample(sc, float2((r - h.ring.x) / (h.ring.y - h.ring.x), 0.5));
                    float a = rs.a;
                    // planet shadow on the rings
                    float tl = dot(-p, L);
                    float bl = length(p + L * tl);
                    float shadow = (tl > 0.0 && bl < 1.0) ? 0.04 : 1.0;
                    float litSide = sign(dot(L, pn)) == sign(dot(-rd, pn)) ? 1.0 : 0.35;  // unlit face transmits a little
                    float3 rc = rs.rgb * float3(1.0, 0.94, 0.84) * h.sunDir.w * shadow * litSide * 0.9;
                    float wr = fwidth(r) * 1.5;
                    a *= smoothstep(h.ring.x, h.ring.x + wr, r) * (1.0 - smoothstep(h.ring.y - wr, h.ring.y, r));
                    if (!hit || t < tHit) {
                        col = rc * a + col * (1.0 - a);
                        alpha = a + alpha * (1.0 - a);
                    }
                }
            }
        }
    }

    col *= u.camForward.w;
    if (alpha <= 0.0 && dot(col, float3(1)) < 1e-6) discard_fragment();
    return half4(half3(col), half(alpha));
}

// ------------------------------------------------------------------ post: tone map + grain
static float3 agxDefault(float3 v) {
    const float3x3 inset = float3x3(float3(0.842479, 0.0423282, 0.0423756),
                                    float3(0.0784336, 0.878468, 0.0784336),
                                    float3(0.0792237, 0.0791661, 0.879142));
    const float3x3 outset = float3x3(float3(1.19688, -0.0528968, -0.0529716),
                                     float3(-0.0980209, 1.15190, -0.0980435),
                                     float3(-0.0990297, -0.0989612, 1.15107));
    const float minEv = -12.47393, maxEv = 4.026069;
    v = inset * max(v, 1e-10);
    v = clamp(log2(v), minEv, maxEv);
    v = (v - minEv) / (maxEv - minEv);
    float3 v2 = v * v, v4 = v2 * v2;
    v = 15.5 * v4 * v2 - 40.14 * v4 * v + 31.96 * v4 - 6.868 * v2 * v + 0.4298 * v2 + 0.1191 * v - 0.00232;
    v = outset * v;
    return pow(max(v, 0.0), 2.2);
}

fragment half4 postFragment(FSOut in [[stage_in]],
                            constant FrameUniforms& u [[buffer(0)]],
                            texture2d<float> hdr [[texture(0)]],
                            constant float4& fade [[buffer(1)]]) {
    uint2 p = uint2(in.position.xy);
    float3 c = hdr.read(p).rgb;
    float3 m = agxDefault(c);
    m = max(m - 0.0015, 0.0) * 1.0015;
    m *= fade.x;   // re-acquisition dip
    float n = hash12(in.position.xy + fract(u.viewport.z * 7.13) * 911.0) - 0.5;
    m += n * (1.0 / 255.0 + u.sky.w * sqrt(max(dot(m, float3(0.333)), 0.0)));
    return half4(half3(max(m, 0.0)), 1);
}
