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
    float a = atan(uv.y, uv.x) + iTime * 0.2;
    float r = length(uv) * 4.0;
    float s = sin(r * 8.0 + iTime * 0.5);
    float g = 1.0 / (1.0 + r * r * 0.2);
    int seg = int(floor((a + 3.14159) / 1.57079) + 1.0);
    int pick = (seg % 4) + 1;
    vec3 c = (iPaletteSize > pick) ? iPalette[pick] : vec3(1.0, 0.85, 0.35);
    vec3 col = c * (0.25 + 0.75 * (s * 0.5 + 0.5) * g);
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
