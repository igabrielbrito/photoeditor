import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// A seleção do evento, parte por parte, antes de editar: o que falta em cima
/// e, embaixo, as escolhidas de cada parte. "Adicionar Mais…" mostra todas as
/// fotos daquela parte.
struct SelectionBoardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let session: ImportSession
    let screen: EventScreen
    let bottomSpace: Double

    @AppStorage(ThumbnailZoom.key) private var cellSize: Double = ThumbnailZoom.defaultSize
    @State private var board: SelectionBoard?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                EventNotices(session: session, screen: screen)
                if let board {
                    kind
                    CoverageCard(coverage: board.coverage, kind: board.kind, knowsPeople: board.knowsPeople)
                    ForEach(board.sections) { part($0) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, bottomSpace)
        }
        .overlay {
            if board == nil { ProgressView("Separando as fotos…") }
        }
        .task(id: SelectionBoard.revision(of: session)) {
            let session = session
            let fresh = await Task.detached(priority: .userInitiated) { SelectionBoard(session) }.value
            guard !Task.isCancelled else { return }
            withAnimation(board == nil ? nil : .smooth(duration: 0.3)) { board = fresh }
            if Demo.opensPart, let section = fresh.sections.first(where: { $0.id == .speaker }) {
                Demo.opensPart = false
                screen.sheet = .part(section)
            }
        }
    }

    private var kind: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Format.photos(session.summary.kept)) na seleção")
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(session.summary.kept)))
                Text("Ponha ou tire o que quiser. Só as escolhidas são editadas, e nenhuma foto sai da pasta.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) { KindPicker(session: session) }
                .labelsHidden()
                .fixedSize()
        }
    }

    private func part(_ section: SelectionBoard.Section) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Label(section.part.category.label, systemImage: section.part.category.symbol)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("\(Format.number(section.chosen.count)) de \(Format.number(section.all.count))")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if let state = section.part.stateText {
                    Text(state)
                        .font(.subheadline)
                        .foregroundStyle(Color.warningText)
                }
                Spacer(minLength: 8)
                Button("Adicionar Mais…") { screen.sheet = .part(section) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .disabled(section.all.isEmpty)
                    .help("Ver todas as fotos desta parte, para pôr ou tirar")
            }
            if !section.chosen.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: cellSize, maximum: cellSize * 1.5), spacing: 12)], spacing: 12) {
                    ForEach(section.chosen, id: \.self) { id in
                        ChosenCell(
                            thumbnail: model.place.thumbnails(for: session.id).file(id + ".jpg"),
                            name: (id as NSString).deletingPathExtension,
                            open: { open(id) },
                            remove: { model.choose(false, [id], in: session.id) }
                        )
                    }
                }
            }
        }
    }

    /// A foto grande, com todas as escolhidas.
    private func open(_ id: String) {
        model.requestReview(session.id, scope: .kept, startID: id)
        openWindow(id: "review", value: session.id)
    }
}

/// O tipo do evento e o tamanho da prévia, com o resultado nas fotos.
struct KindPicker: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession

    var body: some View {
        Group {
            Picker("Tipo do evento", selection: Binding(get: { session.kind }, set: { kind in
                if let kind { model.setKind(kind, size: nil, of: session.id) }
            })) {
                if session.kind == nil { Text("Sem tipo").tag(EventKind?.none) }
                ForEach(EventKind.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
            }
            if session.choosesFirst == true {
                Picker("Tamanho da prévia", selection: Binding(get: { session.previewSize ?? session.eventKind.previewSize }, set: { size in
                    model.setKind(session.eventKind, size: size, of: session.id)
                })) {
                    ForEach(PreviewSize.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .help("Quantas das fotos boas entram na prévia")
            }
        }
        .disabled(session.isConcluded)
    }
}

/// Uma escolhida. Um clique abre a foto grande; com o mouse em cima, dá para tirar.
private struct ChosenCell: View {
    let thumbnail: URL
    let name: String
    let open: () -> Void
    let remove: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            Color.clear
                .aspectRatio(3 / 2, contentMode: .fit)
                .overlay { ThumbnailImage(url: thumbnail) }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if isHovered {
                Button("Tirar da Seleção", systemImage: "xmark", action: remove)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.small)
                    .padding(6)
                    .help("Tirar da seleção")
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Ver em Tamanho Grande", systemImage: "arrow.up.left.and.arrow.down.right", action: open)
            Button("Tirar da Seleção", systemImage: "xmark", action: remove)
        }
        .accessibilityLabel(name)
        .accessibilityAction(named: "Tirar da seleção", remove)
    }
}

