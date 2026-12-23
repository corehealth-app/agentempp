import SwiftUI

// "Detalhes do plano" as Thiago drew it (22/12): your training, your
// nutrition and how long the plan is valid, in plain words. No version
// number, no code, no raw payload; the dates are written out.

@MainActor
struct PlanDetailContent: View {
    let presentation: PlanOverviewPresentation
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
            if let training = presentation.training {
                PlanDetailTrainingCard(training: training, copy: copy)
                    .accessibilityIdentifier("plan.training")
                    .bodyFlowArrival(index: 0)
            }

            ForEach(Array(presentation.nutrition.enumerated()), id: \.element.id) { index, prescription in
                PlanDetailNutritionCard(
                    prescription: prescription,
                    copy: copy,
                    // The validity card already says it for a plan with no
                    // training; a second prescription keeps its own line.
                    showsValidity: presentation.training != nil || index > 0
                )
                .accessibilityIdentifier("plan.nutrition.\(prescription.id)")
                .bodyFlowArrival(index: 1 + index)
            }

            if let validity = presentation.mainValidity {
                PlanDetailValidityCard(validity: validity, copy: copy)
                    .accessibilityIdentifier("plan.validity")
                    .bodyFlowArrival(index: 1 + presentation.nutrition.count)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var copy: PlanOverviewCopy {
        PlanOverviewCopy(language: BodyFlowPresentationLanguage.resolve(locale))
    }
}

@MainActor
private struct PlanDetailSectionHeader: View {
    let title: String
    let symbol: BodyFlowSymbol
    let domain: BodyFlowDomain

    var body: some View {
        HStack(spacing: BodyFlowSpacing.sm - 2) {
            PlanGlyph(symbol: symbol, domain: domain, size: 36)
            Text(verbatim: title)
                .font(BodyFlowTypography.cardTitle)
                .foregroundStyle(BodyFlowColor.primaryText)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.bottom, BodyFlowSpacing.xxs)
    }
}

@MainActor
private struct PlanDetailTrainingCard: View {
    let training: PlanTrainingOverview
    let copy: PlanOverviewCopy

