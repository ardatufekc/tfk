import SwiftUI
import AVFoundation

private func pct(_ v: Double) -> String { String(format: "%.0f%%", v * 100) }
private func secs(_ v: Double) -> String { String(format: "%.1fs", v) }

extension EditorViewModel {
    /// Seçili klip ya da katman için ortak alan bağlaması
    func media<T>(_ c: WritableKeyPath<Clip, T>, _ l: WritableKeyPath<OverlayLayer, T>, _ fallback: T) -> Binding<T> {
        visual(c, l, fallback)
    }
}

// MARK: - Maske

struct MaskSheet: View {
    @ObservedObject var vm: EditorViewModel

    var body: some View {
        let m = vm.media(\.mask, \.mask, MaskSettings())
        VStack(spacing: 12) {
            SheetHeader(title: "Maske")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(MaskKind.allCases) { k in
                        Button {
                            m.wrappedValue.kind = k
                            vm.endLive()
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: k.icon)
                                    .font(.system(size: 20))
                                    .frame(width: 54, height: 54)
                                    .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(m.wrappedValue.kind == k ? Theme.accent : .clear, lineWidth: 3))
                                Text(k.title).font(.system(size: 11, weight: .medium))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
            }
            if m.wrappedValue.kind != .none {
                ScrollView {
                    VStack(spacing: 10) {
                        SliderRow(title: "Boyut", value: m.size, range: 0.05...2, format: pct, onEnd: { vm.endLive() })
                        if m.wrappedValue.kind == .circle || m.wrappedValue.kind == .rect {
                            SliderRow(title: "En/boy", value: m.aspect, range: 0.2...4, format: { String(format: "%.1f", $0) },
                                      onEnd: { vm.endLive() }, resetValue: 1)
                        }
                        SliderRow(title: "Yumuşaklık", value: m.feather, range: 0...1, format: pct, onEnd: { vm.endLive() })
                        SliderRow(title: "Yatay", value: m.x, range: -0.5...0.5, format: { String(format: "%+.0f", $0 * 100) },
                                  onEnd: { vm.endLive() }, resetValue: 0)
                        SliderRow(title: "Dikey", value: m.y, range: -0.5...0.5, format: { String(format: "%+.0f", $0 * 100) },
                                  onEnd: { vm.endLive() }, resetValue: 0)
                        SliderRow(title: "Döndür", value: m.rotation, range: -180...180, format: { String(format: "%.0f°", $0) },
                                  onEnd: { vm.endLive() }, resetValue: 0)
                        Toggle("Ters çevir", isOn: Binding(get: { m.wrappedValue.invert }, set: { m.wrappedValue.invert = $0; vm.endLive() }))
                            .font(.system(size: 14, weight: .medium))
                    }
                    .padding(.horizontal, 18)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Kırp ve aynala

struct CropSheet: View {
    @ObservedObject var vm: EditorViewModel

    private let presets: [(String, Double?)] = [("Serbest", nil), ("1:1", 1), ("9:16", 9.0 / 16.0), ("4:5", 0.8), ("16:9", 16.0 / 9.0), ("4:3", 4.0 / 3.0)]

    var body: some View {
        let crop = vm.media(\.crop, \.crop, CropRect())
        let fh = vm.media(\.flipH, \.flipH, false)
        let fv = vm.media(\.flipV, \.flipV, false)
        let dims = sourceSize
        VStack(spacing: 12) {
            SheetHeader(title: "Kırp ve aynala")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presets, id: \.0) { p in
                        Button(p.0) {
                            crop.wrappedValue = rect(for: p.1, size: dims)
                            vm.endLive()
                        }
                        .buttonStyle(.bordered)
                        .font(.system(size: 13, weight: .semibold))
                    }
                }
                .padding(.horizontal, 18)
            }
            VStack(spacing: 10) {
                SliderRow(title: "Yakınlık", value: Binding(get: { 1 / max(crop.wrappedValue.w, crop.wrappedValue.h) },
                                                             set: { z in
                    var r = crop.wrappedValue
                    let ratio = r.w / max(0.0001, r.h)
                    let cx = r.x + r.w / 2, cy = r.y + r.h / 2
                    var w = 1 / z, h = w / ratio
                    if h > 1 { h = 1 / z; w = h * ratio }
                    r.w = min(1, w); r.h = min(1, h)
                    r.x = clamp(cx - r.w / 2, 0, 1 - r.w); r.y = clamp(cy - r.h / 2, 0, 1 - r.h)
                    crop.wrappedValue = r
                }), range: 1...4, format: { String(format: "%.1fx", $0) }, onEnd: { vm.endLive() }, resetValue: 1)
                SliderRow(title: "Yatay", value: Binding(get: { crop.wrappedValue.x }, set: { crop.wrappedValue.x = clamp($0, 0, 1 - crop.wrappedValue.w) }),
                          range: 0...1, format: pct, onEnd: { vm.endLive() })
                SliderRow(title: "Dikey", value: Binding(get: { crop.wrappedValue.y }, set: { crop.wrappedValue.y = clamp($0, 0, 1 - crop.wrappedValue.h) }),
                          range: 0...1, format: pct, onEnd: { vm.endLive() })
                HStack(spacing: 20) {
                    Button { fh.wrappedValue.toggle(); vm.endLive() } label: { Label("Yatay aynala", systemImage: "arrow.left.and.right") }
                    Button { fv.wrappedValue.toggle(); vm.endLive() } label: { Label("Dikey aynala", systemImage: "arrow.up.and.down") }
                    Button {
                        if var t = vm.currentTransform() { t.rotation = (t.rotation + 90).truncatingRemainder(dividingBy: 360); vm.setTransform(t); vm.endLive() }
                    } label: { Label("90°", systemImage: "rotate.right") }
                }
                .font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 18)
            Spacer(minLength: 0)
        }
    }

    private var sourceSize: CGSize {
        if let c = vm.selectedClip { return CGSize(width: c.pixelWidth, height: c.pixelHeight) }
        if let l = vm.selectedLayer { return CGSize(width: l.pixelWidth, height: l.pixelHeight) }
        return CGSize(width: 1, height: 1)
    }

    private func rect(for ratio: Double?, size: CGSize) -> CropRect {
        guard let r = ratio, size.width > 0, size.height > 0 else { return CropRect() }
        let src = Double(size.width / size.height)
        if src > r {
            let w = r / src
            return CropRect(x: (1 - w) / 2, y: 0, w: w, h: 1)
        } else {
            let h = src / r
            return CropRect(x: 0, y: (1 - h) / 2, w: 1, h: h)
        }
    }
}

// MARK: - Animasyon

struct ClipAnimationSheet: View {
    @ObservedObject var vm: EditorViewModel

