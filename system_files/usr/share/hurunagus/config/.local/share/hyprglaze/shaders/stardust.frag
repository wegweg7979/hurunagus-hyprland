#version 300 es
precision highp float;

uniform vec3 iResolution;
uniform float iTime;
uniform vec3 iPalette[16];
uniform int iPaletteSize;
uniform vec3 iPaletteBg;
uniform vec3 iPaletteFg;

out vec4 fragColor;

float hash(vec2 p) {
    return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

void main() {
    vec2 uv = gl_FragCoord.xy / iResolution.xy;
    vec3 bg = (iPaletteSize > 0) ? iPalette[0] : vec3(0.04, 0.05, 0.10);
    vec3 col = bg;
    float t = iTime * 0.06;
    for (int i = 0; i < 24; i++) {
        vec2 p = hash(vec2(i * 7919, i * 104729)) * 2.0 - 1.0;
        float d = length(p - uv);
        float bright = 0.6 + 0.4 * sin(t * (4.0 + 2.0 * float(i))) * exp(-d * 18.0);
        col += bright;
    }
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
