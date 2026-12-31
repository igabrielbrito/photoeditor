import Foundation
import PhotoEditorCore

/// Um XMP do jeito que o Lightroom 19 grava: todos os ajustes (os que não
/// foram usados, no valor neutro), os blocos vazios de Cor do Ponto, o perfil
/// da lente preenchido e os metadados da câmera. A lista de campos vem de um
/// arquivo de verdade; os valores daqui são inventados.
public struct LightroomFile {
    /// Ajustes gravados (por cima dos neutros).
    public var settings: DevelopSettings
    public var rating: Int? = 0
    public var label: String?
    /// Bandeira (1, 0 ou −1).
    public var pick: Int? = 0
    public var keywords: [String] = []
    /// Blocos a mais dentro da descrição.
    public var extraElements = ""
    /// Campos a mais (`photoshop:City`, por exemplo).
    public var extraAttributes: [(String, String)] = []

    public init(_ settings: DevelopSettings, rating: Int? = 0) {
        self.settings = settings
        self.rating = rating
    }

    /// Todos os campos `crs:` que o Lightroom grava numa foto sem edição.
    public static let neutral: [String: String] = {
        var values: [String: String] = [
            "Version": "19.0.1", "ProcessVersion": "15.4", "CompatibleVersion": "285212672", "AllowFilters": "1",
            "WhiteBalance": "As Shot", "Temperature": "5150", "Tint": "+10",
            "Exposure2012": "0.00", "Contrast2012": "0", "Highlights2012": "0", "Shadows2012": "0",
            "Whites2012": "0", "Blacks2012": "0", "Texture": "0", "Clarity2012": "0", "Dehaze": "0", "Glow": "0",
            "Vibrance": "0", "Saturation": "0",
            "ParametricShadows": "0", "ParametricDarks": "0", "ParametricLights": "0", "ParametricHighlights": "0",
            "ParametricShadowSplit": "25", "ParametricMidtoneSplit": "50", "ParametricHighlightSplit": "75",
            "Sharpness": "40", "SharpenRadius": "+1.0", "SharpenDetail": "25", "SharpenEdgeMasking": "0",
            "LuminanceSmoothing": "0", "ColorNoiseReduction": "25", "ColorNoiseReductionDetail": "50",
            "ColorNoiseReductionSmoothness": "50",
            "SplitToningShadowHue": "0", "SplitToningShadowSaturation": "0", "SplitToningHighlightHue": "0",
            "SplitToningHighlightSaturation": "0", "SplitToningBalance": "0",
            "ColorGradeMidtoneHue": "0", "ColorGradeMidtoneSat": "0", "ColorGradeShadowLum": "0",
            "ColorGradeMidtoneLum": "0", "ColorGradeHighlightLum": "0", "ColorGradeBlending": "50",
            "ColorGradeGlobalHue": "0", "ColorGradeGlobalSat": "0", "ColorGradeGlobalLum": "0",
            "AutoLateralCA": "0", "LensProfileEnable": "0", "LensManualDistortionAmount": "0", "VignetteAmount": "0",
            "DefringePurpleAmount": "0", "DefringePurpleHueLo": "30", "DefringePurpleHueHi": "70",
            "DefringeGreenAmount": "0", "DefringeGreenHueLo": "40", "DefringeGreenHueHi": "60",
            "PerspectiveUpright": "0", "PerspectiveVertical": "0", "PerspectiveHorizontal": "0",
            "PerspectiveRotate": "0.0", "PerspectiveAspect": "0", "PerspectiveScale": "100",
            "PerspectiveX": "0.00", "PerspectiveY": "0.00", "ReshapeAmount": "0",
            "GrainAmount": "0", "PostCropVignetteAmount": "0",
            "ShadowTint": "0", "RedHue": "0", "RedSaturation": "0", "GreenHue": "0", "GreenSaturation": "0",
            "BlueHue": "0", "BlueSaturation": "0", "HDREditMode": "0", "CurveRefineSaturation": "100",
            "ConvertToGrayscale": "False", "OverrideLookVignette": "False", "ToneCurveName2012": "Linear",
            "CameraProfile": "Adobe Standard", "CameraProfileDigest": "0123456789ABCDEF0123456789ABCDEF",
            "HasSettings": "True", "HasCrop": "False", "AlreadyApplied": "False", "RawFileName": "IMG_0001.CR3"
        ]
        for color in ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"] {
            values["HueAdjustment" + color] = "0"
            values["SaturationAdjustment" + color] = "0"
            values["LuminanceAdjustment" + color] = "0"
        }
        return values
    }()

    /// Blocos que o Lightroom grava mesmo sem uso.
    public static let emptyBlocks = """
       <crs:PointColors>
        <rdf:Seq>
         <rdf:li>\(Array(repeating: "-1.000000", count: 19).joined(separator: ", "))</rdf:li>
        </rdf:Seq>
       </crs:PointColors>
       <crs:ColorVariance>
        <rdf:Seq>
         <rdf:li>-50.000000</rdf:li>
        </rdf:Seq>
       </crs:ColorVariance>
    """

    public func xml() -> String {
        var values = Self.neutral
        for (key, value) in settings.values { values[key] = value }
        // O Lightroom resolve a correção "Auto" com a lente da foto.
        if values["LensProfileEnable"] == "1" {
            values["LensProfileSetup"] = "LensDefaults"
            values["LensProfileName"] = "Adobe (Canon EF 135mm f/2L USM)"
            values["LensProfileFilename"] = "Canon EOS 5D Mark III (Canon EF 135mm f2L USM) - RAW.lcp"
            values["LensProfileDigest"] = "FEDCBA9876543210FEDCBA9876543210"
            values["LensProfileIsEmbedded"] = "False"
            if values["LensProfileDistortionScale"] == nil { values["LensProfileDistortionScale"] = "100" }
            if values["LensProfileVignettingScale"] == nil { values["LensProfileVignettingScale"] = "100" }
        }
        // Sem grão ou vinheta, ele deixa os detalhes deles de fora.
        for (master, details) in [("GrainAmount", ["GrainFrequency"]), ("PostCropVignetteAmount", ["PostCropVignetteFeather", "PostCropVignetteMidpoint"])] where values[master] == "0" {
            for detail in details { values.removeValue(forKey: detail) }
        }
        let develop = values.sorted { $0.key < $1.key }.map { "   crs:\($0.key)=\"\(XMLEscaping.escapeAttribute($0.value))\"" }.joined(separator: "\n")
        let more = extraAttributes.map { "\n   \($0.0)=\"\(XMLEscaping.escapeAttribute($0.1))\"" }.joined()
        var curves = settings.elements.map { $0.xmlString(level: 3) }.joined()
        for name in ["ToneCurvePV2012", "ToneCurvePV2012Red", "ToneCurvePV2012Green", "ToneCurvePV2012Blue"] where settings.element(name) == nil {
            curves += "   <crs:\(name)>\n    <rdf:Seq>\n     <rdf:li>0, 0</rdf:li>\n     <rdf:li>255, 255</rdf:li>\n    </rdf:Seq>\n   </crs:\(name)>\n"
        }
        let look = settings.element("Look") == nil ? """
           <crs:Look>
            <rdf:Description
             crs:Name="Adobe Color"
             crs:Amount="1"
             crs:UUID="B952C231111CD8E0ECCF14B86BAA7077"
             crs:SupportsAmount="false"/>
           </crs:Look>

        """ : ""
        let subject = keywords.isEmpty ? "" : "   <dc:subject>\n    <rdf:Bag>\n" + keywords.map { "     <rdf:li>\(XMLEscaping.escapeText($0))</rdf:li>\n" }.joined() + "    </rdf:Bag>\n   </dc:subject>\n"
        return """
        <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 7.0-c000 1.000000, 0000/00/00-00:00:00        ">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
            xmlns:tiff="http://ns.adobe.com/tiff/1.0/"
            xmlns:exif="http://ns.adobe.com/exif/1.0/"
            xmlns:aux="http://ns.adobe.com/exif/1.0/aux/"
            xmlns:dc="http://purl.org/dc/elements/1.1/"
            xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/"
            xmlns:xmpMM="http://ns.adobe.com/xap/1.0/mm/"
            xmlns:stEvt="http://ns.adobe.com/xap/1.0/sType/ResourceEvent#"
            xmlns:xmpDM="http://ns.adobe.com/xmp/1.0/DynamicMedia/"
            xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
           xmp:ModifyDate="2026-12-01T20:11:05.42"
           xmp:CreateDate="2026-12-01T20:11:05.42"
           xmp:MetadataDate="2026-12-02T10:00:00-03:00"
           xmp:CreatorTool="Firmware Version 1.3.5"\(rating.map { "\n   xmp:Rating=\"\($0)\"" } ?? "")\(label.map { "\n   xmp:Label=\"\($0)\"" } ?? "")\(pick.map { "\n   xmpDM:pick=\"\($0)\"" } ?? "")
           tiff:Make="Canon"
           tiff:Model="Canon EOS R6m2"
           tiff:Orientation="6"
           exif:ExposureTime="1/200"
           aux:LensID="0"
           photoshop:SidecarForExtension="CR3"
           xmpMM:DocumentID="xmp.did:00000000-1111-2222-3333-444444444444"
           xmpMM:InstanceID="xmp.iid:00000000-1111-2222-3333-555555555555"\(more)
        \(develop)>
        \(subject)   <xmpMM:History>
            <rdf:Seq>
             <rdf:li
              stEvt:action="saved"
              stEvt:softwareAgent="Adobe Lightroom 9.0 (Macintosh)"
              stEvt:changed="/metadata"/>
            </rdf:Seq>
           </xmpMM:History>
        \(curves)\(look)\(Self.emptyBlocks)
        \(extraElements)
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """
    }
}
