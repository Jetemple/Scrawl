import SwiftUI

/// The app icon's line. At rest it's the Scrawl mark: a fixed bell of waves. Given mic levels
/// it's a live meter, newest level at the centre spreading outward, never animated from anything
/// but real levels.
struct WaveLine: Shape {
    /// How tall the bell is at rest, 0…1. Ignored when `levels` is set.
    var amplitude: Double = 1
    /// 0…1, index 0 = newest (drawn at the centre). Nil draws the resting mark.
    var levels: [Double]?
    /// The smallest swing a live meter shows, so silence still reads as a live mic.
    var floor: Double = 0.06
    var cycles: Double = 9
    var phase: Double = 0
    /// The stroke width it will be drawn with, so peaks stay inside the frame.
    var lineWidth: CGFloat = 2

    func path(in rect: CGRect) -> Path {
        let mid = rect.height / 2
        let maxSwing = mid - lineWidth
        let steps = max(24, Int((rect.width / 1.25).rounded()))
        var path = Path()
        for step in 0...steps {
            let position = Double(step) / Double(steps)
            let distance = abs(position - 0.5) * 2
            let envelope: Double
            if let levels {
                // Full height across the middle, tapering to nothing at the ends.
                let taper = distance < 0.72 ? 1 : max(0, 1 - pow((distance - 0.72) / 0.28, 2))
                envelope = max(floor, Self.sample(levels, at: distance)) * taper
            } else {
                envelope = exp(-(distance * distance) / (2 * 0.26 * 0.26)) * amplitude
            }
            let y = mid - maxSwing * envelope * sin(2 * .pi * cycles * (position - 0.5) + phase)
            let point = CGPoint(x: rect.minX + position * rect.width, y: rect.minY + y)
            if step == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        return path
    }

    private static func sample(_ levels: [Double], at position: Double) -> Double {
        guard let last = levels.indices.last else { return 0 }
        let exact = position * Double(last)
        let index = Int(exact)
        let next = min(index + 1, last)
        let fraction = exact - Double(index)
        return levels[index] + (levels[next] - levels[index]) * fraction
    }
}

/// The resting mark drawn as a dotted flat line: the mic is off.
struct FlatLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}
