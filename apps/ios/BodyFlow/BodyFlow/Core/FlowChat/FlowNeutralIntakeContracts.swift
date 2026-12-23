import Foundation

/// Representation negotiation only; it is never an upload or recording grant.
enum ConversationIntakeMediaProvenanceSelection: String, Sendable {
  case v1 = "1"
  static let header = "X-Conversation-Media-Provenance"
  private static let key = CodingUserInfoKey(
    rawValue: "conversation.intake.media-provenance.selection")!
  static func selected(from decoder: any Decoder) -> Self? {
    guard let value = decoder.userInfo[key] as? String else { return nil }
    return Self(rawValue: value)
  }
  static func negotiated(request: Self?, echo: String?) -> Self? {
    request == .v1 && echo == Self.v1.rawValue ? .v1 : nil
  }
  static func configure(_ decoder: JSONDecoder, selection: Self?) {
    decoder.userInfo[key] = selection?.rawValue
  }
}

/// Literal intent only. Choosing a domain and admitting its child are server work.
/// No timestamp, patient identity or clinical fact is generated here.
struct FlowNeutralIntakeInput: Sendable, CustomStringConvertible, CustomReflectable {
  enum Source: Sendable {
    case text(String)
    case media(assetID: UUID, caption: String?)
  }
  let intakeID: UUID
  let source: Source
  let mealTypeHint: ConversationMealCommand.MealType?
  let wireBody: Data
  let inputHash: String
  var idempotencyKey: String { "cintake1:\(intakeID.uuidString.lowercased())" }
  init(intakeID: UUID, source: Source, mealTypeHint: ConversationMealCommand.MealType? = nil) throws
  {
    var o: [String: Any] = [
      "intake_protocol": "conversation.intake.v1", "intake_id": intakeID.uuidString.lowercased(),
    ]
    switch source {
    case .text(let text):
      try neutralRequire(neutralText(text, limit: 2000))
      o["source"] = ["channel": "text", "text": text]
    case .media(let id, let caption):
      var m = [
        "channel": "media", "media_asset_id": id.uuidString.lowercased(),
        "user_action": "report_actual_record",
      ]
      if let caption {
        try neutralRequire(neutralText(caption, limit: 1000))
        m["caption"] = caption
      }
      o["source"] = m
    }
    if let mealTypeHint { o["meal_type_hint"] = mealTypeHint.rawValue }
    self.intakeID = intakeID
    self.source = source
    self.mealTypeHint = mealTypeHint
    wireBody = try JSONSerialization.data(
      withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])
    inputHash = ConversationMealCommand.digest(wireBody)
  }
  init(wireBody: Data) throws {
    try neutralRequire(wireBody.count <= 16_384)
    let raw = try JSONDecoder().decode(ConversationMealEditJSON.self, from: wireBody)
    let o = try neutralObject(
      raw, required: ["intake_protocol", "intake_id", "source"], optional: ["meal_type_hint"])
    try neutralRequire(o.required("intake_protocol").string() == "conversation.intake.v1")
    let id = try o.required("intake_id").uuid()
    let source = try o.required("source")
    let s = try neutralObject(
      source, required: ["channel"], optional: ["text", "media_asset_id", "user_action", "caption"])
    let parsed: Source
    switch try s.required("channel").string() {
    case "text":
      _ = try source.object(["channel", "text"])
      parsed = .text(try s.required("text").string())
    case "media":
      _ = try neutralObject(
        source, required: ["channel", "media_asset_id", "user_action"], optional: ["caption"])
      try neutralRequire(s.required("user_action").string() == "report_actual_record")
      parsed = .media(
        assetID: try s.required("media_asset_id").uuid(),
        caption: try s["caption"].map { try $0.string() })
    default: throw FlowNeutralIntakeInvalid.value
    }
    let hint: ConversationMealCommand.MealType?
    if let value = o["meal_type_hint"] {
      guard let parsed = ConversationMealCommand.MealType(rawValue: try value.string()) else {
        throw FlowNeutralIntakeInvalid.value
      }
      hint = parsed
    } else {
      hint = nil
    }
    try self.init(intakeID: id, source: parsed, mealTypeHint: hint)
  }
  var description: String { "FlowNeutralIntakeInput(redacted)" }
  var customMirror: Mirror { Mirror(self, children: [:], displayStyle: .struct) }
}

/// An original submission ticket, not a session grant or a factual receipt.
struct FlowNeutralIntakeTicket: Sendable, CustomStringConvertible, CustomReflectable {
  let input: FlowNeutralIntakeInput
  let ownerID: UUID
  let epoch: UUID
  let ownerHash: String
  let sessionGeneration: UInt64
  var description: String { "FlowNeutralIntakeTicket(redacted)" }
  var customMirror: Mirror { Mirror(self, children: [:], displayStyle: .struct) }
}

