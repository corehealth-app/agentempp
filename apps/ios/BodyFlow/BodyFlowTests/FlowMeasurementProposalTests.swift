import Foundation
import Testing

@testable import BodyFlow

/// "bebi 500 ml de água" / "pesei 82,4 hoje": the server proposes, the app
/// only shows a card, and Salvar goes through the forms' own routes.
@Suite("Flow water and weight proposals")
struct FlowMeasurementProposalTests {
  private static let intakeID = UUID(uuidString: "6f1c2a40-0000-4000-8000-0000000000a1")!
  private static var key: String { "cmeasure1:" + intakeID.uuidString.lowercased() }

  private static func packet(
    status: String = "not_recorded", reason: String = "hydration_proposal",
    turnReply: Bool = true, measurement: [String: Any]? = hydration()
  ) -> [String: Any] {
    var value: [String: Any] = [
      "schema": "conversation.intake-result.v1", "status": status,
      "intake": [
        "owner_id": "b3b01000-0000-4000-8000-000000006380",
        "intake_id": intakeID.uuidString.lowercased(),
        "input_hash": String(repeating: "c", count: 64),
        "epoch": "c9ceee93-6d6b-4207-8bf9-de9b50ea93d4",
        "admitted_at": "2026-12-22T12:00:00.000000Z",
      ],
      "source_hash": String(repeating: "a", count: 64),
      "decision_hash": String(repeating: "b", count: 64), "reason": reason,
    ]
    if turnReply {
      value["turn_reply"] = [
        "schema": "conversation.turn-reply.v1",
        "text": "Entendi: 500 ml de água. Confira e salve.",
      ]
    }
    if status == "clarification_required" {
      value["question"] = ["field": "description", "text": "O que você consumiu?"]
    }
    if let measurement { value["measurement"] = measurement }
    return value
  }

  private static func hydration(_ ml: Any = 500, key: String? = nil) -> [String: Any] {
    [
      "schema": "conversation.measurement-proposal.v1", "kind": "hydration", "amount_ml": ml,
      "idempotency_key": key ?? Self.key,
    ]
  }

  private static func weight(_ kg: Any = 82.4) -> [String: Any] {
    [
      "schema": "conversation.measurement-proposal.v1", "kind": "weight", "weight_kg": kg,
      "idempotency_key": key,
    ]
  }

  private static func json(_ value: [String: Any]) -> Data {
    (try? JSONSerialization.data(withJSONObject: value)) ?? Data()
  }

  private static func decode(_ value: [String: Any], turns: Bool = true) throws
    -> FlowNeutralIntakeResponseSnapshot
  {
    try decode(json(value), turns: turns)
  }

  private static func decode(_ data: Data, turns: Bool = true) throws
    -> FlowNeutralIntakeResponseSnapshot
  {
    let decoder = JSONDecoder()
    ConversationTurnReplySelection.configure(decoder, requested: turns, echo: turns ? "1" : nil)
    return try decoder.decode(FlowNeutralIntakeResponseSnapshot.self, from: data)
  }

  @Test func hydrationProposalDecodesWithItsOwnKey() throws {
    let value = try Self.decode(Self.packet())
    #expect(value.status == .notRecorded && value.reason == "hydration_proposal")
    #expect(value.measurement == .init(value: .hydration(milliliters: 500), idempotencyKey: Self.key))
    #expect(value.turnReply == "Entendi: 500 ml de água. Confira e salve.")
  }

  @Test func weightProposalDecodesToHundredths() throws {
    let value = try Self.decode(Self.packet(reason: "weight_proposal", measurement: Self.weight()))
    #expect(value.measurement?.value == .weight(hundredthsKG: 8240))
    #expect(value.measurement?.value.display(english: false) == "82,4 kg")
    #expect(value.measurement?.value.display(english: true) == "82.4 kg")
    let edges = try Self.decode(Self.packet(reason: "weight_proposal", measurement: Self.weight(20)))
    #expect(edges.measurement?.value == .weight(hundredthsKG: 2000))
    let cents = try Self.decode(Self.packet(reason: "weight_proposal", measurement: Self.weight(82.45)))
    #expect(cents.measurement?.value == .weight(hundredthsKG: 8245))
  }

  @Test func withoutTheFieldNothingChanges() throws {
    let value = try Self.decode(Self.packet(reason: "question", measurement: nil))
    #expect(value.measurement == nil && value.turnReply != nil)
  }

