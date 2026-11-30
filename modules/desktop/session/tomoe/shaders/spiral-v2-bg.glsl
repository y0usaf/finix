#define PI 3.14159265359
#define TAU 6.28318530718
#define V_HIST 27
#define V_HIST_N 24

float D(int i) { return iData[i >> 2][i & 3]; }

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

float sdRBox(vec2 p, vec2 c, vec2 hs, float r) {
    vec2 q = abs(p - c) - (hs - vec2(r));
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

float voiceEnvelope() {
    if (D(1) > 0.5) {
        float u = clamp((iTime - D(2)) / 0.24, 0.0, 1.0);
        return u * u * (3.0 - 2.0 * u);
    }
    if (D(3) > -1e4) {
        float u = clamp((iTime - D(3)) / 0.55, 0.0, 1.0);
        float s = 1.0 - u * u * (3.0 - 2.0 * u);
        return s * s;
    }
    return 0.0;
}

float voiceSmooth(float prevVal, float currVal, float sampleAt, float sampleDt, float decayRate) {
    if (sampleAt < -1e4) return 0.0;
    float elapsed = max(0.0, iTime - sampleAt);
    float dt = max(sampleDt, 0.024);
    float u = clamp(elapsed / dt, 0.0, 1.0);
    float val = mix(prevVal, currVal, u * u * (3.0 - 2.0 * u));
    float stale = max(0.0, elapsed - dt);
    return val * exp(-stale * decayRate);
}

float histAt(int idx) {
    return D(V_HIST + clamp(idx, 0, V_HIST_N - 1));
}

float voiceWave(float age, float sampleAt, float sampleDt) {
    if (sampleAt < -1e4) return 0.0;
    float elapsed = max(0.0, iTime - sampleAt);
    float dt = max(sampleDt, 0.024);
    float frac = clamp(elapsed / dt, 0.0, 1.0);
    float f = age / dt + (1.0 - frac);
    float maxF = float(V_HIST_N - 1);
    if (f >= maxF) return 0.0;
    int i1 = int(floor(f));
    float t = f - float(i1);
    float y0 = histAt(i1 - 1);
    float y1 = histAt(i1);
    float y2 = histAt(i1 + 1);
    float y3 = histAt(i1 + 2);
    float t2 = t * t;
    float t3 = t2 * t;
    float v = 0.5 * ((2.0 * y1)
                   + (-y0 + y2) * t
                   + (2.0 * y0 - 5.0 * y1 + 4.0 * y2 - y3) * t2
                   + (-y0 + 3.0 * y1 - 3.0 * y2 + y3) * t3);
    float tailFade = 1.0 - smoothstep(maxF - 4.0, maxF, f);
    float stale = max(0.0, elapsed - dt);
    return clamp(v, 0.0, 1.0) * tailFade * exp(-stale * 2.8);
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

vec3 renderGalaxySea(vec2 px, float voiceSwell) {
    vec3 g = vec3(0.0);
    g += evalGalaxyLayer(px, 225.0, 1.0, 0.62, 24.0, 66.0, 0.82);
    g += evalGalaxyLayer(px + vec2(93.0, 41.0), 134.0, 2.0, 0.56, 12.0, 34.0, 0.64);
    g += evalGalaxyLayer(px + vec2(37.0, 117.0), 78.0, 3.0, 0.46, 5.5, 16.0, 0.46);
    return g * (1.0 + 0.10 * voiceSwell);
}

vec3 renderHeroGalaxy(vec2 px, vec4 rect, float surge, float voiceSwell) {
    vec2 hs = (rect.zw - rect.xy) * 0.5;
    vec2 gCenter = vec2(mix(rect.x, rect.z, 0.46), min(rect.w + 88.0, iResolution.y - 14.0));

    vec2 rel = px - gCenter;
    vec2 rp = rot2(-0.042) * rel;

    float rx = max(hs.x * 1.48, 490.0) * (1.0 + 0.08 * surge + 0.05 * voiceSwell);
    float ry = mix(42.0, 54.0, surge) + 6.0 * voiceSwell;

    vec2 dp = vec2(rp.x / rx, rp.y / ry);
    float r = length(dp);
    if (r > 2.15) return vec3(0.0);

    float theta = atan(dp.y, dp.x);
    float spin = iTime * 0.45;
    float arm2 = 0.5 + 0.5 * cos(2.0 * theta - log(r + 0.03) * 4.5 + spin);
    float arm4 = 0.5 + 0.5 * cos(4.0 * theta - log(r + 0.04) * 6.5 + spin * 1.2);
    float dust = 0.55 + 0.45 * fbm(dp * 4.4 + vec2(iTime * 0.10, -iTime * 0.07));

    float disc = exp(-r * 2.45) * (0.30 + 0.70 * pow(arm2, 1.4) * dust + 0.22 * arm4);
    float outerHalo = exp(-r * 1.35) * 0.16;
    float core = exp(-r * r * 24.0) * (2.25 + 0.75 * surge + 0.42 * voiceSwell) + exp(-r * 6.0) * (0.72 + 0.28 * surge);

    float eqPlane = exp(-abs(rp.y) / (5.5 + 2.2 * surge)) * exp(-abs(rp.x) / (rx * 0.82)) * (1.30 + 0.38 * surge);
    float upMist = exp(-max(-rp.y, 0.0) / 72.0) * step(rp.y, 10.0) * exp(-abs(rp.x) / (rx * 0.55)) * (0.11 + 0.10 * surge);

    vec3 coreCol = mix(vec3(1.12, 0.96, 1.32), vec3(0.88, 1.18, 1.34), voiceSwell * 0.40);
    vec3 armCol = mix(vec3(0.32, 0.36, 0.96), vec3(0.20, 0.68, 1.05), surge * 0.25 + voiceSwell * 0.30);
    vec3 haloCol = vec3(0.14, 0.10, 0.44);
    vec3 mistCol = mix(vec3(0.16, 0.22, 0.62), vec3(0.10, 0.62, 0.68), surge * 0.35 + voiceSwell * 0.35);

    return coreCol * core + armCol * (disc * (0.85 + 0.24 * surge) + eqPlane * 0.72) + haloCol * outerHalo + mistCol * upMist;
}

void applySeamThread(vec2 px, float vEnv, float vNow, float vSwell, float sampleAt, float sampleDt, inout vec3 col) {
    if (D(10) < 0.5) return;
    float scale = max(D(15), 0.25);
    float seamX = D(11);
    float seamMidY = D(12);
    float seamTop = D(13);
    float seamBot = D(14);
    if (abs(px.x - seamX) > 68.0 * scale) return;

    int bc = int(floor(D(16) + 0.5));
    float beadHx = 22.0 * scale;
    float beadHy = 25.0 * scale;
    float beadR = 7.0 * scale;

    float endMask = smoothstep(0.0, 26.0 * scale, px.y - seamTop) * smoothstep(0.0, 26.0 * scale, seamBot - px.y);
    float node = endMask;
    float dBeadMin = 1e5;
    float nearBeadY = seamMidY;
    for (int i = 0; i < 6; i++) {
        if (i >= bc) break;
        float by = D(17 + i);
        if (by < -1e4) continue;
        node = min(node, smoothstep(beadHy - 2.0 * scale, beadHy + 18.0 * scale, abs(px.y - by)));
        float db = sdRBox(px, vec2(seamX, by), vec2(beadHx, beadHy), beadR);
        if (db < dBeadMin) {
            dBeadMin = db;
            nearBeadY = by;
        }
    }

    float dy = abs(px.y - seamMidY);
    float tw = vEnv * voiceWave(dy / (1550.0 * scale), sampleAt, sampleDt);
    float pluck = (8.5 * scale) * tw * sin(dy * (0.042 / scale) - iTime * 15.0)
                  * (0.45 + 0.55 * exp(-dy / (340.0 * scale))) * node;
    float tx = seamX + pluck;
    float yClamped = clamp(px.y, seamTop + 8.0 * scale, seamBot - 8.0 * scale);
    float dThread = length(vec2(px.x - tx, px.y - yClamped));

    float coreLine = exp(-(dThread * dThread) / (2.0 * scale * scale)) * (0.42 + 0.85 * tw + 0.16 * vEnv);
    float softGlow = exp(-dThread / (7.5 * scale)) * (0.14 + 0.44 * tw + 0.08 * vSwell);
    vec3 threadCol = mix(vec3(0.16, 0.88, 0.94), vec3(0.24, 1.38, 1.02), clamp(tw * 1.15, 0.0, 1.0));
    vec3 coreTint = mix(vec3(0.62, 1.08, 1.18), vec3(0.88, 1.52, 1.34), tw);
    col += threadCol * softGlow + coreTint * coreLine;

    vec2 cp = (px - vec2(seamX, seamMidY)) / scale;
    float cr = length(cp);
    if (cr < 42.0) {
        float dotR = 3.8 + 1.4 * vEnv + 4.2 * vNow;
        float dotCore = 1.0 - smoothstep(dotR - 1.0, dotR + 0.8, cr);
        float dotHalo = exp(-cr / (8.5 + 8.0 * vNow)) * (0.34 + 0.48 * vEnv + 0.65 * vNow);
        vec3 dotTint = mix(vec3(0.28, 1.15, 1.22), vec3(0.32, 1.55, 1.18), clamp(vEnv * 0.4 + vNow * 0.8, 0.0, 1.0));
        col += dotTint * dotHalo + vec3(0.92, 1.36, 1.38) * dotCore * (0.72 + 0.45 * vNow);

        float spiralPower = vEnv * (0.18 + 0.82 * vNow);
        if (spiralPower > 0.01 && cr < 32.0) {
            float th = atan(cp.y, cp.x);
            float sw = 0.5 + 0.5 * cos(3.0 * th - log(cr * 0.08 + 0.05) * 5.2 - iTime * 4.2);
            float ring = exp(-cr / (13.0 + 7.0 * vNow)) * smoothstep(2.5, 6.5, cr) * pow(sw, 1.5);
            col += vec3(0.18, 1.24, 1.06) * ring * spiralPower * 0.85;
        }
    }

    if (dBeadMin < 14.0 * scale) {
        float mFill = 1.0 - smoothstep(-0.8 * scale, 0.8 * scale, dBeadMin);
        float bWave = vEnv * voiceWave(abs(nearBeadY - seamMidY) / (1550.0 * scale), sampleAt, sampleDt);
        vec3 glassBg = vec3(0.005, 0.007, 0.020) + vec3(0.006, 0.024, 0.028) * (0.25 + bWave);
        col = mix(col, glassBg, mFill * 0.78);
        float mRim = exp(-abs(dBeadMin) / (1.05 * scale)) * (0.26 + 0.42 * bWave + 0.08 * vEnv);
        vec3 rimCol = mix(vec3(0.16, 0.72, 0.80), vec3(0.26, 1.32, 1.04), clamp(bWave * 1.1, 0.0, 1.0));
        col += rimCol * mRim;
    }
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

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 px = vec2(fragCoord.x, iResolution.y - fragCoord.y);
    float dtSw = iTime - D(0);
    bool switched = D(0) > -1e4 && dtSw >= 0.0;
    float swU = switched ? clamp(dtSw / 0.24, 0.0, 1.0) : 1.0;
    float swEase = 1.0 - pow(1.0 - swU, 3.0);
    float swEnv = (switched && dtSw < 0.24) ? smoothstep(0.0, 0.25, swU) * pow(1.0 - swU, 2.0) : 0.0;

    float vEnv = voiceEnvelope();
    float sampleAt = D(8);
    float sampleDt = D(9);
    float vNow = vEnv * voiceSmooth(D(4), D(5), sampleAt, sampleDt, 2.8);
    float vSwell = vEnv * voiceSmooth(D(6), D(7), sampleAt, sampleDt, 1.6);
    float g = clamp(0.18 + 0.14 * swEnv + 0.06 * vEnv + 0.70 * vSwell, 0.0, 1.0);
    float surge = 1.0 - pow(1.0 - g, 2.0);

    vec3 col = renderCosmicVoid(px) + renderGalaxySea(px, vSwell);

    bool hasRect = iWindowCount > 0 && iWindow[0].z > 1.0 && iWindow[0].w > 1.0;
    if (hasRect) {
        vec4 w = iWindow[0];
        float top = iResolution.y - (w.y + w.w);
        vec4 rect = vec4(w.x, top, w.x + w.z, top + w.w);
        vec4 prevRect = vec4(D(23), D(24), D(25), D(26));
        if (switched && dtSw < 0.24 && prevRect.x > -1e4 && prevRect.z > prevRect.x + 1.0) {
            rect = mix(prevRect, rect, swEase);
        }
        col += renderHeroGalaxy(px, rect, surge, vSwell);
    }

    applySeamThread(px, vEnv, vNow, vSwell, sampleAt, sampleDt, col);

    vec2 uv = fragCoord / max(iResolution.xy, vec2(1.0));
    vec2 vp = (uv - 0.5) * vec2(1.0, 1.08);
    col *= clamp(1.0 - dot(vp, vp) * 0.18, 0.82, 1.0);

    vec3 srgb = encodeSrgb(animeTonemap(max(col, vec3(0.0))));
    float n1 = hash21(fragCoord + fract(iTime) * 37.0);
    float n2 = hash21(fragCoord + 19.3 + fract(iTime) * 13.0);
    srgb += (n1 - n2) * (1.0 / 255.0);
    fragColor = vec4(clamp(srgb, 0.0, 1.0), 1.0);
}
