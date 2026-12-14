import Foundation

/// View-local positioning only; never changes conversation or dispatch state.
struct FlowTranscriptPositioning {
  struct Viewport: Equatable {
    let height: CGFloat
    let contentHeight: CGFloat
    let offset: CGFloat
    let maximumOffset: CGFloat
  }

  enum ViewportPosition: Equatable {
    case latest
    case offset(CGFloat)
  }

  struct AuthorityRefreshPosition {
    let owner: ObjectIdentifier
    let movement: UInt64
    let anchor: String
  }
  enum ResultID: Hashable {
    case intake(UUID)
    case command(UUID)
    case reply(parent: UUID, reply: UUID)
  }
  struct Observation: Equatable {
    let owner: ObjectIdentifier
    let historyIDs: [String]
    let historyLoading: Bool
    let localResultIDs: [ResultID]
    var historicalAnchors: [ResultID: String] = [:]
    var activeSendID: UUID? = nil
    var opening = false
    var isVisible = true
    var acceptedIdentity: ConversationCommandContext.Identity? = nil
    var authoritySuspensionRevision: UInt64 = 0
  }

  static let latestAnchor = "conversation.latest"
  private var owner: ObjectIdentifier?
  private var latestHistoryID: String?
  private(set) var hasNewMessage = false
  private var initiallyPositioned = false
  private var seenLocalResults: Set<ResultID> = []
  private var awaitingHistoryResult: ResultID?
  private var awaitingSendHistory: ResultID?
  private var activeSendID: UUID?
  private var followedSend = false
  private var readingEarlier = false
  private var commentIsArriving = false
  private var userIsMoving = false
  private var draftReadingOffset: CGFloat?
  private var userMovementRevision: UInt64 = 0
  private var positionOnReturn: AuthorityRefreshPosition?
  private var pendingRefreshPosition: (
    identity: ConversationCommandContext.Identity, suspension: UInt64, position: AuthorityRefreshPosition
  )?
  var followsSendingMessage: Bool { activeSendID != nil && followedSend }

  func preservesReadingOffset(historyLoading: Bool) -> Bool {
    readingEarlier && !historyLoading
  }

  func shouldPinLayoutToLatest(positionedAtBottom: Bool) -> Bool {
    !readingEarlier && (positionedAtBottom || followsSendingMessage
      || positionOnReturn?.anchor == Self.latestAnchor)
  }

  mutating func positionAfterViewportChange(
    from before: Viewport, to after: Viewport,
    composerFocused: Bool = false, historyLoading: Bool = false
  ) -> ViewportPosition? {
    // Content that shrinks under a settled offset (an item removed, a card
    // collapsed, rows measured again) leaves the offset past the new end.
    // The scroll view does not pull it back, so the transcript shows only empty
    // space until the person drags. Return to the real end.
    if !userIsMoving, after.height > 0, after.offset - after.maximumOffset > 1 {
      finishPreservingDraftPosition()
      return readingEarlier ? .offset(after.maximumOffset) : .latest
    }
    // The comment is longer than its waiting line: someone at the end stays
    // at the end. Who reads earlier messages is not moved.
    if commentIsArriving, after.contentHeight - before.contentHeight > 0.5 {
      commentIsArriving = false
      if !readingEarlier, !userIsMoving, !historyLoading,
        before.maximumOffset - before.offset <= 12
      {
        finishPreservingDraftPosition()
        return after.maximumOffset - after.offset > 0.5 ? .latest : nil
      }
    }
    // Leave history replacement and pagination to the message anchors.
    guard initiallyPositioned, !userIsMoving, before.height > 0, after.height > 0,
      abs(before.contentHeight - after.contentHeight) <= 0.5
    else {
      finishPreservingDraftPosition()
      return nil
    }

    // Text selection can move the transcript even if the composer stays the
    // same height. Hold the last reading offset across the entire adjustment.
    if readingEarlier && composerFocused && !historyLoading {
      let offset = min(max(draftReadingOffset ?? before.offset, 0), after.maximumOffset)
      draftReadingOffset = offset
      return abs(after.offset - offset) > 0.5 ? .offset(offset) : nil
    }
    finishPreservingDraftPosition()
    guard abs(before.height - after.height) > 0.5 else { return nil }
    if followsSendingMessage || (!readingEarlier && before.maximumOffset - before.offset <= 12) {
      return after.maximumOffset - after.offset > 0.5 ? .latest : nil
    }
    let previousOffset = min(max(before.offset, 0), after.maximumOffset)
    return abs(after.offset - previousOffset) > 0.5 ? .offset(previousOffset) : nil
  }

