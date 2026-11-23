# PhotoEditor: instruções para o Claude

Projeto pessoal do Gabriel (não é da JNI: nada de marca, nomes ou cores da JNI no código).
App macOS (SwiftUI) que importa fotos do cartão, pré-seleciona e pré-edita gravando XMP para o Lightroom.

## Regras
- Interface e textos em português do Brasil, tom direto e simples. Padrão visual: Apple HIG
  (componentes nativos, SF Symbols, cor de destaque do sistema, formulários agrupados). Sem aparência de "IA".
- Tudo roda localmente, sem internet. Nada de upload de fotos.
- Nunca alterar ou apagar arquivos do cartão. Nunca sobrescrever XMP editado pelo Lightroom (ver `SidecarWriter`).
- Lógica testável vai em `Packages/PhotoEditorCore` (sem AppKit/SwiftUI/Vision; precisa compilar no Linux)
  com testes em `Tests/`. Integração com o macOS e telas ficam em `App/`.
- Tipos salvos em disco (`Profile` e afins) decodificam com valores padrão (`decodeIfPresent`) para manter compatibilidade.

## Branches e versões
- `develop` recebe o trabalho; `main` é produção; releases por tag `vX.Y.Z` (ver `docs/FLUXO-DE-TRABALHO.md`).
- Ao mudar algo visível, atualizar `CHANGELOG.md` (seção "Não lançado").
- Commits em português, no imperativo, curtos.

## Build e testes
- Núcleo: `swift test --package-path Packages/PhotoEditorCore` (CI Linux: `.github/workflows/ci.yml`).
- App: `xcodegen generate` + Xcode, ou CI macOS (`.github/workflows/build.yml`).
