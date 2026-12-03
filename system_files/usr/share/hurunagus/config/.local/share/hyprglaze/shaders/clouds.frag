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

float noise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash(i);
    float b = hash(i + vec2(1.0, 0.0));
    float c = hash(i + vec2(0.0, 1.0));
    float d = hash(i + vec2(1.0, 1.0));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void main() {
    vec2 uv = (gl_FragCoord.xy - 0.5 * iResolution.xy) / iResolution.y;
    vec2 p = uv * 1.8;
    vec3 col = vec3(0.9, 0.92, 0.94);
    float t = iTime * 0.03;
    for (int i = 0; i < 4; i++) {
        vec2 pp = p * (1.0 + float(i) * 0.5) + vec2(t * 0.5, t * 0.25) * float(i);
        float n = noise(pp) * 0.5 + 0.5;
        float w = 1.0 / (1.0 + float(i) * 0.9);
        col -= vec3(0.15, 0.18, 0.22) * w * n * n * 0.5;
    }
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
