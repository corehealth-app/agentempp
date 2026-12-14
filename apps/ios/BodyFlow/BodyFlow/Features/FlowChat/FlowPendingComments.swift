import Foundation
import Observation

/// The comment of a registration the server answered before writing it
/// (`education.facts.status == "pending"`). The card and the day are already
/// final in that answer; only the third bubble waits.
///
/// - It reads the same history page the conversation already reads, a few
///   entries only, and never replaces or clears a row on screen.
/// - A failed read changes nothing; the next one tries again.
/// - After `limit`, even with a read still open, the reviewed text that came
///   with the card is shown, and it stays while the person is looking.
/// - The texts belong to one identity: an account, session or epoch change
///   clears them, and a read that ends after the change is dropped.
@MainActor @Observable
final class FlowPendingComments {
  typealias Feedback = ConversationFeedbackPresentationSnapshot
  /// The newest entries of the conversation, under the current authority.
  typealias Read = @MainActor (_ limit: Int) async throws -> [Feedback]

  /// Waits between reads; the last one repeats until `limit`.
  nonisolated static let defaultWaits: [Duration] = [
    .milliseconds(1500), .seconds(1), .seconds(1), .milliseconds(1500), .seconds(2), .seconds(3),
  ]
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
  @ObservationIgnored private var waiting: [String: Task<Void, Never>] = [:]
  @ObservationIgnored private var loop: Task<Void, Never>?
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

  var isReading: Bool { loop != nil }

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
    waiting[id] = Task { [weak self, limit] in
      guard (try? await Task.sleep(for: limit)) != nil, !Task.isCancelled else { return }
      self?.expire(id, fixed: fixed)
    }
    guard loop == nil else { return }
    loop = Task { [weak self] in await self?.run() }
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
    waiting.removeValue(forKey: id)?.cancel()
    guard waiting.isEmpty else { return }
    loop?.cancel()
    loop = nil
  }

  /// Ends only by cancellation: `stopWaiting` cancels it with the last bubble.
  private func run() async {
    var attempt = 0
    while !Task.isCancelled {
      do { try await Task.sleep(for: waits[min(attempt, waits.count - 1)]) } catch { return }
      guard !Task.isCancelled else { return }
      attempt += 1
      let page = try? await read(min(10, 4 + waiting.count))
      guard !Task.isCancelled else { return }
      for feedback in page ?? [] {
        let id = feedback.original.registrationID
        guard waiting[id] != nil, let comment = Self.comment(feedback), !comment.isPending
        else { continue }
        texts[id] = comment.text
        delivered &+= 1
        stopWaiting(id)
      }
    }
  }
}
