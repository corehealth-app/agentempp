import XCTest

@MainActor
final class ConversationalNavigationUITests: XCTestCase {
    func testCandidateShowsFourApprovedVisibleTabsAndReadOnlyFlow() {
        let app = launch(candidate: true)
        defer { app.terminate() }
        let bar = tabBar(app)
        guard bar.waitForExistence(timeout: 15) else { XCTFail("Root bar missing: \(app.debugDescription)"); return }
        XCTAssertEqual(bar.buttons.count, 4)
        let ids = ["tab.hoje", "tab.plano", "tab.registrar", "tab.progresso"]
        XCTAssertEqual(ids.map { bar.buttons[$0].label }, ["Flow", "Alimentação", "Treino", "Jornada"])
        XCTAssertFalse(bar.buttons["tab.perfil"].exists)
        XCTAssertTrue(element("flow.read-only", app).waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["flow.send"].exists)
        XCTAssertFalse(app.textFields["flow.composer"].exists)
        let screens = ["screen.flow-chat", "screen.alimentacao", "screen.treino", "screen.jornada"]
        for (id, screen) in zip(ids, screens) {
            let button = tabBar(app).buttons[id]
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            button.tap()
            XCTAssertTrue(element(screen, app).waitForExistence(timeout: 8), "Missing \(screen)")
            XCTAssertTrue(tabBar(app).buttons[id].isSelected)
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "candidate-four-tabs-journey"; attachment.lifetime = .keepAlways; add(attachment)
    }

    /// Entrega 4: the "Mais" menu is gone; each of its six entries is one
    /// tap from a visible root (see ConversationalDestinations).
    func testEveryFormerMoreEntryIsReachableWithoutTheMenu() {
        let app = launch(candidate: true)
        defer { app.terminate() }
        XCTAssertTrue(tabBar(app).waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["navigation.secondary-menu"].exists, "The Mais menu must be gone")

        // Resumo do dia: Flow's top bar.
        tap("navigation.day-summary", app)
        XCTAssertTrue(app.navigationBars["Resumo do dia"].waitForExistence(timeout: 8))
        XCTAssertTrue(tabBar(app).buttons["tab.hoje"].isSelected)
        XCTAssertTrue(element("day-summary.register-meal", app).waitForExistence(timeout: 4))
        XCTAssertTrue(element("day-summary.register-water", app).exists)
        back(app)

        // Registrar treino: the Training tab.
        tabBar(app).buttons["tab.registrar"].tap()
        XCTAssertTrue(element("screen.treino", app).waitForExistence(timeout: 8))
        XCTAssertTrue(element("training.register", app).waitForExistence(timeout: 8))

        // Peso, histórico e conversas anteriores: Journey.
        tabBar(app).buttons["tab.progresso"].tap()
        XCTAssertTrue(element("screen.jornada", app).waitForExistence(timeout: 8))
        XCTAssertTrue(element("journey.register-weight", app).waitForExistence(timeout: 8))
        tap("journey.history", app)
        XCTAssertTrue(element("screen.history", app).waitForExistence(timeout: 8))
        XCTAssertTrue(tabBar(app).buttons["tab.progresso"].isSelected)
        back(app)
        tap("journey.earlier-conversations", app)
        XCTAssertTrue(element("screen.flow-chat", app).waitForExistence(timeout: 8))
        back(app)

        // Meus planos e Biblioteca: inside Profile, from any root's top bar.
        tap("navigation.profile", app)
        XCTAssertTrue(element("screen.perfil", app).waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["profile.tutorial"].exists, "The five-tab spotlight is not offered on the preview")
        tap("profile.plans", app)
        XCTAssertTrue(element("screen.plano", app).waitForExistence(timeout: 8))
        back(app)
        tap("profile.library", app)
        XCTAssertTrue(element("screen.library", app).waitForExistence(timeout: 8))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "candidate-library-from-profile"; attachment.lifetime = .keepAlways; add(attachment)
    }

    /// Journey draws weight, streaks, reevaluation and block in its overview;
    /// the progress content below keeps only what the overview does not show.
    func testJourneyShowsEachFigureOnce() {
        let app = launch(candidate: true)
        defer { app.terminate() }
        XCTAssertTrue(tabBar(app).waitForExistence(timeout: 15))
        tabBar(app).buttons["tab.progresso"].tap()
        XCTAssertTrue(element("journey.overview", app).waitForExistence(timeout: 8))
        XCTAssertTrue(element("progress.received-values", app).waitForExistence(timeout: 8))
        func count(_ id: String) -> Int { app.descendants(matching: .any).matching(identifier: id).count }
        // Once, in the overview.
        XCTAssertEqual(count("journey.weight.value"), 1)
        XCTAssertEqual(count("journey.streak"), 1)
        XCTAssertEqual(count("journey.reevaluation"), 1)
        XCTAssertLessThanOrEqual(count("progress.block.detail"), 1)
        // Not again below it.
        XCTAssertEqual(count("progress.profile-weight"), 0)
        XCTAssertEqual(count("progress.trends.weight"), 0)
        XCTAssertEqual(count("progress.consistency"), 0)
        XCTAssertEqual(count("progress.metric.next-reevaluation"), 0)
        if count("progress.block.detail") == 1 {
            XCTAssertEqual(count("progress.metric.completed-blocks"), 0)
        }
        // What only the old content had stays, once.
        XCTAssertEqual(count("progress.body"), 1)
        XCTAssertEqual(count("progress.metric.body-fat"), 1,
                       "Body fat exists only in the old content and stays once")
        XCTAssertEqual(count("progress.dates"), 1)
        XCTAssertEqual(count("progress.summary"), 1)
    }

    func testPlansPushedFromProfileRetainJourneyOriginAndTabPathsSurviveSwitch() {
        let app = launch(candidate: true)
        defer { app.terminate() }
        XCTAssertTrue(tabBar(app).waitForExistence(timeout: 15))
        tabBar(app).buttons["tab.progresso"].tap()
        XCTAssertTrue(element("screen.jornada", app).waitForExistence(timeout: 8))
        tap("navigation.profile", app)
        XCTAssertTrue(element("screen.perfil", app).waitForExistence(timeout: 8))
        tap("profile.plans", app)
        XCTAssertTrue(element("screen.plano", app).waitForExistence(timeout: 8))
        XCTAssertTrue(tabBar(app).buttons["tab.progresso"].isSelected)
        tabBar(app).buttons["tab.plano"].tap()
        XCTAssertTrue(element("screen.alimentacao", app).waitForExistence(timeout: 8))
        tabBar(app).buttons["tab.progresso"].tap()
        XCTAssertTrue(element("screen.plano", app).waitForExistence(timeout: 8))
        XCTAssertTrue(tabBar(app).buttons["tab.progresso"].isSelected)
    }

    func testTrainingKeepsUnavailableRecordedFactsSeparateFromTheExistingPlan() {
        let app = launch(candidate: true)
        defer { app.terminate() }
        XCTAssertTrue(tabBar(app).waitForExistence(timeout: 15))
        tabBar(app).buttons["tab.registrar"].tap()
        XCTAssertTrue(element("screen.treino", app).waitForExistence(timeout: 8))
        // This local fixture has no official training-window provider. Missing
        // authority must not be presented as an empty confirmed day.
        XCTAssertTrue(app.buttons["training.retry"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Nenhuma atividade registrada")).firstMatch.exists)
        let picker = app.segmentedControls["training.section"]
        XCTAssertTrue(picker.exists)
        picker.buttons["Plano"].tap()
        XCTAssertTrue(element("plan.training", app).waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["training.retry"].exists)
        picker.buttons["Realizado"].tap()
        XCTAssertTrue(app.buttons["training.retry"].waitForExistence(timeout: 8))
        XCTAssertTrue(tabBar(app).buttons["tab.registrar"].isSelected)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "training-recorded-authority-unavailable-plan-preserved"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testDefaultLaunchKeepsFiveLegacyTabs() {
        let app = launch(candidate: false)
        defer { app.terminate() }
        let bar = tabBar(app)
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        XCTAssertEqual(bar.buttons.count, 5)
        XCTAssertEqual(["tab.hoje", "tab.plano", "tab.registrar", "tab.progresso", "tab.perfil"].map { bar.buttons[$0].label },
            ["Hoje", "Plano", "Registrar", "Progresso", "Perfil"])
        XCTAssertTrue(element("screen.hoje", app).waitForExistence(timeout: 8))
        XCTAssertFalse(element("flow.read-only", app).exists)
    }

    private func launch(candidate: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-prompt14-loaded"]
        if candidate { app.launchArguments.append("--ui-testing-conversational-navigation") }
        app.launchArguments += ["-AppleLanguages", "(pt-BR)", "-AppleLocale", "pt_BR"]
        app.launch()
        return app
    }
    private func tabBar(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["navigation.tab-bar"].firstMatch
    }
    private func element(_ identifier: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }
    private func tap(_ identifier: String, _ app: XCUIApplication) {
        let control = element(identifier, app)
        XCTAssertTrue(control.waitForExistence(timeout: 8), "Missing \(identifier)")
        if !control.isHittable { app.swipeUp() }
        control.tap()
    }
    private func back(_ app: XCUIApplication) {
        let buttons = app.navigationBars.buttons.allElementsBoundByIndex
        guard let button = buttons.min(by: { $0.frame.minX < $1.frame.minX }) else { XCTFail("Missing native back action"); return }
        XCTAssertTrue(button.isHittable)
        button.tap()
    }
}
