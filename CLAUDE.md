# PhotoEditor: instruções para o Claude

Projeto pessoal do Gabriel (não é da JNI: nada de marca, nomes ou cores da JNI no código).
App macOS (SwiftUI) que importa fotos do cartão, pré-seleciona e pré-edita gravando XMP para o Lightroom.

## Regras
- Textos em português do Brasil no código, tom direto e simples; o inglês fica em
  `App/Resources/en.lproj/Localizable.strings` (a chave é o texto em português). O SwiftUI traduz sozinho
  `Text("…")` e `Button("…")`; o que vai para uma `String` passa por `tr("…")`. Escreva frases inteiras,
  nunca pedaços somados. Não passam por `tr`: registro, diagnóstico, testes e nomes gravados em arquivo.
- Padrão visual: Apple HIG (componentes nativos, SF Symbols, cor de destaque do sistema, formulários
  agrupados). Sem aparência de "IA".
- Tudo roda localmente, sem internet. Nada de upload de fotos.
- Nunca alterar ou apagar arquivos do cartão. Nunca sobrescrever XMP editado pelo Lightroom (ver `SidecarWriter`).
- Lógica testável vai em `Packages/PhotoEditorCore` (sem AppKit/SwiftUI/Vision; precisa compilar no Linux)
  com testes em `Tests/`: o alvo `PhotoEditorCore` tem as contas; `PhotoEditorModel` tem o app sem janelas
  (`AppModel`, teclas, textos, avisos, desfazer). Integração com o macOS e telas ficam em `App/`.
- Textos com números, datas e nomes de regras saem de `Format`, `SelectionRule` e `PhotoCommand` (um nome para cada coisa).
- Tipos salvos em disco (`Profile` e afins) decodificam com valores padrão (`decodeIfPresent`) para manter compatibilidade.
- Evento concluído é travado: uma ação nova que mude o evento precisa passar por `model.edit(id) { … }`.

## Design (macOS 27, Liquid Glass)
- Compilar com Xcode 27 (SDK do macOS 27; CI usa a imagem `xcode-27`). Alvo mínimo macOS 26: APIs de Liquid Glass
  direto, sem `#available`; APIs só do 27 precisam de `#available(macOS 27, *)`.
- Elementos com cor própria devem respeitar `appearsActive` (ficar cinza com a janela inativa).
- Vidro (`glassEffect`, `.buttonStyle(.glass/.glassProminent)`) só na camada de navegação e controles
  (barra lateral, barra de ferramentas, controles flutuantes). Conteúdo (grade de fotos, formulários) sem vidro.
- Sem fundos próprios em barra lateral/ferramentas; agrupar itens com `ToolbarSpacer`; uma ação em destaque por tela.
- Estilos de texto do sistema (`.title2`, `.headline`, `.subheadline`...), SF Symbols, cor de destaque do sistema.
- O brilho em volta da janela é a identidade do app: não mudar nem reduzir.
- Conferir mudanças visuais pelas capturas do CI (branches `ci/screenshots` e `ci/screenshots-27`,
  geradas com `--demo --screen <tela>`; as com `-en` no nome são em inglês).

## Branches e versões
- `develop` recebe o trabalho; `main` é produção; releases por tag `vX.Y.Z` (ver `docs/FLUXO-DE-TRABALHO.md`).
- Ao mudar algo visível, atualizar `CHANGELOG.md` (seção "Não lançado"), em blocos `### Título (versão)`:
  o CI tira dali as novidades que o app mostra e não publica uma versão sem elas.
- Commits em português, no imperativo, curtos.
- Sempre que um build novo for publicado (pré-release `dev` ou release), mandar ao Gabriel os links
  diretos de download dos arquivos `-sdk27` e `-sdk26` daquele build (conferir na release que o build
  é o novo; se o `-sdk27` ainda não saiu, mandar o `-sdk26` e avisar).

## Build e testes
Um Mac do GitHub custa 20 minutos ou mais, fora a fila. Antes de cada push, no Linux:
1. `swift test --package-path Packages/PhotoEditorCore`: o núcleo e o app sem janelas.
2. `bash scripts/confere_tipos.sh`: as telas compilam, nos dois canais. API nova da Apple: acrescentar em
   `scripts/tipos/` com a assinatura da documentação (só o Mac confirma que ela existe).
3. `bash scripts/textos.sh`: todos os textos nos dois idiomas.
4. Mexeu em `.github/workflows/` ou em `scripts/`: `actionlint` e ensaiar o script com dados de mentira.

- Um push por versão pronta, e não um por mudança: cada push cancela a rodada que estiver no meio.
- Falhou no Mac? Ler o registro inteiro, corrigir tudo o que ele mostra e só então mandar de novo.
  "The job was not acquired by Runner" não é erro do código: o CI pede outra máquina sozinho.
- App: `xcodegen generate` + Xcode, ou CI macOS (`.github/workflows/build.yml`). Só para ver se compila:
  execução manual com "Só compilar" (`quick`).
