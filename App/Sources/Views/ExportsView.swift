import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// "Exportações": escolha uma pasta, e o app mostra as fotos que saíram mais de
/// uma vez. As cópias iguais já vêm marcadas; nas que têm alguma diferença,
/// você escolhe. Um botão manda tudo para o Lixo.
struct ExportsView: View {
    @Environment(AppModel.self) private var model

    private var review: ExportReview { model.exports }

    var body: some View {
        Group {
            switch review.stage {
            case .empty: start
            case .missing: missing
            case .onCard: onCard
            case let .reading(done, total):
                if review.groups.isEmpty { reading(done, total) } else { results }
            case .ready:
                if review.groups.isEmpty { allGood } else { results }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth(duration: 0.3), value: review.stage == .ready)
        .navigationTitle("Exportações")
        .toolbar {
            if review.folder != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("Trocar Pasta", systemImage: "folder") { model.chooseExportsFolder() }
                        .help("Conferir outra pasta")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Conferir de Novo", systemImage: "arrow.clockwise") { model.checkExports() }
                        .disabled(review.isReading)
                        .help("Olhar a pasta de novo")
                }
            }
        }
        .onAppear { model.checkExports() }
    }

    // MARK: - Sem resultado

    private var start: some View {
        ContentUnavailableView {
            Label("Confira uma exportação", systemImage: "square.on.square.dashed")
        } description: {
            Text("Escolha a pasta para onde o Lightroom exportou, com todas as entregas dentro. O app acha as fotos que saíram mais de uma vez, mesmo com outro nome ou em outra subpasta.")
        } actions: {
            Button("Escolher Pasta…") { model.chooseExportsFolder() }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
        }
    }

    private func reading(_ done: Int, _ total: Int) -> some View {
        VStack(spacing: 14) {
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .frame(maxWidth: 280)
                .accessibilityLabel("Conferindo as fotos")
            Text(total == 0 ? tr("Abrindo a pasta…") : tr("Conferindo \(Format.number(done)) de \(Format.photos(total))"))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(24)
    }

    private var allGood: some View {
        ContentUnavailableView {
            Label(review.photos == 0 ? "Nenhuma foto nesta pasta" : "Nenhuma foto repetida", systemImage: review.photos == 0 ? "folder" : "checkmark.seal")
        } description: {
            VStack(spacing: 6) {
                if review.photos == 0 {
                    Text("O app confere JPEG, TIFF, HEIC, PNG, AVIF e JPEG XL. Os RAW ficam de fora.")
                } else {
                    Text("\(review.checkedText) em “\(review.folderName)”")
                }
                notes
            }
        }
    }

    private var missing: some View {
        ContentUnavailableView {
            Label("Pasta não encontrada", systemImage: "folder.badge.questionmark")
        } description: {
            Text("“\(review.folderName)” não está no lugar. Se ela fica num disco externo, conecte o disco e confira de novo.")
        } actions: {
            Button("Escolher Outra Pasta…") { model.chooseExportsFolder() }
                .buttonStyle(.glass)
                .controlSize(.large)
        }
    }

    private var onCard: some View {
        ContentUnavailableView {
            Label("Esta pasta é de um cartão", systemImage: "sdcard")
        } description: {
            Text("O app nunca apaga nada do cartão da câmera. Escolha a pasta para onde o Lightroom exportou.")
        } actions: {
            Button("Escolher Outra Pasta…") { model.chooseExportsFolder() }
                .buttonStyle(.glass)
                .controlSize(.large)
        }
    }

    @ViewBuilder
    private var notes: some View {
        if let text = review.removedText { Text(text) }
        if let text = review.leftOutText { Text(text).foregroundStyle(Color.warningText) }
    }

    // MARK: - As repetidas

    private var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(review.checkedText) em “\(review.folderName)”")
                    notes
                }
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .padding(.bottom, 10)

                if !review.copies.isEmpty {
                    SectionTitle(title: "Repetidas", detail: "A mesma foto, com a mesma edição. Fica a que foi exportada primeiro.")
                    grid(review.copies)
                        .padding(.bottom, 22)
                }
                if !review.questions.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .lastTextBaseline, spacing: 16) {
                            questionsTitle.fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 0)
                            questionsButton
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            questionsTitle
                            questionsButton
                        }
                    }
                    grid(review.questions)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .safeAreaBar(edge: .bottom, spacing: 0) { footer }
    }

    private var questionsTitle: some View {
        SectionTitle(title: "Para você escolher", detail: "A mesma foto, com alguma diferença. Clique nas que não quer.")
    }

    private var questionsButton: some View {
        Button(review.keepsSuggested ? "Ficar com Todas" : "Ficar Só com as Sugeridas") {
            withAnimation(.smooth(duration: 0.2)) {
                if review.keepsSuggested { model.exports.keepAll() } else { model.exports.keepSuggested() }
            }
        }
        .buttonStyle(.glass)
        .fixedSize()
        .help("Entre edições, a sugerida é a última exportada; entre tamanhos, a maior")
    }

    private func grid(_ groups: [ExportGroup]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 244, maximum: 460), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
            ForEach(groups) { ExportGroupCard(group: $0) }
        }
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                leavingText
                Spacer(minLength: 12)
                trashButton
            }
            VStack(alignment: .trailing, spacing: 8) {
                leavingText
                trashButton
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .controlSize(.large)
        .padding(.horizontal, 28)
        .padding(.vertical, 14)
    }

    private var leavingText: some View {
        Text(review.leavingText)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .contentTransition(.numericText())
    }

    private var trashButton: some View {
        Button("Mover para o Lixo", systemImage: "trash") { Task { await model.trashExports() } }
            .buttonStyle(.glassProminent)
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(review.leaving.isEmpty || review.stage != .ready || model.isTrashingExports)
            .help("As fotos marcadas vão para o Lixo do Mac, e ⌘Z traz de volta")
    }
}

