import Foundation
import AVFoundation
import PhotosUI
import SwiftUI

enum Selection: Equatable {
    case none
    case clip(UUID)
    case layer(UUID)
    case text(UUID)
    case audio(UUID)
    case transition(UUID)
}

enum DragEdge {
    case left, right, move
}

@MainActor
final class EditorViewModel: ObservableObject {
    @Published var project = EditorProject()
    @Published var selection: Selection = .none
    @Published var currentTime: Double = 0
    @Published var isPlaying = false
    @Published var isScrubbing = false
    @Published var pps: Double = 50
    @Published var busyMessage: String?
    @Published var busyProgress: Double?
    @Published var errorMessage: String?
    @Published var toast: String?
    @Published private(set) var undoCount = 0
    @Published private(set) var redoCount = 0
    @Published var snapEnabled = true
    @Published var snapIndicator: Double?
    @Published var eyedropperActive = false
    @Published var coverEditing = false
    /// Oto kesim analizinin işaretleri (uygulanana kadar videoya dokunulmaz)
    @Published var cutMarks: [CutMark] = []
    @Published var cutSettings = AutoCutSettings()

    let player = AVPlayer()
    let projectID: UUID
    private var lastSnapPoint: Double?
    private var coverTask: Task<Void, Never>?
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    private var undoStack: [EditorProject] = []
    private var redoStack: [EditorProject] = []
    private var liveBase: EditorProject?
    private var dragOrigin: EditorProject?
    private var built: BuildResult?
    private var buildTask: Task<Void, Never>?
    private var lastTrackKey: EditorProject.TrackKey?
    private var lastAudioKey: EditorProject.AudioKey?
    private var refreshPending = false
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var seekInFlight = false
    private var pendingSeek: Double?

    init(projectID: UUID) {
        self.projectID = projectID
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        FontLibrary.setup()
        load()

        player.automaticallyWaitsToMinimizeStalling = false
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            Task { @MainActor in self?.tick(t.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isPlaying = false
                self.currentTime = self.project.duration
            }
        }
        rebuild()
    }

    // MARK: - Oynatma

    private func tick(_ t: Double) {
        guard isPlaying, !isScrubbing, t.isFinite else { return }
        currentTime = min(t, project.duration)
    }

