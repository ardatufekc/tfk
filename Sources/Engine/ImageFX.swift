import CoreImage
import UIKit

/// Renk ayarları, filtreler, yeşil ekran ve karışım modları
enum ImageFX {
    static func adjust(_ input: CIImage, _ a: Adjustments) -> CIImage {
        guard !a.isIdentity else { return input }
        let extent = input.extent
        var img = input

        if a.exposure != 0 {
            img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: a.exposure * 1.5])
        }
        if a.brightness != 0 || a.contrast != 0 || a.saturation != 0 {
            img = img.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: a.brightness * 0.25,
                kCIInputContrastKey: 1 + a.contrast * 0.5,
                kCIInputSaturationKey: max(0, 1 + a.saturation)
            ])
        }
        if a.warmth != 0 || a.tint != 0 {
            img = img.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0),
                "inputTargetNeutral": CIVector(x: 6500 + a.warmth * 2500, y: a.tint * 60)
            ])
        }
        if a.highlights != 0 || a.shadows != 0 {
            img = img.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": 1 + min(0, a.highlights),
                "inputShadowAmount": a.shadows
            ])
        }
        if a.sharpen > 0 {
            img = img.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: a.sharpen * 1.5])
        }
        if a.vignette > 0 {
            img = img.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: a.vignette * 1.6,
                                                                kCIInputRadiusKey: 1.6])
        }
        return img.cropped(to: extent)
    }

    static func filter(_ input: CIImage, _ preset: FilterPreset, intensity: Double, lut: String = "") -> CIImage {
        guard preset != .none, intensity > 0.001 else { return input }
        let extent = input.extent
        var out: CIImage

        switch preset {
        case .none:
            out = input
        case .custom:
            guard let p = LUTStore.cube(lut) else { return input }
            out = Looks.apply(input, cube: p.data, size: p.size)
        case .tealOrange, .blockbuster, .bleach, .moody, .cineNoir, .neonNight, .desert, .matrix, .arctic, .goldenHour,
             .pastelCine, .thriller, .kodak2383, .portra, .eterna, .ektar, .cinestill, .triX, .matte, .instaGlow, .pastel,
             .analog, .flashNight, .summer, .winter, .peach, .cleanSkin, .softBW, .y2k:
            guard let cube = Looks.cube(for: preset) else { return input }
            out = Looks.apply(input, cube: cube, size: Looks.cubeSize)
        case .vivid:
            out = input.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.8])
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.1, kCIInputSaturationKey: 1.15])
        case .warm:
            out = input.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 8500, y: 10)])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.1])
        case .cool:
            out = input.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 4800, y: -10)])
        case .cinematic:
            out = input.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.15, kCIInputSaturationKey: 0.85])
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 1.05, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: 1.0, z: 0.03, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0.05, z: 1.05, w: 0),
                    "inputBiasVector": CIVector(x: 0.01, y: 0, z: -0.02, w: 0)])
                .applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 0.6, kCIInputRadiusKey: 1.8])
        case .vintage:
            out = input.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.35])
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 0.9, kCIInputSaturationKey: 0.85])
                .applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 0.9, kCIInputRadiusKey: 1.5])
        case .drama:
            out = input.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.35, kCIInputSaturationKey: 0.7])
        case .fade: out = input.applyingFilter("CIPhotoEffectFade")
        case .mono: out = input.applyingFilter("CIPhotoEffectMono")
        case .noir: out = input.applyingFilter("CIPhotoEffectNoir")
        case .chrome: out = input.applyingFilter("CIPhotoEffectChrome")
        case .instant: out = input.applyingFilter("CIPhotoEffectInstant")
        case .process: out = input.applyingFilter("CIPhotoEffectProcess")
        case .tonal: out = input.applyingFilter("CIPhotoEffectTonal")
        case .transfer: out = input.applyingFilter("CIPhotoEffectTransfer")
        }

        out = out.cropped(to: extent)
        if intensity >= 0.999 { return out }
        return input.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: out, kCIInputTimeKey: intensity]).cropped(to: extent)
    }

    static func opacity(_ img: CIImage, _ value: Double) -> CIImage {
        if value >= 0.999 { return img }
        return img.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, value)))])
    }

    static func blend(_ top: CIImage, over bottom: CIImage, mode: BlendMode) -> CIImage {
        guard let name = mode.ciName else { return top.composited(over: bottom) }
        return top.applyingFilter(name, parameters: [kCIInputBackgroundImageKey: bottom])
    }

    static func blur(_ img: CIImage, radius: Double) -> CIImage {
        let e = img.extent
        return img.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: e)
    }

    // MARK: Yeşil ekran

    private static let cubeCache = NSCache<NSString, NSData>()
    private static let cubeSize = 48

    static func chroma(_ img: CIImage, _ key: ChromaKey) -> CIImage {
        guard key.enabled else { return img }
        let k = "\(Int(key.hue))-\(Int(key.tolerance * 100))-\(Int(key.softness * 100))" as NSString
        let data: NSData
        if let cached = cubeCache.object(forKey: k) {
            data = cached
        } else {
            data = makeCube(key) as NSData
            cubeCache.setObject(data, forKey: k)
        }
        return img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": cubeSize,
            "inputCubeData": data as Data,
            "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB) as Any
        ])
    }

    private static func makeCube(_ key: ChromaKey) -> Data {
        let n = cubeSize
        var cube = [Float](repeating: 0, count: n * n * n * 4)
        let tol = key.tolerance * 90
        let soft = max(1, key.softness * 90)
        var idx = 0
        for b in 0..<n {
            let bf = Double(b) / Double(n - 1)
            for g in 0..<n {
                let gf = Double(g) / Double(n - 1)
                for r in 0..<n {
                    let rf = Double(r) / Double(n - 1)
                    let (h, s, v) = hsv(rf, gf, bf)
                    var alpha = 1.0
                    if s > 0.2 && v > 0.15 {
                        var d = abs(h - key.hue)
                        if d > 180 { d = 360 - d }
                        if d < tol {
                            alpha = 0
                        } else if d < tol + soft {
                            alpha = (d - tol) / soft
                        }
                    }
                    // Yeşil taşmayı azalt
                    var gOut = gf
                    if alpha < 1, key.hue > 80 && key.hue < 160 { gOut = min(gf, max(rf, bf)) }
                    cube[idx] = Float(rf * alpha)
                    cube[idx + 1] = Float(gOut * alpha)
                    cube[idx + 2] = Float(bf * alpha)
                    cube[idx + 3] = Float(alpha)
                    idx += 4
                }
            }
        }
        return cube.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private static func hsv(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let mx = max(r, g, b), mn = min(r, g, b)
        let d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == r { h = 60 * ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = 60 * ((b - r) / d + 2) }
            else { h = 60 * ((r - g) / d + 4) }
        }
        if h < 0 { h += 360 }
        return (h, mx == 0 ? 0 : d / mx, mx)
    }
}

/// Fotoğraf klipleri/katmanları için önbellek
enum ImageCache {
    private static let cache: NSCache<NSString, CIImage> = {
        let c = NSCache<NSString, CIImage>()
        c.countLimit = 40
        return c
    }()

    static func ciImage(_ fileName: String) -> CIImage? {
        if let c = cache.object(forKey: fileName as NSString) { return c }
        guard let img = CIImage(contentsOf: MediaStore.url(for: fileName), options: [.applyOrientationProperty: true]) else { return nil }
        let e = img.extent
        let normalized = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        cache.setObject(normalized, forKey: fileName as NSString)
        return normalized
    }
}
