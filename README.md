# PhotoEditor

App para Mac que prepara as fotos de um evento para o Lightroom: conecta o
cartão, ele copia, pré-seleciona e pré-edita. Você abre o Lightroom com tudo
pronto e só dá o toque final.

Tudo roda **no próprio Mac, sem internet** (funciona no meio de um retiro).

## Como funciona

1. **Conecte o cartão.** O app aparece com o número de fotos e avisa se o
   cartão ainda tem fotos de um evento já importado.
2. **Assistente em 3 passos:** nome do evento (sugerido pela data: "Culto
   Domingo Noite"), perfil e o que fazer, resumo. Ele lembra as últimas escolhas.
   Em "Neste evento" dá para escolher a intensidade da edição (Natural,
   Equilibrada, Do perfil) e o foco (desligado = análise bem mais rápida), sem
   mudar o perfil.
3. **Cópia verificada** para `<pasta>/<AAAA-MM-DD> <Evento>/` (padrão: Imagens ›
   PhotoEditor, fora do iCloud). O cartão nunca é alterado. Numa pasta no
   iCloud, "Manter as fotos neste Mac" evita que o Lightroom fique esperando
   download.
4. **Análise local** de cada foto: nitidez do rosto e do fundo, luz do assunto
   e do fundo, rostos (olhos, sorriso, boca, posição da cabeça), pessoas e mãos
   levantadas, o que aparece na cena (câmera, tripé, computador, mesa de som,
   palco), cores, cenas repetidas em sequência e nota estética.
5. **Pré-seleção:** marca como rejeitadas as desfocadas, com foco no fundo,
   caretas, estouradas e repetidas; em sequências fica a de melhor expressão e
   foco (cada regra pode rejeitar, só marcar ou ser ignorada).
6. **Pré-edição:** aplica o preset do perfil e uniformiza a exposição medindo o
   rosto e as pessoas (sem lavar os pretos num palco escuro); bastidores em P&B;
   com fotos de exemplo, escolhe preset, P&B e ajustes com base no que você fez
   em fotos parecidas. Quando vale testar outra versão, a foto ganha a
   palavra-chave "PhotoEditor: testar …" e dá para trocar no app.
7. **XMP ao lado de cada RAW** com preset, ajustes, estrelas e palavras-chave
   (rejeitada com a marca de rejeitada do Lightroom, mantida = 2 estrelas,
   destaque = 3: no Lightroom, filtre por 2 estrelas ou mais). No Lightroom, abra a pasta na aba **Local**. O app
   nunca gira as fotos nem mexe na perspectiva.

**Lightroom e o app juntos:** a nota que você muda no Lightroom volta para o
app (marcar como rejeitada no Lightroom = rejeitada aqui). O app só para de mexer numa foto quando você muda
os ajustes dela no Lightroom. O Lightroom só lê o que mudou no app quando é
aberto de novo: o app avisa e tem **Reabrir o Lightroom**.

Depois de editar no Lightroom, use **Aprender com as Correções** na tela do
evento (o app avisa quantas fotos você editou): ele aprende o que você mudou,
inclusive o que muda de câmera para câmera e de lente para lente.

Na foto grande, a **revisão rápida** passa sozinha para a próxima a cada escolha:
↑ mantém, ↓ rejeita, → deixa como está, ← volta, Z desfaz. Nos filtros
Rejeitadas/Mantidas, **Revisar Uma a Uma** abre a fila. O app aprende com essas
escolhas (o limite de foco de cada câmera se ajusta).

Na revisão, **Ajustar Seleção** muda o nível de foco (como no Lightroom), onde
ele precisa estar (olho, rosto, foto) e o rigor das outras regras, com o
resultado na hora. **Ajustar Edição** troca o perfil, o estilo, a intensidade
e o recorte do evento depois da análise.

Para atualizar: menu do app → **Verificar Atualizações…**. O app baixa a versão
nova, troca e abre de novo; perfis, eventos e exemplos continuam.

### Aprendizado
- Cada perfil aprende com as suas fotos editadas (RAW + XMP, e o `.acr` do
  Lightroom quando existe). Três métodos: fotos parecidas, modelo treinado no
  Mac e combinado; no automático, usa o que acertou mais.
- **Perfis → Precisão → Treinar e Avaliar** mede o acerto com as suas próprias
  fotos (separadas por evento) e calibra a comparação. **Copiar Relatório**
  gera um texto só com números, para compartilhar.

### Durante o culto
- **Importar em partes:** troque o cartão no intervalo e importe; no fim,
  escolha "Adicionar a …" (o app sugere sozinho) e a pré-seleção é refeita com
  o evento inteiro.
- **Tela de análise** com o que está acontecendo foto a foto e brilho HDR em
  volta da janela (Ajustes → Análise: completa, simples ou desligada; prévia).
- **Velocidade da análise:** automática (máxima na tomada, equilibrada na
  bateria, econômica no Modo de Pouca Energia). O Mac não dorme durante a importação.

## Instalar

Feito para o **macOS 27**; funciona a partir do macOS 26 (Tahoe).


- **Desenvolvimento:** baixe o `.zip` terminado em `-sdk27` da pré-release
  [dev](../../releases/tag/dev) (sempre a última versão da branch `develop`).
  O `-sdk26` é a alternativa se o build do macOS 27 ainda estiver na fila.
- **Produção:** baixe a última [release](../../releases/latest).

Descompacte e arraste para Aplicativos. Na primeira vez, o macOS bloqueia
apps baixados fora da App Store: abra **Ajustes do Sistema → Privacidade e
Segurança** e clique em **Abrir Mesmo Assim**.

"PhotoEditor Dev" e "PhotoEditor" podem ficar instalados juntos; cada um tem
os próprios perfis e configurações.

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

Mais detalhes em [docs/ARQUITETURA.md](docs/ARQUITETURA.md),
[docs/FLUXO-DE-TRABALHO.md](docs/FLUXO-DE-TRABALHO.md) e
[docs/TESTE-LIGHTROOM.md](docs/TESTE-LIGHTROOM.md).
