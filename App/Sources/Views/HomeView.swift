import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    /// O evento em que você está escolhendo o que passa para o perfil.
    @State private var choosing: EventLesson?

    private var recent: [ImportSession] { Array(model.shown.prefix(12)) }

    /// O primeiro cartão que ainda tem o que importar fica com o botão em destaque.
    private var mainCard: CameraCard.ID? {
        model.cards.first { ($0.contents?.newPhotos ?? 1) > 0 }?.id
    }

    var body: some View {
        Group {
            if model.cards.isEmpty && recent.isEmpty && model.preparing == nil && model.setup == nil {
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
                        if let preparing = model.preparing, preparing.isShown {
                            PreparingRow(preparing: preparing)
                        }
                        if let setup = model.setup { SetupSection(setup: setup) }
                        cardsSection
                        // Uma pergunta por vez.
                        if let lesson = model.lessons.first {
                            LessonRow(lesson: lesson) { choosing = lesson }
                                .transition(.opacity)
                        }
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
        .sheet(item: $choosing) { LessonSheet(sessionID: $0.id) }
        .onAppear {
            guard Demo.opensLesson else { return }
            Demo.opensLesson = false
            choosing = model.lessons.first
        }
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
                    .accessibilityHidden(true)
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
                    CardRow(card: card, isMain: card.id == mainCard)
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

/// A primeira vez: de onde vêm os ajustes e onde ficam as fotos.
private struct SetupSection: View {
    @Environment(AppModel.self) private var model
    let setup: Setup

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Para começar")
                        .font(.title2.weight(.semibold))
                    Text("Quanto mais o app conhecer do seu jeito, melhor ele prepara as fotos. Dá para fazer agora ou depois, em Perfis.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button("Pronto") { withAnimation(.smooth) { model.finishSetup() } }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .help("Tira estes passos do Início")
            }
            VStack(spacing: 0) {
                ForEach(Setup.Step.allCases) { step in
                    if step != Setup.Step.allCases.first { Divider().padding(.leading, 56) }
                    row(step)
                }
            }
            .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func row(_ step: Setup.Step) -> some View {
        let isLearning = step == .examples && setup.learning != nil
        return HStack(spacing: 14) {
            Group {
                if isLearning {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: setup.isDone(step) ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(setup.isDone(step) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }
            }
            .frame(width: 26)
            .accessibilityLabel(setup.isDone(step) ? "Feito" : "Falta fazer")
            VStack(alignment: .leading, spacing: 2) {
                Text(setup.title(step))
                    .font(.headline)
                Text(setup.detail(step, folder: Finder.displayPath(model.preferences.destinationRoot)))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button(setup.action(step)) { perform(step) }
                .disabled(isLearning)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .accessibilityElement(children: .contain)
    }

    private func perform(_ step: Setup.Step) {
        switch step {
        case .presets:
            model.choosePresets(for: setup.profileID, startingAt: AppModel.lightroomPresetsFolder)
        case .examples:
            model.chooseExamples(for: setup.profileID)
        case .folder:
            guard let folder = Finder.chooseFolder(title: tr("Onde criar as pastas de evento?"), startingAt: model.preferences.destinationRoot).first else { return }
            model.preferences.destinationRootPath = folder.path
        }
    }
}

/// O que o app põe em ordem antes de abrir os seus eventos (uma vez só).
private struct PreparingRow: View {
    let preparing: Preparation

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(preparing.title)
                .font(.headline)
            if !preparing.isWaiting {
                ProgressView(value: Double(preparing.done), total: Double(max(preparing.total, 1)))
                    .accessibilityLabel(preparing.title)
            }
            Text(preparing.detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(18)
        .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Um cartão conectado: o ponto de partida do fluxo.
private struct CardRow: View {
    @Environment(AppModel.self) private var model
    let card: CameraCard
    let isMain: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            SymbolTile(symbol: "sdcard.fill")

            VStack(alignment: .leading, spacing: 4) {
                Text(card.name)
                    .font(.title2.weight(.semibold))
                if let contents = card.contents {
                    Text(summary(contents))
                        .foregroundStyle(.secondary)
                    if let previous = previousSummary(contents) {
                        Text(previous)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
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

            if isMain {
                Button("Importar…") { model.requestImport(card: card) }
                    .buttonStyle(.glassProminent)
                    .controlSize(.extraLarge)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Importar…") { model.requestImport(card: card) }
                    .buttonStyle(.glass)
                    .controlSize(.extraLarge)
                    .disabled(card.contents?.photos == 0)
            }
        }
        .padding(20)
        .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    /// O que ainda falta importar.
    private func summary(_ contents: SourceContents) -> String {
        guard contents.photos > 0 else { return tr("Nenhuma foto RAW") }
        guard contents.newPhotos > 0 else { return tr("Todas as \(Format.photos(contents.photos)) já foram importadas") }
        var parts = [Format.photos(contents.newPhotos) + (contents.importedPhotos > 0 ? tr(" para importar") : ""), Format.size(contents.newBytes)]
        if let newest = contents.lastDate { parts.append(tr("última foto \(Format.relative(newest))")) }
        return parts.joined(separator: " · ")
    }

    /// O que já foi importado, e para onde.
    private func previousSummary(_ contents: SourceContents) -> String? {
        guard contents.importedPhotos > 0 else { return nil }
        var names = contents.imported.prefix(2).map(\.eventName).joined(separator: ", ")
        if contents.imported.count > 2 { names += tr(" e mais \(contents.imported.count - 2)") }
        guard contents.newPhotos > 0 else { return names }
        return contents.importedPhotos == 1 ? tr("1 foto já está em \(names)") : tr("\(Format.photos(contents.importedPhotos)) já estão em \(names)")
    }
}

/// Evento recente, no estilo dos álbuns do app Fotos.
private struct SessionTile: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let progress: JobProgress?

    var body: some View {
        Button {
            model.selection = .session(session.id)
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                Color.clear
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .overlay { ThumbnailImage(url: model.cover(of: session), contentMode: .fill) }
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
                    Text(session.eventName.isEmpty ? tr("Sem nome") : session.eventName)
                        .font(.headline)
                        .lineLimit(1)
                    // Numa linha só, os números de um evento grande não cabem.
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Format.shortDay(session.eventDate))
                        HStack(spacing: 4) {
                            if session.isConcluded {
                                Image(systemName: "checkmark.seal.fill")
                                    .imageScale(.small)
                                    .accessibilityHidden(true)
                            }
                            Text(status)
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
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

    private var status: String {
        if let progress, progress.isRunning { return progress.title }
        return SessionStatusText.detail(session)
    }
}
