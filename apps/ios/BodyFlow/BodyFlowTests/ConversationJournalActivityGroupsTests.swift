import Foundation
import Testing

@testable import BodyFlow

/// W10 (paridade com o WhatsApp), part 3: one message that became two
/// workouts ("fiz 40 min de musculação e 18 min de bike") reads as one
/// message in the history. The fixture is the server output of
/// supabase/tests/conversation_journal_activity_origins.sql (synthetic ids).
@Suite("Journal: workouts of one message stay together (W10)")
struct ConversationJournalActivityGroupsTests {
  static let message = "intake/d1060000-0000-4000-8000-000000000010"
  static let bike = "workout/8d4b58d1-ea42-44d1-80a3-8f71743383bd"
  static let messageIntake = UUID(uuidString: "d1060000-0000-4000-8000-000000000010")!

  static func fixture() throws -> [String: Any] {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
      "Fixtures/ConversationJournalV3ActivityGroupsFixture.json")
    return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
  }

  static func decode(_ key: String, requested: Bool, echo: String?) throws
    -> ConversationJournalV3PageSnapshot
  {
    let page = try fixture()[key] as! [String: Any]
    let decoder = JSONDecoder()
    ConversationJournalActivityGroupSelection.configure(decoder, requested: requested, echo: echo)
    return try decoder.decode(
      ConversationJournalV3PageSnapshot.self, from: JSONSerialization.data(withJSONObject: page))
  }

  static func entries(_ page: ConversationJournalV3PageSnapshot) -> [FlowTranscriptReducer.HistoryEntry] {
    page.items.map {
      .init(
        eventID: $0.eventID, isMessage: $0.kind == .intake, intakeID: $0.intakeID,
        group: $0.activityGroup)
    }
  }

  @Test("the journal GET asks for the groups with the same header the server names")
  func requestHeader() throws {
    let header = try Self.fixture()["request_header"] as! [String: String]
    var request = URLRequest(url: URL(string: "https://example.invalid/journal")!)
    MobileConversationRequestHeaders.unifiedJournal(epoch: UUID(), ownerID: UUID()).apply(to: &request)
    #expect(request.value(forHTTPHeaderField: header["name"]!) == header["value"])
    // The other conversation reads do not ask for it.
    var other = URLRequest(url: URL(string: "https://example.invalid/journal")!)
    MobileConversationRequestHeaders.journal(epoch: UUID(), ownerID: UUID()).apply(to: &other)
    #expect(other.value(forHTTPHeaderField: header["name"]!) == nil)
  }

  @Test("without the echo the key is refused, as before; the old page still reads")
  func keyNeedsTheEcho() throws {
    #expect(throws: (any Error).self) {
      _ = try Self.decode("with_header", requested: true, echo: nil)
    }
    #expect(throws: (any Error).self) {
      _ = try Self.decode("with_header", requested: false, echo: "1")
    }
    let old = try Self.decode("without_header", requested: true, echo: "1")
    #expect(old.items.allSatisfy { $0.activityGroup == nil })
  }

  @Test("with the echo the message and its extra workout are read")
  func groupsDecode() throws {
    let page = try Self.decode("with_header", requested: true, echo: "1")
    let bike = try #require(page.items.first { $0.eventID == Self.bike })
    #expect(bike.activityGroup == .init(intakeID: Self.messageIntake, index: 1, count: 2))
    let message = try #require(page.items.first { $0.eventID == Self.message })
    #expect(message.activityGroup == .init(intakeID: Self.messageIntake, index: 0, count: 2))
    // A message that is not a group has no key at all.
    #expect(page.items.filter { $0.activityGroup != nil }.count == 2)
  }

  @Test("the pins do not change with the group, so a later page never diverges")
  func pinsIgnoreTheGroup() throws {
    let old = try Self.decode("without_header", requested: true, echo: "1")
    let new = try Self.decode("with_header", requested: true, echo: "1")
    for entry in new.items {
      let before = try #require(old.items.first { $0.eventID == entry.eventID })
      #expect(before.immutablePin == entry.immutablePin)
      #expect(before.outcomePin == entry.outcomePin)
    }
  }

  @Test("the bike goes under its message and is not a row of its own")
  func joinedUnderTheMessage() throws {
    let page = try Self.decode("with_header", requested: true, echo: "1")
    let rows = FlowTranscriptReducer.rows(.init(history: Self.entries(page)))
    let history = rows.compactMap { item -> (String, [String])? in
      if case .history(let id, let extras) = item.row { return (id, extras) }
      return nil
    }
    #expect(!history.contains { $0.0 == Self.bike })
    #expect(history.first { $0.0 == Self.message }?.1 == [Self.bike])
    // Oldest first: the report, the message with the bike, the newest message.
    #expect(history.map(\.0) == [
      "command/d1060000-0000-4000-8000-000000000003", Self.message,
      "intake/d1060000-0000-4000-8000-000000000011",
    ])
  }

  @Test("the extra alone on its page waits for the message while older pages exist")
  func extraAloneWaits() throws {
    let page = try Self.decode("with_header_extra_alone_limit_1", requested: true, echo: "1")
    #expect(page.hasMore)
    let waiting = ConversationJournalActivityGrouping.group(
      Self.entries(page).map {
        .init(eventID: $0.eventID, isMessage: $0.isMessage, intakeID: $0.intakeID, group: $0.group)
      }, hasMore: true)
    #expect(waiting.shown.isEmpty)
    #expect(waiting.held == [Self.bike])
    // At the end of the history the extra is shown alone, never dropped.
    let end = FlowTranscriptReducer.rows(.init(history: Self.entries(page)))
    #expect(end.contains { $0.row == .history(eventID: Self.bike, extras: []) })
  }

  @Test("when the next page brings the message, the extra joins it")
  func extraJoinsAfterTheNextPage() throws {
    let first = try Self.decode("with_header_extra_alone_limit_1", requested: true, echo: "1")
    let all = try Self.decode("with_header", requested: true, echo: "1")
    // The model merges pages newest first; the bike is not repeated.
    let merged = Self.entries(first)
      + Self.entries(all).filter { $0.eventID != Self.bike }
    let rows = FlowTranscriptReducer.rows(.init(history: merged))
    #expect(rows.contains { $0.row == .history(eventID: Self.message, extras: [Self.bike]) })
    #expect(!rows.contains { $0.row == .history(eventID: Self.bike, extras: []) })
  }

  @Test("an extra whose message does not match is shown alone")
  func mismatchShowsAlone() {
    let intake = UUID()
    let entries: [ConversationJournalActivityGrouping.Entry] = [
      .init(eventID: "w", isMessage: false, intakeID: nil, group: .init(intakeID: intake, index: 1, count: 3)),
      .init(eventID: "m", isMessage: true, intakeID: intake, group: .init(intakeID: intake, index: 0, count: 2)),
    ]
    let result = ConversationJournalActivityGrouping.group(entries, hasMore: false)
    #expect(result.shown == ["w", "m"])
    #expect(result.extras.isEmpty)
  }
}
