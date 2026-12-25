#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

// Doki original Prism Tile Weave (圆角微晶格拼合) loading & reveal shaders.
// Rounded micro-crystal square tiles are evaluated on a shared centered grid so
// waiting lattice, tile-by-tile mosaic reveal and player first-frame shutters
// hand off cleanly with zero per-pixel grain.

namespace dokiPrism {

    // Fast deterministic hash (no sine, stable across GPU generations).
    float hash13(float3 p) {
        p = fract(p * 0.1031);
        p += dot(p, p.zyx + 31.32);
        return fract((p.x + p.y) * p.z);
    }

    float hash21(float2 p) {
        return hash13(float3(p, 4.7));
    }

    // Smooth 3D value noise.
    float valueNoise(float3 p) {
        float3 i = floor(p);
        float3 f = fract(p);
        f = f * f * (3.0 - 2.0 * f);

        float n000 = hash13(i + float3(0.0, 0.0, 0.0));
        float n100 = hash13(i + float3(1.0, 0.0, 0.0));
        float n010 = hash13(i + float3(0.0, 1.0, 0.0));
        float n110 = hash13(i + float3(1.0, 1.0, 0.0));
        float n001 = hash13(i + float3(0.0, 0.0, 1.0));
        float n101 = hash13(i + float3(1.0, 0.0, 1.0));
        float n011 = hash13(i + float3(0.0, 1.0, 1.0));
        float n111 = hash13(i + float3(1.0, 1.0, 1.0));

        float nx00 = mix(n000, n100, f.x);
        float nx10 = mix(n010, n110, f.x);
        float nx01 = mix(n001, n101, f.x);
        float nx11 = mix(n011, n111, f.x);
        float nxy0 = mix(nx00, nx10, f.y);
        float nxy1 = mix(nx01, nx11, f.y);
        return mix(nxy0, nxy1, f.z);
    }

    // 2-octave fBm in [0, 1].
    float fbm(float3 p) {
        float value = valueNoise(p) * 0.65;
        p = p * 2.03 + float3(11.7, 5.3, 8.1);
        value += valueNoise(p) * 0.35;
        return clamp(value, 0.0, 1.0);
    }

    // Signed distance to a centered rounded box.
    float sdRoundedBox(float2 p, float2 b, float r) {
        float radius = min(r, min(b.x, b.y));
        float2 q = abs(p) - b + float2(radius);
        return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - radius;
    }

    // Soft edge vignette plus optional bottom foot fade (lower 30%).
    // Full-bleed top hero/detail stages (`footFade > 0.5`) keep full lattice
    // brightness all the way up to `uv.y = 0` so the status bar / Dynamic Island
    // band never looks hollowed out, while non-footFade stages keep four-sided vignette.
    float edgeFade(float2 c, float2 size, float footFade) {
        float2 safeSize = max(size, float2(1.0));
        float2 uv = clamp(c / safeSize, 0.0, 1.0);
        float footWeight = clamp(footFade, 0.0, 1.0);
        float sideDist = min(uv.x, 1.0 - uv.x);
        float verticalDist = mix(min(uv.y, 1.0 - uv.y), 1.0 - uv.y, footWeight);
        float nearEdge = min(sideDist, verticalDist);
        float vignette = 0.55 + 0.45 * smoothstep(0.0, 0.18, nearEdge);
        float foot = 1.0 - smoothstep(0.52, 0.94, uv.y);
        float fade = vignette * mix(1.0, foot, footWeight);
        return clamp(fade, 0.0, 1.0);
    }

    // Soft organic tile wave stagger in [0.0, 0.42]:
    // radial (0.68) + top-left -> bottom-right diagonal (0.20) + hash (0.12).
    float waveDelay(float2 cellCenter, float2 size, float cellHash) {
        float2 safeSize = max(size, float2(1.0));
        float2 uv = cellCenter / safeSize;
        float radial = clamp(length(uv - float2(0.5)) / 0.70710678, 0.0, 1.0);
        float diagonal = clamp((uv.x + uv.y) * 0.5, 0.0, 1.0);
        float mixed = radial * 0.68 + diagonal * 0.20 + clamp(cellHash, 0.0, 1.0) * 0.12;
        return clamp(mixed, 0.0, 1.0) * 0.42;
    }

