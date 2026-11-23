import PhotoEditorCore
import SwiftUI

/// Resumo do evento: tempo de cada etapa, decisões e presets escolhidos.
struct SessionSummarySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession

    private var presetNames: [String: String] {
        Dictionary((model.presets[session.profileID] ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private var presetUsage: [(name: String, count: Int)] {
        var usage: [String: Int] = [:]
        for photo in session.photos {
            guard let id = photo.plan?.presetID else { continue }
            usage[presetNames[id] ?? "Preset", default: 0] += 1
        }
        return usage.sorted { $0.value > $1.value }.map { (name: $0.key, count: $0.value) }
    }

    private var methods: [(PredictionMethod, Int)] {
        var counts: [PredictionMethod: Int] = [:]
        for photo in session.photos {
            if let method = photo.plan?.method { counts[method, default: 0] += 1 }
        }
        return counts.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Fotos", value: "\(session.photos.count)")
                    LabeledContent("Mantidas", value: "\(session.keptCount)")
                    LabeledContent("Rejeitadas", value: "\(session.rejectedCount)")
                    ForEach(CullReason.allCases, id: \.self) { reason in
                        let count = session.count(of: reason)
                        if count > 0 {
                            LabeledContent {
                                Text("\(count)")
                            } label: {
                                Label(reason.pluralLabel, systemImage: reason.symbol)
                            }
                        }
                    }
                    let denoise = session.photos.filter { $0.plan?.denoiseSuggested == true }.count
                    if denoise > 0 {
                        LabeledContent {
                            Text("\(denoise)")
                        } label: {
                            Label("Denoise sugerido", systemImage: "wand.and.sparkles")
                        }
                    }
                } header: {
                    Text("Seleção")
                }

                if !presetUsage.isEmpty {
                    Section("Pré-edição") {
                        ForEach(presetUsage, id: \.name) { item in
                            LabeledContent(item.name) {
                                Text("\(item.count) · \(Format.percent(Double(item.count) / Double(max(session.photos.count, 1))))")
                                    .monospacedDigit()
                            }
                        }
                        ForEach(methods, id: \.0) { method, count in
                            LabeledContent("Método", value: "\(method.label) (\(count))")
                        }
                    }
                }

                if let timings = session.timings {
                    Section {
                        LabeledContent("Total", value: Format.seconds(timings.totalSeconds))
                        if timings.copiedFiles > 0 {
                            LabeledContent("Cópia", value: copyDetail(timings))
                        }
                        LabeledContent("Análise", value: analysisDetail(timings))
                        LabeledContent("Seleção e pré-edição", value: Format.seconds(timings.decisionSeconds))
                        LabeledContent("Gravação dos XMP", value: Format.seconds(timings.writeSeconds))
                        if timings.parts > 1 {
                            LabeledContent("Importado em", value: "\(timings.parts) partes")
                        }
                        if let mode = timings.analysisMode {
                            LabeledContent("Velocidade da análise", value: mode)
                        }
                        if let animation = timings.animation {
                            LabeledContent("Animação", value: animation)
                        }
                    } header: {
                        Text("Tempo")
                    } footer: {
                        Text("Só o processamento automático. O tempo da sua revisão no Lightroom não entra aqui.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Resumo de \(session.eventName)")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
        .frame(width: 520, height: 620)
    }

    private func copyDetail(_ timings: ImportTimings) -> String {
        var text = "\(Format.seconds(timings.copySeconds)) · \(Format.photos(timings.copiedFiles))"
        if let speed = timings.copySpeed { text += " · \(Format.speed(speed))" }
        return text
    }

    private func analysisDetail(_ timings: ImportTimings) -> String {
        var text = Format.seconds(timings.analysisSeconds)
        if let rate = timings.photosPerSecond { text += " · \(Format.decimal(rate, digits: 1)) fotos/s" }
        return text
    }
}
