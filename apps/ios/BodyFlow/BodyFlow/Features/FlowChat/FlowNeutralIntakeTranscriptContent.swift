import SwiftUI

@MainActor
struct FlowNeutralIntakeComposerContent: View {
  let model: FlowNeutralIntakeModel
  var capture: FlowConversationCaptureCapability? = nil
  var captureAction: @MainActor (FlowConversationCapturePresentation.Choice) -> Void = { _ in }
  var focusChanged: @MainActor (Bool) -> Void = { _ in }
  @Environment(\.locale) private var locale
  @FocusState private var focused: Bool
  @State private var attachmentPreview: (UUID, FlowChatMediaPreview)?
  @State private var recordingCaption: String?
  private var english: Bool { BodyFlowPresentationLanguage.resolve(locale) == .englishUnitedStates }
  private var hasMessage: Bool {
    model.attachment != nil || model.isComposerLocked
      || !model.composer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  var body: some View {
    @Bindable var model = model
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      if !model.isWorking, let held = model.heldOriginalIntakeID {
        Text(FlowCopy.attachmentNotSent.text(english: english))
        Button(
          FlowCopy.discardKeptAttachment.text(english: english),
          role: .destructive
        ) {
          Task { await model.discardUnsent(intakeID: held) }
        }.disabled(model.isWorking)
      }
      if !model.isWorking, let original = model.activePreparedIntakeID {
        HStack {
          if model.preparedInput != nil {
            Button(FlowCopy.checkMessage.text(english: english)) {
              Task { await model.reconcile(intakeID: original) }
            }
          }
          Button(FlowCopy.discardUnsentShort.text(english: english), role: .destructive) {
            Task { await model.discardUnsent(intakeID: original) }
          }
        }
      }
      if !model.isWorking, let attachment = model.attachment {
        HStack {
          if let preview = attachmentPreview, preview.0 == attachment.id,
            let image = preview.1.thumbnail
          {
            Image(decorative: image, scale: 1).resizable().scaledToFill()
              .frame(width: 48, height: 38)
              .clipShape(RoundedRectangle(cornerRadius: 6))
              .accessibilityHidden(true)
          }
          if attachment.staged.kind == .audioNote && !model.isWorking {
            FlowChatAudioDraftButton(url: attachment.staged.fileURL, english: english)
              .id(attachment.id)
          }
          Label(
            attachment.staged.kind == .audioNote
              ? (FlowCopy.audioAttached.text(english: english))
              : (FlowCopy.photoAttached.text(english: english)),
            systemImage: attachment.staged.kind == .audioNote ? "waveform" : "photo")
          Spacer()
          Button(FlowCopy.remove.text(english: english)) { Task { await model.removeAttachment() } }
            .disabled(model.isWorking || model.isComposerLocked)
        }
        .task(id: attachment.id) {
          let preview = await FlowChatMediaPreview.load(attachment.staged)
          guard !Task.isCancelled, model.attachment?.id == attachment.id else { return }
          attachmentPreview = (attachment.id, preview)
        }
        .onDisappear { attachmentPreview = nil }
        .accessibilityIdentifier("conversation.neutral.attachment")
      }
      HStack(alignment: .bottom, spacing: BodyFlowSpacing.xs) {
        if let capture {
          Menu {
            if model.captureContext != nil {
              if capture.camera.isAvailable() {
                Button(FlowCopy.takePhoto.text(english: english), systemImage: "camera") {
                  choose(.camera)
                }
              }
              Button(FlowCopy.photoLibrary.text(english: english), systemImage: "photo") { choose(.gallery) }
              Button(FlowCopy.chooseAudio.text(english: english), systemImage: "waveform") {
                choose(.audioFile)
              }
            }
          } label: {
            Image(systemName: "plus").frame(width: 44, height: 44)
          }
          .disabled(
            model.captureContext == nil || model.isWorking || model.isComposerLocked
              || recordingCaption != nil)
          .accessibilityLabel(attachmentMenuLabel)
          .accessibilityIdentifier("conversation.neutral.attach")
        }
        if let recordingCaption {
          HStack {
            Label(recordingCaption, systemImage: "waveform")
              .monospacedDigit()
              .foregroundStyle(BodyFlowColor.accent)
            Spacer(minLength: 0)
            Text(FlowCopy.swipeToCancel.text(english: english))
              .font(BodyFlowTypography.caption)
          }
          .frame(maxWidth: .infinity, minHeight: 44)
          .accessibilityIdentifier("conversation.neutral.voice-recording")
        } else if model.isComposerLocked {
          Text(verbatim: model.composer).frame(maxWidth: .infinity, alignment: .leading)
        } else {
          TextField(
            FlowCopy.messageToFlow.text(english: english), text: $model.composer,
            axis: .vertical
          )
          .lineLimit(1...5).focused($focused)
          .padding(BodyFlowSpacing.sm)
          .frame(minHeight: 44)
          .background(BodyFlowColor.background, in: RoundedRectangle(cornerRadius: 16))
          .accessibilityLabel(FlowCopy.messageToFlow.text(english: english))
          .accessibilityIdentifier(
            "conversation.neutral.composer")
        }
        if let capture, !hasMessage || recordingCaption != nil {
          FlowChatVoiceButton(
            model: model, stager: capture.stager, english: english,
            recordingCaption: $recordingCaption, dismissKeyboard: { focused = false })
        } else {
          Button {
            focused = false
            Task { await model.submit() }
          } label: {
            Image(systemName: "paperplane.fill")
          }
          .buttonStyle(BodyFlowButtonStyle(role: .primary, isCompact: true)).disabled(!model.canSubmit)
          .accessibilityLabel(FlowCopy.sendMessageAccessibility.text(english: english))
          .accessibilityIdentifier("conversation.neutral.send")
        }
      }
      if capture == nil {
        mealContextPicker.pickerStyle(.menu)
      } else if let hint = model.mealTypeHint {
        Text(mealName(hint)).font(BodyFlowTypography.caption)
          .foregroundStyle(BodyFlowColor.accent)
      }
    }.padding(BodyFlowSpacing.md)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("conversation.neutral.composer-content")
      .onChange(of: focused, initial: true) { _, value in focusChanged(value) }
  }
  private var attachmentMenuLabel: String {
    if model.captureContext != nil { return FlowCopy.attachPhotoOrAudio.text(english: english) }
    return FlowCopy.attachmentsUnavailable.text(english: english)
  }
  private var mealContextPicker: some View {
    @Bindable var model = model
    return Picker(FlowCopy.meal.text(english: english), selection: $model.mealTypeHint) {
      Text(FlowCopy.noMealHint.text(english: english))
        .tag(nil as ConversationMealCommand.MealType?)
      ForEach(ConversationMealCommand.MealType.allCases, id: \.self) {
        Text(mealName($0)).tag(Optional($0))
      }
    }.disabled(model.isWorking || model.isComposerLocked)
  }
  private func choose(_ choice: FlowConversationCapturePresentation.Choice) {
    focused = false
    captureAction(choice)
  }
  private func mealName(_ value: ConversationMealCommand.MealType) -> String {
    FlowCopy.meal(value, english: english)
  }
}

