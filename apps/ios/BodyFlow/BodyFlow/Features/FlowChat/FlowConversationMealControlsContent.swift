#if canImport(UIKit)
  import SwiftUI

  /// Existing current-group/editor ports. Neither this view nor its caller
  /// reconstructs an original command, dispatch receipt or session authority.
  @MainActor
  struct FlowConversationMealControlsContent: View {
    let model: FlowConversationModel
    let commandID: UUID
    var needsPhotoReview = false
    @State private var userExpansion: Bool?
    @State private var hasOpenedLoadedDetails = false
    @Environment(\.locale) private var locale
    private var english: Bool {
      BodyFlowPresentationLanguage.resolve(locale) == .englishUnitedStates
    }
    private struct DetailsRequest: Equatable {
      let revision: Int
      let needed: Bool
    }
    private var detailsReady: Bool {
      model.currentGroup(commandID: commandID) != nil || model.groupUnavailable(commandID: commandID)
    }
    private var expanded: Bool {
      userExpansion ?? (hasOpenedLoadedDetails || detailsReady)
    }
    var body: some View {
      if model.canLoadMealDetails(commandID: commandID) {
        if let group = model.currentGroup(commandID: commandID), group.actions.save.allowed,
          let questions = group.photoReview, !questions.isEmpty
        {
          FlowConversationPhotoReviewContent(
            questions: questions, english: english,
            canAnswer: model.mealEditor?.canBeginEditing == true
          ) { index in
            Task { await model.beginPhotoAnswer(commandID: commandID, index: index) }
          }
        }
        DisclosureGroup(isExpanded: Binding(
          get: { expanded }, set: { userExpansion = $0 }
        )) {
          currentMeal
        } label: {
          Label(english ? "Edit item" : "Editar item", systemImage: "pencil")
            .font(BodyFlowTypography.body)
        }
        .tint(BodyFlowColor.accent)
        .padding(.horizontal, BodyFlowSpacing.sm)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conversation.meal.controls.\(commandID.uuidString.lowercased())")
        // Keep an open panel open while its invalidated details are re-read.
        .onChange(of: detailsReady, initial: true) { _, ready in
          if ready { hasOpenedLoadedDetails = true }
        }
        .task(id: DetailsRequest(
          revision: model.knownEditRevision(commandID: commandID), needed: expanded || needsPhotoReview
        )) {
          guard expanded || needsPhotoReview, model.currentGroup(commandID: commandID) == nil,
            !model.groupUnavailable(commandID: commandID) else { return }
          await model.loadCurrentGroup(commandID: commandID)
        }
      }
    }

    private var currentMeal: some View {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
        if let group = model.currentGroup(commandID: commandID) {
          FlowConversationMealGroupView(
            group: group, editing: model.mealEditActions(commandID: commandID),
            showsFacts: group.revision > 0,
            showsCurrentQuantity: true)
        } else if model.isLoadingMealDetails(commandID: commandID) {
          ProgressView(english ? "Loading current meal…" : "Carregando refeição atual…")
        } else {
          if model.groupUnavailable(commandID: commandID) {
            Text(
              english
                ? "Current meal details are unavailable. The registration remains saved."
                : "Os dados atuais da refeição estão indisponíveis. O registro continua salvo."
            )
            .foregroundStyle(BodyFlowColor.secondaryText)
          }
          Button(
            model.groupUnavailable(commandID: commandID)
              ? (english ? "Try again" : "Tentar novamente")
              : (english ? "View current meal details" : "Ver dados atuais da refeição")
          ) {
            Task { await model.loadCurrentGroup(commandID: commandID) }
          }
        }
      }
      .padding(.vertical, BodyFlowSpacing.sm)
    }
  }

  /// One review card belongs to the photo. Each choice retains its original
  /// server index so answering it updates only the selected pending item.
  @MainActor
  struct FlowConversationPhotoReviewContent: View {
    let questions: [ConversationMealGroupSnapshot.PhotoQuestion]
    let english: Bool
    let canAnswer: Bool
    let answer: (Int) -> Void
    @State private var expanded = false

    var body: some View {
      FlowConversationBubble {
        if questions.count == 1
          || (questions.count == 2 && questions.contains(where: \.needsSteakPreparation))
        {
          ForEach(questions) { item in
            if item.id != questions.first?.id { Divider() }
            row(item)
          }
        } else {
          DisclosureGroup(isExpanded: $expanded) {
            VStack(spacing: 0) {
              ForEach(questions) { item in
                Divider()
                row(item)
              }
            }
            .padding(.top, BodyFlowSpacing.sm)
          } label: {
            Text(english ? "Review \(questions.count) items from the photo"
              : "Revisar \(questions.count) itens da foto")
              .font(BodyFlowTypography.headline)
          }
          .tint(BodyFlowColor.accent)
          .accessibilityIdentifier("conversation.photo-review.items")
        }
      }
    }

    private func row(_ item: ConversationMealGroupSnapshot.PhotoQuestion) -> some View {
      let estimate = item.estimate
      let language: SupportedAppLanguage = english ? .englishUnitedStates : .portugueseBrazil
      return Button {
        answer(item.id)
      } label: {
        HStack {
          VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
            Text(item.prompt(english: english))
              .foregroundStyle(BodyFlowColor.primaryText)
            if let label = estimate.label(language: language) {
              Text(estimate.usesReference ? label : "≈ \(label)")
                .foregroundStyle(BodyFlowColor.secondaryText)
            } else {
              Text(english ? "Enter the amount" : "Informar quantidade")
                .foregroundStyle(BodyFlowColor.secondaryText)
            }
          }
          Spacer()
          Image(systemName: "chevron.right")
            .foregroundStyle(BodyFlowColor.accent)
            .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .padding(.vertical, BodyFlowSpacing.xs)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!canAnswer)
      .accessibilityIdentifier("conversation.photo-review.answer.\(item.id)")
    }
  }
#endif
