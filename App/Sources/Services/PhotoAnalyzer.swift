import CoreImage
import CoreVideo
import Foundation
import ImageIO
import PhotoEditorCore
import UniformTypeIdentifiers
import Vision

enum AnalyzerError: LocalizedError {
    case unreadable

    var errorDescription: String? { tr("arquivo com defeito, ou de um tipo que o macOS não lê") }
}

/// Analisa uma foto inteiramente no Mac, sem internet: metadados, prévia,
/// nitidez, exposição, rostos (olhos, sorriso, boca, pose da cabeça),
/// pessoas e silhueta, mãos levantadas, o que chama atenção, o que aparece
/// na cena, cores, "impressão digital" da cena e nota estética.
///
/// Usa a prévia JPEG que a câmera embute no RAW, então não precisa revelar o
/// arquivo inteiro.
struct PhotoAnalyzer: PhotoAnalyzing {
    /// Onde gravar as miniaturas da grade (nil = não grava).
    var thumbnailsFolder: URL?
    /// Mede o foco nos olhos e no rosto numa imagem maior. Com o foco
    /// desligado (ou "na foto inteira") a análise pula essa etapa e fica
    /// bem mais rápida; a nitidez geral continua sendo medida.
    var measureFocus = true
    /// Análise rápida: pula a pose do corpo, o contorno das pessoas e a nota
    /// estética (o resto da análise é igual).
    var quick = false
    /// Mede a luz e a cor no RAW, para a edição. Quem escolhe primeiro deixa
    /// para medir depois, só nas escolhidas (ver `measureLight`).
    var measuresLight = true

    static let analysisSize = 1536
    static let graySize = 1024
    static let colorSize = 384
    static let thumbnailSize = 480
    /// Imagem de detalhe para medir o foco nos olhos e no rosto (perto do
    /// tamanho em que a foto é vista). Só é decodificada quando há rostos.
    static let detailSize = 3072
    /// Resolução máxima (prévia completa embutida no RAW), para as rajadas.
    static let fullSize = 8192

    func analyze(_ url: URL, id: String) throws -> PhotoAnalysis {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw AnalyzerError.unreadable
        }
        let metadata = Metadata(source: source)
        let longest = max(metadata.width ?? 0, metadata.height ?? 0)
        guard let preview = Self.preview(from: source, maxSize: Self.decodeSize(Self.analysisSize, longest: longest)) else {
            throw AnalyzerError.unreadable
        }

        if let thumbnailsFolder {
            let target = thumbnailsFolder.file(id + ".jpg")
            if let small = Self.scaled(preview, maxSize: Self.thumbnailSize) {
                Self.writeJPEG(small, to: target)
            }
        }

        let gray = Self.grayImage(from: preview, maxSize: Self.graySize)
        let sharpness = gray?.regionalSharpness() ?? 0
        // A luz é medida no RAW revelado (a prévia JPEG da câmera já vem com o
        // estilo de imagem e a correção automática de luz da Canon, que mudam
        // de foto para foto). A prévia continua para nitidez, rostos e cena.
        let isRAW = ImportSettings.rawExtensions.contains(url.pathExtension.lowercased())
        // Uma etapa de cada vez: rodar em paralelo dentro da foto prendia todas
        // as threads e podia travar a análise (0.9.0).
        let raw: RawMetering? = isRAW && measuresLight ? Self.rawMetering(url, matching: gray) : nil

