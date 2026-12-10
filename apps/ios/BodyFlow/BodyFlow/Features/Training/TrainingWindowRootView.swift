import SwiftUI

@MainActor
struct TrainingWindowRootView: View {
  @Bindable var model: TrainingWindowModel
  let plan: PlanViewModel
  let revision: Int
  let isSelected: Bool
  var execution: TrainingExecutionShellCoordinator? = nil
  /// The training registration that left the former "Mais" menu.
  var entries: [ConversationalEntry] = []
  @State private var section: Section = .recorded
  @Environment(\.locale) private var locale
  @Environment(\.scenePhase) private var scenePhase
  private enum Section: Hashable { case recorded, plan }
  private struct LoadKey: Hashable {
    let revision: Int
    let selected: Bool
    let section: Section
  }
  private var language: SupportedAppLanguage { BodyFlowPresentationLanguage.resolve(locale) }
  private func copy(_ key: String.LocalizationValue) -> String {
    NutritionCopy.string(key, language: language)
  }

  var body: some View {
    VStack(spacing: 0) {
      Picker(copy("training.section"), selection: $section) {
        Text(copy("training.section.recorded")).tag(Section.recorded)
        Text(copy("training.section.plan")).tag(Section.plan)
      }.pickerStyle(.segmented).padding(BodyFlowSpacing.md).accessibilityIdentifier("training.section")
      if section == .plan {
        if let execution { TrainingExecutionRootView(coordinator: execution, plan: plan) }
        else { PlanReadContent(model: plan, scope: .training) }
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
            ForEach(entries) { ConversationalEntryRow(entry: $0) }
            TrainingWindowContentView(model: model, revision: revision)
          }
          .padding(.horizontal, BodyFlowSpacing.md)
          .padding(.bottom, BodyFlowSpacing.md)
        }
      }
    }
    .background(BodyFlowColor.background)
    .navigationTitle(AppNavigationLayout.conversationalPreview.title(for: .register, language: language))
    .navigationBarTitleDisplayMode(.inline)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("screen.treino")
    .task(id: LoadKey(revision: revision, selected: isSelected, section: section)) {
      guard isSelected else { return }
      if section == .recorded { await model.load(revision: revision) }
      else if let execution { await execution.load() }
      else { await plan.load() }
    }
    .refreshable {
      guard isSelected else { return }
      if section == .recorded { await model.load(revision: revision) }
      else if let execution {
        await execution.load(); await execution.model?.load()
      } else { await plan.retry() }
    }
    .onChange(of: scenePhase) { _, phase in
      guard phase == .active, isSelected else { return }
      Task {
        if section == .recorded { await model.load(revision: revision) }
        else if let execution { await execution.load(); await execution.model?.load() }
      }
    }
  }
}

