import Foundation
import Testing

@testable import BodyFlow

@Suite("Profile (design of 22/12)")
struct ProfileDesignTests {
    @Test("the avatar letters come from the name or the e-mail, never more than two")
    func initials() {
        #expect(ProfileIdentityPresentation.initials(for: "Perfil de demonstração") == "PD")
        #expect(ProfileIdentityPresentation.initials(for: "Demo profile") == "DP")
        #expect(ProfileIdentityPresentation.initials(for: "voce@exemplo.com.br") == "V")
        #expect(ProfileIdentityPresentation.initials(for: "  ana  ") == "A")
        #expect(ProfileIdentityPresentation.initials(for: "Maria da Silva Souza") == "MS")
        #expect(ProfileIdentityPresentation.initials(for: "123@x.com") == "")
        #expect(ProfileIdentityPresentation.initials(for: "") == "")
    }

    @Test("the summary repeats the official level, streak and the medals the Progress tab lists")
    func summary() {
        let summary = ProfileProgressSummary(
            snapshot: snapshot(level: 7, streak: 12, badges: ["Elite MPP", "Primeira semana", "Elite MPP", "MPP"]),
            language: .portugueseBrazil
        )
        #expect(summary.levelText == "7")
        #expect(summary.levelCaption == "Nível")
        #expect(summary.streakText == "12")
        #expect(summary.streakCaption == "dias seguidos")
        // "Elite MPP" once, cleaned; "MPP" alone has nothing left to show.
        #expect(summary.medalsText == "2")
        #expect(summary.medalsCaption == "medalhas")
        #expect(summary.accessibilityLabel == "Nível 7, 12 dias seguidos, 2 medalhas")
        #expect(!summary.accessibilityLabel.contains("MPP"))
    }

    @Test("singular words for one day and one medal; English words")
    func singularAndEnglish() {
        let one = ProfileProgressSummary(snapshot: snapshot(level: 1, streak: 1, badges: ["Primeira semana"]), language: .portugueseBrazil)
        #expect(one.streakCaption == "dia seguido")
        #expect(one.medalsCaption == "medalha")
        let english = ProfileProgressSummary(snapshot: snapshot(level: 2, streak: 0, badges: []), language: .englishUnitedStates)
        #expect(english.levelCaption == "Level")
        #expect(english.streakCaption == "days in a row")
        #expect(english.medalsText == "0")
        #expect(english.medalsCaption == "medals")
    }

    @Test("each Flow style has its own glyph")
    func personaGlyphs() {
        let symbols = CoachPersona.allCases.map(ProfilePersonaCard.symbol)
        #expect(Set(symbols).count == CoachPersona.allCases.count)
    }

    @Test("splash tips turn in a closed loop of four, in both languages")
    func splashTips() {
        for language in SupportedAppLanguage.allCases {
            let tips = (0..<SplashTips.count).map { SplashTips.tip(at: $0, language: language) }
            #expect(Set(tips).count == SplashTips.count)
            #expect(SplashTips.tip(at: SplashTips.count, language: language) == tips[0])
            #expect(SplashTips.tip(at: -1, language: language) == tips[SplashTips.count - 1])
            #expect(!tips.contains { $0.contains("MPP") })
        }
    }

    private func snapshot(level: Int, streak: Int, badges: [String]) -> ProgressSnapshot {
        ProgressSnapshot(
            xpTotal: 1200, level: level, currentStreak: streak, longestStreak: max(streak, 3),
            blocksCompleted: 1, deficitBlock: 2000, currentWeight: nil, currentBodyFatPercent: nil,
            badgesEarned: badges, lastActiveDate: nil, nextReevaluation: nil,
            updatedAt: APITimestamp(value: Date(timeIntervalSince1970: 1_784_589_300))
        )
    }
}
