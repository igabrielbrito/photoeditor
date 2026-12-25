import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// "Concluir": diz como o evento fica guardado e, no fim, mostra o relatório.
struct ConcludeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession

    @State private var lesson: EventLesson?
    @State private var teaches = true
    @State private var isWorking = false
    @State private var isDone = false

    var body: some View {
        if isDone {
            ReportSheet(session: session)
        } else {
            question
        }
    }

    private var question: some View {
        let summary = session.summary
        return VStack(spacing: 0) {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                    .symbolRenderingMode(.hierarchical)
                    .accessibilityHidden(true)
                Text(session.isReopened ? "Concluir de Novo?" : "Concluir Este Evento?")
                    .font(.title2.weight(.semibold))
                Text("Ele fica guardado como está agora e fecha para mudanças. Para editar de novo, o app pergunta antes, e dá para voltar a esta versão quando quiser.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 26)
            .padding(.horizontal, 32)

            Form {
                Section {
                    LabeledContent("Mantidas", value: "\(Format.number(summary.kept)) de \(Format.photos(summary.photos))")
                    if summary.highlights > 0 { LabeledContent("Destaques", value: Format.number(summary.highlights)) }
                    if summary.toReview > 0 {
                        LabeledContent {
                            Text(Format.number(summary.toReview))
                        } label: {
                            Text("Sem revisar")
                            Text("Ficam com a decisão do app")
                        }
                    }
                }
                if let lesson, lesson.isPending {
                    Section {
                        Toggle(isOn: $teaches) {
                            Text("Usar no perfil \(lesson.profileName)")
                            Text("O que você ensinou neste evento passa a valer para os próximos.")
                        }
                    } footer: {
                        if !teaches { Text("O app pergunta de novo daqui a alguns dias.") }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .scrollContentBackground(.hidden)
            .fixedSize(horizontal: false, vertical: true)
            .disabled(isWorking)

            HStack {
                if isWorking {
                    ProgressView().controlSize(.small)
                    Text("Guardando o evento…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button("Concluir", action: conclude)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isWorking || !model.canConclude(session.id))
            }
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 20)
        }
        .frame(width: 460)
        .task {
            guard !model.place.isDemo else { return }
            lesson = await model.lesson(of: session.id)
        }
    }

    private func conclude() {
        isWorking = true
        Task {
            let done = await model.conclude(session.id, teaching: teaches ? lesson.flatMap { $0.isPending ? $0 : nil } : nil)
            isWorking = false
            // Se não deu, o app já disse por quê.
            if done { withAnimation(.smooth) { isDone = true } } else { dismiss() }
        }
    }
}

/// O botão do evento concluído: editar, ver o relatório e voltar a uma versão.
struct ConcludedMenu: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let screen: EventScreen

    var body: some View {
        Menu {
            Section(session.conclusion?.current.map { "Concluído \(Format.moment($0.date))" } ?? "Concluído") {
                Button("Editar", systemImage: "pencil") { model.reopen(session.id) }
                Button("Relatório…", systemImage: "chart.bar.doc.horizontal") { screen.sheet = .report }
            }
            VersionItems(model: model, session: session)
        } label: {
            Label("Concluído", systemImage: "checkmark.seal.fill")
                .labelStyle(.titleAndIcon)
        }
        .help("O evento está guardado. Para mudar alguma coisa, o app pergunta antes.")
    }
}

/// As versões concluídas, da mais nova para a mais antiga. Escolher uma deixa
/// o evento igual a ela.
struct VersionItems: View {
    let model: AppModel
    let session: ImportSession

    var body: some View {
        let versions = (session.conclusion?.versions ?? []).reversed()
        // Fechado na única versão, não há para onde voltar.
        if versions.count > 1 || (session.isReopened && !versions.isEmpty) {
            Section("Voltar à versão") {
                ForEach(Array(versions)) { version in
                    Button {
                        Task { await model.returnToVersion(version.id, of: session.id) }
                    } label: {
                        Label("\(Format.sentenceStart(Format.moment(version.date))), \(Format.kept(version.kept))", systemImage: isCurrent(version) ? "checkmark" : "clock.arrow.circlepath")
                    }
                    .disabled(isCurrent(version) || model.isBusy(session.id))
                }
            }
        }
    }

    private func isCurrent(_ version: EventConclusion.Version) -> Bool {
        session.isConcluded && session.conclusion?.current?.id == version.id
    }
}
