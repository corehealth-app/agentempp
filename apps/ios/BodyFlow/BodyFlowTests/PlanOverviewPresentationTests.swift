import Foundation
import Testing

@testable import BodyFlow

@Suite("Plan overview (design of 22/12)")
struct PlanOverviewPresentationTests {
    private let generated = APITimestamp(value: Date(timeIntervalSince1970: 1_784_589_300)) // 20/07/2026
    private let validUntil = APITimestamp(value: Date(timeIntervalSince1970: 1_787_151_600)) // 19/08/2026

    @Test("the hero reads the plan's own frequency, type, equipment and dates in plain words")
    func heroWords() throws {
        let overview = PlanOverviewPresentation(snapshot: snapshot(), now: generated.value)
        let training = try #require(overview.training)

        #expect(training.daysPerWeekText == "4")
        #expect(training.daysPerWeekUnit == "treinos por semana")
        #expect(training.frequencyText == "4 treinos por semana")
        #expect(training.typeLabel == "Treino de força")
        #expect(training.typeExplanation == "Exercícios com carga para ganhar força e massa muscular.")
        #expect(training.equipment == "Halteres e banco")
        #expect(training.notes == "Progressão semanal")
        #expect(training.validity.shortRange == "Vale de 20/07 a 19/08")
        #expect(training.validity.shortUpdated == "Atualizado em 20/07")
        #expect(training.validity.headline == "Seu plano vale até 19 de agosto")
        #expect(training.validity.startText == "20 de julho")
        #expect(training.validity.endText == "19 de agosto")
        #expect(training.validity.longUpdated == "Atualizado em 20 de julho de 2026")
    }

    @Test("one session a week is written in the singular")
    func singular() throws {
        let overview = PlanOverviewPresentation(snapshot: snapshot(daysPerWeek: 1))
        #expect(try #require(overview.training).frequencyText == "1 treino por semana")
        let english = PlanOverviewPresentation(snapshot: snapshot(daysPerWeek: 1), language: .englishUnitedStates)
        #expect(try #require(english.training).frequencyText == "1 workout per week")
    }

    @Test("English dates and words")
    func english() throws {
        let overview = PlanOverviewPresentation(
            snapshot: snapshot(), language: .englishUnitedStates, now: generated.value
        )
        let training = try #require(overview.training)
        #expect(training.typeLabel == "Strength training")
        #expect(training.validity.shortRange == "Valid 07/20 to 08/19")
        #expect(training.validity.headline == "Your plan is valid until August 19")
        #expect(training.validity.longUpdated == "Updated on July 20, 2026")
        #expect(overview.nutrition.first?.typeLabel == "Macro targets")
    }

    @Test("sessions keep the server's order and labels; nothing is inferred about weekdays")
    func sessions() throws {
        let overview = PlanOverviewPresentation(snapshot: snapshot(schedule: [
            TrainingDaySnapshot(day: "Treino A", focus: "Peito e tríceps", durationMin: 45, exercises: [
                TrainingExerciseSnapshot(name: "Supino reto", sets: 4, repsRange: "8-10", restSeconds: 90),
                TrainingExerciseSnapshot(name: "Flexão", sets: nil, repsRange: nil, restSeconds: nil),
                TrainingExerciseSnapshot(name: "  ", sets: 3, repsRange: "12", restSeconds: 60),
            ]),
            TrainingDaySnapshot(day: nil, focus: "Pernas", durationMin: nil, exercises: []),
            TrainingDaySnapshot(day: nil, focus: nil, durationMin: nil, exercises: []),
            TrainingDaySnapshot(day: "Sexta", focus: nil, durationMin: 30, exercises: [
                TrainingExerciseSnapshot(name: "Prancha", sets: 3, repsRange: nil, restSeconds: 45),
            ]),
        ]))
        let sessions = try #require(overview.training).sessions

        #expect(sessions.map(\.positionText) == ["1", "2", "3"])
        #expect(sessions.map(\.dayLabel) == ["Treino A", "Treino 2", "Sexta"])
        #expect(sessions.map(\.title) == ["Treino A · Peito e tríceps", "Treino 2 · Pernas", "Sexta"])
        #expect(sessions.map(\.summary) == ["45 min · 2 exercícios", nil, "30 min · 1 exercício"])

        let first = sessions[0].exercises
        #expect(first.map(\.name) == ["Supino reto", "Flexão"])
        #expect(first.map(\.volume) == ["4 × 8-10", nil])
        #expect(first.map(\.rest) == ["descanso 90 s", nil])
        #expect(first[0].accessibilityLabel == "1, Supino reto, 4 × 8-10, descanso 90 s")
        #expect(sessions[2].exercises.first?.volume == "3")
    }

    @Test("a plan without a schedule has no sessions")
    func noSchedule() throws {
        #expect(try #require(PlanOverviewPresentation(snapshot: snapshot()).training).sessions.isEmpty)
    }

