import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// "Prévia": as melhores fotos do evento, espalhadas pelos momentos, para
/// mostrar logo. Dá para trocar uma por outra do mesmo momento, tirar, e pedir
/// mais ou menos. No fim, elas viram os destaques.
struct PicksSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession
    /// Depois de marcar: mostra só elas na grade.
    let onDone: () -> Void

    @State private var count = 0
    @State private var picks = EventPicks()
    /// As que você já tinha escolhido, ou pôs no lugar de outra.
    @State private var fixed: [String] = []
    @State private var removed: Set<String> = []
    @State private var isReady = false

    /// O que muda a escolha.
    private struct Request: Equatable {
        let count: Int
        let fixed: [String]
        let removed: Set<String>
    }

    private var limit: Int { max(1, min(300, session.summary.kept)) }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 12)], spacing: 12) {
                ForEach(picks.ids, id: \.self) { id in
                    PickCell(
                        thumbnail: model.place.thumbnails(for: session.id).file(id + ".jpg"),
                        folder: model.place.thumbnails(for: session.id),
                        name: (id as NSString).deletingPathExtension,
                        time: session.photos.first { $0.id == id }?.takenAt,
                        alternatives: { EventPicks.alternatives(to: id, from: session.photos, without: Set(picks.ids).union(removed)) },
                        onSwap: { swap(id, for: $0) },
                        onRemove: { remove(id) }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            .padding(20)
        }
        .safeAreaBar(edge: .top, spacing: 0) { header }
        .safeAreaBar(edge: .bottom, spacing: 0) { footer }
        .overlay {
            if !isReady { ProgressView("Escolhendo as melhores…") }
        }
        .frame(width: 820, height: ScreenRoom.sheet(720))
        .onAppear {
            guard count == 0 else { return }
            // As que você mesmo marcou como destaque já entram.
            fixed = session.photos.filter { $0.highlight == true && $0.verdict == .keep }.map(\.id)
            count = min(limit, max(fixed.count, AppModel.suggestedPicks(kept: session.summary.kept, kind: session.eventKind)))
        }
        .task(id: Request(count: count, fixed: fixed, removed: removed)) {
            guard count > 0 else { return }
            let chosen = await model.choosePicks(count, in: session.id, keeping: fixed, without: removed)
            guard !Task.isCancelled else { return }
            withAnimation(isReady ? .smooth(duration: 0.3) : nil) { picks = chosen }
            isReady = true
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(picks.ids.count)))
                Text("Uma de cada momento, pelas melhores notas. Troque ou tire as que quiser.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                step("Menos fotos", symbol: "minus", by: -1)
                    .disabled(count <= 1)
                Text(Format.number(count))
                    .font(.headline)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(count)))
                    .frame(minWidth: 34)
                step("Mais fotos", symbol: "plus", by: 1)
                    .disabled(count >= limit)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .buttonRepeatBehavior(.enabled)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Quantas fotos")
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Cancelar", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Marcar como Destaques") {
                model.setHighlights(picks.ids, in: session.id)
                dismiss()
                onDone()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(picks.ids.isEmpty)
            .help("No Lightroom, elas ficam com 2 estrelas, e as outras mantidas com 1")
        }
        .sheetFooter(top: 14)
    }

    /// Os dois botões do mesmo tamanho, mesmo com o "−" mais baixo que o "+".
    private func step(_ title: LocalizedStringKey, symbol: String, by offset: Int) -> some View {
        Button { change(offset) } label: {
            Label { Text(title) } icon: { Image(systemName: symbol).frame(width: 14, height: 16) }
        }
    }

    /// "30 fotos, de 23 momentos"
    private var title: String {
        guard isReady else { return tr("Prévia") }
        return tr("\(Format.photos(picks.ids.count)), de \(Format.moments(picks.moments))")
    }

    private func change(_ step: Int) {
        // As escolhidas por você saem por último, uma a uma.
        count = min(limit, max(1, count + step))
        if fixed.count > count { fixed.removeLast(fixed.count - count) }
    }

    private func swap(_ id: String, for other: String) {
        fixed.removeAll { $0 == id }
        fixed.append(other)
        removed.insert(id)
        removed.remove(other)
    }

    private func remove(_ id: String) {
        fixed.removeAll { $0 == id }
        removed.insert(id)
        count = max(1, count - 1)
    }
}

/// Uma foto da prévia. Com o mouse em cima, dá para trocar ou tirar.
private struct PickCell: View {
    let thumbnail: URL
    let folder: URL
    let name: String
    let time: Date?
    let alternatives: () -> [String]
    let onSwap: (String) -> Void
    let onRemove: () -> Void

    @State private var isHovered = false
    @State private var choices: [String] = []
    @State private var showsChoices = false

    var body: some View {
        Color.clear
            .aspectRatio(3 / 2, contentMode: .fit)
            .overlay { ThumbnailImage(url: thumbnail) }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if let time {
                    Text(Format.time(time))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(7)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isHovered || showsChoices {
                    HStack(spacing: 6) {
                        Button("Trocar por outra deste momento", systemImage: "arrow.2.squarepath", action: showChoices)
                            .help("Trocar por outra deste momento")
                            .popover(isPresented: $showsChoices, arrowEdge: .bottom) { chooser }
                        Button("Tirar da prévia", systemImage: "xmark", action: onRemove)
                            .help("Tirar da prévia")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.small)
                    .padding(6)
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
            .contextMenu {
                Button("Trocar por Outra Deste Momento", systemImage: "arrow.2.squarepath", action: showChoices)
                Button("Tirar da Prévia", systemImage: "xmark", action: onRemove)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityAddTraits(.isImage)
            .accessibilityActions {
                Button("Trocar por outra deste momento", action: showChoices)
                Button("Tirar da prévia", action: onRemove)
            }
    }

    private func showChoices() {
        choices = alternatives()
        showsChoices = true
    }

    private var chooser: some View {
        Group {
            if choices.isEmpty {
                Text("Não há outra foto mantida deste momento.")
                    .foregroundStyle(.secondary)
                    .padding(16)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(132), spacing: 8), count: min(3, choices.count)), spacing: 8) {
                    ForEach(choices, id: \.self) { id in
                        Button {
                            showsChoices = false
                            onSwap(id)
                        } label: {
                            Color.clear
                                .aspectRatio(3 / 2, contentMode: .fit)
                                .overlay { ThumbnailImage(url: folder.file(id + ".jpg")) }
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel((id as NSString).deletingPathExtension)
                    }
                }
                .padding(12)
            }
        }
    }
}
