# Fluxo de trabalho (branches, versões e lançamentos)

## Branches

| Branch | Papel | Build |
|---|---|---|
| `main` | Produção. Só recebe código testado, vindo da `develop`. | Release ao criar tag `vX.Y.Z` |
| `develop` | Desenvolvimento. Onde as mudanças entram primeiro. | "PhotoEditor Dev" a cada push (pré-release `dev`) |
| `feature/<nome>` | Mudanças maiores, opcionais. Abrem PR para `develop`. | Só testes |

Enquanto o app é só para uso próprio, dá para commitar direto na `develop`.

## Versões

[SemVer](https://semver.org/lang/pt-BR/) em `App/Config/Base.xcconfig` (`MARKETING_VERSION`):

- `PATCH` (0.1.**1**): correções.
- `MINOR` (0.**2**.0): funcionalidades novas compatíveis.
- `MAJOR` (**1**.0.0): mudanças grandes (e o primeiro lançamento público).

O número de build é o número da execução do CI.

## Lançar uma versão

1. Na `develop`, atualize `MARKETING_VERSION` e o `CHANGELOG.md`.
2. Abra um PR `develop → main` (o CI compila a versão de produção para conferir).
3. Faça o merge e crie a tag na `main`: `git tag v0.2.0 && git push origin v0.2.0`.
4. O CI publica a release com o `.zip` do app.

## Canais

| | Dev | Produção |
|---|---|---|
| Nome | PhotoEditor Dev | PhotoEditor |
| Identificador | `io.github.igabrielbrito.photoeditor.dev` | `io.github.igabrielbrito.photoeditor` |
| Dados | separados | separados |

## Para vender no futuro

- Conta Apple Developer (US$ 99/ano) para assinar e **notarizar** o app: ele
  abre sem o aviso de segurança. O CI já usa Hardened Runtime; falta só
  adicionar o certificado e o passo `notarytool`.
- Trocar o identificador (`io.github.igabrielbrito…`) por um domínio próprio
  antes do primeiro lançamento público, porque ele não deve mudar depois.
- Atualizações: o app já se atualiza pelo GitHub Releases (`Updater`), mas
  com o repositório público e o app notarizado o token deixa de ser
  necessário; para muitos usuários, avaliar o [Sparkle](https://sparkle-project.org)
  (assinatura das versões, notas, canais).
