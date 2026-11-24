import PhotoEditorCore
import SwiftUI

/// Inspetor: decisão, motivos, pré-edição e dados da câmera da foto selecionada.
struct PhotoInspector: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let photo: SessionPhoto

    private var presetName: String? {
        name(of: photo.plan?.presetID)
    }

    private func name(of presetID: String?) -> String? {
        guard let presetID else { return nil }
        return model.presets[session.profileID]?.first(where: { $0.id == presetID })?.name
    }

    var body: some View {
        Form {
            Section {
                Color.clear
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .overlay {
                        ThumbnailImage(url: AppInfo.thumbnailsDirectory(for: session.id).appendingPathComponent(photo.id + ".jpg"))
                            // A prévia é a cor da câmera: mostra em P&B quando a edição é P&B.
                            .saturation(photo.plan?.isMonochrome == true ? 0 : 1)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Color.clear)
                VStack(alignment: .leading, spacing: 2) {
                    Text(photo.id)
                        .font(.headline)
                        .textSelection(.enabled)
                    if let date = photo.analysis?.captureDate {
                        Text(date.formatted(.dateTime.hour().minute().second()))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Color.clear)
            }

            Section("Decisão") {
                Picker("Decisão", selection: Binding(
                    get: { photo.verdict },
                    set: { model.setVerdict($0, for: [photo.id], in: session.id) }
                )) {
                    Text("Manter").tag(Verdict.keep)
                    Text("Rejeitar").tag(Verdict.reject)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if photo.override != nil {
                    LabeledContent {
                        Button("Voltar ao Automático") {
                            model.setVerdict(photo.decision?.verdict, for: [photo.id], in: session.id)
                        }
                        .buttonStyle(.link)
                    } label: {
                        Label("Escolha sua", systemImage: "hand.raised")
                    }
                }

                let decision = photo.effectiveDecision
                if let decision, !decision.allReasons.isEmpty {
                    ForEach(decision.allReasons, id: \.self) { reason in
                        let rejecting = decision.rejectReasons.contains(reason)
                        Label {
                            Text(reason.label)
                            Text(rejecting ? "Motivo da rejeição" : "Só marcada")
                        } icon: {
                            Image(systemName: reason.symbol)
                                .foregroundStyle(rejecting ? Color.red : Color.orange)
                        }
                    }
                } else if photo.analysis != nil {
                    Label("Nenhum problema encontrado", systemImage: "checkmark.seal")
                        .foregroundStyle(.secondary)
                }
                if let decision, decision.isSequencePick {
                    Label("Melhor foto da sequência", systemImage: "star")
                }
                if let error = photo.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            if let plan = photo.plan, plan.source != .none {
                Section("Pré-edição") {
                    LabeledContent("Origem", value: plan.source.label)
                    if let presetName { LabeledContent("Preset", value: presetName) }
                    if plan.isMonochrome {
                        Label("Preto e branco", systemImage: "circle.lefthalf.filled")
                    }
                    if let exposure = plan.settings.double("Exposure2012") {
                        LabeledContent("Exposição", value: Format.exposure(exposure))
                    }
                    if let temperature = plan.settings.double("Temperature") {
                        LabeledContent("Temperatura", value: "\(Int(temperature)) K")
                    }
                    if let tint = plan.settings["Tint"] {
                        LabeledContent("Matiz", value: tint)
                    }
                    if !plan.referenceFiles.isEmpty {
                        LabeledContent("Parecida com", value: plan.referenceFiles.joined(separator: ", "))
                    }
                    if let likelihood = plan.monochromeLikelihood, likelihood > 0 {
                        LabeledContent("P&B nas parecidas", value: Format.percent(likelihood))
                    }
                    ForEach(visibleNotes(plan), id: \.self) { note in
                        Label(note.label, systemImage: note.symbol)
                            .foregroundStyle(.secondary)
                    }
                    if let chosen = plan.activeAlternative {
                        Label("Você escolheu: \(chosen.label.lowercased())", systemImage: "hand.raised")
                            .foregroundStyle(.secondary)
                    }
                    if plan.needsReview == true {
                        Label("Vale conferir esta edição", systemImage: "exclamationmark.bubble")
                            .foregroundStyle(.orange)
                    }
                }

                if let alternatives = plan.alternatives, !alternatives.isEmpty {
                    Section {
                        ForEach(alternatives) { alternative in
                            LabeledContent {
                                Button("Usar") {
                                    model.useAlternative(alternative.id, for: photo.id, in: session.id)
                                }
                                .help("Usar esta versão e regravar o XMP")
                            } label: {
                                Label {
                                    Text(alternative.reason.label)
                                    Text(alternativeDetail(alternative))
                                } icon: {
                                    Image(systemName: alternative.isMonochrome ? "circle.lefthalf.filled" : "paintpalette")
                                }
                            }
                        }
                    } header: {
                        Text("Outras versões")
                    } footer: {
                        if plan.activeAlternative != nil {
                            Text("Você trocou a versão. A escolha continua valendo se o evento for reprocessado.")
                        }
                    }
                }
            }

            if let analysis = photo.analysis, hasSceneDetails(analysis) {
                Section("Cena") {
                    let scene = SceneClassifier.assess(analysis)
                    if !scene.categories.isEmpty {
                        LabeledContent("Tipo", value: scene.categories.prefix(3).map(\.label).joined(separator: " · "))
                    }
                    if !scene.equipment.isEmpty {
                        LabeledContent("Equipamento", value: scene.equipment.map(SceneClassifier.equipmentName).joined(separator: ", "))
                    }
                    if let people = analysis.peopleCount, people > 0 {
                        LabeledContent("Pessoas", value: "\(people)")
                    }
                    if let raised = analysis.handsRaised, raised > 0 {
                        LabeledContent("Mãos levantadas", value: "\(raised)")
                    }
                    if let subject = analysis.subject {
                        LabeledContent(subject.faceLuma != nil ? "Luz no rosto" : "Luz no assunto", value: Format.percent(subject.keyLuma))
                        LabeledContent("Luz no fundo", value: Format.percent(subject.backgroundLuma))
                        if subject.isLowKey {
                            Label("Assunto iluminado em fundo escuro", systemImage: "moon.stars")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let color = analysis.color {
                        LabeledContent("Cor", value: colorDescription(color))
                    }
                }
            }

            if let analysis = photo.analysis, let face = analysis.prominentFaces().max(by: { $0.bounds.width < $1.bounds.width }) {
                Section("Expressão") {
                    let expression = ExpressionScorer.assess(face, typicalOpenness: nil, thresholds: .forRigor(.balanced))
                    LabeledContent("Olhos", value: eyesDescription(face, expression))
                    if face.smile != nil {
                        LabeledContent("Sorriso", value: expression.smiling ? "Sim" : "Não")
                    }
                    if face.mouthOpenness != nil {
                        LabeledContent("Boca", value: mouthDescription(face, expression))
                    }
                    if let quality = face.captureQuality {
                        LabeledContent("Qualidade do rosto", value: Format.percent(quality))
                    }
                    if face.isProfile {
                        Label("Rosto de perfil", systemImage: "person.crop.rectangle")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let analysis = photo.analysis {
                Section("Câmera") {
                    if let camera = analysis.cameraModel { LabeledContent("Câmera", value: camera) }
                    if let lens = analysis.lensModel { LabeledContent("Lente", value: lens) }
                    LabeledContent("Exposição", value: exposureLine(analysis))
                    if let temperature = analysis.asShotTemperature {
                        LabeledContent("Balanço de branco", value: "\(Int(temperature)) K")
                    }
                    if !analysis.faces.isEmpty {
                        LabeledContent("Rostos", value: "\(analysis.faces.count)")
                    }
                }

                Section("Medições") {
                    if let decision = photo.decision, let focus = decision.focus {
                        LabeledContent(focusLabel(analysis)) {
                            HStack(spacing: 6) {
                                Text(Format.percent(focus)).monospacedDigit()
                                if let threshold = decision.focusThreshold {
                                    Text("mínimo \(Format.percent(threshold))")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if let full = analysis.fullFocus {
                        LabeledContent("Foco na rajada (resolução máxima)", value: Format.percent(full))
                    }
                    LabeledContent("Nitidez", value: String(format: "%.0f", analysis.subjectSharpness))
                    LabeledContent("Luz média", value: String(format: "%.0f%%", analysis.exposure.meanLuma * 100))
                    LabeledContent("Áreas estouradas", value: String(format: "%.1f%%", analysis.exposure.highlightClip * 100))
                    if let tone = analysis.tone {
                        LabeledContent("Contraste", value: Format.percent(tone.contrast))
                        if tone.haze >= 0.3 {
                            LabeledContent("Névoa", value: Format.percent(tone.haze))
                        }
                        if tone.brightLights >= 0.02 || tone.coloredLights >= 0.02 {
                            LabeledContent("Luzes fortes no quadro", value: Format.percent(max(tone.brightLights, tone.coloredLights)))
                        }
                    }
                    if let aesthetic = analysis.aestheticScore {
                        LabeledContent("Nota estética", value: String(format: "%.2f", aesthetic))
                    }
                    if let score = photo.decision?.score {
                        LabeledContent("Nota no evento", value: String(format: "%.0f de 100", score * 100))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .controlSize(.regular)
    }

    private func focusLabel(_ analysis: PhotoAnalysis) -> String {
        let target = model.session(session.id).map { model.cullingSettings(for: $0).focusTarget } ?? .eyes
        switch target {
        case .eyes: return analysis.prominentFaces().contains { $0.eyeFocus != nil } ? "Foco no olho" : "Foco no rosto"
        case .face: return "Foco no rosto"
        case .photo: return "Foco"
        }
    }

    /// Notas que ainda valem para a versão em uso (depois de trocar para a
    /// versão colorida, as notas de P&B não fazem mais sentido).
    private func visibleNotes(_ plan: EditPlan) -> [PlanNote] {
        let monochromeNotes: Set<PlanNote> = [.backstageMonochrome, .strangeColorMonochrome, .learnedMonochrome]
        return (plan.notes ?? []).filter { plan.isMonochrome || !monochromeNotes.contains($0) }
    }

    private func alternativeDetail(_ alternative: EditAlternative) -> String {
        var parts: [String] = []
        if let name = name(of: alternative.presetID) { parts.append(name) }
        if alternative.isMonochrome { parts.append("P&B") }
        if let exposure = alternative.settings.double("Exposure2012") { parts.append(Format.exposure(exposure)) }
        return parts.joined(separator: " · ")
    }

    private func hasSceneDetails(_ analysis: PhotoAnalysis) -> Bool {
        analysis.sceneLabels != nil || analysis.subject != nil || analysis.color != nil
    }

    private func colorDescription(_ color: ColorStats) -> String {
        if color.isNearlyMonochrome { return "Quase sem cor" }
        if color.strangeColorScore >= 0.45 {
            if let hue = color.dominantHue, color.strongColorFraction > 0.15 { return "Estranha (luz \(Format.hueName(hue)))" }
            return "Estranha (pele fora do tom)"
        }
        if let hue = color.dominantHue, color.strongColorFraction > 0.2 { return "Luz \(Format.hueName(hue)) forte" }
        return color.saturation > 0.3 ? "Saturada" : "Natural"
    }

    private func eyesDescription(_ face: FaceInfo, _ expression: ExpressionAssessment) -> String {
        guard let openness = face.eyeOpenness else { return "—" }
        if openness < CullingThresholds.forRigor(.balanced).closedEyeOpenness { return "Fechados" }
        return expression.halfBlink ? "Semicerrados" : "Abertos"
    }

    private func mouthDescription(_ face: FaceInfo, _ expression: ExpressionAssessment) -> String {
        if expression.awkwardMouth { return "Torta, no meio de uma palavra" }
        guard let openness = face.mouthOpenness else { return "—" }
        return openness > 0.18 ? "Aberta" : "Fechada"
    }

    private func exposureLine(_ analysis: PhotoAnalysis) -> String {
        var parts: [String] = []
        if let shutter = analysis.shutterSeconds { parts.append(Format.shutter(shutter)) }
        if let aperture = analysis.aperture { parts.append(String(format: "f/%.1f", aperture)) }
        if let iso = analysis.iso { parts.append("ISO \(Int(iso))") }
        if let focal = analysis.focalLength { parts.append("\(Int(focal)) mm") }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }
}

/// Foto grande (Espaço ou duplo clique), com controles de vidro flutuando
/// sobre a imagem e os mesmos atalhos da grade.
struct PreviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession
    let photoIDs: [String]
    @Binding var selectedID: String

    private var photo: SessionPhoto? {
        model.session(session.id)?.photos.first(where: { $0.id == selectedID })
    }

    private var index: Int? { photoIDs.firstIndex(of: selectedID) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LargePreview(
                url: session.folderURL.appendingPathComponent(selectedID),
                fallback: AppInfo.thumbnailsDirectory(for: session.id).appendingPathComponent(selectedID + ".jpg")
            )
            .saturation(photo?.plan?.isMonochrome == true ? 0 : 1)
            .padding(.horizontal, 24)
            .padding(.top, 70)
            .padding(.bottom, 96)
        }
        .overlay(alignment: .top) { header }
        .overlay(alignment: .bottom) { controls }
        .frame(minWidth: 760, idealWidth: 1240, minHeight: 520, idealHeight: 880)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
        .onKeyPress(.space) {
            dismiss()
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "pxuPXU")) { press in
            guard let photo else { return .ignored }
            switch press.characters.lowercased() {
            case "p": model.setVerdict(.keep, for: [photo.id], in: session.id)
            case "x": model.setVerdict(.reject, for: [photo.id], in: session.id)
            case "u": model.setVerdict(photo.decision?.verdict, for: [photo.id], in: session.id)
            default: return .ignored
            }
            if press.characters.lowercased() != "u" { _ = step(1) }
            return .handled
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(selectedID)
                    .font(.headline)
                if let index {
                    Text("\(index + 1) de \(photoIDs.count)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))

            if let reasons = photo?.effectiveDecision?.allReasons, !reasons.isEmpty {
                HStack(spacing: 10) {
                    ForEach(reasons, id: \.self) { reason in
                        Label(reason.label, systemImage: reason.symbol)
                            .foregroundStyle(photo?.effectiveDecision?.rejectReasons.contains(reason) == true ? Color.red : Color.orange)
                    }
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .glassEffect(.regular, in: .capsule)
            }

            Spacer()

            Button("Fechar", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    private var controls: some View {
        GlassEffectContainer(spacing: 14) {
            HStack(spacing: 14) {
                Button("Anterior", systemImage: "chevron.left") { _ = step(-1) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.extraLarge)
                    .disabled(index == 0)

                if let photo {
                    HStack(spacing: 8) {
                        verdictButton("Manter", symbol: "checkmark", key: "P", verdict: .keep, photo: photo)
                        verdictButton("Rejeitar", symbol: "xmark", key: "X", verdict: .reject, photo: photo)
                    }
                    .padding(6)
                    .glassEffect(.regular.interactive(), in: .capsule)
                }

                Button("Próxima", systemImage: "chevron.right") { _ = step(1) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.extraLarge)
                    .disabled(index == photoIDs.count - 1)
            }
        }
        .padding(.bottom, 22)
    }

    private func verdictButton(_ title: String, symbol: String, key: String, verdict: Verdict, photo: SessionPhoto) -> some View {
        let selected = photo.verdict == verdict
        return Button {
            model.setVerdict(verdict, for: [photo.id], in: session.id)
        } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .frame(minWidth: 96)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(selected ? (verdict == .keep ? Color.green : Color.red) : Color.secondary.opacity(0.25))
        .help("\(title) (\(key))")
    }

    private func step(_ offset: Int) -> KeyPress.Result {
        guard let index else { return .ignored }
        let next = min(max(index + offset, 0), photoIDs.count - 1)
        selectedID = photoIDs[next]
        return .handled
    }
}
