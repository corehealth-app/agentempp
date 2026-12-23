import Foundation

/// The native hydration and weight writers (`POST /routine/hydration`,
/// `POST /weight`), reused by the Flow measurement card. The card never has a
/// route of its own: what it saves is exactly what the forms save.
struct FlowMeasurementRecorder: Sendable {
  let hydration: any HydrationRecording
  let weight: any WeightRecording

  /// The forms' repository over the conversation's own original session. The
  /// transport is bound to that owner and generation, so the bearer of a
  /// replaced session is never sent, and the lease is checked before and
  /// after each request.
  static func scoped(
    transport: MobileAPITransport, lifecycle: any SessionLifecycleProviding, lease: SessionLease
  ) -> FlowMeasurementRecorder {
    let repository = MobileRegistrationRepository(
      transport: FlowMeasurementSessionEnvelope(
        transport: transport.scoped(to: lease), lifecycle: lifecycle, lease: lease))
    return .init(hydration: repository, weight: repository)
  }
}

/// One proposal save, kept so a retry replays the very same request (same
/// key, same body) instead of creating another record.
enum FlowMeasurementAttempt: Sendable, Equatable {
  case hydration(MutationAttempt<HydrationCommand>)
  case weight(MutationAttempt<WeightCommand>)

  var key: String {
    switch self {
    case .hydration(let attempt): attempt.key.value
    case .weight(let attempt): attempt.key.value
    }
  }

  /// The forms' own commands and limits. A value the save route would refuse
  /// (water outside 1...5000 ml, weight outside 30...300 kg) has no attempt.
  static func make(
    _ value: FlowMeasurementProposal.Value, key: String, occurredAt: Date, createdAt: Date
  ) throws -> FlowMeasurementAttempt {
    let idempotencyKey = try IdempotencyKey(validating: key)
    switch value {
    case .hydration(let ml):
      return .hydration(
        MutationAttempt(
          operation: .hydration, key: idempotencyKey,
          payload: try HydrationCommand(amountML: ml, occurredAt: APITimestamp(value: occurredAt)),
          createdAt: createdAt))
    case .weight(let hundredths):
      return .weight(
        MutationAttempt(
          operation: .weight, key: idempotencyKey,
          payload: try WeightCommand(weightKG: Double(hundredths) / 100, recordedAt: occurredAt),
          createdAt: createdAt))
    }
  }

  static func isSavable(_ value: FlowMeasurementProposal.Value) -> Bool {
    (try? make(value, key: "cmeasure1:check", occurredAt: .now, createdAt: .now)) != nil
  }

  func record(with recorder: FlowMeasurementRecorder) async throws {
    switch self {
    case .hydration(let attempt): _ = try await recorder.hydration.record(attempt)
    case .weight(let attempt): _ = try await recorder.weight.record(attempt)
    }
  }
}

private struct FlowMeasurementSessionEnvelope: MobileAPIEnvelopeExecuting {
  let transport: MobileAPITransport
  let lifecycle: any SessionLifecycleProviding
  let lease: SessionLease

  func executeEnvelope<Response: Codable & Sendable>(_ request: MobileAPIRequest<Response>)
    async throws -> MobileResponse<Response>
  {
    try await transport.validateOriginalSession(lease)
    let response = try await transport.executeEnvelope(request)
    try await lifecycle.validate(lease)
    return response
  }
}