struct FlowNeutralIntakeSessionSnapshot: Decodable, Sendable {
  let authUserID: UUID
  let ownerID: UUID
  let epoch: UUID
  let observedAt: String
  init(from decoder: any Decoder) throws {
    let o = try ConversationMealEditJSON(from: decoder).object([
      "schema", "auth_user_id", "owner_id", "epoch", "observed_at", "intake_protocol",
    ])
    try neutralRequire(
      o.required("schema").string() == "conversation.intake-session.v1"
        && o.required("intake_protocol").string() == "conversation.intake.v1")
    authUserID = try o.required("auth_user_id").uuid()
    ownerID = try o.required("owner_id").uuid()
    epoch = try o.required("epoch").uuid()
    observedAt = try o.required("observed_at").string()
    _ = try neutralInstant(observedAt)
  }
}

struct FlowNeutralIntakeBinding: Sendable, Equatable {
  let ownerID: UUID
  let intakeID: UUID
  let inputHash: String
  let epoch: UUID
  let admittedAt: String
  fileprivate init(_ raw: ConversationMealEditJSON) throws {
    let o = try raw.object(["owner_id", "intake_id", "input_hash", "epoch", "admitted_at"])
    ownerID = try o.required("owner_id").uuid()
    intakeID = try o.required("intake_id").uuid()
    inputHash = try o.required("input_hash").hash()
    epoch = try o.required("epoch").uuid()
    admittedAt = try o.required("admitted_at").string()
    _ = try neutralInstant(admittedAt)
  }
  func matches(_ ticket: FlowNeutralIntakeTicket) -> Bool {
    ownerID == ticket.ownerID && epoch == ticket.epoch && intakeID == ticket.input.intakeID
      && inputHash == ticket.input.inputHash
  }
}
struct FlowNeutralIntakeChild: Sendable {
  enum Kind: String, Sendable {
    case meal = "meal.report"
    case workout = "workout.report"
  }
  let kind: Kind
  let ownerID: UUID
  let commandID: UUID
  let inputHash: String
  let epoch: UUID
  let admittedAt: String
  fileprivate init(
    _ raw: ConversationMealEditJSON, binding: FlowNeutralIntakeBinding, selectedAt: String
  ) throws {
    let o = try raw.object(["kind", "owner_id", "command_id", "input_hash", "epoch", "admitted_at"])
    guard let kind = Kind(rawValue: try o.required("kind").string()) else {
      throw FlowNeutralIntakeInvalid.value
    }
    self.kind = kind
    ownerID = try o.required("owner_id").uuid()
    commandID = try o.required("command_id").uuid()
    inputHash = try o.required("input_hash").hash()
    epoch = try o.required("epoch").uuid()
    admittedAt = try o.required("admitted_at").string()
    try neutralRequire(
      ownerID == binding.ownerID && epoch == binding.epoch && commandID != binding.intakeID)
    try neutralRequire(
      neutralInstant(binding.admittedAt) <= neutralInstant(admittedAt)
        && neutralInstant(admittedAt) <= neutralInstant(selectedAt))
  }
}
struct FlowNeutralIntakeSelection: Sendable {
  let child: FlowNeutralIntakeChild
  let sourceHash: String
  let decisionHash: String
  let selectedAt: String
  let mediaProjection: FlowNeutralIntakeMediaProjection?
  /// W10: one selection, several workout children; this names the first.
  fileprivate init(
    child: FlowNeutralIntakeChild, sourceHash: String, decisionHash: String, selectedAt: String
  ) {
    self.child = child
    self.sourceHash = sourceHash
    self.decisionHash = decisionHash
    self.selectedAt = selectedAt
    mediaProjection = nil
  }
  fileprivate init(
    _ raw: ConversationMealEditJSON, binding: FlowNeutralIntakeBinding, mediaRequired: Bool = false
  ) throws {
    var keys: Set<String> = ["kind", "source_hash", "decision_hash", "selected_at", "command"]
    if mediaRequired { keys.insert("media_projection") }
    let o = try raw.object(keys)
    sourceHash = try o.required("source_hash").hash()
    decisionHash = try o.required("decision_hash").hash()
    selectedAt = try o.required("selected_at").string()
    _ = try neutralInstant(selectedAt)
    child = try .init(o.required("command"), binding: binding, selectedAt: selectedAt)
    try neutralRequire(o.required("kind").string() == child.kind.rawValue)
    mediaProjection =
      try mediaRequired
      ? .init(
        o.required("media_projection"), binding: binding, child: child,
        sourceHash: sourceHash, decisionHash: decisionHash, selectedAt: selectedAt) : nil
  }
}

