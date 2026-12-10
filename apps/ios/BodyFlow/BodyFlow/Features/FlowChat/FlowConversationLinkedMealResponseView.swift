import SwiftUI

/// Presentation of a genuine child effect, qualified by the owning model.
/// Read-only partial origins cannot expose an editor or clinical authority.
struct FlowConversationLinkedMealResponseView: View {
  let row: FlowConversationLinkedMealRow
  let group: ConversationMealGroupSnapshot?
  let scope: ConversationFeedbackPresentationSnapshot.Scope
  var editing: FlowConversationMealEditActions? = nil
  let refresh: @MainActor () -> Void
  @Environment(\.locale) private var locale
  private var english: Bool { BodyFlowPresentationLanguage.resolve(locale) == .englishUnitedStates }

  var body: some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      if let identity = row.identity, let feedback = row.feedback,
        ConversationMealPrimaryFeedbackPolicy.showsPrimary(
          receipt: identity.receipt, feedback: feedback, group: group, scope: scope)
      {
        ConversationFeedbackPresentationView(feedback: feedback)
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("conversation.meal.primary")
        if let group, editing != nil {
          FlowConversationMealGroupView(group: group, editing: editing, showsFacts: false)
        }
      } else {
        if let group {
          FlowConversationMealGroupView(group: group, editing: editing)
        } else {
          Text(
            english
              ? "Current meal details are unavailable."
              : "Os dados atuais da refeição estão indisponíveis."
          )
          .foregroundStyle(BodyFlowColor.secondaryText)
          Button(english ? "Update meal" : "Atualizar refeição", action: refresh)
        }
        DisclosureGroup(
          FlowCopy.asItWasRecorded.text(english: english)
        ) {
          if let feedback = row.feedback {
            ConversationFeedbackPresentationView(feedback: feedback)
          } else if let receipt = row.identity?.receipt {
            Text(verbatim: FlowCopy.recordedOn(receipt.localDate, english: english) + ".")
            Text(
              english
                ? "Historical details are unavailable right now."
                : "Os detalhes históricos estão indisponíveis no momento."
            )
            .foregroundStyle(BodyFlowColor.secondaryText)
          } else {
            Text(
              english
                ? "Historical details are unavailable right now."
                : "Os detalhes históricos estão indisponíveis no momento."
            )
            .foregroundStyle(BodyFlowColor.secondaryText)
          }
        }
        .accessibilityIdentifier("conversation.meal.original-history")
      }
    }
  }
}
