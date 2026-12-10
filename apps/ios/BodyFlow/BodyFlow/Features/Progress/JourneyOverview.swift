import Charts
import SwiftUI

/// The top of Journey in the four-tab navigation: the weight in focus with
/// its line, the streaks, the 7,700 block and the next reevaluation, then
/// the weight registration and the history that left the "Mais" menu.
/// Every figure is the server's; the app only counts the days to the
/// reevaluation date the server sent.
struct JourneyPresentation: Equatable, Sendable {
    let weightText: String?
    let weightDateText: String?
    /// The official weights, oldest first, for the line.
    let weights: [ProgressTrendsPresentation.WeightPoint]
    /// Where the line starts ("Início: 22 de jun. · 80,0 kg"), the one
    /// figure of the old trends weight card the hero does not repeat.
    let weightStartText: String?
    let currentStreakText: String?
    let longestStreakText: String?
    let reevaluationText: String?
    let reevaluationDateText: String?
    let completedBlocksText: String?
    let showsBlock: Bool

    init(
        snapshot: ProgressSnapshot?,
        profile: ProfileWeightSnapshot?,
        trends: TrendsSnapshot?,
        language: SupportedAppLanguage,
        serverLocalDate: String?,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        let english = language == .englishUnitedStates
        // The latest official measurement (the profile) leads; the progress
        // ledger's value is the fallback.
        let weight = profile?.weightKG ?? snapshot?.currentWeight
        weightText = weight.map { ProgressTrendsPresentation.kilograms($0, language: language) }
        // "Hoje"/"Ontem" are read against the server's local day when it is
        // known; the phone's clock only stands in when it is not.
        let today = serverLocalDate.flatMap { BodyFlowDisplayFormat.day(fromISO: $0, calendar: calendar) }
        let sourceKey: String.LocalizationValue?
        switch profile?.instantSource {
        case "measured": sourceKey = "journey.weight.measured"
        case "recorded": sourceKey = "journey.weight.recorded"
        default: sourceKey = nil
        }
        if profile?.weightKG != nil, let measured = profile?.measuredAt, let key = sourceKey {
            weightDateText = String(format: Self.copy(key, language),
                BodyFlowDisplayFormat.day(measured.value, now: today ?? now, english: english, calendar: calendar))
        } else {
            weightDateText = nil
        }
        weights = trends.map { ProgressTrendsPresentation(snapshot: $0, language: language).weights } ?? []
        if weights.count >= 2, let first = weights.first {
            weightStartText = String(format: Self.copy("journey.weight.start", language), first.label,
                ProgressTrendsPresentation.kilograms(Decimal(first.kilograms), language: language))
        } else {
            weightStartText = nil
        }
        currentStreakText = snapshot.map { Self.days($0.currentStreak, language: language) }
        longestStreakText = snapshot.map { Self.days($0.longestStreak, language: language) }

        if let raw = snapshot?.nextReevaluation,
           let date = BodyFlowDisplayFormat.day(fromISO: raw, calendar: calendar) {
            let dateText = BodyFlowDisplayFormat.day(date, now: today ?? now, english: english,
                                                     calendar: calendar)
            if let today {
                // Two server days apart, counted; never against the phone.
                let count = Self.daysUntil(date, now: today, calendar: calendar)
                reevaluationText = Self.reevaluation(days: count, language: language)
                reevaluationDateText = (0...1).contains(count) ? nil : dateText
            } else {
                reevaluationText = dateText
                reevaluationDateText = nil
            }
        } else {
            reevaluationText = nil
            reevaluationDateText = nil
        }

        let policy = snapshot?.blockPresentationPolicy ?? .unknown
        showsBlock = policy.showsBlock
        if showsBlock, snapshot?.clinicalPolicy?.hide.block != true, let blocks = snapshot?.blocksCompleted {
            completedBlocksText = String(format: Self.copy("journey.block.completed", language),
                                         ProfileHeaderPresentation.number(Decimal(blocks), language: language))
        } else {
            completedBlocksText = nil
        }
    }

