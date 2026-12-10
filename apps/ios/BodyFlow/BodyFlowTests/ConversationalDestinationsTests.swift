import Foundation
import Testing
@testable import BodyFlow

/// Entrega 4: the "Mais" menu is gone. Every destination it had must still
/// be one tap away from a visible root, and every figure the new screens
/// show must be the server's own value.
@MainActor
@Suite("Four-tab navigation keeps every former Mais destination")
struct ConversationalDestinationsTests {
    @Test("every former Mais entry has a replacement drawn on a reachable surface")
    func noDestinationLost() {
        let visible = Set(AppNavigationLayout.conversationalPreview.visibleTabs)
        for route in ConversationalDestinations.formerMoreMenu {
            let replacements = ConversationalDestinations.replacements(for: route)
            #expect(!replacements.isEmpty, "Lost: \(route)")
            for entry in replacements {
                #expect(ConversationalDestinations.all.contains(entry))
                #expect(visible.contains(entry.surface.reachedFrom.tab), "\(entry.id) is not under a visible tab")
            }
        }
    }

    @Test("the four registrations of the old Registrar screen are all offered")
    func registrationsSplit() {
        let sheets = ConversationalDestinations.replacements(for: .legacyRoot(.register)).compactMap { entry in
            if case let .present(sheet) = entry.action { return sheet } else { return nil }
        }
        #expect(Set(sheets.map(\.id)) == Set([
            AppSheet.registration(.meal).id, AppSheet.registration(.hydration).id,
            AppSheet.registration(.training).id, AppSheet.registration(.weight).id,
        ]))
    }

    @Test("pushed entries keep the former route identity")
    func routesKept() {
        #expect(ConversationalDestinations.replacements(for: .legacyRoot(.plan)).map(\.id) == ["profile.plans"])
        #expect(ConversationalDestinations.replacements(for: .content(.library(initialSelection: .all))).map(\.id)
            == ["profile.library"])
        #expect(ConversationalDestinations.replacements(for: .flowChat).map(\.id) == ["journey.earlier-conversations"])
        #expect(ConversationalDestinations.replacements(for: .mainHistory).map(\.id) == ["journey.history"])
        #expect(ConversationalDestinations.replacements(for: .legacyRoot(.today)).map(\.id) == ["navigation.day-summary"])
        #expect(ConversationalDestinations.daySummary.action == .push(.daySummary))
        #expect(AppRoute.daySummary.tab == .today)
    }

    @Test("pushed surfaces are themselves reachable: day summary from Flow, Profile from every root")
    func nestedSurfacesReachable() {
        let pushes = Set(ConversationalDestinations.all.compactMap { entry -> AppRoute? in
            if case let .push(route) = entry.action { return route } else { return nil }
        })
        for surface in ConversationalSurface.allCases {
            if let route = surface.reachedFrom.route { #expect(pushes.contains(route), "\(surface) unreachable") }
        }
        #expect(ConversationalDestinations.entries(on: .flowToolbar).map(\.id) == ["navigation.day-summary"])
        #expect(ConversationalDestinations.entries(on: .rootToolbar).map(\.id) == ["navigation.profile"])
    }

    @Test("identifiers are unique and every entry has copy in both languages", arguments: SupportedAppLanguage.allCases)
    func identifiersAndCopy(_ language: SupportedAppLanguage) {
        let all = ConversationalDestinations.all
        #expect(Set(all.map(\.id)).count == all.count)
        for entry in all {
            let title = entry.title(language), detail = entry.detail(language)
            #expect(!title.isEmpty && !title.hasPrefix("navigation."), "\(entry.titleKey)")
            #expect(!detail.isEmpty && !detail.hasPrefix("navigation."), "\(entry.detailKey)")
        }
    }

    @Test("without registration the sheets are hidden but every push stays")
    func registrationUnavailable() {
        for surface in ConversationalSurface.allCases {
            let offered = ConversationalDestinations.entries(on: surface, registrationAvailable: false)
            #expect(offered.allSatisfy { !$0.requiresRegistration })
            #expect(offered.count == ConversationalDestinations.entries(on: surface).filter { !$0.requiresRegistration }.count)
        }
        #expect(ConversationalDestinations.entries(on: .daySummary, registrationAvailable: false).isEmpty)
    }

    @Test("the day summary has no zoom until the Hoje strip gives it a source")
    func zoomRoute() {
        // A zoom with no source changes the back gesture for nothing.
        #expect(!AppShellView.zoomRoutes.contains(.daySummary))
    }
}

