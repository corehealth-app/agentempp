import SwiftUI

/// The scoped root installs this view only for the configured conversation lane.
/// Every saved card comes from the controller's factual acknowledgement;
/// historical clinical sections are the bound server-rendered presentation.
@MainActor
struct FlowConversationView: View {
  let model: FlowConversationModel
  var capture: FlowConversationCaptureCapability? = nil
  var mealReminder: FlowMealReminderModel? = nil
  /// A ação tocada na home do Flow; aplicada uma vez por abertura.
  var initialAction: FlowHomeAction? = nil
  @State private var initialActionApplied = false
  @State private var composerFocusRequest = 0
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
  /// The answer form opened in full ("Mais opções") instead of the quick bar.
  @State private var expandedReplyForm: UUID?
  /// The day summary the app already reads, when the screen provides it.
  @Environment(TodayViewModel.self) private var todayModel: TodayViewModel?
  /// A vitória do registro que acabou de ser confirmado (uma por confirmação).
  @State private var victory: RegistrationVictory?
  @State private var victoryLedger = RegistrationVictoryLedger()
  private let victorySeenStore = RegistrationVictorySeenStore()
  private var language: SupportedAppLanguage { BodyFlowPresentationLanguage.resolve(locale) }
  private var english: Bool { language == .englishUnitedStates }

