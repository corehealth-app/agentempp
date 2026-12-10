import SwiftUI

/// The quick answers to the Flow's question, above the composer, so the
/// person answers without leaving the conversation (Entrega 3). Pure: it
/// only lists what may be tapped. A tap fills the same answer form and
/// sends it through the same `submit` — one tap, one answer, never a
/// re-send on its own.
enum FlowQuickReplyOptions {
  enum Option: Equatable, Hashable, Sendable {
    case meal(ConversationMealCommand.MealType)
    case amount(Decimal, unit: String)
  }

  /// The meals for "Qual refeição?", and a few common amounts for
  /// "Quanto?" in the unit already chosen (only a unit the question allows).
  static func options(kind: String, unit: String, allowedUnits: [String]) -> [Option] {
    switch kind {
    case "meal_type":
      return ConversationMealCommand.MealType.allCases.map(Option.meal)
    case "quantity":
      guard allowedUnits.contains(unit) else { return [] }
      let amounts: [Decimal] = switch unit {
      case "g": [50, 100, 150, 200]
      case "mL": [100, 200, 300]
      case "kg", "L": []
      default: [1, 2, 3]
      }
      return amounts.map { .amount($0, unit: unit) }
    default:
      return []
    }
  }
}

@MainActor
struct FlowQuickReplyBar: View {
  let model: FlowConversationMealReplyModel
  let question: ConversationThreadPageSnapshot.Question
  let language: SupportedAppLanguage
  /// Opens the full answer form (other amounts, units or a written answer).
  let moreOptions: () -> Void
  private var english: Bool { language == .englishUnitedStates }

  var body: some View {
    let options = FlowQuickReplyOptions.options(
      kind: question.kind, unit: model.quantityUnit, allowedUnits: question.allowedUnits)
    VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
      Text(
        (question.kind == "meal_type" ? FlowCopy.quickWhichMeal : FlowCopy.quickHowMuch)
          .text(english: english)
      )
      .font(BodyFlowTypography.caption)
      .foregroundStyle(BodyFlowColor.secondaryText)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: BodyFlowSpacing.xs) {
          ForEach(options, id: \.self) { option in
            Button(label(option)) { choose(option) }
              .buttonStyle(BodyFlowButtonStyle(role: .secondary, isCompact: true))
              .disabled(model.isLocked || model.isWorking)
              .accessibilityIdentifier("conversation.quick-reply.\(identifier(option))")
          }
          Button(FlowCopy.quickMoreOptions.text(english: english), action: moreOptions)
            .buttonStyle(BodyFlowButtonStyle(role: .secondary, isCompact: true))
            .accessibilityIdentifier("conversation.quick-reply.more")
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("conversation.quick-reply")
  }

  private func choose(_ option: FlowQuickReplyOptions.Option) {
    guard !model.isLocked, !model.isWorking else { return }
    switch option {
    case .meal(let meal):
      model.mealType = meal
    case .amount(let amount, let unit):
      model.quantityUnit = unit
      model.amountText = MealProposalNumberParser.format(amount, language: language)
    }
    guard model.canSubmit else {
      moreOptions()
      return
    }
    Task { await model.submit(language: language) }
  }

  private func label(_ option: FlowQuickReplyOptions.Option) -> String {
    switch option {
    case .meal(let meal): BodyFlowDisplayFormat.meal(meal.rawValue, english: english)
    case .amount(let amount, let unit):
      "\(MealProposalNumberParser.format(amount, language: language)) \(unit)"
    }
  }

  private func identifier(_ option: FlowQuickReplyOptions.Option) -> String {
    switch option {
    case .meal(let meal): meal.rawValue
    case .amount(let amount, let unit): "\(amount)-\(unit)"
    }
  }
}