@Suite("Profile header shows only the server's values")
struct ProfileHeaderPresentationTests {
    private func profile(goalType: String?, goalValue: Decimal?, height: Decimal? = 172, weight: Decimal? = 81.4)
        -> ProfileWeightSnapshot
    {
        var snapshot = ProfileWeightSnapshot(weightKG: weight, measuredAt: nil, instantSource: nil)
        snapshot.heightCM = height
        snapshot.goalType = goalType
        snapshot.goalValue = goalValue
        snapshot.currentProtocol = "perda_peso"
        return snapshot
    }

    @Test("each goal code reads as a person reads it; an unknown code shows nothing")
    func goals() {
        let pt = SupportedAppLanguage.portugueseBrazil
        #expect(ProfileHeaderPresentation.goal(type: "peso_kg", value: 75, language: pt) == "Meta: 75 kg")
        #expect(ProfileHeaderPresentation.goal(type: "BF", value: 18.5, language: pt) == "Meta: 18,5% de gordura")
        #expect(ProfileHeaderPresentation.goal(type: "IMC", value: 24, language: pt) == "Meta: IMC 24")
        #expect(ProfileHeaderPresentation.goal(type: "BF", value: 18.5, language: .englishUnitedStates)
            == "Goal: 18.5% body fat")
        #expect(ProfileHeaderPresentation.goal(type: "outro", value: 10, language: pt) == nil)
        #expect(ProfileHeaderPresentation.goal(type: "peso_kg", value: nil, language: pt) == nil)
    }

    @Test("weight and height keep the sent value; without a policy the objective and goal stay hidden")
    func figuresAndPolicy() {
        let presentation = ProfileHeaderPresentation(
            profile: profile(goalType: "peso_kg", goalValue: 75), today: nil, progressPolicy: nil,
            language: .portugueseBrazil)
        #expect(presentation.weightText == "81,4 kg")
        #expect(presentation.heightText == "172 cm")
        #expect(presentation.objectiveText == nil && presentation.goalText == nil)
        #expect(presentation.dailyTargetsText == nil)

        let empty = ProfileHeaderPresentation(
            profile: profile(goalType: nil, goalValue: nil, height: nil, weight: nil), today: nil,
            progressPolicy: nil, language: .portugueseBrazil)
        #expect(empty.isEmpty)
    }

    @Test("the goal follows the clinical policy: shown when allowed, hidden when paused or hidden")
    func goalPolicy() throws {
        func policy(pause: Bool, hideObjective: Bool) throws -> CurrentClinicalPolicy {
            let object: [String: Any] = [
                "version": 1, "observed_at": "2026-12-09T12:00:00Z", "assessment": "complete",
                "recording_allowed": true, "pause_weight_loss_guidance": pause,
                "professional_assessment_recommended": false, "phase_selection_pending": false,
                "target_source": "assigned_phase",
                "hide": ["objective": hideObjective, "calories": false, "protein": false,
                         "balance": false, "block": false],
            ]
            return try JSONDecoder().decode(
                CurrentClinicalPolicy.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let snapshot = profile(goalType: "peso_kg", goalValue: 75)
        let open = ProfileHeaderPresentation(profile: snapshot, today: nil,
            progressPolicy: try policy(pause: false, hideObjective: false), language: .portugueseBrazil)
        #expect(open.goalText == "Meta: 75 kg")
        let paused = ProfileHeaderPresentation(profile: snapshot, today: nil,
            progressPolicy: try policy(pause: true, hideObjective: false), language: .portugueseBrazil)
        #expect(paused.goalText == nil)
        let hidden = ProfileHeaderPresentation(profile: snapshot, today: nil,
            progressPolicy: try policy(pause: false, hideObjective: true), language: .portugueseBrazil)
        #expect(hidden.goalText == nil && hidden.objectiveText == nil)
    }

    @Test("an empty profile shows nothing")
    func emptyProfile() {
        let empty = ProfileHeaderPresentation(
            profile: profile(goalType: nil, goalValue: nil, height: nil, weight: nil), today: nil,
            progressPolicy: nil, language: .portugueseBrazil)
        #expect(empty.isEmpty)
    }
}

@Suite("Journey counts only the days to the date the server sent")
struct JourneyPresentationTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        return calendar
    }

    @Test("days until the reevaluation, in whole calendar days")
    func reevaluationDays() throws {
        let now = try #require(BodyFlowDisplayFormat.day(fromISO: "2026-12-09", calendar: calendar))
        func days(_ iso: String) throws -> Int {
            let date = try #require(BodyFlowDisplayFormat.day(fromISO: iso, calendar: calendar))
            return JourneyPresentation.daysUntil(date, now: now, calendar: calendar)
        }
        #expect(try days("2026-12-09") == 0)
        #expect(try days("2026-12-10") == 1)
        #expect(try days("2027-01-08") == 30)
        #expect(try days("2026-12-01") == -8)
    }

    @Test("the reevaluation reads as today, tomorrow, in N days or passed")
    func reevaluationCopy() {
        let pt = SupportedAppLanguage.portugueseBrazil
        #expect(JourneyPresentation.reevaluation(days: 0, language: pt) == "Hoje")
        #expect(JourneyPresentation.reevaluation(days: 1, language: pt) == "Amanhã")
        #expect(JourneyPresentation.reevaluation(days: 12, language: pt) == "Em 12 dias")
        #expect(JourneyPresentation.reevaluation(days: -3, language: pt) == "Data passada")
        #expect(JourneyPresentation.reevaluation(days: 12, language: .englishUnitedStates) == "In 12 days")
    }
}

