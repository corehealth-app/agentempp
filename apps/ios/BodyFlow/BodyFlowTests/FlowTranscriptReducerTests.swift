import Foundation
import Testing

@testable import BodyFlow

/// Entrega 3: the conversation is ONE ordered list. The reducer decides
/// every row and its place; these tests lock the order and that the rules
/// of the old separate lists are kept (nothing twice, nothing lost).
@Suite("One transcript (Entrega 3)")
struct FlowTranscriptReducerTests {
  typealias Reducer = FlowTranscriptReducer
  static let epoch = UUID()

  static func ids(_ input: Reducer.Input) -> [String] { Reducer.rows(input).map(\.id) }

  @Test("oldest at the top: load earlier, history, this session, then the open question")
  func order() {
    let saved = UUID()
    let pending = UUID()
    let input = Reducer.Input(
      hasMoreHistory: true,
      history: [.init(eventID: "new"), .init(eventID: "old")],
      journal: ["j2", "j1"], threads: ["t1"],
      saved: [saved], pending: [pending], queuedOffline: 1,
      showsReplyStatus: true, showsEditorStatus: true, showsTerminalQuestion: true,
      isWorking: true, hasFailure: true)
    #expect(Self.ids(input) == [
      "transcript.load-earlier", "old", "new", "j1", "j2", "t1",
      FlowTranscriptPositioning.localAnchor(.command(saved)),
      "transcript.pending/" + pending.uuidString.lowercased(),
      "transcript.queued-offline/0", "transcript.reply-status", "transcript.editor-status",
      "transcript.terminal-question", "transcript.working", "transcript.failure",
    ])
  }

  @Test("the good morning goes before the first message of its day, or at the end")
  func dailyOpening() {
    var input = Reducer.Input(
      history: [
        .init(eventID: "today", civilDate: "2026-12-09"),
        .init(eventID: "yesterday", civilDate: "2026-12-08"),
      ],
      dailyOpeningDate: "2026-12-09")
    #expect(Self.ids(input) == ["yesterday", "conversation.daily-opening", "today"])
    input.history = [.init(eventID: "yesterday", civilDate: "2026-12-08")]
    #expect(Self.ids(input) == ["yesterday", "conversation.daily-opening"])
  }

  @Test("a pending reply result without a question has no row")
  func hiddenHistory() {
    let input = Reducer.Input(history: [.init(eventID: "a"), .init(eventID: "b", hidden: true)])
    #expect(Self.ids(input) == ["a"])
  }

  @Test("the rows keep the anchors the scroll position already uses")
  func anchors() {
    let parent = UUID()
    let reply = UUID()
    let rows = Reducer.rows(.init(
      linkedMeal: .init(parent: parent, reply: reply), nextQuestion: .init(parent: parent, reply: reply)))
    let anchor = FlowTranscriptPositioning.localAnchor(.reply(parent: parent, reply: reply))
    // Two rows with one anchor: both stay, the second with a suffix.
    #expect(rows.map(\.id) == [anchor, anchor + "#1"])
  }

  @Test("nothing said yet: the invitation, but never while loading, failing or with more history")
  func emptyState() {
    #expect(Self.ids(.init()) == ["transcript.empty"])
    #expect(Self.ids(.init(dailyOpeningDate: "2026-12-09")) == [
      "conversation.daily-opening", "transcript.empty",
    ])
    #expect(Self.ids(.init(showsMealQuestionOrigins: true)).contains("transcript.empty"))
    #expect(!Self.ids(.init(isLoadingHistory: true)).contains("transcript.empty"))
    #expect(!Self.ids(.init(hasFailure: true)).contains("transcript.empty"))
    #expect(!Self.ids(.init(hasMoreHistory: true)).contains("transcript.empty"))
    #expect(!Self.ids(.init(history: [.init(eventID: "a")])).contains("transcript.empty"))
    #expect(!Self.ids(.init(showsHistoryRecovery: true)).contains("transcript.empty"))
  }

  @Test("the protein achievement is a row only when the server says so")
  func achievement() {
    #expect(Self.ids(.init(history: [.init(eventID: "a")], proteinAchievementDate: "2026-12-09"))
      == ["a", "transcript.protein-achievement/2026-12-09"])
    // An achievement alone is not a conversation: the invitation stays.
    #expect(Self.ids(.init(proteinAchievementDate: "2026-12-09")).contains("transcript.empty"))
  }

  // MARK: The neutral messages keep their rules

  @Test("a message the history already shows is not repeated")
  func savedNotRepeated() {
    let shown = UUID()
    let child = UUID()
    let local = UUID()
    let input = Reducer.NeutralInput(
      saved: [.init(intakeID: shown, childID: UUID()), .init(intakeID: local, childID: child)],
      historicalSavedIntakeIDs: [shown])
    #expect(Reducer.neutralRows(input) == [.saved(intakeID: local)])
    var meal = input
    meal.historicalMealIDs = [child]
    #expect(Reducer.neutralRows(meal).isEmpty)
  }

  @Test("the words on the tap disappear once the message is pending, saved or in the history")
  func sendingText() {
    let id = UUID()
    var input = Reducer.NeutralInput(sendingTextID: id)
    #expect(Reducer.neutralRows(input) == [.sendingText(intakeID: id)])
    input.pending = [.init(intakeID: id, epoch: Self.epoch, isLatestSubmitted: true)]
    #expect(Reducer.neutralRows(input) == [.pending(intakeID: id)])
    input.pending = []
    input.historicalOriginalIntakeIDs = [id]
    #expect(Reducer.neutralRows(input).isEmpty)
  }

  @Test("a message unsure of arriving goes with its history event; restored ones fold")
  func pendingPlacement() {
    let inHistory = UUID()
    let restored = UUID()
    let unsent = UUID()
    let input = Reducer.NeutralInput(
      pending: [
        .init(intakeID: inHistory, state: .dispatchedUnknown, epoch: Self.epoch),
        .init(intakeID: restored, state: .dispatchedUnknown, epoch: Self.epoch),
        .init(intakeID: unsent, state: .queued, epoch: Self.epoch, isText: true),
      ],
      historicalPendingEpochs: [inHistory: Self.epoch])
    #expect(Reducer.neutralRows(input) == [.earlierMessages, .pending(intakeID: unsent)])
    #expect(Reducer.pendingInHistory(intakeID: inHistory, input) == inHistory)
    #expect(Reducer.earlierMessages(input) == [restored])
    // In the one transcript the fold is its own row at the top.
    let rows = Reducer.rows(.init(neutral: input))
    #expect(rows.first?.row == .earlierMessages)
    #expect(!rows.contains { $0.row == .neutral(.earlierMessages) })
  }

  @Test("a reply with a swap or a plan suggestion keeps its actions once the history shows it")
  func turnActionsStayAfterHistory() {
    // Simulador 10/12/2026: "Troca o iogurte natural por iogurte grego no
    // almoco" showed "Aplicar" for a few seconds, then the history took the
    // reply and the action was gone.
    let swap = UUID()
    let plain = UUID()
    let input = Reducer.NeutralInput(
      terminal: [.init(intakeID: swap, hasTurnActions: true), .init(intakeID: plain)],
      historicalTerminalIntakeIDs: [swap, plain])
    #expect(Reducer.neutralRows(input) == [.terminal(intakeID: swap, historical: true)])
  }

  @Test("a closed message far older than the visible history is not appended")
  func terminalAfterOldest() {
    let old = UUID()
    let input = Reducer.NeutralInput(
      terminal: [.init(intakeID: old, admittedAt: "2026-12-01T10:00:00Z")],
      oldestVisibleHistoryAt: "2026-12-09T10:00:00Z")
    #expect(Reducer.neutralRows(input).isEmpty)
  }

  @Test("notices, failure and the send step close the neutral rows")
  func notices() {
    let rows = Reducer.neutralRows(.init(
      hasHeld: true, hasOfflineQueued: true, hasFailure: true, isResponding: true))
    #expect(rows == [.heldNotice, .offlineNotice, .failure, .stage])
  }
}

