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

vec4 winBox(int i, vec2 orig) {
    vec4 w = iWindow[i];
    float top = iResolution.y - (w.y + w.w);
    return vec4(w.x + orig.x, top + orig.y, w.x + w.z + orig.x, top + w.w + orig.y);
}

bool winShown(int i) {
    return i >= 0 && i < iWindowCount && iWindow[i].z > 1.0 && iWindow[i].w > 1.0;
}

float winDocked(int i, vec4 b) {
    vec2 rest = vec2(D(40 + i * 2), D(41 + i * 2));
    if (rest.x < -5000.0) return 1.0;
    return 1.0 - sm(2.0, 22.0, length(b.xy - rest));
}

vec2 perimFromWeld(vec2 p, vec4 b, float sideSign, float coreY) {
    float w = max(b.z - b.x, 1.0);
    float h = max(b.w - b.y, 1.0);
    float P = 2.0 * (w + h);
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

    float wy = clamp(coreY, b.y + 40.0, b.w - 40.0);
    float uWeld = (sideSign > 0.0)
        ? (2.0 * w + h + (b.w - wy))
        : (w + (wy - b.y));
    float du = abs(u - uWeld);
    float q = min(du, P - du);
    return vec2(q, 0.5 * P);
}

float sampleVoiceHist(float frac) {
    float idx = clamp(frac, 0.0, 1.0) * 15.0;
    int i0 = int(floor(idx));
    int i1 = min(i0 + 1, 15);
    float f = fract(idx);
    return mix(D(24 + i0), D(24 + i1), f);
}

void over(inout vec3 dstRgb, inout float dstA, vec3 srcRgb, float srcA) {
    float a = clamp(srcA, 0.0, 1.0);
    dstRgb = srcRgb * a + dstRgb * (1.0 - a);
    dstA = a + dstA * (1.0 - a);
}