/// Closed public lineage from the SQL-owned parent selection. No media URL,
/// analysis, transcript or private child command is accepted by this codec.
struct FlowNeutralIntakeMediaProjection: Sendable {
  let assetID: UUID
  fileprivate init(
    _ raw: ConversationMealEditJSON, binding: FlowNeutralIntakeBinding,
    child: FlowNeutralIntakeChild, sourceHash: String, decisionHash: String, selectedAt: String
  ) throws {
    let o = try raw.object(["schema", "origin", "media", "child_input_hash"])
    try neutralRequire(o.required("schema").string() == "conversation.intake-media-projection.v1")
    let origin = try o.required("origin").object([
      "schema", "intake_id", "input_hash", "source_hash", "epoch", "claim_id", "decision_hash",
    ])
    try neutralRequire(
      origin.required("schema").string() == "conversation.intake-media-origin.v1"
        && origin.required("intake_id").uuid() == binding.intakeID
        && origin.required("input_hash").hash() == binding.inputHash
        && origin.required("source_hash").hash() == sourceHash
        && origin.required("epoch").uuid() == binding.epoch
        && origin.required("decision_hash").hash() == decisionHash
        && o.required("child_input_hash").hash() == child.inputHash)
    _ = try origin.required("claim_id").uuid()
    let media = try neutralObject(
      o.required("media"),
      required: ["asset_id", "owner_id", "kind", "processed_at", "updated_at", "processing_hash"],
      optional: ["catalog_version"])
    // Legacy projections omit the tag. The qualified private catalog emits
    // only literal2; this does not admit future catalogs or other extra fields.
    if let catalog = media["catalog_version"] {
      guard case .number(let version) = catalog, version == 2 else {
        throw FlowNeutralIntakeInvalid.value
      }
    }
    assetID = try media.required("asset_id").uuid()
    let kind = try media.required("kind").string()
    try neutralRequire(
      media.required("owner_id").uuid() == binding.ownerID
        && (child.kind == .meal ? ["meal_photo", "audio_note", "conversation_photo"] : ["gym_photo", "audio_note", "conversation_photo"])
          .contains(kind)
    )
    _ = try media.required("processing_hash").hash()
    for key in ["processed_at", "updated_at"] {
      try neutralRequire(neutralInstant(media.required(key).string()) <= neutralInstant(selectedAt))
    }
  }
}

