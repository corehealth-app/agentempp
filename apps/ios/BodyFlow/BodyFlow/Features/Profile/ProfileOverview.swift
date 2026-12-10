import SwiftUI

/// What Profile shows above its rows in the four-tab navigation. Everything
/// comes from readers the shell already holds (`/profile`, `/progress`,
/// `/today`); nothing is computed here.
struct ProfileOverview {
    let profile: ProfileWeightSnapshot?
    let progressPolicy: CurrentClinicalPolicy?
    let today: TodaySnapshot?
    /// The entries that moved in from the former "Mais" menu.
    let entries: [ConversationalEntry]
    /// Reads `/profile` once when nothing was read yet; Journey normally
    /// did it already.
    let loadProfile: @MainActor () async -> Void
}

/// The header's texts. A value the server did not send is left out, never
/// shown as zero; the objective and the goal follow the clinical policy.
struct ProfileHeaderPresentation: Equatable, Sendable {
    let objectiveText: String?
    let goalText: String?
    let dailyTargetsText: String?
    let weightText: String?
    let heightText: String?

    init(
        profile: ProfileWeightSnapshot?,
        today: TodaySnapshot?,
        progressPolicy: CurrentClinicalPolicy?,
        language: SupportedAppLanguage
    ) {
        let policy = today?.clinicalPolicy ?? progressPolicy
        // Without a policy the objective is not shown: the policy is what
        // says whether it may be.
        let showsObjective = policy.map { !$0.hide.objective } ?? false
        let code = today?.currentProtocol ?? profile?.currentProtocol
        objectiveText = showsObjective
            ? code.flatMap(BodyFlowObjective.init(rawValue:))?.onboardingLabel(for: language) : nil
        // A paused weight-loss guidance also hides the weight goal, as the
        // rest of the app hides objective-driven guidance.
        let showsGoal = showsObjective && policy?.pauseWeightLossGuidance == false
        goalText = showsGoal
            ? Self.goal(type: profile?.goalType, value: profile?.goalValue, language: language) : nil

        var targets: [String] = []
        if policy?.hide.calories != true, let kcal = today?.targets.caloriesKcal {
            targets.append("\(Self.number(Decimal(kcal), language: language)) kcal")
        }
        if policy?.hide.protein != true, let protein = today?.targets.proteinG {
            targets.append(String(format: Self.copy("profile.header.protein-target", language),
                Self.number(protein, language: language)))
        }
        dailyTargetsText = targets.isEmpty ? nil : targets.joined(separator: " · ")
        weightText = profile?.weightKG.map { "\(Self.number($0, language: language)) kg" }
        heightText = profile?.heightCM.map { "\(Self.number($0, language: language)) cm" }
    }

    var isEmpty: Bool {
        [objectiveText, goalText, dailyTargetsText, weightText, heightText].allSatisfy { $0 == nil }
    }

    /// The server's goal codes, as a person reads them; an unknown code or a
    /// missing value shows nothing.
    static func goal(type: String?, value: Decimal?, language: SupportedAppLanguage) -> String? {
        guard let type, let value else { return nil }
        let number = number(value, language: language)
        let key: String.LocalizationValue
        switch type {
        case "peso_kg": key = "profile.header.goal.weight"
        case "BF": key = "profile.header.goal.body-fat"
        case "IMC": key = "profile.header.goal.bmi"
        default: return nil
        }
        return String(format: copy(key, language), number)
    }

    static func number(_ value: Decimal, language: SupportedAppLanguage) -> String {
        let formatter = NumberFormatter()
        formatter.locale = language.formattingLocale
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        return formatter.string(from: NSDecimalNumber(decimal: value)) ?? "—"
    }

    private static func copy(_ key: String.LocalizationValue, _ language: SupportedAppLanguage) -> String {
        ProfileCopy.string(key, language: language)
    }
}

