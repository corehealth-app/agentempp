import SwiftUI

/// The Signal Spark symbol drawn from its own pieces (the paths of the
/// approved master, `symbol-light.svg`), so each piece can move on its own.
///
/// The first frame is the negative symbol of the static launch screen, at
/// the same place and size: the handoff never jumps. Then the symbol
/// assembles in color, piece by piece (design of 22/12): the leaf grows,
/// the curve of the P is swept left to right, the tail follows and the
/// spark turns coral with a spin, then twinkles a few times while the
/// session is restored. Every animation is finite. Reduce Motion, Low Power
/// and a hot device keep the negative symbol, with the spark already coral.
@MainActor
struct PerformeSplashMark: View {
    @Environment(\.bodyFlowReduceMotion) private var reduceMotion
    @Environment(\.bodyFlowVisualPolicy) private var visualPolicy

    /// Delays of the assembly, as in the design.
    nonisolated static let leafDelay: Duration = .milliseconds(100)
    nonisolated static let sweepDelay: Duration = .milliseconds(350)
    nonisolated static let tailDelay: Duration = .milliseconds(800)
    nonisolated static let sparkDelay: Duration = .milliseconds(1000)
    /// The spark twinkles this many times, then rests (no endless loop: it
    /// would keep XCTest waiting and the main thread busy).
    nonisolated static let twinkleCycles = 4
    nonisolated static let twinkleDuration: TimeInterval = 1.4
    nonisolated static let twinkleScale: CGFloat = 1.18

    @State private var leafColored = false
    @State private var leafGrown = false
    @State private var swept = false
    @State private var tailColored = false
    @State private var sparkColored = false
    @State private var sparkPopped = false
    @State private var twinkling = false

    var body: some View {
        ZStack {
            mainPiece
            tailPiece
            leafPiece
            sparkPiece
        }
        .aspectRatio(1, contentMode: .fit)
        .task { await assemble() }
    }

    private var still: Bool { reduceMotion || !visualPolicy.allowsMotion }

    // MARK: - Pieces

    private var negative: Color { BodyFlowColor.color(.onHero) }

    private var mainPiece: some View {
        GeometryReader { geometry in
            SignalSparkPiece(kind: .main).fill(negative)
                .overlay {
                    // The colored curve is revealed by a mask that grows from
                    // the left edge: the sweep of the design.
                    SignalSparkPiece(kind: .main)
                        .fill(LinearGradient(
                            stops: [
                                .init(color: BodyFlowColor.color(.heroSupporting), location: 0),
                                .init(color: BodyFlowColor.color(.onHero), location: 0.45),
                                .init(color: BodyFlowColor.color(.brandSecondary), location: 1),
                            ],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: swept ? geometry.size.width : 0)
                        }
                }
        }
    }

    private var tailPiece: some View {
        SignalSparkPiece(kind: .tail)
            .fill(LinearGradient(
                colors: [BodyFlowColor.color(.heroSupporting), BodyFlowColor.color(.brandSecondary)],
                startPoint: .topTrailing, endPoint: .bottomLeading
            ))
            .opacity(tailColored ? 1 : 0)
    }

    private var leafPiece: some View {
        ZStack {
            SignalSparkPiece(kind: .leaf).fill(negative)
            SignalSparkPiece(kind: .leaf)
                .fill(LinearGradient(
                    stops: [
                        .init(color: BodyFlowColor.color(.heroGradientEnd), location: 0),
                        .init(color: BodyFlowColor.color(.brandSecondary), location: 0.5),
                        .init(color: BodyFlowColor.color(.onHero), location: 1),
                    ],
                    startPoint: .bottomLeading, endPoint: .topTrailing
                ))
                .opacity(leafColored ? 1 : 0)
        }
        // Grows from the foot of the leaf, as in the design.
        .scaleEffect(leafGrown ? 1.08 : 1, anchor: UnitPoint(x: 0.12, y: 0.47))
    }

    private var sparkPiece: some View {
        let coral = sparkColored || still
        return ZStack {
            SignalSparkPiece(kind: .spark).fill(negative).opacity(coral ? 0 : 1)
            SignalSparkPiece(kind: .spark)
                .fill(LinearGradient(
                    colors: [BodyFlowColor.color(.accentCoral).opacity(0.75), BodyFlowColor.color(.accentCoral)],
                    startPoint: .top, endPoint: .bottom
                ))
                .opacity(coral ? 1 : 0)
                .shadow(color: BodyFlowColor.color(.accentCoral).opacity(twinkling ? 0.9 : 0), radius: 6)
        }
        .rotationEffect(.degrees(sparkRotation), anchor: SignalSparkPiece.sparkCenter)
        .scaleEffect(sparkScale, anchor: SignalSparkPiece.sparkCenter)
    }

