import Foundation
import Testing

@testable import BodyFlow

#if canImport(UIKit)
  import SwiftUI
#endif

/// The server answers the registration first and writes the comment later.
/// The card never waits for it, never changes and never disappears.
@MainActor @Suite("The comment that arrives after the card")
struct FlowPendingCommentsTests {
  typealias Feedback = ConversationFeedbackPresentationSnapshot
  private static let fixed = ConversationFeedbackPresentationV3Tests.educationText
  private static let written = "Boa escolha: o arroz com o frango segura a fome até o jantar."

  private struct Offline: Error {}

  fileprivate func feedback(
    _ status: String, text: String = fixed, kind: String = "meal"
  ) throws -> Feedback {
    let row = try ConversationFeedbackPresentationV2Tests().fixtures()
      .compactMap { $0["expected"] as? [String: Any] }
      .first { ($0["original"] as? [String: Any])?["kind"] as? String == kind }
    var raw = try ConversationFeedbackPresentationV3Tests.v3(try #require(row))
    var sections = try #require(raw["sections"] as? [[String: Any]])
    sections[2] = ["key": "education", "text": text, "facts": ["status": status]]
    raw["sections"] = sections
    return try ConversationFeedbackPresentationV3Tests.decoder(.v3).decode(
      Feedback.self, from: JSONSerialization.data(withJSONObject: raw))
  }
  /// Real but short waits: arrivals have far more time than they need, and a
  /// fallback always ends, however loaded the machine is.
  private func comments(
    limit: Duration = .seconds(60), read: @escaping FlowPendingComments.Read
  ) -> FlowPendingComments {
    FlowPendingComments(read: read, waits: [.milliseconds(5)], limit: limit)
  }
  private func settle(_ done: () -> Bool) async throws {
    for _ in 0..<3_000 where !done() { try await Task.sleep(for: .milliseconds(5)) }
  }

  @Test("Only a comment marked as pending waits; every other answer is final")
  func decoding() throws {
    for (status, expected) in [("pending", true), ("available", false), ("unavailable", false)] {
      let value = try feedback(status)
      guard case .bubbles(_, let bubbles) = value.content else { Issue.record("bubbles"); return }
      #expect(bubbles.map(\.isPending) == [false, false, expected])
      #expect(bubbles[2].text == Self.fixed)
    }
  }

  @Test(arguments: ["meal", "workout"])
  func theWrittenCommentArrivesWithoutTheFixedOneEverShowing(_ kind: String) async throws {
    let pending = try feedback("pending", kind: kind)
    var reads = 0
    let model = comments { _ in
      reads += 1
      return reads < 3 ? .pending : .text(Self.written)
    }
    #expect(model.text(for: pending) == nil)
    model.follow(pending)
    model.follow(pending)
    var shown: Set<String> = []
    try await settle {
      if let text = model.text(for: pending) { shown.insert(text) }
      return !shown.isEmpty
    }
    #expect(shown == [Self.written])
    #expect(reads == 3 && model.delivered == 1 && !model.isReading)
  }

  @Test("A comment that never comes ends in the reviewed text, and the reads stop")
  func fallback() async throws {
    let pending = try feedback("pending")
    var reads = 0
    let model = comments(limit: .milliseconds(150)) { _ in
      reads += 1
      if reads.isMultiple(of: 2) { throw Offline() }
      return .pending
    }
    model.follow(pending)
    #expect(model.text(for: pending) == nil)
    try await settle { model.text(for: pending) != nil }
    #expect(model.text(for: pending) == Self.fixed)
    #expect(!model.isReading)
    model.follow(pending)
    #expect(!model.isReading)
  }

  @Test("A comment the server refused is final: the text that came with the card, without waiting")
  func refusedComment() async throws {
    let pending = try feedback("pending")
    var reads = 0
    let model = comments { _ in
      reads += 1
      return .fixed
    }
    model.follow(pending)
    try await settle { model.text(for: pending) != nil }
    #expect(model.text(for: pending) == Self.fixed)
    #expect(reads == 1 && model.delivered == 1 && !model.isReading)
  }

  @Test("Each waiting registration is asked by its own id and kind")
  func twoRegistrations() async throws {
    let meal = try feedback("pending")
    let workout = try feedback("pending", kind: "workout")
    var asked: [FlowPendingComments.Registration] = []
    let model = comments { registration in
      asked.append(registration)
      return registration.kind == "meal" ? .text(Self.written) : .fixed
    }
    model.follow(meal)
    model.follow(workout)
    try await settle { model.delivered == 2 }
    #expect(model.text(for: meal) == Self.written)
    #expect(model.text(for: workout) == Self.fixed)
    #expect(
      Set(asked.map { "\($0.kind)/\($0.id)" }) == [
        "meal/\(meal.original.registrationID)", "workout/\(workout.original.registrationID)",
      ])
    #expect(asked.count == 2 && !model.isReading)
  }

