import Foundation
import Testing

@testable import BodyFlow

/// W10 (paridade com o WhatsApp): P08-052 "45 min de musculação e 19 minutos
/// andando de bicicleta" is one message and two workouts. The server answers
/// `conversation.intake-result.v3` with one result per activity, only to a
/// client that sent `X-Conversation-Workout-Activities: 1`.
@Suite("Several workouts from one message (W10)")
struct FlowNeutralIntakeWorkoutActivitiesTests {
  static func decoder(selected: Bool) -> JSONDecoder {
    let decoder = JSONDecoder()
    ConversationWorkoutActivitiesSelection.configure(
      decoder, requested: selected, echo: selected ? "1" : nil)
    return decoder
  }

  /// The real single-workout fixture, split into musculação + bicicleta.
  static func twoActivities() throws -> (response: [String: Any], unit: [String: Any]) {
    let unit = try neutralFixture()["workout_known_unit"] as! [String: Any]
    let v1 = unit["response"] as! [String: Any]
    let selection = v1["selection"] as! [String: Any]
    let first = selection["command"] as! [String: Any]
    var firstResult = v1["result"] as! [String: Any]
    var activity = firstResult["activity"] as! [String: Any]
    activity["workout_type"] = "musculação"
    activity["duration_min"] = 45
    activity["estimated_kcal"] = 270
    firstResult["activity"] = activity

    let secondID = "4dd9561c-43c4-4250-a065-be0d5af2a641"
    let secondLog = "b2224546-c985-4893-94f1-fcda52a4030b"
    var second = first
    second["command_id"] = secondID
    second["input_hash"] = String(repeating: "e", count: 64)
    var secondResult = firstResult
    secondResult["command_id"] = secondID
    secondResult["input_hash"] = second["input_hash"]
    var registration = secondResult["registration"] as! [String: Any]
    registration["registration_id"] = secondID
    registration["workout_id"] = secondLog
    secondResult["registration"] = registration
    var bike = activity
    bike["log_id"] = secondLog
    bike["workout_type"] = "bicicleta"
    bike["duration_min"] = 19
    bike["estimated_kcal"] = 110
    secondResult["activity"] = bike

    let response: [String: Any] = [
      "schema": "conversation.intake-result.v3", "status": "selected",
      "intake": v1["intake"]!,
      "selection": [
        "kind": "workout.report", "source_hash": selection["source_hash"]!,
        "decision_hash": selection["decision_hash"]!, "selected_at": selection["selected_at"]!,
      ],
      "results": [
        ["command": first, "result": firstResult],
        ["command": second, "result": secondResult],
      ],
    ]
    return (response, unit)
  }

  static func ticket(_ unit: [String: Any]) throws -> FlowNeutralIntakeTicket {
    let input = try FlowNeutralIntakeInput(wireBody: neutralData(unit["input"]!))
    let b = unit["binding"] as! [String: Any]
    return FlowNeutralIntakeTicket(
      input: input, ownerID: UUID(uuidString: b["owner_id"] as! String)!,
      epoch: UUID(uuidString: b["epoch"] as! String)!, ownerHash: "owner", sessionGeneration: 7)
  }

  @Test("Both activities are saved: the first acknowledges, the second comes along")
  func bothActivitiesAreShown() throws {
    let (response, unit) = try Self.twoActivities()
    let reply = try Self.decoder(selected: true).decode(
      FlowNeutralIntakeResponseSnapshot.self, from: neutralData(response))
    #expect(reply.status == .selected)
    guard case .workout(let saved)? = reply.factualAcknowledgement(for: try Self.ticket(unit)) else {
      Issue.record("The first workout must acknowledge the message")
      return
    }
    #expect(saved.activity.workoutType == "musculação")
    #expect(saved.activity.durationMin == 45)
    #expect(reply.extraWorkouts.map(\.activity.workoutType) == ["bicicleta"])
    #expect(reply.extraWorkouts.map(\.activity.durationMin) == [19])
  }

  @Test("Without the negotiated header the several results are refused")
  func needsTheHeader() throws {
    let (response, _) = try Self.twoActivities()
    #expect(throws: (any Error).self) {
      try Self.decoder(selected: false).decode(
        FlowNeutralIntakeResponseSnapshot.self, from: neutralData(response))
    }
    let decoder = JSONDecoder()
    ConversationWorkoutActivitiesSelection.configure(decoder, requested: true, echo: nil)
    #expect(throws: (any Error).self) {
      try decoder.decode(FlowNeutralIntakeResponseSnapshot.self, from: neutralData(response))
    }
  }

  @Test(
    "Every boundary is closed",
    arguments: ["one-result", "five-results", "meal-kind", "same-id", "extra-key", "foreign-owner"])
  func malformedIsRefused(_ attack: String) throws {
    var (response, _) = try Self.twoActivities()
    var results = response["results"] as! [[String: Any]]
    switch attack {
    case "one-result": results = [results[0]]
    case "five-results": results = results + results + [results[0]]
    case "meal-kind":
      var selection = response["selection"] as! [String: Any]
      selection["kind"] = "meal.report"
      response["selection"] = selection
    case "same-id": results[1] = results[0]
    case "extra-key": response["result"] = results[0]["result"]
    default:
      var command = results[1]["command"] as! [String: Any]
      command["owner_id"] = "139c0000-0000-4000-8000-0000000000ff"
      results[1]["command"] = command
    }
    response["results"] = results
    #expect(throws: (any Error).self) {
      try Self.decoder(selected: true).decode(
        FlowNeutralIntakeResponseSnapshot.self, from: neutralData(response))
    }
  }

  @Test("An activity not yet saved holds the whole message, with no partial ack")
  func unsavedActivityHolds() throws {
    var (response, unit) = try Self.twoActivities()
    var results = response["results"] as! [[String: Any]]
    var pending = results[1]["result"] as! [String: Any]
    pending = [
      "schema": "conversation.workout-command-result.v1", "status": "pending",
      "owner_id": pending["owner_id"]!, "command_id": pending["command_id"]!,
      "input_hash": pending["input_hash"]!, "epoch": pending["epoch"]!,
    ]
    results[1]["result"] = pending
    response["results"] = results
    guard
      let reply = try? Self.decoder(selected: true).decode(
        FlowNeutralIntakeResponseSnapshot.self, from: neutralData(response))
    else {
      // A state shape this codec does not know is refused, which also holds.
      return
    }
    #expect(reply.factualAcknowledgement(for: try Self.ticket(unit)) == nil)
    #expect(reply.extraWorkouts.isEmpty)
  }

  @Test("The intake requests send the header; other conversation requests do not")
  func headerOnlyOnIntake() throws {
    let unit = try Self.twoActivities().unit
    let ticket = try Self.ticket(unit)
    #expect(MobileConversationRequestHeaders.intakeSubmit(ticket).requestsWorkoutActivities)
    #expect(MobileConversationRequestHeaders.intakeReconciliation(ticket).requestsWorkoutActivities)
    #expect(!MobileConversationRequestHeaders.intakeSession.requestsWorkoutActivities)
    var request = URLRequest(url: URL(string: "https://example.test")!)
    MobileConversationRequestHeaders.intakeSubmit(ticket).apply(to: &request)
    #expect(request.value(forHTTPHeaderField: "X-Conversation-Workout-Activities") == "1")
  }
}
