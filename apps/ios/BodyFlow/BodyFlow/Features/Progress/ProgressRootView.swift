import SwiftUI

@MainActor
struct ProgressRootView: View {
    let model: ProgressViewModel
    @Binding var selectedTab: AppTab
    var clinicalFull: ClinicalFullModel? = nil
    var journeySocial: JourneySocialShellCoordinator? = nil
    var navigationTitle: String? = nil
    /// Journey of the four-tab navigation: the overview on top, with the
    /// entries that left the "Mais" menu. Nil keeps the five-tab Progress.
    var journeyEntries: [ConversationalEntry]? = nil
    /// The server's current local day (`/today`), for "em N dias".
    var serverLocalDate: String? = nil
    @Environment(\.locale) private var locale

    var body: some View {
        ZStack {
            BodyFlowColor.background
                .ignoresSafeArea()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AppTab.progress.rootAccessibilityIdentifier)
            if awaitsBothInitialReads {
                BodyFlowFeatureSkeleton(kind: .progress)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: BodyFlowSpacing.lg) {
                        if let journeyEntries {
                            // A failed weight read keeps its retry, inside
                            // the weight card: the weight is drawn once.
                            JourneyOverview(presentation: journeyPresentation, entries: journeyEntries,
                                            isLoading: journeyWeightPending,
                                            weightRetry: journeyWeightFailed ? retry : nil)
                        }
                        if let clinicalFull { ClinicalFullEntryCard(model:clinicalFull) }
                        if let journeySocial { JourneySocialEntryCard(coordinator: journeySocial) }
                        if journeyEntries == nil, model.state.presentation.value == nil,
                           let weightState = model.profileWeight.state {
                            ProfileWeightCard(state: weightState, language: language, retryAction: retry)
                        }
                        if journeyEntries == nil, let snapshot = model.state.presentation.value {
                            ProgressHighlights(
                                presentation: ProgressPresentation(snapshot: snapshot, language: language)
                            )
                        }
                        // The charts sit beside the snapshot: a day with
                        // records has trends even before any gamification.
                        ProgressTrendsSection(
                            model: model.trends,
                            showsBlock7700: model.state.presentation.value?.blockPresentationPolicy.showsBlock ?? false,
                            showsWeight: journeyEntries == nil
                        )
                        FeatureReadStateView(state: model.state, retryAction: retry) { snapshot in
                            let presentation = ProgressPresentation(snapshot: snapshot, language: language)
                            VStack(alignment: .leading, spacing: BodyFlowSpacing.lg) {
                                ProgressContentView(
                                    presentation: presentation,
                                    selectedTab: $selectedTab,
                                    profileWeightState: model.profileWeight.state,
                                    retryProfileWeight: retry,
                                    // Journey's overview already shows these.
                                    omitted: journeyEntries == nil
                                        ? [] : ProgressContentOmission.covered(by: journeyPresentation)
                                )
                                // Journey draws the block in its overview.
                                if presentation.blockPolicy.showsBlock, journeyEntries == nil {
                                    NavigationLink(value: AppRoute.progress(.block7700)) {
                                        BodyFlowCard(surface: .card) {
                                            FeatureActionLabel(
                                                title: copy("progress.block.title"),
                                                detail: copy("progress.block.action.detail"),
                                                systemImage: BodyFlowSymbol.block.systemName
                                            )
                                        }
                                    }
                                    .buttonStyle(.bodyFlowRow)
                                    .accessibilityIdentifier("progress.block.detail")
                                    .bodyFlowZoomSource(.progress(.block7700))
                                }
                            }
                        }
                    }
                    .padding(BodyFlowSpacing.md)
                    // Vertical scrolling only, whatever the charts measure.
                    .containerRelativeFrame(.horizontal)
                }
                .refreshable { await model.retry(); await clinicalFull?.loadEntry() }
            }
        }
        .navigationTitle(navigationTitle ?? copy("progress.navigation.title"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: selectedTab) {
            guard selectedTab == .progress else { return }
            await model.load()
        }
    }

    /// Independently available profile data or recovery must be usable even
    /// while the progress endpoint is still pending.
    private var awaitsBothInitialReads: Bool {
        if clinicalFull != nil || journeySocial != nil { return false }
        guard model.state.presentation.fullScreenState == .loading else { return false }
        switch model.profileWeight.state {
        case nil, .idle?, .loading?: return true
        default: return false
        }
    }

    private func retry() {
        Task { await model.retry() }
    }

    /// Neither weight source has answered yet: Journey shows a placeholder,
    /// never "Não disponível".
    private var journeyWeightPending: Bool {
        guard model.profileWeight.state?.presentation.value == nil,
              model.state.presentation.value == nil else { return false }
        switch model.profileWeight.state {
        case nil, .idle?, .loading?: return model.state.presentation.fullScreenState == .loading
        default: return false
        }
    }

    private var journeyWeightFailed: Bool {
        switch model.profileWeight.state {
        case .failed?, .offline?: return true
        default: return false
        }
    }

    private var journeyPresentation: JourneyPresentation {
        let trends: TrendsSnapshot? = if case let .loaded(snapshot) = model.trends.state { snapshot } else { nil }
        return JourneyPresentation(
            snapshot: model.state.presentation.value,
            profile: model.profileWeight.state?.presentation.value,
            trends: trends,
            language: language,
            serverLocalDate: serverLocalDate
        )
    }

    private var language: SupportedAppLanguage {
        BodyFlowPresentationLanguage.resolve(locale)
    }

    private func copy(_ key: String.LocalizationValue) -> String {
        ProgressCopy.string(key, language: language)
    }
}

#Preview("Progresso · Loaded") {
    NavigationStack {
        ProgressRootView(
            model: ProgressViewModel(provider: AppDependencies.scaffold().progress),
            selectedTab: .constant(.progress)
        )
    }
    .environment(AppRouter())
    .installAppDependencies(AppDependencies.scaffold())
}


@MainActor
private struct ProfileWeightCard: View {
    let state: FeatureReadState<ProfileWeightSnapshot>
    let language: SupportedAppLanguage
    let retryAction: @MainActor () -> Void

    var body: some View {
        BodyFlowCard(surface: .card) {
            ProfileWeightContent(state: state, language: language, retryAction: retryAction)
        }
    }
}
