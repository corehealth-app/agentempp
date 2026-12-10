import Foundation
import Testing

@testable import BodyFlow

struct BodyFlowDisplayFormatTests {
  private var calendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    return c
  }

  private func at(_ iso: String) -> Date {
    BodyFlowDisplayFormat.day(fromISO: iso, calendar: calendar)!
  }

  @Test func relativeDays() {
    let now = at("2026-12-09")
    #expect(BodyFlowDisplayFormat.day(at("2026-12-09"), now: now, english: false, calendar: calendar) == "Hoje")
    #expect(BodyFlowDisplayFormat.day(at("2026-12-08"), now: now, english: false, calendar: calendar) == "Ontem")
    #expect(BodyFlowDisplayFormat.day(at("2026-12-10"), now: now, english: false, calendar: calendar) == "Amanhã")
    #expect(BodyFlowDisplayFormat.day(at("2026-12-08"), now: now, english: true, calendar: calendar) == "Yesterday")
  }

  @Test func olderDaysNeverShowISO() {
    let now = at("2026-12-09")
    let text = BodyFlowDisplayFormat.day(iso: "2026-12-07", now: now, english: false, calendar: calendar)!
    #expect(!text.contains("2026"))
    #expect(!text.contains("-"))
    #expect(text.contains("7"))
    #expect(text.lowercased().contains("dez"))
    let lastYear = BodyFlowDisplayFormat.day(iso: "2025-03-02", now: now, english: false, calendar: calendar)!
    #expect(lastYear.contains("2025"))
  }

  @Test func invalidDaysAreNil() {
    for bad in ["", "2026-13-01", "2026-02-30", "26-12-01", "2026-12-1", "hoje"] {
      #expect(BodyFlowDisplayFormat.day(iso: bad, english: false, calendar: calendar) == nil)
    }
  }

  @Test func mealKinds() {
    #expect(BodyFlowDisplayFormat.meal("almoco", english: false) == "Almoço")
    #expect(BodyFlowDisplayFormat.meal("cafe", english: false) == "Café da manhã")
    #expect(BodyFlowDisplayFormat.meal("lanche_tarde", english: false) == "Lanche")
    #expect(BodyFlowDisplayFormat.meal("outro", english: false) == "Outra refeição")
    #expect(BodyFlowDisplayFormat.meal("jantar", english: true) == "Dinner")
  }
}