/// Mounted directly in the real Flow transcript. Historical meal descriptors
/// can replace the same proven child ID; text/time guesses never deduplicate.
@MainActor
struct FlowNeutralIntakeTranscriptContent: View {
  let model: FlowNeutralIntakeModel
  var conversation: FlowConversationModel? = nil
  var historicalMealIDs: Set<UUID> = []
  var historicalSavedIntakeIDs: Set<UUID> = []
  var historicalOriginalIntakeIDs: Set<UUID> = []
  var historicalTerminalIntakeIDs: Set<UUID> = []
  var historicalQuestionIntakeIDs: Set<UUID> = []
  var historicalPendingEpochs: [UUID: UUID] = [:]
  var oldestVisibleHistoryAt: String? = nil
  var includesEarlierMessages = true
  var presentationEnglish: Bool? = nil
  @State var restoredQuestionsExpanded = false
  @Environment(\.locale) private var locale
  private var english: Bool {
    presentationEnglish ?? (BodyFlowPresentationLanguage.resolve(locale) == .englishUnitedStates)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
      ForEach(
        model.savedRows.filter {
          !historicalMealIDs.contains($0.childID) && !historicalSavedIntakeIDs.contains($0.id)
        }
      ) { row in
        let review = row.feedback.map { FlowFeedbackPreview($0.presentation, english: english).pending != nil } ?? false
        VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
          FlowNeutralIntakeSavedContent(
            row: row, english: english, compact: true, media: model.mediaPreview(for: row.id),
            photoReview: conversation?.currentGroup(commandID: row.childID)?.photoReview)
          if case .meal = row.acknowledgement, let conversation {
            FlowConversationMealControlsContent(
              model: conversation, commandID: row.childID, needsPhotoReview: review)
          }
        }.id(FlowTranscriptPositioning.intakeAnchor(row.id))
      }
      ForEach(
        model.terminalRows.filter {
          FlowTranscriptPositioning.canAppendTerminal(
            admittedAt: $0.response.intake?.admittedAt, oldestVisibleAt: oldestVisibleHistoryAt)
            && (!historicalTerminalIntakeIDs.contains($0.id)
              || (model.mealQuestionChild(intakeID: $0.id) != nil
                && !historicalQuestionIntakeIDs.contains($0.id)))
        }
      ) { row in
        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
          if !historicalTerminalIntakeIDs.contains(row.id) {
            source(row.input)
            if let reply = model.turnReply(intakeID: row.id) {
              FlowChatBubble {
                Text(FlowChatPresentation.turnReplyText(reply))
                  .accessibilityIdentifier("conversation.turn.reply")
              }
              turnActions(intakeID: row.id)
            } else if row.response.turnReply == nil {
              Text(status(row.response)).accessibilityIdentifier("conversation.neutral.closed")
            }
          }
          if !historicalQuestionIntakeIDs.contains(row.id),
            model.mealQuestionChild(intakeID: row.id) != nil, let conversation,
            !conversation.isMealQuestionClosed(intakeID: row.id)
          {
            if let question = conversation.neutralMealQuestion(intakeID: row.id) {
              Text(
                verbatim: FlowConversationThreadEventPresentation.question(
                  question, english: english))
            }
            Button(FlowCopy.answerFlow.text(english: english)) {
              Task { await conversation.beginNeutralMealReply(intakeID: row.id) }
            }
            .disabled(!conversation.canReadNeutralMealQuestion(intakeID: row.id))
            .accessibilityIdentifier("conversation.neutral.answer-meal")
          }
        }.padding(BodyFlowSpacing.md).accessibilityElement(children: .contain)
          .id(historicalTerminalIntakeIDs.contains(row.id)
            ? "local-terminal/" + row.id.uuidString.lowercased()
            : FlowTranscriptPositioning.intakeAnchor(row.id))
      }
      if includesEarlierMessages {
        earlierMessages(isExpanded: $restoredQuestionsExpanded)
      }
      ForEach(model.pendingRows.filter {
        !belongsWithHistoricalMessage($0) && !isEarlierMessage($0)
          && ($0.hold != .notRecorded || !historicalQuestionIntakeIDs.contains($0.input.intakeID))
      }, id: \.input.intakeID) {
        pendingRow($0)
      }
      if model.isWorking, let id = model.activePreparedIntakeID,
        let attachment = model.attachment,
        !model.pendingRows.contains(where: { $0.input.intakeID == id }),
        !model.savedRows.contains(where: { $0.id == id }),
        !historicalOriginalIntakeIDs.contains(id)
      {
        FlowChatBubble(outgoing: true) {
          FlowChatAttachmentView(
            preview: model.mediaPreview(for: id) ?? .init(
              kind: attachment.staged.kind, duration: attachment.staged.duration, thumbnail: nil),
            english: english, sent: false)
        }
        .id(FlowTranscriptPositioning.intakeAnchor(id))
      }
      if let line = model.sendingLine, line.attachmentKind == nil, let text = line.text,
        !model.pendingRows.contains(where: { $0.input.intakeID == line.intakeID }),
        !model.savedRows.contains(where: { $0.id == line.intakeID }),
        !model.terminalRows.contains(where: { $0.id == line.intakeID }),
        !historicalOriginalIntakeIDs.contains(line.intakeID)
      {
        // The words appear on the tap, before the queue answers.
        FlowChatBubble(outgoing: true) { Text(verbatim: text) }
          .accessibilityIdentifier("conversation.neutral.sending")
          .id(FlowTranscriptPositioning.intakeAnchor(line.intakeID))
      }
      if model.heldCount > 0 {
        Text(
          FlowCopy.someMessagesKept.text(english: english)
        )
        .accessibilityIdentifier("conversation.neutral.held")
      }
      if model.offlineQueuedCount > 0 {
        Text(
          FlowCopy.offlineMessageKept.text(english: english)
        )
        .accessibilityIdentifier("conversation.neutral.offline-queued")
      }
      if let failure = model.failure {
        Text(failureText(failure)).foregroundStyle(BodyFlowColor.secondaryText)
          .accessibilityIdentifier("conversation.neutral.failure")
      }
      if model.respondingIntakeID != nil {
        FlowSendStageBubble(model: model, english: english, fallback: responseWaitLabel)
      }
    }
    // During a session check the last rows stay on screen without actions.
    .disabled(model.isFrozen)
    .accessibilityIdentifier("conversation.neutral.transcript")
  }

  /// C4: "Revisar sugestão" opens the plan suggestion the Flow made (nothing
  /// is confirmed from the chat); "Trocar X por Y?" opens the pencil of that
  /// one item with the new name, only when exactly one item of today matches.
  @ViewBuilder
  private func turnActions(intakeID: UUID) -> some View {
    if let draft = model.turnDraft(intakeID: intakeID) {
      NavigationLink(
        value: AppRoute.planDraft(PlanDraftRoute(draftID: draft.id, origin: .flow))
      ) {
        Label(FlowCopy.reviewSuggestion.text(english: english), systemImage: "doc.text.magnifyingglass")
      }
      .buttonStyle(BodyFlowButtonStyle(role: .secondary))
      .accessibilityIdentifier("conversation.turn.draft")
    }
    if let correction = model.turnCorrection(intakeID: intakeID), let conversation,
      let edit = conversation.correctionEdit(correction)
    {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
        Text(
          verbatim: FlowCopy.swap(edit.before, for: edit.to, english: english))
        Button(FlowCopy.apply.text(english: english)) {
          Task { await conversation.applyCorrection(edit) }
        }
        .buttonStyle(BodyFlowButtonStyle(role: .primary))
        .disabled(conversation.mealEditor?.canBeginEditing != true)
        .accessibilityIdentifier("conversation.turn.correction.apply")
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("conversation.turn.correction")
    }
  }

  @ViewBuilder
  func earlierMessages(isExpanded: Binding<Bool>) -> some View {
    let earlier = model.pendingRows.filter(isEarlierMessage)
    if !earlier.isEmpty {
      DisclosureGroup(
        FlowCopy.earlierMessagesToReview.text(english: english),
        isExpanded: isExpanded
      ) {
        ForEach(earlier, id: \.input.intakeID) { pendingRow($0) }
      }
      .disabled(model.isFrozen)
      .accessibilityIdentifier("conversation.neutral.restored-questions")
    }
  }

  func pendingRowInHistory(intakeID: UUID?) -> ConversationNeutralIntakeOutboxEntry? {
    guard let intakeID, historicalPendingEpochs[intakeID] != nil else { return nil }
    return model.pendingRows.first {
      $0.input.intakeID == intakeID && belongsWithHistoricalMessage($0)
    }
  }

  private func belongsWithHistoricalMessage(_ row: ConversationNeutralIntakeOutboxEntry) -> Bool {
    row.state != .queued && row.hold != .notRecorded
      && historicalPendingEpochs[row.input.intakeID] == row.epoch
  }

  private func isEarlierMessage(_ row: ConversationNeutralIntakeOutboxEntry) -> Bool {
    if isRestoredQuestion(row) { return true }
    guard row.hold != .notRecorded, !belongsWithHistoricalMessage(row),
      model.latestSubmittedIntakeID != row.input.intakeID
    else { return false }
    // Restored attachments can be queued before an intake is admitted. Keep them with
    // earlier messages so they do not appear after new replies. Unsent text stays visible.
    if row.state == .queued, case .text = row.input.source { return false }
    return true
  }

  private func isRestoredQuestion(_ row: ConversationNeutralIntakeOutboxEntry) -> Bool {
    let id = row.input.intakeID
    return row.hold == .notRecorded && !historicalQuestionIntakeIDs.contains(id)
      && model.respondingIntakeID != id && model.state(intakeID: id) == nil
  }

  func pendingRow(_ row: ConversationNeutralIntakeOutboxEntry) -> some View {
    let receivedAttachment = switch row.input.source {
    case .media: true
    case .text: false
    }
    let analysisFailed = model.mediaAnalysisFailed(intakeID: row.input.intakeID)
    return VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      if !historicalOriginalIntakeIDs.contains(row.input.intakeID) {
        source(row.input, sent: receivedAttachment)
      }
      if model.respondingIntakeID != row.input.intakeID {
        if let question = pendingQuestion(for: row) {
          FlowChatBubble { Text(verbatim: question) }
        } else if !isRestoredQuestion(row) {
          Text(status(row, receivedAttachment: receivedAttachment, analysisFailed: analysisFailed))
            .accessibilityIdentifier("conversation.neutral.state")
        }
        BodyFlowActionGroup {
          if row.state == .queued && row.hold == nil {
            if !analysisFailed {
              Button(receivedAttachment
                ? (FlowCopy.resumeAnalysis.text(english: english))
                : (FlowCopy.send.text(english: english))
              ) {
                Task { await model.sendQueued(intakeID: row.input.intakeID) }
              }
              .buttonStyle(BodyFlowButtonStyle(role: .primary))
            }
            Button(receivedAttachment
              ? (FlowCopy.removeFromQueue.text(english: english))
              : (FlowCopy.discardUnsentShort.text(english: english)),
              role: .destructive
            ) {
              Task { await model.discardUnsent(intakeID: row.input.intakeID) }
            }
            .buttonStyle(BodyFlowButtonStyle(role: .destructive))
          } else if model.isCheckingAutomatically(intakeID: row.input.intakeID) {
            Text(FlowCopy.checkingIfItArrived.text(english: english))
              .font(BodyFlowTypography.supporting)
              .foregroundStyle(BodyFlowColor.secondaryText)
              .accessibilityIdentifier("conversation.neutral.auto-check")
          } else {
            Button(reviewButtonLabel(row)) {
              Task { await model.reconcile(intakeID: row.input.intakeID) }
            }
            .buttonStyle(BodyFlowButtonStyle(role: .secondary))
            if model.canContinue(intakeID: row.input.intakeID) {
              Button(FlowCopy.retrySameMessage.text(english: english)) {
                Task { await model.continueOriginal(intakeID: row.input.intakeID) }
              }
              .buttonStyle(BodyFlowButtonStyle(role: .primary))
              .accessibilityIdentifier("conversation.neutral.continue")
            }
          }
        }
      }
    }.disabled(model.isWorking || model.isFrozen).padding(BodyFlowSpacing.md)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier(
        "conversation.neutral.pending.\(row.input.intakeID.uuidString.lowercased())")
  }

  private var responseWaitLabel: String {
    if model.mediaPhase == .uploading || (model.mediaPhase == nil && model.attachment != nil) {
      return FlowCopy.stageSending.text(english: english)
    }
    return FlowCopy.stageAnalyzing.text(english: english)
  }
  private func source(_ input: FlowNeutralIntakeInput, sent: Bool = true) -> some View {
    FlowChatBubble(outgoing: true) {
      switch input.source {
      case .text(let text): Text(verbatim: text)
      case .media(_, let caption):
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
          FlowChatAttachmentView(
            preview: model.mediaPreview(for: input.intakeID), english: english, sent: sent)
          if let caption { Text(verbatim: caption) }
        }
      }
    }
  }
  private func pendingQuestion(for row: ConversationNeutralIntakeOutboxEntry) -> String? {
    guard let response = model.state(intakeID: row.input.intakeID) else { return nil }
    if let question = response.question { return question.text }
    if case .workout(.state(let state)) = response.result { return state.question?.text }
    return nil
  }
  private func status(
    _ row: ConversationNeutralIntakeOutboxEntry, receivedAttachment: Bool, analysisFailed: Bool
  ) -> String {
    if row.hold == .dayClosed {
      return FlowCopy.dayClosed.text(english: english)
    }
    if let value = model.state(intakeID: row.input.intakeID) { return status(value) }
    if row.hold == .notRecorded { return clarificationStatus }
    if analysisFailed {
      return FlowCopy.attachmentAnalysisFailed.text(english: english)
    }
    if receivedAttachment && row.state == .queued {
      return FlowCopy.attachmentReceivedPending.text(english: english)
    }
    return row.state == .queued
      ? (FlowCopy.storedAndNotSent.text(english: english))
      : (FlowCopy.notSureItArrived.text(english: english))
  }
  private var clarificationStatus: String {
    FlowCopy.tellMeMore.text(english: english)
  }
  private func reviewButtonLabel(_ row: ConversationNeutralIntakeOutboxEntry) -> String {
    if row.hold == .notRecorded { return FlowCopy.resumeMessage.text(english: english) }
    return FlowCopy.checkIfRecorded.text(english: english)
  }
  private func status(_ value: FlowNeutralIntakeResponseSnapshot) -> String {
    if value.reason == "conversation_reply_pending" {
      return FlowCopy.preparingReply.text(english: english)
    }
    switch value.deliveryState {
    case .notRecorded:
      var reason = value.reason
      if case .some(.meal(.state(let state))) = value.result { reason = state.reason }
      if let explanation = FlowConversationJournalV3Presentation.notRecordedReason(
        reason, english: english)
      { return explanation }
      return FlowCopy.didNotRecordAnything.text(english: english)
    case .clarificationRequired:
      return clarificationStatus
    case .needsReply:
      return FlowCopy.needsAnswer.text(english: english)
    case .held:
      return FlowCopy.messageKeptNotConfirmed.text(english: english)
    case .absent:
      return FlowCopy.noRecordFound.text(english: english)
    case .pending, .unconfirmed:
      return FlowCopy.waitingRecordConfirmation.text(english: english)
    }
  }
  private func failureText(_ failure: ConversationNeutralIntakeFailure) -> String {
    switch failure {
    case .offline:
      FlowCopy.neutralOffline.text(english: english)
    case .storage:
      FlowCopy.neutralStorage.text(english: english)
    case .changed:
      FlowCopy.neutralChanged.text(english: english)
    case .rateLimited:
      FlowCopy.neutralWait.text(english: english)
    case .invalidInput:
      FlowCopy.neutralInvalid.text(english: english)
    case .reconciliationRequired:
      FlowCopy.neutralCheckBeforeContinuing.text(english: english)
    case .unavailable:
      FlowCopy.neutralUnavailable.text(english: english)
    }
  }
}

