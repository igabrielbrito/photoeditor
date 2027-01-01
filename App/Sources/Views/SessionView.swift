import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI
import TipKit

/// Um evento: as fotos primeiro, um aviso por linha em cima delas e, na
/// lateral, a foto escolhida ou os ajustes. A barra de ferramentas tem um
/// botão em destaque por vez: revisar, abrir no Lightroom e concluir.
struct SessionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(WindowRoom.self) private var room
    let sessionID: UUID

    @State private var screen: EventScreen
    @AppStorage(EventScreen.panelKey) private var showsPanel = true

    private let lightroomTip = LightroomTip()

    init(sessionID: UUID) {
        self.sessionID = sessionID
        _screen = State(initialValue: EventScreen(sessionID: sessionID))
    }

    private var progress: JobProgress? { model.jobs[sessionID] }

    /// Durante a importação (e logo depois), a tela de análise ocupa o conteúdo.
    private var showsStage: Bool { model.showsAnalysis(of: sessionID) }

    var body: some View {
        if let session = model.shown(sessionID) {
            let visible = session.photos.filter(screen.filter.matches)
            main(session, visible: visible)
                .animation(.smooth(duration: 0.5), value: showsStage)
                .animation(.smooth, value: progress?.phase)
                .sidePanel(isShown: showsPanel && !showsStage && !screen.isOnBoard(session)) {
                    EventPanel(session: session, screen: screen)
                }
                .column(minWidth: Columns.content)
                .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { room.measured(content: $0) }
                .navigationTitle(name(session))
                .navigationSubtitle(subtitle(session))
                .toolbar { toolbar(session) }
                .sheet(item: Bindable(screen).sheet) { sheet in
                    switch sheet {
                    case .report: ReportSheet(session: session)
                    case let .redo(redo): RedoSheet(session: session, redo: redo)
                    case .lesson: LessonSheet(sessionID: session.id)
                    case .clocks: ClocksSheet(session: session)
                    case .picks: PicksSheet(session: session) { screen.filter = EventFilter(onlyHighlights: true) }
                    case .conclude: ConcludeSheet(session: session)
                    case .profile: EventProfileSheet(session: session)
                    case .coverage: CoverageSheet(session: session)
                    case let .part(section): PartSheet(session: session, section: section)
                    }
                }
                .onChange(of: visible.map(\.id), initial: true) { old, new in
                    screen.order = new
                    screen.selection.refresh(from: old, to: new)
                }
                .focusedSceneValue(\.eventScreen, screen)
                .task(id: sessionID) {
                    // Notas que você deu no Lightroom e fotos que estão só no iCloud.
                    model.refreshSession(sessionID)
                }
                .onAppear {
                    // Depois de escolher e editar, só as escolhidas interessam.
                    if session.choosesFirst == true, !session.isChoosing, screen.filter == EventFilter() { screen.filter.show = .kept }
                    prepareDemo(visible)
                }
                .onChange(of: session.isChoosing) { _, isChoosing in
                    guard session.choosesFirst == true else { return }
                    screen.showsBoard = nil
                    screen.filter = EventFilter(show: isChoosing ? .all : .kept)
                }
        }
    }

    private func main(_ session: ImportSession, visible: [SessionPhoto]) -> some View {
        Group {
            if showsStage, let progress {
                AnalysisStage(
                    eventName: name(session),
                    progress: progress,
                    live: model.live[sessionID] ?? LiveAnalysis(),
                    toReview: session.choosesFirst == true ? 0 : session.summary.toReview,
                    isChoosing: session.toEdit > 0,
                    onPause: { model.pause(sessionID) },
                    onShowPhotos: { withAnimation(.smooth(duration: 0.5)) { model.dismissJob(sessionID) } },
                    onReview: {
                        model.dismissJob(sessionID)
                        reviewRemaining()
                    },
                    onOpenLightroom: session.status == .ready && !session.isChoosing ? { model.openInLightroom(session) } : nil
                )
                .transition(.opacity)
            } else {
                content(session, visible: visible)
                    .safeAreaBar(edge: .top, spacing: 0) {
                        if !screen.isOnBoard(session) { EventTimelineBar(session: session, screen: screen) }
                    }
                    .overlay(alignment: .bottom) {
                        if case let .failed(reason)? = progress?.phase {
                            FailureHUD(sessionID: sessionID, reason: reason)
                                .padding(.horizontal, 20)
                                .padding(.bottom, 22)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .transition(.opacity)
            }
        }
    }

    private func name(_ session: ImportSession) -> String {
        session.eventName.isEmpty ? tr("Sem nome") : session.eventName
    }

    private func subtitle(_ session: ImportSession) -> String {
        let summary = session.summary
        var parts = [Format.shortDay(session.eventDate)]
        if summary.decided == 0 {
            if summary.photos > 0 { parts.append(Format.photos(summary.photos)) }
        } else if session.choosesFirst == true {
            parts.append(tr("\(Format.number(summary.kept)) de \(Format.photos(summary.decided)) na seleção"))
        } else if summary.toReview == 0 {
            parts.append(summary.decided == 1 ? tr("1 foto revisada") : tr("todas as \(Format.photos(summary.decided)) revisadas"))
        } else {
            parts.append(tr("\(Format.number(summary.reviewed)) de \(Format.number(summary.decided)) revisadas"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Conteúdo

    @ViewBuilder
    private func content(_ session: ImportSession, visible: [SessionPhoto]) -> some View {
        if !session.isLoaded {
            ProgressView("Abrindo o evento…")
                .controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if session.summary.analyzed == 0 {
            stopped(session)
        } else if screen.isOnBoard(session) {
            SelectionBoardView(session: session, screen: screen, bottomSpace: progress != nil ? 110 : 24)
        } else if visible.isEmpty {
            VStack(spacing: 0) {
                EventNotices(session: session, screen: screen)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                ContentUnavailableView {
                    Label("Nenhuma foto", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("Nenhuma foto corresponde a este filtro.")
                } actions: {
                    Button("Mostrar Todas") { screen.filter = EventFilter() }
                }
            }
        } else {
            PhotoGrid(session: session, photos: visible, screen: screen, bottomSpace: progress != nil ? 110 : 24, open: openReview)
        }
    }

    private func failure(_ count: Int, reason: String?) -> String {
        let text = count == 1 ? tr("1 foto não abriu na análise.") : tr("\(Format.photos(count)) não abriram na análise.")
        return reason.map { text + " " + tr("Motivo: \($0).") } ?? text
    }

    /// Nenhuma foto analisada ainda: diz por quê e o que fazer.
    private func stopped(_ session: ImportSession) -> some View {
        let summary = session.summary
        return ContentUnavailableView {
            Label(session.status == .failed ? "A importação parou" : (summary.waiting > 0 ? "Importação pausada" : "Sem fotos analisadas"), systemImage: summary.waiting > 0 ? "pause.circle" : "photo.on.rectangle")
        } description: {
            if summary.waiting > 0 {
                Text(summary.waiting == 1
                     ? "1 foto já está no Mac, esperando a análise. Dá para continuar de onde parou."
                     : "\(Format.photos(summary.waiting)) já estão no Mac, esperando a análise. Dá para continuar de onde parou.")
            } else if summary.failed > 0 {
                Text(failure(summary.failed, reason: session.photos.compactMap(\.error).first))
            } else {
                Text("A pasta deste evento não tem fotos RAW.")
            }
        } actions: {
            if summary.waiting > 0 || session.status == .paused {
                Button("Continuar") { model.resume(session.id) }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            } else if summary.failed > 0 {
                Button("Tentar de Novo") { model.retryFailed(session.id) }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
            Button("Mostrar no Finder") { Finder.reveal(session.folderURL) }
                .buttonStyle(.glass)
                .controlSize(.large)
        }
    }

    private func reviewRemaining() {
        model.requestReview(sessionID, scope: .remaining)
        openWindow(id: "review", value: sessionID)
    }

    /// Abre a foto grande com as escolhidas ou com as que o filtro mostra.
    private func openReview(_ visible: [String]) {
        model.requestReview(sessionID, filter: screen.filter, visible: visible, selection: screen.selection)
        openWindow(id: "review", value: sessionID)
    }

    // MARK: - Barra de ferramentas

    /// A barra vai por cima das fotos e do painel. Com pouca largura, saem os
    /// textos e os botões que também estão no painel, e nada fica atrás do "»".
    /// O destaque fica sempre.
    private var isTight: Bool { room.bar <= .tight }
    private var isNarrow: Bool { room.bar == .narrow }

    @ToolbarContentBuilder
    private func toolbar(_ session: ImportSession) -> some ToolbarContent {
        let summary = session.summary
        let isOnBoard = screen.isOnBoard(session)
        if !isOnBoard {
            ToolbarItem(placement: .principal) {
                Group {
                    if isNarrow {
                        showPicker(session).pickerStyle(.menu)
                    } else {
                        showPicker(session).pickerStyle(.segmented)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(showsStage)
                .help("\(Format.photos(summary.analyzed)): \(Format.kept(summary.kept)) e \(Format.rejected(summary.rejected))")
            }

            ToolbarItem {
                filterMenu(session)
            }
        }

        if session.choosesFirst == true, !session.isConcluded {
            ToolbarItem {
                Button {
                    screen.showsBoard = !isOnBoard
                } label: {
                    if isOnBoard { Label("Ver como Grade", systemImage: "square.grid.3x3") } else { Label("Editar Seleção", systemImage: "rectangle.3.group") }
                }
                .disabled(showsStage || summary.decided == 0)
                .help(isOnBoard ? "Ver todas as fotos na ordem do evento" : "Pôr e tirar fotos, parte por parte do evento")
            }
        }

        if !isTight, !isOnBoard {
            ToolbarItemGroup {
                Button {
                    screen.toggle(.selection)
                } label: {
                    Label("Ajustar Seleção", systemImage: "slider.horizontal.3")
                }
                .help(session.cullingOverride == nil ? "Mudar as regras da seleção deste evento e ver o resultado nas fotos" : "Este evento usa regras próprias de seleção")
                Button {
                    screen.toggle(.editing)
                } label: {
                    Label("Ajustar Edição", systemImage: "wand.and.stars")
                }
                .help("Trocar o perfil, a intensidade ou o recorte deste evento")
            }
        }

        ToolbarSpacer(.fixed)

        // Antes de editar não há o que abrir lá.
        if !session.isChoosing {
            ToolbarItem {
                lightroomButton(session)
            }
        }

        // O passo que falta, no mesmo lugar: revisar, concluir ou "Concluído".
        if let step = step(of: session) {
            ToolbarItem {
                stepButton(step, session)
            }
        }

        ToolbarSpacer(.fixed)

        ToolbarItem {
            Menu {
                EventMenuItems(model: model, screen: screen)
            } label: {
                Label("Mais", systemImage: "ellipsis")
            }
            .menuIndicator(.hidden)
        }

        ToolbarItem {
            Button {
                showsPanel.toggle()
            } label: {
                Label("Painel", systemImage: "sidebar.right")
            }
            .disabled(showsStage || isOnBoard)
            .help(showsPanel ? "Esconder o painel" : "Mostrar o painel")
        }
    }

    private func showPicker(_ session: ImportSession) -> some View {
        let summary = session.summary
        return Picker("Mostrar", selection: Bindable(screen).filter.show) {
            ForEach(EventFilter.Show.allCases, id: \.self) { show in
                Text(room.bar == .roomy || isNarrow ? "\(show.label(in: session)) \(Format.number(show.count(in: summary)))" : show.label(in: session)).tag(show)
            }
        }
    }

    private func filterMenu(_ session: ImportSession) -> some View {
        @Bindable var screen = screen
        let filter = screen.filter, summary = session.summary
        return Menu {
            Toggle("Só as que faltam revisar (\(Format.number(summary.toReview)))", isOn: $screen.filter.onlyToReview)
            if summary.onlyOfMoment > 0 || filter.onlyOfMoment {
                Toggle("Só as únicas do momento (\(Format.number(summary.onlyOfMoment)))", isOn: $screen.filter.onlyOfMoment)
            }
            if summary.highlights > 0 || filter.onlyHighlights {
                Toggle("Só os destaques (\(Format.number(summary.highlights)))", isOn: $screen.filter.onlyHighlights)
            }
            if summary.cameras.count > 1 {
                Picker("Fotógrafo", selection: $screen.filter.camera) {
                    Text("Todos os fotógrafos").tag(String?.none)
                    ForEach(summary.cameras) { camera in
                        Text("\(model.photographer(camera.identity, in: session)) (\(Format.number(camera.count)))").tag(Optional(camera.id))
                    }
                }
                .pickerStyle(.inline)
            }
            Divider()
            Picker("Motivo", selection: $screen.filter.reason) {
                Text("Qualquer motivo").tag(CullReason?.none)
                ForEach(CullReason.allCases.filter { summary.count(of: $0) > 0 || $0 == filter.reason }, id: \.self) { reason in
                    Label("\(reason.pluralLabel) (\(Format.number(summary.count(of: reason))))", systemImage: reason.symbol)
                        .tag(Optional(reason))
                }
            }
            .pickerStyle(.inline)
            Picker("Edição", selection: $screen.filter.edit) {
                Text("Qualquer edição").tag(EventFilter.Edit?.none)
                ForEach(EventFilter.Edit.allCases.filter { $0.count(in: summary) > 0 || $0 == filter.edit }, id: \.self) { edit in
                    Label("\(edit.label) (\(Format.number(edit.count(in: summary))))", systemImage: edit.symbol)
                        .tag(Optional(edit))
                }
            }
            .pickerStyle(.inline)
            if filter.isNarrowed {
                Divider()
                Button("Limpar o Filtro") { screen.filter = EventFilter(show: filter.show) }
            }
        } label: {
            Label("Filtrar", systemImage: filter.isNarrowed ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
        .disabled(showsStage)
        .help(filter.narrowing.map { "Mostrando só \($0)" } ?? "Filtrar pelo que falta revisar, pelo motivo ou pela edição")
    }

    /// O passo que a barra mostra. Durante a análise de outro cartão, o que já
    /// está pronto não espera; no fim dela, o botão está no meio da tela.
    private func step(of session: ImportSession) -> EventStep? {
        guard let step = session.nextStep else { return nil }
        if case .review = step, progress?.phase == .done { return nil }
        return step
    }

    @ViewBuilder
    private func stepButton(_ step: EventStep, _ session: ImportSession) -> some View {
        switch step {
        case let .review(count):
            Button(action: reviewRemaining) {
                Label("Revisar \(Format.number(count))", systemImage: "rectangle.stack")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.glassProminent)
            .help("Revisar uma a uma as que faltam: \(PhotoCommand.sentence([.keep, .reject], in: .review))")
        case let .edit(count):
            Button {
                // No fim, a grade mostra só as escolhidas.
                screen.showsBoard = nil
                model.editChosen(session.id)
            } label: {
                Label(count == 1 ? "Editar 1 Foto" : "Editar \(Format.photos(count))", systemImage: "wand.and.stars")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.glassProminent)
            .disabled(showsStage || !model.canEditChosen(session.id))
            .help("Edita só as escolhidas que ainda não têm edição. As outras ficam como estão.")
        case .lightroom, .conclude:
            let button = Button { screen.sheet = .conclude } label: {
                Label("Concluir", systemImage: "checkmark.seal").labelStyle(.titleAndIcon)
            }
            .disabled(showsStage || !model.canConclude(session.id))
            .help("Guarda o evento como está e fecha para mudanças")
            if step == .conclude { button.buttonStyle(.glassProminent) } else { button }
        case .done:
            ConcludedMenu(session: session, screen: screen)
        }
    }

    /// Em destaque quando não falta revisar nada.
    @ViewBuilder
    private func lightroomButton(_ session: ImportSession) -> some View {
        let isNext = session.nextStep == .lightroom && !showsStage
        let label = Label("Abrir no Lightroom", systemImage: "arrow.up.forward.app")
        let button = Button {
            lightroomTip.invalidate(reason: .actionPerformed)
            screen.openInLightroom(model)
        } label: {
            if isTight { label.labelStyle(.iconOnly) } else { label.labelStyle(.titleAndIcon) }
        }
        .disabled(session.status != .ready || model.isBusy(session.id) || model.reopeningLightroom != nil || model.openingLightroom != nil)
        .popoverTip(isNext ? lightroomTip : nil)
        .help("Abre o Lightroom e mostra a pasta do evento no Finder")
        .confirmationDialog("Reabrir o Lightroom?", isPresented: Bindable(screen).confirmsReopen) {
            Button("Reabrir o Lightroom") { model.reopenLightroom(sessionID) }
            Button("Só Mostrar o Lightroom") { model.openInLightroom(session) }
        } message: {
            Text("O Lightroom ainda mostra os ajustes anteriores: ele só lê o que mudou aqui quando é aberto de novo. Reabrir fecha o Lightroom (como o ⌘Q) e abre de novo neste evento.")
        }
        if isNext {
            button.buttonStyle(.glassProminent)
        } else {
            button
        }
    }

    // MARK: - Capturas de tela

    private func prepareDemo(_ visible: [SessionPhoto]) {
        #if DEMO
        EventScreen.current = screen
        #endif
        if Demo.opensEditing {
            Demo.opensEditing = false
            screen.show(.editing)
        }
        if Demo.opensSelection {
            Demo.opensSelection = false
            screen.show(.selection)
        }
        if let sheet = Demo.sheet {
            Demo.sheet = nil
            screen.sheet = sheet
        }
        if Demo.selectsSeveral {
            Demo.selectsSeveral = false
            let order = visible.map(\.id)
            screen.selection.select(order[1], in: order)
            screen.selection.select(order[6], .extend, in: order)
        }
        if Demo.opensReview || Demo.opensPreview {
            let photo = visible.dropFirst(Demo.opensReview ? 14 : 5).first?.id
            Demo.opensReview = false
            Demo.opensPreview = false
            if let photo { screen.selection.select(photo) }
            model.requestReview(sessionID, scope: .all, startID: photo)
            openWindow(id: "review", value: sessionID)
        }
    }
}

// MARK: - Falha (vidro flutuante sobre o conteúdo)

/// Por que o trabalho parou.
private struct FailureHUD: View {
    @Environment(AppModel.self) private var model
    let sessionID: UUID
    let reason: String

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(Color.warningText)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("O trabalho parou no meio")
                    .font(.headline)
                Text(reason)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 180, idealWidth: 340, maxWidth: 360, alignment: .leading)
            Button("Fechar", systemImage: "xmark") { model.dismissJob(sessionID) }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
    }
}
