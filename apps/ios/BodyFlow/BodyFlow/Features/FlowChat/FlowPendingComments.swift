import Foundation
import Observation

/// The comment of a registration the server answered before writing it
/// (`education.facts.status == "pending"`). The card and the day are already
/// final in that answer; only the third bubble waits.
///
/// - It reads only the comment of each waiting registration, and never
///   replaces or clears a row on screen.
/// - A failed read changes nothing; the next one tries again.
/// - After `limit`, even with a read still open, the reviewed text that came
///   with the card is shown, and it stays while the person is looking.
/// - The texts belong to one identity: an account, session or epoch change
///   clears them, and a read that ends after the change is dropped.
@MainActor @Observable
final class FlowPendingComments {
  typealias Feedback = ConversationFeedbackPresentationSnapshot
  struct Registration: Equatable, Sendable {
    let id: String
    let kind: String
  }
  /// `fixed`: no other comment will come, the reviewed text is the final one.
  enum Answer: Equatable, Sendable { case pending, fixed, text(String) }
  /// The comment of one registration, under the current authority.
  typealias Read = @MainActor (_ registration: Registration) async throws -> Answer

  /// Waits between reads; the last one repeats until `limit`. The comment is
  /// usually stored 2 to 3 s after the card.
  nonisolated static let defaultWaits: [Duration] =
    [.milliseconds(1500)] + Array(repeating: .milliseconds(500), count: 6)
    + [.seconds(1), .seconds(1), .seconds(2), .seconds(3)]
  /// The server gives the comment at most about ten seconds.
  nonisolated static let defaultLimit: Duration = .seconds(18)

  private var texts: [String: String] = [:]
  private var expired: Set<String> = []
  /// Reviewed texts the person is already reading: a comment that comes even
  /// later does not replace them in front of the person.
  private var kept: [String: String] = [:]
  /// Changes when a visible bubble has to ask again.
  private(set) var generation: UInt64 = 0
  /// Counts the comments delivered, for the scroll position.
  private(set) var delivered = 0
  /// One per registration, so a read that hangs holds back only its own bubble.
  private struct Wait {
    let timer: Task<Void, Never>
    let reads: Task<Void, Never>
  }
  @ObservationIgnored private var waiting: [String: Wait] = [:]
  @ObservationIgnored private let read: Read
  @ObservationIgnored private let waits: [Duration]
  @ObservationIgnored private let limit: Duration

  init(
    read: @escaping Read, waits: [Duration] = defaultWaits, limit: Duration = defaultLimit
  ) {
    self.read = read
    self.waits = waits
    self.limit = limit
  }

  var isReading: Bool { !waiting.isEmpty }
  var waitingCount: Int { waiting.count }

  static func comment(_ feedback: Feedback) -> ConversationFeedbackPresentationV3Snapshot.Bubble? {
    guard case .bubbles(_, let bubbles) = feedback.content else { return nil }
    return bubbles.first { $0.key == .education }
  }

  /// What the third bubble shows now; nil while the comment is being written.
  func text(for feedback: Feedback) -> String? {
    guard let comment = Self.comment(feedback) else { return nil }
    let id = feedback.original.registrationID
    guard comment.isPending else {
      // A clinical restriction always shows the server's own text.
      return feedback.isRestricted ? comment.text : kept[id] ?? comment.text
    }
    if let text = texts[id] { return text }
    return expired.contains(id) ? comment.text : nil
  }

  /// Called by the bubble on screen. Asking twice keeps one set of reads.
  func follow(_ feedback: Feedback) {
    guard let comment = Self.comment(feedback) else { return }
    let id = feedback.original.registrationID
    guard comment.isPending else {
      // The history brought the final answer first.
      stopWaiting(id)
      return
    }
    guard text(for: feedback) == nil, waiting[id] == nil else { return }
    let fixed = comment.text
    let registration = Registration(id: id, kind: feedback.original.kind)
    waiting[id] = Wait(
      timer: Task { [weak self, limit] in
        guard (try? await Task.sleep(for: limit)) != nil, !Task.isCancelled else { return }
        self?.expire(id, fixed: fixed)
      },
      reads: Task { [weak self] in await self?.run(registration, fixed: fixed) })
  }

  /// The conversation left the screen: no reads until a bubble asks again.
  func pause() {
    for id in Array(waiting.keys) { stopWaiting(id) }
    kept.removeAll()
  }
  /// Back on screen with the bubbles still there.
  func resume() { generation &+= 1 }
  func clear() {
    pause()
    texts.removeAll()
    expired.removeAll()
    generation &+= 1
  }

  private func expire(_ id: String, fixed: String) {
    expired.insert(id)
    kept[id] = fixed
    stopWaiting(id)
  }
  private func stopWaiting(_ id: String) {
    guard let wait = waiting.removeValue(forKey: id) else { return }
    wait.timer.cancel()
    wait.reads.cancel()
  }

  /// Ends with the answer, or by cancellation in `stopWaiting`: an answer that
  /// comes after that is dropped.
  private func run(_ registration: Registration, fixed: String) async {
    var attempt = 0
    while !Task.isCancelled {
      do { try await Task.sleep(for: waits[min(attempt, waits.count - 1)]) } catch { return }
      attempt += 1
      let answer = try? await read(registration)
      guard !Task.isCancelled else { return }
      switch answer {
      case .text(let text): texts[registration.id] = text
      case .fixed: texts[registration.id] = fixed
      case .pending, nil: continue
      }
      delivered &+= 1
      stopWaiting(registration.id)
      return
    }
  }
}
