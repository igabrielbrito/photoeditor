# PhotoEditor

App para Mac que prepara as fotos de um evento para o Lightroom: conecta o
cartão, ele copia, pré-seleciona e pré-edita. Você abre o Lightroom com tudo
pronto e só dá o toque final.

Tudo roda **no próprio Mac, sem internet** (funciona no meio de um retiro).
Em português e em inglês: segue o idioma do Mac, ou o que você escolher em
Ajustes › Geral.

## Como funciona

1. **Conecte o cartão.** O app aparece com o número de fotos e mostra só o que
   ainda não foi importado.
2. **Importe numa tela só:** o nome já vem sugerido pela data ("Culto Domingo
   Noite"), com o perfil e o destino. O que vale só para aquele evento
   (intensidade, foco, preto e branco) fica em "Opções deste evento".
3. **Cópia verificada** para `<pasta>/<AAAA-MM-DD> <Evento>/` (padrão: Imagens ›
   PhotoEditor, fora do iCloud). O app confere o espaço antes, pula arquivos com
   defeito (e mostra quais) e solta o cartão assim que a cópia termina. O cartão
   nunca é alterado.
4. **Análise local** de cada foto: nitidez do rosto e do fundo, luz do assunto
   e do fundo, rostos (olhos, sorriso, boca, posição da cabeça), pessoas e mãos
   levantadas, o que aparece na cena (câmera, tripé, computador, mesa de som,
   palco), cores, cenas repetidas em sequência e nota estética. Ela é salva
   enquanto acontece: dá para pausar e continuar de onde parou.
5. **Pré-seleção:** marca como rejeitadas as desfocadas, com foco no fundo,
   caretas, estouradas e repetidas; em sequências fica a de melhor expressão e
   foco (cada regra pode rejeitar, só marcar ou ser ignorada).
6. **Pré-edição:** aplica o preset do perfil e uniformiza a exposição medindo o
   rosto e as pessoas (sem lavar os pretos num palco escuro); bastidores em P&B;
   com fotos de exemplo, escolhe preset, P&B e ajustes com base no que você fez
   em fotos parecidas. Quando vale testar outra versão, dá para trocar no app.
7. **XMP ao lado de cada RAW**, com preset, ajustes e estrelas: rejeitada fica
   com a marca de rejeitada do Lightroom (sem estrelas), mantida com 1 estrela e
   destaque com 2. No Lightroom, abra a pasta na aba **Local** e filtre por 1
   estrela ou mais. O app nunca gira as fotos nem mexe na perspectiva.

**Lightroom e o app juntos:** a nota que você muda no Lightroom volta para o
app (marcar como rejeitada no Lightroom = rejeitada aqui). O app só para de
mexer numa foto quando você muda os ajustes dela no Lightroom. O Lightroom só lê
o que mudou no app quando é aberto de novo: o app avisa e tem **Reabrir o
Lightroom**.

Depois de editar no Lightroom, use **Aprender com as Correções** na tela do
evento (o app avisa quantas fotos você editou): ele aprende o que você mudou,
inclusive o que muda de câmera para câmera e de lente para lente.

### Revisar

**Revisar** abre uma foto por vez e passa sozinho para a próxima a cada escolha:

| Tecla | O que faz |
| --- | --- |
| → ou P | Manter |
| ← ou X | Rejeitar |
| Return ou Espaço | Aceitar a decisão do app |
| U | Voltar à decisão do app |
| ↑ | Foto anterior, sem decidir |
| ↓ | Próxima foto, sem decidir |
| F | Ver o rosto de perto, enquanto segura |
| E | Ver com a edição, enquanto segura |
| Z | Desfazer |
| ? | Mostrar os atalhos |
| Esc | Fechar a revisão |

Com o mouse, um movimento para a direita mantém e para a esquerda rejeita (também
dá para arrastar a foto ou deslizar dois dedos no trackpad). A roda anda pelas
fotos sem decidir. Em **Ajustes › Revisão** você escolhe a sensibilidade, em
cinco níveis, e experimenta ali mesmo.

Nas miniaturas do evento:

| Tecla | O que faz |
| --- | --- |
| P | Manter |
| X | Rejeitar |
| U | Voltar à decisão do app |
| Espaço | Abrir a foto grande (ou só as escolhidas) |
| Esc | Ficar com uma foto só |

Com ⇧, ⌘ e ⌘A você escolhe várias fotos: a tecla vale para todas de uma vez, e
um ⌘Z desfaz.

⌘Z desfaz em qualquer tela. A foto que você decidiu não muda mais quando a
seleção ou a análise mudam, e o app aprende com as suas escolhas.

O painel ao lado das fotos tem três partes. **Foto** mostra a decisão, o motivo e
a edição da foto escolhida. **Seleção** muda o nível de foco (como no Lightroom),
onde ele precisa estar (olho, rosto, foto) e o rigor das outras regras, com o
resultado nas fotos na hora. **Edição** troca o perfil, o estilo, a intensidade e
o recorte só deste evento. Se você já editou fotos no Lightroom, o app pergunta
antes de mexer nelas.

### Linha do tempo
Em cima das fotos, o dia do evento numa linha: passe o mouse para ver a foto e a
hora de cada momento, e role ou arraste para a grade ir até lá. Com mais de um
fotógrafo, dá para abrir uma linha para cada um. ⌥⌘T mostra e esconde.

### Vários fotógrafos
- **Acertar Relógios** (menu Evento): se as horas das câmeras não combinam, o app
  procura fotos quase iguais entre elas e sugere o acerto. Você também pode
  escolher o mesmo momento em cada câmera. Vale para a ordem das fotos, a linha
  do tempo e as sequências; os arquivos das fotos não mudam.
- **Relatório** (menu Evento): por fotógrafo, quantas fotos fez, quantas foram
  usadas, os destaques e os momentos que só ele registrou; de um evento ou de
  todos. Também mostra em quantas fotos você concordou com o app.

### Prévia e conclusão
- **Prévia** (menu Evento): as melhores fotos, de momentos diferentes, para
  entregar primeiro. Troque as que quiser e marque todas como destaque.
- **Concluir** trava o evento e guarda uma versão dele. Para mexer de novo, o app
  pergunta antes, e dá para voltar à versão concluída.

### Conferir exportações
Em **Exportações** (⌘3), escolha a pasta para onde o Lightroom exportou, com todas
as entregas dentro. O app mostra as fotos que saíram mais de uma vez, mesmo com
outro nome ou em outra subpasta:
- **cópias iguais** já vêm marcadas para sair, e fica a primeira exportada;
- **com outra edição ou outro tamanho**, você escolhe qual fica.

As marcadas vão para o Lixo, e ⌘Z traz de volta. Uma sempre fica, RAW e cartão
nunca são tocados, e fotos da mesma rajada não contam como repetidas.

Para atualizar: menu do app → **Verificar Atualizações…**. O app baixa a versão
nova, confere, troca e abre de novo; perfis, eventos e exemplos continuam.

### Aprendizado
- Cada perfil aprende com as suas fotos editadas (RAW + XMP, e o `.acr` do
  Lightroom quando existe). Três métodos: fotos parecidas, modelo treinado no
  Mac e combinado; no automático, usa o que acertou mais.
- **Perfis → Estilo → Precisão → Treinar e Avaliar** mede o acerto com as suas
  próprias fotos (separadas por evento) e calibra a comparação. **Copiar
  Relatório** gera um texto só com números, para compartilhar.
- Nada do que foi aprendido some: o app guarda cópias automáticas, e em
  **Ajustes → Dados** dá para exportar tudo e trazer de volta.

### Durante o culto
- **Importar em partes:** troque o cartão no intervalo e importe; o app sugere
  acrescentar ao mesmo evento e refaz a pré-seleção com o evento inteiro. Dá
  para revisar o que já está pronto enquanto o outro cartão é analisado.
- **Tela de análise** com o que está acontecendo foto a foto e brilho HDR em
  volta da janela (Ajustes → Análise: completa, simples ou desligada; prévia).
- **Velocidade da análise:** automática (máxima na tomada, equilibrada na
  bateria, econômica no Modo de Pouca Energia). O Mac não dorme durante a importação.

## Instalar

Feito para o **macOS 27**; funciona a partir do macOS 26 (Tahoe).

- **Versão final:** baixe o `.zip` terminado em `-sdk27` da última
  [release](../../releases/latest). O `-sdk26` é para quem está no macOS 26.
- **Desenvolvimento:** o mesmo, na pré-release [dev](../../releases/tag/dev)
  (sempre a última versão da branch `develop`).

Descompacte e arraste para Aplicativos. Na primeira vez, o macOS bloqueia
apps baixados fora da App Store: abra **Ajustes do Sistema → Privacidade e
Segurança** e clique em **Abrir Mesmo Assim**.

"PhotoEditor Dev" e "PhotoEditor" podem ficar instalados juntos; cada um tem
os próprios perfis e configurações. Na primeira vez, o PhotoEditor copia do Dev
os perfis, os eventos e o que o app aprendeu.

## Desenvolver

Requisitos: macOS 26 ou mais novo, Xcode 27 (SDK do macOS 27) e [Homebrew](https://brew.sh).

```bash
./scripts/bootstrap.sh          # gera o projeto (XcodeGen) e abre no Xcode
./scripts/bootstrap.sh --test   # também roda os testes do núcleo
```

- `Packages/PhotoEditorCore`: lógica pura e testada (XMP, seleção,
  pré-edição, importação, perfis). Roda em macOS e Linux.
- `App/`: interface SwiftUI e integração com o macOS (Vision, ImageIO,
  cartões, Lightroom).

Modo demonstração (dados de exemplo, sem tocar nos seus dados):

```bash
"PhotoEditor Dev.app/Contents/MacOS/PhotoEditor Dev" --demo --screen session
```

A cada push na `develop`, o CI compila no macOS 26 e no macOS 27 (Xcode 27),
tira capturas de todas as telas e publica nas branches `ci/screenshots` e
`ci/screenshots-27`.

Mais detalhes em [docs/ARQUITETURA.md](docs/ARQUITETURA.md) e
[docs/FLUXO-DE-TRABALHO.md](docs/FLUXO-DE-TRABALHO.md).
