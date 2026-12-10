import Foundation
import Testing
@testable import BodyFlow

/// Entrega 4: the Nutrition week bars and the day's rings draw the window's
/// own values. Nothing is added up; a missing value is never drawn as zero;
/// carbohydrate and fat have no target (Eduardo, 08/12/2026).
@Suite("Nutrition week and day figures come from the window")
struct NutritionWindowPresentationTests {
    private let pt = Locale(identifier: "pt_BR")
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        return calendar
    }

    private func labels(_ snapshot: NutritionWindowSnapshot) -> WindowDayLabels {
        WindowDayLabels(currentLocalDate: snapshot.currentLocalDate, english: false, calendar: calendar)
    }

    @Test("seven bars with the confirmed calories; the day's target line only where stored")
    func weekBars() throws {
        let fixture = try NutritionWindowFixture()
        var raw = try fixture.raw()
        var days = try #require(raw["days"] as? [[String: Any]])
        var targets = try #require(days[2]["targets"] as? [String: Any])
        targets["calories_kcal"] = 1800
        days[2]["targets"] = targets
        var unavailable = try #require(days[4]["totals"] as? [String: Any])
        unavailable["source"] = "unavailable"
        for key in ["kcal", "protein_g", "carbs_g", "fat_g"] { unavailable[key] = NSNull() }
        days[4]["totals"] = unavailable
        raw["days"] = days
        let snapshot = try fixture.snapshot(raw)

        let week = NutritionWeekPresentation(snapshot: snapshot, labels: labels(snapshot))
        #expect(week.bars.map(\.localDate) == snapshot.days.map(\.localDate))
        #expect(week.bars.map(\.consumedKcal) == [0, 0, 385, 0, nil, 0, 0])
        #expect(week.bars.map(\.targetKcal) == [nil, nil, 1800, nil, nil, nil, nil])
        #expect(week.bars.filter(\.isToday).map(\.localDate) == ["2026-11-04"])
        #expect(week.scale == 1800)
        #expect(week.height(1800) == 1)
        #expect(week.height(nil) == nil)
        let today = try #require(week.bars.first { $0.isToday })
        #expect(today.dayText == "Hoje")
        #expect(week.bars.allSatisfy { !$0.dayText.contains("2026") && !$0.dayText.contains("-") })
    }

    @Test("the week reads as a short range, never ISO")
    func weekRange() throws {
        let snapshot = try NutritionWindowFixture().snapshot()
        let text = labels(snapshot).week(start: snapshot.weekStart, end: snapshot.weekEnd)
        #expect(text == "2 – 8 nov")
        #expect(labels(snapshot).week(start: "2026-11-30", end: "2026-12-06") == "30 nov – 6 dez")
    }

    @Test("rings use the day's stored targets; carbs and fat only show grams")
    func dayTotals() throws {
        let fixture = try NutritionWindowFixture()
        var raw = try fixture.raw()
        var days = try #require(raw["days"] as? [[String: Any]])
        days[2]["targets"] = ["source": "daily_snapshot", "calories_kcal": 770, "protein_g": 120]
        raw["days"] = days
        let snapshot = try fixture.snapshot(raw)

        let day = NutritionDayTotalsPresentation(day: snapshot.days[2], locale: pt)
        #expect(day.totalsAvailable && day.targetsAvailable)
        #expect(day.kcalText == "385 kcal")
        #expect(day.kcalTargetText == "770 kcal")
        #expect(day.kcalFraction == 0.5)
        #expect(day.proteinText == "7,56 g")
        #expect(day.proteinTargetText == "120 g")
        #expect(day.carbsText == "84,18 g")
        #expect(day.fatText == "0,69 g")

        let empty = NutritionDayTotalsPresentation(day: snapshot.days[0], locale: pt)
        #expect(empty.kcalText == "0 kcal")
        #expect(!empty.targetsAvailable && empty.kcalTargetText == nil && empty.kcalFraction == nil)
    }
}
