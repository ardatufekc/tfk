import Foundation
import CoreGraphics

// MARK: - Temel tipler

enum MediaKind: String, Codable {
    case video, image
}

/// Bir öğenin tuval üzerindeki yerleşimi.
/// x / y: tuval merkezinden kaydırma (tuval genişliği/yüksekliği oranında, aşağı ve sağ pozitif)
struct Transform2D: Codable, Equatable {
    var x: Double = 0
    var y: Double = 0
    var scale: Double = 1
    var rotation: Double = 0
    var opacity: Double = 1

    func lerp(to o: Transform2D, _ t: Double) -> Transform2D {
        Transform2D(x: x + (o.x - x) * t,
                    y: y + (o.y - y) * t,
                    scale: scale + (o.scale - scale) * t,
                    rotation: rotation + (o.rotation - rotation) * t,
                    opacity: opacity + (o.opacity - opacity) * t)
    }
}

struct Keyframe<Value: Codable & Equatable>: Codable, Equatable {
    /// Öğenin başlangıcına göre saniye
    var time: Double
    var value: Value
}

struct Adjustments: Codable, Equatable {
    var brightness = 0.0
    var contrast = 0.0
    var saturation = 0.0
    var exposure = 0.0
    var warmth = 0.0
    var tint = 0.0
    var highlights = 0.0
    var shadows = 0.0
    var vignette = 0.0
    var sharpen = 0.0

    var isIdentity: Bool { self == Adjustments() }
}

enum FilterPreset: String, Codable, CaseIterable, Identifiable {
    case none, vivid, warm, cool, cinematic, vintage, drama, fade, mono, noir, chrome, instant, process, tonal, transfer
    // Sinema
    case tealOrange, blockbuster, bleach, moody, cineNoir, neonNight, desert, matrix, arctic, goldenHour, pastelCine, thriller
    // Film
    case kodak2383, portra, eterna, ektar, cinestill, triX, matte
    // Story
    case instaGlow, pastel, analog, flashNight, summer, winter, peach, cleanSkin, softBW, y2k
    // Kullanıcının .cube dosyası
    case custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "Yok"
        case .vivid: return "Canlı"
        case .warm: return "Sıcak"
        case .cool: return "Soğuk"
        case .cinematic: return "Sinema"
        case .vintage: return "Vintage"
        case .drama: return "Dram"
        case .fade: return "Soluk"
        case .mono: return "Mono"
        case .noir: return "Noir"
        case .chrome: return "Krom"
        case .instant: return "Polaroid"
        case .process: return "Proses"
        case .tonal: return "Tonal"
        case .transfer: return "Retro"
        case .tealOrange: return "Teal & Orange"
        case .blockbuster: return "Blockbuster"
        case .bleach: return "Bleach Bypass"
        case .moody: return "Moody"
        case .cineNoir: return "Sinema Noir"
        case .neonNight: return "Neon Gece"
        case .desert: return "Çöl"
        case .matrix: return "Matrix"
        case .arctic: return "Kuzey"
        case .goldenHour: return "Altın Saat"
        case .pastelCine: return "Pastel Sinema"
        case .thriller: return "Gerilim"
        case .kodak2383: return "Kodak 2383"
        case .portra: return "Portra 400"
        case .eterna: return "Eterna"
        case .ektar: return "Ektar 100"
        case .cinestill: return "CineStill 800T"
        case .triX: return "Tri-X S/B"
        case .matte: return "Matte"
        case .instaGlow: return "Parlak"
        case .pastel: return "Pastel"
        case .analog: return "Analog"
        case .flashNight: return "Flaş Gece"
        case .summer: return "Sıcak Yaz"
        case .winter: return "Soğuk Kış"
        case .peach: return "Şeftali"
        case .cleanSkin: return "Temiz Ten"
        case .softBW: return "Yumuşak S/B"
        case .y2k: return "Y2K"
        case .custom: return "LUT"
        }
    }
}