    // Breathing level shared by lattice, weave reveal and tile ink.
    float tileLevel(float2 cell, float time) {
        return smoothstep(0.24, 0.78, fbm(float3(cell.x * 0.16, cell.y * 0.16, time * 0.44)));
    }

    half3 latticeInk(float v, float dark, float accentR, float accentG, float accentB) {
        half3 accent = half3(
            half(clamp(accentR, 0.0, 1.0)),
            half(clamp(accentG, 0.0, 1.0)),
            half(clamp(accentB, 0.0, 1.0))
        );
        float clampedDark = clamp(dark, 0.0, 1.0);
        half3 darkInk = half3(0.92, 0.95, 1.0);
        half3 lightInk = half3(0.20, 0.24, 0.34);
        half3 baseInk = mix(lightInk, darkInk, half(clampedDark));
        float darkBlend = mix(0.04, 0.18, clamp(v, 0.0, 1.0));
        float lightBlend = mix(0.04, 0.20, clamp(v, 0.0, 1.0));
        float accentBlend = mix(lightBlend, darkBlend, clampedDark);
        return mix(baseInk, accent, half(accentBlend));
    }

    float2 gridOrigin(float2 size, float pitch) {
        float2 grid = max(float2(1.0), round(size / pitch));
        return (size - (grid - float2(1.0)) * pitch) * 0.5;
    }

    half3 groundColor(float dark) {
        return mix(half3(0.898, 0.914, 0.941), half3(0.062, 0.068, 0.086), half(clamp(dark, 0.0, 1.0)));
    }

}

[[ stitchable ]] half4 dokiPrismLattice(
    float2 position,
    half4 color,
    float2 size,
    float time,
    float pitch,
    float darkMode,
    float footFade,
    float accentR,
    float accentG,
    float accentB,
    float pixel
) {
    (void)color;
    float2 safeSize = max(size, float2(1.0));
    float p = max(pitch, 8.0);
    float dark = clamp(darkMode, 0.0, 1.0);
    float aa = max(pixel, 0.5);

    float2 origin = dokiPrism::gridOrigin(safeSize, p);
    float2 baseCell = round((position - origin) / p);

    half3 accumulatedInk = half3(0.0);
    float accumulatedAlpha = 0.0;

    // Evaluate the cell and its 8 neighbours so soft halos cross cell
    // boundaries without clipping.
    for (int dy = -1; dy <= 1; ++dy) {
        for (int dx = -1; dx <= 1; ++dx) {
            float2 cell = baseCell + float2(float(dx), float(dy));
            float2 center = origin + cell * p;
            float v = dokiPrism::tileLevel(cell, time);
            float halfSize = mix(0.055, 0.165, v) * p;
            float radius = halfSize * 0.38;
            float d = dokiPrism::sdRoundedBox(position - center, float2(halfSize), radius);

            float fill = clamp(-d / aa + 0.5, 0.0, 1.0);
            float rimDistance = abs(d) / max(aa * 1.7, 0.8);
            float rim = exp(-rimDistance * rimDistance);
            float halo = exp(-(d * d) / (0.14 * p * p)) * v * v;
            float bodyAlpha = fill * mix(0.06, 0.34, v);
            float rimAlpha = rim * mix(0.02, 0.12, v);
            float haloAlpha = halo * 0.09;
            float cellAlpha = clamp(bodyAlpha + rimAlpha + haloAlpha, 0.0, 1.0);

            if (cellAlpha > 0.0005) {
                half3 ink = dokiPrism::latticeInk(v, dark, accentR, accentG, accentB);
                ink += half3(1.0, 0.99, 1.0) * half(rim * 0.10 * (0.4 + 0.6 * v));
                accumulatedInk += ink * half(cellAlpha);
                accumulatedAlpha += cellAlpha;
            }
        }
    }

    if (accumulatedAlpha <= 0.0005) {
        return half4(0.0);
    }

    half3 ink = accumulatedInk / half(max(accumulatedAlpha, 0.0001));
    ink = clamp(ink, half3(0.0), half3(1.0));
    float alpha = clamp(accumulatedAlpha, 0.0, 1.0);
    alpha *= dokiPrism::edgeFade(position, safeSize, footFade);
    return half4(ink * half(alpha), half(alpha));
}

