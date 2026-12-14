import SwiftUI

/// One bubble style for the whole conversation (Entrega 3): the person's
/// words in the brand color on the right, the Flow's in the soft surface on
/// the left with its avatar. The same shape and spacing as the first chat,
/// so the conversation reads as one thread.
struct FlowConversationBubble<Content: View>: View {
  var outgoing = false
  /// The Flow's avatar beside the bubble. A run of Flow bubbles shows it
  /// once, next to the last one, and keeps the space on the others.
  var showsAvatar = true
  @ViewBuilder let content: () -> Content
  @Environment(\.dynamicTypeSize) private var dynamicType

  static var avatarDiameter: CGFloat { 24 }

  var body: some View {
    let inset: CGFloat = dynamicType.isAccessibilitySize ? 0 : BodyFlowSpacing.xl + BodyFlowSpacing.lg
    HStack(alignment: .bottom, spacing: BodyFlowSpacing.xs) {
      if outgoing {
        Spacer(minLength: inset)
      } else if !dynamicType.isAccessibilitySize {
        if showsAvatar {
          FlowAvatar(diameter: Self.avatarDiameter)
        } else {
          Color.clear.frame(width: Self.avatarDiameter, height: 1)
        }
      }
      content()
        .font(BodyFlowTypography.body)
        .foregroundStyle(BodyFlowColor.color(outgoing ? .onPrimary : .textPrimary))
        .tint(BodyFlowColor.color(outgoing ? .onPrimary : .brandPrimary))
        .padding(.horizontal, BodyFlowSpacing.md)
        .padding(.vertical, BodyFlowSpacing.sm)
        .background(
          BodyFlowColor.color(outgoing ? .brandPrimary : .backgroundSecondary),
          in: FlowBubbleShape.shape(tailOnTrailing: outgoing))
      if !outgoing { Spacer(minLength: inset) }
    }
    .frame(maxWidth: .infinity, alignment: outgoing ? .trailing : .leading)
  }
}

/// The Flow's answer bubbles of a registration (C1), drawn in the one style.
/// The text is the server's, as it came: nothing is parsed or recomputed.
struct FlowConversationFeedbackBubbles: View {
  let feedback: ConversationFeedbackPresentationSnapshot.Bound
  let english: Bool
  /// The current meal, when the app already has it, for the meal card.
  var group: ConversationMealGroupSnapshot? = nil
  /// Absent outside the conversation: the text that came is final there.
  @Environment(FlowPendingComments.self) private var comments: FlowPendingComments?

  static func bubbles(_ feedback: ConversationFeedbackPresentationSnapshot.Bound?)
    -> [ConversationFeedbackPresentationV3Snapshot.Bubble]?
  {
    FlowFeedbackBubbles.bubbles(feedback)
  }

  var body: some View {
    let bubbles = Self.bubbles(feedback) ?? []
    let card = FlowMealCard(feedback: feedback, group: group, english: english)
    VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
      ForEach(Array(bubbles.enumerated()), id: \.element.key) { index, bubble in
        if bubble.key == .record, let card {
          // The meal as a card: same column as the bubbles, no bubble tail.
          HStack(alignment: .bottom, spacing: BodyFlowSpacing.xs) {
            Color.clear.frame(width: FlowConversationBubble<EmptyView>.avatarDiameter, height: 1)
            FlowMealCardView(card: card, english: english)
          }
        } else if bubble.isPending, let comments, comments.text(for: feedback.presentation) == nil {
          FlowPendingCommentBubble(english: english)
        } else {
          FlowConversationBubble(showsAvatar: index == bubbles.count - 1) {
            let text = bubble.key == .education
              ? comments?.text(for: feedback.presentation) ?? bubble.text : bubble.text
            Text(verbatim: FoodDisplayLocalization.message(text, english: english))
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier("conversation.feedback.bubble.\(bubble.key.rawValue)")
          }
        }
      }
    }
    .accessibilityElement(children: .contain)
    .task(id: followKey(bubbles)) { comments?.follow(feedback.presentation) }
    .onChange(of: comments?.text(for: feedback.presentation)) { before, text in
      guard before == nil, let text, UIAccessibility.isVoiceOverRunning else { return }
      UIAccessibility.post(
        notification: .announcement,
        argument: FoodDisplayLocalization.message(text, english: english))
    }
  }

  private struct FollowKey: Equatable {
    let registrationID: String
    let pending: Bool
    let generation: UInt64?
  }
  private func followKey(_ bubbles: [ConversationFeedbackPresentationV3Snapshot.Bubble]) -> FollowKey {
    .init(
      registrationID: feedback.presentation.original.registrationID,
      pending: bubbles.contains(where: \.isPending), generation: comments?.generation)
  }
}

/// The third bubble while its comment is being written.
struct FlowPendingCommentBubble: View {
  let english: Bool

  var body: some View {
    FlowConversationBubble {
      HStack(spacing: BodyFlowSpacing.sm) {
        FlowLoaderMotion()
        Text(verbatim: FlowCopy.writingComment.text(english: english))
          .font(BodyFlowTypography.supporting)
          .foregroundStyle(BodyFlowColor.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("conversation.feedback.bubble.education-pending")
  }
}
