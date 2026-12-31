import PhotoEditorCore
import XCTest
@testable import PhotoEditorModel

/// A ajuda e o teclado não podem discordar: quem segue uma dica errada decide
/// foto sem querer.
final class PhotoCommandTests: XCTestCase {
    func testEachKeyDoesOneThing() {
        for place in PhotoCommand.Place.allCases {
            var seen: [PhotoCommand.Key: PhotoCommand] = [:]
            for command in PhotoCommand.allCases {
                for key in command.keys(in: place) {
                    XCTAssertNil(seen[key], "\(key.label) faz duas coisas em \(place)")
                    seen[key] = command
                    XCTAssertEqual(PhotoCommand.command(for: key, in: place), command)
                }
            }
        }
    }

    func testEveryCommandHasAKeySomewhere() {
        for command in PhotoCommand.allCases {
            XCTAssertTrue(PhotoCommand.Place.allCases.contains { !command.keys(in: $0).isEmpty }, command.label)
        }
    }

    func testTheSameLetterNeverMeansOppositeThings() {
        for case let .letter(letter) in PhotoCommand.allCases.flatMap({ $0.keys(in: .review) }) {
            guard let grid = PhotoCommand.command(for: .letter(letter), in: .grid) else { continue }
            XCTAssertEqual(grid, PhotoCommand.command(for: .letter(letter), in: .review))
        }
    }

    func testHints() {
        XCTAssertEqual(PhotoCommand.sentence([.keep, .reject, .automatic], in: .grid), "P mantém, X rejeita e U volta à decisão do app.")
        XCTAssertEqual(PhotoCommand.keep.keysText(in: .review), "→ ou P")
    }

    /// As tabelas de teclas do README são as do app.
    func testReadmeTeachesTheRealKeys() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let readme = try String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8)
        for place in PhotoCommand.Place.allCases {
            let rows = PhotoCommand.commands(in: place).map { "| \($0.keysText(in: place)) | \($0.label) |" }
            XCTAssertTrue(readme.contains(rows.joined(separator: "\n")), "O README precisa desta tabela:\n\(rows.joined(separator: "\n"))")
        }
    }
}
