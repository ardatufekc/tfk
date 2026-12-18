import Foundation
import UIKit

/// Eski sürümlerde kaydedilmiş projeleri de açabilmek için eksik alanları varsayılanlarla doldurur
enum ProjectCodec {
    static func decode(_ data: Data) -> EditorProject? {
        if let p = try? JSONDecoder().decode(EditorProject.self, from: data) { return p }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }

        func dict<T: Encodable>(_ v: T) -> [String: Any] {
            guard let d = try? JSONEncoder().encode(v) else { return [:] }
            return ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any]) ?? [:]
        }
        let templates: [String: [String: Any]] = [
            "clips": dict(Clip(fileName: "", sourceDuration: 1, pixelWidth: 1, pixelHeight: 1, start: 0, end: 1)),
            "layers": dict(OverlayLayer(kind: .video, fileName: "", sourceDuration: 1, pixelWidth: 1, pixelHeight: 1, start: 0, outPoint: 1)),
            "audios": dict(AudioItem(kind: .music, fileName: "", title: "", sourceDuration: 1, start: 0, outPoint: 1)),
            "texts": dict(TextItem(text: "", start: 0, end: 1))
        ]
        var merged = merge(dict(EditorProject()), obj)
        for (key, template) in templates {
            if let arr = obj[key] as? [[String: Any]] {
                merged[key] = arr.map { merge(template, $0) }
            }
        }
        guard let d = try? JSONSerialization.data(withJSONObject: merged) else { return nil }
        return try? JSONDecoder().decode(EditorProject.self, from: d)
    }

    static func merge(_ base: [String: Any], _ over: [String: Any]) -> [String: Any] {
        var r = base
        for (k, v) in over {
            if let b = base[k] as? [String: Any], let o = v as? [String: Any] {
                r[k] = merge(b, o)
            } else {
                r[k] = v
            }
        }
        return r
    }
}

struct ProjectMeta: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var created: Date
    var modified: Date
    var duration: Double
}

/// Projeler: Documents/Projects/<id>/ içinde project.json, meta.json, cover.jpg
enum ProjectStore {
    static var root: URL { MediaStore.folder("Projects") }

    static func dir(_ id: UUID) -> URL {
        let d = root.appendingPathComponent(id.uuidString, isDirectory: true)
        if !FileManager.default.fileExists(atPath: d.path) {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return d
    }

    static func projectURL(_ id: UUID) -> URL { dir(id).appendingPathComponent("project.json") }
    static func metaURL(_ id: UUID) -> URL { dir(id).appendingPathComponent("meta.json") }
    static func coverURL(_ id: UUID) -> URL { dir(id).appendingPathComponent("cover.jpg") }

    static func list() -> [ProjectMeta] {
        migrateLegacy()
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let metas = dirs.compactMap { d -> ProjectMeta? in
            guard let data = try? Data(contentsOf: d.appendingPathComponent("meta.json")) else { return nil }
            return try? JSONDecoder().decode(ProjectMeta.self, from: data)
        }
        return metas.sorted { $0.modified > $1.modified }
    }

    static func meta(_ id: UUID) -> ProjectMeta? {
        guard let data = try? Data(contentsOf: metaURL(id)) else { return nil }
        return try? JSONDecoder().decode(ProjectMeta.self, from: data)
    }

    static func writeMeta(_ m: ProjectMeta) {
        if let data = try? JSONEncoder().encode(m) { try? data.write(to: metaURL(m.id), options: .atomic) }
    }

    @discardableResult
    static func create(name: String? = nil, project: EditorProject = EditorProject()) -> ProjectMeta {
        let id = UUID()
        let count = list().count
        let m = ProjectMeta(id: id, name: name ?? "Proje \(count + 1)", created: Date(), modified: Date(), duration: project.duration)
        writeMeta(m)
        save(id, project)
        return m
    }

    static func load(_ id: UUID) -> EditorProject? {
        guard let data = try? Data(contentsOf: projectURL(id)) else { return nil }
        return ProjectCodec.decode(data)
    }

    static func save(_ id: UUID, _ project: EditorProject) {
        if let data = try? JSONEncoder().encode(project) {
            try? data.write(to: projectURL(id), options: .atomic)
        }
        var m = meta(id) ?? ProjectMeta(id: id, name: "Proje", created: Date(), modified: Date(), duration: 0)
        m.modified = Date()
        m.duration = project.duration
        writeMeta(m)
    }

    static func saveCover(_ id: UUID, _ image: UIImage) {
        if let data = image.jpegData(compressionQuality: 0.8) {
            try? data.write(to: coverURL(id), options: .atomic)
        }
    }

    static func cover(_ id: UUID) -> UIImage? {
        UIImage(contentsOfFile: coverURL(id).path)
    }

    static func rename(_ id: UUID, to name: String) {
        guard var m = meta(id) else { return }
        m.name = name
        writeMeta(m)
    }

    @discardableResult
    static func duplicate(_ id: UUID) -> ProjectMeta? {
        guard let p = load(id), let m = meta(id) else { return nil }
        let copy = create(name: m.name + " kopya", project: p)
        if let c = cover(id) { saveCover(copy.id, c) }
        return copy
    }

    static func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: dir(id))
        cleanupMedia()
    }

    /// Hiçbir projenin kullanmadığı medya dosyalarını siler
    static func cleanupMedia() {
        var used = Set<String>()
        for m in list() {
            guard let p = load(m.id) else { continue }
            p.clips.forEach { used.insert($0.fileName) }
            p.layers.forEach { used.insert($0.fileName) }
            p.audios.forEach { used.insert($0.fileName) }
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: MediaStore.mediaDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let cutoff = Date().addingTimeInterval(-3600)
        for f in files where !used.contains(f.lastPathComponent) {
            // Yeni içe aktarılmış ama henüz projeye eklenmemiş dosyalara dokunma
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if date < cutoff { try? FileManager.default.removeItem(at: f) }
        }
    }

    /// İlk sürümdeki tek projeyi yeni yapıya taşır
    static func migrateLegacy() {
        let legacy = MediaStore.documents.appendingPathComponent("project.json")
        guard FileManager.default.fileExists(atPath: legacy.path),
              let data = try? Data(contentsOf: legacy) else { return }
        try? FileManager.default.removeItem(at: legacy)
        if let p = ProjectCodec.decode(data), !p.clips.isEmpty {
            create(name: "İlk projem", project: p)
        }
    }
}
