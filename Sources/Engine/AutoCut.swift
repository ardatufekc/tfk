import AVFoundation
import Foundation

// MARK: - Ses zarfı (10 ms'lik kareler)

struct AudioEnvelope {
    static let hop = 0.01
    var db: [Double] = []      // her karenin seviyesi (dBFS)
    var zcr: [Double] = []     // sıfır geçiş oranı (nefes/sürtünme sesleri yüksek)

    var duration: Double { Double(db.count) * Self.hop }

    static func read(_ asset: AVAsset) async throws -> AudioEnvelope {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { return AudioEnvelope() }
        let reader = try AVAssetReader(asset: asset)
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
        let win = 160
        var env = AudioEnvelope()
        var acc = 0.0, count = 0, crossings = 0
        var prev: Float = 0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<Int8>?
            CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr)
            guard let p = ptr else { continue }
            let n = length / 4
            p.withMemoryRebound(to: Float.self, capacity: n) { f in
                for i in 0..<n {
                    let v = f[i]
                    acc += Double(v * v)
                    if (v >= 0) != (prev >= 0) { crossings += 1 }
                    prev = v
                    count += 1
                    if count == win {
                        let rms = sqrt(acc / Double(win))
                        env.db.append(20 * log10(max(rms, 1e-6)))
                        env.zcr.append(Double(crossings) / Double(win))
                        acc = 0; count = 0; crossings = 0
                    }
                }
            }
        }
        return env
    }

    func percentile(_ p: Double) -> Double {
        guard !db.isEmpty else { return -60 }
        let s = db.sorted()
        return s[min(s.count - 1, max(0, Int(Double(s.count) * p)))]
    }
}

// MARK: - Kesim işaretleri

enum CutKind: String, CaseIterable, Identifiable {
    case silence, breath, filler, fillerWord
    var id: String { rawValue }
    var title: String {
        switch self {
        case .silence: return "Sessizlik"
        case .breath: return "Nefes"
        case .filler: return "Iı / ee"
        case .fillerWord: return "Yani / işte / hani"
        }
    }
    var icon: String {
        switch self {
        case .silence: return "speaker.slash"
        case .breath: return "wind"
        case .filler: return "waveform.badge.exclamationmark"
        case .fillerWord: return "text.badge.minus"
        }
    }
}

struct CutMark: Identifiable, Equatable {
    var id = UUID()
    var kind: CutKind
    var start: Double
    var end: Double
    var enabled = true
    var label = ""
    var duration: Double { end - start }
}

struct AutoCutSettings: Equatable {
    var minSilence = 0.45       // bu süreden uzun sessizlikler
    var padding = 0.10          // kelimelerin başında/sonunda bırakılan pay
    var sensitivity = 0.5       // 0 = sadece derin sessizlik, 1 = hafif sesleri de sessiz say
    var detectFillers = true    // konuşma tanıma ile "ıı, ee" bul (daha uzun sürer)
    var breathMode = 0          // 0 = kes, 1 = sesini kıs
    var zoomOnCuts = false
    var zoomAmount = 0.08
}

enum AutoCut {
    static let fillerSounds: Set<String> = ["ı", "ıı", "ııı", "ıııı", "e", "ee", "eee", "eeee", "ehm", "ehh", "eh", "hmm", "hm", "hım",
                                             "ım", "ımm", "ıhm", "aa", "aaa", "öö", "ööö", "mmm", "mm", "uh", "um", "uhm", "er", "erm"]
    static let fillerWords: Set<String> = ["yani", "işte", "hani", "şey", "falan", "filan", "efendim"]

    static func normalized(_ w: String) -> String {
        w.lowercased(with: Locale(identifier: "tr_TR"))
            .trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
    }

