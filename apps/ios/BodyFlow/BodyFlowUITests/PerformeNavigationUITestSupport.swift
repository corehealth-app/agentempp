import XCTest

extension XCUIApplication {
    /// The custom SwiftUI bar exposes an identified `Other` container.
    /// Its UIKit interaction overlay owns the accessible navigation actions.
    /// Its five real buttons keep the same IDs, labels and selected traits.
    var performeTabBar: XCUIElement {
        otherElements["navigation.tab-bar"].firstMatch
    }

    /// The first meal of Today still waiting for a record. Since the design
    /// of 22/12 the centre tab is the Flow home, so this is where the meal
    /// registration sheet (`sheet.registrar.refeicao`) still opens.
    var todayPendingMealSlot: XCUIElement {
        buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
            "today.meal-slot.", ".register"
        )).firstMatch
    }

    /// Opens the meal registration sheet from a pending meal of Today and
    /// waits for it. Fails the test when Today offers no pending meal.
    @discardableResult
    func openMealRegistrationFromToday(
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        let todayTab = performeTabBar.buttons["tab.hoje"]
        if todayTab.waitForExistence(timeout: 5), !todayTab.isSelected { todayTab.tap() }
        let slot = todayPendingMealSlot
        // Today is a scroll view: the meals sit below the summary.
        for _ in 0..<10 {
            if slot.exists, slot.isHittable { break }
            if !slot.exists, slot.waitForExistence(timeout: 1), slot.isHittable { break }
            scrollViews.firstMatch.swipeUp()
        }
        guard slot.exists, slot.isHittable else {
            XCTFail("Today must offer a pending meal that opens the meal registration", file: file, line: line)
            return false
        }
        slot.tap()
        let sheet = descendants(matching: .any)["sheet.registrar.refeicao"].firstMatch
        let opened = sheet.waitForExistence(timeout: 5)
        XCTAssertTrue(opened, "The pending meal must open the meal registration", file: file, line: line)
        return opened
    }
}

// MARK: Flow home → conversation (design 22/12)

extension XCUIApplication {
    /// The conversation that answers from the repository fixtures
    /// (`FlowConversationScenario`, e.g. `medida`, `foto`): demo mode with the
    /// five tabs opened on the Flow home, in Portuguese. Nothing reaches a
    /// server. (The four-tab layout lost its "Mais" menu, and the Flow home
    /// with it, in Entrega 4.)
    static func launchFlowConversationScenario(
        _ scenario: String,
        additionalArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-testing", "--ui-testing-prompt14-loaded", "--ui-testing-flow-home",
            "--ui-testing-flow-conversation=\(scenario)",
            "-AppleLanguages", "(pt-BR)", "-AppleLocale", "pt_BR",
        ] + additionalArguments
        app.launch()
        return app
    }

    /// The Flow home, the centre tab of the five-tab navigation.
    @discardableResult
    func openStackedFlowHome(file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let field = buttons["flow.home.field"]
        if field.waitForExistence(timeout: 15) { return true }
        let tab = performeTabBar.buttons["tab.registrar"]
        guard tab.waitForExistence(timeout: 5) else {
            XCTFail("The five tabs must offer the Flow home", file: file, line: line)
            return false
        }
        tab.tap()
        let opened = field.waitForExistence(timeout: 8)
        XCTAssertTrue(opened, "The centre tab must open the Flow home", file: file, line: line)
        return opened
    }

    /// Taps one Flow home action after scrolling it clear of the floating
    /// tab bar.
    func tapFlowHomeAction(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let action = buttons[identifier]
        XCTAssertTrue(action.waitForExistence(timeout: 5), "Missing \(identifier)", file: file, line: line)
        let bar = performeTabBar
        func reachable() -> Bool {
            guard action.exists, action.isHittable else { return false }
            return !bar.exists || action.frame.maxY <= bar.frame.minY
        }
        for _ in 0..<6 where !reachable() { swipeUp() }
        XCTAssertTrue(reachable(), "\(identifier) must be reachable", file: file, line: line)
        action.tap()
    }

    /// Design 23/12: foto e áudio moram no campo da conversa, como no
    /// WhatsApp. A home do Flow só tem o campo que abre a conversa.
    func openConversationFromFlowHome(file: StaticString = #filePath, line: UInt = #line) {
        tapFlowHomeAction("flow.home.field", file: file, line: line)
        XCTAssertTrue(descendants(matching: .any)["screen.flow-conversation"].firstMatch
            .waitForExistence(timeout: 8), "The field opens the conversation", file: file, line: line)
    }

    /// The microphone beside the conversation field (the one on screen).
    var conversationMicrophone: XCUIElement {
        let all = buttons.matching(identifier: "conversation.neutral.record-audio")
        _ = all.firstMatch.waitForExistence(timeout: 5)
        return all.allElementsBoundByIndex.first { $0.isHittable } ?? all.firstMatch
    }

    /// The composer of the conversation (neutral intake).
    var conversationComposer: XCUIElement {
        descendants(matching: .any)["conversation.neutral.composer"].firstMatch
    }

    /// The water or weight card the Flow proposes; nothing is saved until
    /// Salvar.
    var measurementCard: XCUIElement {
        descendants(matching: .any)["conversation.measurement.card"].firstMatch
    }

    /// Waits for the composer to hold exactly `text`.
    func waitForComposer(_ text: String, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "value == %@", text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: conversationComposer)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
}
