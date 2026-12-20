import PhotoEditorCore
import SwiftUI

/// Ajusta a pré-edição de um evento depois da análise: perfil, estilo,
/// intensidade e recorte. A análise é a mesma, então refazer é rápido; os
/// XMP são regravados logo depois (fotos editadas no Lightroom não mudam).
/// Nada aqui muda o perfil nem o que ele aprende.
struct EditTuner: View {
    @Environment(AppModel.self) private var model
    let sessionID: UUID
    @State private var choice: AppModel.EditChoice
    @State private var pending: Task<Void, Never>?

    init(sessionID: UUID, initial: AppModel.EditChoice) {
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
            } footer: {
                Text("Suas escolhas manuais e as fotos já editadas no Lightroom ficam como estão.")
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
            // Espera você parar de mexer (cada mudança refaz o evento inteiro).
            pending?.cancel()
            pending = Task {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                model.applyEditing(new, to: sessionID)
            }
        }
    }

    private func summary(_ session: ImportSession) -> String {
        let planned = session.photos.filter { $0.plan != nil && $0.verdict == .keep }
        let softened = planned.filter { $0.plan?.notes?.contains(.softened) == true }.count
        var text = "\(Format.photos(planned.count)) mantidas pré-editadas"
        if softened > 0, choice.intensity != .full { text += " · \(softened) mais naturais" }
        return text
    }
}

/// Aviso no topo da revisão (conteúdo, sem vidro): ícone, texto e ações.
struct NoticeBanner<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    var busy = false
    @ViewBuilder let actions: () -> Actions
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        // Lado a lado quando cabe; numa janela estreita, os botões vão para baixo do texto.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                icon
                text
                    .frame(maxWidth: 460, alignment: .leading)
                Spacer(minLength: 12)
                HStack(spacing: 8) { actions() }
                    .fixedSize()
            }
            HStack(alignment: .top, spacing: 14) {
                icon
                VStack(alignment: .leading, spacing: 10) {
                    text
                    HStack(spacing: 8) { actions() }
                }
                Spacer(minLength: 0)
            }
        }
        .controlSize(.large)
        .padding(16)
        .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var icon: some View {
        Group {
            if busy {
                ProgressView()
                    .controlSize(.regular)
            } else {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(appearsActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
        }
        .frame(width: 30)
        .accessibilityHidden(true)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Aviso: o Lightroom aberto ainda não leu o que mudou no app.
struct LightroomReopenBanner: View {
    @Environment(AppModel.self) private var model
    let sessionID: UUID

    var body: some View {
        if model.reopeningLightroom == sessionID {
            if model.waitingLightroomQuit {
                NoticeBanner(
                    symbol: "hand.raised",
                    title: "Feche o Lightroom para continuar",
                    message: "Ele não fechou sozinho (talvez esteja pedindo uma confirmação). Feche com ⌘Q: o PhotoEditor abre ele de novo neste evento."
                ) {
                    Button("Cancelar") { model.cancelLightroomReopen() }
                }
            } else {
                NoticeBanner(
                    symbol: "arrow.triangle.2.circlepath",
                    title: "Reabrindo o Lightroom…",
                    message: "Ele fecha e abre de novo, já lendo os ajustes novos.",
                    busy: true
                ) {
                    EmptyView()
                }
            }
        } else {
            NoticeBanner(
                symbol: "arrow.triangle.2.circlepath",
                title: "O Lightroom ainda mostra os ajustes anteriores",
                message: "Ele só lê o que mudou aqui quando é aberto de novo. Reabrir fecha o Lightroom (como o ⌘Q) e abre de novo neste evento."
            ) {
                Button("Reabrir o Lightroom") { model.reopenLightroom(sessionID) }
            }
        }
    }
}

/// Aviso: fotos do evento estão só no iCloud (fora deste Mac).
struct CloudOnlyBanner: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let count: Int

    var body: some View {
        let downloading = model.cloudDownloads.contains(session.id)
        NoticeBanner(
            symbol: "icloud.and.arrow.down",
            title: downloading ? "Baixando \(Format.photos(count)) do iCloud…" : "\(Format.photos(count)) deste evento estão só no iCloud",
            message: "O Lightroom espera o download para mostrar essas fotos. \"Manter neste Mac\" baixa todas e não deixa o macOS tirá-las de novo enquanto você trabalha.",
            busy: downloading
        ) {
            if session.keepDownloaded == true {
                Button("Baixar Agora") { model.downloadFromICloud(session.id) }
                    .disabled(downloading)
            } else {
                Button("Manter neste Mac") { model.keepDownloaded(session.id) }
            }
        }
    }
}
