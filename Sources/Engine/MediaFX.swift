import CoreImage
import Vision
import UIKit

/// Klip ve katmanlar için ileri efektler: kırpma, sabitleme, arka plan silme, maske, animasyon, efekt
enum MediaFX {
    private static func normalize(_ i: CIImage) -> CIImage {
        i.transformed(by: CGAffineTransform(translationX: -i.extent.minX, y: -i.extent.minY))
    }

    // MARK: Kırp ve aynala

    static func prepare(_ img: CIImage, crop: CropRect, flipH: Bool, flipV: Bool) -> CIImage {
        var out = img
        if flipH { out = normalize(out.oriented(.upMirrored)) }
        if flipV { out = normalize(out.oriented(.downMirrored)) }
        if !crop.isFull {
            let e = out.extent
            // Kırpma dikdörtgeni üstten ölçülür, CI alttan ölçer
            let r = CGRect(x: e.width * CGFloat(crop.x),
                           y: e.height * CGFloat(1 - crop.y - crop.h),
                           width: e.width * CGFloat(crop.w),
                           height: e.height * CGFloat(crop.h)).integral.intersection(e)
            if r.width > 2, r.height > 2 { out = normalize(out.cropped(to: r)) }
        }
        return out
    }

    // MARK: Sabitleme

    static func stabilized(_ img: CIImage, clip: Clip, srcTime: Double) -> CIImage {
        let data = clip.stabData
        let idx = Int(((srcTime - clip.stabStart) * 15).rounded())
        guard idx >= 0, idx * 2 + 1 < data.count else { return img }
        let e = img.extent
        let dx = CGFloat(data[idx * 2]) * e.width
        let dy = CGFloat(data[idx * 2 + 1]) * e.height
        let z: CGFloat = 1.1
        let m = CGAffineTransform(translationX: dx, y: dy)
            .concatenating(CGAffineTransform(translationX: -e.midX, y: -e.midY))
            .concatenating(CGAffineTransform(scaleX: z, y: z))
            .concatenating(CGAffineTransform(translationX: e.midX, y: e.midY))
        return img.clampedToExtent().transformed(by: m).cropped(to: e)
    }

    // MARK: Yapay zekâ ile kişi ayırma

    static func personMask(_ img: CIImage, quality: VNGeneratePersonSegmentationRequest.QualityLevel = .balanced) -> CIImage? {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = quality
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(ciImage: img, options: [:])
        do { try handler.perform([req]) } catch { return nil }
        guard let buf = req.results?.first?.pixelBuffer else { return nil }
        let m = CIImage(cvPixelBuffer: buf)
        let sx = img.extent.width / m.extent.width, sy = img.extent.height / m.extent.height
        return m.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .transformed(by: CGAffineTransform(translationX: img.extent.minX, y: img.extent.minY))
    }

