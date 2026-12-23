import Foundation
import Observation

struct FlowNeutralIntakeSavedRow: Identifiable, Sendable {
  let input: FlowNeutralIntakeInput
  let acknowledgement: FlowNeutralIntakeFactualAcknowledgement
  let identity: ConversationCommandContext.Identity
  var feedback: ConversationFeedbackPresentationSnapshot.Bound?
  /// W10: each other workout of the same message, with its own bubbles.
  var extraWorkouts: [FlowNeutralIntakeExtraWorkout] = []
  var id: UUID { input.intakeID }
  var childID: UUID {
    switch acknowledgement {
    case .meal(let value): UUID(uuidString: value.commandID)!
    case .workout(let value): value.commandID
    }
  }
}

struct FlowNeutralIntakeExtraWorkout: Identifiable, Sendable {
  let saved: SavedConversationWorkoutCommandResultSnapshot
  var feedback: ConversationFeedbackPresentationSnapshot.Bound?
  var id: UUID { saved.commandID }
}

/// The outgoing bubble of a message being sent, shown from the tap until the
/// same intake appears in the queue, the saved rows or the history. Only the
/// person's own words (or the kind of attachment) of the current account;
/// never a grant to send, retry or record anything.
struct FlowSendingLine: Equatable, Sendable {
  let intakeID: UUID
  let text: String?
  let attachmentKind: MediaUploadKind?
  let attachmentDuration: TimeInterval?
}

/// Recent readonly decision, not queued work or a replacement for remote history.
struct FlowNeutralIntakeTerminalRow: Identifiable, Sendable {
  let input: FlowNeutralIntakeInput
  let response: FlowNeutralIntakeResponseSnapshot
  let identity: ConversationCommandContext.Identity
  var id: UUID { input.intakeID }
}

/// Where a Flow measurement proposal stands. Only `saved` follows a 2xx from
/// the native route; a proposal is never shown as saved before that.
enum FlowMeasurementSaveState: Equatable, Sendable {
  case ready
  case saving(FlowMeasurementProposal.Value)
  case saved(FlowMeasurementProposal.Value)
  case failed(FlowMeasurementProposal.Value)
}

