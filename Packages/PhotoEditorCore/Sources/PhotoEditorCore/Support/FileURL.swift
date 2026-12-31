import Foundation

public extension URL {
    /// Um arquivo desta pasta. Só monta o caminho: `appendingPathComponent` sem
    /// `isDirectory` pergunta ao disco se é uma pasta. Com milhares de fotos isso
    /// pesa, e, num disco externo dormindo, a janela fica parada até ele acordar.
    func file(_ name: String) -> URL { appendingPathComponent(name, isDirectory: false) }
}
