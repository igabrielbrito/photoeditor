# Histórico de versões

Formato baseado em [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/);
versões seguem [SemVer](https://semver.org/lang/pt-BR/).

## [Não lançado]

### Escolher primeiro, editar depois (1.2.0)
- **Um jeito novo de importar.** Na primeira tela da importação, escolha entre *Editar todas*, como sempre foi, e *Escolher primeiro*. No modo novo, o app copia, analisa e mostra a prévia sem editar nada. Você confere, clica em Editar, e ele edita só as escolhidas.
- **A prévia vem separada por partes:** abertura, preletores, músicos, adoração, pessoas, voluntários, altar, abertas e fechadas. *Adicionar Mais…* mostra todas as fotos daquela parte, e um clique põe ou tira.
- **Sentiu falta de alguma depois?** Em *Editar Seleção*, acrescente e clique em Editar: ele só edita as que faltam. O que já estava pronto, e o que você mexeu no Lightroom, não muda.
- **Nenhum arquivo muda de lugar.** As que ficam de fora continuam na pasta do evento, sem ajustes gravados.

### Tipo de evento (1.2.0)
- **Culto, culto especial ou conferência, casamento ou outro.** O tipo diz o que não pode faltar e o tamanho da prévia, e não depende do perfil. O app sugere pelo nome, e dá para mudar no evento.
- **Todo mundo que falou com o microfone tem foto,** mesmo que só haja foto ruim. De quem mais falou, ele separa várias: sorrindo, de outros ângulos e de perto.
- **No casamento, cada pessoa que o app reconhece tem pelo menos uma foto,** mesmo tremida. Entradas e pais aparecem numa lista para você conferir, porque ele não sabe quem é quem.

### Recado para o fotógrafo (1.2.0)
- **Importe no meio do culto e veja o que ainda falta:** foto aberta, voluntários, o preletor em foco ou de outro ângulo. Também diz se a velocidade está baixa, se o ISO dá para baixar ou se a exposição está errada, e em qual câmera. Um clique copia o texto para mandar.

### Perfil a partir do evento (1.2.0)
- **Crie um perfil com o que você editou num evento só.** Ele começa com tudo o que o perfil atual sabe, mais as suas edições daquele evento. As fotos novas do evento já usam o perfil novo, e o antigo continua como estava.

### Segurança das fotos (1.2.0)
- **Se o app fechar no meio da cópia, ele avisa que ficou cartão para trás** e pede para não formatar. Importar de novo completa o que falta, sem repetir.
- **Evento novo não cai mais dentro da pasta de outro.** O app avisa e oferece criar ao lado.
- **Nas exportações, a versão em preto e branco não conta como repetida** da colorida.

### Conferir exportações (1.1.0)
- **Ache as fotos que você exportou mais de uma vez.** Em Exportações, na barra lateral, escolha qualquer pasta do Lightroom. O app olha todas as entregas dentro dela e mostra as repetidas lado a lado, mesmo com outro nome ou em outra subpasta.
- **As cópias iguais já vêm marcadas:** fica a que foi exportada primeiro. Um clique manda as outras para o Lixo, e ⌘Z traz de volta.
- **Nas que têm alguma diferença, você escolhe:** a mesma foto com duas edições (o app sugere a mais nova) ou em dois tamanhos (sugere a maior).
- **Fotos da mesma rajada não são repetidas.** O app confere a hora, a câmera, o arquivo de origem e a própria imagem, e não só o nome.
- Ao voltar do Lightroom, ele confere de novo sozinho e só lê o que é novo.

## [1.0.0] - 2026-12-31

### A primeira versão final
- **O PhotoEditor saiu dos testes.** Do cartão ao Lightroom: ele copia, escolhe, edita, e você revisa e ajusta.
- **Tudo o que estava no Dev vem junto** na primeira vez que o app abre: perfis, presets, eventos e o que ele aprendeu. O Dev continua como estava, e os dois podem ficar instalados.
- **Ele avisa quando sair uma versão nova** e se atualiza com um clique, como o Dev.

### Revisão
- **O brilho agora aparece nos quatro lados.** A luz verde ou vermelha começa logo abaixo da barra e contorna a foto e as miniaturas, com os cantos arredondados. Antes, a parte de cima ficava escondida atrás da barra.

### Lightroom
- **Conferido com um arquivo de verdade:** mudar só as estrelas no Lightroom não conta como edição sua, e o app continua atualizando a foto. Uma rejeitada que ganha estrelas lá volta como mantida aqui.

## Versões de teste (canal Dev)

### Linha do tempo (0.12.0)
- **O dia do evento numa linha, em cima das fotos.** Passe o mouse e veja a foto e a hora de cada momento. Role ou arraste em cima dela, e a grade inteira acompanha. A lente mostra a parte que está na tela.
- **Uma linha para cada fotógrafo**, quando houver mais de um: clique na seta ao lado.
- **As fotos agora seguem a hora em que foram feitas**, na grade e na revisão. Antes, seguiam a ordem em que cada cartão foi importado.
- **A grade não sai mais do lugar** quando você abre o painel, aumenta as miniaturas ou muda o tamanho da janela: a foto escolhida continua onde estava.
- **A grade para na hora em que você solta o mouse**, mesmo com o Mac ocupado.
- Para esconder: Visualizar › Linha do Tempo (⌥⌘T).

### Vários fotógrafos (0.12.0)
- **Relógios das câmeras acertados.** Se as horas não combinam, o app procura fotos quase iguais entre as câmeras e sugere o acerto. Ou escolha você: o mesmo beijo, o mesmo abraço, uma foto de cada câmera. Fica em Evento › Acertar Relógios. Os arquivos das fotos não mudam.
- **Relatório por fotógrafo**: quantas fotos cada um fez, quantas você usou, os destaques e os momentos que só ele registrou. Dá para ver um evento ou somar todos, em Evento › Relatório. Ele também mostra em quantas fotos você concordou com o app.
- **O nome de quem fotografou com cada câmera** fica guardado para os próximos eventos.
- Numa tela pequena, as janelas novas (relógios, relatório e prévia) mostram o título inteiro.

### Prévia (0.12.0)
- **As melhores fotos para entregar primeiro, de momentos diferentes.** Escolha quantas quer em Evento › Prévia, troque uma por outra do mesmo momento e marque todas como destaque de uma vez.
- Um destaque marcado por você continua mantido, mesmo que você mude a seleção depois.

### Concluir o evento (0.12.0)
- **Evento concluído fica travado.** Dá para mostrar o app a alguém sem medo: qualquer mudança pergunta antes se você quer voltar a editar.
- **A versão concluída fica guardada.** Mexeu e se arrependeu? Volte a ela, com as escolhas e a edição de antes. Se concluir de novo, as duas versões ficam guardadas.

### Revisão (0.12.0)
- **O gesto ficou no meio-termo.** Encostar o dedo no trackpad não decide mais nada: a foto só vai para um lado com um movimento de verdade, e ela acompanha o dedo até lá.
- **Cinco níveis de sensibilidade** em Ajustes › Revisão, de Firme a Leve, com uma foto para experimentar ali mesmo.
- **O app conta com a velocidade do cursor do seu Mac.** Com o cursor rápido nos Ajustes do Sistema, o gesto pede um caminho maior na tela.

### Idioma (0.12.0)
- **O app também fala inglês.** Ele abre no idioma do Mac. Para ficar em português com o Mac em inglês, escolha em Ajustes › Geral › Idioma (Settings › General › Language) e clique em Reabrir Agora.
- O nome sugerido para um evento segue o idioma dos eventos que você já tem.

### Lightroom (0.11.0)
- **Mantida = 1 estrela, destaque = 2 estrelas.** Rejeitada fica sem estrela, com a marca de rejeitada do Lightroom. Vale para os eventos novos; os que você já tem continuam com as estrelas de antes.
- **O app reconhece direito o que você editou no Lightroom.** Mudar só a nota não conta como edição: a foto continua sendo atualizada. Mudar qualquer ajuste, até um que o app não conhece, conta: a foto é sua e ele não mexe.
- **Uma foto que você editou lá não muda de lado sozinha.** Se você mexer na seleção, ela continua mantida (ou rejeitada) no app, igual ao que está no Lightroom. Para mudar, é só decidir a foto.
- **De uma foto para outra só passa o que está liberado**, como luz, cor, curva, nitidez e vinheta. Um recurso novo do Lightroom não passa mais sozinho (foi assim que surgiram a dupla exposição e a lente errada).
- **Regravar não apaga mais nada do arquivo.** Título, copyright, cidade, GPS e giro ficam como estão.
- **Vale a sua última decisão.** Decidir uma foto no app enquanto ele lia as notas do Lightroom podia voltar atrás sozinho.
- **"Abrir no Lightroom" não troca mais o que você tinha copiado.** O caminho da pasta agora está em "Copiar Caminho da Pasta", no menu do evento.
- **As palavras-chave do app não vão mais nas fotos.** Os motivos aparecem só no app. Quem filtra por elas no Lightroom liga de volta em Perfil › Lightroom.

### Cartão e importação (0.11.0)
- **Importar numa tela só**, com o nome, o perfil e a pasta já sugeridos. O resto fica em "Opções deste evento".
- **O cartão sai logo depois da cópia conferida**, sem esperar a análise (com "Ejetar o cartão depois de copiar" ligado).
- **O app nunca grava no cartão**, nem quando você escolhe uma pasta dele. Depois de importar, o cartão mostra só as fotos que faltam, mesmo que o fuso do Mac tenha mudado.
- **Um arquivo com defeito não para mais a importação.** O app copia o resto e avisa na hora o que ficou de fora, com o cartão ainda na mão. Se não couber no Mac, ele avisa antes de começar.
- **Dois eventos com o mesmo nome e a mesma data não se misturam mais**: o app pergunta se é para juntar ou criar outra pasta. Duas fotos com o mesmo número ganham nomes diferentes.
- **"Cancelar" virou "Pausar".** A análise é salva a cada 50 fotos e continua de onde parou, mesmo se o app fechar no meio.
- **Dá para revisar um cartão enquanto o outro é analisado.** O botão "Revisar" continua na barra, e as fotos novas entram na fila quando ficam prontas.

### Seleção (0.11.0)
- **Nenhum momento fica sem foto.** Se todas as fotos de um momento têm problema, a melhor fica, marcada como "Única do momento", com o problema à vista. Há um filtro só para elas, e dá para desligar em Seleção.
- **Rajadas certas com mais de um fotógrafo.** Cada câmera é vista à parte: antes, duas câmeras ao mesmo tempo escondiam as fotos repetidas. Uma cena longa não vira mais uma sequência só, e fechar o app não muda mais as rajadas.
- **Em foto de grupo, um olho fechado não pesa contra a foto inteira.** E foto com o rosto em foco e o fundo liso não conta mais como desfocada.
- **Na dúvida, manter.** Ao aprender com as suas revisões, perder uma foto boa agora pesa mais do que deixar passar uma ruim.
- **Destaque só com luz boa.** Uma foto quase preta ou com o assunto estourado pode ficar, mas não entra mais entre as melhores do evento.
- O app avisa quando as horas das câmeras não combinam.

### Edição (0.11.0)
- **A exposição não depende mais do tom de pele.** Ao levar a sua edição para outra foto da mesma cena, o app parte da câmera (ISO, velocidade e abertura) e do fundo. O rosto só faz um ajuste fino, de até 0,3 EV.
- **Mesma câmera e mesma cena, a mesma temperatura**, exata, em Kelvin. Se você já editou uma foto da cena, vale a sua.
- **P&B pelo que o preset faz**, e não pelo nome da pasta. A intensidade "Natural" não mexe mais num P&B, e "bastidores" pede provas diferentes: uma câmera e um tripé, por exemplo.
- **Presets reconhecidos direito.** Um ajuste em zero não conta mais como prova e, num empate, a escolha é sempre a mesma.
- **A precisão agora é a do resultado que chega ao Lightroom**, medida em eventos que o app não viu no treino. Os perfis são medidos de novo sozinhos, em segundo plano.
- **O aprendizado fica protegido se a Apple mudar** a conta que diz se duas fotos se parecem.

### Cada evento com as escolhas dele (0.11.0)
- **O que você ensina num evento fica nele** até você dizer que vale para o perfil: o que você manteve e rejeitou, o que editou no Lightroom e os ajustes que mudou. Vale para os eventos novos; os de antes já ensinam o perfil.
- **Trocou o perfil do evento? O que você ensinou nele vai junto**, mesmo que você troque de novo, desfaça ou apague um perfil no meio.
- **Três dias depois da última mexida, o app pergunta no Início**: "Usar no Perfil", "Só Neste Evento" ou "Escolher…", parte por parte. Não interrompe nada, e ⌘Z desfaz. Para decidir antes, use "Usar no Perfil…" no menu do evento.
- **O perfil diz como um evento novo começa** também na intensidade e no preto e branco. A última importação não muda mais a próxima.

### Evento (0.11.0)
- **As fotos primeiro.** Os avisos cabem numa linha, e só um botão fica em destaque por vez: "Revisar" e, quando não falta nenhuma, "Abrir no Lightroom". No fim da análise, "Revisar" já está no meio da tela.
- **Painel ao lado das fotos** com três partes: Foto (decisão, motivo e edição), Seleção e Edição. Você muda os ajustes do evento e vê as fotos mudarem.
- **Várias fotos de uma vez**: escolha com ⇧, ⌘ ou ⌘A e mantenha ou rejeite todas.
- **Ajustar a edição muda só a edição.** Antes, trocar o perfil ou a intensidade também escolhia de novo as fotos que você não tinha revisado e trocava os destaques.
- **Um único "Refazer o Evento…"**, e o app avisa quando ele é preciso. Se houver fotos que você editou no Lightroom, ele pergunta antes; se você refizer essas também, ⌘Z devolve a sua edição.
- **Menu Evento** na barra de menus e **Atalhos do Teclado** (⌘?) no menu Ajuda.

### Revisão (0.11.0)
- **Mouse e trackpad sem decisão acidental.** O gesto começa com o ponteiro parado na foto e vale quando é rápido e reto. Ir até um botão ou à tira de miniaturas, voltar ao centro e entrar na janela não decidem mais nada. Segurar uma tecla decide uma foto só.
- **Segure F para ver o rosto de perto**, em tamanho real, para conferir foco e olhos.
- **Segure E para ver a foto com a edição**: luz, cor, P&B e recorte, sem abrir o Lightroom. É uma prévia aproximada, feita só na hora em que você pede, então a revisão continua igual de rápida.
- **"Marcar Todas como Revisadas" só tira as fotos da fila** e não ensina mais o app com a resposta dele mesmo.
- **Ao fechar a revisão, o app pergunta** se aplica o seu critério às fotos que faltam e diz quantas mudam.
- **Decidir e andar ficou mais leve em eventos grandes.** A janela não espera mais a placa de vídeo terminar o brilho, que continua igual, e as outras telas só se atualizam quando você faz uma pausa na revisão.

### Nada se perde (0.11.0)
- **⌘Z no app inteiro**: decisões, ajustes, "Remover da Lista", perfis apagados, mesmo com um ajuste ainda no meio ou se você fizer outra coisa enquanto ele desfaz. A tecla U volta mesmo para a decisão do app.
- **O que ficou pela metade termina sozinho.** Se o app fechar ou o Mac desligar no meio de um ajuste, de uma gravação ou do aprendizado, ele continua quando abrir de novo, sem confundir o que gravou com o que você fez no Lightroom.
- **A pasta do evento num disco desconectado não atrapalha mais.** Você pode decidir e ajustar sem ela: o app avisa e grava tudo quando a pasta voltar.
- **Eventos grandes muito mais leves.** Num evento de 3 mil fotos, cada escolha sua grava menos de 0,1 MB, em vez dos mais de 30 MB do evento inteiro, e só os eventos que você abre ficam na memória. Se o macOS deixou os XMP só no iCloud, o app pede todos juntos, em vez de esperar um por um.
- **O que o app aprendeu não some mais.** Se um arquivo estragar, ele é separado, o que está bom é recuperado e o app avisa. Há cópias automáticas dos seus dados.
- **Ajustes › Dados**, nova: voltar a uma cópia, exportar tudo e **Salvar Diagnóstico**, um registro sem fotos nem nomes, para descobrir a causa quando algo travar ou a janela congelar.
- Na primeira abertura, os eventos passam para o formato novo. O app guarda antes uma cópia dos seus dados.
- **Duas cópias do app nunca ficam abertas ao mesmo tempo.** A que você abrir por último fica, e a outra encerra: antes, uma podia gravar por cima da outra.

### Perfil, Ajustes e atualização (0.11.0)
- **Primeira vez em três passos**, no Início: os seus presets, fotos que você já editou e a pasta dos eventos. Nenhum é obrigatório.
- **Perfil em quatro partes**: Estilo, Seleção, Edição e Lightroom, com o que é técnico em "Avançado".
- **Tela da análise** com uma linha por vez, o número certo em cada etapa e, no fim, quantas fotos falharam e por quê.
- **A atualização mostra o que mudou** e confere se o arquivo baixado é o que foi publicado.
- O ícone da barra de menus pode ser desligado em Ajustes. O campo de token saiu.
- **O ícone do Dev tem a marca "DEV"**, para não confundir com a versão final no Dock.
- No Início, a data e os números de cada evento cabem inteiros.
- **A versão final traz tudo do Dev** na primeira vez que abrir: perfis, presets, o que o app aprendeu, eventos e preferências. O Dev continua como estava.
- **Mais fácil de ler.** Mantida e rejeitada têm ✓ e ✕ além da cor, os textos em cima das fotos e os avisos têm mais contraste, e o leitor de tela diz a decisão, o motivo e o que dá para fazer com cada foto.

### Gestos da revisão um pouco menos sensíveis (0.10.2)
- Na 0.10.1 um movimento mínimo já decidia. Agora o ponteiro, o trackpad e o arrastar pedem um movimento um pouco maior (ainda curto, sem atravessar a tela), e a pausa para começar o próximo gesto ficou um pouco mais longa.

### Correção de lente certa em cada foto e revisão mais sensível (0.10.1)
- **Correção de lente pela lente de cada foto.** O preset guardava a lente com que foi feito (a Sigma 35 mm, por exemplo) e todas as fotos saíam com a correção de distorção, vinheta e aberração dessa lente, mesmo feitas com a 135 ou com a lente de outro fotógrafo. Agora o XMP sai com o perfil de lente em "Auto": o Lightroom escolhe a lente certa de cada foto (as intensidades do preset continuam). Os eventos que já existem, como os de antes desta versão, são corrigidos ao abrir o app, em segundo plano; fotos que você editou no Lightroom não mudam.
- **Brilho verde ou vermelho em volta da janela na revisão.** Enquanto você move a foto, a luz avança pela borda no sentido do gesto (verde para manter, vermelho para rejeitar); ao decidir, uma onda em HDR atravessa a janela e confirma a escolha.
- **Gestos bem mais sensíveis.** Um movimento curto do ponteiro já decide, sem precisar atravessar a tela nem voltar ao centro: depois de decidir, é só parar um instante e seguir. Subir ou descer o ponteiro não cancela mais. No trackpad e ao arrastar a foto, também basta um movimento curto.
- **Os motivos do app aparecem como cartões** embaixo de "Rejeitada pelo app" (Desfocada, Escura, Olhos fechados…), um por motivo; avisos que não rejeitam aparecem em laranja.

### Revisão nova, seleção que aprende com você e tudo mais rápido (0.10.0)
- **Revisão numa janela própria, feita para ser rápida.** A foto aparece grande, com uma tira de miniaturas embaixo (a sequência, com a atual no meio). **→ mantém, ← rejeita** e já passa para a próxima; Return ou Espaço aceita o que o app decidiu; ↑ ↓ e a **roda do mouse** andam pelas fotos sem decidir; Z desfaz. Dá para **arrastar a foto** (ou deslizar dois dedos no trackpad) para a direita para manter e para a esquerda para rejeitar, como cartões. Com **"Decidir com o Mouse"**, basta levar o ponteiro do centro da foto até a borda, sem clicar; voltar ao centro prepara a próxima.
- **Revisadas e o que falta.** O evento mostra "1.234 de 3.016 revisadas · faltam 1.782", e a revisão abre direto nas que faltam (útil com vários cartões no mesmo evento). Também dá para revisar todas, só as mantidas ou só as rejeitadas, filtrar a grade por "Só as que Faltam Revisar" e marcar as que faltam como revisadas de uma vez.
- **A seleção aprende com as suas revisões.** Cada foto que você revisa ensina o app (em todos os eventos do perfil). Ele confere o que aprendeu em fotos que ficaram de fora do treino e só passa a decidir como você quando acerta mais que as regras; quando não tem certeza, valem as regras. Cartões novos num evento já revisado (de outro fotógrafo, por exemplo) já chegam escolhidos do seu jeito. Fotos rejeitadas por isso aparecem como "Pelo seu critério". Liga e desliga em "Escolher como eu escolho" (no evento e no perfil), com quanto ele acerta.
- **Mais ajustes dentro do evento** (Ajustar Seleção): todas as regras (desfocadas, foco no fundo, caretas, olhos fechados, exposição, rosto cortado, repetidas), "Rejeitar automaticamente" e o novo nível de foco **Mínimo**, que só tira as fotos totalmente borradas. Sem precisar mexer no perfil e refazer o evento.
- **Prévias nas cores da câmera.** Miniaturas e a foto grande não ficam mais cinza quando a edição é P&B ou quando a foto foi rejeitada; as de edição P&B ganham a etiqueta "P&B".
- **Mais rápido em geral.** Decidir uma foto não regrava mais o evento inteiro na hora (eram dezenas de MB a cada clique): o evento e os XMP são gravados logo depois, fora da tela. A revisão abre as próximas fotos antes de você chegar nelas. Ajustar a seleção calcula fora da tela, e os eventos abrem mais rápido ao iniciar o app.

### Fotos revisadas ficam travadas (0.9.5)
- **O que você revisou não muda mais.** Antes, quando você concordava com o app na revisão (→ ou escolhendo o mesmo que ele tinha decidido), a foto continuava "automática": mudar o foco ou a seleção depois podia mantê-la ou rejeitá-la de novo. Agora toda foto que você revisa no app (ou cuja nota você muda no Lightroom) fica com a sua decisão, marcada com a mão. Mudar as configurações vale só para as fotos que você ainda não revisou e para os próximos eventos. "Voltar ao Automático" destrava a foto.
- As fotos que você já tinha revisado nas versões anteriores, e que continuam como você deixou, ficam travadas ao abrir o app.

### Preto e branco por evento (0.9.4)
- **"Preto e branco" na importação** (seção "Neste evento") e em **Ajustar Edição**: desligado, nenhuma foto do evento vai para P&B, nem pelos bastidores, nem pela cor estranha, nem pelo que o app aprendeu com você, nem como sugestão. O perfil não muda. Num evento já importado, desligue em Ajustar Edição: as fotos são refeitas na hora (as editadas no Lightroom não mudam).

### Correção urgente (0.9.3)
- **A análise não trava mais.** Desde a 0.9.0, cada foto rodava várias etapas ao mesmo tempo e podia prender todas as threads do app, e a análise parava logo depois da importação (por exemplo, ao importar numa pasta que já tinha fotos). Agora cada foto é analisada uma etapa de cada vez, fora das threads da tela, com limite de tempo: uma foto que trava fica marcada com erro e as outras continuam. Fotos que já estavam na pasta e estão só no iCloud começam a baixar antes da análise.

### Correção urgente (0.9.2)
- **Fim da foto sobreposta ("dupla exposição") depois de usar Redução de Ruído no Lightroom.** O Lightroom guarda no XMP a imagem já sem ruído da foto em que você aplicou a Redução de Ruído (ou a Super Resolução). A pré-edição copiava esse bloco para as fotos parecidas, e o Lightroom mostrava a outra foto por cima. Agora esse bloco nunca passa de uma foto para outra, e os eventos com fotos assim são refeitos sozinhos ao abrir o app (fotos editadas no Lightroom não mudam). A redução de ruído não é copiada: aplique no Lightroom nas fotos que precisarem.

### Correção urgente (0.9.1)
- **Fim dos contornos fantasmas ("dupla exposição") depois de aprender com as correções.** A pré-edição copiava de uma foto parecida as máscaras de IA (pessoas, assunto), o desfoque de lente e os retoques, que só valem para a foto em que foram feitos. Agora nada disso passa de uma foto para outra (nem na cópia da mesma cena, nem quando nenhum preset combina). Os eventos com fotos assim são refeitos sozinhos ao abrir o app; fotos que você editou no Lightroom não mudam.

### Análise mais rápida (0.9)
- A análise ficou mais rápida sem mudar o algoritmo: a prévia de cada foto é lida direto no tamanho certo, todos os pedidos de visão rodam numa passada só, o RAW é revelado e a nota estética é calculada ao mesmo tempo que o resto, e a próxima foto começa sem esperar a tela.
- **Análise: Completa ou Rápida** na importação (seção "Neste evento"). A rápida pula a pose das pessoas, o contorno delas e a nota estética; a seleção e a edição ficam um pouco menos certeiras. Fotos novas no mesmo evento seguem a mesma escolha; "Analisar Tudo de Novo" faz sempre a completa.

### Correção urgente (0.8.1)
- Rejeitadas voltam a ter a marca de rejeitada do Lightroom (as mantidas continuam com 2 estrelas e os destaques com 3). Com 1 estrela, as fotos repetidas de cada sequência apareciam no meio das boas no Lightroom. Os eventos já importados são corrigidos sozinhos ao abrir o app (fotos editadas no Lightroom não mudam); depois é só reabrir o Lightroom.

### Revisão geral (0.8)
- **O Lightroom vê as mudanças:** o app não regrava XMP que não mudaram e avisa quando o Lightroom aberto ainda mostra os ajustes anteriores (ele só lê o que mudou quando é aberto de novo). "Reabrir o Lightroom" fecha o Lightroom (como o ⌘Q) e abre de novo no evento; ao clicar em "Abrir no Lightroom" nessa situação, o app pergunta.
- **A nota do Lightroom volta para o app:** 1 estrela lá vira rejeitada aqui; 2 ou mais, mantida (e ensina a seleção). Mudar a nota no Lightroom não trava mais a foto: o app compara os ajustes, não o arquivo, e só para de mexer quando você muda os ajustes lá. As palavras-chave que você põe no Lightroom continuam.
- **Estrelas como padrão:** mantida = 2 estrelas, destaque = 3 (na 0.8.0, rejeitada = 1 estrela; desfeito na 0.8.1). No Lightroom, filtre por 2 estrelas ou mais. Perfis com as marcações de fábrica antigas passam para as estrelas; quem escolheu outra marcação continua com ela.
- **Sem endireitar:** o app nunca gira as fotos nem mexe na perspectiva. Recorte: "Não mexer" (padrão) ou "Enquadrar como nas suas fotos"; recortes girados não são copiados. Fotos endireitadas pela 0.7 voltam ao normal quando o evento é refeito.
- **Na importação, "Neste evento":** intensidade da edição (Natural, Equilibrada, Do perfil), nível de foco e olhos fechados, só para aquele evento. O perfil não muda.
- **Ajustar Edição** na revisão do evento: troca o perfil, o estilo, a intensidade ou o recorte depois da análise, com o resultado em segundos (a análise é a mesma). Para um visual só do evento, crie um perfil e escolha aqui.
- **Intensidade sem confundir o perfil:** a intensidade não mexe em exposição, balanço de branco, nitidez nem ruído; o que o app aprende de eventos mais naturais pesa menos nos eventos "do perfil" (e vice-versa).
- **Mais rápido:** com o foco desligado (ou "na foto"), a análise pula a medida nos olhos e a segunda passada das rajadas; o RAW é aberto uma vez só; aprender com uma pasta não mede o foco.
- **iCloud:** a pasta padrão dos eventos passa a ser Imagens › PhotoEditor, fora do iCloud. Numa pasta no iCloud, "Manter as fotos neste Mac" na importação (como o "Manter Baixado" do Finder); a revisão avisa quando há fotos só na nuvem e baixa com um clique; no menu Mais, "Deixar o macOS Tirar do Mac" para quando terminar.
- Refazer a pré-edição (Refazer com o Perfil Atual, Ajustar Edição, depois de aprender) roda em segundo plano, sem travar a janela.
- Atualizações sem token: o repositório do app é público.

### Correção urgente (0.7.1)
- O recorte da 0.7.0 ligava a correção de perspectiva (Upright) do Lightroom, que deformava as fotos. Removido: o app nunca mais mexe na perspectiva e grava "Upright desligado" ao refazer as fotos.
- "Endireitar" agora só gira a foto pelas linhas retas da cena (como o Endireitar automático do Lightroom) e corta as bordas. O sentido do giro é aprendido com as fotos que você mesmo endireitou no Lightroom (pelo menos 3); antes disso, o app não gira nada.

### Recorte e edições do evento (0.7)
- **Recorte automático** (Perfis › Pré-edição › Recorte): "Alinhar o horizonte" (o Lightroom endireita cada foto com o Upright Nivelado e corta as bordas vazias) ou "Alinhar e enquadrar", que também repete o seu recorte das fotos parecidas, com a pessoa no mesmo lugar e do mesmo tamanho (ex.: dentro do painel, sem aparecer a borda do fundo).
- **Repetir as suas edições na mesma cena do evento:** depois de "Aprender com as Correções", as fotos do evento que são a mesma cena das que você editou (ex.: a passarela) ficam iguais a elas, como copiar e colar; só a exposição (pela luz do rosto) e o balanço de branco (pela câmera) se ajustam a cada foto. Vale também para fotos novas adicionadas ao mesmo evento. As outras cenas seguem o modelo normal.

### Correção (0.6.1)
- Perfil novo com os presets importados depois das fotos de exemplo: a pré-edição não reconhecia os presets e caía no preset padrão, às vezes um P&B, deixando o evento todo em preto e branco. Agora os exemplos são ligados aos presets que combinam com eles sempre que os presets mudam (e ao abrir o app); sem um preset vencedor, o app usa o preset do perfil mais parecido com as suas edições; foto colorida nunca recebe um preset P&B; o preset padrão automático é o primeiro colorido.

### Algoritmo da pré-edição (0.6)
- **Estilos no perfil:** cada pessoa que fotografa pode ter o próprio estilo (ex.: o seu e o dos voluntários). A câmera é reconhecida pelo número de série, pelo dono gravado nela ou pelo modelo; câmeras novas aparecem marcadas para você escolher o estilo. Cada estilo imita só as edições das fotos dele (preset, cor, contraste, efeitos); a luz é aprendida com todas. Na importação dá para escolher outro estilo só daquela vez.
- **Edições recentes pesam mais:** uma edição de 6 meses atrás vale metade de uma de hoje (ajustável: pouco, médio, muito); nenhuma deixa de contar. Vale para as fotos parecidas e para o modelo treinado.
- **Edições fora do padrão pesam menos** (uma foto criativa ou um teste não puxa as outras).
- **Recursos novos do Lightroom acompanham:** um ajuste que o preset não tem e que você passou a usar nas fotos parecidas (como um efeito novo) entra na pré-edição.
- **Luz medida no RAW**, não na prévia JPEG da câmera (que vem com o estilo de imagem e a correção automática de luz). Exemplos antigos precisam ser adicionados de novo para ganhar a medida nova.
- **Balanço de branco:** relativo ao da câmera, pela mediana das fotos coloridas parecidas (em P&B a temperatura não conta).
- **Correções do evento valem para o resto do evento:** depois de "Aprender com as Correções", as fotos do mesmo evento que você ainda não editou são refeitas com o que você corrigiu (as editadas no Lightroom não mudam).
- **Precisão mais honesta:** temperatura também em mired (a escala do olho) e sem as fotos P&B; acerto nos eventos recentes, por estilo e a lista dos presets que o app troca (dizendo se são quase iguais).

### Revisão rápida (0.5)
- Na foto grande, cada escolha já passa para a próxima: ↑ mantém, ↓ rejeita, → deixa como está, ← volta, Z desfaz. Clicar em Manter ou Rejeitar também marca e avança.
- Nos filtros Rejeitadas e Mantidas, "Revisar Uma a Uma" abre a fila; a lista não muda enquanto você revisa, e no fim aparece um resumo do que você salvou.
- Os atalhos aparecem na primeira vez (e no botão do teclado, ou ?).

### Aprender com as suas escolhas (0.5)
- Cada foto que você salva ou rejeita (e cada decisão que confirma com →) fica guardada no perfil. Depois de algumas revisões com o mesmo padrão, o limite de foco de cada câmera se ajusta sozinho (ex.: mais tolerante com a 6D dos voluntários).
- Em Perfis › Pré-seleção, "Aprendido com as suas revisões" mostra o que mudou, sugere "Só marcar" para regras que você costuma desfazer e tem "Esquecer Revisões".

### Treino visível (0.5)
- Treino e leitura de exemplos mostram, em qualquer tela, a etapa, a porcentagem e o tempo que falta; clicar leva aos perfis.
- Quando o treino em segundo plano termina, chega uma notificação com o resultado. A Precisão mostra quanto o último treino levou.

### Uma cópia só do app (0.5)
- Aberto fora de Aplicativos, o app oferece se mover para lá (fechando a versão antiga e abrindo de novo).
- Em Aplicativos, oferece mandar para o Lixo as cópias antigas espalhadas pelo Mac.

### Ícone novo (0.5)
- O brilho colorido da análise nas bordas e uma abertura de vidro no centro, feito no formato do Icon Composer (o macOS aplica o Liquid Glass).

### Foco e seleção (0.4)
- Foco medido nos olhos e no rosto, numa imagem de detalhe, com uma medida que não depende do contraste da cena.
- Níveis de foco como no Lightroom: Desligado, Tolerante, Normal, Exigente, Máximo; e onde ele precisa estar: no olho, no rosto ou na foto.
- Cada câmera é comparada só com ela mesma: fotos de voluntários (outra câmera, foco manual) não são julgadas pelas suas.
- Rajadas conferidas em resolução máxima: fica a foto com o olho mais nítido (e a melhor expressão).
- "Ajustar Seleção" na revisão do evento: muda o foco e as regras e mostra o resultado na hora; os XMP são regravados em seguida (fotos editadas no Lightroom continuam protegidas). "Usar nos Próximos Eventos" salva no perfil.

### Câmeras, lentes e luz (0.4)
- O app aprende o que você faz além das fotos parecidas, conforme a câmera, a lente, a abertura e a luz (mais textura na 6D, mais contraste nas teles, realces mais baixos com LED estourando atrás). Escolhe, ajuste por ajuste, entre um modelo linear e um de árvores, e só usa o que acertou mais nas suas fotos.
- Novas medidas: contraste, contraste local, névoa (fumaça de palco), luzes fortes e LED colorido.
- Temperatura alinhada entre as fotos da mesma cena (plateia com luz mista).
- Precisão do perfil mostra "Câmeras e lentes" e os ajustes que a correção melhorou.

### Aprender com as correções (0.4)
- Na revisão, um aviso mostra quantas fotos você já editou no Lightroom, com o botão "Aprender com as Correções".
- Depois de aprender, o app mostra o que você mudou em relação a ele (exposição, temperatura, preset, P&B).

### Brilho colorido em todo trabalho (0.4)
- O brilho em volta da janela, o mesmo da análise, agora acende sempre que o app trabalha, em qualquer tela: aprendendo com pastas de exemplo ou com as correções no Lightroom, treinando e avaliando, importando presets, analisando de novo, ajustando a seleção e regravando os XMP. No fim, as cores assentam e apagam.
- "Analisar Tudo de Novo" (menu do evento e painel Ajustar Seleção) refaz a análise completa de um evento já feito, com a tela de análise; escolhas manuais e fotos editadas no Lightroom continuam protegidas. "Atualizar Análise" analisa só as fotos de versões anteriores.

### Perfis e atualização (0.4)
- Perfis em cartões com foto de capa (a melhor do último evento), como no Início.
- "Verificar Atualizações…" (menu do app e Ajustes): baixa a versão nova, troca o app e abre de novo, com os dados preservados. Se o macOS não deixar trocar, o app avisa na hora e continua na versão atual. A procura automática é opcional. Como o repositório é privado, o download pelo app usa um token do GitHub só de leitura, colado uma vez em Ajustes › Geral › Atualizações; o botão "Testar" diz se o token enxerga o repositório e o que ajustar.
- Ajustes da seleção que ainda não tinham sido gravados nos XMP são gravados ao fechar o app.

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
