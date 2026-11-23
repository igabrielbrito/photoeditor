import PhotoEditorCore
import SwiftUI

enum PhotoFilter: Hashable {
    case all
    case kept
    case rejected
    case reason(CullReason)
}

/// Revisão de um evento: grade de fotos, filtros, atalhos de teclado iguais
/// aos do Lightroom (P mantém, X rejeita, U desfaz) e inspetor com o motivo
/// de cada decisão e a pré-edição aplicada.
struct SessionView: View {
    @Environment(AppModel.self) private var model
    let sessionID: UUID

    @State private var filter: PhotoFilter = .all
    @State private var selectedID: String?
    @State private var showInspector = true
    @State private var previewing = false
    @State private var cellSize: Double = 190
    @State private var columns = 4
    @FocusState private var gridFocused: Bool

    private var session: ImportSession? { model.session(sessionID) }
    private var progress: JobProgress? { model.jobs[sessionID] }

    private var visiblePhotos: [SessionPhoto] {
        guard let session else { return [] }
        switch filter {
        case .all: return session.photos
        case .kept: return session.photos.filter { $0.verdict == .keep }
        case .rejected: return session.photos.filter { $0.verdict == .reject }
        case let .reason(reason): return session.photos.filter { $0.effectiveDecision?.allReasons.contains(reason) ?? false }
        }
    }

