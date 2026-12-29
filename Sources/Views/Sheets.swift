import SwiftUI

// MARK: - Seçili öğeye göre değer okuma/yazma

extension EditorViewModel {
    func visual<T>(_ c: WritableKeyPath<Clip, T>, _ l: WritableKeyPath<OverlayLayer, T>, _ fallback: T) -> Binding<T> {
        let sel = selection
        return binding({ p in
            switch sel {
            case .clip(let id): return p.clips.first { $0.id == id }?[keyPath: c] ?? fallback
            case .layer(let id): return p.layers.first { $0.id == id }?[keyPath: l] ?? fallback
            default: return fallback
            }
        }, { p, v in
            switch sel {
            case .clip(let id): if let i = p.clips.firstIndex(where: { $0.id == id }) { p.clips[i][keyPath: c] = v }
            case .layer(let id): if let i = p.layers.firstIndex(where: { $0.id == id }) { p.layers[i][keyPath: l] = v }
            default: break
            }
        })
    }

    func sound<T>(_ c: WritableKeyPath<Clip, T>, _ l: WritableKeyPath<OverlayLayer, T>, _ a: WritableKeyPath<AudioItem, T>, _ fallback: T) -> Binding<T> {
        let sel = selection
        return binding({ p in
            switch sel {
            case .clip(let id): return p.clips.first { $0.id == id }?[keyPath: c] ?? fallback
            case .layer(let id): return p.layers.first { $0.id == id }?[keyPath: l] ?? fallback
            case .audio(let id): return p.audios.first { $0.id == id }?[keyPath: a] ?? fallback
            default: return fallback
            }
        }, { p, v in
            switch sel {
            case .clip(let id): if let i = p.clips.firstIndex(where: { $0.id == id }) { p.clips[i][keyPath: c] = v }
            case .layer(let id): if let i = p.layers.firstIndex(where: { $0.id == id }) { p.layers[i][keyPath: l] = v }
            case .audio(let id): if let i = p.audios.firstIndex(where: { $0.id == id }) { p.audios[i][keyPath: a] = v }
            default: break
            }
        })
    }

    var selectedLayer: OverlayLayer? { selectedLayerIndex.map { project.layers[$0] } }
    var selectedClip: Clip? { selectedClipIndex.map { project.clips[$0] } }
}

private func pct(_ v: Double) -> String { String(format: "%.0f%%", v * 100) }
private func signed(_ v: Double) -> String { String(format: "%+.0f", v * 100) }
private func secs(_ v: Double) -> String { String(format: "%.1fs", v) }

// MARK: - Hız

struct SpeedSheet: View {
    @ObservedObject var vm: EditorViewModel

