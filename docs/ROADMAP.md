# Próximos passos

Melhorias combinadas, na ordem sugerida. Cada uma só é feita quando o Gabriel pedir.

## Aprendizado (etapa 2)
- [ ] Ler os ajustes pesados que o Lightroom grava fora do XMP (arquivo `.acr`: Denoise com IA, máscaras),
      para aprender coisas como "ISO alto → Denoise".
- [ ] Relatório de precisão: separar parte dos exemplos, editar sozinho e comparar com o que o Gabriel fez
      (acerto do preset, erro médio de exposição/temperatura). Só números, sem fotos.
- [ ] Calibrar pesos e limites com as fotos reais (presets + 800 a 2.000 fotos editadas).
- [ ] Se a comparação por semelhança não bastar: modelo treinado no próprio Mac (Create ML), sem nuvem.

## Fluxo do culto
- [ ] Adicionar a um evento existente (importar em duas partes, trocando o cartão no intervalo) e refazer a
      pré-seleção com o evento inteiro.
- [ ] Modo econômico na análise (menos núcleos, prioridade baixa): não esquenta nem liga a ventoinha.
- [ ] Resumo de tempo por evento, para medir o ganho real.

## Interface
- [ ] Tela de análise: enquanto importa/analisa (um evento por vez), o conteúdo vira uma "cena" grande, em vez
      do painel pequeno: contador grande, uma linha de status que troca com transição suave mostrando o que está
      acontecendo de verdade ("Comparando com 1.240 fotos suas", "Sequência de 6 fotos: escolhida a 4ª",
      "IMG_4231: tremida"), miniaturas surgindo conforme são analisadas. Ao terminar, transição para a revisão.
      Visual sóbrio, no estilo Apple (nada de "Matrix").
- [ ] Brilho HDR (EDR) em volta da área de conteúdo (borda viva, colorida, em movimento), velocidade ligada ao
      ritmo da análise: acelera quando processa rápido, desacelera e assenta no fim. Metal +
      `wantsExtendedDynamicRangeContent`; nas telas sem HDR, a mesma animação sem o brilho extra.
      Nunca durante a revisão das fotos.
- [ ] Ajuste "Animação durante a análise": Completa (HDR) · Simples (sem HDR) · Desligada.
      Automático: na tomada, brilho HDR máximo disponível; na bateria, brilho reduzido (mantém HDR);
      Modo de Pouca Energia ou "Reduzir movimento" → simples. Pausa com a janela oculta ou em segundo plano;
      limita a taxa de quadros durante a análise para não competir com ela.
