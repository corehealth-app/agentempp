import SwiftUI

/// Where a secondary destination of the four-tab navigation is drawn. The
/// "Mais" menu is gone (Entrega 4): every entry it had now lives on one of
/// these surfaces, each of them reachable from a visible root.
enum ConversationalSurface: Hashable, Sendable, CaseIterable {
    /// The top bar of Flow (tab `.today`), until the "Hoje" strip of the
    /// conversation opens the day summary itself.
    case flowToolbar
    /// The top bar of every visible root: the person's Profile.
    case rootToolbar
    /// Inside the day summary (`AppRoute.daySummary`).
    case daySummary
    /// Inside the Training tab (`.register`).
    case training
    /// Inside the Journey tab (`.progress`).
    case journey
    /// Inside Profile (`AppRoute.legacyRoot(.profile)`).
    case profile

    /// The screen that draws this surface, and how a person reaches it from
    /// a visible root: a tab (`route == nil`) or one push from a tab's top bar.
    var reachedFrom: (tab: AppTab, route: AppRoute?) {
        switch self {
        case .flowToolbar: (.today, nil)
        case .rootToolbar: (.today, nil)
        case .daySummary: (.today, .daySummary)
        case .training: (.register, nil)
        case .journey: (.progress, nil)
        case .profile: (.today, .legacyRoot(.profile))
        }
    }
}

/// One secondary entry: a pushed screen or a registration sheet.
struct ConversationalEntry: Identifiable, Hashable, Sendable {
    enum Action: Hashable, Sendable {
        case push(AppRoute)
        case present(AppSheet)
    }

    /// The accessibility identifier of the control that opens it.
    let id: String
    let titleKey: String
    let detailKey: String
    let symbol: BodyFlowSymbol
    /// Tints the glyph with a domain color; `nil` uses the brand.
    let domain: BodyFlowDomain?
    let action: Action
    let surface: ConversationalSurface

    /// A registration sheet is offered only where registration exists; the
    /// former "Registrar" screen showed the unavailable state otherwise.
    var requiresRegistration: Bool {
        if case .present = action { return true }
        return false
    }

    func title(_ language: SupportedAppLanguage) -> String {
        ConversationalDestinations.copy(titleKey, language: language)
    }

    func detail(_ language: SupportedAppLanguage) -> String {
        ConversationalDestinations.copy(detailKey, language: language)
    }
}

/// The catalog of the four-tab navigation's secondary entries. Screens draw
/// the entries of their own surface from here, so the test that proves no
/// former "Mais" destination was lost reads the same list the app draws.
enum ConversationalDestinations {
    /// The six entries of the removed "Mais" menu, as they were pushed.
    static let formerMoreMenu: [AppRoute] = [
        .legacyRoot(.today),
        .legacyRoot(.register),
        .legacyRoot(.plan),
        .content(.library(initialSelection: .all)),
        .flowChat,
        .mainHistory,
    ]

    static let profile = ConversationalEntry(
        id: "navigation.profile", titleKey: "navigation.profile.title",
        detailKey: "navigation.profile.detail", symbol: .person, domain: nil,
        action: .push(.legacyRoot(.profile)), surface: .rootToolbar)

    static let daySummary = ConversationalEntry(
        id: "navigation.day-summary", titleKey: "navigation.day-summary.title",
        detailKey: "navigation.day-summary.detail", symbol: .daySummary, domain: .energy,
        action: .push(.daySummary), surface: .flowToolbar)

    static let registerMeal = ConversationalEntry(
        id: "day-summary.register-meal", titleKey: "navigation.register-meal.title",
        detailKey: "navigation.register-meal.detail", symbol: .meals, domain: .energy,
        action: .present(.registration(.meal)), surface: .daySummary)

    static let registerWater = ConversationalEntry(
        id: "day-summary.register-water", titleKey: "navigation.register-water.title",
        detailKey: "navigation.register-water.detail", symbol: .hydration, domain: .hydration,
        action: .present(.registration(.hydration)), surface: .daySummary)

    static let registerTraining = ConversationalEntry(
        id: "training.register", titleKey: "navigation.register-training.title",
        detailKey: "navigation.register-training.detail", symbol: .workouts, domain: .exercise,
        action: .present(.registration(.training)), surface: .training)

    static let registerWeight = ConversationalEntry(
        id: "journey.register-weight", titleKey: "navigation.register-weight.title",
        detailKey: "navigation.register-weight.detail", symbol: .weight, domain: .progress,
        action: .present(.registration(.weight)), surface: .journey)

