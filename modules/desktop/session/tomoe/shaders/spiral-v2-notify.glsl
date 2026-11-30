float D(int i) { return iData[i >> 2][i & 3]; }

float boxSDF(vec2 p, vec4 b) {
    vec2 c = 0.5 * (b.xy + b.zw);
    vec2 hs = 0.5 * (b.zw - b.xy);
    vec2 q = abs(p - c) - hs;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
}

void over(inout vec3 rgb, inout float a, vec3 src, float cov) {
    float k = clamp(cov, 0.0, 1.0);
    rgb = src * k + rgb * (1.0 - k);
    a = k + a * (1.0 - k);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 p = vec2(fragCoord.x, iResolution.y - fragCoord.y);
    float s = max(0.25, D(3));
    float pad = D(0);
    bool urgent = D(11) > 0.5;

    float enterU = clamp((iTime - D(13)) / max(0.01, D(14)), 0.0, 1.0);
    float enterE = 1.0 - pow(1.0 - enterU, 3.0);
    float exitAt = D(15);
    float exitU = exitAt > -1e5 ? clamp((iTime - exitAt) / max(0.01, D(16)), 0.0, 1.0) : 0.0;
    float vis = enterE * pow(1.0 - exitU, 2.0);
    if (vis <= 0.002) {
        fragColor = vec4(0.0);
        return;
    }
    float pulseAge = iTime - D(17);
    float pulse = (pulseAge >= 0.0 && pulseAge < 0.45) ? exp(-pulseAge * 7.5) : 0.0;

    vec4 box = vec4(pad, pad, iResolution.x - pad, iResolution.y - pad);
    float d = boxSDF(p, box);
    float w = box.z - box.x;
    float scan = box.x + w * clamp(enterE * 1.12, 0.0, 1.0);
    float drawn = 1.0 - smoothstep(scan - 2.0 * s, scan + 2.0 * s, p.x);

    vec3 rimCol = urgent ? vec3(1.0, 0.243, 0.353) : vec3(0.243, 0.925, 0.871);
    vec3 glowCol = urgent ? vec3(1.0, 0.204, 0.337) : vec3(0.212, 0.933, 0.871);
    vec3 crimson = vec3(1.0, 0.220, 0.353);
    vec3 flare = vec3(0.745, 1.0, 0.973);

    vec3 rgb = vec3(0.0);
    float a = 0.0;

    if (d > 0.0) {
        float g = exp(-d / (2.8 * s)) * (0.46 + 0.40 * pulse) * drawn;
        over(rgb, a, glowCol, g);
    }

    bool day = D(12) > 0.5;
    if (day) {
        rimCol = urgent ? vec3(0.88, 0.16, 0.28) : vec3(0.05, 0.56, 0.66);
        glowCol = urgent ? vec3(0.92, 0.24, 0.34) : vec3(0.08, 0.64, 0.72);
        flare = vec3(0.06, 0.78, 0.76);
        rgb = vec3(0.0);
        a = 0.0;
        if (d > 0.0) {
            float shade = exp(-max(d - 1.0 * s, 0.0) / (7.0 * s)) * 0.22 * drawn;
            over(rgb, a, vec3(0.05, 0.14, 0.26), shade);
            float g = exp(-d / (2.8 * s)) * (0.28 + 0.32 * pulse) * drawn;
            over(rgb, a, glowCol, g);
        }
    }

    float body = 1.0 - smoothstep(-0.5, 0.5, d);
    over(rgb, a, day ? vec3(0.94, 0.97, 1.0) : vec3(0.024, 0.027, 0.071), body * (day ? 0.94 : 0.918));

    float rim = (1.0 - smoothstep(0.5 * s, 1.2 * s, abs(d + 0.5 * s))) * drawn;
    over(rgb, a, mix(rimCol, flare, pulse * 0.7), rim * 0.86);

    if (enterU < 1.0) {
        float head = exp(-abs(p.x - scan) / (3.0 * s)) * (1.0 - enterE) * body;
        over(rgb, a, flare, head * 0.55);
    }

    float t = clamp((p.y - box.y) / max(box.w - box.y, 1.0), 0.0, 1.0);
    float lx = p.x - box.x;
    float slash = (1.0 - smoothstep(-0.5, 0.5, lx - mix(10.0, 4.0, t) * s)) * smoothstep(-0.5, 0.5, lx) * body;
    over(rgb, a, crimson, slash);

    float tickA = (1.0 - smoothstep(0.5, 1.5, abs(p.y - box.y) / s)) * step(box.z - 18.0 * s, p.x) * step(p.x, box.z + s);
    float tickB = (1.0 - smoothstep(0.5, 1.5, abs(p.x - box.z) / s)) * step(box.y - s, p.y) * step(p.y, box.y + 14.0 * s);
    over(rgb, a, flare, max(tickA, tickB) * drawn);
    fragColor = vec4(rgb, a) * vis;
}
