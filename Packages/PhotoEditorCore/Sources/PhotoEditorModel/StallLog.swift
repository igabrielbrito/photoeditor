import Foundation
import PhotoEditorCore

/// O que vai para o registro quando a janela para de atender: por quanto tempo e
/// onde. Só o que dá para sentir, e sem encher o arquivo quando acontece muito.
public struct StallLog: Sendable {
    /// Menos que isso passa sem ninguém notar: não vai para o registro.
    public static let limit: TimeInterval = 0.5
    /// Depois de uma linha, só uma pausa maior aparece antes disso.
    static let quiet: TimeInterval = 10

    private var last: (time: TimeInterval, seconds: TimeInterval)?
    private var skipped = 0

    public init() {}

    /// A linha desta pausa, ou nada, se ela não precisa aparecer.
    /// - Parameters:
    ///   - time: um relógio que só anda para a frente.
    ///   - place: ver `AppModel.whereabouts`.
    public mutating func line(for seconds: TimeInterval, at time: TimeInterval, place: String) -> String? {
        guard seconds >= Self.limit else { return nil }
        if let last, time - last.time < Self.quiet, seconds <= last.seconds {
            skipped += 1
            return nil
        }
        defer {
            last = (time, seconds)
            skipped = 0
        }
        let before = skipped == 0 ? "" : "; antes, mais \(skipped) \(skipped == 1 ? "menor" : "menores")"
        return "a janela parou por \(String(format: "%.1f", seconds)) s (\(place))\(before)"
    }
}

public extension AppModel {
    /// Em que tela você está e se o app está trabalhando, sem nomes (para o registro).
    var whereabouts: String {
        func event(_ id: UUID) -> String {
            "\(ActivityLog.label(id)), \(session(id)?.summary.photos ?? 0) fotos"
        }
        let screen: String
        if let frontReview {
            screen = "revisão do " + event(frontReview)
        } else {
            switch selection {
            case let .session(id): screen = event(id)
            case .profiles: screen = "perfis"
            case .exports: screen = "exportações"
            case .home, nil: screen = "início"
            }
        }
        return screen + (!isReady ? ", abrindo" : isWorking ? ", trabalhando" : "")
    }
}
