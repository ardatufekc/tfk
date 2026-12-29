import UIKit
import CoreImage

/// Metni resim olarak çizer. Önizleme ve çıktı aynı çizimi kullanır.
enum TextRenderer {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 300
        return c
    }()

    private static let ciCache: NSCache<NSString, CIImage> = {
        let c = NSCache<NSString, CIImage>()
        c.countLimit = 300
        return c
    }()

    static func displayText(_ item: TextItem) -> String {
        let t = item.text.isEmpty ? " " : item.text
        return item.style.uppercase ? t.uppercased(with: Locale(identifier: "tr_TR")) : t
    }

    private static func key(_ item: TextItem, canvas: CGSize, visible: Int?, highlight: NSRange? = nil) -> String {
        let s = item.style
        return [displayText(item), s.fontName, "\(s.bold)\(s.italic)", "\(s.size)", s.colorHex, "\(s.opacity)", s.strokeHex,
                "\(s.strokeWidth)", "\(s.shadow)", s.bgHex, "\(s.bgOpacity)", s.align.rawValue, "\(s.letterSpacing)",
                "\(s.lineSpacing)", "\(Int(canvas.width))x\(Int(canvas.height))", "\(visible ?? -1)",
                s.highlightHex, highlight.map { "\($0.location),\($0.length)" } ?? "-"].joined(separator: "|")
    }

    static func image(for item: TextItem, canvas: CGSize, visibleCount: Int? = nil, highlight: NSRange? = nil) -> UIImage {
        let k = key(item, canvas: canvas, visible: visibleCount, highlight: highlight) as NSString
        if let c = cache.object(forKey: k) { return c }
        let img = draw(item, canvas: canvas, visibleCount: visibleCount, highlight: highlight)
        cache.setObject(img, forKey: k)
        return img
    }

    static func ciImage(for item: TextItem, canvas: CGSize, visibleCount: Int? = nil, highlight: NSRange? = nil) -> CIImage? {
        let k = key(item, canvas: canvas, visible: visibleCount, highlight: highlight) as NSString
        if let c = ciCache.object(forKey: k) { return c }
        guard let cg = image(for: item, canvas: canvas, visibleCount: visibleCount, highlight: highlight).cgImage else { return nil }
        let ci = CIImage(cgImage: cg)
        ciCache.setObject(ci, forKey: k)
        return ci
    }

    private static func draw(_ item: TextItem, canvas: CGSize, visibleCount: Int?, highlight: NSRange? = nil) -> UIImage {
        let s = item.style
        let ref = min(canvas.width, canvas.height) * 1.6
        let fontSize = max(8, s.size * ref)
        let font = FontLibrary.font(s, size: fontSize)
        let color = UIColor(hex: s.colorHex, alpha: CGFloat(s.opacity))

        let para = NSMutableParagraphStyle()
        switch s.align {
        case .left: para.alignment = .left
        case .center: para.alignment = .center
        case .right: para.alignment = .right
        }
        para.lineSpacing = s.lineSpacing * fontSize
        para.lineBreakMode = .byWordWrapping

        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: para,
            .kern: s.letterSpacing * fontSize
        ]
        if s.strokeWidth > 0 {
            attrs[.strokeColor] = UIColor(hex: s.strokeHex, alpha: CGFloat(s.opacity))
            attrs[.strokeWidth] = -(s.strokeWidth * 14)
        }
        if s.shadow {
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(0.55 * s.opacity)
            shadow.shadowBlurRadius = fontSize * 0.14
            shadow.shadowOffset = CGSize(width: 0, height: fontSize * 0.05)
            attrs[.shadow] = shadow
        }

        let text = displayText(item)
        let full = NSMutableAttributedString(string: text, attributes: attrs)
        if let n = visibleCount, n < text.count {
            let start = text.index(text.startIndex, offsetBy: max(0, n))
            let range = NSRange(start..<text.endIndex, in: text)
            full.addAttributes([.foregroundColor: UIColor.clear, .strokeColor: UIColor.clear], range: range)
            full.removeAttribute(.shadow, range: range)
        }

        if let h = highlight, h.location >= 0, h.location + h.length <= (text as NSString).length {
            full.addAttribute(.foregroundColor, value: UIColor(hex: s.highlightHex, alpha: CGFloat(s.opacity)), range: h)
        }

        let maxWidth = canvas.width * (item.isCaption ? 0.82 : 0.9)
        let bounds = full.boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading],
                                       context: nil).integral
        let padX = fontSize * (s.bgOpacity > 0 ? 0.45 : 0.2)
        let padY = fontSize * (s.bgOpacity > 0 ? 0.28 : 0.2)
        let size = CGSize(width: max(4, bounds.width + padX * 2), height: max(4, bounds.height + padY * 2))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            if s.bgOpacity > 0 {
                UIColor(hex: s.bgHex, alpha: CGFloat(s.bgOpacity * s.opacity)).setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: fontSize * 0.25).fill()
            }
            full.draw(with: CGRect(x: padX, y: padY, width: bounds.width, height: bounds.height),
                      options: [.usesLineFragmentOrigin, .usesFontLeading],
                      context: nil)
        }
    }
}

