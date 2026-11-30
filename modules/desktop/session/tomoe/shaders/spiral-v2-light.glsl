float svDayMix(int at) {
    float from = iData[at >> 2][at & 3];
    int i1 = at + 1, i2 = at + 2;
    float to = iData[i1 >> 2][i1 & 3];
    float since = iData[i2 >> 2][i2 & 3];
    if (since < -1e4) return to;
    float u = clamp((iTime - since) / 0.45, 0.0, 1.0);
    return mix(from, to, u * u * (3.0 - 2.0 * u));
}
