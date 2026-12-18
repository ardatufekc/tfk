import UIKit
import CoreText

enum FontCategory: String, CaseIterable, Identifiable {
    case favorites = "Favoriler"
    case mine = "Benim"
    case modern = "Modern"
    case display = "Başlık"
    case elegant = "Zarif"
    case script = "El yazısı"
    case fun = "Eğlenceli"
    case system = "Sistem"
    var id: String { rawValue }
}

struct FontOption: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let title: String
    var category: FontCategory = .system
}

enum FontLibrary {
    /// Uygulamayla gelen (lisansı serbest, Türkçe karakter destekli) fontlar
    static let bundled: [FontOption] = [
        .init(name: "Montserrat-Thin", title: "Montserrat", category: .modern),
        .init(name: "Poppins-Bold", title: "Poppins", category: .modern),
        .init(name: "Poppins-Black", title: "Poppins Black", category: .modern),
        .init(name: "Inter-Regular", title: "Inter", category: .modern),
        .init(name: "Outfit-Thin", title: "Outfit", category: .modern),
        .init(name: "Sora-Regular", title: "Sora", category: .modern),
        .init(name: "SpaceGrotesk-Light", title: "Space Grotesk", category: .modern),
        .init(name: "Syne-Regular", title: "Syne", category: .modern),
        .init(name: "DMSans-9ptRegular", title: "DM Sans", category: .modern),
        .init(name: "Unbounded-Regular", title: "Unbounded", category: .display),
        .init(name: "BebasNeue-Regular", title: "Bebas Neue", category: .display),
        .init(name: "Anton-Regular", title: "Anton", category: .display),
        .init(name: "Oswald-Regular", title: "Oswald", category: .display),
        .init(name: "ArchivoBlack-Regular", title: "Archivo Black", category: .display),
        .init(name: "Bungee-Regular", title: "Bungee", category: .display),
        .init(name: "AlfaSlabOne-Regular", title: "Alfa Slab", category: .display),
        .init(name: "PlayfairDisplay-Regular", title: "Playfair", category: .elegant),
        .init(name: "DMSerifDisplay-Regular", title: "DM Serif", category: .elegant),
        .init(name: "DMSerifDisplay-Italic", title: "DM Serif İtalik", category: .elegant),
        .init(name: "Cormorant-Light", title: "Cormorant", category: .elegant),
        .init(name: "AbrilFatface-Regular", title: "Abril Fatface", category: .elegant),
        .init(name: "LibreBaskerville-Regular", title: "Baskerville", category: .elegant),
        .init(name: "GreatVibes-Regular", title: "Great Vibes", category: .script),
        .init(name: "DancingScript-Regular", title: "Dancing Script", category: .script),
        .init(name: "Pacifico-Regular", title: "Pacifico", category: .script),
        .init(name: "Caveat-Regular", title: "Caveat", category: .script),
        .init(name: "Allura-Regular", title: "Allura", category: .script),
        .init(name: "Lobster-Regular", title: "Lobster", category: .fun),
        .init(name: "Righteous-Regular", title: "Righteous", category: .fun)
    ]

    /// iPhone'da hazır bulunan fontlar
    static let system: [FontOption] = [
        .init(name: "System", title: "Sistem"),
        .init(name: "Rounded", title: "Yuvarlak"),
        .init(name: "Serif", title: "Serif"),
        .init(name: "Mono", title: "Mono"),
        .init(name: "HelveticaNeue-Bold", title: "Helvetica"),
        .init(name: "HelveticaNeue-CondensedBlack", title: "Helvetica Black"),
        .init(name: "AvenirNext-Heavy", title: "Avenir Heavy"),
        .init(name: "AvenirNext-DemiBold", title: "Avenir"),
        .init(name: "AvenirNextCondensed-Heavy", title: "Avenir Dar"),
        .init(name: "Futura-Bold", title: "Futura"),
        .init(name: "Futura-CondensedExtraBold", title: "Futura Dar"),
        .init(name: "DINCondensed-Bold", title: "DIN Dar"),
        .init(name: "DINAlternate-Bold", title: "DIN"),
        .init(name: "GillSans-Bold", title: "Gill Sans"),
        .init(name: "Optima-ExtraBlack", title: "Optima"),
        .init(name: "TrebuchetMS-Bold", title: "Trebuchet"),
        .init(name: "Verdana-Bold", title: "Verdana"),
        .init(name: "Arial-BoldMT", title: "Arial"),
        .init(name: "Didot-Bold", title: "Didot"),
        .init(name: "BodoniSvtyTwoITCTT-Bold", title: "Bodoni"),
        .init(name: "Georgia-Bold", title: "Georgia"),
        .init(name: "Baskerville-Bold", title: "Baskerville Sistem"),
        .init(name: "Palatino-Bold", title: "Palatino"),
        .init(name: "TimesNewRomanPS-BoldMT", title: "Times"),
        .init(name: "Copperplate-Bold", title: "Copperplate"),
        .init(name: "Rockwell-Bold", title: "Rockwell"),
        .init(name: "AmericanTypewriter-Bold", title: "Daktilo"),
        .init(name: "Courier-Bold", title: "Courier"),
        .init(name: "Menlo-Bold", title: "Menlo"),
        .init(name: "ChalkboardSE-Bold", title: "Tebeşir"),
        .init(name: "Chalkduster", title: "Kara tahta"),
        .init(name: "MarkerFelt-Wide", title: "Keçeli kalem"),
        .init(name: "Noteworthy-Bold", title: "Not"),
        .init(name: "BradleyHandITCTT-Bold", title: "El yazısı"),
        .init(name: "SnellRoundhand-Black", title: "Kaligrafi"),
        .init(name: "Zapfino", title: "Zapfino"),
        .init(name: "SavoyeLetPlain", title: "Savoye"),
        .init(name: "PartyLetPlain", title: "Parti"),
        .init(name: "Papyrus", title: "Papirüs"),
        .init(name: "Kailasa-Bold", title: "Kailasa"),
        .init(name: "AppleSDGothicNeo-Heavy", title: "Gothic Neo")
    ]

