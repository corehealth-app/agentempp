import Foundation
import os

/// Tempo de cada etapa da conversa com o Flow, para medir antes e depois de
/// cada entrega de fluidez. Só nomes fixos de etapa e milissegundos: nenhum
/// texto, foto, id de paciente ou de mensagem.
///
/// Aparece no Instruments (Points of Interest / os_signpost, subsistema
/// `app.performe.flow`) e no Console do Mac com o iPhone no cabo:
/// `log stream --predicate 'subsystem == "app.performe.flow"'` no simulador,
/// ou o app Console filtrando pelo mesmo subsistema no aparelho.
enum FlowTimeline {
  static let subsystem = "app.performe.flow"
  private static let signposter = OSSignposter(subsystem: subsystem, category: .pointsOfInterest)
  private static let logger = Logger(subsystem: subsystem, category: "timeline")

  enum Kind: String, Sendable {
    case sendText = "envio_texto"
    case sendPhoto = "envio_foto"
    case open = "abrir_conversa"
    case history = "carregar_historico"
  }

  /// Etapas fixas; nunca texto livre.
  enum Stage: String, Sendable {
    case bubble = "bolha"
    case photoUploaded = "foto_enviada"
    case response = "resposta"
  }

  /// Uma medição em andamento. Valor, sem estado compartilhado.
  struct Span: Sendable {
    let kind: Kind
    fileprivate let state: OSSignpostIntervalState
    fileprivate let start: ContinuousClock.Instant

    /// Milissegundos desde o início.
    var elapsedMS: Int {
      let elapsed = ContinuousClock.now - start
      let (seconds, attoseconds) = elapsed.components
      return Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000)
    }
  }

  static func begin(_ kind: Kind) -> Span {
    let id = signposter.makeSignpostID()
    let state = signposter.beginInterval("flow", id: id, "\(kind.rawValue, privacy: .public)")
    return Span(kind: kind, state: state, start: .now)
  }

  /// Uma etapa dentro da medição (ex.: `bolha`, `foto_enviada`, `resposta`).
  static func mark(_ span: Span, _ stage: Stage) {
    let ms = span.elapsedMS
    signposter.emitEvent(
      "etapa",
      "\(span.kind.rawValue, privacy: .public) \(stage.rawValue, privacy: .public) \(ms, privacy: .public)ms")
    logger.info(
      "flow_timeline kind=\(span.kind.rawValue, privacy: .public) stage=\(stage.rawValue, privacy: .public) ms=\(ms, privacy: .public)"
    )
  }

  static func end(_ span: Span, outcome: String) {
    let ms = span.elapsedMS
    signposter.endInterval("flow", span.state, "\(outcome, privacy: .public)")
    logger.info(
      "flow_timeline kind=\(span.kind.rawValue, privacy: .public) stage=fim outcome=\(outcome, privacy: .public) ms=\(ms, privacy: .public)"
    )
  }
}
