import SwiftUI

@MainActor
struct AppShellView: View {
    @State private var selectedTab = AppTab.today
    @State private var keyboardVisible = false
    @State private var router = AppRouter()
    @State private var invalidationCenter: FeatureInvalidationCenter
    @State private var mealRecordSessions: MealRecordShellSessionCoordinator
    @State private var todayViewModel: TodayViewModel
    @State private var planViewModel: PlanViewModel
    @State private var nutritionViewModel: NutritionWindowModel
    @State private var trainingViewModel: TrainingWindowModel
    @State private var progressViewModel: ProgressViewModel
    @State private var historyViewModel: HistoryViewModel
    @State private var historyCoordinator: HistoryFeatureCoordinator
    @State private var todayRecommendationsViewModel: TodayRecommendationsViewModel
    @State private var todayMascotViewModel: MascotExperienceViewModel
    @State private var todayWeekViewModel: TodayWeekViewModel
    @State private var flowChatModel: FlowChatModel
    @State private var contentCoverEnvironment: ContentCoverEnvironment
    @State private var localReminders: LocalReminderModel?
    @State private var flowMealReminder: FlowMealReminderModel?
    @State private var flowMealPush: FlowMealPushModel?
    @State private var planDraftsModel: PlanDraftsModel?
    @State private var currentObjectiveModel: CurrentObjectiveModel?
    @State private var clinicalFullModel: ClinicalFullModel?
    @State private var tutorialPresentation: GuidedTutorialPresentation?
    @State private var tour: GuidedTourModel?
    @State private var tipsShownThisSession = 0
    /// Counts the user's own taps on the tab bar; programmatic changes
    /// (a tour step, a reminder route) never tick.
    @State private var tabTaps = 0
    /// Counts finished tours (not skipped ones) for the celebration burst.
    @State private var tourFinishes = 0
    /// One namespace for the card → detail zoom of every stack.
    @Namespace private var zoomNamespace
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.bodyFlowReduceMotion) private var reduceMotion
    let navigationLayout: AppNavigationLayout
    let userID: String
    let dependencies: AppDependencies
    let sessionOwner: Prompt14SessionOwner
    let accountEmail: String?
    /// The root's sign-out for a real account; nil keeps the demonstration
    /// without an account action.
    let signOut: (@MainActor () async -> Void)?
    let mealRecordContext: MealRecordReadyContext?
    let mealRecordRecoveryAvailability: MealRecordRecoveryAvailability
    let recoverMealRecord: (@MainActor () async -> Void)?
    /// Explicit candidate injection only. The existing navigation gate and
    /// release factory remain unchanged; no demo sender is substituted.
    let conversationModel: FlowConversationModel?
    let conversationCapture: FlowConversationCaptureCapability?

    init(
        userID: String,
        dependencies: AppDependencies,
        sessionOwner: Prompt14SessionOwner,
        accountEmail: String? = nil,
        signOut: (@MainActor () async -> Void)? = nil,
        mealRecordContext: MealRecordReadyContext? = nil,
        mealRecordRecoveryAvailability: MealRecordRecoveryAvailability = .unavailable,
        recoverMealRecord: (@MainActor () async -> Void)? = nil,
        conversationModel: FlowConversationModel? = nil,
        conversationCapture: FlowConversationCaptureCapability? = nil
    ) {
        self.userID = userID
        self.dependencies = dependencies
        self.sessionOwner = sessionOwner
        self.accountEmail = accountEmail
        self.signOut = signOut
        self.mealRecordContext = mealRecordContext
        self.mealRecordRecoveryAvailability = mealRecordRecoveryAvailability
        self.recoverMealRecord = recoverMealRecord
        self.conversationModel = conversationModel
        self.conversationCapture = conversationCapture
        let launch = AppLaunchConfiguration.current()
        // A real source was composed only from the actual non-demo family;
        // Debug's generic launch resolver otherwise still describes a demo.
        let shellMode: AppRuntimeMode = dependencies.flowConversationSessions != nil
            ? .releaseUnavailable : launch.mode
        // Design de 22/12: as 5 abas valem para todas as contas, com o Flow no
        // centro. O layout de 4 abas continua no código (e nos testes que travam
        // `resolve`), mas a conversa real não o liga mais.
        let layout = AppNavigationLayout.current(runtimeMode: shellMode,
            presentsRealAccountIdentity: dependencies.presentsRealAccountIdentity)
        self.navigationLayout = layout
        _router = State(initialValue: AppRouter(layout: layout))
        #if DEBUG
        if launch.mode == .demo, launch.block7700Scenario != nil,
           ProcessInfo.processInfo.arguments.contains("--ui-testing-block-direct-detail") {
            let fixtureRouter = AppRouter(layout: layout)
            fixtureRouter.navigate(to: .progress(.block7700), in: .progress)
            _router = State(initialValue: fixtureRouter)
            _selectedTab = State(initialValue: .progress)
        }
        // QA (capturas): abre direto na home do Flow, a aba do meio.
        if ProcessInfo.processInfo.arguments.contains("--ui-testing-flow-home") {
            _selectedTab = State(initialValue: .register)
        }
        #endif
        let invalidationCenter = FeatureInvalidationCenter()
        _invalidationCenter = State(initialValue: invalidationCenter)
        _mealRecordSessions = State(initialValue: MealRecordShellSessionCoordinator(
            time: dependencies.timeProvider, keys: dependencies.idempotencyKeyProvider,
            invalidation: invalidationCenter
        ))
        _todayViewModel = State(
            initialValue: TodayViewModel(provider: sessionOwner.today)
        )
        _planViewModel = State(
            initialValue: PlanViewModel(provider: sessionOwner.plan)
        )
        _nutritionViewModel = State(initialValue: NutritionWindowModel(provider: sessionOwner.nutrition,
            expectedAuthUserID: UUID(uuidString: userID), isCurrent: { [weak sessionOwner] in
                sessionOwner?.isInvalidated == false
            }))
        _trainingViewModel = State(initialValue: TrainingWindowModel(provider: sessionOwner.training,
            expectedAuthUserID: UUID(uuidString: userID), isCurrent: { [weak sessionOwner] in
                sessionOwner?.isInvalidated == false
            }))
        _progressViewModel = State(
            initialValue: ProgressViewModel(provider: sessionOwner.progress)
        )
        _todayWeekViewModel = State(
            initialValue: TodayWeekViewModel(provider: sessionOwner.progress)
        )
        let historyModel = HistoryViewModel(provider: sessionOwner.history)
        _historyViewModel = State(initialValue: historyModel)
        _historyCoordinator = State(
            initialValue: HistoryFeatureCoordinator(model: historyModel)
        )
        _todayRecommendationsViewModel = State(
            initialValue: TodayRecommendationsViewModel(
                listing: sessionOwner.contentListing,
                stateRecorder: sessionOwner.contentState,
                keyProvider: dependencies.idempotencyKeyProvider,
                timeProvider: dependencies.timeProvider,
                invalidationCenter: invalidationCenter,
                coverLoader: sessionOwner.coverLoader
            )
        )
        _todayMascotViewModel = State(
            initialValue: MascotExperienceViewModel(
                provider: sessionOwner.coachExperience
            )
        )
        _flowChatModel = State(
            initialValue: FlowChatModel(
                userID: userID,
                // A conta com conversa real nunca escreve pelo chat antigo.
                provider: layout == .conversationalPreview || dependencies.flowConversationSessions != nil
                    ? ReadOnlyFlowChatRepository(source: dependencies.flowChat) : dependencies.flowChat,
                keyProvider: dependencies.idempotencyKeyProvider
            )
        )
        _contentCoverEnvironment = State(
            initialValue: ContentCoverEnvironment.make(
                loader: sessionOwner.coverLoader,
                session: ContentCoverSessionToken(),
                invalidationCenter: invalidationCenter
            )
        )
        _planDraftsModel = State(initialValue: dependencies.planDrafts.map {
            PlanDraftsModel(provider: $0.drafts)
        })
        _currentObjectiveModel = State(initialValue: sessionOwner.currentObjective.map {
            CurrentObjectiveModel(userID: userID, provider: $0, firstPhase: dependencies.clinicalFirstPhase.map {
                ClinicalFirstPhaseModel(userID: userID, provider: $0, keyProvider: dependencies.idempotencyKeyProvider)
            })
        })
        _clinicalFullModel = State(initialValue: dependencies.clinicalFull.map {
            ClinicalFullModel(userID:userID,provider:$0,keyProvider:dependencies.idempotencyKeyProvider,photoCapability:dependencies.reevaluationPhotoCapture)
        })
        let timeZoneStore = dependencies.patientTimeZoneStore
        _flowMealReminder = State(initialValue: dependencies.flowMealReminders.map { source in
            FlowMealReminderModel {
                let transport = try await source.scopedTransport(expectedUserID: userID)
                return MobileFlowMealReminderRepository(transport: transport)
            }
        })
        _flowMealPush = State(initialValue: dependencies.flowMealReminders.flatMap { source in
            source.pushEnvironment.map { environment in
                FlowMealPushModel(ownerKey: LocalReminderPlanner.ownerKey(for: userID.lowercased()),
                                  environment: environment) {
                    let transport = try await source.scopedTransport(expectedUserID: userID)
                    return MobileFlowMealPushRepository(transport: transport)
                }
            }
        })
        _localReminders = State(initialValue: dependencies.localReminders.map { capability in
            LocalReminderModel(
                userID: userID,
                sources: LocalReminderSources(reminders: capability.sources.reminders,
                    routine: capability.sources.routine, progress: sessionOwner.progress),
                scheduler: capability.scheduler,
                optIn: capability.optIn,
                timeZone: { timeZoneStore.current },
                timeZoneSettled: { timeZoneStore.isSettled },
                // Reminders follow the real clock, never a fixture clock.
                now: { Date() },
                language: BodyFlowPresentationLanguage.resolve(.current)
            )
        })
    }

    var body: some View {
        let originalMealRecordContext = mealRecordContext
        let originalMealRecordOwner = sessionOwner
        return shell
#if DEBUG
        .task {
            guard ProcessInfo.processInfo.arguments.contains("--ui-testing-prompt13-stale-offline") else {
                return
            }
            await historyViewModel.load(revision: 0)
            await historyViewModel.retry()
        }
#endif
        .background {
            BodyFlowKeyboardObserver { keyboardVisible = $0 }
            .frame(width: 0, height: 0)
        }
        .background { tutorialSheetPresenter }
        .environment(router)
        .environment(
            \.contentCoverEnvironment,
            contentCoverEnvironment
        )
        .sheet(item: presentedSheetBinding) { sheet in
            if case .registration(.training, _, _) = sheet, dependencies.presentsRealAccountIdentity {
                WorkoutRegistrationSessionSheet(sheet: sheet, owner: sessionOwner,
                    dependencies: dependencies, invalidationCenter: invalidationCenter)
                    .environment(router)
            } else {
                RegistrationSheet(sheet: sheet, dependencies: dependencies,
                    invalidationCenter: invalidationCenter)
                    .environment(router)
            }
        }
        .task(id: sessionOwner.workoutRegistrationContext?.activation) {
            guard sessionOwner.workoutRegistrationContext != nil else { return }
            await localReminders?.refresh()
        }
        .task {
            let routedReminder = routePendingReminderTap()
            offerTutorialIfEligible(afterRoutingReminder: routedReminder)
            guard let localReminders else { return }
            // Session start: after `/me` settles the documented time zone.
            await sessionOwner.awaitPatientTimeZoneResolution()
            await localReminders.refresh()
        }
        .task { await flowMealPush?.refresh() }
        .task(id: originalMealRecordContext?.activation) {
            guard !Task.isCancelled else { return }
            mealRecordSessions.synchronize(context: originalMealRecordContext, owner: originalMealRecordOwner)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            routePendingReminderTap()
            Task { await flowMealPush?.refresh() }
            guard let localReminders else { return }
            Task {
                // Settles a zone `/me` could not answer offline and follows a
                // change of the documented zone, then re-syncs.
                await sessionOwner.refreshPatientTimeZone()
                await localReminders.refresh()
            }
        }
        .onChange(of: activeConversationModel?.savedEffectRevision) { _, revision in
            guard navigationLayout == .conversationalPreview || hasRealConversation,
                  revision != nil, revision != 0,
                  !sessionOwner.isInvalidated, let conversationModel = activeConversationModel,
                  conversationModel.acceptedIdentity?.authUserID == UUID(uuidString: sessionOwner.userID) else { return }
            // A verified factual ACK invalidates the official readers. Their
            // independent refresh failure never revokes or repeats that ACK.
            // Only Today is read again here: History reads its new revision
            // itself when it is on screen (`MainHistoryView`'s task), so a
            // record no longer costs a history request nobody is looking at.
            invalidationCenter.record(.registrationConfirmed)
            let todayRevision = invalidationCenter.revision(for: .today)
            Task { await todayViewModel.load(revision: todayRevision) }
        }
        .onChange(of: invalidationCenter.revision(for: .routineList(kind: .supplement))) {
            Task { await localReminders?.refresh() }
        }
        .onChange(of: invalidationCenter.revision(for: .routineList(kind: .medication))) {
            Task { await localReminders?.refresh() }
        }
        .onChange(of: LocalReminderRouteInbox.shared.pending) {
            routePendingReminderTap()
        }
        .onChange(of: currentObjectiveModel?.firstPhase?.confirmation?.confirmationID) { _, receipt in
            guard receipt != nil, !sessionOwner.isInvalidated else { return }
            refreshClinicalReaders()
        }
        .onChange(of: clinicalFullModel?.confirmation?.reviewID) { _, receipt in
            guard receipt != nil, !sessionOwner.isInvalidated else { return }
            refreshClinicalReaders()
        }
        .onChange(of: clinicalFullModel?.healthReceipt?.receiptID) { _, receipt in
            guard receipt != nil, !sessionOwner.isInvalidated else { return }
            refreshClinicalReaders()
        }
        .onChange(of: tutorialFacts) {
            guard !sessionOwner.isInvalidated else { return }
            tour?.updateFacts(tutorialFacts, ownerKey: tutorialOwnerKey)
        }
        .onDisappear {
            flowMealReminder?.dismiss()
            flowMealPush?.endSession()
            mealRecordSessions.endSession()
            router.reset()
            flowChatModel.invalidate()
            planDraftsModel?.invalidate()
            currentObjectiveModel?.invalidate()
            clinicalFullModel?.invalidate()
            sessionOwner.invalidateSynchronously()
            localReminders?.endSession()
        }
    }

    private func refreshClinicalReaders() {
        flowChatModel.suspendClinicalPresentationUntilRefresh()
        Task {
            guard !sessionOwner.isInvalidated else { return }
            async let today: Void = todayViewModel.retry()
            async let plan: Void = planViewModel.load()
            async let progress: Void = progressViewModel.load()
            async let objective: Void = currentObjectiveModel?.load() ?? ()
            _ = await (today, plan, progress, objective)
        }
    }

    /// The five stacks, with the guided tour drawn over them. Split from
    /// `body` so the type checker handles each chain on its own.
    private var shell: some View {
        tabs
            // The guided tour draws over the real screen and its tab bar.
            .overlayPreferenceValue(GuidedTourAnchorKey.self) { anchors in
                tourOverlay(anchors: anchors)
            }
            .animation(BodyFlowMotion.animation(.content, reduceMotion: reduceMotion), value: tour == nil)
            .onChange(of: tour?.index) { followTourStep() }
            .onChange(of: selectedTab) {
                guard selectedTab == .register else { return }
                offerContextualTip(.mealCommand)
            }
            .onChange(of: router.path(for: .today).last) {
                guard router.path(for: .today).last == .flowChat else { return }
                offerContextualTip(.flowComposer)
            }
    }

    private var tabs: some View {
        TabView(selection: tabSelection) {
            ForEach(navigationLayout.visibleTabs) { tab in
                Tab(
                    navigationLayout.title(for: tab, language: presentationLanguage),
                    systemImage: navigationLayout.systemImage(for: tab),
                    value: tab
                ) {
                    navigationStack(for: tab)
                }
                // The visible PerformeNavigationButton owns this identifier.
                // Reusing it on the hidden system tab creates a second target.
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .tint(BodyFlowColor.accent)
        // One tick per tap on the bar, from the shell (the bar is drawn once per stack).
        .sensoryFeedback(BodyFlowHaptics.Tap.selection, trigger: tabTaps)
        .environment(\.bodyFlowZoomNamespace, zoomNamespace)
        // Finishing the tour (not skipping it) earns a short burst.
        .bodyFlowCelebration({ $0 > 0 ? .progress : nil }, trigger: tourFinishes)
        // Today scrolls its spotlighted control into view for the tour.
        .environment(\.guidedTourFocus, tour?.current.target)
    }

    @ViewBuilder
    private func tourOverlay(anchors: [GuidedTourTarget: Anchor<CGRect>]) -> some View {
        if let tour {
            GeometryReader { proxy in
                GuidedTourOverlay(model: tour, anchors: anchors, proxy: proxy) { outcome in
                    endTour(tour, outcome: outcome)
                }
            }
            .ignoresSafeArea()
            // Fades in; leaves at once, so a tap right after the tour never
            // lands on a dim layer that is still fading.
            .transition(.asymmetric(
                insertion: BodyFlowMotion.stateTransition(reduceMotion: reduceMotion),
                removal: .identity
            ))
        }
    }

    /// Each step is shown on its own tab (a replay from Profile starts on
    /// Today); the stacks underneath are untouched.
    private func followTourStep() {
        guard let tour else { return }
        if selectedTab != tour.current.tab { selectedTab = tour.current.tab }
    }

    /// Its own presenter, so it never competes with the registration sheet;
    /// it is only offered while no sheet is shown.
    private var tutorialSheetPresenter: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .sheet(item: $tutorialPresentation) { presentation in
                GuidedTutorialView(
                    presentation: presentation,
                    steps: GuidedTutorialContent.steps(facts: tutorialFacts)
                ) { outcome in
                    recordTutorial(outcome, for: presentation)
                }
                .installAppDependencies(dependencies)
            }
    }

    /// Opens a tapped reminder only for this session's owner; a tap of
    /// another account is discarded unopened, and nothing is recorded.
    @discardableResult
    private func routePendingReminderTap() -> Bool {
        let flowOwnerKey = flowMealReminder != nil
            ? UUID(uuidString: userID).map { LocalReminderPlanner.ownerKey(for: $0.uuidString.lowercased()) }
            : nil
        guard !sessionOwner.isInvalidated,
              let tap = LocalReminderRouteInbox.shared.take(
                  ownerKey: LocalReminderPlanner.ownerKey(for: userID),
                  flowOwnerKey: flowOwnerKey
              ) else { return false }
        // The reminder's screen wins over the tour, which only closes; it is
        // not the user's answer, so it is offered again next time.
        if let tutorialPresentation {
            recordTutorial(.interrupted, for: tutorialPresentation)
        }
        if let tour {
            endTour(tour, outcome: .interrupted)
        }
        selectedTab = .today
        router.popToRoot(in: .today)
        switch tap.destination {
        case let .routineItem(kind, itemID):
            router.navigate(
                to: .routine(RoutineRoute(kind: kind, itemID: itemID, destination: .detail)),
                in: .today
            )
        case let .flowMealGap(noticeID):
            flowMealReminder?.open(noticeID)
        case .today:
            break
        }
        return true
    }

    private var tutorialOwnerKey: String {
        LocalReminderPlanner.ownerKey(for: userID)
    }

    private var tutorialFacts: GuidedTutorialFacts {
        GuidedTutorialFacts(
            // The same condition the meal screen uses to offer photo/audio.
            mealMedia: dependencies.mealCapture.map { $0.media != nil && $0.uploader != nil } ?? false,
            planDrafts: dependencies.planDrafts != nil,
            planImport: dependencies.planDrafts?.supportsImport == true,
            reminders: localReminders != nil,
            // Profile shows "Sair da conta" only with both.
            realAccount: accountEmail != nil && signOut != nil,
            showsBlock7700: !sessionOwner.isInvalidated
                && (todayViewModel.state.presentation.value?.blockPresentationPolicy.showsBlock ?? false),
            // Same availability as Profile's row and the route's model.
            currentObjective: currentObjectiveModel != nil,
            confirmedMealEditing: GuidedTutorialFacts.confirmedMealEditingIsAvailable(
                source: dependencies.mealRecordBindingSource,
                context: mealRecordContext, owner: sessionOwner)
        )
    }

    /// The first eligible entry offers the tour once; it never covers a
    /// sheet or a reminder being opened, and never moves the user's tab.
    private func offerTutorialIfEligible(afterRoutingReminder routedReminder: Bool) {
        guard navigationLayout == .legacy, !hasRealConversation, !sessionOwner.isInvalidated,
              tutorialPresentation == nil else { return }
        let capability = dependencies.guidedTutorial
        guard GuidedTutorialOffer.shouldOffer(
            status: capability.store.status(ownerKey: tutorialOwnerKey),
            offersOnFirstEntry: capability.offersOnFirstEntry,
            isPresentingSheet: router.presentedSheet != nil,
            hasPendingRoute: routedReminder
        ) else { return }
        if prefersTextTour {
            tutorialPresentation = GuidedTutorialPresentation(
                origin: .firstEntry,
                ownerKey: tutorialOwnerKey
            )
        } else {
            startTour(origin: .firstEntry)
        }
    }

    private func presentTutorialFromProfile() {
        guard !sessionOwner.isInvalidated,
              tutorialPresentation == nil, tour == nil,
              router.presentedSheet == nil else { return }
        if prefersTextTour {
            tutorialPresentation = GuidedTutorialPresentation(
                origin: .profile,
                ownerKey: tutorialOwnerKey
            )
        } else {
            startTour(origin: .profile)
        }
    }

    /// VoiceOver reads the text tour; everyone else gets the spotlight tour.
    private var prefersTextTour: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(GuidedTutorialCapability.textTourTestArgument) {
            return true
        }
        #endif
        return UIAccessibility.isVoiceOverRunning
    }

    /// The spotlight tour points at Today's real controls, so a replay asked
    /// for from Profile moves to Today's root and comes back at the end.
    private func startTour(origin: GuidedTourModel.Origin) {
        let model = GuidedTourModel(
            steps: GuidedTourContent.steps(facts: tutorialFacts),
            origin: origin,
            ownerKey: tutorialOwnerKey,
            returnTab: selectedTab,
            isSessionActive: { [weak owner = sessionOwner] in
                owner?.isInvalidated == false
            }
        )
        if origin == .profile {
            router.popToRoot(in: .today)
            selectedTab = .today
        }
        tour = model
    }

    /// One contextual tip per control, once per account, at most three per
    /// session, and never over a running tour or a sheet.
    private func offerContextualTip(_ target: GuidedTourTarget) {
        let capability = dependencies.guidedTutorial
        guard navigationLayout == .legacy, !hasRealConversation, capability.offersOnFirstEntry, !prefersTextTour,
              tour == nil, tutorialPresentation == nil, router.presentedSheet == nil,
              tipsShownThisSession < GuidedTourContent.tipsPerSession,
              !capability.store.hasShownTip(target, ownerKey: tutorialOwnerKey),
              let step = GuidedTourContent.tip(target),
              !sessionOwner.isInvalidated else { return }
        let ownerKey = tutorialOwnerKey
        Task { @MainActor in
            // The screen settles first, so the spotlight finds its control.
            try? await Task.sleep(for: .milliseconds(600))
            guard tour == nil, router.presentedSheet == nil, !sessionOwner.isInvalidated else { return }
            switch target {
            case .mealCommand: guard selectedTab == .register else { return }
            case .flowComposer: guard router.path(for: .today).last == .flowChat else { return }
            default: return
            }
            tipsShownThisSession += 1
            capability.store.markTipShown(target, ownerKey: ownerKey)
            tour = GuidedTourModel(
                steps: [step], origin: .tip, ownerKey: ownerKey, returnTab: selectedTab,
                isSessionActive: { [weak owner = sessionOwner] in
                    owner?.isInvalidated == false
                }
            )
        }
    }

    /// Records the answer for the account that opened the tour; a tip
    /// records nothing beyond having been shown. A replay returns to the
    /// tab it started from.
    private func endTour(_ model: GuidedTourModel, outcome: GuidedTutorialOutcome) {
        guard !sessionOwner.isInvalidated, model.isSessionActive(), tour === model else { return }
        if model.origin != .tip {
            guard GuidedTutorialOffer.record(
                outcome, ownerKey: model.ownerKey,
                store: dependencies.guidedTutorial.store,
                sessionIsActive: model.isSessionActive()
            ) else { return }
        }
        tour = nil
        if outcome == .finished { tourFinishes += 1 }
        if model.origin == .profile, outcome != .interrupted {
            selectedTab = model.returnTab
        }
    }

    /// Writes the answer for the account that opened the tour and closes only
    /// that presentation; a late answer never reaches another one.
    private func recordTutorial(
        _ outcome: GuidedTutorialOutcome,
        for presentation: GuidedTutorialPresentation
    ) {
        guard !sessionOwner.isInvalidated, tutorialPresentation?.id == presentation.id else { return }
        guard GuidedTutorialOffer.record(
            outcome, ownerKey: presentation.ownerKey,
            store: dependencies.guidedTutorial.store,
            sessionIsActive: !sessionOwner.isInvalidated
        ) else { return }
        tutorialPresentation = nil
    }

    private var presentedSheetBinding: Binding<AppSheet?> {
        Binding(
            get: { router.presentedSheet },
            set: { router.presentedSheet = $0 }
        )
    }

    @ViewBuilder
    private func navigationStack(for tab: AppTab) -> some View {
        NavigationStack(path: router.binding(for: tab)) {
            rootView(for: tab)
                .safeAreaInset(edge: .bottom, spacing: 0) { navigationBar(for: tab, atRoot: true) }
                .navigationDestination(for: AppRoute.self) { route in
                    zoomed(route) {
                        destination(for: route)
                            .safeAreaInset(edge: .bottom, spacing: 0) { navigationBar(for: tab, atRoot: false) }
                    }
                }
        }
        .toolbar(.hidden, for: .tabBar)
        // The arriving tab fades in and slides from the side it sits on in
        // the bar (300 ms spring; instant under Reduce Motion). Stacks, state
        // and the tab bar's native control are untouched.
        .opacity(selectedTab == tab ? 1 : 0)
        .offset(x: reduceMotion ? 0 : Self.tabSlideOffset(for: tab, selected: selectedTab, layout: navigationLayout))
        .animation(BodyFlowMotion.animation(.navigation, reduceMotion: reduceMotion), value: selectedTab)
        .accessibilityHidden(selectedTab != tab)
    }

    /// Routes whose card marks itself with `bodyFlowZoomSource`; only these
    /// grow from the card. Every other route keeps the standard push.
    nonisolated static let zoomRoutes: Set<AppRoute> = [
        .mainHistory,
        .detail(tab: .today, id: "daily-summary"),
        .progress(.block7700),
    ]

    @ViewBuilder
    private func zoomed<Content: View>(_ route: AppRoute, @ViewBuilder content: () -> Content) -> some View {
        if Self.zoomRoutes.contains(route) {
            content().navigationTransition(.zoom(sourceID: route, in: zoomNamespace))
        } else {
            content()
        }
    }

    nonisolated static let tabSlide: CGFloat = 16

    /// A hidden tab waits on the side it occupies in the bar relative to the
    /// selected one, so a change always slides in the direction of travel.
    nonisolated static func tabSlideOffset(for tab: AppTab, selected: AppTab, layout: AppNavigationLayout = .legacy) -> CGFloat {
        guard tab != selected,
              let position = layout.visibleTabs.firstIndex(of: tab),
              let current = layout.visibleTabs.firstIndex(of: selected) else { return 0 }
        return position < current ? -tabSlide : tabSlide
    }

    /// Reserve space on each actual screen, inside the native navigation
    /// controller boundary, so its own bottom composer receives the inset.
    @ViewBuilder private func navigationBar(for tab: AppTab, atRoot: Bool) -> some View {
        if !keyboardVisible {
            PerformeTabBar(
                selection: tabSelection,
                language: presentationLanguage,
                layout: navigationLayout,
                attachesTourTargets: navigationLayout == .legacy && atRoot && selectedTab == tab && router.path(for: tab).isEmpty,
                onUserSelect: { tabTaps += 1 }
            )
        }
    }

    private var presentationLanguage: SupportedAppLanguage {
        BodyFlowPresentationLanguage.resolve(locale)
    }

    /// The native bar selects visible roots; an old Profile selection opens its
    /// retained destination instead of selecting a hidden fifth TabView tag.
    private var tabSelection: Binding<AppTab> {
        Binding(get: { selectedTab }, set: { requested in
            if navigationLayout == .conversationalPreview && requested == .profile {
                selectedTab = router.openLegacyTab(.profile)
            } else { selectedTab = requested }
        })
    }

    @ViewBuilder
    private func rootView(for tab: AppTab) -> some View {
        if navigationLayout == .conversationalPreview {
            candidateRootView(for: tab)
                .toolbar { candidateToolbar(for: tab) }
        } else { legacyRootView(for: tab) }
    }

    @ViewBuilder
    private func candidateRootView(for tab: AppTab) -> some View {
        switch tab {
        case .today:
            // Entrega 3: the conversation's "Hoje" strip reads the same day summary.
            Group {
                if let conversationModel { FlowConversationView(model: conversationModel, capture: conversationCapture) }
                else if let coordinator = sessionOwner.flowConversation {
                    FlowConversationRootView(coordinator: coordinator, mealReminder: flowMealReminder)
                }
                else { FlowChatView(model: flowChatModel, allowsSending: false) }
            }
            .environment(todayViewModel)
            .task { await todayViewModel.load(revision: invalidationCenter.revision(for: .today)) }
        case .plan:
            NutritionWindowRootView(model: nutritionViewModel,
                revision: invalidationCenter.revision(for: .today), isSelected: selectedTab == .plan)
        case .register:
            TrainingWindowRootView(model: trainingViewModel, plan: planViewModel,
                revision: invalidationCenter.revision(for: .today), isSelected: selectedTab == .register,
                execution: sessionOwner.trainingExecution,
                entries: ConversationalDestinations.entries(on: .training,
                    registrationAvailable: registrationAvailable))
        case .progress:
            ProgressRootView(model: progressViewModel, selectedTab: tabSelection, clinicalFull: clinicalFullModel,
                journeySocial: sessionOwner.journeySocial,
                navigationTitle: navigationLayout.title(for: .progress, language: presentationLanguage),
                journeyEntries: ConversationalDestinations.entries(on: .journey,
                    registrationAvailable: registrationAvailable),
                serverLocalDate: todayViewModel.state.presentation.value?.localDate)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("screen.jornada")
        case .profile: legacyRootView(for: .profile)
        }
    }

    /// Conta com a conversa nova do Flow: o chat antigo fica só leitura e a
    /// conversa abre pela aba do meio.
    private var hasRealConversation: Bool { dependencies.flowConversationSessions != nil }

    /// A conversa aberta pela home do Flow: a real quando a conta a tem; sem
    /// ela (demonstração e contas fora da avaliação), o chat de sempre.
    @ViewBuilder
    private func flowConversationDestination(_ action: FlowHomeAction) -> some View {
        // The conversation's "Hoje" strip reads the same day summary the shell
        // already holds (as in the four-tab layout); nothing is read for it.
        Group {
            if let conversationModel {
                FlowConversationView(model: conversationModel, capture: conversationCapture, initialAction: action)
            } else if let coordinator = sessionOwner.flowConversation {
                FlowConversationRootView(coordinator: coordinator, mealReminder: flowMealReminder,
                                         initialAction: action)
            } else {
                FlowChatView(model: flowChatModel, allowsSending: navigationLayout == .legacy && !hasRealConversation,
                             initialAction: action)
            }
        }
        .environment(todayViewModel)
    }

    private var activeConversationModel: FlowConversationModel? {
        conversationModel ?? sessionOwner.flowConversation?.model
    }

    /// The four-tab top bar: Profile on every root and, on Flow, the day
    /// summary. The former "Mais" menu is gone; its entries now live on the
    /// surfaces listed in `ConversationalDestinations`.
    @ToolbarContentBuilder
    private func candidateToolbar(for tab: AppTab) -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if tab == .today {
                ForEach(ConversationalDestinations.entries(on: .flowToolbar)) { candidateToolbarLink($0) }
            }
            ForEach(ConversationalDestinations.entries(on: .rootToolbar)) { candidateToolbarLink($0) }
        }
    }

    @ViewBuilder
    private func candidateToolbarLink(_ entry: ConversationalEntry) -> some View {
        if case let .push(route) = entry.action {
            NavigationLink(value: route) {
                Label(verbatim: entry.title(presentationLanguage), symbol: entry.symbol)
            }
            .accessibilityIdentifier(entry.id)
        }
    }

    private var registrationAvailable: Bool { dependencies.isRegistrationAvailable }

    /// What Profile shows above its rows in the four-tab navigation: the
    /// readers the shell already holds, plus the entries that moved in from
    /// the former "Mais" menu. Nothing is read or computed for it.
    private var profileOverview: ProfileOverview {
        ProfileOverview(
            profile: progressViewModel.profileWeight.state?.presentation.value,
            progressPolicy: progressViewModel.state.presentation.value?.clinicalPolicy,
            today: todayViewModel.state.presentation.value,
            entries: ConversationalDestinations.entries(on: .profile,
                registrationAvailable: registrationAvailable),
            // Only `/profile`, and only when nothing was read yet; the
            // clinical policy comes from `/today`, which the shell holds.
            loadProfile: { [progressViewModel] in
                switch progressViewModel.profileWeight.state {
                case nil, .idle?: await progressViewModel.profileWeight.load()
                default: break
                }
            }
        )
    }

    private var legacyProfileTutorialAction: (@MainActor () -> Void)? {
        guard navigationLayout == .legacy, !hasRealConversation else { return nil }
        return { presentTutorialFromProfile() }
    }

    private var signOutWithReminderCleanup: (@MainActor () async -> Void)? {
        guard let signOut else { return nil }
        return {
            await flowMealPush?.prepareSignOut()
            await signOut()
            if !sessionOwner.isInvalidated {
                await flowMealPush?.resumeAfterSignOutAttempt()
            }
        }
    }

    @ViewBuilder
    private func legacyRootView(for tab: AppTab, isSecondary: Bool = false) -> some View {
        // Secondary roots retain their logical read lifecycle even when hosted
        // on another visible tab. User-driven selections still reach the shell.
        let logicalSelection = isSecondary && navigationLayout == .conversationalPreview
            ? Binding(get: { tab }, set: { tabSelection.wrappedValue = $0 }) : tabSelection

        switch tab {
        case .today:
            TodayRootView(
                model: todayViewModel,
                recommendations: todayRecommendationsViewModel,
                mascot: todayMascotViewModel,
                week: todayWeekViewModel,
                invalidationCenter: invalidationCenter,
                showsDemonstrationSummaryLink: TodayRootView.showsDemonstrationSummaryLink(
                    presentsRealAccountIdentity: dependencies.presentsRealAccountIdentity
                )
            )
        case .register:
            // Design de 22/12: a aba do meio é a home do Flow. Cada ação abre
            // a conversa já começada (`AppRoute.flowConversation`).
            // `RegisterRootView` continua no projeto (prévias e testes).
            FlowHomeView(
                today: todayViewModel,
                invalidationCenter: invalidationCenter,
                selectedTab: logicalSelection,
                // Empilhada pelo menu "Mais" do layout de 4 abas: abre a
                // conversa na pilha visível e mantém o voltar.
                secondaryHost: isSecondary && navigationLayout == .conversationalPreview ? selectedTab : nil
            )
        case .plan:
            PlanRootView(
                model: planViewModel,
                selectedTab: logicalSelection,
                drafts: planDraftsModel,
                supportsImport: dependencies.planDrafts?.supportsImport == true
            )
        case .progress:
            ProgressRootView(
                model: progressViewModel,
                selectedTab: logicalSelection,
                clinicalFull: clinicalFullModel
            )
        case .profile:
            ProfileRootView(
                userID: userID,
                accountEmail: accountEmail,
                coachExperienceProvider: sessionOwner.coachExperience,
                invalidationCenter: invalidationCenter,
                localReminders: localReminders,
                showTutorial: legacyProfileTutorialAction,
                showsCurrentObjective: currentObjectiveModel != nil,
                showsBilling: dependencies.billingSessionSource != nil,
                progress: progressViewModel,
                openProgress: { logicalSelection.wrappedValue = .progress },
                signOut: signOutWithReminderCleanup,
                overview: navigationLayout == .conversationalPreview ? profileOverview : nil
            )
        }
    }

    @ViewBuilder
    private func destination(for route: AppRoute) -> some View {
        switch route {
        case let .legacyRoot(tab):
            legacyRootView(for: tab, isSecondary: true)
        case .daySummary:
            TodayRootView(
                model: todayViewModel,
                recommendations: todayRecommendationsViewModel,
                mascot: todayMascotViewModel,
                week: todayWeekViewModel,
                invalidationCenter: invalidationCenter,
                showsDemonstrationSummaryLink: false,
                style: .daySummary(entries: ConversationalDestinations.entries(
                    on: .daySummary, registrationAvailable: registrationAvailable))
            )
        case .detail:
            FeatureDetailView(route: route)
        case .mainHistory:
            MainHistoryView(
                model: historyViewModel,
                invalidationCenter: invalidationCenter
            )
        case let .historyMealLog(rowID):
            MealRecordHistoryDestination(
                recordID: rowID,
                localRow: historyCoordinator.mealLogRow(for: route),
                context: mealRecordContext,
                owner: sessionOwner,
                sessions: mealRecordSessions,
                recoveryAvailability: mealRecordRecoveryAvailability,
                recover: recoverMealRecord,
                feedbackConfiguration: dependencies.presentsRealAccountIdentity
                    ? MealHistoryFeedbackConfiguration(recordID: rowID, context: sessionOwner.workoutRegistrationContext)
                    : nil
            )
        case .historyWorkout:
            let row = historyCoordinator.workoutLogRow(for: route)
            HistoryWorkoutDetailView(row: row,
                strengthQuestion: WorkoutStrengthQuestionFactory.configuration(
                    workoutID: row?.id, dependencies: dependencies,
                    context: sessionOwner.workoutRegistrationContext,
                    invalidationCenter: invalidationCenter))
        case let .routine(routineRoute):
            switch routineRoute.destination {
            case .list:
                RoutineListView(
                    kind: routineRoute.kind,
                    dependencies: dependencies,
                    invalidationCenter: invalidationCenter
                )
            case .detail:
                RoutineDetailRouteView(
                    route: routineRoute,
                    dependencies: dependencies,
                    invalidationCenter: invalidationCenter
                )
            case .history:
                RoutineHistoryView(
                    kind: routineRoute.kind,
                    itemID: routineRoute.itemID ?? "",
                    dependencies: dependencies,
                    invalidationCenter: invalidationCenter
                )
            }
        case .plan:
            PlanDetailView(provider: sessionOwner.plan)
        case .progress:
            Block7700DetailView(today: sessionOwner.today)
        case let .content(contentRoute):
            switch contentRoute {
            case let .library(initialSelection):
                LibraryRootView(
                    initialSelection: initialSelection,
                    sessionOwner: sessionOwner,
                    dependencies: dependencies,
                    invalidationCenter: invalidationCenter
                )
            case let .detail(publicationID, origin):
                PublishedContentDetailView(
                    publicationID: publicationID,
                    origin: origin,
                    detailProvider: sessionOwner.contentDetail,
                    stateRecorder: sessionOwner.contentState,
                    keyProvider: dependencies.idempotencyKeyProvider,
                    timeProvider: dependencies.timeProvider,
                    invalidationCenter: invalidationCenter,
                    coverLoader: sessionOwner.coverLoader
                )
            }
        case .mascot(.detail):
            MascotDetailView(
                provider: sessionOwner.coachExperience,
                invalidationCenter: invalidationCenter
            )
        case .flowChat:
            FlowChatView(model: flowChatModel, allowsSending: navigationLayout == .legacy && !hasRealConversation)
        case let .flowConversation(action):
            flowConversationDestination(action)
        case let .planDraft(route):
            if let capability = dependencies.planDrafts {
                PlanDraftReviewView(model: PlanDraftReviewModel(
                    draftID: route.draftID,
                    provider: capability.drafts,
                    timeProvider: dependencies.timeProvider,
                    keyProvider: dependencies.idempotencyKeyProvider,
                    planChanged: {
                        flowChatModel.consumeTurnDraft()
                        Task {
                            await planViewModel.retry()
                            await planDraftsModel?.load()
                        }
                    }
                ))
            } else {
                ScreenStateView(state: .unavailable, retryAction: {})
            }
        case .planImport:
            if let capability = dependencies.planDrafts {
                PlanImportView(
                    model: PlanImportModel(
                        capability: capability,
                        timeProvider: dependencies.timeProvider,
                        keyProvider: dependencies.idempotencyKeyProvider
                    ),
                    stager: MealMediaStager(staging: capability.staging),
                    openDraft: { draftID in
                        // The import screen gives its place to the review.
                        router.popToRoot(in: .plan)
                        router.navigate(
                            to: .planDraft(PlanDraftRoute(draftID: draftID, origin: .plan)),
                            in: .plan
                        )
                    }
                )
            } else {
                ScreenStateView(state: .unavailable, retryAction: {})
            }
        case .localReminders:
            if let localReminders {
                LocalRemindersView(model: localReminders, flowMealPush: flowMealPush)
            } else {
                ScreenStateView(state: .unavailable, retryAction: {})
            }
        case .billingPlans:
            BillingPlansDestination(owner: sessionOwner)
        case .currentObjective:
            if let currentObjectiveModel {
                CurrentObjectiveView(model: currentObjectiveModel)
            } else {
                ScreenStateView(state: .unavailable, retryAction: {})
            }
        }
    }
}

