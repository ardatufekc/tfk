import SwiftUI

enum TimelineLane {
    case layers([UUID])
    case texts([UUID])
    case captions([UUID])
    case audios([UUID])
}

enum TimelineLayout {
    static let rulerH: CGFloat = 24
    static let mainH: CGFloat = 54
    static let laneH: CGFloat = 28

    static func lanes(_ p: EditorProject) -> [TimelineLane] {
        var result: [TimelineLane] = []
        let layerLanes = packLanes(p.layers.map { (id: $0.id, start: $0.start, end: $0.end) })
        result += layerLanes.prefix(3).map { .layers($0) }
        if layerLanes.count > 3 { appendOverflow(&result, layerLanes.dropFirst(3).flatMap { $0 }) { .layers($0) } }

        let textLanes = packLanes(p.texts.filter { !$0.isCaption }.map { (id: $0.id, start: $0.start, end: $0.end) })
        result += textLanes.prefix(2).map { .texts($0) }
        if textLanes.count > 2 { appendOverflow(&result, textLanes.dropFirst(2).flatMap { $0 }) { .texts($0) } }

        let caps = p.texts.filter { $0.isCaption }.map(\.id)
        if !caps.isEmpty { result.append(.captions(caps)) }

        let audioLanes = packLanes(p.audios.map { (id: $0.id, start: $0.start, end: $0.end) })
        result += audioLanes.prefix(3).map { .audios($0) }
        if audioLanes.count > 3 { appendOverflow(&result, audioLanes.dropFirst(3).flatMap { $0 }) { .audios($0) } }
        return result
    }

    private static func appendOverflow(_ result: inout [TimelineLane], _ ids: [UUID], _ make: ([UUID]) -> TimelineLane) {
        // Fazlası son satıra eklenir
        guard let last = result.last else { result.append(make(ids)); return }
        switch last {
        case .layers(let a): result[result.count - 1] = .layers(a + ids)
        case .texts(let a): result[result.count - 1] = .texts(a + ids)
        case .audios(let a): result[result.count - 1] = .audios(a + ids)
        case .captions(let a): result[result.count - 1] = .captions(a + ids)
        }
    }
}

struct TimelineView: View {
    @ObservedObject var vm: EditorViewModel
    @ObservedObject var thumbs: ThumbnailStore
    let onAddClip: () -> Void
    let onTransition: () -> Void

    @State private var scrubStart: Double?
    @State private var pinchBase: Double?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let center = width / 2
            let pps = vm.pps
            let originX = center - CGFloat(vm.currentTime * pps)
            let half = Double(center) / pps
            let visible = (vm.currentTime - half - 2)...(vm.currentTime + half + 2)

