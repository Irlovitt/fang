import Foundation

/// Makes the pointer faster or slower depending on how fast the mouse moves. Runs in the mouse.
public struct DynamicSensitivity: Codable, Equatable {
    public enum Mode: Int, Codable, CaseIterable, Hashable {
        case classic, natural, jump, custom
        public var name: String { ["Classic", "Natural", "Jump", "Custom"][rawValue] }
    }
    /// Movement speeds at which a custom curve is set.
    public static let speeds = [0, 20, 40, 70, 100]
    public static let range = 0.1...1.5
    public static let samples = 250

    public var on: Bool
    public var mode: Mode
    /// Multiplier at each of `speeds`, for the custom mode. The mouse can't be asked for these.
    public var multipliers: [Double]

    public init(on: Bool = false, mode: Mode = .classic, multipliers: [Double] = [1, 1.1, 1.2, 1.35, 1.5]) {
        self.on = on
        self.mode = mode
        let m = multipliers.count == DynamicSensitivity.speeds.count ? multipliers : [1, 1.1, 1.2, 1.35, 1.5]
        self.multipliers = m.map { min(max($0.isFinite ? $0 : 1, 0.1), 1.5) }
    }

    /// The multipliers for speeds 1 to 250 that the mouse stores: a smooth curve through the
    /// points that never overshoots them (a monotone cubic), and flat after the last one.
    public var curve: [Float] {
        let x = DynamicSensitivity.speeds.map(Double.init), y = multipliers
        let n = x.count
        let h = (0..<n - 1).map { x[$0 + 1] - x[$0] }
        let d = (0..<n - 1).map { (y[$0 + 1] - y[$0]) / h[$0] }
        func end(_ h0: Double, _ h1: Double, _ d0: Double, _ d1: Double) -> Double {
            let s = ((2 * h0 + h1) * d0 - h0 * d1) / (h0 + h1)
            if s * d0 <= 0 { return 0 }
            return d0 * d1 < 0 && abs(s) > 3 * abs(d0) ? 3 * d0 : s
        }
        var t = [Double](repeating: 0, count: n)
        for i in 1..<n - 1 where d[i - 1] * d[i] > 0 {
            let w1 = 2 * h[i] + h[i - 1], w2 = h[i] + 2 * h[i - 1]
            t[i] = (w1 + w2) / (w1 / d[i - 1] + w2 / d[i])
        }
        t[0] = end(h[0], h[1], d[0], d[1])
        t[n - 1] = end(h[n - 2], h[n - 3], d[n - 2], d[n - 3])
        return (1...DynamicSensitivity.samples).map { speed in
            let v = min(Double(speed), x[n - 1])
            let i = (0..<n - 1).last { x[$0] <= v } ?? 0
            let k = (v - x[i]) / h[i]
            let a = (1 + 2 * k) * (1 - k) * (1 - k) * y[i] + k * (1 - k) * (1 - k) * h[i] * t[i]
            let b = k * k * (3 - 2 * k) * y[i + 1] + k * k * (k - 1) * h[i] * t[i + 1]
            return Float(min(max(a + b, 0.1), 1.5))
        }
    }
}
