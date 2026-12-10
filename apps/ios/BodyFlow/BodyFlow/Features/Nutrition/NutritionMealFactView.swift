import SwiftUI

/// A confirmed fact row supplied by the owned window, without read/write authority.
struct NutritionMealFactView: View {
  let meal: NutritionWindowMeal
  let english: Bool
  @Environment(\.locale) private var locale
  var body: some View {
    let quantity = NutritionQuantityPresentation.consumed(meal, locale: locale, english: english)
    let language: SupportedAppLanguage = english ? .englishUnitedStates : .portugueseBrazil
    VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
      Text(FoodDisplayLocalization.name(meal.foodName, english: english))
        .font(BodyFlowTypography.body.weight(.semibold))
        .foregroundStyle(BodyFlowColor.primaryText)
        .fixedSize(horizontal: false, vertical: true)
      (Text(verbatim: quantity.text).foregroundStyle(BodyFlowColor.secondaryText)
        + Text(verbatim: " · \(amount(meal.kcal)) kcal").foregroundStyle(BodyFlowDomain.energy.color)
        + Text(
          verbatim:
            " · \(NutritionCopy.string("nutrition.protein", language: language)) \(amount(meal.proteinG)) g"
        ).foregroundStyle(BodyFlowDomain.protein.color))
        .font(BodyFlowTypography.caption.weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
      if let reference = quantity.reference {
        Text(reference).font(.caption2).foregroundStyle(BodyFlowColor.secondaryText)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("nutrition.consumed.\(meal.id.uuidString.lowercased())")
  }
  private func amount(_ value: Decimal?) -> String {
    value.map { $0.formatted(.number.locale(locale).precision(.fractionLength(0...2))) } ?? "—"
  }
}
