import Foundation
import PhotoEditorCore

/// O idioma escolhido nos Ajustes. Fica onde o próprio macOS guarda o idioma de
/// cada app (Ajustes do Sistema › Geral › Idioma e Região › Aplicativos): os
/// dois lugares mostram sempre a mesma escolha.
public enum LanguageChoice: Hashable, CaseIterable, Identifiable, Sendable {
    /// O do Mac; se o app não fala o idioma dele, o próximo da lista do Mac.
    case system
    case portuguese
    case english

    public var id: Self { self }

    static let key = "AppleLanguages"

    /// - Parameter own: a escolha guardada só para este app, se houver.
    public init(own: [String]?) {
        switch own?.first.flatMap(AppLanguage.init(code:)) {
        case .portuguese?: self = .portuguese
        case .english?: self = .english
        case nil: self = .system
        }
    }

    /// O idioma em que o app abre com esta escolha.
    /// - Parameter mac: os idiomas do Mac, do preferido para o último.
    public func language(mac: [String]) -> AppLanguage {
        switch self {
        case .portuguese: .portuguese
        case .english: .english
        case .system: mac.lazy.compactMap(AppLanguage.init(code:)).first ?? .portuguese
        }
    }

    /// Cada idioma com o nome que ele mesmo se dá, para quem abriu o app no errado.
    public func label(mac: [String]) -> String {
        switch self {
        case .system: tr("Igual ao Mac (\(language(mac: mac).name))")
        case .portuguese, .english: language(mac: mac).name
        }
    }

    // MARK: - No Mac

    public static func saved(for app: String, in defaults: UserDefaults = .standard) -> LanguageChoice {
        // O idioma pedido ao abrir (`-AppleLanguages`, nos testes) vale mais que o guardado.
        let asked = defaults.volatileDomain(forName: UserDefaults.argumentDomain)[key]
        return LanguageChoice(own: (asked ?? defaults.persistentDomain(forName: app)?[key]) as? [String])
    }

    public func save(in defaults: UserDefaults = .standard) {
        switch self {
        case .system: defaults.removeObject(forKey: Self.key)
        case .portuguese, .english: defaults.set([language(mac: []).rawValue], forKey: Self.key)
        }
    }
}

public extension AppLanguage {
    var name: String {
        switch self {
        case .portuguese: "Português"
        case .english: "English"
        }
    }
}
