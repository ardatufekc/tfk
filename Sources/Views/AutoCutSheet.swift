import SwiftUI

enum CutMarkStyle {
    static func color(_ k: CutKind) -> Color {
        switch k {
        case .silence: return Color(red: 1.0, green: 0.27, blue: 0.27)
        case .breath: return Color(red: 0.35, green: 0.8, blue: 1.0)
        case .filler: return Color(red: 1.0, green: 0.75, blue: 0.2)
        case .fillerWord: return Color(red: 0.75, green: 0.5, blue: 1.0)
        }
    }
}

private func secs(_ v: Double) -> String { String(format: "%.2f sn", v) }
private func pctS(_ v: Double) -> String { String(format: "%.0f%%", v * 100) }

/// Oto kesim: önce analiz eder, kesilecek yerleri işaretler; ne kesileceğine sen karar verirsin
struct AutoCutSheet: View {
    @ObservedObject var vm: EditorViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Oto kesim")
            if vm.cutMarks.isEmpty { settings } else { review }
        }
    }

    // MARK: Ayarlar + analiz

    private var settings: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text("Önce videoyu dinler ve kesilebilecek yerleri işaretler. Hiçbir şey sen \"Uygula\" demeden kesilmez.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                SliderRow(title: "En kısa sessizlik", value: $vm.cutSettings.minSilence, range: 0.2...1.5, format: secs, resetValue: 0.45)
                SliderRow(title: "Kelime payı", value: $vm.cutSettings.padding, range: 0.03...0.3, format: secs, resetValue: 0.1)
                SliderRow(title: "Hassasiyet", value: $vm.cutSettings.sensitivity, range: 0...1, format: pctS, resetValue: 0.5)
                Toggle("\"Iı, ee\" ve dolgu kelimelerini bul", isOn: $vm.cutSettings.detectFillers)
                    .font(.system(size: 14))
                HStack {
                    Text("Nefesler").font(.system(size: 14))
                    Spacer()
                    Picker("", selection: $vm.cutSettings.breathMode) {
                        Text("Kes").tag(0)
                        Text("Sesini kıs").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
                Toggle("Kesimlerde hafif zoom (jump cut gizle)", isOn: $vm.cutSettings.zoomOnCuts)
                    .font(.system(size: 14))
                if vm.cutSettings.zoomOnCuts {
                    SliderRow(title: "Zoom", value: $vm.cutSettings.zoomAmount, range: 0.03...0.15, format: pctS, resetValue: 0.08)
                }
                Button {
                    Task { await vm.analyzeCuts() }
                } label: {
                    Label("Analiz et", systemImage: "waveform.badge.magnifyingglass")
                        .font(.system(size: 16, weight: .bold))
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(vm.project.clips.isEmpty)
            }
            .padding(18)
        }
    }

    // MARK: İnceleme

    private var review: some View {
        VStack(spacing: 10) {
            VStack(spacing: 6) {
                ForEach(CutKind.allCases) { k in
                    let c = vm.cutCount(k)
                    if c.all > 0 {
                        HStack(spacing: 10) {
                            Image(systemName: k.icon).foregroundStyle(CutMarkStyle.color(k)).frame(width: 22)
                            Text(k == .breath && vm.cutSettings.breathMode == 1 ? "Nefes (kısılacak)" : k.title)
                                .font(.system(size: 14, weight: .semibold))
                            Text("\(c.on)/\(c.all)").font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                            Spacer()
                            Toggle("", isOn: Binding(get: { c.on > 0 }, set: { vm.setCutKind(k, enabled: $0) })).labelsHidden()
                        }
                    }
                }
            }
            .padding(.horizontal, 18)

            List {
                ForEach(vm.cutMarks) { m in
                    HStack(spacing: 10) {
                        Circle().fill(CutMarkStyle.color(m.kind)).frame(width: 8, height: 8)
                        Button {
                            vm.seek(max(0, m.start - 0.6))
                            vm.play()
                        } label: {
                            Image(systemName: "play.circle.fill").font(.system(size: 20))
                        }
                        .buttonStyle(.plain)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(formatTime(m.start) + (m.label.isEmpty ? "" : "  ·  \(m.label)"))
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                            Text(m.kind.title + " · " + String(format: "%.2f sn", m.duration))
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(get: { m.enabled }, set: { _ in vm.toggleCutMark(m.id) })).labelsHidden()
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)

            Text(String(format: "Seçilenler uygulanınca video %.1f sn kısalacak. Kapatıp timeline'daki işaretlere dokunarak da seçebilirsin.", vm.cutTotal))
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 18)
            HStack(spacing: 10) {
                Button("Temizle") { vm.clearCuts() }
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 12))
                Button("Yeniden analiz") { Task { await vm.analyzeCuts() } }
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(Theme.panelHigh, in: RoundedRectangle(cornerRadius: 12))
                Button {
                    vm.applyCuts()
                    dismiss()
                } label: {
                    Text("Uygula").font(.system(size: 15, weight: .bold))
                        .frame(maxWidth: .infinity).padding(.vertical, 11)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.bottom, 10)
        }
    }
}

/// Timeline'ın üstünde: işaret varken uygulama çubuğu
struct CutMarksBar: View {
    @ObservedObject var vm: EditorViewModel
    let openSheet: () -> Void

    var body: some View {
        if !vm.cutMarks.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "scissors").foregroundStyle(CutMarkStyle.color(.silence))
                Text("\(vm.cutMarks.filter(\.enabled).count) kesim seçili · " + String(format: "%.1f sn", vm.cutTotal))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                Spacer()
                Button("Liste", action: openSheet).font(.system(size: 13, weight: .semibold))
                Button("Uygula") { vm.applyCuts() }
                    .font(.system(size: 13, weight: .bold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Theme.accent, in: Capsule())
                Button { vm.clearCuts() } label: { Image(systemName: "xmark") }
                    .font(.system(size: 13, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(Theme.panelHigh)
        }
    }
}
