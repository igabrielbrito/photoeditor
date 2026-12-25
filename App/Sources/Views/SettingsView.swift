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
            Tab("Geral", systemImage: "gearshape", value: Part.general) { page { GeneralSettings() } }
            Tab("Revisão", systemImage: "hand.draw", value: Part.review) { page { ReviewSettings() } }
            Tab("Análise", systemImage: "sparkles", value: Part.analysis) { page { AnalysisSettings() } }
            Tab("Pastas", systemImage: "folder", value: Part.folders) { page { FolderSettings() } }
            Tab("Dados", systemImage: "externaldrive", value: Part.data) { page { DataSettings() } }
            Tab("Sobre", systemImage: "info.circle", value: Part.about) { page { AboutSettings() } }
        }
        .frame(width: 560)
        // As capturas do CI pedem uma aba, e o macOS pode ter criado esta janela antes.
        .onAppear { part = Demo.settingsTab ?? part }
    }

    /// Como nos apps do macOS, a janela fica do tamanho de cada aba.
    private func page(@ViewBuilder _ content: () -> some View) -> some View {
        FittingHeight(limit: ScreenRoom.settings) { content() }
            .frame(width: 560)
    }
}

// MARK: - Geral

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var preferences
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchError: String?
    @State private var language = LanguageChoice.saved(for: AppInfo.bundleIdentifier)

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
            languageSection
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

    /// O idioma só muda quando o app abre de novo: a linha com o botão aparece
    /// enquanto a escolha for diferente do que está na tela.
    private var languageSection: some View {
        let mac = AppInfo.macLanguages
        return Section {
            Picker("Idioma", selection: $language) {
                ForEach(LanguageChoice.allCases) { Text($0.label(mac: mac)).tag($0) }
            }
            .onChange(of: language) { language.save() }
            if language.language(mac: mac) != AppLanguage.current {
                LabeledContent {
                    Button("Reabrir Agora") { AppLocation.reopen(model) }
                        .disabled(model.isWorking)
                } label: {
                    Text("O idioma muda quando o app abrir de novo")
                    if model.isWorking { Text("Dá para reabrir quando a importação terminar.") }
                }
            }
        }
        .animation(.smooth(duration: 0.25), value: language)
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
                LabeledContent("Agora", value: tr("\(model.analysisPlan.label) · \(Format.photos(model.analysisPlan.concurrency)) ao mesmo tempo"))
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
        guard policy.enabled else { return tr("Desligada") }
        var parts = [model.power.onAC ? tr("na tomada") : tr("na bateria"), tr("\(policy.frameRate) Hz"), policy.hdr ? tr("com HDR") : tr("sem HDR")]
        if model.power.lowPowerMode { parts.append(tr("Modo de Pouca Energia")) }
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
                        if let url = Finder.chooseFolder(title: tr("Onde criar as pastas de evento?"), startingAt: preferences.destinationRoot).first {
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
                        FolderButton(path: preferences.exportRootPath ?? tr("Não definida")) {
                            if let url = Finder.chooseFolder(title: tr("Onde criar as pastas de exportação?")).first {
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
                        Text(info.backups.first.map { Format.relativeDay($0.date) } ?? tr("Ainda nenhuma"))
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                if let info, !info.backups.isEmpty {
                    LabeledContent("Guardadas neste Mac", value: (info.backups.count == 1 ? tr("1 cópia") : tr("\(info.backups.count) cópias")) + " · " + Format.size(info.backupBytes))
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
            switch item.profiles.count {
            case 0: Text("Esta pasta não tem perfis do app.")
            case 1: Text("Volta ao que era o perfil \(item.profiles[0]). O de agora vai para uma cópia antes.")
            default: Text("Volta ao que eram os perfis \(Format.list(item.profiles)). Os de agora vão para uma cópia antes.")
            }
        }
    }

    private func name(of backup: DataSafety.Backup) -> String {
        backup.isKept ? tr("\(Format.day(backup.date)) (antes de uma mudança)") : Format.day(backup.date)
    }

    private func prepare(_ url: URL, title: String) {
        Task { restoring = Restoring(url: url, title: title, profiles: await model.profiles(in: url).map(\.name)) }
    }

    private func chooseExported() {
        guard let url = Finder.chooseFolder(title: tr("Restaurar"), message: tr("Escolha uma pasta criada com “Exportar Tudo…”."), prompt: tr("Continuar")).first else { return }
        prepare(url, title: "“\(url.lastPathComponent)”")
    }

    private func export() {
        guard let folder = Finder.chooseFolder(title: tr("Exportar tudo"), message: tr("Escolha onde guardar a pasta com os seus perfis."), prompt: tr("Exportar")).first else { return }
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
                LabeledContent("Canal", value: AppInfo.isDevelopmentBuild ? tr("Desenvolvimento") : tr("Produção"))
            } footer: {
                Label("Tudo acontece neste Mac. Nenhuma foto sai do computador.", systemImage: "lock")
            }
        }
        .formStyle(.grouped)
    }
}