enum BlendMode: String, Codable, CaseIterable, Identifiable {
    case normal, screen, multiply, overlay, softLight, add, lighten, darken, difference
    var id: String { rawValue }
    var title: String {
        switch self {
        case .normal: return "Normal"
        case .screen: return "Ekran"
        case .multiply: return "Çarp"
        case .overlay: return "Kaplama"
        case .softLight: return "Yumuşak ışık"
        case .add: return "Ekle"
        case .lighten: return "Aydınlat"
        case .darken: return "Koyulaştır"
        case .difference: return "Fark"
        }
    }
    var ciName: String? {
        switch self {
        case .normal: return nil
        case .screen: return "CIScreenBlendMode"
        case .multiply: return "CIMultiplyBlendMode"
        case .overlay: return "CIOverlayBlendMode"
        case .softLight: return "CISoftLightBlendMode"
        case .add: return "CIAdditionCompositing"
        case .lighten: return "CILightenBlendMode"
        case .darken: return "CIDarkenBlendMode"
        case .difference: return "CIDifferenceBlendMode"
        }
    }
}

struct ChromaKey: Codable, Equatable {
    var enabled = false
    /// Silinecek rengin tonu (derece). 120 = yeşil, 230 = mavi
    var hue = 120.0
    var tolerance = 0.3
    var softness = 0.15
}

enum TransitionKind: String, Codable, CaseIterable, Identifiable {
    case none
    // Temel
    case crossfade, fadeBlack, fadeWhite, blur, dissolve
    // Hareket
    case slideLeft, slideRight, slideUp, slideDown
    case coverLeft, coverRight, coverUp, coverDown
    case revealLeft, revealUp
    // Zoom ve dönme
    case zoomIn, zoomOut, zoomBlur, spin, swirl
    // Silme ve maske
    case wipe, wipeRight, wipeUp, wipeDown, circleOpen, circleClose, curtain, bars
    // Efekt
    case flash, glitch, pixelate, shake, ripple, pageCurl, copyMachine

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "Yok"
        case .crossfade: return "Çapraz"
        case .fadeBlack: return "Siyah"
        case .fadeWhite: return "Beyaz"
        case .blur: return "Bulanık"
        case .dissolve: return "Erime"
        case .slideLeft: return "Sola it"
        case .slideRight: return "Sağa it"
        case .slideUp: return "Yukarı it"
        case .slideDown: return "Aşağı it"
        case .coverLeft: return "Soldan ört"
        case .coverRight: return "Sağdan ört"
        case .coverUp: return "Alttan ört"
        case .coverDown: return "Üstten ört"
        case .revealLeft: return "Sola aç"
        case .revealUp: return "Yukarı aç"
        case .zoomIn: return "Yakınlaş"
        case .zoomOut: return "Uzaklaş"
        case .zoomBlur: return "Zoom blur"
        case .spin: return "Dönme"
        case .swirl: return "Girdap"
        case .wipe: return "Silme"
        case .wipeRight: return "Sağa sil"
        case .wipeUp: return "Yukarı sil"
        case .wipeDown: return "Aşağı sil"
        case .circleOpen: return "Daire aç"
        case .circleClose: return "Daire kapa"
        case .curtain: return "Perde"
        case .bars: return "Şeritler"
        case .flash: return "Flaş"
        case .glitch: return "Glitch"
        case .pixelate: return "Piksel"
        case .shake: return "Sarsıntı"
        case .ripple: return "Dalga"
        case .pageCurl: return "Sayfa"
        case .copyMachine: return "Tarayıcı"
        }
    }
    var icon: String {
        switch self {
        case .none: return "nosign"
        case .crossfade, .dissolve: return "square.on.square"
        case .fadeBlack: return "circle.lefthalf.filled"
        case .fadeWhite, .flash: return "sun.max"
        case .blur, .zoomBlur: return "aqi.medium"
        case .slideLeft, .coverLeft, .revealLeft: return "arrow.left.square"
        case .slideRight, .coverRight: return "arrow.right.square"
        case .slideUp, .coverUp, .revealUp: return "arrow.up.square"
        case .slideDown, .coverDown: return "arrow.down.square"
        case .zoomIn: return "plus.magnifyingglass"
        case .zoomOut: return "minus.magnifyingglass"
        case .spin: return "arrow.clockwise"
        case .swirl: return "tornado"
        case .wipe, .wipeRight: return "rectangle.righthalf.inset.filled"
        case .wipeUp, .wipeDown: return "rectangle.bottomhalf.inset.filled"
        case .circleOpen, .circleClose: return "circle.dashed"
        case .curtain: return "theatermasks"
        case .bars: return "line.3.horizontal"
        case .glitch: return "waveform.path.ecg"
        case .pixelate: return "square.grid.3x3"
        case .shake: return "iphone.radiowaves.left.and.right"
        case .ripple: return "water.waves"
        case .pageCurl: return "book"
        case .copyMachine: return "scanner"
        }
    }
}

