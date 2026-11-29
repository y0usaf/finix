#define PI 3.14159265359

float D(int i) { return iData[i >> 2][i & 3]; }

float sm(float a, float b, float x) {
    float u = clamp((x - a) / (b - a), 0.0, 1.0);
    return u * u * (3.0 - 2.0 * u);
}

float smin(float a, float b, float k) {
    if (k <= 0.001) return min(a, b);
    float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    return mix(b, a, h) - k * h * (1.0 - h);
}

float easeKinetic(float t) {
    float c = clamp(t, 0.0, 1.0);
    float u = 1.0 - c;
    float base = 1.0 - u * u * u;
    float over = 0.07 * sin(c * PI) * u;
    return clamp(base + over, 0.0, 1.08);
}

float sd_rbox(vec2 p, vec4 box, float r) {
    vec2 c = 0.5 * (box.xy + box.zw);
    vec2 h = 0.5 * (box.zw - box.xy);
    vec2 q = abs(p - c) - max(h - vec2(r), vec2(0.0));
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec2 sd_rbox_normal(vec2 p, vec4 box, float r) {
    vec2 c = 0.5 * (box.xy + box.zw);
    vec2 h = 0.5 * (box.zw - box.xy);
    vec2 d = p - c;
    vec2 q = abs(d) - max(h - vec2(r), vec2(0.0));
    vec2 s = vec2(d.x < 0.0 ? -1.0 : 1.0, d.y < 0.0 ? -1.0 : 1.0);
    if (q.x > 0.0 || q.y > 0.0) {
        return normalize(max(q, 0.0) + vec2(0.0001)) * s;
    }
    return (q.x > q.y) ? vec2(s.x, 0.0) : vec2(0.0, s.y);
}

float sd_triangle(vec2 p, vec2 p0, vec2 p1, vec2 p2) {
    vec2 e0 = p1 - p0, e1 = p2 - p1, e2 = p0 - p2;
    vec2 v0 = p - p0, v1 = p - p1, v2 = p - p2;
    vec2 pq0 = v0 - e0 * clamp(dot(v0, e0) / dot(e0, e0), 0.0, 1.0);
    vec2 pq1 = v1 - e1 * clamp(dot(v1, e1) / dot(e1, e1), 0.0, 1.0);
    vec2 pq2 = v2 - e2 * clamp(dot(v2, e2) / dot(e2, e2), 0.0, 1.0);
    float s = sign(e0.x * e2.y - e0.y * e2.x);
    vec2 d = min(min(vec2(dot(pq0, pq0), s * (v0.x * e0.y - v0.y * e0.x)),
                     vec2(dot(pq1, pq1), s * (v1.x * e1.y - v1.y * e1.x))),
                     vec2(dot(pq2, pq2), s * (v2.x * e2.y - v2.y * e2.x)));
    return -sqrt(d.x) * sign(d.y);
}

float sd_chevron(vec2 q, float ang, float scale) {
    vec2 qs = q / max(scale, 0.01);
    float ca = cos(-ang);
    float sa = sin(-ang);
    vec2 rq = vec2(ca * qs.x - sa * qs.y, sa * qs.x + ca * qs.y);
    vec2 sq = vec2(rq.x, abs(rq.y));
    return sd_triangle(sq, vec2(6.2, 0.0), vec2(-4.8, 6.2), vec2(-1.6, 0.0)) * scale;
}

vec4 winBox(int i, vec2 orig) {
    vec4 w = iWindow[i];
    float top = iResolution.y - (w.y + w.w);
    return vec4(w.x + orig.x, top + orig.y, w.x + w.z + orig.x, top + w.w + orig.y);
}

bool winShown(int i) {
    return i >= 0 && i < iWindowCount && iWindow[i].z > 1.0 && iWindow[i].w > 1.0;
}

float winDocked(int i, vec4 b, bool allowGlide) {
    if (allowGlide) return 1.0;
    vec2 rest = vec2(D(40 + i * 2), D(41 + i * 2));
    if (rest.x < -5000.0) return 1.0;
    return 1.0 - sm(2.0, 22.0, length(b.xy - rest));
}

float perimCoord(vec2 p, vec4 b, out float P) {
    float w = max(b.z - b.x, 1.0);
    float h = max(b.w - b.y, 1.0);
    P = 2.0 * (w + h);
    vec2 c = clamp(p, b.xy, b.zw);
    float dt = b.y - p.y;
    float dr = p.x - b.z;
    float db = p.y - b.w;
    float dl = b.x - p.x;
    float m = max(max(dt, dr), max(db, dl));
    if (m == dt) return c.x - b.x;
    if (m == dr) return w + (c.y - b.y);
    if (m == db) return w + h + (b.z - c.x);
    return 2.0 * w + h + (b.w - c.y);
}

vec2 perimFromWeld(vec2 p, vec4 b, float sideSign, float coreY) {
    float w = max(b.z - b.x, 1.0);
    float h = max(b.w - b.y, 1.0);
    float P;
    float u = perimCoord(p, b, P);
    float wy = clamp(coreY, b.y + 40.0, b.w - 40.0);
    float uWeld = (sideSign > 0.0)
        ? (2.0 * w + h + (b.w - wy))
        : (w + (wy - b.y));
    float du = abs(u - uWeld);
    float q = min(du, P - du);
    return vec2(q, 0.5 * P);
}

vec2 perimFromEdgeY(vec2 p, vec4 b, float vDir) {
    float w = max(b.z - b.x, 1.0);
    float h = max(b.w - b.y, 1.0);
    float P;
    float u = perimCoord(p, b, P);
    float uStart = (vDir >= 0.0) ? (0.5 * w) : (w + h + 0.5 * w);
    float du = abs(u - uStart);
    float q = min(du, P - du);
    return vec2(q, 0.5 * P);
}

vec2 perimFromEdgeX(vec2 p, vec4 b, float hDir) {
    float w = max(b.z - b.x, 1.0);
    float h = max(b.w - b.y, 1.0);
    float P;
    float u = perimCoord(p, b, P);
    float uStart = (hDir >= 0.0) ? (2.0 * w + h + 0.5 * h) : (w + 0.5 * h);
    float du = abs(u - uStart);
    float q = min(du, P - du);
    return vec2(q, 0.5 * P);
}

vec2 perimFromBarCore(vec2 p, vec4 b, float coreX) {
    float w = max(b.z - b.x, 1.0);
    float h = max(b.w - b.y, 1.0);
    float P;
    float u = perimCoord(p, b, P);
    float margin = min(40.0, 0.5 * w);
    float wx = clamp(coreX, b.x + margin, b.z - margin);
    float uWeld = w + h + (b.z - wx);
    float du = abs(u - uWeld);
    float q = min(du, P - du);
    return vec2(q, 0.5 * P);
}

float sampleVoiceHistIdx(float idx) {
    if (idx <= -1.0 || idx >= 15.5) return 0.0;
    if (idx < 0.0) {
        return D(24) * (1.0 + idx);
    }
    int i0 = int(floor(idx));
    int i1 = min(i0 + 1, 15);
    float f = fract(idx);
    float v = mix(D(24 + i0), D(24 + i1), f);
    if (idx > 14.5) v *= clamp(15.5 - idx, 0.0, 1.0);
    return v;
}

float voiceRadialEnergy(float u, float dtSample, float vEnv) {
    if (u <= 0.0 || u >= 1.0 || vEnv <= 0.002) return 0.0;
    float idx = u * 15.0 - dtSample * 26.0;
    float raw = sampleVoiceHistIdx(idx);
    float clean = sm(0.01, 0.045, raw) * raw;
    if (clean <= 0.001) return 0.0;
    float ridge = 0.84 + 0.16 * cos(idx * 2.1);
    float fadeEdge = sm(0.0, 0.06, u) * (1.0 - sm(0.74, 1.0, u));
    return clean * ridge * fadeEdge * vEnv;
}

void over(inout vec3 dstRgb, inout float dstA, vec3 srcRgb, float srcA) {
    float a = clamp(srcA, 0.0, 1.0);
    dstRgb = srcRgb * a + dstRgb * (1.0 - a);
    dstA = a + dstA * (1.0 - a);
}

vec4 shadeArmor(vec2 p, vec4 box, float winR, float dOuter, float dWin, float dOcc,
                float outerInkW, float innerInkW, vec3 cHi, vec3 cMid, vec3 cLo,
                vec3 cSpec, vec3 cInset, vec3 ink, float maskA) {
    if (dOuter > 1.0 || maskA <= 0.001) return vec4(0.0);
    float cov = (1.0 - sm(-0.6, 0.6, dOuter)) * sm(-0.6, 0.6, dWin) * sm(-1.8, -0.4, dOcc) * maskA;
    if (cov <= 0.001) return vec4(0.0);

    vec2 u = clamp((p - box.xy) / max(box.zw - box.xy, vec2(1.0)), 0.0, 1.0);
    float diag = u.x * 0.44 + u.y * 0.56;
    vec3 fill = (diag < 0.28) ? cHi : ((diag < 0.72) ? cMid : cLo);

    vec2 en = sd_rbox_normal(p, box, winR);
    float lit = -(en.x * 0.62 + en.y * 0.78);
    if (dOuter > -(outerInkW + 2.2) && lit > 0.18) {
        fill = mix(fill, cSpec, 0.82);
    } else if (dOuter > -(outerInkW + 2.0) && lit < -0.22) {
        fill = mix(fill, cInset, 0.70);
    }

    float outerInk = sm(-(outerInkW + 0.5), -(outerInkW - 0.5), dOuter);
    float innerInk = 1.0 - sm(innerInkW - 0.5, innerInkW + 0.5, dWin);
    vec3 rgb = mix(fill, ink, max(outerInk, innerInk));
    return vec4(rgb, cov);
}

vec4 shadeCore(vec2 p, vec2 center, vec2 halfSz, float coreR, float vPulse,
               float arrowFrom, float arrowTo, float arrowRotStart, float arrowRotDur,
               vec3 iceSpec, vec3 voiceHi, vec3 voiceMid, vec3 voiceLo, vec3 ink) {
    vec4 coreInner = vec4(center.x - halfSz.x, center.y - halfSz.y,
                          center.x + halfSz.x, center.y + halfSz.y);
    float dCore = sd_rbox(p, coreInner, coreR);
    if (dCore >= 0.8) return vec4(0.0);

    vec3 cRgb = vec3(0.0);
    float cA = 0.0;
    float coreClip = 1.0 - sm(-0.6, 0.6, dCore);

    if (vPulse > 0.004) {
        vec2 cp = (p - center) / max(halfSz, vec2(1.0));
        float cr = length(cp);
        vec3 vFill = (cr < 0.35) ? voiceHi : ((cr < 0.72) ? voiceMid : voiceLo);
        over(cRgb, cA, vFill, coreClip * clamp(vPulse * 1.15, 0.0, 0.92));
    }

    float dtRot = iTime - arrowRotStart;
    bool rotActive = (arrowRotStart > -1e4) && (dtRot >= 0.0) && (dtRot < arrowRotDur);
    float tRot = rotActive ? clamp(dtRot / arrowRotDur, 0.0, 1.0) : 1.0;
    float ang = rotActive ? mix(arrowFrom, arrowTo, easeKinetic(tRot)) : arrowTo;
    float rotPop = rotActive ? (0.14 * sin(tRot * PI)) : 0.0;
    float arrowScale = 1.0 + 0.28 * clamp(vPulse, 0.0, 1.0) + rotPop;

    vec2 aq = p - center;
    float dHi = sd_chevron(aq - vec2(1.1, 1.3), ang, arrowScale);
    float hiCov = (1.0 - sm(-0.5, 0.5, dHi)) * coreClip;
    if (hiCov > 0.002) {
        over(cRgb, cA, iceSpec, hiCov * 0.78);
    }

    float dArr = sd_chevron(aq, ang, arrowScale);
    float arrCov = (1.0 - sm(-0.5, 0.5, dArr)) * coreClip;
    if (arrCov > 0.002) {
        float energyGlow = clamp(max(vPulse * 1.15, rotPop * 3.5), 0.0, 1.0);
        vec3 aCol = ink;
        if (energyGlow > 0.03 && dArr < -1.3) {
            float innerMask = 1.0 - sm(-2.2, -1.2, dArr);
            vec3 eCol = (vPulse > 0.04) ? mix(voiceHi, iceSpec, sm(0.35, 0.85, vPulse)) : iceSpec;
            aCol = mix(ink, eCol, innerMask * energyGlow * 0.90);
        }
        over(cRgb, cA, aCol, arrCov);
    }
    return vec4(clamp(cRgb, 0.0, 1.0), clamp(cA, 0.0, 1.0));
}

void drawStar(inout vec3 outRgb, inout float outA, vec2 gp, float starSz, float dAllWin,
              vec3 iceSpec, vec3 cyanHi, vec3 ink) {
    float dStar = min(
        abs(gp.x) * 0.42 + abs(gp.y) * 1.25,
        abs(gp.x) * 1.25 + abs(gp.y) * 0.42
    ) - starSz;
    if (dStar < 1.5 && dAllWin > -0.2) {
        float sCov = (1.0 - sm(-0.6, 0.6, dStar)) * sm(-0.3, 0.4, dAllWin);
        float sInk = sm(-2.8, -1.8, dStar);
        vec3 sCol = (dStar < -starSz * 0.45) ? iceSpec : cyanHi;
        over(outRgb, outA, mix(sCol, ink, sInk), sCov);
    }
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 orig = vec2(D(19), D(20));
    vec2 p = vec2(fragCoord.x, iResolution.y - fragCoord.y) + orig;

    bool lm = D(0) > 0.5;
    int focusIdx = int(floor(D(1) + 0.5));
    int oldIdx = int(floor(D(2) + 0.5));
    float sideSign = D(3);

    float swStart = D(4);
    float swDur = max(D(5), 0.05);
    float swFlow = D(6);
    float swFrom = D(7);

    float vActive = D(8);
    float vSince = D(9);
    float vFade = D(10);
    float vSettle = max(D(11), 0.05);
    float vLevel = D(12);
    float vPeak = D(13);

    vec4 spineBox = vec4(D(14), D(15), D(16), D(17));
    float spineCx = 0.5 * (spineBox.x + spineBox.z);
    float coreY = D(18);
    float winR = max(D(21), 2.0);

    bool hasSpine = D(58) > 0.5;
    float vSampleAt = D(59);
    float arrowFrom = D(60);
    float arrowTo = D(61);
    float arrowRotStart = D(62);
    float arrowRotDur = max(D(63), 0.05);
    bool isVertical = D(64) > 0.5;
    float vDir = (D(65) >= 0.0) ? 1.0 : -1.0;
    float vOldCy = D(66);
    float vNewCy = D(67);
    float layoutMoveEnd = D(68);
    float hDir = (D(69) >= 0.0) ? 1.0 : -1.0;
    bool hasBarCore = D(70) > 0.5;
    vec2 barCorePos = vec2(D(71), D(72));
    vec4 botBarBox = vec4(D(73), D(74), D(75), D(76));
    vec4 topBarBox = vec4(D(77), D(78), D(79), D(80));
    bool hasBotBar = botBarBox.z > botBarBox.x + 1.0;
    bool hasTopBar = topBarBox.z > topBarBox.x + 1.0;

    vec3 ink = vec3(0.024, 0.035, 0.071);
    vec3 shadowCol = vec3(0.016, 0.027, 0.059);
    vec3 iceSpec = lm ? vec3(1.000, 1.000, 1.000) : vec3(0.949, 0.988, 1.000);
    vec3 cyanHi = lm ? vec3(0.690, 0.969, 1.000) : vec3(0.722, 0.973, 1.000);
    vec3 cyanMid = lm ? vec3(0.114, 0.698, 1.000) : vec3(0.133, 0.722, 1.000);
    vec3 cobaltLo = lm ? vec3(0.071, 0.306, 0.761) : vec3(0.075, 0.322, 0.769);
    vec3 cobaltInset = vec3(0.039, 0.165, 0.431);

    vec3 unfHi = lm ? vec3(0.957, 0.976, 1.000) : vec3(0.290, 0.396, 0.580);
    vec3 unfMid = lm ? vec3(0.769, 0.851, 0.949) : vec3(0.157, 0.224, 0.353);
    vec3 unfLo = lm ? vec3(0.522, 0.639, 0.800) : vec3(0.078, 0.122, 0.212);
    vec3 unfInset = lm ? vec3(0.110, 0.208, 0.400) : vec3(0.031, 0.071, 0.149);

    vec3 voiceHi = vec3(1.000, 0.659, 0.784);
    vec3 voiceMid = lm ? vec3(0.910, 0.157, 0.400) : vec3(0.949, 0.220, 0.455);
    vec3 voiceLo = vec3(0.620, 0.078, 0.282);

    float vEnv = 0.0;
    if (vActive > 0.5) {
        vEnv = sm(0.0, 0.12, max(0.0, iTime - vSince));
    } else if (vFade >= 0.0) {
        float ft = clamp((iTime - vFade) / vSettle, 0.0, 1.0);
        vEnv = pow(1.0 - ft, 2.2);
    }
    float dtSample = max(0.0, iTime - vSampleAt);
    float vLevelClean = sm(0.008, 0.035, vLevel) * vLevel;
    float vPeakDecay = 1.0 - sm(0.45, 0.72, dtSample);
    float vPeakClean = sm(0.008, 0.035, vPeak) * vPeak * max(sm(0.01, 0.04, vLevel), vPeakDecay);
    float vAmp = vEnv * clamp(max(vLevelClean, vPeakClean * 0.65) * 1.25, 0.0, 1.35);

    float dSpine = hasSpine ? sd_rbox(p, spineBox, 8.0) : 1e6;
    float dBotBar = hasBotBar ? sd_rbox(p, botBarBox, 8.0) : 1e6;
    float dTopBar = hasTopBar ? sd_rbox(p, topBarBox, 8.0) : 1e6;
    float dBars = min(dBotBar, dTopBar);
    float dOcc = min(dSpine, dBars);

    float wipeStart = D(22);
    float wipeDur = max(D(23), 0.05);
    float wipeActive = D(57);
    float wt = clamp((iTime - wipeStart) / wipeDur, 0.0, 1.0);
    bool wiping = (wipeActive > 0.5) && (iTime >= wipeStart) && (wt < 1.0);

    if (hasSpine && dSpine < -1.0) {
        fragColor = shadeCore(p, vec2(spineCx, coreY), vec2(15.0, 17.0), 6.0,
                              vEnv * vLevelClean, arrowFrom, arrowTo, arrowRotStart, arrowRotDur,
                              iceSpec, voiceHi, voiceMid, voiceLo, ink);
        return;
    }

    if (dBars < -1.0) {
        if (hasBarCore && dBotBar < -1.0) {
            fragColor = shadeCore(p, barCorePos, vec2(13.0, 13.0), 6.0,
                                  vEnv * vLevelClean, arrowFrom, arrowTo, arrowRotStart, arrowRotDur,
                                  iceSpec, voiceHi, voiceMid, voiceLo, ink);
            return;
        }
        fragColor = vec4(0.0);
        return;
    }

    float dAllWin = 1e6;
    for (int i = 0; i < 8; i++) {
        if (!winShown(i)) continue;
        vec4 b = winBox(i, orig);
        dAllWin = min(dAllWin, sd_rbox(p, b, winR));
    }

    vec3 outRgb = vec3(0.0);
    float outA = 0.0;

    if (wiping) {
        vec2 uv = fragCoord / max(iResolution.xy, vec2(1.0));
        float diag = uv.x * 0.62 + (1.0 - uv.y) * 0.38;
        float s = lm ? diag : (1.0 - diag);
        float ease = 1.0 - pow(1.0 - wt, 3.0);
        float front = mix(-0.08, 1.12, ease);
        float df = s - front;
        if (df >= -0.056 && df <= 0.014) {
            vec3 wCol;
            if (df > 0.008 || df < -0.051 || abs(df + 0.006) < 0.0018 || abs(df + 0.028) < 0.0018) {
                wCol = ink;
            } else if (df > -0.006) {
                wCol = iceSpec;
            } else if (df > -0.028) {
                wCol = cyanMid;
            } else {
                wCol = cobaltLo;
                vec2 dotCell = mod(fragCoord, 10.0) - 5.0;
                if (length(dotCell) < 2.2) wCol = ink;
            }
            float ribA = (dAllWin < -0.5) ? 0.92 : 1.0;
            fragColor = vec4(wCol * ribA, ribA);
            return;
        }
    }

    if (dAllWin < -0.5) {
        fragColor = vec4(0.0);
        return;
    }

    if (vEnv > 0.004 && vAmp > 0.002) {
        float gutterMask = sm(-0.4, 1.0, dAllWin) * sm(-0.4, 1.0, dOcc);
        float uRad = -1.0;
        float uRadSh = -1.0;
        float spanR = 210.0;
        vec2 nd = vec2(0.0, -1.0);

        if (hasSpine) {
            vec2 dp = (p - vec2(spineCx, coreY)) * vec2(1.0, 0.38);
            float r = length(dp);
            vec2 dpSh = (p - vec2(spineCx + 4.0, coreY + 5.0)) * vec2(1.0, 0.38);
            float rSh = length(dpSh);
            spanR = 210.0;
            uRad = (r - 24.0) / spanR;
            uRadSh = (rSh - 24.0) / spanR;
            nd = dp / max(r, 0.001);
        } else if (focusIdx >= 0 && winShown(focusIdx)) {
            vec4 fb = winBox(focusIdx, orig);
            float dFoc = sd_rbox(p, fb, winR);
            float dFocSh = sd_rbox(p - vec2(4.0, 5.0), fb, winR);
            spanR = 88.0;
            uRad = (dFoc - 6.0) / spanR;
            uRadSh = (dFocSh - 6.0) / spanR;
            nd = sd_rbox_normal(p, fb, winR);
        } else {
            vec2 oc = orig + 0.5 * iResolution.xy;
            vec2 dp = p - oc;
            float r = length(dp);
            float rSh = length(p - (oc + vec2(4.0, 5.0)));
            spanR = 200.0;
            uRad = (r - 18.0) / spanR;
            uRadSh = (rSh - 18.0) / spanR;
            nd = dp / max(r, 0.001);
        }

        float thresh = 0.09;
        if (uRadSh > 0.0 && uRadSh < 1.0) {
            float eSh = voiceRadialEnergy(uRadSh, dtSample, vEnv);
            float eSelf = voiceRadialEnergy(uRad, dtSample, vEnv);
            if (eSh > thresh && eSelf <= thresh) {
                float shCov = sm(thresh, thresh + 0.05, eSh) * gutterMask * 0.68;
                if (shCov > 0.002) {
                    over(outRgb, outA, shadowCol, shCov);
                }
            }
        }

        if (uRad > 0.0 && uRad < 1.0) {
            float du = 2.0 / spanR;
            float e0 = voiceRadialEnergy(uRad, dtSample, vEnv);
            float e1 = voiceRadialEnergy(uRad + du, dtSample, vEnv);
            float e_1 = voiceRadialEnergy(uRad - du, dtSample, vEnv);
            float deDr = (e1 - e_1) * 0.25;
            float dIso = (thresh - e0) / max(abs(deDr), 0.012);
            if (dIso < 1.2 && e0 > 0.015) {
                float ringCov = (1.0 - sm(-0.6, 0.8, dIso)) * gutterMask;
                if (ringCov > 0.002) {
                    float lit = -(nd.x * 0.55 + nd.y * 0.83);
                    bool loud = e0 > 0.42;
                    vec3 rHi = loud ? iceSpec : voiceHi;
                    vec3 rMid = loud ? voiceHi : voiceMid;
                    vec3 rLo = loud ? voiceMid : voiceLo;
                    vec3 rCol = (lit > 0.28) ? rHi : ((lit > -0.25) ? rMid : rLo);
                    float isInk = sm(-2.4, -1.4, dIso);
                    over(outRgb, outA, mix(rCol, ink, isInk), ringCov);
                }
            }
        }

        if (hasSpine && vLevelClean > 0.008) {
            vec4 coreHaloBox = vec4(spineBox.x - 2.0, coreY - 23.0, spineBox.z + 2.0, coreY + 23.0);
            float pulseW = (3.0 + 7.5 * vLevelClean) * vEnv;
            float dHalo = sd_rbox(p, coreHaloBox, 9.0) - pulseW;
            if (dHalo < 1.0 && dSpine > -0.5) {
                float hCov = (1.0 - sm(-0.6, 0.6, dHalo)) * gutterMask * clamp(vLevelClean * 2.2 * vEnv, 0.0, 1.0);
                float hInk = sm(-2.4, -1.5, dHalo);
                vec3 hCol = mix(voiceMid, voiceHi, sm(0.35, 0.85, vLevelClean));
                over(outRgb, outA, mix(hCol, ink, hInk), hCov);
            }
        }
    }

    float dtSw = iTime - swStart;
    bool isSiphon = swFlow > 0.5;
    bool swActive = (swFlow >= -0.5) && (dtSw >= 0.0) && (dtSw < swDur + 0.09);
    bool layoutGliding = swActive || (layoutMoveEnd > -1e4 && iTime < layoutMoveEnd);

    for (int i = 0; i < 8; i++) {
        if (!winShown(i)) continue;
        vec4 b = winBox(i, orig);
        float docked = winDocked(i, b, layoutGliding);
        if (docked <= 0.01) continue;

        bool isFocusRest = (i == focusIdx) && (!swActive || dtSw >= swDur);
        if (isFocusRest) continue;

        float dWin = sd_rbox(p, b, winR);
        float unfBezel = 6.0;
        float dOuter = dWin - unfBezel;

        float dSh = sd_rbox(p - vec2(4.0, 5.0), b, winR) - unfBezel;
        float shMask = (1.0 - sm(-0.6, 0.6, dSh)) * sm(-0.4, 0.6, dOuter) * sm(-0.4, 0.6, dAllWin) * sm(-0.4, 0.6, dOcc);
        if (shMask > 0.002) {
            over(outRgb, outA, shadowCol, shMask * 0.86 * docked);
        }

        vec4 unfCol = shadeArmor(p, b, winR, dOuter, dWin, dOcc,
                                 2.0, 1.6, unfHi, unfMid, unfLo,
                                 iceSpec, unfInset, ink, docked);
        if (unfCol.a > 0.002) {
            over(outRgb, outA, unfCol.rgb, unfCol.a);
        }
    }

    if (swActive && oldIdx >= 0 && oldIdx != focusIdx && winShown(oldIdx)) {
        vec4 b = winBox(oldIdx, orig);
        float docked = winDocked(oldIdx, b, layoutGliding);
        float drainDur = isSiphon ? 0.22 : 0.11;
        float uDrain = clamp(dtSw / drainDur, 0.0, 1.0);
        if (uDrain < 1.0 && docked > 0.01) {
            float oldSide = (swFrom != 0.0) ? swFrom : ((0.5 * (b.x + b.z) < spineCx) ? -1.0 : 1.0);
            vec2 pq = isVertical
                ? perimFromEdgeY(p, b, -vDir)
                : (hasSpine ? perimFromWeld(p, b, oldSide, coreY) : perimFromEdgeX(p, b, -hDir));
            float q = pq.x;
            float Qmax = pq.y;
            float qDrain = Qmax * (1.0 - pow(uDrain, 1.45));

            float distToHead = qDrain - q;
            float activeMask = sm(-10.0, 12.0, distToHead) * docked;
            float headBulge = (isSiphon ? 4.2 : 2.4) * sin(PI * uDrain) * exp(-pow(distToHead / 68.0, 2.0));
            float bezelW = 8.0 + headBulge;

            float dWin = sd_rbox(p, b, winR);
            float dBezel = dWin - bezelW;

            float dField = dBezel;
            if (!isVertical && hasSpine) {
                float weldFade = 1.0 - sm(0.08, drainDur, dtSw);
                float gap = (oldSide < 0.0) ? (spineBox.x - b.z) : (b.x - spineBox.z);
                float wGate = sm(64.0, 10.0, gap) * sm(-10.0, -0.5, gap) * weldFade * docked;
                if (wGate > 0.01) {
                    float neckH = mix(8.0, 22.0, wGate);
                    float bx0 = (oldSide < 0.0) ? (b.z - 2.0) : (spineBox.z - 6.0);
                    float bx1 = (oldSide < 0.0) ? (spineBox.x + 6.0) : (b.x + 2.0);
                    vec4 bridge = vec4(bx0, coreY - neckH, bx1, coreY + neckH);
                    float dBridge = sd_rbox(p, bridge, 4.0);
                    float sx0 = (oldSide < 0.0) ? spineBox.x : spineCx;
                    float sx1 = (oldSide < 0.0) ? spineCx : spineBox.z;
                    vec4 sock = vec4(sx0, coreY - 46.0, sx1, coreY + 46.0);
                    float dSock = sd_rbox(p, sock, 6.0);
                    float kOld = 14.0 * wGate;
                    dField = smin(dBezel, dBridge, kOld);
                    dField = smin(dField, dSock, kOld * 0.90);
                    activeMask = max(activeMask, (1.0 - sm(-4.0, 14.0, dBridge)) * wGate);
                }
            }

            if (activeMask > 0.005) {
                vec3 cHi = cyanHi;
                vec3 cMid = cyanMid;
                vec3 cLo = cobaltLo;
                if (distToHead > -10.0 && distToHead < 130.0) {
                    if (distToHead < 44.0) {
                        cHi = iceSpec; cMid = iceSpec; cLo = cyanHi;
                    } else if (distToHead < 92.0) {
                        cHi = iceSpec; cMid = cyanHi; cLo = cyanMid;
                    }
                }
                vec4 oldCol = shadeArmor(p, b, winR, dField, dWin, dOcc,
                                         2.4, 1.8, cHi, cMid, cLo,
                                         iceSpec, cobaltInset, ink, activeMask);
                if (oldCol.a > 0.002) {
                    over(outRgb, outA, oldCol.rgb, oldCol.a);
                }
            }
        }
    }

    if (focusIdx >= 0 && winShown(focusIdx)) {
        vec4 b = winBox(focusIdx, orig);
        float docked = winDocked(focusIdx, b, layoutGliding);
        if (docked > 0.01) {
            float fSide = (sideSign != 0.0) ? sideSign : ((0.5 * (b.x + b.z) < spineCx) ? -1.0 : 1.0);
            vec2 pq = (swActive && isVertical)
                ? perimFromEdgeY(p, b, vDir)
                : (hasSpine
                    ? perimFromWeld(p, b, fSide, coreY)
                    : (swActive
                        ? perimFromEdgeX(p, b, hDir)
                        : (hasBarCore ? perimFromBarCore(p, b, barCorePos.x) : perimFromEdgeY(p, b, -1.0))));
            float q = pq.x;
            float Qmax = pq.y;

            float surgeDelay = isSiphon ? 0.03 : 0.01;
            float surgeDur = max(swDur - surgeDelay, 0.06);
            float uSurge = swActive ? clamp((dtSw - surgeDelay) / surgeDur, 0.0, 1.0) : 1.0;
            float eSurge = 1.0 - pow(1.0 - uSurge, 2.5);
            float qFront = swActive ? mix(-36.0, Qmax + 90.0, eSurge) : (Qmax + 400.0);

            float distBehind = qFront - q;
            float surgeMask = swActive ? sm(-12.0, 14.0, distBehind) : 1.0;

            float headAmp = swActive ? ((isSiphon ? 5.2 : 3.0) * (1.0 - 0.35 * uSurge) * sm(0.0, 0.08, uSurge)) : 0.0;
            float surgeBulge = headAmp * exp(-pow(max(distBehind - 22.0, -40.0) / 84.0, 2.0));

            float rimEnergy = 0.0;
            float vRipple = 0.0;
            if (vEnv > 0.003 && vAmp > 0.002) {
                vec2 pqVoice = hasSpine
                    ? perimFromWeld(p, b, fSide, coreY)
                    : (hasBarCore ? perimFromBarCore(p, b, barCorePos.x) : pq);
                float qFrac = pqVoice.x / max(pqVoice.y, 1.0);
                float hSamp = sampleVoiceHistIdx(qFrac * 15.0 - dtSample * 26.0);
                float hClean = sm(0.01, 0.045, hSamp) * hSamp;
                float liveNear = vLevelClean * (1.0 - sm(0.0, 0.45, qFrac));
                rimEnergy = max(hClean, liveNear) * vEnv;
                vRipple = 5.4 * rimEnergy;
            }

            float bezelW = 8.0 + surgeBulge + vRipple;
            float dWin = sd_rbox(p, b, winR);
            float dBezel = dWin - bezelW;

            float dField = dBezel;
            float dFieldSh = sd_rbox(p - vec2(4.0, 5.0), b, winR) - bezelW;

            if (hasSpine) {
                float gap = (fSide < 0.0) ? (spineBox.x - b.z) : (b.x - spineBox.z);
                float vertWeld = (swActive && isVertical) ? sm(0.25, 0.85, uSurge) : 1.0;
                float wGate = sm(64.0, 10.0, gap) * sm(-10.0, -0.5, gap) * docked * vertWeld;
                if (wGate > 0.01) {
                    float weldSwell = (swActive && !isVertical)
                        ? mix(6.0, isSiphon ? 18.0 : 12.0, sin(clamp(uSurge * 2.1, 0.0, 1.0) * PI))
                        : 0.0;
                    float kWeld = (14.0 + weldSwell * 0.45 + 4.5 * vAmp) * wGate;
                    float neckH = (16.0 + ((swActive && !isVertical) ? (isSiphon ? 10.0 : 6.0) * sin(clamp(uSurge * 2.0, 0.0, 1.0) * PI) : 0.0) + 5.0 * vAmp) * wGate;
                    float bx0 = (fSide < 0.0) ? (b.z - 2.0) : (spineBox.z - 6.0);
                    float bx1 = (fSide < 0.0) ? (spineBox.x + 6.0) : (b.x + 2.0);
                    vec4 bridge = vec4(bx0, coreY - neckH, bx1, coreY + neckH);
                    float sx0 = (fSide < 0.0) ? spineBox.x : spineCx;
                    float sx1 = (fSide < 0.0) ? spineCx : spineBox.z;
                    vec4 sock = vec4(sx0, coreY - 46.0, sx1, coreY + 46.0);
                    float dSock = sd_rbox(p, sock, 6.0);
                    float dBridge = sd_rbox(p, bridge, 4.0);
                    dField = smin(dBezel, dBridge, kWeld);
                    dField = smin(dField, dSock, kWeld * 0.90);

                    float dBridgeSh = sd_rbox(p - vec2(4.0, 5.0), bridge, 4.0);
                    float dSockSh = sd_rbox(p - vec2(4.0, 5.0), sock, 6.0);
                    dFieldSh = smin(dFieldSh, dBridgeSh, kWeld);
                    dFieldSh = smin(dFieldSh, dSockSh, kWeld * 0.90);

                    float weldOpen = swActive ? sm(0.0, 0.08, uSurge) : 1.0;
                    surgeMask = max(surgeMask, (1.0 - sm(-4.0, 14.0, dBridge)) * wGate * weldOpen);
                }
            }

            float finalMask = surgeMask * docked;

            float shMask = (1.0 - sm(-0.6, 0.6, dFieldSh)) * sm(-0.4, 0.6, dField) * sm(-0.4, 0.6, dAllWin) * sm(-0.4, 0.6, dOcc);
            if (shMask > 0.002 && finalMask > 0.01) {
                over(outRgb, outA, shadowCol, shMask * 0.90 * finalMask);
            }

            vec3 cHi = cyanHi;
            vec3 cMid = cyanMid;
            vec3 cLo = cobaltLo;

            if (swActive && distBehind >= -14.0 && distBehind < 310.0 && uSurge < 0.999) {
                if (distBehind < 62.0) {
                    cHi = iceSpec;
                    cMid = iceSpec;
                    cLo = cyanHi;
                } else if (distBehind < 175.0) {
                    cHi = iceSpec;
                    cMid = cyanHi;
                    cLo = cyanMid;
                } else {
                    cHi = cyanMid;
                    cMid = cobaltLo;
                    cLo = cobaltInset;
                }
            }

            if (rimEnergy > 0.008) {
                float crest = sm(0.04, 0.35, rimEnergy);
                float hiCrest = sm(0.45, 0.80, rimEnergy);
                cHi = mix(cHi, voiceHi, crest);
                cMid = mix(cMid, voiceMid, crest);
                cLo = mix(cLo, voiceLo, crest * 0.85);
                if (hiCrest > 0.05) {
                    cHi = mix(cHi, iceSpec, hiCrest * 0.85);
                }
            }

            vec4 focCol = shadeArmor(p, b, winR, dField, dWin, dOcc,
                                     2.4, 1.8, cHi, cMid, cLo,
                                     iceSpec, cobaltInset, ink, finalMask);
            if (focCol.a > 0.002) {
                over(outRgb, outA, focCol.rgb, focCol.a);
            }

            if (swActive && isVertical && uSurge < 0.995) {
                float eVert = 1.0 - pow(1.0 - uSurge, 3.0);
                float envVert = sin(uSurge * PI);
                float fromY = clamp(vOldCy, b.y - 40.0, b.w + 40.0);
                float toY = 0.5 * (b.y + b.w);
                float headY = mix(fromY, toY, eVert);
                float tailLen = (68.0 + 92.0 * envVert);
                float yLo = min(headY, headY - vDir * tailLen);
                float yHi = max(headY, headY - vDir * tailLen);
                float ribHalfW = 4.6 * envVert;
                if (ribHalfW > 0.5) {
                    vec4 leftRib = vec4(b.x - 5.5 - ribHalfW, yLo, b.x - 5.5 + ribHalfW, yHi);
                    vec4 rightRib = vec4(b.z + 5.5 - ribHalfW, yLo, b.z + 5.5 + ribHalfW, yHi);
                    float dRib = min(sd_rbox(p, leftRib, 3.0), sd_rbox(p, rightRib, 3.0));
                    if (dRib < 1.2 && dAllWin > -0.2 && dOcc > -0.4) {
                        float rCov = (1.0 - sm(-0.6, 0.6, dRib)) * sm(-0.3, 0.5, dAllWin) * sm(-0.4, 0.6, dOcc);
                        float along = clamp((headY - p.y) * vDir / max(tailLen, 1.0), 0.0, 1.0);
                        vec3 rCol = (along < 0.30) ? iceSpec : ((along < 0.68) ? cyanHi : cyanMid);
                        float rInk = sm(-2.2, -1.2, dRib);
                        over(outRgb, outA, mix(rCol, ink, rInk), rCov);
                    }
                }
            }

            if (swActive && uSurge > 0.78) {
                float gTime = clamp((dtSw - (surgeDelay + surgeDur * 0.78)) / (surgeDur * 0.22 + 0.08), 0.0, 1.0);
                float gEnv = sin(gTime * PI);
                if (gEnv > 0.02) {
                    vec2 starPt;
                    if (isVertical) {
                        starPt = vec2(0.5 * (b.x + b.z), (vDir > 0.0) ? (b.w + bezelW * 0.45) : (b.y - bezelW * 0.45));
                    } else if (hasSpine) {
                        float farX = (fSide > 0.0) ? (b.z + bezelW * 0.5) : (b.x - bezelW * 0.5);
                        float farY = clamp(coreY, b.y + 80.0, b.w - 80.0);
                        starPt = vec2(farX, farY);
                    } else {
                        starPt = vec2((hDir >= 0.0) ? (b.z + bezelW * 0.45) : (b.x - bezelW * 0.45), 0.5 * (b.y + b.w));
                    }
                    float starSz = (isSiphon ? 28.0 : 18.0) * gEnv;
                    drawStar(outRgb, outA, p - starPt, starSz, dAllWin, iceSpec, cyanHi, ink);
                }
            }
        }
    }

    float a = clamp(outA, 0.0, 1.0);
    fragColor = vec4(clamp(outRgb, 0.0, 1.0), a);
}
