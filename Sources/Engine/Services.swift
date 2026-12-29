import Foundation
import AVFoundation
import Photos
import Speech
import UIKit

// MARK: - Küçük kareler

@MainActor
final class ThumbnailStore: ObservableObject {
    struct Strip {
        let interval: Double
        var images: [UIImage]
    }

    @Published private(set) var strips: [String: Strip] = [:]
    private var pending: Set<String> = []

    func request(_ name: String, kind: MediaKind, duration: Double) {
        guard strips[name] == nil, !pending.contains(name) else { return }
        pending.insert(name)

        if kind == .image {
            Task.detached(priority: .utility) {
                let url = MediaStore.url(for: name)
                let thumb = UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: CGSize(width: 120, height: 120))
                await MainActor.run {
                    if let thumb { self.strips[name] = Strip(interval: 1_000_000, images: [thumb]) }
                    self.pending.remove(name)
                }
            }
            return
        }

        Task {
            let interval = max(0.5, duration / 60)
            let count = max(1, Int(ceil(duration / interval)))
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: MediaStore.url(for: name)))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 110, height: 110)
            gen.requestedTimeToleranceBefore = CMTime(seconds: interval / 2, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: interval / 2, preferredTimescale: 600)

            var images: [UIImage] = []
            for i in 0..<count {
                let t = max(0, min(duration - 0.05, Double(i) * interval + interval / 2))
                if let cg = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image {
                    images.append(UIImage(cgImage: cg))
                } else if let last = images.last {
                    images.append(last)
                }
                if i % 12 == 11 { strips[name] = Strip(interval: interval, images: images) }
            }
            strips[name] = Strip(interval: interval, images: images)
            pending.remove(name)
        }
    }

    func image(_ name: String, at t: Double) -> UIImage? {
        guard let s = strips[name], !s.images.isEmpty else { return nil }
        return s.images[min(s.images.count - 1, max(0, Int(t / s.interval)))]
    }
}

// MARK: - Ses araçları

enum AudioTools {
    /// Bir dosyanın belirli aralığındaki sesi m4a olarak dışa aktarır
    static func exportM4A(fileName: String, from start: Double, to end: Double, title: String) async throws -> URL {
        let asset = AVURLAsset(url: MediaStore.url(for: fileName))
        let comp = AVMutableComposition()
        guard let src = try await asset.loadTracks(withMediaType: .audio).first,
              let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NSError(domain: "ArdCut", code: 2, userInfo: [NSLocalizedDescriptionKey: "Bu dosyada ses yok."])
        }
        try t.insertTimeRange(CMTimeRange(start: CompositionBuilder.time(start), end: CompositionBuilder.time(end)), of: src, at: .zero)
        let safe = title.replacingOccurrences(of: "/", with: "-").prefix(40)
        let url = MediaStore.exportsDir.appendingPathComponent("\(safe)-\(Int(Date().timeIntervalSince1970)).m4a")
        try await exportAudio(comp, to: url)
        return url
    }

    static func exportAudio(_ asset: AVAsset, to url: URL, timeRange: CMTimeRange? = nil) async throws {
        try? FileManager.default.removeItem(at: url)
        guard let s = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw NSError(domain: "ArdCut", code: 3, userInfo: [NSLocalizedDescriptionKey: "Ses dışa aktarılamadı."])
        }
        s.outputURL = url
        s.outputFileType = .m4a
        if let timeRange { s.timeRange = timeRange }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            s.exportAsynchronously { c.resume() }
        }
        if s.status != .completed {
            throw s.error ?? NSError(domain: "ArdCut", code: 4, userInfo: [NSLocalizedDescriptionKey: "Ses dışa aktarılamadı."])
        }
    }
}

// MARK: - Seslendirme

