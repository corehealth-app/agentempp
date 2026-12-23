import SwiftUI

@MainActor
struct PlanRootView: View {
    let model: PlanViewModel
    @Binding var selectedTab: AppTab
    var drafts: PlanDraftsModel? = nil
    var supportsImport = false
    @Environment(\.locale) private var locale
    @Environment(AppRouter.self) private var router

    var body: some View {
        ZStack {
            BodyFlowColor.background.ignoresSafeArea()
            PlanReadContent(
                model: model, style: .overview, showsDetailLink: true,
                drafts: drafts, supportsImport: supportsImport,
                askFlow: {
                    // A dúvida vai para a conversa do Flow, já com o campo aberto.
                    selectedTab = .register
                    router.navigate(to: .flowConversation(.text), in: .register)
                }
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AppTab.plan.rootAccessibilityIdentifier)
        .refreshable {
            await model.retry()
            await drafts?.load()
        }
        .navigationTitle(copy("plan.navigation.title"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: selectedTab) {
            guard selectedTab == .plan else { return }
            await model.load()
            await drafts?.load()
        }
    }

    private var language: SupportedAppLanguage {
        BodyFlowPresentationLanguage.resolve(locale)
    }

    private func copy(_ key: String.LocalizationValue) -> String {
        PlanCopy.string(key, language: language)
    }
}

/// How a loaded plan is drawn. The Plan tab and its detail follow the
/// design of 22/12; the training screens and the conversational layout keep
/// the label/value cards of `PlanContentView`.
enum PlanReadStyle: Equatable, Sendable { case cards, overview, detail }

@MainActor
struct PlanReadContent: View {
    let model: PlanViewModel
    var scope: PlanContentScope = .all
    var style: PlanReadStyle = .cards
    var showsDetailLink = false
    var drafts: PlanDraftsModel? = nil
    var supportsImport = false
    /// "Tirar uma dúvida com o Flow": só na aba Plano, que sabe trocar de aba.
    var askFlow: (() -> Void)? = nil
    @Environment(\.locale) private var locale

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: BodyFlowSpacing.lg) {
                    if let drafts, showsDrafts {
                        // Drafts and import remain reachable alongside every
                        // read state, even when twenty drafts fill many screens.
                        PlanDraftsSection(model: drafts, supportsImport: supportsImport)
                    }
                    readContent(availableHeight: geometry.size.height)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var showsDrafts: Bool {
        scope == .all && (drafts.map { !$0.drafts.isEmpty || supportsImport } ?? false)
    }

    @ViewBuilder
    private func readContent(availableHeight: CGFloat) -> some View {
        let presentation = model.state.presentation
        if presentation.fullScreenState == .loading {
            BodyFlowFeatureSkeleton(kind: .plan, isEmbedded: true)
        } else if let screenState = presentation.fullScreenState {
            ScreenStateView(state: screenState, retryAction: retry, isEmbedded: true)
                .frame(minHeight: showsDrafts ? 0 : availableHeight)
        } else if let snapshot = presentation.value {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.lg) {
                if presentation.showsStaleBanner {
                    FeatureStaleRecovery(retry: retry)
                }

                let plan = PlanPresentation(snapshot: snapshot, language: language)
                if plan.isEmpty(in: scope) {
                    ScreenStateView(state: .empty, retryAction: retry, isEmbedded: true)
                        .frame(minHeight: availableHeight)
                } else {
                    switch style {
                    case .cards:
                        PlanContentView(presentation: plan, scope: scope)
                    case .overview:
                        PlanOverviewContent(presentation: overview(snapshot))
                    case .detail:
                        PlanDetailContent(presentation: overview(snapshot))
                    }
                }

                if showsDetailLink {
                    NavigationLink(value: AppRoute.plan(.detail)) {
                        BodyFlowCard {
                            FeatureActionLabel(
                                title: overviewCopy.detailLinkTitle,
                                detail: overviewCopy.detailLinkDetail,
                                systemImage: BodyFlowSymbol.planDetails.systemName
                            )
                        }
                    }
                    .buttonStyle(.bodyFlowRow)
                    .accessibilityIdentifier("plan.detail")
                }

                if let askFlow {
                    Button(action: askFlow) {
                        BodyFlowCard {
                            FeatureActionLabel(
                                title: overviewCopy.askFlowTitle,
                                detail: overviewCopy.askFlowDetail,
                                systemImage: BodyFlowSymbol.flow.systemName
                            )
                        }
                    }
                    .buttonStyle(.bodyFlowRow)
                    .accessibilityIdentifier("plan.ask-flow")
                }
            }
            .padding(BodyFlowSpacing.md)
        }
    }

    private func retry() {
        Task { await model.retry() }
    }

    private func overview(_ snapshot: PlanSnapshot) -> PlanOverviewPresentation {
        PlanOverviewPresentation(snapshot: snapshot, language: language)
    }

    private var overviewCopy: PlanOverviewCopy {
        PlanOverviewCopy(language: language)
    }

    private var language: SupportedAppLanguage {
        BodyFlowPresentationLanguage.resolve(locale)
    }
}
