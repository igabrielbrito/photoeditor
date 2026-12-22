import XCTest
@testable import PhotoEditorCore

final class EditPreviewTests: XCTestCase {
    typealias RGB = EditPreview.RGB

    private func photo(kelvin: Double? = 5000, tint: Double? = 5, orientation: Int = 1) -> PhotoAnalysis {
        var photo = PhotoAnalysis(id: "IMG_0001.CR2", asShotTemperature: kelvin, asShotTint: tint, sharpness: 1, exposure: ExposureStats(meanLuma: 0.4, highlightClip: 0, shadowClip: 0))
        photo.orientation = orientation
        return photo
    }

    private func gray(_ value: Double) -> RGB { RGB(value, value, value) }

    private func assertEqual(_ a: RGB, _ b: RGB, _ accuracy: Double = 0.003, _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(a.red, b.red, accuracy: accuracy, message, line: line)
        XCTAssertEqual(a.green, b.green, accuracy: accuracy, message, line: line)
        XCTAssertEqual(a.blue, b.blue, accuracy: accuracy, message, line: line)
    }

    /// Uma foto sem edição (com todos os ajustes que o Lightroom escreve) sai igual.
    func testNeutralEditChangesNothing() {
        var values = DevelopCatalog.neutralNumbers.mapValues { "\($0)" }
        values["WhiteBalance"] = "As Shot"
        values["Temperature"] = "7000"
        values["HasCrop"] = "False"
        let preview = EditPreview(DevelopSettings(values: values), photo: photo())
        XCTAssertTrue(preview.isNeutral)
        XCTAssertNil(preview.crop)
        for color in [RGB(0, 0, 0), RGB(1, 1, 1), RGB(0.8, 0.5, 0.4), RGB(0.1, 0.3, 0.9), RGB(0.02, 0.01, 0.03)] {
            assertEqual(preview.color(color), color)
        }
    }

    func testExposureFollowsTheLight() {
        let brighter = EditPreview(DevelopSettings(values: ["Exposure2012": "+1.00"]))
        let dark = brighter.color(gray(0.25))
        XCTAssertEqual(EditPreview.linear(dark.red), EditPreview.linear(0.25) * 2, accuracy: 0.002)
        assertEqual(brighter.color(gray(1)), gray(1))
        XCTAssertLessThan(brighter.color(gray(0.9)).red, 1, "os claros não estouram de uma vez")
        let darker = EditPreview(DevelopSettings(values: ["Exposure2012": "-1.00"]))
        XCTAssertEqual(EditPreview.linear(darker.color(gray(0.6)).red), EditPreview.linear(0.6) / 2, accuracy: 0.002)
        // Quase nada de exposição, quase nada de mudança (sem degrau).
        let slight = EditPreview(DevelopSettings(values: ["Exposure2012": "+0.01"]))
        for step in 0...20 { XCTAssertEqual(slight.color(gray(Double(step) / 20)).red, Double(step) / 20, accuracy: 0.006) }
    }

    /// Mais claro sempre continua mais claro, com qualquer combinação.
    func testTonesNeverInvert() {
        let extremes = ["-100", "0", "+100"]
        for contrast in extremes {
            for highlights in extremes {
                for shadows in extremes {
                    for whites in extremes {
                        let preview = EditPreview(DevelopSettings(values: [
                            "Exposure2012": "+2.50", "Contrast2012": contrast, "Highlights2012": highlights, "Shadows2012": shadows,
                            "Whites2012": whites, "Blacks2012": whites, "ParametricLights": shadows, "ParametricDarks": highlights
                        ]))
                        var last = -1.0
                        for step in 0...64 {
                            let value = preview.color(gray(Double(step) / 64)).red
                            XCTAssertGreaterThanOrEqual(value, last - 1e-9)
                            XCTAssertTrue((0...1).contains(value))
                            last = value
                        }
                    }
                }
            }
        }
    }

