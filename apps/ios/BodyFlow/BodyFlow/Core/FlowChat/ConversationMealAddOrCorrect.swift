import Foundation

/// C4 — "Adiciono ou corrijo?" (P07-092, 18/05). Twin of
/// `mealAddOrCorrectQuestion` in packages/agent/src/meal-add-or-correct.ts,
/// locked by the same cases as its golden
/// (`audit-12-09-meal-add-or-correct.test.ts`).
///
/// It asks only when the SAME meal (café, almoço, lanche, jantar, ceia) was
/// registered a little while ago (up to 2 hours before). Older items, another
/// meal, no meal type or "outro" never count, and more than 30 items never ask.
///
/// The app records on send (there is no confirm step), so the app asks AFTER
/// the new registration is saved: "Somar" keeps both, "Era correção" removes
/// the earlier items through the deletion paths the app already has. This
/// function only decides the question; it never writes.
enum ConversationMealAddOrCorrect {
  enum MealType: String, CaseIterable, Sendable {
    case cafe, almoco, lanche, jantar, ceia
  }
  struct Item: Equatable, Sendable {
    let id: String
    let foodName: String
    let mealType: String?
    /// ISO 8601 with offset ("2026-05-18T12:15:00-03:00" or "...Z").
    let loggedAt: String
  }
  struct Question: Equatable, Sendable {
    let mealType: MealType
    let text: String
    let addLabel: String
    let correctLabel: String
    /// What "Corrigir" removes, in the order of the input.
    let correctRemoves: [String]
    let earlierNames: [String]
  }

  static let window: TimeInterval = 2 * 60 * 60
  static let maxRemoved = 30

  private static let labels: [MealType: (pt: String, en: String, feminine: Bool)] = [
    .cafe: ("café da manhã", "breakfast", false),
    .almoco: ("almoço", "lunch", false),
    .lanche: ("lanche", "snack", false),
    .jantar: ("jantar", "dinner", false),
    .ceia: ("ceia", "late snack", true),
  ]

  static func question(
    todayItems: [Item], draftMealType: String?, now: Date, english: Bool = false
  ) -> Question? {
    guard let raw = draftMealType, let type = MealType(rawValue: raw),
      let label = labels[type]
    else { return nil }
    let at = now.timeIntervalSince1970
    guard at.isFinite else { return nil }
    let earlier = todayItems.filter { item in
      guard item.mealType == raw, let logged = instant(item.loggedAt) else { return false }
      return logged <= at && at - logged <= window
    }
    guard !earlier.isEmpty, earlier.count <= maxRemoved else { return nil }
    var seen = Set<String>()
    let names = earlier.map { $0.foodName.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
    guard !names.isEmpty else { return nil }
    let removes = earlier.map(\.id)
    if english {
      let meal = label.en
      let list = list(names, conjunction: "and")
      return .init(
        mealType: type,
        text: "You logged a \(meal) a little while ago (\(list)). Is this one more \(meal), or does it correct what I logged? Correct removes \(list) and keeps only this one.",
        addLabel: "Add", correctLabel: "Correct", correctRemoves: removes, earlierNames: names)
    }
    let meal = label.pt
    let one = label.feminine ? "uma" : "um"
    let that = label.feminine ? "a" : "o"
    let list = list(names, conjunction: "e")
    return .init(
      mealType: type,
      text: "Você já registrou \(one) \(meal) há pouco (\(list)). Este é mais \(one) \(meal) ou corrige \(that) que registrei antes? Corrigir apaga \(list) e fica só este.",
      addLabel: "Adicionar", correctLabel: "Corrigir", correctRemoves: removes, earlierNames: names)
  }

  private static func list(_ names: [String], conjunction: String) -> String {
    guard names.count > 1, let last = names.last else { return names.first ?? "" }
    return names.dropLast().joined(separator: ", ") + " \(conjunction) " + last
  }

  /// `Date.parse` of the server: an ISO instant with an offset or `Z`, with
  /// or without fractional seconds. Anything else is not a time.
  static func instant(_ value: String) -> TimeInterval? {
    guard let instant = ConversationProtocolInstant(value) else { return nil }
    return TimeInterval(instant.seconds) + TimeInterval(instant.nanos) / 1_000_000_000
  }
}

/// How the app asks C4: it records on send, so the question comes AFTER the
/// new registration is saved and looks at the earlier registrations of the
/// same day the conversation already knows. "Somar" keeps both (nothing is
/// written); "Era correção" removes the earlier items through a deletion
/// path the app already has, always with the person's confirmation:
///
/// - `.undo`: every earlier registration involved can leave whole through the
///   conversation (never edited, open day, editor free; since 10/12 also
///   after the five minutes of "Desfazer registro", with the add-or-correct
///   reason) and all of its items are the ones to remove. They leave one at
///   a time, in this order;
/// - `.openLog`: otherwise (an edited registration, or one mixing another
///   meal) the Registro screen of the first item opens instead.
extension ConversationMealAddOrCorrect {
  struct Earlier: Equatable, Sendable {
    struct Item: Equatable, Sendable {
      let id: UUID
      let foodName: String
      let mealType: String?
    }
    let commandID: UUID
    let localDate: String
    /// When the earlier registration was saved (`committed_at`).
    let committedAt: String
    let dayClosed: Bool
    /// It can leave whole through the conversation (see `.undo`).
    let canCorrect: Bool
    let items: [Item]
  }
  enum Correction: Equatable, Sendable {
    case undo(commandIDs: [UUID])
    case openLog(rowID: String)
  }
  struct Ask: Equatable, Sendable {
    let question: Question
    let correction: Correction
  }

  static func ask(
    mealType: String?, localDate: String, committedAt: String, earlier: [Earlier],
    english: Bool = false
  ) -> Ask? {
    guard let now = instant(committedAt) else { return nil }
    let sameDay = earlier.filter { $0.localDate == localDate && !$0.dayClosed }
    let items = sameDay.flatMap { registration in
      registration.items.map {
        Item(
          id: $0.id.uuidString.lowercased(), foodName: $0.foodName, mealType: $0.mealType,
          loggedAt: registration.committedAt)
      }
    }
    guard
      let question = question(
        todayItems: items, draftMealType: mealType,
        now: Date(timeIntervalSince1970: now), english: english),
      let first = question.correctRemoves.first
    else { return nil }
    let removes = Set(question.correctRemoves)
    let involved = sameDay.filter { registration in
      registration.items.contains { removes.contains($0.id.uuidString.lowercased()) }
    }
    let undoable = !involved.isEmpty && involved.allSatisfy { registration in
      registration.canCorrect
        && registration.items.allSatisfy { removes.contains($0.id.uuidString.lowercased()) }
    }
    return .init(
      question: question,
      correction: undoable ? .undo(commandIDs: involved.map(\.commandID)) : .openLog(rowID: first))
  }
}
