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
    vec2 p = uv * 1.6;
    vec3 col = vec3(0.0);
    float t = iTime * 0.10;
    for (int i = 0; i < 5; i++) {
        float sd = float(i) * 1.8 + t;
        float n = noise(p * (1.0 + float(i) * 0.7 + sd * 0.15));
        n = n * 0.5 + 0.5;
        float f = 1.0 / (1.0 + float(i) * 0.85);
        vec3 c = (iPaletteSize > i + 1) ? iPalette[i + 1] : vec3(1.0, 0.85, 0.6);
        col += n * f * c;
    }
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
