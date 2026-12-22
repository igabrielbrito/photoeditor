// As mãos dos testes do CI: mexe no ponteiro, na roda e no trackpad do Mac como
// uma pessoa faria (um app não pode fazer isso sozinho). O app escreve os
// pedidos em ordens.txt, um por linha (App/Sources/Support/TestHands.swift), e
// este programa anota em feito.txt quantos já fez.
//
//   ir X Y              põe o ponteiro no ponto, contado do canto de cima da tela
//   andar DX DY MS      move o ponteiro, acelerando e freando como a mão
//   arrastar DX DY MS   o mesmo, com o botão apertado (um quarto número: quanto
//                       tempo segura a foto antes de soltar)
//   dedos DX DY MS      desliza dois dedos no trackpad
//   roda N              gira a roda do mouse
//
// Uso: maos <pasta>

import CoreGraphics
import Foundation

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let orders = folder.appendingPathComponent("ordens.txt")
let source = CGEventSource(stateID: .hidSystemState)
var position = CGPoint.zero

func report(_ text: String) {
    try? text.write(to: folder.appendingPathComponent("feito.txt"), atomically: true, encoding: .utf8)
}

func mouse(_ type: CGEventType, at point: CGPoint) {
    CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    position = point
}

/// Passos de 1/120 s. `step` recebe quanto do caminho já foi feito (0 a 1).
func glide(_ milliseconds: Double, _ step: (Double) -> Void) {
    let count = max(2, Int(milliseconds * 0.12)), start = DispatchTime.now().uptimeNanoseconds
    for index in 1...count {
        let due = start + UInt64(Double(index) / 120 * 1_000_000_000), now = DispatchTime.now().uptimeNanoseconds
        if due > now { usleep(UInt32((due - now) / 1000)) }
        let u = Double(index) / Double(count)
        step(u * u * (3 - 2 * u))
    }
}

func path(_ type: CGEventType, _ dx: Double, _ dy: Double, _ milliseconds: Double) {
    let from = position
    glide(milliseconds) { mouse(type, at: CGPoint(x: from.x + dx * $0, y: from.y + dy * $0)) }
}

/// As fases são as do trackpad: 1 começou, 2 andou, 4 soltou.
func fingers(_ dx: Int32, _ dy: Int32, phase: Int64) {
    guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return }
    event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
    event.post(tap: .cghidEventTap)
}

func run(_ line: String) {
    let words = line.split(separator: " "), numbers = words.dropFirst().compactMap { Double($0) }
    switch (words.first ?? "", numbers.count) {
    case ("ir", 2):
        mouse(.mouseMoved, at: CGPoint(x: numbers[0], y: numbers[1]))
    case ("andar", 3):
        path(.mouseMoved, numbers[0], numbers[1], numbers[2])
    case ("arrastar", 3), ("arrastar", 4):
        mouse(.leftMouseDown, at: position)
        usleep(60_000)
        path(.leftMouseDragged, numbers[0], numbers[1], numbers[2])
        usleep(UInt32(1000 * (numbers.count > 3 ? numbers[3] : 30)))
        mouse(.leftMouseUp, at: position)
    case ("dedos", 3):
        var sent = (x: 0.0, y: 0.0)
        fingers(0, 0, phase: 1)
        glide(numbers[2]) { part in
            let x = (numbers[0] * part).rounded(), y = (numbers[1] * part).rounded()
            fingers(Int32(x - sent.x), Int32(y - sent.y), phase: 2)
            sent = (x, y)
        }
        fingers(0, 0, phase: 4)
    case ("roda", 1):
        CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1, wheel1: Int32(numbers[0]), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
    default:
        print("não entendi: \(line)")
    }
}

// O macOS só deixa mexer no ponteiro quem tem permissão: confere mexendo.
for corner in [CGPoint(x: 120, y: 3), CGPoint(x: 160, y: 3)] {
    mouse(.mouseMoved, at: corner)
    usleep(200_000)
    guard let now = CGEvent(source: nil)?.location, abs(now.x - corner.x) < 2 else {
        report("sem permissão")
        exit(0)
    }
}
report("0")
var done = 0
while true {
    let text = (try? String(contentsOf: orders, encoding: .utf8)) ?? ""
    for line in text.components(separatedBy: "\n").dropLast().dropFirst(done) {
        run(line)
        done += 1
        report("\(done)")
    }
    usleep(5000)
}
