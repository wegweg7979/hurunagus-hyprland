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
    float t = iTime * 0.2;
    vec2 p = uv * 1.8;
    float d = sin(p.x * 6.0 - t) * cos(p.y * 5.0 + t * 0.8) * 0.5 + 0.5;
    float g = 1.0 - smoothstep(0.3, 0.9, abs(d));
    vec3 col = vec3(0.6, 0.45, 0.9) * g;
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
