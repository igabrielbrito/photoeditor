import AppKit
import PhotoEditorCore
import SwiftUI

/// Perfis: uma galeria de cartões (como o Início), cada um com a foto de
/// capa do último evento; o perfil abre num formulário no estilo dos Ajustes
/// do Sistema.
struct ProfilesView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            ProfileGallery { id in path = [id] }
                .navigationDestination(for: UUID.self) { id in
                    if model.profile(id) != nil {
                        ProfileEditor(profileID: id)
                            .id(id)
                    } else {
                        ContentUnavailableView("Perfil apagado", systemImage: "slider.horizontal.3")
                    }
                }
        }
        .onAppear {
            // Modo demonstração: abre direto o perfil para as capturas das seções.
            if model.demoScrollTarget != nil, path.isEmpty, let first = model.profiles.first?.id {
                path = [first]
            }
        }
    }
}

/// Todos os perfis, em cartões com foto de capa.
struct ProfileGallery: View {
    @Environment(AppModel.self) private var model
    var open: (UUID) -> Void
    @State private var pendingDelete: Profile?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 320), spacing: 22, alignment: .top)], alignment: .leading, spacing: 26) {
                ForEach(model.profiles) { profile in
                    ProfileCard(profile: profile, cover: model.profileCover(profile.id), detail: detail(for: profile)) {
                        open(profile.id)
                    }
                    .contextMenu {
                        Button("Abrir", systemImage: "slider.horizontal.3") { open(profile.id) }
                        Button("Duplicar", systemImage: "plus.square.on.square") { open(model.addProfile(copying: profile).id) }
                        Divider()
                        Button("Apagar…", systemImage: "trash", role: .destructive) { pendingDelete = profile }
                            .disabled(model.profiles.count <= 1)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Perfis")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Novo Perfil", systemImage: "plus") { open(model.addProfile().id) }
                    .help("Criar um perfil para outro tipo de trabalho")
            }
        }
        .confirmationDialog("Apagar o perfil \"\(pendingDelete?.name ?? "")\"?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button("Apagar", role: .destructive) {
                if let pendingDelete { model.deleteProfile(pendingDelete.id) }
                pendingDelete = nil
            }
        } message: {
            Text("Os presets e exemplos deste perfil serão apagados do PhotoEditor. Suas fotos não são afetadas.")
        }
    }

    private func detail(for profile: Profile) -> String {
        var parts: [String] = []
        let presets = model.presets[profile.id]?.count ?? 0
        let examples = model.exampleCounts[profile.id] ?? 0
        parts.append(presets == 1 ? "1 preset" : "\(presets) presets")
        parts.append(examples == 1 ? "1 exemplo" : "\(examples) exemplos")
        let events = model.sessions.filter { $0.profileID == profile.id }.count
        if events > 0 { parts.append(events == 1 ? "1 evento" : "\(events) eventos") }
        return parts.joined(separator: " · ")
    }
}

