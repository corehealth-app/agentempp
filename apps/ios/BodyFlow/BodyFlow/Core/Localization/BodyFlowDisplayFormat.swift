import Foundation

/// Read-only display of days and meal kinds for people: "Hoje", "Ontem",
/// "seg., 7 dez"; "Almoço". Never an ISO date, a time zone or a server code.
/// Not used for decoding, hashing, request bodies or any calculation.
enum BodyFlowDisplayFormat {
  /// A server local day ("2026-12-07") read in the person's calendar.
  /// Returns nil for anything that is not a valid `yyyy-MM-dd` day.
  static func day(fromISO iso: String, calendar: Calendar = .current) -> Date? {
    let parts = iso.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
      let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2])
    else { return nil }
    var c = DateComponents()
    c.calendar = calendar
    c.timeZone = calendar.timeZone
    c.year = y
    c.month = m
    c.day = d
    c.hour = 12
    guard let date = calendar.date(from: c),
      calendar.component(.year, from: date) == y,
      calendar.component(.month, from: date) == m,
      calendar.component(.day, from: date) == d
    else { return nil }
    return date
  }

  /// "Hoje", "Ontem", "Amanhã", otherwise "seg., 7 dez" (with the year only
  /// when it is not the current one).
  static func day(
    _ date: Date, now: Date = Date(), english: Bool, calendar: Calendar = .current
  ) -> String {
    if calendar.isDate(date, inSameDayAs: now) { return english ? "Today" : "Hoje" }
    if let y = calendar.date(byAdding: .day, value: -1, to: now),
      calendar.isDate(date, inSameDayAs: y)
    {
      return english ? "Yesterday" : "Ontem"
    }
    if let t = calendar.date(byAdding: .day, value: 1, to: now),
      calendar.isDate(date, inSameDayAs: t)
    {
      return english ? "Tomorrow" : "Amanhã"
    }
    let f = DateFormatter()
    f.calendar = calendar
    f.timeZone = calendar.timeZone
    f.locale = Locale(identifier: english ? "en_US" : "pt_BR")
    let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
    f.setLocalizedDateFormatFromTemplate(sameYear ? "EEEdMMM" : "EEEdMMMy")
    return f.string(from: date).replacingOccurrences(of: ".", with: english ? "" : ".")
      .replacingOccurrences(of: " de ", with: " ")
  }

  /// A server local day as text; the raw value is never shown when invalid.
  static func day(
    iso: String, now: Date = Date(), english: Bool, calendar: Calendar = .current
  ) -> String? {
    day(fromISO: iso, calendar: calendar).map {
      day($0, now: now, english: english, calendar: calendar)
    }
  }

  /// "14:05" (pt) or "2:05 PM" (en), in the person's time zone.
  static func time(_ date: Date, english: Bool, calendar: Calendar = .current) -> String {
    let f = DateFormatter()
    f.calendar = calendar
    f.timeZone = calendar.timeZone
    f.locale = Locale(identifier: english ? "en_US" : "pt_BR")
    f.setLocalizedDateFormatFromTemplate("jmm")
    return f.string(from: date)
  }

  /// The meal kind the server sends ("cafe", "almoco", ...) as a person reads it.
  static func meal(_ kind: String, english: Bool) -> String {
    switch kind {
    case "cafe": english ? "Breakfast" : "Café da manhã"
    case "lanche_manha": english ? "Morning snack" : "Lanche da manhã"
    case "almoco": english ? "Lunch" : "Almoço"
    case "lanche", "lanche_tarde": english ? "Snack" : "Lanche"
    case "jantar": english ? "Dinner" : "Jantar"
    case "ceia": english ? "Late meal" : "Ceia"
    default: english ? "Other meal" : "Outra refeição"
    }
  }
}