    private(set) static var custom: [FontOption] = []
    private static var didSetup = false
    private static let favKey = "ardcut.favoriteFonts"

    static var all: [FontOption] { custom + bundled + system }

    static func fonts(in category: FontCategory) -> [FontOption] {
        switch category {
        case .favorites:
            let favs = favorites
            return all.filter { favs.contains($0.name) }
        case .mine: return custom
        case .system: return system
        default: return bundled.filter { $0.category == category }
        }
    }

    static var favorites: [String] {
        get { UserDefaults.standard.stringArray(forKey: favKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: favKey) }
    }

    static func toggleFavorite(_ name: String) {
        var f = favorites
        if let i = f.firstIndex(of: name) { f.remove(at: i) } else { f.insert(name, at: 0) }
        favorites = f
    }

    /// Uygulamayla gelen ve kullanıcının yüklediği fontları kaydeder (bir kez)
    static func setup() {
        guard !didSetup else { return }
        didSetup = true
        for ext in ["ttf", "otf"] {
            for url in Bundle.main.urls(forResourcesWithExtension: ext, subdirectory: nil) ?? [] {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        custom = []
        let files = (try? FileManager.default.contentsOfDirectory(at: MediaStore.fontsDir, includingPropertiesForKeys: nil)) ?? []
        for f in files where ["ttf", "otf"].contains(f.pathExtension.lowercased()) {
            register(f)
        }
    }

    @discardableResult
    static func register(_ url: URL) -> [String] {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        var names: [String] = []
        if let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] {
            for d in descs {
                if let n = CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute) as? String {
                    names.append(n)
                    if !custom.contains(where: { $0.name == n }) {
                        let display = (CTFontDescriptorCopyAttribute(d, kCTFontDisplayNameAttribute) as? String) ?? n
                        custom.insert(.init(name: n, title: display, category: .mine), at: 0)
                    }
                }
            }
        }
        return names
    }

    static func importFont(from url: URL) throws -> [String] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let dst = MediaStore.fontsDir.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: dst.path) { try FileManager.default.removeItem(at: dst) }
        try FileManager.default.copyItem(at: url, to: dst)
        return register(dst)
    }

    private static let wghtAxis = NSNumber(value: 0x77676874)

    static func font(_ style: TextStyle, size: CGFloat) -> UIFont {
        var font: UIFont
        let weight: UIFont.Weight = style.bold ? .heavy : .regular
        switch style.fontName {
        case "System":
            font = .systemFont(ofSize: size, weight: weight)
        case "Rounded":
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
        case "Serif":
            let base = UIFont.systemFont(ofSize: size, weight: style.bold ? .bold : .regular)
            font = base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        case "Mono":
            font = .monospacedSystemFont(ofSize: size, weight: style.bold ? .bold : .regular)
        default:
            setup()
            guard let f = UIFont(name: style.fontName, size: size) else {
                font = .systemFont(ofSize: size, weight: weight)
                break
            }
            font = applyWeight(f, bold: style.bold, size: size)
        }
        if style.italic, let d = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) {
            font = UIFont(descriptor: d, size: size)
        }
        return font
    }

    /// Değişken fontlarda kalınlık eksenini ayarlar
    private static func applyWeight(_ f: UIFont, bold: Bool, size: CGFloat) -> UIFont {
        guard let axes = CTFontCopyVariationAxes(f as CTFont) as? [[String: Any]],
              let axis = axes.first(where: { ($0[kCTFontVariationAxisIdentifierKey as String] as? NSNumber) == wghtAxis }) else {
            return f
        }
        let minV = (axis[kCTFontVariationAxisMinimumValueKey as String] as? NSNumber)?.doubleValue ?? 100
        let maxV = (axis[kCTFontVariationAxisMaximumValueKey as String] as? NSNumber)?.doubleValue ?? 900
        let target = clamp(bold ? 800 : 400, minV, maxV)
        let key = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
        let desc = f.fontDescriptor.addingAttributes([key: [wghtAxis: target]])
        return UIFont(descriptor: desc, size: size)
    }
}