    /// Whole calendar days from today to the date (negative when it passed).
    static func daysUntil(_ date: Date, now: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                to: calendar.startOfDay(for: date)).day ?? 0
    }

    static func reevaluation(days: Int, language: SupportedAppLanguage) -> String {
        switch days {
        case ..<0: copy("journey.reevaluation.overdue", language)
        case 0: copy("journey.reevaluation.today", language)
        case 1: copy("journey.reevaluation.tomorrow", language)
        default: String(format: copy("journey.reevaluation.in-days", language),
                        ProfileHeaderPresentation.number(Decimal(days), language: language))
        }
    }

    private static func days(_ value: Int, language: SupportedAppLanguage) -> String {
        let key: String.LocalizationValue = value == 1 ? "progress.day.singular" : "progress.day.plural"
        return "\(ProfileHeaderPresentation.number(Decimal(value), language: language)) "
            + ProgressCopy.string(key, language: language)
    }

    private static func copy(_ key: String.LocalizationValue, _ language: SupportedAppLanguage) -> String {
        ProgressCopy.string(key, language: language)
    }
}

@MainActor
struct JourneyOverview: View {
    let presentation: JourneyPresentation
    let entries: [ConversationalEntry]
    /// The weight readers have not answered yet.
    var isLoading = false
    /// The profile weight read failed: the card says so and offers a retry.
    var weightRetry: (@MainActor () -> Void)? = nil
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
            weightHero
                .bodyFlowArrival(index: 0)
            tiles
                .bodyFlowArrival(index: 1)
            if presentation.showsBlock {
                blockLink
                    .bodyFlowArrival(index: 2)
            }
            let history = entries.filter { if case .push = $0.action { return true } else { return false } }
            if !history.isEmpty {
                VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
                    BodyFlowSectionHeader(copy("journey.history.section"), symbol: .history)
                    ForEach(history) { ConversationalEntryRow(entry: $0) }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("journey.history-section")
                .bodyFlowArrival(index: 3)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("journey.overview")
    }

    // MARK: Weight

