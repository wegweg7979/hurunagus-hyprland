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
    vec3 bg = (iPaletteSize > 0) ? iPalette[0] : vec3(0.05, 0.06, 0.10);
    vec3 fg = (iPaletteSize > 1) ? iPalette[1] : vec3(0.5, 0.45, 0.30);
    vec3 col = mix(bg, fg, smoothstep(0.0, 1.0, uv.y + sin(iTime * 0.05) * 0.15));
    col = clamp(col, 0.0, 1.0);
    fragColor = vec4(col, 1.0);
}
