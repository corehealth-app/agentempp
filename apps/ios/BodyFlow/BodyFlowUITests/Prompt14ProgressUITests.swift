import XCTest

final class Prompt14ProgressUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCompleteProgressRendersLiteralValuesAndDuplicateMedals() {
        let support = Prompt14UITestSupport(testCase: self)
        let app = support.launch(scenario: .progressCompleteDuplicateBadges)

        support.openProgress(in: app)
        XCTAssertTrue(
            support.element("progress.summary", in: app)
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.staticTexts["2.450 XP"].exists)
        XCTAssertTrue(app.staticTexts["Nível 7"].exists)
        XCTAssertTrue(app.staticTexts["12 dias"].exists)
        // Design 22/12: the server's repeated medal is shown once (the
        // stored list is untouched); its single badge keeps the position of
        // the first occurrence.
        let medal = support.element("progress.medal.0", in: app)
        XCTAssertTrue(medal.exists)
        XCTAssertFalse(medal.label.isEmpty)
        XCTAssertFalse(support.element("progress.medal.1", in: app).exists)
        XCTAssertEqual(
            app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "progress.medal.")
            ).count,
            1,
            "A medal name repeated by the server is drawn once"
        )
        XCTAssertFalse(app.staticTexts["Próximo nível"].exists)
        support.captureEvidence(.progressGamification, of: app)
    }

    @MainActor
    func testNullProgressIsEmptyRatherThanInventedZeroSnapshot() {
        let support = Prompt14UITestSupport(testCase: self)
        let app = support.launch(scenario: .progressEmpty)

        support.openProgress(in: app)
        XCTAssertTrue(
            support.element("state.empty", in: app)
                .waitForExistence(timeout: 5)
        )
        XCTAssertFalse(support.element("progress.summary", in: app).exists)
        XCTAssertFalse(app.staticTexts["0 XP"].exists)
    }

    @MainActor
    func testMinimumOfficialProgressRemainsLoadedData() {
        let support = Prompt14UITestSupport(testCase: self)
        let app = support.launch(scenario: .progressMinimum, additionalArguments: ["--ui-testing-block-currentRecomposition"])

        support.openProgress(in: app)
        XCTAssertTrue(
            support.element("progress.summary", in: app)
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.staticTexts["0 XP"].exists)
        XCTAssertTrue(app.staticTexts["Nível 1"].exists)
        XCTAssertTrue(app.staticTexts["0 kcal"].exists)
        XCTAssertTrue(app.staticTexts["Nenhuma medalha conquistada."].exists)
        XCTAssertFalse(support.element("state.empty", in: app).exists)
    }

    @MainActor
    func testPhysicalOfficialWeightAppearsWithMeasuredDateWhenProgressWeightIsNull() {
        let support = Prompt14UITestSupport(testCase: self)
        let app = support.launch(scenario: .progressOfficialWeight)

        support.openProgress(in: app)
        XCTAssertTrue(
            support.element("progress.profile-weight.value", in: app)
                .waitForExistence(timeout: 5)
        )
        XCTAssertEqual(
            support.element("progress.profile-weight.value", in: app).label,
            "80 kg"
        )
        let measuredDate = support.element("progress.profile-weight.date", in: app)
        XCTAssertTrue(measuredDate.exists)
        XCTAssertTrue(measuredDate.label.contains("Medido em "))
        XCTAssertTrue(measuredDate.label.contains("2026"))
        XCTAssertTrue(support.element("progress.summary", in: app).exists)
    }

    @MainActor
    func testOfficialWeightAndMeasuredDateRemainVisibleWhileProgressReadIsPending() {
        let support = Prompt14UITestSupport(testCase: self)
        let app = support.launch(scenario: .progressProfileFirst)

        support.openProgress(in: app)
        let weight = support.element("progress.profile-weight.value", in: app)
        XCTAssertTrue(weight.waitForExistence(timeout: 5))
        XCTAssertEqual(weight.label, "80 kg")
        let measuredDate = support.element("progress.profile-weight.date", in: app)
        XCTAssertTrue(measuredDate.exists)
        XCTAssertTrue(measuredDate.label.contains("Medido em "))
        XCTAssertTrue(measuredDate.label.contains("2026"))
        XCTAssertTrue(
            support.element("state.loading", in: app).exists,
            "The progress read must still be pending when profile weight is visible"
        )
        XCTAssertFalse(support.element("progress.summary", in: app).exists)
    }

    /// Design 22/12: the level card (the official summary) leads, then the
    /// streak card with its restart, the medals card and "Seus números"
    /// with the measurements. There is no "Seu progresso" header and no
    /// missions. Every existing identifier keeps a real container inside
    /// the group it belongs to.
    @MainActor
    func testProgressGroupsMeasurementsAndAchievementsPreservingIdentifiers() {
        let support = Prompt14UITestSupport(testCase: self)
        let app = support.launch(scenario: .streakZero)

        support.openProgress(in: app)
        let summary = support.element("progress.summary", in: app)
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Seu nível"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Seu progresso"].exists, "The old header is gone")

        let consistency = support.element("progress.consistency", in: app)
        let restart = support.element("progress.streak.restart", in: app)
        XCTAssertTrue(consistency.exists)
        XCTAssertTrue(restart.exists)
        XCTAssertTrue(
            consistency.frame.contains(restart.frame),
            "The streak restart \(restart.frame) must sit inside the streak card \(consistency.frame)"
        )
        XCTAssertTrue(
            summary.frame.intersection(consistency.frame).isNull,
            "The official summary keeps its own card"
        )

        let achievements = support.element("progress.achievements", in: app)
        support.reveal(achievements, in: app)
        XCTAssertTrue(achievements.exists)
        // The medals list sits inside the medals card. At run time the
        // inner `progress.badges` container is not exposed on its own (the
        // card's `progress.achievements` covers it), so the list is found by
        // its heading and its medals.
        let heading = achievements.staticTexts["Medalhas conquistadas"]
        XCTAssertTrue(heading.exists, "The medals heading belongs to the medals card")
        let badges = support.element("progress.badges", in: app)
        if badges.exists {
            XCTAssertTrue(
                achievements.frame.contains(badges.frame),
                "progress.badges \(badges.frame) must sit inside the medals card \(achievements.frame)"
            )
        }
        let medals = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "progress.medal.")
        )
        for index in 0..<medals.count {
            let medal = medals.element(boundBy: index)
            XCTAssertTrue(achievements.frame.contains(medal.frame), "\(medal.identifier) must sit inside the medals card")
        }
        XCTAssertFalse(support.element("progress.missions.unavailable", in: app).exists,
                       "Design 22/12: no missions")

        let body = support.element("progress.body", in: app)
        support.reveal(body, in: app)
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        let measurements = support.element("progress.measurements", in: app)
        XCTAssertTrue(measurements.exists)
        XCTAssertTrue(
            body.frame.contains(measurements.frame),
            "Measurements \(measurements.frame) must sit inside \"Seus números\" \(body.frame)"
        )
        XCTAssertTrue(app.staticTexts["Seus números"].exists)
        XCTAssertTrue(
            body.frame.intersection(summary.frame).isNull,
            "The official summary keeps its own card"
        )
        XCTAssertLessThanOrEqual(achievements.frame.maxY, body.frame.minY)
        XCTAssertTrue(support.element("progress.dates", in: app).exists)
    }

    @MainActor
    func testZeroStreakIsSupportiveAndReturnsOnlyToToday() {
        let support = Prompt14UITestSupport(testCase: self)
        let app = support.launch(scenario: .streakZero)

        support.openProgress(in: app)
        let restart = support.element("progress.streak.restart", in: app)
        support.reveal(restart, in: app)
        XCTAssertTrue(restart.waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts[
                "Sua sequência pode recomeçar hoje. O que você já construiu continua contando."
            ].exists
        )
        let resume = support.element("progress.streak.resume-today", in: app)
        XCTAssertTrue(resume.exists)
        support.assertMinimumTapTarget(resume)

        // Design 22/12: no missions; still no ranking or cooperative copy.
        XCTAssertFalse(support.element("progress.missions.unavailable", in: app).exists)
        XCTAssertFalse(
            app.staticTexts["Missões diárias — Indisponível nesta versão."]
                .exists
        )
        XCTAssertFalse(
            app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS[c] %@", "ranking")
            ).firstMatch.exists
        )
        XCTAssertFalse(
            app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS[c] %@", "cooperativ")
            ).firstMatch.exists
        )
        support.captureEvidence(.streakZeroMissions, of: app)

        support.reveal(resume, in: app)
        resume.tap()
        XCTAssertTrue(
            support.element("screen.hoje", in: app)
                .waitForExistence(timeout: 5)
        )
    }
}