    static let history = ConversationalEntry(
        id: "journey.history", titleKey: "navigation.history.title",
        detailKey: "navigation.history.detail", symbol: .history, domain: .progress,
        action: .push(.mainHistory), surface: .journey)

    static let earlierConversations = ConversationalEntry(
        id: "journey.earlier-conversations", titleKey: "navigation.earlier-conversations.title",
        detailKey: "navigation.earlier-conversations.detail", symbol: .earlierConversations,
        domain: nil, action: .push(.flowChat), surface: .journey)

    static let plans = ConversationalEntry(
        id: "profile.plans", titleKey: "navigation.plans.title",
        detailKey: "navigation.plans.detail", symbol: .plans, domain: .exercise,
        action: .push(.legacyRoot(.plan)), surface: .profile)

    static let library = ConversationalEntry(
        id: "profile.library", titleKey: "navigation.library.title",
        detailKey: "navigation.library.detail", symbol: .library, domain: .progress,
        action: .push(.content(.library(initialSelection: .all))), surface: .profile)

    static let all: [ConversationalEntry] = [
        profile, daySummary, registerMeal, registerWater, registerTraining, registerWeight,
        history, earlierConversations, plans, library,
    ]

    static func entries(on surface: ConversationalSurface, registrationAvailable: Bool = true)
        -> [ConversationalEntry]
    {
        all.filter { $0.surface == surface && (registrationAvailable || !$0.requiresRegistration) }
    }

    /// Where a former "Mais" entry lives now. The day summary is the same
    /// Today screen on its own route; the old "Registrar" screen is split
    /// into its four registrations, each next to its domain.
    static func replacements(for route: AppRoute) -> [ConversationalEntry] {
        switch route {
        case .legacyRoot(.today): [daySummary]
        case .legacyRoot(.register): [registerMeal, registerWater, registerTraining, registerWeight]
        default: all.filter { $0.action == .push(route) }
        }
    }

    static func copy(_ key: String, language: SupportedAppLanguage) -> String {
        let value = String.LocalizationValue(key)
        return (try? AppLocalization.string(value, for: language)) ?? String(localized: value)
    }
}

/// A secondary entry drawn as a card row: a colored glyph, the title and a
/// short detail. A push is a native link; a sheet goes through the router.
@MainActor
struct ConversationalEntryRow: View {
    let entry: ConversationalEntry
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.locale) private var locale

    var body: some View {
        switch entry.action {
        case let .push(route):
            NavigationLink(value: route) { label }
                .buttonStyle(.bodyFlowRow)
                .accessibilityIdentifier(entry.id)
        case let .present(sheet):
            Button { router?.presentedSheet = sheet } label: { label }
                .buttonStyle(.bodyFlowRow)
                .disabled(router == nil)
                .accessibilityIdentifier(entry.id)
        }
    }

    private var label: some View {
        let language = BodyFlowPresentationLanguage.resolve(locale)
        return BodyFlowCard(surface: .elevated, padding: BodyFlowSpacing.sm) {
            HStack(spacing: BodyFlowSpacing.sm) {
                ConversationalEntryGlyph(entry: entry)
                VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                    Text(verbatim: entry.title(language))
                        .font(BodyFlowTypography.headline)
                        .foregroundStyle(BodyFlowColor.primaryText)
                    Text(verbatim: entry.detail(language))
                        .font(BodyFlowTypography.caption)
                        .foregroundStyle(BodyFlowColor.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: BodyFlowSpacing.xs)
                if case .push = entry.action {
                    Image(symbol: .chevron)
                        .font(BodyFlowTypography.caption.weight(.semibold))
                        .foregroundStyle(BodyFlowColor.secondaryText)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: BodyFlowSpacing.minimumTapTarget, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The entry's glyph in its domain wash (brand when it has no domain).
struct ConversationalEntryGlyph: View {
    let entry: ConversationalEntry
    var diameter: CGFloat = 36

    var body: some View {
        let role = entry.domain?.fillRole ?? .brandPrimary
        Image(symbol: entry.symbol)
            .font(.system(size: diameter * 0.45, weight: .semibold))
            .foregroundStyle(BodyFlowColor.color(role))
            .frame(width: diameter, height: diameter)
            .background(BodyFlowColor.color(role).opacity(BodyFlowOpacity.glyphWash), in: Circle())
            .accessibilityHidden(true)
    }
}