/// A bounded lookup observation, never an original intake/ticket or permission
/// to answer. The genuine current question is fetched separately through T47.
struct FlowMealQuestionOriginsPageSnapshot: Decodable, Sendable {
  enum Source: Equatable, Sendable { case text(String), media(caption: String?) }
  struct Origin: Identifiable, Sendable {
    let intake: FlowNeutralIntakeBinding
    let selection: FlowNeutralIntakeSelection
    let source: Source
    let pin: Data
    var id: UUID { intake.intakeID }
    var eventID: String { "intake/" + id.uuidString.lowercased() }
    fileprivate init(_ raw: ConversationMealEditJSON, owner: UUID, epoch: UUID, observed: String) throws {
      let o = try raw.object(["intake", "selection", "source"])
      intake = try FlowNeutralIntakeBinding(o.required("intake"))
      selection = try FlowNeutralIntakeSelection(o.required("selection"), binding: intake)
      try neutralRequire(intake.ownerID == owner && intake.epoch == epoch && selection.child.kind == .meal)
      for value in [intake.admittedAt, selection.child.admittedAt, selection.selectedAt] {
        _ = try FlowMealQuestionOriginsPageSnapshot.clock(value)
        try neutralRequire(neutralInstant(value) <= neutralInstant(observed))
      }
      let value = try o.required("source")
      switch try value.member("channel").string() {
      case "text":
        let v = try value.object(["channel", "text"])
        let text = try v.required("text").string()
        try neutralRequire(neutralText(text, limit: 2000))
        source = .text(text)
      case "media":
        let v = try value.object(["channel", "caption"])
        let caption = try v.required("caption").optional { try $0.string() }
        if let caption { try neutralRequire(neutralText(caption, limit: 1000)) }
        source = .media(caption: caption)
      default: throw FlowNeutralIntakeInvalid.value
      }
      pin = try raw.data()
    }
  }
  let authUserID: UUID
  let ownerID: UUID
  let epoch: UUID
  let observedAt: String
  let items: [Origin]
  let hasMore: Bool
  let nextCursor: String?
  init(from decoder: any Decoder) throws {
    let raw = try ConversationMealEditJSON(from: decoder)
    try neutralRequire(raw.data().count <= 240_000)
    let o = try raw.object(["schema", "mode", "auth_user_id", "owner_id", "epoch", "observed_at", "items", "has_more", "next_cursor"])
    try neutralRequire(o.required("schema").string() == "conversation.meal-question-origins.v1" && o.required("mode").string() == "lookup_only")
    authUserID = try o.required("auth_user_id").uuid()
    ownerID = try o.required("owner_id").uuid()
    epoch = try o.required("epoch").uuid()
    observedAt = try Self.clock(o.required("observed_at").string())
    let rows = try o.required("items").array()
    try neutralRequire(rows.count <= 25)
    let owner = ownerID, epoch = epoch, observed = observedAt
    items = try rows.map { try Origin($0, owner: owner, epoch: epoch, observed: observed) }
    let ids = Set(items.map(\.id)), children = Set(items.map { $0.selection.child.commandID })
    try neutralRequire(ids.count == items.count && children.count == items.count && ids.isDisjoint(with: children))
    for (newer, older) in zip(items, items.dropFirst()) {
      try neutralRequire(Self.precedes(newer.intake.admittedAt, newer.eventID, older.intake.admittedAt, older.eventID))
    }
    hasMore = try o.required("has_more").bool()
    nextCursor = try o.required("next_cursor").optional { try $0.string() }
    try neutralRequire(hasMore == (nextCursor != nil))
    if let nextCursor {
      let anchor = try Self.cursorAnchor(nextCursor, owner: owner, epoch: epoch)
      try neutralRequire(neutralInstant(anchor.at) <= neutralInstant(observed))
      for row in items {
        try neutralRequire((row.intake.admittedAt == anchor.at && row.eventID == anchor.id)
          || Self.precedes(row.intake.admittedAt, row.eventID, anchor.at, anchor.id))
      }
    }
  }
  func matches(_ context: ConversationCommandContext) -> Bool {
    authUserID == context.authUserID && ownerID == context.ownerID && epoch == context.epoch
  }
  func follows(cursor: String?) throws -> Bool {
    guard let cursor else { return true }
    let anchor = try Self.cursorAnchor(cursor, owner: ownerID, epoch: epoch)
    if let nextCursor {
      let next = try Self.cursorAnchor(nextCursor, owner: ownerID, epoch: epoch)
      guard Self.precedes(anchor.at, anchor.id, next.at, next.id) else { return false }
    }
    return items.allSatisfy { Self.precedes(anchor.at, anchor.id, $0.intake.admittedAt, $0.eventID) }
  }
  static func precedes(_ a: String, _ aID: String, _ b: String, _ bID: String) -> Bool {
    guard let first = ConversationProtocolInstant(a), let second = ConversationProtocolInstant(b) else { return false }
    return first > second || (first == second && bID.utf8.lexicographicallyPrecedes(aID.utf8))
  }
  static func cursorAnchor(_ value: String, owner: UUID, epoch: UUID) throws -> (at: String, id: String) {
    try ConversationJournalV3PageSnapshot.validateCursor(value, ownerID: owner, epoch: epoch)
    let base = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    guard let bytes = Data(base64Encoded: base + String(repeating: "=", count: (4 - base.count % 4) % 4)) else { throw FlowNeutralIntakeInvalid.value }
    let o = try JSONDecoder().decode(ConversationMealEditJSON.self, from: bytes).object(["v", "owner_id", "epoch", "at", "id"])
    let at = try clock(o.required("at").string()), id = try o.required("id").string()
    let uuid = "[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}"
    try neutralRequire(id.range(of: "^(?:(?:intake|workout|command)/" + uuid + "|(?:reply|reply-result|fulfillment|edit)/" + uuid + "/" + uuid + ")$", options: .regularExpression) != nil)
    let canonical = "{\"v\":3,\"owner_id\":\"\(owner.uuidString.lowercased())\",\"epoch\":\"\(epoch.uuidString.lowercased())\",\"at\":\"\(at)\",\"id\":\"\(id)\"}"
    let encoded = Data(canonical.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    try neutralRequire(encoded == value)
    return (at, id)
  }
  private static func clock(_ value: String) throws -> String {
    _ = try neutralInstant(value)
    try neutralRequire(value.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\\.[0-9]{6}Z$", options: .regularExpression) != nil)
    return value
  }
}

/// A matched factual projection. The caller still needs trusted HTTP status,
/// original lease/current grant and local CAS before removing or publishing work.
enum FlowNeutralIntakeFactualAcknowledgement: Sendable {
  case meal(SavedConversationMealCommandResultSnapshot)
  case workout(SavedConversationWorkoutCommandResultSnapshot)
}

/// C4 (paridade com o WhatsApp): "Digo, salame por calabresa" records nothing;
/// the server reads the swap of one food and the app offers it with one tap.
struct ConversationCorrectionProposal: Sendable, Equatable {
  let from: String
  let to: String
  let mealType: ConversationMealCommand.MealType?
}

/// The Flow's reply to a message that recorded nothing, with the plan
/// suggestion it created (v2) and the food swap it read (v3), when the client
/// asked for them and the server echoed each header.
struct ConversationTurnReply: Sendable {
  let text: String
  let draft: FlowTurnDraft?
  let correction: ConversationCorrectionProposal?
}

enum ConversationTurnReplySelection {
  static let header = "X-Conversation-Turns"
  static let draftsHeader = "X-Conversation-Turn-Drafts"
  static let correctionsHeader = "X-Conversation-Turn-Corrections"
  private static let key = CodingUserInfoKey(rawValue: "conversation.turn-reply.v1")!
  private static let draftsKey = CodingUserInfoKey(rawValue: "conversation.turn-reply.v2")!
  private static let correctionsKey = CodingUserInfoKey(rawValue: "conversation.turn-reply.v3")!

  static func configure(
    _ decoder: JSONDecoder, requested: Bool, echo: String?,
    drafts: String? = nil, corrections: String? = nil
  ) {
    guard requested && echo == "1" else { return }
    decoder.userInfo[key] = true
    if drafts == "1" {
      decoder.userInfo[draftsKey] = true
      if corrections == "1" { decoder.userInfo[correctionsKey] = true }
    }
  }

  static func selected(from decoder: any Decoder) -> Bool {
    decoder.userInfo[key] as? Bool == true
  }

  static func reply(_ raw: ConversationMealEditJSON, decoder: any Decoder) throws
    -> ConversationTurnReply
  {
    guard case .object(let o) = raw, let schema = try o["schema"]?.string() else {
      throw FlowNeutralIntakeInvalid.value
    }
    switch schema {
    case "conversation.turn-reply.v1":
      return .init(text: try text(raw), draft: nil, correction: nil)
    case "conversation.turn-reply.v2", "conversation.turn-reply.v3":
      let v3 = schema == "conversation.turn-reply.v3"
      try neutralRequire(
        decoder.userInfo[v3 ? correctionsKey : draftsKey] as? Bool == true)
      let value = try raw.object(
        v3 ? ["schema", "text", "draft", "correction"] : ["schema", "text", "draft"])
      let text = try value.required("text").string()
      try neutralRequire(neutralText(text, limit: 2000))
      return .init(
        text: text, draft: try draft(value.required("draft")),
        correction: v3 ? try correction(value.required("correction")) : nil)
    default:
      throw FlowNeutralIntakeInvalid.value
    }
  }

  private static func draft(_ raw: ConversationMealEditJSON) throws -> FlowTurnDraft? {
    if case .null = raw { return nil }
    let o = try raw.object(["id", "domain"])
    let id = try o.required("id").uuid().uuidString.lowercased()
    guard let domain = PlanDraftDomain(rawValue: try o.required("domain").string()) else {
      throw FlowNeutralIntakeInvalid.value
    }
    return FlowTurnDraft(id: id, domain: domain)
  }

  private static func correction(_ raw: ConversationMealEditJSON) throws
    -> ConversationCorrectionProposal?
  {
    if case .null = raw { return nil }
    let o = try raw.object(["schema", "kind", "from", "to", "meal_type"])
    try neutralRequire(
      o.required("schema").string() == "conversation.correction-proposal.v1"
        && o.required("kind").string() == "replace")
    let from = try o.required("from").string()
    let to = try o.required("to").string()
    try neutralRequire(neutralText(from, limit: 60) && neutralText(to, limit: 60))
    let mealType: ConversationMealCommand.MealType?
    if case .null = try o.required("meal_type") {
      mealType = nil
    } else {
      guard let parsed = ConversationMealCommand.MealType(rawValue: try o.required("meal_type").string()),
        parsed != .outro
      else { throw FlowNeutralIntakeInvalid.value }
      mealType = parsed
    }
    return .init(from: from, to: to, mealType: mealType)
  }

  static func text(_ raw: ConversationMealEditJSON) throws -> String {
    let value = try raw.object(["schema", "text"])
    try neutralRequire(value.required("schema").string() == "conversation.turn-reply.v1")
    let text = try value.required("text").string()
    try neutralRequire(neutralText(text, limit: 2000))
    return text
  }
}

/// W10 (paridade com o WhatsApp): "45 min de musculação e 19 de bicicleta"
/// is one intake with one workout per activity. Selected only when the
/// request asked for it and the server echoed the header.
enum ConversationWorkoutActivitiesSelection {
  static let header = "X-Conversation-Workout-Activities"
  private static let key = CodingUserInfoKey(rawValue: "conversation.intake-result.v3")!

  static func configure(_ decoder: JSONDecoder, requested: Bool, echo: String?) {
    if requested && echo == "1" { decoder.userInfo[key] = true }
  }

  static func selected(from decoder: any Decoder) -> Bool {
    decoder.userInfo[key] as? Bool == true
  }
}

/// What the Flow understood from "bebi 500 ml de água" or "pesei 82,4 hoje".
/// A proposal, never a record: the server saved nothing. The person saves it
/// through the same native routes the forms use.
struct FlowMeasurementProposal: Sendable, Equatable {
  enum Value: Sendable, Hashable {
    /// Whole milliliters, 1...5000.
    case hydration(milliliters: Int)
    /// Hundredths of a kilogram (82,4 kg = 8240), 20...400 kg.
    case weight(hundredthsKG: Int)

    static let hydrationRange = 1...5_000
    static let weightHundredthsRange = 2_000...40_000

    var isInProposalRange: Bool {
      switch self {
      case .hydration(let ml): Self.hydrationRange.contains(ml)
      case .weight(let hundredths): Self.weightHundredthsRange.contains(hundredths)
      }
    }

    func sameKind(as other: Value) -> Bool {
      switch (self, other) {
      case (.hydration, .hydration), (.weight, .weight): true
      default: false
      }
    }

    /// Stable suffix for an adjusted attempt key: `750ml`, `82.6kg`.
    var keySuffix: String {
      switch self {
      case .hydration(let ml): "\(ml)ml"
      case .weight(let hundredths): Self.decimal(hundredths, separator: ".") + "kg"
      }
    }

    /// pt-BR (`82,4 kg`) or en-US (`82.4 kg`) display, trailing zeros removed.
    func display(english: Bool) -> String {
      switch self {
      case .hydration(let ml): "\(ml) ml"
      case .weight(let hundredths): Self.decimal(hundredths, separator: english ? "." : ",") + " kg"
      }
    }

    /// The editable number alone (`500`, `82,4`).
    func fieldText(english: Bool) -> String {
      switch self {
      case .hydration(let ml): String(ml)
      case .weight(let hundredths): Self.decimal(hundredths, separator: english ? "." : ",")
      }
    }

    /// Parses what the person typed for this kind. Accepts `,` or `.` as the
    /// decimal separator for weight (at most 2 places); water is whole ml.
    func parsing(_ input: String) -> Value? {
      let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
      switch self {
      case .hydration:
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }), text.count <= 5,
          let ml = Int(text)
        else { return nil }
        let value = Value.hydration(milliliters: ml)
        return value.isInProposalRange ? value : nil
      case .weight:
        let normalized = text.replacingOccurrences(of: ",", with: ".")
        guard normalized.range(of: "^[0-9]{2,3}(\\.[0-9]{1,2})?$", options: .regularExpression) != nil
        else { return nil }
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard let whole = Int(parts[0]) else { return nil }
        var hundredths = whole * 100
        if parts.count == 2 {
          let fraction = parts[1].count == 1 ? parts[1] + "0" : parts[1]
          guard let cents = Int(fraction) else { return nil }
          hundredths += cents
        }
        let value = Value.weight(hundredthsKG: hundredths)
        return value.isInProposalRange ? value : nil
      }
    }

    private static func decimal(_ hundredths: Int, separator: String) -> String {
      let whole = hundredths / 100, cents = hundredths % 100
      if cents == 0 { return String(whole) }
      if cents % 10 == 0 { return "\(whole)\(separator)\(cents / 10)" }
      return "\(whole)\(separator)" + String(format: "%02d", cents)
    }
  }

