import PhotoEditorCore
import SwiftUI

/// Assistente de importação em três passos: evento → o que fazer → resumo.
/// Vem preenchido com as escolhas da última vez, então na maioria das vezes
/// basta apertar Return três vezes.
struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.dismiss) private var dismiss

    let request: ImportRequest

    enum Step: Int, CaseIterable {
        case event, actions, summary

        var title: String {
            switch self {
            case .event: return "Evento"
            case .actions: return "O que fazer"
            case .summary: return "Resumo"
            }
        }
    }

    @State private var step: Step = .event
    @State private var eventName = ""
    @State private var eventDate = Date()
    @State private var copyToEventFolder = true
    @State private var skipPreviouslyImported = true
    @State private var profileID: UUID?
    @State private var cull = true
    @State private var edit = true
    @State private var createExportFolder = false
    @State private var ejectWhenDone = false
    @State private var scan: ScanSummary?

    struct ScanSummary {
        var count: Int
        var bytes: Int64
        var date: Date?
        var previous: [(eventName: String, count: Int)]
        var previousCount: Int { previous.reduce(0) { $0 + $1.count } }
    }

    private var profile: Profile? {
        profileID.flatMap { model.profile($0) } ?? model.currentProfile
    }

    private var newPhotoCount: Int? {
        guard let scan else { return nil }
        return skipPreviouslyImported && copyToEventFolder ? scan.count - scan.previousCount : scan.count
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                switch step {
                case .event: eventStep
                case .actions: actionsStep
                case .summary: summaryStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Divider()
            footer
        }
        .frame(width: 600, height: 560)
        .task { await prepare() }
    }

    // MARK: - Cabeçalho e rodapé

    private var header: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: request.isCard ? "sdcard.fill" : "folder.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.isCard ? "Importar \(request.title)" : "Processar \(request.title)")
                        .font(.headline)
                    Group {
                        if let scan {
                            Text("\(Format.photos(scan.count)) · \(Format.size(scan.bytes))")
                        } else {
                            Text("Lendo fotos…")
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                ForEach(Step.allCases, id: \.self) { item in
                    StepPill(index: item.rawValue + 1, title: item.title, state: item == step ? .current : (item.rawValue < step.rawValue ? .done : .upcoming))
                    if item != Step.allCases.last {
                        Rectangle().fill(.separator).frame(height: 1).frame(maxWidth: 40)
                    }
                }
            }
        }
        .padding(20)
    }

    private var footer: some View {
        HStack {
            Button("Cancelar") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            if step != .event {
                Button("Voltar") { withAnimation(.snappy) { step = Step(rawValue: step.rawValue - 1) ?? .event } }
            }
            if step == .summary {
                Button("Começar") { start() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canStart)
            } else {
                Button("Continuar") { withAnimation(.snappy) { step = Step(rawValue: step.rawValue + 1) ?? .summary } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(eventName.trimmingCharacters(in: .whitespaces).isEmpty && copyToEventFolder)
            }
        }
        .controlSize(.large)
        .padding(16)
    }

    private var canStart: Bool {
        guard profile != nil, let newPhotoCount else { return false }
        return newPhotoCount > 0
    }

    // MARK: - Passo 1: evento

    private var eventStep: some View {
        Form {
            Section {
                TextField("Nome do evento", text: $eventName, prompt: Text("Culto Domingo Noite"))
                DatePicker("Data", selection: $eventDate, displayedComponents: .date)
            } footer: {
                if copyToEventFolder {
                    Text("Pasta: \(EventNaming.folderName(eventName: eventName, date: eventDate))")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                if !request.isCard {
                    Picker("Fotos", selection: $copyToEventFolder) {
                        Text("Copiar para uma nova pasta de evento").tag(true)
                        Text("Usar esta pasta como está").tag(false)
                    }
                    .pickerStyle(.radioGroup)
                }
                if copyToEventFolder {
                    LabeledContent("Salvar em") {
                        FolderButton(path: preferences.destinationRootPath) {
                            if let url = Finder.chooseFolder(title: "Onde criar as pastas de evento?", startingAt: preferences.destinationRoot).first {
                                preferences.destinationRootPath = url.path
                            }
                        }
                    }
                }
            }

            if let scan, scan.previousCount > 0, copyToEventFolder {
                Section {
                    Toggle(isOn: $skipPreviouslyImported) {
                        Text("Pular as \(Format.photos(scan.previousCount)) já importadas")
                        Text("Importadas antes em: " + scan.previous.map(\.eventName).joined(separator: ", "))
                    }
                } header: {
                    Label("O cartão ainda tem fotos de outro evento", systemImage: "clock.arrow.circlepath")
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Passo 2: ações

    private var actionsStep: some View {
        Form {
            Section {
                Picker("Perfil", selection: Binding(get: { profile?.id }, set: { profileID = $0 })) {
                    ForEach(model.profiles) { profile in
                        Label(profile.name, systemImage: profile.symbol).tag(Optional(profile.id))
                    }
                }
            } footer: {
                if let profile {
                    Text(profileDescription(profile))
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle(isOn: $cull) {
                    Text("Pré-selecionar")
                    Text("Marca como rejeitadas as fotos desfocadas, estouradas e repetidas. Nada é apagado.")
                }
                Toggle(isOn: $edit) {
                    Text("Pré-editar")
                    Text(editDescription)
                }
            }

            Section {
                Toggle(isOn: $createExportFolder) {
                    Text("Criar pasta de exportação")
                    if let root = preferences.exportRootPath {
                        Text("Dentro de \(URL(fileURLWithPath: root).lastPathComponent), com o mesmo nome do evento.")
                    } else {
                        Text("Escolha onde (por exemplo, a pasta da equipe no Google Drive).")
                    }
                }
                if createExportFolder {
                    LabeledContent("Local") {
                        FolderButton(path: preferences.exportRootPath ?? "Escolher…") {
                            chooseExportRoot()
                        }
                    }
                }
                if request.isCard {
                    Toggle("Ejetar o cartão ao terminar de copiar", isOn: $ejectWhenDone)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: createExportFolder) {
            if createExportFolder, preferences.exportRootPath == nil { chooseExportRoot() }
        }
    }

    private var editDescription: String {
        guard let profile else { return "" }
        let examples = model.exampleCounts[profile.id] ?? 0
        let presetName = model.presets[profile.id]?.first(where: { $0.id == profile.editing.defaultPresetID })?.name
        if profile.editing.learnFromExamples, examples >= profile.editing.minimumExamples {
            return "Escolhe preset e ajustes com base nas \(examples) fotos que você já editou."
        }
        if let presetName {
            return "Aplica \"\(presetName)\" e uniformiza a exposição do evento."
        }
        return "Este perfil ainda não tem presets: só a exposição será uniformizada."
    }

    private func profileDescription(_ profile: Profile) -> String {
        let presets = model.presets[profile.id]?.count ?? 0
        let examples = model.exampleCounts[profile.id] ?? 0
        return "\(presets) preset(s) · \(examples) foto(s) de exemplo · seleção \(profile.culling.rigor.label.lowercased())"
    }

    private func chooseExportRoot() {
        if let url = Finder.chooseFolder(
            title: "Onde criar as pastas de exportação?",
            message: "Dica: com o Google Drive para desktop, escolha a pasta compartilhada da equipe. O que você exportar do Lightroom para lá sobe sozinho."
        ).first {
            preferences.exportRootPath = url.path
        } else if preferences.exportRootPath == nil {
            createExportFolder = false
        }
    }

    // MARK: - Passo 3: resumo

    private var summaryStep: some View {
        Form {
            Section {
                SummaryRow(symbol: "calendar", title: eventName.isEmpty ? request.title : eventName, detail: Format.day(eventDate))
                if let newPhotoCount, let scan {
                    SummaryRow(
                        symbol: copyToEventFolder ? "doc.on.doc" : "folder",
                        title: copyToEventFolder ? "Copiar \(Format.photos(newPhotoCount))" : "Processar \(Format.photos(newPhotoCount)) no lugar",
                        detail: copyToEventFolder
                            ? "Para \(URL(fileURLWithPath: preferences.destinationRootPath).lastPathComponent)/\(EventNaming.folderName(eventName: eventName, date: eventDate)), com verificação. \(skipPreviouslyImported && scan.previousCount > 0 ? "\(scan.previousCount) já importadas ficam de fora." : "")"
                            : request.source.path
                    )
                }
                if let profile {
                    SummaryRow(symbol: profile.symbol, title: "Perfil \(profile.name)", detail: profileDescription(profile))
                }
                SummaryRow(symbol: cull ? "checkmark.circle" : "circle", title: cull ? "Pré-seleção ligada" : "Sem pré-seleção", detail: cull ? "Rejeitadas ficam marcadas no Lightroom. Você revisa antes." : "Todas as fotos ficam como mantidas.")
                SummaryRow(symbol: edit ? "wand.and.stars" : "circle", title: edit ? "Pré-edição ligada" : "Sem pré-edição", detail: edit ? editDescription : "As fotos chegam ao Lightroom sem ajustes.")
                if createExportFolder, let root = preferences.exportRootPath {
                    SummaryRow(symbol: "square.and.arrow.up", title: "Pasta de exportação", detail: "\(URL(fileURLWithPath: root).lastPathComponent)/\(EventNaming.folderName(eventName: eventName, date: eventDate))")
                }
            } footer: {
                Text("Tudo acontece neste Mac, sem internet. O cartão nunca é alterado.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Ações

    private func prepare() async {
        profileID = model.currentProfile?.id
        cull = preferences.lastCull
        edit = preferences.lastEdit
        createExportFolder = preferences.createExportFolder && preferences.exportRootPath != nil
        ejectWhenDone = preferences.ejectAfterImport
        copyToEventFolder = request.isCard

        let extensions = (model.currentProfile?.importing ?? ImportSettings()).extensions
        let source = request.source
        let result = await Task.detached(priority: .userInitiated) { () -> ScanSummary in
            let files = ImportScanner.scan(source, extensions: extensions)
            let ledger = ImportLedger.load(from: AppInfo.ledgerURL)
            let previous = ledger.previouslyImported(files).map { (eventName: $0.entry.eventName, count: $0.files.count) }
            let dates = files.compactMap(\.modificationDate)
            return ScanSummary(
                count: files.count,
                bytes: files.reduce(0) { $0 + $1.size },
                date: EventNaming.representativeDate(dates),
                previous: previous
            )
        }.value
        scan = result

        // Data e nome sugeridos pelas fotos novas.
        if let date = result.date {
            eventDate = date
        }
        if eventName.isEmpty {
            let prefix = model.currentProfile?.eventNamePrefix ?? ""
            eventName = request.isCard || copyToEventFolder
                ? EventNaming.suggestedName(prefix: prefix, date: eventDate)
                : request.title
        }
    }

    private func start() {
        guard let profile else { return }
        preferences.createExportFolder = createExportFolder
        preferences.ejectAfterImport = ejectWhenDone
        let configuration = ImportConfiguration(
            source: request.source,
            volume: request.volume,
            copyToEventFolder: copyToEventFolder,
            eventName: eventName.trimmingCharacters(in: .whitespaces).isEmpty ? request.title : eventName.trimmingCharacters(in: .whitespaces),
            eventDate: eventDate,
            destinationRoot: preferences.destinationRoot,
            profile: profile,
            cull: cull,
            edit: edit,
            exportRoot: createExportFolder ? preferences.exportRoot : nil,
            ejectWhenDone: ejectWhenDone && request.isCard,
            skipPreviouslyImported: skipPreviouslyImported
        )
        dismiss()
        model.startImport(configuration)
    }
}

// MARK: - Componentes

private struct StepPill: View {
    enum Phase { case done, current, upcoming }
    let index: Int
    let title: String
    let state: Phase

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle().fill(state == .upcoming ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Color.accentColor))
                if state == .done {
                    Image(systemName: "checkmark").font(.caption2.weight(.bold)).foregroundStyle(.white)
                } else {
                    Text("\(index)").font(.caption.weight(.semibold)).foregroundStyle(state == .current ? .white : .secondary)
                }
            }
            .frame(width: 20, height: 20)
            Text(title)
                .font(.callout.weight(state == .current ? .semibold : .regular))
                .foregroundStyle(state == .upcoming ? .secondary : .primary)
        }
    }
}

struct FolderButton: View {
    let path: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                Text(displayPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .help(path)
    }

    private var displayPath: String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

private struct SummaryRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(Color.accentColor)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}