struct Transition: Codable, Equatable {
    var kind: TransitionKind = .none
    var duration = 0.5
}

enum FitMode: String, Codable, CaseIterable, Identifiable {
    case fill, fit
    var id: String { rawValue }
    var title: String { self == .fit ? "Sığdır" : "Doldur" }
}

// MARK: - İleri düzey klip ayarları

enum SpeedCurve: String, Codable, CaseIterable, Identifiable {
    case none, montage, hero, bullet, jumpCut, flashIn, flashOut, rampUp, rampDown
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "Sabit"
        case .montage: return "Montaj"
        case .hero: return "Kahraman"
        case .bullet: return "Mermi"
        case .jumpCut: return "Atlama"
        case .flashIn: return "Hızlı giriş"
        case .flashOut: return "Hızlı çıkış"
        case .rampUp: return "Hızlan"
        case .rampDown: return "Yavaşla"
        }
    }
    /// 0...1 aralığında 11 noktadaki hız çarpanı
    var points: [Double] {
        switch self {
        case .none: return Array(repeating: 1, count: 11)
        case .montage: return [1.8, 1.8, 1.6, 0.6, 0.4, 0.4, 0.6, 1.6, 1.8, 1.8, 1.8]
        case .hero: return [1.5, 1.5, 1.2, 0.3, 0.25, 0.25, 0.3, 1.2, 1.5, 1.5, 1.5]
        case .bullet: return [2.5, 2.5, 2.0, 0.2, 0.15, 0.15, 0.2, 2.0, 2.5, 2.5, 2.5]
        case .jumpCut: return [1, 1, 1, 3, 3, 1, 1, 3, 3, 1, 1]
        case .flashIn: return [3, 2.5, 2, 1.5, 1, 1, 1, 1, 1, 1, 1]
        case .flashOut: return [1, 1, 1, 1, 1, 1, 1.5, 2, 2.5, 3, 3]
        case .rampUp: return [0.5, 0.6, 0.7, 0.85, 1, 1.2, 1.4, 1.7, 2, 2.4, 2.8]
        case .rampDown: return [2.8, 2.4, 2, 1.7, 1.4, 1.2, 1, 0.85, 0.7, 0.6, 0.5]
        }
    }
    static let segments = 10
    /// k. parçanın ortalama hız çarpanı
    func factor(_ k: Int) -> Double {
        let p = points
        return max(0.05, (p[k] + p[k + 1]) / 2)
    }
}

enum MaskKind: String, Codable, CaseIterable, Identifiable {
    case none, circle, rect, linear, mirror
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "Yok"
        case .circle: return "Daire"
        case .rect: return "Dikdörtgen"
        case .linear: return "Çizgi"
        case .mirror: return "Ayna"
        }
    }
    var icon: String {
        switch self {
        case .none: return "nosign"
        case .circle: return "circle"
        case .rect: return "rectangle"
        case .linear: return "line.diagonal"
        case .mirror: return "rectangle.split.1x2"
        }
    }
}

