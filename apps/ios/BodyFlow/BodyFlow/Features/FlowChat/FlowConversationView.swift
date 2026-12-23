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
          transcript
          FlowComposerViewport(
            viewportHeight: geometry.size.height, keyboardClearance: keyboardClearance
          ) {
            if let reply = model.mealReplies?.presentation {
              VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
                HStack {
                  Button(english ? "Back to conversation" : "Voltar à conversa") {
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
                  Button(english ? "Back to conversation" : "Voltar à conversa") {
                    editor.dismiss()
                  }
                  Spacer()
                  linkedVoiceControls(for: .photoReview(presentation.id))
                }
                if editor.photoVoiceNeedsQuantity,
                  editor.quantityText(language: language).isEmpty
                {
                  Text(english ? "How much did you have?" : "Qual foi a quantidade?")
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
      model.cancelTransientWork()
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
      english ? "Discard unsent report?" : "Descartar relato não enviado?",
      isPresented: Binding(
        get: { discardID != nil },
        set: {
          if !$0 {
            discardID = nil
            discardIsPrepared = false
          }
        })
    ) {
      Button(english ? "Discard" : "Descartar", role: .destructive) {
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
      Button(english ? "Cancel" : "Cancelar", role: .cancel) {
        discardID = nil
        discardIsPrepared = false
      }
    } message: {
      Text(
        english
          ? "Only a report that was never dispatched can be discarded."
          : "Somente um relato que nunca foi enviado pode ser descartado.")
    }
  }

  private func questionRevalidation(_ reply: FlowConversationMealReplyModel) -> some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      if reply.failure == .changed {
        Text(english ? "This question has changed." : "Essa pergunta mudou.")
      } else if reply.failure != nil || model.failure != nil {
        Button(english ? "Retry loading the question" : "Tentar abrir a pergunta novamente") {
          Task { await model.refreshConversation() }
        }
        .disabled(model.isRefreshing)
      } else {
        ProgressView(english ? "Opening question…" : "Abrindo pergunta…")
      }
      Button(english ? "Back to conversation" : "Voltar à conversa") {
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
          .accessibilityLabel(english ? "Listening to the answer" : "Ouvindo a resposta")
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
            Label(english ? "New message" : "Nova mensagem", systemImage: "arrow.down")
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
        if showsOpeningSkeleton {
          FlowHistorySkeleton(
            label: english ? "Opening conversation…" : "Abrindo conversa…",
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
  }

  @ViewBuilder func transcriptRows(
    english: Bool, earlierMessagesExpanded: Binding<Bool> = .constant(false)
  ) -> some View {
    if let replies = model.mealReplies {
      if replies.pendingIntent != nil {
        Button(
          english ? "Review original pending answer" : "Revisar resposta original pendente"
        ) { replies.presentOriginalIntent() }
        .accessibilityIdentifier("conversation.reply.review-original")
      }
      ForEach(
        replies.pendingEntries.filter { $0.intent.replyID != replies.pendingIntent?.replyID },
        id: \.intent.replyID
      ) { entry in
        Button(english ? "Review pending linked answer" : "Revisar resposta vinculada pendente")
        { try? replies.presentPending(replyID: entry.intent.replyID) }
        .disabled(replies.isWorking || replies.pendingIntent != nil).accessibilityIdentifier(
          "conversation.reply.restore")
      }
      if replies.heldCount > 0 {
        Text(
          english
            ? "A protected answer is preserved for its original account and meal context."
            : "Uma resposta protegida está preservada para a conta e o contexto originais."
        )
        .foregroundStyle(BodyFlowColor.secondaryText)
      }
      FlowConversationMealReplyHeldActions(model: replies, english: english)
      if let row = model.unpublishedLinkedMeal {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
          FlowRegistrationStatusLabel(
            title: english ? "Meal recorded" : "Refeição registrada", tone: .saved(.energy))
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
          Button(english ? "Answer Flow" : "Responder ao Flow") {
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
          english ? "Review the original pending edit" : "Revisar edição original pendente"
        ) {
          editor.presentOriginalIntent()
        }.accessibilityIdentifier("conversation.edit.resume")
      }
      ForEach(
        editor.pendingEntries.filter {
          $0.id != editor.pendingOperation.map { .init(operation: $0) }
        }, id: \.id
      ) { entry in
        Button(english ? "Review pending meal edit" : "Revisar edição de refeição pendente") {
          try? editor.presentPending(id: entry.id)
        }.disabled(editor.isWorking || editor.hasPreparedIntent).accessibilityIdentifier(
          "conversation.edit.restore")
      }
      if editor.heldCount > 0 {
        Text(
          english
            ? "A protected edit is preserved for its original account and meal context."
            : "Uma edição protegida está preservada para a conta e o contexto originais."
        )
        .foregroundStyle(BodyFlowColor.secondaryText)
      }
      if let result = editor.lastSaved {
        Label(editNotice(result.receipt.kind), systemImage: "checkmark.circle.fill")
          .accessibilityIdentifier("conversation.edit.saved")
      }
      if editor.historicalNotice != nil {
        Label(
          english
            ? "An earlier edit was found in history."
            : "Uma edição anterior foi encontrada no histórico.",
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
            english
              ? "A linked reply is unavailable right now. Your original report is preserved and has not recorded a meal."
              : "A resposta vinculada está indisponível no momento. Seu relato original está preservado e não registrou uma refeição."
          )
        }
        BodyFlowActionGroup {
          if canAnswerQuestion {
            Button(english ? "Answer Flow" : "Responder ao Flow") {
              model.beginLinkedReply(parentID: question.commandID)
            }
            .buttonStyle(BodyFlowButtonStyle(role: .primary))
            .accessibilityIdentifier("conversation.reply.answer-question")
          }
          Button(english ? "Write an independent report" : "Escrever relato independente") {
            model.beginIndependentReport()
          }
          .buttonStyle(BodyFlowButtonStyle(role: canAnswerQuestion ? .secondary : .primary))
        }
      }
      .padding(BodyFlowSpacing.md)
      .accessibilityIdentifier("conversation.terminal-question")
    }
    if model.hasMoreHistory {
      Button(english ? "Load earlier reports" : "Carregar relatos anteriores") {
        Task {
          isLoadingEarlierHistory = true
          defer { isLoadingEarlierHistory = false }
          await model.loadHistory(reset: false)
        }
      }
      .disabled(model.isLoadingHistory || model.isLoadingUnifiedHistory)
      if isLoadingEarlierHistory {
        FlowWaitingBubble(
          label: english ? "Loading earlier messages…" : "Carregando mensagens anteriores…",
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
    let terminalIntakeIDs = model.unifiedTerminalIntakeIDs
    ForEach(Array(unifiedRows.reversed().filter {
      $0.kind != .replyResult || $0.status != .pending || $0.question != nil
    }), id: \.eventID) { entry in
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
        // The journal row took over this reply from the local row: its
        // water/weight card follows it here, under the same reply.
        if entry.kind == .intake, entry.turnReply != nil, let id = entry.intakeID,
          let neutral = model.neutralIntake, terminalIntakeIDs.contains(id),
          let proposal = neutral.measurementProposal(intakeID: id)
        {
          FlowMeasurementProposalCard(
            model: neutral, intakeID: id, proposal: proposal, english: english)
        }
        if let pending, let neutralTranscript { neutralTranscript.pendingRow(pending) }
        if let commandID {
          FlowConversationMealControlsContent(
            model: model, commandID: commandID, needsPhotoReview: review)
        }
      }.id(entry.eventID)
    }
    ForEach(Array(model.journalRows.reversed()), id: \.eventID) { entry in
      journalEntry(entry).id(entry.eventID)
    }
    ForEach(Array(model.threadRows.reversed()), id: \.eventID) { entry in
      VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
        if let row = model.threadOriginalSavedRow(eventID: entry.eventID) {
          savedCard(row)
          if model.hasLocalUnresolved(commandID: row.id) {
            Button(english ? "Sync confirmation" : "Sincronizar confirmação") {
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
            Button(english ? "Answer Flow" : "Responder ao Flow") {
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
          Button(english ? "Send report" : "Enviar relato") {
            Task { await model.sendQueued(commandID: row.id) }
          }
        } else if row.hold != .notRecorded && row.hold != .reset && row.hold != .staleEpoch
          && row.hold != .serverChanged
        {
          Button(english ? "Check status" : "Consultar status") {
            Task { await model.reconcile(commandID: row.id) }
          }
          if model.canResubmit(commandID: row.id) {
            Button(english ? "Resend the same report" : "Reenviar o mesmo relato") {
              Task { await model.resubmit(commandID: row.id) }
            }
          }
        }
        if row.state == .queued {
          Button(english ? "Discard" : "Descartar", role: .destructive) {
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
          english
            ? "A protected report needs your review."
            : "Um relato protegido precisa da sua revisão.")
        if held.canDiscardUnsent {
          Button(
            english ? "Discard unsent report" : "Descartar relato não enviado",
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
        english
          ? "Report stored on this device. Connection is required to continue."
          : "Relato guardado neste dispositivo. É necessária conexão para continuar."
      )
      .accessibilityIdentifier("conversation.queued-offline")
    }
    if model.isWorking {
      FlowWaitingBubble(
        label: model.mediaPhase == .uploading
          ? (english ? "Sending…" : "Enviando…")
          : (english ? "Waiting for Flow…" : "Aguardando o Flow…"))
    }
    if let failure = model.failure {
      Text(failureText(failure)).foregroundStyle(BodyFlowColor.secondaryText)
        .accessibilityIdentifier("conversation.failure")
      if model.acceptedIdentity == nil && (failure == .offline || failure == .unavailable) {
        Button(english ? "Try again" : "Tentar novamente") {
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
        savedCard(row)
        if model.hasLocalUnresolved(commandID: row.id) {
          Button(english ? "Sync confirmation" : "Sincronizar confirmação") {
            Task { await model.reconcile(commandID: row.id) }
          }
          .disabled(model.isWorking)
        }
      } else if case .state(let state) = value.result {
        source(value.originalCommand.source)
        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
          if state.status == .notRecorded {
            FlowRegistrationStatusLabel(
              title: english ? "Meal not recorded" : "Refeição não registrada", tone: .attention)
            Text(questionText(state.reason))
            Text(
              english
                ? "The original report is preserved. A linked reply is not available yet."
                : "O relato original está preservado. A resposta vinculada ainda não está disponível."
            )
          } else {
            FlowRegistrationStatusLabel(
              title: english ? "Awaiting confirmation" : "Aguardando confirmação", tone: .waiting)
            if model.hasLocalUnresolved(commandID: value.originalCommand.commandID) {
              Button(english ? "Check status" : "Consultar status") {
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
      Text(english ? "Historical media report" : "Relato histórico com anexo")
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
      english
        ? "A meal edit was saved. See current meal details."
        : "Uma edição da refeição foi salva. Consulte os dados atuais."
    case .saveUndone: english ? "A meal edit was undone." : "Uma edição da refeição foi desfeita."
    case .registrationUndone:
      english ? "The meal registration was undone." : "O registro da refeição foi desfeito."
    case .placementSaved:
      english ? "Meal updated." : "Refeição atualizada."
    case .placementUndone:
      english ? "The meal change was undone." : "A alteração da refeição foi desfeita."
    }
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
  private func questionText(_ reason: String?) -> String {
    switch reason {
    case "missing_quantity":
      english ? "What quantity did you consume?" : "Qual quantidade você consumiu?"
    case "meal_type_required": english ? "Which meal was this?" : "Qual foi a refeição?"
    case "nutrition_label_confirmation_required":
      english
        ? "The nutrition label needs your review." : "O rótulo nutricional precisa da sua revisão."
    default: english ? "This report needs your review." : "Este relato precisa da sua revisão."
    }
  }
  /// The person's own report, as their message bubble.
  private func source(_ source: ConversationMealCommand.Source) -> some View {
    FlowChatBubble(outgoing: true) {
      switch source {
      case .text(let text): Text(verbatim: text)
      case .media(_, let caption):
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
          Label(
            english ? "Attached meal media" : "Mídia da refeição anexada", systemImage: "paperclip")
          if let caption { Text(verbatim: caption) }
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("conversation.original-source")
  }
  private func pendingText(_ row: FlowConversationPendingRow) -> String {
    if row.hold == .notRecorded {
      return english
        ? "This report was not recorded. More information is needed."
        : "Este relato não foi registrado. São necessárias mais informações."
    }
    if row.hold == .reset || row.hold == .staleEpoch || row.hold == .serverChanged {
      return english
        ? "This report is protected and cannot be sent again."
        : "Este relato está protegido e não pode ser enviado novamente."
    }
    return row.state == .queued
      ? (english
        ? "Stored on this device; not sent yet." : "Guardado neste dispositivo; ainda não enviado.")
      : (english
        ? "The outcome is not confirmed. Check its status."
        : "O resultado ainda não foi confirmado. Consulte o status.")
  }
  private func failureText(_ failure: FlowConversationFailure) -> String {
    switch failure {
    case .offline:
      english ? "I couldn’t reach Flow right now." : "Não consegui acessar o Flow agora."
    case .storage:
      model.pendingDraftID != nil
        ? (english
          ? "Could not store the report. Your text is still in the message field."
          : "Não foi possível guardar o relato. Seu texto continua no campo de mensagem.")
        : (english
          ? "Could not update the report. Check its status."
          : "Não foi possível atualizar o relato. Consulte o status.")
    case .invalidInput:
      english ? "Review the report before sending." : "Revise o relato antes de enviar."
    case .reconciliationRequired:
      english
        ? "Check the original report's status before retrying."
        : "Consulte o status do relato original antes de tentar novamente."
    case .rateLimited:
      english
        ? "Please wait before sending another report." : "Aguarde antes de enviar outro relato."
    case .changed:
      english
        ? "The session changed. Update before continuing."
        : "A sessão foi alterada. Atualize antes de continuar."
    case .unavailable:
      english
        ? "Flow is unavailable right now. Try updating again."
        : "O Flow está indisponível no momento. Tente atualizar novamente."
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
          english
            ? "History is unavailable right now. Your pending reports are preserved."
            : "O histórico está indisponível no momento. Seus relatos pendentes estão preservados."
        )
        .foregroundStyle(BodyFlowColor.secondaryText)
      }
      if historyUnavailable || hasOfflineReports {
        Button(
          hasOfflineReports
            ? (english ? "Restore conversation" : "Retomar conversa")
            : (english ? "Retry history" : "Tentar carregar histórico novamente")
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
