vec3 radiantDark(vec2 fragCoord, vec2 uv) {
    float diag = uv.x * 0.58 + (1.0 - uv.y) * 0.42;
    vec3 c0 = vec3(0.039, 0.067, 0.137);
    vec3 c1 = vec3(0.063, 0.114, 0.220);
    vec3 c2 = vec3(0.098, 0.176, 0.329);
    vec3 c3 = vec3(0.133, 0.247, 0.447);
    vec3 col = diag < 0.27 ? c0 : (diag < 0.54 ? c1 : (diag < 0.78 ? c2 : c3));

    float inkA = abs(diag - 0.27);
    float inkB = abs(diag - 0.54);
    float inkC = abs(diag - 0.78);
    float seam = min(inkA, min(inkB, inkC));
    vec3 ink = vec3(0.024, 0.035, 0.071);
    if (seam < 0.0014) col = ink;

    vec2 cell = mod(fragCoord, 12.0) - 6.0;
    float d = length(cell);
    float inGutter = abs(fragCoord.x - iResolution.x * 0.5) < 70.0 ? 1.0 : 0.0;
    float band = (diag > 0.27 && diag < 0.35) || (diag > 0.54 && diag < 0.62) || (inGutter > 0.5 && mod(fragCoord.y, 180.0) < 70.0) ? 1.0 : 0.0;
    if (band > 0.5 && d < 2.2) {
        col = mix(col, vec3(0.024, 0.043, 0.094), 0.78);
    }

    float centerLine = abs(fragCoord.x - iResolution.x * 0.5);
    if (centerLine > 40.0 && centerLine < 43.0) {
        col = mix(col, vec3(0.13, 0.72, 1.0), 0.35);
    }

    float slash = abs((uv.x - 0.5) * 1.9 - (uv.y - 0.5) * 0.60);
    if (slash < 0.016 && slash > 0.012) col = ink;
    else if (slash <= 0.012) col = mix(col, vec3(0.13, 0.68, 1.0), 0.28);

    return col;
}

vec3 radiantLight(vec2 fragCoord, vec2 uv) {
    float diag = uv.x * 0.58 + (1.0 - uv.y) * 0.42;
    vec3 c0 = vec3(0.914, 0.949, 0.992);
    vec3 c1 = vec3(0.824, 0.898, 0.976);
    vec3 c2 = vec3(0.706, 0.824, 0.957);
    vec3 c3 = vec3(0.576, 0.737, 0.925);
    vec3 col = diag < 0.29 ? c0 : (diag < 0.56 ? c1 : (diag < 0.80 ? c2 : c3));

    float inkA = abs(diag - 0.29);
    float inkB = abs(diag - 0.56);
    float inkC = abs(diag - 0.80);
    float seam = min(inkA, min(inkB, inkC));
    vec3 ink = vec3(0.024, 0.035, 0.071);
    if (seam < 0.0014) col = mix(col, ink, 0.85);

    vec2 cell = mod(fragCoord, 12.0) - 6.0;
    float d = length(cell);
    float inGutter = abs(fragCoord.x - iResolution.x * 0.5) < 70.0 ? 1.0 : 0.0;
    float band = (diag > 0.29 && diag < 0.37) || (diag > 0.56 && diag < 0.64) || (inGutter > 0.5 && mod(fragCoord.y, 180.0) < 70.0) ? 1.0 : 0.0;
    if (band > 0.5 && d < 2.3) {
        col = mix(col, vec3(0.08, 0.32, 0.74), 0.34);
    }

    float centerLine = abs(fragCoord.x - iResolution.x * 0.5);
    if (centerLine > 40.0 && centerLine < 43.0) {
        col = mix(col, vec3(0.08, 0.38, 0.82), 0.32);
    }

    float slash = abs((uv.x - 0.5) * 1.9 - (uv.y - 0.5) * 0.60);
    if (slash < 0.016 && slash > 0.012) col = mix(col, ink, 0.78);
    else if (slash <= 0.012) col = mix(col, vec3(0.11, 0.66, 1.0), 0.28);

    return col;
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 uv = fragCoord / max(iResolution.xy, vec2(1.0));
    float toLight = iData[0].x;
    float fromLight = iData[0].y;
    float wipeStart = iData[0].z;
    float wipeDur = max(iData[0].w, 0.01);

    float wt = clamp((iTime - wipeStart) / wipeDur, 0.0, 1.0);
    bool wiping = (abs(toLight - fromLight) > 0.5) && (iTime >= wipeStart) && (wt < 1.0);

    vec3 toCol = (toLight > 0.5) ? radiantLight(fragCoord, uv) : radiantDark(fragCoord, uv);
    if (!wiping) {
        fragColor = vec4(toCol, 1.0);
        return;
    }

    vec3 fromCol = (fromLight > 0.5) ? radiantLight(fragCoord, uv) : radiantDark(fragCoord, uv);
    float diag = uv.x * 0.62 + (1.0 - uv.y) * 0.38;
    float s = (toLight > 0.5) ? diag : (1.0 - diag);
    float ease = 1.0 - pow(1.0 - wt, 3.0);
    float front = mix(-0.08, 1.12, ease);
    float df = s - front;

    vec3 col = (df < 0.0) ? toCol : fromCol;

    vec3 ink = vec3(0.024, 0.035, 0.071);
    vec3 iceHi = vec3(0.949, 0.988, 1.000);
    vec3 cyanMid = vec3(0.133, 0.722, 1.000);
    vec3 cobaltLo = vec3(0.075, 0.322, 0.769);

    if (df >= -0.056 && df <= 0.014) {
        if (df > 0.008 || df < -0.051) {
            col = ink;
        } else if (df > -0.006) {
            col = iceHi;
        } else if (df > -0.028) {
            col = cyanMid;
        } else {
            col = cobaltLo;
            vec2 dotCell = mod(fragCoord, 10.0) - 5.0;
            if (length(dotCell) < 2.2) col = ink;
        }
        if (abs(df + 0.006) < 0.0018 || abs(df + 0.028) < 0.0018) {
            col = ink;
        }
    }

    fragColor = vec4(col, 1.0);
}