  private static var malformed: [[String: Any]] { [
    // Wrong status: only not_recorded carries a proposal.
    packet(status: "clarification_required", turnReply: false),
    packet(status: "clarification_required"),
    // No turn reply.
    packet(turnReply: false),
    // Reason and kind must agree.
    packet(reason: "weight_proposal"),
    packet(reason: "hydration_proposal", measurement: weight()),
    packet(reason: "question"),
    // Out of range or not whole milliliters.
    packet(measurement: hydration(0)), packet(measurement: hydration(5001)),
    packet(measurement: hydration(250.5)), packet(measurement: hydration("500")),
    packet(reason: "weight_proposal", measurement: weight(19.99)),
    packet(reason: "weight_proposal", measurement: weight(400.01)),
    packet(reason: "weight_proposal", measurement: weight(82.456)),
    // Key of another intake or another shape.
    packet(measurement: hydration(key: "cmeasure1:6f1c2a40-0000-4000-8000-0000000000a2")),
    packet(measurement: hydration(key: "cmeasure1:" + intakeID.uuidString)),
    // Wrong schema, unknown kind, extra or missing key.
    packet(measurement: hydration().merging(["schema": "conversation.measurement-proposal.v2"]) { $1 }),
    packet(measurement: hydration().merging(["kind": "steps"]) { $1 }),
    packet(measurement: hydration().merging(["local_date": "2026-12-22"]) { $1 }),
    packet(measurement: hydration().merging(["weight_kg": 82.4]) { $1 }),
    packet(measurement: hydration().filter { $0.key != "idempotency_key" }),
  ] }

  @Test(arguments: malformed.indices)
  func malformedProposalsAreRejected(_ index: Int) {
    #expect(throws: (any Error).self) { try Self.decode(Self.malformed[index]) }
  }

  @Test func aProposalNeedsTheNegotiatedTurnReply() {
    #expect(throws: (any Error).self) { try Self.decode(Self.packet(), turns: false) }
  }

  @Test func adjustedValuesGetTheirOwnKey() {
    let water = FlowMeasurementProposal(value: .hydration(milliliters: 500), idempotencyKey: Self.key)
    #expect(water.attemptKey(for: .hydration(milliliters: 500)) == Self.key)
    #expect(water.attemptKey(for: .hydration(milliliters: 750)) == Self.key + ":750ml")
    let scale = FlowMeasurementProposal(value: .weight(hundredthsKG: 8240), idempotencyKey: Self.key)
    #expect(scale.attemptKey(for: .weight(hundredthsKG: 8260)) == Self.key + ":82.6kg")
    #expect(scale.attemptKey(for: .weight(hundredthsKG: 8000)) == Self.key + ":80kg")
    #expect(scale.attemptKey(for: .weight(hundredthsKG: 8205)) == Self.key + ":82.05kg")
    #expect((try? IdempotencyKey(validating: Self.key + ":82.05kg")) != nil)
  }

