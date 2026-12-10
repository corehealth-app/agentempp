import Foundation
import Testing

@testable import BodyFlow

#if canImport(UIKit)
  import SwiftUI
  import UIKit

  @MainActor @Suite("Cold reopened actual historical content")
  struct FlowConversationJournalV3RenderingTests {
    @Test func photoReviewGroupsFiveUncertainItemsIntoOneCard() {
      let questions: [ConversationMealGroupSnapshot.PhotoQuestion] = [
        .init(id: 0, name: "carne bovina grelhada em tiras", estimatedQuantityG: 90),
        .init(id: 1, name: "batata rústica assada", estimatedQuantityG: 80),
        .init(id: 2, name: "tomate", estimatedQuantityG: 50),
        .init(id: 3, name: "alface crespa", estimatedQuantityG: 30),
        .init(id: 4, name: "suco de laranja natural", estimatedQuantityG: 250),
      ]
      let host = SignUpRenderingProbe.host(
        FlowConversationPhotoReviewContent(questions: questions, english: false, canAnswer: true) { _ in },
        width: 390, height: 600)
      defer { host.detach() }
      let nodes = host.nodes()
      #expect(nodes.filter { $0.label.contains("Revisar 5 itens da foto") }.count == 1)
      #expect(!nodes.contains { $0.label.contains("Era suco de laranja natural?") })
    }

    @Test(arguments: [false, true])
    func ambiguousOriginalAttachmentShowsAnActionableQuestionWithoutAFailureHeading(
      _ english: Bool
    ) throws {
      var journal = try publicJournalV3Pages()[7]
      var items = try #require(journal["items"] as? [[String: Any]])
      var outcome = try #require(items[0]["outcome"] as? [String: Any])
      outcome["reason"] = "ambiguous"
      items[0]["outcome"] = outcome
      items[0]["input"] = ["channel": "media", "caption": NSNull()]
      journal["items"] = items
      let entry = try #require(decodePublicJournalV3(journal).items.first)
      #expect(entry.status == .notRecorded && entry.record == nil && entry.question == nil)

      let host = SignUpRenderingProbe.host(
        FlowConversationJournalV3Content(entry: entry, feedback: nil, english: english),
        width: 390, height: 500)
      defer { host.detach() }
      let nodes = host.nodes()
      let question = english
        ? "I couldn't identify the meal with confidence. What did you eat, and how much?"
        : "Não consegui identificar a refeição com segurança. O que você comeu e em que quantidade?"
      #expect(nodes.contains { $0.label == question })
      #expect(!nodes.contains { $0.identifier == "conversation.journal3.status" })
      #expect(!nodes.contains { $0.identifier == "conversation.neutral.answer-meal" })
    }

    @Test(arguments: [false, true])
    func reopenedUncertainDeliveryStaysWithItsOriginal(_ originalIsLoaded: Bool) async throws {
      let fixture = try await neutralVisibleFixture(loseFirstPost: true)
      defer { fixture.disk.remove() }
      let banana = "Hoje eu comi cem gramas de banana na ceia."
      let recent = "Qual foi meu último treino?"
      let first = try await FlowConversationModel.open(
        transport: fixture.http.transport, lifecycle: fixture.http.lifecycle, store: fixture.disk.store,
        keyVault: fixture.vault, historyVersion: .v3, neutralIntakeEnabled: true)
      let neutral = try #require(first.neutralIntake)
      neutral.composer = banana
      await neutral.submit()
      let pending = try #require(neutral.pendingRows.first)
      await first.close()

      func row(id: UUID, at: String, text: String, status: String) -> [String: Any] {
        let intake = id.uuidString.lowercased()
        return [
          "event_id": "intake/\(intake)", "at": at, "thread_id": intake, "kind": "intake",
          "lineage": [
            "kind": "intake", "intake_id": intake, "command_id": NSNull(),
            "parent_command_id": NSNull(), "origin_epoch": pending.epoch.uuidString.lowercased(),
          ],
          "input": ["channel": "text", "text": text],
          "outcome": ["status": status, "feedback": NSNull()],
        ]
      }
      var rows = [row(id: UUID(), at: "2026-11-05T13:00:00.000000Z", text: recent,
                      status: "not_recorded")]
      if originalIsLoaded {
        rows.append(row(id: pending.input.intakeID, at: "2026-11-04T12:00:00.000000Z",
                        text: banana, status: "pending"))
      }
      let lease = await fixture.http.lifecycle.leaseForRequest()
      let page = try neutralHTTP([
        "schema": "conversation.journal-page.v3", "mode": "historical",
        "auth_user_id": lease.userID, "owner_id": pending.ownerID.uuidString.lowercased(),
        "epoch": pending.epoch.uuidString.lowercased(), "observed_at": "2026-11-05T14:00:00.000000Z",
        "items": rows, "has_more": false, "next_cursor": NSNull(),
      ])
      await fixture.http.stub.respond { request, _ in
        if request.url?.path == "/api/mobile/v1/conversation/journal" { return page }
        return try await fixture.server.reply(request)
      }

      let reopened = try await FlowConversationModel.open(
        transport: fixture.http.transport, lifecycle: fixture.http.lifecycle, store: fixture.disk.store,
        keyVault: fixture.vault, historyVersion: .v3, neutralIntakeEnabled: true)
      defer { reopened.invalidateSynchronously() }
      await reopened.loadHistory()
      #expect(reopened.unifiedRows.count == rows.count)
      // Probe the real transcript content directly because the native AX
      // probe cannot read SwiftUI ScrollView descendants.
      let host = SignUpRenderingProbe.host(
        VStack { FlowConversationView(model: reopened).transcriptRows(english: false) }
          .environment(\.locale, Locale(identifier: "pt_BR")),
        width: 390, height: 1000)
      defer { host.detach() }
      let nodes = host.nodes()
      let newest = try #require(nodes.first { $0.label == recent })
      let warnings = nodes.filter { $0.label.contains("Não sei se a mensagem chegou") }
      if originalIsLoaded {
        let original = try #require(nodes.first { $0.label == banana })
        let warning = try #require(warnings.first)
        // The row is checked automatically (read-only) instead of a button.
        let action = try #require(
          nodes.first { $0.label == FlowCopy.checkingIfItArrived.text(english: false) })
        #expect(warnings.count == 1 && nodes.filter { $0.label == banana }.count == 1)
        #expect(original.frame.minY < warning.frame.minY && action.frame.maxY < newest.frame.minY)
      } else {
        let earlier = try #require(nodes.first { $0.label == "Mensagens anteriores para revisar" })
        #expect(warnings.isEmpty && earlier.frame.maxY < newest.frame.minY)
        #expect(!nodes.contains { $0.label == banana })
      }
      #expect(await fixture.http.stub.requests.filter { $0.httpMethod == "POST" }.count == 1)
      await reopened.close()
    }

    @Test
    func showsTheConversationLoaderDuringAnEmptyHistoryRefresh() async throws {
      let fixture = try await journalV3HTTPFixture()
      defer { fixture.disk.remove() }
      var empty = try #require(
        JSONSerialization.jsonObject(with: fixture.page) as? [String: Any])
      empty["items"] = []
      empty["has_more"] = false
      empty["next_cursor"] = NSNull()
      let lease = await fixture.http.lifecycle.leaseForRequest()
      let session = try await FlowConversationSessionSource(
        transport: fixture.http.transport, lifecycle: fixture.http.lifecycle, media: nil,
        store: fixture.disk.store, keyVault: fixture.vault, editing: fixture.editing,
        neutralIntakeEnabled: true
      ).open(expectedUserID: lease.userID)
      defer { session.invalidateSynchronously() }
      let emptyReply = try neutralHTTP(empty)
      await fixture.http.stub.respond { request, _ in
        switch request.url?.path {
        case "/api/mobile/v1/conversation/journal": return emptyReply
        case "/api/mobile/v1/conversation/intakes/session": return fixture.intakeSession
        default: return fixture.mealSession
        }
      }
      let model = session.model
      let host = PremiumRenderingTestSupport.liveAccessibilityHost(
        FlowConversationView(model: model)
          .environment(\.locale, Locale(identifier: "pt_BR"))
          .environment(\.bodyFlowReduceMotion, false)
          .environment(\.scenePhase, .active),
        width: 390)
      defer { host.detach() }
      for _ in 0..<100 {
        if await fixture.http.stub.requests.contains(where: {
          $0.url?.path == "/api/mobile/v1/conversation/journal"
        }), !model.isLoadingUnifiedHistory, host.nativeViews(FlowLoaderMotionView.self).isEmpty {
          break
        }
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(model.unifiedRows.isEmpty && !model.isLoadingUnifiedHistory)
      #expect(host.nativeViews(FlowLoaderMotionView.self).isEmpty)

      let next = try #require(
        JSONSerialization.jsonObject(with: fixture.page) as? [String: Any])
      let reply = try neutralHTTP(next)
      let loading = ConversationControllerBarrier()
      await fixture.http.stub.respond { request, _ in
        switch request.url?.path {
        case "/api/mobile/v1/conversation/journal":
          await loading.enter()
          return reply
        case "/api/mobile/v1/conversation/intakes/session":
          return fixture.intakeSession
        default:
          return fixture.mealSession
        }
      }
      let refresh = Task {
        await model.loadHistory()
        await loading.finish()
      }
      #expect(await loading.waitEnteredOrFinished())
      #expect(model.unifiedRows.isEmpty && model.isLoadingUnifiedHistory)
      try? await Task.sleep(for: .milliseconds(200))
      #expect(host.nativeViews(FlowLoaderMotionView.self).count == 1)
      await loading.release()
      await refresh.value
      #expect(!model.isLoadingUnifiedHistory && model.unifiedRows.count == 1)
    }

    @Test
    func reopenedConversationReplyRendersEmphasisWithoutMarkupOrLinks() throws {
      var page = try journalV3PendingUnit(publicJournalV3Pages()[0], child: nil, reason: "question")
      var rows = try #require(page["items"] as? [[String: Any]])
      rows[0]["outcome"] = [
        "status": "not_recorded", "feedback": NSNull(), "reason": "question",
        "turn_reply": [
          "schema": "conversation.turn-reply.v1",
          "text": "Caminhada **leve**, com **43 kcal** estimadas.\n\nVeja [o resumo](https://example.invalid).",
        ],
      ]
      page["items"] = rows
      let decoder = JSONDecoder()
      ConversationTurnReplySelection.configure(decoder, requested: true, echo: "1")
      let decoded = try decoder.decode(
        ConversationJournalV3PageSnapshot.self, from: JSONSerialization.data(withJSONObject: page))
      let entry = try #require(decoded.items.first)
      let host = SignUpRenderingProbe.host(
        FlowConversationJournalV3Content(entry: entry, feedback: nil, english: false),
        width: 390, height: 800)
      defer { host.detach() }
      let nodes = host.nodes()
      let reply = try #require(nodes.first { $0.identifier == "conversation.turn.reply" })
      #expect(reply.label == "Caminhada leve, com 43 kcal estimadas.\n\nVeja o resumo.")
      let formatted = FlowChatPresentation.turnReplyText(try #require(entry.turnReply))
      #expect(formatted.runs.allSatisfy { $0.link == nil })
      #expect(formatted.runs.contains {
        $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
      })
    }

    @Test(arguments: [false, true])
    func reopenedWorkoutRendersCompactReplyWithSixDetailsAndNoWriteActions(_ english: Bool)
      async throws
    {
      let f = try await journalV3HTTPFixture()
      defer { f.disk.remove() }
      let lease = await f.http.lifecycle.leaseForRequest()
      let source = FlowConversationSessionSource(
        transport: f.http.transport, lifecycle: f.http.lifecycle, media: nil, store: f.disk.store,
        keyVault: f.vault,
        editing: .init(
          store: .init(directory: f.disk.directory),
          keyVault: .init(
            service: ConversationMealEditOutboxSession.keychainService,
            security: OutboxKeychainFake())),
        neutralIntakeEnabled: true)
      let first = try await source.open(expectedUserID: lease.userID)
      await first.model.loadHistory()
      #expect(first.model.unifiedRows.count == 1)
      await first.close()
      let reopened = try await source.open(expectedUserID: lease.userID)
      await reopened.model.loadHistory()
      defer { reopened.invalidateSynchronously() }
      let entry = try #require(reopened.model.unifiedRows.first)
      let feedback = try #require(reopened.model.unifiedHistory.feedback(for: entry))
      let host = SignUpRenderingProbe.host(
        FlowConversationJournalV3Content(entry: entry, feedback: feedback, english: english)
          .environment(\.locale, Locale(identifier: english ? "en_US" : "pt_BR")), width: 390,
        height: 2400)
      defer { host.detach() }
      let nodes = host.nodes()
      #expect(
        nodes.contains {
          $0.label.contains(english ? "Activity registered" : "Atividade registrada")
        })
      #expect(nodes.contains { $0.label.contains("30 min") })
      #expect(nodes.contains { $0.identifier == "conversation.feedback.details" })
      #expect(!nodes.contains { $0.identifier.hasPrefix("conversation.feedback.section.") })
      guard case .v3Sections(_, let sections) = feedback.presentation.content else {
        Issue.record("Missing sections")
        return
      }
      #expect(sections.map(\.key) == [.saved, .items, .summary, .day, .block, .education])
      let details = SignUpRenderingProbe.host(
        ConversationFeedbackPresentationView(feedback: feedback)
          .environment(\.locale, Locale(identifier: english ? "en_US" : "pt_BR")),
        width: 390, height: 2400)
      defer { details.detach() }
      for section in sections {
        let node = try #require(
          details.nodes().first {
            $0.identifier == "conversation.feedback.section." + section.key.rawValue })
        #expect(node.label == section.text && node.frame.width > 0 && node.frame.height > 0)
      }
      #expect(
        !nodes.contains {
          $0.identifier.contains("undo") || $0.identifier.contains("continue")
            || $0.identifier.contains("reply.answer")
        })
      #expect(reopened.model.savedEffectRevision == 0)
      #expect(
        await f.http.stub.requests.allSatisfy { $0.httpMethod == "GET" && $0.httpBody == nil })
      await reopened.close()
    }
    @Test(arguments: [false, true])
    func nullableEnergyAndObservedQuestionsRenderWithoutInventingZeroOrLease(_ english: Bool) throws
    {
      let entry = try decodePublicJournalV3(publicJournalV3Pages()[0]).items[0]
      let host = SignUpRenderingProbe.host(
        FlowConversationJournalV3Content(entry: entry, feedback: nil, english: english), width: 390,
        height: 800)
      defer { host.detach() }
      let nodes = host.nodes()
      #expect(
        nodes.contains {
          $0.label.contains(
            english ? "Energy expenditure unavailable" : "Gasto energético indisponível")
        })
      #expect(!nodes.contains { $0.label.contains("0 kcal") })
      #expect(
        !nodes.contains {
          $0.label.contains(
            english ? "original attachment is unavailable" : "anexo original está indisponível")
        })
      let question = try decodePublicJournalV3(publicJournalV3Pages()[2]).items.first {
        $0.kind == .reply
      }!
      let questionHost = SignUpRenderingProbe.host(
        FlowConversationJournalV3Content(entry: question, feedback: nil, english: english),
        width: 390, height: 900)
      defer { questionHost.detach() }
      let questionNodes = questionHost.nodes()
      let questionBubble = try #require(questionNodes.first {
        $0.label.contains(english ? "Which meal was it?" : "Qual foi a refeição?")
      })
      let answerBubble = try #require(questionNodes.first {
        $0.identifier == "conversation.journal3.source"
      })
      #expect(questionBubble.frame.minY < answerBubble.frame.minY)
      #expect(
        !questionNodes.contains {
          $0.label.contains(
            english
              ? "Observed question, for reference only."
              : "Pergunta observada, apenas para consulta.")
        })
      #expect(
        !questionNodes.contains {
          $0.identifier.contains("reply.answer") || $0.identifier.contains("continue")
        })

    }
    @Test func completedMealKeepsOriginalSourceWithoutStaleFailure() throws {
      let pages = try publicJournalV3Pages()
      let entries = try decodePublicJournalV3(pages[5]).items
      let report = try #require(entries.first { $0.kind == .report })
      let original = try #require(try decodePublicJournalV3(pages[7]).items.first)
      let completedMeals = FlowConversationJournalV3Presentation.CompletedMeals(entries: entries)
      #expect(!completedMeals.showsOutcome(for: original))
      #expect(!completedMeals.showsOutcome(for: report))
      let incomplete = FlowConversationJournalV3Presentation.CompletedMeals(entries: [original])
      #expect(incomplete.showsOutcome(for: original))
      let host = SignUpRenderingProbe.host(
        FlowConversationJournalV3Content(
          entry: original, feedback: nil, english: false,
          showsOutcome: completedMeals.showsOutcome(for: original)),
        width: 390, height: 700)
      defer { host.detach() }
      let nodes = host.nodes()
      #expect(nodes.contains { $0.identifier == "conversation.journal3.source" })
      #expect(!nodes.contains { $0.identifier == "conversation.journal3.status" })
    }

    @Test(arguments: ["saved", "save_undone", "registration_undone"])
    func actualHistoricalEditVariantsRemainReadonlyInPTEN(_ change: String) throws {
      let entry = try decodePublicJournalV3(journalV3EditPageUnit(change: change)).items[0]
      for english in [false, true] {
        let host = SignUpRenderingProbe.host(
          FlowConversationJournalV3Content(entry: entry, feedback: nil, english: english),
          width: 390, height: 700)
        let nodes = host.nodes()
        let expected =
          english
          ? (change == "saved"
            ? "Meal updated"
            : change == "save_undone" ? "Meal change undone" : "Meal registration undone")
          : (change == "saved"
            ? "Refeição atualizada"
            : change == "save_undone"
              ? "Alteração de refeição desfeita" : "Registro de refeição desfeito")
        #expect(nodes.contains { $0.label.contains(expected) })
        #expect(
          !nodes.contains {
            $0.identifier.contains("meal.undo") || $0.identifier.contains("meal.edit")
              || $0.identifier.contains("continue")
          })
        host.detach()
      }
    }
  }
#endif
