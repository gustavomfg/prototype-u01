#version 440
// O fundo do HUD: estrelas esparsas e filamentos de fumaça curvando em volta do buraco negro.
// Original do Ultron. Renderizado em meia resolução (layer.textureSize) e a poucos quadros por segundo.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 tamanho;     // tamanho do item em px lógicos
    vec2 centro;      // centro do buraco, em px
    float raio;       // raio do disco preto, em px
    float fase;       // giro acumulado (rad): só cresce devagar
    float tempo;      // segundos, para a cintilação
    float brilho;     // intensidade geral
    float fumaca;     // quantidade de fumaça
    float estrelas;   // quantidade de estrelas
    vec4 cor;         // cor da fumaça (âmbar ou cinza)
    vec4 base;        // cor do fundo
    vec4 estrela;     // cor das estrelas
};

float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }

float noise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

float fbm(vec2 p) {
    float v = 0.0, a = 0.5;
    mat2 m = mat2(1.6, 1.2, -1.2, 1.6);
    for (int i = 0; i < 5; i++) { v += a * noise(p); p = m * p; a *= 0.5; }
    return v;
}

mat2 rot(float a) { float c = cos(a), s = sin(a); return mat2(c, -s, s, c); }

void main() {
    vec2 px = qt_TexCoord0 * tamanho;
    vec2 d = (px - centro) / raio;
    float r = length(d);

    // lente: o espaço gira mais perto do disco (curva os filamentos em volta do anel); o todo gira devagar
    vec2 q = rot(fase + 1.9 / (r + 0.35)) * d;
    // fumaça: ruído com o domínio torcido por outro ruído, esticado ao longo da volta
    vec2 w = vec2(fbm(q * 0.9 + 3.1), fbm(q * 0.9 - 1.7));
    float f = fbm(q * vec2(1.1, 0.55) + 1.8 * w);
    // fios: cristas finas do ruído (onde ele cruza o meio), sobre um véu mais largo
    float crista = pow(1.0 - abs(2.0 * fbm(q * vec2(1.6, 0.7) + 2.4 * w) - 1.0), 6.0);
    float fil = 0.35 * smoothstep(0.45, 0.95, f) + crista * (0.4 + 0.6 * f);
    float perto = exp(-pow((r - 1.45) / 1.35, 2.0));       // mais forte em volta do anel
    float longe = 0.22 * exp(-r / 9.0);                    // um véu bem fraco no resto
    float fora = smoothstep(0.98, 1.25, r);                // o disco esconde o que está atrás
    float smoke = fil * (perto + longe) * fumaca * fora;

    // estrelas: poucas, minúsculas, quase paradas; cintilam devagar e raramente
    vec2 cel = floor(px / 26.0);
    float h = hash(cel);
    float star = 0.0;
    if (h > 0.93) {
        vec2 pos = (cel + vec2(hash(cel + 7.1), hash(cel + 3.3))) * 26.0;
        float s = exp(-dot(px - pos, px - pos) / 0.9);
        float tw = 0.75 + 0.25 * sin(tempo * (0.15 + 0.35 * hash(cel + 1.3)) + h * 60.0);
        star = s * tw * (0.35 + 0.65 * hash(cel + 9.9)) * estrelas * fora;
    }

    // um brilho quente bem largo em volta (a luz que escapa)
    float aura = 0.10 * exp(-pow(max(r - 1.0, 0.0) / 2.2, 2.0)) * fora;

    vec3 c = base.rgb + cor.rgb * (smoke * 0.42 + aura) * brilho + estrela.rgb * star;
    fragColor = vec4(c, 1.0) * qt_Opacity;
}
