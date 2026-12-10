import SwiftUI

/// The same day/week content used by the scrolling screen. Keeping the content
/// separate lets native rendering checks inspect actual rows without asking a
/// UIKit view walk to synthesize SwiftUI ScrollView accessibility descendants.
///
/// Design system (Entrega 4): the week as bars with each day's stored calorie
/// target as a line, the day's calories and protein as rings against their
/// targets, carbohydrate and fat as consumed grams only, and each meal with
/// its glyph. Days read "Hoje", "Ontem", "seg., 7 dez"; never a zone or ISO.
@MainActor
struct NutritionWindowContentView: View {
  @Bindable var model: NutritionWindowModel
  let revision: Int
  @Environment(\.locale) private var locale
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  private var language: SupportedAppLanguage { BodyFlowPresentationLanguage.resolve(locale) }
  private var english: Bool { language != .portugueseBrazil }
  private func copy(_ key: String.LocalizationValue) -> String {
    NutritionCopy.string(key, language: language)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.lg) {
      Picker(copy("nutrition.period"), selection: $model.period) {
        Text(copy("nutrition.period.day")).tag(NutritionWindowModel.Period.day)
        Text(copy("nutrition.period.week")).tag(NutritionWindowModel.Period.week)
      }.pickerStyle(.segmented).accessibilityIdentifier("nutrition.period")
      if let snapshot = model.snapshot {
        let labels = WindowDayLabels(currentLocalDate: snapshot.currentLocalDate, english: english)
        weekCard(snapshot, labels: labels)
          .bodyFlowArrival(index: 0)
        if model.period == .day {
          if let day = model.selectedDay {
            dayContent(day, snapshot: snapshot, labels: labels)
              .bodyFlowArrival(index: 1)
          }
        } else {
          ForEach(snapshot.days) { day in
            dayContent(day, snapshot: snapshot, labels: labels)
          }
        }
        Text(copy("nutrition.footnote"))
          .font(BodyFlowTypography.caption)
          .foregroundStyle(BodyFlowColor.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      } else if model.phase == .loading {
        BodyFlowFeatureSkeleton(kind: .plan)
          .accessibilityLabel(copy("nutrition.loading"))
      } else {
        ContentUnavailableView {
          Label(verbatim: copy("nutrition.unavailable.title"), symbol: .meals)
        } description: {
          Text(
            model.failure == .changed
              ? copy("nutrition.unavailable.changed") : copy("nutrition.unavailable.detail"))
        } actions: {
          Button(copy("nutrition.retry")) {
            Task { await model.load(revision: revision) }
          }
          .buttonStyle(BodyFlowButtonStyle(role: .secondary))
        }
      }
    }
    .padding(BodyFlowSpacing.md)
  }

  // MARK: Week