    var body: some View {
        BodyFlowCard(surface: .card) {
            VStack(alignment: .leading, spacing: 0) {
                PlanDetailSectionHeader(title: copy.trainingSection, symbol: .trainingPlan, domain: .exercise)

                PlanDetailItem(
                    symbol: .trainingType, label: copy.typeLabel,
                    value: training.typeLabel, explanation: training.typeExplanation,
                    isFirst: true
                )
                .accessibilityIdentifier("plan.training.type")

                PlanDetailItem(
                    symbol: .calendar, label: copy.frequencyLabel,
                    value: training.frequencyText, explanation: nil
                ) {
                    if !training.sessions.isEmpty {
                        PlanWrapLayout(spacing: BodyFlowSpacing.xs - 2) {
                            ForEach(training.sessions) { session in
                                Text(verbatim: session.dayLabel)
                                    .font(BodyFlowTypography.caption.weight(.semibold))
                                    .foregroundStyle(BodyFlowDomain.exercise.color)
                                    .padding(.horizontal, BodyFlowSpacing.xs + 1)
                                    .padding(.vertical, BodyFlowSpacing.xxs)
                                    .background(BodyFlowDomain.exercise.fill.opacity(BodyFlowOpacity.glyphWash), in: Capsule())
                            }
                        }
                        .padding(.top, BodyFlowSpacing.xs)
                    }
                }
                .accessibilityIdentifier("plan.training.days")

                if let equipment = training.equipment {
                    PlanDetailItem(
                        symbol: .bodyComposition, label: copy.equipmentLabel,
                        value: equipment, explanation: nil
                    )
                    .accessibilityIdentifier("plan.training.equipment")
                }

                if let notes = training.notes {
                    PlanDetailNote(title: copy.noteTitle, notes: notes)
                        .padding(.top, BodyFlowSpacing.xxs)
                        .accessibilityIdentifier("plan.training.notes")
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

@MainActor
private struct PlanDetailNutritionCard: View {
    let prescription: PlanNutritionOverview
    let copy: PlanOverviewCopy
    let showsValidity: Bool

    var body: some View {
        BodyFlowCard(surface: .card) {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
                PlanDetailSectionHeader(title: copy.nutritionSection, symbol: .meals, domain: .energy)

                Text(verbatim: prescription.typeLabel)
                    .font(BodyFlowTypography.body.weight(.semibold))
                    .foregroundStyle(BodyFlowColor.primaryText)
                    .accessibilityIdentifier("plan.nutrition.\(prescription.id).type")

                if let explanation = prescription.typeExplanation {
                    Text(verbatim: explanation)
                        .font(.subheadline)
                        .foregroundStyle(BodyFlowColor.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if showsValidity, let until = prescription.validity.longUntil {
                    Label {
                        Text(verbatim: until)
                    } icon: {
                        Image(symbol: .calendar).accessibilityHidden(true)
                    }
                    .font(.footnote)
                    .foregroundStyle(BodyFlowColor.secondaryText)
                }

                if let notes = prescription.notes {
                    PlanDetailNote(title: copy.noteTitle, notes: notes)
                        .padding(.top, BodyFlowSpacing.xxs)
                        .accessibilityIdentifier("plan.nutrition.\(prescription.id).notes")
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

@MainActor
private struct PlanDetailValidityCard: View {
    let validity: PlanValidityPresentation
    let copy: PlanOverviewCopy

    var body: some View {
        BodyFlowCard(surface: .card) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: copy.validitySection)
                    .font(.footnote)
                    .foregroundStyle(BodyFlowColor.secondaryText)
                    .accessibilityAddTraits(.isHeader)

                Text(verbatim: validity.headline ?? validity.longUpdated)
                    .font(BodyFlowTypography.screenTitle)
                    .foregroundStyle(BodyFlowColor.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)

                if let fraction = validity.elapsedFraction, let end = validity.endText {
                    PlanValidityTrack(
                        fraction: fraction,
                        height: 8,
                        trackColor: BodyFlowColor.color(.achievement).opacity(BodyFlowOpacity.heroTrack)
                    )
                    .padding(.top, BodyFlowSpacing.sm + 2)
                    HStack {
                        Text(verbatim: validity.startText)
                        Spacer(minLength: BodyFlowSpacing.xs)
                        Text(verbatim: end)
                    }
                    .font(BodyFlowTypography.caption)
                    .foregroundStyle(BodyFlowColor.secondaryText)
                    .padding(.top, BodyFlowSpacing.xs - 2)
                    .accessibilityHidden(true)
                }

                if validity.headline != nil {
                    Label {
                        Text(verbatim: validity.longUpdated)
                    } icon: {
                        Image(symbol: .clock).accessibilityHidden(true)
                    }
                    .font(.footnote)
                    .foregroundStyle(BodyFlowColor.secondaryText)
                    .padding(.top, BodyFlowSpacing.sm)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One fact of the plan: a glyph, a quiet label, the value and, when the
/// app has words for it, a line saying what it means.
@MainActor
private struct PlanDetailItem<Accessory: View>: View {
    let symbol: BodyFlowSymbol
    let label: String
    let value: String
    let explanation: String?
    var isFirst = false
    @ViewBuilder var accessory: () -> Accessory
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 22

    init(
        symbol: BodyFlowSymbol, label: String, value: String, explanation: String?,
        isFirst: Bool = false,
        @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }
    ) {
        self.symbol = symbol
        self.label = label
        self.value = value
        self.explanation = explanation
        self.isFirst = isFirst
        self.accessory = accessory
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isFirst { Divider() }
            HStack(alignment: .top, spacing: BodyFlowSpacing.sm) {
                Image(symbol: symbol)
                    .font(.body)
                    .foregroundStyle(BodyFlowColor.secondaryText)
                    .frame(width: iconWidth)
                    .padding(.top, 1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: label)
                        .font(.footnote)
                        .foregroundStyle(BodyFlowColor.secondaryText)
                    Text(verbatim: value)
                        .font(BodyFlowTypography.body.weight(.semibold))
                        .foregroundStyle(BodyFlowColor.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let explanation {
                        Text(verbatim: explanation)
                            .font(.footnote)
                            .foregroundStyle(BodyFlowColor.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                    accessory()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, BodyFlowSpacing.sm)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The plan's note inside a detail card, in a soft brand box.
@MainActor
private struct PlanDetailNote: View {
    let title: String
    let notes: String

    var body: some View {
        HStack(alignment: .top, spacing: BodyFlowSpacing.sm - 2) {
            Image(symbol: .planNote)
                .font(.body)
                .foregroundStyle(BodyFlowColor.color(.brandPrimary))
                .padding(.top, 2)
                .accessibilityHidden(true)
            Text(verbatim: notes)
                .font(.subheadline)
                .foregroundStyle(BodyFlowColor.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, BodyFlowSpacing.sm)
        .padding(.horizontal, BodyFlowSpacing.sm + 2)
        .background(
            BodyFlowColor.color(.brandPrimary).opacity(0.08),
            in: RoundedRectangle(cornerRadius: BodyFlowRadius.field + 2, style: .continuous)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(notes)")
    }
}
