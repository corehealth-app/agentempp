import SwiftUI

@MainActor
struct ProgressRootView: View {
    let model: ProgressViewModel
    @Binding var selectedTab: AppTab
    var clinicalFull: ClinicalFullModel? = nil
    var journeySocial: JourneySocialShellCoordinator? = nil
    var navigationTitle: String? = nil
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
                    VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
                        if model.state.presentation.value == nil, let weightState = model.profileWeight.state {
                            ProfileWeightCard(state: weightState, language: language, retryAction: retry)
                        }
                        FeatureReadStateView(state: model.state, retryAction: retry) { snapshot in
                            let presentation = ProgressPresentation(snapshot: snapshot, language: language)
                            ProgressContentView(
                                presentation: presentation,
                                selectedTab: $selectedTab,
                                profileWeightState: model.profileWeight.state,
                                retryProfileWeight: retry,
                                supplementary: AnyView(supplementary(showsBlock: presentation.blockPolicy.showsBlock))
                            )
                        }
                        // The charts and entry cards do not depend on the
                        // snapshot: a day with records has trends even before
                        // any gamification, so they stay when it is missing.
                        if model.state.presentation.value == nil {
                            supplementary(showsBlock: false)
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

    /// Entry cards, the charts (Thiago's "Ver gráficos e medidas") and the
    /// block detail link, after the patient's numbers.
    @ViewBuilder
    private func supplementary(showsBlock: Bool) -> some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
            if let clinicalFull { ClinicalFullEntryCard(model: clinicalFull) }
            if let journeySocial { JourneySocialEntryCard(coordinator: journeySocial) }
            ProgressTrendsSection(model: model.trends, showsBlock7700: showsBlock)
            if showsBlock {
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
