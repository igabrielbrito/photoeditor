// Mostra os tamanhos de tela disponíveis ou troca para um deles (usado pelo CI
// para tirar as capturas em vários tamanhos).
// Uso: swift scripts/tela.swift [largura altura]
import CoreGraphics
import Foundation

let display = CGMainDisplayID()
let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
let modes = (CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []).filter { $0.isUsableForDesktopGUI() }

let arguments = CommandLine.arguments.dropFirst().compactMap { Int($0) }
guard arguments.count == 2 else {
    if let mode = CGDisplayCopyDisplayMode(display) { print("Agora: \(mode.width)×\(mode.height) (\(mode.pixelWidth)×\(mode.pixelHeight) pixels)") }
    print(Set(modes.map { "\($0.width)×\($0.height)" }).sorted().joined(separator: "  "))
    exit(0)
}

// O modo com esse tamanho e mais pixels (Retina, se houver).
guard let mode = modes.filter({ $0.width == arguments[0] && $0.height == arguments[1] }).max(by: { $0.pixelWidth < $1.pixelWidth }) else {
    print("Esta tela não tem \(arguments[0])×\(arguments[1])")
    exit(1)
}
var configuration: CGDisplayConfigRef?
CGBeginDisplayConfiguration(&configuration)
CGConfigureDisplayWithDisplayMode(configuration, display, mode, nil)
let result = CGCompleteDisplayConfiguration(configuration, .forSession)
print(result == .success ? "Tela em \(mode.width)×\(mode.height)" : "O macOS não deixou trocar o tamanho da tela (\(result.rawValue))")
exit(result == .success ? 0 : 1)