@MainActor
final class VoiceRecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var elapsed: Double = 0
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private(set) var fileName: String?

    func requestPermission() async -> Bool {
        await withCheckedContinuation { c in
            AVAudioSession.sharedInstance().requestRecordPermission { ok in c.resume(returning: ok) }
        }
    }

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        try session.setActive(true)
        let name = MediaStore.newFileName(ext: "m4a")
        let rec = try AVAudioRecorder(url: MediaStore.url(for: name), settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ])
        rec.record()
        recorder = rec
        fileName = name
        isRecording = true
        elapsed = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.elapsed = self?.recorder?.currentTime ?? 0 }
        }
    }

    func stop() -> (String, Double)? {
        timer?.invalidate()
        timer = nil
        let duration = recorder?.currentTime ?? 0
        recorder?.stop()
        recorder = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        guard let name = fileName, duration > 0.2 else { return nil }
        return (name, duration)
    }
}

// MARK: - Otomatik altyazı

enum AutoCaptioner {
    struct Word {
        var text: String
        var start: Double
        var end: Double
    }

    static func authorize() async -> Bool {
        await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { status in c.resume(returning: status == .authorized) }
        }
    }

    static var usesNewEngine: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }

    static func run(project: EditorProject, localeID: String, maxWords: Int,
                    progress: @escaping (Double) -> Void) async throws -> [TextItem] {
        let comp = try await CompositionBuilder.speechAudio(project)
        let total = project.duration
        guard total > 0.3, !comp.tracks.isEmpty else {
            throw NSError(domain: "ArdCut", code: 11, userInfo: [NSLocalizedDescriptionKey: "Videoda konuşma sesi bulunamadı."])
        }
        var words: [Word] = []
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            words = try await runModern(comp: comp, total: total, localeID: localeID, progress: progress)
        } else {
            words = try await runLegacy(comp: comp, total: total, localeID: localeID, progress: progress)
        }
        #else
        words = try await runLegacy(comp: comp, total: total, localeID: localeID, progress: progress)
        #endif
        words = clean(words)
        // Kaçan kelimeleri tamamla: konuşma olup yazı çıkmayan yerleri tekrar dinle
        words = await fillGaps(comp: comp, project: project, words: words, localeID: localeID)
        return group(clean(words), maxWords: maxWords, style: project.captionStyle, total: total)
    }

    /// Sadece kelimeleri döner (oto kesim için)
    static func transcribeWords(project: EditorProject, localeID: String, progress: @escaping (Double) -> Void) async throws -> [Word] {
        let comp = try await CompositionBuilder.speechAudio(project)
        let total = project.duration
        guard total > 0.3, !comp.tracks.isEmpty else { return [] }
        var words: [Word]
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            words = try await runModern(comp: comp, total: total, localeID: localeID, progress: progress)
        } else {
            words = try await runLegacy(comp: comp, total: total, localeID: localeID, progress: progress)
        }
        #else
        words = try await runLegacy(comp: comp, total: total, localeID: localeID, progress: progress)
        #endif
        words = clean(words)
        return await fillGaps(comp: comp, project: project, words: words, localeID: localeID)
    }

    // MARK: Boşluk doldurma

    private static func fillGaps(comp: AVAsset, project: EditorProject, words: [Word], localeID: String) async -> [Word] {
        guard let regions = try? await AudioFX.speechRegions(project: project), !regions.isEmpty,
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID)), recognizer.isAvailable else { return words }
        let onDevice = recognizer.supportsOnDeviceRecognition
        let sorted = words.sorted { $0.start < $1.start }
        // Konuşma var ama kelime yok: bu aralıkları bul
        var gaps: [(Double, Double)] = []
        for r in regions {
            var cursor = r.0
            for w in sorted where w.end > r.0 && w.start < r.1 {
                if w.start - 0.05 - cursor > 0.45 { gaps.append((cursor, w.start - 0.05)) }
                cursor = max(cursor, w.end + 0.05)
            }
            if r.1 - cursor > 0.45 { gaps.append((cursor, r.1)) }
        }
        guard !gaps.isEmpty else { return words }
        var out = words
        for g in gaps.prefix(80) {
            let s = max(0, g.0 - 0.3), e = min(project.duration, g.1 + 0.3)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("ardcut_gap_\(Int(s * 1000)).m4a")
            do {
                try await AudioTools.exportAudio(comp, to: url, timeRange: CMTimeRange(start: CompositionBuilder.time(s),
                                                                                       duration: CompositionBuilder.time(e - s)))
                let found = try await recognize(url, recognizer: recognizer, onDevice: onDevice)
                try? FileManager.default.removeItem(at: url)
                for f in found {
                    let w = Word(text: f.text, start: f.start + s, end: f.end + s)
                    let mid = (w.start + w.end) / 2
                    guard mid >= g.0 - 0.05, mid <= g.1 + 0.05 else { continue }
                    // Mevcut bir kelimeyle çakışıyorsa ekleme
                    if out.contains(where: { min($0.end, w.end) - max($0.start, w.start) > 0.5 * (w.end - w.start) }) { continue }
                    out.append(w)
                }
            } catch {
                try? FileManager.default.removeItem(at: url)
            }
        }
        return out.sorted { $0.start < $1.start }
    }

    // MARK: Yeni motor (iOS 26: SpeechAnalyzer, cihaz içinde, uzun ses)

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private static func runModern(comp: AVAsset, total: Double, localeID: String,
                                  progress: @escaping (Double) -> Void) async throws -> [Word] {
        let wanted = Locale(identifier: localeID)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ardcut_speech.m4a")
        try await AudioTools.exportAudio(comp, to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        // 1) Yeni uzun konuşma motoru (her dili desteklemiyor)
        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) {
            let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                                attributeOptions: [.audioTimeRange])
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let collector = Task { () -> [Word] in
                var out: [Word] = []
                for try await result in transcriber.results {
                    out += words(from: result.text, total: total, progress: progress)
                }
                return out
            }
            let file = try AVAudioFile(forReading: url)
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            let w = try await collector.value
            progress(1)
            return w.sorted { $0.start < $1.start }
        }

        // 2) Dikte motoru: Türkçe dahil iPhone'un dikte ettiği dilleri cihazda çözer
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) {
            let transcriber = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation],
                                                   reportingOptions: [], attributeOptions: [.audioTimeRange])
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let collector = Task { () -> [Word] in
                var out: [Word] = []
                for try await result in transcriber.results {
                    out += words(from: result.text, total: total, progress: progress)
                }
                return out
            }
            let file = try AVAudioFile(forReading: url)
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            let w = try await collector.value
            progress(1)
            if !w.isEmpty { return w.sorted { $0.start < $1.start } }
        }

        // 3) Son çare: klasik konuşma tanıma
        return try await runLegacy(comp: comp, total: total, localeID: localeID, progress: progress)
    }

    @available(iOS 26.0, *)
    private static func words(from text: AttributedString, total: Double, progress: (Double) -> Void) -> [Word] {
        var out: [Word] = []
        var pending: [String] = []   // zamanı olmayan parçalar (kaybolmasın)
        func flushPending(before next: Double?) {
            guard !pending.isEmpty else { return }
            let s0 = out.last?.end ?? max(0, (next ?? 0) - 0.3 * Double(pending.count))
            let e0 = max(s0 + 0.15 * Double(pending.count), next ?? (s0 + 0.3 * Double(pending.count)))
            let step = (e0 - s0) / Double(pending.count)
            for (i, w) in pending.enumerated() {
                out.append(Word(text: w, start: s0 + Double(i) * step, end: s0 + Double(i + 1) * step))
            }
            pending = []
        }
        for run in text.runs {
            let piece = String(text[run.range].characters)
            let parts = piece.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard !parts.isEmpty else { continue }
            guard let range = run.audioTimeRange, range.start.seconds.isFinite, range.end.seconds.isFinite else {
                // Noktalama ise önceki kelimeye ekle, kelimeyse sonra zaman ver
                if parts.allSatisfy({ $0.allSatisfy { $0.isPunctuation } }), !out.isEmpty, pending.isEmpty {
                    out[out.count - 1].text += parts.joined()
                } else {
                    pending += parts
                }
                continue
            }
            let start = range.start.seconds
            let end = range.end.seconds
            flushPending(before: start)
            // Uzun parçalarda süreyi harf sayısına göre dağıt
            let weights = parts.map { Double(max(1, $0.filter { $0.isLetter || $0.isNumber }.count)) + 1.5 }
            let totalW = weights.reduce(0, +)
            var t = start
            for (i, w) in parts.enumerated() {
                let d = max(0.01, (end - start) * weights[i] / totalW)
                out.append(Word(text: w, start: t, end: t + d))
                t += d
            }
            progress(min(0.98, end / max(total, 0.1)))
        }
        flushPending(before: nil)
        return out
    }
    #endif

    // MARK: Eski motor (iOS 25 ve öncesi)

    private static func runLegacy(comp: AVAsset, total: Double, localeID: String,
                                  progress: @escaping (Double) -> Void) async throws -> [Word] {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID)), recognizer.isAvailable else {
            throw NSError(domain: "ArdCut", code: 10, userInfo: [NSLocalizedDescriptionKey: "Bu dil için konuşma tanıma şu an kullanılamıyor."])
        }
        let onDevice = recognizer.supportsOnDeviceRecognition
        let chunk = onDevice ? min(total, 600) : 50.0
        var words: [Word] = []
        var offset = 0.0
        let overlap = chunk < total ? 2.0 : 0.0
        while offset < total - 0.2 {
            let len = min(chunk + overlap, total - offset)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("ardcut_speech_\(Int(offset)).m4a")
            try await AudioTools.exportAudio(comp, to: url, timeRange: CMTimeRange(start: CompositionBuilder.time(offset),
                                                                                   duration: CompositionBuilder.time(len)))
            let found = try await recognize(url, recognizer: recognizer, onDevice: onDevice)
            // Parçalar 2 sn üst üste biner; sınırda kesilen kelime kaybolmaz, tekrar edenler atılır
            let lastEnd = words.last?.end ?? -1
            for f in found {
                let w = Word(text: f.text, start: f.start + offset, end: f.end + offset)
                if w.start < lastEnd - 0.05 { continue }
                words.append(w)
            }
            try? FileManager.default.removeItem(at: url)
            offset += chunk
            progress(min(1, offset / total))
        }
        return words
    }

    private static func recognize(_ url: URL, recognizer: SFSpeechRecognizer, onDevice: Bool) async throws -> [Word] {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = onDevice
        request.addsPunctuation = true
        request.taskHint = .dictation

        return try await withCheckedThrowingContinuation { c in
            var done = false
            _ = recognizer.recognitionTask(with: request) { result, error in
                if done { return }
                if let result, result.isFinal {
                    done = true
                    c.resume(returning: result.bestTranscription.segments.map {
                        Word(text: $0.substring, start: $0.timestamp, end: $0.timestamp + $0.duration)
                    })
                } else if let error {
                    done = true
                    let ns = error as NSError
                    if ns.code == 1110 || ns.code == 203 { c.resume(returning: []) } else { c.resume(throwing: error) }
                }
            }
        }
    }

    // MARK: Gruplama

    /// Boş ve tekrar eden parçaları temizler, süreleri düzeltir
    private static func clean(_ words: [Word]) -> [Word] {
        var out: [Word] = []
        for var w in words.sorted(by: { $0.start < $1.start }) {
            w.text = w.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !w.text.isEmpty else { continue }
            // Sadece noktalama ise önceki kelimeye ekle
            if w.text.allSatisfy({ $0.isPunctuation }), !out.isEmpty {
                out[out.count - 1].text += w.text
                continue
            }
            if let last = out.last, w.start < last.end { w.start = last.end }
            w.end = max(w.end, w.start + 0.12)
            out.append(w)
        }
        return out
    }

    private static func group(_ words: [Word], maxWords: Int, style: TextStyle, total: Double) -> [TextItem] {
        var items: [TextItem] = []
        var current: [Word] = []
        let maxChars = maxWords <= 2 ? 16 : 28

        func flush() {
            guard let f = current.first, let l = current.last else { return }
            let start = max(0, f.start - 0.05)
            let end = min(total, max(l.end + 0.15, start + 0.5))
            let rel = current.map { CaptionWord(text: $0.text, start: $0.start - start, end: $0.end - start) }
            var item = TextItem(text: current.map(\.text).joined(separator: " "), start: start, end: end, isCaption: true,
                                style: style, transform: Transform2D(y: 0.3))
            item.words = rel
            items.append(item)
            current = []
        }

        for w in words {
            if let last = current.last {
                let gap = w.start - last.end
                let span = w.end - (current.first?.start ?? w.start)
                let chars = current.map(\.text.count).reduce(0, +) + current.count + w.text.count
                if current.count >= maxWords || gap > 0.6 || span > 3.0 || chars > maxChars { flush() }
            }
            current.append(w)
            if let ch = w.text.last, ".?!…".contains(ch) { flush() }
        }
        flush()

        // Ardışık altyazılar çakışmasın; küçük boşlukları kapat
        for i in 0..<max(0, items.count - 1) {
            if items[i].end > items[i + 1].start {
                items[i].end = items[i + 1].start
            } else if items[i + 1].start - items[i].end < 0.3 {
                items[i].end = items[i + 1].start
            }
        }
        return items
    }
}

