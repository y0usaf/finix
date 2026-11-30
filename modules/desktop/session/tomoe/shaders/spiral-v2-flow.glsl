#define PI 3.14159265359

float D(int i) { return iData[i >> 2][i & 3]; }

float hash21(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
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
        p = m * p * 2.02 + vec2(11.7, 5.3);
        a *= 0.5;
    }
    return v;
}

float boxSDF(vec2 p, vec4 b) {
    vec2 c = 0.5 * (b.xy + b.zw);
    vec2 hs = 0.5 * (b.zw - b.xy);
    vec2 q = abs(p - c) - hs;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
}

float sdTriangle(vec2 p, vec2 a, vec2 b, vec2 c) {
    vec2 e0 = b - a, e1 = c - b, e2 = a - c;
    vec2 v0 = p - a, v1 = p - b, v2 = p - c;
    vec2 pq0 = v0 - e0 * clamp(dot(v0, e0) / dot(e0, e0), 0.0, 1.0);
    vec2 pq1 = v1 - e1 * clamp(dot(v1, e1) / dot(e1, e1), 0.0, 1.0);
    vec2 pq2 = v2 - e2 * clamp(dot(v2, e2) / dot(e2, e2), 0.0, 1.0);
    float s = sign(e0.x * e2.y - e0.y * e2.x);
    vec2 d = min(min(vec2(dot(pq0, pq0), s * (v0.x * e0.y - v0.y * e0.x)),
                     vec2(dot(pq1, pq1), s * (v1.x * e1.y - v1.y * e1.x))),
                 vec2(dot(pq2, pq2), s * (v2.x * e2.y - v2.y * e2.x)));
    return -sqrt(d.x) * sign(d.y);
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

vec3 disp(vec3 hdr) { return encodeSrgb(animeTonemap(max(hdr, vec3(0.0)))); }

vec3 glow(vec3 hdr) {
    vec3 floorLin = vec3(0.005);
    return max(disp(max(hdr, vec3(0.0)) + floorLin) - encodeSrgb(floorLin), vec3(0.0));
}

void over(inout vec3 rgb, inout float a, vec3 src, float cov) {
    float k = clamp(cov, 0.0, 1.0);
    rgb = src * k + rgb * (1.0 - k);
    a = k + a * (1.0 - k);
}

bool winShown(int i) {
    return i >= 0 && i < iWindowCount && iWindow[i].z > 1.0 && iWindow[i].w > 1.0;
}

vec4 winRect(int i, vec2 orig) {
    vec4 w = iWindow[i];
    float top = iResolution.y - (w.y + w.w);
    return vec4(w.x + orig.x, top + orig.y, w.x + w.z + orig.x, top + w.w + orig.y);
}

void drawSpiralPlasmaAura(vec2 px, vec4 rect, float surge, float voice, inout vec3 rgb, inout float a) {
    vec2 c = (rect.xy + rect.zw) * 0.5;
    vec2 hs = (rect.zw - rect.xy) * 0.5;
    float d = boxSDF(px, rect);
    if (d < 0.0 || d > 190.0) return;

    vec2 rel = px - c;
    float ang = atan(rel.y, rel.x);
    float cornerBoost = pow(abs(sin(2.0 * ang)), 1.65);
    float topBoost = smoothstep(0.25, -1.0, rel.y / max(hs.y, 1.0));
    float botTrim = mix(1.0, 0.42, smoothstep(0.55, 1.02, rel.y / max(hs.y, 1.0)));

    vec2 flowP = px * 0.012 + vec2(0.0, iTime * (1.20 + 1.35 * surge));
    float f1 = fbm(flowP);
    float f2 = fbm(flowP * 2.15 + vec2(f1 * 2.2, -iTime * 1.0));

    float tongue = pow(clamp(f2, 0.0, 1.0), 1.45);
    float baseReach = mix(18.0, 44.0, surge) + 14.0 * voice;
    float reach = baseReach * (0.42 + 1.05 * tongue + 0.65 * cornerBoost + 0.44 * topBoost) * botTrim;
    float pField = reach - d;

    float outerHalo = exp(-max(-pField, 0.0) * 0.062) * mix(0.22, 0.42, surge);
    rgb += glow(mix(vec3(0.05, 0.68, 0.64), vec3(0.08, 0.84, 0.58), voice * 0.45) * outerHalo * 0.46);

    if (pField > -1.3) {
        float mBody = smoothstep(-1.3, 1.3, pField);

        vec2 wp = px * 0.020 + vec2(f1, f2) * 2.25 + vec2(0.0, iTime * 0.9);
        float swirl = fbm(wp * 1.45);
        float ridge = smoothstep(0.55, 0.62, swirl);
        float innerHot = 1.0 - smoothstep(1.8, mix(10.0, 19.0, surge), d);

        vec3 pCol = mix(vec3(0.032, 0.46, 0.34), vec3(0.14, 0.96, 0.90), smoothstep(0.32, 0.41, swirl));
        pCol = mix(pCol, vec3(0.46, 1.42, 1.35), ridge * 0.72);
        pCol = mix(pCol, vec3(1.15, 1.95, 1.88), innerHot * 0.78);

        vec2 spLoc = vec2(abs(rel.x) - hs.x * 0.88, rel.y - hs.y * 0.62);
        float spR = length(spLoc);
        if (spR < 105.0) {
            float spA = atan(spLoc.y, spLoc.x);
            float spiralRing = 0.5 + 0.5 * sin(spR * 0.26 - spA * 2.0 - iTime * 3.4);
            float spMask = smoothstep(0.75, 0.85, spiralRing) * (1.0 - smoothstep(48.0, 105.0, spR));
            pCol = mix(pCol, vec3(0.04, 0.78, 0.42), spMask * 0.62);
        }

        float voidNoise = fbm(wp * 1.75 + vec2(9.3, -6.1));
        float midZone = smoothstep(4.0, 9.0, d) * smoothstep(4.0, 10.0, pField);
        float voidCut = smoothstep(0.515, 0.545, voidNoise) * midZone;

        vec3 voidCol = vec3(0.005, 0.004, 0.020);
        vec2 sloc = fract(px * 0.16) - 0.5;
        if (hash21(floor(px * 0.16) + 73.1) > 0.83) {
            voidCol += vec3(0.36, 1.45, 1.32) * exp(-dot(sloc, sloc) * 30.0);
        }
        pCol = mix(pCol, voidCol, voidCut * 0.94);

        vec2 speckLoc = fract(px * 0.14) - 0.5;
        if (hash21(floor(px * 0.14) + 13.9) > 0.90) {
            pCol += vec3(0.85, 1.65, 1.52) * exp(-dot(speckLoc, speckLoc) * 26.0) * 0.75;
        }

        float outerRim = (1.0 - smoothstep(0.0, 4.0, pField)) * mBody;
        pCol += vec3(0.35, 1.25, 1.18) * outerRim * 0.45;

        over(rgb, a, disp(pCol), mBody * 0.95);
    }
}

void drawKaminaCrestAndVoice(vec2 px, vec4 rect, float surge, float voice, inout vec3 rgb, inout float a) {
    float cx = (rect.x + rect.z) * 0.5;
    float topY = rect.y - 16.0;
    vec2 rel = px - vec2(cx, topY);
    if (abs(rel.x) >= 160.0 || rel.y >= 16.0 || rel.y <= -46.0) return;

    vec2 mp = vec2(abs(rel.x), rel.y);
    float s = mix(0.84, 1.15, surge) + 0.10 * voice;
    vec2 p0 = vec2(0.0, 5.0 * s);
    vec2 p1 = vec2(32.0 * s, -17.0 * s);
    vec2 p2 = vec2(15.0 * s, 3.0 * s);
    vec2 p3 = vec2(0.0, -3.5 * s);
    float dV = min(sdTriangle(mp, p0, p1, p2), sdTriangle(mp, p0, p2, p3));

    float mInk = 1.0 - smoothstep(1.2, 2.3, dV);
    float mFill = 1.0 - smoothstep(-0.6, 0.6, dV);
    if (mInk > 0.01) {
        vec3 vCol = mix(vec3(1.05, 0.08, 0.17), vec3(1.48, 0.22, 0.30), smoothstep(6.0, -14.0, rel.y));
        over(rgb, a, disp(vec3(0.006, 0.005, 0.018)), mInk * 0.94);
        over(rgb, a, disp(vCol), mFill);
    }

    if (voice > 0.05) {
        float spacing = 14.0;
        float idx = floor((rel.x + spacing * 0.5) / spacing);
        if (abs(idx) >= 3.0 && abs(idx) <= 9.0) {
            float cellX = rel.x - idx * spacing;
            float env = exp(-(abs(idx) - 3.0) * 0.34);
            float hBar = (5.0 + 18.0 * env * (0.42 + 0.58 * abs(sin(iTime * 12.0 + idx * 1.2)))) * voice;
            float bd = boxSDF(vec2(cellX, rel.y - 4.0), vec4(-2.6, -hBar, 2.6, 0.0));
            float mF = 1.0 - smoothstep(-0.5, 0.5, bd);
            float mG = exp(-max(bd, 0.0) * 0.35) * 0.42;
            vec3 bCol = mix(vec3(0.22, 1.55, 1.42), vec3(1.25, 0.14, 0.24), smoothstep(6.0, 9.0, abs(idx)));
            rgb += glow(bCol * mG);
            over(rgb, a, disp(bCol), mF);
        }
    }
}

void drawFocusPlasmaArc(vec2 px, vec4 rFrom, vec4 rTo, float prog, inout vec3 rgb) {
    if (prog <= 0.01 || prog >= 1.0) return;
    vec2 a = vec2((rFrom.x < rTo.x) ? rFrom.z : rFrom.x, (rFrom.y + rFrom.w) * 0.5 - 18.0);
    vec2 b = vec2((rFrom.x < rTo.x) ? rTo.x : rTo.z, (rTo.y + rTo.w) * 0.5 - 12.0);
    vec2 ab = b - a;
    float len = max(length(ab), 1.0);
    vec2 dir = ab / len;
    vec2 nrm = vec2(-dir.y, dir.x);
    vec2 ap = px - a;
    float along = dot(ap, dir);
    if (along < -24.0 || along > len + 24.0 || abs(dot(ap, nrm)) > 140.0) return;
    float t = clamp(along / len, 0.0, 1.0);

    float env = sin(t * PI);
    float jag1 = (fbm(vec2(t * 7.5 + iTime * 3.0, 2.3)) - 0.5) * 44.0 * env;
    float jag2 = sin(t * 19.0 - iTime * 16.0) * 8.0 * env;
    vec2 pt = a + dir * (t * len) + nrm * (jag1 + jag2);
    float d = length(px - pt);

    float fade = sin(clamp(prog, 0.0, 1.0) * PI);
    float pulse = 0.65 + 0.35 * exp(-pow((t - prog) * 3.8, 2.0));
    float core = (1.0 - smoothstep(1.2, 3.0, d)) * fade * pulse;
    float halo = exp(-d * 0.14) * fade * 0.62 * pulse;

    vec3 cGlow = mix(vec3(0.14, 1.15, 1.10), vec3(1.38, 0.18, 0.32), smoothstep(0.55, 0.95, t) * 0.35);
    vec3 light = cGlow * halo + vec3(1.15, 1.95, 1.88) * core * 0.95;

    float jagB = (fbm(vec2(t * 11.0 - iTime * 4.0, 9.1)) - 0.5) * 62.0 * env;
    vec2 ptB = a + dir * (t * len) + nrm * (jagB + 16.0 * env);
    float dB = length(px - ptB);
    float coreB = (1.0 - smoothstep(0.6, 1.9, dB)) * fade * 0.55;
    light += vec3(0.26, 1.48, 1.38) * (coreB + exp(-dB * 0.20) * fade * 0.25);
    rgb += glow(light);
}

float voiceEnvelope() {
    if (D(5) > 0.5) return smoothstep(0.0, 0.28, max(0.0, iTime - D(6)));
    if (D(7) > -1e4) {
        float e = exp(-max(0.0, iTime - D(7)) * 4.8);
        return e < 0.02 ? 0.0 : e;
    }
    return 0.0;
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 orig = vec2(D(0), D(1));
    vec2 p = vec2(fragCoord.x, iResolution.y - fragCoord.y) + orig;
    int fIdx = int(floor(D(2) + 0.5));
    int oIdx = int(floor(D(3) + 0.5));

    float dtSw = iTime - D(4);
    bool switched = D(4) > -1e4 && dtSw >= 0.0;
    float swEnv = switched ? smoothstep(0.0, 0.06, dtSw) * exp(-dtSw * 1.8) : 0.0;
    float prog = switched ? clamp(dtSw / 0.46, 0.0, 1.0) : 1.0;
    float vEnv = voiceEnvelope();
    float v = vEnv * clamp(0.62 + 0.9 * D(8), 0.0, 1.0);
    float g = clamp(0.18 + 0.76 * swEnv + 0.82 * v, 0.0, 1.0);
    float surge = 1.0 - pow(1.0 - g, 2.0);

    bool hasF = winShown(fIdx);
    vec4 fr = hasF ? winRect(fIdx, orig) : vec4(0.0);
    vec4 orr = vec4(D(9), D(10), D(11), D(12));
    if (oIdx != fIdx && winShown(oIdx)) orr = winRect(oIdx, orig);
    bool hasO = orr.x > -1e4 && orr.z > orr.x + 1.0;

    float dF = hasF ? boxSDF(p, fr) : 1e6;
    float dOther = 1e6;
    for (int i = 0; i < 8; i++) {
        if (i == fIdx || !winShown(i)) continue;
        dOther = min(dOther, boxSDF(p, winRect(i, orig)));
    }

    vec3 rgb = vec3(0.0);
    float a = 0.0;

    if (dF < 0.0) {
        float edgeIn = -dF;
        if (edgeIn < 5.0) over(rgb, a, disp(vec3(0.32, 1.35, 1.28)), exp(-edgeIn / 1.25) * 0.42);
        fragColor = vec4(clamp(rgb, 0.0, 1.0), clamp(a, 0.0, 1.0));
        return;
    }

    if (dOther < 0.0) {
        float edgeIn = -dOther;
        if (edgeIn < 4.0) over(rgb, a, disp(vec3(0.05, 0.06, 0.12)), exp(-edgeIn / 0.9) * 0.6);
        if (hasF && hasO) drawFocusPlasmaArc(p, orr, fr, prog, rgb);
        fragColor = vec4(clamp(rgb, 0.0, 1.0), clamp(a, 0.0, 1.0));
        return;
    }

    for (int i = 0; i < 8; i++) {
        if (i == fIdx || !winShown(i)) continue;
        float d = boxSDF(p, winRect(i, orig));
        over(rgb, a, vec3(0.0), exp(-d * 0.048) * 0.62);
        if (d < 2.2) over(rgb, a, disp(vec3(0.07, 0.08, 0.15)), 1.0 - smoothstep(1.1, 1.9, d));
    }

    if (hasF && hasO) drawFocusPlasmaArc(p, orr, fr, prog, rgb);

    if (hasF) {
        drawSpiralPlasmaAura(p, fr, surge, v, rgb, a);
        over(rgb, a, vec3(0.0), exp(-dF * 0.28) * 0.55 * 0.40);
        if (dF < 3.0) {
            vec3 rimCol = mix(vec3(0.28, 1.45, 1.38), vec3(1.25, 1.95, 1.88), 1.0 - smoothstep(0.0, 1.2, dF));
            over(rgb, a, disp(rimCol), 1.0 - smoothstep(1.2, 2.4, dF));
        }
        drawKaminaCrestAndVoice(p, fr, surge, v, rgb, a);
    }

    vec4 sky = vec4(D(13), D(14), D(15), D(16));
    if (sky.x > -1e4 && sky.z > sky.x) {
        float k = 1.0 - 0.88 * (1.0 - smoothstep(0.0, 28.0, boxSDF(p, sky)));
        rgb *= k;
        a *= k;
    }

    fragColor = vec4(clamp(rgb, 0.0, 1.0), clamp(a, 0.0, 1.0));
}
