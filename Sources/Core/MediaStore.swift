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
