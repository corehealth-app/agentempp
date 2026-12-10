#if DEBUG
import SwiftUI

/// The real conversation view over one scenario, for Xcode Previews.
@MainActor
struct FlowConversationScenarioPreview: View {
  let scenario: FlowConversationScenario
  /// A report sent as soon as the conversation opens.
  var send: String? = nil
  var delay: Duration? = nil
  @State private var host: FlowConversationScenarioHost?
  @State private var failure: String?
  /// The "Hoje" strip reads the demo day summary, as the app reads `/today`.
  @State private var today = TodayViewModel(provider: FlowConversationScenarioToday())

  var body: some View {
    NavigationStack {
      Group {
        if let host {
          FlowConversationView(model: host.model, capture: host.capture)
        } else if let failure {
          Text(verbatim: failure).padding()
        } else {
          ProgressView()
        }
      }
      .navigationTitle("Flow")
      .navigationBarTitleDisplayMode(.inline)
    }
    .environment(today)
    .task { await today.load(revision: 1) }
    .task {
      guard host == nil else { return }
      do {
        let opened = try await FlowConversationScenarioHost.open(scenario, delay: delay)
        host = opened
        if let send { await opened.send(send) }
      } catch {
        failure = String(describing: error)
      }
    }
  }
}

private struct FlowConversationScenarioToday: TodayProviding {
  func today() async throws -> TodayResponse { DemoBodyFlowFixtures.loadedToday }
}

private let previewReport = "Tomei 200 mL de leite integral com uma medida de whey"

#Preview("Conversa · vazia") { FlowConversationScenarioPreview(scenario: .vazia) }
#Preview("Conversa · histórico") { FlowConversationScenarioPreview(scenario: .historico) }
#Preview("Conversa · refeição salva") {
  FlowConversationScenarioPreview(scenario: .salva, send: previewReport)
}
#Preview("Conversa · enviando") {
  FlowConversationScenarioPreview(scenario: .enviando, send: previewReport)
}
#Preview("Conversa · pergunta") {
  FlowConversationScenarioPreview(scenario: .pergunta, send: "Arroz")
}
#Preview("Conversa · resposta sem registro") {
  FlowConversationScenarioPreview(scenario: .conversa, send: "O que eu registrei hoje?")
}
#Preview("Conversa · pendente") {
  FlowConversationScenarioPreview(scenario: .pendente, send: previewReport)
}
#Preview("Conversa · sem internet") {
  FlowConversationScenarioPreview(scenario: .semInternet, send: previewReport)
}
#Preview("Conversa · entrega incerta") {
  FlowConversationScenarioPreview(scenario: .entregaIncerta, send: previewReport)
}
#endif
