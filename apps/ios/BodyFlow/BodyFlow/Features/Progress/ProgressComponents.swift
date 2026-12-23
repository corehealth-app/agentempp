import Foundation
import SwiftUI

struct ProgressMedalRow: Identifiable, Equatable, Sendable {
    struct ID: Hashable, Sendable {
        let offset: Int
        let text: String
    }

    let id: ID
    let text: String

    init(offset: Int, text: String) {
        id = ID(offset: offset, text: text)
        self.text = text
    }
}

struct ProgressTabSelectionAction: Equatable, Sendable {
    let destination: AppTab

    @MainActor
    func perform(on selection: Binding<AppTab>) {
        selection.wrappedValue = destination
    }
}

enum ProgressActionColorToken: Equatable, Sendable {
    case brandPrimary
    case onPrimary
    case achievement
    case onAchievement

    var color: Color {
        switch self {
        case .brandPrimary: BodyFlowColor.color(.brandPrimary)
        case .onPrimary: BodyFlowColor.color(.onPrimary)
        case .achievement: BodyFlowColor.achievement
        case .onAchievement: BodyFlowColor.onAchievement
        }
    }
}

struct ProgressActionAppearance: Equatable, Sendable {
    let background: ProgressActionColorToken
    let foreground: ProgressActionColorToken

    static let streakRestart = ProgressActionAppearance(
        background: .brandPrimary,
        foreground: .onPrimary
    )
}

enum ProgressGamificationSectionKind: Hashable, Sendable {
    case officialSummary
    case streakRestart
    case earnedMedals
}

enum ProgressGamificationSection: Identifiable, Equatable, Sendable {
    case officialSummary
    case streakRestart(
        message: String,
        actionTitle: String,
        action: ProgressTabSelectionAction,
        appearance: ProgressActionAppearance
    )
    case earnedMedals(rows: [ProgressMedalRow], emptyMessage: String?)

    var id: ProgressGamificationSectionKind { kind }

    var kind: ProgressGamificationSectionKind {
        switch self {
        case .officialSummary: .officialSummary
        case .streakRestart: .streakRestart
        case .earnedMedals: .earnedMedals
        }
    }
}

struct ProgressPresentation: Equatable, Sendable {
    let blockPolicy: Block7700PresentationPolicy
    /// The official integers, kept beside their texts only so the figures
    /// can count up to them when they appear; never used in arithmetic.
    let xpTotal: Int
    let level: Int
    let currentStreak: Int
    let xpText: String
    let levelText: String
    /// The level number alone, drawn inside the level badge.
    let levelNumberText: String
    let currentStreakText: String
    /// `currentStreakText` split in number and unit for the large figure.
    let currentStreakNumberText: String
    let currentStreakUnitText: String
    let longestStreakText: String
    let completedBlocksText: String
    let deficitBlockText: String
    let weightText: String
    let bodyFatText: String
    let bodyFatOriginText: String?
    let badges: [String]
    let medalRows: [ProgressMedalRow]
    let streakRestartMessage: String?
    let streakRestartActionTitle: String?
    let streakRestartDestination: AppTab?
    let gamificationSections: [ProgressGamificationSection]
    let lastActiveDateText: String
    let nextReevaluationText: String
    let updatedAtText: String

