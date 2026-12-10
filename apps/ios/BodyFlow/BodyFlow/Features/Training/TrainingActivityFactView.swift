import SwiftUI

/// Current recorded facts. No editable calories, completion command or reward.
/// Design system (Entrega 4): the exercise glyph, the activity's name, its
/// clock in the record's own zone (the zone itself is never shown), and the
/// duration and the estimated expenditure as two figures.
struct TrainingActivityFactView: View {
  let activity: TrainingWindowActivity
  let timezone: String
  let english: Bool
  @Environment(\.locale) private var locale
  private var language: SupportedAppLanguage { english ? .englishUnitedStates : .portugueseBrazil }
  private func copy(_ key: String.LocalizationValue) -> String {
    NutritionCopy.string(key, language: language)
  }

  var body: some View {
    BodyFlowCard(surface: .elevated) {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
        HStack(spacing: BodyFlowSpacing.sm) {
          BodyFlowDomainGlyph(domain: .exercise, diameter: 36)
          VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: activity.workoutType ?? copy("training.activity.recorded"))
              .font(BodyFlowTypography.cardTitle)
              .foregroundStyle(BodyFlowColor.primaryText)
              .fixedSize(horizontal: false, vertical: true)
            if let clock = clockText {
              Text(verbatim: clock)
                .font(BodyFlowTypography.caption)
                .foregroundStyle(BodyFlowColor.secondaryText)
            }
          }
        }
        HStack(alignment: .top, spacing: BodyFlowSpacing.sm) {
          figure(
            title: copy("training.activity.duration"),
            value: activity.durationMin.map { "\(amount($0)) min" },
            missing: copy("training.activity.duration.missing"), domain: .exercise)
          figure(
            title: copy("training.activity.energy"),
            value: activity.estimatedKcal.map { "\(amount($0)) kcal" },
            missing: copy("training.activity.energy.missing"), domain: .energy)
        }
        if let intensity = activity.intensity {
          Text(verbatim: "\(copy("training.activity.intensity")): \(intensity)")
            .font(BodyFlowTypography.caption)
            .foregroundStyle(BodyFlowColor.secondaryText)
        }
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("training.recorded.\(activity.id.uuidString.lowercased())")
  }

  private func figure(title: String, value: String?, missing: String, domain: BodyFlowDomain)
    -> some View
  {
    VStack(alignment: .leading, spacing: 0) {
      Text(verbatim: title)
        .font(BodyFlowTypography.caption.weight(.semibold))
        .foregroundStyle(domain.color)
      Text(verbatim: value ?? missing)
        .font(value == nil ? BodyFlowTypography.body : BodyFlowTypography.headline.monospacedDigit())
        .foregroundStyle(value == nil ? BodyFlowColor.secondaryText : BodyFlowColor.primaryText)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func amount(_ value: Decimal) -> String {
    value.formatted(.number.locale(locale).precision(.fractionLength(0...2)))
  }

  private var clockText: String? {
    guard let instant = ConversationProtocolInstant(activity.performedAt),
      let zone = TimeZone(identifier: timezone)
    else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return BodyFlowDisplayFormat.time(
      Date(timeIntervalSince1970: Double(instant.seconds)), english: english, calendar: calendar)
  }
}
