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
| `Packages/PhotoEditorCore` · alvo `PhotoEditorCore` | As contas: seleção, edição, XMP, importação, aprendizado, arquivos. Sem interface. |
| `Packages/PhotoEditorCore` · alvo `PhotoEditorModel` | O app sem janelas: `AppModel` (estado e ações), teclas, textos, avisos, desfazer. Também compila e é testado no Linux. |
| `App/Sources/App` | Ponto de entrada, menus e o que acontece ao abrir. |
| `App/Sources/Services` | O que só o macOS faz: análise das fotos (Vision), Finder, Lightroom, cartões, iCloud, atualização. Entra no `AppModel` por `MacServices` e `MacTools`. |
| `App/Sources/Views` | Telas SwiftUI. Mostram o `AppModel` e chamam as ações dele; não decidem nada. |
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
- **Nunca sobrescrever edições.** O app guarda os ajustes que gravou em cada foto
  e compara com o que está no arquivo. Mudou só a nota: a foto continua
  automática. Mudou qualquer ajuste, conhecido ou não: a foto é do usuário, e o
  app não toca mais nela (a não ser que ele peça, com cópia para o ⌘Z). Como o
  XMP fica, a decisão também fica: refazer a seleção não muda essa foto de lado
  (`editedChangingSides`), e o app e o Lightroom dizem sempre o mesmo.
- **Regravar troca só o que é do app.** O resto do XMP (título, copyright, GPS,
  recursos novos do Lightroom) fica como estava.
- **De uma foto para outra só passa o que está na lista de liberados**
  (`DevelopCatalog`). O que o Lightroom inventar amanhã não passa sozinho.
- **Nada se perde.** Evento em dois arquivos (a análise, grande, e as escolhas,
  pequeno), cópias automáticas dos dados (`DataSafety`) e arquivo estragado
  separado, com aviso, em vez de lido como vazio.
- **O que ficou pela metade termina sozinho.** O evento salvo diz o que o app
  estava fazendo (`PendingWork`) e vai para o disco antes de uma gravação grande.
  Ao abrir de novo, `finishPendingWork` recalcula e grava o que faltava. Os XMP
  que já estavam como o app queria são reconhecidos como dele
  (`SidecarBatch.unrecorded`), e não como edições ou notas do usuário. Os que já
  eram edições do usuário quando a gravação começou (`PendingWork.edited`)
  continuam sendo, mesmo iguais: depois de aprender com uma edição, o app quer
  para a foto exatamente o que o usuário fez.
- **Ler e gravar ao mesmo tempo.** Cada pedido de gravação tem um número
  (`SidecarRequests`): quem lê os XMP em segundo plano sabe quais fotos o app
  mudou enquanto lia, e a última decisão do usuário vale. Se a edição muda no
  meio de uma gravação grande, ela para e o resto é gravado já com a nova.
- **Do Dev para a versão final.** Para o macOS são dois apps, com pastas
  separadas. Na primeira abertura, a versão final copia os dados do Dev
  (`DataHandover`), sem mexer no original.
- **A hora certa, sem mexer nos arquivos.** O acerto do relógio de cada câmera
  (`EventClocks`) fica no evento, e a hora acertada, em cada foto (`takenAt`). A
  ordem das fotos, as sequências e a linha do tempo usam essa hora. O
  `ClockMatcher` só sugere quando vários pares de fotos quase iguais apontam a
  mesma diferença, bem à frente de qualquer outra.
- **Evento concluído não muda.** Toda ação passa por `AppModel.edit`, que
  pergunta antes de abrir de novo um evento concluído. Cada conclusão guarda o
  evento inteiro (`SessionStore.saveVersion`), e voltar a uma versão também se
  desfaz com ⌘Z.
- **Tudo dá para desfazer.** Cada ação guarda no `UndoHistory` como voltar.
  Só o que não volta pede confirmação. Um passo só sai da história depois de
  aplicado: o que o usuário faz enquanto o app desfaz não se perde nem se repete.
- **O que foi ensinado vai com o evento.** As revisões e as correções dizem para
  quem valem (`LearningScope`) e ficam no perfil do evento. Trocar o perfil,
  responder à pergunta ou apagar um perfil leva tudo para o lugar certo
  (`moveLessons`, `follow`, `profilesCameBack`), uma coisa de cada vez: há uma
  fila por evento e outra por perfil (`WorkQueues`). Se o app fecha antes de
  aprender com o que já guardou, ele aprende ao abrir (`readKnowledge`).