        var faces: [FaceInfo] = []
        var featurePrint: [Float]?
        let handler = VNImageRequestHandler(cgImage: preview, orientation: .up, options: [:])
        let landmarksRequest = VNDetectFaceLandmarksRequest()
        let printRequest = Self.printRequest()
        let sceneRequests = SceneRequests(quick: quick)
        do {
            try handler.perform([landmarksRequest, printRequest])
            let observations = landmarksRequest.results ?? []
            var qualities: [Double?] = Array(repeating: nil, count: observations.count)
            if !observations.isEmpty {
                let qualityRequest = VNDetectFaceCaptureQualityRequest()
                qualityRequest.inputFaceObservations = observations
                try? handler.perform([qualityRequest])
                let results = qualityRequest.results ?? []
                for (index, result) in results.enumerated() where index < qualities.count {
                    qualities[index] = result.faceCaptureQuality.map { Double($0) }
                }
            }
            for (index, observation) in observations.enumerated() {
                faces.append(Self.face(observation, quality: qualities[index], gray: gray))
            }
            // Foco nos olhos e no rosto, numa imagem de detalhe.
            if measureFocus, faces.contains(where: { $0.bounds.width >= Self.minimumFocusFaceWidth }),
               let detail = Self.preview(from: source, maxSize: Self.decodeSize(Self.detailSize, longest: longest)) {
                for index in faces.indices where faces[index].bounds.width >= Self.minimumFocusFaceWidth {
                    Self.measureFocus(&faces[index], in: detail)
                }
            }
            if !quick { Self.measureFacePrints(&faces, in: preview) }
            if let observation = printRequest.results?.first {
                featurePrint = Self.floats(from: observation)
            }
        } catch {
            // Sem Vision a foto ainda é analisada pela nitidez e exposição.
        }

        // O que aparece na cena, pessoas, pose, atenção e silhueta.
        let scene = Self.sceneObservations(sceneRequests, handler: handler, alreadyPerformed: false)
        let rawGray = raw?.gray
        let lumaGray = rawGray ?? gray
        let exposure = lumaGray?.exposureStats() ?? ExposureStats(meanLuma: 0.5, highlightClip: 0, shadowClip: 0)

        var subject: SubjectStats?
        if let gray {
            subject = SubjectAnalyzer.analyze(.init(
                gray: gray,
                faces: faces,
                personMask: scene.personMask,
                saliency: scene.saliency,
                salientRects: scene.salientRects
            ))
            if let rawGray { subject = subject.map { Self.lit($0, by: rawGray, faces: faces, scene: scene) } }
        }
        var color: ColorStats?
        let rgb = Self.rgbImage(from: preview, maxSize: Self.colorSize)
        if let rgb {
            color = ColorAnalyzer.analyze(rgb, faces: FaceInfo.prominent(faces).map(\.bounds))
        }
        let tone = gray.map { ToneAnalyzer.analyze(gray: $0, color: rgb) }

        let scores = Aesthetics.scoresIfWanted(for: preview, skip: quick)
        let aesthetic = scores?.overall
        let utility = scores?.isUtility
        let temperature = raw?.temperature
        let tint = raw?.tint