[[ stitchable ]] half4 dokiPrismWeaveReveal(
    float2 position,
    SwiftUI::Layer layer,
    float2 size,
    float progress,
    float linear,
    float pitch,
    float darkMode,
    float footFade,
    float pixel,
    float time,
    float accentR,
    float accentG,
    float accentB
) {
    float lin = clamp(linear, 0.0, 1.0);
    if (lin >= 0.999) {
        return layer.sample(position);
    }

    float2 safeSize = max(size, float2(1.0));
    float p = max(pitch, 8.0);
    float prog = clamp(progress, 0.0, 1.0);
    float dark = clamp(darkMode, 0.0, 1.0);
    float aa = max(pixel, 0.5);
    const float pi = 3.14159265358979323846;
    float2 uv = clamp(position / safeSize, 0.0, 1.0);
    float footMask = mix(1.0, 1.0 - smoothstep(0.66, 1.0, uv.y), clamp(footFade, 0.0, 1.0));

    // Optical settle zoom: 1.045 -> 1.0 around the centre.
    float scale = 1.0 + 0.045 * (1.0 - prog);
    float2 mid = safeSize * 0.5;
    float2 samplePosition = mid + (position - mid) / scale;

    float2 origin = dokiPrism::gridOrigin(safeSize, p);
    float2 cell = round((position - origin) / p);
    float2 center = origin + cell * p;

    float delay = dokiPrism::waveDelay(center, safeSize, dokiPrism::hash21(cell));
    float tileT = clamp((lin - delay) / 0.58, 0.0, 1.0);
    float v = dokiPrism::tileLevel(cell, time);

    // 4-tap average of the arriving artwork over this tile cell.
    float2 quarter = float2(0.25 * p);
    float2 uvA = center + float2(-quarter.x, -quarter.y);
    float2 uvB = center + float2(quarter.x, -quarter.y);
    float2 uvC = center + float2(-quarter.x, quarter.y);
    float2 uvD = center + float2(quarter.x, quarter.y);
    half4 cellSample = (
        layer.sample(mid + (uvA - mid) / scale)
        + layer.sample(mid + (uvB - mid) / scale)
        + layer.sample(mid + (uvC - mid) / scale)
        + layer.sample(mid + (uvD - mid) / scale)
    ) * 0.25;

    half3 ground = dokiPrism::groundColor(dark);
    float focus = smoothstep(0.42, 1.0, tileT);
    half groundAlpha = half(footMask * (1.0 - focus));

    float colorMix = smoothstep(0.0, 0.36, tileT);
    half3 crystalColor = dokiPrism::latticeInk(v, dark, accentR, accentG, accentB);
    half4 crystalPremul = half4(crystalColor * half(footMask), half(footMask));
    half4 tilePremul = mix(crystalPremul, cellSample, half(colorMix));

    float grow = smoothstep(0.0, 0.62, tileT);
    float initialHalf = mix(0.055, 0.165, v) * p;
    float halfSize = mix(initialHalf, 0.506 * p, grow);
    float radius = halfSize * 0.38 * (1.0 - grow);
    float d = dokiPrism::sdRoundedBox(position - center, float2(halfSize), radius);
    float fill = clamp(-d / aa + 0.5, 0.0, 1.0);
    float rimDistance = abs(d) / max(aa * 1.7, 0.8);
    float rim = exp(-rimDistance * rimDistance);
    float halo = exp(-(d * d) / (0.14 * p * p)) * v * v * (1.0 - grow);
    float startStrength = mix(0.06, 0.34, v) * dokiPrism::edgeFade(center, safeSize, clamp(footFade, 0.0, 1.0));
    float strength = mix(startStrength, 1.0, grow);
    float tileAlpha = clamp(fill * strength + rim * 0.12 * (1.0 - grow * 0.65) + halo * 0.08, 0.0, 1.0);
    half4 groundPremul = half4(ground * groundAlpha, groundAlpha);
    half4 mosaic = tilePremul * half(tileAlpha) + groundPremul * (1.0h - tilePremul.a * half(tileAlpha));

    // Blend the stitched mosaic into the sharp artwork with a gentle 5-tap
    // optical blur whose radius shrinks as focus settles.
    float blurShrink = 1.0 - focus;
    float blurRadius = min(safeSize.x, safeSize.y) * 0.022 * blurShrink * blurShrink;
    half4 sharp = layer.sample(samplePosition);
    half4 blurred = sharp * 0.40h;
    blurred += layer.sample(samplePosition + float2(blurRadius, 0.0)) * 0.15h;
    blurred += layer.sample(samplePosition - float2(blurRadius, 0.0)) * 0.15h;
    blurred += layer.sample(samplePosition + float2(0.0, blurRadius)) * 0.15h;
    blurred += layer.sample(samplePosition - float2(0.0, blurRadius)) * 0.15h;
    half4 composed = mix(mosaic, blurred, half(focus));

    // Restrained Prism Seam Glint on the active stitching frontier.
    if (tileT > 0.18 && tileT < 0.70) {
        float frontier = sin(clamp((tileT - 0.18) / 0.50, 0.0, 1.0) * pi);
        float glintRimDistance = abs(d) / max(aa * 1.8, 1.0);
        float glintRim = exp(-glintRimDistance * glintRimDistance);
        float glintStrength = min(0.22, frontier * glintRim * 0.22) * float(composed.a) * footMask;
        half3 glintColor = mix(half3(1.0, 0.985, 0.97), half3(0.984, 0.68, 0.78), 0.30h);
        half3 glint = glintColor * half(glintStrength);
        half3 screened = 1.0h - (1.0h - composed.rgb) * (1.0h - glint);
        composed = half4(clamp(screened, half3(0.0h), composed.a), composed.a);
    }

    half alpha = clamp(composed.a, 0.0h, 1.0h);
    half3 rgb = clamp(composed.rgb, half3(0.0h), half3(1.0h));
    rgb = min(rgb, half3(alpha));
    return half4(rgb, alpha);
}

