import SwiftUI

// Pieces of the Profile as Thiago drew it (22/12): the avatar with the
// level, the summary of the journey (the same progress the Progress tab
// reads), the three Flow styles chosen with one tap and the settings rows
// with a colored square glyph. They draw what they are handed.

// MARK: - Presentation

enum ProfileIdentityPresentation {
    private static let connectors: Set<String> = ["de", "da", "do", "das", "dos", "e", "of", "the"]

    /// The letters in the avatar: the first letter of an e-mail, or the
    /// first letters of the first and last words of a name ("Perfil de
    /// demonstração" → "PD"). Never more than two letters.
    static func initials(for identity: String) -> String {
        let trimmed = identity.trimmingCharacters(in: .whitespacesAndNewlines)
        if let at = trimmed.firstIndex(of: "@") {
            return trimmed[..<at].first(where: \.isLetter).map { String($0).uppercased() } ?? ""
        }
        let words = trimmed
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { word in
                word.contains(where: \.isLetter) && !connectors.contains(word.lowercased())
            }
        let picked = words.count > 1 ? [words[0], words[words.count - 1]] : words
        return picked
            .compactMap { $0.first(where: \.isLetter) }
            .map { String($0).uppercased() }
            .joined()
    }
}

/// The journey summary at the top of the Profile: official level, streak
/// and medals, worded like the Progress tab. Nothing is computed: the medal
/// figure is the number of medals the Progress tab lists.
struct ProfileProgressSummary: Equatable, Sendable {
    let levelText: String
    let levelCaption: String
    let streakText: String
    let streakCaption: String
    let medalsText: String
    let medalsCaption: String

    init(snapshot: ProgressSnapshot, language: SupportedAppLanguage) {
        let progress = ProgressPresentation(snapshot: snapshot, language: language)
        let copy = ProfileDesignCopy(language: language)
        levelText = progress.levelNumberText
        levelCaption = copy.levelCaption
        streakText = progress.currentStreakNumberText
        streakCaption = copy.streakCaption(snapshot.currentStreak)
        medalsText = ProgressPresentation.integer(progress.badges.count, language: language)
        medalsCaption = copy.medalsCaption(progress.badges.count)
    }

    var accessibilityLabel: String {
        "\(levelCaption) \(levelText), \(streakText) \(streakCaption), \(medalsText) \(medalsCaption)"
    }
}

struct ProfileDesignCopy: Sendable {
    let language: SupportedAppLanguage
    private var english: Bool { language == .englishUnitedStates }
    private func pick(_ portuguese: String, _ englishText: String) -> String {
        english ? englishText : portuguese
    }

    var levelCaption: String { pick("Nível", "Level") }
    func streakCaption(_ days: Int) -> String {
        days == 1 ? pick("dia seguido", "day in a row") : pick("dias seguidos", "days in a row")
    }
    func medalsCaption(_ count: Int) -> String {
        count == 1 ? pick("medalha", "medal") : pick("medalhas", "medals")
    }

    var personaHint: String { pick("como ele fala com você", "how it talks to you") }
    var personaChoose: String {
        pick("Escolha um estilo. Dá para trocar quando quiser.", "Choose a style. You can change it any time.")
    }
    func personaChosen(_ name: String) -> AttributedString {
        var text = AttributedString(pick("O Flow vai falar no estilo ", "Flow will talk in the "))
        var bold = AttributedString(name)
        bold.inlinePresentationIntent = .stronglyEmphasized
        text.append(bold)
        text.append(AttributedString(pick(".", " style.")))
        return text
    }
    var personaSaved: String { pick("Estilo salvo", "Style saved") }
    var personaSaving: String { pick("Salvando…", "Saving…") }
}

// MARK: - Views

/// The avatar: the initials on the brand gradient, the official level in a
/// gold badge on its corner.
@MainActor
struct ProfileAvatar: View {
    let initials: String
    let level: String?
    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 84

    var body: some View {
        Text(verbatim: initials)
            .font(.system(size: size * 0.36, weight: .heavy, design: .rounded))
            .foregroundStyle(BodyFlowColor.color(.onHero))
            .frame(width: size, height: size)
            .background(
                LinearGradient(
                    colors: [BodyFlowColor.color(.heroBackground), BodyFlowColor.color(.heroGradientEnd)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ),
                in: Circle()
            )
            .shadow(
                color: .black.opacity(BodyFlowElevation.heroOpacity),
                radius: BodyFlowElevation.heroBlur, y: BodyFlowElevation.heroY
            )
            .overlay(alignment: .bottomTrailing) {
                if let level {
                    Text(verbatim: level)
                        .font(.system(.subheadline, design: .rounded).weight(.heavy))
                        .foregroundStyle(BodyFlowColor.color(.onAchievement))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .frame(width: size * 0.36, height: size * 0.36)
                        .background(BodyFlowColor.color(.achievement), in: Circle())
                        .overlay(Circle().strokeBorder(BodyFlowColor.color(.backgroundPrimary), lineWidth: 3))
                        .offset(x: 4, y: 2)
                }
            }
            .accessibilityHidden(true)
    }
}

/// Level, streak and medals side by side.
@MainActor
struct ProfileSummaryRow: View {
    let summary: ProfileProgressSummary