/// The "Hoje" strip shows exactly the server's numbers (docs/CALCULO-MPP.md:
/// food = consumed − target, WITHOUT exercise).
@Suite("Today strip in the conversation (Entrega 3)")
struct FlowTodayStripValuesTests {
  static func snapshot(_ change: (inout [String: Any]) -> Void) throws -> TodaySnapshot {
    let base = try BodyFlowTestFixtures.decodeInconsistentToday().data
    var object = try #require(
      try JSONSerialization.jsonObject(with: JSONEncoder().encode(base)) as? [String: Any])
    change(&object)
    return try JSONDecoder().decode(
      TodaySnapshot.self, from: JSONSerialization.data(withJSONObject: object))
  }

  static func protein(_ status: String, remaining: Double?) -> [String: Any] {
    [
      "consumed_g": 120, "target_g": 150, "remaining_g": remaining.map { $0 as Any } ?? NSNull(),
      "percentage": 80, "status": status,
    ]
  }

  @Test("with a workout the strip still shows the server's food remaining, never more")
  func exerciseDoesNotFreeFood() throws {
    let today = try Self.snapshot {
      $0["remaining_food_kcal"] = 430
      $0["food_excess_kcal"] = 0
      $0["exercise_kcal"] = 600
      $0["protein_status"] = Self.protein("below_target", remaining: 30)
    }
    let values = try #require(FlowTodayStripValues(today))
    #expect(values.calories == .left(430))
    #expect(values.protein == .left(30))
    #expect(!values.proteinTargetReached)
  }

  @Test("over the food target shows the server's excess")
  func excess() throws {
    let today = try Self.snapshot {
      $0["remaining_food_kcal"] = 0
      $0["food_excess_kcal"] = 215
    }
    #expect(FlowTodayStripValues(today)?.calories == .over(215))
  }

  @Test("target_reached is the achievement; any other status is not")
  func achievement() throws {
    let reached = try Self.snapshot { $0["protein_status"] = Self.protein("target_reached", remaining: 0) }
    #expect(FlowTodayStripValues(reached)?.protein == .reached)
    #expect(FlowTodayStripValues(reached)?.proteinTargetReached == true)
    let almost = try Self.snapshot { $0["protein_status"] = Self.protein("near_target", remaining: 0) }
    #expect(FlowTodayStripValues(almost)?.proteinTargetReached == false)
  }

  @Test("values the clinical policy hides are not shown")
  func policyHides() throws {
    let today = try Self.snapshot {
      $0["remaining_food_kcal"] = 430
      $0["protein_status"] = Self.protein("target_reached", remaining: 0)
      $0["clinical_policy"] = try? JSONSerialization.jsonObject(
        with: Data(CurrentClinicalPolicyTests.policy.utf8))
    }
    let values = try #require(FlowTodayStripValues(today))
    #expect(values.calories == nil && values.protein == nil && values.isEmpty)
    #expect(!values.proteinTargetReached)
  }

  @Test("a stale day summary still shows; no summary shows nothing")
  func readState() throws {
    let today = try Self.snapshot { $0["remaining_food_kcal"] = 100 }
    #expect(FlowTodayStripValues.state(.offline(previousValue: today)) == today)
    #expect(FlowTodayStripValues.state(.loading) == nil)
    #expect(FlowTodayStripValues(nil) == nil)
  }
}

