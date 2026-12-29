import Foundation
import AVFoundation
import Vision
import CoreImage
import UIKit

enum ToolError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let m): return m }
    }
}

// MARK: - Video araçları

enum VideoTools {
    /// Klibin seçili aralığını ters çevirip yeni bir video dosyası yazar (sessiz)
    static func reverse(fileName: String, from start: Double, to end: Double,
                        progress: @escaping (Double) -> Void) async throws -> (String, Double) {
        let asset = AVURLAsset(url: MediaStore.url(for: fileName))
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ToolError.message("Videoda görüntü bulunamadı.")
        }
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let nominal = try await track.load(.nominalFrameRate)
        let fps = Double(max(1, nominal))
        let outName = MediaStore.newFileName(ext: "mov")
        let outURL = MediaStore.url(for: outName)

        let writer = try AVAssetWriter(outputURL: outURL, fileType: .mov)
        let w = Int(natural.width), h = Int(natural.height)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(4_000_000, Int(Double(w * h) * fps * 0.12))]
        ])
        input.transform = transform
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ToolError.message("Yazıcı başlatılamadı.") }
        writer.startSession(atSourceTime: .zero)

        let total = end - start
        let chunk = 0.5
        var chunkEnd = end
        var written = 0
        while chunkEnd > start + 0.001 {
            try Task.checkCancellation()
            let chunkStart = max(start, chunkEnd - chunk)
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = CMTimeRange(start: CompositionBuilder.time(chunkStart), end: CompositionBuilder.time(chunkEnd))
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ])
            output.alwaysCopiesSampleData = true
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? ToolError.message("Video okunamadı.") }
            var frames: [(CVPixelBuffer, Double)] = []
            while let sample = output.copyNextSampleBuffer() {
                guard let buf = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                if pts >= chunkStart - 0.0001 && pts < chunkEnd { frames.append((buf, pts)) }
            }
            for (buf, pts) in frames.reversed() {
                while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 3_000_000) }
                adaptor.append(buf, withPresentationTime: CMTime(seconds: max(0, end - pts), preferredTimescale: 600))
                written += 1
            }
            chunkEnd = chunkStart
            progress(min(0.99, (end - chunkEnd) / total))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed, written > 0 else {
            try? FileManager.default.removeItem(at: outURL)
            throw writer.error ?? ToolError.message("Ters video yazılamadı.")
        }
        progress(1)
        return (outName, total)
    }

    /// Titreşimi ölçer: 15 fps'te her kare için düzeltme (x, y) değerleri (kaynak boyutuna oranla)
    static func analyzeStabilization(fileName: String, from start: Double, to end: Double,
                                     progress: @escaping (Double) -> Void) async throws -> [Double] {
        let asset = AVURLAsset(url: MediaStore.url(for: fileName))
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 360, height: 360)
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60)
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)

        let step = 1.0 / 15
        var t = start
        var prev: CIImage?
        var pathX: [Double] = [], pathY: [Double] = []
        var px = 0.0, py = 0.0
        var size = CGSize(width: 1, height: 1)
        while t <= end {
            try Task.checkCancellation()
            if let cg = try? await gen.image(at: CompositionBuilder.time(t)).image {
                let cur = CIImage(cgImage: cg)
                size = cur.extent.size
                if let prev {
                    let req = VNTranslationalImageRegistrationRequest(targetedCIImage: prev, options: [:])
                    let handler = VNImageRequestHandler(ciImage: cur, options: [:])
                    if (try? handler.perform([req])) != nil, let obs = req.results?.first as? VNImageTranslationAlignmentObservation {
                        px += Double(obs.alignmentTransform.tx)
                        py += Double(obs.alignmentTransform.ty)
                    }
                }
                prev = cur
            }
            pathX.append(px)
            pathY.append(py)
            t += step
            progress(min(0.99, (t - start) / max(0.01, end - start)))
        }
        // Yumuşatılmış yol ile gerçek yol arasındaki fark = düzeltme
        let win = 15
        var result: [Double] = []
        for i in pathX.indices {
            let lo = max(0, i - win), hi = min(pathX.count - 1, i + win)
            var sx = 0.0, sy = 0.0
            for j in lo...hi { sx += pathX[j]; sy += pathY[j] }
            let n = Double(hi - lo + 1)
            let cx = clamp((sx / n - pathX[i]) / Double(size.width), -0.045, 0.045)
            let cy = clamp((sy / n - pathY[i]) / Double(size.height), -0.045, 0.045)
            result.append(cx)
            result.append(cy)
        }
        progress(1)
        return result
    }

    /// Yatay videoyu dikey kadraja uyarlarken konuyu ortada tutacak x konumlarını bulur (yerel zaman, x)
    static func autoReframe(clip c: Clip, canvasRatio: Double,
                            progress: @escaping (Double) -> Void) async throws -> [(Double, Double)] {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: MediaStore.url(for: c.fileName)))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 320, height: 320)
        let iw = c.pixelWidth * c.crop.w, ih = c.pixelHeight * c.crop.h
        guard ih > 0 else { return [] }
        // Doldur modunda görünen genişliğin tuvale oranı
        let srcRatio = iw / ih
        let visibleRatio = srcRatio / canvasRatio
        guard visibleRatio > 1.01 else { return [] }
        let maxShift = (visibleRatio - 1) / 2

        var points: [(Double, Double)] = []
        var local = 0.0
        let step = 0.5
        while local <= c.duration {
            try Task.checkCancellation()
            let src = c.sourceTime(atLocal: local)
            var center = 0.5
            if let cg = try? await gen.image(at: CompositionBuilder.time(src)).image {
                let req = VNGenerateAttentionBasedSaliencyImageRequest()
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                if (try? handler.perform([req])) != nil,
                   let obs = req.results?.first as? VNSaliencyImageObservation,
                   let objs = obs.salientObjects, !objs.isEmpty {
                    let best = objs.max { $0.confidence * Float($0.boundingBox.width * $0.boundingBox.height) < $1.confidence * Float($1.boundingBox.width * $1.boundingBox.height) }!
                    center = Double(best.boundingBox.midX)
                }
            }
            // Konunun merkezi tuvalin ortasına gelsin
            let x = clamp(-(center - 0.5) * visibleRatio, -maxShift, maxShift)
            points.append((local, x))
            local += step
            progress(min(0.99, local / max(0.01, c.duration)))
        }
        // Yumuşat
        var smooth: [(Double, Double)] = []
        for i in points.indices {
            let lo = max(0, i - 2), hi = min(points.count - 1, i + 2)
            let avg = points[lo...hi].map(\.1).reduce(0, +) / Double(hi - lo + 1)
            smooth.append((points[i].0, avg))
        }
        progress(1)
        return smooth
    }
}

