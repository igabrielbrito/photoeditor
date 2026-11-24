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
- **Exposição pelo assunto.** A luz que precisa ficar certa é a do rosto e
  das pessoas (segmentação do Vision), não a média da foto. Proteções de
  realces e pretos ficam no núcleo (`ExposureGuard`), testadas no Linux.
- **Regras explicáveis + aprendizado.** Cena (bastidores, palco), cor e
  expressão são regras simples sobre o que o Vision reconhece; o histórico do
  usuário (exemplos parecidos) tem prioridade sobre as regras.
- **Sugerir em vez de decidir quando há dúvida.** Versões alternativas ficam no
  plano da foto (`EditAlternative`), viram palavra-chave no XMP e podem ser
  trocadas no app; a escolha do usuário é lembrada ao reprocessar.
- **Correção sobre as fotos parecidas (stacking).** As fotos parecidas dão a
  base; um corretor treinado nas diferenças entre essa previsão (sem olhar a
  resposta) e o que o usuário fez aprende o efeito de câmera, lente, abertura e
  luz. Para cada ajuste, a validação cruzada escolhe entre não corrigir, um
  modelo linear e árvores (gradient boosting em Swift puro), e só fica o que
  diminui o erro nas fotos dele.
- **Foco comparado na mesma escala.** O foco de todas as fotos é medido numa
  imagem de detalhe de ~3000 px, com uma medida que não depende do contraste;
  a resolução máxima só compara fotos da mesma rajada entre si.
- **Perfis versionáveis.** Todos os tipos salvos decodificam com valores padrão,
  então versões novas do app abrem perfis antigos.

## Design

- Compilado com o SDK do macOS 27; funciona a partir do macOS 26. Liquid Glass na navegação e nos controles; o conteúdo fica sem vidro.
- Ícone em `App/Resources/AppIcon.icon` (formato do Icon Composer): fundo + camada SVG do diafragma.
  Gerado por script; pode ser aberto e ajustado no Icon Composer (Xcode → Open Developer Tool).
- `--demo` carrega dados de exemplo numa pasta separada; `--screen home|session|progress|import|profiles|preview`
  escolhe a tela; `--snapshot arquivo.png` salva a janela e fecha (usado pelo CI).

## Onde ficam os dados

- Perfis, presets e exemplos: `~/Library/Application Support/<id do app>/Profiles`
- Sessões (eventos): `~/Library/Application Support/<id do app>/Sessions`
- Miniaturas: `~/Library/Caches/<id do app>/Thumbnails`

`<id do app>` é `io.github.igabrielbrito.photoeditor` (produção) ou `…photoeditor.dev`.
