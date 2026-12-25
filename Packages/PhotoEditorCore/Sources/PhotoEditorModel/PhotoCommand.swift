import Foundation
import PhotoEditorCore

/// O que as teclas fazem com as fotos. O teclado, a janela de atalhos, as
/// dicas e o README saem desta lista: não há outro lugar para a tecla ficar
/// errada.
public enum PhotoCommand: CaseIterable, Sendable {
    case keep, reject, accept, automatic
    case previous, next, open, deselect
    case closeUp, edited, undo, shortcuts, finish

    /// Onde as teclas valem.
    public enum Place: CaseIterable, Sendable {
        /// A janela de revisão, com uma foto grande.
        case review
        /// As miniaturas do evento.
        case grid
    }

    public enum Key: Hashable, Sendable {
        case left, right, up, down, returnKey, space, escape
        /// Sempre minúscula.
        case letter(Character)

        public var label: String {
            switch self {
            case .left: return "←"
            case .right: return "→"
            case .up: return "↑"
            case .down: return "↓"
            case .returnKey: return "Return"
            case .space: return "Espaço"
            case .escape: return "Esc"
            case let .letter(letter): return letter.uppercased()
            }
        }
    }

    public func keys(in place: Place) -> [Key] {
        switch (self, place) {
        case (.keep, .review): return [.right, .letter("p")]
        case (.reject, .review): return [.left, .letter("x")]
        case (.accept, .review): return [.returnKey, .space]
        case (.previous, .review): return [.up]
        case (.next, .review): return [.down]
        case (.closeUp, .review): return [.letter("f")]
        case (.edited, .review): return [.letter("e")]
        case (.undo, .review): return [.letter("z")]
        case (.shortcuts, .review): return [.letter("?")]
        case (.finish, .review): return [.escape]
        case (.keep, .grid): return [.letter("p")]
        case (.reject, .grid): return [.letter("x")]
        case (.open, .grid): return [.space]
        case (.deselect, .grid): return [.escape]
        case (.automatic, _): return [.letter("u")]
        default: return []
        }
    }

    public static func command(for key: Key, in place: Place) -> PhotoCommand? {
        allCases.first { $0.keys(in: place).contains(key) }
    }

    /// "Manter"
    public var label: String {
        switch self {
        case .keep: return "Manter"
        case .reject: return "Rejeitar"
        case .accept: return "Aceitar a decisão do app"
        case .automatic: return "Voltar à decisão do app"
        case .previous: return "Foto anterior, sem decidir"
        case .next: return "Próxima foto, sem decidir"
        case .open: return "Abrir a foto grande (ou só as escolhidas)"
        case .deselect: return "Ficar com uma foto só"
        case .closeUp: return "Ver o rosto de perto, enquanto segura"
        case .edited: return "Ver com a edição, enquanto segura"
        case .undo: return "Desfazer"
        case .shortcuts: return "Mostrar os atalhos"
        case .finish: return "Fechar a revisão"
        }
    }

    /// "mantém"
    public var verb: String {
        switch self {
        case .keep: return "mantém"
        case .reject: return "rejeita"
        case .accept: return "aceita a do app"
        case .automatic: return "volta à decisão do app"
        case .previous: return "volta uma foto"
        case .next: return "avança sem decidir"
        case .open: return "abre a foto grande"
        case .deselect: return "fica com uma foto só"
        case .closeUp: return "mostra o rosto de perto"
        case .edited: return "mostra a edição"
        case .undo: return "desfaz"
        case .shortcuts: return "mostra os atalhos"
        case .finish: return "fecha"
        }
    }

    /// Os comandos do lugar, na ordem da ajuda.
    public static func commands(in place: Place) -> [PhotoCommand] {
        allCases.filter { !$0.keys(in: place).isEmpty }
    }

    /// "→ ou P"
    public func keysText(in place: Place) -> String {
        keys(in: place).map(\.label).joined(separator: " ou ")
    }

    /// "→ mantém", com a tecla principal.
    public func hint(in place: Place) -> String {
        "\(keys(in: place).first?.label ?? "") \(verb)"
    }

    /// "P mantém, X rejeita e U volta à decisão do app."
    public static func sentence(_ commands: [PhotoCommand], in place: Place) -> String {
        let hints = commands.map { $0.hint(in: place) }
        guard let last = hints.last, hints.count > 1 else { return hints.first.map { $0 + "." } ?? "" }
        return hints.dropLast().joined(separator: ", ") + " e " + last + "."
    }
}