    var body: some View {
        if let session {
            content(session)
                .navigationTitle(session.eventName.isEmpty ? "Sem nome" : session.eventName)
                .navigationSubtitle(subtitle(session))
                .toolbar { toolbar(session) }
                .inspector(isPresented: $showInspector) {
                    Group {
                        if let selectedID, let photo = session.photos.first(where: { $0.id == selectedID }) {
                            PhotoInspector(session: session, photo: photo)
                        } else {
                            ContentUnavailableView("Nenhuma foto selecionada", systemImage: "photo", description: Text("Escolha uma foto para ver por que ela foi mantida ou rejeitada."))
                        }
                    }
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 380)
                }
                .sheet(isPresented: $previewing) {
                    if let selectedID {
                        PreviewSheet(session: session, photoIDs: visiblePhotos.map(\.id), selectedID: Binding(get: { self.selectedID ?? selectedID }, set: { self.selectedID = $0 }))
                    }
                }
        }
    }

    private func subtitle(_ session: ImportSession) -> String {
        "\(Format.day(session.eventDate)) · \(Format.photos(session.photos.count))"
    }

    // MARK: - Conteúdo

    @ViewBuilder
    private func content(_ session: ImportSession) -> some View {
        VStack(spacing: 0) {
            if let progress, progress.isRunning || progress.phase == .cancelled || isFailure(progress.phase) {
                ProgressPanel(sessionID: sessionID, eventName: session.eventName, progress: progress)
                    .padding([.horizontal, .top], 20)
            } else if session.status == .ready {
                ReadyBanner(session: session)
                    .padding([.horizontal, .top], 20)
            }

            if session.photos.contains(where: { $0.analysis != nil }) {
                FilterBar(session: session, filter: $filter)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                grid(session)
            } else if progress?.isRunning != true {
                ContentUnavailableView("Sem fotos analisadas", systemImage: "photo.on.rectangle", description: Text("A importação foi interrompida antes da análise."))
            } else {
                Spacer()
            }
        }
    }

    private func isFailure(_ phase: JobProgress.Phase) -> Bool {
        if case .failed = phase { return true }
        return false
    }

    private func grid(_ session: ImportSession) -> some View {
        let photos = visiblePhotos
        return GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: columns), spacing: 14) {
                        ForEach(photos) { photo in
                            PhotoCell(
                                photo: photo,
                                thumbnail: AppInfo.thumbnailsDirectory(for: session.id).appendingPathComponent(photo.id + ".jpg"),
                                isSelected: photo.id == selectedID
                            )
                            .id(photo.id)
                            .onTapGesture(count: 2) {
                                selectedID = photo.id
                                previewing = true
                            }
                            .onTapGesture {
                                selectedID = photo.id
                                gridFocused = true
                            }
                            .contextMenu { contextMenu(for: photo, in: session) }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($gridFocused)
                .onKeyPress(.leftArrow) { move(-1, in: photos, proxy: proxy) }
                .onKeyPress(.rightArrow) { move(1, in: photos, proxy: proxy) }
                .onKeyPress(.upArrow) { move(-columns, in: photos, proxy: proxy) }
                .onKeyPress(.downArrow) { move(columns, in: photos, proxy: proxy) }
                .onKeyPress(.space) {
                    guard selectedID != nil else { return .ignored }
                    previewing = true
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "pxuPXU")) { press in
                    handleVerdictKey(press.characters.lowercased(), photos: photos, proxy: proxy)
                }
                .onAppear {
                    columns = columnCount(for: geometry.size.width)
                    if selectedID == nil { selectedID = photos.first?.id }
                    gridFocused = true
                }
                .onChange(of: geometry.size.width) { columns = columnCount(for: geometry.size.width) }
                .onChange(of: cellSize) { columns = columnCount(for: geometry.size.width) }
            }
        }
    }

    private func columnCount(for width: Double) -> Int {
        max(1, Int((width - 40 + 14) / (cellSize + 14)))
    }

    private func move(_ offset: Int, in photos: [SessionPhoto], proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !photos.isEmpty else { return .ignored }
        let current = photos.firstIndex(where: { $0.id == selectedID }) ?? -1
        let next = min(max(current + offset, 0), photos.count - 1)
        selectedID = photos[next].id
        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(photos[next].id) }
        return .handled
    }

    private func handleVerdictKey(_ key: String, photos: [SessionPhoto], proxy: ScrollViewProxy) -> KeyPress.Result {
        guard let selectedID, let photo = photos.first(where: { $0.id == selectedID }) else { return .ignored }
        switch key {
        case "p": model.setVerdict(.keep, for: [photo.id], in: sessionID)
        case "x": model.setVerdict(.reject, for: [photo.id], in: sessionID)
        case "u": model.setVerdict(photo.decision?.verdict, for: [photo.id], in: sessionID)
        default: return .ignored
        }
        // Como no Lightroom: avança para a próxima foto depois de decidir.
        if key != "u" { _ = move(1, in: photos, proxy: proxy) }
        return .handled
    }

    @ViewBuilder
    private func contextMenu(for photo: SessionPhoto, in session: ImportSession) -> some View {
        Button("Manter") { model.setVerdict(.keep, for: [photo.id], in: sessionID) }
        Button("Rejeitar") { model.setVerdict(.reject, for: [photo.id], in: sessionID) }
        if photo.override != nil {
            Button("Voltar à decisão automática") { model.setVerdict(photo.decision?.verdict, for: [photo.id], in: sessionID) }
        }
        Divider()
        Button("Mostrar no Finder") { Finder.reveal(session.folderURL.appendingPathComponent(photo.id)) }
    }

    // MARK: - Barra de ferramentas

    @ToolbarContentBuilder
    private func toolbar(_ session: ImportSession) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 6) {
                Image(systemName: "photo").imageScale(.small)
                Slider(value: $cellSize, in: 120...360)
                    .frame(width: 110)
                    .controlSize(.small)
                Image(systemName: "photo").imageScale(.large)
            }
            .foregroundStyle(.secondary)
            .help("Tamanho das miniaturas")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("Mostrar no Finder") { Finder.reveal(session.folderURL) }
                if let export = session.exportFolderPath {
                    Button("Abrir pasta de exportação") { Finder.open(URL(fileURLWithPath: export)) }
                }
                Divider()
                Button("Aprender com minhas edições") { model.learn(fromSession: session.id) }
                    .disabled(session.status != .ready || model.learning != nil)
                Button("Refazer com o perfil atual") { model.reprocess(session.id) }
                    .disabled(session.status != .ready)
                Divider()
                Button("Remover da lista") { model.forgetSession(session.id) }
                    .disabled(progress?.isRunning == true)
            } label: {
                Label("Mais", systemImage: "ellipsis.circle")
            }

            Button {
                model.openInLightroom(session)
            } label: {
                Label("Abrir no Lightroom", systemImage: "arrow.up.forward.app")
            }
            .help("Abre o Lightroom e mostra a pasta do evento (o caminho fica copiado)")
            .disabled(session.status != .ready)

            Button {
                showInspector.toggle()
            } label: {
                Label("Inspetor", systemImage: "sidebar.right")
            }
        }
    }
}

// MARK: - Progresso

