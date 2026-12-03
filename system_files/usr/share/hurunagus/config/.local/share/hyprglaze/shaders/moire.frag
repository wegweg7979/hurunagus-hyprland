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
    float t = iTime * 0.05;
    vec2 p = uv * 2.0;
    float d = sin(p.x * 60.0 * sin(t * 0.1)) * cos(p.y * 60.0 * cos(t * 0.12)) * 0.5 + 0.5;
    float g = smoothstep(0.35, 0.65, d);
    vec3 col = vec3(0.6, 0.6, 0.7) * (0.4 + 0.6 * g);
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