struct MaskSettings: Codable, Equatable {
    var kind: MaskKind = .none
    var x = 0.0
    var y = 0.0
    var size = 0.6
    var aspect = 1.0
    var rotation = 0.0
    var feather = 0.1
    var invert = false
}

struct CropRect: Codable, Equatable {
    var x = 0.0
    var y = 0.0
    var w = 1.0
    var h = 1.0
    var isFull: Bool { x == 0 && y == 0 && w == 1 && h == 1 }
}

enum ClipAnimKind: String, Codable, CaseIterable, Identifiable {
    case none, fade, zoomIn, zoomOut, slideLeft, slideRight, slideUp, slideDown, spin, bounce, blur
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "Yok"
        case .fade: return "Belir"
        case .zoomIn: return "Yakınlaş"
        case .zoomOut: return "Uzaklaş"
        case .slideLeft: return "Soldan"
        case .slideRight: return "Sağdan"
        case .slideUp: return "Alttan"
        case .slideDown: return "Üstten"
        case .spin: return "Dönerek"
        case .bounce: return "Zıplama"
        case .blur: return "Bulanık"
        }
    }
}

enum ClipLoopKind: String, Codable, CaseIterable, Identifiable {
    case none, pulse, shake, swing, kenBurns, float, slowZoom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "Yok"
        case .pulse: return "Nabız"
        case .shake: return "Sallan"
        case .swing: return "Salınım"
        case .kenBurns: return "Ken Burns"
        case .float: return "Süzül"
        case .slowZoom: return "Yavaş zoom"
        }
    }
}

struct ClipAnimation: Codable, Equatable {
    var inKind: ClipAnimKind = .none
    var outKind: ClipAnimKind = .none
    var loop: ClipLoopKind = .none
    var inDuration = 0.5
    var outDuration = 0.5
    var isEmpty: Bool { inKind == .none && outKind == .none && loop == .none }
}

enum VideoEffect: String, Codable, CaseIterable, Identifiable {
    case none, glitch, shake, flash, vhs, rgbSplit, zoomPulse, blur, lightLeak, filmGrain, flicker, dreamy, mirror, bw, invert, neon, pixel
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "Yok"
        case .glitch: return "Glitch"
        case .shake: return "Sarsıntı"
        case .flash: return "Flaş"
        case .vhs: return "VHS"
        case .rgbSplit: return "RGB"
        case .zoomPulse: return "Zoom vuruş"
        case .blur: return "Bulanık"
        case .lightLeak: return "Işık sızması"
        case .filmGrain: return "Film greni"
        case .flicker: return "Titreme"
        case .dreamy: return "Rüya"
        case .mirror: return "Ayna"
        case .bw: return "Siyah beyaz"
        case .invert: return "Negatif"
        case .neon: return "Neon"
        case .pixel: return "Piksel"
        }
    }
    var icon: String {
        switch self {
        case .none: return "nosign"
        case .glitch: return "waveform.path.ecg"
        case .shake: return "iphone.radiowaves.left.and.right"
        case .flash: return "bolt.fill"
        case .vhs: return "tv"
        case .rgbSplit: return "circle.hexagongrid"
        case .zoomPulse: return "plus.magnifyingglass"
        case .blur: return "aqi.medium"
        case .lightLeak: return "sun.haze"
        case .filmGrain: return "film"
        case .flicker: return "lightbulb"
        case .dreamy: return "cloud"
        case .mirror: return "rectangle.split.2x1"
        case .bw: return "circle.righthalf.filled"
        case .invert: return "circle.lefthalf.striped.horizontal"
        case .neon: return "sparkles"
        case .pixel: return "square.grid.3x3"
        }
    }
}

// MARK: - Ana klip

