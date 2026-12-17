import AVFoundation
import CoreImage
import Metal
import UIKit

/// Her kareyi GPU'da çizen özel kompozitör
final class TFKCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    #if compiler(>=6.0)
    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA],
        kCVPixelBufferMetalCompatibilityKey as String: true
    ]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA],
        kCVPixelBufferMetalCompatibilityKey as String: true
    ]
    #else
    let sourcePixelBufferAttributes: [String: Any]? = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA],
        kCVPixelBufferMetalCompatibilityKey as String: true
    ]
    let requiredPixelBufferAttributesForRenderContext: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA],
        kCVPixelBufferMetalCompatibilityKey as String: true
    ]
    #endif

    private static let sharedContext: CIContext = {
        let opts: [CIContextOption: Any] = [.cacheIntermediates: false,
                                            .outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any]
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: opts)
        }
        return CIContext(options: opts)
    }()

    private let queue = DispatchQueue(label: "tfk.compositor", qos: .userInteractive)
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async { [self] in
            autoreleasepool {
                guard let instruction = request.videoCompositionInstruction as? TFKInstruction,
                      let output = request.renderContext.newPixelBuffer() else {
                    request.finish(with: NSError(domain: "TFK", code: 1))
                    return
                }
                let size = request.renderContext.size
                let model = instruction.box.model
                let t = CMTimeGetSeconds(request.compositionTime)
                let image = FrameRenderer.render(model: model, time: t, size: size) { id in
                    request.sourceFrame(byTrackID: id)
                }
                Self.sharedContext.render(image, to: output, bounds: CGRect(origin: .zero, size: size), colorSpace: colorSpace)
                request.finish(withComposedVideoFrame: output)
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() {}
}

/// Bir anın görüntüsünü oluşturur
enum FrameRenderer {
    static func render(model: RenderModel, time t: Double, size: CGSize,
                       source: @escaping (CMPersistentTrackID) -> CVPixelBuffer?) -> CIImage {
        let p = model.project
        let canvas = CGRect(origin: .zero, size: size)
        var out = CIImage(color: CIColor(color: UIColor(hex: p.canvas.bgHex))).cropped(to: canvas)

        // Ana iz
        let active = model.main.filter { t >= $0.start - 0.0001 && t < $0.end + 0.0001 }
        let segs = Array(active.suffix(2))

        func mainImage(_ seg: MainSegment) -> CIImage? {
            guard let raw = frame(kind: seg.clip.kind, fileName: seg.clip.fileName, trackID: seg.trackID,
                                  orientation: seg.orientation, source: source) else { return nil }
            var img = ImageFX.adjust(raw, seg.clip.adjust)
            img = ImageFX.filter(img, seg.clip.filter, intensity: seg.clip.filterIntensity)
            return img
        }

        if p.canvas.background == .blur, let first = segs.first, let img = mainImage(first) {
            let cover = place(img, canvas: size, fill: true, transform: Transform2D(scale: 1.08))
            let small = max(4, p.canvas.blurAmount * 40 * size.height / 1080)
            out = ImageFX.blur(cover, radius: small)
                .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.08])
                .cropped(to: canvas)
                .composited(over: out)
        }

        func placed(_ seg: MainSegment) -> CIImage? {
            guard let img = mainImage(seg) else { return nil }
            let tr = KeyframeMath.transform(seg.clip.transformKeys, base: seg.clip.transform, at: t - seg.start)
            let placedImg = place(img, canvas: size, fill: seg.clip.fit == .fill, transform: tr)
            return ImageFX.opacity(placedImg, tr.opacity)
        }

        if segs.count == 2, let tin = segs[1].transitionIn, tin.kind != .none, segs[1].transitionInDuration > 0 {
            let a = segs[0], b = segs[1]
            let progress = clamp((t - b.start) / b.transitionInDuration, 0, 1)
            out = transition(tin.kind, progress: progress, a: placed(a), b: placed(b), over: out, size: size)
        } else if let seg = segs.last, let img = placed(seg) {
            out = img.composited(over: out)
        }

        // Katmanlar
        for ov in model.overlays {
            let l = ov.layer
            guard t >= l.start, t < l.end else { continue }
            guard var img = frame(kind: l.kind, fileName: l.fileName, trackID: ov.trackID,
                                  orientation: ov.orientation, source: source) else { continue }
            img = ImageFX.chroma(img, l.chroma)
            img = ImageFX.adjust(img, l.adjust)
            img = ImageFX.filter(img, l.filter, intensity: l.filterIntensity)
            let tr = KeyframeMath.transform(l.transformKeys, base: l.transform, at: t - l.start)
            img = place(img, canvas: size, fill: false, transform: tr)
            img = ImageFX.opacity(img, tr.opacity)
            out = ImageFX.blend(img, over: out, mode: l.blend).cropped(to: canvas)
        }

        // Metinler ve altyazılar
        for item in p.texts where t >= item.start && t < item.end {
            if let img = textImage(item, at: t, size: size) {
                out = img.composited(over: out)
            }
        }

        return out.cropped(to: canvas)
    }

    // MARK: Kaynak kare

    static func frame(kind: MediaKind, fileName: String, trackID: CMPersistentTrackID?,
                      orientation: CGImagePropertyOrientation,
                      source: @escaping (CMPersistentTrackID) -> CVPixelBuffer?) -> CIImage? {
        switch kind {
        case .image:
            return ImageCache.ciImage(fileName)
        case .video:
            guard let id = trackID, let buf = source(id) else { return nil }
            let img = CIImage(cvPixelBuffer: buf).oriented(orientation)
            let e = img.extent
            return img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        }
    }

    /// Görüntüyü tuvale yerleştirir. Transform: x/y merkezden kaydırma (aşağı pozitif), derece cinsinden döndürme.
    static func place(_ img: CIImage, canvas: CGSize, fill: Bool, transform tr: Transform2D, baseScale: CGFloat? = nil) -> CIImage {
        let e = img.extent
        guard e.width > 0, e.height > 0 else { return img }
        let base = baseScale ?? (fill ? max(canvas.width / e.width, canvas.height / e.height)
                                      : min(canvas.width / e.width, canvas.height / e.height))
        let s = base * CGFloat(tr.scale)
        var m = CGAffineTransform(translationX: -e.midX, y: -e.midY)
        m = m.concatenating(CGAffineTransform(scaleX: s, y: s))
        if tr.rotation != 0 {
            m = m.concatenating(CGAffineTransform(rotationAngle: -CGFloat(tr.rotation) * .pi / 180))
        }
        m = m.concatenating(CGAffineTransform(translationX: canvas.width / 2 + CGFloat(tr.x) * canvas.width,
                                              y: canvas.height / 2 - CGFloat(tr.y) * canvas.height))
        return img.transformed(by: m, highQualityDownsample: true)
    }

    // MARK: Geçişler

    static func transition(_ kind: TransitionKind, progress p: Double, a: CIImage?, b: CIImage?,
                           over base: CIImage, size: CGSize) -> CIImage {
        let canvas = CGRect(origin: .zero, size: size)
        var out = base
        let e = Ease.inOut(p)
        func shifted(_ img: CIImage?, dx: CGFloat, dy: CGFloat) -> CIImage? {
            img?.transformed(by: CGAffineTransform(translationX: dx, y: dy))
        }
        func scaled(_ img: CIImage?, _ s: CGFloat) -> CIImage? {
            guard let img else { return nil }
            let m = CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
                .concatenating(CGAffineTransform(scaleX: s, y: s))
                .concatenating(CGAffineTransform(translationX: size.width / 2, y: size.height / 2))
            return img.transformed(by: m)
        }
        func put(_ img: CIImage?, alpha: Double = 1) {
            guard let img else { return }
            out = ImageFX.opacity(img, alpha).composited(over: out)
        }

        switch kind {
        case .none:
            put(p < 0.5 ? a : b)
        case .crossfade:
            put(a)
            put(b, alpha: e)
        case .fadeBlack, .fadeWhite:
            let color: CIColor = kind == .fadeBlack ? .black : .white
            put(p < 0.5 ? a : b)
            let dim = p < 0.5 ? p * 2 : (1 - p) * 2
            put(CIImage(color: color).cropped(to: canvas), alpha: Ease.inOut(dim))
        case .slideLeft:
            put(shifted(a, dx: -CGFloat(e) * size.width, dy: 0))
            put(shifted(b, dx: CGFloat(1 - e) * size.width, dy: 0))
        case .slideRight:
            put(shifted(a, dx: CGFloat(e) * size.width, dy: 0))
            put(shifted(b, dx: -CGFloat(1 - e) * size.width, dy: 0))
        case .slideUp:
            put(shifted(a, dx: 0, dy: CGFloat(e) * size.height))
            put(shifted(b, dx: 0, dy: -CGFloat(1 - e) * size.height))
        case .zoomIn:
            put(scaled(b, 0.8 + 0.2 * CGFloat(e)), alpha: e)
            put(scaled(a, 1 + 0.6 * CGFloat(e)), alpha: 1 - e)
        case .zoomOut:
            put(a.map { $0 }, alpha: 1 - e)
            put(scaled(b, 1.6 - 0.6 * CGFloat(e)), alpha: e)
        case .wipe:
            put(a)
            if let b {
                put(b.cropped(to: CGRect(x: 0, y: 0, width: size.width * CGFloat(e), height: size.height)))
            }
        }
        return out.cropped(to: canvas)
    }

    // MARK: Metin

    static func textImage(_ item: TextItem, at t: Double, size: CGSize) -> CIImage? {
        let local = t - item.start
        let remain = item.end - t
        let dur = max(0.05, min(item.animDuration, item.duration / 2))
        let pIn = item.animIn == .none ? 1 : clamp(local / dur, 0, 1)
        let pOut = item.animOut == .none ? 1 : clamp(remain / dur, 0, 1)

        var visible: Int? = nil
        if item.animIn == .typewriter, pIn < 1 {
            let count = TextRenderer.displayText(item).count
            let typeDur = max(dur, min(item.duration * 0.6, Double(count) * 0.06))
            let tp = clamp(local / typeDur, 0, 1)
            if tp < 1 { visible = Int(Double(count) * tp) }
        }

        guard let img = TextRenderer.ciImage(for: item, canvas: size, visibleCount: visible) else { return nil }
        var tr = KeyframeMath.transform(item.transformKeys, base: item.transform, at: local)

        func apply(_ anim: TextAnimation, _ p: Double) {
            guard anim != .none, p < 1 else { return }
            let e = Ease.outCubic(p)
            switch anim {
            case .none, .typewriter: break
            case .fade: tr.opacity *= e
            case .pop:
                tr.scale *= 0.4 + 0.6 * Ease.outBack(p)
                tr.opacity *= min(1, p * 3)
            case .zoom:
                tr.scale *= 1.6 - 0.6 * e
                tr.opacity *= e
            case .slideUp:
                tr.y += (1 - e) * 0.08
                tr.opacity *= e
            case .slideDown:
                tr.y -= (1 - e) * 0.08
                tr.opacity *= e
            case .slideLeft:
                tr.x += (1 - e) * 0.2
                tr.opacity *= e
            case .slideRight:
                tr.x -= (1 - e) * 0.2
                tr.opacity *= e
            }
        }
        apply(item.animIn, pIn)
        apply(item.animOut == .slideUp ? .slideDown : (item.animOut == .slideDown ? .slideUp : item.animOut), pOut)

        let placed = place(img, canvas: size, fill: false, transform: tr, baseScale: 1)
        return ImageFX.opacity(placed, tr.opacity)
    }
}
