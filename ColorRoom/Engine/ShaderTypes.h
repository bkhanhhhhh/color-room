#ifndef ShaderTypes_h
#define ShaderTypes_h

#include <simd/simd.h>

typedef struct {
    // Light
    float exposure;
    float contrast;
    float highlights;
    float shadows;
    float whites;
    float blacks;

    // Color
    float temperature;
    float tint;
    float vibrance;
    float saturation;

    // Detail & Effects
    float clarity;
    float sharpening;
    float dehaze;
    float vignette;
    float grain;
    float fade;

    // 3D LUT
    float lutIntensity;
    int32_t hasLUT;
    int32_t hasToneCurve;
    float grainSeed;

    // 8-band HSL: .x = hue, .y = saturation, .z = luminance, .w = unused
    simd_float4 hsl[8];

    // 3-way color grading: .xyz = rgbTint, .w = luminance
    simd_float4 cgShadows;
    simd_float4 cgMidtones;
    simd_float4 cgHighlights;
    float cgBalance;
    float halation;
    float bloom;
    float pad2;
} ColorGradingUniforms;

typedef struct {
    float exposure;
    float contrast;
    float temperature;
    float saturation;
    float clarity;
    int32_t invertMask;
    float pad0;
    float pad1;
} LocalMaskUniforms;

typedef struct {
    float skinSmooth;
    float eyeBrighten;
    float teethWhiten;
    float faceRelight;
} PortraitUniforms;

typedef struct {
    float strength;
    float pad0;
    float pad1;
    float pad2;
} DenoiseUniforms;

typedef struct {
    // 0 = Linear Gradient (top-to-bottom), 1 = Radial Spotlight
    int32_t mode;
    int32_t invertMask;
    float paramA; // Linear: startY | Radial: centerX
    float paramB; // Linear: endY   | Radial: centerY
    float paramC; // Linear: unused | Radial: radius
    float paramD; // Linear: unused | Radial: feather
    float exposure;
    float contrast;
    float temperature;
    float saturation;
    float pad0;
    float pad1;
} GeometricMaskUniforms;

#endif /* ShaderTypes_h */