// MARK: - Uma parte

/// Todas as fotos de uma parte do evento: um clique põe ou tira da seleção.
struct PartSheet: View {
    private enum Show: Hashable { case all, chosen, left }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession
    let section: SelectionBoard.Section
    @State private var show = Show.all
    /// As que o filtro mostra. Uma que você marca agora não some da frente.
    @State private var shown: [String] = []

    /// O evento como está agora (a folha continua aberta enquanto você escolhe).
    private var current: ImportSession { model.session(session.id) ?? session }

    var body: some View {
        let members = Set(section.all)
        let photos = Dictionary(current.photos.filter { members.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let chosen = photos.values.filter { $0.verdict == .keep }.count
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 250), spacing: 12)], spacing: 14) {
                ForEach(shown, id: \.self) { id in
                    if let photo = photos[id] {
                        PartCell(photo: PartCell.Content(photo), thumbnail: model.place.thumbnails(for: session.id).file(id + ".jpg")) {
                            model.choose(photo.verdict != .keep, [id], in: session.id)
                        }
                    }
                }
            }
            .padding(20)
        }
        .overlay {
            if shown.isEmpty { ContentUnavailableView("Nenhuma foto aqui", systemImage: section.part.category.symbol) }
        }
        .safeAreaBar(edge: .top, spacing: 0) { header(chosen) }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            HStack {
                Text("Clique numa foto para pôr ou tirar.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Pronto") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .sheetFooter(top: 14)
        }
        .frame(width: 900, height: ScreenRoom.sheet(760))
        .onChange(of: show, initial: true) { _, show in
            shown = section.all.filter { id in
                switch show {
                case .all: return true
                case .chosen: return photos[id]?.verdict == .keep
                case .left: return photos[id]?.verdict != .keep
                }
            }
        }
    }

    private func header(_ chosen: Int) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Label(section.part.category.label, systemImage: section.part.category.symbol)
                    .font(.title2.weight(.semibold))
                Text("\(Format.number(chosen)) de \(Format.photos(section.all.count)) na seleção")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(chosen)))
            }
            Spacer(minLength: 12)
            Picker("Mostrar", selection: $show) {
                Text("Todas").tag(Show.all)
                Text("Escolhidas").tag(Show.chosen)
                Text("De fora").tag(Show.left)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }
}

private struct PartCell: View {
    /// Só o que a célula mostra.
    struct Content: Equatable {
        let name: String
        let note: String?
        let isChosen: Bool

        init(_ photo: SessionPhoto) {
            name = photo.baseName
            note = photo.note
            isChosen = photo.verdict == .keep
        }
    }

    let photo: Content
    let thumbnail: URL
    let toggle: () -> Void
    @Environment(\.appearsActive) private var appearsActive

    private var color: Color { appearsActive ? .accentColor : .secondary }

