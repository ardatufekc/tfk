import CoreImage
import UIKit
import simd

// MARK: - Renk kategorileri

enum LookCategory: String, CaseIterable, Identifiable {
    case cinema = "Sinema", film = "Film", story = "Story", basic = "Temel", custom = "LUT'larım"
    var id: String { rawValue }
}

extension FilterPreset {
    var category: LookCategory {
        switch self {
        case .none, .vivid, .warm, .cool, .cinematic, .vintage, .drama, .fade, .mono, .noir, .chrome, .instant, .process, .tonal, .transfer:
            return .basic
        case .tealOrange, .blockbuster, .bleach, .moody, .cineNoir, .neonNight, .desert, .matrix, .arctic, .goldenHour, .pastelCine, .thriller:
            return .cinema
        case .kodak2383, .portra, .eterna, .ektar, .cinestill, .triX, .matte:
            return .film
        case .instaGlow, .pastel, .analog, .flashNight, .summer, .winter, .peach, .cleanSkin, .softBW, .y2k:
            return .story
        case .custom:
            return .custom
        }
    }

    static func presets(in c: LookCategory) -> [FilterPreset] {
        allCases.filter { $0.category == c && $0 != .custom }
    }

    /// LUT ile çalışan sinematik renkler
    var grade: Grade? { Looks.grades[self] }
}

// MARK: - Renk derecelendirme tarifi

struct Grade {
    var exposure = 1.0           // çarpan
    var contrast = 0.0           // S eğrisi (-1...1)
    var pivot = 0.45
    var lift = 0.0               // siyahları kaldır (soluk film)
    var crush = 0.0              // siyahları ez
    var rolloff = 0.0            // açık tonları yumuşat
    var liftRGB = SIMD3<Double>(0, 0, 0)
    var gammaRGB = SIMD3<Double>(1, 1, 1)
    var gainRGB = SIMD3<Double>(1, 1, 1)
    var shadowTint = SIMD3<Double>(0, 0, 0)
    var highTint = SIMD3<Double>(0, 0, 0)
    var sat = 1.0
    var shadowSat = 1.0
    var highSat = 1.0
    var tealOrange = 0.0         // tonları turuncu/camgöbeğine iter, ten korunur
    var greenShift = 0.0
    var bleach = 0.0
    var mono = false
    var monoTint = SIMD3<Double>(0, 0, 0)
    var hueShift = 0.0           // derece

    static func make(_ f: (inout Grade) -> Void) -> Grade { var g = Grade(); f(&g); return g }

    func apply(_ c: SIMD3<Double>) -> SIMD3<Double> {
        var v = c * exposure
        // Kanal bazlı lift / gamma / gain
        v = liftRGB + v * (SIMD3<Double>(1, 1, 1) - liftRGB)
        v = SIMD3(pow(max(v.x, 0), 1 / gammaRGB.x), pow(max(v.y, 0), 1 / gammaRGB.y), pow(max(v.z, 0), 1 / gammaRGB.z))
        v *= gainRGB

        if mono {
            let l = Grade.luma(v)
            v = SIMD3(l, l, l) + monoTint * (1 - abs(2 * l - 1))
        } else {
            if tealOrange != 0 || hueShift != 0 { v = Grade.hueWork(v, tealOrange: tealOrange, shift: hueShift) }
            if greenShift != 0 {
                v.y += greenShift * 0.08 * (1 - v.y)
                v.x -= greenShift * 0.04 * v.x
                v.z -= greenShift * 0.03 * v.z
            }
            // Doygunluk (gölge / açık ton ayrı)
            let l = Grade.luma(v)
            let s = sat * (shadowSat + (highSat - shadowSat) * smooth(l))
            v = SIMD3(l, l, l) + (v - SIMD3(l, l, l)) * s
        }

        // Split tone
        let l = Grade.luma(v)
        let sh = pow(max(0, 1 - l), 2)
        let hi = pow(max(0, l), 2)
        v += shadowTint * sh + highTint * hi

        // Kontrast (yumuşak S eğrisi)
        if contrast != 0 {
            v = SIMD3(curve(v.x), curve(v.y), curve(v.z))
        }
        if bleach > 0 {
            let lb = Grade.luma(v)
            let ov = SIMD3(overlay(lb, v.x), overlay(lb, v.y), overlay(lb, v.z))
            let gray = SIMD3(lb, lb, lb)
            let target = gray + (ov - gray) * 0.55
            v = v + (target - v) * bleach
        }
        if crush > 0 { v = SIMD3(max(0, (v.x - crush) / (1 - crush)), max(0, (v.y - crush) / (1 - crush)), max(0, (v.z - crush) / (1 - crush))) }
        if rolloff > 0 { v = SIMD3(roll(v.x), roll(v.y), roll(v.z)) }
        if lift > 0 { v = SIMD3(repeating: lift) + v * (1 - lift) }
        return simd_clamp(v, SIMD3(repeating: 0), SIMD3(repeating: 1))
    }