    /// The spark arrives small and a quarter turn behind, springs home,
    /// then twinkles.
    private var sparkScale: CGFloat {
        if twinkling { return Self.twinkleScale }
        return sparkColored && !sparkPopped ? 0.4 : 1
    }

    private var sparkRotation: Double {
        if twinkling { return 20 }
        return sparkColored && !sparkPopped ? -90 : 0
    }

    // MARK: - Timeline

    private func assemble() async {
        guard !still else { return }
        let clock = ContinuousClock()
        let start = clock.now
        /// Sleeps until `offset` after the start; false once cancelled.
        func at(_ offset: Duration) async -> Bool {
            try? await clock.sleep(until: start + offset)
            return !Task.isCancelled
        }

        guard await at(Self.leafDelay) else { return }
        withAnimation(.spring(duration: 0.55, bounce: 0.4)) {
            leafColored = true
            leafGrown = true
        }

        guard await at(Self.sweepDelay) else { return }
        withAnimation(.easeOut(duration: 0.75)) { swept = true }
        withAnimation(.spring(duration: 0.4, bounce: 0.2)) { leafGrown = false }

        guard await at(Self.tailDelay) else { return }
        withAnimation(.easeOut(duration: 0.4)) { tailColored = true }

        guard await at(Self.sparkDelay) else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { sparkColored = true }
        withAnimation(.spring(duration: 0.6, bounce: 0.35)) { sparkPopped = true }

        guard await at(Self.sparkDelay + .milliseconds(700)) else { return }
        withAnimation(
            .easeInOut(duration: Self.twinkleDuration / 2)
                .repeatCount(Self.twinkleCycles * 2 - 1, autoreverses: true)
        ) {
            twinkling = true
        }
        // The odd count of half cycles ends at the peak; settle back home.
        let halves = Double(Self.twinkleCycles * 2 - 1) * Self.twinkleDuration / 2
        guard await at(Self.sparkDelay + .milliseconds(700) + .seconds(halves)) else { return }
        withAnimation(.easeInOut(duration: Self.twinkleDuration / 2)) { twinkling = false }
    }
}

/// One piece of the symbol, in the master's 1024-unit square.
struct SignalSparkPiece: Shape {
    enum Kind { case main, tail, leaf, spark }
    let kind: Kind

    /// The middle of the spark, as a unit point of the square: its turn and
    /// its twinkle pivot here.
    static let sparkCenter = UnitPoint(
        x: (53.524106 + 393 * 1.36858476) / 1024,
        y: (35.048212 + 233.5 * 1.36858476) / 1024
    )

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let transform = CGAffineTransform(translationX: rect.midX - side / 2, y: rect.midY - side / 2)
            .scaledBy(x: side / 1024, y: side / 1024)
            .translatedBy(x: 53.524106, y: 35.048212)
            .scaledBy(x: 1.36858476, y: 1.36858476)
        return raw.applying(transform)
    }

    private var raw: Path {
        var path = Path()
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func curve(_ c1x: CGFloat, _ c1y: CGFloat, _ c2x: CGFloat, _ c2y: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            path.addCurve(to: p(x, y), control1: p(c1x, c1y), control2: p(c2x, c2y))
        }
        switch kind {
        case .main:
            path.move(to: p(149, 27))
            path.addLine(to: p(396, 27))
            curve(530, 27, 627, 105, 627, 229)
            curve(627, 355, 525, 447, 373, 447)
            path.addLine(to: p(291, 447))
            curve(259, 447, 238, 452, 218, 468)
            curve(202, 509, 192, 548, 165, 578)
            curve(129, 616, 84, 648, 43, 670)
            path.addLine(to: p(43, 595))
            curve(43, 522, 93, 463, 166, 427)
            curve(238, 390, 306, 374, 379, 350)
            curve(458, 326, 509, 292, 509, 230)
            curve(509, 173, 468, 137, 401, 120)
            curve(306, 98, 247, 98, 149, 27)
        case .tail:
            path.move(to: p(319, 369))
            curve(274, 398, 240, 432, 218, 468)
            curve(202, 509, 192, 548, 165, 578)
            curve(129, 616, 84, 648, 43, 670)
            path.addLine(to: p(43, 595))
            curve(43, 522, 93, 463, 166, 427)
            curve(218, 401, 269, 385, 319, 369)
        case .leaf:
            path.move(to: p(43, 482))
            curve(38, 355, 116, 266, 248, 253)
            curve(310, 245, 352, 260, 367, 313)
            curve(278, 331, 211, 347, 143, 376)
            curve(91, 400, 58, 438, 43, 482)
        case .spark:
            path.move(to: p(394, 158))
            curve(402, 201, 415, 222, 466, 233)
            curve(418, 243, 402, 264, 394, 309)
            curve(386, 266, 373, 244, 320, 233)
            curve(373, 221, 386, 202, 394, 158)
        }
        path.closeSubpath()
        return path
    }
}
