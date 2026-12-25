import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

// As quatro partes do perfil. O que quase ninguém muda fica em "Avançado", no
// fim de cada uma.

// MARK: - Estilo

/// O visual do perfil: presets, fotos de exemplo, o estilo de cada fotógrafo e
/// quanto o app acerta.
struct ProfileStylePart: View {
    @Environment(AppModel.self) private var model
    let profileID: UUID
    @Binding var profile: Profile
    @State private var confirmsForgetting = false

    private var presets: [LightroomPreset] { model.presets[profileID] ?? [] }
    private var examples: Int { model.exampleCounts[profileID] ?? 0 }

    var body: some View {
        identity
        presetsSection
        examplesSection
        StylesSection(profileID: profileID, profile: $profile)
        ProfilePrecisionSection(profileID: profileID, examples: examples)
            .id("precision")
        advanced
    }

    private var identity: some View {
        Section {
            TextField("Nome", text: $profile.name)
            Picker("Ícone", selection: $profile.symbol) {
                ForEach(Self.symbols) { symbol in
                    Label(symbol.label, systemImage: symbol.id).tag(symbol.id)
                }
            }
            TextField("Início do nome dos eventos", text: $profile.eventNamePrefix, prompt: Text("Culto"))
        } footer: {
            Text("O app sugere o resto do nome pela data das fotos: \(EventNaming.suggestedName(prefix: profile.eventNamePrefix, date: Date(), language: model.sessions.namesLanguage)).")
        }
    }

    private var presetsSection: some View {
        Section {
            if presets.isEmpty {
                Label("Nenhum preset ainda. Importe os que você usa neste tipo de trabalho.", systemImage: "camera.filters")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Preset padrão", selection: $profile.editing.defaultPresetID) {
                    Text("Nenhum").tag(String?.none)
                    ForEach(presets) { preset in
                        Text(preset.displayName).tag(Optional(preset.id))
                    }
                }
                DisclosureGroup(presets.count == 1 ? "1 preset neste perfil" : "\(Format.number(presets.count)) presets neste perfil") {
                    ForEach(presets) { preset in
                        LabeledContent(preset.displayName) {
                            HStack(spacing: 8) {
                                if preset.id == profile.editing.defaultPresetID { Text("Padrão") }
                                Button("Remover", systemImage: "minus.circle") { model.removePreset(preset, from: profileID) }
                                    .labelStyle(.iconOnly)
                                    .buttonStyle(.borderless)
                                    .help("Remover do perfil")
                            }
                        }
                    }
                }
            }
            HStack {
                Button("Importar Presets…") { model.choosePresets(for: profileID) }
                Button("Abrir Presets do Lightroom…") { model.choosePresets(for: profileID, startingAt: AppModel.lightroomPresetsFolder) }
            }
        } header: {
            Text("Presets")
        } footer: {
            Text("Arquivos .xmp exportados do Lightroom, ou uma pasta com vários. O preset padrão vale enquanto o perfil não tiver fotos de exemplo suficientes.")
        }
    }

    private var examplesSection: some View {
        Section {
            Toggle(isOn: $profile.editing.learnFromExamples) {
                Text("Aprender com as minhas edições")
                Text("Escolhe o preset e os ajustes de cada foto nova pelo que você fez nas parecidas.")
            }
            LabeledContent("Fotos de exemplo") {
                Text(examples < profile.editing.minimumExamples ? tr("\(Format.number(examples)) de \(Format.number(profile.editing.minimumExamples)) para começar") : Format.number(examples))
                    .monospacedDigit()
            }
            HStack {
                Button("Adicionar Fotos Editadas…") { model.chooseExamples(for: profileID) }
                    .disabled(model.learning != nil)
                Button("Esquecer Exemplos…") { confirmsForgetting = true }
                    .disabled(examples == 0)
                    .confirmationDialog(examples == 1 ? "Esquecer a foto de exemplo?" : "Esquecer as \(Format.number(examples)) fotos de exemplo?", isPresented: $confirmsForgetting) {
                        Button("Esquecer Exemplos", role: .destructive) { model.clearExamples(of: profileID) }
                    } message: {
                        Text("O perfil volta a usar só o preset padrão até aprender de novo. As suas fotos não mudam, e uma cópia do que foi aprendido fica guardada em Ajustes > Dados.")
                    }
            }
        } header: {
            Text("Aprendizado")
        } footer: {
            Text("Depois de editar um evento no Lightroom, abra ele aqui: o app oferece aprender com o que você mudou.")
        }
    }

    private var advanced: some View {
        Section {
            DisclosureGroup("Avançado") {
                Picker(selection: $profile.editing.method) {
                    ForEach(PredictionMethod.allCases, id: \.self) { method in
                        if method == .automatic, let best = model.reports[profileID]?.bestMethod {
                            Text("Automático (\(best.label.lowercased()))").tag(method)
                        } else {
                            Text(method.label).tag(method)
                        }
                    }
                } label: {
                    Text("Como escolher os ajustes")
                    Text(profile.editing.method.explanation)
                }
                Stepper(value: $profile.editing.minimumExamples, in: 5...500, step: 5) {
                    LabeledContent("Exemplos para começar a aprender", value: Format.number(profile.editing.minimumExamples))
                }
                Picker(selection: $profile.editing.recency) {
                    ForEach(RecencyPreference.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    Text("Edições recentes pesam mais")
                    Text(profile.editing.recency.explanation)
                }
            }
        }
    }

    private struct Symbol: Identifiable {
        let id: String
        let label: String
    }

    private static let symbols: [Symbol] = [
        Symbol(id: "music.mic", label: tr("Culto ou show")), Symbol(id: "person.2", label: tr("Casal")),
        Symbol(id: "camera.aperture", label: tr("Geral")), Symbol(id: "heart", label: tr("Casamento")),
        Symbol(id: "leaf", label: tr("Natureza")), Symbol(id: "building.2", label: tr("Cidade")),
        Symbol(id: "airplane", label: tr("Viagem")), Symbol(id: "sparkles", label: tr("Evento")),
        Symbol(id: "person.crop.square", label: tr("Retrato")), Symbol(id: "figure.2.and.child.holdinghands", label: tr("Família"))
    ]
}

