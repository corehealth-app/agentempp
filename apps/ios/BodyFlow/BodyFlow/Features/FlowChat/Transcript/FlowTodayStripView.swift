import SwiftUI

/// What the "Hoje" strip at the top of the conversation shows. Pure, and
/// only copies what the server already decided in `/today`:
///
/// - calories: `remaining_food_kcal` ("Restam para comida"), which by
///   docs/CALCULO-MPP.md is consumed − target WITHOUT exercise. When the day
///   is over the target, `food_excess_kcal` instead. Never recomputed here,
///   so a workout never makes the strip say there is more to eat.
/// - protein: `protein_status.remaining_g`, or "meta batida" when the
///   server says `target_reached`.
///
/// The rings only draw consumed/target; their fraction is a drawing, not a
/// number shown to the person. A value the clinical policy hides is not shown.
struct FlowTodayStripValues: Equatable, Sendable {
  enum Calories: Equatable, Sendable {
    case left(Int)
    case over(Int)
  }
  enum Protein: Equatable, Sendable {
    case left(Decimal)
    case reached
  }
  let localDate: String
  let calories: Calories?
  let caloriesFraction: Double?
  let protein: Protein?
  let proteinFraction: Double?

  /// The server's own status for the protein achievement (C-conquista).
  let proteinTargetReached: Bool

  init?(_ snapshot: TodaySnapshot?) {
    guard let snapshot else { return nil }
    localDate = snapshot.localDate
    let hide = snapshot.clinicalPolicy?.hide
    if hide?.calories == true {
      calories = nil
      caloriesFraction = nil
    } else {
      if let excess = snapshot.foodExcessKcal, excess > 0 {
        calories = .over(excess)
      } else {
        calories = snapshot.remainingFoodKcal.map(Calories.left)
      }
      caloriesFraction = BodyFlowRing.clampedFraction(
        consumed: snapshot.consumed.caloriesKcal, target: snapshot.targets.caloriesKcal)
    }
    let status = snapshot.proteinStatus
    proteinTargetReached = hide?.protein != true && status.status == "target_reached"
    if hide?.protein == true {
      protein = nil
      proteinFraction = nil
    } else {
      protein = status.status == "target_reached" ? .reached : status.remainingG.map(Protein.left)
      proteinFraction = BodyFlowMeter.clampedFraction(
        consumed: status.consumedG, target: status.targetG)
    }
  }

  var isEmpty: Bool { calories == nil && protein == nil }

  static func state(_ state: FeatureReadState<TodaySnapshot>?) -> TodaySnapshot? {
    switch state {
    case .loaded(let value): value
    case .offline(let previous), .failed(let previous, _): previous
    default: nil
    }
  }
}

/// The "Hoje" strip fixed at the top of the conversation: two small rings,
/// calories left for food and protein to go. Tapping opens the day summary.
struct FlowTodayStripView: View {
  let values: FlowTodayStripValues
  let english: Bool
  @Environment(\.dynamicTypeSize) private var dynamicType

  var body: some View {
    NavigationLink(value: AppRoute.legacyRoot(.today)) {
      let layout = dynamicType.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: BodyFlowSpacing.xs))
        : AnyLayout(HStackLayout(spacing: BodyFlowSpacing.md))
      layout {
        // At accessibility sizes the strip stacks; the title is dropped there
        // so the fixed strip does not take half the screen away from the
        // conversation. The figures say what they are on their own.
        if !dynamicType.isAccessibilitySize {
          Text(FlowCopy.todayTitle.text(english: english))
            .font(BodyFlowTypography.headline)
            .foregroundStyle(BodyFlowColor.color(.textPrimary))
        }
        if let calories = values.calories {
          figure(
            ring: BodyFlowRing(
              fraction: values.caloriesFraction, exceeded: { if case .over = calories { true } else { false } }(),
              diameter: 26, lineWidth: 4, role: .energy),
            value: caloriesText(calories), caption: caloriesCaption(calories),
            identifier: "conversation.today.calories")
        }
        if let protein = values.protein {
          figure(
            ring: BodyFlowRing(
              fraction: protein == .reached ? 1 : values.proteinFraction, exceeded: false,
              diameter: 26, lineWidth: 4, role: .protein),
            value: proteinText(protein), caption: proteinCaption(protein),
            identifier: "conversation.today.protein")
        }
        if !dynamicType.isAccessibilitySize { Spacer(minLength: 0) }
        Image(systemName: "chevron.right")
          .font(BodyFlowTypography.caption)
          .foregroundStyle(BodyFlowColor.secondaryText)
          .accessibilityHidden(true)
      }
      .padding(.horizontal, BodyFlowSpacing.md)
      .padding(.vertical, BodyFlowSpacing.sm)
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    // Fixed chrome above the conversation: like the tab bar, its text stops
    // growing at the first accessibility size. The day summary it opens keeps
    // the full size.
    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    .background(BodyFlowColor.color(.backgroundSecondary))
    .accessibilityElement(children: .combine)
    .accessibilityHint(FlowCopy.todayOpenSummary.text(english: english))
    .accessibilityIdentifier("conversation.today-strip")
  }

  private func figure(ring: BodyFlowRing, value: String, caption: String, identifier: String)
    -> some View
  {
    HStack(spacing: BodyFlowSpacing.xs) {
      ring.accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: value)
          .font(BodyFlowTypography.headline)
          .monospacedDigit()
          .foregroundStyle(BodyFlowColor.color(.textPrimary))
        Text(verbatim: caption)
          .font(BodyFlowTypography.caption)
          .foregroundStyle(BodyFlowColor.secondaryText)
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier(identifier)
  }

  private func caloriesText(_ calories: FlowTodayStripValues.Calories) -> String {
    switch calories {
    case .left(let kcal), .over(let kcal): "\(Self.integer(kcal, english: english)) kcal"
    }
  }
  private func caloriesCaption(_ calories: FlowTodayStripValues.Calories) -> String {
    switch calories {
    case .left: FlowCopy.todayFoodLeft.text(english: english)
    case .over: FlowCopy.todayFoodOver.text(english: english)
    }
  }
  private func proteinText(_ protein: FlowTodayStripValues.Protein) -> String {
    switch protein {
    case .left(let grams): "\(Self.grams(grams, english: english)) g"
    case .reached: "✓"
    }
  }
  private func proteinCaption(_ protein: FlowTodayStripValues.Protein) -> String {
    switch protein {
    case .left: FlowCopy.todayProteinLeft.text(english: english)
    case .reached: FlowCopy.todayProteinDone.text(english: english)
    }
  }

  static func integer(_ value: Int, english: Bool) -> String {
    value.formatted(.number.locale(Locale(identifier: english ? "en_US" : "pt_BR")))
  }
  /// The server's grams as they came, at most one decimal place.
  static func grams(_ value: Decimal, english: Bool) -> String {
    value.formatted(
      .number.precision(.fractionLength(0...1)).locale(Locale(identifier: english ? "en_US" : "pt_BR")))
  }
}
