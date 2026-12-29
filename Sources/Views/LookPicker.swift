import SwiftUI
import UniformTypeIdentifiers

private func pctText(_ v: Double) -> String { String(format: "%.0f%%", v * 100) }

/// Renk seçici: Sinema / Film / Story / Temel / LUT'larım + yoğunluk + film dokusu
struct LookPicker: View {
    @Binding var filter: FilterPreset
    @Binding var lutName: String
    @Binding var intensity: Double
    @Binding var texture: FilmTexture
    var showTexture = true
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}

    @State private var category: LookCategory = .cinema
    @State private var luts: [UserLUT] = LUTStore.all()
    @State private var importing = false
    @State private var error: String?
    @State private var page = 0

    var body: some View {
        VStack(spacing: 10) {
            Picker("", selection: $page) {
                Text("Renk").tag(0)
                if showTexture { Text("Film dokusu").tag(1) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)

            if page == 0 { colorPage } else { texturePage }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data, .data],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            var last: String?
            for u in urls {
                do { last = try LUTStore.importCube(from: u) } catch { self.error = error.localizedDescription }
            }
            luts = LUTStore.all()
            if let n = last { onBegin(); lutName = n; filter = .custom; onEnd() }
        }
        .alert("LUT eklenemedi", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: { Text(error ?? "") }
        .onAppear {
            if filter != .none { category = filter.category }
        }
    }

    // MARK: Renk

    private var colorPage: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(LookCategory.allCases) { c in
                        Button(c.rawValue) { category = c }
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(category == c ? Theme.accent : Theme.panelHigh, in: Capsule())
                            .foregroundStyle(.white)
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    tile(title: "Yok", selected: filter == .none, colors: [Color(white: 0.25), Color(white: 0.12)], icon: "nosign") {
                        set(.none, lut: "")
                    }
                    if category == .custom {
                        tile(title: "Ekle", selected: false, colors: [Theme.panelHigh, Theme.panelHigh], icon: "plus") { importing = true }
                        ForEach(luts) { l in
                            tile(title: l.title, selected: filter == .custom && lutName == l.fileName,
                                 colors: [Color(red: 0.2, green: 0.25, blue: 0.4), Color(red: 0.5, green: 0.3, blue: 0.2)], icon: "cube") {
                                set(.custom, lut: l.fileName)
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    LUTStore.delete(l.fileName)
                                    luts = LUTStore.all()
                                    if lutName == l.fileName { set(.none, lut: "") }
                                } label: { Label("Sil", systemImage: "trash") }
                            }
                        }
                    } else {
                        ForEach(FilterPreset.presets(in: category)) { f in
                            tile(title: f.title, selected: filter == f, colors: Self.colors(f), icon: nil) { set(f, lut: "") }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            if category == .custom && luts.isEmpty {
                Text("Premiere'de kullandığın .cube LUT dosyalarını Dosyalar'dan ekleyebilirsin.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }
            if filter != .none {
                SliderRow(title: "Yoğunluk", value: $intensity, range: 0...1, format: pctText, onBegin: onBegin, onEnd: onEnd, resetValue: 1)
                    .padding(.horizontal, 16)
            }
        }
    }

    private func set(_ f: FilterPreset, lut: String) {
        onBegin()
        filter = f
        lutName = lut
        if intensity < 0.05 { intensity = 1 }
        onEnd()
    }

    private func tile(title: String, selected: Bool, colors: [Color], icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 60, height: 60)
                    .overlay(icon.map { Image(systemName: $0).foregroundStyle(.white) })
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Theme.accent : .clear, lineWidth: 3))
                Text(title).font(.system(size: 10.5, weight: .medium)).lineLimit(1).frame(width: 66)
            }
        }
        .buttonStyle(.plain)
    }

    static func colors(_ f: FilterPreset) -> [Color] {
        let ui = Looks.swatch(f)
        if !ui.isEmpty { return ui.map { Color($0) } }
        switch f {
        case .vivid: return [.orange, .pink]
        case .warm: return [.orange, .yellow]
        case .cool: return [.blue, .cyan]
        case .cinematic: return [Color(red: 0.1, green: 0.4, blue: 0.45), .orange]
        case .vintage: return [Color(red: 0.6, green: 0.45, blue: 0.3), Color(red: 0.3, green: 0.2, blue: 0.15)]
        case .drama: return [Color(white: 0.1), Color(red: 0.5, green: 0.3, blue: 0.3)]
        case .fade: return [Color(white: 0.7), Color(red: 0.6, green: 0.6, blue: 0.7)]
        case .mono, .noir, .tonal: return [.white, .black]
        case .chrome: return [.red, .blue]
        case .instant: return [Color(red: 0.9, green: 0.8, blue: 0.6), Color(red: 0.5, green: 0.6, blue: 0.5)]
        case .process: return [.teal, .purple]
        case .transfer: return [Color(red: 0.8, green: 0.6, blue: 0.3), Color(red: 0.3, green: 0.4, blue: 0.5)]
        default: return [Color(white: 0.3), Color(white: 0.15)]
        }
    }

    // MARK: Film dokusu

    private var texturePage: some View {
        ScrollView {
            VStack(spacing: 8) {
                SliderRow(title: "Gren", value: $texture.grain, range: 0...1, format: pctText, onBegin: onBegin, onEnd: onEnd, resetValue: 0)
                SliderRow(title: "Halation", value: $texture.halation, range: 0...1, format: pctText, onBegin: onBegin, onEnd: onEnd, resetValue: 0)
                SliderRow(title: "Parıltı", value: $texture.bloom, range: 0...1, format: pctText, onBegin: onBegin, onEnd: onEnd, resetValue: 0)
                SliderRow(title: "Işık sızıntısı", value: $texture.leak, range: 0...1, format: pctText, onBegin: onBegin, onEnd: onEnd, resetValue: 0)
                if texture.leak > 0.01 {
                    Picker("", selection: Binding(get: { texture.leakStyle }, set: { onBegin(); texture.leakStyle = $0; onEnd() })) {
                        Text("Turuncu").tag(0)
                        Text("Altın").tag(1)
                        Text("Pembe").tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                SliderRow(title: "Toz", value: $texture.dust, range: 0...1, format: pctText, onBegin: onBegin, onEnd: onEnd, resetValue: 0)
                Button("Dokuyu sıfırla") { onBegin(); texture = FilmTexture(); onEnd() }
                    .font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 16)
        }
    }
}
