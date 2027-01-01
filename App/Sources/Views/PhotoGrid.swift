import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI
import TipKit

/// As fotos do evento. Dá para escolher várias (⇧, ⌘ e ⌘A) e manter ou
/// rejeitar todas de uma vez, com as teclas de `PhotoCommand`.
struct PhotoGrid: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    /// As que o filtro mostra.
    let photos: [SessionPhoto]
    let screen: EventScreen
    let bottomSpace: Double
    /// Abre a foto grande, com estas fotos.
    let open: ([String]) -> Void

    @AppStorage(ThumbnailZoom.key) private var cellSize: Double = ThumbnailZoom.defaultSize
    @State private var columns = 4
    @State private var pinchBase: Double?
    @FocusState private var isFocused: Bool

    private let keysTip = ReviewKeysTip()

    private var order: [String] { screen.order }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    EventNotices(session: session, screen: screen)
                    TipView(keysTip)
                        .tipBackground(.fill.quinary)
                    PhotoCells(photos: photos, columns: columns, thumbnails: model.place.thumbnails(for: session.id), screen: screen, cell: cell)
                        .equatable()
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(GridScroll.space)) } action: { grid = $0 }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, bottomSpace)
                .coordinateSpace(.named(GridScroll.space))
                .background { GridScrollFinder(scroll: screen.scroll).accessibilityHidden(true) }
            }
            .modifier(GridScrolling(scroll: screen.scroll))
            .onChange(of: GridSize(frame: grid, columns: columns, count: photos.count), initial: true) { _, size in
                screen.scroll.measured(GridScroll.Grid(frame: size.frame, columns: size.columns, count: size.count, spacing: PhotoCellsLayout.rowSpacing, below: bottomSpace)) {
                    screen.selection.current.flatMap { current in photos.firstIndex { $0.id == current } }
                }
            }
            .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { fit($0) }
            .onChange(of: cellSize) { fit(width) }
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onKeyPress(phases: [.down, .repeat]) { press($0, proxy: proxy) }
            .onCommand(#selector(NSResponder.selectAll(_:))) { screen.selection.selectAll(in: order) }
            .simultaneousGesture(pinch)
            .onAppear {
                if screen.selection.isEmpty, let first = photos.first { screen.selection.select(first.id) }
                isFocused = true
            }
            .background { SelectionFollower(screen: screen, proxy: proxy) }
        }
    }

    /// Guardada por cada célula até a foto mudar: aqui só entra o que não
    /// envelhece (a foto, o modelo e a tela, e não a lista de fotos).
    private func cell(_ photo: SessionPhoto, thumbnail: URL, isSelected: Bool) -> some View {
        PhotoCell(content: PhotoCell.Content(photo), thumbnail: thumbnail, isSelected: isSelected)
            .equatable()
            .onTapGesture { click(photo.id) }
            .simultaneousGesture(TapGesture(count: 2).onEnded { openFrom(photo.id) })
            .contextMenu { PhotoMenu(model: model, event: session.id, photo: photo, screen: screen, open: open) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(photo.spokenDescription)
            .accessibilityAddTraits(isSelected ? [.isImage, .isSelected] : .isImage)
            .accessibilityAction { click(photo.id) }
            .accessibilityActions { actions(for: photo) }
    }

    // MARK: - Tamanho

    @State private var width = 0.0
    /// Onde as células ficam no conteúdo.
    @State private var grid = CGRect.zero

    private struct GridSize: Equatable {
        let frame: CGRect
        let columns: Int
        let count: Int
    }

    private func fit(_ newWidth: Double) {
        width = newWidth
        guard width > 0 else { return }
        columns = max(1, Int((width - 40 + 14) / (cellSize + 14)))
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let base = pinchBase ?? cellSize
                pinchBase = base
                cellSize = ThumbnailZoom.clamp(base * value.magnification)
            }
            .onEnded { _ in pinchBase = nil }
    }

    // MARK: - Escolher

    private func click(_ id: String) {
        isFocused = true
        let keys = NSEvent.modifierFlags
        if keys.contains(.shift) {
            screen.selection.select(id, .extend, in: order)
        } else if keys.contains(.command) {
            screen.selection.select(id, .toggle, in: order)
        } else {
            screen.selection.select(id)
        }
    }

    private func openFrom(_ id: String) {
        if !screen.selection.contains(id) || screen.selection.count > 1 { screen.selection.select(id) }
        open(order)
    }

    // MARK: - Teclas

    private func press(_ press: KeyPress, proxy: ScrollViewProxy) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]), let key = PhotoCommand.Key(press) else { return .ignored }
        let extending = press.modifiers.contains(.shift)
        switch key {
        case .left: move(-1, extending: extending)
        case .right: move(1, extending: extending)
        case .up: move(-columns, extending: extending)
        case .down: move(columns, extending: extending)
        default:
            guard let command = PhotoCommand.command(for: key, in: .grid) else { return .ignored }
            // Segurar a tecla decide uma vez só.
            guard press.phase == .down else { return .handled }
            switch command {
            case .keep: decide(.keep)
            case .reject: decide(.reject)
            case .automatic: decide(nil)
            case .open:
                guard !screen.selection.isEmpty else { return .ignored }
                open(order)
            case .deselect:
                guard screen.selection.count > 1, let current = screen.selection.current else { return .ignored }
                screen.selection.select(current)
            default: return .ignored
            }
        }
        return .handled
    }

    private func move(_ offset: Int, extending: Bool) {
        screen.selection.move(by: offset, extending: extending, in: order)
    }

    /// Decide as escolhidas. Com uma só, passa para a próxima, como no Lightroom.
    private func decide(_ verdict: Verdict?) {
        let chosen = screen.selection.ordered(in: order)
        guard !chosen.isEmpty else { return }
        keysTip.invalidate(reason: .actionPerformed)
        model.edit(session.id) {
            model.setVerdict(verdict, for: chosen, in: session.id)
            guard verdict != nil, chosen.count == 1 else { return }
            // Se a foto saiu do filtro, a seguinte já é escolhida quando a grade muda.
            let decided = model.session(session.id)?.photos.first { $0.id == chosen[0] }
            if decided.map(screen.filter.matches) == true { move(1, extending: false) }
        }
    }

    // MARK: - Leitor de tela

    /// As mesmas ações para quem usa o leitor de tela.
    @ViewBuilder
    private func actions(for photo: SessionPhoto) -> some View {
        Button("Manter") { model.setVerdict(.keep, for: [photo.id], in: session.id) }
        Button("Rejeitar") { model.setVerdict(.reject, for: [photo.id], in: session.id) }
        if photo.override != nil {
            Button("Voltar à decisão do app") { model.setVerdict(nil, for: [photo.id], in: session.id) }
        }
        Button("Ver em tamanho grande") { openFrom(photo.id) }
    }
}