#Preview("App Shell · Loaded") {
    let dependencies = AppDependencies.scaffold()
    AppShellView(
        userID: "fixture-user",
        dependencies: dependencies,
        sessionOwner: Prompt14SessionOwner(
            userID: "fixture-user",
            dependencies: dependencies
        )
    )
        .installAppDependencies(dependencies)
}

/// Uses the real route ID. OFF/pending keeps History's existing read-only view.
/// Cache creation is an explicit view effect; body and initializers do no work.
@MainActor
struct MealRecordHistoryDestination: View {
    let recordID: String
    let localRow: HistoryMealLogRow?
    let context: MealRecordReadyContext?
    let owner: Prompt14SessionOwner
    let sessions: MealRecordShellSessionCoordinator
    var recoveryAvailability: MealRecordRecoveryAvailability = .unavailable
    var recover: (@MainActor () async -> Void)? = nil
    var feedbackConfiguration: MealHistoryFeedbackConfiguration? = nil
    @Environment(\.locale) private var recoveryLocale
    @State private var recoveryRequests = MealRecordRecoveryPresentationCoordinator()
    @State private var prepared: Prepared?

    private struct Prepared {
        let context: MealRecordReadyContext
        let model: MealRecordModel
    }
    private struct TaskID: Hashable {
        let recordID: String
        let activation: MealRecordAuthenticatedActivation?
        let owner: ObjectIdentifier
    }
    private var taskID: TaskID {
        TaskID(recordID: recordID, activation: context?.activation, owner: ObjectIdentifier(owner))
    }

