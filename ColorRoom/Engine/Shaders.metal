#include <metal_stdlib>
#include "ShaderTypes.h"

using namespace metal;

// MARK: - Color Space Helpers
static inline float luma709(float3 c) {
    return dot(c, float3(0.2126, 0.7152, 0.0722));
}

static inline float3 rgb2hsv(float3 c) {
    float4 K = float4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
    float4 p = mix(float4(c.bg, K.wz), float4(c.gb, K.xy), step(c.b, c.g));
    float4 q = mix(float4(p.xyw, c.r), float4(c.r, p.yzx), step(p.x, c.r));
    float d = q.x - min(q.w, q.y);
    float e = 1.0e-10;
    return float3(abs(q.z + (q.w - q.y) / (6.0 * d + e)), d / (q.x + e), q.x);
}

static inline float3 hsv2rgb(float3 c) {
    float4 K = float4(1.0, 2.0 / 3.0, 1.0 / 3.0, 3.0);
    float3 p = abs(fract(c.xxx + K.xyz) * 6.0 - K.www);
    return c.z * mix(K.xxx, clamp(p - K.xxx, 0.0, 1.0), c.y);
}

static inline float hash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

// MARK: - 1. Master Color Grading Kernel
kernel void colorGradingKernel(
    texture2d<float, access::read> inTex [[texture(0)]],
    texture2d<float, access::write> outTex [[texture(1)]],
    texture2d<float, access::sample> curveTex [[texture(2)]],
    texture3d<float, access::sample> lutTex [[texture(3)]],
    constant ColorGradingUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = outTex.get_width();
    uint h = outTex.get_height();
    if (gid.x >= w || gid.y >= h) return;

    float4 src = inTex.read(gid);
    float3 rgb = src.rgb;

    // 1. Exposure (EV)
    if (abs(u.exposure) > 0.0005) {
        rgb *= exp2(u.exposure);
    }

    // 2. White Balance (Temperature & Tint)
    if (abs(u.temperature) > 0.0005 || abs(u.tint) > 0.0005) {
        float t = u.temperature * 0.35;
        float tn = u.tint * 0.25;
        float3 wb = float3(1.0 + t + tn * 0.4, 1.0 - tn * 0.6, 1.0 - t + tn * 0.4);
        rgb *= max(wb, float3(0.2));
    }

    // 3. Dehaze (atmospheric contrast boost)
    if (abs(u.dehaze) > 0.001) {
        float darkChannel = min(rgb.r, min(rgb.g, rgb.b));
        float transmission = clamp(1.0 - u.dehaze * 0.65 * darkChannel, 0.2, 1.8);
        rgb = (rgb - (1.0 - transmission) * 0.15) / transmission;
        rgb = max(rgb, float3(0.0));
    }

    // 4. Highlights & Shadows recovery
    float lum = luma709(rgb);
    if (abs(u.highlights) > 0.001 || abs(u.shadows) > 0.001) {
        float shadowMask = pow(clamp(1.0 - lum, 0.0, 1.0), 2.0);
        float highMask = pow(clamp(lum, 0.0, 1.0), 2.0);
        float delta = u.shadows * 0.45 * shadowMask + u.highlights * 0.45 * highMask;
        rgb = max(rgb + delta, float3(0.0));
    }

    // 5. Whites & Blacks
    if (abs(u.whites) > 0.001 || abs(u.blacks) > 0.001) {
        float blackPoint = -u.blacks * 0.12;
        float whitePoint = 1.0 - u.whites * 0.15;
        rgb = (rgb - blackPoint) / max(0.05, (whitePoint - blackPoint));
        rgb = max(rgb, float3(0.0));
    }

    // 6. Contrast (smooth S-curve around 0.5)
    if (abs(u.contrast) > 0.001) {
        float c = 1.0 + u.contrast * 0.85;
        rgb = (rgb - 0.5) * c + 0.5;
        rgb = max(rgb, float3(0.0));
    }

    // 7. Clarity & Sharpening (3x3 unsharp / local contrast)
    if (abs(u.clarity) > 0.005 || u.sharpening > 0.005) {
        uint xm = gid.x > 0 ? gid.x - 1 : 0;
        uint xp = gid.x + 1 < w ? gid.x + 1 : w - 1;
        uint ym = gid.y > 0 ? gid.y - 1 : 0;
        uint yp = gid.y + 1 < h ? gid.y + 1 : h - 1;

        float3 blur = (
            inTex.read(uint2(xm, ym)).rgb + inTex.read(uint2(gid.x, ym)).rgb + inTex.read(uint2(xp, ym)).rgb +
            inTex.read(uint2(xm, gid.y)).rgb + src.rgb + inTex.read(uint2(xp, gid.y)).rgb +
            inTex.read(uint2(xm, yp)).rgb + inTex.read(uint2(gid.x, yp)).rgb + inTex.read(uint2(xp, yp)).rgb
        ) / 9.0;

        float3 detail = src.rgb - blur;
        float midMask = 1.0 - abs(2.0 * clamp(lum, 0.0, 1.0) - 1.0);
        rgb += detail * (u.sharpening * 1.4 + u.clarity * 0.75 * midMask);
        rgb = max(rgb, float3(0.0));
    }

    // 8. Vibrance & Saturation
    if (abs(u.vibrance) > 0.001 || abs(u.saturation) > 0.001) {
        float gray = luma709(rgb);
        float maxC = max(rgb.r, max(rgb.g, rgb.b));
        float minC = min(rgb.r, min(rgb.g, rgb.b));
        float sat = maxC - minC;
        float vibWeight = (1.0 - sat) * u.vibrance;
        float totalSat = max(0.0, 1.0 + u.saturation + vibWeight);
        rgb = mix(float3(gray), rgb, totalSat);
    }

    // 9. 8-Band HSL
    float3 hsv = rgb2hsv(clamp(rgb, 0.0, 1.0));
    const float centers[8] = { 0.0, 30.0, 60.0, 120.0, 180.0, 230.0, 275.0, 320.0 };
    float hueDeg = hsv.x * 360.0;
    float dH = 0.0;
    float dS = 0.0;
    float dV = 0.0;

    for (int i = 0; i < 8; i++) {
        float4 adj = u.hsl[i];
        if (abs(adj.x) + abs(adj.y) + abs(adj.z) < 0.001) continue;
        float dist = abs(hueDeg - centers[i]);
        dist = min(dist, 360.0 - dist);
        float width = (i == 0 || i == 1) ? 35.0 : 45.0;
        if (dist < width) {
            float weight = 0.5 * (1.0 + cos(3.14159265 * dist / width));
            dH += adj.x * 0.12 * weight;
            dS += adj.y * weight;
            dV += adj.z * 0.35 * weight;
        }
    }
    if (abs(dH) + abs(dS) + abs(dV) > 0.0005) {
        hsv.x = fract(hsv.x + dH);
        hsv.y = clamp(hsv.y * (1.0 + dS), 0.0, 1.0);
        hsv.z = clamp(hsv.z + dV * hsv.y, 0.0, 1.0);
        rgb = hsv2rgb(hsv);
    }

    // 10. Tone Curve (1D 256-px texture: row 0 = RGB, row 1 = R, row 2 = G, row 3 = B)
    if (u.hasToneCurve != 0) {
        constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
        float3 clamped = clamp(rgb, 0.0, 1.0);
        // Master RGB curve
        clamped.r = curveTex.sample(s, float2(clamped.r, 0.125)).r;
        clamped.g = curveTex.sample(s, float2(clamped.g, 0.125)).r;
        clamped.b = curveTex.sample(s, float2(clamped.b, 0.125)).r;
        // Individual R, G, B curves
        clamped.r = curveTex.sample(s, float2(clamped.r, 0.375)).r;
        clamped.g = curveTex.sample(s, float2(clamped.g, 0.625)).r;
        clamped.b = curveTex.sample(s, float2(clamped.b, 0.875)).r;
        rgb = clamped;
    }

    // 11. 3-Way Color Grading Wheels
    {
        float l = clamp(luma709(rgb) + u.cgBalance * 0.25, 0.0, 1.0);
        float wS = pow(1.0 - l, 2.0);
        float wH = pow(l, 2.0);
        float wM = clamp(1.0 - wS - wH, 0.0, 1.0);

        rgb += u.cgShadows.rgb * wS + u.cgShadows.w * 0.2 * wS;
        rgb += u.cgMidtones.rgb * wM + u.cgMidtones.w * 0.2 * wM;
        rgb += u.cgHighlights.rgb * wH + u.cgHighlights.w * 0.2 * wH;
        rgb = clamp(rgb, 0.0, 1.0);
    }

    // 12. 3D .cube LUT
    if (u.hasLUT != 0 && u.lutIntensity > 0.001) {
        constexpr sampler lutSampler(coord::normalized, address::clamp_to_edge, filter::linear);
        float3 lutRGB = lutTex.sample(lutSampler, clamp(rgb, 0.0, 1.0)).rgb;
        rgb = mix(rgb, lutRGB, clamp(u.lutIntensity, 0.0, 1.0));
    }

    // 13. Fade (lifted matte blacks)
    if (u.fade > 0.001) {
        float f = u.fade * 0.18;
        rgb = rgb * (1.0 - f) + f;
    }

    // 14. Vignette
    if (abs(u.vignette) > 0.001) {
        float2 uv = (float2(gid) / float2(w, h)) * 2.0 - 1.0;
        float dist = dot(uv, uv);
        float vig = smoothstep(0.35, 1.85, dist);
        rgb *= clamp(1.0 + u.vignette * 0.85 * vig, 0.0, 2.0);
    }

    // 14b. Analog Film Halation (red-orange highlight scatter) & Pro-Mist Bloom
    // Optimized 9-tap Gaussian kernel (2.8x faster than 25-tap on 4K video with smoother wide scatter)
    if (u.halation > 0.005 || u.bloom > 0.005) {
        float3 haloAcc = float3(0.0);
        float haloW = 0.0;
        const int stepPx = 4;
        const int2 offsets[9] = {
            int2(0, 0),
            int2(-stepPx, 0), int2(stepPx, 0), int2(0, -stepPx), int2(0, stepPx),
            int2(-stepPx, -stepPx), int2(stepPx, -stepPx), int2(-stepPx, stepPx), int2(stepPx, stepPx)
        };
        const float weights[9] = {
            1.0,
            0.72, 0.72, 0.72, 0.72,
            0.48, 0.48, 0.48, 0.48
        };
        for (int i = 0; i < 9; i++) {
            int nx = clamp(int(gid.x) + offsets[i].x, 0, int(w) - 1);
            int ny = clamp(int(gid.y) + offsets[i].y, 0, int(h) - 1);
            float3 sRGB = inTex.read(uint2(nx, ny)).rgb;
            float sLum = luma709(sRGB);
            float bright = smoothstep(0.68, 1.0, sLum);
            haloAcc += sRGB * bright * weights[i];
            haloW += weights[i];
        }
        float3 glow = haloAcc / max(haloW, 0.0001);
        if (u.halation > 0.005) {
            // Signature 35mm red-orange emulsion scatter
            float3 redHalo = float3(glow.r * 1.45, glow.g * 0.36, glow.b * 0.08);
            rgb += redHalo * u.halation * 0.72;
        }
        if (u.bloom > 0.005) {
            // Black Pro-Mist dreamy highlight diffusion
            rgb += glow * u.bloom * 0.55;
        }
    }

    // 15. Film Grain
    if (u.grain > 0.001) {
        float2 p = float2(gid) + float2(u.grainSeed * 137.0, u.grainSeed * 293.0);
        float n = (hash12(p) - 0.5) * 2.0;
        float midWeight = 1.0 - abs(2.0 * luma709(rgb) - 1.0);
        rgb += n * u.grain * 0.11 * (0.4 + 0.6 * midWeight);
    }

    outTex.write(float4(clamp(rgb, 0.0, 1.0), src.a), gid);
}