  @Test("A read that hangs does not hold the comment of another registration")
  func hangingReadOfAnother() async throws {
    let meal = try feedback("pending")
    let workout = try feedback("pending", kind: "workout")
    let barrier = ConversationControllerBarrier()
    let model = comments { registration in
      if registration.kind == "meal" { await barrier.enter() }
      return .text(Self.written)
    }
    model.follow(meal)
    #expect(await barrier.waitEnteredOrFinished())
    model.follow(workout)
    try await settle { model.delivered == 1 }
    #expect(model.text(for: workout) == Self.written && model.text(for: meal) == nil)
    #expect(model.isReading)
    await barrier.release()
    try await settle { model.delivered == 2 }
    #expect(model.text(for: meal) == Self.written && !model.isReading)
  }

  @Test("A read that hangs does not hold the reviewed text past the limit")
  func hangingRead() async throws {
    let pending = try feedback("pending")
    let barrier = ConversationControllerBarrier()
    let model = comments(limit: .milliseconds(150)) { _ in
      await barrier.enter()
      return .text(Self.written)
    }
    model.follow(pending)
    #expect(await barrier.waitEnteredOrFinished())
    try await settle { model.text(for: pending) != nil }
    #expect(model.text(for: pending) == Self.fixed && !model.isReading)
    await barrier.release()
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.text(for: pending) == Self.fixed)
  }

  @Test("Once the reviewed text is shown, a later comment does not replace it on screen")
  func theShownTextStays() async throws {
    let pending = try feedback("pending")
    let ready = try feedback("available", text: Self.written)
    let model = comments(limit: .milliseconds(20)) { _ in throw Offline() }
    model.follow(pending)
    try await settle { model.text(for: pending) != nil }
    #expect(model.text(for: ready) == Self.fixed)
    // Leaving and coming back is another moment: the comment may show.
    model.pause()
    #expect(model.text(for: ready) == Self.written)
    #expect(model.text(for: pending) == Self.fixed)
  }

  @Test("The history may bring the comment first: the reads stop")
  func historyFirst() async throws {
    let pending = try feedback("pending")
    let ready = try feedback("available", text: Self.written)
    let model = comments { _ in .pending }
    model.follow(pending)
    #expect(model.isReading)
    model.follow(ready)
    #expect(!model.isReading && model.text(for: ready) == Self.written)
  }

  @Test("One failed read changes nothing; the next one still brings the comment")
  func aFailedReadIsNotTheEnd() async throws {
    let pending = try feedback("pending")
    var reads = 0
    let model = comments { _ in
      reads += 1
      if reads == 1 { throw Offline() }
      return .text(Self.written)
    }
    model.follow(pending)
    try await settle { model.text(for: pending) != nil }
    #expect(model.text(for: pending) == Self.written)
  }

  @Test("A read that ends after an account change never delivers its comment")
  func accountChange() async throws {
    let pending = try feedback("pending")
    let barrier = ConversationControllerBarrier()
    let model = comments { _ in
      await barrier.enter()
      return .text(Self.written)
    }
    model.follow(pending)
    #expect(await barrier.waitEnteredOrFinished())
    let before = model.generation
    model.clear()
    await barrier.release()
    try await Task.sleep(for: .milliseconds(100))
    #expect(model.text(for: pending) == nil && model.delivered == 0)
    #expect(model.generation != before)
  }

  @Test("Leaving stops the reads; coming back asks again")
  func pauseAndReturn() async throws {
    let pending = try feedback("pending")
    let barrier = ConversationControllerBarrier()
    var reads = 0
    let model = comments { _ in
      reads += 1
      if reads == 1 { await barrier.enter() }
      return .text(Self.written)
    }
    model.follow(pending)
    #expect(await barrier.waitEnteredOrFinished())
    model.pause()
    #expect(!model.isReading)
    await barrier.release()
    try await Task.sleep(for: .milliseconds(100))
    #expect(model.text(for: pending) == nil && reads == 1)
    model.follow(pending)
    try await settle { model.text(for: pending) != nil }
    #expect(model.text(for: pending) == Self.written && reads == 2)
  }

  #if canImport(UIKit)
    private func bound(_ feedback: Feedback) throws -> Feedback.Bound {
      let scope = Feedback.Scope(
        ownerID: "139f0000-0000-4000-8000-0000000000aa", sessionGeneration: 1,
        epoch: feedback.provenance.epoch)
      guard case .bubbles(.meal(let kind, let count), _) = feedback.content else { throw Offline() }
      return try #require(
        feedback.bound(
          to: .init(
            scope: scope, commandID: feedback.provenance.commandID,
            registrationID: feedback.original.registrationID, localDate: feedback.original.localDate,
            mealKind: kind, logIDs: (0..<count).map { _ in UUID().uuidString.lowercased() },
            admittedAt: feedback.provenance.observedAt), current: scope))
    }

    @Test("The same screen goes from waiting to the comment by itself; card and day stay")
    func rendering() async throws {
      let pending = try feedback("pending")
      let release = ConversationControllerBarrier()
      let model = comments { _ in
        await release.enter()
        return .text(Self.written)
      }
      let host = SignUpRenderingProbe.host(
        FlowConversationFeedbackBubbles(feedback: try bound(pending), english: false)
          .environment(model), width: 390, height: 800)
      defer { host.detach() }
      #expect(await release.waitEnteredOrFinished())
      let before = host.nodes().map(\.label)
      #expect(before.contains { $0.contains("Escrevendo um comentário") })
      #expect(!before.contains { $0.contains(Self.fixed) })
      #expect(before.contains { $0.contains("1.407") })
      await release.release()
      try await settle { model.delivered == 1 }
      let after = host.nodes().map(\.label)
      #expect(after.contains { $0.contains(Self.written) })
      #expect(!after.contains { $0.contains("Escrevendo um comentário") })
      #expect(after.contains { $0.contains("1.407") })
    }

    @Test("Outside the conversation nobody reads again: the text that came is shown")
    func renderingAlone() throws {
      let host = SignUpRenderingProbe.host(
        FlowConversationFeedbackBubbles(
          feedback: try bound(feedback("pending")), english: false), width: 390, height: 800)
      defer { host.detach() }
      #expect(host.nodes().contains { $0.label.contains(Self.fixed) })
    }
  #endif
}

