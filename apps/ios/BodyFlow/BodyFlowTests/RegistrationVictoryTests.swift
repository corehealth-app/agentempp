import Foundation
import SwiftUI
import Testing

@testable import BodyFlow

@Suite("Registration victory")
struct RegistrationVictoryTests {
    private let command = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
    private let intake = UUID(uuidString: "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE")!

    // MARK: Conteúdo a partir da confirmação

    @Test("a confirmed meal shows its meal type and no invented numbers")
    func mealContent() {
        let victory = RegistrationVictory.meal(commandID: command, mealType: .almoco, english: false)
        #expect(victory.kind == .meal)
        #expect(victory.kicker == "Almoço")
        #expect(victory.itemTitle == "Almoço")
        #expect(victory.headline(english: false) == "Refeição registrada!")
        #expect(victory.value == nil)
        #expect(victory.note == nil)
        #expect(victory.id == "meal:11111111-2222-4333-8444-555555555555")
    }

    @Test("a meal without a known type reads as a meal")
    func mealWithoutType() {
        let victory = RegistrationVictory.meal(commandID: command, mealType: nil, english: false)
        #expect(victory.kicker == "Refeição")
        #expect(RegistrationVictory.meal(commandID: command, mealType: .outro, english: true).kicker == "Meal")
    }

    @Test("a workout shows the translated type, the duration and the receipt's estimate")
    func workoutContent() {
        let victory = RegistrationVictory.workout(
            commandID: command, workoutType: "musculacao", durationMin: 47, estimatedKcal: 280,
            language: .portugueseBrazil)
        #expect(victory.kind == .workout)
        #expect(victory.kicker == "Musculação")
        #expect(victory.itemTitle == "Musculação · 47 min")
        #expect(victory.value == "≈ 280 kcal")
        #expect(victory.headline(english: false) == "Treino registrado!")
        // Exercise speeds up the block but never frees food (docs/CALCULO-MPP.md).
        #expect(victory.note == "O treino acelera o seu bloco, mas não aumenta o quanto você pode comer.")
        #expect(!victory.itemTitle.contains("musculacao"))
    }

    @Test("a workout without an estimate shows no energy value")
    func workoutWithoutEstimate() {
        let victory = RegistrationVictory.workout(
            commandID: command, workoutType: "caminhada", durationMin: 30, estimatedKcal: nil,
            language: .portugueseBrazil)
        #expect(victory.value == nil)
        #expect(victory.itemTitle == "Caminhada · 30 min")
    }

    @Test("saved water and weight show the saved value")
    func measurementContent() {
        let water = RegistrationVictory.measurement(
            intakeID: intake, value: .hydration(milliliters: 250), english: false)
        #expect(water.kind == .water)
        #expect(water.kicker == "+250 ml")
        #expect(water.value == "+250 ml")
        #expect(water.headline(english: false) == "Água registrada!")
        #expect(water.id == "measurement:aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee")

        let weight = RegistrationVictory.measurement(
            intakeID: intake, value: .weight(hundredthsKG: 8240), english: false)
        #expect(weight.kind == .weight)
        #expect(weight.value == "82,4 kg")
        #expect(weight.headline(english: false) == "Peso registrado!")
    }

    @Test("no victory text mentions the method name or experience points")
    func noForbiddenWords() {
        let all: [RegistrationVictory] = [
            .meal(commandID: command, mealType: .jantar, english: false),
            .workout(commandID: command, workoutType: "corrida", durationMin: 20, estimatedKcal: 150,
                     language: .portugueseBrazil),
            .measurement(intakeID: intake, value: .hydration(milliliters: 500), english: false),
            .measurement(intakeID: intake, value: .weight(hundredthsKG: 7800), english: false),
        ]
        for victory in all {
            let text = [victory.kicker, victory.itemTitle, victory.value ?? "", victory.note ?? "",
                        victory.headline(english: false)].joined(separator: " ")
            #expect(!text.contains("MPP"))
            #expect(!text.contains("XP"))
        }
    }

    @Test("each kind has its own domain color and glyph")
    func kindsMapToDomains() {
        #expect(RegistrationVictory.Kind.meal.domain == .energy)
        #expect(RegistrationVictory.Kind.workout.domain == .exercise)
        #expect(RegistrationVictory.Kind.water.domain == .hydration)
        #expect(RegistrationVictory.Kind.weight.domain == .progress)
    }

