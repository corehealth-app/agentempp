import SwiftUI
import UIKit
import XCTest
@testable import BodyFlow

/// The Plan tab and its detail as drawn (design of 22/12), with a plan that
/// carries a schedule (the demonstration plan has none). The images are kept
/// for review; the checks read what VoiceOver reads.
@MainActor
final class PlanOverviewRenderingTests: XCTestCase {
    func testTabShowsTheFirstSessionAndEverySessionChip() throws {
        let presentation = PlanOverviewPresentation(snapshot: Self.snapshot, now: Self.now)
        let probes = PremiumRenderingTestSupport.accessibilityProbe(
            PlanOverviewContent(presentation: presentation)
                .environment(\.bodyFlowReduceMotion, true)
                .environment(\.locale, Locale(identifier: "pt_BR")),
            width: 402
        )
        let labels = probes.map(\.label)
        for chip in ["Treino 1: Treino A · Peito e tríceps", "Treino 2: Treino B · Costas e bíceps", "Treino 3: Treino C · Pernas"] {
            XCTAssertTrue(labels.contains(chip), "Missing chip \(chip): \(labels)")
        }
        XCTAssertTrue(probes.contains { $0.label == "Treino 1: Treino A · Peito e tríceps" && $0.isButton })
        // The first session is open; another session's exercises are not drawn.
        XCTAssertTrue(labels.contains("1, Supino reto com halteres, 4 × 8-10, descanso 90 s"), "\(labels)")
        XCTAssertFalse(labels.contains { $0.contains("Remada curvada") }, "\(labels)")
        XCTAssertTrue(labels.contains { $0.hasPrefix("Recado do seu plano, ") }, "\(labels)")
        XCTAssertFalse(labels.contains { $0.contains("strength") || $0.contains("macro_targets") }, "\(labels)")

        attach(PlanOverviewContent(presentation: presentation), name: "plan-overview")
    }

    func testDetailSpeaksPlainWordsWithoutVersionOrCodes() throws {
        let presentation = PlanOverviewPresentation(snapshot: Self.snapshot, now: Self.now)
        let probes = PremiumRenderingTestSupport.accessibilityProbe(
            PlanDetailContent(presentation: presentation)
                .environment(\.bodyFlowReduceMotion, true)
                .environment(\.locale, Locale(identifier: "pt_BR")),
            width: 402
        )
        let spoken = probes.map(\.label).joined(separator: " | ")
        for expected in ["Treino de força", "3 treinos por semana", "Metas de macros", "Seu plano vale até 19 de agosto"] {
            XCTAssertTrue(spoken.contains(expected), "Missing \(expected): \(spoken)")
        }
        for hidden in ["Versão", "strength", "macro_targets", "malicious-value"] {
            XCTAssertFalse(spoken.contains(hidden), "\(hidden) must not be read: \(spoken)")
        }

        attach(PlanDetailContent(presentation: presentation), name: "plan-detail")
    }

    private func attach<V: View>(_ view: V, name: String) {
        for dark in [false, true] {
            let image = PremiumRenderingTestSupport.nativeImage(
                view
                    .padding(BodyFlowSpacing.md)
                    .background(BodyFlowColor.background)
                    .environment(\.bodyFlowReduceMotion, true),
                width: 402, dark: dark, size: .large, locale: Locale(identifier: "pt_BR")
            )
            let attachment = XCTAttachment(image: image)
            attachment.name = "\(name)-\(dark ? "dark" : "light")"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private static let now = Date(timeIntervalSince1970: 1_785_542_400) // 31/07/2026

    private static let snapshot = PlanSnapshot(
        training: TrainingPlanSnapshot(
            id: "training-render",
            planType: "strength",
            daysPerWeek: 3,
            equipmentSummary: "Halteres e banco",
            generatedAt: APITimestamp(value: Date(timeIntervalSince1970: 1_784_589_300)),
            validUntil: APITimestamp(value: Date(timeIntervalSince1970: 1_787_151_600)),
            version: 3,
            notes: "Aumente a carga quando completar todas as séries com folga.",
            weeklySchedule: [
                TrainingDaySnapshot(day: "Treino A", focus: "Peito e tríceps", durationMin: 50, exercises: [
                    TrainingExerciseSnapshot(name: "Supino reto com halteres", sets: 4, repsRange: "8-10", restSeconds: 90),
                    TrainingExerciseSnapshot(name: "Desenvolvimento sentado", sets: 3, repsRange: "10", restSeconds: 75),
                    TrainingExerciseSnapshot(name: "Tríceps francês", sets: 3, repsRange: "12", restSeconds: 60),
                ]),
                TrainingDaySnapshot(day: "Treino B", focus: "Costas e bíceps", durationMin: 50, exercises: [
                    TrainingExerciseSnapshot(name: "Remada curvada", sets: 4, repsRange: "8-10", restSeconds: 90),
                ]),
                TrainingDaySnapshot(day: "Treino C", focus: "Pernas", durationMin: 55, exercises: [
                    TrainingExerciseSnapshot(name: "Agachamento goblet", sets: 4, repsRange: "10", restSeconds: 90),
                ]),
            ]
        ),
        nutrition: [NutritionPrescriptionSnapshot(
            id: "nutrition-render",
            type: "macro_targets",
            payload: .object(["projected_weight": .string("malicious-value")]),
            generatedAt: APITimestamp(value: Date(timeIntervalSince1970: 1_784_589_300)),
            validUntil: APITimestamp(value: Date(timeIntervalSince1970: 1_787_151_600)),
            version: 2,
            notes: nil
        )]
    )
}
