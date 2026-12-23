import SwiftUI

/// What every row of one transcript needs from the screen. Built once per
/// render by `FlowConversationView`; the rows only read it.
@MainActor
struct FlowTranscriptContext {
  let model: FlowConversationModel
  let english: Bool
  let history: [String: ConversationJournalV3PageSnapshot.Entry]
  let completedMeals: FlowConversationJournalV3Presentation.CompletedMeals
  let journal: [String: ConversationJournalPageSnapshot.Entry]
  let threads: [String: ConversationThreadPageSnapshot.Entry]
  let neutral: FlowNeutralIntakeTranscriptContent?
  let earlierExpanded: Binding<Bool>
  var isLoadingEarlier = false
  var loadEarlier: @MainActor () -> Void = {}
  var retryConnection: @MainActor () -> Void = {}
  var discard: @MainActor (UUID, Bool) -> Void = { _, _ in }
  /// An empty-conversation suggestion was tapped.
  var suggest: (@MainActor (FlowCopy) -> Void)? = nil
}

/// Draws one row of the conversation (Entrega 3). Every action goes through
/// the model that already owns it; a row never sends or re-sends by itself.
@MainActor
struct FlowTranscriptRowView: View {
  let row: FlowTranscriptRow
  let context: FlowTranscriptContext
  private var model: FlowConversationModel { context.model }
  private var english: Bool { context.english }

  var body: some View {
    switch row {
    case .loadEarlier: loadEarlier
    case .earlierMessages:
      context.neutral?.earlierMessages(isExpanded: context.earlierExpanded)
    case .mealQuestionOrigins:
      FlowConversationMealQuestionOriginsContent(model: model)
    case .dailyOpening:
      if let opening = model.dailyOpening {
        FlowConversationBubble {
          Text(verbatim: opening.text).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("conversation.daily-opening")
      }
    case .history(let eventID, let extras):
      if let entry = context.history[eventID] { historyRow(entry, extras: extras) }
    case .journal(let eventID):
      if let entry = context.journal[eventID] { journalEntry(entry) }
    case .thread(let eventID):
      if let entry = context.threads[eventID] { threadRow(entry) }
    case .historyRecovery:
      FlowConversationHistoryRecoveryContent(model: model, english: english)
    case .saved(let id):
      if let saved = model.savedRows.first(where: { $0.id == id }) { savedCard(saved) }
    case .neutral(let neutralRow):
      if let neutral = context.neutral {
        neutral.row(neutralRow, earlierExpanded: context.earlierExpanded)
          // During a session check the last rows stay on screen without actions.
          .disabled(neutral.model.isFrozen)
      }
    case .pending(let id):
      if let pending = model.pendingRows.first(where: { $0.id == id }) { pendingRow(pending) }
    case .held(let id):
      if let held = model.heldRows.first(where: { $0.commandID == id }) { heldRow(held) }
    case .queuedOffline:
      Text(FlowCopy.storedOfflineNeedsConnection.text(english: english))
        .accessibilityIdentifier("conversation.queued-offline")
    case .proteinAchievement(let date):
      FlowProteinAchievementView(english: english, localDate: date)
    case .replyStatus: replyStatus
    case .linkedMeal:
      if let row = model.unpublishedLinkedMeal {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
          FlowRegistrationStatusLabel(
            title: FlowCopy.mealRecorded.text(english: english), tone: .saved(.energy))
          linkedCard(row)
        }
      }
    case .nextQuestion: nextQuestion
    case .editorStatus: editorStatus
    case .terminalQuestion: terminalQuestion
    case .working:
      FlowWaitingBubble(
        label: model.mediaPhase == .uploading
          ? FlowCopy.stageSending.text(english: english)
          : FlowCopy.stageAnalyzing.text(english: english))
    case .failure: failure
    case .empty: FlowConversationEmptyView(english: english, suggest: context.suggest)
    }
  }

  // MARK: Rows

