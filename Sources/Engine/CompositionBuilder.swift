import AVFoundation
import UIKit

struct AudioMap {
    var clipTracks: [UUID: AVMutableCompositionTrack] = [:]
    var layerTracks: [UUID: AVMutableCompositionTrack] = [:]
    var audioTracks: [UUID: AVMutableCompositionTrack] = [:]
}

struct BuildResult {
    let composition: AVMutableComposition
    let videoComposition: AVMutableVideoComposition
    let audioMix: AVMutableAudioMix
    let box: RenderBox
    let audioMap: AudioMap
}

enum BuildError: LocalizedError {
    case empty, noTrack, blank
    var errorDescription: String? {
        switch self {
        case .empty: return "Projede klip yok."
        case .noTrack: return "Video izi oluşturulamadı."
        case .blank: return "Boş video hazırlanamadı."
        }
    }
}

enum CompositionBuilder {
    static let timescale: CMTimeScale = 600

    static func time(_ s: Double) -> CMTime { CMTime(seconds: max(0, s), preferredTimescale: timescale) }

    static func build(_ project: EditorProject, renderSize: CGSize, fps: Int = 30) async throws -> BuildResult {
        guard !project.clips.isEmpty else { throw BuildError.empty }
        let comp = AVMutableComposition()
        let total = project.duration
        var map = AudioMap()

        // Omurga: süreyi garanti eden siyah video
        let blank = AVURLAsset(url: try await BlankVideo.ensure())
        guard let bt = try await blank.loadTracks(withMediaType: .video).first,
              let spine = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw BuildError.blank
        }
        let bd = try await blank.load(.duration)
        try spine.insertTimeRange(CMTimeRange(start: .zero, duration: bd), of: bt, at: .zero)
        spine.scaleTimeRange(CMTimeRange(start: .zero, duration: bd), toDuration: time(total))

