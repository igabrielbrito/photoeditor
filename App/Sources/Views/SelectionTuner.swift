import PhotoEditorCore
import SwiftUI

/// Ajusta a seleção de um evento e mostra o resultado na hora: a análise já
/// está pronta, então mudar o foco ou o rigor só refaz a decisão. Os XMP são
/// regravados logo depois (fotos já editadas no Lightroom não mudam).
struct SelectionTuner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let sessionID: UUID
    @State private var settings: CullingSettings

    init(sessionID: UUID, initial: CullingSettings) {
        self.sessionID = sessionID
        _settings = State(initialValue: initial)
    }

    private var session: ImportSession? { model.session(sessionID) }
    private var profileSettings: CullingSettings? { session.flatMap { model.profile($0.profileID) }?.culling }

    /// O evento foi analisado com o foco desligado (sem a medida nos olhos).
    private var focusNotMeasured: Bool {
        guard settings.focusLevel != .off, settings.focusTarget != .photo, let session else { return false }
        let withFaces = session.photos.compactMap(\.analysis).filter { analysis in
            analysis.faces.contains { $0.bounds.width >= PhotoAnalyzer.minimumFocusFaceWidth }
        }
        guard !withFaces.isEmpty else { return false }
        return !withFaces.contains { analysis in analysis.faces.contains { $0.eyeFocus != nil || $0.faceFocus != nil } }
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.useLearning) {
                    Text("Escolher como eu escolho")
                    Text("Usa as fotos que você já revisou, em todos os eventos deste perfil.")
                }
                .disabled(!settings.enabled)
                if settings.useLearning, settings.enabled, let session {
                    LearningStatusLabel(state: model.selectionLearning[session.profileID], session: session)
                }
            } header: {
                Label("Seu critério", systemImage: "person.crop.circle.badge.checkmark")
            }

            Section {
                Picker("Nível", selection: $settings.focusLevel) {
                    ForEach(FocusLevel.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(settings.focusLevel.explanation)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Picker("Onde", selection: $settings.focusTarget) {
                    ForEach(FocusTarget.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(settings.focusLevel == .off)
                Toggle(isOn: $settings.focusPerCamera) {
                    Text("Comparar cada câmera separadamente")
                    Text("Fotos de voluntários com outra câmera e foco manual não são julgadas pelas suas.")
                }
                .disabled(settings.focusLevel == .off)
                if focusNotMeasured {
                    Label("Este evento foi analisado sem medir o foco nos olhos: por enquanto vale a nitidez geral. Para conferir no olho, use Analisar Tudo de Novo.", systemImage: "info.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Label("Foco", systemImage: "scope")
            }

            Section {
                rule("Desfocadas", \.blur)
                rule("Foco no fundo", \.missedFocus)
                rule("Caretas", \.expression)
                rule("Olhos fechados", \.eyesClosed)
                rule("Estouradas ou escuras", \.badExposure)
                rule("Rosto cortado", \.croppedFace)
                rule("Repetidas na sequência", \.duplicates)
                Stepper(value: $settings.keepPerSequence, in: 1...5) {
                    LabeledContent("Manter por sequência", value: "\(settings.keepPerSequence)")
                }
                .disabled(settings.duplicates == .ignore)
                Picker("Rigor", selection: $settings.rigor) {
                    ForEach(Rigor.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("O que fazer com cada problema")
            }
            .disabled(!settings.enabled)

            Section {
                Toggle(isOn: $settings.enabled) {
                    Text("Rejeitar automaticamente")
                    Text("Desligado, todas as fotos ficam mantidas.")
                }
                if let session {
                    LabeledContent("Resultado") {
                        Text("\(session.keptCount) mantidas · \(session.rejectedCount) rejeitadas")
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }
                HStack {
                    Button("Voltar ao Perfil") {
                        if let profileSettings { settings = profileSettings }
                    }
                    .disabled(profileSettings == nil || settings == profileSettings)
                    Spacer()
                    Button("Usar nos Próximos Eventos") {
                        model.saveCullingToProfile(from: sessionID)
                    }
                    .disabled(session?.cullingOverride == nil)
                    .help("Salva estas regras no perfil")
                }
            } footer: {
                Text("Muda só este evento. As fotos que você já revisou e as já editadas no Lightroom ficam como estão.")
            }

            Section {
                LabeledContent {
                    Button("Analisar Tudo de Novo") {
                        dismiss()
                        model.reanalyze(sessionID, all: true)
                    }
                        .disabled(session?.status != .ready || model.jobs[sessionID]?.isRunning == true)
                } label: {
                    Text("Análise completa")
                    Text("Olha cada foto de novo (foco, rostos, luz, cena) e refaz a seleção e a pré-edição. Leva alguns minutos.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 640)
        .onChange(of: settings) {
            withAnimation(.snappy) { model.applyCulling(settings, to: sessionID) }
        }
    }

    private func rule(_ title: String, _ keyPath: WritableKeyPath<CullingSettings, RuleAction>) -> some View {
        Picker(title, selection: Binding(get: { settings[keyPath: keyPath] }, set: { settings[keyPath: keyPath] = $0 })) {
            ForEach(RuleAction.allCases, id: \.self) { Text($0.label).tag($0) }
        }
    }
}

/// O que o app aprendeu com as suas revisões (e quanto ele acerta).
struct LearningStatusLabel: View {
    let state: SelectionLearningState?
    var session: ImportSession?

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            if state?.training == true {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: state?.model != nil ? "checkmark.circle" : "info.circle")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    private var text: String {
        if state?.training == true, state?.outcome == nil { return "Aprendendo com as suas revisões…" }
        switch state?.outcome {
        case let .trained(model)?:
            var text = "Aprendeu com \(Format.photos(model.labels)) revisadas: acerta \(Format.percent(model.accuracy)) das suas escolhas (só as regras: \(Format.percent(model.rulesAccuracy)))."
            if let session {
                let changed = session.photos.filter { $0.override == nil && $0.decision?.changedByLearning == true }.count
                if changed > 0 { text += " Neste evento, decidiu \(Format.photos(changed)) diferente das regras." }
            }
            return text
        case let .notBetter(labels, accuracy, rules)?:
            return "Com \(Format.photos(labels)) revisadas, ainda não acerta mais que as regras (\(Format.percent(accuracy)) contra \(Format.percent(rules))). Por enquanto valem as regras abaixo."
        case let .notEnough(labels, _, _)?:
            let needed = max(SelectionLearning.minimumLabels - labels, 0)
            if needed > 0 {
                return "Revise mais \(Format.photos(needed)) para o app começar a aprender (precisa de mantidas e de rejeitadas). Até lá valem as regras abaixo."
            }
            return "Para aprender, o app precisa de fotos mantidas e de rejeitadas nas suas revisões. Até lá valem as regras abaixo."
        case nil:
            return "Revise as fotos (Revisar) para o app aprender o seu critério. Até lá valem as regras abaixo."
        }
    }
}

/// Aviso na revisão: você editou fotos deste evento no Lightroom.
struct LearnFromLightroomBanner: View {
    let count: Int
    var action: () -> Void

    var body: some View {
        NoticeBanner(
            symbol: "sparkles",
            title: "Você editou \(Format.photos(count)) deste evento no Lightroom",
            message: "Ensine o app com as suas correções: nas próximas fotos parecidas ele já chega mais perto do seu resultado."
        ) {
            Button("Aprender com as Correções", action: action)
        }
    }
}
