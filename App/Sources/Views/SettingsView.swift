import AppKit
import PhotoEditorCore
import SwiftUI

/// Ajustes (⌘,): janela padrão do macOS com abas na barra de ferramentas.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var preferences: Preferences
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchError: String?
    @State private var tokenDraft = ""
    @State private var tokenTest: (ok: Bool, message: String)?
    @State private var testingToken = false

    var body: some View {
        TabView {
            Tab("Geral", systemImage: "gearshape") { general }
            Tab("Análise", systemImage: "sparkles") { analysis }
            Tab("Pastas", systemImage: "folder") { folders }
            Tab("Sobre", systemImage: "info.circle") { about }
        }
        .frame(width: 560)
    }

    private func saveToken() {
        model.updater.saveToken(tokenDraft)
        tokenDraft = ""
        // Já confere se o token enxerga o repositório.
        testingToken = true
        Task {
            tokenTest = await model.updater.testToken()
            testingToken = false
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

    private var general: some View {
        Form {
            Section("Cartões") {
                Toggle("Mostrar o app quando um cartão for conectado", isOn: $preferences.showWindowOnCard)
                Toggle("Ejetar o cartão depois de copiar", isOn: $preferences.ejectAfterImport)
            }
            Section {
                Toggle(isOn: $launchAtLogin) {
                    Text("Abrir ao iniciar sessão")
                    Text("O app fica no menu, esperando o cartão, e usa pouquíssimos recursos.")
                }
                .onChange(of: launchAtLogin) {
                    do {
                        try LaunchAtLogin.set(launchAtLogin)
                        launchError = nil
                    } catch {
                        launchError = error.localizedDescription
                    }
                }
                if let launchError {
                    Label(launchError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            Section {
                Toggle(isOn: $preferences.checkForUpdates) {
                    Text("Procurar atualizações automaticamente")
                    Text("Uma vez por dia, quando houver internet. É o único acesso do app à internet, e só baixa o próprio app.")
                }
                LabeledContent("Versão", value: AppInfo.versionDescription)
                HStack(spacing: 10) {
                    Button("Verificar Agora") {
                        openWindow(id: "main")
                        NSApp.activate()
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
            if showsTokenSection {
                Section {
                    if model.updater.token != nil {
                        LabeledContent("Token do GitHub") {
                            HStack(spacing: 10) {
                                Label("Salvo neste Mac", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.secondary)
                                Button("Testar") {
                                    testingToken = true
                                    Task {
                                        tokenTest = await model.updater.testToken()
                                        testingToken = false
                                    }
                                }
                                .disabled(testingToken)
                                Button("Remover") {
                                    model.updater.removeToken()
                                    tokenTest = nil
                                }
                            }
                        }
                        if testingToken {
                            ProgressView()
                                .controlSize(.small)
                        } else if let tokenTest {
                            Label(tokenTest.message, systemImage: tokenTest.ok ? "checkmark.circle" : "exclamationmark.triangle")
                                .foregroundStyle(tokenTest.ok ? Color.secondary : Color.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        SecureField("Token do GitHub", text: $tokenDraft, prompt: Text("github_pat_…"))
                            .onSubmit(saveToken)
                        HStack {
                            Button("Criar Token no GitHub…") { NSWorkspace.shared.open(Updater.newTokenPage) }
                            Spacer()
                            Button("Salvar", action: saveToken)
                                .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                } footer: {
                    Text("O repositório do app é público e as atualizações não precisam de token. Use um só se o GitHub recusar o download: crie um token \"fine-grained\" com acesso de leitura (\"Contents\" › \"Read-only\") ao repositório photoeditor. Ele fica guardado só neste Mac e serve apenas para baixar o app.")
                }
            }
            Section("Lightroom") {
                LabeledContent("Aplicativo") {
                    if Lightroom.isInstalled {
                        Label(Lightroom.name, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("Não encontrado", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var analysis: some View {
        Form {
            Section {
                Picker("Animação", selection: $preferences.analysisAnimation) {
                    ForEach(AnalysisAnimation.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Agora") {
                    Text(policyDescription)
                        .foregroundStyle(.secondary)
                }
                Toggle(isOn: $preferences.keepDisplayAwake) {
                    Text("Manter a tela acesa durante a análise")
                    Text("Só na tomada. O Mac nunca dorme no meio de uma importação.")
                }
                .disabled(preferences.analysisAnimation == .off)
                Button("Ver Prévia da Animação…") {
                    openWindow(id: "analysis-preview")
                }
            } header: {
                Text("Animação durante a análise")
            } footer: {
                Text("A completa usa o brilho extra (HDR) das telas XDR: na tomada, no máximo e a 120 Hz; na bateria, um pouco menos e a 60 Hz. Com Modo de Pouca Energia ou \"Reduzir movimento\", vira a simples. Nunca aparece durante a revisão das fotos.")
            }

            Section {
                Picker("Velocidade", selection: $preferences.analysisSpeed) {
                    ForEach(AnalysisSpeed.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Agora", value: "\(model.analysisPlan.label) · \(model.analysisPlan.concurrency) fotos ao mesmo tempo")
            } header: {
                Text("Análise das fotos")
            } footer: {
                Text("Automática: máxima na tomada, equilibrada na bateria e econômica no Modo de Pouca Energia. A econômica usa poucos núcleos e prioridade baixa: demora mais, mas não esquenta nem liga a ventoinha.")
            }
        }
        .formStyle(.grouped)
    }

    /// O token só aparece se já existe um, ou se o GitHub recusou a atualização.
    private var showsTokenSection: Bool {
        let failure = model.updater.failure
        return model.updater.token != nil || failure == .needsToken || failure == .badToken || failure == .tokenNoAccess
    }

    private var policyDescription: String {
        let policy = model.glowPolicy
        guard policy.enabled else { return "Desligada" }
        var parts = [model.power.onAC ? "Na tomada" : "Na bateria", "\(policy.frameRate) Hz"]
        parts.append(policy.hdr ? "com HDR" : "sem HDR")
        if model.power.lowPowerMode { parts.append("Modo de Pouca Energia") }
        return parts.joined(separator: " · ")
    }

    private var folders: some View {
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
                        Text("Com pouco espaço, o macOS deixa as fotos só na nuvem e o Lightroom fica esperando o download. Na importação, \"Manter as fotos neste Mac\" evita isso.")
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

    private var about: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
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
                LabeledContent("Dados do app") {
                    Button("Mostrar no Finder") { Finder.reveal(AppInfo.supportDirectory) }
                        .buttonStyle(.link)
                }
            } footer: {
                Label("Todo o processamento acontece neste Mac. Nenhuma foto sai do computador.", systemImage: "lock")
            }
        }
        .formStyle(.grouped)
    }
}
