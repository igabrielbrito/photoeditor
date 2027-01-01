import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// Tela que ocupa o conteúdo enquanto o evento é copiado e analisado.
/// Mostra o que está acontecendo de verdade, foto a foto, uma coisa por vez.
/// O brilho HDR em volta da janela é desenhado à parte (`EDRGlow`).
struct AnalysisStage: View {
    let eventName: String
    let progress: JobProgress
    let live: LiveAnalysis
    /// Fotos prontas que você ainda não revisou.
    let toReview: Int
    /// A seleção está pronta e espera você conferir e mandar editar.
    var isChoosing = false
    var onPause: () -> Void
    var onShowPhotos: () -> Void
    var onReview: () -> Void
    var onOpenLightroom: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDone: Bool { progress.phase == .done }

    var body: some View {
        VStack(spacing: 0) {
            // Rolável quando a janela é baixa: a tela de análise não impõe
            // altura mínima à janela (o que fazia o AppKit entrar em ciclo de layout).
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 22) {
                        Spacer(minLength: 8)
                        header
                        if isDone {
                            doneSummary
                        } else {
                            counter
                            progressBar
                            statusLine
                            statistics
                        }
                        mosaic
                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, 40)
                    .padding(.top, 16)
                    .frame(maxWidth: 860)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            // Pausar / Revisar sempre à vista.
            footer
                .padding(.top, 10)
                .padding(.bottom, 20)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: isDone)
    }

    // MARK: - Partes

    private var header: some View {
        VStack(spacing: 6) {
            Label(progress.phaseName, systemImage: phaseSymbol)
                .font(.headline)
                .foregroundStyle(isDone ? AnyShapeStyle(Color.green) : AnyShapeStyle(.tint))
                .symbolEffect(.pulse, isActive: !isDone && !reduceMotion)
                .contentTransition(.symbolEffect(.replace))
            Text(eventName)
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
    }

    private var phaseSymbol: String {
        switch progress.phase {
        case .scanning: return "magnifyingglass"
        case .copying: return "sdcard"
        case .analyzing: return "sparkle.magnifyingglass"
        case .refining: return "scope"
        case .editing: return "wand.and.stars"
        case .deciding: return "square.stack.3d.up"
        case .writing: return "square.and.pencil"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    @ViewBuilder
    private var counter: some View {
        if let counter = live.counter(progress) {
            VStack(spacing: 2) {
                Text(Format.number(counter.number))
                    .font(.system(size: 64, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(counter.number)))
                    .animation(reduceMotion ? nil : .snappy, value: counter.number)
                Text(counter.caption)
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text("Procurando as fotos…")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }

    private var progressBar: some View {
        VStack(spacing: 8) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.fill.tertiary)
                    Capsule()
                        .fill(LinearGradient(colors: [Color.orange, Color.pink, Color.purple, Color.blue], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, geometry.size.width * progress.barFraction))
                        .animation(.smooth, value: progress.barFraction)
                }
            }
            .frame(height: 8)
            .frame(maxWidth: 520)
            .accessibilityElement()
            .accessibilityLabel("Andamento")
            .accessibilityValue(Format.percent(progress.barFraction))
            Text(pace ?? " ")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    /// "cerca de 3 min · 4,2 fotos/s"
    private var pace: String? {
        var parts: [String] = []
        if let remaining = progress.remainingSeconds() { parts.append(Format.duration(remaining)) }
        if progress.phase == .analyzing, live.rate > 0.2 {
            parts.append(tr("\(Format.decimal(live.rate, digits: 1)) fotos/s"))
        } else if progress.phase == .copying, let speed = live.copySpeed {
            parts.append(Format.speed(speed))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Uma linha por vez: a antiga some antes de a nova aparecer.
    private var statusLine: some View {
        ZStack {
            if let line = live.line {
                Label {
                    Text(line.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    Image(systemName: line.symbol)
                }
                .font(.title3)
                .foregroundStyle(color(for: line.tone))
                .id(line.id)
                .transition(.asymmetric(
                    insertion: .opacity.animation(.easeIn(duration: 0.25).delay(0.2)),
                    removal: .opacity.animation(.easeOut(duration: 0.18))
                ))
            }
        }
        .frame(height: 32)
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.2), value: live.line?.id)
    }

    private func color(for tone: ActivityLine.Tone) -> Color {
        switch tone {
        case .neutral, .positive: return .primary
        case .attention: return .warningText
        }
    }

    @ViewBuilder
    private var statistics: some View {
        if live.analyzed > 0 {
            VStack(spacing: 14) {
                // Duas linhas fixas (e não um layout que quebra sozinho): o
                // tamanho mínimo fica previsível para a janela.
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        StatChip(symbol: "person.2", value: live.faces, label: live.faces == 1 ? tr("rosto") : tr("rostos"))
                        StatChip(symbol: "camera.metering.unknown", value: live.likelyBlurry, label: live.likelyBlurry == 1 ? tr("parece tremida") : tr("parecem tremidas"))
                        if live.monochrome > 0 {
                            StatChip(symbol: "circle.lefthalf.filled", value: live.monochrome, label: tr("em P&B"))
                        }
                        if live.suggestions > 0 {
                            StatChip(symbol: "rectangle.2.swap", value: live.suggestions, label: tr("com outra versão"))
                        }
                    }
                    if live.denoise > 0 || live.exampleCount > 0 {
                        HStack(spacing: 10) {
                            if live.denoise > 0 {
                                StatChip(symbol: "wand.and.sparkles", value: live.denoise, label: tr("Denoise sugerido"))
                            }
                            if live.exampleCount > 0 {
                                StatChip(symbol: "sparkles", value: live.exampleCount, label: tr("fotos suas de referência"))
                            }
                        }
                    }
                }
                if !live.presetShares.isEmpty {
                    PresetShareBar(shares: live.presetShares)
                        .frame(maxWidth: 560)
                }
            }
            .transition(.opacity)
        }
    }

    /// Faixa de miniaturas: as fotos novas entram pela direita e as antigas
    /// saem pela esquerda, sempre na mesma altura.
    private var mosaic: some View {
        GeometryReader { geometry in
            let size: CGFloat = 64
            let spacing: CGFloat = 8
            let capacity = max(1, Int((geometry.size.width + spacing) / (size + spacing)))
            let items = Array(live.recent.suffix(capacity))
            HStack(spacing: spacing) {
                ForEach(items) { photo in
                    Color.clear
                        .frame(width: size, height: size)
                        .overlay { ThumbnailImage(url: photo.thumbnail, contentMode: .fill) }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            if photo.flagged {
                                // Pode estar desfocada ou estourada (ainda sem decisão).
                                Image(systemName: "exclamationmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.black, .orange)
                                    .padding(4)
                            }
                        }
                        .opacity(photo.flagged ? 0.55 : 1)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity).combined(with: .scale(scale: 0.7)),
                            removal: .move(edge: .leading).combined(with: .opacity)
                        ))
                }
            }
            .frame(width: geometry.size.width, height: size, alignment: .trailing)
            .mask(
                LinearGradient(
                    stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2), .init(color: .black, location: 1)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.85), value: items.map(\.id))
        }
        .frame(height: 64)
        .frame(maxWidth: 760)
        .accessibilityHidden(true)
    }

    // MARK: - Pronto

    /// Quantas ficaram, quantas não abriram e por quê.
    private var doneSummary: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(.green)
                .symbolEffect(.bounce, value: isDone)
                .accessibilityHidden(true)
            if let summary = live.summary {
                Text(isChoosing ? "\(Format.photos(summary.kept)) na seleção" : "\(Format.kept(summary.kept)) e \(Format.rejected(summary.rejected))")
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                HStack(spacing: 10) {
                    if summary.sequences > 0 {
                        StatChip(symbol: "square.on.square", value: summary.sequences, label: summary.sequences == 1 ? tr("sequência") : tr("sequências"))
                    }
                    if summary.monochrome > 0 {
                        StatChip(symbol: "circle.lefthalf.filled", value: summary.monochrome, label: tr("em P&B"))
                    }
                    if summary.suggestions > 0 {
                        StatChip(symbol: "rectangle.2.swap", value: summary.suggestions, label: tr("com outra versão"))
                    }
                    if summary.denoiseSuggested > 0 {
                        StatChip(symbol: "wand.and.sparkles", value: summary.denoiseSuggested, label: tr("Denoise sugerido"))
                    }
                }
                if let failures = summary.failureText {
                    Label(failures, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.warningText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 560)
                }
            }
            Text("Os ajustes e as estrelas já estão ao lado das fotos, prontos para o Lightroom.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    @ViewBuilder
    private var footer: some View {
        if isDone {
            HStack(spacing: 12) {
                if let onOpenLightroom {
                    Button("Abrir no Lightroom", systemImage: "arrow.up.forward.app", action: onOpenLightroom)
                        .buttonStyle(.glass)
                }
                if isChoosing {
                    Button("Ver a Seleção", systemImage: "rectangle.3.group", action: onShowPhotos)
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                } else if toReview > 0 {
                    Button("Ver as Fotos", action: onShowPhotos)
                        .buttonStyle(.glass)
                    Button("Revisar \(Format.number(toReview))", systemImage: "rectangle.stack", action: onReview)
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Ver as Fotos", action: onShowPhotos)
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.extraLarge)
        } else {
            Button("Pausar", systemImage: "pause.fill", action: onPause)
                .buttonStyle(.glass)
                .controlSize(.large)
                .help("O que já foi feito fica salvo, e dá para continuar depois")
        }
    }
}

private struct StatChip: View {
    let symbol: String
    let value: Int
    let label: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(Format.number(value))
                .fontWeight(.semibold)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(value)))
                .animation(.snappy, value: value)
            Text(label)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(.fill.quinary, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// Distribuição dos presets escolhidos até agora.
private struct PresetShareBar: View {
    let shares: [(name: String, share: Double)]

    private static let colors: [Color] = [.orange, .pink, .purple, .blue]

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geometry in
                HStack(spacing: 3) {
                    ForEach(Array(shares.enumerated()), id: \.offset) { index, item in
                        Capsule()
                            .fill(Self.colors[index % Self.colors.count].gradient)
                            .frame(width: max(6, (geometry.size.width - CGFloat(shares.count - 1) * 3) * item.share))
                    }
                }
                .animation(.smooth, value: shares.map(\.share))
            }
            .frame(height: 6)
            .accessibilityHidden(true)
            HStack(spacing: 14) {
                ForEach(Array(shares.enumerated()), id: \.offset) { index, item in
                    HStack(spacing: 5) {
                        Circle().fill(Self.colors[index % Self.colors.count]).frame(width: 7, height: 7)
                        Text(item.name).lineLimit(1)
                        Text(Format.percent(item.share)).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            .font(.caption)
        }
    }
}