// MARK: - Menu da foto

/// O menu do botão direito: vale para todas as escolhidas, se a foto for uma
/// delas. Olha a escolha sozinho, para as células não dependerem dela.
private struct PhotoMenu: View {
    let model: AppModel
    let event: UUID
    let photo: SessionPhoto
    let screen: EventScreen
    let open: ([String]) -> Void

    var body: some View {
        let ids = screen.selection.including(photo.id, in: screen.order)
        let several = ids.count > 1
        Button(several ? "Manter \(Format.photos(ids.count))" : "Manter", systemImage: "checkmark.circle") { model.setVerdict(.keep, for: ids, in: event) }
        Button(several ? "Rejeitar \(Format.photos(ids.count))" : "Rejeitar", systemImage: "xmark.circle") { model.setVerdict(.reject, for: ids, in: event) }
        if several || photo.override != nil {
            Button(several ? "Voltar às Decisões do App" : "Voltar à Decisão do App", systemImage: "arrow.uturn.backward") { model.setVerdict(nil, for: ids, in: event) }
        }
        if several || photo.verdict == .keep {
            let isHighlight = !several && photo.isHighlight
            Button(isHighlight ? "Tirar Destaque" : "Marcar Destaque", systemImage: isHighlight ? "star.slash" : "star") { model.setHighlight(!isHighlight, for: ids, in: event) }
        }
        if !several, let alternatives = photo.plan?.alternatives, !alternatives.isEmpty {
            Menu("Usar Outra Versão", systemImage: "rectangle.2.swap") {
                ForEach(alternatives) { alternative in
                    Button(alternative.reason.label) { model.useAlternative(alternative.id, for: photo.id, in: event) }
                }
            }
        }
        Divider()
        Button(several ? "Revisar Só Estas" : "Ver em Tamanho Grande", systemImage: "arrow.up.left.and.arrow.down.right") {
            if !several { screen.selection.select(photo.id) }
            open(screen.order)
        }
        Button("Mostrar no Finder", systemImage: "folder") {
            guard let folder = model.session(event)?.folderURL else { return }
            Finder.reveal(ids.map { folder.file($0) })
        }
    }
}

// MARK: - Células