@Suite("Journey shows each figure once")
struct JourneyOmissionTests {
    private func snapshot(blockOn: Bool, reevaluation: String?) -> ProgressSnapshot {
        var snapshot = ProgressSnapshot(
            xpTotal: 120, level: 2, currentStreak: 4, longestStreak: 9, blocksCompleted: 3,
            deficitBlock: 611, currentWeight: 80, currentBodyFatPercent: 21, badgesEarned: [],
            lastActiveDate: "2026-12-08", nextReevaluation: reevaluation,
            updatedAt: APITimestamp(value: Date(timeIntervalSince1970: 1_796_000_000))
        )
        snapshot.currentProtocol = "recomposicao"
        snapshot.block7700Enabled = blockOn
        return snapshot
    }

    private func journey(_ snapshot: ProgressSnapshot?) -> JourneyPresentation {
        JourneyPresentation(snapshot: snapshot, profile: nil, trends: nil, language: .portugueseBrazil,
                            serverLocalDate: "2026-12-09")
    }

    @Test("everything the overview draws leaves the progress content below it")
    func overviewCoversItsFigures() {
        let omitted = ProgressContentOmission.covered(by: journey(snapshot(blockOn: true, reevaluation: "2027-01-08")))
        #expect(omitted == [.weight, .streaks, .completedBlocks, .nextReevaluation])
    }

    @Test("what the overview does not draw stays below, once")
    func uncoveredFiguresStay() {
        let noBlock = ProgressContentOmission.covered(by: journey(snapshot(blockOn: false, reevaluation: nil)))
        #expect(noBlock == [.weight, .streaks])
        // Without the progress read, the overview has no streaks to show.
        #expect(ProgressContentOmission.covered(by: journey(nil)) == [.weight])
    }

    @Test("the line's start is the one trends weight figure the hero adds")
    func weightStart() throws {
        let trends = TrendsSnapshot(days: 30, daily: [], weights: [
            TrendsWeight(date: "2026-06-22", weightKG: 80),
            TrendsWeight(date: "2026-07-20", weightKG: Decimal(string: "78.4")!),
        ])
        let two = JourneyPresentation(snapshot: nil, profile: nil, trends: trends,
                                      language: .portugueseBrazil, serverLocalDate: nil)
        let start = try #require(two.weightStartText)
        #expect(start.hasPrefix("Início: "))
        #expect(start.contains("80"))
        #expect(!start.contains("78,4"))
        let one = JourneyPresentation(snapshot: nil, profile: nil,
                                      trends: TrendsSnapshot(days: 30, daily: [], weights: [trends.weights[0]]),
                                      language: .portugueseBrazil, serverLocalDate: nil)
        #expect(one.weightStartText == nil)
    }
}
