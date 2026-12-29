import SwiftUI

/// Kaydedilen proje stili: aynı müşteriye seri işte tek dokunuşla aynı görünüm
struct ProjectStyle: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var captionStyle: TextStyle
    var filter: FilterPreset
    var filterIntensity: Double
    var lutName: String
    var texture: FilmTexture
    var adjust: Adjustments
    var letterbox: Double
    var letterboxAnimate: Bool
    var aspect: AspectRatio
}

enum ProjectStyleStore {
    static var url: URL { MediaStore.documents.appendingPathComponent("project-styles.json") }
    static func load() -> [ProjectStyle] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ProjectStyle].self, from: d)) ?? []
    }
    static func save(_ s: [ProjectStyle]) {
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: url, options: .atomic) }
    }
}

struct StyleSheet: View {
    @ObservedObject var vm: EditorViewModel
    @State private var styles = ProjectStyleStore.load()
    @State private var naming = false
    @State private var name = ""
    @State private var includeAspect = false

    var body: some View {
        VStack(spacing: 12) {
            SheetHeader(title: "Stiller")
            Text("Altyazı stili, renk, film dokusu, ayarlar ve sinema şeridi birlikte kaydedilir.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 18)
            Button { name = ""; naming = true } label: {
                Label("Bu projenin stilini kaydet", systemImage: "square.and.arrow.down")
                    .font(.system(size: 15, weight: .bold))
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            Toggle("Uygularken formatı da değiştir", isOn: $includeAspect).font(.system(size: 13)).padding(.horizontal, 18)
            List {
                if styles.isEmpty {
                    Text("Henüz kayıtlı stil yok.").foregroundStyle(.secondary).listRowBackground(Color.clear)
                }
                ForEach(styles) { st in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(st.name).font(.system(size: 15, weight: .semibold))
                            Text([st.filter == .none ? nil : st.filter.title,
                                  st.letterbox > 0 ? "şerit" : nil,
                                  st.texture.isEmpty ? nil : "doku", st.aspect.rawValue].compactMap { $0 }.joined(separator: " · "))
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Uygula") { apply(st) }
                            .font(.system(size: 13, weight: .bold))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Theme.panelHigh, in: Capsule())
                            .buttonStyle(.plain)
                    }
                    .listRowBackground(Color.clear)
                }
                .onDelete { idx in styles.remove(atOffsets: idx); ProjectStyleStore.save(styles) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .alert("Stil adı", isPresented: $naming) {
            TextField("ör. Reels seri", text: $name)
            Button("Kaydet") { saveCurrent() }
            Button("Vazgeç", role: .cancel) {}
        }
    }

    private func saveCurrent() {
        let p = vm.project
        let ref = vm.selectedClipIndex.map { p.clips[$0] } ?? p.clips.first
        let st = ProjectStyle(name: name.isEmpty ? "Stil \(styles.count + 1)" : name,
                              captionStyle: p.texts.first(where: { $0.isCaption })?.style ?? p.captionStyle,
                              filter: ref?.filter ?? .none, filterIntensity: ref?.filterIntensity ?? 1,
                              lutName: ref?.lutName ?? "", texture: ref?.texture ?? FilmTexture(),
                              adjust: ref?.adjust ?? Adjustments(), letterbox: p.canvas.letterbox,
                              letterboxAnimate: p.canvas.letterboxAnimate, aspect: p.canvas.aspect)
        styles.append(st)
        ProjectStyleStore.save(styles)
        vm.flash("Stil kaydedildi")
    }

    private func apply(_ st: ProjectStyle) {
        let aspect = includeAspect
        vm.edit { p in
            p.captionStyle = st.captionStyle
            for i in p.texts.indices where p.texts[i].isCaption { p.texts[i].style = st.captionStyle }
            for i in p.clips.indices {
                p.clips[i].filter = st.filter
                p.clips[i].filterIntensity = st.filterIntensity
                p.clips[i].lutName = st.lutName
                p.clips[i].texture = st.texture
                p.clips[i].adjust = st.adjust
            }
            p.canvas.letterbox = st.letterbox
            p.canvas.letterboxAnimate = st.letterboxAnimate
            if aspect { p.canvas.aspect = st.aspect }
        }
        vm.flash("\"\(st.name)\" uygulandı")
    }
}
