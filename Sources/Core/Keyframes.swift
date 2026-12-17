import Foundation

enum Ease {
    static func inOut(_ t: Double) -> Double {
        let x = clamp(t, 0, 1)
        return x * x * (3 - 2 * x)
    }

    static func outBack(_ t: Double) -> Double {
        let x = clamp(t, 0, 1)
        let c1 = 1.70158
        let c3 = c1 + 1
        return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
    }

    static func outCubic(_ t: Double) -> Double {
        let x = clamp(t, 0, 1)
        return 1 - pow(1 - x, 3)
    }
}

enum KeyframeMath {
    static func transform(_ keys: [Keyframe<Transform2D>], base: Transform2D, at local: Double) -> Transform2D {
        guard !keys.isEmpty else { return base }
        let sorted = keys.sorted { $0.time < $1.time }
        if local <= sorted[0].time { return sorted[0].value }
        if local >= sorted[sorted.count - 1].time { return sorted[sorted.count - 1].value }
        for i in 0..<(sorted.count - 1) {
            let a = sorted[i], b = sorted[i + 1]
            if local >= a.time && local <= b.time {
                let span = max(0.0001, b.time - a.time)
                return a.value.lerp(to: b.value, Ease.inOut((local - a.time) / span))
            }
        }
        return base
    }

    static func scalar(_ keys: [Keyframe<Double>], base: Double, at local: Double) -> Double {
        guard !keys.isEmpty else { return base }
        let sorted = keys.sorted { $0.time < $1.time }
        if local <= sorted[0].time { return sorted[0].value }
        if local >= sorted[sorted.count - 1].time { return sorted[sorted.count - 1].value }
        for i in 0..<(sorted.count - 1) {
            let a = sorted[i], b = sorted[i + 1]
            if local >= a.time && local <= b.time {
                let span = max(0.0001, b.time - a.time)
                return a.value + (b.value - a.value) * ((local - a.time) / span)
            }
        }
        return base
    }

    /// Belirli bir anda keyframe ekler ya da varsa günceller
    static func upsert<V>(_ keys: inout [Keyframe<V>], time: Double, value: V, tolerance: Double = 0.05) {
        if let i = keys.firstIndex(where: { abs($0.time - time) < tolerance }) {
            keys[i].value = value
        } else {
            keys.append(Keyframe(time: time, value: value))
            keys.sort { $0.time < $1.time }
        }
    }

    static func index<V>(_ keys: [Keyframe<V>], near time: Double, tolerance: Double = 0.05) -> Int? {
        keys.firstIndex { abs($0.time - time) < tolerance }
    }
}
