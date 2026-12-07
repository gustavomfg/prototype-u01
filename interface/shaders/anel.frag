#version 440
// O anel do buraco negro. Original do Ultron.
// Desenhado num quadrado em volta do buraco, em resolução cheia, por cima do fundo:
// a luz soma (alfa 0), o disco cobre.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float lado;        // lado do quadrado, em px
    float raio;        // raio do disco, em px
    float brilho;      // intensidade
    float pulso;       // 0..1: respiração ou voz
    float abertura;    // 1 = normal; >1 o anel abre
    vec4 cor;          // âmbar (ou cinza)
    vec4 nucleo;       // miolo do anel (branco-âmbar)
    vec4 base;         // cor do fundo (para o disco)
};

void main() {
    vec2 p = (qt_TexCoord0 - 0.5) * lado;
    float R = raio * abertura;
    float r = length(p) / R;
    float px = 1.0 / R;                                     // um pixel, em raios
    float ang = atan(p.y, p.x);

    // o anel: um fio fino com miolo claro, um brilho em volta e um segundo halo mais fraco (a lente)
    float doppler = 0.78 + 0.22 * cos(ang + 0.9);           // um lado um pouco mais claro
    float fio = exp(-pow((r - 1.035) / (1.6 * px), 2.0));
    float brilhoFio = exp(-pow((r - 1.05) / (0.07 + 0.05 * pulso), 2.0));
    float halo = 0.30 * exp(-pow((r - 1.42) / 0.16, 2.0));
    float luz = exp(-max(r - 1.0, 0.0) * 2.4) * 0.22;
    float k = brilho * (1.0 + 0.45 * pulso);
    // o disco: preto liso, borda de um pixel; a luz não entra nele
    float disco = 1.0 - smoothstep(1.0 - px, 1.0 + px, r);
    vec3 g = nucleo.rgb * fio * 0.9 * doppler * k
           + cor.rgb * (brilhoFio * 0.75 * doppler + halo + luz) * k;

    // some suave antes da borda do quadrado
    vec2 e = abs(qt_TexCoord0 - 0.5) * 2.0;
    g *= 1.0 - smoothstep(0.72, 1.0, max(e.x, e.y));
    g *= 1.0 - disco;


    vec3 c = g + base.rgb * disco;
    fragColor = vec4(c, disco) * qt_Opacity;
}