struct FlowNeutralIntakeSavedContent: View {
  let row: FlowNeutralIntakeSavedRow
  let english: Bool
  var compact = false
  var media: FlowChatMediaPreview? = nil
  var photoReview: [ConversationMealGroupSnapshot.PhotoQuestion]? = nil
  var body: some View {
    if compact {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
        FlowChatBubble(outgoing: true) {
          switch row.input.source {
          case .text(let text): Text(verbatim: text)
          case .media(_, let caption):
            VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
              FlowChatAttachmentView(preview: media, english: english)
              if let caption { Text(verbatim: caption) }
            }
          }
        }
        if let feedback = row.feedback, FlowFeedbackBubbles.bubbles(feedback) != nil {
          FlowFeedbackBubbles(feedback: feedback)
        } else {
          FlowChatBubble {
            if let feedback = row.feedback {
              ConversationFeedbackPresentationView(
                feedback: feedback, compact: true, photoReview: photoReview)
            } else {
              savedFacts
            }
          }
        }
        ForEach(row.extraWorkouts) { extra in
          if let bound = extra.feedback, FlowFeedbackBubbles.bubbles(bound) != nil {
            FlowFeedbackBubbles(feedback: bound)
          } else {
            FlowChatBubble { extraWorkoutFacts(extra.saved) }
          }
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("conversation.neutral.saved.\(row.id.uuidString.lowercased())")
    } else {
      savedFacts
    }
  }

