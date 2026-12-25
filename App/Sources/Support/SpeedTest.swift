#if DEMO
import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// `--speed-test <arquivo>`, com `--photos 3000`: usa um evento enorme como
/// numa revisão de verdade e anota por quanto tempo a janela demorou a atender
/// em cada coisa. O CI mostra os números (`scripts/velocidade.sh`). Com
/// `--samples <pasta>`, guarda também onde o tempo foi gasto em cada medida.
@MainActor
enum SpeedTest {
    static func startIfRequested() {
        guard let path = AppInfo.argument("--speed-test") else { return }
        _ = FileManager.default.createFile(atPath: path, contents: nil)
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        Task {
            await run { file.write(Data(($0 + "\n").utf8)) }
            exit(0)
        }
    }

    private static let pulse = Pulse()

    private static func run(_ note: @escaping (String) -> Void) async {
        let model = AppModel.shared
        await wait(4000)
        guard let id = model.sessions.max(by: { $0.summary.photos < $1.summary.photos })?.id,
              let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && $0.frame.width > 300 }) else {
            return note("nenhum evento")
        }
        note(Format.photos(model.session(id)?.summary.photos ?? 0))

        /// Faz uma coisa e mede quanto a janela demorou a responder, até um tempo depois dela.
        func measure(_ name: String, then rest: Int = 1200, _ action: () async -> Void) async {
            let sampler = await startSampler(name)
            _ = pulse.take()
            await action()
            await wait(rest)
            let waits = pulse.take().sorted(), slow = waits.filter { $0 > 50 }
            var line = "\(name): \(Int((waits.last ?? 0).rounded())) ms no pior momento"
            if !slow.isEmpty {
                let total = Int(slow.reduce(0, +))
                line += ", \(slow.count) \(slow.count == 1 ? "vez" : "vezes") acima de 50 ms (\(total) ms ao todo)"
            }
            if !waits.isEmpty { line += "; em 95% das vezes, até \(Format.decimal(waits[waits.count * 95 / 100], digits: 1)) ms" }
            note(line)
            while sampler?.isRunning == true { await wait(100) }
        }

        /// As que já têm uma decisão sua: prova que as teclas chegaram à tela.
        func decided() -> Int { model.session(id)?.photos.filter { $0.override != nil }.count ?? 0 }

        await measure("parado") {}
        await measure("abrir o evento", then: 2500) { model.selection = .session(id) }
        var rolled = false
        await measure("rolar as fotos") { rolled = await scroll(window) }
        if !rolled { note("não achei as miniaturas para rolar") }
        await timeline(in: window, note) { name, action in await measure(name, action) }
        await measure("mostrar só as rejeitadas") { EventScreen.current?.filter.show = .rejected }
        await measure("mostrar todas") { EventScreen.current?.filter.show = .all }
        // Daqui em diante, fotos que ninguém revisou: cada tecla é uma decisão nova.
        if let first = model.session(id)?.photos.first(where: { $0.override == nil }) { EventScreen.current?.selection.select(first.id) }
        await wait(600)
        await measure("andar pelas miniaturas") { await press(["\u{F703}"], times: 30, every: 60, in: window) }
        var before = decided()
        await measure("decidir nas miniaturas") { await press(["p", "x"], times: 20, every: 120, in: window) }
        note("  \(decided() - before) de 20 teclas decidiram")
        let ids = (model.session(id)?.photos ?? []).prefix(1000).map(\.id)
        await measure("rejeitar 1.000 de uma vez") { model.setVerdict(.reject, for: ids, in: id) }
        await measure("desfazer") { _ = await model.undoNow() }
        await measure("mudar a seleção do evento", then: 3000) {
            guard let session = model.session(id) else { return }
            var settings = model.cullingSettings(for: session)
            settings.duplicates = settings.duplicates == .reject ? .flag : .reject
            model.applyCulling(settings, to: id)
        }
        await measure("abrir a revisão", then: 2500) {
            UserDefaults.standard.set(true, forKey: "reviewShortcutsShown")
            model.requestReview(id, scope: .remaining)
            MainWindow.review?(id)
        }
        if let review = NSApp.windows.first(where: { $0.isReview && $0.isVisible }) {
            review.makeKeyAndOrderFront(nil)
            before = decided()
            await measure("decidir na revisão") { await press(["\u{F703}", "\u{F702}"], times: 40, every: 120, in: review) }
            note("  \(decided() - before) de 40 teclas decidiram")
            if let hands = await TestHands() {
                let stage = TestHands.stage(of: review)
                await hands.place(CGPoint(x: stage.midX, y: stage.midY))
                await measure("mexer o mouse na foto", then: 300) {
                    for _ in 0..<3 { await hands.move("andar 90 20 500", "andar -90 -20 500") }
                }
                await measure("arrastar a foto e pôr de volta") { await hands.move("arrastar 80 0 700", "arrastar -80 0 700") }
            } else {
                note("sem quem mexa no ponteiro")
            }
            await measure("fechar a revisão") { review.close() }
        } else {
            note("a revisão não abriu")
        }
        await measure("sair do evento") { model.selection = .home }
        await measure("abrir de novo", then: 2500) { model.selection = .session(id) }
        note("fim")
    }

    /// A linha do tempo: ir para um lugar dela precisa pôr aquelas fotos à vista,
    /// e passar o mouse por cima não pode travar.
    private static func timeline(in window: NSWindow, _ note: (String) -> Void, _ measure: (String, () async -> Void) async -> Void) async {
        guard let screen = EventScreen.current, let content = window.contentView else { return }
        let scroll = screen.scroll, count = screen.order.count
        var missed: [String] = []
        /// "81 a 86"
        func shown() -> String { "\(Int(scroll.visible.lowerBound)) a \(Int(scroll.visible.upperBound))" }
        /// "1100×1000 em 40,25"
        func place() -> String { "\(Int(window.frame.width))×\(Int(window.frame.height)) em \(Int(window.frame.minX)),\(Int(window.frame.minY))" }
        await measure("andar pela linha do tempo") {
            for part in [0.5, 0.02, 0.97, 0.31, 0.74, 0] {
                let photo = Double(count) * part
                scroll.center(photo)
                await wait(700)
                if !(scroll.visible.lowerBound - 1...scroll.visible.upperBound + 1).contains(photo) {
                    missed.append("\(Int(photo)) (à vista: \(shown()))")
                }
            }
        }
        note(missed.isEmpty ? "  a grade mostrou as fotos certas" : "  ::warning::a linha do tempo não levou às fotos \(missed.joined(separator: ", "))")
        // Com as miniaturas maiores (outras colunas), a mesma foto continua no meio.
        let middle = Double(count) * 0.6
        scroll.center(middle)
        await wait(700)
        let columns = scroll.columns
        await measure("aumentar as miniaturas") { ThumbnailZoom.step(3) }
        if scroll.columns == columns {
            note("  ::warning::as colunas não mudaram")
        } else if scroll.visible.contains(middle) {
            note("  de \(columns) para \(scroll.columns) colunas, no mesmo lugar")
        } else {
            note("  ::warning::de \(columns) para \(scroll.columns) colunas, a grade saiu da foto \(Int(middle)) (à vista: \(shown()))")
        }
        ThumbnailZoom.step(-3)
        // Numa máquina lenta, ela leva mais do que isso para parar.
        for _ in 0..<8 where !scroll.visible.contains(middle) { await wait(400) }
        if !scroll.visible.contains(middle) { note("  ::warning::de volta a \(scroll.columns) colunas, a grade saiu da foto \(Int(middle)) (à vista: \(shown()))") }

        func find(_ view: NSView) -> TimelineTouch.Surface? {
            (view as? TimelineTouch.Surface) ?? view.subviews.lazy.compactMap(find).first
        }
        guard let surface = find(content) else { return note("  ::warning::não achei a linha do tempo") }
        guard let hands = await TestHands() else { return }
        let area = window.convertToScreen(surface.convert(surface.bounds, to: nil)), top = NSScreen.screens.first?.frame.maxY ?? 0
        await hands.place(CGPoint(x: area.minX + 30, y: top - area.midY))
        let far = Int(area.width) - 60
        await measure("passar o mouse na linha do tempo") { await hands.move("andar \(far) 0 900", "andar \(-far) 0 900") }
        let before = place()
        // Onde o ponteiro e a grade estavam a cada movimento que chegou, e com
        // quantos milésimos de atraso: explicam quando ela não vai até o fim.
        var path: [String] = [], isReleased = false
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { event in
            path.append("\(Int(event.locationInWindow.x)):\(Int(scroll.visible.lowerBound))+\(Int((ProcessInfo.processInfo.systemUptime - event.timestamp) * 1000))")
            if event.type == .leftMouseUp { isReleased = true }
            return event
        }
        var trace: [String] = []
        let began = ProcessInfo.processInfo.systemUptime
        GridScroll.trace = { trace.append("\(Int((ProcessInfo.processInfo.systemUptime - began) * 1000)) \($0)") }
        ScrollWatch.start { GridScroll.trace?($0) }
        await measure("arrastar na linha do tempo") { await hands.move("arrastar \(far) 0 1200") }
        // Numa máquina ocupada, os movimentos podem chegar depois.
        for _ in 0..<60 where !isReleased { await wait(50) }
        await wait(600)
        monitor.map(NSEvent.removeMonitor)
        GridScroll.trace = nil
        if place() != before { note("  ::warning::arrastar mexeu na janela: de \(before) para \(place())") }
        // A foto da hora em que o ponteiro soltou precisa estar à vista.
        if case let .session(id)? = AppModel.shared.selection, let photos = AppModel.shared.session(id)?.photos, let day = EventTimeline(photos) {
            let photo = day.shownIndex(at: Double(30 + far) / Double(area.width)), start = day.shownIndex(at: 30 / Double(area.width))
            let isRight = (scroll.visible.lowerBound - 2...scroll.visible.upperBound + 2).contains(photo)
            note(isRight ? "  arrastando, a grade foi até a foto certa (\(Int(photo)); à vista: \(shown()))"
                 : "  ::warning::arrastar da foto \(Int(start)) não levou à foto \(Int(photo)) (à vista: \(shown())); janela \(place()), linha do tempo de \(Int(area.minX)) a \(Int(area.maxX)), grade em \(Int(scroll.window.top)) de \(Int(scroll.window.content))")
            if !isRight || AppInfo.argument("--samples") != nil { note("  o ponteiro e a grade, em \(path.count) passos\(isReleased ? "" : ", sem soltar"): \(path.enumerated().filter { $0.offset % 6 == 0 || $0.offset > path.count - 5 }.map(\.element).joined(separator: " "))") }
        }
        (trace.prefix(60) + ["…"] + trace.dropFirst(60).suffix(90)).forEach { note("  > " + $0.replacingOccurrences(of: "\n", with: "\n  >     ")) }
        await hands.move("ir \(Int(area.midX)) 2")
        scroll.center(0)
        await wait(400)
    }

    /// O `sample` do macOS anota, a cada milésimo de segundo, o que a janela está
    /// fazendo. Os tempos medidos saem piores com ele ligado.
    private static func startSampler(_ name: String) async -> Process? {
        guard let folder = AppInfo.argument("--samples") else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        process.arguments = ["\(ProcessInfo.processInfo.processIdentifier)", "5", "1", "-file", "\(folder)/\(name).txt"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // Leva um instante para começar a olhar.
        await wait(700)
        return process
    }

    /// Rola as miniaturas até o meio do evento e volta, como no trackpad.
    private static func scroll(_ window: NSWindow) async -> Bool {
        var scrolls: [NSScrollView] = []
        func visit(_ view: NSView) {
            if let scroll = view as? NSScrollView { scrolls.append(scroll) }
            view.subviews.forEach(visit)
        }
        window.contentView.map(visit)
        guard let grid = scrolls.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else { return false }
        let start = grid.contentView.bounds.origin
        for step in Array(0..<60) + (0..<60).reversed() {
            grid.contentView.scroll(to: NSPoint(x: start.x, y: start.y + Double(step) * 90))
            grid.reflectScrolledClipView(grid.contentView)
            await wait(16)
        }
        return true
    }

    private static func press(_ keys: [String], times: Int, every milliseconds: Int, in window: NSWindow) async {
        for index in 0..<times {
            let key = keys[index % keys.count]
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0) else { continue }
                NSApp.sendEvent(event)
            }
            await wait(milliseconds)
        }
    }

    private static func wait(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }
}

/// Chama a thread da janela o tempo todo e guarda quanto ela demora a atender.
private final class Pulse: @unchecked Sendable {
    private let lock = NSLock()
    private var waits: [Double] = []

    init() {
        let thread = Thread { [weak self] in
            while let self {
                let sent = DispatchTime.now().uptimeNanoseconds
                let answered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async {
                    self.answered(after: Double(DispatchTime.now().uptimeNanoseconds - sent) / 1_000_000)
                    answered.signal()
                }
                answered.wait()
                usleep(2000)
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func answered(after milliseconds: Double) {
        lock.lock()
        waits.append(milliseconds)
        lock.unlock()
    }

    /// As esperas desde a última vez, em milésimos de segundo.
    func take() -> [Double] {
        lock.lock()
        defer {
            waits = []
            lock.unlock()
        }
        return waits
    }
}
#endif