private struct ProgressPanel: View {
    @Environment(AppModel.self) private var model
    let sessionID: UUID
    let eventName: String
    let progress: JobProgress

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(tint)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(progress.title).font(.headline)
                        Spacer()
                        if let remaining = progress.remainingSeconds, progress.isRunning {
                            Text(Format.duration(remaining)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    if progress.isRunning {
                        ProgressView(value: progress.fraction)
                        Text(detail).font(.callout).foregroundStyle(.secondary)
                    }
                }
                if progress.isRunning {
                    Button("Cancelar") { model.cancelImport(sessionID) }
                }
            }
            .padding(16)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var symbol: String {
        switch progress.phase {
        case .scanning: return "magnifyingglass"
        case .copying: return "doc.on.doc"
        case .analyzing: return "sparkle.magnifyingglass"
        case .writing: return "square.and.pencil"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "xmark.circle"
        }
    }

    private var tint: Color {
        switch progress.phase {
        case .failed: return .orange
        case .cancelled: return .secondary
        default: return .accentColor
        }
    }

    private var detail: String {
        switch progress.phase {
        case .copying:
            return "\(Format.size(progress.bytesDone)) de \(Format.size(progress.bytesTotal)) · cada arquivo é conferido depois de copiado"
        case .analyzing:
            return "Nitidez, exposição, rostos e cenas parecidas — tudo neste Mac"
        case .writing:
            return "Gravando preset, ajustes e marcações nos arquivos XMP"
        default:
            return ""
        }
    }
}

private struct ReadyBanner: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    @AppStorage("hideReadyBanner") private var hidden = false

    var body: some View {
        if !hidden {
            HStack(spacing: 14) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Pronto para o Lightroom").font(.headline)
                    Text("Preset, ajustes e marcações já estão nos arquivos XMP. No Lightroom, abra esta pasta na aba Local; as rejeitadas aparecem marcadas. O que você mudar aqui é atualizado na hora.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button("Abrir no Lightroom") { model.openInLightroom(session) }
                    .buttonStyle(.borderedProminent)
                Button {
                    withAnimation { hidden = true }
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("Não mostrar de novo")
            }
            .padding(16)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

// MARK: - Filtros

private struct FilterBar: View {
    let session: ImportSession
    @Binding var filter: PhotoFilter

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(.all, title: "Todas", count: session.photos.count, symbol: "square.grid.2x2")
                chip(.kept, title: "Mantidas", count: session.keptCount, symbol: "checkmark.circle")
                chip(.rejected, title: "Rejeitadas", count: session.rejectedCount, symbol: "xmark.circle")
                Divider().frame(height: 18).padding(.horizontal, 4)
                ForEach(CullReason.allCases, id: \.self) { reason in
                    let count = session.count(of: reason)
                    if count > 0 {
                        chip(.reason(reason), title: reason.pluralLabel, count: count, symbol: reason.symbol)
                    }
                }
            }
        }
    }

    private func chip(_ value: PhotoFilter, title: String, count: Int, symbol: String) -> some View {
        let selected = filter == value
        return Button {
            withAnimation(.snappy) { filter = value }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(title)
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
            }
            .font(.callout.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary.opacity(0.6)), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Célula

private struct PhotoCell: View {
    let photo: SessionPhoto
    let thumbnail: URL
    let isSelected: Bool

    var body: some View {
        let rejected = photo.verdict == .reject
        VStack(alignment: .leading, spacing: 6) {
            ThumbnailImage(url: photo.analysis == nil ? nil : thumbnail)
                .aspectRatio(3 / 2, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .opacity(rejected ? 0.4 : 1)
                .overlay(alignment: .topLeading) {
                    if rejected {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .red)
                            .font(.title3)
                            .padding(6)
                    } else if photo.decision?.isSequencePick == true {
                        Image(systemName: "star.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .yellow)
                            .font(.title3)
                            .padding(6)
                            .help("Melhor foto da sequência")
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if photo.override != nil {
                        Image(systemName: "hand.raised.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accentColor)
                            .font(.title3)
                            .padding(6)
                            .help("Decisão sua")
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 3)
                }

            HStack(spacing: 4) {
                Text(photo.id)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                ForEach(photo.effectiveDecision?.allReasons ?? [], id: \.self) { reason in
                    Image(systemName: reason.symbol)
                        .font(.caption)
                        .foregroundStyle(photo.effectiveDecision?.rejectReasons.contains(reason) == true ? Color.red : Color.orange)
                        .help(reason.label)
                }
                if photo.error != nil {
                    Image(systemName: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
    }
}
