import Foundation

// The Plan tab and its detail screen as Thiago drew them (22/12). Everything
// here is read from the plan the server sent: the app only picks words for
// the codes and formats the dates. No number is computed, except where the
// validity bar sits between the two dates the plan carries.

/// One training session of the plan, in the order the server stored it.
/// The schedule holds sessions, not a seven-day calendar (the generator
/// writes "Treino A", "Segunda"... as free labels), so no weekday is
/// inferred and no rest day is invented.
struct PlanSessionPresentation: Equatable, Sendable, Identifiable {
    struct Exercise: Equatable, Sendable, Identifiable {
        let id: String
        let positionText: String
        let name: String
        /// "4 × 8-12", or nil when the plan has neither sets nor repetitions.
        let volume: String?
        /// "descanso 90 s", or nil when the plan has no rest time.
        let rest: String?

        var accessibilityLabel: String {
            [positionText, name, volume, rest].compactMap { $0 }.joined(separator: ", ")
        }
    }

    let id: String
    /// The position in the plan, shown in the chip: 1, 2, 3...
    let positionText: String
    /// The server's own label for the day ("Treino A", "Segunda"); nil when
    /// the plan has none, and the chip then reads "Treino 1".
    let dayLabel: String
    let focus: String?
    /// "Treino A · Peito e tríceps".
    let title: String
    /// "45 min · 4 exercícios": only the parts the plan carries.
    let summary: String?
    let exercises: [Exercise]
}

/// Where the plan stands between its two dates.
struct PlanValidityPresentation: Equatable, Sendable {
    /// "Vale de 20/07 a 19/08"; nil without an end date.
    let shortRange: String?
    /// "Atualizado em 20/07".
    let shortUpdated: String
    /// "Seu plano vale até 19 de agosto"; nil without an end date.
    let headline: String?
    let startText: String
    let endText: String?
    /// "Atualizado em 20 de julho de 2026".
    let longUpdated: String
    /// Share of the period already gone, 0...1; nil without an end date.
    let elapsedFraction: Double?
    /// "Vale até 19/08", for the nutrition line of the tab.
    let shortUntil: String?
    /// "Vale até 19 de agosto", for a prescription in the detail.
    let longUntil: String?
}

struct PlanTrainingOverview: Equatable, Sendable {
    let daysPerWeekText: String
    /// "treinos por semana" or "treino por semana".
    let daysPerWeekUnit: String
    /// "4 treinos por semana".
    let frequencyText: String
    let typeLabel: String
    let typeExplanation: String?
    let equipment: String?
    let notes: String?
    let validity: PlanValidityPresentation
    let sessions: [PlanSessionPresentation]
}

struct PlanNutritionOverview: Equatable, Sendable, Identifiable {
    let id: String
    let typeLabel: String
    let typeExplanation: String?
    /// The line under the title on the tab: a short description, then the
    /// validity ("Proteína, carboidrato e gordura por dia · vale até 19/08").
    let tabSubtitle: String
    let notes: String?
    let validity: PlanValidityPresentation
}

struct PlanOverviewPresentation: Equatable, Sendable {
    let training: PlanTrainingOverview?
    let nutrition: [PlanNutritionOverview]

    /// The validity the detail screen shows on its own card: the training
    /// plan's, else the first prescription's.
    var mainValidity: PlanValidityPresentation? {
        training?.validity ?? nutrition.first?.validity
    }

    var isEmpty: Bool { training == nil && nutrition.isEmpty }

    init(
        snapshot: PlanSnapshot,
        language: SupportedAppLanguage = .portugueseBrazil,
        now: Date = Date()
    ) {
        training = snapshot.training.map { Self.training($0, language: language, now: now) }
        nutrition = snapshot.nutrition.map { Self.nutrition($0, language: language, now: now) }
    }

    // MARK: - Training

    private static func training(
        _ plan: TrainingPlanSnapshot,
        language: SupportedAppLanguage,
        now: Date
    ) -> PlanTrainingOverview {
        let copy = PlanOverviewCopy(language: language)
        let days = number(Decimal(plan.daysPerWeek), language)
        let unit = plan.daysPerWeek == 1 ? copy.sessionsPerWeekSingular : copy.sessionsPerWeekPlural
        return PlanTrainingOverview(
            daysPerWeekText: days,
            daysPerWeekUnit: unit,
            frequencyText: "\(days) \(unit)",
            typeLabel: PlanPresentation.label(forTrainingType: plan.planType, language: language),
            typeExplanation: copy.trainingExplanation(plan.planType),
            equipment: nonEmpty(plan.equipmentSummary),
            notes: nonEmpty(plan.notes),
            validity: validity(
                start: plan.generatedAt, end: plan.validUntil, language: language, now: now
            ),
            sessions: sessions(plan.weeklySchedule ?? [], language: language)
        )
    }

