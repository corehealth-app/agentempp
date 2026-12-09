import SwiftUI

@MainActor
struct AppRootView: View {
    let model: AppFlowModel
    let dependencies: AppDependencies
    let configuration: AppLaunchConfiguration
    @Namespace private var brandNamespace
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor)
    private var systemDifferentiateWithoutColor
    @State private var onboardingCoordinator = OnboardingRootCoordinator()
    @State private var authenticatedShellCoordinator: Prompt14AuthenticatedShellCoordinator
    @State private var mealRecordDriver: MealRecordRootWiringDriver
    private let authenticationLifetime: MealRecordAuthenticationLifetime?
    @State private var onboardingRetryTask: Task<Void, Never>?
    @State private var readerRetryTask: Task<Void, Never>?
    @State private var appearance: BodyFlowAppearanceStore
    #if DEBUG
    @State private var flowScenarioLaunch: FlowConversationScenarioLaunch
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale

    init(
        model: AppFlowModel,
        dependencies: AppDependencies,
        configuration: AppLaunchConfiguration,
        mealRecordLifetime: MealRecordAuthenticationLifetime? = nil
    ) {
        self.model = model
        self.dependencies = dependencies
        self.configuration = configuration
        authenticationLifetime = mealRecordLifetime
        let shellCoordinator = Prompt14AuthenticatedShellCoordinator(
            dependencies: dependencies,
            enablesMealRecordBinding: mealRecordLifetime != nil
                && dependencies.mealRecordBindingSource != nil
        )
        _authenticatedShellCoordinator = State(initialValue: shellCoordinator)
        _mealRecordDriver = State(initialValue: MealRecordRootWiringDriver(
            model: model, ownerCoordinator: shellCoordinator,
            lifetime: mealRecordLifetime, source: dependencies.mealRecordBindingSource
        ))
        #if DEBUG
        // Real-Auth UI fixtures also use a temporary appearance boundary;
        // the simulator controls the requested theme without changing a
        // person's stored day/night preference.
        let usesUITestAppearance = ProcessInfo.processInfo.arguments.contains("--ui-testing")
        #else
        let usesUITestAppearance = false
        #endif
        _appearance = State(initialValue: BodyFlowAppearanceStore.make(
            isDemo: configuration.mode == .demo || usesUITestAppearance))
        #if DEBUG
        _flowScenarioLaunch = State(
            initialValue: FlowConversationScenarioLaunch(mode: configuration.mode))
        #endif
    }

    var body: some View {
        let originalMealRecordTaskID = mealRecordDriver.taskID
        let originalWorkoutTaskID = workoutTaskID
        let originalBillingTaskID = billingTaskID
        return Group {
            rootContent
                .transition(
                    hasOutgoingSessionOwner
                        ? .identity
                        : BodyFlowMotion.stateTransition(reduceMotion: effectiveReduceMotion)
                )
        }
        // The root changes with the brand duration (400 ms) so the Signal
        // Spark mark is seen travelling from the splash into the tab bar.
        .animation(
            hasOutgoingSessionOwner
                ? nil
                : BodyFlowMotion.animation(.brand, reduceMotion: effectiveReduceMotion),
            value: rootPresentationKey
        )
        .transaction { transaction in
            if hasOutgoingSessionOwner {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
        .installAppDependencies(dependencies)
        .environment(
            \.performeBrandNamespace,
            hasOutgoingSessionOwner ? nil : brandNamespace
        )
        // Appearance only: the catalog AccentColor is a historical asset (its
        // dark value is the achievement gold), so every SwiftUI control that
        // is not explicitly tinted — sheets, dialogs, auth and onboarding —
        // takes the semantic brand primary from here instead.
        .tint(BodyFlowColor.color(.brandPrimary))
        .bodyFlowVisualEnvironment(
            reduceMotion: effectiveReduceMotion,
            differentiateWithoutColor: configuration.differentiateWithoutColorOverride
                ?? systemDifferentiateWithoutColor
        )
        // Light/dark: the person's choice, or the clock (day light, night
        // dark), or the system. nil leaves it to the system.
        .preferredColorScheme(appearance.colorScheme)
        .environment(appearance)
        .task { await appearance.followSchedule() }
        .onChange(of: scenePhase) { _, phase in
            model.setCleanupActive(phase == .active)
            if phase == .active { appearance.refreshClock() }
        }
        .task {
            model.setCleanupActive(scenePhase == .active)
            await model.start()
        }
        .task(id: onboardingTaskID) {
            await synchronizeOnboardingModel()
        }
        .task(id: requestedAuthenticatedUserID) {
            await authenticatedShellCoordinator.transition(
                to: requestedAuthenticatedUserID
            )
        }
        .task(id: originalMealRecordTaskID) {
            await synchronizeMealRecords(expected: originalMealRecordTaskID)
        }
        .task(id: originalWorkoutTaskID) {
            await synchronizeWorkout(expected: originalWorkoutTaskID)
        }
        .task(id: originalBillingTaskID) {
            await synchronizeBilling(expected: originalBillingTaskID)
        }
        .task(id: isSignedOut) {
            // No local reminder survives without a signed-in account: this
            // also finishes a clean-up that a sign-out could not complete
            // (for example, the app ended right after the sign-out marker).
            guard isSignedOut else { return }
            await (dependencies.localReminders?.scheduler ?? LocalReminderScheduler.system).clearAll()
        }
        .onDisappear {
            model.setCleanupActive(false)
            onboardingRetryTask?.cancel()
            onboardingRetryTask = nil
            mealRecordDriver.invalidateSynchronously()
            // Retire only this presentation's original leaf. An old scene's
            // callback cannot withdraw a newer owner or authentication ticket.
            if let originalBillingTaskID,
               let owner = authenticatedShellCoordinator.renderableOwner(for: originalBillingTaskID.activation.userID),
               ObjectIdentifier(owner) == originalBillingTaskID.owner,
               let binding = owner.billingBinding, binding.activation == originalBillingTaskID.activation {
                binding.invalidateSynchronously()
                Task { await binding.endSession() }
            }
        }
    }

    private func synchronizeMealRecords(expected: MealRecordRootTaskID?) async {
        let original = expected
        _ = await mealRecordDriver.synchronize(expected: original)
        // H05's scoped finisher belongs to its later integration, not an automatic recovery.
    }

    private var workoutTaskID: MealRecordRootTaskID? {
        guard dependencies.workoutRegistrationSessionSource != nil,
              let activation = model.mealRecordActivation,
              let owner = authenticatedShellCoordinator.renderableOwner(for: activation.userID) else { return nil }
        return MealRecordRootTaskID(activation: activation, owner: ObjectIdentifier(owner))
    }

    private func synchronizeWorkout(expected: MealRecordRootTaskID?) async {
        guard !Task.isCancelled, let expected, workoutTaskID == expected,
              let lifetime = authenticationLifetime,
              let activation = model.mealRecordActivation, activation == expected.activation,
              let owner = authenticatedShellCoordinator.renderableOwner(for: activation.userID),
              ObjectIdentifier(owner) == expected.owner,
              let binding = owner.reserveWorkoutRegistrationBinding(activation: activation,
                lifetime: lifetime, currentActivation: { [weak model] in model?.mealRecordActivation }) else { return }
        // Only these original values cross the await; no callback looks up A2.
        await owner.resolveWorkoutRegistration(binding)
    }

    private var billingTaskID: MealRecordRootTaskID? {
        guard dependencies.billingSessionSource != nil,
              let activation = model.mealRecordActivation,
              let owner = authenticatedShellCoordinator.renderableOwner(for: activation.userID) else { return nil }
        return MealRecordRootTaskID(activation: activation, owner: ObjectIdentifier(owner))
    }

    private func synchronizeBilling(expected: MealRecordRootTaskID?) async {
        guard !Task.isCancelled, let expected, billingTaskID == expected,
              let lifetime = authenticationLifetime,
              let activation = model.mealRecordActivation, activation == expected.activation,
              let owner = authenticatedShellCoordinator.renderableOwner(for: activation.userID),
              ObjectIdentifier(owner) == expected.owner,
              let binding = owner.reserveBillingBinding(activation: activation,
                lifetime: lifetime, currentActivation: { [weak model] in model?.mealRecordActivation }) else { return }
        // Only these original values cross the await; no callback looks up A2.
        await owner.resolveBilling(binding)
    }

    /// This closure belongs to the exact presented offer and original owner.
    /// A retained button callback never looks up the next offer/session.
    private func mealRecordRecoveryAction(for owner: Prompt14SessionOwner) -> (@MainActor () async -> Void)? {
        guard case let .available(offer) = mealRecordDriver.recoveryAvailability(for: owner) else { return nil }
        let originalOffer = offer
        let originalOwner = owner
        let originalDriver = mealRecordDriver
        return { _ = await originalDriver.recover(offer: originalOffer, owner: originalOwner) }
    }

    private var isSignedOut: Bool {
        if case .signedOut = model.state { return true }
        return false
    }

    @ViewBuilder
    private var rootContent: some View {
        if let label = splashLandscapeAccessibilityTestLabel {
            SplashView(loadingLabel: label)
        } else if authenticatedShellCoordinator.hasReaderBindingFailure(for: requestedAuthenticatedUserID) {
            authenticatedSessionError
        } else if authenticatedShellCoordinator.requiresNeutralRoot(
            for: requestedAuthenticatedUserID
        ) {
            authenticatedSessionLoading
        } else {
            switch model.state {
            case .launching:
                SplashView()
            case .signedOut(.signIn):
                SignInView(model: model)
            case .signedOut(.signUp):
                SignUpView(model: model)
            case .signedOut(.passwordRecovery):
                PasswordRecoveryView(model: model)
            case .awaitingEmailConfirmation(let email):
                EmailConfirmationView(
                    email: email,
                    allowsDevelopmentConfirmation: configuration.mode == .demo,
                    model: model
                )
            case .onboarding(let userID, _):
                if let documents = onboardingCoordinator.legacyDocumentsModel,
                   documents.ownerToken.userID == userID,
                   onboardingCoordinator.canRender(ownerToken: model.onboardingOwnerToken) {
                    LegacyReconsentView(model: documents, signOut: { await model.signOut() })
                        .id(onboardingTaskID)
                } else if let onboardingFlowModel = onboardingCoordinator.flowModel,
                   onboardingCoordinator.canRender(ownerToken: model.onboardingOwnerToken),
                   OnboardingRootLoadState.canRender(
                       modelUserID: onboardingFlowModel.userID,
                       activeUserID: userID
                   ) {
                    OnboardingContainerView(model: onboardingFlowModel,
                        photos: onboardingCoordinator.photosModel)
                        .id(onboardingTaskID)
                } else if onboardingCoordinator.flowModel == nil,
                          onboardingCoordinator.loadFailed {
                    onboardingLoadError
                } else {
                    rootLoading(
                        "app.onboarding.loading",
                        fallback: "Carregando seu cadastro"
                    )
                }
            case .authenticated(let userID):
                if let owner = authenticatedShellCoordinator.renderableOwner(
                    for: userID
                ) {
                    #if DEBUG
                    if flowScenarioLaunch.isOpening {
                        authenticatedSessionLoading
                            .task { await flowScenarioLaunch.open() }
                    } else if let failure = flowScenarioLaunch.failure {
                        Text(verbatim: "Cenário da conversa não abriu: \(failure)")
                            .padding()
                            .accessibilityIdentifier("screen.flow-scenario.failure")
                    } else {
                        authenticatedShell(userID: userID, owner: owner)
                    }
                    #else
                    authenticatedShell(userID: userID, owner: owner)
                    #endif
                } else {
                    authenticatedSessionLoading
                }
            }
        }
    }

    private func authenticatedShell(userID: String, owner: Prompt14SessionOwner) -> some View {
        AppShellView(
            userID: userID,
            dependencies: dependencies,
            sessionOwner: owner,
            accountEmail: dependencies.presentsRealAccountIdentity
                ? model.currentSession?.email : nil,
            signOut: accountSignOut,
            mealRecordContext: mealRecordDriver.readyContext,
            mealRecordRecoveryAvailability: mealRecordDriver.recoveryAvailability(for: owner),
            recoverMealRecord: mealRecordRecoveryAction(for: owner),
            conversationModel: flowScenarioConversation?.model,
            conversationCapture: flowScenarioConversation?.capture
        )
        .id(ObjectIdentifier(owner))
    }

    /// A Debug demonstration launch that named a conversation scenario; nil
    /// everywhere else, which keeps the shell's own conversation source.
    private var flowScenarioConversation: (
        model: FlowConversationModel, capture: FlowConversationCaptureCapability
    )? {
        #if DEBUG
        flowScenarioLaunch.host.map { ($0.model, $0.capture) }
        #else
        nil
        #endif
    }

    private var splashLandscapeAccessibilityTestLabel: String? {
        #if DEBUG
        configuration.splashLandscapeAccessibilityTestLabel
        #else
        nil
        #endif
    }

    private var authenticatedSessionLoading: some View {
        rootLoading("app.session.loading", fallback: "Carregando sessão")
    }

    private var authenticatedSessionError: some View {
        let userID = requestedAuthenticatedUserID
        return VStack {
            ScreenStateView(state: .recoverableError, retryAction: {
                guard requestedAuthenticatedUserID == userID else { return }
                readerRetryTask?.cancel()
                readerRetryTask = Task { await authenticatedShellCoordinator.transition(to: userID) }
            }, accessibilityIdentifier: "screen.session.load-error")
            if let accountSignOut {
                Button(rootCopy("app.sign-out", fallback: "Sair da conta")) {
                    readerRetryTask?.cancel()
                    Task { await accountSignOut() }
                }
                .buttonStyle(BodyFlowButtonStyle(role: .secondary))
                .padding()
            }
        }
    }

    /// Only a real account can leave from Profile; the demo keeps its
    /// fixture identity without an account action.
    private var accountSignOut: (@MainActor () async -> Void)? {
        guard dependencies.presentsRealAccountIdentity else { return nil }
        let model = model
        return { await model.signOut() }
    }

    /// The screen the root shows, not the state's own payload: switching
    /// sign-in ↔ sign-up ↔ recovery, or entering/leaving onboarding, fades;
    /// an onboarding step change does not retrigger this fade (the
    /// container animates that on its own, keyed to `model.step`).
    private enum RootPresentationKey: Equatable {
        case neutralLoading
        case launching
        case signIn, signUp, passwordRecovery
        case awaitingEmailConfirmation
        case onboardingLoading, onboardingReady, onboardingError
        case authenticatedLoading, authenticatedReady, authenticatedError
    }

    private var rootPresentationKey: RootPresentationKey {
        if authenticatedShellCoordinator.hasReaderBindingFailure(for: requestedAuthenticatedUserID) {
            return .authenticatedError
        }
        if authenticatedShellCoordinator.requiresNeutralRoot(
            for: requestedAuthenticatedUserID
        ) {
            return .neutralLoading
        }
        switch model.state {
        case .launching: return .launching
        case .signedOut(.signIn): return .signIn
        case .signedOut(.signUp): return .signUp
        case .signedOut(.passwordRecovery): return .passwordRecovery
        case .awaitingEmailConfirmation: return .awaitingEmailConfirmation
        case .onboarding(let userID, _):
            if let documents = onboardingCoordinator.legacyDocumentsModel,
               documents.ownerToken.userID == userID,
               onboardingCoordinator.canRender(ownerToken: model.onboardingOwnerToken) {
                return .onboardingReady
            } else if let onboardingFlowModel = onboardingCoordinator.flowModel,
               onboardingCoordinator.canRender(ownerToken: model.onboardingOwnerToken),
               OnboardingRootLoadState.canRender(
                   modelUserID: onboardingFlowModel.userID,
                   activeUserID: userID
               ) {
                return .onboardingReady
            } else if onboardingCoordinator.flowModel == nil,
                      onboardingCoordinator.loadFailed {
                return .onboardingError
            }
            return .onboardingLoading
        case .authenticated(let userID):
            return authenticatedShellCoordinator.renderableOwner(for: userID) != nil
                ? .authenticatedReady
                : .authenticatedLoading
        }
    }

    private var effectiveReduceMotion: Bool {
        BodyFlowReduceMotionPolicy.effectiveValue(
            systemValue: systemReduceMotion,
            override: configuration.accessibilityReduceMotionOverride
        )
    }

    private var requestedAuthenticatedUserID: String? {
        guard case let .authenticated(userID) = model.state else { return nil }
        return userID
    }

    /// A removed shell or onboarding must not remain in an outgoing transition:
    /// the next root may represent a different authentication activation.
    /// After teardown, the neutral root may animate into its safe destination.
    private var hasOutgoingSessionOwner: Bool {
        if let owner = onboardingCoordinator.ownerToken,
           owner != model.onboardingOwnerToken { return true }
        if case .onboarding = model.state, model.onboardingOwnerToken == nil {
            return true
        }
        if authenticatedShellCoordinator.tearingDownOwner != nil { return true }
        guard let owner = authenticatedShellCoordinator.renderableOwner else {
            return false
        }
        return owner.isInvalidated || owner.userID != requestedAuthenticatedUserID
    }

    private var onboardingUserID: String? {
        model.onboardingOwnerToken?.userID
    }

    private var onboardingTaskID: OnboardingRootTaskID {
        OnboardingRootTaskID(
            userID: onboardingUserID,
            restoreGeneration: model.onboardingRestoreGeneration
        )
    }

    /// The sign-up could not be loaded: the screen says why as far as the
    /// model knows, and always offers a way out of the account.
    private var onboardingLoadError: some View {
        let model = model
        return OnboardingLoadErrorView(
            failure: model.onboardingLoadFailure ?? .temporary,
            retry: {
                onboardingCoordinator.prepareForRetry()
                onboardingRetryTask?.cancel()
                onboardingRetryTask = Task {
                    await model.retryOnboardingRestore()
                }
            },
            signOut: { await model.signOut() }
        )
    }

    private func rootLoading(
        _ key: String.LocalizationValue,
        fallback: String
    ) -> some View {
        SplashView(loadingLabel: rootCopy(key, fallback: fallback))
    }

    private func rootCopy(
        _ key: String.LocalizationValue,
        fallback: String
    ) -> String {
        PremiumPresentationCopy.string(key, locale: locale, fallback: fallback)
    }

    private func synchronizeOnboardingModel() async {
        let activeUserID = onboardingUserID
        let ownerToken = model.onboardingOwnerToken
        onboardingCoordinator.synchronize(
            activeUserID: activeUserID,
            restoredDraft: model.restoredOnboardingDraft,
            legacyDocuments: model.restoredLegacyDocuments,
            restoreGeneration: model.onboardingRestoreGeneration,
            historicalCompletedAt: model.restoredHistoricalCompletedAt,
            signupCompletion: model.restoredSignupCompletion,
            clinicalSignup: model.restoredClinicalSignup,
            clinicalPolicy: model.restoredClinicalPolicy,
            requirements: model.restoredOnboardingRequirements,
            onboarding: model.onboardingRepositoryForCurrentOwner,
            persona: dependencies.coachPersona,
            developmentConsentAvailability: configuration.developmentConsentAvailability,
            idempotencyKeyProvider: dependencies.idempotencyKeyProvider,
            telemetry: dependencies.telemetry,
            onStepChanged: { step in
                guard ownerToken != nil, model.onboardingOwnerToken == ownerToken else { return }
                guard let ownerToken else { return }
                model.updateOnboardingStep(step, ownerToken: ownerToken)
            },
            onCompleted: {
                guard let userID = activeUserID,
                      onboardingUserID == userID, model.onboardingOwnerToken == ownerToken else { return }
                guard let ownerToken else { return }
                model.completeOnboarding(ownerToken: ownerToken)
            },
            onOfficialCleanupObserved: { observation in
                guard let ownerToken else { return }
                _ = await model.observeOnboardingCleanup(observation, ownerToken: ownerToken)
            },
            signupBodyPhotoCapture: dependencies.signupBodyPhotoCapture,
            timeProvider: dependencies.timeProvider,
            isCurrentPhotoOwner: { token in model.onboardingOwnerToken == token },
            onLegacyReconcile: {
                guard let ownerToken, model.onboardingOwnerToken == ownerToken else { return }
                onboardingRetryTask?.cancel()
                // Root retains the GET after this documents view is retired.
                onboardingRetryTask = Task {
                    guard !Task.isCancelled, model.onboardingOwnerToken == ownerToken else { return }
                    await model.reconcileLegacyDocuments(ownerToken: ownerToken)
                }
            }
        )
        guard let ownerToken, model.onboardingOwnerToken == ownerToken,
              !Task.isCancelled,
              let photos = onboardingCoordinator.claimInitialPhotoLoad(ownerToken: ownerToken) else { return }
        // Admission belongs to the retained parent. Recreating this root task
        // for the same full owner cannot start another initial read.
        await photos.load()
    }
}

enum BodyFlowReduceMotionPolicy {
    static func effectiveValue(
        systemValue: Bool,
        override: Bool?
    ) -> Bool {
        override ?? systemValue
    }
}

private struct BodyFlowReduceMotionEnvironmentKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var bodyFlowReduceMotion: Bool {
        get { self[BodyFlowReduceMotionEnvironmentKey.self] }
        set { self[BodyFlowReduceMotionEnvironmentKey.self] = newValue }
    }
}