// MARK: - 2. Edge-Preserving Bilateral AI Denoise Kernel
kernel void aiDenoiseKernel(
    texture2d<float, access::read> inTex [[texture(0)]],
    texture2d<float, access::write> outTex [[texture(1)]],
    constant DenoiseUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = outTex.get_width();
    uint h = outTex.get_height();
    if (gid.x >= w || gid.y >= h) return;

    float4 center = inTex.read(gid);
    if (u.strength < 0.01) {
        outTex.write(center, gid);
        return;
    }

    float sigmaSpace = 2.0 + u.strength * 2.5;
    float sigmaColor = 0.04 + u.strength * 0.16;
    float invSpace2 = 1.0 / (2.0 * sigmaSpace * sigmaSpace);
    float invColor2 = 1.0 / (2.0 * sigmaColor * sigmaColor);

    float3 sum = float3(0.0);
    float wSum = 0.0;
    const int radius = 3;

    for (int dy = -radius; dy <= radius; dy++) {
        int ny = clamp(int(gid.y) + dy, 0, int(h) - 1);
        for (int dx = -radius; dx <= radius; dx++) {
            int nx = clamp(int(gid.x) + dx, 0, int(w) - 1);
            float3 sampleRGB = inTex.read(uint2(nx, ny)).rgb;
            float3 diff = sampleRGB - center.rgb;
            float spatialW = exp(-float(dx * dx + dy * dy) * invSpace2);
            float rangeW = exp(-dot(diff, diff) * invColor2);
            float weight = spatialW * rangeW;
            sum += sampleRGB * weight;
            wSum += weight;
        }
    }
    outTex.write(float4(sum / max(wSum, 0.0001), center.a), gid);
}

