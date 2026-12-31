import Foundation
import PhotoEditorCore
@testable import PhotoEditorModel
import XCTest

/// O app em inglês, com a tabela que vai dentro dele.
final class LanguageTests: XCTestCase {
    private static let resources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("App/Resources", isDirectory: true)

    override func tearDown() {
        AppLanguage.use(.portuguese)
        super.tearDown()
    }

    private func speakEnglish() throws {
        let table = try XCTUnwrap(AppLanguage.table(at: Self.resources.appendingPathComponent("en.lproj/Localizable.strings")))
        AppLanguage.use(.english, table: table)
    }

    func testWithoutChoosingItSpeaksPortuguese() {
        XCTAssertEqual(AppLanguage.current, .portuguese)
        XCTAssertEqual(tr("Rejeitada"), "Rejeitada")
        XCTAssertEqual(Format.photos(3016), "3.016 fotos")
    }

    func testTextsAndNumbersInEnglish() throws {
        try speakEnglish()
        XCTAssertEqual(Format.photos(1), "1 photo")
        XCTAssertEqual(Format.photos(3016), "3,016 photos")
        XCTAssertEqual(Format.list(["Marina", "Davi", "Lia"]), "Marina, Davi, and Lia")
        XCTAssertEqual(Format.list(["Marina", "Davi"]), "Marina and Davi")
        XCTAssertEqual(Format.shortDecimal(20.5), "20.5")
        XCTAssertEqual(Format.clock(-90), "1 min 30 s fast")
        XCTAssertEqual(Format.clock(0), tr("certo"))
    }

    /// Nenhuma tela fica pela metade: uma frase inteira, sem português no meio.
    func testNamesOfRulesAndCommandsHaveEnglish() throws {
        let portuguese = SelectionRule.allCases.map(\.label) + PhotoCommand.allCases.map(\.label)
        try speakEnglish()
        let english = SelectionRule.allCases.map(\.label) + PhotoCommand.allCases.map(\.label)
        for (before, after) in zip(portuguese, english) {
            XCTAssertFalse(after.isEmpty)
            XCTAssertNil(after.rangeOfCharacter(from: CharacterSet(charactersIn: "ãõçáéíóúâêô")), after)
            // Só o que é igual nos dois idiomas não muda.
            if before == after { XCTAssertTrue(["Lightroom"].contains(before), before) }
        }
    }

    /// "%2$@" troca a ordem dos valores; um "%" sozinho continua sendo um "%".
    func testValuesGoWhereTheTranslationSays() {
        AppLanguage.use(.english, table: ["%@ de %@": "%2$@: %1$@", "Faltam %@ fotos (%@%)": "%@ photos left (%@%)"])
        XCTAssertEqual(tr("\("a") de \("b")"), "b: a")
        XCTAssertEqual(tr("Faltam \(3) fotos (\(20)%)"), "3 photos left (20%)")
        // Sem tradução, o português aparece inteiro.
        XCTAssertEqual(tr("Sobraram \(2) fotos"), "Sobraram 2 fotos")
    }

    /// Quem já tem eventos em português continua com nomes em português, mesmo
    /// com o app em inglês: "Culto Sunday Evening" não é nome de nada.
    func testSuggestedNamesFollowTheEventsYouHave() throws {
        try speakEnglish()
        let sunday = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 19))!
        func event(_ name: String, daysAgo: Double) -> ImportSession {
            ImportSession(eventName: name, folderPath: "/" + name, profileID: UUID(), eventDate: sunday.addingTimeInterval(-daysAgo * 86_400), status: .ready)
        }
        let card = ImportRequest(source: URL(fileURLWithPath: "/Volumes/EOS/DCIM"), volume: URL(fileURLWithPath: "/Volumes/EOS"), isCard: true, title: "EOS")
        let contents = SourceContents(photos: 10, bytes: 100, newPhotos: 10, newBytes: 100, eventDate: sunday, imported: [])
        func suggestion(_ events: [ImportSession]) -> String {
            var draft = ImportDraft(request: card, profile: Profile(name: "Cultos", eventNamePrefix: "Culto"))
            draft.read(contents, events: events)
            return draft.eventName
        }
        XCTAssertEqual(suggestion([]), "Culto Sunday Evening")
        XCTAssertEqual(suggestion([event("Casamento da Ana", daysAgo: 1), event("Culto Quarta Noite", daysAgo: 4)]), "Culto Domingo Noite")
        XCTAssertEqual(suggestion([event("Service Wednesday Evening", daysAgo: 4), event("Culto Quarta Noite", daysAgo: 11)]), "Culto Sunday Evening")
        AppLanguage.use(.portuguese)
        XCTAssertEqual(suggestion([]), "Culto Domingo Noite")
    }

    func testChoiceOfLanguage() {
        XCTAssertEqual(LanguageChoice(own: nil), .system)
        XCTAssertEqual(LanguageChoice(own: []), .system)
        XCTAssertEqual(LanguageChoice(own: ["pt-BR"]), .portuguese)
        XCTAssertEqual(LanguageChoice(own: ["en-GB", "pt-BR"]), .english)
        // Um idioma que o app não fala (posto nos Ajustes do Sistema) vale como o do Mac.
        XCTAssertEqual(LanguageChoice(own: ["fr"]), .system)

        XCTAssertEqual(LanguageChoice.system.language(mac: ["en-US", "pt-BR"]), .english)
        XCTAssertEqual(LanguageChoice.system.language(mac: ["fr-FR", "pt-BR", "en-US"]), .portuguese)
        XCTAssertEqual(LanguageChoice.system.language(mac: ["fr-FR"]), .portuguese)
        XCTAssertEqual(LanguageChoice.portuguese.language(mac: ["en-US"]), .portuguese)
        XCTAssertEqual(LanguageChoice.system.label(mac: ["en-US"]), "Igual ao Mac (English)")
        XCTAssertEqual(LanguageChoice.english.label(mac: []), "English")
    }

    func testChoiceIsSavedWhereMacOSKeepsIt() throws {
        let suite = "teste-idioma-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(LanguageChoice.saved(for: suite, in: defaults), .system)
        LanguageChoice.portuguese.save(in: defaults)
        XCTAssertEqual(defaults.stringArray(forKey: "AppleLanguages"), ["pt-BR"])
        XCTAssertEqual(LanguageChoice.saved(for: suite, in: defaults), .portuguese)
        LanguageChoice.system.save(in: defaults)
        XCTAssertEqual(LanguageChoice.saved(for: suite, in: defaults), .system)
    }

    /// Os pedidos de permissão do macOS: cada um do Info.plist tem inglês.
    func testPermissionRequestsHaveEnglish() throws {
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: Self.resources.deletingLastPathComponent().appendingPathComponent("Info.plist")), format: nil) as? [String: Any])
        let english = try XCTUnwrap(AppLanguage.table(at: Self.resources.appendingPathComponent("en.lproj/InfoPlist.strings")))
        let asked = info.keys.filter { $0.hasSuffix("UsageDescription") || $0 == "NSHumanReadableCopyright" }
        XCTAssertEqual(Set(english.keys), Set(asked))
        XCTAssertEqual(info["CFBundleLocalizations"] as? [String], AppLanguage.allCases.map(\.rawValue))
    }
}
