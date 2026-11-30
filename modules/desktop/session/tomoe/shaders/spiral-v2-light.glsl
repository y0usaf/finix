vec3 svLinear(vec3 c) {
    return mix(c / 12.92, pow((max(c, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

vec3 svEncode(vec3 c) {
    return mix(c * 12.92, 1.055 * pow(max(c, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

vec3 svOklab(vec3 c) {
    vec3 lms = vec3(dot(c, vec3(0.4122214708, 0.5363325363, 0.0514459929)),
                    dot(c, vec3(0.2119034982, 0.6806995451, 0.1073969566)),
                    dot(c, vec3(0.0883024619, 0.2817188376, 0.6299787005)));
    lms = pow(max(lms, vec3(0.0)), vec3(1.0 / 3.0));
    return vec3(dot(lms, vec3(0.2104542553, 0.7936177850, -0.0040720468)),
                dot(lms, vec3(1.9779984951, -2.4285922050, 0.4505937099)),
                dot(lms, vec3(0.0259040371, 0.7827717662, -0.8086757660)));
}

vec3 svLinearFromOklab(vec3 lab) {
    vec3 lms = vec3(lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z,
                    lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z,
                    lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z);
    lms = lms * lms * lms;
    return vec3(dot(lms, vec3(4.0767416621, -3.3077115913, 0.2309699292)),
                dot(lms, vec3(-1.2684380046, 2.6097574011, -0.3413193965)),
                dot(lms, vec3(-0.0041960863, -0.7034186147, 1.7076147010)));
}

#define SV_PAPER_L 0.965
#define SV_VOID_L 0.13

vec3 svDayAt(vec3 srgb, float deep) {
    vec3 lab = svOklab(svLinear(clamp(srgb, 0.0, 1.0)));
    float C = length(lab.yz);
    vec2 teal = vec2(-0.95, -0.31);
    vec2 h = normalize(mix(teal, C > 1e-5 ? lab.yz / C : teal, smoothstep(0.015, 0.05, C)));
    float x = clamp((lab.x - SV_VOID_L) / (1.0 - SV_VOID_L), 0.0, 1.0);
    float L = mix(SV_PAPER_L, deep, smoothstep(0.0, 0.58, x));
    L = mix(L, 0.95, smoothstep(0.60, 1.0, x));
    L = mix(L, lab.x, smoothstep(0.13, 0.22, C));
    float glowC = 0.15 * smoothstep(0.18, 0.58, x) * (1.0 - 0.75 * smoothstep(0.70, 1.0, x));
    float Cd = max(min(C * 1.5, 0.16), glowC);
    Cd = min(Cd, 0.035 + 0.66 * L * (1.0 - L)) * mix(0.3, 1.0, smoothstep(0.0, 0.3, x));
    vec2 ab = h * Cd + vec2(-0.002, -0.007) * (1.0 - x);
    return clamp(svEncode(clamp(svLinearFromOklab(vec3(L, ab)), 0.0, 1.0)), 0.0, 1.0);
}

vec3 svDay(vec3 srgb) {
    return svDayAt(srgb, 0.60);
}

float svDayMix(int at) {
    float from = iData[at >> 2][at & 3];
    int i1 = at + 1, i2 = at + 2;
    float to = iData[i1 >> 2][i1 & 3];
    float since = iData[i2 >> 2][i2 & 3];
    if (since < -1e4) return to;
    float u = clamp((iTime - since) / 0.45, 0.0, 1.0);
    return mix(from, to, u * u * (3.0 - 2.0 * u));
}

vec4 svDayOverlay(vec3 rgb, float a, vec3 under) {
    vec3 below = svDayAt(under, 0.60);
    vec3 t = svDayAt(clamp(rgb + under * (1.0 - a), 0.0, 1.0), 0.72);
    vec3 need = (below - t) / max(below, vec3(1e-3));
    float glow = smoothstep(0.05, 0.70, max(max(rgb.r, rgb.g), rgb.b));
    float m = clamp(max(max(a, glow), max(max(need.r, need.g), need.b)), 0.0, 1.0);
    return vec4(clamp(t - below * (1.0 - m), 0.0, 1.0), m);
}