// MARK: - Ses araçları

enum VoicePreset: String, CaseIterable, Identifiable {
    case normal, denoise, deep, high, chipmunk, robot, alien, echo, hall, cathedral, telephone, radio
    var id: String { rawValue }
    var title: String {
        switch self {
        case .normal: return "Orijinal"
        case .denoise: return "Gürültü azalt"
        case .deep: return "Kalın"
        case .high: return "İnce"
        case .chipmunk: return "Çocuk"
        case .robot: return "Robot"
        case .alien: return "Uzaylı"
        case .echo: return "Yankı"
        case .hall: return "Salon"
        case .cathedral: return "Katedral"
        case .telephone: return "Telefon"
        case .radio: return "Radyo"
        }
    }
    var icon: String {
        switch self {
        case .normal: return "waveform"
        case .denoise: return "waveform.badge.minus"
        case .deep: return "arrow.down.circle"
        case .high: return "arrow.up.circle"
        case .chipmunk: return "hare"
        case .robot: return "cpu"
        case .alien: return "sparkles"
        case .echo: return "dot.radiowaves.right"
        case .hall: return "building.columns"
        case .cathedral: return "building.2"
        case .telephone: return "phone"
        case .radio: return "radio"
        }
    }
}

enum AudioFX {
    /// Ses dosyasına efekt uygular ve yeni bir m4a dosyası yazar
    static func process(fileName: String, preset: VoicePreset) async throws -> String {
        // Videonun sesiyse önce sadece sesi çıkar
        var inputURL = MediaStore.url(for: fileName)
        var tempURL: URL?
        if (try? AVAudioFile(forReading: inputURL)) == nil {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
            try await AudioTools.exportAudio(AVURLAsset(url: inputURL), to: tmp)
            inputURL = tmp
            tempURL = tmp
        }
        defer { if let t = tempURL { try? FileManager.default.removeItem(at: t) } }

        let file = try AVAudioFile(forReading: inputURL)
        let format = file.processingFormat
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)

