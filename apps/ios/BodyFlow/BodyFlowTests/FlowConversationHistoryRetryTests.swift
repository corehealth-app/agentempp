import Foundation
import Testing

@testable import BodyFlow

#if canImport(UIKit)
  import SwiftUI

  @MainActor @Suite("Explicit recovery of unavailable conversation history", .serialized)
  struct FlowConversationHistoryRetryTests {
    private actor FirstSessionAttempt {
      private var isFirst = true

      func consume() -> Bool {
        defer { isFirst = false }
        return isFirst
      }
    }

    @Test(arguments: [URLError.Code.networkConnectionLost, .timedOut])
    func openingFromALunchReminderRecoversTheConversationAfterASingleTransportFailure(
      _ transportFailure: URLError.Code
    ) async throws {
      let f = try await journalV3HTTPFixture()
      defer { f.disk.remove() }
      let lease = await f.http.lifecycle.leaseForRequest()
      let session = try await FlowConversationSessionSource(
        transport: f.http.transport, lifecycle: f.http.lifecycle, media: nil, store: f.disk.store,
        keyVault: f.vault, neutralIntakeEnabled: true
      ).open(expectedUserID: lease.userID)
      defer { session.invalidateSynchronously() }
      let before = await f.http.stub.requests.count
      let noticeID = UUID()
      let notice = try neutralHTTP([
        "id": noticeID.uuidString.lowercased(), "local_date": "2026-12-01",
        "meal_type": "almoco", "state": "pending",
      ])
      let page = try neutralHTTP(JSONSerialization.jsonObject(with: f.page))
      let first = FirstSessionAttempt()
      let sessionPath = "/api/mobile/v1/conversation/session"
      let noticePath = "/api/mobile/v1/conversation/meal-reminders/\(noticeID.uuidString.lowercased())"
      await f.http.stub.respond { request, _ in
        switch request.url?.path {
        case sessionPath:
          if await first.consume() { throw URLError(transportFailure) }
          return f.mealSession
        case noticePath: return notice
        case "/api/mobile/v1/conversation/journal": return page
        case "/api/mobile/v1/conversation/intakes/session": return f.intakeSession
        default: return .failure(404, "unsupported_fixture_path")
        }
      }
      let reminder = FlowMealReminderModel {
        MobileFlowMealReminderRepository(transport: f.http.transport.scoped(to: lease))
      }
      reminder.open(noticeID)
      async let openConversation: Void = session.model.refreshConversation()
      await reminder.refresh()
      await openConversation

      #expect(reminder.reminder?.mealType == .lunch)
      #expect(session.model.failure == nil)
      #expect(session.model.unifiedRows.count == 1)
      #expect(session.model.neutralIntake?.isVisible == true)
      let reads = await f.http.stub.requests.dropFirst(before)
      #expect(reads.filter { $0.url?.path == sessionPath }.count == 2)
      #expect(reads.filter { $0.url?.path == noticePath }.count == 1)
      #expect(reads.allSatisfy { $0.httpMethod == "GET" && $0.httpBody == nil })
      #expect(session.model.savedEffectRevision == 0)
      await session.close()
    }

    @Test(arguments: [false, true])
    func failedHistoryOffersAnEnabledReadRetryInTheActualRecoveryContent(_ english: Bool) async throws {
      let f = try await journalV3HTTPFixture()
      defer { f.disk.remove() }
      await f.http.stub.respond { request, _ in
        if request.url?.path == "/api/mobile/v1/conversation/journal" {
          return .failure(503, "conversation_journal_unavailable")
        }
        if request.url?.path == "/api/mobile/v1/conversation/intakes/session" {
          return f.intakeSession
        }
        return f.mealSession
      }
      let lease = await f.http.lifecycle.leaseForRequest()
      let session = try await FlowConversationSessionSource(
        transport: f.http.transport, lifecycle: f.http.lifecycle, media: nil, store: f.disk.store,
        keyVault: f.vault, neutralIntakeEnabled: true
      ).open(expectedUserID: lease.userID)
      defer { session.invalidateSynchronously() }
      await session.model.loadHistory()
      #expect(session.model.unifiedHistoryUnavailable && session.model.unifiedRows.isEmpty)
      let host = SignUpRenderingProbe.host(
        FlowConversationHistoryRecoveryContent(model: session.model, english: english),
        width: 390, height: 800)
      defer { host.detach() }
      let nodes = host.nodes()
      #expect(nodes.contains { $0.label.contains(english
        ? "History is unavailable right now." : "O histórico está indisponível no momento.") })
      let node = try #require(nodes.first { $0.identifier == "conversation.history.retry" })
      #expect(node.label == (english ? "Retry history" : "Tentar carregar histórico novamente"))
      #expect(node.isEnabled && node.frame.width > 0 && node.frame.height > 0)
      #expect(await f.http.stub.requests.allSatisfy { $0.httpMethod == "GET" })
      #expect(session.model.savedEffectRevision == 0)
      await session.close()
    }

    @Test func retryRestoresHistoryWithoutWritingAndClosedSessionCannotRetry() async throws {
      let f = try await journalV3HTTPFixture()
      defer { f.disk.remove() }
      await f.http.stub.respond { request, _ in
        if request.url?.path == "/api/mobile/v1/conversation/journal" {
          return .failure(503, "conversation_journal_unavailable")
        }
        if request.url?.path == "/api/mobile/v1/conversation/intakes/session" {
          return f.intakeSession
        }
        return f.mealSession
      }
      let lease = await f.http.lifecycle.leaseForRequest()
      let session = try await FlowConversationSessionSource(
        transport: f.http.transport, lifecycle: f.http.lifecycle, media: nil, store: f.disk.store,
        keyVault: f.vault, neutralIntakeEnabled: true
      ).open(expectedUserID: lease.userID)
      await session.model.loadHistory()
      #expect(session.model.unifiedHistoryUnavailable && session.model.unifiedRows.isEmpty)
      let page = try neutralHTTP(JSONSerialization.jsonObject(with: f.page))
      await f.http.stub.respond { _, _ in page }
      await session.model.loadHistory()
      #expect(!session.model.unifiedHistoryUnavailable && session.model.unifiedRows.count == 1)
      let original = try #require(session.model.unifiedRows.first)
      #expect(session.model.unifiedHistory.feedback(for: original) != nil)
      await session.model.loadHistory()
      #expect(session.model.unifiedRows.map(\.eventID) == [original.eventID])
      #expect(session.model.savedEffectRevision == 0)
      let reads = await f.http.stub.requests
      #expect(reads.filter { $0.url?.path == "/api/mobile/v1/conversation/journal" }.count == 3)
      #expect(reads.allSatisfy { $0.httpMethod == "GET" && $0.httpBody == nil })
      await session.close()
      await session.model.loadHistory()
      #expect(session.model.unifiedRows.isEmpty)
      #expect(await f.http.stub.requests.count == reads.count)
    }
  }
#endif
