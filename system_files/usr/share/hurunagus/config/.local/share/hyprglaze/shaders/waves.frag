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
    float t = iTime * 0.08;
    float y = uv.y + sin(uv.x * 12.0 + t * 0.5) * 0.03 + sin(uv.x * 5.0 - t * 0.2) * 0.015;
    vec3 a = (iPaletteSize > 0) ? iPalette[0] : vec3(0.08, 0.10, 0.16);
    vec3 b = (iPaletteSize > 1) ? iPalette[1] : vec3(0.25, 0.55, 0.9);
    vec3 c = (iPaletteSize > 2) ? iPalette[2] : vec3(0.95, 0.88, 0.25);
    vec3 col = mix(a, b, uv.x) + mix(b, c, y);
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