/// The header card: the objective and the goal in the brand band, then
/// weight, height and the day's targets as colored figures.
@MainActor
struct ProfileHeaderCard: View {
    let presentation: ProfileHeaderPresentation
    let identity: String
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                Label(verbatim: identity, symbol: .person)
                    .font(BodyFlowTypography.headline)
                    .foregroundStyle(BodyFlowColor.color(.onHero))
                if let objective = presentation.objectiveText {
                    Text(verbatim: objective)
                        .font(BodyFlowTypography.screenTitle)
                        .foregroundStyle(BodyFlowColor.color(.onHero))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("profile.header.objective")
                }
                if let goal = presentation.goalText {
                    Label(verbatim: goal, symbol: .goal)
                        .font(BodyFlowTypography.callout.weight(.semibold))
                        .foregroundStyle(BodyFlowColor.color(.heroSupporting))
                        .accessibilityIdentifier("profile.header.goal")
                }
            }
            figures
        }
        .padding(BodyFlowSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [BodyFlowColor.color(.heroBackground), BodyFlowColor.color(.heroGradientEnd)],
                startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: BodyFlowRadius.card, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.header")
    }

    @ViewBuilder private var figures: some View {
        let items = figureItems
        if !items.isEmpty {
            if dynamicTypeSize <= .xLarge {
                HStack(alignment: .top, spacing: BodyFlowSpacing.sm) {
                    ForEach(items, id: \.id) { figure($0) }
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
                    ForEach(items, id: \.id) { figure($0) }
                }
            }
        }
    }

    private struct Figure {
        let id: String
        let title: String
        let value: String
        let domain: BodyFlowDomain
        let symbol: BodyFlowSymbol
    }

    private var figureItems: [Figure] {
        var items: [Figure] = []
        if let weight = presentation.weightText {
            items.append(Figure(id: "profile.header.weight", title: copy("profile.header.weight"),
                value: weight, domain: .progress, symbol: .weight))
        }
        if let height = presentation.heightText {
            items.append(Figure(id: "profile.header.height", title: copy("profile.header.height"),
                value: height, domain: .hydration, symbol: .height))
        }
        if let targets = presentation.dailyTargetsText {
            items.append(Figure(id: "profile.header.targets", title: copy("profile.header.targets"),
                value: targets, domain: .energy, symbol: .goal))
        }
        return items
    }

    private func figure(_ item: Figure) -> some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
            Label(verbatim: item.title, symbol: item.symbol)
                .font(BodyFlowTypography.caption.weight(.semibold))
                .foregroundStyle(BodyFlowColor.color(.heroSupporting))
            Text(verbatim: item.value)
                .font(BodyFlowTypography.headline.monospacedDigit())
                .foregroundStyle(BodyFlowColor.color(.onHero))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(BodyFlowSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BodyFlowColor.color(item.domain.fillRole).opacity(0.22),
                    in: RoundedRectangle(cornerRadius: BodyFlowRadius.field, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(item.id)
    }

    private func copy(_ key: String.LocalizationValue) -> String {
        ProfileCopy.string(key, language: BodyFlowPresentationLanguage.resolve(locale))
    }
}

/// An entry drawn as a list row (Profile is a list): the colored glyph, the
/// title and its detail; the list draws the chevron of a push.
@MainActor
struct ConversationalEntryListRow: View {
    let entry: ConversationalEntry
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.locale) private var locale

    var body: some View {
        switch entry.action {
        case let .push(route):
            NavigationLink(value: route) { label }
                .buttonStyle(.bodyFlowRow)
                .frame(minHeight: BodyFlowSpacing.minimumTapTarget)
                .accessibilityIdentifier(entry.id)
        case let .present(sheet):
            Button { router?.presentedSheet = sheet } label: { label }
                .buttonStyle(.bodyFlowRow)
                .frame(minHeight: BodyFlowSpacing.minimumTapTarget)
                .disabled(router == nil)
                .accessibilityIdentifier(entry.id)
        }
    }

    private var label: some View {
        let language = BodyFlowPresentationLanguage.resolve(locale)
        return HStack(spacing: BodyFlowSpacing.sm) {
            ConversationalEntryGlyph(entry: entry, diameter: 32)
            VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                Text(verbatim: entry.title(language))
                    .font(BodyFlowTypography.body.weight(.semibold))
                    .foregroundStyle(BodyFlowColor.primaryText)
                Text(verbatim: entry.detail(language))
                    .font(BodyFlowTypography.caption)
                    .foregroundStyle(BodyFlowColor.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