  mutating func commentArrived() { commentIsArriving = true }

  mutating func finishPreservingDraftPosition() {
    draftReadingOffset = nil
  }

  func positionBeforeAuthorityRefresh(visibleAnchor: String?) -> AuthorityRefreshPosition? {
    guard let owner, initiallyPositioned, !userIsMoving,
      let anchor = readingEarlier ? visibleAnchor : Self.latestAnchor
    else { return nil }
    return .init(owner: owner, movement: userMovementRevision, anchor: anchor)
  }

  func positionAfterAuthorityRefresh(
    _ position: AuthorityRefreshPosition?, historyIDs: [String]
  ) -> String? {
    guard let position, position.owner == owner, position.movement == userMovementRevision,
      !historyIDs.isEmpty,
      position.anchor == Self.latestAnchor || historyIDs.contains(position.anchor)
    else { return nil }
    return position.anchor
  }

  mutating func prepareForAuthorityRefresh(_ observation: Observation, visibleAnchor: String?) {
    guard pendingRefreshPosition == nil, let identity = observation.acceptedIdentity,
      let position = positionBeforeAuthorityRefresh(visibleAnchor: visibleAnchor)
    else { return }
    pendingRefreshPosition = (identity, observation.authoritySuspensionRevision, position)
  }

  private mutating func restoredPosition(_ observation: Observation) -> String? {
    guard let pending = pendingRefreshPosition, let identity = observation.acceptedIdentity
    else { return nil }
    guard pending.identity == identity else {
      pendingRefreshPosition = nil
      return nil
    }
    guard pending.suspension != observation.authoritySuspensionRevision,
      !observation.historyLoading, !observation.historyIDs.isEmpty
    else { return nil }
    pendingRefreshPosition = nil
    return positionAfterAuthorityRefresh(pending.position, historyIDs: observation.historyIDs)
  }

  static func intakeAnchor(_ id: UUID) -> String {
    "intake/" + id.uuidString.lowercased()
  }

  static func canAppendTerminal(admittedAt: String?, oldestVisibleAt: String?) -> Bool {
    guard let admittedAt, let oldestVisibleAt,
      let admission = ConversationProtocolInstant(admittedAt),
      let oldest = ConversationProtocolInstant(oldestVisibleAt)
    else { return true }
    return admission >= oldest
  }

  static func historicalAnchors(
    unified: [ConversationJournalV3PageSnapshot.Entry] = [],
    journal: [ConversationJournalPageSnapshot.Entry] = [],
    threads: [ConversationThreadPageSnapshot.Entry] = []
  ) -> [ResultID: String] {
    var anchors: [ResultID: String] = [:]
    func keep(_ id: ResultID, _ eventID: String) {
      if anchors[id] == nil { anchors[id] = eventID }
    }
    // Pages are newest first. A response may have both a result and a
    // fulfillment; prefer its newest factual response, never its input/edit.
    for entry in unified {
      switch entry.kind {
      case .intake:
        if let id = entry.intakeID { keep(.intake(id), entry.eventID) }
      case .report:
        if let id = entry.commandID { keep(.command(id), entry.eventID) }
      case .replyResult, .fulfillment:
        if let parent = entry.parentCommandID, let reply = entry.commandID {
          keep(.reply(parent: parent, reply: reply), entry.eventID)
        }
      case .workout, .reply, .edit: break
      }
    }
    for entry in journal {
      if case .command(let command) = entry {
        keep(.command(command.originalCommand.commandID), entry.eventID)
      }
    }
    for entry in threads {
      switch entry.detail {
      case .report: keep(.command(entry.threadID), entry.eventID)
      case .replyResult, .fulfillment:
        if let child = entry.childBinding {
          keep(.reply(parent: entry.threadID, reply: child.commandID), entry.eventID)
        }
      case .reply, .edit: break
      }
    }
    return anchors
  }

  static func localAnchor(_ id: ResultID) -> String {
    switch id {
    case .intake(let value): intakeAnchor(value)
    case .command(let value): "local-command/" + value.uuidString.lowercased()
    case .reply(let parent, let reply):
      "local-reply/" + parent.uuidString.lowercased() + "/" + reply.uuidString.lowercased()
    }
  }

  private func historicalAnchor(_ id: ResultID, in observation: Observation) -> String? {
    let anchor = observation.historicalAnchors[id] ?? Self.localAnchor(id)
    return observation.historyIDs.contains(anchor) ? anchor : nil
  }

