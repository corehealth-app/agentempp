import CoreGraphics
import Foundation
import Testing

@testable import BodyFlow

/// Entrega 2 of "Flow mais rápido": what the person sees while a message is
/// on its way, and fewer waits when the conversation opens or reloads. Every
/// test also checks a guarantee that must not move: nothing is sent twice,
/// nothing outlives a logout or an account change.
@MainActor @Suite("The Flow conversation answers faster")
struct FlowConversationFasterTests {
  nonisolated private static let intakesPost = "/api/mobile/v1/conversation/intakes"
  private static let readPrefix = "/api/mobile/v1/conversation/intakes/"
  private static let intakeSession = "/api/mobile/v1/conversation/intakes/session"

  private func open(_ f: NeutralVisibleFixture) async throws -> FlowConversationModel {
    try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, neutralIntakeEnabled: true)
  }

  private func intakeReads(_ f: NeutralVisibleFixture) async -> Int {
    await f.http.stub.requests.filter {
      $0.httpMethod == "GET" && ($0.url?.path.hasPrefix(Self.readPrefix) ?? false)
        && $0.url?.path != Self.intakeSession
    }.count
  }

  private func posts(_ f: NeutralVisibleFixture) async -> Int {
    await f.http.stub.requests.filter {
      $0.httpMethod == "POST" && $0.url?.path == Self.intakesPost
    }.count
  }

  // MARK: Bubble on the tap and visible stages

  @Test func theTypedMessageAndItsStageAppearBeforeTheServerAnswers() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let barrier = ConversationControllerBarrier()
    let server = f.server
    await f.http.stub.respond { request, _ in
      if request.httpMethod == "POST", request.url?.path == Self.intakesPost {
        await barrier.enter()
      }
      return try await server.reply(request)
    }
    let model = try await open(f)
    let neutral = try #require(model.neutralIntake)
    #expect(neutral.sendingLine == nil && neutral.sendStage == nil)
    neutral.composer = "leite integral 206 g"
    neutral.mealTypeHint = .cafe
    let send = Task { await neutral.submit() }
    #expect(await barrier.waitEnteredOrFinished())
    let line = try #require(neutral.sendingLine)
    #expect(line.text == "leite integral 206 g" && line.attachmentKind == nil)
    #expect(neutral.sendStage == .analyzing)
    #expect(neutral.sendStartedAt != nil)
    await barrier.release()
    await send.value
    #expect(neutral.sendingLine == nil && neutral.sendStage == nil && neutral.sendStartedAt == nil)
    #expect(neutral.savedRows.count == 1)
    #expect(await posts(f) == 1)
    await model.close()
  }

  @Test func logoutDuringASendDropsTheBubbleAtOnce() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let barrier = ConversationControllerBarrier()
    let server = f.server
    await f.http.stub.respond { request, _ in
      if request.httpMethod == "POST", request.url?.path == Self.intakesPost {
        await barrier.enter()
      }
      return try await server.reply(request)
    }
    let model = try await open(f)
    let neutral = try #require(model.neutralIntake)
    neutral.composer = "leite integral 206 g"
    neutral.mealTypeHint = .cafe
    let send = Task { await neutral.submit() }
    #expect(await barrier.waitEnteredOrFinished())
    #expect(neutral.sendingLine != nil)
    neutral.invalidateSynchronously()
    #expect(neutral.sendingLine == nil && neutral.sendStage == nil && !neutral.isFrozen)
    await barrier.release()
    await send.value
    #expect(neutral.savedRows.isEmpty && neutral.pendingRows.isEmpty)
    await model.close()
  }

  // MARK: Frozen frame during a session check

  @Test func aSessionCheckKeepsTheLastRowsFrozenUntilItEnds() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let model = try await open(f)
    let neutral = try #require(model.neutralIntake)
    neutral.composer = "leite integral 206 g"
    neutral.mealTypeHint = .cafe
    await neutral.submit()
    #expect(neutral.savedRows.count == 1 && !neutral.isFrozen)

    neutral.suspendVisibility()
    #expect(!neutral.isVisible)
    #expect(neutral.isFrozen)
    #expect(neutral.savedRows.count == 1)
    // Frozen rows offer nothing to do: no state to act on, no continuation.
    #expect(neutral.state(intakeID: neutral.savedRows[0].id) == nil)
    #expect(!neutral.canContinue(intakeID: neutral.savedRows[0].id))

    neutral.dropFrozenFrame()
    #expect(!neutral.isFrozen && neutral.savedRows.isEmpty)
    await model.close()
  }

  @Test func anAccountChangeOrLogoutNeverShowsTheFrozenRows() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let model = try await open(f)
    let neutral = try #require(model.neutralIntake)
    neutral.composer = "leite integral 206 g"
    neutral.mealTypeHint = .cafe
    await neutral.submit()
    neutral.suspendVisibility()
    #expect(neutral.isFrozen && neutral.savedRows.count == 1)
    neutral.acceptParent(
      .init(authUserID: UUID(), ownerID: UUID(), sessionGeneration: 99, epoch: UUID()))
    #expect(!neutral.isFrozen)
    #expect(neutral.savedRows.isEmpty && neutral.pendingRows.isEmpty && neutral.terminalRows.isEmpty)
    await model.close()

    let g = try await neutralVisibleFixture()
    defer { g.disk.remove() }
    let other = try await open(g)
    let second = try #require(other.neutralIntake)
    second.composer = "leite integral 206 g"
    second.mealTypeHint = .cafe
    await second.submit()
    second.suspendVisibility()
    #expect(second.isFrozen)
    second.invalidateSynchronously()
    #expect(!second.isFrozen && second.savedRows.isEmpty)
    await other.close()
  }

  // MARK: Automatic read-only check

  @Test func aLostAnswerIsCheckedAutomaticallyWithoutSendingAgain() async throws {
    let f = try await neutralVisibleFixture(loseFirstPost: true)
    defer { f.disk.remove() }
    let model = try await open(f)
    let neutral = try #require(model.neutralIntake)
    neutral.automaticCheckDelays = [.milliseconds(50), .milliseconds(50)]
    neutral.composer = "leite integral 206 g"
    neutral.mealTypeHint = .cafe
    await neutral.submit()
    #expect(neutral.savedRows.isEmpty)
    let id = try #require(neutral.pendingRows.first?.input.intakeID)
    #expect(neutral.isCheckingAutomatically(intakeID: id))
    for _ in 0..<60 where neutral.savedRows.isEmpty {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(neutral.savedRows.count == 1 && model.savedEffectRevision == 1)
    #expect(!neutral.isCheckingAutomatically(intakeID: id))
    #expect(await posts(f) == 1)
    #expect(await intakeReads(f) == 1)
    #expect(neutral.failure == nil)
    await model.close()
  }

  @Test func logoutStopsTheAutomaticCheckBeforeItsFirstRead() async throws {
    let f = try await neutralVisibleFixture(loseFirstPost: true)
    defer { f.disk.remove() }
    let model = try await open(f)
    let neutral = try #require(model.neutralIntake)
    neutral.automaticCheckDelays = [.milliseconds(150)]
    neutral.composer = "leite integral 206 g"
    neutral.mealTypeHint = .cafe
    await neutral.submit()
    let id = try #require(neutral.pendingRows.first?.input.intakeID)
    #expect(neutral.isCheckingAutomatically(intakeID: id))
    neutral.invalidateSynchronously()
    try await Task.sleep(for: .milliseconds(400))
    #expect(await intakeReads(f) == 0)
    #expect(await posts(f) == 1)
    await model.close()
  }

  @Test func theScheduleIsTheAgreedOneAndEndsInTheManualButton() async throws {
    #expect(
      FlowNeutralIntakeModel.automaticCheckSchedule
        == [2, 4, 8, 15, 30, 60].map { Duration.seconds($0) })
    let f = try await neutralVisibleFixture(loseFirstPost: true)
    defer { f.disk.remove() }
    let model = try await open(f)
    let neutral = try #require(model.neutralIntake)
    neutral.automaticCheckDelays = []
    neutral.composer = "leite integral 206 g"
    neutral.mealTypeHint = .cafe
    await neutral.submit()
    let id = try #require(neutral.pendingRows.first?.input.intakeID)
    // No attempt left: the row offers the manual check again.
    #expect(!neutral.isCheckingAutomatically(intakeID: id))
    await model.close()
  }

  @Test func onlyAnUnknownOutcomeIsCheckedAutomatically() throws {
    let input = try FlowNeutralIntakeInput(intakeID: UUID(), source: .text("arroz 100 g"))
    var row = ConversationNeutralIntakeOutboxEntry(input: input, ownerID: UUID(), epoch: UUID())
    #expect(!FlowNeutralIntakeModel.outcomeIsUnknown(row, state: nil, canContinue: false))
    row.state = .dispatchedUnknown
    #expect(FlowNeutralIntakeModel.outcomeIsUnknown(row, state: nil, canContinue: false))
    // Once the server said it is absent, retrying is the person's tap.
    #expect(!FlowNeutralIntakeModel.outcomeIsUnknown(row, state: nil, canContinue: true))
    row.hold = .unknownOutcome
    #expect(FlowNeutralIntakeModel.outcomeIsUnknown(row, state: nil, canContinue: false))
    for hold in [ConversationOutboxHold.notRecorded, .dayClosed, .serverChanged, .userCancelled] {
      row.hold = hold
      #expect(!FlowNeutralIntakeModel.outcomeIsUnknown(row, state: nil, canContinue: false))
    }
  }

  // MARK: Parallel open

  @Test func aFailedOpenClosesTheNeutralControllerOpenedAlongside() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let server = f.server
    await f.http.stub.respond { request, _ in
      if request.url?.path == "/api/mobile/v1/conversation/session" {
        throw URLError(.notConnectedToInternet)
      }
      return try await server.reply(request)
    }
    await #expect(throws: (any Error).self) { _ = try await open(f) }
    for _ in 0..<40 where await f.http.lifecycle.workCount > 0 {
      try await Task.sleep(for: .milliseconds(25))
    }
    #expect(await f.http.lifecycle.workCount == 0)
  }

  @Test func aParallelOpenStillReadsTheIntakeSessionOnce() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let model = try await open(f)
    #expect(model.neutralIntake?.isVisible == true)
    let sessionReads = await f.http.stub.requests.filter { $0.url?.path == Self.intakeSession }.count
    #expect(sessionReads == 1)
    await model.close()
    #expect(await f.http.lifecycle.workCount == 0)
  }

  // MARK: Thumbnails

  @Test func thumbnailsAreCachedPerFileAndEmptiedOnLogout() throws {
    let cache = FlowChatThumbnailCache.shared
    cache.removeAll()
    let url = URL(fileURLWithPath: "/tmp/flow-thumb-\(UUID().uuidString).jpg")
    let context = try #require(
      CGContext(
        data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let image = try #require(context.makeImage())
    #expect(cache.image(for: url) == nil)
    cache.store(image, for: url)
    #expect(cache.image(for: url) === image)
    cache.removeAll()
    #expect(cache.image(for: url) == nil)
    #expect(FlowChatThumbnailCache.limit <= 12)
  }
}

