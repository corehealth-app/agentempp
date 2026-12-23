import SwiftUI

/// A vitória de um registro confirmado (refeição, treino, água ou peso), no
/// alto da conversa do Flow: um cartão breve, que some sozinho ou pelo
/// "Continuar", sem bloquear a conversa. Toca o sucesso e uma única
/// comemoração; com Reduzir Movimento é um cartão parado.
@MainActor
struct RegistrationVictoryView: View {
  let victory: RegistrationVictory
  var dismiss: () -> Void = {}
  @Environment(\.locale) private var locale
  @Environment(\.bodyFlowReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @State private var appeared = false

  private var english: Bool { BodyFlowPresentationLanguage.resolve(locale) == .englishUnitedStates }
  private var kind: RegistrationVictory.Kind { victory.kind }

  var body: some View {
    VStack(spacing: 0) {
      hero
      details
    }
    .clipShape(RoundedRectangle(cornerRadius: BodyFlowRadius.card, style: .continuous))
    .shadow(
      color: .black.opacity(colorScheme == .light ? BodyFlowElevation.heroOpacity * 2 : 0.35),
      radius: BodyFlowElevation.heroBlur, y: BodyFlowElevation.heroY + 2)
    // Uma comemoração por vitória (a troca de `appeared` acontece uma vez).
    .bodyFlowCelebration({ $0 ? kind.domain : nil }, trigger: appeared)
    .bodyFlowResultFeedback({ $0 ? .success : nil }, trigger: appeared)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("conversation.victory.\(kind.rawValue)")
    .onAppear {
      guard !appeared else { return }
      appeared = true
      AccessibilityNotification.Announcement(victory.headline(english: english)).post()
    }
  }

  // MARK: Topo no gradiente do herói

  private var hero: some View {
    HStack(alignment: .center, spacing: BodyFlowSpacing.sm) {
      RegistrationVictoryEmblem(kind: kind, diameter: 56, popped: appeared || reduceMotion)
        .animation(BodyFlowMotion.animation(.sweep, reduceMotion: reduceMotion), value: appeared)
      VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
        Text(verbatim: victory.kicker.uppercased(with: english ? .init(identifier: "en_US") : .init(identifier: "pt_BR")))
          .font(.footnote.weight(.bold))
          .tracking(1.2)
          .foregroundStyle(BodyFlowColor.color(.achievement))
          .lineLimit(1)
          .minimumScaleFactor(0.8)
        Text(verbatim: victory.headline(english: english))
          .font(.system(.title3, design: .rounded).weight(.heavy))
          .foregroundStyle(BodyFlowColor.color(.onHero))
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Button(action: dismiss) {
        Image(symbol: .close)
          .font(.system(size: 13, weight: .bold))
          .foregroundStyle(BodyFlowColor.color(.onHero))
          .frame(width: 30, height: 30)
          .background(BodyFlowColor.color(.onHero).opacity(BodyFlowOpacity.heroTrack), in: Circle())
          .frame(width: BodyFlowSpacing.minimumTapTarget, height: BodyFlowSpacing.minimumTapTarget)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(english ? "Close" : "Fechar")
      .accessibilityIdentifier("conversation.victory.close")
    }
    .padding(.leading, BodyFlowSpacing.md)
    .padding(.trailing, BodyFlowSpacing.xxs)
    .padding(.vertical, BodyFlowSpacing.sm)
    .background { RegistrationVictoryHeroBackground() }
  }

  // MARK: O registro e o botão

  private var details: some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      HStack(spacing: BodyFlowSpacing.sm) {
        Image(symbol: kind.symbol)
          .font(.system(size: 20, weight: .semibold))
          .foregroundStyle(kind.domain.fill)
          .frame(width: 44, height: 44)
          .background(
            kind.domain.fill.opacity(BodyFlowOpacity.glyphWash),
            in: RoundedRectangle(cornerRadius: BodyFlowRadius.field, style: .continuous))
          .accessibilityHidden(true)
        Text(verbatim: victory.itemTitle)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(BodyFlowColor.primaryText)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
        if let value = victory.value {
          Text(verbatim: value)
            .font(.system(.headline, design: .rounded).weight(.bold).monospacedDigit())
            .foregroundStyle(BodyFlowColor.primaryText)
            .lineLimit(1)
            .layoutPriority(1)
        }
      }
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("conversation.victory.item")

      if let note = victory.note {
        Label {
          Text(verbatim: note)
            .fixedSize(horizontal: false, vertical: true)
        } icon: {
          Image(systemName: "star.fill")
            .foregroundStyle(BodyFlowColor.color(.blockVivid))
        }
        .font(.footnote)
        .foregroundStyle(BodyFlowColor.secondaryText)
        .accessibilityIdentifier("conversation.victory.note")
      }

      Button(action: dismiss) {
        Text(english ? "Continue" : "Continuar").frame(maxWidth: .infinity)
      }
      .buttonStyle(BodyFlowButtonStyle(role: .primary, isCompact: true))
      .accessibilityIdentifier("conversation.victory.continue")
    }
    .padding(BodyFlowSpacing.md)
    .background(BodyFlowColor.color(.surfaceElevated))
  }
}

