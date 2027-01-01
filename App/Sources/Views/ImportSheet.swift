import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// Importar numa tela só: o nome e a data já vêm sugeridos pelas fotos, e
/// quase sempre basta apertar Return. O que muda só neste evento fica em
/// "Opções deste evento".
struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss

    let request: ImportRequest

    @State private var draft: ImportDraft?
    @State private var destination = Destination()
    @State private var showsOptions = false
    /// O nome e a data já são de outro evento (ou de outra pasta).
    @State private var conflict: EventDestination?

    /// O que se sabe da pasta onde as fotos vão ficar.
    private struct Destination: Equatable {
        /// "Imagens › PhotoEditor"
        var name = ""
        var freeSpace: Int64?
        var isInCloud = false
    }

    var body: some View {
        VStack(spacing: 0) {
            if let draft = Binding($draft) {
                if showsOptions {
                    ImportOptions(draft: draft) { withAnimation(.snappy) { showsOptions = false } }
                } else {
                    header(draft.wrappedValue)
                    form(draft)
                    footer(draft.wrappedValue)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 320)
            }
        }
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .task { await prepare() }
        .task(id: destinationFolder) { await checkDestination() }
        .alert(conflictTitle, isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } }), presenting: conflict) { conflict in
            if case let .event(id, folder) = conflict {
                Button("Juntar ao Evento") { start(in: folder, joining: id) }
                    .keyboardShortcut(.defaultAction)
            }
            if case let .inside(folder, _, outside) = conflict {
                Button("Criar ao Lado") {
                    preferences.destinationRootPath = outside.deletingLastPathComponent().path
                    // Ao lado também pode já haver um evento com este nome.
                    Task { importPhotos() }
                }
                .keyboardShortcut(.defaultAction)
                Button("Criar Lá Dentro") { start(in: folder) }
            } else {
                Button("Criar Outra Pasta") {
                    guard let draft else { return }
                    start(in: model.anotherFolder(eventName: draft.name, date: draft.eventDate))
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: { conflict in
            Text(conflictMessage(conflict))
        }
    }

    // MARK: - Partes

    private func header(_ draft: ImportDraft) -> some View {
        HStack(spacing: 16) {
            SymbolTile(symbol: request.isCard ? "sdcard.fill" : "folder.fill", size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(draft.title)
                    .font(.title2.weight(.semibold))
                    .contentTransition(.numericText())
                Text(draft.detail(freeSpace: destination.freeSpace))
                    .foregroundStyle(spaceStyle(draft))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if draft.contents == nil {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.top, 24)
        .padding(.horizontal, 28)
        .accessibilityElement(children: .combine)
    }

    private func spaceStyle(_ draft: ImportDraft) -> AnyShapeStyle {
        switch draft.space(freeSpace: destination.freeSpace) {
        case .fits: return AnyShapeStyle(.secondary)
        case .tight, .missing: return AnyShapeStyle(Color.warningText)
        }
    }

    private func form(_ draft: Binding<ImportDraft>) -> some View {
        let value = draft.wrappedValue
        return Form {
            Section {
                if value.copies, !model.appendableSessions.isEmpty {
                    Picker("Evento", selection: Binding(get: { value.target?.id }, set: { id in draft.wrappedValue.add(to: id.flatMap { model.session($0) }) })) {
                        Text("Novo evento").tag(UUID?.none)
                        Divider()
                        ForEach(model.appendableSessions.prefix(8)) { session in
                            Text(session.eventName.isEmpty
                                 ? "Adicionar ao evento sem nome · \(Format.shortDay(session.eventDate))"
                                 : "Adicionar a \(session.eventName) · \(Format.shortDay(session.eventDate))").tag(Optional(session.id))
                        }
                    }
                }
                if value.target == nil {
                    TextField("Nome", text: draft.eventName, prompt: Text(value.name))
                    Picker("Tipo", selection: draft.kind) {
                        ForEach(EventKind.allCases, id: \.self) { Label($0.label, systemImage: $0.symbol).tag($0) }
                    }
                    DatePicker("Data", selection: Binding(get: { value.eventDate }, set: { draft.wrappedValue.setDate($0) }), displayedComponents: .date)
                        .environment(\.locale, Format.locale)
                    Picker("Perfil", selection: Binding(get: { value.profile.id }, set: { id in
                        if let profile = model.profile(id) { draft.wrappedValue.use(profile) }
                    })) {
                        ForEach(model.profiles) { profile in
                            Label(profile.name, systemImage: profile.symbol).tag(profile.id)
                        }
                    }
                }
            } footer: {
                if let target = value.target {
                    Text("As fotos novas entram na pasta de \(target.eventName), que já tem \(Format.photos(target.summary.photos)). A seleção é refeita com o evento inteiro. O que você decidiu e editou não muda.")
                }
            }

            if value.target == nil {
                Section {
                    Picker("O que fazer", selection: draft.options.choosesFirst) {
                        Text("Editar todas").tag(false)
                        Text("Escolher primeiro").tag(true)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(value.options.choosesFirst
                         ? "O app separa a prévia por partes do evento. Você confere, e ele edita só as escolhidas. Mais rápido."
                         : "O app escolhe e edita as fotos de uma vez. Você revisa depois.")
                }
            }

            if !request.isCard {
                Section {
                    Picker("Fotos", selection: draft.copies) {
                        Text("Usar esta pasta como está").tag(false)
                        Text("Copiar para uma pasta de evento").tag(true)
                    }
                    .pickerStyle(.radioGroup)
                }
            }

            if value.copies, value.target == nil, let contents = value.contents, contents.importedPhotos > 0 {
                Section {
                    Toggle(isOn: draft.skipsImported) {
                        Text(contents.importedPhotos == 1 ? "Pular a foto já importada" : "Pular as \(Format.photos(contents.importedPhotos)) já importadas")
                        Text(contents.imported.map(\.eventName).filter { !$0.isEmpty }.joined(separator: ", "))
                    }
                }
            }

            if destination.isInCloud {
                Section {
                    Toggle(isOn: draft.keepsDownloaded) {
                        Text("Manter as fotos neste Mac")
                        Text("A pasta está no iCloud Drive. Sem isso, o macOS pode deixar as fotos só na nuvem, e o Lightroom fica esperando o download.")
                    }
                }
            }

            Section {
                if value.target == nil {
                    Button {
                        withAnimation(.snappy) { showsOptions = true }
                    } label: {
                        LabeledContent("Opções deste evento") {
                            HStack(spacing: 6) {
                                Text(value.optionsSummary)
                                Image(systemName: "chevron.forward")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else if request.isCard {
                    Toggle("Ejetar o cartão depois de copiar", isOn: draft.ejects)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func footer(_ draft: ImportDraft) -> some View {
        HStack(spacing: 12) {
            Text(whereItGoes(draft))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .help("Para mudar a pasta, abra Opções deste evento")
            Spacer(minLength: 8)
            Button("Cancelar") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Importar") { importPhotos() }
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.canStart(freeSpace: destination.freeSpace))
        }
        .sheetFooter()
    }

    private func whereItGoes(_ draft: ImportDraft) -> String {
        if let target = draft.target { return tr("Vai para \(target.folderURL.lastPathComponent)") }
        guard draft.copies else { return tr("O app só acrescenta os arquivos de ajuste (.xmp) nesta pasta.") }
        return tr("Vai para \(destination.name) › \(EventNaming.folderName(eventName: draft.name, date: draft.eventDate))")
    }

    // MARK: - Nome repetido

    private var conflictTitle: String {
        if case .inside = conflict { return tr("Esta pasta é de outro evento") }
        if case .event = conflict { return tr("Já existe um evento com este nome nesta data") }
        return tr("A pasta deste evento já existe")
    }

    private func conflictMessage(_ conflict: EventDestination) -> String {
        if case let .inside(_, event, outside) = conflict {
            return tr("“\(Finder.displayPath(preferences.destinationRoot))” tem as fotos de “\(event)”, e o evento novo ficaria dentro dele. Ao lado, ele fica em “\(Finder.displayPath(outside.deletingLastPathComponent()))”, e os próximos também.")
        }
        let other = draft.map { model.anotherFolder(eventName: $0.name, date: $0.eventDate).lastPathComponent } ?? ""
        if case let .event(id, _) = conflict, let event = model.session(id) {
            return tr("“\(event.eventName)” já tem \(Format.photos(event.summary.photos)). As fotos novas podem entrar nele ou ir para outra pasta, “\(other)”.")
        }
        return tr("“\(conflict.folder.lastPathComponent)” tem arquivos que não são de um evento do app. As fotos podem ir para outra pasta, “\(other)”.")
    }

    // MARK: - Ações

    private var destinationFolder: URL {
        guard draft?.copies ?? true else { return request.source }
        return draft?.target?.folderURL ?? preferences.destinationRoot
    }

    private func prepare() async {
        guard let empty = model.draft(for: request) else { return }
        draft = empty
        var contents = model.cards.first?.contents
        if !AppInfo.isDemo { contents = await model.contents(of: request, profile: empty.profile) }
        // O que você já mudou enquanto o cartão era lido continua.
        guard let contents, var read = draft else { return }
        read.read(contents, events: model.appendableSessions)
        withAnimation(.snappy) { draft = read }
        if Demo.importStep > 0 { showsOptions = true }
    }

    private func checkDestination() async {
        let folder = destinationFolder
        if AppInfo.isDemo {
            destination = Destination(name: tr("Imagens › PhotoEditor"), freeSpace: 112_000_000_000)
            return
        }
        destination = await Task.detached(priority: .userInitiated) {
            Destination(name: Finder.displayPath(folder), freeSpace: Volume.freeSpace(at: folder), isInCloud: ICloud.contains(folder))
        }.value
    }

    private func importPhotos() {
        guard let draft, draft.canStart(freeSpace: destination.freeSpace) else { return }
        guard draft.copies, draft.target == nil else {
            start(in: draft.target?.folderURL ?? request.source)
            return
        }
        switch model.destination(eventName: draft.name, date: draft.eventDate) {
        case let .free(folder): start(in: folder)
        case let taken: conflict = taken
        }
    }

    private func start(in folder: URL, joining event: UUID? = nil) {
        guard let draft else { return }
        dismiss()
        model.startImport(draft, folder: folder, joining: event)
    }
}

// MARK: - Opções deste evento

/// O que muda só neste evento. O perfil não muda, e o próximo evento começa de
/// novo com o que está nele.
private struct ImportOptions: View {
    @Environment(Preferences.self) private var preferences
    @Binding var draft: ImportDraft
    var onDone: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Button("Voltar", systemImage: "chevron.backward", action: onDone)
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
                .help("Voltar")
            VStack(alignment: .leading, spacing: 3) {
                Text("Opções deste evento")
                    .font(.title2.weight(.semibold))
                Text("Valem só para ele: o perfil \(draft.profile.name) não muda. Dá para mudar depois, no evento.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 24)
        .padding(.horizontal, 28)

        Form {
            selection
            editing
            Section {
                Picker(selection: $draft.options.quickAnalysis) {
                    Text("Completa").tag(false)
                    Text("Rápida").tag(true)
                } label: {
                    Text("Análise")
                    Text(draft.options.quickAnalysis
                         ? "Pula a pose, o contorno das pessoas e a nota estética. Um pouco menos certeira."
                         : "Mede tudo: a seleção e a edição ficam mais certeiras.")
                }
            }
            files
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(height: ScreenRoom.sheet(500, around: 130))

        HStack {
            Button("Voltar ao Perfil") { draft.resetOptions() }
                .disabled(!draft.hasOwnOptions)
                .help("Tira o que você mudou para este evento")
            Spacer()
            Button("Pronto", action: onDone)
                .keyboardShortcut(.defaultAction)
        }
        .sheetFooter()
    }

    private var selection: some View {
        Section {
            Toggle(isOn: $draft.options.culling.enabled) {
                Text("Pré-selecionar as fotos")
                Text("Marca como rejeitadas as desfocadas, as estouradas e as repetidas. Nada é apagado.")
            }
            .disabled(draft.options.choosesFirst)
            if draft.options.choosesFirst {
                Picker(selection: Binding(get: { draft.options.previewSize ?? draft.options.kind.previewSize }, set: { draft.options.previewSize = $0 })) {
                    ForEach(PreviewSize.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    Text("Tamanho da prévia")
                    Text((draft.options.previewSize ?? draft.options.kind.previewSize).explanation)
                }
            }
            if draft.options.culling.enabled {
                Picker(selection: $draft.options.culling.focusLevel) {
                    ForEach(FocusLevel.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    Text("Foco")
                    Text(draft.options.culling.focusLevel == .off ? tr("Não confere o foco, e a análise fica bem mais rápida.") : draft.options.culling.focusLevel.explanation)
                }
                Picker("Olhos fechados", selection: $draft.options.culling.eyesClosed) {
                    ForEach(RuleAction.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
        }
    }

    private var editing: some View {
        Section {
            Toggle(isOn: $draft.options.editingEnabled) {
                Text("Pré-editar as fotos")
                Text("Grava os ajustes para o Lightroom. Desligado, só as estrelas.")
            }
            if draft.options.editingEnabled {
                if draft.profile.styleBook.isActive {
                    Picker("Estilo", selection: $draft.options.styleOverride) {
                        Text("O de cada câmera").tag(UUID?.none)
                        ForEach(draft.profile.styleBook.styles) { style in
                            Text(style.name).tag(Optional(style.id))
                        }
                    }
                }
                Picker(selection: $draft.options.intensity) {
                    ForEach(StyleIntensity.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    Text("Intensidade")
                    Text(draft.options.intensity.explanation)
                }
                Toggle(isOn: $draft.options.allowMonochrome) {
                    Text("Preto e branco")
                    Text(draft.options.allowMonochrome ? "O app pode deixar fotos em P&B." : "Nenhuma foto em P&B, nem como sugestão.")
                }
            }
        }
    }

    private var files: some View {
        Section {
            if draft.copies {
                LabeledContent("Salvar em") {
                    FolderButton(path: preferences.destinationRootPath) {
                        if let url = Finder.chooseFolder(title: tr("Onde criar as pastas de evento?"), startingAt: preferences.destinationRoot).first {
                            preferences.destinationRootPath = url.path
                        }
                    }
                }
            }
            Toggle(isOn: Binding(get: { draft.createsExportFolder }, set: { isOn in
                draft.createsExportFolder = isOn
                if isOn, preferences.exportRootPath == nil { chooseExportRoot() }
            })) {
                Text("Criar pasta de exportação")
                Text("Com o nome do evento. Por exemplo, na pasta da equipe no Google Drive.")
            }
            if draft.createsExportFolder {
                LabeledContent("Exportar para") {
                    FolderButton(path: preferences.exportRootPath ?? tr("Escolher…")) { chooseExportRoot() }
                }
            }
            if draft.request.isCard {
                Toggle(isOn: $draft.ejects) {
                    Text("Ejetar o cartão depois de copiar")
                    Text("Assim que todas as cópias forem conferidas. A análise continua sem ele.")
                }
            }
        }
    }

    private func chooseExportRoot() {
        if let url = Finder.chooseFolder(
            title: tr("Onde criar as pastas de exportação?"),
            message: tr("Com o Google Drive para computador, escolha a pasta compartilhada da equipe: o que você exportar do Lightroom para lá sobe sozinho.")
        ).first {
            preferences.exportRootPath = url.path
        } else if preferences.exportRootPath == nil {
            draft.createsExportFolder = false
        }
    }
}
