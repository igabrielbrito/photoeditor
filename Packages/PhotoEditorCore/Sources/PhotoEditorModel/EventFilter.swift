import Foundation
import PhotoEditorCore

/// Quais fotos do evento a grade mostra.
public struct EventFilter: Equatable, Sendable {
    public enum Show: CaseIterable, Sendable {
        case all, kept, rejected

        public var label: String {
            switch self {
            case .all: return tr("Todas")
            case .kept: return tr("Mantidas")
            case .rejected: return tr("Rejeitadas")
            }
        }

        /// O nome, num evento em que você escolhe antes de editar.
        public func label(in session: ImportSession) -> String {
            guard session.choosesFirst == true else { return label }
            switch self {
            case .all: return tr("Todas")
            case .kept: return tr("Escolhidas")
            case .rejected: return tr("De fora")
            }
        }

        public func count(in summary: EventSummary) -> Int {
            switch self {
            case .all: return summary.analyzed
            case .kept: return summary.kept
            case .rejected: return summary.rejected
            }
        }
    }

    /// Pela pré-edição.
    public enum Edit: CaseIterable, Sendable {
        case suggestions, review, monochrome

        public var label: String {
            switch self {
            case .suggestions: return tr("Com outra versão para testar")
            case .review: return tr("Vale conferir a edição")
            case .monochrome: return tr("Em preto e branco")
            }
        }

        public var symbol: String {
            switch self {
            case .suggestions: return "rectangle.2.swap"
            case .review: return "exclamationmark.bubble"
            case .monochrome: return "circle.lefthalf.filled"
            }
        }

        public func count(in summary: EventSummary) -> Int {
            switch self {
            case .suggestions: return summary.withSuggestions
            case .review: return summary.editToCheck
            case .monochrome: return summary.monochrome
            }
        }

        public func matches(_ photo: SessionPhoto) -> Bool {
            guard let plan = photo.plan else { return false }
            switch self {
            case .suggestions: return plan.hasSuggestions
            case .review: return plan.needsReview == true
            case .monochrome: return plan.isMonochrome
            }
        }
    }

    public var show: Show = .all
    public var reason: CullReason?
    public var edit: Edit?
    /// Só as que você ainda não revisou.
    public var onlyToReview = false
    /// Só as que ficaram por ser a única foto do momento.
    public var onlyOfMoment = false
    /// Só os destaques.
    public var onlyHighlights = false
    /// Só as de uma câmera (a chave dela em `CameraIdentity`).
    public var camera: String?

    public init(show: Show = .all, reason: CullReason? = nil, edit: Edit? = nil, onlyToReview: Bool = false, onlyOfMoment: Bool = false, onlyHighlights: Bool = false, camera: String? = nil) {
        self.show = show
        self.reason = reason
        self.edit = edit
        self.onlyToReview = onlyToReview
        self.onlyOfMoment = onlyOfMoment
        self.onlyHighlights = onlyHighlights
        self.camera = camera
    }

    /// Só aparecem fotos já analisadas.
    public func matches(_ photo: SessionPhoto) -> Bool {
        guard photo.analysis != nil else { return false }
        switch show {
        case .all: break
        case .kept: guard photo.isDecided, photo.verdict == .keep else { return false }
        case .rejected: guard photo.isDecided, photo.verdict == .reject else { return false }
        }
        if onlyToReview, !photo.isDecided || photo.override != nil { return false }
        if onlyOfMoment, photo.decision?.isOnlyOfMoment != true { return false }
        if onlyHighlights, !photo.isHighlight { return false }
        if let camera, photo.analysis?.camera.primaryKey != camera { return false }
        // As mesmas que a contagem do filtro.
        if let reason, photo.effectiveDecision?.allReasons.contains(reason) != true { return false }
        if let edit, !edit.matches(photo) { return false }
        return true
    }

    /// Há um filtro além de Todas, Mantidas e Rejeitadas.
    public var isNarrowed: Bool { reason != nil || edit != nil || camera != nil || onlyToReview || onlyOfMoment || onlyHighlights }

    /// O filtro em palavras: "as que faltam revisar, repetidas".
    public var narrowing: String? {
        var parts: [String] = []
        if onlyToReview { parts.append(tr("as que faltam revisar")) }
        if onlyOfMoment { parts.append(tr("as únicas do momento")) }
        if onlyHighlights { parts.append(tr("os destaques")) }
        if camera != nil { parts.append(tr("as de um fotógrafo")) }
        if let reason { parts.append(reason.pluralLabel.lowercased()) }
        if let edit { parts.append(edit.label.lowercased()) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// A revisão que mostra exatamente estas fotos (nil = só uma lista serve).
    public var scope: ReviewScope? {
        guard reason == nil, edit == nil, camera == nil, !onlyOfMoment, !onlyHighlights else { return nil }
        switch (show, onlyToReview) {
        case (.all, false): return .all
        case (.all, true): return .remaining
        case (.kept, false): return .kept
        case (.rejected, false): return .rejected
        default: return nil
        }
    }
}
