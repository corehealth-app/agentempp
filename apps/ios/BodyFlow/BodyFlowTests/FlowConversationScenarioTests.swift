import Foundation
import Testing

@testable import BodyFlow

#if DEBUG
/// Each Debug conversation scenario opens the real model against the stand-in
/// server and reaches the state its name promises.
@MainActor @Suite("Flow conversation scenarios", .serialized)
struct FlowConversationScenarioTests {
  private static let report = "Tomei 200 mL de leite integral com uma medida de whey"

  private func open(_ scenario: FlowConversationScenario, delay: Duration? = nil) async throws
    -> (FlowConversationScenarioHost, FlowNeutralIntakeModel)
  {
    let host = try await FlowConversationScenarioHost.open(scenario, delay: delay)
    // What the conversation view does when it appears.
    await host.model.resumeConversationView()
    return (host, try #require(host.model.neutralIntake))
  }

  @Test func argumentsNameAScenarioOnlyInAUITestLaunch() {
    let named = ["--ui-testing", "--ui-testing-flow-conversation=sem-internet"]
    #expect(FlowConversationScenario.resolve(arguments: named) == .semInternet)
    #expect(FlowConversationScenario.resolve(arguments: Array(named.dropFirst())) == nil)
    #expect(
      FlowConversationScenario.resolve(
        arguments: ["--ui-testing", "--ui-testing-flow-conversation=outra"]) == nil)
    #expect(FlowConversationScenario.delay(arguments: named) == nil)
    #expect(
      FlowConversationScenario.delay(
        arguments: named + ["--ui-testing-flow-conversation-delay=2.5"]) == .milliseconds(2500))
    for scenario in FlowConversationScenario.allCases {
      let arguments = [
        "--ui-testing", AppNavigationLayout.previewArgument,
        FlowConversationScenario.argumentPrefix + scenario.rawValue,
      ]
      #expect(FlowConversationScenarioLaunch(arguments: arguments, mode: .demo).scenario == scenario)
      #expect(
        FlowConversationScenarioLaunch(arguments: arguments, mode: .releaseUnavailable).scenario
          == nil)
      #expect(
        FlowConversationScenarioLaunch(
          arguments: arguments.filter { $0 != AppNavigationLayout.previewArgument }, mode: .demo
        ).scenario == nil)
      // The five tabs opened on the Flow home also host the fixture
      // conversation, in the demonstration only.
      let flowHome = arguments.filter { $0 != AppNavigationLayout.previewArgument }
        + [FlowConversationScenarioLaunch.flowHomeArgument]
      #expect(FlowConversationScenarioLaunch(arguments: flowHome, mode: .demo).scenario == scenario)
      #expect(
        FlowConversationScenarioLaunch(arguments: flowHome, mode: .releaseUnavailable).scenario
          == nil)
    }
  }

  @Test func emptyConversationHasNoRows() async throws {
    let (host, intake) = try await open(.vazia)
    #expect(host.model.unifiedRows.isEmpty && !host.model.unifiedHistoryUnavailable)
    #expect(intake.savedRows.isEmpty && intake.pendingRows.isEmpty && intake.terminalRows.isEmpty)
    #expect(intake.isVisible && host.model.captureContext != nil)
    await host.close()
  }

  @Test func historyShowsEarlierReportsOfEveryKind() async throws {
    let (host, intake) = try await open(.historico)
    let rows = host.model.unifiedRows
    #expect(!host.model.unifiedHistoryUnavailable && rows.count == 8)
    #expect(rows.contains { $0.status == .registered && $0.kind == .intake })
    #expect(rows.contains { $0.status == .notRecorded })
    #expect(rows.filter { host.model.unifiedHistory.feedback(for: $0) != nil }.count >= 2)
    #expect(intake.savedRows.isEmpty && intake.pendingRows.isEmpty)
    await host.close()
  }

  @Test func pullToRefreshKeepsTheTranscriptAndTheComposer() async throws {
    let (host, intake) = try await open(.historico)
    #expect(host.model.unifiedRows.count == 8)
    await host.model.refreshConversation()
    #expect(host.model.failure == nil)
    #expect(!host.model.unifiedHistoryUnavailable)
    #expect(host.model.unifiedRows.count == 8)
    #expect(intake.isVisible && host.model.captureContext != nil)
    await host.close()
  }

  @Test func savedScenarioRegistersOneMealWithItsCard() async throws {
    let (host, intake) = try await open(.salva)
    await host.send(Self.report)
    #expect(intake.failure == nil && intake.pendingRows.isEmpty && intake.terminalRows.isEmpty)
    #expect(intake.savedRows.count == 1)
    #expect(intake.savedRows.first?.feedback != nil)
    #expect(host.model.savedEffectRevision == 1)
    await host.model.loadHistory()
    #expect(!host.model.unifiedHistoryUnavailable && host.model.unifiedRows.count == 1)
    let row = try #require(host.model.unifiedRows.first)
    #expect(row.status == .registered)
    // The card the person ends up seeing is the journal row with its commentary.
    #expect(host.model.unifiedHistory.feedback(for: row) != nil)
    await host.close()
  }

  @Test func sendingScenarioStaysBusyUntilTheAnswerArrives() async throws {
    let (host, intake) = try await open(.enviando, delay: .milliseconds(1200))
    let sending = Task { await host.send(Self.report) }
    try await Task.sleep(for: .milliseconds(400))
    #expect(intake.isWorking && intake.savedRows.isEmpty)
    await sending.value
    #expect(!intake.isWorking && intake.savedRows.count == 1)
    await host.close()
  }

  @Test func questionScenarioAsksWithoutRegistering() async throws {
    let (host, intake) = try await open(.pergunta)
    await host.send("Arroz")
    #expect(intake.savedRows.isEmpty && host.model.savedEffectRevision == 0)
    // The report stays pending, with the question it has to answer.
    let row = try #require(intake.pendingRows.first)
    let state = try #require(intake.state(intakeID: row.input.intakeID))
    #expect(intake.pendingRows.count == 1 && state.status == .clarificationRequired)
    #expect(state.question?.text == FlowConversationScenarioServer.clarificationQuestion)
    await host.close()
  }

  @Test func conversationScenarioAnswersWithoutRegistering() async throws {
    let (host, intake) = try await open(.conversa)
    await host.send("O que eu registrei hoje?")
    let row = try #require(intake.terminalRows.first)
    #expect(intake.savedRows.isEmpty && row.response.status == .notRecorded)
    #expect(intake.turnReply(intakeID: row.id) == FlowConversationScenarioServer.conversationAnswer)
    await host.close()
  }

  @Test func offlineScenarioKeepsTheReportPendingAndUnsaved() async throws {
    let (host, intake) = try await open(.semInternet)
    await host.send(Self.report)
    #expect(intake.savedRows.isEmpty && intake.terminalRows.isEmpty)
    // Kept on this device and not sent: the conversation waits for a connection.
    #expect(intake.failure == .offline && intake.offlineQueuedCount == 1)
    #expect(host.model.savedEffectRevision == 0)
    #expect(
      await host.server.requestLog.contains("POST /api/mobile/v1/conversation/intakes") == false)
    await host.close()
  }

  @Test func pendingScenarioWaitsThenSettlesOnALaterCheck() async throws {
    let (host, intake) = try await open(.pendente)
    await host.send(Self.report)
    let row = try #require(intake.pendingRows.first)
    #expect(intake.pendingRows.count == 1 && intake.savedRows.isEmpty)
    #expect(intake.state(intakeID: row.input.intakeID)?.status == .pending)
    for _ in 0..<3 where intake.savedRows.isEmpty {
      await intake.reconcile(intakeID: row.input.intakeID)
    }
    #expect(intake.savedRows.count == 1 && intake.pendingRows.isEmpty)
    await host.close()
  }

  @Test func uncertainDeliveryIsRecoveredFromTheServerNotRepeated() async throws {
    let (host, intake) = try await open(.entregaIncerta)
    await host.send(Self.report)
    if intake.savedRows.isEmpty {
      let row = try #require(intake.pendingRows.first)
      await intake.reconcile(intakeID: row.input.intakeID)
    }
    #expect(intake.savedRows.count == 1 && intake.pendingRows.isEmpty)
    let posts = await host.server.requestLog.filter {
      $0 == "POST /api/mobile/v1/conversation/intakes"
    }
    #expect(posts.count == 1)
    await host.close()
  }

  @Test func photoScenarioUploadsAndRegistersTheReport() async throws {
    let (host, intake) = try await open(.foto)
    let bytes = DemoMealCamera.samplePhoto()
    let file = try host.staging.stage(bytes, fileExtension: "jpg")
    try host.model.attach(
      .init(
        fileURL: file, kind: .conversationPhoto, mimeType: "image/jpeg", sizeBytes: bytes.count,
        duration: nil, channel: .camera), expectedContext: #require(host.model.captureContext))
    #expect(intake.attachment != nil)
    await intake.submit()
    #expect(intake.failure == nil && intake.savedRows.count == 1)
    let log = await host.server.requestLog
    #expect(log.contains("POST /api/mobile/v1/media"))
    #expect(log.contains { $0.hasSuffix("/process") })
    await host.close()
  }
}
#endif
