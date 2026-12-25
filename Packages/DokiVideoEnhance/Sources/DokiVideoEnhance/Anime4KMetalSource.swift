import Foundation

/// Native FP16 Metal Shading Language (MSL) kernels for DokiVideoEnhance v2:
/// - **Zero-intermediate single-pass path** (`.off`, `.clarity`, dual-round deband, upgraded `animePop` / `nightEyeCare`,
///   Luma-Guided 4:2:0 Chroma Anti-Aliasing, 1/16 Local-Luminance-Aware + Chroma-Preserving Native EDR Display-P3 HDR).
/// - **MIT-licensed `Artoriuz/ArtCNN`** pure-Luma FP16 CNNs (`ArtCNN_C4F16` for faithful 2× anime doubling,
///   `ArtCNN_C4F16_DS` for denoise + sharpen streaming restoration) accelerated with `16×16` `threadgroup` shared-memory
///   tiling (`18×18` halo), single-encoder execution, and direct `1×` sub-pixel (`conv2d_6`) sampling (ZERO 4K working VRAM).
/// - **Single-pass fused tvOS 10-bit BT.2020 HLG P010 packer** supporting both Direct YUV and ArtCNN sub-pixel inputs
///   with local-luminance-aware chroma-preserving HLG highlight expansion.
enum Anime4KMetalSource {
    static let source: String = #"""
    #include <metal_stdlib>
    using namespace metal;

    // MARK: - Uniform & Weight Structs (Strictly 16-Byte Aligned)

    struct ArtCNNConv0Uniforms {
        int isFullRange;
        int is10BitP010;
        int _pad0;
        int _pad1;
    };

    struct ArtCNNHiddenUniforms {
        int applyReLU;
        int _pad0;
        int _pad1;
        int _pad2;
    };

    struct LocalLumaUniforms {
        int isFullRange;
        int is10BitP010;
        int srcWidth;
        int srcHeight;
    };

    /// Strictly 16-byte-aligned uniform block shared between Swift and Metal for fused presentation.
    struct PresentFusedUniforms {
        float4 uvTransform;     // xy = scale, zw = offset mapping screen UV -> video UV
        float4 hdrCurve;        // x = knee, y = maxEDRBoost, z = enableEDR (0/1), w = sdrHDRPreview (0/1)
        float4 texelSize;       // xy = 1.0 / srcSize, zw = srcSize
        int4 flags;             // x = enableClarity (0/1), y = enableDeband (0/1), z = colorStyle (0/1/2), w = showOriginal (0/1)
        int4 formatFlags;       // x = isBT601 (0/1), y = isFullRange (0/1), z = is10BitP010 (0/1), w = frameSeed
        float4 splitParams;     // x = splitPosition (<0 disabled, 0..1 screen X), y = sharpenStrength, z = inkStrength, w = hasLocalLuma (0/1)
    };

    struct PackHLGUniforms {
        float4 curve;           // x = knee, y = lift, z = referenceWhite (0.203), w = hasLocalLuma (0/1)
        float4 row0;
        float4 row1;
        float4 row2;
        float4 texelSize;       // xy = 1.0 / srcSize, zw = srcSize
        float4 uvTransform;     // screen UV -> video UV (aligns split line with screen space)
        int4 flags;             // x = enableClarity, y = enableDeband, z = colorStyle, w = showOriginal
        int4 formatFlags;       // x = isBT601, y = isFullRange, z = is10BitP010, w = frameSeed
        float4 splitParams;     // x = splitPosition, y = sharpenStrength, z = inkStrength, w = 0
    };

    // Exact IEEE-754 Float16 layouts matching ArtCNNWeights.swift:
    // Layer 0: 36 * half4 (288 B) + 4 * half4 (32 B) = 320 B
    struct ArtCNNConv0Weights {
        half4 w[4][9];
        half4 bias[4];
    };

    // Layers 1..5: 144 * half4x4 (4,608 B) + 4 * half4 (32 B) = 4,640 B
    struct ArtCNNHiddenWeights {
        half4x4 m[4][4][9];
        half4 bias[4];
    };

    // Layer 6: 36 * half4x4 (1,152 B) + half4 (8 B) = 1,160 B
    struct ArtCNNLastWeights {
        half4x4 m[4][9];
        half4 bias;
    };

    // MARK: - Core Color, Luma & Noise Helpers

    inline float luma709(float3 c) {
        return dot(c, float3(0.2126, 0.7152, 0.0722));
    }

