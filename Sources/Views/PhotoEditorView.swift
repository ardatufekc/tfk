import SwiftUI
import PhotosUI
import CoreImage
import Vision
import Photos

enum PhotoTool: String, CaseIterable, Identifiable {
    case adjust = "Ayarla", filter = "Filtre", crop = "Kırp", background = "Arka plan", text = "Metin", sticker = "Çıkartma"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .adjust: return "slider.horizontal.3"
        case .filter: return "camera.filters"
        case .crop: return "crop.rotate"
        case .background: return "person.crop.rectangle"
        case .text: return "textformat"
        case .sticker: return "face.smiling"
        }
    }
}

enum CropAspect: String, CaseIterable, Identifiable {
    case original = "Orijinal", free = "Kare", portrait = "9:16", fourFive = "4:5", landscape = "16:9", fourThree = "4:3"
    var id: String { rawValue }
    var ratio: Double? {
        switch self {
        case .original: return nil
        case .free: return 1
        case .portrait: return 9.0 / 16.0
        case .fourFive: return 4.0 / 5.0
        case .landscape: return 16.0 / 9.0
        case .fourThree: return 4.0 / 3.0
        }
    }
}

enum PhotoBackground: String, CaseIterable, Identifiable {
    case keep = "Orijinal", remove = "Şeffaf", color = "Renk", blur = "Bulanık"
    var id: String { rawValue }
}

@MainActor
final class PhotoEditorModel: ObservableObject {
    @Published var preview: UIImage?
    @Published var hasImage = false
    @Published var adjust = Adjustments() { didSet { refresh() } }
    @Published var filter: FilterPreset = .none { didSet { refresh() } }
    @Published var intensity = 1.0 { didSet { refresh() } }
    @Published var lutName = "" { didSet { refresh() } }
    @Published var texture = FilmTexture() { didSet { refresh() } }
    @Published var rotate90 = 0 { didSet { refresh() } }
    @Published var flipH = false { didSet { refresh() } }
    @Published var straighten = 0.0 { didSet { refresh() } }
    @Published var aspect: CropAspect = .original { didSet { refresh() } }
    @Published var zoom = 1.0 { didSet { refresh() } }
    @Published var pan = CGSize.zero { didSet { refresh() } }
    @Published var background: PhotoBackground = .keep { didSet { refresh() } }
    @Published var bgHex = "#FFFFFF" { didSet { refresh() } }
    @Published var texts: [TextItem] = [] { didSet { refresh() } }
    @Published var selectedText: UUID?
    @Published var busy: String?
    @Published var message: String?
    @Published var hasMask = false

    private var original: CIImage?
    private var previewBase: CIImage?
    private var mask: CIImage?
    private var previewMask: CIImage?
    private var renderTask: Task<Void, Never>?
    private let context = CIContext(options: [.cacheIntermediates: false])

    func load(_ item: PhotosPickerItem) async {
        busy = "Fotoğraf açılıyor…"
        defer { busy = nil }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let ui = UIImage(data: data)?.normalized(), let cg = ui.cgImage else {
            message = "Fotoğraf açılamadı."
            return
        }
        let img = CIImage(cgImage: cg)
        original = img
        let longSide = max(img.extent.width, img.extent.height)
        let k = min(1, 1400 / longSide)
        previewBase = img.transformed(by: CGAffineTransform(scaleX: k, y: k), highQualityDownsample: true)
        mask = nil
        previewMask = nil
        hasMask = false
        texts = []
        adjust = Adjustments()
        filter = .none
        lutName = ""
        texture = FilmTexture()
        rotate90 = 0; flipH = false; straighten = 0; zoom = 1; pan = .zero
        aspect = .original
        background = .keep
        hasImage = true
        refresh()
    }

    // MARK: Arka plan silme (Vision)