        var chain: [AVAudioNode] = []
        switch preset {
        case .normal:
            break
        case .denoise:
            let eq = AVAudioUnitEQ(numberOfBands: 3)
            eq.bands[0].filterType = .highPass; eq.bands[0].frequency = 90; eq.bands[0].bypass = false
            eq.bands[1].filterType = .lowPass; eq.bands[1].frequency = 11000; eq.bands[1].bypass = false
            eq.bands[2].filterType = .parametric; eq.bands[2].frequency = 3000; eq.bands[2].gain = 2; eq.bands[2].bandwidth = 1.5; eq.bands[2].bypass = false
            let gate = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
                componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_DynamicsProcessor,
                componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
            chain = [eq, gate]
            engine.attach(eq)
            engine.attach(gate)
            let tree = gate.auAudioUnit.parameterTree
            tree?.parameter(withAddress: AUParameterAddress(kDynamicsProcessorParam_ExpansionRatio))?.value = 4
            tree?.parameter(withAddress: AUParameterAddress(kDynamicsProcessorParam_ExpansionThreshold))?.value = -42
            tree?.parameter(withAddress: AUParameterAddress(kDynamicsProcessorParam_Threshold))?.value = -18
            tree?.parameter(withAddress: AUParameterAddress(kDynamicsProcessorParam_OverallGain))?.value = 3
        case .deep, .high, .chipmunk:
            let p = AVAudioUnitTimePitch()
            p.pitch = preset == .deep ? -500 : preset == .high ? 400 : 900
            chain = [p]
            engine.attach(p)
        case .robot, .alien, .radio:
            let d = AVAudioUnitDistortion()
            d.loadFactoryPreset(preset == .robot ? .speechCosmicInterference : preset == .alien ? .speechAlienChatter : .speechRadioTower)
            d.wetDryMix = preset == .radio ? 60 : 70
            chain = [d]
            engine.attach(d)
        case .echo:
            let d = AVAudioUnitDelay()
            d.delayTime = 0.28
            d.feedback = 35
            d.wetDryMix = 30
            chain = [d]
            engine.attach(d)
        case .hall, .cathedral:
            let r = AVAudioUnitReverb()
            r.loadFactoryPreset(preset == .hall ? .largeHall : .cathedral)
            r.wetDryMix = preset == .hall ? 35 : 50
            chain = [r]
            engine.attach(r)
        case .telephone:
            let eq = AVAudioUnitEQ(numberOfBands: 2)
            eq.bands[0].filterType = .highPass; eq.bands[0].frequency = 400; eq.bands[0].bypass = false
            eq.bands[1].filterType = .lowPass; eq.bands[1].frequency = 3200; eq.bands[1].bypass = false
            let d = AVAudioUnitDistortion()
            d.loadFactoryPreset(.speechWaves)
            d.wetDryMix = 15
            chain = [eq, d]
            engine.attach(eq)
            engine.attach(d)
        }

        var last: AVAudioNode = player
        for n in chain {
            engine.connect(last, to: n, format: format)
            last = n
        }
        engine.connect(last, to: engine.mainMixerNode, format: format)

        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try engine.start()
        player.scheduleFile(file, at: nil, completionCallbackType: .dataRendered) { _ in }
        player.play()

