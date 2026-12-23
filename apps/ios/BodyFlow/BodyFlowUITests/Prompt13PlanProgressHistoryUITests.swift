import XCTest

final class Prompt13PlanProgressHistoryUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testPlanShowsOnlyStableContractFields() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = support.launch(scenario: .loaded)

        app.performeTabBar.buttons["Plano"].tap()
        XCTAssertTrue(element("screen.plano", in: app).waitForExistence(timeout: 5))

        // Design 22/12: the Plan tab shows the plan card, the week, the note
        // and the nutrition card; the labelled contract fields moved to the
        // plan's detail. Nothing outside the contract appears on either.
        XCTAssertTrue(element("plan.training", in: app).waitForExistence(timeout: 3))
        for absent in ["Planejadas", "Concluídas", "opaque"] {
            XCTAssertFalse(app.staticTexts[absent].exists, absent)
        }
        support.captureEvidence(named: "06-plan.png", of: app)

        let detail = element("plan.detail", in: app)
        reveal(detail, in: app)
        XCTAssertTrue(detail.exists)
        support.assertMinimumTapTarget(detail)
        detail.tap()
        XCTAssertTrue(
            element("screen.plan.detail", in: app).waitForExistence(timeout: 3)
        )
        for label in [
            "Seu treino", "Tipo", "Frequência", "Equipamentos",
            "Sua alimentação", "Validade",
        ] {
            let text = app.staticTexts[label].firstMatch
            for _ in 0..<6 where !text.exists { app.swipeUp() }
            XCTAssertTrue(text.exists, "The plan's detail must show \(label)")
        }
        // The plan's note is one element read as "Recado do seu plano, …".
        let note = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND label BEGINSWITH %@", "plan.training.notes", "Recado do seu plano, "
        )).firstMatch
        for _ in 0..<6 where !note.exists { app.swipeUp() }
        XCTAssertTrue(note.exists, "The plan's detail must show its note")
        for absent in ["Planejadas", "Concluídas", "opaque"] {
            XCTAssertFalse(app.staticTexts[absent].exists, absent)
        }
    }

    @MainActor
    func testPlanEmptyDiffersFromUnavailable() {
        let support = BodyFlowUITestSupport(testCase: self)
        let empty = support.launch(scenario: .empty)
        empty.performeTabBar.buttons["Plano"].tap()
        XCTAssertTrue(empty.staticTexts["Nada por aqui"].waitForExistence(timeout: 5))
        empty.terminate()

        let unavailable = support.launch(scenario: .unavailable)
        unavailable.performeTabBar.buttons["Plano"].tap()
        XCTAssertTrue(
            unavailable.staticTexts["Indisponível nesta versão"]
                .waitForExistence(timeout: 5)
        )
        XCTAssertFalse(element("state.retry", in: unavailable).exists)
    }

    @MainActor
    func testProgressShowsReceivedValues() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = support.launch(scenario: .loaded, additionalArguments: ["--ui-testing-block-currentRecomposition"])

        app.performeTabBar.buttons["Progresso"].tap()
        XCTAssertTrue(
            element("progress.received-values", in: app)
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.staticTexts["7.420 XP"].exists)
        XCTAssertTrue(app.staticTexts["6.999 kcal"].exists)
        XCTAssertTrue(app.staticTexts["78,4 kg"].exists)
    }

    @MainActor
    func testBlockDetailUsesTodaySnapshot() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = support.launch(scenario: .loaded, additionalArguments: ["--ui-testing-block-currentRecomposition"])

        app.performeTabBar.buttons["Progresso"].tap()
        let detail = element("progress.block.detail", in: app)
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        support.assertMinimumTapTarget(detail)
        detail.tap()

        XCTAssertTrue(
            element("screen.block7700.detail", in: app)
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.staticTexts["2.500 kcal"].waitForExistence(timeout: 5))
        // The storage origin is not part of what the person reads.
        XCTAssertFalse(app.staticTexts["user_progress"].exists)
        XCTAssertFalse(app.staticTexts["Origem"].exists)
        XCTAssertFalse(app.staticTexts["6.999 kcal"].exists)
        support.captureEvidence(named: "07-progress-block.png", of: app)
    }

    @MainActor
    func testUnavailableBlockDoesNotShowZero() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = support.launch(scenario: .incomplete, additionalArguments: ["--ui-testing-block-currentRecomposition"])

        app.performeTabBar.buttons["Progresso"].tap()
        let detail = element("progress.block.detail", in: app)
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        detail.tap()

        XCTAssertTrue(
            element("screen.block7700.detail", in: app)
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(
            app.staticTexts["Indisponível nesta versão"].waitForExistence(timeout: 5)
        )
        XCTAssertFalse(app.staticTexts["0 kcal"].exists)
        XCTAssertFalse(app.staticTexts["0%"].exists)
    }

    @MainActor
    func testHistoryKeepsMatchingMealRowsSeparate() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = support.launch(scenario: .loaded)

        openHistory(in: app)

        XCTAssertTrue(element("history.meals", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(
            element("history.workouts", in: app).waitForExistence(timeout: 5)
        )
        XCTAssertTrue(element("history.meal.demo-history-meal-row-1", in: app).exists)
        XCTAssertTrue(element("history.meal.demo-history-meal-row-2", in: app).exists)
        support.captureEvidence(named: "08-main-history.png", of: app)
    }

    @MainActor
    func testIndividualMealLogDetailShowsOnlySelectedRow() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = support.launch(scenario: .loaded)

        openHistory(in: app)
        let meal = element("history.meal.demo-history-meal-row-1", in: app)
        XCTAssertTrue(meal.waitForExistence(timeout: 5))
        meal.tap()

        XCTAssertTrue(app.staticTexts["Registro de alimento"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Arroz integral sintético"].exists)
        XCTAssertFalse(app.staticTexts["Feijão sintético"].exists)
        XCTAssertFalse(app.staticTexts["Refeição completa"].exists)
        support.captureEvidence(
            named: "03-individual-meal-log-detail.png",
            of: app
        )
    }

    @MainActor
    func testHistoryHasOnlyMealsAndWorkouts() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = support.launch(scenario: .loaded)

        openHistory(in: app)

        XCTAssertTrue(element("history.meals", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("history.workouts", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Peso"].exists)
        XCTAssertFalse(app.staticTexts["Hidratação"].exists)
        XCTAssertFalse(app.staticTexts["Suplementos"].exists)
        XCTAssertFalse(app.staticTexts["Medicamentos"].exists)
    }

    @MainActor
    func testHistoryHasNoLoadMore() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = support.launch(scenario: .loaded)

        openHistory(in: app)

        XCTAssertTrue(element("history.meals", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(element("history.load-more", in: app).exists)
        XCTAssertFalse(app.buttons["Carregar mais"].exists)
    }

    @MainActor
    func testHistoryGlobalEmptyRequiresBothSectionsEmpty() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = support.launch(scenario: .empty)

        openHistory(in: app)

        XCTAssertTrue(element("history.empty", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(element("history.meals", in: app).exists)
        XCTAssertFalse(element("history.workouts", in: app).exists)
    }

    @MainActor
    func testStaleHistoryRetryUsesMinimumTapTarget() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = support.launch(scenario: .staleOffline)

        openHistory(in: app)
        XCTAssertTrue(
            element("history.meal.demo-history-meal-row-1", in: app)
                .waitForExistence(timeout: 5)
        )
        let refresh = element("state.retry", in: app)
        XCTAssertTrue(refresh.waitForExistence(timeout: 5))

        support.assertMinimumTapTarget(refresh)
    }

    @MainActor
    func testWorkoutDetailScrollsWithLongValueAtAccessibleDynamicType() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = support.launch(
            scenario: .loaded,
            additionalArguments: [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL",
            ]
        )

        openHistory(in: app)
        let workout = element("history.workout.demo-history-workout-1", in: app)
        XCTAssertTrue(workout.waitForExistence(timeout: 5))
        workout.tap()

        XCTAssertTrue(
            app.staticTexts["Treino de corrida intervalada em terreno inclinado com recuperação ativa entre séries"]
                .waitForExistence(timeout: 5)
        )
        app.swipeUp()
        XCTAssertTrue(
            app.staticTexts["Energia estimada: 287 kcal"].waitForExistence(timeout: 5)
        )
    }

    @MainActor
    private func element(
        _ identifier: String,
        in app: XCUIApplication
    ) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<4 where !element.exists {
            app.swipeUp()
        }
    }

    @MainActor
    private func openHistory(in app: XCUIApplication) {
        XCTAssertTrue(element("today.history", in: app).waitForExistence(timeout: 5))
        element("today.history", in: app).tap()
        XCTAssertTrue(element("screen.history", in: app).waitForExistence(timeout: 5))
    }
}
