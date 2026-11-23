import PhotoEditorCore
import SwiftUI

// Textos em português para os tipos do núcleo.

extension CullReason {
    var label: String {
        switch self {
        case .blurry: return "Desfocada"
        case .eyesClosed: return "Olhos fechados"
        case .overexposed: return "Estourada"
        case .underexposed: return "Escura"
        case .duplicate: return "Repetida"
        }
    }

    var pluralLabel: String {
        switch self {
        case .blurry: return "Desfocadas"
        case .eyesClosed: return "Olhos fechados"
        case .overexposed: return "Estouradas"
        case .underexposed: return "Escuras"
        case .duplicate: return "Repetidas"
        }
    }

    var symbol: String {
        switch self {
        case .blurry: return "camera.metering.unknown"
        case .eyesClosed: return "eye.slash"
        case .overexposed: return "sun.max"
        case .underexposed: return "moon"
        case .duplicate: return "square.on.square"
        }
    }
}

extension RuleAction {
    var label: String {
        switch self {
        case .reject: return "Rejeitar"
        case .flag: return "Só marcar"
        case .ignore: return "Ignorar"
        }
    }
}

extension Rigor {
    var label: String {
        switch self {
        case .gentle: return "Suave"
        case .balanced: return "Equilibrado"
        case .strict: return "Rigoroso"
        }
    }
}

extension OutputSettings.RejectMarking {
    var label: String {
        switch self {
        case .rejectRating: return "Marcar como rejeitada"
        case .redLabel: return "Rótulo vermelho"
        case .keywordOnly: return "Só palavra-chave"
        }
    }
}

extension ImportSettings.FileTypes {
    var label: String {
        switch self {
        case .rawOnly: return "Só RAW"
        case .rawAndJPEG: return "RAW e JPEG"
        }
    }
}

extension EditPlan.Source {
    var label: String {
        switch self {
        case .examples: return "Aprendido das suas edições"
        case .preset: return "Preset do perfil"
        case .none: return "Sem pré-edição"
        }
    }
}

enum Format {
    static let bytes: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    static func size(_ value: Int64) -> String { bytes.string(fromByteCount: value) }

    static func photos(_ count: Int) -> String { count == 1 ? "1 foto" : "\(count) fotos" }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "pt_BR")))
    }

    static func shortDay(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "pt_BR")))
    }

    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "pt_BR")))
    }

    static func relative(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "hoje, \(time(date))" }
        if calendar.isDateInYesterday(date) { return "ontem, \(time(date))" }
        return shortDay(date)
    }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "" }
        if seconds < 60 { return "menos de 1 min" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "cerca de \(minutes) min" }
        return "cerca de \(minutes / 60) h \(minutes % 60) min"
    }

    static func shutter(_ seconds: Double) -> String {
        if seconds >= 1 { return String(format: "%.1f s", seconds) }
        return "1/\(Int((1 / seconds).rounded())) s"
    }

    static func exposure(_ value: Double) -> String {
        String(format: "%@%.2f EV", value > 0 ? "+" : "", value)
    }
}

extension PredictionMethod {
    var label: String {
        switch self {
        case .automatic: return "Automático"
        case .neighbors: return "Fotos parecidas"
        case .model: return "Modelo treinado"
        case .combined: return "Combinado"
        }
    }

    var explanation: String {
        switch self {
        case .automatic: return "Usa o método que acertou mais na última avaliação com as suas fotos."
        case .neighbors: return "Procura as fotos mais parecidas que você já editou e repete o que fez nelas."
        case .model: return "Um modelo treinado no Mac prevê o preset e os ajustes de cada foto."
        case .combined: return "A média das fotos parecidas com o modelo treinado."
        }
    }
}

extension AnalysisAnimation {
    var label: String {
        switch self {
        case .full: return "Completa"
        case .simple: return "Simples"
        case .off: return "Desligada"
        }
    }
}

