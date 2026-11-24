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

    var body: some View {
        Form {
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
            } header: {
                Label("Foco", systemImage: "scope")
            }

            Section("Outras regras") {
                Picker("Rigor", selection: $settings.rigor) {
                    ForEach(Rigor.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Caretas", selection: $settings.expression) {
                    ForEach(RuleAction.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Olhos fechados", selection: $settings.eyesClosed) {
                    ForEach(RuleAction.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Stepper(value: $settings.keepPerSequence, in: 1...5) {
                    LabeledContent("Manter por sequência", value: "\(settings.keepPerSequence)")
                }
            }

            Section {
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
                Text("Muda só este evento. Suas escolhas manuais e as fotos já editadas no Lightroom ficam como estão.")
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
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: settings) {
            withAnimation(.snappy) { model.applyCulling(settings, to: sessionID) }
        }
    }
}

/// Aviso na revisão: você editou fotos deste evento no Lightroom.
struct LearnFromLightroomBanner: View {
    let count: Int
    var action: () -> Void

    var body: some View {
        // Lado a lado quando cabe; numa janela estreita, o botão vai para baixo do texto.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                icon
                message
                    .frame(maxWidth: 440, alignment: .leading)
                Spacer(minLength: 12)
                button
            }
            HStack(alignment: .top, spacing: 14) {
                icon
                VStack(alignment: .leading, spacing: 10) {
                    message
                    button
                }
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var icon: some View {
        Image(systemName: "sparkles")
            .font(.title2)
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
    }

    private var message: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Você editou \(Format.photos(count)) deste evento no Lightroom")
                .font(.headline)
            Text("Ensine o app com as suas correções: nas próximas fotos parecidas ele já chega mais perto do seu resultado.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var button: some View {
        Button("Aprender com as Correções", action: action)
            .controlSize(.large)
            .fixedSize()
    }
}
