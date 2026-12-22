import PhotoEditorModel
import SwiftUI
import TipKit

/// Dicas nativas (TipKit), uma vez só e no momento certo. As teclas vêm de
/// `PhotoCommand`, para a dica nunca ensinar uma tecla errada.

struct LightroomTip: Tip {
    var title: Text { Text("Pronto para o Lightroom") }
    var message: Text? {
        Text("As estrelas, o preset e os ajustes já estão junto das fotos. No Lightroom, abra a pasta do evento na aba Local.")
    }
    var image: Image? { Image(systemName: "checkmark.seal") }
}

struct ReviewKeysTip: Tip {
    var title: Text { Text("Decida pelo teclado") }
    var message: Text? {
        Text("\(PhotoCommand.sentence([.keep, .reject, .automatic, .open], in: .grid)) Com ⇧ e ⌘ você escolhe várias fotos e decide todas de uma vez.")
    }
    var image: Image? { Image(systemName: "keyboard") }
}

enum TipsSetup {
    static func configure() {
        var options: [Tips.ConfigurationOption] = [.displayFrequency(.immediate)]
        if AppInfo.isDemo {
            Tips.hideAllTipsForTesting()
        }
        // A demonstração e os testes não mexem na pasta dos seus dados.
        if AppInfo.isDemo || AppInfo.testFolder != nil {
            options.append(.datastoreLocation(.url(AppInfo.place.support)))
        }
        try? Tips.configure(options)
    }
}
