#version 440
// Movimento calmo: nada aqui acelera sozinho; os três relógios vêm prontos do QML, e o que muda entre
// estados é sobretudo intensidade, densidade e brilho. Nada treme; a parede só respira.
// O campo: feixes de fibras finas com sinais correndo, nós de decisão, tudo preso num lacre.
// Perto da parede as fibras se deitam ao longo dela e se comprimem (a pressão).
// Na permissão, o fluxo converge para um ponto da parede (o portão), que abre em âmbar.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float flowT;     // relógio do fluxo das fibras (avança na velocidade do estado; ver visual.json)
    float sigT;      // relógio dos sinais
    float waveT;     // relógio das ondas da fala
    float energy;    // intensidade: pressão, nós e parede (já inclui o pico dos eventos)
    float busy;      // densidade de sinais 0..1
    float bright;    // brilho geral das fibras
    float breath;    // respiração da parede, -1..1, lenta
    float speech;    // 0..1 amplitude das ondas da fala
    float ask;       // 0..1 pedindo permissão
    float pass;      // 0..1 o instante em que ele passa (permitido)
    float density;   // 0..1 memórias
    float aspect;    // largura / altura
    float compact;   // 1 no ícone
    float pixels;    // altura em pixels: o espaçamento das fibras é medido em pixels
    float gateX;     // direção do portão (unitária)
    float gateY;
};

const vec3 BONE   = vec3(0.80, 0.83, 0.79);
const vec3 SIGNAL = vec3(1.00, 0.99, 0.95);
const vec3 AMBER  = vec3(1.00, 0.69, 0.13);

float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
vec2 hash2(float n) { return fract(sin(vec2(n, n + 1.7)) * vec2(43758.5453, 22578.1459)); }

float noise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

float fbm(vec2 p) {
    float v = 0.0, a = 0.5;
    mat2 r = mat2(0.8, -0.6, 0.6, 0.8);
    for (int i = 0; i < 3; i++) { v += a * noise(p); p = r * p * 2.03 + 11.7; a *= 0.5; }
    return v;
}