    func togglePlay() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        guard !project.clips.isEmpty else { return }
        if currentTime >= project.duration - 0.05 { seek(0) }
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func seek(_ t: Double) {
        let c = clamp(t, 0, max(0, project.duration))
        currentTime = c
        player.seek(to: CompositionBuilder.time(c), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func scrub(to t: Double) {
        let c = clamp(t, 0, max(0, project.duration))
        currentTime = c
        if seekInFlight { pendingSeek = c; return }
        seekInFlight = true
        player.seek(to: CompositionBuilder.time(c), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.seekInFlight = false
                if let p = self.pendingSeek {
                    self.pendingSeek = nil
                    self.scrub(to: p)
                }
            }
        }
    }

    func step(frames: Int) {
        pause()
        seek(currentTime + Double(frames) / 30)
    }

    // MARK: - Düzenleme / geri alma

    func edit(_ change: (inout EditorProject) -> Void) {
        endLive()
        let before = project
        change(&project)
        guard project != before else { return }
        pushUndo(before)
        didChange()
    }

    func beginLive() {
        if liveBase == nil { liveBase = project }
    }

    func live(_ change: (inout EditorProject) -> Void) {
        beginLive()
        change(&project)
        scheduleRefresh()
    }

    func endLive() {
        dragOrigin = nil
        snapIndicator = nil
        lastSnapPoint = nil
        guard let base = liveBase else { return }
        liveBase = nil
        if base != project {
            pushUndo(base)
            didChange()
        }
    }

    var canUndo: Bool { undoCount > 0 }
    var canRedo: Bool { redoCount > 0 }

    func undo() {
        endLive()
        guard let p = undoStack.popLast() else { return }
        redoStack.append(project)
        project = p
        syncCounts()
        didChange()
    }

    func redo() {
        endLive()
        guard let p = redoStack.popLast() else { return }
        undoStack.append(project)
        project = p
        syncCounts()
        didChange()
    }

    private func pushUndo(_ p: EditorProject) {
        undoStack.append(p)
        if undoStack.count > 80 { undoStack.removeFirst() }
        redoStack.removeAll()
        syncCounts()
    }

    private func syncCounts() {
        undoCount = undoStack.count
        redoCount = redoStack.count
    }

    private func didChange() {
        validateSelection()
        save()
        if built == nil || project.trackKey != lastTrackKey {
            rebuild()
        } else if let b = built {
            b.box.model = b.box.model.updating(project)
            if project.audioKey != lastAudioKey {
                player.currentItem?.audioMix = CompositionBuilder.audioMix(project, map: b.audioMap)
                lastAudioKey = project.audioKey
            }
            refreshFrame()
        }
        if currentTime > project.duration { seek(project.duration) }
    }

    private func validateSelection() {
        switch selection {
        case .clip(let id), .transition(let id):
            if !project.clips.contains(where: { $0.id == id }) { selection = .none }
        case .layer(let id):
            if !project.layers.contains(where: { $0.id == id }) { selection = .none }
        case .text(let id):
            if !project.texts.contains(where: { $0.id == id }) { selection = .none }
        case .audio(let id):
            if !project.audios.contains(where: { $0.id == id }) { selection = .none }
        case .none: break
        }
    }

    // MARK: - Önizleme

    private func rebuild() {
        let p = project
        lastTrackKey = p.trackKey
        lastAudioKey = p.audioKey
        buildTask?.cancel()

        guard !p.clips.isEmpty else {
            player.replaceCurrentItem(with: nil)
            built = nil
            currentTime = 0
            isPlaying = false
            return
        }

        let keep = currentTime
        let wasPlaying = isPlaying
        buildTask = Task {
            do {
                let result = try await CompositionBuilder.build(p, renderSize: p.previewSize, fps: 30)
                if Task.isCancelled { return }
                if project != p { result.box.model = result.box.model.updating(project) }
                let item = AVPlayerItem(asset: result.composition)
                item.videoComposition = result.videoComposition
                item.audioMix = result.audioMix
                built = result
                player.replaceCurrentItem(with: item)
                seek(min(keep, p.duration))
                if wasPlaying { player.play() }
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
    }

    private func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        Task {
            try? await Task.sleep(nanoseconds: 40_000_000)
            refreshPending = false
            guard let b = built, project.trackKey == lastTrackKey else { return }
            b.box.model = b.box.model.updating(project)
            refreshFrame()
        }
    }

    /// Duraklatılmışken aynı kareyi yeniden çizdirir
    private func refreshFrame() {
        guard !isPlaying, let item = player.currentItem, let vc = built?.videoComposition,
              let copy = vc.mutableCopy() as? AVMutableVideoComposition else { return }
        item.videoComposition = copy
    }

    // MARK: - Kayıt

    private func save() {
        ProjectStore.save(projectID, project)
        scheduleCoverUpdate()
    }

    private func load() {
        guard var p = ProjectStore.load(projectID) else { return }
        p.clips.removeAll { !MediaStore.exists($0.fileName) }
        p.layers.removeAll { !MediaStore.exists($0.fileName) }
        p.audios.removeAll { !MediaStore.exists($0.fileName) }
        project = p
    }

    /// Editörden çıkarken oynatıcıyı durdurur ve son hâli kaydeder
    func close() {
        endLive()
        pause()
        buildTask?.cancel()
        if let o = timeObserver { player.removeTimeObserver(o) }
        timeObserver = nil
        if let e = endObserver { NotificationCenter.default.removeObserver(e) }
        endObserver = nil
        player.replaceCurrentItem(with: nil)
        coverTask?.cancel()
        // Hiçbir şey eklenmemiş boş projeyi listede bırakma
        if project.clips.isEmpty && project.texts.isEmpty && project.layers.isEmpty && project.audios.isEmpty {
            ProjectStore.delete(projectID)
            return
        }
        ProjectStore.save(projectID, project)
        let p = project, id = projectID
        Task { await Self.renderCover(project: p, id: id) }
    }

    // MARK: - Kapak

    private func scheduleCoverUpdate() {
        coverTask?.cancel()
        let p = project, id = projectID
        coverTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if Task.isCancelled { return }
            await Self.renderCover(project: p, id: id)
        }
    }

    /// Projelerim ekranındaki küçük kapak resmini üretir
    static func renderCover(project p: EditorProject, id: UUID) async {
        guard !p.clips.isEmpty else { return }
        if let img = await coverImage(project: p, maxSide: 480) {
            ProjectStore.saveCover(id, img)
        }
    }

    /// Kapak karesini (efektler ve kapak yazısıyla) üretir
    static func coverImage(project p: EditorProject, maxSide: CGFloat?, renderSize: CGSize? = nil) async -> UIImage? {
        let size = renderSize ?? p.renderSize(.p1080)
        guard let built = try? await CompositionBuilder.build(p, renderSize: size, fps: 30) else { return nil }
        let gen = AVAssetImageGenerator(asset: built.composition)
        gen.videoComposition = built.videoComposition
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        if let m = maxSide { gen.maximumSize = CGSize(width: m, height: m) }
        let t = clamp(p.coverTime ?? 0.05, 0.02, max(0.02, p.duration - 0.05))
        guard let cg = try? await gen.image(at: CompositionBuilder.time(t)).image else { return nil }
        var img = UIImage(cgImage: cg)
        let title = p.coverTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty {
            let canvas = CGSize(width: cg.width, height: cg.height)
            let item = TextItem(text: title, start: 0, end: 1, style: p.coverStyle, transform: Transform2D())
            let textImg = TextRenderer.image(for: item, canvas: canvas)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            img = UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
                img.draw(in: CGRect(origin: .zero, size: canvas))
                textImg.draw(in: CGRect(x: (canvas.width - textImg.size.width) / 2, y: (canvas.height - textImg.size.height) / 2,
                                        width: textImg.size.width, height: textImg.size.height))
            }
        }
        return img
    }

    // MARK: - Seçili öğeler

    func clipIndex(_ id: UUID) -> Int? { project.clips.firstIndex { $0.id == id } }
    func layerIndex(_ id: UUID) -> Int? { project.layers.firstIndex { $0.id == id } }
    func textIndex(_ id: UUID) -> Int? { project.texts.firstIndex { $0.id == id } }
    func audioIndex(_ id: UUID) -> Int? { project.audios.firstIndex { $0.id == id } }

    var selectedClipIndex: Int? { if case .clip(let id) = selection { return clipIndex(id) }; return nil }
    var selectedLayerIndex: Int? { if case .layer(let id) = selection { return layerIndex(id) }; return nil }
    var selectedTextIndex: Int? { if case .text(let id) = selection { return textIndex(id) }; return nil }
    var selectedAudioIndex: Int? { if case .audio(let id) = selection { return audioIndex(id) }; return nil }

    func select(_ s: Selection) {
        selection = s
        if case .text(let id) = s, let i = textIndex(id) {
            let t = project.texts[i]
            if currentTime < t.start || currentTime >= t.end { pause(); seek(t.start + 0.01) }
        }
    }

