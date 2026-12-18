import Foundation
import SwiftUI

struct TemplateSlot: Codable, Equatable {
    var duration: Double
    var transition: String?
    var transitionDuration: Double?
    var animIn: String?
    var animOut: String?
    var loop: String?
    var effect: String?
    var speedCurve: String?
}

struct TemplateText: Codable, Equatable {
    var text: String
    var start: Double
    var end: Double
    var preset: String?
    var style: TextStyle?
    var animIn: String?
    var animOut: String?
    var x: Double?
    var y: Double?
    var size: Double?
}

struct VideoTemplate: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var category: String
    var description: String?
    var aspect: String?
    var filter: String?
    var filterIntensity: Double?
    var colorHex: String?
    var icon: String?
    var slots: [TemplateSlot]
    var texts: [TemplateText]
    var isUser: Bool?

    var duration: Double {
        var t = 0.0
        for (i, s) in slots.enumerated() {
            t += s.duration
            if i < slots.count - 1, let tr = s.transition, tr != "none" { t -= (s.transitionDuration ?? 0.4) }
        }
        return t
    }
}

struct TemplateIndex: Codable {
    var version: Int
    var templates: [VideoTemplate]
}

@MainActor
final class TemplateLibrary: ObservableObject {
    static let shared = TemplateLibrary()
    static let remoteURL = URL(string: "https://raw.githubusercontent.com/ardatufekc/tfk/main/templates/index.json")!

    @Published private(set) var templates: [VideoTemplate] = []
    @Published private(set) var isRefreshing = false

    static let categories = ["Şablonlarım", "Trend", "Reels", "Vlog", "Seyahat", "Slayt", "Beat", "Metin", "Özel gün", "İş"]

    private var cacheURL: URL { MediaStore.documents.appendingPathComponent("templates_cache.json") }
    private var userURL: URL { MediaStore.documents.appendingPathComponent("templates_user.json") }

    private init() {
        load()
    }

    private func load() {
        var all: [VideoTemplate] = []
        if let data = try? Data(contentsOf: userURL), let user = try? JSONDecoder().decode([VideoTemplate].self, from: data) {
            all += user
        }
        var base: [VideoTemplate] = []
        if let data = try? Data(contentsOf: cacheURL), let idx = try? JSONDecoder().decode(TemplateIndex.self, from: data) {
            base = idx.templates
        }
        if let url = Bundle.main.url(forResource: "templates", withExtension: "json"),
           let data = try? Data(contentsOf: url), let idx = try? JSONDecoder().decode(TemplateIndex.self, from: data) {
            // Uzaktan gelenlerde olmayan yerleşik şablonları ekle
            let ids = Set(base.map(\.id))
            base += idx.templates.filter { !ids.contains($0.id) }
        }
        all += base
        templates = all
    }