        let outName = MediaStore.newFileName(ext: "m4a")
        let out = try AVAudioFile(forWriting: MediaStore.url(for: outName), settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVEncoderBitRateKey: 192_000
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                            frameCapacity: engine.manualRenderingMaximumFrameCount) else {
            throw ToolError.message("Ses tamponu oluşturulamadı.")
        }
        let tail = AVAudioFramePosition(format.sampleRate * (preset == .cathedral || preset == .echo ? 2.5 : 0.3))
        let totalFrames = file.length + tail
        while engine.manualRenderingSampleTime < totalFrames {
            try Task.checkCancellation()
            let remaining = totalFrames - engine.manualRenderingSampleTime
            let frames = AVAudioFrameCount(min(Int64(buffer.frameCapacity), remaining))
            let status = try engine.renderOffline(frames, to: buffer)
            if status == .success { try out.write(from: buffer) } else if status == .error { break }
        }
        player.stop()
        engine.stop()
        return outName
    }

    /// Müzikteki vuruşları bulur (kaynak saniyesi)
    static func detectBeats(fileName: String) async throws -> [Double] {
        let asset = AVURLAsset(url: MediaStore.url(for: fileName))
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw ToolError.message("Bu dosyada ses yok.")
        }
        let rate = 22050.0
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false
        ])
        reader.add(output)
        reader.startReading()

        let hop = 512
        var energies: [Double] = []
        var acc = 0.0, count = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<Int8>?
            CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr)
            guard let p = ptr else { continue }
            let n = length / 4
            p.withMemoryRebound(to: Float.self, capacity: n) { f in
                for i in 0..<n {
                    let v = Double(f[i])
                    acc += v * v
                    count += 1
                    if count == hop {
                        energies.append(acc / Double(hop))
                        acc = 0
                        count = 0
                    }
                }
            }
        }
        guard energies.count > 8 else { return [] }
        // Enerji artışı (onset) ve uyarlanabilir eşik
        var flux = [Double](repeating: 0, count: energies.count)
        for i in 1..<energies.count { flux[i] = max(0, log(energies[i] + 1e-9) - log(energies[i - 1] + 1e-9)) }
        let frameDur = Double(hop) / rate
        let win = Int(0.5 / frameDur)
        var beats: [Double] = []
        var lastBeat = -1.0
        for i in 1..<(flux.count - 1) {
            let lo = max(0, i - win), hi = min(flux.count - 1, i + win)
            let mean = flux[lo...hi].reduce(0, +) / Double(hi - lo + 1)
            let t = Double(i) * frameDur
            if flux[i] > mean * 1.6 + 0.15, flux[i] >= flux[i - 1], flux[i] >= flux[i + 1], t - lastBeat > 0.28 {
                beats.append(t)
                lastBeat = t
            }
        }
        return beats
    }

    /// Konuşmanın olduğu aralıkları bulur (zaman çizelgesi saniyesi)
    static func speechRegions(project: EditorProject) async throws -> [(Double, Double)] {
        let comp = try await CompositionBuilder.speechAudio(project)
        let tracks = try await comp.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { return [] }
        let reader = try AVAssetReader(asset: comp)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false
        ])
        reader.add(output)
        reader.startReading()
        let win = 1600 // 0.1 sn
        var rms: [Double] = []
        var acc = 0.0, count = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<Int8>?
            CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr)
            guard let p = ptr else { continue }
            let n = length / 4
            p.withMemoryRebound(to: Float.self, capacity: n) { f in
                for i in 0..<n {
                    acc += Double(f[i] * f[i])
                    count += 1
                    if count == win {
                        rms.append(sqrt(acc / Double(win)))
                        acc = 0
                        count = 0
                    }
                }
            }
        }
        guard !rms.isEmpty else { return [] }
        let sorted = rms.sorted()
        let noise = sorted[Int(Double(sorted.count) * 0.2)]
        let peak = sorted[Int(Double(sorted.count) * 0.95)]
        let threshold = max(0.01, noise + (peak - noise) * 0.25)
        var regions: [(Double, Double)] = []
        var startIdx: Int?
        var silent = 0
        for (i, v) in rms.enumerated() {
            if v > threshold {
                if startIdx == nil { startIdx = i }
                silent = 0
            } else if let s = startIdx {
                silent += 1
                if silent > 4 {
                    regions.append((Double(s) * 0.1, Double(i - silent + 1) * 0.1))
                    startIdx = nil
                    silent = 0
                }
            }
        }
        if let s = startIdx { regions.append((Double(s) * 0.1, Double(rms.count) * 0.1)) }
        return regions.filter { $0.1 - $0.0 > 0.25 }
    }
}

// MARK: - Metinden sese

@MainActor
final class SpeechMaker: NSObject {
    private let synth = AVSpeechSynthesizer()

    static func voices(language: String = "tr") -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(language) }
            .sorted { $0.quality.rawValue > $1.quality.rawValue }
    }

    /// Metni seslendirip m4a dosyası olarak kaydeder
    func render(text: String, voice: AVSpeechSynthesisVoice?, rate: Float, pitch: Float) async throws -> (String, Double) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice ?? AVSpeechSynthesisVoice(language: "tr-TR")
        utterance.rate = rate
        utterance.pitchMultiplier = pitch
        let name = MediaStore.newFileName(ext: "caf")
        let url = MediaStore.url(for: name)
        var file: AVAudioFile?
        var frames: AVAudioFramePosition = 0
        var sampleRate = 22050.0

        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            var finished = false
            synth.write(utterance) { buffer in
                guard !finished else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    finished = true
                    c.resume()
                    return
                }
                do {
                    if file == nil {
                        sampleRate = pcm.format.sampleRate
                        file = try AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                               commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                    }
                    try file?.write(from: pcm)
                    frames += AVAudioFramePosition(pcm.frameLength)
                } catch {
                    finished = true
                    c.resume(throwing: error)
                }
            }
        }
        file = nil
        guard frames > 0 else { throw ToolError.message("Seslendirme oluşturulamadı. Ayarlar > Erişilebilirlik > Seslendirilen İçerik'ten Türkçe ses indirmen gerekebilir.") }
        return (name, Double(frames) / sampleRate)
    }
}
