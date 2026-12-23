import Foundation

/// Display of observed public fields only. No command/question/editor metadata
/// is recreated from history, and unknown expenditure remains unknown.
struct FlowConversationJournalV3Presentation {
  struct CompletedMeals {
    private struct Parent: Hashable {
      let commandID: UUID
      let epoch: UUID
    }

    private let parents: Set<Parent>

    init(entries: [ConversationJournalV3PageSnapshot.Entry]) {
      parents = Set(entries.compactMap { entry in
        guard entry.kind == .fulfillment, entry.status == .registered,
          case .meal = entry.record, let parent = entry.parentCommandID
        else { return nil }
        return Parent(commandID: parent, epoch: entry.originEpoch)
      })
    }

    func showsOutcome(for entry: ConversationJournalV3PageSnapshot.Entry) -> Bool {
      guard entry.kind == .intake || entry.kind == .report,
        entry.status == .notRecorded, entry.question == nil,
        entry.input != nil, let commandID = entry.commandID
      else { return true }
      return !parents.contains(Parent(commandID: commandID, epoch: entry.originEpoch))
    }
  }

  let title: String
  let source: String?
  let lines: [String]
  init(entry: ConversationJournalV3PageSnapshot.Entry, english: Bool) {
    switch entry.status {
    case .pending: title = english ? "Awaiting confirmation" : "Aguardando confirmação"
    case .notRecorded: title = FlowCopy.messageNotRecorded.text(english: english)
    case .needsReply, .clarificationRequired:
      title = english ? "Flow needs one detail" : "Falta uma informação"
    case .registered:
      switch entry.record {
      case .workout: title = english ? "Activity registered" : "Atividade registrada"
      case .meal: title = english ? "Meal registered" : "Refeição registrada"
      case .edit(let edit):
        switch edit.change {
        case .saved: title = english ? "Meal updated" : "Refeição atualizada"
        case .saveUndone: title = english ? "Meal change undone" : "Alteração de refeição desfeita"
        case .registrationUndone:
          title = english ? "Meal registration undone" : "Registro de refeição desfeito"
        }
      case nil: title = english ? "Historical record" : "Registro histórico"
      }
    }
    switch entry.input {
    case .text(let text): source = text
    case .media(let caption):
      source = caption ?? (FlowCopy.messageAttachment.text(english: english))
    case .quantity(_, let amount, let unit):
      source =
        "\(amount.formatted(.number.precision(.fractionLength(0...6)))) "
        + NutritionQuantityPresentation.unit(unit, english: english)
    case .mealType(let type): source = Self.meal(type, english: english)
    case nil: source = nil
    }
    var facts: [String] = []
    if entry.status == .notRecorded, entry.question == nil,
      let explanation = Self.notRecordedReason(entry.reason, english: english)
    {
      facts.append(explanation)
    }
    switch entry.record {
    case .workout(let workout):
      facts.append(
        FlowCopy.workout(workout.workoutType, minutes: workout.durationMin, english: english)
          + (workout.intensity.map {
            " · " + RegistrationCopy.workoutIntensityTitle(
              stored: $0, language: english ? .englishUnitedStates : .portugueseBrazil)
          } ?? ""))
      if let day = FlowCopy.day(workout.localDate, english: english) { facts.append(day) }
      facts.append(
        workout.estimatedKcal.map {
          (english ? "Estimated expenditure: " : "Gasto estimado: ") + "\($0) kcal."
        } ?? (english ? "Energy expenditure unavailable." : "Gasto energético indisponível."))
    case .meal(let meal):
      facts.append(
        [Self.meal(meal.mealType, english: english), FlowCopy.day(meal.localDate, english: english)]
          .compactMap { $0 }.joined(separator: " · "))
    case .edit, nil: break
    }
    if let question = entry.question {
      switch question {
      case .observed(_, let text):
        facts.append(FoodDisplayLocalization.message(text, english: english))
      case .meal(let kind, _, let foodName, let units, _):
        if kind == "meal_type" {
          facts.append(english ? "Which meal was it?" : "Qual foi a refeição?")
        } else {
          let name =
            foodName.map { FoodDisplayLocalization.name($0, english: english) }
            ?? (english ? "that food" : "esse alimento")
          facts.append(
            english
              ? "What quantity of \(name) did you consume?"
              : "Qual quantidade de \(name) você consumiu?")
          if !units.isEmpty {
            facts.append(
              units.map {
                NutritionQuantityPresentation.unit($0, english: english)
              }.joined(separator: " · "))
          }
        }
      }
    }
    lines = facts
  }
  static func notRecordedReason(_ reason: String?, english: Bool) -> String? {
    switch reason {
    case "ambiguous":
      return english
        ? "I couldn't identify the meal with confidence. What did you eat, and how much?"
        : "Não consegui identificar a refeição com segurança. O que você comeu e em que quantidade?"
    case "unqualified_whole_name", "personal_correction_unproven":
      return english
        ? "A food name could not be matched for the nutrition calculation. This report did not record consumption."
        : "O nome de um alimento não foi reconhecido pelo cálculo nutricional. Este envio não registrou consumo."
    case "nutrition_unresolved":
      return english
        ? "Nutrition information is still missing for an item. This report did not record consumption."
        : "Ainda faltam informações nutricionais de um item. Este envio não registrou consumo."
    case "low_confidence", "ambiguous_source_group", "conflicting_user_sources":
      return english
        ? "An item could not be identified reliably. This report did not record consumption."
        : "Não foi possível identificar um item com segurança. Este envio não registrou consumo."
    case "missing_quantity", "unsupported_quantity":
      return english
        ? "An item's quantity needs clarification. This report did not record consumption."
        : "A quantidade de um item precisa de esclarecimento. Este envio não registrou consumo."
    case "meal_type_required":
      return english
        ? "The meal still needs to be selected. This report did not record consumption."
        : "Falta selecionar a refeição. Este envio não registrou consumo."
    default: return nil
    }
  }
  private static func meal(_ type: String, english: Bool) -> String {
    BodyFlowDisplayFormat.meal(type, english: english)
  }
}

