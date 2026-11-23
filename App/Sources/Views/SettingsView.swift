import PhotoEditorCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @EnvironmentObject private var preferences: Preferences
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchError: String?

    var body: some View {
        TabView {
            general
                .tabItem { Label("Geral", systemImage: "gearshape") }
            about
                .tabItem { Label("Sobre", systemImage: "info.circle") }
        }
        .frame(width: 540)
        .padding(.vertical, 8)
    }

    private var general: some View {
        Form {
            Section("Cartões") {
                Toggle("Mostrar o app quando um cartão for conectado", isOn: $preferences.showWindowOnCard)
                Toggle("Ejetar o cartão depois de copiar", isOn: $preferences.ejectAfterImport)
                Toggle(isOn: $launchAtLogin) {
                    Text("Abrir ao iniciar a sessão")
                    Text("Fica no menu, esperando o cartão. Usa pouquíssimos recursos.")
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
                    Text(launchError).font(.caption).foregroundStyle(.red)
                }
            }

            Section {
                LabeledContent("Pastas de evento em") {
                    FolderButton(path: preferences.destinationRootPath) {
                        if let url = Finder.chooseFolder(title: "Onde criar as pastas de evento?", startingAt: preferences.destinationRoot).first {
                            preferences.destinationRootPath = url.path
                        }
                    }
                }
                LabeledContent("Pastas de exportação em") {
                    HStack {
                        FolderButton(path: preferences.exportRootPath ?? "Não definido") {
                            if let url = Finder.chooseFolder(title: "Onde criar as pastas de exportação?").first {
                                preferences.exportRootPath = url.path
                            }
                        }
                        if preferences.exportRootPath != nil {
                            Button("Limpar") { preferences.exportRootPath = nil }
                                .buttonStyle(.link)
                        }
                    }
                }
            } header: {
                Text("Pastas")
            } footer: {
                Text("Se a pasta das fotos estiver no iCloud (Mesa/Documentos), deixe-a como \"Manter baixado\" para o Lightroom sempre encontrar os arquivos.")
                    .foregroundStyle(.secondary)
            }

            Section("Lightroom") {
                LabeledContent("Aplicativo", value: Lightroom.isInstalled ? Lightroom.name : "Não encontrado")
            }
        }
        .formStyle(.grouped)
    }

    private var about: some View {
        Form {
            Section {
                LabeledContent("Versão", value: AppInfo.versionDescription)
                LabeledContent("Canal", value: AppInfo.isDevelopmentBuild ? "Desenvolvimento" : "Produção")
                LabeledContent("Dados do app") {
                    Button("Mostrar no Finder") { Finder.reveal(AppInfo.supportDirectory) }
                        .buttonStyle(.link)
                }
            } footer: {
                Text("Todo o processamento acontece neste Mac. Nenhuma foto sai do computador.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