// MARK: With the real history read

@MainActor extension FlowConversationJournalV3RuntimeTests {
  /// Every registration of one history page, with its comment in this state.
  private func page(_ data: Data, status: String, text: String) throws -> [String: Any] {
    var page = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    page["items"] = try #require(page["items"] as? [[String: Any]]).map { item in
      guard var outcome = item["outcome"] as? [String: Any],
        let feedback = outcome["feedback"] as? [String: Any],
        feedback["schema"] as? String == "conversation.feedback-presentation.v2"
      else { return item }
      var v3 = try ConversationFeedbackPresentationV3Tests.v3(feedback)
      var sections = try #require(v3["sections"] as? [[String: Any]])
      sections[2] = ["key": "education", "text": text, "facts": ["status": status]]
      v3["sections"] = sections
      outcome["feedback"] = v3
      var row = item
      row["outcome"] = outcome
      return row
    }
    return page
  }

  private static let written = "O arroz com o feijão segura a fome até o jantar."

  /// What the server answers about one registration.
  private enum Single: CaseIterable, Sendable { case known, unsupported, restricted, anotherRegistration }
  private nonisolated static func single(_ request: URLRequest, _ f: JournalV3HTTPFixture, _ mode: Single) throws
    -> ConversationHTTPReply?
  {
    let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
    guard let id = items.first(where: { $0.name == "comment" })?.value else { return nil }
    #expect(items.map(\.name) == ["comment", "kind"])
    let page = try #require(JSONSerialization.jsonObject(with: f.page) as? [String: Any])
    guard mode != .unsupported else {
      return .init(
        status: 422,
        body: try neutralData([
          "error": [
            "code": "conversation_journal_invalid_query", "message": "Closed query",
            "request_id": "neutral-runtime-unit-0001",
          ]
        ]), headers: ["Content-Type": "application/json"])
    }
    return try neutralHTTP([
      "schema": "conversation.registration-comment.v1",
      "auth_user_id": page["auth_user_id"]!, "owner_id": page["owner_id"]!,
      "epoch": page["epoch"]!, "observed_at": page["observed_at"]!,
      "registration_id": mode == .anotherRegistration ? UUID().uuidString.lowercased() : id,
      "kind": items[1].value!, "status": mode == .restricted ? "restricted" : "available",
      "text": mode == .restricted ? NSNull() as Any : Self.singleText as Any,
    ])
  }
  private nonisolated static let singleText = "O comentário veio sozinho, sem reler a conversa."

  /// The conversation reads ten entries; the wait for the comment, only one
  /// text, or five entries where the server cannot answer that.
  private func lateComment(_ f: JournalV3HTTPFixture, _ mode: Single = .unsupported) async throws
    -> FlowConversationModel
  {
    let pending = try neutralHTTP(page(f.page, status: "pending", text: "Texto fixo."))
    let ready = try neutralHTTP(page(f.page, status: "available", text: Self.written))
    await f.http.stub.respond { request, _ in
      if request.url?.path == "/api/mobile/v1/conversation/intakes/session" { return f.intakeSession }
      guard request.url?.path == "/api/mobile/v1/conversation/journal" else { return f.mealSession }
      if let reply = try Self.single(request, f, mode) { return reply }
      let limit = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?
        .first { $0.name == "limit" }?.value
      return limit == "10" ? pending : ready
    }
    let lease = await f.http.lifecycle.leaseForRequest()
    return try await FlowConversationSessionSource(
      transport: f.http.transport, lifecycle: f.http.lifecycle, media: nil, store: f.disk.store,
      keyVault: f.vault, editing: f.editing, neutralIntakeEnabled: true
    ).open(expectedUserID: lease.userID).model
  }
  private func arrival(_ model: FlowConversationModel) async throws {
    for _ in 0..<200 where model.pendingComments.delivered == 0 {
      try await Task.sleep(for: .milliseconds(50))
    }
  }

  @Test(arguments: Single.allCases) private func onlyTheWaitingCommentIsRead(_ mode: Single)
    async throws
  {
    let f = try await journalV3HTTPFixture()
    defer { f.disk.remove() }
    let model = try await lateComment(f, mode)
    await model.loadHistory()
    let entry = try #require(
      model.unifiedRows.first { model.unifiedHistory.feedback(for: $0) != nil })
    let bound = try #require(model.unifiedHistory.feedback(for: entry))
    let before = await f.http.stub.requests.count
    model.pendingComments.follow(bound.presentation)
    if mode == .anotherRegistration {
      // Never shown, and not a reason to give up: the next read asks again.
      for _ in 0..<200 where await f.http.stub.requests.count < before + 2 {
        try await Task.sleep(for: .milliseconds(50))
      }
      #expect(model.pendingComments.delivered == 0 && model.pendingComments.isReading)
      #expect(model.pendingComments.text(for: bound.presentation) == nil)
      await model.close()
      return
    }
    try await arrival(model)
    let text = model.pendingComments.text(for: bound.presentation)
    #expect(text == (mode == .known ? Self.singleText : Self.written))
    let asked = await f.http.stub.requests.dropFirst(before)
      .filter { $0.url?.path == "/api/mobile/v1/conversation/journal" }
      .map { $0.url?.query?.contains("comment=") == true }
    #expect(asked == (mode == .known ? [true] : [true, false]))
    await model.close()
  }

  @Test func withAnOldServerOnePageAnswersEveryWaitingBubble() async throws {
    let f = try await journalV3HTTPFixture()
    defer { f.disk.remove() }
    let model = try await lateComment(f, .unsupported)
    await model.loadHistory()
    let entry = try #require(
      model.unifiedRows.first { model.unifiedHistory.feedback(for: $0) != nil })
    let bound = try #require(model.unifiedHistory.feedback(for: entry))
    let before = await f.http.stub.requests.count
    model.pendingComments.follow(bound.presentation)
    model.pendingComments.follow(try FlowPendingCommentsTests().feedback("pending", kind: "workout"))
    try await arrival(model)
    #expect(model.pendingComments.text(for: bound.presentation) == Self.written)
    let pages = await f.http.stub.requests.dropFirst(before).filter {
      $0.url?.path == "/api/mobile/v1/conversation/journal"
        && $0.url?.query?.contains("comment=") != true
    }
    #expect(pages.count == 1)
    await model.close()
  }

  @Test func theLateCommentIsReadWithoutTouchingTheRowsAndAnAccountChangeForgetsIt() async throws {
    let f = try await journalV3HTTPFixture()
    defer { f.disk.remove() }
    let model = try await lateComment(f)
    await model.loadHistory()
    let rows = model.unifiedRows
    let entry = try #require(rows.first { model.unifiedHistory.feedback(for: $0) != nil })
    let bound = try #require(model.unifiedHistory.feedback(for: entry))
    #expect(model.pendingComments.text(for: bound.presentation) == nil)

    model.pendingComments.follow(bound.presentation)
    try await arrival(model)
    #expect(model.pendingComments.text(for: bound.presentation) == Self.written)
    #expect(model.unifiedRows.map(\.eventID) == rows.map(\.eventID))
    #expect(model.unifiedHistory.feedback(for: entry) == bound)
    #expect(!model.unifiedHistoryUnavailable && model.savedEffectRevision == 0)
    #expect(await f.http.stub.requests.allSatisfy { $0.httpMethod == "GET" })

    // Another epoch of the same login is another identity: nothing is kept.
    let reply = try #require(
      JSONSerialization.jsonObject(with: f.mealSession.body) as? [String: Any])
    var session = try #require(reply["data"] as? [String: Any])
    session["epoch"] = UUID().uuidString.lowercased()
    let other = try neutralHTTP(session)
    await f.http.stub.respond { request, _ in
      request.url?.path == "/api/mobile/v1/conversation/session" ? other : f.intakeSession
    }
    let generation = model.pendingComments.generation
    await model.refresh()
    #expect(model.failure == nil)
    #expect(model.pendingComments.generation != generation)
    #expect(model.pendingComments.text(for: bound.presentation) == nil)
    await model.close()
  }

  #if canImport(UIKit)
    @Test func theOpenConversationShowsTheCommentByItselfAndStopsReadingWhenItCloses() async throws {
      let f = try await journalV3HTTPFixture()
      defer { f.disk.remove() }
      let model = try await lateComment(f)
      // The AX probe cannot read inside a ScrollView: the waiting line is
      // found by its native motion view, the only one once the page is in.
      let host = PremiumRenderingTestSupport.liveAccessibilityHost(
        FlowConversationView(model: model)
          .environment(\.locale, Locale(identifier: "pt_BR")).environment(\.scenePhase, .active),
        width: 390)
      defer { host.detach() }
      for _ in 0..<200 where !model.pendingComments.isReading {
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(model.pendingComments.isReading)
      #expect(!model.isLoadingUnifiedHistory)
      #expect(host.nativeViews(FlowLoaderMotionView.self).count == 1)
      try await arrival(model)
      for _ in 0..<100 where !host.nativeViews(FlowLoaderMotionView.self).isEmpty {
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(host.nativeViews(FlowLoaderMotionView.self).isEmpty)
      #expect(!model.pendingComments.isReading)

      let entry = try #require(model.unifiedRows.first { model.unifiedHistory.feedback(for: $0) != nil })
      let bound = try #require(model.unifiedHistory.feedback(for: entry))
      model.pendingComments.clear()
      model.pendingComments.follow(bound.presentation)
      #expect(model.pendingComments.isReading)
      model.pauseReadsForDisappear()
      #expect(!model.pendingComments.isReading)
      await model.close()
    }
  #endif
}
