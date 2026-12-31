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
            case .returnKey: return tr("Return")
            case .space: return tr("Espaço")
            case .escape: return tr("Esc")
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
        case .keep: return tr("Manter")
        case .reject: return tr("Rejeitar")
        case .accept: return tr("Aceitar a decisão do app")
        case .automatic: return tr("Voltar à decisão do app")
        case .previous: return tr("Foto anterior, sem decidir")
        case .next: return tr("Próxima foto, sem decidir")
        case .open: return tr("Abrir a foto grande (ou só as escolhidas)")
        case .deselect: return tr("Ficar com uma foto só")
        case .closeUp: return tr("Ver o rosto de perto, enquanto segura")
        case .edited: return tr("Ver com a edição, enquanto segura")
        case .undo: return tr("Desfazer")
        case .shortcuts: return tr("Mostrar os atalhos")
        case .finish: return tr("Fechar a revisão")
        }
    }

    /// "mantém"
    public var verb: String {
        switch self {
        case .keep: return tr("mantém")
        case .reject: return tr("rejeita")
        case .accept: return tr("aceita a do app")
        case .automatic: return tr("volta à decisão do app")
        case .previous: return tr("volta uma foto")
        case .next: return tr("avança sem decidir")
        case .open: return tr("abre a foto grande")
        case .deselect: return tr("fica com uma foto só")
        case .closeUp: return tr("mostra o rosto de perto")
        case .edited: return tr("mostra a edição")
        case .undo: return tr("desfaz")
        case .shortcuts: return tr("mostra os atalhos")
        case .finish: return tr("fecha")
        }
    }

    /// Os comandos do lugar, na ordem da ajuda.
    public static func commands(in place: Place) -> [PhotoCommand] {
        allCases.filter { !$0.keys(in: place).isEmpty }
    }

    /// "→ ou P"
    public func keysText(in place: Place) -> String {
        Format.list(keys(in: place).map(\.label), or: true)
    }

    /// "→ mantém", com a tecla principal.
    public func hint(in place: Place) -> String {
        "\(keys(in: place).first?.label ?? "") \(verb)"
    }

    /// "P mantém, X rejeita e U volta à decisão do app."
    public static func sentence(_ commands: [PhotoCommand], in place: Place) -> String {
        commands.isEmpty ? "" : Format.list(commands.map { $0.hint(in: place) }) + "."
    }
}
