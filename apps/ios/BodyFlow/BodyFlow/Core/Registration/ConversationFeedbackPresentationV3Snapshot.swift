import Foundation

/// C1 (paridade com o WhatsApp): the same receipt, current clinical mask and
/// provenance as v2, presented as the three Flow bubbles Roberto asked for —
/// what was recorded (items open), the day card and the comment. The server
/// text is shown verbatim; the facts only bind the presentation to the saved
/// record, they never generate numbers here.
struct ConversationFeedbackPresentationV3Snapshot: Decodable, Equatable, Sendable {
  typealias Snapshot = ConversationFeedbackPresentationSnapshot
  static let schema = "conversation.feedback-presentation.v3"

  enum Record: Equatable, Sendable {
    case meal(mealKind: String, itemCount: Int)
    case workout(workoutType: String, durationMin: Double?, intensity: String?, estimatedKcal: Double?)
  }
  struct Bubble: Equatable, Sendable {
    enum Key: String, Sendable, CaseIterable { case record, day, education }
    let key: Key
    let text: String
    /// The comment is still being written after this answer; `text` is then
    /// the reviewed one, for when it never arrives. Always false elsewhere.
    var isPending = false
  }

  let original: Snapshot.Original
  let currentPolicy: Snapshot.Policy
  let provenance: Snapshot.Provenance
  let viewerDate: String
  let record: Record
  let bubbles: [Bubble]

  static func == (a: Self, b: Self) -> Bool {
    a.original == b.original && a.currentPolicy == b.currentPolicy && a.provenance == b.provenance
      && a.viewerDate == b.viewerDate && a.record == b.record && a.bubbles == b.bubbles
  }

  init(from decoder: any Decoder) throws {
    let raw = try PresentationValue(from: decoder)
    _ = try raw.object([
      "schema", "mode", "assistant", "original", "status", "format", "viewer_date",
      "sections", "current_policy", "provenance",
    ])
    try Self.require(JSONEncoder().encode(raw).count <= 200_000)
    try Self.require(raw.member("schema").string() == Self.schema)
    try Self.require(raw.member("mode").string() == "historical")
    try Self.require(raw.member("assistant").string() == "Flow AI")
    try Self.require(raw.member("status").string() == "available")
    try Self.require(raw.member("format").string() == "bubbles")
    (original, currentPolicy, provenance) = try ConversationFeedbackPresentationV2Snapshot.common(raw)
    viewerDate = try raw.member("viewer_date").civilDate()
    let rows = try raw.member("sections").array()
    try Self.require(rows.count == Bubble.Key.allCases.count)
    var record: Record?
    bubbles = try zip(rows, Bubble.Key.allCases).map { row, key in
      _ = try row.object(["key", "text", "facts"])
      try Self.require(row.member("key").string() == key.rawValue)
      let text = try row.member("text").string()
      try Self.require(
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf16.count <= 64_000)
      if key == .record { record = try Self.record(row.member("facts")) }
      return .init(key: key, text: text, isPending: key == .education && Self.isPending(row))
    }
    guard let record else { throw Self.unavailable }
    switch record {
    case .meal: try Self.require(original.kind == "meal")
    case .workout: try Self.require(original.kind == "workout")
    }
    self.record = record
  }

  /// Tolerant on purpose: any other comment facts mean the text is final.
  private static func isPending(_ row: PresentationValue) -> Bool {
    (try? row.member("facts").member("status").string()) == "pending"
  }

  private static func record(_ facts: PresentationValue) throws -> Record {
    switch try facts.member("kind").oneOf(["meal", "workout"]) {
    case "meal":
      let items = try facts.member("items").array()
      try require((1...30).contains(items.count))
      return .meal(
        mealKind: try facts.member("meal_kind").oneOf([
          "cafe", "almoco", "lanche", "jantar", "ceia", "outro",
        ]), itemCount: items.count)
    default:
      return .workout(
        workoutType: try facts.member("workout_type").string(),
        durationMin: try facts.member("duration_min").nullable { try $0.amount() },
        intensity: try facts.member("intensity").nullable { try $0.string() },
        estimatedKcal: try facts.member("estimated_kcal").nullable { try $0.amount() })
    }
  }

  private static let unavailable = DecodingError.dataCorrupted(
    .init(codingPath: [], debugDescription: "Historical feedback presentation unavailable"))
  private static func require(_ value: Bool) throws {
    if !value { throw unavailable }
  }
}
