import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// A lateral do evento: a foto escolhida e os ajustes só deste evento, com as
/// fotos sempre à vista.
struct EventPanel: View {
    enum Part: String, CaseIterable, Identifiable {
        case photo, selection, editing

        var id: Self { self }

        var label: String {
            switch self {
            case .photo: return tr("Foto")
            case .selection: return tr("Seleção")
            case .editing: return tr("Edição")
            }
        }
    }

    @Environment(AppModel.self) private var model
    let session: ImportSession
    /// A escolha é lida aqui, e não na tela do evento: andar pela grade não
    /// refaz a barra de ferramentas nem as fotos.
    @Bindable var screen: EventScreen

    var body: some View {
        content
            .formStyle(.grouped)
            .safeAreaBar(edge: .top, spacing: 0) {
                Picker("Painel", selection: $screen.panel) {
                    ForEach(Part.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch screen.panel {
        case .photo:
            let chosen = screen.selection.photos(in: session.photos)
            if chosen.count > 1 {
                SeveralPhotosPanel(session: session, photos: chosen)
            } else if let photo = chosen.first {
                PhotoPanel(session: session, photo: photo)
            } else {
                ContentUnavailableView("Nenhuma foto escolhida", systemImage: "photo", description: Text("Clique numa foto para ver a decisão, o motivo e a edição."))
            }
        case .selection:
            adjusting(symbol: "slider.horizontal.3") {
                SelectionPanel(sessionID: session.id, initial: model.cullingSettings(for: session)) { screen.sheet = $0 }
            }
        case .editing:
            adjusting(symbol: "wand.and.stars") {
                EditPanel(sessionID: session.id, initial: model.editChoice(for: session)) { screen.sheet = $0 }
            }
        }
    }

    /// Os ajustes do evento só existem depois que ele termina de ser analisado.
    @ViewBuilder
    private func adjusting(symbol: String, @ViewBuilder _ panel: () -> some View) -> some View {
        if session.isLoaded, session.status == .ready, !model.isBusy(session.id) {
            panel()
        } else {
            ContentUnavailableView("Ainda não dá para ajustar", systemImage: symbol, description: Text(model.isBusy(session.id) ? "Espere a análise deste evento terminar." : "Falta terminar a análise deste evento."))
        }
    }
}

// MARK: - Uma foto

/// A decisão, o motivo e a edição da foto. O resto fica em "Todos os detalhes".
private struct PhotoPanel: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let photo: SessionPhoto
    @AppStorage("showPhotoDetails") private var showsDetails = false

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    ThumbnailImage(url: model.thumbnail(photo.id, in: session.id))
                        .aspectRatio(aspect, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .frame(maxWidth: .infinity, maxHeight: 300)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(photo.spokenDescription)
                        .accessibilityAddTraits(.isImage)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(photo.baseName)
                                .font(.headline)
                                .textSelection(.enabled)
                            Spacer()
                            if let date = photo.takenAt {
                                Text(Format.time(date))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        // Quem fotografou, com mais de uma câmera no evento.
                        if session.summary.cameras.count > 1, let camera = photo.analysis?.camera {
                            Text(model.photographer(camera, in: session))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section {
                VerdictPicker(verdict: photo.isDecided ? photo.verdict : nil) { model.setVerdict($0, for: [photo.id], in: session.id) }
                if let reason = photo.reasonText {
                    LabeledContent(photo.verdict == .reject ? "Motivo" : "Observação", value: reason)
                }
                LabeledContent("Decisão") {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(photo.decisionText)
                        if photo.override != nil {
                            Button("Voltar à do app") { model.setVerdict(nil, for: [photo.id], in: session.id) }
                                .buttonStyle(.link)
                                .help("A foto volta a ser decidida pelo app e a contar como não revisada (U)")
                        }
                    }
                }
                if let error = photo.error {
                    Label("Não abriu: \(error)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.warningText)
                }
            }

            edit
            alternatives

            Section {
                Button {
                    withAnimation(.smooth(duration: 0.25)) { showsDetails.toggle() }
                } label: {
                    HStack {
                        Text("Todos os detalhes")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .imageScale(.small)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showsDetails ? 90 : 0))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsDetails ? "aberto" : "fechado")
            }
            if showsDetails { PhotoDetails(session: session, photo: photo) }
        }
    }

    /// A proporção da foto (deitada ou em pé), para ela aparecer inteira.
    private var aspect: Double {
        guard let width = photo.analysis?.pixelWidth, let height = photo.analysis?.pixelHeight, width > 0, height > 0 else { return 1.5 }
        return Double(width) / Double(height)
    }

    private var isEditedInLightroom: Bool { model.lightroomEdited[session.id]?.contains(photo.id) == true }

    @ViewBuilder
    private var edit: some View {
        if isEditedInLightroom {
            Section {
                LabeledContent("Edição", value: tr("Sua, no Lightroom"))
            } footer: {
                Text("O app não mexe nesta foto.")
            }
        } else if let plan = photo.plan, plan.source != .none {
            Section {
                ForEach(photo.editFacts(presetName: name(of: plan.presetID))) { fact in
                    LabeledContent(fact.label, value: fact.value)
                }
                if plan.needsReview == true {
                    Label("Vale conferir esta edição", systemImage: "exclamationmark.bubble")
                        .foregroundStyle(Color.warningText)
                }
            }
        }
    }

    @ViewBuilder
    private var alternatives: some View {
        if let alternatives = photo.plan?.alternatives, !alternatives.isEmpty {
            Section {
                ForEach(alternatives) { alternative in
                    LabeledContent {
                        Button("Usar") { model.useAlternative(alternative.id, for: photo.id, in: session.id) }
                            .help("Troca a edição desta foto. Dá para voltar com ⌘Z.")
                    } label: {
                        Text(alternative.reason.label)
                        Text(detail(of: alternative))
                    }
                }
            } header: {
                Text("Outras versões")
            }
        }
    }

    private func name(of presetID: String?) -> String? {
        guard let presetID else { return nil }
        return model.presets[session.profileID]?.first { $0.id == presetID }?.name
    }

    private func detail(of alternative: EditAlternative) -> String {
        var parts: [String] = []
        if let name = name(of: alternative.presetID) { parts.append(name) }
        if alternative.isMonochrome { parts.append("P&B") }
        if let exposure = alternative.settings.double("Exposure2012") { parts.append(Format.exposure(exposure)) }
        return parts.joined(separator: " · ")
    }
}

/// Manter ou rejeitar (nil = ainda não escolhida, ou há das duas entre as escolhidas).
private struct VerdictPicker: View {
    let verdict: Verdict?
    let choose: (Verdict) -> Void

    var body: some View {
        Picker("Decisão", selection: Binding(get: { verdict }, set: { if let new = $0 { choose(new) } })) {
            Text("Manter").tag(Verdict?.some(.keep))
            Text("Rejeitar").tag(Verdict?.some(.reject))
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .help(PhotoCommand.sentence([.keep, .reject, .automatic], in: .grid))
    }
}

// MARK: - Várias fotos

private struct SeveralPhotosPanel: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let photos: [SessionPhoto]

    var body: some View {
        let group = PhotoGroup(photos)
        Form {
            Section {
                VStack(spacing: 14) {
                    stack
                    Text("\(Format.photos(group.count)) escolhidas")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section {
                VerdictPicker(verdict: group.verdict) { model.setVerdict($0, for: photos.map(\.id), in: session.id) }
                LabeledContent("Mantidas", value: Format.number(group.kept))
                LabeledContent("Rejeitadas", value: Format.number(group.rejected))
                LabeledContent("Revisadas", value: tr("\(Format.number(group.reviewed)) de \(Format.number(group.count))"))
                if group.reviewed > 0 {
                    Button("Voltar às decisões do app") { model.setVerdict(nil, for: photos.map(\.id), in: session.id) }
                        .buttonStyle(.link)
                }
            } footer: {
                Text("A escolha vale para todas de uma vez, e um ⌘Z desfaz.")
            }
        }
    }

    /// As primeiras, empilhadas como no Finder.
    private var stack: some View {
        ZStack {
            ForEach(Array(photos.prefix(3).enumerated().reversed()), id: \.element.id) { position, photo in
                ThumbnailImage(url: model.thumbnail(photo.id, in: session.id), contentMode: .fill)
                    .frame(width: 168, height: 112)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                    .rotationEffect(.degrees([0, -5, 5][position]))
            }
        }
        .padding(.top, 6)
        .accessibilityHidden(true)
    }
}

// MARK: - Todos os detalhes

/// O que o app mediu na foto, para quando você quiser entender uma escolha.
private struct PhotoDetails: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let photo: SessionPhoto

    var body: some View {
        if let plan = photo.plan, plan.source != .none { edit(plan) }
        if let analysis = photo.analysis {
            scene(analysis)
            expression(analysis)
            camera(analysis)
            measurements(analysis)
        }
    }

    @ViewBuilder
    private func edit(_ plan: EditPlan) -> some View {
        Section("De onde veio a edição") {
            LabeledContent("Origem", value: plan.source.label)
            if let tint = plan.settings["Tint"] { LabeledContent("Matiz", value: tint) }
            if !plan.referenceFiles.isEmpty { LabeledContent("Parecida com", value: plan.referenceFiles.joined(separator: ", ")) }
            if let likelihood = plan.monochromeLikelihood, likelihood > 0 {
                LabeledContent("P&B nas parecidas", value: Format.percent(likelihood))
            }
            ForEach(notes(of: plan), id: \.self) { note in
                Label(note.label, systemImage: note.symbol)
                    .foregroundStyle(.secondary)
            }
            if let version = plan.activeAlternative {
                Label("Você escolheu: \(version.label.lowercased())", systemImage: "hand.raised")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// As que ainda valem para a versão em uso (na colorida, as de P&B não fazem sentido).
    private func notes(of plan: EditPlan) -> [PlanNote] {
        let monochrome: Set<PlanNote> = [.backstageMonochrome, .strangeColorMonochrome, .learnedMonochrome]
        return (plan.notes ?? []).filter { plan.isMonochrome || !monochrome.contains($0) }
    }

    @ViewBuilder
    private func scene(_ analysis: PhotoAnalysis) -> some View {
        if analysis.sceneLabels != nil || analysis.subject != nil || analysis.color != nil {
            Section("Cena") {
                let scene = SceneClassifier.assess(analysis)
                if !scene.categories.isEmpty {
                    LabeledContent("Tipo", value: scene.categories.prefix(3).map(\.label).joined(separator: " · "))
                }
                if !scene.equipment.isEmpty {
                    LabeledContent("Equipamento", value: scene.equipment.map(SceneClassifier.equipmentName).joined(separator: ", "))
                }
                if let people = analysis.peopleCount, people > 0 { LabeledContent("Pessoas", value: Format.number(people)) }
                if let raised = analysis.handsRaised, raised > 0 { LabeledContent("Mãos levantadas", value: Format.number(raised)) }
                if let subject = analysis.subject {
                    LabeledContent(subject.faceLuma != nil ? "Luz no rosto" : "Luz no assunto", value: Format.percent(subject.keyLuma))
                    LabeledContent("Luz no fundo", value: Format.percent(subject.backgroundLuma))
                    if subject.isLowKey {
                        Label("Assunto iluminado em fundo escuro", systemImage: "moon.stars")
                            .foregroundStyle(.secondary)
                    }
                }
                if let color = analysis.color { LabeledContent("Cor", value: description(of: color)) }
            }
        }
    }

    @ViewBuilder
    private func expression(_ analysis: PhotoAnalysis) -> some View {
        if let face = analysis.prominentFaces().max(by: { $0.bounds.width < $1.bounds.width }) {
            Section("Expressão do rosto maior") {
                let expression = ExpressionScorer.assess(face, typicalOpenness: nil, thresholds: .forRigor(.balanced))
                LabeledContent("Olhos", value: eyes(face, expression))
                if face.smile != nil { LabeledContent("Sorriso", value: expression.smiling ? tr("Sim") : tr("Não")) }
                if face.mouthOpenness != nil { LabeledContent("Boca", value: mouth(face, expression)) }
                if let quality = face.captureQuality { LabeledContent("Qualidade do rosto", value: Format.percent(quality)) }
                if face.isProfile {
                    Label("Rosto de perfil", systemImage: "person.crop.rectangle")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func camera(_ analysis: PhotoAnalysis) -> some View {
        Section("Câmera") {
            if let camera = analysis.cameraModel { LabeledContent("Câmera", value: camera) }
            if let lens = analysis.lensModel { LabeledContent("Lente", value: lens) }
            if let line = photo.cameraLine { LabeledContent("Exposição", value: line) }
            if let temperature = analysis.asShotTemperature {
                LabeledContent("Balanço de branco", value: Format.kelvin(temperature))
            }
            if !analysis.faces.isEmpty { LabeledContent("Rostos", value: Format.number(analysis.faces.count)) }
        }
    }

    private func measurements(_ analysis: PhotoAnalysis) -> some View {
        Section("Medições") {
            if let decision = photo.decision, let focus = decision.focus {
                LabeledContent(focusLabel(analysis)) {
                    Text(decision.focusThreshold.map { tr("\(Format.percent(focus)) (mínimo \(Format.percent($0)))") } ?? Format.percent(focus))
                        .monospacedDigit()
                }
            }
            if let full = analysis.fullFocus { LabeledContent("Foco em resolução máxima", value: Format.percent(full)) }
            LabeledContent("Nitidez", value: Format.number(Int(analysis.subjectSharpness.rounded())))
            LabeledContent("Luz média", value: Format.percent(analysis.exposure.meanLuma))
            LabeledContent("Áreas estouradas", value: "\(Format.decimal(analysis.exposure.highlightClip * 100, digits: 1))%")
            if let tone = analysis.tone {
                LabeledContent("Contraste", value: Format.percent(tone.contrast))
                if tone.haze >= 0.3 { LabeledContent("Névoa", value: Format.percent(tone.haze)) }
                if max(tone.brightLights, tone.coloredLights) >= 0.02 {
                    LabeledContent("Luzes fortes no quadro", value: Format.percent(max(tone.brightLights, tone.coloredLights)))
                }
            }
            if let aesthetic = analysis.aestheticScore { LabeledContent("Nota estética", value: Format.decimal(aesthetic)) }
            if let score = photo.decision?.score { LabeledContent("Nota no evento", value: tr("\(Int((score * 100).rounded())) de 100")) }
        }
    }

    private func focusLabel(_ analysis: PhotoAnalysis) -> String {
        switch model.cullingSettings(for: session).focusTarget {
        case .eyes: return analysis.prominentFaces().contains { $0.eyeFocus != nil } ? tr("Foco no olho") : tr("Foco no rosto")
        case .face: return tr("Foco no rosto")
        case .photo: return tr("Foco")
        }
    }

    private func description(of color: ColorStats) -> String {
        if color.isNearlyMonochrome { return tr("Quase sem cor") }
        if color.strangeColorScore >= 0.45 {
            if let hue = color.dominantHue, color.strongColorFraction > 0.15 { return tr("Estranha (luz \(Format.hueName(hue)))") }
            return tr("Estranha (pele fora do tom)")
        }
        if let hue = color.dominantHue, color.strongColorFraction > 0.2 { return tr("Luz \(Format.hueName(hue)) forte") }
        return color.saturation > 0.3 ? tr("Saturada") : tr("Natural")
    }

    private func eyes(_ face: FaceInfo, _ expression: ExpressionAssessment) -> String {
        guard let openness = face.eyeOpenness else { return tr("Não deu para medir") }
        if openness < CullingThresholds.forRigor(.balanced).closedEyeOpenness { return tr("Fechados") }
        return expression.halfBlink ? tr("Semicerrados") : tr("Abertos")
    }

    private func mouth(_ face: FaceInfo, _ expression: ExpressionAssessment) -> String {
        if expression.awkwardMouth { return tr("Torta, no meio de uma palavra") }
        return (face.mouthOpenness ?? 0) > 0.18 ? tr("Aberta") : tr("Fechada")
    }
}