  private func extraWorkoutFacts(_ saved: SavedConversationWorkoutCommandResultSnapshot) -> some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
      Label(
        FlowCopy.activityRecorded.text(english: english), systemImage: "checkmark.circle.fill"
      ).font(BodyFlowTypography.headline)
      Text(
        verbatim: FlowCopy.workout(
          saved.activity.workoutType, minutes: saved.activity.durationMin, english: english))
      if let energy = saved.activity.estimatedKcal {
        Text(FlowCopy.estimatedExpenditure(energy, english: english))
      }
    }
    .accessibilityIdentifier("conversation.neutral.extra-workout.\(saved.commandID.uuidString.lowercased())")
  }

  private var savedFacts: some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      if !compact, case .text(let text) = row.input.source { Text(verbatim: text) }
      switch row.acknowledgement {
      case .meal(let saved):
        Label(
          FlowCopy.mealRecorded.text(english: english), systemImage: "checkmark.circle.fill"
        ).font(BodyFlowTypography.headline)
        if let day = FlowCopy.day(saved.receipt.localDate, english: english) {
          Text(verbatim: day)
        }
      case .workout(let saved):
        Label(
          FlowCopy.activityRecorded.text(english: english),
          systemImage: "checkmark.circle.fill"
        ).font(BodyFlowTypography.headline)
        Text(verbatim: FlowCopy.workout(saved.activity.workoutType, english: english))
        Text(verbatim: "\(saved.activity.durationMin) min")
        // This is a factual estimate on the receipt, independent of guidance
        // and the food budget. A missing estimate has no numerical value.
        if compact, let energy = saved.activity.estimatedKcal {
          Text(FlowCopy.estimatedExpenditure(energy, english: english))
        } else if saved.activity.estimatedKcal == nil {
          Text(FlowCopy.expenditureUnavailable.text(english: english))
        }
        if let day = FlowCopy.day(saved.registration.localDate, english: english) {
          Text(verbatim: day)
        }
      }
      if let feedback = row.feedback {
        ConversationFeedbackPresentationView(feedback: feedback)
      }
    }.padding(BodyFlowSpacing.md)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(BodyFlowColor.color(.backgroundSecondary), in: RoundedRectangle(cornerRadius: 20))
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("conversation.neutral.saved.\(row.id.uuidString.lowercased())")
  }
}

/// The waiting line of the current send: what is happening now, then a
/// patience line at 8 s and 30 s. Presentation only.
struct FlowSendStageBubble: View {
  let model: FlowNeutralIntakeModel
  let english: Bool
  let fallback: String

  var body: some View {
    if let stage = model.sendStage, let start = model.sendStartedAt {
      TimelineView(.periodic(from: .now, by: 1)) { _ in
        FlowWaitingBubble(
          label: FlowCopy.sendStage(stage, elapsed: ContinuousClock.now - start, english: english))
      }
    } else {
      FlowWaitingBubble(label: fallback)
    }
  }
}
