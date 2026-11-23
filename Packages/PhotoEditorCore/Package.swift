// swift-tools-version:5.9
//
// PhotoEditorCore: toda a lógica que não depende de interface nem de
// frameworks da Apple (XMP, regras de seleção, pré-edição, importação,
// perfis). Compila e roda os testes em macOS e em Linux.

import PackageDescription

let package = Package(
    name: "PhotoEditorCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PhotoEditorCore", targets: ["PhotoEditorCore"])
    ],
    targets: [
        .target(
            name: "PhotoEditorCore",
            path: "Sources/PhotoEditorCore"
        ),
        .testTarget(
            name: "PhotoEditorCoreTests",
            dependencies: ["PhotoEditorCore"],
            path: "Tests/PhotoEditorCoreTests"
        )
    ]
)