    func prepareMask() async -> Bool {
        if mask != nil { return true }
        guard let original else { return false }
        guard #available(iOS 17.0, *) else {
            message = "Arka plan silme iOS 17 ve üstünde çalışır."
            return false
        }
        busy = "Arka plan ayrılıyor…"
        defer { busy = nil }
        let result: CIImage? = await Task.detached(priority: .userInitiated) {
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(ciImage: original)
            do {
                try handler.perform([request])
                guard let obs = request.results?.first else { return nil }
                let buffer = try obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler)
                return CIImage(cvPixelBuffer: buffer)
            } catch {
                return nil
            }
        }.value
        guard let m = result else {
            message = "Fotoğrafta belirgin bir kişi ya da nesne bulunamadı."
            return false
        }
        mask = m
        if let pb = previewBase {
            let k = pb.extent.width / m.extent.width
            previewMask = m.transformed(by: CGAffineTransform(scaleX: k, y: k))
        }
        hasMask = true
        refresh()
        return true
    }

    // MARK: Çizim

    private func geometry(_ input: CIImage) -> CIImage {
        func normalize(_ i: CIImage) -> CIImage {
            i.transformed(by: CGAffineTransform(translationX: -i.extent.minX, y: -i.extent.minY))
        }
        var img = input
        for _ in 0..<(rotate90 % 4) { img = normalize(img.oriented(.right)) }
        if flipH { img = normalize(img.oriented(.upMirrored)) }

        if straighten != 0 {
            let e = img.extent
            let a = straighten * .pi / 180
            let ratio = Double(max(e.width, e.height) / min(e.width, e.height))
            let s = CGFloat(abs(cos(a)) + abs(sin(a)) * ratio)
            let m = CGAffineTransform(translationX: -e.midX, y: -e.midY)
                .concatenating(CGAffineTransform(rotationAngle: CGFloat(a)))
                .concatenating(CGAffineTransform(scaleX: s, y: s))
                .concatenating(CGAffineTransform(translationX: e.midX, y: e.midY))
            img = img.clampedToExtent().transformed(by: m).cropped(to: e)
        }

        let e = img.extent
        let r = aspect.ratio ?? Double(e.width / e.height)
        var w = e.width, h = e.height
        if Double(e.width / e.height) > r { w = e.height * CGFloat(r) } else { h = e.width / CGFloat(r) }
        let z = CGFloat(max(1, zoom))
        w /= z
        h /= z
        let cx = e.midX + CGFloat(pan.width) * (e.width - w) / 2
        let cy = e.midY - CGFloat(pan.height) * (e.height - h) / 2
        let rect = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h).integral.intersection(e)
        return normalize(img.cropped(to: rect))
    }

    private func compose(base: CIImage, mask: CIImage?) -> CIImage {
        var img = geometry(base)
        let canvas = img.extent
        img = ImageFX.adjust(img, adjust)
        img = ImageFX.filter(img, filter, intensity: intensity, lut: lutName)
        img = FilmFX.apply(img, texture, seed: 3)

        if background != .keep, let m = mask {
            let gm = geometry(m)
            let back: CIImage
            switch background {
            case .remove: back = CIImage(color: .clear).cropped(to: canvas)
            case .color: back = CIImage(color: CIColor(color: UIColor(hex: bgHex))).cropped(to: canvas)
            case .blur: back = ImageFX.blur(img, radius: Double(canvas.height) * 0.025)
            case .keep: back = img
            }
            img = img.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: back,
                kCIInputMaskImageKey: gm
            ]).cropped(to: canvas)
        }

        for t in texts {
            if let ti = TextRenderer.ciImage(for: t, canvas: canvas.size) {
                let placed = FrameRenderer.place(ti, canvas: canvas.size, fill: false, transform: t.transform, baseScale: 1)
                img = ImageFX.opacity(placed, t.transform.opacity).composited(over: img)
            }
        }
        return img.cropped(to: canvas)
    }

    func refresh() {
        guard let base = previewBase else { return }
        renderTask?.cancel()
        let m = previewMask
        renderTask = Task {
            try? await Task.sleep(nanoseconds: 15_000_000)
            if Task.isCancelled { return }
            let out = compose(base: base, mask: m)
            guard let cg = context.createCGImage(out, from: out.extent) else { return }
            preview = UIImage(cgImage: cg)
        }
    }

    // MARK: Kaydet

    func save() async {
        guard let original else { return }
        busy = "Kaydediliyor…"
        defer { busy = nil }
        let out = compose(base: original, mask: mask)
        let transparent = background == .remove && mask != nil
        guard let cg = context.createCGImage(out, from: out.extent, format: .RGBA8,
                                             colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else {
            message = "Görüntü oluşturulamadı."
            return
        }
        let ui = UIImage(cgImage: cg)
        guard let data = transparent ? ui.pngData() : ui.jpegData(compressionQuality: 0.95) else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            message = "Galeriye kaydetme izni yok. Ayarlar > ArdCut bölümünden izin verebilirsin."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .photo, data: data, options: nil)
            }
            message = "Galeriye kaydedildi ✓"
        } catch {
            message = "Kaydedilemedi: \(error.localizedDescription)"
        }
    }

    // MARK: Metin ve çıkartma

    func addText(_ text: String = "Metin", style: TextStyle = TextStyle(fontName: "Montserrat-Thin", bold: true, size: 0.06)) {
        let item = TextItem(text: text, start: 0, end: 1, style: style, transform: Transform2D())
        texts.append(item)
        selectedText = item.id
    }

    func addSticker(_ emoji: String) {
        var st = TextStyle()
        st.size = 0.12
        st.shadow = false
        let item = TextItem(text: emoji, start: 0, end: 1, style: st, transform: Transform2D(x: 0, y: -0.15))
        texts.append(item)
        selectedText = item.id
    }

    var selectedIndex: Int? { texts.firstIndex { $0.id == selectedText } }
}