    /// Online kütüphaneden yeni şablonları çeker
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        var req = URLRequest(url: Self.remoteURL)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 15
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              (try? JSONDecoder().decode(TemplateIndex.self, from: data)) != nil else { return }
        try? data.write(to: cacheURL, options: .atomic)
        load()
    }

    func templates(in category: String?) -> [VideoTemplate] {
        guard let c = category else { return templates }
        if c == "Şablonlarım" { return templates.filter { $0.isUser == true } }
        return templates.filter { $0.category == c && $0.isUser != true }
    }

    // MARK: Kullanıcı şablonları

    func saveUserTemplate(from p: EditorProject, title: String) {
        var slots: [TemplateSlot] = []
        for (i, c) in p.clips.enumerated() {
            var s = TemplateSlot(duration: c.duration)
            if i < p.clips.count - 1, c.transition.kind != .none {
                s.transition = c.transition.kind.rawValue
                s.transitionDuration = c.transition.duration
            }
            if c.animation.inKind != .none { s.animIn = c.animation.inKind.rawValue }
            if c.animation.outKind != .none { s.animOut = c.animation.outKind.rawValue }
            if c.animation.loop != .none { s.loop = c.animation.loop.rawValue }
            if c.effect != .none { s.effect = c.effect.rawValue }
            if c.speedCurve != .none { s.speedCurve = c.speedCurve.rawValue }
            slots.append(s)
        }
        let texts = p.texts.filter { !$0.isCaption }.map {
            TemplateText(text: $0.text, start: $0.start, end: $0.end, preset: nil, style: $0.style,
                         animIn: $0.animIn.rawValue, animOut: $0.animOut.rawValue, x: $0.transform.x, y: $0.transform.y, size: nil)
        }
        let t = VideoTemplate(id: "user-" + UUID().uuidString, title: title, category: "Şablonlarım",
                              description: "Kendi şablonun", aspect: p.canvas.aspect.rawValue,
                              filter: p.clips.first?.filter.rawValue, filterIntensity: p.clips.first?.filterIntensity,
                              colorHex: "#3B6CF6", icon: "star.fill", slots: slots, texts: texts, isUser: true)
        var user = templates.filter { $0.isUser == true }
        user.insert(t, at: 0)
        if let data = try? JSONEncoder().encode(user) { try? data.write(to: userURL, options: .atomic) }
        load()
    }

    func deleteUserTemplate(_ id: String) {
        let user = templates.filter { $0.isUser == true && $0.id != id }
        if let data = try? JSONEncoder().encode(user) { try? data.write(to: userURL, options: .atomic) }
        load()
    }

    // MARK: Şablondan proje

    static func makeProject(_ t: VideoTemplate, media: [ImportedMedia]) -> EditorProject {
        var p = EditorProject()
        if let a = t.aspect, let ar = AspectRatio(rawValue: a) { p.canvas.aspect = ar }
        let filter = t.filter.flatMap(FilterPreset.init(rawValue:)) ?? .none
        for (i, slot) in t.slots.enumerated() where !media.isEmpty {
            let m = media[i % media.count]
            var c = Clip(kind: m.kind, fileName: m.fileName, sourceDuration: m.duration,
                         pixelWidth: m.width, pixelHeight: m.height, start: 0, end: 1)
            c.speedCurve = slot.speedCurve.flatMap(SpeedCurve.init(rawValue:)) ?? .none
            // Klibin istenen süreyi doldurması için kaynak uzunluğu
            let factor: Double
            if c.speedCurve == .none {
                factor = 1
            } else {
                var total = 0.0
                for k in 0..<SpeedCurve.segments { total += 0.1 / c.speedCurve.factor(k) }
                factor = 1 / total
            }
            if m.kind == .video {
                let need = slot.duration * factor
                let offset = media.count < t.slots.count ? min(max(0, m.duration - need), Double(i / max(1, media.count)) * need) : 0
                c.start = offset
                c.end = min(m.duration, offset + need)
            } else {
                c.end = slot.duration * factor
            }
            c.fit = .fill
            c.filter = filter
            c.filterIntensity = t.filterIntensity ?? 1
            if let tr = slot.transition.flatMap(TransitionKind.init(rawValue:)) {
                c.transition = Transition(kind: tr, duration: slot.transitionDuration ?? 0.4)
            }
            c.animation.inKind = slot.animIn.flatMap(ClipAnimKind.init(rawValue:)) ?? .none
            c.animation.outKind = slot.animOut.flatMap(ClipAnimKind.init(rawValue:)) ?? .none
            c.animation.loop = slot.loop.flatMap(ClipLoopKind.init(rawValue:)) ?? .none
            c.effect = slot.effect.flatMap(VideoEffect.init(rawValue:)) ?? .none
            p.clips.append(c)
        }
        if let last = p.clips.indices.last { p.clips[last].transition = Transition() }
        let total = p.duration
        for tt in t.texts where tt.start < total {
            var style = tt.style ?? TextPresets.all.first(where: { $0.id == tt.preset })?.style ?? TextStyle()
            if let s = tt.size { style.size = s }
            var item = TextItem(text: tt.text, start: tt.start, end: min(total, tt.end), style: style,
                                transform: Transform2D(x: tt.x ?? 0, y: tt.y ?? 0.25))
            item.animIn = tt.animIn.flatMap(TextAnimation.init(rawValue:)) ?? .none
            item.animOut = tt.animOut.flatMap(TextAnimation.init(rawValue:)) ?? .none
            p.texts.append(item)
        }
        return p
    }
}
