import PhotoEditorCore
import SwiftUI

struct ProfilesView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedID: UUID?

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $selectedID) {
                ForEach(model.profiles) { profile in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(profile.name, systemImage: profile.symbol)
                        Text("\(model.presets[profile.id]?.count ?? 0) presets · \(model.exampleCounts[profile.id] ?? 0) exemplos")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 28)
                    }
                    .padding(.vertical, 3)
                    .tag(profile.id)
                    .contextMenu {
                        Button("Duplicar") { selectedID = model.addProfile(copying: profile).id }
                        Button("Apagar", role: .destructive) { model.deleteProfile(profile.id) }
                            .disabled(model.profiles.count <= 1)
                    }
                }
            }
            .frame(width: 240)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button {
                        selectedID = model.addProfile().id
                    } label: {
                        Label("Novo perfil", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                }
                .padding(10)
            }

            Divider()

            if let selectedID, model.profile(selectedID) != nil {
                ProfileEditor(profileID: selectedID)
                    .id(selectedID)
            } else {
                ContentUnavailableView("Escolha um perfil", systemImage: "slider.horizontal.3")
            }
        }
        .navigationTitle("Perfis")
        .onAppear {
            if selectedID == nil { selectedID = model.currentProfile?.id }
        }
    }
}

struct ProfileEditor: View {
    @Environment(AppModel.self) private var model
    let profileID: UUID
    @State private var confirmClearExamples = false

    private var profile: Binding<Profile> {
        Binding(
            get: { model.profile(profileID) ?? Profile.makeDefault() },
            set: { model.save($0) }
        )
    }

    private var presets: [LightroomPreset] { model.presets[profileID] ?? [] }
    private var exampleCount: Int { model.exampleCounts[profileID] ?? 0 }

    var body: some View {
        Form {
            general
            presetsSection
            learningSection
            cullingSection
            editingSection
            outputSection
        }
        .formStyle(.grouped)
        .confirmationDialog("Esquecer os \(exampleCount) exemplos deste perfil?", isPresented: $confirmClearExamples) {
            Button("Esquecer exemplos", role: .destructive) { model.clearExamples(of: profileID) }
        } message: {
            Text("As fotos não são apagadas. O perfil volta a usar só o preset padrão até aprender de novo.")
        }
    }

    // MARK: - Seções