    var body: some View {
        let speed = vm.sound(\.speed, \.volume, \.speed, 1)
        VStack(spacing: 14) {
            SheetHeader(title: "Hız")
            Text(String(format: "%.2fx", speed.wrappedValue))
                .font(.system(size: 28, weight: .bold).monospacedDigit())
            Slider(value: Binding(get: { log10(max(0.1, speed.wrappedValue)) },
                                  set: { speed.wrappedValue = (pow(10, $0) * 100).rounded() / 100 }),
                   in: -1...1,
                   onEditingChanged: { editing in if !editing { vm.endLive() } })
                .padding(.horizontal, 18)
            HStack(spacing: 8) {
                ForEach([0.25, 0.5, 1, 1.5, 2, 4], id: \.self) { s in
                    Button(String(format: "%gx", s)) {
                        speed.wrappedValue = s
                        vm.endLive()
                    }
                    .buttonStyle(.bordered)
                    .tint(abs(speed.wrappedValue - s) < 0.01 ? Theme.accent : .gray)
                    .font(.system(size: 13, weight: .semibold))
                }
            }
            if let i = vm.selectedClipIndex {
                let curve = vm.binding({ p in i < p.clips.count ? p.clips[i].speedCurve : SpeedCurve.none },
                                       { p, v in if i < p.clips.count { p.clips[i].speedCurve = v } })
                VStack(alignment: .leading, spacing: 6) {
                    Text("Hız eğrisi").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(SpeedCurve.allCases) { c in
                                Button {
                                    curve.wrappedValue = c
                                    vm.endLive()
                                } label: {
                                    VStack(spacing: 4) {
                                        CurveShape(points: c.points)
                                            .stroke(curve.wrappedValue == c ? Theme.accent : Color.white, lineWidth: 2)
                                            .frame(width: 56, height: 26)
                                        Text(c.title).font(.system(size: 11, weight: .medium))
                                    }
                                    .padding(6)
                                    .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Ses

struct VolumeSheet: View {
    @ObservedObject var vm: EditorViewModel

    var body: some View {
        let muted = vm.sound(\.muted, \.muted, \.muted, false)
        VStack(spacing: 16) {
            SheetHeader(title: "Ses")
            VStack(spacing: 14) {
                SliderRow(title: "Seviye",
                          value: Binding(get: { vm.currentVolume() ?? 1 }, set: { vm.setVolume($0) }),
                          range: 0...1, format: pct, onEnd: { vm.endLive() }, resetValue: 1)
                SliderRow(title: "Açılış", value: vm.sound(\.fadeIn, \.fadeIn, \.fadeIn, 0), range: 0...5,
                          format: secs, onEnd: { vm.endLive() }, resetValue: 0)
                SliderRow(title: "Kapanış", value: vm.sound(\.fadeOut, \.fadeOut, \.fadeOut, 0), range: 0...5,
                          format: secs, onEnd: { vm.endLive() }, resetValue: 0)
                Toggle("Sessiz", isOn: Binding(get: { muted.wrappedValue }, set: { muted.wrappedValue = $0; vm.endLive() }))
                    .font(.system(size: 14, weight: .medium))
                Text("Ses seviyesini zamanla değiştirmek için ◆ ile keyframe ekle, imleci ilerletip seviyeyi değiştir.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 18)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Ayarla

struct AdjustSheet: View {
    @ObservedObject var vm: EditorViewModel

    private let rows: [(String, WritableKeyPath<Adjustments, Double>, ClosedRange<Double>)] = [
        ("Parlaklık", \.brightness, -1...1),
        ("Kontrast", \.contrast, -1...1),
        ("Doygunluk", \.saturation, -1...1),
        ("Pozlama", \.exposure, -1...1),
        ("Sıcaklık", \.warmth, -1...1),
        ("Ton", \.tint, -1...1),
        ("Açık tonlar", \.highlights, -1...0),
        ("Gölgeler", \.shadows, -1...1),
        ("Vinyet", \.vignette, 0...1),
        ("Keskinlik", \.sharpen, 0...1)
    ]

    var body: some View {
        let adjust = vm.visual(\.adjust, \.adjust, Adjustments())
        VStack(spacing: 0) {
            SheetHeader(title: "Ayarla", trailing: AnyView(
                Button("Sıfırla") { adjust.wrappedValue = Adjustments(); vm.endLive() }
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.trailing, 8)))
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(rows, id: \.0) { row in
                        SliderRow(title: row.0,
                                  value: Binding(get: { adjust.wrappedValue[keyPath: row.1] },
                                                 set: { adjust.wrappedValue[keyPath: row.1] = $0 }),
                                  range: row.2, format: signed, onEnd: { vm.endLive() }, resetValue: 0)
                    }
                }
                .padding(18)
            }
        }
    }
}

// MARK: - Filtre

struct FilterSheet: View {
    @ObservedObject var vm: EditorViewModel

    var body: some View {
        let filter = vm.visual(\.filter, \.filter, FilterPreset.none)
        let intensity = vm.visual(\.filterIntensity, \.filterIntensity, 1)
        let lut = vm.visual(\.lutName, \.lutName, "")
        let texture = vm.visual(\.texture, \.texture, FilmTexture())
        VStack(spacing: 10) {
            SheetHeader(title: "Filtre ve renk")
            LookPicker(filter: filter, lutName: lut, intensity: intensity, texture: texture, onEnd: { vm.endLive() })
            Button("Tüm kliplere uygula") {
                let f = filter.wrappedValue, k = intensity.wrappedValue, l = lut.wrappedValue, tx = texture.wrappedValue
                vm.edit { p in
                    for i in p.clips.indices {
                        p.clips[i].filter = f; p.clips[i].filterIntensity = k; p.clips[i].lutName = l; p.clips[i].texture = tx
                    }
                }
                vm.flash("Tüm kliplere uygulandı")
            }
            .font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Dönüştür

struct TransformSheet: View {
    @ObservedObject var vm: EditorViewModel

    var body: some View {
        let tr = Binding<Transform2D>(get: { vm.currentTransform() ?? Transform2D() }, set: { vm.setTransform($0) })
        VStack(spacing: 0) {
            SheetHeader(title: "Dönüştür", trailing: AnyView(
                Button("Sıfırla") {
                    var t = Transform2D()
                    if case .layer = vm.selection { t.scale = 0.5 }
                    if case .text = vm.selection { t.y = tr.wrappedValue.y }
                    tr.wrappedValue = t
                    vm.endLive()
                }
                .font(.system(size: 14, weight: .semibold))
                .padding(.trailing, 8)))
            VStack(spacing: 12) {
                SliderRow(title: "Ölçek", value: tr.scale, range: 0.05...4, format: pct, onEnd: { vm.endLive() }, resetValue: 1)
                SliderRow(title: "Yatay", value: tr.x, range: -1...1, format: signed, onEnd: { vm.endLive() }, resetValue: 0)
                SliderRow(title: "Dikey", value: tr.y, range: -1...1, format: signed, onEnd: { vm.endLive() }, resetValue: 0)
                SliderRow(title: "Döndür", value: tr.rotation, range: -180...180,
                          format: { String(format: "%.0f°", $0) }, onEnd: { vm.endLive() }, resetValue: 0)
                SliderRow(title: "Opaklık", value: tr.opacity, range: 0...1, format: pct, onEnd: { vm.endLive() }, resetValue: 1)

                if case .clip = vm.selection {
                    let fit = vm.visual(\.fit, \.fitPlaceholder, FitMode.fill)
                    Picker("", selection: Binding(get: { fit.wrappedValue }, set: { fit.wrappedValue = $0; vm.endLive() })) {
                        ForEach(FitMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                HStack {
                    Image(systemName: "diamond.fill").foregroundStyle(Theme.accent)
                    Text("Hareket için: ◆ ekle → imleci ilerlet → değeri değiştir. Önizlemede parmakla da taşıyıp büyütebilirsin.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(18)
            Spacer(minLength: 0)
        }
    }
}

// Katmanlarda sığdırma her zaman "fit"; ortak bağlama için yer tutucu.
extension OverlayLayer {
    var fitPlaceholder: FitMode {
        get { .fit }
        set { }
    }
}

// MARK: - Karışım

struct BlendSheet: View {
    @ObservedObject var vm: EditorViewModel

    var body: some View {
        let mode = vm.binding({ p in vm.selectedLayerIndex.map { p.layers[$0].blend } ?? BlendMode.normal },
                              { p, v in if let i = vm.selectedLayerIndex { p.layers[i].blend = v } })
        let tr = Binding<Transform2D>(get: { vm.currentTransform() ?? Transform2D() }, set: { vm.setTransform($0) })
        VStack(spacing: 12) {
            SheetHeader(title: "Karışım")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(BlendMode.allCases) { m in
                        Button(m.title) { mode.wrappedValue = m; vm.endLive() }
                            .buttonStyle(.bordered)
                            .tint(mode.wrappedValue == m ? Theme.accent : .gray)
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                .padding(.horizontal, 18)
            }
            SliderRow(title: "Opaklık", value: tr.opacity, range: 0...1, format: pct, onEnd: { vm.endLive() }, resetValue: 1)
                .padding(.horizontal, 18)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Yeşil ekran

struct ChromaSheet: View {
    @ObservedObject var vm: EditorViewModel
    let startEyedropper: () -> Void

    var body: some View {
        let key = vm.visual(\.chroma, \.chroma, ChromaKey())
        VStack(spacing: 12) {
            SheetHeader(title: "Yeşil ekran")
            VStack(spacing: 12) {
                Toggle("Arka planı sil", isOn: Binding(get: { key.wrappedValue.enabled },
                                                        set: { key.wrappedValue.enabled = $0; vm.endLive() }))
                Button(action: startEyedropper) {
                    Label("Damlalık: önizlemede renge dokun", systemImage: "eyedropper")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                HStack(spacing: 10) {
                    preset("Yeşil", hue: 120, color: .green, key: key)
                    preset("Mavi", hue: 225, color: .blue, key: key)
                    preset("Kırmızı", hue: 0, color: .red, key: key)
                    Spacer()
                }
                SliderRow(title: "Renk tonu", value: key.hue, range: 0...359, format: { String(format: "%.0f°", $0) },
                          onEnd: { vm.endLive() })
                SliderRow(title: "Tolerans", value: key.tolerance, range: 0.05...0.8, format: pct, onEnd: { vm.endLive() })
                SliderRow(title: "Yumuşaklık", value: key.softness, range: 0...0.6, format: pct, onEnd: { vm.endLive() })
            }
            .padding(.horizontal, 18)
            Spacer(minLength: 0)
        }
    }

    private func preset(_ title: String, hue: Double, color: Color, key: Binding<ChromaKey>) -> some View {
        Button {
            var k = key.wrappedValue
            k.enabled = true
            k.hue = hue
            key.wrappedValue = k
            vm.endLive()
        } label: {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 14, height: 14)
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.panelHigh, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Format ve arka plan

struct CanvasSheet: View {
    @ObservedObject var vm: EditorViewModel

    var body: some View {
        let canvas = vm.binding({ $0.canvas }, { $0.canvas = $1 })
        VStack(spacing: 14) {
            SheetHeader(title: "Format ve arka plan")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(AspectRatio.allCases) { a in
                        Button {
                            canvas.wrappedValue.aspect = a
                            vm.endLive()
                        } label: {
                            VStack(spacing: 6) {
                                let r = a.fixedRatio ?? 0.75
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(canvas.wrappedValue.aspect == a ? Theme.accent : Color.white, lineWidth: 2)
                                    .frame(width: r >= 1 ? 40 : 40 * r, height: r >= 1 ? 40 / r : 40)
                                    .frame(width: 46, height: 46)
                                Text(a.rawValue).font(.system(size: 11, weight: .semibold))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
            }
            Picker("", selection: Binding(get: { canvas.wrappedValue.background },
                                          set: { canvas.wrappedValue.background = $0; vm.endLive() })) {
                Text("Renk").tag(BackgroundKind.color)
                Text("Bulanık").tag(BackgroundKind.blur)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 18)
            if canvas.wrappedValue.background == .color {
                ColorSwatches(hex: Binding(get: { canvas.wrappedValue.bgHex },
                                           set: { canvas.wrappedValue.bgHex = $0; vm.endLive() }))
            } else {
                SliderRow(title: "Bulanıklık", value: canvas.blurAmount, range: 0.1...1, format: pct, onEnd: { vm.endLive() })
                    .padding(.horizontal, 18)
            }
            Divider().padding(.horizontal, 18)
            letterboxSection(canvas)
            Spacer(minLength: 0)
        }
    }
}

extension CanvasSheet {
    @ViewBuilder func letterboxSection(_ canvas: Binding<CanvasSettings>) -> some View {
        let size = vm.project.renderSize(.p1080)
        let ratios: [(String, Double)] = [("2.39:1", 2.39), ("2.0:1", 2.0), ("1.85:1", 1.85)]
        VStack(spacing: 10) {
            HStack {
                Label("Sinema şeridi", systemImage: "rectangle.split.1x2")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("Kapalı", canvas.wrappedValue.letterbox < 0.001) { canvas.wrappedValue.letterbox = 0; vm.endLive() }
                    ForEach(ratios, id: \.0) { r in
                        let band = Self.band(for: r.1, size: size)
                        chip(r.0, abs(canvas.wrappedValue.letterbox - band) < 0.002 && band > 0) {
                            canvas.wrappedValue.letterbox = band > 0 ? band : 0.08
                            vm.endLive()
                        }
                    }
                }
            }
            SliderRow(title: "Kalınlık", value: canvas.letterbox, range: 0...0.4, format: pct, onEnd: { vm.endLive() }, resetValue: 0)
            if canvas.wrappedValue.letterbox > 0.001 {
                Toggle("Açılış / kapanış animasyonu", isOn: Binding(get: { canvas.wrappedValue.letterboxAnimate },
                                                                    set: { canvas.wrappedValue.letterboxAnimate = $0; vm.endLive() }))
                    .font(.system(size: 13))
                HStack(spacing: 10) {
                    Button("Buradan başlat") { canvas.wrappedValue.letterboxStart = vm.currentTime; vm.endLive() }
                    Button("Burada bitir") {
                        canvas.wrappedValue.letterboxEnd = max(vm.currentTime, canvas.wrappedValue.letterboxStart + 0.5); vm.endLive()
                    }
                    Button("Tüm video") { canvas.wrappedValue.letterboxStart = 0; canvas.wrappedValue.letterboxEnd = 0; vm.endLive() }
                }
                .font(.system(size: 12, weight: .semibold))
            }
        }
        .padding(.horizontal, 18)
    }

    /// İstenen sinema oranı için bant yüksekliği (tuvalin oranından)
    static func band(for ratio: Double, size: CGSize) -> Double {
        guard size.width > 0, size.height > 0 else { return 0 }
        let visibleH = Double(size.width) / ratio
        return max(0, (1 - visibleH / Double(size.height)) / 2)
    }

    private func chip(_ t: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(t, action: action)
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(on ? Theme.accent : Theme.panelHigh, in: Capsule())
            .foregroundStyle(.white)
            .buttonStyle(.plain)
    }
}

// MARK: - Geçiş

struct TransitionSheet: View {
    @ObservedObject var vm: EditorViewModel

    private var index: Int? {
        if case .transition(let id) = vm.selection { return vm.clipIndex(id) }
        return nil
    }

    var body: some View {
        let tr = vm.binding({ p in index.map { p.clips[$0].transition } ?? Transition() },
                            { p, v in if let i = index, i < p.clips.count { p.clips[i].transition = v } })
        VStack(spacing: 12) {
            SheetHeader(title: "Geçiş")
            if tr.wrappedValue.kind != .none {
                SliderRow(title: "Süre", value: tr.duration, range: 0.1...2, format: secs, onEnd: { vm.endLive() })
                    .padding(.horizontal, 18)
            }
            Button("Tüm geçişlere uygula") {
                let t = tr.wrappedValue
                vm.edit { p in for i in p.clips.indices.dropLast() { p.clips[i].transition = t } }
                vm.flash("Tüm geçişlere uygulandı")
            }
            .font(.system(size: 13, weight: .semibold))
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 10)], spacing: 12) {
                    ForEach(TransitionKind.allCases) { k in
                        Button {
                            tr.wrappedValue.kind = k
                            vm.endLive()
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: k.icon)
                                    .font(.system(size: 20))
                                    .frame(width: 58, height: 58)
                                    .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12)
                                        .stroke(tr.wrappedValue.kind == k ? Theme.accent : .clear, lineWidth: 3))
                                Text(k.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 20)
            }
        }
    }
}

// MARK: - Kapak

struct CoverSheet: View {
    @ObservedObject var vm: EditorViewModel

    var body: some View {
        let time = Binding<Double>(get: { vm.project.coverTime ?? vm.currentTime },
                                   set: { v in vm.live { $0.coverTime = v }; vm.scrub(to: v) })
        VStack(spacing: 14) {
            SheetHeader(title: "Kapak")
            VStack(alignment: .leading, spacing: 12) {
                Text("Kaydırarak kapak karesini seç")
                    .font(.footnote).foregroundStyle(.secondary)
                Slider(value: time, in: 0...max(0.1, vm.project.duration),
                       onEditingChanged: { editing in if !editing { vm.endLive() } })
                TextField("Kapak yazısı (isteğe bağlı)", text: vm.binding({ $0.coverTitle }, { $0.coverTitle = $1 }))
                    .font(.system(size: 16, weight: .semibold))
                    .padding(10)
                    .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 10))
                    .onSubmit { vm.endLive() }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(TextPresets.all) { preset in
                            Button(preset.title) {
                                var st = preset.style
                                st.size = max(0.06, st.size * 1.3)
                                vm.edit { $0.coverStyle = st }
                            }
                            .buttonStyle(.bordered)
                            .font(.system(size: 12, weight: .semibold))
                        }
                    }
                }
                Toggle("Videonun başına kapak olarak ekle", isOn: Binding(get: { vm.project.coverInVideo },
                                                                          set: { v in vm.edit { $0.coverInVideo = v } }))
                    .font(.system(size: 14, weight: .medium))
            }
            .padding(.horizontal, 18)
            Spacer(minLength: 0)
        }
        .onAppear {
            vm.pause()
            if let t = vm.project.coverTime { vm.seek(t) } else {
                let t = vm.currentTime
                vm.edit { $0.coverTime = t }
            }
        }
    }
}

// MARK: - Seslendirme

struct VoiceoverSheet: View {
    @ObservedObject var vm: EditorViewModel
    @StateObject private var recorder = VoiceRecorder()
    @State private var startTime: Double = 0
    @State private var denied = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Text("Seslendirme").font(.headline)
                Spacer()
                if !recorder.isRecording {
                    Button("Kapat") { dismiss() }.font(.system(size: 14, weight: .semibold))
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)

            Text(recorder.isRecording ? formatTime(recorder.elapsed) : "İmleçten itibaren kaydedilir: \(formatTime(vm.currentTime))")
                .font(.system(size: recorder.isRecording ? 30 : 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(recorder.isRecording ? .red : .secondary)

            Button {
                Task { await toggle() }
            } label: {
                ZStack {
                    Circle().stroke(Color.white, lineWidth: 4).frame(width: 78, height: 78)
                    if recorder.isRecording {
                        RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 30, height: 30)
                    } else {
                        Circle().fill(.red).frame(width: 62, height: 62)
                    }
                }
            }
            .buttonStyle(.plain)

            if denied {
                Text("Mikrofon izni yok. Ayarlar > ArdCut bölümünden izin verebilirsin.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("Kayıt sırasında video sessiz oynar, böylece görüntüye senkron konuşabilirsin.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
            }
            Spacer(minLength: 0)
        }
    }

    private func toggle() async {
        if recorder.isRecording {
            vm.pause()
            vm.player.isMuted = false
            if let r = recorder.stop() {
                vm.addVoiceover(fileName: r.0, duration: r.1, at: startTime)
            }
            dismiss()
        } else {
            guard await recorder.requestPermission() else { denied = true; return }
            do {
                startTime = vm.currentTime
                try recorder.start()
                vm.player.isMuted = true
                vm.play()
            } catch {
                vm.errorMessage = "Kayıt başlatılamadı: \(error.localizedDescription)"
            }
        }
    }
}


/// Hız eğrisinin küçük çizimi
struct CurveShape: Shape {
    let points: [Double]
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let maxV = max(3, points.max() ?? 1)
        for (i, v) in points.enumerated() {
            let x = rect.minX + rect.width * CGFloat(i) / CGFloat(max(1, points.count - 1))
            let y = rect.maxY - rect.height * CGFloat(v / maxV)
            if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
        }
        return p
    }
}
