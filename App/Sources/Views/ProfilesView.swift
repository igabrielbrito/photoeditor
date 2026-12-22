import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// Perfis: uma galeria de cartões (como o Início), cada um com a foto de capa
/// do último evento. O perfil abre em quatro partes: Estilo, Seleção, Edição e
/// Lightroom.
struct ProfilesView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            ProfileGallery { id in path = [id] }
                .navigationDestination(for: UUID.self) { id in
                    if model.profile(id) != nil {
                        ProfileEditor(profileID: id) { path = [] }
                            .id(id)
                    } else {
                        ContentUnavailableView("Perfil Apagado", systemImage: "slider.horizontal.3", description: Text("Para trazer de volta, use Editar > Desfazer (⌘Z)."))
                    }
                }
        }
        .onAppear {
            // Modo demonstração: abre direto o perfil para as capturas das partes.
            if Demo.scrollTarget != nil, path.isEmpty, let first = model.profiles.first?.id {
                path = [first]
            }
        }
    }
}

/// Todos os perfis, em cartões com foto de capa.
struct ProfileGallery: View {
    @Environment(AppModel.self) private var model
    var open: (UUID) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 320), spacing: 22, alignment: .top)], alignment: .leading, spacing: 26) {
                ForEach(model.profiles) { profile in
                    ProfileCard(profile: profile, cover: model.profileCover(profile.id), detail: detail(for: profile)) {
                        open(profile.id)
                    }
                    .contextMenu {
                        Button("Abrir", systemImage: "slider.horizontal.3") { open(profile.id) }
                        Button("Duplicar", systemImage: "plus.square.on.square") { open(model.addProfile(copying: profile).id) }
                        Divider()
                        Button("Apagar", systemImage: "trash", role: .destructive) { model.deleteProfile(profile.id) }
                            .disabled(model.profiles.count <= 1)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Perfis")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Novo Perfil", systemImage: "plus") { open(model.addProfile().id) }
                    .help("Criar um perfil para outro tipo de trabalho")
            }
        }
    }

    private func detail(for profile: Profile) -> String {
        var parts = [model.contentsText(of: profile.id)]
        let events = model.sessions.filter { $0.profileID == profile.id }.count
        if events > 0 { parts.append(events == 1 ? "1 evento" : "\(Format.number(events)) eventos") }
        return parts.joined(separator: " · ")
    }
}

/// Cartão de um perfil, no estilo dos álbuns do app Fotos.
private struct ProfileCard: View {
    let profile: Profile
    let cover: URL?
    let detail: String
    var action: () -> Void
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                Color.clear
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .overlay {
                        if let cover {
                            ThumbnailImage(url: cover, contentMode: .fill)
                        } else {
                            ZStack {
                                Rectangle().fill(.fill.tertiary)
                                Image(systemName: profile.symbol)
                                    .font(.system(size: 44))
                                    .foregroundStyle(appearsActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        if cover != nil {
                            Image(systemName: profile.symbol)
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(.black.opacity(0.35), in: Circle())
                                .padding(10)
                                .accessibilityHidden(true)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(profile.name), \(detail)")
    }
}

// MARK: - Um perfil

/// As partes do perfil, na ordem em que as coisas acontecem.
enum ProfilePart: String, CaseIterable, Identifiable {
    /// O visual: presets, fotos de exemplo e fotógrafos.
    case style
    /// Quais fotos ficam.
    case selection
    /// O que o app acerta em cada foto.
    case editing
    /// Como tudo isso aparece no Lightroom.
    case lightroom

    var id: Self { self }

    var label: String {
        switch self {
        case .style: return "Estilo"
        case .selection: return "Seleção"
        case .editing: return "Edição"
        case .lightroom: return "Lightroom"
        }
    }
}

struct ProfileEditor: View {
    @Environment(AppModel.self) private var model
    let profileID: UUID
    var onClose: () -> Void
    @State private var part: ProfilePart = .style

    private var profile: Binding<Profile> {
        Binding(
            get: { model.profile(profileID) ?? Profile.makeDefault() },
            set: { model.save($0) }
        )
    }

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                switch part {
                case .style: ProfileStylePart(profileID: profileID, profile: profile)
                case .selection: ProfileSelectionPart(profileID: profileID, profile: profile)
                case .editing: ProfileEditingPart(profileID: profileID, profile: profile)
                case .lightroom: ProfileLightroomPart(profile: profile)
                }
            }
            .formStyle(.grouped)
            .onAppear {
                guard let target = Demo.scrollTarget else { return }
                if target == "scenes" { part = .editing }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    withAnimation { proxy.scrollTo(target, anchor: .top) }
                }
            }
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .navigationTitle(profile.wrappedValue.name)
        .navigationSubtitle(model.contentsText(of: profileID))
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Parte do perfil", selection: $part) {
                    ForEach(ProfilePart.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            ToolbarItem {
                Menu {
                    Button("Duplicar Perfil", systemImage: "plus.square.on.square") {
                        _ = model.addProfile(copying: profile.wrappedValue)
                        onClose()
                    }
                    Divider()
                    Button("Apagar Perfil", systemImage: "trash", role: .destructive) {
                        onClose()
                        model.deleteProfile(profileID)
                    }
                    .disabled(model.profiles.count <= 1)
                    .help("Os eventos continuam como estão, e dá para desfazer com ⌘Z")
                } label: {
                    Label("Ações do Perfil", systemImage: "ellipsis")
                }
                .menuIndicator(.hidden)
            }
        }
    }
}

extension AppModel {
    /// "5 presets · 412 fotos de exemplo"
    func contentsText(of profileID: UUID) -> String {
        let presets = presets[profileID]?.count ?? 0, examples = exampleCounts[profileID] ?? 0
        return [
            presets == 1 ? "1 preset" : "\(Format.number(presets)) presets",
            examples == 1 ? "1 foto de exemplo" : "\(Format.number(examples)) fotos de exemplo"
        ].joined(separator: " · ")
    }
}
