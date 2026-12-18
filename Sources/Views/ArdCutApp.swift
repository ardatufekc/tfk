import SwiftUI

@main
struct ArdCutApp: App {
    var body: some Scene {
        WindowGroup {
            HomeView()
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

enum Theme {
    static let accent = Color(red: 0.0, green: 0.71, blue: 1.0)
    static let accent2 = Color(red: 0.24, green: 0.42, blue: 0.96)
    static let gradient = LinearGradient(colors: [Color(red: 0.24, green: 0.42, blue: 0.96), Color(red: 0.0, green: 0.83, blue: 0.96)],
                                         startPoint: .bottomLeading, endPoint: .topTrailing)
    static let snap = Color(red: 1.0, green: 0.84, blue: 0.04)
    static let bg = Color(white: 0.04)
    static let panel = Color(white: 0.085)
    static let panelHigh = Color(white: 0.14)
    static let line = Color(white: 0.2)
    static let clip = Color(white: 0.2)
    static let layer = Color(red: 0.98, green: 0.6, blue: 0.25)
    static let text = Color(red: 0.6, green: 0.45, blue: 1.0)
    static let caption = Color(red: 0.95, green: 0.8, blue: 0.25)
    static let audio = Color(red: 0.2, green: 0.7, blue: 0.95)
    static let voice = Color(red: 0.35, green: 0.85, blue: 0.55)
}

struct ToolButton: View {
    let icon: String
    let title: String
    var tint: Color = .white
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                    .frame(height: 24)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(active ? Theme.accent : tint)
            .frame(minWidth: 58, minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SheetHeader: View {
    let title: String
    var trailing: AnyView? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            if let trailing { trailing }
            Button { dismiss() } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 34, height: 34)
                    .background(Theme.panelHigh, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 6)
    }
}

/// Etiketli kaydırıcı satırı
struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var format: (Double) -> String = { String(format: "%.0f", $0 * 100) }
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    var resetValue: Double? = nil

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
            Slider(value: $value, in: range, onEditingChanged: { editing in
                if editing { onBegin() } else { onEnd() }
            })
            Text(format(value))
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .frame(width: 46, alignment: .trailing)
                .onTapGesture(count: 2) {
                    if let r = resetValue { onBegin(); value = r; onEnd() }
                }
        }
    }
}

struct ColorSwatches: View {
    @Binding var hex: String
    var allowNone = false
    var onNone: (() -> Void)? = nil

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                if allowNone {
                    Button { onNone?() } label: {
                        Image(systemName: "nosign").frame(width: 30, height: 30)
                            .background(Theme.panelHigh, in: Circle())
                    }.buttonStyle(.plain)
                }
                ColorPicker("", selection: Binding(
                    get: { Color(hex: hex) },
                    set: { hex = UIColor($0).hexString }), supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 30, height: 30)
                ForEach(Palette.colors, id: \.self) { c in
                    Circle()
                        .fill(Color(hex: c))
                        .frame(width: 30, height: 30)
                        .overlay(Circle().stroke(Color.white, lineWidth: hex.uppercased() == c ? 2.5 : 0.5).opacity(hex.uppercased() == c ? 1 : 0.3))
                        .onTapGesture { hex = c }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
        }
    }
}
