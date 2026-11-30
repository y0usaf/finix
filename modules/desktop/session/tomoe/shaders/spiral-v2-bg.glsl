#define PI 3.14159265359
#define TAU 6.28318530718

float D(int i) { return iData[i >> 2][i & 3]; }

float hash11(float p) {
    p = fract(p * 0.1031);
    p *= p + 33.33;
    p *= p + p;
    return fract(p);
}

float hash21(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

vec2 hash22(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.xx + p3.yz) * p3.zy);
}

float noise2(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
               mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm(vec2 p) {
    float v = 0.0;
    float a = 0.5;
    mat2 m = mat2(0.80, -0.60, 0.60, 0.80);
    for (int i = 0; i < 4; i++) {
        v += a * noise2(p);
        p = m * p * 2.03 + vec2(17.1, 9.3);
        a *= 0.5;
    }
    return v;
}

mat2 rot2(float a) {
    float c = cos(a), s = sin(a);
    return mat2(c, -s, s, c);
}

vec3 renderCosmicVoid(vec2 px) {
    vec2 uv = px / max(iResolution.xy, vec2(1.0));
    float rC = length((uv - vec2(0.46, 0.54)) * vec2(1.15, 1.0));
    vec3 baseVoid = mix(vec3(0.0046, 0.0032, 0.0215), vec3(0.0020, 0.0014, 0.0110), smoothstep(0.0, 1.15, rC));

    float n1 = fbm(uv * vec2(3.2, 2.1) + vec2(1.4, -0.8));
    float n2 = fbm(uv * vec2(5.8, 4.4) + vec2(n1 * 1.2, -iTime * 0.012));
    vec3 indigoCloud = vec3(0.0085, 0.0045, 0.028) * smoothstep(0.42, 0.86, n1) * 0.65;
    vec3 plumCloud = vec3(0.0110, 0.0035, 0.020) * smoothstep(0.50, 0.88, n2) * 0.40;
    vec3 col = baseVoid + indigoCloud + plumCloud;

    vec2 starCell = floor(px * 0.26);
    vec2 starLocal = fract(px * 0.26) - 0.5;
    float sh = hash21(starCell + 19.7);
    if (sh > 0.968) {
        vec2 j = (hash22(starCell + 4.1) - 0.5) * 0.65;
        float sd = length(starLocal - j);
        float tw = 0.72 + 0.28 * sin(iTime * (1.8 + 3.0 * fract(sh * 91.3)) + sh * 40.0);
        float bright = exp(-sd * sd * 44.0) * tw * mix(0.18, 0.72, fract(sh * 43.1));
        vec3 sCol = mix(vec3(0.75, 0.82, 1.12), vec3(1.05, 0.92, 0.75), step(0.76, fract(sh * 17.3)));
        col += sCol * bright;
    }
    return col;
}

vec3 evalGalaxyLayer(vec2 px, float cellSize, float seed, float density, float minR, float maxR, float brightness) {
    vec2 gUV = px / cellSize;
    vec2 baseCell = floor(gUV);
    vec3 acc = vec3(0.0);

    for (int oy = -1; oy <= 1; oy++) {
        for (int ox = -1; ox <= 1; ox++) {
            vec2 cell = baseCell + vec2(float(ox), float(oy));
            float h0 = hash21(cell + seed * 31.7);
            if (h0 > density) continue;

            vec2 jitter = hash22(cell + seed * 71.3 + 5.1);
            vec2 center = (cell + 0.14 + jitter * 0.72) * cellSize;
            vec2 d = px - center;

            float h1 = hash21(cell + seed * 113.1 + 11.7);
            float h2 = hash21(cell + seed * 173.9 + 23.4);
            float h3 = hash21(cell + seed * 227.3 + 3.9);
            float h4 = hash21(cell + seed * 293.7 + 9.2);

            float rad = mix(minR, maxR, pow(h1, 1.60));
            float bound = rad * 1.55;
            if (dot(d, d) > bound * bound) continue;

            float ang = h2 * TAU;
            float incl = mix(0.15, 0.54, pow(h3, 1.2));
            float hand = (h4 > 0.5) ? 1.0 : -1.0;

            vec2 rp = rot2(ang) * d;
            vec2 dp = vec2(rp.x, rp.y / incl);
            float r = length(dp) / rad;
            if (r > 1.48) continue;

            float theta = atan(dp.y, dp.x);
            float spin = iTime * (0.14 + 0.18 * h4) * hand;
            float spiral = 0.5 + 0.5 * cos(2.0 * theta - log(r + 0.045) * (3.5 + 2.2 * h2) * hand + spin);
            float clump = 0.58 + 0.42 * noise2(dp * (0.11 / max(rad * 0.025, 0.35)) + cell * 3.7);

            float disc = exp(-r * 2.85) * (0.24 + 0.76 * pow(spiral, 1.55) * clump);
            float core = exp(-r * r * 28.0) * 1.65 + exp(-r * 7.2) * 0.60;
            float halo = exp(-r * 1.70) * 0.10;
            float eqStreak = exp(-abs(rp.y) / max(rad * incl * 0.20, 1.1)) * exp(-abs(rp.x) / (rad * 0.78)) * (1.0 - incl) * 0.42;

            vec3 tintCore = mix(vec3(1.15, 1.06, 1.20), vec3(1.25, 1.10, 0.82), smoothstep(0.72, 0.95, h4));
            vec3 tintArm = mix(vec3(0.45, 0.48, 0.88), vec3(0.68, 0.58, 0.92), h3);
            if (h4 > 0.82) tintArm = vec3(0.78, 0.68, 0.48);
            if (h4 < 0.18) tintArm = vec3(0.42, 0.64, 0.96);

            float lumScale = brightness * mix(0.36, 1.18, h1 * h1);
            acc += (tintCore * (core + eqStreak * 0.6) + tintArm * (disc + halo + eqStreak * 0.4)) * lumScale;
        }
    }
    return acc;
}

vec3 renderGalaxySea(vec2 px, float surge) {
    vec3 g = vec3(0.0);
    g += evalGalaxyLayer(px, 225.0, 1.0, 0.62, 24.0, 66.0, 0.82);
    g += evalGalaxyLayer(px + vec2(93.0, 41.0), 134.0, 2.0, 0.56, 12.0, 34.0, 0.64);
    g += evalGalaxyLayer(px + vec2(37.0, 117.0), 78.0, 3.0, 0.46, 5.5, 16.0, 0.46);
    return g * (1.0 + 0.12 * surge);
}

vec3 renderHeroGalaxy(vec2 px, vec4 rect, float surge, float voice) {
    vec2 hs = (rect.zw - rect.xy) * 0.5;
    vec2 gCenter = vec2(mix(rect.x, rect.z, 0.46), min(rect.w + 88.0, iResolution.y - 14.0));

    vec2 rel = px - gCenter;
    vec2 rp = rot2(-0.042) * rel;

    float rx = max(hs.x * 1.48, 490.0) * (1.0 + 0.10 * surge + 0.06 * voice);
    float ry = mix(42.0, 56.0, surge) + 8.0 * voice;

    vec2 dp = vec2(rp.x / rx, rp.y / ry);
    float r = length(dp);
    if (r > 2.15) return vec3(0.0);

    float theta = atan(dp.y, dp.x);
    float spin = iTime * (0.45 + 0.55 * surge + 0.40 * voice);
    float arm2 = 0.5 + 0.5 * cos(2.0 * theta - log(r + 0.03) * 4.5 + spin);
    float arm4 = 0.5 + 0.5 * cos(4.0 * theta - log(r + 0.04) * 6.5 + spin * 1.2);
    float dust = 0.55 + 0.45 * fbm(dp * 4.4 + vec2(iTime * 0.10, -iTime * 0.07));

    float disc = exp(-r * 2.45) * (0.30 + 0.70 * pow(arm2, 1.4) * dust + 0.22 * arm4);
    float outerHalo = exp(-r * 1.35) * 0.16;
    float core = exp(-r * r * 24.0) * (2.25 + 0.85 * surge + 0.50 * voice) + exp(-r * 6.0) * (0.72 + 0.32 * surge);

    float eqPlane = exp(-abs(rp.y) / (5.5 + 2.5 * surge)) * exp(-abs(rp.x) / (rx * 0.82)) * (1.30 + 0.45 * surge);
    float upMist = exp(-max(-rp.y, 0.0) / 72.0) * step(rp.y, 10.0) * exp(-abs(rp.x) / (rx * 0.55)) * (0.11 + 0.12 * surge);

    vec3 coreCol = mix(vec3(1.12, 0.96, 1.32), vec3(0.88, 1.18, 1.34), voice * 0.40);
    vec3 armCol = mix(vec3(0.32, 0.36, 0.96), vec3(0.20, 0.68, 1.05), surge * 0.28 + voice * 0.30);
    vec3 haloCol = vec3(0.14, 0.10, 0.44);
    vec3 mistCol = mix(vec3(0.16, 0.22, 0.62), vec3(0.10, 0.62, 0.68), surge * 0.40 + voice * 0.35);

    return coreCol * core + armCol * (disc * (0.85 + 0.28 * surge) + eqPlane * 0.72) + haloCol * outerHalo + mistCol * upMist;
}

float capeBroadMantleSD(vec2 q, vec2 hs, float amp, float tShift) {
    float xStart = -hs.x * 0.35;
    float xSpan = hs.x * 1.35 + mix(620.0, 1020.0, clamp((amp - 0.72) / 0.60, 0.0, 1.0));
    float u = (q.x - xStart) / max(xSpan, 1.0);
    if (u < -0.05 || u > 1.15) return 999.0;

    float uc = clamp(u, 0.0, 1.10);
    float t = iTime + tShift;
    float w1 = sin(uc * 4.2 - t * 2.5);
    float w2 = sin(uc * 8.6 - t * 4.2 + 1.1);

    float yTop = -hs.y * 0.90 - (48.0 + 72.0 * amp) * sin(uc * PI * 0.85) - 75.0 * amp * pow(uc, 1.45)
               + (26.0 * w1 + 12.0 * w2) * smoothstep(0.06, 0.60, uc) * amp;

    float yBotBase = mix(hs.y * 0.88, hs.y * 0.05, pow(uc, 1.45));
    float swell = 115.0 * amp * sin(uc * PI * 0.88);
    float notch1 = 88.0 * amp * exp(-pow((uc - 0.46) / 0.075, 2.0));
    float notch2 = 112.0 * amp * exp(-pow((uc - 0.72) / 0.085, 2.0));
    float notch3 = 74.0 * amp * exp(-pow((uc - 0.90) / 0.068, 2.0));
    float yBot = yBotBase + swell * (1.0 - uc * 0.42) - notch1 - notch2 - notch3 + 22.0 * sin(uc * 5.4 - t * 2.9 + 0.6) * amp;

    float tipPinch = smoothstep(1.06, 0.82, uc);
    float midY = 0.5 * (yTop + yBot);
    float halfH = max(0.5 * (yBot - yTop) * tipPinch, 0.0);

    float dY = abs(q.y - midY) - halfH;
    float dX = max(xStart - q.x, q.x - (xStart + xSpan * 1.05));
    return max(dY, dX);
}

float capeLeftWhipSD(vec2 q, vec2 hs, float amp, float tShift) {
    float xSpan = hs.x + mix(420.0, 740.0, clamp((amp - 0.72) / 0.60, 0.0, 1.0));
    float u = -q.x / max(xSpan, 1.0);
    if (u < -0.05 || u > 1.12) return 999.0;

    float uc = clamp(u, 0.0, 1.06);
    float t = iTime + tShift;

    float spine = hs.y * 0.14 + hs.y * 0.24 * sin(uc * 2.65) - (hs.y * 0.66 + 98.0 * amp) * pow(max(uc - 0.38, 0.0), 1.55)
                + (28.0 * sin(uc * 6.0 - t * 3.1) + 12.0 * cos(uc * 10.5 - t * 4.8)) * smoothstep(0.15, 0.80, uc) * amp;

    float halfH = mix(hs.y * 0.62 * amp, 44.0 * amp, smoothstep(0.0, 0.62, uc));
    halfH *= (1.0 + 0.24 * exp(-pow((uc - 0.58) / 0.14, 2.0)));
    halfH *= smoothstep(1.03, 0.70, uc);

    float dMain = abs(q.y - spine) - halfH;

    float spur1U = (uc - 0.50) / 0.15;
    float dSpur1 = 999.0;
    if (abs(spur1U) < 1.2) {
        float sy = spine - halfH * 0.82 - 72.0 * amp * max(0.0, 1.0 - abs(spur1U - 0.18));
        float sh = 22.0 * amp * max(0.0, 1.0 - abs(spur1U));
        dSpur1 = abs(q.y - sy) - sh;
    }

    float spur2U = (uc - 0.76) / 0.13;
    float dSpur2 = 999.0;
    if (abs(spur2U) < 1.2) {
        float sy = spine - halfH * 0.68 - 58.0 * amp * max(0.0, 1.0 - abs(spur2U - 0.22));
        float sh = 16.0 * amp * max(0.0, 1.0 - abs(spur2U));
        dSpur2 = abs(q.y - sy) - sh;
    }

    float dWhip = min(dMain, min(dSpur1, dSpur2));
    float dX = max(q.x - hs.x * 0.2, -q.x - xSpan * 1.03);
    return max(dWhip, dX);
}

float capeCollarSD(vec2 q, vec2 hs, float amp) {
    float dL = 999.0;
    vec2 p1 = vec2(q.x - hs.x * 0.42, q.y + hs.y * 0.94);
    vec2 r1 = rot2(-0.46) * p1;
    float w1 = max(0.0, (86.0 * amp) * (1.0 - smoothstep(-15.0, 195.0 * amp, r1.x)));
    if (r1.x > -45.0 && r1.x < 205.0 * amp) {
        dL = abs(r1.y - 16.0 * sin(r1.x * 0.025 - iTime * 2.6)) - w1 * 0.50;
    }

    vec2 p2 = vec2(q.x + hs.x * 0.40, q.y + hs.y * 0.92);
    vec2 r2 = rot2(0.54) * p2;
    float w2 = max(0.0, (74.0 * amp) * (1.0 - smoothstep(-15.0, 165.0 * amp, -r2.x)));
    float dR = 999.0;
    if (-r2.x > -45.0 && -r2.x < 175.0 * amp) {
        dR = abs(r2.y - 14.0 * sin(-r2.x * 0.028 - iTime * 2.4)) - w2 * 0.46;
    }
    return min(dL, dR);
}

float capeShardsSD(vec2 q, vec2 hs, float amp) {
    float dBest = 999.0;
    float leftTipX = -(hs.x + mix(420.0, 740.0, clamp((amp - 0.72) / 0.60, 0.0, 1.0)));
    float rightTipX = hs.x + mix(560.0, 900.0, clamp((amp - 0.72) / 0.60, 0.0, 1.0));

    for (int i = 0; i < 8; i++) {
        float fi = float(i);
        float h0 = hash11(fi * 19.31 + 2.7);
        float h1 = hash11(fi * 43.17 + 8.1);
        float h2 = hash11(fi * 71.53 + 4.3);
        float drift = fract(h0 + iTime * (0.14 + 0.12 * h1));

        vec2 sc;
        float ang;
        if (i < 4) {
            sc = vec2(leftTipX * (0.72 + 0.34 * h1) - drift * 120.0, -hs.y * (0.05 + 0.52 * h2) - drift * 65.0);
            ang = -0.62 + (h2 - 0.5) * 0.7;
        } else {
            sc = vec2(rightTipX * (0.56 + 0.38 * h1) + drift * 110.0, -hs.y * (0.45 + 0.50 * h2) + (h0 - 0.5) * 280.0 - drift * 45.0);
            ang = -0.32 + (h2 - 0.5) * 0.8;
        }

        vec2 lp = rot2(ang) * (q - sc);
        float len = mix(26.0, 68.0, h2) * amp * (1.0 - drift * 0.40);
        float thk = mix(5.0, 12.0, h1) * amp * (1.0 - abs(lp.x) / max(len, 1.0));
        if (abs(lp.x) < len) {
            float d = abs(lp.y - 5.5 * sin(lp.x * 0.08)) - max(thk, 0.0);
            dBest = min(dBest, d);
        }
    }
    return dBest;
}

void drawCrimsonCape(vec2 px, vec4 rect, float surge, float voice, inout vec3 col) {
    vec2 c = (rect.xy + rect.zw) * 0.5;
    vec2 hs = (rect.zw - rect.xy) * 0.5;
    float capeDir = (c.x > iResolution.x * 0.58) ? -1.0 : 1.0;

    vec2 q = vec2((px.x - c.x) * capeDir, px.y - c.y);
    float amp = mix(0.76, 1.18, surge) + 0.12 * voice;

    float dBack = min(capeBroadMantleSD(q + vec2(-18.0, -38.0), hs, amp * 1.03, 0.60),
                      capeLeftWhipSD(q + vec2(16.0, -28.0), hs, amp * 0.98, 0.50));

    float dFront = min(min(capeBroadMantleSD(q, hs, amp, 0.0), capeLeftWhipSD(q, hs, amp, 0.0)), capeCollarSD(q, hs, amp));
    float dShard = capeShardsSD(q, hs, amp);
    float dAll = min(min(dBack, dFront), dShard);

    float redHalo = exp(-max(dAll, 0.0) * 0.022) * mix(0.14, 0.28, surge);
    col += vec3(0.42, 0.025, 0.068) * redHalo;

    float mBack = 1.0 - smoothstep(-1.3, 1.3, dBack);
    if (mBack > 0.005) {
        float foldB = fbm(q * 0.0075 + vec2(-iTime * 0.55, 2.3));
        vec3 backCol = mix(vec3(0.19, 0.010, 0.036), vec3(0.38, 0.022, 0.064), smoothstep(0.46, 0.52, foldB));
        col = mix(col, backCol, mBack * 0.97);
    }

    float mFront = 1.0 - smoothstep(-1.1, 1.1, dFront);
    float mShard = 1.0 - smoothstep(-1.1, 1.1, dShard);
    float mMain = max(mFront, mShard);

    if (mMain > 0.005) {
        vec2 flowUV = vec2(q.x * 0.0050 - iTime * (0.40 + 0.35 * surge), q.y * 0.0065 + sin(q.x * 0.0038) * 0.55);
        float clothWave = sin(q.y * 0.015 + q.x * 0.0065 - iTime * 2.2 + fbm(flowUV * 2.1) * 3.0);
        float edgeDepth = clamp(-dFront / 95.0, 0.0, 1.0);

        vec3 darkFold = vec3(0.28, 0.015, 0.050);
        vec3 midCrimson = vec3(0.56, 0.034, 0.088);
        vec3 mainCoral = vec3(1.18, 0.088, 0.185) * (1.0 + 0.10 * surge);
        vec3 hotRim = vec3(1.52, 0.165, 0.275) * (1.0 + 0.12 * surge);

        float shadowBand = smoothstep(-0.20, -0.12, clothWave) * (1.0 - smoothstep(0.46, 0.54, clothWave));
        float deepFold = smoothstep(0.56, 0.64, clothWave) * smoothstep(0.18, 0.72, edgeDepth);
        float rimCrest = (1.0 - smoothstep(3.0, 18.0, -dFront)) * smoothstep(0.30, -0.55, q.y / max(hs.y, 1.0));
        float brightFold = smoothstep(-0.78, -0.70, clothWave) * smoothstep(0.45, -0.45, q.y / max(hs.y, 1.0));

        vec3 capeCol = mainCoral;
        capeCol = mix(capeCol, midCrimson, shadowBand * 0.58);
        capeCol = mix(capeCol, darkFold, deepFold * 0.84);
        capeCol = mix(capeCol, hotRim, clamp(rimCrest * 0.78 + brightFold * 0.48, 0.0, 1.0));

        float tearNoise = fbm(q * 0.019 + vec2(-iTime * 0.9, 4.7));
        float nearOuter = smoothstep(82.0, 10.0, -dFront) * smoothstep(hs.x * 0.72, hs.x * 1.45, abs(q.x));
        float voidCut = smoothstep(0.69, 0.73, tearNoise) * nearOuter * mFront;

        float boltField = abs(sin((q.y * 0.030 - q.x * 0.013) + fbm(q * 0.024 + iTime * 1.3) * 4.6));
        float boltMask = (1.0 - smoothstep(0.022, 0.056, boltField)) * smoothstep(hs.x * 0.55, hs.x * 1.15, q.x)
                       * smoothstep(0.42, 0.78, fbm(q * 0.011 - iTime * 0.6)) * (0.35 + 0.65 * surge) * mFront;
        capeCol = mix(capeCol, vec3(0.36, 1.65, 1.55), boltMask * 0.90);

        col = mix(col, capeCol, mMain * (1.0 - voidCut * 0.92));
    }
}

float sdKaminaChev(vec2 p) {
    vec2 q = vec2(abs(p.x), p.y);
    float d1 = abs(q.y - q.x * 0.52) - 1.35;
    float bound = max(q.x - 11.0, abs(q.y) - 8.0);
    return max(d1, bound);
}

vec3 evalDeckGalaxy(vec2 px, vec2 center, float rad, float ang, float incl, float hand, float surge, bool isFocus, float voice) {
    vec2 d = px - center;
    float bound = rad * 1.75;
    if (dot(d, d) > bound * bound) return vec3(0.0);

    vec2 rp = rot2(ang) * d;
    vec2 dp = vec2(rp.x, rp.y / incl);
    float r = length(dp) / rad;
    if (r > 1.65) return vec3(0.0);

    float theta = atan(dp.y, dp.x);
    float spin = iTime * (isFocus ? 0.55 : 0.24) * hand;
    float spiral = 0.5 + 0.5 * cos(2.0 * theta - log(r + 0.04) * 4.4 * hand + spin);
    float clump = 0.60 + 0.40 * noise2(dp * 0.09 + center * 0.01);

    float disc = exp(-r * 2.55) * (0.28 + 0.72 * pow(spiral, 1.45) * clump);
    float core = exp(-r * r * 26.0) * (isFocus ? 2.15 : 1.35) + exp(-r * 6.5) * (isFocus ? 0.72 : 0.42);
    float halo = exp(-r * 1.55) * (isFocus ? 0.22 : 0.12);
    float eqStreak = exp(-abs(rp.y) / max(rad * incl * 0.22, 1.4)) * exp(-abs(rp.x) / (rad * 0.88)) * (1.0 - incl) * (isFocus ? 0.78 : 0.45);

    vec3 tintCore = isFocus ? mix(vec3(1.38, 0.88, 0.96), vec3(1.15, 1.32, 1.38), voice * 0.45) : vec3(1.05, 1.08, 1.24);
    vec3 tintArm = isFocus ? mix(vec3(1.18, 0.22, 0.38), vec3(0.26, 0.98, 1.12), voice * 0.55) : vec3(0.36, 0.62, 1.02);

    float lum = isFocus ? (1.18 + 0.20 * surge) : 0.88;
    return (tintCore * (core + eqStreak * 0.6) + tintArm * (disc + halo + eqStreak * 0.45)) * lum;
}

vec3 renderSeamDeck(vec2 px, float surge, float voice) {
    if (D(5) < 0.5) return vec3(0.0);
    vec2 seam = vec2(D(6), D(7));
    if (abs(px.x - seam.x) > 140.0) return vec3(0.0);
    float halfH = max(D(12), 1.0);
    float lCount = clamp(floor(D(8) + 0.5), 0.0, 8.0);
    float rCount = clamp(floor(D(9) + 0.5), 0.0, 8.0);
    float fSide = D(10);
    float fIdx = floor(D(11) + 0.5);
    float spacing = clamp((halfH - 70.0) / 8.0, 52.0, 92.0);

    vec3 acc = vec3(0.0);
    for (int side = 0; side < 2; side++) {
        float cnt = (side == 0) ? lCount : rCount;
        float dir = (side == 0) ? -1.0 : 1.0;
        for (int i = 0; i < 8; i++) {
            float fi = float(i);
            if (fi >= cnt) break;
            bool isFocus = (fSide * dir > 0.5) && (abs(fi - fIdx) < 0.5);
            vec2 pos = seam + vec2(dir * (5.0 + 3.0 * sin(fi * 1.7 + float(side))), dir * (58.0 + fi * spacing));
            float rad = isFocus ? 30.0 : 21.0;
            float ang = PI * 0.5 + dir * (0.10 + 0.04 * fi);
            float incl = isFocus ? 0.30 : 0.26;
            acc += evalDeckGalaxy(px, pos, rad, ang, incl, dir, surge, isFocus, voice);
            if (isFocus) {
                vec2 cp = px - (pos + vec2(dir * 17.0, 0.0));
                vec2 cl = vec2(cp.y, -dir * cp.x);
                if (abs(cl.x) < 18.0 && abs(cl.y) < 14.0) {
                    float dC = sdKaminaChev(cl);
                    float mC = 1.0 - smoothstep(-0.6, 0.8, dC);
                    float gC = exp(-max(dC, 0.0) * 0.45) * 0.55;
                    vec3 cCol = mix(vec3(1.38, 0.16, 0.28), vec3(0.32, 1.48, 1.40), voice * 0.45);
                    acc += cCol * (mC * 1.15 + gC);
                }
            }
        }
    }

    if (voice > 0.06) {
        vec2 dp = px - seam;
        vec2 vp = vec2(dp.x / 38.0, dp.y / 185.0);
        float r = length(vp);
        if (r < 2.2) {
            float th = atan(vp.y, vp.x);
            float swirl = 0.5 + 0.5 * cos(3.0 * th - log(r + 0.03) * 6.0 + iTime * 3.8);
            float vortex = exp(-r * 2.1) * pow(swirl, 1.6) * voice;
            float core = exp(-r * r * 18.0) * voice * 1.45;
            acc += vec3(0.24, 1.18, 1.16) * vortex * 0.95 + vec3(0.82, 1.38, 1.32) * core;
        }
    }
    return acc;
}

vec3 animeTonemap(vec3 c) {
    float peak = max(max(c.r, c.g), c.b);
    if (peak < 0.0001) return vec3(0.0);
    float mappedPeak = peak / (1.0 + peak * 0.42);
    vec3 scaled = c * (mappedPeak / peak);
    float hot = smoothstep(1.35, 3.6, peak);
    return clamp(mix(scaled, vec3(mappedPeak), hot * 0.52), 0.0, 1.0);
}

vec3 encodeSrgb(vec3 c) {
    return mix(c * 12.92, 1.055 * pow(max(c, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

float skyClear(vec2 px) {
    vec4 box = vec4(D(13), D(14), D(15), D(16));
    if (box.x < -1e4 || box.z <= box.x) return 0.0;
    vec2 c = 0.5 * (box.xy + box.zw);
    vec2 q = abs(px - c) - 0.5 * (box.zw - box.xy);
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
    return 1.0 - smoothstep(0.0, 28.0, d);
}

float voiceEnvelope() {
    if (D(1) > 0.5) return smoothstep(0.0, 0.28, max(0.0, iTime - D(2)));
    if (D(3) > -1e4) {
        float e = exp(-max(0.0, iTime - D(3)) * 4.8);
        return e < 0.02 ? 0.0 : e;
    }
    return 0.0;
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 px = vec2(fragCoord.x, iResolution.y - fragCoord.y);
    float dtSw = iTime - D(0);
    float swEnv = (D(0) > -1e4 && dtSw >= 0.0) ? smoothstep(0.0, 0.06, dtSw) * exp(-dtSw * 1.8) : 0.0;
    float vEnv = voiceEnvelope();
    float v = vEnv * clamp(0.62 + 0.9 * D(4), 0.0, 1.0);
    float g = clamp(0.18 + 0.76 * swEnv + 0.82 * v, 0.0, 1.0);
    float surge = 1.0 - pow(1.0 - g, 2.0);

    vec3 sky = renderCosmicVoid(px) + renderGalaxySea(px, surge);
    vec3 col = sky;

    bool hasRect = iWindowCount > 0 && iWindow[0].z > 1.0 && iWindow[0].w > 1.0;
    vec4 rect = vec4(0.0);
    if (hasRect) {
        vec4 w = iWindow[0];
        float top = iResolution.y - (w.y + w.w);
        rect = vec4(w.x, top, w.x + w.z, top + w.w);
        col += renderHeroGalaxy(px, rect, surge, v);
    }
    col += renderSeamDeck(px, surge, v);
    if (hasRect) drawCrimsonCape(px, rect, surge, v, col);
    col = mix(col, sky, skyClear(px) * 0.88);

    vec2 uv = fragCoord / max(iResolution.xy, vec2(1.0));
    vec2 vp = (uv - 0.5) * vec2(1.0, 1.08);
    col *= clamp(1.0 - dot(vp, vp) * 0.18, 0.82, 1.0);

    vec3 srgb = encodeSrgb(animeTonemap(max(col, vec3(0.0))));
    float n1 = hash21(fragCoord + fract(iTime) * 37.0);
    float n2 = hash21(fragCoord + 19.3 + fract(iTime) * 13.0);
    srgb += (n1 - n2) * (1.0 / 255.0);
    fragColor = vec4(clamp(srgb, 0.0, 1.0), 1.0);
}
