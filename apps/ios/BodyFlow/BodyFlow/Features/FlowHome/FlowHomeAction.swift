import Foundation

/// O que a pessoa tocou na home do Flow. A conversa abre já começada nessa ação.
enum FlowHomeAction: String, Hashable, Sendable, CaseIterable {
    /// "Continuar conversa" e o relógio do cabeçalho: abre sem ação.
    case resume
    case text
    case photo
    case audio
    case workout
    case weight
    case water

    /// Como a conversa começa quando abre por esta ação.
    enum Opening: Equatable, Sendable {
        /// Só abre a conversa.
        case none
        /// Foca o campo de texto (com o texto inicial, se houver).
        case focusComposer
        /// Abre a foto do próprio campo; sem foto disponível, foca o campo.
        case photoCapture
        /// Abre a gravação de áudio do próprio campo; sem ela, foca o campo.
        case voiceCapture
    }

    var opening: Opening {
        switch self {
        case .resume: .none
        case .text, .workout, .weight, .water: .focusComposer
        case .photo: .photoCapture
        case .audio: .voiceCapture
        }
    }

    /// Texto deixado no campo para a pessoa completar e enviar. O app não
    /// envia nada sozinho: quem transforma a frase em registro é o servidor.
    func composerPrefill(english: Bool) -> String? {
        switch self {
        case .water: english ? "I drank 250 ml of water" : "Bebi 250 ml de água"
        case .weight: english ? "I weighed " : "Pesei "
        case .workout: english ? "I did " : "Fiz "
        case .resume, .text, .photo, .audio: nil
        }
    }

    /// O texto inicial entra só num campo vazio: um rascunho da pessoa nunca
    /// é trocado.
    static func composerText(current: String, applying prefill: String?) -> String? {
        guard let prefill,
              current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return prefill
    }
}