struct Clip: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: MediaKind = .video
    var fileName: String
    var sourceDuration: Double
    var pixelWidth: Double
    var pixelHeight: Double
    var start: Double
    var end: Double
    var speed = 1.0
    var volume = 1.0
    var muted = false
    var fadeIn = 0.0
    var fadeOut = 0.0
    var volumeKeys: [Keyframe<Double>] = []
    var transform = Transform2D()
    var transformKeys: [Keyframe<Transform2D>] = []
    var fit: FitMode = .fill
    var adjust = Adjustments()
    var filter: FilterPreset = .none
    var filterIntensity = 1.0
    /// Kullanıcı LUT dosyası (filter == .custom iken)
    var lutName = ""
    var texture = FilmTexture()
    var chroma = ChromaKey()
    /// Bir sonraki klibe geçiş
    var transition = Transition()
    var speedCurve: SpeedCurve = .none
    var removeBackground = false
    var mask = MaskSettings()
    var crop = CropRect()
    var flipH = false
    var flipV = false
    var animation = ClipAnimation()
    var effect: VideoEffect = .none
    var effectIntensity = 1.0
    /// Sabitleme: kaynak saniyesinde başlangıç ve 15 fps'te (x, y) düzeltmeleri
    var stabStart = 0.0
    var stabData: [Double] = []

    var duration: Double {
        let len = max(0.01, end - start)
        if speedCurve == .none { return max(0.1, len / speed) }
        let seg = len / Double(SpeedCurve.segments)
        var total = 0.0
        for k in 0..<SpeedCurve.segments { total += seg / (speed * speedCurve.factor(k)) }
        return max(0.1, total)
    }

    /// Zaman çizelgesindeki yerel saniyeyi kaynak videodaki saniyeye çevirir
    func sourceTime(atLocal local: Double) -> Double {
        if speedCurve == .none { return start + max(0, local) * speed }
        let len = max(0.01, end - start)
        let seg = len / Double(SpeedCurve.segments)
        var t = max(0, local)
        var src = start
        for k in 0..<SpeedCurve.segments {
            let d = seg / (speed * speedCurve.factor(k))
            if t <= d { return src + t * speed * speedCurve.factor(k) }
            t -= d
            src += seg
        }
        return end
    }
}

// MARK: - Katman (video / fotoğraf üst üste)

struct OverlayLayer: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: MediaKind
    var fileName: String
    var sourceDuration: Double
    var pixelWidth: Double
    var pixelHeight: Double
    var start: Double
    var inPoint = 0.0
    var outPoint: Double
    var volume = 1.0
    var muted = false
    var fadeIn = 0.0
    var fadeOut = 0.0
    var volumeKeys: [Keyframe<Double>] = []
    var transform = Transform2D(scale: 0.5)
    var transformKeys: [Keyframe<Transform2D>] = []
    var adjust = Adjustments()
    var filter: FilterPreset = .none
    var filterIntensity = 1.0
    var lutName = ""
    var texture = FilmTexture()
    var blend: BlendMode = .normal
    var chroma = ChromaKey()
    var removeBackground = false
    var mask = MaskSettings()
    var crop = CropRect()
    var flipH = false
    var flipV = false
    var animation = ClipAnimation()
    var effect: VideoEffect = .none
    var effectIntensity = 1.0

    var duration: Double { max(0.1, outPoint - inPoint) }
    var end: Double { start + duration }
}

// MARK: - Ses

enum AudioKind: String, Codable {
    case music, extracted, voiceover
    var icon: String {
        switch self {
        case .music: return "music.note"
        case .extracted: return "waveform"
        case .voiceover: return "mic.fill"
        }
    }
}

struct AudioItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: AudioKind
    var fileName: String
    var title: String
    var sourceDuration: Double
    var start: Double
    var inPoint = 0.0
    var outPoint: Double
    var speed = 1.0
    var volume = 1.0
    var muted = false
    var fadeIn = 0.0
    var fadeOut = 0.0
    var volumeKeys: [Keyframe<Double>] = []
    /// Müzikteki vuruşlar (kaynak saniyesi)
    var beats: [Double] = []
    var effectName = ""

    var duration: Double { max(0.1, (outPoint - inPoint) / speed) }
    var end: Double { start + duration }

    /// Vuruşların zaman çizelgesindeki yerleri
    var timelineBeats: [Double] {
        beats.filter { $0 >= inPoint && $0 <= outPoint }.map { start + ($0 - inPoint) / speed }
    }
}

