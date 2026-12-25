#if DEMO
import AppKit
import PhotoEditorCore
import PhotoEditorModel

/// A revisão com o mouse e o trackpad, no teste de importação: os gestos que
/// decidem e os caminhos do ponteiro que não podem decidir nada.
extension ImportTest {
    /// `first` é a foto que está à vista, na fila.
    static func gestures(in window: NSWindow, event id: UUID, queue: [String], from first: Int) async throws {
        guard let hands = await TestHands() else { return note("gestos da revisão: não testados, sem quem mexa no ponteiro") }
        let stage = TestHands.stage(of: window), center = CGPoint(x: stage.midX, y: stage.midY)
        let toStrip = Int(stage.height / 2) + 50
        let toButton = (x: Int(stage.width / 2) - 60, y: Int(stage.height / 2) + 25)
        // Um pouco mais do que o app pede na sensibilidade em que ele vem.
        let stroke = Int(model.preferences.gestureSensitivity.pointerDistance(width: stage.width)) + 25
        note("gestos numa foto de \(Int(stage.width)) × \(Int(stage.height)), com \(stroke) pontos para decidir")

        func decisions() -> [Verdict?] {
            let photos = Dictionary((model.session(id)?.photos ?? []).map { ($0.id, $0.override) }, uniquingKeysWith: { first, _ in first })
            return queue.map { photos[$0] ?? nil }
        }
        func shown(_ list: [Verdict?]) -> String { list.map { $0 == nil ? "–" : ($0 == .keep ? "✓" : "✕") }.joined() }
        var expected = decisions(), current = first

        /// Decide a foto à vista, e só ela.
        func decides(_ verdict: Verdict, _ what: String, _ order: String) async throws {
            expected[current] = verdict
            current += 1
            await hands.move(order)
            for _ in 0..<100 where decisions() != expected { await pause(20) }
            await pause(600)
            try check(decisions() == expected, "\(what): as decisões deviam ser \(shown(expected)), e são \(shown(decisions()))")
        }
        /// Só um passeio: nada muda.
        func nothing(_ what: String, _ orders: String...) async throws {
            for order in orders { await hands.move(order) }
            await pause(600)
            try check(decisions() == expected, "\(what) não devia decidir nada: eram \(shown(expected)), e são \(shown(decisions()))")
        }

        await hands.place(center)
        try await nothing("chegar com o ponteiro na foto")
        try await nothing("só encostar no trackpad", "andar 60 3 90", "andar -60 -3 300")
        try await decides(.keep, "ponteiro para a direita", "andar \(stroke) 0 220")
        try await nothing("voltar com calma ao centro", "andar \(-stroke) 0 800")
        try await decides(.reject, "ponteiro para a esquerda", "andar \(-stroke) 0 220")
        try await nothing("voltar com calma ao centro", "andar \(stroke) 0 800")
        try await nothing("ir até a tira de miniaturas e voltar", "andar 60 \(toStrip) 350", "andar -60 \(-toStrip) 500")
        try await nothing("ir até Pronto e voltar", "andar \(toButton.x) \(-toButton.y) 450", "andar \(-toButton.x) \(toButton.y) 600")
        await hands.place(CGPoint(x: stage.maxX - 12, y: center.y))
        try await nothing("entrar pela direita", "andar -400 0 300")
        await hands.place(center)

        // O lado depende da rolagem natural, que o programa do CI não imita:
        // vale que cada lado decida uma coisa.
        await hands.move("dedos 170 0 200")
        for _ in 0..<100 where decisions()[current] == nil { await pause(20) }
        let side = decisions()[current]
        expected[current] = side
        current += 1
        await pause(600)
        try check(side != nil && decisions() == expected, "dois dedos para um lado: as decisões são \(shown(decisions()))")
        try await decides(side == .keep ? .reject : .keep, "dois dedos para o outro lado", "dedos -170 0 200")
        try await nothing("dois dedos que mal andam", "dedos 40 0 120")
        try await nothing("dois dedos para cima", "dedos 0 -60 150")
        current += 1
        try await nothing("a roda do mouse", "roda -1")
        current += 1

        note("revisão arrastando")
        try await decides(.keep, "arrastar para a direita", "arrastar 240 0 350 3000")
        try await nothing("voltar depressa para pegar a próxima foto", "andar -240 0 280")
        try await decides(.reject, "ponteiro para a esquerda, depois de arrastar", "andar \(-stroke) 0 220")
        note("gestos da revisão: certos, \(shown(decisions()))")
    }
}
#endif