    private func smooth(_ x: Double) -> Double { let t = min(1, max(0, x)); return t * t * (3 - 2 * t) }

    private func curve(_ x: Double) -> Double {
        let x = min(1, max(0, x))
        if contrast > 0 {
            // pivot etrafında sigmoid
            let k = 1 + contrast * 6
            func s(_ t: Double) -> Double { 1 / (1 + exp(-k * (t - pivot))) }
            let lo = s(0), hi = s(1)
            let y = (s(x) - lo) / (hi - lo)
            return x + (y - x) * min(1, contrast * 1.4)
        } else {
            return pivot + (x - pivot) * (1 + contrast * 0.8)
        }
    }

    private func overlay(_ a: Double, _ b: Double) -> Double {
        a < 0.5 ? 2 * a * b : 1 - 2 * (1 - a) * (1 - b)
    }

    private func roll(_ x: Double) -> Double {
        let knee = 1 - rolloff * 0.5
        guard x > knee else { return x }
        let over = x - knee
        let room = 1 - knee
        return knee + room * (1 - exp(-over / max(room, 0.01) * 1.6)) / (1 - exp(-1.6))
    }

    static func luma(_ v: SIMD3<Double>) -> Double { 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z }

    static func hueWork(_ c: SIMD3<Double>, tealOrange: Double, shift: Double) -> SIMD3<Double> {
        var (h, s, l) = hsl(c)
        if shift != 0 { h = (h + shift).truncatingRemainder(dividingBy: 360); if h < 0 { h += 360 } }
        if tealOrange != 0 {
            // Ten aralığı (10°-50°) korunur, sıcaklar turuncuya, soğuklar camgöbeğine
            let skin = max(0, 1 - abs(h - 28) / 26)
            var target = h
            if h < 100 || h > 330 { target = 30 } else if h > 140 && h < 290 { target = 192 }
            let k = tealOrange * 0.55 * (1 - skin * 0.8)
            var d = target - h
            if d > 180 { d -= 360 }; if d < -180 { d += 360 }
            h += d * k
            if h < 0 { h += 360 }; if h >= 360 { h -= 360 }
            s = min(1, s * (1 + tealOrange * 0.18))
        }
        return rgb(h, s, l)
    }

    static func hsl(_ c: SIMD3<Double>) -> (Double, Double, Double) {
        let mx = max(c.x, c.y, c.z), mn = min(c.x, c.y, c.z)
        let l = (mx + mn) / 2
        guard mx - mn > 1e-6 else { return (0, 0, l) }
        let d = mx - mn
        let s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
        var h: Double
        if mx == c.x { h = (c.y - c.z) / d + (c.y < c.z ? 6 : 0) }
        else if mx == c.y { h = (c.z - c.x) / d + 2 }
        else { h = (c.x - c.y) / d + 4 }
        return (h * 60, s, l)
    }

    static func rgb(_ h: Double, _ s: Double, _ l: Double) -> SIMD3<Double> {
        guard s > 1e-6 else { return SIMD3(l, l, l) }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        func f(_ t0: Double) -> Double {
            var t = t0
            if t < 0 { t += 1 }; if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        let hh = h / 360
        return SIMD3(f(hh + 1.0 / 3), f(hh), f(hh - 1.0 / 3))
    }
}

// MARK: - Hazır tonlar

enum Looks {
    static let cubeSize = 33