// MARK: - Metin ve altyazı

enum TextAlign: String, Codable, CaseIterable, Identifiable {
    case left, center, right
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .left: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .right: return "text.alignright"
        }
    }
}

struct TextStyle: Codable, Equatable {
    var fontName = "System"
    var bold = true
    var italic = false
    var size = 0.05
    var colorHex = "#FFFFFF"
    var opacity = 1.0
    var strokeHex = "#000000"
    var strokeWidth = 0.0
    var shadow = true
    var bgHex = "#000000"
    var bgOpacity = 0.0
    var align: TextAlign = .center
    var letterSpacing = 0.0
    var lineSpacing = 0.0
    var uppercase = false
    /// Altyazıda o an söylenen kelimenin rengi
    var highlightHex = "#FFD60A"

    static let caption = TextStyle(fontName: "System", bold: true, size: 0.042, colorHex: "#FFFFFF",
                                   strokeHex: "#000000", strokeWidth: 0.35, shadow: true)
}

enum TextAnimation: String, Codable, CaseIterable, Identifiable {
    case none, fade, pop, slideUp, slideDown, slideLeft, slideRight, zoom, typewriter
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "Yok"
        case .fade: return "Belir"
        case .pop: return "Zıpla"
        case .slideUp: return "Yukarı"
        case .slideDown: return "Aşağı"
        case .slideLeft: return "Sola"
        case .slideRight: return "Sağa"
        case .zoom: return "Zoom"
        case .typewriter: return "Daktilo"
        }
    }
}

struct TextItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var start: Double
    var end: Double
    var isCaption = false
    var style = TextStyle()
    var transform = Transform2D(y: 0.25)
    var transformKeys: [Keyframe<Transform2D>] = []
    var animIn: TextAnimation = .none
    var animOut: TextAnimation = .none
    var animDuration = 0.4
    /// Otomatik altyazıda kelimelerin zamanları (öğenin başlangıcına göre)
    var words: [CaptionWord] = []
    var captionMode: CaptionMode = .highlight

    var duration: Double { max(0.1, end - start) }
}

struct CaptionWord: Codable, Equatable {
    var text: String
    var start: Double
    var end: Double
}

enum CaptionMode: String, Codable, CaseIterable, Identifiable {
    case plain, highlight, reveal, single
    var id: String { rawValue }
    var title: String {
        switch self {
        case .plain: return "Sabit"
        case .highlight: return "Karaoke"
        case .reveal: return "Kelime kelime"
        case .single: return "Tek kelime"
        }
    }
}

// MARK: - Tuval ve çıktı

enum AspectRatio: String, Codable, CaseIterable, Identifiable {
    case original = "Orijinal"
    case portrait = "9:16"
    case landscape = "16:9"
    case square = "1:1"
    case fourFive = "4:5"
    case fourThree = "4:3"
    case cinema = "2.35:1"

    var id: String { rawValue }

    /// genişlik / yükseklik
    var fixedRatio: Double? {
        switch self {
        case .original: return nil
        case .portrait: return 9.0 / 16.0
        case .landscape: return 16.0 / 9.0
        case .square: return 1
        case .fourFive: return 4.0 / 5.0
        case .fourThree: return 4.0 / 3.0
        case .cinema: return 2.35
        }
    }
}

enum BackgroundKind: String, Codable, CaseIterable, Identifiable {
    case color, blur
    var id: String { rawValue }
}

struct CanvasSettings: Codable, Equatable {
    var aspect: AspectRatio = .original
    var background: BackgroundKind = .color
    var bgHex = "#000000"
    var blurAmount = 0.6
    /// Sinema şeritleri: her bandın yüksekliği (tuval yüksekliğine oranla, 0 = kapalı)
    var letterbox = 0.0
    var letterboxAnimate = false
    var letterboxStart = 0.0
    /// 0 = videonun sonuna kadar
    var letterboxEnd = 0.0
}