/// The visible neutral composer owns its literal prepared intent. Existing
/// meal reports remain in FlowConversationModel and its original controller.
@MainActor @Observable
final class FlowNeutralIntakeModel {
  private struct Prepared: Sendable {
    let input: FlowNeutralIntakeInput
    let identity: ConversationCommandContext.Identity
    let revision: UInt64
  }
  private struct PreparedCapture: Sendable {
    let attachment: FlowConversationAttachment
    let caption: String?
    let hint: ConversationMealCommand.MealType?
    let revision: UInt64
  }
  private let controller: any ConversationNeutralIntakeControlling
  private let parentIsCurrent: @MainActor (ConversationCommandContext.Identity) -> Bool
  private let onFactualEffect: @MainActor () -> Void
  private let onWorkSettled: @MainActor () async -> Void
  private var parentIdentity: ConversationCommandContext.Identity
  private var context: ConversationCommandContext?
  private var lastIdentity: ConversationCommandContext.Identity?
  private var prepared: Prepared?
  private var preparedCapture: PreparedCapture?
  private var selectedAttachment: FlowConversationAttachment?
  private var recentMedia: (
    intakeID: UUID, identity: ConversationCommandContext.Identity, preview: FlowChatMediaPreview
  )?
  @ObservationIgnored private var mediaPreviewGeneration: UInt64 = 0
  private let mediaService: ConversationMealMediaService?
  private let mediaStaging: MediaStagingStore?
  private let originalFileWorker: any ConversationOriginalFileWorking
  private let originalSession: ConversationNeutralIntakeOutboxSession?
  private var heldOriginal: ConversationMediaOriginal?
  private var durableOriginal: ConversationMediaOriginal?
  private var draft = ""
  private var revision: UInt64 = 0
  private var interruptedWork = false
  private var hint: ConversationMealCommand.MealType?
  private var entries: [ConversationNeutralIntakeOutboxEntry] = []
  private var records: [FlowNeutralIntakeSavedRow] = []
  private var terminalRecords: [FlowNeutralIntakeTerminalRow] = []
  private var visibleTurnReplies: Set<UUID> = []
  private let measurementRecorder: FlowMeasurementRecorder?
  private var measurementStates: [UUID: FlowMeasurementSaveState] = [:]
  /// Attempts by idempotency key, so a retry replays the identical request.
  private var measurementAttempts: [String: FlowMeasurementAttempt] = [:]
  @ObservationIgnored private var measurementGeneration: UInt64 = 0
  private var states: [UUID: FlowNeutralIntakeResponseSnapshot] = [:]
  private var continuationIDs: Set<UUID> = []
  private var delivered: Set<UUID> = []
  private var pendingNotifications: Set<UUID> = []
  private var queuedIDs: Set<UUID> = []
  private var failedMediaAnalysisIDs: Set<UUID> = []
  private var task: Task<Void, Never>?
  /// The rows that were on screen when a session check began. Shown frozen
  /// and without actions only while that check runs for the same account;
  /// dropped on account change, logout, close, or when the check ends.
  private struct FrozenFrame {
    let identity: ConversationCommandContext.Identity
    let entries: [ConversationNeutralIntakeOutboxEntry]
    let records: [FlowNeutralIntakeSavedRow]
    let terminal: [FlowNeutralIntakeTerminalRow]
    let turnReplies: Set<UUID>
  }
  private var frozen: FrozenFrame?
  /// False as soon as the conversation's lifetime closes (revoked session,
  /// logout), before the asynchronous close reaches this model.
  var parentIsAlive: @MainActor () -> Bool = { true }
  private var presentationIsAlive: Bool { !closed && parentIsAlive() }
  /// Automatic check of a message whose outcome is unknown: only the
  /// read-only reconciliation (session GET + intake GET). It never sends,
  /// resends or continues anything; "Tentar de novo" stays the person's tap.
  static let automaticCheckSchedule: [Duration] = [2, 4, 8, 15, 30, 60].map { .seconds($0) }
  var automaticCheckDelays = FlowNeutralIntakeModel.automaticCheckSchedule
  private var automaticCheck: (token: UUID, task: Task<Void, Never>)?
  private var automaticCheckAttempts: [UUID: Int] = [:]
  private var inFlight: (line: FlowSendingLine, identity: ConversationCommandContext.Identity)?
  private var sendPhase: FlowSendStage?
  /// When the current send began; the view counts the patience lines from it.
  private(set) var sendStartedAt: ContinuousClock.Instant?
  private var operationID = UUID()
  private var closed = false
  private(set) var isWorking = false
  private(set) var respondingIntakeID: UUID?
  private(set) var latestSubmittedIntakeID: UUID?
  // Session restoration is read-only; only completed user work requests another journal read.
  private(set) var historyRefreshID: UUID?
  private var heldIntakeCount = 0
  var heldCount: Int { heldIntakeCount + (heldOriginal == nil ? 0 : 1) }
  var hasHeldOriginal: Bool { !closed && heldOriginal != nil }
  private(set) var failure: ConversationNeutralIntakeFailure?
  private(set) var mediaPhase: FlowConversationMediaPhase?
  private init(
    controller: any ConversationNeutralIntakeControlling,
    parentIdentity: ConversationCommandContext.Identity,
    parentIsCurrent: @escaping @MainActor (ConversationCommandContext.Identity) -> Bool,
    mediaService: ConversationMealMediaService?, mediaStaging: MediaStagingStore?,
    originalSession: ConversationNeutralIntakeOutboxSession?,
    originalFileWorker: any ConversationOriginalFileWorking,
    onWorkSettled: @escaping @MainActor () async -> Void,
    measurementRecorder: FlowMeasurementRecorder?,
    onFactualEffect: @escaping @MainActor () -> Void
  ) {
    self.controller = controller
    self.measurementRecorder = measurementRecorder
    self.parentIdentity = parentIdentity
    self.parentIsCurrent = parentIsCurrent
    self.mediaService = mediaService
    self.mediaStaging = mediaStaging
    self.originalSession = originalSession
    self.originalFileWorker = originalFileWorker
    self.onFactualEffect = onFactualEffect
    self.onWorkSettled = onWorkSettled
  }
  static func open(
    transport: MobileAPITransport, lifecycle: any SessionLifecycleProviding,
    store: EncryptedConversationOutboxStore, keyVault: ConversationOutboxKeyVault,
    expectedLease: SessionLease, opened: ConversationNeutralIntakeController? = nil,
    parentIdentity: ConversationCommandContext.Identity,
    parentIsCurrent: @escaping @MainActor (ConversationCommandContext.Identity) -> Bool,
    mediaService: ConversationMealMediaService? = nil, mediaStaging: MediaStagingStore? = nil,
    originalFileWorker: any ConversationOriginalFileWorking = ConversationOriginalFileWorker(),
    onWorkSettled: @escaping @MainActor () async -> Void = {},
    measurementRecorder: FlowMeasurementRecorder? = nil,
    onFactualEffect: @escaping @MainActor () -> Void
  ) async throws -> FlowNeutralIntakeModel {
    guard (mediaService == nil) == (mediaStaging == nil) else {
      await opened?.close()
      throw ConversationOutboxError.invalidServerObservation
    }
    // A controller opened in parallel by the conversation is used as is; it
    // was opened for this same lease and is closed below on any failure.
    let controller: ConversationNeutralIntakeController
    if let opened {
      controller = opened
    } else {
      controller = try await ConversationNeutralIntakeController.open(
        transport: transport, lifecycle: lifecycle, store: store, keyVault: keyVault,
        expectedLease: expectedLease)
    }
    let originals: ConversationNeutralIntakeOutboxSession?
    do {
      let needsOriginals: Bool
      if mediaService != nil {
        needsOriginals = true
      } else {
        let owner = try ConversationOutboxOwner(lease: expectedLease)
        needsOriginals = try await lifecycle.performPatientStateOperation(lease: expectedLease) {
          try store.containsOriginalCiphertext(owner: owner)
        }
      }
      originals =
        needsOriginals
        ? try await ConversationNeutralIntakeOutboxSession.open(
          lifecycle: lifecycle, store: store, keyVault: keyVault, expectedLease: expectedLease)
        : nil
    } catch {
      await controller.close()
      throw error
    }
    let model = Self(
      controller: controller, parentIdentity: parentIdentity, parentIsCurrent: parentIsCurrent,
      mediaService: mediaService, mediaStaging: mediaStaging, originalSession: originals,
      originalFileWorker: originalFileWorker,
      onWorkSettled: onWorkSettled,
      measurementRecorder: measurementRecorder,
      onFactualEffect: onFactualEffect)
    do {
      try await controller.publishSnapshot(model.publisher(model.operationID))
      guard model.isVisible else { throw ConversationOutboxError.invalidServerObservation }
      try await model.restoreOriginal()
      return model
    } catch {
      await model.close()
      throw error
    }
  }
  var isVisible: Bool {
    guard !closed, let context, context.identity == parentIdentity,
      parentIsCurrent(context.identity)
    else { return false }
    return (try? context.withCurrentAuthority { true }) == true
  }
  var isComposerLocked: Bool { prepared != nil || preparedCapture != nil }
  var preparedInput: FlowNeutralIntakeInput? { closed ? nil : prepared?.input }
  var activePreparedIntakeID: UUID? {
    closed ? nil : (prepared?.input.intakeID ?? preparedCapture?.attachment.commandID)
  }
  var heldOriginalIntakeID: UUID? { closed ? nil : heldOriginal?.intakeID }
  var preparedIntakeID: UUID? {
    closed
      ? nil
      : (prepared?.input.intakeID ?? preparedCapture?.attachment.commandID ?? heldOriginal?.intakeID)
  }
  var captureContext: ConversationCommandContext.Identity? {
    isVisible && heldOriginal == nil && mediaService != nil && mediaStaging != nil
      ? context?.identity : nil
  }
  var inlineVoiceContext: ConversationCommandContext.Identity? {
    guard !isWorking, !isComposerLocked, selectedAttachment == nil,
      draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    return captureContext
  }
  /// Local presentation ownership only; never a grant to attach, upload or send.
  var captureSelectionIdentity: ConversationCommandContext.Identity? {
    closed ? nil : parentIdentity
  }
  var attachment: FlowConversationAttachment? { isVisible ? selectedAttachment : nil }
  func mediaPreview(for intakeID: UUID?) -> FlowChatMediaPreview? {
    guard let intakeID, let recentMedia, intakeID == recentMedia.intakeID else { return nil }
    if isVisible, recentMedia.identity == context?.identity { return recentMedia.preview }
    // The same account's photo stays in its bubble during a session check.
    guard presentationIsAlive, recentMedia.identity == parentIdentity,
      isFrozen || sendingLine?.intakeID == intakeID
    else { return nil }
    return recentMedia.preview
  }
  func clearMediaPreview() {
    mediaPreviewGeneration &+= 1
    recentMedia = nil
    FlowChatThumbnailCache.shared.removeAll()
  }
  func attach(_ staged: StagedMedia, expectedContext: ConversationCommandContext.Identity) throws {
    guard !isWorking, !isComposerLocked, captureContext == expectedContext,
      [.conversationPhoto, .audioNote].contains(staged.kind)
    else {
      mediaStaging?.remove(staged.fileURL)
      throw ConversationOutboxError.invalidServerObservation
    }
    try context?.withCurrentAuthority {}
    if let old = selectedAttachment { mediaStaging?.remove(old.staged.fileURL) }
    selectedAttachment = .init(
      id: UUID(), commandID: UUID(), staged: staged, identity: expectedContext)
    revision &+= 1
  }
  func removeAttachment() async {
    guard !isWorking, !isComposerLocked, let selected = selectedAttachment else { return }
    selectedAttachment = nil
    revision &+= 1
    mediaStaging?.remove(selected.staged.fileURL)
    if let context, context.identity == selected.identity {
      try? await mediaService?.discard(captureID: selected.id, context: context)
    }
  }
  var composer: String {
    get { closed ? "" : draft }
    set {
      guard !closed, !isComposerLocked else { return }
      draft = newValue
      revision &+= 1
    }
  }
  var mealTypeHint: ConversationMealCommand.MealType? {
    get { closed ? nil : hint }
    set {
      guard !closed, !isComposerLocked else { return }
      hint = newValue
      revision &+= 1
    }
  }
  var canSubmit: Bool {
    guard !closed, !isWorking, lastIdentity == parentIdentity else {
      return false
    }
    if let prepared {
      return prepared.identity == parentIdentity
        && !entries.contains {
          $0.input.intakeID == prepared.input.intakeID && ($0.state != .queued || $0.hold != nil)
        }
    }
    if let capture = preparedCapture {
      return isVisible && capture.attachment.identity == parentIdentity
    }
    if selectedAttachment != nil {
      return heldOriginal == nil && isVisible
        && (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          || neutralText(draft, limit: 1000))
    }
    return neutralText(draft, limit: 2000)
  }
  /// True while a session check runs: the last rows stay on screen, frozen
  /// and not interactive, instead of disappearing and coming back.
  var isFrozen: Bool {
    guard presentationIsAlive, !isVisible, let frozen else { return false }
    return frozen.identity == parentIdentity
  }
  private var frozenFrame: FrozenFrame? { isFrozen ? frozen : nil }
  func dropFrozenFrame() { frozen = nil }
  /// The bubble of the message being sent, from the tap on (see FlowSendingLine).
  var sendingLine: FlowSendingLine? {
    guard presentationIsAlive, let inFlight, inFlight.identity == parentIdentity,
      respondingIntakeID == inFlight.line.intakeID
    else { return nil }
    return inFlight.line
  }
  /// The step the current send is in. Presentation only.
  var sendStage: FlowSendStage? {
    guard !closed, respondingIntakeID != nil else { return nil }
    let stage: FlowSendStage
    switch mediaPhase {
    case .uploading: stage = .sendingPhoto
    case .processing: stage = .readingPhoto
    case nil: stage = sendPhase ?? .analyzing
    }
    return stage.naming(audio: inFlight?.line.attachmentKind == .audioNote)
  }
  var pendingRows: [ConversationNeutralIntakeOutboxEntry] {
    isVisible ? entries : (frozenFrame?.entries ?? [])
  }
  func mediaAnalysisFailed(intakeID: UUID) -> Bool {
    isVisible && failedMediaAnalysisIDs.contains(intakeID)
  }
  var savedRows: [FlowNeutralIntakeSavedRow] { isVisible ? records : (frozenFrame?.records ?? []) }
  var terminalRows: [FlowNeutralIntakeTerminalRow] {
    isVisible ? terminalRecords : (frozenFrame?.terminal ?? [])
  }
  func turnReply(intakeID: UUID) -> String? {
    if let frozen = frozenFrame {
      guard frozen.turnReplies.contains(intakeID) else { return nil }
      return frozen.terminal.first { $0.id == intakeID }?.response.turnReply
    }
    guard isVisible, let context, parentIsCurrent(context.identity),
      visibleTurnReplies.contains(intakeID)
    else { return nil }
    return terminalRecords.first { $0.id == intakeID }?.response.turnReply
  }
  /// C4: the plan suggestion and the food swap of a visible Flow reply.
  func turnDraft(intakeID: UUID) -> FlowTurnDraft? {
    guard turnReply(intakeID: intakeID) != nil else { return nil }
    return terminalRecords.first { $0.id == intakeID }?.response.turnDraft
  }
  func turnCorrection(intakeID: UUID) -> ConversationCorrectionProposal? {
    guard turnReply(intakeID: intakeID) != nil else { return nil }
    return terminalRecords.first { $0.id == intakeID }?.response.turnCorrection
  }
  /// The server's water/weight proposal under a visible fixed turn reply of
  /// this scope. Absent without a native recorder (no card can save).
  func measurementProposal(intakeID: UUID) -> FlowMeasurementProposal? {
    guard measurementRecorder != nil, turnReply(intakeID: intakeID) != nil,
      let row = terminalRecords.first(where: { $0.id == intakeID }),
      row.identity == context?.identity, row.response.status == .notRecorded
    else { return nil }
    return row.response.measurement
  }
  func measurementState(intakeID: UUID) -> FlowMeasurementSaveState {
    measurementStates[intakeID] ?? .ready
  }
  /// Whether the native route accepts this value (its own limits).
  func canSaveMeasurement(_ value: FlowMeasurementProposal.Value) -> Bool {
    FlowMeasurementAttempt.isSavable(value)
  }
  /// Saves the proposal (or the person's adjusted value) through the native
  /// route. The proposal's key is used for its own value and
  /// `<key>:<value>` for an adjusted one; a retry replays the same attempt.
  func saveMeasurement(intakeID: UUID, value: FlowMeasurementProposal.Value) async {
    guard let recorder = measurementRecorder, let proposal = measurementProposal(intakeID: intakeID),
      value.sameKind(as: proposal.value),
      let row = terminalRecords.first(where: { $0.id == intakeID }),
      let admittedAt = row.response.intake?.admittedAt,
      let instant = ConversationProtocolInstant(admittedAt)
    else { return }
    switch measurementState(intakeID: intakeID) {
    case .saving, .saved: return
    case .ready: break
    // The failed request may have been saved by the server anyway: only that
    // same value is retried, never a new value under another key.
    case .failed(let failed): guard failed == value else { return }
    }
    let key = proposal.attemptKey(for: value)
    let attempt: FlowMeasurementAttempt
    if let kept = measurementAttempts[key] {
      attempt = kept
    } else {
      // When the person said it, so a replay carries the very same body.
      let occurredAt = Date(
        timeIntervalSince1970: TimeInterval(instant.seconds) + TimeInterval(instant.nanos) / 1e9)
      guard let made = try? FlowMeasurementAttempt.make(
        value, key: key, occurredAt: occurredAt, createdAt: .now)
      else { return }
      measurementAttempts[key] = made
      attempt = made
    }
    let generation = measurementGeneration
    measurementStates[intakeID] = .saving(value)
    let outcome: Bool
    do {
      try await attempt.record(with: recorder)
      outcome = true
    } catch {
      outcome = false
    }
    guard generation == measurementGeneration, !closed,
      measurementStates[intakeID] == .saving(value)
    else { return }
    if outcome {
      measurementStates[intakeID] = .saved(value)
      // The same refresh a verified conversation ACK triggers (Today, History).
      if isVisible { onFactualEffect() }
    } else {
      measurementStates[intakeID] = .failed(value)
    }
  }
  private func clearMeasurements() {
    measurementGeneration &+= 1
    measurementStates.removeAll()
    measurementAttempts.removeAll()
  }
  /// Genuine terminal selection only; journal display fields cannot recover this hash.
  func mealQuestionChild(intakeID: UUID) -> FlowNeutralIntakeChild? {
    guard isVisible, let row = terminalRecords.first(where: { $0.id == intakeID }),
      row.identity == context?.identity, case .meal(.state(let state)) = row.response.result,
      state.status == .notRecorded,
      state.reason.map({ ["missing_quantity", "meal_type_required", "unqualified_whole_name"].contains($0) }) == true,
      let selection = row.response.selection,
      selection.child.kind == .meal
    else { return nil }
    return selection.child
  }
  var offlineQueuedCount: Int { isVisible || isWorking ? 0 : queuedIDs.count }
  var needsRestoreOnReturn: Bool { !isVisible || interruptedWork }
  func state(intakeID: UUID) -> FlowNeutralIntakeResponseSnapshot? {
    isVisible ? states[intakeID] : nil
  }
  /// True while the automatic check still has attempts left for this row;
  /// the view then shows "Conferindo…" instead of the manual check button.
  func isCheckingAutomatically(intakeID: UUID) -> Bool {
    isVisible && automaticCheckApplies(intakeID)
      && (automaticCheckAttempts[intakeID] ?? 0) < automaticCheckDelays.count
  }
  private func automaticCheckApplies(_ intakeID: UUID) -> Bool {
    guard respondingIntakeID != intakeID,
      let row = entries.first(where: { $0.input.intakeID == intakeID })
    else { return false }
    return Self.outcomeIsUnknown(
      row, state: states[intakeID], canContinue: continuationIDs.contains(intakeID))
  }
  /// Only a message that may have reached the server without an answer.
  /// Queued, held, not-recorded or "absent" (continuable) rows are never
  /// checked automatically.
  static func outcomeIsUnknown(
    _ row: ConversationNeutralIntakeOutboxEntry, state: FlowNeutralIntakeResponseSnapshot?,
    canContinue: Bool
  ) -> Bool {
    guard !canContinue else { return false }
    switch row.hold {
    case nil: guard row.state != .queued else { return false }
    case .unknownOutcome: break
    default: return false
    }
    guard let state else { return true }
    switch state.deliveryState {
    case .pending, .unconfirmed: return true
    default: return false
    }
  }
  private func scheduleAutomaticCheck() {
    guard automaticCheck == nil, !closed, isVisible, nextAutomaticCheck() != nil else { return }
    let token = UUID()
    let identity = parentIdentity
    let task = Task { [weak self] in
      await self?.runAutomaticChecks(identity: identity)
      guard let self, self.automaticCheck?.token == token else { return }
      self.automaticCheck = nil
    }
    automaticCheck = (token, task)
  }
  /// Leaving the conversation pauses the checks; attempts already made count.
  func pauseAutomaticCheck() {
    automaticCheck?.task.cancel()
    automaticCheck = nil
  }
  func resumeAutomaticCheck() { scheduleAutomaticCheck() }
  private func cancelAutomaticCheck() {
    automaticCheck?.task.cancel()
    automaticCheck = nil
    automaticCheckAttempts.removeAll()
  }
  private func nextAutomaticCheck() -> UUID? {
    entries.map(\.input.intakeID)
      .filter {
        automaticCheckApplies($0) && (automaticCheckAttempts[$0] ?? 0) < automaticCheckDelays.count
      }
      .min { (automaticCheckAttempts[$0] ?? 0) < (automaticCheckAttempts[$1] ?? 0) }
  }
  private func runAutomaticChecks(identity: ConversationCommandContext.Identity) async {
    while !Task.isCancelled {
      guard !closed, parentIdentity == identity, isVisible, let id = nextAutomaticCheck() else {
        return
      }
      let attempt = automaticCheckAttempts[id] ?? 0
      do { try await Task.sleep(for: automaticCheckDelays[attempt]) } catch { return }
      // Account change, logout, revoked or suspended session: stop here.
      guard !Task.isCancelled, !closed, parentIdentity == identity, isVisible else { return }
      guard automaticCheckApplies(id), !isWorking else { continue }
      automaticCheckAttempts[id] = attempt + 1
      await run(refreshHistory: false, quiet: true) { op in
        try await self.controller.reconcileKeepingScope(intakeID: id, publish: self.publisher(op))
      }
      // The outcome settled: read the history once to show it.
      if !closed, parentIdentity == identity, !automaticCheckApplies(id) {
        historyRefreshID = UUID()
      }
    }
  }
  func canContinue(intakeID: UUID) -> Bool {
    isVisible && continuationIDs.contains(intakeID) && !isWorking
  }
  func acceptParent(_ identity: ConversationCommandContext.Identity) {
    guard parentIdentity != identity else { return }
    parentIdentity = identity
    latestSubmittedIntakeID = nil
    frozen = nil
    inFlight = nil
    cancelAutomaticCheck()
    FlowChatThumbnailCache.shared.removeAll()
    task?.cancel()
    context = nil
    prepared = nil
    clearCapture()
    draft = ""
    hint = nil
    entries.removeAll()
    records.removeAll()
    terminalRecords.removeAll()
    clearMeasurements()
    states.removeAll()
    continuationIDs.removeAll()
    delivered.removeAll()
    pendingNotifications.removeAll()
    queuedIDs.removeAll()
    heldIntakeCount = 0
    interruptedWork = false
  }
  func suspendVisibility() {
    if !closed, let context, context.identity == parentIdentity {
      // Commentary is withheld during a grant check, as everywhere else;
      // the frame keeps only facts and the person's own words.
      frozen = .init(
        identity: context.identity, entries: entries,
        records: records.map {
          var row = $0
          row.feedback = nil
          return row
        },
        terminal: terminalRecords, turnReplies: visibleTurnReplies)
    }
    context = nil
    continuationIDs.removeAll()
    visibleTurnReplies.removeAll()
    invalidateFeedback()
  }
  /// A new factual effect changes current day commentary, not original ACKs.
  func invalidateFeedback() {
    records = records.map {
      var row = $0
      row.feedback = nil
      return row
    }
  }
  func refresh() async {
    await run(refreshHistory: false) { id in
      let publish = self.publisher(id)
      try await self.controller.refreshSession(publish)
      try await self.restoreOriginal()
      try Task.checkCancellation()
      self.interruptedWork = false
    }
  }
  func submit() async {
    guard canSubmit, let identity = lastIdentity else { return }
    if prepared == nil, preparedCapture == nil, let attachment = selectedAttachment {
      preparedCapture = .init(
        attachment: attachment,
        caption: draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : draft,
        hint: hint, revision: revision)
    }
    if prepared == nil, preparedCapture == nil {
      do {
        prepared = try .init(
          input: FlowNeutralIntakeInput(
            intakeID: UUID(),
            source: .text(draft), mealTypeHint: hint), identity: identity, revision: revision)
      } catch {
        failure = .invalidInput
        return
      }
    }
    if let ready = prepared, ready.identity == identity {
      let text: String?
      switch ready.input.source {
      case .text(let value): text = value
      case .media(_, let caption): text = caption
      }
      inFlight = (
        .init(
          intakeID: ready.input.intakeID, text: text, attachmentKind: nil,
          attachmentDuration: nil), identity
      )
    } else if let capture = preparedCapture {
      inFlight = (
        .init(
          intakeID: capture.attachment.commandID, text: capture.caption,
          attachmentKind: capture.attachment.staged.kind,
          attachmentDuration: capture.attachment.staged.duration), capture.attachment.identity
      )
    }
    sendPhase = preparedCapture == nil ? .sending : .sendingPhoto
    defer {
      inFlight = nil
      sendPhase = nil
    }
    let timeline = FlowTimeline.begin(preparedCapture == nil ? .sendText : .sendPhoto)
    defer { FlowTimeline.end(timeline, outcome: failure.map { "\($0)" } ?? "ok") }
    await run(
      respondingTo: prepared?.input.intakeID ?? preparedCapture?.attachment.commandID,
      isNewSubmission: true
    ) { id in
      let original: Prepared
      if let ready = self.prepared {
        original = ready
      } else if let capture = self.preparedCapture {
        guard let media = self.mediaService, let current = self.context,
          let originals = self.originalSession, let staging = self.mediaStaging,
          self.isVisible, capture.attachment.identity == current.identity
        else { throw ConversationOutboxError.invalidServerObservation }
        let protectedOriginal: ConversationMediaOriginal?
        if let cached = self.durableOriginal {
          protectedOriginal = cached
        } else {
          protectedOriginal = try await originals.loadOriginal(context: current)
        }
        let candidate: ConversationMediaOriginal
        if let stored = protectedOriginal, stored.captureID == capture.attachment.id,
          stored.intakeID == capture.attachment.commandID
        {
          candidate = stored
        } else {
          candidate = try await self.originalFileWorker.prepare(
            staged: capture.attachment.staged, staging: staging,
            captureID: capture.attachment.id, intakeID: capture.attachment.commandID,
            identity: current.identity, caption: capture.caption, hint: capture.hint)
          try Task.checkCancellation()
          guard self.isVisible, self.context?.identity == current.identity else {
            staging.remove(capture.attachment.staged.fileURL)
            throw ConversationOutboxError.invalidServerObservation
          }
        }
        guard candidate.caption == capture.caption, candidate.mealTypeHint == capture.hint else {
          throw ConversationOutboxError.invalidTransition
        }
        let durable = try await originals.prepareOriginal(candidate, context: current)
        guard self.isVisible, self.parentIdentity == capture.attachment.identity else {
          throw ConversationOutboxError.invalidServerObservation
        }
        self.durableOriginal = durable
        try current.withCurrentAuthority {}
        try await self.originalFileWorker.ensure(
          durable, staged: capture.attachment.staged, staging: staging)
        guard !Task.isCancelled, self.isVisible, self.context?.identity == current.identity else {
          staging.remove(capture.attachment.staged.fileURL)
          throw ConversationOutboxError.invalidServerObservation
        }
        if self.recentMedia?.intakeID != capture.attachment.commandID {
          let previewGeneration = self.mediaPreviewGeneration
          let preview = await FlowChatMediaPreview.load(capture.attachment.staged)
          try Task.checkCancellation()
          guard self.isVisible, self.context?.identity == current.identity else {
            throw ConversationOutboxError.invalidServerObservation
          }
          if self.mediaPreviewGeneration == previewGeneration {
            self.recentMedia = (capture.attachment.commandID, current.identity, preview)
          }
        }
        self.mediaPhase = .uploading
        let asset = try await media.uploadIntake(
          capture.attachment.staged,
          captureID: capture.attachment.id, context: current, expectedAssetID: durable.assetID)
        FlowTimeline.mark(timeline, .photoUploaded)
        guard self.isVisible, self.parentIdentity == capture.attachment.identity else {
          throw ConversationOutboxError.invalidServerObservation
        }
        let boundOriginal = try await originals.bindOriginalAsset(
          intakeID: capture.attachment.commandID, assetID: asset, context: current)
        guard self.isVisible, self.parentIdentity == capture.attachment.identity else {
          throw ConversationOutboxError.invalidServerObservation
        }
        self.durableOriginal = boundOriginal
        let input = try FlowNeutralIntakeInput(
          intakeID: capture.attachment.commandID,
          source: .media(assetID: asset, caption: capture.caption), mealTypeHint: capture.hint)
        // Retain BEFORE attempting the encrypted transaction. A lost return
        // from that transaction cannot license deletion of the original blob.
        try await media.retainForEnqueue(
          captureID: capture.attachment.id,
          input: input, expectedContext: capture.attachment.identity)
        original = .init(
          input: input, identity: capture.attachment.identity, revision: capture.revision)
      } else {
        throw ConversationOutboxError.invalidTransition
      }
      self.prepared = original
      let publish = self.publisher(id)
      let id = try await self.controller.enqueue(
        input: original.input, expectedContext: original.identity, publish: publish)
      FlowTimeline.mark(timeline, .bubble)
      guard id == original.input.intakeID, self.parentIdentity == original.identity else {
        throw ConversationOutboxError.invalidTransition
      }
      if case .media = original.input.source {
        guard let originals = self.originalSession, let current = self.context, self.isVisible,
          current.identity == original.identity
        else { throw ConversationOutboxError.invalidServerObservation }
        try await originals.promoteOriginal(original.input, context: current)
        guard self.isVisible, self.context?.identity == original.identity else {
          throw ConversationOutboxError.invalidServerObservation
        }
      }
      if self.revision == original.revision {
        self.draft = ""
        self.hint = nil
        self.revision &+= 1
      }
      self.prepared = nil
      self.preparedCapture = nil
      self.selectedAttachment = nil
      self.durableOriginal = nil
      guard try await self.process(original.input, identity: original.identity) else { return }
      self.sendPhase = .analyzing
      try await self.controller.send(intakeID: id, publish: publish)
      FlowTimeline.mark(timeline, .response)
    }
  }
  func sendQueued(intakeID: UUID) async {
    guard isVisible, !mediaAnalysisFailed(intakeID: intakeID),
      let row = entries.first(where: {
        $0.input.intakeID == intakeID && $0.state == .queued && $0.hold == nil
      })
    else { return }
    await run(respondingTo: intakeID, isNewSubmission: true) { id in
      let publish = self.publisher(id)
      guard try await self.process(row.input, identity: self.parentIdentity) else { return }
      try await self.controller.send(intakeID: intakeID, publish: publish)
    }
  }
  func reconcile(intakeID: UUID) async {
    await run { id in
      let publish = self.publisher(id)
      try await self.controller.reconcile(intakeID: intakeID, publish: publish)
    }
  }
  func continueOriginal(intakeID: UUID) async {
    guard canContinue(intakeID: intakeID) else { return }
    continuationIDs.remove(intakeID)
    await run(respondingTo: intakeID) { id in
      let publish = self.publisher(id)
      try await self.controller.continueOriginal(intakeID: intakeID, publish: publish)
    }
  }
  func discardUnsent(intakeID: UUID) async {
    await run { id in
      let publish = self.publisher(id)
      if let originals = self.originalSession,
        self.preparedCapture?.attachment.commandID == intakeID
          || self.heldOriginal?.intakeID == intakeID || self.durableOriginal?.intakeID == intakeID
      {
        do { try await originals.discardOriginal(intakeID: intakeID) } catch ConversationOutboxError
          .commandNotFound
        {
          // No durable capture was admitted.
        }
        if self.heldOriginal?.intakeID == intakeID,
          self.preparedCapture?.attachment.commandID != intakeID,
          self.prepared?.input.intakeID != intakeID
        {
          self.heldOriginal = nil
          if self.durableOriginal?.intakeID == intakeID { self.durableOriginal = nil }
          try await self.controller.publishSnapshot(publish)
          return
        }
        let capture = self.preparedCapture?.attachment
        self.clearCapture(preservingHeldOriginal: self.heldOriginal?.intakeID != intakeID)
        self.prepared = nil
        self.draft = ""
        self.hint = nil
        if let capture, let current = self.context, current.identity == capture.identity {
          try await self.mediaService?.discard(captureID: capture.id, context: current)
        }
        try await self.controller.publishSnapshot(publish)
        return
      }
      do {
        try await self.controller.discardUnsent(intakeID: intakeID, publish: publish)
      } catch ConversationOutboxError.commandNotFound {
        // Proven local absence; no transport is invoked.
      }
      if self.prepared?.input.intakeID == intakeID {
        self.prepared = nil
        self.draft = ""
        self.hint = nil
      }
      if self.preparedCapture?.attachment.commandID == intakeID {
        let capture = self.preparedCapture?.attachment
        self.clearCapture(preservingHeldOriginal: self.heldOriginal?.intakeID != intakeID)
        if let capture, let context = self.context, context.identity == capture.identity {
          try await self.mediaService?.discard(captureID: capture.id, context: context)
        }
        self.draft = ""
        self.hint = nil
      }
    }
  }
  func cancelTransientWork() {
    if task != nil { interruptedWork = true }
    task?.cancel()
  }
  func invalidateSynchronously() {
    closed = true
    FlowChatThumbnailCache.shared.removeAll()
    cancelAutomaticCheck()
    frozen = nil
    inFlight = nil
    sendPhase = nil
    sendStartedAt = nil
    operationID = UUID()
    respondingIntakeID = nil
    latestSubmittedIntakeID = nil
    task?.cancel()
    context = nil
    prepared = nil
    clearCapture()
    draft = ""
    records.removeAll()
    terminalRecords.removeAll()
    clearMeasurements()
    entries.removeAll()
    failedMediaAnalysisIDs.removeAll()
    states.removeAll()
    continuationIDs.removeAll()
  }
  func close() async {
    invalidateSynchronously()
    await controller.close()
    await originalSession?.invalidate()
  }
  private func clearCapture(preservingHeldOriginal: Bool = false) {
    if let selectedAttachment { mediaStaging?.remove(selectedAttachment.staged.fileURL) }
    selectedAttachment = nil
    clearMediaPreview()
    preparedCapture = nil
    mediaPhase = nil
    if !preservingHeldOriginal { heldOriginal = nil }
    durableOriginal = nil
  }
  private func restoreOriginal() async throws {
    guard prepared == nil, preparedCapture == nil, let originals = originalSession,
      let current = context, isVisible
    else { return }
    let restorationRevision = revision
    let original = try await originals.loadOriginal(context: current)
    guard isVisible, context?.identity == current.identity else {
      throw ConversationOutboxError.invalidServerObservation
    }
    guard let original else {
      heldOriginal = nil
      durableOriginal = nil
      try await controller.publishSnapshot(publisher(operationID))
      return
    }
    guard original.ownerID == current.ownerID, original.epoch == current.epoch,
      let staging = mediaStaging, mediaService != nil
    else {
      heldOriginal = original
      return
    }
    try current.withCurrentAuthority {}
    let staged = try await originalFileWorker.restage(original, staging: staging)
    guard !Task.isCancelled, isVisible, context?.identity == current.identity else {
      staging.remove(staged.fileURL)
      throw ConversationOutboxError.invalidServerObservation
    }
    if revision != restorationRevision || selectedAttachment != nil || !draft.isEmpty || hint != nil
    {
      staging.remove(staged.fileURL)
      heldOriginal = original
      return
    }
    try current.withCurrentAuthority {
      if let selectedAttachment { mediaStaging?.remove(selectedAttachment.staged.fileURL) }
      let attachment = FlowConversationAttachment(
        id: original.captureID, commandID: original.intakeID,
        staged: staged, identity: current.identity)
      selectedAttachment = attachment
      heldOriginal = nil
      durableOriginal = original
      draft = original.caption ?? ""
      hint = original.mealTypeHint
      revision &+= 1
      preparedCapture = .init(
        attachment: attachment, caption: original.caption, hint: original.mealTypeHint,
        revision: revision)
    }
  }
  private func process(
    _ input: FlowNeutralIntakeInput, identity: ConversationCommandContext.Identity
  ) async throws -> Bool {
    guard case .media = input.source else { return true }
    guard let mediaService, let context, isVisible, context.identity == identity else {
      throw ConversationOutboxError.invalidServerObservation
    }
    if let originalSession {
      try await originalSession.prepareQueuedOriginal(input, context: context)
      guard isVisible, self.context?.identity == identity else {
        throw ConversationOutboxError.invalidServerObservation
      }
    }
    mediaPhase = .processing
    do {
      try await mediaService.process(input: input, expectedContext: identity, context: context)
    } catch MealCaptureFailure.processingFailed {
      guard isVisible, self.context?.identity == identity, !Task.isCancelled else {
        throw CancellationError()
      }
      failedMediaAnalysisIDs.insert(input.intakeID)
      return false
    }
    guard isVisible, self.context?.identity == identity else {
      throw ConversationOutboxError.invalidServerObservation
    }
    return true
  }
  private func publisher(_ id: UUID) -> ConversationNeutralIntakeController.Publisher {
    { [weak self] event in
      guard let self, !self.closed, self.operationID == id else { return }
      self.receive(event)
    }
  }
  private func receive(_ event: ConversationNeutralIntakeEvent) {
    switch event {
    case .scopeSuspended: suspendVisibility()
    case .scopeAccepted(let value):
      guard value.identity == parentIdentity, (try? value.withCurrentAuthority { true }) == true
      else {
        context = nil
        frozen = nil
        inFlight = nil
        failure = .changed
        return
      }
      if let old = lastIdentity, old != value.identity {
        clearCapture()
        records.removeAll()
        terminalRecords.removeAll()
        clearMeasurements()
        visibleTurnReplies.removeAll()
        entries.removeAll()
        failedMediaAnalysisIDs.removeAll()
        states.removeAll()
        prepared = nil
        draft = ""
        hint = nil
        delivered.removeAll()
        pendingNotifications.removeAll()
      }
      lastIdentity = value.identity
      context = value
      frozen = nil
      scheduleAutomaticCheck()
    case .snapshot(let snapshot):
      guard snapshot.context.identity == parentIdentity,
        (try? snapshot.context.withCurrentAuthority { true }) == true
      else { return }
      entries = snapshot.entries
      heldIntakeCount = snapshot.heldIDs.count
      queuedIDs = Set(entries.map { $0.input.intakeID })
      failedMediaAnalysisIDs.formIntersection(queuedIDs)
      scheduleAutomaticCheck()
    case .queued(let id): queuedIDs.insert(id)
    case .saved(let publication):
      guard publication.context.identity == parentIdentity,
        (try? publication.context.withCurrentAuthority { true }) == true
      else { return }
      let scope = ConversationFeedbackPresentationSnapshot.Scope(
        ownerID: publication.context.ownerID.uuidString.lowercased(),
        sessionGeneration: publication.context.sessionGeneration,
        epoch: publication.context.epoch.uuidString.lowercased())
      let feedback: ConversationFeedbackPresentationSnapshot.Bound?
      switch publication.acknowledgement {
      case .meal(let saved): feedback = saved.boundFeedback(scope: scope)
      case .workout(let saved):
        feedback = ConversationFeedbackPresentationSnapshot.boundWorkout(saved, scope: scope)
      }
      if delivered.insert(publication.input.intakeID).inserted {
        records.append(
          .init(
            input: publication.input, acknowledgement: publication.acknowledgement,
            identity: publication.context.identity,
            feedback: parentIsCurrent(publication.context.identity) ? feedback : nil,
            extraWorkouts: publication.extraWorkouts.map { saved in
              .init(
                saved: saved,
                feedback: parentIsCurrent(publication.context.identity)
                  ? ConversationFeedbackPresentationSnapshot.boundWorkout(saved, scope: scope) : nil)
            }))
        if records.count > 50 { records.removeFirst(records.count - 50) }
        pendingNotifications.insert(publication.input.intakeID)
      }
      entries.removeAll { $0.input.intakeID == publication.input.intakeID }
      queuedIDs.remove(publication.input.intakeID)
      states.removeValue(forKey: publication.input.intakeID)
      continuationIDs.remove(publication.input.intakeID)
    case .resolvedWithoutRegistration(let input, let response, let current):
      guard current.identity == parentIdentity, response.deliveryState == .notRecorded,
        (try? current.withCurrentAuthority { true }) == true
      else { return }
      terminalRecords.removeAll { $0.id == input.intakeID }
      terminalRecords.append(.init(input: input, response: response, identity: current.identity))
      if response.turnReply != nil { visibleTurnReplies.insert(input.intakeID) }
      if terminalRecords.count > 50 {
        let evicted = terminalRecords.removeFirst().id
        visibleTurnReplies.remove(evicted)
        measurementStates.removeValue(forKey: evicted)
      }
      entries.removeAll { $0.input.intakeID == input.intakeID }
      queuedIDs.remove(input.intakeID)
      states.removeValue(forKey: input.intakeID)
      continuationIDs.remove(input.intakeID)
    case .state(let input, let response, let canContinue, let current):
      guard current.identity == parentIdentity, (try? current.withCurrentAuthority { true }) == true
      else { return }
      states[input.intakeID] = response
      if canContinue {
        continuationIDs.insert(input.intakeID)
      } else {
        continuationIDs.remove(input.intakeID)
      }
    case .deferred(_, let reason): failure = reason
    }
    if isVisible {
      let count = pendingNotifications.count
      pendingNotifications.removeAll()
      for _ in 0..<count { onFactualEffect() }
    }
  }
  private func run(
    refreshHistory: Bool = true,
    respondingTo intakeID: UUID? = nil,
    isNewSubmission: Bool = false,
    quiet: Bool = false,
    _ action: @escaping @MainActor @Sendable (UUID) async throws -> Void
  ) async {
    guard !closed, !isWorking, !Task.isCancelled else {
      if !isWorking, !isVisible { frozen = nil }
      return
    }
    let id = UUID()
    operationID = id
    isWorking = true
    respondingIntakeID = intakeID
    sendStartedAt = intakeID == nil ? nil : .now
    if isNewSubmission { latestSubmittedIntakeID = intakeID }
    // An automatic check never replaces what the person is reading.
    if !quiet { failure = nil }
    let operation = Task {
      do {
        try await action(id)
        // A check that reached the server clears an old connection warning.
        if quiet, !self.closed, self.operationID == id,
          self.failure == .offline || self.failure == .unavailable
        {
          self.failure = nil
        }
      } catch is CancellationError {} catch {
        // A quiet check stays quiet while the screen is still current; if
        // the scope was lost, the person is told why the rows went away.
        guard !self.closed, self.operationID == id, !quiet || !self.isVisible else { return }
        if case MobileAPITransportError.network = error {
          self.failure = .offline
        } else if case MobileAPITransportError.timeout = error {
          self.failure = .offline
        } else if case ConversationOutboxError.queueFull = error {
          self.failure = .storage
        } else if case ConversationOutboxError.storageUnavailable = error {
          self.failure = .storage
        } else if case ConversationOutboxError.reconciliationRequired = error {
          self.failure = .reconciliationRequired
        } else {
          self.failure = .unavailable
        }
      }
    }
    task = operation
    await withTaskCancellationHandler {
      await operation.value
    } onCancel: {
      operation.cancel()
    }
    if operationID == id {
      task = nil
      isWorking = false
      respondingIntakeID = nil
      sendStartedAt = nil
      mediaPhase = nil
      // The work ended without the scope coming back (offline, refused):
      // the last frame is no longer a session check in progress.
      if !isVisible { frozen = nil }
      if !closed && refreshHistory { historyRefreshID = id }
      if !closed { await onWorkSettled() }
      if !closed { scheduleAutomaticCheck() }
    }
  }
}
