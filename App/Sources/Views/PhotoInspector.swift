import PhotoEditorCore
import SwiftUI

/// Detalhes de uma foto: decisão, motivos, pré-edição e dados da câmera.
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
                ThumbnailImage(url: AppInfo.thumbnailsDirectory(for: session.id).appendingPathComponent(photo.id + ".jpg"))
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .listRowInsets(EdgeInsets())
                Text(photo.id)
                    .font(.headline)
                    .textSelection(.enabled)
            }

            Section("Decisão") {
                Picker("Decisão", selection: Binding(
                    get: { photo.verdict },
                    set: { model.setVerdict($0, for: [photo.id], in: session.id) }
                )) {
                    Label("Manter", systemImage: "checkmark").tag(Verdict.keep)
                    Label("Rejeitar", systemImage: "xmark").tag(Verdict.reject)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if photo.override != nil {
                    HStack {
                        Label("Escolha sua", systemImage: "hand.raised")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Voltar ao automático") {
                            model.setVerdict(photo.decision?.verdict, for: [photo.id], in: session.id)
                        }
                        .buttonStyle(.link)
                    }
                    .font(.callout)
                }

                let decision = photo.effectiveDecision
                if let decision, !decision.allReasons.isEmpty {
                    ForEach(decision.allReasons, id: \.self) { reason in
                        let rejecting = decision.rejectReasons.contains(reason)
                        Label {
                            Text(reason.label)
                            Text(rejecting ? "Motivo da rejeição" : "Só marcada")
                        } icon: {
                            Image(systemName: reason.symbol).foregroundStyle(rejecting ? Color.red : Color.orange)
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
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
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
                Section("Foto") {
                    if let date = analysis.captureDate {
                        LabeledContent("Horário", value: date.formatted(.dateTime.hour().minute().second()))
                    }
                    if let camera = analysis.cameraModel { LabeledContent("Câmera", value: camera) }
                    if let lens = analysis.lensModel { LabeledContent("Lente", value: lens) }
                    LabeledContent("Exposição", value: exposureLine(analysis))
                    if let temperature = analysis.asShotTemperature {
                        LabeledContent("Balanço da câmera", value: "\(Int(temperature)) K")
                    }
                    if !analysis.faces.isEmpty {
                        LabeledContent("Rostos", value: "\(analysis.faces.count)")
                    }
                }

                Section("Medições") {
                    LabeledContent("Nitidez", value: String(format: "%.0f", analysis.subjectSharpness))
                    LabeledContent("Luz média", value: String(format: "%.0f%%", analysis.exposure.meanLuma * 100))
                    LabeledContent("Estourado", value: String(format: "%.1f%%", analysis.exposure.highlightClip * 100))
                    if let aesthetic = analysis.aestheticScore {
                        LabeledContent("Nota estética", value: String(format: "%.2f", aesthetic))
                    }
                    if let score = photo.decision?.score {
                        LabeledContent("Nota no evento", value: String(format: "%.0f", score * 100))
                    }
                }
            }
        }
        .formStyle(.grouped)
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

/// Visualização grande (Espaço), com navegação e atalhos P/X/U.
struct PreviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession
    let photoIDs: [String]
    @Binding var selectedID: String

    private var photo: SessionPhoto? {
        model.session(session.id)?.photos.first(where: { $0.id == selectedID })
    }

    var body: some View {
        VStack(spacing: 0) {
            LargePreview(url: session.folderURL.appendingPathComponent(selectedID))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
            HStack(spacing: 12) {
                Text(selectedID).font(.headline)
                if let photo {
                    ForEach(photo.effectiveDecision?.allReasons ?? [], id: \.self) { reason in
                        Label(reason.label, systemImage: reason.symbol)
                            .font(.callout)
                            .foregroundStyle(photo.effectiveDecision?.rejectReasons.contains(reason) == true ? Color.red : Color.orange)
                    }
                }
                Spacer()
                if let photo {
                    Picker("Decisão", selection: Binding(
                        get: { photo.verdict },
                        set: { model.setVerdict($0, for: [photo.id], in: session.id) }
                    )) {
                        Text("Manter (P)").tag(Verdict.keep)
                        Text("Rejeitar (X)").tag(Verdict.reject)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)
                }
                Button("Fechar") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)
        }
        .frame(minWidth: 900, idealWidth: 1200, minHeight: 640, idealHeight: 860)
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

    private func step(_ offset: Int) -> KeyPress.Result {
        guard let index = photoIDs.firstIndex(of: selectedID) else { return .ignored }
        let next = min(max(index + offset, 0), photoIDs.count - 1)
        selectedID = photoIDs[next]
        return .handled
    }
}