    /// Videoyu dinler ve kesilebilecek yerleri işaretler (hiçbir şeyi kesmez)
    static func analyze(project: EditorProject, settings s: AutoCutSettings,
                        progress: @escaping (Double) -> Void) async throws -> [CutMark] {
        let comp = try await CompositionBuilder.speechAudio(project)
        let env = try await AudioEnvelope.read(comp)
        guard env.db.count > 20 else {
            throw NSError(domain: "ArdCut", code: 50, userInfo: [NSLocalizedDescriptionKey: "Videoda konuşma sesi bulunamadı."])
        }
        progress(0.25)
        let total = min(project.duration, env.duration)
        let hop = AudioEnvelope.hop
        let noise = env.percentile(0.12)
        let speech = env.percentile(0.9)
        let range = max(6, speech - noise)
        let threshold = noise + range * (0.42 - 0.22 * s.sensitivity)

        // Sesli kareler (kısa boşlukları kapat)
        var voiced = env.db.map { $0 > threshold }
        var lastOn = -100
        for i in voiced.indices {
            if voiced[i] {
                if i - lastOn > 1 && i - lastOn <= 8 { for k in (lastOn + 1)..<i { voiced[k] = true } }
                lastOn = i
            }
        }

        // Sesli parçalar
        var blobs: [(Int, Int)] = []
        var start: Int?
        for i in voiced.indices {
            if voiced[i] { if start == nil { start = i } } else if let st = start { blobs.append((st, i)); start = nil }
        }
        if let st = start { blobs.append((st, voiced.count)) }

        var marks: [CutMark] = []

        // Nefes: kısa, kısık ve "hışırtılı" parçalar
        var breathBlobs = Set<Int>()
        for (bi, b) in blobs.enumerated() {
            let d = Double(b.1 - b.0) * hop
            guard d >= 0.12, d <= 0.75 else { continue }
            let seg = env.db[b.0..<b.1]
            let peak = seg.max() ?? -60
            let z = env.zcr[b.0..<b.1].reduce(0, +) / Double(b.1 - b.0)
            let gapBefore = bi > 0 ? Double(b.0 - blobs[bi - 1].1) * hop : 1
            let gapAfter = bi + 1 < blobs.count ? Double(blobs[bi + 1].0 - b.1) * hop : 1
            if peak < speech - 12, z > 0.16, gapBefore > 0.06, gapAfter > 0.06 {
                breathBlobs.insert(bi)
                marks.append(CutMark(kind: .breath, start: max(0, Double(b.0) * hop - 0.03), end: min(total, Double(b.1) * hop + 0.03)))
            }
        }

        // Sessizlik: konuşma parçaları arası (nefesler sessizliğe dahil sayılır)
        let speechBlobs = blobs.enumerated().filter { !breathBlobs.contains($0.offset) }.map { $0.element }
        var cursor = 0.0
        for b in speechBlobs + [(Int(total / hop), Int(total / hop))] {
            let gs = cursor, ge = Double(b.0) * hop
            let isEdge = gs < 0.01 || b.0 >= Int(total / hop)
            let a = gs < 0.01 ? 0 : gs + s.padding
            let e = b.0 >= Int(total / hop) ? total : ge - s.padding
            if ge - gs >= s.minSilence, e - a > 0.12 {
                marks.append(CutMark(kind: .silence, start: a, end: e, label: isEdge ? "Baş/son" : ""))
            }
            cursor = Double(b.1) * hop
        }
        // Sessizliğin içinde kalan nefes işaretlerini kaldır (zaten kesilecek)
        let sil = marks.filter { $0.kind == .silence }
        marks.removeAll { m in m.kind == .breath && sil.contains { $0.start <= m.start + 0.02 && $0.end >= m.end - 0.02 } }
        progress(0.4)

        // Iı / ee ve dolgu kelimeleri
        if s.detectFillers {
            let words = (try? await AutoCaptioner.transcribeWords(project: project, localeID: "tr-TR") { p in
                progress(0.4 + p * 0.55)
            }) ?? []
            for w in words {
                let n = normalized(w.text)
                if fillerSounds.contains(n) || n.allSatisfy({ "ıie".contains($0) }) && n.count >= 2 {
                    marks.append(CutMark(kind: .filler, start: max(0, w.start - 0.03), end: min(total, w.end + 0.03), label: w.text))
                } else if fillerWords.contains(n) {
                    marks.append(CutMark(kind: .fillerWord, start: max(0, w.start - 0.02), end: min(total, w.end + 0.02),
                                         enabled: false, label: w.text))
                }
            }
            // Yazıya dökülmeyen uzatılmış sesler ("ıııı"): kelime olmayan, düz, sesli parçalar
            if !words.isEmpty {
                for (bi, b) in speechBlobs.enumerated() {
                    let s0 = Double(b.0) * hop, e0 = Double(b.1) * hop
                    let d = e0 - s0
                    guard d >= 0.28, d <= 1.6 else { continue }
                    let covered = words.contains { min($0.end, e0) - max($0.start, s0) > 0.08 }
                    guard !covered else { continue }
                    let z = env.zcr[b.0..<b.1].reduce(0, +) / Double(b.1 - b.0)
                    let seg = env.db[b.0..<b.1]
                    let mean = seg.reduce(0, +) / Double(seg.count)
                    let flat = seg.map { abs($0 - mean) }.reduce(0, +) / Double(seg.count)
                    if z < 0.12, flat < 4.5 {
                        marks.append(CutMark(kind: .filler, start: max(0, s0 - 0.03), end: min(total, e0 + 0.03), label: "ııı"))
                    }
                    _ = bi
                }
            }
        }
        progress(1)
        return marks.sorted { $0.start < $1.start }
    }

