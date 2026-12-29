import AVFoundation
import CoreImage
import Metal
import UIKit

/// Her kareyi GPU'da çizen özel kompozitör
final class ArdCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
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
                guard let instruction = request.videoCompositionInstruction as? ArdInstruction,
                      let output = request.renderContext.newPixelBuffer() else {
                    request.finish(with: NSError(domain: "ArdCut", code: 1))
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
            let c = seg.clip
            var img = MediaFX.prepare(raw, crop: c.crop, flipH: c.flipH, flipV: c.flipV)
            if !c.stabData.isEmpty {
                img = MediaFX.stabilized(img, clip: c, srcTime: c.sourceTime(atLocal: t - seg.start))
            }
            img = ImageFX.chroma(img, c.chroma)
            if c.removeBackground { img = MediaFX.removePerson(img) }
            img = ImageFX.adjust(img, c.adjust)
            img = ImageFX.filter(img, c.filter, intensity: c.filterIntensity, lut: c.lutName)
            img = FilmFX.apply(img, c.texture, seed: (t * 24).rounded())
            img = MediaFX.applyMask(img, c.mask)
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
            let local = t - seg.start
            let base = KeyframeMath.transform(seg.clip.transformKeys, base: seg.clip.transform, at: local)
            let (tr, blur) = MediaFX.animate(base, seg.clip.animation, local: local, duration: seg.duration)
            var placedImg = place(img, canvas: size, fill: seg.clip.fit == .fill, transform: tr)
            if blur > 0.1 { placedImg = ImageFX.blur(placedImg, radius: blur * Double(size.height) / 1080) }
            placedImg = ImageFX.opacity(placedImg, tr.opacity)
            return MediaFX.effect(placedImg, seg.clip.effect, intensity: seg.clip.effectIntensity, local: local, canvas: canvas)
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
            let local = t - l.start
            img = MediaFX.prepare(img, crop: l.crop, flipH: l.flipH, flipV: l.flipV)
            img = ImageFX.chroma(img, l.chroma)
            if l.removeBackground { img = MediaFX.removePerson(img) }
            img = ImageFX.adjust(img, l.adjust)
            img = ImageFX.filter(img, l.filter, intensity: l.filterIntensity, lut: l.lutName)
            img = FilmFX.apply(img, l.texture, seed: (t * 24).rounded())
            img = MediaFX.applyMask(img, l.mask)
            let base = KeyframeMath.transform(l.transformKeys, base: l.transform, at: local)
            let (tr, blur) = MediaFX.animate(base, l.animation, local: local, duration: l.duration)
            img = place(img, canvas: size, fill: false, transform: tr)
            if blur > 0.1 { img = ImageFX.blur(img, radius: blur * Double(size.height) / 1080) }
            img = ImageFX.opacity(img, tr.opacity)
            img = MediaFX.effect(img, l.effect, intensity: l.effectIntensity, local: local, canvas: canvas)
            out = ImageFX.blend(img, over: out, mode: l.blend).cropped(to: canvas)
        }

        // Sinema şeritleri
        out = letterbox(out, p.canvas, t: t, duration: p.duration, size: size)

        // Metinler ve altyazılar
        for item in p.texts where t >= item.start && t < item.end {
            if let img = textImage(item, at: t, size: size) {
                out = img.composited(over: out)
            }
        }

        return out.cropped(to: canvas)
    }

    static func letterbox(_ img: CIImage, _ c: CanvasSettings, t: Double, duration: Double, size: CGSize) -> CIImage {
        guard c.letterbox > 0.001 else { return img }
        let end = c.letterboxEnd > c.letterboxStart ? c.letterboxEnd : duration + 1
        guard t >= c.letterboxStart, t <= end else { return img }
        var k = 1.0
        if c.letterboxAnimate {
            let a = 0.6
            k = min(1, max(0, (t - c.letterboxStart) / a))
            if c.letterboxEnd > c.letterboxStart { k = min(k, max(0, (end - t) / a)) }
            k = k * k * (3 - 2 * k)
        }
        let h = CGFloat(c.letterbox * k) * size.height
        guard h > 0.5 else { return img }
        let black = CIImage(color: .black)
        let top = black.cropped(to: CGRect(x: 0, y: size.height - h, width: size.width, height: h))
        let bottom = black.cropped(to: CGRect(x: 0, y: 0, width: size.width, height: h))
        return top.composited(over: bottom.composited(over: img))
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
        func rotated(_ img: CIImage?, _ degrees: Double, _ s: CGFloat) -> CIImage? {
            guard let img else { return nil }
            let m = CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
                .concatenating(CGAffineTransform(rotationAngle: CGFloat(-degrees * .pi / 180)))
                .concatenating(CGAffineTransform(scaleX: s, y: s))
                .concatenating(CGAffineTransform(translationX: size.width / 2, y: size.height / 2))
            return img.transformed(by: m)
        }
        // Kenarlarına kadar dolu tam kareler (yerleşik CI geçişleri için)
        let fullA = (a ?? CIImage(color: .black)).composited(over: base).cropped(to: canvas)
        let fullB = (b ?? CIImage(color: .black)).composited(over: base).cropped(to: canvas)
        let k = size.height / 1080
        let bell = sin(Double.pi * p)
        let center = CIVector(x: size.width / 2, y: size.height / 2)
        let extent = CIVector(cgRect: canvas)
        func mix(_ x: CIImage, _ y: CIImage, _ t: Double) -> CIImage {
            ImageFX.opacity(y, t).composited(over: x).cropped(to: canvas)
        }
        func builtin(_ name: String, _ params: [String: Any]) {
            var all = params
            all[kCIInputTargetImageKey] = fullB
            all[kCIInputTimeKey] = p
            out = fullA.applyingFilter(name, parameters: all).cropped(to: canvas)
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
        case .wipeRight:
            put(a)
            put(b?.cropped(to: CGRect(x: size.width * CGFloat(1 - e), y: 0, width: size.width * CGFloat(e), height: size.height)))
        case .wipeUp:
            put(a)
            put(b?.cropped(to: CGRect(x: 0, y: 0, width: size.width, height: size.height * CGFloat(e))))
        case .wipeDown:
            put(a)
            put(b?.cropped(to: CGRect(x: 0, y: size.height * CGFloat(1 - e), width: size.width, height: size.height * CGFloat(e))))
        case .slideDown:
            put(shifted(a, dx: 0, dy: -CGFloat(e) * size.height))
            put(shifted(b, dx: 0, dy: CGFloat(1 - e) * size.height))
        case .coverLeft:
            put(a)
            put(shifted(b, dx: CGFloat(1 - e) * size.width, dy: 0))
        case .coverRight:
            put(a)
            put(shifted(b, dx: -CGFloat(1 - e) * size.width, dy: 0))
        case .coverUp:
            put(a)
            put(shifted(b, dx: 0, dy: -CGFloat(1 - e) * size.height))
        case .coverDown:
            put(a)
            put(shifted(b, dx: 0, dy: CGFloat(1 - e) * size.height))
        case .revealLeft:
            put(b)
            put(shifted(a, dx: -CGFloat(e) * size.width, dy: 0))
        case .revealUp:
            put(b)
            put(shifted(a, dx: 0, dy: CGFloat(e) * size.height))
        case .blur:
            out = ImageFX.blur(mix(fullA, fullB, e), radius: bell * 28 * k)
        case .dissolve:
            let noise = CIFilter(name: "CIRandomGenerator")?.outputImage?
                .transformed(by: CGAffineTransform(scaleX: 6 * k, y: 6 * k))
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
                .cropped(to: canvas) ?? fullA
            builtin("CIDisintegrateWithMaskTransition", ["inputMaskImage": noise, "inputShadowRadius": 0, "inputShadowDensity": 0])
        case .zoomBlur:
            out = mix(fullA, fullB, e).clampedToExtent()
                .applyingFilter("CIZoomBlur", parameters: [kCIInputCenterKey: center, "inputAmount": bell * 45 * k])
                .cropped(to: canvas)
        case .spin:
            if p < 0.5 {
                put(rotated(a, e * 180, CGFloat(1 - 0.5 * e)), alpha: 1 - e * 0.5)
            } else {
                put(rotated(b, -(1 - e) * 180, CGFloat(0.5 + 0.5 * e)), alpha: 0.5 + e * 0.5)
            }
        case .swirl:
            let src = p < 0.5 ? fullA : fullB
            out = src.clampedToExtent().applyingFilter("CITwirlDistortion", parameters: [
                kCIInputCenterKey: center,
                kCIInputRadiusKey: max(size.width, size.height) * 0.7,
                kCIInputAngleKey: bell * 7
            ]).cropped(to: canvas)
        case .circleOpen, .circleClose:
            let r = hypot(size.width, size.height) / 2
            let open = kind == .circleOpen
            let rad = r * CGFloat(open ? e : 1 - e)
            let mask = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: center,
                "inputRadius0": max(0, rad),
                "inputRadius1": rad + 3 * k,
                "inputColor0": CIColor.white,
                "inputColor1": CIColor.black
            ])?.outputImage?.cropped(to: canvas)
            if let mask {
                out = (open ? fullB : fullA).applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: open ? fullA : fullB,
                    kCIInputMaskImageKey: mask
                ]).cropped(to: canvas)
            }
        case .curtain:
            put(b)
            let half = size.width / 2
            put(shifted(fullA.cropped(to: CGRect(x: 0, y: 0, width: half, height: size.height)), dx: -CGFloat(e) * half, dy: 0))
            put(shifted(fullA.cropped(to: CGRect(x: half, y: 0, width: half, height: size.height)), dx: CGFloat(e) * half, dy: 0))
        case .bars:
            builtin("CIBarsSwipeTransition", [kCIInputAngleKey: Double.pi, kCIInputWidthKey: 40 * k, "inputBarOffset": 12])
        case .flash:
            out = mix(fullA, fullB, p < 0.5 ? 0 : 1)
            put(CIImage(color: .white).cropped(to: canvas), alpha: pow(bell, 1.5))
        case .glitch:
            let src = p < 0.5 ? fullA : fullB
            let amt = bell * 0.035 * Double(size.width)
            func channel(_ r: CGFloat, _ g: CGFloat, _ bl: CGFloat) -> CIImage {
                src.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: bl, w: 0)])
            }
            let jitter = CGFloat(sin(p * 90)) * CGFloat(amt) * 0.4
            let red = channel(1, 0, 0).transformed(by: CGAffineTransform(translationX: CGFloat(amt) + jitter, y: 0))
            let green = channel(0, 1, 0)
            let blue = channel(0, 0, 1).transformed(by: CGAffineTransform(translationX: -CGFloat(amt), y: jitter))
            out = red.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: green])
                .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: blue])
                .cropped(to: canvas)
        case .pixelate:
            let src = mix(fullA, fullB, p < 0.5 ? 0 : 1)
            out = src.clampedToExtent().applyingFilter("CIPixellate", parameters: [
                kCIInputCenterKey: center, kCIInputScaleKey: max(1, bell * 60 * k)]).cropped(to: canvas)
        case .shake:
            let amp = CGFloat(bell) * size.width * 0.04
            let dx = CGFloat(sin(p * 50)) * amp, dy = CGFloat(cos(p * 37)) * amp * 0.6
            out = mix(fullA, fullB, e).clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: canvas)
        case .ripple:
            let shading = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.15)).cropped(to: canvas)
            builtin("CIRippleTransition", [kCIInputCenterKey: center, kCIInputExtentKey: extent,
                                           "inputShadingImage": shading, kCIInputWidthKey: 120 * k, kCIInputScaleKey: 40])
        case .pageCurl:
            let shading = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.25)).cropped(to: canvas)
            builtin("CIPageCurlTransition", ["inputBacksideImage": fullA, "inputShadingImage": shading,
                                             kCIInputExtentKey: extent, kCIInputAngleKey: Double.pi * 0.85,
                                             kCIInputRadiusKey: 120 * k])
        case .copyMachine:
            builtin("CICopyMachineTransition", [kCIInputExtentKey: extent, kCIInputColorKey: CIColor(red: 0.6, green: 1, blue: 1),
                                                kCIInputAngleKey: 0, kCIInputWidthKey: 200 * k, "inputOpacity": 1.3])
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

        var highlight: NSRange? = nil
        var shownItem = item
        if item.isCaption, item.captionMode != .plain, let idx = CaptionTiming.currentIndex(item, local: local) {
            let ranges = CaptionTiming.ranges(item)
            if idx < ranges.count {
                switch item.captionMode {
                case .plain: break
                case .highlight:
                    highlight = ranges[idx]
                case .reveal:
                    let ns = TextRenderer.displayText(item) as NSString
                    let endIdx = min(ns.length, ranges[idx].location + ranges[idx].length)
                    visible = ns.substring(to: endIdx).count
                    highlight = ranges[idx]
                case .single:
                    let ws = CaptionTiming.words(item)
                    shownItem.text = ws[idx].text
                }
            }
        }

        guard let img = TextRenderer.ciImage(for: shownItem, canvas: size, visibleCount: visible, highlight: highlight) else { return nil }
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