enum ExportResolution: String, Codable, CaseIterable, Identifiable {
    case p720, p1080, p1440, p2160, original
    var id: String { rawValue }
    var title: String {
        switch self {
        case .p720: return "720p"
        case .p1080: return "1080p"
        case .p1440: return "2K"
        case .p2160: return "4K"
        case .original: return "Orijinal"
        }
    }
    var shortSide: Double? {
        switch self {
        case .p720: return 720
        case .p1080: return 1080
        case .p1440: return 1440
        case .p2160: return 2160
        case .original: return nil
        }
    }
}

enum ExportCodec: String, Codable, CaseIterable, Identifiable {
    case h264, hevc
    var id: String { rawValue }
    var title: String { self == .h264 ? "H.264" : "HEVC" }
}

struct ExportSettings: Codable, Equatable {
    var resolution: ExportResolution = .p1080
    var fps = 30
    var codec: ExportCodec = .h264
}

// MARK: - Proje

struct EditorProject: Codable, Equatable {
    var clips: [Clip] = []
    var layers: [OverlayLayer] = []
    var audios: [AudioItem] = []
    var texts: [TextItem] = []
    var canvas = CanvasSettings()
    var captionStyle = TextStyle.caption
    var export = ExportSettings()
    /// Kapak olarak seçilen an (saniye)
    var coverTime: Double?
    var coverTitle = ""
    var coverStyle = TextStyle(fontName: "Montserrat-Thin", bold: true, size: 0.07, colorHex: "#FFFFFF", shadow: true)
    var coverInVideo = true

    // Ana iz zamanlaması (geçişler klipleri üst üste bindirir)

    func transitionDuration(after i: Int) -> Double {
        guard i >= 0, i < clips.count - 1 else { return 0 }
        let t = clips[i].transition
        guard t.kind != .none else { return 0 }
        return max(0, min(t.duration, clips[i].duration * 0.45, clips[i + 1].duration * 0.45))
    }

    var clipStarts: [Double] {
        var result: [Double] = []
        var s = 0.0
        for i in clips.indices {
            result.append(s)
            s += clips[i].duration - transitionDuration(after: i)
        }
        return result
    }

    func clipStart(_ i: Int) -> Double {
        var s = 0.0
        for j in 0..<min(i, clips.count) {
            s += clips[j].duration - transitionDuration(after: j)
        }
        return s
    }

    var duration: Double {
        guard let last = clips.indices.last else { return 0 }
        return clipStart(last) + clips[last].duration
    }

    func clipIndex(at time: Double) -> Int? {
        guard !clips.isEmpty else { return nil }
        let starts = clipStarts
        var found = 0
        for i in clips.indices where starts[i] <= time + 0.0001 {
            found = i
        }
        return found
    }

    // Tuval boyutu

    var canvasRatio: Double {
        if let r = canvas.aspect.fixedRatio { return r }
        if let c = clips.first, c.pixelHeight > 0 { return c.pixelWidth / c.pixelHeight }
        return 9.0 / 16.0
    }

    func renderSize(_ res: ExportResolution) -> CGSize {
        let r = canvasRatio
        var short: Double
        if let s = res.shortSide {
            short = s
        } else if let c = clips.first {
            if canvas.aspect == .original {
                return Self.limit(CGSize(width: c.pixelWidth, height: c.pixelHeight))
            }
            short = min(c.pixelWidth, c.pixelHeight)
        } else {
            short = 1080
        }
        short = max(240, short)
        let size = r >= 1 ? CGSize(width: short * r, height: short) : CGSize(width: short, height: short / r)
        return Self.limit(size)
    }

    var previewSize: CGSize {
        let full = renderSize(.p1080)
        // Önizleme hafif olsun: uzun kenar en fazla 960
        let scale = min(1, 960 / max(full.width, full.height))
        return Self.even(CGSize(width: full.width * scale, height: full.height * scale))
    }