  @Test func editorParsesWithinTheRanges() {
    let water = FlowMeasurementProposal.Value.hydration(milliliters: 500)
    #expect(water.parsing("750") == .hydration(milliliters: 750))
    #expect(water.parsing(" 1 ") == .hydration(milliliters: 1))
    for bad in ["0", "5001", "7,5", "-1", "", "abc"] { #expect(water.parsing(bad) == nil) }
    let scale = FlowMeasurementProposal.Value.weight(hundredthsKG: 8240)
    #expect(scale.parsing("82,6") == .weight(hundredthsKG: 8260))
    #expect(scale.parsing("82.65") == .weight(hundredthsKG: 8265))
    #expect(scale.parsing("100") == .weight(hundredthsKG: 10000))
    for bad in ["82,655", "19", "401", "8", "82,", ""] { #expect(scale.parsing(bad) == nil) }
    // The weight route itself takes 30...300 kg; outside it there is no attempt.
    #expect(!FlowMeasurementAttempt.isSavable(.weight(hundredthsKG: 2500)))
    #expect(FlowMeasurementAttempt.isSavable(.weight(hundredthsKG: 8240)))
    #expect(FlowMeasurementAttempt.isSavable(.hydration(milliliters: 5000)))
  }

  @Test func intakeRequestsAskForMeasurementProposals() throws {
    let ticket = try neutralRuntimeTicket()
    for header in [
      MobileConversationRequestHeaders.intakeSubmit(ticket), .intakeReconciliation(ticket),
    ] {
      var request = URLRequest(url: URL(string: "https://unit.invalid")!)
      header.apply(to: &request)
      #expect(request.value(forHTTPHeaderField: "X-Conversation-Measurements") == "1")
    }
    for header in [MobileConversationRequestHeaders.intakeSession, .session] {
      var request = URLRequest(url: URL(string: "https://unit.invalid")!)
      header.apply(to: &request)
      #expect(request.value(forHTTPHeaderField: "X-Conversation-Measurements") == nil)
    }
  }
}

#if DEBUG
/// The real conversation model against the stand-in server: the card's save
/// goes through the native routes with the proposal's key.
@MainActor @Suite("Flow measurement saves", .serialized)
struct FlowMeasurementSaveTests {
  private func open() async throws -> (FlowConversationScenarioHost, FlowNeutralIntakeModel) {
    let host = try await FlowConversationScenarioHost.open(.medida)
    await host.model.resumeConversationView()
    return (host, try #require(host.model.neutralIntake))
  }

  @Test func unchangedWaterSavesWithTheProposalKey() async throws {
    let (host, intake) = try await open()
    await host.send("bebi 500 ml de água")
    let row = try #require(intake.terminalRows.first)
    let proposal = try #require(intake.measurementProposal(intakeID: row.id))
    #expect(proposal.value == .hydration(milliliters: 500))
    #expect(proposal.idempotencyKey == "cmeasure1:" + row.id.uuidString.lowercased())
    // Nothing was saved by the conversation itself.
    #expect(await host.server.measurementKeys.isEmpty && host.model.savedEffectRevision == 0)
    await intake.saveMeasurement(intakeID: row.id, value: proposal.value)
    #expect(intake.measurementState(intakeID: row.id) == .saved(.hydration(milliliters: 500)))
    #expect(await host.server.measurementKeys == [proposal.idempotencyKey])
    #expect(await host.server.requestLog.contains("POST /api/mobile/v1/routine/hydration"))
    // The same refresh a saved conversation report triggers.
    #expect(host.model.savedEffectRevision == 1)
    // Saved is final: a second tap sends nothing.
    await intake.saveMeasurement(intakeID: row.id, value: proposal.value)
    #expect(await host.server.measurementKeys.count == 1 && host.model.savedEffectRevision == 1)
    await host.close()
  }

  @Test func adjustedWeightSavesWithItsOwnKey() async throws {
    let (host, intake) = try await open()
    await host.send("pesei 82,4 hoje")
    let row = try #require(intake.terminalRows.first)
    let proposal = try #require(intake.measurementProposal(intakeID: row.id))
    #expect(proposal.value == .weight(hundredthsKG: 8240))
    await intake.saveMeasurement(intakeID: row.id, value: .weight(hundredthsKG: 8260))
    #expect(intake.measurementState(intakeID: row.id) == .saved(.weight(hundredthsKG: 8260)))
    #expect(await host.server.measurementKeys == [proposal.idempotencyKey + ":82.6kg"])
    #expect(await host.server.requestLog.contains("POST /api/mobile/v1/weight"))
    await host.close()
  }

  @Test func aFailedSaveOffersRetryAndReplaysTheSameKey() async throws {
    let (host, intake) = try await open()
    await host.send("bebi 750 ml de água")
    let row = try #require(intake.terminalRows.first)
    let proposal = try #require(intake.measurementProposal(intakeID: row.id))
    await host.server.setMeasurementSavesFailing(true)
    await intake.saveMeasurement(intakeID: row.id, value: proposal.value)
    #expect(intake.measurementState(intakeID: row.id) == .failed(.hydration(milliliters: 750)))
    #expect(host.model.savedEffectRevision == 0)
    await host.server.setMeasurementSavesFailing(false)
    await intake.saveMeasurement(intakeID: row.id, value: proposal.value)
    #expect(intake.measurementState(intakeID: row.id) == .saved(.hydration(milliliters: 750)))
    #expect(await host.server.measurementKeys == [proposal.idempotencyKey])
    #expect(host.model.savedEffectRevision == 1)
    await host.close()
  }

  @Test func afterAFailureOnlyTheSameValueIsRetried() async throws {
    let (host, intake) = try await open()
    await host.send("bebi 500 ml de água")
    let row = try #require(intake.terminalRows.first)
    let proposal = try #require(intake.measurementProposal(intakeID: row.id))
    let adjusted = FlowMeasurementProposal.Value.hydration(milliliters: 600)
    await host.server.setMeasurementSavesFailing(true)
    await intake.saveMeasurement(intakeID: row.id, value: adjusted)
    #expect(intake.measurementState(intakeID: row.id) == .failed(adjusted))
    await host.server.setMeasurementSavesFailing(false)
    // The server may have saved 600 already: another value is refused.
    await intake.saveMeasurement(intakeID: row.id, value: proposal.value)
    #expect(intake.measurementState(intakeID: row.id) == .failed(adjusted))
    await intake.saveMeasurement(intakeID: row.id, value: adjusted)
    #expect(intake.measurementState(intakeID: row.id) == .saved(adjusted))
    #expect(await host.server.measurementKeys == [proposal.attemptKey(for: adjusted)])
    await host.close()
  }

  @Test func otherRepliesCarryNoProposal() async throws {
    let (host, intake) = try await open()
    await host.send("O que eu registrei hoje?")
    let row = try #require(intake.terminalRows.first)
    #expect(intake.turnReply(intakeID: row.id) != nil)
    #expect(intake.measurementProposal(intakeID: row.id) == nil)
    await host.close()
  }
}
#endif
