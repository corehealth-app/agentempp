import Foundation
import Testing

@testable import BodyFlow

/// C1 (paridade com o WhatsApp): the registration as three Flow bubbles.
/// Each v2 fixture becomes the v3 the server builds from the same receipt:
/// same original, policy and provenance; three sections with facts.
@Suite("Negotiated historical feedback v3 (three Flow bubbles)", .serialized)
struct ConversationFeedbackPresentationV3Tests {
  static let recordText = "Registrei seu almoço:\nArroz branco, 100 g: 128 kcal · P 2,5 g · C 28 g · G 0,2 g\nTotal da refeição: 128 kcal · P 2,5 g · C 28 g · G 0,2 g"
  static let dayText = "Seu dia hoje:\nConsumido 1.407 de 1.843 kcal (76%)\nRestam 436 kcal para a meta, só alimentação"
  static let educationText = "O arroz trouxe energia rápida para a tarde."

  static func decoder(_ selection: ConversationFeedbackPresentationSelection?) -> JSONDecoder {
    ConversationFeedbackPresentationSelection.decoder(selection: selection)
  }

  /// The v3 body for one v2 fixture, as `conversationFeedbackPresentationV3` builds it.
  static func v3(_ v2: [String: Any]) throws -> [String: Any] {
    var raw = v2
    let recorded = try #require(raw.removeValue(forKey: "recorded") as? [String: Any])
    raw["schema"] = "conversation.feedback-presentation.v3"
    raw["format"] = "bubbles"
    raw["viewer_date"] = (raw["original"] as? [String: Any])?["local_date"]
    let facts: [String: Any]
    if recorded["kind"] as? String == "workout" {
      facts = [
        "kind": "workout", "workout_type": recorded["workout_type"] ?? NSNull(),
        "duration_min": recorded["duration_min"] ?? NSNull(),
        "intensity": recorded["intensity"] ?? NSNull(),
        "estimated_kcal": recorded["estimated_kcal"] ?? NSNull(),
      ]
    } else {
      let items = try #require(recorded["items"] as? [[String: Any]])
      facts = [
        "kind": "meal", "meal_kind": recorded["meal_kind"] ?? "outro",
        "items": items.map { item in
          [
            "name": item["food_name"] ?? "", "quantity": item["quantity"] ?? [:],
            "kcal": item["kcal"] ?? 0, "protein_g": item["protein_g"] ?? 0,
            "carbs_g": item["carbs_g"] ?? 0, "fat_g": item["fat_g"] ?? 0,
            "nutrition_source": item["nutrition_source"] ?? "",
          ] as [String: Any]
        },
        "totals": recorded["totals"] ?? [:], "review": [String](),
      ]
    }
    raw["sections"] = [
      ["key": "record", "text": recordText, "facts": facts],
      ["key": "day", "text": dayText, "facts": ["day": NSNull(), "block": ["status": "hidden"]]],
      ["key": "education", "text": educationText, "facts": ["status": "available"]],
    ]
    return raw
  }

  func rows() throws -> [[String: Any]] {
    try ConversationFeedbackPresentationV2Tests().fixtures().map {
      try Self.v3(try #require($0["expected"] as? [String: Any]))
    }
  }

  @Test("The selected family shows every fixture as three verbatim bubbles")
  func decodesThreeBubbles() throws {
    for row in try rows() {
      let value = try Self.decoder(.v3).decode(
        ConversationFeedbackPresentationSnapshot.self,
        from: JSONSerialization.data(withJSONObject: row))
      guard case .bubbles(let record, let bubbles) = value.content else {
        Issue.record("Expected the three bubbles")
        continue
      }
      #expect(bubbles.map(\.key) == [.record, .day, .education])
      #expect(bubbles[0].text.utf16.elementsEqual(Self.recordText.utf16))
      #expect(bubbles[2].text == Self.educationText)
      switch record {
      case .meal: #expect(value.original.kind == "meal")
      case .workout: #expect(value.original.kind == "workout")
      }
    }
  }

  @Test("v3 needs its own negotiated selection")
  func selectionIsExplicit() throws {
    let data = try JSONSerialization.data(withJSONObject: rows()[0])
    for selection in [nil, ConversationFeedbackPresentationSelection.v2] {
      #expect(throws: (any Error).self) {
        try Self.decoder(selection).decode(ConversationFeedbackPresentationSnapshot.self, from: data)
      }
    }
    #expect(ConversationFeedbackPresentationSelection.negotiated(request: .v3, echo: "3") == .v3)
    // A server without the bubbles answers "3" with "2": the app reads v2.
    #expect(ConversationFeedbackPresentationSelection.negotiated(request: .v3, echo: "2") == .v2)
    #expect(ConversationFeedbackPresentationSelection.negotiated(request: .v3, echo: "1") == nil)
    #expect(ConversationFeedbackPresentationSelection.negotiated(request: .v2, echo: "3") == nil)
    #expect(ConversationFeedbackPresentationSelection.negotiated(request: .v3, echo: nil) == nil)
    // The journal answers v3 without an echo and decodes it by its schema.
    let direct = try JSONDecoder().decode(ConversationFeedbackPresentationV3Snapshot.self, from: data)
    #expect(direct.bubbles.count == 3)
  }