    inline float interleavedGradientNoise(float2 p) {
        return fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715))));
    }

    inline float decodeLumaNormalized(float yRaw, int isFullRange, int is10BitP010) {
        float y;
        if (is10BitP010 != 0) {
            float y10 = yRaw * (65535.0 / 64.0);
            y = (isFullRange != 0) ? (y10 / 1023.0) : ((y10 - 64.0) / 876.0);
        } else {
            y = (isFullRange != 0) ? yRaw : ((yRaw - (16.0 / 255.0)) * (255.0 / 219.0));
        }
        return clamp(y, 0.0, 1.0);
    }

    inline float2 decodeChromaNormalized(float2 cbcrRaw, int isFullRange, int is10BitP010) {
        if (is10BitP010 != 0) {
            float2 c10 = cbcrRaw * (65535.0 / 64.0);
            return (isFullRange != 0) ? ((c10 - 512.0) / 1023.0) : ((c10 - 512.0) / 896.0);
        } else {
            return (isFullRange != 0) ? (cbcrRaw - 0.5) : ((cbcrRaw - (128.0 / 255.0)) * (255.0 / 224.0));
        }
    }

    inline float3 ycbcrToRGB(float y, float2 cbcr, int isBT601) {
        float3 rgb;
        if (isBT601 != 0) {
            rgb.r = y + 1.402 * cbcr.y;
            rgb.g = y - 0.344136 * cbcr.x - 0.714136 * cbcr.y;
            rgb.b = y + 1.772 * cbcr.x;
        } else {
            rgb.r = y + 1.5748 * cbcr.y;
            rgb.g = y - 0.187324 * cbcr.x - 0.468124 * cbcr.y;
            rgb.b = y + 1.8556 * cbcr.x;
        }
        return clamp(rgb, 0.0, 1.0);
    }

    inline float3 decodeYUVSample(float yRaw, float2 cbcrRaw, int isBT601, int isFullRange, int is10BitP010) {
        float y = decodeLumaNormalized(yRaw, isFullRange, is10BitP010);
        float2 cbcr = decodeChromaNormalized(cbcrRaw, isFullRange, is10BitP010);
        return ycbcrToRGB(y, cbcr, isBT601);
    }

    inline float3 sampleYUVLinear(
        texture2d<float, access::sample> yTex,
        texture2d<float, access::sample> cbcrTex,
        sampler s,
        float2 uv,
        int4 formatFlags
    ) {
        float yRaw = yTex.sample(s, uv).r;
        float2 cbcrRaw = cbcrTex.sample(s, uv).rg;
        return decodeYUVSample(yRaw, cbcrRaw, formatFlags.x, formatFlags.y, formatFlags.z);
    }

    /// Luma-Guided 4:2:0 Chroma Anti-Aliasing (bilateral edge-aware chroma upsampling).
    /// Prevents bright red/pink/blue anime lines and subtitles from bleeding across sharp ink edges
    /// while smoothly reducing to exact bilinear interpolation on flat cel fills (<0.2 ms, 0 VRAM).
    inline float2 sampleChromaLumaGuided(
        texture2d<float, access::sample> yTex,
        texture2d<float, access::sample> cbcrTex,
        sampler lin,
        float2 uv,
        float highResY,
        int4 formatFlags
    ) {
        float2 cSize = float2(cbcrTex.get_width(), cbcrTex.get_height());
        float2 invCSize = 1.0 / max(cSize, float2(1.0));
        float2 cCoord = uv * cSize - 0.5;
        float2 cBase = floor(cCoord);
        float2 f = clamp(cCoord - cBase, 0.0, 1.0);

        float2 uv00 = (cBase + float2(0.5, 0.5)) * invCSize;
        float2 uv10 = (cBase + float2(1.5, 0.5)) * invCSize;
        float2 uv01 = (cBase + float2(0.5, 1.5)) * invCSize;
        float2 uv11 = (cBase + float2(1.5, 1.5)) * invCSize;

        float y00 = decodeLumaNormalized(yTex.sample(lin, uv00).r, formatFlags.y, formatFlags.z);
        float y10 = decodeLumaNormalized(yTex.sample(lin, uv10).r, formatFlags.y, formatFlags.z);
        float y01 = decodeLumaNormalized(yTex.sample(lin, uv01).r, formatFlags.y, formatFlags.z);
        float y11 = decodeLumaNormalized(yTex.sample(lin, uv11).r, formatFlags.y, formatFlags.z);

        float2 c00 = decodeChromaNormalized(cbcrTex.sample(lin, uv00).rg, formatFlags.y, formatFlags.z);
        float2 c10 = decodeChromaNormalized(cbcrTex.sample(lin, uv10).rg, formatFlags.y, formatFlags.z);
        float2 c01 = decodeChromaNormalized(cbcrTex.sample(lin, uv01).rg, formatFlags.y, formatFlags.z);
        float2 c11 = decodeChromaNormalized(cbcrTex.sample(lin, uv11).rg, formatFlags.y, formatFlags.z);

        float d00 = highResY - y00;
        float d10 = highResY - y10;
        float d01 = highResY - y01;
        float d11 = highResY - y11;

        float w00 = (1.0 - f.x) * (1.0 - f.y) / (1.0 + 48.0 * d00 * d00);
        float w10 = f.x * (1.0 - f.y) / (1.0 + 48.0 * d10 * d10);
        float w01 = (1.0 - f.x) * f.y / (1.0 + 48.0 * d01 * d01);
        float w11 = f.x * f.y / (1.0 + 48.0 * d11 * d11);

        float wSum = w00 + w10 + w01 + w11;
        if (wSum < 1e-5) {
            return decodeChromaNormalized(cbcrTex.sample(lin, uv).rg, formatFlags.y, formatFlags.z);
        }
        return (c00 * w00 + c10 * w10 + c01 * w01 + c11 * w11) / wSum;
    }

    inline float3 sampleYUVChromaAA(
        texture2d<float, access::sample> yTex,
        texture2d<float, access::sample> cbcrTex,
        sampler lin,
        float2 uv,
        int4 formatFlags
    ) {
        float y = decodeLumaNormalized(yTex.sample(lin, uv).r, formatFlags.y, formatFlags.z);
        float2 cbcr = sampleChromaLumaGuided(yTex, cbcrTex, lin, uv, y, formatFlags);
        return ycbcrToRGB(y, cbcr, formatFlags.x);
    }

    /// Direct 2× virtual-grid bilinear sampler over 1× `conv2d_6` (`rgba16Float`) — ZERO 4K texture allocation.
    inline float readArtCNNSubpixel(texture2d<half, access::read> subTex, int2 subPos, int2 srcSize) {
        int2 c = clamp(subPos, int2(0), srcSize * 2 - 1);
        half4 v = subTex.read(uint2(c >> 1));
        int idx = ((c.y & 1) << 1) | (c.x & 1);
        return clamp(float(v[idx]), 0.0, 1.0);
    }

    inline float sampleArtCNNLuma2x(texture2d<half, access::read> subTex, float2 uv, int2 srcSize) {
        float2 p = uv * float2(srcSize * 2) - 0.5;
        int2 p0 = int2(floor(p));
        float2 f = p - float2(p0);
        float l00 = readArtCNNSubpixel(subTex, p0 + int2(0, 0), srcSize);
        float l10 = readArtCNNSubpixel(subTex, p0 + int2(1, 0), srcSize);
        float l01 = readArtCNNSubpixel(subTex, p0 + int2(0, 1), srcSize);
        float l11 = readArtCNNSubpixel(subTex, p0 + int2(1, 1), srcSize);
        return mix(mix(l00, l10, f.x), mix(l01, l11, f.x), f.y);
    }

    /// Applies subtle luma-only CAS + anime dark-ink tightening directly on the 2× ArtCNN sub-pixel grid
    /// so `animeUpscale` / `retroRestore` stay strictly crisper than 1× `clarity` while preserving ArtCNN's smooth curves.
    inline float sampleArtCNNLuma2xFinished(
        texture2d<half, access::read> subTex,
        float2 uv,
        int2 srcSize,
        float sharpenStrength,
        float inkStrength
    ) {
        float yC = sampleArtCNNLuma2x(subTex, uv, srcSize);
        if (sharpenStrength <= 0.001 && inkStrength <= 0.001) {
            return yC;
        }
        int2 p = int2(floor(uv * float2(srcSize * 2)));
        float yL  = readArtCNNSubpixel(subTex, p + int2(-1,  0), srcSize);
        float yR  = readArtCNNSubpixel(subTex, p + int2( 1,  0), srcSize);
        float yT  = readArtCNNSubpixel(subTex, p + int2( 0, -1), srcSize);
        float yB  = readArtCNNSubpixel(subTex, p + int2( 0,  1), srcSize);
        float yTL = readArtCNNSubpixel(subTex, p + int2(-2, -2), srcSize);
        float yTR = readArtCNNSubpixel(subTex, p + int2( 2, -2), srcSize);
        float yBL = readArtCNNSubpixel(subTex, p + int2(-2,  2), srcSize);
        float yBR = readArtCNNSubpixel(subTex, p + int2( 2,  2), srcSize);

        float mn = min(yC, min(min(yL, yR), min(yT, yB)));
        float mx = max(yC, max(max(yL, yR), max(yT, yB)));
        float invMx = 1.0 / max(mx, 1e-4);
        float amp = sqrt(clamp(min(mn, 1.0 - mx) * invMx, 0.0, 1.0));
        float peak = -1.0 / mix(8.0, 4.5, clamp(sharpenStrength, 0.0, 1.0));
        float w = amp * peak;
        float casY = (yC + (yL + yR + yT + yB) * w) / (1.0 + 4.0 * w);

        float detail = yC - 0.25 * (yL + yR + yT + yB);
        float edgeContrast = max(abs(yL - yR), abs(yT - yB));
        float detailGain = smoothstep(0.015, 0.20, edgeContrast) * (0.48 * sharpenStrength);
        float y = mix(casY, yC + clamp(detail * detailGain, -0.07, 0.07), 0.55);
        y = clamp(y, max(mn - 0.05, 0.0), min(mx + 0.05, 1.0));

        float wideLum = 0.125 * (yL + yR + yT + yB + yTL + yTR + yBL + yBR);
        float valley = max(0.0, wideLum - y);
        if (valley > 0.012 && y < 0.72 && inkStrength > 0.0) {
            float darkBoost = clamp(valley * inkStrength, 0.0, 0.26);
            y *= (1.0 - darkBoost);
        }
        return clamp(y, 0.0, 1.0);
    }

    inline float3 sampleArtCNNYUV(
        texture2d<half, access::read> subTex,
        texture2d<float, access::sample> yTex,
        texture2d<float, access::sample> cbcrTex,
        sampler lin,
        float2 uv,
        int2 srcSize,
        int4 formatFlags,
        float sharpenStrength = 0.0,
        float inkStrength = 0.0
    ) {
        float yHi = sampleArtCNNLuma2xFinished(subTex, uv, srcSize, sharpenStrength, inkStrength);
        float2 cbcr = sampleChromaLumaGuided(yTex, cbcrTex, lin, uv, yHi, formatFlags);
        return ycbcrToRGB(yHi, cbcr, formatFlags.x);
    }

    inline float3 sampleArtCNNBGRA(
        texture2d<half, access::read> subTex,
        texture2d<half, access::sample> bgraTex,
        sampler lin,
        float2 uv,
        int2 srcSize,
        float sharpenStrength = 0.0,
        float inkStrength = 0.0
    ) {
        float3 baseRGB = float3(clamp(bgraTex.sample(lin, uv).rgb, half3(0.0h), half3(1.0h)));
        float yBase = luma709(baseRGB);
        float yHi = sampleArtCNNLuma2xFinished(subTex, uv, srcSize, sharpenStrength, inkStrength);
        return clamp(baseRGB + float3(yHi - yBase), 0.0, 1.0);
    }

    /// Luma-only FidelityFX CAS + multi-scale anime dark-ink line tightening (for direct YUV path).
    /// Halves texture bandwidth vs RGB CAS and prevents chroma ringing on sharp anime outlines.
    inline float applyCASAndInkLuma(
        float center,
        float cL,
        float cR,
        float cT,
        float cB,
        float cTL,
        float cTR,
        float cBL,
        float cBR,
        float sharpenStrength,
        float inkStrength
    ) {
        float mn = min(center, min(min(cL, cR), min(cT, cB)));
        float mx = max(center, max(max(cL, cR), max(cT, cB)));
        float invMx = 1.0 / max(mx, 1e-4);
        float amp = sqrt(clamp(min(mn, 1.0 - mx) * invMx, 0.0, 1.0));
        float peak = -1.0 / mix(8.0, 4.5, clamp(sharpenStrength, 0.0, 1.0));
        float w = amp * peak;
        float casY = (center + (cL + cR + cT + cB) * w) / (1.0 + 4.0 * w);

        float detail = center - 0.25 * (cL + cR + cT + cB);
        float edgeContrast = max(abs(cL - cR), abs(cT - cB));
        float detailGain = smoothstep(0.015, 0.20, edgeContrast) * (0.48 * sharpenStrength);
        float y = mix(casY, center + clamp(detail * detailGain, -0.08, 0.08), 0.55);
        y = clamp(y, max(mn - 0.06, 0.0), min(mx + 0.06, 1.0));

        float wideLum = 0.125 * (cL + cR + cT + cB + cTL + cTR + cBL + cBR);
        float valley = max(0.0, wideLum - y);
        if (valley > 0.012 && y < 0.72 && inkStrength > 0.0) {
            float darkBoost = clamp(valley * inkStrength, 0.0, 0.30);
            y *= (1.0 - darkBoost);
        }
        return clamp(y, 0.0, 1.0);
    }

    // MARK: - FidelityFX CAS + Multi-Scale Anime Dark-Ink Refinement

    inline float3 applyCASAndInk(
        float3 center,
        float3 cL,
        float3 cR,
        float3 cT,
        float3 cB,
        float3 cTL,
        float3 cTR,
        float3 cBL,
        float3 cBR,
        float sharpenStrength,
        float inkStrength
    ) {
        float3 mn = min(center, min(min(cL, cR), min(cT, cB)));
        float3 mx = max(center, max(max(cL, cR), max(cT, cB)));
        float3 invMx = 1.0 / max(mx, float3(1e-4));
        float3 amp = sqrt(clamp(min(mn, 1.0 - mx) * invMx, 0.0, 1.0));
        float peak = -1.0 / mix(8.0, 4.5, clamp(sharpenStrength, 0.0, 1.0));
        float3 w = amp * peak;
        float3 rcpW = 1.0 / (1.0 + 4.0 * w);
        float3 casRGB = (center + (cL + cR + cT + cB) * w) * rcpW;

        float3 blur4 = 0.25 * (cL + cR + cT + cB);
        float3 detail = center - blur4;
        float edgeContrast = max(abs(luma709(cL) - luma709(cR)), abs(luma709(cT) - luma709(cB)));
        float detailGain = smoothstep(0.015, 0.20, edgeContrast) * (0.48 * sharpenStrength);
        float3 rgb = mix(casRGB, center + clamp(detail * detailGain, float3(-0.08), float3(0.08)), 0.55);
        rgb = clamp(rgb, max(mn - float3(0.06), float3(0.0)), min(mx + float3(0.06), float3(1.0)));

        float cLum = luma709(rgb);
        float wideLum = 0.125 * (
            luma709(cL) + luma709(cR) + luma709(cT) + luma709(cB)
            + luma709(cTL) + luma709(cTR) + luma709(cBL) + luma709(cBR)
        );
        float valley = max(0.0, wideLum - cLum);
        if (valley > 0.012 && cLum < 0.72 && inkStrength > 0.0) {
            float darkBoost = clamp(valley * inkStrength, 0.0, 0.30);
            rgb *= (1.0 - darkBoost);
        }
        return clamp(rgb, 0.0, 1.0);
    }

    // MARK: - Dual-Round Adaptive Anime Debanding Helpers

    inline float3 blendDebandRound(float3 rgb, float3 s1, float3 s2, float3 s3, float3 s4, float threshold) {
        float3 avg = 0.25 * (s1 + s2 + s3 + s4);
        float3 diff = abs(avg - rgb);
        float3 maxDelta = max(max(abs(s1 - rgb), abs(s2 - rgb)), max(abs(s3 - rgb), abs(s4 - rgb)));
        // Strict ink-line protection: reject blending when opposing pairs indicate an edge gradient.
        float3 gradGuard = max(abs(s1 - s2), abs(s3 - s4));
        float3 wBlend = step(diff, float3(threshold))
            * step(maxDelta, float3(threshold * 2.15))
            * step(gradGuard, float3(threshold * 2.40));
        return mix(rgb, avg, wBlend);
    }

    /// Gentle local dark-scene shadow detail lift reusing the 1/16 local luminance map (~0.03 ms, 0 VRAM).
    /// Recovers crushed 8-bit dark anime detail while keeping true black letterboxes & ink outlines jet black.
    inline float3 applyLocalShadowLift(float3 srgb, float localLinLum) {
        float darkScene = 1.0 - smoothstep(0.03, 0.18, localLinLum);
        if (darkScene <= 0.001) return srgb;
        float lum = luma709(srgb);
        float shadowBand = smoothstep(0.025, 0.08, lum) * (1.0 - smoothstep(0.18, 0.38, lum));
        float lift = 1.0 + 0.22 * darkScene * shadowBand;
        return clamp(srgb * lift, 0.0, 1.0);
    }

    /// Exact Rec.709 sRGB [0, 1] -> Display P3 gamma-encoded [0, 1] for 10-bit `.bgr10a2Unorm` SDR output.
    inline float3 srgbToDisplayP3(float3 srgb) {
        float3 lin709 = pow(clamp(srgb, 0.0, 1.0), float3(2.2));
        float3 linP3 = float3(
            0.822462 * lin709.r + 0.177538 * lin709.g,
            0.033194 * lin709.r + 0.966806 * lin709.g,
            0.017083 * lin709.r + 0.072397 * lin709.g + 0.910520 * lin709.b
        );
        return pow(clamp(linP3, 0.0, 1.0), float3(1.0 / 2.2));
    }

    // MARK: - Upgraded Local-Contrast Color Styles & Local-Luminance-Aware Chroma-Preserving HDR

    inline float3 applyColorStyle(float3 rgb, int colorStyle, float localLinLum, bool hasLocalLuma) {
        if (colorStyle == 1) {
            // 影院通透 (Anime Pop v2): local shadow anti-crush + micro-contrast + skin-safe cel vibrance.
            // Works on SDR displays (Air M2 LCD) as well as HDR displays without clipping highlights.
            if (hasLocalLuma) {
                rgb = applyLocalShadowLift(rgb, localLinLum);
                float lum0 = luma709(rgb);
                float localSrgbLum = pow(clamp(localLinLum, 0.0, 1.0), 1.0 / 2.2);
                float microDelta = clamp((lum0 - localSrgbLum) * 0.12, -0.045, 0.055);
                float midWeight = smoothstep(0.04, 0.20, lum0) * (1.0 - smoothstep(0.84, 0.98, lum0));
                rgb = clamp(rgb + float3(microDelta * midWeight), 0.0, 1.0);
            }
            float lum = luma709(rgb);
            float chromaSpan = max(rgb.r, max(rgb.g, rgb.b)) - min(rgb.r, min(rgb.g, rgb.b));
            float satBoost = mix(1.18, 1.04, smoothstep(0.35, 0.85, chromaSpan));
            rgb = mix(float3(lum), rgb, satBoost);
            rgb = clamp(rgb * (0.965 + 0.07 * smoothstep(0.05, 0.90, lum)), 0.0, 1.0);
        } else if (colorStyle == 2) {
            // 深夜护眼 (Night Eye-Care): tame harsh pure-white flashes & apply gentle warm tint.
            float lum = luma709(rgb);
            float softPeak = lum > 0.72 ? (0.72 + (lum - 0.72) * 0.48) / max(lum, 1e-4) : 1.0;
            rgb *= softPeak;
            rgb *= float3(1.0, 0.96, 0.88);
            rgb = clamp(rgb, 0.0, 1.0);
        }
        return rgb;
    }

    /// Converts Rec.709 sRGB [0, 1] -> Extended Linear Display P3 with 1/16 Local-Luminance-Aware +
    /// Chroma-Preserving EDR highlight expansion:
    /// - Full-screen white frames (`localLinLum` high) receive gentle lift so they never blind the viewer.
    /// - Local highlights/flames/glows in dark or normal scenes (`localLinLum` low/mid) expand strongly
    ///   into live EDR headroom while preserving vivid highlight chroma and anchoring midtones at SDR 1.0.
    inline float3 applyEDROutput(
        float3 srgb,
        float4 hdrCurve,
        float localLinLum,
        bool hasLocalLuma,
        bool useOriginal
    ) {
        float3 lin709 = pow(clamp(srgb, 0.0, 1.0), float3(2.2));
        float3 p3 = float3(
            0.822462 * lin709.r + 0.177538 * lin709.g,
            0.033194 * lin709.r + 0.966806 * lin709.g,
            0.017083 * lin709.r + 0.072397 * lin709.g + 0.910520 * lin709.b
        );
        p3 = max(p3, float3(0.0));
        if (!useOriginal) {
            float lum = dot(p3, float3(0.228975, 0.691739, 0.079287));
            float knee = clamp(hdrCurve.x, 0.25, 0.85);
            float maxBoost = max(1.0, hdrCurve.y);
            float excess = max(0.0, (lum - knee) / max(1.0 - knee, 1e-4));
            float curve = excess * excess * (1.5 - 0.5 * excess);

            float localFactor = 1.0;
            if (hasLocalLuma) {
                // Full-screen white attenuation: large bright areas only lift ~32% of headroom.
                float fullWhiteAtten = mix(1.0, 0.32, smoothstep(0.55, 0.92, localLinLum));
                // Local salience boost: highlights standing out from darker surroundings reach full headroom.
                float salience = clamp((lum - localLinLum * 0.80) / max(1.0 - localLinLum * 0.80, 0.18), 0.0, 1.0);
                localFactor = clamp(fullWhiteAtten * mix(0.68, 1.18, salience), 0.28, 1.0);
            }

            float effectiveCurve = curve * localFactor;
            // Chroma preservation in expanded highlights so fire/neon/skies don't wash out to white.
            if (effectiveCurve > 0.001 && lum > 1e-4) {
                float satLift = 1.0 + 0.14 * effectiveCurve;
                p3 = max(mix(float3(lum), p3, satLift), float3(0.0));
            }
            float gain = 1.0 + (maxBoost - 1.0) * effectiveCurve;
            p3 *= gain;
        }
        return p3;
    }

    /// Subtle local-aware highlight sheen used only when rendering SDR CGImage previews with HDR enabled.
    inline float3 applySDRHDRPreview(float3 srgb, float4 hdrCurve, float localLinLum, bool hasLocalLuma) {
        float lum = luma709(srgb);
        float knee = clamp(hdrCurve.x, 0.25, 0.85);
        float excess = max(0.0, (lum - knee) / max(1.0 - knee, 1e-4));
        float atten = hasLocalLuma ? mix(1.0, 0.40, smoothstep(0.55, 0.92, localLinLum)) : 1.0;
        float boost = 1.0 + 0.14 * excess * excess * atten;
        return clamp(srgb * boost, 0.0, 1.0);
    }

    inline float4 finalizePresentOutput(
        float3 srgb,
        float4 hdrCurve,
        float localLinLum,
        bool hasLocalLuma,
        bool useOriginal
    ) {
        if (!useOriginal && hasLocalLuma && hdrCurve.z > 0.5 && hdrCurve.z < 1.5) {
            srgb = applyLocalShadowLift(srgb, localLinLum);
        }
        if (hdrCurve.z > 1.5) {
            // 10-bit Display P3 SDR swapchain (.bgr10a2Unorm)
            if (!useOriginal && hdrCurve.w > 0.5) {
                srgb = applySDRHDRPreview(srgb, hdrCurve, localLinLum, hasLocalLuma);
            }
            return float4(srgbToDisplayP3(srgb), 1.0);
        }
        if (hdrCurve.z > 0.5) {
            // 16F Extended Linear Display P3 EDR swapchain (.rgba16Float)
            return float4(applyEDROutput(srgb, hdrCurve, localLinLum, hasLocalLuma, useOriginal), 1.0);
        }
        if (!useOriginal && hdrCurve.w > 0.5) {
            srgb = applySDRHDRPreview(srgb, hdrCurve, localLinLum, hasLocalLuma);
        }
        return float4(clamp(srgb, 0.0, 1.0), 1.0);
    }

    // MARK: - 1/16 Local Luminance Map (2 Tiny Compute Passes, ~16 KB, <0.08 ms)

    kernel void local_luma_downsample_yuv(
        texture2d<float, access::sample> yTex [[texture(0)]],
        texture2d<half, access::write> outTex [[texture(1)]],
        constant LocalLumaUniforms &u [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        uint outW = outTex.get_width();
        uint outH = outTex.get_height();
        if (gid.x >= outW || gid.y >= outH) return;

        constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 cellSize = 1.0 / float2(outW, outH);
        float2 baseUV = float2(gid) * cellSize;

        float acc = 0.0;
        for (int dy = 0; dy < 4; ++dy) {
            for (int dx = 0; dx < 4; ++dx) {
                float2 uv = baseUV + (float2(dx, dy) + 0.5) * (cellSize * 0.25);
                float y = decodeLumaNormalized(yTex.sample(lin, uv).r, u.isFullRange, u.is10BitP010);
                acc += pow(y, 2.2);
            }
        }
        outTex.write(half4(half(acc * 0.0625), 0.0h, 0.0h, 1.0h), gid);
    }

    kernel void local_luma_downsample_bgra(
        texture2d<half, access::sample> bgraTex [[texture(0)]],
        texture2d<half, access::write> outTex [[texture(1)]],
        constant LocalLumaUniforms &u [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        uint outW = outTex.get_width();
        uint outH = outTex.get_height();
        if (gid.x >= outW || gid.y >= outH) return;

        constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 cellSize = 1.0 / float2(outW, outH);
        float2 baseUV = float2(gid) * cellSize;

        float acc = 0.0;
        for (int dy = 0; dy < 4; ++dy) {
            for (int dx = 0; dx < 4; ++dx) {
                float2 uv = baseUV + (float2(dx, dy) + 0.5) * (cellSize * 0.25);
                float3 rgb = float3(clamp(bgraTex.sample(lin, uv).rgb, half3(0.0h), half3(1.0h)));
                float y = luma709(rgb);
                acc += pow(y, 2.2);
            }
        }
        outTex.write(half4(half(acc * 0.0625), 0.0h, 0.0h, 1.0h), gid);
    }

    kernel void local_luma_blur(
        texture2d<half, access::sample> inTex [[texture(0)]],
        texture2d<half, access::write> outTex [[texture(1)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        uint w = outTex.get_width();
        uint h = outTex.get_height();
        if (gid.x >= w || gid.y >= h) return;

        constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 ts = 1.0 / float2(w, h);
        float2 uv = (float2(gid) + 0.5) * ts;

        // Wide 9-tap tent blur at 1/16 resolution -> smooth ~48px ambient luminance field.
        float c = float(inTex.sample(lin, uv).r) * 0.25;
        float e = (
            float(inTex.sample(lin, uv + float2(-1.5 * ts.x, 0.0)).r) +
            float(inTex.sample(lin, uv + float2( 1.5 * ts.x, 0.0)).r) +
            float(inTex.sample(lin, uv + float2(0.0, -1.5 * ts.y)).r) +
            float(inTex.sample(lin, uv + float2(0.0,  1.5 * ts.y)).r)
        ) * 0.125;
        float d = (
            float(inTex.sample(lin, uv + float2(-1.5 * ts.x, -1.5 * ts.y)).r) +
            float(inTex.sample(lin, uv + float2( 1.5 * ts.x, -1.5 * ts.y)).r) +
            float(inTex.sample(lin, uv + float2(-1.5 * ts.x,  1.5 * ts.y)).r) +
            float(inTex.sample(lin, uv + float2( 1.5 * ts.x,  1.5 * ts.y)).r)
        ) * 0.0625;
        outTex.write(half4(half(clamp(c + e + d, 0.0, 1.0)), 0.0h, 0.0h, 1.0h), gid);
    }

    // MARK: - MIT Artoriuz/ArtCNN Pure-Luma Tiled FP16 Compute Kernels (16×16 Tile + 1px Halo)

    /// Layer 0 (YUV input): 1 -> 16 channels (4×half4 slices), no ReLU (long-skip base).
    kernel void artcnn_conv0_yuv(
        texture2d<float, access::read> yTex [[texture(0)]],
        texture2d_array<half, access::write> outTex [[texture(1)]],
        constant ArtCNNConv0Weights &w [[buffer(0)]],
        constant ArtCNNConv0Uniforms &u [[buffer(1)]],
        uint2 gid [[thread_position_in_grid]],
        uint2 lid [[thread_position_in_threadgroup]],
        uint2 tgId [[threadgroup_position_in_grid]]
    ) {
        threadgroup half tile[18][18];
        int srcW = int(yTex.get_width());
        int srcH = int(yTex.get_height());
        int2 base = int2(tgId) * 16 - int2(1, 1);

        for (uint ty = lid.y; ty < 18; ty += 16) {
            for (uint tx = lid.x; tx < 18; tx += 16) {
                int2 c = clamp(base + int2(tx, ty), int2(0), int2(srcW - 1, srcH - 1));
                float yRaw = yTex.read(uint2(c)).r;
                tile[ty][tx] = half(decodeLumaNormalized(yRaw, u.isFullRange, u.is10BitP010));
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (int(gid.x) >= srcW || int(gid.y) >= srcH) return;

        half s0 = tile[lid.y + 0][lid.x + 0];
        half s1 = tile[lid.y + 0][lid.x + 1];
        half s2 = tile[lid.y + 0][lid.x + 2];
        half s3 = tile[lid.y + 1][lid.x + 0];
        half s4 = tile[lid.y + 1][lid.x + 1];
        half s5 = tile[lid.y + 1][lid.x + 2];
        half s6 = tile[lid.y + 2][lid.x + 0];
        half s7 = tile[lid.y + 2][lid.x + 1];
        half s8 = tile[lid.y + 2][lid.x + 2];

        for (uint o = 0; o < 4; ++o) {
            half4 r = w.bias[o];
            r += w.w[o][0] * s0;
            r += w.w[o][1] * s1;
            r += w.w[o][2] * s2;
            r += w.w[o][3] * s3;
            r += w.w[o][4] * s4;
            r += w.w[o][5] * s5;
            r += w.w[o][6] * s6;
            r += w.w[o][7] * s7;
            r += w.w[o][8] * s8;
            outTex.write(r, gid, o);
        }
    }

    /// Layer 0 (BGRA input): extracts BT.709 Luma on the fly -> 16 channels, no ReLU.
    kernel void artcnn_conv0_bgra(
        texture2d<half, access::read> bgraTex [[texture(0)]],
        texture2d_array<half, access::write> outTex [[texture(1)]],
        constant ArtCNNConv0Weights &w [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]],
        uint2 lid [[thread_position_in_threadgroup]],
        uint2 tgId [[threadgroup_position_in_grid]]
    ) {
        threadgroup half tile[18][18];
        int srcW = int(bgraTex.get_width());
        int srcH = int(bgraTex.get_height());
        int2 base = int2(tgId) * 16 - int2(1, 1);

        for (uint ty = lid.y; ty < 18; ty += 16) {
            for (uint tx = lid.x; tx < 18; tx += 16) {
                int2 c = clamp(base + int2(tx, ty), int2(0), int2(srcW - 1, srcH - 1));
                half3 rgb = clamp(bgraTex.read(uint2(c)).rgb, half3(0.0h), half3(1.0h));
                tile[ty][tx] = dot(rgb, half3(0.2126h, 0.7152h, 0.0722h));
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (int(gid.x) >= srcW || int(gid.y) >= srcH) return;

        half s0 = tile[lid.y + 0][lid.x + 0];
        half s1 = tile[lid.y + 0][lid.x + 1];
        half s2 = tile[lid.y + 0][lid.x + 2];
        half s3 = tile[lid.y + 1][lid.x + 0];
        half s4 = tile[lid.y + 1][lid.x + 1];
        half s5 = tile[lid.y + 1][lid.x + 2];
        half s6 = tile[lid.y + 2][lid.x + 0];
        half s7 = tile[lid.y + 2][lid.x + 1];
        half s8 = tile[lid.y + 2][lid.x + 2];

        for (uint o = 0; o < 4; ++o) {
            half4 r = w.bias[o];
            r += w.w[o][0] * s0;
            r += w.w[o][1] * s1;
            r += w.w[o][2] * s2;
            r += w.w[o][3] * s3;
            r += w.w[o][4] * s4;
            r += w.w[o][5] * s5;
            r += w.w[o][6] * s6;
            r += w.w[o][7] * s7;
            r += w.w[o][8] * s8;
            outTex.write(r, gid, o);
        }
    }

    /// Layers 1..5: 16 -> 16 channels, 2×1 pixels-per-thread weight-reuse tiled kernel!
    /// Each 16×16 threadgroup covers a 32×16 tile (18×34 shared SRAM = 19.5 KB) and reuses every
    /// loaded `half4x4` weight matrix across 2 adjacent pixels simultaneously with minimal register pressure.
    kernel void artcnn_conv_hidden(
        texture2d_array<half, access::read> inTex [[texture(0)]],
        texture2d_array<half, access::write> outTex [[texture(1)]],
        constant ArtCNNHiddenWeights &w [[buffer(0)]],
        constant ArtCNNHiddenUniforms &u [[buffer(1)]],
        uint2 lid [[thread_position_in_threadgroup]],
        uint2 tgId [[threadgroup_position_in_grid]]
    ) {
        threadgroup half4 tile[4][18][34];
        int srcW = int(inTex.get_width());
        int srcH = int(inTex.get_height());
        int2 base = int2(int(tgId.x) * 32 - 1, int(tgId.y) * 16 - 1);

        for (uint ty = lid.y; ty < 18; ty += 16) {
            for (uint tx = lid.x; tx < 34; tx += 16) {
                int2 c = clamp(base + int2(int(tx), int(ty)), int2(0), int2(srcW - 1, srcH - 1));
                tile[0][ty][tx] = inTex.read(uint2(c), 0);
                tile[1][ty][tx] = inTex.read(uint2(c), 1);
                tile[2][ty][tx] = inTex.read(uint2(c), 2);
                tile[3][ty][tx] = inTex.read(uint2(c), 3);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        int gx0 = int(tgId.x) * 32 + int(lid.x) * 2;
        int gy = int(tgId.y) * 16 + int(lid.y);
        if (gx0 >= srcW || gy >= srcH) return;
        bool hasSecond = (gx0 + 1 < srcW);

        uint lx2 = lid.x * 2;
        half4 zero = half4(0.0h);

        for (uint o = 0; o < 4; ++o) {
            half4 rA = w.bias[o];
            half4 rB = w.bias[o];
            for (uint ic = 0; ic < 4; ++ic) {
                for (uint ky = 0; ky < 3; ++ky) {
                    uint kBase = ky * 3;
                    uint yRow = lid.y + ky;
                    half4 s0 = tile[ic][yRow][lx2 + 0];
                    half4 s1 = tile[ic][yRow][lx2 + 1];
                    half4 s2 = tile[ic][yRow][lx2 + 2];
                    half4 s3 = tile[ic][yRow][lx2 + 3];

                    half4x4 m0 = w.m[o][ic][kBase + 0];
                    half4x4 m1 = w.m[o][ic][kBase + 1];
                    half4x4 m2 = w.m[o][ic][kBase + 2];

                    rA += m0 * s0 + m1 * s1 + m2 * s2;
                    rB += m0 * s1 + m1 * s2 + m2 * s3;
                }
            }
            if (u.applyReLU != 0) {
                rA = max(rA, zero);
                rB = max(rB, zero);
            }
            outTex.write(rA, uint2(uint(gx0), uint(gy)), o);
            if (hasSecond) {
                outTex.write(rB, uint2(uint(gx0 + 1), uint(gy)), o);
            }
        }
    }

    /// Layer 6: reads (conv5 + conv0) long residual skip -> outputs 4 sub-pixels (2× virtual luma) at 1× resolution.
    kernel void artcnn_conv_last(
        texture2d_array<half, access::read> conv5Tex [[texture(0)]],
        texture2d_array<half, access::read> conv0Tex [[texture(1)]],
        texture2d<half, access::write> outSubpixelTex [[texture(2)]],
        constant ArtCNNLastWeights &w [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]],
        uint2 lid [[thread_position_in_threadgroup]],
        uint2 tgId [[threadgroup_position_in_grid]]
    ) {
        threadgroup half4 tile[4][18][18];
        int srcW = int(conv5Tex.get_width());
        int srcH = int(conv5Tex.get_height());
        int2 base = int2(tgId) * 16 - int2(1, 1);

        for (uint ty = lid.y; ty < 18; ty += 16) {
            for (uint tx = lid.x; tx < 18; tx += 16) {
                int2 c = clamp(base + int2(tx, ty), int2(0), int2(srcW - 1, srcH - 1));
                tile[0][ty][tx] = conv5Tex.read(uint2(c), 0) + conv0Tex.read(uint2(c), 0);
                tile[1][ty][tx] = conv5Tex.read(uint2(c), 1) + conv0Tex.read(uint2(c), 1);
                tile[2][ty][tx] = conv5Tex.read(uint2(c), 2) + conv0Tex.read(uint2(c), 2);
                tile[3][ty][tx] = conv5Tex.read(uint2(c), 3) + conv0Tex.read(uint2(c), 3);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (int(gid.x) >= srcW || int(gid.y) >= srcH) return;

        half4 r = w.bias;
        for (uint ic = 0; ic < 4; ++ic) {
            r += w.m[ic][0] * tile[ic][lid.y + 0][lid.x + 0];
            r += w.m[ic][1] * tile[ic][lid.y + 0][lid.x + 1];
            r += w.m[ic][2] * tile[ic][lid.y + 0][lid.x + 2];
            r += w.m[ic][3] * tile[ic][lid.y + 1][lid.x + 0];
            r += w.m[ic][4] * tile[ic][lid.y + 1][lid.x + 1];
            r += w.m[ic][5] * tile[ic][lid.y + 1][lid.x + 2];
            r += w.m[ic][6] * tile[ic][lid.y + 2][lid.x + 0];
            r += w.m[ic][7] * tile[ic][lid.y + 2][lid.x + 1];
            r += w.m[ic][8] * tile[ic][lid.y + 2][lid.x + 2];
        }
        outSubpixelTex.write(clamp(r, half4(0.0h), half4(1.0h)), gid);
    }

    // MARK: - Unified Single-Pass Presentation (SDR & Native EDR Display-P3)

    struct PresentVertexOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex PresentVertexOut present_vertex(uint vid [[vertex_id]]) {
        float2 positions[3] = {
            float2(-1.0, -1.0),
            float2( 3.0, -1.0),
            float2(-1.0,  3.0)
        };
        float2 uvs[3] = {
            float2(0.0, 1.0),
            float2(2.0, 1.0),
            float2(0.0, -1.0)
        };
        PresentVertexOut out;
        out.position = float4(positions[vid], 0.0, 1.0);
        out.uv = uvs[vid];
        return out;
    }

    /// Direct YUV (NV12 / 10-bit P010) presentation shader:
    /// Luma-Guided 4:2:0 Chroma AA + Dual-Round Deband + FidelityFX CAS + Anime Ink + Local-Aware Color/EDR HDR + Split.
    fragment float4 present_fragment_direct_yuv(
        PresentVertexOut in [[stage_in]],
        texture2d<float, access::sample> yTex [[texture(0)]],
        texture2d<float, access::sample> cbcrTex [[texture(1)]],
        texture2d<half, access::sample> localLumaTex [[texture(2)]],
        constant PresentFusedUniforms &u [[buffer(0)]]
    ) {
        constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 videoUV = in.uv * u.uvTransform.xy + u.uvTransform.zw;
        if (videoUV.x < 0.0 || videoUV.x > 1.0 || videoUV.y < 0.0 || videoUV.y > 1.0) {
            return float4(0.0, 0.0, 0.0, 1.0);
        }

        bool useOriginal = (u.flags.w != 0) || (u.splitParams.x >= 0.0 && in.uv.x > u.splitParams.x);
        bool hasLocalLuma = (u.splitParams.w > 0.5);
        float localLinLum = hasLocalLuma ? float(localLumaTex.sample(lin, videoUV).r) : 0.35;

        if (useOriginal) {
            float3 orig = sampleYUVLinear(yTex, cbcrTex, lin, videoUV, u.formatFlags);
            return finalizePresentOutput(orig, u.hdrCurve, localLinLum, hasLocalLuma, true);
        }

        // Enhanced path uses Luma-Guided 4:2:0 Chroma AA for razor-sharp colored anime outlines.
        float3 rgb = sampleYUVChromaAA(yTex, cbcrTex, lin, videoUV, u.formatFlags);
        float2 ts = u.texelSize.xy;

        if (u.flags.y != 0) {
            float2 pix = videoUV * u.texelSize.zw;
            float n1 = interleavedGradientNoise(pix + float2(float(u.formatFlags.w & 63) * 1.7, 0.0));
            float n2 = interleavedGradientNoise(pix + float2(0.0, float((u.formatFlags.w + 17) & 63) * 2.3));
            float angle1 = 6.2831853 * n2;
            float r1 = 16.0 * (0.35 + 0.65 * n1);
            float2 d1 = float2(cos(angle1), sin(angle1)) * r1 * ts;
            float2 d1p = float2(-d1.y, d1.x);

            rgb = blendDebandRound(
                rgb,
                sampleYUVLinear(yTex, cbcrTex, lin, videoUV + d1, u.formatFlags),
                sampleYUVLinear(yTex, cbcrTex, lin, videoUV - d1, u.formatFlags),
                sampleYUVLinear(yTex, cbcrTex, lin, videoUV + d1p, u.formatFlags),
                sampleYUVLinear(yTex, cbcrTex, lin, videoUV - d1p, u.formatFlags),
                0.024
            );

            float angle2 = angle1 + 0.78539816;
            float r2 = 6.0 * (0.40 + 0.60 * fract(n1 + n2));
            float2 d2 = float2(cos(angle2), sin(angle2)) * r2 * ts;
            float2 d2p = float2(-d2.y, d2.x);

            rgb = blendDebandRound(
                rgb,
                sampleYUVLinear(yTex, cbcrTex, lin, videoUV + d2, u.formatFlags),
                sampleYUVLinear(yTex, cbcrTex, lin, videoUV - d2, u.formatFlags),
                sampleYUVLinear(yTex, cbcrTex, lin, videoUV + d2p, u.formatFlags),
                sampleYUVLinear(yTex, cbcrTex, lin, videoUV - d2p, u.formatFlags),
                0.016
            );

            float triDither = (n1 + n2 - 1.0) * (0.75 / 255.0);
            rgb = clamp(rgb + triDither, 0.0, 1.0);
        }

        if (u.flags.x != 0) {
            float yC  = decodeLumaNormalized(yTex.sample(lin, videoUV).r, u.formatFlags.y, u.formatFlags.z);
            float yL  = decodeLumaNormalized(yTex.sample(lin, videoUV + float2(-ts.x, 0.0)).r, u.formatFlags.y, u.formatFlags.z);
            float yR  = decodeLumaNormalized(yTex.sample(lin, videoUV + float2( ts.x, 0.0)).r, u.formatFlags.y, u.formatFlags.z);
            float yT  = decodeLumaNormalized(yTex.sample(lin, videoUV + float2(0.0, -ts.y)).r, u.formatFlags.y, u.formatFlags.z);
            float yB  = decodeLumaNormalized(yTex.sample(lin, videoUV + float2(0.0,  ts.y)).r, u.formatFlags.y, u.formatFlags.z);
            float yTL = decodeLumaNormalized(yTex.sample(lin, videoUV + float2(-2.0 * ts.x, -2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
            float yTR = decodeLumaNormalized(yTex.sample(lin, videoUV + float2( 2.0 * ts.x, -2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
            float yBL = decodeLumaNormalized(yTex.sample(lin, videoUV + float2(-2.0 * ts.x,  2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
            float yBR = decodeLumaNormalized(yTex.sample(lin, videoUV + float2( 2.0 * ts.x,  2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
            float ySharp = applyCASAndInkLuma(yC, yL, yR, yT, yB, yTL, yTR, yBL, yBR, u.splitParams.y, u.splitParams.z);
            rgb = clamp(rgb + float3(ySharp - yC), 0.0, 1.0);
        }

        if (u.flags.z != 0) {
            rgb = applyColorStyle(rgb, u.flags.z, localLinLum, hasLocalLuma);
        }

        return finalizePresentOutput(rgb, u.hdrCurve, localLinLum, hasLocalLuma, false);
    }

    /// Direct BGRA/RGBA presentation shader (zero intermediate textures).
    fragment float4 present_fragment_rgba(
        PresentVertexOut in [[stage_in]],
        texture2d<half, access::sample> enhancedTex [[texture(0)]],
        texture2d<half, access::sample> originalTex [[texture(1)]],
        texture2d<half, access::sample> localLumaTex [[texture(2)]],
        constant PresentFusedUniforms &u [[buffer(0)]]
    ) {
        constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 videoUV = in.uv * u.uvTransform.xy + u.uvTransform.zw;
        if (videoUV.x < 0.0 || videoUV.x > 1.0 || videoUV.y < 0.0 || videoUV.y > 1.0) {
            return float4(0.0, 0.0, 0.0, 1.0);
        }

        bool useOriginal = (u.flags.w != 0) || (u.splitParams.x >= 0.0 && in.uv.x > u.splitParams.x);
        bool hasLocalLuma = (u.splitParams.w > 0.5);
        float localLinLum = hasLocalLuma ? float(localLumaTex.sample(lin, videoUV).r) : 0.35;

        if (useOriginal) {
            float3 orig = float3(clamp(originalTex.sample(lin, videoUV).rgb, half3(0.0h), half3(1.0h)));
            return finalizePresentOutput(orig, u.hdrCurve, localLinLum, hasLocalLuma, true);
        }

        float3 rgb = float3(clamp(enhancedTex.sample(lin, videoUV).rgb, half3(0.0h), half3(1.0h)));
        float2 ts = u.texelSize.xy;

        if (u.flags.y != 0) {
            float2 pix = videoUV * u.texelSize.zw;
            float n1 = interleavedGradientNoise(pix + float2(float(u.formatFlags.w & 63) * 1.7, 0.0));
            float n2 = interleavedGradientNoise(pix + float2(0.0, float((u.formatFlags.w + 17) & 63) * 2.3));
            float angle1 = 6.2831853 * n2;
            float r1 = 16.0 * (0.35 + 0.65 * n1);
            float2 d1 = float2(cos(angle1), sin(angle1)) * r1 * ts;
            float2 d1p = float2(-d1.y, d1.x);

            rgb = blendDebandRound(
                rgb,
                float3(clamp(enhancedTex.sample(lin, videoUV + d1).rgb, half3(0.0h), half3(1.0h))),
                float3(clamp(enhancedTex.sample(lin, videoUV - d1).rgb, half3(0.0h), half3(1.0h))),
                float3(clamp(enhancedTex.sample(lin, videoUV + d1p).rgb, half3(0.0h), half3(1.0h))),
                float3(clamp(enhancedTex.sample(lin, videoUV - d1p).rgb, half3(0.0h), half3(1.0h))),
                0.024
            );

            float angle2 = angle1 + 0.78539816;
            float r2 = 6.0 * (0.40 + 0.60 * fract(n1 + n2));
            float2 d2 = float2(cos(angle2), sin(angle2)) * r2 * ts;
            float2 d2p = float2(-d2.y, d2.x);

            rgb = blendDebandRound(
                rgb,
                float3(clamp(enhancedTex.sample(lin, videoUV + d2).rgb, half3(0.0h), half3(1.0h))),
                float3(clamp(enhancedTex.sample(lin, videoUV - d2).rgb, half3(0.0h), half3(1.0h))),
                float3(clamp(enhancedTex.sample(lin, videoUV + d2p).rgb, half3(0.0h), half3(1.0h))),
                float3(clamp(enhancedTex.sample(lin, videoUV - d2p).rgb, half3(0.0h), half3(1.0h))),
                0.016
            );

            float triDither = (n1 + n2 - 1.0) * (0.75 / 255.0);
            rgb = clamp(rgb + triDither, 0.0, 1.0);
        }

        if (u.flags.x != 0) {
            float3 cL  = float3(clamp(enhancedTex.sample(lin, videoUV + float2(-ts.x, 0.0)).rgb, half3(0.0h), half3(1.0h)));
            float3 cR  = float3(clamp(enhancedTex.sample(lin, videoUV + float2( ts.x, 0.0)).rgb, half3(0.0h), half3(1.0h)));
            float3 cT  = float3(clamp(enhancedTex.sample(lin, videoUV + float2(0.0, -ts.y)).rgb, half3(0.0h), half3(1.0h)));
            float3 cB  = float3(clamp(enhancedTex.sample(lin, videoUV + float2(0.0,  ts.y)).rgb, half3(0.0h), half3(1.0h)));
            float3 cTL = float3(clamp(enhancedTex.sample(lin, videoUV + float2(-2.0 * ts.x, -2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h)));
            float3 cTR = float3(clamp(enhancedTex.sample(lin, videoUV + float2( 2.0 * ts.x, -2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h)));
            float3 cBL = float3(clamp(enhancedTex.sample(lin, videoUV + float2(-2.0 * ts.x,  2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h)));
            float3 cBR = float3(clamp(enhancedTex.sample(lin, videoUV + float2( 2.0 * ts.x,  2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h)));
            rgb = applyCASAndInk(rgb, cL, cR, cT, cB, cTL, cTR, cBL, cBR, u.splitParams.y, u.splitParams.z);
        }

        if (u.flags.z != 0) {
            rgb = applyColorStyle(rgb, u.flags.z, localLinLum, hasLocalLuma);
        }

        return finalizePresentOutput(rgb, u.hdrCurve, localLinLum, hasLocalLuma, false);
    }

    /// ArtCNN 2× Luma + Luma-Guided 4:2:0 Chroma AA + Dual-Round Deband + Local-Aware Color/EDR HDR (YUV input).
    /// Reads 1× `conv2d_6` directly — ZERO 4K working texture allocation!
    fragment float4 present_fragment_artcnn_yuv(
        PresentVertexOut in [[stage_in]],
        texture2d<half, access::read> subpixelTex [[texture(0)]],
        texture2d<float, access::sample> yTex [[texture(1)]],
        texture2d<float, access::sample> cbcrTex [[texture(2)]],
        texture2d<half, access::sample> localLumaTex [[texture(3)]],
        constant PresentFusedUniforms &u [[buffer(0)]]
    ) {
        constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 videoUV = in.uv * u.uvTransform.xy + u.uvTransform.zw;
        if (videoUV.x < 0.0 || videoUV.x > 1.0 || videoUV.y < 0.0 || videoUV.y > 1.0) {
            return float4(0.0, 0.0, 0.0, 1.0);
        }

        bool useOriginal = (u.flags.w != 0) || (u.splitParams.x >= 0.0 && in.uv.x > u.splitParams.x);
        bool hasLocalLuma = (u.splitParams.w > 0.5);
        float localLinLum = hasLocalLuma ? float(localLumaTex.sample(lin, videoUV).r) : 0.35;

        if (useOriginal) {
            float3 orig = sampleYUVLinear(yTex, cbcrTex, lin, videoUV, u.formatFlags);
            return finalizePresentOutput(orig, u.hdrCurve, localLinLum, hasLocalLuma, true);
        }

        int2 srcSize = int2(subpixelTex.get_width(), subpixelTex.get_height());
        float3 rgb = sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV, srcSize, u.formatFlags, u.splitParams.y, u.splitParams.z);

        if (u.flags.y != 0) {
            float2 ts = u.texelSize.xy;
            float2 pix = videoUV * u.texelSize.zw;
            float n1 = interleavedGradientNoise(pix + float2(float(u.formatFlags.w & 63) * 1.7, 0.0));
            float n2 = interleavedGradientNoise(pix + float2(0.0, float((u.formatFlags.w + 17) & 63) * 2.3));
            float angle1 = 6.2831853 * n2;
            float r1 = 16.0 * (0.35 + 0.65 * n1);
            float2 d1 = float2(cos(angle1), sin(angle1)) * r1 * ts;
            float2 d1p = float2(-d1.y, d1.x);

            rgb = blendDebandRound(
                rgb,
                sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV + d1, srcSize, u.formatFlags),
                sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV - d1, srcSize, u.formatFlags),
                sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV + d1p, srcSize, u.formatFlags),
                sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV - d1p, srcSize, u.formatFlags),
                0.022
            );

            float angle2 = angle1 + 0.78539816;
            float r2 = 6.0 * (0.40 + 0.60 * fract(n1 + n2));
            float2 d2 = float2(cos(angle2), sin(angle2)) * r2 * ts;
            float2 d2p = float2(-d2.y, d2.x);

            rgb = blendDebandRound(
                rgb,
                sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV + d2, srcSize, u.formatFlags),
                sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV - d2, srcSize, u.formatFlags),
                sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV + d2p, srcSize, u.formatFlags),
                sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV - d2p, srcSize, u.formatFlags),
                0.015
            );

            float triDither = (n1 + n2 - 1.0) * (0.75 / 255.0);
            rgb = clamp(rgb + triDither, 0.0, 1.0);
        }

        if (u.flags.z != 0) {
            rgb = applyColorStyle(rgb, u.flags.z, localLinLum, hasLocalLuma);
        }

        return finalizePresentOutput(rgb, u.hdrCurve, localLinLum, hasLocalLuma, false);
    }

    /// ArtCNN 2× Luma + Dual-Round Deband + Local-Aware Color/EDR HDR (BGRA input).
    fragment float4 present_fragment_artcnn_bgra(
        PresentVertexOut in [[stage_in]],
        texture2d<half, access::read> subpixelTex [[texture(0)]],
        texture2d<half, access::sample> bgraTex [[texture(1)]],
        texture2d<half, access::sample> localLumaTex [[texture(2)]],
        constant PresentFusedUniforms &u [[buffer(0)]]
    ) {
        constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 videoUV = in.uv * u.uvTransform.xy + u.uvTransform.zw;
        if (videoUV.x < 0.0 || videoUV.x > 1.0 || videoUV.y < 0.0 || videoUV.y > 1.0) {
            return float4(0.0, 0.0, 0.0, 1.0);
        }

        bool useOriginal = (u.flags.w != 0) || (u.splitParams.x >= 0.0 && in.uv.x > u.splitParams.x);
        bool hasLocalLuma = (u.splitParams.w > 0.5);
        float localLinLum = hasLocalLuma ? float(localLumaTex.sample(lin, videoUV).r) : 0.35;

        if (useOriginal) {
            float3 orig = float3(clamp(bgraTex.sample(lin, videoUV).rgb, half3(0.0h), half3(1.0h)));
            return finalizePresentOutput(orig, u.hdrCurve, localLinLum, hasLocalLuma, true);
        }

        int2 srcSize = int2(subpixelTex.get_width(), subpixelTex.get_height());
        float3 rgb = sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV, srcSize, u.splitParams.y, u.splitParams.z);

        if (u.flags.y != 0) {
            float2 ts = u.texelSize.xy;
            float2 pix = videoUV * u.texelSize.zw;
            float n1 = interleavedGradientNoise(pix + float2(float(u.formatFlags.w & 63) * 1.7, 0.0));
            float n2 = interleavedGradientNoise(pix + float2(0.0, float((u.formatFlags.w + 17) & 63) * 2.3));
            float angle1 = 6.2831853 * n2;
            float r1 = 16.0 * (0.35 + 0.65 * n1);
            float2 d1 = float2(cos(angle1), sin(angle1)) * r1 * ts;
            float2 d1p = float2(-d1.y, d1.x);

            rgb = blendDebandRound(
                rgb,
                sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV + d1, srcSize),
                sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV - d1, srcSize),
                sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV + d1p, srcSize),
                sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV - d1p, srcSize),
                0.022
            );

            float angle2 = angle1 + 0.78539816;
            float r2 = 6.0 * (0.40 + 0.60 * fract(n1 + n2));
            float2 d2 = float2(cos(angle2), sin(angle2)) * r2 * ts;
            float2 d2p = float2(-d2.y, d2.x);

            rgb = blendDebandRound(
                rgb,
                sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV + d2, srcSize),
                sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV - d2, srcSize),
                sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV + d2p, srcSize),
                sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV - d2p, srcSize),
                0.015
            );

            float triDither = (n1 + n2 - 1.0) * (0.75 / 255.0);
            rgb = clamp(rgb + triDither, 0.0, 1.0);
        }

        if (u.flags.z != 0) {
            rgb = applyColorStyle(rgb, u.flags.z, localLinLum, hasLocalLuma);
        }

        return finalizePresentOutput(rgb, u.hdrCurve, localLinLum, hasLocalLuma, false);
    }

    // MARK: - tvOS Single-Pass Fused 10-bit BT.2020 HLG P010 Output Packing

    inline float hlgOETF(float e) {
        if (e <= 1.0 / 12.0) {
            return sqrt(3.0 * max(0.0, e));
        }
        return 0.17883277 * log(max(12.0 * e - 0.28466892, 1e-6)) + 0.55991073;
    }

    inline float3 rgbToHLG(float3 rgb, constant PackHLGUniforms &u, float localLinLum, bool hasLocalLuma, bool useOriginal) {
        if (!useOriginal && hasLocalLuma) {
            rgb = applyLocalShadowLift(rgb, localLinLum);
        }
        float3 light = pow(clamp(rgb, 0.0, 1.0), float3(2.4));
        light = max(float3(dot(u.row0.xyz, light), dot(u.row1.xyz, light), dot(u.row2.xyz, light)), float3(0.0));
        float lum = dot(float3(0.2627, 0.6780, 0.0593), light);
        float past = useOriginal ? 0.0 : max(0.0, (lum - u.curve.x) / max(1.0 - u.curve.x, 1e-4));

        float localFactor = 1.0;
        if (!useOriginal && hasLocalLuma) {
            float fullWhiteAtten = mix(1.0, 0.34, smoothstep(0.55, 0.92, localLinLum));
            float salience = clamp((lum - localLinLum * 0.80) / max(1.0 - localLinLum * 0.80, 0.18), 0.0, 1.0);
            localFactor = clamp(fullWhiteAtten * mix(0.68, 1.18, salience), 0.28, 1.0);
        }

        float effectivePast2 = past * past * localFactor;
        if (!useOriginal && effectivePast2 > 0.001 && lum > 1e-4) {
            float satLift = 1.0 + 0.12 * effectivePast2;
            light = max(mix(float3(lum), light, satLift), float3(0.0));
        }

        float target = u.curve.z * lum + (1.0 - u.curve.z) * u.curve.y * effectivePast2;
        float3 scene = lum > 1e-5 ? light * (target / lum) * pow(max(target, 1e-5), -0.2 / 1.2) : float3(0.0);
        float peak = max(scene.r, max(scene.g, scene.b));
        if (peak > 1.0) scene /= peak;
        return float3(hlgOETF(scene.r), hlgOETF(scene.g), hlgOETF(scene.b));
    }

    inline bool isOriginalAtVideoUV(float2 uv, constant PackHLGUniforms &u) {
        if (u.flags.w != 0) return true;
        if (u.splitParams.x < 0.0) return false;
        float scaleX = max(u.uvTransform.x, 1e-4);
        float screenX = (uv.x - u.uvTransform.z) / scaleX;
        return screenX > u.splitParams.x;
    }

    /// Direct YUV -> 10-bit BT.2020 HLG P010 packer (Luma-Guided Chroma AA + Dual-Round Deband + CAS + Local HLG).
    kernel void pack_direct_yuv_to_p010_hlg(
        texture2d<float, access::sample> yTex [[texture(0)]],
        texture2d<float, access::sample> cbcrTex [[texture(1)]],
        texture2d<half, access::sample> localLumaTex [[texture(2)]],
        texture2d<float, access::write> lumaOut [[texture(3)]],
        texture2d<float, access::write> chromaOut [[texture(4)]],
        constant PackHLGUniforms &u [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        uint outW = lumaOut.get_width();
        uint outH = lumaOut.get_height();
        uint2 chromaSize = uint2(chromaOut.get_width(), chromaOut.get_height());
        if (gid.x >= chromaSize.x || gid.y >= chromaSize.y) return;

        constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 ts = u.texelSize.xy;
        bool hasLocalLuma = (u.curve.w > 0.5);
        float2 sumChroma = float2(0.0);
        float count = 0.0;

        for (uint dy = 0; dy < 2; dy++) {
            for (uint dx = 0; dx < 2; dx++) {
                uint2 pos = gid * 2 + uint2(dx, dy);
                if (pos.x >= outW || pos.y >= outH) continue;

                float2 uv = (float2(pos) + 0.5) / float2(outW, outH);
                bool useOriginal = isOriginalAtVideoUV(uv, u);
                float localLinLum = hasLocalLuma ? float(localLumaTex.sample(lin, uv).r) : 0.35;
                float3 rgb = useOriginal
                    ? sampleYUVLinear(yTex, cbcrTex, lin, uv, u.formatFlags)
                    : sampleYUVChromaAA(yTex, cbcrTex, lin, uv, u.formatFlags);

                if (!useOriginal) {
                    if (u.flags.y != 0) {
                        float2 pix = float2(pos);
                        float n1 = interleavedGradientNoise(pix + float2(float(u.formatFlags.w & 63) * 1.7, 0.0));
                        float n2 = interleavedGradientNoise(pix + float2(0.0, float((u.formatFlags.w + 17) & 63) * 2.3));
                        float angle1 = 6.2831853 * n2;
                        float r1 = 16.0 * (0.35 + 0.65 * n1);
                        float2 d1 = float2(cos(angle1), sin(angle1)) * r1 * ts;
                        float2 d1p = float2(-d1.y, d1.x);

                        rgb = blendDebandRound(
                            rgb,
                            sampleYUVLinear(yTex, cbcrTex, lin, uv + d1, u.formatFlags),
                            sampleYUVLinear(yTex, cbcrTex, lin, uv - d1, u.formatFlags),
                            sampleYUVLinear(yTex, cbcrTex, lin, uv + d1p, u.formatFlags),
                            sampleYUVLinear(yTex, cbcrTex, lin, uv - d1p, u.formatFlags),
                            0.024
                        );

                        float angle2 = angle1 + 0.78539816;
                        float r2 = 6.0 * (0.40 + 0.60 * fract(n1 + n2));
                        float2 d2 = float2(cos(angle2), sin(angle2)) * r2 * ts;
                        float2 d2p = float2(-d2.y, d2.x);

                        rgb = blendDebandRound(
                            rgb,
                            sampleYUVLinear(yTex, cbcrTex, lin, uv + d2, u.formatFlags),
                            sampleYUVLinear(yTex, cbcrTex, lin, uv - d2, u.formatFlags),
                            sampleYUVLinear(yTex, cbcrTex, lin, uv + d2p, u.formatFlags),
                            sampleYUVLinear(yTex, cbcrTex, lin, uv - d2p, u.formatFlags),
                            0.016
                        );
                    }
                    if (u.flags.x != 0) {
                        float yC  = decodeLumaNormalized(yTex.sample(lin, uv).r, u.formatFlags.y, u.formatFlags.z);
                        float yL  = decodeLumaNormalized(yTex.sample(lin, uv + float2(-ts.x, 0.0)).r, u.formatFlags.y, u.formatFlags.z);
                        float yR  = decodeLumaNormalized(yTex.sample(lin, uv + float2( ts.x, 0.0)).r, u.formatFlags.y, u.formatFlags.z);
                        float yT  = decodeLumaNormalized(yTex.sample(lin, uv + float2(0.0, -ts.y)).r, u.formatFlags.y, u.formatFlags.z);
                        float yB  = decodeLumaNormalized(yTex.sample(lin, uv + float2(0.0,  ts.y)).r, u.formatFlags.y, u.formatFlags.z);
                        float yTL = decodeLumaNormalized(yTex.sample(lin, uv + float2(-2.0 * ts.x, -2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
                        float yTR = decodeLumaNormalized(yTex.sample(lin, uv + float2( 2.0 * ts.x, -2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
                        float yBL = decodeLumaNormalized(yTex.sample(lin, uv + float2(-2.0 * ts.x,  2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
                        float yBR = decodeLumaNormalized(yTex.sample(lin, uv + float2( 2.0 * ts.x,  2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
                        float ySharp = applyCASAndInkLuma(yC, yL, yR, yT, yB, yTL, yTR, yBL, yBR, u.splitParams.y, u.splitParams.z);
                        rgb = clamp(rgb + float3(ySharp - yC), 0.0, 1.0);
                    }
                    if (u.flags.z != 0) {
                        rgb = applyColorStyle(rgb, u.flags.z, localLinLum, hasLocalLuma);
                    }
                }

                float3 e = rgbToHLG(rgb, u, localLinLum, hasLocalLuma, useOriginal);
                float luma = dot(float3(0.2627, 0.6780, 0.0593), e);
                sumChroma += float2((e.b - luma) / 1.8814, (e.r - luma) / 1.4746);
                count += 1.0;

                lumaOut.write(float4(round(clamp(64.0 + 876.0 * luma, 64.0, 940.0)) * 64.0 / 65535.0), pos);
            }
        }
        float2 chroma = sumChroma / max(count, 1.0);
        chromaOut.write(float4(round(clamp(512.0 + 896.0 * chroma, 64.0, 960.0)) * 64.0 / 65535.0, 0.0, 1.0), gid);
    }

    /// Direct BGRA/RGBA -> 10-bit BT.2020 HLG P010 packer.
    kernel void pack_rgba_to_p010_hlg(
        texture2d<half, access::sample> enhancedTex [[texture(0)]],
        texture2d<half, access::sample> originalTex [[texture(1)]],
        texture2d<half, access::sample> localLumaTex [[texture(2)]],
        texture2d<float, access::write> lumaOut [[texture(3)]],
        texture2d<float, access::write> chromaOut [[texture(4)]],
        constant PackHLGUniforms &u [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        uint outW = lumaOut.get_width();
        uint outH = lumaOut.get_height();
        uint2 chromaSize = uint2(chromaOut.get_width(), chromaOut.get_height());
        if (gid.x >= chromaSize.x || gid.y >= chromaSize.y) return;

        constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 ts = u.texelSize.xy;
        bool hasLocalLuma = (u.curve.w > 0.5);
        float2 sumChroma = float2(0.0);
        float count = 0.0;

        for (uint dy = 0; dy < 2; dy++) {
            for (uint dx = 0; dx < 2; dx++) {
                uint2 pos = gid * 2 + uint2(dx, dy);
                if (pos.x >= outW || pos.y >= outH) continue;

                float2 uv = (float2(pos) + 0.5) / float2(outW, outH);
                bool useOriginal = isOriginalAtVideoUV(uv, u);
                float localLinLum = hasLocalLuma ? float(localLumaTex.sample(lin, uv).r) : 0.35;
                float3 rgb = float3(clamp((useOriginal ? originalTex.sample(lin, uv) : enhancedTex.sample(lin, uv)).rgb, half3(0.0h), half3(1.0h)));

                if (!useOriginal) {
                    if (u.flags.y != 0) {
                        float2 pix = float2(pos);
                        float n1 = interleavedGradientNoise(pix + float2(float(u.formatFlags.w & 63) * 1.7, 0.0));
                        float n2 = interleavedGradientNoise(pix + float2(0.0, float((u.formatFlags.w + 17) & 63) * 2.3));
                        float angle1 = 6.2831853 * n2;
                        float r1 = 16.0 * (0.35 + 0.65 * n1);
                        float2 d1 = float2(cos(angle1), sin(angle1)) * r1 * ts;
                        float2 d1p = float2(-d1.y, d1.x);

                        rgb = blendDebandRound(
                            rgb,
                            float3(clamp(enhancedTex.sample(lin, uv + d1).rgb, half3(0.0h), half3(1.0h))),
                            float3(clamp(enhancedTex.sample(lin, uv - d1).rgb, half3(0.0h), half3(1.0h))),
                            float3(clamp(enhancedTex.sample(lin, uv + d1p).rgb, half3(0.0h), half3(1.0h))),
                            float3(clamp(enhancedTex.sample(lin, uv - d1p).rgb, half3(0.0h), half3(1.0h))),
                            0.024
                        );

                        float angle2 = angle1 + 0.78539816;
                        float r2 = 6.0 * (0.40 + 0.60 * fract(n1 + n2));
                        float2 d2 = float2(cos(angle2), sin(angle2)) * r2 * ts;
                        float2 d2p = float2(-d2.y, d2.x);

                        rgb = blendDebandRound(
                            rgb,
                            float3(clamp(enhancedTex.sample(lin, uv + d2).rgb, half3(0.0h), half3(1.0h))),
                            float3(clamp(enhancedTex.sample(lin, uv - d2).rgb, half3(0.0h), half3(1.0h))),
                            float3(clamp(enhancedTex.sample(lin, uv + d2p).rgb, half3(0.0h), half3(1.0h))),
                            float3(clamp(enhancedTex.sample(lin, uv - d2p).rgb, half3(0.0h), half3(1.0h))),
                            0.016
                        );
                    }
                    if (u.flags.x != 0) {
                        float3 cL  = float3(clamp(enhancedTex.sample(lin, uv + float2(-ts.x, 0.0)).rgb, half3(0.0h), half3(1.0h)));
                        float3 cR  = float3(clamp(enhancedTex.sample(lin, uv + float2( ts.x, 0.0)).rgb, half3(0.0h), half3(1.0h)));
                        float3 cT  = float3(clamp(enhancedTex.sample(lin, uv + float2(0.0, -ts.y)).rgb, half3(0.0h), half3(1.0h)));
                        float3 cB  = float3(clamp(enhancedTex.sample(lin, uv + float2(0.0,  ts.y)).rgb, half3(0.0h), half3(1.0h)));
                        float3 cTL = float3(clamp(enhancedTex.sample(lin, uv + float2(-2.0 * ts.x, -2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h)));
                        float3 cTR = float3(clamp(enhancedTex.sample(lin, uv + float2( 2.0 * ts.x, -2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h)));
                        float3 cBL = float3(clamp(enhancedTex.sample(lin, uv + float2(-2.0 * ts.x,  2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h)));
                        float3 cBR = float3(clamp(enhancedTex.sample(lin, uv + float2( 2.0 * ts.x,  2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h)));
                        rgb = applyCASAndInk(rgb, cL, cR, cT, cB, cTL, cTR, cBL, cBR, u.splitParams.y, u.splitParams.z);
                    }
                    if (u.flags.z != 0) {
                        rgb = applyColorStyle(rgb, u.flags.z, localLinLum, hasLocalLuma);
                    }
                }

                float3 e = rgbToHLG(rgb, u, localLinLum, hasLocalLuma, useOriginal);
                float luma = dot(float3(0.2627, 0.6780, 0.0593), e);
                sumChroma += float2((e.b - luma) / 1.8814, (e.r - luma) / 1.4746);
                count += 1.0;

                lumaOut.write(float4(round(clamp(64.0 + 876.0 * luma, 64.0, 940.0)) * 64.0 / 65535.0), pos);
            }
        }
        float2 chroma = sumChroma / max(count, 1.0);
        chromaOut.write(float4(round(clamp(512.0 + 896.0 * chroma, 64.0, 960.0)) * 64.0 / 65535.0, 0.0, 1.0), gid);
    }

    /// ArtCNN 2× Luma + Luma-Guided Chroma AA -> 10-bit BT.2020 HLG P010 packer (YUV input).
    kernel void pack_artcnn_yuv_to_p010_hlg(
        texture2d<half, access::read> subpixelTex [[texture(0)]],
        texture2d<float, access::sample> yTex [[texture(1)]],
        texture2d<float, access::sample> cbcrTex [[texture(2)]],
        texture2d<half, access::sample> localLumaTex [[texture(3)]],
        texture2d<float, access::write> lumaOut [[texture(4)]],
        texture2d<float, access::write> chromaOut [[texture(5)]],
        constant PackHLGUniforms &u [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        uint outW = lumaOut.get_width();
        uint outH = lumaOut.get_height();
        uint2 chromaSize = uint2(chromaOut.get_width(), chromaOut.get_height());
        if (gid.x >= chromaSize.x || gid.y >= chromaSize.y) return;

        constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
        int2 srcSize = int2(subpixelTex.get_width(), subpixelTex.get_height());
        bool hasLocalLuma = (u.curve.w > 0.5);
        float2 sumChroma = float2(0.0);
        float count = 0.0;

        for (uint dy = 0; dy < 2; dy++) {
            for (uint dx = 0; dx < 2; dx++) {
                uint2 pos = gid * 2 + uint2(dx, dy);
                if (pos.x >= outW || pos.y >= outH) continue;

                float2 uv = (float2(pos) + 0.5) / float2(outW, outH);
                bool useOriginal = isOriginalAtVideoUV(uv, u);
                float localLinLum = hasLocalLuma ? float(localLumaTex.sample(lin, uv).r) : 0.35;
                float3 rgb = useOriginal
                    ? sampleYUVLinear(yTex, cbcrTex, lin, uv, u.formatFlags)
                    : sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, uv, srcSize, u.formatFlags, u.splitParams.y, u.splitParams.z);

                if (!useOriginal && u.flags.z != 0) {
                    rgb = applyColorStyle(rgb, u.flags.z, localLinLum, hasLocalLuma);
                }

                float3 e = rgbToHLG(rgb, u, localLinLum, hasLocalLuma, useOriginal);
                float luma = dot(float3(0.2627, 0.6780, 0.0593), e);
                sumChroma += float2((e.b - luma) / 1.8814, (e.r - luma) / 1.4746);
                count += 1.0;

                lumaOut.write(float4(round(clamp(64.0 + 876.0 * luma, 64.0, 940.0)) * 64.0 / 65535.0), pos);
            }
        }
        float2 chroma = sumChroma / max(count, 1.0);
        chromaOut.write(float4(round(clamp(512.0 + 896.0 * chroma, 64.0, 960.0)) * 64.0 / 65535.0, 0.0, 1.0), gid);
    }

    /// ArtCNN 2× Luma -> 10-bit BT.2020 HLG P010 packer (BGRA input).
    kernel void pack_artcnn_bgra_to_p010_hlg(
        texture2d<half, access::read> subpixelTex [[texture(0)]],
        texture2d<half, access::sample> bgraTex [[texture(1)]],
        texture2d<half, access::sample> localLumaTex [[texture(2)]],
        texture2d<float, access::write> lumaOut [[texture(3)]],
        texture2d<float, access::write> chromaOut [[texture(4)]],
        constant PackHLGUniforms &u [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        uint outW = lumaOut.get_width();
        uint outH = lumaOut.get_height();
        uint2 chromaSize = uint2(chromaOut.get_width(), chromaOut.get_height());
        if (gid.x >= chromaSize.x || gid.y >= chromaSize.y) return;

        constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
        int2 srcSize = int2(subpixelTex.get_width(), subpixelTex.get_height());
        bool hasLocalLuma = (u.curve.w > 0.5);
        float2 sumChroma = float2(0.0);
        float count = 0.0;

        for (uint dy = 0; dy < 2; dy++) {
            for (uint dx = 0; dx < 2; dx++) {
                uint2 pos = gid * 2 + uint2(dx, dy);
                if (pos.x >= outW || pos.y >= outH) continue;

                float2 uv = (float2(pos) + 0.5) / float2(outW, outH);
                bool useOriginal = isOriginalAtVideoUV(uv, u);
                float localLinLum = hasLocalLuma ? float(localLumaTex.sample(lin, uv).r) : 0.35;
                float3 rgb = useOriginal
                    ? float3(clamp(bgraTex.sample(lin, uv).rgb, half3(0.0h), half3(1.0h)))
                    : sampleArtCNNBGRA(subpixelTex, bgraTex, lin, uv, srcSize, u.splitParams.y, u.splitParams.z);

                if (!useOriginal && u.flags.z != 0) {
                    rgb = applyColorStyle(rgb, u.flags.z, localLinLum, hasLocalLuma);
                }

                float3 e = rgbToHLG(rgb, u, localLinLum, hasLocalLuma, useOriginal);
                float luma = dot(float3(0.2627, 0.6780, 0.0593), e);
                sumChroma += float2((e.b - luma) / 1.8814, (e.r - luma) / 1.4746);
                count += 1.0;

                lumaOut.write(float4(round(clamp(64.0 + 876.0 * luma, 64.0, 940.0)) * 64.0 / 65535.0), pos);
            }
        }
        float2 chroma = sumChroma / max(count, 1.0);
        chromaOut.write(float4(round(clamp(512.0 + 896.0 * chroma, 64.0, 960.0)) * 64.0 / 65535.0, 0.0, 1.0), gid);
    }
    """#
}
