import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// No Início: um evento de alguns dias atrás. O que você ensinou nele vale
/// também para o perfil? Não interrompe nada, e uma resposta basta.
struct LessonRow: View {
    @Environment(AppModel.self) private var model
    let lesson: EventLesson
    /// Abre a folha para escolher as partes.
    let onChoose: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) {
                question.frame(minWidth: 340, maxWidth: .infinity, alignment: .leading)
                answers
            }
            VStack(alignment: .leading, spacing: 14) {
                question
                answers
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var question: some View {
        HStack(alignment: .top, spacing: 14) {
            Color.clear
                .frame(width: 66, height: 44)
                .overlay { ThumbnailImage(url: model.shown(lesson.id).flatMap { model.cover(of: $0) }, contentMode: .fill) }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(lesson.question)
                    .font(.headline)
                Text(lesson.text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var answers: some View {
        HStack(spacing: 10) {
            Button("Usar no Perfil") { answer(Set(lesson.parts)) }
                .help("Os próximos eventos começam com isso. Dá para desfazer com ⌘Z.")
            Button("Só Neste Evento") { answer([]) }
                .help("O perfil não muda, e o app não pergunta de novo")
            if lesson.parts.count > 1 {
                Button("Escolher…", action: onChoose)
                    .help("Escolher o que passa para o perfil")
            }
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .fixedSize()
    }

    private func answer(_ parts: Set<EventLesson.Part>) {
        withAnimation(.smooth) { model.answer(lesson, using: parts) }
    }
}

/// "Usar no Perfil…": escolhe o que, do evento, passa a valer para os próximos.
struct LessonSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let sessionID: UUID
    @State private var lesson: EventLesson?
    @State private var parts: Set<EventLesson.Part> = []
    @State private var isReady = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Usar no Perfil")
                    .font(.title2.weight(.semibold))
                if let lesson {
                    Text("O que você ensinou em “\(lesson.eventName)” passa a valer para os próximos eventos do perfil \(lesson.profileName).")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 24)
            .padding(.horizontal, 28)

            content

            HStack {
                if let lesson, lesson.isPending {
                    Button("Só Neste Evento") { answer(lesson, []) }
                        .help("O perfil não muda, e o app não pergunta de novo")
                }
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Usar no Perfil") { if let lesson { answer(lesson, parts) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(parts.isEmpty)
            }
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 20)
        }
        .frame(width: 500)
        .task {
            // O exemplo das capturas não tem os arquivos do evento.
            let found = model.place.isDemo ? model.lessons.first { $0.id == sessionID } : await model.lesson(of: sessionID)
            lesson = found
            parts = Set(found?.parts ?? [])
            isReady = true
        }
    }

    @ViewBuilder
    private var content: some View {
        if let lesson {
            Form {
                Section {
                    ForEach(lesson.parts) { part in
                        Toggle(isOn: Binding(get: { parts.contains(part) }, set: { isOn in
                            if isOn { parts.insert(part) } else { parts.remove(part) }
                        })) {
                            Text(lesson.title(part))
                            Text(lesson.detail(part))
                        }
                    }
                } footer: {
                    Text("As fotos deste evento não mudam. Dá para desfazer com ⌘Z.")
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .scrollContentBackground(.hidden)
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Group {
                if isReady {
                    Text("Este evento já usa as mesmas escolhas do perfil, e o que você ensinou nele já vale para os próximos.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Vendo o que há de novo…").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
            .padding(.horizontal, 28)
        }
    }

    private func answer(_ lesson: EventLesson, _ parts: Set<EventLesson.Part>) {
        dismiss()
        withAnimation(.smooth) { model.answer(lesson, using: parts) }
    }
}

/// No perfil: um evento revisado que ainda não ensina os próximos.
struct AsideEventRow: View {
    let event: ImportSession
    @State private var isChoosing = false

    var body: some View {
        LabeledContent {
            Button("Usar no Perfil…") { isChoosing = true }
                .sheet(isPresented: $isChoosing) { LessonSheet(sessionID: event.id) }
        } label: {
            Text(event.eventName.isEmpty ? tr("Sem nome") : event.eventName)
            Text(event.summary.reviewed == 1
                 ? "1 foto revisada, que vale só para ele, por enquanto."
                 : "\(Format.photos(event.summary.reviewed)) revisadas, que valem só para ele, por enquanto.")
        }
    }
}