    static func removePerson(_ img: CIImage) -> CIImage {
        guard let mask = personMask(img) else { return img }
        return img.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(),
            kCIInputMaskImageKey: mask
        ]).cropped(to: img.extent)
    }

    // MARK: Maske

    static func maskImage(_ m: MaskSettings, size: CGSize) -> CIImage? {
        guard m.kind != .none else { return nil }
        let w = size.width, h = size.height
        let minSide = min(w, h)
        let cx = w * CGFloat(0.5 + m.x), cy = h * CGFloat(0.5 - m.y)
        let feather = max(1, CGFloat(m.feather) * minSide * 0.5)
        let white = CIImage(color: .white), black = CIImage(color: .black)
        let size0 = CGFloat(m.size) * minSide
        var shape: CIImage?

        switch m.kind {
        case .none:
            return nil
        case .circle:
            let r = size0 / 2
            shape = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: CIVector(x: 0, y: 0),
                "inputRadius0": max(0, r - feather / 2),
                "inputRadius1": r + feather / 2,
                "inputColor0": CIColor.white,
                "inputColor1": CIColor.black
            ])?.outputImage?.transformed(by: CGAffineTransform(scaleX: CGFloat(m.aspect), y: 1))
        case .rect:
            let rw = size0 * CGFloat(m.aspect), rh = size0
            shape = white.cropped(to: CGRect(x: -rw / 2, y: -rh / 2, width: rw, height: rh))
                .composited(over: black)
                .applyingGaussianBlur(sigma: Double(feather) / 2)
        case .linear:
            shape = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: 0, y: -feather),
                "inputPoint1": CIVector(x: 0, y: feather),
                "inputColor0": CIColor.white,
                "inputColor1": CIColor.black
            ])?.outputImage
        case .mirror:
            let rh = size0 / 2
            shape = white.cropped(to: CGRect(x: -100_000, y: -rh / 2, width: 200_000, height: rh))
                .composited(over: black)
                .applyingGaussianBlur(sigma: Double(feather) / 2)
        }
        guard var img = shape else { return nil }
        img = img.transformed(by: CGAffineTransform(rotationAngle: CGFloat(-m.rotation * .pi / 180)))
            .transformed(by: CGAffineTransform(translationX: cx, y: cy))
            .cropped(to: CGRect(origin: .zero, size: size))
        if m.invert { img = img.applyingFilter("CIColorInvert") }
        return img
    }

    static func applyMask(_ img: CIImage, _ m: MaskSettings) -> CIImage {
        guard m.kind != .none, let mask = maskImage(m, size: img.extent.size) else { return img }
        let moved = mask.transformed(by: CGAffineTransform(translationX: img.extent.minX, y: img.extent.minY))
        return img.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(),
            kCIInputMaskImageKey: moved
        ]).cropped(to: img.extent)
    }

    // MARK: Klip animasyonları

    static func animate(_ base: Transform2D, _ a: ClipAnimation, local: Double, duration: Double) -> (Transform2D, Double) {
        guard !a.isEmpty else { return (base, 0) }
        var tr = base
        var blur = 0.0
        let inD = max(0.05, min(a.inDuration, duration / 2))
        let outD = max(0.05, min(a.outDuration, duration / 2))

        func apply(_ kind: ClipAnimKind, _ p: Double) {
            let e = Ease.outCubic(p)
            let inv = 1 - e
            switch kind {
            case .none: break
            case .fade: tr.opacity *= e
            case .zoomIn: tr.scale *= 0.5 + 0.5 * e; tr.opacity *= min(1, p * 2)
            case .zoomOut: tr.scale *= 1 + 0.6 * inv; tr.opacity *= min(1, p * 2)
            case .slideLeft: tr.x -= inv
            case .slideRight: tr.x += inv
            case .slideUp: tr.y += inv
            case .slideDown: tr.y -= inv
            case .spin:
                tr.rotation += inv * 360
                tr.scale *= 0.3 + 0.7 * e
            case .bounce:
                tr.scale *= max(0.05, Ease.outBack(p))
            case .blur:
                blur += inv * 30
                tr.opacity *= min(1, p * 1.5)
            }
        }
        if a.inKind != .none, local < inD { apply(a.inKind, clamp(local / inD, 0, 1)) }
        if a.outKind != .none, local > duration - outD { apply(a.outKind, clamp((duration - local) / outD, 0, 1)) }

        let f = clamp(local / max(duration, 0.01), 0, 1)
        switch a.loop {
        case .none: break
        case .pulse: tr.scale *= 1 + 0.045 * sin(local * 2 * .pi * 1.2)
        case .shake:
            tr.x += 0.01 * sin(local * 41)
            tr.y += 0.008 * cos(local * 33)
            tr.rotation += 1.5 * sin(local * 27)
        case .swing: tr.rotation += 4 * sin(local * 2 * .pi * 0.6)
        case .kenBurns:
            tr.scale *= 1 + 0.15 * f
            tr.x += 0.04 * (f - 0.5)
            tr.y += 0.02 * (0.5 - f)
        case .float: tr.y += 0.015 * sin(local * 2 * .pi * 0.5)
        case .slowZoom: tr.scale *= 1 + 0.1 * f
        }
        return (tr, blur)
    }

    // MARK: Efektler

    static func effect(_ img: CIImage, _ fx: VideoEffect, intensity k: Double, local t: Double, canvas: CGRect) -> CIImage {
        guard fx != .none, k > 0.01 else { return img }
        let scale = Double(canvas.height) / 1080
        let center = CIVector(x: canvas.midX, y: canvas.midY)
        var out = img

        func rgbSplit(_ src: CIImage, _ amount: CGFloat) -> CIImage {
            func ch(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
                src.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
            }
            let red = ch(1, 0, 0).transformed(by: CGAffineTransform(translationX: amount, y: 0))
            let blue = ch(0, 0, 1).transformed(by: CGAffineTransform(translationX: -amount, y: 0))
            return red.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: ch(0, 1, 0)])
                .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: blue])
        }
        func scaled(_ src: CIImage, _ s: CGFloat) -> CIImage {
            src.transformed(by: CGAffineTransform(translationX: -canvas.midX, y: -canvas.midY)
                .concatenating(CGAffineTransform(scaleX: s, y: s))
                .concatenating(CGAffineTransform(translationX: canvas.midX, y: canvas.midY)))
        }
        func noise(_ alpha: Double) -> CIImage {
            let seed = CGFloat(Int(t * 24) % 97) * 37
            return (CIFilter(name: "CIRandomGenerator")?.outputImage ?? CIImage(color: .gray))
                .transformed(by: CGAffineTransform(translationX: seed, y: seed * 0.7))
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
                .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(alpha))])
                .cropped(to: canvas)
        }

        switch fx {
        case .none:
            break
        case .glitch:
            let phase = (t * 2.3).truncatingRemainder(dividingBy: 1)
            if phase < 0.18 {
                let amt = CGFloat(18 * scale * k * (1 - phase / 0.18))
                out = rgbSplit(img, amt)
                let jitter = CGFloat(sin(t * 97)) * amt
                out = out.transformed(by: CGAffineTransform(translationX: jitter, y: 0))
            }
        case .shake:
            let a = CGFloat(0.02 * k) * canvas.width
            out = img.transformed(by: CGAffineTransform(translationX: CGFloat(sin(t * 43)) * a, y: CGFloat(cos(t * 31)) * a * 0.7))
        case .flash:
            let phase = (t * 2).truncatingRemainder(dividingBy: 1)
            let f = max(0, 1 - phase * 4) * k
            if f > 0.01 { out = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: f * 1.6]) }
        case .vhs:
            out = rgbSplit(img, CGFloat(4 * scale * k))
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 - 0.3 * k, kCIInputContrastKey: 1.1])
            let lines = CIFilter(name: "CIStripesGenerator", parameters: [
                "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: CGFloat(0.18 * k)),
                "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0),
                kCIInputWidthKey: 2 * scale, "inputSharpness": 1
            ])?.outputImage?.transformed(by: CGAffineTransform(rotationAngle: .pi / 2)).cropped(to: canvas)
            if let lines { out = lines.composited(over: out) }
            out = noise(0.06 * k).applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: out])
        case .rgbSplit:
            out = rgbSplit(img, CGFloat(10 * scale * k))
        case .zoomPulse:
            let beat = pow(max(0, 1 - (t * 2).truncatingRemainder(dividingBy: 1) * 3), 2)
            out = scaled(img, CGFloat(1 + 0.07 * k * beat))
        case .blur:
            out = ImageFX.blur(img, radius: 10 * scale * k)
        case .lightLeak:
            let x = canvas.width * CGFloat(0.5 + 0.45 * sin(t * 0.9))
            let y = canvas.height * CGFloat(0.5 + 0.35 * cos(t * 0.7))
            if let leak = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: CIVector(x: x, y: y),
                "inputRadius0": 0,
                "inputRadius1": canvas.width * 0.8,
                "inputColor0": CIColor(red: 1, green: 0.45, blue: 0.2, alpha: CGFloat(0.55 * k)),
                "inputColor1": CIColor(red: 1, green: 0.2, blue: 0.5, alpha: 0)
            ])?.outputImage?.cropped(to: canvas) {
                out = leak.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: img])
            }
        case .filmGrain:
            out = img.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.2 * k])
            out = noise(0.12 * k).applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: out])
        case .flicker:
            let f = 0.12 * k * sin(t * 37) * sin(t * 13)
            out = img.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: f])
        case .dreamy:
            out = img.applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: 14 * scale, kCIInputIntensityKey: 0.9 * k])
        case .mirror:
            let half = img.cropped(to: CGRect(x: canvas.minX, y: canvas.minY, width: canvas.width / 2, height: canvas.height))
            let flipped = half.transformed(by: CGAffineTransform(scaleX: -1, y: 1))
                .transformed(by: CGAffineTransform(translationX: canvas.width, y: 0))
            out = flipped.composited(over: half)
        case .bw:
            out = img.applyingFilter("CIPhotoEffectNoir")
        case .invert:
            out = img.applyingFilter("CIColorInvert")
        case .neon:
            let edges = img.applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 6 * k])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 2])
            out = edges.applyingFilter("CIScreenBlendMode", parameters: [
                kCIInputBackgroundImageKey: img.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.25 * k])])
        case .pixel:
            out = img.applyingFilter("CIPixellate", parameters: [kCIInputCenterKey: center, kCIInputScaleKey: max(1, 14 * scale * k)])
        }
        return out.cropped(to: canvas)
    }
}
