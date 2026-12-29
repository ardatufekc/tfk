import SwiftUI

struct EditorToolbar: View {
    @ObservedObject var vm: EditorViewModel
    @Binding var submenu: Submenu?
    @Binding var sheet: EditorSheet?
    let openPicker: (PickerMode) -> Void
    let openImporter: (ImporterMode) -> Void
    let share: (URL) -> Void

    var body: some View {
        HStack(spacing: 0) {
            if showsBack {
                Button {
                    if submenu != nil { submenu = nil } else { vm.selection = .none }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 44, height: 56)
                        .background(Theme.panelHigh)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) { tools }
                    .padding(.horizontal, 8)
            }
        }
        .frame(height: 64)
        .background(Theme.panel)
        .onChange(of: vm.selection) { _ in submenu = nil }
    }

    private var showsBack: Bool {
        submenu != nil || vm.selection != .none
    }

    @ViewBuilder private var tools: some View {
        switch vm.selection {
        case .none, .transition:
            if let submenu { submenuTools(submenu) } else { mainTools }
        case .clip(let id):
            clipTools(id)
        case .layer:
            layerTools
        case .text(let id):
            textTools(id)
        case .audio:
            audioTools
        }
    }

    // MARK: Ana menü

    @ViewBuilder private var mainTools: some View {
        ToolButton(icon: "scissors", title: "Düzenle") { selectClipAtPlayhead() }
        ToolButton(icon: "waveform.path.badge.minus", title: "Oto kesim", active: !vm.cutMarks.isEmpty) { open(.autoCut) }
        ToolButton(icon: "music.note", title: "Ses") { submenu = .audio }
        ToolButton(icon: "textformat", title: "Metin") { submenu = .text }
        ToolButton(icon: "captions.bubble", title: "Altyazı") { submenu = .captions }
        ToolButton(icon: "square.on.square", title: "Katman") { openPicker(.layer) }
        ToolButton(icon: "camera.filters", title: "Filtre") { selectClipAtPlayhead(); open(.filter) }
        ToolButton(icon: "slider.horizontal.3", title: "Ayarla") { selectClipAtPlayhead(); open(.adjust) }
        ToolButton(icon: "aspectratio", title: "Format") { open(.canvas) }
        ToolButton(icon: "rectangle.split.1x2", title: "Sinema şeridi", active: vm.project.canvas.letterbox > 0) { open(.canvas) }
        ToolButton(icon: "paintpalette", title: "Stiller") { open(.styles) }
        ToolButton(icon: "photo.on.rectangle", title: "Kapak") { open(.cover) }
        ToolButton(icon: "plus.rectangle.on.rectangle", title: "Klip ekle") { openPicker(.main) }
    }

    @ViewBuilder private func submenuTools(_ m: Submenu) -> some View {
        switch m {
        case .audio:
            ToolButton(icon: "music.note.list", title: "Müzik ekle") { openImporter(.audio) }
            ToolButton(icon: "film.stack", title: "Videodan ses") { openPicker(.audioFromVideo) }
            ToolButton(icon: "mic.fill", title: "Seslendirme") { open(.voiceover) }
            ToolButton(icon: "slider.vertical.3", title: "Ses dengele") { Task { await vm.levelClipAudio() } }
            ToolButton(icon: "waveform.badge.minus", title: "Klipten ayır") {
                selectClipAtPlayhead()
                Task { await vm.extractAudioFromSelectedClip() }
            }
            ToolButton(icon: allMuted ? "speaker.wave.2.fill" : "speaker.slash.fill",
                       title: allMuted ? "Klip sesi aç" : "Klip sesi kapat") {
                let mute = !allMuted
                vm.edit { p in for i in p.clips.indices { p.clips[i].muted = mute } }
            }
        case .text:
            ToolButton(icon: "plus.square", title: "Metin ekle") { vm.addText(); open(.text) }
            ForEach(TextPresets.all.prefix(5)) { preset in
                ToolButton(icon: "textformat.alt", title: preset.title) {
                    vm.addText()
                    if let i = vm.selectedTextIndex { vm.edit { $0.texts[i].style = preset.style } }
                    open(.text)
                }
            }
        case .captions:
            ToolButton(icon: "waveform.and.mic", title: "Otomatik") { open(.autoCaption) }
            ToolButton(icon: "plus.bubble", title: "Altyazı ekle") { vm.addCaptionAtPlayhead(); open(.text) }
            ToolButton(icon: "list.bullet.rectangle", title: "Liste") { open(.captions) }
        }
    }

    private var allMuted: Bool {
        !vm.project.clips.isEmpty && vm.project.clips.allSatisfy { $0.muted }
    }

    // MARK: Klip

    @ViewBuilder private func clipTools(_ id: UUID) -> some View {
        let clip = vm.clipIndex(id).map { vm.project.clips[$0] }
        let isVideo = clip?.kind == .video
        ToolButton(icon: "scissors", title: "Böl") { vm.splitAtPlayhead() }
        if isVideo {
            ToolButton(icon: "speedometer", title: "Hız") { open(.speed) }
            ToolButton(icon: "speaker.wave.2", title: "Ses") { open(.volume) }
        }
        ToolButton(icon: "sparkles.rectangle.stack", title: "Animasyon", active: !(clip?.animation.isEmpty ?? true)) { open(.animation) }
        ToolButton(icon: "wand.and.rays", title: "Efekt", active: (clip?.effect ?? .none) != .none) { open(.effect) }
        ToolButton(icon: "camera.filters", title: "Filtre") { open(.filter) }
        ToolButton(icon: "slider.horizontal.3", title: "Ayarla") { open(.adjust) }
        ToolButton(icon: "move.3d", title: "Dönüştür") { open(.transform) }
        ToolButton(icon: "crop", title: "Kırp") { open(.crop) }
        ToolButton(icon: "circle.dashed.inset.filled", title: "Maske", active: (clip?.mask.kind ?? .none) != .none) { open(.mask) }
        ToolButton(icon: "person.crop.rectangle", title: "Arka plan sil", active: clip?.removeBackground ?? false) { vm.toggleRemoveBackground() }
        ToolButton(icon: "wand.and.stars", title: "Yeşil ekran", active: clip?.chroma.enabled ?? false) { open(.chroma) }
        if isVideo {
            ToolButton(icon: "gyroscope", title: "Sabitle", active: !(clip?.stabData.isEmpty ?? true)) { Task { await vm.stabilizeSelectedClip() } }
            ToolButton(icon: "viewfinder", title: "Oto kadraj") { Task { await vm.autoReframeSelectedClip() } }
            ToolButton(icon: "backward.end.alt", title: "Ters") { Task { await vm.reverseSelectedClip() } }
            ToolButton(icon: "snowflake", title: "Dondur") { Task { await vm.freezeFrame() } }
            ToolButton(icon: "waveform.badge.minus", title: "Sesi ayır") { Task { await vm.extractAudioFromSelectedClip() } }
            ToolButton(icon: "waveform.circle", title: "Ses efekti") { open(.voiceFX) }
        }
        ToolButton(icon: "plus.square.on.square", title: "Kopyala") { vm.duplicateSelection() }
        ToolButton(icon: "arrow.left", title: "Sola") { vm.moveSelectedClip(by: -1) }
        ToolButton(icon: "arrow.right", title: "Sağa") { vm.moveSelectedClip(by: 1) }
        if isVideo {
            ToolButton(icon: "square.and.arrow.down", title: "Sesi kaydet") { exportAudio() }
        }
        ToolButton(icon: "trash", title: "Sil", tint: .red) { vm.deleteSelection() }
    }

    // MARK: Katman

    @ViewBuilder private var layerTools: some View {
        let layer = vm.selectedLayerIndex.map { vm.project.layers[$0] }
        ToolButton(icon: "scissors", title: "Böl") { vm.splitAtPlayhead() }
        ToolButton(icon: "move.3d", title: "Dönüştür") { open(.transform) }
        ToolButton(icon: "circle.lefthalf.filled", title: "Karışım") { open(.blend) }
        ToolButton(icon: "wand.and.stars", title: "Yeşil ekran", active: layer?.chroma.enabled ?? false) { open(.chroma) }
        ToolButton(icon: "person.crop.rectangle", title: "Arka plan sil", active: layer?.removeBackground ?? false) { vm.toggleRemoveBackground() }
        ToolButton(icon: "circle.dashed.inset.filled", title: "Maske", active: (layer?.mask.kind ?? .none) != .none) { open(.mask) }
        ToolButton(icon: "sparkles.rectangle.stack", title: "Animasyon", active: !(layer?.animation.isEmpty ?? true)) { open(.animation) }
        ToolButton(icon: "wand.and.rays", title: "Efekt", active: (layer?.effect ?? .none) != .none) { open(.effect) }
        ToolButton(icon: "crop", title: "Kırp") { open(.crop) }
        ToolButton(icon: "camera.filters", title: "Filtre") { open(.filter) }
        ToolButton(icon: "slider.horizontal.3", title: "Ayarla") { open(.adjust) }
        if layer?.kind == .video {
            ToolButton(icon: "speaker.wave.2", title: "Ses") { open(.volume) }
            ToolButton(icon: "waveform.badge.minus", title: "Sesi ayır") { Task { await vm.extractAudioFromSelectedClip() } }
        }
        ToolButton(icon: "square.3.layers.3d.top.filled", title: "Öne") { vm.moveSelectedLayer(by: 1) }
        ToolButton(icon: "square.3.layers.3d.bottom.filled", title: "Arkaya") { vm.moveSelectedLayer(by: -1) }
        ToolButton(icon: "plus.square.on.square", title: "Kopyala") { vm.duplicateSelection() }
        ToolButton(icon: "trash", title: "Sil", tint: .red) { vm.deleteSelection() }
    }

    // MARK: Metin

    @ViewBuilder private func textTools(_ id: UUID) -> some View {
        let item = vm.textIndex(id).map { vm.project.texts[$0] }
        ToolButton(icon: "pencil", title: "Düzenle") { open(.text) }
        ToolButton(icon: "move.3d", title: "Dönüştür") { open(.transform) }
        ToolButton(icon: "arrow.right.to.line", title: "Başlangıç") { vm.setSelectedTextStartToPlayhead() }
        ToolButton(icon: "arrow.left.to.line", title: "Bitiş") { vm.setSelectedTextEndToPlayhead() }
        ToolButton(icon: "person.wave.2", title: "Seslendir") { open(.tts) }
        ToolButton(icon: "scissors", title: "Böl") { vm.splitAtPlayhead() }
        if item?.isCaption == true {
            ToolButton(icon: "checkmark.rectangle.stack", title: "Tümüne uygula") { vm.applyStyleToAllCaptions() }
            ToolButton(icon: "list.bullet.rectangle", title: "Liste") { open(.captions) }
        }
        ToolButton(icon: "plus.square.on.square", title: "Kopyala") { vm.duplicateSelection() }
        ToolButton(icon: "trash", title: "Sil", tint: .red) { vm.deleteSelection() }
    }

    // MARK: Ses

    @ViewBuilder private var audioTools: some View {
        ToolButton(icon: "scissors", title: "Böl") { vm.splitAtPlayhead() }
        ToolButton(icon: "speaker.wave.2", title: "Ses") { open(.volume) }
        ToolButton(icon: "speedometer", title: "Hız") { open(.speed) }
        ToolButton(icon: "waveform.circle", title: "Ses efekti") { open(.voiceFX) }
        ToolButton(icon: "metronome", title: "Vuruşlar") { open(.beats) }
        ToolButton(icon: "speaker.wave.1", title: "Konuşmada kıs") { Task { await vm.duckSelectedMusic() } }
        ToolButton(icon: "arrow.right.to.line", title: "Buraya taşı") {
            guard let i = vm.selectedAudioIndex else { return }
            let t = vm.currentTime
            vm.edit { $0.audios[i].start = t }
        }
        ToolButton(icon: "square.and.arrow.down", title: "Dosya kaydet") { exportAudio() }
        ToolButton(icon: "plus.square.on.square", title: "Kopyala") { vm.duplicateSelection() }
        ToolButton(icon: "trash", title: "Sil", tint: .red) { vm.deleteSelection() }
    }

    // MARK: Yardımcılar

    private func open(_ s: EditorSheet) {
        vm.pause()
        sheet = s
    }

    private func selectClipAtPlayhead() {
        guard let i = vm.project.clipIndex(at: vm.currentTime) else { return }
        vm.selection = .clip(vm.project.clips[i].id)
    }

    private func exportAudio() {
        Task {
            if let url = await vm.exportSelectedAudio() { share(url) }
        }
    }
}