            ZStack(alignment: .topLeading) {
                Theme.panel
                    .contentShape(Rectangle())
                    .onTapGesture { vm.selection = .none }

                RulerView(originX: originX, pps: pps, duration: vm.project.duration, width: width)
                    .frame(height: TimelineLayout.rulerH)

                VStack(alignment: .leading, spacing: 4) {
                    mainRow(originX: originX, pps: pps, width: width, visible: visible)
                    ForEach(Array(TimelineLayout.lanes(vm.project).enumerated()), id: \.offset) { _, lane in
                        laneRow(lane, originX: originX, pps: pps, width: width, visible: visible)
                    }
                }
                .padding(.top, TimelineLayout.rulerH + 4)

                if let snap = vm.snapIndicator {
                    Rectangle()
                        .fill(Theme.snap)
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                        .offset(x: originX + CGFloat(snap * pps))
                        .allowsHitTesting(false)
                }

                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2)
                    .frame(maxHeight: .infinity)
                    .offset(x: center - 1)
                    .allowsHitTesting(false)
                    .shadow(color: .black.opacity(0.6), radius: 2)
            }
            .clipped()
            .gesture(scrubGesture(pps: pps))
            .simultaneousGesture(pinchGesture())
        }
    }

    // MARK: Hareketler

    private func scrubGesture(pps: Double) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { g in
                if scrubStart == nil {
                    scrubStart = vm.currentTime
                    vm.pause()
                    vm.isScrubbing = true
                }
                guard let s = scrubStart else { return }
                vm.scrub(to: s - Double(g.translation.width) / pps)
            }
            .onEnded { _ in
                scrubStart = nil
                vm.isScrubbing = false
            }
    }

    private func pinchGesture() -> some Gesture {
        MagnificationGesture()
            .onChanged { v in
                if pinchBase == nil { pinchBase = vm.pps }
                vm.pps = clamp((pinchBase ?? 50) * Double(v), 6, 600)
            }
            .onEnded { _ in pinchBase = nil }
    }

    // MARK: Ana iz

    @ViewBuilder
    private func mainRow(originX: CGFloat, pps: Double, width: CGFloat, visible: ClosedRange<Double>) -> some View {
        let p = vm.project
        let starts = p.clipStarts
        ZStack(alignment: .topLeading) {
            ForEach(Array(p.clips.enumerated()), id: \.element.id) { i, clip in
                let s = starts[i]
                if s <= visible.upperBound && s + clip.duration >= visible.lowerBound {
                    ClipBlock(vm: vm, thumbs: thumbs, clip: clip, index: i, start: s, pps: pps, visible: visible)
                        .frame(width: max(4, CGFloat(clip.duration * pps)), height: TimelineLayout.mainH)
                        .offset(x: originX + CGFloat(s * pps))
                }
            }
            // Geçiş düğmeleri
            ForEach(Array(p.clips.enumerated()), id: \.element.id) { i, clip in
                if i < p.clips.count - 1 {
                    let edge = starts[i + 1] + p.transitionDuration(after: i) / 2
                    if visible.contains(edge) {
                        Button {
                            vm.pause()
                            vm.selection = .transition(clip.id)
                            onTransition()
                        } label: {
                            Image(systemName: clip.transition.kind == .none ? "square.split.2x1" : "square.on.square.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(clip.transition.kind == .none ? Color.black : Color.white)
                                .frame(width: 22, height: 22)
                                .background(clip.transition.kind == .none ? Color.white : Theme.accent,
                                            in: RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                        .offset(x: originX + CGFloat(edge * pps) - 11, y: TimelineLayout.mainH / 2 - 11)
                    }
                }
            }
            // Oto kesim işaretleri (dokun: aç / kapat)
            ForEach(vm.cutMarks.filter { $0.end >= visible.lowerBound && $0.start <= visible.upperBound }) { m in
                let color = CutMarkStyle.color(m.kind)
                RoundedRectangle(cornerRadius: 3)
                    .fill(m.enabled ? color.opacity(0.55) : Color.black.opacity(0.25))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(m.enabled ? color : Color.white.opacity(0.5),
                                                                       style: StrokeStyle(lineWidth: 1.5, dash: m.enabled ? [] : [3, 2])))
                    .overlay(alignment: .top) {
                        if CGFloat(m.duration * pps) > 14 {
                            Image(systemName: m.enabled ? "scissors" : "xmark")
                                .font(.system(size: 9, weight: .bold)).foregroundStyle(.white).padding(.top, 3)
                        }
                    }
                    .frame(width: max(5, CGFloat(m.duration * pps)), height: TimelineLayout.mainH)
                    .contentShape(Rectangle())
                    .onTapGesture { vm.toggleCutMark(m.id) }
                    .offset(x: originX + CGFloat(m.start * pps))
            }
            // Klip ekle
            Button(action: onAddClip) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 40, height: 40)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .offset(x: max(originX + CGFloat(p.duration * pps) + 10, width / 2 + 10), y: (TimelineLayout.mainH - 40) / 2)
        }
        .frame(width: width, height: TimelineLayout.mainH, alignment: .topLeading)
    }

    // MARK: Diğer satırlar

    @ViewBuilder
    private func laneRow(_ lane: TimelineLane, originX: CGFloat, pps: Double, width: CGFloat, visible: ClosedRange<Double>) -> some View {
        ZStack(alignment: .topLeading) {
            switch lane {
            case .layers(let ids):
                ForEach(vm.project.layers.filter { ids.contains($0.id) }) { l in
                    if l.start <= visible.upperBound && l.end >= visible.lowerBound {
                        ItemBlock(vm: vm, target: .layer(l.id), title: l.kind == .video ? "Video katmanı" : "Fotoğraf",
                                  icon: l.kind == .video ? "rectangle.stack.fill" : "photo.fill", color: Theme.layer,
                                  start: l.start, duration: l.duration, pps: pps,
                                  thumb: thumbs.image(l.fileName, at: l.inPoint))
                            .onAppear { thumbs.request(l.fileName, kind: l.kind, duration: l.sourceDuration) }
                            .offset(x: originX + CGFloat(l.start * pps))
                    }
                }
            case .texts(let ids), .captions(let ids):
                ForEach(vm.project.texts.filter { ids.contains($0.id) }) { x in
                    if x.start <= visible.upperBound && x.end >= visible.lowerBound {
                        ItemBlock(vm: vm, target: .text(x.id), title: x.text, icon: x.isCaption ? "captions.bubble.fill" : "textformat",
                                  color: x.isCaption ? Theme.caption : Theme.text,
                                  start: x.start, duration: x.duration, pps: pps, thumb: nil)
                            .offset(x: originX + CGFloat(x.start * pps))
                    }
                }
            case .audios(let ids):
                ForEach(vm.project.audios.filter { ids.contains($0.id) }) { a in
                    if a.start <= visible.upperBound && a.end >= visible.lowerBound {
                        ItemBlock(vm: vm, target: .audio(a.id), title: a.effectName.isEmpty ? a.title : "\(a.title) · \(a.effectName)",
                                  icon: a.kind.icon,
                                  color: a.kind == .voiceover ? Theme.voice : Theme.audio,
                                  start: a.start, duration: a.duration, pps: pps, thumb: nil, muted: a.muted,
                                  beats: a.timelineBeats.map { $0 - a.start })
                            .offset(x: originX + CGFloat(a.start * pps))
                    }
                }
            }
        }
        .frame(width: width, height: TimelineLayout.laneH, alignment: .topLeading)
    }
}

