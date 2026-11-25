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
/// sobre a imagem. É também a revisão rápida: cada escolha (teclado ou botão)
/// já passa para a próxima foto, e o app aprende com o que você decide.
struct PreviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession
    @Binding var selectedID: String
    /// Lista fixa ao abrir: marcar uma rejeitada como mantida não tira a foto da fila.
    @State private var photoIDs: [String]
    /// Filtro de onde a revisão começou (muda o que ↓ e → significam).
    let filter: VerdictFilter
    @State private var history: [(photoID: String, override: Verdict?)] = []
    @State private var finished = false
    @State private var showingShortcuts = false
    @State private var lessons: CullingCalibration.Result?
    @AppStorage("quickReviewShortcutsShown") private var shortcutsShown = false

    init(session: ImportSession, photoIDs: [String], selectedID: Binding<String>, filter: VerdictFilter = .all) {
        self.session = session
        _photoIDs = State(initialValue: photoIDs)
        _selectedID = selectedID
        self.filter = filter
    }

    private var photo: SessionPhoto? {
        model.session(session.id)?.photos.first(where: { $0.id == selectedID })
    }

    private var index: Int? { photoIDs.firstIndex(of: selectedID) }
    private var isQueue: Bool { filter != .all }
    /// Fotos que você mudou nesta revisão.
    private var changed: (kept: Int, rejected: Int) {
        let photos = model.session(session.id)?.photos ?? []
        let ids = Set(history.map { $0.photoID })
        var kept = 0, rejected = 0
        for photo in photos where ids.contains(photo.id) {
            let automatic = photo.decision?.verdict ?? .keep
            guard photo.verdict != automatic else { continue }
            if photo.verdict == .keep { kept += 1 } else { rejected += 1 }
        }
        return (kept, rejected)
    }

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
            .padding(.bottom, 110)
            if finished { summary }
        }
        .overlay(alignment: .top) { header }
        .overlay(alignment: .bottom) { if !finished { controls } }
        .frame(minWidth: 760, idealWidth: 1240, minHeight: 520, idealHeight: 880)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { back() }
        .onKeyPress(.rightArrow) { confirm() }
        .onKeyPress(.upArrow) { choose(.keep) }
        .onKeyPress(.downArrow) { choose(.reject) }
        .onKeyPress(.space) {
            close()
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "pxuzPXUZ?")) { press in
            switch press.characters.lowercased() {
            case "p": return choose(.keep)
            case "x": return choose(.reject)
            case "z": return undo()
            case "?":
                showingShortcuts.toggle()
                return .handled
            case "u":
                guard let photo else { return .ignored }
                remember(photo)
                model.setVerdict(nil, for: [photo.id], in: session.id)
                return .handled
            default: return .ignored
            }
        }
        .onAppear {
            if isQueue && (!shortcutsShown || AppInfo.isDemo) {
                shortcutsShown = true
                Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    showingShortcuts = true
                }
            }
        }
        .onDisappear { _ = model.learnFromReviews(profileID: session.profileID) }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(selectedID)
                    .font(.headline)
                if let index {
                    Text(positionText(index))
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

            Button("Atalhos", systemImage: "keyboard") { showingShortcuts.toggle() }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .help("Atalhos da revisão (?)")
                .popover(isPresented: $showingShortcuts, arrowEdge: .bottom) {
                    ReviewShortcuts(filter: filter)
                }

            Button("Fechar", systemImage: "xmark") { close() }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    private func positionText(_ index: Int) -> String {
        let reviewed = Set(history.map { $0.photoID }).count
        var text = "\(index + 1) de \(photoIDs.count)"
        if reviewed > 0 { text += " · \(reviewed) revisadas" }
        return text
    }

    private var controls: some View {
        VStack(spacing: 10) {
            GlassEffectContainer(spacing: 14) {
                HStack(spacing: 14) {
                    Button("Anterior", systemImage: "chevron.left") { _ = back() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.extraLarge)
                        .disabled(index == 0)
                        .help("Foto anterior (←)")

                    if let photo {
                        HStack(spacing: 8) {
                            verdictButton("Manter", symbol: "checkmark", key: "↑", verdict: .keep, photo: photo)
                            verdictButton("Rejeitar", symbol: "xmark", key: "↓", verdict: .reject, photo: photo)
                        }
                        .padding(6)
                        .glassEffect(.regular.interactive(), in: .capsule)
                    }

                    Button("Próxima", systemImage: "chevron.right") { _ = confirm() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.extraLarge)
                        .help("Deixa como está e vai para a próxima (→)")
                }
            }
            Text(hintLine)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .glassEffect(.regular, in: .capsule)
        }
        .padding(.bottom, 18)
    }

    private var hintLine: String {
        switch filter {
        case .rejected: return "→ continua rejeitada  ·  ↑ manter  ·  ← voltar  ·  Z desfaz"
        case .kept: return "→ continua mantida  ·  ↓ rejeitar  ·  ← voltar  ·  Z desfaz"
        case .all: return "→ próxima  ·  ↑ manter  ·  ↓ rejeitar  ·  ← voltar  ·  Z desfaz"
        }
    }

    private func verdictButton(_ title: String, symbol: String, key: String, verdict: Verdict, photo: SessionPhoto) -> some View {
        let selected = photo.verdict == verdict
        return Button {
            _ = choose(verdict)
        } label: {
            HStack(spacing: 8) {
                Label(title, systemImage: symbol)
                    .labelStyle(.titleAndIcon)
                Text(key)
                    .font(.caption.weight(.semibold))
                    .opacity(0.7)
            }
            .frame(minWidth: 112)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(selected ? (verdict == .keep ? Color.green : Color.red) : Color.secondary.opacity(0.25))
        .help("\(title) e ir para a próxima (\(key))")
    }

    private var summary: some View {
        let result = changed
        return VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text("Revisão concluída")
                .font(.title2.weight(.semibold))
            Text(summaryText(result))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let lessons, !lessons.lessons.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(lessons.lessons.enumerated()), id: \.offset) { _, lesson in
                        Label(lesson.text, systemImage: "sparkles")
                            .font(.subheadline)
                    }
                }
                .padding(12)
                .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            HStack {
                Button("Revisar de Novo") {
                    finished = false
                    if let first = photoIDs.first { selectedID = first }
                }
                Button("Fechar") { close() }
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(maxWidth: 460)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }

    private func summaryText(_ result: (kept: Int, rejected: Int)) -> String {
        switch (result.kept, result.rejected) {
        case (0, 0): return "Você manteve todas as decisões do app."
        case let (kept, 0): return "Você salvou \(Format.photos(kept)) que o app tinha rejeitado."
        case let (0, rejected): return "Você rejeitou \(Format.photos(rejected)) que o app tinha mantido."
        case let (kept, rejected): return "Você salvou \(Format.photos(kept)) e rejeitou \(Format.photos(rejected))."
        }
    }

    // MARK: - Ações

    private func remember(_ photo: SessionPhoto) {
        history.append((photo.id, photo.override))
    }

    /// Marca e passa para a próxima.
    private func choose(_ verdict: Verdict) -> KeyPress.Result {
        guard let photo, !finished else { return .ignored }
        remember(photo)
        model.setVerdict(verdict, for: [photo.id], in: session.id)
        advance()
        return .handled
    }

    /// Deixa a decisão como está (e conta como revisada) e passa para a próxima.
    private func confirm() -> KeyPress.Result {
        guard let photo, !finished else { return .ignored }
        if isQueue {
            remember(photo)
            model.confirmVerdict(of: photo.id, in: session.id)
        }
        advance()
        return .handled
    }

    private func back() -> KeyPress.Result {
        if finished {
            finished = false
            return .handled
        }
        guard let index, index > 0 else { return .ignored }
        selectedID = photoIDs[index - 1]
        return .handled
    }

    /// Desfaz a última escolha e volta para aquela foto.
    private func undo() -> KeyPress.Result {
        guard let last = history.popLast() else { return .ignored }
        model.setVerdict(last.override, for: [last.photoID], in: session.id)
        selectedID = last.photoID
        finished = false
        return .handled
    }

    private func advance() {
        guard let index else { return }
        if index + 1 < photoIDs.count {
            selectedID = photoIDs[index + 1]
        } else if isQueue {
            lessons = model.learnFromReviews(profileID: session.profileID)
            withAnimation(.smooth) { finished = true }
        }
    }

    private func close() {
        dismiss()
    }
}

/// Os atalhos da revisão rápida (aparece na primeira vez e no botão do teclado).
struct ReviewShortcuts: View {
    let filter: VerdictFilter

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Revisão rápida")
                .font(.headline)
            Text("Cada escolha já passa para a próxima foto. O app aprende com o que você decide.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                row("→", filter == .kept ? "Continua mantida" : (filter == .rejected ? "Continua rejeitada" : "Próxima foto"))
                row("↑", "Manter (vai para a edição)")
                row("↓", "Rejeitar")
                row("←", "Volta para a anterior")
                row("Z", "Desfaz a última escolha")
                row("Espaço", "Fecha")
            }
            Text("Clicar em Manter ou Rejeitar também marca e avança.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 320)
    }

    private func row(_ key: String, _ action: String) -> some View {
        GridRow {
            Text(key)
                .font(.callout.monospaced().weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .gridColumnAlignment(.center)
            Text(action)
        }
    }
}