  static let schema = "conversation.measurement-proposal.v1"
  static let hydrationReason = "hydration_proposal"
  static let weightReason = "weight_proposal"

  let value: Value
  /// `cmeasure1:<intake_id>`, the key of a save with the proposed value.
  let idempotencyKey: String

  init(value: Value, idempotencyKey: String) {
    self.value = value
    self.idempotencyKey = idempotencyKey
  }

  /// Exact keys, schema, range, reason/kind agreement and the intake's own key.
  init(_ raw: ConversationMealEditJSON, reason: String, intakeID: UUID) throws {
    guard case .object(let fields) = raw, let kind = try fields["kind"]?.string() else {
      throw FlowNeutralIntakeInvalid.value
    }
    let o: [String: ConversationMealEditJSON]
    switch kind {
    case "hydration":
      try neutralRequire(reason == Self.hydrationReason)
      o = try raw.object(["schema", "kind", "amount_ml", "idempotency_key"])
      guard case .number(let ml) = try o.required("amount_ml"), ml.rounded() == ml,
        ml >= 1, ml <= 5_000
      else { throw FlowNeutralIntakeInvalid.value }
      value = .hydration(milliliters: Int(ml))
    case "weight":
      try neutralRequire(reason == Self.weightReason)
      o = try raw.object(["schema", "kind", "weight_kg", "idempotency_key"])
      guard case .number(let kg) = try o.required("weight_kg"), kg >= 20, kg <= 400 else {
        throw FlowNeutralIntakeInvalid.value
      }
      let decimal = try editDecimal(kg)
      try neutralRequire(decimal.exponent >= -2)
      let hundredths = NSDecimalNumber(decimal: decimal * 100).intValue
      try neutralRequire(Decimal(hundredths) == decimal * 100)
      value = .weight(hundredthsKG: hundredths)
    default: throw FlowNeutralIntakeInvalid.value
    }
    try neutralRequire(o.required("schema").string() == Self.schema && value.isInProposalRange)
    idempotencyKey = try o.required("idempotency_key").string()
    try neutralRequire(idempotencyKey == "cmeasure1:" + intakeID.uuidString.lowercased())
  }

