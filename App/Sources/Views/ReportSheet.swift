import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// "Relatório do Evento": quanto cada fotógrafo fez, quanto foi aproveitado e
/// o que aconteceu com as fotos. A outra parte soma todos os eventos.
struct ReportSheet: View {
    enum Part: Hashable { case event, all }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession
    @State private var part = Demo.reportPart ?? .event
    @State private var report: EventReport?
    /// Muda quando você conclui, revisa ou edita: o relatório conta de novo.
    private struct Source: Equatable {
        let summary: EventSummary
        let clocks: [String: Double]
        let edits: Int?
    }

    var body: some View {
        Group {
            switch part {
            case .event:
                if let report {
                    EventReportForm(session: session, report: report)
                } else {
                    ProgressView("Contando as fotos…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .all:
                AllEventsReport()
            }
        }
        .safeAreaBar(edge: .top, spacing: 0) {
            Picker("Mostrar", selection: $part) {
                Text("Este Evento").tag(Part.event)
                Text("Todos os Eventos").tag(Part.all)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.top, 18)
            .padding(.bottom, 10)
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            HStack {
                Spacer()
                Button("OK") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .sheetFooter(top: 14)
        }
        .frame(width: 640, height: ScreenRoom.sheet(740))
        .onExitCommand { dismiss() }
        .task(id: Source(summary: session.summary, clocks: session.clocks, edits: model.lightroomEdited[session.id]?.count)) {
            report = await model.report(of: session.id)
        }
    }
}

// MARK: - Este evento

private struct EventReportForm: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let report: EventReport

    private var hasSeveral: Bool { report.photographers.count > 1 }

    var body: some View {
        Form {
            Section {
                ReportTotals(report: report)
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.eventName.isEmpty ? tr("Sem nome") : session.eventName)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .textCase(nil)
                .padding(.top, 10)
                .padding(.bottom, 4)
            }

            if !report.photographers.isEmpty {
                Section {
                    ForEach(report.photographers) { person in
                        PhotographerRow(session: session, person: person, most: report.photographers.map(\.photos).max() ?? 1, isAlone: !hasSeveral)
                    }
                } header: {
                    Text(hasSeveral ? "Quem fotografou" : "As fotos")
                } footer: {
                    if hasSeveral { Text("Clique no nome para mudar. Ele vale também para os próximos eventos com a mesma câmera.") }
                }
            }

            if hasSeveral, let timeline = EventTimeline(session.photos) {
                Section("Quem estava em cada momento") {
                    VStack(spacing: 4) {
                        TimelineLanes(timeline: timeline, names: timeline.cameras.map(name))
                        TimelineHours(axis: timeline.axis)
                            .equatable()
                            .frame(height: 13)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Linha do tempo de cada fotógrafo")
                }
            }

            if !report.reasons.isEmpty {
                Section("Por que as rejeitadas saíram") {
                    ForEach(report.reasons.prefix(6)) { item in
                        LabeledContent {
                            Text(Format.number(item.count))
                                .monospacedDigit()
                        } label: {
                            Label(item.reason.pluralLabel, systemImage: item.reason.symbol)
                        }
                    }
                }
            }

            ReportLearning(session: session, report: report)
            ReportEditing(session: session)
            if let timings = session.timings { ReportTime(timings: timings) }
        }
        .formStyle(.grouped)
    }

    /// "20 de dez. de 2026 · das 19:32 às 22:04"
    private var subtitle: String {
        var parts = [Format.shortDay(session.eventDate)]
        if let first = report.first, let last = report.last { parts.append(tr("das \(Format.time(first)) às \(Format.time(last))")) }
        return parts.joined(separator: " · ")
    }

    private func name(_ key: String) -> String {
        session.summary.cameras.first { $0.id == key }.map { model.photographer($0.identity, in: session) } ?? tr("Câmera sem nome")
    }
}

/// Os números do evento, lado a lado.
private struct ReportTotals: View {
    let report: EventReport

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            total(report.photos, "Fotos")
            Divider()
            total(report.kept, "Mantidas", detail: Format.percent(report.usage))
            Divider()
            total(report.highlights, "Destaques")
            Divider()
            total(report.edited, "Editadas no Lightroom")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6)
    }