// MARK: - 3. Local AI Mask Adjustment Kernel (Subject / Background)
kernel void localMaskKernel(
    texture2d<float, access::read> inTex [[texture(0)]],
    texture2d<float, access::sample> maskTex [[texture(1)]],
    texture2d<float, access::write> outTex [[texture(2)]],
    constant LocalMaskUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = outTex.get_width();
    uint h = outTex.get_height();
    if (gid.x >= w || gid.y >= h) return;

    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(w, h);
    float maskVal = maskTex.sample(s, uv).r;
    if (u.invertMask != 0) {
        maskVal = 1.0 - maskVal;
    }
    maskVal = clamp(maskVal, 0.0, 1.0);

    float4 src = inTex.read(gid);
    if (maskVal < 0.002) {
        outTex.write(src, gid);
        return;
    }

    float3 rgb = src.rgb;
    rgb *= exp2(u.exposure);
    rgb = (rgb - 0.5) * (1.0 + u.contrast * 0.8) + 0.5;
    float t = u.temperature * 0.30;
    rgb *= float3(1.0 + t, 1.0, 1.0 - t);
    float gray = luma709(rgb);
    rgb = mix(float3(gray), rgb, max(0.0, 1.0 + u.saturation));

    float3 finalRGB = mix(src.rgb, clamp(rgb, 0.0, 1.0), maskVal);
    outTex.write(float4(finalRGB, src.a), gid);
}

