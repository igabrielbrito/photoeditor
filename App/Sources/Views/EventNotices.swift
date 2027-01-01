import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// Os avisos do evento: o mais importante numa linha, os outros atrás de
/// "Mais 2 avisos". As fotos continuam em primeiro lugar.
struct EventNotices: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let screen: EventScreen
    @State private var showsAll = false

    var body: some View {
        let notices = model.notices(for: session)
        if let first = notices.first {
            VStack(spacing: 0) {
                NoticeLine(notice: first, session: session, screen: screen, hidden: notices.count - 1, showsAll: $showsAll)
                if showsAll {
                    ForEach(notices.dropFirst()) { notice in
                        Divider().padding(.leading, 44)
                        NoticeLine(notice: notice, session: session, screen: screen, hidden: 0, showsAll: $showsAll)
                    }
                }
            }
            .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .animation(.smooth(duration: 0.25), value: showsAll)
            .animation(.smooth(duration: 0.25), value: notices.map(\.id))
        }
    }
}

private struct NoticeLine: View {
    @Environment(AppModel.self) private var model
    let notice: EventNotice
    let session: ImportSession
    let screen: EventScreen
    /// Quantos avisos estão escondidos atrás deste.
    let hidden: Int
    @Binding var showsAll: Bool
    @State private var showingFiles = false

    var body: some View {
        // Sem espaço para o texto ao lado, os botões vão para baixo dele.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                symbol
                text.frame(minWidth: 200, idealWidth: 200, maxWidth: .infinity, alignment: .leading)
                buttons.fixedSize()
            }
            HStack(alignment: .top, spacing: 10) {
                symbol
                VStack(alignment: .leading, spacing: 6) {
                    text.frame(maxWidth: .infinity, alignment: .leading)
                    buttons
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    private var symbol: some View {
        Group {
            if notice.isWorking {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: notice.symbol)
                    .foregroundStyle(.tint)
            }
        }
        .frame(width: 22)
        .accessibilityHidden(true)
    }

    private var text: some View {
        Text(notice.text)
            .fixedSize(horizontal: false, vertical: true)
            .help(notice.help)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if hidden > 0 {
                Button(showsAll ? "Mostrar Menos" : (hidden == 1 ? "Mais 1 aviso" : "Mais \(hidden) avisos")) { showsAll.toggle() }
                    .buttonStyle(.link)
                    .foregroundStyle(.secondary)
            }
            if let dismissal = notice.dismissal {
                Button(dismissal, action: dismiss)
                    .buttonStyle(.link)
            }
            if let action = notice.action {
                Button(action, action: perform)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .help(notice.help)
                    .popover(isPresented: $showingFiles, arrowEdge: .bottom) {
                        if case let .missingFiles(files) = notice {
                            MissingFilesList(files: files, copyAgain: model.canCopyAgain(session.id) ? { model.resume(session.id) } : nil)
                        }
                    }
            }
        }
        .lineLimit(1)
    }

    private func perform() {
        let id = session.id
        switch notice {
        case .openingLightroom, .downloading, .folderGone, .unfinishedCard: break
        case .clocks: screen.sheet = .clocks
        case .concluded: model.reopen(id)
        case .reopened: screen.sheet = .conclude
        case .reopeningLightroom: model.cancelLightroomReopen()
        case .stopped: model.resume(id)
        case .onCard: model.requestImport(folder: session.folderURL)
        case .criterion: model.applyCriterion(to: id)
        case .reopenLightroom: model.reopenLightroom(id)
        case .onlyInCloud: model.keepDownloaded(id)
        case .missingFiles: showingFiles = true
        case .failed: model.retryFailed(id)
        case .presetLens: model.fixPresetLens(id)
        case .lightroomEdits: model.learn(fromSession: id)
        case .lesson: screen.sheet = .lesson
        case .outdated: model.reanalyze(id)
        }
    }

    private func dismiss() {
        switch notice {
        case .criterion: model.dismissCriterion(session.id)
        case .missingFiles: model.dismissMissingFiles(session.id)
        case .unfinishedCard: model.dismissUnfinishedCards(session.id)
        case .clocks: model.acceptClocks(session.id)
        case let .reopened(version):
            let id = session.id
            Task { await model.returnToVersion(version.id, of: id) }
        default: break
        }
    }
}

/// Quais arquivos do cartão ficaram de fora, e por quê.
struct MissingFilesList: View {
    let files: [MissingFile]
    /// nil = o cartão não está conectado.
    let copyAgain: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(files.count == 1 ? "Não foi copiada" : "Não foram copiadas")
                .font(.headline)
            Text("As outras fotos estão no Mac. Antes de formatar o cartão, veja se dá para salvar estas de outro jeito.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(files) { file in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.name).textSelection(.enabled)
                            Text(file.reason)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 240)
            if let copyAgain {
                Button("Tentar de Novo", action: copyAgain)
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}