    /// Seçili öğenin zaman çizelgesindeki başlangıcı
    func selectionStart() -> Double? {
        switch selection {
        case .clip(let id): return clipIndex(id).map { project.clipStart($0) }
        case .layer(let id): return layerIndex(id).map { project.layers[$0].start }
        case .text(let id): return textIndex(id).map { project.texts[$0].start }
        case .audio(let id): return audioIndex(id).map { project.audios[$0].start }
        default: return nil
        }
    }

    // MARK: - Dönüşüm (konum / ölçek / döndürme / opaklık)

    var supportsTransform: Bool {
        switch selection {
        case .clip, .layer, .text: return true
        default: return false
        }
    }

    func currentTransform() -> Transform2D? {
        let t = currentTime
        switch selection {
        case .clip(let id):
            guard let i = clipIndex(id) else { return nil }
            let c = project.clips[i]
            return KeyframeMath.transform(c.transformKeys, base: c.transform, at: t - project.clipStart(i))
        case .layer(let id):
            guard let i = layerIndex(id) else { return nil }
            let l = project.layers[i]
            return KeyframeMath.transform(l.transformKeys, base: l.transform, at: t - l.start)
        case .text(let id):
            guard let i = textIndex(id) else { return nil }
            let x = project.texts[i]
            return KeyframeMath.transform(x.transformKeys, base: x.transform, at: t - x.start)
        default:
            return nil
        }
    }

    /// Keyframe varsa imlecin olduğu ana yazar, yoksa sabit değeri değiştirir
    func setTransform(_ tr: Transform2D) {
        let t = currentTime
        live { p in
            switch selection {
            case .clip(let id):
                guard let i = p.clips.firstIndex(where: { $0.id == id }) else { return }
                if p.clips[i].transformKeys.isEmpty { p.clips[i].transform = tr }
                else { KeyframeMath.upsert(&p.clips[i].transformKeys, time: t - p.clipStart(i), value: tr) }
            case .layer(let id):
                guard let i = p.layers.firstIndex(where: { $0.id == id }) else { return }
                if p.layers[i].transformKeys.isEmpty { p.layers[i].transform = tr }
                else { KeyframeMath.upsert(&p.layers[i].transformKeys, time: t - p.layers[i].start, value: tr) }
            case .text(let id):
                guard let i = p.texts.firstIndex(where: { $0.id == id }) else { return }
                if p.texts[i].transformKeys.isEmpty { p.texts[i].transform = tr }
                else { KeyframeMath.upsert(&p.texts[i].transformKeys, time: t - p.texts[i].start, value: tr) }
            default: break
            }
        }
    }

    // MARK: - Ses seviyesi

    var supportsVolume: Bool {
        switch selection {
        case .clip(let id): return clipIndex(id).map { project.clips[$0].kind == .video } ?? false
        case .layer(let id): return layerIndex(id).map { project.layers[$0].kind == .video } ?? false
        case .audio: return true
        default: return false
        }
    }

    func currentVolume() -> Double? {
        let t = currentTime
        switch selection {
        case .clip(let id):
            guard let i = clipIndex(id) else { return nil }
            let c = project.clips[i]
            return KeyframeMath.scalar(c.volumeKeys, base: c.volume, at: t - project.clipStart(i))
        case .layer(let id):
            guard let i = layerIndex(id) else { return nil }
            let l = project.layers[i]
            return KeyframeMath.scalar(l.volumeKeys, base: l.volume, at: t - l.start)
        case .audio(let id):
            guard let i = audioIndex(id) else { return nil }
            let a = project.audios[i]
            return KeyframeMath.scalar(a.volumeKeys, base: a.volume, at: t - a.start)
        default:
            return nil
        }
    }

    func setVolume(_ v: Double) {
        let t = currentTime
        live { p in
            switch selection {
            case .clip(let id):
                guard let i = p.clips.firstIndex(where: { $0.id == id }) else { return }
                if p.clips[i].volumeKeys.isEmpty { p.clips[i].volume = v }
                else { KeyframeMath.upsert(&p.clips[i].volumeKeys, time: t - p.clipStart(i), value: v) }
            case .layer(let id):
                guard let i = p.layers.firstIndex(where: { $0.id == id }) else { return }
                if p.layers[i].volumeKeys.isEmpty { p.layers[i].volume = v }
                else { KeyframeMath.upsert(&p.layers[i].volumeKeys, time: t - p.layers[i].start, value: v) }
            case .audio(let id):
                guard let i = p.audios.firstIndex(where: { $0.id == id }) else { return }
                if p.audios[i].volumeKeys.isEmpty { p.audios[i].volume = v }
                else { KeyframeMath.upsert(&p.audios[i].volumeKeys, time: t - p.audios[i].start, value: v) }
            default: break
            }
        }
    }

    // MARK: - Keyframe

    var supportsKeyframes: Bool {
        switch selection {
        case .clip, .layer, .text, .audio: return true
        default: return false
        }
    }

    /// Seçili öğenin keyframe'leri (zaman çizelgesinde mutlak saniye)
    var keyframeTimes: [Double] {
        guard let s = selectionStart() else { return [] }
        var times: [Double] = []
        switch selection {
        case .clip(let id):
            if let i = clipIndex(id) { times = project.clips[i].transformKeys.map(\.time) + project.clips[i].volumeKeys.map(\.time) }
        case .layer(let id):
            if let i = layerIndex(id) { times = project.layers[i].transformKeys.map(\.time) + project.layers[i].volumeKeys.map(\.time) }
        case .text(let id):
            if let i = textIndex(id) { times = project.texts[i].transformKeys.map(\.time) }
        case .audio(let id):
            if let i = audioIndex(id) { times = project.audios[i].volumeKeys.map(\.time) }
        default: break
        }
        return Array(Set(times.map { ($0 * 100).rounded() / 100 })).sorted().map { $0 + s }
    }

