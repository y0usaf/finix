const float CORNER_R = 6.0;

void kineticMotion(out vec2 velNorm, out vec2 grabUV, out float liftAmt, out float strainAmt) {
    velNorm = vec2(0.0);
    grabUV = vec2(0.5);
    liftAmt = 0.0;
    strainAmt = 0.0;
    if (iTrailCount > 0) {
        vec2 p = (iTrail[iTrailCount - 1].xy - iBox.xy) / max(iBox.zw, vec2(1.0));
        grabUV = clamp(p, vec2(0.08), vec2(0.92));
    }
    if (iPathCount >= 2) {
        vec4 newest = iPath[iPathCount - 1];
        float idle = max(0.0, newest.z);
        vec2 vSum = vec2(0.0);
        float wSum = 0.0;
        for (int i = 0; i < 31; i++) {
            if (i >= iPathCount - 1) break;
            float dt = iPath[i].z - newest.z;
            if (dt < 0.010 || dt > 0.17) continue;
            vec2 seg = (iPath[i].xy - newest.xy) / dt;
            float w = exp(-dt * 14.0);
            vSum += seg * w;
            wSum += w;
        }
        vec2 rawV = (wSum > 0.0001) ? (vSum / wSum) : vec2(0.0);
        vec2 scaledV = rawV / 1300.0;
        float spd = length(scaledV);
        vec2 satV = (spd > 0.0001) ? (scaledV / (1.0 + 0.45 * spd)) : vec2(0.0);
        float s = max(0.0, idle - 0.012);
        float osc = exp(-6.2 * s) * cos(23.0 * s);
        float cut = smoothstep(0.61, 0.42, s);
        float env = (iDrag != 0 && idle < 0.016) ? 1.0 : (osc * cut);
        velNorm = satV * env;
        strainAmt = length(velNorm);
        if (iDrag != 0) {
            liftAmt = 1.0;
        } else {
            liftAmt = clamp(exp(-8.5 * idle) * smoothstep(0.46, 0.10, idle), 0.0, 1.0);
        }
    } else if (iDrag != 0) {
        liftAmt = 1.0;
    }
}

#ifndef niri_tex
vec2 warp(vec2 grid) {
    vec2 vel, grab;
    float lift, strain;
    kineticMotion(vel, grab, lift, strain);
    if (strain < 0.0005 && lift < 0.0005) return grid;
    vec2 px = grid * iResolution;
    vec2 u = (px - iBox.xy) / max(iBox.zw, vec2(1.0));
    vec2 uc = clamp(u, vec2(-0.08), vec2(1.08));
    vec2 dGrab = uc - grab;
    float distG = length(dGrab * vec2(1.15, 0.85));
    float lagCurve = pow(clamp(distG, 0.0, 1.4), 1.55);
    vec2 lagPx = -vel * (92.0 * lagCurve);
    vec2 shearPx = vec2(
        -vel.x * 48.0 * (uc.y - grab.y) * abs(uc.y - grab.y),
        -vel.y * 30.0 * (uc.x - grab.x) * abs(uc.x - grab.x)
    );
    float bell = sin(clamp(uc.y, 0.0, 1.0) * 3.14159265) * sin(clamp(uc.x, 0.0, 1.0) * 3.14159265);
    vec2 billowPx = vec2(vel.y * 20.0 * (uc.x - 0.5), -vel.x * 26.0 * (uc.y - 0.5)) * (0.4 + 0.6 * bell);
    vec2 liftPx = (uc - grab) * iBox.zw * (0.015 * lift);
    vec2 offsetPx = clamp(lagPx + shearPx + billowPx + liftPx, vec2(-102.0), vec2(102.0));
    return (px + offsetPx) / max(iResolution, vec2(1.0));
}
#endif