  /// The proposal's own key for its value; an adjusted value gets its own key,
  /// so a retry never duplicates and a different value never collides.
  func attemptKey(for value: Value) -> String {
    value == self.value ? idempotencyKey : idempotencyKey + ":" + value.keySuffix
  }
}

struct FlowNeutralIntakeResponseSnapshot: Decodable, Sendable {
  enum Status: String, Sendable {
    case selected, pending, held, absent
    case notRecorded = "not_recorded"
    case clarificationRequired = "clarification_required"
  }
  enum ChildReply: Sendable {
    case meal(ConversationMealCommandReply)
    case workout(ConversationWorkoutCommandReplySnapshot)
  }
  struct Lookup: Sendable {
    let ownerID: UUID
    let intakeID: UUID
    let inputHash: String
    let epoch: UUID
    fileprivate init(_ raw: ConversationMealEditJSON) throws {
      // The driver intentionally projects its public lookup in camelCase.
      let o = try raw.object(["ownerId", "intakeId", "inputHash", "epoch"])
      ownerID = try o.required("ownerId").uuid()
      intakeID = try o.required("intakeId").uuid()
      inputHash = try o.required("inputHash").hash()
      epoch = try o.required("epoch").uuid()
    }
    func matches(_ ticket: FlowNeutralIntakeTicket) -> Bool {
      ownerID == ticket.ownerID && epoch == ticket.epoch && intakeID == ticket.input.intakeID
        && inputHash == ticket.input.inputHash
    }
  }
  struct Question: Sendable {
    let field: String
    let text: String
  }
  let status: Status
  let intake: FlowNeutralIntakeBinding?
  let lookup: Lookup?
  let selection: FlowNeutralIntakeSelection?
  let result: ChildReply?
  let reason: String?
  let question: Question?
  let sourceHash: String?
  let decisionHash: String?
  let turnReply: String?
  /// C4: the plan suggestion and the food swap of this reply, when negotiated.
  let turnDraft: FlowTurnDraft?
  let turnCorrection: ConversationCorrectionProposal?
  /// W10: the other workouts the same message recorded, after the first.
  let extraWorkouts: [SavedConversationWorkoutCommandResultSnapshot]
  /// Proposal only: nothing was saved. The person saves it through the
  /// native hydration or weight route.
  let measurement: FlowMeasurementProposal?
  init(from decoder: any Decoder) throws {
    let raw = try ConversationMealEditJSON(from: decoder)
    let root = try neutralObject(
      raw, required: ["schema", "status"],
      optional: [
        "intake", "lookup", "selection", "result", "results", "reason", "question", "source_hash",
        "decision_hash", "turn_reply", "measurement",
      ])
    let schema = try root.required("schema").string()
    if schema == "conversation.intake-result.v3" {
      try neutralRequire(ConversationWorkoutActivitiesSelection.selected(from: decoder))
      _ = try raw.object(["schema", "status", "intake", "selection", "results"])
      try neutralRequire(try root.required("status").string() == Status.selected.rawValue)
      let binding = try FlowNeutralIntakeBinding(root.required("intake"))
      let s = try root.required("selection").object([
        "kind", "source_hash", "decision_hash", "selected_at",
      ])
      try neutralRequire(try s.required("kind").string() == FlowNeutralIntakeChild.Kind.workout.rawValue)
      let selectedSource = try s.required("source_hash").hash()
      let selectedDecision = try s.required("decision_hash").hash()
      let selectedAt = try s.required("selected_at").string()
      _ = try neutralInstant(selectedAt)
      guard case .array(let rows) = try root.required("results"), (2...4).contains(rows.count) else {
        throw FlowNeutralIntakeInvalid.value
      }
      var children: [(FlowNeutralIntakeChild, ConversationWorkoutCommandReplySnapshot)] = []
      for row in rows {
        let pair = try row.object(["command", "result"])
        let child = try FlowNeutralIntakeChild(
          pair.required("command"), binding: binding, selectedAt: selectedAt)
        try neutralRequire(child.kind == .workout)
        let reply = try pair.required("result").decode(
          ConversationWorkoutCommandReplySnapshot.self, selection: .selected(from: decoder))
        try neutralRequire(
          reply.matches(
            ownerID: child.ownerID, commandID: child.commandID, inputHash: child.inputHash,
            epoch: child.epoch, admittedAt: child.admittedAt))
        children.append((child, reply))
      }
      try neutralRequire(Set(children.map(\.0.commandID)).count == children.count)
      // All saved, or the first one still open: an unsaved activity keeps the
      // whole message waiting, so a retry reads every activity again.
      let open = children.first { if case .saved = $0.1 { false } else { true } }
      let primary = open ?? children[0]
      status = .selected
      intake = binding
      selection = .init(
        child: primary.0, sourceHash: selectedSource, decisionHash: selectedDecision,
        selectedAt: selectedAt)
      result = .workout(primary.1)
      extraWorkouts = open != nil ? [] : children.dropFirst().compactMap {
        if case .saved(let saved) = $0.1 { saved } else { nil }
      }
      lookup = nil
      reason = nil
      question = nil
      sourceHash = nil
      decisionHash = nil
      turnReply = nil
      turnDraft = nil
      turnCorrection = nil
      measurement = nil
      return
    }
    extraWorkouts = []
    let mediaRequired = schema == "conversation.intake-result.v2"
    try neutralRequire(schema == "conversation.intake-result.v1"
      || (mediaRequired && ConversationIntakeMediaProvenanceSelection.selected(from: decoder) == .v1))
    guard let status = Status(rawValue: try root.required("status").string()) else {
      throw FlowNeutralIntakeInvalid.value
    }
    self.status = status
    if let rawReply = root["turn_reply"] {
      try neutralRequire(status == .notRecorded && ConversationTurnReplySelection.selected(from: decoder))
      let reply = try ConversationTurnReplySelection.reply(rawReply, decoder: decoder)
      turnReply = reply.text
      turnDraft = reply.draft
      turnCorrection = reply.correction
    } else {
      turnReply = nil
      turnDraft = nil
      turnCorrection = nil
    }
    // A measurement proposal only ever rides a fixed not-recorded turn reply.
    try neutralRequire(root["measurement"] == nil || (status == .notRecorded && turnReply != nil))
    try neutralRequire(!mediaRequired || status == .selected)
    switch status {
    case .selected:
      _ = try raw.object(["schema", "status", "intake", "selection", "result"])
      let binding = try FlowNeutralIntakeBinding(root.required("intake"))
      let selected = try FlowNeutralIntakeSelection(root.required("selection"), binding: binding, mediaRequired: mediaRequired)
      let payload = try root.required("result")
      let child = selected.child
      switch child.kind {
      case .meal:
        let reply = try payload.decode(
          ConversationMealCommandReply.self, selection: .selected(from: decoder))
        switch reply {
        case .saved(let saved):
          try neutralRequire(
            UUID(uuidString: saved.ownerID) == child.ownerID
              && UUID(uuidString: saved.commandID) == child.commandID
              && saved.inputHash == child.inputHash && UUID(uuidString: saved.epoch) == child.epoch
              && neutralInstant(saved.admittedAt) == neutralInstant(child.admittedAt))
        case .state(let state):
          try neutralRequire(
            state.ownerID == child.ownerID && state.commandID == child.commandID
              && state.inputHash == child.inputHash && state.epoch == child.epoch)
        }
        result = .meal(reply)
      case .workout:
        let reply = try payload.decode(
          ConversationWorkoutCommandReplySnapshot.self, selection: .selected(from: decoder))
        try neutralRequire(
          reply.matches(
            ownerID: child.ownerID, commandID: child.commandID, inputHash: child.inputHash,
            epoch: child.epoch, admittedAt: child.admittedAt))
        result = .workout(reply)
      }
      intake = binding
      selection = selected
      lookup = nil
      reason = nil
      question = nil
      sourceHash = nil
      decisionHash = nil
      measurement = nil
    case .pending, .held:
      _ = try raw.object(["schema", "status", "lookup", "intake", "reason"])
      let id = try Lookup(root.required("lookup"))
      if case .null = try root.required("intake") {
        intake = nil
      } else {
        let b = try FlowNeutralIntakeBinding(root.required("intake"))
        try neutralRequire(
          b.ownerID == id.ownerID && b.intakeID == id.intakeID && b.inputHash == id.inputHash
            && b.epoch == id.epoch)
        intake = b
      }
      lookup = id
      reason = try neutralReason(root.required("reason"))
      selection = nil
      result = nil
      question = nil
      sourceHash = nil
      decisionHash = nil
      measurement = nil
    case .absent:
      _ = try raw.object(["schema", "status", "lookup"])
      lookup = try Lookup(root.required("lookup"))
      intake = nil
      reason = nil
      selection = nil
      result = nil
      question = nil
      sourceHash = nil
      decisionHash = nil
      measurement = nil
    case .notRecorded, .clarificationRequired:
      let keys: Set<String> = ["schema", "status", "intake", "source_hash", "decision_hash", "reason"]
      let measured = root["measurement"] != nil
      _ = try raw.object(
        status == .clarificationRequired ? keys.union(["question"]) :
          turnReply != nil ? keys.union(measured ? ["turn_reply", "measurement"] : ["turn_reply"]) : keys)
      let binding = try FlowNeutralIntakeBinding(root.required("intake"))
      intake = binding
      lookup = nil
      sourceHash = try root.required("source_hash").hash()
      decisionHash = try root.required("decision_hash").hash()
      let decided = try neutralReason(root.required("reason"))
      reason = decided
      measurement = try root["measurement"].map {
        try FlowMeasurementProposal($0, reason: decided, intakeID: binding.intakeID)
      }
      if status == .clarificationRequired {
        let q = try root.required("question").object(["field", "text"])
        let field = try q.required("field").string()
        let text = try q.required("text").string()
        try neutralRequire(
          ["record_kind", "description"].contains(field) && neutralText(text, limit: 300))
        question = .init(field: field, text: text)
      } else {
        question = nil
      }
      selection = nil
      result = nil
    }
  }
  func matches(_ ticket: FlowNeutralIntakeTicket) -> Bool {
    guard intake?.matches(ticket) ?? lookup?.matches(ticket) ?? false else { return false }
    guard status == .selected, let selection else { return true }
    switch ticket.input.source {
    case .text: return selection.mediaProjection == nil
    case .media(let assetID, _): return selection.mediaProjection?.assetID == assetID
    }
  }
  func factualAcknowledgement(for ticket: FlowNeutralIntakeTicket)
    -> FlowNeutralIntakeFactualAcknowledgement?
  {
    guard status == .selected, matches(ticket), selection != nil
    else { return nil }
    switch result {
    case .meal(.saved(let saved)): return .meal(saved)
    case .workout(.saved(let saved)): return .workout(saved)
    default: return nil
    }
  }
}