    /// Birbirine değen aralıkları birleştirir
    static func merged(_ ranges: [(Double, Double)]) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        for r in ranges.sorted(by: { $0.0 < $1.0 }) where r.1 - r.0 > 0.02 {
            if let last = out.last, r.0 <= last.1 + 0.04 { out[out.count - 1].1 = max(last.1, r.1) } else { out.append(r) }
        }
        return out
    }
}

// MARK: - Projeden zaman aralığı silme (ripple)

extension EditorProject {
    /// Aralıkları ana izden keser, sonrasındaki her şeyi sola kaydırır. Kesimden sonra başlayan kliplerin kimliklerini döner.
    @discardableResult
    mutating func removeTimeRanges(_ input: [(Double, Double)]) -> [UUID] {
        var joins: [UUID] = []
        for (a, b) in AutoCut.merged(input).reversed() {
            let len = b - a
            guard len > 0.02 else { continue }
            if let id = cutMainTrack(a, b) { joins.append(id) }
            shiftEverything(a, b, len)
        }
        return joins
    }

    private mutating func cutMainTrack(_ a: Double, _ b: Double) -> UUID? {
        var joinID: UUID?
        let starts = clipStarts
        for i in clips.indices.reversed() {
            let c = clips[i]
            let cs = starts[i], ce = cs + c.duration
            let lo = max(a, cs), hi = min(b, ce)
            guard hi - lo > 0.005 else { continue }
            guard c.speedCurve == .none else { continue }
            let la = lo - cs, lb = hi - cs
            var pieces: [Clip] = []
            if c.kind == .image {
                var x = c
                x.end = max(c.start + 0.1, c.end - (lb - la) * c.speed)
                if x.duration > 0.1 { pieces.append(x) }
            } else {
                if la > 0.04 {
                    var before = c
                    before.end = c.start + la * c.speed
                    before.transformKeys = c.transformKeys.filter { $0.time <= la }
                    before.volumeKeys = c.volumeKeys.filter { $0.time <= la }
                    before.fadeOut = 0
                    if c.duration - lb > 0.04 { before.transition = Transition() }
                    pieces.append(before)
                }
                if c.duration - lb > 0.04 {
                    var after = c
                    if la > 0.04 { after.id = UUID() }
                    after.start = c.start + lb * c.speed
                    after.transformKeys = c.transformKeys.filter { $0.time >= lb }.map { Keyframe(time: $0.time - lb, value: $0.value) }
                    after.volumeKeys = c.volumeKeys.filter { $0.time >= lb }.map { Keyframe(time: $0.time - lb, value: $0.value) }
                    after.fadeIn = 0
                    after.stabStart = c.stabStart
                    pieces.append(after)
                    joinID = after.id
                } else if i + 1 < clips.count {
                    joinID = clips[i + 1].id
                }
            }
            clips.replaceSubrange(i...i, with: pieces)
        }
        return joinID
    }

