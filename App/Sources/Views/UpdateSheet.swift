import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// Procura e instala a versão nova do app.
struct UpdateSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var updater: Updater { model.updater }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                    content
                }
            }
            if case let .available(release) = updater.state, !release.notes.isEmpty {
                ReleaseNotesView(notes: release.notes)
            }
            HStack {
                if case let .available(release) = updater.state, let size = release.size {
                    Text(Format.size(Int64(size)))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                buttons
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private var title: String {
        switch updater.state {
        case .idle, .checking: return tr("Procurando atualizações…")
        case .upToDate: return tr("O app está atualizado")
        case let .available(release): return tr("\(AppInfo.displayName) \(release.version) disponível")
        case .downloading: return tr("Baixando a versão nova…")
        case .installing: return tr("Instalando…")
        case .failed: return tr("Não foi possível atualizar")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch updater.state {
        case .idle, .checking:
            ProgressView()
                .controlSize(.small)
        case .upToDate:
            Text("Você está com a versão \(AppInfo.versionDescription), a mais nova.")
                .foregroundStyle(.secondary)
        case let .available(release):
            Text("Build \(release.build). Você está com a \(AppInfo.versionDescription). O app instala e abre de novo sozinho; seus perfis e eventos continuam como estão.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.isWorking {
                Label("Espere a importação ou o treino terminar.", systemImage: "hourglass")
                    .foregroundStyle(.secondary)
            }
        case let .downloading(_, fraction):
            ProgressView(value: fraction)
                .frame(width: 300)
        case .installing:
            Text("O app vai fechar e abrir de novo em instantes.")
                .foregroundStyle(.secondary)
        case let .failed(message):
            Text(message)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch updater.state {
        case let .available(release):
            Button("Agora Não") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Instalar e Reabrir") {
                Task { await updater.install(release) }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(model.isWorking)
        case .downloading, .installing:
            EmptyView()
        case .failed:
            Button("Fechar") { dismiss() }
                .keyboardShortcut(.cancelAction)
            if updater.failure?.offersDownloadsPage == true {
                Button("Página de Downloads") { updater.openDownloadsPage() }
            } else if case .blocked? = updater.failure {
                Button("Abrir Ajustes do Sistema") { updater.openPermissionSettings() }
            }
            Button("Tentar de Novo") {
                Task { await updater.check(userInitiated: true) }
            }
            .keyboardShortcut(.defaultAction)
        default:
            Button("OK") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
    }
}

/// O que mudou na versão nova.
private struct ReleaseNotesView: View {
    let notes: [ReleaseNote]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("O que mudou")
                .font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(notes) { note in
                        VStack(alignment: .leading, spacing: 5) {
                            if !note.title.isEmpty {
                                Text(note.title)
                                    .font(.subheadline.weight(.semibold))
                            }
                            ForEach(Array(note.items.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text("•")
                                        .foregroundStyle(.secondary)
                                        .accessibilityHidden(true)
                                    Text(Self.styled(item))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .font(.subheadline)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .frame(maxHeight: 260)
            .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    /// O negrito do changelog (`**assim**`).
    private static func styled(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
