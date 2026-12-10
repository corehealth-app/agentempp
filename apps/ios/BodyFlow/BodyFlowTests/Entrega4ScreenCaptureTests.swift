import Foundation
import Testing

@testable import BodyFlow

#if canImport(UIKit)
  import SwiftUI
  import UIKit

  /// QA captures of the Nutrition and Training windows with the controlled
  /// fixtures (the demo account has no owned window). Runs only when the
  /// runner is given a folder: `TEST_RUNNER_PERFORME_QA_CAPTURE_DIR=<dir>`.
  /// Writes nothing to the repository.
  @MainActor
  @Suite("Entrega 4 QA captures (opt-in)")
  struct Entrega4ScreenCaptureTests {
    nonisolated static let folder = ProcessInfo.processInfo.environment["PERFORME_QA_CAPTURE_DIR"]

    enum Look: String, CaseIterable, Sendable {
      case claro, escuro, letraGrande = "letra-grande"
      var dark: Bool { self == .escuro }
      var size: DynamicTypeSize { self == .letraGrande ? .accessibility2 : .large }
    }

    @Test(.enabled(if: folder != nil), arguments: Look.allCases)
    func nutritionAndTraining(_ look: Look) async throws {
      let folder = try #require(Self.folder)
      var nutritionRaw = try NutritionWindowFixture().raw()
      var days = try #require(nutritionRaw["days"] as? [[String: Any]])
      // Only the day with stored targets may carry them (the read model
      // rejects targets on an "unavailable" day).
      days[2]["targets"] = ["source": "daily_snapshot", "calories_kcal": 1800, "protein_g": 140]
      nutritionRaw["days"] = days
      let nutrition = try NutritionWindowFixture().snapshot(nutritionRaw)
      let nutritionModel = NutritionWindowModel(
        provider: NutritionCaptureProvider(value: nutrition), expectedAuthUserID: nutrition.authUserID)
      await nutritionModel.load(revision: 0)
      try capture(
        NutritionWindowContentView(model: nutritionModel, revision: 0),
        name: "alimentacao-dia-\(look.rawValue)", look: look, folder: folder)
      nutritionModel.period = .week
      try capture(
        NutritionWindowContentView(model: nutritionModel, revision: 0),
        name: "alimentacao-semana-\(look.rawValue)", look: look, folder: folder, height: 3200)

      let training = try TrainingWindowFixture().snapshot()
      let trainingModel = TrainingWindowModel(
        provider: TrainingCaptureProvider(value: training), expectedAuthUserID: training.authUserID)
      await trainingModel.load(revision: 0)
      if let day = training.days.first(where: { !$0.workouts.isEmpty }) { trainingModel.selectDay(day.localDate) }
      try capture(
        VStack(spacing: BodyFlowSpacing.md) {
          ConversationalEntryRow(entry: ConversationalDestinations.registerTraining)
          TrainingWindowContentView(model: trainingModel, revision: 0)
        }.padding(.horizontal, BodyFlowSpacing.md),
        name: "treino-\(look.rawValue)", look: look, folder: folder)
    }

    private func capture<V: View>(
      _ view: V, name: String, look: Look, folder: String, height: CGFloat = 1700
    ) throws {
      let controller = UIHostingController(
        rootView: view
          .frame(width: 393, alignment: .top)
          .frame(maxHeight: .infinity, alignment: .top)
          .background(BodyFlowColor.background)
          .environment(\.locale, Locale(identifier: "pt_BR"))
          .environment(\.dynamicTypeSize, look.size)
          .environment(\.colorScheme, look.dark ? .dark : .light)
          .environment(\.bodyFlowReduceMotion, true))
      controller.traitOverrides.userInterfaceStyle = look.dark ? .dark : .light
      let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        .flatMap(\.windows)
      let key = windows.first { $0.isKeyWindow }
      let window = try #require(key)
      window.addSubview(controller.view)
      defer { controller.view.removeFromSuperview() }
      controller.view.frame = CGRect(x: 0, y: 0, width: 393, height: height)
      for _ in 0..<5 {
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
      }
      let renderer = UIGraphicsImageRenderer(bounds: controller.view.bounds)
      let image = renderer.image { _ in
        _ = controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
      }
      let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      let data = try #require(image.pngData())
      try data.write(to: url)
    }
  }

  private struct NutritionCaptureProvider: NutritionWindowProviding {
    let value: NutritionWindowSnapshot
    func nutritionWindow(date: String?) async throws -> NutritionWindowSnapshot { value }
  }

  private struct TrainingCaptureProvider: TrainingWindowProviding {
    let value: TrainingWindowSnapshot
    func trainingWindow(date: String?) async throws -> TrainingWindowSnapshot { value }
  }
#endif