vec4 shadeArmor(vec2 p, vec4 box, float winR, float dOuter, float dWin, float dSpine,
                float outerInkW, float innerInkW, vec3 cHi, vec3 cMid, vec3 cLo,
                vec3 cSpec, vec3 cInset, vec3 ink, float maskA) {
    if (dOuter > 1.0 || maskA <= 0.001) return vec4(0.0);
    float cov = (1.0 - sm(-0.6, 0.6, dOuter)) * sm(-0.6, 0.6, dWin) * sm(-2.6, -1.2, dSpine) * maskA;
    if (cov <= 0.001) return vec4(0.0);

    vec2 u = clamp((p - box.xy) / max(box.zw - box.xy, vec2(1.0)), 0.0, 1.0);
    float diag = u.x * 0.44 + u.y * 0.56;
    vec3 fill = (diag < 0.28) ? cHi : ((diag < 0.72) ? cMid : cLo);

    vec2 en = sd_rbox_normal(p, box, winR);
    float lit = -(en.x * 0.62 + en.y * 0.78);
    if (dOuter > -(outerInkW + 2.8) && lit > 0.18) {
        fill = mix(fill, cSpec, 0.82);
    } else if (dOuter > -(outerInkW + 2.5) && lit < -0.22) {
        fill = mix(fill, cInset, 0.70);
    }

    float outerInk = sm(-(outerInkW + 0.5), -(outerInkW - 0.5), dOuter);
    float innerInk = 1.0 - sm(innerInkW - 0.5, innerInkW + 0.5, dWin);
    vec3 rgb = mix(fill, ink, max(outerInk, innerInk));
    return vec4(rgb, cov);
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

    float dSpine = sd_rbox(p, spineBox, 10.0);
    if (dSpine < -2.6) {
        fragColor = vec4(0.0);
        return;
    }

    float dAllWin = 1e6;
    for (int i = 0; i < 8; i++) {
        if (!winShown(i)) continue;
        vec4 b = winBox(i, orig);
        dAllWin = min(dAllWin, sd_rbox(p, b, winR));
    }
    float wipeStart = D(22);
    float wipeDur = max(D(23), 0.05);
    float wipeActive = D(57);
    float wt = clamp((iTime - wipeStart) / wipeDur, 0.0, 1.0);
    bool wiping = (wipeActive > 0.5) && (iTime >= wipeStart) && (wt < 1.0);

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

    float vEnv = 0.0;
    if (vActive > 0.5) {
        vEnv = sm(0.0, 0.14, max(0.0, iTime - vSince));
    } else if (vFade >= 0.0) {
        float ft = clamp((iTime - vFade) / vSettle, 0.0, 1.0);
        vEnv = pow(1.0 - ft, 2.2);
    }
    float vAmp = vEnv * clamp(0.30 + 0.95 * max(vLevel, vPeak * 0.65), 0.0, 1.35);

    if (vEnv > 0.004) {
        vec2 dp = (p - vec2(spineCx, coreY)) * vec2(1.0, 0.34);
        float r = length(dp);
        vec2 dpSh = (p - vec2(spineCx + 4.0, coreY + 5.0)) * vec2(1.0, 0.34);
        float rSh = length(dpSh);

        float gutterMask = sm(-0.4, 1.0, dAllWin) * sm(-0.4, 1.0, dSpine);
        float baseT = max(0.0, iTime - vSince);

        for (int k = 0; k < 3; k++) {
            float phase = fract(baseT * 1.18 + float(k) / 3.0);
            float fadeEdge = sm(0.0, 0.08, phase) * (1.0 - sm(0.72, 1.0, phase));
            float ringR = mix(34.0, 260.0, pow(phase, 0.82));
            float halfW = mix(11.0, 4.2, phase) * (0.72 + 0.65 * vLevel) * vEnv * fadeEdge;
            if (halfW < 0.45) continue;

            float drSh = abs(rSh - ringR) - (halfW + 2.0);
            float shCov = (1.0 - sm(-0.6, 0.6, drSh)) * gutterMask * 0.72 * fadeEdge * vEnv;
            if (shCov > 0.002) {
                over(outRgb, outA, shadowCol, shCov);
            }

            float dr = abs(r - ringR);
            float outerEdge = halfW + 2.2;
            float ringCov = (1.0 - sm(outerEdge - 0.6, outerEdge + 0.6, dr)) * gutterMask * fadeEdge;
            if (ringCov > 0.002) {
                bool isRose = (k != 1);
                vec3 rHi = isRose ? voiceHi : cyanHi;
                vec3 rMid = isRose ? voiceMid : cyanMid;
                vec3 rLo = isRose ? voiceLo : cobaltLo;
                vec2 nd = dp / max(r, 0.001);
                float lit = -(nd.x * 0.55 + nd.y * 0.83);
                vec3 rCol = (lit > 0.30) ? rHi : ((lit > -0.25) ? rMid : rLo);
                float isInk = sm(halfW - 0.5, halfW + 0.5, dr);
                vec3 finalR = mix(rCol, ink, isInk);
                over(outRgb, outA, finalR, ringCov * clamp(vEnv * 1.2, 0.0, 1.0));
            }
        }

        vec4 coreHaloBox = vec4(spineBox.x - 4.0, coreY - 30.0, spineBox.z + 4.0, coreY + 30.0);
        float pulseW = (5.0 + 7.5 * vAmp) * (0.78 + 0.22 * sin(iTime * 16.0));
        float dHalo = sd_rbox(p, coreHaloBox, 14.0) - pulseW;
        if (dHalo < 1.0 && dSpine > -0.5) {
            float hCov = (1.0 - sm(-0.6, 0.6, dHalo)) * gutterMask * clamp(vEnv * 1.15, 0.0, 1.0);
            float hInk = sm(-2.8, -1.8, dHalo);
            vec3 hCol = mix(voiceMid, voiceHi, sm(0.4, 0.9, vLevel));
            over(outRgb, outA, mix(hCol, ink, hInk), hCov);
        }
    }

    float dtSw = iTime - swStart;
    bool isSiphon = swFlow > 0.5;
    bool swActive = (swFlow >= -0.5) && (dtSw >= 0.0) && (dtSw < swDur + 0.09);

    for (int i = 0; i < 8; i++) {
        if (!winShown(i)) continue;
        vec4 b = winBox(i, orig);
        float docked = winDocked(i, b);
        if (docked <= 0.01) continue;

        bool isFocusRest = (i == focusIdx) && (!swActive || dtSw >= swDur);
        if (isFocusRest) continue;

        float dWin = sd_rbox(p, b, winR);
        float unfBezel = 8.5;
        float dOuter = dWin - unfBezel;

        float dSh = sd_rbox(p - vec2(5.0, 6.0), b, winR) - unfBezel;
        float shMask = (1.0 - sm(-0.6, 0.6, dSh)) * sm(-0.4, 0.6, dOuter) * sm(-0.4, 0.6, dAllWin) * sm(-0.4, 0.6, dSpine);
        if (shMask > 0.002) {
            over(outRgb, outA, shadowCol, shMask * 0.86 * docked);
        }

        vec4 unfCol = shadeArmor(p, b, winR, dOuter, dWin, dSpine,
                                 2.8, 2.2, unfHi, unfMid, unfLo,
                                 iceSpec, unfInset, ink, docked);
        if (unfCol.a > 0.002) {
            over(outRgb, outA, unfCol.rgb, unfCol.a);
        }
    }

    if (swActive && oldIdx >= 0 && oldIdx != focusIdx && winShown(oldIdx)) {
        vec4 b = winBox(oldIdx, orig);
        float docked = winDocked(oldIdx, b);
        float drainDur = isSiphon ? 0.22 : 0.11;
        float uDrain = clamp(dtSw / drainDur, 0.0, 1.0);
        if (uDrain < 1.0 && docked > 0.01) {
            float oldSide = (swFrom != 0.0) ? swFrom : ((0.5 * (b.x + b.z) < spineCx) ? -1.0 : 1.0);
            vec2 pq = perimFromWeld(p, b, oldSide, coreY);
            float q = pq.x;
            float Qmax = pq.y;
            float qDrain = Qmax * (1.0 - pow(uDrain, 1.45));

            float distToHead = qDrain - q;
            float activeMask = sm(-10.0, 12.0, distToHead) * docked;
            float headBulge = (isSiphon ? 5.2 : 2.8) * sin(PI * uDrain) * exp(-pow(distToHead / 72.0, 2.0));
            float bezelW = 11.2 + headBulge;

            float dWin = sd_rbox(p, b, winR);
            float dBezel = dWin - bezelW;

            float weldFade = 1.0 - sm(0.08, drainDur, dtSw);
            float gap = (oldSide < 0.0) ? (spineBox.x - b.z) : (b.x - spineBox.z);
            float wGate = sm(95.0, 22.0, gap) * sm(-14.0, -1.0, gap) * weldFade * docked;

            float dField = dBezel;
            if (wGate > 0.01) {
                float neckH = mix(12.0, 36.0, wGate);
                float bx0 = (oldSide < 0.0) ? (b.z - 2.0) : (spineBox.z - 10.0);
                float bx1 = (oldSide < 0.0) ? (spineBox.x + 10.0) : (b.x + 2.0);
                vec4 bridge = vec4(bx0, coreY - neckH, bx1, coreY + neckH);
                float dBridge = sd_rbox(p, bridge, 5.0);
                float sx0 = (oldSide < 0.0) ? spineBox.x : spineCx;
                float sx1 = (oldSide < 0.0) ? spineCx : spineBox.z;
                vec4 sock = vec4(sx0, coreY - 88.0, sx1, coreY + 88.0);
                float dSock = sd_rbox(p, sock, 8.0);
                float kOld = 26.0 * wGate;
                dField = smin(dBezel, dBridge, kOld);
                dField = smin(dField, dSock, kOld * 0.92);
                activeMask = max(activeMask, (1.0 - sm(-4.0, 20.0, dBridge)) * wGate);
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
                vec4 oldCol = shadeArmor(p, b, winR, dField, dWin, dSpine,
                                         3.1, 2.3, cHi, cMid, cLo,
                                         iceSpec, cobaltInset, ink, activeMask);
                if (oldCol.a > 0.002) {
                    over(outRgb, outA, oldCol.rgb, oldCol.a);
                }
            }
        }
    }

    if (focusIdx >= 0 && winShown(focusIdx)) {
        vec4 b = winBox(focusIdx, orig);
        float docked = winDocked(focusIdx, b);
        if (docked > 0.01) {
            float fSide = (sideSign != 0.0) ? sideSign : ((0.5 * (b.x + b.z) < spineCx) ? -1.0 : 1.0);
            vec2 pq = perimFromWeld(p, b, fSide, coreY);
            float q = pq.x;
            float Qmax = pq.y;

            float surgeDelay = isSiphon ? 0.03 : 0.01;
            float surgeDur = max(swDur - surgeDelay, 0.06);
            float uSurge = swActive ? clamp((dtSw - surgeDelay) / surgeDur, 0.0, 1.0) : 1.0;
            float eSurge = 1.0 - pow(1.0 - uSurge, 2.5);
            float qFront = swActive ? mix(-36.0, Qmax + 90.0, eSurge) : (Qmax + 400.0);

            float distBehind = qFront - q;
            float surgeMask = swActive ? sm(-12.0, 14.0, distBehind) : 1.0;

            float headAmp = swActive ? ((isSiphon ? 6.8 : 3.6) * (1.0 - 0.35 * uSurge) * sm(0.0, 0.08, uSurge)) : 0.0;
            float surgeBulge = headAmp * exp(-pow(max(distBehind - 22.0, -40.0) / 88.0, 2.0));

            float vWave = 0.0;
            float vRipple = 0.0;
            if (vEnv > 0.003) {
                float hSamp = sampleVoiceHist(fract(q / max(Qmax, 1.0) * 1.4 - iTime * 0.45));
                float w1 = sin(q * 0.017 - iTime * 11.5);
                float w2 = sin(q * 0.038 - iTime * 18.0 + 1.3);
                vWave = 0.62 * w1 + 0.38 * w2;
                vRipple = (2.8 + 6.4 * max(vWave, -0.30)) * vAmp * (0.60 + 0.65 * hSamp);
            }

            float bezelW = 11.5 + surgeBulge + vRipple;
            float dWin = sd_rbox(p, b, winR);
            float dBezel = dWin - bezelW;

            float gap = (fSide < 0.0) ? (spineBox.x - b.z) : (b.x - spineBox.z);
            float wGate = sm(95.0, 22.0, gap) * sm(-14.0, -1.0, gap) * docked;

            float weldSwell = swActive
                ? mix(12.0, isSiphon ? 36.0 : 24.0, sin(clamp(uSurge * 2.1, 0.0, 1.0) * PI))
                : 0.0;
            float kWeld = (30.0 + weldSwell * 0.48 + 6.5 * vAmp) * wGate;

            float dField = dBezel;
            float dFieldSh = sd_rbox(p - vec2(6.0, 7.0), b, winR) - bezelW;
            if (wGate > 0.01) {
                float neckH = (26.0 + (swActive ? (isSiphon ? 16.0 : 8.0) * sin(clamp(uSurge * 2.0, 0.0, 1.0) * PI) : 0.0) + 7.0 * vAmp) * wGate;
                float bx0 = (fSide < 0.0) ? (b.z - 2.0) : (spineBox.z - 12.0);
                float bx1 = (fSide < 0.0) ? (spineBox.x + 12.0) : (b.x + 2.0);
                vec4 bridge = vec4(bx0, coreY - neckH, bx1, coreY + neckH);
                float sx0 = (fSide < 0.0) ? spineBox.x : spineCx;
                float sx1 = (fSide < 0.0) ? spineCx : spineBox.z;
                vec4 sock = vec4(sx0, coreY - 96.0, sx1, coreY + 96.0);
                float dSock = sd_rbox(p, sock, 8.0);
                float dBridge = sd_rbox(p, bridge, 6.0);
                dField = smin(dBezel, dBridge, kWeld);
                dField = smin(dField, dSock, kWeld * 0.95);

                float dBridgeSh = sd_rbox(p - vec2(6.0, 7.0), bridge, 6.0);
                float dSockSh = sd_rbox(p - vec2(6.0, 7.0), sock, 8.0);
                dFieldSh = smin(dFieldSh, dBridgeSh, kWeld);
                dFieldSh = smin(dFieldSh, dSockSh, kWeld * 0.95);

                float weldOpen = swActive ? sm(0.0, 0.08, uSurge) : 1.0;
                surgeMask = max(surgeMask, (1.0 - sm(-4.0, 22.0, dBridge)) * wGate * weldOpen);
            }

            float finalMask = surgeMask * docked;

            float shMask = (1.0 - sm(-0.6, 0.6, dFieldSh)) * sm(-0.4, 0.6, dField) * sm(-0.4, 0.6, dAllWin) * sm(-0.4, 0.6, dSpine);
            if (shMask > 0.002 && finalMask > 0.01) {
                over(outRgb, outA, shadowCol, shMask * 0.92 * finalMask);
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

            if (vEnv > 0.004) {
                float crest = sm(0.18, 0.42, vWave) * clamp(vAmp * 1.15, 0.0, 1.0);
                float hiCrest = sm(0.58, 0.78, vWave) * clamp(vAmp * 1.15, 0.0, 1.0);
                cHi = mix(cHi, voiceHi, crest);
                cMid = mix(cMid, voiceMid, crest);
                cLo = mix(cLo, voiceLo, crest * 0.85);
                if (hiCrest > 0.3) {
                    cHi = mix(cHi, iceSpec, hiCrest * 0.85);
                }
            }

            vec4 focCol = shadeArmor(p, b, winR, dField, dWin, dSpine,
                                     3.2, 2.4, cHi, cMid, cLo,
                                     iceSpec, cobaltInset, ink, finalMask);
            if (focCol.a > 0.002) {
                over(outRgb, outA, focCol.rgb, focCol.a);
            }

            if (swActive && uSurge > 0.80) {
                float gTime = clamp((dtSw - (surgeDelay + surgeDur * 0.80)) / (surgeDur * 0.20 + 0.08), 0.0, 1.0);
                float gEnv = sin(gTime * PI);
                if (gEnv > 0.02) {
                    float farX = (fSide > 0.0) ? (b.z + bezelW * 0.5) : (b.x - bezelW * 0.5);
                    float farY = clamp(coreY, b.y + 80.0, b.w - 80.0);
                    vec2 gp = p - vec2(farX, farY);
                    float starSz = (isSiphon ? 34.0 : 22.0) * gEnv;
                    float dStar = min(
                        abs(gp.x) * 0.42 + abs(gp.y) * 1.25,
                        abs(gp.x) * 1.25 + abs(gp.y) * 0.42
                    ) - starSz;
                    if (dStar < 1.5 && dAllWin > -0.2) {
                        float sCov = (1.0 - sm(-0.6, 0.6, dStar)) * sm(-0.3, 0.4, dAllWin);
                        float sInk = sm(-3.2, -2.0, dStar);
                        vec3 sCol = (dStar < -starSz * 0.45) ? iceSpec : cyanHi;
                        over(outRgb, outA, mix(sCol, ink, sInk), sCov);
                    }
                }
            }
        }
    }

    float a = clamp(outA, 0.0, 1.0);
    fragColor = vec4(clamp(outRgb, 0.0, 1.0), a);
}