    var body: some View {
        let a = vm.media(\.animation, \.animation, ClipAnimation())
        VStack(alignment: .leading, spacing: 12) {
            SheetHeader(title: "Animasyon")
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    row("Giriş", options: ClipAnimKind.allCases.map { ($0.rawValue, $0.title) }, selected: a.wrappedValue.inKind.rawValue) {
                        a.wrappedValue.inKind = ClipAnimKind(rawValue: $0) ?? .none; vm.endLive()
                    }
                    if a.wrappedValue.inKind != .none {
                        SliderRow(title: "Giriş süresi", value: a.inDuration, range: 0.1...3, format: secs, onEnd: { vm.endLive() })
                    }
                    row("Çıkış", options: ClipAnimKind.allCases.map { ($0.rawValue, $0.title) }, selected: a.wrappedValue.outKind.rawValue) {
                        a.wrappedValue.outKind = ClipAnimKind(rawValue: $0) ?? .none; vm.endLive()
                    }
                    if a.wrappedValue.outKind != .none {
                        SliderRow(title: "Çıkış süresi", value: a.outDuration, range: 0.1...3, format: secs, onEnd: { vm.endLive() })
                    }
                    row("Döngü", options: ClipLoopKind.allCases.map { ($0.rawValue, $0.title) }, selected: a.wrappedValue.loop.rawValue) {
                        a.wrappedValue.loop = ClipLoopKind(rawValue: $0) ?? .none; vm.endLive()
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    private func row(_ title: String, options: [(String, String)], selected: String, pick: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options, id: \.0) { o in
                        Button(o.1) { pick(o.0) }
                            .buttonStyle(.bordered)
                            .tint(selected == o.0 ? Theme.accent : .gray)
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
            }
        }
    }
}

// MARK: - Efekt

struct EffectSheet: View {
    @ObservedObject var vm: EditorViewModel

