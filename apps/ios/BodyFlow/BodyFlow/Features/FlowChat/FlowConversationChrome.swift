import SwiftUI

/// Cabeçalho da conversa (design de 22/12, `flow-proposta.html`): o avatar do
/// Flow no gradiente do herói, o nome e o ponto de disponível. O ponto só
/// fica verde quando a conversa alcança o Flow.
struct FlowConversationHeader: View {
  let reachable: Bool
  let english: Bool

  var body: some View {
    HStack(spacing: BodyFlowSpacing.xs + 2) {
      FlowHomeAvatar(diameter: 32)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: "Flow")
          .font(.system(.headline, design: .rounded).weight(.bold))
          .foregroundStyle(BodyFlowColor.primaryText)
        HStack(spacing: 5) {
          Circle()
            .fill(reachable
              ? BodyFlowColor.color(.feedbackPositive) : BodyFlowColor.color(.textTertiary))
            .frame(width: 7, height: 7)
            .accessibilityHidden(true)
          Text(verbatim: reachable
            ? "Online"
            : (english ? "No connection" : "Sem conexão"))
            .font(.caption)
            .foregroundStyle(BodyFlowColor.secondaryText)
        }
      }
      .lineLimit(1)
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
    .accessibilityIdentifier("conversation.header")
  }
}

/// Como um registro está na conversa: salvo (com a cor do domínio),
/// aguardando, pedindo atenção ou só informativo.
enum FlowRegistrationTone: Equatable, Sendable {
  case saved(BodyFlowDomain)
  case waiting
  case attention
  case neutral

  /// O tom do título de uma linha do histórico, pelo estado e pelo registro.
  static func journal(_ entry: ConversationJournalV3PageSnapshot.Entry) -> Self {
    switch entry.status {
    case .registered:
      switch entry.record {
      case .meal, .edit: .saved(.energy)
      case .workout: .saved(.exercise)
      case nil: .neutral
      }
    case .pending: .waiting
    case .notRecorded, .needsReply, .clarificationRequired: .attention
    }
  }
}

/// O título de um registro com ícone e cor: "Refeição registrada" com o
/// garfo na cor da energia e o selo verde; "Aguardando confirmação" com o
/// relógio. O texto continua um só rótulo para quem lê com VoiceOver.
struct FlowRegistrationStatusLabel: View {
  let title: String
  let tone: FlowRegistrationTone
  var symbol: BodyFlowSymbol? = nil

  var body: some View {
    HStack(spacing: BodyFlowSpacing.xs) {
      glyph
      Text(verbatim: title)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(titleColor)
        .fixedSize(horizontal: false, vertical: true)
      if case .saved = tone {
        Image(symbol: .selected)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(BodyFlowColor.color(.feedbackPositive))
          .accessibilityHidden(true)
      }
    }
    .accessibilityElement(children: .combine)
  }

  private var titleColor: Color {
    switch tone {
    case .saved, .neutral: BodyFlowColor.primaryText
    case .waiting: BodyFlowColor.secondaryText
    case .attention: BodyFlowColor.primaryText
    }
  }

  private var glyph: some View {
    let (shown, color): (BodyFlowSymbol, Color) = switch tone {
    case .saved(let domain): (symbol ?? domain.symbol, domain.fill)
    case .waiting: (symbol ?? .clock, BodyFlowColor.color(.textSecondary))
    case .attention: (symbol ?? .info, BodyFlowColor.color(.feedbackWarning))
    case .neutral: (symbol ?? .info, BodyFlowColor.color(.textSecondary))
    }
    return Image(symbol: shown)
      .font(.system(size: 14, weight: .semibold))
      .foregroundStyle(color)
      .frame(width: 30, height: 30)
      .background(color.opacity(BodyFlowOpacity.glyphWash), in: Circle())
      .accessibilityHidden(true)
  }
}

/// The composer's round send button (design 22/12): the brand circle that
/// takes the microphone's place when there is text. Disabled, it fades to
/// the disabled fill; a press scales it like every primary control.
struct FlowComposerRoundButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.bodyFlowReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 19, weight: .semibold))
      .foregroundStyle(BodyFlowColor.color(isEnabled ? .onPrimary : .disabledText))
      .frame(width: 48, height: 48)
      .background(BodyFlowColor.color(isEnabled ? .brandPrimary : .disabledFill), in: Circle())
      .scaleEffect(configuration.isPressed && !reduceMotion ? BodyFlowMotion.tapScale : 1)
      .animation(BodyFlowMotion.animation(.tap, reduceMotion: reduceMotion), value: configuration.isPressed)
      .contentShape(Circle())
      .sensoryFeedback(trigger: configuration.isPressed) { _, pressed in
        pressed && isEnabled ? BodyFlowHaptics.Tap.action : nil
      }
  }
}

/// The rounded field of the composer: the elevated surface with a thin
/// border and the hero shadow; the border turns red while recording.
struct FlowComposerFieldBackground: View {
  var recording = false
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    RoundedRectangle(cornerRadius: 24, style: .continuous)
      .fill(BodyFlowColor.color(.surfaceElevated))
      .shadow(
        color: .black.opacity(colorScheme == .light ? BodyFlowElevation.heroOpacity : 0),
        radius: BodyFlowElevation.heroBlur, y: BodyFlowElevation.heroY)
      .overlay {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
          .strokeBorder(
            recording
              ? BodyFlowColor.color(.feedbackDestructive).opacity(0.4)
              : BodyFlowColor.color(.borderSubtle),
            lineWidth: 1)
      }
  }
}