// MARK: Incremental reload

@MainActor extension FlowConversationJournalV3RuntimeTests {
  @Test func aRefreshWithOlderPagesOpenReadsOnlyTheHeadPage() async throws {
    let f = try await journalV3HTTPFixture(pageIndex: 2)
    defer { f.disk.remove() }
    let lease = await f.http.lifecycle.leaseForRequest()
    let session = try await FlowConversationSessionSource(
      transport: f.http.transport, lifecycle: f.http.lifecycle, media: nil, store: f.disk.store,
      keyVault: f.vault, editing: f.editing, neutralIntakeEnabled: true
    ).open(expectedUserID: lease.userID)
    var first = try JSONSerialization.jsonObject(with: f.page) as! [String: Any]
    var second = first
    let rows = first["items"] as! [[String: Any]]
    let cursor = try journalV3Cursor(page: first, row: rows[0])
    first["items"] = [rows[0]]
    first["has_more"] = true
    first["next_cursor"] = cursor
    second["items"] = Array(rows.dropFirst())
    second["has_more"] = false
    second["next_cursor"] = NSNull()
    let a = try neutralHTTP(first)
    let b = try neutralHTTP(second)
    let mealSessionPath = "/api/mobile/v1/conversation/session"
    let intakeSessionPath = "/api/mobile/v1/conversation/intakes/session"
    await f.http.stub.respond { request, _ in
      if request.url?.path == mealSessionPath { return f.mealSession }
      if request.url?.path == intakeSessionPath { return f.intakeSession }
      let next = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first
      { $0.name == "cursor" }?.value
      return next == cursor ? b : a
    }
    await session.model.loadHistory()
    await session.model.loadHistory(reset: false)
    let ids = rows.map { $0["event_id"] as! String }
    #expect(session.model.unifiedRows.map(\.eventID) == ids)
    let journalPath = "/api/mobile/v1/conversation/journal"
    let before = await f.http.stub.requests.filter { $0.url?.path == journalPath }.count
    await session.model.loadHistory()
    let after = await f.http.stub.requests.filter { $0.url?.path == journalPath }.count
    #expect(after - before == 1)
    #expect(session.model.unifiedRows.map(\.eventID) == ids)
    #expect(!session.model.hasMoreHistory && !session.model.unifiedHistoryUnavailable)
    #expect(session.model.savedEffectRevision == 0)
    await session.close()
  }
}
