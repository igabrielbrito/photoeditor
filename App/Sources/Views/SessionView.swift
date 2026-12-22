import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI
import TipKit

/// Um evento: as fotos primeiro, um aviso por linha em cima delas e, na
/// lateral, a foto escolhida ou os ajustes. A barra de ferramentas tem um
/// botão em destaque por vez: revisar e, depois, abrir no Lightroom.
struct SessionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let sessionID: UUID

    @State private var screen: EventScreen
    @AppStorage(EventScreen.panelKey) private var showsPanel = true
    @State private var contentWidth = 0.0
    @State private var panelWidth = 0.0

    private let lightroomTip = LightroomTip()

    init(sessionID: UUID) {
        self.sessionID = sessionID
        _screen = State(initialValue: EventScreen(sessionID: sessionID))
    }

    private var progress: JobProgress? { model.jobs[sessionID] }

    /// Durante a importação (e logo depois), a tela de análise ocupa o conteúdo.
    private var showsStage: Bool {
        guard let progress else { return false }
        return progress.isRunning || progress.phase == .done
    }

    var body: some View {
        if let session = model.session(sessionID) {
            let visible = session.photos.filter(screen.filter.matches)
            main(session, visible: visible)
                .animation(.smooth(duration: 0.5), value: showsStage)
                .animation(.smooth, value: progress?.phase)
                .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { contentWidth = $0 }
                .navigationTitle(name(session))
                .navigationSubtitle(subtitle(session))
                .toolbar { toolbar(session, visible: visible) }
                .inspector(isPresented: Binding(get: { showsPanel && !showsStage }, set: { showsPanel = $0 })) {
                    @Bindable var screen = screen
                    EventPanel(session: session, chosen: visible.filter { screen.selection.contains($0.id) }, part: $screen.panel) { screen.sheet = $0 }
                        .inspectorColumnWidth(min: 280, ideal: 320, max: 420)
                        .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { panelWidth = $0 }
                }
                .sheet(item: Bindable(screen).sheet) { sheet in
                    NavigationStack {
                        switch sheet {
                        case .summary: SessionSummary(session: session)
                        case let .redo(redo): RedoSheet(session: session, redo: redo)
                        case .lesson: LessonSheet(sessionID: session.id)
                        }
                    }
                }
                .onChange(of: visible.map(\.id)) { old, new in screen.selection.refresh(from: old, to: new) }
                .focusedSceneValue(\.eventScreen, screen)
                .task(id: sessionID) {
                    // Notas que você deu no Lightroom e fotos que estão só no iCloud.
                    model.refreshSession(sessionID)
                }
                .onAppear { prepareDemo(visible) }
        }
    }

    private func main(_ session: ImportSession, visible: [SessionPhoto]) -> some View {
        Group {
            if showsStage, let progress {
                AnalysisStage(
                    eventName: name(session),
                    progress: progress,
                    live: model.live[sessionID] ?? LiveAnalysis(),
                    toReview: session.summary.toReview,
                    onPause: { model.pause(sessionID) },
                    onShowPhotos: { withAnimation(.smooth(duration: 0.5)) { model.dismissJob(sessionID) } },
                    onReview: {
                        model.dismissJob(sessionID)
                        reviewRemaining()
                    },
                    onOpenLightroom: session.status == .ready ? { model.openInLightroom(session) } : nil
                )
                .transition(.opacity)
            } else {
                content(session, visible: visible)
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
        session.eventName.isEmpty ? "Sem nome" : session.eventName
    }

    private func subtitle(_ session: ImportSession) -> String {
        let summary = session.summary
        var parts = [Format.shortDay(session.eventDate)]
        if summary.decided == 0 {
            if summary.photos > 0 { parts.append(Format.photos(summary.photos)) }
        } else if summary.toReview == 0 {
            parts.append(summary.decided == 1 ? "1 foto revisada" : "todas as \(Format.photos(summary.decided)) revisadas")
        } else {
            parts.append("\(Format.number(summary.reviewed)) de \(Format.number(summary.decided)) revisadas")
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

    /// Nenhuma foto analisada ainda: diz por quê e o que fazer.
    private func stopped(_ session: ImportSession) -> some View {
        let summary = session.summary
        return ContentUnavailableView {
            Label(session.status == .failed ? "A importação parou" : (summary.waiting > 0 ? "Importação pausada" : "Sem fotos analisadas"), systemImage: summary.waiting > 0 ? "pause.circle" : "photo.on.rectangle")
        } description: {
            if summary.waiting > 0 {
                Text("\(Format.photos(summary.waiting)) já \(summary.waiting == 1 ? "está" : "estão") no Mac, esperando a análise. Dá para continuar de onde parou.")
            } else if summary.failed > 0 {
                Text("\(Format.photos(summary.failed)) não \(summary.failed == 1 ? "abriu" : "abriram") na análise. \(session.photos.compactMap(\.error).first.map { "Motivo: \($0)." } ?? "")")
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
    /// textos e os botões que também estão no painel; o destaque fica sempre.
    private var barWidth: Double { contentWidth + (showsPanel && !showsStage ? panelWidth : 0) }
    private var isTight: Bool { barWidth > 0 && barWidth < 960 }
    /// Nem assim cabe tudo: o que mostrar vira um menu, e nada fica atrás do "»".
    private var isNarrow: Bool { barWidth > 0 && barWidth < 860 }
    private var isRoomy: Bool { barWidth >= 1160 }

    @ToolbarContentBuilder
    private func toolbar(_ session: ImportSession, visible: [SessionPhoto]) -> some ToolbarContent {
        let summary = session.summary
        ToolbarItem(placement: .principal) {
            Group {
                if isNarrow {
                    showPicker(summary).pickerStyle(.menu)
                } else {
                    showPicker(summary).pickerStyle(.segmented)
                }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(showsStage)
            .help("\(Format.photos(summary.analyzed)): \(Format.kept(summary.kept)) e \(Format.rejected(summary.rejected))")
        }

        ToolbarItem {
            filterMenu(summary)
        }

        if !isTight {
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

        ToolbarItem {
            lightroomButton(session)
        }

        // Também durante a análise de outro cartão: o que já está pronto não
        // espera. No fim dela, o botão está no meio da tela.
        if summary.toReview > 0, progress?.phase != .done {
            ToolbarItem {
                Button(action: reviewRemaining) {
                    Label("Revisar \(Format.number(summary.toReview))", systemImage: "rectangle.stack")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.glassProminent)
                .help("Revisar uma a uma as que faltam: \(PhotoCommand.sentence([.keep, .reject], in: .review))")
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
                withAnimation { showsPanel.toggle() }
            } label: {
                Label("Painel", systemImage: "sidebar.right")
            }
            .disabled(showsStage)
            .help(showsPanel ? "Esconder o painel" : "Mostrar o painel")
        }
    }

    private func showPicker(_ summary: EventSummary) -> some View {
        Picker("Mostrar", selection: Bindable(screen).filter.show) {
            ForEach(EventFilter.Show.allCases, id: \.self) { show in
                Text(isRoomy || isNarrow ? "\(show.label) \(Format.number(show.count(in: summary)))" : show.label).tag(show)
            }
        }
    }

    private func filterMenu(_ summary: EventSummary) -> some View {
        @Bindable var screen = screen
        let filter = screen.filter
        return Menu {
            Toggle("Só as que faltam revisar (\(Format.number(summary.toReview)))", isOn: $screen.filter.onlyToReview)
            if summary.onlyOfMoment > 0 || filter.onlyOfMoment {
                Toggle("Só as únicas do momento (\(Format.number(summary.onlyOfMoment)))", isOn: $screen.filter.onlyOfMoment)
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

    /// Em destaque quando não falta revisar nada.
    @ViewBuilder
    private func lightroomButton(_ session: ImportSession) -> some View {
        let label = Label("Abrir no Lightroom", systemImage: "arrow.up.forward.app")
        let button = Button {
            lightroomTip.invalidate(reason: .actionPerformed)
            screen.openInLightroom(model)
        } label: {
            if isTight { label.labelStyle(.iconOnly) } else { label.labelStyle(.titleAndIcon) }
        }
        .disabled(session.status != .ready || model.isBusy(session.id) || model.reopeningLightroom != nil || model.openingLightroom != nil)
        .popoverTip(lightroomTip)
        .help("Abre o Lightroom e mostra a pasta do evento. O caminho da pasta fica copiado, no lugar do que você tinha copiado antes.")
        .confirmationDialog("Reabrir o Lightroom?", isPresented: Bindable(screen).confirmsReopen) {
            Button("Reabrir o Lightroom") { model.reopenLightroom(sessionID) }
            Button("Só Mostrar o Lightroom") { model.openInLightroom(session) }
        } message: {
            Text("O Lightroom ainda mostra os ajustes anteriores: ele só lê o que mudou aqui quando é aberto de novo. Reabrir fecha o Lightroom (como o ⌘Q) e abre de novo neste evento.")
        }
        if session.summary.toReview == 0, session.summary.decided > 0, session.status == .ready, !showsStage {
            button.buttonStyle(.glassProminent)
        } else {
            button
        }
    }

    // MARK: - Capturas de tela

    private func prepareDemo(_ visible: [SessionPhoto]) {
        if Demo.opensEditing {
            Demo.opensEditing = false
            screen.show(.editing)
        }
        if Demo.opensSelection {
            Demo.opensSelection = false
            screen.show(.selection)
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
