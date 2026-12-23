import SwiftUI

// Pieces of the gamified Progress screen (Thiago's design, 22/12). They draw
// official values handed to them and never compute one. Every animation is
// finite, runs once on appear and is skipped under Reduce Motion.

/// The level card's surface: the hero gradient of the brand with a soft glow
/// in the corner, as on the splash.
@MainActor
struct ProgressHeroSurface<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BodyFlowRadius.card, style: .continuous)
        content
            .foregroundStyle(BodyFlowColor.color(.onHero))
            .padding(BodyFlowSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                // The glow is an overlay of the gradient so it never sizes
                // the card; the clip keeps it inside the corners.
                LinearGradient(
                    stops: [
                        .init(color: BodyFlowColor.color(.heroGradientEnd), location: 0),
                        .init(color: BodyFlowColor.color(.heroBackground), location: 0.7),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    BodyFlowColor.color(.brandSecondary).opacity(0.35),
                                    .clear,
                                ],
                                center: .center,
                                startRadius: 0,
                                endRadius: 130
                            )
                        )
                        .frame(width: 260, height: 260)
                        .offset(x: 90, y: -110)
                        .accessibilityHidden(true)
                }
                .clipShape(shape)
                .shadow(
                    color: .black.opacity(BodyFlowElevation.heroOpacity),
                    radius: BodyFlowElevation.heroBlur, y: BodyFlowElevation.heroY
                )
            }
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(BodyFlowColor.color(.controlBoundary), lineWidth: 1)
                }
            }
    }
}

/// The level badge: a gold hexagon with the official level number. Purely
/// decorative; the level is read from the "Nível N" text beside it.
@MainActor
struct ProgressLevelBadge: View {
    @Environment(\.bodyFlowReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var width: CGFloat = 72
    @State private var appeared = false

    let number: String

    var body: some View {
        let shape = ProgressHexagon()
        ZStack {
            shape
                .fill(
                    LinearGradient(
                        colors: [
                            BodyFlowColor.achievement.mix(with: .white, by: 0.35),
                            BodyFlowColor.achievement,
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            shape
                .stroke(BodyFlowColor.achievement.mix(with: .black, by: 0.18), lineWidth: 3)
            Text(verbatim: number)
                .font(.system(.title, design: .rounded).weight(.heavy).monospacedDigit())
                .foregroundStyle(BodyFlowColor.onAchievement)
                .lineLimit(1)
                .minimumScaleFactor(0.3)
                .padding(.horizontal, BodyFlowSpacing.xs)
        }
        .frame(width: width, height: width * 80 / 72)
        .scaleEffect(appeared ? 1 : 0.6)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            guard !appeared else { return }
            if let animation = BodyFlowMotion.animation(.sweep, reduceMotion: reduceMotion) {
                withAnimation(animation) { appeared = true }
            } else {
                appeared = true
            }
        }
        .accessibilityHidden(true)
    }
}

/// The hexagon of the level badge, drawn from the design's 72 × 80 outline.
struct ProgressHexagon: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x / 72, y: rect.minY + rect.height * y / 80)
        }
        var path = Path()
        path.move(to: point(36, 2))
        path.addLine(to: point(68, 18))
        path.addLine(to: point(68, 62))
        path.addLine(to: point(36, 78))
        path.addLine(to: point(4, 62))
        path.addLine(to: point(4, 18))
        path.closeSubpath()
        return path
    }
}

/// The streak's flame on its energy wash; it flickers once when it appears.
@MainActor
struct ProgressFlameTile: View {
    @Environment(\.bodyFlowReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var side: CGFloat = 64
    @State private var flicker = 0

    var body: some View {
        Image(symbol: .streak)
            .font(.system(size: side * 0.55, weight: .semibold))
            .foregroundStyle(BodyFlowDomain.energy.fill)
            .symbolEffect(.bounce, options: .nonRepeating, value: flicker)
            .frame(width: side, height: side)
            .background(
                BodyFlowDomain.energy.fill.opacity(BodyFlowOpacity.glyphWash),
                in: RoundedRectangle(cornerRadius: BodyFlowRadius.card, style: .continuous)
            )
            .onAppear {
                guard !reduceMotion, flicker == 0 else { return }
                flicker += 1
            }
            .accessibilityHidden(true)
    }
}

/// One earned medal: a gold disc with the server's name under it.
@MainActor
struct ProgressMedalBadge: View {
    @ScaledMetric(relativeTo: .title) private var side: CGFloat = 64

    let name: String

    var body: some View {
        VStack(spacing: BodyFlowSpacing.xs) {
            ZStack {
                Circle()
                    .fill(BodyFlowColor.achievement.mix(with: .black, by: 0.18))
                    .offset(y: 3)
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                BodyFlowColor.achievement.mix(with: .white, by: 0.35),
                                BodyFlowColor.achievement,
                            ],
                            center: UnitPoint(x: 0.35, y: 0.3),
                            startRadius: 0,
                            endRadius: side * 0.6
                        )
                    )
                Image(symbol: .medal)
                    .font(.system(size: side * 0.42, weight: .semibold))
                    .foregroundStyle(BodyFlowColor.onAchievement)
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
            Text(verbatim: name)
                .font(BodyFlowTypography.caption.weight(.semibold))
                .foregroundStyle(BodyFlowColor.primaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

/// A figure tile of "Seus números": label with its glyph, the official
/// value large, and an optional provenance line. The texts stay separate
/// elements so each value is read as itself.
@MainActor
struct ProgressStatTile<Detail: View>: View {
    let title: String
    let value: String
    let symbol: BodyFlowSymbol
    private let detail: Detail

    init(
        title: String,
        value: String,
        symbol: BodyFlowSymbol,
        @ViewBuilder detail: () -> Detail
    ) {
        self.title = title
        self.value = value
        self.symbol = symbol
        self.detail = detail()
    }

    var body: some View {
        ProgressTileSurface {
            ProgressTileLabel(title: title, symbol: symbol)
            Text(verbatim: value)
                .font(BodyFlowTypography.metricSmall)
                .foregroundStyle(BodyFlowColor.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            detail
        }
    }
}

extension ProgressStatTile where Detail == EmptyView {
    init(title: String, value: String, symbol: BodyFlowSymbol) {
        self.init(title: title, value: value, symbol: symbol) { EmptyView() }
    }
}

/// The surface of a figure tile; it stretches to the row's height so two
/// tiles side by side end at the same line.
@MainActor
struct ProgressTileSurface<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        BodyFlowCard(surface: .card) {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                content
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .accessibilityElement(children: .contain)
    }
}

@MainActor
struct ProgressTileLabel: View {
    let title: String
    let symbol: BodyFlowSymbol

    var body: some View {
        Label {
            Text(verbatim: title)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(symbol: symbol)
                .accessibilityHidden(true)
        }
        .font(BodyFlowTypography.caption.weight(.medium))
        .foregroundStyle(BodyFlowColor.secondaryText)
    }
}

/// Lays out tiles or medals in rows of `columns`, without lazy containers
/// (every element is in the tree for VoiceOver and the UI tests).
@MainActor
struct ProgressRows<Item, Cell: View>: View {
    let items: [Item]
    let columns: Int
    let spacing: CGFloat
    let cell: (Item) -> Cell

    var body: some View {
        let width = max(columns, 1)
        let rows = stride(from: 0, to: items.count, by: width).map { start in
            Array(items[start..<min(start + width, items.count)])
        }
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(rows[index].indices, id: \.self) { column in
                        cell(rows[index][column])
                    }
                    ForEach(rows[index].count..<width, id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