    private static func sessions(
        _ schedule: [TrainingDaySnapshot],
        language: SupportedAppLanguage
    ) -> [PlanSessionPresentation] {
        let copy = PlanOverviewCopy(language: language)
        var result: [PlanSessionPresentation] = []
        for (index, day) in schedule.enumerated() {
            let exercises = day.exercises.enumerated().compactMap { position, exercise in
                exerciseLine(exercise, dayIndex: index, position: position, language: language)
            }
            let label = nonEmpty(day.day)
            let focus = nonEmpty(day.focus)
            guard label != nil || focus != nil || !exercises.isEmpty else { continue }
            let position = number(Decimal(result.count + 1), language)
            let dayLabel = label ?? "\(copy.sessionFallback) \(position)"
            let duration = day.durationMin.map { "\(number($0, language)) \(copy.minutes)" }
            let count = exercises.isEmpty ? nil : copy.exerciseCount(exercises.count, number(Decimal(exercises.count), language))
            let summary = [duration, count].compactMap { $0 }
            result.append(PlanSessionPresentation(
                id: "plan.session.\(index)",
                positionText: position,
                dayLabel: dayLabel,
                focus: focus,
                title: [dayLabel, focus].compactMap { $0 }.joined(separator: " · "),
                summary: summary.isEmpty ? nil : summary.joined(separator: " · "),
                exercises: exercises
            ))
        }
        return result
    }

    private static func exerciseLine(
        _ exercise: TrainingExerciseSnapshot,
        dayIndex: Int,
        position: Int,
        language: SupportedAppLanguage
    ) -> PlanSessionPresentation.Exercise? {
        guard let name = nonEmpty(exercise.name) else { return nil }
        let copy = PlanOverviewCopy(language: language)
        let volume = [exercise.sets.map { number($0, language) }, nonEmpty(exercise.repsRange)]
            .compactMap { $0 }
            .joined(separator: " × ")
        return PlanSessionPresentation.Exercise(
            id: "plan.session.\(dayIndex).exercise.\(position)",
            positionText: number(Decimal(position + 1), language),
            name: name,
            volume: volume.isEmpty ? nil : volume,
            rest: exercise.restSeconds.map { "\(copy.rest) \(number($0, language)) s" }
        )
    }

    // MARK: - Nutrition

    private static func nutrition(
        _ prescription: NutritionPrescriptionSnapshot,
        language: SupportedAppLanguage,
        now: Date
    ) -> PlanNutritionOverview {
        let copy = PlanOverviewCopy(language: language)
        let validity = validity(
            start: prescription.generatedAt, end: prescription.validUntil,
            language: language, now: now
        )
        let dates = validity.shortUntil ?? validity.shortUpdated
        // After a description the dates continue the sentence in lower case.
        let subtitle = copy.nutritionShortDescription(prescription.type)
            .map { "\($0) · \(dates.prefix(1).lowercased() + dates.dropFirst())" } ?? dates
        return PlanNutritionOverview(
            id: prescription.id,
            typeLabel: PlanPresentation.label(forPrescriptionType: prescription.type, language: language),
            typeExplanation: copy.nutritionExplanation(prescription.type),
            tabSubtitle: subtitle,
            notes: nonEmpty(prescription.notes),
            validity: validity
        )
    }

    // MARK: - Dates

    static func validity(
        start: APITimestamp,
        end: APITimestamp?,
        language: SupportedAppLanguage,
        now: Date
    ) -> PlanValidityPresentation {
        let copy = PlanOverviewCopy(language: language)
        let startShort = date(start, template: "ddMM", language: language)
        let endShort = end.map { date($0, template: "ddMM", language: language) }
        let endLong = end.map { date($0, template: "dMMMM", language: language) }
        return PlanValidityPresentation(
            shortRange: endShort.map { copy.validRange(from: startShort, to: $0) },
            shortUpdated: copy.updated(startShort),
            headline: endLong.map(copy.validHeadline),
            startText: date(start, template: "dMMMM", language: language),
            endText: endLong,
            longUpdated: copy.updated(date(start, template: "dMMMMy", language: language)),
            elapsedFraction: end.flatMap {
                elapsedFraction(start: start.value, end: $0.value, now: now)
            },
            shortUntil: endShort.map(copy.validUntil),
            longUntil: endLong.map(copy.validUntil)
        )
    }

    /// Where `now` falls between the plan's two dates, clamped to 0...1.
    /// Nil when the dates do not make a period (end not after start).
    static func elapsedFraction(start: Date, end: Date, now: Date) -> Double? {
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return nil }
        return min(max(now.timeIntervalSince(start) / total, 0), 1)
    }

    /// Plan dates are calendar days stored at midnight UTC: read them in UTC
    /// so no time zone moves them to the day before (as the old rows did).
    private static func date(
        _ timestamp: APITimestamp,
        template: String,
        language: SupportedAppLanguage
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.formattingLocale
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: timestamp.value)
    }

    private static func number(_ value: Decimal, _ language: SupportedAppLanguage) -> String {
        MealProposalNumberParser.format(value, language: language)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
        else { return nil }
        return trimmed
    }
}

