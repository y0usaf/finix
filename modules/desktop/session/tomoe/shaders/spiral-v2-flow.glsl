#define PI 3.14159265359
#define V_HIST 31
#define V_HIST_N 24
#define SW_T 0.55
#define SW_B 1.0
#define CREST_FOCUS 55
#define CREST_PREV 59
#define GLYPH_C 13.0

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

float sdRBox(vec2 p, vec2 c, vec2 hs, float r) {
    vec2 q = abs(p - c) - (hs - vec2(r));
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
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

float voiceEnvelope() {
    if (D(5) > 0.5) {
        float u = clamp((iTime - D(6)) / 0.24, 0.0, 1.0);
        return u * u * (3.0 - 2.0 * u);
    }
    if (D(7) > -1e4) {
        float u = clamp((iTime - D(7)) / 0.55, 0.0, 1.0);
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

float crestSideDir(vec4 rect, vec2 orig) {
    if (D(14) > 0.5) {
        float seamX = D(15);
        float cx = 0.5 * (rect.x + rect.z);
        return (cx < seamX) ? 1.0 : -1.0;
    }
    if (rect.x - orig.x >= 22.0) return -1.0;
    if ((orig.x + iResolution.x) - rect.z >= 22.0) return 1.0;
    return 0.0;
}

float beadGap(float y) {
    int bc = int(floor(D(18) + 0.5));
    float g = 1e5;
    for (int i = 0; i < 6; i++) {
        if (i >= bc) break;
        float by = D(19 + i);
        if (by < -1e4) continue;
        g = min(g, abs(y - by));
    }
    return g;
}

float crestClearY() {
    return 80.0 * max(D(17), 0.25);
}

float crestAnchorY(vec4 rect) {
    float midY = 0.5 * (rect.y + rect.w);
    if (D(14) < 0.5) return midY;
    float scale = max(D(17), 0.25);
    float lo = rect.y + 40.0 * scale;
    float hi = max(rect.w - 40.0 * scale, lo);
    float want = clamp(D(16), lo, hi);
    float clearY = crestClearY();
    if (beadGap(want) >= clearY) return want;
    int bc = int(floor(D(18) + 0.5));
    float best = want;
    float bestCost = 2e5 - beadGap(want);
    for (int i = 0; i < 6; i++) {
        if (i >= bc) break;
        float by = D(19 + i);
        if (by < -1e4) continue;
        for (int s = -1; s <= 1; s += 2) {
            float c = clamp(by + float(s) * clearY, lo, hi);
            float g = beadGap(c);
            float cost = (g >= clearY - 0.5) ? abs(c - want) : 2e5 - g;
            if (cost < bestCost) {
                bestCost = cost;
                best = c;
            }
        }
    }
    return best;
}

float crestClearance(float anchorY) {
    if (D(14) < 0.5) return 1.0;
    float clearY = crestClearY();
    return smoothstep(clearY - 30.0, clearY - 6.0, beadGap(anchorY));
}

vec4 dataRect(int i) {
    return vec4(D(i), D(i + 1), D(i + 2), D(i + 3));
}

bool rectValid(vec4 r) {
    return r.x > -1e4 && r.z > r.x + 1.0 && r.w > r.y + 1.0;
}

float screenDist(vec2 p, vec2 orig) {
    vec2 q = p - orig;
    return min(min(q.x, iResolution.x - q.x), min(q.y, iResolution.y - q.y));
}

float otherDist(vec2 p, vec2 orig, int self) {
    float d = 1e6;
    for (int i = 0; i < 8; i++) {
        if (i == self || !winShown(i)) continue;
        d = min(d, boxSDF(p, winRect(i, orig)));
    }
    return d;
}

float sminf(float x, float y, float k) {
    float h = clamp(0.5 + 0.5 * (y - x) / k, 0.0, 1.0);
    return mix(y, x, h) - k * h * (1.0 - h);
}

vec3 kneeCap(vec3 c, float j) {
    float peak = max(max(c.r, c.g), c.b);
    if (peak <= 0.70 || j <= 0.001) return c;
    float m = 0.70 + 0.18 * (1.0 - exp(-(peak - 0.70) / 0.18));
    return c * mix(1.0, m / peak, clamp(j, 0.0, 1.0));
}

vec2 glyphPivot(vec4 rect, float sideDir) {
    float scale = max(D(17), 0.25);
    float edgeX = (sideDir > 0.0) ? rect.z : rect.x;
    return vec2(edgeX + sideDir * GLYPH_C * scale, crestAnchorY(rect));
}

float boxClear(vec2 q) {
    float c = 1e5;
    if (D(14) > 0.5) c = beadGap(q.y);
    vec4 cb = vec4(D(25), D(26), D(27), D(28));
    if (cb.x > -1e4 && cb.z > cb.x) c = min(c, boxSDF(q, cb));
    return c;
}

bool glidePathClear(vec2 a, vec2 b) {
    float need = min(min(boxClear(a), boxClear(b)), crestClearY()) - 0.5;
    for (int i = 1; i < 16; i++) {
        if (boxClear(mix(a, b, float(i) / 16.0)) < need) return false;
    }
    return true;
}

float perimDistFromSide(vec2 p, vec4 b, float sideDir, float anchorY) {
    float w = b.z - b.x;
    float h = b.w - b.y;
    float per = max(2.0 * (w + h), 1.0);
    vec2 c = clamp(p, b.xy, b.zw);
    float dt = b.y - p.y;
    float dr = p.x - b.z;
    float db = p.y - b.w;
    float dl = b.x - p.x;
    float m = max(max(dt, dr), max(db, dl));
    float u;
    if (m == dt) u = c.x - b.x;
    else if (m == dr) u = w + (c.y - b.y);
    else if (m == db) u = w + h + (b.z - c.x);
    else u = 2.0 * w + h + (b.w - c.y);

    float uAnchor = (sideDir >= 0.0) ? (w + (anchorY - b.y)) : (2.0 * w + h + (b.w - anchorY));
    float du = abs(u - uAnchor);
    return min(du, per - du);
}

float sweepCoord(vec2 p, vec4 rect, vec2 dir) {
    vec2 c = 0.5 * (rect.xy + rect.zw);
    vec2 hs = 0.5 * (rect.zw - rect.xy);
    float ext = abs(dir.x) * hs.x + abs(dir.y) * hs.y + 48.0;
    return clamp(dot(p - c, dir) / ext, -1.6, 1.6);
}

float sweepExtent(vec4 rect, vec2 dir) {
    vec2 hs = 0.5 * (rect.zw - rect.xy);
    return abs(dir.x) * hs.x + abs(dir.y) * hs.y + 48.0;
}

float sweepFront(float e) {
    return mix(-1.6, 1.6 + SW_B, e);
}

float revealAt(vec2 p, vec4 rect, vec2 dir, bool hasDir, float e) {
    if (!hasDir) return e;
    float s = sweepCoord(p, rect, dir);
    float f = sweepFront(e);
    return 1.0 - smoothstep(f - SW_B, f, s);
}

float keepAt(vec2 p, vec4 rect, vec2 dir, bool hasDir, float e) {
    if (!hasDir) return 1.0 - e;
    float s = sweepCoord(p, rect, dir);
    float f = sweepFront(e);
    return smoothstep(f - SW_B, f, s);
}

#define INFO_CLK 66
#define INFO_LOAD 70
#define INFO_TICK 71
#define TXT_H 17.0
#define TXT_U (TXT_H / 1.6)
#define TXT_SLANT 0.22
#define TXT_W 0.19
#define TXT_ADV 1.72
#define TXT_COLON 1.02
#define TXT_INSET 46.0

const vec4 GSEG[59] = vec4[](
    vec4(0.32, 0.0, 1.0, 0.0), vec4(1.0, 0.0, 1.0, 1.28), vec4(1.0, 1.28, 0.68, 1.6), vec4(0.68, 1.6, 0.0, 1.6), vec4(0.0, 1.6, 0.0, 0.32), vec4(0.0, 0.32, 0.32, 0.0),
    vec4(0.12, 0.36, 0.6, 0.0), vec4(0.6, 0.0, 0.6, 1.6),
    vec4(0.0, 0.0, 0.68, 0.0), vec4(0.68, 0.0, 1.0, 0.32), vec4(1.0, 0.32, 1.0, 0.74), vec4(1.0, 0.74, 0.0, 1.3), vec4(0.0, 1.3, 0.0, 1.6), vec4(0.0, 1.6, 1.0, 1.6),
    vec4(0.0, 0.0, 1.0, 0.0), vec4(1.0, 0.0, 1.0, 1.28), vec4(1.0, 1.28, 0.68, 1.6), vec4(0.68, 1.6, 0.0, 1.6), vec4(0.34, 0.8, 1.0, 0.8),
    vec4(0.78, 1.6, 0.78, 0.0), vec4(0.78, 0.0, 0.0, 1.08), vec4(0.0, 1.08, 1.0, 1.08),
    vec4(1.0, 0.0, 0.0, 0.0), vec4(0.0, 0.0, 0.0, 0.76), vec4(0.0, 0.76, 1.0, 0.76), vec4(1.0, 0.76, 1.0, 1.28), vec4(1.0, 1.28, 0.68, 1.6), vec4(0.68, 1.6, 0.0, 1.6),
    vec4(1.0, 0.0, 0.32, 0.0), vec4(0.32, 0.0, 0.0, 0.32), vec4(0.0, 0.32, 0.0, 1.6), vec4(0.0, 1.6, 0.68, 1.6), vec4(0.68, 1.6, 1.0, 1.28), vec4(1.0, 1.28, 1.0, 0.8), vec4(1.0, 0.8, 0.0, 0.8),
    vec4(0.0, 0.0, 1.0, 0.0), vec4(1.0, 0.0, 1.0, 0.3), vec4(1.0, 0.3, 0.4, 1.6),
    vec4(0.40, 0.0, 0.92, 0.0), vec4(0.92, 0.0, 0.92, 0.8), vec4(0.08, 0.8, 0.08, 0.32), vec4(0.08, 0.32, 0.40, 0.0), vec4(0.0, 0.8, 1.0, 0.8), vec4(1.0, 0.8, 1.0, 1.28), vec4(1.0, 1.28, 0.68, 1.6), vec4(0.68, 1.6, 0.0, 1.6), vec4(0.0, 1.6, 0.0, 0.8),
    vec4(1.0, 0.8, 0.0, 0.8), vec4(0.0, 0.8, 0.0, 0.32), vec4(0.0, 0.32, 0.32, 0.0), vec4(0.32, 0.0, 1.0, 0.0), vec4(1.0, 0.0, 1.0, 1.28), vec4(1.0, 1.28, 0.68, 1.6), vec4(0.68, 1.6, 0.0, 1.6),
    vec4(0.40, 0.40, 0.40, 0.40), vec4(0.22, 1.20, 0.22, 1.20),
    vec4(1.0, 0.0, 0.0, 1.6), vec4(0.08, 0.24, 0.08, 0.24), vec4(0.92, 1.36, 0.92, 1.36)
);
const ivec2 GIDX[12] = ivec2[](ivec2(0, 6), ivec2(6, 2), ivec2(8, 6), ivec2(14, 5), ivec2(19, 3), ivec2(22, 6),
                               ivec2(28, 7), ivec2(35, 3), ivec2(38, 9), ivec2(47, 7), ivec2(54, 2), ivec2(56, 3));

vec2 gOrig = vec2(0.0);
float gInk = 0.0;
float gPocket = 0.0;
vec3 gInkDay = vec3(0.0);

float n8(vec2 v) {
    v = abs(v);
    return max(max(v.x, v.y), (v.x + v.y) * 0.70710678);
}

float segD(vec2 p, vec4 s) {
    vec2 ba = s.zw - s.xy;
    float h = clamp(dot(p - s.xy, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
    return n8(p - s.xy - ba * h);
}

float glyphD(int g, vec2 q, float w) {
    ivec2 r = GIDX[g];
    float d = 1e3;
    for (int i = 0; i < 9; i++) {
        if (i >= r.y) break;
        d = min(d, segD(q, GSEG[r.x + i]));
    }
    return d - (g == 10 ? 0.8 * w : w);
}

int runCode(int kind, int i) {
    if (kind == 0) {
        if (i == 2) return 10;
        if (i > 4) return -1;
        return clamp(int(D(INFO_CLK + (i < 2 ? i : i - 1)) + 0.5), 0, 9);
    }
    int v = clamp(int(D(INFO_LOAD) + 0.5), 0, 999);
    if (i == 3) return 11;
    if (i > 3) return -1;
    if (i == 0) return v >= 100 ? v / 100 : -1;
    if (i == 1) return v >= 10 ? (v / 10) % 10 : -1;
    return v % 10;
}

float advOf(int c) {
    return c == 10 ? TXT_COLON : TXT_ADV;
}

float runWidth(int kind) {
    float w = 0.0;
    for (int i = 0; i < 5; i++) {
        int c = runCode(kind, i);
        if (c >= 0) w += advOf(c);
    }
    return (w - (TXT_ADV - 1.0) + TXT_SLANT * 1.6) * TXT_U;
}

float runD(vec2 p, vec2 o, int kind) {
    float d = 1e3;
    float x = o.x;
    for (int i = 0; i < 5; i++) {
        int c = runCode(kind, i);
        if (c < 0) continue;
        vec2 q = (p - vec2(x, o.y)) / TXT_U;
        q.x -= TXT_SLANT * (1.6 - q.y);
        if (q.x > -1.2 && q.x < 2.2) d = min(d, glyphD(c, q, TXT_W));
        x += advOf(c) * TXT_U;
    }
    return d * TXT_U;
}

float infoField(vec2 px, vec4 rect, float sideDir) {
    float bandT = rect.y - gOrig.y;
    float bandB = gOrig.y + iResolution.y - rect.w;
    bool left = sideDir < 0.0;
    float d = 1e3;
    if (bandT >= 18.0 && px.y < rect.y && px.y > rect.y - bandT) {
        float w = runWidth(0);
        float x0 = left ? rect.x + TXT_INSET : rect.z - TXT_INSET - w;
        float y0 = rect.y - 0.5 * bandT - 0.5 * TXT_H;
        if (px.x > x0 - 16.0 && px.x < x0 + w + 16.0) d = min(d, runD(px, vec2(x0, y0), 0));
    }
    if (bandB >= 18.0 && px.y > rect.w && px.y < rect.w + bandB) {
        float w = runWidth(1);
        float x0 = left ? rect.x + TXT_INSET : rect.z - TXT_INSET - w;
        float y0 = rect.w + 0.5 * bandB - 0.5 * TXT_H;
        if (px.x > x0 - 16.0 && px.x < x0 + w + 16.0) d = min(d, runD(px, vec2(x0, y0), 1));
    }
    return d;
}

vec3 orbTint(float vEnv, float energy) {
    return mix(vec3(0.28, 1.15, 1.22), vec3(0.32, 1.55, 1.18), clamp(vEnv * 0.4 + energy * 0.8, 0.0, 1.0));
}

void drawSpiralPlasmaAura(vec2 px, vec4 rect, float dScr, float dOth, float baseSurge, float vEnv, float vNow, float vSwell, float ign, float sampleAt, float sampleDt, float sideDir, float anchorY, float weight, inout vec3 rgb, inout float a) {
    vec2 c = (rect.xy + rect.zw) * 0.5;
    vec2 hs = (rect.zw - rect.xy) * 0.5;
    float d = boxSDF(px, rect);
    if (d < 0.0 || d > 250.0) return;

    float scale = max(D(17), 0.25);
    float dObs = min(dScr, dOth);
    float inner = smoothstep(-10.0, 10.0, dScr - dOth);
    float room = d + dObs;
    float margin = mix(clamp(0.30 * room, 3.0, 9.0), 0.45 * room, inner);
    float capF = dObs - margin;
    float gGain = mix(1.0, 0.30, inner);
    float pDist = perimDistFromSide(px, rect, sideDir, anchorY);
    float wLocal = (vEnv > 0.001) ? vEnv * voiceWave(pDist / (6200.0 * scale), sampleAt, sampleDt) : 0.0;
    float vLocal = mix(vSwell, wLocal, 0.74);
    float surge = clamp(baseSurge + 0.56 * vLocal + 0.04 * vEnv + 0.18 * ign, 0.0, 1.0);

    vec2 rel = px - c;
    float ang = atan(rel.y, rel.x);
    float cornerBoost = pow(abs(sin(2.0 * ang)), 1.65);
    float topBoost = smoothstep(0.25, -1.0, rel.y / max(hs.y, 1.0));
    float botTrim = mix(1.0, 0.42, smoothstep(0.55, 1.02, rel.y / max(hs.y, 1.0)));

    vec2 flowP = px * 0.012 + vec2(0.0, iTime * 1.15);
    float f1 = fbm(flowP);
    float f2 = fbm(flowP * 2.15 + vec2(f1 * 2.2, -iTime * 1.0));

    float tongue = pow(clamp(f2, 0.0, 1.0), 1.45);
    float waveRipple = 1.0 + 0.16 * wLocal * sin(pDist * (0.022 / scale) - iTime * 14.0);
    float baseReach = (mix(18.0, 44.0, surge) + 12.0 * vLocal) * waveRipple;
    float shape = 0.65 * cornerBoost + 0.44 * topBoost;
    float reach = baseReach * (0.42 + 1.05 * tongue + shape) * botTrim;
    float pField = sminf(reach - d, capF, 4.0);
    float pSmooth = sminf(baseReach * (0.42 + 1.05 * 0.40 + shape) * botTrim - d, capF, 4.0);
    float tD = infoField(px, rect, sideDir);
    float tNz = 0.5;
    if (tD < 14.0) {
        tNz = fbm(px * 0.11 + vec2(iTime * 0.35, -iTime * 1.4));
        pField = max(pField, 7.0 - tD - 2.5 * (tNz - 0.5));
    }
    float pEdge = max(pField, pSmooth);

    float energy = clamp(0.62 * wLocal + 0.55 * vNow + 0.30 * vSwell, 0.0, 1.2);
    float outside = max(-pEdge, 0.0);
    float bound = 1.0 - smoothstep(205.0, 250.0, d);
    float tight = exp(-outside / (3.5 + 5.0 * energy + 2.0 * ign)) * (0.10 + 0.10 * vEnv + 0.34 * energy + 0.22 * ign);
    float wide = exp(-outside / (14.0 + 12.0 * energy + 6.0 * ign)) * (0.025 + 0.03 * vEnv + 0.10 * energy + 0.07 * ign);
    rgb += glow(orbTint(vEnv, energy) * (tight + wide) * gGain) * weight * bound;

    if (pField > -1.3) {
        float mBody = smoothstep(-1.3, 1.3, pField);

        vec2 wp = px * 0.020 + vec2(f1, f2) * 2.25 + vec2(0.0, iTime * 0.9);
        float swirl = fbm(wp * 1.45);
        float ridge = smoothstep(0.55, 0.62, swirl);
        float innerHot = 1.0 - smoothstep(1.8, mix(10.0, 19.0, surge), d);

        vec3 pCol = mix(vec3(0.032, 0.46, 0.34), vec3(0.14, 0.96, 0.90), smoothstep(0.32, 0.41, swirl));
        pCol = mix(pCol, vec3(0.12, 1.36, 0.96), clamp(wLocal * 0.55, 0.0, 0.55));
        pCol = mix(pCol, vec3(0.46, 1.42, 1.35), ridge * 0.72);
        pCol = mix(pCol, vec3(1.15, 1.95, 1.88), innerHot * (0.78 + 0.16 * wLocal));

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
        float voidCut = smoothstep(0.515, 0.545, voidNoise) * midZone * (1.0 - vEnv) * (1.0 - inner);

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

        if (tD < 14.0) {
            float rag = fbm(px * 0.075 + vec2(f1 * 1.6, iTime * 0.55 - f2));
            float core = 1.0 - smoothstep(-0.5, 0.5, tD - (1.6 + 4.6 * rag));
            vec3 ember = vec3(0.05, 0.42, 0.40) * exp(-max(tD, 0.0) / 1.3) * (0.7 + 0.8 * wLocal);
            pCol = mix(pCol, voidCol + ember, core * 0.96);
            float ink = 1.0 - smoothstep(-0.7, 0.7, tD);
            float tickAt = D(INFO_TICK);
            float tick = (tickAt > -1e4) ? exp(-max(iTime - tickAt, 0.0) * 2.5) : 0.0;
            float heat = clamp(-tD / 1.9, 0.0, 1.0);
            vec3 inkCol = mix(vec3(0.18, 1.10, 1.00), vec3(1.15, 1.95, 1.88), clamp(0.15 + 0.7 * heat + 0.6 * (swirl - 0.45), 0.0, 1.0));
            inkCol *= (0.82 + 0.36 * tNz) * (1.0 + 0.9 * wLocal + 0.6 * ign + 0.8 * tick);
            pCol = mix(pCol, inkCol, ink);
            mBody = max(mBody, ink);
            gInk = max(gInk, ink * weight);
            gPocket = max(gPocket, core * weight);
            gInkDay = mix(vec3(0.02, 0.13, 0.17), vec3(0.0, 0.42, 0.40), clamp(0.15 + 0.7 * wLocal + 0.5 * ign + 0.8 * tick + 0.5 * (tNz - 0.5), 0.0, 1.0));
        }
        float outerRim = (1.0 - smoothstep(0.0, 4.0, pField)) * mBody;
        pCol += orbTint(vEnv, energy) * outerRim * (0.45 + 0.55 * energy + 0.35 * ign) * gGain;

        over(rgb, a, disp(pCol), mBody * 0.95 * weight);
    }
}

void drawSideKaminaCrest(vec2 px, vec2 gc, float face, float baseSurge, float vEnv, float vNow, float vSwell, float ign, float glintPos, float weight, inout vec3 rgb, inout float a) {
    if (abs(face) < 0.05) return;
    weight *= crestClearance(gc.y);
    if (weight <= 0.001) return;
    float scale = max(D(17), 0.25);
    float along = (px.y - gc.y) / scale;
    float outD = (px.x - gc.x) / (face * scale) + GLYPH_C;
    if (abs(along) >= 78.0 || outD <= -8.0 || outD >= 62.0) return;

    vec2 mp = vec2(abs(along), outD);
    float lit = clamp(0.20 + 1.10 * vNow + 0.45 * vSwell + 0.20 * vEnv + 1.10 * ign, 0.0, 2.0);
    float s = mix(0.96, 1.02, baseSurge) + 0.05 * vNow + 0.04 * ign;
    vec2 p0 = vec2(0.0, 3.5 * s);
    vec2 p1 = vec2(35.0 * s, 23.0 * s);
    vec2 p2 = vec2(15.5 * s, 5.5 * s);
    vec2 p3 = vec2(0.0, 12.2 * s);
    float dV = min(sdTriangle(mp, p0, p1, p2), sdTriangle(mp, p0, p2, p3));

    float win = (1.0 - smoothstep(58.0, 78.0, abs(along))) * (1.0 - smoothstep(46.0, 62.0, outD)) * smoothstep(-8.0, -2.0, outD);
    float dOut = max(dV, 0.0);
    win *= (D(14) > 0.5) ? smoothstep(3.0 * scale, 16.0 * scale, abs(px.x - D(15))) : 1.0;
    float flareCov = exp(-dOut / (2.2 + 2.6 * lit)) * clamp(0.18 + 0.42 * lit, 0.0, 0.85) * win;
    over(rgb, a, disp(vec3(0.95, 0.07, 0.16) * (0.55 + 0.35 * lit)), flareCov * weight);
    float haloW = exp(-dOut / (8.0 + 8.0 * lit));
    float haloK = clamp(haloW * (0.35 + 0.30 * lit), 0.0, 0.85) * weight * win;
    vec3 haloRgb = rgb;
    float haloA = a;
    over(haloRgb, haloA, vec3(1.0, 0.78, 0.83), haloK * 0.7);
    float day = svDayMix(63);
    rgb = mix(rgb * mix(vec3(1.0), vec3(1.0, 0.50, 0.56), haloK), haloRgb, day);
    a = mix(a, haloA, day);
    rgb += glow(vec3(0.42, 0.03, 0.08) * haloW * (0.15 + 0.55 * lit)) * weight * win;

    float mInk = 1.0 - smoothstep(1.6, 2.8, dV);
    float mFill = 1.0 - smoothstep(-0.6, 0.6, dV);
    if (mInk > 0.01) {
        float depth = clamp(-dV / 4.0, 0.0, 1.0);
        float edgeIn = smoothstep(-2.4, -0.4, dV) * mFill;
        vec3 vCol = mix(vec3(0.82, 0.05, 0.13), vec3(1.10, 0.13, 0.20), smoothstep(4.0, 22.0, outD));
        vCol *= 0.80 + 0.32 * lit;
        vCol = mix(vCol, vec3(1.55, 0.36, 0.28), depth * clamp(lit * 0.45, 0.0, 0.80));
        vCol += vec3(0.65, 0.16, 0.12) * edgeIn * (0.15 + 0.45 * lit);
        float gx = mp.x * 0.62 + mp.y * 0.78;
        float idleGlint = exp(-pow((gx - (-14.0 + 74.0 * fract(iTime * 0.27))) / 3.2, 2.0)) * (0.16 + 0.24 * lit);
        float ignGlint = exp(-pow((gx - glintPos) / 3.8, 2.0)) * ign * 1.1;
        vCol += vec3(1.10, 0.62, 0.55) * (idleGlint + ignGlint);
        over(rgb, a, disp(vec3(0.004, 0.003, 0.012)), mInk * 0.96 * weight);
        over(rgb, a, disp(vCol), mFill * weight);
    }
}

void drawFocusedFrame(vec2 p, vec4 rect, vec2 orig, float dRect, float dOth, float baseSurge, float vEnv, float vNow, float vSwell, float ign, float sampleAt, float sampleDt, float weight, inout vec3 rgb, inout float a) {
    if (weight <= 0.001) return;
    float sideDir = crestSideDir(rect, orig);
    float anchorY = crestAnchorY(rect);
    drawSpiralPlasmaAura(p, rect, screenDist(p, orig), dOth, baseSurge, vEnv, vNow, vSwell, ign, sampleAt, sampleDt, sideDir, anchorY, weight, rgb, a);
    over(rgb, a, vec3(0.0), exp(-dRect * 0.28) * 0.55 * 0.40 * weight);
    if (dRect < 3.0) {
        float scale = max(D(17), 0.25);
        float pDist = perimDistFromSide(p, rect, sideDir, anchorY);
        float wLocal = (vEnv > 0.001) ? vEnv * voiceWave(pDist / (6200.0 * scale), sampleAt, sampleDt) : 0.0;
        vec3 rimBase = mix(vec3(0.28, 1.45, 1.38), vec3(0.32, 1.72, 1.24), clamp(wLocal * 0.85, 0.0, 1.0));
        vec3 rimCol = mix(rimBase, vec3(1.25, 1.95, 1.88), 1.0 - smoothstep(0.0, 1.2, dRect));
        over(rgb, a, disp(rimCol), (1.0 - smoothstep(1.2, 2.4, dRect)) * weight);
    }
}

vec3 svHero(vec2 p, vec4 fr, vec2 orig) {
    vec2 hs = (fr.zw - fr.xy) * 0.5;
    vec2 gc = vec2(mix(fr.x, fr.z, 0.46), min(fr.w + 88.0, orig.y + iResolution.y - 14.0));
    vec2 rel = p - gc;
    float c = cos(-0.042), s = sin(-0.042);
    vec2 rp = vec2(c * rel.x + s * rel.y, -s * rel.x + c * rel.y);
    float rx = max(hs.x * 1.48, 490.0);
    float r = length(rp / vec2(rx, 48.0));
    if (r > 2.15) return vec3(0.0);
    float disc = exp(-r * 2.45) * 0.73;
    float core = exp(-r * r * 24.0) * 2.4 + exp(-r * 6.0) * 0.75;
    float eq = exp(-abs(rp.y) / 6.0) * exp(-abs(rp.x) / (rx * 0.82)) * 1.35;
    return vec3(1.12, 0.96, 1.32) * core + vec3(0.32, 0.36, 0.96) * (disc * 0.9 + eq * 0.72) + vec3(0.14, 0.10, 0.44) * exp(-r * 1.35) * 0.16;
}

vec4 svOut(vec3 rgb, float a, vec3 under) {
    vec4 o = vec4(clamp(rgb, 0.0, 1.0), clamp(a, 0.0, 1.0));
    float day = svDayMix(63);
    return day > 0.001 ? mix(o, svDayOverlay(o.rgb, o.a, under), day) : o;
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 orig = vec2(D(0), D(1));
    gOrig = orig;
    vec2 p = vec2(fragCoord.x, iResolution.y - fragCoord.y) + orig;
    int fIdx = int(floor(D(2) + 0.5));
    int oIdx = int(floor(D(3) + 0.5));

    float dtSw = iTime - D(4);
    bool started = D(4) > -1e4 && dtSw >= 0.0;
    bool switching = started && dtSw < SW_T;
    float u = switching ? clamp(dtSw / SW_T, 0.0, 1.0) : 1.0;
    float e = 1.0 - (1.0 - u) * (1.0 - u);
    float ign = started ? smoothstep(0.0, 0.07, dtSw) * exp(-max(dtSw - 0.07, 0.0) * 4.2) * (1.0 - smoothstep(1.1, 1.5, dtSw)) : 0.0;
    float glintPos = mix(-12.0, 62.0, clamp((dtSw - 0.05) / 0.38, 0.0, 1.0));
    float swEnv = switching ? smoothstep(0.0, 0.2, u) * pow(1.0 - u, 2.0) : 0.0;

    vec2 sdir = vec2(D(29), D(30));
    bool hasDir = length(sdir) > 0.5;
    sdir = hasDir ? normalize(sdir) : vec2(0.0);

    float vEnv = voiceEnvelope();
    float sampleAt = D(12);
    float sampleDt = D(13);
    float vNow = vEnv * voiceSmooth(D(8), D(9), sampleAt, sampleDt, 2.8);
    float vSwell = vEnv * voiceSmooth(D(10), D(11), sampleAt, sampleDt, 1.6);
    float g = clamp(0.18 + 0.16 * swEnv, 0.0, 1.0);
    float baseSurge = 1.0 - pow(1.0 - g, 2.0);

    bool hasF = winShown(fIdx);
    vec4 fr = hasF ? winRect(fIdx, orig) : vec4(0.0);
    bool hasO = switching && oIdx != fIdx && winShown(oIdx);
    vec4 orr = hasO ? winRect(oIdx, orig) : vec4(0.0);

    float wNew = hasF ? (switching ? revealAt(p, fr, sdir, hasDir, e) : 1.0) : 0.0;
    float wOld = hasO ? keepAt(p, orr, sdir, hasDir, e) : 0.0;

    float dF = hasF ? boxSDF(p, fr) : 1e6;
    float dO = hasO ? boxSDF(p, orr) : 1e6;
    float dOther = 1e6;
    for (int i = 0; i < 8; i++) {
        if (i == fIdx || !winShown(i)) continue;
        dOther = min(dOther, boxSDF(p, winRect(i, orig)));
    }

    vec3 rgb = vec3(0.0);
    float a = 0.0;

    if (dF < 0.0) {
        float edgeIn = -dF;
        if (edgeIn < 4.0 && wNew < 0.999) {
            over(rgb, a, disp(vec3(0.05, 0.06, 0.12)), exp(-edgeIn / 0.9) * 0.6 * (1.0 - wNew));
        }
        if (edgeIn < 5.0) {
            over(rgb, a, disp(vec3(0.32, 1.35, 1.28)), exp(-edgeIn / 1.25) * 0.42 * wNew);
        }
        if (switching && hasDir && edgeIn < 7.0) {
            float s = sweepCoord(p, fr, sdir);
            float ext = sweepExtent(fr, sdir);
            float flare = exp(-pow((s - (sweepFront(e) - 0.5 * SW_B)) * ext / 12.0, 2.0)) * (1.0 - e) * smoothstep(0.0, 0.08, u);
            rgb += glow(orbTint(0.0, 1.0) * flare * exp(-edgeIn / 2.2) * 1.4);
        }
        fragColor = svOut(rgb, a, vec3(0.0));
        return;
    }

    if (dOther < 0.0) {
        float edgeIn = -dOther;
        float oldIn = (hasO && dO < 0.0) ? wOld : 0.0;
        if (edgeIn < 4.0) {
            over(rgb, a, disp(vec3(0.05, 0.06, 0.12)), exp(-edgeIn / 0.9) * 0.6 * (1.0 - oldIn));
        }
        if (oldIn > 0.001 && edgeIn < 5.0) {
            over(rgb, a, disp(vec3(0.32, 1.35, 1.28)), exp(-edgeIn / 1.25) * 0.42 * oldIn);
        }
        fragColor = svOut(rgb, a, vec3(0.0));
        return;
    }

    for (int i = 0; i < 8; i++) {
        if (!winShown(i)) continue;
        vec4 r = winRect(i, orig);
        float dimW = 1.0;
        if (i == fIdx) dimW = 1.0 - (switching ? revealAt(p, r, sdir, hasDir, e) : 1.0);
        else if (hasO && i == oIdx) dimW = 1.0 - wOld;
        if (dimW <= 0.001) continue;
        float d = boxSDF(p, r);
        over(rgb, a, vec3(0.0), exp(-d * 0.048) * 0.62 * dimW);
        if (d < 2.2) over(rgb, a, disp(vec3(0.07, 0.08, 0.15)), (1.0 - smoothstep(1.1, 1.9, d)) * dimW);
    }

    if (hasO && wOld > 0.001) drawFocusedFrame(p, orr, orig, dO, otherDist(p, orig, oIdx), baseSurge, vEnv, vNow, vSwell, 0.0, sampleAt, sampleDt, wOld, rgb, a);
    if (hasF) {
        drawFocusedFrame(p, fr, orig, dF, dOther, baseSurge, vEnv, vNow, vSwell, ign, sampleAt, sampleDt, wNew, rgb, a);
        if (switching && hasDir && dF < 240.0) {
            float s = sweepCoord(p, fr, sdir);
            float ext = sweepExtent(fr, sdir);
            float flare = exp(-pow((s - (sweepFront(e) - 0.5 * SW_B)) * ext / 14.0, 2.0)) * (1.0 - e) * smoothstep(0.0, 0.08, u);
            float near = exp(-dF / 26.0);
            rgb += glow(orbTint(vEnv, 1.0) * flare * near * 0.75);
        }
    }

    float cScale = max(D(17), 0.25);
    vec4 crT = dataRect(CREST_FOCUS);
    vec4 crF = (switching && rectValid(crT)) ? crT : fr;
    vec4 crO = dataRect(CREST_PREV);
    float sdF = hasF ? crestSideDir(crF, orig) : 0.0;
    float sdO = (switching && rectValid(crO)) ? crestSideDir(crO, orig) : 0.0;
    bool onF = abs(sdF) > 0.5;
    bool onO = abs(sdO) > 0.5;
    vec2 gF = onF ? glyphPivot(crF, sdF) : vec2(0.0);
    vec2 gO = onO ? glyphPivot(crO, sdO) : vec2(0.0);
    vec2 gc = gF;
    float face = sdF;
    float cw = onF ? 1.0 : 0.0;
    if (switching) {
        if (onO && onF && glidePathClear(gO, gF)) {
            gc = mix(gO, gF, e);
            float fl = clamp((dtSw - SW_T * (1.0 - sqrt(0.5))) / 0.06 + 0.5, 0.0, 1.0);
            face = (sdO == sdF) ? sdF : ((fl < 0.5) ? sdO : sdF) * max(abs(cos(PI * fl)), 0.6);
        } else if (onO) {
            bool late = e >= 0.5;
            gc = late ? gF : gO;
            face = late ? sdF : sdO;
            cw = late ? (onF ? smoothstep(0.5, 1.0, e) : 0.0) : 1.0 - smoothstep(0.0, 0.5, e);
        } else {
            cw = onF ? smoothstep(0.03, 0.30, dtSw) : 0.0;
        }
    }
    float jn = 0.0;
    if (D(14) > 0.5) {
        vec2 q = (p - vec2(D(15), D(16))) / (40.0 * cScale);
        jn = exp(-0.5 * dot(q, q));
    }
    if (cw > 0.001) {
        vec2 q = (p - gc - vec2(face * (18.0 - GLYPH_C) * cScale, 0.0)) / (36.0 * cScale);
        jn = max(jn, cw * exp(-0.5 * dot(q, q)));
    }
    rgb = kneeCap(rgb, jn);
    vec4 lit = svOut(rgb, a, hasF ? disp(svHero(p, fr, orig)) : vec3(0.0));
    rgb = lit.rgb;
    a = lit.a;
    float dayInk = svDayMix(63);
    if (dayInk > 0.001 && gPocket + gInk > 0.001) {
        over(rgb, a, svDayAt(vec3(0.0), 0.60), gPocket * dayInk * 0.92);
        over(rgb, a, gInkDay, gInk * dayInk);
    }
    if (cw > 0.001) drawSideKaminaCrest(p, gc, face, baseSurge, vEnv, vNow, vSwell, ign * smoothstep(0.03, 0.30, dtSw), glintPos, cw, rgb, a);

    if (D(14) > 0.5) {
        float scale = max(D(17), 0.25);
        float seamX = D(15);
        int bc = int(floor(D(18) + 0.5));
        if (abs(p.x - seamX) < 40.0 * scale) {
            float dBead = 1e5;
            for (int i = 0; i < 6; i++) {
                if (i >= bc) break;
                float by = D(19 + i);
                if (by < -1e4) continue;
                dBead = min(dBead, sdRBox(p, vec2(seamX, by), vec2(24.0, 26.0) * scale, 8.0 * scale));
            }
            float k = 1.0 - 0.85 * (1.0 - smoothstep(0.0, 12.0 * scale, dBead));
            rgb *= k;
            a *= k;
        }
    }

    vec4 clearBox = vec4(D(25), D(26), D(27), D(28));
    if (clearBox.x > -1e4 && clearBox.z > clearBox.x) {
        float k = 1.0 - 0.88 * (1.0 - smoothstep(0.0, 28.0, boxSDF(p, clearBox)));
        rgb *= k;
        a *= k;
    }

    fragColor = vec4(clamp(rgb, 0.0, 1.0), clamp(a, 0.0, 1.0));
}
