import PhotoEditorCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            switch model.selection ?? .home {
            case .home:
                HomeView()
            case let .session(id):
                if model.session(id) != nil {
                    SessionView(sessionID: id)
                        .id(id)
                } else {
                    HomeView()
                }
            case .profiles:
                ProfilesView()
            }
        }
        .sheet(item: $model.importRequest) { request in
            ImportSheet(request: request)
        }
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Section {
                Label("Início", systemImage: "house")
                    .badge(model.cards.count)
                    .tag(SidebarItem.home)
                Label("Perfis", systemImage: "slider.horizontal.3")
                    .tag(SidebarItem.profiles)
            }

            if !model.sessions.isEmpty {
                Section("Eventos") {
                    ForEach(model.sessions) { session in
                        SessionRow(session: session, progress: model.jobs[session.id])
                            .tag(SidebarItem.session(session.id))
                            .contextMenu {
                                Button("Mostrar no Finder") { Finder.reveal(session.folderURL) }
                                Button("Abrir no Lightroom") { model.openInLightroom(session) }
                                Divider()
                                Button("Remover da lista") { model.forgetSession(session.id) }
                                    .disabled(model.jobs[session.id]?.isRunning == true)
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            if let learning = model.learning {
                LearningBanner(state: learning)
                    .padding(10)
            }
        }
    }
}

private struct SessionRow: View {
    let session: ImportSession
    let progress: JobProgress?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(session.eventName.isEmpty ? "Sem nome" : session.eventName)
                .lineLimit(1)
            Group {
                if let progress, progress.isRunning {
                    ProgressView(value: progress.fraction)
                        .progressViewStyle(.linear)
                        .controlSize(.mini)
                        .padding(.top, 3)
                } else if session.status == .failed {
                    Label("Interrompida", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else {
                    Text("\(Format.shortDay(session.eventDate)) · \(Format.photos(session.photos.count))")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private struct LearningBanner: View {
    let state: LearningState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Aprendendo com suas edições", systemImage: "sparkles")
                .font(.callout.weight(.medium))
            ProgressView(value: state.total > 0 ? Double(state.completed) / Double(state.total) : 0)
                .controlSize(.small)
            Text(state.total > 0 ? "\(state.completed) de \(state.total)" : "Procurando fotos…")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