    init(
        snapshot: ProgressSnapshot,
        language: SupportedAppLanguage = .portugueseBrazil
    ) {
        let policy = snapshot.blockPresentationPolicy
        blockPolicy = policy
        xpTotal = snapshot.xpTotal
        level = snapshot.level
        currentStreak = snapshot.currentStreak
        xpText = "\(Self.integer(snapshot.xpTotal, language: language)) XP"
        levelNumberText = Self.integer(snapshot.level, language: language)
        levelText = "\(Self.copy("progress.level", language)) \(levelNumberText)"
        currentStreakText = Self.days(snapshot.currentStreak, language: language)
        currentStreakNumberText = Self.integer(snapshot.currentStreak, language: language)
        currentStreakUnitText = Self.copy(
            snapshot.currentStreak == 1 ? "progress.day.singular" : "progress.day.plural",
            language
        )
        longestStreakText = Self.days(snapshot.longestStreak, language: language)
        let blocks = snapshot.clinicalPolicy?.hide.block == true ? nil : snapshot.blocksCompleted
        let deficit = snapshot.clinicalPolicy?.hide.block == true ? nil : snapshot.deficitBlock
        completedBlocksText = blocks.map { Self.integer($0, language: language) }
            ?? Self.copy("progress.not-available", language)
        deficitBlockText = deficit.map { "\(Self.integer($0, language: language)) kcal" }
            ?? Self.copy("progress.not-available", language)
        weightText = snapshot.currentWeight.map {
            "\(Self.decimal($0, language: language)) kg"
        } ?? Self.copy("progress.not-available", language)
        bodyFatText = snapshot.currentBodyFatPercent.map {
            "\(Self.decimal($0, language: language))%"
        } ?? Self.copy("progress.not-available", language)
        bodyFatOriginText = snapshot.currentBodyFatPercent != nil
            && snapshot.currentBodyFatOrigin == "signup_photos"
            ? Self.copy("progress.metric.body-fat.photo-origin", language) : nil
        // Filtered on the server's own text; only then cleaned for display
        // (the app never shows "MPP") and each name shown once, in the
        // server's order, keeping the position of its first occurrence. The
        // stored list is not touched.
        var seenNames = Set<String>()
        let visibleMedals = snapshot.badgesEarned.enumerated()
            .filter { _, text in policy.showsBlock || text != "Primeiro Bloco" }
            .map { offset, text in (offset, ProgressDisplayName.withoutMethodName(text)) }
            .filter { _, text in !text.isEmpty && seenNames.insert(text).inserted }
        badges = visibleMedals.map(\.1)
        medalRows = visibleMedals.map { offset, text in
            ProgressMedalRow(offset: offset, text: text)
        }
        if snapshot.currentStreak == 0 {
            streakRestartMessage = Self.copy("progress.streak.restart-message", language)
            streakRestartActionTitle = Self.copy("progress.streak.restart-action", language)
            streakRestartDestination = .today
        } else {
            streakRestartMessage = nil
            streakRestartActionTitle = nil
            streakRestartDestination = nil
        }
        var sections: [ProgressGamificationSection] = [.officialSummary]
        if
            let message = streakRestartMessage,
            let actionTitle = streakRestartActionTitle,
            let destination = streakRestartDestination
        {
            sections.append(
                .streakRestart(
                    message: message,
                    actionTitle: actionTitle,
                    action: ProgressTabSelectionAction(destination: destination),
                    appearance: .streakRestart
                )
            )
        }
        sections.append(
            .earnedMedals(
                rows: medalRows,
                emptyMessage: medalRows.isEmpty
                    ? Self.copy("progress.medals.empty", language) : nil
            )
        )
        gamificationSections = sections
        lastActiveDateText = snapshot.lastActiveDate.map {
            Self.date($0, language: language)
        } ?? Self.copy("progress.not-available", language)
        nextReevaluationText = snapshot.nextReevaluation.map {
            Self.date($0, language: language)
        } ?? Self.copy("progress.not-available", language)
        updatedAtText = Self.timestamp(snapshot.updatedAt, language: language)
    }

    static func integer(
        _ value: Int,
        language: SupportedAppLanguage
    ) -> String {
        let formatter = NumberFormatter()
        formatter.locale = language.formattingLocale
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private static func decimal(
        _ value: Decimal,
        language: SupportedAppLanguage
    ) -> String {
        let formatter = NumberFormatter()
        formatter.locale = language.formattingLocale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter.string(from: value as NSDecimalNumber) ?? "\(value)"
    }

    private static func date(
        _ value: String,
        language: SupportedAppLanguage
    ) -> String {
        let source = DateFormatter()
        source.locale = Locale(identifier: "en_US_POSIX")
        source.timeZone = TimeZone(secondsFromGMT: 0)
        source.dateFormat = "yyyy-MM-dd"
        guard let date = source.date(from: value) else { return value }
        let formatter = DateFormatter()
        formatter.locale = language.formattingLocale
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = language == .englishUnitedStates
            ? "MM/dd/yyyy" : "dd/MM/yyyy"
        return formatter.string(from: date)
    }

    private static func timestamp(
        _ value: APITimestamp,
        language: SupportedAppLanguage
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.formattingLocale
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = language == .englishUnitedStates
            ? "MM/dd/yyyy" : "dd/MM/yyyy"
        return formatter.string(from: value.value)
    }

    private static func days(
        _ value: Int,
        language: SupportedAppLanguage
    ) -> String {
        let key: String.LocalizationValue
        if value == 1 {
            key = "progress.day.singular"
        } else {
            key = "progress.day.plural"
        }
        return "\(integer(value, language: language)) \(copy(key, language))"
    }

    private static func copy(
        _ key: String.LocalizationValue,
        _ language: SupportedAppLanguage
    ) -> String {
        ProgressCopy.string(key, language: language)
    }
}

enum ProgressCopy {
    static func string(
        _ key: String.LocalizationValue,
        language: SupportedAppLanguage
    ) -> String {
        (try? AppLocalization.string(key, for: language)) ?? String(localized: key)
    }
}

/// What Journey's overview already shows, so the progress content below it
/// leaves it out: each figure appears once on the screen.
struct ProgressContentOmission: OptionSet, Sendable {
    let rawValue: Int
    static let weight = Self(rawValue: 1 << 0)
    static let streaks = Self(rawValue: 1 << 1)
    static let completedBlocks = Self(rawValue: 1 << 2)
    static let nextReevaluation = Self(rawValue: 1 << 3)

