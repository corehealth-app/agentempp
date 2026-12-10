import SwiftUI

/// The scoped root installs this view only for the configured conversation lane.
/// Every saved card comes from the controller's factual acknowledgement;
/// historical clinical sections are the bound server-rendered presentation.
@MainActor
struct FlowConversationView: View {
  let model: FlowConversationModel
  var capture: FlowConversationCaptureCapability? = nil
  var mealReminder: FlowMealReminderModel? = nil
  @State private var capturePresentation: FlowConversationCapturePresentation?
  @Environment(\.locale) private var locale
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.bodyFlowReduceMotion) private var reduceMotion
  @State private var keyboardClearance: CGFloat = 0
  @State private var composerFocused = false
  @State private var discardID: UUID?
  @State private var discardIsPrepared = false
  @State private var transcriptPositioning = FlowTranscriptPositioning()
  @State private var transcriptScrollPosition = ScrollPosition(idType: String.self, edge: .bottom)
  @State private var visibleTranscriptAnchor: String?
  @State private var isOpeningConversation = true
  @State private var isTranscriptVisible = false
  @State private var isLoadingEarlierHistory = false
  @State private var earlierMessagesExpanded = false
  @State private var linkedRecordingCaption: String?
  private var language: SupportedAppLanguage { BodyFlowPresentationLanguage.resolve(locale) }
  private var english: Bool { language == .englishUnitedStates }

  var body: some View {
    GeometryReader { geometry in
      ZStack {
        FlowKeyboardClearanceObserver(owner: ObjectIdentifier(model)) { keyboardClearance = $0 }
          .frame(width: geometry.size.width, height: geometry.size.height)
          .allowsHitTesting(false).accessibilityHidden(true)
        VStack(spacing: 0) {
          transcript
          Divider()
          FlowComposerViewport(
            viewportHeight: geometry.size.height, keyboardClearance: keyboardClearance
          ) {
            if let reply = model.mealReplies?.presentation {
              VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
                HStack {
                  Button(FlowCopy.backToConversation.text(english: english)) {
                    reply.model.dismiss()
                  }
                  .accessibilityIdentifier("conversation.reply.close")
                  Spacer()
                  linkedVoiceControls(for: .mealReply(reply.id))
                }
                FlowConversationMealReplyContent(model: reply.model, inline: true)
                  .disabled(model.linkedVoiceInProgress || linkedRecordingCaption != nil)
              }
              .padding(BodyFlowSpacing.md)
              .id(reply.id)
            } else if let reply = model.mealReplies, reply.needsQuestionRevalidation {
              questionRevalidation(reply)
            } else if let editor = model.mealEditor, editor.isPhotoAnswerForm,
              let presentation = editor.presentation
            {
              VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
                HStack {
                  Button(FlowCopy.backToConversation.text(english: english)) {
                    editor.dismiss()
                  }
                  Spacer()
                  linkedVoiceControls(for: .photoReview(presentation.id))
                }
                if editor.photoVoiceNeedsQuantity,
                  editor.quantityText(language: language).isEmpty
                {
                  Text(FlowCopy.howMuchDidYouHave.text(english: english))
                }
                FlowConversationMealEditorContent(model: editor)
                  .disabled(model.linkedVoiceInProgress || linkedRecordingCaption != nil)
              }
              .padding(BodyFlowSpacing.md)
              .id(presentation.id)
            } else {
              FlowConversationComposerContent(
                model: model, capture: capture, captureAction: openCapture,
                focusChanged: { focused in
                  composerFocused = focused
                  if !focused { transcriptPositioning.finishPreservingDraftPosition() }
                }
              ) { id, prepared in
                discardIsPrepared = prepared
                discardID = id
              }
            }
          }
        }
        .padding(.bottom, keyboardClearance)
      }
      .frame(width: geometry.size.width, height: geometry.size.height)
    }
    .background(BodyFlowColor.color(.backgroundPrimary))
    .navigationTitle("Flow")
    .navigationBarTitleDisplayMode(.inline)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("screen.flow-conversation")
    .sheet(item: $capturePresentation) { presentation in
      if let capture {
        FlowConversationCaptureView(capability: capture, presentation: presentation, model: model)
      }
    }
    .sheet(
      item: Binding(
        get: { model.mealEditor?.isPhotoAnswerForm == true ? nil : model.mealEditor?.presentation },
        set: { if $0 == nil && model.mealEditor?.isPhotoAnswerForm != true { model.mealEditor?.dismiss() } }
      )
    ) { presentation in FlowConversationMealEditorView(model: presentation.model) }
    .onAppear { isTranscriptVisible = true }
    .task {
      await model.resumeConversationView()
      guard !Task.isCancelled else { return }
      isOpeningConversation = false
    }
    .task(id: mealReminder?.id) { await mealReminder?.refresh() }
    .onChange(of: mealReminder?.id, initial: true) { _, id in
      guard id != nil else { return }
      transcriptPositioning.followLatest()
      scrollTranscript(to: FlowTranscriptPositioning.latestAnchor)
    }
    .onChange(of: mealReminder?.answerMeal) { previous, answer in
      if let previous, answer == nil, model.neutralIntake?.mealTypeHint == previous {
        model.neutralIntake?.mealTypeHint = nil
      }
    }
    .onChange(of: model.savedEffectRevision) {
      guard mealReminder?.isAnswering == true || mealReminder?.reminder?.isActivity == true else { return }
      Task { await mealReminder?.refresh() }
    }
    .onDisappear {
      transcriptPositioning.transcriptDidDisappear(
        visibleAnchor: currentTranscriptAnchor)
      isTranscriptVisible = false
      model.pauseReadsForDisappear()
    }
    .onChange(of: model.isWorking) { _, busy in if !busy { Task { await model.loadHistory() } } }
    .onChange(of: model.neutralIntake?.historyRefreshID) { _, completedWork in
      if completedWork != nil { Task { await model.loadHistory() } }
    }
    .onChange(of: model.mealEditor?.isWorking) { _, busy in
      if busy == false { Task { await model.loadHistory() } }
    }
    .onChange(of: model.mealReplies?.isWorking) { _, busy in
      if busy == false { Task { await model.loadHistory() } }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { Task { await refreshPreservingPosition() } }
      if phase == .background { model.neutralIntake?.clearMediaPreview() }
    }
    .alert(
      FlowCopy.discardUnsentTitle.text(english: english),
      isPresented: Binding(
        get: { discardID != nil },
        set: {
          if !$0 {
            discardID = nil
            discardIsPrepared = false
          }
        })
    ) {
      Button(FlowCopy.discard.text(english: english), role: .destructive) {
        if let id = discardID {
          let prepared = discardIsPrepared
          discardID = nil
          discardIsPrepared = false
          Task {
            if prepared {
              await model.discardPreparedIntent(commandID: id)
            } else {
              await model.discardUnsent(commandID: id)
            }
          }
        }
      }
      Button(FlowCopy.cancel.text(english: english), role: .cancel) {
        discardID = nil
        discardIsPrepared = false
      }
    } message: {
      Text(
        FlowCopy.discardUnsentExplanation.text(english: english))
    }
  }

  private func questionRevalidation(_ reply: FlowConversationMealReplyModel) -> some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      if reply.failure == .changed {
        Text(FlowCopy.questionChanged.text(english: english))
      } else if reply.failure != nil || model.failure != nil {
        Button(FlowCopy.retryOpenQuestion.text(english: english)) {
          Task { await model.refreshConversation() }
        }
        .disabled(model.isRefreshing)
      } else {
        ProgressView(FlowCopy.openingQuestion.text(english: english))
      }
      Button(FlowCopy.backToConversation.text(english: english)) {
        reply.dismiss()
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(BodyFlowSpacing.md)
    .accessibilityIdentifier("conversation.reply.revalidate")
  }

  @ViewBuilder private func linkedVoiceControls(for destination: FlowVoiceCaptureTarget.Destination)
    -> some View
  {
    if let capture {
      if let linkedRecordingCaption {
        Text(linkedRecordingCaption).monospacedDigit()
      } else if model.linkedVoiceInProgress {
        ProgressView()
          .accessibilityLabel(FlowCopy.listeningToAnswer.text(english: english))
      }
      FlowChatVoiceButton(
        stager: capture.stager, english: english, recordingCaption: $linkedRecordingCaption,
        dismissKeyboard: {
          UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil)
        },
        availableTarget: { model.linkedVoiceInProgress ? nil : linkedVoiceTarget(for: destination) },
        retainedTarget: { linkedVoiceTarget(for: destination) },
        accessibilityID: "conversation.linked.record-audio"
      ) { staged, target in
        try await model.submitLinkedVoice(staged, target: target, language: language)
      }
    }
  }

  private func linkedVoiceTarget(for destination: FlowVoiceCaptureTarget.Destination)
    -> FlowVoiceCaptureTarget?
  {
    guard let target = model.linkedVoiceTarget, target.destination == destination else { return nil }
    return target
  }

  private var transcript: some View {
    transcriptScrollView
      .scrollPosition($transcriptScrollPosition, anchor: .top)
      .transaction { transaction in
        // Keep a settled offset during composer updates. A history load may
        // insert rows above it and must still use the identity in ScrollPosition.
        if transcriptPositioning.preservesReadingOffset(historyLoading: isHistoryLoading) {
          transaction.scrollContentOffsetAdjustmentBehavior = .disabled
        }
      }
      .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.01) { ids in
        visibleTranscriptAnchor = ids.first
      }
      .onScrollGeometryChange(for: FlowTranscriptPositioning.Viewport.self) { geometry in
        let insets = geometry.contentInsets
        let height = geometry.containerSize.height
        let contentHeight = geometry.contentSize.height
        return .init(
          height: height, contentHeight: contentHeight,
          offset: geometry.contentOffset.y + insets.top,
          maximumOffset: max(0, contentHeight + insets.top + insets.bottom - height))
      } action: { before, after in
        guard isTranscriptVisible,
          let position = transcriptPositioning.positionAfterViewportChange(
            from: before, to: after, composerFocused: composerFocused,
            historyLoading: isHistoryLoading)
        else { return }
        switch position {
        case .latest: transcriptScrollPosition.scrollTo(edge: .bottom)
        case .offset(let offset): transcriptScrollPosition.scrollTo(y: offset)
        }
      }
      .onScrollPhaseChange { previous, phase, context in
        guard isTranscriptVisible else { return }
        if phase == .interacting
          || (previous == .idle && phase == .decelerating && transcriptScrollPosition.isPositionedByUser)
        {
          transcriptPositioning.userScrolled()
        }
        if phase == .idle {
          let geometry = context.geometry
          let remaining = geometry.contentSize.height - geometry.visibleRect.maxY
          if transcriptPositioning.userScrollSettled(atLatest: remaining <= 12) {
            transcriptScrollPosition.scrollTo(edge: .bottom)
          }
        }
      }
      .overlay(alignment: .bottomTrailing) {
        if transcriptPositioning.hasNewMessage {
          Button {
            transcriptPositioning.followLatest()
            scrollTranscript(to: FlowTranscriptPositioning.latestAnchor)
          } label: {
            Label(FlowCopy.newMessage.text(english: english), systemImage: "arrow.down")
          }
          .buttonStyle(BodyFlowButtonStyle(role: .primary, isCompact: true))
          .padding(BodyFlowSpacing.md)
          .accessibilityIdentifier("conversation.jump-to-latest")
        }
      }
      .onChange(of: transcriptPositionObservation, initial: true) { _, observation in
        guard let anchor = transcriptPositioning.observe(observation, visibleAnchor: currentTranscriptAnchor)
        else { return }
        scrollTranscript(to: anchor)
      }
  }

  private var currentTranscriptAnchor: String? {
    transcriptScrollPosition.viewID(type: String.self) ?? visibleTranscriptAnchor
  }

  private func scrollTranscript(to anchor: String) {
    transcriptPositioning.finishPreservingDraftPosition()
    if anchor == FlowTranscriptPositioning.latestAnchor {
      transcriptScrollPosition.scrollTo(edge: .bottom)
    } else {
      transcriptScrollPosition.scrollTo(id: anchor, anchor: .top)
    }
  }

  private func refreshPreservingPosition() async {
    guard !model.isRefreshing else { return }
    transcriptPositioning.prepareForAuthorityRefresh(
      transcriptPositionObservation,
      visibleAnchor: currentTranscriptAnchor)
    await model.refreshConversation()
  }

  private var isHistoryLoading: Bool {
    isOpeningConversation || model.isRefreshing || model.isLoadingUnifiedHistory || model.isLoadingHistory
  }

  private var showsOpeningSkeleton: Bool {
    isHistoryLoading && model.unifiedRows.isEmpty && model.journalRows.isEmpty
      && model.threadRows.isEmpty
      && model.failure == nil && model.neutralIntake?.respondingIntakeID == nil
  }

  private var oldestVisibleHistoryAt: String? {
    model.hasMoreHistory ? model.unifiedRows.last?.at : nil
  }

  private func dailyOpeningBubble(_ opening: FlowDailyOpening) -> some View {
    FlowChatBubble {
      Text(verbatim: opening.text)
        .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("conversation.daily-opening")
  }

  private var transcriptScrollView: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
        Text(FlowCopy.assistantCaption.text(english: english))
          .font(BodyFlowTypography.caption)
          .foregroundStyle(BodyFlowColor.secondaryText)
          .frame(maxWidth: .infinity)
        if showsOpeningSkeleton {
          FlowHistorySkeleton(
            label: FlowCopy.openingConversation.text(english: english),
            identifier: "conversation.history-loading")
        } else {
          transcriptRows(english: english, earlierMessagesExpanded: $earlierMessagesExpanded)
        }
        if let mealReminder, mealReminder.id != nil {
          FlowMealReminderCard(
            model: mealReminder, english: english,
            canAnswer: model.neutralIntake?.isComposerLocked == false
              && model.neutralIntake?.isWorking == false
              && model.mealReplies?.presentation == nil,
            reply: {
              mealReminder.beginAnswer()
              model.neutralIntake?.mealTypeHint = mealReminder.answerMeal
            },
            dismiss: { mealReminder.dismiss() })
        }
      }
      .scrollTargetLayout()
      .padding(BodyFlowSpacing.md)
    }
    .defaultScrollAnchor(.bottom, for: .initialOffset)
    // The pending bubble, its reply, and the composer can resize the transcript
    // after a scroll request has already been applied.
    .defaultScrollAnchor(
      transcriptPositioning.shouldPinLayoutToLatest(
        positionedAtBottom: transcriptScrollPosition.edge == .bottom) ? .bottom : nil,
      for: .sizeChanges
    )
    .refreshable { await refreshPreservingPosition() }
    .scrollDismissesKeyboard(FlowConversationFeel.keyboardDismissal)
    // One success haptic and one burst per new registration, never on a read.
    .bodyFlowResultFeedback(FlowConversationFeel.result(revision:), trigger: model.registrationRevision)
    .bodyFlowCelebration(
      { revision in
        FlowConversationFeel.celebration(
          revision: revision, latest: model.neutralIntake?.savedRows.last?.acknowledgement)
      }, trigger: model.registrationRevision)
  }

  @ViewBuilder func transcriptRows(
    english: Bool, earlierMessagesExpanded: Binding<Bool> = .constant(false)
  ) -> some View {
    if let replies = model.mealReplies {
      if replies.pendingIntent != nil {
        Button(
          FlowCopy.reviewPendingAnswer.text(english: english)
        ) { replies.presentOriginalIntent() }
        .accessibilityIdentifier("conversation.reply.review-original")
      }
      ForEach(
        replies.pendingEntries.filter { $0.intent.replyID != replies.pendingIntent?.replyID },
        id: \.intent.replyID
      ) { entry in
        Button(FlowCopy.reviewAnotherPendingAnswer.text(english: english))
        { try? replies.presentPending(replyID: entry.intent.replyID) }
        .disabled(replies.isWorking || replies.pendingIntent != nil).accessibilityIdentifier(
          "conversation.reply.restore")
      }
      if replies.heldCount > 0 {
        Text(
          FlowCopy.answerHeld.text(english: english)
        )
        .foregroundStyle(BodyFlowColor.secondaryText)
      }
      FlowConversationMealReplyHeldActions(model: replies, english: english)
      if let row = model.unpublishedLinkedMeal {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
          Text(
            FlowCopy.mealRecorded.text(english: english)
          )
          .font(BodyFlowTypography.headline)
          linkedCard(row)
        }.id(
          FlowTranscriptPositioning.localAnchor(
            .reply(
              parent: row.reference.parentBinding.commandID, reply: row.reference.commandID)))
      }
      if let question = replies.nextQuestion, let delivered = replies.lastDelivered,
        model.terminalQuestion == nil
      {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
          Text(
            verbatim: FlowConversationThreadEventPresentation.question(
              question, english: english)
          )
          Button(FlowCopy.answerFlow.text(english: english)) {
            try? replies.beginNextQuestion()
          }
          .disabled(!replies.canBegin).accessibilityIdentifier(
            "conversation.reply.next-question")
        }
        .id(
          FlowTranscriptPositioning.localAnchor(
            .reply(
              parent: delivered.parentCommandID, reply: delivered.replyID)))
      }
    }
    if let editor = model.mealEditor {
      if editor.hasPreparedIntent {
        Button(
          FlowCopy.reviewPendingChange.text(english: english)
        ) {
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
        Text(
          FlowCopy.changeHeld.text(english: english)
        )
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
    if let question = model.terminalQuestion {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
        Text(
          question.observedQuestion.map {
            FlowConversationThreadEventPresentation.question($0, english: english)
          } ?? questionText(question.reason)
        ).font(BodyFlowTypography.headline)
        let canAnswerQuestion = model.canAnswerLinkedQuestion(parentID: question.commandID)
        if !canAnswerQuestion && (model.mealReplies == nil || question.observedQuestion == nil) {
          Text(
            FlowCopy.cannotAnswerHereYet.text(english: english)
          )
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
    if model.hasMoreHistory {
      Button(FlowCopy.loadEarlierMessages.text(english: english)) {
        Task {
          isLoadingEarlierHistory = true
          defer { isLoadingEarlierHistory = false }
          await model.loadHistory(reset: false)
        }
      }
      .disabled(model.isLoadingHistory || model.isLoadingUnifiedHistory)
      if isLoadingEarlierHistory {
        FlowWaitingBubble(
          label: FlowCopy.loadingEarlierMessages.text(english: english),
          identifier: "conversation.earlier-loading")
      }
    }
    let unifiedRows = model.unifiedRows
    let neutralTranscript = neutralTranscript(for: unifiedRows, english: english)
    neutralTranscript?.earlierMessages(isExpanded: earlierMessagesExpanded)
    if model.mealQuestionOrigins != nil {
      FlowConversationMealQuestionOriginsContent(model: model)
    }
    let completedMeals = FlowConversationJournalV3Presentation.CompletedMeals(entries: unifiedRows)
    let shownRows = Array(unifiedRows.reversed().filter {
      $0.kind != .replyResult || $0.status != .pending || $0.question != nil
    })
    // C5: the good morning opens today's part of the conversation, before
    // the first message of the day, or after the history when there is none.
    let opening = model.dailyOpening
    let openingAnchor = opening.flatMap { opening in
      shownRows.first { FlowDailyOpening.civilDate(rfc3339: $0.at) == opening.localDate }?.eventID
    }
    ForEach(shownRows, id: \.eventID) { entry in
      if let opening, entry.eventID == openingAnchor { dailyOpeningBubble(opening) }
      let feedback = model.unifiedHistory.feedback(for: entry)
      let review = feedback.map { FlowFeedbackPreview($0.presentation, english: english).pending != nil } ?? false
      let commandID = model.unifiedMealDetailsCommandID(eventID: entry.eventID)
      let pending = entry.kind == .intake
        ? neutralTranscript?.pendingRowInHistory(intakeID: entry.intakeID) : nil
      VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
        FlowConversationJournalV3Content(
          entry: entry, feedback: feedback, english: english,
          media: model.neutralIntake?.mediaPreview(for: entry.intakeID),
          photoReview: commandID.flatMap { model.currentGroup(commandID: $0)?.photoReview },
          showsOutcome: completedMeals.showsOutcome(for: entry) && pending == nil,
          answerQuestion: answerAction(for: entry))
        if let pending, let neutralTranscript { neutralTranscript.pendingRow(pending) }
        if let commandID {
          FlowConversationMealControlsContent(
            model: model, commandID: commandID, needsPhotoReview: review)
        }
      }.id(entry.eventID)
    }
    if let opening, openingAnchor == nil {
      dailyOpeningBubble(opening)
    }
    ForEach(Array(model.journalRows.reversed()), id: \.eventID) { entry in
      journalEntry(entry).id(entry.eventID)
    }
    ForEach(Array(model.threadRows.reversed()), id: \.eventID) { entry in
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
      }.id(entry.eventID)
    }
    FlowConversationHistoryRecoveryContent(model: model, english: english)
    ForEach(model.savedRows) { row in
      savedCard(row).id(FlowTranscriptPositioning.localAnchor(.command(row.id)))
    }
    neutralTranscript
    ForEach(model.pendingRows) { row in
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
            discardIsPrepared = false
            discardID = row.id
          }
        }
      }
      .disabled(model.isWorking)
      .padding(BodyFlowSpacing.md)
      .accessibilityIdentifier("conversation.pending.\(row.id.uuidString.lowercased())")
    }
    ForEach(model.heldRows, id: \.commandID) { held in
      VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
        Text(
          FlowCopy.messageNeedsAttention.text(english: english))
        if held.canDiscardUnsent {
          Button(
            FlowCopy.discardUnsentMessage.text(english: english),
            role: .destructive
          ) {
            discardIsPrepared = false
            discardID = held.commandID
          }
        }
      }
      .accessibilityIdentifier("conversation.held")
    }
    ForEach(model.queuedMetadata, id: \.self) { _ in
      Text(
        FlowCopy.storedOfflineNeedsConnection.text(english: english)
      )
      .accessibilityIdentifier("conversation.queued-offline")
    }
    if model.isWorking {
      FlowWaitingBubble(
        label: model.mediaPhase == .uploading
          ? (FlowCopy.stageSending.text(english: english))
          : FlowCopy.stageAnalyzing.text(english: english))
    }
    if let failure = model.failure {
      Text(failureText(failure)).foregroundStyle(BodyFlowColor.secondaryText)
        .accessibilityIdentifier("conversation.failure")
      if model.acceptedIdentity == nil && (failure == .offline || failure == .unavailable) {
        Button(FlowCopy.tryAgain.text(english: english)) {
          Task { await refreshPreservingPosition() }
        }
        .disabled(model.isRefreshing)
        .accessibilityIdentifier("conversation.connection.retry")
      }
    }
  }

  private func neutralTranscript(
    for history: [ConversationJournalV3PageSnapshot.Entry], english: Bool
  ) -> FlowNeutralIntakeTranscriptContent? {
    guard let neutral = model.neutralIntake else { return nil }
    let pendingEpochs: [UUID: UUID] = Dictionary(uniqueKeysWithValues: history.compactMap { entry in
      guard entry.kind == .intake, entry.status == .pending, entry.question == nil,
        entry.turnReply == nil, let id = entry.intakeID
      else { return nil }
      return (id, entry.originEpoch)
    })
    return FlowNeutralIntakeTranscriptContent(
      model: neutral, conversation: model,
      historicalMealIDs: Set(neutral.savedRows.filter { model.hasJournalChild($0.childID) }.map(\.childID)),
      historicalSavedIntakeIDs: model.unifiedSavedIntakeIDs,
      historicalOriginalIntakeIDs: Set(history.filter { $0.kind == .intake }.compactMap(\.intakeID)),
      historicalTerminalIntakeIDs: model.unifiedTerminalIntakeIDs,
      historicalQuestionIntakeIDs: Set(history.compactMap { entry in
        guard entry.kind == .intake, entry.question != nil, let id = entry.intakeID,
          model.hasLinkedNeutralMealQuestion(intakeID: id) || model.isMealQuestionClosed(intakeID: id)
        else { return nil }
        return id
      }),
      historicalPendingEpochs: pendingEpochs, oldestVisibleHistoryAt: oldestVisibleHistoryAt,
      includesEarlierMessages: false, presentationEnglish: english)
  }

  private func answerAction(for entry: ConversationJournalV3PageSnapshot.Entry) -> (() -> Void)? {
    guard entry.kind == .intake, entry.question != nil, let id = entry.intakeID,
      model.canReadNeutralMealQuestion(intakeID: id)
    else { return nil }
    return { Task { await model.beginNeutralMealReply(intakeID: id) } }
  }

  private var transcriptPositionObservation: FlowTranscriptPositioning.Observation {
    let history = FlowTranscriptPositioning.historicalAnchors(
      unified: model.unifiedRows, journal: model.journalRows, threads: model.threadRows)
    let olderHistory = oldestVisibleHistoryAt
    let terminalIDs = model.neutralIntake?.terminalRows.compactMap {
      FlowTranscriptPositioning.canAppendTerminal(
        admittedAt: $0.response.intake?.admittedAt, oldestVisibleAt: olderHistory) ? $0.id : nil
    } ?? []
    var results = ((model.neutralIntake?.savedRows.map(\.id) ?? []) + terminalIDs)
      .map(FlowTranscriptPositioning.ResultID.intake)
    results += model.acknowledgedMealCommandIDs.map(FlowTranscriptPositioning.ResultID.command)
    if let delivered = model.mealReplies?.lastDelivered {
      let id = FlowTranscriptPositioning.ResultID.reply(
        parent: delivered.parentCommandID, reply: delivered.replyID)
      if history[id] != nil || model.unpublishedLinkedMeal != nil
        || (model.mealReplies?.nextQuestion != nil && model.terminalQuestion == nil)
      {
        results.append(id)
      }
    }
    return .init(
      owner: ObjectIdentifier(model),
      historyIDs: model.unifiedRows.map(\.eventID) + model.journalRows.map(\.eventID)
        + model.threadRows.map(\.eventID),
      historyLoading: isHistoryLoading,
      localResultIDs: results, historicalAnchors: history,
      activeSendID: model.neutralIntake?.respondingIntakeID, opening: showsOpeningSkeleton,
      isVisible: isTranscriptVisible, acceptedIdentity: model.acceptedIdentity,
      authoritySuspensionRevision: model.authoritySuspensionRevision)
  }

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
          BodyFlowColor.color(.backgroundSecondary), in: RoundedRectangle(cornerRadius: 20)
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
          BodyFlowColor.color(.backgroundSecondary), in: RoundedRectangle(cornerRadius: 20)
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
        savedCard(row)
        if model.hasLocalUnresolved(commandID: row.id) {
          Button(FlowCopy.checkRecord.text(english: english)) {
            Task { await model.reconcile(commandID: row.id) }
          }
          .disabled(model.isWorking)
        }
      } else if case .state(let state) = value.result {
        source(value.originalCommand.source)
        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
          if state.status == .notRecorded {
            Text(FlowCopy.mealNotRecorded.text(english: english)).font(
              BodyFlowTypography.headline)
            Text(questionText(state.reason))
            Text(
              FlowCopy.savedCannotAnswerYet.text(english: english)
            )
          } else {
            Text(FlowCopy.awaitingConfirmation.text(english: english))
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
    case .mediaIntake(let value):
      source(value.origin.source)
      Text(FlowCopy.messageWithAttachment.text(english: english))
        .font(BodyFlowTypography.caption)
      // Historical origin is deliberately not a client command or local ACK.
      // The V3 conversation reads current facts through its scoped ports.
    case .edit(let value):
      Label(editNotice(value.result.receipt.kind), systemImage: "clock.arrow.circlepath")
        .font(BodyFlowTypography.caption).foregroundStyle(BodyFlowColor.secondaryText)
        .accessibilityIdentifier("conversation.journal.edit")
    }
  }
  private func editNotice(_ kind: ConversationMealEditEffectSnapshot.Kind) -> String {
    switch kind {
    case .saved:
      FlowCopy.editSaved.text(english: english)
    case .saveUndone: FlowCopy.editUndone.text(english: english)
    case .registrationUndone:
      FlowCopy.registrationUndone.text(english: english)
    case .placementSaved:
      FlowCopy.placementSaved.text(english: english)
    case .placementUndone:
      FlowCopy.placementUndone.text(english: english)
    case .itemRemoved:
      FlowCopy.itemRemoved.text(english: english)
    case .itemRemoveUndone:
      FlowCopy.itemRemoveUndone.text(english: english)
    }
  }

  private func openCapture(_ choice: FlowConversationCapturePresentation.Choice) {
    capturePresentation = .fromComposer(
      choice: choice, context: model.captureContext, neutral: model.neutralIntake != nil,
      hasTerminalQuestion: model.terminalQuestion != nil)
  }
  private func questionText(_ reason: String?) -> String {
    switch reason {
    case "missing_quantity":
      FlowCopy.questionQuantity.text(english: english)
    case "meal_type_required": FlowCopy.questionMealType.text(english: english)
    case "nutrition_label_confirmation_required":
      FlowCopy.questionLabel.text(english: english)
    default: FlowCopy.questionGeneric.text(english: english)
    }
  }
  private func source(_ source: ConversationMealCommand.Source) -> some View {
    Group {
      switch source {
      case .text(let text): Text(verbatim: text)
      case .media(_, let caption):
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
          Label(
            FlowCopy.mealAttachment.text(english: english), systemImage: "paperclip")
          if let caption { Text(verbatim: caption) }
        }
      }
    }
    .font(BodyFlowTypography.body)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(BodyFlowSpacing.md)
    .background(BodyFlowColor.color(.backgroundSecondary), in: RoundedRectangle(cornerRadius: 20))
    .accessibilityIdentifier("conversation.original-source")
  }
  private func pendingText(_ row: FlowConversationPendingRow) -> String {
    if row.hold == .notRecorded {
      return FlowCopy.pendingNotRecorded.text(english: english)
    }
    if row.hold == .reset || row.hold == .staleEpoch || row.hold == .serverChanged {
      return FlowCopy.pendingKept.text(english: english)
    }
    return row.state == .queued
      ? (FlowCopy.storedNotSentYet.text(english: english))
      : (FlowCopy.notConfirmedYet.text(english: english))
  }
  private func failureText(_ failure: FlowConversationFailure) -> String {
    switch failure {
    case .offline:
      FlowCopy.failureOffline.text(english: english)
    case .storage:
      model.pendingDraftID != nil
        ? (FlowCopy.failureStorageDraft.text(english: english))
        : (FlowCopy.failureStorageUpdate.text(english: english))
    case .invalidInput:
      FlowCopy.failureInvalidMessage.text(english: english)
    case .reconciliationRequired:
      FlowCopy.failureCheckBeforeRetry.text(english: english)
    case .rateLimited:
      FlowCopy.failureWaitBeforeSending.text(english: english)
    case .changed:
      FlowCopy.failureSessionChanged.text(english: english)
    case .unavailable:
      FlowCopy.failureUnavailable.text(english: english)
    }
  }
}

/// Shared by the scrolling transcript and its native accessibility qualification.
@MainActor
struct FlowConversationHistoryRecoveryContent: View {
  let model: FlowConversationModel
  let english: Bool

  var body: some View {
    let historyUnavailable = model.historyUnavailable || model.unifiedHistoryUnavailable
    let hasOfflineReports = (model.neutralIntake?.offlineQueuedCount ?? 0) > 0
    Group {
      if historyUnavailable {
        Text(
          FlowCopy.historyUnavailable.text(english: english)
        )
        .foregroundStyle(BodyFlowColor.secondaryText)
      }
      if historyUnavailable || hasOfflineReports {
        Button(
          hasOfflineReports
            ? (FlowCopy.restoreConversation.text(english: english))
            : (FlowCopy.retryHistory.text(english: english))
        ) {
          Task { await model.retryHistory() }
        }
        .disabled(
          model.isLoadingHistory || model.isLoadingUnifiedHistory || model.isRefreshing
            || model.neutralIntake?.isWorking == true || model.linkedVoiceInProgress
        )
        .accessibilityIdentifier("conversation.history.retry")
      }
    }
  }
}
