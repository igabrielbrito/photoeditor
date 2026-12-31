// swift-tools-version:5.9
//
// Tudo o que não depende de interface nem de frameworks da Apple. Compila e
// roda os testes em macOS e em Linux.
//
// - PhotoEditorCore: XMP, seleção, pré-edição, importação, perfis.
// - PhotoEditorModel: o estado do app e tudo o que os botões fazem (importar,
//   pausar, decidir, desfazer, gravar). O que é do macOS entra por `MacServices`.

import PackageDescription

let package = Package(
    name: "PhotoEditorCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PhotoEditorCore", targets: ["PhotoEditorCore"]),
        .library(name: "PhotoEditorModel", targets: ["PhotoEditorModel"])
    ],
    targets: [
        .target(
            name: "PhotoEditorCore",
            path: "Sources/PhotoEditorCore"
        ),
        .target(
            name: "PhotoEditorModel",
            dependencies: ["PhotoEditorCore"],
            path: "Sources/PhotoEditorModel"
        ),
        // Arquivos no formato do Lightroom, para os testes dos dois módulos.
        .target(
            name: "PhotoEditorTestSupport",
            dependencies: ["PhotoEditorCore"],
            path: "Tests/Support"
        ),
        .testTarget(
            name: "PhotoEditorCoreTests",
            dependencies: ["PhotoEditorCore", "PhotoEditorTestSupport"],
            path: "Tests/PhotoEditorCoreTests"
        ),
        .testTarget(
            name: "PhotoEditorModelTests",
            dependencies: ["PhotoEditorModel", "PhotoEditorCore", "PhotoEditorTestSupport"],
            path: "Tests/PhotoEditorModelTests"
        )
    ]
)