    private mutating func shiftEverything(_ a: Double, _ b: Double, _ len: Double) {
        func sh(_ x: Double) -> Double { x <= a ? x : (x >= b ? x - len : a) }

        // Yazılar ve altyazılar
        var newTexts: [TextItem] = []
        for var t in texts {
            let absWords = t.words.map { CaptionWord(text: $0.text, start: $0.start + t.start, end: $0.end + t.start) }
            let ns = sh(t.start), ne = sh(t.end)
            guard ne - ns > 0.05 else { continue }
            if !absWords.isEmpty {
                let kept = absWords.filter { !($0.start >= a - 0.01 && $0.end <= b + 0.01) }
                if kept.isEmpty { continue }
                t.words = kept.map { CaptionWord(text: $0.text, start: sh($0.start) - ns, end: max(sh($0.start) + 0.05, sh($0.end)) - ns) }
                if kept.count != absWords.count { t.text = kept.map(\.text).joined(separator: " ") }
            }
            t.start = ns
            t.end = ne
            newTexts.append(t)
        }
        texts = newTexts

        // Katmanlar
        var newLayers: [OverlayLayer] = []
        for var l in layers {
            let ns = sh(l.start), ne = sh(l.end)
            guard ne - ns > 0.05 else { continue }
            l.outPoint = l.inPoint + (ne - ns)
            l.start = ns
            newLayers.append(l)
        }
        layers = newLayers

        // Sesler: müzik kesilmez (kayar), ayrılmış ses / seslendirme konuşmayla birlikte kesilir
        var newAudios: [AudioItem] = []
        for au in audios {
            if au.kind == .music {
                var m = au
                if m.start >= b { m.start -= len } else if m.start > a { m.start = a }
                newAudios.append(m)
                continue
            }
            if au.end <= a { newAudios.append(au); continue }
            if au.start >= b { var m = au; m.start -= len; newAudios.append(m); continue }
            if au.start < a {
                var before = au
                before.outPoint = au.inPoint + (a - au.start) * au.speed
                before.fadeOut = 0
                if before.duration > 0.05 { newAudios.append(before) }
            }
            if au.end > b {
                var after = au
                after.id = UUID()
                after.inPoint = au.inPoint + (b - au.start) * au.speed
                after.start = a
                after.fadeIn = 0
                after.volumeKeys = []
                if after.duration > 0.05 { newAudios.append(after) }
            }
        }
        audios = newAudios

        if let c = coverTime { coverTime = sh(c) }
        if canvas.letterboxStart > a { canvas.letterboxStart = sh(canvas.letterboxStart) }
        if canvas.letterboxEnd > a { canvas.letterboxEnd = sh(canvas.letterboxEnd) }
    }

    /// Nefes vb. yerlerde sesi kısar (kesmez)
    mutating func muteRanges(_ ranges: [(Double, Double)], level: Double = 0.06) {
        let starts = clipStarts
        for (a, b) in AutoCut.merged(ranges) {
            for i in clips.indices {
                let c = clips[i]
                let cs = starts[i], ce = cs + c.duration
                let lo = max(a, cs), hi = min(b, ce)
                guard hi - lo > 0.02 else { continue }
                let la = lo - cs, lb = hi - cs
                let base = KeyframeMath.scalar(c.volumeKeys, base: c.volume, at: la)
                let after = KeyframeMath.scalar(c.volumeKeys, base: c.volume, at: lb)
                var keys = c.volumeKeys
                if keys.isEmpty { keys = [Keyframe(time: 0, value: c.volume)] }
                keys.removeAll { $0.time > la - 0.03 && $0.time < lb + 0.03 }
                keys += [Keyframe(time: max(0, la - 0.03), value: base), Keyframe(time: la, value: base * level),
                         Keyframe(time: lb, value: after * level), Keyframe(time: lb + 0.03, value: after)]
                keys.sort { $0.time < $1.time }
                clips[i].volumeKeys = keys
            }
        }
    }
}

// MARK: - Ses dengeleme

enum Loudness {
    /// Her ana klibin konuşma seviyesini ölçer (dBFS). Sessiz/ses yok ise nil.
    static func level(of clip: Clip) async -> Double? {
        guard clip.kind == .video, !clip.muted else { return nil }
        let asset = AVURLAsset(url: MediaStore.url(for: clip.fileName))
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        reader.timeRange = CMTimeRange(start: CompositionBuilder.time(clip.start), end: CompositionBuilder.time(clip.end))
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        reader.add(out)
        reader.startReading()
        var frames: [Double] = []
        var acc = 0.0, count = 0
        while let sample = out.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<Int8>?
            CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr)
            guard let p = ptr else { continue }
            let n = length / 4
            p.withMemoryRebound(to: Float.self, capacity: n) { f in
                for i in 0..<n {
                    acc += Double(f[i] * f[i]); count += 1
                    if count == 1600 { frames.append(20 * log10(max(sqrt(acc / 1600), 1e-6))); acc = 0; count = 0 }
                }
            }
        }
        guard frames.count >= 3 else { return nil }
        // Sadece konuşulan kısımların ortalaması (en yüksek %40)
        let top = frames.sorted().suffix(max(1, frames.count * 4 / 10))
        let avg = top.reduce(0, +) / Double(top.count)
        return avg > -55 ? avg : nil
    }
}
