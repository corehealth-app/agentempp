#if DEBUG
import CryptoKit
import Foundation

/// Stand-in server for the DEBUG conversation scenarios. It answers at the
/// transport boundary, so the real `FlowConversationModel`, controllers,
/// encrypted outbox and closed decoders all run unchanged. Every payload is a
/// repository fixture rebound to the request it answers; nothing here is a
/// patient's content and nothing of it exists in Release.
actor FlowConversationScenarioServer {
  struct Reply: Sendable {
    let status: Int
    let body: Data
    var headers: [String: String]
  }

  /// The identities of the primary feedback fixture, so its receipt, wrapper
  /// and current group stay internally consistent.
  static let ownerID = "b3b01000-0000-4000-8000-000000006380"
  static let epoch = "c9ceee93-6d6b-4207-8bf9-de9b50ea93d4"
  private static let fixtureCommandID = "b3b01000-0000-4000-8000-000000006703"
  private static let fixtureRegistrationID = "51c2aac6-9761-47f2-a34f-927082cd01b1"
  private static let fixtureLogIDs = [
    "3513c30c-628d-408d-96f2-f4e87ad3993b", "fbfe36ca-6497-4cd7-953a-356f9985f83c",
  ]
  private static let commandInputHash =
    "c7f501894c6384d077b54b7e5a3b52fbb5b1feffab8baf356b6397a9a331eb66"
  private static let base = "/api/mobile/v1/conversation"
  private static let media = "/api/mobile/v1/media"
  static let clarificationQuestion = "O que você já consumiu ou realizou?"
  static let conversationAnswer = "Posso ajudar a conferir o que você registrou hoje."

  private enum Outcome: Equatable {
    case savedMeal, conversation, clarification, pending
    /// A water (ml) or weight (hundredths of kg) proposal; nothing saved.
    case measurement(hydrationML: Int?, weightHundredths: Int?)
  }
  private struct Meal {
    let commandID: String
    let commandAdmitted: String
    let result: [String: Any]
    let record: [String: Any]
    let feedback: [String: Any]
    let group: [String: Any]
  }
  private struct Intake {
    let id: String
    let inputHash: String
    let source: [String: Any]
    let admitted: Date
    var outcome: Outcome
    var meal: Meal?
    var reads = 0
    /// False while the answer to the original send is still on its way.
    var settled = false
  }

  let scenario: FlowConversationScenario
  private let authUserID: String
  private let delay: Duration?
  private var assets: [String: (kind: String, status: String)] = [:]
  private var history: [[String: Any]]
  private var intakes: [String: Intake] = [:]
  private var order: [String] = []
  private var groups: [String: [String: Any]] = [:]
  private var mealSerial = 0
  private var offline = false
  private var lostFirstPost = false
  private(set) var requestLog: [String] = []
  /// Idempotency keys of the native water/weight saves, in arrival order.
  private(set) var measurementKeys: [String] = []
  private var failingMeasurementSaves = false

  /// While true, every water/weight save fails as with no connection.
  func setMeasurementSavesFailing(_ value: Bool) { failingMeasurementSaves = value }

  init(
    scenario: FlowConversationScenario, authUserID: String, delay: Duration? = nil,
    now: Date = .now
  ) async {
    self.scenario = scenario
    self.authUserID = authUserID
    self.delay = delay
    history = []
    if scenario == .historico { history = seedHistory(now: now) }
  }

  /// Everything after this fails as with no connection.
  func setOffline(_ value: Bool) { offline = value }

  func reply(_ request: URLRequest) async throws -> Reply {
    let method = request.httpMethod ?? "GET"
    let path = request.url?.path ?? ""
    requestLog.append("\(method) \(path)")
    if offline { throw URLError(.notConnectedToInternet) }
    let now = Date.now
    switch (method, path) {
    case ("GET", Self.base + "/session"):
      return ok(session(schema: "conversation.session.v1", now: now), request)
    case ("GET", Self.base + "/intakes/session"):
      return ok(session(schema: "conversation.intake-session.v1", now: now), request)
    case ("GET", Self.base + "/journal"):
      guard query(request, "version") == "3" else { return missing() }
      let page = journalPage(now: now)
      // The conversation is on screen from here on: the next request of the
      // offline scenario is the person's own send.
      if scenario == .semInternet { offline = true }
      return ok(page, request)
    case ("GET", Self.base + "/intakes"):
      return ok(
        [
          "schema": "conversation.meal-question-origins.v1", "mode": "lookup_only",
          "auth_user_id": authUserID, "owner_id": Self.ownerID, "epoch": Self.epoch,
          "observed_at": Self.stamp(now), "items": [Any](), "has_more": false,
          "next_cursor": NSNull(),
        ], request)
    case ("POST", "/api/mobile/v1/routine/hydration"), ("POST", "/api/mobile/v1/weight"):
      return try measurementSave(request, path: path, now: now)
    case ("POST", Self.base + "/intakes"):
      // The person's own send never reaches the offline scenario's server.
      if scenario == .semInternet {
        offline = true
        throw URLError(.notConnectedToInternet)
      }
      return try await submit(request, now: now)
    default:
      if path == Self.media || path.hasPrefix(Self.media + "/") {
        return try await mediaReply(method: method, path: path, request)
      }
      if method == "GET", path.hasPrefix(Self.base + "/intakes/") {
        return read(String(path.dropFirst((Self.base + "/intakes/").count)), request, now: now)
      }
      if method == "GET", path.hasPrefix(Self.base + "/meal-commands/"), path.hasSuffix("/meal") {
        let id = String(path.dropFirst((Self.base + "/meal-commands/").count).dropLast(5))
        guard var group = groups[id] else { return missing() }
        group["observed_at"] = Self.stamp(now)
        return ok(group, request)
      }
      return missing()
    }
  }

  // MARK: Media

  /// The asset record of a photo or audio: created, uploaded, processed. The
  /// bytes never come here; the scenario uploader discards them.
  private func mediaReply(method: String, path: String, _ request: URLRequest) async throws
    -> Reply
  {
    func asset(_ id: String, _ value: (kind: String, status: String)) -> [String: Any] {
      [
        "id": id, "kind": value.kind, "status": value.status, "failure_stage": NSNull(),
        "failure_code": NSNull(),
      ]
    }
    if path == Self.media {
      guard method == "POST", let body = request.httpBody,
        let input = try JSONSerialization.jsonObject(with: body) as? [String: Any],
        let kind = input["kind"] as? String, let mime = input["mime_type"] as? String
      else { return missing() }
      let id = String(format: "a55e7000-0000-4000-8000-%012x", assets.count + 1)
      assets[id] = (kind, "pending_upload")
      return ok(
        [
          "asset": asset(id, (kind, "pending_upload")),
          "upload": [
            "signed_url":
              "https://synthetic.invalid/storage/v1/object/upload/sign/bucket/fixture?token=synthetic",
            "method": "PUT", "headers": ["content-type": mime],
            "expires_at": "2030-01-01T00:00:00Z",
          ], "replayed": false,
        ], request)
    }
    let tail = path.dropFirst(Self.media.count + 1).split(separator: "/").map(String.init)
    guard let id = tail.first, var value = assets[id] else { return missing() }
    switch (method, tail.count == 2 ? tail[1] : "") {
    case ("POST", "complete"): value.status = "uploaded"
    case ("POST", "process"):
      // Reading a photo is the slow part of a real send.
      try await Task.sleep(for: .seconds(2))
      value.status = "processed"
    case ("DELETE", ""): value.status = "deleted"
    case ("GET", ""): break
    default: return missing()
    }
    assets[id] = value
    return ok(asset(id, value), request)
  }

  // MARK: Sends

  private func submit(_ request: URLRequest, now: Date) async throws -> Reply {
    guard let body = request.httpBody,
      let input = try JSONSerialization.jsonObject(with: body) as? [String: Any],
      let id = input["intake_id"] as? String, let source = input["source"] as? [String: Any]
    else { throw URLError(.badServerResponse) }
    if intakes[id] == nil {
      let text = (source["text"] as? String) ?? (source["caption"] as? String) ?? ""
      let outcome: Outcome
      switch scenario {
      case .pergunta: outcome = .clarification
      case .pendente: outcome = .pending
      case .conversa: outcome = .conversation
      case .medida: outcome = Self.measurement(text) ?? .conversation
      default:
        outcome =
          text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
          ? .conversation : .savedMeal
      }
      var intake = Intake(
        id: id, inputHash: SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined(),
        source: source, admitted: now, outcome: outcome)
      if outcome == .savedMeal { intake.meal = makeMeal(admitted: now.addingTimeInterval(0.4)) }
      intakes[id] = intake
      order.append(id)
    }
    if let wait = delay ?? (scenario == .enviando ? .seconds(20) : nil) {
      try await Task.sleep(for: wait)
    }
    intakes[id]?.settled = true
    if scenario == .entregaIncerta, !lostFirstPost {
      // The registration happened; only its answer is lost on the way back.
      lostFirstPost = true
      throw URLError(.networkConnectionLost)
    }
    guard let intake = intakes[id] else { throw URLError(.badServerResponse) }
    return response(intake, request)
  }

  private func read(_ id: String, _ request: URLRequest, now: Date) -> Reply {
    guard var intake = intakes[id] else { return missing() }
    intake.reads += 1
    intake.settled = true
    // A waiting intake settles on its third status check.
    if intake.outcome == .pending, intake.reads >= 3 {
      intake.outcome = .savedMeal
      intake.meal = makeMeal(admitted: now)
    }
    intakes[id] = intake
    return response(intake, request)
  }

  private func response(_ intake: Intake, _ request: URLRequest) -> Reply {
    let binding: [String: Any] = [
      "owner_id": Self.ownerID, "intake_id": intake.id, "input_hash": intake.inputHash,
      "epoch": Self.epoch, "admitted_at": Self.stamp(intake.admitted),
    ]
    let hashes: [String: Any] = [
      "source_hash": String(repeating: "a", count: 64),
      "decision_hash": String(repeating: "b", count: 64),
    ]
    switch intake.outcome {
    case .savedMeal:
      guard let meal = intake.meal else { return missing() }
      let child: [String: Any] = [
        "owner_id": Self.ownerID, "command_id": meal.commandID,
        "input_hash": Self.commandInputHash, "epoch": Self.epoch,
        "admitted_at": meal.commandAdmitted, "kind": "meal.report",
      ]
      var selection = hashes
      selection["kind"] = "meal.report"
      selection["selected_at"] = meal.commandAdmitted
      selection["command"] = child
      var schema = "conversation.intake-result.v1"
      // A photo or audio report carries the public lineage of its asset.
      if let assetID = intake.source["media_asset_id"] as? String {
        schema = "conversation.intake-result.v2"
        var origin = hashes
        origin["schema"] = "conversation.intake-media-origin.v1"
        origin["intake_id"] = intake.id
        origin["input_hash"] = intake.inputHash
        origin["epoch"] = Self.epoch
        origin["claim_id"] = "c1a1b000-0000-4000-8000-000000000001"
        let processed = Self.stamp(intake.admitted)
        selection["media_projection"] = [
          "schema": "conversation.intake-media-projection.v1", "origin": origin,
          "child_input_hash": Self.commandInputHash,
          "media": [
            "asset_id": assetID, "owner_id": Self.ownerID,
            "kind": assets[assetID]?.kind ?? "conversation_photo", "processed_at": processed,
            "updated_at": processed, "processing_hash": String(repeating: "e", count: 64),
          ],
        ]
      }
      return ok(
        [
          "schema": schema, "status": "selected", "intake": binding,
          "selection": selection, "result": meal.result,
        ], request)
    case .conversation:
      var packet = hashes
      packet["schema"] = "conversation.intake-result.v1"
      packet["status"] = "not_recorded"
      packet["intake"] = binding
      packet["reason"] = "question"
      packet["turn_reply"] = [
        "schema": "conversation.turn-reply.v1", "text": Self.conversationAnswer,
      ]
      return ok(packet, request)
    case .measurement(let ml, let hundredths):
      var packet = hashes
      packet["schema"] = "conversation.intake-result.v1"
      packet["status"] = "not_recorded"
      packet["intake"] = binding
      packet["reason"] = ml != nil ? "hydration_proposal" : "weight_proposal"
      packet["turn_reply"] = [
        "schema": "conversation.turn-reply.v1",
        "text": Self.measurementReply(hydrationML: ml, weightHundredths: hundredths),
      ]
      var proposal: [String: Any] = [
        "schema": "conversation.measurement-proposal.v1",
        "idempotency_key": "cmeasure1:" + intake.id,
      ]
      if let ml {
        proposal["kind"] = "hydration"
        proposal["amount_ml"] = ml
      } else if let hundredths {
        proposal["kind"] = "weight"
        proposal["weight_kg"] = Double(hundredths) / 100
      }
      packet["measurement"] = proposal
      return ok(packet, request)
    case .clarification:
      var packet = hashes
      packet["schema"] = "conversation.intake-result.v1"
      packet["status"] = "clarification_required"
      packet["intake"] = binding
      packet["reason"] = "not_consumed"
      packet["question"] = ["field": "description", "text": Self.clarificationQuestion]
      return ok(packet, request)
    case .pending:
      return ok(
        [
          "schema": "conversation.intake-result.v1", "status": "pending", "intake": NSNull(),
          "lookup": [
            "ownerId": Self.ownerID, "intakeId": intake.id, "inputHash": intake.inputHash,
            "epoch": Self.epoch,
          ], "reason": "routing_pending",
        ], request, status: 202)
    }
  }

  // MARK: Measurements

  /// A whole water or weight phrase, read as loosely as a stand-in may:
  /// the first number, and "kg"/"pes" for weight, "ml"/"l"/"água" for water.
  private static func measurement(_ text: String) -> Outcome? {
    let lower = text.lowercased()
    guard let range = lower.range(of: "[0-9]+(?:[.,][0-9]{1,2})?", options: .regularExpression),
      let number = Double(lower[range].replacingOccurrences(of: ",", with: "."))
    else { return nil }
    if lower.contains("pes") || lower.contains("kg") {
      return .measurement(hydrationML: nil, weightHundredths: Int((number * 100).rounded()))
    }
    if lower.contains("ml") || lower.contains("água") || lower.contains("agua") {
      let liters = lower.range(of: "[0-9] ?(l|litro)", options: .regularExpression) != nil
      return .measurement(hydrationML: Int((liters ? number * 1000 : number).rounded()), weightHundredths: nil)
    }
    return nil
  }

  private static func measurementReply(hydrationML: Int?, weightHundredths: Int?) -> String {
    if let hydrationML { return "Entendi: \(hydrationML) ml de água. Confira e salve." }
    let value = FlowMeasurementProposal.Value.weight(hundredthsKG: weightHundredths ?? 0)
    return "Entendi: peso de \(value.fieldText(english: false)) kg. Confira e salve."
  }

  /// The forms' routes: a receipt for the save, keyed like the real ones.
  private func measurementSave(_ request: URLRequest, path: String, now: Date) throws -> Reply {
    if failingMeasurementSaves { throw URLError(.notConnectedToInternet) }
    guard let key = request.value(forHTTPHeaderField: "Idempotency-Key"),
      let body = request.httpBody,
      let input = try JSONSerialization.jsonObject(with: body) as? [String: Any]
    else { return missing() }
    let replay = measurementKeys.contains(key)
    if !replay { measurementKeys.append(key) }
    if path.hasSuffix("/hydration") {
      let ml = input["amount_ml"] as? Int ?? 0
      return ok(
        [
          "hydration_log_id": "4a7e0000-0000-4000-8000-\(String(format: "%012d", measurementKeys.count))",
          "inserted": !replay, "water_consumed_ml": ml,
        ], request)
    }
    return ok(
      [
        "applied": true, "reason": replay ? "same_measurement" : "applied",
        "weight_kg": input["value"] as? Double ?? 0,
        "measured_at": input["measured_at"] as? String ?? Self.stamp(now),
      ], request)
  }

  // MARK: Meal

  /// The primary fixture's receipt, wrapper and group with this send's clocks.
  /// The day, block and comment sections come from the pure-unit fixture,
  /// whose official day summary is available.
  private func makeMeal(admitted: Date) -> Meal {
    let serial = mealSerial
    mealSerial += 1
    let zone = TimeZone.current
    let consumed = admitted.addingTimeInterval(0.5)
    let day = Self.localDay(consumed, zone: zone)
    var text = String(
      decoding: Self.data([
        "receipt": Self.object(FlowConversationScenarioFixtures.mealReceipt),
        "wrapper": Self.object(FlowConversationScenarioFixtures.mealWrapper),
        "group": Self.object(FlowConversationScenarioFixtures.mealGroup),
        "sections": Self.object(FlowConversationScenarioFixtures.mealSections),
      ]), as: UTF8.self)
    text = text.replacingOccurrences(of: "2026-11-04", with: day)
      .replacingOccurrences(of: "2026-11-05", with: day)
    let ids = [Self.fixtureCommandID, Self.fixtureRegistrationID] + Self.fixtureLogIDs
    if serial > 0 {
      for (index, id) in ids.enumerated() {
        text = text.replacingOccurrences(
          of: id, with: String(format: "b3b0%04x-0000-4000-8000-%012x", serial, index + 1))
      }
    }
    let parts = Self.object(text)
    var receipt = parts["receipt"] as! [String: Any]
    var wrapper = parts["wrapper"] as! [String: Any]
    var group = parts["group"] as! [String: Any]
    let replaced = parts["sections"] as! [String: Any]
    let commandID = receipt["command_id"] as! String
    let commandAdmitted = Self.stamp(admitted)
    let observed = Self.stamp(admitted.addingTimeInterval(0.8))

    receipt["timezone"] = zone.identifier
    receipt["consumed_at"] = Self.stamp(consumed)
    receipt["local_date"] = day

    var sections = wrapper["sections"] as! [[String: Any]]
    for index in sections.indices {
      if let key = sections[index]["key"] as? String, let value = replaced[key] {
        sections[index]["text"] = value
      }
    }
    wrapper["sections"] = sections
    var policy = wrapper["current_policy"] as! [String: Any]
    policy["observed_at"] = observed
    wrapper["current_policy"] = policy
    var provenance = wrapper["provenance"] as! [String: Any]
    provenance["observed_at"] = observed
    wrapper["provenance"] = provenance

    group["admitted_at"] = commandAdmitted
    group["observed_at"] = observed
    group["original_receipt"] = receipt
    group["registration_undo_expires_at"] = Self.stamp(consumed.addingTimeInterval(300))
    var current = group["current"] as! [String: Any]
    current["timezone"] = zone.identifier
    current["local_date"] = day
    var items = current["items"] as! [[String: Any]]
    for index in items.indices { items[index]["consumed_at"] = Self.stamp(consumed) }
    current["items"] = items
    group["current"] = current
    groups[commandID] = group

    let result: [String: Any] = [
      "schema": "conversation.meal-command-result.v1", "status": "saved",
      "owner_id": Self.ownerID, "command_id": commandID, "input_hash": Self.commandInputHash,
      "epoch": Self.epoch, "admitted_at": commandAdmitted, "receipt": receipt,
      "feedback": wrapper,
    ]
    let record: [String: Any] = [
      "kind": "meal", "registration_id": receipt["registration_id"]!,
      "meal_type": receipt["meal_type"]!, "local_date": day, "log_ids": receipt["log_ids"]!,
      "effect_version": receipt["effect_version"]!,
    ]
    return .init(
      commandID: commandID, commandAdmitted: commandAdmitted, result: result, record: record,
      feedback: wrapper, group: group)
  }

  // MARK: Journal

  private func journalPage(now: Date) -> [String: Any] {
    var rows = history
    for id in order {
      guard let intake = intakes[id] else { continue }
      rows.append(row(intake))
    }
    rows.sort { a, b in
      let x = a["at"] as! String
      let y = b["at"] as! String
      return x == y ? (a["event_id"] as! String) > (b["event_id"] as! String) : x > y
    }
    // The journal projects each wrapper when the page is read: its policy and
    // provenance carry the page's own instant, never the registration's.
    let observed = Self.stamp(now)
    let items = rows.prefix(10).map { row -> [String: Any] in
      guard var outcome = row["outcome"] as? [String: Any],
        var feedback = outcome["feedback"] as? [String: Any]
      else { return row }
      for key in ["current_policy", "provenance"] {
        guard var value = feedback[key] as? [String: Any] else { continue }
        value["observed_at"] = observed
        feedback[key] = value
      }
      outcome["feedback"] = feedback
      var projected = row
      projected["outcome"] = outcome
      return projected
    }
    return [
      "schema": "conversation.journal-page.v3", "mode": "historical", "auth_user_id": authUserID,
      "owner_id": Self.ownerID, "epoch": Self.epoch, "observed_at": observed,
      "items": items, "has_more": false, "next_cursor": NSNull(),
    ]
  }

  private func row(_ intake: Intake) -> [String: Any] {
    var command: Any = NSNull()
    var outcome: [String: Any]
    // Until its answer leaves, the journal only knows the admitted intake.
    switch intake.settled ? intake.outcome : .pending {
    case .savedMeal:
      command = intake.meal?.commandID ?? NSNull()
      outcome = [
        "status": "registered", "record": intake.meal?.record ?? NSNull(),
        "feedback": intake.meal?.feedback ?? NSNull(),
      ]
    case .conversation:
      outcome = [
        "status": "not_recorded", "reason": "question", "feedback": NSNull(),
        "turn_reply": [
          "schema": "conversation.turn-reply.v1", "text": Self.conversationAnswer,
        ],
      ]
    case .measurement(let ml, let hundredths):
      outcome = [
        "status": "not_recorded", "feedback": NSNull(),
        "reason": ml != nil ? "hydration_proposal" : "weight_proposal",
        "turn_reply": [
          "schema": "conversation.turn-reply.v1",
          "text": Self.measurementReply(hydrationML: ml, weightHundredths: hundredths),
        ],
      ]
    case .clarification:
      outcome = [
        "status": "clarification_required", "reason": "not_consumed", "feedback": NSNull(),
        "observed_question": ["field": "description", "text": Self.clarificationQuestion],
      ]
    case .pending:
      outcome = ["status": "pending", "reason": "intake_pending", "feedback": NSNull()]
    }
    var input: [String: Any] = ["channel": intake.source["channel"] ?? "text"]
    if input["channel"] as? String == "media" {
      input["caption"] = intake.source["caption"] ?? NSNull()
    } else {
      input["text"] = intake.source["text"] ?? ""
    }
    return [
      "event_id": "intake/" + intake.id, "at": Self.stamp(intake.admitted),
      "thread_id": intake.id, "kind": "intake",
      "lineage": [
        "kind": "intake", "intake_id": intake.id, "command_id": command,
        "parent_command_id": NSNull(), "origin_epoch": Self.epoch,
      ],
      "input": input, "outcome": outcome,
    ]
  }

  /// Two days of earlier conversation: a quantity question answered and
  /// corrected, a walk, a conversation answer and a breakfast.
  private func seedHistory(now: Date) -> [[String: Any]] {
    let utc = TimeZone(identifier: "UTC")!
    let yesterday = Self.localDay(now.addingTimeInterval(-86_400), zone: utc)
    let before = Self.localDay(now.addingTimeInterval(-172_800), zone: utc)
    func rows(_ fixture: String, date: String, to day: String) -> [[String: Any]] {
      var page = Self.object(fixture)
      let text = String(decoding: Self.data(page), as: UTF8.self)
        .replacingOccurrences(of: page["epoch"] as! String, with: Self.epoch)
        .replacingOccurrences(of: date, with: day)
      page = Self.object(text)
      return page["items"] as! [[String: Any]]
    }
    var seeded = rows(FlowConversationScenarioFixtures.questionPage, date: "2026-11-04", to: before)
    seeded += rows(FlowConversationScenarioFixtures.workoutPage, date: "2026-11-05", to: yesterday)

    var question = Intake(
      id: "5ce0a510-0000-4000-8000-000000000001", inputHash: String(repeating: "c", count: 64),
      source: ["channel": "text", "text": "O que eu registrei hoje?"],
      admitted: now.addingTimeInterval(-3 * 3600), outcome: .conversation)
    question.settled = true
    var breakfast = Intake(
      id: "5ce0a510-0000-4000-8000-000000000002", inputHash: String(repeating: "d", count: 64),
      source: ["channel": "text", "text": "Tomei 200 mL de leite integral com uma medida de whey"],
      admitted: now.addingTimeInterval(-2 * 3600), outcome: .savedMeal)
    breakfast.settled = true
    breakfast.meal = makeMeal(admitted: breakfast.admitted.addingTimeInterval(0.4))
    seeded += [row(question), row(breakfast)]
    return seeded
  }

  // MARK: Wire

  private func session(schema: String, now: Date) -> [String: Any] {
    var value: [String: Any] = [
      "schema": schema, "auth_user_id": authUserID, "owner_id": Self.ownerID,
      "epoch": Self.epoch, "observed_at": Self.stamp(now),
    ]
    if schema == "conversation.session.v1" {
      value["meal_command_protocol"] = "conversation.command.v1"
    } else {
      value["intake_protocol"] = "conversation.intake.v1"
    }
    return value
  }

  private func ok(_ payload: [String: Any], _ request: URLRequest, status: Int = 200) -> Reply {
    var headers = ["Content-Type": "application/json", "Cache-Control": "no-store"]
    // The real routes echo each negotiated capability; identity preconditions
    // are never echoed.
    for (name, value) in request.allHTTPHeaderFields ?? [:]
    where name.lowercased().hasPrefix("x-conversation-")
      && !["x-conversation-owner", "x-conversation-epoch", "x-conversation-input-hash"]
        .contains(name.lowercased())
    {
      headers[name] = value
    }
    // The stand-in fixtures are v2 cards: it answers "3" as a server without
    // the bubbles does, and the app reads v2.
    if headers[ConversationFeedbackPresentationSelection.header] == "3" {
      headers[ConversationFeedbackPresentationSelection.header] = "2"
    }
    return .init(
      status: status,
      body: Self.data([
        "data": payload,
        "meta": ["api_version": "v1", "request_id": "flow-scenario-0001"],
      ]), headers: headers)
  }

  private func missing() -> Reply {
    .init(
      status: 404,
      body: Data(
        #"{"error":{"code":"not_found","message":"Synthetic","request_id":"flow-scenario-0001"}}"#
          .utf8), headers: ["Content-Type": "application/json"])
  }

  private func query(_ request: URLRequest, _ name: String) -> String? {
    request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
      .queryItems?.first { $0.name == name }?.value
  }

  private static func object(_ text: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
  }

  private static func data(_ value: Any) -> Data {
    (try? JSONSerialization.data(
      withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
  }

  /// `2026-12-08T11:23:45.123456Z`: the one clock form every contract accepts.
  static func stamp(_ date: Date) -> String {
    let interval = date.timeIntervalSince1970
    let seconds = interval.rounded(.down)
    let micros = min(999_999, Int(((interval - seconds) * 1_000_000).rounded(.down)))
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let c = calendar.dateComponents(
      [.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: seconds))
    return String(
      format: "%04d-%02d-%02dT%02d:%02d:%02d.%06dZ", c.year!, c.month!, c.day!, c.hour!,
      c.minute!, c.second!, micros)
  }

  private static func localDay(_ date: Date, zone: TimeZone) -> String {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = zone
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
  }
}
#endif