    static let grades: [FilterPreset: Grade] = {
        var g: [FilterPreset: Grade] = [:]
        // Sinema
        g[.tealOrange] = Grade.make { $0.contrast = 0.4; $0.shadowTint = SIMD3(-0.06, 0.025, 0.09); $0.highTint = SIMD3(0.06, 0.025, -0.045); $0.sat = 1.06; $0.tealOrange = 1.0; $0.rolloff = 0.3 }
        g[.blockbuster] = Grade.make { $0.exposure = 1.02; $0.contrast = 0.6; $0.crush = 0.03; $0.rolloff = 0.4; $0.shadowTint = SIMD3(-0.08, 0.03, 0.12); $0.highTint = SIMD3(0.08, 0.035, -0.06); $0.sat = 1.12; $0.tealOrange = 1.0 }
        g[.bleach] = Grade.make { $0.contrast = 0.3; $0.sat = 0.55; $0.bleach = 0.85 }
        g[.moody] = Grade.make { $0.exposure = 0.92; $0.contrast = 0.35; $0.lift = 0.04; $0.crush = 0.02; $0.gammaRGB = SIMD3(0.97, 1.0, 1.04); $0.shadowTint = SIMD3(-0.03, 0.02, 0.05); $0.sat = 0.75; $0.highSat = 0.7 }
        g[.cineNoir] = Grade.make { $0.contrast = 0.6; $0.crush = 0.05; $0.rolloff = 0.3; $0.mono = true; $0.monoTint = SIMD3(0.0, 0.004, 0.015) }
        g[.neonNight] = Grade.make { $0.contrast = 0.45; $0.crush = 0.02; $0.gainRGB = SIMD3(0.92, 0.98, 1.1); $0.shadowTint = SIMD3(-0.02, 0.02, 0.1); $0.highTint = SIMD3(0.04, -0.01, 0.02); $0.sat = 1.15; $0.hueShift = 4 }
        g[.desert] = Grade.make { $0.contrast = 0.3; $0.lift = 0.03; $0.gainRGB = SIMD3(1.06, 1.0, 0.86); $0.shadowTint = SIMD3(0.03, 0.01, -0.02); $0.highTint = SIMD3(0.05, 0.03, -0.04); $0.sat = 0.85; $0.tealOrange = 0.3 }
        g[.matrix] = Grade.make { $0.contrast = 0.4; $0.gainRGB = SIMD3(0.92, 1.04, 0.9); $0.shadowTint = SIMD3(-0.02, 0.03, 0.0); $0.sat = 0.75; $0.greenShift = 1.0 }
        g[.arctic] = Grade.make { $0.exposure = 1.02; $0.contrast = 0.2; $0.lift = 0.03; $0.gainRGB = SIMD3(0.92, 0.99, 1.07); $0.shadowTint = SIMD3(-0.02, 0.0, 0.04); $0.sat = 0.65 }
        g[.goldenHour] = Grade.make { $0.exposure = 1.03; $0.contrast = 0.25; $0.gainRGB = SIMD3(1.08, 1.0, 0.86); $0.highTint = SIMD3(0.06, 0.03, -0.03); $0.sat = 1.1; $0.rolloff = 0.35 }
        g[.pastelCine] = Grade.make { $0.contrast = -0.1; $0.lift = 0.07; $0.gainRGB = SIMD3(1.02, 1.0, 0.99); $0.shadowTint = SIMD3(0.0, 0.01, 0.03); $0.highTint = SIMD3(0.03, 0.02, 0.0); $0.sat = 0.85 }
        g[.thriller] = Grade.make { $0.exposure = 0.95; $0.contrast = 0.45; $0.crush = 0.02; $0.gainRGB = SIMD3(0.95, 1.02, 0.98); $0.shadowTint = SIMD3(-0.03, 0.02, 0.03); $0.highTint = SIMD3(0.0, 0.02, -0.02); $0.sat = 0.7; $0.greenShift = 0.4 }
        // Film
        g[.kodak2383] = Grade.make { $0.contrast = 0.45; $0.crush = 0.015; $0.rolloff = 0.45; $0.gammaRGB = SIMD3(1.02, 1.0, 0.97); $0.shadowTint = SIMD3(-0.015, 0.01, 0.035); $0.highTint = SIMD3(0.04, 0.02, -0.025); $0.sat = 1.05; $0.tealOrange = 0.35 }
        g[.portra] = Grade.make { $0.exposure = 1.03; $0.contrast = 0.12; $0.lift = 0.025; $0.rolloff = 0.4; $0.gainRGB = SIMD3(1.03, 1.0, 0.96); $0.highTint = SIMD3(0.03, 0.015, -0.01); $0.sat = 0.9; $0.highSat = 0.85 }
        g[.eterna] = Grade.make { $0.contrast = 0.15; $0.lift = 0.02; $0.gammaRGB = SIMD3(0.99, 1.01, 1.0); $0.shadowTint = SIMD3(-0.01, 0.015, 0.02); $0.sat = 0.75; $0.rolloff = 0.35 }
        g[.ektar] = Grade.make { $0.contrast = 0.35; $0.gainRGB = SIMD3(1.04, 1.0, 0.97); $0.sat = 1.3; $0.shadowSat = 1.1; $0.rolloff = 0.2 }
        g[.cinestill] = Grade.make { $0.contrast = 0.3; $0.gainRGB = SIMD3(0.95, 0.98, 1.08); $0.shadowTint = SIMD3(0.0, 0.01, 0.05); $0.highTint = SIMD3(0.05, 0.0, -0.02); $0.sat = 1.05; $0.rolloff = 0.4 }
        g[.triX] = Grade.make { $0.contrast = 0.5; $0.lift = 0.015; $0.rolloff = 0.3; $0.mono = true }
        g[.matte] = Grade.make { $0.contrast = 0.15; $0.lift = 0.09; $0.rolloff = 0.5; $0.shadowTint = SIMD3(0.0, 0.005, 0.015); $0.sat = 0.85 }
        // Story
        g[.instaGlow] = Grade.make { $0.exposure = 1.05; $0.contrast = 0.2; $0.gainRGB = SIMD3(1.03, 1.0, 0.97); $0.sat = 1.18; $0.rolloff = 0.35 }
        g[.pastel] = Grade.make { $0.exposure = 1.06; $0.contrast = -0.2; $0.lift = 0.08; $0.highTint = SIMD3(0.02, 0.0, 0.03); $0.sat = 0.75; $0.hueShift = -6 }
        g[.analog] = Grade.make { $0.contrast = 0.2; $0.lift = 0.05; $0.gammaRGB = SIMD3(1.03, 1.0, 0.94); $0.shadowTint = SIMD3(0.0, 0.02, 0.03); $0.highTint = SIMD3(0.04, 0.03, -0.02); $0.sat = 0.85; $0.rolloff = 0.4 }
        g[.flashNight] = Grade.make { $0.exposure = 1.04; $0.contrast = 0.55; $0.crush = 0.04; $0.gainRGB = SIMD3(1.0, 0.98, 1.03); $0.sat = 1.1; $0.highSat = 0.8 }
        g[.summer] = Grade.make { $0.exposure = 1.04; $0.contrast = 0.2; $0.gainRGB = SIMD3(1.07, 1.02, 0.9); $0.highTint = SIMD3(0.04, 0.03, -0.02); $0.sat = 1.15 }
        g[.winter] = Grade.make { $0.exposure = 1.03; $0.contrast = 0.15; $0.lift = 0.02; $0.gainRGB = SIMD3(0.93, 1.0, 1.08); $0.sat = 0.8 }
        g[.peach] = Grade.make { $0.exposure = 1.04; $0.contrast = 0.05; $0.lift = 0.04; $0.gainRGB = SIMD3(1.05, 0.99, 0.96); $0.highTint = SIMD3(0.04, 0.015, 0.01); $0.sat = 0.95; $0.hueShift = -3 }
        g[.cleanSkin] = Grade.make { $0.exposure = 1.04; $0.contrast = 0.1; $0.gainRGB = SIMD3(1.02, 1.0, 0.99); $0.sat = 1.02; $0.rolloff = 0.45 }
        g[.softBW] = Grade.make { $0.exposure = 1.03; $0.contrast = 0.1; $0.lift = 0.05; $0.mono = true; $0.monoTint = SIMD3(0.01, 0.005, 0.0) }
        g[.y2k] = Grade.make { $0.exposure = 1.05; $0.contrast = 0.35; $0.gainRGB = SIMD3(1.0, 0.97, 1.06); $0.highTint = SIMD3(0.03, 0.0, 0.05); $0.sat = 1.25; $0.hueShift = 6 }
        return g
    }()

