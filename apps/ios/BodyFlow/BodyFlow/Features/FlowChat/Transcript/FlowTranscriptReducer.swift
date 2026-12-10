import Foundation

/// The whole conversation as ONE ordered list (Entrega 3). Before, the screen
/// stacked six lists one after the other (history, older journal, threads,
/// saved reports, the neutral messages, pending reports); now this pure
/// function decides every row and its place, and the screen draws each row in
/// a lazy list.
///
/// Pure on purpose: it reads plain values gathered from the models and never
/// touches a model, a session or the network. Which row exists keeps the
/// rules the separate lists had (they are moved here unchanged, so a message
/// is never shown twice and nothing disappears); only the order is one.
enum FlowTranscriptReducer {
  struct HistoryEntry: Equatable, Sendable {
    let eventID: String
    /// The civil day of the event, for the good morning (C5).
    var civilDate: String? = nil
    var isMessage = false
    var intakeID: UUID? = nil
    /// W10: which message an extra workout came from.
    var group: ConversationJournalActivityGroup? = nil
    /// A reply result still pending without a question has no row.
    var hidden = false
  }

  struct NeutralSaved: Equatable, Sendable {
    let intakeID: UUID
    let childID: UUID
  }
  struct NeutralTerminal: Equatable, Sendable {
    let intakeID: UUID
    var admittedAt: String? = nil
    /// The message left a meal question that can still be answered.
    var hasMealQuestion = false
    /// C4: the Flow's reply carried a swap ("Trocar X por Y?") or a plan
    /// suggestion. The history shows the reply's words, never these actions.
    var hasTurnActions = false
  }
  struct NeutralPending: Equatable, Sendable {
    let intakeID: UUID
    var state: ConversationOutboxState = .queued
    var hold: ConversationOutboxHold? = nil
    var epoch: UUID
    var isText = true
    /// The last message the person sent in this session.
    var isLatestSubmitted = false
    /// The message whose answer is on its way now.
    var isResponding = false
    /// The server already answered something about it.
    var hasState = false
  }

  /// What the neutral composer has, plus what the history already shows.
  struct NeutralInput: Equatable, Sendable {
    var saved: [NeutralSaved] = []
    var terminal: [NeutralTerminal] = []
    var pending: [NeutralPending] = []
    /// The photo or audio of the send in progress (not yet a pending row).
    var workingAttachmentID: UUID? = nil
    /// The words of the send in progress, shown on the tap.
    var sendingTextID: UUID? = nil
    var hasHeld = false
    var hasOfflineQueued = false
    var hasFailure = false
    var isResponding = false
    var historicalMealIDs: Set<UUID> = []
    var historicalSavedIntakeIDs: Set<UUID> = []
    var historicalOriginalIntakeIDs: Set<UUID> = []
    var historicalTerminalIntakeIDs: Set<UUID> = []
    var historicalQuestionIntakeIDs: Set<UUID> = []
    var historicalPendingEpochs: [UUID: UUID] = [:]
    var oldestVisibleHistoryAt: String? = nil
    /// Standalone (tests, legacy hosts): the earlier messages go inside.
    var includesEarlierMessages = true
  }

  struct Input: Equatable, Sendable {
    var hasMoreHistory = false
    var isLoadingHistory = false
    var showsMealQuestionOrigins = false
    /// Newest first, as the server pages them.
    var history: [HistoryEntry] = []
    var dailyOpeningDate: String? = nil
    /// Newest first.
    var journal: [String] = []
    /// Newest first.
    var threads: [String] = []
    var showsHistoryRecovery = false
    var saved: [UUID] = []
    var neutral: NeutralInput? = nil
    var pending: [UUID] = []
    var held: [UUID] = []
    var queuedOffline = 0
    /// Today's civil date when the server says `target_reached`.
    var proteinAchievementDate: String? = nil
    var showsReplyStatus = false
    var linkedMeal: ReplyAnchor? = nil
    var nextQuestion: ReplyAnchor? = nil
    var showsEditorStatus = false
    var showsTerminalQuestion = false
    var isWorking = false
    var hasFailure = false
  }
  struct ReplyAnchor: Equatable, Sendable {
    let parent: UUID
    let reply: UUID
  }

