import Foundation
import Testing
@testable import BodyFlow

@Suite("Flow timeline")
struct FlowTimelineTests {
  @Test func measuresElapsedMillisecondsAndEndsWithoutContent() async throws {
    let span = FlowTimeline.begin(.sendText)
    try await Task.sleep(for: .milliseconds(30))
    FlowTimeline.mark(span, .bubble)
    #expect(span.elapsedMS >= 30)
    #expect(span.elapsedMS < 5_000)
    FlowTimeline.end(span, outcome: "ok")
  }

  @Test func labelsAreFixedTechnicalTokens() {
    let labels =
      [FlowTimeline.Kind.sendText, .sendPhoto, .open, .history].map(\.rawValue)
      + [FlowTimeline.Stage.bubble, .photoUploaded, .response].map(\.rawValue)
    for label in labels {
      #expect(label.range(of: "^[a-z_]+$", options: .regularExpression) != nil)
    }
  }
}