    // MARK: Küp üretimi

    private static let cache = NSCache<NSString, NSData>()

    static func cube(for preset: FilterPreset) -> Data? {
        guard let grade = preset.grade else { return nil }
        let key = preset.rawValue as NSString
        if let d = cache.object(forKey: key) { return d as Data }
        let n = cubeSize
        var data = [Float](repeating: 0, count: n * n * n * 4)
        var i = 0
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let c = grade.apply(SIMD3(Double(r), Double(g), Double(b)) / Double(n - 1))
                    data[i] = Float(c.x); data[i + 1] = Float(c.y); data[i + 2] = Float(c.z); data[i + 3] = 1
                    i += 4
                }
            }
        }
        let d = data.withUnsafeBufferPointer { Data(buffer: $0) }
        cache.setObject(d as NSData, forKey: key)
        return d
    }

    static func apply(_ img: CIImage, cube: Data, size: Int) -> CIImage {
        img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": size,
            "inputCubeData": cube,
            "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB) as Any
        ])
    }

    /// Önizleme kutucuğu: ten ve gökyüzü renginin tonla değişmiş hali
    static func swatch(_ preset: FilterPreset) -> [UIColor] {
        let samples: [SIMD3<Double>] = [SIMD3(0.85, 0.62, 0.5), SIMD3(0.35, 0.55, 0.8), SIMD3(0.15, 0.2, 0.15)]
        guard let g = preset.grade else { return [] }
        return samples.map { s in
            let c = g.apply(s)
            return UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
        }
    }
}