    private func total(_ value: Int, _ label: LocalizedStringKey, detail: String? = nil) -> some View {
        VStack(spacing: 3) {
            Text(Format.number(value))
                .font(.title.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Uma pessoa: o nome (que dá para mudar), quanto dela ficou, os costumes e as
/// melhores fotos.
private struct PhotographerRow: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let person: EventReport.Photographer
    /// O maior número de fotos entre os fotógrafos.
    let most: Int
    let isAlone: Bool

    @State private var name = ""
    @FocusState private var isNaming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Nome", text: $name, prompt: Text("Quem fotografou"))
                        .textFieldStyle(.plain)
                        .labelsHidden()
                        .font(.headline)
                        .focused($isNaming)
                        .onSubmit(rename)
                    Text(details)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Format.percent(person.usage))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                    Text("\(Format.number(person.kept)) de \(Format.number(person.photos))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Format.kept(person.kept)) de \(Format.photos(person.photos)), \(Format.percent(person.usage))")
            }
            UsageBar(kept: person.kept, total: person.photos, most: most)
            if !person.habits.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(person.habits.prefix(2)) { Text($0.sentence) }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            if !person.best.isEmpty { BestPhotos(session: session, photos: person.best) }
        }
        .padding(.vertical, 6)
        .onAppear { name = model.photographer(person.camera, in: session) }
        .onChange(of: isNaming) { if !isNaming { rename() } }
    }

    private func rename() {
        model.setPhotographer(name, for: person.camera, in: session.id)
        if name.trimmingCharacters(in: .whitespaces).isEmpty { name = model.photographer(person.camera, in: model.session(session.id) ?? session) }
    }

    /// "Canon EOS 6D · das 19:32 às 22:04 · 12 fotos por minuto"
    private var details: String {
        var parts: [String] = []
        if let camera = person.camera.model { parts.append(CameraNames.displayName(camera)) }
        if !isAlone, let first = person.first, let last = person.last { parts.append(tr("das \(Format.time(first)) às \(Format.time(last))")) }
        if person.highlights > 0 { parts.append(Format.highlights(person.highlights)) }
        if let pace = person.pace, pace >= 1 { parts.append(tr("\(Format.number(Int(pace.rounded()))) por minuto")) }
        return parts.joined(separator: " · ")
    }
}

/// Quantas fotos a pessoa fez (o comprimento) e quantas ficaram (a cor).
struct UsageBar: View {
    let kept: Int
    let total: Int
    let most: Int
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width * CGFloat(total) / CGFloat(max(1, most))
            let used = width * CGFloat(kept) / CGFloat(max(1, total))
            ZStack(alignment: .leading) {
                Capsule().fill(.fill.secondary).frame(width: max(6, width))
                if kept > 0 {
                    Capsule().fill(appearsActive ? Color.accentColor : Color.secondary).frame(width: max(6, used))
                }
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// As melhores fotos da pessoa, de momentos diferentes.
private struct BestPhotos: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let photos: [String]

    var body: some View {
        let folder = model.place.thumbnails(for: session.id)
        HStack(spacing: 6) {
            ForEach(photos, id: \.self) { id in
                Color.clear
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .overlay { ThumbnailImage(url: folder.file(id + ".jpg"), contentMode: .fill) }
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .help((id as NSString).deletingPathExtension)
            }
        }
        .frame(maxWidth: 5 * 104)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("As melhores fotos")
    }
}

/// O que você ensinou ao app neste evento.
private struct ReportLearning: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let report: EventReport

    var body: some View {
        if report.reviewed > 0 || report.edited > 0 {
            Section {
                if report.reviewed > 0 {
                    LabeledContent {
                        Text(Format.percent(Double(report.agreed) / Double(report.reviewed)))
                            .monospacedDigit()
                    } label: {
                        Text("Você concordou com o app")
                        Text("Em \(Format.number(report.agreed)) das \(Format.photos(report.reviewed)) que você revisou uma a uma")
                    }
                }
                LabeledContent {
                    Text(session.learningScope == .profile ? "Os próximos eventos" : "Só este evento")
                } label: {
                    Text("O que você ensinou vale para")
                    Text(learned)
                }
            } header: {
                Text("Você e o app")
            }
        }
    }

    private var learned: String {
        let profile = model.profile(session.profileID)?.name ?? ""
        switch session.learningScope {
        case .profile: return tr("As suas escolhas daqui já ensinam o perfil \(profile).")
        case .pending: return tr("O app pergunta em alguns dias se vale também para o perfil \(profile). Para responder já, escolha “Usar no Perfil…” no menu do evento.")
        case .event: return tr("Para ensinar também o perfil \(profile), escolha “Usar no Perfil…” no menu do evento.")
        }
    }
}