    func testEachToneSliderHasItsPlace() {
        let highlights = EditPreview(DevelopSettings(values: ["Highlights2012": "-100"]))
        XCTAssertLessThan(highlights.color(gray(0.7)).red, 0.62)
        assertEqual(highlights.color(gray(0.2)), gray(0.2))
        assertEqual(highlights.color(gray(1)), gray(1))
        let shadows = EditPreview(DevelopSettings(values: ["Shadows2012": "+100"]))
        XCTAssertGreaterThan(shadows.color(gray(0.3)).red, 0.38)
        assertEqual(shadows.color(gray(0.8)), gray(0.8))
        assertEqual(shadows.color(gray(0)), gray(0))
        let contrast = EditPreview(DevelopSettings(values: ["Contrast2012": "+60"]))
        XCTAssertGreaterThan(contrast.color(gray(0.75)).red, 0.75)
        XCTAssertLessThan(contrast.color(gray(0.25)).red, 0.25)
        XCTAssertGreaterThan(EditPreview(DevelopSettings(values: ["Blacks2012": "+50"])).color(gray(0)).red, 0.02)
    }

    func testPointCurves() {
        func curve(_ name: String, _ points: [String]) -> XMPNode {
            XMPNode("crs:" + name, children: [XMPNode("rdf:Seq", children: points.map { XMPNode("rdf:li", text: $0) })])
        }
        let straight = EditPreview(DevelopSettings(elements: [curve("ToneCurvePV2012", ["0, 0", "255, 255"])]))
        XCTAssertTrue(straight.isNeutral)
        let faded = EditPreview(DevelopSettings(elements: [curve("ToneCurvePV2012", ["0, 20", "128, 140", "255, 240"])]))
        assertEqual(faded.color(gray(0)), gray(20.0 / 255))
        assertEqual(faded.color(gray(128.0 / 255)), gray(140.0 / 255))
        assertEqual(faded.color(gray(1)), gray(240.0 / 255))
        let red = EditPreview(DevelopSettings(elements: [curve("ToneCurvePV2012Red", ["0, 0", "128, 160", "255, 255"])]))
        let result = red.color(gray(0.5))
        XCTAssertGreaterThan(result.red, 0.6)
        XCTAssertEqual(result.green, 0.5, accuracy: 0.003)
    }

    /// Temperatura maior que a medida: a foto esquenta. Tint positivo: magenta.
    func testWhiteBalanceIsRelativeToTheCamera() {
        let custom = ["WhiteBalance": "Custom", "Tint": "+5"]
        func preview(_ values: [String: String], _ photo: PhotoAnalysis) -> RGB {
            EditPreview(DevelopSettings(values: custom.merging(values) { $1 }), photo: photo).color(gray(0.5))
        }
        assertEqual(preview(["Temperature": "5000"], photo()), gray(0.5))
        let warm = preview(["Temperature": "6200"], photo())
        XCTAssertGreaterThan(warm.red, 0.51)
        XCTAssertLessThan(warm.blue, 0.47)
        XCTAssertEqual(warm.luma, 0.5, accuracy: 0.02, "muda a cor, não o brilho")
        let cold = preview(["Temperature": "4000"], photo())
        XCTAssertLessThan(cold.red, 0.49)
        XCTAssertGreaterThan(cold.blue, 0.54)
        let magenta = preview(["Temperature": "5000", "Tint": "+35"], photo())
        XCTAssertLessThan(magenta.green, 0.49)
        XCTAssertGreaterThan(magenta.red, magenta.green)
        XCTAssertGreaterThan(magenta.blue, magenta.green)
        // Sem saber o que a câmera mediu, não inventa.
        assertEqual(preview(["Temperature": "6200"], photo(kelvin: nil)), gray(0.5))
        for kelvin in stride(from: 2000.0, through: 50000, by: 1000) {
            let color = preview(["Temperature": "\(Int(kelvin))"], photo(kelvin: 2300, tint: -40))
            XCTAssertTrue([color.red, color.green, color.blue].allSatisfy { $0.isFinite && (0...1).contains($0) })
        }
    }

