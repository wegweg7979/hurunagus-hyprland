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
    float t = iTime * 0.1;
    float a = atan(uv.y, uv.x);
    float r = length(uv) * 3.0;
    float g = exp(-r * 0.5) * (0.6 + 0.4 * cos(a * 3.0 + t * 0.5));
    vec3 col = vec3(0.95, 0.85, 0.35) * g;
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
