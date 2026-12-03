#version 300 es
precision highp float;

uniform vec3 iResolution;
uniform float iTime;
uniform vec3 iPalette[16];
uniform int iPaletteSize;
uniform vec3 iPaletteBg;
uniform vec3 iPaletteFg;

out vec4 fragColor;

void main() {
    vec2 uv = (gl_FragCoord.xy - 0.5 * iResolution.xy) / iResolution.y;
    float a = atan(uv.y, uv.x) + iTime * 0.15;
    float r = length(uv) * 8.0 + 0.5;
    vec3 col = vec3(0.0);
    for (int i = 0; i < 4; i++) {
        float seg = float(i) / 4.0;
        float s = smoothstep(0.6, 1.0, mod(a - seg * 6.2831853, 6.2831853 / 4.0));
        float g = exp(-r * r * 0.6) * (0.8 + 0.4 * sin(r * 4.0 - iTime * 0.2));
        col += vec3(1.0, 0.75, 0.35) * g * s * 0.25;
    }
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