  private func weekCard(_ snapshot: NutritionWindowSnapshot, labels: WindowDayLabels) -> some View {
    BodyFlowCard {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
        HStack(spacing: BodyFlowSpacing.xs) {
          Button {
            Task { await model.shiftWeek(-1, revision: revision) }
          } label: {
            Image(symbol: .previous).frame(minWidth: 44, minHeight: 44)
          }
          .buttonStyle(.bodyFlowRow)
          .accessibilityLabel(copy("nutrition.week.previous"))
          .accessibilityIdentifier("nutrition.previous-week")
          Spacer(minLength: 0)
          Text(verbatim: labels.week(start: snapshot.weekStart, end: snapshot.weekEnd))
            .font(BodyFlowTypography.cardTitle)
            .foregroundStyle(BodyFlowColor.primaryText)
            .accessibilityIdentifier("nutrition.week")
          Spacer(minLength: 0)
          Button {
            Task { await model.shiftWeek(1, revision: revision) }
          } label: {
            Image(symbol: .chevron).frame(minWidth: 44, minHeight: 44)
          }
          .buttonStyle(.bodyFlowRow)
          .accessibilityLabel(copy("nutrition.week.next"))
          .accessibilityIdentifier("nutrition.next-week")
        }
        .foregroundStyle(BodyFlowColor.accent)
        NutritionWeekChart(
          presentation: NutritionWeekPresentation(snapshot: snapshot, labels: labels),
          selectedDate: model.period == .day ? model.selectedDay?.localDate : nil,
          locale: locale, language: language
        ) { date in
          model.selectDay(date)
          model.period = .day
        }
        if !snapshot.days.contains(where: { $0.localDate == snapshot.currentLocalDate })
          || model.selectedDay?.localDate != snapshot.currentLocalDate
        {
          Button(copy("nutrition.today")) { Task { await model.showToday(revision: revision) } }
            .buttonStyle(BodyFlowButtonStyle(role: .secondary))
            .accessibilityIdentifier("nutrition.today")
        }
      }
    }
  }

  // MARK: Day

  private func dayContent(
    _ day: NutritionWindowDay, snapshot: NutritionWindowSnapshot, labels: WindowDayLabels
  ) -> some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
      HStack(alignment: .firstTextBaseline) {
        Text(verbatim: labels.day(day.localDate))
          .font(BodyFlowTypography.screenTitle)
          .foregroundStyle(BodyFlowColor.primaryText)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        if day.dayClosed == true {
          Label(verbatim: copy("nutrition.day-closed"), symbol: .dayClosed)
            .font(BodyFlowTypography.caption.weight(.semibold))
            .foregroundStyle(BodyFlowColor.secondaryText)
        }
      }
      totals(day)
      BodyFlowSectionHeader(copy("nutrition.consumed"), symbol: .success)
      if day.meals.isEmpty {
        Text(copy("nutrition.consumed.empty"))
          .font(BodyFlowTypography.body)
          .foregroundStyle(BodyFlowColor.secondaryText)
      } else {
        ForEach(registrations(day)) { group in
          mealGroup(group, zone: snapshot.timezone)
        }
      }
      BodyFlowSectionHeader(copy("nutrition.planned"), symbol: .calendar)
      plannedNotice(day.planned)
      ForEach(day.planned.meals) { meal in
        plannedMeal(meal, zone: snapshot.timezone, labels: labels)
      }
    }
    .accessibilityElement(children: .contain)
  }

  private func totals(_ day: NutritionWindowDay) -> some View {
    let presentation = NutritionDayTotalsPresentation(day: day, locale: locale)
    return BodyFlowCard {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
        if !presentation.totalsAvailable {
          Text(copy("nutrition.totals.unavailable"))
            .font(BodyFlowTypography.body)
            .foregroundStyle(BodyFlowColor.secondaryText)
        } else {
          let rings = Group {
            ringFigure(
              domain: .energy, title: copy("nutrition.calories"), value: presentation.kcalText,
              target: presentation.kcalTargetText, fraction: presentation.kcalFraction)
            ringFigure(
              domain: .protein, title: copy("nutrition.protein"), value: presentation.proteinText,
              target: presentation.proteinTargetText, fraction: presentation.proteinFraction)
          }
          if dynamicTypeSize <= .xLarge {
            HStack(alignment: .top, spacing: BodyFlowSpacing.md) { rings }
          } else {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.md) { rings }
          }
          HStack(spacing: BodyFlowSpacing.sm) {
            macroChip(.carbs, title: copy("nutrition.carbs"), value: presentation.carbsText)
            macroChip(.fat, title: copy("nutrition.fat"), value: presentation.fatText)
          }
        }
        if !presentation.targetsAvailable {
          Text(copy("nutrition.targets.unavailable"))
            .font(BodyFlowTypography.caption)
            .foregroundStyle(BodyFlowColor.secondaryText)
        }
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("nutrition.totals.\(day.localDate)")
  }

  private func ringFigure(
    domain: BodyFlowDomain, title: String, value: String, target: String?, fraction: Double?
  ) -> some View {
    HStack(spacing: BodyFlowSpacing.sm) {
      ZStack {
        BodyFlowRing(
          fraction: fraction, exceeded: false, diameter: 56, lineWidth: 7,
          role: domain.fillRole, glows: true)
        Image(symbol: domain.symbol)
          .font(.system(size: 18, weight: .semibold))
          .foregroundStyle(domain.fill)
          .accessibilityHidden(true)
      }
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: title)
          .font(BodyFlowTypography.caption.weight(.semibold))
          .foregroundStyle(domain.color)
        Text(verbatim: value)
          .font(BodyFlowTypography.metricSmall)
          .foregroundStyle(BodyFlowColor.primaryText)
          .contentTransition(.numericText())
        if let target {
          Text(verbatim: String(format: copy("nutrition.of-target"), target))
            .font(BodyFlowTypography.caption)
            .foregroundStyle(BodyFlowColor.secondaryText)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func macroChip(_ domain: BodyFlowDomain, title: String, value: String) -> some View {
    HStack(spacing: BodyFlowSpacing.xs) {
      BodyFlowDomainGlyph(domain: domain, diameter: 28)
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: title)
          .font(BodyFlowTypography.caption)
          .foregroundStyle(BodyFlowColor.secondaryText)
        Text(verbatim: value)
          .font(BodyFlowTypography.headline.monospacedDigit())
          .foregroundStyle(BodyFlowColor.primaryText)
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(BodyFlowSpacing.xs)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      domain.fill.opacity(BodyFlowOpacity.glyphWash),
      in: RoundedRectangle(cornerRadius: BodyFlowRadius.field, style: .continuous))
  }

  private func mealGroup(_ group: Registration, zone: String) -> some View {
    BodyFlowCard(surface: .elevated) {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
        if let first = group.meals.first {
          HStack(spacing: BodyFlowSpacing.sm) {
            BodyFlowDomainGlyph(domain: .energy, diameter: 32)
            Text(verbatim: mealLabel(first.mealType))
              .font(BodyFlowTypography.cardTitle)
              .foregroundStyle(BodyFlowColor.primaryText)
            Spacer(minLength: BodyFlowSpacing.xs)
            Text(verbatim: timeLabel(first.consumedAt, zone: zone))
              .font(BodyFlowTypography.caption)
              .foregroundStyle(BodyFlowColor.secondaryText)
          }
        }
        ForEach(Array(group.meals.enumerated()), id: \.element.id) { index, meal in
          if index > 0 { Divider() }
          NutritionMealFactView(meal: meal, english: english)
        }
      }
    }
  }

  private func plannedMeal(
    _ meal: NutritionWindowPlannedMeal, zone: String, labels: WindowDayLabels
  ) -> some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
      HStack(spacing: BodyFlowSpacing.sm) {
        Text(verbatim: mealLabel(meal.mealType))
          .font(BodyFlowTypography.headline)
          .foregroundStyle(BodyFlowColor.primaryText)
        if let time = meal.timeSuggestion {
          Text(verbatim: time)
            .font(BodyFlowTypography.caption)
            .foregroundStyle(BodyFlowColor.secondaryText)
        }
      }
      ForEach(Array(meal.items.enumerated()), id: \.offset) { _, item in
        let quantity = NutritionQuantityPresentation.planned(item, locale: locale, english: english)
        Text(verbatim: "\(FoodDisplayLocalization.name(item.foodName, english: english)) · \(quantity.text)")
          .font(BodyFlowTypography.body)
          .foregroundStyle(BodyFlowColor.primaryText)
      }
      if meal.totalKcal != nil || meal.totalProteinG != nil {
        Text(
          verbatim:
            "\(NutritionDayTotalsPresentation.amount(meal.totalKcal, locale: locale)) kcal · \(copy("nutrition.protein")) \(NutritionDayTotalsPresentation.amount(meal.totalProteinG, locale: locale)) g"
        )
        .font(BodyFlowTypography.caption)
        .foregroundStyle(BodyFlowColor.secondaryText)
      }
      if let notes = meal.notes, !notes.isEmpty {
        Text(verbatim: notes)
          .font(BodyFlowTypography.caption)
          .foregroundStyle(BodyFlowColor.secondaryText)
      }
      Text(verbatim: "\(copy("nutrition.prescription")) · \(instantDayLabel(meal.generatedAt, zone: zone, labels: labels))")
        .font(.caption2)
        .foregroundStyle(BodyFlowColor.secondaryText)
    }
    .padding(BodyFlowSpacing.sm)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      BodyFlowColor.color(.brandPrimary).opacity(0.08),
      in: RoundedRectangle(cornerRadius: BodyFlowRadius.field, style: .continuous)
    )
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("nutrition.planned.\(meal.id)")
  }

  @ViewBuilder
  private func plannedNotice(_ plan: NutritionWindowPlanned) -> some View {
    let key: String.LocalizationValue? =
      switch plan.status {
      case .none: "nutrition.planned.none"
      case .protected: "nutrition.planned.protected"
      case .unavailable: "nutrition.planned.unavailable"
      case .partial: "nutrition.planned.partial"
      case .available: plan.meals.isEmpty ? "nutrition.planned.empty" : nil
      }
    // No empty line when the plan simply has meals to show.
    if let key {
      Text(verbatim: copy(key))
        .font(BodyFlowTypography.caption)
        .foregroundStyle(BodyFlowColor.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private struct Registration: Identifiable {
    let id: String
    var meals: [NutritionWindowMeal]
  }
  private func registrations(_ day: NutritionWindowDay) -> [Registration] {
    var groups: [Registration] = []
    for meal in day.meals {
      if let index = groups.firstIndex(where: { $0.id == meal.registrationKey }) {
        groups[index].meals.append(meal)
      } else {
        groups.append(.init(id: meal.registrationKey, meals: [meal]))
      }
    }
    return groups
  }
  private func mealLabel(_ key: String?) -> String {
    key.map { BodyFlowDisplayFormat.meal($0, english: english) } ?? copy("nutrition.meal")
  }
  private func instantDayLabel(_ raw: String, zone: String, labels: WindowDayLabels) -> String {
    guard let clock = ConversationProtocolInstant(raw), let timezone = TimeZone(identifier: zone)
    else { return "—" }
    return labels.day(
      NutritionCivilDate.string(Date(timeIntervalSince1970: Double(clock.seconds)), zone: timezone))
  }
  /// The meal's clock in the record's own zone; the zone itself is not shown.
  private func timeLabel(_ raw: String, zone: String) -> String {
    guard let clock = ConversationProtocolInstant(raw), let timezone = TimeZone(identifier: zone)
    else { return "—" }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timezone
    return BodyFlowDisplayFormat.time(
      Date(timeIntervalSince1970: Double(clock.seconds)), english: english, calendar: calendar)
  }
}

/// The week as seven bars, each with that day's stored calorie target as a
/// line. A tap opens the day. The bars grow once when they arrive.
@MainActor
struct NutritionWeekChart: View {
  let presentation: NutritionWeekPresentation
  let selectedDate: String?
  let locale: Locale
  let language: SupportedAppLanguage
  let select: (String) -> Void
  @Environment(\.bodyFlowReduceMotion) private var reduceMotion
  @State private var drawn = false
  private let barArea: CGFloat = 96

  var body: some View {
    HStack(alignment: .bottom, spacing: 0) {
      ForEach(presentation.bars) { bar in
        Button { select(bar.localDate) } label: { column(bar) }
          .buttonStyle(.bodyFlowRow)
          .accessibilityElement(children: .ignore)
          .accessibilityAddTraits(.isButton)
          .accessibilityLabel(bar.dayText)
          .accessibilityValue(value(bar))
          .accessibilityAddTraits(selectedDate == bar.localDate ? [.isSelected] : [])
          .accessibilityIdentifier("nutrition.day.\(bar.localDate)")
      }
    }
    .onAppear {
      withAnimation(BodyFlowMotion.animation(.sweep, reduceMotion: reduceMotion)) { drawn = true }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("nutrition.week-chart")
  }

  private func column(_ bar: NutritionWeekBar) -> some View {
    let selected = selectedDate == bar.localDate
    return VStack(spacing: BodyFlowSpacing.xxs) {
      ZStack(alignment: .bottom) {
        Capsule().fill(BodyFlowColor.color(.borderSubtle)).frame(width: 14)
        if bar.consumedKcal == nil {
          // A day without confirmed totals is not a zero: a dashed outline.
          Capsule()
            .strokeBorder(BodyFlowColor.secondaryText, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            .frame(width: 14, height: 24)
        } else if let height = presentation.height(bar.consumedKcal), height > 0 {
          Capsule()
            .fill(BodyFlowColor.color(.energyVivid))
            .frame(width: 14, height: max(6, barArea * height * (drawn || reduceMotion ? 1 : 0)))
        }
        if let target = presentation.height(bar.targetKcal) {
          Rectangle()
            .fill(BodyFlowColor.primaryText.opacity(0.7))
            .frame(width: 26, height: 2)
            .offset(y: -barArea * target + 1)
        }
      }
      .frame(height: barArea, alignment: .bottom)
      Text(verbatim: bar.weekday)
        .font(BodyFlowTypography.caption.weight(selected || bar.isToday ? .bold : .regular))
        .foregroundStyle(selected ? BodyFlowColor.color(.onPrimary) : BodyFlowColor.primaryText)
        .frame(width: 26, height: 26)
        .background(selected ? BodyFlowColor.accent : Color.clear, in: Circle())
    }
    .frame(maxWidth: .infinity, minHeight: 44)
    .contentShape(Rectangle())
  }

  private func value(_ bar: NutritionWeekBar) -> String {
    let consumed = bar.consumedKcal.map { "\(NutritionDayTotalsPresentation.amount($0, locale: locale)) kcal" }
      ?? NutritionCopy.string("nutrition.totals.unavailable", language: language)
    guard let target = bar.targetKcal else { return consumed }
    let goal = String(
      format: NutritionCopy.string("nutrition.of-target", language: language),
      "\(NutritionDayTotalsPresentation.amount(target, locale: locale)) kcal")
    return "\(consumed), \(goal)"
  }
}
