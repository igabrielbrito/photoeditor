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
            case .event: return "Sobre o evento"
            case .actions: return "O que fazer com as fotos"
            case .summary: return "Tudo pronto para começar"
            }
        }

        var message: String {
            switch self {
            case .event: return "O nome e a data viram o nome da pasta."
            case .actions: return "Escolha o perfil e as etapas automáticas."
            case .summary: return "Confira antes de começar. O cartão nunca é alterado."
            }
        }
    }

    @State private var step: Step = .event
    @State private var eventName = ""
    @State private var eventDate = Date()
    @State private var copyToEventFolder = true
    @State private var skipPreviouslyImported = true
    @State private var profileID: UUID?
    /// nil = cada câmera segue o próprio estilo.
    @State private var styleOverride: UUID?
    @State private var cull = true
    @State private var edit = true
    @State private var createExportFolder = false
    @State private var ejectWhenDone = false
    @State private var scan: ScanSummary?
    /// Evento existente que vai receber as fotos (importação em partes).
    @State private var appendSessionID: UUID?
    /// Quanto do visual do perfil vai para as fotos (só neste evento).
    @State private var intensity: StyleIntensity = .full
    /// Foco e olhos fechados só neste evento (começam com os do perfil).
    @State private var focusLevel: FocusLevel = .normal
    @State private var eyesClosed: RuleAction = .reject
    /// A pasta do evento fica no iCloud Drive?
    @State private var targetInICloud = false
    @State private var keepDownloaded = true
    /// Análise rápida (menos medidas) ou completa.
    @State private var quickAnalysis = false
    @State private var allowMonochrome = true

    struct ScanSummary {
        var count: Int
        var bytes: Int64
        var date: Date?
        var previous: [(eventName: String, count: Int, folderPath: String, importedAt: Date)]
        var previousCount: Int { previous.reduce(0) { $0 + $1.count } }
    }

    private var appendTarget: ImportSession? {
        guard copyToEventFolder, let appendSessionID else { return nil }
        return model.session(appendSessionID)
    }

    private var profile: Profile? {
        profileID.flatMap { model.profile($0) } ?? model.currentProfile
    }

    /// Pasta onde as fotos vão ficar.
    private var targetFolder: URL {
        guard copyToEventFolder else { return request.source }
        return appendTarget?.folderURL ?? preferences.destinationRoot
    }

    private var newPhotoCount: Int? {
        guard let scan else { return nil }
        return skipPreviouslyImported && copyToEventFolder ? scan.count - scan.previousCount : scan.count
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                switch step {
                case .event: eventStep
                case .actions: actionsStep
                case .summary: summaryStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .trailing)), removal: .opacity))
            footer
        }
        .frame(width: 620, height: 640)
        .task { await prepare() }
    }

    // MARK: - Cabeçalho e rodapé

    private var header: some View {
        VStack(spacing: 10) {
            SymbolTile(symbol: request.isCard ? "sdcard.fill" : "folder.fill")
            Text(step.title)
                .font(.title2.weight(.semibold))
            Text(step.message)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { item in
                    Capsule()
                        .fill(item == step ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.secondary))
                        .frame(width: item == step ? 20 : 7, height: 7)
                }
            }
            .padding(.top, 4)
            .accessibilityElement()
            .accessibilityLabel("Passo \(step.rawValue + 1) de \(Step.allCases.count)")
        }
        .multilineTextAlignment(.center)
        .padding(.top, 28)
        .padding(.bottom, 6)
        .padding(.horizontal, 32)
        .animation(.snappy, value: step)
    }

    private var footer: some View {
        HStack {
            Group {
                if let scan {
                    Label("\(Format.photos(scan.count)) · \(Format.size(scan.bytes))", systemImage: request.isCard ? "sdcard" : "folder")
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Lendo \(request.title)…")
                    }
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)

            Spacer()

            Button("Cancelar") { dismiss() }
                .keyboardShortcut(.cancelAction)
            if step != .event {
                Button("Voltar") { go(-1) }
            }
            if step == .summary {
                Button("Começar") { start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canStart)
            } else {
                Button("Continuar") { go(1) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(eventName.trimmingCharacters(in: .whitespaces).isEmpty && copyToEventFolder && appendTarget == nil)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private func go(_ offset: Int) {
        withAnimation(.snappy) {
            step = Step(rawValue: step.rawValue + offset) ?? step
        }
    }

    private var canStart: Bool {
        guard profile != nil, let newPhotoCount else { return false }
        return newPhotoCount > 0
    }

    // MARK: - Passo 1: evento

    private var eventStep: some View {
        Form {
            if copyToEventFolder && !model.appendableSessions.isEmpty {
                Section {
                    Picker("Evento", selection: $appendSessionID) {
                        Label("Novo evento", systemImage: "plus.circle").tag(UUID?.none)
                        Divider()
                        ForEach(model.appendableSessions.prefix(8)) { session in
                            Text("Adicionar a \(session.eventName) · \(Format.shortDay(session.eventDate))").tag(Optional(session.id))
                        }
                    }
                } footer: {
                    if let appendTarget {
                        Text("As fotos novas entram na pasta de \(appendTarget.eventName). A pré-seleção é refeita com o evento inteiro; o que você já editou no Lightroom não muda.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if appendTarget == nil {
                Section {
                    TextField("Nome", text: $eventName, prompt: Text("Culto Domingo Noite"))
                    DatePicker("Data", selection: $eventDate, displayedComponents: .date)
                } footer: {
                    if copyToEventFolder {
                        Label(EventNaming.folderName(eventName: eventName, date: eventDate), systemImage: "folder")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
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
                if copyToEventFolder && appendTarget == nil {
                    LabeledContent("Salvar em") {
                        FolderButton(path: preferences.destinationRootPath) {
                            if let url = Finder.chooseFolder(title: "Onde criar as pastas de evento?", startingAt: preferences.destinationRoot).first {
                                preferences.destinationRootPath = url.path
                            }
                        }
                    }
                }
                if targetInICloud {
                    Toggle(isOn: $keepDownloaded) {
                        Text("Manter as fotos neste Mac")
                        Text("A pasta está no iCloud Drive. Sem isso, o macOS pode deixar as fotos só na nuvem e o Lightroom fica esperando o download.")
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
        .onChange(of: appendSessionID) {
            if let target = appendTarget { profileID = target.profileID }
            checkICloud()
        }
        .onChange(of: preferences.destinationRootPath) { checkICloud() }
        .onChange(of: copyToEventFolder) { checkICloud() }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func checkICloud() {
        targetInICloud = !AppInfo.isDemo && ICloud.contains(targetFolder)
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
                if let profile, profile.styleBook.isActive, appendTarget == nil {
                    Picker("Estilo", selection: $styleOverride) {
                        Text("O de cada câmera").tag(UUID?.none)
                        ForEach(profile.styleBook.styles) { style in
                            Text(style.name).tag(Optional(style.id))
                        }
                    }
                }
            } footer: {
                if let profile {
                    Text(profileDescription(profile))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle(isOn: $cull) {
                    Label {
                        Text("Pré-selecionar")
                        Text("Marca como rejeitadas as fotos desfocadas, estouradas e repetidas. Nada é apagado.")
                    } icon: {
                        Image(systemName: "checkmark.circle")
                    }
                }
                Toggle(isOn: $edit) {
                    Label {
                        Text("Pré-editar")
                        Text(editDescription)
                    } icon: {
                        Image(systemName: "wand.and.stars")
                    }
                }
            }

            if appendTarget == nil && (cull || edit) {
                Section {
                    Picker(selection: $quickAnalysis) {
                        Text("Completa").tag(false)
                        Text("Rápida").tag(true)
                    } label: {
                        Text("Análise")
                        Text(quickAnalysis
                             ? "Pula a pose das pessoas, o contorno delas e a nota estética. Seleção e edição um pouco menos certeiras."
                             : "Mede tudo: a seleção e a edição ficam mais certeiras.")
                    }
                    if edit {
                        Picker(selection: $intensity) {
                            ForEach(StyleIntensity.allCases, id: \.self) { Text($0.label).tag($0) }
                        } label: {
                            Text("Intensidade")
                            Text(intensity.explanation)
                        }
                        Toggle(isOn: $allowMonochrome) {
                            Text("Preto e branco")
                            Text(allowMonochrome
                                 ? "O app pode deixar fotos em P&B (bastidores, cor estranha, o que aprendeu com você)."
                                 : "Nenhuma foto em P&B, nem como sugestão.")
                        }
                    }
                    if cull {
                        Picker(selection: $focusLevel) {
                            ForEach(FocusLevel.allCases, id: \.self) { Text($0.label).tag($0) }
                        } label: {
                            Text("Conferir o foco")
                            Text(focusLevel == .off ? "Não mede o foco nos olhos: a análise fica bem mais rápida." : focusLevel.explanation)
                        }
                        Picker("Olhos fechados", selection: $eyesClosed) {
                            ForEach(RuleAction.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                    }
                } header: {
                    Text("Neste evento")
                } footer: {
                    Text("Vale só para este evento: o perfil não muda. Dá para mudar depois em Ajustar Seleção e Ajustar Edição.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle(isOn: $createExportFolder) {
                    Label {
                        Text("Criar pasta de exportação")
                        if let root = preferences.exportRootPath {
                            Text("Dentro de \(URL(fileURLWithPath: root).lastPathComponent), com o nome do evento.")
                        } else {
                            Text("Por exemplo, na pasta da equipe no Google Drive.")
                        }
                    } icon: {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
                if createExportFolder {
                    LabeledContent("Local") {
                        FolderButton(path: preferences.exportRootPath ?? "Escolher…") { chooseExportRoot() }
                    }
                }
                if request.isCard {
                    Toggle(isOn: $ejectWhenDone) {
                        Label("Ejetar o cartão ao terminar de copiar", systemImage: "eject")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onChange(of: createExportFolder) {
            if createExportFolder, preferences.exportRootPath == nil { chooseExportRoot() }
        }
        .onChange(of: profile?.id) { useProfileCulling() }
    }

    /// Foco e olhos fechados começam como estão no perfil escolhido.
    private func useProfileCulling() {
        guard let profile else { return }
        focusLevel = profile.culling.focusLevel
        eyesClosed = profile.culling.eyesClosed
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
        return "\(presets) presets · \(examples) fotos de exemplo · seleção \(profile.culling.rigor.label.lowercased())"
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
                if let appendTarget {
                    SummaryRow(
                        symbol: "plus.rectangle.on.folder",
                        title: "Adicionar a \(appendTarget.eventName)",
                        detail: "O evento já tem \(Format.photos(appendTarget.photos.count)). A pré-seleção é refeita com todas as fotos juntas."
                    )
                } else {
                    SummaryRow(symbol: "calendar", title: eventName.isEmpty ? request.title : eventName, detail: Format.day(eventDate))
                }
                if let newPhotoCount, let scan {
                    SummaryRow(
                        symbol: copyToEventFolder ? "doc.on.doc" : "folder",
                        title: copyToEventFolder ? "Copiar \(Format.photos(newPhotoCount))" : "Processar \(Format.photos(newPhotoCount)) no lugar",
                        detail: copyToEventFolder
                            ? "Para \(appendTarget?.folderURL.lastPathComponent ?? "\(URL(fileURLWithPath: preferences.destinationRootPath).lastPathComponent)/\(EventNaming.folderName(eventName: eventName, date: eventDate))"), conferindo cada arquivo.\(skipPreviouslyImported && scan.previousCount > 0 ? " \(scan.previousCount) já importadas ficam de fora." : "")"
                            : request.source.path
                    )
                }
                if let profile {
                    SummaryRow(symbol: profile.symbol, title: "Perfil \(profile.name)", detail: profileDescription(profile))
                }
                SummaryRow(
                    symbol: cull ? "checkmark.circle" : "circle",
                    title: cull ? "Pré-seleção ligada" : "Sem pré-seleção",
                    detail: cull ? cullSummary : "Todas as fotos ficam como mantidas."
                )
                SummaryRow(
                    symbol: edit ? "wand.and.stars" : "circle",
                    title: edit ? "Pré-edição ligada" : "Sem pré-edição",
                    detail: edit ? editSummary : "As fotos chegam ao Lightroom sem ajustes."
                )
                if targetInICloud {
                    SummaryRow(
                        symbol: keepDownloaded ? "icloud.and.arrow.down" : "icloud",
                        title: keepDownloaded ? "Fotos mantidas neste Mac" : "Fotos podem ficar só no iCloud",
                        detail: keepDownloaded ? "A pasta está no iCloud Drive, mas as fotos não saem deste Mac." : "Com pouco espaço, o macOS tira as fotos do Mac e o Lightroom espera o download."
                    )
                }
                if createExportFolder, let root = preferences.exportRootPath {
                    SummaryRow(symbol: "square.and.arrow.up", title: "Pasta de exportação", detail: "\(URL(fileURLWithPath: root).lastPathComponent)/\(EventNaming.folderName(eventName: eventName, date: eventDate))")
                }
            } footer: {
                Label("Tudo acontece neste Mac, sem internet.", systemImage: "lock")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    /// Resumo da pré-seleção com o que foi escolhido para este evento.
    private var cullSummary: String {
        var text = "As rejeitadas ficam marcadas no Lightroom (\(profile?.output.rejectMarking.label.lowercased() ?? "rejeitada")). Você revisa antes."
        if appendTarget == nil {
            text += focusLevel == .off ? " Foco: não confere (análise mais rápida)." : " Foco: \(focusLevel.label.lowercased())."
            if quickAnalysis { text += " Análise rápida." }
        }
        return text
    }

    private var editSummary: String {
        guard appendTarget == nil, intensity != .full else { return editDescription }
        return editDescription + " Intensidade: \(intensity.label.lowercased())."
    }

    // MARK: - Ações

    private func prepare() async {
        profileID = model.currentProfile?.id
        cull = preferences.lastCull
        edit = preferences.lastEdit
        intensity = preferences.lastIntensity
        quickAnalysis = preferences.lastQuickAnalysis
        allowMonochrome = preferences.lastAllowMonochrome
        keepDownloaded = preferences.keepDownloaded
        useProfileCulling()
        createExportFolder = preferences.createExportFolder && preferences.exportRootPath != nil
        ejectWhenDone = preferences.ejectAfterImport
        copyToEventFolder = request.isCard

        let result: ScanSummary
        if AppInfo.isDemo {
            result = ScanSummary(count: 842, bytes: 21_400_000_000, date: Date(), previous: [(eventName: "Culto Quarta Noite", count: 36, folderPath: "", importedAt: Date().addingTimeInterval(-5 * 86400))])
        } else {
            let extensions = (model.currentProfile?.importing ?? ImportSettings()).extensions
            let source = request.source
            result = await Task.detached(priority: .userInitiated) { () -> ScanSummary in
                let files = ImportScanner.scan(source, extensions: extensions)
                let ledger = ImportLedger.load(from: AppInfo.ledgerURL)
                let previous = ledger.previouslyImported(files).map {
                    (eventName: $0.entry.eventName, count: $0.files.count, folderPath: $0.entry.folderPath, importedAt: $0.entry.importedAt)
                }
                let dates = files.compactMap(\.modificationDate)
                return ScanSummary(
                    count: files.count,
                    bytes: files.reduce(0) { $0 + $1.size },
                    date: EventNaming.representativeDate(dates),
                    previous: previous
                )
            }.value
        }
        scan = result

        // O cartão ainda tem fotos de um evento importado há pouco (ex.: primeira
        // metade do culto): sugere adicionar a ele.
        if request.isCard, let recent = result.previous.first(where: { Date().timeIntervalSince($0.importedAt) < 12 * 3600 }),
           let session = model.appendableSessions.first(where: { $0.folderPath == recent.folderPath }) {
            appendSessionID = session.id
            profileID = session.profileID
        }

        checkICloud()
        if AppInfo.isDemo, let demoStep = Step(rawValue: model.demoImportStep) { step = demoStep }

        // Data e nome sugeridos pelas fotos.
        if let date = result.date { eventDate = date }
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
        let trimmed = eventName.trimmingCharacters(in: .whitespaces)
        let target = appendTarget
        // Foco e olhos fechados só deste evento (o perfil não muda).
        var culling: CullingSettings?
        if target == nil {
            var settings = profile.culling
            settings.focusLevel = focusLevel
            settings.eyesClosed = eyesClosed
            if settings != profile.culling { culling = settings }
        }
        let configuration = ImportConfiguration(
            source: request.source,
            volume: request.volume,
            copyToEventFolder: copyToEventFolder,
            eventName: target?.eventName ?? (trimmed.isEmpty ? request.title : trimmed),
            eventDate: target?.eventDate ?? eventDate,
            destinationRoot: preferences.destinationRoot,
            profile: profile,
            cull: cull,
            edit: edit,
            exportRoot: createExportFolder ? preferences.exportRoot : nil,
            ejectWhenDone: ejectWhenDone && request.isCard,
            skipPreviouslyImported: skipPreviouslyImported || target != nil,
            appendTo: target,
            styleOverride: target == nil ? styleOverride : nil,
            culling: culling,
            intensity: target == nil ? intensity : .full,
            keepDownloaded: targetInICloud && keepDownloaded,
            quickAnalysis: target == nil && quickAnalysis,
            allowMonochrome: target != nil || allowMonochrome
        )
        dismiss()
        model.startImport(configuration)
    }
}

// MARK: - Componentes

struct FolderButton: View {
    let path: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(displayPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } icon: {
                Image(systemName: "folder")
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
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
        }
        .padding(.vertical, 2)
    }
}