    /// The overview always draws the weight (value, failure or placeholder)
    /// and the streaks when the progress read answered; the block count and
    /// the reevaluation only when it has them.
    static func covered(by journey: JourneyPresentation) -> Self {
        var omitted: Self = [.weight]
        if journey.currentStreakText != nil { omitted.insert(.streaks) }
        if journey.completedBlocksText != nil { omitted.insert(.completedBlocks) }
        if journey.reevaluationText != nil { omitted.insert(.nextReevaluation) }
        return omitted
    }
}

/// The progress screen in Thiago's gamified layout (22/12), drawing only what
/// the server sends: the level card (level and total XP), the streak card
/// (current and longest streak, and the restart when it is zero), the medals
/// earned, the patient's numbers (weight, body fat and, when the objective
/// has it, the block figures) and the reference dates. There are no missions,
/// no XP forecast and no level thresholds: the server does not send them and
/// the app computes nothing.
@MainActor
struct ProgressContentView: View {
    let presentation: ProgressPresentation
    @Binding var selectedTab: AppTab
    var profileWeightState: FeatureReadState<ProfileWeightSnapshot>? = nil
    var retryProfileWeight: @MainActor () -> Void = {}
    /// Figures Journey's overview already shows above this content.
    var omitted: ProgressContentOmission = []
    /// What the root adds after the numbers (entry cards, charts, the block
    /// link), so the reference dates stay the last, quiet block.
    var supplementary: AnyView? = nil
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
            levelCard

            // Journey's overview already shows the streaks above this content.
            if !omitted.contains(.streaks) {
                streakCard
            }

            if !achievementSections.isEmpty {
                medalsCard(achievementSections)
            }

            numbersSection

            if let supplementary {
                supplementary
            }

            datesBlock
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("progress.received-values")
    }

    /// The official sections shown in the medals card, in the presentation's
    /// order. The streak restart is drawn inside the streak card.
    private var achievementSections: [ProgressGamificationSection] {
        presentation.gamificationSections.filter { $0.kind == .earnedMedals }
    }

    private var restartSection: ProgressGamificationSection? {
        presentation.gamificationSections.first { $0.kind == .streakRestart }
    }

    // MARK: Level card — level and total XP

