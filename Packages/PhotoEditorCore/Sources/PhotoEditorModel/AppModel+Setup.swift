import Foundation
import PhotoEditorCore

/// Os três passos da primeira vez, no Início. Nenhum é obrigatório: sem
/// presets nem exemplos, o app só escolhe as fotos e acerta a luz.
public struct Setup: Equatable, Sendable {
    public enum Step: CaseIterable, Identifiable, Sendable {
        case presets, examples, folder

        public var id: Self { self }
    }

    public var profileID: UUID
    public var presets: Int
    public var examples: Int
    /// Fotos já lidas, enquanto o app aprende com uma pasta.
    public var learning: LearningState?

    public func isDone(_ step: Step) -> Bool {
        switch step {
        case .presets: return presets > 0
        case .examples: return examples > 0
        // A pasta já vem escolhida; mudar é opcional.
        case .folder: return true
        }
    }

    public func title(_ step: Step) -> String {
        switch step {
        case .presets: return tr("Seus presets")
        case .examples: return tr("Fotos que você já editou")
        case .folder: return tr("Onde guardar os eventos")
        }
    }

    /// - Parameter folder: a pasta dos eventos, como o Finder mostra.
    public func detail(_ step: Step, folder: String) -> String {
        switch step {
        case .presets:
            return presets == 0
                ? tr("Os que você usa no Lightroom. O app escolhe um para cada foto.")
                : Format.presets(presets)
        case .examples:
            if let learning {
                return learning.total == 0 ? tr("Procurando fotos…") : tr("\(Format.number(learning.completed)) de \(Format.photos(learning.total))")
            }
            return examples == 0
                ? tr("Uma pasta de fotos editadas no Lightroom. O app aprende o seu jeito com elas.")
                : tr("\(Format.photos(examples)) de exemplo")
        case .folder:
            return folder
        }
    }

    /// O texto do botão do passo.
    public func action(_ step: Step) -> String {
        switch step {
        case .presets: return presets == 0 ? tr("Escolher Presets…") : tr("Adicionar Mais…")
        case .examples: return examples == 0 ? tr("Escolher Pasta…") : tr("Adicionar Mais…")
        case .folder: return tr("Mudar…")
        }
    }
}

public extension AppModel {
    /// nil = não é a primeira vez (já há eventos, ou os passos foram concluídos).
    var setup: Setup? {
        guard isReady, !dataIsNewer, shown.isEmpty, !preferences.finishedSetup, let profile = profiles.first else { return nil }
        return Setup(
            profileID: profile.id,
            presets: presets[profile.id]?.count ?? 0,
            examples: exampleCounts[profile.id] ?? 0,
            learning: learning
        )
    }

    func finishSetup() {
        preferences.finishedSetup = true
    }
}