// MARK: - Words

/// The words of the Plan tab and its detail. Codes the server sends are
/// translated here (design decision 5: "strength" → "Treino de força").
struct PlanOverviewCopy: Sendable {
    let language: SupportedAppLanguage

    private var english: Bool { language == .englishUnitedStates }
    private func pick(_ portuguese: String, _ englishText: String) -> String {
        english ? englishText : portuguese
    }

    // Tab
    var heroKicker: String { pick("Seu plano de treino", "Your training plan") }
    var sessionsPerWeekPlural: String { pick("treinos por semana", "workouts per week") }
    var sessionsPerWeekSingular: String { pick("treino por semana", "workout per week") }
    var weekTitle: String { pick("Sua semana", "Your week") }
    var askFlowTitle: String { pick("Tirar uma dúvida com o Flow", "Ask Flow a question") }
    var askFlowDetail: String { pick("Sobre o seu treino ou a sua alimentação", "About your training or your eating") }
    var weekHint: String { pick("toque num treino", "tap a workout") }
    var sessionFallback: String { pick("Treino", "Workout") }
    var minutes: String { pick("min", "min") }
    var rest: String { pick("descanso", "rest") }
    var noteTitle: String { pick("Recado do seu plano", "Note from your plan") }
    var detailLinkTitle: String { pick("Ver detalhes do plano", "View plan details") }
    var detailLinkDetail: String {
        pick("Tudo sobre o seu treino e a sua alimentação", "All about your training and your nutrition")
    }

    func exerciseCount(_ count: Int, _ text: String) -> String {
        count == 1 ? pick("\(text) exercício", "\(text) exercise") : pick("\(text) exercícios", "\(text) exercises")
    }

    func sessionChipAccessibility(position: String, title: String) -> String {
        pick("Treino \(position): \(title)", "Workout \(position): \(title)")
    }

    // Detail
    var trainingSection: String { pick("Seu treino", "Your training") }
    var nutritionSection: String { pick("Sua alimentação", "Your nutrition") }
    var typeLabel: String { pick("Tipo", "Type") }
    var frequencyLabel: String { pick("Frequência", "Frequency") }
    var equipmentLabel: String { pick("Equipamentos", "Equipment") }
    var validitySection: String { pick("Validade", "Valid through") }

    func validRange(from start: String, to end: String) -> String {
        pick("Vale de \(start) a \(end)", "Valid \(start) to \(end)")
    }

    func validUntil(_ end: String) -> String { pick("Vale até \(end)", "Valid until \(end)") }
    func validHeadline(_ end: String) -> String { pick("Seu plano vale até \(end)", "Your plan is valid until \(end)") }
    func updated(_ date: String) -> String { pick("Atualizado em \(date)", "Updated on \(date)") }

    /// One plain sentence per known training type; nil for any other code.
    func trainingExplanation(_ code: String) -> String? {
        switch code {
        case "strength":
            pick("Exercícios com carga para ganhar força e massa muscular.",
                 "Exercises with load to build strength and muscle.")
        case "full_body":
            pick("Cada treino trabalha o corpo inteiro.", "Each workout trains the whole body.")
        case "split":
            pick("Cada treino trabalha um grupo de músculos.", "Each workout trains one group of muscles.")
        case "custom":
            pick("Montado para a sua rotina.", "Built around your routine.")
        default: nil
        }
    }

    /// One plain sentence per known prescription type; nil for any other.
    func nutritionExplanation(_ code: String) -> String? {
        switch code {
        case "macro_targets":
            pick("Cada dia tem uma meta de proteína, carboidrato e gordura. O Flow soma o que você registra e mostra quanto falta.",
                 "Each day has a protein, carbohydrate and fat target. Flow adds up what you log and shows what is left.")
        case "diet":
            pick("As refeições do dia, com o que comer em cada uma.", "The day's meals, with what to eat at each one.")
        case "shopping_list":
            pick("A lista do que comprar para seguir o plano.", "The list of what to buy to follow the plan.")
        case "combined":
            pick("As refeições do dia e a lista do que comprar.", "The day's meals and the list of what to buy.")
        default: nil
        }
    }

    func nutritionShortDescription(_ code: String) -> String? {
        code == "macro_targets"
            ? pick("Proteína, carboidrato e gordura por dia", "Protein, carbohydrate and fat per day")
            : nil
    }

    /// Codes outside the database enums that the server already sends (the
    /// demonstration and older plans). Anything else stays as received.
    static func extraTypeLabel(_ code: String, language: SupportedAppLanguage) -> String? {
        let english = language == .englishUnitedStates
        switch code {
        case "strength": return english ? "Strength training" : "Treino de força"
        case "macro_targets": return english ? "Macro targets" : "Metas de macros"
        default: return nil
        }
    }
}
