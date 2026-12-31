import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// A tela de importação: o que vem sugerido e o que ela manda fazer.
final class ImportDraftTests: XCTestCase {
    private let card = ImportRequest(source: URL(fileURLWithPath: "/Volumes/EOS_DIGITAL/DCIM"), volume: URL(fileURLWithPath: "/Volumes/EOS_DIGITAL"), isCard: true, title: "EOS_DIGITAL")

    private func date(_ day: Int, _ hour: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func contents(_ photos: Int = 842, new: Int = 806, imported: [SourceContents.Imported] = []) -> SourceContents {
        SourceContents(photos: photos, bytes: Int64(photos) * 25_000_000, newPhotos: new, newBytes: Int64(new) * 25_000_000, eventDate: date(20, 19), imported: imported)
    }

    func testEverythingComesSuggested() {
        var draft = ImportDraft(request: card, profile: Profile(name: "Cultos", eventNamePrefix: "Culto"))
        XCTAssertEqual(draft.title, "Lendo EOS_DIGITAL…")
        XCTAssertFalse(draft.canStart(freeSpace: nil))
        draft.read(contents(imported: [.init(eventName: "Culto Quarta Noite", folderPath: "/a", photos: 36, importedAt: date(16, 22))]), events: [], now: date(20, 22))
        XCTAssertEqual(draft.eventName, "Culto Domingo Noite")
        XCTAssertEqual(draft.title, "Importar 806 fotos")
        XCTAssertEqual(draft.detail(freeSpace: 112_000_000_000), "EOS_DIGITAL · 20,2 GB · cabe neste Mac (112 GB livres)")
        XCTAssertTrue(draft.canStart(freeSpace: 112_000_000_000))
        XCTAssertNil(draft.target)
        XCTAssertEqual(draft.optionsSummary, "Como no perfil")

        // Trazer de novo as que já foram importadas.
        draft.skipsImported = false
        XCTAssertEqual(draft.title, "Importar 842 fotos")
        // Num cartão, copiar não é uma escolha.
        draft.copies = false
        XCTAssertTrue(draft.copies)
    }

    func testTheSuggestedNameFollowsUntilYouWriteYours() {
        var draft = ImportDraft(request: card, profile: Profile(name: "Cultos", eventNamePrefix: "Culto"))
        draft.read(contents(), events: [])
        draft.setDate(date(19, 9))
        XCTAssertEqual(draft.eventName, "Culto Sábado Manhã")
        draft.use(Profile(name: "Shows", eventNamePrefix: "Show"))
        XCTAssertEqual(draft.eventName, "Show Sábado Manhã")
        draft.eventName = "Casamento da Ana"
        draft.setDate(date(12, 16))
        draft.use(Profile(name: "Cultos", eventNamePrefix: "Culto"))
        XCTAssertEqual(draft.eventName, "Casamento da Ana")
        // Apagou o nome: volta a sugestão.
        draft.eventName = "  "
        XCTAssertEqual(draft.name, "Culto Sábado Tarde")
    }

    func testTheSecondHalfGoesToTheSameEvent() {
        let event = ImportSession(eventName: "Culto Domingo Noite", folderPath: "/Fotos/2026-12-20 Culto", profileID: UUID(), eventDate: date(20, 19), status: .ready)
        let old = ImportSession(eventName: "Outro", folderPath: "/Fotos/outro", profileID: UUID(), eventDate: date(20, 10), status: .ready)
        let before = [SourceContents.Imported(eventName: "Culto Domingo Noite", folderPath: event.folderPath, photos: 300, importedAt: date(20, 20))]
        var draft = ImportDraft(request: card, profile: Profile(name: "Cultos"))
        draft.skipsImported = false
        draft.read(contents(500, new: 200, imported: before), events: [old, event], now: date(20, 21))
        XCTAssertEqual(draft.target?.id, event.id)
        XCTAssertEqual(draft.photos, 200, "num evento que já existe, só entram as novas")
        XCTAssertEqual(draft.order(folder: event.folderURL, exportRoot: nil).appendTo, event.id)
        XCTAssertTrue(draft.order(folder: event.folderURL, exportRoot: nil).skipsImported)
        draft.add(to: nil)
        XCTAssertEqual(draft.photos, 500)

        // No dia seguinte já é outro evento.
        draft = ImportDraft(request: card, profile: Profile(name: "Cultos"))
        draft.read(contents(500, new: 200, imported: before), events: [old, event], now: date(21, 10))
        XCTAssertNil(draft.target)
        // E, sem fotos novas, não há o que juntar.
        draft.read(contents(500, new: 0, imported: before), events: [event], now: date(20, 21))
        XCTAssertNil(draft.target)
        XCTAssertEqual(draft.title, "Nenhuma foto nova")
        XCTAssertEqual(draft.detail(freeSpace: nil), "As 500 fotos de EOS_DIGITAL já foram importadas em Culto Domingo Noite.")
        XCTAssertFalse(draft.canStart(freeSpace: nil))
    }

    func testSaysWhenItDoesNotFit() {
        var draft = ImportDraft(request: card, profile: Profile(name: "Cultos"))
        draft.read(contents(100, new: 100), events: [])
        XCTAssertEqual(draft.detail(freeSpace: 5_000_000_000), "EOS_DIGITAL · 2,5 GB · cabe, mas sobram só 2,5 GB")
        XCTAssertTrue(draft.canStart(freeSpace: 5_000_000_000))
        XCTAssertEqual(draft.detail(freeSpace: 1_500_000_000), "EOS_DIGITAL · 2,5 GB · não cabe: libere mais 2 GB")
        XCTAssertFalse(draft.canStart(freeSpace: 1_500_000_000))
    }

    func testAFolderCanStayWhereItIs() {
        let folder = ImportRequest(source: URL(fileURLWithPath: "/Fotos/Batizado"), isCard: false, title: "Batizado")
        var draft = ImportDraft(request: folder, profile: Profile(name: "Cultos"))
        draft.ejects = true
        draft.read(contents(40, new: 0), events: [])
        XCTAssertFalse(draft.copies)
        XCTAssertEqual(draft.eventName, "Batizado")
        XCTAssertEqual(draft.photos, 40, "sem copiar, nada fica de fora")
        XCTAssertEqual(draft.detail(freeSpace: 1), "Batizado · as fotos ficam onde estão")
        XCTAssertTrue(draft.canStart(freeSpace: 1))
        let order = draft.order(folder: folder.source, exportRoot: nil)
        XCTAssertFalse(order.copies)
        XCTAssertFalse(order.ejects)
        draft.copies = true
        XCTAssertEqual(draft.photos, 0)

        draft.read(SourceContents(photos: 0, bytes: 0, newPhotos: 0, newBytes: 0), events: [])
        XCTAssertEqual(draft.title, "Nenhuma foto RAW")
    }

    func testTheOptionsSayWhatIsDifferent() {
        var profile = Profile(name: "Cultos")
        profile.culling.focusLevel = .normal
        profile.culling.eyesClosed = .flag
        var draft = ImportDraft(request: card, profile: profile, quickAnalysis: true)
        XCTAssertEqual(draft.optionsSummary, "Análise rápida")
        draft.options.quickAnalysis = false
        draft.options.intensity = .natural
        XCTAssertEqual(draft.optionsSummary, "Intensidade natural")
        draft.options.allowMonochrome = false
        XCTAssertEqual(draft.optionsSummary, "Intensidade natural · sem P&B")
        draft.options.culling.focusLevel = .off
        draft.options.culling.eyesClosed = .ignore
        XCTAssertEqual(draft.optionsSummary, "Intensidade natural · sem P&B e mais 2")
        // Sem pré-edição, a intensidade não importa.
        draft.options.editingEnabled = false
        XCTAssertEqual(draft.optionsSummary, "Sem pré-edição · foco desligado e mais 1")
        // Outro perfil: as opções dele.
        draft.use(Profile(name: "Shows"))
        XCTAssertEqual(draft.optionsSummary, "Como no perfil")
        draft.options.culling.enabled = false
        XCTAssertEqual(draft.optionsSummary, "Sem seleção")
        draft.resetOptions()
        XCTAssertEqual(draft.optionsSummary, "Como no perfil")
    }

    @MainActor
    func testStartsWithWhatIsOnTheScreen() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(20)
        let model = await stage.open()
        model.refreshCards(announce: false)
        try await stage.wait { model.cards.first?.contents != nil }
        model.requestImport(card: model.cards[0])
        let request = try XCTUnwrap(model.importRequest)
        var draft = try XCTUnwrap(model.draft(for: request))
        draft.read(await model.contents(of: request, profile: draft.profile), events: model.appendableSessions)
        draft.eventName = "Culto"
        draft.ejects = true
        draft.options.intensity = .natural
        guard case let .free(folder) = model.destination(eventName: draft.name, date: draft.eventDate) else { return XCTFail("a pasta está livre") }
        let id = try XCTUnwrap(model.startImport(draft, folder: folder))
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.eventName, "Culto")
        XCTAssertEqual(model.session(id)?.intensity, .natural)
        XCTAssertEqual(model.session(id)?.photos.count, 20)
        XCTAssertTrue(model.preferences.ejectAfterImport)
        // O próximo evento começa como o perfil manda.
        XCTAssertEqual(model.draft(for: request)?.optionsSummary, "Como no perfil")
        // O mesmo nome e a mesma data: é o mesmo evento, e as fotos novas entram nele.
        guard case let .event(same, _) = model.destination(eventName: "culto", date: draft.eventDate) else { return XCTFail("já existe um evento") }
        XCTAssertEqual(same, id)
        try stage.shoot(5, from: 21)
        draft.read(await model.contents(of: request, profile: draft.profile), events: [])
        XCTAssertEqual(draft.photos, 5)
        XCTAssertEqual(model.startImport(draft, folder: folder, joining: same), id)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.photos.count, 25)
        XCTAssertEqual(model.sessions.count, 1)
    }
}