private struct BodyFlowDifferentiateWithoutColorEnvironmentKey:
    EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var bodyFlowDifferentiateWithoutColor: Bool {
        get { self[BodyFlowDifferentiateWithoutColorEnvironmentKey.self] }
        set {
            self[BodyFlowDifferentiateWithoutColorEnvironmentKey.self] = newValue
        }
    }
}

private struct OnboardingRootTaskID: Equatable, Hashable {
    let userID: String?
    let restoreGeneration: Int
}

@MainActor
struct OnboardingRootCoordinator {
    private(set) var flowModel: OnboardingFlowModel?
    private(set) var legacyDocumentsModel: LegacyReconsentModel?
    private(set) var loadFailed = false
    private(set) var ownerToken: OnboardingOwnerToken?
    private(set) var photosModel: SignupBodyPhotoPresentationModel?
    private var initialPhotoLoadClaim: ObjectIdentifier?

    func canRender(ownerToken: OnboardingOwnerToken?) -> Bool {
        ownerToken != nil && self.ownerToken == ownerToken
            && (flowModel?.isActive == true || legacyDocumentsModel?.isActive == true)
    }

    /// One synchronous claim for the current retained parent, before awaiting
    /// the initial read. Recreated root tasks cannot admit a second load.
    mutating func claimInitialPhotoLoad(ownerToken: OnboardingOwnerToken?) -> SignupBodyPhotoPresentationModel? {
        guard !Task.isCancelled, canRender(ownerToken: ownerToken),
              let photos = photosModel, photos.isActive,
              initialPhotoLoadClaim != ObjectIdentifier(photos) else { return nil }
        initialPhotoLoadClaim = ObjectIdentifier(photos)
        return photos
    }

