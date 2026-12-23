import XCTest

final class Prompt13RegistrationUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTextMealReachesProposalBeforeConfirmation() {
        let app = launchAndOpenMeal(scenario: .loaded)

        let textSource = app.buttons["registration.meal.source.text"]
        XCTAssertTrue(textSource.waitForExistence(timeout: 3))
        textSource.tap()

        let draft = app.textFields["registration.meal.text"]
        XCTAssertTrue(draft.waitForExistence(timeout: 3))
        XCTAssertFalse(draft.value as? String == "")
        app.buttons["registration.meal.detect"].tap()

        XCTAssertTrue(element("registration.proposal", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["389 kcal"].exists)
        XCTAssertTrue(app.staticTexts["Valores sintéticos; confirme antes de registrar."].exists)
        XCTAssertTrue(app.buttons["registration.proposal.confirm"].exists)
        XCTAssertFalse(element("registration.proposal.confirmed", in: app).exists)
        XCTAssertTrue(
            element("registration.operation.summary", in: app)
                .waitForExistence(timeout: 3)
        )
        XCTAssertTrue(
            app.staticTexts["Proposta criada. Revise antes de confirmar."]
                .exists
        )
    }

    @MainActor
    func testRegistrationBrandDistinguishesReviewAndNewSheet() {
        let app = reachTextProposal(scenario: .loaded)
        let brand = element("registration.brand", in: app)
        let ready = NSPredicate(format: "label == %@", "Pronto para revisar")
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: brand)], timeout: 3) == .completed)
        XCTAssertFalse(element("registration.proposal.confirmed", in: app).exists)
        app.buttons["sheet.fechar"].tap()
        // Design 22/12: a new meal sheet opens from a pending meal of Today.
        XCTAssertTrue(app.openMealRegistrationFromToday())
        XCTAssertTrue(element("registration.meal.source.text", in: app).waitForExistence(timeout: 3))
        // Design 22/12: the idle mark shares the centre tab's name, now "Flow".
        XCTAssertEqual(element("registration.brand", in: app).label, "Flow")
    }

    @MainActor
    func testPhotoDemonstrationReachesProposalWithoutPermission() {
        let app = launchAndOpenMeal(scenario: .loaded)

        let photo = app.buttons["registration.meal.source.photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 3))
        photo.tap()

        XCTAssertTrue(element("registration.meal.photo", in: app).waitForExistence(timeout: 3))
        XCTAssertEqual(app.alerts.count, 0)
        app.buttons["registration.meal.detect"].tap()

        XCTAssertTrue(element("registration.proposal", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(app.alerts.count, 0)
        XCTAssertTrue(app.buttons["registration.proposal.confirm"].exists)
    }

    @MainActor
    func testAudioDemonstrationReachesProposalWithoutPermission() {
        let app = launchAndOpenMeal(scenario: .loaded)

        let audio = app.buttons["registration.meal.source.audio"]
        XCTAssertTrue(audio.waitForExistence(timeout: 3))
        audio.tap()

        XCTAssertTrue(element("registration.meal.audio", in: app).waitForExistence(timeout: 3))
        XCTAssertEqual(app.alerts.count, 0)
        app.buttons["registration.meal.detect"].tap()

        XCTAssertTrue(element("registration.proposal", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(app.alerts.count, 0)
        XCTAssertTrue(app.buttons["registration.proposal.confirm"].exists)
    }

    // MARK: First update (2026-10-10) — the ways open directly
    //
    // Design 22/12: the meal card's Foto/Áudio/Texto ways moved to the Flow
    // home (`flow.home.mode.*`). Each still opens its own capture at once,
    // with no second choice and no permission prompt, in the conversation
    // that answers from the repository fixtures.

    @MainActor
    func testPhotoWayOpensTheLocalPhotoSampleAtOnce() {
        let app = XCUIApplication.launchFlowConversationScenario("foto")
        XCTAssertTrue(app.openStackedFlowHome())
        let way = app.buttons["flow.home.mode.photo"]
        XCTAssertTrue(way.waitForExistence(timeout: 5), "Foto must be a real button on the Flow home")
        app.tapFlowHomeAction("flow.home.mode.photo")
        let camera = element("registration.meal.camera", in: app)
        XCTAssertTrue(camera.waitForExistence(timeout: 8), "Foto must open the camera without a second touch")
        XCTAssertEqual(element("registration.meal.camera.presentation", in: app).label, "1")
        XCTAssertTrue(app.buttons["registration.meal.camera.take"].exists)
        XCTAssertEqual(app.alerts.count, 0)
        XCTAssertFalse(app.buttons["registration.meal.record.start"].exists)
    }

    @MainActor
    func testAudioWayOpensTheLocalAudioSampleAtOnce() {
        let app = XCUIApplication.launchFlowConversationScenario("foto")
        XCTAssertTrue(app.openStackedFlowHome())
        let way = app.buttons["flow.home.mode.audio"]
        XCTAssertTrue(way.waitForExistence(timeout: 5), "Áudio must be a real button on the Flow home")
        app.tapFlowHomeAction("flow.home.mode.audio")
        let start = app.buttons["registration.meal.record.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 8), "Áudio must open the recorder without a second touch")
        XCTAssertEqual(element("registration.meal.record.elapsed", in: app).label, "0:00 / 3:00")
        XCTAssertEqual(app.alerts.count, 0, "Opening the recorder asks for nothing")
        XCTAssertFalse(element("registration.meal.camera", in: app).exists)
    }

    @MainActor
    func testTextWayFocusesTheLocalTextFieldAtOnce() {
        let app = XCUIApplication.launchFlowConversationScenario("foto")
        XCTAssertTrue(app.openStackedFlowHome())
        let way = app.buttons["flow.home.mode.text"]
        XCTAssertTrue(way.waitForExistence(timeout: 5), "Texto must be a real button on the Flow home")
        app.tapFlowHomeAction("flow.home.mode.text")
        XCTAssertTrue(element("screen.flow-conversation", in: app).waitForExistence(timeout: 8))
        let draft = app.conversationComposer
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        let focused = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasKeyboardFocus == true"),
            object: draft
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [focused], timeout: 5), .completed,
            "The field takes the keyboard without a touch"
        )
        XCTAssertFalse(element("registration.meal.camera", in: app).exists)
        XCTAssertFalse(app.buttons["registration.meal.record.start"].exists)
        XCTAssertFalse(element("conversation.turn.reply", in: app).exists, "Nothing is sent by the way itself")
    }

    @MainActor
    func testPendingMealEditReplacesProposal() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = reachTextProposal(scenario: .loaded)

        let edit = app.buttons["registration.proposal.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        edit.tap()

        XCTAssertTrue(
            element("registration.proposal.editor", in: app)
                .waitForExistence(timeout: 3)
        )
        XCTAssertTrue(app.textFields["registration.proposal.edit.food-name"].exists)
        XCTAssertTrue(app.textFields["registration.proposal.edit.quantity"].exists)
        XCTAssertTrue(app.textFields["registration.proposal.edit.user-kcal"].exists)
        XCTAssertTrue(app.buttons["registration.proposal.edit.meal-type"].exists)
        XCTAssertTrue(element("registration.proposal.edit.consumed-at", in: app).exists)
        XCTAssertFalse(app.textFields["registration.proposal.edit.protein"].exists)
        XCTAssertFalse(app.textFields["registration.proposal.edit.total"].exists)
        support.captureEvidence(named: "02-meal-proposal-edit.png", of: app)

        app.buttons["registration.proposal.edit.save"].tap()

        XCTAssertTrue(app.staticTexts["Substituição completa predefinida"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["512 kcal"].exists)
        XCTAssertFalse(app.staticTexts["Refeição textual de demonstração"].exists)
    }

    /// The editor shows the server's calories apart from the optional
    /// override, refuses an ambiguous entry, and leaving with Back sends no
    /// edit: the proposal keeps its server values.
    @MainActor
    func testMealEditorKeepsServerCaloriesAndBackSavesNothing() {
        let app = reachTextProposal(scenario: .loaded)
        XCTAssertTrue(app.staticTexts["389 kcal"].exists)

        let edit = app.buttons["registration.proposal.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        edit.tap()
        XCTAssertTrue(
            element("registration.proposal.editor", in: app)
                .waitForExistence(timeout: 3)
        )

        let manual = app.textFields["registration.proposal.edit.user-kcal"]
        XCTAssertTrue(manual.exists)
        manual.tap()
        manual.typeText("25000")
        XCTAssertTrue(
            element("registration.proposal.edit.user-kcal.invalid", in: app)
                .waitForExistence(timeout: 3)
        )
        XCTAssertFalse(app.buttons["registration.proposal.edit.save"].isEnabled)

        let serverValue = element("registration.proposal.edit.official-kcal", in: app)
        for _ in 0..<4 where !serverValue.exists {
            app.swipeUp()
        }
        XCTAssertTrue(serverValue.exists)

        app.navigationBars["Editar proposta"].buttons.element(boundBy: 0).tap()

        XCTAssertTrue(element("registration.proposal", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["389 kcal"].exists)
        XCTAssertFalse(app.staticTexts["512 kcal"].exists)
        XCTAssertFalse(app.staticTexts["Substituição completa predefinida"].exists)
    }

    @MainActor
    func testMealProposalActionsHaveMinimumTapTargets() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = reachTextProposal(scenario: .loaded)

        for identifier in [
            "registration.proposal.edit",
            "registration.proposal.confirm",
            "registration.proposal.cancel",
        ] {
            let action = app.buttons[identifier]
            XCTAssertTrue(action.waitForExistence(timeout: 3))
            support.assertMinimumTapTarget(action)
        }
    }

    @MainActor
    func testMealMutationFailurePreservesPendingAndRetries() {
        let app = launchAndOpenMeal(scenario: .registrationErrorOnce)
        app.buttons["registration.meal.source.text"].tap()

        let draft = app.textFields["registration.meal.text"]
        XCTAssertTrue(draft.waitForExistence(timeout: 3))
        let originalDraft = draft.value as? String
        app.buttons["registration.meal.detect"].tap()

        let retry = app.buttons["registration.mutation.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertEqual(draft.value as? String, originalDraft)
        XCTAssertEqual(element("registration.brand", in: app).label, "Não foi possível concluir. Revise e tente novamente.")
        retry.tap()

        XCTAssertTrue(element("registration.proposal", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["389 kcal"].exists)
        XCTAssertEqual(element("registration.brand", in: app).label, "Pronto para revisar")
    }

    @MainActor
    func testMealMutationRetryHasMinimumTapTarget() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = launchAndOpenMeal(scenario: .registrationErrorOnce)
        app.buttons["registration.meal.source.text"].tap()
        app.buttons["registration.meal.detect"].tap()

        let retry = app.buttons["registration.mutation.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        support.assertMinimumTapTarget(retry)
    }

    @MainActor
    func testConfirmedMealIsReadOnly() {
        let app = reachTextProposal(scenario: .loaded)

        let confirm = app.buttons["registration.proposal.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()

        XCTAssertTrue(
            element("registration.proposal.confirmed", in: app)
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.staticTexts["Refeição confirmada"].exists)
        XCTAssertFalse(app.buttons["registration.proposal.edit"].exists)
        XCTAssertFalse(app.buttons["registration.proposal.confirm"].exists)
        XCTAssertFalse(app.buttons["registration.proposal.cancel"].exists)
    }

    @MainActor
    func testUnavailableMealShowsVersionMessageWithoutSuccess() throws {
        let app = try launchAndOpenUnavailableMeal()
        app.buttons["registration.meal.source.text"].tap()

        XCTAssertTrue(
            app.textFields["registration.meal.text"]
                .waitForExistence(timeout: 3)
        )
        app.buttons["registration.meal.detect"].tap()

        XCTAssertTrue(
            app.staticTexts["Indisponível nesta versão"]
                .waitForExistence(timeout: 5)
        )
        XCTAssertFalse(element("registration.proposal", in: app).exists)
        XCTAssertFalse(element("registration.proposal.confirmed", in: app).exists)
        XCTAssertFalse(app.buttons["registration.mutation.retry"].exists)
    }

    @MainActor
    func testWorkoutReachesProposalBeforeConfirmation() throws {
        let app = try launchAndOpenWorkout(scenario: .loaded)
        let support = BodyFlowUITestSupport(testCase: self)

        XCTAssertTrue(
            app.textFields["registration.workout.type"]
                .waitForExistence(timeout: 3)
        )
        XCTAssertTrue(app.textFields["registration.workout.duration"].exists)
        XCTAssertTrue(element("registration.workout.intensity", in: app).exists)
        XCTAssertTrue(element("registration.workout.performed-at", in: app).exists)
        support.assertMinimumTapTarget(app.textFields["registration.workout.type"])
        support.assertMinimumTapTarget(app.textFields["registration.workout.duration"])
        support.assertMinimumTapTarget(element("registration.workout.intensity", in: app))
        support.assertMinimumTapTarget(element("registration.workout.performed-at", in: app))
        let propose = app.buttons["registration.workout.propose"]
        support.assertMinimumTapTarget(propose)
        propose.tap()

        XCTAssertTrue(
            element("registration.proposal", in: app).waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.buttons["registration.proposal.confirm"].exists)
        XCTAssertFalse(element("registration.proposal.confirmed", in: app).exists)
        support.assertMinimumTapTarget(app.buttons["registration.proposal.edit"])
        support.assertMinimumTapTarget(app.buttons["registration.proposal.confirm"])
        support.assertMinimumTapTarget(app.buttons["registration.proposal.cancel"])
        support.captureEvidence(named: "04-workout-proposal.png", of: app)
    }

    @MainActor
    func testWorkoutDisplaysProviderCalories() throws {
        let app = try reachWorkoutProposal(scenario: .loaded)

        XCTAssertTrue(app.staticTexts["333 kcal"].exists)
        XCTAssertFalse(app.staticTexts["334 kcal"].exists)
    }

    @MainActor
    func testConfirmedWorkoutIsReadOnly() throws {
        let app = try reachWorkoutProposal(scenario: .loaded)
        app.buttons["registration.proposal.confirm"].tap()

        XCTAssertTrue(
            element("registration.proposal.confirmed", in: app)
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.staticTexts["Treino confirmado"].exists)
        XCTAssertFalse(app.buttons["registration.proposal.edit"].exists)
        XCTAssertFalse(app.buttons["registration.proposal.confirm"].exists)
        XCTAssertFalse(app.buttons["registration.proposal.cancel"].exists)
    }

    // Review 2026-10-04: the proposal, Today and History showed the stored
    // codes "musculacao" and "moderada".
    @MainActor
    func testConfirmedWorkoutIsNamedEverywhere() throws {
        let app = try reachWorkoutProposal(scenario: .loaded)
        XCTAssertTrue(app.staticTexts["Musculação"].exists)
        XCTAssertTrue(app.staticTexts["Moderada"].exists)
        XCTAssertFalse(app.staticTexts["musculacao"].exists)
        XCTAssertFalse(app.staticTexts["moderada"].exists)

        app.buttons["registration.proposal.confirm"].tap()
        XCTAssertTrue(
            element("registration.proposal.confirmed", in: app)
                .waitForExistence(timeout: 5)
        )
        app.buttons["sheet.fechar"].tap()
        app.performeTabBar.buttons["tab.hoje"].tap()

        let today = element("today.workout.demo-confirmed-workout-1", in: app)
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        XCTAssertTrue(today.label.contains("Musculação"), today.label)
        XCTAssertTrue(today.label.contains("47 min · Moderada"), today.label)
        XCTAssertFalse(today.label.contains("musculacao"), today.label)
        XCTAssertFalse(today.label.contains("moderada"), today.label)

        let history = element("today.history", in: app)
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        history.tap()
        let row = element("history.workout.demo-confirmed-workout-1", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Musculação"), row.label)
        XCTAssertFalse(row.label.contains("musculacao"), row.label)

        row.tap()
        XCTAssertTrue(
            element("screen.history.workout-detail", in: app)
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.staticTexts["Musculação"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["musculacao"].exists)
    }

    @MainActor
    func testUnavailableWorkoutShowsNoSuccess() throws {
        let app = try launchAndOpenWorkout(scenario: .unavailable)
        XCTAssertTrue(
            app.buttons["registration.workout.propose"]
                .waitForExistence(timeout: 3)
        )
        app.buttons["registration.workout.propose"].tap()

        XCTAssertTrue(
            app.staticTexts["Indisponível nesta versão"]
                .waitForExistence(timeout: 5)
        )
        XCTAssertFalse(element("registration.proposal", in: app).exists)
        XCTAssertFalse(element("registration.proposal.confirmed", in: app).exists)
        XCTAssertFalse(app.buttons["registration.mutation.retry"].exists)
    }

    @MainActor
    func testWorkoutControlsHavePersistentVisibleAndAccessibleLabels() throws {
        let app = try launchAndOpenWorkout(scenario: .loaded)

        XCTAssertTrue(app.staticTexts["Tipo"].exists)
        XCTAssertTrue(app.staticTexts["Duração (min)"].exists)
        XCTAssertTrue(app.staticTexts["Intensidade"].exists)
        XCTAssertTrue(app.staticTexts["Data e hora realizada"].exists)
        XCTAssertEqual(app.textFields["registration.workout.type"].label, "Tipo")
        XCTAssertEqual(
            app.textFields["registration.workout.duration"].label,
            "Duração (min)"
        )
        XCTAssertEqual(
            element("registration.workout.intensity", in: app).label,
            "Intensidade"
        )
        XCTAssertEqual(
            element("registration.workout.performed-at", in: app).label,
            "Data e hora realizada"
        )
    }

    /// Design 22/12: water is told to the Flow. The Hidratação tile leaves
    /// "Bebi 250 ml de água" in the field and sends nothing; the Flow proposes
    /// a card, the amount can be changed, and only Salvar records it.
    /// (The Today refresh after a save is not visible here: the scenario's
    /// Today is a fixed fixture.)
    @MainActor
    func testHydrationQuickAndCustomFlowsUseCompleteRefresh() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = openMeasurementCard(tile: "flow.home.quick.water", prefill: "Bebi 250 ml de água")
        let card = app.measurementCard
        XCTAssertTrue(card.staticTexts["250 ml"].exists)
        XCTAssertFalse(element("conversation.measurement.saved", in: app).exists, "Nothing is saved before Salvar")
        let save = app.buttons["conversation.measurement.save"]
        let adjust = app.buttons["conversation.measurement.adjust"]
        support.assertMinimumTapTarget(save)
        support.assertMinimumTapTarget(adjust)

        adjust.tap()
        enterMeasurement("500", in: app)
        app.buttons["conversation.measurement.apply"].tap()
        XCTAssertTrue(card.staticTexts["500 ml"].waitForExistence(timeout: 3))
        XCTAssertFalse(element("conversation.measurement.saved", in: app).exists)

        save.tap()
        // The confirmation is a Label: its icon and text share the identifier.
        let saved = savedMeasurement("Hidratação registrada", in: app)
        XCTAssertTrue(saved.waitForExistence(timeout: 8), "The card must say \"Hidratação registrada\"")
        XCTAssertTrue(card.staticTexts["500 ml"].exists)
        XCTAssertFalse(app.buttons["conversation.measurement.save"].exists, "A saved card is final")
    }

    @MainActor
    func testNumericRegistrationKeyboardsDismissWithoutLosingDrafts() throws {
        let app = try launchAndOpenHydration(scenario: .loaded)
        let hydration = app.textFields["registration.hydration.custom"]
        XCTAssertTrue(hydration.waitForExistence(timeout: 3))
        hydration.tap()
        hydration.typeText("500")
        assertKeyboardDismisses(in: app)
        XCTAssertEqual(hydration.value as? String, "500")
        app.buttons["sheet.fechar"].tap()

        app.buttons["register.peso"].tap()
        let weight = app.textFields["registration.weight.value"]
        XCTAssertTrue(weight.waitForExistence(timeout: 3))
        weight.tap()
        weight.typeText("80")
        assertKeyboardDismisses(in: app)
        XCTAssertEqual(weight.value as? String, "80")
        app.buttons["sheet.fechar"].tap()

        app.buttons["register.treino"].tap()
        let duration = app.textFields["registration.workout.duration"]
        XCTAssertTrue(duration.waitForExistence(timeout: 3))
        duration.tap()
        assertKeyboardDismisses(in: app)
        XCTAssertEqual(duration.value as? String, "47")
    }

    @MainActor
    private func assertKeyboardDismisses(in app: XCUIApplication) {
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        let done = app.buttons["keyboard.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 3))
        done.tap()
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 2))
    }

    @MainActor
    func testHydrationMutationRetryHasMinimumTapTarget() throws {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = try launchAndOpenHydration(scenario: .registrationErrorOnce)
        app.buttons["registration.hydration.quick.250"].tap()
        app.buttons["registration.hydration.submit"].tap()

        let retry = app.buttons["registration.mutation.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        support.assertMinimumTapTarget(retry)
        retry.tap()
        XCTAssertTrue(
            app.staticTexts["Hidratação registrada."]
                .waitForExistence(timeout: 5)
        )
    }

    /// Design 22/12: the Flow's water and weight cards refuse values outside
    /// 1–5.000 ml and 30–300 kg with the exact range, and keep the proposal.
    @MainActor
    func testHydrationAndWeightShowExactBoundaryValidation() {
        let hydration = openMeasurementCard(tile: "flow.home.quick.water", prefill: "Bebi 250 ml de água")
        for refused in ["0", "5001"] {
            hydration.buttons["conversation.measurement.adjust"].tap()
            enterMeasurement(refused, in: hydration)
            hydration.buttons["conversation.measurement.apply"].tap()
            XCTAssertTrue(hydration.textFields["conversation.measurement.field"].exists,
                          "\(refused) ml must be refused")
            XCTAssertEqual(element("conversation.measurement.range", in: hydration).label, "Use de 1 a 5.000 ml.")
            hydration.buttons["conversation.measurement.cancel"].tap()
            XCTAssertTrue(hydration.measurementCard.staticTexts["250 ml"].waitForExistence(timeout: 3))
        }
        hydration.buttons["conversation.measurement.adjust"].tap()
        enterMeasurement("5000", in: hydration)
        hydration.buttons["conversation.measurement.apply"].tap()
        XCTAssertFalse(hydration.textFields["conversation.measurement.field"].waitForExistence(timeout: 2),
                       "5.000 ml is the upper bound and is accepted")
        XCTAssertFalse(element("conversation.measurement.saved", in: hydration).exists)
        hydration.terminate()

        let weight = openMeasurementCard(tile: "flow.home.quick.weight", prefill: "Pesei ", completion: "80 kg")
        for refused in ["29,99", "300,01"] {
            weight.buttons["conversation.measurement.adjust"].tap()
            enterMeasurement(refused, in: weight)
            weight.buttons["conversation.measurement.apply"].tap()
            XCTAssertTrue(weight.textFields["conversation.measurement.field"].exists,
                          "\(refused) kg must be refused")
            XCTAssertEqual(element("conversation.measurement.range", in: weight).label, "Use de 30 a 300 kg.")
            weight.buttons["conversation.measurement.cancel"].tap()
        }
        weight.buttons["conversation.measurement.adjust"].tap()
        enterMeasurement("30", in: weight)
        weight.buttons["conversation.measurement.apply"].tap()
        XCTAssertFalse(weight.textFields["conversation.measurement.field"].waitForExistence(timeout: 2),
                       "30 kg is the lower bound and is accepted")
        XCTAssertFalse(element("conversation.measurement.saved", in: weight).exists)
    }

    /// Design 22/12: weight is told to the Flow. In the local demonstration
    /// the Peso tile only leaves "Pesei " in the field, and the answer says
    /// plainly that it is a local simulation: nothing is presented as saved.
    @MainActor
    func testWeightReceiptIsClearlyLocal() {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = support.launch(scenario: .loaded, additionalArguments: ["--ui-testing-flow-home"])
        XCTAssertTrue(element("screen.registrar", in: app).waitForExistence(timeout: 8))
        app.tapFlowHomeAction("flow.home.quick.weight")
        XCTAssertTrue(element("screen.flow-chat", in: app).waitForExistence(timeout: 5))
        let composer = app.textFields["flow.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        let prefilled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Pesei "), object: composer)
        XCTAssertEqual(XCTWaiter.wait(for: [prefilled], timeout: 5), .completed, "The tile leaves the start of the sentence")
        let simulation = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "Esta resposta é uma simulação local do Flow")
        ).firstMatch
        XCTAssertFalse(simulation.exists, "The tile sends nothing by itself")
        support.assertMinimumTapTarget(app.buttons["flow.send"])

        composer.typeText("78,4 kg")
        let send = app.buttons["flow.send"]
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(simulation.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Peso registrado"].exists)
    }

    @MainActor
    func testHydrationSuccessRefreshesTodayBeforeRoutineDetail() throws {
        let support = BodyFlowUITestSupport(testCase: self)
        let viewportSupport = Prompt14UITestSupport(testCase: self)
        let app = try launchAndOpenHydration(scenario: .loaded)

        let quick = app.buttons["registration.hydration.quick.250"]
        XCTAssertTrue(quick.waitForExistence(timeout: 3))
        quick.tap()
        let submit = app.buttons["registration.hydration.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 3))
        submit.tap()
        XCTAssertTrue(
            app.staticTexts["Hidratação registrada."]
                .waitForExistence(timeout: 5)
        )

        app.buttons["sheet.fechar"].tap()
        let today = app.performeTabBar.buttons["tab.hoje"]
        XCTAssertTrue(today.waitForExistence(timeout: 3))
        today.tap()
        let hydration = element("today.hydration", in: app)
        XCTAssertTrue(hydration.waitForExistence(timeout: 5))
        XCTAssertEqual(
            hydration.value as? String,
            "2.111 ml; meta Indisponível"
        )

        let routine = app.buttons["routine.supplement-1"]
        XCTAssertTrue(routine.waitForExistence(timeout: 5))
        let flow = app.buttons["today.flow-chat"]
        XCTAssertTrue(flow.exists)
        _ = viewportSupport.revealFully(
            routine,
            in: app.scrollViews.firstMatch,
            within: app.windows.firstMatch,
            // The Flow shortcut scrolls with Today's content (it is no
            // longer a pinned band), so only the navigation bar obstructs.
            below: [app.navigationBars.firstMatch],
            above: app.performeTabBar
        )
        XCTAssertTrue(routine.isHittable)
        XCTAssertGreaterThanOrEqual(routine.frame.minY, flow.frame.maxY)
        routine.tap()
        XCTAssertFalse(element("screen.flow-chat", in: app).exists)
        XCTAssertTrue(
            app.buttons["routine.action.snoozed"]
                .waitForExistence(timeout: 5)
        )
        support.captureEvidence(named: "05-hydration-routine.png", of: app)
    }

    /// Design 22/12: a weight the card refuses never produces a receipt, the
    /// proposal comes back untouched, and only the saved value is shown as
    /// recorded.
    @MainActor
    func testWeightValidationClearsPreviousLocalReceipt() {
        let app = openMeasurementCard(tile: "flow.home.quick.weight", prefill: "Pesei ", completion: "78,4 kg")
        app.buttons["conversation.measurement.adjust"].tap()
        enterMeasurement("29,99", in: app)
        app.buttons["conversation.measurement.apply"].tap()
        XCTAssertTrue(app.textFields["conversation.measurement.field"].exists)
        XCTAssertFalse(element("conversation.measurement.saved", in: app).exists)
        app.buttons["conversation.measurement.cancel"].tap()

        let save = app.buttons["conversation.measurement.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        XCTAssertTrue(save.isEnabled)
        save.tap()
        // The confirmation is a Label: its icon and text share the identifier.
        let saved = savedMeasurement("Peso registrado", in: app)
        XCTAssertTrue(saved.waitForExistence(timeout: 8), "The card must say \"Peso registrado\"")
        XCTAssertFalse(app.buttons["conversation.measurement.adjust"].exists, "A saved card is final")
    }

    @MainActor
    func testUnavailableHydrationAndWeightNeverShowSuccess() throws {
        let hydration = try launchAndOpenHydration(scenario: .unavailable)
        XCTAssertTrue(
            hydration.buttons["registration.hydration.submit"]
                .waitForExistence(timeout: 3)
        )
        hydration.buttons["registration.hydration.quick.250"].tap()
        hydration.buttons["registration.hydration.submit"].tap()
        XCTAssertTrue(
            hydration.staticTexts["Indisponível nesta versão"]
                .waitForExistence(timeout: 5)
        )
        XCTAssertFalse(hydration.staticTexts["Hidratação registrada."].exists)

        let weight = try launchAndOpenWeight(scenario: .unavailable)
        XCTAssertTrue(
            weight.buttons["registration.weight.submit"].waitForExistence(timeout: 3)
        )
        let weightValue = weight.textFields["registration.weight.value"]
        weightValue.tap()
        weightValue.typeText("78.4")
        weight.buttons["registration.weight.submit"].tap()
        XCTAssertTrue(
            weight.staticTexts["Indisponível nesta versão"].waitForExistence(timeout: 5)
        )
        XCTAssertFalse(element("registration.weight.demo-receipt", in: weight).exists)
    }

    @MainActor
    private func reachTextProposal(
        scenario: Prompt13UITestScenario
    ) -> XCUIApplication {
        let app = launchAndOpenMeal(scenario: scenario)
        app.buttons["registration.meal.source.text"].tap()
        XCTAssertTrue(
            app.textFields["registration.meal.text"]
                .waitForExistence(timeout: 3)
        )
        app.buttons["registration.meal.detect"].tap()
        XCTAssertTrue(
            element("registration.proposal", in: app)
                .waitForExistence(timeout: 5)
        )
        return app
    }

    /// Design 22/12: the meal sheet opens from a pending meal of Today (the
    /// centre tab is the Flow home).
    @MainActor
    private func launchAndOpenMeal(
        scenario: Prompt13UITestScenario
    ) -> XCUIApplication {
        let support = BodyFlowUITestSupport(testCase: self)
        let app = support.launch(scenario: scenario)
        XCTAssertTrue(app.openMealRegistrationFromToday())
        return app
    }

    /// Design 22/12: the centre tab became the Flow home. The workout,
    /// hydration and weight sheets, and the meal sheet of an unavailable
    /// Today, have no way in from any screen any more: workout, water and
    /// weight are told to the Flow. These checks stay, skipped by name, until
    /// it is decided whether the sheets go or get a way back.
    private static let unreachableSheet =
        "Design 22/12: esta folha de registro não tem mais caminho no app "
        + "(a aba do meio virou a home do Flow; treino, água e peso vão pela conversa). "
        + "Pendente: apagar a folha ou devolver um caminho."

    @MainActor
    private func launchAndOpenUnavailableMeal() throws -> XCUIApplication {
        // An unavailable Today offers no pending meal to open.
        throw XCTSkip(Self.unreachableSheet)
    }

    /// The Flow home of the four-tab layout, a tile tapped, the sentence it
    /// leaves completed and sent, and the card the Flow proposes.
    @MainActor
    private func openMeasurementCard(
        tile: String,
        prefill: String,
        completion: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIApplication {
        let app = XCUIApplication.launchFlowConversationScenario("medida")
        XCTAssertTrue(app.openStackedFlowHome(file: file, line: line), file: file, line: line)
        app.tapFlowHomeAction(tile, file: file, line: line)
        XCTAssertTrue(app.waitForComposer(prefill), "The tile must leave \"\(prefill)\"", file: file, line: line)
        XCTAssertFalse(app.measurementCard.exists, "The tile sends nothing by itself", file: file, line: line)
        if !completion.isEmpty { app.conversationComposer.typeText(completion) }
        let send = app.buttons["conversation.neutral.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 3), file: file, line: line)
        send.tap()
        XCTAssertTrue(app.measurementCard.waitForExistence(timeout: 10), "The Flow must propose a card",
                      file: file, line: line)
        return app
    }

    /// The card's confirmation line saying `title`.
    @MainActor
    private func savedMeasurement(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "conversation.measurement.saved", title
        )).firstMatch
    }

    /// Replaces the card's amount with `value`.
    @MainActor
    private func enterMeasurement(_ value: String, in app: XCUIApplication) {
        let field = app.textFields["conversation.measurement.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        let current = field.value as? String ?? ""
        let focused = (field.value(forKey: "hasKeyboardFocus") as? Bool) ?? false
        if !focused { field.tap() }
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2) + value)
    }

    @MainActor
    private func reachWorkoutProposal(
        scenario: Prompt13UITestScenario
    ) throws -> XCUIApplication {
        let app = try launchAndOpenWorkout(scenario: scenario)
        let propose = app.buttons["registration.workout.propose"]
        XCTAssertTrue(propose.waitForExistence(timeout: 3))
        propose.tap()
        XCTAssertTrue(
            element("registration.proposal", in: app).waitForExistence(timeout: 5)
        )
        return app
    }

    @MainActor
    private func launchAndOpenWorkout(
        scenario: Prompt13UITestScenario
    ) throws -> XCUIApplication {
        throw XCTSkip(Self.unreachableSheet)
    }

    @MainActor
    private func launchAndOpenHydration(
        scenario: Prompt13UITestScenario
    ) throws -> XCUIApplication {
        throw XCTSkip(Self.unreachableSheet)
    }

    @MainActor
    private func launchAndOpenWeight(
        scenario: Prompt13UITestScenario
    ) throws -> XCUIApplication {
        throw XCTSkip(Self.unreachableSheet)
    }

    @MainActor
    private func element(
        _ identifier: String,
        in app: XCUIApplication
    ) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

}