    func testMonochrome() {
        for values in [["ConvertToGrayscale": "True", "GrayMixerRed": "+40"], ["Saturation": "-100"]] {
            let preview = EditPreview(DevelopSettings(values: values))
            XCTAssertTrue(preview.isMonochrome)
            XCTAssertFalse(preview.isNeutral)
            for color in [RGB(0.9, 0.2, 0.1), RGB(0.1, 0.8, 0.3), RGB(0.2, 0.3, 0.95), gray(0.4)] {
                let result = preview.color(color)
                XCTAssertEqual(result.red, result.green, accuracy: 1e-9)
                XCTAssertEqual(result.green, result.blue, accuracy: 1e-9)
            }
            assertEqual(preview.color(gray(0.4)), gray(0.4))
        }
        let mixed = EditPreview(DevelopSettings(values: ["ConvertToGrayscale": "True", "GrayMixerRed": "+40"]))
        let plain = EditPreview(DevelopSettings(values: ["ConvertToGrayscale": "True"]))
        XCTAssertGreaterThan(mixed.color(RGB(0.9, 0.2, 0.2)).red, plain.color(RGB(0.9, 0.2, 0.2)).red + 0.03)
    }

    func testColors() {
        let noBlue = EditPreview(DevelopSettings(values: ["SaturationAdjustmentBlue": "-100"]))
        let blue = noBlue.color(RGB(0.2, 0.2, 0.9))
        XCTAssertLessThan(blue.blue - blue.red, 0.02)
        assertEqual(noBlue.color(RGB(0.9, 0.2, 0.2)), RGB(0.9, 0.2, 0.2))
        assertEqual(noBlue.color(gray(0.5)), gray(0.5))

        let vivid = EditPreview(DevelopSettings(values: ["Vibrance": "+60"]))
        func spread(_ color: RGB) -> Double { max(color.red, color.green, color.blue) - min(color.red, color.green, color.blue) }
        let weak = RGB(0.55, 0.5, 0.45), strong = RGB(0.95, 0.1, 0.05)
        let weakGain = spread(vivid.color(weak)) / spread(weak), strongGain = spread(vivid.color(strong)) / spread(strong)
        XCTAssertGreaterThan(weakGain, 1.3)
        XCTAssertLessThan(strongGain, 1.1, "a vibração poupa as cores que já são fortes")

        let toned = EditPreview(DevelopSettings(values: ["SplitToningShadowHue": "220", "SplitToningShadowSaturation": "40"]))
        let shadow = toned.color(gray(0.25)), light = toned.color(gray(0.95))
        XCTAssertGreaterThan(shadow.blue, shadow.red + 0.03)
        XCTAssertEqual(light.blue, light.red, accuracy: 0.004)
        assertEqual(toned.color(gray(0)), gray(0))
    }

    func testHSVGoesAndComesBack() {
        for red in stride(from: 0.0, through: 1, by: 0.25) {
            for green in stride(from: 0.0, through: 1, by: 0.25) {
                for blue in stride(from: 0.0, through: 1, by: 0.25) {
                    let color = RGB(red, green, blue), hsv = EditPreview.hsv(color)
                    assertEqual(EditPreview.rgb(hue: hsv.hue, saturation: hsv.saturation, value: hsv.value), color, 1e-9)
                }
            }
        }
    }

    /// O XMP guarda o recorte na posição do sensor; a prévia já aparece em pé.
    func testCropFollowsTheOrientation() throws {
        var settings = DevelopSettings()
        Framing.apply(Framing.CropBox(rect: NormalizedRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6)), orientation: 6, to: &settings)
        let crop = try XCTUnwrap(EditPreview(settings, photo: photo(orientation: 6)).crop)
        XCTAssertEqual(crop.x, 0.1, accuracy: 1e-5)
        XCTAssertEqual(crop.y, 0.2, accuracy: 1e-5)
        XCTAssertEqual(crop.width, 0.5, accuracy: 1e-5)
        XCTAssertEqual(crop.height, 0.6, accuracy: 1e-5)
    }

    func testCubeOrder() {
        let cube = EditPreview(DevelopSettings()).cube(size: 3)
        XCTAssertEqual(cube.count, 27 * 4)
        XCTAssertEqual(cube[4], 0.5, accuracy: 0.003, "o vermelho varia primeiro")
        XCTAssertEqual(cube[5], 0, accuracy: 0.003)
        XCTAssertEqual(cube[3 * 4 + 1], 0.5, accuracy: 0.003, "depois o verde")
        XCTAssertEqual(cube[9 * 4 + 2], 0.5, accuracy: 0.003, "e por último o azul")
        XCTAssertEqual(Array(cube.suffix(4)), [1, 1, 1, 1])
    }
}
