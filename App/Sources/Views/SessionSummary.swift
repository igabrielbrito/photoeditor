import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// O evento em números: a seleção, os presets, as câmeras e o tempo de cada etapa.
struct SessionSummary: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession

    private struct PresetUse: Identifiable {
        var name: String
        var count: Int
        var id: String { name }
    }

    private var presets: [PresetUse] {
        let names = Dictionary((model.presets[session.profileID] ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var usage: [String: Int] = [:]
        for photo in session.photos {
            guard let id = photo.plan?.presetID else { continue }
            usage[names[id] ?? "Fora do perfil", default: 0] += 1
        }
        return usage.map { PresetUse(name: $0.key, count: $0.value) }.sorted { ($1.count, $0.name) < ($0.count, $1.name) }
    }

    var body: some View {
        let summary = session.summary
        Form {
            Section("Seleção") {
                LabeledContent("Fotos", value: Format.number(summary.photos))
                LabeledContent("Mantidas", value: count(summary.kept, of: summary.analyzed))
                LabeledContent("Rejeitadas", value: count(summary.rejected, of: summary.analyzed))
                LabeledContent("Revisadas por você", value: count(summary.reviewed, of: summary.analyzed))
                if summary.failed > 0 { LabeledContent("Não abriram", value: Format.number(summary.failed)) }
            }

            let reasons = CullReason.allCases.filter { summary.count(of: $0) > 0 }
            if !reasons.isEmpty || summary.onlyOfMoment > 0 {
                Section("O que o app encontrou") {
                    ForEach(reasons, id: \.self) { reason in
                        LabeledContent {
                            Text(Format.number(summary.count(of: reason)))
                        } label: {
                            Label(reason.pluralLabel, systemImage: reason.symbol)
                        }
                    }
                    if summary.onlyOfMoment > 0 {
                        LabeledContent {
                            Text(Format.number(summary.onlyOfMoment))
                        } label: {
                            Label("Únicas do momento", systemImage: "1.circle")
                        }
                        .help("Têm algum problema, mas ficaram porque não há outra foto daquele momento")
                    }
                }
            }

            if summary.planned > 0 {
                Section("Pré-edição") {
                    ForEach(presets) { preset in
                        LabeledContent(preset.name, value: count(preset.count, of: summary.planned))
                    }
                    if summary.monochrome > 0 { LabeledContent("Em preto e branco", value: Format.number(summary.monochrome)) }
                    if summary.denoise > 0 {
                        LabeledContent("Denoise sugerido", value: Format.number(summary.denoise))
                            .help("Fotos em que você costuma usar o Denoise do Lightroom")
                    }
                }
            }

            if summary.cameras.count > 1 {
                Section("Câmeras") {
                    ForEach(summary.cameras) { camera in
                        LabeledContent {
                            Text(Format.photos(camera.count))
                        } label: {
                            Text(camera.identity.model ?? "Câmera sem nome")
                            if let owner = camera.identity.owner { Text(owner) }
                            if let first = camera.first, let last = camera.last { Text("Das \(Format.time(first)) às \(Format.time(last))") }
                        }
                    }
                }
            }

            if let timings = session.timings { time(timings) }
        }
        .formStyle(.grouped)
        .navigationTitle(session.eventName.isEmpty ? "Resumo" : "Resumo de \(session.eventName)")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("OK") { dismiss() }
            }
        }
        .frame(width: 520, height: 620)
    }

    /// "28 (44%)"
    private func count(_ value: Int, of total: Int) -> String {
        total > 0 ? "\(Format.number(value)) (\(Format.percent(Double(value) / Double(total))))" : Format.number(value)
    }

    private func time(_ timings: ImportTimings) -> some View {
        Section {
            LabeledContent("Total", value: Format.seconds(timings.totalSeconds))
            if timings.copiedFiles > 0 { LabeledContent("Cópia", value: copy(timings)) }
            LabeledContent("Análise", value: analysis(timings))
            LabeledContent("Seleção e pré-edição", value: Format.seconds(timings.decisionSeconds))
            LabeledContent("Gravação dos ajustes", value: Format.seconds(timings.writeSeconds))
            if timings.parts > 1 { LabeledContent("Importado em", value: "\(timings.parts) partes") }
            if let mode = timings.analysisMode { LabeledContent("Velocidade", value: mode) }
        } header: {
            Text("Tempo do app")
        } footer: {
            Text("A sua revisão não entra na conta.")
        }
    }

    private func copy(_ timings: ImportTimings) -> String {
        var parts = [Format.seconds(timings.copySeconds), Format.photos(timings.copiedFiles)]
        if let speed = timings.copySpeed { parts.append(Format.speed(speed)) }
        return parts.joined(separator: " · ")
    }

    private func analysis(_ timings: ImportTimings) -> String {
        var text = Format.seconds(timings.analysisSeconds)
        if let rate = timings.photosPerSecond { text += " · \(Format.decimal(rate, digits: 1)) fotos por segundo" }
        return text
    }
}
