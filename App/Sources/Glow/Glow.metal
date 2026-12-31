// Brilho em volta da janela durante a análise, inspirado no brilho do
// Apple Intelligence: borda fina muito brilhante (HDR) + halo suave para
// dentro, cores contidas fluindo em volta da janela, "respiração" e
// ondulações quando algo acontece.
//
// Parâmetros (u[]):
//  0 largura (px)      1 altura (px)      2 tempo (s)        3 fase do fluxo
//  4 intensidade 0–1   5 pico HDR (≥ 1)   6 raio do canto    7 largura do halo (px)
//  8 largura da borda  9 assentamento 0–1 10 entrada 0–1     11 nº de ondulações
// 12 + 4·i: ondulação i → posição (0–1 no perímetro), idade (s), força, —

#include <metal_stdlib>
using namespace metal;

struct GlowVertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex GlowVertexOut glow_vertex(uint vid [[vertex_id]]) {
    const float2 positions[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    GlowVertexOut out;
    out.position = float4(positions[vid], 0.0, 1.0);
    out.uv = positions[vid] * 0.5 + 0.5;
    return out;
}

// Distância (com sinal) até um retângulo de cantos arredondados centrado na origem.
static float roundedRectDistance(float2 p, float2 halfSize, float radius) {
    float2 q = abs(p) - halfSize + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

// Paleta cíclica: laranja, rosa, roxo, azul, ciano (em sRGB), convertida para linear.
static float3 palette(float t) {
    const float3 colors[6] = {
        float3(1.00, 0.58, 0.24),
        float3(1.00, 0.36, 0.56),
        float3(0.72, 0.40, 1.00),
        float3(0.33, 0.52, 1.00),
        float3(0.30, 0.86, 1.00),
        float3(1.00, 0.58, 0.24)
    };
    float x = fract(t) * 5.0;
    int index = int(floor(x));
    float f = smoothstep(0.0, 1.0, fract(x));
    float3 srgb = mix(colors[index], colors[index + 1], f);
    return pow(srgb, float3(2.2));
}

fragment float4 glow_fragment(GlowVertexOut in [[stage_in]], constant float *u [[buffer(0)]]) {
    float2 size = float2(u[0], u[1]);
    float time = u[2];
    float phase = u[3];
    float intensity = u[4];
    float headroom = u[5];
    float radius = u[6];
    float band = u[7];
    float rim = u[8];
    float settle = u[9];
    float entry = u[10];
    int rippleCount = int(u[11]);

    if (intensity <= 0.001) {
        return float4(0.0);
    }

    float2 p = in.uv * size - size * 0.5;
    float inside = -roundedRectDistance(p, size * 0.5, radius); // 0 na borda, cresce para dentro

    // A entrada faz o brilho "nascer" das bordas.
    float reach = band * (0.25 + 0.75 * entry);
    if (inside > reach * 1.6) {
        return float4(0.0);
    }

    // Posição ao longo do perímetro (0–1).
    float2 n = p / (size * 0.5);
    float s = atan2(n.y, n.x) / (2.0 * M_PI_F) + 0.5;

    // Duas camadas de cor fluindo em sentidos opostos.
    float3 a = palette(s + phase * 0.11);
    float3 b = palette(-s + phase * 0.07 + 0.37);
    float wave = 0.5 + 0.5 * sin(s * 6.2831853 * 3.0 + phase * 1.3);
    float3 color = mix(a, b, 0.3 + 0.35 * wave);
    // No fim, as cores convergem para uma luz quente e calma.
    color = mix(color, pow(float3(1.0, 0.96, 0.9), float3(2.2)), settle);

    // Largura viva ao longo do perímetro.
    float widthMod = 0.72 + 0.22 * sin(s * 6.2831853 * 2.0 - phase * 0.9) + 0.08 * sin(s * 6.2831853 * 5.0 + phase * 1.7);

    // Ondulações percorrendo a borda nos dois sentidos.
    float ripple = 0.0;
    for (int i = 0; i < rippleCount && i < 8; i++) {
        float position = u[12 + i * 4];
        float age = u[13 + i * 4];
        float strength = u[14 + i * 4];
        float travel = age * 0.16;
        float d1 = fract(s - position - travel + 0.5) - 0.5;
        float d2 = fract(s - position + travel + 0.5) - 0.5;
        float envelope = exp(-age * 1.3) * strength;
        ripple += envelope * (exp(-d1 * d1 * 700.0) + exp(-d2 * d2 * 700.0));
    }

    float width = max(reach * widthMod * (1.0 + 0.7 * ripple), 1.0);
    float halo = exp(-inside / width * 2.4);
    float rimLine = exp(-(inside * inside) / max(rim * rim, 0.25));
    float breathe = 0.86 + 0.14 * sin(time * 1.7);
    float level = intensity * breathe;

    // A borda chega ao pico HDR; o halo fica perto do branco normal.
    float peak = mix(1.0, headroom, 0.9) * (1.0 + 0.6 * ripple);
    float3 light = color * (rimLine * peak + halo * 0.85);
    float alpha = clamp((halo * 0.7 + rimLine) * level, 0.0, 1.0);
    return float4(light * alpha * level, alpha);
}

// Brilho da revisão: verde (manter) ou vermelho (rejeitar) correndo pela
// borda na horizontal, no sentido do gesto. Enquanto você arrasta, a luz
// avança junto; ao decidir, uma onda clara atravessa a janela e apaga.
//
// Parâmetros (u[]):
//  0 largura (px)   1 altura (px)   2 pico HDR (≥ 1)   3 raio do canto
//  4 largura do halo (px)   5 largura da borda
//  6 gesto: avanço 0–1   7 gesto: sentido (+1 direita / −1 esquerda)
//  8 onda: progresso 0–1 (< 0 = sem onda)   9 onda: sentido

static float3 swipeColor(float direction) {
    float3 keep = float3(0.20, 1.00, 0.42);
    float3 reject = float3(1.00, 0.24, 0.22);
    return pow(direction > 0.0 ? keep : reject, float3(2.2));
}

fragment float4 swipe_fragment(GlowVertexOut in [[stage_in]], constant float *u [[buffer(0)]]) {
    float2 size = float2(u[0], u[1]);
    float headroom = u[2];
    float radius = u[3];
    float band = u[4];
    float rim = u[5];
    float live = u[6];
    float liveDirection = u[7];
    float wave = u[8];
    float waveDirection = u[9];

    float2 p = in.uv * size - size * 0.5;
    float inside = -roundedRectDistance(p, size * 0.5, radius);
    if (inside > band * 1.8 || (live <= 0.001 && wave < 0.0)) {
        return float4(0.0);
    }
    float halo = exp(-inside / band * 2.2);
    float rimLine = exp(-(inside * inside) / max(rim * rim, 0.25));
    float x = in.uv.x;
    float3 light = float3(0.0);
    float alpha = 0.0;

    // Gesto em andamento: a luz enche a borda até onde o gesto chegou,
    // mais forte na frente.
    if (live > 0.001) {
        float f = liveDirection > 0.0 ? x : 1.0 - x;
        float reach = live * 1.15;
        float fill = 1.0 - smoothstep(reach - 0.18, reach, f);
        float front = exp(-pow((f - reach) / 0.07, 2.0));
        float amount = (fill * 0.55 + front) * smoothstep(0.0, 0.25, live);
        float a = clamp((halo * 0.75 + rimLine) * amount, 0.0, 1.0);
        float peak = mix(1.0, headroom, 0.5 + 0.5 * live);
        light += swipeColor(liveDirection) * (rimLine * peak + halo * 0.9) * a;
        alpha = max(alpha, a);
    }

    // Decisão: uma onda atravessa a janela no sentido do gesto e apaga.
    if (wave >= 0.0) {
        float f = waveDirection > 0.0 ? x : 1.0 - x;
        float front = wave * 1.35 - 0.1;
        float crest = exp(-pow((f - front) / 0.11, 2.0));
        float trail = (1.0 - smoothstep(front - 0.45, front, f)) * step(f, front);
        float fade = 1.0 - smoothstep(0.55, 1.0, wave);
        float amount = (crest * 1.2 + trail * 0.5) * fade;
        float width = 1.0 + 0.6 * crest;
        float waveHalo = exp(-inside / (band * width) * 2.2);
        float a = clamp((waveHalo * 0.8 + rimLine) * amount, 0.0, 1.0);
        light += swipeColor(waveDirection) * (rimLine * headroom * (1.0 + 0.5 * crest) + waveHalo) * a;
        alpha = max(alpha, a);
    }
    // Os cantos de cima encostam na barra, e não no canto da janela: quem corta
    // a luz do lado de fora da curva é o desenho.
    float cut = p.y > 0.0 ? clamp(inside + 0.5, 0.0, 1.0) : 1.0;
    return float4(light, alpha) * cut;
}
