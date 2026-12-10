import Foundation
import Testing

@testable import BodyFlow

/// C4 (paridade com o WhatsApp, W5). The same cases as the server golden
/// audit-12-09-chat-record-correction-proposal.test.ts, so the app picks the
/// same single item the rule names: the 16/07 dinner, "Digo, salame por
/// calabresa" changes only the salame record and keeps its 60 g.
@Suite("Chat correction: swap one food of today (C4)")
struct ConversationChatCorrectionTests {
  static let dinnerCommand = UUID(uuidString: "00000000-0000-4000-8000-0000000000d1")!
  static let lunchCommand = UUID(uuidString: "00000000-0000-4000-8000-0000000000a1")!

  static func item(
    _ id: Int, _ name: String, _ grams: Double?, _ meal: ConversationMealCommand.MealType,
    command: UUID = dinnerCommand
  ) -> ConversationChatCorrection.Candidate {
    .init(
      commandID: command,
      itemID: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", id))!,
      foodName: name, quantityG: grams, mealType: meal)
  }

  static let dinner = [
    item(1, "rap10", 35, .jantar), item(2, "ovo cozido", 100, .jantar),
    item(3, "salame fatiado", 60, .jantar), item(4, "tomate cereja", 40, .jantar),
    item(5, "queijo derretido", 30, .jantar),
  ]
  static let lunch = [
    item(11, "arroz branco", 150, .almoco, command: lunchCommand),
    item(12, "salame", 20, .almoco, command: lunchCommand),
  ]

  static func ask(_ from: String, _ to: String, _ meal: ConversationMealCommand.MealType? = nil)
    -> ConversationCorrectionProposal
  { .init(from: from, to: to, mealType: meal) }

  @Test("Digo, salame por calabresa: only the salame record, same 60 g")
  func salame() {
    let edit = ConversationChatCorrection.edit(Self.dinner, correction: Self.ask("salame", "calabresa"))
    #expect(edit?.itemID == UUID(uuidString: "00000000-0000-4000-8000-000000000003"))
    #expect(edit?.before == "salame fatiado")
    #expect(edit?.to == "calabresa")
    #expect(edit?.quantityG == 60)
  }

