import SwiftUI
import PhotosUI

struct TemplateCard: View {
    let template: VideoTemplate
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [Color(hex: template.colorHex ?? "#3B6CF6"), Color(hex: template.colorHex ?? "#3B6CF6").opacity(0.45)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: template.icon ?? "film")
                    .font(.system(size: compact ? 26 : 34, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Klip süreleri şeridi
                HStack(spacing: 2) {
                    ForEach(Array(template.slots.enumerated()), id: \.offset) { _, s in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.white.opacity(0.75))
                            .frame(width: max(3, CGFloat(s.duration) * (compact ? 4 : 6)), height: 5)
                    }
                }
                .padding(8)
            }
            .frame(height: compact ? 150 : 190)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            Text(template.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Text("\(template.slots.count) klip · \(Int(template.duration.rounded())) sn")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}

struct TemplatesView: View {
    @ObservedObject private var library = TemplateLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @State private var category: String? = nil
    @State private var selected: VideoTemplate?
    let onCreate: (UUID) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).frame(width: 34, height: 34)
                }
                Text("Şablonlar").font(.system(size: 20, weight: .bold))
                Spacer()
                if library.isRefreshing { ProgressView() }
                Button { Task { await library.refresh() } } label: { Image(systemName: "arrow.clockwise") }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip("Tümü", nil)
                    ForEach(TemplateLibrary.categories, id: \.self) { chip($0, $0) }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 8)
            ScrollView {
                let list = library.templates(in: category)
                if list.isEmpty {
                    Text(category == "Şablonlarım" ? "Editörde logoya dokunup \"Şablon olarak kaydet\" diyerek kendi şablonunu oluşturabilirsin." : "Bu kategoride şablon yok.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(40)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 14) {
                    ForEach(list) { t in
                        TemplateCard(template: t)
                            .onTapGesture { selected = t }
                            .contextMenu {
                                if t.isUser == true {
                                    Button(role: .destructive) { library.deleteUserTemplate(t.id) } label: { Label("Sil", systemImage: "trash") }
                                }
                            }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .task { await library.refresh() }
        .sheet(item: $selected) { t in
            TemplateDetailSheet(template: t) { id in
                selected = nil
                dismiss()
                onCreate(id)
            }
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
    }

    private func chip(_ title: String, _ value: String?) -> some View {
        Button(title) { category = value }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(category == value ? Theme.accent : Theme.panelHigh, in: Capsule())
            .foregroundStyle(.white)
            .buttonStyle(.plain)
    }
}

struct TemplateDetailSheet: View {
    let template: VideoTemplate
    let onCreate: (UUID) -> Void
    @State private var items: [PhotosPickerItem] = []
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                TemplateCard(template: template, compact: true).frame(width: 110)
                VStack(alignment: .leading, spacing: 6) {
                    Text(template.title).font(.system(size: 20, weight: .bold))
                    Text(template.description ?? template.category).font(.footnote).foregroundStyle(.secondary)
                    Text("\(template.slots.count) klip · \(Int(template.duration.rounded())) saniye")
                        .font(.system(size: 13, weight: .semibold))
                    if !template.texts.isEmpty {
                        Text("Yazılar sonradan değiştirilebilir").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            PhotosPicker(selection: $items, maxSelectionCount: template.slots.count,
                         matching: .any(of: [.videos, .images]), preferredItemEncoding: .current) {
                HStack {
                    if working { ProgressView().tint(.white) }
                    Text(working ? "Hazırlanıyor…" : "Medya seç (\(template.slots.count))")
                        .font(.system(size: 16, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.white)
            }
            .disabled(working)
            Text("Daha az seçersen klipler sırayla tekrar kullanılır. Müziği sonra ekleyip Vuruşlar ile kesimleri ritme oturtabilirsin.")
                .font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(20)
        .onChange(of: items) { list in
            guard !list.isEmpty else { return }
            working = true
            Task {
                var media: [ImportedMedia] = []
                for it in list {
                    if let m = try? await MediaImporter.load(it) { media.append(m) }
                }
                working = false
                guard !media.isEmpty else {
                    error = "Medya alınamadı."
                    return
                }
                let project = TemplateLibrary.makeProject(template, media: media)
                let meta = ProjectStore.create(name: template.title, project: project)
                onCreate(meta.id)
            }
        }
    }
}