@Suite("Quick answers to the Flow (Entrega 3)")
struct FlowQuickReplyOptionsTests {
  @Test("which meal: the meals; how much: common amounts of an allowed unit only")
  func options() {
    #expect(FlowQuickReplyOptions.options(kind: "meal_type", unit: "", allowedUnits: [])
      == ConversationMealCommand.MealType.allCases.map { .meal($0) })
    #expect(FlowQuickReplyOptions.options(kind: "quantity", unit: "g", allowedUnits: ["g", "kg"])
      == [50, 100, 150, 200].map { .amount($0, unit: "g") })
    #expect(FlowQuickReplyOptions.options(kind: "quantity", unit: "g", allowedUnits: ["kg"]).isEmpty)
    #expect(FlowQuickReplyOptions.options(kind: "quantity", unit: "kg", allowedUnits: ["kg"]).isEmpty)
    #expect(FlowQuickReplyOptions.options(kind: "food_name", unit: "", allowedUnits: []).isEmpty)
  }
}

/// C4 in the app: after the new registration is saved, which earlier items
/// "Era correção" removes and through which existing path.
@Suite("Add or correct after the save (C4)")
struct ConversationMealAddOrCorrectAskTests {
  typealias Rule = ConversationMealAddOrCorrect
  static let salada = UUID(uuidString: "a1b2c3d4-0000-4000-8000-000000000001")!
  static let tomate = UUID(uuidString: "a1b2c3d4-0000-4000-8000-000000000003")!
  static let earlierCommand = UUID()

