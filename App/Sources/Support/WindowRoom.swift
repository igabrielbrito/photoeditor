import PhotoEditorModel
import SwiftUI

/// As medidas da janela principal, para a barra do evento mostrar só o que
/// cabe. O resultado só muda depois que as colunas param de se mexer: mudar a
/// barra no meio do ajuste faria as colunas se ajustarem de novo.
@MainActor @Observable
final class WindowRoom {
    private(set) var bar = BarRoom.regular

    @ObservationIgnored private var window = 0.0
    @ObservationIgnored private var content = 0.0
    @ObservationIgnored private var settling: Task<Void, Never>?

    func measured(window width: Double) {
        window = width
        settle()
    }

    /// Tudo que fica à direita da barra lateral: as fotos e o painel.
    func measured(content width: Double) {
        content = width
        settle()
    }

    private func settle() {
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, let self, self.window > 0, self.content > 0 else { return }
            let bar = BarRoom(content: self.content, window: self.window)
            if bar != self.bar { self.bar = bar }
        }
    }
}

extension View {
    /// Uma coluna da janela. A largura mínima é sempre a mesma, mostre o que
    /// mostrar: se ela muda com o conteúdo, as colunas disputam espaço sem
    /// parar, e o macOS 27 fecha o app (ver `Columns`).
    func column(minWidth: Double) -> some View {
        frame(minWidth: minWidth, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
    }
}
