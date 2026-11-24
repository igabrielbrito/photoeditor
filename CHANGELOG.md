# Histórico de versões

Formato baseado em [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/);
versões seguem [SemVer](https://semver.org/lang/pt-BR/).

## [Não lançado]

### Análise mais completa
- A análise agora olha muito mais coisas em cada foto (e leva mais tempo): o que aparece na cena (câmera, tripé, computador, mesa de som, palco), quantas pessoas há, quem está com as mãos levantadas, o que chama atenção, a silhueta das pessoas, as cores (luz de LED forte, pele fora do tom) e a expressão de cada rosto (sorriso, olhos, boca, posição da cabeça).
- Prévia maior para as medições (1536 px).

### Exposição
- A exposição é medida no rosto e nas pessoas, não na foto inteira. Num palco com canhão de luz e fundo preto, o app não clareia mais a foto à toa.
- Proteções: não estourar o rosto, segurar a correção em fundo escuro quando o assunto já está bem iluminado e baixar os Pretos quando precisar clarear.
- A uniformização compara cada foto com as da mesma cena (a mesma pessoa, com a mesma luz), misturada com o evento: pele escura não é tratada como foto escura.
- Com exemplos, a exposição se adapta à luz do rosto de cada foto (deixa o rosto tão claro quanto você deixou nas fotos parecidas).

### Preto e branco e sugestões
- Bastidores (voluntários com câmera, tripé, computador, mesa de som) ficam em preto e branco pela regra do perfil, guardando a versão colorida; cor estranha vira sugestão de P&B. Cada regra pode aplicar, sugerir ou não fazer nada.
- O app aprende P&B com as suas fotos (inclusive quando você usa só o botão P&B do Lightroom) e o seu histórico vale mais que a regra.
- Versões alternativas: palavra-chave "PhotoEditor: testar P&B" / "testar <preset>", troca de versão no inspetor e no menu da foto, e opção de duplicar a foto com a outra versão (IMG_1234-PB.CR2).
- Conferência dupla: quando as fotos parecidas e o modelo treinado discordam, a foto ganha "PhotoEditor: revisar edição" e a outra versão vira sugestão.
- Fotos seguidas da mesma cena ficam com o mesmo preset.
- Filtros na revisão: com outra versão, para revisar e em P&B. Miniatura, inspetor e foto grande em P&B quando a edição é P&B.

### Pré-seleção
- Caretas (olho semicerrado, boca torta no meio de uma palavra) são rejeitadas; foco no fundo é rejeitado; rosto cortado na borda é marcado.
- Em sequências, fica a foto com melhor expressão (sorriso, olhos abertos) e rosto mais nítido.
- Palco escuro com o assunto iluminado não é mais "escura", e telão estourado atrás não é mais "estourada".

### Aprendizado
- Exemplos guardam a análise nova; adicione de novo as pastas de exemplo para o app usar rosto, cor e cena. A calibração ajusta também os pesos de assunto, cor, cena e a adaptação da exposição. O relatório mostra o acerto de P&B.

### Aprendizado (0.2)
- Modelo treinado no próprio Mac com as suas fotos editadas (classificador de preset + regressões dos ajustes), sem nuvem.
- Três métodos (fotos parecidas, modelo treinado, combinado) e modo automático que usa o que acertou mais.
- "Treinar e Avaliar": validação cruzada separada por evento, calibração automática da comparação e relatório de precisão (preset certo, erro de exposição, temperatura, tint, Denoise), com "Copiar Relatório".
- Leitura do arquivo `.acr` do Lightroom (Denoise com IA, máscaras) e sugestão de Denoise por palavra-chave.

### Fluxo do culto
- Importar em partes: adicionar fotos a um evento existente (o app sugere quando o cartão continua um evento recente) e refazer a pré-seleção com o evento inteiro.
- Continuar a análise de uma importação interrompida.
- Velocidade da análise: automática (máxima na tomada, equilibrada na bateria, econômica no Modo de Pouca Energia), máxima ou econômica.
- Resumo do evento com o tempo de cada etapa.
- O Mac não dorme durante a importação; na tomada, a tela pode ficar acesa durante a análise.

### Tela de análise
- Durante a importação, a área de conteúdo vira uma tela de análise: contador, linha de status com o que está acontecendo de verdade, presets escolhidos e miniaturas surgindo.
- Brilho HDR (EDR) em volta da janela, desenhado em Metal: 120 Hz e brilho máximo na tomada, 60 Hz e brilho menor na bateria; ondulações a cada acontecimento; versão simples sem HDR; desliga com "Reduzir movimento" ou Modo de Pouca Energia. Prévia nos Ajustes.


### Design (macOS 27 · Liquid Glass)
- Compilado com o SDK do macOS 27 (funciona a partir do macOS 26): Liquid Glass na barra lateral, na barra de ferramentas e nos controles flutuantes.
- Seleção e ícones ficam cinza quando a janela não está ativa; vidro interativo nos controles da foto grande.
- Ícone em camadas (Icon Composer), com as aparências clara, escura, transparente e colorida feitas pelo sistema.
- Barra de ferramentas agrupada: filtro Todas/Mantidas/Rejeitadas, filtro por motivo, tamanho das miniaturas e "Abrir no Lightroom" em destaque.
- Progresso da importação num painel de vidro flutuante, sem empurrar o conteúdo.
- Foto grande com controles de vidro (anterior, manter, rejeitar, próxima).
- Assistente de importação com cabeçalho por passo e botões padrão do sistema.
- Perfis editados num formulário no estilo dos Ajustes do Sistema, escolhidos na barra de ferramentas.
- Busca de eventos na barra lateral, menus com ícones e dicas nativas (TipKit).
- Modo demonstração (`--demo`) e capturas de tela automáticas no CI.

### Adicionado
- Detecção do cartão da câmera (pasta DCIM) com contagem de fotos e aviso de fotos já importadas.
- Assistente de importação em 3 passos (evento, o que fazer, resumo), lembrando as últimas escolhas.
- Cópia com verificação (cada arquivo é conferido byte a byte) e resolução de nomes repetidos entre câmeras.
- Análise local: nitidez, exposição, rostos, olhos, cenas repetidas e nota estética (macOS 15+).
- Pré-seleção com regras por perfil (rejeitar, só marcar ou ignorar) e rigor ajustável.
- Pré-edição: preset padrão + uniformização de exposição/temperatura, ou aprendizado com fotos já editadas.
- Gravação de XMP ao lado de cada RAW, sem nunca sobrescrever edições feitas no Lightroom.
- Revisão com grade, filtros, atalhos P/X/U e inspetor.
- Perfis com presets, exemplos e configurações próprias.
- Canais dev e produção instaláveis lado a lado.