    // MARK: Uma vez por confirmação

    @Test("what is already in the conversation when it opens never celebrates")
    func openingIsAbsorbed() {
        let old = RegistrationVictory.meal(commandID: command, mealType: .cafe, english: false)
        var ledger = RegistrationVictoryLedger()
        // Before arming (history and restored rows arriving), nothing celebrates.
        #expect(ledger.admit([old]) == nil)
        ledger.arm(current: [old])
        #expect(ledger.admit([old]) == nil)
    }

    @Test("a confirmation that arrives after opening celebrates exactly once")
    func newConfirmationOnce() {
        let old = RegistrationVictory.meal(commandID: command, mealType: .cafe, english: false)
        let new = RegistrationVictory.measurement(
            intakeID: intake, value: .hydration(milliliters: 250), english: false)
        var ledger = RegistrationVictoryLedger()
        ledger.arm(current: [old])
        #expect(ledger.admit([old, new]) == new)
        // History re-rendering the same record, or any later render.
        #expect(ledger.admit([old, new]) == nil)
        #expect(ledger.admit([new]) == nil)
    }

    @Test("several new confirmations at once celebrate only the newest")
    func newestWins() {
        let first = RegistrationVictory.meal(commandID: command, mealType: .almoco, english: false)
        let second = RegistrationVictory.measurement(
            intakeID: intake, value: .weight(hundredthsKG: 8000), english: false)
        var ledger = RegistrationVictoryLedger()
        ledger.arm(current: [])
        #expect(ledger.admit([first, second]) == second)
        #expect(ledger.admit([first, second]) == nil)
    }

    @Test("the same meal reached by two paths of the conversation has one key")
    func sameMealSameKey() {
        let legacy = RegistrationVictory.meal(commandID: command, mealType: .almoco, english: false)
        let neutral = RegistrationVictory.meal(commandID: command, mealType: nil, english: false)
        #expect(legacy.id == neutral.id)
        var ledger = RegistrationVictoryLedger()
        ledger.arm(current: [])
        #expect(ledger.admit([legacy]) == legacy)
        #expect(ledger.admit([legacy, neutral]) == nil)
    }

    @Test("a key that celebrated before reopening the app never celebrates again")
    func seenKeysSurviveReopening() throws {
        let suite = "registration-victory-tests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = RegistrationVictorySeenStore(defaultsSuite: suite)
        let victory = RegistrationVictory.meal(commandID: command, mealType: .almoco, english: false)
        store.record([victory.id])

        var reopened = RegistrationVictoryLedger(seen: store.load())
        reopened.arm(current: [])
        #expect(reopened.admit([victory]) == nil)
    }

    @Test("the device keeps only the most recent keys")
    func storeIsBounded() {
        let suite = "registration-victory-tests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = RegistrationVictorySeenStore(defaultsSuite: suite)
        store.record((0..<(RegistrationVictorySeenStore.limit + 30)).map { "k\($0)" })
        store.record(["k5"])
        let kept = store.load()
        #expect(kept.count == RegistrationVictorySeenStore.limit)
        #expect(!kept.contains("k0"))
        #expect(kept.contains("k\(RegistrationVictorySeenStore.limit + 29)"))
    }

    // MARK: O cartão

    @MainActor @Test("the card reads the headline, the record and a way to continue")
    func cardRenders() {
        let victory = RegistrationVictory.workout(
            commandID: command, workoutType: "musculacao", durationMin: 47, estimatedKcal: 280,
            language: .portugueseBrazil)
        let host = SignUpRenderingProbe.host(
            RegistrationVictoryView(victory: victory)
                .environment(\.locale, Locale(identifier: "pt_BR")),
            width: 390, height: 500)
        defer { host.detach() }
        let nodes = host.nodes()
        #expect(nodes.contains { $0.label.contains("Treino registrado!") })
        #expect(nodes.contains {
            $0.identifier == "conversation.victory.item" && $0.label.contains("Musculação · 47 min")
        })
        #expect(nodes.contains { $0.identifier == "conversation.victory.continue" })
        #expect(nodes.contains { $0.identifier == "conversation.victory.close" && $0.label == "Fechar" })
    }
}
