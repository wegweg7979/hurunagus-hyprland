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
    vec2 p = uv * 2.0;
    vec3 col = vec3(0.0);
    float t = iTime * 0.03;
    for (int i = 0; i < 4; i++) {
        vec2 pp = p * (1.0 + float(i) * 0.6) + vec2(t * 0.4, t * 0.3) * float(i);
        float n = noise(pp) * 0.5 + 0.5;
        float w = 1.0 / (1.0 + float(i) * 1.0);
        vec3 c = (iPaletteSize > i + 1) ? iPalette[i + 1] : vec3(0.75, 0.65, 0.45);
        col += n * w * c * 0.4;
    }
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