    var body: some View {
        HStack(spacing: 0) {
            cell(value: summary.levelText, caption: summary.levelCaption, symbol: nil, color: nil)
            Divider().frame(maxHeight: 40)
            cell(value: summary.streakText, caption: summary.streakCaption,
                 symbol: .streak, color: BodyFlowDomain.energy.fill)
            Divider().frame(maxHeight: 40)
            cell(value: summary.medalsText, caption: summary.medalsCaption,
                 symbol: .medal, color: BodyFlowColor.color(.achievement))
        }
        .padding(.vertical, BodyFlowSpacing.sm)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary.accessibilityLabel)
    }

    private func cell(value: String, caption: String, symbol: BodyFlowSymbol?, color: Color?) -> some View {
        VStack(spacing: BodyFlowSpacing.xxs + 1) {
            HStack(spacing: BodyFlowSpacing.xxs) {
                if let symbol, let color {
                    Image(symbol: symbol)
                        .font(.system(.body).weight(.semibold))
                        .foregroundStyle(color)
                }
                Text(verbatim: value)
                    .font(BodyFlowTypography.metricSmall.weight(.heavy))
                    .foregroundStyle(BodyFlowColor.primaryText)
            }
            Text(verbatim: caption)
                .font(BodyFlowTypography.caption.weight(.medium))
                .foregroundStyle(BodyFlowColor.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }
}

/// One of the three Flow styles, chosen with one tap.
@MainActor
struct ProfilePersonaCard: View {
    let option: CoachPersonaPickerOption
    let isSelected: Bool
    let isEnabled: Bool
    let action: () -> Void
    @ScaledMetric(relativeTo: .title3) private var glyph: CGFloat = 42
    @Environment(\.bodyFlowReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(spacing: BodyFlowSpacing.xs) {
                Image(symbol: Self.symbol(option.persona))
                    .font(.system(size: glyph * 0.5, weight: .semibold))
                    .foregroundStyle(Self.color(option.persona))
                    .frame(width: glyph, height: glyph)
                    .background(
                        Self.color(option.persona).opacity(0.18),
                        in: RoundedRectangle(cornerRadius: glyph / 3, style: .continuous)
                    )
                Text(verbatim: option.name)
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                    .foregroundStyle(BodyFlowColor.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(verbatim: option.description)
                    .font(.caption2)
                    .foregroundStyle(BodyFlowColor.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.top, BodyFlowSpacing.sm + 2)
            .padding(.bottom, BodyFlowSpacing.sm)
            .padding(.horizontal, BodyFlowSpacing.xs)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(
                RoundedRectangle(cornerRadius: BodyFlowRadius.card - 2, style: .continuous)
                    .fill(BodyFlowColor.color(.surfaceElevated))
                    .shadow(color: .black.opacity(0.05), radius: 1, y: 1)
            )
            .overlay {
                RoundedRectangle(cornerRadius: BodyFlowRadius.card - 2, style: .continuous)
                    .strokeBorder(isSelected ? BodyFlowColor.color(.brandPrimary) : .clear, lineWidth: 2)
            }
            .overlay(alignment: .topTrailing) {
                Image(symbol: .confirm)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(BodyFlowColor.color(.onPrimary))
                    .frame(width: 20, height: 20)
                    .background(BodyFlowColor.color(.brandPrimary), in: Circle())
                    .padding(7)
                    .opacity(isSelected ? 1 : 0)
                    .scaleEffect(isSelected || reduceMotion ? 1 : 0.4)
                    .accessibilityHidden(true)
            }
            .contentShape(RoundedRectangle(cornerRadius: BodyFlowRadius.card - 2, style: .continuous))
            .animation(BodyFlowMotion.animation(.tap, reduceMotion: reduceMotion), value: isSelected)
        }
        .buttonStyle(.bodyFlowRow)
        .disabled(!isEnabled)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("profile.persona.\(option.persona.id)")
    }

    nonisolated static func symbol(_ persona: CoachPersona) -> BodyFlowSymbol {
        switch persona {
        case .focus: .personaFocus
        case .impulse: .personaImpulse
        case .zen: .personaZen
        }
    }

    static func color(_ persona: CoachPersona) -> Color {
        switch persona {
        case .focus: BodyFlowColor.color(.brandPrimary)
        case .impulse: BodyFlowColor.color(.accentCoral)
        case .zen: BodyFlowDomain.hydration.fill
        }
    }
}

/// A settings row: a colored square glyph, the title, an optional detail
/// under it and an optional value on the right.
@MainActor
struct ProfileSettingLabel: View {
    let title: String
    var detail: String?
    var value: String?
    let symbol: BodyFlowSymbol
    let tint: Color
    var showsChevron = false
    @ScaledMetric(relativeTo: .body) private var square: CGFloat = 32

    var body: some View {
        HStack(spacing: BodyFlowSpacing.sm) {
            Image(symbol: symbol)
                .font(.system(size: square * 0.52, weight: .semibold))
                .foregroundStyle(BodyFlowColor.color(.backgroundSecondary))
                .frame(width: square, height: square)
                .background(tint, in: RoundedRectangle(cornerRadius: square * 0.28, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title)
                    .font(BodyFlowTypography.body.weight(.semibold))
                    .foregroundStyle(BodyFlowColor.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(verbatim: detail)
                        .font(.footnote)
                        .foregroundStyle(BodyFlowColor.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let value {
                Text(verbatim: value)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(BodyFlowColor.secondaryText)
                    .multilineTextAlignment(.trailing)
            }
            if showsChevron {
                Image(symbol: .chevron)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(BodyFlowColor.color(.textTertiary))
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: BodyFlowSpacing.minimumTapTarget, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