    var body: some View {
        let fx = vm.media(\.effect, \.effect, VideoEffect.none)
        let k = vm.media(\.effectIntensity, \.effectIntensity, 1)
        VStack(spacing: 12) {
            SheetHeader(title: "Efekt")
            if fx.wrappedValue != .none {
                SliderRow(title: "Yoğunluk", value: k, range: 0.1...1.5, format: pct, onEnd: { vm.endLive() }, resetValue: 1)
                    .padding(.horizontal, 18)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 10)], spacing: 12) {
                    ForEach(VideoEffect.allCases) { e in
                        Button {
                            fx.wrappedValue = e
                            vm.endLive()
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: e.icon)
                                    .font(.system(size: 20))
                                    .frame(width: 58, height: 58)
                                    .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(fx.wrappedValue == e ? Theme.accent : .clear, lineWidth: 3))
                                Text(e.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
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

// MARK: - Ses efektleri

struct VoiceEffectSheet: View {
    @ObservedObject var vm: EditorViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            SheetHeader(title: "Ses efekti")
            Text("Efekt sesin yeni bir kopyasına uygulanır, istersen Geri al ile dönebilirsin.")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 18)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 10)], spacing: 12) {
                    ForEach(VoicePreset.allCases) { p in
                        Button {
                            dismiss()
                            Task { await vm.applyVoicePreset(p) }
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: p.icon)
                                    .font(.system(size: 20))
                                    .frame(width: 58, height: 58)
                                    .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 12))
                                Text(p.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }
}

// MARK: - Vuruşlar

struct BeatSheet: View {
    @ObservedObject var vm: EditorViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let count = vm.selectedAudioIndex.map { vm.project.audios[$0].beats.count } ?? 0
        VStack(spacing: 14) {
            SheetHeader(title: "Vuruşlar")
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    dismiss()
                    Task { await vm.detectBeatsForSelectedAudio() }
                } label: {
                    Label(count > 0 ? "Vuruşları yeniden bul (\(count))" : "Vuruşları otomatik bul", systemImage: "waveform.badge.magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                if count > 0 {
                    Text("Klipleri vuruşa hizala").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        ForEach([1, 2, 4, 8], id: \.self) { n in
                            Button(n == 1 ? "Her vuruş" : "\(n) vuruşta bir") {
                                vm.alignClipsToBeats(every: n)
                                dismiss()
                            }
                            .buttonStyle(.bordered)
                            .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    Button(role: .destructive) {
                        if let i = vm.selectedAudioIndex { vm.edit { $0.audios[i].beats = [] } }
                    } label: { Label("İşaretleri sil", systemImage: "trash") }
                    .font(.system(size: 13, weight: .semibold))
                }
                Text("Vuruşlar zaman çizelgesinde nokta olarak görünür; mıknatıs açıkken klipler ve yazılar bu noktalara yapışır.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Metinden sese

struct TTSSheet: View {
    @ObservedObject var vm: EditorViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var voiceID = ""
    @State private var rate: Double = Double(AVSpeechUtteranceDefaultSpeechRate)
    @State private var pitch: Double = 1
    @State private var language = "tr"

    var body: some View {
        let voices = SpeechMaker.voices(language: language)
        VStack(spacing: 14) {
            SheetHeader(title: "Metinden ses")
            VStack(alignment: .leading, spacing: 12) {
                Picker("", selection: $language) {
                    Text("Türkçe").tag("tr")
                    Text("English").tag("en")
                }
                .pickerStyle(.segmented)
                if voices.isEmpty {
                    Text("Bu dilde ses yok. Ayarlar > Erişilebilirlik > Seslendirilen İçerik > Sesler bölümünden indirebilirsin.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Picker("Ses", selection: $voiceID) {
                        ForEach(voices, id: \.identifier) { v in
                            Text("\(v.name)\(v.quality == .enhanced || v.quality == .premium ? " ✦" : "")").tag(v.identifier)
                        }
                    }
                    .pickerStyle(.menu)
                }
                SliderRow(title: "Hız", value: $rate, range: Double(AVSpeechUtteranceMinimumSpeechRate)...Double(AVSpeechUtteranceMaximumSpeechRate),
                          format: { String(format: "%.2f", $0) })
                SliderRow(title: "Ton", value: $pitch, range: 0.5...2, format: { String(format: "%.1f", $0) }, resetValue: 1)
                Button {
                    let v = voices.first { $0.identifier == voiceID } ?? voices.first
                    dismiss()
                    Task { await vm.speakSelectedText(voice: v, rate: Float(rate), pitch: Float(pitch)) }
                } label: {
                    Text("Seslendir ve ekle")
                        .font(.system(size: 15, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            Spacer(minLength: 0)
        }
        .onAppear { if voiceID.isEmpty { voiceID = voices.first?.identifier ?? "" } }
    }
}
