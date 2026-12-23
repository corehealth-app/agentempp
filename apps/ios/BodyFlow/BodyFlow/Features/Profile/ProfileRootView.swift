import SwiftUI

@MainActor
struct ProfileRootView: View {
    @Environment(\.appDependencies) private var dependencies
    @Environment(\.locale) private var locale
    @Environment(\.bodyFlowReduceMotion) private var reduceMotion

    let userID: String
    /// The signed-in account on a real backend; nil keeps the fixture
    /// identity of the local demonstration.
    let accountEmail: String?
    let fixture: ProfileFixture
    let state: ScreenContentState
    private let coachExperienceProvider: (any CoachExperienceProviding)?
    private let invalidationCenter: FeatureInvalidationCenter
    private let retryAction: @MainActor () -> Void
    /// Leaves the signed-in account; only a real account offers it, so the
    /// locked demonstration never shows an account section.
    private let signOut: (@MainActor () async -> Void)?
    /// This session's local reminders; nil where no reminder source exists.
    private let localReminders: LocalReminderModel?
    /// Opens the guided tour again; nil where the shell offers no tour.
    private let showTutorial: (@MainActor () -> Void)?
    private let showsCurrentObjective: Bool
    private let showsBilling: Bool
    /// The four-tab navigation's header and moved-in entries; nil keeps the
    /// five-tab Profile exactly as it was.
    private let overview: ProfileOverview?
    /// Absent in previews and unit renders; the appearance row is then hidden.
    @Environment(BodyFlowAppearanceStore.self) private var appearance: BodyFlowAppearanceStore?
    /// The shell's progress, shared with the Progress tab: the Profile
    /// shows its level, streak and medals and never asks for them again.
    private let progress: ProgressViewModel?
    /// Toque no resumo leva à aba Progresso, quando o shell sabe trocar de aba.
    private let openProgress: (@MainActor () -> Void)?

    @State private var selectedPersona: CoachPersona?
    @State private var personaEditor: CoachPersonaEditorModel?
    @State private var serverOptions: [CoachPersonaOption]?
    @State private var hasLoadedPersona = false
    @State private var loadController = ProfilePersonaLoadController()
    @State private var isConfirmingSignOut = false
    @State private var isSigningOut = false
    /// The one-tap choice of a style card: saved through the same editor
    /// model as the sheet, so persistence, telemetry and errors match.
    @State private var inlinePersonaEditor: CoachPersonaEditorModel?
    @State private var inlinePersonaError: AppPresentationError?
    @State private var savedPersonaCount = 0
    @State private var showsSavedToast = false

    init(
        userID: String = "fixture-user",
        accountEmail: String? = nil,
        fixture: ProfileFixture = AppFixtures.profile,
        state: ScreenContentState = .loaded,
        coachExperienceProvider: (any CoachExperienceProviding)? = nil,
        invalidationCenter: FeatureInvalidationCenter? = nil,
        retryAction: @escaping @MainActor () -> Void = {},
        localReminders: LocalReminderModel? = nil,
        showTutorial: (@MainActor () -> Void)? = nil,
        showsCurrentObjective: Bool = false,
        showsBilling: Bool = false,
        progress: ProgressViewModel? = nil,
        openProgress: (@MainActor () -> Void)? = nil,
        signOut: (@MainActor () async -> Void)? = nil,
        overview: ProfileOverview? = nil
    ) {
        self.userID = userID
        self.accountEmail = accountEmail
        self.fixture = fixture
        self.state = state
        self.coachExperienceProvider = coachExperienceProvider
        self.invalidationCenter = invalidationCenter ?? FeatureInvalidationCenter()
        self.retryAction = retryAction
        self.signOut = signOut
        self.localReminders = localReminders
        self.showTutorial = showTutorial
        self.showsCurrentObjective = showsCurrentObjective
        self.showsBilling = showsBilling
        self.overview = overview
        self.progress = progress
        self.openProgress = openProgress
        _selectedPersona = State(initialValue: nil)
        _personaEditor = State(initialValue: nil)
    }