/// O emblema dourado com o ícone do registro e o selo de confirmado.
struct RegistrationVictoryEmblem: View {
  let kind: RegistrationVictory.Kind
  var diameter: CGFloat = 56
  /// Falso só no primeiro quadro, para a entrada com mola.
  var popped = true

  var body: some View {
    ZStack(alignment: .bottomTrailing) {
      Image(symbol: kind.symbol)
        .font(.system(size: diameter * 0.44, weight: .semibold))
        .foregroundStyle(BodyFlowColor.color(.onAchievement))
        .frame(width: diameter, height: diameter)
        .background {
          // The gold disc with a soft light from the top left, as in the design.
          Circle().fill(BodyFlowColor.color(.achievement))
            .overlay {
              Circle().fill(RadialGradient(
                colors: [.white.opacity(0.35), .clear],
                center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: diameter * 0.55))
            }
        }
        .scaleEffect(popped ? 1 : 0.3)
        .rotationEffect(.degrees(popped ? 0 : -25))
        .opacity(popped ? 1 : 0)
      Image(symbol: .confirm)
        .font(.system(size: diameter * 0.2, weight: .heavy))
        .foregroundStyle(BodyFlowColor.color(.heroBackground))
        .frame(width: diameter * 0.38, height: diameter * 0.38)
        .background(BodyFlowColor.color(.brandSecondary), in: Circle())
        .overlay { Circle().strokeBorder(BodyFlowColor.color(.heroBackground), lineWidth: 2.5) }
        .offset(x: 4, y: 2)
        .scaleEffect(popped ? 1 : 0.2)
        .opacity(popped ? 1 : 0)
    }
    .accessibilityHidden(true)
  }
}

/// O gradiente do herói com o brilho suave do design.
private struct RegistrationVictoryHeroBackground: View {
  var body: some View {
    ZStack(alignment: .leading) {
      LinearGradient(
        colors: [BodyFlowColor.color(.heroBackground), BodyFlowColor.color(.heroGradientEnd)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
      RadialGradient(
        colors: [BodyFlowColor.color(.brandSecondary).opacity(0.30), .clear],
        center: .center, startRadius: 0, endRadius: 70)
        .frame(width: 140, height: 140)
        .offset(x: -20)
        .allowsHitTesting(false)
    }
  }
}

#Preview("Vitórias") {
  ScrollView {
    VStack(spacing: BodyFlowSpacing.md) {
      RegistrationVictoryView(
        victory: .meal(commandID: UUID(), mealType: .almoco, english: false))
      RegistrationVictoryView(
        victory: .workout(
          commandID: UUID(), workoutType: "musculacao", durationMin: 47, estimatedKcal: 280,
          language: .portugueseBrazil))
      RegistrationVictoryView(
        victory: .measurement(intakeID: UUID(), value: .hydration(milliliters: 250), english: false))
      RegistrationVictoryView(
        victory: .measurement(intakeID: UUID(), value: .weight(hundredthsKG: 8240), english: false))
    }
    .padding()
  }
  .environment(\.locale, Locale(identifier: "pt_BR"))
}