float sdRoundBox(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

// linha de 1 px (ou w px) sobre as cristas de uma coordenada periódica, nítida em qualquer escala
float lines(float x, float w) {
    float f = abs(fract(x) - 0.5);
    float px = f / max(fwidth(x), 1e-4);
    return 1.0 - smoothstep(w * 0.5, w * 0.5 + 1.0, px);
}

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 p = (uv * 2.0 - 1.0) * vec2(aspect, 1.0);
    p.y = -p.y;
    bool icon = compact > 0.5;
    float t = flowT;
    float unit = pixels * 0.5;                 // pixels por unidade de p

    // o lacre
    vec2 box = vec2(aspect, 1.0) * (icon ? 0.80 : 0.88);
    float corner = icon ? 0.30 : 0.10;
    float ang = atan(p.y, p.x);
    float d = sdRoundBox(p, box, corner);
    // atividade: 0 em repouso; comanda a força da parede (contraste entre estados)
    float level = clamp(max(max(energy, speech * 0.8), ask), 0.0, 1.0);

    vec2 gate = normalize(vec2(gateX, gateY) + 1e-5);
    // o ponto da parede na direção do portão: busca binária sobre a distância ao lacre
    float lo = 0.0, hi = length(box) + 0.5;
    for (int i = 0; i < 10; i++) {
        float mid = 0.5 * (lo + hi);
        if (sdRoundBox(gate * mid, box, corner) < 0.0) lo = mid; else hi = mid;
    }
    vec2 gp = gate * lo;
    float nearGate = exp(-dot(p - gp, p - gp) * (icon ? 4.0 : 2.5));

    // fluxo: um campo de direções suave; as fibras são as curvas de nível de uma função "corrente"
    vec2 w = p * (icon ? 1.3 : 1.15);
    vec2 warp = vec2(fbm(w + vec2(0.0, t)), fbm(w + vec2(4.1, -t * 0.8))) - 0.5;
    vec2 q = w + (icon ? 0.55 : 1.1) * warp;            // no ícone, fibras mais paralelas
    // pedido: as fibras dobram e correm para o portão
    q = mix(q, q + (gp - p) * 0.8, ask * nearGate * 1.5);
    // fala: ondas saindo do centro
    float wave = sin(length(p) * 7.0 - waveT * 6.2832);
    q += normalize(p + 1e-5) * wave * speech * 0.05;
    float crest = smoothstep(0.55, 1.0, wave) * speech;   // anéis claros que saem do centro

    float wall = smoothstep(icon ? -0.08 : -0.13, -0.01, d); // 0 no meio, 1 colado na parede
    float spacing = icon ? 8.0 : 7.0 - density * 2.0;  // pixels entre fibras
    float stream = q.y + (icon ? 0.15 : 0.35) * fbm(q * 1.7 + 2.0);
    // perto da parede, as fibras seguem o contorno e se apertam
    float across = mix(stream, d * 1.6, wall * 0.9) * unit / spacing;
    // pedido: perto do portão as fibras viram raios que se afunilam até a fenda
    vec2 relG = p - gp;
    float distG = length(relG);
    float angG = atan(dot(relG, vec2(-gate.y, gate.x)), dot(relG, -gate));
    float funnel = ask * (1.0 - smoothstep(0.15, icon ? 0.9 : 1.3, distG));
    across = mix(across, angG * (icon ? 6.0 : 26.0), funnel);
    float strand = lines(across, icon ? 1.6 : 0.9);
    float strandWide = lines(across, icon ? 4.5 : 2.2);    // os sinais são mais largos que as fibras

    // feixes: as fibras só aparecem forte onde o fluxo se adensa
    float bundle = smoothstep(0.36, 0.56, fbm(q * vec2(0.6, 2.2) + vec2(t * 0.5, 0.0)));
    bundle = max(bundle, wall * 0.8);                  // contra a parede, tudo se acumula
    bundle = max(bundle, funnel);
    float strength = mix(icon ? 0.45 : 0.06, 1.0, bundle);

    // uma segunda família, cruzando a primeira: onde se encontram, o fluxo decide
    mat2 rot = mat2(0.34, -0.94, 0.94, 0.34);
    vec2 q2 = rot * q + 7.3;
    float across2 = (q2.y + 0.4 * fbm(q2 * 1.5)) * unit / (spacing * 1.25);
    float strand2 = icon ? 0.0 : lines(across2, 0.8) * (1.0 - wall);
    float strand2Wide = icon ? 0.0 : lines(across2, 2.0) * (1.0 - wall);
    float bundle2 = smoothstep(0.50, 0.66, fbm(q2 * vec2(0.5, 1.8) + vec2(-t * 0.4, 3.0)));
    float strength2 = bundle2 * (0.20 + energy * 0.7);

    // sinais: traços com rastro correndo pelas fibras; mais e mais rápidos pensando
    float lane = floor(across);
    float st = sigT;                                     // os sinais andam no relógio deles, sem acelerar
    float along = (q.x + 0.3 * q.y) * (icon ? 1.4 : 1.0);
    along = mix(along, -distG * 2.0, funnel);          // no funil, os sinais correm para a fenda
    float ph = fract(along * 0.45 - st + hash(vec2(lane, 7.0)));
    float lit = step(hash(vec2(lane, 3.0)), 0.03 + busy * 0.75) * strength;
    float head = smoothstep(icon ? 0.93 : 0.975, 1.0, ph);
    float tail = smoothstep(icon ? 0.6 : 0.70, 1.0, ph) * 0.5;
    float signal = (head * 1.4 * strandWide + tail * strand) * lit;
    float lane2 = floor(across2);
    float ph2 = fract(q2.x * 0.5 + st * 0.8 + hash(vec2(lane2, 9.0)));
    float lit2 = step(hash(vec2(lane2, 5.0)), 0.01 + busy * 0.65) * strength2;
    signal += (smoothstep(0.975, 1.0, ph2) * 1.3 * strand2Wide + smoothstep(0.75, 1.0, ph2) * 0.4 * strand2) * lit2;

    // nós de decisão: onde o fluxo escolhe; acendem pensando
    float nodes = 0.0;
    int count = icon ? 1 : 6;
    for (int i = 0; i < 6; i++) {
        if (i >= count) break;
        vec2 n = (hash2(float(i) * 3.1 + 1.0) * 2.0 - 1.0) * box * 0.62;
        float r = length(p - n) * unit;                 // em pixels
        // acendem e apagam devagar, sem piscar
        float on = energy * (0.55 + 0.45 * sin(t * 9.0 + float(i) * 1.7));
        // um losango vazado com um ponto: decisão, não alvo
        vec2 dd = abs(p - n) * unit;
        float dia = dd.x + dd.y;
        float ring = 1.0 - smoothstep(0.5, 1.4, abs(dia - (icon ? 4.0 : 6.5)));
        float core = 1.0 - smoothstep(0.8, 2.0, r);
        nodes += (ring * 0.8 + core) * (0.25 + 0.75 * on);
    }

    // dentro
    float inside = 1.0 - smoothstep(-1.0, 0.0, d * unit);
    float pressure = wall * level * (0.3 + energy * 0.7);
    float glow = icon ? max(bright, 0.6) : bright;       // repouso apagado; o ícone continua legível
    vec3 col = vec3(0.0);
    col += BONE * strand * strength * (0.30 + pressure + density * 0.15 + crest * 1.2) * glow;
    col += BONE * strand2 * strength2 * 0.35 * glow;
    col += SIGNAL * signal * 1.4;
    col += SIGNAL * nodes * (0.15 + energy * 0.85);
    col += BONE * 0.03 * strength * glow;               // o vapor dos feixes
    col += BONE * crest * 0.06 * (1.0 - wall);          // a onda também ilumina o vazio entre as fibras
    // âmbar: o pedido tinge tudo, mais forte perto do portão
    float tint = ask * (0.30 + 0.70 * max(nearGate, funnel));
    col = mix(col, (col.r + col.g) * 0.55 * AMBER * 1.5, tint);
    col *= inside;

    // o lacre: parede dura, uma linha interna e marcações de instrumento
    float edgePx = abs(d) * unit;
    // em repouso, um fio fino e apagado; sob pressão, a parede engrossa e acende
    float thick = mix(0.2, icon ? 1.4 : 1.2, level) * (1.0 + 0.5 * breath * level);
    float edge = 1.0 - smoothstep(thick, thick + 1.0, edgePx);
    float inner = icon ? 0.0 : (1.0 - smoothstep(0.4, 1.2, abs(d * unit + 6.0)))
                  * step(0.55, fract(ang * 48.0 / 6.2832)) * level;
    // marcações de instrumento fora da parede, só na janela: traços curtos e espaçados
    float tickPos = abs(fract(ang * 96.0 / 6.2832) - 0.5) * 6.2832 / 96.0 * length(p) * unit; // px até o traço
    float tick = icon ? 0.0 : step(2.0, d * unit) * step(d * unit, 7.0) * (1.0 - smoothstep(0.3, 1.0, tickPos))
                 * (0.25 + 0.75 * level);
    float gap = (1.0 - smoothstep(icon ? 5.0 : 10.0, icon ? 8.0 : 16.0, length(p - gp) * unit)) * ask; // a fenda
    float seal = (edge * mix(0.28, 1.0, level) * (1.0 + 0.25 * breath) + inner * 0.35 + tick * 0.5) * (1.0 - gap);
    col += mix(BONE, AMBER, ask * (0.4 + 0.6 * nearGate)) * seal;
    col += AMBER * gap * (1.0 - smoothstep(0.0, 2.5, edgePx)) * 0.9;

    // o feixe: só com a fenda aberta; atravessa de verdade no instante da passagem
    vec2 rel = p - gp;
    float along2 = dot(rel, gate);
    float side = abs(dot(rel, vec2(-gate.y, gate.x))) * unit;
    float reach = mix(0.05 + 0.03 * breath, 3.0, pass);
    float beam = (1.0 - smoothstep(1.0 + pass * 3.0, 2.5 + pass * 6.0, side))
                 * step(0.0, along2) * (1.0 - smoothstep(0.0, reach, along2));
    col += mix(AMBER, SIGNAL, pass) * beam * (ask * 0.7 + pass * 1.5);

    float alpha = icon ? clamp(inside + seal + beam * (ask + pass), 0.0, 1.0) : 1.0;
    fragColor = vec4(col, 1.0) * alpha * qt_Opacity;
}
