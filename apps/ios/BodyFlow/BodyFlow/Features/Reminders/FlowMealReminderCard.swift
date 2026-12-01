import SwiftUI

@MainActor
struct FlowMealReminderCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let model: FlowMealReminderModel
    let english: Bool
    let canAnswer: Bool
    let reply: @MainActor () -> Void
    let dismiss: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
            HStack(alignment: .top) {
                Text(verbatim: message)
                    .font(BodyFlowTypography.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .frame(width: BodyFlowSpacing.minimumTapTarget,
                               height: BodyFlowSpacing.minimumTapTarget)
                }
                .accessibilityLabel(english ? "Close reminder" : "Fechar lembrete")
            }
            if model.hasFailure || model.reminder?.state == .processing {
                BodyFlowActionGroup {
                    Button {
                        Task { await model.refresh() }
                    } label: {
                        Label(english ? "Check again" : "Consultar de novo", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(BodyFlowButtonStyle(role: .secondary))
                    .disabled(model.isWorking)
                }
            } else if model.reminder?.state == .pending && !model.isAnswering {
                BodyFlowActionGroup {
                    Button(action: reply) {
                        Label(replyTitle, systemImage: "bubble.left")
                    }
                    .buttonStyle(BodyFlowButtonStyle(role: .primary))
                    .disabled(model.isWorking || !canAnswer)

                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(spacing: BodyFlowSpacing.sm) { secondaryActions }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: BodyFlowSpacing.sm) { secondaryActions }
                            VStack(spacing: BodyFlowSpacing.sm) { secondaryActions }
                        }
                    }
                }
                .accessibilityIdentifier("conversation.reminder.actions")
            }
        }
        .padding(BodyFlowSpacing.md)
        .background(BodyFlowColor.color(.surfaceElevated), in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conversation.meal-reminder")
    }

    private var replyTitle: String {
        if english { return "Tell Flow" }
        return model.reminder?.isActivity == true ? "Contar minha atividade" : "Contar o que comi"
    }

    @ViewBuilder
    private var secondaryActions: some View {
        Button {
            Task { await model.refresh(alreadyLogged: true) }
        } label: {
            Label(english ? "Already logged" : "Já registrei", systemImage: "checkmark.circle")
        }
        .buttonStyle(BodyFlowButtonStyle(role: .secondary))
        .disabled(model.isWorking)

        Button {
            Task { await model.refresh(skip: true) }
        } label: {
            Label(
                model.reminder?.isActivity == true
                    ? (english ? "Not today" : "Hoje não")
                    : (english ? "I skipped it" : "Pulei"),
                systemImage: "minus.circle"
            )
        }
        .buttonStyle(BodyFlowButtonStyle(role: .secondary))
        .disabled(model.isWorking)
    }

    private var message: String {
        if model.isWorking {
            return english ? "Checking your diary…" : "Conferindo seu diário…"
        }
        if model.hasFailure {
            return english ? "I couldn’t check this reminder right now." : "Não consegui consultar esse lembrete agora."
        }
        guard let notice = model.reminder else {
            return english ? "Checking your diary…" : "Conferindo seu diário…"
        }
        switch notice.state {
        case .processing:
            return english ? "I’ll wait for your current report to finish." : "Vou aguardar o envio que já está em andamento."
        case .resolved:
            return english ? "This reminder was already resolved." : "Esse lembrete já foi resolvido."
        case .expired:
            return english ? "The day for this reminder has ended." : "O dia desse lembrete já terminou."
        case .pending:
            guard let meal = notice.mealType else {
                if model.isAnswering {
                    return english ? "Tell me which activity you did and for how long."
                        : "Me conte qual atividade você fez e por quanto tempo."
                }
                if model.hasNoMatchingMeal {
                    return english ? "I haven’t found an activity in today’s diary yet."
                        : "Ainda não encontrei uma atividade no diário de hoje."
                }
                return english ? "Have you done any physical activity today?"
                    : "Você já fez atividade física hoje?"
            }
            if model.isAnswering {
                return english ? "Tell me what you ate. You can type or send a photo or voice note."
                    : "Me conte o que você comeu. Pode escrever ou mandar uma foto ou um áudio."
            }
            if model.hasNoMatchingMeal {
                return english ? "I haven’t found \(mealName(meal)) in today’s diary yet."
                    : "Ainda não encontrei \(mealName(meal)) no diário de hoje."
            }
            return english ? "How did \(mealName(meal)) go today?"
                : "Como foi \(mealName(meal)) hoje?"
        }
    }

    private func mealName(_ meal: MealType) -> String {
        switch meal {
        case .breakfast: english ? "breakfast" : "o café da manhã"
        case .lunch: english ? "lunch" : "o almoço"
        case .snack: english ? "your snack" : "o lanche"
        case .dinner: english ? "dinner" : "o jantar"
        case .supper: english ? "your late snack" : "a ceia"
        case .other: english ? "your meal" : "a refeição"
        }
    }
}