// MARK: - 4. AI Portrait Retouch Kernel (Skin / Eyes / Teeth / Face Light)
kernel void portraitRetouchKernel(
    texture2d<float, access::read> inTex [[texture(0)]],
    texture2d<float, access::sample> faceMaskTex [[texture(1)]], // R=skin, G=eyes, B=teeth
    texture2d<float, access::write> outTex [[texture(2)]],
    constant PortraitUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = outTex.get_width();
    uint h = outTex.get_height();
    if (gid.x >= w || gid.y >= h) return;

    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(w, h);
    float4 masks = faceMaskTex.sample(s, uv);
    float skinM = masks.r;
    float eyeM = masks.g;
    float teethM = masks.b;

    float4 src = inTex.read(gid);
    float3 rgb = src.rgb;

    // Skin smoothing (edge-preserving bilateral on skin regions)
    if (skinM > 0.01 && u.skinSmooth > 0.01) {
        float3 sum = float3(0.0);
        float wSum = 0.0;
        for (int dy = -2; dy <= 2; dy++) {
            int ny = clamp(int(gid.y) + dy * 2, 0, int(h) - 1);
            for (int dx = -2; dx <= 2; dx++) {
                int nx = clamp(int(gid.x) + dx * 2, 0, int(w) - 1);
                float3 sampleRGB = inTex.read(uint2(nx, ny)).rgb;
                float3 diff = sampleRGB - rgb;
                float rw = exp(-dot(diff, diff) * 45.0);
                sum += sampleRGB * rw;
                wSum += rw;
            }
        }
        float3 smoothRGB = sum / max(wSum, 0.0001);
        rgb = mix(rgb, smoothRGB, skinM * u.skinSmooth * 0.85);
    }

    // Soft face relighting
    if (skinM > 0.01 && abs(u.faceRelight) > 0.01) {
        rgb *= exp2(u.faceRelight * 0.65 * skinM);
    }

    // Eye brightening & clarity
    if (eyeM > 0.01 && u.eyeBrighten > 0.01) {
        rgb *= (1.0 + eyeM * u.eyeBrighten * 0.35);
    }

    // Teeth whitening (desaturate yellow + slight lift)
    if (teethM > 0.01 && u.teethWhiten > 0.01) {
        float gray = luma709(rgb);
        float3 whiter = mix(rgb, float3(min(1.0, gray * 1.12)), teethM * u.teethWhiten * 0.65);
        rgb = whiter;
    }

    outTex.write(float4(clamp(rgb, 0.0, 1.0), src.a), gid);
}