    var hasKeyframeAtPlayhead: Bool {
        keyframeTimes.contains { abs($0 - currentTime) < 0.05 }
    }

    func toggleKeyframe() {
        guard let start = selectionStart() else { return }
        let local = currentTime - start
        let tr = currentTransform()
        let vol = currentVolume()
        let remove = hasKeyframeAtPlayhead
        edit { p in
            func toggleT(_ keys: inout [Keyframe<Transform2D>], _ value: Transform2D?) {
                if remove { keys.removeAll { abs($0.time - local) < 0.05 } }
                else if let value { KeyframeMath.upsert(&keys, time: local, value: value) }
            }
            func toggleV(_ keys: inout [Keyframe<Double>], _ value: Double?) {
                if remove { keys.removeAll { abs($0.time - local) < 0.05 } }
                else if let value { KeyframeMath.upsert(&keys, time: local, value: value) }
            }
            switch selection {
            case .clip(let id):
                guard let i = p.clips.firstIndex(where: { $0.id == id }) else { return }
                toggleT(&p.clips[i].transformKeys, tr)
                if p.clips[i].kind == .video { toggleV(&p.clips[i].volumeKeys, vol) }
            case .layer(let id):
                guard let i = p.layers.firstIndex(where: { $0.id == id }) else { return }
                toggleT(&p.layers[i].transformKeys, tr)
                if p.layers[i].kind == .video { toggleV(&p.layers[i].volumeKeys, vol) }
            case .text(let id):
                guard let i = p.texts.firstIndex(where: { $0.id == id }) else { return }
                toggleT(&p.texts[i].transformKeys, tr)
            case .audio(let id):
                guard let i = p.audios.firstIndex(where: { $0.id == id }) else { return }
                toggleV(&p.audios[i].volumeKeys, vol)
            default: break
            }
        }
        flash(remove ? "Keyframe silindi" : "Keyframe eklendi")
    }

    func clearKeyframes() {
        edit { p in
            switch selection {
            case .clip(let id):
                if let i = p.clips.firstIndex(where: { $0.id == id }) {
                    if let f = p.clips[i].transformKeys.first { p.clips[i].transform = f.value }
                    if let f = p.clips[i].volumeKeys.first { p.clips[i].volume = f.value }
                    p.clips[i].transformKeys = []; p.clips[i].volumeKeys = []
                }
            case .layer(let id):
                if let i = p.layers.firstIndex(where: { $0.id == id }) {
                    if let f = p.layers[i].transformKeys.first { p.layers[i].transform = f.value }
                    if let f = p.layers[i].volumeKeys.first { p.layers[i].volume = f.value }
                    p.layers[i].transformKeys = []; p.layers[i].volumeKeys = []
                }
            case .text(let id):
                if let i = p.texts.firstIndex(where: { $0.id == id }) {
                    if let f = p.texts[i].transformKeys.first { p.texts[i].transform = f.value }
                    p.texts[i].transformKeys = []
                }
            case .audio(let id):
                if let i = p.audios.firstIndex(where: { $0.id == id }) {
                    if let f = p.audios[i].volumeKeys.first { p.audios[i].volume = f.value }
                    p.audios[i].volumeKeys = []
                }
            default: break
            }
        }
    }