        var analysis = PhotoAnalysis(
            id: id,
            captureDate: metadata.captureDate ?? Self.modificationDate(url),
            cameraModel: metadata.cameraModel,
            lensModel: metadata.lensModel,
            iso: metadata.iso,
            shutterSeconds: metadata.shutter,
            aperture: metadata.aperture,
            focalLength: metadata.focalLength,
            pixelWidth: metadata.width,
            pixelHeight: metadata.height,
            asShotTemperature: temperature,
            asShotTint: tint,
            sharpness: sharpness,
            exposure: exposure,
            faces: faces,
            featurePrint: featurePrint,
            aestheticScore: aesthetic,
            isUtility: utility,
            subject: subject,
            color: color,
            sceneLabels: scene.labels,
            peopleCount: scene.people,
            handsRaised: scene.handsRaised,
            tone: tone
        )
        analysis.cameraSerial = metadata.serial
        analysis.cameraOwner = metadata.owner
        analysis.orientation = metadata.orientation
        // 2 = luz medida no RAW (versões antigas mediam na prévia JPEG).
        analysis.meteringVersion = rawGray != nil ? 2 : nil
        analysis.printRevision = featurePrint == nil ? nil : printRequest.revision
        return analysis
    }

    /// Luz do assunto e do fundo no RAW; a nitidez continua a da prévia.
    private static func lit(_ subject: SubjectStats, by rawGray: GrayImage, faces: [FaceInfo], scene: SceneObservations) -> SubjectStats {
        let fromRAW = SubjectAnalyzer.analyze(.init(
            gray: rawGray,
            faces: faces,
            personMask: scene.personMask,
            saliency: scene.saliency,
            salientRects: scene.salientRects
        ))
        var measured = subject
        measured.meanLuma = fromRAW.meanLuma
        measured.p95Luma = fromRAW.p95Luma
        measured.highlightClip = fromRAW.highlightClip
        measured.faceLuma = fromRAW.faceLuma
        measured.backgroundLuma = fromRAW.backgroundLuma
        measured.backgroundShadowClip = fromRAW.backgroundShadowClip
        return measured
    }

    /// O que a primeira análise deixou para depois: a luz e a cor no RAW. O
    /// resultado é o mesmo de uma análise completa.
    func measureLight(_ url: URL, analysis: PhotoAnalysis) -> PhotoAnalysis? {
        guard ImportSettings.rawExtensions.contains(url.pathExtension.lowercased()),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let metadata = Metadata(source: source), longest = max(metadata.width ?? 0, metadata.height ?? 0)
        guard let preview = Self.preview(from: source, maxSize: Self.decodeSize(Self.analysisSize, longest: longest)),
              let raw = Self.rawMetering(url, matching: Self.grayImage(from: preview, maxSize: Self.graySize)) else { return nil }
        var updated = analysis
        updated.asShotTemperature = raw.temperature
        updated.asShotTint = raw.tint
        guard let rawGray = raw.gray else { return updated }
        updated.exposure = rawGray.exposureStats()
        if let subject = analysis.subject {
            // O contorno das pessoas não fica guardado: é achado de novo.
            let handler = VNImageRequestHandler(cgImage: preview, orientation: .up, options: [:])
            let scene = Self.subjectObservations(quick: quick, handler: handler)
            updated.subject = Self.lit(subject, by: rawGray, faces: analysis.faces, scene: scene)
        }
        updated.meteringVersion = 2
        return updated
    }

    // MARK: - Rostos do evento

    /// Rostos medidos em cada foto: numa multidão, só os maiores.
    private static let maximumFacePrints = 12

    /// A impressão digital de cada rosto (com um pouco do cabelo e da roupa),
    /// para achar a mesma pessoa em outras fotos do evento.
    private static func measureFacePrints(_ faces: inout [FaceInfo], in image: CGImage) {
        let largest = faces.indices.filter { faces[$0].bounds.width >= PeopleMap.minimumWidth }
            .sorted { faces[$0].bounds.width > faces[$1].bounds.width }
            .prefix(maximumFacePrints)
        let width = Double(image.width), height = Double(image.height)
        for index in largest {
            let box = faces[index].bounds.expanded(by: 1.5).clamped()
            let pixels = CGRect(x: box.x * width, y: box.y * height, width: box.width * width, height: box.height * height).integral
            guard pixels.width >= 32, pixels.height >= 32, let crop = image.cropping(to: pixels) else { continue }
            let request = printRequest()
            guard (try? VNImageRequestHandler(cgImage: crop, orientation: .up, options: [:]).perform([request])) != nil,
                  let values = request.results?.first.flatMap(floats) else { continue }
            faces[index].print = FacePrint(shortening: values)
        }
    }

    // MARK: - Impressão digital

    /// A conta fixa do app. Se este macOS não a fizer mais, a mais nova que ele faz.
    static let supportedPrintRevision: Int = {
        let supported = VNGenerateImageFeaturePrintRequest.supportedRevisions
        return supported.contains(FeaturePrint.revision) ? FeaturePrint.revision : (supported.last ?? FeaturePrint.revision)
    }()

    var printRevision: Int { Self.supportedPrintRevision }

    private static func printRequest() -> VNGenerateImageFeaturePrintRequest {
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = supportedPrintRevision
        return request
    }

    func featurePrint(of image: URL) -> [Float]? {
        guard let picture = Self.preview(of: image, maxSize: Self.analysisSize) else { return nil }
        let request = Self.printRequest()
        guard (try? VNImageRequestHandler(cgImage: picture, orientation: .up, options: [:]).perform([request])) != nil else { return nil }
        return request.results?.first.flatMap(Self.floats)
    }

    /// Tamanho pedido ao ImageIO: a fração exata (1/2, 1/4, 1/8) da prévia
    /// mais próxima do tamanho desejado sem ficar muito menor. O JPEG é
    /// decodificado direto nessa escala, bem mais rápido que decodificar
    /// inteiro e reduzir depois.
    static func decodeSize(_ wanted: Int, longest: Int) -> Int {
        guard longest > wanted else { return wanted }
        for divisor in [8, 4, 2] {
            let size = longest / divisor
            if Double(size) >= Double(wanted) * 0.88 { return size }
        }
        return wanted
    }

    struct RawMetering: Sendable {
        var gray: GrayImage?
        var temperature: Double?
        var tint: Double?
    }

    /// Luz (cinza pequeno) e balanço de branco da câmera, lidos do RAW.
    static func rawMetering(_ url: URL, matching preview: GrayImage?) -> RawMetering? {
        guard let filter = CIRAWFilter(imageURL: url) else { return nil }
        var result = RawMetering()
        let t = Double(filter.neutralTemperature)
        if t > 1000, t < 50000 {
            result.temperature = t
            result.tint = Double(filter.neutralTint)
        }
        result.gray = rawGray(filter, maxSize: graySize, matching: preview)
        return result
    }

    /// O RAW revelado em tamanho pequeno, em cinza, para medir a luz.
    /// nil se não der para revelar ou se a orientação não bater com a prévia.
    static func rawGray(_ filter: CIRAWFilter, maxSize: Int, matching preview: GrayImage?) -> GrayImage? {
        let native = filter.nativeSize
        let longest = max(native.width, native.height)
        guard longest > 0 else { return nil }
        filter.scaleFactor = Float(min(1, Double(maxSize) / Double(longest)))
        filter.isDraftModeEnabled = true
        guard let image = filter.outputImage, !image.extent.isInfinite, !image.extent.isEmpty,
              let cgImage = rawContext.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)),
              let gray = grayImage(from: cgImage, maxSize: maxSize) else { return nil }
        if let preview {
            let a = Double(gray.width) / Double(max(gray.height, 1))
            let b = Double(preview.width) / Double(max(preview.height, 1))
            guard abs(a - b) / b < 0.03 else { return nil }
        }
        return gray
    }

    static let rawContext = CIContext(options: [.cacheIntermediates: false])

    // MARK: - Foco

    /// Rostos menores que isso (fração da largura) não têm o foco medido.
    static let minimumFocusFaceWidth = 0.035

    /// Mede o foco do olho mais nítido e do miolo do rosto numa imagem.
    static func measureFocus(_ face: inout FaceInfo, in image: CGImage) {
        let eyes = [face.leftEyeBounds, face.rightEyeBounds].compactMap { $0 }
        face.eyeFocus = eyes.compactMap { focus(in: $0, of: image) }.max()
        face.faceFocus = focus(in: face.bounds.clamped().inset(0.18), of: image)
    }

    /// Segunda passada: foco nos olhos em resolução máxima (usada para
    /// escolher a melhor foto de cada rajada).
    func refineFocus(_ url: URL, analysis: PhotoAnalysis) -> PhotoAnalysis? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let full = Self.preview(from: source, maxSize: Self.fullSize) else { return nil }
        var updated = analysis
        for index in updated.faces.indices where updated.faces[index].bounds.width >= Self.minimumFocusFaceWidth {
            let face = updated.faces[index]
            let eyes = [face.leftEyeBounds, face.rightEyeBounds].compactMap { $0 }
            updated.faces[index].eyeFocusFull = eyes.compactMap { Self.focus(in: $0, of: full) }.max()
                ?? Self.focus(in: face.bounds.clamped().inset(0.18), of: full)
        }
        return updated
    }

    /// Foco (0–1) numa região da imagem, na resolução da própria imagem.
    static func focus(in rect: PhotoEditorCore.NormalizedRect, of image: CGImage) -> Double? {
        let r = rect.clamped()
        let width = Double(image.width), height = Double(image.height)
        let pixels = CGRect(x: r.x * width, y: r.y * height, width: r.width * width, height: r.height * height).integral
        guard pixels.width >= 12, pixels.height >= 12, let crop = image.cropping(to: pixels),
              let gray = grayImage(from: crop, maxSize: 4096) else { return nil }
        return gray.focus()
    }

    /// Retângulo do olho na foto (origem no canto superior esquerdo), um pouco
    /// maior que o contorno para pegar pálpebras e cílios.
    static func eyeRect(_ region: VNFaceLandmarkRegion2D?, faceBox: CGRect) -> PhotoEditorCore.NormalizedRect? {
        guard let points = points(region), !points.isEmpty else { return nil }
        let boxX = Double(faceBox.minX), boxY = Double(faceBox.minY)
        let boxWidth = Double(faceBox.width), boxHeight = Double(faceBox.height)
        let xs = points.map { boxX + $0.x * boxWidth }
        let ys = points.map { boxY + $0.y * boxHeight }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        let width = max(maxX - minX, 0.002) * 1.8
        let height = max((maxY - minY) * 2.6, width * 0.6)
        let centerX = (minX + maxX) / 2, centerY = 1 - (minY + maxY) / 2
        return PhotoEditorCore.NormalizedRect(x: centerX - width / 2, y: centerY - height / 2, width: width, height: height).clamped()
    }

    // MARK: - Rostos

    static func face(_ observation: VNFaceObservation, quality: Double?, gray: GrayImage?) -> FaceInfo {
        let box = observation.boundingBox
        // Vision usa origem no canto inferior esquerdo.
        let rect = PhotoEditorCore.NormalizedRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        let landmarks = observation.landmarks
        let leftEye = points(landmarks?.leftEye)
        let rightEye = points(landmarks?.rightEye)
        let mouth = points(landmarks?.outerLips).flatMap { outer in
            FaceGeometry.mouth(outer: outer, inner: points(landmarks?.innerLips), leftEye: leftEye, rightEye: rightEye)
        }
        func degrees(_ value: NSNumber?) -> Double? { value.map { $0.doubleValue * 180 / .pi } }
        return FaceInfo(
            bounds: rect,
            captureQuality: quality,
            leftEyeOpenness: leftEye.flatMap(FaceGeometry.eyeOpenness),
            rightEyeOpenness: rightEye.flatMap(FaceGeometry.eyeOpenness),
            sharpness: gray?.laplacianVariance(in: rect.expanded(by: 1.15)),
            smile: mouth?.smile,
            mouthOpenness: mouth?.openness,
            mouthAsymmetry: mouth?.asymmetry,
            yaw: degrees(observation.yaw),
            pitch: degrees(observation.pitch),
            roll: degrees(observation.roll),
            luma: gray?.regionLuma(in: rect.clamped().inset(0.25))?.mean,
            leftEyeBounds: eyeRect(landmarks?.leftEye, faceBox: box),
            rightEyeBounds: eyeRect(landmarks?.rightEye, faceBox: box)
        )
    }

    static func points(_ region: VNFaceLandmarkRegion2D?) -> [PhotoEditorCore.NormalizedPoint]? {
        guard let region, region.pointCount >= 4 else { return nil }
        return region.normalizedPoints.map { PhotoEditorCore.NormalizedPoint(x: Double($0.x), y: Double($0.y)) }
    }

    // MARK: - Cena

    struct SceneObservations {
        var labels: [SceneLabel]?
        var people: Int?
        var handsRaised: Int?
        var personMask: GrayImage?
        var saliency: GrayImage?
        var salientRects: [PhotoEditorCore.NormalizedRect] = []
    }

    /// Pedidos do Vision para a cena (a pose e o contorno das pessoas ficam
    /// de fora na análise rápida).
    struct SceneRequests {
        let classify = VNClassifyImageRequest()
        let humans: VNDetectHumanRectanglesRequest = {
            let request = VNDetectHumanRectanglesRequest()
            request.upperBodyOnly = false
            return request
        }()
        let pose: VNDetectHumanBodyPoseRequest?
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        let segmentation: VNGeneratePersonSegmentationRequest?

        init(quick: Bool) {
            pose = quick ? nil : VNDetectHumanBodyPoseRequest()
            if quick {
                segmentation = nil
            } else {
                let request = VNGeneratePersonSegmentationRequest()
                request.qualityLevel = .balanced
                request.outputPixelFormat = kCVPixelFormatType_OneComponent8
                segmentation = request
            }
        }

        var all: [VNRequest] {
            [classify, humans, pose, saliency, segmentation].compactMap { $0 }
        }
    }

    /// Lê os resultados. Se a passada única falhou, cada pedido roda separado:
    /// se um falhar, os outros continuam valendo.
    static func sceneObservations(_ requests: SceneRequests, handler: VNImageRequestHandler, alreadyPerformed: Bool) -> SceneObservations {
        var result = SceneObservations()
        func run(_ request: VNRequest) -> Bool {
            alreadyPerformed || (try? handler.perform([request])) != nil
        }

        if run(requests.classify) {
            result.labels = (requests.classify.results ?? [])
                .filter { $0.confidence >= 0.1 }
                .sorted { $0.confidence > $1.confidence }
                .prefix(15)
                .map { SceneLabel(identifier: $0.identifier, confidence: Double($0.confidence)) }
        }

        if run(requests.humans) {
            result.people = requests.humans.results?.count ?? 0
        }

        if let pose = requests.pose, run(pose) {
            var raised = 0
            for observation in pose.results ?? [] {
                guard let joints = try? observation.recognizedPoints(.all) else { continue }
                func joint(_ name: VNHumanBodyPoseObservation.JointName) -> VNRecognizedPoint? {
                    guard let point = joints[name], point.confidence > 0.3 else { return nil }
                    return point
                }
                // Vision: y para cima. Pulso acima do ombro = mão levantada.
                let sides: [(VNRecognizedPoint?, VNRecognizedPoint?)] = [(joint(.leftWrist), joint(.leftShoulder)), (joint(.rightWrist), joint(.rightShoulder))]
                if sides.contains(where: { wrist, shoulder in
                    guard let wrist, let shoulder else { return false }
                    return wrist.location.y > shoulder.location.y + 0.02
                }) {
                    raised += 1
                }
            }
            result.handsRaised = raised
        }

        readSubject(requests, into: &result, run: run)
        return result
    }

    /// O que chama atenção e o contorno das pessoas.
    private static func readSubject(_ requests: SceneRequests, into result: inout SceneObservations, run: (VNRequest) -> Bool) {
        if run(requests.saliency), let observation = requests.saliency.results?.first {
            result.saliency = grayImage(from: observation.pixelBuffer)
            result.salientRects = (observation.salientObjects ?? []).map { box in
                PhotoEditorCore.NormalizedRect(x: box.boundingBox.minX, y: 1 - box.boundingBox.maxY, width: box.boundingBox.width, height: box.boundingBox.height)
            }
        }

        if let segmentation = requests.segmentation, run(segmentation), let observation = segmentation.results?.first {
            result.personMask = grayImage(from: observation.pixelBuffer)
        }
    }

    /// Só a parte da cena que diz onde está o assunto.
    static func subjectObservations(quick: Bool, handler: VNImageRequestHandler) -> SceneObservations {
        var result = SceneObservations()
        readSubject(SceneRequests(quick: quick), into: &result) { (try? handler.perform([$0])) != nil }
        return result
    }

    /// Lê uma máscara do Vision (8 bits, ou float de 0 a 1) como imagem em tons de cinza.
    static func grayImage(from buffer: CVPixelBuffer) -> GrayImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        guard width > 0, height > 0, let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height)
        switch CVPixelBufferGetPixelFormatType(buffer) {
        case kCVPixelFormatType_OneComponent8:
            for y in 0..<height {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width { pixels[y * width + x] = row[x] }
            }
        case kCVPixelFormatType_OneComponent32Float:
            for y in 0..<height {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float.self)
                for x in 0..<width {
                    let value = row[x].isFinite ? row[x] : 0
                    pixels[y * width + x] = UInt8(clamping: Int((value * 255).rounded()))
                }
            }
        default:
            return nil
        }
        return GrayImage(width: width, height: height, pixels: pixels)
    }

    // MARK: - Metadados

    struct Metadata {
        var captureDate: Date?
        var cameraModel: String?
        var lensModel: String?
        var iso: Double?
        var shutter: Double?
        var aperture: Double?
        var focalLength: Double?
        var width: Int?
        var height: Int?
        /// Número de série do corpo e dono gravado na câmera.
        var serial: String?
        var owner: String?
        var orientation: Int?

        init(source: CGImageSource) {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
            let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            cameraModel = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespaces)
            lensModel = exif[kCGImagePropertyExifLensModel] as? String
            iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.doubleValue
            shutter = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue
            aperture = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue
            focalLength = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue
            width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
            height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
            orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue
            let canon = properties[kCGImagePropertyMakerCanonDictionary] as? [CFString: Any] ?? [:]
            serial = Self.text(exif[kCGImagePropertyExifBodySerialNumber]) ?? Self.text(canon[kCGImagePropertyMakerCanonCameraSerialNumber])
            owner = Self.text(exif[kCGImagePropertyExifCameraOwnerName]) ?? Self.text(canon[kCGImagePropertyMakerCanonOwnerName]) ?? Self.text(tiff[kCGImagePropertyTIFFArtist])
            if let raw = exif[kCGImagePropertyExifDateTimeOriginal] as? String, var date = Self.exifDate.date(from: raw) {
                // Frações de segundo: essenciais para ordenar rajadas.
                if let subsec = exif[kCGImagePropertyExifSubsecTimeOriginal] as? String, let fraction = Double("0." + subsec) {
                    date.addTimeInterval(fraction)
                }
                captureDate = date
            }
        }

        static func text(_ value: Any?) -> String? {
            let raw: String?
            if let string = value as? String { raw = string } else if let number = value as? NSNumber { raw = number.stringValue } else { raw = nil }
            let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty || trimmed == "0" ? nil : trimmed
        }

        static let exifDate: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            formatter.timeZone = .current
            return formatter
        }()
    }

    static func cameraModel(of url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return Metadata(source: source).cameraModel
    }

    static func modificationDate(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    // MARK: - Imagens

    /// Prévia rápida: usa a imagem embutida no RAW; se ela for pequena demais,
    /// revela o arquivo.
    static func preview(from source: CGImageSource, maxSize: Int) -> CGImage? {
        let embedded: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, embedded as CFDictionary),
           max(image.width, image.height) >= min(maxSize, 800) {
            return image
        }
        var full = embedded
        full[kCGImageSourceCreateThumbnailFromImageAlways] = true
        return CGImageSourceCreateThumbnailAtIndex(source, 0, full as CFDictionary)
    }

    static func preview(of url: URL, maxSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return preview(from: source, maxSize: maxSize)
    }

    static func scaled(_ image: CGImage, maxSize: Int) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longest > maxSize else { return image }
        let scale = Double(maxSize) / Double(longest)
        let width = max(1, Int(Double(image.width) * scale))
        let height = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    static func grayImage(from image: CGImage, maxSize: Int) -> GrayImage? {
        let longest = max(image.width, image.height)
        let scale = longest > maxSize ? Double(maxSize) / Double(longest) : 1
        let width = max(8, Int(Double(image.width) * scale))
        let height = max(8, Int(Double(image.height) * scale))
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? GrayImage(width: width, height: height, pixels: pixels) : nil
    }

    static func rgbImage(from image: CGImage, maxSize: Int) -> RGBImage? {
        let longest = max(image.width, image.height)
        let scale = longest > maxSize ? Double(maxSize) / Double(longest) : 1
        let width = max(8, Int(Double(image.width) * scale))
        let height = max(8, Int(Double(image.height) * scale))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? RGBImage(width: width, height: height, rgba: pixels) : nil
    }

    static func writeJPEG(_ image: CGImage, to url: URL, quality: Double = 0.82) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        CGImageDestinationFinalize(destination)
    }

    // MARK: - Vision

    static func floats(from observation: VNFeaturePrintObservation) -> [Float]? {
        let count = observation.elementCount
        guard count > 0 else { return nil }
        switch observation.elementType {
        case .float:
            return observation.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(count)) }
        case .double:
            return observation.data.withUnsafeBytes { $0.bindMemory(to: Double.self).prefix(count).map(Float.init) }
        default:
            return nil
        }
    }
}

/// Nota estética do macOS (a mesma tecnologia que o app Fotos usa para destaques).
enum Aesthetics {
    struct Scores {
        var overall: Double
        var isUtility: Bool
    }

    /// nil na análise rápida ou se o macOS não conseguir calcular.
    static func scoresIfWanted(for image: CGImage, skip: Bool) -> Scores? {
        guard !skip else { return nil }
        let request = VNCalculateImageAestheticsScoresRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        guard (try? handler.perform([request])) != nil, let observation = request.results?.first else { return nil }
        return Scores(overall: Double(observation.overallScore), isUtility: observation.isUtility)
    }
}