/// Quanto o app acerta, medido com as suas fotos.
private struct ProfilePrecisionSection: View {
    @Environment(AppModel.self) private var model
    let profileID: UUID
    let examples: Int

    private var report: LearningReport? { model.reports[profileID] }
    private var training: TrainingState? { model.training?.profileID == profileID ? model.training : nil }

    var body: some View {
        Section {
            if let training {
                progress(training)
            } else if let report, let best = report.best {
                if let accuracy = best.presetAccuracy {
                    LabeledContent("Preset certo", value: Format.percent(accuracy))
                }
                if let exposure = best.exposureError {
                    LabeledContent("Erro médio na exposição") {
                        Text("\(Format.decimal(exposure)) EV\(report.baseline.exposureError.map { tr(" (só com o preset: \(Format.decimal($0)) EV)") } ?? "")")
                            .monospacedDigit()
                    }
                }
                if let temperature = best.temperatureError {
                    LabeledContent("Erro médio na temperatura", value: "\(Format.number(Int(temperature.rounded()))) K")
                }
                if let recent = report.recent, let events = report.recentEventCount {
                    LabeledContent {
                        Text(Self.summary(recent)).monospacedDigit()
                    } label: {
                        Text(events == 1 ? "No último evento" : "Nos \(events) últimos eventos")
                    }
                }
                details(report, best)
            } else {
                Text(examples >= LearningTrainer.minimumExamples
                    ? "Ainda não medida. Clique em Treinar e Avaliar."
                    : "Adicione pelo menos \(LearningTrainer.minimumExamples) fotos editadas para medir.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Treinar e Avaliar") { model.train(profileID: profileID) }
                    .disabled(model.training != nil || examples < LearningTrainer.minimumExamples)
                if let report {
                    Button("Copiar Relatório") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(report.technicalText, forType: .string)
                    }
                    .help("Só números, sem fotos")
                }
            }
        } header: {
            Text("Precisão")
        } footer: {
            Text("O app edita as suas fotos sem olhar a resposta e compara o resultado final com o que você fez.")
        }
    }

    private func progress(_ training: TrainingState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack {
                    Text(training.stage)
                    Spacer()
                    Text([Format.percent(training.fraction), Remaining.estimate(fraction: training.fraction, startedAt: training.startedAt, now: context.date)].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            ProgressView(value: training.fraction)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func details(_ report: LearningReport, _ best: LearningMetrics) -> some View {
        DisclosureGroup("Detalhes") {
            LabeledContent("Melhor método", value: report.bestMethod.label)
            if let tint = best.tintError { LabeledContent("Erro médio no matiz", value: Format.decimal(tint, digits: 1)) }
            if let denoise = best.denoiseAccuracy { LabeledContent("Denoise certo", value: Format.percent(denoise)) }
            if let monochrome = best.monochromeAccuracy { LabeledContent("P&B certo", value: Format.percent(monochrome)) }
            Text(report.measurementNote)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if report.exampleCount > 0, (report.currentExampleCount ?? 0) < report.exampleCount {
                Label("\(Format.number(report.currentExampleCount ?? 0)) de \(Format.number(report.exampleCount)) exemplos têm a análise desta versão. Adicione as pastas de exemplo de novo para o app aprender o que muda por câmera e lente.", systemImage: "info.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        if let equipment = report.equipment, !equipment.isEmpty {
            DisclosureGroup("Câmeras e lentes (\(equipment.count))") {
                ForEach(equipment, id: \.name) { insight in
                    LabeledContent {
                        Text(insight.summary).multilineTextAlignment(.trailing)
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
                    LabeledContent(AdjustmentName.label(correction.key), value: tr("erro \(Format.percent(correction.improvement)) menor"))
                }
            }
        }
        if let styles = report.styles, !styles.isEmpty {
            DisclosureGroup("Por estilo") {
                ForEach(styles, id: \.styleID) { style in
                    LabeledContent(style.name) { Text(Self.summary(style.metrics)).monospacedDigit() }
                }
            }
        }
        if let confusions = report.confusions, !confusions.isEmpty {
            DisclosureGroup("Presets que ele troca") {
                ForEach(Array(confusions.enumerated()), id: \.offset) { _, pair in
                    LabeledContent {
                        Text(pair.nearlyEqual ? "quase iguais: não pesa" : "diferentes: vale ensinar")
                    } label: {
                        Text("\(pair.actualName) → \(pair.predictedName)")
                        Text("Você usou o primeiro, e ele escolheu o segundo em \(Format.photos(pair.count))")
                    }
                }
            }
        }
        if !report.perPreset.isEmpty {
            DisclosureGroup("Por preset") {
                ForEach(report.perPreset, id: \.presetID) { item in
                    LabeledContent(item.name, value: tr("\(Format.percent(item.accuracy)) de \(Format.number(item.count))"))
                }
            }
        }
        if report.results.count > 1 {
            DisclosureGroup("Comparar métodos") {
                ForEach(report.results, id: \.method) { result in
                    LabeledContent(result.method.label) { Text(Self.summary(result.metrics)).monospacedDigit() }
                }
            }
        }
    }

    /// "preset certo em 80% · erro de 0,30 EV e 210 K"
    static func summary(_ metrics: LearningMetrics) -> String {
        let errors = [metrics.exposureError.map { "\(Format.decimal($0)) EV" }, metrics.temperatureError.map { "\(Format.number(Int($0.rounded()))) K" }].compactMap { $0 }
        return [
            metrics.presetAccuracy.map { tr("preset certo em \(Format.percent($0))") },
            errors.isEmpty ? nil : tr("erro de \(Format.list(errors))")
        ].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - Seleção

/// Quais fotos ficam: o seu critério e as regras.
struct ProfileSelectionPart: View {
    @Environment(AppModel.self) private var model
    let profileID: UUID
    @Binding var profile: Profile
    @State private var confirmsForgetting = false

    var body: some View {
        Section {
            Toggle(isOn: $profile.culling.enabled) {
                Text("Pré-selecionar as fotos")
                Text("Desligado, todas as fotos ficam mantidas.")
            }
        }

        Section {
            Toggle(isOn: $profile.culling.useLearning) {
                Text("Escolher como eu escolho")
                Text("Aprende com as fotos que você revisou e decide como você, quando acerta mais que as regras.")
            }
            if profile.culling.useLearning {
                LearningStatusLabel(state: model.selectionLearning[profileID])
            }
            ForEach(model.eventsStillAside(of: profileID)) { AsideEventRow(event: $0) }
            lessons
        } header: {
            Text("Seu critério")
        }
        .disabled(!profile.culling.enabled)

        Section {
            Picker(selection: $profile.culling.focusLevel) {
                ForEach(FocusLevel.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Text("Foco")
                Text(profile.culling.focusLevel.explanation)
            }
            ForEach(SelectionRule.allCases) { rule in
                Picker(selection: $profile.culling[dynamicMember: rule.setting]) {
                    ForEach(RuleAction.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    Label(rule.label, systemImage: rule.symbol)
                }
            }
            Toggle(isOn: $profile.culling.keepOnePerMoment) {
                Text("Nunca deixar um momento sem foto")
                Text("Se todas têm problema, a melhor fica, marcada como “Única do momento”.")
            }
        } header: {
            Text("O que fazer com cada problema")
        } footer: {
            Text("Em sequências, fica a foto com a melhor expressão e o rosto mais nítido. Em cultos, muita gente fecha os olhos orando: “Só marcar” deixa a decisão com você.")
        }
        .disabled(!profile.culling.enabled)

        Section {
            DisclosureGroup("Avançado") {
                Picker("Rigor das regras", selection: $profile.culling.rigor) {
                    ForEach(Rigor.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Onde conferir o foco", selection: $profile.culling.focusTarget) {
                    ForEach(FocusTarget.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .disabled(profile.culling.focusLevel == .off)
                Toggle(isOn: $profile.culling.focusPerCamera) {
                    Text("Comparar cada câmera separadamente")
                    Text("Fotos de voluntários com outra câmera e foco manual não são julgadas pelas suas.")
                }
                .disabled(profile.culling.focusLevel == .off)
                Stepper(value: $profile.culling.keepPerSequence, in: 1...5) {
                    LabeledContent("Manter por sequência", value: Format.photos(profile.culling.keepPerSequence))
                }
                .disabled(profile.culling.duplicates == .ignore)
            }
        }
        .disabled(!profile.culling.enabled)
    }

    /// O que as suas revisões já ensinaram às regras.
    @ViewBuilder
    private var lessons: some View {
        if let result = model.reviewResults[profileID], result.reviewed > 0 {
            DisclosureGroup {
                if result.lessons.isEmpty {
                    Text("As regras não mudaram: o app ajusta depois de algumas revisões com o mesmo padrão.")
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(result.lessons.enumerated()), id: \.offset) { _, lesson in
                    LabeledContent(lesson.text) {
                        if let reason = lesson.rescuedReason, profile.culling.action(for: reason) == .reject {
                            Button("Só Marcar") { profile.culling.setAction(.flag, for: reason) }
                                .help("Passa a só marcar essas fotos, sem rejeitar")
                        }
                    }
                }
                Button("Esquecer Revisões…") { confirmsForgetting = true }
                    .confirmationDialog("Esquecer as revisões deste perfil?", isPresented: $confirmsForgetting) {
                        Button("Esquecer Revisões", role: .destructive) { model.forgetReviews(profileID: profileID) }
                    } message: {
                        Text("O app esquece o seu critério e volta a usar só as regras. O que você manteve ou rejeitou nos eventos não muda, e uma cópia do que foi aprendido fica guardada em Ajustes > Dados.")
                    }
            } label: {
                Text("Aprendido com as suas revisões")
                Text(reviewed(result.reviewed, rescued: result.rescued))
            }
        }
    }

    private func reviewed(_ count: Int, rescued: Int) -> String {
        let photos = count == 1 ? tr("1 foto revisada") : tr("\(Format.photos(count)) revisadas")
        return rescued == 0 ? photos : tr("\(photos), \(Format.number(rescued)) que o app tinha rejeitado e você manteve")
    }
}

// MARK: - Edição

/// O que o app acerta em cada foto, além do visual do estilo.
struct ProfileEditingPart: View {
    @Environment(AppModel.self) private var model
    let profileID: UUID
    @Binding var profile: Profile

    private var presets: [LightroomPreset] { model.presets[profileID] ?? [] }

    var body: some View {
        Section {
            Toggle(isOn: $profile.editing.enabled) {
                Text("Pré-editar as fotos")
                Text("Grava os ajustes para o Lightroom. Desligado, só as estrelas.")
            }
        }

        Section {
            Picker(selection: $profile.editing.intensity) {
                ForEach(StyleIntensity.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Text("Intensidade")
                Text(profile.editing.intensity.explanation)
            }
            Toggle(isOn: $profile.editing.allowMonochrome) {
                Text("Preto e branco")
                Text(profile.editing.allowMonochrome ? "O app pode deixar fotos em P&B." : "Nenhuma foto em P&B, nem como sugestão.")
            }
        } header: {
            Text("Cada evento novo começa com")
        } footer: {
            Text("Dá para mudar em cada evento, na importação ou depois.")
        }
        .disabled(!profile.editing.enabled)

        Section {
            Toggle(isOn: $profile.editing.harmonizeExposure) {
                Text("Uniformizar a exposição")
                Text("Aproxima o brilho de cada foto do brilho típico do evento.")
            }
            Toggle(isOn: $profile.editing.harmonizeWhiteBalance) {
                Text("Uniformizar a temperatura de cor")
                Text("Para quando a câmera estava no balanço automático e a luz do palco mudava.")
            }
            Toggle(isOn: $profile.editing.copyEventEdits) {
                Text("Repetir as suas edições na mesma cena")
                Text("Depois que o app aprende com as suas correções, as fotos da mesma cena ficam iguais às que você editou.")
            }
            Picker(selection: $profile.editing.cropping) {
                ForEach(CroppingMode.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Text("Recorte")
                Text(profile.editing.cropping.explanation)
            }
        } header: {
            Text("Em cada foto")
        }
        .disabled(!profile.editing.enabled)

        scenes
            .id("scenes")
            .disabled(!profile.editing.enabled)

        advanced
            .disabled(!profile.editing.enabled)
    }

    private var scenes: some View {
        Section {
            Picker(selection: $profile.editing.sceneRules.backstage) {
                ForEach(SceneAction.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Text("Bastidores e voluntários")
                Text("Câmera, tripé, computador, mesa de som.")
            }
            Picker(selection: $profile.editing.sceneRules.strangeColor) {
                ForEach(SceneAction.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Text("Cor estranha")
                Text("Luz de LED muito forte, pele roxa, azul ou verde.")
            }
            Picker("Preset P&B", selection: $profile.editing.sceneRules.monochromePresetID) {
                Text("Automático (\(automaticMonochromeName))").tag(String?.none)
                ForEach(monochromePresets.isEmpty ? presets : monochromePresets) { preset in
                    Text(preset.displayName).tag(Optional(preset.id))
                }
            }
        } header: {
            Text("Preto e branco")
        } footer: {
            Text("O que você faz nas suas fotos vale mais: se você costuma deixar os bastidores coloridos, o P&B vira só sugestão.")
        }
    }

    private var advanced: some View {
        Section {
            DisclosureGroup("Avançado") {
                Group {
                    Toggle(isOn: $profile.editing.exposureBySubject) {
                        Text("Medir a exposição pelas pessoas")
                        Text("No palco, o fundo escuro não faz o app clarear a foto.")
                    }
                    Toggle(isOn: $profile.editing.protectHighlights) {
                        Text("Não estourar o rosto")
                        Text("Limita a correção para as partes claras não estourarem.")
                    }
                    Toggle(isOn: $profile.editing.protectBlacks) {
                        Text("Proteger os pretos em fundo escuro")
                        Text("Segura a correção quando a pessoa já está bem iluminada.")
                    }
                }
                Group {
                    LabeledContent("Força na exposição") {
                        Slider(value: $profile.editing.exposureStrength, in: 0...1).frame(maxWidth: 220)
                    }
                    Picker("Correção máxima da exposição", selection: $profile.editing.maxExposureShift) {
                        ForEach([0.5, 1.0, 1.5, 2.0], id: \.self) { Text("\(Format.decimal($0, digits: 1)) EV").tag($0) }
                    }
                }
                .disabled(!profile.editing.harmonizeExposure)
                LabeledContent("Força na temperatura") {
                    Slider(value: $profile.editing.whiteBalanceStrength, in: 0...1).frame(maxWidth: 220)
                }
                .disabled(!profile.editing.harmonizeWhiteBalance)
                Toggle(isOn: $profile.editing.consistentScenes) {
                    Text("Mesma cena, mesma edição")
                    Text("Fotos seguidas da mesma cena ficam com o preset da maioria, a mesma temperatura e a exposição que a câmera e a luz pedem.")
                }
                Toggle(isOn: $profile.editing.doubleCheck) {
                    Text("Conferir com os dois métodos")
                    Text("Quando as fotos parecidas e o modelo treinado discordam, a foto fica marcada para você conferir a edição.")
                }
                Picker(selection: $profile.editing.alternativeOutput) {
                    ForEach(AlternativeOutput.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    Text("Quando houver outra versão para testar")
                    Text(profile.editing.alternativeOutput.explanation)
                }
            }
        }
    }

    private var monochromePresets: [LightroomPreset] { presets.filter(Monochrome.isMonochrome) }

    private var automaticMonochromeName: String {
        Monochrome.preferredPreset(presets: presets, examples: [], configuredID: nil)?.name ?? tr("botão P&B do Lightroom")
    }
}

// MARK: - Lightroom

/// Como a seleção aparece no Lightroom e quais arquivos entram.
struct ProfileLightroomPart: View {
    @Binding var profile: Profile

    var body: some View {
        Section {
            Picker(selection: $profile.output.rejectMarking) {
                ForEach(OutputSettings.RejectMarking.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Text("Rejeitadas")
                Text(profile.output.rejectMarking.explanation)
            }
            Picker("Mantidas", selection: $profile.output.keptRating) {
                Text("Sem estrelas").tag(0)
                ForEach(1...5, id: \.self) { Text(Self.stars($0)).tag($0) }
            }
            Picker(selection: $profile.output.highlightRating) {
                Text("Como as outras").tag(0)
                ForEach(1...5, id: \.self) { Text(Self.stars($0)).tag($0) }
            } label: {
                Text("Destaques")
                Text("As \(Format.percent(profile.output.highlightFraction)) melhores fotos mantidas do evento.")
            }
        } header: {
            Text("Estrelas")
        } footer: {
            Text("Quando você muda a nota de uma foto no Lightroom, a sua decisão vale aqui também. Os eventos que já existem continuam com as estrelas que têm.")
        }

        Section {
            Toggle(isOn: $profile.output.writeKeywords) {
                Text("Gravar os motivos como palavras-chave")
                Text("Ex.: “PhotoEditor: desfocada”, para filtrar no Lightroom. Atenção: dependendo de como você exporta, elas vão dentro das fotos entregues.")
            }
            Toggle(isOn: $profile.editing.suggestDenoise) {
                Text("Sugerir Denoise")
                Text("Marca, no evento, as fotos em que você provavelmente usaria a redução de ruído do Lightroom.")
            }
        } header: {
            Text("Marcações")
        }

        Section {
            Picker("Fotos que entram", selection: $profile.importing.fileTypes) {
                ForEach(ImportSettings.FileTypes.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle(isOn: $profile.importing.resolveNameCollisionsWithCamera) {
                Text("Pôr a câmera no nome das repetidas")
                Text("Se duas câmeras tiverem uma IMG_1234, a segunda vira IMG_1234_6D. Desligado, vira IMG_1234-2.")
            }
        } header: {
            Text("Arquivos")
        }
    }

    private static func stars(_ count: Int) -> String {
        String(repeating: "★", count: count) + "  " + (count == 1 ? tr("1 estrela") : tr("\(count) estrelas"))
    }
}