#if canImport(UIKit)
  import SwiftUI

  struct FlowConversationJournalV3Content: View {
    let entry: ConversationJournalV3PageSnapshot.Entry
    let feedback: ConversationFeedbackPresentationSnapshot.Bound?
    let english: Bool
    var media: FlowChatMediaPreview? = nil
    var photoReview: [ConversationMealGroupSnapshot.PhotoQuestion]? = nil
    /// The current meal, when the app already has it (meal card).
    var group: ConversationMealGroupSnapshot? = nil
    /// W10: an extra workout of a message shows only its answer; the words
    /// are already in the message's bubble.
    var showsSource = true
    var showsOutcome = true
    var answerQuestion: (() -> Void)? = nil

    var body: some View {
      let text = FlowConversationJournalV3Presentation(entry: entry, english: english)
      let questionPrecedesAnswer = entry.kind == .reply && entry.question != nil
      VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
        if showsOutcome && questionPrecedesAnswer { outcomeBubble(text) }
        if !showsSource {
          EmptyView()
        } else if case .media(let caption) = entry.input {
          FlowConversationBubble(outgoing: true) {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
              FlowChatAttachmentView(preview: media, english: english, sent: entry.status == .registered)
              if let caption { Text(verbatim: caption) }
            }
          }
          .accessibilityIdentifier("conversation.journal3.source")
        } else if let source = text.source {
          FlowConversationBubble(outgoing: true) {
            Text(verbatim: source)
              .accessibilityIdentifier("conversation.journal3.source")
          }
        }
        if showsOutcome && entry.kind != .reply {
          outcomeBubble(text)
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("conversation.journal3.\(entry.eventID)")
    }

    @ViewBuilder
    private func outcomeBubble(_ text: FlowConversationJournalV3Presentation) -> some View {
      if entry.turnReply == nil, let feedback, FlowFeedbackBubbles.bubbles(feedback) != nil {
        FlowConversationFeedbackBubbles(feedback: feedback, english: english, group: group)
      } else {
        plainOutcomeBubble(text)
      }
    }

    private func plainOutcomeBubble(_ text: FlowConversationJournalV3Presentation) -> some View {
      FlowConversationBubble {
        if let reply = entry.turnReply {
          Text(FlowChatPresentation.turnReplyText(reply))
            .accessibilityIdentifier("conversation.turn.reply")
        } else if let feedback {
          ConversationFeedbackPresentationView(
            feedback: feedback, compact: true, photoReview: photoReview)
        } else {
          VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
            if entry.question == nil
              && !(entry.status == .notRecorded && entry.reason == "ambiguous")
            {
              FlowRegistrationStatusLabel(
                title: text.title, tone: FlowRegistrationTone.journal(entry))
                .accessibilityIdentifier("conversation.journal3.status")
            }
            ForEach(Array(text.lines.enumerated()), id: \.offset) { _, line in
              Text(verbatim: line)
            }
            if let answerQuestion {
              Button(english ? "Reply" : "Responder", action: answerQuestion)
                .accessibilityIdentifier("conversation.neutral.answer-meal")
            }
          }
        }
      }
    }
  }
#endif