    @Test("nutrition shows the translated type, a short line and its validity; the payload never shows")
    func nutrition() throws {
        let overview = PlanOverviewPresentation(snapshot: snapshot())
        let nutrition = try #require(overview.nutrition.first)

        #expect(nutrition.typeLabel == "Metas de macros")
        #expect(nutrition.tabSubtitle == "Proteína, carboidrato e gordura por dia · vale até 19/08")
        #expect(nutrition.typeExplanation?.hasPrefix("Cada dia tem uma meta") == true)
        #expect(nutrition.notes == "Prescrição revisada")
        #expect(nutrition.validity.longUntil == "Vale até 19 de agosto")

        let words = [nutrition.typeLabel, nutrition.tabSubtitle, nutrition.typeExplanation ?? "", nutrition.notes ?? ""]
        #expect(!words.contains { $0.contains("malicious-value") || $0.contains("macro_targets") })
    }

    @Test("without an end date only the update date is said")
    func noEndDate() throws {
        let plan = PlanSnapshot(
            training: TrainingPlanSnapshot(
                id: "t", planType: "custom", daysPerWeek: 3, equipmentSummary: "  ",
                generatedAt: generated, validUntil: nil, version: 7, notes: ""
            ),
            nutrition: [NutritionPrescriptionSnapshot(
                id: "n", type: "diet", payload: nil, generatedAt: generated,
                validUntil: nil, version: nil, notes: nil
            )]
        )
        let overview = PlanOverviewPresentation(snapshot: plan)
        let training = try #require(overview.training)
        #expect(training.validity.shortRange == nil)
        #expect(training.validity.headline == nil)
        #expect(training.validity.elapsedFraction == nil)
        #expect(training.validity.shortUpdated == "Atualizado em 20/07")
        #expect(training.equipment == nil)
        #expect(training.notes == nil)
        #expect(training.typeLabel == "Personalizado")
        #expect(overview.nutrition.first?.tabSubtitle == "Atualizado em 20/07")
        #expect(overview.nutrition.first?.typeLabel == "Dieta")
    }

    @Test("an unknown code stays as received and has no invented explanation")
    func unknownCode() throws {
        let plan = PlanSnapshot(
            training: TrainingPlanSnapshot(
                id: "t", planType: "mobility", daysPerWeek: 2, equipmentSummary: nil,
                generatedAt: generated, validUntil: nil, version: nil, notes: nil
            ),
            nutrition: []
        )
        let training = try #require(PlanOverviewPresentation(snapshot: plan).training)
        #expect(training.typeLabel == "mobility")
        #expect(training.typeExplanation == nil)
    }

    @Test("the validity bar sits between the plan's two dates, clamped")
    func elapsedFraction() {
        let start = Date(timeIntervalSince1970: 0)
        let end = Date(timeIntervalSince1970: 100)
        #expect(PlanOverviewPresentation.elapsedFraction(start: start, end: end, now: Date(timeIntervalSince1970: 25)) == 0.25)
        #expect(PlanOverviewPresentation.elapsedFraction(start: start, end: end, now: Date(timeIntervalSince1970: -5)) == 0)
        #expect(PlanOverviewPresentation.elapsedFraction(start: start, end: end, now: Date(timeIntervalSince1970: 500)) == 1)
        #expect(PlanOverviewPresentation.elapsedFraction(start: end, end: start, now: start) == nil)
        #expect(PlanOverviewPresentation.elapsedFraction(start: start, end: start, now: start) == nil)
    }

    @Test("the detail's validity card follows training, else the first prescription")
    func mainValidity() {
        #expect(PlanOverviewPresentation(snapshot: snapshot()).mainValidity?.headline == "Seu plano vale até 19 de agosto")
        let nutritionOnly = PlanSnapshot(training: nil, nutrition: snapshot().nutrition)
        let overview = PlanOverviewPresentation(snapshot: nutritionOnly)
        #expect(overview.training == nil)
        #expect(overview.mainValidity?.headline == "Seu plano vale até 19 de agosto")
        #expect(PlanOverviewPresentation(snapshot: PlanSnapshot(training: nil, nutrition: [])).isEmpty)
    }

    private func snapshot(
        daysPerWeek: Int = 4,
        schedule: [TrainingDaySnapshot]? = nil
    ) -> PlanSnapshot {
        PlanSnapshot(
            training: TrainingPlanSnapshot(
                id: "training-1",
                planType: "strength",
                daysPerWeek: daysPerWeek,
                equipmentSummary: "Halteres e banco",
                generatedAt: generated,
                validUntil: validUntil,
                version: 3,
                notes: "Progressão semanal",
                weeklySchedule: schedule
            ),
            nutrition: [NutritionPrescriptionSnapshot(
                id: "nutrition-1",
                type: "macro_targets",
                payload: .object(["projected_weight": .string("malicious-value")]),
                generatedAt: generated,
                validUntil: validUntil,
                version: 2,
                notes: "Prescrição revisada"
            )]
        )
    }
}