    func flash(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            if toast == message { toast = nil }
        }
    }

    // MARK: - Zaman çizelgesinde sürükleme

    func beginDrag() {
        beginLive()
        if dragOrigin == nil { dragOrigin = project }
        if isPlaying { pause() }
    }

    // MARK: - Manyetik yapışma

    private func snapPoints(for target: Selection, in o: EditorProject) -> [Double] {
        var pts: [Double] = [0, currentTime, o.duration]
        let starts = o.clipStarts
        for (i, c) in o.clips.enumerated() {
            if case .clip(let id) = target, id == c.id {
                pts.append(starts[i])
                break
            }
            pts.append(starts[i])
            pts.append(starts[i] + c.duration)
        }
        for l in o.layers where target != .layer(l.id) { pts += [l.start, l.end] }
        for x in o.texts where target != .text(x.id) { pts += [x.start, x.end] }
        for a in o.audios where target != .audio(a.id) { pts += [a.start, a.end] }
        for a in o.audios { pts += a.timelineBeats }
        return pts
    }

    private func edges(for target: Selection, edge: DragEdge, in o: EditorProject) -> [Double] {
        switch target {
        case .clip(let id):
            guard edge == .right, let i = o.clips.firstIndex(where: { $0.id == id }) else { return [] }
            return [o.clipStart(i) + o.clips[i].duration]
        case .layer(let id):
            guard let l = o.layers.first(where: { $0.id == id }) else { return [] }
            return edge == .left ? [l.start] : edge == .right ? [l.end] : [l.start, l.end]
        case .text(let id):
            guard let x = o.texts.first(where: { $0.id == id }) else { return [] }
            return edge == .left ? [x.start] : edge == .right ? [x.end] : [x.start, x.end]
        case .audio(let id):
            guard let a = o.audios.first(where: { $0.id == id }) else { return [] }
            return edge == .left ? [a.start] : edge == .right ? [a.end] : [a.start, a.end]
        default:
            return []
        }
    }

    private func snapped(_ d: Double, target: Selection, edge: DragEdge, origin o: EditorProject) -> Double {
        guard snapEnabled else { return d }
        let es = edges(for: target, edge: edge, in: o)
        guard !es.isEmpty else { return d }
        let threshold = 12 / pps
        var best: (dist: Double, adj: Double, point: Double)?
        for e in es {
            for p in snapPoints(for: target, in: o) {
                let dist = abs(e + d - p)
                if dist < threshold, dist < (best?.dist ?? .infinity) {
                    best = (dist, p - (e + d), p)
                }
            }
        }
        if let b = best {
            if lastSnapPoint != b.point {
                haptic.impactOccurred()
                lastSnapPoint = b.point
            }
            snapIndicator = b.point
            return d + b.adj
        }
        lastSnapPoint = nil
        snapIndicator = nil
        return d
    }

    func drag(_ target: Selection, edge: DragEdge, delta rawDelta: Double) {
        guard let o = dragOrigin else { return }
        let d = snapped(rawDelta, target: target, edge: edge, origin: o)
        var p = o
        switch target {
        case .clip(let id):
            guard let i = o.clips.firstIndex(where: { $0.id == id }) else { return }
            var c = o.clips[i]
            if c.kind == .image {
                if edge == .left { c.end = max(0.3, c.end - d) }
                if edge == .right { c.end = max(0.3, c.end + d) }
            } else {
                if edge == .left { c.start = clamp(c.start + d * c.speed, 0, c.end - 0.1 * c.speed) }
                if edge == .right { c.end = clamp(c.end + d * c.speed, c.start + 0.1 * c.speed, c.sourceDuration) }
            }
            p.clips[i] = c

        case .layer(let id):
            guard let i = o.layers.firstIndex(where: { $0.id == id }) else { return }
            var l = o.layers[i]
            switch edge {
            case .move:
                l.start = max(0, l.start + d)
            case .left:
                if l.kind == .video {
                    let newIn = clamp(l.inPoint + d, 0, l.outPoint - 0.1)
                    let actual = newIn - l.inPoint
                    if l.start + actual < 0 { break }
                    l.inPoint = newIn
                    l.start += actual
                } else {
                    let actual = clamp(d, -l.start, l.duration - 0.3)
                    l.start += actual
                    l.outPoint -= actual
                }
            case .right:
                l.outPoint = l.kind == .video ? clamp(l.outPoint + d, l.inPoint + 0.1, l.sourceDuration)
                                              : max(l.inPoint + 0.3, l.outPoint + d)
            }
            p.layers[i] = l

        case .audio(let id):
            guard let i = o.audios.firstIndex(where: { $0.id == id }) else { return }
            var a = o.audios[i]
            switch edge {
            case .move:
                a.start = max(0, a.start + d)
            case .left:
                let newIn = clamp(a.inPoint + d * a.speed, 0, a.outPoint - 0.1)
                let actual = (newIn - a.inPoint) / a.speed
                if a.start + actual >= 0 {
                    a.inPoint = newIn
                    a.start += actual
                }
            case .right:
                a.outPoint = clamp(a.outPoint + d * a.speed, a.inPoint + 0.1, a.sourceDuration)
            }
            p.audios[i] = a

        case .text(let id):
            guard let i = o.texts.firstIndex(where: { $0.id == id }) else { return }
            var x = o.texts[i]
            switch edge {
            case .move:
                let shift = max(-x.start, d)
                x.start += shift
                x.end += shift
            case .left:
                x.start = clamp(x.start + d, 0, x.end - 0.1)
            case .right:
                x.end = max(x.start + 0.1, x.end + d)
            }
            p.texts[i] = x

        default:
            return
        }
        project = p
        scheduleRefresh()
    }

    // MARK: - İçe aktarma

    func importMedia(_ items: [PhotosPickerItem], asLayer: Bool) async {
        guard !items.isEmpty else { return }
        busyMessage = "Medya alınıyor…"
        defer { busyMessage = nil }

        var media: [ImportedMedia] = []
        for item in items {
            do {
                if let m = try await MediaImporter.load(item) { media.append(m) }
            } catch {
                errorMessage = "Medya alınamadı: \(error.localizedDescription)"
            }
        }
        guard !media.isEmpty else { return }

        if asLayer {
            let total = project.duration
            let start = min(currentTime, max(0, total - 0.5))
            let layers = media.map { m -> OverlayLayer in
                let len = m.kind == .video ? m.duration : min(3, max(0.5, total - start))
                return OverlayLayer(kind: m.kind, fileName: m.fileName, sourceDuration: m.duration,
                                    pixelWidth: m.width, pixelHeight: m.height, start: start, inPoint: 0, outPoint: len)
            }
            edit { $0.layers.append(contentsOf: layers) }
            if let last = layers.last { selection = .layer(last.id) }
        } else {
            let clips = media.map { m -> Clip in
                Clip(kind: m.kind, fileName: m.fileName, sourceDuration: m.duration,
                     pixelWidth: m.width, pixelHeight: m.height,
                     start: 0, end: m.kind == .video ? m.duration : 3)
            }
            let wasEmpty = project.clips.isEmpty
            edit { p in
                if !wasEmpty, let i = p.clipIndex(at: currentTime) {
                    p.clips.insert(contentsOf: clips, at: i + 1)
                } else {
                    p.clips.append(contentsOf: clips)
                }
            }
            if wasEmpty { seek(0) }
        }
    }

    func importAudio(fromFile url: URL) async {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        busyMessage = "Ses alınıyor…"
        defer { busyMessage = nil }
        do {
            let name = try MediaStore.importFile(from: url, fallbackExt: "m4a")
            let info = await MediaStore.videoInfo(name)
            guard info.hasAudio, info.duration > 0.1 else {
                errorMessage = "Bu dosyada ses bulunamadı."
                return
            }
            addAudio(AudioItem(kind: .music, fileName: name, title: url.deletingPathExtension().lastPathComponent,
                               sourceDuration: info.duration, start: currentTime, outPoint: info.duration))
        } catch {
            errorMessage = "Ses alınamadı: \(error.localizedDescription)"
        }
    }

    /// Galerideki bir videonun sesini ayrı ses olarak ekler
    func importAudio(fromVideo item: PhotosPickerItem) async {
        busyMessage = "Videodan ses ayrılıyor…"
        defer { busyMessage = nil }
        do {
            guard let movie = try await item.loadTransferable(type: MovieFile.self) else { return }
            let name = movie.url.lastPathComponent
            let info = await MediaStore.videoInfo(name)
            guard info.hasAudio else {
                errorMessage = "Bu videoda ses yok."
                return
            }
            addAudio(AudioItem(kind: .extracted, fileName: name, title: "Videodan ses",
                               sourceDuration: info.duration, start: currentTime, outPoint: info.duration))
        } catch {
            errorMessage = "Ses alınamadı: \(error.localizedDescription)"
        }
    }

    func addAudio(_ item: AudioItem) {
        edit { $0.audios.append(item) }
        selection = .audio(item.id)
    }

    func addVoiceover(fileName: String, duration: Double, at start: Double) {
        addAudio(AudioItem(kind: .voiceover, fileName: fileName, title: "Seslendirme",
                           sourceDuration: duration, start: start, outPoint: duration))
    }

    // MARK: - Ana klip işlemleri

    func splitAtPlayhead() {
        let t = currentTime
        switch selection {
        case .layer(let id):
            guard let i = layerIndex(id) else { return }
            let l = project.layers[i]
            let local = t - l.start
            guard local > 0.1, l.duration - local > 0.1 else { return }
            var a = l, b = l
            b.id = UUID()
            a.outPoint = l.inPoint + local
            b.start = t
            b.inPoint = l.kind == .video ? l.inPoint + local : 0
            b.outPoint = l.kind == .video ? l.outPoint : l.duration - local
            splitKeys(&a.transformKeys, &b.transformKeys, at: local)
            splitKeys(&a.volumeKeys, &b.volumeKeys, at: local)
            edit { $0.layers[i] = a; $0.layers.insert(b, at: i + 1) }
            selection = .layer(b.id)

        case .audio(let id):
            guard let i = audioIndex(id) else { return }
            let a0 = project.audios[i]
            let local = t - a0.start
            guard local > 0.1, a0.duration - local > 0.1 else { return }
            var a = a0, b = a0
            b.id = UUID()
            let src = a0.inPoint + local * a0.speed
            a.outPoint = src
            b.inPoint = src
            b.start = t
            splitKeys(&a.volumeKeys, &b.volumeKeys, at: local)
            a.fadeOut = 0
            b.fadeIn = 0
            edit { $0.audios[i] = a; $0.audios.insert(b, at: i + 1) }
            selection = .audio(b.id)

        case .text(let id):
            guard let i = textIndex(id) else { return }
            let x = project.texts[i]
            guard t - x.start > 0.1, x.end - t > 0.1 else { return }
            var a = x, b = x
            b.id = UUID()
            a.end = t
            b.start = t
            splitKeys(&a.transformKeys, &b.transformKeys, at: t - x.start)
            edit { $0.texts[i] = a; $0.texts.insert(b, at: i + 1) }
            selection = .text(b.id)

        default:
            guard let i = project.clipIndex(at: t) else { return }
            let c = project.clips[i]
            let localTimeline = t - project.clipStart(i)
            let local = c.start + localTimeline * c.speed
            guard localTimeline > 0.1, c.duration - localTimeline > 0.1 else { return }
            var a = c, b = c
            b.id = UUID()
            if c.kind == .image {
                a.end = localTimeline
                b.end = c.end - localTimeline
            } else {
                a.end = local
                b.start = local
            }
            a.transition = Transition()
            a.fadeOut = 0
            b.fadeIn = 0
            splitKeys(&a.transformKeys, &b.transformKeys, at: localTimeline)
            splitKeys(&a.volumeKeys, &b.volumeKeys, at: localTimeline)
            edit { $0.clips[i] = a; $0.clips.insert(b, at: i + 1) }
            selection = .clip(b.id)
        }
    }

    private func splitKeys<V>(_ a: inout [Keyframe<V>], _ b: inout [Keyframe<V>], at local: Double) {
        let original = a
        a = original.filter { $0.time <= local }
        b = original.filter { $0.time >= local }.map { Keyframe(time: $0.time - local, value: $0.value) }
    }

    func deleteSelection() {
        switch selection {
        case .clip(let id):
            guard let i = clipIndex(id) else { return }
            edit { _ = $0.clips.remove(at: i) }
        case .layer(let id):
            guard let i = layerIndex(id) else { return }
            edit { _ = $0.layers.remove(at: i) }
        case .text(let id):
            guard let i = textIndex(id) else { return }
            edit { _ = $0.texts.remove(at: i) }
        case .audio(let id):
            guard let i = audioIndex(id) else { return }
            edit { _ = $0.audios.remove(at: i) }
        default:
            return
        }
        selection = .none
    }

    func duplicateSelection() {
        switch selection {
        case .clip(let id):
            guard let i = clipIndex(id) else { return }
            var c = project.clips[i]
            c.id = UUID()
            edit { $0.clips.insert(c, at: i + 1) }
            selection = .clip(c.id)
        case .layer(let id):
            guard let i = layerIndex(id) else { return }
            var l = project.layers[i]
            l.id = UUID()
            l.start = l.end
            edit { $0.layers.insert(l, at: i + 1) }
            selection = .layer(l.id)
        case .text(let id):
            guard let i = textIndex(id) else { return }
            var x = project.texts[i]
            x.id = UUID()
            x.transform.y = min(0.45, x.transform.y + 0.06)
            edit { $0.texts.append(x) }
            selection = .text(x.id)
        case .audio(let id):
            guard let i = audioIndex(id) else { return }
            var a = project.audios[i]
            a.id = UUID()
            a.start = a.end
            edit { $0.audios.append(a) }
            selection = .audio(a.id)
        default: break
        }
    }

    func moveSelectedClip(by offset: Int) {
        guard let i = selectedClipIndex else { return }
        let j = i + offset
        guard j >= 0, j < project.clips.count else { return }
        edit { $0.clips.swapAt(i, j) }
        seek(project.clipStart(j) + 0.01)
    }

    func moveSelectedLayer(by offset: Int) {
        guard let i = selectedLayerIndex else { return }
        let j = i + offset
        guard j >= 0, j < project.layers.count else { return }
        edit { $0.layers.swapAt(i, j) }
        flash(offset > 0 ? "Öne alındı" : "Arkaya gönderildi")
    }

    /// Klibin sesini ayrı bir ses öğesi yapar, klibi sessize alır
    func extractAudioFromSelectedClip() async {
        if let i = selectedLayerIndex {
            let l = project.layers[i]
            let info = await MediaStore.videoInfo(l.fileName)
            guard info.hasAudio else { errorMessage = "Bu katmanda ses yok."; return }
            let item = AudioItem(kind: .extracted, fileName: l.fileName, title: "Ayrılmış ses", sourceDuration: l.sourceDuration,
                                 start: l.start, inPoint: l.inPoint, outPoint: l.outPoint, speed: 1, volume: l.volume,
                                 fadeIn: l.fadeIn, fadeOut: l.fadeOut, volumeKeys: l.volumeKeys)
            edit { $0.layers[i].muted = true; $0.audios.append(item) }
            selection = .audio(item.id)
            flash("Ses ayrıldı")
            return
        }
        guard let i = selectedClipIndex else { return }
        let c = project.clips[i]
        guard c.kind == .video else { return }
        let info = await MediaStore.videoInfo(c.fileName)
        guard info.hasAudio else { errorMessage = "Bu klipte ses yok."; return }
        let item = AudioItem(kind: .extracted, fileName: c.fileName, title: "Ayrılmış ses", sourceDuration: c.sourceDuration,
                             start: project.clipStart(i), inPoint: c.start, outPoint: c.end, speed: c.speed, volume: c.volume,
                             fadeIn: c.fadeIn, fadeOut: c.fadeOut, volumeKeys: c.volumeKeys)
        edit { $0.clips[i].muted = true; $0.audios.append(item) }
        selection = .audio(item.id)
        flash("Ses ayrıldı")
    }

    /// Seçili sesi m4a dosyası olarak dışa aktarır
    func exportSelectedAudio() async -> URL? {
        busyMessage = "Ses dosyası hazırlanıyor…"
        defer { busyMessage = nil }
        do {
            switch selection {
            case .audio(let id):
                guard let i = audioIndex(id) else { return nil }
                let a = project.audios[i]
                return try await AudioTools.exportM4A(fileName: a.fileName, from: a.inPoint, to: a.outPoint, title: a.title)
            case .clip(let id):
                guard let i = clipIndex(id) else { return nil }
                let c = project.clips[i]
                return try await AudioTools.exportM4A(fileName: c.fileName, from: c.start, to: c.end, title: "ArdCut-ses")
            case .layer(let id):
                guard let i = layerIndex(id) else { return nil }
                let l = project.layers[i]
                return try await AudioTools.exportM4A(fileName: l.fileName, from: l.inPoint, to: l.outPoint, title: "ArdCut-ses")
            default:
                return nil
            }
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// İmleçteki kareyi dondurur (2 sn'lik fotoğraf klibi ekler)
    func freezeFrame() async {
        guard let i = project.clipIndex(at: currentTime) else { return }
        let c = project.clips[i]
        guard c.kind == .video else { return }
        pause()
        let localTimeline = currentTime - project.clipStart(i)
        let src = clamp(c.start + localTimeline * c.speed, 0, c.sourceDuration - 0.05)
        busyMessage = "Kare donduruluyor…"
        defer { busyMessage = nil }
        do {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: MediaStore.url(for: c.fileName)))
            gen.appliesPreferredTrackTransform = true
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            let cg = try await gen.image(at: CompositionBuilder.time(src)).image
            guard let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.95) else { return }
            let name = try MediaStore.write(data, ext: "jpg")
            var freeze = Clip(kind: .image, fileName: name, sourceDuration: 3600,
                              pixelWidth: Double(cg.width), pixelHeight: Double(cg.height), start: 0, end: 2)
            freeze.transform = KeyframeMath.transform(c.transformKeys, base: c.transform, at: localTimeline)
            freeze.fit = c.fit
            freeze.adjust = c.adjust
            freeze.filter = c.filter
            freeze.filterIntensity = c.filterIntensity

            let canSplit = localTimeline > 0.1 && c.duration - localTimeline > 0.1
            edit { p in
                if canSplit {
                    var a = c, b = c
                    b.id = UUID()
                    a.end = clamp(c.start + localTimeline * c.speed, c.start + 0.05, c.end)
                    b.start = a.end
                    a.transition = Transition()
                    p.clips[i] = a
                    p.clips.insert(freeze, at: i + 1)
                    p.clips.insert(b, at: i + 2)
                } else {
                    p.clips.insert(freeze, at: i + 1)
                }
            }
            selection = .clip(freeze.id)
            flash("Kare donduruldu")
        } catch {
            errorMessage = "Kare alınamadı: \(error.localizedDescription)"
        }
    }

    // MARK: - Metin ve altyazı

    func addText() {
        let total = max(project.duration, 0.5)
        let start = min(currentTime, max(0, total - 0.5))
        let item = TextItem(text: "Metin", start: start, end: min(start + 3, total))
        edit { $0.texts.append(item) }
        selection = .text(item.id)
    }

    func addCaptionAtPlayhead() {
        let total = max(project.duration, 0.5)
        let start = min(currentTime, max(0, total - 0.5))
        let item = TextItem(text: "Altyazı", start: start, end: min(start + 2, total), isCaption: true,
                            style: project.captionStyle, transform: Transform2D(y: 0.3))
        edit { $0.texts.append(item) }
        selection = .text(item.id)
    }

    func replaceCaptions(_ items: [TextItem]) {
        edit { p in
            p.texts.removeAll { $0.isCaption }
            p.texts.append(contentsOf: items)
        }
        flash("\(items.count) altyazı eklendi")
    }

    /// Seçili altyazının stilini (ve konumunu) tüm altyazılara uygular
    func applyStyleToAllCaptions() {
        guard let i = selectedTextIndex else { return }
        let src = project.texts[i]
        edit { p in
            p.captionStyle = src.style
            for k in p.texts.indices where p.texts[k].isCaption {
                p.texts[k].style = src.style
                p.texts[k].transform = src.transform
                p.texts[k].animIn = src.animIn
                p.texts[k].animOut = src.animOut
                p.texts[k].captionMode = src.captionMode
            }
        }
        flash("Tüm altyazılara uygulandı")
    }

    func setSelectedTextStartToPlayhead() {
        guard let i = selectedTextIndex else { return }
        let t = currentTime
        edit { $0.texts[i].start = min(t, $0.texts[i].end - 0.1) }
    }

    func setSelectedTextEndToPlayhead() {
        guard let i = selectedTextIndex else { return }
        let t = currentTime
        edit { $0.texts[i].end = max(t, $0.texts[i].start + 0.1) }
    }

    func importFont(_ url: URL) -> String? {
        do {
            let names = try FontLibrary.importFont(from: url)
            objectWillChange.send()
            return names.first
        } catch {
            errorMessage = "Font yüklenemedi: \(error.localizedDescription)"
            return nil
        }
    }

    // MARK: - Yeşil ekran damlalığı

    /// Önizlemede dokunulan noktadaki rengi seçili klibin/katmanın yeşil ekran rengi yapar
    func pickChromaColor(at p: CGPoint, canvas: CGSize) async {
        eyedropperActive = false
        let t = currentTime
        var fileName = "", kind = MediaKind.video, srcTime = 0.0
        var tr = Transform2D(), fill = false, pw = 1.0, ph = 1.0
        switch selection {
        case .clip(let id):
            guard let i = clipIndex(id) else { return }
            let c = project.clips[i]
            let local = t - project.clipStart(i)
            fileName = c.fileName; kind = c.kind; srcTime = c.start + local * c.speed
            tr = KeyframeMath.transform(c.transformKeys, base: c.transform, at: local)
            fill = c.fit == .fill; pw = c.pixelWidth; ph = c.pixelHeight
        case .layer(let id):
            guard let i = layerIndex(id) else { return }
            let l = project.layers[i]
            let local = t - l.start
            fileName = l.fileName; kind = l.kind; srcTime = l.inPoint + local
            tr = KeyframeMath.transform(l.transformKeys, base: l.transform, at: local)
            pw = l.pixelWidth; ph = l.pixelHeight
        default:
            return
        }

        let cg: CGImage?
        if kind == .image {
            cg = UIImage(contentsOfFile: MediaStore.url(for: fileName).path)?.normalized().cgImage
        } else {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: MediaStore.url(for: fileName)))
            gen.appliesPreferredTrackTransform = true
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            cg = try? await gen.image(at: CompositionBuilder.time(max(0, srcTime))).image
        }
        guard let image = cg else { return }
        let iw = Double(image.width), ih = Double(image.height)
        let W = Double(canvas.width), H = Double(canvas.height)
        _ = pw; _ = ph
        let base = fill ? max(W / iw, H / ih) : min(W / iw, H / ih)
        let s = base * tr.scale
        let cx = W / 2 + tr.x * W, cy = H / 2 + tr.y * H
        var vx = Double(p.x) - cx, vy = Double(p.y) - cy
        let a = -tr.rotation * .pi / 180
        (vx, vy) = (vx * cos(a) - vy * sin(a), vx * sin(a) + vy * cos(a))
        let ux = iw / 2 + vx / s, uy = ih / 2 + vy / s
        guard ux >= 0, uy >= 0, ux < iw, uy < ih else {
            flash("Görüntünün dışına dokundun")
            return
        }
        guard let color = Self.sample(image, x: Int(ux), y: Int(uy)) else { return }
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)
        let deg = Double(hue) * 360
        edit { p in
            switch selection {
            case .clip(let id):
                if let i = p.clips.firstIndex(where: { $0.id == id }) { p.clips[i].chroma.enabled = true; p.clips[i].chroma.hue = deg }
            case .layer(let id):
                if let i = p.layers.firstIndex(where: { $0.id == id }) { p.layers[i].chroma.enabled = true; p.layers[i].chroma.hue = deg }
            default: break
            }
        }
        flash("Renk seçildi")
    }

    private static func sample(_ image: CGImage, x: Int, y: Int) -> UIColor? {
        var px = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
    }

    // MARK: - Yardımcı bağlamalar

    func binding<T>(_ get: @escaping (EditorProject) -> T, _ set: @escaping (inout EditorProject, T) -> Void) -> Binding<T> {
        Binding(get: { get(self.project) }, set: { v in self.live { set(&$0, v) } })
    }
}