  var body: some View {
    GeometryReader { geometry in
      ZStack {
        FlowKeyboardClearanceObserver(owner: ObjectIdentifier(model)) { keyboardClearance = $0 }
          .frame(width: geometry.size.width, height: geometry.size.height)
          .allowsHitTesting(false).accessibilityHidden(true)
        VStack(spacing: 0) {
          if let todayValues, !todayValues.isEmpty {
            FlowTodayStripView(values: todayValues, english: english)
            Divider()
          }
          transcript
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
                if let question = reply.model.question, expandedReplyForm != reply.id,
                  !reply.model.isLocked,
                  !FlowQuickReplyOptions.options(
                    kind: question.kind, unit: reply.model.quantityUnit,
                    allowedUnits: question.allowedUnits
                  ).isEmpty
                {
                  // Answer with one tap, without leaving the conversation.
                  FlowQuickReplyBar(
                    model: reply.model, question: question, language: language,
                    moreOptions: { expandedReplyForm = reply.id })
                    .disabled(model.linkedVoiceInProgress || linkedRecordingCaption != nil)
                } else {
                  FlowConversationMealReplyContent(model: reply.model, inline: true)
                    .disabled(model.linkedVoiceInProgress || linkedRecordingCaption != nil)
                }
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
                focusRequest: composerFocusRequest,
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
    .toolbar {
      // Design 22/12: o avatar do Flow, o nome e o ponto de disponível.
      ToolbarItem(placement: .principal) {
        FlowConversationHeader(reachable: isReachable, english: english)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("screen.flow-conversation")
    .environment(model.pendingComments)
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
      armVictories()
      await applyInitialAction()
    }
    .onChange(of: victoryCandidates.map(\.id), initial: true) { admitVictories() }
    .task(id: victory?.id) {
      // Breve: some sozinha; com VoiceOver fica até o "Continuar".
      guard victory != nil else { return }
      try? await Task.sleep(for: .seconds(7))
      guard !Task.isCancelled, !UIAccessibility.isVoiceOverRunning else { return }
      dismissVictory()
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
      if phase == .active {
        model.pendingComments.resume()
        Task { await refreshPreservingPosition() }
      }
      if phase == .background {
        model.neutralIntake?.clearMediaPreview()
        model.pendingComments.pause()
      }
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
      .onChange(of: model.pendingComments.delivered) { transcriptPositioning.commentArrived() }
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
      .overlay(alignment: .top) {
        if let victory {
          RegistrationVictoryView(victory: victory, dismiss: dismissVictory)
            .id(victory.id)
            .padding(.horizontal, BodyFlowSpacing.md)
            .padding(.top, BodyFlowSpacing.xs)
            .transition(
              reduceMotion ? .identity : .move(edge: .top).combined(with: .opacity))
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

  private var transcriptScrollView: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
        Label {
          Text(
            english
              ? "Flow guides you based on your data, but does not replace a medical evaluation."
              : "O Flow orienta com base nos seus dados, mas não substitui avaliação médica.")
        } icon: {
          Image(symbol: .info)
        }
        .font(.caption2)
        .foregroundStyle(BodyFlowColor.color(.textTertiary))
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 300)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("conversation.notice")
        // The opening skeleton is swapped out, never kept alive off screen
        // inside the list.
        if showsOpeningSkeleton {
          FlowHistorySkeleton(
            label: FlowCopy.openingConversation.text(english: english),
            identifier: "conversation.history-loading")
        } else {
          transcriptRows(
            english: english, earlierMessagesExpanded: $earlierMessagesExpanded, part: .top)
          // The scroll position anchors are the rows of this list. It is a
          // plain VStack on purpose: a LazyVStack measured rows late, its
          // content height stopped matching where the rows were drawn, and the
          // transcript came up empty at the bottom (on open, and after an item
          // was removed) until the person dragged. History arrives in pages of
          // ten, so laying out every row is cheap.
          VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
            transcriptRows(
              english: english, earlierMessagesExpanded: $earlierMessagesExpanded, part: .list)
          }
          .scrollTargetLayout()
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
    // The protein achievement celebrates once, when the server says so.
    .bodyFlowCelebration(
      { date in date == nil ? nil : .protein }, trigger: proteinAchievementDate)
  }

  /// Today's date when the server says today's protein target was reached.
  private var proteinAchievementDate: String? {
    guard let today = todayValues, today.proteinTargetReached,
      today.localDate == FlowDailyOpening.deviceToday()
    else { return nil }
    return today.localDate
  }

  /// The values of the "Hoje" strip, from the day summary the app already
  /// reads (`TodayViewModel`). Nil when the screen has no day summary.
  private var todayValues: FlowTodayStripValues? {
    FlowTodayStripValues(FlowTodayStripValues.state(todayModel?.state))
  }

  /// The plain values the one transcript is made of (Entrega 3).
  func transcriptInput(english: Bool) -> FlowTranscriptReducer.Input {
    let unifiedRows = model.unifiedRows
    let neutral = neutralTranscript(for: unifiedRows, english: english)
    let replies = model.mealReplies
    let delivered = replies?.lastDelivered
    let unpublished = replies == nil ? nil : model.unpublishedLinkedMeal
    let opening = model.dailyOpening
    return .init(
      hasMoreHistory: model.hasMoreHistory,
      isLoadingHistory: isHistoryLoading,
      showsMealQuestionOrigins: model.mealQuestionOrigins != nil,
      history: unifiedRows.map { entry in
        .init(
          eventID: entry.eventID, civilDate: FlowDailyOpening.civilDate(rfc3339: entry.at),
          isMessage: entry.kind == .intake, intakeID: entry.intakeID, group: entry.activityGroup,
          hidden: entry.kind == .replyResult && entry.status == .pending && entry.question == nil)
      },
      dailyOpeningDate: opening?.localDate,
      journal: model.journalRows.map(\.eventID),
      threads: model.threadRows.map(\.eventID),
      showsHistoryRecovery: model.historyUnavailable || model.unifiedHistoryUnavailable
        || (model.neutralIntake?.offlineQueuedCount ?? 0) > 0,
      saved: model.savedRows.map(\.id),
      neutral: neutral?.neutralInput,
      pending: model.pendingRows.map(\.id),
      held: model.heldRows.map(\.commandID),
      queuedOffline: model.queuedMetadata.count,
      proteinAchievementDate: proteinAchievementDate,
      showsReplyStatus: replies.map {
        $0.pendingIntent != nil || !$0.pendingEntries.isEmpty || $0.heldCount > 0
          || !$0.heldEntries.isEmpty
      } ?? false,
      linkedMeal: unpublished.map {
        .init(parent: $0.reference.parentBinding.commandID, reply: $0.reference.commandID)
      },
      nextQuestion: replies?.nextQuestion != nil && model.terminalQuestion == nil
        ? delivered.map { .init(parent: $0.parentCommandID, reply: $0.replyID) } : nil,
      showsEditorStatus: model.mealEditor.map {
        $0.hasPreparedIntent || !$0.pendingEntries.isEmpty || $0.heldCount > 0
          || $0.lastSaved != nil || $0.historicalNotice != nil
      } ?? false,
      showsTerminalQuestion: model.terminalQuestion != nil,
      isWorking: model.isWorking,
      hasFailure: model.failure != nil)
  }

  /// The whole conversation as one list of rows, oldest first. Kept as a
  /// function so the tests can host the rows without the scroll view.
  enum TranscriptPart { case all, top, list }

  @ViewBuilder func transcriptRows(
    english: Bool, earlierMessagesExpanded: Binding<Bool> = .constant(false),
    part: TranscriptPart = .all
  ) -> some View {
    let context = transcriptContext(english: english, earlierMessagesExpanded: earlierMessagesExpanded)
    let all: [FlowTranscriptItem] = FlowTranscriptReducer.rows(transcriptInput(english: english))
    let items: [FlowTranscriptItem] = switch part {
    case .all: all
    case .top: all.filter { $0.row.isTopControl }
    case .list: all.filter { !$0.row.isTopControl }
    }
    ForEach(items) { item in
      FlowTranscriptRowView(row: item.row, context: context).id(item.id)
    }
  }

  private func transcriptContext(english: Bool, earlierMessagesExpanded: Binding<Bool>)
    -> FlowTranscriptContext
  {
    let unifiedRows: [ConversationJournalV3PageSnapshot.Entry] = model.unifiedRows
    var history: [String: ConversationJournalV3PageSnapshot.Entry] = [:]
    for entry in unifiedRows where history[entry.eventID] == nil { history[entry.eventID] = entry }
    var journal: [String: ConversationJournalPageSnapshot.Entry] = [:]
    for entry in model.journalRows where journal[entry.eventID] == nil { journal[entry.eventID] = entry }
    var threads: [String: ConversationThreadPageSnapshot.Entry] = [:]
    for entry in model.threadRows where threads[entry.eventID] == nil { threads[entry.eventID] = entry }
    var context = FlowTranscriptContext(
      model: model, english: english, history: history,
      completedMeals: FlowConversationJournalV3Presentation.CompletedMeals(entries: unifiedRows),
      journal: journal, threads: threads,
      neutral: neutralTranscript(for: unifiedRows, english: english),
      earlierExpanded: earlierMessagesExpanded)
    context.isLoadingEarlier = isLoadingEarlierHistory
    context.loadEarlier = { loadEarlierHistory() }
    context.retryConnection = { Task { await refreshPreservingPosition() } }
    context.discard = { id, prepared in
      discardIsPrepared = prepared
      discardID = id
    }
    if model.neutralIntake != nil {
      context.suggest = { suggestion in useSuggestion(suggestion) }
    }
    return context
  }

  private func loadEarlierHistory() {
    Task {
      isLoadingEarlierHistory = true
      defer { isLoadingEarlierHistory = false }
      await model.loadHistory(reset: false)
    }
  }

  /// An empty-conversation suggestion fills the composer or opens the
  /// camera; the person still decides to send.
  private func useSuggestion(_ suggestion: FlowCopy) {
    guard let neutral = model.neutralIntake, !neutral.isComposerLocked, !neutral.isWorking else {
      return
    }
    if suggestion == .suggestionPhoto {
      guard let capture, model.captureContext != nil else { return }
      openCapture(capture.camera.isAvailable() ? .camera : .gallery)
    } else if neutral.composer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      // Never over a draft the person already wrote.
      neutral.composer = suggestion.text(english: english)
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

  // MARK: Vitória do registro

  /// A conversa alcança o Flow (o ponto verde do cabeçalho).
  private var isReachable: Bool {
    if model.failure == .offline || model.failure == .unavailable { return false }
    if model.neutralIntake?.failure == .offline { return false }
    return true
  }

  /// As confirmações desta conversa que podem comemorar: só as publicadas
  /// agora pelo controlador (refeição, treino) e os cartões de água e peso
  /// salvos. O histórico nunca entra aqui.
  private var victoryCandidates: [RegistrationVictory] {
    var result = model.savedRows.map {
      RegistrationVictory.meal(commandID: $0.id, mealType: $0.receipt.mealType, english: english)
    }
    if let linked = model.unpublishedLinkedMeal {
      result.append(.meal(commandID: linked.id, mealType: nil, english: english))
    }
    if let neutral = model.neutralIntake {
      for row in neutral.savedRows {
        switch row.acknowledgement {
        case .meal(let saved):
          result.append(
            .meal(commandID: row.childID, mealType: saved.receipt.mealType, english: english))
        case .workout(let saved):
          result.append(
            .workout(
              commandID: row.childID, workoutType: saved.activity.workoutType,
              durationMin: saved.activity.durationMin, estimatedKcal: saved.activity.estimatedKcal,
              language: language))
        }
      }
      for row in neutral.terminalRows {
        if case .saved(let value) = neutral.measurementState(intakeID: row.id) {
          result.append(.measurement(intakeID: row.id, value: value, english: english))
        }
      }
    }
    return result
  }

  /// A conversa abriu e retomou o que tinha: o que está na tela não comemora.
  private func armVictories() {
    let current = victoryCandidates
    var ledger = RegistrationVictoryLedger(seen: victorySeenStore.load().union(victoryLedger.seen))
    ledger.arm(current: current)
    victoryLedger = ledger
    victorySeenStore.record(current.map(\.id))
  }

  private func admitVictories() {
    let candidates = victoryCandidates
    guard let fresh = victoryLedger.admit(candidates) else { return }
    victorySeenStore.record(candidates.map(\.id))
    withAnimation(BodyFlowMotion.animation(.navigation, reduceMotion: reduceMotion)) {
      victory = fresh
    }
  }

  private func dismissVictory() {
    withAnimation(BodyFlowMotion.animation(.content, reduceMotion: reduceMotion)) {
      victory = nil
    }
  }

  /// Começa a conversa na ação da home, uma vez por abertura (voltar de uma
  /// folha ou de outra aba não repete). Nada é enviado: a pessoa revisa e envia.
  private func applyInitialAction() async {
    guard let initialAction, !initialActionApplied else { return }
    initialActionApplied = true
    // A tela acabou de entrar; o foco e as folhas esperam a transição.
    try? await Task.sleep(for: .milliseconds(350))
    guard !Task.isCancelled else { return }
    let captureContext = model.neutralIntake?.captureContext ?? model.captureContext
    switch initialAction.opening {
    case .none:
      return
    case .photoCapture:
      if let capture, captureContext != nil {
        openCapture(capture.camera.isAvailable() ? .camera : .gallery)
        return
      }
    case .voiceCapture:
      if capture != nil, captureContext != nil {
        openCapture(.recording)
        return
      }
    case .focusComposer:
      break
    }
    if let neutral = model.neutralIntake {
      if let text = FlowHomeAction.composerText(
        current: neutral.composer, applying: initialAction.composerPrefill(english: english))
      {
        neutral.composer = text
      }
    } else if let text = FlowHomeAction.composerText(
      current: model.composer, applying: initialAction.composerPrefill(english: english))
    {
      model.composer = text
    }
    composerFocusRequest &+= 1
  }

  private func openCapture(_ choice: FlowConversationCapturePresentation.Choice) {
    capturePresentation = .fromComposer(
      choice: choice, context: model.captureContext, neutral: model.neutralIntake != nil,
      hasTerminalQuestion: model.terminalQuestion != nil)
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
