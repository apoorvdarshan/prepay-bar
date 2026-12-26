import SwiftUI

/// Taken from the app icon. The tank keeps its colours in light and dark mode.
enum Palette {
    static let wall = Color(red: 0.071, green: 0.161, blue: 0.165)
    static let cream = Color(red: 0.961, green: 0.941, blue: 0.871)
    static let liquid = Color(red: 0.106, green: 0.455, blue: 0.376)
    static let crest = Color(red: 0.239, green: 0.780, blue: 0.620)
    static let lowLiquid = Color(red: 0.663, green: 0.227, blue: 0.169)
    static let lowCrest = Color(red: 1, green: 0.478, blue: 0.400)
}

struct TankMark: Hashable {
    let level: Double
    let label: String
}

/// Where a level sits in the tank. The headroom keeps the surface visible when it is full.
private func tankY(_ level: Double, in height: CGFloat) -> CGFloat {
    let headroom: CGFloat = 12
    return headroom + (height - headroom) * (1 - level)
}

/// A vessel filled to the share of credit that is left, with alerts marked on its
/// side like the graduations on a measuring jug.
struct Tank<Content: View>: View {
    let level: Double?
    let marks: [TankMark]
    let isLow: Bool
    let animated: Bool
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filled = false

    var body: some View {
        content
            .foregroundStyle(Palette.cream)
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { vessel }
            .clipShape(.rect(cornerRadius: 22, style: .continuous))
            .onAppear {
                guard animated, !reduceMotion else { return filled = true }
                withAnimation(.spring(duration: 1.1, bounce: 0.18)) { filled = true }
            }
    }

    private var vessel: some View {
        ZStack {
            Palette.wall
            if let level {
                let shown = filled ? level : 0
                let phase = filled ? 0.9 : -1.4
                Surface(level: shown, phase: phase, closed: true).fill(isLow ? Palette.lowLiquid : Palette.liquid)
                Surface(level: shown, phase: phase, closed: false)
                    .stroke(isLow ? Palette.lowCrest : Palette.crest, lineWidth: 2.5)
                GeometryReader { space in
                    ForEach(spaced(in: space.size.height), id: \.self) { mark in
                        HStack(spacing: 6) {
                            Label(mark.label, systemImage: "bell.fill")
                                .labelStyle(MarkLabel()).font(.caption.weight(.medium)).monospacedDigit()
                            Capsule().frame(width: 16, height: 2)
                        }
                        .foregroundStyle(Palette.cream.opacity(0.85))
                        .padding(.trailing, 14)
                        .frame(width: space.size.width, height: 14, alignment: .trailing)
                        .position(x: space.size.width / 2, y: tankY(mark.level, in: space.size.height))
                    }
                }
            }
        }
        .animation(.spring(duration: 0.8), value: level)
        .accessibilityHidden(true)
    }

    /// Marks too close together would overlap, so the higher one wins.
    private func spaced(in height: CGFloat) -> [TankMark] {
        var kept: [TankMark] = []
        for mark in marks.sorted(by: { $0.level > $1.level }) where mark.level > 0 && mark.level < 1 {
            let y = tankY(mark.level, in: height)
            if y < height - 9, kept.allSatisfy({ abs(tankY($0.level, in: height) - y) > 16 }) { kept.append(mark) }
        }
        return kept
    }
}

private struct MarkLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

private struct Surface: Shape {
    var level: Double
    var phase: Double
    let closed: Bool

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(level, phase) }
        set { (level, phase) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        guard level > 0 else { return Path() }
        let middle = tankY(level, in: rect.height)
        // Shallow credit makes shallow waves, so the surface never dips below the floor.
        let height = min(5, (rect.height - middle) / 2)
        var path = Path()
        for x in stride(from: rect.minX, through: rect.maxX, by: 2) {
            let point = CGPoint(x: x, y: middle + height * sin(phase + 2.2 * .pi * (x - rect.minX) / rect.width))
            if x == rect.minX { path.move(to: point) } else { path.addLine(to: point) }
        }
        if closed {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}