    var body: some View {
        ZStack {
            BodyFlowColor.background.ignoresSafeArea()

            if let screenState = state.screenState {
                ScreenStateView(state: screenState, retryAction: retryAction)
            } else {
                loadedContent
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AppTab.profile.rootAccessibilityIdentifier)
        .navigationTitle(copy("profile.navigation.title"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: ProfilePersonaLoadKey(
            userID: userID,
            coachRevision: invalidationCenter.revision(for: .coachExperience)
        )) {
            await loadPersona()
        }
        .task {
            // The header reads what Journey already loaded; opened first
            // from Flow, it asks for it once.
            guard let overview else { return }
            await overview.loadProfile()
        }
        .task {
            // Normally loaded with the session; only an idle model is asked.
            if let progress, progress.state == .idle { await progress.load() }
        }
        .sheet(item: $personaEditor) { editor in
            CoachPersonaPickerView(model: editor)
        }
        .overlay(alignment: .bottom) {
            if showsSavedToast {
                savedToast
                    .padding(.bottom, BodyFlowSpacing.lg)
                    .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 20)))
            }
        }
        .bodyFlowResultFeedback({ $0 > 0 ? .success : nil }, trigger: savedPersonaCount)
        .task(id: savedPersonaCount) {
            guard savedPersonaCount > 0 else { return }
            withAnimation(BodyFlowMotion.animation(.tap, reduceMotion: reduceMotion)) { showsSavedToast = true }
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            withAnimation(BodyFlowMotion.animation(.content, reduceMotion: reduceMotion)) { showsSavedToast = false }
        }
        .onDisappear {
            loadController.invalidate()
        }
    }

    private var loadedContent: some View {
        List {
            if let overview {
                // The four-tab navigation's header and the entries that moved
                // in from the former "Mais" menu.
                Section {
                    ProfileHeaderCard(
                        presentation: ProfileHeaderPresentation(
                            profile: overview.profile, today: overview.today,
                            progressPolicy: overview.progressPolicy, language: language),
                        identity: accountEmail ?? fixture.title
                    )
                    identityDisclosure
                }
                .bodyFlowListRow()

                if !overview.entries.isEmpty {
                    Section {
                        ForEach(overview.entries) { entry in
                            ConversationalEntryListRow(entry: entry)
                        }
                    } header: {
                        Text(copy("profile.plans-content.section"))
                            .foregroundStyle(BodyFlowColor.primaryText)
                    }
                    .bodyFlowListRow()
                }
            } else {
                // Who you are, with the journey summary.
                Section {
                    identityHeader
                        .padding(.top, BodyFlowSpacing.xs)
                        .padding(.bottom, BodyFlowSpacing.xxs)
                        .bodyFlowListBareRow()
                }
            }

            if let summary = progressSummary {
                Section {
                    if let openProgress {
                        Button(action: openProgress) {
                            ProfileSummaryRow(summary: summary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.bodyFlowRow)
                        .accessibilityHint(Text(verbatim: "Abre o Progresso"))
                        .accessibilityIdentifier("profile.progress-summary")
                    } else {
                        ProfileSummaryRow(summary: summary)
                            .accessibilityIdentifier("profile.progress-summary")
                    }
                }
                .bodyFlowListRow()
            }

            // Flow's style: the three options in view, one tap to choose.
            Section {
                personaBlock
                    .bodyFlowListBareRow()
            }

            Section {
                if showsCurrentObjective {
                    NavigationLink(value: AppRoute.currentObjective) {
                        ProfileSettingLabel(
                            title: copy("current-objective.title"),
                            detail: copy("profile.current-objective.detail"),
                            symbol: .protocolDocument,
                            tint: BodyFlowColor.color(.brandPrimary)
                        )
                    }
                    .buttonStyle(.bodyFlowRow)
                    .accessibilityIdentifier("profile.current-objective")
                }

                if let localReminders {
                    NavigationLink(value: AppRoute.localReminders) {
                        ProfileSettingLabel(
                            title: copy("profile.reminders.title"),
                            value: LocalReminderPresentation.summary(
                                localReminders.status,
                                language: BodyFlowPresentationLanguage.resolve(locale)
                            ),
                            symbol: .reminders,
                            tint: BodyFlowColor.color(.accentCoral)
                        )
                    }
                    .buttonStyle(.bodyFlowRow)
                    .accessibilityIdentifier("profile.reminders")
                }

                // The light/dark control left the first screen with the
                // five-tab Today; in the four-tab navigation it lives here.
                if overview != nil, let appearance {
                    BodyFlowAppearanceRow(store: appearance)
                        .frame(minHeight: BodyFlowSpacing.minimumTapTarget)
                }

                // Demonstration-only rows: a real account has no local
                // notification fixture or demo preferences destination.
                if accountEmail == nil {
                    ProfileSettingLabel(
                        title: copy("profile.fixture.notifications"),
                        value: fixture.notifications,
                        symbol: .reminders,
                        tint: BodyFlowColor.color(.accentCoral)
                    )

                    NavigationLink(
                        value: AppRoute.detail(
                            tab: .profile,
                            id: "profile-preferences"
                        )
                    ) {
                        ProfileSettingLabel(
                            title: copy("profile.preferences.action"),
                            detail: copy("profile.preferences.demo-detail"),
                            symbol: .preferences,
                            tint: BodyFlowColor.secondaryText
                        )
                    }
                    .accessibilityIdentifier("profile.detail")
                }

                if showsBilling {
                    NavigationLink(value: AppRoute.billingPlans) {
                        ProfileSettingLabel(
                            title: copy("billing.title"),
                            detail: copy("billing.profile-detail"),
                            symbol: .subscription,
                            tint: BodyFlowColor.color(.achievement)
                        )
                    }
                    .buttonStyle(.bodyFlowRow)
                    .accessibilityIdentifier("profile.billing")
                }
            }
            .bodyFlowListRow()

            if let showTutorial {
                Section {
                    Button {
                        showTutorial()
                    } label: {
                        ProfileSettingLabel(
                            title: copy("profile.tutorial.title"),
                            detail: copy("profile.tutorial.detail"),
                            symbol: .info,
                            tint: BodyFlowDomain.hydration.fill,
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.bodyFlowRow)
                    .accessibilityIdentifier("profile.tutorial")
                }
                .bodyFlowListRow()
            }

            if accountEmail != nil, let signOut {
                Section {
                    Button(role: .destructive) {
                        isConfirmingSignOut = true
                    } label: {
                        Label {
                            Text(copy("profile.account.sign-out"))
                        } icon: {
                            Image(symbol: .signOut).accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(BodyFlowButtonStyle(role: .destructive))
                    .disabled(isSigningOut)
                    .accessibilityIdentifier("profile.account.sign-out")
                    .confirmationDialog(
                        copy("profile.account.sign-out.confirm"),
                        isPresented: $isConfirmingSignOut,
                        titleVisibility: .visible
                    ) {
                        Button(copy("profile.account.sign-out"), role: .destructive) {
                            isSigningOut = true
                            Task {
                                await signOut()
                                isSigningOut = false
                            }
                        }
                    }
                    .bodyFlowListBareRow()
                } header: {
                    Text(copy("profile.account.section"))
                        .font(.footnote)
                        .foregroundStyle(BodyFlowColor.secondaryText)
                }
            }

            Section {
                Text(verbatim: BrandIdentity.productName)
                    .font(BodyFlowTypography.caption)
                    .foregroundStyle(BodyFlowColor.color(.textTertiary))
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, BodyFlowSpacing.md)
                    .bodyFlowListBareRow()
                    .accessibilityHidden(true)
            }
        }
        .listSectionSpacing(BodyFlowSpacing.md)
        .bodyFlowList()
    }

    /// The avatar with the official level, the name (or the signed-in
    /// e-mail) and where the data comes from, centered.
    private var identityHeader: some View {
        VStack(spacing: BodyFlowSpacing.xxs) {
            ProfileAvatar(
                initials: ProfileIdentityPresentation.initials(for: identityTitle),
                level: progressSummary?.levelText
            )
            .padding(.bottom, BodyFlowSpacing.sm - BodyFlowSpacing.xxs)

            Text(verbatim: identityTitle)
                .font(BodyFlowTypography.screenTitle)
                .foregroundStyle(BodyFlowColor.primaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: BodyFlowSpacing.xs - 2) {
                Circle()
                    .fill(BodyFlowColor.color(accountEmail == nil ? .feedbackWarning : .feedbackPositive))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                identityDisclosure
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var identityTitle: String {
        accountEmail ?? fixture.title
    }

    private var identityDisclosure: some View {
        Text(copy(accountEmail == nil
            ? "profile.fixture.disclosure"
            : "profile.identity.account-disclosure"))
            .font(.footnote)
            .foregroundStyle(BodyFlowColor.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The title opens the full picker (the long explanation of each style
    /// and its retry); the cards below choose with one tap. Without the
    /// server's three options only the title shows, with the state.
    private var personaBlock: some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
            Button {
                openPersonaEditor()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: BodyFlowSpacing.xs) {
                    Text(copy("profile.persona.title"))
                        .font(BodyFlowTypography.headline.weight(.bold))
                        .foregroundStyle(BodyFlowColor.primaryText)
                    Spacer(minLength: BodyFlowSpacing.xs)
                    Text(verbatim: personaOptions == nil ? personaDisplayName : designCopy.personaHint)
                        .font(.footnote)
                        .foregroundStyle(BodyFlowColor.secondaryText)
                        .multilineTextAlignment(.trailing)
                    Image(symbol: .chevron)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BodyFlowColor.color(.textTertiary))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: BodyFlowSpacing.minimumTapTarget)
                .padding(.horizontal, BodyFlowSpacing.xxs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bodyFlowRow)
            .accessibilityValue(personaDisplayName)
            .accessibilityIdentifier("profile.coach-persona")

            if let options = personaOptions {
                HStack(alignment: .top, spacing: BodyFlowSpacing.xs) {
                    ForEach(options) { option in
                        ProfilePersonaCard(
                            option: option,
                            isSelected: option.persona == (inlinePersonaEditor?.selected ?? selectedPersona),
                            isEnabled: inlinePersonaEditor == nil
                        ) {
                            choosePersona(option.persona)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                Group {
                    if let inlinePersonaError {
                        AuthFieldMessage(error: inlinePersonaError)
                    } else if inlinePersonaEditor != nil {
                        Text(verbatim: designCopy.personaSaving)
                    } else if let name = selectedPersonaName(in: options) {
                        Text(designCopy.personaChosen(name))
                    } else {
                        Text(verbatim: designCopy.personaChoose)
                    }
                }
                .font(.footnote)
                .foregroundStyle(BodyFlowColor.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, BodyFlowSpacing.xxs)
                // The grouped list still rounds this bare row's corners:
                // keep the line clear of the bottom-leading curve.
                .padding(.bottom, BodyFlowSpacing.sm)
            }
        }
    }

    private var savedToast: some View {
        Label {
            Text(verbatim: designCopy.personaSaved)
        } icon: {
            Image(symbol: .confirm).accessibilityHidden(true)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(BodyFlowColor.color(.backgroundPrimary))
        .padding(.horizontal, BodyFlowSpacing.md)
        .padding(.vertical, BodyFlowSpacing.sm - 2)
        .background(BodyFlowColor.primaryText, in: Capsule())
        .accessibilityAddTraits(.isStaticText)
    }

    private var personaOptions: [CoachPersonaPickerOption]? {
        guard hasLoadedPersona, let serverOptions else { return nil }
        return CoachPersonaEditorModel.validatedPickerOptions(serverOptions)
    }

    private func selectedPersonaName(in options: [CoachPersonaPickerOption]) -> String? {
        guard let selectedPersona else { return nil }
        return options.first { $0.persona == selectedPersona }?.name
    }

    private var progressSummary: ProfileProgressSummary? {
        guard let snapshot = progress?.state.presentation.value else { return nil }
        return ProfileProgressSummary(snapshot: snapshot, language: language)
    }

    private var designCopy: ProfileDesignCopy {
        ProfileDesignCopy(language: language)
    }

    private func makePersonaEditor() -> CoachPersonaEditorModel {
        CoachPersonaEditorModel(
            userID: userID,
            repository: dependencies.coachPersona,
            telemetry: dependencies.telemetry,
            serverOptions: serverOptions ?? [],
            initialSelected: selectedPersona,
            initialPersisted: selectedPersona,
            initialOperationState: .idle,
            onPersistedPersonaChanged: {
                invalidationCenter.record(.coachPersonaChanged)
            }
        )
    }

    private func openPersonaEditor() {
        personaEditor = makePersonaEditor()
    }

    /// One tap saves the style, exactly as Save in the picker does.
    private func choosePersona(_ persona: CoachPersona) {
        guard inlinePersonaEditor == nil, persona != selectedPersona else { return }
        let editor = makePersonaEditor()
        editor.select(persona)
        inlinePersonaError = nil
        inlinePersonaEditor = editor
        Task {
            let saved = await editor.save()
            if saved {
                selectedPersona = persona
                savedPersonaCount += 1
            } else if case let .failed(error) = editor.operationState {
                inlinePersonaError = error
            }
            inlinePersonaEditor = nil
        }
    }

    private var personaDisplayName: String {
        guard hasLoadedPersona else { return copy("profile.persona.loading") }
        guard let selectedPersona else {
            return copy("profile.persona.not-selected")
        }
        guard let options = serverOptions,
              let pickerOptions = CoachPersonaEditorModel
                .validatedPickerOptions(options)
        else {
            return copy("profile.persona.unavailable")
        }
        return pickerOptions.first(where: { $0.persona == selectedPersona })?.name
            ?? copy("profile.persona.unavailable")
    }

    private var language: SupportedAppLanguage {
        BodyFlowPresentationLanguage.resolve(locale)
    }

    private func copy(_ key: String.LocalizationValue) -> String {
        ProfileCopy.string(key, language: language)
    }

    private func loadPersona() async {
        await loadController.load(
            userID: userID,
            previous: ProfilePersonaLoadController.Publication(
                selectedPersona: selectedPersona,
                serverOptions: serverOptions
            ),
            repository: dependencies.coachPersona,
            provider: coachExperienceProvider
        ) { publication in
            selectedPersona = publication.selectedPersona
            serverOptions = publication.serverOptions
            personaEditor?.updateServerOptions(publication.serverOptions ?? [])
            hasLoadedPersona = true
        }
    }
}

enum ProfileCopy {
    static func string(
        _ key: String.LocalizationValue,
        language: SupportedAppLanguage
    ) -> String {
        (try? AppLocalization.string(key, for: language)) ?? String(localized: key)
    }
}

private struct ProfilePersonaLoadKey: Hashable {
    let userID: String
    let coachRevision: Int
}

@MainActor
final class ProfilePersonaLoadController {
    struct Publication: Equatable {
        let selectedPersona: CoachPersona?
        let serverOptions: [CoachPersonaOption]?
    }

    private var ownership = ProfilePersonaLoadOwnership()

    func load(
        userID: String,
        previous: Publication,
        repository: any CoachPersonaRepository,
        provider: (any CoachExperienceProviding)?,
        publish: @escaping @MainActor (Publication) -> Void
    ) async {
        let token = ownership.begin(for: userID)
        guard canPublish(token, userID: userID) else { return }

        var selectedPersona = previous.selectedPersona
        var serverOptions: [CoachPersonaOption]?

        do {
            selectedPersona = try await repository.selectedPersona(for: userID)
        } catch {
            guard canPublish(token, userID: userID) else { return }
        }

        guard canPublish(token, userID: userID) else { return }

        if let provider {
            do {
                let response = try await provider.coachExperience()
                if let snapshot = CoachExperienceV1PresentationContract
                    .validatedSnapshot(from: response),
                   CoachPersonaEditorModel
                    .validatedPickerOptions(snapshot.options) != nil {
                    selectedPersona = Self.persona(from: snapshot.selected)
                    serverOptions = snapshot.options
                } else {
                    serverOptions = nil
                }
            } catch {
                serverOptions = nil
            }
        }

        guard canPublish(token, userID: userID) else { return }
        publish(Publication(
            selectedPersona: selectedPersona,
            serverOptions: serverOptions
        ))
    }

    func invalidate() {
        ownership.invalidate()
    }

    private func canPublish(
        _ token: ProfilePersonaLoadOwnership.Token,
        userID: String
    ) -> Bool {
        ownership.canPublish(
            token,
            activeUserID: userID,
            isCancelled: Task.isCancelled
        )
    }

    private static func persona(
        from selectable: SelectableCoachPersona?
    ) -> CoachPersona? {
        switch selectable {
        case .focus: .focus
        case .impulse: .impulse
        case .zen: .zen
        case nil: nil
        }
    }
}

struct ProfilePersonaLoadOwnership {
    struct Token: Equatable {
        fileprivate let userID: String
        fileprivate let generation: UInt64
    }

    private var generation: UInt64 = 0
    private var activeToken: Token?

    mutating func begin(for userID: String) -> Token {
        generation &+= 1
        let token = Token(userID: userID, generation: generation)
        activeToken = token
        return token
    }

    mutating func invalidate() {
        generation &+= 1
        activeToken = nil
    }

    func canPublish(
        _ token: Token,
        activeUserID: String,
        isCancelled: Bool
    ) -> Bool {
        !isCancelled
            && activeToken == token
            && token.userID == activeUserID
    }
}

#Preview("Perfil · Loaded") {
    NavigationStack {
        ProfileRootView(userID: "demo-user-v1")
    }
    .environment(AppRouter())
    .installAppDependencies(AppDependencies.scaffold())
}

#Preview("Perfil · Empty") {
    NavigationStack {
        ProfileRootView(state: .empty)
    }
    .environment(AppRouter())
    .installAppDependencies(AppDependencies.scaffold())
}
