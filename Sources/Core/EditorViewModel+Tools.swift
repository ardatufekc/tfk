import Foundation
import AVFoundation
import UIKit

extension EditorViewModel {
    private func runBusy(_ message: String, _ work: @escaping (@escaping (Double) -> Void) async throws -> Void) async {
        pause()
        busyMessage = message
        busyProgress = 0
        defer {
            busyMessage = nil
            busyProgress = nil
        }
        do {
            try await work { [weak self] p in
                Task { @MainActor in self?.busyProgress = p }
            }
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Arka plan silme (video)

    func toggleRemoveBackground() {
        switch selection {
        case .clip(let id):
            guard let i = clipIndex(id) else { return }
            let on = !project.clips[i].removeBackground
            edit { $0.clips[i].removeBackground = on }
            flash(on ? "Arka plan siliniyor (kişi algılama)" : "Arka plan geri geldi")
        case .layer(let id):
            guard let i = layerIndex(id) else { return }
            let on = !project.layers[i].removeBackground
            edit { $0.layers[i].removeBackground = on }
            flash(on ? "Arka plan siliniyor (kişi algılama)" : "Arka plan geri geldi")
        default: break
        }
    }

    // MARK: Ters oynatma

    func reverseSelectedClip() async {
        guard let i = selectedClipIndex else { return }
        let c = project.clips[i]
        guard c.kind == .video else { return }
        await runBusy("Video ters çevriliyor…") { [weak self] progress in
            let (name, dur) = try await VideoTools.reverse(fileName: c.fileName, from: c.start, to: c.end, progress: progress)
            await MainActor.run {
                guard let self, let j = self.clipIndex(c.id) else { return }
                self.edit { p in
                    p.clips[j].fileName = name
                    p.clips[j].sourceDuration = dur
                    p.clips[j].start = 0
                    p.clips[j].end = dur
                    p.clips[j].muted = true
                    p.clips[j].stabData = []
                }
                self.flash("Ters çevrildi (ses kapatıldı)")
            }
        }
    }

    // MARK: Sabitleme

    func stabilizeSelectedClip() async {
        guard let i = selectedClipIndex else { return }
        let c = project.clips[i]
        guard c.kind == .video else { return }
        if !c.stabData.isEmpty {
            edit { $0.clips[i].stabData = [] }
            flash("Sabitleme kapatıldı")
            return
        }
        await runBusy("Titreşim analiz ediliyor…") { [weak self] progress in
            let data = try await VideoTools.analyzeStabilization(fileName: c.fileName, from: c.start, to: c.end, progress: progress)
            await MainActor.run {
                guard let self, let j = self.clipIndex(c.id) else { return }
                self.edit { p in
                    p.clips[j].stabStart = c.start
                    p.clips[j].stabData = data
                }
                self.flash("Görüntü sabitlendi")
            }
        }
    }

    // MARK: Otomatik kadraj

    func autoReframeSelectedClip() async {
        guard let i = selectedClipIndex else { return }
        let c = project.clips[i]
        guard c.kind == .video else { return }
        var ratio = project.canvasRatio
        if ratio >= 1 {
            edit { $0.canvas.aspect = .portrait }
            ratio = 9.0 / 16.0
        }
        let r = ratio
        await runBusy("Konu takip ediliyor…") { [weak self] progress in
            let pts = try await VideoTools.autoReframe(clip: c, canvasRatio: r, progress: progress)
            await MainActor.run {
                guard let self, let j = self.clipIndex(c.id) else { return }
                guard !pts.isEmpty else {
                    self.flash("Bu klip zaten kadraja sığıyor")
                    return
                }
                self.edit { p in
                    var base = p.clips[j].transform
                    base.scale = 1
                    p.clips[j].fit = .fill
                    p.clips[j].transformKeys = pts.map { pt in
                        var t = base
                        t.x = pt.1
                        return Keyframe(time: pt.0, value: t)
                    }
                }
                self.flash("Otomatik kadraj uygulandı")
            }
        }
    }

    // MARK: Ses efektleri

    func applyVoicePreset(_ preset: VoicePreset) async {
        var target: AudioItem?
        switch selection {
        case .audio(let id):
            target = audioIndex(id).map { project.audios[$0] }
        case .clip, .layer:
            await extractAudioFromSelectedClip()
            if case .audio(let id) = selection { target = audioIndex(id).map { project.audios[$0] } }
        default:
            return
        }
        guard let item = target else { return }
        if preset == .normal {
            flash("Orijinal ses")
            return
        }
        await runBusy("\(preset.title) uygulanıyor…") { [weak self] _ in
            let name = try await AudioFX.process(fileName: item.fileName, preset: preset)
            await MainActor.run {
                guard let self, let j = self.audioIndex(item.id) else { return }
                self.edit { p in
                    p.audios[j].fileName = name
                    p.audios[j].effectName = preset.title
                }
                self.flash("\(preset.title) uygulandı")
            }
        }
    }

    // MARK: Vuruşlar

    func detectBeatsForSelectedAudio() async {
        guard let i = selectedAudioIndex else { return }
        let a = project.audios[i]
        await runBusy("Vuruşlar bulunuyor…") { [weak self] _ in
            let beats = try await AudioFX.detectBeats(fileName: a.fileName)
            await MainActor.run {
                guard let self, let j = self.audioIndex(a.id) else { return }
                self.edit { $0.audios[j].beats = beats }
                self.flash(beats.isEmpty ? "Vuruş bulunamadı" : "\(beats.count) vuruş işaretlendi")
            }
        }
    }

    /// Kliplerin geçiş noktalarını müziğin vuruşlarına denk getirir
    func alignClipsToBeats(every n: Int) {
        guard let i = selectedAudioIndex else { return }
        let beats = project.audios[i].timelineBeats.filter { $0 > 0.2 }
        guard beats.count >= 2 else {
            flash("Önce vuruşları bul")
            return
        }
        let step = max(1, n)
        var marks: [Double] = [0]
        var k = step - 1
        while k < beats.count {
            marks.append(beats[k])
            k += step
        }
        edit { p in
            for c in p.clips.indices {
                p.clips[c].transition = Transition()
                p.clips[c].speedCurve = .none
                guard c + 1 < marks.count else { break }
                let want = marks[c + 1] - marks[c]
                guard want > 0.1 else { continue }
                if p.clips[c].kind == .image {
                    p.clips[c].end = want
                } else {
                    let srcLen = want * p.clips[c].speed
                    p.clips[c].end = min(p.clips[c].sourceDuration, p.clips[c].start + srcLen)
                }
            }
        }
        flash("Klipler vuruşa hizalandı")
    }

    // MARK: Konuşmada müziği kıs

    func duckSelectedMusic() async {
        guard let i = selectedAudioIndex else { return }
        let a = project.audios[i]
        let p = project
        await runBusy("Konuşmalar bulunuyor…") { [weak self] _ in
            let regions = try await AudioFX.speechRegions(project: p)
            await MainActor.run {
                guard let self, let j = self.audioIndex(a.id) else { return }
                guard !regions.isEmpty else {
                    self.flash("Konuşma bulunamadı")
                    return
                }
                let base = a.volume
                let low = base * 0.25
                var keys: [Keyframe<Double>] = []
                for r in regions {
                    let s = r.0 - a.start, e = r.1 - a.start
                    guard e > 0, s < a.duration else { continue }
                    keys.append(Keyframe(time: max(0, s - 0.35), value: base))
                    keys.append(Keyframe(time: max(0, s), value: low))
                    keys.append(Keyframe(time: min(a.duration, e), value: low))
                    keys.append(Keyframe(time: min(a.duration, e + 0.4), value: base))
                }
                keys.sort { $0.time < $1.time }
                self.edit { $0.audios[j].volumeKeys = keys }
                self.flash("Konuşmalarda müzik kısıldı")
            }
        }
    }

    // MARK: Metinden sese

    func speakSelectedText(voice: AVSpeechSynthesisVoice?, rate: Float, pitch: Float) async {
        guard let i = selectedTextIndex else { return }
        let t = project.texts[i]
        let maker = SpeechMaker()
        await runBusy("Seslendiriliyor…") { [weak self] _ in
            let (name, dur) = try await maker.render(text: t.text, voice: voice, rate: rate, pitch: pitch)
            await MainActor.run {
                guard let self else { return }
                let item = AudioItem(kind: .voiceover, fileName: name, title: "Metinden ses: \(t.text.prefix(20))",
                                     sourceDuration: dur, start: t.start, outPoint: dur)
                self.edit { $0.audios.append(item) }
                self.flash("Seslendirme eklendi")
            }
        }
    }
}

// MARK: - Oto kesim (önce analiz, sonra senin seçimin)

extension EditorViewModel {
    func analyzeCuts() async {
        let p = project
        let settings = cutSettings
        if settings.detectFillers { _ = await AutoCaptioner.authorize() }
        pause()
        busyMessage = "Video dinleniyor…"
        busyProgress = 0
        defer { busyMessage = nil; busyProgress = nil }
        do {
            let marks = try await AutoCut.analyze(project: p, settings: settings) { [weak self] v in
                Task { @MainActor in self?.busyProgress = v }
            }
            cutMarks = marks
            if marks.isEmpty { flash("Kesilecek yer bulunamadı") }
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func cutCount(_ k: CutKind) -> (on: Int, all: Int) {
        let m = cutMarks.filter { $0.kind == k }
        return (m.filter(\.enabled).count, m.count)
    }

    func setCutKind(_ k: CutKind, enabled: Bool) {
        for i in cutMarks.indices where cutMarks[i].kind == k { cutMarks[i].enabled = enabled }
    }

    func toggleCutMark(_ id: UUID) {
        guard let i = cutMarks.firstIndex(where: { $0.id == id }) else { return }
        cutMarks[i].enabled.toggle()
    }

    var cutTotal: Double {
        AutoCut.merged(cutMarks.filter { $0.enabled && !($0.kind == .breath && cutSettings.breathMode == 1) }.map { ($0.start, $0.end) })
            .reduce(0) { $0 + $1.1 - $1.0 }
    }

    func applyCuts() {
        let s = cutSettings
        let enabled = cutMarks.filter(\.enabled)
        guard !enabled.isEmpty else { flash("Seçili kesim yok"); return }
        let mute = s.breathMode == 1 ? enabled.filter { $0.kind == .breath }.map { ($0.start, $0.end) } : []
        let cuts = enabled.filter { !(s.breathMode == 1 && $0.kind == .breath) }.map { ($0.start, $0.end) }
        let removed = AutoCut.merged(cuts).reduce(0) { $0 + $1.1 - $1.0 }
        edit { p in
            if !mute.isEmpty { p.muteRanges(mute) }
            let joins = p.removeTimeRanges(cuts)
            if s.zoomOnCuts {
                // Kesim sonrası klipler sırayla hafif yakın / normal
                var zoomed = false
                for id in joins.reversed() {
                    guard let i = p.clips.firstIndex(where: { $0.id == id }) else { continue }
                    zoomed.toggle()
                    if zoomed && p.clips[i].transformKeys.isEmpty {
                        p.clips[i].transform.scale = max(p.clips[i].transform.scale, 1) * (1 + s.zoomAmount)
                    }
                }
            }
        }
        cutMarks = []
        flash(String(format: "%d kesim uygulandı, %.1f sn kısaldı", cuts.count, removed))
    }

    func clearCuts() { cutMarks = [] }

    // MARK: Ses dengeleme

    func levelClipAudio() async {
        let clips = project.clips
        pause()
        busyMessage = "Klip sesleri ölçülüyor…"
        busyProgress = 0
        defer { busyMessage = nil; busyProgress = nil }
        var levels: [UUID: Double] = [:]
        for (n, c) in clips.enumerated() {
            if let l = await Loudness.level(of: c) { levels[c.id] = l }
            busyProgress = Double(n + 1) / Double(max(1, clips.count))
        }
        guard levels.count >= 2 else { flash("Dengelenecek en az iki sesli klip lazım"); return }
        // En sessiz kliplere göre hizala (ses yükseltilemez, yüksekler kısılır)
        let sorted = levels.values.sorted()
        let target = sorted[max(0, sorted.count / 4)]
        edit { p in
            for i in p.clips.indices {
                guard let l = levels[p.clips[i].id] else { continue }
                let gain = pow(10, (target - l) / 20)
                p.clips[i].volume = clamp(gain, 0.15, 1)
            }
        }
        flash("Klip sesleri dengelendi")
    }
}
