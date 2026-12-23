import SwiftUI

// The Plan tab as Thiago drew it (22/12): the plan in one look on the brand
// card, the sessions of the week (a tap shows that session's exercises),
// the note of the plan in Flow's voice and the nutrition prescription. Only
// values the server sent are drawn; see `PlanOverviewPresentation`.

@MainActor
struct PlanOverviewContent: View {
    let presentation: PlanOverviewPresentation
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
            if let training = presentation.training {
                PlanHeroCard(training: training, copy: copy)
                    .bodyFlowArrival(index: 0)

                if !training.sessions.isEmpty {
                    PlanWeekSection(sessions: training.sessions, copy: copy)
                        .bodyFlowArrival(index: 1)
                }

                if let notes = training.notes {
                    PlanNoteCard(title: copy.noteTitle, notes: notes)
                        .accessibilityIdentifier("plan.training.notes")
                        .bodyFlowArrival(index: 2)
                }
            }

            ForEach(presentation.nutrition) { prescription in
                PlanNutritionCard(prescription: prescription)
                    .accessibilityIdentifier("plan.nutrition.\(prescription.id)")
                    .bodyFlowArrival(index: 3)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var copy: PlanOverviewCopy {
        PlanOverviewCopy(language: BodyFlowPresentationLanguage.resolve(locale))
    }
}

// MARK: - Hero

@MainActor
private struct PlanHeroCard: View {
    let training: PlanTrainingOverview
    let copy: PlanOverviewCopy

    var body: some View {
        PlanHeroSurface {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
                Text(verbatim: copy.heroKicker)
                    .font(BodyFlowTypography.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(BodyFlowColor.color(.heroSupporting))

                // The number and its unit are read together.
                HStack(alignment: .firstTextBaseline, spacing: BodyFlowSpacing.xs) {
                    Text(verbatim: training.daysPerWeekText)
                        .font(BodyFlowTypography.metricLarge)
                    Text(verbatim: training.daysPerWeekUnit)
                        .font(.system(.headline, design: .rounded).weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)

                PlanTagFlow(tags: tags)

                PlanHeroValidity(validity: training.validity)
                    .padding(.top, BodyFlowSpacing.xxs)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan.training")
    }

    private var tags: [PlanTag] {
        var tags = [PlanTag(id: "type", text: training.typeLabel, symbol: .trainingPlan)]
        if let equipment = training.equipment {
            tags.append(PlanTag(id: "equipment", text: equipment, symbol: nil))
        }
        return tags
    }
}

private struct PlanTag: Identifiable {
    let id: String
    let text: String
    let symbol: BodyFlowSymbol?
}

/// Tags that wrap to a new line when they do not fit.
@MainActor
private struct PlanTagFlow: View {
    let tags: [PlanTag]

    var body: some View {
        PlanWrapLayout(spacing: BodyFlowSpacing.xs - 2) {
            ForEach(tags) { tag in
                HStack(spacing: BodyFlowSpacing.xxs + 1) {
                    if let symbol = tag.symbol {
                        Image(symbol: symbol)
                            .font(BodyFlowTypography.caption)
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: tag.text)
                        .font(.footnote.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, BodyFlowSpacing.sm - 2)
                .padding(.vertical, BodyFlowSpacing.xxs + 1)
                .background(
                    BodyFlowColor.color(.onHero).opacity(0.14),
                    in: Capsule()
                )
            }
        }
    }
}

@MainActor
private struct PlanHeroValidity: View {
    let validity: PlanValidityPresentation

    var body: some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xs - 2) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    texts
                }
                VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                    texts
                }
            }
            .font(BodyFlowTypography.caption.weight(.medium))
            .foregroundStyle(BodyFlowColor.color(.heroSupporting))

            if let fraction = validity.elapsedFraction {
                PlanValidityTrack(
                    fraction: fraction,
                    height: 6,
                    trackColor: BodyFlowColor.color(.onHero).opacity(BodyFlowOpacity.heroTrack)
                )
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var texts: some View {
        if let range = validity.shortRange {
            Text(verbatim: range)
            Spacer(minLength: BodyFlowSpacing.xs)
        }
        Text(verbatim: validity.shortUpdated)
    }
}

// MARK: - Week

@MainActor
private struct PlanWeekSection: View {
    let sessions: [PlanSessionPresentation]
    let copy: PlanOverviewCopy
    @Environment(\.bodyFlowReduceMotion) private var reduceMotion
    @Environment(\.bodyFlowVisualPolicy) private var visualPolicy
    @State private var selectedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
            if sessions.count > 1 {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: copy.weekTitle)
                        .font(BodyFlowTypography.screenTitle)
                        .foregroundStyle(BodyFlowColor.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: BodyFlowSpacing.xs)
                    Text(verbatim: copy.weekHint)
                        .font(.footnote)
                        .foregroundStyle(BodyFlowColor.secondaryText)
                        .accessibilityHidden(true)
                }

