import AVFoundation
import CoreImage
import ImageIO

/// Bir ana klibin kompozisyondaki yeri
struct MainSegment {
    var clip: Clip
    var trackID: CMPersistentTrackID?
    var start: Double
    var orientation: CGImagePropertyOrientation
    var transitionIn: Transition?
    var transitionInDuration: Double
    var transitionOutDuration: Double
    var duration: Double { clip.duration }
    var end: Double { start + duration }
}

struct OverlaySegment {
    var layer: OverlayLayer
    var trackID: CMPersistentTrackID?
    var orientation: CGImagePropertyOrientation
}

/// Çizim motorunun her karede okuduğu anlık durum
final class RenderModel {
    let project: EditorProject
    let main: [MainSegment]
    let overlays: [OverlaySegment]

    init(project: EditorProject, main: [MainSegment], overlays: [OverlaySegment]) {
        self.project = project
        self.main = main
        self.overlays = overlays
    }

    /// Sadece görsel değişikliklerde kompozisyonu yeniden kurmadan günceller
    func updating(_ p: EditorProject) -> RenderModel {
        let newMain = main.enumerated().map { i, seg -> MainSegment in
            var s = seg
            if i < p.clips.count, p.clips[i].id == seg.clip.id { s.clip = p.clips[i] }
            else if let c = p.clips.first(where: { $0.id == seg.clip.id }) { s.clip = c }
            if i > 0, i - 1 < p.clips.count {
                s.transitionIn = p.clips[i - 1].transition
            }
            return s
        }
        let newOverlays = overlays.map { seg -> OverlaySegment in
            var s = seg
            if let l = p.layers.first(where: { $0.id == seg.layer.id }) { s.layer = l }
            return s
        }
        // Katman sırası projedeki sıraya uysun
        let ordered = p.layers.compactMap { l in newOverlays.first { $0.layer.id == l.id } }
        return RenderModel(project: p, main: newMain, overlays: ordered)
    }
}

final class RenderBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _model: RenderModel

    init(_ model: RenderModel) { _model = model }

    var model: RenderModel {
        get { lock.lock(); defer { lock.unlock() }; return _model }
        set { lock.lock(); _model = newValue; lock.unlock() }
    }
}

final class TFKInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid
    let box: RenderBox

    init(timeRange: CMTimeRange, trackIDs: [CMPersistentTrackID], box: RenderBox) {
        self.timeRange = timeRange
        self.requiredSourceTrackIDs = trackIDs.isEmpty ? nil : trackIDs.map { NSNumber(value: $0) }
        self.box = box
    }
}

enum Orientation {
    static func from(_ t: CGAffineTransform) -> CGImagePropertyOrientation {
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.01 }
        if near(t.a, 0), near(t.b, 1), near(t.c, -1), near(t.d, 0) { return .right }
        if near(t.a, 0), near(t.b, -1), near(t.c, 1), near(t.d, 0) { return .left }
        if near(t.a, -1), near(t.b, 0), near(t.c, 0), near(t.d, -1) { return .down }
        if near(t.a, -1), near(t.d, 1) { return .upMirrored }
        return .up
    }
}
