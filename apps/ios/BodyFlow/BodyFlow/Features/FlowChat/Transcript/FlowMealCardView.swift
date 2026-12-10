import SwiftUI

/// The registered meal as a card (Entrega 3), built from the structured data
/// that already arrives — never from parsing the text by its prefixes:
///
/// - the record of the C1 feedback (`record: .meal(meal_kind, item_count)`)
///   gives the header;
/// - the current meal (`ConversationMealGroupSnapshot`, when the app already
///   has it) gives one line per item with its kcal and macros, as the server
///   stored them;
/// - without the current meal, the card shows the server's own text of the
///   record bubble, verbatim.
///
/// Nothing is added up here: there is no total the server did not send.
struct FlowMealCard: Equatable, Sendable {
  struct Item: Equatable, Sendable, Identifiable {
    let id: UUID
    let name: String
    let quantity: String?
    let kcal: Double?
    let proteinG: Double?
    let carbsG: Double?
    let fatG: Double?
  }
  let mealKind: String
  let itemCount: Int
  let items: [Item]
  let recordText: String?
  let hidesCalories: Bool
  let hidesProtein: Bool

  init?(
    feedback: ConversationFeedbackPresentationSnapshot.Bound?,
    group: ConversationMealGroupSnapshot? = nil, english: Bool
  ) {
    guard let presentation = feedback?.presentation,
      case .bubbles(.meal(let kind, let count), let bubbles) = presentation.content
    else { return nil }
    mealKind = kind
    itemCount = count
    recordText = bubbles.first { $0.key == .record }?.text
    hidesCalories = presentation.currentPolicy.hide.calories
    hidesProtein = presentation.currentPolicy.hide.protein
    let language: SupportedAppLanguage = english ? .englishUnitedStates : .portugueseBrazil
    items = (group?.current?.items ?? []).map { item in
      .init(
        id: item.id, name: FoodDisplayLocalization.name(item.foodName, english: english),
        quantity: MealQuantityValue(
          grams: item.quantityG.flatMap {
            Decimal(string: String($0), locale: Locale(identifier: "en_US_POSIX"))
          }, metadata: item.quantityDisplay, name: item.foodName
        ).label(language: language),
        kcal: item.kcal, proteinG: item.proteinG, carbsG: item.carbsG, fatG: item.fatG)
    }
  }

  static func number(_ value: Double, english: Bool) -> String {
    value.formatted(
      .number.precision(.fractionLength(0...1)).locale(Locale(identifier: english ? "en_US" : "pt_BR")))
  }
}

struct FlowMealCardView: View {
  let card: FlowMealCard
  let english: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      HStack(spacing: BodyFlowSpacing.sm) {
        BodyFlowDomainGlyph(domain: .energy, diameter: 28)
        Text(verbatim: BodyFlowDisplayFormat.meal(card.mealKind, english: english))
          .font(BodyFlowTypography.headline)
        Spacer(minLength: BodyFlowSpacing.xs)
        Text(verbatim: "\(card.itemCount) "
          + (card.itemCount == 1 ? FlowCopy.cardOneItem : FlowCopy.cardItems).text(english: english))
          .font(BodyFlowTypography.caption)
          .foregroundStyle(BodyFlowColor.secondaryText)
      }
      if card.items.isEmpty {
        if let text = card.recordText {
          Text(verbatim: FoodDisplayLocalization.message(text, english: english))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("conversation.feedback.bubble.record")
        }
      } else {
        ForEach(card.items) { item in
          if item.id != card.items.first?.id { Divider() }
          itemRow(item)
        }
      }
    }
    .padding(BodyFlowSpacing.md)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      BodyFlowColor.color(.backgroundSecondary),
      in: RoundedRectangle(cornerRadius: BodyFlowRadius.card, style: .continuous))
    .overlay(alignment: .leading) {
      UnevenRoundedRectangle(
        topLeadingRadius: BodyFlowRadius.card, bottomLeadingRadius: BodyFlowRadius.card,
        style: .continuous
      )
      .fill(BodyFlowDomain.energy.color)
      .frame(width: 4)
      .accessibilityHidden(true)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("conversation.meal-card")
  }

  private func itemRow(_ item: FlowMealCard.Item) -> some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
      HStack(alignment: .firstTextBaseline) {
        Text(verbatim: item.name).font(BodyFlowTypography.body)
        Spacer(minLength: BodyFlowSpacing.xs)
        if let quantity = item.quantity {
          Text(verbatim: quantity)
            .font(BodyFlowTypography.caption)
            .foregroundStyle(BodyFlowColor.secondaryText)
        }
      }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: BodyFlowSpacing.xs) { chips(item) }
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) { chips(item) }
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("conversation.meal-card.item.\(item.id.uuidString.lowercased())")
  }

  @ViewBuilder private func chips(_ item: FlowMealCard.Item) -> some View {
    if !card.hidesCalories, let kcal = item.kcal {
      chip(.energy, "\(FlowMealCard.number(kcal, english: english)) kcal", label: nil)
    }
    if !card.hidesProtein, let protein = item.proteinG {
      chip(.protein, "\(FlowMealCard.number(protein, english: english)) g", label: .macroProtein)
    }
    if let carbs = item.carbsG {
      chip(.carbs, "\(FlowMealCard.number(carbs, english: english)) g", label: .macroCarbs)
    }
    if let fat = item.fatG {
      chip(.fat, "\(FlowMealCard.number(fat, english: english)) g", label: .macroFat)
    }
  }

  private func chip(_ domain: BodyFlowDomain, _ value: String, label: FlowCopy?) -> some View {
    HStack(spacing: BodyFlowSpacing.xxs) {
      Circle().fill(domain.color).frame(width: 6, height: 6).accessibilityHidden(true)
      if let label {
        Text(verbatim: "\(label.text(english: english)) \(value)")
      } else {
        Text(verbatim: value)
      }
    }
    .font(BodyFlowTypography.caption)
    .monospacedDigit()
    .foregroundStyle(BodyFlowColor.color(.textPrimary))
    .padding(.horizontal, BodyFlowSpacing.xs)
    .padding(.vertical, BodyFlowSpacing.xxs)
    .background(domain.color.opacity(0.14), in: Capsule())
  }
}
