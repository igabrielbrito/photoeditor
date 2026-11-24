# Próximos passos

Melhorias combinadas. Cada uma só é feita quando o Gabriel pedir.

Feitas na versão 0.2 (falta validar com fotos e no Mac reais):

## Aprendizado (etapa 2)
- [x] Ler os ajustes pesados que o Lightroom grava fora do XMP (arquivo `.acr`: Denoise com IA, máscaras),
      para aprender coisas como "ISO alto → Denoise".
- [x] Relatório de precisão: separar parte dos exemplos, editar sozinho e comparar com o que o Gabriel fez
      (acerto do preset, erro médio de exposição/temperatura). Só números, sem fotos.
- [ ] Calibrar pesos e limites com as fotos reais (presets + 800 a 2.000 fotos editadas). A calibração
      automática já existe; falta rodar com as fotos do Gabriel e revisar os limites da pré-seleção.
- [x] Se a comparação por semelhança não bastar: modelo treinado no próprio Mac (Create ML), sem nuvem.

## Fluxo do culto
- [x] Adicionar a um evento existente (importar em duas partes, trocando o cartão no intervalo) e refazer a
      pré-seleção com o evento inteiro.
- [x] Modo econômico na análise (menos núcleos, prioridade baixa): não esquenta nem liga a ventoinha.
- [x] Resumo de tempo por evento, para medir o ganho real.

## Interface
- [x] Tela de análise: enquanto importa/analisa (um evento por vez), o conteúdo vira uma "cena" grande, em vez
      do painel pequeno: contador grande, uma linha de status que troca com transição suave mostrando o que está
      acontecendo de verdade ("Comparando com 1.240 fotos suas", "Sequência de 6 fotos: escolhida a 4ª",
      "IMG_4231: tremida"), miniaturas surgindo conforme são analisadas. Ao terminar, transição para a revisão.
      Visual sóbrio, no estilo Apple (nada de "Matrix").
- [x] Brilho HDR (EDR) em volta da janela inteira, no estilo do brilho do Apple Intelligence/Siri: colorido mas
      contido (laranja, rosa, roxo, azul, ciano), borda fina bem brilhante + halo suave para dentro, cores fluindo
      em volta da janela, "respiração" de intensidade e uma ondulação discreta a cada acontecimento real
      (sequência encontrada, foto rejeitada). Entrada: o brilho nasce das bordas ao tocar em Começar; saída: as
      cores convergem para uma luz calma e apagam. Velocidade ligada ao ritmo da análise. Metal +
      `wantsExtendedDynamicRangeContent`, desenhando só a faixa da borda; nas telas sem HDR, sem o brilho extra.
      Nunca durante a revisão das fotos.
- [x] Ajuste "Animação durante a análise": Completa (HDR) · Simples (sem HDR) · Desligada.
      Automático: na tomada, 120 Hz (ProMotion) e brilho HDR máximo disponível; na bateria, 60 Hz e brilho
      reduzido (mantém HDR); Modo de Pouca Energia ou "Reduzir movimento" → simples. Continua com a janela
      visível mesmo com outro app em foco; pausa só se a janela estiver escondida ou minimizada.
- [x] Durante a importação, impedir o Mac de dormir (senão a cópia para no meio) e, na tomada, manter a tela
      acesa enquanto a animação roda (opcional), para quem está em volta ver o processo.

Feitas depois da 0.2 (pedido do Gabriel: algoritmo mais completo):

## Análise e edição
- [x] Exposição pelo rosto/assunto com proteção de realces e pretos (palco com fundo escuro).
- [x] Cena: bastidores (câmera, tripé, computador, mesa de som) em P&B; cor estranha → sugerir P&B.
- [x] P&B aprendido com as fotos editadas; histórico vale mais que a regra.
- [x] Versões alternativas (palavra-chave, troca no app, cópia do arquivo opcional) e conferência dupla.
- [x] Expressão: caretas, sorriso, melhor da sequência; foco no fundo; rosto cortado.
- [ ] Conferir com fotos reais: limites de careta, foco no fundo, bastidores e cor estranha.
- [ ] Ajustes de botões que o Gabriel vai comentar.

## 0.4 (pedido do Gabriel depois de testar a 0.3)
- [x] Foco por nível, no olho/rosto/foto, por câmera; rajadas em resolução máxima.
- [x] Ajustar a seleção do evento e ver o resultado na hora.
- [x] Correção aprendida por câmera, lente e luz (linear ou árvores, escolhida na validação cruzada).
- [x] Aprender com as correções no Lightroom (aviso + resumo do que mudou).
- [x] Perfis em galeria com capa.
- [x] Atualização pelo app.
- [ ] Validar o fluxo com o cartão de verdade (inserir o cartão e importar direto).
- [ ] Calibrar os níveis de foco com fotos reais (5D Mark III e 6D).