/// Cartão de um perfil, no estilo dos álbuns do app Fotos.
private struct ProfileCard: View {
    let profile: Profile
    let cover: URL?
    let detail: String
    var action: () -> Void
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                Color.clear
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .overlay {
                        if let cover {
                            ThumbnailImage(url: cover, contentMode: .fill)
                        } else {
                            ZStack {
                                Rectangle().fill(.fill.tertiary)
                                Image(systemName: profile.symbol)
                                    .font(.system(size: 44))
                                    .foregroundStyle(appearsActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        if cover != nil {
                            Image(systemName: profile.symbol)
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(.black.opacity(0.35), in: Circle())
                                .padding(10)
                                .accessibilityHidden(true)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(profile.name), \(detail)")
    }
}

struct ProfileEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let profileID: UUID
    @State private var confirmClearExamples = false
    @State private var confirmDelete = false

    private var profile: Binding<Profile> {
        Binding(
            get: { model.profile(profileID) ?? Profile.makeDefault() },
            set: { model.save($0) }
        )
    }

    private var presets: [LightroomPreset] { model.presets[profileID] ?? [] }
    private var exampleCount: Int { model.exampleCounts[profileID] ?? 0 }

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                header
                general
                presetsSection
                learningSection
                StylesSection(profileID: profileID, profile: profile)
                precisionSection
                    .id("precision")
                cullingSection
                editingSection
                scenesSection
                    .id("scenes")
                outputSection
            }
            .formStyle(.grouped)
            .onAppear {
                guard let target = model.demoScrollTarget else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    withAnimation { proxy.scrollTo(target, anchor: .top) }
                }
            }
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .navigationTitle(profile.wrappedValue.name)
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("Duplicar Perfil", systemImage: "plus.square.on.square") {
                        _ = model.addProfile(copying: profile.wrappedValue)
                        dismiss()
                    }
                    Divider()
                    Button("Apagar Perfil…", systemImage: "trash", role: .destructive) { confirmDelete = true }
                        .disabled(model.profiles.count <= 1)
                } label: {
                    Label("Ações do perfil", systemImage: "ellipsis")
                }
                .menuIndicator(.hidden)
            }
        }
        .confirmationDialog("Apagar o perfil \"\(profile.wrappedValue.name)\"?", isPresented: $confirmDelete) {
            Button("Apagar", role: .destructive) {
                dismiss()
                model.deleteProfile(profileID)
            }
        } message: {
            Text("Os presets e exemplos deste perfil serão apagados do PhotoEditor. Suas fotos não são afetadas.")
        }
        .confirmationDialog("Esquecer os \(exampleCount) exemplos deste perfil?", isPresented: $confirmClearExamples) {
            Button("Esquecer Exemplos", role: .destructive) { model.clearExamples(of: profileID) }
        } message: {
            Text("As fotos não são apagadas. O perfil volta a usar só o preset padrão até aprender de novo.")
        }
    }

    // MARK: - Seções

    private var header: some View {
        Section {
            HStack(spacing: 16) {
                SymbolTile(symbol: profile.wrappedValue.symbol, size: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(profile.wrappedValue.name)
                        .font(.title2.weight(.semibold))
                    Text("\(presets.count) presets · \(exampleCount) fotos de exemplo · seleção \(profile.wrappedValue.culling.rigor.label.lowercased())")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private var general: some View {
        Section("Geral") {
            TextField("Nome", text: profile.name)
            Picker("Ícone", selection: profile.symbol) {
                ForEach(Self.symbols, id: \.self) { symbol in
                    Label(Self.symbolNames[symbol] ?? symbol, systemImage: symbol).tag(symbol)
                }
            }
            TextField("Início do nome dos eventos", text: profile.eventNamePrefix, prompt: Text("Culto"))
            Picker("Arquivos", selection: profile.importing.fileTypes) {
                ForEach(ImportSettings.FileTypes.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle(isOn: profile.importing.resolveNameCollisionsWithCamera) {
                Text("Diferenciar câmeras com o mesmo nome de arquivo")
                Text("Se duas câmeras gerarem IMG_1234, a segunda vira IMG_1234_6D.")
            }
        }
    }

    private var presetsSection: some View {
        Section {
            if presets.isEmpty {
                Label("Nenhum preset ainda. Importe os presets que você usa neste tipo de trabalho.", systemImage: "camera.filters")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Preset padrão", selection: profile.editing.defaultPresetID) {
                    Text("Nenhum").tag(String?.none)
                    ForEach(presets) { preset in
                        Text(preset.displayName).tag(Optional(preset.id))
                    }
                }
                DisclosureGroup("\(presets.count) presets neste perfil") {
                    ForEach(presets) { preset in
                        LabeledContent {
                            HStack(spacing: 8) {
                                if preset.id == profile.wrappedValue.editing.defaultPresetID {
                                    Text("Padrão")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                                Button("Remover", systemImage: "minus.circle") { model.removePreset(preset, from: profileID) }
                                    .labelStyle(.iconOnly)
                                    .buttonStyle(.borderless)
                                    .help("Remover do perfil")
                            }
                        } label: {
                            Text(preset.displayName)
                        }
                    }
                }
            }
            HStack {
                Button("Importar Presets…") { importPresets(startingAt: nil) }
                Button("Abrir Presets do Lightroom…") { importPresets(startingAt: AppModel.lightroomPresetsFolder) }
            }
        } header: {
            Text("Presets")
        } footer: {
            Text("Arquivos .xmp exportados do Lightroom (ou uma pasta com vários). O preset padrão é usado enquanto o perfil não tiver exemplos suficientes.")
        }
    }

    private var learningSection: some View {
        Section {
            Toggle(isOn: profile.editing.learnFromExamples) {
                Text("Aprender com as minhas edições")
                Text("Usa as fotos que você já editou para escolher o preset e os ajustes de cada foto nova.")
            }
            LabeledContent("Fotos de exemplo") {
                HStack(spacing: 6) {
                    Text("\(exampleCount)").monospacedDigit()
                    if exampleCount < profile.wrappedValue.editing.minimumExamples {
                        Text("(mínimo \(profile.wrappedValue.editing.minimumExamples))")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Stepper(value: profile.editing.minimumExamples, in: 5...500, step: 5) {
                LabeledContent("Mínimo para começar", value: "\(profile.wrappedValue.editing.minimumExamples)")
            }
            Picker(selection: profile.editing.method) {
                ForEach(PredictionMethod.allCases, id: \.self) { method in
                    Text(method == .automatic && report != nil ? "Automático (\(report!.bestMethod.label.lowercased()))" : method.label).tag(method)
                }
            } label: {
                Text("Método")
                Text(profile.wrappedValue.editing.method.explanation)
            }
            Toggle(isOn: profile.editing.suggestDenoise) {
                Text("Sugerir Denoise")
                Text("Marca com a palavra-chave \"PhotoEditor: Denoise sugerido\" as fotos em que você provavelmente usaria Denoise. No Lightroom, filtre por ela e aplique em lote.")
            }
            HStack {
                Button("Adicionar Fotos Editadas…") {
                    if let folder = Finder.chooseFolder(
                        title: "Fotos editadas",
                        message: "Escolha uma pasta exportada do Lightroom com \"Original + Configurações\" (RAW + XMP), ou a pasta de um evento já editado na aba Local.",
                        prompt: "Aprender"
                    ).first {
                        model.learn(fromFolder: folder, profileID: profileID)
                    }
                }
                .disabled(model.learning != nil)
                Button("Esquecer Exemplos…") { confirmClearExamples = true }
                    .disabled(exampleCount == 0)
            }
        } header: {
            Text("Aprendizado")
        } footer: {
            Text("Depois de editar um evento no Lightroom, use \"Aprender com as Correções\" na tela do evento: o app aprende com o que você mudou e fica melhor a cada evento.")
        }
    }

    private var report: LearningReport? { model.reports[profileID] }

    private var trainingState: TrainingState? {
        guard let training = model.training, training.profileID == profileID else { return nil }
        return training
    }

    private var precisionSection: some View {
        Section {
            if let trainingState {
                VStack(alignment: .leading, spacing: 6) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        HStack {
                            Text(trainingState.stage)
                            Spacer()
                            Text([Format.percent(trainingState.fraction), Remaining.estimate(fraction: trainingState.fraction, startedAt: trainingState.startedAt, now: context.date)].compactMap { $0 }.joined(separator: " · "))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    ProgressView(value: trainingState.fraction)
                }
                .padding(.vertical, 2)
            } else if let report, let best = report.best {
                LabeledContent("Melhor método", value: report.bestMethod.label)
                if let accuracy = best.presetAccuracy {
                    LabeledContent("Preset certo", value: Format.percent(accuracy))
                }
                if let exposure = best.exposureError {
                    LabeledContent("Exposição (erro médio)") {
                        Text("\(Format.decimal(exposure)) EV\(report.baseline.exposureError.map { "  ·  só o preset: \(Format.decimal($0)) EV" } ?? "")")
                            .monospacedDigit()
                    }
                }
                if let temperature = best.temperatureError {
                    LabeledContent("Temperatura (erro médio)") {
                        Text("\(Int(temperature.rounded())) K\(best.temperatureMiredError.map { "  ·  \(Int($0.rounded())) mired" } ?? "")")
                            .monospacedDigit()
                    }
                    .help("Mired é a escala em que o olho percebe a cor: 10 mired ≈ 150 K numa luz de 3200 K e ≈ 300 K à luz do dia. Fotos em P&B não entram nessa conta.")
                }
                if let recent = report.recent, let events = report.recentEventCount {
                    LabeledContent {
                        Text(Self.summary(recent))
                            .monospacedDigit()
                    } label: {
                        Text("Eventos recentes")
                        Text(events == 1 ? "O último evento: o seu estilo de hoje" : "Os \(events) últimos eventos: o seu estilo de hoje")
                    }
                }
                if let tint = best.tintError {
                    LabeledContent("Matiz (erro médio)", value: Format.decimal(tint, digits: 1))
                }
                if let denoise = best.denoiseAccuracy {
                    LabeledContent("Denoise certo", value: Format.percent(denoise))
                }
                if let monochrome = best.monochromeAccuracy {
                    LabeledContent("P&B certo", value: Format.percent(monochrome))
                }
                if let equipment = report.equipment, !equipment.isEmpty {
                    DisclosureGroup("Câmeras e lentes (\(equipment.count))") {
                        ForEach(equipment, id: \.name) { insight in
                            LabeledContent {
                                Text(insight.summary)
                                    .multilineTextAlignment(.trailing)
                            } label: {
                                Label {
                                    Text(insight.name)
                                    Text("\(Format.photos(insight.count)) de exemplo")
                                } icon: {
                                    Image(systemName: insight.kind == .camera ? "camera" : "camera.aperture")
                                }
                            }
                        }
                    }
                }
                if let corrections = report.corrections, !corrections.isEmpty {
                    DisclosureGroup("Ajustes corrigidos pela câmera, lente e luz") {
                        ForEach(corrections, id: \.key) { correction in
                            LabeledContent(AdjustmentName.label(correction.key)) {
                                Text("erro \(Format.percent(correction.improvement)) menor · \(correction.kind == .trees ? "árvores" : "linear")")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let styles = report.styles, !styles.isEmpty {
                    DisclosureGroup("Por estilo") {
                        ForEach(styles, id: \.styleID) { style in
                            LabeledContent(style.name) {
                                Text(Self.summary(style.metrics))
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                if let confusions = report.confusions, !confusions.isEmpty {
                    DisclosureGroup("Presets que ele troca") {
                        ForEach(Array(confusions.enumerated()), id: \.offset) { _, pair in
                            LabeledContent {
                                Text(pair.nearlyEqual ? "quase iguais: não pesa" : "diferentes: vale ensinar")
                                    .foregroundStyle(pair.nearlyEqual ? Color.secondary : Color.orange)
                            } label: {
                                Text("\(pair.actualName) → \(pair.predictedName)")
                                Text("\(pair.count)× você usou o primeiro e ele escolheu o segundo")
                            }
                        }
                    }
                }
                if !report.perPreset.isEmpty {
                    DisclosureGroup("Por preset") {
                        ForEach(report.perPreset, id: \.presetID) { item in
                            LabeledContent(item.name, value: "\(Format.percent(item.accuracy)) de \(item.count)")
                        }
                    }
                }
                if report.results.count > 1 {
                    DisclosureGroup("Comparar métodos") {
                        ForEach(report.results, id: \.method) { result in
                            LabeledContent(result.method.label) {
                                Text([
                                    result.metrics.presetAccuracy.map { "preset \(Format.percent($0))" },
                                    result.metrics.exposureError.map { "\(Format.decimal($0)) EV" }
                                ].compactMap { $0 }.joined(separator: " · "))
                                .monospacedDigit()
                            }
                        }
                    }
                }
                Text("Avaliado em \(Format.photos(report.evaluatedCount))\(report.groupedByEvent ? " de \(report.eventCount) eventos" : ""), em \(Format.shortDay(report.createdAt))\(report.duration.map { ". O treino levou \(Format.seconds($0))" } ?? "").")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if report.exampleCount > 0, (report.currentExampleCount ?? 0) < report.exampleCount {
                    Label("\(report.currentExampleCount ?? 0) de \(report.exampleCount) exemplos têm a análise da versão atual (lente, abertura e luz). Adicione de novo as pastas de exemplo e treine: é isso que deixa o app aprender o que muda por câmera e lente.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(exampleCount >= LearningTrainer.minimumExamples
                    ? "Ainda não avaliado. Toque em Treinar e Avaliar."
                    : "Adicione pelo menos \(LearningTrainer.minimumExamples) fotos editadas para medir a precisão.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Treinar e Avaliar") { model.train(profileID: profileID) }
                    .disabled(model.training != nil || exampleCount < LearningTrainer.minimumExamples)
                if let report {
                    Button("Copiar Relatório") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(report.text, forType: .string)
                    }
                }
            }
        } header: {
            Text("Precisão")
        } footer: {
            Text("O app separa parte das suas fotos, edita sozinho sem olhar a resposta e compara com o que você fez. O relatório tem só números, sem fotos.")
        }
    }

    /// "preset 80% · 0,30 EV · 9 mired"
    static func summary(_ metrics: LearningMetrics) -> String {
        [
            metrics.presetAccuracy.map { "preset \(Format.percent($0))" },
            metrics.exposureError.map { "\(Format.decimal($0)) EV" },
            metrics.temperatureMiredError.map { "\(Int($0.rounded())) mired" }
        ].compactMap { $0 }.joined(separator: " · ")
    }

    private var cullingSection: some View {
        Section {
            Toggle("Pré-selecionar fotos", isOn: profile.culling.enabled)
            Toggle(isOn: profile.culling.useLearning) {
                Text("Escolher como eu escolho")
                Text("Aprende com as fotos que você revisou e decide como você decidiria, quando acerta mais que as regras.")
            }
            if profile.wrappedValue.culling.useLearning {
                LearningStatusLabel(state: model.selectionLearning[profile.wrappedValue.id])
            }
            Picker("Rigor", selection: profile.culling.rigor) {
                ForEach(Rigor.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker(selection: profile.culling.focusLevel) {
                ForEach(FocusLevel.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Label {
                    Text("Foco")
                    Text(profile.wrappedValue.culling.focusLevel.explanation)
                } icon: {
                    Image(systemName: "scope")
                }
            }
            if profile.wrappedValue.culling.focusLevel != .off {
                Picker("Onde precisa estar o foco", selection: profile.culling.focusTarget) {
                    ForEach(FocusTarget.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle(isOn: profile.culling.focusPerCamera) {
                    Text("Comparar cada câmera separadamente")
                    Text("Fotos de voluntários com outra câmera e foco manual não são julgadas pelas suas.")
                }
            }
            rulePicker("Desfocadas ou tremidas", symbol: "camera.metering.unknown", selection: profile.culling.blur)
            rulePicker("Estouradas ou muito escuras", symbol: "sun.max", selection: profile.culling.badExposure)
            rulePicker("Repetidas em sequência", symbol: "square.on.square", selection: profile.culling.duplicates)
            if profile.wrappedValue.culling.duplicates != .ignore {
                Stepper(value: profile.culling.keepPerSequence, in: 1...5) {
                    LabeledContent("Manter por sequência", value: "\(profile.wrappedValue.culling.keepPerSequence)")
                }
            }
            rulePicker("Olhos fechados", symbol: "eye.slash", selection: profile.culling.eyesClosed)
            rulePicker("Caretas", symbol: "face.dashed", selection: profile.culling.expression)
            rulePicker("Foco fora do olho ou do rosto", symbol: "eye.trianglebadge.exclamationmark", selection: profile.culling.missedFocus)
            rulePicker("Rosto cortado na borda", symbol: "crop", selection: profile.culling.croppedFace)
            reviewLessons
        } header: {
            Text("Pré-seleção")
        } footer: {
            Text("Careta é olho semicerrado ou boca torta no meio de uma palavra. Em sequências, o app fica com a foto de melhor expressão e rosto mais nítido. Em cultos, muita gente fecha os olhos orando ou adorando: \"Só marcar\" deixa a decisão com você.")
        }
    }

    /// O que as suas revisões (manter/rejeitar) já ensinaram.
    @ViewBuilder
    private var reviewLessons: some View {
        if let result = model.reviewResults[profileID], result.reviewed > 0 {
            DisclosureGroup {
                if result.lessons.isEmpty {
                    Text("Ainda nada mudou: o app ajusta depois de algumas revisões com o mesmo padrão.")
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(result.lessons.enumerated()), id: \.offset) { _, lesson in
                    HStack {
                        Label(lesson.text, systemImage: "sparkles")
                        Spacer()
                        if let reason = lesson.rescuedReason, profile.wrappedValue.culling.action(for: reason) == .reject {
                            Button("Só Marcar") { profile.wrappedValue.culling.setAction(.flag, for: reason) }
                                .help("Passa a só marcar essas fotos, sem rejeitar")
                        }
                    }
                }
                Button("Esquecer Revisões", role: .destructive) { model.forgetReviews(profileID: profileID) }
                    .help("Apaga as revisões guardadas e desfaz o que foi aprendido com elas")
            } label: {
                Label {
                    Text("Aprendido com as suas revisões")
                    Text("\(result.reviewed) revisadas · \(Format.photos(result.rescued)) salvas")
                } icon: {
                    Image(systemName: "hand.thumbsup")
                }
            }
        }
    }

    private func rulePicker(_ title: String, symbol: String, selection: Binding<RuleAction>) -> some View {
        Picker(selection: selection) {
            ForEach(RuleAction.allCases, id: \.self) { Text($0.label).tag($0) }
        } label: {
            Label(title, systemImage: symbol)
        }
    }

    private var editingSection: some View {
        Section("Pré-edição") {
            Toggle("Pré-editar fotos", isOn: profile.editing.enabled)
            Picker(selection: profile.editing.cropping) {
                ForEach(CroppingMode.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Text("Recorte")
                Text(profile.wrappedValue.editing.cropping.explanation)
            }
            Toggle(isOn: profile.editing.copyEventEdits) {
                Text("Repetir as suas edições na mesma cena do evento")
                Text("Depois de \"Aprender com as Correções\", as fotos da mesma cena ficam iguais às que você editou; só a exposição e o balanço de branco se ajustam a cada foto.")
            }
            Picker(selection: profile.editing.recency) {
                ForEach(RecencyPreference.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Text("Edições recentes pesam mais")
                Text(profile.wrappedValue.editing.recency.explanation)
            }
            Toggle(isOn: profile.editing.harmonizeExposure) {
                Text("Uniformizar exposição")
                Text("Aproxima o brilho de cada foto do brilho típico do evento.")
            }
            Toggle(isOn: profile.editing.exposureBySubject) {
                Text("Medir a exposição pelo rosto e pelas pessoas")
                Text("No palco, o fundo escuro não faz o app clarear a foto: o que precisa ficar certo é quem está na luz.")
            }
            Toggle(isOn: profile.editing.protectHighlights) {
                Text("Não estourar o rosto")
                Text("Limita a correção para as partes claras do assunto não estourarem.")
            }
            Toggle(isOn: profile.editing.protectBlacks) {
                Text("Proteger os pretos em fundo escuro")
                Text("Segura a correção quando o assunto já está bem iluminado e baixa os Pretos quando precisar clarear.")
            }
            if profile.wrappedValue.editing.harmonizeExposure {
                LabeledContent("Intensidade") {
                    Slider(value: profile.editing.exposureStrength, in: 0...1)
                        .frame(maxWidth: 220)
                }
                Picker("Correção máxima", selection: profile.editing.maxExposureShift) {
                    Text("0,5 EV").tag(0.5)
                    Text("1 EV").tag(1.0)
                    Text("1,5 EV").tag(1.5)
                    Text("2 EV").tag(2.0)
                }
            }
            Toggle(isOn: profile.editing.harmonizeWhiteBalance) {
                Text("Uniformizar temperatura de cor")
                Text("Útil quando a câmera estava em balanço automático e a luz do palco mudava. Não age se o preset já fixa a temperatura.")
            }
            if profile.wrappedValue.editing.harmonizeWhiteBalance {
                LabeledContent("Intensidade") {
                    Slider(value: profile.editing.whiteBalanceStrength, in: 0...1)
                        .frame(maxWidth: 220)
                }
            }
        }
    }

    private var monochromePresets: [LightroomPreset] { presets.filter(Monochrome.isMonochrome) }

    private var automaticMonochromeName: String {
        Monochrome.preferredPreset(presets: presets, examples: [], configuredID: nil)?.name ?? "botão P&B do Lightroom"
    }

    private var scenesSection: some View {
        Section {
            Picker(selection: profile.editing.sceneRules.backstage) {
                ForEach(SceneAction.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Label {
                    Text("Bastidores e voluntários")
                    Text("Câmera, tripé, computador, mesa de som.")
                } icon: {
                    Image(systemName: SceneCategory.backstage.symbol)
                }
            }
            Picker(selection: profile.editing.sceneRules.strangeColor) {
                ForEach(SceneAction.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Label {
                    Text("Cor estranha")
                    Text("Luz de LED muito forte, pele roxa, azul ou verde.")
                } icon: {
                    Image(systemName: "paintpalette")
                }
            }
            Picker("Preset P&B", selection: profile.editing.sceneRules.monochromePresetID) {
                Text("Automático (\(automaticMonochromeName))").tag(String?.none)
                ForEach(monochromePresets.isEmpty ? presets : monochromePresets) { preset in
                    Text(preset.displayName).tag(Optional(preset.id))
                }
            }
            Toggle(isOn: profile.editing.doubleCheck) {
                Text("Conferir com os dois métodos")
                Text("Quando as fotos parecidas e o modelo treinado discordam, a foto ganha \"PhotoEditor: revisar edição\" e a outra versão fica como sugestão.")
            }
            Toggle(isOn: profile.editing.consistentScenes) {
                Text("Mesmo preset e temperatura na mesma cena")
                Text("Fotos seguidas da mesma cena ficam com o preset da maioria e com a temperatura alinhada.")
            }
            Picker(selection: profile.editing.alternativeOutput) {
                ForEach(AlternativeOutput.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Text("Versões sugeridas")
                Text(profile.wrappedValue.editing.alternativeOutput.explanation)
            }
        } header: {
            Text("Cenas e sugestões")
        } footer: {
            Text("O que você faz nas suas fotos tem prioridade: se você costuma deixar bastidores coloridos, o P&B vira só sugestão.")
        }
    }

    private var outputSection: some View {
        Section {
            Picker(selection: profile.output.rejectMarking) {
                ForEach(OutputSettings.RejectMarking.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Text("Fotos rejeitadas")
                Text(profile.wrappedValue.output.rejectMarking.explanation)
            }
            Toggle(isOn: profile.output.writeKeywords) {
                Text("Palavras-chave com o motivo")
                Text("Ex.: \"PhotoEditor: desfocada\". Dá para filtrar no Lightroom.")
            }
            Picker("Estrelas nas mantidas", selection: profile.output.keptRating) {
                Text("Nenhuma").tag(0)
                ForEach(1...5, id: \.self) { Text(String(repeating: "★", count: $0)).tag($0) }
            }
            Picker("Estrelas nos destaques", selection: profile.output.highlightRating) {
                Text("Desligado").tag(0)
                ForEach(1...5, id: \.self) { Text(String(repeating: "★", count: $0)).tag($0) }
            }
        } header: {
            Text("Marcações no Lightroom")
        } footer: {
            Text("Destaques são as 10% melhores fotos mantidas do evento. Quando você muda a nota de uma foto no Lightroom, o app passa a usar a sua decisão.")
        }
    }

    // MARK: - Ações

    private func importPresets(startingAt folder: URL?) {
        let urls = Finder.chooseFolder(
            title: "Importar presets",
            message: "Escolha arquivos .xmp de presets ou pastas com eles.",
            prompt: "Importar",
            startingAt: folder,
            allowFiles: true,
            allowMultiple: true,
            fileExtensions: ["xmp"]
        )
        guard !urls.isEmpty else { return }
        model.importPresets(urls, into: profileID)
    }

    static let symbols = ["music.mic", "person.2", "camera.aperture", "heart", "leaf", "building.2", "airplane", "sparkles", "person.crop.square", "figure.2.and.child.holdinghands"]
    static let symbolNames: [String: String] = [
        "music.mic": "Culto ou show",
        "person.2": "Casal",
        "camera.aperture": "Geral",
        "heart": "Casamento",
        "leaf": "Natureza",
        "building.2": "Cidade",
        "airplane": "Viagem",
        "sparkles": "Evento",
        "person.crop.square": "Retrato",
        "figure.2.and.child.holdinghands": "Família"
    ]
}
