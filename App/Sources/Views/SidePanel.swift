import PhotoEditorModel
import SwiftUI

extension View {
    /// Uma coluna à direita do conteúdo, que aparece, some e muda de largura
    /// quando se arrasta a borda.
    ///
    /// É do app, e não o `.inspector` do sistema: no macOS 27, ele e a barra
    /// lateral disputam espaço sem parar na mesma janela, e o macOS fecha o app.
    /// Aqui a largura é um número, que não depende do que as colunas mostram.
    func sidePanel(isShown: Bool, @ViewBuilder content: () -> some View) -> some View {
        modifier(SidePanel(isShown: isShown, panel: content()))
    }
}

struct SidePanel<Panel: View>: ViewModifier {
    let isShown: Bool
    let panel: Panel
    @AppStorage(PanelWidth.key) private var savedWidth = PanelWidth.normal

    func body(content: Content) -> some View {
        HStack(spacing: 0) {
            content
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            if isShown {
                HStack(spacing: 0) {
                    PanelEdge(width: $savedWidth)
                    panel
                        .scrollContentBackground(.hidden)
                        .frame(width: PanelWidth.valid(savedWidth))
                        .frame(maxHeight: .infinity)
                }
                .background(.quinary, ignoresSafeAreaEdges: .all)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Painel")
                .transition(.move(edge: .trailing))
            }
        }
        .animation(.smooth(duration: 0.3), value: isShown)
    }
}

/// A largura do painel, que vale para todos os eventos.
enum PanelWidth {
    static let key = "panelWidth"
    static let normal = 300.0

    static func valid(_ width: Double) -> Double {
        min(max(width, Columns.panel.lowerBound), Columns.panel.upperBound)
    }
}

/// A linha entre as fotos e o painel, que se arrasta para mudar a largura.
private struct PanelEdge: View {
    @Binding var width: Double
    /// A largura quando o arraste começou.
    @State private var start: Double?

    var body: some View {
        Divider()
            .ignoresSafeArea()
            .overlay {
                Color.clear
                    .frame(width: 10)
                    .contentShape(.rect)
                    .pointerStyle(.columnResize)
                    .gesture(drag)
                    .onTapGesture(count: 2) { width = PanelWidth.normal }
                    .accessibilityElement()
                    .accessibilityLabel("Largura do painel")
                    .accessibilityValue("\(Int(PanelWidth.valid(width))) pontos")
                    .accessibilityAdjustableAction { direction in
                        width = PanelWidth.valid(PanelWidth.valid(width) + (direction == .increment ? 20 : -20))
                    }
            }
            // Por cima do painel: a área de arrastar passa um pouco da linha.
            .zIndex(1)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { drag in
                let from = start ?? PanelWidth.valid(width)
                start = from
                width = PanelWidth.valid(from - drag.translation.width)
            }
            .onEnded { _ in start = nil }
    }
}

/// "Mostrar Painel", no menu Visualizar (⌃⌘I, como nos apps da Apple).
struct PanelButton: View {
    let model: AppModel
    let screen: EventScreen?
    @AppStorage(EventScreen.panelKey) private var showsPanel = true

    var body: some View {
        Button(showsPanel ? "Esconder Painel" : "Mostrar Painel", systemImage: "sidebar.right") { showsPanel.toggle() }
            .keyboardShortcut("i", modifiers: [.command, .control])
            .disabled(screen.map { model.showsAnalysis(of: $0.sessionID) } ?? true)
    }
}

extension AppModel {
    /// A tela de análise ocupa o lugar das fotos (durante a importação e logo
    /// depois dela).
    func showsAnalysis(of session: UUID) -> Bool {
        guard let progress = jobs[session] else { return false }
        return progress.isRunning || progress.phase == .done
    }
}