/// Altyazı kelime zamanlaması yardımcıları
enum CaptionTiming {
    /// Metin elle değiştirildiyse kelimeleri süreye eşit dağıtır
    static func words(_ item: TextItem) -> [CaptionWord] {
        let parts = item.text.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        if !item.words.isEmpty, item.words.map(\.text) == parts { return item.words }
        guard !parts.isEmpty else { return [] }
        let total = item.duration
        let weights = parts.map { Double(max(1, $0.count)) }
        let sum = weights.reduce(0, +)
        var t = 0.0
        return zip(parts, weights).map { word, w in
            let d = total * w / sum
            defer { t += d }
            return CaptionWord(text: word, start: t, end: t + d)
        }
    }

    /// Ekranda gösterilecek metindeki her kelimenin aralığı
    static func ranges(_ item: TextItem) -> [NSRange] {
        let display = TextRenderer.displayText(item) as NSString
        var result: [NSRange] = []
        var searchFrom = 0
        for w in words(item) {
            let shown = item.style.uppercase ? w.text.uppercased(with: Locale(identifier: "tr_TR")) : w.text
            let r = display.range(of: shown, options: [], range: NSRange(location: searchFrom, length: display.length - searchFrom))
            if r.location == NSNotFound { result.append(NSRange(location: searchFrom, length: 0)) } else {
                result.append(r)
                searchFrom = r.location + r.length
            }
        }
        return result
    }

    static func currentIndex(_ item: TextItem, local: Double) -> Int? {
        let ws = words(item)
        guard !ws.isEmpty else { return nil }
        var idx: Int? = nil
        for (i, w) in ws.enumerated() where w.start <= local + 0.001 { idx = i }
        return idx ?? 0
    }
}

/// Hazır metin şablonları
enum TextPresets {
    struct Preset: Identifiable {
        let id: String
        let title: String
        let style: TextStyle
        /// Boyutu da birebir uygula (hazır altyazı stilleri)
        var exactSize = false
    }

    /// Premiere'deki altyazı stilinin birebiri: Montserrat Bold, 40 punto, beyaz
    static let hazirFont1 = TextStyle(fontName: "Montserrat-Thin", bold: true, size: 40.0 / 1728.0, colorHex: "#FFFFFF",
                                      strokeHex: "#000000", strokeWidth: 0.18, shadow: true, highlightHex: "#FFFFFF")

    static let all: [Preset] = [
        .init(id: "hazir1", title: "Hazır Font 1", style: hazirFont1, exactSize: true),
        .init(id: "classic", title: "Klasik", style: TextStyle()),
        .init(id: "shorts", title: "Shorts", style: TextStyle(fontName: "System", bold: true, size: 0.055, colorHex: "#FFD60A",
                                                              strokeHex: "#000000", strokeWidth: 0.5, shadow: true)),
        .init(id: "box", title: "Kutu", style: TextStyle(fontName: "Rounded", bold: true, size: 0.045, colorHex: "#FFFFFF",
                                                         shadow: false, bgHex: "#000000", bgOpacity: 0.75)),
        .init(id: "boxWhite", title: "Beyaz kutu", style: TextStyle(fontName: "Rounded", bold: true, size: 0.045, colorHex: "#000000",
                                                                    shadow: false, bgHex: "#FFFFFF", bgOpacity: 1)),
        .init(id: "outline", title: "Çerçeve", style: TextStyle(fontName: "Futura-CondensedExtraBold", bold: true, size: 0.065,
                                                               colorHex: "#FFFFFF", strokeHex: "#FF375F", strokeWidth: 0.6, shadow: false)),
        .init(id: "neon", title: "Neon", style: TextStyle(fontName: "AvenirNext-Heavy", bold: true, size: 0.055, colorHex: "#64D2FF",
                                                         strokeHex: "#FFFFFF", strokeWidth: 0.15, shadow: true)),
        .init(id: "title", title: "Başlık", style: TextStyle(fontName: "HelveticaNeue-CondensedBlack", bold: true, size: 0.085,
                                                             colorHex: "#FFFFFF", shadow: true, uppercase: true)),
        .init(id: "elegant", title: "Zarif", style: TextStyle(fontName: "Didot-Bold", bold: true, italic: true, size: 0.055,
                                                              colorHex: "#F2E8CF", shadow: true, letterSpacing: 0.05)),
        .init(id: "hand", title: "El yazısı", style: TextStyle(fontName: "SnellRoundhand-Black", bold: false, size: 0.07,
                                                               colorHex: "#FFFFFF", shadow: true)),
        .init(id: "type", title: "Daktilo", style: TextStyle(fontName: "AmericanTypewriter-Bold", bold: true, size: 0.045,
                                                             colorHex: "#FFFFFF", shadow: false, bgHex: "#000000", bgOpacity: 0.5)),
        .init(id: "red", title: "Kırmızı", style: TextStyle(fontName: "System", bold: true, size: 0.05, colorHex: "#FFFFFF",
                                                            shadow: false, bgHex: "#FF3B30", bgOpacity: 1, uppercase: true)),
        .init(id: "minimal", title: "Minimal", style: TextStyle(fontName: "AvenirNext-DemiBold", bold: false, size: 0.035,
                                                                colorHex: "#FFFFFF", shadow: false, letterSpacing: 0.25, uppercase: true))
    ]
}
