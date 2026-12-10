import SwiftUI

/// The day summary of the four-tab navigation (opened from Flow). The same
/// official sections as the five-tab Today, in the order of the plan: the
/// large ring of what remains for food with protein, carbs, fat, water and
/// training under it; the manual registrations; the 7,700 block with its
/// bar; the day's meals; then what needs attention, the workouts, routines,
/// content and the coach. Every figure is the server's; nothing is computed.
@MainActor
struct TodayDaySummaryContent: View {
    let presentation: TodayPresentation
    let showsStaleBanner: Bool
    let entries: [ConversationalEntry]
    let recommendations: TodayRecommendationsViewModel?
    let mascot: MascotExperienceViewModel?
    let week: TodayWeekViewModel?
    let invalidationCenter: FeatureInvalidationCenter
    let isRefreshing: Bool
    let retry: @MainActor () -> Void
    let refreshAll: @MainActor () async -> Void

    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.locale) private var locale
    @State private var countsUp = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.lg) {
                if showsStaleBanner {
                    FeatureStaleRecovery(retry: retry)
                }

                VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
                    TodayHeaderSection(descriptor: presentation.header)
                    TodayWeekStrip(descriptor: TodayWeekDescriptor(
                        localDate: presentation.header.localDate,
                        trends: week?.trends,
                        language: language
                    ))
                    TodaySummaryPanel(
                        energy: presentation.energy,
                        protein: presentation.protein,
                        macros: presentation.macros,
                        hydration: presentation.hydration,
                        completionMessage: presentation.completionMessage(for: language),
                        countsUp: countsUp
                    )
                    .task {
                        try? await Task.sleep(for: TodayRootView.countUpWindow)
                        guard !Task.isCancelled else { return }
                        countsUp = false
                    }
                }
                .bodyFlowArrival(index: 0)

                if !entries.isEmpty {
                    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
                        BodyFlowSectionHeader(copy("today.day-summary.register"), symbol: .add)
                        ForEach(entries) { entry in
                            ConversationalEntryRow(entry: entry)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("day-summary.register")
                    .bodyFlowArrival(index: 1)
                }

                if presentation.blockPolicy.showsBlock {
                    TodayBlockCard(descriptor: presentation.block)
                        .bodyFlowArrival(index: 2)
                } else if presentation.blockPolicy.showsExplanation {
                    Text(verbatim: copy("progress.block.ineligible"))
                        .font(BodyFlowTypography.supporting)
                        .foregroundStyle(BodyFlowColor.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("today.block.explanation")
                }

                TodayMealSlotsSection(
                    descriptor: presentation.mealSlots,
                    register: entries.contains(ConversationalDestinations.registerMeal)
                        ? router.map { router in
                            { type in router.presentedSheet = .registration(.meal, mealType: type) }
                        } : nil
                )
                .bodyFlowArrival(index: 3)

                TodayAttentionSection(descriptor: presentation.attention)
                    .bodyFlowArrival(index: 4)

                TodayRecordsSection(
                    workouts: presentation.workouts,
                    strengthTrainingWeek: presentation.strengthTrainingWeek,
                    isRefreshing: isRefreshing,
                    refresh: retry
                )
                .bodyFlowArrival(index: 5)

                TodayRoutineSectionView(collections: presentation.routineCollections)
                    .bodyFlowArrival(index: 6)

                if let recommendations {
                    TodayRecommendationsSection(
                        model: recommendations,
                        catalogRevision: invalidationCenter.revision(for: .contentCatalog)
                    )
                }
                if let mascot {
                    MascotCardView(model: mascot)
                }
            }
            .padding(BodyFlowSpacing.md)
            .containerRelativeFrame(.horizontal)
        }
        .refreshable { await refreshAll() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.day-summary")
    }

    private var language: SupportedAppLanguage {
        BodyFlowPresentationLanguage.resolve(locale)
    }

    private func copy(_ key: String.LocalizationValue) -> String {
        TodayCopy.string(key, language: language)
    }
}
