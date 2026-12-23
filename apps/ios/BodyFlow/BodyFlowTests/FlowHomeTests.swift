import Foundation
import Testing

@testable import BodyFlow

@Suite("Flow home")
struct FlowHomeTests {
    // MARK: Saudação

    @Test("the greeting follows the hour of the day", arguments: [
        (0, FlowHomeGreeting.evening), (4, .evening), (5, .morning), (11, .morning),
        (12, .afternoon), (17, .afternoon), (18, .evening), (23, .evening),
    ])
    func greetingByHour(_ hour: Int, _ expected: FlowHomeGreeting) {
        #expect(FlowHomeGreeting.forHour(hour) == expected)
    }

    @Test("the greeting reads in Portuguese and English")
    func greetingText() {
        #expect(FlowHomeGreeting.morning.text(english: false) == "Bom dia!")
        #expect(FlowHomeGreeting.afternoon.text(english: false) == "Boa tarde!")
        #expect(FlowHomeGreeting.evening.text(english: false) == "Boa noite!")
        #expect(FlowHomeGreeting.morning.text(english: true) == "Good morning!")
    }

    @Test("the current greeting reads the hour from the given calendar")
    func currentGreetingUsesCalendar() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Sao_Paulo"))
        // 2026-07-20 15:00 UTC is 12:00 in São Paulo.
        let noon = Date(timeIntervalSince1970: 1_784_559_600)
        #expect(FlowHomeGreeting.current(now: noon, calendar: calendar) == .afternoon)
    }

    // MARK: Ação → começo da conversa

    @Test("each home action opens the conversation the way the design asks")
    func actionOpenings() {
        #expect(FlowHomeAction.resume.opening == .none)
        #expect(FlowHomeAction.text.opening == .focusComposer)
        #expect(FlowHomeAction.photo.opening == .photoCapture)
        #expect(FlowHomeAction.audio.opening == .voiceCapture)
        #expect(FlowHomeAction.water.opening == .focusComposer)
        #expect(FlowHomeAction.weight.opening == .focusComposer)
        #expect(FlowHomeAction.workout.opening == .focusComposer)
    }

    @Test("water, weight and workout leave a starting sentence; the rest leave nothing")
    func actionPrefills() {
        #expect(FlowHomeAction.water.composerPrefill(english: false) == "Bebi 250 ml de água")
        #expect(FlowHomeAction.weight.composerPrefill(english: false) == "Pesei ")
        #expect(FlowHomeAction.workout.composerPrefill(english: false) == "Fiz ")
        for action in [FlowHomeAction.resume, .text, .photo, .audio] {
            #expect(action.composerPrefill(english: false) == nil)
            #expect(action.composerPrefill(english: true) == nil)
        }
        #expect(FlowHomeAction.water.composerPrefill(english: true) == "I drank 250 ml of water")
    }

    @Test("the starting sentence never replaces a draft the person typed")
    func prefillKeepsDraft() {
        #expect(FlowHomeAction.composerText(current: "", applying: "Pesei ") == "Pesei ")
        #expect(FlowHomeAction.composerText(current: "  \n", applying: "Pesei ") == "Pesei ")
        #expect(FlowHomeAction.composerText(current: "almocei arroz", applying: "Pesei ") == nil)
        #expect(FlowHomeAction.composerText(current: "", applying: nil) == nil)
    }

    // MARK: Seu dia

    @Test("Seu dia lists the Today meals by type, the workouts and the water, as the server sent them")
    func dayRowsFromToday() throws {
        let snapshot = try BodyFlowTestFixtures.decodeInconsistentToday().data
        let descriptor = try day(snapshot, language: .portugueseBrazil)

        #expect(descriptor.rows.map(\.id) == [
            "meal.cafe", "meal.almoco", "meal.jantar",
            "workout.workout-z", "workout.workout-a", "water",
        ])
        let breakfast = descriptor.rows[0]
        #expect(breakfast.title == "Café da manhã")
        #expect(breakfast.detail == "09:00 · 211 kcal")
        #expect(breakfast.isDone && breakfast.action == nil)

        // The server's meal_gaps say lunch is expected and has no record.
        let lunch = descriptor.rows[1]
        #expect(lunch.title == "Almoço")
        #expect(lunch.detail == "Ainda não registrada")
        #expect(!lunch.isDone && lunch.action == .photo && lunch.actionTitle == "Registrar")

        #expect(descriptor.rows[2].detail == "20:15 · 407 kcal")

        let strength = descriptor.rows[3]
        #expect(strength.title == "Musculação")
        #expect(strength.detail == "Feito · 40 min")
        #expect(strength.isDone)

        // No hydration target: the amount alone, no bar.
        let water = descriptor.rows[5]
        #expect(water.title == "Água · 1.250 ml")
        #expect(water.progress == nil && !water.isDone)
        #expect(water.action == .water && water.actionTitle == "+250 ml")
    }

    @Test("with a hydration target the water row shows it and the server percentage")
    func waterWithTarget() throws {
        let half = try BodyFlowTestFixtures.decodeToday { data in
            data["hydration"] = [
                "consumed_ml": 1250, "target_ml": 2500, "remaining_ml": 1250,
                "percentage": 50, "status": "below_target",
            ]
        }.data
        let water = try #require(try day(half, language: .portugueseBrazil).rows.last)
        #expect(water.title == "Água · 1.250 ml de 2.500 ml")
        #expect(water.progress == 0.5)
        #expect(!water.isDone)

        let full = try BodyFlowTestFixtures.decodeToday { data in
            data["hydration"] = [
                "consumed_ml": 2600, "target_ml": 2500, "remaining_ml": 0,
                "percentage": 104, "status": "target_reached",
            ]
        }.data
        let reached = try #require(try day(full, language: .englishUnitedStates).rows.last)
        #expect(reached.title == "Water · 2,600 ml of 2,500 ml")
        #expect(reached.progress == 1)
        #expect(reached.isDone)
    }

    @Test("rows without data are left out: no meals, no workouts, a skipped meal")
    func rowsWithoutDataAreOmitted() throws {
        let snapshot = try BodyFlowTestFixtures.decodeToday { data in
            data["meals"] = [[String: Any]]()
            data["workouts"] = [[String: Any]]()
            var pending = try #require(data["pending_actions"] as? [String: Any])
            pending["meal_gaps"] = [
                "expected": ["cafe"], "registered": [String](), "skipped": ["cafe"],
                "open": [String](), "reliable": true, "source": "personalized_pattern", "active_days": 10,
            ]
            data["pending_actions"] = pending
        }.data
        #expect(try day(snapshot, language: .portugueseBrazil).rows.map(\.id) == ["water"])
    }

    @Test("a meal without energy shows only its time")
    func mealWithoutEnergy() throws {
        let snapshot = try BodyFlowTestFixtures.decodeToday(mealsJSON: """
            [{"id": "m1", "meal_type": "lanche", "food_name": "Fruta", "quantity_g": null, "kcal": null,
              "protein_g": null, "carbs_g": null, "fat_g": null,
              "consumed_at": "2026-07-20T16:05:00.000Z", "nutrition_source": null}]
            """).data
        let rows = try day(snapshot, language: .portugueseBrazil).rows
        let snack = try #require(rows.first { $0.id == "meal.lanche" })
        #expect(snack.detail == "16:05")
    }

    private func day(_ snapshot: TodaySnapshot, language: SupportedAppLanguage) throws -> FlowHomeDayDescriptor {
        FlowHomeDayDescriptor(
            presentation: TodayPresentation(snapshot: snapshot, language: language),
            language: language,
            timeZone: try #require(TimeZone(identifier: "UTC"))
        )
    }
}
