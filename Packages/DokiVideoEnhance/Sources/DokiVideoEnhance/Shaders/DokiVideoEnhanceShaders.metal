#include <metal_stdlib>
using namespace metal;

// MARK: - Specialization Function Constants (Zero-Branch Dead-Code Elimination)

constant bool kEnableClarity         [[function_constant(0)]];
constant bool kEnableAntiRinging     [[function_constant(1)]];
constant int  kDebandLevel           [[function_constant(2)]]; // 0=off, 1=low, 2=medium, 3=high
constant int  kColorStyle            [[function_constant(3)]]; // 0=natural, 1=animePop, 2=nightEyeCare, 3=celFilm
constant int  kColorOutputMode       [[function_constant(4)]]; // 0=sRGB 8-bit, 1=EDR 16F LinP3, 2=10-bit P3 SDR
constant bool kHasLocalLuma          [[function_constant(5)]];
constant bool kHighQualityChroma     [[function_constant(6)]]; // false=4-tap bilateral, true=12-tap covariance guided
constant bool kHasSplit              [[function_constant(7)]];
constant bool kHasFineTune           [[function_constant(8)]];
constant int  kNativeHDRMode         [[function_constant(9)]]; // 0=SDR src, 1=HDR->SDR dynamic TM, 2=HDR->EDR/HDR pass

// MARK: - Uniform & Weight Structs (Strictly 16-Byte Aligned)

struct ArtCNNConv0Uniforms {
    int isFullRange;
    int is10BitP010;
    int hdrTransfer; // 0=SDR, 1=PQ, 2=HLG
    int _pad0;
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
    int hdrTransfer; // 0=SDR, 1=PQ, 2=HLG
    int isBT2020;
};

struct TemporalBlurUniforms {
    int hasPrevious;
    float temporalAlpha;
    float sceneCutThreshold;
    int _pad0;
};

/// Shared 64-byte frame statistics updated every frame by the 1/16 analysis pass.
struct FrameAnalysisStats {
    float avgLinearLuma;
    float peakLinearLuma;
    float prevAvgLinearLuma;
    uint  sceneChangeFlag;       // 1 when hard scene cut detected
    float topBarDarkRatio;       // 0..1 fraction of dark pixels in top 12%
    float bottomBarDarkRatio;    // 0..1 fraction of dark pixels in bottom 12%
    float leftBarDarkRatio;      // 0..1 fraction of dark pixels in left 12%
    float rightBarDarkRatio;     // 0..1 fraction of dark pixels in right 12%
    float smoothedCropY;         // vertical crop fraction (0..0.14)
    float smoothedCropX;         // horizontal crop fraction (0..0.14)
    float _pad0;
    float _pad1;
};

struct PresentFusedUniforms {
    float4 uvTransform;     // xy = scale, zw = offset mapping screen UV -> video UV
    float4 hdrCurve;        // x = knee, y = maxEDRBoost, z = colorOutputMode (0/1/2), w = sdrHDRPreview (0/1)
    float4 texelSize;       // xy = 1.0 / srcSize, zw = srcSize
    int4   flags;           // x = enableClarity, y = debandLevel (0..3), z = colorStyle (0..3), w = showOriginal (0/1)
    int4   formatFlags;     // x = colorMatrix (0=709,1=601,2=2020), y = isFullRange, z = is10BitP010, w = frameSeed
    float4 splitParams;     // x = splitPosition (<0 off), y = sharpenStrength, z = inkStrength, w = hdrTransfer (0=SDR,1=PQ,2=HLG)
    float4 fineTune0;       // x = brightness (-0.25..0.25), y = contrast (0.75..1.35), z = saturation (0.6..1.5), w = warmth (-0.25..0.25)
    float4 fineTune1;       // x = sharpnessScale (0..1.5), y = antiRingingStrength (0..1), z = cropScaleY, w = cropScaleX
};

struct PackHLGUniforms {
    float4 curve;           // x = knee, y = lift, z = referenceWhite (0.203), w = hasLocalLuma (0/1)
    float4 row0;
    float4 row1;
    float4 row2;
    float4 texelSize;       // xy = 1.0 / srcSize, zw = srcSize
    float4 uvTransform;     // screen UV -> video UV (aligns split line with screen space)
    int4   flags;           // x = enableClarity, y = debandLevel (0..3), z = colorStyle (0..3), w = showOriginal (0/1)
    int4   formatFlags;     // x = colorMatrix (0=709,1=601,2=2020), y = isFullRange, z = is10BitP010, w = frameSeed
    float4 splitParams;     // x = splitPosition, y = sharpenStrength, z = inkStrength, w = hdrTransfer (0=SDR,1=PQ,2=HLG)
    float4 fineTune0;       // brightness, contrast, saturation, warmth
    float4 fineTune1;       // sharpnessScale, antiRingingStrength, highQualityChroma (0/1), 0
};

// MARK: - ArtCNN F16 (4 slices = 16 ch) & F32 (8 slices = 32 ch) Weight Layouts

struct ArtCNNConv0WeightsF16 {
    half4 w[4][9];
    half4 bias[4];
};

struct ArtCNNWinogradWeightsF16 {
    half4x4 u[4][4][16];
    half4 bias[4];
};

struct ArtCNNLastWeightsF16 {
    half4x4 m[4][9];
    half4 bias;
};

struct ArtCNNConv0WeightsF32 {
    half4 w[8][9];
    half4 bias[8];
};

struct ArtCNNWinogradWeightsF32 {
    half4x4 u[8][8][16];
    half4 bias[8];
};

struct ArtCNNLastWeightsF32 {
    half4x4 m[8][9];
    half4 bias;
};

// MARK: - Color Science, Transfer Functions (BT.1886 / PQ / HLG / Oklab) & Quasirandom Noise

inline float luma709(float3 c) {
    return dot(c, float3(0.2126, 0.7152, 0.0722));
}

inline float luma2020(float3 c) {
    return dot(c, float3(0.2627, 0.6780, 0.0593));
}

inline float lumaP3(float3 c) {
    return dot(c, float3(0.228975, 0.691739, 0.079287));
}

/// R2 low-discrepancy quasirandom noise (blue-noise-like spectral distribution, temporally rotated).
inline float r2BlueNoise(float2 p, int frameSeed) {
    float2 q = p + float2(float(frameSeed & 63) * 1.6180339, float((frameSeed * 7) & 63) * 1.3247179);
    return fract(dot(q, float2(0.7548776662, 0.5698402910)));
}

inline float interleavedGradientNoise(float2 p) {
    return fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715))));
}

/// Exact sRGB / BT.1886 display EOTF (piecewise-smooth near black to avoid shadow quantization).
inline float3 srgbToLinear(float3 srgb) {
    float3 c = clamp(srgb, 0.0, 1.0);
    float3 lo = c / 12.92;
    float3 hi = pow((c + 0.055) / 1.055, float3(2.4));
    return select(hi, lo, c <= 0.04045);
}

inline float3 linearToSRGB(float3 lin) {
    float3 c = max(lin, 0.0);
    float3 lo = c * 12.92;
    float3 hi = 1.055 * pow(c, float3(1.0 / 2.4)) - 0.055;
    return clamp(select(hi, lo, c <= 0.0031308), 0.0, 1.0);
}

/// SMPTE ST.2084 (PQ) EOTF -> linear display light normalized so 1.0 == 10000 nits (or /203 for SDR ref white).
inline float3 pqToLinearNits(float3 pq) {
    float3 p = clamp(pq, 0.0, 1.0);
    const float m1 = 0.1593017578125;
    const float m2 = 78.84375;
    const float c1 = 0.8359375;
    const float c2 = 18.8515625;
    const float c3 = 18.6875;
    float3 pm = pow(p, float3(1.0 / m2));
    float3 num = max(pm - c1, 0.0);
    float3 den = max(c2 - c3 * pm, 1e-6);
    return pow(num / den, float3(1.0 / m1)) * 10000.0;
}

inline float3 linearNitsToPQ(float3 nits) {
    float3 y = clamp(nits / 10000.0, 0.0, 1.0);
    const float m1 = 0.1593017578125;
    const float m2 = 78.84375;
    const float c1 = 0.8359375;
    const float c2 = 18.8515625;
    const float c3 = 18.6875;
    float3 ym = pow(y, float3(m1));
    return pow((c1 + c2 * ym) / (1.0 + c3 * ym), float3(m2));
}

/// ITU-R BT.2100 HLG inverse OETF -> scene light [0, 1] -> display light nits (1000-nit reference).
inline float hlgInvOETFChannel(float e) {
    if (e <= 0.5) {
        return (e * e) / 3.0;
    }
    return (exp((e - 0.55991073) / 0.17883277) + 0.28466892) / 12.0;
}

inline float3 hlgToLinearNits(float3 hlg) {
    float3 e = clamp(hlg, 0.0, 1.0);
    float3 scene = float3(hlgInvOETFChannel(e.r), hlgInvOETFChannel(e.g), hlgInvOETFChannel(e.b));
    float ys = max(luma2020(scene), 1e-6);
    // HLG OOTF with system gamma 1.2 for 1000-nit display.
    return scene * pow(ys, 0.2) * 1000.0;
}

inline float hlgOETF(float e) {
    if (e <= 1.0 / 12.0) {
        return sqrt(3.0 * max(0.0, e));
    }
    return 0.17883277 * log(max(12.0 * e - 0.28466892, 1e-6)) + 0.55991073;
}

/// Exact linear color primary conversion matrices.
inline float3 rec709ToDisplayP3Linear(float3 lin709) {
    return max(float3(
        0.822462 * lin709.r + 0.177538 * lin709.g,
        0.033194 * lin709.r + 0.966806 * lin709.g,
        0.017083 * lin709.r + 0.072397 * lin709.g + 0.910520 * lin709.b
    ), 0.0);
}

inline float3 rec2020ToDisplayP3Linear(float3 lin2020) {
    return max(float3(
         1.343578 * lin2020.r - 0.282180 * lin2020.g - 0.061399 * lin2020.b,
        -0.065297 * lin2020.r + 1.075788 * lin2020.g - 0.010490 * lin2020.b,
         0.002822 * lin2020.r - 0.019598 * lin2020.g + 1.016777 * lin2020.b
    ), 0.0);
}

inline float3 rec2020ToRec709Linear(float3 lin2020) {
    return max(float3(
         1.660491 * lin2020.r - 0.587641 * lin2020.g - 0.072850 * lin2020.b,
        -0.124550 * lin2020.r + 1.132900 * lin2020.g - 0.008349 * lin2020.b,
        -0.018151 * lin2020.r - 0.100579 * lin2020.g + 1.118730 * lin2020.b
    ), 0.0);
}

/// Perceptual hue-preserving chroma lift/compression in Oklab-derived opponent space
/// so bright highlights never shift hue (fire stays fiery orange-red, neon stays vivid).
inline float3 preservePerceptualChroma(float3 linRGB, float targetLum, float chromaScale) {
    float curLum = max(lumaP3(linRGB), 1e-5);
    float3 ratioScaled = linRGB * (targetLum / curLum);
    float3 chroma = ratioScaled - float3(targetLum);
    return max(float3(targetLum) + chroma * chromaScale, 0.0);
}

// MARK: - YUV Decoding (8-bit NV12 / 10-bit P010, BT.601 / BT.709 / BT.2020)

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

inline float3 ycbcrToRGB(float y, float2 cbcr, int colorMatrix) {
    float3 rgb;
    if (colorMatrix == 1) {
        // BT.601
        rgb.r = y + 1.402 * cbcr.y;
        rgb.g = y - 0.344136 * cbcr.x - 0.714136 * cbcr.y;
        rgb.b = y + 1.772 * cbcr.x;
    } else if (colorMatrix == 2) {
        // BT.2020 NCL
        rgb.r = y + 1.4746 * cbcr.y;
        rgb.g = y - 0.164553 * cbcr.x - 0.571353 * cbcr.y;
        rgb.b = y + 1.8814 * cbcr.x;
    } else {
        // BT.709
        rgb.r = y + 1.5748 * cbcr.y;
        rgb.g = y - 0.187324 * cbcr.x - 0.468124 * cbcr.y;
        rgb.b = y + 1.8556 * cbcr.x;
    }
    return clamp(rgb, 0.0, 1.0);
}

