import XCTest

/// QA captures of the four-tab navigation in the demo app. Runs only when
/// the runner gets a folder (`TEST_RUNNER_PERFORME_QA_CAPTURE_DIR`) and a
/// look name (`TEST_RUNNER_PERFORME_QA_LOOK`: claro, escuro, letra-grande).
/// The simulator's own appearance decides light or dark.
@MainActor
final class Entrega4CaptureUITests: XCTestCase {
    func testCaptureFourTabScreens() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["PERFORME_QA_CAPTURE_DIR"] else {
            throw XCTSkip("QA captures run only on request")
        }
        let look = environment["PERFORME_QA_LOOK"] ?? "claro"
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-prompt14-loaded",
                               "--ui-testing-conversational-navigation",
                               "-AppleLanguages", "(pt-BR)", "-AppleLocale", "pt_BR"]
        if look == "letra-grande" {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launch()
        defer { app.terminate() }
        let bar = app.descendants(matching: .any)["navigation.tab-bar"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 15))

        func save(_ name: String) throws {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.2))
            let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(look).png")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try app.screenshot().pngRepresentation.write(to: url)
        }
        func open(_ id: String) {
            let control = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 8), "Missing \(id)")
            if !control.isHittable { app.swipeUp() }
            control.tap()
        }
        func back() {
            let buttons = app.navigationBars.buttons.allElementsBoundByIndex
            buttons.min(by: { $0.frame.minX < $1.frame.minX })?.tap()
        }

        try save("01-flow-barra")
        open("navigation.day-summary")
        XCTAssertTrue(app.navigationBars["Resumo do dia"].waitForExistence(timeout: 8))
        try save("02-resumo-do-dia")
        app.swipeUp()
        try save("03-resumo-do-dia-registrar")
        back()

        bar.buttons["tab.plano"].tap()
        try save("04-alimentacao-demo")
        bar.buttons["tab.registrar"].tap()
        try save("05-treino-demo")

        bar.buttons["tab.progresso"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["journey.overview"].firstMatch.waitForExistence(timeout: 8))
        try save("06-jornada")
        app.swipeUp()
        try save("07-jornada-historico")
        app.swipeUp()
        try save("07b-jornada-fim")

        open("navigation.profile")
        XCTAssertTrue(app.descendants(matching: .any)["screen.perfil"].firstMatch.waitForExistence(timeout: 8))
        try save("08-perfil")
        app.swipeUp()
        try save("09-perfil-planos")
    }
}
