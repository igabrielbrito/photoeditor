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

## O que o CI faz

1. No Linux, em uns dois minutos, confere se as telas do app compilam
   (`scripts/confere_tipos.sh`) e se o `CHANGELOG.md` conta as novidades da
   versão (`scripts/novidades.sh <versão>`): os blocos `### Título (versão)` de
   "Não lançado", ou a seção `## [versão]`. Elas vão para a página da release, e
   o app mostra ao oferecer a atualização. Se algo faltar, nenhum Mac é usado.
2. Roda os testes, e outra vez com o ThreadSanitizer, que acusa duas partes do
   app mexendo no mesmo dado ao mesmo tempo. Se algum falhar, nada é publicado.
3. Ao mesmo tempo, compila com os dois SDKs e testa o app no macOS (`mac.yml`):
   - mexe na janela em todas as telas (`scripts/janelas.sh`);
   - importa um cartão de mentira de verdade, do cartão ao XMP, revisa com as
     teclas, o mouse e o trackpad, e continua depois de o app cair no meio
     (`scripts/importacao.sh`);
   - usa um evento de 3.000 fotos e anota quanto o app demora a responder
     (`scripts/velocidade.sh`);
   - tira as capturas (`scripts/capturas.sh`);
   - atualiza a versão publicada para este build, pelo próprio app, com um
     evento de 3.000 fotos no formato da 0.10.2 (`scripts/dados_antigos.py`),
     e confere se tudo chegou inteiro. Depois, este build recebe os mesmos dados
     direto e se atualiza por ele mesmo assim que abre (`scripts/atualizacao.sh`).

   Se algum desses testes falhar, nada é publicado.
4. Publica (`publica.yml`). O macOS 26 e o 27 não esperam um pelo outro.

**Quando o GitHub não tem um Mac livre**, o trabalho nem começa, e o GitHub
desiste depois de 15 minutos. O CI reconhece esse caso (`scripts/faltou_maquina.sh`)
e pede outro sozinho: no macOS 26, um Mac com Intel, que tem uma fila separada; no
27, até mais duas vezes. Um erro de verdade não se repete.

## Antes de enviar

Um push completo usa dois Macs por meia hora. Os mesmos erros aparecem aqui antes,
no Linux ou no Mac:

```bash
bash scripts/confere_tipos.sh                         # as telas compilam? (segundos)
swift test --package-path Packages/PhotoEditorCore    # os testes
bash scripts/novidades.sh 1.0.0                       # as novidades da versão
actionlint                                            # os arquivos do CI, se mudaram
```

A conferência das telas usa declarações escritas à mão (`scripts/tipos`) no lugar
do SwiftUI e do AppKit. Se ela não conhecer algo que a Apple tem, acrescente ali.
Junte o que falta e mande um push por versão, em vez de um por acerto.

Para só conferir se compila e se passa nos três primeiros testes: em Actions ›
Build macOS › Run workflow, marque "Só compilar". Com "só medir a velocidade",
ele mostra também em que funções o tempo foi gasto (`scripts/amostra.py`).

## Lançar uma versão

1. Na `develop`, atualize `MARKETING_VERSION` e o `CHANGELOG.md`.
2. Abra um PR `develop → main`. O CI compila a versão de produção e a abre como
   quem já usa o Dev: os perfis e os eventos precisam vir junto, sem mudar nada
   no Dev (`scripts/versao_final.sh`).
3. Faça o merge e crie a tag na `main`: `git tag v0.2.0 && git push origin v0.2.0`.
4. O CI repete o teste e publica a release com um `.zip` para cada SDK.

## Canais

| | Dev | Produção |
|---|---|---|
| Nome | PhotoEditor Dev | PhotoEditor |
| Identificador | `io.github.igabrielbrito.photoeditor.dev` | `io.github.igabrielbrito.photoeditor` |
| Dados | separados | separados (na primeira vez, copia os do Dev) |

## Para vender no futuro

- Conta Apple Developer (US$ 99/ano) para assinar e **notarizar** o app: ele
  abre sem o aviso de segurança. O CI já usa Hardened Runtime; falta só
  adicionar o certificado e o passo `notarytool`.
- Trocar o identificador (`io.github.igabrielbrito…`) por um domínio próprio
  antes do primeiro lançamento público, porque ele não deve mudar depois.
- Atualizações: o app já se atualiza pelo GitHub Releases (`Updater`) e confere
  o arquivo com o código que o GitHub publica. Para muitos usuários, avaliar o
  [Sparkle](https://sparkle-project.org) (assinatura das versões, canais).