  @Test(
    "Every object and section boundary is closed",
    arguments: [
      "extra-body", "format", "order", "section-extra", "section-empty", "missing-facts",
      "kind-mismatch", "no-items", "viewer-date",
    ])
  func malformedIsRefused(_ attack: String) throws {
    var raw = try rows()[0]
    var sections = raw["sections"] as! [[String: Any]]
    switch attack {
    case "extra-body": raw["recorded"] = [:]
    case "format": raw["format"] = "sections"
    case "order": sections.swapAt(0, 1)
    case "section-extra": sections[1]["note"] = "x"
    case "section-empty": sections[2]["text"] = "  "
    case "missing-facts": sections[2].removeValue(forKey: "facts")
    case "kind-mismatch":
      var original = raw["original"] as! [String: Any]
      original["kind"] = (original["kind"] as? String) == "meal" ? "workout" : "meal"
      raw["original"] = original
    case "no-items":
      var facts = sections[0]["facts"] as! [String: Any]
      facts["kind"] = "meal"
      facts["meal_kind"] = "almoco"
      facts["items"] = [Any]()
      sections[0]["facts"] = facts
    default: raw["viewer_date"] = "2026-13-01"
    }
    raw["sections"] = sections
    let data = try JSONSerialization.data(withJSONObject: raw)
    #expect(throws: (any Error).self) {
      try Self.decoder(.v3).decode(ConversationFeedbackPresentationSnapshot.self, from: data)
    }
  }

  @Test("A meal binding needs the same meal kind and item count")
  func mealBinding() throws {
    let fixtures = try ConversationFeedbackPresentationV2Tests().fixtures()
    let row = try #require(fixtures.first {
      (($0["expected"] as? [String: Any])?["original"] as? [String: Any])?["kind"] as? String == "meal"
    })
    let expected = try #require(row["expected"] as? [String: Any])
    let recorded = try #require(expected["recorded"] as? [String: Any])
    let logIDs = try #require(recorded["items"] as? [[String: Any]]).compactMap { $0["log_id"] as? String }
    let value = try Self.decoder(.v3).decode(
      ConversationFeedbackPresentationSnapshot.self,
      from: JSONSerialization.data(withJSONObject: Self.v3(expected)))
    let scope = ConversationFeedbackPresentationSnapshot.Scope(
      ownerID: "139f0000-0000-4000-8000-0000000000aa", sessionGeneration: 1,
      epoch: value.provenance.epoch)
    func binding(kind: String, logs: [String]) -> ConversationFeedbackPresentationSnapshot.Binding {
      .init(
        scope: scope, commandID: value.provenance.commandID,
        registrationID: value.original.registrationID, localDate: value.original.localDate,
        mealKind: kind, logIDs: logs, admittedAt: value.provenance.observedAt)
    }
    let kind = try #require(recorded["meal_kind"] as? String)
    #expect(value.bound(to: binding(kind: kind, logs: logIDs), current: scope) != nil)
    let other = kind == "jantar" ? "almoco" : "jantar"
    #expect(value.bound(to: binding(kind: other, logs: logIDs), current: scope) == nil)
    #expect(
      value.bound(
        to: binding(kind: kind, logs: logIDs + [UUID().uuidString.lowercased()]), current: scope)
        == nil)
  }

  @Test("The good morning decodes only its own schema")
  func dailyOpening() throws {
    let ok = Data(
      #"{"schema":"conversation.daily-opening.v1","local_date":"2026-12-09","text":"Bom dia! Ontem você fechou com déficit de 542 kcal.","facts":{}}"#
        .utf8)
    let value = try JSONDecoder().decode(FlowDailyOpening.self, from: ok)
    #expect(value.localDate == "2026-12-09")
    #expect(value.text.hasPrefix("Bom dia!"))
    for bad in [
      #"{"schema":"conversation.daily-opening.v2","local_date":"2026-12-09","text":"Oi"}"#,
      #"{"schema":"conversation.daily-opening.v1","local_date":"09/12/2026","text":"Oi"}"#,
      #"{"schema":"conversation.daily-opening.v1","local_date":"2026-12-09","text":"  "}"#,
    ] {
      #expect(throws: (any Error).self) {
        try JSONDecoder().decode(FlowDailyOpening.self, from: Data(bad.utf8))
      }
    }
    #expect(FlowDailyOpening.civilDate(rfc3339: "garbage") == nil)
    let utc = try #require(TimeZone(identifier: "America/Sao_Paulo"))
    let date = try #require(ISO8601DateFormatter().date(from: "2026-12-10T01:30:00Z"))
    #expect(FlowDailyOpening.civilDate(date, timeZone: utc) == "2026-12-09")
  }
}