// MARK: - Dışa aktarma

@MainActor
final class ExportController: ObservableObject {
    enum State: Equatable {
        case idle
        case exporting(Double)
        case done(URL)
        case failed(String)
    }

    @Published var state: State = .idle
    @Published var savedToPhotos = false
    @Published var photosDenied = false
    @Published var outputSize: CGSize = .zero

    private var session: AVAssetExportSession?

    func start(project: EditorProject) {
        state = .exporting(0)
        savedToPhotos = false
        photosDenied = false

        Task {
            do {
                let size = project.renderSize(project.export.resolution)
                outputSize = size
                let final = await projectWithCover(project, size: size)
                let built = try await CompositionBuilder.build(final, renderSize: size, fps: project.export.fps)
                let preset = project.export.codec == .hevc ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
                guard let s = AVAssetExportSession(asset: built.composition, presetName: preset) else {
                    state = .failed("Dışa aktarma başlatılamadı.")
                    return
                }
                let url = MediaStore.exportsDir.appendingPathComponent("ArdCut-\(Int(Date().timeIntervalSince1970)).mp4")
                try? FileManager.default.removeItem(at: url)
                s.outputURL = url
                s.outputFileType = .mp4
                s.videoComposition = built.videoComposition
                s.audioMix = built.audioMix
                s.shouldOptimizeForNetworkUse = true
                session = s

                let poll = Task { @MainActor in
                    while !Task.isCancelled {
                        if case .exporting = self.state { self.state = .exporting(Double(s.progress)) }
                        try? await Task.sleep(nanoseconds: 200_000_000)
                    }
                }
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                    s.exportAsynchronously { c.resume() }
                }
                poll.cancel()

                switch s.status {
                case .completed:
                    state = .done(url)
                    await saveToPhotos(url)
                case .cancelled:
                    state = .idle
                default:
                    state = .failed(s.error?.localizedDescription ?? "Bilinmeyen bir hata oluştu.")
                }
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() { session?.cancelExport() }

    /// Seçilen kapağı videonun ilk karesi yapar (galeri ve Instagram bunu kapak olarak gösterir)
    private func projectWithCover(_ p: EditorProject, size: CGSize) async -> EditorProject {
        guard p.coverInVideo, p.coverTime != nil,
              let img = await EditorViewModel.coverImage(project: p, maxSide: nil, renderSize: size),
              let data = img.jpegData(compressionQuality: 0.95),
              let name = try? MediaStore.write(data, ext: "jpg") else { return p }
        var cover = Clip(kind: .image, fileName: name, sourceDuration: 3600,
                         pixelWidth: Double(size.width), pixelHeight: Double(size.height), start: 0, end: 0.1)
        cover.fit = .fill
        let dc = cover.duration
        var q = p
        q.clips.insert(cover, at: 0)
        for i in q.texts.indices { q.texts[i].start += dc; q.texts[i].end += dc }
        for i in q.layers.indices { q.layers[i].start += dc }
        for i in q.audios.indices { q.audios[i].start += dc }
        return q
    }

    func saveToPhotos(_ url: URL) async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            photosDenied = true
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            savedToPhotos = true
        } catch {
            photosDenied = true
        }
    }
}
