import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// Ajusta a pré-edição de um evento depois da análise: perfil, estilo,
/// intensidade e recorte. A análise é a mesma, então refazer é rápido; os XMP
/// são regravados logo depois. Fotos editadas no Lightroom só mudam se você
/// pedir. Nada aqui muda o perfil nem o que ele aprende.
struct EditTuner: View {
    @Environment(AppModel.self) private var model
    let sessionID: UUID
    @State private var choice: EditChoice
    @State private var pending: Task<Void, Never>?
    /// Tudo o que você muda com o painel aberto é um passo só do ⌘Z.
    @State private var group = UUID()

    init(sessionID: UUID, initial: EditChoice) {
        self.sessionID = sessionID
        _choice = State(initialValue: initial)
    }

    private var session: ImportSession? { model.session(sessionID) }
    private var profile: Profile? { model.profile(choice.profileID) }

    var body: some View {
        Form {
            Section {
                Picker("Perfil", selection: $choice.profileID) {
                    ForEach(model.profiles) { profile in
                        Label(profile.name, systemImage: profile.symbol).tag(profile.id)
                    }
                    if profile == nil {
                        Text("Perfil apagado").tag(choice.profileID)
                    }
                }
                if let profile, profile.styleBook.isActive {
                    Picker("Estilo", selection: $choice.styleOverride) {
                        Text("O de cada câmera").tag(UUID?.none)
                        ForEach(profile.styleBook.styles) { style in
                            Text(style.name).tag(Optional(style.id))
                        }
                    }
                }
            } footer: {
                Text("Quer um visual só para este evento? Crie um perfil em Perfis, com os presets dele, e escolha aqui.")
            }

            Section {
                Toggle(isOn: $choice.editingEnabled) {
                    Text("Pré-editar as fotos")
                    if !choice.editingEnabled { Text("O app grava só as estrelas.") }
                }
                Group {
                    Picker("Intensidade", selection: $choice.intensity) {
                        ForEach(StyleIntensity.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text(choice.intensity.explanation)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Picker(selection: $choice.cropping) {
                        ForEach(CroppingMode.allCases, id: \.self) { Text($0.label).tag($0) }
                    } label: {
                        Text("Recorte")
                        Text(choice.cropping.explanation)
                    }
                    Toggle(isOn: $choice.allowMonochrome) {
                        Text("Preto e branco")
                        Text(choice.allowMonochrome ? "O app pode deixar fotos em P&B." : "Nenhuma foto em P&B, nem como sugestão.")
                    }
                }
                .disabled(!choice.editingEnabled)
            } footer: {
                Text("Vale só para este evento: o perfil não muda e não aprende com isso.")
            }

            Section {
                LabeledContent("Resultado") {
                    if model.replanning.contains(sessionID) {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Refazendo a pré-edição…")
                        }
                    } else if let session {
                        Text(summary(session))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }
                let edited = model.editedCount(sessionID)
                if edited > 0 {
                    LabeledContent {
                        Button("Atualizar Também") { model.applyEditing(choice, to: sessionID, replacingEdits: true, group: group) }
                            .disabled(model.replanning.contains(sessionID))
                    } label: {
                        Text(edited == 1 ? "1 foto que você editou no Lightroom" : "\(Format.photos(edited)) que você editou no Lightroom")
                        Text("\(edited == 1 ? "Fica como está" : "Ficam como estão"). Se atualizar, a sua edição fica guardada e volta com ⌘Z.")
                    }
                }
            } footer: {
                Text("O que você manteve ou rejeitou não muda.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: choice) { old, new in
            // Outro perfil: o estilo escolhido era do perfil anterior.
            if old.profileID != new.profileID, new.styleOverride != nil,
               !(profile?.styleBook.styles.contains { $0.id == new.styleOverride } ?? false) {
                choice.styleOverride = nil
                return
            }
            // O ⌘Z já mudou o evento: aqui é só mostrar.
            guard let session, new != model.editChoice(for: session) else { return }
            // Espera você parar de mexer (cada mudança refaz o evento inteiro).
            pending?.cancel()
            pending = Task {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                model.applyEditing(new, to: sessionID, group: group)
            }
        }
        .onChange(of: model.lastUndone) {
            pending?.cancel()
            if let session { choice = model.editChoice(for: session) }
        }
    }

    private func summary(_ session: ImportSession) -> String {
        let planned = session.summary.planned
        return planned == 0 ? "Nenhuma foto pré-editada" : "\(Format.photos(planned)) com pré-edição"
    }
}