    private var weightHero: some View {
        BodyFlowCard(surface: .card) {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
                HStack(spacing: BodyFlowSpacing.sm) {
                    BodyFlowDomainGlyph(domain: .progress, diameter: 36)
                    Text(verbatim: copy("journey.weight.title"))
                        .font(BodyFlowTypography.cardTitle)
                        .foregroundStyle(BodyFlowColor.primaryText)
                        .accessibilityAddTraits(.isHeader)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: presentation.weightText ?? (isLoading ? "00,0 kg" : copy("progress.not-available")))
                        .font(BodyFlowTypography.metricLarge)
                        .foregroundStyle(BodyFlowColor.primaryText)
                        .redacted(reason: isLoading && presentation.weightText == nil ? .placeholder : [])
                        .accessibilityIdentifier("journey.weight.value")
                    if let date = presentation.weightDateText {
                        Text(verbatim: date)
                            .font(BodyFlowTypography.caption)
                            .foregroundStyle(BodyFlowColor.secondaryText)
                            .accessibilityIdentifier("journey.weight.date")
                    }
                }
                .accessibilityElement(children: .combine)
                if presentation.weights.count >= 2 {
                    JourneyWeightLine(points: presentation.weights)
                        .frame(height: 96)
                        .accessibilityLabel(copy("journey.weight.chart"))
                    if let start = presentation.weightStartText {
                        Text(verbatim: start)
                            .font(BodyFlowTypography.caption)
                            .foregroundStyle(BodyFlowColor.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("journey.weight.start")
                    }
                }
                if let weightRetry {
                    VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
                        BodyFlowStatusLine(copy("progress.weight.read-failed"), kind: .warning)
                        Button(copy("progress.weight.retry"), action: weightRetry)
                            .buttonStyle(BodyFlowButtonStyle(role: .secondary))
                            .accessibilityIdentifier("journey.weight.retry")
                    }
                }
                ForEach(entries.filter { if case .present = $0.action { return true } else { return false } }) {
                    ConversationalEntryRow(entry: $0)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("journey.weight")
    }

    // MARK: Streak and reevaluation

    @ViewBuilder private var tiles: some View {
        let items = tileItems
        if !items.isEmpty {
            if dynamicTypeSize <= .xLarge {
                HStack(alignment: .top, spacing: BodyFlowSpacing.sm) {
                    ForEach(items, id: \.id) { tile($0) }
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
                    ForEach(items, id: \.id) { tile($0) }
                }
            }
        }
    }

    private struct Tile {
        let id: String
        let title: String
        let value: String
        let caption: String?
        let symbol: BodyFlowSymbol
        let role: BodyFlowColor.Role
    }

    private var tileItems: [Tile] {
        var items: [Tile] = []
        if let current = presentation.currentStreakText {
            items.append(Tile(id: "journey.streak", title: copy("journey.streak.title"), value: current,
                caption: presentation.longestStreakText.map { String(format: copy("journey.streak.longest"), $0) },
                symbol: .streak, role: .blockVivid))
        }
        if let reevaluation = presentation.reevaluationText {
            items.append(Tile(id: "journey.reevaluation", title: copy("journey.reevaluation.title"),
                value: reevaluation, caption: presentation.reevaluationDateText,
                symbol: .reevaluation, role: .progressVivid))
        }
        return items
    }

    private func tile(_ item: Tile) -> some View {
        BodyFlowCard(surface: .elevated, padding: BodyFlowSpacing.sm) {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                Label(verbatim: item.title, symbol: item.symbol)
                    .font(BodyFlowTypography.caption.weight(.semibold))
                    .foregroundStyle(BodyFlowColor.color(item.role))
                Text(verbatim: item.value)
                    .font(BodyFlowTypography.headline.monospacedDigit())
                    .foregroundStyle(BodyFlowColor.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let caption = item.caption {
                    Text(verbatim: caption)
                        .font(BodyFlowTypography.caption)
                        .foregroundStyle(BodyFlowColor.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(item.id)
    }

    // MARK: Block

    private var blockLink: some View {
        NavigationLink(value: AppRoute.progress(.block7700)) {
            BodyFlowCard(surface: .card) {
                HStack(spacing: BodyFlowSpacing.sm) {
                    BodyFlowDomainGlyph(domain: .block, diameter: 36)
                    VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                        Text(verbatim: copy("progress.block.title"))
                            .font(BodyFlowTypography.headline)
                            .foregroundStyle(BodyFlowColor.primaryText)
                        Text(verbatim: presentation.completedBlocksText ?? copy("progress.block.action.detail"))
                            .font(BodyFlowTypography.caption)
                            .foregroundStyle(BodyFlowColor.secondaryText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: BodyFlowSpacing.xs)
                    Image(symbol: .chevron)
                        .font(BodyFlowTypography.caption.weight(.semibold))
                        .foregroundStyle(BodyFlowColor.secondaryText)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.bodyFlowRow)
        .accessibilityIdentifier("progress.block.detail")
        .bodyFlowZoomSource(.progress(.block7700))
    }

    private func copy(_ key: String.LocalizationValue) -> String {
        ProgressCopy.string(key, language: BodyFlowPresentationLanguage.resolve(locale))
    }
}

/// The official weights as a line that draws itself once on arrival; under
/// Reduce Motion it is drawn at once.
@MainActor
struct JourneyWeightLine: View {
    let points: [ProgressTrendsPresentation.WeightPoint]
    @Environment(\.bodyFlowReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        let values = points.map(\.kilograms)
        let low = (values.min() ?? 0) - 1
        let high = (values.max() ?? 1) + 1
        Chart(points) { point in
            LineMark(x: .value("date", point.date), y: .value("kg", drawn || reduceMotion ? point.kilograms : low))
                .interpolationMethod(.catmullRom)
                .foregroundStyle(BodyFlowColor.color(.progressVivid))
                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
            PointMark(x: .value("date", point.date), y: .value("kg", drawn || reduceMotion ? point.kilograms : low))
                .foregroundStyle(BodyFlowColor.color(.progressVivid))
                .symbolSize(point.id == points.last?.id ? 60 : 18)
        }
        .chartYScale(domain: low...high)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .onAppear {
            withAnimation(BodyFlowMotion.animation(.sweep, reduceMotion: reduceMotion)) { drawn = true }
        }
        .accessibilityElement(children: .ignore)
    }
}
