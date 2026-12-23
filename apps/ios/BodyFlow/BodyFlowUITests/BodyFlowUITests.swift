import XCTest
import UIKit

final class BodyFlowUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testBrandIdentityIsVisibleOnAuthSurface() {
        let app = launchApp(arguments: ["--ui-testing-fresh-auth"])

        XCTAssertTrue(
            element("screen.auth.sign-in", in: app)
                .waitForExistence(timeout: 3)
        )
        assertVisibleBrand(in: app)
    }

    @MainActor
    func testBrandIdentityIsVisibleOnOnboardingSurface() {
        let app = launchApp(arguments: ["--ui-testing-fresh-auth"])
        reachOnboardingWelcome(in: app)

        assertVisibleBrand(in: app)
        assertBrandAndOnboardingProgressDoNotOverlap(in: app)
    }

    @MainActor
    func testBrandIdentityIsVisibleOnAuthenticatedShell() {
        let app = launchApp(arguments: ["--ui-testing"])

        XCTAssertTrue(
            element("screen.hoje", in: app)
                .waitForExistence(timeout: 5)
        )
        XCTAssertEqual(app.staticTexts.matching(identifier: "brand.product-name").count, 0)
        let brand = app.buttons["tab.registrar"]
        XCTAssertTrue(brand.waitForExistence(timeout: 5))
        XCTAssertTrue(brand.isHittable)
        assertMinimumTapTarget(brand)
    }

    @MainActor
    func testFlowChatIsReachableAndReturnsExplicitLocalSimulation() {
        let app = launchApp(arguments: ["--ui-testing"])
        let openFlow = app.buttons["today.flow-chat"]
        XCTAssertTrue(openFlow.waitForExistence(timeout: 5))
        openFlow.tap()

        XCTAssertTrue(
            element("screen.flow-chat", in: app).waitForExistence(timeout: 3)
        )
        let composer = app.textFields["flow.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 3))
        composer.tap()
        composer.typeText("Como esta meu progresso?")
        // Full suite 90e1585: Send was tapped while the keyboard was still
        // moving and the message was never sent. Same readiness gate as the
        // Flow suites (Done accessory required), before the tap.
        guard waitForStableComposerKeyboard(
            composer, action: app.buttons["flow.send"], app: app,
            expectedComposer: "Como esta meu progresso?",
            diagnosticName: "bodyflow-local-simulation-keyboard"
        ) else { return }
        app.buttons["flow.send"].tap()

        XCTAssertTrue(
            app.staticTexts.matching(
                NSPredicate(
                    format: "label CONTAINS %@",
                    "Esta resposta é uma simulação local do Flow"
                )
            ).firstMatch.waitForExistence(timeout: 5)
        )
    }

    @MainActor
    func testFlowEntryAndComposerRemainReachableAtAccessibilityDynamicType() {
        let app = launchApp(arguments: [
            "--ui-testing",
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let openFlow = app.buttons["today.flow-chat"]
        XCTAssertTrue(openFlow.waitForExistence(timeout: 5))
        for _ in 0..<6 where !openFlow.isHittable { app.swipeUp() }
        XCTAssertTrue(openFlow.isHittable)
        openFlow.tap()

        let composer = app.textFields["flow.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 3))
        XCTAssertTrue(composer.isHittable)
        assertMinimumTapTarget(app.buttons["flow.send"])
    }

    @MainActor
    func testBrandIdentityIsVisibleOnProfilePersonaEditor() {
        let app = launchApp(arguments: ["--ui-testing"])
        XCTAssertTrue(
            element("screen.hoje", in: app)
                .waitForExistence(timeout: 5)
        )

        let profileTab = app.performeTabBar.buttons["tab.perfil"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 5))
        profileTab.tap()
        XCTAssertTrue(waitForSelected(profileTab))

        let personaCommand = app.buttons["profile.coach-persona"]
        XCTAssertTrue(personaCommand.waitForExistence(timeout: 3))
        personaCommand.tap()
        let editor = element("screen.profile.coach-persona", in: app)
        XCTAssertTrue(editor.waitForExistence(timeout: 3))

        assertVisibleBrand(in: app, within: editor)
        assertBrandDoesNotOverlapProfileToolbar(in: app)
    }

    @MainActor
    func testFiveTabsAreReachableAndCaptured() {
        let app = launchApp()
        let tabs = [
            ("tab.hoje", "screen.hoje", "01-hoje"),
            ("tab.registrar", "screen.registrar", "02-registrar"),
            ("tab.plano", "screen.plano", "03-plano"),
            ("tab.progresso", "screen.progresso", "04-progresso"),
            ("tab.perfil", "screen.perfil", "05-perfil"),
        ]

        for (tabID, screenID, attachmentName) in tabs {
            let tab = app.performeTabBar.buttons[tabID]
            XCTAssertTrue(tab.waitForExistence(timeout: 3), "A aba \(tabID) deve existir")
            tab.tap()
            XCTAssertTrue(
                waitForSelected(tab),
                "A aba \(tabID) deve concluir a seleção"
            )

            let screen = element(screenID, in: app)
            XCTAssertTrue(screen.waitForExistence(timeout: 3), "A tela \(screenID) deve existir")
            XCTAssertTrue(
                waitForHorizontallySettled(screen, in: app),
                "A tela \(screenID) deve concluir a transição"
            )
            XCTAssertTrue(waitForVisualStability())

            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = attachmentName
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        attachHierarchy(of: app, name: "five-tabs")
    }

    @MainActor
    func testApprovedVisualTabOrderAndCenterActionOpenExistingRegister() {
        assertApprovedTabOrderAndCenterAction(category: nil)
    }

    @MainActor
    func testApprovedVisualTabOrderAndCenterActionOpenExistingRegisterAtLarge() {
        assertApprovedTabOrderAndCenterAction(category: "UICTContentSizeCategoryL")
    }

    @MainActor
    func testApprovedVisualTabOrderAndCenterActionOpenExistingRegisterAtAXXXL() {
        assertApprovedTabOrderAndCenterAction(category: "UICTContentSizeCategoryAccessibilityXXXL")
    }

    @MainActor
    private func assertApprovedTabOrderAndCenterAction(category: String?) {
        var arguments = ["--ui-testing", Prompt13UITestScenario.loaded.rawValue]
        if let category {
            arguments += ["-UIPreferredContentSizeCategoryName", category]
        }
        let app = launchApp(arguments: arguments)
        attachHierarchy(of: app, name: "final-polish-tab-semantics")
        let bar = app.descendants(matching: .any)["navigation.tab-bar"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        let ids = ["tab.hoje", "tab.plano", "tab.registrar", "tab.progresso", "tab.perfil"]
        let tabs = ids.map { bar.buttons[$0] }
        XCTAssertEqual(bar.buttons.count, 5)
        for index in tabs.indices {
            XCTAssertTrue(tabs[index].exists)
            XCTAssertTrue(tabs[index].isHittable)
            XCTAssertGreaterThanOrEqual(tabs[index].frame.width, 44)
            XCTAssertGreaterThanOrEqual(tabs[index].frame.height, 44)
            XCTAssertTrue(app.frame.contains(tabs[index].frame))
            if index > 0 { XCTAssertLessThan(tabs[index - 1].frame.midX, tabs[index].frame.midX) }
        }
        XCTAssertEqual(tabs[2].frame.midX, app.frame.midX, accuracy: 12)
        XCTAssertEqual(tabs[2].label, "Flow")
        tabs[2].tap()
        XCTAssertTrue(element("screen.registrar", in: app).waitForExistence(timeout: 3))
        XCTAssertTrue(waitForSelected(tabs[2]))
        // Design 22/12: the centre action opens the Flow home, never a sheet.
        XCTAssertTrue(element("flow.home.field", in: app).waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["sheet.fechar"].exists)
        capture("final-polish-approved-tabs", app: app)
    }

    @MainActor
    func testTodayNavigationPersistsAcrossTabSwitch() {
        let app = launchApp(arguments: [
            "--ui-testing",
            Prompt13UITestScenario.loaded.rawValue,
        ])
        let nextAction = app.buttons["today.next-action"]
        XCTAssertTrue(nextAction.waitForExistence(timeout: 3))
        nextAction.tap()

        let detail = element("route.hoje.detalhe", in: app)
        XCTAssertTrue(detail.waitForExistence(timeout: 3))

        app.performeTabBar.buttons["tab.registrar"].tap()
        XCTAssertTrue(
            element("screen.registrar", in: app).waitForExistence(timeout: 3)
        )

        app.performeTabBar.buttons["tab.hoje"].tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 3))
        XCTAssertTrue(waitForHorizontallySettled(detail, in: app))
        XCTAssertTrue(waitForVisualStability())
        capture("06-hoje-detalhe-restaurado", app: app)
    }

    @MainActor
    func testRegistrationSheetExplainsNothingWasSaved() {
        // Design 22/12: the centre tab is the Flow home; the meal sheet
        // opens from a pending meal of Today, which needs the loaded day.
        let app = launchApp(arguments: ["--ui-testing", Prompt13UITestScenario.loaded.rawValue])
        XCTAssertTrue(app.openMealRegistrationFromToday())

        let sheet = element("sheet.registrar.refeicao", in: app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 3))
        // Opened from Today, the sheet's identifier resolves to a zero-size
        // element (frame (201, 658, 0, 0) on iPhone 17 Pro), so the settled
        // check is made on the sheet's first real control.
        let firstChoice = app.buttons["registration.meal.source.text"]
        XCTAssertTrue(firstChoice.waitForExistence(timeout: 3))
        XCTAssertTrue(waitForHorizontallySettled(firstChoice, in: app, timeout: 6),
                      "first choice \(firstChoice.frame) window \(app.windows.firstMatch.frame)")
        XCTAssertTrue(waitForVisualStability())
        // Design 22/12: "Demonstração local. Disponibilidade não implica
        // sincronização em Release." belonged to the old Registrar root
        // (RegisterRootView), which no longer has a path in the app. The
        // sheet's own notice below still says nothing leaves the phone.
        XCTAssertTrue(
            app.staticTexts[
                "Demonstração local; sem permissão de mídia ou upload."
            ].waitForExistence(timeout: 3)
        )

        let photo = app.buttons["registration.meal.source.photo"]
        let audio = app.buttons["registration.meal.source.audio"]
        let text = app.buttons["registration.meal.source.text"]
        XCTAssertEqual(photo.label, "Foto — amostra local")
        XCTAssertEqual(audio.label, "Áudio — amostra local")
        XCTAssertEqual(text.label, "Texto")
        XCTAssertEqual(app.alerts.count, 0, "A amostra local não solicita permissão de mídia")
        XCTAssertFalse(app.staticTexts["Registro salvo"].exists)

        capture("07-registro-refeicao", app: app)
        let closeButton = app.buttons["sheet.fechar"]
        XCTAssertEqual(closeButton.label, "Fechar")
        XCTAssertGreaterThanOrEqual(
            closeButton.frame.height,
            44,
            "Fechar deve preservar um alvo de toque de pelo menos 44 pt"
        )
        closeButton.tap()
        XCTAssertFalse(
            element("sheet.registrar.refeicao", in: app)
                .waitForExistence(timeout: 1)
        )
    }

    @MainActor
    func testFreshSignUpReachesDevelopmentConfirmation() {
        let app = launchApp(arguments: ["--ui-testing-fresh-auth"])
        XCTAssertTrue(
            element("screen.auth.sign-in", in: app)
                .waitForExistence(timeout: 3)
        )

        let openSignUp = app.buttons["auth.open-sign-up"]
        assertMinimumTapTarget(openSignUp)
        openSignUp.tap()
        XCTAssertTrue(
            element("screen.auth.sign-up", in: app)
                .waitForExistence(timeout: 3)
        )
        completeSignUpForm(in: app)

        let submit = app.buttons["auth.sign-up.submit"]
        XCTAssertTrue(submit.isHittable, "Criar conta deve ficar acessível com o teclado")
        assertMinimumTapTarget(submit)
        submit.tap()

        XCTAssertTrue(
            element("screen.auth.email-confirmation", in: app)
                .waitForExistence(timeout: 3)
        )
        assertMinimumTapTarget(app.buttons["auth.confirm-development"])
        assertMinimumTapTarget(app.buttons["auth.back-to-sign-in"])
    }

    @MainActor
    func testSignUpLabelsFocusOrderAndSubmitVisibility() {
        let app = launchApp(arguments: ["--ui-testing-fresh-auth"])
        let openSignUp = app.buttons["auth.open-sign-up"]
        XCTAssertTrue(openSignUp.waitForExistence(timeout: 3))
        openSignUp.tap()

        let email = app.textFields["auth.email"]
        let password = app.secureTextFields["auth.password"]
        let confirmation = app.secureTextFields["auth.password-confirmation"]
        XCTAssertTrue(email.waitForExistence(timeout: 3))
        XCTAssertEqual(email.label, "E-mail")
        XCTAssertEqual(password.label, "Senha")
        XCTAssertEqual(confirmation.label, "Confirmar senha")
        XCTAssertTrue(app.staticTexts["E-mail"].exists)
        XCTAssertTrue(app.staticTexts["Senha"].exists)
        XCTAssertTrue(app.staticTexts["Confirmar senha"].exists)

        email.tap()
        XCTAssertTrue(waitForKeyboardFocus(email))
        let submit = app.buttons["auth.sign-up.submit"]
        assertVisibleAndHittable(submit)

        email.typeText("\n")
        XCTAssertTrue(waitForKeyboardFocus(password))
        assertVisibleAndHittable(submit)

        enterSecure("local-pass", in: password, app: app)
        XCTAssertTrue(waitForKeyboardFocus(password))
        assertVisibleAndHittable(submit)

        enterSecure("local-pass", in: confirmation, app: app)
        XCTAssertTrue(waitForKeyboardFocus(confirmation))
        assertVisibleAndHittable(submit)
    }

    @MainActor
    func testSignUpValidationPresentation() {
        let app = launchApp(arguments: ["--ui-testing-fresh-auth"])
        let openSignUp = app.buttons["auth.open-sign-up"]
        XCTAssertTrue(openSignUp.waitForExistence(timeout: 3))
        openSignUp.tap()
        let submit = app.buttons["auth.sign-up.submit"]
        assertVisibleAndHittable(submit)
        submit.tap()

        XCTAssertTrue(
            app.staticTexts[
                "Erros no formulário: Informe seu e-mail. Informe sua senha. Confirme sua senha."
            ]
            .waitForExistence(timeout: 3)
        )
        XCTAssertTrue(app.staticTexts["Informe seu e-mail."].exists)
        XCTAssertTrue(app.staticTexts["Informe sua senha."].exists)
        XCTAssertTrue(app.staticTexts["Confirme sua senha."].exists)
    }

    @MainActor
    func testOnboardingWelcomeHasNoOverlapAtAccessibilityDynamicType() {
        let app = launchApp(arguments: [
            "--ui-testing-fresh-auth",
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        reachOnboardingWelcome(in: app)
        assertVisibleBrand(in: app)
        assertBrandAndOnboardingProgressDoNotOverlap(in: app)

        let displayName = app.textFields["onboarding.display-name"]
        let country = app.buttons["onboarding.country"]
        let timeZone = app.buttons["onboarding.timezone"]
        XCTAssertTrue(displayName.waitForExistence(timeout: 3))
        XCTAssertEqual(displayName.label, "Como você quer ser chamado?")
        XCTAssertTrue(country.waitForExistence(timeout: 3))
        XCTAssertTrue(timeZone.waitForExistence(timeout: 3))
        assertNoOverlap(displayName, country)
        assertNoOverlap(country, timeZone)
        assertMinimumTapTarget(country)
        assertMinimumTapTarget(timeZone)

        let continueButton = app.buttons["onboarding.continue"]
        for _ in 0..<4 where !continueButton.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(
            continueButton.isHittable,
            "Continuar deve ser alcançável no Dynamic Type de acessibilidade"
        )
        assertMinimumTapTarget(continueButton)
    }

    @MainActor
    func testFreshUserCompletesOnboardingAndReachesToday() {
        let app = launchApp(arguments: ["--ui-testing-fresh-auth"])
        XCTAssertTrue(
            element("screen.auth.sign-in", in: app)
                .waitForExistence(timeout: 3)
        )
        let openSignUp = app.buttons["auth.open-sign-up"]
        assertMinimumTapTarget(openSignUp)
        openSignUp.tap()
        completeSignUpForm(in: app)
        app.buttons["auth.sign-up.submit"].tap()
        XCTAssertTrue(
            element("screen.auth.email-confirmation", in: app)
                .waitForExistence(timeout: 3)
        )
        let confirmDevelopment = app.buttons["auth.confirm-development"]
        assertMinimumTapTarget(confirmDevelopment)
        confirmDevelopment.tap()

        XCTAssertTrue(
            element("screen.onboarding.welcome", in: app)
                .waitForExistence(timeout: 3)
        )
        enter(
            "Pessoa Teste",
            in: app.textFields["onboarding.display-name"]
        )
        let continueButton = app.buttons["onboarding.continue"]
        assertMinimumTapTarget(continueButton)
        continueButton.tap()

        XCTAssertTrue(
            element("screen.onboarding.body-data", in: app)
                .waitForExistence(timeout: 3)
        )
        assertMinimumTapTarget(app.buttons["onboarding.back"])
        continueButton.tap()

        XCTAssertTrue(
            element("screen.onboarding.routine", in: app)
                .waitForExistence(timeout: 3)
        )
        continueButton.tap()

        XCTAssertTrue(
            element("screen.onboarding.persona", in: app)
                .waitForExistence(timeout: 3)
        )
        let focusPersona = app.buttons["persona.focus"]
        assertMinimumTapTarget(focusPersona)
        focusPersona.tap()
        XCTAssertTrue(focusPersona.isSelected)
        XCTAssertTrue(focusPersona.label.contains("Selecionado"))
        continueButton.tap()

        XCTAssertTrue(
            element("screen.onboarding.consent", in: app)
                .waitForExistence(timeout: 3)
        )
        let documentKeys = [
            "qa_onboarding_required",
            "qa_onboarding_notice",
            "qa_onboarding_consent",
        ]
        for key in documentKeys {
            let action = app.buttons["onboarding.legal-action.\(key)"]
            for _ in 0..<16 where !action.isHittable { app.swipeUp() }
            XCTAssertTrue(action.isHittable, "A ação explícita \(key) deve ser alcançável")
            action.tap()
            XCTAssertTrue(action.isSelected)
            assertMinimumTapTarget(action)
        }
        continueButton.tap()

        XCTAssertTrue(
            element("screen.onboarding.objective", in: app)
                .waitForExistence(timeout: 3)
        )
        let objective = app.buttons["onboarding.objective.recomposicao"]
        assertMinimumTapTarget(objective)
        objective.tap()
        XCTAssertTrue(objective.isSelected)
        continueButton.tap()

        XCTAssertTrue(
            element("screen.onboarding.completion", in: app)
                .waitForExistence(timeout: 3)
        )
        let goToToday = app.buttons["onboarding.go-to-today"]
        assertMinimumTapTarget(goToToday)
        goToToday.tap()
        XCTAssertTrue(
            element("screen.hoje", in: app)
                .waitForExistence(timeout: 5)
        )
    }

    @MainActor
    func testCompletedFixtureRestoresToTodayAfterRelaunch() {
        let app = launchApp(arguments: ["--ui-testing"])
        XCTAssertTrue(
            element("screen.hoje", in: app)
                .waitForExistence(timeout: 5)
        )

        app.terminate()
        app.launchArguments = ["--ui-testing-preserve-state"]
        app.launch()

        XCTAssertTrue(
            element("screen.hoje", in: app)
                .waitForExistence(timeout: 5)
        )
    }

    @MainActor
    func testProfilePersonaChangeIsReflected() {
        let app = launchApp(arguments: [
            "--ui-testing",
            "--ui-testing-prompt14-persona-stateful",
        ])
        XCTAssertTrue(
            element("screen.hoje", in: app)
                .waitForExistence(timeout: 5)
        )

        let profileTab = app.performeTabBar.buttons["tab.perfil"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 5))
        profileTab.tap()
        XCTAssertTrue(waitForSelected(profileTab))

        let profileScreen = element("screen.perfil", in: app)
        XCTAssertTrue(profileScreen.waitForExistence(timeout: 3))
        XCTAssertTrue(waitForHorizontallySettled(profileScreen, in: app))
        let personaCommand = app.buttons["profile.coach-persona"]
        XCTAssertTrue(personaCommand.waitForExistence(timeout: 3))
        personaCommand.tap()

        XCTAssertTrue(
            element("screen.profile.coach-persona", in: app)
                .waitForExistence(timeout: 3)
        )
        let zen = app.buttons["persona.zen"]
        XCTAssertTrue(zen.waitForExistence(timeout: 3))
        assertMinimumTapTarget(zen)
        zen.tap()
        XCTAssertTrue(zen.isSelected)

        let save = app.buttons["persona.save"]
        XCTAssertTrue(save.isEnabled)
        save.tap()

        XCTAssertFalse(
            element("screen.profile.coach-persona", in: app)
                .waitForExistence(timeout: 3)
        )
        XCTAssertTrue(app.staticTexts["Zen"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testPasswordRecoveryUsesNeutralConfirmation() {
        let app = launchApp(arguments: ["--ui-testing-recovery"])
        XCTAssertTrue(
            element("screen.auth.sign-in", in: app)
                .waitForExistence(timeout: 3)
        )
        let openRecovery = app.buttons["auth.open-recovery"]
        assertMinimumTapTarget(openRecovery)
        openRecovery.tap()

        XCTAssertTrue(
            element("screen.auth.password-recovery", in: app)
                .waitForExistence(timeout: 3)
        )
        enter("person@example.invalid", in: app.textFields["auth.email"])
        let recoverySubmit = app.buttons["auth.recovery.submit"]
        assertMinimumTapTarget(recoverySubmit)
        recoverySubmit.tap()

        XCTAssertTrue(
            element("auth.recovery.confirmation", in: app)
                .waitForExistence(timeout: 3)
        )
        XCTAssertTrue(
            app.staticTexts[
                "Se houver uma conta para este e-mail, enviaremos as instruções de recuperação."
            ]
            .waitForExistence(timeout: 3)
        )
    }

    @MainActor
    func testDeterministicSignInFailureKeepsRetryAvailable() {
        let app = launchApp(arguments: ["--ui-testing-auth-error"])
        XCTAssertTrue(
            element("screen.auth.sign-in", in: app)
                .waitForExistence(timeout: 3)
        )
        enter("person@example.invalid", in: app.textFields["auth.email"])
        enter("local-pass", in: app.secureTextFields["auth.password"])
        app.buttons["auth.sign-in.submit"].tap()

        XCTAssertTrue(
            element("auth.error", in: app)
                .waitForExistence(timeout: 3)
        )
        XCTAssertTrue(
            app.staticTexts[
                "Não foi possível conectar agora. Tente novamente."
            ]
            .waitForExistence(timeout: 3)
        )
        let retry = app.buttons["auth.sign-in.submit"]
        XCTAssertTrue(retry.isEnabled)
        XCTAssertEqual(retry.label, "Entrar")
        assertMinimumTapTarget(retry)
    }

    @MainActor
    private func launchApp(
        arguments: [String] = ["--ui-testing"]
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    @MainActor
    private func enter(_ text: String, in field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText(text)
    }

    @MainActor
    private func completeSignUpForm(in app: XCUIApplication) {
        enter("person@example.invalid", in: app.textFields["auth.email"])
        enterSecure(
            "local-pass",
            in: app.secureTextFields["auth.password"],
            app: app
        )
        enterSecure(
            "local-pass",
            in: app.secureTextFields["auth.password-confirmation"],
            app: app
        )
    }

    @MainActor
    private func reachOnboardingWelcome(in app: XCUIApplication) {
        XCTAssertTrue(
            element("screen.auth.sign-in", in: app)
                .waitForExistence(timeout: 3)
        )
        app.buttons["auth.open-sign-up"].tap()
        completeSignUpForm(in: app)
        app.buttons["auth.sign-up.submit"].tap()
        XCTAssertTrue(
            element("screen.auth.email-confirmation", in: app)
                .waitForExistence(timeout: 3)
        )
        app.buttons["auth.confirm-development"].tap()
        XCTAssertTrue(
            element("screen.onboarding.welcome", in: app)
                .waitForExistence(timeout: 5)
        )
    }

    @MainActor
    private func enterSecure(
        _ text: String,
        in field: XCUIElement,
        app _: XCUIApplication
    ) {
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()

        // iOS 26.5 retains only the final character when XCUI bulk-types
        // into the first new-password field. Dismiss its system strong-password
        // sheet before using a keyboard paste on the real focused field.
        // The sheet holds keyboard focus while it is up (recorded 2026-09-28:
        // "Usar Senha Forte?" over the field, hasKeyboardFocus false for 3 s),
        // so focus is asserted only after the sheet is dismissed.
        if field.identifier == "auth.password" {
            field.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        }
        XCTAssertTrue(waitForKeyboardFocus(field))

        UIPasteboard.general.string = text
        defer { UIPasteboard.general.string = nil }
        field.typeKey("v", modifierFlags: .command)
        if !waitForSecureEntry(field, characterCount: text.count, timeout: 1) {
            // Simulator paste can be rejected after the system strong-password
            // sheet is dismissed. Fall back to exact single-character input;
            // bulk typeText is intentionally avoided because iOS 26.5 drops it.
            field.typeKey("a", modifierFlags: .command)
            field.typeKey(XCUIKeyboardKey.delete, modifierFlags: [])
            for character in text {
                field.typeText(String(character))
            }
        }
        let entered = waitForSecureEntry(field, characterCount: text.count)
        // A secure field exposes masked bullets, so the observed value is safe
        // to report and tells a dropped keystroke apart from a stale value.
        let observed = field.value as? String ?? "<no value>"
        XCTAssertTrue(
            entered,
            "\(field.identifier): observed \(observed.count) chars «\(observed)», expected \(text.count)"
        )
    }

    @MainActor
    private func waitForKeyboardFocus(
        _ field: XCUIElement,
        timeout: TimeInterval = 3
    ) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasKeyboardFocus == true"),
            object: field
        )
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    @MainActor
    private func waitForSecureEntry(
        _ field: XCUIElement,
        characterCount: Int,
        timeout: TimeInterval = 3
    ) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { object, _ in
                guard
                    let element = object as? XCUIElement,
                    let value = element.value as? String
                else {
                    return false
                }
                return value.count == characterCount
            },
            object: field
        )
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    @MainActor
    private func assertNoOverlap(
        _ first: XCUIElement,
        _ second: XCUIElement,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            first.frame.intersection(second.frame).isNull,
            "\(first.identifier) e \(second.identifier) não devem se sobrepor",
            file: file,
            line: line
        )
    }

    @MainActor
    private func assertVisibleAndHittable(
        _ element: XCUIElement,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            element.waitForExistence(timeout: 3),
            "O controle deve existir",
            file: file,
            line: line
        )
        XCTAssertTrue(
            element.isHittable,
            "O controle deve permanecer visível e acionável",
            file: file,
            line: line
        )
        assertMinimumTapTarget(element, file: file, line: line)
    }

    @MainActor
    private func assertMinimumTapTarget(
        _ element: XCUIElement,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            element.waitForExistence(timeout: 3),
            "O controle deve existir",
            file: file,
            line: line
        )
        XCTAssertGreaterThanOrEqual(
            element.frame.width,
            43.99,
            "O alvo deve ter pelo menos 44 pt de largura",
            file: file,
            line: line
        )
        XCTAssertGreaterThanOrEqual(
            element.frame.height,
            43.99,
            "O alvo deve ter pelo menos 44 pt de altura",
            file: file,
            line: line
        )
    }

    @MainActor
    private func assertVisibleBrand(
        in app: XCUIApplication,
        within container: XCUIElement? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let brand: XCUIElement
        if let container {
            brand = container.staticTexts
                .matching(identifier: "brand.product-name")
                .firstMatch
        } else {
            brand = app.staticTexts["brand.product-name"]
        }
        XCTAssertTrue(
            brand.waitForExistence(timeout: 3),
            "Performe AI deve permanecer visível nesta superfície",
            file: file,
            line: line
        )
        XCTAssertEqual(brand.label, "Performe AI", file: file, line: line)
        XCTAssertEqual(
            app.images.matching(
                NSPredicate(format: "label BEGINSWITH %@", "PerformeAISymbol")
            ).count,
            0,
            "O símbolo da marca deve permanecer decorativo no hierarchy acessível",
            file: file,
            line: line
        )

        let visibleFrame = brand.frame.intersection(app.windows.firstMatch.frame)
        XCTAssertFalse(
            visibleFrame.isNull || visibleFrame.isEmpty,
            "Performe AI deve ocupar geometria visível dentro da janela",
            file: file,
            line: line
        )
    }

    @MainActor
    private func assertBrandAndOnboardingProgressDoNotOverlap(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let brand = app.staticTexts["brand.product-name"]
        let progress = element("onboarding.progress", in: app)
        XCTAssertTrue(brand.waitForExistence(timeout: 3), file: file, line: line)
        XCTAssertTrue(progress.waitForExistence(timeout: 3), file: file, line: line)

        let windowFrame = app.windows.firstMatch.frame
        XCTAssertTrue(
            windowFrame.contains(progress.frame),
            "O indicador de etapa deve estar integralmente visível",
            file: file,
            line: line
        )
        XCTAssertTrue(
            brand.frame.intersection(progress.frame).isNull,
            "A marca e o indicador de etapa não devem se sobrepor",
            file: file,
            line: line
        )
        XCTAssertGreaterThanOrEqual(
            progress.frame.minY,
            brand.frame.maxY,
            "O indicador de etapa deve começar abaixo da marca",
            file: file,
            line: line
        )
    }

    @MainActor
    private func assertBrandDoesNotOverlapProfileToolbar(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let editor = element("screen.profile.coach-persona", in: app)
        let brand = editor.staticTexts
            .matching(identifier: "brand.product-name")
            .firstMatch
        let cancel = app.buttons["Cancelar"]
        let save = app.buttons["Salvar"]
        XCTAssertTrue(brand.waitForExistence(timeout: 3), file: file, line: line)
        XCTAssertTrue(cancel.waitForExistence(timeout: 3), file: file, line: line)
        XCTAssertTrue(save.waitForExistence(timeout: 3), file: file, line: line)

        let windowFrame = app.windows.firstMatch.frame
        for element in [brand, cancel, save] {
            XCTAssertTrue(
                windowFrame.contains(element.frame),
                "\(element.label) deve estar integralmente visível",
                file: file,
                line: line
            )
        }
        XCTAssertTrue(
            brand.frame.intersection(cancel.frame).isNull,
            "A marca não deve sobrepor Cancelar",
            file: file,
            line: line
        )
        XCTAssertTrue(
            brand.frame.intersection(save.frame).isNull,
            "A marca não deve sobrepor Salvar",
            file: file,
            line: line
        )
        XCTAssertGreaterThanOrEqual(
            brand.frame.minY,
            max(cancel.frame.maxY, save.frame.maxY),
            "A marca deve começar abaixo da toolbar da sheet",
            file: file,
            line: line
        )
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: identifier)
            .firstMatch
    }

    @MainActor
    private func capture(_ name: String, app: XCUIApplication) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
        attachHierarchy(of: app, name: name)
    }

    @MainActor
    private func waitForSelected(
        _ element: XCUIElement,
        timeout: TimeInterval = 3
    ) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { object, _ in
                (object as? XCUIElement)?.isSelected == true
            },
            object: element
        )
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    @MainActor
    private func waitForHorizontallySettled(
        _ element: XCUIElement,
        in app: XCUIApplication,
        timeout: TimeInterval = 3
    ) -> Bool {
        let window = app.windows.firstMatch
        guard window.waitForExistence(timeout: timeout) else {
            return false
        }

        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { object, _ in
                guard let element = object as? XCUIElement,
                      element.exists else {
                    return false
                }

                let elementFrame = element.frame
                let windowFrame = window.frame
                return abs(elementFrame.midX - windowFrame.midX) <= 1
                    && elementFrame.width > 0
                    && elementFrame.height > 0
            },
            object: element
        )
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    private func waitForVisualStability(
        timeout: TimeInterval = 1.5
    ) -> Bool {
        let deadline = Date().addingTimeInterval(0.4)
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in Date() >= deadline },
            object: NSObject()
        )
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    @MainActor
    private func attachHierarchy(of app: XCUIApplication, name: String) {
        let description = app.debugDescription
        let hierarchy = XCTAttachment(string: description)
        hierarchy.name = "\(name)-accessibility"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        print("BODYFLOW_UI_TREE_BEGIN \(name)")
        print(description)
        print("BODYFLOW_UI_TREE_END \(name)")
    }
}
