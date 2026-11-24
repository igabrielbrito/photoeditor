import PhotoEditorCore
import SwiftUI

/// Ajusta a seleção de um evento e mostra o resultado na hora: a análise já
/// está pronta, então mudar o foco ou o rigor só refaz a decisão. Os XMP são
/// regravados logo depois (fotos já editadas no Lightroom não mudam).
struct SelectionTuner: View {
    @Environment(AppModel.self) private var model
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
        }
        .formStyle(.grouped)
        .frame(width: 440)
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
        HStack(spacing: 14) {
            Image(systemName: "sparkles")
                .font(.title2)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Você editou \(Format.photos(count)) deste evento no Lightroom")
                    .font(.headline)
                Text("Ensine o app com as suas correções: nas próximas fotos parecidas ele já chega mais perto do seu resultado.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("Aprender com as Correções", action: action)
                .controlSize(.large)
        }
        .padding(16)
        .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