private func neutralReason(_ raw: ConversationMealEditJSON) throws -> String {
  let reason = try raw.string()
  try neutralRequire(reason.range(of: "^[a-z_]{1,80}$", options: .regularExpression) != nil)
  return reason
}

enum FlowNeutralIntakeInvalid: Error { case value }
func neutralRequire(_ value: Bool) throws { if !value { throw FlowNeutralIntakeInvalid.value } }
func neutralText(_ value: String, limit: Int) -> Bool {
  guard value.utf16.count <= limit,
    !value.unicodeScalars.contains(where: {
      ($0.value < 32 && ![9, 10, 13].contains($0.value)) || $0.value == 127
    })
  else { return false }
  // ECMAScript String.trim whitespace, including BOM. Never trim stored bytes.
  return value.unicodeScalars.contains {
    switch $0.value {
    case 9...13, 32, 160, 5760, 8192...8202, 8232, 8233, 8239, 8287, 12288, 65279: false
    default: true
    }
  }
}
func neutralInstant(_ value: String) throws -> ConversationProtocolInstant {
  guard let instant = ConversationProtocolInstant(value) else {
    throw FlowNeutralIntakeInvalid.value
  }
  return instant
}
func neutralObject(
  _ value: ConversationMealEditJSON, required: Set<String>, optional: Set<String> = []
) throws -> [String: ConversationMealEditJSON] {
  guard case .object(let o) = value, required.isSubset(of: Set(o.keys)),
    Set(o.keys).isSubset(of: required.union(optional))
  else { throw FlowNeutralIntakeInvalid.value }
  return o
}
