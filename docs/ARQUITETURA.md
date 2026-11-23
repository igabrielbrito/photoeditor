# Arquitetura

```
Cartão (DCIM) ──► ImportScanner ──► ImportPlanner ──► FileCopier (cópia verificada)
                                                        │
                                                        ▼
                              PhotoAnalyzer (Vision, ImageIO, Core Image)
                                                        │  PhotoAnalysis
                                                        ▼
                     CullingEngine ──► CullDecision     EditPlanner ──► EditPlan
                                   └──────────┬─────────┘
                                              ▼
                              SidecarComposer ──► SidecarWriter ──► IMG_0001.xmp
```

## Pastas

| Caminho | O que é |
|---|---|
| `Packages/PhotoEditorCore` | Núcleo sem interface. Tudo que pode ser testado sem Mac fica aqui. |
| `App/Sources/App` | Ponto de entrada, estado central (`AppModel`) e preferências. |
| `App/Sources/Services` | Análise das fotos, pipeline de importação, aprendizado, integração com o sistema. |
| `App/Sources/Views` | Telas SwiftUI. |
| `App/Config` | `.xcconfig` de cada canal (versão, identificador, nome). |
| `project.yml` | Definição do projeto Xcode (XcodeGen). |

## Decisões

- **O Lightroom continua revelando o RAW.** O app só escreve XMP: as cores são
  exatamente as do Lightroom, com os seus presets.
- **Nada sai do Mac.** Toda a análise usa frameworks da Apple que rodam
  localmente (Vision, Core Image, ImageIO).
- **Prévia embutida no RAW** para analisar: rápido, sem revelar cada arquivo.
- **Regras relativas ao evento.** "Desfocada" é comparada com as outras fotos
  do mesmo evento, não com um número fixo.
- **Nunca sobrescrever edições.** O app guarda o hash de cada XMP que grava; se
  o arquivo mudou (o Lightroom gravou edições), ele não toca mais naquela foto.
- **Aprendizado por semelhança (vizinhos mais próximos).** Funciona com poucas
  centenas de exemplos, não precisa de treino demorado e melhora a cada evento.
  O preset de cada exemplo é reconhecido pela "assinatura" (curvas, HSL,
  color grading, perfil), já que o XMP não guarda o nome do preset.
- **Perfis versionáveis.** Todos os tipos salvos decodificam com valores padrão,
  então versões novas do app abrem perfis antigos.

## Onde ficam os dados

- Perfis, presets e exemplos: `~/Library/Application Support/<id do app>/Profiles`
- Sessões (eventos): `~/Library/Application Support/<id do app>/Sessions`
- Miniaturas: `~/Library/Caches/<id do app>/Thumbnails`

`<id do app>` é `io.github.igabrielbrito.photoeditor` (produção) ou `…photoeditor.dev`.
