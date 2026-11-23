import PhotoEditorCore
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model

    private var recent: [ImportSession] { Array(model.sessions.prefix(12)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if model.cards.isEmpty {
                    EmptyCardState()
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionTitle(model.cards.count == 1 ? "Cartão conectado" : "Cartões conectados")
                        ForEach(model.cards) { card in
                            CardTile(card: card)
                        }
                    }
                }

                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionTitle("Recentes")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 320), spacing: 18)], spacing: 18) {
                            ForEach(recent) { session in
                                SessionTile(session: session, progress: model.jobs[session.id])
                            }
                        }
                    }
                }
            }
            .padding(32)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Início")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.requestImportFromFolder()
                } label: {
                    Label("Importar pasta", systemImage: "folder.badge.plus")
                }
                .help("Processar fotos que já estão no Mac (⇧⌘I)")
            }
        }
    }
}

struct SectionTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.title3.weight(.semibold))
    }
}

private struct EmptyCardState: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("Conecte um cartão", systemImage: "sdcard")
        } description: {
            Text("Quando o cartão da câmera for conectado, ele aparece aqui pronto para importar. Você também pode processar uma pasta que já está no Mac.")
        } actions: {
            Button("Escolher pasta…") { model.requestImportFromFolder() }
        }
        .frame(maxWidth: .infinity, minHeight: 300)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private struct CardTile: View {
    @Environment(AppModel.self) private var model
    let card: CameraCard

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.accentColor.gradient)
                Image(systemName: "sdcard.fill")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(.white)
            }
            .frame(width: 72, height: 72)

            VStack(alignment: .leading, spacing: 5) {
                Text(card.name)
                    .font(.title2.weight(.semibold))
                if let count = card.photoCount {
                    Text(summary(count: count))
                        .foregroundStyle(.secondary)
                    if card.previouslyImportedCount > 0 {
                        Label(previousSummary, systemImage: "clock.arrow.circlepath")
                            .font(.callout)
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

            Button {
                model.eject(card)
            } label: {
                Image(systemName: "eject")
            }
            .buttonStyle(.borderless)
            .controlSize(.large)
            .help("Ejetar \(card.name)")

            Button {
                model.requestImport(card: card)
            } label: {
                Text("Importar…")
                    .frame(minWidth: 90)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(card.photoCount == 0)
        }
        .padding(20)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.separator.opacity(0.6)))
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

private struct SessionTile: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let progress: JobProgress?

    private var cover: URL? {
        let photo = session.photos.first(where: { $0.decision?.isSequencePick == true || $0.decision?.isHighlight == true })
            ?? session.photos.first(where: { $0.verdict == .keep && $0.analysis != nil })
        guard let photo else { return nil }
        return AppInfo.thumbnailsDirectory(for: session.id).appendingPathComponent(photo.id + ".jpg")
    }

    var body: some View {
        Button {
            model.selection = .session(session.id)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ThumbnailImage(url: cover, contentMode: .fill)
                    .frame(height: 150)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .overlay(alignment: .bottomLeading) {
                        if let progress, progress.isRunning {
                            ProgressView(value: progress.fraction)
                                .progressViewStyle(.linear)
                                .tint(.white)
                                .padding(10)
                        }
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.eventName.isEmpty ? "Sem nome" : session.eventName)
                        .font(.headline)
                        .lineLimit(1)
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(12)
            }
            .background(.background.secondary)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator.opacity(0.6)))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var detail: String {
        if let progress, progress.isRunning { return progress.title }
        if session.status == .failed { return "Importação interrompida" }
        return "\(Format.shortDay(session.eventDate)) · \(session.keptCount) mantidas · \(session.rejectedCount) rejeitadas"
    }
}