/// The recorded week (Entrega 4, design system): readable days ("Hoje",
/// "Ontem", "seg., 7 dez"), a strip with the days that have a record, and
/// each activity as a card. Never a zone or an ISO date; nothing is summed.
@MainActor
struct TrainingWindowContentView: View {
  @Bindable var model: TrainingWindowModel
  let revision: Int
  @Environment(\.locale) private var locale
  private var language: SupportedAppLanguage { BodyFlowPresentationLanguage.resolve(locale) }
  private var english: Bool { language != .portugueseBrazil }
  private func copy(_ key: String.LocalizationValue) -> String {
    NutritionCopy.string(key, language: language)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
      Picker(copy("training.period"), selection: $model.period) {
        Text(copy("nutrition.period.day")).tag(TrainingWindowModel.Period.day)
        Text(copy("nutrition.period.week")).tag(TrainingWindowModel.Period.week)
      }.pickerStyle(.segmented).accessibilityIdentifier("training.period")
      if let snapshot = model.snapshot {
        let labels = WindowDayLabels(currentLocalDate: snapshot.currentLocalDate, english: english)
        weekCard(snapshot, labels: labels)
          .bodyFlowArrival(index: 0)
        LazyVStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
          ForEach(model.period == .week ? snapshot.days : model.selectedDay.map { [$0] } ?? []) {
            day in
            VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
              Text(verbatim: labels.day(day.localDate))
                .font(BodyFlowTypography.sectionTitle)
                .foregroundStyle(BodyFlowColor.primaryText)
                .accessibilityAddTraits(.isHeader)
              if day.workouts.isEmpty {
                Text(copy("training.empty"))
                  .font(BodyFlowTypography.body)
                  .foregroundStyle(BodyFlowColor.secondaryText)
                  .accessibilityIdentifier("training.empty.\(day.localDate)")
              }
              ForEach(day.workouts) { activity in
                TrainingActivityFactView(
                  activity: activity, timezone: snapshot.timezone, english: english)
              }
            }
          }
        }
        Text(copy("training.footnote"))
          .font(BodyFlowTypography.caption)
          .foregroundStyle(BodyFlowColor.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      } else if model.phase == .loading {
        BodyFlowFeatureSkeleton(kind: .plan)
          .accessibilityLabel(copy("training.loading"))
      } else {
        BodyFlowCard {
          VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
            Label(verbatim: copy("training.unavailable.title"), symbol: .workouts)
              .font(BodyFlowTypography.headline)
              .foregroundStyle(BodyFlowColor.primaryText)
            Text(
              model.failure == .changed
                ? copy("training.unavailable.changed") : copy("training.unavailable.detail")
            )
            .font(BodyFlowTypography.body)
            .foregroundStyle(BodyFlowColor.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            Button(copy("nutrition.retry")) {
              Task { await model.load(revision: revision) }
            }
            .buttonStyle(BodyFlowButtonStyle(role: .secondary))
            .accessibilityIdentifier("training.retry")
          }
        }
      }
    }
  }

  private func weekCard(_ snapshot: TrainingWindowSnapshot, labels: WindowDayLabels) -> some View {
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
          .accessibilityIdentifier("training.previous-week")
          Spacer(minLength: 0)
          Text(verbatim: labels.week(start: snapshot.weekStart, end: snapshot.weekEnd))
            .font(BodyFlowTypography.cardTitle)
            .foregroundStyle(BodyFlowColor.primaryText)
            .accessibilityIdentifier("training.week")
          Spacer(minLength: 0)
          Button {
            Task { await model.shiftWeek(1, revision: revision) }
          } label: {
            Image(symbol: .chevron).frame(minWidth: 44, minHeight: 44)
          }
          .buttonStyle(.bodyFlowRow)
          .accessibilityLabel(copy("nutrition.week.next"))
          .accessibilityIdentifier("training.next-week")
        }
        .foregroundStyle(BodyFlowColor.accent)
        HStack(spacing: 0) {
          ForEach(snapshot.days) { day in
            dayButton(day, snapshot: snapshot, labels: labels)
          }
        }
        if model.selectedDay?.localDate != snapshot.currentLocalDate || model.period == .week {
          Button(copy("nutrition.today")) {
            Task { await model.showToday(revision: revision) }
          }
          .buttonStyle(BodyFlowButtonStyle(role: .secondary))
          .accessibilityLabel(copy("nutrition.today"))
          .accessibilityIdentifier("training.today")
        }
      }
    }
  }

  /// A day of the strip: its weekday and a green mark when it has a record.
  private func dayButton(
    _ day: TrainingWindowDay, snapshot: TrainingWindowSnapshot, labels: WindowDayLabels
  ) -> some View {
    let selected = model.period == .day && model.selectedDay?.localDate == day.localDate
    let active = !day.workouts.isEmpty
    return Button {
      model.selectDay(day.localDate)
      model.period = .day
    } label: {
      VStack(spacing: BodyFlowSpacing.xxs) {
        Text(verbatim: labels.weekdayInitial(day.localDate))
          .font(BodyFlowTypography.caption.weight(selected || day.localDate == snapshot.currentLocalDate ? .bold : .regular))
          .foregroundStyle(selected ? BodyFlowColor.color(.onPrimary) : BodyFlowColor.primaryText)
          .frame(width: 30, height: 30)
          .background(selected ? BodyFlowColor.accent : Color.clear, in: Circle())
        Image(symbol: active ? .selected : .unselected)
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(active ? BodyFlowDomain.exercise.fill : BodyFlowColor.color(.borderSubtle))
          .accessibilityHidden(true)
      }
      .frame(maxWidth: .infinity, minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.bodyFlowRow)
    .accessibilityElement(children: .ignore)
    .accessibilityAddTraits(.isButton)
    .accessibilityLabel(labels.day(day.localDate))
    .accessibilityValue(active ? copy("training.day.recorded") : copy("training.day.none"))
    .accessibilityAddTraits(selected ? [.isSelected] : [])
    .accessibilityIdentifier("training.day.\(day.localDate)")
  }
}