  mutating func observe(_ observation: Observation, visibleAnchor: String? = nil) -> String? {
    guard observation.isVisible else { return nil }
    if owner != observation.owner {
      owner = observation.owner
      initiallyPositioned = false
      seenLocalResults = Set(observation.localResultIDs)
      awaitingHistoryResult = nil
      awaitingSendHistory = nil
      activeSendID = nil
      followedSend = false
      readingEarlier = false
      userIsMoving = false
      finishPreservingDraftPosition()
      pendingRefreshPosition = nil
      positionOnReturn = nil
      latestHistoryID = nil
      hasNewMessage = false
    }

    let newResults = observation.localResultIDs.filter { result in
      guard !seenLocalResults.contains(result) else { return false }
      // Restoring a local acknowledgement for an older visible message is a
      // refresh of that message, not a new response worth moving to.
      guard let anchor = historicalAnchor(result, in: observation) else { return true }
      return anchor == observation.historyIDs.first
    }
    seenLocalResults.formUnion(observation.localResultIDs)
    guard !observation.opening else { return nil }
    if readingEarlier && !newResults.isEmpty { hasNewMessage = true }
    if let latest = observation.historyIDs.first {
      if readingEarlier, let previous = latestHistoryID, latest != previous,
        observation.historyIDs.contains(previous)
      {
        hasNewMessage = true
      }
      latestHistoryID = latest
    }
    if let sending = observation.activeSendID {
      guard activeSendID != sending else { return nil }
      activeSendID = sending
      followedSend = !readingEarlier
      initiallyPositioned = true
      awaitingHistoryResult = nil
      awaitingSendHistory = nil
      return followedSend ? Self.latestAnchor : nil
    }
    if let restored = restoredPosition(observation) { return restored }
    if let sent = activeSendID {
      activeSendID = nil
      guard followedSend else { return nil }
      let result = ResultID.intake(sent)
      awaitingSendHistory = historicalAnchor(result, in: observation) == nil ? result : nil
      return Self.latestAnchor
    }
    if let result = awaitingSendHistory,
      historicalAnchor(result, in: observation) != nil
    {
      awaitingSendHistory = nil
      return Self.latestAnchor
    }
    // A retained tab may lay out its transcript again while the history
    // refreshes. Wait for the attached transcript and use its last read anchor.
    if let position = positionOnReturn, !observation.historyLoading, !observation.historyIDs.isEmpty {
      positionOnReturn = nil
      if let anchor = positionAfterAuthorityRefresh(position, historyIDs: observation.historyIDs),
        anchor == Self.latestAnchor || anchor != visibleAnchor
      {
        return anchor
      }
    }
    if !readingEarlier, let latest = newResults.last {
      initiallyPositioned = true
      let historical = historicalAnchor(latest, in: observation)
      awaitingHistoryResult = historical == nil ? latest : nil
      return historical ?? Self.localAnchor(latest)
    }

    // A RAM acknowledgement can be replaced by a differently named historical
    // card. Follow its observed event once, unless the person moved.
    if let result = awaitingHistoryResult,
      let anchor = historicalAnchor(result, in: observation)
    {
      awaitingHistoryResult = nil
      return anchor == observation.historyIDs.first ? anchor : nil
    }

    guard !initiallyPositioned, !observation.historyLoading else { return nil }
    guard !observation.historyIDs.isEmpty || !observation.localResultIDs.isEmpty else { return nil }
    initiallyPositioned = true
    return Self.latestAnchor
  }

  mutating func transcriptDidDisappear(visibleAnchor: String?) {
    userIsMoving = false
    finishPreservingDraftPosition()
    if positionOnReturn == nil {
      positionOnReturn = positionBeforeAuthorityRefresh(visibleAnchor: visibleAnchor)
    }
  }

  mutating func userScrolled() {
    commentIsArriving = false
    initiallyPositioned = true
    userIsMoving = true
    userMovementRevision &+= 1
    readingEarlier = true
    finishPreservingDraftPosition()
    pendingRefreshPosition = nil
    positionOnReturn = nil
    awaitingHistoryResult = nil
    awaitingSendHistory = nil
    followedSend = false
  }

  /// Only a completed manual move can opt back into following the newest turn.
  mutating func userScrollSettled(atLatest: Bool) -> Bool {
    guard userIsMoving else { return false }
    userIsMoving = false
    if atLatest { followLatest() }
    return atLatest
  }

  mutating func followLatest() {
    readingEarlier = false
    finishPreservingDraftPosition()
    userMovementRevision &+= 1
    pendingRefreshPosition = nil
    positionOnReturn = nil
    hasNewMessage = false
    if activeSendID != nil { followedSend = true }
  }
}