    var body: some View {
        Button(action: toggle) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .overlay { ThumbnailImage(url: thumbnail) }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .opacity(photo.isChosen ? 1 : 0.6)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(photo.isChosen ? color : Color.clear, lineWidth: 3)
                    }
                    .overlay(alignment: .topLeading) {
                        if photo.isChosen { PhotoBadge(symbol: "checkmark", foreground: .white, background: color) }
                    }
                HStack(spacing: 6) {
                    Text(photo.name).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let note = photo.note { Text(note).layoutPriority(1) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(photo.name)
        .accessibilityAddTraits(photo.isChosen ? [.isImage, .isSelected] : .isImage)
    }
}

// MARK: - O que falta

/// O que o evento precisa ter e o recado para quem está fotografando.
struct CoverageCard: View {
    let coverage: EventCoverage
    let kind: EventKind
    let knowsPeople: Bool
    @State private var hasCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Label(title, systemImage: coverage.isComplete ? "checkmark.circle.fill" : "checklist")
                    .font(.headline)
                Spacer(minLength: 8)
                if kind.hasBriefing, !coverage.tips.isEmpty {
                    Button(hasCopied ? "Copiado" : "Copiar Recado", systemImage: hasCopied ? "checkmark" : "document.on.document", action: copy)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .help("Copia o texto para mandar a quem está fotografando")
                }
            }
            if kind.hasBriefing {
                ForEach(coverage.tips, id: \.self) { line($0.text, symbol: $0.symbol) }
            } else {
                ForEach(coverage.missing) { part in
                    line(tr("\(part.category.label): \((part.stateText ?? "").lowercased())"), symbol: part.category.symbol)
                }
            }
            if !kind.checks.isEmpty {
                // O app não sabe quem é quem: isto só você confere.
                Text("Confira você:")
                    .font(.subheadline.weight(.semibold))
                ForEach(kind.checks, id: \.self) { line($0.text, symbol: "circle.dashed") }
            }
            if kind.needsEveryone {
                Text(knowsPeople
                     ? "Cada pessoa que o app reconheceu tem pelo menos uma foto na seleção. Rostos muito pequenos ou de costas ficam de fora dessa conta."
                     : "O app não conseguiu separar bem as pessoas deste evento. Confira se todo mundo tem foto.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var title: String {
        if kind.hasBriefing, !coverage.tips.isEmpty { return tr("Para dizer ao fotógrafo") }
        return coverage.isComplete ? tr("Nada faltando neste evento") : tr("O que falta neste evento")
    }

    private func line(_ text: String, symbol: String) -> some View {
        Label {
            Text(text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 22)
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(coverage.briefing, forType: .string)
        hasCopied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            hasCopied = false
        }
    }
}

/// "O que Falta…", a partir de qualquer evento com tipo.
struct CoverageSheet: View {
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession
    @State private var board: SelectionBoard?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                if let board {
                    VStack(alignment: .leading, spacing: 18) {
                        CoverageCard(coverage: board.coverage, kind: board.kind, knowsPeople: board.knowsPeople)
                        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
                            ForEach(board.coverage.parts) { row($0) }
                        }
                        .padding(.horizontal, 16)
                    }
                    .padding(20)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            HStack {
                Spacer()
                Button("Fechar") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .sheetFooter()
        }
        .frame(width: 560, height: ScreenRoom.sheet(620))
        .task {
            let session = session
            board = await Task.detached(priority: .userInitiated) { SelectionBoard(session) }.value
        }
    }

    private func row(_ part: EventCoverage.Part) -> some View {
        GridRow {
            Image(systemName: part.state == .ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(part.state == .ok ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.warningText))
            Text(part.category.label)
            Text(part.stateText ?? tr("\(Format.number(part.chosen)) de \(Format.number(part.total))"))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Perfil a partir do evento

/// "Criar Perfil a Partir do Evento…": só falta o nome.
struct EventProfileSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession
    @State private var name = ""

    var body: some View {
        let old = model.profile(session.profileID)?.name ?? ""
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                SymbolTile(symbol: "person.crop.rectangle.badge.plus", size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Criar Perfil a Partir do Evento")
                        .font(.title2.weight(.semibold))
                    Text("Ele começa com tudo o que o \(old) sabe, mais o que você editou e escolheu neste evento.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 24)
            .padding(.horizontal, 28)
            Form {
                Section {
                    TextField("Nome", text: $name, prompt: Text(model.suggestedProfileName(from: session.id)))
                } footer: {
                    Text("Este evento passa a usar o perfil novo, e as próximas fotos dele também. O \(old) continua como estava, sem aprender com este evento.")
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .scrollContentBackground(.hidden)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Criar Perfil") {
                    dismiss()
                    model.createProfile(named: name, from: session.id)
                }
                .keyboardShortcut(.defaultAction)
            }
            .sheetFooter()
        }
        .frame(width: 480)
    }
}