    private var levelCard: some View {
        ProgressHeroSurface {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
                adaptiveStack(spacing: BodyFlowSpacing.md) {
                    ProgressLevelBadge(number: presentation.levelNumberText)
                    VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                        Text(verbatim: copy("progress.level.caption"))
                            .font(BodyFlowTypography.caption.weight(.semibold))
                            .foregroundStyle(BodyFlowColor.color(.heroSupporting))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: presentation.levelText)
                            .font(BodyFlowTypography.screenTitle)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(alignment: .center, spacing: BodyFlowSpacing.xs) {
                    Image(symbol: .xp)
                        .font(BodyFlowTypography.headline)
                        .foregroundStyle(BodyFlowColor.achievement)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: copy("progress.metric.xp-total"))
                            .font(BodyFlowTypography.caption)
                            .foregroundStyle(BodyFlowColor.color(.heroSupporting))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: presentation.xpText)
                            .font(BodyFlowTypography.metricSmall)
                            .fixedSize(horizontal: false, vertical: true)
                            .bodyFlowCountUp(xpFigure)
                    }
                }
                .padding(.horizontal, BodyFlowSpacing.sm)
                .padding(.vertical, BodyFlowSpacing.xs)
                .background(
                    BodyFlowColor.color(.onHero).opacity(BodyFlowOpacity.tintWash),
                    in: RoundedRectangle(cornerRadius: BodyFlowRadius.field, style: .continuous)
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(copy("progress.summary.accessibility"))
        .accessibilityIdentifier("progress.summary")
    }

    /// Counts the official total up when it appears; very large totals are
    /// drawn at once (the count works on a floating-point value).
    private var xpFigure: BodyFlowCountUp.Figure? {
        guard presentation.xpTotal > 0, presentation.xpTotal <= Self.countableLimit else { return nil }
        let language = language
        return BodyFlowCountUp.Figure(value: presentation.xpTotal) { value in
            "\(ProgressPresentation.integer(value, language: language)) XP"
        }
    }

    private static let countableLimit = 1_000_000

    // MARK: Streak card — current and longest streak

    private var streakCard: some View {
        BodyFlowCard(surface: .card) {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
                adaptiveStack(spacing: BodyFlowSpacing.md) {
                    ProgressFlameTile()
                    VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                        streakFigure(presentation.currentStreak)
                            .foregroundStyle(BodyFlowColor.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .bodyFlowCountUp(streakCountUp)
                        Text(verbatim: copy("progress.metric.current-streak"))
                            .font(BodyFlowTypography.supporting)
                            .foregroundStyle(BodyFlowColor.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Label {
                    Text(verbatim: "\(copy("progress.metric.longest-streak")): \(presentation.longestStreakText)")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(symbol: .longestStreak)
                        .foregroundStyle(BodyFlowColor.achievement)
                        .accessibilityHidden(true)
                }
                .font(BodyFlowTypography.supporting)
                .foregroundStyle(BodyFlowColor.secondaryText)

                if case let .streakRestart(message, actionTitle, action, appearance)? = restartSection {
                    Divider()
                    streakRestartBlock(
                        message: message,
                        actionTitle: actionTitle,
                        action: action,
                        appearance: appearance
                    )
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("progress.consistency")
    }

    /// "12 dias": the number large and the unit small, read as one text
    /// (the same words as `currentStreakText`).
    private func streakFigure(_ value: Int) -> Text {
        let number = value == presentation.currentStreak
            ? presentation.currentStreakNumberText
            : ProgressPresentation.integer(value, language: language)
        return Text(verbatim: number).font(BodyFlowTypography.metricLarge)
            + Text(verbatim: " \(presentation.currentStreakUnitText)").font(BodyFlowTypography.sectionTitle)
    }

    private var streakCountUp: BodyFlowCountUp.Figure? {
        guard presentation.currentStreak > 0, presentation.currentStreak <= Self.countableLimit else { return nil }
        let language = language
        let unit = presentation.currentStreakUnitText
        return BodyFlowCountUp.Figure(
            value: presentation.currentStreak,
            render: { "\(ProgressPresentation.integer($0, language: language)) \(unit)" },
            text: { streakFigure($0) }
        )
    }

    private func streakRestartBlock(
        message: String,
        actionTitle: String,
        action: ProgressTabSelectionAction,
        appearance: ProgressActionAppearance
    ) -> some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
            Text(message)
                .font(BodyFlowTypography.body)
                .foregroundStyle(BodyFlowColor.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                action.perform(on: $selectedTab)
            } label: {
                Text(actionTitle)
                    .frame(minHeight: BodyFlowSpacing.minimumTapTarget)
            }
            .buttonStyle(BodyFlowButtonStyle(role: Self.role(for: appearance)))
            .accessibilityIdentifier("progress.streak.resume-today")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("progress.streak.restart")
    }

    /// The presentation keeps naming the restart's colors; the button role
    /// that carries exactly that pair renders it.
    static func role(for appearance: ProgressActionAppearance) -> BodyFlowButtonRole {
        appearance.background == .brandPrimary && appearance.foreground == .onPrimary
            ? .primary
            : .secondary
    }

    // MARK: Medals card — the medals the server lists

    private func medalsCard(
        _ sections: [ProgressGamificationSection]
    ) -> some View {
        BodyFlowCard(surface: .card) {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
                ForEach(sections) { section in
                    if case let .earnedMedals(rows, emptyMessage) = section {
                        medalsBlock(rows: rows, emptyMessage: emptyMessage)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("progress.achievements")
    }

    private func medalsBlock(rows: [ProgressMedalRow], emptyMessage: String?) -> some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
            groupHeading(copy("progress.medals.title"))
            if let emptyMessage {
                Text(emptyMessage)
                    .font(BodyFlowTypography.body)
                    .foregroundStyle(BodyFlowColor.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ProgressRows(items: rows, columns: medalColumns, spacing: BodyFlowSpacing.sm) { medal in
                ProgressMedalBadge(name: medal.text)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(medal.text)
                    .accessibilityIdentifier("progress.medal.\(medal.id.offset)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("progress.badges")
    }

    private var medalColumns: Int {
        if dynamicTypeSize.isAccessibilitySize { return 1 }
        return dynamicTypeSize <= .xLarge ? 3 : 2
    }

    // MARK: Your numbers — measurements and, when shown, the block

    private enum NumberTile: Hashable {
        case weight, bodyFat, completedBlocks, deficit
    }

    private var numbersSection: some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
            BodyFlowSectionHeader(copy("progress.section.numbers"), symbol: .trends)

            ProgressRows(items: measurementTiles, columns: tileColumns, spacing: BodyFlowSpacing.sm) {
                numberTile($0)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("progress.measurements")

            if presentation.blockPolicy.showsBlock {
                ProgressRows(
                    items: blockTiles,
                    columns: tileColumns,
                    spacing: BodyFlowSpacing.sm
                ) {
                    numberTile($0)
                }
            } else if presentation.blockPolicy.showsExplanation {
                BodyFlowStatusLine(copy("progress.block.ineligible"), kind: .info)
                    .padding(.horizontal, BodyFlowSpacing.xxs)
                    .accessibilityIdentifier("progress.block.explanation")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("progress.body")
    }

    /// Each figure appears once: what Journey's overview shows is left out.
    private var measurementTiles: [NumberTile] {
        omitted.contains(.weight) ? [.bodyFat] : [.weight, .bodyFat]
    }

    private var blockTiles: [NumberTile] {
        omitted.contains(.completedBlocks) ? [.deficit] : [.completedBlocks, .deficit]
    }

    private var tileColumns: Int {
        dynamicTypeSize <= .xxLarge ? 2 : 1
    }

    @ViewBuilder
    private func numberTile(_ tile: NumberTile) -> some View {
        switch tile {
        case .weight:
            if let profileWeightState {
                ProgressTileSurface {
                    ProfileWeightContent(
                        state: profileWeightState,
                        language: language,
                        retryAction: retryProfileWeight
                    )
                }
            } else {
                ProgressStatTile(
                    title: copy("progress.metric.current-weight"),
                    value: presentation.weightText,
                    symbol: .weight
                )
            }
        case .bodyFat:
            ProgressStatTile(
                title: copy("progress.metric.body-fat"),
                value: presentation.bodyFatText,
                symbol: .bodyComposition
            ) {
                if let originText = presentation.bodyFatOriginText {
                    Text(verbatim: originText)
                        .font(BodyFlowTypography.caption)
                        .foregroundStyle(BodyFlowColor.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // One element (title, value and origin), as before the redesign,
            // so the figure keeps its own identifier.
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("progress.metric.body-fat")
        case .completedBlocks:
            ProgressStatTile(
                title: copy("progress.metric.completed-blocks"),
                value: presentation.completedBlocksText,
                symbol: .completedBlocks
            )
            .accessibilityIdentifier("progress.metric.completed-blocks")
        case .deficit:
            ProgressStatTile(
                title: copy("progress.metric.reported-deficit"),
                value: presentation.deficitBlockText,
                symbol: .deficit
            )
            .accessibilityIdentifier("progress.metric.reported-deficit")
        }
    }

    // MARK: Provenance

    private var datesBlock: some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
            Text(copy("progress.section.dates"))
                .font(BodyFlowTypography.caption)
                .foregroundStyle(BodyFlowColor.secondaryText)
                .accessibilityAddTraits(.isHeader)
            ProgressProvenanceRow(
                title: copy("progress.metric.last-activity"),
                value: presentation.lastActiveDateText
            )
            if !omitted.contains(.nextReevaluation) {
                ProgressProvenanceRow(
                    title: copy("progress.metric.next-reevaluation"),
                    value: presentation.nextReevaluationText
                )
                .accessibilityIdentifier("progress.metric.next-reevaluation")
            }
            ProgressProvenanceRow(
                title: copy("progress.metric.updated-at"),
                value: presentation.updatedAtText
            )
        }
        .padding(.horizontal, BodyFlowSpacing.xs)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("progress.dates")
    }

    // MARK: Building blocks

    /// Side by side at regular sizes; stacked at accessibility sizes so
    /// nothing is squeezed.
    @ViewBuilder
    private func adaptiveStack<Content: View>(
        spacing: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: spacing) { content() }
        } else {
            HStack(alignment: .center, spacing: spacing) { content() }
        }
    }

    private func groupHeading(_ title: String) -> some View {
        Text(verbatim: title)
            .font(BodyFlowTypography.cardTitle)
            .foregroundStyle(BodyFlowColor.primaryText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var language: SupportedAppLanguage {
        BodyFlowPresentationLanguage.resolve(locale)
    }

    private func copy(_ key: String.LocalizationValue) -> String {
        ProgressCopy.string(key, language: language)
    }
}

/// A reference date: label and received value in the supporting style, so
/// the block reads as provenance under the cards rather than as a fourth
/// card of figures.
@MainActor
private struct ProgressProvenanceRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let title: String
    let value: String

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                    titleText
                    valueText
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: BodyFlowSpacing.sm) {
                    titleText
                    Spacer(minLength: BodyFlowSpacing.sm)
                    valueText
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var titleText: some View {
        Text(verbatim: title)
            .font(BodyFlowTypography.supporting)
            .foregroundStyle(BodyFlowColor.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var valueText: some View {
        Text(verbatim: value)
            .font(BodyFlowTypography.supporting)
            .foregroundStyle(BodyFlowColor.primaryText)
            .fixedSize(horizontal: false, vertical: true)
    }
}


/// Latest official profile measurement; the progress ledger is not rewritten.
struct ProfileWeightPresentation {
    let snapshot: ProfileWeightSnapshot
    let language: SupportedAppLanguage
    var timeZone: TimeZone = .current

    var weightText: String {
        guard let weight = snapshot.weightKG else {
            return ProgressCopy.string("progress.not-available", language: language)
        }
        let formatter = NumberFormatter()
        formatter.locale = language.formattingLocale
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        return (formatter.string(from: NSDecimalNumber(decimal: weight)) ?? "") + " kg"
    }

    var dateText: String {
        guard snapshot.weightKG != nil, let date = snapshot.measuredAt,
              snapshot.instantSource == "measured" || snapshot.instantSource == "recorded" else {
            return ProgressCopy.string("progress.weight.date-unknown", language: language)
        }
        let formatter = DateFormatter()
        formatter.locale = language.formattingLocale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let key: String.LocalizationValue = snapshot.instantSource == "measured"
            ? "progress.weight.measured-at" : "progress.weight.recorded-at"
        return ProgressCopy.string(key, language: language) + " " + formatter.string(from: date.value)
    }
}

@MainActor
struct ProfileWeightContent: View {
    let state: FeatureReadState<ProfileWeightSnapshot>
    let language: SupportedAppLanguage
    let retryAction: @MainActor () -> Void

    var body: some View {
        // Tile content: the label with its glyph, the official value large
        // and its provenance; the root shows it in its own card while the
        // progress read is pending.
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
            ProgressTileLabel(
                title: ProgressCopy.string("progress.metric.current-weight", language: language),
                symbol: .weight
            )
            if let snapshot = state.presentation.value {
                let presentation = ProfileWeightPresentation(snapshot: snapshot, language: language)
                Text(presentation.weightText)
                    .font(BodyFlowTypography.metricSmall)
                    .foregroundStyle(BodyFlowColor.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("progress.profile-weight.value")
                Text(presentation.dateText)
                    .font(BodyFlowTypography.caption)
                    .foregroundStyle(BodyFlowColor.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("progress.profile-weight.date")
            }
            switch state {
            case .idle, .loading:
                BodyFlowDelayedProgress()
            case .loaded: EmptyView()
            case .empty, .unavailable:
                Text(ProgressCopy.string("progress.not-available", language: language))
                    .font(BodyFlowTypography.metricSmall)
                    .foregroundStyle(BodyFlowColor.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            case .offline, .failed:
                BodyFlowStatusLine(
                    ProgressCopy.string("progress.weight.read-failed", language: language),
                    kind: .warning,
                    font: BodyFlowTypography.caption
                )
                Button(ProgressCopy.string("progress.weight.retry", language: language), action: retryAction)
                    .buttonStyle(BodyFlowButtonStyle(role: .tertiary))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("progress.profile-weight")
    }
}
