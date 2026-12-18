import SwiftUI

@MainActor
final class ProjectLibrary: ObservableObject {
    @Published var projects: [ProjectMeta] = []
    @Published var covers: [UUID: UIImage] = [:]

    func reload() {
        projects = ProjectStore.list()
        var c: [UUID: UIImage] = [:]
        for p in projects { c[p.id] = ProjectStore.cover(p.id) }
        covers = c
    }
}

struct OpenProject: Identifiable {
    let id: UUID
}

/// Açılış ekranı: projeler, yeni video, fotoğraf düzenleyici
struct HomeView: View {
    @StateObject private var library = ProjectLibrary()
    @State private var openProject: OpenProject?
    @State private var showPhotoEditor = false
    @State private var renaming: ProjectMeta?
    @State private var newName = ""
    @State private var deleting: ProjectMeta?
    @State private var showTemplates = false
    @State private var pendingOpen: UUID?
    @State private var pickedTemplate: VideoTemplate?
    @ObservedObject private var templates = TemplateLibrary.shared

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                actions
                templatesSection
                projectsSection
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 40)
        }
        .background(Theme.bg.ignoresSafeArea())
        .onAppear {
            FontLibrary.setup()
            library.reload()
        }
        .task { await templates.refresh() }
        .fullScreenCover(isPresented: $showTemplates, onDismiss: {
            if let id = pendingOpen {
                pendingOpen = nil
                library.reload()
                openProject = OpenProject(id: id)
            }
        }) {
            TemplatesView { id in pendingOpen = id }
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
        .sheet(item: $pickedTemplate) { t in
            TemplateDetailSheet(template: t) { id in
                pickedTemplate = nil
                library.reload()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { openProject = OpenProject(id: id) }
            }
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
        }
        .fullScreenCover(item: $openProject, onDismiss: { library.reload() }) { p in
            EditorView(projectID: p.id)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
        .fullScreenCover(isPresented: $showPhotoEditor) {
            PhotoEditorView()
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
        .alert("Yeniden adlandır", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Proje adı", text: $newName)
            Button("Kaydet") {
                if let r = renaming, !newName.trimmingCharacters(in: .whitespaces).isEmpty {
                    ProjectStore.rename(r.id, to: newName)
                    library.reload()
                }
                renaming = nil
            }
            Button("Vazgeç", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Proje silinsin mi?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Sil", role: .destructive) {
                if let d = deleting { ProjectStore.delete(d.id); library.reload() }
                deleting = nil
            }
        } message: {
            Text("Bu işlem geri alınamaz.")
        }
    }

    private var header: some View {
        HStack {
            Image("Wordmark")
                .resizable()
                .scaledToFit()
                .frame(height: 30)
            Spacer()
        }
        .padding(.top, 14)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button {
                let m = ProjectStore.create()
                openProject = OpenProject(id: m.id)
            } label: {
                VStack(alignment: .leading, spacing: 18) {
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .bold))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Yeni video").font(.system(size: 17, weight: .bold))
                        Text("Klip, fotoğraf, müzik").font(.system(size: 12)).opacity(0.8)
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .frame(height: 130)
                .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 20))
            }
            .buttonStyle(.plain)

            Button {
                showPhotoEditor = true
            } label: {
                VStack(alignment: .leading, spacing: 18) {
                    Image(systemName: "photo")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fotoğraf düzenle").font(.system(size: 17, weight: .bold))
                        Text("Renk, kırpma, yazı").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .frame(height: 130)
                .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 20))
            }
            .buttonStyle(.plain)
        }
    }

    private var templatesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Şablonlar").font(.system(size: 20, weight: .bold))
                Spacer()
                Button("Tümü (\(templates.templates.count))") { showTemplates = true }
                    .font(.system(size: 14, weight: .semibold))
            }
            let mine = templates.templates(in: "Şablonlarım")
            if !mine.isEmpty {
                Text("Şablonlarım").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(mine) { t in
                            TemplateCard(template: t, compact: true)
                                .frame(width: 118)
                                .onTapGesture { pickedTemplate = t }
                        }
                    }
                }
                Text("Hazır şablonlar").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(templates.templates.filter { $0.isUser != true }.prefix(14))) { t in
                        TemplateCard(template: t, compact: true)
                            .frame(width: 118)
                            .onTapGesture { pickedTemplate = t }
                    }
                }
            }
        }
    }

    @ViewBuilder private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Projelerim").font(.system(size: 20, weight: .bold))
                Spacer()
                if !library.projects.isEmpty {
                    Text("\(library.projects.count)").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            if library.projects.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "film.stack").font(.system(size: 30)).foregroundStyle(.secondary)
                    Text("Henüz proje yok").font(.system(size: 15, weight: .semibold))
                    Text("Yeni video ile ilk kurgunu başlat.").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
            } else {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(library.projects) { p in
                        ProjectCard(meta: p, cover: library.covers[p.id])
                            .onTapGesture { openProject = OpenProject(id: p.id) }
                            .contextMenu {
                                Button { newName = p.name; renaming = p } label: { Label("Yeniden adlandır", systemImage: "pencil") }
                                Button {
                                    ProjectStore.duplicate(p.id)
                                    library.reload()
                                } label: { Label("Kopyala", systemImage: "plus.square.on.square") }
                                Button(role: .destructive) { deleting = p } label: { Label("Sil", systemImage: "trash") }
                            }
                    }
                }
            }
        }
    }
}

struct ProjectCard: View {
    let meta: ProjectMeta
    let cover: UIImage?

    private static let dateFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "tr_TR")
        f.unitsStyle = .short
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let cover {
                        Image(uiImage: cover).resizable().scaledToFill()
                    } else {
                        ZStack {
                            Theme.panelHigh
                            Image(systemName: "film").font(.system(size: 26)).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 210)
                .clipped()
                Text(formatClock(meta.duration))
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(8)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            Text(meta.name)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
            Text(Self.dateFormatter.localizedString(for: meta.modified, relativeTo: Date()))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func formatClock(_ t: Double) -> String {
        let s = Int(t.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