[[ stitchable ]] half4 dokiPrismLeave(
    float2 position,
    SwiftUI::Layer layer,
    float2 size,
    float progress,
    float linear,
    float pitch,
    float pixel
) {
    float lin = clamp(linear, 0.0, 1.0);
    if (lin <= 0.001) {
        return layer.sample(position);
    }
    if (lin >= 0.999) {
        return half4(0.0);
    }

    (void)progress;
    float2 safeSize = max(size, float2(1.0));
    float p = max(pitch, 8.0);
    float aa = max(pixel, 0.5);

    float2 origin = dokiPrism::gridOrigin(safeSize, p);
    float2 cell = round((position - origin) / p);
    float2 center = origin + cell * p;
    float hash = dokiPrism::hash21(cell);
    float delay = min(0.44, dokiPrism::waveDelay(center, safeSize, hash) * (0.44 / 0.42));
    float tileT = clamp((lin - delay) / 0.56, 0.0, 1.0);

    float shrink = smoothstep(0.0, 1.0, tileT);
    float halfSize = 0.51 * p * (1.0 - shrink);
    float cornerMix = smoothstep(0.05, 0.75, tileT);
    float radius = min(halfSize, halfSize * 0.58 * cornerMix);
    float d = dokiPrism::sdRoundedBox(position - center, float2(halfSize), radius);
    float mask = clamp(-d / aa + 0.5, 0.0, 1.0);

    half4 base = layer.sample(position) * half(mask);
    float edgeFade = smoothstep(0.04, 0.22, tileT) * (1.0 - smoothstep(0.72, 1.0, tileT));
    float rim = 1.0 - smoothstep(0.0, 1.6, abs(d));
    float rimStrength = (tileT > 0.02 && tileT < 0.995) ? 0.24 * edgeFade * rim : 0.0;
    half edgeAlpha = half(rimStrength);
    base.rgb = clamp(base.rgb + half3(edgeAlpha), half3(0.0), half3(1.0));
    base.a = clamp(base.a + edgeAlpha, 0.0h, 1.0h);
    base.rgb = min(base.rgb, half3(base.a));
    return base;
}