        // Ana iz: geçişler için iki şerit (A/B)
        var vLanes: [AVMutableCompositionTrack?] = [nil, nil]
        var aLanes: [AVMutableCompositionTrack?] = [nil, nil]
        func vLane(_ i: Int) throws -> AVMutableCompositionTrack {
            if let t = vLanes[i] { return t }
            guard let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw BuildError.noTrack }
            vLanes[i] = t
            return t
        }
        func aLane(_ i: Int) throws -> AVMutableCompositionTrack {
            if let t = aLanes[i] { return t }
            guard let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw BuildError.noTrack }
            aLanes[i] = t
            return t
        }

        var segments: [MainSegment] = []
        let starts = project.clipStarts
        for (i, clip) in project.clips.enumerated() {
            let lane = i % 2
            let at = time(starts[i])
            var trackID: CMPersistentTrackID? = nil
            var orient = CGImagePropertyOrientation.up

            if clip.kind == .video {
                let asset = AVURLAsset(url: MediaStore.url(for: clip.fileName))
                if let srcV = try await asset.loadTracks(withMediaType: .video).first {
                    let vt = try vLane(lane)
                    let range = CMTimeRange(start: time(clip.start), end: time(clip.end))
                    try vt.insertTimeRange(range, of: srcV, at: at)
                    applySpeed(vt, at: starts[i], srcLen: range.duration.seconds, clip: clip)
                    trackID = vt.trackID
                    orient = Orientation.from(try await srcV.load(.preferredTransform))

                    if let srcA = try await asset.loadTracks(withMediaType: .audio).first {
                        let aRange = range.intersection(try await srcA.load(.timeRange))
                        if aRange.duration.seconds > 0.02 {
                            let at2 = try aLane(lane)
                            let offset = (aRange.start.seconds - range.start.seconds) / clip.speed
                            let insertAt = time(starts[i] + offset)
                            try? at2.insertTimeRange(aRange, of: srcA, at: insertAt)
                            applySpeed(at2, at: starts[i] + offset, srcLen: aRange.duration.seconds, clip: clip)
                            map.clipTracks[clip.id] = at2
                        }
                    }
                }
            }

            segments.append(MainSegment(
                clip: clip,
                trackID: trackID,
                start: starts[i],
                orientation: orient,
                transitionIn: i > 0 ? project.clips[i - 1].transition : nil,
                transitionInDuration: project.transitionDuration(after: i - 1),
                transitionOutDuration: project.transitionDuration(after: i)))
        }

        // Katmanlar
        var overlaySegs: [OverlaySegment] = []
        var overlayIDs: [CMPersistentTrackID] = []
        for layer in project.layers {
            var trackID: CMPersistentTrackID? = nil
            var orient = CGImagePropertyOrientation.up
            if layer.kind == .video, layer.start < total {
                let asset = AVURLAsset(url: MediaStore.url(for: layer.fileName))
                let len = min(layer.duration, total - layer.start)
                if len > 0.05, let srcV = try await asset.loadTracks(withMediaType: .video).first,
                   let vt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    let range = CMTimeRange(start: time(layer.inPoint), duration: time(len))
                    try vt.insertTimeRange(range, of: srcV, at: time(layer.start))
                    trackID = vt.trackID
                    overlayIDs.append(vt.trackID)
                    orient = Orientation.from(try await srcV.load(.preferredTransform))

                    if let srcA = try await asset.loadTracks(withMediaType: .audio).first {
                        let aRange = range.intersection(try await srcA.load(.timeRange))
                        if aRange.duration.seconds > 0.02,
                           let at = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                            let offset = aRange.start.seconds - range.start.seconds
                            try? at.insertTimeRange(aRange, of: srcA, at: time(layer.start + offset))
                            map.layerTracks[layer.id] = at
                        }
                    }
                }
            }
            overlaySegs.append(OverlaySegment(layer: layer, trackID: trackID, orientation: orient))
        }

        // Sesler (müzik, ayrılmış ses, seslendirme)
        for item in project.audios where item.start < total {
            let asset = AVURLAsset(url: MediaStore.url(for: item.fileName))
            let len = min(item.duration, total - item.start)
            guard len > 0.05, let srcA = try await asset.loadTracks(withMediaType: .audio).first,
                  let at = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            let srcLen = min(len * item.speed, max(0.05, item.sourceDuration - item.inPoint))
            let range = CMTimeRange(start: time(item.inPoint), duration: time(srcLen))
            try? at.insertTimeRange(range, of: srcA, at: time(item.start))
            if abs(item.speed - 1) > 0.001 {
                at.scaleTimeRange(CMTimeRange(start: time(item.start), duration: range.duration), toDuration: time(srcLen / item.speed))
            }
            map.audioTracks[item.id] = at
        }

        let box = RenderBox(RenderModel(project: project, main: segments, overlays: overlaySegs))
        let ids = vLanes.compactMap { $0?.trackID } + overlayIDs
        let instruction = ArdInstruction(timeRange: CMTimeRange(start: .zero, duration: comp.duration), trackIDs: ids, box: box)

        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = ArdCompositor.self
        vc.renderSize = renderSize
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))
        vc.instructions = [instruction]

        let mix = audioMix(project, map: map)
        return BuildResult(composition: comp, videoComposition: vc, audioMix: mix, box: box, audioMap: map)
    }

    /// Sabit hız ya da hız eğrisi uygular
    static func applySpeed(_ track: AVMutableCompositionTrack, at: Double, srcLen: Double, clip: Clip) {
        if clip.speedCurve == .none {
            if abs(clip.speed - 1) > 0.001 {
                track.scaleTimeRange(CMTimeRange(start: time(at), duration: time(srcLen)), toDuration: time(srcLen / clip.speed))
            }
            return
        }
        let seg = srcLen / Double(SpeedCurve.segments)
        var cursor = at
        for k in 0..<SpeedCurve.segments {
            let target = seg / (clip.speed * clip.speedCurve.factor(k))
            track.scaleTimeRange(CMTimeRange(start: time(cursor), duration: time(seg)), toDuration: time(target))
            cursor += target
        }
    }

    // MARK: Ses miksajı (ses seviyesi, fade, keyframe)

    private struct AudioSeg {
        var start: Double
        var duration: Double
        var base: Double
        var muted: Bool
        var keys: [Keyframe<Double>]
        var fadeIn: Double
        var fadeOut: Double
    }

    static func audioMix(_ project: EditorProject, map: AudioMap) -> AVMutableAudioMix {
        var groups: [CMPersistentTrackID: (AVMutableCompositionTrack, [AudioSeg])] = [:]
        func add(_ track: AVMutableCompositionTrack, _ seg: AudioSeg) {
            var g = groups[track.trackID] ?? (track, [])
            g.1.append(seg)
            groups[track.trackID] = g
        }
        let total = project.duration
        let starts = project.clipStarts
        for (i, c) in project.clips.enumerated() {
            guard let tr = map.clipTracks[c.id] else { continue }
            add(tr, AudioSeg(start: starts[i], duration: c.duration, base: c.volume, muted: c.muted,
                             keys: c.volumeKeys, fadeIn: c.fadeIn, fadeOut: c.fadeOut))
        }
        for l in project.layers {
            guard let tr = map.layerTracks[l.id] else { continue }
            add(tr, AudioSeg(start: l.start, duration: min(l.duration, total - l.start), base: l.volume, muted: l.muted,
                             keys: l.volumeKeys, fadeIn: l.fadeIn, fadeOut: l.fadeOut))
        }
        for a in project.audios {
            guard let tr = map.audioTracks[a.id] else { continue }
            add(tr, AudioSeg(start: a.start, duration: min(a.duration, total - a.start), base: a.volume, muted: a.muted,
                             keys: a.volumeKeys, fadeIn: a.fadeIn, fadeOut: a.fadeOut))
        }

        var params: [AVMutableAudioMixInputParameters] = []
        for (_, g) in groups {
            let p = AVMutableAudioMixInputParameters(track: g.0)
            let segs = g.1.sorted { $0.start < $1.start }
            for (k, s) in segs.enumerated() {
                applyEnvelope(p, s, first: k == 0)
            }
            params.append(p)
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = params
        return mix
    }

    private static func applyEnvelope(_ p: AVMutableAudioMixInputParameters, _ s: AudioSeg, first: Bool) {
        let end = s.start + s.duration
        func vol(_ t: Double) -> Float {
            if s.muted { return 0 }
            let local = t - s.start
            var v = KeyframeMath.scalar(s.keys, base: s.base, at: local)
            if s.fadeIn > 0 { v *= clamp(local / s.fadeIn, 0, 1) }
            if s.fadeOut > 0 { v *= clamp((end - t) / s.fadeOut, 0, 1) }
            return Float(clamp(v, 0, 1))
        }
        var pts: [Double] = [s.start, end]
        for k in s.keys { pts.append(s.start + k.time) }
        if s.fadeIn > 0 { for k in 1...6 { pts.append(s.start + min(s.duration, s.fadeIn) * Double(k) / 6) } }
        if s.fadeOut > 0 { for k in 1...6 { pts.append(end - min(s.duration, s.fadeOut) * Double(k) / 6) } }
        if !s.keys.isEmpty {
            var t = s.start
            while t < end { pts.append(t); t += 0.25 }
        }
        let sorted = pts.filter { $0 >= s.start && $0 <= end }.sorted()
        var uniq: [Double] = []
        for v in sorted where uniq.last.map({ v - $0 > 0.02 }) ?? true { uniq.append(v) }

        if first { p.setVolume(vol(s.start), at: .zero) }
        guard uniq.count >= 2 else { return }
        for i in 0..<(uniq.count - 1) {
            let a = uniq[i], b = uniq[i + 1]
            p.setVolumeRamp(fromStartVolume: vol(a), toEndVolume: vol(b),
                            timeRange: CMTimeRange(start: time(a), end: time(b)))
        }
    }

    // MARK: Altyazı için sadece konuşma sesi

    static func speechAudio(_ project: EditorProject) async throws -> AVMutableComposition {
        let comp = AVMutableComposition()
        var lanes: [AVMutableCompositionTrack] = []
        let starts = project.clipStarts
        for (i, clip) in project.clips.enumerated() where clip.kind == .video {
            let asset = AVURLAsset(url: MediaStore.url(for: clip.fileName))
            guard let srcA = try await asset.loadTracks(withMediaType: .audio).first else { continue }
            if lanes.count < 2, let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                lanes.append(t)
            }
            guard !lanes.isEmpty else { continue }
            let lane = lanes[i % lanes.count]
            let range = CMTimeRange(start: time(clip.start), end: time(clip.end)).intersection(try await srcA.load(.timeRange))
            guard range.duration.seconds > 0.05 else { continue }
            let at = time(starts[i])
            try? lane.insertTimeRange(range, of: srcA, at: at)
            if abs(clip.speed - 1) > 0.001 {
                lane.scaleTimeRange(CMTimeRange(start: at, duration: range.duration), toDuration: time(range.duration.seconds / clip.speed))
            }
        }
        // Ayrılmış sesler ve seslendirmeler de dahil
        for item in project.audios where item.kind != .music {
            let asset = AVURLAsset(url: MediaStore.url(for: item.fileName))
            guard let srcA = try await asset.loadTracks(withMediaType: .audio).first,
                  let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            let range = CMTimeRange(start: time(item.inPoint), end: time(item.outPoint))
            try? t.insertTimeRange(range, of: srcA, at: time(item.start))
            if abs(item.speed - 1) > 0.001 {
                t.scaleTimeRange(CMTimeRange(start: time(item.start), duration: range.duration), toDuration: time(item.duration))
            }
        }
        return comp
    }
}

/// Kompozisyonun süresini tutan küçük siyah video (bir kez üretilir)
enum BlankVideo {
    static var url: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("tfk_blank_v1.mov")
    }

    static func ensure() async throws -> URL {
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        let writer = try AVAssetWriter(outputURL: tmp, fileType: .mov)
        let w = 64, h = 64
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w,
            kCVPixelBufferHeightKey as String: h
        ])
        writer.add(input)
        guard writer.startWriting() else { throw BuildError.blank }
        writer.startSession(atSourceTime: .zero)

        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buf = buffer else { throw BuildError.blank }
        CVPixelBufferLockBaseAddress(buf, [])
        if let base = CVPixelBufferGetBaseAddress(buf) {
            memset(base, 0, CVPixelBufferGetDataSize(buf))
        }
        CVPixelBufferUnlockBaseAddress(buf, [])

        for i in 0..<60 {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            adaptor.append(buf, withPresentationTime: CMTime(value: Int64(i), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw BuildError.blank }
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: tmp, to: url)
        return url
    }
}
