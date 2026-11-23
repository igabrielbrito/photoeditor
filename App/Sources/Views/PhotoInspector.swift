import PhotoEditorCore
import SwiftUI

/// Inspetor: decisão, motivos, pré-edição e dados da câmera da foto selecionada.
struct PhotoInspector: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let photo: SessionPhoto

    private var presetName: String? {
        guard let id = photo.plan?.presetID else { return nil }
        return model.presets[session.profileID]?.first(where: { $0.id == id })?.name
    }

    var body: some View {
        Form {
            Section {
                Color.clear
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .overlay {
                        ThumbnailImage(url: AppInfo.thumbnailsDirectory(for: session.id).appendingPathComponent(photo.id + ".jpg"))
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
                    LabeledContent("Nitidez", value: String(format: "%.0f", analysis.subjectSharpness))
                    LabeledContent("Luz média", value: String(format: "%.0f%%", analysis.exposure.meanLuma * 100))
                    LabeledContent("Áreas estouradas", value: String(format: "%.1f%%", analysis.exposure.highlightClip * 100))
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
/// sobre a imagem e os mesmos atalhos da grade.
struct PreviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession
    let photoIDs: [String]
    @Binding var selectedID: String

    private var photo: SessionPhoto? {
        model.session(session.id)?.photos.first(where: { $0.id == selectedID })
    }

    private var index: Int? { photoIDs.firstIndex(of: selectedID) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LargePreview(
                url: session.folderURL.appendingPathComponent(selectedID),
                fallback: AppInfo.thumbnailsDirectory(for: session.id).appendingPathComponent(selectedID + ".jpg")
            )
            .padding(.horizontal, 24)
            .padding(.top, 70)
            .padding(.bottom, 96)
        }
        .overlay(alignment: .top) { header }
        .overlay(alignment: .bottom) { controls }
        .frame(minWidth: 980, idealWidth: 1240, minHeight: 680, idealHeight: 880)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
        .onKeyPress(.space) {
            dismiss()
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "pxuPXU")) { press in
            guard let photo else { return .ignored }
            switch press.characters.lowercased() {
            case "p": model.setVerdict(.keep, for: [photo.id], in: session.id)
            case "x": model.setVerdict(.reject, for: [photo.id], in: session.id)
            case "u": model.setVerdict(photo.decision?.verdict, for: [photo.id], in: session.id)
            default: return .ignored
            }
            if press.characters.lowercased() != "u" { _ = step(1) }
            return .handled
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(selectedID)
                    .font(.headline)
                if let index {
                    Text("\(index + 1) de \(photoIDs.count)")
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

            Button("Fechar", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    private var controls: some View {
        GlassEffectContainer(spacing: 14) {
            HStack(spacing: 14) {
                Button("Anterior", systemImage: "chevron.left") { _ = step(-1) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.extraLarge)
                    .disabled(index == 0)

                if let photo {
                    HStack(spacing: 8) {
                        verdictButton("Manter", symbol: "checkmark", key: "P", verdict: .keep, photo: photo)
                        verdictButton("Rejeitar", symbol: "xmark", key: "X", verdict: .reject, photo: photo)
                    }
                    .padding(6)
                    .glassEffect(.regular.interactive(), in: .capsule)
                }

                Button("Próxima", systemImage: "chevron.right") { _ = step(1) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.extraLarge)
                    .disabled(index == photoIDs.count - 1)
            }
        }
        .padding(.bottom, 22)
    }

    private func verdictButton(_ title: String, symbol: String, key: String, verdict: Verdict, photo: SessionPhoto) -> some View {
        let selected = photo.verdict == verdict
        return Button {
            model.setVerdict(verdict, for: [photo.id], in: session.id)
        } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .frame(minWidth: 96)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(selected ? (verdict == .keep ? Color.green : Color.red) : Color.secondary.opacity(0.25))
        .help("\(title) (\(key))")
    }

    private func step(_ offset: Int) -> KeyPress.Result {
        guard let index else { return .ignored }
        let next = min(max(index + offset, 0), photoIDs.count - 1)
        selectedID = photoIDs[next]
        return .handled
    }
}