- **Em qualquer ordem.** `RandomUseTests` usa o app ao acaso (decidir, ajustar,
  ⌘Z, editar no Lightroom, fechar e cair no meio) e confere as regras que não
  podem falhar. `RandomLearningTests` faz o mesmo com o aprendizado: trocar,
  apagar e trazer de volta perfis, responder, desfazer e fechar no meio. Uma
  semente repete sempre os mesmos passos.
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
  plano da foto (`EditAlternative`) e podem ser trocadas no app; a escolha do
  usuário é lembrada ao reprocessar.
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
- Ícone em `App/Resources/AppIcon.icon` (formato do Icon Composer): fundo, brilho e a camada SVG do diafragma. O do Dev (`AppIconDev.icon`) é o mesmo com a marca "DEV".
  Gerado por script; pode ser aberto e ajustado no Icon Composer (Xcode → Open Developer Tool).
- O painel do evento é uma coluna do app (`SidePanel`), e não o `.inspector` do sistema: no macOS 27, ele e a barra
  lateral disputam espaço sem parar na mesma janela, e o macOS fecha o app. Pelo mesmo motivo, a largura mínima de
  cada tela é fixa (`Columns` e `.column(minWidth:)`), e a barra do evento usa só a medida da janela (`BarRoom`).
  O CI passa a janela por dezenas de tamanhos em cada tela (`--window-test`, `scripts/janelas.sh`), e a do evento e
  a de revisão também numa tela grande e com o mouse, pelo canto. Quando uma janela não para de mudar de tamanho, o
  teste escreve entre quais tamanhos ela ficou. Para insistir só no mouse, execução manual com `only: janela`.
- `--demo` carrega dados de exemplo numa pasta separada; `--screen <tela>` escolhe a tela (lista em
  `DemoData.open`); `--window 1512x945`, o tamanho; `--snapshot arquivo.png` salva a janela e fecha.
  Só existem no canal Dev, e quem usa é o CI (`scripts/capturas.sh`).
- `--import-test <pasta>` usa o app de verdade com um cartão de mentira, com os dados nessa pasta
  (`ImportTest`, `scripts/importacao.sh`). As fotos RAW são desenhadas por `scripts/cartao_de_teste.py`:
  nenhuma foto de ninguém entra no repositório, que é público.
- `--hands <pasta>`: nos dois testes, quem mexe no ponteiro, na roda e no trackpad é outro programa
  (`scripts/maos.swift`), a pedido do app (`TestHands`), porque um app não pode fazer isso sozinho. É assim que os
  gestos da revisão são testados (`ImportTestGestures`): o que decide e, mais importante, o que não pode decidir.
- `--speed-test <arquivo>` com `--demo --photos 3000` usa um evento enorme (rolar, filtrar, decidir, revisar) e
  anota por quanto tempo a janela ficou sem responder em cada coisa (`SpeedTest`, `scripts/velocidade.sh`).
  Serve para comparar uma versão com a outra: as máquinas do CI são virtuais e mais lentas que um Mac de verdade.

## Eventos grandes

Um evento tem 3.000 fotos ou mais, e cada decisão muda uma delas. O que mantém isso leve:

- **Foto em caixas.** A análise, a decisão e o plano de cada foto ficam em caixas que não mudam (`Boxed`):
  copiar ou comparar o evento inteiro só olha os endereços.
- **A linha do tempo é uma conta só** (`EventTimeline`): o dia vira barras, com os
  intervalos longos encolhidos, e só é refeito quando as fotos mudam. Rolar a
  grade mexe só na lente (`GridScroll`), sem redesenhar as barras. O `GridScroll` fala
  direto com a rolagem do AppKit: com o Mac ocupado, a do SwiftUI volta sozinha para
  um lugar pedido antes.
- **Cada tela lê só o que mostra.** A foto escolhida e a ordem da grade ficam no `EventScreen`; a fila da revisão,
  no `ReviewList`. Andar refaz a foto e duas miniaturas, e não a barra de ferramentas nem a grade.
- **As outras janelas esperam.** Com a revisão na frente, a janela principal lê `AppModel.shown`, que só acompanha
  as mudanças quando você faz uma pausa.
- **O brilho é desenhado fora da thread da janela** (`GlowSurface`): esperar a placa de vídeo não segura nada.
- `--speed-test` mede tudo isso no CI. Para ver onde o tempo vai, execução manual com `only: velocidade`.

## Onde ficam os dados

- Perfis, presets e exemplos: `~/Library/Application Support/<id do app>/Profiles`
- Eventos: `~/Library/Application Support/<id do app>/Sessions`
- Cópias automáticas: `~/Library/Application Support/<id do app>/Backups`
- Registro do app (sem fotos nem nomes): `~/Library/Application Support/<id do app>/Logs`. Anota também quando a
  janela para de atender por meio segundo ou mais, e em que tela (`WindowWatch`)
- Miniaturas: `~/Library/Caches/<id do app>/Thumbnails`

`<id do app>` é `io.github.igabrielbrito.photoeditor` (produção) ou `…photoeditor.dev`.
