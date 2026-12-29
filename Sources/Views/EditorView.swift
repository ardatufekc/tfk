import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

enum EditorSheet: String, Identifiable {
    case speed, volume, adjust, filter, transform, blend, chroma, text, captions, autoCaption, canvas, export, transition, voiceover, cover, mask, crop, animation, effect, voiceFX, beats, tts, autoCut, styles
    var id: String { rawValue }
}

enum PickerMode {
    case main, layer, audioFromVideo
}

enum ImporterMode {
    case audio, font
}

enum Submenu {
    case audio, text, captions
}

struct EditorView: View {
    @StateObject private var vm: EditorViewModel
    @Environment(\.dismiss) private var dismiss

    init(projectID: UUID) {
        _vm = StateObject(wrappedValue: EditorViewModel(projectID: projectID))
    }

    @StateObject private var thumbs = ThumbnailStore()
    @StateObject private var exporter = ExportController()

    @State private var sheet: EditorSheet?
    @State private var submenu: Submenu?
    @State private var showPicker = false
    @State private var pickerMode: PickerMode = .main
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showImporter = false
    @State private var importerMode: ImporterMode = .audio
    @State private var shareURL: URL?
    @State private var savingTemplate = false
    @State private var templateName = ""

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                PreviewView(vm: vm)
                if vm.project.clips.isEmpty { emptyState }
            }
            .frame(maxHeight: .infinity)
            transportBar
            CutMarksBar(vm: vm, openSheet: { sheet = .autoCut })
            TimelineView(vm: vm, thumbs: thumbs,
                         onAddClip: { openPicker(.main) },
                         onTransition: { sheet = .transition })
                .frame(height: timelineHeight)
            EditorToolbar(vm: vm, submenu: $submenu, sheet: $sheet,
                          openPicker: openPicker, openImporter: openImporter, share: { shareURL = $0 })
        }
        .background(Theme.bg.ignoresSafeArea())
        .overlay(alignment: .top) { toastView }
        .overlay { busyOverlay }
        .photosPicker(isPresented: $showPicker, selection: $pickerItems,
                      maxSelectionCount: pickerMode == .audioFromVideo ? 1 : 30,
                      matching: pickerFilter,
                      preferredItemEncoding: .current)
        .onChange(of: pickerItems) { items in
            guard !items.isEmpty else { return }
            let mode = pickerMode
            pickerItems = []
            Task {
                switch mode {
                case .main: await vm.importMedia(items, asLayer: false)
                case .layer: await vm.importMedia(items, asLayer: true)
                case .audioFromVideo: if let first = items.first { await vm.importAudio(fromVideo: first) }
                }
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: importerMode == .font ? [.font] : [.audio, .mp3, .mpeg4Audio, .wav, .aiff, .movie],
                      allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            switch importerMode {
            case .audio: Task { await vm.importAudio(fromFile: url) }
            case .font:
                if let name = vm.importFont(url), let i = vm.selectedTextIndex {
                    vm.edit { $0.texts[i].style.fontName = name }
                }
            }
        }
        .sheet(item: $sheet, onDismiss: { vm.endLive() }) { s in
            sheetView(s)
                .presentationDragIndicator(.visible)
        }
        .sheet(item: Binding(get: { shareURL.map { ShareItem(url: $0) } }, set: { shareURL = $0?.url })) { item in
            ActivityView(items: [item.url])
        }
        .alert("Bir sorun oluştu", isPresented: Binding(get: { vm.errorMessage != nil }, set: { if !$0 { vm.errorMessage = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(vm.errorMessage ?? "")
        }
        .onChange(of: sheet) { s in
            vm.coverEditing = (s == .cover)
        }
        .alert("Şablon olarak kaydet", isPresented: $savingTemplate) {
            TextField("Şablon adı", text: $templateName)
            Button("Kaydet") {
                TemplateLibrary.shared.saveUserTemplate(from: vm.project, title: templateName.isEmpty ? "Şablonum" : templateName)
                vm.flash("Şablonlarım bölümüne kaydedildi")
            }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Kurgu yapısı (süreler, geçişler, efektler, yazılar) kaydedilir; medya kaydedilmez.")
        }
    }

    private var pickerFilter: PHPickerFilter {
        if pickerMode == .audioFromVideo { return PHPickerFilter.videos }
        return PHPickerFilter.any(of: [PHPickerFilter.videos, PHPickerFilter.images])
    }

    private var timelineHeight: CGFloat {
        let lanes = TimelineLayout.lanes(vm.project)
        let h = 30 + 54 + CGFloat(lanes.count) * 32 + 12
        return min(max(h, 150), 300)
    }

    // MARK: Üst çubuk

    private var topBar: some View {
        HStack(spacing: 14) {
            Button {
                vm.close()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .bold))
                    .frame(width: 32, height: 32)
            }
            Menu {
                Button { sheet = .cover } label: { Label("Kapak seç", systemImage: "photo.on.rectangle") }
                Button { sheet = .canvas } label: { Label("Format ve arka plan", systemImage: "aspectratio") }
                Button {
                    templateName = ProjectStore.meta(vm.projectID)?.name ?? "Şablonum"
                    savingTemplate = true
                } label: { Label("Şablon olarak kaydet", systemImage: "square.stack.3d.up") }
            } label: {
                Image("Wordmark")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 20)
            }
            Spacer()
            Button { vm.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!vm.canUndo)
            Button { vm.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!vm.canRedo)
            Button {
                vm.pause()
                sheet = .export
            } label: {
                Text("Dışa aktar")
                    .font(.system(size: 14, weight: .bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Theme.gradient, in: Capsule())
                    .foregroundStyle(.white)
            }
            .disabled(vm.project.clips.isEmpty)
        }
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var transportBar: some View {
        HStack(spacing: 16) {
            Text("\(formatTime(vm.currentTime)) / \(formatTime(vm.project.duration))")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Button { vm.step(frames: -1) } label: { Image(systemName: "backward.frame.fill") }
            Button { vm.togglePlay() } label: {
                Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 22))
                    .frame(width: 44, height: 36)
            }
            Button { vm.step(frames: 1) } label: { Image(systemName: "forward.frame.fill") }
            Spacer()
            Button { vm.snapEnabled.toggle(); vm.flash(vm.snapEnabled ? "Mıknatıs açık" : "Mıknatıs kapalı") } label: {
                Image(systemName: "arrow.right.and.line.vertical.and.arrow.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(vm.snapEnabled ? Theme.snap : Color.gray)
            }
            if vm.supportsKeyframes {
                Button { vm.toggleKeyframe() } label: {
                    Image(systemName: vm.hasKeyframeAtPlayhead ? "diamond.fill" : "plus.diamond")
                        .font(.system(size: 19))
                        .foregroundStyle(vm.hasKeyframeAtPlayhead ? Theme.accent : .white)
                }
                .contextMenu {
                    Button(role: .destructive) { vm.clearKeyframes() } label: { Label("Tüm keyframe'leri sil", systemImage: "trash") }
                }
            } else {
                Color.clear.frame(width: 20)
            }
        }
        .font(.system(size: 15))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 40)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Button { openPicker(.main) } label: {
                VStack(spacing: 10) {
                    Image(systemName: "plus")
                        .font(.system(size: 30, weight: .bold))
                        .frame(width: 72, height: 72)
                        .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 20))
                    Text("Video veya fotoğraf ekle")
                        .font(.system(size: 16, weight: .semibold))
                }
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            Text("Birden fazla seçebilirsin. Sıraları zaman çizelgesinde değiştirebilirsin.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
    }

    @ViewBuilder private var toastView: some View {
        if let t = vm.toast {
            Text(t)
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, 56)
                .transition(.opacity)
        }
    }

    @ViewBuilder private var busyOverlay: some View {
        if let msg = vm.busyMessage {
            ZStack {
                Color.black.opacity(0.45).ignoresSafeArea()
                VStack(spacing: 12) {
                    if let p = vm.busyProgress, p > 0.01 {
                        ProgressView(value: p).frame(width: 160)
                    } else {
                        ProgressView()
                    }
                    Text(msg).font(.subheadline)
                }
                .padding(24)
                .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    // MARK: Yardımcılar

    private func openPicker(_ mode: PickerMode) {
        vm.pause()
        pickerMode = mode
        showPicker = true
    }

    private func openImporter(_ mode: ImporterMode) {
        vm.pause()
        importerMode = mode
        showImporter = true
    }

    @ViewBuilder private func sheetView(_ s: EditorSheet) -> some View {
        switch s {
        case .speed: SpeedSheet(vm: vm).presentationDetents([.height(vm.selectedClipIndex != nil ? 350 : 250)])
        case .mask: MaskSheet(vm: vm).presentationDetents([.height(420), .large])
        case .crop: CropSheet(vm: vm).presentationDetents([.height(340)])
        case .animation: ClipAnimationSheet(vm: vm).presentationDetents([.height(380), .large])
        case .effect: EffectSheet(vm: vm).presentationDetents([.medium, .large])
        case .voiceFX: VoiceEffectSheet(vm: vm).presentationDetents([.medium])
        case .beats: BeatSheet(vm: vm).presentationDetents([.height(320)])
        case .tts: TTSSheet(vm: vm).presentationDetents([.height(380)])
        case .autoCut: AutoCutSheet(vm: vm).presentationDetents([.medium, .large])
        case .styles: StyleSheet(vm: vm).presentationDetents([.medium, .large])
        case .volume: VolumeSheet(vm: vm).presentationDetents([.height(330)])
        case .adjust: AdjustSheet(vm: vm).presentationDetents([.height(340), .large])
        case .filter: FilterSheet(vm: vm).presentationDetents([.height(330), .medium])
        case .transform: TransformSheet(vm: vm).presentationDetents([.height(380)])
        case .blend: BlendSheet(vm: vm).presentationDetents([.height(260)])
        case .chroma: ChromaSheet(vm: vm, startEyedropper: { sheet = nil; vm.pause(); vm.eyedropperActive = true })
            .presentationDetents([.height(360)])
        case .text: TextEditSheet(vm: vm, openFontImporter: { sheet = nil; openImporter(.font) })
            .presentationDetents([.height(380), .large])
        case .captions: CaptionListSheet(vm: vm, openAuto: { sheet = .autoCaption }).presentationDetents([.medium, .large])
        case .autoCaption: AutoCaptionSheet(vm: vm).presentationDetents([.height(380)])
        case .canvas: CanvasSheet(vm: vm).presentationDetents([.height(560), .large])
        case .export: ExportSheet(vm: vm, exporter: exporter, share: { url in sheet = nil; shareURL = url })
            .presentationDetents([.large]).interactiveDismissDisabled(isExporting)
        case .transition: TransitionSheet(vm: vm).presentationDetents([.medium, .large])
        case .cover: CoverSheet(vm: vm).presentationDetents([.height(330)])
        case .voiceover: VoiceoverSheet(vm: vm).presentationDetents([.height(300)]).interactiveDismissDisabled(true)
        }
    }

    private var isExporting: Bool {
        if case .exporting = exporter.state { return true }
        return false
    }
}

struct ShareItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