struct PhotoEditorView: View {
    @StateObject private var model = PhotoEditorModel()
    @Environment(\.dismiss) private var dismiss
    @State private var tool: PhotoTool = .adjust
    @State private var pickerItem: PhotosPickerItem?
    @State private var dragStart: CGSize?
    @State private var zoomStart: Double?
    @State private var textDragStart: (UUID, Double, Double)?

    private let stickers = ["😀", "😂", "😍", "😎", "🔥", "❤️", "💯", "✨", "⭐️", "🎉", "👍", "👏", "🙌", "💥",
                            "⚡️", "🌈", "☀️", "🌙", "🎬", "🎵", "🎧", "📸", "📍", "🚀", "💎", "🏆", "🍕", "☕️",
                            "🌸", "🌊", "🐶", "🦋", "👀", "💬", "✅", "❌", "➡️", "⬆️", "💡", "🎁"]

    var body: some View {
        VStack(spacing: 0) {
            topBar
            previewArea
                .frame(maxHeight: .infinity)
            if model.hasImage {
                toolPanel
                    .frame(height: tool == .filter ? 270 : 190)
                    .background(Theme.panel)
                toolTabs
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .onChange(of: pickerItem) { item in
            guard let item else { return }
            Task { await model.load(item) }
        }
        .overlay {
            if let b = model.busy {
                ZStack {
                    Color.black.opacity(0.45).ignoresSafeArea()
                    VStack(spacing: 12) { ProgressView(); Text(b).font(.subheadline) }
                        .padding(24)
                        .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("Tamam", role: .cancel) {}
        }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).frame(width: 34, height: 34)
            }
            Spacer()
            if model.hasImage {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Image(systemName: "photo.badge.plus").font(.system(size: 17))
                }
                Button {
                    Task { await model.save() }
                } label: {
                    Text("Kaydet")
                        .font(.system(size: 14, weight: .bold))
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(Theme.gradient, in: Capsule())
                        .foregroundStyle(.white)
                }
                .padding(.leading, 8)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var previewArea: some View {
        if let img = model.preview, model.hasImage {
            GeometryReader { geo in
                let scale = min((geo.size.width - 24) / img.size.width, (geo.size.height - 16) / img.size.height)
                let w = img.size.width * scale, h = img.size.height * scale
                ZStack {
                    CheckerBoard().opacity(model.background == .remove ? 1 : 0)
                    Image(uiImage: img).resizable().frame(width: w, height: h)
                    if tool == .text || tool == .sticker, let i = model.selectedIndex {
                        let t = model.texts[i]
                        let ti = TextRenderer.image(for: t, canvas: img.size)
                        Rectangle()
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                            .frame(width: ti.size.width * scale * CGFloat(t.transform.scale) + 8,
                                   height: ti.size.height * scale * CGFloat(t.transform.scale) + 8)
                            .rotationEffect(.degrees(t.transform.rotation))
                            .position(x: w / 2 + CGFloat(t.transform.x) * w, y: h / 2 + CGFloat(t.transform.y) * h)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: w, height: h)
                .contentShape(Rectangle())
                .gesture(dragGesture(w: w, h: h))
                .simultaneousGesture(pinchGesture())
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
        } else {
            VStack(spacing: 16) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 30, weight: .bold))
                            .frame(width: 76, height: 76)
                            .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 22))
                        Text("Fotoğraf seç").font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                }
                Text("Renk, filtre, kırpma, arka plan silme, yazı ve çıkartma")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func dragGesture(w: CGFloat, h: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { g in
                switch tool {
                case .crop:
                    if dragStart == nil { dragStart = model.pan }
                    guard let s = dragStart, model.zoom > 1 || model.aspect != .original else { return }
                    model.pan = CGSize(width: clamp(s.width - g.translation.width / w * 2, -1, 1),
                                       height: clamp(s.height - g.translation.height / h * 2, -1, 1))
                case .text, .sticker:
                    guard let i = model.selectedIndex else { return }
                    if textDragStart == nil {
                        textDragStart = (model.texts[i].id, model.texts[i].transform.x, model.texts[i].transform.y)
                    }
                    guard let s = textDragStart else { return }
                    model.texts[i].transform.x = clamp(s.1 + Double(g.translation.width / w), -0.5, 0.5)
                    model.texts[i].transform.y = clamp(s.2 + Double(g.translation.height / h), -0.5, 0.5)
                default:
                    break
                }
            }
            .onEnded { _ in
                dragStart = nil
                textDragStart = nil
            }
    }

    private func pinchGesture() -> some Gesture {
        MagnificationGesture()
            .onChanged { v in
                switch tool {
                case .crop:
                    if zoomStart == nil { zoomStart = model.zoom }
                    model.zoom = clamp((zoomStart ?? 1) * Double(v), 1, 6)
                case .text, .sticker:
                    guard let i = model.selectedIndex else { return }
                    if zoomStart == nil { zoomStart = model.texts[i].transform.scale }
                    model.texts[i].transform.scale = clamp((zoomStart ?? 1) * Double(v), 0.2, 6)
                default:
                    break
                }
            }
            .onEnded { _ in zoomStart = nil }
    }

    // MARK: Araç paneli

    @ViewBuilder private var toolPanel: some View {
        switch tool {
        case .adjust: adjustPanel
        case .filter: filterPanel
        case .crop: cropPanel
        case .background: backgroundPanel
        case .text: textPanel
        case .sticker: stickerPanel
        }
    }

    private var adjustPanel: some View {
        let rows: [(String, WritableKeyPath<Adjustments, Double>, ClosedRange<Double>)] = [
            ("Parlaklık", \.brightness, -1...1), ("Kontrast", \.contrast, -1...1), ("Doygunluk", \.saturation, -1...1),
            ("Pozlama", \.exposure, -1...1), ("Sıcaklık", \.warmth, -1...1), ("Ton", \.tint, -1...1),
            ("Açık tonlar", \.highlights, -1...0), ("Gölgeler", \.shadows, -1...1), ("Vinyet", \.vignette, 0...1),
            ("Keskinlik", \.sharpen, 0...1)
        ]
        return ScrollView {
            VStack(spacing: 10) {
                ForEach(rows, id: \.0) { row in
                    SliderRow(title: row.0, value: Binding(get: { model.adjust[keyPath: row.1] },
                                                           set: { model.adjust[keyPath: row.1] = $0 }),
                              range: row.2, format: { String(format: "%+.0f", $0 * 100) }, resetValue: 0)
                }
                Button("Sıfırla") { model.adjust = Adjustments() }.font(.system(size: 13, weight: .semibold))
            }
            .padding(16)
        }
    }

    private var filterPanel: some View {
        VStack(spacing: 10) {
            SavedLooksRow(model: model)
            LookPicker(filter: $model.filter, lutName: $model.lutName, intensity: $model.intensity, texture: $model.texture)
        }
        .padding(.vertical, 10)
    }

    private var cropPanel: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CropAspect.allCases) { a in
                        Button(a.rawValue) { model.aspect = a; model.pan = .zero }
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(model.aspect == a ? Theme.accent : Theme.panelHigh, in: Capsule())
                            .foregroundStyle(.white)
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            SliderRow(title: "Düzelt", value: $model.straighten, range: -45...45, format: { String(format: "%.0f°", $0) }, resetValue: 0)
                .padding(.horizontal, 16)
            HStack(spacing: 24) {
                Button { model.rotate90 = (model.rotate90 + 1) % 4 } label: { Label("Döndür", systemImage: "rotate.right") }
                Button { model.flipH.toggle() } label: { Label("Aynala", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                Button { model.zoom = 1; model.pan = .zero; model.straighten = 0 } label: { Label("Sıfırla", systemImage: "arrow.counterclockwise") }
            }
            .font(.system(size: 13, weight: .semibold))
            Text("Kırpmak için önizlemede iki parmakla yakınlaştır, sürükleyerek kaydır.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 14)
    }

    private var backgroundPanel: some View {
        VStack(spacing: 12) {
            Picker("", selection: Binding(get: { model.background }, set: { v in
                Task {
                    if v == .keep { model.background = .keep; return }
                    if await model.prepareMask() { model.background = v }
                }
            })) {
                ForEach(PhotoBackground.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            if model.background == .color {
                ColorSwatches(hex: $model.bgHex)
            }
            Text(model.background == .remove
                 ? "Arka plan şeffaf kaydedilir (PNG)."
                 : "Yapay zekâ kişiyi ya da nesneyi arka plandan ayırır. İşlem telefonda yapılır.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 20)
        }
        .padding(.vertical, 14)
    }

    @ViewBuilder private var textPanel: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button { model.addText() } label: { Label("Metin ekle", systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(TextPresets.all) { p in
                            Button(p.title) {
                                if let i = model.selectedIndex {
                                    var st = p.style
                                    st.size = model.texts[i].style.size
                                    model.texts[i].style = st
                                } else {
                                    model.addText(style: p.style)
                                }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 16)
            if let i = model.selectedIndex {
                HStack {
                    TextField("Metin", text: Binding(get: { model.texts[i].text }, set: { model.texts[i].text = $0 }))
                        .padding(8)
                        .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 8))
                    Button(role: .destructive) {
                        model.texts.remove(at: i)
                        model.selectedText = nil
                    } label: { Image(systemName: "trash") }
                }
                .padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(FontLibrary.bundled + FontLibrary.system.prefix(10)) { f in
                            Button {
                                model.texts[i].style.fontName = f.name
                            } label: {
                                Text(f.title)
                                    .font(Font(FontLibrary.font(TextStyle(fontName: f.name, bold: true), size: 13) as CTFont))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(model.texts[i].style.fontName == f.name ? Theme.accent : Theme.panelHigh, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                ColorSwatches(hex: Binding(get: { model.texts[i].style.colorHex }, set: { model.texts[i].style.colorHex = $0 }))
            } else {
                Text("Metin ekle ya da önizlemede bir metne dokun.")
                    .font(.caption).foregroundStyle(.secondary)
                textChips
            }
        }
        .padding(.vertical, 10)
    }

    private var textChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.texts) { t in
                    Button(t.text) { model.selectedText = t.id }
                        .font(.system(size: 12, weight: .semibold))
                        .buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var stickerPanel: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 8) {
                ForEach(stickers, id: \.self) { e in
                    Button { model.addSticker(e) } label: {
                        Text(e).font(.system(size: 30)).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
    }

    private var toolTabs: some View {
        HStack(spacing: 0) {
            ForEach(PhotoTool.allCases) { t in
                ToolButton(icon: t.icon, title: t.rawValue, active: tool == t) { tool = t }
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 64)
        .background(Theme.panel)
    }
}

/// Şeffaf alanları göstermek için dama deseni
struct CheckerBoard: View {
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 12
            var y: CGFloat = 0
            var row = 0
            while y < size.height {
                var x: CGFloat = row % 2 == 0 ? 0 : s
                while x < size.width {
                    ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(Color(white: 0.25)))
                    x += s * 2
                }
                y += s
                row += 1
            }
        }
        .background(Color(white: 0.18))
    }
}


// MARK: - Kaydedilen ayarlar ("Benim ayarım")

struct SavedLook: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var adjust: Adjustments
    var filter: FilterPreset
    var intensity: Double
    var lutName: String
    var texture: FilmTexture
}

enum SavedLookStore {
    static var url: URL { MediaStore.documents.appendingPathComponent("photo-looks.json") }
    static func load() -> [SavedLook] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([SavedLook].self, from: d)) ?? []
    }
    static func save(_ looks: [SavedLook]) {
        if let d = try? JSONEncoder().encode(looks) { try? d.write(to: url, options: .atomic) }
    }
}

struct SavedLooksRow: View {
    @ObservedObject var model: PhotoEditorModel
    @State private var looks: [SavedLook] = SavedLookStore.load()
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { name = ""; naming = true } label: {
                    Label("Ayarımı kaydet", systemImage: "bookmark")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Theme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                ForEach(looks) { l in
                    Button {
                        model.adjust = l.adjust
                        model.filter = l.filter
                        model.intensity = l.intensity
                        model.lutName = l.lutName
                        model.texture = l.texture
                    } label: {
                        Text(l.name)
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Theme.panelHigh, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            looks.removeAll { $0.id == l.id }
                            SavedLookStore.save(looks)
                        } label: { Label("Sil", systemImage: "trash") }
                    }
                }
            }
            .padding(.horizontal, 16)
            .foregroundStyle(.white)
        }
        .alert("Ayarı kaydet", isPresented: $naming) {
            TextField("Ad (ör. Story gece)", text: $name)
            Button("Kaydet") {
                looks.append(SavedLook(name: name.isEmpty ? "Ayarım \(looks.count + 1)" : name, adjust: model.adjust,
                                       filter: model.filter, intensity: model.intensity, lutName: model.lutName, texture: model.texture))
                SavedLookStore.save(looks)
            }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Renk, ayarlar ve film dokusu kaydedilir; sonraki fotoğrafa tek dokunuşla uygularsın.")
        }
    }
}
