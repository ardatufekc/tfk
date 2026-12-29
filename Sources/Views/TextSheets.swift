import SwiftUI

// MARK: - Metin düzenleme

struct TextEditSheet: View {
    @ObservedObject var vm: EditorViewModel
    let openFontImporter: () -> Void

    enum Tab: String, CaseIterable, Identifiable {
        case style = "Stil", font = "Yazı tipi", preset = "Şablon", anim = "Animasyon"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .style
    @State private var fontCategory: FontCategory = .modern
    @State private var favTick = 0
    @FocusState private var focused: Bool

    private var index: Int? { vm.selectedTextIndex }

    var body: some View {
        if let i = index {
            let item = vm.binding({ p in i < p.texts.count ? p.texts[i] : TextItem(text: "", start: 0, end: 1) },
                                  { p, v in if i < p.texts.count { p.texts[i] = v } })
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    TextField("Metin yaz", text: item.text, axis: .vertical)
                        .lineLimit(1...4)
                        .font(.system(size: 17, weight: .semibold))
                        .focused($focused)
                        .padding(12)
                        .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 12))
                    Button {
                        focused = false
                        vm.endLive()
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .frame(width: 44, height: 44)
                            .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)

                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                ScrollView {
                    switch tab {
                    case .style: styleTab(item.style)
                    case .font: fontTab(item.style)
                    case .preset: presetTab(item)
                    case .anim: animTab(item)
                    }
                }
                if item.wrappedValue.isCaption {
                    Button("Bu stili tüm altyazılara uygula") { vm.applyStyleToAllCaptions() }
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.bottom, 8)
                }
            }
            .onAppear {
                if item.wrappedValue.text == "Metin" || item.wrappedValue.text == "Altyazı" { focused = true }
            }
        } else {
            Text("Metin seçili değil").foregroundStyle(.secondary).padding()
        }
    }

    // MARK: Stil

    @ViewBuilder private func styleTab(_ style: Binding<TextStyle>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            label("Renk")
            ColorSwatches(hex: Binding(get: { style.wrappedValue.colorHex }, set: { style.wrappedValue.colorHex = $0; vm.endLive() }))
                .padding(.horizontal, -18)
            SliderRow(title: "Boyut", value: style.size, range: 0.015...0.16, format: { String(format: "%.0f", $0 * 1000) },
                      onEnd: { vm.endLive() })
            SliderRow(title: "Opaklık", value: style.opacity, range: 0.1...1, format: { String(format: "%.0f%%", $0 * 100) },
                      onEnd: { vm.endLive() })

            HStack(spacing: 8) {
                ForEach(TextAlign.allCases) { a in
                    toggleChip(icon: a.icon, on: style.wrappedValue.align == a) { style.wrappedValue.align = a; vm.endLive() }
                }
                toggleChip(icon: "bold", on: style.wrappedValue.bold) { style.wrappedValue.bold.toggle(); vm.endLive() }
                toggleChip(icon: "italic", on: style.wrappedValue.italic) { style.wrappedValue.italic.toggle(); vm.endLive() }
                toggleChip(icon: "textformat.size.larger", on: style.wrappedValue.uppercase) { style.wrappedValue.uppercase.toggle(); vm.endLive() }
                toggleChip(icon: "shadow", on: style.wrappedValue.shadow) { style.wrappedValue.shadow.toggle(); vm.endLive() }
            }

            label("Kontur")
            ColorSwatches(hex: Binding(get: { style.wrappedValue.strokeHex }, set: {
                style.wrappedValue.strokeHex = $0
                if style.wrappedValue.strokeWidth == 0 { style.wrappedValue.strokeWidth = 0.3 }
                vm.endLive()
            }), allowNone: true, onNone: { style.wrappedValue.strokeWidth = 0; vm.endLive() })
                .padding(.horizontal, -18)
            SliderRow(title: "Kalınlık", value: style.strokeWidth, range: 0...1, format: { String(format: "%.0f", $0 * 100) },
                      onEnd: { vm.endLive() })

            label("Arka plan")
            ColorSwatches(hex: Binding(get: { style.wrappedValue.bgHex }, set: {
                style.wrappedValue.bgHex = $0
                if style.wrappedValue.bgOpacity == 0 { style.wrappedValue.bgOpacity = 0.8 }
                vm.endLive()
            }), allowNone: true, onNone: { style.wrappedValue.bgOpacity = 0; vm.endLive() })
                .padding(.horizontal, -18)
            SliderRow(title: "Kutu", value: style.bgOpacity, range: 0...1, format: { String(format: "%.0f%%", $0 * 100) },
                      onEnd: { vm.endLive() })

            label("Aralık")
            SliderRow(title: "Harf", value: style.letterSpacing, range: -0.1...0.5, format: { String(format: "%.0f", $0 * 100) },
                      onEnd: { vm.endLive() }, resetValue: 0)
            SliderRow(title: "Satır", value: style.lineSpacing, range: 0...1, format: { String(format: "%.0f", $0 * 100) },
                      onEnd: { vm.endLive() }, resetValue: 0)
        }
        .padding(18)
    }

    // MARK: Yazı tipi

    @ViewBuilder private func fontTab(_ style: Binding<TextStyle>) -> some View {
        VStack(spacing: 10) {
            Button(action: openFontImporter) {
                Label("Kendi fontunu yükle (.ttf / .otf)", systemImage: "square.and.arrow.down")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(FontCategory.allCases) { c in
                        Button(c.rawValue) { fontCategory = c }
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(fontCategory == c ? Theme.accent : Theme.panelHigh, in: Capsule())
                            .foregroundStyle(.white)
                            .buttonStyle(.plain)
                    }
                }
            }
            let list = FontLibrary.fonts(in: fontCategory)
            let favs = FontLibrary.favorites
            if list.isEmpty {
                Text(fontCategory == .favorites ? "Bir fonta basılı tutup favorilere ekleyebilirsin." : "Henüz font yüklemedin.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.vertical, 20)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                ForEach(list) { f in
                    Button {
                        style.wrappedValue.fontName = f.name
                        vm.endLive()
                    } label: {
                        Text(f.title)
                            .font(Font(FontLibrary.font(TextStyle(fontName: f.name, bold: style.wrappedValue.bold), size: 16) as CTFont))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .stroke(style.wrappedValue.fontName == f.name ? Theme.accent : .clear, lineWidth: 2))
                            .overlay(alignment: .topTrailing) {
                                if favs.contains(f.name) {
                                    Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(Theme.snap).padding(4)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            FontLibrary.toggleFavorite(f.name)
                            favTick += 1
                        } label: {
                            Label(favs.contains(f.name) ? "Favorilerden çıkar" : "Favorilere ekle", systemImage: "star")
                        }
                    }
                }
            }
            .id(favTick)
        }
        .padding(18)
    }

    // MARK: Şablon

    @ViewBuilder private func presetTab(_ item: Binding<TextItem>) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
            ForEach(TextPresets.all) { preset in
                Button {
                    var s = preset.style
                    if !preset.exactSize { s.size = item.wrappedValue.style.size }
                    item.wrappedValue.style = s
                    vm.endLive()
                } label: {
                    let sample = TextItem(text: "Aa", start: 0, end: 1, style: preset.style)
                    Image(uiImage: TextRenderer.image(for: sample, canvas: CGSize(width: 300, height: 300)))
                        .resizable()
                        .scaledToFit()
                        .frame(height: 40)
                        .frame(maxWidth: .infinity)
                        .frame(height: 64)
                        .background(Color(white: 0.3), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(alignment: .bottom) {
                            Text(preset.title).font(.system(size: 10, weight: .semibold)).padding(.bottom, 3)
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
    }

    // MARK: Animasyon

    @ViewBuilder private func animTab(_ item: Binding<TextItem>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if item.wrappedValue.isCaption {
                label("Altyazı görünümü")
                Picker("", selection: Binding(get: { item.wrappedValue.captionMode },
                                              set: { item.wrappedValue.captionMode = $0; vm.endLive() })) {
                    ForEach(CaptionMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if item.wrappedValue.captionMode == .highlight || item.wrappedValue.captionMode == .reveal {
                    label("Vurgu rengi")
                    ColorSwatches(hex: Binding(get: { item.wrappedValue.style.highlightHex },
                                               set: { item.wrappedValue.style.highlightHex = $0; vm.endLive() }))
                        .padding(.horizontal, -18)
                }
                Divider().padding(.vertical, 4)
            }
            label("Giriş")
            animRow(selection: Binding(get: { item.wrappedValue.animIn }, set: { item.wrappedValue.animIn = $0; vm.endLive() }),
                    options: TextAnimation.allCases)
            label("Çıkış")
            animRow(selection: Binding(get: { item.wrappedValue.animOut }, set: { item.wrappedValue.animOut = $0; vm.endLive() }),
                    options: TextAnimation.allCases.filter { $0 != .typewriter })
            SliderRow(title: "Süre", value: item.animDuration, range: 0.1...2, format: { String(format: "%.1fs", $0) },
                      onEnd: { vm.endLive() })
            Text("Ekranda süre: \(formatTime(item.wrappedValue.start)) – \(formatTime(item.wrappedValue.end))")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(18)
    }

    private func animRow(selection: Binding<TextAnimation>, options: [TextAnimation]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options) { a in
                    Button(a.title) { selection.wrappedValue = a }
                        .buttonStyle(.bordered)
                        .tint(selection.wrappedValue == a ? Theme.accent : .gray)
                        .font(.system(size: 13, weight: .semibold))
                }
            }
        }
    }

    private func label(_ s: String) -> some View {
        Text(s).font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
    }

    private func toggleChip(icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 40, height: 36)
                .background(on ? Theme.accent : Theme.panelHigh, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Altyazı listesi

struct CaptionListSheet: View {
    @ObservedObject var vm: EditorViewModel
    let openAuto: () -> Void

    var body: some View {
        let captions = vm.project.texts.enumerated().filter { $0.element.isCaption }.sorted { $0.element.start < $1.element.start }
        VStack(spacing: 0) {
            SheetHeader(title: "Altyazılar (\(captions.count))")
            HStack(spacing: 10) {
                Button { openAuto() } label: { Label("Otomatik oluştur", systemImage: "waveform.and.mic") }
                    .buttonStyle(.borderedProminent)
                Button { vm.addCaptionAtPlayhead() } label: { Label("Ekle", systemImage: "plus") }
                    .buttonStyle(.bordered)
                Spacer()
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 18)
            .padding(.bottom, 8)

            if captions.isEmpty {
                Spacer()
                Text("Henüz altyazı yok. Otomatik oluşturabilir ya da imleçten tek tek ekleyebilirsin.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(30)
                Spacer()
            } else {
                List {
                    ForEach(captions, id: \.element.id) { pair in
                        let i = pair.offset
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                vm.pause()
                                vm.seek(pair.element.start + 0.01)
                                vm.selection = .text(pair.element.id)
                            } label: {
                                Text(formatTime(pair.element.start))
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(Theme.caption)
                                    .frame(width: 48, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            TextField("", text: vm.binding({ p in i < p.texts.count ? p.texts[i].text : "" },
                                                           { p, v in if i < p.texts.count { p.texts[i].text = v } }),
                                      axis: .vertical)
                                .font(.system(size: 14))
                                .onSubmit { vm.endLive() }
                        }
                        .listRowBackground(Theme.panel)
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { captions[$0].element.id }
                        vm.edit { p in p.texts.removeAll { ids.contains($0.id) } }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                HStack {
                    Button(role: .destructive) {
                        vm.edit { $0.texts.removeAll { $0.isCaption } }
                    } label: { Label("Tümünü sil", systemImage: "trash") }
                    Spacer()
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(18)
            }
        }
    }
}

// MARK: - Otomatik altyazı

struct AutoCaptionSheet: View {
    @ObservedObject var vm: EditorViewModel
    @State private var language = "tr-TR"
    @State private var maxWords = 4
    @State private var styleChoice = 0
    @State private var running = false
    @State private var progress = 0.0
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            SheetHeader(title: "Otomatik altyazı")
            VStack(spacing: 14) {
                Picker("Dil", selection: $language) {
                    Text("Türkçe").tag("tr-TR")
                    Text("English").tag("en-US")
                    Text("Deutsch").tag("de-DE")
                    Text("العربية").tag("ar-SA")
                }
                .pickerStyle(.segmented)
                Stepper("Satır başına en fazla \(maxWords) kelime", value: $maxWords, in: 1...10)
                    .font(.system(size: 14, weight: .medium))
                HStack {
                    Text("Stil").font(.system(size: 14, weight: .medium))
                    Spacer()
                    Picker("", selection: $styleChoice) {
                        Text("Mevcut").tag(0)
                        Text("Hazır Font 1").tag(1)
                        Text("Varsayılan").tag(2)
                    }
                    .pickerStyle(.menu)
                }
                if running {
                    ProgressView(value: progress)
                    Text("Konuşma yazıya çevriliyor…").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Button {
                        Task { await run() }
                    } label: {
                        Text("Altyazı oluştur")
                            .font(.system(size: 16, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                Text(AutoCaptioner.usesNewEngine ? "Apple'ın yeni konuşma motoru telefonda çalışır; ilk kullanımda dil paketi bir kez indirilir. Mevcut altyazılar yenileriyle değiştirilir." : "Mevcut altyazılar yenileriyle değiştirilir.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 18)
            Spacer(minLength: 0)
        }
        .interactiveDismissDisabled(running)
    }

    private func run() async {
        guard await AutoCaptioner.authorize() else {
            message = "Konuşma tanıma izni yok. Ayarlar > ArdCut bölümünden izin verebilirsin."
            return
        }
        vm.pause()
        running = true
        progress = 0
        message = nil
        defer { running = false }
        if styleChoice == 1 { vm.edit { $0.captionStyle = TextPresets.hazirFont1 } }
        if styleChoice == 2 { vm.edit { $0.captionStyle = TextStyle.caption } }
        do {
            let items = try await AutoCaptioner.run(project: vm.project, localeID: language, maxWords: maxWords) { p in
                Task { @MainActor in progress = p }
            }
            if items.isEmpty {
                message = "Konuşma bulunamadı."
            } else {
                vm.replaceCaptions(items)
                dismiss()
            }
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: - Dışa aktarma

struct ExportSheet: View {
    @ObservedObject var vm: EditorViewModel
    @ObservedObject var exporter: ExportController
    let share: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let settings = vm.binding({ $0.export }, { $0.export = $1 })
        VStack(spacing: 18) {
            HStack {
                Text("Dışa aktar").font(.title3.bold())
                Spacer()
                if !isExporting {
                    Button { exporter.state = .idle; dismiss() } label: {
                        Image(systemName: "xmark").frame(width: 34, height: 34).background(Theme.panelHigh, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)

            switch exporter.state {
            case .idle:
                settingsView(settings)
            case .exporting(let p):
                VStack(spacing: 16) {
                    Spacer()
                    ZStack {
                        Circle().stroke(Theme.panelHigh, lineWidth: 10)
                        Circle().trim(from: 0, to: CGFloat(p)).stroke(Theme.accent, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text(String(format: "%.0f%%", p * 100)).font(.system(size: 30, weight: .bold).monospacedDigit())
                    }
                    .frame(width: 160, height: 160)
                    Text("\(Int(exporter.outputSize.width))×\(Int(exporter.outputSize.height)) işleniyor… Uygulamayı açık tut.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("İptal", role: .destructive) { exporter.cancel() }
                    Spacer()
                }
            case .done(let url):
                VStack(spacing: 16) {
                    Spacer()
                    Image(systemName: exporter.savedToPhotos ? "checkmark.circle.fill" : "film")
                        .font(.system(size: 60))
                        .foregroundStyle(Theme.accent)
                    Text(exporter.savedToPhotos ? "Galeriye kaydedildi" : "Video hazır")
                        .font(.title3.bold())
                    if exporter.photosDenied {
                        Text("Galeriye kaydetme izni yok. Paylaş ile dosyalara kaydedebilirsin.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    Button { share(url) } label: {
                        Label("Paylaş / Dosyalara kaydet", systemImage: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .background(Theme.panelHigh, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Button("Tamam") { exporter.state = .idle; dismiss() }
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                }
            case .failed(let msg):
                VStack(spacing: 14) {
                    Spacer()
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 44)).foregroundStyle(.yellow)
                    Text(msg).multilineTextAlignment(.center).padding(.horizontal, 30)
                    Button("Tekrar dene") { exporter.start(project: vm.project) }
                        .buttonStyle(.borderedProminent)
                    Spacer()
                }
            }
        }
    }

    private var isExporting: Bool {
        if case .exporting = exporter.state { return true }
        return false
    }

    @ViewBuilder private func settingsView(_ settings: Binding<ExportSettings>) -> some View {
        let size = vm.project.renderSize(settings.wrappedValue.resolution)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                group("Çözünürlük") {
                    Picker("", selection: Binding(get: { settings.wrappedValue.resolution },
                                                  set: { settings.wrappedValue.resolution = $0; vm.endLive() })) {
                        ForEach(ExportResolution.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text("Çıktı: \(Int(size.width))×\(Int(size.height))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                group("Kare hızı") {
                    Picker("", selection: Binding(get: { settings.wrappedValue.fps },
                                                  set: { settings.wrappedValue.fps = $0; vm.endLive() })) {
                        ForEach([24, 25, 30, 50, 60], id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                group("Kodek") {
                    Picker("", selection: Binding(get: { settings.wrappedValue.codec },
                                                  set: { settings.wrappedValue.codec = $0; vm.endLive() })) {
                        ForEach(ExportCodec.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text(settings.wrappedValue.codec == .hevc
                         ? "HEVC aynı kalitede daha küçük dosya üretir. Her yerde açılmayabilir."
                         : "H.264 her platformda sorunsuz açılır.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Text("Süre: \(formatTime(vm.project.duration))")
                    .font(.footnote).foregroundStyle(.secondary)

                Button {
                    vm.pause()
                    exporter.start(project: vm.project)
                } label: {
                    Text("Videoyu oluştur")
                        .font(.system(size: 17, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
            .padding(20)
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
            content()
        }
    }
}
