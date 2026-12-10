import Foundation

/// W10 (paridade com o WhatsApp), part 3: the public journal v3 says which
/// message each extra workout came from (`activity_group`). The app asks with
/// `X-Conversation-Workout-Activities: 1` on the journal GET and accepts the
/// key only when the response echoes `1`; without the echo the key is still
/// refused, exactly as before.
enum ConversationJournalActivityGroupSelection {
  static let header = ConversationWorkoutActivitiesSelection.header
  private static let key = CodingUserInfoKey(rawValue: "conversation.journal-activity-groups")!

  static func configure(_ decoder: JSONDecoder, requested: Bool, echo: String?) {
    if requested && echo == "1" { decoder.userInfo[key] = true }
  }

  static func selected(from decoder: any Decoder) -> Bool {
    decoder.userInfo[key] as? Bool == true
  }
}

/// One message that became several workouts: `index` 0 is the message (it
/// carries the person's words), 1…count−1 are the extra workouts.
struct ConversationJournalActivityGroup: Equatable, Hashable, Sendable {
  let intakeID: UUID
  let index: Int
  let count: Int
}

/// Joins the extra workouts of one message under that message, by
/// `activity_group.intake_id`. Pure: it only decides what is shown where.
///
/// The journal is newest first and an extra is sealed after its message, so
/// an extra can arrive one page before its message. While older pages exist
/// the extra waits (held) until the message arrives; at the end of the
/// history it is shown alone, as before. An extra whose message does not
/// match (another count, not a message, or a second extra in the same slot)
/// is shown alone, never dropped.
enum ConversationJournalActivityGrouping {
  struct Result: Sendable {
    /// Entries to show as their own rows, in the input order.
    let shown: [String]
    /// Message event ID → its extras, in `index` order.
    let extras: [String: [String]]
    /// Extras waiting for a message on an older page.
    let held: [String]
  }

  struct Entry: Equatable, Sendable {
    let eventID: String
    let isMessage: Bool
    let intakeID: UUID?
    let group: ConversationJournalActivityGroup?
  }

  static func group(_ entries: [Entry], hasMore: Bool) -> Result {
    var messages: [UUID: Entry] = [:]
    for entry in entries {
      guard entry.isMessage, let group = entry.group, group.index == 0,
        let intake = entry.intakeID, intake == group.intakeID
      else { continue }
      messages[intake] = entry
    }
    var extras: [String: [(Int, String)]] = [:]
    var taken: Set<String> = []
    var held: [String] = []
    for entry in entries {
      guard !entry.isMessage, let group = entry.group, group.index > 0 else { continue }
      if let message = messages[group.intakeID] {
        guard message.group?.count == group.count else { continue }
        let slot = "\(message.eventID)#\(group.index)"
        guard taken.insert(slot).inserted else { continue }
        extras[message.eventID, default: []].append((group.index, entry.eventID))
      } else if hasMore {
        held.append(entry.eventID)
      }
    }
    let attached = Set(extras.values.flatMap { $0.map(\.1) })
    let hidden = attached.union(held)
    return .init(
      shown: entries.map(\.eventID).filter { !hidden.contains($0) },
      extras: extras.mapValues { $0.sorted { $0.0 < $1.0 }.map(\.1) },
      held: held)
  }
}