  static func rows(_ input: Input) -> [FlowTranscriptItem] {
    var rows: [FlowTranscriptRow] = []
    if input.hasMoreHistory { rows.append(.loadEarlier) }
    if let neutral = input.neutral, hasEarlierMessages(neutral) { rows.append(.earlierMessages) }
    if input.showsMealQuestionOrigins { rows.append(.mealQuestionOrigins) }

    // History, oldest first. Extra workouts of one message go under it (W10).
    let grouping = ConversationJournalActivityGrouping.group(
      input.history.map {
        .init(eventID: $0.eventID, isMessage: $0.isMessage, intakeID: $0.intakeID, group: $0.group)
      },
      hasMore: input.hasMoreHistory)
    let grouped = Set(grouping.shown)
    let shown = input.history.reversed().filter { !$0.hidden && grouped.contains($0.eventID) }
    let openingAnchor = input.dailyOpeningDate.flatMap { date in
      shown.first { $0.civilDate == date }?.eventID
    }
    for entry in shown {
      if entry.eventID == openingAnchor { rows.append(.dailyOpening) }
      rows.append(.history(eventID: entry.eventID, extras: grouping.extras[entry.eventID] ?? []))
    }
    if input.dailyOpeningDate != nil, openingAnchor == nil { rows.append(.dailyOpening) }
    rows += input.journal.reversed().map { .journal(eventID: $0) }
    rows += input.threads.reversed().map { .thread(eventID: $0) }
    if input.showsHistoryRecovery { rows.append(.historyRecovery) }

    // What happened in this session, then what is still waiting.
    rows += input.saved.map { .saved(commandID: $0) }
    if var neutral = input.neutral {
      neutral.includesEarlierMessages = false
      rows += neutralRows(neutral).map { .neutral($0) }
    }
    rows += input.pending.map { .pending(commandID: $0) }
    rows += input.held.map { .held(commandID: $0) }
    rows += (0..<max(0, input.queuedOffline)).map { .queuedOffline(index: $0) }
    if let date = input.proteinAchievementDate { rows.append(.proteinAchievement(localDate: date)) }

    // The open question and the answers kept, next to the composer.
    if input.showsReplyStatus { rows.append(.replyStatus) }
    if let meal = input.linkedMeal { rows.append(.linkedMeal(parent: meal.parent, reply: meal.reply)) }
    if let next = input.nextQuestion {
      rows.append(.nextQuestion(parent: next.parent, reply: next.reply))
    }
    if input.showsEditorStatus { rows.append(.editorStatus) }
    if input.showsTerminalQuestion { rows.append(.terminalQuestion) }
    if input.isWorking { rows.append(.working) }
    if input.hasFailure { rows.append(.failure) }

    if showsEmptyState(rows, input: input) { rows.append(.empty) }
    return unique(rows)
  }

  /// The invitation with suggestions: only when nothing was said yet, the
  /// history is read to its end and nothing is failing or loading.
  static func showsEmptyState(_ rows: [FlowTranscriptRow], input: Input) -> Bool {
    guard !input.isLoadingHistory, !input.hasMoreHistory, !input.hasFailure,
      !input.showsHistoryRecovery, !input.isWorking
    else { return false }
    return !rows.contains { row in
      switch row {
      // The earlier-questions reader draws nothing until it finds one.
      case .dailyOpening, .loadEarlier, .proteinAchievement, .mealQuestionOrigins: false
      default: true
      }
    }
  }

