import PhotoEditorCore
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model

    private var recent: [ImportSession] { Array(model.sessions.prefix(12)) }

    var body: some View {
        Group {
            if model.cards.isEmpty && recent.isEmpty {
                ContentUnavailableView {
                    Label("Conecte um cartão", systemImage: "sdcard")
                } description: {
                    Text("Quando o cartão da câmera for conectado, ele aparece aqui pronto para importar. Também dá para processar uma pasta que já está no Mac.")
                } actions: {
                    Button("Escolher Pasta…") { model.requestImportFromFolder() }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 36) {
                        cardsSection
                        if !recent.isEmpty { recentSection }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 24)
                    .frame(maxWidth: 1180, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle("Início")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Importar Pasta", systemImage: "folder.badge.plus") {
                    model.requestImportFromFolder()
                }
                .help("Processar fotos que já estão no Mac (⇧⌘I)")
            }
        }
    }

    // MARK: - Cartões

    @ViewBuilder
    private var cardsSection: some View {
        if model.cards.isEmpty {
            HStack(spacing: 14) {
                Image(systemName: "sdcard")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nenhum cartão conectado")
                        .font(.headline)
                    Text("Conecte o cartão da câmera para importar um novo evento.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Escolher Pasta…") { model.requestImportFromFolder() }
                    .buttonStyle(.glass)
            }
            .padding(18)
            .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(model.cards) { card in
                    CardRow(card: card)
                }
            }
        }
    }

    // MARK: - Recentes

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Recentes")
                .font(.title2.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 22, alignment: .top)], alignment: .leading, spacing: 26) {
                ForEach(recent) { session in
                    SessionTile(session: session, progress: model.jobs[session.id])
                }
            }
        }
    }
}

/// Um cartão conectado: o ponto de partida do fluxo.
private struct CardRow: View {
    @Environment(AppModel.self) private var model
    let card: CameraCard

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            Image(systemName: "sdcard.fill")
                .font(.largeTitle)
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(.tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(card.name)
                    .font(.title2.weight(.semibold))
                if let count = card.photoCount {
                    Text(summary(count: count))
                        .foregroundStyle(.secondary)
                    if card.previouslyImportedCount > 0 {
                        Label(previousSummary, systemImage: "clock.arrow.circlepath")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    }
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Lendo o cartão…").foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 16)

            Button("Ejetar", systemImage: "eject.fill") { model.eject(card) }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.extraLarge)
                .help("Ejetar \(card.name)")

            Button("Importar…") { model.requestImport(card: card) }
                .buttonStyle(.glassProminent)
                .controlSize(.extraLarge)
                .keyboardShortcut(.defaultAction)
                .disabled(card.photoCount == 0)
        }
        .padding(20)
        .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func summary(count: Int) -> String {
        guard count > 0 else { return "Nenhuma foto RAW" }
        var parts = [Format.photos(count)]
        if let bytes = card.totalBytes { parts.append(Format.size(bytes)) }
        if let newest = card.newestDate { parts.append("última foto \(Format.relative(newest))") }
        return parts.joined(separator: " · ")
    }

    private var previousSummary: String {
        let names = card.previouslyImported.prefix(2).map(\.eventName).joined(separator: ", ")
        return "\(Format.photos(card.previouslyImportedCount)) já importadas (\(names))"
    }
}

/// Evento recente, no estilo dos álbuns do app Fotos.
private struct SessionTile: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let progress: JobProgress?

    private var cover: URL? {
        let photo = session.photos.first(where: { $0.decision?.isSequencePick == true && $0.verdict == .keep })
            ?? session.photos.first(where: { $0.verdict == .keep && $0.analysis != nil })
        guard let photo else { return nil }
        return AppInfo.thumbnailsDirectory(for: session.id).appendingPathComponent(photo.id + ".jpg")
    }

    var body: some View {
        Button {
            model.selection = .session(session.id)
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                Color.clear
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .overlay { ThumbnailImage(url: cover, contentMode: .fill) }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .bottom) {
                        if let progress, progress.isRunning {
                            ProgressView(value: progress.fraction)
                                .padding(10)
                                .glassEffect(.regular, in: .rect(cornerRadius: 10))
                                .padding(10)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.eventName.isEmpty ? "Sem nome" : session.eventName)
                        .font(.headline)
                        .lineLimit(1)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Abrir no Lightroom", systemImage: "arrow.up.forward.app") { model.openInLightroom(session) }
                .disabled(session.status != .ready)
            Button("Mostrar no Finder", systemImage: "folder") { Finder.reveal(session.folderURL) }
        }
    }

    private var detail: String {
        if let progress, progress.isRunning { return progress.title }
        if session.status == .failed { return "Importação interrompida" }
        return "\(Format.shortDay(session.eventDate)) · \(session.keptCount) mantidas · \(session.rejectedCount) rejeitadas"
    }
}
