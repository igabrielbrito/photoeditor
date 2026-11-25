import SwiftUI
import TipKit

/// Dicas nativas (TipKit) mostradas uma vez, no momento certo.

struct LightroomTip: Tip {
    var title: Text { Text("Pronto para o Lightroom") }
    var message: Text? {
        Text("Preset, ajustes e marcações já estão nos arquivos XMP. No Lightroom, abra a pasta do evento na aba Local.")
    }
    var image: Image? { Image(systemName: "checkmark.seal") }
}

struct ReviewKeysTip: Tip {
    var title: Text { Text("Revise pelo teclado") }
    var message: Text? {
        Text("P mantém, X rejeita e U volta à decisão automática, como no Lightroom. Espaço abre a foto grande; lá, ↑ mantém, ↓ rejeita e → passa para a próxima.")
    }
    var image: Image? { Image(systemName: "keyboard") }
}

struct LearnTip: Tip {
    var title: Text { Text("Ensine o seu estilo") }
    var message: Text? {
        Text("Depois de editar este evento no Lightroom, use \"Aprender com minhas edições\". O perfil melhora a cada evento.")
    }
    var image: Image? { Image(systemName: "sparkles") }
}

enum TipsSetup {
    static func configure() {
        if AppInfo.isDemo {
            Tips.hideAllTipsForTesting()
        }
        try? Tips.configure([.displayFrequency(.immediate)])
    }
}