// MARK: - Cetvel

struct RulerView: View {
    let originX: CGFloat
    let pps: Double
    let duration: Double
    let width: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let steps: [Double] = [0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120]
            let step = steps.first { $0 * pps >= 70 } ?? 300
            let first = max(0, floor(Double(-originX) / pps / step) * step)
            var t = first
            while t <= duration + step {
                let x = originX + CGFloat(t * pps)
                if x > size.width + 40 { break }
                if x >= -40 {
                    ctx.fill(Path(CGRect(x: x, y: size.height - 7, width: 1, height: 7)), with: .color(.white.opacity(0.45)))
                    let half = x + CGFloat(step * pps / 2)
                    ctx.fill(Path(CGRect(x: half, y: size.height - 4, width: 1, height: 4)), with: .color(.white.opacity(0.25)))
                    let label = step < 1 ? String(format: "%.2fs", t) : formatClock(t)
                    ctx.draw(Text(label).font(.system(size: 9, weight: .medium).monospacedDigit()).foregroundColor(.white.opacity(0.55)),
                             at: CGPoint(x: x + 2, y: 8), anchor: .leading)
                }
                t += step
            }
        }
        .allowsHitTesting(false)
    }

    private func formatClock(_ t: Double) -> String {
        let s = Int(t.rounded())
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

// MARK: - Ana klip bloğu

struct ClipBlock: View {
    @ObservedObject var vm: EditorViewModel
    @ObservedObject var thumbs: ThumbnailStore
    let clip: Clip
    let index: Int
    let start: Double
    let pps: Double
    let visible: ClosedRange<Double>

    private var selected: Bool { vm.selection == .clip(clip.id) }

    var body: some View {
        let width = CGFloat(clip.duration * pps)
        let tileW: CGFloat = 42
        let n = max(1, Int(ceil(width / tileW)))
        let visStart = (visible.lowerBound - start) * pps
        let visEnd = (visible.upperBound - start) * pps
        let j0 = max(0, Int(floor(visStart / Double(tileW))))
        let j1 = min(n, Int(ceil(visEnd / Double(tileW))))

        ZStack(alignment: .topLeading) {
            Theme.clip
            if j1 > j0 {
                ForEach(j0..<j1, id: \.self) { j in
                    let localT = Double(CGFloat(j) * tileW) / pps
                    let srcT = clip.kind == .video ? clip.start + localT * clip.speed : 0
                    if let img = thumbs.image(clip.fileName, at: srcT) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: tileW, height: TimelineLayout.mainH)
                            .clipped()
                            .offset(x: CGFloat(j) * tileW)
                    }
                }
            }
            HStack(spacing: 4) {
                if abs(clip.speed - 1) > 0.01 {
                    badge(String(format: "%.2gx", clip.speed), icon: "speedometer")
                }
                if clip.muted || clip.volume < 0.01 { badge(nil, icon: "speaker.slash.fill") }
                if clip.filter != .none || !clip.adjust.isIdentity { badge(nil, icon: "camera.filters") }
            }
            .padding(4)

            if selected {
                keyframeMarks
            }
        }
        .frame(width: width, height: TimelineLayout.mainH, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(selected ? Color.white : Color.black.opacity(0.6), lineWidth: selected ? 2 : 1)
        )
        .overlay(alignment: .leading) { if selected { handle(.left) } }
        .overlay(alignment: .trailing) { if selected { handle(.right) } }
        .onTapGesture { vm.select(selected ? .none : .clip(clip.id)) }
        .onAppear { thumbs.request(clip.fileName, kind: clip.kind, duration: clip.sourceDuration) }
    }

    private var keyframeMarks: some View {
        ZStack(alignment: .topLeading) {
            ForEach(vm.keyframeTimes, id: \.self) { t in
                Image(systemName: "diamond.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.accent)
                    .offset(x: CGFloat((t - start) * pps) - 4.5, y: TimelineLayout.mainH - 12)
            }
        }
        .allowsHitTesting(false)
    }

    private func badge(_ text: String?, icon: String) -> some View {
        HStack(spacing: 2) {
            Image(systemName: icon)
            if let text { Text(text) }
        }
        .font(.system(size: 9, weight: .bold))
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
    }

    private func handle(_ edge: DragEdge) -> some View {
        TrimHandle(height: TimelineLayout.mainH, edge: edge) { d in
            vm.drag(.clip(clip.id), edge: edge, delta: d / pps)
        } onBegin: {
            vm.beginDrag()
        } onEnd: {
            vm.endLive()
        }
    }
}

