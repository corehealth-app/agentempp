import Foundation
import SwiftUI
import Testing
@testable import BodyFlow

@Suite("Flow meal reminders")
struct FlowMealReminderTests {
    private actor Fixture: FlowMealReminderProviding {
        private(set) var skipped: [UUID] = []
        private var result: FlowMealReminder.State = .pending

        func reminder(id: UUID, skip: Bool) -> FlowMealReminder {
            if skip && result == .pending {
                skipped.append(id)
                result = .resolved
            }
            return FlowMealReminder(id: id, localDate: "2026-11-26", mealType: .dinner, state: result)
        }
    }

    @MainActor
    @Test("A reminder uses the actual diary state before preparing a response")
    func respondsOnlyToPendingReminder() async {
        let fixture = Fixture()
        let model = FlowMealReminderModel { fixture }
        let id = UUID()
        model.open(id)
        model.beginAnswer()
        #expect(model.answerMeal == nil)
        await model.refresh(alreadyLogged: true)
        #expect(model.hasNoMatchingMeal)
        model.beginAnswer()
        #expect(model.answerMeal == .jantar)
        await model.refresh(skip: true)
        #expect(model.reminder?.state == .resolved)
        #expect(model.answerMeal == nil)
        #expect(await fixture.skipped == [id])
        model.dismiss()
        #expect(model.reminder == nil)
        #expect(model.id == nil)
    }

    @MainActor
    @Test("An activity notification opens the authenticated conversation without a meal hint")
    func opensActivityCheckIn() async throws {
        let id = UUID()
        let tap = try #require(LocalReminderTap(userInfo: [
            "flow_activity_check_in": id.uuidString,
            "owner": "ef7eaf73",
        ]))
        #expect(tap.destination == .flowMealGap(noticeID: id))
        let inbox = LocalReminderRouteInbox()
        inbox.receive(tap)
        #expect(inbox.take(ownerKey: "another", flowOwnerKey: "01234567") == nil)
        inbox.receive(tap)
        #expect(inbox.take(ownerKey: "authenticated", flowOwnerKey: "ef7eaf73") == tap)

        let activity = try JSONDecoder().decode(FlowMealReminder.self, from: Data("""
        {"id":"\(id.uuidString)","local_date":"2026-12-01","kind":"activity","meal_type":null,"state":"pending"}
        """.utf8))
        let model = FlowMealReminderModel { NoticeFixture(result: activity) }
        model.open(id)
        await model.refresh()
        #expect(model.reminder?.isActivity == true)
        model.beginAnswer()
        #expect(model.isAnswering)
        #expect(model.answerMeal == nil)
    }

    @MainActor
    @Test("Reminder choices remain separate and tappable with large text", arguments: [false, true])
    func reminderChoicesAreDistinct(activity: Bool) async throws {
        let id = UUID()
        let notice = FlowMealReminder(
            id: id, localDate: "2026-12-01", mealType: activity ? nil : .lunch,
            state: .pending, kind: activity ? .activity : nil
        )
        let model = FlowMealReminderModel { NoticeFixture(result: notice) }
        model.open(id)
        await model.refresh()

        let card = FlowMealReminderCard(
            model: model, english: false, canAnswer: true, reply: {}, dismiss: {}
        )
        let labels = [
            activity ? "Contar minha atividade" : "Contar o que comi",
            "Já registrei",
            activity ? "Hoje não" : "Pulei",
        ]
        for size in [DynamicTypeSize.large, .accessibility5] {
            let nodes = SignUpRenderingProbe.nodes(card, width: 320, size: size)
            let frames = try labels.map { label in
                let button = try #require(nodes.first { $0.isButton && $0.isEnabled && $0.label == label })
                #expect(button.frame.width >= 44 && button.frame.height >= 44)
                return button.frame
            }
            #expect(!frames[0].intersects(frames[1]))
            #expect(!frames[0].intersects(frames[2]))
            #expect(!frames[1].intersects(frames[2]))
        }
    }

    private struct NoticeFixture: FlowMealReminderProviding {
        let result: FlowMealReminder
        func reminder(id: UUID, skip: Bool) -> FlowMealReminder { result }
    }

    private actor Transport: MobileAPIEnvelopeExecuting {
        private(set) var method: HTTPMethod?
        private(set) var replay: MobileAPIUnauthorizedReplay?
        private(set) var path: String?
        private(set) var body: Data?
        let data: Data

        init(_ id: UUID) {
            data = Data("""
            {"data":{"id":"\(id.uuidString.lowercased())","local_date":"2026-11-26","meal_type":"jantar","state":"resolved"},
            "meta":{"api_version":"v1","request_id":"reminder-qa"}}
            """.utf8)
        }

        func executeEnvelope<Response: Codable & Sendable>(
            _ request: MobileAPIRequest<Response>
        ) throws -> MobileResponse<Response> {
            method = request.method
            replay = request.unauthorizedReplay
            path = request.path
            body = request.body
            return try JSONDecoder().decode(MobileResponse<Response>.self, from: data)
        }
    }

    @Test("Skipping uses the original notice and does not replay after a session failure")
    func skipTransport() async throws {
        let id = UUID()
        let transport = Transport(id)
        let reply = try await MobileFlowMealReminderRepository(transport: transport).reminder(id: id, skip: true)
        #expect(reply.id == id)
        #expect(reply.mealType == .dinner)
        #expect(await transport.method == .post)
        #expect(await transport.replay == .never)
        #expect(await transport.path == "/api/mobile/v1/conversation/meal-reminders/\(id.uuidString.lowercased())")
        #expect(await transport.body == Data(#"{"action":"skipped"}"#.utf8))
    }
}