  @ViewBuilder private var loadEarlier: some View {
    VStack(spacing: BodyFlowSpacing.xs) {
      Button(FlowCopy.loadEarlierMessages.text(english: english), action: context.loadEarlier)
        .buttonStyle(BodyFlowButtonStyle(role: .secondary, isCompact: true))
        .disabled(model.isLoadingHistory || model.isLoadingUnifiedHistory)
        .accessibilityIdentifier("conversation.load-earlier")
      if context.isLoadingEarlier {
        FlowWaitingBubble(
          label: FlowCopy.loadingEarlierMessages.text(english: english),
          identifier: "conversation.earlier-loading")
      }
    }
    .frame(maxWidth: .infinity)
  }

  private func historyRow(
    _ entry: ConversationJournalV3PageSnapshot.Entry, extras: [String]
  ) -> some View {
    let feedback = model.unifiedHistory.feedback(for: entry)
    let review = feedback.map { FlowFeedbackPreview($0.presentation, english: english).pending != nil } ?? false
    let commandID = model.unifiedMealDetailsCommandID(eventID: entry.eventID)
    let group = commandID.flatMap { model.currentGroup(commandID: $0) }
    let pending = entry.kind == .intake
      ? context.neutral?.pendingRowInHistory(intakeID: entry.intakeID) : nil
    return VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
      FlowConversationJournalV3Content(
        entry: entry, feedback: feedback, english: english,
        media: model.neutralIntake?.mediaPreview(for: entry.intakeID),
        photoReview: group?.photoReview, group: group,
        showsOutcome: context.completedMeals.showsOutcome(for: entry) && pending == nil,
        answerQuestion: answerAction(for: entry))
      .background {
        if let sessionMeal = sessionMealCommandID(intakeID: entry.intakeID) {
          FlowConversationAddOrCorrectLoader(model: model, commandID: sessionMeal)
        }
      }
      if let pending, let neutral = context.neutral { neutral.pendingRow(pending) }
      // C4: once the history shows the message, the question moves with it.
      if let sessionMeal = sessionMealCommandID(intakeID: entry.intakeID) {
        FlowConversationAddOrCorrectContent(model: model, commandID: sessionMeal)
      }
      // W10: the other workouts of the same message, without its words again.
      ForEach(extras, id: \.self) { extraID in
        if let extra = context.history[extraID] {
          FlowConversationJournalV3Content(
            entry: extra, feedback: model.unifiedHistory.feedback(for: extra), english: english,
            showsSource: false)
        }
      }
      if let commandID {
        FlowConversationMealControlsContent(
          model: model, commandID: commandID, needsPhotoReview: review)
      }
    }
  }

  /// The meal registered by a message of this session (C4 asks only there).
  private func sessionMealCommandID(intakeID: UUID?) -> UUID? {
    guard let intakeID else { return nil }
    return model.neutralIntake?.savedRows.first { row in
      guard row.id == intakeID, case .meal = row.acknowledgement else { return false }
      return true
    }?.childID
  }

  private func answerAction(for entry: ConversationJournalV3PageSnapshot.Entry) -> (() -> Void)? {
    guard entry.kind == .intake, entry.question != nil, let id = entry.intakeID,
      model.canReadNeutralMealQuestion(intakeID: id)
    else { return nil }
    return { Task { await model.beginNeutralMealReply(intakeID: id) } }
  }

  private func threadRow(_ entry: ConversationThreadPageSnapshot.Entry) -> some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
      if let row = model.threadOriginalSavedRow(eventID: entry.eventID) {
        savedCard(row)
        if model.hasLocalUnresolved(commandID: row.id) {
          Button(FlowCopy.checkRecord.text(english: english)) {
            Task { await model.reconcile(commandID: row.id) }
          }.disabled(model.isWorking)
        }
      } else if let parent = model.threadDescriptor(entry.threadID) {
        FlowConversationThreadEventView(
          entry: entry, parent: parent,
          observedQuestion: model.observedThreadQuestion(eventID: entry.eventID),
          feedback: model.linkedMealRow(eventID: entry.eventID) == nil
            ? model.threadFeedback(eventID: entry.eventID) : nil, english: english,
          linkedRepliesAvailable: model.mealReplies != nil, linkedMealsAvailable: true)
        if let row = model.linkedMealRow(eventID: entry.eventID) { linkedCard(row) }
        if model.observedThreadQuestion(eventID: entry.eventID) != nil,
          model.canAnswerLinkedQuestion(parentID: entry.threadID)
        {
          Button(FlowCopy.answerFlow.text(english: english)) {
            model.beginLinkedReply(parentID: entry.threadID)
          }
          .accessibilityIdentifier("conversation.reply.history-question")
        }
      }
    }
  }

  private func pendingRow(_ row: FlowConversationPendingRow) -> some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
      source(row.command.source)
      VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
        Text(pendingText(row)).font(BodyFlowTypography.body)
        if row.state == .queued && row.hold == nil {
          Button(FlowCopy.sendMessage.text(english: english)) {
            Task { await model.sendQueued(commandID: row.id) }
          }
        } else if row.hold != .notRecorded && row.hold != .reset && row.hold != .staleEpoch
          && row.hold != .serverChanged
        {
          Button(FlowCopy.checkIfRecorded.text(english: english)) {
            Task { await model.reconcile(commandID: row.id) }
          }
          if model.canResubmit(commandID: row.id) {
            Button(FlowCopy.resendSameMessage.text(english: english)) {
              Task { await model.resubmit(commandID: row.id) }
            }
          }
        }
        if row.state == .queued {
          Button(FlowCopy.discard.text(english: english), role: .destructive) {
            context.discard(row.id, false)
          }
        }
      }
      .disabled(model.isWorking)
      .padding(BodyFlowSpacing.md)
      .accessibilityIdentifier("conversation.pending.\(row.id.uuidString.lowercased())")
    }
  }

  private func heldRow(_ held: ConversationOutboxViewSnapshot.Held) -> some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      Text(FlowCopy.messageNeedsAttention.text(english: english))
      if held.canDiscardUnsent {
        Button(FlowCopy.discardUnsentMessage.text(english: english), role: .destructive) {
          context.discard(held.commandID, false)
        }
      }
    }
    .accessibilityIdentifier("conversation.held")
  }

  @ViewBuilder private var replyStatus: some View {
    if let replies = model.mealReplies {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
        if replies.pendingIntent != nil {
          Button(FlowCopy.reviewPendingAnswer.text(english: english)) {
            replies.presentOriginalIntent()
          }
          .accessibilityIdentifier("conversation.reply.review-original")
        }
        ForEach(
          replies.pendingEntries.filter { $0.intent.replyID != replies.pendingIntent?.replyID },
          id: \.intent.replyID
        ) { entry in
          Button(FlowCopy.reviewAnotherPendingAnswer.text(english: english)) {
            try? replies.presentPending(replyID: entry.intent.replyID)
          }
          .disabled(replies.isWorking || replies.pendingIntent != nil)
          .accessibilityIdentifier("conversation.reply.restore")
        }
        if replies.heldCount > 0 {
          Text(FlowCopy.answerHeld.text(english: english))
            .foregroundStyle(BodyFlowColor.secondaryText)
        }
        FlowConversationMealReplyHeldActions(model: replies, english: english)
      }
    }
  }

  @ViewBuilder private var nextQuestion: some View {
    if let replies = model.mealReplies, let question = replies.nextQuestion {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
        FlowConversationBubble {
          Text(verbatim: FlowConversationThreadEventPresentation.question(question, english: english))
        }
        Button(FlowCopy.answerFlow.text(english: english)) {
          try? replies.beginNextQuestion()
        }
        .buttonStyle(BodyFlowButtonStyle(role: .primary, isCompact: true))
        .disabled(!replies.canBegin)
        .accessibilityIdentifier("conversation.reply.next-question")
      }
    }
  }

  @ViewBuilder private var editorStatus: some View {
    if let editor = model.mealEditor {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
        if editor.hasPreparedIntent {
          Button(FlowCopy.reviewPendingChange.text(english: english)) {
            editor.presentOriginalIntent()
          }.accessibilityIdentifier("conversation.edit.resume")
        }
        ForEach(
          editor.pendingEntries.filter {
            $0.id != editor.pendingOperation.map { .init(operation: $0) }
          }, id: \.id
        ) { entry in
          Button(FlowCopy.reviewAnotherPendingChange.text(english: english)) {
            try? editor.presentPending(id: entry.id)
          }.disabled(editor.isWorking || editor.hasPreparedIntent).accessibilityIdentifier(
            "conversation.edit.restore")
        }
        if editor.heldCount > 0 {
          Text(FlowCopy.changeHeld.text(english: english))
            .foregroundStyle(BodyFlowColor.secondaryText)
        }
        if let result = editor.lastSaved {
          Label(editNotice(result.receipt.kind), systemImage: "checkmark.circle.fill")
            .accessibilityIdentifier("conversation.edit.saved")
        }
        if editor.historicalNotice != nil {
          Label(
            FlowCopy.earlierChangeFound.text(english: english),
            systemImage: "clock.arrow.circlepath"
          )
          .accessibilityIdentifier("conversation.edit.historical-notice")
        }
      }
    }
  }

  @ViewBuilder private var terminalQuestion: some View {
    if let question = model.terminalQuestion {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
        Text(
          question.observedQuestion.map {
            FlowConversationThreadEventPresentation.question($0, english: english)
          } ?? questionText(question.reason)
        ).font(BodyFlowTypography.headline)
        let canAnswerQuestion = model.canAnswerLinkedQuestion(parentID: question.commandID)
        if !canAnswerQuestion && (model.mealReplies == nil || question.observedQuestion == nil) {
          Text(FlowCopy.cannotAnswerHereYet.text(english: english))
        }
        BodyFlowActionGroup {
          if canAnswerQuestion {
            Button(FlowCopy.answerFlow.text(english: english)) {
              model.beginLinkedReply(parentID: question.commandID)
            }
            .buttonStyle(BodyFlowButtonStyle(role: .primary))
            .accessibilityIdentifier("conversation.reply.answer-question")
          }
          Button(FlowCopy.writeAnotherMessage.text(english: english)) {
            model.beginIndependentReport()
          }
          .buttonStyle(BodyFlowButtonStyle(role: canAnswerQuestion ? .secondary : .primary))
        }
      }
      .padding(BodyFlowSpacing.md)
      .accessibilityIdentifier("conversation.terminal-question")
    }
  }

  @ViewBuilder private var failure: some View {
    if let failure = model.failure {
      VStack(alignment: .trailing, spacing: BodyFlowSpacing.xs) {
        Label {
          Text(failureText(failure))
        } icon: {
          Image(systemName: "exclamationmark.circle.fill")
            .foregroundStyle(BodyFlowColor.color(.feedbackWarning))
        }
        .font(BodyFlowTypography.supporting)
        .foregroundStyle(BodyFlowColor.secondaryText)
        .accessibilityIdentifier("conversation.failure")
        if model.acceptedIdentity == nil && (failure == .offline || failure == .unavailable) {
          Button(FlowCopy.tryAgain.text(english: english), action: context.retryConnection)
            .buttonStyle(BodyFlowButtonStyle(role: .secondary, isCompact: true))
            .disabled(model.isRefreshing)
            .accessibilityIdentifier("conversation.connection.retry")
        }
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
  }

  // MARK: Cards

  private func linkedCard(_ row: FlowConversationLinkedMealRow) -> some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      if let scope = model.feedbackPresentationScope {
        FlowConversationLinkedMealResponseView(
          row: row, group: model.currentGroup(commandID: row.id), scope: scope,
          editing: model.mealEditActions(commandID: row.id)
        ) { Task { await model.loadCurrentGroup(commandID: row.id) } }
        .padding(BodyFlowSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          BodyFlowColor.color(.surfaceElevated),
          in: RoundedRectangle(cornerRadius: BodyFlowRadius.card, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conversation.linked-meal.\(row.id.uuidString.lowercased())")
        .task(id: model.knownEditRevision(commandID: row.id)) {
          await model.loadCurrentGroup(commandID: row.id)
        }
      }
    }
  }

  private func savedCard(_ row: FlowConversationSavedRow) -> some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      if let scope = model.feedbackPresentationScope {
        source(row.command.source)
        FlowConversationSavedMealResponseView(
          row: row, group: model.currentGroup(commandID: row.id), scope: scope,
          editing: model.mealEditActions(commandID: row.id)
        ) {
          Task { await model.loadCurrentGroup(commandID: row.id) }
        }
        .padding(BodyFlowSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          BodyFlowColor.color(.surfaceElevated),
          in: RoundedRectangle(cornerRadius: BodyFlowRadius.card, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conversation.saved.\(row.id.uuidString.lowercased())")
        .task(id: model.knownEditRevision(commandID: row.id)) {
          await model.loadCurrentGroup(commandID: row.id)
        }
      }
    }
  }

  @ViewBuilder private func journalEntry(_ entry: ConversationJournalPageSnapshot.Entry)
    -> some View
  {
    switch entry {
    case .command(let value):
      if let row = model.journalSavedRow(value) {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
          savedCard(row)
          if model.hasLocalUnresolved(commandID: row.id) {
            Button(FlowCopy.checkRecord.text(english: english)) {
              Task { await model.reconcile(commandID: row.id) }
            }
            .disabled(model.isWorking)
          }
        }
      } else if case .state(let state) = value.result {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
          source(value.originalCommand.source)
          VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
            if state.status == .notRecorded {
              FlowRegistrationStatusLabel(
                title: FlowCopy.mealNotRecorded.text(english: english), tone: .attention)
              Text(questionText(state.reason))
              Text(FlowCopy.savedCannotAnswerYet.text(english: english))
            } else {
              FlowRegistrationStatusLabel(
                title: FlowCopy.awaitingConfirmation.text(english: english), tone: .waiting)
              if model.hasLocalUnresolved(commandID: value.originalCommand.commandID) {
                Button(FlowCopy.checkIfRecorded.text(english: english)) {
                  Task { await model.reconcile(commandID: value.originalCommand.commandID) }
                }
              }
            }
          }
          .padding(BodyFlowSpacing.md)
          .accessibilityIdentifier("conversation.journal.decision")
        }
      }
    case .mediaIntake(let value):
      VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
        source(value.origin.source)
        Text(FlowCopy.messageWithAttachment.text(english: english))
          .font(BodyFlowTypography.caption)
      }
      // Historical origin is deliberately not a client command or local ACK.
      // The V3 conversation reads current facts through its scoped ports.
    case .edit(let value):
      Label(editNotice(value.result.receipt.kind), systemImage: "clock.arrow.circlepath")
        .font(BodyFlowTypography.caption).foregroundStyle(BodyFlowColor.secondaryText)
        .accessibilityIdentifier("conversation.journal.edit")
    }
  }

  // MARK: Words

  private func editNotice(_ kind: ConversationMealEditEffectSnapshot.Kind) -> String {
    switch kind {
    case .saved: FlowCopy.editSaved.text(english: english)
    case .saveUndone: FlowCopy.editUndone.text(english: english)
    case .registrationUndone: FlowCopy.registrationUndone.text(english: english)
    case .placementSaved: FlowCopy.placementSaved.text(english: english)
    case .placementUndone: FlowCopy.placementUndone.text(english: english)
    case .itemRemoved: FlowCopy.itemRemoved.text(english: english)
    case .itemRemoveUndone: FlowCopy.itemRemoveUndone.text(english: english)
    }
  }
  private func questionText(_ reason: String?) -> String {
    switch reason {
    case "missing_quantity": FlowCopy.questionQuantity.text(english: english)
    case "meal_type_required": FlowCopy.questionMealType.text(english: english)
    case "nutrition_label_confirmation_required": FlowCopy.questionLabel.text(english: english)
    default: FlowCopy.questionGeneric.text(english: english)
    }
  }
  private func source(_ source: ConversationMealCommand.Source) -> some View {
    FlowConversationBubble(outgoing: true) {
      switch source {
      case .text(let text): Text(verbatim: text)
      case .media(_, let caption):
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
          Label(FlowCopy.mealAttachment.text(english: english), systemImage: "paperclip")
          if let caption { Text(verbatim: caption) }
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("conversation.original-source")
  }
  private func pendingText(_ row: FlowConversationPendingRow) -> String {
    if row.hold == .notRecorded { return FlowCopy.pendingNotRecorded.text(english: english) }
    if row.hold == .reset || row.hold == .staleEpoch || row.hold == .serverChanged {
      return FlowCopy.pendingKept.text(english: english)
    }
    return row.state == .queued
      ? FlowCopy.storedNotSentYet.text(english: english)
      : FlowCopy.notConfirmedYet.text(english: english)
  }
  private func failureText(_ failure: FlowConversationFailure) -> String {
    switch failure {
    case .offline: FlowCopy.failureOffline.text(english: english)
    case .storage:
      model.pendingDraftID != nil
        ? FlowCopy.failureStorageDraft.text(english: english)
        : FlowCopy.failureStorageUpdate.text(english: english)
    case .invalidInput: FlowCopy.failureInvalidMessage.text(english: english)
    case .reconciliationRequired: FlowCopy.failureCheckBeforeRetry.text(english: english)
    case .rateLimited: FlowCopy.failureWaitBeforeSending.text(english: english)
    case .changed: FlowCopy.failureSessionChanged.text(english: english)
    case .unavailable: FlowCopy.failureUnavailable.text(english: english)
    }
  }
}

/// The achievement in the conversation: only when the server's
/// `protein_status.status` is `target_reached` for today.
struct FlowProteinAchievementView: View {
  let english: Bool
  let localDate: String

  var body: some View {
    HStack(spacing: BodyFlowSpacing.sm) {
      Image(systemName: "trophy.fill")
        .font(.system(size: 18, weight: .semibold))
        .foregroundStyle(BodyFlowColor.color(.onAchievement))
        .frame(width: 36, height: 36)
        .background(BodyFlowColor.color(.achievement), in: Circle())
        .accessibilityHidden(true)
      Text(FlowCopy.proteinTargetReached.text(english: english))
        .font(BodyFlowTypography.headline)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(BodyFlowSpacing.md)
    .background(
      BodyFlowColor.color(.achievement).opacity(0.16),
      in: RoundedRectangle(cornerRadius: BodyFlowRadius.card, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: BodyFlowRadius.card, style: .continuous)
        .stroke(BodyFlowColor.color(.achievement), lineWidth: 1))
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("conversation.protein-achievement")
  }
}

/// Nothing said yet: an invitation and a few things to try. A suggestion
/// only fills the composer (or opens the camera); it never sends by itself.
struct FlowConversationEmptyView: View {
  let english: Bool
  let suggest: (@MainActor (FlowCopy) -> Void)?

  static let suggestions: [FlowCopy] = [
    .suggestionMeal, .suggestionWorkout, .suggestionPhoto, .suggestionQuestion,
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
      FlowConversationBubble {
        Text(FlowCopy.emptyInvitation.text(english: english))
          .fixedSize(horizontal: false, vertical: true)
      }
      if let suggest {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
          Text(FlowCopy.emptyTry.text(english: english))
            .font(BodyFlowTypography.caption)
            .foregroundStyle(BodyFlowColor.secondaryText)
          ForEach(Self.suggestions, id: \.self) { suggestion in
            Button {
              suggest(suggestion)
            } label: {
              Label(
                suggestion.text(english: english),
                systemImage: suggestion == .suggestionPhoto ? "camera" : "text.bubble")
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(BodyFlowButtonStyle(role: .secondary, isCompact: true))
            .accessibilityIdentifier("conversation.empty.suggestion")
          }
        }
        .padding(.leading, FlowConversationBubble<EmptyView>.avatarDiameter + BodyFlowSpacing.xs)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("conversation.empty")
  }
}
