import Foundation

/// Saudação do cartão principal, pela hora do aparelho.
enum FlowHomeGreeting: Equatable, Sendable {
    case morning, afternoon, evening

    static func forHour(_ hour: Int) -> Self {
        switch hour {
        case 5..<12: .morning
        case 12..<18: .afternoon
        default: .evening
        }
    }

    static func current(now: Date = Date(), calendar: Calendar = .current) -> Self {
        forHour(calendar.component(.hour, from: now))
    }

    func text(english: Bool) -> String {
        switch self {
        case .morning: english ? "Good morning!" : "Bom dia!"
        case .afternoon: english ? "Good afternoon!" : "Boa tarde!"
        case .evening: english ? "Good evening!" : "Boa noite!"
        }
    }
}

/// As linhas de "Seu dia" na home do Flow. Tudo vem do Hoje que o app já
/// carrega (`GET /today`): as refeições por tipo como o Hoje as agrupa, os
/// treinos registrados e a água. Nada é calculado aqui além de juntar o que
/// o servidor mandou; uma linha sem dado não existe.
struct FlowHomeDayDescriptor: Equatable, Sendable {
    struct Row: Equatable, Sendable, Identifiable {
        enum Kind: Equatable, Sendable {
            case meal(type: String)
            case workout(id: String)
            case water
        }

        let kind: Kind
        let title: String
        /// Segunda linha; nil na água (que mostra a barra).
        let detail: String?
        /// Já feito no dia (marca de concluído).
        let isDone: Bool
        /// Ação do botão da linha; nil quando a linha não oferece botão.
        let action: FlowHomeAction?
        /// Rótulo do botão da linha.
        let actionTitle: String?
        /// Fração da barra de água, da porcentagem do servidor (0...1); nil
        /// sem meta.
        let progress: Double?

        var id: String {
            switch kind {
            case let .meal(type): "meal.\(type)"
            case let .workout(id): "workout.\(id)"
            case .water: "water"
            }
        }
    }

    let rows: [Row]

    init(rows: [Row]) { self.rows = rows }

    init(
        presentation: TodayPresentation,
        language: SupportedAppLanguage,
        timeZone: TimeZone = .current
    ) {
        let english = language == .englishUnitedStates
        var rows: [Row] = []

        for slot in presentation.mealSlots.slots {
            let title = RegistrationCopy.mealTypeTitle(code: slot.type, language: language)
            switch slot.state {
            case .registered:
                let firstTime = slot.meals.map(\.consumedAt.value).min()
                let parts = [
                    firstTime.map { Self.time($0, language: language, timeZone: timeZone) },
                    slot.totalKcal.map { TodayValueFormatter.mealKcal($0, language: language) },
                ].compactMap { $0 }
                rows.append(Row(kind: .meal(type: slot.type), title: title,
                                detail: parts.isEmpty ? nil : parts.joined(separator: " · "),
                                isDone: true, action: nil, actionTitle: nil, progress: nil))
            case .open:
                rows.append(Row(kind: .meal(type: slot.type), title: title,
                                detail: english ? "Not logged yet" : "Ainda não registrada",
                                isDone: false, action: .photo,
                                actionTitle: english ? "Log" : "Registrar", progress: nil))
            case .skipped:
                continue
            }
        }

        for workout in presentation.workouts {
            let title = workout.typeTitle(language: language)
                ?? (english ? "Workout" : "Treino")
            let parts = [
                english ? "Done" : "Feito",
                workout.durationMin.map { "\(TodayValueFormatter.integer($0, language: language)) min" },
            ].compactMap { $0 }
            rows.append(Row(kind: .workout(id: workout.id), title: title,
                            detail: parts.joined(separator: " · "),
                            isDone: true, action: nil, actionTitle: nil, progress: nil))
        }

        let hydration = presentation.hydration
        let consumed = TodayValueFormatter.milliliters(hydration.consumedML, language: language)
        let water = english ? "Water" : "Água"
        if let target = hydration.targetML {
            let targetText = TodayValueFormatter.milliliters(target, language: language)
            let reached = hydration.percentage.map { $0 >= 100 } ?? false
            rows.append(Row(
                kind: .water,
                title: english ? "\(water) · \(consumed) of \(targetText)" : "\(water) · \(consumed) de \(targetText)",
                detail: nil, isDone: reached, action: .water, actionTitle: "+250 ml",
                progress: hydration.percentage.map { min(max(Double($0) / 100, 0), 1) }
            ))
        } else {
            rows.append(Row(kind: .water, title: "\(water) · \(consumed)", detail: nil,
                            isDone: false, action: .water, actionTitle: "+250 ml", progress: nil))
        }
        self.rows = rows
    }

    private static func time(_ date: Date, language: SupportedAppLanguage, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.formattingLocale
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
