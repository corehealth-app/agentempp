import Foundation
import Testing

@testable import BodyFlow

/// The app never shows "MPP" (the calculation method's name). Level and
/// medal names keep it on the server; the app drops it when drawing them.
@Suite("Progress display names hide the method name")
struct ProgressDisplayNameTests {
    @Test("a trailing or leading MPP token is removed", arguments: [
        ("Iniciante MPP", "Iniciante"),
        ("MPP Avançado", "Avançado"),
        ("Elite MPP", "Elite"),
        ("Lenda MPP", "Lenda"),
        ("Nível MPP 3", "Nível 3"),
        ("  Elite   MPP  ", "Elite"),
        ("Elite mpp", "Elite"),
        ("Elite (MPP)", "Elite"),
        ("Método-MPP", "Método"),
        ("Elite · MPP", "Elite"),
    ])
    func removesToken(_ input: String, _ expected: String) {
        #expect(ProgressDisplayName.withoutMethodName(input) == expected)
    }

    @Test("names without the token are unchanged", arguments: [
        "Mestre", "Primeira Semana", "Mês de Ferro", "XP Master", "Elite (Ouro)", "badge-z",
    ])
    func keepsOtherNames(_ input: String) {
        #expect(ProgressDisplayName.withoutMethodName(input) == input)
    }

    @Test("the result never contains MPP in any case", arguments: [
        "MPP", "mpp", "SuperMPP", "MPPMPP Elite", "Elite MPP MPP", "E-mpp-lite", "MMPPP",
    ])
    func neverShowsToken(_ input: String) {
        let output = ProgressDisplayName.withoutMethodName(input)
        #expect(output.range(of: "MPP", options: .caseInsensitive) == nil)
    }

    @Test("a name that is only the token becomes empty and is not drawn")
    func tokenOnlyMedalIsDropped() {
        #expect(ProgressDisplayName.withoutMethodName("MPP").isEmpty)
        let presentation = ProgressPresentation(snapshot: snapshot(badges: ["MPP", "Elite MPP", "Mês de Ferro"]))
        #expect(presentation.medalRows.map(\.text) == ["Elite", "Mês de Ferro"])
        // Each medal keeps its position in the server's list.
        #expect(presentation.medalRows.map(\.id.offset) == [1, 2])
        #expect(presentation.badges.allSatisfy { $0.range(of: "MPP", options: .caseInsensitive) == nil })
    }

    @Test("the stored badges are not rewritten")
    func storedBadgesStayIntact() {
        let original = snapshot(badges: ["Elite MPP"])
        _ = ProgressPresentation(snapshot: original)
        #expect(original.badgesEarned == ["Elite MPP"])
    }

    private func snapshot(badges: [String]) -> ProgressSnapshot {
        let fixture = BodyFlowTestFixtures.progressSnapshot
        return ProgressSnapshot(
            xpTotal: fixture.xpTotal, level: fixture.level,
            currentStreak: fixture.currentStreak, longestStreak: fixture.longestStreak,
            blocksCompleted: fixture.blocksCompleted, deficitBlock: fixture.deficitBlock,
            currentWeight: fixture.currentWeight, currentBodyFatPercent: fixture.currentBodyFatPercent,
            badgesEarned: badges, lastActiveDate: fixture.lastActiveDate,
            nextReevaluation: fixture.nextReevaluation, updatedAt: fixture.updatedAt
        )
    }
}
