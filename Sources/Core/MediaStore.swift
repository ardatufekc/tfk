import Foundation
import AVFoundation
import CoreTransferable
import UniformTypeIdentifiers
import UIKit
import CoreText
import PhotosUI
import SwiftUI

enum MediaStore {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static func folder(_ name: String) -> URL {
        let dir = documents.appendingPathComponent(name, isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static var mediaDir: URL { folder("Media") }
    static var fontsDir: URL { folder("Fonts") }
    static var exportsDir: URL { folder("Exports") }

    static func url(for name: String) -> URL { mediaDir.appendingPathComponent(name) }

    static func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: url(for: name).path)
    }

    /// Dosyayı uygulamanın klasörüne kopyalar ve yeni adını döner
    static func importFile(from source: URL, fallbackExt: String = "mov") throws -> String {
        let ext = source.pathExtension.isEmpty ? fallbackExt : source.pathExtension.lowercased()
        let name = UUID().uuidString + "." + ext
        try FileManager.default.copyItem(at: source, to: url(for: name))
        return name
    }

    static func write(_ data: Data, ext: String) throws -> String {
        let name = UUID().uuidString + "." + ext
        try data.write(to: url(for: name), options: .atomic)
        return name
    }

    static func newFileName(ext: String) -> String { UUID().uuidString + "." + ext }

    struct VideoInfo {
        var duration: Double
        var width: Double
        var height: Double
        var hasVideo: Bool
        var hasAudio: Bool
    }

    static func videoInfo(_ name: String) async -> VideoInfo {
        let asset = AVURLAsset(url: url(for: name))
        let d = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
        var w = 1080.0, h = 1920.0
        var hasVideo = false
        if let track = try? await asset.loadTracks(withMediaType: .video).first {
            hasVideo = true
            if let n = try? await track.load(.naturalSize), let t = try? await track.load(.preferredTransform) {
                let r = CGRect(origin: .zero, size: n).applying(t)
                w = abs(r.width)
                h = abs(r.height)
            }
        }
        let hasAudio = ((try? await asset.loadTracks(withMediaType: .audio)) ?? []).isEmpty == false
        return VideoInfo(duration: d.isFinite ? d : 0, width: w, height: h, hasVideo: hasVideo, hasAudio: hasAudio)
    }

    static func imageSize(_ name: String) -> CGSize {
        guard let img = UIImage(contentsOfFile: url(for: name).path) else { return CGSize(width: 1080, height: 1920) }
        return CGSize(width: img.size.width * img.scale, height: img.size.height * img.scale)
    }
}

/// Galeriden video almak için
struct MovieFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { file in
            SentTransferredFile(file.url)
        } importing: { received in
            let name = try MediaStore.importFile(from: received.file)
            return MovieFile(url: MediaStore.url(for: name))
        }
    }
}

/// Galeriden seçilen bir öğe (video ya da fotoğraf), uygulamanın klasörüne kopyalanmış hâliyle
struct ImportedMedia {
    var kind: MediaKind
    var fileName: String
    var duration: Double
    var width: Double
    var height: Double
    var hasAudio: Bool
}

enum MediaImporter {
    static func load(_ item: PhotosPickerItem) async throws -> ImportedMedia? {
        let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
        if isMovie {
            guard let movie = try await item.loadTransferable(type: MovieFile.self) else { return nil }
            let name = movie.url.lastPathComponent
            let info = await MediaStore.videoInfo(name)
            guard info.duration > 0.1, info.hasVideo else { return nil }
            return ImportedMedia(kind: .video, fileName: name, duration: info.duration,
                                 width: info.width, height: info.height, hasAudio: info.hasAudio)
        }
        guard let data = try await item.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return nil }
        let isPNG = item.supportedContentTypes.contains { $0.conforms(to: .png) }
        let name: String
        if isPNG {
            name = try MediaStore.write(data, ext: "png")
        } else {
            // Yönü düzeltilmiş JPEG olarak kaydet
            let fixed = img.normalized()
            name = try MediaStore.write(fixed.jpegData(compressionQuality: 0.95) ?? data, ext: "jpg")
        }
        let size = MediaStore.imageSize(name)
        return ImportedMedia(kind: .image, fileName: name, duration: 3600, width: size.width, height: size.height, hasAudio: false)
    }
}

extension UIImage {
    func normalized() -> UIImage {
        if imageOrientation == .up { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw(in: CGRect(origin: .zero, size: size)) }
    }
}

// MARK: - Yazı tipleri

struct FontOption: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let title: String
}

enum FontLibrary {
    static let builtIn: [FontOption] = [
        .init(name: "System", title: "Sistem"),
        .init(name: "Rounded", title: "Yuvarlak"),
        .init(name: "Serif", title: "Serif"),
        .init(name: "Mono", title: "Mono"),
        .init(name: "AvenirNext-Heavy", title: "Avenir Heavy"),
        .init(name: "AvenirNext-DemiBold", title: "Avenir"),
        .init(name: "AvenirNextCondensed-Heavy", title: "Avenir Dar"),
        .init(name: "Futura-Bold", title: "Futura"),
        .init(name: "Futura-CondensedExtraBold", title: "Futura Dar"),
        .init(name: "HelveticaNeue-Bold", title: "Helvetica"),
        .init(name: "HelveticaNeue-CondensedBlack", title: "Helvetica Black"),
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
        .init(name: "Baskerville-Bold", title: "Baskerville"),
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

    static var all: [FontOption] { custom + builtIn }

    /// Uygulama açılışında yüklenmiş fontları kaydeder
    static func registerSaved() {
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
                        custom.insert(.init(name: n, title: n), at: 0)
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
            font = UIFont(name: style.fontName, size: size) ?? .systemFont(ofSize: size, weight: weight)
        }
        if style.italic, let d = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) {
            font = UIFont(descriptor: d, size: size)
        }
        return font
    }
}

extension UIColor {
    convenience init(hex: String, alpha: CGFloat = 1) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(red: CGFloat((v >> 16) & 0xFF) / 255,
                  green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255,
                  alpha: alpha)
    }

    var isLight: Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.6
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(clamp(r, 0, 1) * 255), Int(clamp(g, 0, 1) * 255), Int(clamp(b, 0, 1) * 255))
    }
}

extension Color {
    init(hex: String) { self.init(uiColor: UIColor(hex: hex)) }
}