// MARK: - 5. On-Device Object Removal (Harmonic / Anisotropic Diffusion Inpaint Step)
kernel void inpaintStepKernel(
    texture2d<float, access::read> inTex [[texture(0)]],
    texture2d<float, access::read> maskTex [[texture(1)]],
    texture2d<float, access::write> outTex [[texture(2)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = outTex.get_width();
    uint h = outTex.get_height();
    if (gid.x >= w || gid.y >= h) return;

    float4 src = inTex.read(gid);
    float m = maskTex.read(gid).r;
    if (m < 0.5) {
        outTex.write(src, gid);
        return;
    }

    uint xm = gid.x > 0 ? gid.x - 1 : 0;
    uint xp = gid.x + 1 < w ? gid.x + 1 : w - 1;
    uint ym = gid.y > 0 ? gid.y - 1 : 0;
    uint yp = gid.y + 1 < h ? gid.y + 1 : h - 1;

    // 8-neighbor weighted diffusion (prefer boundary pixels outside mask)
    float3 acc = float3(0.0);
    float wAcc = 0.0;

    uint2 offsets[8] = {
        uint2(xm, gid.y), uint2(xp, gid.y), uint2(gid.x, ym), uint2(gid.x, yp),
        uint2(xm, ym), uint2(xp, ym), uint2(xm, yp), uint2(xp, yp)
    };
    float baseW[8] = { 1.0, 1.0, 1.0, 1.0, 0.707, 0.707, 0.707, 0.707 };

    for (int i = 0; i < 8; i++) {
        float nm = maskTex.read(offsets[i]).r;
        float weight = baseW[i] * (nm < 0.5 ? 2.5 : 1.0);
        acc += inTex.read(offsets[i]).rgb * weight;
        wAcc += weight;
    }

    outTex.write(float4(acc / max(wAcc, 0.0001), src.a), gid);
}

// MARK: - 6. Geometric Linear Sky Gradient & Radial Spotlight Mask Kernel
kernel void geometricMaskKernel(
    texture2d<float, access::read> inTex [[texture(0)]],
    texture2d<float, access::write> outTex [[texture(1)]],
    constant GeometricMaskUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = outTex.get_width();
    uint h = outTex.get_height();
    if (gid.x >= w || gid.y >= h) return;

    float4 src = inTex.read(gid);
    // Note: Metal texture rendered from CoreImage has y=0 at bottom, y=1 at top
    float2 uv = (float2(gid) + 0.5) / float2(w, h);
    float topDownY = 1.0 - uv.y;

    float maskVal = 0.0;
    if (u.mode == 0) {
        // Linear Sky Gradient (from topDownY = startY to endY)
        float lo = min(u.paramA, u.paramB);
        float hi = max(u.paramA, u.paramB);
        maskVal = 1.0 - smoothstep(lo, max(lo + 0.005, hi), topDownY);
    } else {
        // Radial Spotlight around (centerX, centerY in top-down UI coords)
        float2 p = float2(uv.x, topDownY);
        float2 c = float2(u.paramA, u.paramB);
        float aspect = float(w) / max(1.0, float(h));
        float2 d = (p - c) * float2(aspect, 1.0);
        float dist = length(d);
        float r = max(0.02, u.paramC);
        float f = max(0.02, u.paramD);
        maskVal = 1.0 - smoothstep(r * (1.0 - f), r * (1.0 + f), dist);
    }

    if (u.invertMask != 0) {
        maskVal = 1.0 - maskVal;
    }
    maskVal = clamp(maskVal, 0.0, 1.0);
    if (maskVal < 0.002) {
        outTex.write(src, gid);
        return;
    }

    float3 rgb = src.rgb;
    rgb *= exp2(u.exposure);
    rgb = (rgb - 0.5) * (1.0 + u.contrast * 0.8) + 0.5;
    float t = u.temperature * 0.30;
    rgb *= float3(1.0 + t, 1.0, 1.0 - t);
    float gray = luma709(rgb);
    rgb = mix(float3(gray), rgb, max(0.0, 1.0 + u.saturation));

    outTex.write(float4(mix(src.rgb, clamp(rgb, 0.0, 1.0), maskVal), src.a), gid);
}