#ifdef niri_tex
float sdRoundBox(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec2 sdRoundBoxNormal(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    vec2 s = vec2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
    if (q.x > 0.0 || q.y > 0.0) {
        return normalize(max(q, 0.0) + vec2(0.0001)) * s;
    }
    return (q.x > q.y) ? vec2(s.x, 0.0) : vec2(0.0, s.y);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 winSize = max(iBox.zw, vec2(1.0));
    vec2 halfSize = 0.5 * winSize;
    vec2 winPos = v_uv * winSize;
    vec2 p = winPos - halfSize;
    float d = sdRoundBox(p, halfSize, CORNER_R);

    vec2 vel, grab;
    float lift, strain;
    kineticMotion(vel, grab, lift, strain);
    float activeDrag = clamp(max(lift, strain * 1.8), 0.0, 1.0);

    if (activeDrag < 0.004) {
        if (d > 1.0) {
            fragColor = vec4(0.0);
            return;
        }
        vec4 texel = texture(tex, v_tex);
        float mask = 1.0 - smoothstep(-0.6, 0.6, d);
        fragColor = texel * mask;
        return;
    }

    vec2 velTD = vec2(vel.x, -vel.y);
    float bezel = 10.5 * activeDrag;
    float dOuter = d - bezel;

    vec2 shOff = vec2(10.0, 12.0) * activeDrag - velTD * 22.0;
    float dSh = sdRoundBox(p - shOff, halfSize, CORNER_R) - bezel;
    float shMask = (1.0 - smoothstep(-0.6, 0.8, dSh)) * step(0.0, dOuter);
    float shAlpha = 0.88 * activeDrag * shMask;
    vec4 bg = vec4(vec3(0.016, 0.027, 0.059) * shAlpha, shAlpha);

    if (dOuter <= 0.8 && d >= -0.6) {
        vec3 ink = vec3(0.024, 0.035, 0.071);
        vec3 iceHi = vec3(0.949, 0.988, 1.000);
        vec3 cyanHi = vec3(0.722, 0.973, 1.000);
        vec3 cyanMid = vec3(0.133, 0.722, 1.000);
        vec3 cobaltLo = vec3(0.075, 0.322, 0.769);

        vec2 en = sdRoundBoxNormal(p, halfSize, CORNER_R);
        float lead = (strain > 0.02) ? dot(en, normalize(velTD + vec2(0.0001))) : (-en.x * 0.5 - en.y * 0.5);
        vec3 celCol = (lead > 0.32) ? mix(cyanHi, iceHi, clamp(strain * 1.2, 0.0, 1.0))
                    : ((lead > -0.28) ? cyanMid : cobaltLo);

        float isOuterInk = smoothstep(-3.4, -2.5, dOuter);
        float isInnerInk = 1.0 - smoothstep(1.8, 2.6, d);
        vec3 frameRgb = mix(celCol, ink, max(isOuterInk, isInnerInk));

        float outerCov = 1.0 - smoothstep(-0.5, 0.7, dOuter);
        float innerMask = smoothstep(-0.5, 0.5, d);
        float fA = outerCov * innerMask * activeDrag;
        vec4 frameCol = vec4(frameRgb * fA, fA);
        bg = frameCol + bg * (1.0 - frameCol.a);
    }

    if (d > 0.9) {
        fragColor = bg;
        return;
    }

    vec4 texel = texture(tex, v_tex);
    if (strain > 0.05) {
        vec2 nDir = normalize(velTD + vec2(0.35, 0.25));
        float diag = dot(v_uv - vec2(0.5), nDir);
        float band = step(abs(diag - 0.12 * velTD.x), 0.055) + 0.5 * step(abs(diag - 0.12 * velTD.x + 0.09), 0.022);
        float gA = clamp(band * 0.14 * strain, 0.0, 0.22);
        vec4 glint = vec4(vec3(0.949, 0.988, 1.000) * gA, gA);
        texel = glint + texel * (1.0 - glint.a);
    }

    float winMask = 1.0 - smoothstep(-0.6, 0.6, d);
    vec4 fg = texel * winMask;
    fragColor = fg + bg * (1.0 - fg.a);
}
#endif