                HStack(spacing: BodyFlowSpacing.xs - 2) {
                    ForEach(sessions) { session in
                        PlanSessionChip(
                            session: session,
                            isSelected: session.id == selected.id,
                            accessibilityLabel: copy.sessionChipAccessibility(
                                position: session.positionText, title: session.title
                            )
                        ) {
                            withAnimation(BodyFlowMotion.animation(.navigation, reduceMotion: still)) {
                                selectedID = session.id
                            }
                        }
                    }
                }
            }

            PlanSessionCard(session: selected)
                .id(selected.id)
                .transition(still ? .identity : .opacity.combined(with: .offset(y: 6)))
        }
        .sensoryFeedback(BodyFlowHaptics.Tap.selection, trigger: selectedID)
    }

    private var still: Bool { reduceMotion || !visualPolicy.allowsMotion }

    private var selected: PlanSessionPresentation {
        sessions.first { $0.id == selectedID } ?? sessions[0]
    }
}

@MainActor
private struct PlanSessionChip: View {
    let session: PlanSessionPresentation
    let isSelected: Bool
    let accessibilityLabel: String
    let action: () -> Void
    @ScaledMetric(relativeTo: .subheadline) private var ball: CGFloat = 30

    var body: some View {
        Button(action: action) {
            VStack(spacing: BodyFlowSpacing.xxs + 1) {
                Text(verbatim: session.positionText)
                    .font(.system(.subheadline, design: .rounded).weight(.heavy))
                    .foregroundStyle(isSelected
                        ? BodyFlowColor.color(.onPrimary)
                        : BodyFlowDomain.exercise.color)
                    .frame(width: ball, height: ball)
                    .background(
                        isSelected
                            ? BodyFlowColor.color(.onPrimary).opacity(0.22)
                            : BodyFlowDomain.exercise.fill.opacity(0.20),
                        in: Circle()
                    )
                Text(verbatim: session.dayLabel)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(isSelected
                        ? BodyFlowColor.color(.onPrimary)
                        : BodyFlowColor.secondaryText)
            }
            .padding(.vertical, BodyFlowSpacing.xs)
            .padding(.horizontal, BodyFlowSpacing.xxs)
            .frame(maxWidth: .infinity, minHeight: BodyFlowSpacing.minimumTapTarget)
            .background(
                RoundedRectangle(cornerRadius: BodyFlowRadius.field + 2, style: .continuous)
                    .fill(isSelected
                        ? BodyFlowColor.color(.brandPrimary)
                        : BodyFlowColor.color(.surfaceElevated))
                    .shadow(color: .black.opacity(isSelected ? 0 : 0.05), radius: 1, y: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: BodyFlowRadius.field + 2, style: .continuous))
        }
        .buttonStyle(.bodyFlowRow)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("\(session.id).chip")
    }
}

@MainActor
private struct PlanSessionCard: View {
    let session: PlanSessionPresentation

