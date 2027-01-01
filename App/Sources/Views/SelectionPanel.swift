import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// As regras da seleção deste evento, com o resultado aparecendo nas fotos ao
/// lado: a análise já está pronta, então mudar o foco ou o rigor só refaz a
/// decisão. O que você já revisou não muda.
struct SelectionPanel: View {
    @Environment(AppModel.self) private var model
    let sessionID: UUID
    /// Abre uma folha do evento ("Refazer", "Usar no Perfil…").
    let onOpen: (EventScreen.Sheet) -> Void
    @State private var settings: CullingSettings
    @State private var group = ChangeGroup()

    init(sessionID: UUID, initial: CullingSettings, onOpen: @escaping (EventScreen.Sheet) -> Void) {
        self.sessionID = sessionID
        self.onOpen = onOpen
        _settings = State(initialValue: initial)
    }

    private var session: ImportSession? { model.shown(sessionID) }
    private var profileSettings: CullingSettings? { session.flatMap { model.profile($0.profileID) }?.culling }

    /// O evento foi analisado com o foco desligado (sem a medida nos olhos).
    private var focusNotMeasured: Bool {
        guard settings.focusLevel != .off, settings.focusTarget != .photo, let session else { return false }
        var hasFaces = false
        for photo in session.photos {
            for face in photo.analysis?.faces ?? [] where face.bounds.width >= PhotoAnalyzer.minimumFocusFaceWidth {
                if face.eyeFocus != nil || face.faceFocus != nil { return false }
                hasFaces = true
            }
        }
        return hasFaces
    }

    var body: some View {
        Form {
            Section {
                Toggle("Pré-selecionar as fotos", isOn: $settings.enabled)
                if let session {
                    LabeledContent("Resultado") {
                        Text(settings.enabled ? "\(Format.kept(session.summary.kept)), \(Format.rejected(session.summary.rejected))" : "Todas mantidas")
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }
            } footer: {
                Text("Só para este evento. As fotos que você já revisou ficam como estão.")
            }

            if let session, settings.enabled {
                Section {
                    KindPicker(session: session)
                } footer: {
                    Text(session.kind == nil ? tr("Diga o tipo para o app não deixar faltar nenhuma parte do evento.") : session.eventKind.explanation)
                }
            }

            Section("Seu critério") {
                Toggle("Escolher como eu escolho", isOn: $settings.useLearning)
                    .help("Usa as fotos que você já revisou neste evento e nos que ensinam o perfil.")
                if settings.useLearning, settings.enabled, let session {
                    LearningStatusLabel(state: model.learningState(for: session), session: session)
                }
            }
            .disabled(!settings.enabled)

            Section("Foco") {
                Picker(selection: $settings.focusLevel) {
                    ForEach(FocusLevel.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    Text("Nível")
                    Text(settings.focusLevel.explanation)
                }
                Group {
                    Picker("Onde conferir", selection: $settings.focusTarget) {
                        ForEach(FocusTarget.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Toggle(isOn: $settings.focusPerCamera) {
                        Text("Comparar cada câmera à parte")
                        Text("A nitidez de outra câmera não é julgada pela da sua.")
                    }
                }
                .disabled(settings.focusLevel == .off)
                if focusNotMeasured {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Este evento foi analisado sem medir o foco nos olhos. Por enquanto vale a nitidez geral.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Analisar de Novo…") { onOpen(.redo(.analysis)) }
                    }
                }
            }
            .disabled(!settings.enabled)

            Section("O que fazer com cada problema") {
                ForEach(SelectionRule.allCases) { rule in
                    Picker(rule.label, selection: $settings[dynamicMember: rule.setting]) {
                        ForEach(RuleAction.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }
                Stepper(value: $settings.keepPerSequence, in: 1...5) {
                    LabeledContent("Manter por sequência", value: Format.photos(settings.keepPerSequence))
                }
                .disabled(settings.duplicates == .ignore)
                Picker("Rigor", selection: $settings.rigor) {
                    ForEach(Rigor.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle(isOn: $settings.keepOnePerMoment) {
                    Text("Nunca deixar um momento sem foto")
                    Text("Se todas têm problema, a melhor fica, marcada como “Única do momento”.")
                }
            }
            .disabled(!settings.enabled)

            Section {
                Button("Voltar às Regras do Perfil") {
                    if let profileSettings { settings = profileSettings }
                }
                .disabled(profileSettings.map { AppModel.sameRules($0, settings) } ?? true)
                Button("Usar no Perfil…") { onOpen(.lesson) }
                    .help("Os próximos eventos começam com estas regras e com o que você ensinou aqui")
            }
            .buttonStyle(.link)
        }
        .onChange(of: settings) {
            // O ⌘Z já mudou o evento: aqui é só mostrar.
            guard let session, settings != model.cullingSettings(for: session) else { return }
            withAnimation(.snappy) { model.applyCulling(settings, to: sessionID, group: group.next()) }
        }
        .onChange(of: model.lastUndone) { follow() }
        .onChange(of: session.map { model.cullingSettings(for: $0) }) { follow() }
    }

    /// Mostra as regras que valem no evento (mudaram por outro caminho).
    private func follow() {
        guard let session else { return }
        let current = model.cullingSettings(for: session)
        if settings != current { settings = current }
    }
}

/// Mudanças seguidas no painel são um passo só do ⌘Z. Depois de uma pausa, a
/// próxima começa outro.
struct ChangeGroup {
    private var id = UUID()
    private var last = Date.distantPast

    mutating func next(now: Date = Date()) -> UUID {
        if now.timeIntervalSince(last) > 6 { id = UUID() }
        last = now
        return id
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
        var changed = 0
        if state?.model != nil, let session {
            for photo in session.photos where photo.override == nil && photo.decision?.changedByLearning == true { changed += 1 }
        }
        return SelectionLearningState.text(state, changedHere: changed)
    }
}