private enum PhotoCellsLayout {
    static let rowSpacing = 16.0
}

/// As células da grade. Só são conferidas quando as fotos mudam.
private struct PhotoCells<Cell: View>: View, Equatable {
    let photos: [SessionPhoto]
    let columns: Int
    let thumbnails: URL
    let screen: EventScreen
    let cell: (SessionPhoto, URL, Bool) -> Cell

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.columns == b.columns && a.thumbnails == b.thumbnails && a.photos == b.photos
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: columns), spacing: PhotoCellsLayout.rowSpacing) {
            ForEach(photos) { photo in
                GridPhoto(photo: photo, thumbnail: thumbnails.file(photo.id + ".jpg"), screen: screen, cell: cell)
                    .id(photo.id)
            }
        }
    }
}

/// Uma foto da grade. Andar só refaz a que era a escolhida e a nova.
private struct GridPhoto<Cell: View>: View {
    let photo: SessionPhoto
    let thumbnail: URL
    let screen: EventScreen
    let cell: (SessionPhoto, URL, Bool) -> Cell

    var body: some View {
        Drawn(photo: photo, thumbnail: thumbnail, isSelected: screen.selection.contains(photo.id), cell: cell)
            .equatable()
    }

    private struct Drawn: View, Equatable {
        let photo: SessionPhoto
        let thumbnail: URL
        let isSelected: Bool
        let cell: (SessionPhoto, URL, Bool) -> Cell

        nonisolated static func == (a: Self, b: Self) -> Bool {
            a.isSelected == b.isSelected && a.thumbnail == b.thumbnail && a.photo == b.photo
        }

        var body: some View { cell(photo, thumbnail, isSelected) }
    }
}

/// Rola até a foto escolhida. Fica à parte para a grade não ser refeita a cada
/// passo.
private struct SelectionFollower: View {
    let screen: EventScreen
    let proxy: ScrollViewProxy

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: screen.selection.current) { _, current in
                guard let current else { return }
                screen.scroll.letGo()
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(current) }
            }
    }
}

private struct PhotoCell: View, Equatable {
    /// Só o que a célula mostra (a foto inteira pesa para comparar).
    struct Content: Equatable {
        let name: String
        let note: String?
        let isRejected: Bool
        /// Boa, mas fora da prévia.
        let isLeftOut: Bool
        let isHighlight: Bool
        let isReviewed: Bool
        let isMonochrome: Bool

        init(_ photo: SessionPhoto) {
            name = photo.baseName
            note = photo.note
            isRejected = photo.verdict == .reject
            isLeftOut = isRejected && photo.decision?.rejectReasons == [.notChosen]
            isHighlight = photo.isHighlight
            isReviewed = photo.override != nil
            isMonochrome = !isRejected && photo.plan?.isMonochrome == true
        }
    }

    let content: Content
    let thumbnail: URL
    let isSelected: Bool
    @Environment(\.appearsActive) private var appearsActive

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.content == b.content && a.thumbnail == b.thumbnail && a.isSelected == b.isSelected
    }

    private var selectionColor: Color { appearsActive ? .accentColor : .secondary }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(3 / 2, contentMode: .fit)
                .overlay { ThumbnailImage(url: thumbnail) }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                // Sempre nas cores da câmera (a edição só aparece no Lightroom).
                .opacity(content.isRejected ? 0.5 : 1)
                .overlay(alignment: .topLeading) {
                    if content.isLeftOut {
                        EmptyView()
                    } else if content.isRejected {
                        PhotoBadge(symbol: "xmark", foreground: .white, background: .rejectFill)
                    } else if content.isHighlight {
                        PhotoBadge(symbol: "star.fill", foreground: .black.opacity(0.8), background: .yellow)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if content.isReviewed {
                        PhotoBadge(symbol: "checkmark", foreground: .white, background: .black.opacity(0.6))
                            .help("Revisada: mudar a seleção não muda esta foto")
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if content.isMonochrome { MonochromeTag() }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isSelected ? selectionColor : Color.clear, lineWidth: 3)
                }
            HStack(spacing: 6) {
                Text(content.name)
                    .foregroundStyle(isSelected ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if let note = content.note {
                    Text(note)
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                }
            }
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
    }
}

/// Marca redonda no canto da foto.
struct PhotoBadge: View {
    let symbol: String
    let foreground: Color
    let background: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.caption2.weight(.heavy))
            .foregroundStyle(foreground)
            .frame(width: 20, height: 20)
            .background(background, in: Circle())
            .padding(6)
    }
}
