import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// Ajustes (⌘,): janela padrão do macOS com abas na barra de ferramentas.
struct SettingsView: View {
    enum Part { case general, review, analysis, folders, data, about }

    @State private var part = Demo.settingsTab ?? .general

    var body: some View {
        TabView(selection: $part) {
            Tab("Geral", systemImage: "gearshape", value: Part.general) { GeneralSettings() }
            Tab("Revisão", systemImage: "hand.draw", value: Part.review) { ReviewSettings() }
            Tab("Análise", systemImage: "sparkles", value: Part.analysis) { AnalysisSettings() }
            Tab("Pastas", systemImage: "folder", value: Part.folders) { FolderSettings() }
            Tab("Dados", systemImage: "externaldrive", value: Part.data) { DataSettings() }
            Tab("Sobre", systemImage: "info.circle", value: Part.about) { AboutSettings() }
        }
        .frame(width: 560)
    }
}

// MARK: - Geral

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var preferences
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchError: String?

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            Section("Cartões") {
                Toggle("Mostrar o app quando um cartão for conectado", isOn: $preferences.showWindowOnCard)
                Toggle(isOn: $preferences.ejectAfterImport) {
                    Text("Ejetar o cartão depois de copiar")
                    Text("Assim que a cópia estiver conferida: dá para tirar o cartão enquanto o app analisa.")
                }
            }
            Section("Neste Mac") {
                Toggle(isOn: $launchAtLogin) {
                    Text("Abrir ao iniciar sessão")
                    Text("O app fica esperando o cartão e usa pouquíssimos recursos.")
                }
                .onChange(of: launchAtLogin) { setLaunchAtLogin() }
                if let launchError {
                    Label(launchError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.warningText)
                }
                Toggle("Mostrar o ícone na barra de menus", isOn: $preferences.showMenuBarIcon)
            }
            Section {
                Toggle(isOn: $preferences.checkForUpdates) {
                    Text("Procurar atualizações automaticamente")
                    Text("Uma vez por dia, com internet. É o único acesso do app à internet, e só baixa o próprio app.")
                }
                LabeledContent("Versão", value: AppInfo.versionDescription)
                HStack(spacing: 10) {
                    Button("Verificar Agora") {
                        MainWindow.show()
                        Task { await model.updater.check(userInitiated: true) }
                    }
                    .disabled(model.updater.isBusy)
                    updateStatus
                }
            } header: {
                Text("Atualizações")
            } footer: {
                Text("A versão nova é instalada no lugar da atual e o app abre de novo. Perfis, eventos e exemplos continuam como estão.")
            }
            Section("Lightroom") {
                LabeledContent("Aplicativo") {
                    if Lightroom.isInstalled {
                        Text(Lightroom.name)
                    } else {
                        Label("Não encontrado", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Color.warningText)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func setLaunchAtLogin() {
        do {
            try LaunchAtLogin.set(launchAtLogin)
            launchError = nil
        } catch {
            launchError = error.localizedDescription
        }
    }

    /// Resultado da última verificação, ao lado do botão.
    @ViewBuilder
    private var updateStatus: some View {
        switch model.updater.state {
        case .checking:
            ProgressView()
                .controlSize(.small)
        case .upToDate:
            Text("Você está com a versão mais nova.")
                .foregroundStyle(.secondary)
        case let .available(release):
            Text("Versão \(release.version) (build \(release.build)) disponível.")
                .foregroundStyle(.secondary)
        case .downloading, .installing:
            Text("Instalando…")
                .foregroundStyle(.secondary)
        default:
            EmptyView()
        }
    }
}

// MARK: - Análise

private struct AnalysisSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var preferences
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            Section {
                Picker("Velocidade", selection: $preferences.analysisSpeed) {
                    ForEach(AnalysisSpeed.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Agora", value: "\(model.analysisPlan.label) · \(Format.photos(model.analysisPlan.concurrency)) ao mesmo tempo")
                Toggle(isOn: $preferences.quickAnalysis) {
                    Text("Começar os eventos com a análise rápida")
                    Text("Pula a pose das pessoas, o contorno do corpo e a nota estética. Dá para mudar em cada evento, ao importar.")
                }
            } header: {
                Text("Análise das fotos")
            } footer: {
                Text("Automática: máxima na tomada, equilibrada na bateria e econômica no Modo de Pouca Energia. A econômica demora mais, mas não esquenta o Mac.")
            }

            Section {
                Picker("Animação", selection: $preferences.analysisAnimation) {
                    ForEach(AnalysisAnimation.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Agora", value: glow)
                Toggle(isOn: $preferences.keepDisplayAwake) {
                    Text("Manter a tela acesa durante a análise")
                    Text("Só na tomada. O Mac nunca dorme no meio de uma importação.")
                }
                .disabled(preferences.analysisAnimation == .off)
                Button("Ver Prévia da Animação…") { openWindow(id: "analysis-preview") }
            } header: {
                Text("Brilho em volta da janela")
            } footer: {
                Text("A completa usa o brilho extra (HDR) das telas XDR: na tomada, no máximo e a 120 Hz; na bateria, um pouco menos e a 60 Hz. No Modo de Pouca Energia ou com “Reduzir movimento”, vira a simples. Na revisão, o verde e o vermelho de cada escolha aparecem sempre.")
            }
        }
        .formStyle(.grouped)
    }

    private var glow: String {
        let policy = model.glowPolicy
        guard policy.enabled else { return "Desligada" }
        var parts = [model.power.onAC ? "na tomada" : "na bateria", "\(policy.frameRate) Hz", policy.hdr ? "com HDR" : "sem HDR"]
        if model.power.lowPowerMode { parts.append("Modo de Pouca Energia") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Pastas

private struct FolderSettings: View {
    @Environment(Preferences.self) private var preferences

    var body: some View {
        Form {
            Section {
                LabeledContent("Pastas de evento") {
                    FolderButton(path: preferences.destinationRootPath) {
                        if let url = Finder.chooseFolder(title: "Onde criar as pastas de evento?", startingAt: preferences.destinationRoot).first {
                            preferences.destinationRootPath = url.path
                        }
                    }
                }
                if ICloud.contains(preferences.destinationRoot) {
                    LabeledContent {
                        Button("Usar Imagens › PhotoEditor") { preferences.destinationRootPath = Preferences.defaultDestination }
                    } label: {
                        Label("Esta pasta está no iCloud Drive", systemImage: "icloud")
                        Text("Com pouco espaço, o macOS deixa as fotos só na nuvem e o Lightroom fica esperando o download. Na importação, “Manter as fotos neste Mac” evita isso.")
                    }
                }
            } footer: {
                Text("O padrão é Imagens › PhotoEditor, fora do iCloud: o Lightroom sempre encontra as fotos, mesmo sem internet.")
            }
            Section {
                LabeledContent("Pastas de exportação") {
                    HStack {
                        FolderButton(path: preferences.exportRootPath ?? "Não definida") {
                            if let url = Finder.chooseFolder(title: "Onde criar as pastas de exportação?").first {
                                preferences.exportRootPath = url.path
                            }
                        }
                        if preferences.exportRootPath != nil {
                            Button("Limpar", systemImage: "xmark.circle.fill") { preferences.exportRootPath = nil }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                                .help("Não criar pastas de exportação")
                        }
                    }
                }
            } footer: {
                Text("Com o Google Drive para desktop, escolha a pasta compartilhada da equipe. O que você exportar do Lightroom para lá sobe sozinho.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Dados

/// O que o app aprendeu com você: cópias automáticas, exportar e trazer de volta.
private struct DataSettings: View {
    @Environment(AppModel.self) private var model
    @State private var info: StorageInfo?
    @State private var restoring: Restoring?

    /// Uma cópia escolhida, com os perfis que há nela.
    private struct Restoring: Identifiable {
        var url: URL
        var title: String
        var profiles: [String]
        var id: String { url.path }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Última cópia") {
                    if let info {
                        Text(info.backups.first.map { Format.relativeDay($0.date) } ?? "Ainda nenhuma")
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                if let info, !info.backups.isEmpty {
                    LabeledContent("Guardadas neste Mac", value: "\(info.backups.count == 1 ? "1 cópia" : "\(info.backups.count) cópias") · \(Format.size(info.backupBytes))")
                }
                LabeledContent("Restaurar uma cópia") {
                    Menu("Escolher…") {
                        ForEach(info?.backups ?? []) { backup in
                            Button(name(of: backup)) { prepare(backup.url, title: name(of: backup)) }
                        }
                        Divider()
                        Button("Uma Pasta Exportada…", action: chooseExported)
                    }
                    .fixedSize()
                }
            } header: {
                Text("Cópias de segurança")
            } footer: {
                Text("Uma por dia, dos perfis com presets, exemplos e revisões, e outra antes de cada mudança grande. As fotos não entram: elas ficam nas pastas dos eventos.")
            }

            Section {
                LabeledContent {
                    Button("Exportar Tudo…", action: export)
                } label: {
                    Text("Levar para outro Mac ou guardar fora")
                    Text("Salva numa pasta tudo o que o app aprendeu com você.")
                }
            }

            Section {
                LabeledContent {
                    Button("Salvar Diagnóstico…") { model.chooseWhereToSaveDiagnostics() }
                } label: {
                    Text("Se algo travar ou der errado")
                    Text("Um arquivo com o registro do app e as versões, para mandar a quem cuida do app. Não leva fotos nem nomes, e nada é enviado sozinho.")
                }
                LabeledContent("Dados do app") {
                    Button("Mostrar no Finder") { Finder.reveal(model.place.support) }
                }
            }
        }
        .formStyle(.grouped)
        .task { info = await model.storageInfo() }
        .confirmationDialog(
            restoring.map { "Restaurar \($0.title)?" } ?? "",
            isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
            presenting: restoring
        ) { item in
            Button("Restaurar") {
                MainWindow.show()
                model.restoreProfiles(from: item.url)
            }
        } message: { item in
            Text(item.profiles.isEmpty
                ? "Esta pasta não tem perfis do app."
                : "Volta ao que \(item.profiles.count == 1 ? "era o perfil" : "eram os perfis") \(item.profiles.formatted(.list(type: .and).locale(Format.portuguese))). Os de agora vão para uma cópia antes.")
        }
    }

    private func name(of backup: DataSafety.Backup) -> String {
        "\(Format.day(backup.date))\(backup.isKept ? " (antes de uma mudança)" : "")"
    }

    private func prepare(_ url: URL, title: String) {
        Task { restoring = Restoring(url: url, title: title, profiles: await model.profiles(in: url).map(\.name)) }
    }

    private func chooseExported() {
        guard let url = Finder.chooseFolder(title: "Restaurar", message: "Escolha uma pasta criada com “Exportar Tudo…”.", prompt: "Continuar").first else { return }
        prepare(url, title: "“\(url.lastPathComponent)”")
    }

    private func export() {
        guard let folder = Finder.chooseFolder(title: "Exportar tudo", message: "Escolha onde guardar a pasta com os seus perfis.", prompt: "Exportar").first else { return }
        MainWindow.show()
        model.exportData(to: folder)
    }
}

// MARK: - Sobre

private struct AboutSettings: View {
    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(AppInfo.displayName)
                            .font(.title2.weight(.semibold))
                        Text("Versão \(AppInfo.versionDescription)")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                LabeledContent("Canal", value: AppInfo.isDevelopmentBuild ? "Desenvolvimento" : "Produção")
            } footer: {
                Label("Tudo acontece neste Mac. Nenhuma foto sai do computador.", systemImage: "lock")
            }
        }
        .formStyle(.grouped)
    }
}