  @Test("pepperoni was never in the dinner: no button, only the pencil")
  func pepperoni() {
    #expect(
      ConversationChatCorrection.edit(
        Self.dinner, correction: Self.ask("pepperoni", "calabresa", .jantar)) == nil)
  }

  @Test("Two salame items and no meal named: ambiguous, no button")
  func ambiguous() {
    #expect(
      ConversationChatCorrection.edit(
        Self.lunch + Self.dinner, correction: Self.ask("salame", "calabresa")) == nil)
  }

  @Test("The meal named in the phrase settles it")
  func mealSettles() {
    let edit = ConversationChatCorrection.edit(
      Self.lunch + Self.dinner, correction: Self.ask("salame", "calabresa", .jantar))
    #expect(edit?.commandID == Self.dinnerCommand)
    #expect(edit?.before == "salame fatiado")
  }

  @Test("An item shown only in units gets no button")
  func noGrams() {
    #expect(
      ConversationChatCorrection.edit(
        [Self.item(21, "salame", nil, .jantar)], correction: Self.ask("salame", "calabresa")) == nil)
  }

  @Test("queijo does not pick pão de queijo; leite does not pick café com leite")
  func headWord() {
    #expect(
      ConversationChatCorrection.edit(
        [Self.item(31, "pão de queijo", 80, .cafe)], correction: Self.ask("queijo", "ricota")) == nil)
    #expect(
      ConversationChatCorrection.edit(
        [Self.item(32, "café com leite", 200, .cafe)], correction: Self.ask("leite", "suco"))
        == nil)
  }

  @Test("ovo picks ovos mexidos (plural, accents folded)")
  func plural() {
    let edit = ConversationChatCorrection.edit(
      [Self.item(33, "ovos mexidos", 100, .cafe)], correction: Self.ask("ovo", "tapioca"))
    #expect(edit?.before == "ovos mexidos")
    // Same as the server: accents folded, a final "s" dropped from long words.
    #expect(ConversationChatCorrection.words("Pão Francês") == ["pao", "france"])
  }

  // MARK: - Turn reply v2/v3 (negotiated headers)

  static func decoder(drafts: Bool, corrections: Bool) -> JSONDecoder {
    let decoder = JSONDecoder()
    ConversationTurnReplySelection.configure(
      decoder, requested: true, echo: "1", drafts: drafts ? "1" : nil,
      corrections: corrections ? "1" : nil)
    return decoder
  }

  struct Probe: Decodable {
    let reply: ConversationTurnReply
    init(from decoder: any Decoder) throws {
      reply = try ConversationTurnReplySelection.reply(
        ConversationMealEditJSON(from: decoder), decoder: decoder)
    }
  }

  static let correctionText =
    "Isso parece uma correção de algo que já registrei, então não somei nada ao seu dia."
  static func v3(_ correction: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
      "schema": "conversation.turn-reply.v3", "text": correctionText, "draft": NSNull(),
      "correction": correction,
    ])
  }

  @Test("v3 carries the swap; v2 the plan suggestion")
  func decodesReplies() throws {
    let swap: [String: Any] = [
      "schema": "conversation.correction-proposal.v1", "kind": "replace", "from": "salame",
      "to": "calabresa", "meal_type": "jantar",
    ]
    let probe = try Self.decoder(drafts: true, corrections: true).decode(
      Probe.self, from: Self.v3(swap))
    #expect(probe.reply.correction == .init(from: "salame", to: "calabresa", mealType: .jantar))
    #expect(probe.reply.draft == nil)

    let v2 = try JSONSerialization.data(withJSONObject: [
      "schema": "conversation.turn-reply.v2", "text": "Montei uma sugestão de treino.",
      "draft": ["id": "3cc9561c-43c4-4250-a065-be0d5af2a640", "domain": "training"],
    ])
    let draft = try Self.decoder(drafts: true, corrections: false).decode(Probe.self, from: v2)
    #expect(draft.reply.draft?.domain == .training)
    #expect(draft.reply.draft?.id == "3cc9561c-43c4-4250-a065-be0d5af2a640")
  }

  @Test("Without the echoed header each newer reply is refused")
  func needsHeaders() throws {
    let data = try Self.v3(NSNull())
    #expect(throws: (any Error).self) {
      try Self.decoder(drafts: true, corrections: false).decode(Probe.self, from: data)
    }
    #expect(throws: (any Error).self) {
      try Self.decoder(drafts: false, corrections: true).decode(Probe.self, from: data)
    }
    #expect(try Self.decoder(drafts: true, corrections: true).decode(Probe.self, from: data)
      .reply.correction == nil)
  }

  @Test(
    "Malformed swaps are refused",
    arguments: ["kind", "schema", "meal", "outro", "long", "extra"])
  func malformed(_ attack: String) throws {
    var swap: [String: Any] = [
      "schema": "conversation.correction-proposal.v1", "kind": "replace", "from": "salame",
      "to": "calabresa", "meal_type": NSNull(),
    ]
    switch attack {
    case "kind": swap["kind"] = "remove"
    case "schema": swap["schema"] = "conversation.correction-proposal.v2"
    case "meal": swap["meal_type"] = "brunch"
    case "outro": swap["meal_type"] = "outro"
    case "long": swap["to"] = String(repeating: "a", count: 61)
    default: swap["record_id"] = "00000000-0000-4000-8000-000000000003"
    }
    let data = try Self.v3(swap)
    #expect(throws: (any Error).self) {
      try Self.decoder(drafts: true, corrections: true).decode(Probe.self, from: data)
    }
  }
}