    var body: some View {
        let originalTaskID = taskID
        let originalRecoveryRequest = recoveryRequests.current
        let originalRecoveryTaskID = recoveryRequests.taskID
        return Group {
            if let prepared, prepared.model.recordID == recordID,
               prepared.context.activation == context?.activation,
               prepared.context.capability === context?.capability,
               sessions.isCurrent(context: prepared.context, owner: owner) {
                MealRecordDetailView(model: prepared.model, localRow: localRow)
            } else {
                // An active C11 context will prepare its own reader on the
                // parent's task. Do not let this first fallback frame send a
                // second GET while that preparation is still pending.
                HistoryMealLogDetailView(row: localRow,
                    feedbackConfiguration: context?.isActive == true ? nil : feedbackConfiguration)
                    .safeAreaInset(edge: .bottom, spacing: 0) { recoveryFooter }
            }
        }
        .task(id: originalTaskID) {
            synchronizePresentation(expected: originalTaskID)
        }
        .task(id: originalRecoveryTaskID) {
            guard let original = originalRecoveryRequest else { return }
            await recoveryRequests.run(original)
        }
        .onDisappear { recoveryRequests.dismiss() }
    }

    @ViewBuilder
    private var recoveryFooter: some View {
        switch recoveryAvailability {
        case .unavailable:
            EmptyView()
        case .available, .processing:
            BodyFlowCard {
                VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
                    Text(recoveryCopy("meal-record.recovery.notice"))
                        .font(BodyFlowTypography.supporting)
                        .foregroundStyle(BodyFlowColor.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("meal-record.recovery.notice")
                    Button {
                        guard case let .available(originalOffer) = recoveryAvailability,
                              let originalAction = recover else { return }
                        recoveryRequests.enqueue(offer: originalOffer, perform: originalAction)
                    } label: {
                        Text(recoveryCopy("meal-record.recovery.action"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(BodyFlowButtonStyle(role: .primary, isLoading: recoveryAvailability == .processing))
                    .disabled(recoveryAvailability == .processing || recover == nil)
                    .accessibilityIdentifier("meal-record.recovery.action")
                }
            }
            .padding(BodyFlowSpacing.md)
        }
    }

    private func recoveryCopy(_ key: String) -> String {
        MealRecordCopy.string(key, language: BodyFlowPresentationLanguage.resolve(recoveryLocale))
    }

    private func synchronizePresentation(expected: TaskID) {
        guard !Task.isCancelled, expected == taskID else { return }
        sessions.synchronize(context: context, owner: owner)
        guard let context, sessions.isCurrent(context: context, owner: owner),
              let model = sessions.prepareModel(recordID: recordID, context: context, owner: owner) else {
            // A delayed inactive/nil effect never erases a new active presentation.
            if prepared?.context.isActive != true { prepared = nil }
            return
        }
        prepared = Prepared(context: context, model: model)
    }
}
