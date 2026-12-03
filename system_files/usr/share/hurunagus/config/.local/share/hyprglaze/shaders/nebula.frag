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
    vec2 p = uv * 3.0;
    vec3 col = vec3(0.0);
    float t = iTime * 0.08;
    for (int i = 0; i < 5; i++) {
        vec2 pp = p * (1.0 + float(i) * 0.8) + vec2(t * 0.3, t * 0.15);
        float n = noise(pp) * 0.5 + 0.5;
        float w = 1.0 / (1.0 + float(i) * 1.2);
        float o = 0.35 + 0.65 * n * n;
        vec3 c = (iPaletteSize > i + 1) ? iPalette[i + 1] : vec3(0.1, 0.25, 0.6);
        col += o * w * c;
    }
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