    var body: some View {
        BodyFlowCard(surface: .card) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: BodyFlowSpacing.sm) {
                    PlanGlyph(symbol: .trainingPlan, domain: .exercise, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: session.title)
                            .font(BodyFlowTypography.headline.weight(.bold))
                            .foregroundStyle(BodyFlowColor.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        if let summary = session.summary {
                            Text(verbatim: summary)
                                .font(.footnote)
                                .foregroundStyle(BodyFlowColor.secondaryText)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, session.exercises.isEmpty ? 0 : BodyFlowSpacing.sm)

                ForEach(session.exercises) { exercise in
                    Divider()
                    PlanExerciseRow(exercise: exercise)
                        .accessibilityIdentifier(exercise.id)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(session.id)
    }
}

@MainActor
private struct PlanExerciseRow: View {
    let exercise: PlanSessionPresentation.Exercise
    @ScaledMetric(relativeTo: .caption) private var badge: CGFloat = 24

    var body: some View {
        HStack(spacing: BodyFlowSpacing.sm) {
            Text(verbatim: exercise.positionText)
                .font(.system(.caption, design: .rounded).weight(.bold))
                .foregroundStyle(BodyFlowColor.secondaryText)
                .frame(width: badge, height: badge)
                .background(BodyFlowColor.color(.backgroundPrimary), in: Circle())
            Text(verbatim: exercise.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BodyFlowColor.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if exercise.volume != nil || exercise.rest != nil {
                VStack(alignment: .trailing, spacing: 3) {
                    if let volume = exercise.volume {
                        Text(verbatim: volume)
                            .font(.system(.subheadline, design: .rounded).weight(.bold).monospacedDigit())
                            .foregroundStyle(BodyFlowColor.primaryText)
                    }
                    if let rest = exercise.rest {
                        Text(verbatim: rest)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(BodyFlowColor.secondaryText)
                    }
                }
                .multilineTextAlignment(.trailing)
            }
        }
        .padding(.vertical, BodyFlowSpacing.sm - 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(exercise.accessibilityLabel)
    }
}

// MARK: - Note and nutrition

@MainActor
struct PlanNoteCard: View {
    let title: String
    let notes: String

    var body: some View {
        BodyFlowCard(surface: .card) {
            HStack(alignment: .top, spacing: BodyFlowSpacing.sm) {
                PlanGlyph(symbol: .planNote, color: BodyFlowColor.color(.brandPrimary), size: 42)
                VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                    Text(verbatim: title)
                        .font(BodyFlowTypography.caption.weight(.semibold))
                        .foregroundStyle(BodyFlowColor.secondaryText)
                    // Free text of up to 500 characters: every line, the
                    // card's whole width.
                    Text(verbatim: notes)
                        .font(BodyFlowTypography.body)
                        .foregroundStyle(BodyFlowColor.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(notes)")
    }
}

@MainActor
private struct PlanNutritionCard: View {
    let prescription: PlanNutritionOverview

    var body: some View {
        BodyFlowCard(surface: .card) {
            HStack(spacing: BodyFlowSpacing.sm) {
                PlanGlyph(symbol: .meals, domain: .energy, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: prescription.typeLabel)
                        .font(BodyFlowTypography.headline.weight(.bold))
                        .foregroundStyle(BodyFlowColor.primaryText)
                    Text(verbatim: prescription.tabSubtitle)
                        .font(.footnote)
                        .foregroundStyle(BodyFlowColor.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Shared pieces

/// A glyph in a rounded square tinted with its own color.
@MainActor
struct PlanGlyph: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let symbol: BodyFlowSymbol
    let color: Color
    let size: CGFloat

    init(symbol: BodyFlowSymbol, domain: BodyFlowDomain, size: CGFloat) {
        self.init(symbol: symbol, color: domain.fill, size: size)
    }

    init(symbol: BodyFlowSymbol, color: Color, size: CGFloat) {
        self.symbol = symbol
        self.color = color
        self.size = size
    }

    var body: some View {
        Image(symbol: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(
                contrast == .increased
                    ? BodyFlowColor.color(.backgroundPrimary)
                    : color.opacity(BodyFlowOpacity.glyphWash),
                in: RoundedRectangle(cornerRadius: size * 0.31, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

/// The plan's period: a gold bar as long as the share already gone.
@MainActor
struct PlanValidityTrack: View {
    @Environment(\.bodyFlowReduceMotion) private var reduceMotion
    @Environment(\.bodyFlowVisualPolicy) private var visualPolicy
    @State private var appeared = false
    let fraction: Double
    let height: CGFloat
    let trackColor: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(trackColor)
                Capsule()
                    .fill(BodyFlowColor.color(.achievement))
                    // A sliver stays visible on the first day of the plan.
                    .frame(width: max(height, geometry.size.width * (appeared || still ? fraction : 0)))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(BodyFlowMotion.animation(.sweep, reduceMotion: still)) { appeared = true }
        }
    }

    private var still: Bool { reduceMotion || !visualPolicy.allowsMotion }
}

/// The hero card's surface: the brand gradient with a soft glow in the
/// corner.
@MainActor
struct PlanHeroSurface<Content: View>: View {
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
                LinearGradient(
                    colors: [
                        BodyFlowColor.color(.heroBackground),
                        BodyFlowColor.color(.heroGradientEnd),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(RadialGradient(
                            colors: [BodyFlowColor.color(.onHero).opacity(0.13), .clear],
                            center: .center, startRadius: 0, endRadius: 95
                        ))
                        .frame(width: 190, height: 190)
                        .offset(x: 40, y: -50)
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

/// Lays its children left to right and wraps to a new line when the next
/// one does not fit.
struct PlanWrapLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let itemWidth = min(size.width, width)
            let needed = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
