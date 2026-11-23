import Foundation
@testable import PhotoEditorCore

enum Fixtures {
    /// Preset no formato que o Lightroom grava (estrutura real, valores fictícios).
    static let presetXMP = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 7.0-c000 1.000000, 0000/00/00-00:00:00        ">
     <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
      <rdf:Description rdf:about=""
        xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
       crs:PresetType="Normal"
       crs:Cluster=""
       crs:UUID="6A1B2C3D4E5F40718293A4B5C6D7E8F9"
       crs:SupportsAmount="False"
       crs:SupportsColor="True"
       crs:SupportsMonochrome="True"
       crs:SupportsHighDynamicRange="True"
       crs:SupportsNormalDynamicRange="True"
       crs:SupportsSceneReferred="True"
       crs:SupportsOutputReferred="False"
       crs:RequiresRGBTables="False"
       crs:CameraModelRestriction=""
       crs:Copyright=""
       crs:ContactInfo=""
       crs:Version="16.0"
       crs:ProcessVersion="15.4"
       crs:Exposure2012="+0.30"
       crs:Contrast2012="+12"
       crs:Highlights2012="-45"
       crs:Shadows2012="+20"
       crs:Clarity2012="+8"
       crs:Vibrance="+10"
       crs:HueAdjustmentOrange="-6"
       crs:SaturationAdjustmentBlue="-25"
       crs:SplitToningShadowHue="210"
       crs:ColorGradeMidtoneHue="35"
       crs:ColorGradeMidtoneSat="8"
       crs:HasSettings="True">
       <crs:Name>
        <rdf:Alt>
         <rdf:li xml:lang="x-default">Palco Quente &amp; Suave</rdf:li>
        </rdf:Alt>
       </crs:Name>
       <crs:ShortName>
        <rdf:Alt>
         <rdf:li xml:lang="x-default"/>
        </rdf:Alt>
       </crs:ShortName>
       <crs:SortName>
        <rdf:Alt>
         <rdf:li xml:lang="x-default"/>
        </rdf:Alt>
       </crs:SortName>
       <crs:Group>
        <rdf:Alt>
         <rdf:li xml:lang="x-default">Cultos</rdf:li>
        </rdf:Alt>
       </crs:Group>
       <crs:Description>
        <rdf:Alt>
         <rdf:li xml:lang="x-default"/>
        </rdf:Alt>
       </crs:Description>
       <crs:ToneCurvePV2012>
        <rdf:Seq>
         <rdf:li>0, 12</rdf:li>
         <rdf:li>128, 132</rdf:li>
         <rdf:li>255, 245</rdf:li>
        </rdf:Seq>
       </crs:ToneCurvePV2012>
       <crs:Look>
        <rdf:Description
         crs:Name="Adobe Color"
         crs:Amount="1"
         crs:UUID="B952C231111CD8E0ECCF14B86BAA7077">
        <crs:Group>
         <rdf:Alt>
          <rdf:li xml:lang="x-default">Profiles</rdf:li>
         </rdf:Alt>
        </crs:Group>
        </rdf:Description>
       </crs:Look>
      </rdf:Description>
     </rdf:RDF>
    </x:xmpmeta>
    """

    static func photo(
        _ id: String,
        sharpness: Double = 400,
        luma: Double = 0.35,
        clip: Double = 0.01,
        date: Date? = nil,
        camera: String? = "Canon EOS 5D Mark III",
        faces: [FaceInfo] = [],
        print: [Float]? = nil,
        iso: Double? = 1600,
        asShot: Double? = nil
    ) -> PhotoAnalysis {
        PhotoAnalysis(
            id: id,
            captureDate: date,
            cameraModel: camera,
            iso: iso,
            asShotTemperature: asShot,
            asShotTint: asShot == nil ? nil : 4,
            sharpness: sharpness,
            exposure: ExposureStats(meanLuma: luma, highlightClip: clip, shadowClip: 0.05),
            faces: faces,
            featurePrint: print
        )
    }

    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pe-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
