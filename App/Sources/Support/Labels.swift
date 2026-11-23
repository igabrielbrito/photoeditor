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