// MARK: - Kullanıcı LUT'ları (.cube)

struct UserLUT: Identifiable, Equatable {
    var id: String { fileName }
    let fileName: String
    var title: String { (fileName as NSString).deletingPathExtension }
}

enum LUTStore {
    static var dir: URL { MediaStore.folder("LUTs") }

    static func all() -> [UserLUT] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return files.filter { $0.lowercased().hasSuffix(".cube") }.sorted().map { UserLUT(fileName: $0) }
    }

    /// .cube dosyasını uygulamaya alır, adını döner
    static func importCube(from url: URL) throws -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let text = try String(contentsOf: url, encoding: .utf8)
        guard parse(text) != nil else {
            throw NSError(domain: "ArdCut", code: 40, userInfo: [NSLocalizedDescriptionKey: "Bu .cube dosyası okunamadı (3D LUT olmalı)."])
        }
        var name = url.lastPathComponent
        if !name.lowercased().hasSuffix(".cube") { name += ".cube" }
        let dest = dir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        try text.write(to: dest, atomically: true, encoding: .utf8)
        cache.removeObject(forKey: name as NSString)
        return name
    }

    static func delete(_ name: String) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        cache.removeObject(forKey: name as NSString)
    }

    final class Parsed: NSObject {
        let data: Data
        let size: Int
        init(data: Data, size: Int) { self.data = data; self.size = size }
    }

    private static let cache = NSCache<NSString, Parsed>()

    static func cube(_ name: String) -> Parsed? {
        guard !name.isEmpty else { return nil }
        if let p = cache.object(forKey: name as NSString) { return p }
        guard let text = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8),
              let p = parse(text) else { return nil }
        cache.setObject(p, forKey: name as NSString)
        return p
    }

    static func parse(_ text: String) -> Parsed? {
        var size = 0
        var lo = SIMD3<Float>(0, 0, 0), hi = SIMD3<Float>(1, 1, 1)
        var values: [Float] = []
        values.reserveCapacity(33 * 33 * 33 * 4)
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = parts.first else { continue }
            let head = first.uppercased()
            if head == "LUT_3D_SIZE", parts.count > 1 { size = Int(parts[1]) ?? 0; continue }
            if head == "LUT_1D_SIZE" { return nil }
            if head == "DOMAIN_MIN", parts.count > 3 {
                lo = SIMD3(Float(parts[1]) ?? 0, Float(parts[2]) ?? 0, Float(parts[3]) ?? 0); continue
            }
            if head == "DOMAIN_MAX", parts.count > 3 {
                hi = SIMD3(Float(parts[1]) ?? 1, Float(parts[2]) ?? 1, Float(parts[3]) ?? 1); continue
            }
            if parts.count >= 3, let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]) {
                let v = (SIMD3(r, g, b) - lo) / simd_max(hi - lo, SIMD3(repeating: 1e-6))
                values.append(contentsOf: [v.x, v.y, v.z, 1])
            }
        }
        guard size >= 2, size <= 128, values.count == size * size * size * 4 else { return nil }
        return Parsed(data: values.withUnsafeBufferPointer { Data(buffer: $0) }, size: size)
    }
}