    mutating func prepareForRetry() {
        loadFailed = false
    }

    mutating func synchronize(
        activeUserID: String?,
        restoredDraft: OnboardingDraft?,
        legacyDocuments: OnboardingLegacyDocumentsPresentation? = nil,
        restoreGeneration: Int = 0,
        historicalCompletedAt: String? = nil,
        signupCompletion: OnboardingCompletionCapability? = nil,
        clinicalSignup: OnboardingClinicalSignupCapability? = nil,
        clinicalPolicy: CurrentClinicalPolicy? = nil,
        requirements: OnboardingRequirements = .unavailable,
        onboarding: any OnboardingRepository,
        persona: any CoachPersonaRepository,
        developmentConsentAvailability: DevelopmentConsentAvailability,
        idempotencyKeyProvider: any IdempotencyKeyProviding = RandomIdempotencyKeyProvider(),
        preparationIDProvider: @escaping @MainActor () -> UUID = UUID.init,
        telemetry: any TelemetryClient,
        onStepChanged: @escaping @MainActor (OnboardingStep) -> Void,
        onCompleted: @escaping @MainActor () -> Void,
        onOfficialCleanupObserved: @escaping @MainActor (OnboardingBodyPhotoCleanupScope?) async -> Void = { _ in },
        signupBodyPhotoCapture: SignupBodyPhotoCaptureCapability? = nil,
        timeProvider: any TimeProviding = SystemTimeProvider(),
        isCurrentPhotoOwner: @escaping @MainActor @Sendable (OnboardingOwnerToken) -> Bool = { _ in false },
        onLegacyReconcile: @escaping @MainActor () -> Void = {}
    ) {
        guard let activeUserID else {
            legacyDocumentsModel?.invalidate()
            legacyDocumentsModel = nil
            photosModel?.invalidate()
            photosModel = nil
            initialPhotoLoadClaim = nil
            flowModel?.invalidate()
            flowModel = nil
            ownerToken = nil
            loadFailed = false
            return
        }
        let requestedOwner = OnboardingOwnerToken(userID: activeUserID, restoreGeneration: restoreGeneration)
        guard ownerToken != requestedOwner
                || (flowModel?.isActive != true && legacyDocumentsModel?.isActive != true) else { return }

        legacyDocumentsModel?.invalidate()
        legacyDocumentsModel = nil
        photosModel?.invalidate()
        photosModel = nil
        initialPhotoLoadClaim = nil
        flowModel?.invalidate()
        flowModel = nil
        ownerToken = requestedOwner
        loadFailed = false
        if let legacyDocuments {
            legacyDocumentsModel = LegacyReconsentModel(ownerToken: requestedOwner,
                presentation: legacyDocuments, repository: onboarding, keys: idempotencyKeyProvider,
                isCurrentOwner: isCurrentPhotoOwner, onReconcile: onLegacyReconcile)
            return
        }
        guard let restoredDraft else {
            loadFailed = true
            return
        }

        let flow = OnboardingFlowModel(
            userID: activeUserID,
            initialDraft: restoredDraft,
            repository: onboarding,
            personaRepository: persona,
            developmentConsentAvailability: developmentConsentAvailability,
            requirements: requirements,
            historicalCompletedAt: historicalCompletedAt,
            signupCompletion: signupCompletion,
            clinicalSignup: clinicalSignup,
            clinicalPolicy: clinicalPolicy,
            preparationIDProvider: preparationIDProvider,
            idempotencyKeyProvider: idempotencyKeyProvider,
            telemetry: telemetry,
            onStepChanged: onStepChanged,
            onCompleted: onCompleted,
            onOfficialCleanupObserved: onOfficialCleanupObserved,
            now: { timeProvider.now }
        )
        flowModel = flow
        photosModel = SignupBodyPhotoPresentationModel(flow: flow, ownerToken: requestedOwner,
            capability: signupBodyPhotoCapture, timeProvider: timeProvider,
            keyProvider: idempotencyKeyProvider, isCurrentOwner: isCurrentPhotoOwner)
    }
}

struct OnboardingRootLoadState: Equatable {
    struct Token: Equatable {
        let userID: String
        let generation: Int
    }

    private var generation = 0
    private(set) var activeToken: Token?

    mutating func begin(for userID: String) -> Token {
        generation += 1
        let token = Token(userID: userID, generation: generation)
        activeToken = token
        return token
    }

    mutating func invalidate() {
        activeToken = nil
    }

    func canPublish(
        _ token: Token,
        activeUserID: String?,
        isCancelled: Bool
    ) -> Bool {
        !isCancelled && activeToken == token && activeUserID == token.userID
    }

    static func canRender(modelUserID: String, activeUserID: String) -> Bool {
        modelUserID == activeUserID
    }
}