    /// Kodlayıcı sınırı: uzun kenar en fazla 4096
    static func limit(_ s: CGSize) -> CGSize {
        let longSide = max(s.width, s.height)
        let k = longSide > 4096 ? 4096 / longSide : 1
        return even(CGSize(width: s.width * k, height: s.height * k))
    }

    static func even(_ s: CGSize) -> CGSize {
        CGSize(width: max(2, (s.width / 2).rounded() * 2), height: max(2, (s.height / 2).rounded() * 2))
    }

    // Değişiklik anahtarları: neyin yeniden kurulacağına karar vermek için

    struct TrackKey: Equatable {
        struct Item: Equatable {
            var id: UUID
            var file: String
            var a: Double
            var b: Double
            var c: Double
            var d: Double
        }
        var clips: [Item]
        var layers: [Item]
        var audios: [Item]
        var aspect: AspectRatio
        var firstSize: Double
    }

    var trackKey: TrackKey {
        TrackKey(
            clips: clips.enumerated().map { i, c in
                .init(id: c.id, file: c.fileName + c.kind.rawValue + c.speedCurve.rawValue, a: c.start, b: c.end, c: c.speed, d: transitionDuration(after: i))
            },
            layers: layers.map { .init(id: $0.id, file: $0.fileName + $0.kind.rawValue, a: $0.start, b: $0.inPoint, c: $0.outPoint, d: 0) },
            audios: audios.map { .init(id: $0.id, file: $0.fileName, a: $0.start, b: $0.inPoint, c: $0.outPoint, d: $0.speed) },
            aspect: canvas.aspect,
            firstSize: (clips.first?.pixelWidth ?? 0) * 10000 + (clips.first?.pixelHeight ?? 0)
        )
    }

    struct AudioKey: Equatable {
        var clips: [[Double]]
        var layers: [[Double]]
        var audios: [[Double]]
    }

    var audioKey: AudioKey {
        func keys(_ k: [Keyframe<Double>]) -> [Double] { k.flatMap { [$0.time, $0.value] } }
        return AudioKey(
            clips: clips.map { [$0.volume, $0.muted ? 1 : 0, $0.fadeIn, $0.fadeOut] + keys($0.volumeKeys) },
            layers: layers.map { [$0.volume, $0.muted ? 1 : 0, $0.fadeIn, $0.fadeOut] + keys($0.volumeKeys) },
            audios: audios.map { [$0.volume, $0.muted ? 1 : 0, $0.fadeIn, $0.fadeOut] + keys($0.volumeKeys) }
        )
    }
}

// MARK: - Yardımcılar

enum Palette {
    static let colors = ["#FFFFFF", "#000000", "#FFD60A", "#FF9F0A", "#FF453A", "#FF375F", "#FF6FD8", "#BF5AF2",
                         "#5E5CE6", "#0A84FF", "#64D2FF", "#30D158", "#A2F06B", "#8E8E93", "#3A3A3C", "#F2E8CF"]
}

func formatTime(_ t: Double) -> String {
    let v = max(0, t)
    let m = Int(v) / 60
    let s = v - Double(m * 60)
    return String(format: "%d:%04.1f", m, s)
}

func clamp<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { min(max(v, lo), hi) }

/// Zaman çizelgesinde çakışmayan satırlara yerleştirir
func packLanes(_ items: [(id: UUID, start: Double, end: Double)]) -> [[UUID]] {
    var lanes: [[UUID]] = []
    var laneEnds: [Double] = []
    for item in items.sorted(by: { $0.start < $1.start }) {
        if let i = laneEnds.firstIndex(where: { $0 <= item.start + 0.001 }) {
            lanes[i].append(item.id)
            laneEnds[i] = item.end
        } else {
            lanes.append([item.id])
            laneEnds.append(item.end)
        }
    }
    return lanes
}
