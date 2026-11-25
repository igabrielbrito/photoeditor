import AppKit
import PhotoEditorCore
import SwiftUI

/// Procura e instala a versão nova do app.
struct UpdateSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var updater: Updater { model.updater }
    private var importing: Bool { model.jobs.values.contains(where: \.isRunning) || model.learning != nil || model.training != nil }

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
            HStack {
                Spacer()
                buttons
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    private var title: String {
        switch updater.state {
        case .idle, .checking: return "Procurando atualizações…"
        case .upToDate: return "O app está atualizado"
        case let .available(release): return "\(AppInfo.displayName) \(release.version) disponível"
        case .downloading: return "Baixando a versão nova…"
        case .installing: return "Instalando…"
        case .failed: return "Não foi possível atualizar"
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
            Text("Build \(release.build). Você está com a \(AppInfo.versionDescription).")
                .foregroundStyle(.secondary)
            Text("O app fecha, troca de versão e abre de novo sozinho. Perfis, eventos e exemplos continuam como estão.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if importing {
                Label("Espere a importação ou o treino terminar.", systemImage: "hourglass")
                    .foregroundStyle(.orange)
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
            .disabled(importing)
        case .downloading, .installing:
            EmptyView()
        case .failed:
            Button("Fechar") { dismiss() }
                .keyboardShortcut(.cancelAction)
            switch updater.failure {
            case .needsToken?, .badToken?, .tokenNoAccess?:
                Button("Página de Downloads") { updater.openDownloadsPage() }
                SettingsLink {
                    Text("Abrir Ajustes…")
                }
                .keyboardShortcut(.defaultAction)
            case .blocked?:
                Button("Abrir Ajustes do Sistema") { updater.openPermissionSettings() }
                Button("Tentar de Novo") {
                    Task { await updater.check(userInitiated: true) }
                }
                .keyboardShortcut(.defaultAction)
            default:
                Button("Tentar de Novo") {
                    Task { await updater.check(userInitiated: true) }
                }
                .keyboardShortcut(.defaultAction)
            }
        default:
            Button("OK") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
    }
}