private struct SectionTitle: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.title2.weight(.semibold))
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Uma foto e todas as vezes que ela foi exportada.
private struct ExportGroupCard: View {
    @Environment(AppModel.self) private var model
    let group: ExportGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title)
                    .font(.headline)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(group.reason)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2), spacing: 14) {
                ForEach(group.photos) { photo in
                    ExportTile(photo: photo, group: group, leaves: model.exports.leaves(photo.path, in: group))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Uma das vezes: clique para tirar ou deixar.
private struct ExportTile: View {
    @Environment(AppModel.self) private var model
    let photo: ExportedPhoto
    let group: ExportGroup
    let leaves: Bool

    private var url: URL? { model.exports.folder?.file(photo.path) }

    /// Onde ela está ("Entrega 2").
    private var place: String { photo.folder.isEmpty ? model.exports.folderName : photo.folder }

    private var hint: String? {
        guard photo.path == group.suggested else { return nil }
        switch group.question {
        case .edits: return tr("Mais nova")
        case .sizes: return tr("Maior")
        case .lookalikes, nil: return nil
        }
    }

    var body: some View {
        Button(action: toggle) {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .overlay { ExportThumbnail(url: url, version: photo.modifiedAt).opacity(leaves ? 0.4 : 1) }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(alignment: .topTrailing) { mark }
                    .overlay(alignment: .bottomLeading) {
                        if let hint {
                            Text(hint)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.55), in: Capsule())
                                .padding(7)
                        }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(photo.name)
                        .font(.subheadline.weight(.medium))
                        .strikethrough(leaves)
                    Text(place)
                    Text(photo.sizeText)
                    Text(Format.momentTitle(photo.createdAt))
                }
                .font(.caption)
                .foregroundStyle(leaves ? .tertiary : .secondary)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Ficar Só com Esta", systemImage: "checkmark.circle") { model.exports.keepOnly(photo.path, in: group) }
            Divider()
            if let url {
                Button("Abrir", systemImage: "arrow.up.forward.square") { Finder.open(url) }
                Button("Mostrar no Finder", systemImage: "folder") { Finder.reveal(url) }
            }
        }
        .help(leaves ? "Vai para o Lixo. Clique para deixar na pasta." : "Fica na pasta. Clique para tirar.")
        .accessibilityLabel("\(photo.name), \(place)")
        .accessibilityValue(leaves ? "Vai para o Lixo" : "Fica na pasta")
    }

    private var mark: some View {
        Image(systemName: leaves ? "trash" : "checkmark")
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(leaves ? Color.rejectFill : Color.keepFill, in: Circle())
            .padding(7)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityHidden(true)
    }

    private func toggle() {
        withAnimation(.easeOut(duration: 0.15)) {
            // Uma sempre fica.
            if !model.exports.toggle(photo.path, in: group) { NSSound.beep() }
        }
    }
}

/// A foto exportada, lida do próprio arquivo num tamanho pequeno.
private struct ExportThumbnail: View {
    let url: URL?
    /// Um arquivo trocado por outro com o mesmo nome tem outra imagem.
    let version: Date
    @State private var image: NSImage?

    @MainActor private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 400
        return cache
    }()

    private var key: String { "\(url?.path ?? "")|\(version.timeIntervalSinceReferenceDate)" }

    var body: some View {
        ZStack {
            Rectangle().fill(.fill.tertiary)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .transition(.opacity)
            }
        }
        .accessibilityHidden(true)
        .task(id: key) {
            if let cached = Self.cache.object(forKey: key as NSString) {
                image = cached
                return
            }
            guard let url else { return }
            let loaded = await Task.detached(priority: .userInitiated) {
                PhotoAnalyzer.exportThumbnail(of: url, maxSize: 560).map { NSImage(cgImage: $0, size: .zero) }
            }.value
            guard let loaded, !Task.isCancelled else { return }
            Self.cache.setObject(loaded, forKey: key as NSString)
            withAnimation(.easeOut(duration: 0.15)) { image = loaded }
        }
    }
}

extension AppModel {
    /// Pergunta qual pasta conferir.
    func chooseExportsFolder() {
        let start = preferences.exportCheckFolder ?? preferences.exportRoot
        guard let folder = Finder.chooseFolder(title: tr("Qual pasta conferir?"), message: tr("Escolha a pasta para onde o Lightroom exportou. As subpastas entram juntas."), startingAt: start).first else { return }
        checkExports(in: folder)
    }
}
