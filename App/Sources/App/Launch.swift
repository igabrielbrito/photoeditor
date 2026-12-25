import AppKit
import PhotoEditorCore
import PhotoEditorModel

extension AppModel {
    /// O app que as janelas mostram.
    static let shared = AppModel(
        place: AppInfo.place,
        mac: Mac(),
        tools: .live,
        preferences: Preferences(defaults: AppInfo.defaults)
    )

    var updater: Updater { .shared }

    /// "Importar Pasta…": escolhe a pasta e abre a importação.
    func requestImportFromFolder() {
        guard let folder = Finder.chooseFolder(
            title: tr("Escolher pasta com fotos"),
            message: tr("Escolha uma pasta com fotos RAW. O app pode copiar as fotos para uma pasta de evento ou trabalhar na própria pasta."),
            prompt: tr("Continuar")
        ).first else { return }
        requestImport(folder: folder)
    }

    /// Escolhe presets do Lightroom (arquivos ou pastas) para o perfil.
    func choosePresets(for profileID: UUID, startingAt folder: URL? = nil) {
        let urls = Finder.chooseFolder(
            title: tr("Importar presets"),
            message: tr("Escolha arquivos .xmp de presets ou pastas com eles."),
            prompt: tr("Importar"),
            startingAt: folder,
            allowFiles: true,
            allowMultiple: true,
            fileExtensions: ["xmp"]
        )
        guard !urls.isEmpty else { return }
        importPresets(urls, into: profileID)
    }

    /// Escolhe uma pasta de fotos editadas para o perfil aprender.
    func chooseExamples(for profileID: UUID) {
        guard let folder = Finder.chooseFolder(
            title: tr("Fotos editadas"),
            message: tr("Escolha uma pasta exportada do Lightroom com “Original + Configurações” (RAW + XMP), ou a pasta de um evento já editado na aba Local."),
            prompt: tr("Aprender")
        ).first else { return }
        learn(fromFolder: folder, profileID: profileID)
    }

    /// "Salvar Diagnóstico…": pergunta onde salvar o arquivo.
    func chooseWhereToSaveDiagnostics() {
        guard let file = Finder.saveFile(
            title: tr("Salvar Diagnóstico"),
            message: tr("O arquivo leva o registro do app e as versões. Não leva fotos, nomes de eventos nem de pessoas."),
            name: diagnosticsName,
            type: .zip
        ) else { return }
        saveDiagnostics(to: file)
    }
}

/// O que acontece uma vez, quando o app abre.
@MainActor
enum Launch {
    private static var events: MacEvents?
    private static var watch: WindowWatch?

    static func run(_ model: AppModel) {
        guard events == nil else { return }
        let events = MacEvents(model)
        self.events = events
        events.readPower()
        #if DEMO
        if AppInfo.isDemo {
            model.start(prepareDemo: DemoData.install)
            return
        }
        #endif
        // O teste do CI usa outra pasta: não disputa os dados com ninguém.
        let isTest = AppInfo.testFolder != nil
        if !isTest { AppLocation.closeOlderCopies() }
        model.waitToOpen(while: { !isTest && AppLocation.isOtherCopyOpen }, then: {
            let updater = Updater.shared
            updater.prepareForQuit = { model.flushPendingWrites() }
            Updater.removeLeftovers()
            if let handover = AppInfo.handover {
                model.bringData(handover, isOtherOpen: { AppInfo.isDevelopmentAppOpen }, then: { open(model, updater) })
            } else {
                open(model, updater)
            }
        })
    }

    /// Com os dados no lugar, o app abre.
    private static func open(_ model: AppModel, _ updater: Updater) {
        model.start()
        events?.start()
        watch = WindowWatch(model)
        watch?.start()
        #if DEMO
        updater.installFromArgumentIfRequested()
        #endif
        // No teste do CI, o app não oferece se mudar para Aplicativos.
        guard AppInfo.testFolder == nil else { return }
        Task {
            // Primeiro os seus eventos: a primeira abertura de uma versão pode
            // levar um tempo, e o app pode ter algo mais importante para dizer.
            repeat { try? await Task.sleep(for: .seconds(1.5)) } while !model.dataIsNewer && (!model.isReady || model.isWorking || model.alert != nil || model.importRequest != nil)
            AppLocation.checkAtLaunch(model)
        }
        Task {
            // A cada 3 horas, vê se já passou um dia da última procura. Nunca
            // no meio de uma importação.
            while true {
                try? await Task.sleep(for: .seconds(20))
                while model.isWorking { try? await Task.sleep(for: .seconds(300)) }
                if model.preferences.checkForUpdates { updater.checkIfDue() }
                try? await Task.sleep(for: .seconds(3 * 3600))
            }
        }
    }
}

/// O que as capturas de tela do CI pedem para abrir (`--demo --screen …`).
@MainActor
enum Demo {
    static var opensPreview = false
    static var opensSelection = false
    static var opensReview = false
    /// Os atalhos da revisão, como na primeira vez.
    static var showsReviewKeys = false
    /// A revisão com a edição aparecendo (a tecla E apertada).
    static var showsEdit = false
    static var opensEditing = false
    /// "Usar no Perfil…", a partir do Início.
    static var opensLesson = false
    /// Várias fotos escolhidas na grade.
    static var selectsSeveral = false
    /// 1 = "Opções deste evento".
    static var importStep = 0
    static var scrollTarget: String?
    /// Uma folha do evento: relatório, prévia, relógios, concluir.
    static var sheet: EventScreen.Sheet?
    static var reportPart: ReportSheet.Part?
    /// Onde o ponteiro estaria na linha do tempo, de 0 a 1.
    static var timelinePlace: Double?
    static var settingsTab: SettingsView.Part?
    static var opensShortcuts = false
    /// EXPERIÊNCIA: partes da revisão desligadas, para achar a causa de um defeito.
    static func hides(_ part: String) -> Bool { ProcessInfo.processInfo.arguments.contains("--without-\(part)") }
    /// A captura é de outra janela, não da principal.
    static var opensWindow: Bool { settingsTab != nil || opensShortcuts }
}