    private var general: some View {
        Section("Geral") {
            TextField("Nome", text: profile.name)
            Picker("Ícone", selection: profile.symbol) {
                ForEach(Self.symbols, id: \.self) { symbol in
                    Label(Self.symbolNames[symbol] ?? symbol, systemImage: symbol).tag(symbol)
                }
            }
            TextField("Início do nome dos eventos", text: profile.eventNamePrefix, prompt: Text("Culto"))
            Picker("Arquivos", selection: profile.importing.fileTypes) {
                ForEach(ImportSettings.FileTypes.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle(isOn: profile.importing.resolveNameCollisionsWithCamera) {
                Text("Diferenciar câmeras com o mesmo nome de arquivo")
                Text("Se a 5D e a 6D gerarem IMG_1234, a segunda vira IMG_1234_6D.")
            }
        }
    }

    private var presetsSection: some View {
        Section {
            if presets.isEmpty {
                Text("Nenhum preset ainda. Importe os presets que você usa nesse tipo de trabalho.")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Preset padrão", selection: profile.editing.defaultPresetID) {
                    Text("Nenhum").tag(String?.none)
                    ForEach(presets) { preset in
                        Text(preset.displayName).tag(Optional(preset.id))
                    }
                }
                DisclosureGroup("\(presets.count) presets neste perfil") {
                    ForEach(presets) { preset in
                        HStack {
                            Text(preset.displayName)
                            Spacer()
                            if preset.id == profile.wrappedValue.editing.defaultPresetID {
                                Text("Padrão").font(.caption).foregroundStyle(.secondary)
                            }
                            Button {
                                model.removePreset(preset, from: profileID)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Remover do perfil")
                        }
                    }
                }
            }
            HStack {
                Button("Importar presets…") { importPresets(startingAt: nil) }
                Button("Abrir presets do Lightroom…") { importPresets(startingAt: AppModel.lightroomPresetsFolder) }
            }
        } header: {
            Text("Presets")
        } footer: {
            Text("Arquivos .xmp exportados do Lightroom (ou uma pasta com vários). O preset padrão é usado enquanto o perfil não tiver exemplos suficientes.")
                .foregroundStyle(.secondary)
        }
    }

    private var learningSection: some View {
        Section {
            Toggle(isOn: profile.editing.learnFromExamples) {
                Text("Aprender com as minhas edições")
                Text("Para cada foto nova, procura as fotos mais parecidas que você já editou e repete o preset e os ajustes que você usou nelas.")
            }
            LabeledContent("Fotos de exemplo") {
                HStack(spacing: 8) {
                    Text("\(exampleCount)").monospacedDigit()
                    if exampleCount < profile.wrappedValue.editing.minimumExamples {
                        Text("(mínimo \(profile.wrappedValue.editing.minimumExamples))").foregroundStyle(.secondary)
                    }
                }
            }
            Stepper(value: profile.editing.minimumExamples, in: 5...500, step: 5) {
                LabeledContent("Mínimo para começar", value: "\(profile.wrappedValue.editing.minimumExamples)")
            }
            HStack {
                Button("Adicionar fotos editadas…") {
                    if let folder = Finder.chooseFolder(
                        title: "Fotos editadas",
                        message: "Escolha uma pasta exportada do Lightroom com \"Original + Configurações\" (RAW + XMP), ou a pasta de um evento já editado na aba Local.",
                        prompt: "Aprender"
                    ).first {
                        model.learn(fromFolder: folder, profileID: profileID)
                    }
                }
                .disabled(model.learning != nil)
                Button("Esquecer exemplos…") { confirmClearExamples = true }
                    .disabled(exampleCount == 0)
            }
        } header: {
            Text("Aprendizado")
        } footer: {
            Text("Depois de editar um evento no Lightroom, use \"Aprender com minhas edições\" na tela do evento: o perfil fica melhor a cada culto.")
                .foregroundStyle(.secondary)
        }
    }

    private var cullingSection: some View {
        Section("Pré-seleção") {
            Toggle("Pré-selecionar fotos", isOn: profile.culling.enabled)
            Picker("Rigor", selection: profile.culling.rigor) {
                ForEach(Rigor.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            rulePicker("Desfocadas ou tremidas", selection: profile.culling.blur)
            rulePicker("Estouradas ou muito escuras", selection: profile.culling.badExposure)
            rulePicker("Repetidas (mesma cena em sequência)", selection: profile.culling.duplicates)
            if profile.wrappedValue.culling.duplicates != .ignore {
                Stepper(value: profile.culling.keepPerSequence, in: 1...5) {
                    LabeledContent("Manter por sequência", value: "\(profile.wrappedValue.culling.keepPerSequence)")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                rulePicker("Olhos fechados", selection: profile.culling.eyesClosed)
                Text("Em cultos, muita gente fecha os olhos orando ou adorando. \"Só marcar\" deixa a decisão com você.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(false)
    }

    private func rulePicker(_ title: String, selection: Binding<RuleAction>) -> some View {
        Picker(title, selection: selection) {
            ForEach(RuleAction.allCases, id: \.self) { Text($0.label).tag($0) }
        }
    }

    private var editingSection: some View {
        Section("Pré-edição") {
            Toggle("Pré-editar fotos", isOn: profile.editing.enabled)
            Toggle(isOn: profile.editing.harmonizeExposure) {
                Text("Uniformizar exposição")
                Text("Aproxima o brilho de cada foto do brilho típico do evento.")
            }
            if profile.wrappedValue.editing.harmonizeExposure {
                LabeledContent("Intensidade") {
                    Slider(value: profile.editing.exposureStrength, in: 0...1)
                        .frame(maxWidth: 220)
                }
                LabeledContent("Correção máxima") {
                    Picker("", selection: profile.editing.maxExposureShift) {
                        Text("0,5 EV").tag(0.5)
                        Text("1 EV").tag(1.0)
                        Text("1,5 EV").tag(1.5)
                        Text("2 EV").tag(2.0)
                    }
                    .labelsHidden()
                    .frame(maxWidth: 120)
                }
            }
            Toggle(isOn: profile.editing.harmonizeWhiteBalance) {
                Text("Uniformizar temperatura de cor")
                Text("Útil quando a câmera estava em balanço automático e a luz do palco mudava. Não age se o preset já fixa a temperatura.")
            }
            if profile.wrappedValue.editing.harmonizeWhiteBalance {
                LabeledContent("Intensidade") {
                    Slider(value: profile.editing.whiteBalanceStrength, in: 0...1)
                        .frame(maxWidth: 220)
                }
            }
        }
    }

    private var outputSection: some View {
        Section {
            Picker("Fotos rejeitadas", selection: profile.output.rejectMarking) {
                ForEach(OutputSettings.RejectMarking.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle(isOn: profile.output.writeKeywords) {
                Text("Palavras-chave com o motivo")
                Text("Ex.: \"PhotoEditor: desfocada\". Dá para filtrar no Lightroom.")
            }
            Picker("Estrelas nas mantidas", selection: profile.output.keptRating) {
                Text("Nenhuma").tag(0)
                ForEach(1...5, id: \.self) { Text(String(repeating: "★", count: $0)).tag($0) }
            }
            Picker("Estrelas nos destaques", selection: profile.output.highlightRating) {
                Text("Desligado").tag(0)
                ForEach(1...5, id: \.self) { Text(String(repeating: "★", count: $0)).tag($0) }
            }
        } header: {
            Text("Marcações no Lightroom")
        } footer: {
            Text("Destaques são as 10% melhores fotos mantidas do evento.")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Ações

    private func importPresets(startingAt folder: URL?) {
        let urls = Finder.chooseFolder(
            title: "Importar presets",
            message: "Escolha arquivos .xmp de presets ou pastas com eles.",
            prompt: "Importar",
            startingAt: folder,
            allowFiles: true,
            allowMultiple: true,
            fileExtensions: ["xmp"]
        )
        guard !urls.isEmpty else { return }
        model.importPresets(urls, into: profileID)
    }

    static let symbols = ["music.mic", "person.2", "camera.aperture", "heart", "leaf", "building.2", "airplane", "sparkles", "person.crop.square", "figure.2.and.child.holdinghands"]
    static let symbolNames: [String: String] = [
        "music.mic": "Culto / show",
        "person.2": "Casal",
        "camera.aperture": "Geral",
        "heart": "Casamento",
        "leaf": "Natureza",
        "building.2": "Cidade",
        "airplane": "Viagem",
        "sparkles": "Evento",
        "person.crop.square": "Retrato",
        "figure.2.and.child.holdinghands": "Família"
    ]
}
