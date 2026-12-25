import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// Estilos do perfil: cada estilo imita só as edições das fotos dele.
struct StylesSection: View {
    @Environment(AppModel.self) private var model
    let profileID: UUID
    @Binding var profile: Profile
    @State private var cameras: [CameraCount] = []

    private var book: StyleBook { profile.styleBook }

    var body: some View {
        Section {
            if book.isActive {
                ForEach($profile.styleBook.styles) { $style in
                    HStack {
                        TextField("Nome do estilo", text: $style.name)
                        Spacer()
                        Text(assignedSummary(style.id))
                            .foregroundStyle(.secondary)
                        Button("Apagar", systemImage: "minus.circle") { remove(style.id) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .disabled(book.styles.count <= 2 && book.styles.first?.id == style.id)
                            .help("Apaga o estilo (as câmeras dele passam para o primeiro)")
                    }
                }
                Button("Adicionar Estilo", systemImage: "plus") {
                    profile.styleBook.styles.append(PhotoStyle(name: tr("Novo estilo")))
                }
                if !cameras.isEmpty {
                    ForEach(cameras) { camera in
                        Picker(selection: binding(for: camera.identity)) {
                            ForEach(book.styles) { Text($0.name).tag(Optional($0.id)) }
                        } label: {
                            HStack(spacing: 6) {
                                Label(cameraName(camera.identity), systemImage: "camera")
                                if !book.isAssigned(camera.identity) {
                                    Text("Nova")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.warningText)
                                }
                            }
                            Text("\(Format.photos(camera.count))\(camera.identity.owner.map { " · \($0)" } ?? "")")
                        }
                    }
                }
            } else {
                Text(cameras.count >= 2
                     ? "Há fotos de \(cameras.count) câmeras neste perfil. Separe os estilos para que as fotos de cada pessoa imitem só as edições dela (as suas não viram as dos voluntários, e vice-versa)."
                     : "Com mais de um fotógrafo (você e voluntários, segundo fotógrafo), cada um pode ter o próprio estilo de edição.")
                    .foregroundStyle(.secondary)
                Button("Separar Estilos por Câmera", systemImage: "person.2") {
                    model.createStyles(for: profileID)
                    reload()
                }
            }
        } header: {
            Text("Estilos")
        } footer: {
            Text("Cada estilo imita só as edições das fotos dele: preset, cor, contraste e efeitos. A temperatura é aprendida com todas as fotos do perfil. A câmera é reconhecida pelo número de série, pelo nome do dono gravado nela ou pelo modelo. Depois de mudar, clique em Treinar e Avaliar.")
        }
        .task(id: profile.styleBook.styles.count) { reload() }
    }

    private func reload() {
        cameras = model.cameras(of: profileID)
    }

    private func binding(for camera: CameraIdentity) -> Binding<UUID?> {
        Binding(
            get: { book.styleID(for: camera) },
            set: { id in
                guard let key = camera.primaryKey else { return }
                // Liga pela chave mais precisa e solta as ligações menos precisas.
                for other in camera.keys { profile.styleBook.assignments[other] = nil }
                profile.styleBook.assignments[key] = id
            }
        )
    }

    private func remove(_ id: UUID) {
        profile.styleBook.styles.removeAll { $0.id == id }
        profile.styleBook.assignments = profile.styleBook.assignments.filter { $0.value != id }
        if profile.styleBook.styles.count < 2 {
            profile.styleBook = StyleBook()
        }
    }

    private func assignedSummary(_ id: UUID) -> String {
        let count = cameras.filter { book.styleID(for: $0.identity) == id }.reduce(0) { $0 + $1.count }
        return count > 0 ? Format.photos(count) : tr("Sem fotos")
    }

    private func cameraName(_ camera: CameraIdentity) -> String {
        var name = camera.model ?? tr("Câmera")
        if let serial = camera.serial { name += " · nº …\(serial.suffix(4))" }
        return name
    }
}
