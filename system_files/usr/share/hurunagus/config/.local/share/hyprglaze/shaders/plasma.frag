#version 300 es
precision highp float;

uniform vec3 iResolution;
uniform float iTime;
uniform vec3 iPalette[16];
uniform int iPaletteSize;
uniform vec3 iPaletteBg;
uniform vec3 iPaletteFg;

out vec4 fragColor;

vec3 palette(float t) {
    return vec3(0.5) + vec3(0.5) * cos(6.2831853 * (vec3(1.0) * t + vec3(0.0, 0.33, 0.67)));
}

void main() {
    vec2 uv = (gl_FragCoord.xy - 0.5 * iResolution.xy) / iResolution.y;
    float t = iTime * 0.12;
    vec2 p = uv * 5.0;
    float v = sin(p.x + t) + sin(p.y + t) + sin(p.x + p.y + t) + sin(length(p) * 1.5 - 1.5 * t);
    fragColor = vec4(palette(v * 0.12), 1.0);
}
