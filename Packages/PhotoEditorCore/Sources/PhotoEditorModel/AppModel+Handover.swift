import Foundation
import PhotoEditorCore

public extension AppModel {
    /// A primeira vez da versão final: traz do Dev os perfis, os eventos e tudo
    /// o que o app aprendeu, e só depois abre.
    /// - Parameters:
    ///   - isOtherOpen: o Dev está aberto (e pode estar gravando)?
    ///   - open: abre o app, com os dados no lugar.
    func bringData(_ handover: DataHandover, isOtherOpen: @escaping @MainActor () -> Bool, then open: @escaping @MainActor () -> Void) {
        guard !started, startWork == nil else { return }
        startWork = Task {
            guard !handover.isFromNewerVersion else {
                dataIsNewer = true
                return
            }
            while isOtherOpen() {
                if preparing?.work != .waiting { preparing = Preparation(.waiting) }
                try? await Task.sleep(for: .milliseconds(500))
            }
            preparing = Preparation(.bringing)
            let result = await Disk.run {
                Result {
                    try handover.run { done, total in
                        Task { @MainActor in
                            if self.preparing?.work == .bringing { self.preparing = Preparation(.bringing, done: done, total: total) }
                        }
                    }
                }
            }
            preparing = nil
            startWork = nil
            switch result {
            case let .success(report):
                log.write("trouxe \(report.copied) itens de outro canal (\(report.failed.count) não vieram)")
                let missing = report.failed.count
                alert = AppAlert(
                    title: missing == 0 ? "Tudo o que estava no Dev está aqui"
                        : missing == 1 ? "Um item não veio do Dev" : "\(Format.number(missing)) itens não vieram do Dev",
                    message: (missing == 0 ? "Perfis, eventos e o que o app aprendeu foram copiados." : "O resto está aqui. O que não veio continua no PhotoEditor Dev.")
                        + "\n\nDaqui para a frente, use só este app nesses eventos: o que você fizer em um não aparece no outro."
                )
                open()
            case let .failure(error):
                log.write("não trouxe os dados de outro canal: \(error.localizedDescription)")
                alert = AppAlert(
                    title: "Não deu para trazer os seus dados do Dev",
                    message: "\(error.localizedDescription)\n\nNada mudou: eles continuam no PhotoEditor Dev. Sem eles, este app começa do zero.",
                    buttons: [
                        AppAlert.Button("Tentar de Novo", role: .main) { [weak self] in self?.bringData(handover, isOtherOpen: isOtherOpen, then: open) },
                        AppAlert.Button("Abrir sem Eles") { open() }
                    ]
                )
            }
        }
    }
}
