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
    float t = iTime * 0.04;
    vec3 deep = (iPaletteSize > 0) ? iPalette[0] : vec3(0.02, 0.06, 0.14);
    vec3 mid = (iPaletteSize > 1) ? iPalette[1] : vec3(0.05, 0.20, 0.45);
    vec3 top = (iPaletteSize > 2) ? iPalette[2] : vec3(0.15, 0.45, 0.85);
    vec3 col = mix(deep, mid, sin(uv.y * 10.0 + t) * 0.5 + 0.5);
    col = mix(col, top, smoothstep(0.0, 1.0, uv.y * 0.7 + t * 0.2));
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