/// Os presets e o que mais a pré-edição fez.
private struct ReportEditing: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession

    private struct PresetUse: Identifiable {
        var name: String
        var count: Int
        var id: String { name }
    }

    var body: some View {
        let summary = session.summary
        if summary.planned > 0 {
            Section("Pré-edição") {
                ForEach(presets) { preset in
                    LabeledContent(preset.name, value: count(preset.count, of: summary.planned))
                }
                if summary.monochrome > 0 { LabeledContent("Em preto e branco", value: Format.number(summary.monochrome)) }
                if summary.denoise > 0 {
                    LabeledContent("Denoise sugerido", value: Format.number(summary.denoise))
                        .help("Fotos em que você costuma usar o Denoise do Lightroom")
                }
            }
        }
    }

    private var presets: [PresetUse] {
        let names = Dictionary((model.presets[session.profileID] ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var usage: [String: Int] = [:]
        for photo in session.photos {
            guard let id = photo.plan?.presetID else { continue }
            usage[names[id] ?? tr("Fora do perfil"), default: 0] += 1
        }
        return usage.map { PresetUse(name: $0.key, count: $0.value) }.sorted { ($1.count, $0.name) < ($0.count, $1.name) }
    }

    /// "28 (44%)"
    private func count(_ value: Int, of total: Int) -> String {
        "\(Format.number(value)) (\(Format.percent(Double(value) / Double(max(1, total)))))"
    }
}

/// Quanto o app demorou em cada etapa.
private struct ReportTime: View {
    let timings: ImportTimings

    var body: some View {
        Section {
            LabeledContent("Total", value: Format.seconds(timings.totalSeconds))
            if timings.copiedFiles > 0 { LabeledContent("Cópia", value: copy) }
            LabeledContent("Análise", value: analysis)
            LabeledContent("Seleção e pré-edição", value: Format.seconds(timings.decisionSeconds))
            LabeledContent("Gravação dos ajustes", value: Format.seconds(timings.writeSeconds))
            if timings.parts > 1 { LabeledContent("Importado em", value: tr("\(timings.parts) partes")) }
            if let mode = timings.analysisMode { LabeledContent("Velocidade", value: mode) }
        } header: {
            Text("Tempo do app")
        } footer: {
            Text("A sua revisão não entra na conta.")
        }
    }

    private var copy: String {
        var parts = [Format.seconds(timings.copySeconds), Format.photos(timings.copiedFiles)]
        if let speed = timings.copySpeed { parts.append(Format.speed(speed)) }
        return parts.joined(separator: " · ")
    }

    private var analysis: String {
        var text = Format.seconds(timings.analysisSeconds)
        if let rate = timings.photosPerSecond { text += tr(" · \(Format.decimal(rate, digits: 1)) fotos por segundo") }
        return text
    }
}

// MARK: - Todos os eventos

/// Quem você mais aproveita, somando os eventos da lista.
private struct AllEventsReport: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let totals = model.photographerTotals, most = totals.map(\.photos).max() ?? 1
        let missing = model.eventsWithoutCameraResults.count
        Form {
            Section {
                ForEach(totals) { person in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(person.name).font(.headline)
                                Text(details(person))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(Format.percent(person.usage))
                                    .font(.title3.weight(.semibold))
                                Text("\(Format.number(person.kept)) de \(Format.number(person.photos))")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .monospacedDigit()
                        }
                        UsageBar(kept: person.kept, total: person.photos, most: most)
                    }
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Quem você mais aproveita")
                    .padding(.top, 10)
            } footer: {
                if missing > 0 {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(missing == 1 ? "Contando mais um evento…" : "Contando mais \(missing) eventos…")
                    }
                } else {
                    Text("Os fotógrafos são juntados pelo nome que você deu a eles no relatório de cada evento.")
                }
            }
        }
        .formStyle(.grouped)
        .overlay {
            if totals.isEmpty, missing == 0 {
                ContentUnavailableView("Nenhum evento ainda", systemImage: "chart.bar", description: Text("Importe fotos para ver quem você mais aproveita."))
            }
        }
        .task { await model.countCameraResults() }
    }

    private func details(_ person: PhotographerTotal) -> String {
        var parts = [Format.events(person.events)]
        if person.highlights > 0 { parts.append(Format.highlights(person.highlights)) }
        return parts.joined(separator: " · ")
    }
}