// MARK: - Film dokusu efektleri (fotoğraf + video)

struct FilmTexture: Codable, Equatable {
    var grain = 0.0
    var halation = 0.0
    var leak = 0.0
    var leakStyle = 0
    var dust = 0.0
    var bloom = 0.0
    var isEmpty: Bool { grain < 0.01 && halation < 0.01 && leak < 0.01 && dust < 0.01 && bloom < 0.01 }
}

enum FilmFX {
    static func apply(_ input: CIImage, _ fx: FilmTexture, seed: Double = 0) -> CIImage {
        guard !fx.isEmpty else { return input }
        let e = input.extent
        var img = input
        let scale = Double(min(e.width, e.height)) / 1080

        if fx.bloom > 0.01 {
            let bright = img.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.25, kCIInputContrastKey: 1.6])
            let glow = ImageFX.blur(bright, radius: 24 * scale)
            img = ImageFX.opacity(glow, fx.bloom * 0.6).applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: e)
        }

        if fx.halation > 0.01 {
            // Parlak bölgelerin etrafında kırmızımsı ışık
            let mask = img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputBrightnessKey: -0.45, kCIInputContrastKey: 2.4])
            let red = mask.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0.25, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0.05, y: 0, z: 0, w: 0)])
            let glow = ImageFX.blur(red, radius: 14 * scale)
            img = ImageFX.opacity(glow, fx.halation * 0.9).applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: e)
        }

        if fx.leak > 0.01 {
            let colors: [(CIColor, CIColor)] = [
                (CIColor(red: 1, green: 0.45, blue: 0.1, alpha: 1), CIColor(red: 1, green: 0.1, blue: 0.3, alpha: 0)),
                (CIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1), CIColor(red: 1, green: 0.4, blue: 0.0, alpha: 0)),
                (CIColor(red: 0.9, green: 0.2, blue: 0.6, alpha: 1), CIColor(red: 0.3, green: 0.2, blue: 1.0, alpha: 0))]
            let (c0, c1) = colors[abs(fx.leakStyle) % colors.count]
            let corners = [CGPoint(x: e.minX, y: e.maxY), CGPoint(x: e.maxX, y: e.maxY), CGPoint(x: e.minX, y: e.minY)]
            let center = corners[abs(fx.leakStyle) % corners.count]
            let drift = CGFloat(sin(seed * 0.7)) * e.width * 0.08
            let grad = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: center.x + drift, y: center.y),
                "inputRadius0": e.width * 0.05,
                "inputRadius1": max(e.width, e.height) * 0.75,
                "inputColor0": c0, "inputColor1": c1])?.outputImage?.cropped(to: e)
            if let g = grad {
                img = ImageFX.opacity(g, fx.leak * 0.85).applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: e)
            }
        }

        if fx.grain > 0.01 {
            let off = CGFloat((seed * 977).truncatingRemainder(dividingBy: 1000))
            let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
                .transformed(by: CGAffineTransform(translationX: off, y: off * 0.7))
                .transformed(by: CGAffineTransform(scaleX: CGFloat(max(1, 1.6 * scale)), y: CGFloat(max(1, 1.6 * scale))))
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
                .cropped(to: e)
            let soft = ImageFX.blur(noise, radius: 0.6 * scale)
            let centered = soft.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: CGFloat(fx.grain * 0.5), y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: CGFloat(fx.grain * 0.5), z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(fx.grain * 0.5), w: 0),
                "inputBiasVector": CIVector(x: CGFloat(0.5 - fx.grain * 0.25), y: CGFloat(0.5 - fx.grain * 0.25), z: CGFloat(0.5 - fx.grain * 0.25), w: 0)])
            img = centered.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: e)
        }

        if fx.dust > 0.01 {
            let off = CGFloat((seed * 431).truncatingRemainder(dividingBy: 1000))
            let specks = CIFilter(name: "CIRandomGenerator")!.outputImage!
                .transformed(by: CGAffineTransform(translationX: off * 1.3, y: off))
                .transformed(by: CGAffineTransform(scaleX: CGFloat(3 * scale + 1), y: CGFloat(3 * scale + 1)))
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 18, kCIInputBrightnessKey: -0.48])
                .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                             "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])
                .cropped(to: e)
            img = ImageFX.opacity(specks, fx.dust * 0.7).applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: e)
        }
        return img.cropped(to: e)
    }
}