// MARK: - Katman / metin / ses bloğu

struct ItemBlock: View {
    @ObservedObject var vm: EditorViewModel
    let target: Selection
    let title: String
    let icon: String
    let color: Color
    let start: Double
    let duration: Double
    let pps: Double
    let thumb: UIImage?
    var muted = false
    var beats: [Double] = []

    @State private var moving = false

    private var selected: Bool { vm.selection == target }

    var body: some View {
        let width = max(6, CGFloat(duration * pps))
        HStack(spacing: 4) {
            if let thumb {
                Image(uiImage: thumb).resizable().scaledToFill().frame(width: 24, height: 24).clipShape(RoundedRectangle(cornerRadius: 3))
            } else {
                Image(systemName: muted ? "speaker.slash.fill" : icon).font(.system(size: 10, weight: .bold))
            }
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, selected ? 16 : 6)
        .foregroundStyle(.black.opacity(0.85))
        .frame(width: width, height: TimelineLayout.laneH, alignment: .leading)
        .background(color.opacity(muted ? 0.45 : 0.9), in: RoundedRectangle(cornerRadius: 5))
        .overlay(alignment: .topLeading) {
            if selected {
                ZStack(alignment: .topLeading) {
                    ForEach(vm.keyframeTimes, id: \.self) { t in
                        Image(systemName: "diamond.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(.white)
                            .offset(x: CGFloat((t - start) * pps) - 4, y: TimelineLayout.laneH - 10)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if !beats.isEmpty {
                ZStack(alignment: .bottomLeading) {
                    ForEach(beats.filter { $0 >= 0 && $0 <= duration }, id: \.self) { b in
                        Circle().fill(Color.white).frame(width: 4, height: 4)
                            .offset(x: CGFloat(b * pps) - 2, y: -3)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white, lineWidth: selected ? 2 : 0))
        .overlay(alignment: .leading) { if selected { handle(.left) } }
        .overlay(alignment: .trailing) { if selected { handle(.right) } }
        .onTapGesture { vm.select(selected ? .none : target) }
        .gesture(selected ? moveGesture : nil)
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { g in
                if !moving { moving = true; vm.beginDrag() }
                vm.drag(target, edge: .move, delta: Double(g.translation.width) / pps)
            }
            .onEnded { _ in
                moving = false
                vm.endLive()
            }
    }

    private func handle(_ edge: DragEdge) -> some View {
        TrimHandle(height: TimelineLayout.laneH, edge: edge) { d in
            vm.drag(target, edge: edge, delta: d / pps)
        } onBegin: {
            vm.beginDrag()
        } onEnd: {
            vm.endLive()
        }
    }
}

struct TrimHandle: View {
    let height: CGFloat
    let edge: DragEdge
    let onChange: (Double) -> Void
    let onBegin: () -> Void
    let onEnd: () -> Void
    @State private var active = false

    var body: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(Color.white)
            .frame(width: 14, height: height)
            .overlay(
                Image(systemName: edge == .left ? "chevron.compact.left" : "chevron.compact.right")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(.black)
            )
            .contentShape(Rectangle().inset(by: -8))
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { g in
                        if !active { active = true; onBegin() }
                        onChange(Double(g.translation.width))
                    }
                    .onEnded { _ in
                        active = false
                        onEnd()
                    }
            )
    }
}
