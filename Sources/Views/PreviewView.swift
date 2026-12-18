import SwiftUI
import AVFoundation

final class PlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        v.backgroundColor = .black
        return v
    }

    func updateUIView(_ uiView: PlayerUIView, context: Context) {}
}

/// Önizleme: videoyu gösterir, seçili öğeyi parmakla taşıma / büyütme / döndürme
struct PreviewView: View {
    @ObservedObject var vm: EditorViewModel
    @State private var origin: Transform2D?
    @State private var pinch: CGFloat = 1
    @State private var turn: Double = 0
    @State private var drag: CGSize = .zero
    @State private var snapX = false
    @State private var snapY = false

    var body: some View {
        GeometryReader { geo in
            let ratio = vm.project.canvasRatio
            let maxW = geo.size.width - 24
            let maxH = geo.size.height - 12
            let w = min(maxW, maxH * ratio)
            let h = w / ratio
            let size = CGSize(width: w, height: h)

            ZStack {
                PlayerLayerView(player: vm.player)
                    .frame(width: w, height: h)
                    .background(Color.black)

                if let box = selectionBox(canvas: size) {
                    Rectangle()
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        .frame(width: max(12, box.size.width), height: max(12, box.size.height))
                        .rotationEffect(.degrees(box.rotation))
                        .position(box.center)
                        .allowsHitTesting(false)
                }
                if vm.coverEditing, !vm.project.coverTitle.isEmpty {
                    let item = TextItem(text: vm.project.coverTitle, start: 0, end: 1, style: vm.project.coverStyle, transform: Transform2D())
                    let img = TextRenderer.image(for: item, canvas: size)
                    Image(uiImage: img)
                        .resizable()
                        .frame(width: img.size.width, height: img.size.height)
                        .position(x: w / 2, y: h / 2)
                        .allowsHitTesting(false)
                }
                if vm.eyedropperActive {
                    VStack {
                        Label("Silinecek renge dokun", systemImage: "eyedropper")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.top, 10)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }
                if snapX {
                    Rectangle().fill(Theme.accent).frame(width: 1, height: h).position(x: w / 2, y: h / 2).allowsHitTesting(false)
                }
                if snapY {
                    Rectangle().fill(Theme.accent).frame(width: w, height: 1).position(x: w / 2, y: h / 2).allowsHitTesting(false)
                }
            }
            .frame(width: w, height: h)
            .clipped()
            .contentShape(Rectangle())
            .gesture(manipulation(canvas: size))
            .simultaneousGesture(SpatialTapGesture().onEnded { v in
                if vm.eyedropperActive {
                    Task { await vm.pickChromaColor(at: v.location, canvas: size) }
                } else {
                    hitTest(v.location, canvas: size)
                }
            })
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }

    // MARK: Seçim kutusu

    struct Box {
        var center: CGPoint
        var size: CGSize
        var rotation: Double
    }

    private func selectionBox(canvas: CGSize) -> Box? {
        guard vm.supportsTransform, let tr = vm.currentTransform() else { return nil }
        var base: CGSize
        switch vm.selection {
        case .clip(let id):
            guard let i = vm.clipIndex(id) else { return nil }
            let c = vm.project.clips[i]
            base = fitted(CGSize(width: c.pixelWidth, height: c.pixelHeight), in: canvas, fill: c.fit == .fill)
        case .layer(let id):
            guard let i = vm.layerIndex(id) else { return nil }
            let l = vm.project.layers[i]
            base = fitted(CGSize(width: l.pixelWidth, height: l.pixelHeight), in: canvas, fill: false)
        case .text(let id):
            guard let i = vm.textIndex(id) else { return nil }
            let img = TextRenderer.image(for: vm.project.texts[i], canvas: canvas)
            base = img.size
        default:
            return nil
        }
        let s = CGFloat(tr.scale)
        return Box(center: CGPoint(x: canvas.width / 2 + CGFloat(tr.x) * canvas.width,
                                   y: canvas.height / 2 + CGFloat(tr.y) * canvas.height),
                   size: CGSize(width: base.width * s, height: base.height * s),
                   rotation: tr.rotation)
    }

    private func fitted(_ src: CGSize, in canvas: CGSize, fill: Bool) -> CGSize {
        guard src.width > 0, src.height > 0 else { return canvas }
        let k = fill ? max(canvas.width / src.width, canvas.height / src.height)
                     : min(canvas.width / src.width, canvas.height / src.height)
        return CGSize(width: src.width * k, height: src.height * k)
    }

    // MARK: Hareketler

    private func manipulation(canvas: CGSize) -> some Gesture {
        let dragG = DragGesture(minimumDistance: 2)
            .onChanged { g in
                guard start() else { return }
                drag = g.translation
                apply(canvas: canvas)
            }
            .onEnded { _ in finish() }
        let pinchG = MagnificationGesture()
            .onChanged { v in
                guard start() else { return }
                pinch = v
                apply(canvas: canvas)
            }
            .onEnded { _ in finish() }
        let rotateG = RotationGesture()
            .onChanged { a in
                guard start() else { return }
                turn = a.degrees
                apply(canvas: canvas)
            }
            .onEnded { _ in finish() }
        return dragG.simultaneously(with: pinchG.simultaneously(with: rotateG))
    }

    private func start() -> Bool {
        guard vm.supportsTransform, !vm.eyedropperActive else { return false }
        if origin == nil {
            vm.pause()
            vm.beginLive()
            origin = vm.currentTransform()
        }
        return origin != nil
    }

    private func apply(canvas: CGSize) {
        guard var tr = origin else { return }
        tr.x += Double(drag.width / canvas.width)
        tr.y += Double(drag.height / canvas.height)
        tr.scale = clamp(tr.scale * Double(pinch), 0.05, 20)
        tr.rotation += turn
        // Merkeze ve düz açıya yapış
        snapX = abs(tr.x) < 0.012
        snapY = abs(tr.y) < 0.012
        if snapX { tr.x = 0 }
        if snapY { tr.y = 0 }
        for a in [-180.0, -90, 0, 90, 180] where abs(tr.rotation - a) < 3 { tr.rotation = a }
        vm.setTransform(tr)
    }

    private func finish() {
        guard origin != nil else { return }
        origin = nil
        pinch = 1
        turn = 0
        drag = .zero
        snapX = false
        snapY = false
        vm.endLive()
    }

    /// Dokunulan yerdeki metni / katmanı seçer
    private func hitTest(_ p: CGPoint, canvas: CGSize) {
        let t = vm.currentTime
        for item in vm.project.texts.reversed() where t >= item.start && t < item.end {
            let tr = KeyframeMath.transform(item.transformKeys, base: item.transform, at: t - item.start)
            let img = TextRenderer.image(for: item, canvas: canvas)
            let c = CGPoint(x: canvas.width / 2 + CGFloat(tr.x) * canvas.width, y: canvas.height / 2 + CGFloat(tr.y) * canvas.height)
            let r = CGRect(x: c.x - img.size.width * CGFloat(tr.scale) / 2 - 10, y: c.y - img.size.height * CGFloat(tr.scale) / 2 - 10,
                           width: img.size.width * CGFloat(tr.scale) + 20, height: img.size.height * CGFloat(tr.scale) + 20)
            if r.contains(p) { vm.select(.text(item.id)); return }
        }
        for l in vm.project.layers.reversed() where t >= l.start && t < l.end {
            let tr = KeyframeMath.transform(l.transformKeys, base: l.transform, at: t - l.start)
            let s = fitted(CGSize(width: l.pixelWidth, height: l.pixelHeight), in: canvas, fill: false)
            let c = CGPoint(x: canvas.width / 2 + CGFloat(tr.x) * canvas.width, y: canvas.height / 2 + CGFloat(tr.y) * canvas.height)
            let w = s.width * CGFloat(tr.scale), h = s.height * CGFloat(tr.scale)
            if CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h).contains(p) { vm.select(.layer(l.id)); return }
        }
        if let i = vm.project.clipIndex(at: t) {
            let id = vm.project.clips[i].id
            vm.select(vm.selection == .clip(id) ? .none : .clip(id))
        }
    }
}
