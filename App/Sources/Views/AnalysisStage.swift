import PhotoEditorCore
import SwiftUI

/// Tela que ocupa o conteúdo enquanto o evento é copiado e analisado.
/// Mostra o que está acontecendo de verdade, foto a foto, com transições
/// suaves. O brilho HDR em volta da janela é desenhado à parte (`EDRGlow`).
struct AnalysisStage: View {
    let eventName: String
    let progress: JobProgress
    let live: LiveAnalysis
    var onCancel: () -> Void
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
            // Cancelar / Revisar Fotos sempre à vista.
            footer
                .padding(.top, 10)
                .padding(.bottom, 20)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: isDone)
    }

    // MARK: - Partes

    private var header: some View {
        VStack(spacing: 6) {
            Label(isDone ? "Pronto" : progress.phaseName, systemImage: phaseSymbol)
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
        case .deciding: return "square.stack.3d.up"
        case .writing: return "square.and.pencil"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "xmark.circle"
        }
    }

    private var counter: some View {
        VStack(spacing: 2) {
            Text("\(progress.completed)")
                .font(.system(size: 64, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(progress.completed)))
                .animation(reduceMotion ? nil : .snappy, value: progress.completed)
            Text(counterCaption)
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }

    private var counterCaption: String {
        switch progress.phase {
        case .copying: return "de \(Format.photos(progress.total)) copiadas"
        case .analyzing: return "de \(Format.photos(progress.total)) analisadas"
        case .writing: return "de \(Format.photos(progress.total)) com ajustes gravados"
        case .refining: return "de \(Format.photos(progress.total)) de rajadas conferidas"
        case .deciding: return "fotos analisadas"
        default: return "fotos"
        }
    }

    private var progressBar: some View {
        VStack(spacing: 8) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.fill.tertiary)
                    Capsule()
                        .fill(LinearGradient(colors: [Color.orange, Color.pink, Color.purple, Color.blue], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, geometry.size.width * progress.fraction))
                        .animation(.smooth, value: progress.fraction)
                }
            }
            .frame(height: 8)
            .frame(maxWidth: 520)
            HStack(spacing: 6) {
                if let remaining = progress.remainingSeconds {
                    Text(Format.duration(remaining))
                }
                if progress.phase == .analyzing, live.rate > 0.2 {
                    Text("·")
                    Text("\(Format.decimal(live.rate, digits: 1)) fotos/s")
                } else if progress.phase == .copying, let speed = live.copySpeed {
                    Text("·")
                    Text(Format.speed(speed))
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
    }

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
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .push(from: .bottom).combined(with: .opacity),
                    removal: .push(from: .bottom).combined(with: .opacity)
                ))
            }
        }
        .frame(height: 32)
        .frame(maxWidth: .infinity)
        .clipped()
        .animation(.smooth(duration: 0.45), value: live.line?.id)
    }

    private func color(for tone: ActivityLine.Tone) -> Color {
        switch tone {
        case .neutral: return .primary
        case .positive: return .green
        case .attention: return .orange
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
                        StatChip(symbol: "person.2", value: live.faces, label: "rostos")
                        StatChip(symbol: "camera.metering.unknown", value: live.likelyBlurry, label: "parecem tremidas")
                        if live.monochrome > 0 {
                            StatChip(symbol: "circle.lefthalf.filled", value: live.monochrome, label: "em P&B")
                        }
                        if live.suggestions > 0 {
                            StatChip(symbol: "rectangle.2.swap", value: live.suggestions, label: "com sugestão")
                        }
                    }
                    if live.denoise > 0 || live.exampleCount > 0 {
                        HStack(spacing: 10) {
                            if live.denoise > 0 {
                                StatChip(symbol: "wand.and.sparkles", value: live.denoise, label: "Denoise sugerido")
                            }
                            if live.exampleCount > 0 {
                                StatChip(symbol: "sparkles", value: live.exampleCount, label: "fotos suas de referência")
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
                                Circle().fill(.orange).frame(width: 8, height: 8).padding(5)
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

    private var doneSummary: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(.green)
                .symbolEffect(.bounce, value: isDone)
            if let summary = live.summary {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        StatChip(symbol: "checkmark.circle", value: summary.kept, label: "mantidas")
                        StatChip(symbol: "xmark.circle", value: summary.rejected, label: "rejeitadas")
                        if summary.sequences > 0 {
                            StatChip(symbol: "square.on.square", value: summary.sequences, label: "sequências")
                        }
                    }
                    if summary.monochrome > 0 || summary.suggestions > 0 || summary.denoiseSuggested > 0 {
                        HStack(spacing: 10) {
                            if summary.monochrome > 0 {
                                StatChip(symbol: "circle.lefthalf.filled", value: summary.monochrome, label: "em P&B")
                            }
                            if summary.suggestions > 0 {
                                StatChip(symbol: "rectangle.2.swap", value: summary.suggestions, label: "com sugestão")
                            }
                            if summary.denoiseSuggested > 0 {
                                StatChip(symbol: "wand.and.sparkles", value: summary.denoiseSuggested, label: "Denoise sugerido")
                            }
                        }
                    }
                }
            }
            Text("Preset, ajustes e marcações já estão nos arquivos XMP.")
                .foregroundStyle(.secondary)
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
                Button("Revisar Fotos", action: onReview)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.extraLarge)
        } else {
            Button("Cancelar", action: onCancel)
                .buttonStyle(.glass)
                .controlSize(.large)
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
            Text("\(value)")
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
