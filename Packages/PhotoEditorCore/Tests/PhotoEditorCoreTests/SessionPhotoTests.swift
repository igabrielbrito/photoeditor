import Foundation
import XCTest
@testable import PhotoEditorCore

/// As partes grandes de cada foto ficam guardadas à parte (`Boxed`): por fora,
/// a foto se comporta como antes.
final class SessionPhotoTests: XCTestCase {
    /// Uma foto com tudo preenchido.
    private func full() -> SessionPhoto {
        let id = "IMG_1.CR2"
        let plan = EditPlan(presetID: "p", settings: DevelopSettings(values: ["Exposure2012": "+0.10"]), source: .preset)
        var photo = SessionPhoto(
            id: id, analysis: Fixtures.photo(id, camera: "Canon EOS 6D"), decision: CullDecision(verdict: .reject, rejectReasons: [.blurry], score: 0.4), plan: plan,
            override: .keep, writtenSidecarHash: "h", error: "não leu", preferredVersion: .backstage, alternativeFile: "IMG_1-PB.CR2", alternativeSidecarHash: "a"
        )
        photo.written = WrittenSidecar(develop: ["Exposure2012": "+0.10"], rating: 1, label: nil, keywords: [], hash: "h")
        photo.alternativeWritten = WrittenSidecar(develop: [:], rating: -1, label: nil, keywords: [], hash: "a")
        photo.needsAnalysis = true
        photo.reviewedInBulk = true
        return photo
    }

    func testEveryPartGoesToDiskAndComesBack() throws {
        let photo = full()
        let data = try JSONEncoder().encode(photo)
        XCTAssertEqual(try JSONDecoder().decode(SessionPhoto.self, from: data), photo)
        // Uma parte nova que ninguém gravasse apareceria aqui.
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let parts = Set(Mirror(reflecting: photo).children.compactMap(\.label).map { label in
            guard label.hasPrefix("boxed") else { return label }
            let name = label.dropFirst(5)
            return name.prefix(1).lowercased() + name.dropFirst()
        })
        XCTAssertEqual(Set(saved.keys), parts)
    }

    func testChangingACopyLeavesTheOriginalAlone() {
        let photo = full()
        var copy = photo
        XCTAssertEqual(copy, photo)
        copy.analysis?.sharpness = 1
        XCTAssertNotEqual(copy, photo)
        XCTAssertNotEqual(photo.analysis?.sharpness, 1)
        copy.analysis = photo.analysis
        XCTAssertEqual(copy, photo, "iguais por dentro, mesmo guardadas em lugares diferentes")
        copy.plan = nil
        XCTAssertNotEqual(copy, photo)
        XCTAssertNotNil(photo.plan)
        copy.plan = photo.plan
        copy.written?.rating = 2
        XCTAssertNotEqual(copy, photo)
        XCTAssertEqual(photo.written?.rating, 1)
    }

    /// Cada decisão num evento de 3.000 fotos copia e compara a lista inteira.
    func testAPhotoIsLightToCopy() {
        XCTAssertLessThanOrEqual(MemoryLayout<SessionPhoto>.stride, 200)
    }
}
