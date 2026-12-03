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
    vec2 uv = gl_FragCoord.xy / iResolution.xy;
    float glow = exp(-uv.y * 5.0) * (0.6 + 0.4 * sin(iTime * 0.05));
    vec3 col = mix(vec3(0.08, 0.05, 0.08), vec3(1.0, 0.85, 0.45), glow);
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
