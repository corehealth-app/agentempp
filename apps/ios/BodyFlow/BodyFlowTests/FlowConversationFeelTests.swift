import SwiftUI
import Testing

@testable import BodyFlow

@MainActor @Suite("The conversation answers the finger")
struct FlowConversationFeelTests {
  @Test func scrollingDismissesTheKeyboardAtOnce() {
    #expect(
      String(describing: FlowConversationFeel.keyboardDismissal)
        == String(describing: ScrollDismissesKeyboardMode.immediately))
  }

  @Test func onlyANewRegistrationVibratesAndCelebrates() {
    // Revision 0 is the opened conversation: nothing plays on a read.
    #expect(FlowConversationFeel.result(revision: 0) == nil)
    #expect(FlowConversationFeel.celebration(revision: 0, latest: nil) == nil)
    #expect(FlowConversationFeel.result(revision: 1) == .success)
    #expect(FlowConversationFeel.celebration(revision: 1, latest: nil) == .energy)
  }

  @Test("A typed meal saved through the real model advances the trigger exactly once")
  func aSavedMealAdvancesTheTriggerOnce() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, historyVersion: .v3, neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    #expect(model.registrationRevision == 0)
    await model.loadHistory()
    #expect(model.registrationRevision == 0)
    neutral.composer = "leite integral 206 g"
    neutral.mealTypeHint = .cafe
    await neutral.submit()
    #expect(model.registrationRevision == 1)
    let latest = try #require(neutral.savedRows.last?.acknowledgement)
    #expect(FlowConversationFeel.celebration(revision: model.registrationRevision, latest: latest) == .energy)
    await model.loadHistory()
    #expect(model.registrationRevision == 1)
    await model.close()
  }
}
