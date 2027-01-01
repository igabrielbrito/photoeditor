import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// A pré-edição deste evento, depois da análise: perfil, estilo, intensidade e
/// recorte. A análise é a mesma, então refazer é rápido. Fotos editadas no
/// Lightroom só mudam se você pedir. Nada aqui muda o perfil nem o que ele
/// aprende.
struct EditPanel: View {
    @Environment(AppModel.self) private var model
    let sessionID: UUID
    /// Abre uma folha do evento ("Usar no Perfil…").
    let onOpen: (EventScreen.Sheet) -> Void
    @State private var choice: EditChoice
    @State private var pending: Task<Void, Never>?
    @State private var group = ChangeGroup()

    init(sessionID: UUID, initial: EditChoice, onOpen: @escaping (EventScreen.Sheet) -> Void) {
        self.sessionID = sessionID
        self.onOpen = onOpen
        _choice = State(initialValue: initial)
    }

    private var session: ImportSession? { model.shown(sessionID) }
    private var profile: Profile? { model.profile(choice.profileID) }

    var body: some View {
        Form {
            Section {
                Toggle("Pré-editar as fotos", isOn: $choice.editingEnabled)
                LabeledContent("Resultado") {
                    if model.replanning.contains(sessionID) {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Refazendo…")
                        }
                    } else if let session {
                        Text(summary(session))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }
            } footer: {
                Text("Só para este evento. O que você manteve ou rejeitou não muda.")
            }

            Section {
                Picker("Perfil", selection: $choice.profileID) {
                    ForEach(model.profiles) { profile in
                        Text(profile.name).tag(profile.id)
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
                Picker(selection: $choice.intensity) {
                    ForEach(StyleIntensity.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    Text("Intensidade")
                    Text(choice.intensity.explanation)
                }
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
            } footer: {
                Text("Este evento tem um visual só dele? Crie um perfil a partir daqui: ele começa com o que este sabe e com o que você editou.")
            }
            .disabled(!choice.editingEnabled)

            let edited = model.editedCount(sessionID)
            if edited > 0 {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(edited == 1 ? "1 foto que você editou no Lightroom" : "\(Format.photos(edited)) que você editou no Lightroom")
                        Text(edited == 1
                             ? "Fica como está. Se atualizar, a sua edição fica guardada e volta com ⌘Z."
                             : "Ficam como estão. Se atualizar, a sua edição fica guardada e volta com ⌘Z.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Atualizar Também") { model.applyEditing(choice, to: sessionID, replacingEdits: true, group: group.next()) }
                            .disabled(model.replanning.contains(sessionID))
                    }
                }
            }

            Section {
                Button("Criar Perfil a Partir do Evento…") { onOpen(.profile) }
                    .buttonStyle(.link)
                    .disabled(!model.canCreateProfile(from: sessionID))
                    .help("Um perfil novo, com o que este sabe e com o que você editou neste evento")
                Button("Usar no Perfil…") { onOpen(.lesson) }
                    .buttonStyle(.link)
                    .help("Os próximos eventos começam com estes ajustes e com o que você ensinou aqui")
            }
        }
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
            let step = group.next()
            pending = Task {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                model.applyEditing(new, to: sessionID, group: step)
            }
        }
        .onChange(of: model.lastUndone) {
            pending?.cancel()
            if let session { choice = model.editChoice(for: session) }
        }
    }

    private func summary(_ session: ImportSession) -> String {
        let planned = session.summary.planned
        return planned == 0 ? tr("Só as estrelas") : tr("\(Format.photos(planned)) com pré-edição")
    }
}