inline float3 decodeYUVSample(float yRaw, float2 cbcrRaw, int colorMatrix, int isFullRange, int is10BitP010) {
    float y = decodeLumaNormalized(yRaw, isFullRange, is10BitP010);
    float2 cbcr = decodeChromaNormalized(cbcrRaw, isFullRange, is10BitP010);
    return ycbcrToRGB(y, cbcr, colorMatrix);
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

// MARK: - 4:2:0 Chroma Reconstruction (4-Tap Bilateral & 12-Tap Covariance-Guided Clean-Room)

inline float2 sampleChromaBilateral4Tap(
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

/// Clean-room 5-tap cross local luma-chroma covariance (guided filter / Kriging-style) upsampler:
/// fits local linear relation C(y) = meanC + cov(Y,C)/(var(Y)+eps) * (highResY - meanY)
/// weighted by spatial & range similarity, clamped strictly to neighborhood min/max
/// so bright red/pink/blue anime lines & subtitles never bleed or overshoot (<0.5 ms at 1080p!).
inline float2 sampleChromaCovarianceGuided(
    texture2d<float, access::sample> yTex,
    texture2d<float, access::sample> cbcrTex,
    sampler lin,
    float2 uv,
    float highResY,
    int4 formatFlags
) {
    float2 cSize = float2(cbcrTex.get_width(), cbcrTex.get_height());
    float2 invCSize = 1.0 / max(cSize, float2(1.0));
    float2 cCenter = floor(uv * cSize) + 0.5;
    float2 offsets[5] = {
        float2( 0.0,  0.0),
        float2(-1.0,  0.0),
        float2( 1.0,  0.0),
        float2( 0.0, -1.0),
        float2( 0.0,  1.0)
    };

    float sumW = 0.0;
    float sumY = 0.0;
    float sumYY = 0.0;
    float2 sumC = float2(0.0);
    float2 sumYC = float2(0.0);
    float2 minC = float2(1.0);
    float2 maxC = float2(-1.0);

    for (int i = 0; i < 5; ++i) {
        float2 sCoord = cCenter + offsets[i];
        float2 sUV = sCoord * invCSize;
        float2 dist = sCoord - uv * cSize;
        float spatialW = 1.0 / (1.0 + 1.25 * dot(dist, dist));

        float yS = decodeLumaNormalized(yTex.sample(lin, sUV).r, formatFlags.y, formatFlags.z);
        float2 cS = decodeChromaNormalized(cbcrTex.sample(lin, sUV).rg, formatFlags.y, formatFlags.z);

        float dyRange = highResY - yS;
        float rangeW = 1.0 / (1.0 + 48.0 * dyRange * dyRange);
        float w = spatialW * rangeW;

        sumW += w;
        sumY += w * yS;
        sumYY += w * yS * yS;
        sumC += w * cS;
        sumYC += w * yS * cS;
        minC = min(minC, cS);
        maxC = max(maxC, cS);
    }

    if (sumW < 1e-5) {
        return decodeChromaNormalized(cbcrTex.sample(lin, uv).rg, formatFlags.y, formatFlags.z);
    }
    float invW = 1.0 / sumW;
    float meanY = sumY * invW;
    float2 meanC = sumC * invW;
    float varY = max(0.0, sumYY * invW - meanY * meanY);
    float2 covYC = sumYC * invW - meanY * meanC;
    float2 slope = covYC / (varY + 0.0025);
    float2 pred = meanC + slope * clamp(highResY - meanY, -0.35, 0.35);
    return clamp(pred, minC, maxC);
}

inline float2 sampleChromaAdaptive(
    texture2d<float, access::sample> yTex,
    texture2d<float, access::sample> cbcrTex,
    sampler lin,
    float2 uv,
    float highResY,
    int4 formatFlags,
    bool highQuality
) {
    if (highQuality) {
        return sampleChromaCovarianceGuided(yTex, cbcrTex, lin, uv, highResY, formatFlags);
    }
    return sampleChromaBilateral4Tap(yTex, cbcrTex, lin, uv, highResY, formatFlags);
}

// MARK: - ArtCNN 2× Virtual Sub-Pixel Sampling & Anti-Ringing CAS + Ink Refinement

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

/// Anti-Ringing (De-halo) + FidelityFX CAS + Multi-Scale Dark-Ink Refinement in Luma domain.
inline float applyCASAndInkLuma(
    float center,
    float cL, float cR, float cT, float cB,
    float cTL, float cTR, float cBL, float cBR,
    float sharpenStrength,
    float inkStrength,
    float antiRingingStrength
) {
    float mn4 = min(min(cL, cR), min(cT, cB));
    float mx4 = max(max(cL, cR), max(cT, cB));
    float mn = min(center, mn4);
    float mx = max(center, mx4);

    // 1. Edge-gated De-halo / Anti-Ringing suppression: targets white halo ringing directly adjacent
    //    to high-contrast dark anime ink edges without smearing faithful texture or fine grain.
    float yBase = center;
    float edgeContrast = max(abs(cL - cR), abs(cT - cB));
    if (antiRingingStrength > 0.01 && edgeContrast > 0.12) {
        float diagMin = min(min(cTL, cTR), min(cBL, cBR));
        float diagMax = max(max(cTL, cTR), max(cBL, cBR));
        float localMin = min(mn4, diagMin);
        float localMax = max(mx4, diagMax);
        float nearInk = smoothstep(0.28, 0.08, localMin);
        float whiteRing = max(0.0, center - (0.25 * (cL + cR + cT + cB) + 0.025)) * nearInk;
        float haloOut = max(0.0, center - localMax) + max(0.0, localMin - center);
        float clamped = clamp(center, localMin, localMax);
        float pull = clamp((haloOut * 2.2 + whiteRing * 0.55) * smoothstep(0.12, 0.32, edgeContrast), 0.0, 0.55) * antiRingingStrength;
        yBase = mix(center, clamped, pull);
    }

    if (sharpenStrength <= 0.001 && inkStrength <= 0.001) {
        return clamp(yBase, 0.0, 1.0);
    }

    // 2. Contrast-Adaptive Sharpening (CAS) with strict overshoot guard.
    float invMx = 1.0 / max(mx, 1e-4);
    float amp = sqrt(clamp(min(mn, 1.0 - mx) * invMx, 0.0, 1.0));
    float peak = -1.0 / mix(8.0, 4.4, clamp(sharpenStrength, 0.0, 1.25));
    float w = amp * peak;
    float casY = (yBase + (cL + cR + cT + cB) * w) / (1.0 + 4.0 * w);

    float detail = yBase - 0.25 * (cL + cR + cT + cB);
    float detailGain = smoothstep(0.018, 0.22, edgeContrast) * (0.45 * sharpenStrength);
    float y = mix(casY, yBase + clamp(detail * detailGain, -0.075, 0.075), 0.52);

    // Anti-ringing clamp margin tightens when antiRingingStrength > 0.
    float overshoot = mix(0.055, 0.020, clamp(antiRingingStrength, 0.0, 1.0));
    y = clamp(y, max(mn - overshoot, 0.0), min(mx + overshoot, 1.0));

    // 3. Multi-scale anime dark-ink line tightening (avoids thickening fine modern lines).
    float wideLum = 0.125 * (cL + cR + cT + cB + cTL + cTR + cBL + cBR);
    float valley = max(0.0, wideLum - y);
    if (valley > 0.014 && y < 0.68 && inkStrength > 0.0) {
        float darkBoost = clamp(valley * inkStrength, 0.0, 0.26);
        y *= (1.0 - darkBoost);
    }
    return clamp(y, 0.0, 1.0);
}

/// Fast hue-preserving luma delta using gamma-2 proportional scaling (zero `pow()` calls -> single-cycle ALU!).
inline float3 applyLumaDeltaLinearSafe(float3 rgb, float yOld, float yNew) {
    float delta = yNew - yOld;
    if (abs(delta) < 1e-4) return rgb;
    float ratio = clamp(yNew / max(yOld, 0.04), 0.55, 1.65);
    float3 ratioRGB = clamp(rgb * ratio, 0.0, 1.0);
    float3 addRGB = clamp(rgb + float3(delta), 0.0, 1.0);
    float w = smoothstep(0.05, 0.20, yOld);
    return mix(addRGB, ratioRGB, w * 0.72);
}

inline float sampleArtCNNLuma2xFinished(
    texture2d<half, access::read> subTex,
    float2 uv,
    int2 srcSize,
    float sharpenStrength,
    float inkStrength,
    float antiRingingStrength
) {
    float yC = sampleArtCNNLuma2x(subTex, uv, srcSize);
    if (sharpenStrength <= 0.001 && inkStrength <= 0.001 && antiRingingStrength <= 0.01) {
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
    return applyCASAndInkLuma(yC, yL, yR, yT, yB, yTL, yTR, yBL, yBR, sharpenStrength, inkStrength, antiRingingStrength);
}

inline float3 sampleArtCNNYUV(
    texture2d<half, access::read> subTex,
    texture2d<float, access::sample> yTex,
    texture2d<float, access::sample> cbcrTex,
    sampler lin,
    float2 uv,
    int2 srcSize,
    int4 formatFlags,
    float sharpenStrength,
    float inkStrength,
    float antiRingingStrength,
    bool highQualityChroma
) {
    float yHi = sampleArtCNNLuma2xFinished(subTex, uv, srcSize, sharpenStrength, inkStrength, antiRingingStrength);
    float2 cbcr = sampleChromaAdaptive(yTex, cbcrTex, lin, uv, yHi, formatFlags, highQualityChroma);
    return ycbcrToRGB(yHi, cbcr, formatFlags.x);
}

inline float3 sampleArtCNNBGRA(
    texture2d<half, access::read> subTex,
    texture2d<half, access::sample> bgraTex,
    sampler lin,
    float2 uv,
    int2 srcSize,
    float sharpenStrength,
    float inkStrength,
    float antiRingingStrength
) {
    float3 baseRGB = float3(clamp(bgraTex.sample(lin, uv).rgb, half3(0.0h), half3(1.0h)));
    float yBase = luma709(baseRGB);
    float yHi = sampleArtCNNLuma2xFinished(subTex, uv, srcSize, sharpenStrength, inkStrength, antiRingingStrength);
    return applyLumaDeltaLinearSafe(baseRGB, yBase, yHi);
}

// MARK: - 3-Level Gradient-Aware Deband + Temporal Blue-Noise Dither

inline float3 blendDebandRound(float3 rgb, float3 s1, float3 s2, float3 s3, float3 s4, float threshold) {
    float3 avg = 0.25 * (s1 + s2 + s3 + s4);
    float3 diff = abs(avg - rgb);
    float3 maxDelta = max(max(abs(s1 - rgb), abs(s2 - rgb)), max(abs(s3 - rgb), abs(s4 - rgb)));
    float3 gradGuard = max(abs(s1 - s2), abs(s3 - s4));
    float3 wBlend = step(diff, float3(threshold))
        * step(maxDelta, float3(threshold * 2.15))
        * step(gradGuard, float3(threshold * 2.40));
    return mix(rgb, avg, wBlend);
}

inline float3 applyDebandYUV(
    float3 rgb,
    texture2d<float, access::sample> yTex,
    texture2d<float, access::sample> cbcrTex,
    sampler lin,
    float2 uv,
    float2 ts,
    float2 srcSize,
    int4 formatFlags,
    int level
) {
    float2 pix = uv * srcSize;
    float n1 = r2BlueNoise(pix, formatFlags.w);
    float n2 = interleavedGradientNoise(pix + float2(0.0, float((formatFlags.w + 17) & 63) * 2.3));
    float angle1 = 6.2831853 * n2;

    float thScale = (level == 1) ? 0.72 : ((level >= 3) ? 1.38 : 1.0);
    float rScale  = (level == 1) ? 0.75 : ((level >= 3) ? 1.30 : 1.0);

    // Round 1: wide gradient band smoothing
    float r1 = 16.0 * rScale * (0.35 + 0.65 * n1);
    float2 d1 = float2(cos(angle1), sin(angle1)) * r1 * ts;
    float2 d1p = float2(-d1.y, d1.x);
    rgb = blendDebandRound(
        rgb,
        sampleYUVLinear(yTex, cbcrTex, lin, uv + d1, formatFlags),
        sampleYUVLinear(yTex, cbcrTex, lin, uv - d1, formatFlags),
        sampleYUVLinear(yTex, cbcrTex, lin, uv + d1p, formatFlags),
        sampleYUVLinear(yTex, cbcrTex, lin, uv - d1p, formatFlags),
        0.024 * thScale
    );

    if (level >= 2) {
        // Round 2: medium rotated cross
        float angle2 = angle1 + 0.78539816;
        float r2 = 6.5 * rScale * (0.40 + 0.60 * fract(n1 + n2));
        float2 d2 = float2(cos(angle2), sin(angle2)) * r2 * ts;
        float2 d2p = float2(-d2.y, d2.x);
        rgb = blendDebandRound(
            rgb,
            sampleYUVLinear(yTex, cbcrTex, lin, uv + d2, formatFlags),
            sampleYUVLinear(yTex, cbcrTex, lin, uv - d2, formatFlags),
            sampleYUVLinear(yTex, cbcrTex, lin, uv + d2p, formatFlags),
            sampleYUVLinear(yTex, cbcrTex, lin, uv - d2p, formatFlags),
            0.016 * thScale
        );
    }

    if (level >= 3) {
        // Round 3: ultra-wide dark-sky contour sweep
        float angle3 = angle1 + 1.1780972;
        float r3 = 26.0 * (0.45 + 0.55 * fract(n1 * 1.7 + n2));
        float2 d3 = float2(cos(angle3), sin(angle3)) * r3 * ts;
        float2 d3p = float2(-d3.y, d3.x);
        rgb = blendDebandRound(
            rgb,
            sampleYUVLinear(yTex, cbcrTex, lin, uv + d3, formatFlags),
            sampleYUVLinear(yTex, cbcrTex, lin, uv - d3, formatFlags),
            sampleYUVLinear(yTex, cbcrTex, lin, uv + d3p, formatFlags),
            sampleYUVLinear(yTex, cbcrTex, lin, uv - d3p, formatFlags),
            0.030
        );
    }

    // Temporal blue-noise triangular dither (subtle, eliminates 8-bit/10-bit step contours).
    float triDither = (n1 + n2 - 1.0) * ((level >= 3 ? 1.1 : 0.75) / 255.0);
    return clamp(rgb + triDither, 0.0, 1.0);
}

inline float3 applyDebandRGBA(
    float3 rgb,
    texture2d<half, access::sample> tex,
    sampler lin,
    float2 uv,
    float2 ts,
    float2 srcSize,
    int frameSeed,
    int level
) {
    float2 pix = uv * srcSize;
    float n1 = r2BlueNoise(pix, frameSeed);
    float n2 = interleavedGradientNoise(pix + float2(0.0, float((frameSeed + 17) & 63) * 2.3));
    float angle1 = 6.2831853 * n2;
    float thScale = (level == 1) ? 0.72 : ((level >= 3) ? 1.38 : 1.0);
    float rScale  = (level == 1) ? 0.75 : ((level >= 3) ? 1.30 : 1.0);

    float r1 = 16.0 * rScale * (0.35 + 0.65 * n1);
    float2 d1 = float2(cos(angle1), sin(angle1)) * r1 * ts;
    float2 d1p = float2(-d1.y, d1.x);
    rgb = blendDebandRound(
        rgb,
        float3(clamp(tex.sample(lin, uv + d1).rgb, half3(0.0h), half3(1.0h))),
        float3(clamp(tex.sample(lin, uv - d1).rgb, half3(0.0h), half3(1.0h))),
        float3(clamp(tex.sample(lin, uv + d1p).rgb, half3(0.0h), half3(1.0h))),
        float3(clamp(tex.sample(lin, uv - d1p).rgb, half3(0.0h), half3(1.0h))),
        0.024 * thScale
    );

    if (level >= 2) {
        float angle2 = angle1 + 0.78539816;
        float r2 = 6.5 * rScale * (0.40 + 0.60 * fract(n1 + n2));
        float2 d2 = float2(cos(angle2), sin(angle2)) * r2 * ts;
        float2 d2p = float2(-d2.y, d2.x);
        rgb = blendDebandRound(
            rgb,
            float3(clamp(tex.sample(lin, uv + d2).rgb, half3(0.0h), half3(1.0h))),
            float3(clamp(tex.sample(lin, uv - d2).rgb, half3(0.0h), half3(1.0h))),
            float3(clamp(tex.sample(lin, uv + d2p).rgb, half3(0.0h), half3(1.0h))),
            float3(clamp(tex.sample(lin, uv - d2p).rgb, half3(0.0h), half3(1.0h))),
            0.016 * thScale
        );
    }

    if (level >= 3) {
        float angle3 = angle1 + 1.1780972;
        float r3 = 26.0 * (0.45 + 0.55 * fract(n1 * 1.7 + n2));
        float2 d3 = float2(cos(angle3), sin(angle3)) * r3 * ts;
        float2 d3p = float2(-d3.y, d3.x);
        rgb = blendDebandRound(
            rgb,
            float3(clamp(tex.sample(lin, uv + d3).rgb, half3(0.0h), half3(1.0h))),
            float3(clamp(tex.sample(lin, uv - d3).rgb, half3(0.0h), half3(1.0h))),
            float3(clamp(tex.sample(lin, uv + d3p).rgb, half3(0.0h), half3(1.0h))),
            float3(clamp(tex.sample(lin, uv - d3p).rgb, half3(0.0h), half3(1.0h))),
            0.030
        );
    }

    float triDither = (n1 + n2 - 1.0) * ((level >= 3 ? 1.1 : 0.75) / 255.0);
    return clamp(rgb + triDither, 0.0, 1.0);
}

// MARK: - Color Styles, Fine-Tune & HDR Tone Mapping (BT.2446A ITM + BT.2390 Dynamic TM)

inline float3 applyLocalShadowLift(float3 srgb, float localLinLum) {
    float darkScene = 1.0 - smoothstep(0.03, 0.18, localLinLum);
    if (darkScene <= 0.001) return srgb;
    float lum = luma709(srgb);
    float shadowBand = smoothstep(0.025, 0.08, lum) * (1.0 - smoothstep(0.18, 0.38, lum));
    float lift = 1.0 + 0.22 * darkScene * shadowBand;
    return clamp(srgb * lift, 0.0, 1.0);
}

inline float3 applyColorStyle(
    float3 rgb,
    int colorStyle,
    float localLinLum,
    bool hasLocalLuma,
    float2 screenPix,
    int frameSeed
) {
    if (colorStyle == 1) {
        // 影院通透 (Anime Pop v3): linear-light micro-contrast + shadow anti-crush + skin-safe cel vibrance.
        if (hasLocalLuma) {
            rgb = applyLocalShadowLift(rgb, localLinLum);
            float lum0 = luma709(rgb);
            float localSrgbLum = pow(clamp(localLinLum, 0.0, 1.0), 1.0 / 2.2);
            float microDelta = clamp((lum0 - localSrgbLum) * 0.13, -0.045, 0.058);
            float midWeight = smoothstep(0.04, 0.20, lum0) * (1.0 - smoothstep(0.84, 0.98, lum0));
            rgb = applyLumaDeltaLinearSafe(rgb, lum0, clamp(lum0 + microDelta * midWeight, 0.0, 1.0));
        }
        float lum = luma709(rgb);
        float chromaSpan = max(rgb.r, max(rgb.g, rgb.b)) - min(rgb.r, min(rgb.g, rgb.b));
        float satBoost = mix(1.18, 1.04, smoothstep(0.35, 0.85, chromaSpan));
        rgb = mix(float3(lum), rgb, satBoost);
        rgb = clamp(rgb * (0.968 + 0.068 * smoothstep(0.05, 0.90, lum)), 0.0, 1.0);
    } else if (colorStyle == 2) {
        // 深夜护眼 (Night Eye-Care): tame harsh white flashes & apply warm tint.
        float lum = luma709(rgb);
        float softPeak = lum > 0.72 ? (0.72 + (lum - 0.72) * 0.48) / max(lum, 1e-4) : 1.0;
        rgb *= softPeak;
        rgb *= float3(1.0, 0.955, 0.875);
        rgb = clamp(rgb, 0.0, 1.0);
    } else if (colorStyle == 3) {
        // 赛璐璐胶片 (Cel Film): subtle cinema highlight roll-off, rich mid-shadows & micro blue-noise grain.
        float3 lin = srgbToLinear(rgb);
        float lum = luma709(lin);
        // Gentle film S-curve (deeper blacks, creamy highlight shoulder)
        float filmLum = lum / (0.86 + 0.18 * lum);
        float3 graded = (lum > 1e-5) ? (lin * (filmLum / lum)) : lin;
        graded *= float3(1.015, 1.002, 0.982);
        rgb = linearToSRGB(graded);
        // Ultra-fine film grain concentrated in midtones to mask compressed flat gradients
        float g1 = r2BlueNoise(screenPix * 0.5, frameSeed);
        float g2 = r2BlueNoise(screenPix * 0.5 + float2(13.7, 29.3), frameSeed + 11);
        float grain = (g1 + g2 - 1.0) * 0.011 * smoothstep(0.03, 0.18, luma709(rgb)) * (1.0 - smoothstep(0.82, 0.98, luma709(rgb)));
        rgb = clamp(rgb + grain, 0.0, 1.0);
    }
    return rgb;
}

inline float3 applyFineTune(float3 rgb, float4 ft0) {
    // ft0: x = brightness, y = contrast, z = saturation, w = warmth
    rgb = clamp(rgb + ft0.x, 0.0, 1.0);
    rgb = clamp((rgb - 0.5) * ft0.y + 0.5, 0.0, 1.0);
    float lum = luma709(rgb);
    rgb = clamp(mix(float3(lum), rgb, ft0.z), 0.0, 1.0);
    if (abs(ft0.w) > 0.001) {
        float w = ft0.w;
        rgb *= float3(1.0 + max(0.0, w) * 0.18, 1.0 - abs(w) * 0.04, 1.0 - max(0.0, w) * 0.22 + max(0.0, -w) * 0.20);
        rgb = clamp(rgb, 0.0, 1.0);
    }
    return rgb;
}

/// ITU-R BT.2390 Hermite Spline HDR -> SDR dynamic tone mapping (for watching native PQ/HLG on SDR screens).
inline float bt2390Spline(float e, float maxSrcNits, float targetNits) {
    float maxE = log2(max(maxSrcNits, targetNits + 10.0) / 100.0 + 1.0);
    float tgtE = log2(targetNits / 100.0 + 1.0);
    float eNorm = log2(max(e, 0.0) / 100.0 + 1.0) / max(maxE, 1e-4);
    float maxLum = tgtE / max(maxE, 1e-4);
    float ks = max(0.0, 1.5 * maxLum - 0.5);
    float outNorm;
    if (eNorm < ks) {
        outNorm = eNorm;
    } else {
        float t = clamp((eNorm - ks) / max(1.0 - ks, 1e-4), 0.0, 1.0);
        float t2 = t * t;
        float t3 = t2 * t;
        float h00 =  2.0 * t3 - 3.0 * t2 + 1.0;
        float h10 =        t3 - 2.0 * t2 + t;
        float h01 = -2.0 * t3 + 3.0 * t2;
        outNorm = h00 * ks + h10 * (1.0 - ks) + h01 * maxLum;
    }
    float outNits = (exp2(outNorm * maxE) - 1.0) * 100.0;
    return clamp(outNits / max(targetNits, 1.0), 0.0, 1.0);
}

inline float3 toneMapNativeHDRToSDR(float3 encodedRGB, int hdrTransfer, float detectedPeakNits) {
    float3 nits2020 = (hdrTransfer == 1) ? pqToLinearNits(encodedRGB) : hlgToLinearNits(encodedRGB);
    float srcPeak = clamp(detectedPeakNits, 400.0, 4000.0);
    float lum = max(luma2020(nits2020), 1e-5);
    float mappedLum = bt2390Spline(lum, srcPeak, 203.0);
    // Gentle highlight desaturation roll-off prevents ugly clipped primaries on SDR LCDs.
    float rollOff = smoothstep(0.65, 1.0, mappedLum);
    float3 lin2020 = nits2020 * (mappedLum / lum);
    float3 lin709 = rec2020ToRec709Linear(lin2020);
    float y709 = luma709(lin709);
    lin709 = mix(lin709, float3(y709), 0.14 * rollOff);
    return linearToSRGB(clamp(lin709, 0.0, 1.0));
}

/// Converts native HDR (PQ or HLG) directly to Extended Linear Display P3 for EDR screens (1.0 = 203 nits).
inline float3 nativeHDRToEDRDisplayP3(float3 encodedRGB, int hdrTransfer, float edrHeadroom) {
    float3 nits2020 = (hdrTransfer == 1) ? pqToLinearNits(encodedRGB) : hlgToLinearNits(encodedRGB);
    float3 p3 = rec2020ToDisplayP3Linear(nits2020 / 203.0);
    float peakHeadroom = max(edrHeadroom, 1.0);
    float lum = lumaP3(p3);
    if (lum > peakHeadroom) {
        // Soft Hermite knee into available live EDR headroom so XDR/OLED never hard-clips.
        float knee = peakHeadroom * 0.82;
        float excess = (lum - knee) / max(peakHeadroom - knee, 0.05);
        float softLum = knee + (peakHeadroom - knee) * (excess / (1.0 + excess));
        p3 = preservePerceptualChroma(p3, softLum, 0.94);
    }
    return max(p3, 0.0);
}

/// BT.2446A-inspired + Hermite Spline Inverse Tone Mapping (SDR -> Extended Linear Display P3 EDR)
/// with temporal-stabilized 1/16 local luminance awareness and perceptual chroma preservation.
inline float3 applyEDROutput(
    float3 srgb,
    float4 hdrCurve,
    float localLinLum,
    bool hasLocalLuma,
    bool useOriginal
) {
    float3 lin709 = srgbToLinear(srgb);
    float3 p3 = rec709ToDisplayP3Linear(lin709);
    if (!useOriginal) {
        float lum = lumaP3(p3);
        float knee = clamp(hdrCurve.x, 0.25, 0.85);
        float maxBoost = max(1.0, hdrCurve.y);
        float excess = max(0.0, (lum - knee) / max(1.0 - knee, 1e-4));
        // Smooth C2 Hermite highlight shoulder (cleaner roll-off than raw quadratic).
        float curve = excess * excess * (2.0 - excess);

        float localFactor = 1.0;
        if (hasLocalLuma) {
            float fullWhiteAtten = mix(1.0, 0.30, smoothstep(0.52, 0.90, localLinLum));
            float salience = clamp((lum - localLinLum * 0.78) / max(1.0 - localLinLum * 0.78, 0.18), 0.0, 1.0);
            localFactor = clamp(fullWhiteAtten * mix(0.65, 1.22, salience), 0.26, 1.0);
        }

        float effectiveCurve = curve * localFactor;
        float gain = 1.0 + (maxBoost - 1.0) * effectiveCurve;
        if (effectiveCurve > 0.001 && lum > 1e-4) {
            // Perceptual chroma preservation: gentle vibrance expansion in HDR speculars without washing out.
            float chromaScale = 1.0 + 0.15 * effectiveCurve;
            p3 = preservePerceptualChroma(p3, lum * gain, chromaScale);
        } else {
            p3 *= gain;
        }
    }
    return max(p3, 0.0);
}

inline float3 applySDRHDRPreview(float3 srgb, float4 hdrCurve, float localLinLum, bool hasLocalLuma) {
    float lum = luma709(srgb);
    float knee = clamp(hdrCurve.x, 0.25, 0.85);
    float excess = max(0.0, (lum - knee) / max(1.0 - knee, 1e-4));
    float atten = hasLocalLuma ? mix(1.0, 0.38, smoothstep(0.52, 0.90, localLinLum)) : 1.0;
    float boost = 1.0 + 0.14 * excess * excess * atten;
    return clamp(srgb * boost, 0.0, 1.0);
}

inline float3 srgbToDisplayP3Gamma(float3 srgb) {
    float3 linP3 = rec709ToDisplayP3Linear(srgbToLinear(srgb));
    return linearToSRGB(clamp(linP3, 0.0, 1.0));
}

inline float4 finalizePresentOutput(
    float3 rgb,
    float4 hdrCurve,
    float localLinLum,
    bool hasLocalLuma,
    bool useOriginal,
    int colorOutputMode
) {
    if (!useOriginal && hasLocalLuma && colorOutputMode == 1) {
        rgb = applyLocalShadowLift(rgb, localLinLum);
    }
    if (colorOutputMode == 2) {
        if (!useOriginal && hdrCurve.w > 0.5) {
            rgb = applySDRHDRPreview(rgb, hdrCurve, localLinLum, hasLocalLuma);
        }
        return float4(srgbToDisplayP3Gamma(rgb), 1.0);
    }
    if (colorOutputMode == 1) {
        return float4(applyEDROutput(rgb, hdrCurve, localLinLum, hasLocalLuma, useOriginal), 1.0);
    }
    if (!useOriginal && hdrCurve.w > 0.5) {
        rgb = applySDRHDRPreview(rgb, hdrCurve, localLinLum, hasLocalLuma);
    }
    return float4(clamp(rgb, 0.0, 1.0), 1.0);
}

// MARK: - 1/16 Local Luminance, Temporal Hysteresis, Scene-Cut & Letterbox Analysis

inline float linearLumaFromSample(float yNorm, int hdrTransfer) {
    if (hdrTransfer == 1) {
        // Normalize PQ nits to ~[0, 1] scale for ambient field (1000 nits -> 1.0, peak stored separately).
        float nits = pqToLinearNits(float3(yNorm)).r;
        return clamp(nits / 1000.0, 0.0, 10.0);
    } else if (hdrTransfer == 2) {
        float nits = hlgToLinearNits(float3(yNorm)).r;
        return clamp(nits / 1000.0, 0.0, 2.0);
    }
    return srgbToLinear(float3(yNorm)).r;
}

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
    float peak = 0.0;
    for (int dy = 0; dy < 4; ++dy) {
        for (int dx = 0; dx < 4; ++dx) {
            float2 uv = baseUV + (float2(dx, dy) + 0.5) * (cellSize * 0.25);
            float y = decodeLumaNormalized(yTex.sample(lin, uv).r, u.isFullRange, u.is10BitP010);
            float linY = linearLumaFromSample(y, u.hdrTransfer);
            acc += linY;
            peak = max(peak, linY);
        }
    }
    // Store mean in .r and local peak in .g
    outTex.write(half4(half(acc * 0.0625), half(peak), 0.0h, 1.0h), gid);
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
    float peak = 0.0;
    for (int dy = 0; dy < 4; ++dy) {
        for (int dx = 0; dx < 4; ++dx) {
            float2 uv = baseUV + (float2(dx, dy) + 0.5) * (cellSize * 0.25);
            float3 rgb = float3(clamp(bgraTex.sample(lin, uv).rgb, half3(0.0h), half3(1.0h)));
            float y = (u.isBT2020 != 0) ? luma2020(rgb) : luma709(rgb);
            float linY = linearLumaFromSample(y, u.hdrTransfer);
            acc += linY;
            peak = max(peak, linY);
        }
    }
    outTex.write(half4(half(acc * 0.0625), half(peak), 0.0h, 1.0h), gid);
}

/// Single-threadgroup reduction over the tiny 1/16 luma grid (~120x68):
/// computes frame average, dynamic peak, hard scene-cut detection, and letterbox black-bar ratios.
kernel void frame_stats_reduce(
    texture2d<half, access::read> rawLumaTex [[texture(0)]],
    device FrameAnalysisStats *stats [[buffer(0)]],
    constant TemporalBlurUniforms &u [[buffer(1)]],
    uint tid [[thread_index_in_threadgroup]]
) {
    threadgroup float sAvg[64];
    threadgroup float sPeak[64];
    threadgroup float sTopDark[64];
    threadgroup float sBotDark[64];
    threadgroup float sLeftDark[64];
    threadgroup float sRightDark[64];
    threadgroup float sTopCnt[64];
    threadgroup float sBotCnt[64];
    threadgroup float sLeftCnt[64];
    threadgroup float sRightCnt[64];

    uint w = rawLumaTex.get_width();
    uint h = rawLumaTex.get_height();
    uint total = w * h;
    uint topBand = max(1u, h / 8);
    uint botBand = h - topBand;
    uint leftBand = max(1u, w / 8);
    uint rightBand = w - leftBand;

    float avg = 0.0, peak = 0.0;
    float tD = 0.0, bD = 0.0, lD = 0.0, rD = 0.0;
    float tC = 0.0, bC = 0.0, lC = 0.0, rC = 0.0;

    for (uint idx = tid; idx < total; idx += 64) {
        uint y = idx / w;
        uint x = idx - y * w;
        half2 v = rawLumaTex.read(uint2(x, y)).rg;
        float m = float(v.r);
        float p = float(v.g);
        avg += m;
        peak = max(peak, p);
        float isDark = (m < 0.008) ? 1.0 : 0.0;
        if (y < topBand) { tD += isDark; tC += 1.0; }
        if (y >= botBand) { bD += isDark; bC += 1.0; }
        if (x < leftBand) { lD += isDark; lC += 1.0; }
        if (x >= rightBand) { rD += isDark; rC += 1.0; }
    }

    sAvg[tid] = avg; sPeak[tid] = peak;
    sTopDark[tid] = tD; sBotDark[tid] = bD; sLeftDark[tid] = lD; sRightDark[tid] = rD;
    sTopCnt[tid] = tC; sBotCnt[tid] = bC; sLeftCnt[tid] = lC; sRightCnt[tid] = rC;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (uint stride = 32; stride > 0; stride >>= 1) {
        if (tid < stride) {
            sAvg[tid] += sAvg[tid + stride];
            sPeak[tid] = max(sPeak[tid], sPeak[tid + stride]);
            sTopDark[tid] += sTopDark[tid + stride];
            sBotDark[tid] += sBotDark[tid + stride];
            sLeftDark[tid] += sLeftDark[tid + stride];
            sRightDark[tid] += sRightDark[tid + stride];
            sTopCnt[tid] += sTopCnt[tid + stride];
            sBotCnt[tid] += sBotCnt[tid + stride];
            sLeftCnt[tid] += sLeftCnt[tid + stride];
            sRightCnt[tid] += sRightCnt[tid + stride];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (tid == 0) {
        float frameAvg = sAvg[0] / max(float(total), 1.0);
        float framePeak = sPeak[0];
        float prevAvg = (u.hasPrevious != 0) ? stats->avgLinearLuma : frameAvg;
        float diff = abs(frameAvg - prevAvg);
        uint isCut = (u.hasPrevious == 0 || diff >= u.sceneCutThreshold) ? 1u : 0u;

        float prevPeak = (u.hasPrevious != 0 && isCut == 0u) ? stats->peakLinearLuma : framePeak;
        float smoothedPeak = mix(prevPeak, framePeak, isCut != 0u ? 1.0 : 0.18);

        float topR = sTopDark[0] / max(sTopCnt[0], 1.0);
        float botR = sBotDark[0] / max(sBotCnt[0], 1.0);
        float leftR = sLeftDark[0] / max(sLeftCnt[0], 1.0);
        float rightR = sRightDark[0] / max(sRightCnt[0], 1.0);

        // Only detect persistent symmetric letterbox / pillarbox bars when center isn't pitch black.
        float targetCropY = (frameAvg > 0.025 && topR > 0.94 && botR > 0.94) ? 0.125 : 0.0;
        float targetCropX = (frameAvg > 0.025 && leftR > 0.94 && rightR > 0.94 && targetCropY < 0.01) ? 0.125 : 0.0;
        float prevCropY = (u.hasPrevious != 0) ? stats->smoothedCropY : 0.0;
        float prevCropX = (u.hasPrevious != 0) ? stats->smoothedCropX : 0.0;

        stats->prevAvgLinearLuma = prevAvg;
        stats->avgLinearLuma = frameAvg;
        stats->peakLinearLuma = smoothedPeak;
        stats->sceneChangeFlag = isCut;
        stats->topBarDarkRatio = topR;
        stats->bottomBarDarkRatio = botR;
        stats->leftBarDarkRatio = leftR;
        stats->rightBarDarkRatio = rightR;
        stats->smoothedCropY = mix(prevCropY, targetCropY, 0.08);
        stats->smoothedCropX = mix(prevCropX, targetCropX, 0.08);
    }
}

/// Wide 9-tap tent blur + temporal hysteresis blend (eliminates HDR breathing/flicker while snapping on cuts).
kernel void local_luma_temporal_blur(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::sample> prevTex [[texture(1)]],
    texture2d<half, access::write> outTex [[texture(2)]],
    device const FrameAnalysisStats *stats [[buffer(0)]],
    constant TemporalBlurUniforms &u [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = outTex.get_width();
    uint h = outTex.get_height();
    if (gid.x >= w || gid.y >= h) return;

    constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 ts = 1.0 / float2(w, h);
    float2 uv = (float2(gid) + 0.5) * ts;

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
    float spatial = clamp(c + e + d, 0.0, 1.0);

    float blended = spatial;
    if (u.hasPrevious != 0 && stats->sceneChangeFlag == 0u) {
        float prev = float(prevTex.sample(lin, uv).r);
        blended = mix(prev, spatial, clamp(u.temporalAlpha, 0.05, 1.0));
    }
    outTex.write(half4(half(blended), 0.0h, 0.0h, 1.0h), gid);
}

// MARK: - MIT ArtCNN Winograd F(2x2, 3x3) Accelerated Compute Kernels (C4F16 & C4F32)

/// Layer 0 (F16: 1 -> 16 ch = 4 slices)
kernel void artcnn_conv0_yuv_f16(
    texture2d<float, access::read> yTex [[texture(0)]],
    texture2d_array<half, access::write> outTex [[texture(1)]],
    constant ArtCNNConv0WeightsF16 &w [[buffer(0)]],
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

    half s0 = tile[lid.y + 0][lid.x + 0], s1 = tile[lid.y + 0][lid.x + 1], s2 = tile[lid.y + 0][lid.x + 2];
    half s3 = tile[lid.y + 1][lid.x + 0], s4 = tile[lid.y + 1][lid.x + 1], s5 = tile[lid.y + 1][lid.x + 2];
    half s6 = tile[lid.y + 2][lid.x + 0], s7 = tile[lid.y + 2][lid.x + 1], s8 = tile[lid.y + 2][lid.x + 2];

    for (uint o = 0; o < 4; ++o) {
        half4 r = w.bias[o]
            + w.w[o][0] * s0 + w.w[o][1] * s1 + w.w[o][2] * s2
            + w.w[o][3] * s3 + w.w[o][4] * s4 + w.w[o][5] * s5
            + w.w[o][6] * s6 + w.w[o][7] * s7 + w.w[o][8] * s8;
        outTex.write(r, gid, o);
    }
}

kernel void artcnn_conv0_bgra_f16(
    texture2d<half, access::read> bgraTex [[texture(0)]],
    texture2d_array<half, access::write> outTex [[texture(1)]],
    constant ArtCNNConv0WeightsF16 &w [[buffer(0)]],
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

    half s0 = tile[lid.y + 0][lid.x + 0], s1 = tile[lid.y + 0][lid.x + 1], s2 = tile[lid.y + 0][lid.x + 2];
    half s3 = tile[lid.y + 1][lid.x + 0], s4 = tile[lid.y + 1][lid.x + 1], s5 = tile[lid.y + 1][lid.x + 2];
    half s6 = tile[lid.y + 2][lid.x + 0], s7 = tile[lid.y + 2][lid.x + 1], s8 = tile[lid.y + 2][lid.x + 2];

    for (uint o = 0; o < 4; ++o) {
        half4 r = w.bias[o]
            + w.w[o][0] * s0 + w.w[o][1] * s1 + w.w[o][2] * s2
            + w.w[o][3] * s3 + w.w[o][4] * s4 + w.w[o][5] * s5
            + w.w[o][6] * s6 + w.w[o][7] * s7 + w.w[o][8] * s8;
        outTex.write(r, gid, o);
    }
}

/// Row-streamed Winograd F(2x2, 3x3) multiply-accumulate helper:
/// transforms 1 row of V = (B^T * d * B) at a time (only 4 half4 live temps instead of 16 -> ZERO register spill!).
inline void winogradAccumulateChannel(
    threadgroup const half4 (&tileRow0)[18],
    threadgroup const half4 (&tileRow1)[18],
    threadgroup const half4 (&tileRow2)[18],
    threadgroup const half4 (&tileRow3)[18],
    uint lx,
    constant half4x4 *uPtr,
    thread half4 m[16]
) {
    half4 d00 = tileRow0[lx + 0], d01 = tileRow0[lx + 1], d02 = tileRow0[lx + 2], d03 = tileRow0[lx + 3];
    half4 d10 = tileRow1[lx + 0], d11 = tileRow1[lx + 1], d12 = tileRow1[lx + 2], d13 = tileRow1[lx + 3];
    half4 d20 = tileRow2[lx + 0], d21 = tileRow2[lx + 1], d22 = tileRow2[lx + 2], d23 = tileRow2[lx + 3];
    half4 d30 = tileRow3[lx + 0], d31 = tileRow3[lx + 1], d32 = tileRow3[lx + 2], d33 = tileRow3[lx + 3];

    // Row 0 of B^T * d
    half4 t0 = d00 - d20, t1 = d01 - d21, t2 = d02 - d22, t3 = d03 - d23;
    m[ 0] += uPtr[ 0] * (t0 - t2);
    m[ 1] += uPtr[ 1] * (t1 + t2);
    m[ 2] += uPtr[ 2] * (t2 - t1);
    m[ 3] += uPtr[ 3] * (t1 - t3);

    // Row 1 of B^T * d
    t0 = d10 + d20; t1 = d11 + d21; t2 = d12 + d22; t3 = d13 + d23;
    m[ 4] += uPtr[ 4] * (t0 - t2);
    m[ 5] += uPtr[ 5] * (t1 + t2);
    m[ 6] += uPtr[ 6] * (t2 - t1);
    m[ 7] += uPtr[ 7] * (t1 - t3);

    // Row 2 of B^T * d
    t0 = d20 - d10; t1 = d21 - d11; t2 = d22 - d12; t3 = d23 - d13;
    m[ 8] += uPtr[ 8] * (t0 - t2);
    m[ 9] += uPtr[ 9] * (t1 + t2);
    m[10] += uPtr[10] * (t2 - t1);
    m[11] += uPtr[11] * (t1 - t3);

    // Row 3 of B^T * d
    t0 = d10 - d30; t1 = d11 - d31; t2 = d12 - d32; t3 = d13 - d33;
    m[12] += uPtr[12] * (t0 - t2);
    m[13] += uPtr[13] * (t1 + t2);
    m[14] += uPtr[14] * (t2 - t1);
    m[15] += uPtr[15] * (t1 - t3);
}

/// Winograd F(2x2, 3x3) 2D output inverse transform: Y = A^T * M * A.
inline void winogradInverse2x2(
    thread const half4 m[16],
    half4 bias,
    bool applyReLU,
    thread half4 &y00,
    thread half4 &y01,
    thread half4 &y10,
    thread half4 &y11
) {
    half4 p00 = m[0] + m[4] + m[ 8], p01 = m[1] + m[5] + m[ 9], p02 = m[2] + m[6] + m[10], p03 = m[3] + m[7] + m[11];
    half4 p10 = m[4] - m[8] - m[12], p11 = m[5] - m[9] - m[13], p12 = m[6] - m[10] - m[14], p13 = m[7] - m[11] - m[15];

    y00 = (p00 + p01 + p02) + bias;
    y01 = (p01 - p02 - p03) + bias;
    y10 = (p10 + p11 + p12) + bias;
    y11 = (p11 - p12 - p13) + bias;

    if (applyReLU) {
        half4 z = half4(0.0h);
        y00 = max(y00, z);
        y01 = max(y01, z);
        y10 = max(y10, z);
        y11 = max(y11, z);
    }
}

/// ArtCNN C4F16 hidden layers (1..5) using zero-spill row-streamed Winograd F(2x2, 3x3):
/// 8x8 threads/threadgroup -> 16x16 output pixels -> 18x18 input halo (10.3 KB SRAM).
/// Only 16 half4 accumulators live per thread -> ZERO register spilling + 2.25× fewer MACs!
kernel void artcnn_winograd_hidden_f16(
    texture2d_array<half, access::read> inTex [[texture(0)]],
    texture2d_array<half, access::write> outTex [[texture(1)]],
    constant ArtCNNWinogradWeightsF16 &w [[buffer(0)]],
    constant ArtCNNHiddenUniforms &u [[buffer(1)]],
    uint2 lid [[thread_position_in_threadgroup]],
    uint2 tgId [[threadgroup_position_in_grid]]
) {
    threadgroup half4 tile[4][18][18];
    int srcW = int(inTex.get_width());
    int srcH = int(inTex.get_height());
    int2 base = int2(tgId) * 16 - int2(1, 1);

    for (uint ty = lid.y; ty < 18; ty += 8) {
        for (uint tx = lid.x; tx < 18; tx += 8) {
            int2 c = clamp(base + int2(int(tx), int(ty)), int2(0), int2(srcW - 1, srcH - 1));
            tile[0][ty][tx] = inTex.read(uint2(c), 0);
            tile[1][ty][tx] = inTex.read(uint2(c), 1);
            tile[2][ty][tx] = inTex.read(uint2(c), 2);
            tile[3][ty][tx] = inTex.read(uint2(c), 3);
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    int gx = int(tgId.x) * 16 + int(lid.x) * 2;
    int gy = int(tgId.y) * 16 + int(lid.y) * 2;
    if (gx >= srcW || gy >= srcH) return;

    uint lx = lid.x * 2;
    uint ly = lid.y * 2;
    bool inX1 = (gx + 1 < srcW);
    bool inY1 = (gy + 1 < srcH);
    bool relu = (u.applyReLU != 0);

    for (uint o = 0; o < 4; ++o) {
        half4 m[16] = {
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0
        };
        for (uint ic = 0; ic < 4; ++ic) {
            winogradAccumulateChannel(
                tile[ic][ly + 0], tile[ic][ly + 1], tile[ic][ly + 2], tile[ic][ly + 3],
                lx, w.u[o][ic], m
            );
        }
        half4 y00, y01, y10, y11;
        winogradInverse2x2(m, w.bias[o], relu, y00, y01, y10, y11);
        outTex.write(y00, uint2(uint(gx), uint(gy)), o);
        if (inX1) outTex.write(y01, uint2(uint(gx + 1), uint(gy)), o);
        if (inY1) outTex.write(y10, uint2(uint(gx), uint(gy + 1)), o);
        if (inX1 && inY1) outTex.write(y11, uint2(uint(gx + 1), uint(gy + 1)), o);
    }
}

/// Layer 6 (F16): (conv5 + conv0) 16 -> 4 sub-pixels at 1x resolution (ZERO 4K working VRAM).
kernel void artcnn_conv_last_f16(
    texture2d_array<half, access::read> conv5Tex [[texture(0)]],
    texture2d_array<half, access::read> conv0Tex [[texture(1)]],
    texture2d<half, access::write> outSubpixelTex [[texture(2)]],
    constant ArtCNNLastWeightsF16 &w [[buffer(0)]],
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

// MARK: - ArtCNN C4F32 (32 Channels = 8 Slices, 48k Params) High-Capacity Winograd Kernels

kernel void artcnn_conv0_yuv_f32(
    texture2d<float, access::read> yTex [[texture(0)]],
    texture2d_array<half, access::write> outTex [[texture(1)]],
    constant ArtCNNConv0WeightsF32 &w [[buffer(0)]],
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

    half s0 = tile[lid.y + 0][lid.x + 0], s1 = tile[lid.y + 0][lid.x + 1], s2 = tile[lid.y + 0][lid.x + 2];
    half s3 = tile[lid.y + 1][lid.x + 0], s4 = tile[lid.y + 1][lid.x + 1], s5 = tile[lid.y + 1][lid.x + 2];
    half s6 = tile[lid.y + 2][lid.x + 0], s7 = tile[lid.y + 2][lid.x + 1], s8 = tile[lid.y + 2][lid.x + 2];

    for (uint o = 0; o < 8; ++o) {
        half4 r = w.bias[o]
            + w.w[o][0] * s0 + w.w[o][1] * s1 + w.w[o][2] * s2
            + w.w[o][3] * s3 + w.w[o][4] * s4 + w.w[o][5] * s5
            + w.w[o][6] * s6 + w.w[o][7] * s7 + w.w[o][8] * s8;
        outTex.write(r, gid, o);
    }
}

kernel void artcnn_conv0_bgra_f32(
    texture2d<half, access::read> bgraTex [[texture(0)]],
    texture2d_array<half, access::write> outTex [[texture(1)]],
    constant ArtCNNConv0WeightsF32 &w [[buffer(0)]],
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

    half s0 = tile[lid.y + 0][lid.x + 0], s1 = tile[lid.y + 0][lid.x + 1], s2 = tile[lid.y + 0][lid.x + 2];
    half s3 = tile[lid.y + 1][lid.x + 0], s4 = tile[lid.y + 1][lid.x + 1], s5 = tile[lid.y + 1][lid.x + 2];
    half s6 = tile[lid.y + 2][lid.x + 0], s7 = tile[lid.y + 2][lid.x + 1], s8 = tile[lid.y + 2][lid.x + 2];

    for (uint o = 0; o < 8; ++o) {
        half4 r = w.bias[o]
            + w.w[o][0] * s0 + w.w[o][1] * s1 + w.w[o][2] * s2
            + w.w[o][3] * s3 + w.w[o][4] * s4 + w.w[o][5] * s5
            + w.w[o][6] * s6 + w.w[o][7] * s7 + w.w[o][8] * s8;
        outTex.write(r, gid, o);
    }
}

/// ArtCNN C4F32 hidden layers (1..5) using zero-spill 3D-dispatched Winograd F(2x2, 3x3):
/// `tgId.z` selects output slice `o` (0..7) so each threadgroup only accesses 4 KB of constant weights,
/// streams 4 input slices at a time in 10.3 KB SRAM (`tile[4][18][18]`), and keeps only 16 `half4` regs live!
kernel void artcnn_winograd_hidden_f32(
    texture2d_array<half, access::read> inTex [[texture(0)]],
    texture2d_array<half, access::write> outTex [[texture(1)]],
    constant ArtCNNWinogradWeightsF32 &w [[buffer(0)]],
    constant ArtCNNHiddenUniforms &u [[buffer(1)]],
    uint3 lid [[thread_position_in_threadgroup]],
    uint3 tgId [[threadgroup_position_in_grid]]
) {
    threadgroup half4 tile[4][18][18];
    uint o = tgId.z;
    if (o >= 8) return;
    int srcW = int(inTex.get_width());
    int srcH = int(inTex.get_height());
    int2 base = int2(tgId.xy) * 16 - int2(1, 1);

    int gx = int(tgId.x) * 16 + int(lid.x) * 2;
    int gy = int(tgId.y) * 16 + int(lid.y) * 2;
    bool inBounds = (gx < srcW && gy < srcH);
    uint lx = lid.x * 2;
    uint ly = lid.y * 2;

    half4 m[16] = {
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0
    };

    for (uint chunk = 0; chunk < 8; chunk += 4) {
        for (uint ty = lid.y; ty < 18; ty += 8) {
            for (uint tx = lid.x; tx < 18; tx += 8) {
                int2 c = clamp(base + int2(int(tx), int(ty)), int2(0), int2(srcW - 1, srcH - 1));
                tile[0][ty][tx] = inTex.read(uint2(c), chunk + 0);
                tile[1][ty][tx] = inTex.read(uint2(c), chunk + 1);
                tile[2][ty][tx] = inTex.read(uint2(c), chunk + 2);
                tile[3][ty][tx] = inTex.read(uint2(c), chunk + 3);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (inBounds) {
            for (uint s = 0; s < 4; ++s) {
                winogradAccumulateChannel(
                    tile[s][ly + 0], tile[s][ly + 1], tile[s][ly + 2], tile[s][ly + 3],
                    lx, w.u[o][chunk + s], m
                );
            }
        }
        if (chunk == 0) {
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
    }

    if (!inBounds) return;
    bool inX1 = (gx + 1 < srcW);
    bool inY1 = (gy + 1 < srcH);
    bool relu = (u.applyReLU != 0);
    half4 y00, y01, y10, y11;
    winogradInverse2x2(m, w.bias[o], relu, y00, y01, y10, y11);
    outTex.write(y00, uint2(uint(gx), uint(gy)), o);
    if (inX1) outTex.write(y01, uint2(uint(gx + 1), uint(gy)), o);
    if (inY1) outTex.write(y10, uint2(uint(gx), uint(gy + 1)), o);
    if (inX1 && inY1) outTex.write(y11, uint2(uint(gx + 1), uint(gy + 1)), o);
}

kernel void artcnn_conv_last_f32(
    texture2d_array<half, access::read> conv5Tex [[texture(0)]],
    texture2d_array<half, access::read> conv0Tex [[texture(1)]],
    texture2d<half, access::write> outSubpixelTex [[texture(2)]],
    constant ArtCNNLastWeightsF32 &w [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]],
    uint2 lid [[thread_position_in_threadgroup]],
    uint2 tgId [[threadgroup_position_in_grid]]
) {
    // Stream 4 slices at a time in 10.3 KB SRAM so threadgroup memory stays compact and occupancy stays high.
    threadgroup half4 tile[4][18][18];
    int srcW = int(conv5Tex.get_width());
    int srcH = int(conv5Tex.get_height());
    int2 base = int2(tgId) * 16 - int2(1, 1);

    half4 r = w.bias;
    for (uint chunk = 0; chunk < 8; chunk += 4) {
        for (uint ty = lid.y; ty < 18; ty += 16) {
            for (uint tx = lid.x; tx < 18; tx += 16) {
                int2 c = clamp(base + int2(tx, ty), int2(0), int2(srcW - 1, srcH - 1));
                for (uint s = 0; s < 4; ++s) {
                    tile[s][ty][tx] = conv5Tex.read(uint2(c), chunk + s) + conv0Tex.read(uint2(c), chunk + s);
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (int(gid.x) < srcW && int(gid.y) < srcH) {
            for (uint s = 0; s < 4; ++s) {
                uint ic = chunk + s;
                r += w.m[ic][0] * tile[s][lid.y + 0][lid.x + 0];
                r += w.m[ic][1] * tile[s][lid.y + 0][lid.x + 1];
                r += w.m[ic][2] * tile[s][lid.y + 0][lid.x + 2];
                r += w.m[ic][3] * tile[s][lid.y + 1][lid.x + 0];
                r += w.m[ic][4] * tile[s][lid.y + 1][lid.x + 1];
                r += w.m[ic][5] * tile[s][lid.y + 1][lid.x + 2];
                r += w.m[ic][6] * tile[s][lid.y + 2][lid.x + 0];
                r += w.m[ic][7] * tile[s][lid.y + 2][lid.x + 1];
                r += w.m[ic][8] * tile[s][lid.y + 2][lid.x + 2];
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (int(gid.x) >= srcW || int(gid.y) >= srcH) return;
    outSubpixelTex.write(clamp(r, half4(0.0h), half4(1.0h)), gid);
}

// MARK: - Helper: YUV -> RGBA Pre-Convert for MetalFX Spatial Scaler (Single Compute Pass)

kernel void yuv_to_rgba16f_for_metalfx(
    texture2d<float, access::sample> yTex [[texture(0)]],
    texture2d<float, access::sample> cbcrTex [[texture(1)]],
    texture2d<half, access::write> outTex [[texture(2)]],
    constant PresentFusedUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = outTex.get_width();
    uint h = outTex.get_height();
    if (gid.x >= w || gid.y >= h) return;

    constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(w, h);
    float y = decodeLumaNormalized(yTex.sample(lin, uv).r, u.formatFlags.y, u.formatFlags.z);
    float2 cbcr = sampleChromaAdaptive(yTex, cbcrTex, lin, uv, y, u.formatFlags, true);
    float3 rgb = ycbcrToRGB(y, cbcr, u.formatFlags.x);
    outTex.write(half4(half3(rgb), 1.0h), gid);
}

// MARK: - Function-Constant-Specialized Single-Pass Presentation Shaders

struct PresentVertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex PresentVertexOut doki_present_vertex(uint vid [[vertex_id]]) {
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

inline float2 applyLetterboxCropUV(float2 uv, float4 fineTune1) {
    // fineTune1.z = cropScaleY (<=1.0), fineTune1.w = cropScaleX (<=1.0)
    float sx = (fineTune1.w > 0.5) ? fineTune1.w : 1.0;
    float sy = (fineTune1.z > 0.5) ? fineTune1.z : 1.0;
    return (uv - 0.5) * float2(sx, sy) + 0.5;
}

inline float4 finalizeSpecialized(
    float3 rgb,
    constant PresentFusedUniforms &u,
    device const FrameAnalysisStats *stats,
    float localLinLum,
    bool useOriginal
) {
    int hdrTransfer = int(u.splitParams.w + 0.5);
    if (kNativeHDRMode == 1) {
        // Native HDR (PQ/HLG) on SDR screen -> dynamic peak-aware BT.2390 tone mapping
        float peakNits = max(400.0, stats->peakLinearLuma * 1000.0);
        float3 tm = useOriginal ? toneMapNativeHDRToSDR(rgb, hdrTransfer, 1000.0) : toneMapNativeHDRToSDR(rgb, hdrTransfer, peakNits);
        if (kColorOutputMode == 2) {
            return float4(srgbToDisplayP3Gamma(tm), 1.0);
        }
        return float4(tm, 1.0);
    }
    if (kNativeHDRMode == 2) {
        // Native HDR (PQ/HLG) on HDR EDR screen -> preserve wide gamut & dynamic range
        return float4(nativeHDRToEDRDisplayP3(rgb, hdrTransfer, u.hdrCurve.y), 1.0);
    }
    return finalizePresentOutput(rgb, u.hdrCurve, localLinLum, kHasLocalLuma, useOriginal, kColorOutputMode);
}

/// Direct YUV (NV12 / 10-bit P010) branch-free specialized presentation shader.
fragment float4 doki_present_direct_yuv(
    PresentVertexOut in [[stage_in]],
    texture2d<float, access::sample> yTex [[texture(0)]],
    texture2d<float, access::sample> cbcrTex [[texture(1)]],
    texture2d<half, access::sample> localLumaTex [[texture(2)]],
    constant PresentFusedUniforms &u [[buffer(0)]],
    device const FrameAnalysisStats *stats [[buffer(1)]]
) {
    constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 videoUV = applyLetterboxCropUV(in.uv * u.uvTransform.xy + u.uvTransform.zw, u.fineTune1);
    if (videoUV.x < 0.0 || videoUV.x > 1.0 || videoUV.y < 0.0 || videoUV.y > 1.0) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }

    bool useOriginal = (u.flags.w != 0) || (kHasSplit && u.splitParams.x >= 0.0 && in.uv.x > u.splitParams.x);
    float localLinLum = kHasLocalLuma ? float(localLumaTex.sample(lin, videoUV).r) : 0.35;

    if (useOriginal) {
        float3 orig = sampleYUVLinear(yTex, cbcrTex, lin, videoUV, u.formatFlags);
        return finalizeSpecialized(orig, u, stats, localLinLum, true);
    }

    float yCenter = decodeLumaNormalized(yTex.sample(lin, videoUV).r, u.formatFlags.y, u.formatFlags.z);
    float2 cbcr = sampleChromaAdaptive(yTex, cbcrTex, lin, videoUV, yCenter, u.formatFlags, kHighQualityChroma);
    float3 rgb = ycbcrToRGB(yCenter, cbcr, u.formatFlags.x);
    float2 ts = u.texelSize.xy;

    if (kDebandLevel > 0) {
        rgb = applyDebandYUV(rgb, yTex, cbcrTex, lin, videoUV, ts, u.texelSize.zw, u.formatFlags, kDebandLevel);
    }

    if (kEnableClarity || kEnableAntiRinging) {
        float yL  = decodeLumaNormalized(yTex.sample(lin, videoUV + float2(-ts.x, 0.0)).r, u.formatFlags.y, u.formatFlags.z);
        float yR  = decodeLumaNormalized(yTex.sample(lin, videoUV + float2( ts.x, 0.0)).r, u.formatFlags.y, u.formatFlags.z);
        float yT  = decodeLumaNormalized(yTex.sample(lin, videoUV + float2(0.0, -ts.y)).r, u.formatFlags.y, u.formatFlags.z);
        float yB  = decodeLumaNormalized(yTex.sample(lin, videoUV + float2(0.0,  ts.y)).r, u.formatFlags.y, u.formatFlags.z);
        float yTL = decodeLumaNormalized(yTex.sample(lin, videoUV + float2(-2.0 * ts.x, -2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
        float yTR = decodeLumaNormalized(yTex.sample(lin, videoUV + float2( 2.0 * ts.x, -2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
        float yBL = decodeLumaNormalized(yTex.sample(lin, videoUV + float2(-2.0 * ts.x,  2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
        float yBR = decodeLumaNormalized(yTex.sample(lin, videoUV + float2( 2.0 * ts.x,  2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
        float sStr = kEnableClarity ? (u.splitParams.y * u.fineTune1.x) : 0.0;
        float iStr = kEnableClarity ? (u.splitParams.z * u.fineTune1.x) : 0.0;
        float arStr = kEnableAntiRinging ? u.fineTune1.y : 0.0;
        float ySharp = applyCASAndInkLuma(yCenter, yL, yR, yT, yB, yTL, yTR, yBL, yBR, sStr, iStr, arStr);
        if (kNativeHDRMode == 0) {
            rgb = applyLumaDeltaLinearSafe(rgb, yCenter, ySharp);
        } else {
            rgb = clamp(rgb + float3(ySharp - yCenter), 0.0, 1.0);
        }
    }

    if (kColorStyle != 0 && kNativeHDRMode == 0) {
        rgb = applyColorStyle(rgb, kColorStyle, localLinLum, kHasLocalLuma, in.position.xy, u.formatFlags.w);
    }
    if (kHasFineTune && kNativeHDRMode == 0) {
        rgb = applyFineTune(rgb, u.fineTune0);
    }
    return finalizeSpecialized(rgb, u, stats, localLinLum, false);
}

/// Direct BGRA / MetalFX / Apple ML SR RGBA presentation shader.
fragment float4 doki_present_rgba(
    PresentVertexOut in [[stage_in]],
    texture2d<half, access::sample> enhancedTex [[texture(0)]],
    texture2d<half, access::sample> originalTex [[texture(1)]],
    texture2d<half, access::sample> localLumaTex [[texture(2)]],
    constant PresentFusedUniforms &u [[buffer(0)]],
    device const FrameAnalysisStats *stats [[buffer(1)]]
) {
    constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 videoUV = applyLetterboxCropUV(in.uv * u.uvTransform.xy + u.uvTransform.zw, u.fineTune1);
    if (videoUV.x < 0.0 || videoUV.x > 1.0 || videoUV.y < 0.0 || videoUV.y > 1.0) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }

    bool useOriginal = (u.flags.w != 0) || (kHasSplit && u.splitParams.x >= 0.0 && in.uv.x > u.splitParams.x);
    float localLinLum = kHasLocalLuma ? float(localLumaTex.sample(lin, videoUV).r) : 0.35;

    if (useOriginal) {
        float3 orig = float3(clamp(originalTex.sample(lin, videoUV).rgb, half3(0.0h), half3(1.0h)));
        return finalizeSpecialized(orig, u, stats, localLinLum, true);
    }

    float3 rgb = float3(clamp(enhancedTex.sample(lin, videoUV).rgb, half3(0.0h), half3(1.0h)));
    float2 ts = u.texelSize.xy;

    if (kDebandLevel > 0) {
        rgb = applyDebandRGBA(rgb, enhancedTex, lin, videoUV, ts, u.texelSize.zw, u.formatFlags.w, kDebandLevel);
    }

    if (kEnableClarity || kEnableAntiRinging) {
        float yC  = luma709(rgb);
        float yL  = luma709(float3(clamp(enhancedTex.sample(lin, videoUV + float2(-ts.x, 0.0)).rgb, half3(0.0h), half3(1.0h))));
        float yR  = luma709(float3(clamp(enhancedTex.sample(lin, videoUV + float2( ts.x, 0.0)).rgb, half3(0.0h), half3(1.0h))));
        float yT  = luma709(float3(clamp(enhancedTex.sample(lin, videoUV + float2(0.0, -ts.y)).rgb, half3(0.0h), half3(1.0h))));
        float yB  = luma709(float3(clamp(enhancedTex.sample(lin, videoUV + float2(0.0,  ts.y)).rgb, half3(0.0h), half3(1.0h))));
        float yTL = luma709(float3(clamp(enhancedTex.sample(lin, videoUV + float2(-2.0 * ts.x, -2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h))));
        float yTR = luma709(float3(clamp(enhancedTex.sample(lin, videoUV + float2( 2.0 * ts.x, -2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h))));
        float yBL = luma709(float3(clamp(enhancedTex.sample(lin, videoUV + float2(-2.0 * ts.x,  2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h))));
        float yBR = luma709(float3(clamp(enhancedTex.sample(lin, videoUV + float2( 2.0 * ts.x,  2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h))));
        float sStr = kEnableClarity ? (u.splitParams.y * u.fineTune1.x) : 0.0;
        float iStr = kEnableClarity ? (u.splitParams.z * u.fineTune1.x) : 0.0;
        float arStr = kEnableAntiRinging ? u.fineTune1.y : 0.0;
        float ySharp = applyCASAndInkLuma(yC, yL, yR, yT, yB, yTL, yTR, yBL, yBR, sStr, iStr, arStr);
        rgb = applyLumaDeltaLinearSafe(rgb, yC, ySharp);
    }

    if (kColorStyle != 0 && kNativeHDRMode == 0) {
        rgb = applyColorStyle(rgb, kColorStyle, localLinLum, kHasLocalLuma, in.position.xy, u.formatFlags.w);
    }
    if (kHasFineTune && kNativeHDRMode == 0) {
        rgb = applyFineTune(rgb, u.fineTune0);
    }
    return finalizeSpecialized(rgb, u, stats, localLinLum, false);
}

/// ArtCNN 2× Luma (F16 or F32) + Covariance Chroma + Anti-Ringing + 3-Level Deband + EDR/HDR (YUV input).
fragment float4 doki_present_artcnn_yuv(
    PresentVertexOut in [[stage_in]],
    texture2d<half, access::read> subpixelTex [[texture(0)]],
    texture2d<float, access::sample> yTex [[texture(1)]],
    texture2d<float, access::sample> cbcrTex [[texture(2)]],
    texture2d<half, access::sample> localLumaTex [[texture(3)]],
    constant PresentFusedUniforms &u [[buffer(0)]],
    device const FrameAnalysisStats *stats [[buffer(1)]]
) {
    constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 videoUV = applyLetterboxCropUV(in.uv * u.uvTransform.xy + u.uvTransform.zw, u.fineTune1);
    if (videoUV.x < 0.0 || videoUV.x > 1.0 || videoUV.y < 0.0 || videoUV.y > 1.0) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }

    bool useOriginal = (u.flags.w != 0) || (kHasSplit && u.splitParams.x >= 0.0 && in.uv.x > u.splitParams.x);
    float localLinLum = kHasLocalLuma ? float(localLumaTex.sample(lin, videoUV).r) : 0.35;

    if (useOriginal) {
        float3 orig = sampleYUVLinear(yTex, cbcrTex, lin, videoUV, u.formatFlags);
        return finalizeSpecialized(orig, u, stats, localLinLum, true);
    }

    int2 srcSize = int2(subpixelTex.get_width(), subpixelTex.get_height());
    float sStr = u.splitParams.y * u.fineTune1.x;
    float iStr = u.splitParams.z * u.fineTune1.x;
    float arStr = kEnableAntiRinging ? u.fineTune1.y : 0.0;
    float3 rgb = sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV, srcSize, u.formatFlags, sStr, iStr, arStr, kHighQualityChroma);

    if (kDebandLevel > 0) {
        float2 ts = u.texelSize.xy;
        float2 pix = videoUV * u.texelSize.zw;
        float n1 = r2BlueNoise(pix, u.formatFlags.w);
        float n2 = interleavedGradientNoise(pix + float2(0.0, float((u.formatFlags.w + 17) & 63) * 2.3));
        float angle1 = 6.2831853 * n2;
        float thScale = (kDebandLevel == 1) ? 0.72 : ((kDebandLevel >= 3) ? 1.38 : 1.0);
        float r1 = 16.0 * (0.35 + 0.65 * n1);
        float2 d1 = float2(cos(angle1), sin(angle1)) * r1 * ts;
        float2 d1p = float2(-d1.y, d1.x);

        rgb = blendDebandRound(
            rgb,
            sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV + d1, srcSize, u.formatFlags, 0, 0, 0, false),
            sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV - d1, srcSize, u.formatFlags, 0, 0, 0, false),
            sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV + d1p, srcSize, u.formatFlags, 0, 0, 0, false),
            sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV - d1p, srcSize, u.formatFlags, 0, 0, 0, false),
            0.022 * thScale
        );

        if (kDebandLevel >= 2) {
            float angle2 = angle1 + 0.78539816;
            float r2 = 6.0 * (0.40 + 0.60 * fract(n1 + n2));
            float2 d2 = float2(cos(angle2), sin(angle2)) * r2 * ts;
            float2 d2p = float2(-d2.y, d2.x);
            rgb = blendDebandRound(
                rgb,
                sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV + d2, srcSize, u.formatFlags, 0, 0, 0, false),
                sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV - d2, srcSize, u.formatFlags, 0, 0, 0, false),
                sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV + d2p, srcSize, u.formatFlags, 0, 0, 0, false),
                sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, videoUV - d2p, srcSize, u.formatFlags, 0, 0, 0, false),
                0.015 * thScale
            );
        }
        float triDither = (n1 + n2 - 1.0) * ((kDebandLevel >= 3 ? 1.1 : 0.75) / 255.0);
        rgb = clamp(rgb + triDither, 0.0, 1.0);
    }

    if (kColorStyle != 0 && kNativeHDRMode == 0) {
        rgb = applyColorStyle(rgb, kColorStyle, localLinLum, kHasLocalLuma, in.position.xy, u.formatFlags.w);
    }
    if (kHasFineTune && kNativeHDRMode == 0) {
        rgb = applyFineTune(rgb, u.fineTune0);
    }
    return finalizeSpecialized(rgb, u, stats, localLinLum, false);
}

/// ArtCNN 2× Luma (F16 or F32) BGRA presentation shader.
fragment float4 doki_present_artcnn_bgra(
    PresentVertexOut in [[stage_in]],
    texture2d<half, access::read> subpixelTex [[texture(0)]],
    texture2d<half, access::sample> bgraTex [[texture(1)]],
    texture2d<half, access::sample> localLumaTex [[texture(2)]],
    constant PresentFusedUniforms &u [[buffer(0)]],
    device const FrameAnalysisStats *stats [[buffer(1)]]
) {
    constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 videoUV = applyLetterboxCropUV(in.uv * u.uvTransform.xy + u.uvTransform.zw, u.fineTune1);
    if (videoUV.x < 0.0 || videoUV.x > 1.0 || videoUV.y < 0.0 || videoUV.y > 1.0) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }

    bool useOriginal = (u.flags.w != 0) || (kHasSplit && u.splitParams.x >= 0.0 && in.uv.x > u.splitParams.x);
    float localLinLum = kHasLocalLuma ? float(localLumaTex.sample(lin, videoUV).r) : 0.35;

    if (useOriginal) {
        float3 orig = float3(clamp(bgraTex.sample(lin, videoUV).rgb, half3(0.0h), half3(1.0h)));
        return finalizeSpecialized(orig, u, stats, localLinLum, true);
    }

    int2 srcSize = int2(subpixelTex.get_width(), subpixelTex.get_height());
    float sStr = u.splitParams.y * u.fineTune1.x;
    float iStr = u.splitParams.z * u.fineTune1.x;
    float arStr = kEnableAntiRinging ? u.fineTune1.y : 0.0;
    float3 rgb = sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV, srcSize, sStr, iStr, arStr);

    if (kDebandLevel > 0) {
        float2 ts = u.texelSize.xy;
        float2 pix = videoUV * u.texelSize.zw;
        float n1 = r2BlueNoise(pix, u.formatFlags.w);
        float n2 = interleavedGradientNoise(pix + float2(0.0, float((u.formatFlags.w + 17) & 63) * 2.3));
        float angle1 = 6.2831853 * n2;
        float thScale = (kDebandLevel == 1) ? 0.72 : ((kDebandLevel >= 3) ? 1.38 : 1.0);
        float r1 = 16.0 * (0.35 + 0.65 * n1);
        float2 d1 = float2(cos(angle1), sin(angle1)) * r1 * ts;
        float2 d1p = float2(-d1.y, d1.x);

        rgb = blendDebandRound(
            rgb,
            sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV + d1, srcSize, 0, 0, 0),
            sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV - d1, srcSize, 0, 0, 0),
            sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV + d1p, srcSize, 0, 0, 0),
            sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV - d1p, srcSize, 0, 0, 0),
            0.022 * thScale
        );
        if (kDebandLevel >= 2) {
            float angle2 = angle1 + 0.78539816;
            float r2 = 6.0 * (0.40 + 0.60 * fract(n1 + n2));
            float2 d2 = float2(cos(angle2), sin(angle2)) * r2 * ts;
            float2 d2p = float2(-d2.y, d2.x);
            rgb = blendDebandRound(
                rgb,
                sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV + d2, srcSize, 0, 0, 0),
                sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV - d2, srcSize, 0, 0, 0),
                sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV + d2p, srcSize, 0, 0, 0),
                sampleArtCNNBGRA(subpixelTex, bgraTex, lin, videoUV - d2p, srcSize, 0, 0, 0),
                0.015 * thScale
            );
        }
        float triDither = (n1 + n2 - 1.0) * ((kDebandLevel >= 3 ? 1.1 : 0.75) / 255.0);
        rgb = clamp(rgb + triDither, 0.0, 1.0);
    }

    if (kColorStyle != 0 && kNativeHDRMode == 0) {
        rgb = applyColorStyle(rgb, kColorStyle, localLinLum, kHasLocalLuma, in.position.xy, u.formatFlags.w);
    }
    if (kHasFineTune && kNativeHDRMode == 0) {
        rgb = applyFineTune(rgb, u.fineTune0);
    }
    return finalizeSpecialized(rgb, u, stats, localLinLum, false);
}

// MARK: - Single-Pass Fused 10-bit BT.2020 HLG / Dolby Vision 8.4 P010 Output Packers (All 4 Support Deband + Anti-Ringing)

inline float3 rgbToHLG(float3 rgb, constant PackHLGUniforms &u, float localLinLum, bool hasLocalLuma, bool useOriginal) {
    if (!useOriginal && hasLocalLuma) {
        rgb = applyLocalShadowLift(rgb, localLinLum);
    }
    float3 light = srgbToLinear(rgb);
    light = max(float3(dot(u.row0.xyz, light), dot(u.row1.xyz, light), dot(u.row2.xyz, light)), float3(0.0));
    float lum = luma2020(light);
    float past = useOriginal ? 0.0 : max(0.0, (lum - u.curve.x) / max(1.0 - u.curve.x, 1e-4));

    float localFactor = 1.0;
    if (!useOriginal && hasLocalLuma) {
        float fullWhiteAtten = mix(1.0, 0.32, smoothstep(0.52, 0.90, localLinLum));
        float salience = clamp((lum - localLinLum * 0.78) / max(1.0 - localLinLum * 0.78, 0.18), 0.0, 1.0);
        localFactor = clamp(fullWhiteAtten * mix(0.65, 1.22, salience), 0.26, 1.0);
    }

    // Smooth Hermite highlight shoulder for Dolby Vision 8.4 / HLG headroom
    float effectiveCurve = past * past * (1.8 - 0.8 * past) * localFactor;
    if (!useOriginal && effectiveCurve > 0.001 && lum > 1e-4) {
        float satLift = 1.0 + 0.13 * effectiveCurve;
        light = max(mix(float3(lum), light, satLift), float3(0.0));
    }

    float target = u.curve.z * lum + (1.0 - u.curve.z) * u.curve.y * effectiveCurve;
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
    bool hqChroma = (u.fineTune1.z > 0.5);
    float2 sumChroma = float2(0.0);
    float count = 0.0;

    for (uint dy = 0; dy < 2; dy++) {
        for (uint dx = 0; dx < 2; dx++) {
            uint2 pos = gid * 2 + uint2(dx, dy);
            if (pos.x >= outW || pos.y >= outH) continue;

            float2 uv = (float2(pos) + 0.5) / float2(outW, outH);
            bool useOriginal = isOriginalAtVideoUV(uv, u);
            float localLinLum = hasLocalLuma ? float(localLumaTex.sample(lin, uv).r) : 0.35;
            float yCenter = decodeLumaNormalized(yTex.sample(lin, uv).r, u.formatFlags.y, u.formatFlags.z);
            float3 rgb = useOriginal
                ? sampleYUVLinear(yTex, cbcrTex, lin, uv, u.formatFlags)
                : ycbcrToRGB(yCenter, sampleChromaAdaptive(yTex, cbcrTex, lin, uv, yCenter, u.formatFlags, hqChroma), u.formatFlags.x);

            if (!useOriginal) {
                if (u.flags.y > 0) {
                    rgb = applyDebandYUV(rgb, yTex, cbcrTex, lin, uv, ts, u.texelSize.zw, u.formatFlags, u.flags.y);
                }
                if (u.flags.x != 0 || u.fineTune1.y > 0.01) {
                    float yL  = decodeLumaNormalized(yTex.sample(lin, uv + float2(-ts.x, 0.0)).r, u.formatFlags.y, u.formatFlags.z);
                    float yR  = decodeLumaNormalized(yTex.sample(lin, uv + float2( ts.x, 0.0)).r, u.formatFlags.y, u.formatFlags.z);
                    float yT  = decodeLumaNormalized(yTex.sample(lin, uv + float2(0.0, -ts.y)).r, u.formatFlags.y, u.formatFlags.z);
                    float yB  = decodeLumaNormalized(yTex.sample(lin, uv + float2(0.0,  ts.y)).r, u.formatFlags.y, u.formatFlags.z);
                    float yTL = decodeLumaNormalized(yTex.sample(lin, uv + float2(-2.0 * ts.x, -2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
                    float yTR = decodeLumaNormalized(yTex.sample(lin, uv + float2( 2.0 * ts.x, -2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
                    float yBL = decodeLumaNormalized(yTex.sample(lin, uv + float2(-2.0 * ts.x,  2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
                    float yBR = decodeLumaNormalized(yTex.sample(lin, uv + float2( 2.0 * ts.x,  2.0 * ts.y)).r, u.formatFlags.y, u.formatFlags.z);
                    float sStr = (u.flags.x != 0) ? (u.splitParams.y * u.fineTune1.x) : 0.0;
                    float iStr = (u.flags.x != 0) ? (u.splitParams.z * u.fineTune1.x) : 0.0;
                    float ySharp = applyCASAndInkLuma(yCenter, yL, yR, yT, yB, yTL, yTR, yBL, yBR, sStr, iStr, u.fineTune1.y);
                    rgb = applyLumaDeltaLinearSafe(rgb, yCenter, ySharp);
                }
                if (u.flags.z != 0) {
                    rgb = applyColorStyle(rgb, u.flags.z, localLinLum, hasLocalLuma, float2(pos), u.formatFlags.w);
                }
                rgb = applyFineTune(rgb, u.fineTune0);
            }

            float3 e = rgbToHLG(rgb, u, localLinLum, hasLocalLuma, useOriginal);
            float luma = luma2020(e);
            sumChroma += float2((e.b - luma) / 1.8814, (e.r - luma) / 1.4746);
            count += 1.0;

            lumaOut.write(float4(round(clamp(64.0 + 876.0 * luma, 64.0, 940.0)) * 64.0 / 65535.0), pos);
        }
    }
    float2 chroma = sumChroma / max(count, 1.0);
    chromaOut.write(float4(round(clamp(512.0 + 896.0 * chroma, 64.0, 960.0)) * 64.0 / 65535.0, 0.0, 1.0), gid);
}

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
                if (u.flags.y > 0) {
                    rgb = applyDebandRGBA(rgb, enhancedTex, lin, uv, ts, u.texelSize.zw, u.formatFlags.w, u.flags.y);
                }
                if (u.flags.x != 0 || u.fineTune1.y > 0.01) {
                    float yC  = luma709(rgb);
                    float yL  = luma709(float3(clamp(enhancedTex.sample(lin, uv + float2(-ts.x, 0.0)).rgb, half3(0.0h), half3(1.0h))));
                    float yR  = luma709(float3(clamp(enhancedTex.sample(lin, uv + float2( ts.x, 0.0)).rgb, half3(0.0h), half3(1.0h))));
                    float yT  = luma709(float3(clamp(enhancedTex.sample(lin, uv + float2(0.0, -ts.y)).rgb, half3(0.0h), half3(1.0h))));
                    float yB  = luma709(float3(clamp(enhancedTex.sample(lin, uv + float2(0.0,  ts.y)).rgb, half3(0.0h), half3(1.0h))));
                    float yTL = luma709(float3(clamp(enhancedTex.sample(lin, uv + float2(-2.0 * ts.x, -2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h))));
                    float yTR = luma709(float3(clamp(enhancedTex.sample(lin, uv + float2( 2.0 * ts.x, -2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h))));
                    float yBL = luma709(float3(clamp(enhancedTex.sample(lin, uv + float2(-2.0 * ts.x,  2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h))));
                    float yBR = luma709(float3(clamp(enhancedTex.sample(lin, uv + float2( 2.0 * ts.x,  2.0 * ts.y)).rgb, half3(0.0h), half3(1.0h))));
                    float sStr = (u.flags.x != 0) ? (u.splitParams.y * u.fineTune1.x) : 0.0;
                    float iStr = (u.flags.x != 0) ? (u.splitParams.z * u.fineTune1.x) : 0.0;
                    float ySharp = applyCASAndInkLuma(yC, yL, yR, yT, yB, yTL, yTR, yBL, yBR, sStr, iStr, u.fineTune1.y);
                    rgb = applyLumaDeltaLinearSafe(rgb, yC, ySharp);
                }
                if (u.flags.z != 0) {
                    rgb = applyColorStyle(rgb, u.flags.z, localLinLum, hasLocalLuma, float2(pos), u.formatFlags.w);
                }
                rgb = applyFineTune(rgb, u.fineTune0);
            }

            float3 e = rgbToHLG(rgb, u, localLinLum, hasLocalLuma, useOriginal);
            float luma = luma2020(e);
            sumChroma += float2((e.b - luma) / 1.8814, (e.r - luma) / 1.4746);
            count += 1.0;

            lumaOut.write(float4(round(clamp(64.0 + 876.0 * luma, 64.0, 940.0)) * 64.0 / 65535.0), pos);
        }
    }
    float2 chroma = sumChroma / max(count, 1.0);
    chromaOut.write(float4(round(clamp(512.0 + 896.0 * chroma, 64.0, 960.0)) * 64.0 / 65535.0, 0.0, 1.0), gid);
}

/// ArtCNN 2× Luma + Covariance Chroma + FIXED Deband + Anti-Ringing -> 10-bit BT.2020 HLG/DV8.4 P010 packer.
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
    float2 ts = u.texelSize.xy;
    bool hasLocalLuma = (u.curve.w > 0.5);
    bool hqChroma = (u.fineTune1.z > 0.5);
    float sStr = u.splitParams.y * u.fineTune1.x;
    float iStr = u.splitParams.z * u.fineTune1.x;
    float arStr = u.fineTune1.y;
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
                : sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, uv, srcSize, u.formatFlags, sStr, iStr, arStr, hqChroma);

            if (!useOriginal) {
                if (u.flags.y > 0) {
                    float2 pix = float2(pos);
                    float n1 = r2BlueNoise(pix, u.formatFlags.w);
                    float n2 = interleavedGradientNoise(pix + float2(0.0, float((u.formatFlags.w + 17) & 63) * 2.3));
                    float angle1 = 6.2831853 * n2;
                    float thScale = (u.flags.y == 1) ? 0.72 : ((u.flags.y >= 3) ? 1.38 : 1.0);
                    float r1 = 16.0 * (0.35 + 0.65 * n1);
                    float2 d1 = float2(cos(angle1), sin(angle1)) * r1 * ts;
                    float2 d1p = float2(-d1.y, d1.x);
                    rgb = blendDebandRound(
                        rgb,
                        sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, uv + d1, srcSize, u.formatFlags, 0, 0, 0, false),
                        sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, uv - d1, srcSize, u.formatFlags, 0, 0, 0, false),
                        sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, uv + d1p, srcSize, u.formatFlags, 0, 0, 0, false),
                        sampleArtCNNYUV(subpixelTex, yTex, cbcrTex, lin, uv - d1p, srcSize, u.formatFlags, 0, 0, 0, false),
                        0.022 * thScale
                    );
                }
                if (u.flags.z != 0) {
                    rgb = applyColorStyle(rgb, u.flags.z, localLinLum, hasLocalLuma, float2(pos), u.formatFlags.w);
                }
                rgb = applyFineTune(rgb, u.fineTune0);
            }

            float3 e = rgbToHLG(rgb, u, localLinLum, hasLocalLuma, useOriginal);
            float luma = luma2020(e);
            sumChroma += float2((e.b - luma) / 1.8814, (e.r - luma) / 1.4746);
            count += 1.0;

            lumaOut.write(float4(round(clamp(64.0 + 876.0 * luma, 64.0, 940.0)) * 64.0 / 65535.0), pos);
        }
    }
    float2 chroma = sumChroma / max(count, 1.0);
    chromaOut.write(float4(round(clamp(512.0 + 896.0 * chroma, 64.0, 960.0)) * 64.0 / 65535.0, 0.0, 1.0), gid);
}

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
    float2 ts = u.texelSize.xy;
    bool hasLocalLuma = (u.curve.w > 0.5);
    float sStr = u.splitParams.y * u.fineTune1.x;
    float iStr = u.splitParams.z * u.fineTune1.x;
    float arStr = u.fineTune1.y;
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
                : sampleArtCNNBGRA(subpixelTex, bgraTex, lin, uv, srcSize, sStr, iStr, arStr);

            if (!useOriginal) {
                if (u.flags.y > 0) {
                    float2 pix = float2(pos);
                    float n1 = r2BlueNoise(pix, u.formatFlags.w);
                    float n2 = interleavedGradientNoise(pix + float2(0.0, float((u.formatFlags.w + 17) & 63) * 2.3));
                    float angle1 = 6.2831853 * n2;
                    float thScale = (u.flags.y == 1) ? 0.72 : ((u.flags.y >= 3) ? 1.38 : 1.0);
                    float r1 = 16.0 * (0.35 + 0.65 * n1);
                    float2 d1 = float2(cos(angle1), sin(angle1)) * r1 * ts;
                    float2 d1p = float2(-d1.y, d1.x);
                    rgb = blendDebandRound(
                        rgb,
                        sampleArtCNNBGRA(subpixelTex, bgraTex, lin, uv + d1, srcSize, 0, 0, 0),
                        sampleArtCNNBGRA(subpixelTex, bgraTex, lin, uv - d1, srcSize, 0, 0, 0),
                        sampleArtCNNBGRA(subpixelTex, bgraTex, lin, uv + d1p, srcSize, 0, 0, 0),
                        sampleArtCNNBGRA(subpixelTex, bgraTex, lin, uv - d1p, srcSize, 0, 0, 0),
                        0.022 * thScale
                    );
                }
                if (u.flags.z != 0) {
                    rgb = applyColorStyle(rgb, u.flags.z, localLinLum, hasLocalLuma, float2(pos), u.formatFlags.w);
                }
                rgb = applyFineTune(rgb, u.fineTune0);
            }

            float3 e = rgbToHLG(rgb, u, localLinLum, hasLocalLuma, useOriginal);
            float luma = luma2020(e);
            sumChroma += float2((e.b - luma) / 1.8814, (e.r - luma) / 1.4746);
            count += 1.0;

            lumaOut.write(float4(round(clamp(64.0 + 876.0 * luma, 64.0, 940.0)) * 64.0 / 65535.0), pos);
        }
    }
    float2 chroma = sumChroma / max(count, 1.0);
    chromaOut.write(float4(round(clamp(512.0 + 896.0 * chroma, 64.0, 960.0)) * 64.0 / 65535.0, 0.0, 1.0), gid);
}