  /// The neutral composer's messages, with the rules its list always had.
  static func neutralRows(_ input: NeutralInput) -> [FlowTranscriptNeutralRow] {
    var rows: [FlowTranscriptNeutralRow] = []
    rows += input.saved.filter {
      !input.historicalMealIDs.contains($0.childID)
        && !input.historicalSavedIntakeIDs.contains($0.intakeID)
    }.map { .saved(intakeID: $0.intakeID) }
    rows += input.terminal.filter {
      FlowTranscriptPositioning.canAppendTerminal(
        admittedAt: $0.admittedAt, oldestVisibleAt: input.oldestVisibleHistoryAt)
        && (!input.historicalTerminalIntakeIDs.contains($0.intakeID)
          || ($0.hasMealQuestion && !input.historicalQuestionIntakeIDs.contains($0.intakeID))
          || $0.hasTurnActions)
    }.map {
      .terminal(
        intakeID: $0.intakeID, historical: input.historicalTerminalIntakeIDs.contains($0.intakeID))
    }
    if input.includesEarlierMessages && hasEarlierMessages(input) { rows.append(.earlierMessages) }
    let pendingIDs = Set(input.pending.map(\.intakeID))
    let savedIDs = Set(input.saved.map(\.intakeID))
    let terminalIDs = Set(input.terminal.map(\.intakeID))
    rows += input.pending.filter {
      !belongsWithHistoricalMessage($0, input) && !isEarlierMessage($0, input)
        && ($0.hold != .notRecorded || !input.historicalQuestionIntakeIDs.contains($0.intakeID))
    }.map { .pending(intakeID: $0.intakeID) }
    if let id = input.workingAttachmentID, !pendingIDs.contains(id), !savedIDs.contains(id),
      !input.historicalOriginalIntakeIDs.contains(id)
    {
      rows.append(.sendingAttachment(intakeID: id))
    }
    if let id = input.sendingTextID, !pendingIDs.contains(id), !savedIDs.contains(id),
      !terminalIDs.contains(id), !input.historicalOriginalIntakeIDs.contains(id)
    {
      rows.append(.sendingText(intakeID: id))
    }
    if input.hasHeld { rows.append(.heldNotice) }
    if input.hasOfflineQueued { rows.append(.offlineNotice) }
    if input.hasFailure { rows.append(.failure) }
    if input.isResponding { rows.append(.stage) }
    return rows
  }

  /// The pending message that is drawn inside its history event.
  static func pendingInHistory(intakeID: UUID?, _ input: NeutralInput) -> UUID? {
    guard let intakeID, input.historicalPendingEpochs[intakeID] != nil else { return nil }
    return input.pending.first {
      $0.intakeID == intakeID && belongsWithHistoricalMessage($0, input)
    }?.intakeID
  }

  static func hasEarlierMessages(_ input: NeutralInput) -> Bool {
    input.pending.contains { isEarlierMessage($0, input) }
  }

  static func earlierMessages(_ input: NeutralInput) -> [UUID] {
    input.pending.filter { isEarlierMessage($0, input) }.map(\.intakeID)
  }

  static func belongsWithHistoricalMessage(_ row: NeutralPending, _ input: NeutralInput) -> Bool {
    row.state != .queued && row.hold != .notRecorded
      && input.historicalPendingEpochs[row.intakeID] == row.epoch
  }

  static func isRestoredQuestion(_ row: NeutralPending, _ input: NeutralInput) -> Bool {
    row.hold == .notRecorded && !input.historicalQuestionIntakeIDs.contains(row.intakeID)
      && !row.isResponding && !row.hasState
  }

  static func isEarlierMessage(_ row: NeutralPending, _ input: NeutralInput) -> Bool {
    if isRestoredQuestion(row, input) { return true }
    guard row.hold != .notRecorded, !belongsWithHistoricalMessage(row, input),
      !row.isLatestSubmitted
    else { return false }
    // Restored attachments can be queued before an intake is admitted. Keep
    // them with the earlier messages so they do not appear after new
    // replies. Unsent text stays visible.
    if row.state == .queued && row.isText { return false }
    return true
  }

  /// Unique identifiers for the lazy list (a repeated anchor gets a suffix).
  static func unique(_ rows: [FlowTranscriptRow]) -> [FlowTranscriptItem] {
    var seen: [String: Int] = [:]
    return rows.map { row in
      let base = row.id
      let count = seen[base, default: 0]
      seen[base] = count + 1
      return .init(id: count == 0 ? base : "\(base)#\(count)", row: row)
    }
  }
}