[[ stitchable ]] half4 dokiPrismMiniBadge(
    float2 position,
    half4 color,
    float2 size,
    float time,
    float darkMode,
    float pixel
) {
    (void)color;
    float2 safeSize = max(size, float2(1.0));
    float minSide = min(safeSize.x, safeSize.y);
    float p = max(minSide * 0.23, 1.0);
    float aa = max(pixel * 0.9, 0.25);
    float2 mid = safeSize * 0.5;
    float2 origin = mid - float2(1.5 * p);
    float dark = clamp(darkMode, 0.0, 1.0);

    half3 ink = mix(half3(0.18, 0.21, 0.29), half3(0.98, 0.99, 1.0), half(dark));
    half3 accumulatedInk = half3(0.0);
    float accumulatedAlpha = 0.0;

    for (int row = 0; row < 4; ++row) {
        for (int col = 0; col < 4; ++col) {
            float2 cell = float2(float(col), float(row));
            float2 center = origin + cell * p;
            float diag = (cell.x + cell.y) / 6.0;
            float2 rel = (cell - float2(1.5)) / 1.5;
            float radial = clamp(length(rel) / 1.41421356, 0.0, 1.0);
            float hash = dokiPrism::hash21(cell + float2(9.1, 3.7));
            float phase = diag * 0.65 + radial * 0.35;
            float breath = 0.5 + 0.5 * sin(time * 3.6 - phase * 5.2 + hash * 0.35);
            float v = smoothstep(0.12, 0.88, breath);
            float halfSize = mix(0.08, 0.31, v) * p;
            float radius = halfSize * 0.36;
            float d = dokiPrism::sdRoundedBox(position - center, float2(halfSize), radius);
            float fill = clamp(-d / aa + 0.5, 0.0, 1.0);
            float rimDistance = abs(d) / max(aa * 1.4, 0.45);
            float rim = exp(-rimDistance * rimDistance);
            float halo = exp(-(d * d) / (0.14 * p * p)) * v * v;
            float bodyAlpha = fill * mix(0.14, 1.0, v);
            float cellAlpha = clamp(bodyAlpha + rim * (0.04 + 0.14 * v) + halo * 0.12, 0.0, 1.0);
            if (cellAlpha > 0.0005) {
                accumulatedInk += ink * half(cellAlpha);
                accumulatedAlpha += cellAlpha;
            }
        }
    }

    float circleDistance = length(position - mid) - minSide * 0.5;
    float circleMask = clamp(-circleDistance / aa + 0.5, 0.0, 1.0);
    float alpha = clamp(accumulatedAlpha, 0.0, 1.0) * circleMask;
    if (alpha <= 0.0005) {
        return half4(0.0);
    }

    half3 finalInk = accumulatedInk / half(max(accumulatedAlpha, 0.0001));
    finalInk = clamp(finalInk, half3(0.0), half3(1.0));
    return half4(finalInk * half(alpha), half(alpha));
}
