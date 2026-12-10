import Foundation

/// Nutrition's and Training's screen texts live in the string catalog.
enum NutritionCopy {
  static func string(_ key: String.LocalizationValue, language: SupportedAppLanguage) -> String {
    (try? AppLocalization.string(key, for: language)) ?? String(localized: key)
  }
}

/// The days of one owned window as people read them: "Hoje", "Ontem",
/// "seg., 7 dez". "Hoje" is the server's current local day, never the
/// phone's guess; a server day is never shown as ISO text or with its zone.
struct WindowDayLabels: Sendable {
  let today: Date
  let english: Bool
  let calendar: Calendar

  init(currentLocalDate: String, english: Bool, calendar: Calendar = .current) {
    self.today = BodyFlowDisplayFormat.day(fromISO: currentLocalDate, calendar: calendar) ?? Date()
    self.english = english
    self.calendar = calendar
  }

  /// "Hoje", "Ontem", "seg., 7 dez"; an invalid day shows a dash.
  func day(_ iso: String) -> String {
    BodyFlowDisplayFormat.day(iso: iso, now: today, english: english, calendar: calendar) ?? "—"
  }

  /// The one-letter weekday under a bar ("S", "T", "Q"…).
  func weekdayInitial(_ iso: String) -> String {
    guard let date = BodyFlowDisplayFormat.day(fromISO: iso, calendar: calendar) else { return "—" }
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.locale = Locale(identifier: english ? "en_US" : "pt_BR")
    formatter.setLocalizedDateFormatFromTemplate("EEEEE")
    return formatter.string(from: date).uppercased()
  }

  /// The week as "7 – 13 dez" (or "28 nov – 4 dez"); the year only when it
  /// is not the current one.
  func week(start: String, end: String) -> String {
    guard let first = BodyFlowDisplayFormat.day(fromISO: start, calendar: calendar),
      let last = BodyFlowDisplayFormat.day(fromISO: end, calendar: calendar)
    else { return "—" }
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.locale = Locale(identifier: english ? "en_US" : "pt_BR")
    let sameMonth = calendar.component(.month, from: first) == calendar.component(.month, from: last)
    let sameYear = calendar.component(.year, from: last) == calendar.component(.year, from: today)
    formatter.setLocalizedDateFormatFromTemplate(sameMonth ? "d" : "dMMM")
    let left = formatter.string(from: first)
    formatter.setLocalizedDateFormatFromTemplate(sameYear ? "dMMM" : "dMMMy")
    let right = formatter.string(from: last)
    return "\(left) – \(right)".replacingOccurrences(of: ".", with: "")
      .replacingOccurrences(of: " de ", with: " ")
  }
}

/// One bar of the week chart: the day's confirmed calories and, when the
/// server stored one, that day's calorie target. Nothing is added up.
struct NutritionWeekBar: Identifiable, Equatable, Sendable {
  let localDate: String
  let weekday: String
  let dayText: String
  /// Nil when the day's totals are unavailable (never drawn as zero).
  let consumedKcal: Decimal?
  let targetKcal: Decimal?
  let isToday: Bool
  var id: String { localDate }
}

struct NutritionWeekPresentation: Equatable, Sendable {
  let bars: [NutritionWeekBar]
  /// The drawing scale: the tallest value shown (a bar or a target line).
  let scale: Decimal

  init(snapshot: NutritionWindowSnapshot, labels: WindowDayLabels) {
    bars = snapshot.days.map { day in
      NutritionWeekBar(
        localDate: day.localDate,
        weekday: labels.weekdayInitial(day.localDate),
        dayText: labels.day(day.localDate),
        consumedKcal: day.totals.source == .unavailable ? nil : day.totals.kcal,
        targetKcal: day.targets.caloriesKcal,
        isToday: day.localDate == snapshot.currentLocalDate)
    }
    let values = bars.flatMap { [$0.consumedKcal, $0.targetKcal].compactMap { $0 } }
    scale = max(values.max() ?? 0, 1)
  }

  /// 0…1 of the chart's height for a value.
  func height(_ value: Decimal?) -> Double? {
    guard let value, scale > 0 else { return nil }
    return min(max(NSDecimalNumber(decimal: value / scale).doubleValue, 0), 1)
  }
}

/// The day's totals as figures. Calories and protein are drawn against the
/// day's stored targets; carbohydrate and fat show only what was consumed
/// (Eduardo, 08/12/2026: no target and no "falta X g" for them).
struct NutritionDayTotalsPresentation: Equatable, Sendable {
  let totalsAvailable: Bool
  let kcalText: String
  let kcalTargetText: String?
  let kcalFraction: Double?
  let proteinText: String
  let proteinTargetText: String?
  let proteinFraction: Double?
  let carbsText: String
  let fatText: String
  let targetsAvailable: Bool

  init(day: NutritionWindowDay, locale: Locale) {
    let totals = day.totals
    totalsAvailable = totals.source != .unavailable
    kcalText = "\(Self.amount(totals.kcal, locale: locale)) kcal"
    proteinText = "\(Self.amount(totals.proteinG, locale: locale)) g"
    carbsText = "\(Self.amount(totals.carbsG, locale: locale)) g"
    fatText = "\(Self.amount(totals.fatG, locale: locale)) g"
    kcalTargetText = day.targets.caloriesKcal.map { "\(Self.amount($0, locale: locale)) kcal" }
    proteinTargetText = day.targets.proteinG.map { "\(Self.amount($0, locale: locale)) g" }
    kcalFraction =
      totalsAvailable
      ? totals.kcal.flatMap { BodyFlowMeter.clampedFraction(consumed: $0, target: day.targets.caloriesKcal) }
      : nil
    proteinFraction =
      totalsAvailable
      ? totals.proteinG.flatMap { BodyFlowMeter.clampedFraction(consumed: $0, target: day.targets.proteinG) }
      : nil
    targetsAvailable = day.targets.caloriesKcal != nil || day.targets.proteinG != nil
  }

  static func amount(_ value: Decimal?, locale: Locale) -> String {
    guard let value else { return "—" }
    // Same rounding as each meal's row, so the visible parts add up.
    return value.formatted(.number.locale(locale).precision(.fractionLength(0...2)))
  }
}
