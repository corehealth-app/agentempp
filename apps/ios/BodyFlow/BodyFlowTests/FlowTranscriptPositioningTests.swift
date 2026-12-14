import Foundation
import Testing

@testable import BodyFlow

@Suite("Flow transcript position without stealing older reading")
struct FlowTranscriptPositioningTests {
  private final class Owner {}
  private let first = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
  private let second = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
  private func snapshot(
    _ owner: Owner, history: [String] = [], loading: Bool = false,
    local: [UUID] = []
  ) -> FlowTranscriptPositioning.Observation {
    .init(
      owner: ObjectIdentifier(owner), historyIDs: history, historyLoading: loading,
      localResultIDs: local.map(FlowTranscriptPositioning.ResultID.intake))
  }
  private func intake(_ id: UUID) -> String { "intake/" + id.uuidString.lowercased() }

  @Test func ownSendAndItsHistoryReplacementKeepTheBottomAnchor() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["old"]))
    var sending = snapshot(owner, history: ["old"])
    sending.activeSendID = first
    #expect(policy.observe(sending) == FlowTranscriptPositioning.latestAnchor)
    #expect(policy.followsSendingMessage)
    #expect(policy.shouldPinLayoutToLatest(positionedAtBottom: false))

    sending = snapshot(owner, history: ["old"], local: [first])
    sending.activeSendID = first
    #expect(policy.observe(sending) == nil)
    #expect(
      policy.observe(snapshot(owner, history: ["old"], local: [first]))
        == FlowTranscriptPositioning.latestAnchor)
    #expect(!policy.followsSendingMessage)
    #expect(policy.shouldPinLayoutToLatest(positionedAtBottom: true))
    #expect(
      policy.observe(snapshot(owner, history: [intake(first), "old"]))
        == FlowTranscriptPositioning.latestAnchor)
    #expect(policy.observe(snapshot(owner, history: [intake(first), "old", "older"])) == nil)
  }

  @Test func readingOlderMessagesDuringSendSuppressesItsReplyAndHistoryJumps() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["old"]))
    var sending = snapshot(owner, history: ["old"])
    sending.activeSendID = first
    _ = policy.observe(sending)
    policy.userScrolled()
    #expect(!policy.followsSendingMessage)
    #expect(!policy.shouldPinLayoutToLatest(positionedAtBottom: true))
    #expect(policy.observe(snapshot(owner, history: ["old"], local: [first])) == nil)
    #expect(policy.observe(snapshot(owner, history: [intake(first), "old"])) == nil)

    var next = snapshot(owner, history: [intake(first), "old"])
    next.activeSendID = second
    let keptEarlierPosition = policy.userScrollSettled(atLatest: false)
    #expect(!keptEarlierPosition)
    #expect(policy.observe(next) == nil)
    #expect(!policy.followsSendingMessage)
    policy.userScrolled()
    let returnedToLatest = policy.userScrollSettled(atLatest: true)
    #expect(returnedToLatest)
    #expect(policy.followsSendingMessage)
    #expect(policy.shouldPinLayoutToLatest(positionedAtBottom: false))
  }

  @Test func resizingTheComposerPreservesAnEarlierReadingOffset() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["latest", "old"]))
    policy.userScrolled()
    _ = policy.userScrollSettled(atLatest: false)

    let before = FlowTranscriptPositioning.Viewport(
      height: 450, contentHeight: 1_500, offset: 840, maximumOffset: 1_050)
    let expandedComposer = FlowTranscriptPositioning.Viewport(
      height: 360, contentHeight: 1_500, offset: 540, maximumOffset: 1_140)
    #expect(policy.positionAfterViewportChange(from: before, to: expandedComposer) == .offset(840))
    let settled = FlowTranscriptPositioning.Viewport(
      height: 360, contentHeight: 1_500, offset: 840, maximumOffset: 1_140)
    #expect(policy.positionAfterViewportChange(from: expandedComposer, to: settled) == nil)
  }

  @Test func composerUpdatesKeepAnEarlierOffsetWithoutDisablingHistoryAnchors() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["latest", "old"]))
    #expect(!policy.preservesReadingOffset(historyLoading: false))

    policy.userScrolled()
    _ = policy.userScrollSettled(atLatest: false)
    #expect(policy.preservesReadingOffset(historyLoading: false))
    #expect(!policy.preservesReadingOffset(historyLoading: true))

    policy.followLatest()
    #expect(!policy.preservesReadingOffset(historyLoading: false))
  }

  @Test func selectingDraftTextKeepsTheReadOffsetEvenWithoutAResize() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["latest", "old"]))
    policy.userScrolled()
    _ = policy.userScrollSettled(atLatest: false)
    let openDraft = FlowTranscriptPositioning.Viewport(
      height: 360, contentHeight: 1_500, offset: 840, maximumOffset: 1_140)
    let selectionJump = FlowTranscriptPositioning.Viewport(
      height: 360, contentHeight: 1_500, offset: 540, maximumOffset: 1_140)

    #expect(
      policy.positionAfterViewportChange(from: openDraft, to: selectionJump, composerFocused: true)
        == .offset(840))
    #expect(
      policy.positionAfterViewportChange(from: selectionJump, to: openDraft, composerFocused: true) == nil)

    policy.userScrolled()
    #expect(
      policy.positionAfterViewportChange(from: openDraft, to: selectionJump, composerFocused: true) == nil)
    _ = policy.userScrollSettled(atLatest: false)
    let secondJump = FlowTranscriptPositioning.Viewport(
      height: 360, contentHeight: 1_500, offset: 320, maximumOffset: 1_140)
    #expect(
      policy.positionAfterViewportChange(from: selectionJump, to: secondJump, composerFocused: true)
        == .offset(540))
    #expect(
      policy.positionAfterViewportChange(from: selectionJump, to: secondJump,
        composerFocused: true, historyLoading: true) == nil)
  }

  @Test func resizingAtTheLatestMessageKeepsTheEndInView() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["latest"]))
    let before = FlowTranscriptPositioning.Viewport(
      height: 450, contentHeight: 1_500, offset: 1_050, maximumOffset: 1_050)
    let expandedComposer = FlowTranscriptPositioning.Viewport(
      height: 360, contentHeight: 1_500, offset: 1_050, maximumOffset: 1_140)
    #expect(policy.positionAfterViewportChange(from: before, to: expandedComposer) == .latest)
    policy.userScrolled()
    #expect(policy.positionAfterViewportChange(from: before, to: expandedComposer) == nil)
  }

  @Test func theLateCommentKeepsTheEndInViewAndNeverMovesWhoReadsEarlier() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["latest", "old"]))
    let before = FlowTranscriptPositioning.Viewport(
      height: 450, contentHeight: 1_500, offset: 1_050, maximumOffset: 1_050)
    let grown = FlowTranscriptPositioning.Viewport(
      height: 450, contentHeight: 1_580, offset: 1_050, maximumOffset: 1_130)
    #expect(policy.positionAfterViewportChange(from: before, to: grown) == nil)
    policy.commentArrived()
    #expect(policy.positionAfterViewportChange(from: before, to: grown) == .latest)
    #expect(policy.positionAfterViewportChange(from: before, to: grown) == nil)

    policy.userScrolled()
    _ = policy.userScrollSettled(atLatest: false)
    policy.commentArrived()
    #expect(policy.positionAfterViewportChange(from: before, to: grown) == nil)
  }

  // Simulador 10/12/2026: tirar um alimento (e depois desfazer) encolheu a
  // conversa e deixou a tela em branco, com o conteúdo inteiro acima.
  @Test func shrinkingContentPastTheOffsetReturnsToTheRealEnd() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["latest"]))
    let before = FlowTranscriptPositioning.Viewport(
      height: 450, contentHeight: 2_400, offset: 1_950, maximumOffset: 1_950)
    let itemRemoved = FlowTranscriptPositioning.Viewport(
      height: 450, contentHeight: 1_600, offset: 1_950, maximumOffset: 1_150)
    #expect(policy.positionAfterViewportChange(from: before, to: itemRemoved) == .latest)

    policy.userScrolled()
    _ = policy.userScrollSettled(atLatest: false)
    #expect(policy.positionAfterViewportChange(from: before, to: itemRemoved) == .offset(1_150))

    // A drag past the end (rubber band) is the person's own move.
    policy.userScrolled()
    #expect(policy.positionAfterViewportChange(from: before, to: itemRemoved) == nil)
  }

  @Test func shrinkingContentAboveAnInRangeOffsetStaysWithTheAnchors() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["latest", "old"]))
    policy.userScrolled()
    _ = policy.userScrollSettled(atLatest: false)
    let before = FlowTranscriptPositioning.Viewport(
      height: 450, contentHeight: 2_400, offset: 600, maximumOffset: 1_950)
    let collapsed = FlowTranscriptPositioning.Viewport(
      height: 450, contentHeight: 1_600, offset: 600, maximumOffset: 1_150)
    #expect(policy.positionAfterViewportChange(from: before, to: collapsed) == nil)
  }

  @Test func viewportGrowthClampsTheOffsetWithoutOverridingAHistoryReplacement() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["latest", "old"]))
    policy.userScrolled()
    _ = policy.userScrollSettled(atLatest: false)
    let before = FlowTranscriptPositioning.Viewport(
      height: 360, contentHeight: 1_500, offset: 1_080, maximumOffset: 1_140)
    let larger = FlowTranscriptPositioning.Viewport(
      height: 450, contentHeight: 1_500, offset: 840, maximumOffset: 1_050)
    #expect(policy.positionAfterViewportChange(from: before, to: larger) == .offset(1_050))
    let longerHistory = FlowTranscriptPositioning.Viewport(
      height: 450, contentHeight: 2_100, offset: 840, maximumOffset: 1_650)
    #expect(policy.positionAfterViewportChange(from: before, to: longerHistory) == nil)
  }

  @Test func newReplyOffersReturnWithoutMovingAnEarlierReader() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["recent", "old"]))
    policy.userScrolled()
    _ = policy.userScrollSettled(atLatest: false)
    #expect(policy.observe(snapshot(owner, history: ["recent", "old", "older"])) == nil)
    #expect(!policy.hasNewMessage)
    #expect(policy.observe(snapshot(owner, history: ["recent", "old", "older"], local: [first])) == nil)
    #expect(policy.hasNewMessage)
    policy.followLatest()
    #expect(!policy.hasNewMessage)
    #expect(policy.shouldPinLayoutToLatest(positionedAtBottom: true))
  }

  @Test func historyArrivingWhileAnotherTabIsOpenPositionsOnlyOnReturn() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    #expect(policy.observe(snapshot(owner, loading: true)) == nil)
    policy.transcriptDidDisappear(visibleAnchor: nil)

    var loaded = snapshot(owner, history: ["latest", "old"])
    loaded.isVisible = false
    #expect(policy.observe(loaded) == nil)
    loaded.isVisible = true
    #expect(policy.observe(loaded) == FlowTranscriptPositioning.latestAnchor)
    #expect(policy.observe(loaded) == nil)
  }

  @Test(arguments: [false, true])
  func returningFromAnotherTabRestoresTheSameReadingContext(_ readingEarlier: Bool) {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    let loaded = snapshot(owner, history: ["latest", "old"])
    _ = policy.observe(loaded)
    if readingEarlier {
      policy.userScrolled()
      _ = policy.userScrollSettled(atLatest: false)
    }
    policy.transcriptDidDisappear(visibleAnchor: "old")

    let refreshing = snapshot(owner, history: loaded.historyIDs, loading: true)
    #expect(policy.observe(refreshing) == nil)
    let expected = readingEarlier ? "old" : FlowTranscriptPositioning.latestAnchor
    #expect(policy.observe(loaded) == expected)
    #expect(policy.observe(loaded) == nil)
  }

  @Test(arguments: [false, true])
  func tabReturnDoesNotMoveTheReaderWhosePositionIsAlreadyPreserved(_ movedDuringLoad: Bool) {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    let loaded = snapshot(owner, history: ["latest", "old"])
    _ = policy.observe(loaded)
    policy.userScrolled()
    _ = policy.userScrollSettled(atLatest: false)
    policy.transcriptDidDisappear(visibleAnchor: "old")
    if movedDuringLoad {
      policy.userScrolled()
      _ = policy.userScrollSettled(atLatest: false)
    }
    let currentAnchor = movedDuringLoad ? "latest" : "old"
    #expect(policy.observe(loaded, visibleAnchor: currentAnchor) == nil)
  }

  @Test func initialHistoryPositionsNewestOnlyAfterItsPageSettles() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    #expect(policy.observe(snapshot(owner)) == nil)
    #expect(policy.observe(snapshot(owner, history: ["new", "old"], loading: true)) == nil)
    #expect(policy.observe(snapshot(owner, history: ["new", "old"])) == FlowTranscriptPositioning.latestAnchor)
    #expect(policy.observe(snapshot(owner, history: ["new", "old"])) == nil)
  }
  @Test func reopeningDoesNotFocusAnOlderLocalResultWhileHistoryLoads() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    var opening = snapshot(owner, loading: true)
    opening.opening = true
    #expect(policy.observe(opening) == nil)
    opening = snapshot(owner, loading: true, local: [first])
    opening.opening = true
    #expect(policy.observe(opening) == nil)
    #expect(policy.observe(snapshot(owner, history: ["newest"], local: [first]))
      == FlowTranscriptPositioning.latestAnchor)
  }
  @Test func olderAdmittedTerminalBelongsToAnEarlierPage() {
    let since = "2026-11-25T23:10:00Z"
    #expect(!FlowTranscriptPositioning.canAppendTerminal(
      admittedAt: "2026-11-25T23:00:00Z", oldestVisibleAt: since))
    #expect(FlowTranscriptPositioning.canAppendTerminal(admittedAt: since, oldestVisibleAt: since))
    #expect(FlowTranscriptPositioning.canAppendTerminal(
      admittedAt: "2026-11-25T23:20:00Z", oldestVisibleAt: since))
    #expect(FlowTranscriptPositioning.canAppendTerminal(admittedAt: nil, oldestVisibleAt: since))
    #expect(FlowTranscriptPositioning.canAppendTerminal(
      admittedAt: "2026-11-25T23:00:00Z", oldestVisibleAt: nil))
  }
  @Test func olderPaginationAndNewRemoteHistoryDoNotMoveTheReader() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    #expect(policy.observe(snapshot(owner, history: ["new"])) == FlowTranscriptPositioning.latestAnchor)
    #expect(policy.observe(snapshot(owner, history: ["new", "older", "oldest"])) == nil)
    #expect(policy.observe(snapshot(owner, history: ["remote", "new", "older"])) == nil)
  }
  @Test func ownNewResultIsFocusedAndItsHistoryReplacementKeepsTheSameAnchor() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["old"]))
    #expect(policy.observe(snapshot(owner, history: ["old"], local: [first])) == intake(first))
    #expect(
      policy.observe(snapshot(owner, history: [intake(first), "old"], local: [first]))
        == intake(first))
    #expect(
      policy.observe(snapshot(owner, history: [intake(first), "old"], local: [first])) == nil)
  }
  @Test func visibilitySuspendAndRefreshDoNotRefocusAnAlreadySeenLocalResult() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["old"]))
    _ = policy.observe(snapshot(owner, history: [intake(first)], local: [first]))
    #expect(policy.observe(snapshot(owner, loading: true)) == nil)
    #expect(policy.observe(snapshot(owner, history: [intake(first)], local: [first])) == nil)
  }
  @Test func authorityRefreshReturnsTheLatestReaderToTheMostRecentMessage() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["new", "old"]))
    let position = policy.positionBeforeAuthorityRefresh(visibleAnchor: "old")
    _ = policy.observe(snapshot(owner, loading: true))
    let settled = snapshot(owner, history: ["new", "old"])
    _ = policy.observe(settled)
    #expect(policy.positionAfterAuthorityRefresh(position, historyIDs: settled.historyIDs)
      == FlowTranscriptPositioning.latestAnchor)
  }
  @Test func authorityRefreshPreservesTheEarlierMessageAndHonorsSubsequentManualMovement() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["new", "old"]))
    policy.userScrolled()
    _ = policy.userScrollSettled(atLatest: false)
    let position = policy.positionBeforeAuthorityRefresh(visibleAnchor: "old")
    _ = policy.observe(snapshot(owner, loading: true))
    let settled = snapshot(owner, history: ["newer", "new", "old"])
    _ = policy.observe(settled)
    #expect(policy.positionAfterAuthorityRefresh(position, historyIDs: settled.historyIDs) == "old")
    #expect(policy.positionAfterAuthorityRefresh(position, historyIDs: ["newer"]) == nil)
    policy.userScrolled()
    #expect(policy.positionAfterAuthorityRefresh(position, historyIDs: settled.historyIDs) == nil)
  }

  @Test(arguments: [false, true])
  func failedRefreshKeepsTheViewportUntilTheSameHistoryReturns(_ readingEarlier: Bool) {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    var before = snapshot(owner, history: ["new", "old"])
    before.acceptedIdentity = .init(
      authUserID: first, ownerID: first, sessionGeneration: 1, epoch: second)
    _ = policy.observe(before)
    if readingEarlier {
      policy.userScrolled()
      _ = policy.userScrollSettled(atLatest: false)
    }
    policy.prepareForAuthorityRefresh(before, visibleAnchor: "old")

    var offline = snapshot(owner)
    offline.authoritySuspensionRevision = 1
    #expect(policy.observe(offline) == nil)
    policy.prepareForAuthorityRefresh(offline, visibleAnchor: nil)

    var loading = snapshot(owner, loading: true)
    loading.acceptedIdentity = before.acceptedIdentity
    loading.authoritySuspensionRevision = 2
    #expect(policy.observe(loading) == nil)

    var settled = before
    settled.authoritySuspensionRevision = 2
    let expected = readingEarlier ? "old" : FlowTranscriptPositioning.latestAnchor
    #expect(policy.observe(settled) == expected)
    #expect(policy.observe(settled) == nil)
  }

  @Test func refreshDoesNotReturnToAnAnchorFromAnotherSession() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    var before = snapshot(owner, history: ["old"])
    before.acceptedIdentity = .init(
      authUserID: first, ownerID: first, sessionGeneration: 1, epoch: second)
    _ = policy.observe(before)
    policy.userScrolled()
    _ = policy.userScrollSettled(atLatest: false)
    policy.prepareForAuthorityRefresh(before, visibleAnchor: "old")

    var after = snapshot(owner, history: ["new", "old"])
    after.acceptedIdentity = .init(
      authUserID: first, ownerID: first, sessionGeneration: 2, epoch: second)
    after.authoritySuspensionRevision = 1
    #expect(policy.observe(after) != "old")
  }
  @Test func readerCanReturnToTheLatestBeforeFollowingANewOwnResponse() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["old"]))
    _ = policy.observe(snapshot(owner, history: ["old"], local: [first]))
    policy.userScrolled()
    #expect(policy.observe(snapshot(owner, history: [intake(first)], local: [first])) == nil)
    let returnedToLatest = policy.userScrollSettled(atLatest: true)
    #expect(returnedToLatest)
    #expect(
      policy.observe(snapshot(owner, history: [intake(first)], local: [first, second]))
        == intake(second))
  }
  @Test func readingBeforeInitialPageArrivesPreventsTheInitialJump() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, loading: true))
    policy.userScrolled()
    #expect(policy.observe(snapshot(owner, history: ["new", "old"])) == nil)
  }
  @Test func ownerReplacementResetsOnlyViewPositionAndIgnoresPreviousLocalIDs() {
    let a = Owner()
    let b = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(a, history: ["a"], local: [first]))
    #expect(policy.observe(snapshot(b, history: ["b"], local: [first])) == FlowTranscriptPositioning.latestAnchor)
    #expect(policy.observe(snapshot(b, history: ["b"], local: [first])) == nil)
  }
  @Test func existingLocalResultCanBeShownWhenHistoryIsUnavailable() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    #expect(policy.observe(snapshot(owner, local: [first])) == FlowTranscriptPositioning.latestAnchor)
    #expect(policy.observe(snapshot(owner, local: [first])) == nil)
  }
  @Test func alreadyMigratedNewResultDoesNotScheduleASecondJump() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["old"]))
    #expect(
      policy.observe(snapshot(owner, history: [intake(first)], local: [first])) == intake(first))
    #expect(
      policy.observe(snapshot(owner, history: [intake(first), "old"], local: [first])) == nil)
  }

  @Test func reloadingAnEditedMealDoesNotFocusItsOlderPhoto() {
    let owner = Owner()
    let history = ["edited-lunch", "training-answer", "voice-answer", intake(first)]
    var policy = FlowTranscriptPositioning()
    #expect(policy.observe(snapshot(owner, history: Array(history.dropFirst())))
      == FlowTranscriptPositioning.latestAnchor)
    #expect(policy.observe(snapshot(owner, history: history, loading: true, local: [first])) == nil)
    #expect(policy.observe(snapshot(owner, history: history, local: [first])) == nil)
  }

  @Test func commandAcknowledgementUsesItsOwnAnchorAndThenTheActualHistoricalEventID() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["old"]))
    let id = FlowTranscriptPositioning.ResultID.command(first)
    var observation = FlowTranscriptPositioning.Observation(
      owner: ObjectIdentifier(owner), historyIDs: ["old"], historyLoading: false,
      localResultIDs: [id])
    #expect(policy.observe(observation) == "local-command/" + first.uuidString.lowercased())
    observation = .init(
      owner: ObjectIdentifier(owner), historyIDs: ["actual-command-event", "old"],
      historyLoading: false, localResultIDs: [])
    observation.historicalAnchors[id] = "actual-command-event"
    #expect(policy.observe(observation) == "actual-command-event")
    #expect(policy.observe(observation) == nil)
  }

  @Test func replyUsesTheWholeParentReplyIdentityAndSurvivesLocalCardRemoval() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["old"]))
    let id = FlowTranscriptPositioning.ResultID.reply(parent: first, reply: second)
    var observation = FlowTranscriptPositioning.Observation(
      owner: ObjectIdentifier(owner), historyIDs: ["old"], historyLoading: false,
      localResultIDs: [id])
    #expect(
      policy.observe(observation) == "local-reply/" + first.uuidString.lowercased()
        + "/" + second.uuidString.lowercased())
    observation = .init(
      owner: ObjectIdentifier(owner), historyIDs: ["observed-fulfillment"],
      historyLoading: false, localResultIDs: [])
    observation.historicalAnchors[id] = "observed-fulfillment"
    #expect(policy.observe(observation) == "observed-fulfillment")
    #expect(policy.observe(observation) == nil)
  }

  @Test func equalUUIDsInDifferentLanesAreStillDifferentResultsAndManualReadingWins() {
    let owner = Owner()
    var policy = FlowTranscriptPositioning()
    _ = policy.observe(snapshot(owner, history: ["old"]))
    _ = policy.observe(snapshot(owner, history: ["old"], local: [first]))
    let command = FlowTranscriptPositioning.ResultID.command(first)
    var observation = FlowTranscriptPositioning.Observation(
      owner: ObjectIdentifier(owner), historyIDs: ["old"], historyLoading: false,
      localResultIDs: [.intake(first), command])
    #expect(policy.observe(observation) == "local-command/" + first.uuidString.lowercased())
    policy.userScrolled()
    observation = .init(
      owner: ObjectIdentifier(owner), historyIDs: ["command-history"],
      historyLoading: false, localResultIDs: [])
    observation.historicalAnchors[command] = "command-history"
    #expect(policy.observe(observation) == nil)
  }
  @Test func historicalProjectionUsesFactualResponseNotUserReplyOrLaterEdit() throws {
    let parent = UUID(uuidString: "10000000-0000-4000-8000-000000000002")!
    let reply = UUID(uuidString: "10000000-0000-4000-8000-000000000041")!
    let pages = try publicJournalV3Pages()
    let unified = try JSONDecoder().decode(
      ConversationJournalV3PageSnapshot.self,
      from: JSONSerialization.data(withJSONObject: pages[5]))
    let expected =
      "fulfillment/" + parent.uuidString.lowercased() + "/" + reply.uuidString.lowercased()
    let map = FlowTranscriptPositioning.historicalAnchors(unified: unified.items)
    #expect(map[.reply(parent: parent, reply: reply)] == expected)
    #expect(map[.command(parent)] == "command/" + parent.uuidString.lowercased())
    #expect(map.count == 2)
    let inputsOnly = unified.items.filter { $0.kind == .reply || $0.kind == .edit }
    #expect(FlowTranscriptPositioning.historicalAnchors(unified: inputsOnly).isEmpty)

    let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("Fixtures")
    let raw =
      try JSONSerialization.jsonObject(
        with: Data(
          contentsOf: fixtures.appendingPathComponent(
            "ConversationThreadPagePublicFixtures.json"))) as! [String: Any]
    let thread = try JSONDecoder().decode(
      ConversationThreadPageSnapshot.self,
      from: JSONSerialization.data(withJSONObject: raw["data"]!))
    let threadMap = FlowTranscriptPositioning.historicalAnchors(threads: thread.items)
    #expect(threadMap[.reply(parent: parent, reply: reply)] == expected)
    #expect(threadMap[.command(parent)] == "command/" + parent.uuidString.lowercased())
    #expect(threadMap.count == 2)

    let journalRaw =
      try JSONSerialization.jsonObject(
        with: Data(
          contentsOf: fixtures.appendingPathComponent(
            "ConversationJournalPublicFixtures.json"))) as! [String: Any]
    let journal = try JSONDecoder().decode(
      ConversationJournalPageSnapshot.self,
      from: JSONSerialization.data(withJSONObject: journalRaw["data"]!))
    let journalMap = FlowTranscriptPositioning.historicalAnchors(journal: journal.items)
    #expect(journalMap[.command(parent)] == "command/" + parent.uuidString.lowercased())
    #expect(journalMap.count == 3)
  }

}