  static func earlier(canUndo: Bool, items: [Rule.Earlier.Item]? = nil, at: String = "2026-05-18T12:15:00-03:00")
    -> Rule.Earlier
  {
    .init(
      commandID: earlierCommand, localDate: "2026-05-18", committedAt: at, dayClosed: false,
      canCorrect: canUndo,
      items: items ?? [.init(id: salada, foodName: "salada", mealType: "almoco")])
  }

  @Test("the real lunch at 12h37 after the salada: undo the salada's registration")
  func undoTheEarlierRegistration() throws {
    let ask = try #require(Rule.ask(
      mealType: "almoco", localDate: "2026-05-18", committedAt: "2026-05-18T12:37:00-03:00",
      earlier: [Self.earlier(canUndo: true)]))
    #expect(ask.question.earlierNames == ["salada"])
    #expect(ask.correction == .undo(commandIDs: [Self.earlierCommand]))
  }

  @Test("an edited earlier registration is never removed whole: the Registro screen opens")
  func openTheLog() {
    let ask = Rule.ask(
      mealType: "almoco", localDate: "2026-05-18", committedAt: "2026-05-18T12:37:00-03:00",
      earlier: [Self.earlier(canUndo: false)])
    #expect(ask?.correction == .openLog(rowID: Self.salada.uuidString.lowercased()))
  }

  @Test("10/12: two earlier registrations both leave, one after the other, in order")
  func twoRegistrations() {
    let secondID = UUID()
    let second = Rule.Earlier(
      commandID: secondID, localDate: "2026-05-18", committedAt: "2026-05-18T12:20:00-03:00",
      dayClosed: false, canCorrect: true,
      items: [.init(id: Self.tomate, foodName: "tomate", mealType: "almoco")])
    let ask = Rule.ask(
      mealType: "almoco", localDate: "2026-05-18", committedAt: "2026-05-18T12:37:00-03:00",
      earlier: [Self.earlier(canUndo: true), second])
    #expect(ask?.question.correctRemoves.count == 2)
    #expect(ask?.correction == .undo(commandIDs: [Self.earlierCommand, secondID]))
    let edited = Rule.Earlier(
      commandID: secondID, localDate: second.localDate, committedAt: second.committedAt,
      dayClosed: false, canCorrect: false, items: second.items)
    #expect(Rule.ask(
      mealType: "almoco", localDate: "2026-05-18", committedAt: "2026-05-18T12:37:00-03:00",
      earlier: [Self.earlier(canUndo: true), edited])?.correction
      == .openLog(rowID: Self.salada.uuidString.lowercased()))
  }

  @Test("an earlier registration with an item of another meal is never undone whole")
  func mixedRegistration() {
    let ask = Rule.ask(
      mealType: "almoco", localDate: "2026-05-18", committedAt: "2026-05-18T12:37:00-03:00",
      earlier: [Self.earlier(canUndo: true, items: [
        .init(id: Self.salada, foodName: "salada", mealType: "almoco"),
        .init(id: Self.tomate, foodName: "café", mealType: "cafe"),
      ])])
    #expect(ask?.question.correctRemoves == [Self.salada.uuidString.lowercased()])
    #expect(ask?.correction == .openLog(rowID: Self.salada.uuidString.lowercased()))
  }

  @Test("another day, a closed day or out of the window: no question")
  func noQuestion() {
    #expect(Rule.ask(
      mealType: "almoco", localDate: "2026-05-19", committedAt: "2026-05-18T12:37:00-03:00",
      earlier: [Self.earlier(canUndo: true)]) == nil)
    #expect(Rule.ask(
      mealType: "almoco", localDate: "2026-05-18", committedAt: "2026-05-18T15:00:00-03:00",
      earlier: [Self.earlier(canUndo: true)]) == nil)
    #expect(Rule.ask(
      mealType: "jantar", localDate: "2026-05-18", committedAt: "2026-05-18T12:37:00-03:00",
      earlier: [Self.earlier(canUndo: true)]) == nil)
  }
}