extension AnalysisSpeed {
    var label: String {
        switch self {
        case .automatic: return "Automática"
        case .maximum: return "Máxima"
        case .economic: return "Econômica"
        }
    }
}

extension Format {
    static let portuguese = Locale(identifier: "pt_BR")

    /// "112 MB/s"
    static func speed(_ bytesPerSecond: Double) -> String {
        size(Int64(bytesPerSecond)) + "/s"
    }

    static func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)).locale(portuguese))
    }

    static func decimal(_ value: Double, digits: Int = 2) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(portuguese))
    }

    static func seconds(_ value: Double) -> String {
        let total = Int(value.rounded())
        if total < 60 { return "\(total) s" }
        return "\(total / 60) min \(String(format: "%02d", total % 60)) s"
    }
}

extension LearningReport {
    /// Resumo curto para avisos.
    var shortSummary: String {
        var parts: [String] = []
        if let accuracy = best?.presetAccuracy { parts.append("preset certo em \(Format.percent(accuracy)) das fotos") }
        if let exposure = best?.exposureError { parts.append("exposição com erro médio de \(Format.decimal(exposure)) EV") }
        if let temperature = best?.temperatureError { parts.append("temperatura com erro médio de \(Int(temperature.rounded())) K") }
        let detail = parts.isEmpty ? "" : ": " + parts.joined(separator: ", ")
        return "Avaliado em \(Format.photos(evaluatedCount)). Melhor método: \(bestMethod.label.lowercased())\(detail)."
    }

    /// Relatório completo em texto (só números, sem fotos) para compartilhar.
    var text: String {
        var lines: [String] = []
        lines.append("Relatório de aprendizado do PhotoEditor — \(createdAt.formatted(.dateTime.day().month().year().hour().minute().locale(Format.portuguese)))")
        lines.append("Exemplos: \(exampleCount) · avaliados: \(evaluatedCount) · partes: \(folds)\(groupedByEvent ? " (separadas por evento, \(eventCount) eventos)" : "")")
        if unrecognizedPresetCount > 0 { lines.append("Fotos sem preset reconhecido: \(unrecognizedPresetCount)") }
        lines.append("Melhor método: \(bestMethod.label)")
        lines.append("")
        func row(_ title: String, _ metrics: LearningMetrics) -> String {
            var columns = [title]
            columns.append("preset \(metrics.presetAccuracy.map(Format.percent) ?? "—")")
            columns.append("exposição \(metrics.exposureError.map { Format.decimal($0) + " EV" } ?? "—")")
            columns.append("temperatura \(metrics.temperatureError.map { "\(Int($0.rounded())) K" } ?? "—")")
            columns.append("tint \(metrics.tintError.map { Format.decimal($0, digits: 1) } ?? "—")")
            if let denoise = metrics.denoiseAccuracy { columns.append("denoise \(Format.percent(denoise))") }
            return columns.joined(separator: " · ")
        }
        for result in results { lines.append(row(result.method.label, result.metrics)) }
        lines.append(row("Só o preset padrão", baseline))
        if let errors = best?.parameterErrors, !errors.isEmpty {
            lines.append("")
            lines.append("Outros ajustes (erro médio): " + errors.sorted { $0.key < $1.key }.map { "\($0.key) \(Format.decimal($0.value, digits: 1))" }.joined(separator: ", "))
        }
        if !perPreset.isEmpty {
            lines.append("")
            lines.append("Por preset: " + perPreset.map { "\($0.name) \(Format.percent($0.accuracy)) (\($0.count))" }.joined(separator: ", "))
        }
        lines.append("")
        lines.append("Pesos da comparação: vizinhos \(weights.neighbors) · ISO \(Format.decimal(weights.iso, digits: 3)) · brilho \(Format.decimal(weights.luma, digits: 2)) · temperatura \(Format.decimal(weights.whiteBalance, digits: 4))")
        return lines.joined(separator: "\n")
    }
}
